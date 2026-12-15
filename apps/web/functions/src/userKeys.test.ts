import { test } from 'node:test';
import assert from 'node:assert/strict';
import { HttpsError } from 'firebase-functions/v2/https';
import { API_KEY_MISSING, UserKeys, userKeySecretId, type KeyStore } from './userKeys.js';

// Built at run time so no API-key-shaped string is in the repository (checks.yml looks for them).
const fakeKey = (c: string) => 'AIza' + c.repeat(31) + 'ab' + c + c;
const DAN = 'armstrongpropertycareco@gmail.com';
const BRETT = 'brett@example.com';

class MemoryStore implements KeyStore {
  keys = new Map<string, string>();
  reads = 0;
  async read(id: string) {
    this.reads += 1;
    return this.keys.get(id) ?? null;
  }
  async write(id: string, key: string) {
    this.keys.set(id, key);
  }
  async clear(id: string) {
    return this.keys.delete(id);
  }
}

function missing(error: unknown) {
  assert.ok(error instanceof HttpsError);
  assert.equal(error.code, 'failed-precondition');
  assert.equal(error.message, 'Set up your API key in Settings first.');
  assert.deepEqual(error.details, { code: API_KEY_MISSING });
  return true;
}

test('secret IDs are per person, case-insensitive and keep the email out of the name', () => {
  assert.equal(userKeySecretId(DAN), userKeySecretId(' ArmstrongPropertyCareCo@Gmail.com '));
  assert.notEqual(userKeySecretId(DAN), userKeySecretId(BRETT));
  assert.match(userKeySecretId(DAN), /^user-maps-key-[0-9a-f]{16}$/);
  assert.ok(!userKeySecretId(DAN).includes('armstrong'));
});

test('no key set: failed-precondition with the api-key-missing code', async () => {
  const keys = new UserKeys(new MemoryStore());
  await assert.rejects(keys.resolve(DAN), missing);
  assert.deepEqual(await keys.status(DAN), { set: false, last4: null });
});

test('each person gets their own key', async () => {
  const store = new MemoryStore();
  store.keys.set(userKeySecretId(DAN), fakeKey('d'));
  store.keys.set(userKeySecretId(BRETT), fakeKey('b'));
  const keys = new UserKeys(store);
  assert.deepEqual(await keys.resolve(DAN), { key: fakeKey('d'), source: 'user' });
  assert.deepEqual(await keys.resolve(BRETT.toUpperCase()), { key: fakeKey('b'), source: 'user' });
  assert.deepEqual(await keys.status(DAN), { set: true, last4: 'abdd' });
});

test('the shared fallback is used only when given, and never over the user key', async () => {
  const store = new MemoryStore();
  const keys = new UserKeys(store);
  const shared = fakeKey('s');
  assert.deepEqual(await keys.resolve(DAN, () => shared), { key: shared, source: 'shared' });
  await assert.rejects(keys.resolve(DAN, () => ''), missing);
  await keys.set(DAN, fakeKey('d'));
  assert.deepEqual(await keys.resolve(DAN, () => shared), { key: fakeKey('d'), source: 'user' });
});

test('set validates the key shape, clear removes it', async () => {
  const store = new MemoryStore();
  const keys = new UserKeys(store);
  for (const bad of ['', 'not-a-key', fakeKey('d') + 'x', 42, null]) {
    await assert.rejects(keys.set(DAN, bad), (e: unknown) => e instanceof HttpsError && e.code === 'invalid-argument');
  }
  assert.equal(store.keys.size, 0);
  assert.deepEqual(await keys.set(DAN, '  ' + fakeKey('d') + '\n'), { set: true, last4: 'abdd' });
  assert.equal(store.keys.get(userKeySecretId(DAN)), fakeKey('d'));
  assert.deepEqual(await keys.clear(DAN), { set: false, last4: null });
  await assert.rejects(keys.resolve(DAN), missing);
});

test('keys are cached briefly; a missing key is rechecked sooner', async () => {
  const store = new MemoryStore();
  let now = 0;
  const keys = new UserKeys(store, { ttlMs: 60_000, missingTtlMs: 5_000, now: () => now });
  await assert.rejects(keys.resolve(DAN), missing);
  store.keys.set(userKeySecretId(DAN), fakeKey('d'));
  now = 4_000;
  await assert.rejects(keys.resolve(DAN), missing);
  now = 6_000;
  assert.equal((await keys.resolve(DAN)).key, fakeKey('d'));
  const reads = store.reads;
  now = 60_000;
  await keys.resolve(DAN);
  assert.equal(store.reads, reads);
  now = 70_000;
  await keys.resolve(DAN);
  assert.equal(store.reads, reads + 1);
});
