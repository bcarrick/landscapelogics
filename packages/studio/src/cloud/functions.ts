// Groundwork's Cloud Functions (apps/web/functions), the only way the apps reach Gemini and the Google Maps key.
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

const getMapsKey = callable<Record<string, never>, { key: string }>('mapsKey');

/**
 * The Google Maps key for one capture (Street View Static, Maps Static and Map Tiles API). Keep it in memory for
 * that capture only; never save it.
 */
export async function fetchMapsKey(): Promise<string> {
  if (!auth.currentUser) throw new SignInRequiredError('Google Street View, Satellite and 3D views');
  try {
    const res = await getMapsKey({});
    return res.data.key;
  } catch (e) {
    const message = (e as Error)?.message ?? String(e);
    if (isAppCheckError(message)) throw new Error(appCheckMessage());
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
