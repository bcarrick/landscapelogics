// Firestore + Storage rules tests for website leads (run: npm run test:rules — starts both emulators).
// Leads at users/{uid}/leads/{leadId}, written by the leadIntake Cloud Function; photos at users/{uid}/leads/{leadId}/...
// Intake keys at leadIntakeKeys/{hash}, closed to every client. Everything here is fictional.
import { readFileSync } from 'node:fs';
import { test, before, after, beforeEach } from 'node:test';
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { doc, setDoc, getDoc, getDocs, updateDoc, deleteDoc, collection } from 'firebase/firestore';
import { ref, uploadBytes, getBytes, deleteObject } from 'firebase/storage';

const PROJECT = 'demo-landscapelogics-rules';
let env;
const ALICE = { uid: 'alice', email: 'alice@example.com' };
const BOB = { uid: 'bob', email: 'bob@example.com' };
const STRANGER = { uid: 'eve', email: 'eve@example.com' };
const ctx = (u, verified = true) => env.authenticatedContext(u.uid, { email: u.email, email_verified: verified });
const fs = (u, verified) => ctx(u, verified).firestore();
const st = (u) => ctx(u).storage();

const lead = (over = {}) => ({
  schemaVersion: 1, status: 'new', source: 'Website form', site: 'TEST site', name: 'TEST Juniper Lane',
  phone: '585-555-0100', email: 'juniper@example.com', address: '', service: 'Not sure yet', message: 'TEST',
  photosAttached: 1, photos: [{ path: 'users/alice/leads/lead-1/photo-1.jpg', contentType: 'image/jpeg', bytes: 2 }],
  photoError: false, ai: { status: 'pending' }, ...over,
});
const lDoc = (db, uid, id = 'lead-1') => doc(db, 'users', uid, 'leads', id);
const photo = (storage, uid) => ref(storage, `users/${uid}/leads/lead-1/photo-1.jpg`);
const BYTES = new Uint8Array([0xff, 0xd8]);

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
    await setDoc(lDoc(c.firestore(), 'alice'), lead());
    await setDoc(doc(c.firestore(), 'leadIntakeKeys', 'abc'), { uid: 'alice', last4: 'wxyz' });
    await uploadBytes(photo(c.storage(), 'alice'), BYTES, { contentType: 'image/jpeg' });
  });
});

test('a member reads, decides on and deletes their own leads', async () => {
  const db = fs(ALICE);
  await assertSucceeds(getDoc(lDoc(db, 'alice')));
  await assertSucceeds(getDocs(collection(db, 'users', 'alice', 'leads')));
  await assertSucceeds(updateDoc(lDoc(db, 'alice'), { status: 'accepted', decidedAt: 1700000000000, clientId: 'cli_abc' }));
  await assertSucceeds(updateDoc(lDoc(db, 'alice'), { status: 'new', decidedAt: 1700000000001, clientId: '' }));
  await assertSucceeds(updateDoc(lDoc(db, 'alice'), { status: 'rejected', decidedAt: 1700000000002 }));
  await assertSucceeds(deleteDoc(lDoc(db, 'alice')));
});

test('a member marks their own lead as seen', async () => {
  const db = fs(ALICE);
  await assertSucceeds(updateDoc(lDoc(db, 'alice'), { seenAt: 1700000000000 }));
  await assertFails(updateDoc(lDoc(db, 'alice'), { seenAt: 'now' }));
  await assertFails(updateDoc(lDoc(db, 'alice'), { seenAt: -1 }));
  await assertFails(updateDoc(lDoc(fs(BOB), 'alice'), { seenAt: 1700000000000 }));
});

test('apps cannot create leads or change what the form sent', async () => {
  const db = fs(ALICE);
  await assertFails(setDoc(lDoc(db, 'alice', 'lead-2'), lead()));
  await assertFails(updateDoc(lDoc(db, 'alice'), { name: 'Someone else' }));
  await assertFails(updateDoc(lDoc(db, 'alice'), { status: 'accepted', ai: { status: 'done' } }));
  await assertFails(updateDoc(lDoc(db, 'alice'), { status: 'spam' }));
  await assertFails(updateDoc(lDoc(db, 'alice'), { status: 'accepted', decidedAt: 'today' }));
  await assertFails(updateDoc(lDoc(db, 'alice'), { status: 'accepted', clientId: '../x' }));
});

test('nobody else reads or changes them', async () => {
  for (const u of [BOB, STRANGER]) {
    await assertFails(getDoc(lDoc(fs(u), 'alice')));
    await assertFails(updateDoc(lDoc(fs(u), 'alice'), { status: 'rejected' }));
    await assertFails(deleteDoc(lDoc(fs(u), 'alice')));
  }
  await assertFails(getDoc(lDoc(fs(ALICE, false), 'alice')));
  await assertFails(getDoc(lDoc(env.unauthenticatedContext().firestore(), 'alice')));
});

test('intake keys are closed to every client', async () => {
  await assertFails(getDoc(doc(fs(ALICE), 'leadIntakeKeys', 'abc')));
  await assertFails(getDocs(collection(fs(ALICE), 'leadIntakeKeys')));
  await assertFails(setDoc(doc(fs(ALICE), 'leadIntakeKeys', 'def'), { uid: 'alice' }));
});

test('lead photos: the owner reads and deletes, nobody uploads', async () => {
  await assertSucceeds(getBytes(photo(st(ALICE), 'alice')));
  await assertFails(getBytes(photo(st(BOB), 'alice')));
  await assertFails(uploadBytes(ref(st(ALICE), 'users/alice/leads/lead-1/photo-2.jpg'), BYTES, { contentType: 'image/jpeg' }));
  await assertFails(deleteObject(photo(st(BOB), 'alice')));
  await assertSucceeds(deleteObject(photo(st(ALICE), 'alice')));
});
