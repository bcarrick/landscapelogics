// Terrain heightfield.
//
// Final height = datum + single-slope profile + GIS grid + constraint interpolation (elevation
// points + terrain lines, compact RBF) + 3D sculpt deltas, then object grading modifiers
// (level patios / houses cut & fill, retaining-wall backfill, sunken planters).
import type { AnyObject, Project, Site, TerrainData, Vec2, PathPoint } from '../model/types';
import { boundsOf, closestOnSegment, pathCentroid, pointInPolygon, tessellate, cross, sub } from '../geom/path';

export function encodeF32(arr: Float32Array): string {
  const bytes = new Uint8Array(arr.buffer, arr.byteOffset, arr.byteLength);
  let s = '';
  const CH = 0x8000;
  for (let i = 0; i < bytes.length; i += CH) s += String.fromCharCode.apply(null, Array.from(bytes.subarray(i, i + CH)));
  return btoa(s);
}
export function decodeF32(b64: string): Float32Array {
  const s = atob(b64);
  const bytes = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) bytes[i] = s.charCodeAt(i);
  return new Float32Array(bytes.buffer);
}

export interface Grid {
  x0: number;
  y0: number;
  nx: number;
  ny: number;
  step: number;
}

/** Bilinear sample of a grid stored over the site rectangle (sculpt / GIS layers). */
export function sampleSiteGrid(site: Site, g: { nx: number; ny: number }, data: Float32Array, x: number, y: number): number {
  const u = ((x - site.x) / site.width) * (g.nx - 1);
  const v = ((y - site.y) / site.depth) * (g.ny - 1);
  const i = Math.max(0, Math.min(g.nx - 1.0001, u));
  const j = Math.max(0, Math.min(g.ny - 1.0001, v));
  const i0 = Math.floor(i),
    j0 = Math.floor(j);
  const fx = i - i0,
    fy = j - j0;
  const k = j0 * g.nx + i0;
  const a = data[k],
    b = data[k + 1],
    c = data[k + g.nx],
    d = data[k + g.nx + 1];
  return a + (b - a) * fx + (c - a) * fy + (a - b - c + d) * fx * fy;
}

function wendland(r: number): number {
  if (r >= 1) return 0;
  const t = 1 - r;
  return t * t * t * t * (4 * r + 1);
}

function smoothstep(t: number) {
  t = Math.max(0, Math.min(1, t));
  return t * t * (3 - 2 * t);
}

/** Solve A x = b (dense, partial pivoting). A is n*n row-major, modified in place. */
function solveDense(A: Float64Array, b: Float64Array, n: number): Float64Array {
  for (let c = 0; c < n; c++) {
    let piv = c,
      best = Math.abs(A[c * n + c]);
    for (let r = c + 1; r < n; r++) {
      const v = Math.abs(A[r * n + c]);
      if (v > best) {
        best = v;
        piv = r;
      }
    }
    if (best < 1e-12) continue;
    if (piv !== c) {
      for (let k = 0; k < n; k++) {
        const t = A[c * n + k];
        A[c * n + k] = A[piv * n + k];
        A[piv * n + k] = t;
      }
      const t = b[c];
      b[c] = b[piv];
      b[piv] = t;
    }
    const d = A[c * n + c];
    for (let r = c + 1; r < n; r++) {
      const f = A[r * n + c] / d;
      if (f === 0) continue;
      for (let k = c; k < n; k++) A[r * n + k] -= f * A[c * n + k];
      b[r] -= f * b[c];
    }
  }
  const x = new Float64Array(n);
  for (let r = n - 1; r >= 0; r--) {
    let s = b[r];
    for (let k = r + 1; k < n; k++) s -= A[r * n + k] * x[k];
    const d = A[r * n + r];
    x[r] = Math.abs(d) > 1e-12 ? s / d : 0;
  }
  return x;
}

export interface TerrainModifier {
  outer: Vec2[];
  holes: Vec2[][];
  /** target terrain height inside the footprint */
  level: number;
  mode: 'cut' | 'cutfill' | 'carve';
  grade: number;
}

export class TerrainField {
  grid: Grid;
  /** existing grade (before object grading, includes sculpt) */
  base: Float32Array;
  /** final heights */
  h: Float32Array;
  site: Site;
  /** constraint points used for interpolation (for display) */
  constraintCount = 0;
  version = 0;

  constructor(site: Site, step: number) {
    this.site = site;
    const margin = Math.max(12, Math.max(site.width, site.depth) * 0.35);
    const x0 = site.x - margin,
      y0 = site.y - margin;
    const w = site.width + margin * 2,
      d = site.depth + margin * 2;
    let s = Math.max(0.15, step);
    while ((w / s + 1) * (d / s + 1) > 200000) s *= 1.25;
    const nx = Math.ceil(w / s) + 1,
      ny = Math.ceil(d / s) + 1;
    this.grid = { x0, y0, nx, ny, step: s };
    this.base = new Float32Array(nx * ny);
    this.h = new Float32Array(nx * ny);
  }

  idx(i: number, j: number) {
    return j * this.grid.nx + i;
  }
  xAt(i: number) {
    return this.grid.x0 + i * this.grid.step;
  }
  yAt(j: number) {
    return this.grid.y0 + j * this.grid.step;
  }

  private sample(arr: Float32Array, x: number, y: number): number {
    const g = this.grid;
    const u = Math.max(0, Math.min(g.nx - 1, (x - g.x0) / g.step));
    const v = Math.max(0, Math.min(g.ny - 1, (y - g.y0) / g.step));
    const i0 = Math.min(g.nx - 2, Math.floor(u));
    const j0 = Math.min(g.ny - 2, Math.floor(v));
    const fx = u - i0,
      fy = v - j0;
    const k = j0 * g.nx + i0;
    const a = arr[k],
      b = arr[k + 1],
      c = arr[k + g.nx],
      d = arr[k + g.nx + 1];
    // Piecewise-linear barycentric interpolation matching TerrainMesh's diagonal split (a,b,d) / (a,d,c).
    return fx >= fy ? a + (b - a) * fx + (d - b) * fy : a + (d - c) * fx + (c - a) * fy;
  }

  /** True when every terrain vertex covering the given plan bounds has the same height. */
  isFlatInBounds(minX: number, minY: number, maxX: number, maxY: number): boolean {
    const g = this.grid;
    const i0 = Math.max(0, Math.floor((minX - g.x0) / g.step));
    const i1 = Math.min(g.nx - 1, Math.ceil((maxX - g.x0) / g.step));
    const j0 = Math.max(0, Math.floor((minY - g.y0) / g.step));
    const j1 = Math.min(g.ny - 1, Math.ceil((maxY - g.y0) / g.step));
    if (i0 > i1 || j0 > j1) return true;
    const ref = this.h[this.idx(i0, j0)];
    for (let j = j0; j <= j1; j++) {
      const row = j * g.nx;
      for (let i = i0; i <= i1; i++) {
        if (Math.abs(this.h[row + i] - ref) > 1e-5) return false;
      }
    }
    return true;
  }

  /** Final terrain height at a plan point. */
  heightAt(x: number, y: number): number {
    return this.sample(this.h, x, y);
  }
  /** Grade before object cut/fill. */
  baseAt(x: number, y: number): number {
    return this.sample(this.base, x, y);
  }
  slopeAt(x: number, y: number): number {
    const e = this.grid.step;
    const dx = (this.heightAt(x + e, y) - this.heightAt(x - e, y)) / (2 * e);
    const dy = (this.heightAt(x, y + e) - this.heightAt(x, y - e)) / (2 * e);
    return Math.hypot(dx, dy);
  }
  minMax(): [number, number] {
    let mn = Infinity,
      mx = -Infinity;
    const g = this.grid;
    // only inside the site
    for (let j = 0; j < g.ny; j++) {
      const y = this.yAt(j);
      if (y < this.site.y || y > this.site.y + this.site.depth) continue;
      for (let i = 0; i < g.nx; i++) {
        const x = this.xAt(i);
        if (x < this.site.x || x > this.site.x + this.site.width) continue;
        const v = this.h[this.idx(i, j)];
        if (v < mn) mn = v;
        if (v > mx) mx = v;
      }
    }
    return [mn, mx];
  }

  /** Volumes of cut and fill (m^3) between existing grade and final grade inside the site. */
  cutFill(): { cut: number; fill: number } {
    const g = this.grid;
    let cut = 0,
      fill = 0;
    const a = g.step * g.step;
    for (let j = 0; j < g.ny; j++)
      for (let i = 0; i < g.nx; i++) {
        const k = this.idx(i, j);
        const d = this.h[k] - this.base[k];
        if (d > 0) fill += d * a;
        else cut -= d * a;
      }
    return { cut, fill };
  }
}

export function slopeProfileAt(t: TerrainData, site: Site, x: number, y: number): number {
  if (!t.slope.enabled || t.slope.points.length === 0) return 0;
  const ang = (t.slope.angle * Math.PI) / 180;
  const cx = site.x + site.width / 2,
    cy = site.y + site.depth / 2;
  const d = (x - cx) * Math.cos(ang) + (y - cy) * Math.sin(ang);
  const pts = t.slope.points;
  if (pts.length === 1) return pts[0].h;
  if (d <= pts[0].d) return pts[0].h;
  if (d >= pts[pts.length - 1].d) return pts[pts.length - 1].h;
  for (let i = 0; i < pts.length - 1; i++) {
    const a = pts[i],
      b = pts[i + 1];
    if (d >= a.d && d <= b.d) {
      const f = (d - a.d) / (b.d - a.d || 1);
      // smooth (cosine) transition between profile points, blended by detail
      const s = t.detail > 0 ? f * (1 - t.detail) + smoothstep(f) * t.detail : f;
      return a.h + (b.h - a.h) * s;
    }
  }
  return 0;
}

interface Constraint {
  x: number;
  y: number;
  h: number;
  r: number;
}

function gatherConstraints(objects: AnyObject[]): Constraint[] {
  const out: Constraint[] = [];
  for (const o of objects) {
    if (o.hidden) continue;
    if (o.type === 'terrainPoint') out.push({ x: o.x, y: o.y, h: o.elevation, r: Math.max(0.5, o.radius) });
    else if (o.type === 'terrainLine') {
      const pts = tessellate(o.points, o.closed);
      const r = Math.max(0.5, o.radius);
      const step = Math.max(0.6, Math.min(2.0, r / 4));
      const n = pts.length;
      const segs = o.closed ? n : n - 1;
      for (let i = 0; i < segs; i++) {
        const a = pts[i],
          b = pts[(i + 1) % n];
        const l = Math.hypot(b.x - a.x, b.y - a.y);
        const k = Math.max(1, Math.ceil(l / step));
        for (let s = 0; s < k; s++) out.push({ x: a.x + ((b.x - a.x) * s) / k, y: a.y + ((b.y - a.y) * s) / k, h: o.elevation, r });
      }
      if (!o.closed && n) out.push({ x: pts[n - 1].x, y: pts[n - 1].y, h: o.elevation, r });
    }
  }
  // thin out very dense sets
  if (out.length > 700) {
    const keep: Constraint[] = [];
    const stride = out.length / 700;
    for (let i = 0; i < out.length; i += stride) keep.push(out[Math.floor(i)]);
    return keep;
  }
  return out;
}

export interface Backfill {
  pts: Vec2[];
  top: number;
  side: 'left' | 'right';
  distance: number;
}
export interface TerrainInputs {
  modifiers: TerrainModifier[];
  backfills: Backfill[];
}

/**
 * Compute the full terrain field for a project. `build` receives the field after the existing grade
 * is known (so objects can reference it) and returns the grading modifiers to apply.
 */
export function computeTerrain(project: Project, build?: (field: TerrainField) => TerrainInputs): TerrainField {
  const t = project.terrain;
  const site = project.site;
  const field = new TerrainField(site, t.resolution || 0.5);
  const g = field.grid;
  const sculpt = t.sculpt ? decodeF32(t.sculpt.data) : null;
  const gis = t.gis ? decodeF32(t.gis.data) : null;

  // clamp sampling to the site rectangle so the margin extends the edge heights outward
  const clampX = (x: number) => Math.max(site.x, Math.min(site.x + site.width, x));
  const clampY = (y: number) => Math.max(site.y, Math.min(site.y + site.depth, y));

  const pre = new Float32Array(g.nx * g.ny);
  for (let j = 0; j < g.ny; j++) {
    const y = field.yAt(j);
    const cy = clampY(y);
    for (let i = 0; i < g.nx; i++) {
      const x = field.xAt(i);
      const cx = clampX(x);
      let h = t.base + slopeProfileAt(t, site, cx, cy);
      if (gis && t.gis) h += sampleSiteGrid(site, t.gis, gis, cx, cy);
      pre[field.idx(i, j)] = h;
    }
  }

  // constraint interpolation on residuals
  const cons = gatherConstraints(project.objects);
  field.constraintCount = cons.length;
  const resid = new Float32Array(g.nx * g.ny);
  if (cons.length) {
    const n = cons.length;
    const A = new Float64Array(n * n);
    const bvec = new Float64Array(n);
    const baseAt = (x: number, y: number) => {
      const u = Math.max(0, Math.min(g.nx - 1.0001, (x - g.x0) / g.step));
      const v = Math.max(0, Math.min(g.ny - 1.0001, (y - g.y0) / g.step));
      const i0 = Math.floor(u),
        j0 = Math.floor(v);
      const fx = u - i0,
        fy = v - j0;
      const k = j0 * g.nx + i0;
      return pre[k] * (1 - fx) * (1 - fy) + pre[k + 1] * fx * (1 - fy) + pre[k + g.nx] * (1 - fx) * fy + pre[k + g.nx + 1] * fx * fy;
    };
    for (let r = 0; r < n; r++) {
      const cr = cons[r];
      bvec[r] = cr.h - baseAt(cr.x, cr.y);
      for (let c = 0; c < n; c++) {
        const cc = cons[c];
        A[r * n + c] = wendland(Math.hypot(cr.x - cc.x, cr.y - cc.y) / cc.r);
      }
      A[r * n + r] += 1e-4;
    }
    const w = solveDense(A, bvec, n);
    for (let c = 0; c < n; c++) {
      const cc = cons[c];
      const i0 = Math.max(0, Math.floor((cc.x - cc.r - g.x0) / g.step));
      const i1 = Math.min(g.nx - 1, Math.ceil((cc.x + cc.r - g.x0) / g.step));
      const j0 = Math.max(0, Math.floor((cc.y - cc.r - g.y0) / g.step));
      const j1 = Math.min(g.ny - 1, Math.ceil((cc.y + cc.r - g.y0) / g.step));
      const wc = w[c];
      for (let j = j0; j <= j1; j++) {
        const y = field.yAt(j);
        for (let i = i0; i <= i1; i++) {
          const x = field.xAt(i);
          const r = Math.hypot(x - cc.x, y - cc.y) / cc.r;
          if (r < 1) resid[field.idx(i, j)] += wc * wendland(r);
        }
      }
    }
  }

  for (let j = 0; j < g.ny; j++) {
    const y = field.yAt(j);
    const cy = clampY(y);
    for (let i = 0; i < g.nx; i++) {
      const x = field.xAt(i);
      const cx = clampX(x);
      const k = field.idx(i, j);
      let h = pre[k] + resid[k];
      if (sculpt && t.sculpt) h += sampleSiteGrid(site, t.sculpt, sculpt, cx, cy);
      field.base[k] = h;
      field.h[k] = h;
    }
  }

  if (build) applyModifiers(field, build(field));
  field.version++;
  return field;
}

function distToRings(p: Vec2, rings: Vec2[][]): number {
  let best = Infinity;
  for (const r of rings) {
    const n = r.length;
    for (let i = 0; i < n; i++) {
      const d = closestOnSegment(p, r[i], r[(i + 1) % n]).d;
      if (d < best) best = d;
    }
  }
  return best;
}

function applyModifiers(field: TerrainField, inputs: TerrainInputs) {
  const g = field.grid;
  // retaining wall backfill: raise terrain on one side up to the wall top
  for (const bf of inputs.backfills) {
    if (bf.pts.length < 2) continue;
    const b = boundsOf(bf.pts);
    const pad = bf.distance + 0.5;
    const i0 = Math.max(0, Math.floor((b.minX - pad - g.x0) / g.step));
    const i1 = Math.min(g.nx - 1, Math.ceil((b.maxX + pad - g.x0) / g.step));
    const j0 = Math.max(0, Math.floor((b.minY - pad - g.y0) / g.step));
    const j1 = Math.min(g.ny - 1, Math.ceil((b.maxY + pad - g.y0) / g.step));
    for (let j = j0; j <= j1; j++)
      for (let i = i0; i <= i1; i++) {
        const p = { x: field.xAt(i), y: field.yAt(j) };
        let best = Infinity,
          bestSide = 0;
        for (let s = 0; s < bf.pts.length - 1; s++) {
          const a = bf.pts[s],
            c = bf.pts[s + 1];
          const r = closestOnSegment(p, a, c);
          if (r.d < best) {
            best = r.d;
            bestSide = cross(sub(c, a), sub(p, a));
          }
        }
        const onSide = bf.side === 'left' ? bestSide > 0 : bestSide < 0;
        if (!onSide || best > bf.distance) continue;
        const k = field.idx(i, j);
        const w = 1 - smoothstep(best / bf.distance);
        const target = field.h[k] + (bf.top - field.h[k]) * w;
        if (target > field.h[k]) field.h[k] = target;
      }
  }

  for (const m of inputs.modifiers) {
    if (m.outer.length < 3) continue;
    const b = boundsOf(m.outer);
    const pad = m.mode === 'carve' ? 0.2 : m.grade + 0.2;
    const i0 = Math.max(0, Math.floor((b.minX - pad - g.x0) / g.step));
    const i1 = Math.min(g.nx - 1, Math.ceil((b.maxX + pad - g.x0) / g.step));
    const j0 = Math.max(0, Math.floor((b.minY - pad - g.y0) / g.step));
    const j1 = Math.min(g.ny - 1, Math.ceil((b.maxY + pad - g.y0) / g.step));
    const rings = [m.outer, ...m.holes];
    for (let j = j0; j <= j1; j++)
      for (let i = i0; i <= i1; i++) {
        const p = { x: field.xAt(i), y: field.yAt(j) };
        const k = field.idx(i, j);
        const inside = pointInPolygon(p, m.outer) && !m.holes.some((h) => pointInPolygon(p, h));
        const cur = field.h[k];
        if (inside) {
          if (m.mode === 'cutfill') field.h[k] = m.level;
          else if (m.mode === 'cut' || m.mode === 'carve') field.h[k] = Math.min(cur, m.level);
          continue;
        }
        if (m.mode === 'carve' || m.grade <= 0) continue;
        const d = distToRings(p, rings);
        if (d > m.grade) continue;
        const w = 1 - smoothstep(d / m.grade);
        const target = cur + (m.level - cur) * w;
        if (m.mode === 'cutfill') field.h[k] = target;
        else field.h[k] = Math.min(cur, target);
      }
  }
}

/** Marching squares contour extraction on the final terrain. Returns line segments per level. */
export function contours(field: TerrainField, interval: number, clipToSite = true): { level: number; segs: [Vec2, Vec2][] }[] {
  const g = field.grid;
  const [mn, mx] = field.minMax();
  if (!(mx - mn > interval * 0.25)) return [];
  const out: { level: number; segs: [Vec2, Vec2][] }[] = [];
  const start = Math.ceil(mn / interval) * interval;
  const s = field.site;
  const maxLevels = 200;
  let count = 0;
  for (let L = start; L <= mx && count < maxLevels; L += interval, count++) {
    const segs: [Vec2, Vec2][] = [];
    for (let j = 0; j < g.ny - 1; j++) {
      const y0 = field.yAt(j),
        y1 = field.yAt(j + 1);
      if (clipToSite && (y1 < s.y || y0 > s.y + s.depth)) continue;
      for (let i = 0; i < g.nx - 1; i++) {
        const x0 = field.xAt(i),
          x1 = field.xAt(i + 1);
        if (clipToSite && (x1 < s.x || x0 > s.x + s.width)) continue;
        const a = field.h[field.idx(i, j)] - L;
        const b = field.h[field.idx(i + 1, j)] - L;
        const c = field.h[field.idx(i + 1, j + 1)] - L;
        const d = field.h[field.idx(i, j + 1)] - L;
        const code = (a > 0 ? 1 : 0) | (b > 0 ? 2 : 0) | (c > 0 ? 4 : 0) | (d > 0 ? 8 : 0);
        if (code === 0 || code === 15) continue;
        const e = (p: number, q: number) => p / (p - q);
        const pAB = { x: x0 + (x1 - x0) * e(a, b), y: y0 };
        const pBC = { x: x1, y: y0 + (y1 - y0) * e(b, c) };
        const pCD = { x: x0 + (x1 - x0) * e(d, c), y: y1 };
        const pDA = { x: x0, y: y0 + (y1 - y0) * e(a, d) };
        switch (code) {
          case 1:
          case 14:
            segs.push([pDA, pAB]);
            break;
          case 2:
          case 13:
            segs.push([pAB, pBC]);
            break;
          case 3:
          case 12:
            segs.push([pDA, pBC]);
            break;
          case 4:
          case 11:
            segs.push([pBC, pCD]);
            break;
          case 5:
            segs.push([pDA, pAB], [pBC, pCD]);
            break;
          case 10:
            segs.push([pAB, pBC], [pCD, pDA]);
            break;
          case 6:
          case 9:
            segs.push([pAB, pCD]);
            break;
          case 7:
          case 8:
            segs.push([pCD, pDA]);
            break;
        }
      }
    }
    out.push({ level: L, segs });
  }
  return out;
}

export function centroidOf(points: PathPoint[]): Vec2 {
  return pathCentroid(points, true);
}
