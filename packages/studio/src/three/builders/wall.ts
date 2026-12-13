// Walls (garden, seat, retaining), hedges, and wall/fence kinds drawn in the Walls stage.
import * as THREE from 'three';
import type { WallObj, Vec2 } from '../../model/types';
import type { SiteModel } from '../../model/site';
import { Multi, box, cylinder, sphere, offsetRing } from './geo';
import { tessellate } from '../../geom/path';
import { buildFenceRun, buildGate, polyline, pointAt, type Polyline } from './fence';
import { uvScale, colorMat } from '../materials';
import { ValueNoise2D } from '../../lib/noise';

function wallLine(o: WallObj): Vec2[] {
  let pts = tessellate(o.points, o.closed);
  if (o.align !== 'center' && pts.length >= 2) pts = offsetRing(pts, (o.align === 'left' ? 1 : -1) * (o.thickness / 2), o.closed);
  return pts;
}

export function gapIntervals(o: WallObj, total: number): [number, number][] {
  return o.gates
    .map((g) => [Math.max(0, g.position - g.width / 2), Math.min(total, g.position + g.width / 2)] as [number, number])
    .filter(([a, b]) => b - a > 0.05);
}

export function buildWall(o: WallObj, site: SiteModel): THREE.Group {
  const pts = wallLine(o);
  const group = new THREE.Group();
  group.name = 'wall';
  if (pts.length < 2) return group;
  const pl = polyline(pts, o.closed);
  const gaps = gapIntervals(o, pl.total);
  const base = (x: number, y: number) => site.wallBaseAt(o, x, y);

  if (o.kind === 'fence' || o.kind === 'railing') {
    group.add(
      buildFenceRun(pts, o.closed, base, {
        style: o.fence.style,
        height: o.height,
        color: o.fence.color,
        material: o.fence.material,
        postSpacing: o.fence.postSpacing,
        postSize: o.fence.postSize,
        gaps,
      }),
    );
    if (o.pillars.enabled) group.add(buildPillars(o, pl, base, gaps));
    addGates(group, o, pl, base);
    return group;
  }
  if (o.kind === 'hedge') {
    group.add(buildHedge(o, pl, base, gaps));
    addGates(group, o, pl, base);
    return group;
  }

  const multi = new Multi();
  const wg = multi.mat(o.material);
  const uvs = uvScale(o.material);
  const T = o.thickness;
  const capOn = o.cap.enabled;
  const capH = capOn ? o.cap.height : 0;
  const capG = capOn ? multi.mat(o.cap.material) : null;
  const capUv = capOn ? uvScale(o.cap.material) : 1;
  const levelTop = o.follow === 'level' ? base(pts[0].x, pts[0].y) + o.height : 0;

  // panelize each polyline segment
  for (let i = 0; i < pl.pts.length - 1; i++) {
    const a = pl.pts[i],
      b = pl.pts[i + 1];
    const L = pl.cum[i + 1] - pl.cum[i];
    if (L < 1e-4) continue;
    const dx = (b.x - a.x) / L,
      dy = (b.y - a.y) / L;
    const rot = Math.atan2(dy, dx);
    const step = o.follow === 'step' ? Math.max(0.6, o.stepLength) : o.follow === 'slope' ? 0.5 : L;
    const n = Math.max(1, Math.ceil(L / step - 1e-6));
    for (let k = 0; k < n; k++) {
      let s0 = (L * k) / n,
        s1 = (L * (k + 1)) / n;
      const g0 = pl.cum[i] + s0,
        g1 = pl.cum[i] + s1;
      // cut out gate gaps
      const pieces: [number, number][] = [[g0, g1]];
      for (const [ga, gb] of gaps) {
        for (let pI = pieces.length - 1; pI >= 0; pI--) {
          const [pa, pb] = pieces[pI];
          if (gb <= pa || ga >= pb) continue;
          pieces.splice(pI, 1);
          if (ga > pa) pieces.push([pa, ga]);
          if (gb < pb) pieces.push([gb, pb]);
        }
      }
      for (const [pa, pb] of pieces) {
        s0 = pa - pl.cum[i];
        s1 = pb - pl.cum[i];
        // extend at segment joints to close corners
        const ext0 = s0 < 1e-6 && (i > 0 || o.closed) ? T / 2 : 0;
        const ext1 = s1 > L - 1e-6 && (i < pl.pts.length - 2 || o.closed) ? T / 2 : 0;
        const p0 = { x: a.x + dx * (s0 - ext0), y: a.y + dy * (s0 - ext0) };
        const p1 = { x: a.x + dx * (s1 + ext1), y: a.y + dy * (s1 + ext1) };
        const m0 = { x: a.x + dx * s0, y: a.y + dy * s0 };
        const m1 = { x: a.x + dx * s1, y: a.y + dy * s1 };
        const t0 = site.terrain.heightAt(m0.x, m0.y),
          t1 = site.terrain.heightAt(m1.x, m1.y);
        const bottom = Math.min(t0, t1, base(m0.x, m0.y), base(m1.x, m1.y)) - 0.2;
        let top: number;
        if (o.follow === 'level') top = levelTop;
        else if (o.follow === 'step') top = Math.max(base(m0.x, m0.y), base(m1.x, m1.y)) * 0.5 + Math.min(base(m0.x, m0.y), base(m1.x, m1.y)) * 0.5 + o.height;
        else top = (base(m0.x, m0.y) + base(m1.x, m1.y)) / 2 + o.height;
        const len = Math.hypot(p1.x - p0.x, p1.y - p0.y);
        const cx = (p0.x + p1.x) / 2,
          cy = (p0.y + p1.y) / 2;
        box(wg, cx, cy, bottom, top - capH, len, T, rot, uvs);
        if (capG) {
          const ov = o.cap.overhang;
          const capLen = len + (s0 < 1e-6 && i === 0 && !o.closed ? ov : 0) + (s1 > L - 1e-6 && i === pl.pts.length - 2 && !o.closed ? ov : 0);
          const shift = ((s1 > L - 1e-6 && i === pl.pts.length - 2 && !o.closed ? ov : 0) - (s0 < 1e-6 && i === 0 && !o.closed ? ov : 0)) / 2;
          box(capG, cx + dx * shift, cy + dy * shift, top - capH, top, capLen, T + ov * 2, rot, capUv);
        }
      }
    }
  }
  group.add(multi.toGroup('wall-body'));
  if (o.pillars.enabled) group.add(buildPillars(o, pl, base, gaps));
  addGates(group, o, pl, base);
  return group;
}

function buildPillars(o: WallObj, pl: Polyline, base: (x: number, y: number) => number, gaps: [number, number][]): THREE.Group {
  const multi = new Multi();
  const pg = multi.mat(o.pillars.material);
  const uvs = uvScale(o.pillars.material);
  const capG = multi.mat(o.cap.enabled ? o.cap.material : o.pillars.material);
  const ds: number[] = [];
  for (let i = 0; i < pl.cum.length - 1; i++) {
    const a = pl.cum[i],
      b = pl.cum[i + 1];
    const n = Math.max(1, Math.round((b - a) / Math.max(0.8, o.pillars.spacing)));
    for (let k = 0; k < n; k++) ds.push(a + ((b - a) * k) / n);
  }
  ds.push(pl.total);
  for (const [g0, g1] of gaps) ds.push(g0 - o.pillars.width / 2, g1 + o.pillars.width / 2);
  const uniq = [...new Set(ds.map((d) => Math.round(d * 100) / 100))].sort((x, y) => x - y).filter((d) => !gaps.some(([g0, g1]) => d > g0 && d < g1));
  const w = o.pillars.width;
  const fenceLike = o.kind === 'fence' || o.kind === 'railing';
  for (const d of uniq) {
    const { p, dir } = pointAt(pl, Math.max(0, Math.min(pl.total, d)));
    const z0 = Math.min(site0(base, p), site0(base, p)) - 0.15;
    const top = base(p.x, p.y) + o.height + o.pillars.extra + (fenceLike ? 0.1 : 0);
    const rot = Math.atan2(dir.y, dir.x);
    if (o.pillars.round) cylinder(pg, p.x, p.y, z0, top, w / 2, 16);
    else box(pg, p.x, p.y, z0, top, w, w, rot, uvs);
    const cw = w + 0.06;
    switch (o.pillars.cap) {
      case 'flat':
        box(capG, p.x, p.y, top, top + 0.07, cw, cw, rot, uvs);
        break;
      case 'pyramid': {
        box(capG, p.x, p.y, top, top + 0.05, cw, cw, rot, uvs);
        const geo = new THREE.ConeGeometry(cw * 0.7, 0.18, 4);
        geo.rotateY(Math.PI / 4 - rot);
        geo.translate(p.x, top + 0.05 + 0.09, -p.y);
        capG.addGeometry(geo);
        geo.dispose();
        break;
      }
      case 'ball':
        box(capG, p.x, p.y, top, top + 0.05, cw, cw, rot, uvs);
        sphere(capG, p.x, p.y, top + 0.05 + w * 0.3, w * 0.3, 14);
        break;
      case 'light': {
        box(capG, p.x, p.y, top, top + 0.05, cw, cw, rot, uvs);
        const lamp = multi.geo(colorMat('#fff1d0', 0.4, 0, { emissive: new THREE.Color('#000000') }), 'lamp');
        box(lamp, p.x, p.y, top + 0.05, top + 0.3, w * 0.45, w * 0.45, rot, 1);
        const roof = multi.geo(colorMat('#1d1d1d', 0.5, 0.4), 'lamproof');
        box(roof, p.x, p.y, top + 0.3, top + 0.34, w * 0.6, w * 0.6, rot, 1);
        break;
      }
    }
  }
  const g = multi.toGroup('pillars');
  // mark lamp meshes for night glow
  g.traverse((c) => {
    const m = c as THREE.Mesh;
    if (m.isMesh && (m.material as THREE.MeshStandardMaterial).color?.getHexString() === 'fff1d0') m.userData.glow = true;
  });
  return g;
}

function site0(base: (x: number, y: number) => number, p: Vec2) {
  return base(p.x, p.y);
}

function addGates(group: THREE.Group, o: WallObj, pl: Polyline, base: (x: number, y: number) => number) {
  for (const gate of o.gates) {
    if (gate.style === 'opening') continue;
    const a = pointAt(pl, Math.max(0, gate.position - gate.width / 2)).p;
    const b = pointAt(pl, Math.min(pl.total, gate.position + gate.width / 2)).p;
    const style = o.kind === 'fence' || o.kind === 'railing' ? o.fence.style : 'wall';
    const h = o.kind === 'wall' || o.kind === 'retaining' ? Math.max(1.0, o.height) : o.height;
    group.add(buildGate(a, b, base, h, style, o.fence.color, o.kind === 'fence' ? o.fence.material : undefined, gate.style === 'double', gate.style === 'arched'));
  }
}

const hedgeNoise = new ValueNoise2D(77);
function buildHedge(o: WallObj, pl: Polyline, base: (x: number, y: number) => number, gaps: [number, number][]): THREE.Group {
  const g = new THREE.Group();
  const mat = colorMat('#3d6b2c', 0.95, 0, { vertexColors: true });
  for (let i = 0; i < pl.pts.length - 1; i++) {
    const a0 = pl.pts[i],
      b0 = pl.pts[i + 1];
    const segL = pl.cum[i + 1] - pl.cum[i];
    if (segL < 0.05) continue;
    const dx = (b0.x - a0.x) / segL,
      dy = (b0.y - a0.y) / segL;
    // Leave the gate openings out of the hedge, as walls and fences do.
    let pieces: [number, number][] = [[pl.cum[i], pl.cum[i + 1]]];
    for (const [ga, gb] of gaps) {
      pieces = pieces.flatMap(([pa, pb]) => {
        if (gb <= pa || ga >= pb) return [[pa, pb] as [number, number]];
        const out: [number, number][] = [];
        if (ga > pa) out.push([pa, ga]);
        if (gb < pb) out.push([gb, pb]);
        return out;
      });
    }
    for (const [pa, pb] of pieces) {
      const L = pb - pa;
      if (L < 0.05) continue;
      const a = { x: a0.x + dx * (pa - pl.cum[i]), y: a0.y + dy * (pa - pl.cum[i]) };
      const b = { x: a0.x + dx * (pb - pl.cum[i]), y: a0.y + dy * (pb - pl.cum[i]) };
      // Overlap neighbouring pieces at corners, but stop flush at a gate.
      const atGate = (d: number) => gaps.some(([ga, gb]) => Math.abs(d - ga) < 1e-6 || Math.abs(d - gb) < 1e-6);
      const ext0 = atGate(pa) ? 0 : o.thickness * 0.3;
      const ext1 = atGate(pb) ? 0 : o.thickness * 0.3;
      const segsL = Math.max(2, Math.ceil(L / 0.25));
      const geo = new THREE.BoxGeometry(L + ext0 + ext1, o.height, o.thickness, segsL, Math.max(2, Math.ceil(o.height / 0.25)), 3);
      geo.translate((ext1 - ext0) / 2, 0, 0);
      const pos = geo.getAttribute('position');
      const colors: number[] = [];
      for (let k = 0; k < pos.count; k++) {
        const lx = pos.getX(k),
          ly = pos.getY(k),
          lz = pos.getZ(k);
        const px = (a.x + b.x) / 2 + dx * lx,
          py = (a.y + b.y) / 2 + dy * lx;
        const nz = hedgeNoise.fbm(px * 1.7 + ly, py * 1.7 + lz * 2, 3);
        const bulge = 1 + (nz - 0.5) * 0.25;
        pos.setXYZ(k, lx, ly * (ly > 0 ? bulge : 1), lz * bulge);
        const shade = 0.75 + nz * 0.45 + (ly / o.height) * 0.15;
        colors.push(0.24 * shade, 0.42 * shade, 0.17 * shade);
      }
      geo.setAttribute('color', new THREE.Float32BufferAttribute(colors, 3));
      geo.computeVertexNormals();
      const mesh = new THREE.Mesh(geo, mat);
      const cx = (a.x + b.x) / 2,
        cy = (a.y + b.y) / 2;
      const z = Math.min(base(a.x, a.y), base(b.x, b.y));
      mesh.position.set(cx, z + o.height / 2 - 0.02, -cy);
      mesh.rotation.y = Math.atan2(dy, dx);
      mesh.castShadow = mesh.receiveShadow = true;
      g.add(mesh);
    }
  }
  return g;
}
