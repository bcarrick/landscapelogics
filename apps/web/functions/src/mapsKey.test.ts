import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parseMapsKeyPurpose } from './mapsKey.js';

test('Maps key purpose defaults existing capture callers and accepts browser maps', () => {
  assert.equal(parseMapsKeyPurpose({}), 'capture');
  assert.equal(parseMapsKeyPurpose({ purpose: 'capture' }), 'capture');
  assert.equal(parseMapsKeyPurpose({ purpose: 'browser' }), 'browser');
});

test('Maps key purpose rejects unknown or ambiguous payloads', () => {
  assert.equal(parseMapsKeyPurpose({ purpose: 'everything' }), null);
  assert.equal(parseMapsKeyPurpose({ purpose: 'browser', extra: true }), null);
  assert.equal(parseMapsKeyPurpose(null), null);
});
