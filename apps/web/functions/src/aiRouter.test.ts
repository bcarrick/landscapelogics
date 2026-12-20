import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { HttpsError } from 'firebase-functions/v2/https';
import {
  AiRouter,
  LocalAiError,
  callLocal,
  chatBody,
  listLocalModels,
  schemaProblem,
  stripJsonFences,
  toJsonSchema,
  toOpenAiMessages,
  type GeminiCall,
  type RouterDeps,
} from './aiRouter.js';
import {
  AI_ROUTING_SETTINGS_EMAIL,
  GEMINI_MODEL_CHOICES,
  LOCAL_TIMEOUT_DEFAULT_MS,
  canConfigureAiRouting,
  defaultAiRouting,
  geminiModelFor,
  localTimeoutFor,
  parseAiRouting,
} from './aiRoutingPrefs.js';
import { AI_FEATURES, DESIGN_MODELS, SUMMARY_MODEL } from './model.js';
import type { LocalConfig } from './aiLocalConfig.js';

const LOCAL: LocalConfig = { baseUrl: 'https://llm.example.com/v1', apiKey: 'sk-test-1234' };
const PUBLIC = async () => ['203.0.114.10'];
const ROUTING = { email: AI_ROUTING_SETTINGS_EMAIL };

const SCHEMA = {
  type: 'OBJECT',
  properties: {
    brief: { type: 'STRING' },
    options: {
      type: 'ARRAY',
      items: {
        type: 'OBJECT',
        properties: { tier: { type: 'STRING', enum: ['good', 'better', 'best'] }, budget: { type: 'NUMBER' } },
        required: ['tier', 'budget'],
      },
    },
  },
  required: ['brief', 'options'],
};

interface Recorded {
  url: string;
  init: RequestInit;
  body: Record<string, unknown>;
}

/** A fetch that answers from a list of handlers, one per call, and records each request. */
function fakeFetch(...answers: ((r: Recorded) => Response | Promise<Response>)[]) {
  const calls: Recorded[] = [];
  const f = (async (url: string | URL | Request, init: RequestInit = {}) => {
    const rec = { url: String(url), init, body: init.body ? JSON.parse(String(init.body)) : {} };
    calls.push(rec);
    const answer = answers[Math.min(calls.length - 1, answers.length - 1)];
    return answer(rec);
  }) as typeof fetch;
  return { fetch: f, calls };
}

const chat = (content: unknown, status = 200) => () =>
  new Response(JSON.stringify({ choices: [{ message: { content }, finish_reason: 'stop' }] }), { status, headers: { 'content-type': 'application/json' } });

function router(opts: { prefs?: unknown; local?: LocalConfig | null; fetch?: typeof fetch; geminiText?: string; geminiError?: Error; resolve?: RouterDeps['resolve'] } = {}) {
  const geminiCalls: GeminiCall[] = [];
  const logs: { message: string; data: Record<string, unknown> }[] = [];
  let clock = 1_000;
  const r = new AiRouter({
    loadPrefs: async () => opts.prefs,
    loadLocal: async () => (opts.local === undefined ? LOCAL : opts.local),
    gemini: async (call) => {
      geminiCalls.push(call);
      if (opts.geminiError) throw opts.geminiError;
      return { text: opts.geminiText ?? '{"brief":"g","options":[]}' };
    },
    fetch: opts.fetch ?? fakeFetch(() => new Response('nope', { status: 500 })).fetch,
    resolve: opts.resolve ?? PUBLIC,
    log: (message, data) => logs.push({ message, data }),
    now: () => (clock += 10),
  });
  return { r, geminiCalls, logs };
}

const localPrefs = (feature: string, extra: Record<string, unknown> = {}) => ({
  schemaVersion: 1,
  fallbackToGemini: true,
  localTimeoutMs: 45_000,
  localReasoningEffort: 'low',
  features: { [feature]: { route: 'local', geminiModel: 'auto', localModel: 'big' } },
  ...extra,
});

// ------------------------------------------------------------------ preferences

test('no preference document: every feature runs on Gemini with its production model', () => {
  const p = parseAiRouting(undefined);
  assert.deepEqual(p, defaultAiRouting());
  for (const f of AI_FEATURES) assert.equal(p.features[f].route, 'gemini');
  assert.equal(p.fallbackToGemini, true);
  assert.equal(p.localTimeoutMs, LOCAL_TIMEOUT_DEFAULT_MS);
  assert.equal(p.localReasoningEffort, 'low');
  assert.equal(geminiModelFor('summarizeNotes', p), SUMMARY_MODEL);
  assert.equal(geminiModelFor('leadRead', p), SUMMARY_MODEL);
  assert.equal(geminiModelFor('designGenerate', p, 'gemini-3.8-flash'), 'gemini-3.8-flash');
});

test('bad values fall back one field at a time; the timeout is clamped', () => {
  const p = parseAiRouting({
    fallbackToGemini: 'yes',
    localTimeoutMs: 999_999,
    localReasoningEffort: 'xhigh',
    features: {
      designGenerate: { route: 'local', geminiModel: 'gemini-9-ultra', localModel: 'qwen3.8-27b' },
      summarizeNotes: { route: 'cloud', geminiModel: 'gemini-3.8-flash', localModel: 'bad model name!' },
      leadRead: 'local',
    },
  });
  assert.equal(p.fallbackToGemini, true);
  assert.equal(p.localTimeoutMs, 120_000);
  assert.equal(p.localReasoningEffort, 'low');
  assert.deepEqual(p.features.designGenerate, { route: 'local', geminiModel: 'auto', localModel: 'qwen3.8-27b' });
  assert.deepEqual(p.features.summarizeNotes, { route: 'gemini', geminiModel: 'gemini-3.8-flash', localModel: 'fast' });
  assert.equal(p.features.leadRead.route, 'gemini');
  assert.equal(parseAiRouting({ localTimeoutMs: 10 }).localTimeoutMs, 5_000);
});

test('a chosen Gemini model wins over the requested one; unknown requests use the production model', () => {
  const p = parseAiRouting({ features: { designGenerate: { route: 'gemini', geminiModel: 'gemini-3.5-flash-lite', localModel: 'big' } } });
  assert.equal(geminiModelFor('designGenerate', p, 'gemini-3.8-flash'), 'gemini-3.5-flash-lite');
  assert.equal(geminiModelFor('designGenerate', defaultAiRouting(), 'gpt-5'), DESIGN_MODELS[0]);
});

test('local timeouts leave room for the Gemini fallback inside each function', () => {
  const p = defaultAiRouting();
  assert.equal(localTimeoutFor('designGenerate', p), 45_000);
  assert.equal(localTimeoutFor('summarizeNotes', p), 25_000);
  assert.equal(localTimeoutFor('leadRead', p), 25_000);
  assert.equal(localTimeoutFor('leadReplyDraft', p), 25_000);
  assert.equal(localTimeoutFor('leadDraft', p), 45_000);
  p.localTimeoutMs = 120_000;
  assert.equal(localTimeoutFor('designGenerate', p), 120_000);
  assert.equal(localTimeoutFor('leadDraft', p), 90_000);
  assert.equal(localTimeoutFor('summarizeNotes', p), 60_000);
  p.localTimeoutMs = 5_000;
  assert.equal(localTimeoutFor('summarizeNotes', p), 5_000);
});

test('firestore.rules allows exactly the Gemini models and features the functions do', () => {
  const rules = readFileSync(new URL('../../firestore.rules', import.meta.url), 'utf8');
  const block = rules.slice(rules.indexOf('function validAiFeatureRoute'), rules.indexOf('function validPreference'));
  assert.ok(block.length > 100, 'firestore.rules has validAiRoutingPreference');
  for (const m of GEMINI_MODEL_CHOICES) assert.ok(block.includes(`'${m}'`), `rules allow ${m}`);
  for (const f of AI_FEATURES) assert.ok(block.includes(`'${f}'`), `rules list ${f}`);
  const listed = [...block.matchAll(/'(gemini-[^']+)'/g)].map((m) => m[1]);
  for (const m of listed) assert.ok(DESIGN_MODELS.includes(m), `rules don't allow ${m}, which the functions refuse`);
});

// ------------------------------------------------------------------ request translation

test('system instruction and multi-turn text become OpenAI messages', () => {
  assert.deepEqual(toOpenAiMessages('Be brief.', 'Summarize this'), [
    { role: 'system', content: 'Be brief.' },
    { role: 'user', content: 'Summarize this' },
  ]);
  assert.deepEqual(
    toOpenAiMessages(undefined, [
      { role: 'user', parts: [{ text: 'Plan a patio.' }, { text: 'Small budget.' }] },
      { role: 'model', parts: [{ text: '{"ok":1}' }] },
      { role: 'user', parts: [{ text: 'Bigger.' }] },
    ]),
    [
      { role: 'user', content: 'Plan a patio.\n\nSmall budget.' },
      { role: 'assistant', content: '{"ok":1}' },
      { role: 'user', content: 'Bigger.' },
    ],
  );
});

test('base64 image parts become data: URL image_url parts, in order', () => {
  const [msg] = toOpenAiMessages(undefined, [
    { role: 'user', parts: [{ text: 'What is in these?' }, { inlineData: { mimeType: 'image/jpeg', data: 'AAAA' } }, { inlineData: { mimeType: 'image/png', data: 'BBBB' } }] },
  ]);
  assert.deepEqual(msg, {
    role: 'user',
    content: [
      { type: 'text', text: 'What is in these?' },
      { type: 'image_url', image_url: { url: 'data:image/jpeg;base64,AAAA' } },
      { type: 'image_url', image_url: { url: 'data:image/png;base64,BBBB' } },
    ],
  });
});

test('Gemini schemas become JSON Schema for response_format', () => {
  assert.deepEqual(toJsonSchema(SCHEMA), {
    type: 'object',
    required: ['brief', 'options'],
    properties: {
      brief: { type: 'string' },
      options: {
        type: 'array',
        items: { type: 'object', required: ['tier', 'budget'], properties: { tier: { type: 'string', enum: ['good', 'better', 'best'] }, budget: { type: 'number' } } },
      },
    },
  });
  assert.deepEqual(toJsonSchema({ type: 'STRING', nullable: true }), { type: ['string', 'null'] });
  const body = chatBody({ baseUrl: '', apiKey: '', model: 'big', messages: [], json: true, schema: SCHEMA, schemaName: 'leadDraft', reasoningEffort: 'low', maxTokens: 100, temperature: 0.5, timeoutMs: 1 });
  assert.deepEqual(body.response_format, { type: 'json_schema', json_schema: { name: 'leadDraft', schema: toJsonSchema(SCHEMA), strict: false } });
  assert.equal(body.reasoning_effort, 'low');
  assert.equal(body.max_tokens, 100);
  assert.equal(body.temperature, 0.5);
  assert.deepEqual(chatBody({ baseUrl: '', apiKey: '', model: 'big', messages: [], json: true, timeoutMs: 1 }).response_format, { type: 'json_object' });
  assert.equal(chatBody({ baseUrl: '', apiKey: '', model: 'big', messages: [], json: false, timeoutMs: 1 }).response_format, undefined);
});

test('markdown fences and think blocks are stripped from JSON answers', () => {
  assert.equal(stripJsonFences('```json\n{"a":1}\n```'), '{"a":1}');
  assert.equal(stripJsonFences('```\n[1,2]\n```'), '[1,2]');
  assert.equal(stripJsonFences('<think>hmm</think>\n{"a":1}'), '{"a":1}');
  assert.equal(stripJsonFences('Here you go: {"a":1} Hope that helps'), '{"a":1}');
  assert.equal(stripJsonFences('{"a":1}'), '{"a":1}');
});

test('schemaProblem checks types, required fields and enums', () => {
  assert.equal(schemaProblem({ brief: 'x', options: [{ tier: 'good', budget: 1 }] }, SCHEMA), null);
  assert.match(schemaProblem({ options: [] }, SCHEMA) ?? '', /brief is missing/);
  assert.match(schemaProblem({ brief: 'x', options: [{ tier: 'ok', budget: 1 }] }, SCHEMA) ?? '', /tier/);
  assert.match(schemaProblem({ brief: 'x', options: [{ tier: 'good', budget: '1' }] }, SCHEMA) ?? '', /budget is not a number/);
  assert.match(schemaProblem([], SCHEMA) ?? '', /not an object/);
});

// ------------------------------------------------------------------ routes

test('AI routing Settings is limited to one account, case-insensitively', () => {
  assert.equal(canConfigureAiRouting('brett.carrick@gmail.com'), true);
  assert.equal(canConfigureAiRouting('Brett.Carrick@Gmail.com'), true);
  assert.equal(canConfigureAiRouting('armstrongpropertycareco@gmail.com'), false);
  assert.equal(canConfigureAiRouting(undefined), false);
});

test('another account stays on default Gemini even if local routing is saved', async () => {
  const f = fakeFetch(chat('should not be reached'));
  const { r, geminiCalls } = router({ prefs: localPrefs('summarizeNotes'), fetch: f.fetch });
  const out = await r.generate({ uid: 'u', email: 'armstrongpropertycareco@gmail.com', feature: 'summarizeNotes', contents: 'x' });
  assert.equal(out.route, 'gemini');
  assert.equal(geminiCalls.length, 1);
  assert.equal(f.calls.length, 0);
});

test('Gemini route: calls Vertex exactly as before, with thinking only for thinking models', async () => {
  const { r, geminiCalls, logs } = router({ prefs: undefined });
  const out = await r.generate({
    uid: 'u1', feature: 'designGenerate', systemInstruction: 'sys', contents: [{ role: 'user', parts: [{ text: 'hi' }] }],
    responseMimeType: 'application/json', responseSchema: SCHEMA, requestedGeminiModel: 'gemini-3.8-flash', thinking: true, maxOutputTokens: 32_768,
  });
  assert.equal(out.route, 'gemini');
  assert.equal(out.model, 'gemini-3.8-flash');
  assert.equal(out.fallbackUsed, false);
  assert.equal(geminiCalls.length, 1);
  assert.deepEqual(geminiCalls[0].config, {
    systemInstruction: 'sys', maxOutputTokens: 32_768, responseMimeType: 'application/json', responseSchema: SCHEMA, thinkingConfig: { thinkingLevel: 'LOW' },
  });
  const lite = router({});
  await lite.r.generate({ uid: 'u1', feature: 'designGenerate', contents: 'x', requestedGeminiModel: 'gemini-3.1-flash-lite', thinking: true });
  assert.equal(lite.geminiCalls[0].config.thinkingConfig, undefined);
  assert.equal(logs.at(-1)?.message, 'aiRoute');
  assert.equal(logs.at(-1)?.data.route, 'gemini');
  assert.ok(!JSON.stringify(logs).includes('hi'), 'prompts never reach the logs');
});

test('Gemini route refuses a model outside the allowlist', async () => {
  const { r } = router({ prefs: undefined });
  const p = r.generate({ uid: 'u', feature: 'summarizeNotes', contents: 'x', requestedGeminiModel: 'gemini-9-ultra' });
  // An unknown requested model falls back to the production model, never to the unknown one.
  assert.equal((await p).model, SUMMARY_MODEL);
});

test('local route: OpenAI chat/completions with key, model, reasoning effort and schema; JSON checked', async () => {
  const f = fakeFetch(chat('```json\n{"brief":"local","options":[{"tier":"good","budget":5000}]}\n```'));
  const { r, geminiCalls } = router({ prefs: localPrefs('leadDraft'), fetch: f.fetch });
  const out = await r.generate({
    uid: 'u1', ...ROUTING, feature: 'leadDraft', systemInstruction: 'Draft concepts.',
    contents: [{ role: 'user', parts: [{ text: 'Front bed' }, { inlineData: { mimeType: 'image/jpeg', data: 'QUJD' } }] }],
    responseMimeType: 'application/json', responseSchema: SCHEMA, temperature: 0.5, maxOutputTokens: 8_192,
  });
  assert.deepEqual({ route: out.route, model: out.model, fallbackUsed: out.fallbackUsed }, { route: 'local', model: 'big', fallbackUsed: false });
  assert.equal(out.text, '{"brief":"local","options":[{"tier":"good","budget":5000}]}');
  assert.equal(geminiCalls.length, 0);
  assert.equal(f.calls.length, 1);
  const call = f.calls[0];
  assert.equal(call.url, 'https://llm.example.com/v1/chat/completions');
  assert.equal(call.init.method, 'POST');
  assert.equal((call.init.headers as Record<string, string>).Authorization, 'Bearer sk-test-1234');
  assert.equal(call.init.redirect, 'error');
  assert.ok(call.init.signal, 'a timeout signal is attached');
  assert.equal(call.body.model, 'big');
  assert.equal(call.body.reasoning_effort, 'low');
  assert.equal(call.body.max_tokens, 8_192);
  assert.equal((call.body.response_format as { type: string }).type, 'json_schema');
  const messages = call.body.messages as { role: string; content: unknown }[];
  assert.deepEqual(messages[0], { role: 'system', content: 'Draft concepts.' });
  assert.deepEqual(messages[1].content, [{ type: 'text', text: 'Front bed' }, { type: 'image_url', image_url: { url: 'data:image/jpeg;base64,QUJD' } }]);
});

test('local plain-text answers (summaries, replies) come back trimmed, think blocks removed', async () => {
  const f = fakeFetch(chat('<think>planning</think>\n  The front bed needs edging.  '));
  const { r } = router({ prefs: localPrefs('summarizeNotes'), fetch: f.fetch });
  const out = await r.generate({ uid: 'u', ...ROUTING, feature: 'summarizeNotes', systemInstruction: 's', contents: 'notes' });
  assert.equal(out.text, 'The front bed needs edging.');
  assert.equal(out.route, 'local');
  assert.equal(f.calls[0].body.response_format, undefined);
});

test('a server that rejects reasoning_effort or json_schema is retried without it', async () => {
  const f = fakeFetch(
    () => new Response('{"error":"Unrecognized request argument: reasoning_effort"}', { status: 400 }),
    () => new Response('{"error":"response_format json_schema is not supported"}', { status: 400 }),
    chat('{"brief":"b","options":[]}'),
  );
  const { r } = router({ prefs: localPrefs('designGenerate'), fetch: f.fetch });
  const out = await r.generate({ uid: 'u', ...ROUTING, feature: 'designGenerate', contents: 'x', responseMimeType: 'application/json', responseSchema: SCHEMA });
  assert.equal(out.route, 'local');
  assert.equal(f.calls.length, 3);
  assert.equal(f.calls[0].body.reasoning_effort, 'low');
  assert.equal(f.calls[1].body.reasoning_effort, undefined);
  assert.equal((f.calls[1].body.response_format as { type: string }).type, 'json_schema');
  assert.deepEqual(f.calls[2].body.response_format, { type: 'json_object' });
});

for (const [name, answer, reason] of [
  ['a 5xx', () => new Response('down', { status: 503 }), 'http-5xx'],
  ['a refused connection', () => Promise.reject(new TypeError('fetch failed')), 'unreachable'],
  ['invalid JSON', chat('not json at all'), 'invalid-json'],
  ['the wrong shape', chat('{"brief":"b"}'), 'schema-mismatch'],
  ['an empty answer', chat(''), 'empty'],
  ['a wrong key', () => new Response('{"error":"bad key"}', { status: 401 }), 'unauthorized'],
] as const) {
  test(`local failure (${name}) falls back to Gemini when fallback is on`, async () => {
    const f = fakeFetch(answer as () => Response);
    const { r, geminiCalls, logs } = router({ prefs: localPrefs('designGenerate'), fetch: f.fetch });
    const out = await r.generate({ uid: 'u', ...ROUTING, feature: 'designGenerate', contents: 'x', responseMimeType: 'application/json', responseSchema: SCHEMA, requestedGeminiModel: 'gemini-3.5-flash-lite' });
    assert.deepEqual(
      { route: out.route, fallbackUsed: out.fallbackUsed, fallbackReason: out.fallbackReason, model: out.model },
      { route: 'gemini', fallbackUsed: true, fallbackReason: reason, model: 'gemini-3.5-flash-lite' },
    );
    assert.equal(geminiCalls.length, 1);
    assert.equal(logs.at(-1)?.data.fallbackReason, reason);
    assert.ok(!JSON.stringify(logs).includes('sk-test'), 'keys never reach the logs');
  });
}

test('a local timeout falls back to Gemini', async () => {
  // AbortSignal.timeout's timer doesn't hold the event loop open, so this one does until the abort.
  const hang = ((_: unknown, init: RequestInit = {}) =>
    new Promise((_, reject) => {
      const keep = setInterval(() => undefined, 1_000);
      init.signal?.addEventListener('abort', () => {
        clearInterval(keep);
        reject(Object.assign(new Error('aborted'), { name: 'TimeoutError' }));
      });
    })) as typeof fetch;
  const { r } = router({ prefs: localPrefs('summarizeNotes', { localTimeoutMs: 5_000 }), fetch: hang });
  const started = Date.now();
  const out = await r.generate({ uid: 'u', ...ROUTING, feature: 'summarizeNotes', contents: 'x' });
  assert.equal(out.fallbackReason, 'timeout');
  assert.equal(out.route, 'gemini');
  assert.ok(Date.now() - started < 9_000);
});

test('with fallback off, a local failure is a clear error and Gemini is not called', async () => {
  const f = fakeFetch(() => new Response('down', { status: 502 }));
  const { r, geminiCalls } = router({ prefs: localPrefs('leadReplyDraft', { fallbackToGemini: false }), fetch: f.fetch });
  await assert.rejects(r.generate({ uid: 'u', ...ROUTING, feature: 'leadReplyDraft', contents: 'x' }), (e: unknown) => {
    assert.ok(e instanceof HttpsError);
    assert.equal(e.code, 'unavailable');
    assert.match(e.message, /local AI endpoint/);
    assert.deepEqual(e.details, { code: 'ai-local-failed', reason: 'http-5xx' });
    return true;
  });
  assert.equal(geminiCalls.length, 0);
});

test('local route with no endpoint set up: Gemini fallback, or failed-precondition with fallback off', async () => {
  const on = router({ prefs: localPrefs('leadRead'), local: null });
  const out = await on.r.generate({ uid: 'u', ...ROUTING, feature: 'leadRead', contents: 'x' });
  assert.equal(out.fallbackReason, 'not-configured');
  const off = router({ prefs: localPrefs('leadRead', { fallbackToGemini: false }), local: null });
  await assert.rejects(off.r.generate({ uid: 'u', ...ROUTING, feature: 'leadRead', contents: 'x' }), (e: unknown) => e instanceof HttpsError && e.code === 'failed-precondition');
});

test('a host that resolves to a private address is never called', async () => {
  const f = fakeFetch(chat('should not be reached'));
  const { r } = router({ prefs: localPrefs('summarizeNotes'), fetch: f.fetch, resolve: async () => ['10.0.0.5'] });
  const out = await r.generate({ uid: 'u', ...ROUTING, feature: 'summarizeNotes', contents: 'x' });
  assert.equal(out.fallbackReason, 'blocked-address');
  assert.equal(f.calls.length, 0);
});

test('only the features routed to local go there', async () => {
  const f = fakeFetch(chat('local summary'));
  const { r, geminiCalls } = router({ prefs: localPrefs('summarizeNotes'), fetch: f.fetch });
  await r.generate({ uid: 'u', ...ROUTING, feature: 'leadReplyDraft', contents: 'x' });
  assert.equal(geminiCalls.length, 1);
  assert.equal(f.calls.length, 0);
  await r.generate({ uid: 'u', ...ROUTING, feature: 'summarizeNotes', contents: 'x' });
  assert.equal(f.calls.length, 1);
});

test('an unreadable preference document runs on Gemini', async () => {
  const geminiCalls: GeminiCall[] = [];
  const r = new AiRouter({
    loadPrefs: async () => {
      throw new Error('firestore down');
    },
    loadLocal: async () => LOCAL,
    gemini: async (c) => (geminiCalls.push(c), { text: 'ok' }),
    fetch: fakeFetch(chat('x')).fetch,
    resolve: PUBLIC,
  });
  const out = await r.generate({ uid: 'u', feature: 'summarizeNotes', contents: 'x' });
  assert.equal(out.route, 'gemini');
  assert.equal(geminiCalls.length, 1);
});

test('Gemini errors on the Gemini route pass through unchanged', async () => {
  const boom = Object.assign(new Error('RESOURCE_EXHAUSTED'), { status: 429 });
  const { r } = router({ geminiError: boom });
  await assert.rejects(r.generate({ uid: 'u', feature: 'summarizeNotes', contents: 'x' }), (e) => e === boom);
});

// ------------------------------------------------------------------ models list

test('listLocalModels reads OpenAI /models (and Ollama-style lists), with the key', async () => {
  const f = fakeFetch(() => new Response(JSON.stringify({ data: [{ id: 'big' }, { id: 'fast' }, { id: 'big' }, { id: 'muse-glimmer-1.5' }] }), { status: 200 }));
  assert.deepEqual(await listLocalModels(LOCAL, f.fetch), ['big', 'fast', 'muse-glimmer-1.5']);
  assert.equal(f.calls[0].url, 'https://llm.example.com/v1/models');
  assert.equal((f.calls[0].init.headers as Record<string, string>).Authorization, 'Bearer sk-test-1234');
  const o = fakeFetch(() => new Response(JSON.stringify({ models: [{ name: 'qwen3.8-27b' }] }), { status: 200 }));
  assert.deepEqual(await listLocalModels({ baseUrl: 'https://x.example.com', apiKey: '' }, o.fetch), ['qwen3.8-27b']);
  assert.equal((o.calls[0].init.headers as Record<string, string>).Authorization, undefined);
  const d = fakeFetch(() => new Response('no', { status: 401 }));
  await assert.rejects(listLocalModels(LOCAL, d.fetch), (e: unknown) => e instanceof LocalAiError && e.reason === 'unauthorized');
});

test('callLocal reports a model that ran out of tokens', async () => {
  const f = fakeFetch(() => new Response(JSON.stringify({ choices: [{ message: { content: null }, finish_reason: 'length' }] }), { status: 200 }));
  await assert.rejects(
    callLocal({ ...LOCAL, model: 'big', messages: [], json: false, timeoutMs: 5_000 }, f.fetch),
    (e: unknown) => e instanceof LocalAiError && e.reason === 'empty' && /ran out of tokens/.test(e.message),
  );
});
