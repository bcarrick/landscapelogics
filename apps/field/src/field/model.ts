// WGS84 coordinates use [longitude, latitude]. Project and Blender coordinates use east/north meters.
import type { BuildingRecord, ParcelRecord } from '@landscapelogics/studio/gis/publicRecords';
import { pointInPolygon } from '@landscapelogics/studio/geom/path';
import { toLocal } from '@landscapelogics/studio/gis/gis';
import { FT } from '@landscapelogics/studio/lib/units';

export type Position = [number, number];
export type Bounds = [west: number, south: number, east: number, north: number];
export interface Fix { point: Position; accuracy: number; altitude: number | null; time: number }
export interface Orientation { heading: number | null; lookDown: number | null; reference: 'true' | 'magnetic' | null }
export interface Parcel { record: ParcelRecord; id: string; rings: Position[][] }
export const kinds = {
  bed: { name: 'Planting bed', color: '#c69154', shape: 'polygon' },
  lawn: { name: 'Lawn', color: '#95ce73', shape: 'polygon' },
  hardscape: { name: 'Hardscape', color: '#e2bf81', shape: 'polygon' },
  edge: { name: 'Measured edge', color: '#7edcea', shape: 'line' },
  tree: { name: 'Tree', color: '#75ce92', shape: 'point' },
  spigot: { name: 'Spigot', color: '#83ccff', shape: 'point' },
  utility: { name: 'Utility', color: '#ffc77d', shape: 'point' },
  slope: { name: 'Slope', color: '#ddaaff', shape: 'point' },
} as const;
export type ZoneKind = keyof typeof kinds;
export const tags = ['Drainage issue', 'Remove tree', 'Client wants patio', 'Sun/shade'] as const;
export type Tag = typeof tags[number];
export interface Zone {
  id: string; name: string; kind: ZoneKind; points: Position[];
  method: 'map' | 'gps'; tapeFeet?: number; tapeSqFt?: number; traceAccuracyM?: number;
}
export interface FieldPhoto extends Orientation {
  id: string; blob: Blob; created: number; fix: Fix | null; zoneId: string | null;
  parcelId: string | null; checkpointId: string | null; parcelMatch: 'gps' | 'visit' | null;
  fovDeg?: number;
}
export interface FieldNote {
  id: string; zoneId: string | null; created: number; text: string;
  audio?: Blob; transcription?: 'recorded' | 'transcribed';
  /** Walk and talk: the walk this stretch of talk was recorded in, and the photo taken at its end (what was said
   *  goes with that photo). Both missing on ordinary notes and memos. */
  walkId?: string | null; photoId?: string | null;
}
export interface Task { zoneId: string | null; tag: Tag; done: boolean }
export interface TerrainPatch {
  // South row first, measured ASL meters.
  bounds: Bounds; size: number; values: number[];
}
export interface RasterTile { id: string; bounds: Bounds; blob: Blob }
export interface JobPack {
  bounds: Bounds; tiles: RasterTile[]; imagery: string;
  buildings: BuildingRecord[] | null; terrain: TerrainPatch | null; savedAt?: number;
}
export interface Visit {
  id: string; created: number; updated: number; revision: number; syncedRevision?: number;
  title: string; target: Position; parcel?: Parcel;
  zones: Zone[]; photos: FieldPhoto[]; notes: FieldNote[]; tasks: Task[]; practice?: boolean;
  projectId?: string; projectName?: string;
}

export function newVisit(title: string, target: Position, parcel?: Parcel): Visit {
  const now = Date.now();
  return { id: crypto.randomUUID(), created: now, updated: now, revision: 1, title, target, parcel, zones: [], photos: [], notes: [], tasks: [] };
}

export const projectPoint = (origin: Position, p: Position) => toLocal(origin[1], origin[0], p[1], p[0]);
export const validPosition = (p: unknown): p is Position => Array.isArray(p) && p.length === 2 &&
  p.every(Number.isFinite) && Math.abs(p[0]) <= 180 && Math.abs(p[1]) < 85;
export const validBounds = (bounds: unknown): bounds is Bounds => Array.isArray(bounds) && bounds.length === 4 &&
  bounds.every(Number.isFinite) && bounds[0] >= -180 && bounds[2] <= 180 && bounds[1] >= -90 && bounds[3] <= 90 &&
  bounds[0] < bounds[2] && bounds[1] < bounds[3];
export const boundsContain = (outer: Bounds, inner: Bounds, epsilon = 1e-9) =>
  inner[0] >= outer[0] - epsilon && inner[1] >= outer[1] - epsilon &&
  inner[2] <= outer[2] + epsilon && inner[3] <= outer[3] + epsilon;
export const unionBounds = (a: Bounds, b: Bounds): Bounds =>
  [Math.min(a[0], b[0]), Math.min(a[1], b[1]), Math.max(a[2], b[2]), Math.max(a[3], b[3])];
/** True when the two boxes share more than an edge. */
export const boundsOverlap = (a: Bounds, b: Bounds) => a[0] < b[2] && b[0] < a[2] && a[1] < b[3] && b[1] < a[3];
/**
 * The job pack bounds widened to cover every tile with valid bounds. The NYS imagery service returns each tile's
 * extent stretched north and south (square in degrees, not on the ground), so tiles stick out past the box the pack
 * asked for. A pack's bounds are this union, so they always contain its tiles. Tiles with invalid bounds are left
 * out here and rejected by the package writer and checker. Field for Android (FieldPackBounds.java) and Field for
 * iOS (FieldPackBounds in FieldModels.swift) do the same.
 */
export function packBoundsWithTiles(bounds: Bounds, tiles: readonly { bounds: unknown }[]): Bounds {
  let out = bounds;
  for (const tile of tiles) if (validBounds(tile?.bounds) && !boundsContain(out, tile.bounds, 0)) out = unionBounds(out, tile.bounds);
  return out;
}
/** A pack with its bounds widened to its tiles. Returns the same object when nothing changes, so it is idempotent. */
export function withTileBounds<P extends { bounds: Bounds; tiles: readonly { bounds: unknown }[] }>(pack: P): P {
  if (!validBounds(pack.bounds) || !Array.isArray(pack.tiles)) return pack;
  const bounds = packBoundsWithTiles(pack.bounds, pack.tiles);
  return bounds === pack.bounds ? pack : { ...pack, bounds };
}
/** How far (degrees, about 0.1 m) saved tiles may fall short of the visit's bounds and still cover them. */
export const COVER_TOLERANCE = 1e-6;
/**
 * Saved tiles a new download of the pack can keep: those that still overlap the visit's bounds (the parcel may have
 * changed since). `covers` says whether all of them do and together they cover those bounds, so the download can
 * keep them and skip the imagery; otherwise it downloads the imagery again.
 */
export function reusableTiles<T extends { bounds: unknown }>(tiles: readonly T[] | undefined, bounds: Bounds) {
  const kept = (tiles ?? []).filter((tile) => validBounds(tile.bounds) && boundsOverlap(tile.bounds as Bounds, bounds));
  const covered = kept.length ? kept.map((tile) => tile.bounds as Bounds).reduce(unionBounds) : null;
  return { tiles: kept, covers: kept.length === (tiles?.length ?? 0) && !!covered && boundsContain(covered, bounds, COVER_TOLERANCE) };
}
export function openRing(points: Position[]): Position[] {
  const first = points[0], last = points.at(-1);
  return points.length > 1 && first[0] === last?.[0] && first[1] === last[1] ? points.slice(0, -1) : points;
}
export const closedRing = (points: Position[]) => [...openRing(points), points[0]];
const localPath = (points: Position[]) => points.map((p) => projectPoint(points[0], p));

export function distance(a: Position, b: Position) {
  const { x, y } = projectPoint(a, b);
  return Math.hypot(x, y);
}
export function dimensions(points: Position[], closed: boolean) {
  const path = localPath(openRing(points));
  let length = 0;
  let twiceArea = 0;
  for (let i = 0; i < path.length; i++) {
    const a = path[i], b = path[(i + 1) % path.length];
    if (closed || i < path.length - 1) length += Math.hypot(b.x - a.x, b.y - a.y);
    if (closed) twiceArea += a.x * b.y - a.y * b.x;
  }
  return { feet: length / FT, sqFt: Math.abs(twiceArea) / (2 * FT * FT) };
}
export function selfIntersects(points: Position[]) {
  const xy = localPath(openRing(points));
  function turn(a: typeof xy[number], b: typeof a, c: typeof a) {
    const cross = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
    return Math.abs(cross) < 1e-8 ? 0 : Math.sign(cross);
  }
  function on(a: typeof xy[number], b: typeof a, c: typeof a) {
    return c.x >= Math.min(a.x, b.x) && c.x <= Math.max(a.x, b.x) &&
      c.y >= Math.min(a.y, b.y) && c.y <= Math.max(a.y, b.y);
  }
  for (let i = 0; i < xy.length; i++) {
    const a = xy[i], b = xy[(i + 1) % xy.length];
    for (let j = i + 2; j < xy.length; j++) {
      if (i === 0 && j === xy.length - 1) continue;
      const c = xy[j], d = xy[(j + 1) % xy.length];
      const abc = turn(a, b, c), abd = turn(a, b, d), cda = turn(c, d, a), cdb = turn(c, d, b);
      if ((abc * abd < 0 && cda * cdb < 0) ||
        (abc === 0 && on(a, b, c)) || (abd === 0 && on(a, b, d)) ||
        (cda === 0 && on(c, d, a)) || (cdb === 0 && on(c, d, b))) return true;
    }
  }
  return false;
}
export function contains(points: Position[], p: Position) {
  return pointInPolygon({ x: p[0], y: p[1] }, points.map(([x, y]) => ({ x, y })));
}
export function inParcel(parcel: Parcel, p: Position) {
  return parcel.rings.reduce((inside, ring) => contains(ring, p) ? !inside : inside, false);
}
export function zoneAt(zones: Zone[], p: Position) {
  return zones.filter((z) => kinds[z.kind].shape === 'polygon' && contains(z.points, p))
    .sort((a, b) => dimensions(a.points, true).sqFt - dimensions(b.points, true).sqFt)[0];
}
export function perimeterStops(parcel?: Parcel) {
  if (!parcel) return [];
  // Process exterior rings in digitizing order. Nested rings represent exclusions.
  const rings = parcel.rings.map(openRing).filter((ring) => ring.length >= 3);
  return rings.flatMap((ring, index) => {
    const nesting = rings.filter((other) => other !== ring && contains(other, ring[0])).length;
    if (nesting % 2 === 1) return [];
    return ring.flatMap((point, i) => {
      const next = ring[(i + 1) % ring.length];
      const area = rings.length > 1 ? `Part ${index + 1} · ` : '';
      return [
        { id: `${index}-corner-${i}`, title: `${area}Corner ${i + 1}`, point },
        { id: `${index}-side-${i}`, title: `${area}Side ${i + 1}`, point: [(point[0] + next[0]) / 2, (point[1] + next[1]) / 2] as Position },
      ];
    });
  });
}

export function terrainAt(terrain: TerrainPatch, p: Position): number | null {
  const [w, s, e, n] = terrain.bounds;
  if (p[0] < w || p[0] > e || p[1] < s || p[1] > n) return null;
  const last = terrain.size - 1;
  const x = (p[0] - w) / (e - w) * last;
  const y = (p[1] - s) / (n - s) * last;
  const i = Math.floor(x), j = Math.floor(y);
  const dx = x - i, dy = y - j;
  const v = (col: number, row: number) => terrain.values[Math.min(last, row) * terrain.size + Math.min(last, col)];
  return (1 - dy) * ((1 - dx) * v(i, j) + dx * v(i + 1, j)) + dy * ((1 - dx) * v(i, j + 1) + dx * v(i + 1, j + 1));
}
