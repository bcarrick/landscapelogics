// Smart Data: automatic quantities for every design category.
import type { AnyObject, Project } from '../model/types';
import type { SiteModel } from '../model/site';
import { prepared, kitchenFootprint } from '../model/site';
import type { DataCategory, DataRow, DataValue, SmartData, EstimateLine } from './types';
import { pathArea, pathLength, tessellate } from '../geom/path';
import { offsetShape } from '../geom/clip';
import { getPlantDef, getContainerSize } from '../plants/catalog';
import { getItemDef } from '../items/catalog';
import { getMaterialDef } from '../materials/catalog';
import { IN, FT } from '../lib/units';
import { TYPE_LABELS } from '../model/defaults';
import { pergolaPosts } from '../three/builders/structures';

const A = (v: number): DataValue => ({ v, kind: 'area' });
const L = (v: number): DataValue => ({ v, kind: 'length' });
const V = (v: number): DataValue => ({ v, kind: 'volume' });
const C = (v: number): DataValue => ({ v, kind: 'count' });
const T = (v: string): DataValue => ({ v, kind: 'text' });

function matName(id: string) {
  return getMaterialDef(id)?.name ?? id;
}
function nm(o: AnyObject) {
  return o.name || TYPE_LABELS[o.type] || o.type;
}

function sumTotals(rows: DataRow[], keys: string[]): Record<string, DataValue> {
  const t: Record<string, DataValue> = {};
  for (const k of keys) {
    let s = 0;
    let kind: DataValue['kind'] | null = null;
    for (const r of rows) {
      const v = r.values[k];
      if (v && typeof v.v === 'number') {
        s += v.v;
        kind = v.kind;
      }
    }
    if (kind) t[k] = { v: s, kind };
  }
  return t;
}

function cat(id: DataCategory['id'], label: string, columns: [string, string][], rows: DataRow[], totalKeys: string[]): DataCategory | null {
  if (!rows.length) return null;
  return { id, label, columns: columns.map(([key, l]) => ({ key, label: l })), rows, totals: sumTotals(rows, totalKeys) };
}

export function computeSmartData(project: Project, site: SiteModel, only?: AnyObject[]): SmartData {
  const objs = (only ?? project.objects).filter((o) => !o.hidden);
  const cats: (DataCategory | null)[] = [];

  // hardscapes & water features
  {
    const rows: DataRow[] = [];
    const waterRows: DataRow[] = [];
    for (const o of objs) {
      if (o.type !== 'hardscape') continue;
      const area = pathArea(o.points, o.holes);
      const perim = pathLength(o.points, true);
      let surf = area,
        cop = 0;
      if (o.coping.enabled) {
        const pr = prepared(o);
        const inner = offsetShape(pr.outer, pr.holes, -o.coping.width);
        surf = inner.reduce((s, e) => s + Math.abs(areaOf(e.outer)) - e.holes.reduce((h, r) => h + Math.abs(areaOf(r)), 0), 0);
        cop = area - surf;
      }
      const isWater = !!o.water || o.kind === 'pool' || o.kind === 'spa' || o.kind === 'pond' || o.kind === 'stream';
      if (isWater) {
        const depth = o.water?.depth ?? (o.kind === 'pool' ? 1.5 : o.kind === 'spa' ? 0.9 : 0.7);
        const fillDepth = Math.max(0.1, depth - (o.water?.waterLevel ?? 0.14));
        const volM3 = surf * fillDepth;
        waterRows.push({
          key: o.id,
          label: nm(o) + ` (${o.water?.kind ?? o.kind})`,
          ids: [o.id],
          ref: o.surface.id,
          values: {
            area: A(surf),
            depth: L(depth),
            volume: V(volM3),
            copingLf: L(o.coping.enabled ? perim : 0),
            perimeter: L(perim),
          },
        });
        continue;
      }
      const depth = o.kind === 'bed' || o.kind === 'gravel' ? 3 * IN : o.thickness;
      rows.push({
        key: o.id,
        label: nm(o) + ` (${o.kind})`,
        ids: [o.id],
        ref: o.surface.id,
        values: { material: T(matName(o.surface.id)), area: A(surf), coping: A(cop), copingLf: L(o.coping.enabled ? perim : 0), perimeter: L(perim), volume: V(surf * depth) },
      });
    }
    cats.push(cat('hardscapes', 'Hardscapes', [['material', 'Material'], ['area', 'Area'], ['coping', 'Coping'], ['copingLf', 'Coping LF'], ['perimeter', 'Perimeter'], ['volume', 'Base / fill']], rows, ['area', 'coping', 'copingLf', 'perimeter', 'volume']));
    cats.push(cat('water', 'Water Features', [['area', 'Water Area'], ['depth', 'Depth'], ['volume', 'Volume'], ['copingLf', 'Coping LF'], ['perimeter', 'Perimeter']], waterRows, ['area', 'volume', 'copingLf', 'perimeter']));
  }
  // irrigation
  {
    const irrRows: DataRow[] = [];
    for (const o of objs) {
      if (o.type !== 'markup') continue;
      if (o.kind === 'irrigationPipe') {
        irrRows.push({
          key: o.id,
          label: `${o.name || 'Irrigation Pipe'}${o.pipeSize ? ` (${o.pipeSize})` : ''}`,
          ids: [o.id],
          values: { zone: T(o.zone ?? ''), length: L(pathLength(o.points, false)), heads: C(0), valves: C(0), flow: T('') },
        });
      } else if (o.kind === 'sprinkler') {
        irrRows.push({
          key: o.id,
          label: `${o.name || 'Sprinkler'} (${Math.round(o.sweep ?? 360)}°)`,
          ids: [o.id],
          values: { zone: T(o.zone ?? ''), length: L(0), heads: C(1), valves: C(0), flow: T(o.flowGpm ? `${o.flowGpm} GPM` : '') },
        });
      } else if (o.kind === 'irrigationValve') {
        irrRows.push({
          key: o.id,
          label: o.name || o.text || 'Irrigation Valve',
          ids: [o.id],
          values: { zone: T(o.zone ?? ''), length: L(0), heads: C(0), valves: C(1), flow: T('') },
        });
      }
    }
    cats.push(cat('irrigation', 'Irrigation', [['zone', 'Zone'], ['length', 'Pipe'], ['heads', 'Heads'], ['valves', 'Valves'], ['flow', 'Flow']], irrRows, ['length', 'heads', 'valves']));
  }
  // decks
  {
    const rows: DataRow[] = [];
    for (const o of objs) {
      if (o.type !== 'deck') continue;
      const area = pathArea(o.points, o.holes);
      const perim = pathLength(o.points, true);
      const boardsLf = (area / (o.boards.width + o.boards.gap)) * 1.1;
      const pr = prepared(o);
      const b = pr.bounds;
      const span = Math.max(b.maxX - b.minX, b.maxY - b.minY);
      const joists = Math.ceil(span / o.framing.joistSpacing) + 1;
      const posts = Math.max(4, Math.ceil(area / (o.framing.postSpacing * 3)) + 2);
      let railing = 0;
      if (o.railing.enabled) {
        const n = o.points.length;
        for (let i = 0; i < n; i++) if (!o.railing.skipEdges.includes(i)) railing += Math.hypot(o.points[(i + 1) % n].x - o.points[i].x, o.points[(i + 1) % n].y - o.points[i].y);
        railing -= o.stairs.reduce((s, st) => s + st.width, 0);
      }
      const risers = o.stairs.reduce((s) => s + Math.max(1, Math.ceil(o.height / 0.19)), 0);
      rows.push({
        key: o.id,
        label: nm(o),
        ids: [o.id],
        ref: o.boards.material.id,
        values: { material: T(matName(o.boards.material.id)), area: A(area), boards: L(boardsLf), joists: C(joists), posts: C(posts), railing: L(Math.max(0, railing)), fascia: L(o.fascia.enabled ? perim : 0), stairs: C(risers) },
      });
    }
    cats.push(cat('decks', 'Wood Decks', [['material', 'Boards'], ['area', 'Area'], ['boards', 'Board LF'], ['joists', 'Joists'], ['posts', 'Posts'], ['railing', 'Railing'], ['fascia', 'Fascia'], ['stairs', 'Steps']], rows, ['area', 'boards', 'joists', 'posts', 'railing', 'fascia', 'stairs']));
  }
  // walls & fences
  {
    const walls: DataRow[] = [];
    const fences: DataRow[] = [];
    for (const o of objs) {
      if (o.type !== 'wall') continue;
      const len = Math.max(0, pathLength(o.points, o.closed) - o.gates.reduce((s, g) => s + g.width, 0));
      if (o.kind === 'fence' || o.kind === 'railing') {
        fences.push({ key: o.id, label: nm(o) + ` (${o.fence.style})`, ids: [o.id], values: { height: L(o.height), length: L(len), posts: C(Math.ceil(len / o.fence.postSpacing) + 1 + o.gates.length), gates: C(o.gates.filter((g) => g.style !== 'opening').length) } });
      } else if (o.kind === 'hedge') {
        fences.push({ key: o.id, label: nm(o) + ' (hedge)', ids: [o.id], values: { height: L(o.height), length: L(len), posts: C(0), gates: C(0) } });
      } else {
        const face = len * o.height;
        const blocks = Math.ceil((face / (16 * IN * 8 * IN)) * 1.05);
        const pillars = o.pillars.enabled ? Math.round(len / o.pillars.spacing) + 1 : 0;
        walls.push({
          key: o.id,
          label: nm(o) + ` (${o.kind})`,
          ids: [o.id],
          ref: o.material.id,
          values: { material: T(matName(o.material.id)), height: L(o.height), length: L(len), face: A(face), blocks: C(blocks), cap: L(o.cap.enabled ? len : 0), pillars: C(pillars) },
        });
      }
    }
    cats.push(cat('walls', 'Walls', [['material', 'Material'], ['height', 'Height'], ['length', 'Length'], ['face', 'Face area'], ['blocks', 'Blocks 16×8'], ['cap', 'Cap LF'], ['pillars', 'Pillars']], walls, ['length', 'face', 'blocks', 'cap', 'pillars']));
    cats.push(cat('fences', 'Fences, Railings & Hedges', [['height', 'Height'], ['length', 'Length'], ['posts', 'Posts'], ['gates', 'Gates']], fences, ['length', 'posts', 'gates']));
  }
  // planters
  {
    const rows: DataRow[] = [];
    for (const o of objs) {
      if (o.type !== 'planter') continue;
      const area = pathArea(o.points, o.holes);
      const perim = pathLength(o.points, true);
      const pr = prepared(o);
      const inner = offsetShape(pr.outer, pr.holes, -o.wallThickness).reduce((s, e) => s + Math.abs(areaOf(e.outer)), 0);
      const depth = Math.max(0.05, Math.abs(o.height) - o.fillDepth);
      rows.push({ key: o.id, label: nm(o), ids: [o.id], ref: o.fill.id, values: { fill: T(matName(o.fill.id)), area: A(inner), volume: V(inner * depth), wall: A(perim * Math.abs(o.height)), curb: L(o.curb.enabled ? perim : 0) } });
    }
    cats.push(cat('planters', 'Planters', [['fill', 'Fill'], ['area', 'Planting area'], ['volume', 'Fill volume'], ['wall', 'Wall face'], ['curb', 'Curb LF']], rows, ['area', 'volume', 'wall', 'curb']));
  }
  // pergolas
  {
    const rows: DataRow[] = [];
    for (const o of objs) {
      if (o.type !== 'pergola') continue;
      const area = pathArea(o.points);
      const pr = prepared(o);
      const b = pr.bounds;
      const span = Math.max(b.maxX - b.minX, b.maxY - b.minY);
      rows.push({ key: o.id, label: nm(o), ids: [o.id], ref: o.material.id, values: { area: A(area), posts: C(pergolaPosts(o).length), rafters: C(Math.round(span / o.rafters.spacing) + 1), beams: L(pathLength(o.points, true) / 2 + o.beams.overhang * 4), cover: T(o.cover.kind) } });
    }
    cats.push(cat('pergolas', 'Pergolas & Covers', [['area', 'Footprint'], ['posts', 'Posts'], ['rafters', 'Rafters'], ['beams', 'Beam LF'], ['cover', 'Cover']], rows, ['area', 'posts', 'rafters', 'beams']));
  }
  // staircases
  {
    const rows: DataRow[] = [];
    for (const o of objs) {
      if (o.type === 'stairs') {
        const ok = o.riser >= 4 * IN && o.riser <= 7.75 * IN && o.tread >= 10 * IN;
        rows.push({ key: o.id, label: nm(o), ids: [o.id], ref: o.material.id, values: { steps: C(o.steps), riser: L(o.riser), tread: L(o.tread), width: L(o.width), rise: L(o.steps * o.riser) }, warning: ok ? undefined : 'Riser should be 4"–7¾" and tread at least 10"' });
      }
      if (o.type === 'deck')
        for (const st of o.stairs) {
          const top = site.deckTop(o);
          const n = Math.max(1, Math.ceil((top - site.terrain.baseAt(prepared(o).centroid.x, prepared(o).centroid.y)) / 0.19));
          rows.push({ key: o.id + st.id, label: nm(o) + ' stairs', ids: [o.id], values: { steps: C(n), riser: L(o.height / n), tread: L(0.28), width: L(st.width), rise: L(o.height) } });
        }
    }
    cats.push(cat('staircases', 'Staircases', [['steps', 'Risers'], ['riser', 'Riser'], ['tread', 'Tread'], ['width', 'Width'], ['rise', 'Total rise']], rows, ['steps']));
  }
  // scoring
  {
    const rows: DataRow[] = [];
    for (const o of objs) {
      if (o.type !== 'hardscape') continue;
      let lf = o.scoring.lines.reduce((s, l) => s + Math.hypot(l.b.x - l.a.x, l.b.y - l.a.y), 0);
      if (o.scoring.grid > 0.3) lf += (pathArea(o.points) / o.scoring.grid) * 2;
      if (lf > 0) rows.push({ key: o.id, label: nm(o), ids: [o.id], values: { length: L(lf) } });
    }
    cats.push(cat('scoring', 'Concrete Scoring', [['length', 'Score / joint LF']], rows, ['length']));
  }
  // kitchens
  {
    const rows: DataRow[] = [];
    for (const o of objs) {
      if (o.type !== 'kitchen') continue;
      const len = pathLength(o.points, false);
      const fp = kitchenFootprint(o);
      rows.push({ key: o.id, label: nm(o), ids: [o.id], ref: o.counter.id, values: { counter: T(matName(o.counter.id)), length: L(len), top: A(fp ? Math.abs(areaOf(fp.outer)) : len * o.depth), face: A(len * o.height * 1.6) } });
    }
    cats.push(cat('kitchens', 'Outdoor Kitchens', [['counter', 'Countertop'], ['length', 'Length'], ['top', 'Counter area'], ['face', 'Veneer face']], rows, ['length', 'top', 'face']));
  }
  // house
  {
    const rows: DataRow[] = [];
    for (const o of objs) {
      if (o.type !== 'house') continue;
      const area = pathArea(o.points);
      const roofArea = area * Math.sqrt(1 + o.roof.pitch * o.roof.pitch) * 1.12;
      rows.push({ key: o.id, label: nm(o), ids: [o.id], values: { footprint: A(area), roof: A(o.roof.style === 'none' ? 0 : roofArea), doors: C(o.openings.filter((x) => x.sill === 0).length), windows: C(o.openings.filter((x) => x.sill > 0).length) } });
    }
    cats.push(cat('house', 'House', [['footprint', 'Footprint'], ['roof', 'Roof area'], ['doors', 'Doors'], ['windows', 'Windows']], rows, ['footprint', 'roof']));
  }
  // property line
  {
    const rows: DataRow[] = [];
    for (const o of objs) {
      if (o.type !== 'propertyLine') continue;
      rows.push({ key: o.id, label: nm(o), ids: [o.id], values: { perimeter: L(pathLength(o.points, o.closed)), area: A(o.closed ? pathArea(o.points) : 0) } });
    }
    cats.push(cat('propertyLine', 'Property Line', [['perimeter', 'Perimeter'], ['area', 'Lot area']], rows, []));
  }
  // plants (schedule grouped by species + container)
  {
    const groups = new Map<string, DataRow>();
    for (const o of objs) {
      if (o.type !== 'plant') continue;
      const key = o.species + '|' + o.container;
      let g = groups.get(key);
      const d = getPlantDef(o.species);
      if (!g) {
        g = { key, label: d?.common ?? o.species, ids: [], ref: o.species, values: { botanical: T(d?.botanical ?? ''), container: T(getContainerSize(o.container)?.label ?? o.container), qty: C(0), spacing: L(d?.spread ?? 0) } };
        groups.set(key, g);
      }
      g.ids.push(o.id);
      (g.values.qty.v as number)++;
      g.values.qty = C((g.values.qty.v as number) + 0);
    }
    cats.push(cat('plants', 'Plant Schedule', [['botanical', 'Botanical name'], ['container', 'Size'], ['qty', 'Qty'], ['spacing', 'Mature spread']], [...groups.values()].sort((a, b) => a.label.localeCompare(b.label)), ['qty']));
  }
  // objects & lighting
  {
    const groups = new Map<string, DataRow>();
    const lights = new Map<string, DataRow>();
    for (const o of objs) {
      if (o.type === 'item') {
        const d = getItemDef(o.item);
        const target = d?.light ? lights : groups;
        let g = target.get(o.item);
        if (!g) {
          g = { key: o.item, label: d?.name ?? o.item, ids: [], ref: o.item, values: { category: T(d?.category ?? ''), qty: C(0) } };
          target.set(o.item, g);
        }
        g.ids.push(o.id);
        g.values.qty = C((g.values.qty.v as number) + 1);
      }
      if (o.type === 'stringLights') {
        const len = pathLength(o.points, false);
        lights.set(o.id, { key: o.id, label: 'String lights', ids: [o.id], values: { category: T(`${Math.round(len / FT)} ft run`), qty: C(Math.floor(len / o.spacing) + 1) } });
      }
    }
    cats.push(cat('objects', 'Objects & Furniture', [['category', 'Category'], ['qty', 'Qty']], [...groups.values()], ['qty']));
    cats.push(cat('lighting', 'Lighting', [['category', 'Type'], ['qty', 'Fixtures']], [...lights.values()], ['qty']));
  }
  // markup lines by layer
  {
    const rows = new Map<string, DataRow>();
    for (const o of objs) {
      if (o.type !== 'markup' || o.kind !== 'line') continue;
      const layer = project.layers.find((l) => l.id === o.layer);
      let r = rows.get(o.layer);
      if (!r) {
        r = { key: o.layer, label: layer?.name ?? o.layer, ids: [], values: { length: L(0) } };
        rows.set(o.layer, r);
      }
      r.ids.push(o.id);
      r.values.length = L((r.values.length.v as number) + pathLength(o.points, false));
    }
    cats.push(cat('markup', 'Utility Runs (Construction Markup)', [['length', 'Length']], [...rows.values()], ['length']));
  }
  // terrain (only for full project data)
  if (!only) {
    const cf = site.terrain.cutFill();
    let covered = 0;
    for (const o of objs) if (o.type === 'hardscape' || o.type === 'deck' || o.type === 'house' || o.type === 'planter') covered += pathArea(o.points);
    const lawn = Math.max(0, project.site.width * project.site.depth - covered);
    const lawnHs = objs.filter((o) => o.type === 'hardscape' && o.kind === 'lawn').reduce((s, o) => s + pathArea((o as any).points), 0);
    cats.push(
      cat(
        'terrain',
        'Terrain & Grading',
        [['value', 'Quantity']],
        [
          { key: 'cut', label: 'Cut (excavation)', ids: [], values: { value: V(cf.cut) } },
          { key: 'fill', label: 'Fill', ids: [], values: { value: V(cf.fill) } },
          { key: 'lawn', label: 'Open lawn (approx.)', ids: [], values: { value: A(lawn) } },
          ...(lawnHs ? [{ key: 'sod', label: 'Drawn lawn areas', ids: [], values: { value: A(lawnHs) } }] : []),
        ],
        [],
      ),
    );
  }
  void tessellate;
  return { categories: cats.filter(Boolean) as DataCategory[] };
}

function areaOf(r: { x: number; y: number }[]) {
  let a = 0;
  for (let i = 0; i < r.length; i++) {
    const p = r[i],
      q = r[(i + 1) % r.length];
    a += p.x * q.y - q.x * p.y;
  }
  return a / 2;
}

// ------------------------------------------------------------------ estimate
export interface PriceDef {
  key: string;
  label: string;
  unit: 'sqft' | 'lf' | 'cuyd' | 'ea';
  price: number;
}

/** Default installed unit prices (USD, rough industry averages; edit to match your pricing). */
export const DEFAULT_PRICES: Record<string, PriceDef> = {
  'hardscape:pavers': { key: 'hardscape:pavers', label: 'Paver patio / walk', unit: 'sqft', price: 22 },
  'hardscape:concrete': { key: 'hardscape:concrete', label: 'Concrete flatwork', unit: 'sqft', price: 10 },
  'hardscape:stone': { key: 'hardscape:stone', label: 'Natural stone', unit: 'sqft', price: 32 },
  'hardscape:lawn': { key: 'hardscape:lawn', label: 'Sod', unit: 'sqft', price: 1.6 },
  'hardscape:mulch': { key: 'hardscape:mulch', label: 'Mulch bed', unit: 'sqft', price: 3 },
  'hardscape:gravel': { key: 'hardscape:gravel', label: 'Gravel area', unit: 'sqft', price: 5 },
  'hardscape:coping': { key: 'hardscape:coping', label: 'Coping / border', unit: 'lf', price: 38 },
  'deck:surface': { key: 'deck:surface', label: 'Wood deck (framed, installed)', unit: 'sqft', price: 55 },
  'deck:railing': { key: 'deck:railing', label: 'Deck railing', unit: 'lf', price: 75 },
  'wall:face': { key: 'wall:face', label: 'Masonry / block wall', unit: 'sqft', price: 48 },
  'wall:cap': { key: 'wall:cap', label: 'Wall cap', unit: 'lf', price: 30 },
  'fence:lf': { key: 'fence:lf', label: 'Fence', unit: 'lf', price: 42 },
  'fence:gate': { key: 'fence:gate', label: 'Gate', unit: 'ea', price: 650 },
  'planter:wall': { key: 'planter:wall', label: 'Planter wall', unit: 'sqft', price: 45 },
  'planter:fill': { key: 'planter:fill', label: 'Planting soil', unit: 'cuyd', price: 70 },
  'pergola:area': { key: 'pergola:area', label: 'Pergola', unit: 'sqft', price: 70 },
  'kitchen:lf': { key: 'kitchen:lf', label: 'Outdoor kitchen island', unit: 'lf', price: 900 },
  'stairs:step': { key: 'stairs:step', label: 'Steps (per riser)', unit: 'ea', price: 450 },
  'grading:cuyd': { key: 'grading:cuyd', label: 'Grading (cut + fill)', unit: 'cuyd', price: 55 },
  'plant:small': { key: 'plant:small', label: 'Plants, 1–3 gal', unit: 'ea', price: 25 },
  'plant:medium': { key: 'plant:medium', label: 'Plants, 5–7 gal', unit: 'ea', price: 65 },
  'plant:large': { key: 'plant:large', label: 'Plants, 15 gal', unit: 'ea', price: 180 },
  'plant:tree': { key: 'plant:tree', label: 'Trees, box / B&B', unit: 'ea', price: 650 },
  'light:fixture': { key: 'light:fixture', label: 'Light fixture (installed)', unit: 'ea', price: 285 },
  'water:pool': { key: 'water:pool', label: 'Pool / Spa (installed)', unit: 'sqft', price: 145 },
  'water:pond': { key: 'water:pond', label: 'Pond / Stream', unit: 'sqft', price: 42 },
  'irrigation:pipe': { key: 'irrigation:pipe', label: 'Irrigation pipe', unit: 'lf', price: 4.5 },
  'irrigation:head': { key: 'irrigation:head', label: 'Sprinkler head', unit: 'ea', price: 45 },
  'irrigation:valve': { key: 'irrigation:valve', label: 'Irrigation valve', unit: 'ea', price: 165 },
  'object:allowance': { key: 'object:allowance', label: 'Furnishings / fixtures allowance', unit: 'ea', price: 0 },
};

let accountPriceList: Record<string, number> = {};

/** A price list with only known keys and sensible numbers (Settings → Price list, and what the account stores). */
export function cleanPrices(p: unknown): Record<string, number> {
  if (!p || typeof p !== 'object' || Array.isArray(p)) return {};
  const out: Record<string, number> = {};
  for (const [k, v] of Object.entries(p as Record<string, unknown>)) {
    if (DEFAULT_PRICES[k] && k !== 'object:allowance' && typeof v === 'number' && Number.isFinite(v) && v >= 0 && v < 1_000_000) out[k] = v;
  }
  return out;
}

/** Settings → Price list: the account's own unit prices, used where a design has no price of its own. */
export function setAccountPrices(p: unknown): void {
  accountPriceList = cleanPrices(p);
}

export function accountPrices(): Record<string, number> {
  return accountPriceList;
}

/** The unit price for an estimate line: the design's own, else the account's price list, else the default. */
export function unitPriceFor(projectPrices: Record<string, number> | undefined, key: string): number | undefined {
  return projectPrices?.[key] ?? accountPriceList[key] ?? DEFAULT_PRICES[key]?.price;
}

const SQFT = FT * FT;
const CUYD = 0.764555;

function hardscapeKey(o: AnyObject): string {
  if (o.type !== 'hardscape') return '';
  if (o.water || o.kind === 'pool' || o.kind === 'spa') return 'water:pool';
  if (o.kind === 'pond' || o.kind === 'stream') return 'water:pond';
  if (o.kind === 'lawn') return 'hardscape:lawn';
  if (o.kind === 'bed') return 'hardscape:mulch';
  if (o.kind === 'gravel') return 'hardscape:gravel';
  const c = getMaterialDef(o.surface.id)?.category;
  if (c === 'concrete') return 'hardscape:concrete';
  if (c === 'natural-stone' || c === 'tile') return 'hardscape:stone';
  return 'hardscape:pavers';
}

export function computeEstimate(project: Project, site: SiteModel): EstimateLine[] {
  const qty = new Map<string, number>();
  const add = (k: string, v: number) => qty.set(k, (qty.get(k) ?? 0) + v);
  for (const o of project.objects) {
    if (o.hidden) continue;
    switch (o.type) {
      case 'hardscape':
        add(hardscapeKey(o), pathArea(o.points, o.holes) / SQFT);
        if (o.coping.enabled) add('hardscape:coping', pathLength(o.points, true) / FT);
        break;
      case 'deck': {
        add('deck:surface', pathArea(o.points, o.holes) / SQFT);
        if (o.railing.enabled) add('deck:railing', pathLength(o.points, true) / FT);
        for (const _ of o.stairs) add('stairs:step', Math.max(1, Math.ceil(o.height / 0.19)));
        break;
      }
      case 'wall': {
        // Gate openings aren't built as fence or wall (the Data drawer leaves them out too); gates are priced each.
        const len = Math.max(0, pathLength(o.points, o.closed) - o.gates.reduce((s, g) => s + g.width, 0));
        const gates = o.gates.filter((g) => g.style !== 'opening').length;
        if (o.kind === 'fence' || o.kind === 'railing') {
          add('fence:lf', len / FT);
          add('fence:gate', gates);
        } else if (o.kind !== 'hedge') {
          add('wall:face', (len * o.height) / SQFT);
          if (o.cap.enabled) add('wall:cap', len / FT);
          add('fence:gate', gates);
        }
        break;
      }
      case 'planter':
        add('planter:wall', (pathLength(o.points, true) * Math.abs(o.height)) / SQFT);
        add('planter:fill', (pathArea(o.points) * Math.max(0.05, Math.abs(o.height) - o.fillDepth)) / CUYD);
        break;
      case 'pergola':
        add('pergola:area', pathArea(o.points) / SQFT);
        break;
      case 'kitchen':
        add('kitchen:lf', pathLength(o.points, false) / FT);
        break;
      case 'stairs':
        add('stairs:step', o.steps);
        break;
      case 'plant': {
        // Trees already on the property (estimated during capture or a Field visit) aren't bought, so aren't priced.
        if (o.estimatedExisting) break;
        const c = o.container;
        add(c.includes('box') || c === 'bb' ? 'plant:tree' : c === '15gal' ? 'plant:large' : c === '5gal' || c === '7gal' ? 'plant:medium' : 'plant:small', 1);
        break;
      }
      case 'item': {
        const d = getItemDef(o.item);
        add(d?.light ? 'light:fixture' : 'object:allowance', 1);
        break;
      }
      case 'stringLights':
        add('light:fixture', 1);
        break;
      case 'markup':
        if (o.kind === 'irrigationPipe') add('irrigation:pipe', pathLength(o.points, false) / FT);
        else if (o.kind === 'sprinkler') add('irrigation:head', 1);
        else if (o.kind === 'irrigationValve') add('irrigation:valve', 1);
        break;
    }
  }
  const cf = site.terrain.cutFill();
  if (cf.cut + cf.fill > 0.5) add('grading:cuyd', (cf.cut + cf.fill) / CUYD);
  const lines: EstimateLine[] = [];
  for (const [k, q] of qty) {
    const def = DEFAULT_PRICES[k];
    if (!def || q <= 0) continue;
    const price = unitPriceFor(project.prices, k) ?? def.price;
    const rq = def.unit === 'ea' ? Math.round(q) : Math.round(q * 10) / 10;
    lines.push({ key: k, label: def.label, qty: rq, unit: def.unit, unitPrice: price, total: rq * price, category: k.split(':')[0] });
  }
  for (const item of project.customEstimateItems ?? []) {
    lines.push({
      key: `custom:${item.id}`,
      label: item.label,
      qty: item.qty,
      unit: item.unit,
      unitPrice: item.unitPrice,
      total: item.qty * item.unitPrice,
      category: item.category || 'custom',
    });
  }
  return lines.sort((a, b) => a.category.localeCompare(b.category));
}
