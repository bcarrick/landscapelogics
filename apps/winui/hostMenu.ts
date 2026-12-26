// The native window's menu bar and title bar (MainWindow.cs) drive Studio through this file: the app sends a
// 'command' event with a menu item's id, and this page tells the app what the menus should show (which items are
// on, checked or greyed out) whenever Studio's state changes.
import { store, setStage, type AppState } from '@landscapelogics/studio/app/store';
import { isFeatureOn, setFeature } from '@landscapelogics/studio/app/featureState';
import type { FeatureId } from '@landscapelogics/studio/app/features';
import { readStudioTheme, studioThemes, type StudioTheme } from '@landscapelogics/studio/app/themes';
import { currentUser } from '@landscapelogics/studio/cloud/auth';
import { saveStudioPreference } from '@landscapelogics/studio/cloud/studioPreferences';
import {
  copySelection,
  cutSelection,
  paste,
  duplicateSelection,
  deleteSelection,
  selectAll,
  selectMatching,
  groupSelection,
  ungroupSelection,
  unhideAll,
  rotateSelection,
  mirrorSelection,
  goHomeFlow,
  saveNow,
  newProjectFlow,
  importFlow,
  exportFlow,
  guardUnsaved,
} from '@landscapelogics/studio/app/commands';
import { openAndKeep, parseProjectText } from '@landscapelogics/studio/app/persistence';
import type { StageId } from '@landscapelogics/studio/model/types';
import { notifyHost, onHostEvent } from './host';
import { nativeInspectorOn, toggleNativeInspector } from './inspectorBridge';
import { planLayerGroup, planLayerRows, hiddenPlanGroupCount, soloPlanLayer, togglePlanLayer } from '@landscapelogics/studio/plan/planLayers';

/** What the native menus show. Mirrored by MenuState in LandscapeLogics.WinUI/HostBridge.cs. */
export interface HostMenuState {
  screen: 'home' | 'editor';
  projectName: string;
  dirty: boolean;
  saving: boolean;
  canUndo: boolean;
  canRedo: boolean;
  selectionCount: number;
  view: '2d' | '3d' | 'split';
  walk: 'walk' | 'fly' | null;
  showGrid: boolean;
  snapToGrid: boolean;
  leftPanel: boolean;
  rightPanel: boolean;
  /** View → Windows inspector: the inspector is drawn with WinUI controls (inspectorBridge.ts). */
  nativeInspector: boolean;
  drawer: StageId;
  /** The six-theme preference. Older Studio data only has `theme`, so this can be null. */
  webTheme: StudioTheme | null;
  /** Legacy light/dark preference, retained for older hosts and saved settings. */
  theme: 'light' | 'dark';
  fastEdit: boolean;
  features: Record<FeatureId, boolean>;
  /** The sign-in screen (or the first sync after it) is showing instead of Studio. */
  accountGate: boolean;
  /** A Studio dialog or the Property Capture window is open: the page must be visible even on Home. */
  overlay: boolean;
  /** Property Capture is running minimized (its progress card is in the page). */
  captureMinimized: boolean;
  /** Studio's newest message, so the native Home can show it while the page is hidden. */
  toast: { id: number; text: string; kind: 'info' | 'error' | 'success' } | null;
  /**
   * 2D plan layers for the native title-bar flyout. Same groups and hidden set as the plan's Layers popover.
   * On only while a design is open, the site plan is showing, and Precision drawing aids is on. Not saved.
   */
  planLayers: {
    enabled: boolean;
    hiddenGroupCount: number;
    anyHidden: boolean;
    groups: { id: string; label: string; color: string; count: number; hidden: boolean; solo: boolean }[];
  };
}

let accountGateOpen = true;
let pushState: (() => void) | null = null;

/** Called by edition.tsx's account gate. */
export function setAccountGateOpen(open: boolean): void {
  if (accountGateOpen === open) return;
  accountGateOpen = open;
  pushState?.();
}

const FEATURE_IDS: FeatureId[] = [
  'propertyCapture',
  'presentation',
  'estimates',
  'construction',
  'analysis',
  'camera',
  'assistants',
  'precision',
  'fieldVisits',
];

function snapshot(s: AppState): HostMenuState {
  const features = {} as Record<FeatureId, boolean>;
  for (const id of FEATURE_IDS) features[id] = isFeatureOn(id);
  return {
    screen: s.screen,
    projectName: s.project.name,
    dirty: s.dirty,
    saving: s.saveState === 'saving',
    canUndo: s.canUndo,
    canRedo: s.canRedo,
    selectionCount: s.selection.length,
    view: s.view,
    walk: s.walk,
    showGrid: s.showGrid,
    snapToGrid: !!s.snaps.grid,
    leftPanel: s.panel.left,
    rightPanel: s.panel.right,
    nativeInspector: nativeInspectorOn(),
    drawer: s.stage,
    webTheme: s.config.webTheme ?? null,
    theme: s.config.theme,
    fastEdit: s.fastEdit,
    features,
    accountGate: accountGateOpen,
    overlay: !!s.dialog || (!!s.capture && !s.capture.minimized) || s.presentation,
    captureMinimized: !!s.capture?.minimized,
    toast: s.toasts.length ? (({ id, text, kind }) => ({ id, text, kind }))(s.toasts[s.toasts.length - 1]) : null,
    planLayers:
      s.screen === 'editor' && isFeatureOn('precision') && s.view !== '3d' && !s.presentation
        ? {
            enabled: true,
            hiddenGroupCount: hiddenPlanGroupCount(s.hidden2dTypes),
            anyHidden: s.hidden2dTypes.length > 0,
            groups: planLayerRows(s.project.objects, s.hidden2dTypes),
          }
        : { enabled: false, hiddenGroupCount: 0, anyHidden: false, groups: [] },
  };
}

/** Opens a drawer (Present, Plans, Data) the way the toolbar buttons do, or closes it if it's already open. */
function toggleDrawer(target: StageId) {
  const s = store.get();
  if (s.stage === target && s.panel.right) setStage('project');
  else {
    setStage(target);
    if (!s.panel.right) store.set((st) => ({ panel: { ...st.panel, right: true } }));
  }
}

function inEditor(): boolean {
  return store.get().screen === 'editor';
}

/** Runs a menu item. The ids are the Tag values of MainWindow.cs's menu items. */
export function runHostCommand(id: string): void {
  const s = store.get();
  const editor = inEditor();
  if (id === 'view.planLayers.showAll' || id.startsWith('view.planLayers.toggle.') || id.startsWith('view.planLayers.solo.')) {
    if (!editor || !isFeatureOn('precision')) return;
    if (id === 'view.planLayers.showAll') {
      store.set({ hidden2dTypes: [] });
      return;
    }
    const toggleId = id.startsWith('view.planLayers.toggle.') ? id.slice('view.planLayers.toggle.'.length) : '';
    const soloId = id.startsWith('view.planLayers.solo.') ? id.slice('view.planLayers.solo.'.length) : '';
    const group = planLayerGroup(toggleId || soloId);
    if (!group) return;
    store.set({
      hidden2dTypes: toggleId ? togglePlanLayer(s.hidden2dTypes, group.types) : soloPlanLayer(s.hidden2dTypes, group.types),
      overlapStack: null,
    });
    return;
  }
  if (id.startsWith('view.theme.')) {
    const theme = id.slice('view.theme.'.length) as StudioTheme;
    if (!studioThemes.some(({ id: known }) => known === theme)) {
      console.warn('[host] unknown Studio theme', theme);
      return;
    }
    setStudioTheme(theme);
    return;
  }
  if (id.startsWith('feature.')) {
    const f = id.slice('feature.'.length) as FeatureId;
    if (FEATURE_IDS.includes(f)) setFeature(f, !isFeatureOn(f));
    return;
  }
  switch (id) {
    // File
    case 'file.new':
      return newProjectFlow();
    case 'file.open':
      return void importFlow();
    case 'file.home':
      return goHomeFlow();
    case 'file.capture.show':
      if (s.capture) store.set({ capture: { minimized: false } });
      return;
    case 'file.save':
      if (editor) void saveNow();
      return;
    case 'file.export':
      if (editor) exportFlow();
      return;
    case 'file.versions':
      if (editor) store.set({ dialog: { kind: 'versions' } });
      return;
    case 'file.capture':
      store.set({ dialog: { kind: 'property-capture' } });
      return;
    case 'file.loadLot':
      if (editor) store.set({ dialog: { kind: 'gis' } });
      return;
    // Edit
    case 'edit.undo':
      if (editor) store.undo();
      return;
    case 'edit.redo':
      if (editor) store.redo();
      return;
    case 'edit.cut':
      if (editor) cutSelection();
      return;
    case 'edit.copy':
      if (editor) copySelection();
      return;
    case 'edit.paste':
      if (editor) paste();
      return;
    case 'edit.duplicate':
      if (editor) duplicateSelection();
      return;
    case 'edit.delete':
      if (editor) deleteSelection();
      return;
    case 'edit.selectAll':
      if (editor) selectAll();
      return;
    case 'edit.selectMatching':
      if (editor) selectMatching();
      return;
    case 'edit.group':
      if (editor) groupSelection();
      return;
    case 'edit.ungroup':
      if (editor) ungroupSelection();
      return;
    case 'edit.rotateLeft':
      if (editor) rotateSelection(-15);
      return;
    case 'edit.rotateRight':
      if (editor) rotateSelection(15);
      return;
    case 'edit.mirrorX':
      if (editor) mirrorSelection('x');
      return;
    case 'edit.mirrorY':
      if (editor) mirrorSelection('y');
      return;
    case 'edit.unhideAll':
      if (editor) unhideAll();
      return;
    // View
    case 'view.2d':
    case 'view.3d':
    case 'view.split':
      store.set({ view: id.slice(5) as AppState['view'] });
      return;
    case 'view.fit':
      window.dispatchEvent(new CustomEvent('gw-fit'));
      return;
    case 'view.grid':
      store.set({ showGrid: !s.showGrid });
      return;
    case 'view.snapGrid':
      store.set({ snaps: { ...s.snaps, grid: !s.snaps.grid } });
      return;
    case 'view.leftPanel':
      store.set({ panel: { ...s.panel, left: !s.panel.left } });
      return;
    case 'view.rightPanel':
      store.set({ panel: { ...s.panel, right: !s.panel.right } });
      return;
    case 'view.nativeInspector':
      toggleNativeInspector();
      pushState?.();
      return;
    case 'view.walk':
      if (editor && isFeatureOn('camera')) store.set({ view: '3d', walk: s.walk === 'walk' ? null : 'walk' });
      return;
    case 'view.fly':
      if (editor && isFeatureOn('camera')) store.set({ view: '3d', walk: s.walk === 'fly' ? null : 'fly' });
      return;
    case 'view.fastEdit':
      store.set({ fastEdit: !s.fastEdit });
      return;
    case 'view.present':
      if (editor && isFeatureOn('presentation')) store.set({ presentation: true, view: '3d', selection: [] });
      return;
    case 'view.media':
      if (editor && isFeatureOn('presentation')) store.set({ dialog: { kind: 'media' } });
      return;
    case 'view.theme':
      setStudioTheme(isLightTheme(store.get()) ? 'dark' : 'light');
      return;
    // Design drawers
    case 'drawer.presentation':
      if (editor && isFeatureOn('presentation')) toggleDrawer('presentation');
      return;
    case 'drawer.construction':
      if (editor && isFeatureOn('construction')) toggleDrawer('construction');
      return;
    case 'drawer.data':
      if (editor && isFeatureOn('estimates')) toggleDrawer('data');
      return;
    case 'design.library':
      if (editor) store.set({ dialog: { kind: 'design-library' } });
      return;
    case 'design.autoPopulate':
      if (editor) store.set({ dialog: { kind: 'auto-populate' } });
      return;
    case 'design.proposal':
      if (editor && isFeatureOn('estimates')) store.set({ dialog: { kind: 'proposal' } });
      return;
    // Tools
    case 'tools.aiProposals':
      if (editor && isFeatureOn('assistants')) store.set({ dialog: { kind: 'ai-design', data: { mode: 'proposals' } } });
      return;
    case 'tools.aiEdit':
      if (editor && isFeatureOn('assistants')) store.set({ dialog: { kind: 'ai-design', data: { mode: 'edit' } } });
      return;
    case 'tools.aiHistory':
      if (editor && isFeatureOn('assistants')) store.set({ dialog: { kind: 'ai-design', data: { mode: 'history' } } });
      return;
    case 'tools.assistants':
      if (isFeatureOn('assistants')) store.set({ dialog: { kind: 'chatgpt' } });
      return;
    case 'tools.settings':
      store.set({ dialog: { kind: 'config' } });
      return;
    // Help
    case 'help.shortcuts':
      store.set({ dialog: { kind: 'help' } });
      return;
    default:
      console.warn('[host] unknown menu command', id);
  }
}

function setStudioTheme(theme: StudioTheme): void {
  store.set((st) => ({
    config: {
      ...st.config,
      webTheme: theme,
      webThemeModified: Math.max(Date.now(), st.config.webThemeModified + 1),
      theme: theme === 'light' || theme === 'terracotta' ? 'light' : 'dark',
    },
  }));
  const user = currentUser();
  if (user) {
    void saveStudioPreference(theme, user.uid).catch((e) => {
      console.error('[host] saving Studio appearance failed', e);
    });
  }
}

function isLightTheme(state: AppState): boolean {
  const theme = readStudioTheme(state.config.webTheme ?? state.config.theme);
  return theme === 'light' || theme === 'terracotta';
}

/** Opens a design file the app read from disk (File → Open Recent, or a file opened while Landscape Logics was running). */
function openFileFromHost(payload: { path: string; text: string }) {
  guardUnsaved('open-file', async () => {
    try {
      const p = parseProjectText(payload.text);
      await openAndKeep(p);
      const name = payload.path.split(/[\\/]/).pop() || payload.path;
      store.toast(`Opened ${name}`, 'success');
    } catch (e) {
      store.toast('Could not open that file: ' + (e instanceof Error ? e.message : String(e)), 'error');
    }
  });
}

export function installHostMenu(): void {
  onHostEvent<{ id: string }>('command', (p) => {
    if (p && typeof p.id === 'string') runHostCommand(p.id);
  });
  onHostEvent<{ path: string; text: string }>('open-file', (p) => {
    if (p && typeof p.text === 'string') openFileFromHost(p);
  });

  let last = '';
  let queued = false;
  const push = () => {
    queued = false;
    const json = JSON.stringify(snapshot(store.get()));
    if (json === last) return;
    last = json;
    notifyHost('menu-state', JSON.parse(json));
  };
  pushState = push;
  store.subscribe(() => {
    if (queued) return;
    queued = true;
    // Many store changes come in bursts (dragging, typing): one update per burst is enough for the menus. A
    // microtask, not a frame or timer, because the page is hidden behind the native Home and those get throttled.
    queueMicrotask(push);
  });
  push();
  notifyHost('ready', { version: 1 });
}
