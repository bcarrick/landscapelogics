// Low-level mesh building helpers shared by all object builders.
// Plan (x, y) at elevation h maps to three.js (x, h, -y).
import * as THREE from 'three';
import type { MatRef, Vec2 } from '../../model/types';
import { materials, uvMapper, uvScale } from '../materials';
import { triangulateDense, triangulateFlat, triangulateOnGrid, splitSegmentOnGrid } from '../../geom/triangulate';
import { boundsOf } from '../../geom/path';
import type { TerrainField } from '../../terrain/terrain';

export class Geo {
  pos: number[] = [];
  uv: number[] = [];
  idx: number[] = [];
  color: number[] | null = null;

  get count() {
    return this.pos.length / 3;
  }
  vert(x: number, h: number, y: number, u = 0, v = 0): number {
    this.pos.push(x, h, -y);
    this.uv.push(u, v);
    return this.pos.length / 3 - 1;
  }
  tri(a: number, b: number, c: number) {
    this.idx.push(a, b, c);
  }
  quad(a: number, b: number, c: number, d: number) {
    this.idx.push(a, b, c, a, c, d);
  }
  /** Append an existing BufferGeometry (already in 3D coords). */
  addGeometry(g: THREE.BufferGeometry, m?: THREE.Matrix4) {
    const gg = g.index ? g : g;
    const p = gg.getAttribute('position');
    const uv = gg.getAttribute('uv');
    const base = this.count;
    const v = new THREE.Vector3();
    for (let i = 0; i < p.count; i++) {
      v.fromBufferAttribute(p, i);
      if (m) v.applyMatrix4(m);
      this.pos.push(v.x, v.y, v.z);
      if (uv) this.uv.push(uv.getX(i), uv.getY(i));
      else this.uv.push(0, 0);
    }
    if (gg.index) {
      const ix = gg.index;
      for (let i = 0; i < ix.count; i++) this.idx.push(base + ix.getX(i));
    } else for (let i = 0; i < p.count; i++) this.idx.push(base + i);
  }
  build(): THREE.BufferGeometry {
    const g = new THREE.BufferGeometry();
    g.setAttribute('position', new THREE.Float32BufferAttribute(this.pos, 3));
    g.setAttribute('uv', new THREE.Float32BufferAttribute(this.uv, 2));
    g.setIndex(this.idx);
    g.computeVertexNormals();
    g.computeBoundingSphere();
    return g;
  }
}

/** Collects geometry per material and turns it into a Group of meshes. */
export class Multi {
  private parts = new Map<string, { mat: THREE.Material; geo: Geo }>();
  geo(mat: THREE.Material, key?: string): Geo {
    const k = key ?? mat.uuid;
    let p = this.parts.get(k);
    if (!p) {
      p = { mat, geo: new Geo() };
      this.parts.set(k, p);
    }
    return p.geo;
  }
  /** Geometry bucket for a MatRef. */
  mat(ref: MatRef | undefined, side?: THREE.Side): Geo {
    const mat = materials.get(ref, { side });
    return this.geo(mat, 'm:' + (ref?.id ?? '') + '|' + (ref?.tint ?? '') + '|' + (side ?? 0));
  }
  toGroup(name = ''): THREE.Group {
    const g = new THREE.Group();
    g.name = name;
    for (const { mat, geo } of this.parts.values()) {
      if (!geo.idx.length) continue;
      const mesh = new THREE.Mesh(geo.build(), mat);
      mesh.castShadow = true;
      mesh.receiveShadow = true;
      g.add(mesh);
    }
    return g;
  }
}

export type HeightFn = (x: number, y: number) => number;

/** Top face of a polygon with holes. Pass a TerrainField in `dense` to conform exactly to the terrain mesh. */
export function topFace(g: Geo, outer: Vec2[], holes: Vec2[][], h: number | HeightFn, ref: MatRef | undefined, dense: number | TerrainField = 0, flip = false) {
  let tri;
  if (typeof dense === 'object') {
    const b = boundsOf(outer);
    tri = dense.isFlatInBounds(b.minX, b.minY, b.maxX, b.maxY) ? triangulateFlat(outer, holes) : triangulateOnGrid(outer, holes, dense.grid);
  } else {
    tri = dense > 0 ? triangulateDense(outer, holes, dense) : triangulateFlat(outer, holes);
  }
  const map = uvMapper(ref);
  const base = g.count;
  for (const p of tri.pts) {
    const [u, v] = map(p.x, p.y);
    g.vert(p.x, typeof h === 'number' ? h : h(p.x, p.y), p.y, u, v);
  }
  for (let i = 0; i < tri.idx.length; i += 3) {
    if (flip) g.tri(base + tri.idx[i], base + tri.idx[i + 2], base + tri.idx[i + 1]);
    else g.tri(base + tri.idx[i], base + tri.idx[i + 1], base + tri.idx[i + 2]);
  }
}

/**
 * Vertical side band around a ring from bottom(x,y) to top(x,y). For CCW outer rings (and CW holes)
 * normals face away from the solid. Set `inward` to flip. Pass `terrain` to split long segments
 * along terrain triangle crossings so sloped side walls stay sealed against the top face.
 */
export function sideBand(
  g: Geo,
  ring: Vec2[],
  top: number | HeightFn,
  bottom: number | HeightFn,
  ref: MatRef | undefined,
  closed = true,
  inward = false,
  terrain?: TerrainField,
) {
  const s = uvScale(ref);
  const n = ring.length;
  const segs = closed ? n : n - 1;
  let acc = 0;
  const T = (p: Vec2) => (typeof top === 'number' ? top : top(p.x, p.y));
  const B = (p: Vec2) => (typeof bottom === 'number' ? bottom : bottom(p.x, p.y));
  const splitTerrain = terrain && (typeof top === 'function' || typeof bottom === 'function') ? terrain : undefined;
  for (let i = 0; i < segs; i++) {
    const ra = ring[i],
      rb = ring[(i + 1) % n];
    const pts =
      splitTerrain && !splitTerrain.isFlatInBounds(Math.min(ra.x, rb.x), Math.min(ra.y, rb.y), Math.max(ra.x, rb.x), Math.max(ra.y, rb.y))
        ? splitSegmentOnGrid(ra, rb, splitTerrain.grid)
        : [ra, rb];
    for (let k = 0; k < pts.length - 1; k++) {
      const a = pts[k],
        b = pts[k + 1];
      const l = Math.hypot(b.x - a.x, b.y - a.y);
      if (l < 1e-6) continue;
      const ta = T(a),
        tb = T(b),
        ba = B(a),
        bb = B(b);
      const i0 = g.vert(a.x, ta, a.y, acc * s, ta * s);
      const i1 = g.vert(a.x, ba, a.y, acc * s, ba * s);
      const i2 = g.vert(b.x, bb, b.y, (acc + l) * s, bb * s);
      const i3 = g.vert(b.x, tb, b.y, (acc + l) * s, tb * s);
      if (inward) g.quad(i0, i3, i2, i1);
      else g.quad(i0, i1, i2, i3);
      acc += l;
    }
  }
}

const _m = new THREE.Matrix4();
const _q = new THREE.Quaternion();
const _e = new THREE.Euler();
const _s = new THREE.Vector3();
const _p = new THREE.Vector3();
const boxCache = new THREE.BoxGeometry(1, 1, 1);

/**
 * Axis-aligned-in-plan box. (cx, cy) plan center, z0..z1 elevation range, sx along `rot` direction,
 * sy across. UVs use world meters scaled for the material.
 */
export function box(g: Geo, cx: number, cy: number, z0: number, z1: number, sx: number, sy: number, rot: number, uvs = 1) {
  const c = Math.cos(rot),
    s = Math.sin(rot);
  const hx = sx / 2,
    hy = sy / 2;
  const corners: Vec2[] = [
    { x: cx + -hx * c - -hy * s, y: cy + -hx * s + -hy * c },
    { x: cx + hx * c - -hy * s, y: cy + hx * s + -hy * c },
    { x: cx + hx * c - hy * s, y: cy + hx * s + hy * c },
    { x: cx + -hx * c - hy * s, y: cy + -hx * s + hy * c },
  ];
  // top
  const t = [0, 1, 2, 3].map((k) => g.vert(corners[k].x, z1, corners[k].y, corners[k].x * uvs, corners[k].y * uvs));
  g.quad(t[0], t[1], t[2], t[3]);
  // bottom
  const b = [0, 1, 2, 3].map((k) => g.vert(corners[k].x, z0, corners[k].y, corners[k].x * uvs, corners[k].y * uvs));
  g.quad(b[0], b[3], b[2], b[1]);
  // sides
  for (let k = 0; k < 4; k++) {
    const a = corners[k],
      d = corners[(k + 1) % 4];
    const l = Math.hypot(d.x - a.x, d.y - a.y);
    const i0 = g.vert(a.x, z1, a.y, 0, z1 * uvs);
    const i1 = g.vert(a.x, z0, a.y, 0, z0 * uvs);
    const i2 = g.vert(d.x, z0, d.y, l * uvs, z0 * uvs);
    const i3 = g.vert(d.x, z1, d.y, l * uvs, z1 * uvs);
    g.quad(i0, i1, i2, i3);
  }
}

/** Box spanning between two 3D plan points (a -> b) with a cross-section width x height (vertical). */
export function beam(g: Geo, ax: number, ay: number, az: number, bx: number, by: number, bz: number, w: number, h: number, uvs = 1) {
  const dx = bx - ax,
    dy = by - ay,
    dz = bz - az;
  const L = Math.hypot(dx, dy, dz);
  if (L < 1e-6) return;
  // world: (x, z(up), -y)
  const dir = new THREE.Vector3(dx, dz, -dy).normalize();
  _q.setFromUnitVectors(new THREE.Vector3(1, 0, 0), dir);
  _p.set((ax + bx) / 2, (az + bz) / 2, -(ay + by) / 2);
  _s.set(L, h, w);
  _m.compose(_p, _q, _s);
  const geo = boxCache.clone();
  // scale uvs to meters
  const uv = geo.getAttribute('uv');
  for (let i = 0; i < uv.count; i++) uv.setXY(i, uv.getX(i) * L * uvs, uv.getY(i) * Math.max(w, h) * uvs);
  g.addGeometry(geo, _m);
  geo.dispose();
}

/** Vertical cylinder (post) at plan point. */
export function cylinder(g: Geo, x: number, y: number, z0: number, z1: number, r: number, seg = 12, rTop = r) {
  const geo = new THREE.CylinderGeometry(rTop, r, z1 - z0, seg, 1, false);
  _m.makeTranslation(x, (z0 + z1) / 2, -y);
  g.addGeometry(geo, _m);
  geo.dispose();
}

export function sphere(g: Geo, x: number, y: number, z: number, r: number, seg = 10) {
  const geo = new THREE.SphereGeometry(r, seg, Math.max(6, seg / 2));
  _m.makeTranslation(x, z, -y);
  g.addGeometry(geo, _m);
  geo.dispose();
}

/** Generic geometry placed at plan point with yaw rotation. */
export function placeGeometry(g: Geo, geo: THREE.BufferGeometry, x: number, y: number, z: number, rot = 0, scale = 1) {
  _e.set(0, rot, 0);
  _q.setFromEuler(_e);
  _p.set(x, z, -y);
  _s.set(scale, scale, scale);
  _m.compose(_p, _q, _s);
  g.addGeometry(geo, _m);
}

export function disposeObject(o: THREE.Object3D) {
  o.traverse((c) => {
    const m = c as THREE.Mesh;
    if (m.geometry && !(m.userData && m.userData.sharedGeometry)) m.geometry.dispose();
  });
}

/** Offset a polyline ring by distance d (positive = left of travel). Simple miter join. */
export function offsetRing(ring: Vec2[], d: number, closed = true): Vec2[] {
  const n = ring.length;
  const out: Vec2[] = [];
  for (let i = 0; i < n; i++) {
    const prev = closed ? ring[(i - 1 + n) % n] : ring[Math.max(0, i - 1)];
    const next = closed ? ring[(i + 1) % n] : ring[Math.min(n - 1, i + 1)];
    const cur = ring[i];
    let d1x = cur.x - prev.x,
      d1y = cur.y - prev.y;
    let d2x = next.x - cur.x,
      d2y = next.y - cur.y;
    const l1 = Math.hypot(d1x, d1y) || 1,
      l2 = Math.hypot(d2x, d2y) || 1;
    d1x /= l1;
    d1y /= l1;
    d2x /= l2;
    d2y /= l2;
    if (!closed && i === 0) {
      d1x = d2x;
      d1y = d2y;
    }
    if (!closed && i === n - 1) {
      d2x = d1x;
      d2y = d1y;
    }
    const n1x = -d1y,
      n1y = d1x,
      n2x = -d2y,
      n2y = d2x;
    let mx = n1x + n2x,
      my = n1y + n2y;
    const ml = Math.hypot(mx, my) || 1;
    mx /= ml;
    my /= ml;
    const cosHalf = mx * n1x + my * n1y;
    const k = d / Math.max(0.25, cosHalf);
    out.push({ x: cur.x + mx * k, y: cur.y + my * k });
  }
  return out;
}
