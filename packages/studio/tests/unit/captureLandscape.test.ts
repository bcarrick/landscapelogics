// Landscape-first Property Capture (src/gis/propertyCapture.ts, lidar.ts), matching Landscape Logics for Mac:
// plant IDs on the lot first then nearest, context.md sections in landscape-first order, and the
// capture prompt asking for species before the house.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { assignPlantIDs, type LidarSummary } from '../../src/gis/lidar';
import { captureBuildInstructions, capturePrompt, captureWalls, renderContextMarkdown, startImages, type PropertyReport } from '../../src/gis/propertyCapture';

const lidar: LidarSummary = assignPlantIDs({
  survey: 'T',
  tiles: [],
  radiusM: 60,
  pointCount: 1,
  classes: {},
  groundZ: 100,
  terrainRangeM: 2,
  trees: [
    { x: 0, y: 25, heightM: 20, crownRadiusM: 6, onLot: false },
    { x: 8, y: -14, heightM: 12, crownRadiusM: 4, onLot: true },
    { x: -3, y: -12, heightM: 5, crownRadiusM: 2, onLot: true },
  ],
  shrubs: [
    { x: 0, y: 9, areaM2: 4, heightM: 1.5, lengthM: 2 },
    { x: 4, y: -7, areaM2: 3, heightM: 1, lengthM: 2 },
  ],
  files: [],
} as LidarSummary);

test('plant IDs put the lot first, then the nearest', () => {
  assert.deepEqual(lidar.trees.map((t) => [t.id, t.x]), [['T1', -3], ['T2', 8], ['T3', 0]]);
  assert.deepEqual(lidar.shrubs?.map((s) => [s.id, s.x]), [['S1', 4], ['S2', 0]]);
});

test('context.md reads landscape, yard, then house, with plant IDs', () => {
  const report = {
    address: '1 Test Lane',
    resolvedAddress: '1 Test Lane',
    lat: 43.2,
    lon: -77.5,
    geocodedLat: 43.2,
    geocodedLon: -77.5,
    createdAt: '2026-12-10T00:00:00Z',
    footprint: [[-10, -6], [10, -6], [10, 6], [-10, 6]],
    buildingTags: {},
    nearbyBuildings: 0,
    street: { kind: 'street', name: 'Test Lane', distanceM: 20, bearingDeg: 180 },
    features: [],
    images: [
      { file: 'street-level/streetview_01.jpg', source: 'Google Street View', kind: 'street', description: 'street', key: true },
      { file: 'aerial/esri_top_down_annotated.jpg', source: 'Esri', kind: 'aerial', description: 'annotated', key: true },
    ],
    notes: [],
    sources: ['Test source'],
    lidar,
  } as unknown as PropertyReport;
  const md = renderContextMarkdown(report);
  const at = (s: string) => md.indexOf(s);
  assert.ok(at('## MCP instructions') >= 0);
  assert.ok(at('## MCP instructions') < at('## How to build this property'));
  assert.ok(at('## How to build this property') < at('## Images to attach'));
  assert.ok(at('## Images to attach') < at('## Landscape'));
  assert.ok(at('## Landscape') < at('## Yard'));
  assert.ok(at('## Yard') < at('## House'));
  assert.ok(md.includes('| T2 | front yard'));
  assert.ok(md.includes('| S1 |'));
  assert.ok(md.includes('| E0 | (-10.0, -6.0) | (10.0, -6.0) | 20.0 m | 180° south | front |'));
  // Only what helps the build: no map links, camera tables or neighbor lists.
  assert.ok(!md.includes('## Image index') && !md.includes('Google Earth') && !md.includes('| Camera'));
  assert.ok(!/blender/i.test(md));
  assert.deepEqual(startImages(report).map((im) => im.file), ['aerial/esri_top_down_annotated.jpg', 'street-level/streetview_01.jpg']);
  assert.equal(capturePrompt(report), 'Follow context.md and build this property through MCP');
  const build = captureBuildInstructions(report);
  assert.ok(build.includes('Build this property in Landscape Logics now') && build.includes('Landscape Logics tools'));
  assert.ok(build.indexOf('2. Plants') < build.indexOf('4. Openings'));
  assert.ok(build.includes('`place_plants`'));
  assert.ok(build.indexOf('`place_plants`') < build.indexOf('`add_opening`'));
  assert.ok(build.includes('`save_project`') && build.includes('"Photo: …"'));
  assert.ok(!build.includes("Don't change the design yet"));
});

test('walls follow the design house edges, counter-clockwise', () => {
  const walls = captureWalls({ footprint: [[-10, 6], [10, 6], [10, -6], [-10, -6]], street: { kind: 'street', distanceM: 20, bearingDeg: 180 } });
  assert.equal(walls.length, 4);
  // A clockwise outline is reversed, as the design does, so E0 faces outward the same way.
  assert.deepEqual(walls.map((w) => [Math.round(w.facesDeg), w.side]), [[180, 'front'], [90, 'side'], [0, 'back'], [270, 'side']]);
});

test('field photos lead the images and the trust order', () => {
  const report = {
    address: 'Visit', resolvedAddress: 'Visit', lat: 0, lon: 0, geocodedLat: 0, geocodedLon: 0, createdAt: '2026-12-10T00:00:00Z',
    buildingTags: {}, nearbyBuildings: 0, features: [], notes: [], sources: [],
    images: [
      { file: 'aerial/esri_top_down_annotated.jpg', source: 'Esri', kind: 'aerial', description: 'annotated', key: true },
      { file: 'street-level/streetview_01.jpg', source: 'Google Street View', kind: 'street', description: 'street', key: true },
      { file: 'photos/a.jpg', source: 'Landscape Logics Field', kind: 'street', description: 'Front bed', key: true },
    ],
  } as unknown as PropertyReport;
  // The annotated aerial stays the overview; site photos come before Street View.
  assert.deepEqual(startImages(report).map((im) => im.file), ['aerial/esri_top_down_annotated.jpg', 'photos/a.jpg', 'street-level/streetview_01.jpg']);
  assert.match(captureBuildInstructions(report), /Field photos taken on site outrank everything else/);
  assert.match(captureBuildInstructions(report), /Field photo · …/);
  assert.equal(capturePrompt(report), 'Follow context.md and build this property through MCP');
});
