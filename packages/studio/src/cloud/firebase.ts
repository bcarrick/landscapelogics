// Firebase setup: Google sign-in (Auth), per-user cloud storage (Firestore) and files (Storage).
//
// The web config below is public by design: Firebase protects data with security rules (firestore.rules),
// not by hiding this key. Who may sign in is the owner below plus the people on the access list in Firestore
// (access/{email}), which admins edit from the app's Manage access screen; firestore.rules enforces it.
import { initializeApp } from 'firebase/app';
import { initializeAppCheck, ReCaptchaEnterpriseProvider } from 'firebase/app-check';
import { connectAuthEmulator, getAuth } from 'firebase/auth';
import { connectFirestoreEmulator, initializeFirestore, persistentLocalCache, persistentMultipleTabManager } from 'firebase/firestore';
import { connectStorageEmulator, getStorage } from 'firebase/storage';
import { desktopAppCheckToken } from './appCheckToken';

const firebaseConfig = {
  apiKey: 'AIzaSyBEScI1v5FL1dj4bnzBAa6Z1iMUIt2DUGg',
  // Sign in through the app's own domain when served there, so the redirect fallback isn't cross-site
  // (browsers partition storage for landscape-logics.firebaseapp.com and the sign-in loops back).
  authDomain: typeof location !== 'undefined' && location.hostname === 'app.landscapelogics.com'
    ? 'app.landscapelogics.com'
    : 'landscape-logics.firebaseapp.com',
  projectId: 'landscape-logics',
  storageBucket: 'landscape-logics.firebasestorage.app',
  messagingSenderId: '604835957340',
  appId: '1:604835957340:web:258718b2a7128d5b153499',
};

/**
 * Google sign-in in Landscape Logics for Windows (src/cloud/desktopSignIn.ts) uses an OAuth client of type "Desktop app" in
 * this Firebase project's Google Cloud console (APIs & Services > Credentials). The client ID is public. The client
 * secret is not committed: Vite injects it at build time from VITE_LL_DESKTOP_OAUTH_CLIENT_SECRET (the gitignored
 * .env.local at the repository root, or the build's environment; CI passes the LL_DESKTOP_OAUTH_CLIENT_SECRET Actions
 * secret). Without it the build works and desktop sign-in says it isn't configured.
 */
export const DESKTOP_OAUTH_CLIENT_ID = '604835957340-duj7dean02o98b4oldabsbt021hib1j3.apps.googleusercontent.com';
export const DESKTOP_OAUTH_CLIENT_SECRET = ((import.meta.env.VITE_LL_DESKTOP_OAUTH_CLIENT_SECRET as string | undefined) ?? '').trim();

/** Always allowed and always an admin (also hard-coded in firestore.rules, so the list can't lock it out). */
export const OWNER_EMAIL = 'armstrongpropertycareco@gmail.com';

export const app = initializeApp(firebaseConfig);

/**
 * App Check proves requests come from this web app: Firestore, Storage and the Cloud Functions that reach Gemini and
 * the Google Maps key (cloud/functions.ts) check it. reCAPTCHA Enterprise site key from the Firebase console
 * (Security → App Check → Apps → this web app); a site key is public by design. On localhost the debug provider is
 * used instead: the browser console prints a debug token to register under Manage debug tokens. Landscape Logics for
 * Windows uses a debug token of its own per install (cloud/appCheckToken.ts).
 */
export const APP_CHECK_SITE_KEY = '6Lda30UuAAAAAJ9JP-yuoAl_S4Mc8tkHXgX4tZBf';
const isLocal = /^(localhost|127\.0\.0\.1|\[::1\])$/.test(location.hostname);
const desktopToken = desktopAppCheckToken();
if (desktopToken) (self as any).FIREBASE_APPCHECK_DEBUG_TOKEN = desktopToken;
else if (isLocal) (self as any).FIREBASE_APPCHECK_DEBUG_TOKEN = true;
// Local testing only: `VITE_FIRESTORE_EMULATOR=127.0.0.1:8080 npm run dev` talks to the Firestore emulator instead
// (no App Check there). `VITE_FIREBASE_EMULATORS=127.0.0.1 npm run dev` uses the Auth, Firestore and Storage emulators
// on their default ports, and sign-in becomes an emulator-only test account (end-to-end tests, e2e/README.md). Both
// exist only in the dev server: production builds drop them.
export const EMULATOR_HOST = import.meta.env.DEV ? ((import.meta.env.VITE_FIREBASE_EMULATORS as string | undefined) || undefined) : undefined;
const emulator = import.meta.env.DEV
  ? (EMULATOR_HOST ? `${EMULATOR_HOST}:8080` : (import.meta.env.VITE_FIRESTORE_EMULATOR as string | undefined))
  : undefined;
if ((APP_CHECK_SITE_KEY || isLocal || desktopToken) && !emulator) {
  initializeAppCheck(app, { provider: new ReCaptchaEnterpriseProvider(APP_CHECK_SITE_KEY || 'debug'), isTokenAutoRefreshEnabled: true });
}
export const auth = getAuth(app);
// Firestore keeps its own offline copy, so edits made without a connection upload when it comes back.
export const db = initializeFirestore(app, {
  // Project records have optional fields (client, address...) that are undefined when blank; leave them out.
  ignoreUndefinedProperties: true,
  localCache: persistentLocalCache({ tabManager: persistentMultipleTabManager() }),
});
if (emulator) {
  const [host, port] = emulator.split(':');
  connectFirestoreEmulator(db, host, Number(port));
}
// Files too big for Firestore (Landscape Logics Field visit packages). Rules: storage.rules.
export const storage = getStorage(app);
if (EMULATOR_HOST) {
  connectAuthEmulator(auth, `http://${EMULATOR_HOST}:9099`, { disableWarnings: true });
  connectStorageEmulator(storage, EMULATOR_HOST, 9199);
}
