// The shared sample property used by the AI feature tests (src/demo/sampleProperty.ts).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { buildSampleBackyard, buildSampleBackyardBefore, SAMPLE_BUDGET_TARGET, SAMPLE_REQUESTS } from '../../src/demo/sampleProperty';
import { aiDialogPrefill } from '../../src/crm/requirements';
import type { PlantObj } from '../../src/model/types';

test('the before keeps the house, lot and existing trees and drops the new landscaping', () => {
  const full = buildSampleBackyard();
  const before = buildSampleBackyardBefore();
  const types = (p: typeof full) => p.objects.map((o) => o.type);
  assert.ok(types(before).includes('house'));
  assert.ok(types(before).includes('propertyLine'));
  for (const gone of ['pergola', 'kitchen', 'item', 'stringLights', 'markup', 'planter', 'custom', 'section'])
    assert.ok(!types(before).includes(gone as never), `${gone} should be gone`);
  assert.ok(before.objects.length < full.objects.length / 2);
  const trees = before.objects.filter((o): o is PlantObj => o.type === 'plant' && !!o.estimatedExisting).map((o) => o.species);
  assert.deepEqual([...trees].sort(), ['colorado-blue-spruce', 'eastern-redbud', 'japanese-maple', 'red-maple', 'river-birch']);
  const hardscape = before.objects.filter((o) => o.type === 'hardscape').map((o) => (o as { kind: string }).kind);
  assert.deepEqual([...hardscape].sort(), ['driveway', 'patio', 'walkway']);
});

test('the before opens the AI dialog with its requirements and budget', () => {
  const before = buildSampleBackyardBefore();
  assert.equal(before.crm?.budgetTarget, SAMPLE_BUDGET_TARGET);
  assert.equal(aiDialogPrefill(before.info.notes, before.crm, null), SAMPLE_REQUESTS.family);
});

test('each call builds a fresh copy', () => {
  const a = buildSampleBackyardBefore();
  const b = buildSampleBackyardBefore();
  assert.notEqual(a.id, b.id);
  a.objects.length = 0;
  assert.ok(b.objects.length > 0);
});
