// MCP cloud relay pairing tokens. Everything here is fictional.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { RELAY_TOKEN_PATTERN, bearerRelayToken, generateRelayToken, hashRelayToken, pairingIdFromHash, relayAuthUid } from './mcpRelay.js';

test('relay tokens look right, hash stably and come only from a Bearer header', () => {
  const token = generateRelayToken();
  assert.match(token, RELAY_TOKEN_PATTERN);
  assert.notEqual(generateRelayToken(), token);
  assert.equal(hashRelayToken(token), hashRelayToken(token));
  assert.match(hashRelayToken(token), /^[0-9a-f]{64}$/);
  assert.equal(bearerRelayToken(`Bearer ${token}`), token);
  assert.equal(bearerRelayToken(`bearer  ${token} `), token);
  assert.equal(bearerRelayToken(token), null);
  assert.equal(bearerRelayToken('Bearer llr_short'), null);
  assert.equal(bearerRelayToken(undefined), null);
});

test('relay auth uid is derived from the hash and is not a user uid', () => {
  const hash = hashRelayToken(generateRelayToken());
  const uid = relayAuthUid(hash);
  assert.match(uid, /^relay_[0-9a-f]{24}$/);
  assert.equal(pairingIdFromHash(hash), hash.slice(0, 24));
  assert.notEqual(uid, hash);
});
