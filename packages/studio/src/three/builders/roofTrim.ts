// Pure geometry for the trim around a sloped (hip / gable) roof: which eave edges get fascia and
// gutters, the gable wall under each gable end, the rake boards and soffits. Kept free of three.js
// so it can be unit tested in Node (the straight skeleton itself only runs in the browser).
import type { Vec2 } from '../../model/types';

export interface RoofPt {
  x: number;
  y: number;
  z: number;
}

export interface RoofFace {
  pts: RoofPt[];
  /** Index of the eave-ring edge this face rises from, or -1. */
  edge: number;
  /** True for a vertical gable end (all points colinear in plan). */
  vertical: boolean;
}

/** Eave-ring edges that end in a vertical gable. These get rake boards, never gutters. */
export function gableEdgeSet(faces: RoofFace[]): Set<number> {
  const s = new Set<number>();
  for (const f of faces) if (f.vertical && f.edge >= 0) s.add(f.edge);
  return s;
}

/** Eave-ring edges that run level along the bottom of a roof slope: the only ones that get fascia and gutters. */
export function gutterEdges(faces: RoofFace[], ringLength: number): number[] {
  const gables = gableEdgeSet(faces);
  const out: number[] = [];
  for (let k = 0; k < ringLength; k++) if (!gables.has(k)) out.push(k);
  return out;
}

/**
 * Groups the eave edges (all ring edges except `skip`) into runs of consecutive edges. With nothing
 * skipped the whole ring is one closed run.
 */
export function eaveRuns(ringLength: number, skip: Set<number>): { edges: number[]; closed: boolean }[] {
  const n = ringLength;
  if (n < 2) return [];
  if (![...skip].some((k) => k >= 0 && k < n)) return [{ edges: [...Array(n).keys()], closed: true }];
  // start just after a skipped edge so no run wraps around index 0
  let start = 0;
  while (!skip.has(start)) start++;
  const runs: { edges: number[]; closed: boolean }[] = [];
  let cur: number[] = [];
  for (let i = 1; i <= n; i++) {
    const k = (start + i) % n;
    if (skip.has(k)) {
      if (cur.length) runs.push({ edges: cur, closed: false });
      cur = [];
    } else cur.push(k);
  }
  if (cur.length) runs.push({ edges: cur, closed: false });
  return runs;
}

/** The ring points along a run of edges (closed runs repeat no point). */
export function runPoints(ring: Vec2[], run: { edges: number[]; closed: boolean }): Vec2[] {
  const n = ring.length;
  const pts = run.edges.map((k) => ring[k]);
  if (!run.closed) pts.push(ring[(run.edges[run.edges.length - 1] + 1) % n]);
  return pts;
}

function outward(a: Vec2, b: Vec2): Vec2 {
  const L = Math.hypot(b.x - a.x, b.y - a.y) || 1;
  // ring is CCW, so the outside is to the right of travel
  return { x: (b.y - a.y) / L, y: -(b.x - a.x) / L };
}

/**
 * Pushes a CCW polyline outward by `d`, mitering inner corners. Open ends move straight out from
 * their own edge, so a gutter stops square at a gable corner.
 */
export function offsetPolyline(pts: Vec2[], d: number, closed: boolean): Vec2[] {
  const n = pts.length;
  const out: Vec2[] = [];
  for (let i = 0; i < n; i++) {
    const hasPrev = closed || i > 0;
    const hasNext = closed || i < n - 1;
    const prev = pts[(i - 1 + n) % n],
      cur = pts[i],
      next = pts[(i + 1) % n];
    const n0 = hasPrev ? outward(prev, cur) : null;
    const n1 = hasNext ? outward(cur, next) : null;
    if (n0 && n1) {
      const mx = n0.x + n1.x,
        my = n0.y + n1.y;
      const dot = mx * n0.x + my * n0.y;
      if (dot > 0.25) {
        const k = d / dot;
        out.push({ x: cur.x + mx * k, y: cur.y + my * k });
        continue;
      }
    }
    const nn = n0 ?? n1 ?? { x: 0, y: 0 };
    out.push({ x: cur.x + nn.x * d, y: cur.y + nn.y * d });
  }
  return out;
}

/** Keeps the part of a planar polygon at or above height `z0`. */
export function clipAbove(pts: RoofPt[], z0: number): RoofPt[] {
  const out: RoofPt[] = [];
  for (let i = 0; i < pts.length; i++) {
    const a = pts[i],
      b = pts[(i + 1) % pts.length];
    const ina = a.z >= z0 - 1e-9,
      inb = b.z >= z0 - 1e-9;
    if (ina) out.push(a);
    if (ina !== inb) {
      const t = (z0 - a.z) / (b.z - a.z);
      out.push({ x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t, z: z0 });
    }
  }
  const q: RoofPt[] = [];
  for (const v of out) {
    const l = q[q.length - 1];
    if (!l || Math.abs(l.x - v.x) + Math.abs(l.y - v.y) + Math.abs(l.z - v.z) > 1e-9) q.push(v);
  }
  if (q.length > 1) {
    const f = q[0],
      l = q[q.length - 1];
    if (Math.abs(f.x - l.x) + Math.abs(f.y - l.y) + Math.abs(f.z - l.z) <= 1e-9) q.pop();
  }
  return q;
}

function inwardOf(ring: Vec2[], edge: number): Vec2 {
  const p = ring[edge],
    q = ring[(edge + 1) % ring.length];
  const L = Math.hypot(q.x - p.x, q.y - p.y) || 1;
  return { x: -(q.y - p.y) / L, y: (q.x - p.x) / L };
}

/**
 * Gable wall for a vertical gable end on the eave ring: moved in by the overhang to the wall line
 * and cut off at the wall top. The gable end's sloped sides follow the roof planes, so after the
 * move they still do, and the cut lands exactly on the wall corners. (Raising the bottom to the
 * wall top instead pushes the sides above the roof, which shows as a dark slit through it.)
 */
export function gableWall(face: RoofFace, eaveRing: Vec2[], overhang: number, wallTop: number): RoofPt[] {
  const nIn = inwardOf(eaveRing, face.edge);
  const moved = face.pts.map((v) => ({
    x: v.x + nIn.x * overhang,
    y: v.y + nIn.y * overhang,
    z: v.z,
  }));
  return clipAbove(moved, wallTop);
}

/** A gable end's top outline (the rake), from one eave corner over the peak to the other, in ring order. */
export function rakeLine(face: RoofFace, eaveRing: Vec2[]): RoofPt[] {
  const p = eaveRing[face.edge],
    q = eaveRing[(face.edge + 1) % eaveRing.length];
  const L = Math.hypot(q.x - p.x, q.y - p.y) || 1;
  const ux = (q.x - p.x) / L,
    uy = (q.y - p.y) / L;
  const s = (v: RoofPt) => (v.x - p.x) * ux + (v.y - p.y) * uy;
  const sorted = face.pts.slice().sort((a, b) => s(a) - s(b));
  // drop the low base points between the two corners
  const minZ = Math.min(...sorted.map((v) => v.z));
  return sorted.filter((v, i) => i === 0 || i === sorted.length - 1 || v.z > minZ + 1e-6);
}

/**
 * Sloped soffit strips under a gable's rake overhang: for each rake segment, the quad between the
 * rake and the same line moved in to the wall line, `drop` below the roof.
 */
export function rakeSoffit(face: RoofFace, eaveRing: Vec2[], overhang: number, drop: number): RoofPt[][] {
  if (overhang <= 1e-4) return [];
  const nIn = inwardOf(eaveRing, face.edge);
  const line = rakeLine(face, eaveRing);
  const quads: RoofPt[][] = [];
  for (let i = 0; i < line.length - 1; i++) {
    const a = line[i],
      b = line[i + 1];
    const mv = (v: RoofPt) => ({
      x: v.x + nIn.x * overhang,
      y: v.y + nIn.y * overhang,
      z: v.z - drop,
    });
    quads.push([{ ...a, z: a.z - drop }, { ...b, z: b.z - drop }, mv(b), mv(a)]);
  }
  return quads;
}

/** Plan strips between each gable's eave edge and its wall line (no flat soffit under a rake). */
export function gableStrips(eaveRing: Vec2[], gables: Set<number>, overhang: number): Vec2[][] {
  const out: Vec2[][] = [];
  for (const e of gables) {
    const p = eaveRing[e],
      q = eaveRing[(e + 1) % eaveRing.length];
    const nIn = inwardOf(eaveRing, e);
    // a hair wider than the overhang so nothing thin is left against the wall
    const d = overhang + 0.002;
    out.push([p, { x: p.x + nIn.x * d, y: p.y + nIn.y * d }, { x: q.x + nIn.x * d, y: q.y + nIn.y * d }, q].reverse());
  }
  return out;
}
