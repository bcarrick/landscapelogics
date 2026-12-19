// Smart Auto-Populate Planting Bed Engine
// Generates layered, zone-aware, sun-aware, color-harmonized architectural planting designs
// inside any planting bed, lawn, gravel area, or raised planter polygon.
import type { HardscapeObj, PlanterObj, PlantObj, Project, Vec2 } from '../model/types';
import type { SiteModel } from '../model/site';
import { prepared } from '../model/site';
import { PLANTS, getPlantDef } from './catalog';
import type { PlantDef } from './types';
import { newPlant } from '../model/defaults';
import { boundsOf, closestOnSegment, dist, pathArea, pointInPolygon, tessellate } from '../geom/path';
import { computeSunMap } from '../analysis/siteAnalysis';
import { unitPriceFor } from '../data/smartData';

export type AutoPopulateStyle =
  | 'modern'
  | 'pollinator'
  | 'mediterranean'
  | 'poolside'
  | 'estate'
  | 'shade-woodland'
  | 'four-season'
  | 'low-maintenance'
  | 'xeriscape'
  | 'privacy-screen';

export type AutoPopulateOrientation = 'auto' | 'island' | 'north' | 'south' | 'east' | 'west';
export type AutoPopulatePattern = 'drifts' | 'organic' | 'formal';
export type ColorHarmony = 'all' | 'whites-greens' | 'purples-blues' | 'warm-sunset' | 'pinks-pastels';
export type ContainerTier = 'budget' | 'standard' | 'impact';
export type PlantLayerRole = 'accent' | 'back' | 'mid' | 'front';

export interface AutoPopulateStyleMeta {
  id: AutoPopulateStyle;
  label: string;
  tagline: string;
  accentHex: string;
}

export const AUTO_POPULATE_STYLES: AutoPopulateStyleMeta[] = [
  { id: 'modern', label: 'Modern Architectural', tagline: 'Grasses, clean evergreen forms, crisp texture', accentHex: '#58b368' },
  { id: 'pollinator', label: 'Pollinator & Native', tagline: 'Nectar perennials, flowering shrubs & airy grasses', accentHex: '#f59f00' },
  { id: 'four-season', label: '4-Season Interest', tagline: 'Spring-to-fall blooms, fall color & winter backbone', accentHex: '#e8590c' },
  { id: 'estate', label: 'Classic Estate', tagline: 'Hydrangeas, boxwoods, roses & refined symmetry', accentHex: '#ae3ec9' },
  { id: 'mediterranean', label: 'Mediterranean', tagline: 'Drought-wise aromatic herbs, lavender & silver foliage', accentHex: '#7950f2' },
  { id: 'poolside', label: 'Poolside Resort', tagline: 'Clean palms, tropicals & non-messy lush evergreens', accentHex: '#15aabf' },
  { id: 'shade-woodland', label: 'Shade Woodland', tagline: 'Ferns, woodland perennials & filtered-light shrubs', accentHex: '#2f9e44' },
  { id: 'low-maintenance', label: 'Low-Maint Evergreen', tagline: 'Year-round evergreen structure with minimal upkeep', accentHex: '#37b24d' },
  { id: 'xeriscape', label: 'Xeriscape / Desert', tagline: 'Agaves, cacti, succulents & zero-fuss arid grasses', accentHex: '#d9480f' },
  { id: 'privacy-screen', label: 'Living Privacy Screen', tagline: 'Tall conifer/hedge backdrop layered with soft borders', accentHex: '#1c7ed6' },
];

export interface AutoPopulateOptions {
  style: AutoPopulateStyle;
  orientation: AutoPopulateOrientation;
  pattern: AutoPopulatePattern;
  colorHarmony: ColorHarmony;
  layers: Record<PlantLayerRole, boolean>;
  useZone: boolean;
  zoneOverride: number | null;
  sun: 'auto-sunmap' | 'any' | 'full' | 'part' | 'shade';
  water: 'any' | 'low' | 'medium' | 'high';
  minEvergreenPct: number;
  /** 0.65 = lush/tight, 0.85 = balanced, 1.15 = generous mature room */
  density: number;
  /** Target distinct species count (3..12) */
  maxSpecies: number;
  containerTier: ContainerTier;
  /** Inset distance from bed edges in meters */
  edgeMargin: number;
  /** Optional max budget for this bed ($0 or null = unlimited) */
  maxBudget: number | null;
  pinnedSpecies: string[];
  excludedSpecies: string[];
  replaceExisting: boolean;
  seed: number;
}

export function defaultAutoPopulateOptions(project: Project): AutoPopulateOptions {
  return {
    style: 'four-season',
    orientation: 'auto',
    pattern: 'drifts',
    colorHarmony: 'all',
    layers: { accent: true, back: true, mid: true, front: true },
    useZone: project.site.zone !== null,
    zoneOverride: project.site.zone,
    sun: 'auto-sunmap',
    water: 'any',
    minEvergreenPct: 35,
    density: 0.85,
    maxSpecies: 6,
    containerTier: 'standard',
    edgeMargin: 0.28,
    maxBudget: null,
    pinnedSpecies: [],
    excludedSpecies: [],
    replaceExisting: true,
    seed: 101,
  };
}

export interface AutoPopulateSpeciesSummary {
  speciesId: string;
  def: PlantDef;
  layer: PlantLayerRole;
  count: number;
  container: string;
  unitPrice: number;
  subtotal: number;
}

export interface AutoPopulateResult {
  placements: PlantObj[];
  placementLayers: PlantLayerRole[];
  summary: AutoPopulateSpeciesSummary[];
  totalCount: number;
  totalCost: number;
  evergreenPct: number;
  bedArea: number;
  detectedSunHours: number | null;
  detectedBackLabel: string;
  existingInsideIds: string[];
  outer: Vec2[];
  holes: Vec2[][];
  backVec: Vec2 | null;
  warnings: string[];
}

// Deterministic PRNG (Mulberry32)
function mulberry32(seed: number): () => number {
  let a = seed >>> 0;
  return () => {
    a |= 0;
    a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function hexToHsl(hex: string): { h: number; s: number; l: number } {
  const clean = hex.replace('#', '');
  const num = parseInt(clean.length === 3 ? clean.split('').map((c) => c + c).join('') : clean, 16);
  const r = ((num >> 16) & 255) / 255;
  const g = ((num >> 8) & 255) / 255;
  const b = (num & 255) / 255;
  const max = Math.max(r, g, b);
  const min = Math.min(r, g, b);
  const l = (max + min) / 2;
  if (max === min) return { h: 0, s: 0, l };
  const d = max - min;
  const s = l > 0.5 ? d / (2 - max - min) : d / (max + min);
  let h = 0;
  if (max === r) h = (g - b) / d + (g < b ? 6 : 0);
  else if (max === g) h = (b - r) / d + 2;
  else h = (r - g) / d + 4;
  return { h: h * 60, s, l };
}

function matchesColorHarmony(def: PlantDef, harmony: ColorHarmony): number {
  if (harmony === 'all') return 1;
  if (!def.flower) {
    // Non-flowering foliage always harmonizes well, especially with whites-greens
    return harmony === 'whites-greens' ? 1.35 : 0.95;
  }
  const { h, s, l } = hexToHsl(def.flower);
  if (harmony === 'whites-greens') {
    if (l > 0.82 || s < 0.2 || (h >= 75 && h <= 165)) return 1.6;
    return 0.25;
  }
  if (harmony === 'purples-blues') {
    if (h >= 190 && h <= 300) return 1.7;
    if (l > 0.85 || s < 0.18) return 1.15; // whites complement blues/purples
    return 0.25;
  }
  if (harmony === 'warm-sunset') {
    if (h <= 65 || h >= 340) return 1.7;
    return 0.22;
  }
  if (harmony === 'pinks-pastels') {
    if ((h >= 295 || h <= 20) && l >= 0.48) return 1.7;
    if (l > 0.84) return 1.2;
    return 0.28;
  }
  return 1;
}

function matchesSun(def: PlantDef, target: 'any' | 'full' | 'part' | 'shade'): number {
  if (target === 'any') return 1;
  if (target === 'full') {
    if (def.sun === 'full') return 1.4;
    if (def.sun === 'full-part') return 1.25;
    if (def.sun === 'part') return 0.55;
    return 0.05;
  }
  if (target === 'part') {
    if (def.sun === 'part' || def.sun === 'full-part' || def.sun === 'part-shade') return 1.4;
    return 0.45;
  }
  // shade
  if (def.sun === 'shade') return 1.5;
  if (def.sun === 'part-shade') return 1.35;
  if (def.sun === 'part') return 0.9;
  if (def.sun === 'full-part') return 0.35;
  return 0.04;
}

function pickContainer(def: PlantDef, tier: ContainerTier): string {
  const list = def.containers && def.containers.length ? def.containers : ['5gal'];
  if (tier === 'budget') return list[0];
  if (tier === 'impact') return list[list.length - 1];
  return list[Math.floor((list.length - 1) / 2)];
}

export function estimatePlantPrice(container: string, project: Project): number {
  const key =
    container.includes('box') || container === 'bb'
      ? 'plant:tree'
      : container === '15gal'
        ? 'plant:large'
        : container === '5gal' || container === '7gal'
          ? 'plant:medium'
          : 'plant:small';
  return unitPriceFor(project.prices, key) ?? 55;
}

function classifyRole(def: PlantDef): PlantLayerRole | null {
  if (def.category === 'vine') return null; // vines require trellis/wall support
  if (
    def.category === 'ornamental-tree' ||
    def.category === 'palm' ||
    def.category === 'shade-tree' ||
    def.category === 'evergreen-tree' ||
    def.category === 'fruit-tree' ||
    (def.category === 'conifer' && def.height >= 3.2)
  ) {
    // Prefer compact ornamental / specimen trees for planting beds
    if (def.height <= 9.5) return 'accent';
    return null;
  }
  if (
    def.height >= 1.65 ||
    def.category === 'hedge' ||
    def.category === 'bamboo' ||
    (def.category === 'conifer' && def.height >= 1.4)
  ) {
    return 'back';
  }
  if (def.height >= 0.65 && def.category !== 'groundcover') {
    return 'mid';
  }
  return 'front';
}

function scoreForStyle(def: PlantDef, style: AutoPopulateStyle): number {
  const tags = new Set((def.tags ?? []).map((t) => t.toLowerCase()));
  let s = 1.0;

  switch (style) {
    case 'modern':
      if (def.category === 'grass' || def.category === 'topiary' || def.category === 'hedge') s *= 2.3;
      if (def.category === 'succulent' || def.form === 'spiky' || def.form === 'boxwood' || def.form === 'columnar-conifer') s *= 1.9;
      if (def.evergreen) s *= 1.45;
      if (def.category === 'rose' || def.category === 'annual') s *= 0.4;
      break;
    case 'pollinator':
      if (def.category === 'perennial' || def.category === 'flowering-shrub') s *= 2.4;
      if (def.category === 'grass') s *= 1.6;
      if (def.flower && def.bloom && def.bloom.length >= 2) s *= 1.8;
      if (tags.has('pollinator') || tags.has('native') || tags.has('butterfly') || tags.has('hummingbird')) s *= 2.0;
      if (def.category === 'topiary' || def.category === 'cactus') s *= 0.3;
      break;
    case 'mediterranean':
      if (def.water === 'low') s *= 2.5;
      else if (def.water === 'high') s *= 0.15;
      if (def.category === 'succulent' || def.category === 'grass' || def.category === 'perennial' || def.category === 'shrub') s *= 1.5;
      if (tags.has('mediterranean') || tags.has('drought') || tags.has('aromatic') || tags.has('silver')) s *= 2.2;
      if (def.id.includes('lavender') || def.id.includes('rosemary') || def.id.includes('olive') || def.id.includes('cypress') || def.id.includes('sage') || def.id.includes('agave')) s *= 2.5;
      break;
    case 'poolside':
      if (def.category === 'palm' || def.category === 'tropical' || def.category === 'grass') s *= 2.8;
      if (def.evergreen) s *= 1.8;
      if (def.category === 'rose' || def.category === 'cactus') s *= 0.12; // no thorns by bare feet!
      if (tags.has('tropical') || tags.has('poolside') || tags.has('clean')) s *= 1.9;
      break;
    case 'estate':
      if (def.category === 'hedge' || def.category === 'topiary' || def.category === 'flowering-shrub' || def.category === 'rose') s *= 2.4;
      if (def.category === 'ornamental-tree') s *= 1.8;
      if (def.id.includes('boxwood') || def.id.includes('hydrangea') || def.id.includes('rose') || def.id.includes('japanese-maple') || def.id.includes('hosta')) s *= 2.2;
      if (def.category === 'cactus' || def.category === 'succulent') s *= 0.15;
      break;
    case 'shade-woodland':
      if (def.sun === 'shade' || def.sun === 'part-shade') s *= 2.8;
      else if (def.sun === 'full') s *= 0.12;
      if (def.category === 'fern' || def.category === 'groundcover' || def.category === 'perennial' || def.category === 'flowering-shrub') s *= 1.8;
      break;
    case 'four-season':
      if (def.evergreen) s *= 1.45;
      if (def.fall) s *= 1.75;
      if (def.flower && def.bloom && def.bloom.length >= 2) s *= 1.7;
      if (def.category === 'ornamental-tree' || def.category === 'flowering-shrub' || def.category === 'grass' || def.category === 'perennial') s *= 1.5;
      break;
    case 'low-maintenance':
      if (def.evergreen) s *= 2.5;
      if (def.water === 'low') s *= 1.9;
      else if (def.water === 'high') s *= 0.25;
      if (def.category === 'shrub' || def.category === 'grass' || def.category === 'groundcover' || def.category === 'conifer') s *= 1.7;
      if (def.category === 'annual' || def.category === 'rose') s *= 0.25;
      break;
    case 'xeriscape':
      if (def.water === 'low') s *= 3.2;
      else if (def.water === 'medium') s *= 0.4;
      else s *= 0.05;
      if (def.category === 'succulent' || def.category === 'cactus' || def.category === 'grass') s *= 2.5;
      break;
    case 'privacy-screen':
      if (def.category === 'conifer' || def.category === 'evergreen-tree' || def.category === 'hedge' || def.category === 'bamboo') s *= 2.8;
      if (def.evergreen) s *= 1.9;
      if (def.form === 'columnar-conifer' || def.form === 'pyramidal-conifer' || def.form === 'hedge-block') s *= 1.8;
      break;
  }

  return s;
}

/** Determine the unit vector pointing FROM the front of the bed TOWARD the back (tallest edge). */
function detectBackDirection(
  bed: HardscapeObj | PlanterObj,
  outer: Vec2[],
  project: Project,
  orientation: AutoPopulateOrientation,
): { vec: Vec2 | null; label: string } {
  if (orientation === 'island') return { vec: null, label: 'Island (tall center)' };
  if (orientation === 'north') return { vec: { x: 0, y: 1 }, label: 'North edge tall' };
  if (orientation === 'south') return { vec: { x: 0, y: -1 }, label: 'South edge tall' };
  if (orientation === 'east') return { vec: { x: 1, y: 0 }, label: 'East edge tall' };
  if (orientation === 'west') return { vec: { x: -1, y: 0 }, label: 'West edge tall' };

  // Auto-detect nearest house wall or fence/retaining wall relative to bed centroid
  const b = boundsOf(outer);
  const cx = (b.minX + b.maxX) / 2;
  const cy = (b.minY + b.maxY) / 2;
  const center = { x: cx, y: cy };

  let bestD = Infinity;
  let bestPt: Vec2 | null = null;
  let bestSource = '';

  for (const o of project.objects) {
    if (o.hidden || o.id === bed.id) continue;
    if (o.type === 'house' || o.type === 'wall') {
      const pts = tessellate(o.points, o.type === 'house' ? true : o.closed);
      const segs = o.type === 'house' || o.closed ? pts.length : pts.length - 1;
      for (let i = 0; i < segs; i++) {
        const a = pts[i];
        const bb = pts[(i + 1) % pts.length];
        const hit = closestOnSegment(center, a, bb);
        // Slightly prioritize houses over fences when distance is similar
        const weighted = o.type === 'house' ? hit.d * 0.82 : hit.d;
        if (weighted < bestD) {
          bestD = weighted;
          bestPt = hit.point;
          bestSource = o.type === 'house' ? 'Auto (tall along house)' : 'Auto (tall along wall/fence)';
        }
      }
    }
  }

  const maxSpan = Math.max(b.maxX - b.minX, b.maxY - b.minY);
  if (bestPt && bestD < Math.max(9.0, maxSpan * 1.4)) {
    const dx = bestPt.x - cx;
    const dy = bestPt.y - cy;
    const len = Math.hypot(dx, dy);
    if (len > 0.15) {
      return { vec: { x: dx / len, y: dy / len }, label: bestSource };
    }
  }

  // Fallback: if bed is roughly square/isolated, treat as island; otherwise tall toward north
  const aspect = (b.maxX - b.minX) / Math.max(0.1, b.maxY - b.minY);
  if (aspect > 0.65 && aspect < 1.55) {
    return { vec: null, label: 'Auto (island center tall)' };
  }
  return { vec: { x: 0, y: 1 }, label: 'Auto (north edge tall)' };
}

function minEdgeDistance(p: Vec2, outer: Vec2[], holes: Vec2[][]): number {
  let best = Infinity;
  const checkRing = (ring: Vec2[]) => {
    for (let i = 0; i < ring.length; i++) {
      const a = ring[i];
      const b = ring[(i + 1) % ring.length];
      const d = closestOnSegment(p, a, b).d;
      if (d < best) best = d;
    }
  };
  checkRing(outer);
  for (const h of holes) checkRing(h);
  return best;
}

function insideBed(p: Vec2, outer: Vec2[], holes: Vec2[][]): boolean {
  if (!pointInPolygon(p, outer)) return false;
  for (const h of holes) {
    if (pointInPolygon(p, h)) return false;
  }
  return true;
}

/** Generate a complete layered architectural planting layout for a bed or planter. */
export function generateAutoPopulate(
  project: Project,
  site: SiteModel,
  bed: HardscapeObj | PlanterObj,
  opts: AutoPopulateOptions,
): AutoPopulateResult {
  const rng = mulberry32(opts.seed || 1);
  const pr = prepared(bed);
  const outer = pr.outer;
  const holes = pr.holes;
  const b = pr.bounds;
  const bedArea = Math.max(0.2, pathArea(bed.points, bed.holes));
  const warnings: string[] = [];

  // Existing plants inside this bed (for optional replace)
  const existingInsideIds: string[] = [];
  for (const o of project.objects) {
    if (o.hidden || o.type !== 'plant') continue;
    if (insideBed({ x: o.x, y: o.y }, outer, holes)) {
      existingInsideIds.push(o.id);
    }
  }

  // Detect sun hours inside bed if auto-sunmap is active
  let detectedSunHours: number | null = null;
  let effectiveSun: 'any' | 'full' | 'part' | 'shade' = opts.sun === 'auto-sunmap' ? 'any' : opts.sun;
  if (opts.sun === 'auto-sunmap') {
    const sunMap = computeSunMap(project, site, 'summer');
    let sumH = 0;
    let cnt = 0;
    const steps = 6;
    for (let j = 0; j < steps; j++) {
      for (let i = 0; i < steps; i++) {
        const px = b.minX + ((i + 0.5) / steps) * (b.maxX - b.minX);
        const py = b.minY + ((j + 0.5) / steps) * (b.maxY - b.minY);
        if (insideBed({ x: px, y: py }, outer, holes)) {
          sumH += sunMap.hoursAt(px, py);
          cnt++;
        }
      }
    }
    if (cnt > 0) {
      detectedSunHours = sumH / cnt;
      effectiveSun = detectedSunHours >= 6.0 ? 'full' : detectedSunHours >= 3.2 ? 'part' : 'shade';
    }
  }

  const zone = opts.useZone ? (opts.zoneOverride ?? project.site.zone) : null;
  const excludedSet = new Set(opts.excludedSpecies);
  const pinnedSet = new Set(opts.pinnedSpecies);

  // Determine back direction (tallest edge)
  const backInfo = detectBackDirection(bed, outer, project, opts.orientation);
  const backVec = backInfo.vec;

  // Compute projection range along backVec for depth normalization
  let minProj = Infinity;
  let maxProj = -Infinity;
  if (backVec) {
    for (const p of outer) {
      const prj = p.x * backVec.x + p.y * backVec.y;
      if (prj < minProj) minProj = prj;
      if (prj > maxProj) maxProj = prj;
    }
  }
  const projSpan = Math.max(0.25, maxProj - minProj);
  const maxDim = Math.max(b.maxX - b.minX, b.maxY - b.minY);
  const minDim = Math.min(b.maxX - b.minX, b.maxY - b.minY);

  // Score candidate plants per layer role
  const pools: Record<PlantLayerRole, { def: PlantDef; score: number }[]> = {
    accent: [],
    back: [],
    mid: [],
    front: [],
  };

  for (const def of PLANTS) {
    if (excludedSet.has(def.id)) continue;
    const role = classifyRole(def);
    if (!role) continue;
    const isPinned = pinnedSet.has(def.id);

    // Filter out huge trees for narrow beds (<2.2m) unless pinned
    if (role === 'accent' && !isPinned && def.spread > Math.max(4.5, maxDim * 1.1)) continue;
    // Filter out oversized shrubs in tiny planters
    if (bed.type === 'planter' && !isPinned && def.height > 2.6) continue;

    // Hardiness zone check
    if (zone !== null && !isPinned) {
      if (zone < def.zones[0] || zone > def.zones[1]) continue;
    }

    // Water budget filter
    let waterMult = 1.0;
    if (opts.water !== 'any' && !isPinned) {
      if (opts.water === 'low') {
        if (def.water === 'low') waterMult = 2.0;
        else if (def.water === 'medium') waterMult = 0.28;
        else continue;
      } else if (opts.water === 'medium') {
        waterMult = def.water === 'high' ? 0.35 : 1.25;
      } else {
        waterMult = def.water === 'high' ? 1.8 : 0.8;
      }
    }

    const sunMult = isPinned ? 1.5 : matchesSun(def, effectiveSun);
    if (sunMult < 0.08 && !isPinned) continue;

    const colorMult = isPinned ? 1.5 : matchesColorHarmony(def, opts.colorHarmony);
    const styleMult = scoreForStyle(def, opts.style);

    // Slight seeded randomness for palette variety when shuffling
    const jitter = 0.72 + rng() * 0.56;
    const score = (isPinned ? 500 : 1) * styleMult * sunMult * waterMult * colorMult * jitter;
    pools[role].push({ def, score });
  }

  for (const r of ['accent', 'back', 'mid', 'front'] as PlantLayerRole[]) {
    pools[r].sort((a, b) => b.score - a.score);
  }

  // Pick a disciplined architectural species palette respecting maxSpecies and minEvergreenPct
  const activeRoles = (['accent', 'back', 'mid', 'front'] as PlantLayerRole[]).filter((r) => opts.layers[r]);
  if (!activeRoles.length) {
    warnings.push('Enable at least one planting layer (Accent, Back, Mid, or Front).');
  }

  const maxSp = Math.max(2, Math.min(12, opts.maxSpecies));
  const quota: Record<PlantLayerRole, number> = {
    accent: opts.layers.accent && bedArea >= 4.5 && bed.type !== 'planter' ? 1 : 0,
    back: opts.layers.back ? Math.max(1, Math.round(maxSp * 0.25)) : 0,
    mid: opts.layers.mid ? Math.max(1, Math.round(maxSp * 0.38)) : 0,
    front: opts.layers.front ? Math.max(1, Math.round(maxSp * 0.32)) : 0,
  };
  // Trim quotas if sum exceeds maxSp
  let totalQuota = quota.accent + quota.back + quota.mid + quota.front;
  const trimOrder: PlantLayerRole[] = ['front', 'mid', 'back', 'accent'];
  while (totalQuota > maxSp) {
    let trimmed = false;
    for (const r of trimOrder) {
      if (quota[r] > 1) {
        quota[r]--;
        totalQuota--;
        trimmed = true;
        if (totalQuota <= maxSp) break;
      }
    }
    if (!trimmed) break;
  }

  const chosen: Record<PlantLayerRole, PlantDef[]> = { accent: [], back: [], mid: [], front: [] };
  const usedIds = new Set<string>();

  // First honor pinned species
  for (const pid of opts.pinnedSpecies) {
    const def = getPlantDef(pid);
    if (!def || excludedSet.has(pid)) continue;
    const r = classifyRole(def) ?? 'mid';
    if (!opts.layers[r]) continue;
    chosen[r].push(def);
    usedIds.add(def.id);
  }

  // Fill remaining slots per layer, encouraging evergreen ratio and seasonal diversity
  const targetEvergreenFrac = Math.max(0, Math.min(1, opts.minEvergreenPct / 100));
  let chosenTotal = Object.values(chosen).reduce((s, arr) => s + arr.length, 0);
  let chosenEvergreen = Object.values(chosen).reduce((s, arr) => s + arr.filter((d) => d.evergreen).length, 0);

  for (const r of ['accent', 'back', 'mid', 'front'] as PlantLayerRole[]) {
    const want = quota[r];
    const pool = pools[r];
    while (chosen[r].length < want) {
      const needEvergreen = chosenTotal > 0 ? chosenEvergreen / chosenTotal < targetEvergreenFrac : targetEvergreenFrac >= 0.45 && r === 'back';
      // Prefer an evergreen if below target ratio, otherwise highest-scored unused species
      let pick = pool.find((c) => !usedIds.has(c.def.id) && (!needEvergreen || c.def.evergreen));
      if (!pick) pick = pool.find((c) => !usedIds.has(c.def.id));
      if (!pick) break;
      chosen[r].push(pick.def);
      usedIds.add(pick.def.id);
      chosenTotal++;
      if (pick.def.evergreen) chosenEvergreen++;
    }
  }

  // Fallback if strict filters left a layer empty
  for (const r of activeRoles) {
    if (r === 'accent' && quota.accent === 0) continue;
    if (chosen[r].length === 0) {
      const fallback = PLANTS.find((d) => !excludedSet.has(d.id) && !usedIds.has(d.id) && classifyRole(d) === r);
      if (fallback) {
        chosen[r].push(fallback);
        usedIds.add(fallback.id);
      }
    }
  }

  // Depth scalar at any point p inside bed: 0 = tallest/back (or center for island), 1 = shortest/front (or edge for island)
  const maxInteriorR = Math.max(0.5, minDim * 0.48);
  const depthAt = (p: Vec2): number => {
    if (backVec) {
      const prj = p.x * backVec.x + p.y * backVec.y;
      // maxProj = back (depth 0), minProj = front (depth 1)
      return Math.max(0, Math.min(1, (maxProj - prj) / projSpan));
    }
    // Island mode: distance from boundary normalized (far from edge => 0 center, near edge => 1 border)
    const dEdge = minEdgeDistance(p, outer, holes);
    return Math.max(0, Math.min(1, 1 - dEdge / maxInteriorR));
  };

  // Spatial placement engine (respecting mature spread, density, edgeMargin, holes & pattern)
  const placed: { obj: PlantObj; def: PlantDef; layer: PlantLayerRole; r: number }[] = [];
  const planterElev = bed.type === 'planter' ? Math.max(0, Math.abs(bed.height) - bed.fillDepth) : 0;
  const density = Math.max(0.6, Math.min(1.25, opts.density));
  const edgeMargin = Math.max(0.12, Math.min(1.0, opts.edgeMargin));

  const canPlace = (p: Vec2, r: number, allowTighter = 1.0): boolean => {
    if (!insideBed(p, outer, holes)) return false;
    const minM = Math.max(edgeMargin, Math.min(r * 0.42, 0.55));
    if (minEdgeDistance(p, outer, holes) < minM * 0.85) return false;
    for (const ex of placed) {
      const minD = (r + ex.r) * 0.72 * density * allowTighter;
      if (dist(p, { x: ex.obj.x, y: ex.obj.y }) < minD) return false;
    }
    return true;
  };

  const pushPlant = (def: PlantDef, p: Vec2, layer: PlantLayerRole) => {
    const container = pickContainer(def, opts.containerTier);
    const obj = newPlant(def.id, p.x, p.y, Math.floor(rng() * 1e6));
    obj.container = container;
    obj.elevation = planterElev;
    obj.scale = 0.92 + rng() * 0.16;
    const r = Math.max(0.22, (def.spread * 0.5) * (layer === 'accent' ? 0.55 : 0.82));
    placed.push({ obj, def, layer, r });
  };

  // 1) Accent Specimen Tree(s) — placed at rule-of-thirds focal point(s) in back/center third
  if (chosen.accent.length > 0 && opts.layers.accent) {
    const accentCount = bedArea >= 36 ? 2 : 1;
    const def = chosen.accent[0];
    const r = Math.max(0.6, def.spread * 0.34);
    const candidates: { p: Vec2; score: number }[] = [];
    const gx = 10,
      gy = 10;
    for (let j = 0; j < gy; j++) {
      for (let i = 0; i < gx; i++) {
        const px = b.minX + ((i + 0.5) / gx) * (b.maxX - b.minX);
        const py = b.minY + ((j + 0.5) / gy) * (b.maxY - b.minY);
        const pt = { x: px, y: py };
        if (!insideBed(pt, outer, holes)) continue;
        const dEdge = minEdgeDistance(pt, outer, holes);
        if (dEdge < Math.max(0.65, edgeMargin * 1.5)) continue;
        const dp = depthAt(pt);
        // Ideal accent depth: 0.15..0.42 (back-middle or island center)
        const targetDp = backVec ? 0.28 : 0.12;
        const depthScore = 1 - Math.min(1, Math.abs(dp - targetDp) * 2.2);
        // Rule-of-thirds horizontal interest (slightly off-center looks natural)
        const u = (px - b.minX) / Math.max(0.1, b.maxX - b.minX);
        const thirdBonus = accentCount === 1 ? 1 - Math.min(Math.abs(u - 0.34), Math.abs(u - 0.66)) : 1;
        candidates.push({ p: pt, score: depthScore * 2 + thirdBonus + Math.min(1.5, dEdge * 0.35) + rng() * 0.18 });
      }
    }
    candidates.sort((a, bb) => bb.score - a.score);
    let added = 0;
    for (const c of candidates) {
      if (added >= accentCount) break;
      if (canPlace(c.p, r)) {
        pushPlant(def, c.p, 'accent');
        added++;
      }
    }
  }

  // Helper to fill a depth band [dMin, dMax] with chosen species using Drifts, Organic, or Formal layout
  const fillBand = (layer: PlantLayerRole, dMin: number, dMax: number) => {
    const species = chosen[layer];
    if (!species.length || !opts.layers[layer]) return;

    const avgSpread = species.reduce((s, d) => s + d.spread, 0) / species.length;
    const step = Math.max(0.38, avgSpread * 0.68 * density);
    const cols = Math.max(2, Math.ceil((b.maxX - b.minX) / step));
    const rows = Math.max(2, Math.ceil((b.maxY - b.minY) / step));

    // Collect valid candidate spots inside this band
    const spots: Vec2[] = [];
    for (let j = 0; j < rows; j++) {
      for (let i = 0; i < cols; i++) {
        const stagger = opts.pattern === 'formal' ? (j % 2 === 1 ? 0.5 : 0) : (j % 2 === 1 ? 0.45 : 0);
        const jitterAmt = opts.pattern === 'formal' ? 0.0 : opts.pattern === 'drifts' ? 0.22 : 0.36;
        const jx = (rng() - 0.5) * 2 * jitterAmt * step;
        const jy = (rng() - 0.5) * 2 * jitterAmt * step;
        const px = b.minX + ((i + 0.5 + stagger) / cols) * (b.maxX - b.minX) + jx;
        const py = b.minY + ((j + 0.5) / rows) * (b.maxY - b.minY) + jy;
        const pt = { x: px, y: py };
        if (!insideBed(pt, outer, holes)) continue;
        const dp = depthAt(pt);
        if (dp < dMin || dp > dMax) continue;
        spots.push(pt);
      }
    }

    if (!spots.length) return;

    // Sort spots along the bed's lateral axis (perpendicular to backVec, or angle around centroid for island)
    // so "drifts" form contiguous sweeping ribbons of 3–5 matching plants!
    const cx = (b.minX + b.maxX) / 2;
    const cy = (b.minY + b.maxY) / 2;
    if (backVec) {
      const lx = -backVec.y;
      const ly = backVec.x;
      spots.sort((p1, p2) => p1.x * lx + p1.y * ly - (p2.x * lx + p2.y * ly));
    } else {
      spots.sort((p1, p2) => Math.atan2(p1.y - cy, p1.x - cx) - Math.atan2(p2.y - cy, p2.x - cx));
    }

    if (opts.pattern === 'drifts' && species.length > 1) {
      // Partition lateral sweep into organic drifts of ~3..5 plants per species
      const driftSize = layer === 'front' ? 4 : layer === 'mid' ? 3 : 3;
      for (let idx = 0; idx < spots.length; idx++) {
        const driftIdx = Math.floor(idx / driftSize) % species.length;
        const def = species[driftIdx];
        const r = Math.max(0.2, def.spread * 0.42);
        if (canPlace(spots[idx], r)) {
          pushPlant(def, spots[idx], layer);
        }
      }
    } else if (opts.pattern === 'formal') {
      // Clean alternating rhythm
      for (let idx = 0; idx < spots.length; idx++) {
        const def = species[idx % species.length];
        const r = Math.max(0.2, def.spread * 0.42);
        if (canPlace(spots[idx], r)) {
          pushPlant(def, spots[idx], layer);
        }
      }
    } else {
      // Organic scatter with soft local clustering
      for (let idx = 0; idx < spots.length; idx++) {
        const spIdx = Math.floor(rng() * species.length);
        const def = species[spIdx];
        const r = Math.max(0.2, def.spread * 0.42);
        if (canPlace(spots[idx], r)) {
          pushPlant(def, spots[idx], layer);
        }
      }
    }
  };

  // Compute dynamic depth ranges based on which layers are enabled
  const hasBack = opts.layers.back && chosen.back.length > 0;
  const hasMid = opts.layers.mid && chosen.mid.length > 0;
  const hasFront = opts.layers.front && chosen.front.length > 0;

  if (hasBack) fillBand('back', 0.0, hasMid || hasFront ? 0.38 : 1.0);
  if (hasMid) fillBand('mid', hasBack ? 0.30 : 0.0, hasFront ? 0.72 : 1.0);
  if (hasFront) fillBand('front', hasMid ? 0.64 : hasBack ? 0.42 : 0.0, 1.0);

  // Enforce optional bed budget cap by trimming excess border/mid plants cleanly from the densest layer
  const cap = opts.maxBudget && opts.maxBudget > 0 ? opts.maxBudget : null;
  let finalList = placed;
  if (cap) {
    const costOf = (arr: typeof placed) => arr.reduce((s, item) => s + estimatePlantPrice(item.obj.container, project), 0);
    if (costOf(finalList) > cap) {
      // Keep accent & structural backbone first, thin out repeated filler plants evenly
      const kept = finalList.slice();
      while (kept.length > 2 && costOf(kept) > cap) {
        // Remove every other plant from the largest non-accent layer
        const idx = kept.map((x, i) => ({ x, i })).reverse().find((e) => e.x.layer !== 'accent')?.i ?? kept.length - 1;
        kept.splice(idx, 1);
      }
      finalList = kept;
      if (costOf(finalList) > cap) {
        warnings.push(`Budget cap ($${cap.toLocaleString()}) is tight for a bed this size; consider Budget containers or wider spacing.`);
      }
    }
  }

  // Build species summary
  const bySpecies = new Map<string, AutoPopulateSpeciesSummary>();
  let totalCost = 0;
  let egCount = 0;
  for (const item of finalList) {
    const price = estimatePlantPrice(item.obj.container, project);
    totalCost += price;
    if (item.def.evergreen) egCount++;
    const cur = bySpecies.get(item.def.id);
    if (cur) {
      cur.count++;
      cur.subtotal += price;
    } else {
      bySpecies.set(item.def.id, {
        speciesId: item.def.id,
        def: item.def,
        layer: item.layer,
        count: 1,
        container: item.obj.container,
        unitPrice: price,
        subtotal: price,
      });
    }
  }

  const layerRank: Record<PlantLayerRole, number> = { accent: 0, back: 1, mid: 2, front: 3 };
  const summary = [...bySpecies.values()].sort((a, bb) => layerRank[a.layer] - layerRank[bb.layer] || bb.count - a.count);

  if (finalList.length === 0) {
    warnings.push('No plants fit inside this shape with the current spacing / edge margin. Try lowering Edge Margin or Density.');
  }

  return {
    placements: finalList.map((x) => x.obj),
    placementLayers: finalList.map((x) => x.layer),
    summary,
    totalCount: finalList.length,
    totalCost,
    evergreenPct: finalList.length ? Math.round((egCount / finalList.length) * 100) : 0,
    bedArea,
    detectedSunHours,
    detectedBackLabel: backInfo.label,
    existingInsideIds,
    outer,
    holes,
    backVec,
    warnings,
  };
}
