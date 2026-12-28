// SiteModel: resolves object elevations against the terrain, builds terrain grading modifiers,
// and answers "what surface is under this point" queries for placing plants and objects.
import type {
  AnyObject,
  DeckObj,
  HardscapeObj,
  HouseObj,
  KitchenObj,
  PergolaObj,
  PlanterObj,
  CustomObj,
  Project,
  StairsObj,
  Vec2,
  WallObj,
  PathPoint,
} from './types';
import { computeTerrain, TerrainField, type TerrainModifier, type Backfill, type TerrainInputs } from '../terrain/terrain';
import { boundsOf, centroid, pointInPolygon, tessellate, polyArea, type Bounds, pathCentroid } from '../geom/path';
import { offsetPolygons } from '../geom/clip';

export interface Prepared {
  outer: Vec2[];
  holes: Vec2[][];
  bounds: Bounds;
  centroid: Vec2;
}

const prepCache = new WeakMap<object, Prepared>();

export function prepareShape(points: PathPoint[], holes: PathPoint[][] = []): Prepared {
  let outer = tessellate(points, true);
  if (polyArea(outer) < 0) outer = outer.reverse();
  const hs = holes.filter((h) => h.length >= 3).map((h) => {
    let r = tessellate(h, true);
    if (polyArea(r) > 0) r = r.reverse();
    return r;
  });
  return { outer, holes: hs, bounds: boundsOf(outer), centroid: centroid(outer) };
}

export function prepared(o: { points: PathPoint[]; holes?: PathPoint[][] }): Prepared {
  let p = prepCache.get(o);
  if (!p) {
    p = prepareShape(o.points, o.holes ?? []);
    prepCache.set(o, p);
  }
  return p;
}

function inShape(p: Vec2, pr: Prepared): boolean {
  if (p.x < pr.bounds.minX || p.x > pr.bounds.maxX || p.y < pr.bounds.minY || p.y > pr.bounds.maxY) return false;
  if (!pointInPolygon(p, pr.outer)) return false;
  for (const h of pr.holes) if (pointInPolygon(p, h)) return false;
  return true;
}

const TERRAIN_TYPES = new Set(['house', 'hardscape', 'deck', 'planter', 'terrainLine', 'terrainPoint', 'wall']);

function isWaterHardscape(o: HardscapeObj): boolean {
  return !!o.water || o.kind === 'pool' || o.kind === 'spa' || o.kind === 'pond' || o.kind === 'stream';
}

function affectsTerrain(o: AnyObject): boolean {
  if (!TERRAIN_TYPES.has(o.type)) return false;
  if (o.type === 'house') return !o.roofOnly;
  if (o.type === 'wall') return o.kind === 'retaining' && o.retain.backfill;
  if (o.type === 'hardscape') return !o.followTerrain || isWaterHardscape(o);
  if (o.type === 'planter') return o.height < 0 || !o.followTerrain;
  return true;
}

export class SiteModel {
  readonly project: Project;
  readonly terrain: TerrainField;
  /** references used to decide whether the terrain must be recomputed */
  readonly terrainKey: unknown[];

  constructor(project: Project, prev?: SiteModel | null) {
    this.project = project;
    const key: unknown[] = [project.terrain, project.site];
    for (const o of project.objects) if (affectsTerrain(o) && !o.hidden) key.push(o);
    this.terrainKey = key;
    if (prev && prev.terrainKey.length === key.length && prev.terrainKey.every((k, i) => k === key[i])) {
      this.terrain = prev.terrain;
    } else {
      this.terrain = computeTerrain(project, (field) => buildModifiers(project, field));
    }
  }

  /** Reference ground elevation for relative-mode objects (existing grade at the centroid). */
  ref(o: { points: PathPoint[]; holes?: PathPoint[][]; elevationMode?: string }): number {
    if (o.elevationMode === 'absolute') return 0;
    const c = prepared(o).centroid;
    return this.terrain.baseAt(c.x, c.y);
  }

  hardscapeTop(o: HardscapeObj): number {
    return this.ref(o) + o.height;
  }
  hardscapeTopAt(o: HardscapeObj, x: number, y: number): number {
    if (o.followTerrain) return this.terrain.heightAt(x, y) + Math.max(0.012, o.height);
    return this.hardscapeTop(o);
  }
  deckTop(o: DeckObj): number {
    return this.ref(o) + o.height;
  }
  planterTop(o: PlanterObj): number {
    return this.ref(o) + o.height;
  }
  planterTopAt(o: PlanterObj, x: number, y: number): number {
    if (o.followTerrain && o.height >= 0) return this.terrain.heightAt(x, y) + o.height;
    return this.planterTop(o);
  }
  customBase(o: CustomObj): number {
    return this.ref(o) + o.elevation;
  }
  houseGround(o: HouseObj): number {
    return this.ref({ points: o.points });
  }
  houseFloor(o: HouseObj): number {
    return this.houseGround(o) + o.floorHeight;
  }
  pergolaBase(o: PergolaObj): number {
    return this.ref(o) + o.baseElevation;
  }
  kitchenBase(o: KitchenObj): number {
    if (o.elevationMode === 'absolute') return o.baseElevation;
    const c = pathCentroid(o.points, false);
    return this.surfaceAt(c.x, c.y, o.id).h + o.baseElevation;
  }
  stairsTop(o: StairsObj): number {
    if (o.elevationMode === 'absolute') return o.topElevation;
    return this.terrain.baseAt(o.x, o.y) + o.topElevation;
  }
  wallBaseAt(o: WallObj, x: number, y: number): number {
    if (o.follow === 'level') {
      if (o.elevationMode === 'absolute') return o.baseElevation;
      const c = pathCentroid(o.points, o.closed);
      return this.terrain.baseAt(c.x, c.y) + o.baseElevation;
    }
    // A backfilled retaining wall raises the ground on its high side right up to its own line, so reading the
    // final grade there would lift the wall by its own backfill and float it off the low side. It stands on the
    // grade as it was before its backfill.
    if (o.kind === 'retaining' && o.retain.backfill) return this.terrain.baseAt(x, y) + o.baseElevation;
    return this.terrain.heightAt(x, y) + o.baseElevation;
  }

  /**
   * Highest walkable surface at a plan point (terrain, hardscapes, decks, planter soil, custom
   * shapes, kitchen counters).
   */
  surfaceAt(x: number, y: number, excludeId?: string, includeCounters = true): { h: number; id: string | null } {
    let best = this.terrain.heightAt(x, y);
    let id: string | null = null;
    const p = { x, y };
    for (const o of this.project.objects) {
      if (o.hidden || o.id === excludeId) continue;
      let top: number | null = null;
      switch (o.type) {
        case 'hardscape':
          if (inShape(p, prepared(o))) top = this.hardscapeTopAt(o, x, y) + (o.coping.enabled ? 0 : 0);
          break;
        case 'deck':
          if (inShape(p, prepared(o))) top = this.deckTop(o);
          break;
        case 'planter':
          if (inShape(p, prepared(o))) top = this.planterTopAt(o, x, y) - o.fillDepth;
          break;
        case 'custom':
          if (o.tilt.x === 0 && o.tilt.y === 0 && inShape(p, prepared(o))) top = this.customBase(o) + o.height;
          break;
        case 'house':
          if (inShape(p, prepared(o))) top = this.houseFloor(o);
          break;
        case 'kitchen':
          if (includeCounters) {
            const fp = kitchenFootprint(o);
            if (fp && inShape(p, fp)) top = this.kitchenBase(o) + o.height;
          }
          break;
      }
      if (top !== null && top > best - 1e-4) {
        best = top;
        id = o.id;
      }
    }
    return { h: best, id };
  }
}

const kitchenCache = new WeakMap<object, Prepared | null>();
export function kitchenFootprint(o: KitchenObj): Prepared | null {
  if (kitchenCache.has(o)) return kitchenCache.get(o)!;
  const pts = tessellate(o.points, false);
  let res: Prepared | null = null;
  if (pts.length >= 2) {
    // offset the back line toward the counter side by depth
    const sgn = o.side === 'right' ? -1 : 1;
    const left: Vec2[] = [];
    for (let i = 0; i < pts.length; i++) {
      const a = pts[Math.max(0, i - 1)],
        b = pts[Math.min(pts.length - 1, i + 1)];
      const dx = b.x - a.x,
        dy = b.y - a.y;
      const l = Math.hypot(dx, dy) || 1;
      left.push({ x: pts[i].x + (-dy / l) * o.depth * sgn, y: pts[i].y + (dx / l) * o.depth * sgn });
    }
    const ring = [...pts, ...left.reverse()];
    const ex = offsetPolygons([ring], 0.001);
    if (ex.length) {
      const r = ex[0].outer;
      res = { outer: r, holes: [], bounds: boundsOf(r), centroid: centroid(r) };
    }
  }
  kitchenCache.set(o, res);
  return res;
}

function buildModifiers(project: Project, field: TerrainField): TerrainInputs {
  const modifiers: TerrainModifier[] = [];
  const backfills: Backfill[] = [];
  const refOf = (o: { points: PathPoint[]; holes?: PathPoint[][]; elevationMode?: string }) => {
    if (o.elevationMode === 'absolute') return 0;
    const c = prepared(o).centroid;
    return field.baseAt(c.x, c.y);
  };
  const order = ['wall', 'house', 'deck', 'hardscape', 'planter'];
  const objs = project.objects.filter((o) => !o.hidden && affectsTerrain(o)).sort((a, b) => order.indexOf(a.type) - order.indexOf(b.type));
  for (const o of objs) {
    if (o.type === 'wall') {
      const pts = tessellate(o.points, o.closed);
      let minB = Infinity;
      for (const p of pts) minB = Math.min(minB, field.baseAt(p.x, p.y));
      // The same base the wall itself is built on (SiteModel.wallBaseAt), so the backfill meets the wall top.
      let base: number;
      if (o.follow !== 'level') base = minB + o.baseElevation;
      else if (o.elevationMode === 'absolute') base = o.baseElevation;
      else {
        const c = pathCentroid(o.points, o.closed);
        base = field.baseAt(c.x, c.y) + o.baseElevation;
      }
      const top = base + o.height;
      backfills.push({ pts, top: top - 0.05, side: o.retain.side, distance: o.retain.distance });
    } else if (o.type === 'house') {
      if (o.roofOnly) continue;
      const pr = prepared(o);
      const grown = offsetPolygons([pr.outer], 0.2);
      const floor = refOf({ points: o.points }) + o.floorHeight;
      const clearance = Math.min(0.15, Math.max(0, o.floorHeight * 0.5));
      // Only cut terrain that rises above the first-floor clearance; never excavate a valley below it.
      for (const g of grown) modifiers.push({ outer: g.outer, holes: [], level: floor - clearance, mode: 'cut', grade: 1.5 });
    } else if (o.type === 'deck') {
      const pr = prepared(o);
      const top = refOf(o) + o.height;
      modifiers.push({ outer: pr.outer, holes: [], level: top - 0.35, mode: 'cut', grade: 0.6 });
    } else if (o.type === 'hardscape') {
      const pr = prepared(o);
      const top = refOf(o) + o.height;
      if (isWaterHardscape(o)) {
        const depth = Math.max(0.25, o.water?.depth ?? (o.kind === 'pool' ? 1.5 : o.kind === 'spa' ? 0.9 : 0.7));
        const inner = o.coping.enabled && o.coping.width > 0.02 ? offsetPolygons([pr.outer], -o.coping.width) : [{ outer: pr.outer, holes: pr.holes }];
        for (const e of inner) {
          modifiers.push({ outer: e.outer, holes: e.holes, level: top - depth, mode: 'carve', grade: 0 });
        }
        if (!o.followTerrain && o.height <= 0.08) {
          modifiers.push({ outer: pr.outer, holes: inner.map((e) => e.outer), level: top - 0.03, mode: 'cutfill', grade: o.grade });
        }
      } else {
        const atGrade = o.height <= 0.08;
        modifiers.push({ outer: pr.outer, holes: pr.holes, level: top - 0.03, mode: atGrade ? 'cutfill' : 'cut', grade: o.grade });
      }
    } else if (o.type === 'planter') {
      const pr = prepared(o);
      if (o.height < 0) {
        const ref = o.followTerrain ? field.baseAt(pr.centroid.x, pr.centroid.y) : refOf(o);
        modifiers.push({ outer: pr.outer, holes: pr.holes, level: ref + o.height, mode: 'carve', grade: 0 });
      } else {
        modifiers.push({ outer: pr.outer, holes: [], level: refOf(o) - 0.02, mode: 'cut', grade: 0.4 });
      }
    }
  }
  return { modifiers, backfills };
}
