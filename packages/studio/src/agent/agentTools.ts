// Tool implementations used by the Claude connector (MCP). Each tool runs inside the live app.
// Coordinates: plan feet/meters (the project's units) with the origin at the site center,
// x = east, y = north. Lengths accept numbers (project units) or strings like 12'6" or 3.5m.
import type { AnyObject, PathPoint, Project, Vec2 } from '../model/types';
import { store, addObjects, select } from '../app/store';
import {
  newHouse,
  newOpening,
  newHardscape,
  newDeck,
  newWall,
  newPlanter,
  newCustom,
  newPergola,
  newKitchen,
  newStairs,
  newStringLights,
  newTerrainLine,
  newTerrainPoint,
  newPropertyLine,
  newLabel,
  newPlant,
  newItem,
  newProject,
  newIrrigationPipe,
  newSprinkler,
  newIrrigationValve,
  TYPE_LABELS,
} from '../model/defaults';
import { FT, parseLength, fmtLen, fmtArea } from '../lib/units';
import { rectPath, circlePath, pathArea, pathLength, ensureCCWPath } from '../geom/path';
import { translateObject, rotateObject, objectCenter, objectBounds, hasPath, isClosedShape } from '../model/transform';
import { PLANTS, getPlantDef, CONTAINER_SIZES } from '../plants/catalog';
import { ITEMS, getItemDef } from '../items/catalog';
import { MATERIALS, getMaterialDef } from '../materials/catalog';
import { computeSmartData, computeEstimate } from '../data/smartData';
import { fmtValue } from '../data/DataPanel';
import { viewport } from '../three/Viewport3D';
import { materials } from '../three/materials';
import { thumbs } from '../three/thumbs';
import { drawPlan } from '../plan/render';
import { WALL_PRESETS } from '../app/templates';
import { saveProject } from '../app/persistence';
import { buildDemoProject } from '../demo/demo';
import { uid } from '../lib/random';
import { invalidateSnapCache } from '../app/hittest';

export interface AgentImage {
  data: string; // base64 without prefix
  mimeType: string;
}
export interface AgentResult {
  text: string;
  image?: AgentImage;
}

class ToolError extends Error {}

// ------------------------------------------------------------------ unit helpers
function proj(): Project {
  const s = store.get();
  if (s.screen !== 'editor') throw new ToolError('No project is open. Call new_project first (template "empty" or "sample").');
  return s.project;
}
function unitM(): number {
  return store.get().project.units === 'metric' ? 1 : FT;
}
/** Parse a length: numbers are in project units, strings may carry units. */
function len(v: unknown, what = 'length'): number {
  if (typeof v === 'number' && isFinite(v)) return v * unitM();
  if (typeof v === 'string') {
    const r = parseLength(v, store.get().project.units);
    if (r !== null) return r;
  }
  throw new ToolError(`Could not read ${what}: ${JSON.stringify(v)}`);
}
function optLen(v: unknown, what?: string): number | undefined {
  return v === undefined || v === null ? undefined : len(v, what);
}
function pt(p: unknown): PathPoint {
  if (Array.isArray(p) && p.length >= 2) {
    const q: PathPoint = { x: len(p[0], 'x'), y: len(p[1], 'y') };
    if (typeof p[2] === 'number' && p[2] !== 0) q.b = p[2];
    return q;
  }
  if (p && typeof p === 'object' && 'x' in p && 'y' in p) return { x: len((p as any).x, 'x'), y: len((p as any).y, 'y') };
  throw new ToolError(`Bad point ${JSON.stringify(p)}; use [x, y] or [x, y, bulge]`);
}
function out(m: number): number {
  return Math.round((m / unitM()) * 100) / 100;
}
function u(): string {
  return store.get().project.units === 'metric' ? 'm' : 'ft';
}

export interface ShapeArg {
  rect?: { x: unknown; y: unknown; width: unknown; depth: unknown };
  circle?: { x: unknown; y: unknown; radius: unknown };
  points?: unknown[];
}
function shape(s: ShapeArg | undefined, closedNeeded: boolean): PathPoint[] {
  if (!s) throw new ToolError('A shape is required: {rect}, {circle} or {points}.');
  if (s.rect) {
    const cx = len(s.rect.x, 'rect.x'),
      cy = len(s.rect.y, 'rect.y'),
      w = len(s.rect.width, 'rect.width'),
      d = len(s.rect.depth, 'rect.depth');
    return rectPath(cx - w / 2, cy - d / 2, cx + w / 2, cy + d / 2);
  }
  if (s.circle) return circlePath(len(s.circle.x), len(s.circle.y), len(s.circle.radius, 'radius'));
  if (s.points) {
    const p = s.points.map(pt);
    if (p.length < (closedNeeded ? 3 : 2)) throw new ToolError(`Need at least ${closedNeeded ? 3 : 2} points.`);
    return p;
  }
  throw new ToolError('Shape must contain rect, circle or points.');
}

function matId(v: unknown, what = 'material'): string {
  if (typeof v !== 'string') throw new ToolError(`${what} must be a material id string`);
  if (getMaterialDef(v) || store.get().project.customMaterials.some((c) => c.id === v)) return v;
  const q = v.toLowerCase();
  const hit = MATERIALS.find((m) => m.name.toLowerCase().includes(q) || m.id.includes(q.replace(/\s+/g, '-')));
  if (hit) return hit.id;
  throw new ToolError(`Unknown material "${v}". Use search_catalog with catalog "materials".`);
}

function pitch(v: unknown): number {
  if (typeof v === 'number') return v > 2 ? v / 12 : v;
  if (typeof v === 'string') {
    const m = v.match(/^\s*(\d+(?:\.\d+)?)\s*(?:\/|:|in)\s*12\s*$/);
    if (m) return Number(m[1]) / 12;
    const n = Number(v);
    if (isFinite(n)) return n > 2 ? n / 12 : n;
  }
  throw new ToolError(`Roof pitch like "6/12" expected, got ${JSON.stringify(v)}`);
}

function deepMerge(target: any, src: any) {
  for (const [k, v] of Object.entries(src ?? {})) {
    if (v && typeof v === 'object' && !Array.isArray(v) && target[k] && typeof target[k] === 'object' && !Array.isArray(target[k])) deepMerge(target[k], v);
    else target[k] = v;
  }
}

/** Convenience options shared by add_object and update_object. */
export interface CommonOpts {
  name?: string;
  kind?: string;
  height?: unknown;
  thickness?: unknown;
  elevation?: unknown;
  material?: string;
  secondary_material?: string;
  follow_terrain?: boolean;
  coping?: boolean;
  railing?: boolean;
  roof_style?: string;
  roof_pitch?: unknown;
  fence_style?: string;
  preset?: string;
  closed?: boolean;
  text?: string;
  steps?: number;
  rotation_deg?: number;
  properties?: Record<string, unknown>;
}

function applyCommon(o: any, a: CommonOpts) {
  if (a.preset) {
    const pr = WALL_PRESETS.find((p) => p.id === a.preset || p.name.toLowerCase() === a.preset!.toLowerCase());
    if (!pr) throw new ToolError(`Unknown preset "${a.preset}". Presets: ${WALL_PRESETS.map((p) => p.id).join(', ')}`);
    if (o.type !== 'wall') throw new ToolError('Presets apply to walls, fences, railings and hedges.');
    deepMerge(o, JSON.parse(JSON.stringify(pr.patch)));
  }
  if (a.name !== undefined) o.name = a.name;
  if (a.kind !== undefined && 'kind' in o) o.kind = a.kind;
  const h = optLen(a.height, 'height');
  if (h !== undefined) {
    if (o.type === 'house') o.wallHeight = h;
    else if (o.type === 'stairs') o.topElevation = h;
    else if ('height' in o) o.height = h;
  }
  const t = optLen(a.thickness, 'thickness');
  if (t !== undefined) {
    if (o.type === 'wall') o.thickness = t;
    else if (o.type === 'planter') o.wallThickness = t;
    else if ('thickness' in o) o.thickness = t;
  }
  const e = optLen(a.elevation, 'elevation');
  if (e !== undefined) {
    if (o.type === 'custom' || o.type === 'item' || o.type === 'plant' || o.type === 'image3d' || o.type === 'terrainPoint' || o.type === 'terrainLine') o.elevation = e;
    else if (o.type === 'pergola' || o.type === 'kitchen' || o.type === 'wall') o.baseElevation = e;
    else if (o.type === 'house') o.floorHeight = e;
  }
  if (a.material) {
    const m = matId(a.material);
    switch (o.type) {
      case 'hardscape':
        o.surface = { ...o.surface, id: m };
        break;
      case 'deck':
        o.boards.material = { ...o.boards.material, id: m };
        o.skirt.material = { ...o.skirt.material, id: m };
        o.fascia.material = { ...o.fascia.material, id: m };
        break;
      case 'planter':
      case 'house':
        o.wall = { ...o.wall, id: m };
        break;
      case 'wall':
        if (o.kind === 'fence' || o.kind === 'railing') o.fence.material = { ...o.fence.material, id: m };
        else o.material = { ...o.material, id: m };
        break;
      case 'kitchen':
        o.base = { ...o.base, id: m };
        break;
      default:
        if ('material' in o) o.material = { ...(o.material ?? {}), id: m };
    }
  }
  if (a.secondary_material) {
    const m = matId(a.secondary_material, 'secondary_material');
    switch (o.type) {
      case 'hardscape':
        o.coping.material = { ...o.coping.material, id: m };
        o.coping.enabled = true;
        break;
      case 'planter':
        o.fill = { ...o.fill, id: m };
        break;
      case 'house':
        o.roofMat = { ...o.roofMat, id: m };
        break;
      case 'wall':
        o.cap.material = { ...o.cap.material, id: m };
        o.cap.enabled = true;
        break;
      case 'kitchen':
        o.counter = { ...o.counter, id: m };
        break;
      case 'custom':
        o.sideMaterial = { id: m };
        break;
      case 'pergola':
        o.cover.material = { id: m };
        break;
    }
  }
  if (a.follow_terrain !== undefined && 'followTerrain' in o) o.followTerrain = a.follow_terrain;
  if (a.coping !== undefined && o.type === 'hardscape') o.coping.enabled = a.coping;
  if (a.railing !== undefined && (o.type === 'deck' || o.type === 'hardscape')) o.railing.enabled = a.railing;
  if (a.railing !== undefined && o.type === 'stairs') o.railing.enabled = a.railing;
  if (a.roof_style && o.type === 'house') o.roof.style = a.roof_style;
  if (a.roof_pitch !== undefined && o.type === 'house') o.roof.pitch = pitch(a.roof_pitch);
  if (a.fence_style && o.type === 'wall') o.fence.style = a.fence_style;
  if (a.closed !== undefined && 'closed' in o) o.closed = a.closed;
  if (a.text !== undefined && 'text' in o) o.text = a.text;
  if (a.steps !== undefined && o.type === 'stairs') {
    o.steps = Math.max(1, Math.round(a.steps));
    o.topElevation = o.steps * o.riser;
  }
  if (a.properties) deepMerge(o, a.properties);
}

function describe(o: AnyObject): Record<string, unknown> {
  const c = objectCenter(o);
  const b = objectBounds(o);
  const d: Record<string, unknown> = { id: o.id, type: o.type };
  if ('kind' in o && (o as any).kind) d.kind = (o as any).kind;
  if (o.name) d.name = o.name;
  d.center = [out(c.x), out(c.y)];
  if (b && hasPath(o)) d.size = [out(b.maxX - b.minX), out(b.maxY - b.minY)];
  if (hasPath(o)) {
    if (isClosedShape(o) && o.type !== 'markup') d.area = fmtArea(pathArea(o.points, (o as any).holes ?? []));
    else d.length = fmtLen(pathLength(o.points, false));
  }
  switch (o.type) {
    case 'house':
      d.wall_height = fmtLen(o.wallHeight);
      d.roof = `${o.roof.style} ${Math.round(o.roof.pitch * 12)}/12`;
      d.openings = o.openings.length;
      d.corners = o.points.map((p) => [out(p.x), out(p.y)]);
      break;
    case 'hardscape':
      d.surface = o.surface.id;
      d.height = fmtLen(o.height);
      d.follow_terrain = o.followTerrain;
      d.coping = o.coping.enabled ? o.coping.material.id : false;
      break;
    case 'deck':
      d.height = fmtLen(o.height);
      d.boards = o.boards.material.id;
      d.stairs = o.stairs.length;
      break;
    case 'wall':
      d.height = fmtLen(o.height);
      if (o.kind === 'fence' || o.kind === 'railing') d.style = o.fence.style;
      else d.material = o.material.id;
      d.gates = o.gates.length;
      break;
    case 'planter':
      d.height = fmtLen(o.height);
      d.wall = o.wall.id;
      break;
    case 'custom':
      d.height = fmtLen(o.height);
      d.material = o.material.id;
      break;
    case 'pergola':
      d.height = fmtLen(o.height);
      d.cover = o.cover.kind;
      break;
    case 'plant':
      d.species = o.species;
      d.common = getPlantDef(o.species)?.common;
      d.scale = o.scale;
      break;
    case 'item':
      d.item = o.item;
      d.label = getItemDef(o.item)?.name;
      d.rotation_deg = Math.round((o.rotation * 180) / Math.PI);
      break;
    case 'stairs':
      d.steps = o.steps;
      break;
    case 'terrainPoint':
    case 'terrainLine':
      d.elevation = fmtLen(o.elevation);
      break;
    case 'label':
      d.text = o.text;
      break;
    case 'markup':
      if (o.kind === 'sprinkler') {
        d.radius = fmtLen((o as any).radius ?? 0);
        d.bearing_deg = (o as any).bearing;
        d.sweep_deg = (o as any).sweep;
      } else if (o.kind === 'irrigationValve') d.zone = (o as any).zone;
      break;
  }
  return d;
}

function json(v: unknown): AgentResult {
  return { text: JSON.stringify(v, null, 1) };
}

function addAndReport(objs: AnyObject[], note = ''): AgentResult {
  addObjects(objs);
  invalidateSnapCache();
  return json({ added: objs.map(describe), ...(note ? { note } : {}) });
}

// ------------------------------------------------------------------ rendering
async function render3d(a: { view?: string; eye?: unknown[]; target?: unknown[]; time?: number; width?: number; height?: number }): Promise<AgentResult> {
  const p = proj();
  const vp = viewport;
  if (!vp) throw new ToolError('The 3D view is not ready yet. Try again in a moment.');
  const w = Math.min(1920, Math.max(320, Math.round(a.width ?? 1280))),
    h = Math.min(1440, Math.max(240, Math.round(a.height ?? 800)));
  const s = p.site;
  const cx = s.x + s.width / 2,
    cy = s.y + s.depth / 2;
  const R = Math.max(s.width, s.depth);
  const ground = store.site().terrain.heightAt(cx, cy);
  let cam: { position: [number, number, number]; target: [number, number, number]; fov: number };
  const view = (a.view ?? 'overview').toLowerCase();
  const tgt: [number, number, number] = [cx, ground + 1, -cy];
  if (a.eye && a.target) {
    const e = a.eye,
      t = a.target;
    cam = { position: [len(e[0]), len(e[2] ?? 5.5, 'eye height') + 0, -len(e[1])], target: [len(t[0]), len(t[2] ?? 3, 'target height'), -len(t[1])], fov: 50 };
  } else if (view.startsWith('saved:') || p.cameras.some((c) => c.name.toLowerCase() === view)) {
    const name = view.replace(/^saved:/, '');
    const c = p.cameras.find((x) => x.name.toLowerCase() === name);
    if (!c) throw new ToolError(`No saved view named "${name}". Saved: ${p.cameras.map((x) => x.name).join(', ') || 'none'}`);
    cam = { position: c.position, target: c.target, fov: c.fov };
  } else {
    const dirs: Record<string, [number, number]> = { overview: [0.55, -0.9], south: [0, -1], north: [0, 1], east: [1, 0], west: [-1, 0], southeast: [0.7, -0.7], southwest: [-0.7, -0.7], northeast: [0.7, 0.7], northwest: [-0.7, 0.7] };
    const dv = dirs[view];
    if (!dv) throw new ToolError(`Unknown view "${a.view}". Use overview, north, south, east, west, southeast, southwest, northeast, northwest, a saved view name, or eye + target.`);
    const dist = view === 'overview' ? R * 1.05 : R * 0.95;
    const height = view === 'overview' ? R * 0.6 : R * 0.35;
    cam = { position: [cx + dv[0] * dist, ground + height, -(cy + dv[1] * dist)], target: tgt, fov: 50 };
  }
  const prevTime = p.env.time;
  if (typeof a.time === 'number') store.update((d) => void (d.env.time = Math.max(0, Math.min(24, a.time!))), { history: false });
  vp.forceSync();
  await materials.idle();
  vp.forceSync();
  const canvas = await vp.capture(w, h, cam);
  if (typeof a.time === 'number') store.update((d) => void (d.env.time = prevTime), { history: false });
  const data = canvas.toDataURL('image/jpeg', 0.85).split(',')[1];
  return { text: `3D render (${w}×${h}, view ${a.eye ? 'custom' : view}${typeof a.time === 'number' ? `, ${a.time}h` : ''}).`, image: { data, mimeType: 'image/jpeg' } };
}

async function renderPlan(a: { width?: number; height?: number; dimensions?: boolean; style?: 'color' | 'bw' }): Promise<AgentResult> {
  await materials.idle(2500);

  const p = proj();
  const site = store.site();
  const w = Math.min(2000, Math.max(400, Math.round(a.width ?? 1400))),
    h = Math.min(2000, Math.max(300, Math.round(a.height ?? 1000)));
  const s = p.site;
  const b = objectBoundsAll(p) ?? { minX: s.x, minY: s.y, maxX: s.x + s.width, maxY: s.y + s.depth };
  const minX = Math.min(b.minX, s.x),
    minY = Math.min(b.minY, s.y),
    maxX = Math.max(b.maxX, s.x + s.width),
    maxY = Math.max(b.maxY, s.y + s.depth);
  const zoom = Math.min((w * 0.92) / (maxX - minX), (h * 0.92) / (maxY - minY));
  const c = document.createElement('canvas');
  c.width = w;
  c.height = h;
  const ctx = c.getContext('2d')!;
  const view = { cx: (minX + maxX) / 2, cy: (minY + maxY) / 2, zoom, w, h };
  const draw = () => drawPlan(ctx, view, p, site, {
    mode: a.style ?? 'color',
    textures: (a.style ?? 'color') === 'color',
    grid: true,
    contours: true,
    slopeMap: false,
    labels: true,
    dims: a.dimensions === false ? 'none' : 'all',
    markup: false,
    stage: 'project',
    selection: new Set(),
    hover: null,
    showSite: true,
    showBackground: true,
    hiddenTypes: new Set(),
    editor: false,
    textScale: Math.max(1, w / 1200),
    gridSize: FT,
  });
  // first pass requests object icons at the right size; wait for them, then draw again
  draw();
  if (p.objects.some((o) => o.type === 'item')) {
    await thumbs.idle(3000);
    draw();
  }
  // coordinate ruler (project units) so positions can be read off the image
  const step = u() === 'ft' ? 10 * FT : 5;
  ctx.font = '600 12px sans-serif';
  ctx.textBaseline = 'middle';
  const sx = (x: number) => (x - view.cx) * zoom + w / 2;
  const sy = (y: number) => h / 2 - (y - view.cy) * zoom;
  for (let x = Math.ceil(minX / step) * step; x <= maxX; x += step) {
    const X = sx(x);
    const t = String(out(x));
    const tw = ctx.measureText(t).width + 6;
    ctx.fillStyle = 'rgba(255,255,255,0.9)';
    ctx.fillRect(X - tw / 2, h - 20, tw, 16);
    ctx.fillStyle = '#111';
    ctx.textAlign = 'center';
    ctx.fillText(t, X, h - 12);
  }
  for (let y = Math.ceil(minY / step) * step; y <= maxY; y += step) {
    const Y = sy(y);
    const t = String(out(y));
    const tw = ctx.measureText(t).width + 6;
    ctx.fillStyle = 'rgba(255,255,255,0.9)';
    ctx.fillRect(2, Y - 8, tw, 16);
    ctx.fillStyle = '#111';
    ctx.textAlign = 'left';
    ctx.fillText(t, 5, Y);
  }
  ctx.textAlign = 'left';
  ctx.textBaseline = 'alphabetic';
  // axis note
  ctx.fillStyle = 'rgba(255,255,255,0.85)';
  ctx.fillRect(8, 8, 470, 22);
  ctx.fillStyle = '#111';
  ctx.font = '600 13px sans-serif';
  ctx.fillText(`North is up. Edge labels = x (bottom) and y (left) in ${u()}. Origin = site center.`, 14, 24);
  const data = c.toDataURL('image/jpeg', 0.88).split(',')[1];
  return { text: `2D plan (${w}×${h}). Site ${out(s.width)} × ${out(s.depth)} ${u()}.`, image: { data, mimeType: 'image/jpeg' } };
}

function objectBoundsAll(p: Project) {
  let r: { minX: number; minY: number; maxX: number; maxY: number } | null = null;
  for (const o of p.objects) {
    if (o.hidden || o.type === 'markup') continue;
    const b = objectBounds(o);
    if (!b) continue;
    r = r ? { minX: Math.min(r.minX, b.minX), minY: Math.min(r.minY, b.minY), maxX: Math.max(r.maxX, b.maxX), maxY: Math.max(r.maxY, b.maxY) } : b;
  }
  return r;
}

// ------------------------------------------------------------------ tools
type Handler = (a: any) => Promise<AgentResult> | AgentResult;

const tools: Record<string, Handler> = {
  get_design: () => {
    const p = proj();
    const s = p.site;
    return json({
      name: p.name,
      units: u(),
      site: { width: out(s.width), depth: out(s.depth), x_range: [out(s.x), out(s.x + s.width)], y_range: [out(s.y), out(s.y + s.depth)], north_deg: s.north, usda_zone: s.zone, address: s.address || p.info.address },
      environment: { time: p.env.time, season: p.env.season, sky: p.env.sky, surroundings: p.env.surroundings, lights: p.env.lightsAuto ? 'auto' : p.env.lightsOn },
      saved_views: p.cameras.map((c) => c.name),
      object_count: p.objects.length,
      objects: p.objects.filter((o) => o.type !== 'markup').map(describe),
    });
  },

  search_catalog: (a: { catalog: 'plants' | 'items' | 'materials'; query?: string; category?: string; zone?: number; limit?: number }) => {
    const q = (a.query ?? '').toLowerCase();
    const lim = Math.min(60, a.limit ?? 20);
    const words = q.split(/\s+/).filter(Boolean);
    const match = (s: string) => words.every((w) => s.includes(w));
    if (a.catalog === 'plants') {
      const r = PLANTS.filter((p) => (!a.category || p.category === a.category) && (!a.zone || (a.zone >= p.zones[0] && a.zone <= p.zones[1])) && (!q || match(`${p.common} ${p.botanical} ${p.category} ${p.form} ${(p.tags ?? []).join(' ')}`.toLowerCase())));
      return json({
        total: r.length,
        results: r.slice(0, lim).map((p) => ({ id: p.id, common: p.common, botanical: p.botanical, category: p.category, height: fmtLen(p.height), spread: fmtLen(p.spread), zones: p.zones, evergreen: p.evergreen, sun: p.sun })),
        containers: CONTAINER_SIZES.map((c) => c.id),
      });
    }
    if (a.catalog === 'items') {
      const r = ITEMS.filter((i) => (!a.category || i.category === a.category) && (!q || match(`${i.name} ${i.category} ${i.subcategory ?? ''} ${(i.tags ?? []).join(' ')}`.toLowerCase())));
      return json({ total: r.length, results: r.slice(0, lim).map((i) => ({ id: i.id, name: i.name, category: i.category, size_wdh: i.size.map((v) => fmtLen(v)), light: !!i.light, fire: !!i.fire, colors: (i.colorSlots ?? []).map((c) => c.key) })) });
    }
    const r = MATERIALS.filter((m) => (!a.category || m.category === a.category) && (!q || match(`${m.name} ${m.category} ${m.id} ${(m.tags ?? []).join(' ')}`.toLowerCase())));
    return json({ total: r.length, results: r.slice(0, lim).map((m) => ({ id: m.id, name: m.name, category: m.category })) });
  },

  new_project: (a: { name?: string; template?: 'empty' | 'sample'; width?: unknown; depth?: unknown; units?: 'imperial' | 'metric' }) => {
    if (a.template === 'sample') {
      store.loadProject(buildDemoProject());
      return json({ opened: 'Sample Backyard', note: 'Call get_design to see its objects.' });
    }
    const units = a.units ?? store.get().config.units;
    const p = newProject(a.name ?? 'Claude Design', 80, 120);
    p.units = units;
    store.loadProject(p);
    const w = optLen(a.width, 'width'),
      d = optLen(a.depth, 'depth');
    if (w || d)
      store.update((pp) => {
        if (w) {
          pp.site.width = w;
          pp.site.x = -w / 2;
        }
        if (d) {
          pp.site.depth = d;
          pp.site.y = -d / 2;
        }
      });
    const s = store.get().project.site;
    return json({ created: p.name, units: u(), site: { width: out(s.width), depth: out(s.depth), x_range: [out(s.x), out(s.x + s.width)], y_range: [out(s.y), out(s.y + s.depth)] } });
  },

  set_site: (a: { width?: unknown; depth?: unknown; north_deg?: number; usda_zone?: number; address?: string; client?: string; project_name?: string }) => {
    proj();
    const w = optLen(a.width),
      d = optLen(a.depth);
    store.update((p) => {
      if (w) {
        p.site.width = w;
        p.site.x = -w / 2;
      }
      if (d) {
        p.site.depth = d;
        p.site.y = -d / 2;
      }
      if (typeof a.north_deg === 'number') p.site.north = a.north_deg;
      if (typeof a.usda_zone === 'number') p.site.zone = a.usda_zone;
      if (a.address !== undefined) p.info.address = a.address;
      if (a.client !== undefined) p.info.client = a.client;
      if (a.project_name) p.name = a.project_name;
    });
    return tools.get_design({});
  },

  load_lot_from_address: async (a: { address: string; imagery?: boolean; terrain?: boolean; buildings?: boolean }) => {
    proj();
    const gis = await import('../gis/gis');
    const r = await gis.geocode(a.address);
    if (!r.length) throw new ToolError(`No location found for "${a.address}".`);
    const patch = await gis.loadGis(store.get().project, r[0], { imagery: a.imagery !== false, source: 'esri', terrain: a.terrain !== false, buildings: a.buildings !== false }, () => undefined);
    const { houses, ...rest } = patch;
    store.update((p) => {
      Object.assign(p, rest);
      p.info.address = p.info.address || r[0].label;
    });
    if (houses.length) addObjects(houses, false);
    return json({ location: r[0].label, aerial: a.imagery !== false, terrain: a.terrain !== false, houses_added: houses.map(describe), note: 'Render the plan to see the aerial photo; trace hardscapes over it.' });
  },

  add_object: (a: CommonOpts & { type: string; shape?: ShapeArg; position?: unknown[]; direction_deg?: number; width?: unknown; elevation_value?: unknown }) => {
    proj();
    const t = a.type;
    let o: AnyObject;
    switch (t) {
      case 'house':
        o = newHouse(ensureCCWPath(shape(a.shape, true)));
        break;
      case 'hardscape':
        o = newHardscape(shape(a.shape, true), (a.kind as any) ?? 'patio');
        break;
      case 'pool':
      case 'spa':
      case 'pond':
      case 'stream':
        o = newHardscape(shape(a.shape, true), t);
        break;
      case 'irrigation_pipe':
        o = newIrrigationPipe(shape(a.shape, false));
        break;
      case 'sprinkler': {
        if (!a.position) throw new ToolError('sprinkler needs position [x, y].');
        const p = pt(a.position);
        // radius is in project units here; take it (and bearing, sweep) out of properties so the raw merge below
        // doesn't overwrite it as meters.
        const { radius, bearing, sweep, ...rest } = (a.properties ?? {}) as Record<string, unknown>;
        const rad = optLen(radius, 'radius') ?? 12 * FT;
        o = newSprinkler(p.x, p.y, rad, typeof bearing === 'number' ? bearing : 0, typeof sweep === 'number' ? sweep : 180);
        a = { ...a, properties: Object.keys(rest).length ? rest : undefined };
        break;
      }
      case 'irrigation_valve': {
        if (!a.position) throw new ToolError('irrigation_valve needs position [x, y].');
        const p = pt(a.position);
        o = newIrrigationValve(p.x, p.y, a.text ?? 'Zone 1');
        break;
      }
      case 'deck':
        o = newDeck(ensureCCWPath(shape(a.shape, true)));
        break;
      case 'wall':
        o = newWall(shape(a.shape, false), (a.kind as any) ?? 'wall', !!a.closed);
        break;
      case 'fence':
        o = newWall(shape(a.shape, false), 'fence', !!a.closed);
        break;
      case 'planter':
        o = newPlanter(shape(a.shape, true));
        break;
      case 'custom':
        o = newCustom(shape(a.shape, true));
        break;
      case 'pergola': {
        const pg = newPergola(ensureCCWPath(shape(a.shape, true)));
        let best = 0,
          ang = 0;
        pg.points.forEach((p, i) => {
          const q = pg.points[(i + 1) % pg.points.length];
          const L = Math.hypot(q.x - p.x, q.y - p.y);
          if (L > best) {
            best = L;
            ang = Math.atan2(q.y - p.y, q.x - p.x);
          }
        });
        pg.angle = ((ang * 180) / Math.PI + 90) % 180;
        o = pg;
        break;
      }
      case 'kitchen':
        o = newKitchen(shape(a.shape, false));
        break;
      case 'steps': {
        if (!a.position) throw new ToolError('steps need position [x, y] (top edge center) and direction_deg (downhill direction: 0 = east, 90 = north, 270 = south).');
        const p = pt(a.position);
        const st = newStairs(p.x, p.y, (((a.direction_deg ?? 270) * Math.PI) / 180));
        const w = optLen(a.width, 'width');
        if (w) st.width = w;
        o = st;
        break;
      }
      case 'string_lights':
        o = newStringLights(shape(a.shape, false));
        break;
      case 'terrain_line':
        o = newTerrainLine(shape(a.shape, false), len(a.elevation_value ?? 0, 'elevation_value'), !!a.closed);
        break;
      case 'property_line':
        o = newPropertyLine(shape(a.shape, true), a.closed !== false);
        break;
      case 'label': {
        if (!a.position) throw new ToolError('label needs position [x, y] and text.');
        const p = pt(a.position);
        o = newLabel(p.x, p.y, a.text ?? 'Label');
        break;
      }
      default:
        throw new ToolError(`Unknown type "${t}". Types: house, hardscape, pool, spa, pond, stream, deck, wall, fence, planter, custom, pergola, kitchen, steps, string_lights, terrain_line, property_line, label, irrigation_pipe, sprinkler, irrigation_valve.`);
    }
    applyCommon(o, a);
    if (a.rotation_deg) {
      if (hasPath(o)) rotateObject(o, (a.rotation_deg * Math.PI) / 180, objectCenter(o));
      else if (o.type === 'label') o.rotation = (a.rotation_deg * Math.PI) / 180;
    }
    return addAndReport([o]);
  },

  add_opening: (a: { house_id: string; edge?: number; wall?: 'north' | 'south' | 'east' | 'west'; offset?: unknown; kind?: string; width?: unknown; height?: unknown; sill?: unknown; recess?: unknown; color?: string }) => {
    const p = proj();
    const h = p.objects.find((o) => o.id === a.house_id && o.type === 'house');
    if (!h || h.type !== 'house') throw new ToolError(`No house with id ${a.house_id}`);
    if (h.locked) throw new ToolError(`House ${a.house_id} is locked.`);
    const n = h.points.length;
    let edge = a.edge;
    if (edge === undefined && a.wall) {
      // pick the edge whose outward normal best matches the compass direction
      const want = { north: [0, 1], south: [0, -1], east: [1, 0], west: [-1, 0] }[a.wall];
      let best = -2;
      for (let i = 0; i < n; i++) {
        const A = h.points[i],
          B = h.points[(i + 1) % n];
        const L = Math.hypot(B.x - A.x, B.y - A.y) || 1;
        const nx = (B.y - A.y) / L,
          ny = -(B.x - A.x) / L; // outward for CCW
        const dotv = nx * want[0] + ny * want[1];
        if (dotv > best + 1e-6 || (Math.abs(dotv - best) < 1e-6 && L > 0)) {
          best = dotv;
          edge = i;
        }
      }
    }
    if (edge === undefined || edge < 0 || edge >= n) throw new ToolError(`Give edge (0..${n - 1}) or wall (north/south/east/west).`);
    const A = h.points[edge],
      B = h.points[(edge + 1) % n];
    const L = Math.hypot(B.x - A.x, B.y - A.y);
    const op = newOpening((a.kind as any) ?? 'window', edge, optLen(a.offset, 'offset') ?? L / 2);
    const w = optLen(a.width),
      hh = optLen(a.height),
      s = optLen(a.sill),
      rec = optLen(a.recess, 'recess');
    if (w) op.width = w;
    if (hh) op.height = hh;
    if (s !== undefined) op.sill = s;
    if (rec !== undefined) op.recess = rec;
    if (a.color) op.color = a.color;
    op.offset = Math.max(op.width / 2 + 0.05, Math.min(L - op.width / 2 - 0.05, op.offset));
    store.update((d) => {
      const hd = d.objects.find((o) => o.id === h.id) as any;
      hd.openings.push(op);
    });
    return json({ house: h.id, edge, wall_length: fmtLen(L), opening: { id: op.id, kind: op.kind, offset_from_corner: fmtLen(op.offset), width: fmtLen(op.width), height: fmtLen(op.height) } });
  },

  place_plants: (a: { species: string; positions?: unknown[]; row?: { from: unknown; to: unknown; count: number }; scale?: number; container?: string }) => {
    proj();
    let def = getPlantDef(a.species);
    if (!def) {
      const q = a.species.toLowerCase();
      def = PLANTS.find((p) => p.common.toLowerCase() === q || p.botanical.toLowerCase() === q) ?? PLANTS.find((p) => p.common.toLowerCase().includes(q));
    }
    if (!def) throw new ToolError(`Unknown plant "${a.species}". Use search_catalog with catalog "plants".`);
    const pts: Vec2[] = [];
    if (a.positions) for (const p of a.positions) pts.push(pt(p));
    if (a.row) {
      const f = pt(a.row.from),
        t = pt(a.row.to);
      const n = Math.max(1, Math.round(a.row.count));
      for (let i = 0; i < n; i++) {
        const k = n === 1 ? 0.5 : i / (n - 1);
        pts.push({ x: f.x + (t.x - f.x) * k, y: f.y + (t.y - f.y) * k });
      }
    }
    if (!pts.length) throw new ToolError('Give positions [[x,y],...] or a row {from, to, count}.');
    const objs = pts.map((p) => {
      const o = newPlant(def!.id, p.x, p.y);
      if (a.scale) o.scale = Math.max(0.05, Math.min(3, a.scale));
      if (a.container) o.container = a.container;
      else o.container = def!.category.includes('tree') || def!.category === 'conifer' || def!.category === 'palm' ? '24box' : '5gal';
      return o;
    });
    addObjects(objs, false);
    return json({ species: def.id, common: def.common, placed: objs.length, ids: objs.map((o) => o.id), mature_spread: fmtLen(def.spread), mature_height: fmtLen(def.height) });
  },

  place_items: (a: { item: string; positions: unknown[]; colors?: Record<string, string>; scale?: number }) => {
    proj();
    let def = getItemDef(a.item);
    if (!def) {
      const q = a.item.toLowerCase();
      def = ITEMS.find((i) => i.name.toLowerCase() === q) ?? ITEMS.find((i) => i.name.toLowerCase().includes(q));
    }
    if (!def) throw new ToolError(`Unknown object "${a.item}". Use search_catalog with catalog "items".`);
    const objs = (a.positions ?? []).map((p) => {
      const q = pt(p);
      const rot = Array.isArray(p) && typeof p[2] === 'number' ? p[2] : 0;
      const o = newItem(def!.id, q.x, q.y, (rot * Math.PI) / 180);
      delete (q as any).b;
      if (a.colors) o.colors = { ...a.colors };
      if (a.scale) o.scale = a.scale;
      const tags = def!.tags ?? [];
      if (tags.includes('wall-mount')) o.elevation = 1.8;
      else if (tags.includes('hanging')) o.elevation = 2.2;
      return o;
    });
    if (!objs.length) throw new ToolError('positions is required: [[x, y, rotation_deg], ...]. Rotation 0 faces south (toward -y).');
    addObjects(objs, false);
    return json({ item: def.id, name: def.name, placed: objs.length, ids: objs.map((o) => o.id), size_wdh: def.size.map((v) => fmtLen(v)) });
  },

  update_object: (a: CommonOpts & { id: string; move?: unknown[]; rotate_deg?: number; shape?: ShapeArg; position?: unknown[] }) => {
    const p = proj();
    const cur = p.objects.find((o) => o.id === a.id);
    if (!cur) throw new ToolError(`No object with id ${a.id}`);
    if (cur.locked) throw new ToolError(`Object ${a.id} is locked. Unlock it before editing.`);
    store.update((d) => {
      const o = d.objects.find((x) => x.id === a.id) as any;
      applyCommon(o, a);
      if (a.shape && hasPath(o)) o.points = shape(a.shape, isClosedShape(o));
      if (a.position && 'x' in o) {
        const q = pt(a.position);
        o.x = q.x;
        o.y = q.y;
      }
      if (a.move) translateObject(o, len(a.move[0], 'move x'), len(a.move[1], 'move y'));
      if (a.rotate_deg) rotateObject(o, (a.rotate_deg * Math.PI) / 180, objectCenter(o));
      // rotation_deg sets the facing of an object, plant or label (0 = south) and the downhill direction of steps (as
      // direction_deg: 0 = east); a shape turns by it, as in add_object.
      if (typeof a.rotation_deg === 'number') {
        if (!hasPath(o) && typeof o.rotation === 'number') o.rotation = (a.rotation_deg * Math.PI) / 180;
        else if (hasPath(o) && a.rotation_deg) rotateObject(o, (a.rotation_deg * Math.PI) / 180, objectCenter(o));
      }
    });
    invalidateSnapCache();
    return json({ updated: describe(store.get().project.objects.find((o) => o.id === a.id)!) });
  },

  delete_objects: (a: { ids: string[] }) => {
    proj();
    const set = new Set(a.ids);
    const objs = store.get().project.objects;
    const locked = objs.filter((o) => set.has(o.id) && o.locked).map((o) => o.id);
    if (locked.length) throw new ToolError(`Cannot delete locked object(s): ${locked.join(', ')}`);
    const n = objs.filter((o) => set.has(o.id)).length;
    store.update((d) => {
      d.objects = d.objects.filter((o) => !set.has(o.id));
    });
    store.set({ selection: [] });
    return json({ deleted: n });
  },

  set_terrain: (a: { slope?: { downhill: 'north' | 'south' | 'east' | 'west'; drop: unknown } | null; elevation_points?: unknown[]; clear_points?: boolean; ground_material?: string }) => {
    const p = proj();
    store.update((d) => {
      if (a.slope === null) d.terrain.slope.enabled = false;
      else if (a.slope) {
        const drop = len(a.slope.drop, 'drop');
        const angle = { south: 90, north: 270, west: 0, east: 180 }[a.slope.downhill];
        const span = a.slope.downhill === 'north' || a.slope.downhill === 'south' ? d.site.depth : d.site.width;
        d.terrain.slope = { enabled: true, angle, points: [{ d: -span / 2, h: -drop / 2 }, { d: span / 2, h: drop / 2 }] };
      }
      if (a.clear_points) d.objects = d.objects.filter((o) => o.type !== 'terrainPoint' && o.type !== 'terrainLine');
      if (a.ground_material) d.terrain.material = { ...d.terrain.material, id: matId(a.ground_material, 'ground_material') };
    });
    const added: AnyObject[] = [];
    for (const e of a.elevation_points ?? []) {
      if (!Array.isArray(e) || e.length < 3) throw new ToolError('elevation_points entries are [x, y, elevation] or [x, y, elevation, blend_radius].');
      const q = pt(e);
      const tp = newTerrainPoint(q.x, q.y, len(e[2], 'elevation'));
      if (e[3] !== undefined) tp.radius = len(e[3], 'blend radius');
      added.push(tp);
    }
    if (added.length) addObjects(added, false);
    const [mn, mx] = store.site().terrain.minMax();
    void p;
    return json({ slope: store.get().project.terrain.slope.enabled, elevation_points_added: added.length, terrain_range: [fmtLen(mn), fmtLen(mx)] });
  },

  set_environment: (a: { time?: number; season?: string; sky?: string; surroundings?: string; lights?: 'auto' | 'on' | 'off'; fire?: boolean }) => {
    proj();
    store.update((d) => {
      if (typeof a.time === 'number') d.env.time = Math.max(0, Math.min(24, a.time));
      if (a.season) d.env.season = a.season as any;
      if (a.sky) d.env.sky = a.sky as any;
      if (a.surroundings) d.env.surroundings = a.surroundings as any;
      if (a.lights) {
        d.env.lightsAuto = a.lights === 'auto';
        d.env.lightsOn = a.lights === 'on';
      }
      if (typeof a.fire === 'boolean') d.env.fireOn = a.fire;
    });
    const e = store.get().project.env;
    return json({ time: e.time, season: e.season, sky: e.sky, surroundings: e.surroundings, lights: e.lightsAuto ? 'auto' : e.lightsOn ? 'on' : 'off', fire: e.fireOn });
  },

  render_3d: (a) => render3d(a),
  render_plan: (a) => renderPlan(a),

  get_quantities: () => {
    const p = proj();
    const site = store.site();
    const data = computeSmartData(p, site);
    const est = computeEstimate(p, site);
    return json({
      categories: data.categories.map((c) => ({
        category: c.label,
        rows: c.rows.slice(0, 25).map((r) => ({ item: r.label, ...Object.fromEntries(c.columns.map((col) => [col.label, fmtValue(r.values[col.key])])), ...(r.warning ? { warning: r.warning } : {}) })),
        totals: Object.fromEntries(c.columns.filter((col) => c.totals[col.key]).map((col) => [col.label, fmtValue(c.totals[col.key])])),
      })),
      estimate: { lines: est.map((l) => ({ item: l.label, qty: l.qty, unit: l.unit, unit_price: l.unitPrice, total: Math.round(l.total) })), total_usd: Math.round(est.reduce((s, l) => s + l.total, 0)) },
    });
  },

  save_project: async () => {
    proj();
    await saveProject();
    return json({ saved: store.get().project.name });
  },

  export_ar: async (a: { format?: 'glb' | 'obj' | 'usdz' | 'blender'; include_terrain?: boolean }) => {
    proj();
    const fmt = (a.format ?? 'glb').toLowerCase();
    if (fmt === 'blender') {
      const { exportForBlender } = await import('../presentation/blenderExport');
      const r = await exportForBlender();
      return json({ exported: 'blender', project: store.get().project.name, ...r, next: 'Unzip and double-click Build-Blend-File.command (Mac) or .bat (Windows), or run: blender --background --python build_blend.py' });
    }
    const xr = await import('../presentation/xr');
    if (fmt === 'obj') {
      xr.exportOBJ(a.include_terrain !== false);
    } else if (fmt === 'usdz') {
      await xr.exportUSDZ(!!a.include_terrain);
    } else {
      await xr.exportGLB(a.include_terrain !== false);
    }
    return json({ exported: fmt, project: store.get().project.name });
  },

  undo: (a: { steps?: number }) => {
    proj();
    const n = Math.max(1, Math.min(20, a.steps ?? 1));
    for (let i = 0; i < n; i++) store.undo();
    return json({ undone: n, object_count: store.get().project.objects.length });
  },

};

export const AGENT_TOOL_NAMES = Object.keys(tools);

let lastSelectTimer = 0;
export async function runAgentTool(name: string, args: unknown): Promise<AgentResult> {
  const h = tools[name];
  if (!h) throw new ToolError(`Unknown tool ${name}`);
  try {
    const r = await h(args ?? {});
    // keep the editor showing what changed
    clearTimeout(lastSelectTimer);
    return r;
  } catch (e) {
    if (e instanceof ToolError) throw e;
    throw new ToolError(`${name} failed: ${(e as Error).message}`);
  }
}

export { select, TYPE_LABELS, uid };
