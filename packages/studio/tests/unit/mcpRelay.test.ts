// Cloud relay protocol: packing large JPEG results, pairing commands, request/response round-trip,
// isolation between accounts, timeout and error handling.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  RELAY_INLINE_LIMIT,
  RELAY_TOKEN_PATTERN,
  isFresh,
  packRelayResult,
  pairCommand,
  timeoutMessage,
  unpackRelayResult,
} from '../../src/agent/relayProtocol';
import { MemoryRelay } from '../../src/agent/relayMemory';

test('pairing tokens and commands stay scoped to one connector path and channel', () => {
  assert.match('llr_' + 'A'.repeat(43), RELAY_TOKEN_PATTERN);
  assert.equal(pairCommand('/Users/me/mcp/server.mjs', 'llr_abc', 'claude'), 'node /Users/me/mcp/server.mjs --pair llr_abc');
  assert.equal(pairCommand('/Users/me/mcp/server.mjs', 'llr_abc', 'gemini'), 'node /Users/me/mcp/server.mjs --client gemini --pair llr_abc');
});

test('small tool results stay in the Firestore document; large JPEGs go to Storage', () => {
  const small = packRelayResult({ text: 'ok', image: { data: Buffer.from('jpeg').toString('base64'), mimeType: 'image/jpeg' } }, 'alice', 'call-1');
  assert.ok(small.resultJson);
  assert.equal(small.imagePath, null);
  const huge = 'A'.repeat(RELAY_INLINE_LIMIT);
  const packed = packRelayResult({ text: '3D render', image: { data: huge, mimeType: 'image/jpeg' } }, 'alice', 'call-2');
  assert.equal(packed.imagePath, 'users/alice/mcpRelay/call-2.jpg');
  assert.ok(packed.imageBytes && packed.imageBytes.length > 0);
  assert.match(packed.resultJson ?? '', /imageStored/);
  const restored = unpackRelayResult(
    { resultJson: packed.resultJson, resultPath: packed.resultPath, imagePath: packed.imagePath, imageMimeType: packed.imageMimeType },
    { imageBase64: huge },
  );
  assert.equal(restored.text, '3D render');
  assert.equal(restored.image?.data, huge);
});

test('heartbeat freshness drops a silent connector', () => {
  assert.equal(isFresh(1_000, 1_000), true);
  assert.equal(isFresh(1_000, 1_000 + 30_000), false);
  assert.equal(isFresh(null, 1_000), false);
});

function pendingCall(id: string, channel: 'claude' | 'gemini' = 'gemini') {
  return {
    schemaVersion: 1 as const,
    id,
    channel,
    tool: 'get_design',
    argsJson: '{}',
    status: 'pending' as const,
    timeoutMs: 60_000,
    createdAt: Date.now(),
    connectorSessionId: 'conn-session-1',
    appSessionId: null,
    resultJson: null,
    resultPath: null,
    imagePath: null,
    imageMimeType: null,
    error: null,
    finishedAt: null,
  };
}

test('relay auth rejects a revoked or unknown pairing, and accounts stay isolated', async () => {
  const relay = new MemoryRelay();
  relay.pair('alice', 'hash-a');
  relay.pair('bob', 'hash-b');
  assert.equal(relay.signIn('hash-a').uid, 'alice');
  assert.throws(() => relay.signIn('hash-missing'), /not accepted/);
  relay.revoke('alice');
  assert.throws(() => relay.signIn('hash-a'), /not accepted/);
  assert.equal(relay.signIn('hash-b').uid, 'bob');

  relay.pair('alice', 'hash-a2');
  relay.createCall('alice', pendingCall('call-alice1'));
  relay.createCall('bob', pendingCall('call-bob-01', 'claude'));
  assert.equal(relay.readCall('bob', 'call-alice1'), null);
  await relay.finishCall('alice', 'call-alice1', async () => ({ text: 'alice-design' }));
  await assert.rejects(() => relay.waitForResult('bob', 'call-alice1', 50), /timed out/);
  const got = await relay.waitForResult('alice', 'call-alice1', 200);
  assert.equal(got.text, 'alice-design');
});

test('tool request/response round-trip, including a stored JPEG', async () => {
  const relay = new MemoryRelay();
  relay.pair('alice', 'hash-a');
  relay.putApp('alice', 'tab-session', { claude: false, chatgpt: false, gemini: true, grok: false, copilot: false });
  relay.putConnector('alice', 'gemini', 'conn-session-1');
  assert.equal(relay.appReady('alice', 'gemini'), true);
  assert.equal(relay.appReady('alice', 'claude'), false);

  relay.createCall('alice', pendingCall('call-round1'));
  const jpeg = Buffer.from('fake-jpeg-bytes').toString('base64');
  const finishing = relay.finishCall('alice', 'call-round1', async (tool) => {
    assert.equal(tool, 'get_design');
    return { text: 'plan', image: { data: jpeg, mimeType: 'image/jpeg' } };
  });
  const result = await relay.waitForResult('alice', 'call-round1', 500);
  await finishing;
  assert.equal(result.text, 'plan');
  assert.equal(result.image?.data, jpeg);
});

test('timeout and tool errors surface to the connector', async () => {
  const relay = new MemoryRelay();
  relay.pair('alice', 'hash-a');
  relay.createCall('alice', pendingCall('call-slow01'));
  await assert.rejects(() => relay.waitForResult('alice', 'call-slow01', 40), /timed out/);
  assert.match(timeoutMessage('render_3d', 90_000), /90 s/);

  relay.createCall('alice', pendingCall('call-fail01'));
  await relay.finishCall('alice', 'call-fail01', async () => {
    throw new Error('Unknown material "foo"');
  });
  await assert.rejects(() => relay.waitForResult('alice', 'call-fail01', 200), /Unknown material/);
});
