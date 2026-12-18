// Node stand-in for src/cloud/firebase.ts (tests/support/cloudStubs.ts turns it on): no Firebase app, a signed-in
// test user, and nothing that reaches the network. Exports the same names the app imports.
export const DESKTOP_OAUTH_CLIENT_ID = 'test';
export const DESKTOP_OAUTH_CLIENT_SECRET = '';
export const OWNER_EMAIL = 'owner@example.com';
export const APP_CHECK_SITE_KEY = '';
export const EMULATOR_HOST: string | undefined = undefined;
export const app = { name: '[test]', options: {} } as any;
const user = { uid: 'test-user', email: 'designer@example.com', displayName: 'Test Designer', getIdToken: async () => 'test' };
export const auth = {
  currentUser: user,
  // firebase/auth's onAuthStateChanged(auth, cb) calls auth.onAuthStateChanged: report the test user once.
  onAuthStateChanged: (cb: (u: unknown) => void) => (queueMicrotask(() => cb(user)), () => undefined),
  onIdTokenChanged: (cb: (u: unknown) => void) => (queueMicrotask(() => cb(user)), () => undefined),
  authStateReady: async () => undefined,
} as any;
export const db = {} as any;
export const storage = {} as any;
