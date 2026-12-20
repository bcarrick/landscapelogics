// Settings → AI Routing, the cloud part: the account's routing preference in Firestore
// (users/{uid}/preferences/aiRouting, read by every AI Cloud Function) and the callables for the designer's own
// endpoint (aiLocalConfigStatus, setAiLocalConfig, clearAiLocalConfig, testAiRouting). The endpoint's key goes to
// the server once and is never read back or kept in the app.
import { doc, getDoc, setDoc } from 'firebase/firestore';
import { auth, db } from './firebase';
import { APP_CHECK_TRACKING_UNAVAILABLE, SignInRequiredError, TRY_AGAIN_MESSAGE, callable, hasErrorCode } from './functions';
import { appCheckMessage, isAppCheckError } from './appCheckToken';
import { aiRoutingDocument, parseAiRouting, type AiRouting } from './aiRoutingModel';

export * from './aiRoutingModel';

const routingRef = (uid: string) => doc(db, 'users', uid, 'preferences', 'aiRouting');

function readableError(error: unknown): string {
  const code = (error as { code?: string })?.code;
  if (code === 'permission-denied') return 'Your account isn’t allowed to save AI routing.';
  if (code === 'unavailable') return 'AI routing couldn’t reach the cloud. Check your connection and try again.';
  return error instanceof Error ? error.message : String(error);
}

/** The signed-in account's AI routing (defaults when nothing is saved: every feature on Gemini). */
export async function getAiRouting(uid: string): Promise<AiRouting> {
  try {
    const snap = await getDoc(routingRef(uid));
    return parseAiRouting(snap.exists() ? snap.data() : undefined);
  } catch (error) {
    throw new Error(readableError(error));
  }
}

/** Saves the whole preference; returns what was written (with its new modified). */
export async function saveAiRouting(uid: string, prefs: AiRouting): Promise<AiRouting> {
  if (auth.currentUser?.uid !== uid) throw new SignInRequiredError('AI routing');
  let previous = prefs.modified;
  try {
    const snap = await getDoc(routingRef(uid));
    if (snap.exists()) previous = Math.max(previous, parseAiRouting(snap.data()).modified);
  } catch {
    /* offline: the local modified still keeps the order */
  }
  const next = aiRoutingDocument(prefs, previous);
  try {
    await setDoc(routingRef(uid), next);
  } catch (error) {
    throw new Error(readableError(error));
  }
  return next;
}

export interface LocalEndpointStatus {
  configured: boolean;
  baseUrl: string | null;
  keySet: boolean;
  /** The key's last 4 characters; the key never leaves the server. */
  last4: string | null;
}

export interface LocalTestResult {
  configured: boolean;
  baseUrl?: string;
  reachable?: boolean;
  models?: string[];
  modelsLatencyMs?: number;
  modelsError?: string;
  reason?: string;
  error?: string;
  chat?: { ok: boolean; model: string; latencyMs: number; jsonOk?: boolean; reason?: string; error?: string };
}

export interface GeminiTestResult {
  ok: boolean;
  model: string;
  latencyMs: number;
  jsonOk?: boolean;
  reason?: string;
  error?: string;
}

export interface AiRoutingTestResult {
  local: LocalTestResult;
  gemini: GeminiTestResult | null;
}

/** HttpsError details.code when the person has no Secret Manager slot for a local endpoint yet. */
export const AI_LOCAL_SLOT_MISSING = 'ai-local-slot-missing';

const statusCall = callable<Record<string, never>, LocalEndpointStatus>('aiLocalConfigStatus');
const setCall = callable<{ baseUrl: string; apiKey?: string }, LocalEndpointStatus>('setAiLocalConfig');
const clearCall = callable<Record<string, never>, LocalEndpointStatus>('clearAiLocalConfig');
const testCall = callable<{ model?: string; compare?: boolean }, AiRoutingTestResult>('testAiRouting', { timeout: 130_000 });

async function run<T>(job: () => Promise<{ data: T }>): Promise<T> {
  if (!auth.currentUser) throw new SignInRequiredError('AI routing');
  try {
    return (await job()).data;
  } catch (e) {
    const message = (e as Error)?.message ?? String(e);
    if (isAppCheckError(message)) throw new Error(appCheckMessage());
    if (hasErrorCode(e, APP_CHECK_TRACKING_UNAVAILABLE)) throw new Error(TRY_AGAIN_MESSAGE);
    throw new Error(message);
  }
}

export function fetchLocalEndpoint(): Promise<LocalEndpointStatus> {
  return run(() => statusCall({}));
}

/** Saves the address and, when apiKey is given, the key. Leave apiKey out to keep the saved key. */
export function saveLocalEndpoint(baseUrl: string, apiKey?: string): Promise<LocalEndpointStatus> {
  return run(() => setCall(apiKey === undefined ? { baseUrl: baseUrl.trim() } : { baseUrl: baseUrl.trim(), apiKey: apiKey.trim() }));
}

export function clearLocalEndpoint(): Promise<LocalEndpointStatus> {
  return run(() => clearCall({}));
}

export function testAiRouting(model?: string): Promise<AiRoutingTestResult> {
  return run(() => testCall(model ? { model, compare: true } : { compare: true }));
}
