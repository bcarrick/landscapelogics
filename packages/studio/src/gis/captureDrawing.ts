// Landscape-first capture extras, the drawing: the numbered plant aerial, a marker on each tree photo,
// wall rulers on the front close-ups, and the zone boards. Each labels plants and walls with the IDs
// context.md uses (T1…, S1…, E0…), so what an assistant sees in a photo maps back to the model. Canvas 2D,
// so it runs wherever the capture engine does (browser, Tauri, the Mac's and phones' web views).
// The geometry is in captureExtras.ts. Ported from Landscape Logics for Mac (PlantShots.swift, ZoneBoards.swift).

import type { LidarSummary, LidarTree } from './lidar';
import { compass, captureWalls, type CapturedImage, type PropertyReport } from './captureReport';
import { type StreetCamera, type WallRuler, type YardZone } from './captureExtras';

type Drawable = CanvasImageSource & { width: number; height: number };

const TREE_GREEN = 'rgba(77, 255, 89, 0.95)';
const TREE_TAG = 'rgba(13, 102, 26, 0.9)';
const SHRUB_BLUE = 'rgba(51, 217, 255, 0.95)';
const SHRUB_TAG = 'rgba(13, 89, 128, 0.9)';
const RULER_YELLOW = 'rgb(255, 230, 25)';

function canvasOf(src: Drawable, w = src.width, h = src.height): { canvas: HTMLCanvasElement; ctx: CanvasRenderingContext2D } {
  const canvas = document.createElement('canvas');
  canvas.width = w;
  canvas.height = h;
  const ctx = canvas.getContext('2d')!;
  ctx.drawImage(src, 0, 0, w, h);
  return { canvas, ctx };
}

/** A short white label on a colored box, its top left at (x, y). */
export function tag(ctx: CanvasRenderingContext2D, text: string, x: number, y: number, size: number, color = 'rgba(0, 0, 0, 0.7)') {
  ctx.font = `bold ${Math.round(size)}px system-ui, sans-serif`;
  const width = ctx.measureText(text).width + size * 0.5;
  ctx.fillStyle = color;
  ctx.fillRect(x, y, width, size * 1.35);
  ctx.fillStyle = '#ffffff';
  ctx.textAlign = 'left';
  ctx.textBaseline = 'top';
  ctx.fillText(text, x + size * 0.25, y + size * 0.15);
}

/**
 * The annotated aerial (house outline, lot lines, scale bar) with every lidar tree circled at its crown
 * and labeled T1…, and every shrub patch labeled S1…. Undefined when lidar found no plants.
 */
export function drawPlantAerial(annotated: Drawable, mpp: number, lidar: LidarSummary): HTMLCanvasElement | undefined {
  const shrubs = lidar.shrubs ?? [];
  if (!lidar.trees.length && !shrubs.length) return undefined;
  const { canvas, ctx } = canvasOf(annotated);
  const w = canvas.width;
  const h = canvas.height;
  const cx = w / 2;
  const cy = h / 2;
  const s = w / 1000;
  const inside = (x: number, y: number) => x > 0 && y > 0 && x < w && y < h;
  for (const sh of shrubs) {
    if (!sh.id) continue;
    const x = cx + sh.x / mpp;
    const y = cy - sh.y / mpp;
    if (!inside(x, y)) continue;
    const r = Math.max(4 * s, Math.sqrt(sh.areaM2 / Math.PI) / mpp);
    ctx.strokeStyle = SHRUB_BLUE;
    ctx.lineWidth = Math.max(1.5, 2 * s);
    ctx.beginPath();
    ctx.arc(x, y, r, 0, Math.PI * 2);
    ctx.stroke();
    tag(ctx, sh.id, x + r * 0.7, y - r * 0.7 - 13 * s * 1.35, 13 * s, SHRUB_TAG);
  }
  for (const t of lidar.trees) {
    if (!t.id) continue;
    const x = cx + t.x / mpp;
    const y = cy - t.y / mpp;
    if (!inside(x, y)) continue;
    const r = Math.max(5 * s, t.crownRadiusM / mpp);
    ctx.strokeStyle = TREE_GREEN;
    ctx.lineWidth = Math.max(2, 2.5 * s);
    ctx.beginPath();
    ctx.arc(x, y, r, 0, Math.PI * 2);
    ctx.stroke();
    ctx.fillStyle = TREE_GREEN;
    ctx.beginPath();
    ctx.arc(x, y, 3 * s, 0, Math.PI * 2);
    ctx.fill();
    tag(ctx, t.id, x + 5 * s, y - 5 * s - 16 * s * 1.35, 16 * s, TREE_TAG);
  }
  return canvas;
}

/** Marks a tree's photo with a dashed bracket from its base to its top beside the trunk, and its ID, so a neighboring tree isn't mistaken for it. */
export function drawTreeMarker(photo: Drawable, cam: StreetCamera, t: LidarTree, marker: { x: number; top: number; bottom: number }): HTMLCanvasElement {
  const { canvas, ctx } = canvasOf(photo);
  const k = canvas.width / cam.sizePx;
  const h = canvas.height;
  const x = marker.x * k;
  ctx.strokeStyle = 'rgba(255, 230, 25, 0.9)';
  ctx.lineWidth = 1.5;
  ctx.setLineDash([5, 4]);
  ctx.beginPath();
  ctx.moveTo(x, Math.min(h - 4, marker.bottom * k));
  ctx.lineTo(x, Math.max(4, marker.top * k));
  ctx.stroke();
  ctx.setLineDash([]);
  tag(ctx, t.id ?? '', Math.min(canvas.width - 44, x + 3), Math.max(4, Math.min(h - 22, marker.top * k - 10)), 14, TREE_TAG);
  return canvas;
}

/** A copy of a front close-up with each wall's ground line, eave line, corners and meter ticks. */
export function drawWallRulers(photo: Drawable, cam: StreetCamera, rulers: WallRuler[]): HTMLCanvasElement {
  const { canvas, ctx } = canvasOf(photo);
  const k = canvas.width / cam.sizePx;
  // Twice, dark then bright, so the line reads on siding, brick and sky alike.
  const stroke = (draw: () => void, width = 1.6) => {
    for (const [color, wd] of [['rgba(0, 0, 0, 0.75)', width + 2], [RULER_YELLOW, width]] as const) {
      ctx.beginPath();
      draw();
      ctx.strokeStyle = color;
      ctx.lineWidth = wd;
      ctx.stroke();
    }
  };
  const polyline = (pts: Array<{ x: number; y: number } | undefined>) => () => {
    let pen = false;
    for (const p of pts) {
      if (!p) {
        pen = false;
        continue;
      }
      if (pen) ctx.lineTo(p.x * k, p.y * k);
      else ctx.moveTo(p.x * k, p.y * k);
      pen = true;
    }
  };
  const segment = (a: { x: number; y: number }, b: { x: number; y: number }) => () => {
    ctx.moveTo(a.x * k, a.y * k);
    ctx.lineTo(b.x * k, b.y * k);
  };
  for (const r of rulers) {
    stroke(polyline(r.ground));
    stroke(polyline(r.top));
    for (const [a, b] of r.corners) stroke(segment(a, b), 1.2);
    for (const t of r.ticks) {
      stroke(segment(t.at, t.to), 1.2);
      if (t.label) tag(ctx, t.label, t.at.x * k - 6, t.at.y * k + 4, 11);
    }
    if (r.startLabel) tag(ctx, `E${r.wall.index} start`, r.startLabel.x * k - 4, r.startLabel.y * k - 20, 12, 'rgba(140, 77, 0, 0.9)');
  }
  return canvas;
}

/**
 * One yard zone on one image: the aerial (north up) with a 1 m grid in the design's coordinates, plant
 * IDs, house outline, walls and lot lines on the left, and the zone's best street photo and 3D view on the right.
 */
export function drawZoneBoard(
  zone: YardZone,
  report: PropertyReport,
  aerial: Drawable,
  mpp: number,
  photos: Array<{ im: CapturedImage; img: Drawable }>,
): HTMLCanvasElement {
  const W = 2440;
  const H = 1480;
  const panel = 1400;
  const pad = 10;
  const top = 64;
  const canvas = document.createElement('canvas');
  canvas.width = W;
  canvas.height = H;
  const ctx = canvas.getContext('2d')!;
  ctx.fillStyle = 'rgb(31, 31, 31)';
  ctx.fillRect(0, 0, W, H);
  ctx.fillStyle = '#ffffff';
  ctx.font = 'bold 30px system-ui, sans-serif';
  ctx.textAlign = 'left';
  ctx.textBaseline = 'middle';
  ctx.fillText(`${zone.title.toUpperCase()}  ·  ${report.address}`, pad + 6, top / 2);

  // Left: the aerial, square around the zone, north up.
  const span = Math.max(zone.maxX - zone.minX, zone.maxY - zone.minY);
  const x0 = (zone.minX + zone.maxX) / 2 - span / 2;
  const y0 = (zone.minY + zone.maxY) / 2 - span / 2;
  const k = panel / span; // panel pixels per meter
  const P = { x: pad, y: top, w: panel, h: panel };
  const at = (x: number, y: number) => ({ x: P.x + (x - x0) * k, y: P.y + (y0 + span - y) * k });
  const inP = (p: { x: number; y: number }, m = 0) => p.x >= P.x - m && p.x <= P.x + P.w + m && p.y >= P.y - m && p.y <= P.y + P.h + m;
  ctx.save();
  ctx.beginPath();
  ctx.rect(P.x, P.y, P.w, P.h);
  ctx.clip();
  ctx.imageSmoothingQuality = 'high';
  const iw = aerial.width * mpp;
  const ih = aerial.height * mpp;
  const o = at(-iw / 2, ih / 2);
  ctx.drawImage(aerial, o.x, o.y, iw * k, ih * k);
  // The 1 m grid, heavier every 5 m.
  const grid = (m: number, vertical: boolean) => {
    const five = m % 5 === 0;
    ctx.strokeStyle = `rgba(255, 255, 255, ${five ? 0.55 : 0.22})`;
    ctx.lineWidth = five ? 1.6 : 0.8;
    ctx.beginPath();
    const a = vertical ? at(m, y0) : at(x0, m);
    const b = vertical ? at(m, y0 + span) : at(x0 + span, m);
    ctx.moveTo(a.x, a.y);
    ctx.lineTo(b.x, b.y);
    ctx.stroke();
  };
  for (let m = Math.floor(x0); m <= Math.ceil(x0 + span); m++) grid(m, true);
  for (let m = Math.floor(y0); m <= Math.ceil(y0 + span); m++) grid(m, false);
  const outline = (pts: [number, number][] | undefined, color: string, width: number, dash: number[] = []) => {
    if (!pts || pts.length < 3) return;
    ctx.strokeStyle = color;
    ctx.lineWidth = width;
    ctx.setLineDash(dash);
    ctx.beginPath();
    pts.forEach(([x, y], i) => {
      const p = at(x, y);
      if (i === 0) ctx.moveTo(p.x, p.y);
      else ctx.lineTo(p.x, p.y);
    });
    ctx.closePath();
    ctx.stroke();
    ctx.setLineDash([]);
  };
  for (const n of report.neighbors ?? []) outline(n.outline, 'rgba(255, 255, 255, 0.7)', 1.5);
  outline(report.parcelOutline, 'rgb(255, 217, 25)', 3, [12, 7]);
  outline(report.footprint, 'rgb(255, 38, 25)', 3.5);
  for (const w of captureWalls(report)) {
    const m = at((w.start.x + w.end.x) / 2, (w.start.y + w.end.y) / 2);
    if (inP(m)) tag(ctx, `E${w.index}`, m.x - 12, m.y - 10, 15, 'rgba(140, 26, 13, 0.85)');
  }
  const l = report.lidar;
  for (const sh of l?.shrubs ?? []) {
    const p = at(sh.x, sh.y);
    if (!sh.id || !inP(p)) continue;
    const r = Math.max(5, Math.sqrt(sh.areaM2 / Math.PI) * k);
    ctx.strokeStyle = SHRUB_BLUE;
    ctx.lineWidth = 2;
    ctx.beginPath();
    ctx.arc(p.x, p.y, r, 0, Math.PI * 2);
    ctx.stroke();
    tag(ctx, sh.id, p.x + r * 0.7, p.y - r * 0.7 - 22, 16, SHRUB_TAG);
  }
  for (const t of l?.trees ?? []) {
    const p = at(t.x, t.y);
    const r = Math.max(6, t.crownRadiusM * k);
    if (!t.id || !inP(p, r)) continue;
    ctx.strokeStyle = TREE_GREEN;
    ctx.lineWidth = 2.5;
    ctx.beginPath();
    ctx.arc(p.x, p.y, r, 0, Math.PI * 2);
    ctx.stroke();
    ctx.fillStyle = TREE_GREEN;
    ctx.beginPath();
    ctx.arc(p.x, p.y, 4, 0, Math.PI * 2);
    ctx.fill();
    tag(ctx, t.id, p.x + 6, p.y - 6 - 27, 20, TREE_TAG);
  }
  // Coordinate labels every 5 m along the bottom and left edges, and a north arrow.
  for (let m = Math.ceil(x0 / 5) * 5; m <= Math.floor((x0 + span) / 5) * 5; m += 5) tag(ctx, `x ${m}`, at(m, y0).x + 3, P.y + P.h - 24, 14);
  for (let m = Math.ceil(y0 / 5) * 5; m <= Math.floor((y0 + span) / 5) * 5; m += 5) tag(ctx, `y ${m}`, P.x + 4, at(x0, m).y - 22, 14);
  tag(ctx, 'N ↑', P.x + P.w - 60, P.y + 8, 20);
  ctx.restore();

  // Right: the photos, each fitted into its slot with its file name above it.
  const colX = P.x + P.w + 20;
  const colW = W - colX - pad;
  const slotH = (H - top - pad - 20) / 2;
  const labelH = 30;
  photos.slice(0, 2).forEach(({ im, img }, i) => {
    const slotTop = top + i * (slotH + 20);
    const what = im.kind === 'orbit' ? `3D view from the ${compass((im.headingDeg ?? 0) + 180)}` : 'Street photo';
    ctx.fillStyle = '#ffffff';
    ctx.font = '18px system-ui, sans-serif';
    ctx.textBaseline = 'top';
    ctx.fillText(`${what}: ${im.file}`, colX, slotTop + 4);
    const box = { x: colX, y: slotTop + labelH, w: colW, h: slotH - labelH };
    const f = Math.min(box.w / img.width, box.h / img.height);
    const dw = img.width * f;
    const dh = img.height * f;
    ctx.drawImage(img, box.x + (box.w - dw) / 2, box.y, dw, dh);
  });
  if (!photos.length) {
    ctx.fillStyle = '#bbbbbb';
    ctx.font = '20px system-ui, sans-serif';
    ctx.fillText('No street or 3D view of this zone was captured.', colX, H / 2);
  }
  return canvas;
}

