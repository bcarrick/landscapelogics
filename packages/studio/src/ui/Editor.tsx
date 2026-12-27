import { useEffect, useMemo, useRef, useState } from 'react';
import { AnimatePresence, motion } from 'motion/react';
import {
  Loader2,
  Smartphone,
  AlertCircle,
  Undo2,
  Redo2,
  Settings,
  Images,
  Play,
  Zap,
  Camera,
  Calculator,
  FileText,
  Maximize,
  Minus,
  Plus,
  Download,
  FolderOpen,
  HelpCircle,
  PanelLeft,
  PanelRight,
  Map as MapIcon,
  Box,
  Sparkles,
  Layers,
  Eye,
  EyeOff,
  ChevronUp,
  ChevronDown,
  Lock,
  Unlock,
  Sun,
  Sunset,
  Moon,
  Sunrise,
  Copy,
  RotateCw,
  FlipHorizontal,
  Trash2,
  Check,
  X,
  Home as HomeIcon,
  LayoutGrid,
  DollarSign,
  Droplets,
  ShieldAlert,
  Trees,
  Route,
  History,
  Hand,
  MoreHorizontal,
} from 'lucide-react';
import { store, useStore, setStage, select, getObj, selectedObjects, type ViewMode } from '../app/store';
import type { StageId } from '../model/types';
import { PlanCanvas, cursorEvents } from '../plan/PlanCanvas';
import {
  PLAN_LAYER_GROUPS,
  hiddenPlanGroupCount,
  planLayerCount,
  planLayerHidden,
  planLayerSolo,
  soloPlanLayer,
  togglePlanLayer,
} from '../plan/planLayers';
import { Viewport3D, setViewport, viewport } from '../three/Viewport3D';
import { tools, startDrawing } from '../app/tools';
import { isRibbonKind } from '../geom/freehand';
import { objectDisplayName } from '../app/hittest';
import { TYPE_LABELS } from '../model/defaults';
import {
  saveNow,
  exportFlow,
  importFlow,
  goHomeFlow,
  duplicateSelection,
  rotateSelection,
  mirrorSelection,
  deleteSelection,
  setHidden,
  setLocked,
} from '../app/commands';
import { buildDemoProject } from '../demo/demo';
import { setThumbnailProvider } from '../app/persistence';
import { TipCoach, platformKeys, isMacKeys } from './tips';
import { isTouchDevice, setLayoutOverride } from './device';
import { edition } from '@landscapelogics/edition';
import { fmtLen, fmtMoney } from '../lib/units';
import { computeEstimate } from '../data/smartData';
import { DEFAULT_FINANCING, monthlyPayment, parseBudgetRangeTarget } from '../crm/types';
import { computeSunMap, computeDrainage } from '../analysis/siteAnalysis';
import { computeSiteCompliance } from '../analysis/siteMetrics';
import { IconButton, SpringPill, EASE_OUT_BEZIER, cx, Kbd } from './kit';
import { BrandMark } from './BrandMark';
import { AnchoredMenu } from './AnchoredMenu';
import { Library } from './Library';
import { Panel } from './Panel';
import { ContextMenu, type CtxState } from './ContextMenu';
import { PageEditor } from '../construction/PageEditor';
import { PresentationOverlay } from '../presentation/PresentationOverlay';
import { AssistantsButton } from '../agent/AssistantsMenu';
import { useFeature } from '../app/featureState';

const LEFT_W_KEY = 'll.leftWidth.v1';
const RIGHT_W_KEY = 'll.rightWidth.v1';

function readSavedWidth(key: string, fallback: number, min: number, max: number): number {
  try {
    const n = Number(localStorage.getItem(key));
    if (Number.isFinite(n) && n >= min && n <= max) return n;
  } catch {
    /* ignore */
  }
  return fallback;
}

export function Editor() {
  const camera = useFeature('camera');
  const precision = useFeature('precision');
  const view = useStore((s) => s.view);
  const stage = useStore((s) => s.stage);
  const presentation = useStore((s) => s.presentation);
  const cview = useStore((s) => s.constructionView);
  const walk = useStore((s) => s.walk);
  const panTool = useStore((s) => s.tool === 'pan');
  const leftOpen = useStore((s) => s.panel.left);
  const rightOpen = useStore((s) => s.panel.right);
  const [leftWidth, setLeftWidth] = useState(() => readSavedWidth(LEFT_W_KEY, 264, 220, 360));
  const [rightWidth, setRightWidth] = useState(() => readSavedWidth(RIGHT_W_KEY, 308, 270, 460));
  const [resizing, setResizing] = useState<'left' | 'right' | null>(null);

  const planHost = useRef<HTMLDivElement>(null);
  const planRef = useRef<HTMLCanvasElement>(null);
  const vpHost = useRef<HTMLDivElement>(null);
  const plan = useRef<PlanCanvas | null>(null);
  const [ctx, setCtx] = useState<CtxState | null>(null);

  const startResize = (side: 'left' | 'right', e: React.PointerEvent) => {
    e.preventDefault();
    const startX = e.clientX;
    const startW = side === 'left' ? leftWidth : rightWidth;
    setResizing(side);
    let latest = startW;
    const onMove = (ev: PointerEvent) => {
      const dx = ev.clientX - startX;
      latest = side === 'left' ? Math.max(220, Math.min(360, startW + dx)) : Math.max(270, Math.min(460, startW - dx));
      if (side === 'left') setLeftWidth(latest);
      else setRightWidth(latest);
      plan.current?.resize();
      viewport?.resize();
    };
    const onUp = () => {
      setResizing(null);
      window.removeEventListener('pointermove', onMove);
      window.removeEventListener('pointerup', onUp);
      try {
        localStorage.setItem(side === 'left' ? LEFT_W_KEY : RIGHT_W_KEY, String(Math.round(latest)));
      } catch {
        /* ignore */
      }
      requestAnimationFrame(() => {
        plan.current?.resize();
        viewport?.resize();
      });
    };
    window.addEventListener('pointermove', onMove);
    window.addEventListener('pointerup', onUp);
  };

  useEffect(() => {
    const pc = new PlanCanvas(planRef.current!);
    plan.current = pc;
    pc.onContextMenu = (x, y, id, p, hits) => {
      if (id && !store.get().selection.includes(id)) store.set({ selection: [id], sub: null });
      setCtx({ x, y, id, view: '2d', p, hits });
    };
    const vp = new Viewport3D(vpHost.current!);
    setViewport(vp);
    vp.onContextMenu = (x, y, id) => {
      if (id && !store.get().selection.includes(id)) store.set({ selection: [id], sub: null });
      setCtx({ x, y, id, view: '3d' });
    };
    setThumbnailProvider(async () => {
      const c = await vp.capture(320, 200);
      return c.toDataURL('image/jpeg', 0.75);
    });
    const fit = () => pc.fit();
    window.addEventListener('gw-fit', fit);
    return () => {
      window.removeEventListener('gw-fit', fit);
      pc.dispose();
      vp.dispose();
      setViewport(null);
    };
  }, []);

  const showPlan = !presentation && (view === '2d' || view === 'split');
  const show3d = presentation || view === '3d' || view === 'split';
  useEffect(() => {
    viewport?.setVisible(show3d);
    plan.current?.resize();
    const syncSize = () => {
      plan.current?.resize();
      viewport?.resize();
    };
    const raf = requestAnimationFrame(syncSize);
    const t = window.setTimeout(syncSize, 295);
    return () => {
      cancelAnimationFrame(raf);
      window.clearTimeout(t);
    };
  }, [show3d, showPlan, stage, presentation, leftOpen, rightOpen, leftWidth, rightWidth]);

  const prevWalk = useRef<typeof walk>(null);
  useEffect(() => {
    if (!viewport) return;
    if (walk) viewport.enterWalk(walk);
    else if (prevWalk.current) viewport.exitWalk();
    prevWalk.current = walk;
  }, [walk]);

  const pages = stage === 'construction' && cview === 'pages' && !presentation;
  const widePanel = stage === 'data' || stage === 'construction' || stage === 'presentation';

  return (
    <div
      className="editor"
      style={presentation ? { gridTemplateRows: '0 1fr 0', gridTemplateColumns: '0 1fr 0' } : undefined}
    >
      {!presentation && <AppBar />}
      <div
        className={cx(
          'library',
          presentation && 'hidden',
          !presentation && !leftOpen && 'dock-closed',
          resizing === 'left' && 'is-resizing',
        )}
        aria-hidden={presentation || !leftOpen}
        {...(presentation || !leftOpen ? ({ inert: '' } as Record<string, string>) : {})}
        style={!presentation && leftOpen ? { width: leftWidth } : undefined}
      >
        <Library />
        {!presentation && leftOpen && (
          <div
            className={cx('pane-resizer right-edge', resizing === 'left' && 'dragging')}
            role="separator"
            aria-orientation="vertical"
            aria-label="Resize library sidebar"
            onPointerDown={(e) => startResize('left', e)}
          />
        )}
      </div>

      <div className="main">
        <div className="views" style={pages ? { visibility: 'hidden' } : undefined}>
          {/* 2D Site Plan Pane */}
          <div className={cx('view-pane', !showPlan && 'hidden')}>
            <div className="pane-head">
              <MapIcon size={13} />
              <span>Site plan</span>
              <div className="grow" />
              {precision && <PlanLayersButton />}
              <IconButton
                label={panTool ? 'Hand tool on: drag pans and never moves objects (click to go back to Select)' : 'Hand tool: drag pans and never moves objects (or hold Space)'}
                active={panTool}
                onClick={() => store.set(panTool ? { tool: 'select' } : { tool: 'pan', create: null, placing: null, materialBrush: null })}
              >
                <Hand size={13} />
              </IconButton>
              <IconButton label="Zoom out" onClick={() => plan.current?.zoomBy(0.8)}>
                <Minus size={13} />
              </IconButton>
              <IconButton label="Zoom in" onClick={() => plan.current?.zoomBy(1.25)}>
                <Plus size={13} />
              </IconButton>
              <IconButton label="Fit to site (F)" onClick={() => plan.current?.fit()}>
                <Maximize size={13} />
              </IconButton>
            </div>
            <div ref={planHost} className="pane-canvas plan-paper">
              <canvas ref={planRef} tabIndex={0} />
              <PlanOverlay plan={plan} />
            </div>
          </div>

          {/* 3D Preview Pane */}
          <div className={cx('view-pane', !show3d && 'hidden')}>
            {!presentation && (
              <div className="pane-head">
                <Box size={13} />
                <span>3D preview</span>
                {camera && <QuickLightingBar />}
                <div className="grow" />
                {camera && (
                <div className="pane-seg">
                  <button
                    className={cx(!walk && 'active')}
                    onClick={() => store.set({ walk: null })}
                    title="Orbit camera"
                  >
                    Orbit
                  </button>
                  <button
                    className={cx(walk === 'walk' && 'active')}
                    onClick={() => store.set({ walk: walk === 'walk' ? null : 'walk' })}
                    title={`Walkthrough (${platformKeys('Mod+W')})`}
                  >
                    Walk
                  </button>
                  <button
                    className={cx(walk === 'fly' && 'active')}
                    onClick={() => store.set({ walk: walk === 'fly' ? null : 'fly' })}
                    title={`Fly camera (${platformKeys('Mod+F')})`}
                  >
                    Fly
                  </button>
                </div>
                )}
                <button
                  className="pane-pill"
                  onClick={() => {
                    store.set({ walk: null });
                    viewport?.frameEyeLevel();
                  }}
                  title="Move camera to realistic human eye-level view"
                >
                  <Eye size={12} />
                  <span>Eye</span>
                </button>
                <IconButton
                  label="Hero 3/4 view"
                  onClick={() => {
                    store.set({ walk: null });
                    viewport?.frameHero();
                  }}
                >
                  <Maximize size={13} />
                </IconButton>
              </div>
            )}
            <div ref={vpHost} className="pane-canvas">
              {!presentation && <View3DOverlay />}
            </div>
          </div>
        </div>

        {pages && <PageEditor />}
        {!presentation && !pages && <HintBar />}
        {!pages && <TipCoach />}
        {!presentation && !pages && !walk && <SelectionActionBar />}
        {ctx && <ContextMenu state={ctx} onClose={() => setCtx(null)} />}
      </div>

      {!presentation && (
        <div
          className={cx(
            'panel',
            widePanel && 'wide',
            !rightOpen && 'dock-closed',
            resizing === 'right' && 'is-resizing',
          )}
          aria-hidden={!rightOpen}
          {...(!rightOpen ? ({ inert: '' } as Record<string, string>) : {})}
          style={rightOpen ? { width: widePanel ? Math.max(rightWidth, 420) : rightWidth } : undefined}
        >
          {rightOpen && (
            <div
              className={cx('pane-resizer left-edge', resizing === 'right' && 'dragging')}
              role="separator"
              aria-orientation="vertical"
              aria-label="Resize inspector sidebar"
              onPointerDown={(e) => startResize('right', e)}
            />
          )}
          <Panel />
        </div>
      )}
      {!presentation && <StatusBar />}
      {presentation && <PresentationOverlay />}
    </div>
  );
}

function AppBar() {
  const name = useStore((s) => s.project.name);
  const dirty = useStore((s) => s.dirty);
  const saveState = useStore((s) => s.saveState);
  const lastSaved = useStore((s) => s.lastSaved);
  const notSaved = useStore((s) => s.notSaved);
  const canUndo = useStore((s) => s.canUndo);
  const canRedo = useStore((s) => s.canRedo);
  const view = useStore((s) => s.view);
  const stage = useStore((s) => s.stage);
  const fast = useStore((s) => s.fastEdit);
  const leftOpen = useStore((s) => s.panel.left);
  const rightOpen = useStore((s) => s.panel.right);
  const assistants = useFeature('assistants');
  const fieldVisits = useFeature('fieldVisits');
  const estimates = useFeature('estimates');
  const capture = useFeature('propertyCapture');
  const present = useFeature('presentation');
  const construction = useFeature('construction');
  const camera = useFeature('camera');

  const toggleDrawer = (target: StageId) => {
    if (stage === target && rightOpen) {
      setStage('project');
    } else {
      setStage(target);
      if (!rightOpen) store.set((s) => ({ panel: { ...s.panel, right: true } }));
    }
  };

  const [moreOpen, setMoreOpen] = useState(false);
  const moreRef = useRef<HTMLButtonElement>(null);

  return (
    <div className="appbar">
      <button
        className="icon-btn brand-home-btn"
        onClick={goHomeFlow}
        title={`All projects (${platformKeys('Mod+O')})`}
        aria-label="All projects"
      >
        <BrandMark size={26} />
      </button>

      <IconButton
        label="Toggle Library sidebar"
        active={leftOpen}
        onClick={() => store.set((s) => ({ panel: { ...s.panel, left: !s.panel.left } }))}
      >
        <PanelLeft size={16} />
      </IconButton>

      <div className="sep" />

      <input
        className="project-name"
        aria-label="Project name"
        value={name}
        onChange={(e) => store.update((p) => void (p.name = e.target.value), { history: false })}
      />

      <button
        ref={moreRef}
        type="button"
        className={cx('icon-btn', moreOpen && 'active')}
        aria-label="Project menu"
        aria-expanded={moreOpen}
        aria-haspopup="menu"
        title="Project file, history, and tools"
        onClick={() => setMoreOpen((v) => !v)}
      >
        <MoreHorizontal size={16} />
      </button>
      {moreOpen && (
        <AnchoredMenu anchorRef={moreRef} align="left" className="assistants-menu" role="menu" ariaLabel="Project menu" onClose={() => setMoreOpen(false)}>
          <button
            type="button"
            role="menuitem"
            className="assistants-menu-item"
            onClick={() => {
              setMoreOpen(false);
              void importFlow();
            }}
          >
            <FolderOpen size={14} />
            <span>Open a project file…</span>
          </button>
          <button
            type="button"
            role="menuitem"
            className="assistants-menu-item"
            onClick={() => {
              setMoreOpen(false);
              void exportFlow();
            }}
          >
            <Download size={14} />
            <span>Download a copy (.landscapelogics)</span>
          </button>
          <button
            type="button"
            role="menuitem"
            className="assistants-menu-item"
            onClick={() => {
              setMoreOpen(false);
              store.set({ dialog: { kind: 'versions' } });
            }}
          >
            <History size={14} />
            <span>Version history</span>
          </button>
          {present && (
            <button
              type="button"
              role="menuitem"
              className="assistants-menu-item"
              onClick={() => {
                setMoreOpen(false);
                store.set({ dialog: { kind: 'media' } });
              }}
            >
              <Images size={14} />
              <span>Media viewer</span>
            </button>
          )}
          {fieldVisits && edition.fieldApp && (
            <button
              type="button"
              role="menuitem"
              className="assistants-menu-item"
              onClick={() => {
                setMoreOpen(false);
                window.open(edition.fieldApp!.inboxUrl(store.get().project.id), '_blank', 'noopener');
              }}
            >
              <Route size={14} />
              <span>Field visit inbox</span>
            </button>
          )}
          <div className="ctx-sep" />
          {camera && (
            <button
              type="button"
              role="menuitemcheckbox"
              aria-checked={fast}
              className="assistants-menu-item"
              onClick={() => {
                setMoreOpen(false);
                store.set({ fastEdit: !fast });
              }}
            >
              <Zap size={14} />
              <span>Fast edit mode (no shadows)</span>
              {fast && <Check size={13} style={{ marginLeft: 'auto', color: 'var(--accent-bright)' }} />}
            </button>
          )}
          <button
            type="button"
            role="menuitem"
            className="assistants-menu-item"
            onClick={() => {
              setMoreOpen(false);
              store.set({ dialog: { kind: 'help' } });
            }}
          >
            <HelpCircle size={14} />
            <span>Keyboard shortcuts</span>
          </button>
        </AnchoredMenu>
      )}

      <div className="sep" />

      <IconButton label={`Undo (${platformKeys('Mod+Z')})`} disabled={!canUndo} onClick={() => store.undo()}>
        <Undo2 size={15} />
      </IconButton>
      <IconButton label={`Redo (${platformKeys(isMacKeys ? 'Mod+Shift+Z' : 'Mod+Y')})`} disabled={!canRedo} onClick={() => store.redo()}>
        <Redo2 size={15} />
      </IconButton>
      <SaveStatus dirty={dirty} state={saveState} lastSaved={lastSaved} notSaved={notSaved} />

      {assistants && <AssistantsButton dark align="left" />}
      {isTouchDevice() && (
        <button className="toolbar-pill" title="Back to the touch-friendly viewer" onClick={() => setLayoutOverride(null)}>
          <Smartphone size={13} /> Mobile view
        </button>
      )}

      <div className="grow" />

      {/* Center Mac-style Plan | Split | 3D segmented control with spring pill */}
      <div className="view-toggle" role="group" aria-label="Viewport layout">
        {(
          [
            ['2d', 'Plan'],
            ['split', 'Split'],
            ['3d', '3D'],
          ] as [ViewMode, string][]
        ).map(([v, label]) => (
          <button
            type="button"
            key={v}
            className={cx(view === v && 'active')}
            aria-pressed={view === v}
            onClick={() => store.set({ view: v, walk: null })}
            title={v === 'split' ? 'Side by side (Tab cycles views)' : label + ' view (Tab cycles views)'}
          >
            {view === v && <SpringPill layoutId="editor-view-pill" variant="surface" />}
            {label}
          </button>
        ))}
      </div>

      <div className="grow" />

      {/* Right studio actions */}
      {estimates && <LiveBudgetGauge onOpenData={() => toggleDrawer('data')} />}

      {capture && (
        <IconButton
          label="Capture Property from Address…"
          onClick={() => store.set({ dialog: { kind: 'property-capture' } })}
        >
          <Camera size={16} />
        </IconButton>
      )}

      {(present || construction || estimates) && (
        <div className="stage-switch-group" role="group" aria-label="Studio workspace stages">
          {present && (
            <button
              type="button"
              className={cx('toolbar-pill', stage === 'presentation' && rightOpen && 'active')}
              aria-pressed={stage === 'presentation' && rightOpen}
              onClick={() => toggleDrawer('presentation')}
              title="Renders, 360° Panoramas, Photo Design, Video & Export"
              aria-label="Present"
            >
              {stage === 'presentation' && rightOpen && <SpringPill layoutId="editor-stage-pill" variant="soft" />}
              <Sparkles size={13} />
              <span className="pill-label">Present</span>
            </button>
          )}

          {construction && (
            <button
              type="button"
              className={cx('toolbar-pill', stage === 'construction' && rightOpen && 'active')}
              aria-pressed={stage === 'construction' && rightOpen}
              onClick={() => toggleDrawer('construction')}
              title="Markup Layers, Page Layout, PDF & DXF"
              aria-label="Plans"
            >
              {stage === 'construction' && rightOpen && <SpringPill layoutId="editor-stage-pill" variant="soft" />}
              <FileText size={13} />
              <span className="pill-label">Plans</span>
            </button>
          )}

          {estimates && (
            <button
              type="button"
              className={cx('toolbar-pill', stage === 'data' && rightOpen && 'active')}
              aria-pressed={stage === 'data' && rightOpen}
              onClick={() => toggleDrawer('data')}
              title="Quantities, Plant Schedule & Cost Estimates"
              aria-label="Data"
            >
              {stage === 'data' && rightOpen && <SpringPill layoutId="editor-stage-pill" variant="soft" />}
              <Calculator size={13} />
              <span className="pill-label">Data</span>
            </button>
          )}
        </div>
      )}

      <div className="sep" />

      {present && (
        <IconButton label="Client full-screen walkthrough" onClick={() => store.set({ presentation: true, view: '3d', selection: [] })}>
          <Play size={15} />
        </IconButton>
      )}
      <IconButton label="Settings (F7)" onClick={() => store.set({ dialog: { kind: 'config' } })}>
        <Settings size={15} />
      </IconButton>
      <IconButton
        label="Toggle Inspector sidebar"
        active={rightOpen}
        onClick={() => store.set((s) => ({ panel: { ...s.panel, right: !s.panel.right } }))}
      >
        <PanelRight size={16} />
      </IconButton>
    </div>
  );
}

export function fmtTime(t: number) {
  const h = Math.floor(t) % 24;
  const m = Math.round((t - Math.floor(t)) * 60);
  const ap = h >= 12 ? 'pm' : 'am';
  return `${((h + 11) % 12) + 1}:${String(m).padStart(2, '0')}${ap}`;
}

function fmtCompactMoney(n: number): string {
  if (n >= 1000000) return `$${(n / 1000000).toFixed(2)}M`;
  if (n >= 10000) return `$${(n / 1000).toFixed(1)}k`;
  return fmtMoney(n);
}

function LiveBudgetGauge({ onOpenData }: { onOpenData: () => void }) {
  const project = useStore((s) => s.project);
  const [open, setOpen] = useState(false);
  const btnRef = useRef<HTMLButtonElement>(null);

  const total = useMemo(() => {
    const lines = computeEstimate(project, store.site());
    return lines.reduce((sum, l) => sum + l.total, 0);
  }, [project]);

  const target = project.crm?.budgetTarget || parseBudgetRangeTarget(project.crm?.budgetRange) || 0;
  const fin = { ...DEFAULT_FINANCING, ...(project.crm?.financing ?? {}) };
  const pct = target > 0 ? Math.min(130, (total / target) * 100) : 0;
  const status = target <= 0 ? 'neutral' : total > target ? 'over' : pct >= 85 ? 'warn' : 'ok';
  const estMonthly = monthlyPayment(total, fin.apr, fin.termMonths);

  return (
    <div style={{ position: 'relative' }}>
      <button
        ref={btnRef}
        className={cx('budget-gauge', status)}
        aria-expanded={open}
        aria-haspopup="dialog"
        onClick={() => setOpen((v) => !v)}
        title={target > 0 ? `Live Estimate ${fmtMoney(total)} vs Target ${fmtMoney(target)} (${Math.round((total / target) * 100)}%)` : `Live Estimate ${fmtMoney(total)} · Click to set client budget target`}
      >
        <DollarSign size={12} />
        <span className="bg-val">{fmtCompactMoney(total)}</span>
        {target > 0 && (
          <>
            <span className="bg-sep">/</span>
            <span className="bg-target">{fmtCompactMoney(target)}</span>
            <span className="bg-bar">
              <span className="bg-fill" style={{ width: `${Math.min(100, pct)}%` }} />
            </span>
          </>
        )}
      </button>
      {open && (
        <AnchoredMenu anchorRef={btnRef} align="right" className="budget-popover" role="dialog" ariaLabel="Live budget gauge" onClose={() => setOpen(false)}>
          <div className="bp-head">
            <span>Live Budget Gauge</span>
            <button className="layer-reset" onClick={() => { setOpen(false); onOpenData(); }}>
              Open Estimate →
            </button>
          </div>
          <div className="bp-nums">
            <div>
              <div className="bp-lbl">Current Design</div>
              <div className="bp-big">{fmtMoney(total)}</div>
            </div>
            {target > 0 && (
              <div style={{ textAlign: 'right' }}>
                <div className="bp-lbl">{total > target ? 'Over Budget' : 'Remaining'}</div>
                <div className={cx('bp-big', total > target ? 'over' : 'ok')}>
                  {total > target ? `+${fmtMoney(total - target)}` : fmtMoney(target - total)}
                </div>
              </div>
            )}
          </div>
          {target > 0 && (
            <div className="bp-track">
              <div className={cx('bp-fill', status)} style={{ width: `${Math.min(100, pct)}%` }} />
            </div>
          )}
          <div className="bp-field">
            <label>Client Target Budget ($)</label>
            <input
              className="input"
              type="number"
              step={2500}
              min={0}
              placeholder="e.g. 50000"
              value={project.crm?.budgetTarget ?? ''}
              onChange={(e) => {
                const raw = e.target.value;
                const val = raw === '' ? undefined : Math.max(0, Number(raw));
                store.update(
                  (d) => {
                    if (!d.crm) d.crm = { status: 'designing', revisions: [], activities: [] };
                    d.crm.budgetTarget = val;
                  },
                  { history: false },
                );
              }}
            />
          </div>
          {total > 0 && (
            <div className="bp-fin">
              <span>Est. Financing ({fin.apr}% · {fin.termMonths} mo)</span>
              <strong>~{fmtMoney(estMonthly)}/mo</strong>
            </div>
          )}
          <div className="bp-actions">
            <button
              className="btn btn-sm btn-primary grow"
              onClick={() => {
                setOpen(false);
                store.set({ dialog: { kind: 'proposal' } });
              }}
            >
              Proposal PDF…
            </button>
          </div>
        </AnchoredMenu>
      )}
    </div>
  );
}

function PlanOverlay(p: { plan: React.MutableRefObject<PlanCanvas | null> }) {
  const north = useStore((s) => s.project.site.north);
  const units = useStore((s) => s.config.units);
  const [zoom, setZoom] = useState(() => p.plan.current?.view.zoom ?? 12);
  useEffect(() => {
    const onZoom = (e: Event) => setZoom((e as CustomEvent<number>).detail);
    cursorEvents.addEventListener('zoom', onZoom);
    if (p.plan.current) setZoom(p.plan.current.view.zoom);
    return () => cursorEvents.removeEventListener('zoom', onZoom);
  }, [p.plan]);

  const metric = units === 'metric';
  const unit = metric ? 1 : 0.3048;
  const target = 90 / Math.max(0.01, zoom) / unit;
  const nice = [1, 2, 5, 10, 20, 25, 50, 100, 200, 500].find((n) => n >= target) ?? 1000;
  const bar = { px: nice * unit * zoom, label: fmtLen(nice * unit, { short: true }) };
  return (
    <>
      <OverlapStackHUD />
      <AnalysisLegendHUD />
      <QuickStartBanner />
      <div className="scalebar">
        {bar.label}
        <div className="bar" style={{ width: bar.px }} />
      </div>
      <svg className="compass" viewBox="-30 -30 60 60" style={{ transform: `rotate(${north}deg)` }}>
        <circle r="24" fill="rgba(255,255,255,0.9)" stroke="rgba(30,38,32,0.22)" />
        <path d="M0,-18 L6,5 L0,1 L-6,5 Z" fill="#c92a2a" />
        <path d="M0,18 L6,5 L0,1 L-6,5 Z" fill="#adb5bd" />
        <text y="16" x="11" fontSize="10" fontWeight="800" fill="#1e2620">
          N
        </text>
      </svg>
    </>
  );
}

function PlanLayersButton() {
  const [open, setOpen] = useState(false);
  const hidden2d = useStore((s) => s.hidden2dTypes);
  const objects = useStore((s) => s.project.objects);
  const btnRef = useRef<HTMLButtonElement>(null);

  const hiddenGroupCount = hiddenPlanGroupCount(hidden2d);

  const toggleGroup = (types: string[]) => {
    store.set({ hidden2dTypes: togglePlanLayer(store.get().hidden2dTypes, types), overlapStack: null });
  };

  const soloGroup = (types: string[]) => {
    store.set({ hidden2dTypes: soloPlanLayer(store.get().hidden2dTypes, types), overlapStack: null });
  };

  return (
    <div style={{ position: 'relative' }}>
      <button
        ref={btnRef}
        className={cx('pane-pill', (open || hiddenGroupCount > 0) && 'active')}
        aria-expanded={open}
        aria-haspopup="dialog"
        onClick={() => setOpen((v) => !v)}
        title="Show, hide, or solo layers in 2D plan (3D stays intact)"
      >
        <Layers size={12} />
        <span>Layers{hiddenGroupCount > 0 ? ` (${hiddenGroupCount} off)` : ''}</span>
      </button>
      {open && (
        <AnchoredMenu anchorRef={btnRef} align="right" className="layer-popover" role="dialog" ariaLabel="2D Plan Layers" onClose={() => setOpen(false)}>
          <div className="layer-pop-head">
            <span>2D Plan Layers</span>
            {hidden2d.length > 0 && (
              <button className="layer-reset" onClick={() => store.set({ hidden2dTypes: [] })}>
                Show all
              </button>
            )}
          </div>
          <div className="layer-pop-sub">Hide overlapping layers in 2D while keeping them visible in 3D.</div>
          {PLAN_LAYER_GROUPS.map((g) => {
            const count = planLayerCount(objects, g.types);
            const isHidden = planLayerHidden(g, hidden2d);
            const isSolo = planLayerSolo(g, hidden2d);
            return (
              <div key={g.id} className={cx('layer-row', isHidden && 'off')}>
                <button className="layer-vis" onClick={() => toggleGroup(g.types)} title={isHidden ? 'Show in 2D' : 'Hide in 2D'}>
                  {isHidden ? <EyeOff size={13} /> : <Eye size={13} />}
                </button>
                <span className="layer-dot" style={{ background: g.color }} />
                <span className="layer-name" onClick={() => toggleGroup(g.types)}>
                  {g.label}
                </span>
                <span className="layer-count">{count}</span>
                <button
                  className={cx('layer-solo', isSolo && 'active')}
                  onClick={() => soloGroup(g.types)}
                  title={isSolo ? 'Exit solo' : 'Solo this layer in 2D'}
                >
                  Solo
                </button>
              </div>
            );
          })}
        </AnchoredMenu>
      )}
    </div>
  );
}

function OverlapStackHUD() {
  const stack = useStore((s) => s.overlapStack);
  const selection = useStore((s) => s.selection);
  const objects = useStore((s) => s.project.objects);
  const [expanded, setExpanded] = useState(false);
  const precision = useFeature('precision');

  if (!precision || !stack || stack.ids.length < 2) return null;
  const validIds = stack.ids.filter((id) => objects.some((o) => o.id === id));
  if (validIds.length < 2) return null;
  const activeId = selection.length === 1 && validIds.includes(selection[0]) ? selection[0] : validIds[Math.min(stack.index, validIds.length - 1)];
  const activeIdx = Math.max(0, validIds.indexOf(activeId));
  const activeObj = getObj(activeId);
  if (!activeObj) return null;

  return (
    <div className="overlap-hud" onPointerDown={(e) => e.stopPropagation()} onMouseLeave={() => store.set({ hover: null })}>
      <div className="overlap-bar">
        <Layers size={13} color="var(--accent-bright)" />
        <button
          className="overlap-title"
          onClick={() => setExpanded((v) => !v)}
          title="Click to pick any overlapping layer directly"
        >
          <span className="overlap-idx">
            {activeIdx + 1}/{validIds.length}
          </span>
          <span className="overlap-name">{objectDisplayName(activeObj)}</span>
        </button>
        <button className="overlap-btn" onClick={() => tools.cycleOverlap(-1)} title="Previous overlapping layer (Shift+C)">
          <ChevronUp size={14} />
        </button>
        <button className="overlap-btn" onClick={() => tools.cycleOverlap(1)} title="Next overlapping layer (Click again or C)">
          <ChevronDown size={14} />
        </button>
      </div>
      {expanded && (
        <div className="overlap-list">
          {validIds.map((id, i) => {
            const obj = getObj(id);
            if (!obj) return null;
            const isSel = id === activeId;
            return (
              <button
                key={id}
                className={cx('overlap-item', isSel && 'active')}
                onMouseEnter={() => store.set({ hover: id })}
                onClick={() => {
                  select([id], false);
                  store.set({ overlapStack: { ids: validIds, index: i, p: stack.p } });
                }}
              >
                <span className="overlap-num">{i + 1}</span>
                <span className="grow" style={{ textAlign: 'left', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                  {objectDisplayName(obj)}
                </span>
                {obj.locked && <Lock size={11} />}
                <span className="overlap-type">{TYPE_LABELS[obj.type] ?? obj.type}</span>
              </button>
            );
          })}
        </div>
      )}
    </div>
  );
}

function AnalysisLegendHUD() {
  const showSun = useStore((s) => s.showSunMap);
  const season = useStore((s) => s.sunMapSeason);
  const showDrain = useStore((s) => s.showDrainage);
  const showSetbacks = useStore((s) => s.showSetbacks);
  const project = useStore((s) => s.project);

  const sunRes = useMemo(() => (showSun ? computeSunMap(project, store.site(), season) : null), [showSun, project, season]);
  const drainRes = useMemo(() => (showDrain ? computeDrainage(project, store.site()) : null), [showDrain, project]);
  const compRes = useMemo(() => (showSetbacks ? computeSiteCompliance(project) : null), [showSetbacks, project]);

  if (!showSun && !showDrain && !showSetbacks) return null;

  return (
    <div className="analysis-hud" onPointerDown={(e) => e.stopPropagation()}>
      {showSun && sunRes && (
        <div className="ah-block">
          <div className="ah-head">
            <Sun size={12} color="#fab005" />
            <span>Sun-Hours</span>
            <div className="ah-seg">
              {(['summer', 'equinox', 'winter'] as const).map((sn) => (
                <button
                  key={sn}
                  className={cx(season === sn && 'active')}
                  onClick={() => store.set({ sunMapSeason: sn })}
                >
                  {sn === 'summer' ? 'Jun' : sn === 'equinox' ? 'Mar' : 'Dec'}
                </button>
              ))}
            </div>
            <button className="ah-close" onClick={() => store.set({ showSunMap: false })} title="Hide Sun Map">
              <X size={11} />
            </button>
          </div>
          <div className="ah-ramp">
            <span>0h Shade</span>
            <div className="ah-grad" />
            <span>8h+ Full</span>
          </div>
          {sunRes.conflicts.length > 0 && (
            <div className="ah-warn">
              {sunRes.conflicts.length} plant sunlight conflict{sunRes.conflicts.length > 1 ? 's' : ''}
            </div>
          )}
        </div>
      )}
      {showDrain && drainRes && (
        <div className="ah-block">
          <div className="ah-head">
            <Droplets size={12} color="#339af0" />
            <span>Stormwater Flow</span>
            <button className="ah-close" onClick={() => store.set({ showDrainage: false })} title="Hide Drainage">
              <X size={11} />
            </button>
          </div>
          <div className="ah-row">
            <span className="ah-dot" style={{ background: '#0ca678' }} /> &lt;4%
            <span className="ah-dot" style={{ background: '#1971c2', marginLeft: 6 }} /> 4–10%
            <span className="ah-dot" style={{ background: '#e8590c', marginLeft: 6 }} /> 10%+
          </div>
          {(drainRes.lowSpots.length > 0 || drainRes.foundationWarnings.length > 0) && (
            <div className="ah-warn">
              {drainRes.foundationWarnings.length > 0 && `${drainRes.foundationWarnings.length} slopes → house`}
              {drainRes.foundationWarnings.length > 0 && drainRes.lowSpots.length > 0 && ' · '}
              {drainRes.lowSpots.length > 0 && `${drainRes.lowSpots.length} low spot${drainRes.lowSpots.length > 1 ? 's' : ''}`}
            </div>
          )}
        </div>
      )}
      {showSetbacks && compRes && (
        <div className="ah-block">
          <div className="ah-head">
            <ShieldAlert size={12} color={compRes.violations.length || compRes.overImpervious ? '#ff6b6b' : '#fab005'} />
            <span>Coverage {compRes.imperviousPct.toFixed(1)}% / {compRes.maxImperviousPct}%</span>
            <button className="ah-close" onClick={() => store.set({ showSetbacks: false })} title="Hide Setbacks">
              <X size={11} />
            </button>
          </div>
          {compRes.violations.length > 0 && (
            <div className="ah-warn">
              {compRes.violations.length} setback violation{compRes.violations.length > 1 ? 's' : ''}
            </div>
          )}
        </div>
      )}
    </div>
  );
}

function View3DOverlay() {
  const walk = useStore((s) => s.walk);
  const gizmo = useStore((s) => s.toolOpts.gizmoMode ?? 'translate');
  const sel = useStore((s) => s.selection.length);
  return (
    <>
      {sel > 0 && (
        <div className="vp-top">
          <div className="floating">
            <button
              className={cx('btn btn-sm btn-ghost', gizmo === 'translate' && 'active')}
              onClick={() => store.set((s) => ({ toolOpts: { ...s.toolOpts, gizmoMode: 'translate' } }))}
            >
              Move
            </button>
            <button
              className={cx('btn btn-sm btn-ghost', gizmo === 'rotate' && 'active')}
              onClick={() => store.set((s) => ({ toolOpts: { ...s.toolOpts, gizmoMode: 'rotate' } }))}
            >
              Rotate
            </button>
          </div>
        </div>
      )}
      {walk && (
        <div className="walk-hud">
          <Kbd>W</Kbd>
          <Kbd>A</Kbd>
          <Kbd>S</Kbd>
          <Kbd>D</Kbd> move · drag to look · <Kbd>Shift</Kbd> run {walk === 'fly' && <>· <Kbd>E</Kbd>/<Kbd>Q</Kbd> up/down</>} · <Kbd>Esc</Kbd> exit
        </div>
      )}
    </>
  );
}

const TOOL_HINTS: Record<string, React.ReactNode> = {
  line: (
    <>
      Click to add points · click first point or <Kbd>Enter</Kbd> to finish · type a length then <Kbd>Enter</Kbd> · <Kbd>Shift</Kbd> locks angles
    </>
  ),
  polygon: <>Click to add points · double-click or click the first point to finish</>,
  arc: <>Click start, click end, move to bend, click to confirm · double-click to finish</>,
  curve: <>Click control points for a smooth curve · double-click to finish</>,
  rect: <>Drag from corner to corner</>,
  circle: <>Drag from the center outward</>,
  freehand: <>Press and drag like a brush from A to B — fits a smooth curve automatically</>,
  carve: <>Draw a closed shape inside the selected object to cut a hole</>,
  place: (
    <>
      Click to place · <Kbd>[</Kbd> <Kbd>]</Kbd> rotate · <Kbd>Esc</Kbd> to stop
    </>
  ),
  measure: <>Click and drag to measure distance and elevation change</>,
  measure3d: <>In 3D, click two points on any surface to add a 3D measurement</>,
  opening: <>Click on a house wall to add the selected door or window</>,
  gate: <>Click on a wall or fence to add a gate</>,
  'deck-stair': <>Click on a deck edge to add stairs</>,
  stairs: <>Click the top edge of the steps and drag in the direction they go down</>,
  score: <>Click two points across a concrete slab to add a score line</>,
  'terrain-point': <>Click to add an elevation point</>,
  'terrain-raise': <>Drag on the site to raise the ground</>,
  'terrain-lower': <>Drag on the site to lower the ground</>,
  'terrain-smooth': <>Drag on the site to smooth the ground</>,
  'terrain-flatten': <>Drag to flatten toward the starting height</>,
  'terrain-paint': <>Drag on the site to paint ground cover</>,
  text: <>Click to place text</>,
  dimension: <>Click two points, then click where the dimension line goes</>,
  callout: <>Click the point to call out, then where the label goes</>,
  'markup-line': <>Click to draw a line on the active layer · double-click to finish</>,
  symbol: <>Click to place the symbol</>,
  guide: <>Click two points to create a guide line</>,
  section: <>Click two points to create a cross-section cut</>,
  'background-scale': <>Click two points a known distance apart on the plot plan</>,
  triangulate: <>Pick reference points A and B, then click shapes to add layout dimensions</>,
};

function HintBar() {
  const tool = useStore((s) => s.tool);
  const brush = useStore((s) => s.materialBrush);
  const create = useStore((s) => s.create);
  useStore((s) => s.overlayTick);
  const hint = tools.overlay.hint;
  const hasDraft = !!tools.overlay.draft && tools.overlay.draft.length >= 2;
  const h =
    tool === 'freehand'
      ? isRibbonKind(create?.type, create?.kind)
        ? <>Drag from A to B to brush a smooth curved path (or loop back to trace an outline)</>
        : create?.closed
          ? <>Drag like a brush to sketch a smooth curve — close the loop or drag A → B for a straight back edge</>
          : <>Drag from A to B to sketch a smooth curve</>
      : TOOL_HINTS[tool];

  if (brush) {
    return (
      <div className="hint-bar">
        <span>Material brush active · Click any surface in 2D or 3D to paint · Hold Shift for coping/roof/cap</span>
        <button className="hint-action" onClick={() => store.set({ materialBrush: null })}>
          <Check size={12} /> Done
        </button>
      </div>
    );
  }
  if (tool === 'select' || (!h && !hint)) return null;
  const label = create ? (create.kind ? `${create.kind}` : TYPE_LABELS[create.type] ?? create.type) : tool.replace(/-/g, ' ');
  return (
    <div className="hint-bar">
      <span className="hint-badge">{label}</span>
      <span>{hint && tool === 'triangulate' ? hint : h}</span>
      {hasDraft && (
        <button className="hint-action primary" onClick={() => tools.finishCurrent()}>
          <Check size={12} /> Finish
        </button>
      )}
      <button className="hint-action" onClick={() => tools.cancelCurrent()}>
        <X size={12} /> Cancel
      </button>
    </div>
  );
}

function QuickLightingBar() {
  const time = useStore((s) => s.project.env.time);
  const quality = useStore((s) => s.config.quality);
  const setTime = (t: number) => store.update((d) => void (d.env.time = t), { history: false });
  const presets: { id: string; label: string; t: number; icon: React.ReactNode; active: boolean }[] = [
    { id: 'morning', label: 'Morning', t: 8.5, icon: <Sunrise size={12} />, active: time >= 6 && time < 10.5 },
    { id: 'day', label: 'Noon', t: 13.0, icon: <Sun size={12} />, active: time >= 10.5 && time < 16.5 },
    { id: 'golden', label: 'Golden', t: 18.6, icon: <Sunset size={12} />, active: time >= 16.5 && time < 20.2 },
    { id: 'night', label: 'Night', t: 21.5, icon: <Moon size={12} />, active: time >= 20.2 || time < 6 },
  ];
  const nextQuality = () => {
    const order: ('low' | 'medium' | 'high' | 'ultra')[] = ['low', 'medium', 'high', 'ultra'];
    const idx = (order.indexOf(quality) + 1) % order.length;
    store.set((s) => ({ config: { ...s.config, quality: order[idx] } }));
    store.toast(`3D Realism quality: ${order[idx].toUpperCase()}`, 'info');
  };
  return (
    <div className="quick-3d-bar">
      <div className="pane-seg" title="Quick lighting preset">
        {presets.map((p) => (
          <button key={p.id} className={cx(p.active && 'active')} onClick={() => setTime(p.t)} title={`${p.label} lighting`}>
            {p.icon}
          </button>
        ))}
      </div>
      <button
        className={cx('pane-pill', (quality === 'high' || quality === 'ultra') && 'active')}
        onClick={nextQuality}
        title="Click to cycle 3D graphics quality (High/Ultra enables 3D grass, AO & crisp shadows)"
      >
        {quality === 'ultra' ? 'Ultra' : quality === 'high' ? 'High' : quality === 'medium' ? 'Med' : 'Low'}
      </button>
    </div>
  );
}

function SelectionActionBar() {
  const selection = useStore((s) => s.selection);
  const tool = useStore((s) => s.tool);
  const brush = useStore((s) => s.materialBrush);
  const stack = useStore((s) => s.overlapStack);
  const precision = useFeature('precision');
  useStore((s) => s.project);
  if (selection.length === 0 || tool !== 'select' || brush) return null;
  const objs = selectedObjects();
  if (!objs.length) return null;
  const single = objs.length === 1 ? objs[0] : null;
  const allLocked = objs.every((o) => o.locked);
  const label = single ? objectDisplayName(single) : `${objs.length} objects`;
  const canAutoPopulate =
    single &&
    ((single.type === 'hardscape' && !single.water && single.kind !== 'pool' && single.kind !== 'spa' && single.kind !== 'pond' && single.kind !== 'stream') ||
      single.type === 'planter');
  const canSpaceAlong =
    single &&
    'points' in single &&
    Array.isArray((single as any).points) &&
    (single as any).points.length >= 2 &&
    single.type !== 'house';

  return (
    <AnimatePresence>
      {objs.length > 0 && (
        <motion.div
          key="sel-bar"
          className="sel-bar"
          initial={{ opacity: 0, y: 8, x: '-50%', scale: 0.96 }}
          animate={{ opacity: 1, y: 0, x: '-50%', scale: 1 }}
          exit={{ opacity: 0, y: 6, x: '-50%', scale: 0.96 }}
          transition={{ duration: 0.17, ease: EASE_OUT_BEZIER }}
          onPointerDown={(e) => e.stopPropagation()}
        >
          <span className="sel-bar-name">{label}</span>
          <span className="sel-bar-sep" />
          {canAutoPopulate && (
            <button
              className="sel-bar-btn accent"
              onClick={() => store.set({ dialog: { kind: 'auto-populate', data: { objectId: single.id } } })}
              title="Smart Auto-Populate this planting bed with layered, zone-aware plants"
            >
              <Trees size={13} />
              <span>Auto-Fill Plants</span>
            </button>
          )}
          {canSpaceAlong && (
            <button
              className="sel-bar-btn"
              onClick={() => store.set({ dialog: { kind: 'space-along-path', data: { objectId: single.id } } })}
              title="Space plants, path lights, or items evenly along this path/edge"
            >
              <Route size={13} />
              <span>Space Along</span>
            </button>
          )}
          {precision && stack && stack.ids.length > 1 && (
            <button className="sel-bar-btn" onClick={() => tools.cycleOverlap(1)} title="Switch to next overlapping object (C)">
              <Layers size={13} />
              <span>Next layer</span>
            </button>
          )}
          <button className="sel-bar-btn" disabled={allLocked} onClick={() => rotateSelection(90)} title="Rotate 90° (R for 15°)" aria-label="Rotate 90 degrees">
            <RotateCw size={13} />
          </button>
          <button className="sel-bar-btn" disabled={allLocked} onClick={() => mirrorSelection('x')} title="Flip horizontally" aria-label="Flip horizontally">
            <FlipHorizontal size={13} />
          </button>
          <button className="sel-bar-btn" onClick={duplicateSelection} title={`Duplicate (${platformKeys('Mod+D')})`} aria-label="Duplicate">
            <Copy size={13} />
          </button>
          <button className="sel-bar-btn" onClick={() => setLocked(selection, !allLocked)} title={allLocked ? 'Unlock' : 'Lock'} aria-label={allLocked ? 'Unlock' : 'Lock'}>
            {allLocked ? <Unlock size={13} /> : <Lock size={13} />}
          </button>
          <button className="sel-bar-btn" onClick={() => setHidden(selection, true)} title="Hide (H)" aria-label="Hide">
            <EyeOff size={13} />
          </button>
          <button className="sel-bar-btn danger" disabled={allLocked} onClick={deleteSelection} title="Delete (Del)" aria-label="Delete">
            <Trash2 size={13} />
          </button>
        </motion.div>
      )}
    </AnimatePresence>
  );
}

function QuickStartBanner() {
  const count = useStore((s) => s.project.objects.length);
  const tool = useStore((s) => s.tool);
  const [dismissed, setDismissed] = useState(false);
  if (count > 0 || tool !== 'select' || dismissed) return null;
  return (
    <div className="quickstart-banner" onPointerDown={(e) => e.stopPropagation()}>
      <span className="qs-label">Quick start:</span>
      <button className="qs-btn" onClick={() => startDrawing('rect', { type: 'house', closed: true })}>
        <HomeIcon size={12} /> Draw House
      </button>
      <button className="qs-btn" onClick={() => startDrawing('rect', { type: 'hardscape', kind: 'patio', closed: true })}>
        <LayoutGrid size={12} /> Draw Patio
      </button>
      <button className="qs-btn" onClick={() => store.set({ dialog: { kind: 'property-capture' } })}>
        <Camera size={12} /> Capture Address
      </button>
      <button
        className="qs-btn primary"
        onClick={() => {
          store.loadProject(buildDemoProject(), { notSaved: true });
          store.toast('Loaded Demo Backyard', 'success');
        }}
      >
        <Sparkles size={12} /> Load Demo Backyard
      </button>
      <button className="qs-close" onClick={() => setDismissed(true)} title="Dismiss">
        <X size={12} />
      </button>
    </div>
  );
}

function StatusBar() {
  const snaps = useStore((s) => s.snaps);
  const units = useStore((s) => s.config.units);
  const sel = useStore((s) => s.selection.length);
  const count = useStore((s) => s.project.objects.length);
  const grid = useStore((s) => s.showGrid);
  const contours = useStore((s) => s.showContours);
  const slope = useStore((s) => s.slopeMap);
  const setbacks = useStore((s) => s.showSetbacks);
  const drainage = useStore((s) => s.showDrainage);
  const sunMap = useStore((s) => s.showSunMap);
  const precision = useFeature('precision');
  const analysis = useFeature('analysis');
  const [cur, setCur] = useState<{ x: number; y: number } | null>(null);
  useEffect(() => {
    const f = (e: Event) => setCur((e as CustomEvent).detail);
    cursorEvents.addEventListener('cursor', f);
    return () => cursorEvents.removeEventListener('cursor', f);
  }, []);
  const toggle = (k: keyof typeof snaps) => store.set({ snaps: { ...snaps, [k]: !snaps[k] } });
  const h = cur ? store.site().terrain.heightAt(cur.x, cur.y) : 0;
  const toggleUnits = () => {
    const next = units === 'imperial' ? 'metric' : 'imperial';
    store.update((d) => void (d.units = next), { history: false });
    store.set((s) => ({ config: { ...s.config, units: next } }));
    store.toast(`Units switched to ${next === 'imperial' ? 'Feet & inches' : 'Meters'}`, 'info');
  };
  return (
    <div className="statusbar">
      <span style={{ minWidth: 215, color: 'var(--text-2)', fontVariantNumeric: 'tabular-nums' }}>
        {cur ? `X ${fmtLen(cur.x)}  ·  Y ${fmtLen(cur.y)}  ·  Elev ${fmtLen(h)}` : 'Select a shape in the library to start drawing.'}
      </span>
      {precision && (
        <div className="statusbar-group" role="group" aria-label="Snapping">
          <span className="statusbar-label">Snap</span>
          {(
            [
              ['grid', 'grid', 'Snap to grid'],
              ['endpoint', 'end', 'Snap to endpoints'],
              ['midpoint', 'mid', 'Snap to midpoints'],
              ['edge', 'edge', 'Snap to edges'],
              ['angle', 'angle', 'Snap to 15° angles'],
            ] as const
          ).map(([k, label, tip]) => (
            <button key={k} className={cx('snap', snaps[k] && 'on')} onClick={() => toggle(k)} title={tip} aria-pressed={snaps[k]}>
              {label}
            </button>
          ))}
        </div>
      )}
      <span className="grow" />
      <div className="statusbar-group" role="group" aria-label="Plan overlays">
        <span className="statusbar-label">Show</span>
        <button className={cx('snap', grid && 'on')} onClick={() => store.set({ showGrid: !grid })} title="Toggle 2D plan grid lines (G)" aria-pressed={grid}>
          grid lines
        </button>
        <button className={cx('snap', contours && 'on')} onClick={() => store.set({ showContours: !contours })} title="Toggle terrain elevation contour lines" aria-pressed={contours}>
          contours
        </button>
        {analysis && (
          <>
            <button className={cx('snap', slope && 'on')} onClick={() => store.set({ slopeMap: !slope })} title="Toggle terrain slope heatmap" aria-pressed={slope}>
              slope
            </button>
            <button className={cx('snap', setbacks && 'on')} onClick={() => store.set({ showSetbacks: !setbacks })} title="Toggle property setback envelope & violation check" aria-pressed={setbacks}>
              setbacks
            </button>
            <button className={cx('snap', drainage && 'on')} onClick={() => store.set({ showDrainage: !drainage })} title="Toggle stormwater drainage flow arrows & low-spot check" aria-pressed={drainage}>
              drainage
            </button>
            <button className={cx('snap', sunMap && 'on')} onClick={() => store.set({ showSunMap: !sunMap })} title="Toggle solar sun-hours heatmap & plant sun validation" aria-pressed={sunMap}>
              sun map
            </button>
          </>
        )}
      </div>
      <span className="statusbar-sep" aria-hidden="true" />
      <span style={{ color: 'var(--text-2)', fontVariantNumeric: 'tabular-nums' }}>
        {sel ? `${sel} selected · ` : ''}
        {count} objects
      </span>
      <button type="button" className="statusbar-unit-btn" onClick={toggleUnits} title="Click to switch between Feet & inches and Meters">
        {units === 'imperial' ? 'Feet & inches' : 'Meters'}
      </button>
    </div>
  );
}

const noCloud = () => ({ status: 'off' as const, error: null });
/** Where the account's copies stand (always "off" in an app without cloud sync). A constant per app. */
const useCloudStatus = edition.cloud?.useSyncStatus ?? noCloud;

/** Autosave status: "Saving…" while changes are pending, "Saved" once they're in the project library. */
function SaveStatus({ dirty, state, lastSaved, notSaved }: { dirty: boolean; state: 'idle' | 'saving' | 'error'; lastSaved: number | null; notSaved: boolean }) {
  const cloud = useCloudStatus();
  const [, tick] = useState(0);
  useEffect(() => {
    const t = window.setInterval(() => tick((n) => n + 1), 30_000);
    return () => clearInterval(t);
  }, []);
  const ago = lastSaved ? relativeTime(lastSaved) : null;
  if (state === 'error') {
    return (
      <button className="toolbar-pill save-pill error" onClick={saveNow} title={`The last save failed. Click to try again (${platformKeys('Mod+S')}).`}>
        <AlertCircle size={13} />
        <span>Retry save</span>
      </button>
    );
  }
  const busy = dirty || state === 'saving';
  if (!busy && notSaved) {
    return (
      <button className="toolbar-pill save-pill" onClick={saveNow} title="This sample isn't in your projects yet. Change anything, or click here, to keep it as a project.">
        <span>Not saved</span>
      </button>
    );
  }
  return (
    <button
      className={cx('toolbar-pill save-pill', busy && 'saving')}
      onClick={saveNow}
      title={
        busy
          ? 'Saving your changes…'
          : `All changes saved${ago ? ' ' + ago : ''} · ${cloud.status === 'synced' ? 'in your account' : cloud.status === 'syncing' ? 'uploading to your account' : cloud.status === 'offline' ? 'on this device; uploads when you’re back online' : cloud.status === 'error' ? 'on this device; cloud sync has a problem' : 'on this device'} (${platformKeys('Mod+S')})`
      }
    >
      {busy ? <Loader2 size={13} className="spin" /> : <Check size={13} />}
      <span>{busy ? 'Saving…' : 'Saved'}</span>
    </button>
  );
}

function relativeTime(t: number): string {
  const s = Math.round((Date.now() - t) / 1000);
  if (s < 45) return 'just now';
  const m = Math.round(s / 60);
  if (m < 60) return `${m} min ago`;
  const h = Math.round(m / 60);
  if (h < 24) return `${h} hr ago`;
  return new Date(t).toLocaleDateString(undefined, { month: 'short', day: 'numeric' });
}
