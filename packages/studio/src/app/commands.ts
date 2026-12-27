// High-level editing commands and keyboard shortcuts.
import { isFeatureOn } from './featureState';
import type { AnyObject, Project } from '../model/types';
import { store, selectedObjects, deleteObjects, addObjects, select, setStage } from './store';
import { tools } from './tools';
import { uid } from '../lib/random';
import { translateObject, rotateObject, mirrorObject, objectCenter, selectionBounds, objectBounds } from '../model/transform';
import { saveProject, exportProjectFile, importProjectFile, flushSave, openAndKeep } from './persistence';
import { destroyWindowNative } from '@landscapelogics/platform';
import { newProject } from '../model/defaults';
import { isTyping } from '../plan/PlanCanvas';
import { invalidateSnapCache } from './hittest';

let clipboard: AnyObject[] = [];

function cloneWithNewIds(objs: AnyObject[], dx = 0, dy = 0): AnyObject[] {
  const groupMap = new Map<string, string>();
  return objs.map((o) => {
    const c = JSON.parse(JSON.stringify(o)) as AnyObject;
    c.id = uid(o.type.slice(0, 2));
    if (c.groupId) {
      if (!groupMap.has(c.groupId)) groupMap.set(c.groupId, uid('grp'));
      c.groupId = groupMap.get(c.groupId);
    }
    if ('seed' in c && typeof (c as any).seed === 'number') (c as any).seed = Math.floor(Math.random() * 1e6);
    if (dx || dy) translateObject(c, dx, dy);
    return c;
  });
}

export function copySelection() {
  clipboard = selectedObjects().map((o) => JSON.parse(JSON.stringify(o)));
  if (clipboard.length) store.toast(`Copied ${clipboard.length} object${clipboard.length > 1 ? 's' : ''}`);
}

export function cutSelection() {
  copySelection();
  deleteObjects(store.get().selection);
}

export function paste() {
  if (!clipboard.length) return;
  const off = tools.gridSize() * 2;
  addObjects(cloneWithNewIds(clipboard, off, -off));
  clipboard = clipboard.map((o) => {
    const c = JSON.parse(JSON.stringify(o));
    translateObject(c, off, -off);
    return c;
  });
}

export function duplicateSelection() {
  const objs = selectedObjects();
  if (!objs.length) return;
  const off = tools.gridSize() * 2;
  addObjects(cloneWithNewIds(objs, off, -off));
}

export function deleteSelection() {
  const s = store.get();
  if (s.sub?.vertex !== undefined && s.selection.length === 1) {
    tools.deleteVertex(s.selection[0], s.sub.vertex);
    return;
  }
  const removable = selectedObjects().filter((o) => !o.locked);
  if (!removable.length) {
    if (s.selection.length) store.toast('Selected object is locked — unlock it first', 'error');
    return;
  }
  deleteObjects(s.selection);
  store.toast(
    removable.length === 1 ? 'Deleted object · Ctrl+Z to undo' : `Deleted ${removable.length} objects · Ctrl+Z to undo`,
    'info',
  );
}

export function rotateSelection(deg: number) {
  const objs = selectedObjects();
  if (!objs.length) return;
  const b = selectionBounds(objs)!;
  const c = objs.length === 1 ? objectCenter(objs[0]) : { x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2 };
  const ids = new Set(objs.map((o) => o.id));
  store.update((p) => {
    for (const o of p.objects) if (ids.has(o.id) && !o.locked) rotateObject(o as any, (deg * Math.PI) / 180, c);
  });
}

export function mirrorSelection(axis: 'x' | 'y') {
  const objs = selectedObjects();
  if (!objs.length) return;
  const b = selectionBounds(objs)!;
  const c = { x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2 };
  const ids = new Set(objs.map((o) => o.id));
  store.update((p) => {
    for (const o of p.objects) if (ids.has(o.id) && !o.locked) mirrorObject(o as any, axis, c);
  });
}

export function nudge(dx: number, dy: number) {
  const ids = new Set(store.get().selection);
  if (!ids.size) return;
  store.update((p) => {
    for (const o of p.objects) if (ids.has(o.id) && !o.locked) translateObject(o as any, dx, dy);
  });
}

export function setHidden(ids: string[], hidden: boolean) {
  const set = new Set(ids);
  store.update((p) => {
    for (const o of p.objects) if (set.has(o.id)) o.hidden = hidden;
  });
  if (hidden) store.set({ selection: [] });
}

export function unhideAll() {
  store.update((p) => {
    for (const o of p.objects) if (o.hidden) o.hidden = false;
  });
}

export function setLocked(ids: string[], locked: boolean) {
  const set = new Set(ids);
  store.update((p) => {
    for (const o of p.objects) if (set.has(o.id)) o.locked = locked;
  });
}

export function groupSelection() {
  const ids = store.get().selection;
  if (ids.length < 2) return;
  const g = uid('grp');
  const set = new Set(ids);
  store.update((p) => {
    for (const o of p.objects) if (set.has(o.id)) o.groupId = g;
  });
  store.toast('Grouped');
}

export function ungroupSelection() {
  const set = new Set(store.get().selection);
  store.update((p) => {
    for (const o of p.objects) if (set.has(o.id)) delete o.groupId;
  });
}

export function alignSelection(mode: 'left' | 'right' | 'top' | 'bottom' | 'hcenter' | 'vcenter' | 'hdist' | 'vdist') {
  const objs = selectedObjects().filter((o) => !o.locked);
  if (objs.length < 2) return;
  const all = selectionBounds(objs)!;
  const moves = new Map<string, [number, number]>();
  if (mode === 'hdist' || mode === 'vdist') {
    const sorted = objs.slice().sort((a, b) => (mode === 'hdist' ? objectCenter(a).x - objectCenter(b).x : objectCenter(a).y - objectCenter(b).y));
    const first = objectCenter(sorted[0]),
      last = objectCenter(sorted[sorted.length - 1]);
    sorted.forEach((o, i) => {
      const c = objectCenter(o);
      const f = i / (sorted.length - 1);
      if (mode === 'hdist') moves.set(o.id, [first.x + (last.x - first.x) * f - c.x, 0]);
      else moves.set(o.id, [0, first.y + (last.y - first.y) * f - c.y]);
    });
  } else
    for (const o of objs) {
      const b = objectBounds(o)!;
      let dx = 0,
        dy = 0;
      if (mode === 'left') dx = all.minX - b.minX;
      if (mode === 'right') dx = all.maxX - b.maxX;
      if (mode === 'top') dy = all.maxY - b.maxY;
      if (mode === 'bottom') dy = all.minY - b.minY;
      if (mode === 'hcenter') dx = (all.minX + all.maxX) / 2 - (b.minX + b.maxX) / 2;
      if (mode === 'vcenter') dy = (all.minY + all.maxY) / 2 - (b.minY + b.maxY) / 2;
      moves.set(o.id, [dx, dy]);
    }
  store.update((p) => {
    for (const o of p.objects) {
      const m = moves.get(o.id);
      if (m) translateObject(o as any, m[0], m[1]);
    }
  });
}

export function selectAll() {
  const s = store.get();
  select(s.project.objects.filter((o) => !o.hidden && !o.locked && o.type !== 'markup').map((o) => o.id));
}

export function selectMatching() {
  const s = store.get();
  const first = selectedObjects()[0];
  if (!first) return;
  const key = (o: AnyObject) => (o.type === 'plant' ? 'p:' + o.species : o.type === 'item' ? 'i:' + o.item : o.type + ':' + ((o as any).kind ?? ''));
  const k = key(first);
  select(s.project.objects.filter((o) => key(o) === k).map((o) => o.id));
}

export type UnsavedActionKind = 'close-app' | 'go-home' | 'new-project' | 'open-file';

let allowCloseWithoutPrompt = false;
export function isCloseBypassed(): boolean {
  return allowCloseWithoutPrompt;
}

export function forceCloseApp() {
  allowCloseWithoutPrompt = true;
  void destroyWindowNative();
}

/** Saves any pending changes, then runs `proceed`. Projects autosave, so there's nothing to ask; the
 *  Save / Don't Save / Cancel dialog only appears if saving fails, or takes longer than `timeoutMs` when given. */
export function guardUnsaved(kind: UnsavedActionKind, proceed: () => void | Promise<void>, timeoutMs?: number) {
  const s = store.get();
  if (s.screen !== 'editor' || !s.dirty) {
    void proceed();
    return;
  }
  let timer: ReturnType<typeof setTimeout> | undefined;
  const save = timeoutMs
    ? Promise.race([
        flushSave(),
        new Promise<never>((_, reject) => {
          timer = setTimeout(() => reject(new Error('saving is taking too long')), timeoutMs);
        }),
      ]).finally(() => clearTimeout(timer))
    : flushSave();
  save
    .then(() => {
      if (store.get().dirty) throw new Error('changes are still unsaved');
      void proceed();
    })
    .catch(() => store.set({ presentation: false, dialog: { kind: 'unsaved-changes', data: { action: kind, proceed } } }));
}

/** How long closing the window waits for pending changes to save before asking Save / Don't Save / Cancel. The
 *  Windows app gives the page 6 seconds to answer a close before it offers "Close anyway". */
export const CLOSE_SAVE_TIMEOUT_MS = 4000;

/** The window's close button, Alt+F4 or File → Exit (Windows): save what's pending and close. The Save / Don't Save /
 *  Cancel dialog appears only when that save fails or hangs, so a change made a second before closing isn't lost
 *  and nobody is asked about changes that save on their own. */
export function closeAppFlow() {
  guardUnsaved('close-app', () => forceCloseApp(), CLOSE_SAVE_TIMEOUT_MS);
}

export function goHomeFlow() {
  guardUnsaved('go-home', () => {
    store.set({ screen: 'home', selection: [], sub: null, tool: 'select', create: null, placing: null, materialBrush: null, walk: null });
  });
}

// ------------------------------------------------------------------ project commands
export async function saveNow(): Promise<boolean> {
  try {
    if (store.get().dirty) await flushSave();
    else await saveProject();
    store.toast('All changes saved', 'success');
    return true;
  } catch (e) {
    store.toast('Save failed: ' + (e as Error).message, 'error');
    return false;
  }
}

export function newProjectFlow() {
  guardUnsaved('new-project', () => {
    store.set({ dialog: { kind: 'new-project' } });
  });
}

export function startNewProject(name: string, widthFt: number, depthFt: number, units: 'imperial' | 'metric') {
  const p = newProject(name, widthFt, depthFt);
  p.units = units;
  const cfg = store.get().config;
  p.info.designer = cfg.designer;
  p.info.company = cfg.company;
  void openAndKeep(p);
  setStage('project');
  invalidateSnapCache();
}

export async function importFlow() {
  guardUnsaved('open-file', async () => {
    const p = await importProjectFile();
    if (p) {
      await openAndKeep(p);
      store.toast(`Opened "${p.name}" — it's now in your projects`, 'success');
    }
  });
}

export function exportFlow() {
  void flushSave().finally(() => exportProjectFile());
}

export function openProject(p: Project) {
  store.loadProject(p);
}

// ------------------------------------------------------------------ keyboard
export function installShortcuts() {
  window.addEventListener('keydown', (ev) => {
    const s = store.get();
    if (s.screen !== 'editor') return;
    if (isTyping()) return;
    if (s.dialog) return;
    const mod = ev.ctrlKey || ev.metaKey;
    // View-only (phones, tablets): keep view keys, ignore anything that edits the design.
    if (s.viewOnly) {
      const vk = ev.key.toLowerCase();
      if (!(vk === 'tab' || vk === 'f' || (mod && (vk === 'o' || vk === 's')))) return;
    }
    if (tools.key(ev)) {
      ev.preventDefault();
      return;
    }
    const k = ev.key.toLowerCase();
    if (mod && k === 'z' && !ev.shiftKey) {
      ev.preventDefault();
      store.undo();
    } else if ((mod && k === 'y') || (mod && k === 'z' && ev.shiftKey)) {
      ev.preventDefault();
      store.redo();
    } else if (mod && k === 's') {
      ev.preventDefault();
      saveNow();
    } else if (mod && k === 'c') copySelection();
    else if (mod && k === 'x') cutSelection();
    else if (mod && k === 'v') paste();
    else if (mod && k === 'd') {
      ev.preventDefault();
      duplicateSelection();
    } else if (mod && k === 'a') {
      ev.preventDefault();
      selectAll();
    } else if (mod && k === 'g') {
      ev.preventDefault();
      if (ev.shiftKey) ungroupSelection();
      else groupSelection();
    } else if (mod && k === 'n') {
      ev.preventDefault();
      newProjectFlow();
    } else if (mod && k === 'o') {
      ev.preventDefault();
      goHomeFlow();
    } else if (mod && k === 'w' && isFeatureOn('camera')) {
      ev.preventDefault();
      store.set({ view: '3d', walk: s.walk === 'walk' ? null : 'walk' });
    } else if (mod && k === 'f' && isFeatureOn('camera')) {
      ev.preventDefault();
      store.set({ view: '3d', walk: s.walk === 'fly' ? null : 'fly' });
    } else if (k === 'delete' || k === 'backspace') {
      ev.preventDefault();
      deleteSelection();
    } else if (k === 'tab') {
      ev.preventDefault();
      const next = s.view === '2d' ? 'split' : s.view === 'split' ? '3d' : '2d';
      store.set({ view: next, walk: null });
    } else if (k === 'f7') {
      ev.preventDefault();
      store.set({ dialog: { kind: 'config' } });
    } else if (s.walk) return;
    else if (k === 'r' && !mod) rotateSelection(ev.shiftKey ? -15 : 15);
    else if (k === 'h' && !mod) setHidden(s.selection, true);
    else if (k === 'v' && !mod) store.set({ tool: 'select', create: null, placing: null });
    else if (k === 'l' && !mod && s.create) store.set({ tool: 'line' });
    else if (k === 'g' && !mod) store.set({ snaps: { ...s.snaps, grid: !s.snaps.grid } });
    else if (k === 'f' && !mod) window.dispatchEvent(new CustomEvent('gw-fit'));
    else if (k === 'm' && !mod) store.set({ tool: 'measure', create: null });
    else if (k === 'c' && !mod && isFeatureOn('precision')) {
      if (tools.cycleOverlap(ev.shiftKey ? -1 : 1)) ev.preventDefault();
    }
    else if (k.startsWith('arrow') && s.selection.length) {
      ev.preventDefault();
      const step = ev.shiftKey ? tools.gridSize() * 10 : ev.altKey ? 0.0254 : tools.gridSize();
      nudge(k === 'arrowleft' ? -step : k === 'arrowright' ? step : 0, k === 'arrowup' ? step : k === 'arrowdown' ? -step : 0);
    }
  });
}
