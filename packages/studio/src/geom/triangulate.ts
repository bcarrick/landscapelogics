// Polygon triangulation helpers.
import * as THREE from 'three';
import Delaunator from 'delaunator';
import type { Vec2 } from '../model/types';
import { boundsOf, closestOnSegment, polyArea, pointInPolygon } from './path';

export interface Tri2D {
  pts: Vec2[];
  idx: number[];
}

/** Ear-clipping triangulation of a polygon with holes (boundary vertices only). */
export function triangulateFlat(outer: Vec2[], holes: Vec2[][] = []): Tri2D {
  const o = polyArea(outer) < 0 ? outer.slice().reverse() : outer.slice();
  const hs = holes.filter((h) => h.length >= 3).map((h) => (polyArea(h) > 0 ? h.slice().reverse() : h.slice()));
  const contour = o.map((p) => new THREE.Vector2(p.x, p.y));
  const holeV = hs.map((h) => h.map((p) => new THREE.Vector2(p.x, p.y)));
  const faces = THREE.ShapeUtils.triangulateShape(contour, holeV);
  const pts: Vec2[] = [...o, ...hs.flat()];
  const idx: number[] = [];
  for (const f of faces) idx.push(f[0], f[1], f[2]);
  return { pts, idx };
}

function resample(ring: Vec2[], step: number): Vec2[] {
  const out: Vec2[] = [];
  const n = ring.length;
  for (let i = 0; i < n; i++) {
    const a = ring[i],
      b = ring[(i + 1) % n];
    const l = Math.hypot(b.x - a.x, b.y - a.y);
    const k = Math.max(1, Math.ceil(l / step));
    for (let j = 0; j < k; j++) out.push({ x: a.x + ((b.x - a.x) * j) / k, y: a.y + ((b.y - a.y) * j) / k });
  }
  return out;
}

/**
 * Dense triangulation with interior points every `spacing` meters, so the surface can bend to
 * follow the terrain. Boundary vertices are kept exactly.
 */
export function triangulateDense(outer: Vec2[], holes: Vec2[][], spacing: number): Tri2D {
  const rings = [outer, ...holes.filter((h) => h.length >= 3)];
  const pts: Vec2[] = [];
  for (const r of rings) pts.push(...resample(r, spacing * 0.5));
  const b = boundsOf(outer);
  const w = b.maxX - b.minX,
    h = b.maxY - b.minY;
  // keep the vertex count reasonable for very large shapes
  let s = spacing;
  while ((w / s) * (h / s) > 12000) s *= 1.5;
  const minD = s * 0.35;
  for (let y = b.minY + s * 0.5; y < b.maxY; y += s)
    for (let x = b.minX + s * 0.5; x < b.maxX; x += s) {
      const p = { x, y };
      if (!pointInPolygon(p, outer)) continue;
      let inHole = false;
      for (const hr of holes) if (hr.length >= 3 && pointInPolygon(p, hr)) inHole = true;
      if (inHole) continue;
      let near = false;
      for (const r of rings) {
        for (let i = 0; i < r.length && !near; i++) if (closestOnSegment(p, r[i], r[(i + 1) % r.length]).d < minD) near = true;
        if (near) break;
      }
      if (!near) pts.push(p);
    }
  if (pts.length < 3) return triangulateFlat(outer, holes);
  const coords = new Float64Array(pts.length * 2);
  pts.forEach((p, i) => {
    coords[i * 2] = p.x;
    coords[i * 2 + 1] = p.y;
  });
  let d: Delaunator<Float64Array>;
  try {
    d = new Delaunator(coords);
  } catch {
    return triangulateFlat(outer, holes);
  }
  const idx: number[] = [];
  const t = d.triangles;
  for (let i = 0; i < t.length; i += 3) {
    const a = pts[t[i]],
      bb = pts[t[i + 1]],
      c = pts[t[i + 2]];
    const cen = { x: (a.x + bb.x + c.x) / 3, y: (a.y + bb.y + c.y) / 3 };
    if (!pointInPolygon(cen, outer)) continue;
    let bad = false;
    for (const hr of holes) if (hr.length >= 3 && pointInPolygon(cen, hr)) bad = true;
    if (bad) continue;
    // ensure CCW winding in plan space
    const cr = (bb.x - a.x) * (c.y - a.y) - (bb.y - a.y) * (c.x - a.x);
    if (cr > 0) idx.push(t[i], t[i + 1], t[i + 2]);
    else idx.push(t[i], t[i + 2], t[i + 1]);
  }
  return { pts, idx };
}

export interface TriGrid {
  x0: number;
  y0: number;
  nx: number;
  ny: number;
  step: number;
}

function clipHalfPlane(poly: Vec2[], dist: (p: Vec2) => number): Vec2[] {
  const n = poly.length;
  if (n < 3) return [];
  const out: Vec2[] = [];
  const push = (p: Vec2) => {
    const last = out[out.length - 1];
    if (!last || Math.abs(last.x - p.x) > 1e-9 || Math.abs(last.y - p.y) > 1e-9) out.push(p);
  };
  let prev = poly[n - 1];
  let dPrev = dist(prev);
  for (let i = 0; i < n; i++) {
    const cur = poly[i];
    const dCur = dist(cur);
    const prevIn = dPrev >= 0;
    const curIn = dCur >= 0;
    if (prevIn !== curIn) {
      const denom = dPrev - dCur;
      const t = Math.abs(denom) > 1e-15 ? Math.max(0, Math.min(1, dPrev / denom)) : 0.5;
      push({ x: prev.x + (cur.x - prev.x) * t, y: prev.y + (cur.y - prev.y) * t });
    }
    if (curIn) push(cur);
    prev = cur;
    dPrev = dCur;
  }
  if (out.length > 1) {
    const first = out[0],
      last = out[out.length - 1];
    if (Math.abs(first.x - last.x) <= 1e-9 && Math.abs(first.y - last.y) <= 1e-9) out.pop();
  }
  return out.length >= 3 ? out : [];
}

/**
 * Triangulate a polygon with holes by clipping its ear-clipped triangles against every cell and
 * diagonal of the terrain heightfield grid. Each emitted triangle lies completely inside a single
 * planar terrain triangle, so a draped surface at positive offset never dips beneath the terrain
 * mesh even across steep ridges, grade breaks, or stepped elevation grids.
 */
export function triangulateOnGrid(outer: Vec2[], holes: Vec2[][], grid: TriGrid): Tri2D {
  const base = triangulateFlat(outer, holes);
  if (!base.idx.length || grid.nx < 2 || grid.ny < 2 || grid.step <= 0) return base;

  const pts: Vec2[] = [];
  const idx: number[] = [];
  const vertMap = new Map<string, number>();
  const addVert = (p: Vec2): number => {
    const key = `${Math.round(p.x * 1e5)},${Math.round(p.y * 1e5)}`;
    const hit = vertMap.get(key);
    if (hit !== undefined) return hit;
    const i = pts.length;
    pts.push(p);
    vertMap.set(key, i);
    return i;
  };
  const emitConvex = (poly: Vec2[]) => {
    if (poly.length < 3) return;
    const area = polyArea(poly);
    if (Math.abs(area) <= 1e-10) return;
    const ring = area < 0 ? poly.slice().reverse() : poly;
    const v0 = addVert(ring[0]);
    for (let k = 1; k < ring.length - 1; k++) {
      const v1 = addVert(ring[k]);
      const v2 = addVert(ring[k + 1]);
      if (v0 === v1 || v1 === v2 || v2 === v0) continue;
      const a = pts[v0],
        b = pts[v1],
        c = pts[v2];
      const cr = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
      if (cr > 1e-10) idx.push(v0, v1, v2);
      else if (cr < -1e-10) idx.push(v0, v2, v1);
    }
  };

  const { x0, y0, nx, ny, step } = grid;
  const xMaxGrid = x0 + (nx - 1) * step;
  const yMaxGrid = y0 + (ny - 1) * step;

  for (let t = 0; t < base.idx.length; t += 3) {
    const p0 = base.pts[base.idx[t]];
    const p1 = base.pts[base.idx[t + 1]];
    const p2 = base.pts[base.idx[t + 2]];
    const tx0 = Math.min(p0.x, p1.x, p2.x);
    const tx1 = Math.max(p0.x, p1.x, p2.x);
    const ty0 = Math.min(p0.y, p1.y, p2.y);
    const ty1 = Math.max(p0.y, p1.y, p2.y);
    if (tx1 - tx0 <= 1e-9 || ty1 - ty0 <= 1e-9) continue;

    const tri = [p0, p1, p2];
    const cStart = tx0 < x0 ? -1 : Math.min(nx - 1, Math.floor((tx0 - x0) / step));
    const cEnd = tx1 > xMaxGrid ? nx - 1 : Math.max(-1, Math.ceil((tx1 - x0) / step) - 1);

    for (let i = cStart; i <= cEnd; i++) {
      let colPoly = tri;
      if (i >= 0) colPoly = clipHalfPlane(colPoly, (p) => p.x - (x0 + i * step));
      if (colPoly.length < 3) continue;
      if (i <= nx - 2) colPoly = clipHalfPlane(colPoly, (p) => x0 + (i + 1) * step - p.x);
      if (colPoly.length < 3) continue;

      let cy0 = Infinity,
        cy1 = -Infinity;
      for (const p of colPoly) {
        if (p.y < cy0) cy0 = p.y;
        if (p.y > cy1) cy1 = p.y;
      }
      const rStart = cy0 < y0 ? -1 : Math.min(ny - 1, Math.floor((cy0 - y0) / step));
      const rEnd = cy1 > yMaxGrid ? ny - 1 : Math.max(-1, Math.ceil((cy1 - y0) / step) - 1);

      for (let j = rStart; j <= rEnd; j++) {
        let cellPoly = colPoly;
        if (j >= 0) cellPoly = clipHalfPlane(cellPoly, (p) => p.y - (y0 + j * step));
        if (cellPoly.length < 3) continue;
        if (j <= ny - 2) cellPoly = clipHalfPlane(cellPoly, (p) => y0 + (j + 1) * step - p.y);
        if (cellPoly.length < 3) continue;

        if (i >= 0 && i <= nx - 2 && j >= 0 && j <= ny - 2) {
          const xLo = x0 + i * step;
          const yLo = y0 + j * step;
          emitConvex(clipHalfPlane(cellPoly, (p) => p.x - xLo - (p.y - yLo)));
          emitConvex(clipHalfPlane(cellPoly, (p) => p.y - yLo - (p.x - xLo)));
        } else {
          emitConvex(cellPoly);
        }
      }
    }
  }
  return idx.length ? { pts, idx } : base;
}

/**
 * Split a 2D line segment at every crossing of a terrain grid line (u = i, v = j) and cell
 * diagonal (u - v = k), so polylines and slab side walls conform exactly to the terrain triangles.
 */
export function splitSegmentOnGrid(a: Vec2, b: Vec2, grid: TriGrid): Vec2[] {
  const { x0, y0, nx, ny, step } = grid;
  if (nx < 2 || ny < 2 || step <= 0) return [a, b];
  const u0 = (a.x - x0) / step;
  const u1 = (b.x - x0) / step;
  const v0 = (a.y - y0) / step;
  const v1 = (b.y - y0) / step;
  const ts = [0, 1];

  const du = u1 - u0;
  if (Math.abs(du) > 1e-9) {
    const lo = Math.max(0, Math.floor(Math.min(u0, u1)) + 1);
    const hi = Math.min(nx - 1, Math.ceil(Math.max(u0, u1)) - 1);
    for (let i = lo; i <= hi; i++) {
      const t = (i - u0) / du;
      if (t > 1e-7 && t < 1 - 1e-7) ts.push(t);
    }
  }
  const dv = v1 - v0;
  if (Math.abs(dv) > 1e-9) {
    const lo = Math.max(0, Math.floor(Math.min(v0, v1)) + 1);
    const hi = Math.min(ny - 1, Math.ceil(Math.max(v0, v1)) - 1);
    for (let j = lo; j <= hi; j++) {
      const t = (j - v0) / dv;
      if (t > 1e-7 && t < 1 - 1e-7) ts.push(t);
    }
  }
  const d0 = u0 - v0;
  const d1 = u1 - v1;
  const dd = d1 - d0;
  if (Math.abs(dd) > 1e-9) {
    const lo = Math.floor(Math.min(d0, d1)) + 1;
    const hi = Math.ceil(Math.max(d0, d1)) - 1;
    for (let k = lo; k <= hi; k++) {
      const t = (k - d0) / dd;
      if (t > 1e-7 && t < 1 - 1e-7) {
        const u = u0 + du * t;
        const v = v0 + dv * t;
        if (u >= -1e-6 && u <= nx - 1 + 1e-6 && v >= -1e-6 && v <= ny - 1 + 1e-6) ts.push(t);
      }
    }
  }

  ts.sort((p, q) => p - q);
  const out: Vec2[] = [];
  let lastT = -1;
  for (const t of ts) {
    if (t - lastT <= 1e-6) continue;
    lastT = t;
    out.push({ x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t });
  }
  if (lastT < 1 - 1e-6) out.push(b);
  else out[out.length - 1] = b;
  return out;
}
