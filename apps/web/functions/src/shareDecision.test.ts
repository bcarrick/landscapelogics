import { test } from 'node:test';
import assert from 'node:assert/strict';
import { canApplyDecision, parseShareDecision } from './shareDecision.js';

const base = {
  shareId: 'AbCdEfGhIjKlMnOpQrStUvWx',
  requestId: 'QwErTyUiOpAsDfGhJkLzXcVb',
  kind: 'favorite',
  optionId: 'project_1',
  name: '',
  text: '',
};

test('homeowner decisions require safe ids and an approval name', () => {
  assert.deepEqual(parseShareDecision(base), base);
  assert.equal(parseShareDecision({ ...base, shareId: 'short' }), null);
  assert.equal(parseShareDecision({ ...base, requestId: 'same' }), null);
  assert.equal(parseShareDecision({ ...base, kind: 'approve' }), null);
  assert.equal(parseShareDecision({ ...base, text: 'x'.repeat(2001) }), null);
  assert.equal(parseShareDecision({ ...base, name: ' '.repeat(81) + 'Pat' }), null);
  assert.equal(parseShareDecision({ ...base, kind: 'comment' }), null);
  assert.equal(parseShareDecision({ ...base, extra: true }), null);
  assert.equal(parseShareDecision({ ...base, kind: 'approve', name: '  Pat Doe  ' })?.name, 'Pat Doe');
});

test('favorites stay replaceable while approval is final', () => {
  assert.equal(canApplyDecision(null, 'favorite'), true);
  assert.equal(canApplyDecision(null, 'approve'), true);
  assert.equal(canApplyDecision({ kind: 'favorite', optionId: 'a', updatedAt: 1 }, 'favorite'), true);
  assert.equal(canApplyDecision({ kind: 'favorite', optionId: 'a', updatedAt: 1 }, 'approve'), true);
  assert.equal(canApplyDecision({ kind: 'approve', optionId: 'a', updatedAt: 1 }, 'favorite'), false);
  assert.equal(canApplyDecision({ kind: 'approve', optionId: 'a', updatedAt: 1 }, 'approve'), false);
});
