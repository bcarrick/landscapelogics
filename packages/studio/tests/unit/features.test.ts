// Settings → Features: defaults, saved choices and the "Show everything" / "Defaults" buttons.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { FEATURES, featureOn, allFeaturesOn, defaultFeatures, upgradeSavedFeatures } from '../../src/app/features';

test('the core selling flow, AI assistants and precision aids are on by default and specialist tools are off', () => {
  for (const id of ['propertyCapture', 'presentation', 'estimates', 'assistants', 'precision'] as const) {
    assert.equal(featureOn(undefined, id), true, id);
  }
  for (const id of ['construction', 'analysis', 'camera', 'fieldVisits'] as const) {
    assert.equal(featureOn(undefined, id), false, id);
  }
});

test('a saved choice wins over the edition default, which wins over the built-in default', () => {
  assert.equal(featureOn({}, 'fieldVisits', { fieldVisits: true }), true);
  assert.equal(featureOn({ fieldVisits: false }, 'fieldVisits', { fieldVisits: true }), false);
  assert.equal(featureOn({ presentation: false }, 'presentation'), false);
});

test('Show everything and Defaults cover every feature', () => {
  const all = allFeaturesOn();
  const def = defaultFeatures({ fieldVisits: true });
  for (const f of FEATURES) {
    assert.equal(all[f.id], true, f.id);
    assert.equal(def[f.id], f.id === 'fieldVisits' ? true : f.default, f.id);
  }
});

test('feature ids are unique and every feature explains itself', () => {
  assert.equal(new Set(FEATURES.map((f) => f.id)).size, FEATURES.length);
  for (const f of FEATURES) assert.ok(f.label && f.description.length > 20, f.id);
});

test('people who never chose follow the new defaults; their own choices are kept', () => {
  assert.equal(featureOn(upgradeSavedFeatures(undefined), 'assistants'), true);
  assert.equal(featureOn(upgradeSavedFeatures({}), 'assistants'), true);
  assert.equal(featureOn(upgradeSavedFeatures(undefined), 'precision'), true);
  assert.equal(featureOn(upgradeSavedFeatures({}), 'precision'), true);
  // Switched precision aids off themselves: stays off.
  assert.deepEqual(upgradeSavedFeatures({ precision: false }), { precision: false });
  assert.equal(featureOn(upgradeSavedFeatures({ precision: false }), 'precision'), false);
  // Switched assistants off themselves: stays off.
  assert.deepEqual(upgradeSavedFeatures({ assistants: false }), { assistants: false });
  // Turned on one specialist tool: kept as is.
  assert.deepEqual(upgradeSavedFeatures({ analysis: true }), { analysis: true });
});

test('a saved press of the old Defaults button is cleared so the new defaults apply', () => {
  const old = { propertyCapture: true, presentation: true, estimates: true, construction: false, analysis: false,
    camera: false, assistants: false, precision: false };
  for (const fieldVisits of [false, true]) {
    const up = upgradeSavedFeatures({ ...old, fieldVisits });
    assert.deepEqual(up, {});
    assert.equal(featureOn(up, 'assistants'), true);
    assert.equal(featureOn(up, 'precision'), true);
    assert.equal(featureOn(up, 'fieldVisits', { fieldVisits: true }), true);
  }
  // Any difference from the old defaults is a real choice and is kept.
  const own = { ...old, fieldVisits: false, precision: true };
  assert.equal(upgradeSavedFeatures(own), own);
  // Show everything is kept too.
  const all = allFeaturesOn();
  assert.equal(upgradeSavedFeatures(all), all);
  assert.equal(featureOn(upgradeSavedFeatures(allFeaturesOn()), 'construction'), true);
});
