// Settings → AI Routing, the pure part: the five AI features, their defaults, and reading and writing
// users/{uid}/preferences/aiRouting. The Cloud Functions read the same document (apps/web/functions/src/aiRoutingPrefs.ts)
// and firestore.rules checks its shape; keep the three in step (tests/unit/aiRoutingModel.test.ts checks the lists).

export type AiFeature = 'designGenerate' | 'summarizeNotes' | 'leadRead' | 'leadDraft' | 'leadReplyDraft';
export type AiRoute = 'gemini' | 'local';
export type ReasoningEffort = 'low' | 'medium' | 'high';

export interface FeatureRoute {
  route: AiRoute;
  /** 'auto' (the app's own choice) or one of GEMINI_MODELS. */
  geminiModel: string;
  localModel: string;
}

export interface AiRouting {
  schemaVersion: 1;
  fallbackToGemini: boolean;
  localTimeoutMs: number;
  localReasoningEffort: ReasoningEffort;
  features: Record<AiFeature, FeatureRoute>;
  /** Milliseconds; each save must be newer than the stored one (firestore.rules). */
  modified: number;
}

export interface AiFeatureInfo {
  id: AiFeature;
  label: string;
  description: string;
}

/** Settings → AI Routing (local endpoint, Local vs Gemini) is limited to this account. */
export const AI_ROUTING_SETTINGS_EMAIL = 'brett.carrick@gmail.com';

/** Case-insensitive match for the account that may see and change Local vs Gemini routing. */
export function canConfigureAiRouting(email: string | null | undefined): boolean {
  return (email ?? '').trim().toLowerCase() === AI_ROUTING_SETTINGS_EMAIL;
}

export const AI_FEATURES: AiFeatureInfo[] = [
  { id: 'designGenerate', label: 'Design & Proposals', description: 'AI proposal options and Edit design with AI, on the web, Windows and Mac.' },
  { id: 'summarizeNotes', label: 'Field Note Summaries', description: 'Site note and recording summaries in the iPhone and Android Field app.' },
  { id: 'leadRead', label: 'Website Lead Reading', description: 'Reading new estimate requests from your website and the homeowner’s photos.' },
  { id: 'leadDraft', label: 'Lead Concept Drafts', description: 'Three concept options with cost ranges for each new lead, and Draft again.' },
  { id: 'leadReplyDraft', label: 'Homeowner Reply Drafts', description: 'A first reply to the homeowner for you to edit and send yourself.' },
];

/** The Gemini models the functions allow (DESIGN_MODELS in apps/web/functions/src/model.ts). */
export const GEMINI_MODELS = ['gemini-3.1-flash-lite', 'gemini-3.5-flash-lite', 'gemini-3.8-flash'];
export const GEMINI_AUTO = 'auto';
export const GEMINI_MODEL_LABELS: Record<string, string> = {
  auto: 'Automatic (recommended)',
  'gemini-3.1-flash-lite': 'Gemini 3.1 Flash-Lite',
  'gemini-3.5-flash-lite': 'Gemini 3.5 Flash-Lite',
  'gemini-3.8-flash': 'Gemini 3.8 Flash',
};

/** Offered before Test & Refresh Models has read the endpoint's own list. */
export const LOCAL_MODEL_PRESETS = ['big', 'muse-glimmer-1.5', 'qwen3.8-27b', 'fast'];
export const LOCAL_MODEL_PATTERN = /^[A-Za-z0-9][A-Za-z0-9._:/@+-]{0,199}$/;

export const LOCAL_TIMEOUT_MIN_MS = 5_000;
export const LOCAL_TIMEOUT_MAX_MS = 120_000;
export const LOCAL_TIMEOUT_DEFAULT_MS = 45_000;
export const LOCAL_TIMEOUT_CHOICES = [15_000, 25_000, 45_000, 60_000, 90_000, 120_000];
export const REASONING_EFFORTS: ReasoningEffort[] = ['low', 'medium', 'high'];

const DEFAULT_LOCAL_MODEL: Record<AiFeature, string> = {
  designGenerate: 'big',
  summarizeNotes: 'fast',
  leadRead: 'fast',
  leadDraft: 'big',
  leadReplyDraft: 'fast',
};

export function defaultAiRouting(): AiRouting {
  const features = {} as Record<AiFeature, FeatureRoute>;
  for (const f of AI_FEATURES) features[f.id] = { route: 'gemini', geminiModel: GEMINI_AUTO, localModel: DEFAULT_LOCAL_MODEL[f.id] };
  return { schemaVersion: 1, fallbackToGemini: true, localTimeoutMs: LOCAL_TIMEOUT_DEFAULT_MS, localReasoningEffort: 'low', features, modified: 0 };
}

export function clampTimeout(value: unknown): number {
  const n = typeof value === 'number' && Number.isFinite(value) ? Math.round(value) : LOCAL_TIMEOUT_DEFAULT_MS;
  return Math.min(LOCAL_TIMEOUT_MAX_MS, Math.max(LOCAL_TIMEOUT_MIN_MS, n));
}

/** Whatever is stored, as a complete preference; a missing or bad field falls back on its own. */
export function parseAiRouting(raw: unknown): AiRouting {
  const out = defaultAiRouting();
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return out;
  const d = raw as Record<string, unknown>;
  if (typeof d.fallbackToGemini === 'boolean') out.fallbackToGemini = d.fallbackToGemini;
  if (d.localTimeoutMs !== undefined) out.localTimeoutMs = clampTimeout(d.localTimeoutMs);
  if (REASONING_EFFORTS.includes(d.localReasoningEffort as ReasoningEffort)) out.localReasoningEffort = d.localReasoningEffort as ReasoningEffort;
  if (typeof d.modified === 'number' && Number.isFinite(d.modified) && d.modified >= 0) out.modified = d.modified;
  const features = d.features && typeof d.features === 'object' && !Array.isArray(d.features) ? (d.features as Record<string, unknown>) : {};
  for (const f of AI_FEATURES) {
    const r = features[f.id];
    if (!r || typeof r !== 'object' || Array.isArray(r)) continue;
    const row = r as Record<string, unknown>;
    if (row.route === 'gemini' || row.route === 'local') out.features[f.id].route = row.route;
    if (typeof row.geminiModel === 'string' && (row.geminiModel === GEMINI_AUTO || GEMINI_MODELS.includes(row.geminiModel))) {
      out.features[f.id].geminiModel = row.geminiModel;
    }
    if (typeof row.localModel === 'string' && LOCAL_MODEL_PATTERN.test(row.localModel)) out.features[f.id].localModel = row.localModel;
  }
  return out;
}

/** The document to write: exactly the fields the rules allow, with a modified newer than the stored one. */
export function aiRoutingDocument(prefs: AiRouting, previousModified: number, now = Date.now()): AiRouting {
  const clean = parseAiRouting(prefs);
  const features = {} as Record<AiFeature, FeatureRoute>;
  for (const f of AI_FEATURES) {
    const r = clean.features[f.id];
    features[f.id] = { route: r.route, geminiModel: r.geminiModel, localModel: r.localModel };
  }
  return {
    schemaVersion: 1,
    fallbackToGemini: clean.fallbackToGemini,
    localTimeoutMs: clean.localTimeoutMs,
    localReasoningEffort: clean.localReasoningEffort,
    features,
    modified: Math.max(Math.round(now), Math.round(previousModified) + 1),
  };
}

/** One feature's row changed; nothing else. */
export function withFeature(prefs: AiRouting, feature: AiFeature, patch: Partial<FeatureRoute>): AiRouting {
  return { ...prefs, features: { ...prefs.features, [feature]: { ...prefs.features[feature], ...patch } } };
}

/** How long a feature waits on the local endpoint (the functions' localTimeoutFor, for the Settings hint). */
export function localTimeoutFor(feature: AiFeature, timeoutMs: number): number {
  const caps: Record<AiFeature, number> = { designGenerate: 120_000, summarizeNotes: 60_000, leadRead: 60_000, leadDraft: 90_000, leadReplyDraft: 60_000 };
  const short = feature === 'summarizeNotes' || feature === 'leadRead' || feature === 'leadReplyDraft';
  const base = short ? Math.round((timeoutMs * 25) / 45) : timeoutMs;
  return Math.max(LOCAL_TIMEOUT_MIN_MS, Math.min(base, caps[feature]));
}

/**
 * A quick check of an endpoint address before it goes to the server, which checks it properly (DNS included).
 * Returns a problem to show, or null.
 */
export function baseUrlProblem(input: string): string | null {
  const raw = input.trim();
  if (!raw) return 'Enter your endpoint’s address, like https://llm.example.com/v1.';
  let url: URL;
  try {
    url = new URL(raw);
  } catch {
    return 'That doesn’t look like a web address.';
  }
  if (url.protocol !== 'https:') return 'Use an https:// address. A home server needs a public HTTPS address, such as a tunnel.';
  const host = url.hostname.toLowerCase();
  if (host === 'localhost' || host.endsWith('.local') || host.endsWith('.localhost') || host.endsWith('.internal') || (!host.includes('.') && !host.startsWith('['))) {
    return 'That address only works inside your own network. Use a public HTTPS address, such as a tunnel.';
  }
  if (/^(10\.|127\.|192\.168\.|169\.254\.|0\.|172\.(1[6-9]|2\d|3[01])\.)/.test(host) || host === '[::1]') {
    return 'That’s a private network address. Use a public HTTPS address, such as a tunnel.';
  }
  if (url.username || url.password || url.search || url.hash) return 'Leave the key, and anything after ? or #, out of the address.';
  return null;
}

/** The model choices for a local row: the endpoint's own list when known, else the presets, plus the current pick. */
export function localModelChoices(discovered: string[], current: string): string[] {
  const base = discovered.length ? discovered : LOCAL_MODEL_PRESETS;
  return base.includes(current) ? base : [current, ...base];
}

export function formatMs(ms: number | null | undefined): string {
  if (ms === null || ms === undefined || !Number.isFinite(ms)) return '–';
  return ms < 1000 ? `${Math.round(ms)} ms` : `${(ms / 1000).toFixed(ms < 10_000 ? 1 : 0)} s`;
}
