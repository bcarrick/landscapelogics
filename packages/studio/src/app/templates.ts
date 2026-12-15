// User templates (saved groups of objects) and built-in style presets.
import type { AnyObject, Vec2, WallObj } from '../model/types';
import { store, addObjects, selectedObjects } from './store';
import { uid } from '../lib/random';
import { selectionBounds, translateObject } from '../model/transform';
import { FT, IN } from '../lib/units';

export interface Template {
  id: string;
  name: string;
  created: number;
  objects: AnyObject[];
  count: number;
}

const KEY = 'groundwork.templates.v1';

export function listTemplates(): Template[] {
  try {
    return JSON.parse(localStorage.getItem(KEY) || '[]');
  } catch {
    return [];
  }
}

const templateListeners = new Set<() => void>();

/** Called after the saved templates change (saved, deleted, or replaced by the account's copy). */
export function onTemplatesChange(l: () => void): () => void {
  templateListeners.add(l);
  return () => templateListeners.delete(l);
}

function saveAll(list: Template[]) {
  localStorage.setItem(KEY, JSON.stringify(list));
  templateListeners.forEach((l) => l());
}

/** Replace the saved templates with the signed-in account's copy. */
export function replaceTemplates(list: Template[]) {
  try {
    saveAll(list);
  } catch {
    /* storage full: this browser keeps its own list */
  }
}

export function saveSelectionAsTemplate(name: string): Template | null {
  const objs = selectedObjects();
  if (!objs.length) return null;
  const b = selectionBounds(objs)!;
  const cx = (b.minX + b.maxX) / 2,
    cy = (b.minY + b.maxY) / 2;
  const copies = objs.map((o) => {
    const c = JSON.parse(JSON.stringify(o)) as AnyObject;
    translateObject(c, -cx, -cy);
    return c;
  });
  const t: Template = { id: uid('tpl'), name, created: Date.now(), objects: copies, count: copies.length };
  const list = listTemplates();
  list.unshift(t);
  saveAll(list);
  store.toast(`Saved template "${name}"`, 'success');
  return t;
}

export function deleteTemplate(id: string) {
  saveAll(listTemplates().filter((t) => t.id !== id));
}

export function insertTemplate(id: string, at: Vec2) {
  const t = listTemplates().find((x) => x.id === id);
  if (!t) return;
  const group = uid('grp');
  const objs = t.objects.map((o) => {
    const c = JSON.parse(JSON.stringify(o)) as AnyObject;
    c.id = uid(o.type.slice(0, 2));
    if (t.objects.length > 1) c.groupId = group;
    translateObject(c, at.x, at.y);
    return c;
  });
  addObjects(objs);
}

/** Built-in wall / fence / railing presets (applied to the selected wall or used when drawing). */
export interface WallPreset {
  id: string;
  name: string;
  kind: WallObj['kind'];
  patch: Partial<WallObj>;
}

export const WALL_PRESETS: WallPreset[] = [
  { id: 'cedar-privacy-6', name: "Cedar Privacy Fence 6'", kind: 'fence', patch: { kind: 'fence', height: 6 * FT, thickness: 4 * IN, fence: { style: 'privacy', postSpacing: 8 * FT, postSize: 4 * IN, color: '#b98a5e', material: { id: 'wood-cedar' } } } },
  { id: 'board-on-board-6', name: "Board-on-Board Fence 6'", kind: 'fence', patch: { kind: 'fence', height: 6 * FT, fence: { style: 'board-on-board', postSpacing: 8 * FT, postSize: 4 * IN, color: '#a87b52', material: { id: 'wood-cedar' } } } },
  { id: 'lattice-top-6', name: "Lattice-Top Privacy 6'", kind: 'fence', patch: { kind: 'fence', height: 6 * FT, fence: { style: 'lattice-top', postSpacing: 8 * FT, postSize: 4 * IN, color: '#c9a77f', material: { id: 'wood-cedar' } } } },
  { id: 'white-picket-4', name: "White Picket Fence 4'", kind: 'fence', patch: { kind: 'fence', height: 4 * FT, fence: { style: 'picket', postSpacing: 8 * FT, postSize: 4 * IN, color: '#f6f4ee', material: { id: 'wood-white' } } } },
  { id: 'vinyl-white-6', name: "White Vinyl Privacy 6'", kind: 'fence', patch: { kind: 'fence', height: 6 * FT, fence: { style: 'vinyl', postSpacing: 8 * FT, postSize: 5 * IN, color: '#f3f3f0', material: { id: 'paint-white' } } } },
  { id: 'horizontal-modern', name: 'Horizontal Slat Fence', kind: 'fence', patch: { kind: 'fence', height: 6 * FT, fence: { style: 'horizontal', postSpacing: 6 * FT, postSize: 4 * IN, color: '#6b4a32', material: { id: 'wood-dark' } } } },
  { id: 'black-iron-5', name: "Black Ornamental Iron 5'", kind: 'fence', patch: { kind: 'fence', height: 5 * FT, fence: { style: 'wrought-iron', postSpacing: 6 * FT, postSize: 2.5 * IN, color: '#1e1e1e', material: { id: 'metal-black' } } } },
  { id: 'chain-link-4', name: "Chain Link 4'", kind: 'fence', patch: { kind: 'fence', height: 4 * FT, fence: { style: 'chain-link', postSpacing: 10 * FT, postSize: 2.5 * IN, color: '#a7abad', material: { id: 'metal-galvanized' } } } },
  { id: 'split-rail', name: 'Split Rail Fence', kind: 'fence', patch: { kind: 'fence', height: 3.5 * FT, fence: { style: 'split-rail', postSpacing: 10 * FT, postSize: 6 * IN, color: '#8a7058', material: { id: 'wood-gray' } } } },
  { id: 'ranch-3', name: 'Ranch Rail Fence', kind: 'fence', patch: { kind: 'fence', height: 4 * FT, fence: { style: 'ranch', postSpacing: 8 * FT, postSize: 5 * IN, color: '#f2f0ea', material: { id: 'wood-white' } } } },
  { id: 'glass-rail', name: 'Glass Panel Railing', kind: 'railing', patch: { kind: 'railing', height: 42 * IN, fence: { style: 'glass', postSpacing: 5 * FT, postSize: 2 * IN, color: '#2b2b2b', material: { id: 'metal-black' } } } },
  { id: 'cable-rail', name: 'Cable Railing', kind: 'railing', patch: { kind: 'railing', height: 36 * IN, fence: { style: 'cable', postSpacing: 4 * FT, postSize: 2 * IN, color: '#333333', material: { id: 'metal-black' } } } },
  { id: 'white-baluster', name: 'White Baluster Railing', kind: 'railing', patch: { kind: 'railing', height: 36 * IN, fence: { style: 'baluster', postSpacing: 6 * FT, postSize: 4 * IN, color: '#f4f1ea', material: { id: 'wood-white' } } } },
  { id: 'stone-seat-wall', name: "Stacked Stone Seat Wall 18\"", kind: 'wall', patch: { kind: 'wall', height: 18 * IN, thickness: 14 * IN, material: { id: 'stacked-stone-gray' }, cap: { enabled: true, overhang: 1.5 * IN, height: 2.5 * IN, material: { id: 'bluestone-pattern' }, profile: 'flat' } } },
  { id: 'fieldstone-wall', name: "Fieldstone Garden Wall 30\"", kind: 'wall', patch: { kind: 'wall', height: 30 * IN, thickness: 16 * IN, material: { id: 'fieldstone-wall' }, cap: { enabled: true, overhang: 1 * IN, height: 3 * IN, material: { id: 'flagstone-gray' }, profile: 'flat' } } },
  { id: 'block-retaining', name: "Block Retaining Wall 3'", kind: 'retaining', patch: { kind: 'retaining', height: 3 * FT, thickness: 12 * IN, material: { id: 'block-wall-tan' }, cap: { enabled: true, overhang: 1 * IN, height: 3 * IN, material: { id: 'block-wall-tan' }, profile: 'flat' } } },
  { id: 'stucco-wall', name: "Stucco Privacy Wall 6'", kind: 'wall', patch: { kind: 'wall', height: 6 * FT, thickness: 8 * IN, material: { id: 'stucco-tan' }, cap: { enabled: true, overhang: 1 * IN, height: 2 * IN, material: { id: 'tile-saltillo' }, profile: 'flat' }, pillars: { enabled: true, width: 18 * IN, extra: 6 * IN, spacing: 12 * FT, round: false, cap: 'flat', material: { id: 'stucco-tan' } } } },
  { id: 'brick-wall-pillars', name: 'Brick Wall with Lit Pillars', kind: 'wall', patch: { kind: 'wall', height: 3 * FT, thickness: 12 * IN, material: { id: 'brick-red-running' }, cap: { enabled: true, overhang: 1 * IN, height: 3 * IN, material: { id: 'concrete-smooth' }, profile: 'flat' }, pillars: { enabled: true, width: 20 * IN, extra: 8 * IN, spacing: 10 * FT, round: false, cap: 'light', material: { id: 'brick-red-running' } } } },
  { id: 'boxwood-hedge', name: "Boxwood Hedge 3'", kind: 'hedge', patch: { kind: 'hedge', height: 3 * FT, thickness: 2.5 * FT } },
  { id: 'privacy-hedge', name: "Privacy Hedge 8'", kind: 'hedge', patch: { kind: 'hedge', height: 8 * FT, thickness: 3.5 * FT } },
];

export function applyWallPreset(id: string, preset: WallPreset) {
  store.update((p) => {
    const o = p.objects.find((x) => x.id === id) as WallObj | undefined;
    if (!o) return;
    Object.assign(o, JSON.parse(JSON.stringify(preset.patch)));
  });
}
