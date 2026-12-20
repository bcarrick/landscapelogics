// Node stand-in for src/cloud/functions.ts (tests/support/cloudStubs.ts turns it on). A callable runs the handler a
// test registers with onCallable(name, handler) in place of the Cloud Function; with none it fails the way an
// undeployed function does. The rest mirrors the real module.
type Handler = (data: any, options: any) => unknown | Promise<unknown>;
const handlers: Map<string, Handler> = ((globalThis as any).__callableHandlers ??= new Map());

export function onCallable(name: string, handler: Handler | null) {
  if (handler) handlers.set(name, handler);
  else handlers.delete(name);
}

export function callable<Req, Res>(name: string, options: Record<string, unknown> = {}) {
  return async (data: Req): Promise<{ data: Res }> => {
    const h = handlers.get(name);
    if (!h) throw Object.assign(new Error('NOT FOUND'), { code: 'functions/not-found' });
    return { data: (await h(data, options)) as Res };
  };
}

export class SignInRequiredError extends Error {
  constructor(what: string) {
    super(`Sign in with Google to use ${what}.`);
    this.name = 'SignInRequiredError';
  }
}
export type MapsKeyPurpose = 'capture' | 'browser';
export const API_KEY_MISSING = 'api-key-missing';
export const API_KEY_MISSING_MESSAGE = 'Set up your Google Maps key in Settings → Google Maps key first.';
export class ApiKeyMissingError extends Error {
  readonly code = API_KEY_MISSING;
  constructor() {
    super(API_KEY_MISSING_MESSAGE);
    this.name = 'ApiKeyMissingError';
  }
}
export function hasErrorCode(e: unknown, code: string): boolean {
  const details = (e as { details?: unknown })?.details;
  return !!details && typeof details === 'object' && (details as { code?: unknown }).code === code;
}
export const APP_CHECK_TRACKING_UNAVAILABLE = 'APP_CHECK_TRACKING_UNAVAILABLE';
export const TRY_AGAIN_MESSAGE = 'Landscape Logics couldn’t verify this request right now. Please try again in a moment.';
export const AI_LOCAL_FAILED = 'ai-local-failed';
export interface ApiKeyStatus {
  set: boolean;
  last4: string | null;
}
export const fetchApiKeyStatus = async (): Promise<ApiKeyStatus> => ({ set: false, last4: null });
export const saveApiKey = async (): Promise<ApiKeyStatus> => ({ set: true, last4: 'test' });
export const clearApiKey = async (): Promise<ApiKeyStatus> => ({ set: false, last4: null });
export async function fetchMapsKey(): Promise<string> {
  throw new ApiKeyMissingError();
}
export function forgetStoredMapsKey(): void {}
export interface LeadIntakeKeyStatus {
  set: boolean;
  last4: string | null;
  createdAt: number | null;
  lastUsedAt: number | null;
  url: string;
  key?: string;
}
export const leadIntakeKey = async (): Promise<LeadIntakeKeyStatus> => ({
  set: false, last4: null, createdAt: null, lastUsedAt: null, url: 'https://us-central1-demo.cloudfunctions.net/leadIntake',
});
export const redraftLead = async (): Promise<void> => {};
export const draftLeadReply = async (): Promise<{ text: string }> => ({ text: 'Hi, thanks for reaching out.' });
