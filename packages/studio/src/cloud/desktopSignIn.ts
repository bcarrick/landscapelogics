// Google sign-in where Firebase's popup can't be used: Landscape Logics for Windows, whose embedded browser Google refuses to
// sign in from. Google's page opens in the default browser and redirects to a one-time loopback listener in the app
// (apps/winui/LandscapeLogics.WinUI/Services/OAuthLoopback.cs, through @landscapelogics/platform). The code is exchanged with PKCE through the app's own HTTP client,
// and the resulting Google ID token signs in to Firebase, so the rest of the app sees the same user as on the web.
import { GoogleAuthProvider, signInWithCredential } from 'firebase/auth';
import { auth, DESKTOP_OAUTH_CLIENT_ID, DESKTOP_OAUTH_CLIENT_SECRET } from './firebase';
import { cancelOAuthLoopbackNative, nativeFetchBase64, oauthLoopbackNative } from '@landscapelogics/platform';

function base64Url(bytes: Uint8Array): string {
  let s = '';
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function randomString(bytes: number): string {
  return base64Url(crypto.getRandomValues(new Uint8Array(bytes)));
}

function decodeBase64Text(b64: string): string {
  const bin = atob(b64);
  const bytes = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
  return new TextDecoder().decode(bytes);
}

/** Signs in with Google through the default browser. Resolves without signing in if the person cancels. */
export async function signInWithGoogleDesktop(): Promise<void> {
  if (!DESKTOP_OAUTH_CLIENT_ID || !DESKTOP_OAUTH_CLIENT_SECRET) {
    throw new Error(
      'Desktop sign-in isn’t configured: this build has no Google OAuth client secret. Build it with VITE_LL_DESKTOP_OAUTH_CLIENT_SECRET set (see the README).',
    );
  }
  const verifier = randomString(32);
  const challenge = base64Url(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier))));
  const state = randomString(16);
  const params = new URLSearchParams({
    client_id: DESKTOP_OAUTH_CLIENT_ID,
    response_type: 'code',
    scope: 'openid email profile',
    code_challenge: challenge,
    code_challenge_method: 'S256',
    state,
    prompt: 'select_account',
  });
  // The listener's address replaces {redirect_uri} once it has a port.
  const redirect = await oauthLoopbackNative(`https://accounts.google.com/o/oauth2/v2/auth?${params}&redirect_uri={redirect_uri}`);
  if (redirect.error) {
    if (redirect.error === 'cancelled' || redirect.error === 'access_denied') return;
    throw new Error(`Google sign-in failed (${redirect.error}).`);
  }
  // A redirect without our state didn't come from the sign-in we started.
  if (!redirect.code || redirect.state !== state) throw new Error('Sign-in was interrupted. Try again.');

  const res = await nativeFetchBase64('https://oauth2.googleapis.com/token', {
    method: 'POST',
    contentType: 'application/x-www-form-urlencoded',
    timeoutSecs: 30,
    body: new URLSearchParams({
      code: redirect.code,
      client_id: DESKTOP_OAUTH_CLIENT_ID,
      client_secret: DESKTOP_OAUTH_CLIENT_SECRET,
      code_verifier: verifier,
      redirect_uri: redirect.redirect_uri,
      grant_type: 'authorization_code',
    }).toString(),
  });
  let tokens: { id_token?: string; access_token?: string; error?: string; error_description?: string } = {};
  try {
    tokens = JSON.parse(decodeBase64Text(res.base64));
  } catch {
    /* reported below */
  }
  if (res.status !== 200 || !tokens.id_token) {
    throw new Error(`Google sign-in failed: ${tokens.error_description || tokens.error || `HTTP ${res.status}`}.`);
  }
  await signInWithCredential(auth, GoogleAuthProvider.credential(tokens.id_token, tokens.access_token));
}

/** Stops a sign-in that is waiting for the browser. */
export function cancelDesktopSignIn(): void {
  void cancelOAuthLoopbackNative();
}
