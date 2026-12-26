// Firestore rules tests for Settings → AI Routing (run: npm run test:rules — starts the emulators).
// users/{uid}/preferences/aiRouting: per AI feature, Gemini or the designer's own endpoint. Everything here is fictional.
import { readFileSync } from 'node:fs';
import { test, before, after, beforeEach } from 'node:test';
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { doc, setDoc, getDoc, deleteDoc } from 'firebase/firestore';

const PROJECT = 'demo-landscapelogics-rules';
let env;
const ALICE = { uid: 'alice', email: 'alice@example.com' };
const BOB = { uid: 'bob', email: 'bob@example.com' };
const STRANGER = { uid: 'eve', email: 'eve@example.com' };
const fs = (u) => env.authenticatedContext(u.uid, { email: u.email, email_verified: true }).firestore();
const ref = (db, uid = 'alice') => doc(db, 'users', uid, 'preferences', 'aiRouting');

const FEATURES = ['designGenerate', 'summarizeNotes', 'leadRead', 'leadDraft', 'leadReplyDraft'];
const routing = (over = {}, features = {}) => ({
  schemaVersion: 1,
  fallbackToGemini: true,
  localTimeoutMs: 45000,
  localReasoningEffort: 'low',
  features: Object.fromEntries(FEATURES.map((f) => [f, { route: 'gemini', geminiModel: 'auto', localModel: 'fast', ...(features[f] ?? {}) }])),
  modified: 1700000000000,
  ...over,
});

before(async () => {
  env = await initializeTestEnvironment({ projectId: PROJECT, firestore: { rules: readFileSync('firestore.rules', 'utf8') } });
});
after(async () => env?.cleanup());
beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (c) => {
    for (const u of [ALICE, BOB]) await setDoc(doc(c.firestore(), 'access', u.email), { role: 'member', email: u.email });
  });
});

test('a member saves and reads their own AI routing', async () => {
  const db = fs(ALICE);
  await assertSucceeds(setDoc(ref(db), routing({}, { designGenerate: { route: 'local', localModel: 'muse-glimmer-1.5' } })));
  await assertSucceeds(getDoc(ref(db)));
  await assertSucceeds(setDoc(ref(db), routing({ modified: 1700000000001, localReasoningEffort: 'high' }, { summarizeNotes: { geminiModel: 'gemini-3.8-flash', localModel: 'org/qwen3.8-27b:q4' } })));
});

test('nobody else reads or writes it, and it is never deleted', async () => {
  await assertSucceeds(setDoc(ref(fs(ALICE)), routing()));
  await assertFails(getDoc(ref(fs(BOB))));
  await assertFails(setDoc(ref(fs(BOB)), routing({ modified: 1700000000005 })));
  await assertFails(setDoc(ref(fs(STRANGER), 'eve'), routing()));
  await assertFails(deleteDoc(ref(fs(ALICE))));
});

test('an older save never replaces a newer one', async () => {
  const db = fs(ALICE);
  await assertSucceeds(setDoc(ref(db), routing({ modified: 1700000000010 })));
  await assertFails(setDoc(ref(db), routing({ modified: 1700000000009 })));
  await assertFails(setDoc(ref(db), routing({ modified: 1700000000010 })));
});

test('the shape is strict: routes, Gemini models, timeout, effort, features and keys', async () => {
  const db = fs(ALICE);
  const bad = [
    routing({ schemaVersion: 2 }),
    routing({ fallbackToGemini: 'yes' }),
    routing({ localTimeoutMs: 4999 }),
    routing({ localTimeoutMs: 120001 }),
    routing({ localTimeoutMs: 45000.5 }),
    routing({ localReasoningEffort: 'xhigh' }),
    routing({ apiKey: 'sk-should-never-be-here' }),
    routing({ baseUrl: 'https://llm.example.com/v1' }),
    routing({}, { designGenerate: { route: 'openai' } }),
    routing({}, { leadRead: { geminiModel: 'gemini-9-ultra' } }),
    routing({}, { leadDraft: { localModel: '' } }),
    routing({}, { leadDraft: { localModel: 'has space' } }),
    routing({}, { leadDraft: { localModel: 'x'.repeat(201) } }),
    routing({}, { leadReplyDraft: { extra: true } }),
  ];
  const missingFeature = routing();
  delete missingFeature.features.leadReplyDraft;
  const extraFeature = routing();
  extraFeature.features.walkTalk = { route: 'gemini', geminiModel: 'auto', localModel: 'fast' };
  const noModified = routing();
  delete noModified.modified;
  for (const d of [...bad, missingFeature, extraFeature, noModified]) await assertFails(setDoc(ref(db), d));
  await assertSucceeds(setDoc(ref(db), routing()));
});
