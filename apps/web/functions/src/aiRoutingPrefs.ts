// Settings → AI Routing: the designer's choice, per AI feature, of Vertex AI Gemini or their own OpenAI-compatible
// endpoint (LiteLLM on a Mac Studio, say). The web and Mac apps write users/{uid}/preferences/aiRouting directly
// (firestore.rules checks its shape); the functions read it on every AI call through aiRouter.ts. A missing or broken
// document means every feature runs on Gemini with its production model, exactly as before routing existed.
import { AI_FEATURES, DESIGN_MODELS, GEMINI_AUTO, SUMMARY_MODEL, type AiFeature } from './model.js';

export type AiRoute = 'gemini' | 'local';
export type ReasoningEffort = 'low' | 'medium' | 'high';

export interface FeatureRoute {
  route: AiRoute;
  /** 'auto' or one of DESIGN_MODELS. */
  geminiModel: string;
  /** A model name the local endpoint serves (its /models list, or a preset such as big or fast). */
  localModel: string;
}

export interface AiRoutingPrefs {
  schemaVersion: 1;
  fallbackToGemini: boolean;
  localTimeoutMs: number;
  localReasoningEffort: ReasoningEffort;
  features: Record<AiFeature, FeatureRoute>;
}

export const LOCAL_TIMEOUT_MIN_MS = 5_000;
export const LOCAL_TIMEOUT_MAX_MS = 120_000;
export const LOCAL_TIMEOUT_DEFAULT_MS = 45_000;
export const REASONING_EFFORTS: readonly ReasoningEffort[] = ['low', 'medium', 'high'];

/**
 * How long each function waits on the local endpoint, so a Gemini fallback still fits inside the function's own
 * timeout (summarizeNotes and leadRead 120 s, leadDraft and leadReplyDraft 180 s, designGenerate 300 s). Design
 * requests wait the full setting (45 s by default). Lead concepts wait the setting up to 90 s. Short jobs (summaries,
 * lead reading and reply drafts) wait 25/45 of the setting, so 25 s at the default, between 5 s and 60 s.
 */
export const LOCAL_TIMEOUT_CAP_MS: Record<AiFeature, number> = {
  designGenerate: 120_000,
  summarizeNotes: 60_000,
  leadRead: 60_000,
  leadDraft: 90_000,
  leadReplyDraft: 60_000,
};
const SHORT_JOBS: readonly AiFeature[] = ['summarizeNotes', 'leadRead', 'leadReplyDraft'];

/** Presets offered before the endpoint's own /models list has been fetched. */
export const LOCAL_MODEL_PRESETS = ['big', 'muse-glimmer-1.5', 'qwen3.8-27b', 'fast'];

/** Model names the apps may store: what OpenAI-compatible servers use (org/model:tag@rev and the like). */
export const LOCAL_MODEL_PATTERN = /^[A-Za-z0-9][A-Za-z0-9._:/@+-]{0,199}$/;

const DEFAULT_LOCAL_MODEL: Record<AiFeature, string> = {
  designGenerate: 'big',
  summarizeNotes: 'fast',
  leadRead: 'fast',
  leadDraft: 'big',
  leadReplyDraft: 'fast',
};

/** The Gemini model a feature runs on when its geminiModel is 'auto' and the request names none. */
export const PRODUCTION_GEMINI_MODEL: Record<AiFeature, string> = {
  designGenerate: DESIGN_MODELS[0],
  summarizeNotes: SUMMARY_MODEL,
  leadRead: SUMMARY_MODEL,
  leadDraft: SUMMARY_MODEL,
  leadReplyDraft: SUMMARY_MODEL,
};

export const GEMINI_MODEL_CHOICES = [GEMINI_AUTO, ...DESIGN_MODELS];

/** Settings → AI Routing (local endpoint, Local vs Gemini) is limited to this account. */
export const AI_ROUTING_SETTINGS_EMAIL = 'brett.carrick@gmail.com';

/** Case-insensitive match for the account that may see and change Local vs Gemini routing. */
export function canConfigureAiRouting(email: string | null | undefined): boolean {
  return (email ?? '').trim().toLowerCase() === AI_ROUTING_SETTINGS_EMAIL;
}

export function defaultAiRouting(): AiRoutingPrefs {
  const features = {} as Record<AiFeature, FeatureRoute>;
  for (const f of AI_FEATURES) features[f] = { route: 'gemini', geminiModel: GEMINI_AUTO, localModel: DEFAULT_LOCAL_MODEL[f] };
  return { schemaVersion: 1, fallbackToGemini: true, localTimeoutMs: LOCAL_TIMEOUT_DEFAULT_MS, localReasoningEffort: 'low', features };
}

export function clampTimeout(value: unknown): number {
  const n = typeof value === 'number' && Number.isFinite(value) ? Math.round(value) : LOCAL_TIMEOUT_DEFAULT_MS;
  return Math.min(LOCAL_TIMEOUT_MAX_MS, Math.max(LOCAL_TIMEOUT_MIN_MS, n));
}

/**
 * Reads whatever is stored into a complete, safe preference. Each field that is missing or not allowed falls back
 * to its default on its own, so one bad value never stops a feature from working.
 */
export function parseAiRouting(raw: unknown): AiRoutingPrefs {
  const out = defaultAiRouting();
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return out;
  const d = raw as Record<string, unknown>;
  if (typeof d.fallbackToGemini === 'boolean') out.fallbackToGemini = d.fallbackToGemini;
  if (d.localTimeoutMs !== undefined) out.localTimeoutMs = clampTimeout(d.localTimeoutMs);
  if (REASONING_EFFORTS.includes(d.localReasoningEffort as ReasoningEffort)) out.localReasoningEffort = d.localReasoningEffort as ReasoningEffort;
  const features = d.features && typeof d.features === 'object' && !Array.isArray(d.features) ? (d.features as Record<string, unknown>) : {};
  for (const f of AI_FEATURES) {
    const r = features[f];
    if (!r || typeof r !== 'object' || Array.isArray(r)) continue;
    const row = r as Record<string, unknown>;
    if (row.route === 'gemini' || row.route === 'local') out.features[f].route = row.route;
    if (typeof row.geminiModel === 'string' && GEMINI_MODEL_CHOICES.includes(row.geminiModel)) out.features[f].geminiModel = row.geminiModel;
    if (typeof row.localModel === 'string' && LOCAL_MODEL_PATTERN.test(row.localModel)) out.features[f].localModel = row.localModel;
  }
  return out;
}

/** How long a feature waits on the local endpoint (see LOCAL_TIMEOUT_CAP_MS). */
export function localTimeoutFor(feature: AiFeature, prefs: AiRoutingPrefs): number {
  const base = SHORT_JOBS.includes(feature) ? Math.round((prefs.localTimeoutMs * 25) / 45) : prefs.localTimeoutMs;
  return Math.max(LOCAL_TIMEOUT_MIN_MS, Math.min(base, LOCAL_TIMEOUT_CAP_MS[feature]));
}

/**
 * The Gemini model a request runs on: the designer's pick for the feature, or with 'auto' the model the app asked
 * for (designGenerate's plan and build models, and its fallbacks) or the feature's production model.
 */
export function geminiModelFor(feature: AiFeature, prefs: AiRoutingPrefs, requested?: string): string {
  const chosen = prefs.features[feature].geminiModel;
  if (chosen !== GEMINI_AUTO && DESIGN_MODELS.includes(chosen)) return chosen;
  if (requested && DESIGN_MODELS.includes(requested)) return requested;
  return PRODUCTION_GEMINI_MODEL[feature];
}
