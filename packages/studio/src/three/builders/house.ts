// House builder: foundation, walls with door/window openings, and roofs (hip / gable via CGAL
// straight skeleton, shed, flat), fascia and soffits. Also roof-only patio covers.
import * as THREE from 'three';
import { SkeletonBuilder } from 'straight-skeleton';
import type { HouseObj, Opening, Vec2, PathPoint } from '../../model/types';
import type { SiteModel } from '../../model/site';
import { prepared } from '../../model/site';
import { Multi, Geo, sideBand, topFace, box, beam } from './geo';
import { offsetShape, boolean as clipBoolean } from '../../geom/clip';
import { polyArea, tessellate, arcInfo, reversePath } from '../../geom/path';
import { colorMat, materials, uvScale } from '../materials';
import { triangulateFlat } from '../../geom/triangulate';
import { type RoofFace, eaveRuns, gableEdgeSet, gableStrips, gableWall, offsetPolyline, rakeLine, rakeSoffit, runPoints } from './roofTrim';

let skeletonReady = false;
let skeletonPromise: Promise<void> | null = null;
export function initSkeleton(): Promise<void> {
  if (!skeletonPromise)
    skeletonPromise = SkeletonBuilder.init()
      .then(() => {
        skeletonReady = true;
      })
      .catch((e) => console.warn('straight skeleton init failed', e));
  return skeletonPromise;
}
export function isSkeletonReady() {
  return skeletonReady;
}

/** Shared reflective architectural glass material (strong Fresnel sky reflections by day, warm interior glow at dusk/night). */
export const windowGlass = new THREE.MeshPhysicalMaterial({
  color: '#1b2b38',
  roughness: 0.04,
  metalness: 0.14,
  ior: 1.5,
  reflectivity: 0.96,
  clearcoat: 1.0,
  clearcoatRoughness: 0.03,
  envMapIntensity: 2.35,
  emissive: new THREE.Color('#000000'),
});
windowGlass.userData.windowGlass = true;
const doorGlass = windowGlass;

interface EdgeInfo {
  a: PathPoint;
  b: PathPoint;
  len: number;
  dir: Vec2;
  /** outward normal */
  out: Vec2;
  straight: boolean;
}

function edgesOf(o: HouseObj): EdgeInfo[] {
  // points are CCW after ensuring orientation
  let pts = o.points;
  const ccw = polyArea(pts) > 0;
  const n = pts.length;
  const out: EdgeInfo[] = [];
  for (let i = 0; i < n; i++) {
    const a = pts[i],
      b = pts[(i + 1) % n];
    const len = Math.hypot(b.x - a.x, b.y - a.y);
    const dir = { x: (b.x - a.x) / (len || 1), y: (b.y - a.y) / (len || 1) };
    // for CCW polygons the outside is to the right of travel
    const outN = ccw ? { x: dir.y, y: -dir.x } : { x: -dir.y, y: dir.x };
    out.push({ a, b, len, dir, out: outN, straight: !arcInfo(a, b, a.b) });
  }
  void pts;
  return out;
}

function wallSegmentWithOpenings(g: Geo, e: EdgeInfo, z0: number, z1: number, thick: number, openings: Opening[], uvs: number) {
  // Build wall slab in local 2D (u along edge, v up) with rectangular holes, extruded inward.
  const shape = new THREE.Shape();
  const H = z1 - z0;
  shape.moveTo(0, 0);
  shape.lineTo(e.len, 0);
  shape.lineTo(e.len, H);
  shape.lineTo(0, H);
  shape.lineTo(0, 0);
  for (const op of openings) {
    const u0 = Math.max(0.05, op.offset - op.width / 2),
      u1 = Math.min(e.len - 0.05, op.offset + op.width / 2);
    const v0 = Math.max(0.0, op.sill),
      v1 = Math.min(H - 0.08, op.sill + op.height);
    if (u1 - u0 < 0.1 || v1 - v0 < 0.1) continue;
    const hole = new THREE.Path();
    hole.moveTo(u0, v0 === 0 ? 0.0001 : v0);
    hole.lineTo(u0, v1);
    hole.lineTo(u1, v1);
    hole.lineTo(u1, v0 === 0 ? 0.0001 : v0);
    hole.lineTo(u0, v0 === 0 ? 0.0001 : v0);
    shape.holes.push(hole);
  }
  const geo = new THREE.ExtrudeGeometry(shape, { depth: thick, bevelEnabled: false, curveSegments: 4 });
  const uv = geo.getAttribute('uv');
  for (let i = 0; i < uv.count; i++) uv.setXY(i, uv.getX(i) * uvs, (uv.getY(i) + z0) * uvs);
  // local: x = along edge, y = up, z = extrusion toward the outside (right-handed basis). The
  // footprint line is the outer wall face, so the slab starts `thick` inside and ends on the line.
  const m = new THREE.Matrix4();
  const X = new THREE.Vector3(e.dir.x, 0, -e.dir.y);
  const Y = new THREE.Vector3(0, 1, 0);
  const Z = new THREE.Vector3(e.out.x, 0, -e.out.y);
  m.makeBasis(X, Y, Z);
  m.setPosition(e.a.x - e.out.x * thick, z0, -(e.a.y - e.out.y * thick));
  g.addGeometry(geo, m);
  geo.dispose();
}

function addOpeningGeometry(multi: Multi, e: EdgeInfo, op: Opening, floor: number, thick: number, trimColor: string) {
  const frame = multi.geo(colorMat(op.color ?? trimColor, 0.5), 'frame-' + (op.color ?? trimColor));
  const center = { x: e.a.x + e.dir.x * op.offset, y: e.a.y + e.dir.y * op.offset };
  const rot = Math.atan2(e.dir.y, e.dir.x);
  const z0 = floor + op.sill,
    z1 = floor + op.sill + op.height;
  const w = op.width;
  const fw = 0.07; // frame width
  const recess = op.recess !== undefined ? Math.max(0.01, Math.min(thick * 0.9, op.recess)) : thick * 0.35;
  const cIn = { x: center.x - e.out.x * recess, y: center.y - e.out.y * recess };
  const along = (p: Vec2, d: number) => ({ x: p.x + e.dir.x * d, y: p.y + e.dir.y * d });
  if (op.kind === 'opening') return;
  // trim casing + header crown molding on the outside face
  const cOut = { x: center.x + e.out.x * 0.014, y: center.y + e.out.y * 0.014 };
  const casing = 0.095;
  const trim = multi.geo(colorMat(trimColor, 0.52), 'trim-' + trimColor);
  box(trim, along(cOut, -w / 2 - casing / 2).x, along(cOut, -w / 2 - casing / 2).y, z0 - (op.sill > 0 ? 0.055 : 0), z1 + casing, casing, 0.036, rot);
  box(trim, along(cOut, w / 2 + casing / 2).x, along(cOut, w / 2 + casing / 2).y, z0 - (op.sill > 0 ? 0.055 : 0), z1 + casing, casing, 0.036, rot);
  box(trim, cOut.x, cOut.y, z1, z1 + casing, w + casing * 2, 0.042, rot);
  // subtle architectural crown cap over header
  box(trim, cOut.x + e.out.x * 0.015, cOut.y + e.out.y * 0.015, z1 + casing, z1 + casing + 0.032, w + casing * 2 + 0.07, 0.065, rot);
  if (op.sill > 0) {
    box(trim, cOut.x + e.out.x * 0.025, cOut.y + e.out.y * 0.025, z0 - 0.055, z0, w + casing * 2 + 0.06, 0.095, rot);
    // under-sill apron molding
    box(trim, cOut.x + e.out.x * 0.008, cOut.y + e.out.y * 0.008, z0 - 0.11, z0 - 0.055, w + casing * 2 - 0.02, 0.028, rot);
  }
  const glass = multi.geo(op.kind === 'door' ? colorMat(op.color ?? '#7a2e22', 0.5) : doorGlass, op.kind === 'door' ? 'door-' + (op.color ?? '') : 'glass');
  if (op.kind === 'door') {
    box(glass, cIn.x, cIn.y, z0, z1, w - 0.04, 0.055, rot);
    // architectural metal/stone threshold sill
    const sillMat = multi.geo(colorMat('#767b80', 0.45, 0.35), 'threshold');
    box(sillMat, cOut.x + e.out.x * 0.02, cOut.y + e.out.y * 0.02, z0 - 0.01, z0 + 0.022, w + 0.04, 0.12, rot);
    // lower raised panels + upper glass lite
    const pg = multi.geo(colorMat(shade(op.color ?? '#7a2e22', 0.82), 0.58), 'doorpanel-' + (op.color ?? ''));
    for (const [fu, fv] of [
      [-0.22, 0.24],
      [0.22, 0.24],
    ]) {
      const p = along(cIn, fu * w);
      box(pg, p.x + e.out.x * 0.03, p.y + e.out.y * 0.03, z0 + op.height * fv - op.height * 0.16, z0 + op.height * fv + op.height * 0.16, w * 0.32, 0.014, rot);
    }
    const lite = multi.geo(doorGlass, 'glass');
    box(lite, cIn.x + e.out.x * 0.03, cIn.y + e.out.y * 0.03, z0 + op.height * 0.54, z0 + op.height * 0.88, w * 0.62, 0.012, rot);
    box(frame, cIn.x + e.out.x * 0.035, cIn.y + e.out.y * 0.035, z0 + op.height * 0.70, z0 + op.height * 0.72, w * 0.64, 0.018, rot);
    // brass handle & escutcheon plate
    const knob = multi.geo(colorMat('#cfa63a', 0.25, 0.9), 'knob');
    const kp = along(cIn, w * 0.37);
    box(knob, kp.x + e.out.x * 0.036, kp.y + e.out.y * 0.036, z0 + 0.88, z0 + 1.07, 0.045, 0.016, rot);
    box(knob, kp.x + e.out.x * 0.055, kp.y + e.out.y * 0.055, z0 + 0.94, z0 + 0.99, 0.05, 0.05, rot);
    return;
  }
  if (op.kind === 'garage') {
    const gd = multi.geo(colorMat(op.color ?? '#f2f0ea', 0.6), 'garage-' + (op.color ?? ''));
    box(gd, cIn.x, cIn.y, z0, z1, w - 0.02, 0.05, rot);
    const lines = 4;
    for (let i = 1; i < lines; i++) {
      const z = z0 + (op.height * i) / lines;
      box(frame, cIn.x + e.out.x * 0.028, cIn.y + e.out.y * 0.028, z - 0.012, z + 0.012, w - 0.06, 0.01, rot);
    }
    // windows row
    const win = multi.geo(doorGlass, 'glass');
    for (let i = 0; i < 4; i++) {
      const p = along(cIn, -w / 2 + (w / 4) * (i + 0.5));
      box(win, p.x + e.out.x * 0.03, p.y + e.out.y * 0.03, z1 - op.height / 4 + 0.1, z1 - 0.12, w / 4 - 0.25, 0.01, rot);
    }
    return;
  }
  // glass pane
  box(glass, cIn.x, cIn.y, z0 + fw * 0.5, z1 - fw * 0.5, w - fw, 0.02, rot);
  // frame
  box(frame, along(cIn, -w / 2 + fw / 2).x, along(cIn, -w / 2 + fw / 2).y, z0, z1, fw, 0.08, rot);
  box(frame, along(cIn, w / 2 - fw / 2).x, along(cIn, w / 2 - fw / 2).y, z0, z1, fw, 0.08, rot);
  box(frame, cIn.x, cIn.y, z0, z0 + fw, w, 0.08, rot);
  box(frame, cIn.x, cIn.y, z1 - fw, z1, w, 0.08, rot);
  // mullions / sashes
  const [gx, gy] = op.grid ?? (op.kind === 'window' ? [1, 2] : op.kind === 'slider' ? [2, 1] : op.kind === 'french' ? [2, 1] : [1, 1]);
  const mw = op.kind === 'slider' || op.kind === 'french' ? 0.06 : 0.025;
  for (let i = 1; i < gx; i++) {
    const p = along(cIn, -w / 2 + (w * i) / gx);
    box(frame, p.x, p.y, z0, z1, mw, 0.06, rot);
  }
  for (let j = 1; j < gy; j++) {
    const z = z0 + (op.height * j) / gy;
    box(frame, cIn.x, cIn.y, z - mw / 2, z + mw / 2, w, 0.06, rot);
  }
  if (op.shutters && op.sill > 0) {
    const sh = multi.geo(colorMat('#2b382f', 0.68), 'shutter');
    const shInner = multi.geo(colorMat('#202b24', 0.78), 'shutter-louver');
    for (const s of [-1, 1]) {
      const p = along(cOut, s * (w / 2 + casing + 0.23));
      const sx = p.x + e.out.x * 0.02;
      const sy = p.y + e.out.y * 0.02;
      // outer shutter frame
      box(sh, sx, sy, z0, z1, 0.42, 0.032, rot);
      // recessed dark louver panel + horizontal rails
      box(shInner, sx + e.out.x * 0.012, sy + e.out.y * 0.012, z0 + 0.08, z1 - 0.08, 0.32, 0.016, rot);
      box(sh, sx + e.out.x * 0.018, sy + e.out.y * 0.018, (z0 + z1) / 2 - 0.03, (z0 + z1) / 2 + 0.03, 0.42, 0.02, rot);
    }
  }
}

function shade(hex: string, f: number): string {
  const c = new THREE.Color(hex);
  c.multiplyScalar(f);
  return '#' + c.getHexString();
}

/** Straight-skeleton roof faces for a CCW ring (plan coords). z = time * pitch + eave. */
function skeletonRoof(ring: Vec2[], pitch: number, eave: number, gableSet: Set<number>, autoGable: boolean): RoofFace[] | null {
  if (!skeletonReady) return null;
  const coords = ring.map((p) => [p.x, p.y]);
  coords.push([ring[0].x, ring[0].y]);
  let sk;
  try {
    sk = SkeletonBuilder.buildFromPolygon([coords]);
  } catch (e) {
    return null;
  }
  if (!sk) return null;
  const verts = sk.vertices.map((v) => ({ x: v[0], y: v[1], t: v[2] }));
  const n = ring.length;
  const faces: RoofFace[] = [];
  const findEdge = (poly: number[]): number => {
    // the face contains two consecutive ring vertices with t == 0
    for (let i = 0; i < poly.length; i++) {
      const a = verts[poly[i]],
        b = verts[poly[(i + 1) % poly.length]];
      if (a.t > 1e-6 || b.t > 1e-6) continue;
      for (let k = 0; k < n; k++) {
        const p = ring[k],
          q = ring[(k + 1) % n];
        if (Math.hypot(a.x - p.x, a.y - p.y) < 1e-4 && Math.hypot(b.x - q.x, b.y - q.y) < 1e-4) return k;
        if (Math.hypot(a.x - q.x, a.y - q.y) < 1e-4 && Math.hypot(b.x - p.x, b.y - p.y) < 1e-4) return k;
      }
    }
    return -1;
  };
  // vertex move map for gables
  const moved = new Map<number, { x: number; y: number }>();
  const polys = sk.polygons.map((p) => ({ poly: p, edge: findEdge(p) }));
  for (const f of polys) {
    if (f.edge < 0) continue;
    const apexes = f.poly.filter((i) => verts[i].t > 1e-6);
    const isTri = f.poly.length === 3 && apexes.length === 1;
    const wantGable = gableSet.has(f.edge) || (autoGable && isTri);
    if (!wantGable || apexes.length !== 1) continue;
    const ai = apexes[0];
    const p = ring[f.edge],
      q = ring[(f.edge + 1) % n];
    const L = Math.hypot(q.x - p.x, q.y - p.y) || 1;
    const ux = (q.x - p.x) / L,
      uy = (q.y - p.y) / L;
    const v = verts[ai];
    const t = (v.x - p.x) * ux + (v.y - p.y) * uy;
    moved.set(ai, { x: p.x + ux * t, y: p.y + uy * t });
  }
  for (const f of polys) {
    const pts = f.poly.map((i) => {
      const v = verts[i];
      const mv = moved.get(i);
      return { x: mv ? mv.x : v.x, y: mv ? mv.y : v.y, z: eave + v.t * pitch };
    });
    // a face is vertical when all its points are colinear in plan
    let area = 0;
    for (let i = 0; i < pts.length; i++) {
      const a = pts[i],
        b = pts[(i + 1) % pts.length];
      area += a.x * b.y - b.x * a.y;
    }
    faces.push({ pts, edge: f.edge, vertical: Math.abs(area) < 1e-4 });
  }
  return faces;
}

/** Normalize a house to a CCW footprint, remapping opening edges/offsets. */
function normalizeHouse(o: HouseObj): HouseObj {
  if (polyArea(o.points) >= 0) return o;
  const n = o.points.length;
  const pts = reversePath(o.points, true);
  const remapEdge = (i: number) => (((n - 2 - i) % n) + n) % n;
  const openings = o.openings.map((op) => {
    const a = o.points[op.edge % n],
      b = o.points[(op.edge + 1) % n];
    const len = Math.hypot(b.x - a.x, b.y - a.y);
    return { ...op, edge: remapEdge(op.edge), offset: len - op.offset };
  });
  return {
    ...o,
    points: pts,
    openings,
    roof: { ...o.roof, gableEdges: o.roof.gableEdges.map(remapEdge), hipEdges: o.roof.hipEdges.map(remapEdge), shedEdge: remapEdge(o.roof.shedEdge) },
  };
}

export function buildHouse(orig: HouseObj, site: SiteModel): THREE.Group {
  const o = normalizeHouse(orig);
  const pr = prepared(o);
  const multi = new Multi();
  const ground = site.houseGround(o);
  const floor = ground + o.floorHeight;
  const wallTop = floor + o.wallHeight;
  const ring = pr.outer; // CCW tessellated footprint
  const wallRef = o.wall;
  const wuv = uvScale(wallRef);
  const trimColor = materials.colorOf(o.trim.id);

  // foundation + subtle architectural water-table ledge
  const fg = multi.mat(o.foundation);
  const fRing = offsetShape(ring, [], 0.035)[0]?.outer ?? ring;
  sideBand(fg, fRing, floor, (x, y) => Math.min(site.terrain.heightAt(x, y) - 0.25, floor - 0.1), o.foundation, true, false, site.terrain);
  topFace(fg, fRing, [], floor, o.foundation);
  const ledgeRing = offsetShape(ring, [], 0.055)[0]?.outer ?? fRing;
  const ledgeG = multi.geo(colorMat(shade(trimColor, 0.92), 0.75), 'water-table');
  sideBand(ledgeG, ledgeRing, floor + 0.02, floor - 0.045, o.trim);
  topFace(ledgeG, ledgeRing, [], floor + 0.02, o.trim);

  if (!o.roofOnly) {
    const wg = multi.mat(wallRef);
    const edges = edgesOf(o);
    const cornerTrim = multi.geo(colorMat(trimColor, 0.55), 'corner-trim-' + trimColor);
    edges.forEach((e, i) => {
      if (e.straight) {
        const ops = o.openings.filter((op) => op.edge === i);
        wallSegmentWithOpenings(wg, e, floor, wallTop, o.wallThickness, ops, wuv);
        for (const op of ops) addOpeningGeometry(multi, e, op, floor, o.wallThickness, trimColor);
        // Architectural vertical corner trim board at exterior corners
        const prev = edges[(i - 1 + edges.length) % edges.length];
        if (prev.straight && Math.abs(e.dir.x * prev.dir.x + e.dir.y * prev.dir.y) < 0.85) {
          box(cornerTrim, e.a.x + (e.out.x + prev.out.x) * 0.012, e.a.y + (e.out.y + prev.out.y) * 0.012, floor, wallTop, 0.13, 0.13, Math.atan2(e.dir.y, e.dir.x));
        }
      } else {
        const pts = tessellate([e.a, e.b].map((p, k) => (k === 0 ? { ...p, b: e.a.b } : p)), false);
        for (let k = 0; k < pts.length - 1; k++) {
          const a = pts[k],
            b = pts[k + 1];
          const len = Math.hypot(b.x - a.x, b.y - a.y);
          const dir = { x: (b.x - a.x) / len, y: (b.y - a.y) / len };
          const ccw = polyArea(o.points) > 0;
          const out = ccw ? { x: dir.y, y: -dir.x } : { x: -dir.y, y: dir.x };
          wallSegmentWithOpenings(wg, { a, b, len, dir, out, straight: true }, floor, wallTop, o.wallThickness, [], wuv);
        }
      }
    });
    // ceiling / attic floor (hides the inside of the roof)
    const cg = multi.geo(colorMat('#e9e4da', 0.9), 'ceiling');
    topFace(cg, ring, [], wallTop - 0.01, undefined, 0, true);
    const flr = multi.geo(colorMat('#8a7560', 0.8), 'floor');
    topFace(flr, ring, [], floor + 0.005, undefined);
  } else {
    // posts at corners and along long edges + header beam
    const pg = multi.mat(o.trim);
    const n = ring.length;
    const inner = offsetShape(ring, [], -o.postSize / 2 - 0.05)[0]?.outer ?? ring;
    for (let i = 0; i < inner.length; i++) {
      const p = inner[i],
        q = inner[(i + 1) % inner.length];
      const L = Math.hypot(q.x - p.x, q.y - p.y);
      const k = Math.max(1, Math.ceil(L / 3.6 - 1e-6));
      for (let j = 0; j < k; j++) {
        const f = j / k;
        const x = p.x + (q.x - p.x) * f,
          y = p.y + (q.y - p.y) * f;
        box(pg, x, y, site.surfaceAt(x, y, o.id).h - 0.02, wallTop, o.postSize, o.postSize, Math.atan2(q.y - p.y, q.x - p.x));
      }
      beam(pg, p.x, p.y, wallTop - 0.15, q.x, q.y, wallTop - 0.15, 0.15, 0.3);
    }
    void n;
  }

  // roof
  const r = o.roof;
  const roofRef = o.roofMat;
  const rg = multi.mat(roofRef, THREE.DoubleSide);
  const ruv = uvScale(roofRef);
  const eaveRing = r.overhang > 0.001 ? (offsetShape(ring, [], r.overhang)[0]?.outer ?? ring) : ring;
  const style = r.style;
  const eaveZ = wallTop - (style === 'flat' || style === 'none' ? 0 : r.overhang * r.pitch);
  const fasciaRef = o.trim;
  const fasc = multi.mat(fasciaRef);
  if (style === 'hip' || style === 'gable') {
    // map source-edge gable flags to tessellated eave ring edges by nearest direction/midpoint
    const gableSet = new Set<number>();
    const srcEdges = edgesOf(o);
    const mapEdge = (k: number) => {
      const p = eaveRing[k],
        q = eaveRing[(k + 1) % eaveRing.length];
      const mid = { x: (p.x + q.x) / 2, y: (p.y + q.y) / 2 };
      let best = -1,
        bd = Infinity;
      srcEdges.forEach((e, i) => {
        const mx = (e.a.x + e.b.x) / 2 + e.out.x * r.overhang,
          my = (e.a.y + e.b.y) / 2 + e.out.y * r.overhang;
        const d = Math.hypot(mid.x - mx, mid.y - my);
        if (d < bd) {
          bd = d;
          best = i;
        }
      });
      return best;
    };
    for (let k = 0; k < eaveRing.length; k++) {
      const src = mapEdge(k);
      if (r.gableEdges.includes(src)) gableSet.add(k);
    }
    const autoGable = style === 'gable';
    let faces = skeletonRoof(eaveRing, r.pitch, eaveZ, gableSet, autoGable);
    if (faces && style === 'gable' && r.hipEdges.length) {
      // re-run with hips forced on chosen edges: only gable the auto edges not in hipEdges
      const hipSet = new Set<number>();
      for (let k = 0; k < eaveRing.length; k++) if (r.hipEdges.includes(mapEdge(k))) hipSet.add(k);
      const forced = new Set<number>(gableSet);
      const tri = skeletonRoof(eaveRing, r.pitch, eaveZ, new Set(), false) ?? [];
      for (const f of tri) if (f.pts.length === 3 && !hipSet.has(f.edge)) forced.add(f.edge);
      faces = skeletonRoof(eaveRing, r.pitch, eaveZ, forced, false);
    }
    if (faces) {
      const wallG = multi.mat(wallRef);
      for (const f of faces) {
        if (f.vertical) {
          // gable end: the wall triangle moved in to the wall line and cut at the wall top, so its
          // sides run right under the roof (the rake overhang covers it)
          const tri = gableWall(f, eaveRing, r.overhang, wallTop);
          if (tri.length >= 3) addPlanarPoly(wallG, tri, wuv, true);
          continue;
        }
        if (f.edge < 0) continue;
        // UVs: u along eave edge, v up-slope
        const p = eaveRing[f.edge],
          q = eaveRing[(f.edge + 1) % eaveRing.length];
        const L = Math.hypot(q.x - p.x, q.y - p.y) || 1;
        const ux = (q.x - p.x) / L,
          uy = (q.y - p.y) / L;
        const nx = -uy,
          ny = ux; // inward
        const slopeF = Math.sqrt(1 + r.pitch * r.pitch);
        const tri2 = triangulateFlat(f.pts.map((v) => ({ x: v.x, y: v.y })));
        const base = rg.count;
        for (const v2 of tri2.pts) {
          const src = f.pts.find((v) => Math.abs(v.x - v2.x) < 1e-6 && Math.abs(v.y - v2.y) < 1e-6) ?? { ...v2, z: eaveZ };
          const u = ((v2.x - p.x) * ux + (v2.y - p.y) * uy) * ruv;
          const vv = ((v2.x - p.x) * nx + (v2.y - p.y) * ny) * slopeF * ruv;
          rg.vert(v2.x, src.z + 0.005, v2.y, u, vv);
        }
        for (let i = 0; i < tri2.idx.length; i += 3) rg.tri(base + tri2.idx[i], base + tri2.idx[i + 1], base + tri2.idx[i + 2]);
      }
      // Architectural roof ridge & hip cap flashing along raised roof seams
      const capMat = multi.geo(colorMat(shade(materials.colorOf(roofRef.id), 0.78), 0.72), 'roof-ridge');
      const seenEdge = new Set<string>();
      for (const f of faces) {
        if (f.vertical) continue;
        for (let i = 0; i < f.pts.length; i++) {
          const pa = f.pts[i],
            pb = f.pts[(i + 1) % f.pts.length];
          if (pa.z < eaveZ + 0.08 && pb.z < eaveZ + 0.08) continue;
          const ka = `${Math.round(pa.x * 20)},${Math.round(pa.y * 20)},${Math.round(pa.z * 20)}`;
          const kb = `${Math.round(pb.x * 20)},${Math.round(pb.y * 20)},${Math.round(pb.z * 20)}`;
          const ek = ka < kb ? `${ka}|${kb}` : `${kb}|${ka}`;
          if (seenEdge.has(ek)) continue;
          seenEdge.add(ek);
          beam(capMat, pa.x, pa.y, pa.z + 0.035, pb.x, pb.y, pb.z + 0.035, 0.16, 0.075);
        }
      }
      // fascia, soffit, and rain gutters + corner downspouts. Fascia and gutters run only along the
      // level eaves; gable ends get a sloped rake board and soffit instead.
      const gables = gableEdgeSet(faces);
      const gutterG = multi.geo(colorMat(shade(trimColor, 0.88), 0.35, 0.45), 'gutter');
      const gutterTop = eaveZ - 0.02,
        gutterBottom = eaveZ - Math.min(0.13, r.fascia * 0.75);
      for (const run of eaveRuns(eaveRing.length, gables)) {
        const pts = runPoints(eaveRing, run);
        sideBand(fasc, pts, eaveZ + 0.01, eaveZ - r.fascia, fasciaRef, run.closed);
        sideBand(gutterG, offsetPolyline(pts, 0.055, run.closed), gutterTop, gutterBottom, o.trim, run.closed);
      }
      const soffit = multi.geo(colorMat('#f1ede4', 0.85), 'soffit');
      for (const f of faces) {
        if (!f.vertical || f.edge < 0) continue;
        // rake board along the sloped gable edge, its top flush with the roof edge
        const rake = rakeLine(f, eaveRing);
        const zAt = (x: number, y: number) => {
          let best = rake[0],
            bd = Infinity;
          for (const v of rake) {
            const d = Math.hypot(v.x - x, v.y - y);
            if (d < bd) {
              bd = d;
              best = v;
            }
          }
          return best.z;
        };
        sideBand(fasc, rake, (x, y) => zAt(x, y) + 0.01, (x, y) => zAt(x, y) - r.fascia, fasciaRef, false);
        // sloped soffit under the rake overhang (both sides, so it reads from any angle)
        for (const q of rakeSoffit(f, eaveRing, r.overhang, 0.03)) {
          const b = soffit.count;
          for (const v of q) soffit.vert(v.x, v.z, v.y);
          soffit.tri(b, b + 1, b + 2);
          soffit.tri(b, b + 2, b + 3);
          soffit.tri(b, b + 2, b + 1);
          soffit.tri(b, b + 3, b + 2);
        }
      }
      // subtle corner downspouts on exterior corners
      if (!o.roofOnly && ring.length >= 4) {
        for (let ci = 0; ci < ring.length; ci += Math.max(2, Math.floor(ring.length / 4))) {
          const cp = ring[ci];
          const gH = site.terrain.heightAt(cp.x, cp.y);
          const ep = eaveRing[Math.min(ci, eaveRing.length - 1)];
          const dx = ep.x - cp.x,
            dy = ep.y - cp.y;
          const dL = Math.hypot(dx, dy) || 1;
          const px = cp.x + (dx / dL) * 0.055;
          const py = cp.y + (dy / dL) * 0.055;
          box(gutterG, px, py, gH + 0.05, eaveZ - 0.08, 0.065, 0.065, 0);
        }
      }
      // level soffit under the eaves, minus the strips under each rake
      const soffitAreas = gables.size
        ? clipBoolean([eaveRing], [ring, ...gableStrips(eaveRing, gables, r.overhang)], 'difference')
        : [{ outer: eaveRing, holes: [ring] }];
      for (const ex of soffitAreas) {
        const sTri = triangulateFlat(ex.outer, ex.holes);
        const sb = soffit.count;
        for (const v2 of sTri.pts) soffit.vert(v2.x, eaveZ - r.fascia * 0.6, v2.y);
        for (let i = 0; i < sTri.idx.length; i += 3) soffit.tri(sb + sTri.idx[i], sb + sTri.idx[i + 2], sb + sTri.idx[i + 1]);
      }
    } else {
      // fallback (skeleton not ready): flat roof slab
      topFace(rg, eaveRing, [], wallTop + 0.15, roofRef);
      sideBand(fasc, eaveRing, wallTop + 0.15, wallTop - 0.05, fasciaRef);
    }
  } else if (style === 'shed') {
    const n0 = o.points.length;
    const sa = o.points[r.shedEdge % n0],
      sb2 = o.points[(r.shedEdge + 1) % n0];
    const L = Math.hypot(sb2.x - sa.x, sb2.y - sa.y) || 1;
    let nx = -(sb2.y - sa.y) / L,
      ny = (sb2.x - sa.x) / L;
    if (polyArea(o.points) < 0) {
      nx = -nx;
      ny = -ny;
    }
    const zAt = (x: number, y: number) => wallTop + ((x - sa.x) * nx + (y - sa.y) * ny) * r.pitch;
    topFace(rg, eaveRing, [], (x, y) => zAt(x, y) + 0.12, roofRef);
    sideBand(fasc, eaveRing, (x, y) => zAt(x, y) + 0.12, (x, y) => zAt(x, y) - r.fascia + 0.12, fasciaRef);
    const soffit = multi.geo(colorMat('#f1ede4', 0.85), 'soffit');
    topFace(soffit, eaveRing, [], (x, y) => zAt(x, y) - r.fascia + 0.12, undefined, 0, true);
    // fill walls up to the sloped roof
    if (!o.roofOnly) {
      const wg2 = multi.mat(wallRef);
      sideBand(wg2, ring, (x, y) => zAt(x, y), wallTop - 0.01, wallRef);
    }
  } else if (style === 'flat') {
    topFace(rg, eaveRing, [], wallTop + 0.2, roofRef);
    sideBand(fasc, eaveRing, wallTop + 0.2, wallTop - r.fascia + 0.2, fasciaRef);
    topFace(multi.geo(colorMat('#f1ede4', 0.85), 'soffit'), eaveRing, [], wallTop - r.fascia + 0.2, undefined, 0, true);
    if (r.parapet > 0.05 && r.overhang < 0.05) {
      const inner = offsetShape(eaveRing, [], -0.2)[0]?.outer;
      if (inner) {
        const pg = multi.mat(wallRef);
        sideBand(pg, eaveRing, wallTop + 0.2 + r.parapet, wallTop + 0.2, wallRef);
        sideBand(pg, inner, wallTop + 0.2 + r.parapet, wallTop + 0.2, wallRef, true, true);
        const capG = multi.mat(o.trim);
        const ringTop = offsetShape(eaveRing, [], 0.02)[0]?.outer ?? eaveRing;
        topFace(capG, ringTop, [inner.slice().reverse()], wallTop + 0.2 + r.parapet, o.trim);
      }
    }
  }
  const g = multi.toGroup('house');
  g.traverse((c) => {
    const m = c as THREE.Mesh;
    if (m.isMesh && m.material === windowGlass) m.userData.windowGlass = true;
  });
  return g;
}

/** Add a planar polygon (3D points) triangulated in its own plane, double-sided via both windings. */
function addPlanarPoly(g: Geo, pts: { x: number; y: number; z: number }[], uvs: number, both = false) {
  if (pts.length < 3) return;
  // project to plane: use the longest horizontal extent as u, z as v
  const a = pts[0];
  let ux = 0,
    uy = 0;
  for (const p of pts) {
    const d = Math.hypot(p.x - a.x, p.y - a.y);
    if (d > Math.hypot(ux, uy)) {
      ux = p.x - a.x;
      uy = p.y - a.y;
    }
  }
  const L = Math.hypot(ux, uy) || 1;
  ux /= L;
  uy /= L;
  const flat = pts.map((p) => ({ x: (p.x - a.x) * ux + (p.y - a.y) * uy, y: p.z }));
  const t = triangulateFlat(flat);
  const base = g.count;
  for (const p2 of t.pts) {
    const src = pts[flat.findIndex((f) => Math.abs(f.x - p2.x) < 1e-7 && Math.abs(f.y - p2.y) < 1e-7)] ?? pts[0];
    g.vert(src.x, src.z, src.y, p2.x * uvs, p2.y * uvs);
  }
  for (let i = 0; i < t.idx.length; i += 3) {
    g.tri(base + t.idx[i], base + t.idx[i + 1], base + t.idx[i + 2]);
    if (both) g.tri(base + t.idx[i], base + t.idx[i + 2], base + t.idx[i + 1]);
  }
}
