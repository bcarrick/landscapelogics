// Terrain-following surfaces (roads, driveways, mulch beds) must conform to the rendered terrain
// triangles so sloped or stepped ground never pokes through in 3D.
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { computeTerrain, encodeF32, type TerrainField } from '../../src/terrain/terrain';
import { triangulateOnGrid, splitSegmentOnGrid } from '../../src/geom/triangulate';
import { newProject, newHardscape, newHouse } from '../../src/model/defaults';
import { SiteModel } from '../../src/model/site';
import type { Vec2 } from '../../src/model/types';

/** Exact elevation of the rendered TerrainMesh surface at (x, y) (quad split along (a, d)). */
function terrainMeshHeightAt(field: TerrainField, x: number, y: number): number {
  const g = field.grid;
  const u = Math.max(0, Math.min(g.nx - 1, (x - g.x0) / g.step));
  const v = Math.max(0, Math.min(g.ny - 1, (y - g.y0) / g.step));
  const i0 = Math.min(g.nx - 2, Math.floor(u));
  const j0 = Math.min(g.ny - 2, Math.floor(v));
  const fx = u - i0;
  const fy = v - j0;
  const k = j0 * g.nx + i0;
  const a = field.h[k];
  const b = field.h[k + 1];
  const c = field.h[k + g.nx];
  const d = field.h[k + g.nx + 1];
  return fx >= fy ? a + (b - a) * fx + (d - b) * fy : a + (d - c) * fx + (c - a) * fy;
}

function makeSteppedTerrain() {
  const p = newProject();
  p.site = { x: -20, y: -20, width: 40, depth: 40, north: 0, lat: 43.15, lon: -77.6, address: '' };
  const nx = 41;
  const ny = 41;
  const gisData = new Float32Array(nx * ny);
  // Stair-stepped elevation matching legacy nearest-neighbor zoom-15 Terrarium grids (~3.5 m steps)
  const mpp = 3.49;
  for (let j = 0; j < ny; j++) {
    for (let i = 0; i < nx; i++) {
      const x = -20 + (40 * i) / (nx - 1);
      const y = -20 + (40 * j) / (ny - 1);
      const px = Math.floor((x + 100) / mpp) * mpp;
      const py = Math.floor((y + 100) / mpp) * mpp;
      gisData[j * nx + i] = px * 0.12 + py * 0.04;
    }
  }
  const minH = Math.min(...gisData);
  for (let k = 0; k < gisData.length; k++) gisData[k] -= minH;
  p.terrain.gis = { nx, ny, data: encodeF32(gisData) };
  return p;
}

describe('terrain-following surface conformance', () => {
  it('TerrainField.heightAt matches the rendered TerrainMesh triangles on twisted cells', () => {
    const p = makeSteppedTerrain();
    const field = computeTerrain(p);
    // Test across 400 non-grid-aligned points, including cell diagonals and twisted step corners
    for (let y = -18.3; y <= 18.3; y += 1.9) {
      for (let x = -18.7; x <= 18.7; x += 1.9) {
        const sampled = field.heightAt(x, y);
        const mesh = terrainMeshHeightAt(field, x, y);
        assert.ok(Math.abs(sampled - mesh) < 1e-6, `mismatch at (${x}, ${y}): sampled=${sampled}, mesh=${mesh}`);
      }
    }
  });

  it('triangulateOnGrid keeps a rotated road strictly above stepped terrain everywhere', () => {
    const p = makeSteppedTerrain();
    const ang = (35 * Math.PI) / 180;
    const ca = Math.cos(ang);
    const sa = Math.sin(ang);
    const pt = (u: number, v: number): Vec2 => ({ x: u * ca - v * sa, y: u * sa + v * ca });
    const outer = [pt(-18, -3.5), pt(18, -3.5), pt(18, 3.5), pt(-18, 3.5)];
    const road = newHardscape(outer, 'driveway');
    road.height = 0; // minimum 1.2 cm lift via hardscapeTopAt
    road.followTerrain = true;
    p.objects.push(road);

    const site = new SiteModel(p);
    const tri = triangulateOnGrid(outer, [], site.terrain.grid);
    assert.ok(tri.idx.length > 0);

    // Total triangulated area must match the original 36m x 7m rectangle
    let area = 0;
    for (let t = 0; t < tri.idx.length; t += 3) {
      const a = tri.pts[tri.idx[t]];
      const b = tri.pts[tri.idx[t + 1]];
      const c = tri.pts[tri.idx[t + 2]];
      area += ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)) / 2;
    }
    assert.ok(Math.abs(area - 36 * 7) < 1e-3, `expected area 252, got ${area}`);

    // Every point across the road must sit at the exact 12 mm clearance above TerrainMesh
    const heights = tri.pts.map((v) => site.hardscapeTopAt(road, v.x, v.y));
    for (let u = -17.6; u <= 17.6; u += 0.5) {
      for (let v = -3.2; v <= 3.2; v += 0.8) {
        const q = pt(u, v);
        let hz: number | null = null;
        for (let t = 0; t < tri.idx.length; t += 3) {
          const i0 = tri.idx[t];
          const i1 = tri.idx[t + 1];
          const i2 = tri.idx[t + 2];
          const p0 = tri.pts[i0];
          const p1 = tri.pts[i1];
          const p2 = tri.pts[i2];
          const den = (p1.y - p2.y) * (p0.x - p2.x) + (p2.x - p1.x) * (p0.y - p2.y);
          if (Math.abs(den) < 1e-12) continue;
          const w0 = ((p1.y - p2.y) * (q.x - p2.x) + (p2.x - p1.x) * (q.y - p2.y)) / den;
          const w1 = ((p2.y - p0.y) * (q.x - p2.x) + (p0.x - p2.x) * (q.y - p2.y)) / den;
          const w2 = 1 - w0 - w1;
          if (w0 >= -1e-6 && w1 >= -1e-6 && w2 >= -1e-6) {
            hz = w0 * heights[i0] + w1 * heights[i1] + w2 * heights[i2];
            break;
          }
        }
        assert.notEqual(hz, null, `point (${q.x.toFixed(2)}, ${q.y.toFixed(2)}) missing from triangulated road`);
        const tz = terrainMeshHeightAt(site.terrain, q.x, q.y);
        const clearance = hz! - tz;
        assert.ok(clearance >= 0.0119 && clearance <= 0.0121, `expected 12mm clearance, got ${(clearance * 1000).toFixed(3)}mm`);
      }
    }
  });

  it('triangulateOnGrid preserves polygons with holes and shapes extending past the terrain grid', () => {
    const p = newProject();
    const field = computeTerrain(p);
    // Square with a centered hole
    const outer: Vec2[] = [
      { x: -4, y: -4 },
      { x: 4, y: -4 },
      { x: 4, y: 4 },
      { x: -4, y: 4 },
    ];
    const hole: Vec2[] = [
      { x: -1, y: -1 },
      { x: -1, y: 1 },
      { x: 1, y: 1 },
      { x: 1, y: -1 },
    ];
    const tri = triangulateOnGrid(outer, [hole], field.grid);
    let area = 0;
    for (let t = 0; t < tri.idx.length; t += 3) {
      const a = tri.pts[tri.idx[t]];
      const b = tri.pts[tri.idx[t + 1]];
      const c = tri.pts[tri.idx[t + 2]];
      area += ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)) / 2;
    }
    assert.ok(Math.abs(area - (64 - 4)) < 1e-3, `expected area 60, got ${area}`);

    // Polygon extending beyond the terrain grid bounds
    const g = field.grid;
    const xMax = g.x0 + (g.nx - 1) * g.step;
    const outside: Vec2[] = [
      { x: xMax - 2, y: 0 },
      { x: xMax + 10, y: 0 },
      { x: xMax + 10, y: 4 },
      { x: xMax - 2, y: 4 },
    ];
    const triOut = triangulateOnGrid(outside, [], g);
    let areaOut = 0;
    for (let t = 0; t < triOut.idx.length; t += 3) {
      const a = triOut.pts[triOut.idx[t]];
      const b = triOut.pts[triOut.idx[t + 1]];
      const c = triOut.pts[triOut.idx[t + 2]];
      areaOut += ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)) / 2;
    }
    assert.ok(Math.abs(areaOut - 48) < 1e-3, `expected area 48, got ${areaOut}`);
  });

  it('splitSegmentOnGrid keeps linear segments strictly on the stepped terrain surface', () => {
    const p = makeSteppedTerrain();
    const field = computeTerrain(p);
    const a: Vec2 = { x: -14.2, y: -5.3 };
    const b: Vec2 = { x: 13.8, y: 6.9 };
    const pts = splitSegmentOnGrid(a, b, field.grid);
    assert.ok(pts.length > 20);
    // Midpoint of every split sub-segment must lie exactly on TerrainMesh (zero chord sag)
    for (let i = 0; i < pts.length - 1; i++) {
      const p0 = pts[i];
      const p1 = pts[i + 1];
      const mx = (p0.x + p1.x) / 2;
      const my = (p0.y + p1.y) / 2;
      const interp = (field.heightAt(p0.x, p0.y) + field.heightAt(p1.x, p1.y)) / 2;
      const actual = terrainMeshHeightAt(field, mx, my);
      assert.ok(Math.abs(interp - actual) < 1e-5, `segment sag at (${mx}, ${my}): ${Math.abs(interp - actual)}`);
    }
  });

  it('house grading meets sloped ground smoothly without carving a valley below the first floor', () => {
    const p = newProject();
    p.site = { x: -20, y: -20, width: 40, depth: 40, north: 0, lat: null, lon: null, address: '' };
    // Smooth 10% slope falling from left (x = -20, h = 4m) to right (x = +20, h = 0m)
    p.terrain.slope = { enabled: true, angle: 0, points: [{ d: -20, h: 4 }, { d: 20, h: 0 }] };
    p.terrain.detail = 0;

    // House centered at x = 0 (centroid base = 2.0m), spanning x in [-5, 5] (uphill wall at x = -5 has base = 2.5m)
    // First floor raised to 2.8m (floorHeight = 0.8m), as settleCaptureProject does on sloped lots.
    const house = newHouse([
      { x: -5, y: -4 },
      { x: 5, y: -4 },
      { x: 5, y: 4 },
      { x: -5, y: 4 },
    ]);
    house.floorHeight = 0.8; // floor = 2.8m; floor - 0.15 = 2.65m > uphill base 2.5m
    p.objects.push(house);

    const site = new SiteModel(p);
    // 0.5m outside the uphill wall (x = -5.5), terrain must stay at natural grade (~2.55m), NOT dive toward centroid (2.0m).
    const naturalUphill = site.terrain.baseAt(-5.5, 0);
    const finalUphill = site.terrain.heightAt(-5.5, 0);
    assert.ok(Math.abs(finalUphill - naturalUphill) < 1e-3, `expected natural uphill grade ${naturalUphill}, got ${finalUphill}`);

    // Downhill wall (x = 5.5) also stays at natural grade (~1.45m), not artificially raised to 2.0m.
    const naturalDownhill = site.terrain.baseAt(5.5, 0);
    const finalDownhill = site.terrain.heightAt(5.5, 0);
    assert.ok(Math.abs(finalDownhill - naturalDownhill) < 1e-3, `expected natural downhill grade ${naturalDownhill}, got ${finalDownhill}`);

    // If floorHeight is low enough that uphill ground exceeds floor - 0.15, cut only to floor - 0.15 (never down to centroid).
    house.floorHeight = 0.3; // floor = 2.3m -> maxGrade = 2.15m < uphill base 2.5m
    const siteLow = new SiteModel(p);
    const trimmed = siteLow.terrain.heightAt(-5.0, 0);
    assert.ok(Math.abs(trimmed - 2.15) < 0.02, `expected trim to ~2.15m, got ${trimmed}`);

    // A roofOnly porch roof must not carve the ground at all.
    house.roofOnly = true;
    const siteRoofOnly = new SiteModel(p);
    assert.ok(Math.abs(siteRoofOnly.terrain.heightAt(-5.0, 0) - siteRoofOnly.terrain.baseAt(-5.0, 0)) < 1e-5);
  });
});
