// Firestore rules tests for the Trash (run: npm run test:rules). One document per trashed item at
// users/{uid}/trash/{kind}.{itemId}; a project's newest chunks stay under its tombstone until the item is emptied.
import { readFileSync } from 'node:fs';
import { test, before, after, beforeEach } from 'node:test';
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { doc, setDoc, getDoc, getDocs, deleteDoc, collection } from 'firebase/firestore';

const PROJECT = 'demo-landscapelogics-rules';
let env;
const ALICE = { uid: 'alice', email: 'alice@example.com' };
const BOB = { uid: 'bob', email: 'bob@example.com' };
const STRANGER = { uid: 'eve', email: 'eve@example.com' };
const fs = (u) => env.authenticatedContext(u.uid, { email: u.email, email_verified: true }).firestore();

const rec = (over = {}) => ({
  id: 'cli-1', name: 'Rivera', phone: '', email: '', address: '', leadSource: '', budgetRange: '', notes: '',
  created: 1, modified: 50, ...over,
});
const projectTrash = (over = {}) => ({
  schemaVersion: 1, kind: 'project', itemId: 'prj-1', name: 'Juniper', detail: 'Rivera', trashedAt: 1000,
  version: 210, chunks: 2, ...over,
});
const clientTrash = (over = {}) => ({
  schemaVersion: 1, kind: 'client', itemId: 'cli-1', name: 'Rivera', detail: '', trashedAt: 1000, rec: rec(), ...over,
});
const tDoc = (db, uid, id) => doc(db, 'users', uid, 'trash', id);

before(async () => {
  env = await initializeTestEnvironment({ projectId: PROJECT, firestore: { rules: readFileSync('firestore.rules', 'utf8') } });
});
after(async () => env?.cleanup());
beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (c) => {
    for (const u of [ALICE, BOB]) await setDoc(doc(c.firestore(), 'access', u.email), { role: 'member', email: u.email });
    await setDoc(tDoc(c.firestore(), 'alice', 'project.prj-1'), projectTrash());
  });
});

test('a member keeps, lists and empties their own Trash', async () => {
  const db = fs(ALICE);
  await assertSucceeds(setDoc(tDoc(db, 'alice', 'client.cli-1'), clientTrash()));
  await assertSucceeds(setDoc(tDoc(db, 'alice', 'project.prj-2'), projectTrash({ itemId: 'prj-2' })));
  await assertSucceeds(getDoc(tDoc(db, 'alice', 'project.prj-1')));
  await assertSucceeds(getDocs(collection(db, 'users', 'alice', 'trash')));
  await assertSucceeds(deleteDoc(tDoc(db, 'alice', 'project.prj-1')));
});

test('nobody else can see or change it', async () => {
  for (const u of [BOB, STRANGER]) {
    const db = fs(u);
    await assertFails(getDoc(tDoc(db, 'alice', 'project.prj-1')));
    await assertFails(getDocs(collection(db, 'users', 'alice', 'trash')));
    await assertFails(setDoc(tDoc(db, 'alice', 'project.prj-9'), projectTrash({ itemId: 'prj-9' })));
    await assertFails(deleteDoc(tDoc(db, 'alice', 'project.prj-1')));
  }
  await assertFails(setDoc(tDoc(fs(STRANGER), 'eve', 'project.prj-1'), projectTrash()), 'not a member');
});

test('only well-formed trash documents are accepted', async () => {
  const db = fs(ALICE);
  const bad = [
    ['project.other', projectTrash()],
    ['project.prj-1', projectTrash({ extra: true })],
    ['project.prj-1', projectTrash({ schemaVersion: 2 })],
    ['project.prj-1', projectTrash({ chunks: 0 })],
    ['project.prj-1', projectTrash({ chunks: 1001 })],
    ['project.prj-1', projectTrash({ version: 'x' })],
    ['project.prj-1', projectTrash({ rec: rec() })],
    ['project.prj-1', projectTrash({ name: 'n'.repeat(1001) })],
    ['folder.prj-1', projectTrash({ kind: 'folder' })],
    ['client.cli-1', clientTrash({ rec: rec({ id: 'cli-2' }) })],
    ['client.cli-1', clientTrash({ version: 3 })],
    ['client.cli-1', clientTrash({ rec: 'Rivera' })],
  ];
  for (const [id, data] of bad) await assertFails(setDoc(tDoc(db, 'alice', id), data), `${id} ${JSON.stringify(data).slice(0, 80)}`);
});
