// Firestore + Storage rules tests for saved Property Captures (run: npm run test:rules — starts both emulators).
// Records at users/{uid}/captures/{captureId}; files at users/{uid}/captures/{propertyId}/{captureId}/{fileName}.
import { readFileSync } from 'node:fs';
import { test, before, after, beforeEach } from 'node:test';
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { doc, setDoc, getDoc, getDocs, deleteDoc, collection, query, where } from 'firebase/firestore';
import { ref, uploadBytes, getBytes, deleteObject, listAll } from 'firebase/storage';

const PROJECT = 'demo-landscapelogics-rules';
let env;
const ALICE = { uid: 'alice', email: 'alice@example.com' };
const BOB = { uid: 'bob', email: 'bob@example.com' };
const STRANGER = { uid: 'eve', email: 'eve@example.com' };
const ctx = (u, verified = true) => env.authenticatedContext(u.uid, { email: u.email, email_verified: verified });
const fs = (u, verified) => ctx(u, verified).firestore();
const st = (u, verified) => ctx(u, verified).storage();

const record = (over = {}) => ({
  schemaVersion: 1,
  id: 'cap-1',
  propertyId: 'design-1',
  propertyIds: ['design-1', 'open-1'],
  address: '12 Main St',
  addressKey: '12 main street',
  createdAt: 1000,
  status: 'uploading',
  fileCount: 2,
  uploadedCount: 0,
  totalBytes: 20,
  coverFile: 'aerial__esri_top_down.jpg',
  modified: 1000,
  ...over,
});
const rDoc = (db, uid, id = 'cap-1') => doc(db, 'users', uid, 'captures', id);
const file = (storage, uid, name = 'context.md', propertyId = 'design-1', captureId = 'cap-1') =>
  ref(storage, `users/${uid}/captures/${propertyId}/${captureId}/${name}`);
const BYTES = new Uint8Array([1, 2, 3, 4]);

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
    await setDoc(rDoc(c.firestore(), 'alice'), record({ status: 'complete', uploadedCount: 2 }));
    await uploadBytes(file(c.storage(), 'alice'), BYTES);
  });
});

test('a member saves, updates, finds and deletes their own capture record', async () => {
  const db = fs(ALICE);
  await assertSucceeds(setDoc(rDoc(db, 'alice', 'cap-2'), record({ id: 'cap-2' })));
  await assertSucceeds(setDoc(rDoc(db, 'alice', 'cap-2'), record({ id: 'cap-2', status: 'complete', uploadedCount: 2, modified: 2000 })));
  await assertSucceeds(getDocs(query(collection(db, 'users', 'alice', 'captures'), where('propertyIds', 'array-contains', 'open-1'))));
  await assertSucceeds(getDocs(query(collection(db, 'users', 'alice', 'captures'), where('addressKey', '==', '12 main street'))));
  await assertSucceeds(deleteDoc(rDoc(db, 'alice', 'cap-2')));
});

test('capture records are validated', async () => {
  const db = fs(ALICE);
  await assertFails(setDoc(rDoc(db, 'alice', 'cap-3'), record({ id: 'cap-other' })));
  await assertFails(setDoc(rDoc(db, 'alice', 'cap-3'), record({ id: 'cap-3', status: 'done' })));
  await assertFails(setDoc(rDoc(db, 'alice', 'cap-3'), record({ id: 'cap-3', propertyId: '../x' })));
  await assertFails(setDoc(rDoc(db, 'alice', 'cap-3'), record({ id: 'cap-3', propertyIds: [] })));
  await assertFails(setDoc(rDoc(db, 'alice', 'cap-3'), record({ id: 'cap-3', uploadedCount: 5 })));
  await assertFails(setDoc(rDoc(db, 'alice', 'cap-3'), { ...record({ id: 'cap-3' }), extra: true }));
  // The Storage folder can't be moved by an update.
  await assertFails(setDoc(rDoc(db, 'alice'), record({ status: 'complete', uploadedCount: 2, propertyId: 'other' })));
});

test('nobody else can read or change my capture records', async () => {
  await assertFails(getDoc(rDoc(fs(BOB), 'alice')));
  await assertFails(getDocs(collection(fs(BOB), 'users', 'alice', 'captures')));
  await assertFails(setDoc(rDoc(fs(BOB), 'alice', 'cap-9'), record({ id: 'cap-9' })));
  await assertFails(deleteDoc(rDoc(fs(BOB), 'alice')));
  await assertFails(setDoc(rDoc(fs(STRANGER), 'eve', 'cap-1'), record()));
  await assertFails(getDoc(rDoc(fs(ALICE, false), 'alice')));
});

test('a member uploads, lists, downloads and deletes their own capture files', async () => {
  const s = st(ALICE);
  await assertSucceeds(uploadBytes(file(s, 'alice', 'aerial__esri_top_down.jpg'), BYTES, { contentType: 'image/jpeg' }));
  await assertSucceeds(listAll(ref(s, 'users/alice/captures/design-1/cap-1')));
  await assertSucceeds(getBytes(file(s, 'alice')));
  await assertSucceeds(deleteObject(file(s, 'alice')));
});

test('capture files need safe names and a sensible size', async () => {
  const s = st(ALICE);
  await assertFails(uploadBytes(ref(s, 'users/alice/captures/design-1/cap-1/aerial/esri.jpg'), BYTES));
  await assertFails(uploadBytes(file(s, 'alice', 'bad name.jpg'), BYTES));
  await assertFails(uploadBytes(file(s, 'alice', 'big.jpg'), new Uint8Array(50 * 1024 * 1024 + 1)));
});

test('nobody else can read, list, write or delete my capture files', async () => {
  const s = st(BOB);
  await assertFails(getBytes(file(s, 'alice')));
  await assertFails(listAll(ref(s, 'users/alice/captures/design-1/cap-1')));
  await assertFails(uploadBytes(file(s, 'alice', 'x.jpg'), BYTES));
  await assertFails(deleteObject(file(s, 'alice')));
  await assertFails(uploadBytes(file(st(STRANGER), 'eve'), BYTES));
});
