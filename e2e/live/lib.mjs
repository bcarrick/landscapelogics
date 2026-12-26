// Live tests against the real landscape-logics project (Phase 1: the Cloud Functions that reach Gemini and Maps).
// No dependencies: plain fetch to Google's public REST endpoints, the same calls the Mac app makes
// (apps/mac/Sources/LandscapeLogicsCore/Cloud/AppCheck.swift, MapsKey.swift).
//
// Never print a token, ID token, App Check token or Maps key. Every derived secret goes through secret(), which
// tells GitHub Actions to mask it before anything could echo it.

import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

export const PROJECT_ID = 'landscape-logics';
export const PROJECT_NUMBER = '604835957340';
export const REGION = 'us-central1';
// Public web config, read from packages/studio/src/cloud/firebase.ts so it can't drift (a Firebase web API key is an
// identifier, not a secret, but checks.yml keeps API-key-shaped strings out of every other file).
const firebaseTs = readFileSync(fileURLToPath(new URL('../../packages/studio/src/cloud/firebase.ts', import.meta.url)), 'utf8');
const fromConfig = (name) => {
  const m = new RegExp(name + ": '([^']+)'").exec(firebaseTs);
  if (!m) throw new Error('Could not read ' + name + ' from packages/studio/src/cloud/firebase.ts');
  return m[1];
};
export const API_KEY = fromConfig('apiKey');
export const WEB_APP_ID = fromConfig('appId');
export const SUMMARY_MODEL = 'gemini-3.1-flash-lite';
/** Property Capture's test site (same point as e2e.yml's simulator location). */
export const TEST_SITE = { lat: 43.21225, lng: -77.42986 };

/** Per-run ceilings, well under the functions' per-person limits (apps/web/functions/README.md). */
export const BUDGET = { gemini: 2, mapsKey: 2, tilesRoot: 1 };
const spent = { gemini: 0, mapsKey: 0, tilesRoot: 0 };
export function spend(kind) {
  spent[kind] += 1;
  if (spent[kind] > BUDGET[kind]) throw new Error('Live test budget exceeded for ' + kind + ' (' + BUDGET[kind] + ' per run).');
}

export function env(name, { required = true } = {}) {
  const v = (process.env[name] ?? '').trim();
  if (!v && required) throw new Error('Missing ' + name + ' (see e2e/README.md, Live tests).');
  return v;
}

/**
 * LL_LIVE_EXPECT_APP_CHECK_ENFORCED as a boolean: unset or blank means true (expect enforcement), and only true or
 * false (any case) are accepted, so a typo stops the run instead of quietly testing the other mode.
 */
export function parseExpectEnforced(raw) {
  const v = String(raw ?? '').trim().toLowerCase();
  if (v === '' || v === 'true') return true;
  if (v === 'false') return false;
  throw new Error('LL_LIVE_EXPECT_APP_CHECK_ENFORCED must be true or false, not "' + String(raw).trim() + '".');
}

/** Masks a value in GitHub Actions logs and returns it. Outside Actions it prints nothing. */
export function secret(value) {
  if (value && process.env.GITHUB_ACTIONS === 'true') {
    for (const line of String(value).split(/\r?\n/)) if (line) process.stdout.write('::add-mask::' + line + '\n');
  }
  return value;
}

async function json(res) {
  const text = await res.text();
  try { return JSON.parse(text); } catch { return { raw: text.slice(0, 300) }; }
}

/**
 * A Firebase custom token for the test user, signed by the CI service account through the IAM Credentials API
 * (signJwt), the same thing firebase-admin's createCustomToken does without a key. accessToken is a Google access
 * token for that service account (google-github-actions/auth with token_format: access_token).
 */
export async function mintCustomToken({ uid, serviceAccount, accessToken }) {
  const now = Math.floor(Date.now() / 1000);
  const payload = {
    iss: serviceAccount,
    sub: serviceAccount,
    aud: 'https://identitytoolkit.googleapis.com/google.identity.identitytoolkit.v1.IdentityToolkit',
    iat: now,
    exp: now + 600,
    uid,
  };
  const res = await fetch('https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/' + encodeURIComponent(serviceAccount) + ':signJwt', {
    method: 'POST',
    headers: { Authorization: 'Bearer ' + accessToken, 'Content-Type': 'application/json' },
    body: JSON.stringify({ payload: JSON.stringify(payload) }),
  });
  const body = await json(res);
  if (!res.ok || !body.signedJwt) throw new Error('signJwt failed (HTTP ' + res.status + '): ' + (body.error?.message ?? body.raw ?? ''));
  return secret(body.signedJwt);
}

/** Signs in with the custom token; returns the ID token (masked) and the claims that matter to guard.ts. */
export async function signIn(customToken) {
  const res = await fetch('https://identitytoolkit.googleapis.com/v1/accounts:signInWithCustomToken?key=' + API_KEY, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ token: customToken, returnSecureToken: true }),
  });
  const body = await json(res);
  if (!res.ok || !body.idToken) throw new Error('signInWithCustomToken failed (HTTP ' + res.status + '): ' + (body.error?.message ?? body.raw ?? ''));
  secret(body.idToken);
  secret(body.refreshToken);
  const claims = JSON.parse(Buffer.from(body.idToken.split('.')[1], 'base64url').toString('utf8'));
  return { idToken: body.idToken, uid: claims.user_id, email: claims.email ?? null, emailVerified: claims.email_verified === true };
}

/** One limited-use App Check token from the CI debug token (Landscape Logics web, "CI live tests"). */
export async function appCheckToken(debugToken) {
  const res = await fetch('https://firebaseappcheck.googleapis.com/v1/projects/' + PROJECT_NUMBER + '/apps/' + WEB_APP_ID + ':exchangeDebugToken?key=' + API_KEY, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ debugToken, limitedUse: true }),
  });
  const body = await json(res);
  if (!res.ok || !body.token) {
    const err = new Error('exchangeDebugToken failed (HTTP ' + res.status + '): ' + (body.error?.message ?? body.raw ?? ''));
    err.status = res.status;
    throw err;
  }
  return secret(body.token);
}

/**
 * Calls a callable function over its HTTP protocol. Returns { ok, status, result } or { ok: false, status, code, message }.
 * The function's own error text is returned as is (it never contains a token).
 */
export async function callFunction(name, data, { idToken, appCheck } = {}) {
  const headers = { 'Content-Type': 'application/json' };
  if (idToken) headers.Authorization = 'Bearer ' + idToken;
  if (appCheck) headers['X-Firebase-AppCheck'] = appCheck;
  const res = await fetch('https://' + REGION + '-' + PROJECT_ID + '.cloudfunctions.net/' + name, {
    method: 'POST',
    headers,
    body: JSON.stringify({ data }),
  });
  const body = await json(res);
  if (res.ok && 'result' in body) return { ok: true, status: res.status, result: body.result };
  return {
    ok: false, status: res.status, code: body.error?.status ?? null, message: body.error?.message ?? body.raw ?? '',
    details: body.error?.details ?? null,
  };
}

/** Status and a short, key-free excerpt of a Google Maps Platform response. */
export async function mapsGet(url) {
  const res = await fetch(url);
  const text = await res.text();
  return { status: res.status, text };
}
