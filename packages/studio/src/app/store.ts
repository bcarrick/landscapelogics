// Global application store: project document (with undo/redo), UI state, selection and tools.
import type { CaptureHandoff } from './captureHandoff';
import { produce, setAutoFreeze, type Draft } from 'immer';
import { upgradeSavedFeatures, type FeatureFlags } from './features';
import { useSyncExternalStore, useRef } from 'react';
import { migrateStudioThemeConfig, type StudioTheme } from './themes';
import type { AnyObject, Project, StageId, Units } from '../model/types';
import { newProject } from '../model/defaults';
import { SiteModel } from '../model/site';
import { setUnits } from '../lib/units';

setAutoFreeze(false);

export type ViewMode = '2d' | '3d' | 'split';

export type ToolId =
  | 'select'
  | 'pan'
  | 'line'
  | 'rect'
  | 'circle'
  | 'arc'
  | 'curve'
  | 'polygon'
  | 'freehand'
  | 'carve'
  | 'place'
  | 'measure'
  | 'road'
  | 'measure3d'
  | 'opening'
  | 'gate'
  | 'deck-stair'
  | 'stairs'
  | 'score'
  | 'terrain-point'
  | 'terrain-raise'
  | 'terrain-lower'
  | 'terrain-smooth'
  | 'terrain-flatten'
  | 'terrain-paint'
  | 'text'
  | 'dimension'
  | 'callout'
  | 'markup-line'
  | 'markup-rect'
  | 'markup-circle'
  | 'markup-cloud'
  | 'symbol'
  | 'guide'
  | 'section'
  | 'background-scale'
  | 'triangulate'
  | 'image3d';

export interface Snaps {
  grid: boolean;
  endpoint: boolean;
  midpoint: boolean;
  edge: boolean;
  angle: boolean;
  guides: boolean;
  center: boolean;
}

export interface Config {
  units: Units;
  gridSize: number;
  autosaveMinutes: number;
  quality: 'low' | 'medium' | 'high' | 'ultra';
  showTips: boolean;
  invertZoom: boolean;
  /** Dragging empty space or an unselected object pans the 2D plan; only selected objects move. Kept per browser. */
  dragPans: boolean;
  walkSpeed: number;
  presentationSpeed: number;
  company: string;
  designer: string;
  logo: string;
  theme: 'light' | 'dark';
  webTheme: StudioTheme;
  /** Last-write-wins timestamp for the account preference; also keeps legacy config migrations ordered. */
  webThemeModified: number;
  /** Settings → Features: which feature groups are shown. Missing entries use the defaults in features.ts. */
  features?: FeatureFlags;
  /** Settings → Price list: the account's own installed unit prices (DEFAULT_PRICES keys). A design's own prices win. */
  prices?: Record<string, number>;
}

/** What a drawing tool will create when a shape is finished. */
export interface CreateSpec {
  type: AnyObject['type'];
  kind?: string;
  closed: boolean;
}

export interface PlacingSpec {
  kind: 'plant' | 'item' | 'template';
  id: string;
}

export interface AppState {
  screen: 'home' | 'editor';
  project: Project;
  stage: StageId;
  view: ViewMode;
  tool: ToolId;
  create: CreateSpec | null;
  placing: PlacingSpec | null;
  /** brush / tool options */
  toolOpts: Record<string, any>;
  selection: string[];
  /** selected vertex/edge inside the single selected object */
  sub: { vertex?: number; edge?: number; hole?: number } | null;
  hover: string | null;
  snaps: Snaps;
  showGrid: boolean;
  fastEdit: boolean;
  slopeMap: boolean;
  showContours: boolean;
  showSetbacks: boolean;
  showDrainage: boolean;
  showSunMap: boolean;
  sunMapSeason: 'summer' | 'equinox' | 'winter';
  config: Config;
  dirty: boolean;
  lastSaved: number | null;
  /** The open project isn't in the project library yet (the sample, until it's changed or saved). */
  notSaved: boolean;
  /** Library autosave status, shown next to the project name. */
  saveState: 'idle' | 'saving' | 'error';
  /** Phones and tablets: the design can be looked at and its text details edited, but not drawn or moved. */
  viewOnly: boolean;
  library: { tab: 'draw' | 'plants' | 'items' | 'materials' | 'templates' | 'presets'; search: string; category: string };
  panel: { left: boolean; right: boolean };
  dialog: null | { kind: string; data?: any };
  /** Property Capture runs in its own window (not the single dialog slot) so it can be minimized and keep going. */
  capture: null | { minimized: boolean; handoff?: CaptureHandoff };
  presentation: boolean;
  walk: null | 'walk' | 'fly';
  constructionView: 'markup' | 'pages';
  activeLayer: string;
  activePage: string | null;
  toasts: { id: number; text: string; kind: 'info' | 'error' | 'success'; action?: { label: string; run: () => void } }[];
  canUndo: boolean;
  canRedo: boolean;
  /** increments to request re-render of overlays (tool previews) */
  overlayTick: number;
  materialBrush: string | null;
  hiddenTypes: string[];
  /** object types hidden only in the 2D plan view (makes editing under trees/pergolas easy in split view) */
  hidden2dTypes: string[];
  /** overlapping objects under the last 2D click for quick layer cycling */
  overlapStack: { ids: string[]; index: number; p: { x: number; y: number } } | null;
}

const CONFIG_KEY = 'groundwork.config.v1';

function loadConfig(): Config {
  const def: Config = {
    units: 'imperial',
    gridSize: 0.3048,
    autosaveMinutes: 5,
    quality: 'high',
    showTips: true,
    invertZoom: false,
    dragPans: true,
    walkSpeed: 1.4,
    presentationSpeed: 1,
    company: '',
    designer: '',
    logo: '',
    theme: 'dark',
    webTheme: 'dark',
    webThemeModified: 0,
  };
  try {
    const raw = localStorage.getItem(CONFIG_KEY);
    if (raw) {
      const parsed = JSON.parse(raw) as Partial<Config>;
      const saved = { ...def, ...parsed };
      const { webTheme, webThemeModified } = migrateStudioThemeConfig(parsed);
      return {
        ...saved,
        theme: parsed.theme === 'light' ? 'light' : 'dark',
        webTheme,
        webThemeModified,
        features: upgradeSavedFeatures(saved.features),
      };
    }
  } catch {
    /* ignore */
  }
  return def;
}

type Listener = () => void;

class Store {
  private state: AppState;
  private listeners = new Set<Listener>();
  private past: Project[] = [];
  private future: Project[] = [];
  private txBase: Project | null = null;
  private txLabel = '';
  private siteCache: { project: Project; model: SiteModel } | null = null;
  private toastId = 1;

  constructor() {
    const config = loadConfig();
    setUnits(config.units);
    const project = newProject();
    project.units = config.units;
    this.state = {
      screen: 'home',
      project,
      stage: 'project',
      view: 'split',
      tool: 'select',
      create: null,
      placing: null,
      toolOpts: { brushRadius: 2, brushStrength: 0.5, paintMaterial: 'mulch-brown', symbol: 'outlet', textValue: 'Note' },
      selection: [],
      sub: null,
      hover: null,
      snaps: { grid: true, endpoint: true, midpoint: true, edge: true, angle: true, guides: true, center: true },
      showGrid: true,
      fastEdit: false,
      slopeMap: false,
      showContours: true,
      showSetbacks: false,
      showDrainage: false,
      showSunMap: false,
      sunMapSeason: 'summer',
      config,
      dirty: false,
      lastSaved: null,
      notSaved: false,
      saveState: 'idle',
      viewOnly: false,
      library: { tab: 'draw', search: '', category: '' },
      panel: { left: true, right: true },
      dialog: null,
      capture: null,
      presentation: false,
      walk: null,
      constructionView: 'markup',
      activeLayer: 'dim',
      activePage: null,
      toasts: [],
      canUndo: false,
      canRedo: false,
      overlayTick: 0,
      materialBrush: null,
      hiddenTypes: [],
      hidden2dTypes: [],
      overlapStack: null,
    };
  }

  get = (): AppState => this.state;

  subscribe = (l: Listener) => {
    this.listeners.add(l);
    return () => this.listeners.delete(l);
  };

  private emit() {
    for (const l of this.listeners) l();
  }

  set(patch: Partial<AppState> | ((s: AppState) => Partial<AppState>)) {
    const p = typeof patch === 'function' ? patch(this.state) : patch;
    this.state = { ...this.state, ...p };
    if (p.config) {
      setUnits(this.state.config.units);
      try {
        localStorage.setItem(CONFIG_KEY, JSON.stringify(this.state.config));
      } catch {
        /* ignore */
      }
    }
    this.emit();
  }

  /** Site model (terrain + elevation resolver) for the current project, cached per project ref. */
  site(): SiteModel {
    const p = this.state.project;
    if (this.siteCache && this.siteCache.project === p) return this.siteCache.model;
    const model = new SiteModel(p, this.siteCache?.model);
    this.siteCache = { project: p, model };
    return model;
  }

  /** Replace the whole project (open / new). Clears history. */
  loadProject(p: Project, opts: { notSaved?: boolean } = {}) {
    this.past = [];
    this.future = [];
    this.txBase = null;
    setUnits(p.units);
    this.state = {
      ...this.state,
      project: p,
      selection: [],
      sub: null,
      overlapStack: null,
      dirty: false,
      canUndo: false,
      canRedo: false,
      screen: 'editor',
      notSaved: !!opts.notSaved,
      activePage: p.pages[0]?.id ?? null,
      config: { ...this.state.config, units: p.units },
    };
    this.emit();
  }

  /**
   * Put a whole other copy of the open project in place (a restored version), as one undo step. The id must match
   * the open project; it stays in the editor and is saved like any other change.
   */
  replaceProject(p: Project) {
    if (p.id !== this.state.project.id) return;
    if (this.txBase) this.commit();
    this.past.push(this.state.project);
    if (this.past.length > 150) this.past.shift();
    this.future = [];
    setUnits(p.units);
    this.state = {
      ...this.state,
      project: p,
      selection: [],
      sub: null,
      overlapStack: null,
      dirty: true,
      canUndo: true,
      canRedo: false,
      activePage: p.pages.some((pg) => pg.id === this.state.activePage) ? this.state.activePage : p.pages[0]?.id ?? null,
      config: { ...this.state.config, units: p.units },
    };
    this.emit();
  }

  /**
   * Modify the project. Each call is one undo step unless inside a transaction or `history` is false.
   */
  update(recipe: (d: Draft<Project>) => void, opts: { history?: boolean } = {}) {
    const before = this.state.project;
    const after = produce(before, (d) => {
      recipe(d);
    });
    if (after === before) return;
    after.modified = Date.now();
    if (opts.history !== false && !this.txBase) {
      this.past.push(before);
      if (this.past.length > 150) this.past.shift();
      this.future = [];
    }
    this.state = { ...this.state, project: after, dirty: true, canUndo: this.past.length > 0 || !!this.txBase, canRedo: this.future.length > 0 };
    this.emit();
  }

  begin(label = '') {
    if (this.txBase) return;
    this.txBase = this.state.project;
    this.txLabel = label;
  }
  commit() {
    if (!this.txBase) return;
    if (this.txBase !== this.state.project) {
      this.past.push(this.txBase);
      if (this.past.length > 150) this.past.shift();
      this.future = [];
    }
    this.txBase = null;
    this.set({ canUndo: this.past.length > 0, canRedo: this.future.length > 0 });
  }
  cancel() {
    if (!this.txBase) return;
    const base = this.txBase;
    this.txBase = null;
    this.state = { ...this.state, project: base };
    this.emit();
  }
  inTransaction() {
    return !!this.txBase;
  }

  undo() {
    if (this.txBase) this.commit();
    const prev = this.past.pop();
    if (!prev) return;
    this.future.push(this.state.project);
    this.state = { ...this.state, project: prev, dirty: true, canUndo: this.past.length > 0, canRedo: true, selection: this.state.selection.filter((id) => prev.objects.some((o) => o.id === id)), sub: null };
    setUnits(prev.units);
    this.emit();
  }
  redo() {
    const next = this.future.pop();
    if (!next) return;
    this.past.push(this.state.project);
    this.state = { ...this.state, project: next, dirty: true, canUndo: true, canRedo: this.future.length > 0, selection: this.state.selection.filter((id) => next.objects.some((o) => o.id === id)), sub: null };
    setUnits(next.units);
    this.emit();
  }

  /** Show a short message. An optional action adds a button (e.g. Undo) and keeps the toast up longer. */
  toast(text: string, kind: 'info' | 'error' | 'success' = 'info', action?: { label: string; run: () => void }) {
    const id = this.toastId++;
    this.set((s) => ({ toasts: [...s.toasts, { id, text, kind, action }] }));
    setTimeout(() => this.dismissToast(id), action ? 10000 : kind === 'error' ? 6000 : 3500);
    return id;
  }

  dismissToast(id: number) {
    this.set((s) => ({ toasts: s.toasts.filter((t) => t.id !== id) }));
  }

  bumpOverlay() {
    this.state = { ...this.state, overlayTick: this.state.overlayTick + 1 };
    this.emit();
  }
}

export const store = new Store();

function defaultEq(a: unknown, b: unknown): boolean {
  if (Object.is(a, b)) return true;
  if (Array.isArray(a) && Array.isArray(b)) return a.length === b.length && a.every((x, i) => Object.is(x, b[i]));
  return false;
}

export function useStore<T>(selector: (s: AppState) => T, eq: (a: T, b: T) => boolean = defaultEq): T {
  const last = useRef<{ v: T } | null>(null);
  return useSyncExternalStore(
    store.subscribe,
    () => {
      const v = selector(store.get());
      if (last.current && eq(last.current.v, v)) return last.current.v;
      last.current = { v };
      return v;
    },
    () => selector(store.get()),
  );
}

export function shallowArrayEq<T>(a: T[], b: T[]) {
  return a.length === b.length && a.every((x, i) => x === b[i]);
}

// ---------------------------------------------------------------------------- helpers

export function getObj(id: string): AnyObject | undefined {
  return store.get().project.objects.find((o) => o.id === id);
}

export function selectedObjects(): AnyObject[] {
  const { project, selection } = store.get();
  const set = new Set(selection);
  return project.objects.filter((o) => set.has(o.id));
}

export function select(ids: string[], additive = false) {
  const cur = store.get().selection;
  let next = ids;
  if (additive) {
    const s = new Set(cur);
    for (const id of ids) {
      if (s.has(id)) s.delete(id);
      else s.add(id);
    }
    next = [...s];
  }
  // expand groups
  const objs = store.get().project.objects;
  const groups = new Set(objs.filter((o) => next.includes(o.id) && o.groupId).map((o) => o.groupId));
  if (groups.size) {
    const extra = objs.filter((o) => o.groupId && groups.has(o.groupId)).map((o) => o.id);
    next = [...new Set([...next, ...extra])];
  }
  store.set({ selection: next, sub: null });
}

export function addObjects(objs: AnyObject[], selectThem = true) {
  store.update((d) => {
    for (const o of objs) d.objects.push(o as any);
  });
  if (selectThem) store.set({ selection: objs.map((o) => o.id), sub: null });
}

export function updateObj<T extends AnyObject>(id: string, recipe: (o: Draft<T>) => void, opts: { history?: boolean } = {}) {
  store.update((d) => {
    const o = d.objects.find((x) => x.id === id);
    if (o) recipe(o as Draft<T>);
  }, opts);
}

export function deleteObjects(ids: string[]) {
  if (!ids.length) return;
  const set = new Set(ids);
  store.update((d) => {
    d.objects = d.objects.filter((o) => !set.has(o.id) || o.locked);
  });
  store.set({ selection: [], sub: null });
}

export function setStage(stage: StageId) {
  store.set({ stage, tool: 'select', create: null, placing: null });
}
