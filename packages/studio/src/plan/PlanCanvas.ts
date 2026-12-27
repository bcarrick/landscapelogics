// Interactive 2D plan canvas: pan/zoom, pointer routing to tools, overlays.
import { store } from '../app/store';
import { tools, type PtrEvent } from '../app/tools';
import { drawPlan, W2S, S2W, type PlanView, clearPatternCache } from './render';
import { arcInfo, segAt, segCount, segLength, segMid, dist, pathArea, pathLength } from '../geom/path';
import { defaultRibbonWidth, isClosedFreehandLoop, isRibbonKind, strokeLength } from '../geom/freehand';
import { fmtLen, fmtArea } from '../lib/units';
import { materials } from '../three/materials';
import { thumbs } from '../three/thumbs';
import { getPlantDef } from '../plants/catalog';
import { drawPlantSymbol } from '../plants/symbols';
import { getItemDef } from '../items/catalog';
import { selectionBounds } from '../model/transform';
import { DRAG_THRESHOLD_PX, WheelClassifier } from './dragIntent';

/** Fires 'cursor' events with the plan position under the mouse (for the status bar). */
export const cursorEvents = new EventTarget();

export class PlanCanvas {
  canvas: HTMLCanvasElement;
  view: PlanView = { cx: 0, cy: 0, zoom: 12, w: 100, h: 100 };
  private dpr = 1;
  private raf = 0;
  private unsub: (() => void)[] = [];
  private panning: {
    x: number;
    y: number;
    cx: number;
    cy: number;
    moved?: boolean;
    /** Right button: a click without dragging opens the context menu. */
    right?: boolean;
    /** View-only: a tap picks an object. */
    tap?: boolean;
    /** Left button with the Select tool: a click without dragging selects, as if the drag never panned. */
    click?: PtrEvent;
  } | null = null;
  private wheel = new WheelClassifier();
  private pointers = new Map<number, { x: number; y: number }>();
  private pinch: { d: number; zoom: number } | null = null;
  private pinchedSinceDown = false;
  private spaceDown = false;
  private ro: ResizeObserver;
  private lastEmittedZoom = 0;
  onContextMenu: ((x: number, y: number, id: string | null, p: { x: number; y: number }, hits?: string[]) => void) | null = null;
  private lastClick = 0;

  constructor(canvas: HTMLCanvasElement) {
    this.canvas = canvas;
    this.ro = new ResizeObserver(() => this.resize());
    this.ro.observe(canvas.parentElement!);
    this.resize();
    canvas.addEventListener('pointerdown', this.onDown);
    canvas.addEventListener('pointermove', this.onMove);
    canvas.addEventListener('pointerup', this.onUp);
    canvas.addEventListener('pointercancel', this.onUp);
    canvas.addEventListener('wheel', this.onWheel, { passive: false });
    canvas.addEventListener('contextmenu', this.onContext);
    canvas.addEventListener('dblclick', this.onDbl);
    window.addEventListener('keydown', this.onKeyDown);
    window.addEventListener('keyup', this.onKeyUp);
    this.unsub.push(
      store.subscribe(() => {
        const id = store.get().project.id;
        if (id !== this.projectId) {
          this.projectId = id;
          this.fit();
        }
        this.request();
      }),
    );
    this.unsub.push(thumbs.onReady(() => this.request()));
    materials.onTextureReady = ((prev) => () => {
      prev?.();
      clearPatternCache();
      this.request();
    })(materials.onTextureReady);
    this.fit();
  }

  dispose() {
    this.ro.disconnect();
    cancelAnimationFrame(this.raf);
    this.unsub.forEach((u) => u());
    window.removeEventListener('keydown', this.onKeyDown);
    window.removeEventListener('keyup', this.onKeyUp);
  }

  resize() {
    const p = this.canvas.parentElement!;
    const r = p.getBoundingClientRect();
    this.dpr = Math.min(2, window.devicePixelRatio || 1);
    this.view.w = r.width;
    this.view.h = r.height;
    this.canvas.width = Math.max(1, Math.floor(r.width * this.dpr));
    this.canvas.height = Math.max(1, Math.floor(r.height * this.dpr));
    this.canvas.style.width = r.width + 'px';
    this.canvas.style.height = r.height + 'px';
    if (this.needsFit && r.width >= 120 && r.height >= 120) this.fit();
    this.request();
  }

  fit() {
    if (this.view.w < 120 || this.view.h < 120) {
      this.needsFit = true;
      return;
    }
    this.needsFit = false;
    const s = store.get().project.site;
    const b = selectionBounds(store.get().project.objects) ?? { minX: s.x, minY: s.y, maxX: s.x + s.width, maxY: s.y + s.depth };
    const minX = Math.min(b.minX, s.x),
      minY = Math.min(b.minY, s.y),
      maxX = Math.max(b.maxX, s.x + s.width),
      maxY = Math.max(b.maxY, s.y + s.depth);
    this.view.cx = (minX + maxX) / 2;
    this.view.cy = (minY + maxY) / 2;
    const w = Math.max(1, this.view.w - 60),
      h = Math.max(1, this.view.h - 60);
    this.view.zoom = Math.max(0.5, Math.min(w / (maxX - minX || 1), h / (maxY - minY || 1)));
    this.request();
  }

  zoomBy(f: number, sx = this.view.w / 2, sy = this.view.h / 2) {
    const before = S2W(this.view, sx, sy);
    this.view.zoom = Math.max(0.3, Math.min(600, this.view.zoom * f));
    const after = S2W(this.view, sx, sy);
    this.view.cx += before.x - after.x;
    this.view.cy += before.y - after.y;
    this.request();
  }

  request() {
    if (this.raf) return;
    this.raf = requestAnimationFrame(() => {
      this.raf = 0;
      this.draw();
    });
  }

  private capture(id: number) {
    try {
      this.canvas.setPointerCapture(id);
    } catch {
      /* the pointer is already gone (e.g. a very quick tap) */
    }
  }

  private ptr(ev: PointerEvent | MouseEvent): PtrEvent {
    const r = this.canvas.getBoundingClientRect();
    const sx = ev.clientX - r.left,
      sy = ev.clientY - r.top;
    return {
      p: S2W(this.view, sx, sy),
      tol: 7 / this.view.zoom,
      button: ev.button,
      shift: ev.shiftKey,
      ctrl: ev.ctrlKey || ev.metaKey,
      alt: ev.altKey,
      view: '2d',
    };
  }

  private onDown = (ev: PointerEvent) => {
    this.canvas.focus();
    this.pointers.set(ev.pointerId, { x: ev.clientX, y: ev.clientY });
    if (this.pointers.size === 2) {
      const [a, b] = [...this.pointers.values()];
      this.pinch = { d: Math.hypot(a.x - b.x, a.y - b.y), zoom: this.view.zoom };
      this.pinchedSinceDown = true;
      return;
    }
    const tool = store.get().tool;
    if (store.get().viewOnly) {
      // View-only (phones, tablets): drag pans, a tap picks an object to show its details.
      this.panning = { x: ev.clientX, y: ev.clientY, cx: this.view.cx, cy: this.view.cy, tap: true };
      this.capture(ev.pointerId);
      return;
    }
    if (ev.button === 1 || ev.button === 2 || this.spaceDown || (tool === 'pan' && ev.button === 0)) {
      // right click: context menu unless dragging
      this.panning = { x: ev.clientX, y: ev.clientY, cx: this.view.cx, cy: this.view.cy, right: ev.button === 2 };
      this.capture(ev.pointerId);
      return;
    }
    const e = this.ptr(ev);
    this.capture(ev.pointerId);
    if (tools.dragIntent(e) === 'pan') {
      // Dragging empty space or an unselected object pans; a plain click still selects (see onUp).
      this.panning = { x: ev.clientX, y: ev.clientY, cx: this.view.cx, cy: this.view.cy, click: e };
      return;
    }
    tools.down(e);
  };

  private onMove = (ev: PointerEvent) => {
    if (this.pointers.has(ev.pointerId)) this.pointers.set(ev.pointerId, { x: ev.clientX, y: ev.clientY });
    if (this.pinch && this.pointers.size === 2) {
      const [a, b] = [...this.pointers.values()];
      const d = Math.hypot(a.x - b.x, a.y - b.y);
      const r = this.canvas.getBoundingClientRect();
      this.zoomBy((this.pinch.zoom * (d / this.pinch.d)) / this.view.zoom, (a.x + b.x) / 2 - r.left, (a.y + b.y) / 2 - r.top);
      return;
    }
    if (this.panning) {
      const dx = ev.clientX - this.panning.x,
        dy = ev.clientY - this.panning.y;
      if (!this.panning.moved) {
        if (Math.hypot(dx, dy) <= DRAG_THRESHOLD_PX) return;
        this.panning.moved = true;
        this.setGrabbing(true);
      }
      this.view.cx = this.panning.cx - dx / this.view.zoom;
      this.view.cy = this.panning.cy + dy / this.view.zoom;
      this.request();
      return;
    }
    const e = this.ptr(ev);
    tools.move(e);
    this.updateCursor(e);
    this.cursorWorld = e.p;
    cursorEvents.dispatchEvent(new CustomEvent('cursor', { detail: { x: e.p.x, y: e.p.y } }));
  };

  cursorWorld: { x: number; y: number } | null = null;
  private projectId = store.get().project.id;
  private needsFit = false;

  private onUp = (ev: PointerEvent) => {
    this.pointers.delete(ev.pointerId);
    if (this.pointers.size < 2) this.pinch = null;
    const wasPinch = this.pinchedSinceDown;
    if (this.pointers.size === 0) this.pinchedSinceDown = false;
    if (this.panning) {
      const { moved, click } = this.panning;
      const right = this.panning.right && !moved;
      const tap = this.panning.tap && !moved && !wasPinch;
      this.panning = null;
      this.setGrabbing(false);
      if (click && !moved && !wasPinch) {
        tools.down(click);
        tools.up(click);
        return;
      }
      if (tap) {
        const e = this.ptr(ev);
        const s = store.get();
        import('../app/hittest').then(({ hitTestAll }) => {
          const hits = hitTestAll(s.project.objects, e.p, e.tol * 2, s.stage, [...s.hiddenTypes, ...s.hidden2dTypes]);
          store.set({ selection: hits[0] ? [hits[0]] : [], sub: null });
        });
        return;
      }
      if (right) {
        const e = this.ptr(ev);
        const s = store.get();
        import('../app/hittest').then(({ hitTestAll }) => {
          const hits = hitTestAll(s.project.objects, e.p, e.tol, s.stage, [...s.hiddenTypes, ...s.hidden2dTypes]);
          const id = hits[0] ?? null;
          this.onContextMenu?.(ev.clientX, ev.clientY, id, e.p, hits);
        });
      }
      return;
    }
    tools.up(this.ptr(ev));
  };

  private onDbl = (ev: MouseEvent) => {
    if (store.get().viewOnly) return;
    tools.dblclick(this.ptr(ev));
  };

  private onContext = (ev: MouseEvent) => {
    ev.preventDefault();
  };

  private onWheel = (ev: WheelEvent) => {
    ev.preventDefault();
    const r = this.canvas.getBoundingClientRect();
    if (this.wheel.classify({ deltaX: ev.deltaX, deltaY: ev.deltaY, deltaMode: ev.deltaMode, ctrl: ev.ctrlKey, t: ev.timeStamp }) === 'pan') {
      // trackpad two-finger pan
      this.view.cx += ev.deltaX / this.view.zoom;
      this.view.cy -= ev.deltaY / this.view.zoom;
      this.request();
      return;
    }
    if (!ev.deltaY) return;
    const inv = store.get().config.invertZoom ? -1 : 1;
    const step = ev.deltaMode === 1 ? ev.deltaY * 33 : ev.deltaMode === 2 ? ev.deltaY * 400 : ev.deltaY;
    const f = Math.exp((-step * inv * (ev.ctrlKey ? 0.01 : 0.0015)) as number);
    this.zoomBy(f, ev.clientX - r.left, ev.clientY - r.top);
  };

  private setGrabbing(on: boolean) {
    if (on) this.canvas.style.cursor = 'grabbing';
    else this.canvas.style.cursor = this.spaceDown ? 'grab' : '';
  }

  private onKeyDown = (ev: KeyboardEvent) => {
    if (ev.code === 'Space' && !isTyping()) {
      this.spaceDown = true;
      this.canvas.style.cursor = 'grab';
    }
  };
  private onKeyUp = (ev: KeyboardEvent) => {
    if (ev.code === 'Space') {
      this.spaceDown = false;
      this.canvas.style.cursor = '';
    }
  };

  private updateCursor(e: PtrEvent) {
    const s = store.get();
    let c = 'default';
    if (s.tool === 'pan') c = 'grab';
    else if (s.tool !== 'select') c = 'crosshair';
    else if (s.hover && s.selection.includes(s.hover)) c = 'move';
    else if (s.hover) c = 'pointer';
    else if (s.config.dragPans !== false && !s.materialBrush) c = 'grab';
    const h = tools.handles().find((hh) => dist(hh.p, e.p) < e.tol * 1.3);
    if (h) c = h.kind === 'rotate' ? 'grab' : 'crosshair';
    this.canvas.style.cursor = c;
  }

  draw() {
    if (Math.abs(this.view.zoom - this.lastEmittedZoom) > 1e-4) {
      this.lastEmittedZoom = this.view.zoom;
      cursorEvents.dispatchEvent(new CustomEvent('zoom', { detail: this.view.zoom }));
    }
    const ctx = this.canvas.getContext('2d')!;
    const s = store.get();
    const site = store.site();
    ctx.setTransform(this.dpr, 0, 0, this.dpr, 0, 0);
    drawPlan(
      ctx,
      this.view,
      s.project,
      site,
      {
        mode: 'color',
        textures: !s.fastEdit,
        grid: s.showGrid,
        contours: s.showContours,
        slopeMap: s.slopeMap,
        labels: true,
        dims: 'selected',
        markup: true,
        stage: s.stage,
        selection: new Set(s.selection),
        hover: s.hover,
        showSite: true,
        showBackground: true,
        hiddenTypes: new Set([...s.hiddenTypes, ...s.hidden2dTypes]),
        editor: true,
        textScale: 1,
        gridSize: tools.gridSize(),
        sub: s.sub,
        showSetbacks: s.showSetbacks,
        showDrainage: s.showDrainage,
        showSunMap: s.showSunMap,
        sunMapSeason: s.sunMapSeason,
      },
      () => this.request(),
    );
    this.drawOverlay(ctx);
  }

  private drawOverlay(ctx: CanvasRenderingContext2D) {
    const v = this.view;
    const ov = tools.overlay;
    const s = store.get();
    // handles
    for (const h of tools.handles()) {
      const [x, y] = W2S(v, h.p.x, h.p.y);
      ctx.beginPath();
      if (h.kind === 'rotate') {
        ctx.arc(x, y, 6, 0, Math.PI * 2);
        ctx.fillStyle = '#fff';
        ctx.fill();
        ctx.strokeStyle = '#1c7ed6';
        ctx.lineWidth = 2;
        ctx.stroke();
        ctx.beginPath();
        ctx.arc(x, y, 3, -Math.PI * 0.9, Math.PI * 0.4);
        ctx.stroke();
        continue;
      }
      const sz = h.kind === 'mid' ? 4 : 5;
      const isSub = (h.kind === 'vertex' && s.sub?.vertex === h.index) || (h.kind === 'mid' && s.sub?.edge === h.index);
      ctx.rect(x - sz, y - sz, sz * 2, sz * 2);
      ctx.fillStyle = isSub ? '#f76707' : h.kind === 'mid' ? '#e7f5ff' : '#1c7ed6';
      ctx.fill();
      ctx.strokeStyle = h.kind === 'mid' ? '#1c7ed6' : '#fff';
      ctx.lineWidth = 1.5;
      ctx.stroke();
    }
    // draft path
    const dr = ov.draft;
    if (dr && dr.length) {
      ctx.save();
      if (s.tool === 'freehand') {
        const tol = Math.max(0.08, (10 / v.zoom) * 0.75);
        const seamTol = Math.max(0.65, tol * 4.5);
        const isRibbon = isRibbonKind(s.create?.type, s.create?.kind);
        const closedLoop = isClosedFreehandLoop(dr, seamTol);
        const ribbonPreview = isRibbon && !closedLoop;

        ctx.beginPath();
        const [x0, y0] = W2S(v, dr[0].x, dr[0].y);
        ctx.moveTo(x0, y0);
        for (let i = 1; i < dr.length; i++) {
          const [x, y] = W2S(v, dr[i].x, dr[i].y);
          ctx.lineTo(x, y);
        }

        if (ribbonPreview) {
          const width = typeof s.toolOpts.penWidth === 'number' && s.toolOpts.penWidth > 0.1
            ? s.toolOpts.penWidth
            : defaultRibbonWidth(s.create?.kind);
          ctx.lineCap = 'butt';
          ctx.lineJoin = 'round';
          ctx.strokeStyle = 'rgba(28, 126, 214, 0.22)';
          ctx.lineWidth = Math.max(4, width * v.zoom);
          ctx.stroke();

          ctx.strokeStyle = '#1c7ed6';
          ctx.lineWidth = 2;
          ctx.lineCap = 'round';
          ctx.setLineDash([6, 4]);
          ctx.stroke();
          ctx.setLineDash([]);
        } else {
          if (s.create?.closed && dr.length >= 3) {
            ctx.save();
            ctx.closePath();
            ctx.fillStyle = 'rgba(28, 126, 214, 0.12)';
            ctx.fill();
            ctx.restore();
          }
          ctx.lineCap = 'round';
          ctx.lineJoin = 'round';
          ctx.strokeStyle = '#1c7ed6';
          ctx.lineWidth = 2.5;
          ctx.stroke();

          // Show faint straight closing chord when sketching a closed shape openly from A to B
          if (s.create?.closed && dr.length >= 3 && !closedLoop) {
            const last = dr[dr.length - 1];
            const [lx, ly] = W2S(v, last.x, last.y);
            ctx.beginPath();
            ctx.moveTo(lx, ly);
            ctx.lineTo(x0, y0);
            ctx.strokeStyle = 'rgba(28, 126, 214, 0.45)';
            ctx.lineWidth = 1.5;
            ctx.setLineDash([5, 5]);
            ctx.stroke();
            ctx.setLineDash([]);
          }
        }

        // Start point marker (highlights green when close enough to close a loop seamlessly)
        ctx.beginPath();
        ctx.arc(x0, y0, closedLoop && s.create?.closed ? 7 : 4, 0, Math.PI * 2);
        ctx.fillStyle = closedLoop && s.create?.closed ? '#2b8a3e' : '#fff';
        ctx.fill();
        ctx.strokeStyle = closedLoop && s.create?.closed ? '#fff' : '#1c7ed6';
        ctx.lineWidth = 2;
        ctx.stroke();

        // Single clean readout pill near the brush tip
        const total = strokeLength(dr, false);
        if (total >= 0.15) {
          const tip = dr[dr.length - 1];
          const [tx, ty] = W2S(v, tip.x, tip.y);
          const width = typeof s.toolOpts.penWidth === 'number' && s.toolOpts.penWidth > 0.1
            ? s.toolOpts.penWidth
            : defaultRibbonWidth(s.create?.kind);
          const label = ribbonPreview
            ? `${fmtLen(total)} × ${fmtLen(width)}`
            : closedLoop && s.create?.closed
              ? `${fmtLen(total)} · closes loop`
              : fmtLen(total);
          pill(ctx, label, tx + 16, ty - 18, closedLoop && s.create?.closed ? '#2b8a3e' : '#1c7ed6');
        }
        ctx.restore();
      } else {
        ctx.beginPath();
        const [x0, y0] = W2S(v, dr[0].x, dr[0].y);
        ctx.moveTo(x0, y0);
        for (let i = 0; i < dr.length - (ov.draftClosed ? 0 : 1); i++) {
          const a = dr[i],
            b = dr[(i + 1) % dr.length];
          const arc = arcInfo(a, b, a.b);
          if (arc) {
            const [cx, cy] = W2S(v, arc.center.x, arc.center.y);
            ctx.arc(cx, cy, arc.r * v.zoom, -arc.a0, -(arc.a0 + arc.sweep), arc.sweep > 0);
          } else {
            const [x, y] = W2S(v, b.x, b.y);
            ctx.lineTo(x, y);
          }
        }
        if (ov.draftClosed) ctx.closePath();
        ctx.fillStyle = 'rgba(28,126,214,0.12)';
        if (ov.draftClosed || dr.length > 2) ctx.fill();
        ctx.strokeStyle = '#1c7ed6';
        ctx.lineWidth = 2;
        ctx.setLineDash([]);
        ctx.stroke();
        // segment lengths
        const n = segCount(dr, ov.draftClosed);
        for (let i = 0; i < n; i++) {
          const [a, b] = segAt(dr, i);
          const L = segLength(a, b, a.b);
          if (L < 0.05) continue;
          const m = segMid(a, b, a.b);
          const [mx, my] = W2S(v, m.x, m.y);
          pill(ctx, fmtLen(L), mx, my - 12, '#1c7ed6');
        }
        for (const p of dr) {
          const [x, y] = W2S(v, p.x, p.y);
          ctx.beginPath();
          ctx.arc(x, y, 3.5, 0, Math.PI * 2);
          ctx.fillStyle = '#fff';
          ctx.fill();
          ctx.strokeStyle = '#1c7ed6';
          ctx.lineWidth = 1.5;
          ctx.stroke();
        }
        if (ov.draftClosed && dr.length >= 3) {
          const c = dr.reduce((acc, p) => ({ x: acc.x + p.x / dr.length, y: acc.y + p.y / dr.length }), { x: 0, y: 0 });
          const [cx, cy] = W2S(v, c.x, c.y);
          pill(ctx, `${fmtArea(pathArea(dr))} · ${fmtLen(pathLength(dr, true))} perimeter`, cx, cy, '#0b7285');
        }
        ctx.restore();
      }
    }
    // snap indicator
    if (ov.snap && ov.snap.kind && ov.cursor) {
      const [x, y] = W2S(v, ov.snap.p.x, ov.snap.p.y);
      ctx.save();
      ctx.strokeStyle = '#f76707';
      ctx.lineWidth = 2;
      ctx.beginPath();
      if (ov.snap.kind === 'endpoint') ctx.rect(x - 6, y - 6, 12, 12);
      else if (ov.snap.kind === 'midpoint') {
        ctx.moveTo(x, y - 7);
        ctx.lineTo(x + 7, y + 5);
        ctx.lineTo(x - 7, y + 5);
        ctx.closePath();
      } else if (ov.snap.kind === 'center') ctx.arc(x, y, 7, 0, Math.PI * 2);
      else if (ov.snap.kind === 'edge') {
        ctx.moveTo(x - 6, y - 6);
        ctx.lineTo(x + 6, y + 6);
        ctx.moveTo(x + 6, y - 6);
        ctx.lineTo(x - 6, y + 6);
      } else if (ov.snap.kind === 'angle' && ov.snap.ref) {
        const [rx, ry] = W2S(v, ov.snap.ref.x, ov.snap.ref.y);
        ctx.setLineDash([4, 4]);
        ctx.moveTo(rx, ry);
        const dx = x - rx,
          dy = y - ry;
        ctx.lineTo(rx + dx * 50, ry + dy * 50);
      } else {
        ctx.moveTo(x - 5, y);
        ctx.lineTo(x + 5, y);
        ctx.moveTo(x, y - 5);
        ctx.lineTo(x, y + 5);
      }
      ctx.stroke();
      ctx.restore();
    }
    // marquee
    if (ov.marquee) {
      const [ax, ay] = W2S(v, ov.marquee.a.x, ov.marquee.a.y),
        [bx, by] = W2S(v, ov.marquee.b.x, ov.marquee.b.y);
      ctx.fillStyle = 'rgba(28,126,214,0.1)';
      ctx.strokeStyle = '#1c7ed6';
      ctx.setLineDash([5, 3]);
      ctx.lineWidth = 1;
      ctx.fillRect(Math.min(ax, bx), Math.min(ay, by), Math.abs(bx - ax), Math.abs(by - ay));
      ctx.strokeRect(Math.min(ax, bx), Math.min(ay, by), Math.abs(bx - ax), Math.abs(by - ay));
      ctx.setLineDash([]);
    }
    // measure
    if (ov.measure) {
      const [ax, ay] = W2S(v, ov.measure.a.x, ov.measure.a.y),
        [bx, by] = W2S(v, ov.measure.b.x, ov.measure.b.y);
      ctx.beginPath();
      ctx.moveTo(ax, ay);
      ctx.lineTo(bx, by);
      ctx.strokeStyle = '#e8590c';
      ctx.lineWidth = 2;
      ctx.stroke();
      const L = dist(ov.measure.a, ov.measure.b);
      const dz = store.site().terrain.heightAt(ov.measure.b.x, ov.measure.b.y) - store.site().terrain.heightAt(ov.measure.a.x, ov.measure.a.y);
      pill(ctx, `${fmtLen(L)}   Δh ${fmtLen(dz)}`, (ax + bx) / 2, (ay + by) / 2 - 14, '#e8590c');
    }
    // triangulation refs
    for (const [p, l] of [
      [ov.triA, 'A'],
      [ov.triB, 'B'],
    ] as const) {
      if (!p) continue;
      const [x, y] = W2S(v, p.x, p.y);
      ctx.beginPath();
      ctx.arc(x, y, 9, 0, Math.PI * 2);
      ctx.fillStyle = l === 'A' ? '#c92a2a' : '#1864ab';
      ctx.fill();
      ctx.fillStyle = '#fff';
      ctx.font = '700 11px Inter, sans-serif';
      ctx.textAlign = 'center';
      ctx.textBaseline = 'middle';
      ctx.fillText(l, x, y);
    }
    // brush
    if (ov.brush) {
      const [x, y] = W2S(v, ov.brush.p.x, ov.brush.p.y);
      ctx.beginPath();
      ctx.arc(x, y, ov.brush.r * v.zoom, 0, Math.PI * 2);
      ctx.strokeStyle = '#fff';
      ctx.lineWidth = 2;
      ctx.stroke();
      ctx.strokeStyle = '#212529';
      ctx.lineWidth = 1;
      ctx.stroke();
    }
    // placement ghost
    if (ov.ghost) {
      const [x, y] = W2S(v, ov.ghost.p.x, ov.ghost.p.y);
      ctx.save();
      ctx.globalAlpha = 0.7;
      if (ov.ghost.kind === 'plant') {
        const def = getPlantDef(ov.ghost.id);
        if (def) drawPlantSymbol(ctx, def, x, y, Math.max(4, ((def.spread * (s.toolOpts.plantScale ?? 1)) / 2) * v.zoom), { mode: 'color', seed: 1 });
      } else {
        const def = getItemDef(ov.ghost.id);
        const w = (def?.size[0] ?? 0.6) * v.zoom,
          d = (def?.size[1] ?? 0.6) * v.zoom;
        ctx.translate(x, y);
        ctx.rotate(-ov.ghost.rot);
        const icon = thumbs.get('item', ov.ghost.id, 'top', 128);
        if (icon) ctx.drawImage(icon, -Math.max(w, d) / 2, -Math.max(w, d) / 2, Math.max(w, d), Math.max(w, d));
        else {
          ctx.strokeStyle = '#1c7ed6';
          ctx.strokeRect(-w / 2, -d / 2, w, d);
        }
      }
      ctx.restore();
    }
    // typed measurement / hint
    if (ov.typed && ov.cursor) {
      const [x, y] = W2S(v, ov.cursor.x, ov.cursor.y);
      pill(ctx, `Length: ${ov.typed}▏ (Enter)`, x + 18, y + 22, '#212529');
    } else if (s.tool === 'select' && ov.hoverHits.length > 1 && ov.cursor && !ov.marquee) {
      const [x, y] = W2S(v, ov.cursor.x, ov.cursor.y);
      pill(ctx, `${ov.hoverHits.length} overlapping · click or C to cycle`, Math.min(v.w - 110, Math.max(110, x + 24)), Math.max(24, y - 22), 'rgba(26, 30, 36, 0.88)');
    }
  }
}

function pill(ctx: CanvasRenderingContext2D, text: string, x: number, y: number, color: string) {
  ctx.save();
  ctx.font = '600 11px Inter, system-ui, sans-serif';
  const w = ctx.measureText(text).width + 12;
  ctx.fillStyle = color;
  ctx.beginPath();
  ctx.roundRect(x - w / 2, y - 9, w, 18, 9);
  ctx.fill();
  ctx.fillStyle = '#fff';
  ctx.textAlign = 'center';
  ctx.textBaseline = 'middle';
  ctx.fillText(text, x, y);
  ctx.restore();
}

export function isTyping(): boolean {
  const a = document.activeElement as HTMLElement | null;
  if (!a) return false;
  const tag = a.tagName;
  return tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' || a.isContentEditable;
}
