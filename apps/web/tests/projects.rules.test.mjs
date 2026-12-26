import { readFileSync } from 'node:fs';
import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { collection, deleteDoc, doc, getDoc, getDocs, setDoc } from 'firebase/firestore';

const PROJECT = 'demo-landscapelogics-rules';
const ALICE = { uid: 'alice', email: 'alice@example.com' };
const BOB = { uid: 'bob', email: 'bob@example.com' };
let env;
const ctx = (user) => env.authenticatedContext(user.uid, { email: user.email, email_verified: true });
const db = (user) => ctx(user).firestore();
const projectDoc = (firestore, owner, id = 'prj-1') => doc(firestore, 'users', owner, 'projects', id);
const chunkDoc = (firestore, owner, id = '1000_0') => doc(firestore, 'users', owner, 'projects', 'prj-1', 'chunks', id);
const record = (modified = 1000, over = {}) => ({
  meta: { id: 'prj-1', name: 'Juniper', modified, objects: 3 },
  modified,
  version: 900,
  chunks: 1,
  deleted: false,
  ...over,
});
const tombstone = (modified = 1100) => record(modified, {
  meta: { id: 'prj-1', name: '', modified, objects: 0 },
  version: 0,
  chunks: 0,
  deleted: true,
});

before(async () => {
  env = await initializeTestEnvironment({
    projectId: PROJECT,
    firestore: { rules: readFileSync('firestore.rules', 'utf8') },
  });
});
after(async () => env?.cleanup());
beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (context) => {
    const admin = context.firestore();
    for (const user of [ALICE, BOB]) await setDoc(doc(admin, 'access', user.email), { role: 'member', email: user.email });
    await setDoc(projectDoc(admin, 'alice'), record());
    await setDoc(chunkDoc(admin, 'alice'), { d: '{"format":"groundwork"}' });
  });
});

test('projects and chunks stay private to the owning account', async () => {
  await assertSucceeds(getDoc(projectDoc(db(ALICE), 'alice')));
  await assertSucceeds(getDocs(collection(db(ALICE), 'users', 'alice', 'projects')));
  await assertFails(getDoc(projectDoc(db(BOB), 'alice')));
  await assertFails(getDocs(collection(db(BOB), 'users', 'alice', 'projects')));
  await assertFails(getDoc(chunkDoc(db(BOB), 'alice')));
  await assertFails(setDoc(projectDoc(db(BOB), 'alice', 'prj-bob'), record(1200)));
});

test('project records enforce the cross-app schema and matching metadata', async () => {
  const alice = db(ALICE);
  const invalid = [
    { ...record(1101), unexpected: true },
    record(1101, { version: 0 }),
    record(1101, { chunks: 0 }),
    record(1101, { meta: { id: 'other', name: 'Wrong id', modified: 1101, objects: 1 } }),
    record(1101, { meta: { id: 'prj-1', name: 'Wrong time', modified: 1100, objects: 1 } }),
    record(1101, { meta: { id: 'prj-1', name: 'Bad objects', modified: 1101, objects: -1 } }),
  ];
  for (const data of invalid) await assertFails(setDoc(projectDoc(alice, 'alice'), data));
});

test('legacy numeric millisecond timestamps may be fractional, but counts remain integers', async () => {
  const alice = db(ALICE);
  await assertSucceeds(setDoc(projectDoc(alice, 'alice'), record(1000.25)));
  await assertFails(setDoc(projectDoc(alice, 'alice'), record(1001.5, { version: 900.5 })));
  await assertFails(setDoc(projectDoc(alice, 'alice'), record(1001.5, { chunks: 1.5 })));
  await assertFails(setDoc(projectDoc(alice, 'alice'), record(1001.5, {
    meta: { id: 'prj-1', name: 'Bad count', modified: 1001.5, objects: 1.5 },
  })));
  await assertFails(setDoc(projectDoc(alice, 'alice'), record(Number.POSITIVE_INFINITY)));
});

test('equal and stale project revisions cannot replace the cloud record; newer records can', async () => {
  const alice = db(ALICE);
  await assertFails(setDoc(projectDoc(alice, 'alice'), record(1000)));
  await assertFails(setDoc(projectDoc(alice, 'alice'), record(999)));
  await assertSucceeds(setDoc(projectDoc(alice, 'alice'), record(1001)));
  const current = await getDoc(projectDoc(alice, 'alice'));
  assert.equal(current.data().modified, 1001);
});

test('LWW tombstones are the only allowed deletion and cannot be followed by stale resurrection', async () => {
  const alice = db(ALICE);
  await assertFails(deleteDoc(projectDoc(alice, 'alice')));
  await assertSucceeds(setDoc(projectDoc(alice, 'alice'), tombstone(1100)));
  await assertFails(setDoc(projectDoc(alice, 'alice'), record(1099)));
  await assertSucceeds(setDoc(projectDoc(alice, 'alice'), record(1101)));
});

test('chunks have one bounded string field and safe versioned ids', async () => {
  const alice = db(ALICE);
  await assertSucceeds(setDoc(chunkDoc(alice, 'alice', '1001_1'), { d: '{"piece":true}' }));
  await assertFails(setDoc(chunkDoc(alice, 'alice', 'bad-id'), { d: 'x' }));
  await assertFails(setDoc(chunkDoc(alice, 'alice', '1001_bad'), { d: 'x' }));
  await assertFails(setDoc(chunkDoc(alice, 'alice', '1001_2'), { d: 'x', extra: 1 }));
  await assertFails(setDoc(chunkDoc(alice, 'alice', '1001_3'), { d: '' }));
});
