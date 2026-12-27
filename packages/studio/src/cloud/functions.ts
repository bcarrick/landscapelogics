// Landscape Logics' Cloud Functions (apps/web/functions), the only way the apps reach Gemini and the Google Maps key.
// Each call carries the Firebase sign-in and a one-time App Check token; the functions check the access list and
// apply per-user limits. No Google API key that grants access on its own is built into the app or saved here.
import { getFunctions, httpsCallable, type HttpsCallableOptions } from 'firebase/functions';
import { app, auth } from './firebase';
import { appCheckMessage, isAppCheckError } from './appCheckToken';

const functions = getFunctions(app, 'us-central1');

/** A callable with replay-protected App Check tokens (the functions consume each token once). */
export function callable<Req, Res>(name: string, options: HttpsCallableOptions = {}) {
  return httpsCallable<Req, Res>(functions, name, { limitedUseAppCheckTokens: true, ...options });
}

/** Thrown when a Google API needs a sign-in that isn't there. */
export class SignInRequiredError extends Error {
  constructor(what: string) {
    super(`Sign in with Google to use ${what}.`);
    this.name = 'SignInRequiredError';
  }
}

export type MapsKeyPurpose = 'capture' | 'browser';
const getMapsKey = callable<{ purpose: MapsKeyPurpose }, { key: string; source?: 'user' | 'shared' }>('mapsKey');

/** HttpsError details.code from the functions when the signed-in person has no Google Maps key of their own. */
export const API_KEY_MISSING = 'api-key-missing';
export const API_KEY_MISSING_MESSAGE = 'Set up your Google Maps key in Settings → Google Maps key first.';

/** Thrown when the signed-in person hasn't set up their own Google Maps key (Settings → Google Maps key). */
export class ApiKeyMissingError extends Error {
  readonly code = API_KEY_MISSING;
  constructor() {
    super(API_KEY_MISSING_MESSAGE);
    this.name = 'ApiKeyMissingError';
  }
}

/** True for a callable error whose details carry the given machine-readable code. */
export function hasErrorCode(e: unknown, code: string): boolean {
  const details = (e as { details?: unknown })?.details;
  return !!details && typeof details === 'object' && (details as { code?: unknown }).code === code;
}

/** HttpsError details.code when the server couldn't check the App Check token right now (fail-closed replay check). */
export const APP_CHECK_TRACKING_UNAVAILABLE = 'APP_CHECK_TRACKING_UNAVAILABLE';
/** HttpsError details.code when the designer's own AI endpoint failed and Gemini fallback is off (Settings → AI Routing). */
export const AI_LOCAL_FAILED = 'ai-local-failed';
export const TRY_AGAIN_MESSAGE = 'Landscape Logics couldn’t verify this request right now. Please try again in a moment.';

export interface ApiKeyStatus {
  set: boolean;
  /** The key's last 4 characters; the key itself never leaves the server here. */
  last4: string | null;
}
const getApiKeyStatus = callable<Record<string, never>, ApiKeyStatus>('apiKeyStatus');
const putApiKey = callable<{ key: string }, ApiKeyStatus>('setApiKey');
const deleteApiKey = callable<Record<string, never>, ApiKeyStatus>('clearApiKey');

async function keyCall<T>(run: () => Promise<{ data: T }>): Promise<T> {
  if (!auth.currentUser) throw new SignInRequiredError('your Google Maps key settings');
  try {
    return (await run()).data;
  } catch (e) {
    const message = (e as Error)?.message ?? String(e);
    if (isAppCheckError(message)) throw new Error(appCheckMessage());
    if (hasErrorCode(e, APP_CHECK_TRACKING_UNAVAILABLE)) throw new Error(TRY_AGAIN_MESSAGE);
    throw e;
  }
}

/** Settings → Google Maps key: whether the signed-in person's own key is set. */
export function fetchApiKeyStatus(): Promise<ApiKeyStatus> {
  return keyCall(() => getApiKeyStatus({}));
}

/** Settings → Google Maps key: store a new key on the server (Secret Manager). It is not kept in the app. */
export function saveApiKey(key: string): Promise<ApiKeyStatus> {
  return keyCall(() => putApiKey({ key: key.trim() }));
}

/** Settings → Google Maps key: remove the signed-in person's key from the server. */
export function clearApiKey(): Promise<ApiKeyStatus> {
  return keyCall(() => deleteApiKey({}));
}

export interface LeadIntakeKeyStatus {
  set: boolean;
  /** The key's last 4 characters; the key is shown once, when it's made, and never stored here. */
  last4: string | null;
  createdAt: number | null;
  lastUsedAt: number | null;
  /** Where the website form's script sends requests. */
  url: string;
  /** Only in the answer to 'create'. */
  key?: string;
}
const leadIntakeKeyCall = callable<{ action: 'status' | 'create' | 'revoke' }, LeadIntakeKeyStatus>('leadIntakeKey');

/** Settings → Website leads: check, make (shown once) or remove the signed-in person's lead intake key. */
export function leadIntakeKey(action: 'status' | 'create' | 'revoke'): Promise<LeadIntakeKeyStatus> {
  if (!auth.currentUser) return Promise.reject(new SignInRequiredError('website leads'));
  return keyCall(() => leadIntakeKeyCall({ action }));
}

const leadRedraftCall = callable<{ leadId: string; style: 'ideas' | 'sizes' }, { ok: boolean }>('leadRedraft', { timeout: 200_000 });
const leadReplyCall = callable<{ leadId: string }, { text: string }>('leadReplyDraft', { timeout: 200_000 });

/** Leads: draft a lead's three concepts again (three ideas, or one plan at three sizes). The lead updates live. */
export async function redraftLead(leadId: string, style: 'ideas' | 'sizes'): Promise<void> {
  if (!auth.currentUser) throw new SignInRequiredError('website leads');
  await keyCall(() => leadRedraftCall({ leadId, style }));
}

/** Leads: draft a reply to the homeowner (saved on the lead). Nothing is sent. */
export function draftLeadReply(leadId: string): Promise<{ text: string }> {
  if (!auth.currentUser) return Promise.reject(new SignInRequiredError('website leads'));
  return keyCall(() => leadReplyCall({ leadId }));
}

/**
 * The signed-in person's own Google Maps key, for one capture or browser map. Keys remain in memory only and are
 * never saved. Throws ApiKeyMissingError when the person hasn't set up their key yet.
 */
export async function fetchMapsKey(purpose: MapsKeyPurpose = 'capture'): Promise<string> {
  if (!auth.currentUser) throw new SignInRequiredError(purpose === 'browser'
    ? 'the Google Maps property map'
    : 'Google Street View, Satellite and 3D views');
  try {
    const res = await getMapsKey({ purpose });
    return res.data.key;
  } catch (e) {
    const message = (e as Error)?.message ?? String(e);
    if (isAppCheckError(message)) throw new Error(appCheckMessage());
    if (hasErrorCode(e, APP_CHECK_TRACKING_UNAVAILABLE)) throw new Error(TRY_AGAIN_MESSAGE);
    if (hasErrorCode(e, API_KEY_MISSING)) throw new ApiKeyMissingError();
    throw e;
  }
}

export interface McpRelayPairStatus {
  set: boolean;
  last4: string | null;
  createdAt: number | null;
  lastUsedAt: number | null;
  /** Only in the answer to 'create'. Shown once, then stored on the paired computer. */
  token?: string;
}
const mcpRelayPairCall = callable<{ action: 'status' | 'create' | 'revoke' }, McpRelayPairStatus>('mcpRelayPair');

/** Assistants → Set Up AI Assistants: check, make (shown once) or revoke the cloud-relay pairing token. */
export async function mcpRelayPair(action: 'status' | 'create' | 'revoke'): Promise<McpRelayPairStatus> {
  if (!auth.currentUser) throw new SignInRequiredError('the AI assistant cloud relay');
  try {
    return await keyCall(() => mcpRelayPairCall({ action }));
  } catch (e) {
    const message = (e as Error)?.message ?? String(e);
    if (/^(internal|not-found|unavailable|deadline-exceeded)(\s|$|\[)/i.test(message) || /failed to fetch|cors/i.test(message)) {
      throw new Error('Couldn’t reach the cloud relay pairing service. Try again in a moment.');
    }
    throw e;
  }
}

/** Older builds kept a typed or built-in Maps key in this browser. It is no longer used, so remove it. */
export function forgetStoredMapsKey(): void {
  try {
    localStorage.removeItem('groundwork.googleMapsKey.v1');
  } catch {
    /* storage unavailable */
  }
}
