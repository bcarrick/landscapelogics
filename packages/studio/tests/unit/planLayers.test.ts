// 2D plan layers: the same groups, defaults and toggle rules on the web, and the Mac's copy of the list.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  PLAN_LAYER_GROUPS,
  hiddenPlanGroupCount,
  planLayerCount,
  planLayerHidden,
  planLayerRows,
  planLayerSolo,
  soloPlanLayer,
  togglePlanLayer,
} from '../../src/plan/planLayers';

const root = join(dirname(fileURLToPath(import.meta.url)), '../../../..');

test('every plan layer starts visible and no type belongs to two groups', () => {
  assert.equal(hiddenPlanGroupCount([]), 0);
  assert.equal(PLAN_LAYER_GROUPS.length, 9);
  const seen = new Set<string>();
  for (const g of PLAN_LAYER_GROUPS) {
    assert.ok(g.id && g.label && /^#[0-9a-f]{6}$/.test(g.color), g.id);
    assert.ok(g.types.length > 0, g.id);
    assert.equal(planLayerHidden(g, []), false, g.id);
    assert.equal(planLayerSolo(g, []), false, g.id);
    for (const t of g.types) {
      assert.equal(seen.has(t), false, t);
      seen.add(t);
    }
  }
  assert.ok(seen.has('plant'));
});

test('hiding a group hides all of its types, and hiding it again shows them', () => {
  const plants = PLAN_LAYER_GROUPS[0];
  const hidden = togglePlanLayer([], plants.types);
  assert.deepEqual(hidden, ['plant']);
  assert.equal(planLayerHidden(plants, hidden), true);
  assert.equal(hiddenPlanGroupCount(hidden), 1);
  assert.deepEqual(togglePlanLayer(hidden, plants.types), []);
});

test('a partly hidden group counts as visible until every type is hidden', () => {
  const items = PLAN_LAYER_GROUPS.find((g) => g.id === 'items')!;
  assert.equal(planLayerHidden(items, ['stringLights']), false);
  assert.deepEqual(new Set(togglePlanLayer(['stringLights'], items.types)), new Set(items.types));
});

test('solo hides every other layer, and soloing that layer again shows all', () => {
  const plants = PLAN_LAYER_GROUPS[0];
  const solo = soloPlanLayer([], plants.types);
  assert.equal(solo.includes('plant'), false);
  assert.equal(planLayerSolo(plants, solo), true);
  assert.equal(planLayerHidden(plants, solo), false);
  for (const g of PLAN_LAYER_GROUPS) {
    if (g.id === 'plants') continue;
    assert.equal(planLayerHidden(g, solo), true, g.id);
  }
  assert.deepEqual(soloPlanLayer(solo, plants.types), []);
});

test('counts skip objects that are individually hidden', () => {
  const plants = PLAN_LAYER_GROUPS[0];
  const n = planLayerCount(
    [
      { type: 'plant' },
      { type: 'plant', hidden: true },
      { type: 'house' },
    ],
    plants.types,
  );
  assert.equal(n, 1);
  const rows = planLayerRows([{ type: 'plant' }, { type: 'wall', hidden: true }], []);
  assert.equal(rows.find((r) => r.id === 'plants')?.count, 1);
  assert.equal(rows.find((r) => r.id === 'walls')?.count, 0);
  assert.equal(rows.every((r) => !r.hidden && !r.solo), true);
});

test("the Mac's PlanLayers list matches these groups, labels, colors and types", () => {
  const swift = readFileSync(join(root, 'apps/mac/Sources/LandscapeLogicsCore/PlanLayers.swift'), 'utf8');
  const found = [...swift.matchAll(/PlanLayerGroup\(id: "([^"]+)", label: "([^"]+)", color: "(#[0-9a-fA-F]{6})", types: \[([^\]]*)\]\)/g)].map((m) => ({
    id: m[1],
    label: m[2],
    color: m[3].toLowerCase(),
    types: [...m[4].matchAll(/"([^"]+)"/g)].map((t) => t[1]),
  }));
  assert.deepEqual(
    found,
    PLAN_LAYER_GROUPS.map((g) => ({ ...g, color: g.color.toLowerCase() })),
  );
});
