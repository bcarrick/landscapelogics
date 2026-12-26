// Firestore rules test: the access list, per-user data and deny-by-default (run: npm run test:rules).
import { readFileSync } from 'node:fs';
import { test, before, after, beforeEach } from 'node:test';
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { doc, setDoc, getDoc, getDocs, collection, deleteDoc, updateDoc } from 'firebase/firestore';

const PROJECT = 'demo-landscapelogics-rules';
let env;
const OWNER = { uid: 'owner', email: 'armstrongpropertycareco@gmail.com' };
const ADMIN = { uid: 'admin1', email: 'admin@example.com' };
const MEMBER = { uid: 'member1', email: 'member@example.com' };
const STRANGER = { uid: 'stranger1', email: 'stranger@example.com' };

before(async () => {
  env = await initializeTestEnvironment({ projectId: PROJECT, firestore: { rules: readFileSync('firestore.rules', 'utf8') } });
});
after(async () => env?.cleanup());
beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'access', ADMIN.email), { role: 'admin', email: ADMIN.email });
    await setDoc(doc(db, 'access', MEMBER.email), { role: 'member', email: MEMBER.email });
  });
});

const as = (u, verified = true) => env.authenticatedContext(u.uid, { email: u.email, email_verified: verified }).firestore();
const signedOut = () => env.unauthenticatedContext().firestore();
const clientRecord = (id, modified = 1, extra = {}) => ({
  id,
  name: 'Test Client',
  phone: '',
  email: '',
  address: '',
  leadSource: '',
  budgetRange: '',
  notes: '',
  created: 1,
  modified,
  ...extra,
});
const cloudClient = (id, modified = 1, extra = {}) => ({
  rec: clientRecord(id, modified),
  modified,
  deleted: false,
  ...extra,
});

test('access list: people read their own entry; only admins (and the owner) list or edit it', async () => {
  await assertSucceeds(getDoc(doc(as(MEMBER), 'access', MEMBER.email)));
  await assertSucceeds(getDoc(doc(as(STRANGER), 'access', STRANGER.email)));
  await assertFails(getDoc(doc(as(MEMBER), 'access', ADMIN.email)));
  await assertFails(getDocs(collection(as(MEMBER), 'access')));
  for (const u of [ADMIN, OWNER]) {
    await assertSucceeds(getDoc(doc(as(u), 'access', MEMBER.email)));
    await assertSucceeds(getDocs(collection(as(u), 'access')));
  }
  await assertFails(getDoc(doc(signedOut(), 'access', MEMBER.email)));
  await assertFails(getDocs(collection(signedOut(), 'access')));
  await assertFails(getDoc(doc(as(ADMIN, false), 'access', ADMIN.email)));
});

test('access list: admins add valid entries; members and strangers cannot', async () => {
  const entry = (email, role = 'member') => ({ email, role });
  for (const u of [ADMIN, OWNER]) {
    await assertSucceeds(setDoc(doc(as(u), 'access', 'new1@example.com'), entry('new1@example.com')));
    await assertSucceeds(setDoc(doc(as(u), 'access', 'new1@example.com'), entry('new1@example.com', 'admin')));
    await assertSucceeds(deleteDoc(doc(as(u), 'access', 'new1@example.com')));
  }
  const admin = as(ADMIN);
  await assertFails(setDoc(doc(admin, 'access', 'New2@example.com'), entry('New2@example.com')));
  await assertFails(setDoc(doc(admin, 'access', 'new2@example.com'), entry('new2@example.com', 'owner')));
  await assertFails(setDoc(doc(admin, 'access', 'new2@example.com'), entry('other@example.com')));
  for (const u of [MEMBER, STRANGER]) {
    await assertFails(setDoc(doc(as(u), 'access', 'new3@example.com'), entry('new3@example.com')));
    await assertFails(updateDoc(doc(as(u), 'access', MEMBER.email), { role: 'admin' }));
    await assertFails(deleteDoc(doc(as(u), 'access', ADMIN.email)));
  }
  await assertFails(setDoc(doc(signedOut(), 'access', 'new3@example.com'), entry('new3@example.com')));
  await assertFails(setDoc(doc(as(ADMIN, false), 'access', 'new4@example.com'), entry('new4@example.com')));
});

test('access list: an admin cannot remove their own entry', async () => {
  await assertFails(deleteDoc(doc(as(ADMIN), 'access', ADMIN.email)));
  await assertSucceeds(deleteDoc(doc(as(ADMIN), 'access', MEMBER.email)));
});

test('per-user data: owner, admin and member read and write only their own tree', async () => {
  for (const u of [OWNER, ADMIN, MEMBER]) {
    const db = as(u);
    await assertSucceeds(setDoc(doc(db, 'users', u.uid), { n: 1 }));
    await assertSucceeds(getDoc(doc(db, 'users', u.uid)));
    await assertSucceeds(setDoc(doc(db, 'users', u.uid, 'clients', 'c1'), cloudClient('c1')));
    const modified = 1;
    await assertSucceeds(setDoc(doc(db, 'users', u.uid, 'projects', 'p1'), {
      meta: { id: 'p1', name: 'Test', modified, objects: 0 },
      modified,
      version: 1,
      chunks: 1,
      deleted: false,
    }));
    await assertSucceeds(setDoc(doc(db, 'users', u.uid, 'projects', 'p1', 'chunks', '1_0'), { d: '{}' }));
    await assertSucceeds(getDocs(collection(db, 'users', u.uid, 'clients')));
    await assertSucceeds(setDoc(doc(db, 'users', u.uid, 'clients', 'c1'), {
      rec: null,
      modified: 2,
      deleted: true,
    }));
    await assertFails(deleteDoc(doc(db, 'users', u.uid, 'clients', 'c1')));
    // someone else's tree
    await assertFails(getDoc(doc(db, 'users', 'someone-else')));
    await assertFails(setDoc(doc(db, 'users', 'someone-else', 'clients', 'c1'), cloudClient('c1')));
  }
});

test('per-user data: strangers, unverified and signed-out accounts get nothing, even on their own uid', async () => {
  for (const db of [as(STRANGER), as(MEMBER, false), as(OWNER, false), signedOut()]) {
    await assertFails(getDoc(doc(db, 'users', MEMBER.uid)));
    await assertFails(getDoc(doc(db, 'users', STRANGER.uid)));
    await assertFails(setDoc(doc(db, 'users', STRANGER.uid), { n: 1 }));
    await assertFails(setDoc(doc(db, 'users', STRANGER.uid, 'clients', 'c1'), cloudClient('c1')));
    await assertFails(setDoc(doc(db, 'users', MEMBER.uid, 'projects', 'p1'), { n: 1 }));
  }
});

test('Studio preferences are strict, owner-only and last-write-wins with no delete', async () => {
  const db = as(MEMBER);
  const ref = doc(db, 'users', MEMBER.uid, 'preferences', 'studio');
  const preference = (studioTheme = 'dark', modified = 100) => ({
    schemaVersion: 1,
    studioTheme,
    modified,
  });
  await assertSucceeds(setDoc(ref, preference('blueprint', 100.125)));
  await assertSucceeds(getDoc(ref));
  await assertFails(setDoc(ref, preference('dusk', 100)));
  await assertFails(setDoc(ref, preference('dusk', 100.125)));
  await assertSucceeds(setDoc(ref, preference('signal', 100.5)));
  await assertFails(deleteDoc(ref));

  const invalid = [
    { ...preference('dark', 200), studioTheme: 'unknown' },
    { ...preference('dark', 200), schemaVersion: 2 },
    { ...preference('dark', -1) },
    { ...preference('dark', 200), extra: true },
    { schemaVersion: 1, studioTheme: 'dark' },
  ];
  for (const data of invalid) {
    await assertFails(setDoc(ref, data));
  }
  await assertFails(setDoc(doc(as(ADMIN), 'users', MEMBER.uid, 'preferences', 'studio'), preference('terracotta', 200)));
  await assertFails(getDoc(doc(as(ADMIN), 'users', MEMBER.uid, 'preferences', 'studio')));
  await assertFails(setDoc(doc(as(STRANGER), 'users', STRANGER.uid, 'preferences', 'studio'), preference()));
  await assertFails(setDoc(doc(signedOut(), 'users', MEMBER.uid, 'preferences', 'studio'), preference()));
});

test('account settings are owner-only, newest-wins, limited to the synced keys and never deleted', async () => {
  const db = as(MEMBER);
  const ref = doc(db, 'users', MEMBER.uid, 'preferences', 'settings');
  const settings = (modified = 100, config = { units: 'metric', company: 'Acme', features: { fieldVisits: true } }) => ({
    schemaVersion: 1,
    modified,
    config,
    templates: [],
  });
  await assertSucceeds(setDoc(ref, settings(100)));
  await assertSucceeds(getDoc(ref));
  await assertFails(setDoc(ref, settings(100)));
  await assertSucceeds(setDoc(ref, { ...settings(101), templates: null }));
  // Settings → Price list follows the account (the leadDraft Cloud Function reads it too).
  await assertSucceeds(setDoc(ref, settings(102, { units: 'imperial', prices: { 'hardscape:pavers': 24, 'plant:tree': 700 } })));
  await assertFails(setDoc(ref, settings(103, { units: 'imperial', prices: 'cheap' })));
  await assertFails(deleteDoc(ref));
  const invalid = [
    settings(200, { units: 'metric', webTheme: 'dark' }),
    { ...settings(200), schemaVersion: 2 },
    { ...settings(200), extra: true },
    { ...settings(200), templates: 'none' },
    { schemaVersion: 1, modified: 200, config: {} },
  ];
  for (const data of invalid) await assertFails(setDoc(ref, data));
  await assertFails(setDoc(doc(db, 'users', MEMBER.uid, 'preferences', 'other'), settings(300)));
  await assertFails(getDoc(doc(as(ADMIN), 'users', MEMBER.uid, 'preferences', 'settings')));
  await assertFails(setDoc(doc(signedOut(), 'users', MEMBER.uid, 'preferences', 'settings'), settings(300)));
});

test('an upper-case sign-in email still matches its lower-case access entry', async () => {
  const db = env.authenticatedContext('member1', { email: 'Member@Example.com', email_verified: true }).firestore();
  await assertSucceeds(setDoc(doc(db, 'users', 'member1', 'clients', 'c1'), cloudClient('c1')));
  const owner = env.authenticatedContext('owner', { email: 'ArmstrongPropertyCareCo@gmail.com', email_verified: true }).firestore();
  await assertSucceeds(setDoc(doc(owner, 'users', 'owner', 'clients', 'c1'), cloudClient('c1')));
});

test('client records accept cross-app fractional timestamps but only strictly newer updates', async () => {
  const db = as(MEMBER);
  const ref = doc(db, 'users', MEMBER.uid, 'clients', 'c1');
  await assertSucceeds(setDoc(ref, cloudClient('c1', 100.125, {
    rec: clientRecord('c1', 100.125, { captureFolder: 'Juniper Lane.landscapelogics' }),
  })));
  await assertFails(setDoc(ref, cloudClient('c1', 99.5)));
  await assertFails(setDoc(ref, cloudClient('c1', 100.125)));
  await assertFails(setDoc(ref, { rec: null, modified: 99.75, deleted: true }));
  await assertFails(setDoc(ref, { rec: null, modified: 100.125, deleted: true }));

  await assertSucceeds(setDoc(ref, { rec: null, modified: 200.25, deleted: true }));
  await assertFails(setDoc(ref, cloudClient('c1', 199.75)));
  await assertFails(setDoc(ref, cloudClient('c1', 200.25)));
  await assertFails(deleteDoc(ref));

  // A strictly newer local save may win LWW and replace a tombstone.
  await assertSucceeds(setDoc(ref, cloudClient('c1', 200.5)));
});

test('client records keep the client\'s requirements as an optional string up to 20000 characters', async () => {
  const db = as(MEMBER);
  await assertSucceeds(setDoc(doc(db, 'users', MEMBER.uid, 'clients', 'req'), cloudClient('req', 10, {
    rec: clientRecord('req', 10, { requirements: 'Low-maintenance natives, a patio for 8, dog-friendly.' }),
  })));
  await assertSucceeds(setDoc(doc(db, 'users', MEMBER.uid, 'clients', 'req-max'), cloudClient('req-max', 10, {
    rec: clientRecord('req-max', 10, { requirements: 'x'.repeat(20000) }),
  })));
  await assertFails(setDoc(doc(db, 'users', MEMBER.uid, 'clients', 'req-long'), cloudClient('req-long', 10, {
    rec: clientRecord('req-long', 10, { requirements: 'x'.repeat(20001) }),
  })));
  await assertFails(setDoc(doc(db, 'users', MEMBER.uid, 'clients', 'req-type'), cloudClient('req-type', 10, {
    rec: clientRecord('req-type', 10, { requirements: ['patio'] }),
  })));
});

test('client records reject invalid schemas and cross-user reads or writes', async () => {
  const db = as(MEMBER);
  const valid = cloudClient('valid', 10);
  const missingRecord = clientRecord('record-missing', 10);
  delete missingRecord.phone;
  const invalid = [
    { id: 'outer-extra', data: { ...valid, extra: true } },
    { id: 'missing-outer', data: { rec: valid.rec, modified: 10 } },
    { id: 'record-id', data: cloudClient('record-id', 10, { rec: clientRecord('other', 10) }) },
    { id: 'record-time', data: cloudClient('record-time', 10, { rec: clientRecord('record-time', 9) }) },
    { id: 'record-extra', data: cloudClient('record-extra', 10, { rec: clientRecord('record-extra', 10, { schemaVersion: 1 }) }) },
    { id: 'record-missing', data: cloudClient('record-missing', 10, { rec: missingRecord }) },
    { id: 'active-null', data: { rec: null, modified: 10, deleted: false } },
    { id: 'tombstone-record', data: { ...cloudClient('tombstone-record', 10), deleted: true } },
    { id: 'negative-time', data: cloudClient('negative-time', -1) },
    { id: 'bad$id', data: cloudClient('bad$id', 10) },
  ];
  for (const { id, data } of invalid) {
    await assertFails(setDoc(doc(db, 'users', MEMBER.uid, 'clients', id), data));
  }

  const otherDb = as(ADMIN);
  await assertSucceeds(setDoc(doc(db, 'users', MEMBER.uid, 'clients', 'private'), cloudClient('private')));
  await assertFails(getDoc(doc(otherDb, 'users', MEMBER.uid, 'clients', 'private')));
  await assertFails(getDocs(collection(otherDb, 'users', MEMBER.uid, 'clients')));
  await assertFails(setDoc(doc(otherDb, 'users', MEMBER.uid, 'clients', 'other'), cloudClient('other')));
});

test('deny by default: unknown collections are closed to everyone, including the owner', async () => {
  for (const db of [as(OWNER), as(ADMIN), as(MEMBER), as(STRANGER), signedOut()]) {
    await assertFails(getDoc(doc(db, 'secrets', 'x')));
    await assertFails(setDoc(doc(db, 'secrets', 'x'), { n: 1 }));
    await assertFails(getDocs(collection(db, 'secrets')));
    await assertFails(setDoc(doc(db, 'users', 'owner', 'unlisted', 'x'), { n: 1 }));
    await assertFails(setDoc(doc(db, 'rateLimits', 'x'), { n: 1 }));
    await assertFails(getDoc(doc(db, 'rateLimits', 'x')));
  }
});
