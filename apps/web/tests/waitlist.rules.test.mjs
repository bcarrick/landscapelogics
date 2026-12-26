// Firestore rules test: the landing page's launch list is create-only for anyone (run: npm run test:rules).
import { readFileSync } from 'node:fs';
import { test, before, after, beforeEach } from 'node:test';
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { doc, setDoc, getDoc, getDocs, collection, deleteDoc, serverTimestamp, Timestamp } from 'firebase/firestore';

const PROJECT = 'demo-landscapelogics-rules';
let env;
const OWNER = { uid: 'owner', email: 'armstrongpropertycareco@gmail.com' };

before(async () => {
  env = await initializeTestEnvironment({ projectId: PROJECT, firestore: { rules: readFileSync('firestore.rules', 'utf8') } });
});
after(async () => env?.cleanup());
beforeEach(async () => env.clearFirestore());

const visitor = () => env.unauthenticatedContext().firestore();
const entry = (email, extra = {}) => ({ email, platform: 'web', createdAt: serverTimestamp(), ...extra });

test('a signed-out visitor can join the list', async () => {
  await assertSucceeds(setDoc(doc(visitor(), 'waitlist', 'launch@example.com'), entry('launch@example.com')));
  await assertSucceeds(setDoc(doc(visitor(), 'waitlist', 'a+b@example.co.uk'), entry('a+b@example.co.uk', { platform: 'ios' })));
});

test('joining twice is refused, so the first entry stays as it was', async () => {
  await assertSucceeds(setDoc(doc(visitor(), 'waitlist', 'launch@example.com'), entry('launch@example.com')));
  await assertFails(setDoc(doc(visitor(), 'waitlist', 'launch@example.com'), entry('launch@example.com', { platform: 'android' })));
});

test('entries must be exactly the email, platform and server time', async () => {
  const db = visitor();
  await assertFails(setDoc(doc(db, 'waitlist', 'Launch@example.com'), entry('Launch@example.com')));
  await assertFails(setDoc(doc(db, 'waitlist', 'launch@example.com'), entry('other@example.com')));
  await assertFails(setDoc(doc(db, 'waitlist', 'not-an-email'), entry('not-an-email')));
  await assertFails(setDoc(doc(db, 'waitlist', 'launch@example.com'), entry('launch@example.com', { platform: 'desktop' })));
  await assertFails(setDoc(doc(db, 'waitlist', 'launch@example.com'), entry('launch@example.com', { name: 'Pat' })));
  await assertFails(setDoc(doc(db, 'waitlist', 'launch@example.com'), entry('launch@example.com', { createdAt: Timestamp.fromMillis(0) })));
  await assertFails(setDoc(doc(db, 'waitlist', 'launch@example.com'), { email: 'launch@example.com', platform: 'web' }));
});

test('nobody can read, list or delete the list from a browser, not even the owner', async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'waitlist', 'launch@example.com'), { email: 'launch@example.com', platform: 'web', createdAt: Timestamp.now() });
  });
  const owner = env.authenticatedContext(OWNER.uid, { email: OWNER.email, email_verified: true }).firestore();
  for (const db of [visitor(), owner]) {
    await assertFails(getDoc(doc(db, 'waitlist', 'launch@example.com')));
    await assertFails(getDocs(collection(db, 'waitlist')));
    await assertFails(deleteDoc(doc(db, 'waitlist', 'launch@example.com')));
  }
});
