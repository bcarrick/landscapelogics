// Landscape Logics for Windows serves Studio from tauri.localhost, a host reCAPTCHA can't vouch for. Each Windows
// install makes its own App Check debug token and keeps it in this WebView's storage. Help → Copy App Check token for
// this PC (LandscapeLogics.WinUI/MainWindow.cs, through apps/winui/homeBridge.ts) puts it on the clipboard so an admin can
// register it under App Check → Apps → the web app → Manage debug tokens. Until it is registered, the Cloud Functions
// see the install's calls as unverified. A debug token is a secret: it is never logged or shown on screen and goes
// nowhere but App Check and that clipboard copy. This module imports nothing from Firebase, so the Mac interop bundle
// can include the error text that uses it.

const STORAGE_KEY = 'landscapelogics.appCheckDebugToken.v1';

/** True in Landscape Logics for Windows. */
export function isDesktopHost(): boolean {
  return typeof location !== 'undefined' && location.hostname === 'tauri.localhost';
}

let cached: string | null | undefined;

/** This Windows install's App Check debug token (made on first use), or null anywhere else. */
export function desktopAppCheckToken(): string | null {
  if (cached !== undefined) return cached;
  cached = null;
  if (!isDesktopHost()) return cached;
  try {
    let token = localStorage.getItem(STORAGE_KEY);
    if (!token) {
      token = crypto.randomUUID();
      localStorage.setItem(STORAGE_KEY, token);
    }
    cached = token;
  } catch {
    /* storage unavailable: the install stays unverified */
  }
  return cached;
}

/** The functions' own App Check refusal, or the Firebase SDK's. */
export function isAppCheckError(message: string): boolean {
  return /appCheck\/|App attestation failed|app check token|could not be verified \(App Check\)/i.test(message);
}

/** What to tell the person when App Check turns a request away. */
export function appCheckMessage(): string {
  if (desktopAppCheckToken()) {
    return 'Landscape Logics couldn’t verify this Windows install (Firebase App Check). Choose Help → Copy App Check token for this PC, and have an admin add it in the Firebase console under App Check → Apps → the web app → Manage debug tokens. Treat the token like a password.';
  }
  return 'Firebase App Check rejected the request. On app.landscapelogics.com, reload and try again. On localhost, register this browser’s debug token (see the browser console) under App Check → Manage debug tokens.';
}
