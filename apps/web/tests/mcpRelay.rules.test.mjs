// Firestore + Storage rules tests for the MCP cloud relay (run: npm run test:rules).
// The signed-in person and that person's paired connector share relay documents; nobody else can.
import { readFileSync } from 'node:fs';
import { test, before, after, beforeEach } from 'node:test';
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { doc, setDoc, getDoc, updateDoc, deleteDoc } from 'firebase/firestore';
import { ref, uploadBytes, getBytes, deleteObject } from 'firebase/storage';

const PROJECT = 'demo-landscapelogics-rules';
let env;
const ALICE = { uid: 'alice', email: 'alice@example.com' };
const BOB = { uid: 'bob', email: 'bob@example.com' };
const ctx = (u, claims = {}) => env.authenticatedContext(u.uid, { email: u.email, email_verified: true, ...claims });
const fs = (u, claims) => ctx(u, claims).firestore();
const relay = (ownerUid, pairing = 'pairalice01') =>
  env.authenticatedContext(`relay_${pairing}`, { mcpRelay: true, ownerUid, pairingId: pairing });

const channels = { claude: true, chatgpt: false, gemini: true, grok: false, copilot: false };
const appPresence = (sessionId = 'tabsession1') => ({
  schemaVersion: 1,
  sessionId,
  heartbeat: Date.now(),
  project: 'Backyard',
  tools: ['get_design', 'render_3d'],
  channels,
});
const connector = (channel = 'gemini') => ({
  schemaVersion: 1,
  channel,
  sessionId: 'connsession1',
  heartbeat: Date.now(),
  version: '0.2.0',
  mcpClient: 'Antigravity',
});
const pendingCall = (id = 'call-round1', channel = 'gemini') => ({
  schemaVersion: 1,
  id,
  channel,
  tool: 'get_design',
  argsJson: '{}',
  status: 'pending',
  timeoutMs: 60000,
  createdAt: Date.now(),
  connectorSessionId: 'connsession1',
  appSessionId: null,
  resultJson: null,
  resultPath: null,
  imagePath: null,
  imageMimeType: null,
  error: null,
  finishedAt: null,
});
const JPEG = new Uint8Array([0xff, 0xd8, 0xff]);

before(async () => {
  env = await initializeTestEnvironment({
    projectId: PROJECT,
    firestore: { rules: readFileSync('firestore.rules', 'utf8') },
    storage: { rules: readFileSync('storage.rules', 'utf8') },
  });
});
after(async () => env?.cleanup());
beforeEach(async () => {
  await env.clearFirestore();
  await env.clearStorage();
  await env.withSecurityRulesDisabled(async (c) => {
    for (const u of [ALICE, BOB]) await setDoc(doc(c.firestore(), 'access', u.email), { role: 'member', email: u.email });
    await setDoc(doc(c.firestore(), 'mcpRelayKeys', 'abc'), { uid: 'alice', last4: 'wxyz' });
  });
});

test('pairing key hashes are closed to every client', async () => {
  await assertFails(getDoc(doc(fs(ALICE), 'mcpRelayKeys', 'abc')));
  await assertFails(setDoc(doc(fs(ALICE), 'mcpRelayKeys', 'def'), { uid: 'alice' }));
  await assertFails(getDoc(doc(relay('alice').firestore(), 'mcpRelayKeys', 'abc')));
});

test('the owner writes app presence; the paired relay reads it; another account cannot', async () => {
  await assertSucceeds(setDoc(doc(fs(ALICE), 'users', 'alice', 'mcpRelay', 'app'), appPresence()));
  await assertSucceeds(getDoc(doc(relay('alice').firestore(), 'users', 'alice', 'mcpRelay', 'app')));
  await assertFails(getDoc(doc(fs(BOB), 'users', 'alice', 'mcpRelay', 'app')));
  await assertFails(setDoc(doc(fs(BOB), 'users', 'alice', 'mcpRelay', 'app'), appPresence()));
  await assertFails(setDoc(doc(relay('alice').firestore(), 'users', 'alice', 'mcpRelay', 'app'), appPresence('relaytabs1')));
  await assertFails(setDoc(doc(fs(ALICE), 'users', 'alice', 'mcpRelay', 'pairing'), { schemaVersion: 1, last4: 'abcd', createdAt: 1, lastUsedAt: null, revoked: false }));
});

test('only the paired relay writes connector presence for that account', async () => {
  await assertSucceeds(setDoc(doc(relay('alice').firestore(), 'users', 'alice', 'mcpRelayConnectors', 'gemini'), connector()));
  await assertSucceeds(getDoc(doc(fs(ALICE), 'users', 'alice', 'mcpRelayConnectors', 'gemini')));
  await assertFails(setDoc(doc(fs(ALICE), 'users', 'alice', 'mcpRelayConnectors', 'gemini'), connector()));
  await assertFails(setDoc(doc(relay('bob').firestore(), 'users', 'alice', 'mcpRelayConnectors', 'gemini'), connector()));
  await assertFails(getDoc(doc(relay('bob').firestore(), 'users', 'alice', 'mcpRelayConnectors', 'gemini')));
});

test('tool calls: relay creates, owner finishes, the other account is isolated', async () => {
  const aliceRelay = relay('alice').firestore();
  const created = pendingCall();
  await assertSucceeds(setDoc(doc(aliceRelay, 'users', 'alice', 'mcpRelayCalls', 'call-round1'), created));
  await assertFails(setDoc(doc(fs(ALICE), 'users', 'alice', 'mcpRelayCalls', 'call-owner1'), pendingCall('call-owner1')));
  await assertFails(getDoc(doc(fs(BOB), 'users', 'alice', 'mcpRelayCalls', 'call-round1')));
  await assertFails(getDoc(doc(relay('bob').firestore(), 'users', 'alice', 'mcpRelayCalls', 'call-round1')));

  const done = {
    ...created,
    status: 'done',
    appSessionId: 'tabsession1',
    resultJson: JSON.stringify({ text: 'ok' }),
    finishedAt: Date.now(),
  };
  await assertSucceeds(updateDoc(doc(fs(ALICE), 'users', 'alice', 'mcpRelayCalls', 'call-round1'), done));
  await assertSucceeds(getDoc(doc(aliceRelay, 'users', 'alice', 'mcpRelayCalls', 'call-round1')));
  await assertFails(updateDoc(doc(aliceRelay, 'users', 'alice', 'mcpRelayCalls', 'call-round1'), { ...done, resultJson: JSON.stringify({ text: 'hijack' }) }));
  await assertSucceeds(deleteDoc(doc(aliceRelay, 'users', 'alice', 'mcpRelayCalls', 'call-round1')));
});

test('the relay cannot read the owner’s projects', async () => {
  await env.withSecurityRulesDisabled(async (c) => {
    await setDoc(doc(c.firestore(), 'users', 'alice'), { n: 1 });
  });
  await assertFails(getDoc(doc(relay('alice').firestore(), 'users', 'alice')));
});

test('large JPEG results: owner writes Storage, paired relay reads, others cannot', async () => {
  const path = 'users/alice/mcpRelay/call-round1.jpg';
  await assertSucceeds(uploadBytes(ref(ctx(ALICE).storage(), path), JPEG, { contentType: 'image/jpeg' }));
  await assertSucceeds(getBytes(ref(relay('alice').storage(), path)));
  await assertFails(getBytes(ref(ctx(BOB).storage(), path)));
  await assertFails(getBytes(ref(relay('bob').storage(), path)));
  await assertFails(uploadBytes(ref(relay('alice').storage(), path), JPEG, { contentType: 'image/jpeg' }));
  await assertSucceeds(deleteObject(ref(relay('alice').storage(), path)));
});
