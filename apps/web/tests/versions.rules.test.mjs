// Firestore + Storage rules tests for saved design versions (run: npm run test:rules — starts both emulators).
// Records at users/{uid}/versions/{versionId}; copies at users/{uid}/versions/{projectId}/{versionId}.
import { readFileSync } from 'node:fs';
import { test, before, after, beforeEach } from 'node:test';
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { doc, setDoc, getDoc, getDocs, deleteDoc, collection, query, where } from 'firebase/firestore';
import { ref, uploadBytes, getBytes, deleteObject } from 'firebase/storage';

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
  id: 'ver-1',
  projectId: 'design-1',
  projectName: 'Smith backyard',
  clientId: 'cli_1',
  client: 'Jane Smith',
  reason: 'proposal',
  label: '',
  quoteNumber: 'LL-2026-12345',
  objects: 12,
  bytes: 2,
  modified: 900,
  createdAt: 1000,
  ...over,
});
const vDoc = (db, uid, id = 'ver-1') => doc(db, 'users', uid, 'versions', id);
const file = (storage, uid, id = 'ver-1', projectId = 'design-1') => ref(storage, `users/${uid}/versions/${projectId}/${id}`);
const BYTES = new TextEncoder().encode('{}');
const JSON_TYPE = { contentType: 'application/json' };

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
    await setDoc(vDoc(c.firestore(), 'alice'), record());
    await uploadBytes(file(c.storage(), 'alice'), BYTES, JSON_TYPE);
  });
});

test('a member saves, finds and deletes their own version records', async () => {
  const db = fs(ALICE);
  await assertSucceeds(setDoc(vDoc(db, 'alice', 'ver-2'), record({ id: 'ver-2', reason: 'manual', label: 'Shown Tuesday' })));
  await assertSucceeds(setDoc(vDoc(db, 'alice', 'ver-3'), record({ id: 'ver-3', reason: 'share', clientId: '', client: '', quoteNumber: '' })));
  await assertSucceeds(setDoc(vDoc(db, 'alice', 'ver-4'), record({ id: 'ver-4', reason: 'restore', modified: 1234.5, createdAt: 1700000000000 })));
  // The copy cloud sync keeps when a design was changed on two devices.
  await assertSucceeds(setDoc(vDoc(db, 'alice', 'ver-5'), record({ id: 'ver-5', reason: 'conflict', label: 'Edits on this device, saved Dec 17, 2026, 9:00 AM' })));
  // A change kept by change history as the designer works.
  await assertSucceeds(setDoc(vDoc(db, 'alice', 'ver-change'), record({ id: 'ver-change', reason: 'change' })));
  await assertSucceeds(getDoc(vDoc(db, 'alice')));
  await assertSucceeds(getDocs(query(collection(db, 'users', 'alice', 'versions'), where('projectId', '==', 'design-1'))));
  await assertSucceeds(deleteDoc(vDoc(db, 'alice', 'ver-2')));
});

test('version records are validated and never change', async () => {
  const db = fs(ALICE);
  await assertFails(setDoc(vDoc(db, 'alice', 'ver-6'), record({ id: 'ver-other' })));
  await assertFails(setDoc(vDoc(db, 'alice', 'ver-6'), record({ id: 'ver-6', reason: 'autosave' })));
  await assertFails(setDoc(vDoc(db, 'alice', 'ver-6'), record({ id: 'ver-6', projectId: '../x' })));
  await assertFails(setDoc(vDoc(db, 'alice', 'ver-6'), record({ id: 'ver-6', clientId: 'a/b' })));
  await assertFails(setDoc(vDoc(db, 'alice', 'ver-6'), record({ id: 'ver-6', label: 'x'.repeat(201) })));
  await assertFails(setDoc(vDoc(db, 'alice', 'ver-6'), record({ id: 'ver-6', objects: 1.5 })));
  await assertFails(setDoc(vDoc(db, 'alice', 'ver-6'), record({ id: 'ver-6', bytes: 50 * 1024 * 1024 + 1 })));
  await assertFails(setDoc(vDoc(db, 'alice', 'ver-6'), record({ id: 'ver-6', createdAt: -1 })));
  await assertFails(setDoc(vDoc(db, 'alice', 'ver-6'), { ...record({ id: 'ver-6' }), project: { objects: [] } }));
  const { label: _drop, ...missing } = record({ id: 'ver-6' });
  await assertFails(setDoc(vDoc(db, 'alice', 'ver-6'), missing));
  // Once written, a record can't be changed (only deleted).
  await assertFails(setDoc(vDoc(db, 'alice'), record({ label: 'renamed' })));
});

test('nobody else can read or change my version records', async () => {
  await assertFails(getDoc(vDoc(fs(BOB), 'alice')));
  await assertFails(getDocs(collection(fs(BOB), 'users', 'alice', 'versions')));
  await assertFails(setDoc(vDoc(fs(BOB), 'alice', 'ver-9'), record({ id: 'ver-9' })));
  await assertFails(deleteDoc(vDoc(fs(BOB), 'alice')));
  await assertFails(setDoc(vDoc(fs(STRANGER), 'eve', 'ver-1'), record()));
  await assertFails(getDoc(vDoc(fs(ALICE, false), 'alice')));
});

test('a member uploads, downloads and deletes their own version copies', async () => {
  const s = st(ALICE);
  await assertSucceeds(uploadBytes(file(s, 'alice', 'ver-2'), BYTES, JSON_TYPE));
  await assertSucceeds(getBytes(file(s, 'alice')));
  await assertSucceeds(deleteObject(file(s, 'alice')));
});

test('version copies are JSON, safely named, capped and written once', async () => {
  const s = st(ALICE);
  await assertFails(uploadBytes(file(s, 'alice', 'ver-2'), BYTES, { contentType: 'text/html' }));
  await assertFails(uploadBytes(file(s, 'alice', 'ver-2'), BYTES, { contentType: 'image/svg+xml' }));
  await assertFails(uploadBytes(ref(s, 'users/alice/versions/design-1/sub/ver-2'), BYTES, JSON_TYPE));
  await assertFails(uploadBytes(file(s, 'alice', 'bad name'), BYTES, JSON_TYPE));
  await assertFails(uploadBytes(file(s, 'alice', 'big'), new Uint8Array(50 * 1024 * 1024 + 1), JSON_TYPE));
  await assertFails(uploadBytes(file(s, 'alice'), BYTES, JSON_TYPE));
});

test('nobody else can read, write or delete my version copies', async () => {
  const s = st(BOB);
  await assertFails(getBytes(file(s, 'alice')));
  await assertFails(uploadBytes(file(s, 'alice', 'ver-5'), BYTES, JSON_TYPE));
  await assertFails(deleteObject(file(s, 'alice')));
  await assertFails(uploadBytes(file(st(STRANGER), 'eve'), BYTES, JSON_TYPE));
});
