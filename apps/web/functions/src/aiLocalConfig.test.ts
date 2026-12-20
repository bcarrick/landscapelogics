import { test } from 'node:test';
import assert from 'node:assert/strict';
import { HttpsError } from 'firebase-functions/v2/https';
import { AiLocalConfigs, aiLocalSecretId, assertPublicHost, blockedAddress, normalizeApiKey, normalizeBaseUrl } from './aiLocalConfig.js';
import { userKeySecretId, type KeyStore } from './userKeys.js';

const DAN = 'armstrongpropertycareco@gmail.com';
const BRETT = 'brett@example.com';

class MemoryStore implements KeyStore {
  values = new Map<string, string>();
  reads = 0;
  async read(id: string) {
    this.reads += 1;
    return this.values.get(id) ?? null;
  }
  async write(id: string, value: string) {
    this.values.set(id, value);
  }
  async clear(id: string) {
    return this.values.delete(id);
  }
}

const invalid = (e: unknown) => e instanceof HttpsError && e.code === 'invalid-argument';

test('secret IDs are per person, case-insensitive, keep the email out, and differ from the Maps key', () => {
  assert.equal(aiLocalSecretId(DAN), aiLocalSecretId(' ArmstrongPropertyCareCo@Gmail.com '));
  assert.notEqual(aiLocalSecretId(DAN), aiLocalSecretId(BRETT));
  assert.match(aiLocalSecretId(DAN), /^user-ai-local-[0-9a-f]{16}$/);
  assert.ok(!aiLocalSecretId(DAN).includes('armstrong'));
  assert.equal(aiLocalSecretId(DAN).slice(-16), userKeySecretId(DAN).slice(-16));
  assert.notEqual(aiLocalSecretId(DAN), userKeySecretId(DAN));
});

test('base URLs are https on a public host, tidied to no trailing slash', () => {
  assert.equal(normalizeBaseUrl(' https://llm.example.com/v1/ '), 'https://llm.example.com/v1');
  assert.equal(normalizeBaseUrl('https://llm.example.com'), 'https://llm.example.com');
  assert.equal(normalizeBaseUrl('https://LLM.Example.com:8443/api/v1///'), 'https://llm.example.com:8443/api/v1');
  assert.equal(normalizeBaseUrl('https://8.8.8.8/v1'), 'https://8.8.8.8/v1');
  assert.equal(normalizeBaseUrl('https://studio.tail1234.ts.net/v1'), 'https://studio.tail1234.ts.net/v1');
});

test('SSRF: http, private, loopback, link-local, metadata and internal hosts are refused', () => {
  for (const bad of [
    '',
    'llm.example.com',
    'http://llm.example.com/v1',
    'ftp://llm.example.com',
    'https://user:pass@llm.example.com/v1',
    'https://llm.example.com/v1?key=1',
    'https://llm.example.com/v1#x',
    'https://localhost/v1',
    'https://api.localhost/v1',
    'https://studio.local/v1',
    'https://metadata.google.internal/computeMetadata/v1',
    'https://metadata/v1',
    'https://mac-studio/v1',
    'https://127.0.0.1/v1',
    'https://127.1.2.3/v1',
    'https://169.254.169.254/latest',
    'https://10.0.0.8/v1',
    'https://172.16.4.1/v1',
    'https://172.31.255.255/v1',
    'https://192.168.1.20:4000/v1',
    'https://100.100.1.2/v1',
    'https://0.0.0.0/v1',
    'https://[::1]/v1',
    'https://[::]/v1',
    'https://[fd00::1]/v1',
    'https://[fe80::1]/v1',
    'https://[::ffff:127.0.0.1]/v1',
    'https://[::ffff:169.254.169.254]/v1',
    'https://' + 'a'.repeat(600) + '.com',
  ]) {
    assert.throws(() => normalizeBaseUrl(bad), invalid, bad);
  }
});

test('blockedAddress covers IPv4 and IPv6 private and reserved ranges', () => {
  for (const ip of ['10.1.1.1', '127.0.0.1', '169.254.169.254', '172.20.0.1', '192.168.0.1', '100.64.0.1', '224.0.0.1', '255.255.255.255', '::1', 'fc00::1', 'fe80::abcd', '::ffff:10.0.0.1', '64:ff9b::a00:1', 'not-an-ip']) {
    assert.ok(blockedAddress(ip), ip);
  }
  for (const ip of ['8.8.8.8', '1.1.1.1', '172.32.0.1', '100.128.0.1', '2606:4700:4700::1111', '::ffff:8.8.8.8']) {
    assert.ok(!blockedAddress(ip), ip);
  }
});

test('assertPublicHost refuses names that resolve to private addresses or not at all', async () => {
  await assertPublicHost('https://llm.example.com/v1', async () => ['104.16.1.1', '2606:4700::1']);
  await assert.rejects(assertPublicHost('https://llm.example.com/v1', async () => ['104.16.1.1', '10.0.0.2']), invalid);
  await assert.rejects(assertPublicHost('https://llm.example.com/v1', async () => ['169.254.169.254']), invalid);
  await assert.rejects(
    assertPublicHost('https://llm.example.com/v1', async () => {
      throw new Error('ENOTFOUND');
    }),
    (e: unknown) => e instanceof HttpsError && e.code === 'failed-precondition',
  );
  await assert.rejects(assertPublicHost('https://llm.example.com/v1', async () => []), (e: unknown) => e instanceof HttpsError);
});

test('API keys: trimmed, Bearer prefix dropped, no spaces, size-capped', () => {
  assert.equal(normalizeApiKey('  sk-abc123  '), 'sk-abc123');
  assert.equal(normalizeApiKey('Bearer sk-abc123'), 'sk-abc123');
  assert.equal(normalizeApiKey(''), '');
  assert.throws(() => normalizeApiKey('sk abc'), invalid);
  assert.throws(() => normalizeApiKey(42), invalid);
  assert.throws(() => normalizeApiKey('x'.repeat(5000)), invalid);
});

test('nothing set: not configured, and the status never shows a key', async () => {
  const configs = new AiLocalConfigs(new MemoryStore());
  assert.equal(await configs.get(DAN), null);
  assert.deepEqual(await configs.status(DAN), { configured: false, baseUrl: null, keySet: false, last4: null });
});

test('set stores address and key in the person’s secret; status shows the last 4 only', async () => {
  const store = new MemoryStore();
  const configs = new AiLocalConfigs(store);
  const status = await configs.set(DAN, { baseUrl: 'https://llm.example.com/v1/', apiKey: 'sk-local-secret-9876' });
  assert.deepEqual(status, { configured: true, baseUrl: 'https://llm.example.com/v1', keySet: true, last4: '9876' });
  assert.ok(!JSON.stringify(status).includes('secret'));
  assert.deepEqual(JSON.parse(store.values.get(aiLocalSecretId(DAN))!), { v: 1, baseUrl: 'https://llm.example.com/v1', apiKey: 'sk-local-secret-9876' });
  assert.deepEqual(await configs.get(DAN), { baseUrl: 'https://llm.example.com/v1', apiKey: 'sk-local-secret-9876' });
  assert.equal(await configs.get(BRETT), null);
});

test('changing only the address keeps the key; an empty key removes it', async () => {
  const configs = new AiLocalConfigs(new MemoryStore());
  await configs.set(DAN, { baseUrl: 'https://a.example.com/v1', apiKey: 'sk-1234' });
  assert.deepEqual(await configs.set(DAN, { baseUrl: 'https://b.example.com/v1' }), { configured: true, baseUrl: 'https://b.example.com/v1', keySet: true, last4: '1234' });
  assert.deepEqual(await configs.set(DAN, { baseUrl: 'https://b.example.com/v1', apiKey: '' }), { configured: true, baseUrl: 'https://b.example.com/v1', keySet: false, last4: null });
});

test('bad input writes nothing', async () => {
  const store = new MemoryStore();
  const configs = new AiLocalConfigs(store);
  await assert.rejects(configs.set(DAN, { baseUrl: 'http://192.168.1.2:4000/v1', apiKey: 'sk-1' }), invalid);
  await assert.rejects(configs.set(DAN, { baseUrl: 'https://ok.example.com', apiKey: 'has space' }), invalid);
  assert.equal(store.values.size, 0);
});

test('clear removes the endpoint', async () => {
  const configs = new AiLocalConfigs(new MemoryStore());
  await configs.set(DAN, { baseUrl: 'https://a.example.com/v1', apiKey: 'sk-1234' });
  assert.deepEqual(await configs.clear(DAN), { configured: false, baseUrl: null, keySet: false, last4: null });
  assert.equal(await configs.get(DAN), null);
});

test('a broken stored value reads as not configured', async () => {
  const store = new MemoryStore();
  store.values.set(aiLocalSecretId(DAN), 'not json');
  assert.equal(await new AiLocalConfigs(store).get(DAN), null);
  store.values.set(aiLocalSecretId(BRETT), JSON.stringify({ v: 1, apiKey: 'x' }));
  assert.equal(await new AiLocalConfigs(store).get(BRETT), null);
});

test('configs are cached briefly; a missing one is rechecked sooner', async () => {
  const store = new MemoryStore();
  let now = 0;
  const configs = new AiLocalConfigs(store, { ttlMs: 60_000, missingTtlMs: 5_000, now: () => now });
  assert.equal(await configs.get(DAN), null);
  store.values.set(aiLocalSecretId(DAN), JSON.stringify({ v: 1, baseUrl: 'https://a.example.com', apiKey: '' }));
  now = 4_000;
  assert.equal(await configs.get(DAN), null);
  now = 6_000;
  assert.equal((await configs.get(DAN))?.baseUrl, 'https://a.example.com');
  const reads = store.reads;
  now = 60_000;
  await configs.get(DAN);
  assert.equal(store.reads, reads);
  now = 70_000;
  await configs.get(DAN);
  assert.equal(store.reads, reads + 1);
});
