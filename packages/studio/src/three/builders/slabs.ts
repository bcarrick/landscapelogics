// Builders for flat-shape objects: hardscapes, planters, custom shapes, kitchen islands.
import * as THREE from 'three';
import type { CustomObj, HardscapeObj, KitchenObj, PlanterObj, Vec2 } from '../../model/types';
import type { SiteModel } from '../../model/site';
import { prepared, kitchenFootprint } from '../../model/site';
import type { TerrainField } from '../../terrain/terrain';
import { splitSegmentOnGrid } from '../../geom/triangulate';
import { Geo, Multi, sideBand, topFace, type HeightFn, beam } from './geo';
import { boolean, clipPolylines, offsetShape, type ExPoly, exRings } from '../../geom/clip';
import { colorMat, materials, uvScale } from '../materials';
import { tessellate, tessellateWithSeg, boundsOf, pathCentroid } from '../../geom/path';
import { buildRailing } from './fence';
import { roadOutline, roadMarkings } from '../../model/road';
import { createWaterMaterial, createCausticsMaterial, createWaterfallMaterial } from '../effects';

function exTop(multi: Multi, ex: ExPoly[], h: number | HeightFn, ref: HardscapeObj['surface'], terrain?: TerrainField) {
  const g = multi.mat(ref);
  for (const e of ex) topFace(g, e.outer, e.holes, h, ref, terrain ?? 0);
}

function exSides(multi: Multi, ex: ExPoly[], top: number | HeightFn, bottom: number | HeightFn, ref: HardscapeObj['surface'], innerOnly = false, terrain?: TerrainField) {
  const g = multi.mat(ref);
  for (const e of ex) {
    if (!innerOnly) sideBand(g, e.outer, top, bottom, ref, true, false, terrain);
    for (const h of e.holes) sideBand(g, h, top, bottom, ref, true, false, terrain);
  }
}

export function buildHardscape(o: HardscapeObj, site: SiteModel): THREE.Group {
  if (o.water || o.kind === 'pool' || o.kind === 'spa' || o.kind === 'pond' || o.kind === 'stream') {
    return buildWaterFeature(o, site);
  }
  const pr = prepared(o);
  const multi = new Multi();
  const t = site.terrain;
  const follow = o.followTerrain;
  const top: HeightFn = (x, y) => site.hardscapeTopAt(o, x, y);
  const levelTop = follow ? 0 : site.hardscapeTop(o);
  const T: number | HeightFn = follow ? top : levelTop;
  const bottom: HeightFn = (x, y) => Math.min(t.heightAt(x, y), follow ? top(x, y) : levelTop) - 0.12;
  const sideRef = o.sides ?? o.surface;
  const base: ExPoly[] = [{ outer: pr.outer, holes: pr.holes }];

  const conform = follow ? t : undefined;
  let surface = base;
  if (o.coping.enabled && o.coping.width > 0.005) {
    const inner = offsetShape(pr.outer, pr.holes, -o.coping.width);
    const outerC = o.coping.lip > 0.001 ? offsetShape(pr.outer, pr.holes, o.coping.lip) : base;
    const band = boolean(exRings(outerC), exRings(inner), 'difference');
    const raise = o.coping.raise;
    const cTop: number | HeightFn = follow ? (x, y) => top(x, y) + raise : levelTop + raise;
    const cg = multi.mat(o.coping.material);
    for (const e of band) topFace(cg, e.outer, e.holes, cTop, o.coping.material, conform ?? 0);
    // outside face of coping (down to terrain), inside face down to surface
    const lipThick = 0.05;
    for (const e of outerC) {
      sideBand(cg, e.outer, cTop, follow ? (x: number, y: number) => top(x, y) + raise - lipThick : levelTop + raise - lipThick, o.coping.material, true, false, conform);
      for (const h of e.holes)
        sideBand(cg, h, cTop, typeof cTop === 'number' ? cTop - lipThick : (x: number, y: number) => top(x, y) + raise - lipThick, o.coping.material, true, false, conform);
    }
    if (o.coping.lip > 0.001) {
      // underside of the lip
      const ug = multi.mat(o.coping.material);
      for (const e of boolean(exRings(outerC), exRings(base), 'difference'))
        topFace(ug, e.outer, e.holes, follow ? (x: number, y: number) => top(x, y) + raise - lipThick : levelTop + raise - lipThick, o.coping.material, conform ?? 0, true);
    }
    if (raise > 0.003) exSides(multi, inner, cTop, T, o.coping.material, false, conform);
    surface = inner;
  }
  exTop(multi, surface, T, o.surface, conform);
  // slab sides from top down below terrain
  exSides(multi, base, T, bottom, sideRef, false, t);

  // concrete score lines
  const lines: Vec2[][] = o.scoring.lines.map((l) => [l.a, l.b]);
  if (o.scoring.grid > 0.3) {
    const b = boundsOf(pr.outer);
    const cx = (b.minX + b.maxX) / 2,
      cy = (b.minY + b.maxY) / 2;
    const R = Math.hypot(b.maxX - b.minX, b.maxY - b.minY) / 2 + 1;
    const a = (o.scoring.gridAngle * Math.PI) / 180;
    const ux = Math.cos(a),
      uy = Math.sin(a);
    for (let k = -Math.ceil(R / o.scoring.grid); k <= Math.ceil(R / o.scoring.grid); k++) {
      const off = k * o.scoring.grid;
      lines.push([
        { x: cx - uy * off - ux * R, y: cy + ux * off - uy * R },
        { x: cx - uy * off + ux * R, y: cy + ux * off + uy * R },
      ]);
      lines.push([
        { x: cx + ux * off + uy * R, y: cy + uy * off - ux * R },
        { x: cx + ux * off - uy * R, y: cy + uy * off + ux * R },
      ]);
    }
  }
  if (lines.length) {
    const clipped = clipPolylines(lines, exRings(surface), true);
    const g = multi.geo(colorMat('#5b5650', 0.95, 0, { polygonOffset: true, polygonOffsetFactor: -1, polygonOffsetUnits: -1 }), 'score');
    const w = 0.012;
    for (const l of clipped) {
      for (let i = 0; i < l.length - 1; i++) {
        const a = l[i],
          b = l[i + 1];
        const L = Math.hypot(b.x - a.x, b.y - a.y);
        if (L < 0.01) continue;
        const pts = follow ? splitSegmentOnGrid(a, b, t.grid) : [a, b];
        const nx = (-(b.y - a.y) / L) * w,
          ny = ((b.x - a.x) / L) * w;
        for (let s = 0; s < pts.length - 1; s++) {
          const p = pts[s];
          const q = pts[s + 1];
          const hp = (follow ? top(p.x, p.y) : levelTop) + 0.003;
          const hq = (follow ? top(q.x, q.y) : levelTop) + 0.003;
          const i0 = g.vert(p.x - nx, hp, p.y - ny);
          const i1 = g.vert(q.x - nx, hq, q.y - ny);
          const i2 = g.vert(q.x + nx, hq, q.y + ny);
          const i3 = g.vert(p.x + nx, hp, p.y + ny);
          g.quad(i0, i1, i2, i3);
        }
      }
    }
  }

  // Roads, as Landscape Logics for Mac builds them (SceneRoad.swift): a curb and sidewalk band around the paved area
  // (raised 14 cm with a curb, 3 cm without) and the lane stripes just above the asphalt.
  if (o.road) {
    const r = o.road;
    const surf = (x: number, y: number) => (follow ? top(x, y) : levelTop);
    if (r.sidewalk > 0 || r.curb) {
      const raise = r.curb ? 0.14 : 0.03;
      const walkRef = { id: 'concrete-broom' };
      const band = boolean(exRings(roadOutline(r, Math.max(r.curb ? 0.14 : 0, r.sidewalk))), exRings(base), 'difference');
      const wTop = (x: number, y: number) => surf(x, y) + raise;
      exTop(multi, band, wTop, walkRef, conform);
      exSides(multi, band, wTop, surf, walkRef, false, conform);
    }
    const stripes = boolean(roadMarkings(r), exRings(base), 'intersection');
    if (stripes.length) exTop(multi, stripes, (x: number, y: number) => surf(x, y) + 0.006, { id: 'concrete-smooth', tint: '#f1de85' }, conform);
  }

  const group = multi.toGroup('hardscape');
  if (o.railing.enabled) {
    const rTop = (x: number, y: number) => (follow ? top(x, y) : levelTop) + (o.coping.enabled ? o.coping.raise : 0);
    const rail = buildRailing(offsetRingSafe(pr.outer, -0.08), true, rTop, o.railing.height, o.railing.style, o.railing.color, []);
    group.add(rail);
  }
  return group;
}

function offsetRingSafe(ring: Vec2[], d: number): Vec2[] {
  const ex = offsetShape(ring, [], d);
  return ex.length ? ex[0].outer : ring;
}

function buildWaterFeature(o: HardscapeObj, site: SiteModel): THREE.Group {
  const pr = prepared(o);
  const multi = new Multi();
  const t = site.terrain;
  const follow = o.followTerrain;
  const top: HeightFn = (x, y) => site.hardscapeTopAt(o, x, y);
  const levelTop = follow ? 0 : site.hardscapeTop(o);
  const T: number | HeightFn = follow ? top : levelTop;
  const rimAt: HeightFn = (x, y) => (follow ? top(x, y) : levelTop);
  const base: ExPoly[] = [{ outer: pr.outer, holes: pr.holes }];

  const wf = o.water ?? {
    kind: (o.kind === 'pool' || o.kind === 'spa' || o.kind === 'pond' || o.kind === 'stream' ? o.kind : 'pool') as 'pool' | 'spa' | 'pond' | 'stream',
    depth: o.kind === 'pool' ? 1.5 : o.kind === 'spa' ? 0.9 : o.kind === 'pond' ? 0.75 : 0.35,
  };
  const depth = Math.max(0.2, wf.depth || 1.2);
  const waterDrop = Math.min(depth * 0.6, Math.max(0.04, wf.waterLevel ?? 0.14));
  const linerRef = wf.liner ?? o.surface;
  const sideRef = o.sides ?? (o.coping.enabled ? o.coping.material : o.surface);

  const conform = follow ? t : undefined;
  let basin = base;
  if (o.coping.enabled && o.coping.width > 0.005) {
    const inner = offsetShape(pr.outer, pr.holes, -o.coping.width);
    const outerC = o.coping.lip > 0.001 ? offsetShape(pr.outer, pr.holes, o.coping.lip) : base;
    const band = boolean(exRings(outerC), exRings(inner), 'difference');
    const raise = o.coping.raise;
    const cTop: HeightFn = (x, y) => rimAt(x, y) + raise;
    const lipThick = 0.055;
    const cg = multi.mat(o.coping.material);
    for (const e of band) topFace(cg, e.outer, e.holes, cTop, o.coping.material, conform ?? 0);
    for (const e of outerC) {
      sideBand(cg, e.outer, cTop, (x, y) => rimAt(x, y) + raise - lipThick, o.coping.material, true, false, conform);
      for (const h of e.holes) sideBand(cg, h, cTop, (x, y) => rimAt(x, y) + raise - lipThick, o.coping.material, true, false, conform);
    }
    if (raise > 0.003) exSides(multi, inner, cTop, T, o.coping.material, false, conform);
    if (inner.length) basin = inner;
  }

  // Outer raised shell walls (e.g. raised spa or above-grade pool) down below terrain
  const outerBottom: HeightFn = (x, y) => Math.min(t.heightAt(x, y), rimAt(x, y)) - 0.15;
  exSides(multi, base, T, outerBottom, sideRef, false, t);

  // Excavated basin floor & inner liner walls
  const floorAt: HeightFn = (x, y) => rimAt(x, y) - depth;
  const linerG = multi.mat(linerRef);
  for (const e of basin) {
    topFace(linerG, e.outer, e.holes, floorAt, linerRef, conform ?? 0);
    sideBand(linerG, e.outer, rimAt, floorAt, linerRef, true, true, conform);
    for (const h of e.holes) sideBand(linerG, h, rimAt, floorAt, linerRef, true, true, conform);
  }

  // Animated translucent reflective water surface (procedural ripples, Fresnel sky reflection, sun sparkle)
  const waterY: HeightFn = (x, y) => rimAt(x, y) - waterDrop;
  const waterHex = wf.waterColor ?? (wf.kind === 'pond' || wf.kind === 'stream' ? '#246664' : '#1f9ad4');
  const waterMat = createWaterMaterial(waterHex, wf.kind);
  const waterG = multi.geo(waterMat, 'water-surface');
  for (const e of basin) {
    topFace(waterG, e.outer, e.holes, waterY, linerRef, conform ?? 0);
  }

  // Animated shimmering underwater caustics on pool/spa/pond floor
  if (wf.kind !== 'stream') {
    const causticsMat = createCausticsMaterial(wf.lightColor ?? waterHex);
    const causticsG = multi.geo(causticsMat, 'water-caustics');
    const causticsY: HeightFn = (x, y) => floorAt(x, y) + 0.012;
    for (const e of basin) {
      topFace(causticsG, e.outer, e.holes, causticsY, linerRef, conform ?? 0);
    }
  }

  // Built-in entry stairs along stairsEdge
  const ring = basin[0]?.outer ?? pr.outer;
  if (wf.stairs && ring.length >= 3) {
    const idx = Math.max(0, Math.min(ring.length - 1, wf.stairsEdge ?? 0));
    const a = ring[idx];
    const b = ring[(idx + 1) % ring.length];
    const dx = b.x - a.x;
    const dy = b.y - a.y;
    const L = Math.hypot(dx, dy);
    if (L > 0.6) {
      const ux = dx / L;
      const uy = dy / L;
      // inward normal for CCW ring
      const ix = -uy;
      const iy = ux;
      const stairW = Math.min(L * 0.65, 2.2);
      const midX = (a.x + b.x) / 2;
      const midY = (a.y + b.y) / 2;
      const steps = 3;
      const stepTread = 0.34;
      const stepDrop = Math.min(depth * 0.75, 0.9) / steps;
      const baseRim = rimAt(midX, midY);
      for (let s = 0; s < steps; s++) {
        const d0 = s * stepTread;
        const d1 = (s + 1) * stepTread;
        const sTop = baseRim - waterDrop - 0.12 - s * stepDrop;
        const sBot = baseRim - depth;
        const rect: Vec2[] = [
          { x: midX - (ux * stairW) / 2 + ix * d0, y: midY - (uy * stairW) / 2 + iy * d0 },
          { x: midX + (ux * stairW) / 2 + ix * d0, y: midY + (uy * stairW) / 2 + iy * d0 },
          { x: midX + (ux * stairW) / 2 + ix * d1, y: midY + (uy * stairW) / 2 + iy * d1 },
          { x: midX - (ux * stairW) / 2 + ix * d1, y: midY - (uy * stairW) / 2 + iy * d1 },
        ];
        topFace(linerG, rect, [], sTop, linerRef);
        sideBand(linerG, rect, sTop, sBot, linerRef);
      }
    }
  }

  // Spillover weir & waterfall sheet
  if (wf.spillover && ring.length >= 3) {
    const idx = Math.max(0, Math.min(ring.length - 1, wf.spilloverEdge ?? 0));
    const a = ring[idx];
    const b = ring[(idx + 1) % ring.length];
    const dx = b.x - a.x;
    const dy = b.y - a.y;
    const L = Math.hypot(dx, dy);
    if (L > 0.4) {
      const ux = dx / L;
      const uy = dy / L;
      const ox = uy;
      const oy = -ux;
      const weirW = Math.min(L * 0.5, 1.2);
      const midX = (a.x + b.x) / 2;
      const midY = (a.y + b.y) / 2;
      const rH = rimAt(midX, midY);
      const fallH = Math.max(0.25, rH - t.heightAt(midX + ox * 0.4, midY + oy * 0.4));
      const sheetMat = createWaterfallMaterial();
      const sg = multi.geo(sheetMat, 'spillover');
      const lipOut = (o.coping.enabled ? o.coping.width + o.coping.lip : 0.15) + 0.05;
      const p0 = { x: midX - (ux * weirW) / 2 + ox * lipOut, y: midY - (uy * weirW) / 2 + oy * lipOut };
      const p1 = { x: midX + (ux * weirW) / 2 + ox * lipOut, y: midY + (uy * weirW) / 2 + oy * lipOut };
      const i0 = sg.vert(p0.x, rH - waterDrop + 0.02, p0.y, 0, 1);
      const i1 = sg.vert(p1.x, rH - waterDrop + 0.02, p1.y, 1, 1);
      const i2 = sg.vert(p1.x + ox * 0.14, rH - fallH, p1.y + oy * 0.14, 1, 0);
      const i3 = sg.vert(p0.x + ox * 0.14, rH - fallH, p0.y + oy * 0.14, 0, 0);
      sg.quad(i0, i1, i2, i3);
    }
  }

  const group = multi.toGroup('hardscape');

  // Underwater lights / spa jets
  const underwaterLights: { pos: THREE.Vector3; color: string }[] = [];
  if ((wf.lighting || wf.jets) && ring.length >= 3) {
    const lightColor = wf.lightColor ?? '#5ee0ff';
    const lightMat = new THREE.MeshStandardMaterial({
      color: new THREE.Color(lightColor),
      emissive: new THREE.Color(lightColor),
      emissiveIntensity: 2.0,
      roughness: 0.2,
    });
    const jetMat = colorMat('#c8cfd6', 0.35, 0.7);
    const step = Math.max(1, Math.floor(ring.length / 4));
    for (let i = 0; i < ring.length; i += step) {
      const a = ring[i];
      const b = ring[(i + 1) % ring.length];
      const mx = (a.x + b.x) / 2;
      const my = (a.y + b.y) / 2;
      const rH = rimAt(mx, my);
      if (wf.lighting) {
        const ly = rH - Math.min(depth * 0.5, 0.55);
        const lamp = new THREE.Mesh(new THREE.SphereGeometry(0.08, 10, 8), lightMat);
        lamp.position.set(mx, ly, -my);
        lamp.userData.glow = true;
        group.add(lamp);
        underwaterLights.push({ pos: new THREE.Vector3(mx, ly + 0.18, -my), color: lightColor });
      }
      if (wf.jets) {
        const jet = new THREE.Mesh(new THREE.SphereGeometry(0.04, 8, 6), jetMat);
        jet.position.set(mx, rH - waterDrop - 0.18, -my);
        group.add(jet);
      }
    }
  }
  if (underwaterLights.length) group.userData.underwaterLights = underwaterLights;

  return group;
}

export function buildPlanter(o: PlanterObj, site: SiteModel): THREE.Group {
  const pr = prepared(o);
  const multi = new Multi();
  const t = site.terrain;
  const base: ExPoly[] = [{ outer: pr.outer, holes: pr.holes }];
  const inner = offsetShape(pr.outer, pr.holes, -o.wallThickness);
  const groundAt: HeightFn = (x, y) => t.heightAt(x, y);
  if (o.height >= 0) {
    const conform = o.followTerrain ? t : undefined;
    const top: number | HeightFn = o.followTerrain ? (x, y) => site.planterTopAt(o, x, y) : site.planterTop(o);
    const topFn: HeightFn = typeof top === 'number' ? () => top : top;
    const ring = boolean(exRings(base), exRings(inner), 'difference');
    const wallG = multi.mat(o.wall);
    let wallTop: number | HeightFn = top;
    if (o.cap.enabled) {
      const capOuter = offsetShape(pr.outer, pr.holes, o.cap.overhang);
      const capInner = offsetShape(pr.outer, pr.holes, -o.wallThickness - o.cap.overhang);
      const capRing = boolean(exRings(capOuter), exRings(capInner), 'difference');
      const capT = 0.05;
      const cTop: HeightFn = (x, y) => topFn(x, y);
      const cBot: HeightFn = (x, y) => topFn(x, y) - capT;
      const cg = multi.mat(o.cap.material);
      for (const e of capRing) {
        topFace(cg, e.outer, e.holes, cTop, o.cap.material, conform ?? 0);
        topFace(cg, e.outer, e.holes, cBot, o.cap.material, conform ?? 0, true);
        sideBand(cg, e.outer, cTop, cBot, o.cap.material, true, false, conform);
        for (const h of e.holes) sideBand(cg, h, cTop, cBot, o.cap.material, true, false, conform);
      }
      wallTop = (x: number, y: number) => topFn(x, y) - capT;
    } else {
      for (const e of ring) topFace(wallG, e.outer, e.holes, top, o.wall, conform ?? 0);
    }
    const bottom: HeightFn = (x, y) => groundAt(x, y) - 0.15;
    for (const e of base) {
      sideBand(wallG, e.outer, wallTop, bottom, o.wall, true, false, t);
      for (const h of e.holes) sideBand(wallG, h, wallTop, bottom, o.wall, true, false, t);
    }
    // inner faces of walls down to the fill
    const fillTop: HeightFn = (x, y) => topFn(x, y) - o.fillDepth;
    for (const e of inner) {
      sideBand(wallG, e.outer, wallTop, fillTop, o.wall, true, true, conform);
      for (const h of e.holes) sideBand(wallG, h, wallTop, fillTop, o.wall, true, true, conform);
    }
    const fg = multi.mat(o.fill);
    for (const e of inner) topFace(fg, e.outer, e.holes, fillTop, o.fill, conform ?? 0);
  } else {
    // sunken planter: terrain is carved; build inner walls + fill at the bottom
    const ref = o.followTerrain ? site.terrain.baseAt(pr.centroid.x, pr.centroid.y) : site.planterTop(o) - o.height;
    const bottomLevel = ref + o.height;
    const wallG = multi.mat(o.wall);
    for (const e of base) {
      sideBand(wallG, e.outer, (x, y) => Math.max(groundAt(x, y), bottomLevel) + 0.0, bottomLevel - 0.01, o.wall, true, true, t);
    }
    const fg = multi.mat(o.fill);
    for (const e of base) topFace(fg, e.outer, e.holes, bottomLevel + 0.01, o.fill);
  }
  if (o.curb.enabled) {
    const c = o.curb;
    const ringIn = c.inside ? offsetShape(pr.outer, pr.holes, -c.width) : base;
    const ringOut = c.inside ? base : offsetShape(pr.outer, pr.holes, c.width);
    const band = boolean(exRings(ringOut), exRings(ringIn), 'difference');
    const cg = multi.mat(c.material);
    const cTop: HeightFn = (x, y) => groundAt(x, y) + c.height;
    const cBot: HeightFn = (x, y) => groundAt(x, y) - c.sunken;
    for (const e of band) {
      topFace(cg, e.outer, e.holes, cTop, c.material, t);
      sideBand(cg, e.outer, cTop, cBot, c.material, true, false, t);
      for (const h of e.holes) sideBand(cg, h, cTop, cBot, c.material, true, false, t);
    }
  }
  return multi.toGroup('planter');
}

export function buildCustom(o: CustomObj, site: SiteModel): THREE.Group {
  const pr = prepared(o);
  const base = site.customBase(o);
  const c = pr.centroid;
  const multi = new Multi();
  const local = (pts: Vec2[]) => pts.map((p) => ({ x: p.x - c.x, y: p.y - c.y }));
  const outer = local(pr.outer);
  const holes = pr.holes.map(local);
  const hasPointH = o.pointHeights.length === o.points.length && o.pointHeights.some((h) => Math.abs(h) > 1e-4);
  const mat = o.material;
  const sideMat = o.sideMaterial ?? o.material;
  if (!hasPointH && o.edge.profile !== 'square' && o.edge.size > 0.002 && o.height > o.edge.size * 2.2) {
    // Bevel/bullnose via ExtrudeGeometry
    const shape = new THREE.Shape(outer.map((p) => new THREE.Vector2(p.x, p.y)));
    for (const h of holes) shape.holes.push(new THREE.Path(h.map((p) => new THREE.Vector2(p.x, p.y))));
    const bs = Math.min(o.edge.size, o.height / 2.5);
    const geo = new THREE.ExtrudeGeometry(shape, {
      depth: o.height - bs * 2,
      bevelEnabled: true,
      bevelThickness: bs,
      bevelSize: bs * 0.98,
      bevelOffset: -bs,
      bevelSegments: o.edge.profile === 'bullnose' ? 4 : 1,
      curveSegments: 12,
    });
    geo.translate(0, 0, bs);
    // extrude is along +Z: rotate so +Z -> up, and plan y -> -z
    geo.rotateX(-Math.PI / 2);
    const s = uvScale(mat);
    const uv = geo.getAttribute('uv');
    for (let i = 0; i < uv.count; i++) uv.setXY(i, uv.getX(i) * s, uv.getY(i) * s);
    const mesh = new THREE.Mesh(geo, materials.get(mat));
    mesh.castShadow = mesh.receiveShadow = true;
    const g = new THREE.Group();
    g.add(mesh);
    return finishCustom(g, o, c, base);
  }
  let topH: number | HeightFn = o.height;
  if (hasPointH) {
    // interpolate per-vertex heights along segments
    const { pts, seg } = tessellateWithSeg(o.points, true);
    const lp = pts.map((p) => ({ x: p.x - c.x, y: p.y - c.y }));
    const heights = pts.map((p, i) => {
      const s = seg[i];
      const a = o.points[s],
        b = o.points[(s + 1) % o.points.length];
      const L = Math.hypot(b.x - a.x, b.y - a.y) || 1;
      const f = Math.hypot(p.x - a.x, p.y - a.y) / L;
      return o.height + o.pointHeights[s] * (1 - f) + o.pointHeights[(s + 1) % o.points.length] * f;
    });
    // inverse distance interpolation for interior points
    topH = (x, y) => {
      let ws = 0,
        hs = 0;
      for (let i = 0; i < lp.length; i++) {
        const d = Math.hypot(x - lp[i].x, y - lp[i].y);
        if (d < 1e-5) return heights[i];
        const w = 1 / (d * d);
        ws += w;
        hs += w * heights[i];
      }
      return hs / ws;
    };
  }
  const g = multi.mat(mat);
  topFace(g, outer, holes, topH, mat, hasPointH ? 0.5 : 0);
  topFace(g, outer, holes, 0, mat, hasPointH ? 0.5 : 0, true);
  const sg = multi.mat(sideMat);
  sideBand(sg, outer, topH, 0, sideMat);
  for (const h of holes) sideBand(sg, h, topH, 0, sideMat);
  return finishCustom(multi.toGroup('custom'), o, c, base);
}

function finishCustom(inner: THREE.Group, o: CustomObj, c: Vec2, base: number): THREE.Group {
  const pivot = new THREE.Group();
  pivot.add(inner);
  pivot.position.set(c.x, base, -c.y);
  pivot.rotation.order = 'YXZ';
  pivot.rotation.x = (o.tilt.x * Math.PI) / 180;
  pivot.rotation.z = -(o.tilt.y * Math.PI) / 180;
  if (o.fire) {
    pivot.userData.fire = { pos: [0, o.height, 0], radius: 0.35, height: 0.5 };
  }
  const g = new THREE.Group();
  g.add(pivot);
  return g;
}

export function buildKitchen(o: KitchenObj, site: SiteModel): THREE.Group {
  const fp = kitchenFootprint(o);
  const multi = new Multi();
  if (!fp) return multi.toGroup('kitchen');
  const base = site.kitchenBase(o);
  const counterBottom = base + o.height - o.counterThickness;
  const bg = multi.mat(o.base);
  const inset = offsetShape(fp.outer, [], -0.0);
  for (const e of inset) {
    sideBand(bg, e.outer, counterBottom, base - 0.05, o.base);
  }
  // countertop
  const ct = offsetShape(fp.outer, [], o.overhang);
  const cg = multi.mat(o.counter);
  for (const e of ct) {
    topFace(cg, e.outer, e.holes, base + o.height, o.counter);
    topFace(cg, e.outer, e.holes, counterBottom, o.counter, 0, true);
    sideBand(cg, e.outer, base + o.height, counterBottom, o.counter);
  }
  if (o.bar.enabled) {
    // raised bar along the front: offset the back line by depth .. depth + bar depth
    const pts = tessellate(o.points, false);
    const sgn = o.side === 'right' ? -1 : 1;
    const off = (d: number) =>
      pts.map((p, i) => {
        const a = pts[Math.max(0, i - 1)],
          b = pts[Math.min(pts.length - 1, i + 1)];
        const dx = b.x - a.x,
          dy = b.y - a.y;
        const l = Math.hypot(dx, dy) || 1;
        return { x: p.x + (-dy / l) * d * sgn, y: p.y + (dx / l) * d * sgn };
      });
    const wallA = off(o.depth - 0.15),
      wallB = off(o.depth);
    const ring = [...wallA, ...wallB.reverse()];
    const wg = multi.mat(o.base);
    sideBand(wg, ring, base + o.bar.height - o.counterThickness, base + o.height, o.base);
    topFace(wg, ring, [], base + o.bar.height - o.counterThickness, o.base);
    const barA = off(o.depth - 0.18),
      barB = off(o.depth + o.bar.depth);
    const bring = [...barA, ...barB.reverse()];
    topFace(cg, bring, [], base + o.bar.height, o.counter);
    topFace(cg, bring, [], base + o.bar.height - o.counterThickness, o.counter, 0, true);
    sideBand(cg, bring, base + o.bar.height, base + o.bar.height - o.counterThickness, o.counter);
  }
  return multi.toGroup('kitchen');
}

export { beam };
