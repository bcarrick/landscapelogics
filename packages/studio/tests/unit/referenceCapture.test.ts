// The reference capture (tests/fixtures/reference-capture, 1144 Amberwood Lane, Webster NY): regenerates
// context.md and the capture prompt from its metadata.json and compares them with the checked-in snapshots,
// so every change to the capture text shows up as a reviewable diff. After an intended change, refresh them:
//   npm run capture:snapshot -w @landscapelogics/studio
// Also checks the design scorer (src/gis/captureScore.ts) on made-up designs and on the capture's own
// starting design.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import * as capture from '../../src/gis/propertyCapture';
import { projectFromReport } from '../../src/gis/captureDesign';
import { groundTruthFromReport, polygonIoU, scoreCaptureDesign, type CaptureGroundTruth } from '../../src/gis/captureScore';
import { newHouse, newPlant, newProject } from '../../src/model/defaults';
import type { PropertyReport } from '../../src/gis/propertyCapture';

const dir = new URL('../fixtures/reference-capture/', import.meta.url);
const update = process.env.UPDATE_SNAPSHOTS === '1';
const hasFixture = existsSync(new URL('metadata.json', dir));
const report = hasFixture ? (JSON.parse(readFileSync(new URL('metadata.json', dir), 'utf8')) as PropertyReport) : undefined;

/** Every text the capture writes for the assistant, by snapshot file name. */
function captureTexts(r: PropertyReport): Record<string, string> {
  return {
    'context.md': capture.renderContextMarkdown(r),
    'prompt.txt': capture.capturePrompt(r),
  };
}

test('reference capture: context.md and the prompt match the snapshots', { skip: !hasFixture && 'no fixture yet' }, () => {
  const snapDir = new URL('snapshots/', dir);
  if (update) mkdirSync(snapDir, { recursive: true });
  const stale: string[] = [];
  for (const [file, text] of Object.entries(captureTexts(report!))) {
    const at = new URL(file, snapDir);
    if (update) {
      writeFileSync(at, text);
      continue;
    }
    if (!existsSync(at) || readFileSync(at, 'utf8') !== text) stale.push(file);
  }
  assert.deepEqual(stale, [], `Capture text changed: ${stale.join(', ')}. If that's intended, run \`npm run capture:snapshot -w @landscapelogics/studio\` and commit the new snapshots.`);
});

test('reference capture: the starting design scores what the capture measured', { skip: !hasFixture && 'no fixture yet' }, () => {
  const truth = JSON.parse(readFileSync(new URL('ground-truth.json', dir), 'utf8')) as CaptureGroundTruth;
  const score = scoreCaptureDesign(projectFromReport(report!), truth);
  // The starting design is built from the same outline and LiDAR the truth was seeded from, so the house
  // should land on it. This guards the scorer and captureDesign.ts, not the AI.
  assert.ok(score.house.found);
  assert.ok(score.house.footprintIoU! > 0.95, `footprint IoU ${score.house.footprintIoU}`);
});

const truth: CaptureGroundTruth = {
  address: '1 Test Lane',
  provenance: {},
  house: {
    footprint: [[-10, -6], [10, -6], [10, 6], [-10, 6]],
    eaveM: 5.5,
    roofStyle: 'gable',
    walls: [{ id: 'E0', windows: 2, doors: 1 }],
  },
  trees: [
    { id: 'T1', x: 0, y: -15, heightM: 12, crownRadiusM: 4, species: 'red-maple' },
    { id: 'T2', x: 15, y: 10, heightM: 18, crownRadiusM: 5, species: null },
  ],
  shrubs: [{ id: 'S1', x: -5, y: -8, heightM: 1.2, areaM2: 3 }],
};

function design(opts: { treeOffset?: number; species?: string; skipT2?: boolean; eave?: number }) {
  const p = newProject('test');
  const h = newHouse([{ x: -10, y: -6 }, { x: 10, y: -6 }, { x: 10, y: 6 }, { x: -10, y: 6 }]);
  h.floorHeight = 0.3;
  h.wallHeight = (opts.eave ?? 5.5) - 0.3;
  h.roof.style = 'gable';
  p.objects.push(h);
  const t1 = newPlant(opts.species ?? 'red-maple', opts.treeOffset ?? 0, -15);
  t1.name = 'T1';
  p.objects.push(t1);
  if (!opts.skipT2) p.objects.push(newPlant('red-maple', 15, 10));
  p.objects.push(newPlant('korean-spice-viburnum', -5, -8));
  return p;
}

test('scorer: the right design beats a wrong one', () => {
  const good = scoreCaptureDesign(design({}), truth);
  const bad = scoreCaptureDesign(design({ treeOffset: 3.5, species: 'eastern-white-pine', skipT2: true, eave: 8 }), truth);
  assert.equal(good.house.footprintIoU, 1);
  assert.equal(good.trees.filter((m) => m.design).length, 2);
  assert.equal(good.trees[0].species, 'right');
  assert.equal(bad.trees.find((m) => m.truth === 'T2')?.design, undefined);
  assert.equal(bad.trees[0].species, 'wrong');
  assert.ok(good.total > bad.total + 20, `${good.total} vs ${bad.total}`);
});

test('scorer: IoU of offset squares', () => {
  const a: [number, number][] = [[0, 0], [2, 0], [2, 2], [0, 2]];
  const b: [number, number][] = [[1, 0], [3, 0], [3, 2], [1, 2]];
  assert.ok(Math.abs(polygonIoU(a, b) - 1 / 3) < 0.02);
});

test('scorer: ground truth seeds from a report with species unknown', () => {
  const g = groundTruthFromReport({
    resolvedAddress: 'x',
    footprint: [[0, 0], [1, 0], [1, 1]],
    lidar: { building: { eaveM: 5, ridgeM: 8 }, trees: [{ id: 'T1', x: 1, y: 2, heightM: 9, crownRadiusM: 3 }], shrubs: [] },
  });
  assert.equal(g.trees[0].species, null);
  assert.equal(g.house.walls?.length, 3);
  assert.equal(g.provenance.species.verified, false);
});
