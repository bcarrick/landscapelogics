// Google 3D views for Property Capture on Windows and the web (src/gis/orbit3d.ts): landscape-first
// order, framing on the lot, camera math, file names and the prompt that lists them.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { google3DAttribution, isKeyOrbit3D, orbit3DCamera, orbit3DFileName, orbit3DFraming, orbit3DPlan } from '../../src/gis/orbit3d';
import { captureBuildInstructions, capturePrompt, renderContextMarkdown, startImages, type PropertyReport } from '../../src/gis/propertyCapture';

test('3D views go landscape, yard, then house', () => {
  for (const c of ['quick', 'standard', 'detailed'] as const) {
    const rings = orbit3DPlan(c).map((s) => s.ring);
    const order = ['landscape', 'yard', 'yard-low', 'house'];
    const idx = rings.map((r) => order.indexOf(r));
    assert.deepEqual(idx, [...idx].sort((a, b) => a - b), `${c} is landscape first`);
    assert.equal(rings[0], 'landscape');
    assert.equal(rings[rings.length - 1], 'house');
  }
  // Landscape Logics for Mac counts these too (PropertyCaptureEngine.estimatedImages).
  assert.deepEqual(['quick', 'standard', 'detailed'].map((c) => orbit3DPlan(c as 'quick').length), [16, 28, 44]);
  assert.equal(orbit3DPlan('standard').filter(isKeyOrbit3D).length, 4);
});

test('framing aims at the lot and fits it in the frame', () => {
  const lot = orbit3DFraming({ parcelOutline: [[-20, -30], [30, -30], [30, 20], [-20, 20]] });
  assert.deepEqual(lot.target, [5, -5]);
  assert.ok(lot.baseDistance >= 40 && lot.baseDistance <= 140);
  assert.deepEqual(orbit3DFraming({}), { target: [0, 0], baseDistance: 60 });
  // A big parcel's center far from the house is pulled back toward the house.
  const farm = orbit3DFraming({ parcelOutline: [[-10, -10], [400, -10], [400, 400], [-10, 400]] });
  assert.ok(Math.hypot(...farm.target) <= 25.1);
  assert.equal(farm.baseDistance, 140);
});

test('the camera looks at the target along its heading', () => {
  // Facing north (heading 0) the camera sits south of the target.
  const [x, y, z] = orbit3DCamera({ ring: 'yard', headingDeg: 0, lookDownDeg: 45, distance: 1 }, [10, 0], 100);
  assert.equal(x, 10);
  assert.ok(Math.abs(y + 70.7) < 0.1 && Math.abs(z - 70.7) < 0.1);
  const [ex] = orbit3DCamera({ ring: 'yard', headingDeg: 90, lookDownDeg: 60, distance: 1 }, [0, 0], 100);
  assert.ok(ex < 0, 'facing east, the camera is west of the target');
  assert.equal(orbit3DFileName({ ring: 'yard-low', headingDeg: 45, lookDownDeg: 35, distance: 1 }, 72), '3d-orbit/orbit_yard-low_d072_tilt35_h045.jpg');
});

test('attribution lists each source once, most used first', () => {
  assert.equal(google3DAttribution(['Google;Airbus', 'Google', 'Landsat / Copernicus;Google;Airbus', '']), 'Google; Airbus; Landsat / Copernicus');
});

test('the prompt and context.md use the 3D views, still building in Landscape Logics over MCP', () => {
  const report = {
    address: '1 Test Lane',
    resolvedAddress: '1 Test Lane',
    lat: 43.2,
    lon: -77.5,
    geocodedLat: 43.2,
    geocodedLon: -77.5,
    createdAt: '2026-12-10T00:00:00Z',
    buildingTags: {},
    nearbyBuildings: 0,
    features: [],
    images: [
      { file: 'aerial/esri_top_down_annotated.jpg', source: 'Esri', kind: 'aerial', description: 'annotated', key: true },
      { file: 'aerial/esri_top_down.jpg', source: 'Esri', kind: 'aerial', description: 'plain', key: true },
      { file: '3d-orbit/orbit_yard_d060_tilt60_h000.jpg', source: 'Google Photorealistic 3D Tiles', kind: 'orbit', description: 'yard', key: true, camera: [0, -30, 52], headingDeg: 0, lookDownDeg: 60 },
      { file: '3d-orbit/orbit_house_d045_tilt22_h000.jpg', source: 'Google Photorealistic 3D Tiles', kind: 'orbit', description: 'house', key: false },
    ],
    notes: [],
    sources: [],
  } as unknown as PropertyReport;
  const prompt = capturePrompt(report);
  const build = captureBuildInstructions(report);
  assert.equal(prompt, 'Follow context.md and build this property through MCP');
  assert.match(build, /3d-orbit\/orbit_yard_\*/);
  // Only the sources this capture has are named: no Street View here.
  assert.match(build, /Trust the Google 3D photos for what is there/);
  assert.match(build, /Landscape Logics tools/);
  assert.doesNotMatch(prompt, /blender/i);
  assert.doesNotMatch(prompt, /claude/i);
  const md = renderContextMarkdown(report);
  assert.doesNotMatch(md, /blender/i);
  assert.match(md, /## MCP instructions/);
  assert.match(md, /- `3d-orbit\/orbit_yard_d060_tilt60_h000\.jpg`: yard/);
  // The 3D yard view comes before the plain aerial among the images to attach.
  const keys = startImages(report).map((im) => im.file);
  assert.ok(keys.indexOf('3d-orbit/orbit_yard_d060_tilt60_h000.jpg') < keys.indexOf('aerial/esri_top_down.jpg'));
});
