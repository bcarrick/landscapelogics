// Firestore + Storage rules tests for imported site files (run: npm run test:rules — starts both emulators).
// Records at users/{uid}/siteFiles/{fileId}; files at users/{uid}/siteFiles/{projectId}/{fileId}.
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
  id: 'sf-1',
  projectId: 'design-1',
  projectName: 'Smith backyard',
  kind: 'plot-plan',
  fileName: 'smith-plot-plan.png',
  contentType: 'image/png',
  bytes: 4,
  summary: 'Imported as the overlay',
  createdAt: 1000,
  ...over,
});
const sDoc = (db, uid, id = 'sf-1') => doc(db, 'users', uid, 'siteFiles', id);
const file = (storage, uid, fileId = 'sf-1', projectId = 'design-1') => ref(storage, `users/${uid}/siteFiles/${projectId}/${fileId}`);
const BYTES = new Uint8Array([137, 80, 78, 71]);
const PNG = { contentType: 'image/png' };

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
    await setDoc(sDoc(c.firestore(), 'alice'), record());
    await uploadBytes(file(c.storage(), 'alice'), BYTES, PNG);
  });
});

test('a member saves, finds and deletes their own site file records', async () => {
  const db = fs(ALICE);
  await assertSucceeds(setDoc(sDoc(db, 'alice', 'sf-2'), record({ id: 'sf-2', kind: 'dxf', fileName: 'site.dxf', contentType: 'application/dxf' })));
  await assertSucceeds(setDoc(sDoc(db, 'alice', 'sf-3'), record({ id: 'sf-3', kind: 'survey', fileName: 'pts.csv', contentType: 'text/csv', summary: '' })));
  await assertSucceeds(setDoc(sDoc(db, 'alice', 'sf-4'), record({ id: 'sf-4', kind: 'bearings', fileName: 'bearings-2026-12-17.txt', contentType: 'text/plain' })));
  await assertSucceeds(setDoc(sDoc(db, 'alice', 'sf-5'), record({ id: 'sf-5', fileName: 'plat.pdf', contentType: 'application/pdf' })));
  await assertSucceeds(getDoc(sDoc(db, 'alice')));
  await assertSucceeds(getDocs(query(collection(db, 'users', 'alice', 'siteFiles'), where('projectId', '==', 'design-1'))));
  await assertSucceeds(deleteDoc(sDoc(db, 'alice', 'sf-2')));
});

test('site file records are validated and never change', async () => {
  const db = fs(ALICE);
  await assertFails(setDoc(sDoc(db, 'alice', 'sf-6'), record({ id: 'sf-other' })));
  await assertFails(setDoc(sDoc(db, 'alice', 'sf-6'), record({ id: 'sf-6', kind: 'photo' })));
  await assertFails(setDoc(sDoc(db, 'alice', 'sf-6'), record({ id: 'sf-6', projectId: '../x' })));
  await assertFails(setDoc(sDoc(db, 'alice', 'sf-6'), record({ id: 'sf-6', contentType: 'text/html' })));
  await assertFails(setDoc(sDoc(db, 'alice', 'sf-6'), record({ id: 'sf-6', contentType: 'image/svg+xml' })));
  await assertFails(setDoc(sDoc(db, 'alice', 'sf-6'), record({ id: 'sf-6', bytes: 1.5 })));
  await assertFails(setDoc(sDoc(db, 'alice', 'sf-6'), record({ id: 'sf-6', bytes: 100 * 1024 * 1024 + 1 })));
  await assertFails(setDoc(sDoc(db, 'alice', 'sf-6'), record({ id: 'sf-6', fileName: '' })));
  await assertFails(setDoc(sDoc(db, 'alice', 'sf-6'), record({ id: 'sf-6', summary: 'x'.repeat(501) })));
  await assertFails(setDoc(sDoc(db, 'alice', 'sf-6'), { ...record({ id: 'sf-6' }), extra: true }));
  const { summary: _drop, ...missing } = record({ id: 'sf-6' });
  await assertFails(setDoc(sDoc(db, 'alice', 'sf-6'), missing));
  // Once written, a record can't be changed (only deleted).
  await assertFails(setDoc(sDoc(db, 'alice'), record({ fileName: 'renamed.png' })));
});

test('nobody else can read or change my site file records', async () => {
  await assertFails(getDoc(sDoc(fs(BOB), 'alice')));
  await assertFails(getDocs(collection(fs(BOB), 'users', 'alice', 'siteFiles')));
  await assertFails(setDoc(sDoc(fs(BOB), 'alice', 'sf-9'), record({ id: 'sf-9' })));
  await assertFails(deleteDoc(sDoc(fs(BOB), 'alice')));
  await assertFails(setDoc(sDoc(fs(STRANGER), 'eve', 'sf-1'), record()));
  await assertFails(getDoc(sDoc(fs(ALICE, false), 'alice')));
});

test('a member uploads, downloads and deletes their own site files', async () => {
  const s = st(ALICE);
  await assertSucceeds(uploadBytes(file(s, 'alice', 'sf-2'), BYTES, { contentType: 'application/dxf' }));
  await assertSucceeds(uploadBytes(file(s, 'alice', 'sf-3'), BYTES, { contentType: 'text/csv' }));
  await assertSucceeds(uploadBytes(file(s, 'alice', 'sf-4'), BYTES, { contentType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' }));
  await assertSucceeds(uploadBytes(file(s, 'alice', 'sf-5'), BYTES, { contentType: 'application/pdf' }));
  await assertSucceeds(getBytes(file(s, 'alice')));
  await assertSucceeds(deleteObject(file(s, 'alice')));
});

test('site files must have a plain type, a safe name, a sensible size, and are written once', async () => {
  const s = st(ALICE);
  await assertFails(uploadBytes(file(s, 'alice', 'sf-2'), BYTES, { contentType: 'text/html' }));
  await assertFails(uploadBytes(file(s, 'alice', 'sf-2'), BYTES, { contentType: 'image/svg+xml' }));
  await assertFails(uploadBytes(ref(s, 'users/alice/siteFiles/design-1/sub/sf-2'), BYTES, PNG));
  await assertFails(uploadBytes(file(s, 'alice', 'bad name'), BYTES, PNG));
  await assertFails(uploadBytes(file(s, 'alice', 'big'), new Uint8Array(100 * 1024 * 1024 + 1), PNG));
  await assertFails(uploadBytes(file(s, 'alice'), BYTES, PNG));
});

test('nobody else can read, write or delete my site files', async () => {
  const s = st(BOB);
  await assertFails(getBytes(file(s, 'alice')));
  await assertFails(uploadBytes(file(s, 'alice', 'sf-5'), BYTES, PNG));
  await assertFails(deleteObject(file(s, 'alice')));
  await assertFails(uploadBytes(file(st(STRANGER), 'eve'), BYTES, PNG));
});
