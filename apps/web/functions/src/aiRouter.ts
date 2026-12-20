// One way into AI for every function (summarizeNotes, designGenerate, leadRead, leadDraft and leadRedraft,
// leadReplyDraft). Each call reads the designer's Settings → AI Routing (aiRoutingPrefs.ts) and runs on Vertex AI
// Gemini, as before, or on their own OpenAI-compatible endpoint (aiLocalConfig.ts): the Gemini-shaped request is
// turned into POST {baseUrl}/chat/completions. When the local endpoint is asleep, slow, failing or answers in the
// wrong shape, and fallback is on (the default), the same request runs on Gemini and the answer says why.
//
// Logs carry the route, model, timing and a short reason only: never prompts, addresses, photos or keys.
import { HttpsError } from 'firebase-functions/v2/https';
import { ThinkingLevel } from '@google/genai';
import { DESIGN_MODELS, THINKING_MODELS, type AiFeature } from './model.js';
import { canConfigureAiRouting, defaultAiRouting, geminiModelFor, localTimeoutFor, parseAiRouting, type AiRoute, type AiRoutingPrefs, type ReasoningEffort } from './aiRoutingPrefs.js';
import { assertPublicHost, type LocalConfig, type Resolver } from './aiLocalConfig.js';

export type Part = { text?: string; inlineData?: { mimeType: string; data: string } };
export interface Content {
  role: 'user' | 'model';
  parts: Part[];
}

export interface RouteRequest {
  uid: string;
  /** The signed-in person's email when the caller has it; otherwise loadLocal looks it up from uid. */
  email?: string;
  feature: AiFeature;
  systemInstruction?: string;
  /** A single user message, or Gemini-style turns. */
  contents: string | Content[];
  /** 'application/json' asks for JSON (with responseSchema when given). */
  responseMimeType?: string;
  /** A Gemini (OpenAPI-style) schema: types in capitals, properties, items, required, enum. */
  responseSchema?: Record<string, unknown>;
  requestedGeminiModel?: string;
  thinking?: boolean;
  maxOutputTokens?: number;
  temperature?: number;
}

export interface RouteResult {
  text: string;
  model: string;
  route: AiRoute;
  fallbackUsed: boolean;
  fallbackReason?: string;
  latencyMs: number;
}

export interface GeminiCall {
  model: string;
  contents: string | Content[];
  config: Record<string, unknown>;
}

export interface RouterDeps {
  /** users/{uid}/preferences/aiRouting, or undefined when there is none. */
  loadPrefs(uid: string): Promise<unknown>;
  /** The person's local endpoint, or null. */
  loadLocal(uid: string, email?: string): Promise<LocalConfig | null>;
  /** The person's email when a Firestore trigger only knows the uid. */
  emailFor?(uid: string): Promise<string | null | undefined>;
  /** Vertex AI generateContent. */
  gemini(call: GeminiCall): Promise<{ text?: string | null }>;
  fetch: typeof fetch;
  resolve: Resolver;
  log?(message: string, data: Record<string, unknown>): void;
  now?(): number;
}

/** Why a local call didn't produce an answer. `reason` is short and safe to log and show. */
export class LocalAiError extends Error {
  constructor(
    readonly reason: string,
    message: string,
    readonly status?: number,
  ) {
    super(message);
    this.name = 'LocalAiError';
  }
}

// ------------------------------------------------------------------ request translation

const TYPE_MAP: Record<string, string> = {
  STRING: 'string',
  NUMBER: 'number',
  INTEGER: 'integer',
  BOOLEAN: 'boolean',
  ARRAY: 'array',
  OBJECT: 'object',
  NULL: 'null',
};

/** A Gemini response schema as standard JSON Schema (lowercase types; nullable becomes a type list). */
export function toJsonSchema(schema: unknown): Record<string, unknown> {
  if (!schema || typeof schema !== 'object' || Array.isArray(schema)) return {};
  const s = schema as Record<string, unknown>;
  const out: Record<string, unknown> = {};
  if (typeof s.type === 'string') {
    const t = TYPE_MAP[s.type.toUpperCase()] ?? s.type.toLowerCase();
    out.type = s.nullable === true ? [t, 'null'] : t;
  }
  if (typeof s.description === 'string') out.description = s.description;
  if (Array.isArray(s.enum)) out.enum = s.enum;
  if (Array.isArray(s.required)) out.required = s.required;
  if (typeof s.format === 'string' && s.format !== 'enum') out.format = s.format;
  for (const k of ['minItems', 'maxItems', 'minimum', 'maximum', 'minLength', 'maxLength'] as const) {
    if (typeof s[k] === 'number') out[k] = s[k];
    else if (typeof s[k] === 'string' && /^\d+$/.test(s[k] as string)) out[k] = Number(s[k]);
  }
  if (s.items) out.items = toJsonSchema(s.items);
  if (s.properties && typeof s.properties === 'object') {
    const props: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(s.properties as Record<string, unknown>)) props[k] = toJsonSchema(v);
    out.properties = props;
  }
  if (Array.isArray(s.anyOf)) out.anyOf = s.anyOf.map(toJsonSchema);
  return out;
}

type OpenAiContent = string | ({ type: 'text'; text: string } | { type: 'image_url'; image_url: { url: string } })[];
export interface OpenAiMessage {
  role: 'system' | 'user' | 'assistant';
  content: OpenAiContent;
}

/** Gemini's systemInstruction and turns as OpenAI chat messages (images as data: URLs on user turns). */
export function toOpenAiMessages(systemInstruction: string | undefined, contents: string | Content[]): OpenAiMessage[] {
  const messages: OpenAiMessage[] = [];
  if (systemInstruction) messages.push({ role: 'system', content: systemInstruction });
  if (typeof contents === 'string') {
    messages.push({ role: 'user', content: contents });
    return messages;
  }
  for (const turn of contents) {
    const role = turn.role === 'model' ? 'assistant' : 'user';
    const texts = turn.parts.filter((p) => typeof p.text === 'string').map((p) => p.text as string);
    const images = role === 'user' ? turn.parts.filter((p) => p.inlineData) : [];
    if (!images.length) {
      messages.push({ role, content: texts.join('\n\n') });
      continue;
    }
    const content: Exclude<OpenAiContent, string> = [];
    for (const p of turn.parts) {
      if (typeof p.text === 'string') content.push({ type: 'text', text: p.text });
      else if (p.inlineData) content.push({ type: 'image_url', image_url: { url: `data:${p.inlineData.mimeType};base64,${p.inlineData.data}` } });
    }
    messages.push({ role, content });
  }
  return messages;
}

/** Strips a ```json fence (or any fence) that some local models wrap JSON in, and anything outside the outer braces. */
export function stripJsonFences(text: string): string {
  let t = text.trim();
  const fence = /^```[a-zA-Z0-9_-]*\s*\n?([\s\S]*?)\n?```\s*$/.exec(t);
  if (fence) t = fence[1].trim();
  // Reasoning models sometimes leave a <think> block before the answer.
  t = t.replace(/^<think>[\s\S]*?<\/think>\s*/i, '');
  if (!t.startsWith('{') && !t.startsWith('[')) {
    const start = t.search(/[[{]/);
    const end = Math.max(t.lastIndexOf('}'), t.lastIndexOf(']'));
    if (start >= 0 && end > start) t = t.slice(start, end + 1);
  }
  return t;
}

/** Checks a parsed value against a Gemini schema: types, required fields and enums. Returns a problem, or null. */
export function schemaProblem(value: unknown, schema: unknown, path = 'answer'): string | null {
  if (!schema || typeof schema !== 'object') return null;
  const s = schema as Record<string, unknown>;
  const type = typeof s.type === 'string' ? s.type.toUpperCase() : '';
  if (value === null || value === undefined) return s.nullable === true ? null : `${path} is missing`;
  switch (type) {
    case 'OBJECT': {
      if (typeof value !== 'object' || Array.isArray(value)) return `${path} is not an object`;
      const v = value as Record<string, unknown>;
      for (const key of Array.isArray(s.required) ? (s.required as string[]) : []) {
        if (!(key in v) || v[key] === undefined) return `${path}.${key} is missing`;
      }
      const props = (s.properties ?? {}) as Record<string, unknown>;
      for (const [key, sub] of Object.entries(props)) {
        if (key in v && v[key] !== undefined) {
          const p = schemaProblem(v[key], sub, `${path}.${key}`);
          if (p) return p;
        }
      }
      return null;
    }
    case 'ARRAY': {
      if (!Array.isArray(value)) return `${path} is not a list`;
      for (let i = 0; i < value.length; i++) {
        const p = schemaProblem(value[i], s.items, `${path}[${i}]`);
        if (p) return p;
      }
      return null;
    }
    case 'STRING':
      if (typeof value !== 'string') return `${path} is not text`;
      if (Array.isArray(s.enum) && !s.enum.includes(value)) return `${path} is not one of the allowed values`;
      return null;
    case 'NUMBER':
      return typeof value === 'number' && Number.isFinite(value) ? null : `${path} is not a number`;
    case 'INTEGER':
      return typeof value === 'number' && Number.isInteger(value) ? null : `${path} is not a whole number`;
    case 'BOOLEAN':
      return typeof value === 'boolean' ? null : `${path} is not true or false`;
    default:
      return null;
  }
}

export interface LocalCallOptions {
  baseUrl: string;
  apiKey: string;
  model: string;
  messages: OpenAiMessage[];
  json: boolean;
  schema?: Record<string, unknown>;
  schemaName?: string;
  reasoningEffort?: ReasoningEffort;
  maxTokens?: number;
  temperature?: number;
  timeoutMs: number;
}

/** The body of POST /chat/completions for one attempt. */
export function chatBody(o: LocalCallOptions, drop: { reasoning?: boolean; schema?: boolean; format?: boolean } = {}): Record<string, unknown> {
  const body: Record<string, unknown> = { model: o.model, messages: o.messages, stream: false };
  if (o.maxTokens) body.max_tokens = o.maxTokens;
  if (typeof o.temperature === 'number') body.temperature = o.temperature;
  if (o.reasoningEffort && !drop.reasoning) body.reasoning_effort = o.reasoningEffort;
  if (o.json && !drop.format) {
    body.response_format = o.schema && !drop.schema
      ? { type: 'json_schema', json_schema: { name: o.schemaName ?? 'answer', schema: toJsonSchema(o.schema), strict: false } }
      : { type: 'json_object' };
  }
  return body;
}

function messageText(content: unknown): string {
  if (typeof content === 'string') return content;
  if (Array.isArray(content)) {
    return content.map((p) => (typeof p === 'string' ? p : typeof p?.text === 'string' ? p.text : '')).join('');
  }
  return '';
}

function abortedReason(error: unknown): boolean {
  const name = (error as { name?: string })?.name;
  return name === 'TimeoutError' || name === 'AbortError';
}

/**
 * One chat completion on the local endpoint, within timeoutMs for all attempts together. A 400 that names
 * reasoning_effort retries without it; one that names response_format or json_schema retries with plain JSON mode,
 * then with none. Returns the reply text (fences stripped for JSON). Throws LocalAiError.
 */
export async function callLocal(o: LocalCallOptions, doFetch: typeof fetch): Promise<string> {
  const signal = AbortSignal.timeout(o.timeoutMs);
  const drop: { reasoning?: boolean; schema?: boolean; format?: boolean } = {};
  const headers: Record<string, string> = { 'Content-Type': 'application/json', Accept: 'application/json' };
  if (o.apiKey) headers.Authorization = `Bearer ${o.apiKey}`;
  for (let attempt = 0; attempt < 4; attempt++) {
    let res: Response;
    try {
      res = await doFetch(`${o.baseUrl}/chat/completions`, { method: 'POST', headers, body: JSON.stringify(chatBody(o, drop)), signal, redirect: 'error' });
    } catch (error) {
      if (abortedReason(error) || signal.aborted) throw new LocalAiError('timeout', `No answer within ${Math.round(o.timeoutMs / 1000)} s.`);
      throw new LocalAiError('unreachable', 'Couldn’t reach the local endpoint.');
    }
    let raw: string;
    try {
      raw = await res.text();
    } catch (error) {
      if (abortedReason(error) || signal.aborted) throw new LocalAiError('timeout', `No answer within ${Math.round(o.timeoutMs / 1000)} s.`);
      throw new LocalAiError('unreachable', 'The local endpoint stopped answering.');
    }
    if (!res.ok) {
      const lower = raw.toLowerCase();
      if (res.status === 400 || res.status === 422) {
        if (!drop.reasoning && o.reasoningEffort && /reasoning/.test(lower)) {
          drop.reasoning = true;
          continue;
        }
        if (o.json && !drop.schema && o.schema && /response_format|json_schema|schema/.test(lower)) {
          drop.schema = true;
          continue;
        }
        if (o.json && !drop.format && /response_format|json_object/.test(lower)) {
          drop.format = true;
          continue;
        }
      }
      const reason = res.status >= 500 ? 'http-5xx' : res.status === 401 || res.status === 403 ? 'unauthorized' : res.status === 404 ? 'not-found' : res.status === 429 ? 'rate-limited' : 'http-4xx';
      throw new LocalAiError(reason, `The local endpoint answered HTTP ${res.status}.`, res.status);
    }
    let json: { choices?: { message?: { content?: unknown }; finish_reason?: string }[] };
    try {
      json = JSON.parse(raw);
    } catch {
      throw new LocalAiError('invalid-response', 'The local endpoint’s answer wasn’t JSON.');
    }
    const choice = json.choices?.[0];
    const text = messageText(choice?.message?.content).trim();
    if (!text) {
      throw new LocalAiError('empty', choice?.finish_reason === 'length' ? 'The local model ran out of tokens before answering.' : 'The local model returned no answer.');
    }
    return o.json ? stripJsonFences(text) : text.replace(/^<think>[\s\S]*?<\/think>\s*/i, '').trim();
  }
  throw new LocalAiError('http-4xx', 'The local endpoint refused the request.');
}

/** GET {baseUrl}/models: the model ids the endpoint serves. Throws LocalAiError. */
export async function listLocalModels(config: LocalConfig, doFetch: typeof fetch, timeoutMs = 10_000): Promise<string[]> {
  const headers: Record<string, string> = { Accept: 'application/json' };
  if (config.apiKey) headers.Authorization = `Bearer ${config.apiKey}`;
  let res: Response;
  try {
    res = await doFetch(`${config.baseUrl}/models`, { headers, signal: AbortSignal.timeout(timeoutMs), redirect: 'error' });
  } catch (error) {
    if (abortedReason(error)) throw new LocalAiError('timeout', `No answer within ${Math.round(timeoutMs / 1000)} s.`);
    throw new LocalAiError('unreachable', 'Couldn’t reach the local endpoint.');
  }
  if (!res.ok) {
    throw new LocalAiError(res.status === 401 || res.status === 403 ? 'unauthorized' : res.status >= 500 ? 'http-5xx' : 'http-4xx', `The endpoint answered HTTP ${res.status} for /models.`, res.status);
  }
  let json: { data?: { id?: unknown }[]; models?: { id?: unknown; name?: unknown }[] };
  try {
    json = (await res.json()) as typeof json;
  } catch {
    throw new LocalAiError('invalid-response', 'The /models answer wasn’t JSON.');
  }
  const list = Array.isArray(json.data) ? json.data : Array.isArray(json.models) ? json.models : [];
  const ids = list
    .map((m) => (typeof m?.id === 'string' ? m.id : typeof (m as { name?: unknown })?.name === 'string' ? (m as { name: string }).name : ''))
    .filter((id) => id && id.length <= 200);
  return [...new Set(ids)].slice(0, 200);
}

// ------------------------------------------------------------------ the router

export class AiRouter {
  private now: () => number;

  constructor(private deps: RouterDeps) {
    this.now = deps.now ?? Date.now;
  }

  async prefs(uid: string): Promise<AiRoutingPrefs> {
    try {
      return parseAiRouting(await this.deps.loadPrefs(uid));
    } catch (error) {
      // An unreadable preference never stops AI: run on Gemini as before.
      this.deps.log?.('aiRoute: preferences unreadable, using defaults', { uid, error: String((error as Error)?.message ?? error).slice(0, 200) });
      return parseAiRouting(undefined);
    }
  }

  private geminiConfig(req: RouteRequest, model: string): Record<string, unknown> {
    const config: Record<string, unknown> = {};
    if (req.systemInstruction) config.systemInstruction = req.systemInstruction;
    if (typeof req.temperature === 'number') config.temperature = req.temperature;
    if (req.maxOutputTokens) config.maxOutputTokens = req.maxOutputTokens;
    if (req.responseMimeType) config.responseMimeType = req.responseMimeType;
    if (req.responseSchema) config.responseSchema = req.responseSchema;
    if (req.thinking && THINKING_MODELS.includes(model)) config.thinkingConfig = { thinkingLevel: ThinkingLevel.LOW };
    return config;
  }

  private async runGemini(req: RouteRequest, prefs: AiRoutingPrefs): Promise<{ text: string; model: string }> {
    const model = geminiModelFor(req.feature, prefs, req.requestedGeminiModel);
    if (!DESIGN_MODELS.includes(model)) throw new HttpsError('invalid-argument', `The model "${model}" is not available here.`);
    const response = await this.deps.gemini({ model, contents: req.contents, config: this.geminiConfig(req, model) });
    return { text: response.text ?? '', model };
  }

  private async runLocal(req: RouteRequest, prefs: AiRoutingPrefs): Promise<{ text: string; model: string }> {
    const config = await this.deps.loadLocal(req.uid, req.email);
    if (!config) throw new LocalAiError('not-configured', 'No local endpoint is set up in Settings → AI Routing.');
    try {
      await assertPublicHost(config.baseUrl, this.deps.resolve);
    } catch (error) {
      throw new LocalAiError('blocked-address', (error as Error).message);
    }
    const model = prefs.features[req.feature].localModel;
    const json = req.responseMimeType === 'application/json';
    const text = await callLocal(
      {
        baseUrl: config.baseUrl,
        apiKey: config.apiKey,
        model,
        messages: toOpenAiMessages(req.systemInstruction, req.contents),
        json,
        schema: json ? req.responseSchema : undefined,
        schemaName: req.feature,
        reasoningEffort: prefs.localReasoningEffort,
        maxTokens: req.maxOutputTokens,
        temperature: req.temperature,
        timeoutMs: localTimeoutFor(req.feature, prefs),
      },
      this.deps.fetch,
    );
    if (json) {
      let parsed: unknown;
      try {
        parsed = JSON.parse(text);
      } catch {
        throw new LocalAiError('invalid-json', 'The local model’s answer wasn’t valid JSON.');
      }
      const problem = req.responseSchema ? schemaProblem(parsed, req.responseSchema) : null;
      if (problem) throw new LocalAiError('schema-mismatch', `The local model’s answer was in the wrong shape (${problem}).`);
    }
    return { text, model };
  }

  /** Runs one AI request on the route the designer chose. Gemini errors are thrown as they come (geminiError maps them). */
  async generate(req: RouteRequest): Promise<RouteResult> {
    const started = this.now();
    const email = req.email ?? (this.deps.emailFor ? ((await this.deps.emailFor(req.uid)) ?? undefined) : undefined);
    // Local vs Gemini routing is limited to one account; everyone else stays on the default Gemini path.
    const prefs = canConfigureAiRouting(email) ? await this.prefs(req.uid) : defaultAiRouting();
    const log = (r: RouteResult) =>
      this.deps.log?.('aiRoute', {
        uid: req.uid,
        feature: req.feature,
        route: r.route,
        model: r.model,
        fallbackUsed: r.fallbackUsed,
        ...(r.fallbackReason ? { fallbackReason: r.fallbackReason } : {}),
        latencyMs: r.latencyMs,
      });

    if (prefs.features[req.feature].route === 'local') {
      try {
        const out = await this.runLocal(req, prefs);
        const result: RouteResult = { ...out, route: 'local', fallbackUsed: false, latencyMs: this.now() - started };
        log(result);
        return result;
      } catch (error) {
        const local = error instanceof LocalAiError ? error : new LocalAiError('error', 'The local endpoint failed.');
        if (!prefs.fallbackToGemini) {
          this.deps.log?.('aiRoute: local failed, fallback off', { uid: req.uid, feature: req.feature, reason: local.reason, latencyMs: this.now() - started });
          const code = local.reason === 'not-configured' ? 'failed-precondition' : local.reason === 'timeout' ? 'deadline-exceeded' : 'unavailable';
          throw new HttpsError(code, `Your local AI endpoint didn’t answer: ${local.message} Turn on “Fall back to Gemini” in Settings → AI Routing, or check the endpoint.`, {
            code: 'ai-local-failed',
            reason: local.reason,
          });
        }
        const out = await this.runGemini(req, prefs);
        const result: RouteResult = { ...out, route: 'gemini', fallbackUsed: true, fallbackReason: local.reason, latencyMs: this.now() - started };
        log(result);
        return result;
      }
    }

    const out = await this.runGemini(req, prefs);
    const result: RouteResult = { ...out, route: 'gemini', fallbackUsed: false, latencyMs: this.now() - started };
    log(result);
    return result;
  }
}
