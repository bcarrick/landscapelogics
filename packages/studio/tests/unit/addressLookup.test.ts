import { test } from 'node:test';
import assert from 'node:assert/strict';
import { addressKey, addressLookupKeys, addressesMatch, canonicalAddressKey } from '../../src/gis/addressLookup';

test('canonical address keys ignore ZIP, country and street-suffix spelling', () => {
  assert.equal(canonicalAddressKey('12 Main Street, Webster, NY 14580'), '12 main st webster ny');
  assert.equal(canonicalAddressKey('12 Main St, Webster, NY'), '12 main st webster ny');
  assert.equal(canonicalAddressKey('12 Main St, Webster, NY, USA'), '12 main st webster ny');
  assert.equal(canonicalAddressKey('12 Main St, Webster, NY, United States'), '12 main st webster ny');
  assert.notEqual(addressKey('12 Main St, Webster, NY 14580'), canonicalAddressKey('12 Main St, Webster, NY 14580'));
});

test('lookup keys include both the raw key and the canonical key', () => {
  const keys = addressLookupKeys('12 Main Street, Webster, NY 14580');
  assert.ok(keys.includes(addressKey('12 Main Street, Webster, NY 14580')));
  assert.ok(keys.includes('12 main st webster ny'));
});

test('addressesMatch finds the same property across ZIP and suffix differences', () => {
  assert.equal(addressesMatch('12 Main St, Webster, NY', '12 Main Street, Webster, NY 14580'), true);
  assert.equal(addressesMatch('12 Main St, Webster, NY', '99 Other Rd, Webster, NY'), false);
  assert.equal(addressesMatch('', '12 Main St'), false);
});
