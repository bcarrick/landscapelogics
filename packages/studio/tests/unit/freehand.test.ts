import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import {
  exactArcBulge,
  fitFreehandPath,
  isClosedFreehandLoop,
  ribbonFromCenterline,
} from '../../src/geom/freehand';
import { dist, pathArea, tessellate } from '../../src/geom/path';
import type { Vec2 } from '../../src/model/types';

describe('Smooth Pen freehand fitting', () => {
  it('snaps a wobbly straight hand drag into a single crisp straight segment', () => {
    const raw: Vec2[] = [];
    for (let i = 0; i <= 40; i++) {
      const t = i / 40;
      raw.push({ x: t * 8, y: 0.03 * Math.sin(i * 1.7) });
    }
    const pts = fitFreehandPath(raw, { closed: false, tol: 0.14 });
    assert.equal(pts.length, 2, 'wobbly straight stroke collapses to 2 endpoints');
    assert.equal(pts[0].b, undefined, 'straight segment has no bulge');
    assert.ok(dist(pts[0], raw[0]) < 1e-6);
    assert.ok(dist(pts[1], raw[raw.length - 1]) < 1e-6);
  });

  it('fits a smooth hand-drawn C-curve into a single circular arc segment', () => {
    const raw: Vec2[] = [];
    const r = 5;
    for (let i = 0; i <= 50; i++) {
      const a = (i / 50) * (Math.PI * 0.6); // 108° arc
      const jitter = (i === 0 || i === 50) ? 0 : 0.025 * Math.sin(i * 3.1);
      raw.push({ x: (r + jitter) * Math.cos(a), y: (r + jitter) * Math.sin(a) });
    }
    const pts = fitFreehandPath(raw, { closed: false, tol: 0.14 });
    assert.equal(pts.length, 2, 'clean C-curve fits into one single arc');
    assert.ok(pts[0].b && Math.abs(pts[0].b) > 0.3, 'arc carries a meaningful bulge');
    // Sampled curve stays very close to the original radius
    for (const q of tessellate(pts, false)) {
      assert.ok(Math.abs(Math.hypot(q.x, q.y) - r) < 0.12, `point off arc: ${Math.hypot(q.x, q.y)}`);
    }
  });

  it('fits an S-curve sidewalk centerline into 2 smooth arcs with opposite curvature', () => {
    const raw: Vec2[] = [];
    for (let i = 0; i <= 60; i++) {
      const t = i / 60;
      const x = t * 12;
      const y = 1.6 * Math.sin(t * Math.PI * 2);
      raw.push({ x, y });
    }
    const pts = fitFreehandPath(raw, { closed: false, tol: 0.15 });
    assert.ok(pts.length >= 3 && pts.length <= 6, `expected compact S-curve (got ${pts.length} vertices)`);
    const bulges = pts.map((p) => p.b ?? 0).filter((b) => Math.abs(b) > 0.05);
    assert.ok(bulges.some((b) => b > 0) && bulges.some((b) => b < 0), 'S-curve has both positive and negative arcs');
  });

  it('fits a closed organic mulch bed loop into a compact CCW arc-fitted polygon', () => {
    const raw: Vec2[] = [];
    for (let i = 0; i <= 80; i++) {
      const a = (i / 80) * Math.PI * 2;
      const rx = 3.5 + 0.5 * Math.cos(2 * a);
      const ry = 2.2 + 0.3 * Math.sin(a);
      raw.push({ x: rx * Math.cos(a), y: ry * Math.sin(a) });
    }
    assert.equal(isClosedFreehandLoop(raw, 0.7), true);
    const pts = fitFreehandPath(raw, { closed: true, tol: 0.14 });
    assert.ok(pts.length >= 4 && pts.length <= 14, `expected compact closed bed (got ${pts.length} vertices)`);
    const area = pathArea(pts);
    // Ellipse-ish area ~ pi * 3.5 * 2.2 ≈ 24.2 m²
    assert.ok(area > 20 && area < 29, `unexpected area: ${area}`);
  });

  it('closes an open C-curve drawn for a mulch bed with a clean straight back edge', () => {
    const raw: Vec2[] = [];
    for (let i = 0; i <= 30; i++) {
      const t = i / 30;
      raw.push({ x: t * 6, y: 1.8 * Math.sin(t * Math.PI) });
    }
    const pts = fitFreehandPath(raw, { closed: true, tol: 0.14 });
    assert.ok(pts.length >= 3 && pts.length <= 6, `expected >= 3 vertices for closed bed, got ${pts.length}`);
    assert.ok(pathArea(pts) > 5, 'enclosed bed has meaningful area');
  });

  it('expands an open S-curve walkway centerline into a smooth uniform-width sidewalk polygon', () => {
    const raw: Vec2[] = [];
    for (let i = 0; i <= 50; i++) {
      const t = i / 50;
      raw.push({ x: t * 10, y: 1.5 * Math.sin(t * Math.PI) });
    }
    const centerline = fitFreehandPath(raw, { closed: false, tol: 0.14 });
    const width = 1.22; // ~4 ft sidewalk
    const walk = ribbonFromCenterline(centerline, width, 0.04);
    assert.ok(walk.length >= 4 && walk.length <= 12, `expected compact sidewalk polygon, got ${walk.length} vertices`);
    // Area should be approximately centerline length * width
    const approxLen = 10.9;
    const area = pathArea(walk);
    assert.ok(Math.abs(area - approxLen * width) < 1.5, `walkway area ${area} vs expected ~${approxLen * width}`);
  });

  it('computes exact circular arc bulge through three points', () => {
    const b = exactArcBulge({ x: 1, y: 0 }, { x: 0, y: 1 }, { x: -1, y: 0 });
    assert.ok(b !== null && Math.abs(b - 1) < 1e-6, `semicircle bulge should be 1, got ${b}`);
  });
});
