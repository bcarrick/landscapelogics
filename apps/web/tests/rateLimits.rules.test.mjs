// Firestore rules test: the Cloud Functions' rate-limit counters are closed to every client (run: npm run test:rules).
import { readFileSync } from 'node:fs';
import { test, before, after } from 'node:test';
import { initializeTestEnvironment, assertFails } from '@firebase/rules-unit-testing';
import { doc, setDoc, getDoc } from 'firebase/firestore';

const PROJECT = 'demo-landscapelogics-rules';
let env;
const OWNER = { uid: 'owner', email: 'armstrongpropertycareco@gmail.com' };

before(async () => {
  env = await initializeTestEnvironment({ projectId: PROJECT, firestore: { rules: readFileSync('firestore.rules', 'utf8') } });
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'rateLimits', 'summary_owner'), { windows: {} });
  });
});
after(async () => env?.cleanup());

test('even the owner cannot read or write rate-limit counters', async () => {
  const db = env.authenticatedContext(OWNER.uid, { email: OWNER.email, email_verified: true }).firestore();
  await assertFails(getDoc(doc(db, 'rateLimits', 'summary_owner')));
  await assertFails(setDoc(doc(db, 'rateLimits', 'summary_owner'), { windows: {} }));
});

test('signed-out clients cannot read them either', async () => {
  await assertFails(getDoc(doc(env.unauthenticatedContext().firestore(), 'rateLimits', 'summary_owner')));
});
