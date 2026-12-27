// Tool controller shared by the 2D plan and the 3D view. All coordinates are plan meters.
import type { Draft } from 'immer';
import type { AnyObject, PathPoint, Project, Vec2, HardscapeObj, DeckObj, HouseObj, WallObj, PaintStroke } from '../model/types';
import { store, getObj, select, addObjects, updateObj, type ToolId } from './store';
import { hitTest, hitTestAll, objectsInRect, snapPoint, type SnapResult } from './hittest';
import {
  newCustom,
  newDeck,
  newGuide,
  newHardscape,
  newHouse,
  newItem,
  newKitchen,
  newMarkup,
  newMeasure,
  newOpening,
  newPergola,
  newPlant,
  newPlanter,
  newPropertyLine,
  newSection,
  newStairs,
  newStringLights,
  newTerrainLine,
  newTerrainPoint,
  newWall,
  newImage3D,
} from '../model/defaults';
import { bulgeThrough, catmullRom, circlePath, closestOnPath, closestOnSegment, distanceAlong, ensureCCWPath, rectPath, segAt, segCount, segMid, simplify, tessellate, dist, pathSignedArea } from '../geom/path';
import { defaultRibbonWidth, fitFreehandPath, isClosedFreehandLoop, isRibbonKind, ribbonFromCenterline } from '../geom/freehand';
import { rotateObject, translateObject, selectionBounds, objectCenter, hasPath, isClosedShape } from '../model/transform';
import { parseLength, FT } from '../lib/units';
import { encodeF32, decodeF32 } from '../terrain/terrain';
import { uid } from '../lib/random';
import { getItemDef } from '../items/catalog';
import { newRoad } from '../model/road';
import { planDragIntent, type PlanDragIntent } from '../plan/dragIntent';

export interface PtrEvent {
  p: Vec2;
  /** snap / hit tolerance in meters */
  tol: number;
  hitId?: string | null;
  hitZ?: number;
  button: number;
  shift: boolean;
  ctrl: boolean;
  alt: boolean;
  view: '2d' | '3d';
}

export interface Handle {
  kind: 'vertex' | 'mid' | 'rotate' | 'hole-vertex';
  index: number;
  hole?: number;
  p: Vec2;
}

export interface Overlay {
  draft: PathPoint[] | null;
  draftClosed: boolean;
  cursor: Vec2 | null;
  snap: SnapResult | null;
  marquee: { a: Vec2; b: Vec2 } | null;
  measure: { a: Vec2; b: Vec2 } | null;
  typed: string;
  hint: string;
  brush: { p: Vec2; r: number } | null;
  ghost: { kind: 'plant' | 'item'; id: string; p: Vec2; rot: number } | null;
  triA: Vec2 | null;
  triB: Vec2 | null;
  /** all overlapping object IDs currently under the 2D cursor in select mode */
  hoverHits: string[];
}

type Drag =
  | {
      kind: 'move';
      start: Vec2;
      originals: Map<string, AnyObject>;
      moved: boolean;
      snapRef: Vec2;
      pendingCycle?: { ids: string[]; nextIndex: number; p: Vec2 };
    }
  | { kind: 'handle'; id: string; handle: Handle; original: AnyObject }
  | { kind: 'rotate'; center: Vec2; start: Vec2; originals: Map<string, AnyObject> }
  | { kind: 'marquee'; start: Vec2; additive: boolean }
  | { kind: 'rect'; start: Vec2 }
  | { kind: 'circle'; start: Vec2 }
  | { kind: 'freehand'; pts: Vec2[] }
  | { kind: 'brush'; last: number; target: number; stroke: PaintStroke | null }
  | { kind: 'stairs'; start: Vec2 }
  | { kind: 'measure'; start: Vec2 }
  | null;

const DRAW_TOOLS: ToolId[] = ['line', 'polygon', 'arc', 'curve', 'carve', 'road', 'markup-line', 'guide', 'section', 'score', 'dimension', 'callout', 'background-scale', 'measure3d', 'triangulate'];

function clone<T>(o: T): T {
  return JSON.parse(JSON.stringify(o));
}

class ToolController {
  overlay: Overlay = { draft: null, draftClosed: false, cursor: null, snap: null, marquee: null, measure: null, typed: '', hint: '', brush: null, ghost: null, triA: null, triB: null, hoverHits: [] };
  private drag: Drag = null;
  private arcPending = false;
  private lastPtr: PtrEvent | null = null;
  ghostRot = 0;
  private measurePts: { x: number; y: number; z: number }[] = [];

  get state() {
    return store.get();
  }

  private redraw() {
    store.bumpOverlay();
  }

  reset() {
    this.overlay.draft = null;
    this.overlay.marquee = null;
    this.overlay.measure = null;
    this.overlay.typed = '';
    this.overlay.brush = null;
    this.overlay.triA = this.overlay.triB = null;
    this.arcPending = false;
    this.drag = null;
    this.measurePts = [];
    this.redraw();
  }

  private hiddenFor(view: '2d' | '3d'): string[] {
    const s = this.state;
    return view === '2d' ? [...s.hiddenTypes, ...s.hidden2dTypes] : s.hiddenTypes;
  }

  /** What a press on the 2D plan should start: a pan of the view, or the current tool (see plan/dragIntent.ts). */
  dragIntent(e: PtrEvent): PlanDragIntent {
    const s = this.state;
    const quick = { tool: s.tool, button: e.button, shift: e.shift, ctrl: e.ctrl, alt: e.alt, dragPans: s.config.dragPans !== false };
    if (planDragIntent({ ...quick, materialBrush: false, onHandle: false, hits: [], selection: [] }) === 'tool') return 'tool';
    return planDragIntent({
      ...quick,
      materialBrush: !!s.materialBrush,
      onHandle: s.selection.length > 0 && !!this.hitHandle(e),
      hits: hitTestAll(s.project.objects, e.p, e.tol, s.stage, this.hiddenFor('2d')),
      selection: s.selection,
    });
  }

  /** Cycle through overlapping objects at the last click or current hover position. */
  cycleOverlap(delta: 1 | -1 = 1): boolean {
    const s = this.state;
    const stack = s.overlapStack;
    if (stack && stack.ids.length > 1) {
      const valid = stack.ids.filter((id) => !!getObj(id));
      if (valid.length > 1) {
        const curId = s.selection[0];
        const curIdx = Math.max(0, valid.indexOf(curId));
        const nextIdx = (curIdx + delta + valid.length) % valid.length;
        select([valid[nextIdx]], false);
        store.set({ overlapStack: { ids: valid, index: nextIdx, p: stack.p } });
        return true;
      }
    }
    const hh = this.overlay.hoverHits.filter((id) => !!getObj(id));
    if (hh.length > 1) {
      const curId = s.selection[0];
      const curIdx = hh.indexOf(curId);
      const nextIdx = curIdx >= 0 ? (curIdx + delta + hh.length) % hh.length : 0;
      select([hh[nextIdx]], false);
      store.set({ overlapStack: { ids: hh, index: nextIdx, p: this.overlay.cursor ?? { x: 0, y: 0 } } });
      return true;
    }
    return false;
  }

  /** Finish the active multi-point drawing (same as pressing Enter). */
  finishCurrent() {
    const s = this.state;
    const dr = this.overlay.draft;
    if (dr && DRAW_TOOLS.includes(s.tool)) {
      if (this.overlay.typed) {
        this.commitTyped();
        return;
      }
      const pts = dr.slice(0, -1);
      this.overlay.draft = null;
      this.arcPending = false;
      this.finishPoly(pts, false);
      this.redraw();
      return;
    }
    store.set({ tool: 'select', create: null, placing: null, materialBrush: null });
    this.overlay.ghost = null;
    this.reset();
  }

  /** Cancel the active drawing/placing tool (same as pressing Escape). */
  cancelCurrent() {
    if (this.drag && (this.drag.kind === 'move' || this.drag.kind === 'handle' || this.drag.kind === 'rotate')) store.cancel();
    this.overlay.ghost = null;
    this.reset();
    store.set({ tool: 'select', create: null, placing: null, materialBrush: null });
  }
  /** Grid size for snapping in meters. */
  gridSize(): number {
    return this.state.config.units === 'metric' ? (this.state.config.gridSize > 0.3 ? 0.5 : 0.25) : this.state.config.gridSize;
  }

  snap(e: PtrEvent, from?: Vec2 | null, excludeId?: string): SnapResult {
    const s = this.state;
    if (e.alt) return { p: e.p, kind: null };
    return snapPoint(s.project.objects, e.p, e.tol, {
      grid: this.gridSize(),
      snaps: s.snaps,
      from,
      shift: e.shift,
      excludeId,
      extra: this.overlay.draft ? this.overlay.draft.slice(0, -1) : undefined,
    });
  }

  // ------------------------------------------------------------------ handles
  handles(): Handle[] {
    const s = this.state;
    if (s.tool !== 'select') return [];
    const sel = s.selection.map((id) => getObj(id)).filter(Boolean) as AnyObject[];
    const out: Handle[] = [];
    if (sel.length === 1 && hasPath(sel[0]) && !sel[0].locked) {
      const o = sel[0];
      const closed = isClosedShape(o) || o.type === 'kitchen' ? isClosedShape(o) : false;
      o.points.forEach((p, i) => out.push({ kind: 'vertex', index: i, p: { x: p.x, y: p.y } }));
      const n = segCount(o.points, closed);
      for (let i = 0; i < n; i++) {
        const [a, b] = segAt(o.points, i);
        out.push({ kind: 'mid', index: i, p: segMid(a, b, a.b) });
      }
      if ('holes' in o)
        ((o as any).holes as PathPoint[][]).forEach((h, hi) => h.forEach((p, i) => out.push({ kind: 'hole-vertex', index: i, hole: hi, p: { x: p.x, y: p.y } })));
    }
    if (sel.length >= 1 && !sel.some((o) => o.locked)) {
      const b = selectionBounds(sel);
      if (b) out.push({ kind: 'rotate', index: -1, p: { x: (b.minX + b.maxX) / 2, y: b.maxY + Math.max(0.6, (b.maxY - b.minY) * 0.08) } });
    }
    return out;
  }

  private hitHandle(e: PtrEvent): Handle | null {
    let best: Handle | null = null;
    let bd = e.tol * 1.3;
    for (const h of this.handles()) {
      const d = dist(h.p, e.p);
      const w = h.kind === 'mid' ? 1.15 : 1;
      if (d * w < bd) {
        bd = d * w;
        best = h;
      }
    }
    return best;
  }

  // ------------------------------------------------------------------ pointer events
  down(e: PtrEvent) {
    this.lastPtr = e;
    const s = this.state;
    const tool = s.tool;
    if (e.button === 2) return;
    if (tool === 'select' || tool === 'pan') return this.selectDown(e);
    if (tool === 'place') return this.placeDown(e);
    if (tool.startsWith('terrain-') && tool !== 'terrain-point') return this.brushDown(e);
    const sp = this.snap(e, this.lastDraftPoint());
    const p = sp.p;
    switch (tool) {
      case 'rect':
      case 'markup-rect':
      case 'markup-cloud':
        this.drag = { kind: 'rect', start: p };
        this.overlay.draft = rectPath(p.x, p.y, p.x, p.y);
        this.overlay.draftClosed = true;
        break;
      case 'circle':
      case 'markup-circle':
        this.drag = { kind: 'circle', start: p };
        this.overlay.draft = circlePath(p.x, p.y, 0.01);
        this.overlay.draftClosed = true;
        break;
      case 'freehand':
        this.drag = { kind: 'freehand', pts: [p] };
        this.overlay.draft = [{ ...p }];
        this.overlay.draftClosed = false;
        break;
      case 'stairs':
        this.drag = { kind: 'stairs', start: p };
        break;
      case 'measure':
        this.drag = { kind: 'measure', start: p };
        this.overlay.measure = { a: p, b: p };
        break;
      case 'terrain-point': {
        const elev = s.toolOpts.elevation ?? store.site().terrain.heightAt(p.x, p.y) + 0.5;
        addObjects([newTerrainPoint(p.x, p.y, elev)]);
        break;
      }
      case 'opening':
        this.addOpening(p, e.tol);
        break;
      case 'gate':
        this.addGate(p, e.tol);
        break;
      case 'deck-stair':
        this.addDeckStair(p, e.tol);
        break;
      case 'text':
        addObjects([newMarkup('text', s.activeLayer === 'dim' ? 'text' : s.activeLayer, [{ ...p }], { text: s.toolOpts.textValue || 'Note', color: this.layerColor('text') })]);
        break;
      case 'symbol':
        addObjects([newMarkup('symbol', s.activeLayer, [{ ...p }], { symbol: s.toolOpts.symbol || 'outlet', color: this.layerColor(s.activeLayer) })]);
        break;
      case 'image3d':
        if (s.toolOpts.image3d) addObjects([newImage3D(p.x, p.y, s.toolOpts.image3d, s.toolOpts.image3dAspect || 1.5)]);
        store.set({ tool: 'select' });
        break;
      default:
        if (DRAW_TOOLS.includes(tool)) this.polyClick(e, p);
    }
    this.redraw();
  }

  move(e: PtrEvent) {
    this.lastPtr = e;
    const s = this.state;
    const tool = s.tool;
    const d = this.drag;
    if (tool === 'place') {
      const sp = e.ctrl ? this.snap(e) : { p: e.p, kind: null };
      const pl = s.placing;
      this.overlay.ghost = pl && pl.kind !== 'template' ? { kind: pl.kind, id: pl.id, p: sp.p, rot: this.ghostRot } : null;
      this.overlay.cursor = sp.p;
      this.redraw();
      return;
    }
    if (tool.startsWith('terrain-') && tool !== 'terrain-point') {
      this.overlay.brush = { p: e.p, r: s.toolOpts.brushRadius ?? 2 };
      if (d && d.kind === 'brush') this.brushMove(e);
      this.redraw();
      return;
    }
    if (d) {
      switch (d.kind) {
        case 'move':
          return this.moveDrag(e, d);
        case 'handle':
          return this.handleDrag(e, d);
        case 'rotate':
          return this.rotateDrag(e, d);
        case 'marquee':
          this.overlay.marquee = { a: d.start, b: e.p };
          this.redraw();
          return;
        case 'rect': {
          const p = this.snap(e).p;
          this.overlay.draft = rectPath(d.start.x, d.start.y, p.x, p.y);
          this.overlay.cursor = p;
          this.redraw();
          return;
        }
        case 'circle': {
          const p = this.snap(e).p;
          this.overlay.draft = circlePath(d.start.x, d.start.y, Math.max(0.05, dist(d.start, p)));
          this.overlay.cursor = p;
          this.redraw();
          return;
        }
        case 'freehand': {
          const step = Math.max(0.03, e.tol * 0.28);
          if (dist(d.pts[d.pts.length - 1], e.p) > step) {
            d.pts.push(e.p);
            this.overlay.draft = d.pts.map((q) => ({ ...q }));
            this.redraw();
          }
          return;
        }
        case 'stairs':
          this.overlay.measure = { a: d.start, b: e.p };
          this.redraw();
          return;
        case 'measure': {
          const p = this.snap(e, d.start).p;
          this.overlay.measure = { a: d.start, b: p };
          this.redraw();
          return;
        }
      }
    }
    // hover
    if (DRAW_TOOLS.includes(tool) || ['rect', 'circle', 'markup-rect', 'markup-circle', 'markup-cloud', 'text', 'symbol', 'terrain-point', 'opening', 'gate', 'deck-stair', 'stairs', 'freehand', 'measure', 'image3d'].includes(tool)) {
      const sp = this.snap(e, this.lastDraftPoint());
      this.overlay.snap = sp.kind ? sp : null;
      this.overlay.cursor = sp.p;
      if (this.overlay.draft && DRAW_TOOLS.includes(tool)) {
        const dr = this.overlay.draft;
        if (this.arcPending && dr.length >= 2) {
          const a = dr[dr.length - 2];
          const b = dr[dr.length - 1];
          a.b = bulgeThrough(a, b, sp.p);
        } else {
          dr[dr.length - 1] = { x: sp.p.x, y: sp.p.y };
        }
      }
      this.redraw();
    } else if (tool === 'select') {
      if (e.view === '2d') {
        const hits = hitTestAll(s.project.objects, e.p, e.tol, s.stage, this.hiddenFor('2d'));
        const hid = hits[0] ?? null;
        this.overlay.cursor = e.p;
        const prevLen = this.overlay.hoverHits.length;
        this.overlay.hoverHits = hits;
        if (hid !== s.hover) store.set({ hover: hid });
        else if (hits.length > 1 || prevLen > 1) this.redraw();
      } else {
        const hid = e.hitId !== undefined ? e.hitId : hitTest(s.project.objects, e.p, e.tol, s.stage, s.hiddenTypes);
        if (hid !== s.hover) store.set({ hover: hid });
      }
    }
  }

  up(e: PtrEvent) {
    this.lastPtr = e;
    const d = this.drag;
    const s = this.state;
    if (!d) return;
    this.drag = null;
    switch (d.kind) {
      case 'move':
        store.commit();
        if (!d.moved && d.pendingCycle) {
          const pc = d.pendingCycle;
          select([pc.ids[pc.nextIndex]], false);
          store.set({ overlapStack: { ids: pc.ids, index: pc.nextIndex, p: pc.p } });
        }
        break;
      case 'handle':
      case 'rotate':
        store.commit();
        break;
      case 'marquee': {
        const ids = objectsInRect(s.project.objects, d.start, e.p, s.stage);
        if (dist(d.start, e.p) > e.tol) select(ids, d.additive);
        this.overlay.marquee = null;
        break;
      }
      case 'rect': {
        const dr = this.overlay.draft;
        this.overlay.draft = null;
        if (dr && dist(dr[0], dr[2]) > e.tol) {
          if (s.tool === 'markup-rect' || s.tool === 'markup-cloud') this.addMarkupShape(s.tool === 'markup-rect' ? 'rect' : 'cloud', dr);
          else this.finishShape(dr, true);
        }
        break;
      }
      case 'circle': {
        const dr = this.overlay.draft;
        this.overlay.draft = null;
        if (dr && dist(d.start, this.snap(e).p) > e.tol) {
          if (s.tool === 'markup-circle') this.addMarkupShape('circle', dr);
          else this.finishShape(dr, true);
        }
        break;
      }
      case 'freehand': {
        this.overlay.draft = null;
        this.overlay.draftClosed = false;
        const fitTol = Math.max(0.07, e.tol * 0.55);
        const seamTol = Math.max(0.65, fitTol * 5.0);
        const c = s.create;
        if (isRibbonKind(c?.type, c?.kind)) {
          if (isClosedFreehandLoop(d.pts, seamTol)) {
            const loop = fitFreehandPath(d.pts, { closed: true, tol: fitTol, seamTol });
            if (loop.length >= 3) this.finishShape(loop, true);
          } else {
            const center = fitFreehandPath(d.pts, { closed: false, tol: fitTol });
            const width = typeof s.toolOpts.penWidth === 'number' && s.toolOpts.penWidth > 0.1
              ? s.toolOpts.penWidth
              : defaultRibbonWidth(c?.kind);
            const poly = ribbonFromCenterline(center, width, Math.min(0.05, fitTol * 0.45));
            if (poly.length >= 3) this.finishShape(poly, true);
          }
        } else if (this.shapeIsClosed()) {
          const pts = fitFreehandPath(d.pts, { closed: true, tol: fitTol, seamTol });
          if (pts.length >= 3) this.finishShape(pts, true);
        } else {
          const pts = fitFreehandPath(d.pts, { closed: false, tol: fitTol });
          if (pts.length >= 2) this.finishShape(pts, false);
        }
        break;
      }
      case 'brush':
        store.commit();
        break;
      case 'stairs': {
        const dir = { x: e.p.x - d.start.x, y: e.p.y - d.start.y };
        const rot = Math.hypot(dir.x, dir.y) > 0.1 ? Math.atan2(dir.y, dir.x) : -Math.PI / 2;
        const st = newStairs(d.start.x, d.start.y, rot);
        addObjects([st]);
        this.overlay.measure = null;
        store.set({ tool: 'select' });
        break;
      }
      case 'measure':
        // keep the measurement visible until the next action
        break;
    }
    this.redraw();
  }

  dblclick(e: PtrEvent) {
    const s = this.state;
    if (s.overlayTick < 0) return;
    if (this.overlay.draft && DRAW_TOOLS.includes(s.tool)) {
      // remove the floating point and finish
      const dr = this.overlay.draft.slice(0, -1);
      // a double click adds a duplicate point; collapse duplicates
      const ded: PathPoint[] = [];
      for (const p of dr) if (!ded.length || dist(ded[ded.length - 1], p) > 1e-3) ded.push(p);
      this.overlay.draft = null;
      this.arcPending = false;
      this.finishPoly(ded, false);
      this.redraw();
      return;
    }
    if (s.tool === 'select') {
      // double click on a mid handle inserts a vertex
      const h = this.hitHandle(e);
      if (h && h.kind === 'mid' && s.selection.length === 1) {
        this.insertVertex(s.selection[0], h.index, h.p);
        return;
      }
      const hid = e.hitId !== undefined ? e.hitId : hitTest(s.project.objects, e.p, e.tol, s.stage, s.hiddenTypes);
      if (hid) {
        const o = getObj(hid);
        if (o) {
          const st = (o as any).type;
          import('../model/defaults').then((m) => store.set({ stage: m.stageOf(st), selection: [hid] }));
        }
      }
    }
  }

  // ------------------------------------------------------------------ select / move
  private selectDown(e: PtrEvent) {
    const s = this.state;
    const hidden = this.hiddenFor(e.view);
    if (s.materialBrush) {
      const hid = e.hitId !== undefined ? e.hitId : hitTest(s.project.objects, e.p, e.tol, s.stage, hidden);
      applyMaterial(hid, s.materialBrush, e.shift);
      return;
    }
    const h = this.hitHandle(e);
    if (h && s.selection.length) {
      if (h.kind === 'rotate') {
        const objs = s.selection.map((id) => getObj(id)!).filter(Boolean);
        const b = selectionBounds(objs)!;
        const center = objs.length === 1 ? objectCenter(objs[0]) : { x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2 };
        store.begin('rotate');
        this.drag = { kind: 'rotate', center, start: e.p, originals: new Map(objs.map((o) => [o.id, clone(o)])) };
        return;
      }
      const o = getObj(s.selection[0]);
      if (o) {
        store.begin('edit');
        this.drag = { kind: 'handle', id: o.id, handle: h, original: clone(o) };
        store.set({ sub: h.kind === 'vertex' ? { vertex: h.index } : h.kind === 'mid' ? { edge: h.index } : null });
        return;
      }
    }
    const hits = e.hitId !== undefined ? (e.hitId ? [e.hitId] : []) : hitTestAll(s.project.objects, e.p, e.tol, s.stage, hidden);
    if (hits.length > 0) {
      const additive = e.shift || e.ctrl;
      let hid = hits[0];
      let pendingCycle: { ids: string[]; nextIndex: number; p: Vec2 } | undefined;

      if (e.view === '2d' && hits.length > 1 && !additive) {
        const curIdx = s.selection.length === 1 ? hits.indexOf(s.selection[0]) : -1;
        if (e.alt) {
          // Alt+click cycles immediately through the overlapping stack without dragging
          const nextIdx = curIdx >= 0 ? (curIdx + 1) % hits.length : 1 % hits.length;
          select([hits[nextIdx]], false);
          store.set({ overlapStack: { ids: hits, index: nextIdx, p: e.p } });
          return;
        }
        if (curIdx >= 0) {
          // Keep current selection so dragging works; if released without dragging, cycle to next layer underneath
          hid = hits[curIdx];
          const nextIdx = (curIdx + 1) % hits.length;
          pendingCycle = { ids: hits, nextIndex: nextIdx, p: e.p };
          store.set({ overlapStack: { ids: hits, index: curIdx, p: e.p } });
        } else {
          select([hits[0]], false);
          store.set({ overlapStack: { ids: hits, index: 0, p: e.p } });
        }
      } else {
        if (s.overlapStack) store.set({ overlapStack: null });
        if (!s.selection.includes(hid) || additive) select([hid], additive);
      }

      const sel = store.get().selection;
      const objs = sel.map((id) => getObj(id)!).filter((o) => o && !o.locked);
      if (objs.length && store.get().selection.includes(hid)) {
        store.begin('move');
        const sp = this.snap(e, null, hid);
        this.drag = {
          kind: 'move',
          start: e.p,
          originals: new Map(objs.map((o) => [o.id, clone(o)])),
          moved: false,
          snapRef: sp.kind && sp.kind !== 'grid' ? e.p : e.p,
          pendingCycle,
        };
      } else if (pendingCycle) {
        // Locked object at top of stack: cycle immediately on click so user can reach unlocked objects underneath
        select([pendingCycle.ids[pendingCycle.nextIndex]], false);
        store.set({ overlapStack: { ids: pendingCycle.ids, index: pendingCycle.nextIndex, p: pendingCycle.p } });
      }
      return;
    }
    if (!(e.shift || e.ctrl)) store.set({ selection: [], sub: null, overlapStack: null });
    if (e.view === '2d') this.drag = { kind: 'marquee', start: e.p, additive: e.shift || e.ctrl };
  }

  private moveDrag(e: PtrEvent, d: Extract<Drag, { kind: 'move' }>) {
    if (!d.moved && dist(e.p, d.start) < e.tol * 0.5) return;
    d.moved = true;
    // snap the grabbed point; exclude the dragged object itself
    const firstId = [...d.originals.keys()][0];
    const sp = this.snap({ ...e }, null, firstId);
    let dx = sp.p.x - d.start.x,
      dy = sp.p.y - d.start.y;
    if (sp.kind === 'grid' || sp.kind === null) {
      dx = e.p.x - d.start.x;
      dy = e.p.y - d.start.y;
      if (this.state.snaps.grid && !e.alt) {
        const g = this.gridSize();
        dx = Math.round(dx / g) * g;
        dy = Math.round(dy / g) * g;
      }
    }
    if (e.shift) {
      if (Math.abs(dx) > Math.abs(dy)) dy = 0;
      else dx = 0;
    }
    store.update(
      (p) => {
        for (const [id, orig] of d.originals) {
          const idx = p.objects.findIndex((o) => o.id === id);
          if (idx < 0) continue;
          const c = clone(orig);
          translateObject(c, dx, dy);
          p.objects[idx] = c as any;
        }
      },
      { history: false },
    );
    this.overlay.hint = `Δ ${fmt(dx)}, ${fmt(dy)}`;
  }

  private rotateDrag(e: PtrEvent, d: Extract<Drag, { kind: 'rotate' }>) {
    let ang = Math.atan2(e.p.y - d.center.y, e.p.x - d.center.x) - Math.atan2(d.start.y - d.center.y, d.start.x - d.center.x);
    const step = ((e.shift ? 15 : 5) * Math.PI) / 180;
    if (!e.alt) ang = Math.round(ang / step) * step;
    store.update(
      (p) => {
        for (const [id, orig] of d.originals) {
          const idx = p.objects.findIndex((o) => o.id === id);
          if (idx < 0) continue;
          const c = clone(orig);
          rotateObject(c, ang, d.center);
          p.objects[idx] = c as any;
        }
      },
      { history: false },
    );
    this.overlay.hint = `${Math.round((ang * 180) / Math.PI)}°`;
    this.redraw();
  }

  private handleDrag(e: PtrEvent, d: Extract<Drag, { kind: 'handle' }>) {
    const h = d.handle;
    const orig = d.original as any;
    const n = orig.points.length;
    let from: Vec2 | null = null;
    if (h.kind === 'vertex') from = orig.points[(h.index - 1 + n) % n];
    const sp = this.snap(e, from, d.id);
    const p = sp.p;
    store.update(
      (pr) => {
        const o = pr.objects.find((x) => x.id === d.id) as any;
        if (!o) return;
        if (h.kind === 'vertex') {
          o.points[h.index].x = p.x;
          o.points[h.index].y = p.y;
        } else if (h.kind === 'hole-vertex' && h.hole !== undefined) {
          o.holes[h.hole][h.index].x = p.x;
          o.holes[h.hole][h.index].y = p.y;
        } else if (h.kind === 'mid') {
          const a = orig.points[h.index],
            b = orig.points[(h.index + 1) % n];
          if (e.shift) {
            // move the whole segment
            const m0 = segMid(a, b, a.b);
            const dx = e.p.x - m0.x,
              dy = e.p.y - m0.y;
            o.points[h.index].x = a.x + dx;
            o.points[h.index].y = a.y + dy;
            o.points[(h.index + 1) % n].x = b.x + dx;
            o.points[(h.index + 1) % n].y = b.y + dy;
          } else {
            const bl = bulgeThrough(a, b, e.p);
            o.points[h.index].b = Math.abs(bl) < 0.02 ? undefined : bl;
          }
        }
      },
      { history: false },
    );
    this.overlay.snap = sp.kind ? sp : null;
    this.redraw();
  }

  insertVertex(id: string, seg: number, p: Vec2) {
    updateObj(id, (o: any) => {
      const a = o.points[seg];
      const bl = a.b;
      a.b = bl ? Math.tan(Math.atan(bl) / 2) : undefined;
      o.points.splice(seg + 1, 0, { x: p.x, y: p.y, b: bl ? Math.tan(Math.atan(bl) / 2) : undefined });
      shiftEdgeRefs(o, seg, +1);
    });
  }

  deleteVertex(id: string, index: number) {
    updateObj(id, (o: any) => {
      const min = isClosedShape(o) ? 3 : 2;
      if (o.points.length <= min) return;
      o.points.splice(index, 1);
      shiftEdgeRefs(o, index - 1, -1);
    });
    store.set({ sub: null });
  }

  // ------------------------------------------------------------------ drawing
  private lastDraftPoint(): Vec2 | null {
    const dr = this.overlay.draft;
    if (!dr || dr.length < 2) return null;
    return dr[dr.length - 2];
  }

  private shapeIsClosed(): boolean {
    const c = this.state.create;
    return c ? c.closed : true;
  }

  private polyClick(e: PtrEvent, p: Vec2) {
    const s = this.state;
    const tool = s.tool;
    const twoPoint = tool === 'guide' || tool === 'section' || tool === 'score' || tool === 'background-scale';
    if (tool === 'measure3d') {
      this.measurePts.push({ x: p.x, y: p.y, z: e.hitZ ?? store.site().surfaceAt(p.x, p.y).h });
      if (this.measurePts.length === 1) this.overlay.draft = [{ ...p }, { ...p }];
      if (this.measurePts.length === 2) {
        const [a, b] = this.measurePts;
        addObjects([newMeasure(a, b)]);
        this.measurePts = [];
        this.overlay.draft = null;
      }
      return;
    }
    if (tool === 'triangulate') {
      if (!this.overlay.triA) {
        this.overlay.triA = p;
        this.overlay.hint = 'Pick reference point B';
        return;
      }
      if (!this.overlay.triB) {
        this.overlay.triB = p;
        this.overlay.hint = 'Click shapes or points to add A/B layout dimensions. Esc to finish.';
        return;
      }
      this.addTriangulation(p, e);
      return;
    }
    if (!this.overlay.draft) {
      this.overlay.draft = [{ ...p }, { ...p }];
      this.overlay.draftClosed = false;
      if (tool === 'arc') this.arcPending = false;
      if (tool === 'dimension') this.overlay.hint = 'Click the second point';
      return;
    }
    const dr = this.overlay.draft;
    if (tool === 'arc') {
      if (!this.arcPending && dr.length >= 2) {
        // second click fixes the end point; next mouse moves bend the arc
        dr[dr.length - 1] = { ...p };
        this.arcPending = true;
        return;
      }
      if (this.arcPending) {
        this.arcPending = false;
        dr.push({ x: dr[dr.length - 1].x, y: dr[dr.length - 1].y });
        return;
      }
    }
    if (twoPoint && dr.length >= 2) {
      const a = dr[0];
      this.overlay.draft = null;
      this.finishTwoPoint(tool, a, p, e);
      return;
    }
    if (tool === 'dimension') {
      if (dr.length === 2) {
        dr[1] = { ...p };
        dr.push({ ...p });
        this.overlay.hint = 'Click to place the dimension line';
        return;
      }
      if (dr.length >= 3) {
        const pts = [dr[0], dr[1], { ...p }];
        this.overlay.draft = null;
        addObjects([newMarkup('dimension', 'dim', pts, { color: this.layerColor('dim') })], false);
        this.overlay.hint = '';
        return;
      }
    }
    if (tool === 'callout' && dr.length >= 2) {
      const pts = [dr[0], { ...p }];
      this.overlay.draft = null;
      addObjects([newMarkup('callout', 'text', pts, { text: s.toolOpts.textValue || 'Callout', color: this.layerColor('text') })]);
      return;
    }
    // close when clicking near the first point
    if (dr.length >= 4 && dist(p, dr[0]) < e.tol * 1.5) {
      const pts = dr.slice(0, -1);
      this.overlay.draft = null;
      this.finishPoly(pts, true);
      return;
    }
    dr[dr.length - 1] = { ...p };
    dr.push({ ...p });
  }

  private finishTwoPoint(tool: ToolId, a: Vec2, b: Vec2, e: PtrEvent) {
    if (dist(a, b) < 1e-3) return;
    if (tool === 'guide') addObjects([newGuide(a, b)], false);
    else if (tool === 'section') {
      const n = this.state.project.objects.filter((o) => o.type === 'section').length;
      addObjects([newSection(a, b, String.fromCharCode(65 + (n % 26)))]);
    } else if (tool === 'score') {
      const s = this.state;
      const target =
        (s.selection.length === 1 && getObj(s.selection[0])?.type === 'hardscape' ? s.selection[0] : null) ??
        hitTest(s.project.objects.filter((o) => o.type === 'hardscape'), a, e.tol, 'hardscape');
      if (target) {
        updateObj<HardscapeObj>(target, (o) => {
          o.scoring.lines.push({ a: { ...a }, b: { ...b } });
        });
      } else store.toast('Start the score line on a hardscape', 'error');
    } else if (tool === 'background-scale') {
      store.set({ dialog: { kind: 'background-scale', data: { a, b } } });
      store.set({ tool: 'select' });
    }
  }

  private finishPoly(pts: PathPoint[], closedByClick: boolean) {
    const s = this.state;
    const tool = s.tool;
    if (pts.length < 2) return;
    if (tool === 'road') {
      const road = newRoad(pts);
      if (road) {
        addObjects([road]);
        store.set({ tool: 'select' });
      }
      return;
    }
    if (tool === 'markup-line') {
      const layer = s.project.layers.find((l) => l.id === s.activeLayer);
      addObjects([newMarkup('line', s.activeLayer, pts, { color: layer?.color, dash: layer?.dash, lineLabel: layer?.lineLabel })], false);
      return;
    }
    if (tool === 'curve') {
      const closed = closedByClick || (this.shapeIsClosed() && pts.length >= 3);
      const smooth = catmullRom(pts, closed, 8);
      const simp = simplify(smooth, 0.01).map((q) => ({ x: q.x, y: q.y }));
      if (closed && simp.length > 2 && dist(simp[0], simp[simp.length - 1]) < 1e-3) simp.pop();
      this.finishShape(simp, closed);
      return;
    }
    const closed = closedByClick || (this.shapeIsClosed() && pts.length >= 3);
    this.finishShape(pts, closed);
  }

  /** Create the stage's object from a finished path. */
  finishShape(pts: PathPoint[], closed: boolean) {
    const s = this.state;
    const c = s.create;
    if (s.tool === 'carve') return this.carve(pts);
    if (!c) {
      store.toast('Pick what to draw from the stage tools first', 'error');
      return;
    }
    if (c.closed && pts.length < 3) return;
    const P = pts.map((p) => ({ x: p.x, y: p.y, b: p.b }));
    const defaults = (s.toolOpts.defaults ?? {})[c.type + (c.kind ? ':' + c.kind : '')] ?? {};
    let obj: AnyObject | null = null;
    switch (c.type) {
      case 'house':
        obj = newHouse(ensureCCWPath(P));
        break;
      case 'wall':
        obj = newWall(P, (c.kind as any) ?? 'wall', closed && c.closed !== false ? closed : false);
        break;
      case 'hardscape':
        if (c.kind === 'road') {
          obj = newRoad(P);
        } else {
          obj = newHardscape(P, (c.kind as any) ?? 'patio');
        }
        break;
      case 'deck':
        obj = newDeck(ensureCCWPath(P));
        break;
      case 'planter':
        obj = newPlanter(P);
        break;
      case 'custom':
        obj = newCustom(P);
        break;
      case 'pergola': {
        const pg = newPergola(ensureCCWPath(P));
        // rafters perpendicular to the longest edge
        let best = 0,
          ang = 0;
        for (let i = 0; i < pg.points.length; i++) {
          const a = pg.points[i],
            b = pg.points[(i + 1) % pg.points.length];
          const L = dist(a, b);
          if (L > best) {
            best = L;
            ang = Math.atan2(b.y - a.y, b.x - a.x);
          }
        }
        pg.angle = ((ang * 180) / Math.PI + 90) % 180;
        obj = pg;
        break;
      }
      case 'kitchen':
        obj = newKitchen(P);
        break;
      case 'terrainLine':
        obj = newTerrainLine(P, s.toolOpts.elevation ?? 1, closed);
        break;
      case 'propertyLine':
        obj = newPropertyLine(P, closed);
        break;
      case 'stringLights':
        obj = newStringLights(P);
        break;
      case 'markup':
        obj = newMarkup('line', s.activeLayer, P);
        break;
    }
    if (!obj) return;
    Object.assign(obj, clone(defaults));
    addObjects([obj]);
    store.set({ tool: 'select' });
  }

  private addMarkupShape(kind: 'rect' | 'circle' | 'cloud', pts: PathPoint[]) {
    const s = this.state;
    const layer = s.project.layers.find((l) => l.id === s.activeLayer);
    addObjects([newMarkup(kind, s.activeLayer, pts, { color: layer?.color ?? '#333', dash: 'solid' })], false);
  }

  private carve(pts: PathPoint[]) {
    const s = this.state;
    const id = s.selection[0];
    const o = id ? getObj(id) : null;
    if (!o || !('holes' in o)) {
      store.toast('Select a hardscape, deck, planter or custom shape before carving', 'error');
      return;
    }
    updateObj(o.id, (d: any) => {
      d.holes.push(pathSignedArea(pts) > 0 ? pts.slice().reverse() : pts);
    });
    store.set({ tool: 'select' });
  }

  private layerColor(id: string): string {
    return this.state.project.layers.find((l) => l.id === id)?.color ?? '#222';
  }

  private addTriangulation(p: Vec2, e: PtrEvent) {
    const s = this.state;
    const A = this.overlay.triA!,
      B = this.overlay.triB!;
    const hid = hitTest(s.project.objects, p, e.tol, s.stage, s.hiddenTypes);
    const targets: Vec2[] = [];
    const o = hid ? getObj(hid) : null;
    if (o && hasPath(o)) for (const q of o.points) targets.push({ x: q.x, y: q.y });
    else targets.push(this.snap(e).p);
    const marks = targets.flatMap((t) => [
      newMarkup('dimension', 'dim', [{ ...A }, { ...t }, { ...t }], { color: '#c92a2a', text: 'A' }),
      newMarkup('dimension', 'dim', [{ ...B }, { ...t }, { ...t }], { color: '#1864ab', text: 'B' }),
    ]);
    addObjects(marks, false);
  }

  private addOpening(p: Vec2, tol: number) {
    const s = this.state;
    let best: { id: string; edge: number; offset: number; d: number } | null = null;
    for (const o of s.project.objects) {
      if (o.type !== 'house') continue;
      const n = o.points.length;
      for (let i = 0; i < n; i++) {
        const a = o.points[i],
          b = o.points[(i + 1) % n];
        const r = closestOnSegment(p, a, b);
        if (r.d < Math.max(tol * 2, 0.6) && (!best || r.d < best.d)) best = { id: o.id, edge: i, offset: r.t * dist(a, b), d: r.d };
      }
    }
    if (!best) {
      store.toast('Click on a house wall to add a door or window', 'error');
      return;
    }
    const kind = (s.toolOpts.openingKind as any) ?? 'window';
    const b = best;
    updateObj<HouseObj>(b.id, (o) => {
      const op = newOpening(kind, b.edge, b.offset);
      const a = o.points[b.edge],
        c = o.points[(b.edge + 1) % o.points.length];
      const L = dist(a, c);
      op.offset = Math.max(op.width / 2 + 0.1, Math.min(L - op.width / 2 - 0.1, b.offset));
      o.openings.push(op as any);
    });
    store.set({ selection: [b.id] });
  }

  private addGate(p: Vec2, tol: number) {
    const s = this.state;
    let best: { id: string; pos: number; d: number } | null = null;
    for (const o of s.project.objects) {
      if (o.type !== 'wall') continue;
      const c = closestOnPath(p, o.points, o.closed);
      if (c.d < Math.max(tol * 2, 0.5) && (!best || c.d < best.d)) best = { id: o.id, pos: distanceAlong(o.points, o.closed, p), d: c.d };
    }
    if (!best) {
      store.toast('Click on a wall or fence to add a gate', 'error');
      return;
    }
    const b = best;
    updateObj<WallObj>(b.id, (o) => {
      o.gates.push({ id: uid('gt'), position: b.pos, width: s.toolOpts.gateWidth ?? (o.kind === 'fence' ? 4 * FT : 4 * FT), style: s.toolOpts.gateStyle ?? 'single' });
    });
    store.set({ selection: [b.id] });
  }

  private addDeckStair(p: Vec2, tol: number) {
    const s = this.state;
    let best: { id: string; edge: number; offset: number; d: number } | null = null;
    for (const o of s.project.objects) {
      if (o.type !== 'deck') continue;
      const n = o.points.length;
      for (let i = 0; i < n; i++) {
        const a = o.points[i],
          b = o.points[(i + 1) % n];
        const r = closestOnSegment(p, a, b);
        if (r.d < Math.max(tol * 2, 0.6) && (!best || r.d < best.d)) best = { id: o.id, edge: i, offset: r.t * dist(a, b), d: r.d };
      }
    }
    if (!best) {
      store.toast('Click on a deck edge to add stairs', 'error');
      return;
    }
    const b = best;
    updateObj<DeckObj>(b.id, (o) => {
      o.stairs.push({ id: uid('ds'), edge: b.edge, offset: b.offset, width: 4 * FT, railing: true });
    });
    store.set({ selection: [b.id] });
  }

  // ------------------------------------------------------------------ placement
  private placeDown(e: PtrEvent) {
    const s = this.state;
    const pl = s.placing;
    if (!pl) return;
    const p = e.ctrl ? this.snap(e).p : e.p;
    if (pl.kind === 'plant') {
      const o = newPlant(pl.id, p.x, p.y);
      if (s.toolOpts.plantScale) o.scale = s.toolOpts.plantScale;
      if (s.toolOpts.container) o.container = s.toolOpts.container;
      addObjects([o], false);
    } else if (pl.kind === 'item') {
      const it = newItem(pl.id, p.x, p.y, this.ghostRot);
      const tags = getItemDef(pl.id)?.tags ?? [];
      if (tags.includes('wall-mount')) it.elevation = 1.8;
      else if (tags.includes('hanging')) it.elevation = 2.2;
      addObjects([it], false);
    } else if (pl.kind === 'template') {
      import('./templates').then((m) => m.insertTemplate(pl.id, p));
      store.set({ tool: 'select', placing: null });
    }
    this.redraw();
  }

  // ------------------------------------------------------------------ terrain brushes
  private brushDown(e: PtrEvent) {
    const s = this.state;
    store.begin('terrain');
    const target = store.site().terrain.baseAt(e.p.x, e.p.y);
    let stroke: PaintStroke | null = null;
    if (s.tool === 'terrain-paint') {
      stroke = { material: s.toolOpts.paintErase ? '__erase__' : s.toolOpts.paintMaterial ?? 'mulch-brown', radius: s.toolOpts.brushRadius ?? 2, points: [], strength: s.toolOpts.brushStrength ?? 0.8 };
      const st = stroke;
      store.update((p) => {
        p.terrain.paint.push(st as any);
      }, { history: false });
    }
    this.drag = { kind: 'brush', last: 0, target, stroke };
    this.brushMove(e, true);
  }

  private brushMove(e: PtrEvent, force = false) {
    const d = this.drag;
    if (!d || d.kind !== 'brush') return;
    const now = performance.now();
    if (!force && now - d.last < 45) return;
    d.last = now;
    const s = this.state;
    const tool = s.tool;
    const r = s.toolOpts.brushRadius ?? 2;
    const k = s.toolOpts.brushStrength ?? 0.5;
    if (tool === 'terrain-paint') {
      store.update((p) => {
        const st = p.terrain.paint[p.terrain.paint.length - 1];
        if (!st) return;
        const last = st.points[st.points.length - 1];
        if (!last || Math.hypot(last[0] - e.p.x, last[1] - e.p.y) > r * 0.25) st.points.push([e.p.x, e.p.y]);
      }, { history: false });
      return;
    }
    const site = s.project.site;
    const field = store.site().terrain;
    store.update((p) => {
      const step = 0.5;
      const nx = Math.ceil(site.width / step) + 1,
        ny = Math.ceil(site.depth / step) + 1;
      let data: Float32Array;
      if (p.terrain.sculpt && p.terrain.sculpt.nx === nx && p.terrain.sculpt.ny === ny) data = decodeF32(p.terrain.sculpt.data);
      else data = new Float32Array(nx * ny);
      const sx = site.width / (nx - 1),
        sy = site.depth / (ny - 1);
      const i0 = Math.max(0, Math.floor((e.p.x - r - site.x) / sx)),
        i1 = Math.min(nx - 1, Math.ceil((e.p.x + r - site.x) / sx));
      const j0 = Math.max(0, Math.floor((e.p.y - r - site.y) / sy)),
        j1 = Math.min(ny - 1, Math.ceil((e.p.y + r - site.y) / sy));
      for (let j = j0; j <= j1; j++)
        for (let i = i0; i <= i1; i++) {
          const x = site.x + i * sx,
            y = site.y + j * sy;
          const dd = Math.hypot(x - e.p.x, y - e.p.y);
          if (dd > r) continue;
          const f = 0.5 + 0.5 * Math.cos((Math.PI * dd) / r);
          const kidx = j * nx + i;
          const cur = field.baseAt(x, y);
          if (tool === 'terrain-raise') data[kidx] += 0.06 * k * f;
          else if (tool === 'terrain-lower') data[kidx] -= 0.06 * k * f;
          else if (tool === 'terrain-flatten') data[kidx] += (d.target - cur) * 0.25 * k * f;
          else if (tool === 'terrain-smooth') {
            const avg = (field.baseAt(x - r * 0.3, y) + field.baseAt(x + r * 0.3, y) + field.baseAt(x, y - r * 0.3) + field.baseAt(x, y + r * 0.3)) / 4;
            data[kidx] += (avg - cur) * 0.5 * k * f;
          }
        }
      p.terrain.sculpt = { nx, ny, data: encodeF32(data) };
    }, { history: false });
  }

  // ------------------------------------------------------------------ keyboard
  /** Returns true if the key was consumed. */
  key(ev: KeyboardEvent): boolean {
    const s = this.state;
    const dr = this.overlay.draft;
    const drawing = !!dr && DRAW_TOOLS.includes(s.tool);
    if (ev.key === 'Escape') {
      if (drawing || this.drag || this.overlay.measure || this.overlay.triA) {
        if (this.drag && (this.drag.kind === 'move' || this.drag.kind === 'handle' || this.drag.kind === 'rotate')) store.cancel();
        this.reset();
        return true;
      }
      if (s.tool !== 'select') {
        store.set({ tool: 'select', placing: null });
        this.overlay.ghost = null;
        this.reset();
        return true;
      }
      if (s.selection.length) {
        store.set({ selection: [], sub: null });
        return true;
      }
      return false;
    }
    if (drawing) {
      if (ev.key === 'Enter') {
        if (this.overlay.typed) return this.commitTyped();
        const pts = dr!.slice(0, -1);
        this.overlay.draft = null;
        this.arcPending = false;
        this.finishPoly(pts, false);
        this.redraw();
        return true;
      }
      if (ev.key === 'Backspace') {
        if (this.overlay.typed) this.overlay.typed = this.overlay.typed.slice(0, -1);
        else if (dr!.length > 2) dr!.splice(dr!.length - 2, 1);
        else this.reset();
        this.redraw();
        return true;
      }
      if (/^[0-9.'"\-\s/,<a-z]$/i.test(ev.key) && !ev.ctrlKey && !ev.metaKey && ev.key.length === 1) {
        if (/[a-z]/i.test(ev.key) && !/[mcftin]/i.test(ev.key)) return false;
        this.overlay.typed += ev.key;
        this.redraw();
        return true;
      }
    }
    if (s.tool === 'place' && (ev.key === '[' || ev.key === ']')) {
      this.ghostRot += ((ev.key === '[' ? 15 : -15) * Math.PI) / 180;
      this.redraw();
      return true;
    }
    return false;
  }

  private commitTyped(): boolean {
    const dr = this.overlay.draft;
    if (!dr || dr.length < 2) return false;
    const txt = this.overlay.typed.trim();
    this.overlay.typed = '';
    const s = this.state;
    const parts = txt.split('<');
    const L = parseLength(parts[0], s.config.units);
    if (L === null || L <= 0) {
      store.toast(`Could not read "${txt}" as a length`, 'error');
      this.redraw();
      return true;
    }
    const a = dr[dr.length - 2];
    const cur = dr[dr.length - 1];
    let ang = Math.atan2(cur.y - a.y, cur.x - a.x);
    if (parts[1] !== undefined && parts[1].trim() !== '') ang = (Number(parts[1]) * Math.PI) / 180;
    if (!isFinite(ang) || (cur.x === a.x && cur.y === a.y && parts[1] === undefined)) ang = 0;
    const p = { x: a.x + Math.cos(ang) * L, y: a.y + Math.sin(ang) * L };
    dr[dr.length - 1] = p;
    dr.push({ ...p });
    this.redraw();
    return true;
  }
}

function fmt(m: number): string {
  return (Math.round(m * 100) / 100).toString();
}

/** Keep edge-indexed references (openings, stairs, gables) aligned after vertex insert/delete. */
function shiftEdgeRefs(o: any, afterSeg: number, delta: number) {
  const fix = (i: number) => (i > afterSeg ? i + delta : i);
  if (o.type === 'house') {
    for (const op of o.openings) op.edge = fix(op.edge);
    o.roof.gableEdges = o.roof.gableEdges.map(fix);
    o.roof.hipEdges = o.roof.hipEdges.map(fix);
    o.roof.shedEdge = fix(o.roof.shedEdge);
  }
  if (o.type === 'deck') {
    for (const st of o.stairs) st.edge = fix(st.edge);
    o.railing.skipEdges = o.railing.skipEdges.map(fix);
  }
  if (o.type === 'pergola' && o.posts.attachedEdge >= 0) o.posts.attachedEdge = fix(o.posts.attachedEdge);
}

export const tools = new ToolController();

/** Apply a material to an object's main surface (Shift = secondary surface such as coping, roof, cap). */
export function applyMaterial(id: string | null, mat: string, secondary = false) {
  if (!id) {
    store.update((p) => {
      p.terrain.material = { ...p.terrain.material, id: mat };
    });
    return;
  }
  updateObj(id, (o: any) => {
    switch (o.type) {
      case 'hardscape':
        if (secondary) o.coping.material = { ...o.coping.material, id: mat };
        else o.surface = { ...o.surface, id: mat };
        break;
      case 'deck':
        o.boards.material = { ...o.boards.material, id: mat };
        if (o.skirt) o.skirt.material = { ...o.skirt.material, id: mat };
        if (o.fascia) o.fascia.material = { ...o.fascia.material, id: mat };
        break;
      case 'planter':
        if (secondary) o.fill = { ...o.fill, id: mat };
        else o.wall = { ...o.wall, id: mat };
        break;
      case 'house':
        if (secondary) o.roofMat = { ...o.roofMat, id: mat };
        else o.wall = { ...o.wall, id: mat };
        break;
      case 'wall':
        if (o.kind === 'fence' || o.kind === 'railing') o.fence.material = { ...o.fence.material, id: mat };
        else if (secondary) o.cap.material = { ...o.cap.material, id: mat };
        else o.material = { ...o.material, id: mat };
        break;
      case 'kitchen':
        if (secondary) o.counter = { ...o.counter, id: mat };
        else o.base = { ...o.base, id: mat };
        break;
      case 'custom':
      case 'stairs':
      case 'pergola':
        o.material = { ...o.material, id: mat };
        break;
    }
  });
}

/** Set the active drawing tool for a stage creation spec. */
export function startDrawing(tool: ToolId, create: { type: AnyObject['type']; kind?: string; closed: boolean } | null) {
  tools.reset();
  store.set({ tool, create, placing: null, selection: tool === 'carve' ? store.get().selection : [] });
}

export function startPlacing(kind: 'plant' | 'item' | 'template', id: string) {
  tools.reset();
  store.set({ tool: 'place', placing: { kind, id }, create: null });
}

export type { Draft, Project };
void tessellate;
