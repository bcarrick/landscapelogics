import { test } from 'node:test';
import assert from 'node:assert/strict';
import { encodeF32 } from '../../src/terrain/terrain';
import { gisReliefMeters, terrainPanelSummary } from '../../src/app/terrainSummary';
import type { TerrainData } from '../../src/model/types';

function terrain(over: Partial<TerrainData> = {}): TerrainData {
  return {
    base: 0,
    slope: { enabled: false, angle: 90, points: [] },
    resolution: 0.5,
    sculpt: null,
    paint: [],
    material: { id: 'grass' },
    detail: 0.5,
    gis: null,
    ...over,
  };
}

function grid(values: number[]): TerrainData['gis'] {
  return { nx: 2, ny: 2, data: encodeF32(Float32Array.from(values)) };
}

test('GIS relief is the height span of the elevation grid', () => {
  assert.equal(gisReliefMeters(null), null);
  assert.ok(Math.abs((gisReliefMeters(grid([0, 0.2, 0.4, 1.2])) ?? 0) - 1.2) < 1e-5);
});

test('Terrain panel summary uses GIS relief when the manual slope is off', () => {
  assert.equal(terrainPanelSummary(terrain(), 'imperial'), 'Flat');
  assert.equal(terrainPanelSummary(terrain({ slope: { enabled: true, angle: 90, points: [] } }), 'imperial'), 'Sloped');
  const rolling = terrainPanelSummary(terrain({ gis: grid([0, 0.3, 0.6, 1.5]) }), 'metric');
  assert.match(rolling, /relief/);
  assert.notEqual(rolling, 'Flat');
  assert.equal(terrainPanelSummary(terrain({ gis: grid([1, 1.02, 1.01, 1.03]) }), 'metric'), 'Flat');
});
