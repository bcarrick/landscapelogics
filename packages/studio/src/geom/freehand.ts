// Smooth Pen / Freehand stroke fitting: turns a raw mouse/touch drag in 2D plan view into a clean,
// prettified, arc-fitted PathPoint[] (with DXF circular-arc bulges `b`), plus uniform-width ribbon
// expansion for open walkway/stream strokes. Mirrored in Swift (ShapeDrawing.swift) for Mac parity.
import type { PathPoint, Vec2 } from '../model/types';
import {
  arcInfo,
  closestOnSegment,
  dist,
  ensureCCWPath,
  pathSignedArea,
  polyArea,
  segMid,
  tessellate,
} from './path';
import { thickenPolyline } from './clip';

const TWO_PI = Math.PI * 2;

/** Total Euclidean length of a polyline. */
export function strokeLength(pts: Vec2[], closed = false): number {
  if (pts.length < 2) return 0;
  let total = 0;
  const segs = closed ? pts.length : pts.length - 1;
  for (let i = 0; i < segs; i++) {
    total += dist(pts[i], pts[(i + 1) % pts.length]);
  }
  return total;
}

/** True when a dragged stroke loops back near its starting point (enough to be a closed perimeter). */
export function isClosedFreehandLoop(raw: Vec2[], seamTol: number): boolean {
  if (raw.length < 4) return false;
  const total = strokeLength(raw, false);
  if (total < seamTol * 2.2) return false;
  return dist(raw[0], raw[raw.length - 1]) <= seamTol;
}

/** Exact DXF bulge of the circular arc passing from a through m to b (null when collinear or degenerate). */
export function exactArcBulge(a: Vec2, m: Vec2, b: Vec2): number | null {
  const x = m.x - a.x;
  const y = m.y - a.y;
  const u = b.x - a.x;
  const v = b.y - a.y;
  const cross = x * v - y * u;
  const scale = Math.max(1, x * x + y * y, u * u + v * v);
  if (Math.abs(cross) <= 1e-10 * scale) return null;
  const d = 2 * cross;
  const cx = a.x + ((x * x + y * y) * v - (u * u + v * v) * y) / d;
  const cy = a.y + (x * (u * u + v * v) - u * (x * x + y * y)) / d;
  const start = Math.atan2(a.y - cy, a.x - cx);
  const end = Math.atan2(b.y - cy, b.x - cx);
  let angle = end - start;
  if (cross > 0 && angle < 0) angle += TWO_PI;
  if (cross < 0 && angle > 0) angle -= TWO_PI;
  if (Math.abs(angle) >= TWO_PI - 1e-5) return null;
  const bulge = Math.tan(angle / 4);
  return Number.isFinite(bulge) ? bulge : null;
}

/** Distance from point q to the circular arc segment p0 -> p1 with bulge b. */
function distToArc(q: Vec2, p0: Vec2, p1: Vec2, b: number): number {
  const arc = arcInfo(p0, p1, b);
  if (!arc) return closestOnSegment(q, p0, p1).d;
  const ang = Math.atan2(q.y - arc.center.y, q.x - arc.center.x);
  let delta = ang - arc.a0;
  let inside = false;
  const tol = 0.04;
  if (arc.sweep > 0) {
    const rel = ((delta % TWO_PI) + TWO_PI) % TWO_PI;
    inside = rel <= arc.sweep + tol || rel >= TWO_PI - tol;
  } else {
    const rel = (((-delta) % TWO_PI) + TWO_PI) % TWO_PI;
    inside = rel <= Math.abs(arc.sweep) + tol || rel >= TWO_PI - tol;
  }
  if (inside) return Math.abs(dist(q, arc.center) - arc.r);
  return Math.min(dist(q, p0), dist(q, p1));
}

function dedupeNear(pts: Vec2[], eps: number): Vec2[] {
  const out: Vec2[] = [];
  for (const p of pts) {
    const prev = out[out.length - 1];
    if (!prev || dist(prev, p) > eps) out.push({ x: p.x, y: p.y });
  }
  return out;
}

/** Uniformly resample a polyline along arc length so slow/fast pointer speeds weigh equally. */
function resampleStroke(pts: Vec2[], closed: boolean, step: number): Vec2[] {
  const n = pts.length;
  if (n < 2) return pts.slice();
  const total = strokeLength(pts, closed);
  if (total < 1e-6) return pts.slice();
  const count = Math.max(closed ? 8 : 2, Math.min(480, Math.round(total / Math.max(0.02, step))));
  const spacing = total / count;
  const segs = closed ? n : n - 1;
  const out: Vec2[] = [{ x: pts[0].x, y: pts[0].y }];
  let segIdx = 0;
  let segStartDist = 0;
  let curLen = dist(pts[0], pts[1 % n]);

  const targetCount = closed ? count : count;
  for (let k = 1; k < targetCount; k++) {
    const target = k * spacing;
    while (segIdx < segs - 1 && segStartDist + curLen < target) {
      segStartDist += curLen;
      segIdx++;
      curLen = dist(pts[segIdx], pts[(segIdx + 1) % n]);
    }
    const a = pts[segIdx];
    const b = pts[(segIdx + 1) % n];
    const t = curLen > 1e-9 ? Math.max(0, Math.min(1, (target - segStartDist) / curLen)) : 0;
    out.push({ x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t });
  }
  if (!closed) {
    out.push({ x: pts[n - 1].x, y: pts[n - 1].y });
  }
  return out;
}

/** Light Gaussian-weighted Laplacian smoothing to remove hand tremor while preserving overall curve shape. */
function smoothPolyline(pts: Vec2[], closed: boolean, passes = 3): Vec2[] {
  const n = pts.length;
  if (n < 3) return pts.slice();
  let cur = pts.map((p) => ({ x: p.x, y: p.y }));
  for (let pass = 0; pass < passes; pass++) {
    const next: Vec2[] = new Array(n);
    for (let i = 0; i < n; i++) {
      if (!closed && (i === 0 || i === n - 1)) {
        next[i] = cur[i];
        continue;
      }
      const prev = cur[(i - 1 + n) % n];
      const self = cur[i];
      const after = cur[(i + 1) % n];
      next[i] = {
        x: 0.25 * prev.x + 0.5 * self.x + 0.25 * after.x,
        y: 0.25 * prev.y + 0.5 * self.y + 0.25 * after.y,
      };
    }
    cur = next;
  }
  return cur;
}

/** Pick the index in (a..b) closest to half the arc length along pts[a..b]. */
function halfArcIndex(pts: Vec2[], a: number, b: number): number {
  let total = 0;
  for (let i = a; i < b; i++) total += dist(pts[i], pts[i + 1]);
  const half = total / 2;
  let acc = 0;
  for (let i = a; i < b; i++) {
    const seg = dist(pts[i], pts[i + 1]);
    if (acc + seg >= half) {
      const pick = acc + seg - half < half - acc ? i + 1 : i;
      return Math.max(a + 1, Math.min(b - 1, pick));
    }
    acc += seg;
  }
  return Math.floor((a + b) / 2);
}

/**
 * Recursively fit pts[a..b] into minimal straight + circular-arc PathPoint segments.
 * Returns points starting at pts[a] up to (excluding) pts[b].
 */
function fitOpenSpan(pts: Vec2[], a: number, b: number, tol: number): PathPoint[] {
  if (b - a <= 1) return [{ x: pts[a].x, y: pts[a].y }];

  const p0 = pts[a];
  const p1 = pts[b];
  let maxLineErr = 0;
  let maxLineIdx = Math.floor((a + b) / 2);
  for (let i = a + 1; i < b; i++) {
    const d = closestOnSegment(pts[i], p0, p1).d;
    if (d > maxLineErr) {
      maxLineErr = d;
      maxLineIdx = i;
    }
  }

  // Straight-enough spans snap cleanly straight.
  if (maxLineErr <= tol * 0.65) {
    return [{ x: p0.x, y: p0.y }];
  }

  // Try fitting a single smooth circular arc across pts[a..b].
  const midIdx = halfArcIndex(pts, a, b);
  const bulge = exactArcBulge(p0, pts[midIdx], p1);
  let splitIdx = maxLineIdx;

  if (bulge !== null && Math.abs(bulge) >= 0.015 && Math.abs(bulge) <= 0.78) {
    let maxArcErr = 0;
    let maxArcIdx = midIdx;
    for (let i = a + 1; i < b; i++) {
      const d = distToArc(pts[i], p0, p1, bulge);
      if (d > maxArcErr) {
        maxArcErr = d;
        maxArcIdx = i;
      }
    }
    if (maxArcErr <= tol) {
      return [{ x: p0.x, y: p0.y, b: Math.round(bulge * 10000) / 10000 }];
    }
    if (maxArcErr < maxLineErr) {
      splitIdx = maxArcIdx;
    }
  }

  if (splitIdx <= a || splitIdx >= b) splitIdx = midIdx;
  if (splitIdx <= a || splitIdx >= b) return [{ x: p0.x, y: p0.y }];

  return [...fitOpenSpan(pts, a, splitIdx, tol), ...fitOpenSpan(pts, splitIdx, b, tol)];
}

/** Exact half-bulge when splitting an arc segment at its midpoint. */
function halfBulge(b: number): number {
  return b / (1 + Math.sqrt(1 + b * b));
}

/**
 * Closed shapes in Studio require at least 3 vertices. If a smooth circle/oval or D-shape fit into
 * 2 vertices with arc bulges, split curved segments at their exact midpoints (preserving exact geometry).
 */
function ensureMinClosedVertices(pts: PathPoint[]): PathPoint[] {
  let out = pts.slice();
  let guard = 0;
  while (out.length === 2 && guard < 2) {
    guard++;
    const expanded: PathPoint[] = [];
    for (let i = 0; i < out.length; i++) {
      const a = out[i];
      const b = out[(i + 1) % out.length];
      if (a.b && Math.abs(a.b) > 1e-4) {
        const mid = segMid(a, b, a.b);
        const hb = Math.round(halfBulge(a.b) * 10000) / 10000;
        expanded.push({ x: a.x, y: a.y, b: hb }, { x: mid.x, y: mid.y, b: hb });
      } else {
        expanded.push({ x: a.x, y: a.y });
      }
    }
    if (expanded.length === out.length) break;
    out = expanded;
  }
  return out;
}

/** Find indices of sharp corners (exterior turn angle > angleRad) along a closed polyline. */
function sharpCornerIndices(pts: Vec2[], angleRad: number): number[] {
  const n = pts.length;
  if (n < 3) return [];
  const cosThresh = Math.cos(angleRad);
  const corners: number[] = [];
  for (let i = 0; i < n; i++) {
    const prev = pts[(i - 1 + n) % n];
    const cur = pts[i];
    const next = pts[(i + 1) % n];
    const ax = cur.x - prev.x;
    const ay = cur.y - prev.y;
    const bx = next.x - cur.x;
    const by = next.y - cur.y;
    const la = Math.hypot(ax, ay);
    const lb = Math.hypot(bx, by);
    if (la < 1e-6 || lb < 1e-6) continue;
    const cosAngle = (ax * bx + ay * by) / (la * lb);
    if (cosAngle < cosThresh) corners.push(i);
  }
  return corners;
}

/** Fit a closed ring of points into minimal arc segments while keeping sharp corners crisp. */
function fitClosedRing(pts: Vec2[], tol: number, cornerAngleRad: number): PathPoint[] {
  const n = pts.length;
  if (n < 3) return pts.map((p) => ({ x: p.x, y: p.y }));
  let knots = sharpCornerIndices(pts, cornerAngleRad);
  if (knots.length < 2) {
    // Split along diameter so no span wraps > 180° around a circle or blob.
    const i0 = knots[0] ?? 0;
    let i1 = (i0 + Math.floor(n / 2)) % n;
    let bestD = -1;
    for (let i = 0; i < n; i++) {
      const d = dist(pts[i0], pts[i]);
      if (d > bestD) {
        bestD = d;
        i1 = i;
      }
    }
    knots = i0 < i1 ? [i0, i1] : [i1, i0];
  }

  const out: PathPoint[] = [];
  for (let k = 0; k < knots.length; k++) {
    const start = knots[k];
    const end = knots[(k + 1) % knots.length];
    const span: Vec2[] = [];
    let idx = start;
    while (true) {
      span.push(pts[idx]);
      if (idx === end) break;
      idx = (idx + 1) % n;
      if (span.length > n + 1) break;
    }
    out.push(...fitOpenSpan(span, 0, span.length - 1, tol));
  }
  return ensureMinClosedVertices(out);
}

export interface FitFreehandOptions {
  /** Whether the resulting shape should be a closed polygon (e.g. bed, patio) or an open path (e.g. wall, fence, centerline). */
  closed: boolean;
  /** Fitting tolerance in meters (controls how aggressively hand jitter is prettified). Defaults to 0.14 m. */
  tol?: number;
  /** Distance threshold in meters for auto-detecting a closed loop seam when `closed` is true. */
  seamTol?: number;
}

/**
 * Fit a raw freehand brush drag into a smooth, prettified PathPoint[] with circular-arc bulges.
 * - For open paths (`closed: false`): pins endpoints A & B and fits smooth arcs between them.
 * - For closed shapes (`closed: true`):
 *   - If start & end are close (`<= seamTol`), smooths cyclically around the whole loop with no seam kink.
 *   - If the user dragged an open C-curve from A to B (e.g. a mulch bed edge along a house wall),
 *     smooths the curve A -> B and closes cleanly with a crisp straight back edge B -> A.
 */
export function fitFreehandPath(raw: Vec2[], opts: FitFreehandOptions): PathPoint[] {
  const clean = dedupeNear(raw, 0.015);
  if (clean.length < 2) return [];
  const totalLen = strokeLength(clean, false);
  if (totalLen < 0.12) return [];

  const fitTol = Math.max(0.06, opts.tol ?? 0.14);
  const seamTol = opts.seamTol ?? Math.max(0.65, fitTol * 4.5);
  const step = Math.max(0.06, Math.min(0.22, totalLen / 72));

  if (opts.closed && isClosedFreehandLoop(clean, seamTol)) {
    const loop = clean.slice();
    if (loop.length > 3 && dist(loop[0], loop[loop.length - 1]) < step * 0.75) loop.pop();
    const resampled = resampleStroke(loop, true, step);
    const smoothed = smoothPolyline(resampled, true, 5);
    const fitted = fitClosedRing(smoothed, fitTol, (58 * Math.PI) / 180);
    if (fitted.length < 3 || Math.abs(pathSignedArea(fitted)) < 0.05) return [];
    return ensureCCWPath(fitted);
  }

  const resampled = resampleStroke(clean, false, step);
  const smoothed = smoothPolyline(resampled, false, 5);
  const openPts = fitOpenSpan(smoothed, 0, smoothed.length - 1, fitTol);
  const end = smoothed[smoothed.length - 1];
  openPts.push({ x: end.x, y: end.y });

  if (!opts.closed) return openPts;

  // Open C-curve dragged for a closed area (e.g. curved mulch bed along a wall): close cleanly B -> A.
  const closedPts = ensureMinClosedVertices(openPts);
  if (closedPts.length < 3 || Math.abs(pathSignedArea(closedPts)) < 0.05) return [];
  return ensureCCWPath(closedPts);
}

/**
 * Expand a smooth open centerline (e.g. a sidewalk/walkway or stream brushed from A to B)
 * into a clean, uniform-width closed polygon with smooth circular-arc edges and crisp square end caps.
 */
export function ribbonFromCenterline(centerline: PathPoint[], width: number, fitTol = 0.04): PathPoint[] {
  if (centerline.length < 2 || width <= 0.05) return [];
  const tess = tessellate(centerline, false, Math.PI / 36);
  if (tess.length < 2) return [];
  const polys = thickenPolyline(tess, width / 2, false, 'round', 'butt');
  if (!polys.length) return [];
  const main = polys.reduce((best, p) => (Math.abs(polyArea(p.outer)) > Math.abs(polyArea(best.outer)) ? p : best));
  const ring = dedupeNear(main.outer, 0.01);
  if (ring.length > 2 && dist(ring[0], ring[ring.length - 1]) < 0.01) ring.pop();
  if (ring.length < 3) return [];
  const fitted = fitClosedRing(ring, Math.max(0.02, fitTol), (55 * Math.PI) / 180);
  if (fitted.length < 3 || Math.abs(pathSignedArea(fitted)) < 0.02) return [];
  return ensureCCWPath(fitted);
}

/** Default ribbon width in meters when brushing an open walkway or stream stroke. */
export function defaultRibbonWidth(kind: string | undefined): number {
  return kind === 'stream' ? 0.9144 : 1.2192; // 3 ft stream, 4 ft walkway
}

/** True for closed hardscape kinds that interpret an open A->B Pen drag as a centerline ribbon. */
export function isRibbonKind(type: string | undefined, kind: string | undefined): boolean {
  return type === 'hardscape' && (kind === 'walkway' || kind === 'stream');
}
