// Firestore rules tests for homeowner proposal links (run: npm run test:rules — starts the Firestore emulator).
// A member (alice) publishes; a stranger with no account (anon) views and sends feedback; another member (bob) can't
// touch alice's link.
import { readFileSync } from 'node:fs';
import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { doc, setDoc, getDoc, getDocs, updateDoc, deleteDoc, addDoc, collection, query, where, serverTimestamp } from 'firebase/firestore';

const PROJECT = 'demo-groundwork-rules';
let env;
const ALICE = { uid: 'alice', email: 'alice@example.com' };
const BOB = { uid: 'bob', email: 'bob@example.com' };
const as = (u) => env.authenticatedContext(u.uid, { email: u.email, email_verified: true }).firestore();
const anon = () => env.unauthenticatedContext().firestore();
const SID = 'AbCdEfGhIjKlMnOpQrStUvWx';
const share = (over = {}) => ({
  schemaVersion: 1,
  ownerUid: 'alice',
  clientId: 'cli1',
  title: 'Landscape design for Pat',
  clientName: 'Pat',
  company: 'Example Landscapes',
  designer: '',
  logo: '',
  message: 'Hi',
  showPrices: true,
  revoked: false,
  createdAt: 1,
  updatedAt: 1,
  options: [{ id: 'p1', label: 'Option A', tier: 'good', total: 1000, highlights: [], version: 5, chunks: 1 }],
  optionIds: ['p1'],
  ...over,
});
const fb = (over = {}) => ({ schemaVersion: 1, kind: 'comment', optionId: 'p1', name: 'Pat', text: 'Bigger patio?', createdAt: serverTimestamp(), ...over });

before(async () => {
  env = await initializeTestEnvironment({ projectId: PROJECT, firestore: { rules: readFileSync('firestore.rules', 'utf8') } });
});
after(async () => env?.cleanup());
beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    for (const u of [ALICE, BOB]) await setDoc(doc(db, 'access', u.email), { role: 'member', email: u.email });
  });
});

const publish = async () => {
  const a = as(ALICE);
  await assertSucceeds(setDoc(doc(a, 'shares', SID), share({ options: [], optionIds: [] })));
  await assertSucceeds(setDoc(doc(a, 'shares', SID, 'designs', 'p1_5_0'), { d: '{}' }));
  await assertSucceeds(setDoc(doc(a, 'shares', SID), share()));
};

test('a member publishes a link; anyone with it can read the share and its designs', async () => {
  await publish();
  await assertSucceeds(getDoc(doc(anon(), 'shares', SID)));
  await assertSucceeds(getDoc(doc(anon(), 'shares', SID, 'designs', 'p1_5_0')));
  // ...but can't list shares or designs, or change anything.
  await assertFails(getDocs(collection(anon(), 'shares')));
  await assertFails(getDocs(collection(anon(), 'shares', SID, 'designs')));
  await assertFails(updateDoc(doc(anon(), 'shares', SID), { revoked: true }));
  await assertFails(setDoc(doc(anon(), 'shares', SID, 'designs', 'p1_5_0'), { d: 'evil' }));
  // The owner finds their own link by client.
  const mine = await getDocs(query(collection(as(ALICE), 'shares'), where('ownerUid', '==', 'alice'), where('clientId', '==', 'cli1')));
  assert.equal(mine.size, 1);
});

test('people who are not members, or not the owner, cannot publish or edit', async () => {
  await assertFails(setDoc(doc(anon(), 'shares', SID), share()));
  await assertFails(setDoc(doc(as(BOB), 'shares', SID), share()), 'bob cannot publish as alice');
  await assertFails(setDoc(doc(as(ALICE), 'shares', 'short'), share()), 'id must be long and random-looking');
  await publish();
  await assertFails(updateDoc(doc(as(BOB), 'shares', SID), { revoked: true }));
  await assertFails(setDoc(doc(as(BOB), 'shares', SID, 'designs', 'x_1_0'), { d: '{}' }));
  await assertFails(deleteDoc(doc(as(BOB), 'shares', SID)));
  await assertFails(setDoc(doc(as(ALICE), 'shares', SID), share({ ownerUid: 'bob' })), 'cannot hand a link to someone else');
  await assertFails(getDocs(query(collection(as(BOB), 'shares'), where('ownerUid', '==', 'alice'))));
});

test('homeowners can leave valid feedback; only the owner reads it', async () => {
  await publish();
  await assertSucceeds(addDoc(collection(anon(), 'shares', SID, 'feedback'), fb()));
  await assertSucceeds(addDoc(collection(anon(), 'shares', SID, 'feedback'), fb({ kind: 'favorite', text: '' })));
  await assertSucceeds(addDoc(collection(anon(), 'shares', SID, 'feedback'), fb({ optionId: '' })));
  await assertFails(addDoc(collection(anon(), 'shares', SID, 'feedback'), fb({ optionId: 'not-an-option' })));
  await assertFails(addDoc(collection(anon(), 'shares', SID, 'feedback'), fb({ kind: 'favorite', optionId: '' })));
  await assertFails(addDoc(collection(anon(), 'shares', SID, 'feedback'), fb({ text: '' })));
  await assertFails(addDoc(collection(anon(), 'shares', SID, 'feedback'), fb({ text: 'x'.repeat(2001) })));
  await assertFails(addDoc(collection(anon(), 'shares', SID, 'feedback'), fb({ createdAt: 5 })));
  await assertFails(addDoc(collection(anon(), 'shares', SID, 'feedback'), fb({ extra: true })));
  await assertFails(addDoc(collection(anon(), 'shares', 'NoSuchShareXXXXXXXXXXXXX', 'feedback'), fb()));
  await assertFails(getDocs(collection(anon(), 'shares', SID, 'feedback')));
  await assertFails(getDocs(collection(as(BOB), 'shares', SID, 'feedback')));
  const all = await assertSucceeds(getDocs(collection(as(ALICE), 'shares', SID, 'feedback')));
  assert.equal(all.size, 3);
  const one = all.docs[0];
  await assertFails(updateDoc(doc(anon(), 'shares', SID, 'feedback', one.id), { text: 'changed' }));
  await assertFails(updateDoc(doc(as(ALICE), 'shares', SID, 'feedback', one.id), { text: 'changed' }));
});

test('a turned-off link hides everything from homeowners but not from the owner', async () => {
  await publish();
  await assertSucceeds(updateDoc(doc(as(ALICE), 'shares', SID), { revoked: true, updatedAt: 2 }));
  await assertFails(getDoc(doc(anon(), 'shares', SID)));
  await assertFails(getDoc(doc(anon(), 'shares', SID, 'designs', 'p1_5_0')));
  await assertFails(addDoc(collection(anon(), 'shares', SID, 'feedback'), fb()));
  await assertSucceeds(getDoc(doc(as(ALICE), 'shares', SID)));
  await assertSucceeds(getDoc(doc(as(ALICE), 'shares', SID, 'designs', 'p1_5_0')));
});

test('each person sets their own feedback email switch; nobody else reads or changes it', async () => {
  const pref = (over = {}) => ({ schemaVersion: 1, feedbackEmail: false, modified: 10, ...over });
  const ref = (db) => doc(db, 'users', 'alice', 'preferences', 'notifications');
  await assertSucceeds(setDoc(ref(as(ALICE)), pref()));
  await assertSucceeds(getDoc(ref(as(ALICE))));
  await assertSucceeds(setDoc(ref(as(ALICE)), pref({ feedbackEmail: true, modified: 11 })));
  // Older saves, wrong types and extra fields are refused.
  await assertFails(setDoc(ref(as(ALICE)), pref({ modified: 11 })));
  await assertFails(setDoc(ref(as(ALICE)), pref({ feedbackEmail: 'no', modified: 12 })));
  await assertFails(setDoc(ref(as(ALICE)), pref({ modified: 12, extra: 1 })));
  await assertFails(setDoc(doc(as(ALICE), 'users', 'alice', 'preferences', 'other'), pref()));
  await assertFails(getDoc(ref(as(BOB))));
  await assertFails(setDoc(ref(as(BOB)), pref({ modified: 20 })));
  await assertFails(getDoc(ref(anon())));
});

test('the feedback email records are closed to every client', async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'feedbackEmails', `${SID}_x`), { ownerUid: 'alice', status: 'sent' });
  });
  await assertFails(getDoc(doc(as(ALICE), 'feedbackEmails', `${SID}_x`)));
  await assertFails(setDoc(doc(as(ALICE), 'feedbackEmails', `${SID}_y`), { ownerUid: 'alice' }));
  await assertFails(getDoc(doc(anon(), 'feedbackEmails', `${SID}_x`)));
});
