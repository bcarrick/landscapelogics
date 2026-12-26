// Firestore + Storage rules tests for saved PDFs (run: npm run test:rules — starts both emulators).
// Records at users/{uid}/documents/{docId}; files at users/{uid}/documents/{projectId}/{docId}.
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
  id: 'doc-1',
  projectId: 'design-1',
  projectName: 'Smith backyard',
  clientId: 'cl-1',
  client: 'Pat Smith',
  kind: 'proposal',
  quoteNumber: 'LL-2026-12345',
  fileName: 'Smith-backyard-Proposal-LL-2026-12345.pdf',
  bytes: 4,
  total: 18250.5,
  createdAt: 1000,
  ...over,
});
const dDoc = (db, uid, id = 'doc-1') => doc(db, 'users', uid, 'documents', id);
const file = (storage, uid, docId = 'doc-1', projectId = 'design-1') => ref(storage, `users/${uid}/documents/${projectId}/${docId}`);
const BYTES = new Uint8Array([37, 80, 68, 70]);
const PDF = { contentType: 'application/pdf' };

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
    await setDoc(dDoc(c.firestore(), 'alice'), record());
    await uploadBytes(file(c.storage(), 'alice'), BYTES, PDF);
  });
});

test('a member saves, finds and deletes their own saved PDF records', async () => {
  const db = fs(ALICE);
  await assertSucceeds(setDoc(dDoc(db, 'alice', 'doc-2'), record({ id: 'doc-2', kind: 'crew-sheet', total: 0, clientId: '', client: '' })));
  await assertSucceeds(setDoc(dDoc(db, 'alice', 'doc-3'), record({ id: 'doc-3', kind: 'tear-sheet', quoteNumber: '' })));
  await assertSucceeds(getDoc(dDoc(db, 'alice')));
  await assertSucceeds(getDocs(query(collection(db, 'users', 'alice', 'documents'), where('projectId', '==', 'design-1'))));
  await assertSucceeds(getDocs(query(collection(db, 'users', 'alice', 'documents'), where('projectId', 'in', ['design-1', 'design-2']))));
  await assertSucceeds(getDocs(query(collection(db, 'users', 'alice', 'documents'), where('clientId', '==', 'cl-1'))));
  await assertSucceeds(deleteDoc(dDoc(db, 'alice', 'doc-2')));
});

test('saved PDF records are validated and never change', async () => {
  const db = fs(ALICE);
  await assertFails(setDoc(dDoc(db, 'alice', 'doc-4'), record({ id: 'doc-other' })));
  await assertFails(setDoc(dDoc(db, 'alice', 'doc-4'), record({ id: 'doc-4', kind: 'invoice' })));
  await assertFails(setDoc(dDoc(db, 'alice', 'doc-4'), record({ id: 'doc-4', projectId: '../x' })));
  await assertFails(setDoc(dDoc(db, 'alice', 'doc-4'), record({ id: 'doc-4', clientId: 'a/b' })));
  await assertFails(setDoc(dDoc(db, 'alice', 'doc-4'), record({ id: 'doc-4', bytes: 1.5 })));
  await assertFails(setDoc(dDoc(db, 'alice', 'doc-4'), record({ id: 'doc-4', total: -1 })));
  await assertFails(setDoc(dDoc(db, 'alice', 'doc-4'), record({ id: 'doc-4', fileName: '' })));
  await assertFails(setDoc(dDoc(db, 'alice', 'doc-4'), record({ id: 'doc-4', quoteNumber: 'x'.repeat(201) })));
  await assertFails(setDoc(dDoc(db, 'alice', 'doc-4'), { ...record({ id: 'doc-4' }), extra: true }));
  const { total: _drop, ...missing } = record({ id: 'doc-4' });
  await assertFails(setDoc(dDoc(db, 'alice', 'doc-4'), missing));
  // Once written, a record can't be changed (only deleted).
  await assertFails(setDoc(dDoc(db, 'alice'), record({ quoteNumber: 'LL-2026-99999' })));
});

test('nobody else can read or change my saved PDF records', async () => {
  await assertFails(getDoc(dDoc(fs(BOB), 'alice')));
  await assertFails(getDocs(collection(fs(BOB), 'users', 'alice', 'documents')));
  await assertFails(setDoc(dDoc(fs(BOB), 'alice', 'doc-9'), record({ id: 'doc-9' })));
  await assertFails(deleteDoc(dDoc(fs(BOB), 'alice')));
  await assertFails(setDoc(dDoc(fs(STRANGER), 'eve', 'doc-1'), record()));
  await assertFails(getDoc(dDoc(fs(ALICE, false), 'alice')));
});

test('a member uploads, downloads and deletes their own saved PDFs', async () => {
  const s = st(ALICE);
  await assertSucceeds(uploadBytes(file(s, 'alice', 'doc-2'), BYTES, PDF));
  await assertSucceeds(getBytes(file(s, 'alice')));
  await assertSucceeds(deleteObject(file(s, 'alice')));
});

test('saved PDF files must be PDFs with safe names, a sensible size, and are written once', async () => {
  const s = st(ALICE);
  await assertFails(uploadBytes(file(s, 'alice', 'doc-2'), BYTES, { contentType: 'image/png' }));
  await assertFails(uploadBytes(ref(s, 'users/alice/documents/design-1/sub/doc-2'), BYTES, PDF));
  await assertFails(uploadBytes(file(s, 'alice', 'bad name'), BYTES, PDF));
  await assertFails(uploadBytes(file(s, 'alice', 'big'), new Uint8Array(100 * 1024 * 1024 + 1), PDF));
  await assertFails(uploadBytes(file(s, 'alice'), BYTES, PDF));
});

test('nobody else can read, write or delete my saved PDFs', async () => {
  const s = st(BOB);
  await assertFails(getBytes(file(s, 'alice')));
  await assertFails(uploadBytes(file(s, 'alice', 'doc-5'), BYTES, PDF));
  await assertFails(deleteObject(file(s, 'alice')));
  await assertFails(uploadBytes(file(st(STRANGER), 'eve'), BYTES, PDF));
});
