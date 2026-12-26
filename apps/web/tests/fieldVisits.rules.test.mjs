// Firestore + Storage rules tests for Field visits (run: npm run test:rules — starts both emulators).
// Two member accounts (alice, bob) with visits under the same visit id; a non-member; an unverified account.
import { readFileSync } from 'node:fs';
import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { doc, setDoc, getDoc, getDocs, updateDoc, deleteDoc, collection, query, orderBy, serverTimestamp, Timestamp } from 'firebase/firestore';
import { ref, uploadBytes, getBytes, deleteObject } from 'firebase/storage';

const PROJECT = 'demo-landscapelogics-rules';
let env;
const ALICE = { uid: 'alice', email: 'alice@example.com' };
const BOB = { uid: 'bob', email: 'bob@example.com' };
const ctx = (u, verified = true) => env.authenticatedContext(u.uid, { email: u.email, email_verified: verified });
const fs = (u) => ctx(u).firestore();
const st = (u) => ctx(u).storage();
const visit = (over = {}) => ({ schemaVersion: 1, title: 'Juniper Lane backyard', revision: 1, projectId: '', updatedAt: serverTimestamp(), bytes: 4, packageId: 'pkg-1.zip', ...over });
const ZIP = new Uint8Array([0x50, 0x4b, 0x05, 0x06]);

const vDoc = (db, uid, id = 'visit-1') => doc(db, 'users', uid, 'fieldVisits', id);
const vCol = (db, uid) => collection(db, 'users', uid, 'fieldVisits');
const pkg = (storage, uid, visitId = 'visit-1', packageId = 'pkg-1.zip') => ref(storage, `users/${uid}/fieldVisits/${visitId}/${packageId}`);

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
    const db = c.firestore();
    for (const u of [ALICE, BOB]) await setDoc(doc(db, 'access', u.email), { role: 'member', email: u.email });
    // Same visit id under both accounts, with different content.
    await setDoc(vDoc(db, 'alice'), { ...visit(), title: 'Alice visit', updatedAt: Timestamp.fromMillis(2000) });
    await setDoc(vDoc(db, 'alice', 'visit-0'), { ...visit(), title: 'Alice older', updatedAt: Timestamp.fromMillis(1000) });
    await setDoc(vDoc(db, 'bob'), { ...visit(), title: 'Bob visit', updatedAt: Timestamp.fromMillis(3000) });
    await uploadBytes(pkg(c.storage(), 'alice'), ZIP);
    await uploadBytes(pkg(c.storage(), 'bob'), new Uint8Array([1, 2, 3]));
  });
});

test('each account lists only its own visits, newest first', async () => {
  const mine = await assertSucceeds(getDocs(query(vCol(fs(ALICE), 'alice'), orderBy('updatedAt', 'desc'))));
  assert.deepEqual(mine.docs.map((d) => d.data().title), ['Alice visit', 'Alice older']);
  const bobs = await assertSucceeds(getDocs(vCol(fs(BOB), 'bob')));
  assert.deepEqual(bobs.docs.map((d) => d.data().title), ['Bob visit']);
});

test('another account cannot read, list, write or delete my visits', async () => {
  const bob = fs(BOB);
  await assertFails(getDocs(vCol(bob, 'alice')));
  await assertFails(getDoc(vDoc(bob, 'alice')));
  await assertFails(setDoc(vDoc(bob, 'alice', 'visit-9'), visit()));
  await assertFails(updateDoc(vDoc(bob, 'alice'), { revision: 5 }));
  await assertFails(deleteDoc(vDoc(bob, 'alice')));
});

test('another account cannot download, replace or delete my packages', async () => {
  const bob = st(BOB);
  await assertFails(getBytes(pkg(bob, 'alice')));
  await assertFails(uploadBytes(pkg(bob, 'alice'), ZIP));
  await assertFails(deleteObject(pkg(bob, 'alice')));
  const mine = await assertSucceeds(getBytes(pkg(st(ALICE), 'alice')));
  assert.deepEqual(new Uint8Array(mine), ZIP);
});

test('non-members, unverified and signed-out users get nothing', async () => {
  const mallory = { uid: 'mallory', email: 'mallory@example.com' };
  await assertFails(getDocs(vCol(fs(mallory), 'mallory')));
  await assertFails(setDoc(vDoc(fs(mallory), 'mallory'), visit()));
  await assertFails(uploadBytes(pkg(st(mallory), 'mallory'), ZIP));
  await assertFails(getDocs(vCol(ctx(ALICE, false).firestore(), 'alice')));
  await assertFails(getBytes(pkg(ctx(ALICE, false).storage(), 'alice')));
  await assertFails(getDocs(vCol(env.unauthenticatedContext().firestore(), 'alice')));
  await assertFails(getBytes(pkg(env.unauthenticatedContext().storage(), 'alice')));
});

test('phone-style save and revision bump are accepted; going back a revision is not', async () => {
  const alice = fs(ALICE);
  await assertSucceeds(setDoc(vDoc(alice, 'alice', 'visit-2'), visit({ projectId: 'prj_maple' })));
  await assertSucceeds(setDoc(vDoc(alice, 'alice', 'visit-2'), visit({ revision: 2, packageId: 'pkg-2.zip' })));
  await assertFails(setDoc(vDoc(alice, 'alice', 'visit-2'), visit({ revision: 1 })));
  await assertSucceeds(uploadBytes(pkg(st(ALICE), 'alice', 'visit-2', 'pkg-2.zip'), ZIP));
  await assertSucceeds(deleteDoc(vDoc(alice, 'alice', 'visit-2')));
});

test('Studio can mark the revision it opened as seen, and only that', async () => {
  const alice = fs(ALICE);
  await assertSucceeds(updateDoc(vDoc(alice, 'alice'), { seenRevision: 1 }));
  await assertFails(updateDoc(vDoc(alice, 'alice'), { seenRevision: 2 }), 'not past the saved revision');
  await assertFails(updateDoc(vDoc(alice, 'alice'), { seenRevision: 0 }));
  await assertFails(updateDoc(vDoc(alice, 'alice'), { seenRevision: '1' }));
  await assertFails(updateDoc(vDoc(alice, 'alice'), { seenRevision: 1, title: 'Renamed' }));
  await assertFails(updateDoc(vDoc(fs(BOB), 'alice'), { seenRevision: 1 }));
  // The phone's next save replaces the document without it.
  await assertSucceeds(setDoc(vDoc(alice, 'alice'), visit({ revision: 2, packageId: 'pkg-2.zip' })));
  const snap = await getDoc(vDoc(alice, 'alice'));
  assert.equal(snap.data().seenRevision, undefined);
});

test('version 1 field validation', async () => {
  const alice = fs(ALICE);
  const bad = [
    { ...visit(), extra: 1 },
    (({ packageId, ...r }) => r)(visit()),
    visit({ schemaVersion: 2 }),
    visit({ revision: 0 }),
    visit({ revision: '1' }),
    visit({ title: 5 }),
    visit({ projectId: null }),
    visit({ projectId: 'a/b' }),
    visit({ bytes: -1 }),
    visit({ packageId: '../x.zip' }),
    visit({ packageId: '..' }),
    visit({ updatedAt: Timestamp.fromMillis(1) }),
  ];
  for (const [i, data] of bad.entries()) await assertFails(setDoc(vDoc(alice, 'alice', `bad-${i}`), data));
});

test('only package paths under fieldVisits are open, and only to their owner', async () => {
  await assertFails(uploadBytes(ref(st(ALICE), 'users/alice/other/file.zip'), ZIP));
  await assertFails(uploadBytes(ref(st(ALICE), 'shared/file.zip'), ZIP));
  await assertFails(getBytes(ref(st(ALICE), 'users/alice/fieldVisits/visit-1')));
});

test('project media is open only to its owner, under safe ids', async () => {
  const PNG = new Uint8Array([0x89, 0x50, 0x4e, 0x47]);
  const mine = ref(st(ALICE), 'users/alice/media/prj_1/md_1');
  await assertSucceeds(uploadBytes(mine, PNG, { contentType: 'image/png', customMetadata: { kind: 'photo', name: 'Render.png', created: '1' } }));
  await assertSucceeds(getBytes(mine));
  await assertFails(getBytes(ref(st(BOB), 'users/alice/media/prj_1/md_1')));
  await assertFails(uploadBytes(ref(st(BOB), 'users/alice/media/prj_1/md_2'), PNG));
  await assertFails(deleteObject(ref(st(BOB), 'users/alice/media/prj_1/md_1')));
  await assertFails(getBytes(ref(ctx(ALICE, false).storage(), 'users/alice/media/prj_1/md_1')));
  await assertFails(uploadBytes(ref(st(ALICE), 'users/alice/media/prj 1/md_1'), PNG));
  await assertSucceeds(deleteObject(mine));
});

test('existing project access is unchanged', async () => {
  await assertSucceeds(getDocs(collection(fs(ALICE), 'users', 'alice', 'projects')));
  await assertFails(getDocs(collection(fs(BOB), 'users', 'alice', 'projects')));
});
