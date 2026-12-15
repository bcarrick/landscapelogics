// Phase 1 live tests: the real landscape-logics Cloud Functions (summarizeNotes, designGenerate, mapsKey), App Check
// enforcement, and the Google 3D Tiles and Street View access that Property Capture depends on.
// Run: node --test e2e/live/live.test.mjs   (env: see e2e/README.md, Live tests). Writes nothing to Firestore except
// the functions' own rate-limit counters for the test user (rateLimits/{bucket}_{uid}).
import { before, test } from 'node:test';
import assert from 'node:assert/strict';
import {
  SUMMARY_MODEL, TEST_SITE, appCheckToken, callFunction, env, mapsGet, mintCustomToken, parseExpectEnforced, secret,
  signIn, spend,
} from './lib.mjs';

const UID = env('LL_LIVE_TEST_UID');
const EMAIL = env('LL_LIVE_TEST_EMAIL').toLowerCase();
const DEBUG_TOKEN = secret(env('LL_LIVE_APPCHECK_DEBUG_TOKEN'));
const SERVICE_ACCOUNT = env('LL_LIVE_TEST_SERVICE_ACCOUNT');
const ACCESS_TOKEN = secret(env('GOOGLE_ACCESS_TOKEN'));
// Optional second test user on the access list with NO Google Maps key, for the "no key set" check.
const NO_KEY_UID = env('LL_LIVE_NO_KEY_UID', { required: false });
// The functions enforce App Check only when ENFORCE_APP_CHECK=true is deployed (apps/web/functions/src/guard.ts).
// Until then they run in monitoring mode: calls without a valid token are logged and still answered. The variable
// LL_LIVE_EXPECT_APP_CHECK_ENFORCED says which mode to expect: false checks monitoring mode, true (the default)
// checks that every function turns away a missing, forged or replayed token. Anything else stops the run, so a typo
// can't quietly test the wrong mode.
const EXPECT_ENFORCED = parseExpectEnforced(process.env.LL_LIVE_EXPECT_APP_CHECK_ENFORCED);
console.log('App Check: expecting ' + (EXPECT_ENFORCED ? 'enforcement' : 'monitoring mode'));
// Under enforcement the Firebase SDK refuses a missing or forged token itself ("Unauthenticated"), and guard.ts
// refuses a replayed one ("could not be verified (App Check)"). Both are UNAUTHENTICATED, as a sign-in refusal is,
// so these calls always carry the test user's valid ID token: then UNAUTHENTICATED can only mean App Check.
const APP_CHECK_REFUSAL = /^Unauthenticated$|could not be verified \(App Check\)/;
// Each function guarded by requireMember, with an input it refuses as INVALID_ARGUMENT once past the guard (free).
const GUARDED = [
  ['summarizeNotes', { text: '' }],
  ['designGenerate', { model: 'gemini-ultra' }],
  ['mapsKey', { purpose: 'everything' }],
  ['setApiKey', { key: 'not-a-key' }],
];

let session;
let captureKey = '';

const appCheck = () => appCheckToken(DEBUG_TOKEN);
const asUser = async () => ({ idToken: session.idToken, appCheck: await appCheck() });

before(async () => {
  session = await signIn(await mintCustomToken({ uid: UID, serviceAccount: SERVICE_ACCOUNT, accessToken: ACCESS_TOKEN }));
});

test('App Check: the CI debug token trades for a limited-use token', async () => {
  const token = await appCheck();
  assert.ok(token.length > 20);
});

test('Sign-in: the test user has the verified email the functions require', () => {
  assert.equal(session.uid, UID);
  assert.equal(session.email, EMAIL);
  assert.equal(session.emailVerified, true);
});

test('Refused: no sign-in', async () => {
  const r = await callFunction('summarizeNotes', { text: '' }, { appCheck: await appCheck() });
  assert.equal(r.ok, false);
  assert.equal(r.code, 'UNAUTHENTICATED', r.message);
});

test('Refused: a forged ID token', async () => {
  const r = await callFunction('summarizeNotes', { text: '' }, { idToken: 'not-a-token', appCheck: await appCheck() });
  assert.equal(r.ok, false);
  assert.equal(r.code, 'UNAUTHENTICATED', r.message);
});

/** A signed-in call with a bad App Check token: refused by the guard when enforced, else reaches the function. */
function expectAppCheck(r, what) {
  assert.equal(r.ok, false);
  if (EXPECT_ENFORCED) {
    assert.equal(r.code, 'UNAUTHENTICATED', 'App Check is not enforced: ' + what + ' reached the function (' + r.code + ': ' + r.message + ')');
    assert.match(r.message, APP_CHECK_REFUSAL, what + ' was refused, but not with an App Check refusal: ' + r.message);
  } else {
    assert.equal(r.code, 'INVALID_ARGUMENT', what + ': ' + r.code + ': ' + r.message
      + (r.code === 'UNAUTHENTICATED' ? ' (App Check looks enforced: set LL_LIVE_EXPECT_APP_CHECK_ENFORCED=true)' : ''));
  }
}

test('App Check: a call without a token is refused by every function (or, in monitoring mode, still answered)', async () => {
  for (const [name, data] of GUARDED) {
    expectAppCheck(await callFunction(name, data, { idToken: session.idToken }), name + ' without a token');
  }
  if (!EXPECT_ENFORCED) console.log('warning: App Check monitoring mode; calls without a token reached the functions');
});

test('App Check: a forged token is refused (or, in monitoring mode, still answered)', async () => {
  expectAppCheck(await callFunction('summarizeNotes', { text: '' }, { idToken: session.idToken, appCheck: 'not-an-app-check-token' }), 'a forged token');
});

test('App Check: a replayed token is refused (or, in monitoring mode, still answered)', async () => {
  const token = await appCheck();
  const first = await callFunction('summarizeNotes', { text: '' }, { idToken: session.idToken, appCheck: token });
  assert.equal(first.code, 'INVALID_ARGUMENT', 'first use should reach the function: ' + first.message);
  const again = await callFunction('summarizeNotes', { text: '' }, { idToken: session.idToken, appCheck: token });
  expectAppCheck(again, 'a replayed token');
});

test('Refused: invalid input (free; checked before any quota or Gemini call)', async () => {
  const empty = await callFunction('summarizeNotes', { text: '   ' }, await asUser());
  assert.equal(empty.code, 'INVALID_ARGUMENT');
  assert.equal(empty.message, 'Nothing to summarize.');
  const model = await callFunction('designGenerate', {
    model: 'gemini-ultra', systemInstruction: 'x', responseSchema: { type: 'object' }, contents: [{ role: 'user', parts: [{ text: 'hi' }] }],
  }, await asUser());
  assert.equal(model.code, 'INVALID_ARGUMENT');
  assert.match(model.message, /not available here/);
  const purpose = await callFunction('mapsKey', { purpose: 'everything' }, await asUser());
  assert.equal(purpose.code, 'INVALID_ARGUMENT');
  // Refused before anything is written, so the test user's own key is untouched.
  const badKey = await callFunction('setApiKey', { key: 'not-a-key' }, await asUser());
  assert.equal(badKey.code, 'INVALID_ARGUMENT');
});

test('Per-user keys: no key set is refused with api-key-missing (second test user without a key)', async (t) => {
  if (!NO_KEY_UID) return t.skip('LL_LIVE_NO_KEY_UID is not set (see e2e/README.md)');
  const other = await signIn(await mintCustomToken({ uid: NO_KEY_UID, serviceAccount: SERVICE_ACCOUNT, accessToken: ACCESS_TOKEN }));
  const status = await callFunction('apiKeyStatus', {}, { idToken: other.idToken, appCheck: await appCheck() });
  assert.equal(status.ok, true, status.code + ': ' + status.message);
  assert.deepEqual(status.result, { set: false, last4: null }, 'the no-key test user has a key; clear it in Settings');
  // Refused before the quota is taken, so this hands out nothing.
  const r = await callFunction('mapsKey', { purpose: 'capture' }, { idToken: other.idToken, appCheck: await appCheck() });
  assert.equal(r.ok, false);
  assert.equal(r.code, 'FAILED_PRECONDITION', r.message);
  assert.equal(r.message, 'Set up your API key in Settings first.');
  assert.deepEqual(r.details, { code: 'api-key-missing' });
});

test('AI summaries: summarizeNotes returns a field brief from Gemini', async () => {
  spend('gemini');
  const text = [
    'CI-TEST note 1: Client wants the front bed widened by 3 ft and a low boxwood border.',
    'CI-TEST note 2: Observed standing water near the downspout on the north side; slope about 1%.',
  ].join('\n\n');
  const r = await callFunction('summarizeNotes', { text }, await asUser());
  assert.equal(r.ok, true, r.code + ': ' + r.message);
  assert.equal(r.result.model, SUMMARY_MODEL);
  assert.ok(typeof r.result.summary === 'string' && r.result.summary.length > 20, 'summary is empty');
  console.log('summary length', r.result.summary.length);
});

test('AI design: designGenerate returns schema-shaped JSON', async () => {
  spend('gemini');
  const r = await callFunction('designGenerate', {
    model: 'gemini-3.1-flash-lite',
    systemInstruction: 'You are a test endpoint. Reply only with JSON that matches the schema.',
    responseSchema: { type: 'object', properties: { ok: { type: 'boolean' }, note: { type: 'string' } }, required: ['ok', 'note'] },
    thinking: false,
    contents: [{ role: 'user', parts: [{ text: 'Set ok to true and note to a three-word phrase about mulch.' }] }],
  }, await asUser());
  assert.equal(r.ok, true, r.code + ': ' + r.message);
  const parsed = JSON.parse(r.result.text);
  assert.equal(typeof parsed.ok, 'boolean');
  assert.equal(typeof parsed.note, 'string');
});

test('Maps: mapsKey hands out the test user\'s own key for capture and the browser map', async () => {
  const status = await callFunction('apiKeyStatus', {}, await asUser());
  assert.equal(status.ok, true, status.code + ': ' + status.message);
  assert.equal(status.result.set, true, 'the test user has no Google Maps key of their own (README, Per-user Maps keys)');
  assert.match(String(status.result.last4), /^[0-9A-Za-z_-]{4}$/);
  assert.equal(Object.keys(status.result).sort().join(), 'last4,set', 'apiKeyStatus must not return the key');
  spend('mapsKey');
  const capture = await callFunction('mapsKey', { purpose: 'capture' }, await asUser());
  assert.equal(capture.ok, true, capture.code + ': ' + capture.message);
  captureKey = secret(capture.result.key);
  assert.match(captureKey, /^AIza[0-9A-Za-z_-]{35}$/, 'capture key has an unexpected shape');
  assert.equal(capture.result.source, 'user', 'mapsKey used the shared key, not the test user\'s own');
  assert.equal(captureKey.slice(-4), status.result.last4, 'mapsKey handed out a key other than the test user\'s');
  spend('mapsKey');
  const browser = await callFunction('mapsKey', { purpose: 'browser' }, await asUser());
  assert.equal(browser.ok, true, browser.code + ': ' + browser.message);
  assert.match(secret(browser.result.key), /^AIza[0-9A-Za-z_-]{35}$/, 'browser key has an unexpected shape');
  assert.equal(browser.result.source, 'user');
  assert.equal(browser.result.key.slice(-4), status.result.last4);
});

test('3D maps: Google Photorealistic 3D Tiles root answers for the capture key', async (t) => {
  if (!captureKey) return t.skip('no capture key (mapsKey test failed)');
  spend('tilesRoot');
  const r = await mapsGet('https://tile.googleapis.com/v1/3dtiles/root.json?key=' + captureKey);
  assert.equal(r.status, 200, 'Map Tiles API: ' + r.text.replaceAll(captureKey, '[key]').slice(0, 300));
  assert.match(r.text, /[?&]session=/, 'root tileset names no session');
});

test('Street View: metadata for the test site is OK for the capture key (free call)', async (t) => {
  if (!captureKey) return t.skip('no capture key (mapsKey test failed)');
  const r = await mapsGet('https://maps.googleapis.com/maps/api/streetview/metadata?location=' + TEST_SITE.lat + ',' + TEST_SITE.lng + '&radius=200&key=' + captureKey);
  assert.equal(r.status, 200);
  const body = JSON.parse(r.text);
  assert.equal(body.status, 'OK', 'Street View metadata: ' + body.status + ' ' + (body.error_message ?? ''));
});
