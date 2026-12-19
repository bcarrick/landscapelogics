// Where dropdowns open (src/ui/menuPlacement.ts): the Clients export menu and the Inspector's material picker used
// to open right-aligned past a narrow panel's left edge and were cut off.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { placeAnchoredMenu } from '../../src/ui/menuPlacement';

const viewport = { width: 1300, height: 900 };

test('lines up with the button’s right edge and opens below it', () => {
  const p = placeAnchoredMenu({ left: 400, top: 130, right: 430, bottom: 156 }, { width: 205, height: 140 }, viewport);
  assert.deepEqual(p, { left: 225, top: 161 });
});

test('a button near the left edge keeps the whole menu on screen', () => {
  // The Clients page in a narrow window: the export button sits ~170px from the window's left edge.
  const p = placeAnchoredMenu({ left: 140, top: 130, right: 170, bottom: 156 }, { width: 205, height: 140 }, viewport);
  assert.equal(p.left, 8);
  assert.ok(p.left + 205 <= viewport.width);
});

test('a wide picker under a field near the right edge stays inside the window', () => {
  // The Walls material field in the Inspector, with the 360px picker.
  const p = placeAnchoredMenu({ left: 1124, top: 395, right: 1287, bottom: 431 }, { width: 360, height: 440 }, viewport);
  assert.equal(p.left, 1287 - 360);
  assert.equal(p.top, 436);
  assert.equal(p.maxHeight, undefined);
});

test('wider than the window: starts at the margin', () => {
  const p = placeAnchoredMenu({ left: 100, top: 10, right: 130, bottom: 40 }, { width: 600, height: 100 }, { width: 500, height: 800 });
  assert.equal(p.left, 8);
});

test('opens above when there is no room below', () => {
  const p = placeAnchoredMenu({ left: 400, top: 700, right: 430, bottom: 726 }, { width: 205, height: 300 }, viewport);
  assert.deepEqual(p, { left: 225, top: 395 });
});

test('too tall for either side: opens on the roomier side and scrolls', () => {
  const p = placeAnchoredMenu({ left: 400, top: 300, right: 430, bottom: 326 }, { width: 360, height: 800 }, viewport);
  assert.equal(p.top, 331);
  assert.equal(p.maxHeight, 900 - 8 - 331);
});
