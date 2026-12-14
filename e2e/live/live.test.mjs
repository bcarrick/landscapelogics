// Phase 1 live tests: the real landscape-logics Cloud Functions (summarizeNotes, designGenerate, mapsKey), App Check
// enforcement, and the Google 3D Tiles and Street View access that Property Capture depends on.
// Run: node --test e2e/live/live.test.mjs   (env: see e2e/README.md, Live tests). Writes nothing to Firestore except
// the functions' own rate-limit counters for the test user (rateLimits/{bucket}_{uid}).
import { before, test } from 'node:test';
import assert from 'node:assert/strict';
import {
  SUMMARY_MODEL, TEST_SITE, appCheckToken, callFunction, env, mapsGet, mintCustomToken, secret, signIn, spend,
} from './lib.mjs';

const UID = env('LL_LIVE_TEST_UID');
const EMAIL = env('LL_LIVE_TEST_EMAIL').toLowerCase();
const DEBUG_TOKEN = secret(env('LL_LIVE_APPCHECK_DEBUG_TOKEN'));
const SERVICE_ACCOUNT = env('LL_LIVE_TEST_SERVICE_ACCOUNT');
const ACCESS_TOKEN = secret(env('GOOGLE_ACCESS_TOKEN'));
// The functions enforce App Check only when ENFORCE_APP_CHECK=true is deployed (apps/web/functions/src/guard.ts).
// Until then they run in monitoring mode: calls without a valid token are logged and still answered. Set the
// repository variable LL_LIVE_EXPECT_APP_CHECK_ENFORCED=false to check monitoring mode instead of failing.
const EXPECT_ENFORCED = (process.env.LL_LIVE_EXPECT_APP_CHECK_ENFORCED ?? 'true').trim().toLowerCase() !== 'false';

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

test('App Check: a call without a token is refused (or, in monitoring mode, still answered)', async () => {
  const r = await callFunction('summarizeNotes', { text: '' }, { idToken: session.idToken });
  assert.equal(r.ok, false);
  if (EXPECT_ENFORCED) {
    assert.equal(r.code, 'UNAUTHENTICATED', 'App Check is not enforced on the functions: the call reached the function (' + r.code + ': ' + r.message + ')');
  } else {
    assert.equal(r.code, 'INVALID_ARGUMENT', r.message);
    console.log('warning: App Check monitoring mode; a call without a token reached the function');
  }
});

test('App Check: a replayed token is refused (or, in monitoring mode, still answered)', async () => {
  const token = await appCheck();
  const first = await callFunction('summarizeNotes', { text: '' }, { idToken: session.idToken, appCheck: token });
  assert.equal(first.code, 'INVALID_ARGUMENT', 'first use should reach the function: ' + first.message);
  const again = await callFunction('summarizeNotes', { text: '' }, { idToken: session.idToken, appCheck: token });
  assert.equal(again.ok, false);
  if (EXPECT_ENFORCED) {
    assert.equal(again.code, 'UNAUTHENTICATED', 'replayed App Check token was accepted (' + again.code + ': ' + again.message + ')');
  } else {
    assert.equal(again.code, 'INVALID_ARGUMENT', again.message);
  }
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

test('Maps: mapsKey hands out the capture key and the browser key', async () => {
  spend('mapsKey');
  const capture = await callFunction('mapsKey', { purpose: 'capture' }, await asUser());
  assert.equal(capture.ok, true, capture.code + ': ' + capture.message);
  captureKey = secret(capture.result.key);
  assert.match(captureKey, /^AIza[0-9A-Za-z_-]{35}$/, 'capture key has an unexpected shape');
  spend('mapsKey');
  const browser = await callFunction('mapsKey', { purpose: 'browser' }, await asUser());
  assert.equal(browser.ok, true, browser.code + ': ' + browser.message);
  assert.match(secret(browser.result.key), /^AIza[0-9A-Za-z_-]{35}$/, 'browser key has an unexpected shape');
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
