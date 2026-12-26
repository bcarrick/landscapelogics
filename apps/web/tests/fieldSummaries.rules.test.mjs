// Firestore rules tests for reviewed field summaries (run: npm run test:rules — starts the Firestore emulator).
// Two member accounts (alice, bob), two projects each side, mobile-style saves, retries, design saves, tombstones.
import { readFileSync } from 'node:fs';
import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { doc, setDoc, getDoc, getDocs, updateDoc, deleteDoc, collection, query, orderBy, writeBatch, serverTimestamp, Timestamp } from 'firebase/firestore';

const PROJECT = 'demo-landscapelogics-rules';
let env;
const ALICE = { uid: 'alice', email: 'alice@example.com' };
const BOB = { uid: 'bob', email: 'bob@example.com' };
const as = (u) => env.authenticatedContext(u.uid, { email: u.email, email_verified: true }).firestore();
const summary = (text = 'Edged beds, mulched front. Client wants birch by the gate.') => ({
  schemaVersion: 1,
  text,
  visitId: 'visit-42',
  reviewedAt: serverTimestamp(),
});
const UUID1 = '6f1c2a5e-0b7d-4a8e-9a51-2f1d3c4b5a61';
const UUID2 = '9d3e7b10-4c2a-4f6e-8b1d-7a6c5e4d3b21';

before(async () => {
  env = await initializeTestEnvironment({ projectId: PROJECT, firestore: { rules: readFileSync('firestore.rules', 'utf8') } });
});
after(async () => env?.cleanup());
beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    for (const u of [ALICE, BOB]) await setDoc(doc(db, 'access', u.email), { role: 'member', email: u.email });
    const live = (id) => ({ meta: { id, name: id, modified: 1, objects: 0 }, modified: 1, version: 1, chunks: 1, deleted: false });
    for (const [uid, pid] of [['alice', 'p1'], ['alice', 'p2'], ['bob', 'p1'], ['bob', 'b2']]) {
      await setDoc(doc(db, 'users', uid, 'projects', pid), live(pid));
      await setDoc(doc(db, 'users', uid, 'projects', pid, 'chunks', '1_0'), { d: '{}' });
    }
    await setDoc(doc(db, 'users', 'alice', 'projects', 'gone'), { meta: { id: 'gone', name: '', modified: 2, objects: 0 }, modified: 2, version: 0, chunks: 0, deleted: true });
  });
});

const fsDoc = (db, uid, pid, id) => doc(db, 'users', uid, 'projects', pid, 'fieldSummaries', id);
const fsCol = (db, uid, pid) => collection(db, 'users', uid, 'projects', pid, 'fieldSummaries');

test('mobile-style save appears only under the correct account and project', async () => {
  const alice = as(ALICE);
  await assertSucceeds(setDoc(fsDoc(alice, 'alice', 'p1', UUID1), summary()));
  const mine = await getDocs(query(fsCol(alice, 'alice', 'p1'), orderBy('reviewedAt', 'desc')));
  assert.equal(mine.size, 1);
  assert.equal(mine.docs[0].id, UUID1);
  assert.equal(mine.docs[0].data().schemaVersion, 1);
  assert.ok(mine.docs[0].data().reviewedAt instanceof Timestamp);
  assert.equal((await getDocs(fsCol(alice, 'alice', 'p2'))).size, 0, 'other project of same account is empty');
  await env.withSecurityRulesDisabled(async (ctx) => {
    assert.equal((await getDocs(fsCol(ctx.firestore(), 'bob', 'p1'))).size, 0, 'same project id under another account is empty');
  });
  // Bob can't read or write Alice's summaries, even for a project id he also has.
  const bob = as(BOB);
  await assertFails(getDocs(fsCol(bob, 'alice', 'p1')));
  await assertFails(getDoc(fsDoc(bob, 'alice', 'p1', UUID1)));
  await assertFails(setDoc(fsDoc(bob, 'alice', 'p1', UUID2), summary()));
  await assertSucceeds(getDocs(fsCol(bob, 'bob', 'p1')));
});

test('retried save with the same UUID does not create a duplicate', async () => {
  const alice = as(ALICE);
  await assertSucceeds(setDoc(fsDoc(alice, 'alice', 'p1', UUID1), summary()));
  await assertFails(setDoc(fsDoc(alice, 'alice', 'p1', UUID1), summary()));
  await assertFails(setDoc(fsDoc(alice, 'alice', 'p1', UUID1), summary('edited text')));
  const all = await getDocs(fsCol(alice, 'alice', 'p1'));
  assert.equal(all.size, 1);
  assert.equal(all.docs[0].data().text, summary().text);
});

test('saving a design (chunks + project record) does not touch summaries', async () => {
  const alice = as(ALICE);
  await assertSucceeds(setDoc(fsDoc(alice, 'alice', 'p1', UUID1), summary()));
  await assertSucceeds(setDoc(fsDoc(alice, 'alice', 'p1', UUID2), summary('second visit')));
  const before = (await getDocs(fsCol(alice, 'alice', 'p1'))).docs.map((d) => [d.id, d.data()]);
  // Same steps as uploadProject in src/cloud/sync.ts: new chunks, project record, then old chunks removed.
  const b = writeBatch(alice);
  b.set(doc(alice, 'users', 'alice', 'projects', 'p1', 'chunks', '2_0'), { d: '{"objects":[]}' });
  await assertSucceeds(b.commit());
  await assertSucceeds(setDoc(doc(alice, 'users', 'alice', 'projects', 'p1'), { meta: { id: 'p1', name: 'p1', modified: 3, objects: 0 }, modified: 3, version: 2, chunks: 1, deleted: false }));
  await assertSucceeds(deleteDoc(doc(alice, 'users', 'alice', 'projects', 'p1', 'chunks', '1_0')));
  const after = (await getDocs(fsCol(alice, 'alice', 'p1'))).docs.map((d) => [d.id, d.data()]);
  assert.deepEqual(after, before);
  assert.equal(after.length, 2);
});

test('clients cannot update or delete summaries (recursive grant removed)', async () => {
  const alice = as(ALICE);
  await assertSucceeds(setDoc(fsDoc(alice, 'alice', 'p1', UUID1), summary()));
  await assertFails(updateDoc(fsDoc(alice, 'alice', 'p1', UUID1), { text: 'changed' }));
  await assertFails(setDoc(fsDoc(alice, 'alice', 'p1', UUID1), { text: 'x' }, { merge: true }));
  await assertFails(deleteDoc(fsDoc(alice, 'alice', 'p1', UUID1)));
});

test('summaries are closed for deleted (tombstoned) and missing projects', async () => {
  const alice = as(ALICE);
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(fsDoc(ctx.firestore(), 'alice', 'gone', UUID1), { schemaVersion: 1, text: 'old', visitId: 'v', reviewedAt: Timestamp.now() });
  });
  await assertFails(getDocs(fsCol(alice, 'alice', 'gone')));
  await assertFails(getDoc(fsDoc(alice, 'alice', 'gone', UUID1)));
  await assertFails(setDoc(fsDoc(alice, 'alice', 'gone', UUID2), summary()));
  await assertFails(setDoc(fsDoc(alice, 'alice', 'nope', UUID2), summary()));
  await assertFails(getDocs(fsCol(alice, 'alice', 'nope')));
});

test('field validation: exact keys, types, schemaVersion 1, reviewedAt == request.time', async () => {
  const alice = as(ALICE);
  const bad = [
    { ...summary(), extra: true },
    (({ visitId, ...r }) => r)(summary()),
    (({ text, ...r }) => r)(summary()),
    (({ reviewedAt, ...r }) => r)(summary()),
    { ...summary(), schemaVersion: 2 },
    { ...summary(), schemaVersion: 1.5 },
    { ...summary(), schemaVersion: '1' },
    { ...summary(), text: 42 },
    { ...summary(), text: '' },
    { ...summary(), visitId: 42 },
    { ...summary(), reviewedAt: Timestamp.fromMillis(Date.now() - 60_000) },
    { ...summary(), reviewedAt: 'today' },
  ];
  for (const [i, data] of bad.entries()) {
    await assertFails(setDoc(fsDoc(alice, 'alice', 'p1', `bad-${i}`), data));
  }
  let count = -1;
  await env.withSecurityRulesDisabled(async (ctx) => {
    count = (await getDocs(fsCol(ctx.firestore(), 'alice', 'p1'))).size;
  });
  assert.equal(count, 0, 'no invalid summary was written');
});

test('non-members and unverified accounts are refused', async () => {
  const mallory = env.authenticatedContext('mallory', { email: 'mallory@example.com', email_verified: true }).firestore();
  await assertFails(setDoc(fsDoc(mallory, 'mallory', 'p1', UUID1), summary()));
  const unverified = env.authenticatedContext('alice', { email: ALICE.email, email_verified: false }).firestore();
  await assertFails(getDocs(fsCol(unverified, 'alice', 'p1')));
  await assertFails(getDocs(fsCol(env.unauthenticatedContext().firestore(), 'alice', 'p1')));
});

test('existing project, chunk and client access still works for the owner only', async () => {
  const alice = as(ALICE);
  await assertSucceeds(getDocs(collection(alice, 'users', 'alice', 'projects')));
  await assertSucceeds(setDoc(doc(alice, 'users', 'alice', 'clients', 'c1'), { rec: null, modified: 1, deleted: true }));
  await assertSucceeds(getDoc(doc(alice, 'users', 'alice', 'projects', 'p1', 'chunks', '1_0')));
  await assertFails(getDocs(collection(as(BOB), 'users', 'alice', 'projects')));
  await assertFails(setDoc(doc(alice, 'users', 'alice', 'other', 'x'), { a: 1 }));
});
