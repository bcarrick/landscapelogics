// Trim around sloped roofs: gutters only on the level eaves, gable walls flush under the roof.
// The straight skeleton only runs in the browser, so these use the faces it gives for a plain
// 10 m x 6 m house with a 0.4 m overhang at pitch 0.5.
import test from 'node:test';
import assert from 'node:assert/strict';
import {
  eaveRuns,
  gableEdgeSet,
  gableStrips,
  gableWall,
  gutterEdges,
  offsetPolyline,
  rakeLine,
  rakeSoffit,
  runPoints,
  type RoofFace,
  type RoofPt,
} from '../../src/three/builders/roofTrim';

const L = 10,
  W = 6,
  ov = 0.4,
  pitch = 0.5,
  wallTop = 3;
const eaveZ = wallTop - ov * pitch;
const ridgeZ = eaveZ + (W / 2 + ov) * pitch;
// eave ring, CCW: edge 0 front (long), 1 right end, 2 back (long), 3 left end
const eave = [
  { x: -ov, y: -ov },
  { x: L + ov, y: -ov },
  { x: L + ov, y: W + ov },
  { x: -ov, y: W + ov },
];
const P = (x: number, y: number, z: number): RoofPt => ({ x, y, z });

const gableFaces: RoofFace[] = [
  {
    edge: 0,
    vertical: false,
    pts: [P(-ov, -ov, eaveZ), P(L + ov, -ov, eaveZ), P(L + ov, W / 2, ridgeZ), P(-ov, W / 2, ridgeZ)],
  },
  {
    edge: 1,
    vertical: true,
    pts: [P(L + ov, -ov, eaveZ), P(L + ov, W + ov, eaveZ), P(L + ov, W / 2, ridgeZ)],
  },
  {
    edge: 2,
    vertical: false,
    pts: [P(L + ov, W + ov, eaveZ), P(-ov, W + ov, eaveZ), P(-ov, W / 2, ridgeZ), P(L + ov, W / 2, ridgeZ)],
  },
  {
    edge: 3,
    vertical: true,
    pts: [P(-ov, W + ov, eaveZ), P(-ov, -ov, eaveZ), P(-ov, W / 2, ridgeZ)],
  },
];

const hipRidge = (W / 2 + ov) * pitch + eaveZ;
const hipFaces: RoofFace[] = [
  {
    edge: 0,
    vertical: false,
    pts: [P(-ov, -ov, eaveZ), P(L + ov, -ov, eaveZ), P(L - W / 2, W / 2, hipRidge), P(W / 2, W / 2, hipRidge)],
  },
  {
    edge: 1,
    vertical: false,
    pts: [P(L + ov, -ov, eaveZ), P(L + ov, W + ov, eaveZ), P(L - W / 2, W / 2, hipRidge)],
  },
  {
    edge: 2,
    vertical: false,
    pts: [P(L + ov, W + ov, eaveZ), P(-ov, W + ov, eaveZ), P(W / 2, W / 2, hipRidge), P(L - W / 2, W / 2, hipRidge)],
  },
  {
    edge: 3,
    vertical: false,
    pts: [P(-ov, W + ov, eaveZ), P(-ov, -ov, eaveZ), P(W / 2, W / 2, hipRidge)],
  },
];

/** Height of the gable roof's sloped planes at a plan point (the lower of the two). */
function roofZ(x: number, y: number) {
  void x;
  const fromFront = y + ov,
    fromBack = W + ov - y;
  return eaveZ + Math.min(fromFront, fromBack) * pitch;
}

test('gable roof: gutters only on the two long eaves, never on the gable ends', () => {
  assert.deepEqual([...gableEdgeSet(gableFaces)].sort(), [1, 3]);
  assert.deepEqual(gutterEdges(gableFaces, 4), [0, 2]);
  const runs = eaveRuns(4, gableEdgeSet(gableFaces));
  assert.deepEqual(
    runs.map((r) => r.edges).sort((a, b) => a[0] - b[0]),
    [[0], [2]],
  );
  assert.ok(runs.every((r) => !r.closed));
  // each run spans one long side corner to corner
  for (const r of runs) {
    const pts = runPoints(eave, r);
    assert.equal(pts.length, 2);
    assert.ok(Math.abs(Math.hypot(pts[1].x - pts[0].x, pts[1].y - pts[0].y) - (L + 2 * ov)) < 1e-9);
  }
});

test('hip roof: gutters on every eave, as one closed loop', () => {
  assert.equal(gableEdgeSet(hipFaces).size, 0);
  assert.deepEqual(gutterEdges(hipFaces, 4), [0, 1, 2, 3]);
  const runs = eaveRuns(4, new Set());
  assert.equal(runs.length, 1);
  assert.ok(runs[0].closed);
  assert.equal(runPoints(eave, runs[0]).length, 4);
});

test('runs never wrap past a skipped edge', () => {
  const runs = eaveRuns(6, new Set([0, 3]));
  assert.deepEqual(
    runs.map((r) => r.edges),
    [
      [1, 2],
      [4, 5],
    ],
  );
});

test('gable wall sits on the wall line, as wide as the wall, and never above the roof', () => {
  for (const f of gableFaces.filter((g) => g.vertical)) {
    const wall = gableWall(f, eave, ov, wallTop);
    assert.equal(wall.length, 3);
    const xs = new Set(wall.map((v) => Math.round(v.x * 1e6)));
    assert.equal(xs.size, 1);
    assert.ok(xs.has(0) || xs.has(L * 1e6));
    const base = wall.filter((v) => Math.abs(v.z - wallTop) < 1e-9).map((v) => v.y);
    assert.equal(base.length, 2);
    assert.ok(Math.abs(Math.max(...base) - Math.min(...base) - W) < 1e-9, 'base spans the wall, not the overhang');
    assert.ok(Math.abs(Math.min(...wall.map((v) => v.z)) - wallTop) < 1e-9);
    for (const v of wall) assert.ok(v.z <= roofZ(v.x, v.y) + 1e-9, `gable wall point ${JSON.stringify(v)} pokes through the roof`);
    // the peak meets the ridge
    assert.ok(Math.abs(Math.max(...wall.map((v) => v.z)) - (eaveZ + (W / 2 + ov) * pitch)) < 1e-9);
  }
});

test('rake board follows the gable edge from corner over the peak to corner', () => {
  const f = gableFaces[1];
  const line = rakeLine(f, eave);
  assert.equal(line.length, 3);
  assert.deepEqual(
    line.map((v) => [v.y, v.z]),
    [
      [-ov, eaveZ],
      [W / 2, ridgeZ],
      [W + ov, eaveZ],
    ],
  );
  const soffit = rakeSoffit(f, eave, ov, 0.03);
  assert.equal(soffit.length, 2);
  for (const q of soffit) {
    // between the rake (x = L + ov) and the wall line (x = L), just under the roof
    assert.ok(q.every((v) => v.x > L - 1e-9 && v.x < L + ov + 1e-9));
    for (const v of q) assert.ok(Math.abs(roofZ(v.x, v.y) - 0.03 - v.z) < 1e-9);
  }
});

test('gutter line is pushed out from the eave and stops square at gable corners', () => {
  const run = eaveRuns(4, gableEdgeSet(gableFaces)).find((r) => r.edges[0] === 0)!;
  const g = offsetPolyline(runPoints(eave, run), 0.055, false);
  assert.deepEqual(
    g.map((v) => [Math.round(v.x * 1e6) / 1e6, Math.round(v.y * 1e6) / 1e6]),
    [
      [-ov, -ov - 0.055],
      [L + ov, -ov - 0.055],
    ],
  );
  // closed loops miter at corners
  const loop = offsetPolyline(eave, 0.055, true);
  assert.ok(Math.abs(loop[0].x - (-ov - 0.055)) < 1e-9 && Math.abs(loop[0].y - (-ov - 0.055)) < 1e-9);
});

test('no flat soffit strip is left under a rake', () => {
  const strips = gableStrips(eave, gableEdgeSet(gableFaces), ov);
  assert.equal(strips.length, 2);
  for (const s of strips) {
    let a = 0;
    for (let i = 0; i < s.length; i++) a += s[i].x * s[(i + 1) % s.length].y - s[(i + 1) % s.length].x * s[i].y;
    assert.ok(a > 0, 'strip is counter-clockwise');
    assert.ok(Math.abs(Math.abs(a) / 2 - (W + 2 * ov) * (ov + 0.002)) < 1e-9);
  }
});
