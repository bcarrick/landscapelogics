// Windows Property Capture Engine:
// Collects publicly available imagery, building footprints & addresses (Esri USA Structures with
// OpenStreetMap fallback), county tax parcels & assessor records (Monroe County, NY + ArcGIS Online),
// site features, 1 m USGS 3DEP bare-earth elevation (with Terrarium fallback), and USGS 3DEP LiDAR
// point clouds from The National Map into "<address>.landscapelogics" with `context.md`, `metadata.json`,
// labeled contact sheets, and a Landscape Logics design "<address>.landscapelogics".

import { queryOverpass } from './overpass';
import {
  boardPhotos,
  houseNumberShots,
  closeupProbePoints,
  closeupShots,
  isRulerSource,
  streetCamera,
  treeMarker,
  treePhotoCandidates,
  treePhotoLimit,
  treeShots,
  wallRulers,
  yardZones,
  type AimedShot,
} from './captureExtras';
import { drawPlantAerial, drawTreeMarker, drawWallRulers, drawZoneBoard } from './captureDrawing';
import { captureWalls, contactSheetDescription, eaveEstimate, errorText, generatorLabel, yardDescription } from './captureReport';
import { dataUrlText, googleFailureNote } from './googleSetup';
import {
  CAPTURE_LOG_JSON,
  CAPTURE_LOG_MD,
  CaptureLogger,
  captureGapLines,
  captureHasPointCloudLidar,
  imageStats,
  imageVerdict,
  renderCaptureLogMarkdown,
  type CaptureFacts,
  type CaptureLog,
  type ImageCheck,
  type SourceRun,
} from './captureLog';
import type { CaptureGenerator } from './captureReport';
import { appBuild } from '../app/buildInfo';
import {
  bearingDeg,
  compass,
  renderContextMarkdown,
  capturePrompt,
  CAPTURE_PROMPT_FILE,
  type CapturedImage,
  type FootprintStats,
  type NearbyBuilding,
  type PropertyReport,
  type SiteFeature,
  type SlopeInfo,
} from './captureReport';
import {
  createUniqueFolderNative,
  nativeFetchBytes,
  nativeFetchDataUrl,
  nativeFetchText,
  writeCaptureFileNative,
} from '@landscapelogics/platform';
import { isKeyOrbit3D, ORBIT3D_FOV, orbit3DDescription, orbit3DFileName, orbit3DFraming, orbit3DPlan, type Orbit3DShot } from './orbit3d';
import { metersPerPixel, toLocal } from './gis';
import { buildCaptureDesign, CAPTURE_FOLDER_SUFFIX } from './captureDesign';
import { projectFileText } from '../app/interop';
import { closestOnSegment, polyArea, centroid, ensureCCWPath } from '../geom/path';
import type { Project, Vec2 } from '../model/types';
import {
  fetchParcelAt,
  fetchUSAStructuresNear,
  ParsedAddress,
  USA_STRUCTURES_CREDIT,
  type BuildingRecord,
  type ParcelRecord,
} from './publicRecords';
import {
  chooseCaptureTarget,
  judgeAddressCheck,
  type AddressCheck,
} from './captureTarget';
import {
  analyzeLidar,
  assignPlantIDs,
  fetch3DEPDetailed,
  USGS_3DEP_TERRAIN_CREDIT,
  type LidarSummary,
} from './lidar';

export {
  ParsedAddress,
  USA_STRUCTURES_LAYER,
  USA_STRUCTURES_CREDIT,
  MONROE_COUNTY_PARCELS_URL,
  KNOWN_PARCEL_LAYERS,
  queryArcGIS,
  fetchUSAStructuresNear,
  fetchParcelAt,
  parcelRecordFromFeature,
  buildingRecordsFromFeatures,
  discoverCountyParcelLayers,
  type ArcGISFeature,
  type BuildingRecord,
  type ParcelRecord,
} from './publicRecords';

export {
  chooseCaptureTarget,
  judgeAddressCheck,
  houseNumberToken,
  probablyMisread,
  type AddressCheck,
  type AddressSighting,
  type AddressCheckVerdict,
  type TargetChoice,
} from './captureTarget';

export {
  fetch3DEP,
  fetch3DEPDetailed,
  floatTIFF,
  analyzeLidar,
  USGS_3DEP_EXPORT_URL,
  USGS_3DEP_TERRAIN_CREDIT,
  type LidarSummary,
  type LidarBuilding,
  type LidarRoofPlane,
  type LidarTree,
  type LidarShrub,
} from './lidar';

export {
  bearingDeg,
  compass,
  yardDescription,
  captureSources,
  captureWalls,
  capturePrompt,
  captureBuildInstructions,
  buildCapturePrompt,
  renderContextMarkdown,
  startImages,
  generatorLabel,
  CAPTURE_PROMPT_FILE,
  CAPTURE_CHAT_PROMPT,
  SURVEY_PROMPT_FILE,
  BUILD_PROMPT_FILE,
  type CapturedImage,
  type CaptureWall,
  type FootprintStats,
  type SiteFeature,
  type NearbyBuilding,
  type SlopeInfo,
  type PropertyReport,
} from './captureReport';

export type CoverageLevel = 'quick' | 'standard' | 'detailed';

export interface CaptureOptions {
  siteInfo: boolean;
  aerial: boolean;
  usgsAerial: boolean;
  osmMap: boolean;
  streetView: boolean;
  /** Aimed Street View close-ups of the front, beds and side yards, with wall rulers (on by default with Street View). */
  closeups?: boolean;
  /** Street View photos of each tree on the lot, for naming species (needs lidar; on by default). */
  treePhotos?: boolean;
  googleSatellite: boolean;
  /** Google Photorealistic 3D Tiles views around the property (Map Tiles API, uses the Google key). */
  google3d?: boolean;
  coverage: CoverageLevel;
  /** USGS 3DEP LiDAR point cloud from The National Map (US only; sets up Python on first use). */
  lidar?: boolean;
  /** Optional building point picked on the map; undefined to resolve from address/records. */
  targetLat?: number;
  targetLon?: number;
}

export interface AddressMatch {
  id: string;
  lat: number;
  lon: number;
  label: string;
  source: string;
}

export interface CaptureEvent {
  done: number;
  total: number;
  message: string;
  previewDataUrl?: string;
  file?: string;
  /** Live status of the background USGS LiDAR analysis when running or completed. */
  background?: string;
}

const EARTH_R = 6378137.0;

export function offsetLatLon(lat: number, lon: number, bearing: number, meters: number): { lat: number; lon: number } {
  const b = (bearing * Math.PI) / 180;
  return {
    lat: lat + ((meters * Math.cos(b)) / EARTH_R) * (180 / Math.PI),
    lon: lon + ((meters * Math.sin(b)) / (EARTH_R * Math.cos((lat * Math.PI) / 180))) * (180 / Math.PI),
  };
}

function lonLatToPixel(lon: number, lat: number, z: number): { x: number; y: number } {
  const n = 256 * Math.pow(2, z);
  const x = ((lon + 180) / 360) * n;
  const s = Math.sin((lat * Math.PI) / 180);
  const y = (0.5 - Math.log((1 + s) / (1 - s)) / (4 * Math.PI)) * n;
  return { x, y };
}

export function ringPoints(c: CoverageLevel): Array<{ bearing: number; meters: number }> {
  const rings: Array<[number, number]> =
    c === 'quick' ? [[25, 4]] : c === 'standard' ? [[20, 8], [40, 4]] : [[15, 8], [30, 8], [50, 8]];
  const pts: Array<{ bearing: number; meters: number }> = [{ bearing: 0, meters: 0 }];
  for (const [meters, count] of rings) {
    for (let i = 0; i < count; i++) pts.push({ bearing: (i * 360) / count, meters });
  }
  return pts;
}

function streetViewPanoLimit(c: CoverageLevel): number {
  return c === 'quick' ? 3 : c === 'standard' ? 6 : 10;
}

export function computeFootprintStats(pts: Vec2[]): FootprintStats | undefined {
  if (pts.length < 3) return undefined;
  let perimeterM = 0;
  for (let i = 0; i < pts.length; i++) {
    const q = pts[(i + 1) % pts.length];
    perimeterM += Math.hypot(q.x - pts[i].x, q.y - pts[i].y);
  }
  let best: { area: number; a: number; b: number; dir: Vec2 } | null = null;
  for (let i = 0; i < pts.length; i++) {
    const q = pts[(i + 1) % pts.length];
    const len = Math.hypot(q.x - pts[i].x, q.y - pts[i].y);
    if (len < 1e-6) continue;
    const u = { x: (q.x - pts[i].x) / len, y: (q.y - pts[i].y) / len };
    const v = { x: -u.y, y: u.x };
    let minU = Infinity,
      maxU = -Infinity,
      minV = Infinity,
      maxV = -Infinity;
    for (const p of pts) {
      const pu = p.x * u.x + p.y * u.y;
      const pv = p.x * v.x + p.y * v.y;
      if (pu < minU) minU = pu;
      if (pu > maxU) maxU = pu;
      if (pv < minV) minV = pv;
      if (pv > maxV) maxV = pv;
    }
    const a = maxU - minU;
    const b = maxV - minV;
    if (!best || a * b < best.area - 1e-9) best = { area: a * b, a, b, dir: u };
  }
  if (!best) return undefined;
  const longDir = best.a >= best.b ? best.dir : { x: -best.dir.y, y: best.dir.x };
  let bearing = bearingDeg({ x: 0, y: 0 }, longDir) % 180;
  if (bearing < 0) bearing += 180;
  return {
    areaM2: Math.abs(polyArea(pts)),
    perimeterM,
    lengthM: Math.max(best.a, best.b),
    widthM: Math.min(best.a, best.b),
    longAxisBearingDeg: bearing,
    vertexCount: pts.length,
  };
}

export function fitSlope(grid: Float32Array, nx: number, ny: number, sizeM: number): SlopeInfo | undefined {
  if (nx < 2 || ny < 2 || grid.length !== nx * ny) return undefined;
  let mn = Infinity,
    mx = -Infinity;
  let sxz = 0,
    syz = 0,
    sxx = 0,
    syy = 0;
  for (let j = 0; j < ny; j++) {
    for (let i = 0; i < nx; i++) {
      const x = -sizeM / 2 + (sizeM * i) / (nx - 1);
      const y = -sizeM / 2 + (sizeM * j) / (ny - 1);
      const z = grid[j * nx + i];
      if (z < mn) mn = z;
      if (z > mx) mx = z;
      sxz += x * z;
      syz += y * z;
      sxx += x * x;
      syy += y * y;
    }
  }
  const a = sxz / (sxx || 1);
  const b = syz / (syy || 1);
  const grade = Math.hypot(a, b) * 100;
  return {
    rangeM: mx - mn,
    gradePercent: grade,
    downhillBearingDeg: grade < 0.5 ? undefined : bearingDeg({ x: 0, y: 0 }, { x: -a, y: -b }),
    sampledSizeM: sizeM,
  };
}

function loadImgFromDataUrl(dataUrl: string): Promise<HTMLImageElement> {
  return new Promise((res, rej) => {
    const img = new Image();
    img.onload = () => res(img);
    img.onerror = () => rej(new Error('Image decode failed'));
    img.src = dataUrl;
  });
}

async function fetchImageSafe(url: string): Promise<HTMLImageElement | null> {
  return (await fetchTile(url)).img;
}

/** A map tile, with why it failed: the HTTP status, "network error" or "not an image". */
async function fetchTile(url: string): Promise<{ img: HTMLImageElement | null; failure?: string }> {
  let res: { status: number; dataUrl: string };
  try {
    res = await nativeFetchDataUrl(url);
  } catch {
    return { img: null, failure: 'network error' };
  }
  if (res.status < 200 || res.status >= 300) return { img: null, failure: `HTTP ${res.status}` };
  try {
    return { img: await loadImgFromDataUrl(res.dataUrl) };
  } catch {
    return { img: null, failure: 'not an image' };
  }
}

async function stitchTiles(
  lat: number,
  lon: number,
  sizeM: number,
  urlTemplate: string,
  maxZoom: number,
  bgColor = '#7a8a6a',
): Promise<{ canvas: HTMLCanvasElement; mpp: number; px: number; loaded: number; total: number; zoom: number; failures: Record<string, number> }> {
  let z = maxZoom;
  while (z > 12 && sizeM / metersPerPixel(lat, z) > 1600) z--;
  const mpp = metersPerPixel(lat, z);
  const half = sizeM / 2 / mpp;
  const c = lonLatToPixel(lon, lat, z);
  const x0 = c.x - half;
  const y0 = c.y - half;
  const px = Math.max(256, Math.ceil(half * 2));
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = px;
  const ctx = canvas.getContext('2d')!;
  ctx.fillStyle = bgColor;
  ctx.fillRect(0, 0, px, px);

  const tx0 = Math.floor(x0 / 256);
  const ty0 = Math.floor(y0 / 256);
  const tx1 = Math.floor((x0 + px) / 256);
  const ty1 = Math.floor((y0 + px) / 256);

  let loaded = 0;
  const failures: Record<string, number> = {};
  const jobs: Promise<void>[] = [];
  for (let ty = ty0; ty <= ty1; ty++) {
    for (let tx = tx0; tx <= tx1; tx++) {
      const url = urlTemplate.replace('{z}', String(z)).replace('{x}', String(tx)).replace('{y}', String(ty));
      jobs.push(
        fetchTile(url).then(({ img, failure }) => {
          if (img) {
            ctx.drawImage(img, tx * 256 - x0, ty * 256 - y0);
            loaded++;
          } else if (failure) {
            failures[failure] = (failures[failure] ?? 0) + 1;
          }
        }),
      );
    }
  }
  await Promise.all(jobs);
  return { canvas, mpp, px, loaded, total: jobs.length, zoom: z, failures };
}

function annotateAerial(
  src: HTMLCanvasElement,
  mpp: number,
  footprint?: [number, number][],
  parcelOutline?: [number, number][],
  neighbors?: NearbyBuilding[],
): HTMLCanvasElement {
  const w = src.width;
  const h = src.height;
  const out = document.createElement('canvas');
  out.width = w;
  out.height = h;
  const ctx = out.getContext('2d')!;
  ctx.drawImage(src, 0, 0);
  const cx = w / 2;
  const cy = h / 2;
  const s = w / 1000;

  // Neighbors thin white, lot lines dashed yellow, main house red on top (matching Landscape Logics for Mac).
  if (neighbors && neighbors.length > 0) {
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.7)';
    ctx.lineWidth = Math.max(1, 1.5 * s);
    for (const n of neighbors) {
      if (n.outline.length <= 2) continue;
      ctx.beginPath();
      n.outline.forEach(([x, y], i) => {
        const px = cx + x / mpp;
        const py = cy - y / mpp;
        if (i === 0) ctx.moveTo(px, py);
        else ctx.lineTo(px, py);
      });
      ctx.closePath();
      ctx.stroke();
    }
  }

  if (parcelOutline && parcelOutline.length > 2) {
    ctx.strokeStyle = 'rgba(255, 217, 25, 1)';
    ctx.lineWidth = Math.max(2, 2.5 * s);
    ctx.setLineDash([10 * s, 6 * s]);
    ctx.beginPath();
    parcelOutline.forEach(([x, y], i) => {
      const px = cx + x / mpp;
      const py = cy - y / mpp;
      if (i === 0) ctx.moveTo(px, py);
      else ctx.lineTo(px, py);
    });
    ctx.closePath();
    ctx.stroke();
    ctx.setLineDash([]);
  }

  if (footprint && footprint.length > 2) {
    ctx.strokeStyle = 'rgba(255, 38, 25, 0.95)';
    ctx.lineWidth = Math.max(2, 3 * s);
    ctx.beginPath();
    footprint.forEach(([x, y], i) => {
      const px = cx + x / mpp;
      const py = cy - y / mpp;
      if (i === 0) ctx.moveTo(px, py);
      else ctx.lineTo(px, py);
    });
    ctx.closePath();
    ctx.stroke();
  }

  // Scale bar (bottom left)
  const meters = w * mpp > 150 ? 20 : 10;
  const len = meters / mpp;
  const x0 = 24 * s;
  const y0 = h - 42 * s;
  ctx.fillStyle = 'rgba(255,255,255,0.88)';
  ctx.fillRect(x0 - 8 * s, y0 - 24 * s, len + 16 * s, 44 * s);
  ctx.fillStyle = '#111111';
  ctx.fillRect(x0, y0, len, 6 * s);
  ctx.font = `bold ${Math.round(18 * s)}px system-ui, sans-serif`;
  ctx.textAlign = 'left';
  ctx.textBaseline = 'bottom';
  ctx.fillText(`${meters} m`, x0, y0 - 4 * s);

  // North arrow (top right)
  const ax = w - 44 * s;
  const ay = 52 * s;
  ctx.fillStyle = 'rgba(255,255,255,0.88)';
  ctx.beginPath();
  ctx.ellipse(ax, ay, 26 * s, 32 * s, 0, 0, Math.PI * 2);
  ctx.fill();
  ctx.fillStyle = '#111111';
  ctx.beginPath();
  ctx.moveTo(ax, ay - 22 * s);
  ctx.lineTo(ax - 10 * s, ay + 6 * s);
  ctx.lineTo(ax + 10 * s, ay + 6 * s);
  ctx.closePath();
  ctx.fill();
  ctx.font = `bold ${Math.round(18 * s)}px system-ui, sans-serif`;
  ctx.textAlign = 'center';
  ctx.textBaseline = 'top';
  ctx.fillText('N', ax, ay + 8 * s);

  return out;
}

function drawPinOnMap(src: HTMLCanvasElement): HTMLCanvasElement {
  const out = document.createElement('canvas');
  out.width = src.width;
  out.height = src.height;
  const ctx = out.getContext('2d')!;
  ctx.drawImage(src, 0, 0);
  const cx = out.width / 2;
  const cy = out.height / 2;
  ctx.beginPath();
  ctx.arc(cx, cy, 10, 0, Math.PI * 2);
  ctx.fillStyle = 'rgba(220, 38, 38, 0.9)';
  ctx.fill();
  ctx.lineWidth = 3;
  ctx.strokeStyle = '#ffffff';
  ctx.stroke();
  return out;
}

async function fetchTerrariumGrid(lat: number, lon: number, sizeM: number, nx = 17, ny = 17): Promise<Float32Array | null> {
  const z = 15;
  const cache = new Map<string, ImageData | null>();
  const getTile = async (tx: number, ty: number) => {
    const key = `${tx}/${ty}`;
    if (cache.has(key)) return cache.get(key)!;
    const img = await fetchImageSafe(`https://s3.amazonaws.com/elevation-tiles-prod/terrarium/${z}/${tx}/${ty}.png`);
    if (!img) {
      cache.set(key, null);
      return null;
    }
    const c = document.createElement('canvas');
    c.width = c.height = 256;
    const ctx = c.getContext('2d')!;
    ctx.drawImage(img, 0, 0);
    const id = ctx.getImageData(0, 0, 256, 256);
    cache.set(key, id);
    return id;
  };
  const samplePixel = async (gx: number, gy: number): Promise<number | null> => {
    const tx = Math.floor(gx / 256);
    const ty = Math.floor(gy / 256);
    const tile = await getTile(tx, ty);
    if (!tile) return null;
    const px = gx - tx * 256;
    const py = gy - ty * 256;
    const k = (py * 256 + px) * 4;
    return tile.data[k] * 256 + tile.data[k + 1] + tile.data[k + 2] / 256 - 32768;
  };
  const data = new Float32Array(nx * ny);
  const mPerDegLat = (Math.PI / 180) * EARTH_R;
  const mPerDegLon = mPerDegLat * Math.cos((lat * Math.PI) / 180);
  let valid = 0;
  for (let j = 0; j < ny; j++) {
    for (let i = 0; i < nx; i++) {
      const x = -sizeM / 2 + (sizeM * i) / (nx - 1);
      const y = -sizeM / 2 + (sizeM * j) / (ny - 1);
      const p = lonLatToPixel(lon + x / mPerDegLon, lat + y / mPerDegLat, z);
      // Bilinear sample across the four nearest Terrarium pixels (avoids ~3.5 m stair-steps).
      const fx = p.x - 0.5;
      const fy = p.y - 0.5;
      const x0 = Math.floor(fx);
      const y0 = Math.floor(fy);
      const ax = fx - x0;
      const ay = fy - y0;
      const [h00, h10, h01, h11] = await Promise.all([
        samplePixel(x0, y0),
        samplePixel(x0 + 1, y0),
        samplePixel(x0, y0 + 1),
        samplePixel(x0 + 1, y0 + 1),
      ]);
      if (h00 !== null && h10 !== null && h01 !== null && h11 !== null) {
        data[j * nx + i] = h00 * (1 - ax) * (1 - ay) + h10 * ax * (1 - ay) + h01 * (1 - ax) * ay + h11 * ax * ay;
        valid++;
      } else {
        const vals = [h00, h10, h01, h11].filter((v): v is number => v !== null);
        if (vals.length) {
          data[j * nx + i] = vals.reduce((s, v) => s + v, 0) / vals.length;
          valid++;
        }
      }
    }
  }
  return valid > (nx * ny) / 2 ? data : null;
}

function canvasToJpegDataUrl(c: HTMLCanvasElement, quality = 0.9): string {
  return c.toDataURL('image/jpeg', quality);
}

/** Quality numbers for one saved image (captureLog.ts): stats on a small copy, sharpness on a full-size center crop. */
async function checkImage(file: string, dataUrl: string): Promise<ImageCheck | undefined> {
  const img = await loadImgFromDataUrl(dataUrl).catch(() => undefined);
  if (!img || !img.width || !img.height) return undefined;
  const scale = Math.min(1, 384 / Math.max(img.width, img.height));
  const w = Math.max(1, Math.round(img.width * scale));
  const h = Math.max(1, Math.round(img.height * scale));
  const small = document.createElement('canvas');
  small.width = w;
  small.height = h;
  const sctx = small.getContext('2d', { willReadFrequently: true })!;
  sctx.drawImage(img, 0, 0, w, h);
  const whole = imageStats(sctx.getImageData(0, 0, w, h).data, w, h);
  const cw = Math.min(256, img.width);
  const ch = Math.min(256, img.height);
  const crop = document.createElement('canvas');
  crop.width = cw;
  crop.height = ch;
  const cctx = crop.getContext('2d', { willReadFrequently: true })!;
  cctx.drawImage(img, (img.width - cw) / 2, (img.height - ch) / 2, cw, ch, 0, 0, cw, ch);
  const stats = { ...whole, sharpness: imageStats(cctx.getImageData(0, 0, cw, ch).data, cw, ch).sharpness };
  return { file, width: img.width, height: img.height, ...stats, verdict: imageVerdict(stats) };
}

/** Records a stitched tile layer on its source: tile counts, zoom and why tiles failed. */
function logTiles(run: SourceRun, t: { loaded: number; total: number; zoom: number; mpp: number; failures: Record<string, number> }): string {
  run.tiles({ loaded: t.loaded, total: t.total, failures: t.failures, zoom: t.zoom, mpp: Math.round(t.mpp * 1000) / 1000 });
  const failed = Object.entries(t.failures).map(([k, v]) => `${v} × ${k}`).join(', ');
  return t.loaded < t.total ? `${t.total - t.loaded} of ${t.total} tiles missing${failed ? ` (${failed})` : ''}` : '';
}

function dataUrlToBase64(dataUrl: string): string {
  const i = dataUrl.indexOf(',');
  return i >= 0 ? dataUrl.slice(i + 1) : dataUrl;
}

async function buildContactSheet(entries: Array<{ name: string; dataUrl: string }>): Promise<string | null> {
  if (entries.length < 2) return null;
  const cols = entries.length > 30 ? 8 : entries.length > 12 ? 6 : 4;
  const tw = 400;
  const th = 300;
  const labelH = 28;
  const rows = Math.ceil(entries.length / cols);
  const c = document.createElement('canvas');
  c.width = cols * tw;
  c.height = rows * (th + labelH);
  const ctx = c.getContext('2d')!;
  ctx.fillStyle = '#1f1f1f';
  ctx.fillRect(0, 0, c.width, c.height);

  for (let i = 0; i < entries.length; i++) {
    const col = i % cols;
    const row = Math.floor(i / cols);
    const x = col * tw;
    const y = row * (th + labelH);
    const img = await loadImgFromDataUrl(entries[i].dataUrl).catch(() => null);
    if (img) {
      const k = Math.min((tw - 8) / img.naturalWidth, (th - 8) / img.naturalHeight);
      const dw = img.naturalWidth * k;
      const dh = img.naturalHeight * k;
      ctx.drawImage(img, x + (tw - dw) / 2, y + (th - dh) / 2, dw, dh);
    }
    ctx.fillStyle = '#ffffff';
    ctx.font = '500 13px Consolas, monospace';
    ctx.textAlign = 'left';
    ctx.textBaseline = 'middle';
    ctx.fillText(entries[i].name, x + 8, y + th + labelH / 2);
  }
  return canvasToJpegDataUrl(c, 0.88);
}

export async function searchAddresses(query: string): Promise<AddressMatch[]> {
  const q = query.trim();
  if (!q) return [];
  const url = `https://nominatim.openstreetmap.org/search?format=json&limit=6&addressdetails=1&q=${encodeURIComponent(q)}`;
  const res = await nativeFetchText(url);
  if (res.status < 200 || res.status >= 300) throw new Error(`Address search failed (HTTP ${res.status})`);
  const rows = JSON.parse(res.text) as Array<{ lat: string; lon: string; display_name: string }>;
  return rows.map((r, i) => ({
    id: `osm:${r.lat},${r.lon}:${i}`,
    lat: Number(r.lat),
    lon: Number(r.lon),
    label: r.display_name,
    source: 'OpenStreetMap',
  }));
}

/** The plain-text copy of the companion AI prompt, next to context.md. */
/** What a platform source (Apple Flyover, Look Around, Apple satellite on the Mac) adds to a capture. */
export interface CaptureSourceResult {
  images: CapturedImage[];
  notes?: string[];
  sources?: string[];
  /** A sharper north-up aerial the source saved, for the numbered plant aerial and the zone boards. */
  plantBase?: { file: string; mpp: number; source: string };
}

/**
 * A capture source only one platform has, which the app hosting the shared engine plugs in. It writes
 * its own files into the capture folder and reports them; the engine does the rest (text, design,
 * plant aerial, boards) the same as for every other source.
 */
export interface CaptureSource {
  id: string;
  /** When it runs: after the top-down imagery, after the Google 3D views, or before Google Street View. */
  stage: 'aerial' | 'views3d' | 'streetLevel';
  /** About how many progress steps it takes, for the progress bar. */
  planned: number;
  run(ctx: {
    report: PropertyReport;
    folder: string;
    coverage: CoverageLevel;
    buildingSize?: number;
    signal: AbortSignal;
    status: (message: string) => void;
    step: (message: string, file?: string) => void;
  }): Promise<CaptureSourceResult>;
}

/** What the app hosting the engine adds: its own sources, and native abilities the browser lacks. */
export interface CaptureHost {
  sources?: CaptureSource[];
  /** House-number-like strings read in a saved street photo (the Mac uses Apple's Vision). */
  readNumbers?: (file: string, expected?: string) => Promise<string[]>;
  /** A file a source wrote into the capture folder, as a data URL (for previews, boards and contact sheets). */
  readImage?: (file: string) => Promise<string | undefined>;
  /** Where the Draco decoder is, when the host bundles its own copy (the Mac's web view). */
  dracoPaths?: { js: string; wasm: string };
}

export async function runPropertyCapture(params: {
  match: AddressMatch;
  address: string;
  options: CaptureOptions;
  googleKey?: string;
  baseFolder: string;
  signal: AbortSignal;
  onEvent: (ev: CaptureEvent) => void;
  /** Called once the output folder exists, so partial results can be saved after a cancel or error. */
  onFolder?: (folder: string) => void;
  /** The hosting app's own sources and abilities (the Mac: Apple Flyover, Look Around, Vision). */
  host?: CaptureHost;
  /** The app and build capturing; defaults to this web build's stamp. Written into context.md and metadata.json. */
  generator?: CaptureGenerator;
}): Promise<{ folder: string; report: PropertyReport; design?: Project; log: CaptureLog }> {
  const { match, address, options, baseFolder, signal, onEvent, host } = params;
  const googleKey = params.googleKey?.trim() || '';
  const folder = await createUniqueFolderNative(baseFolder, address || match.label, CAPTURE_FOLDER_SUFFIX);
  params.onFolder?.(folder);

  const report: PropertyReport = {
    address: address || match.label,
    resolvedAddress: match.label,
    // A building picked on the map is the aim point until (and unless) an outline is found at it.
    lat: options.targetLat ?? match.lat,
    lon: options.targetLon ?? match.lon,
    geocodedLat: match.lat,
    geocodedLon: match.lon,
    createdAt: new Date().toISOString(),
    generator: params.generator ?? appBuild(),
    buildingTags: {},
    nearbyBuildings: 0,
    features: [],
    images: [],
    notes: [],
    sources: [`Address match: ${match.source}`],
  };

  // Every source tried, with its result or whole error, image checks and missed chances: capture-log.json/.md.
  const logger = new CaptureLogger({
    address: report.address,
    createdAt: report.createdAt,
    app: generatorLabel(report.generator),
    options: { ...options },
    googleKey: googleKey ? 'set' : 'none',
    hostSources: (host?.sources ?? []).map((src) => src.id),
  });
  let views3dLowDetail = false;
  const logFacts = (): CaptureFacts => ({ report, options, views3dLowDetail, year: new Date(report.createdAt).getFullYear() });
  const offNote = 'Turned off in the capture options.';
  if (!options.siteInfo) logger.note('site', 'Building outline, parcel and terrain', 'off', offNote);
  if (!options.lidar) {
    const desktopLidar = captureHasPointCloudLidar(generatorLabel(report.generator));
    logger.note(
      'lidar',
      'USGS LiDAR',
      'off',
      desktopLidar ? offNote : 'Point-cloud tree LiDAR is desktop-only (Windows and Mac). This capture estimated trees from aerials and photos.',
    );
  }
  if (!options.aerial) logger.note('aerial.esri', 'Esri aerials', 'off', offNote);
  if (!options.usgsAerial) logger.note('aerial.usgs', 'USGS aerial', 'off', offNote);
  if (!options.googleSatellite) {
    const apple = (host?.sources ?? []).some((src) => /aerial|satellite/i.test(src.id));
    logger.note('aerial.google_satellite', 'Google satellite', 'off', apple ? "Off: this app uses Apple's satellite view instead." : offNote);
  }
  if (!options.osmMap) logger.note('map.osm', 'OpenStreetMap street map', 'off', offNote);
  if (!options.streetView) logger.note('street.streetview', 'Google Street View', 'off', offNote);
  if (!options.google3d) logger.note('views3d.google', 'Google 3D views', 'off', offNote);
  /** A Google request through a source's log: timed, the key hidden, Google's reason kept on failure. */
  const googleDataUrl = (run: SourceRun | undefined, url: string) =>
    run
      ? run.request(url, () => nativeFetchDataUrl(url), (r) => dataUrlText(r.dataUrl), (r) => Math.round(r.dataUrl.length * 0.75))
      : nativeFetchDataUrl(url);
  const googleText = (run: SourceRun | undefined, url: string) =>
    run ? run.request(url, () => nativeFetchText(url), (r) => r.text, (r) => r.text.length) : nativeFetchText(url);
  /** Puts a JSON API status (REQUEST_DENIED, ZERO_RESULTS…) on the request just logged. */
  const markJsonStatus = (run: SourceRun | undefined, status?: string, message?: string) => {
    const last = run?.attempt.requests.at(-1);
    if (!last || !status || status === 'OK') return;
    last.status = status;
    if (message || status !== 'ZERO_RESULTS') last.error = message || status;
  };

  const svRings = ringPoints(options.coverage);
  let done = 0;
  let total =
    (options.siteInfo ? 2 : 0) +
    (options.lidar ? 1 : 0) +
    (options.aerial ? 3 : 0) +
    (options.usgsAerial ? 1 : 0) +
    (options.osmMap ? 1 : 0) +
    (options.googleSatellite && googleKey ? 1 : 0) +
    (options.streetView && googleKey ? svRings.length + streetViewPanoLimit(options.coverage) * 4 : 0) +
    (options.google3d && googleKey ? orbit3DPlan(options.coverage).length : 0) +
    (host?.sources ?? []).reduce((n, src) => n + src.planned, 0) +
    3;

  let lastMessage = '';
  let lidarStatus: string | undefined;
  let lidarRunning = false;

  const emit = (message: string, previewDataUrl?: string, file?: string) => {
    if (message) lastMessage = message;
    onEvent({ done, total: Math.max(total, done), message: lastMessage, previewDataUrl, file, background: lidarStatus });
  };
  const step = (message: string, previewDataUrl?: string, file?: string) => {
    done++;
    emit(message, previewDataUrl, file);
  };
  const checkAbort = () => {
    if (signal.aborted) throw new DOMException('Capture cancelled', 'AbortError');
  };

  const savedImages = new Map<string, string>();
  const saveJpeg = async (relativePath: string, dataUrl: string) => {
    await writeCaptureFileNative(folder, relativePath, { base64: dataUrlToBase64(dataUrl) });
    savedImages.set(relativePath, dataUrl);
  };
  const writeReportFiles = async () => {
    const log = logger.update(logFacts());
    report.captureHealth = log.score;
    report.captureGaps = captureGapLines(log);
    await writeCaptureFileNative(folder, CAPTURE_LOG_JSON, { text: JSON.stringify(log, null, 2) });
    await writeCaptureFileNative(folder, CAPTURE_LOG_MD, { text: renderCaptureLogMarkdown(log) });
    await writeCaptureFileNative(folder, 'metadata.json', { text: JSON.stringify(report, null, 2) });
    await writeCaptureFileNative(folder, 'context.md', { text: renderContextMarkdown(report) });
    // The companion AI prompt as plain text, to paste with context.md.
    await writeCaptureFileNative(folder, CAPTURE_PROMPT_FILE, { text: capturePrompt(report) });
  };

  let buildingSize: number | undefined;
  /** The plain and annotated top-down aerial and its meters per pixel: the base of the plant aerial and zone boards. */
  let plantBase: { plain: HTMLCanvasElement; annotated: HTMLCanvasElement; mpp: number; source: string } | undefined;
  /** Billable Street View images downloaded in this capture. */
  let streetViewImages = 0;
  const closeupsOn = options.closeups !== false;

  type Pano = { id: string; lat: number; lon: number; date?: string };
  /** The nearest outdoor panorama to a point (metadata requests are free). */
  const nearestPano = async (lat: number, lon: number, radius: number, run?: SourceRun): Promise<Pano | undefined> => {
    try {
      const r = await googleText(
        run,
        `https://maps.googleapis.com/maps/api/streetview/metadata?location=${lat},${lon}&radius=${radius}&source=outdoor&key=${encodeURIComponent(googleKey)}`,
      );
      const m = JSON.parse(r.text) as { status?: string; pano_id?: string; location?: { lat: number; lng: number }; date?: string; error_message?: string };
      markJsonStatus(run, m.status, m.error_message);
      if (m.status !== 'OK' || !m.pano_id || !m.location) return undefined;
      return { id: m.pano_id, lat: m.location.lat, lon: m.location.lng, date: m.date };
    } catch {
      return undefined;
    }
  };
  const localToLatLon = (x: number, y: number) => ({
    lat: report.lat + y / 111320,
    lon: report.lon + x / (111320 * Math.cos((report.lat * Math.PI) / 180)),
  });
  /** Takes one aimed Street View image and records where it was taken from and how it was aimed. */
  const streetViewShot = async (p: Pano, aim: AimedShot, run?: SourceRun): Promise<CapturedImage | undefined> => {
    const h = ((aim.heading % 360) + 360) % 360;
    const url =
      `https://maps.googleapis.com/maps/api/streetview?size=640x640&pano=${encodeURIComponent(p.id)}` +
      `&heading=${h.toFixed(1)}&pitch=${aim.pitch.toFixed(1)}&fov=${aim.fov.toFixed(1)}&return_error_code=true&key=${encodeURIComponent(googleKey)}`;
    const res = await googleDataUrl(run, url).catch(() => null);
    if (!res || res.status !== 200) return undefined;
    await saveJpeg(aim.file, res.dataUrl);
    run?.image(aim.file);
    streetViewImages++;
    const pos = toLocal(report.lat, report.lon, p.lat, p.lon);
    const im: CapturedImage = {
      file: aim.file,
      source: 'Google Street View',
      kind: 'street',
      description: aim.description,
      headingDeg: Math.round(h * 10) / 10,
      lookDownDeg: -aim.pitch,
      distanceM: Math.round(Math.hypot(pos.x, pos.y)),
      camera: [Math.round(pos.x * 10) / 10, Math.round(pos.y * 10) / 10, 2.5],
      fovDeg: aim.fov,
      key: aim.key,
      date: p.date,
      panoID: p.id,
      panoLatLon: [p.lat, p.lon],
      focalPx: Math.round((320 / Math.tan(((aim.fov / 2) * Math.PI) / 180)) * 10) / 10,
    };
    report.images.push(im);
    return im;
  };
  /** A saved image as a data URL: one this engine wrote, or one a host source wrote. */
  const imageDataUrl = async (file: string): Promise<string | undefined> => {
    const own = savedImages.get(file);
    if (own) return own;
    const theirs = await host?.readImage?.(file).catch(() => undefined);
    if (theirs) savedImages.set(file, theirs);
    return theirs;
  };
  const savedCanvas = async (file: string) => {
    const url = await imageDataUrl(file);
    return url ? loadImgFromDataUrl(url).catch(() => undefined) : undefined;
  };
  /** Runs the host's sources for one stage and adds what they found. */
  const runHostSources = async (stage: CaptureSource['stage']) => {
    for (const src of host?.sources ?? []) {
      if (src.stage !== stage) continue;
      checkAbort();
      let used = 0;
      const run = logger.begin(`host.${src.id}`, src.id);
      try {
        const res = await src.run({
          report,
          folder,
          coverage: options.coverage,
          buildingSize,
          signal,
          status: (m) => emit(m),
          step: (m, file) => {
            used++;
            step(m, file ? savedImages.get(file) : undefined, file);
          },
        });
        report.images.push(...res.images);
        report.notes.push(...(res.notes ?? []));
        report.sources.push(...(res.sources ?? []));
        for (const im of res.images) run.image(im.file);
        if (res.images.length) run.ok(res.notes?.length ? res.notes.join(' ') : undefined);
        else run.fail(res.notes?.length ? res.notes.join(' ') : 'Saved no images.');
        if (res.plantBase) {
          const img = await savedCanvas(res.plantBase.file);
          if (img) {
            const plain = document.createElement('canvas');
            plain.width = img.width;
            plain.height = img.height;
            plain.getContext('2d')!.drawImage(img, 0, 0);
            const annotated = annotateAerial(plain, res.plantBase.mpp, report.footprint, report.parcelOutline, report.neighbors);
            plantBase = { plain, annotated, mpp: res.plantBase.mpp, source: res.plantBase.source };
          }
        }
      } catch (e) {
        if ((e as Error)?.name === 'AbortError') throw e;
        report.notes.push(`${src.id} failed: ${errorText(e)}`);
        run.fail(`${src.id} failed`, errorText(e, 4000));
      }
      total -= Math.max(0, src.planned - used);
      await writeReportFiles();
    }
  };

  /** Google 3D views: one billed root request per capture, every view framed on the lot. */
  const captureGoogle3D = async (coverage: CoverageLevel) => {
    const plan = orbit3DPlan(coverage);
    const { target, baseDistance } = orbit3DFraming(report);
    emit('Loading Google 3D tiles…');
    let saved = 0;
    const run = logger.begin('views3d.google', 'Google 3D views');
    try {
      const dracoPaths = host?.dracoPaths;
      const { captureGoogle3DViews } = dracoPaths
        ? { captureGoogle3DViews: async (p: Omit<Parameters<typeof import('./google3dTiles').captureGoogle3DViews>[0], 'dracoPaths'>) => (await import('./google3dTiles')).captureGoogle3DViews({ ...p, dracoPaths }) }
        : await import('./google3dStudio');
      const res = await captureGoogle3DViews({
        apiKey: googleKey,
        lat: report.lat,
        lon: report.lon,
        target,
        baseDistance,
        shots: plan,
        fetchBytes: (url) =>
          run.request(
            url,
            () => nativeFetchBytes(url, { timeoutSecs: 60 }),
            (r) => new TextDecoder().decode(r.bytes.subarray(0, 2000)),
            (r) => r.bytes.length,
          ),
        signal,
        onStatus: (m) => emit(m),
        onShot: async (r, shot: Orbit3DShot, i) => {
          if (!r) return step('3D view failed');
          const file = orbit3DFileName(shot, baseDistance);
          await saveJpeg(file, r.dataUrl);
          run.image(file);
          const what = orbit3DDescription(shot);
          report.images.push({
            file,
            source: 'Google Photorealistic 3D Tiles',
            kind: 'orbit',
            description: what,
            headingDeg: shot.headingDeg,
            lookDownDeg: shot.lookDownDeg,
            distanceM: r.distanceM,
            camera: r.camera,
            fovDeg: ORBIT3D_FOV,
            key: isKeyOrbit3D(shot),
          });
          saved++;
          step(`3D view ${i + 1} of ${plan.length} saved (${shot.ring === 'yard-low' ? 'yard, low' : shot.ring})`, r.dataUrl, file);
        },
      });
      if (res.error) {
        report.notes.push(res.error);
        run.fail(res.error, res.error);
        total -= plan.length - saved;
        step('Google 3D views unavailable');
        return;
      }
      report.sources.push(
        `3D views: Google Photorealistic 3D Tiles (Map Tiles API, used with your API key; Google's terms apply)${res.attribution ? `. Data: ${res.attribution}` : ''}`,
      );
      report.notes.push(
        `Google 3D views (3d-orbit/) are Google's photogrammetry mesh, aimed at the ground ${target[0] || target[1] ? `at the lot's center (${target[0]}, ${target[1]})` : 'at the house'} and taken landscape first: wide views, the yard from above and low, then the house. Use them for where beds, lawn, hardscape and plant masses are and how tall they are; trees and shrubs look melted in the mesh, so name species from the street photos. Camera positions are meters from the house center, z above the ground at the aim point.`,
      );
      if (res.lowDetail) report.notes.push('Some Google 3D views were saved before every detailed tile loaded, so they may look soft.');
      views3dLowDetail = !!res.lowDetail;
      if (saved < plan.length) run.partial(`${saved} of ${plan.length} views saved${res.lowDetail ? '; some before every detailed tile loaded' : ''}`);
      else if (res.lowDetail) run.partial(`${saved} views saved, some before every detailed tile loaded`);
      else run.ok(`${saved} views`);
    } catch (e) {
      if (e instanceof DOMException && e.name === 'AbortError') throw e;
      report.notes.push(`Google 3D views failed: ${errorText(e)}`);
      run.fail('Google 3D views failed', errorText(e, 4000));
      total -= plan.length - saved;
      step('Google 3D views failed');
    }
  };

  try {
    emit(`Starting capture of ${report.address}…`);

    // 1. Site info: USA Structures + OpenStreetMap fallback, Monroe County / ArcGIS parcels, USGS 3DEP 1 m elevation + Terrarium fallback
    if (options.siteInfo) {
      checkAbort();
      emit('Looking up the building in USA Structures and OpenStreetMap…');
      const lat0 = match.lat;
      const lon0 = match.lon;

      // Run FEMA/ORNL/USGS USA Structures in parallel with OpenStreetMap Overpass.
      const structuresRun = logger.begin('site.structures', 'USA Structures building records');
      const recordLookup = fetchUSAStructuresNear(lat0, lon0, 120).catch((e) => {
        structuresRun.fail('USA Structures lookup failed', errorText(e, 4000));
        return [] as BuildingRecord[];
      });
      const osmRun = logger.begin('site.osm', 'OpenStreetMap features');

      const around = (r: number) => `(around:${r},${lat0},${lon0})`;
      const q =
        `[out:json][timeout:25];(` +
        `way["building"]${around(70)};way["highway"]${around(90)};node["natural"="tree"]${around(50)};` +
        `way["natural"~"tree_row|water|wood|scrub"]${around(60)};way["barrier"]${around(50)};node["barrier"="gate"]${around(40)};` +
        `way["leisure"~"swimming_pool|garden|playground|pitch|park"]${around(60)};way["amenity"="parking"]${around(60)};` +
        `way["landuse"~"grass|forest|meadow"]${around(40)};);out tags geom;`;

      let elements: any[] = [];
      try {
        elements = await queryOverpass(q);
        report.sources.push('Building outline, tags and nearby features: © OpenStreetMap contributors (ODbL)');
        osmRun.ok(`${elements.length} map features within 90 m`);
      } catch (e) {
        const firstErr = errorText(e);
        checkAbort();
        emit('OpenStreetMap was busy - retrying with buildings only…');
        try {
          elements = await queryOverpass(`[out:json][timeout:25];way["building"]${around(70)};out tags geom;`);
          report.sources.push('Building outline and tags: © OpenStreetMap contributors (ODbL)');
          report.notes.push(
            `OpenStreetMap feature lookup failed (${firstErr}); only building outlines were loaded, so roads, trees and other nearby features are missing.`,
          );
          osmRun.partial('Only building outlines loaded on the retry; roads, trees and other features are missing.', errorText(e, 4000));
        } catch (e2) {
          report.osmLookupError = errorText(e2, 400);
          report.notes.push(`OpenStreetMap lookup failed: ${report.osmLookupError}`);
          osmRun.fail('OpenStreetMap lookup failed twice', `${errorText(e, 2000)} / retry: ${errorText(e2, 2000)}`);
        }
      }
      const records = await recordLookup;
      if (records.length > 0) {
        report.sources.push(USA_STRUCTURES_CREDIT);
        structuresRun.ok(`${records.length} buildings within 120 m`);
      } else if (!structuresRun.done) {
        structuresRun.partial('No building records within 120 m (outside the US, or a new building).');
      }
      checkAbort();

      const local = (geom: Array<{ lat: number; lon: number }>): Vec2[] => {
        const pts = geom.map((g) => toLocal(lat0, lon0, g.lat, g.lon));
        if (pts.length > 2 && Math.hypot(pts[0].x - pts[pts.length - 1].x, pts[0].y - pts[pts.length - 1].y) < 0.01) {
          pts.pop();
        }
        return pts;
      };
      const localLatLonRing = (ring: [number, number][]): Vec2[] => {
        const pts = ring.map(([la, lo]) => toLocal(lat0, lon0, la, lo));
        if (pts.length > 2 && Math.hypot(pts[0].x - pts[pts.length - 1].x, pts[0].y - pts[pts.length - 1].y) < 0.01) {
          pts.pop();
        }
        return pts;
      };
      const distToRing = (pt: Vec2, ring: Vec2[], closed: boolean): { d: number; nearest: Vec2 } => {
        let bestD = Infinity;
        let bestP = ring[0] ?? pt;
        const segs = closed ? ring.length : ring.length - 1;
        for (let i = 0; i < segs; i++) {
          const r = closestOnSegment(pt, ring[i], ring[(i + 1) % ring.length]);
          if (r.d < bestD) {
            bestD = r.d;
            bestP = r.point;
          }
        }
        return { d: bestD, nearest: bestP };
      };

      const buildings = elements.filter((el) => el.tags?.building && Array.isArray(el.geometry) && el.geometry.length >= 4);
      const pick =
        options.targetLat !== undefined && options.targetLon !== undefined
          ? toLocal(lat0, lon0, options.targetLat, options.targetLon)
          : undefined;

      const choice = chooseCaptureTarget({
        address: report.address,
        pick,
        osm: buildings.map((b) => ({ outline: local(b.geometry), tags: b.tags ?? {} })),
        records: records.map((r) => ({ record: r, outline: localLatLonRing(r.outline) })),
      });
      report.targetMethod = choice.method;
      if (choice.note) report.notes.push(choice.note);
      const outlineRun = logger.begin('site.outline', 'Building outline');
      if (choice.outline && choice.outline.length >= 3) outlineRun.ok(choice.method);
      else outlineRun.fail(pick ? 'No building outline within 15 m of the point picked on the map.' : 'No building outline at the address.');

      let center: Vec2 = pick ?? { x: 0, y: 0 };
      if (choice.outline && choice.outline.length >= 3) {
        let pts = [...choice.outline];
        if (polyArea(pts) < 0) pts = pts.reverse();
        center = centroid(pts);
        const relPts = pts.map((p) => ({ x: p.x - center.x, y: p.y - center.y }));
        report.footprint = relPts.map((p) => [Math.round(p.x * 100) / 100, Math.round(p.y * 100) / 100]);
        report.buildingTags = choice.tags;
        report.buildingRecord = choice.record;
        report.stats = computeFootprintStats(relPts);
        buildingSize = report.stats?.lengthM;
        report.lat = lat0 + (center.y / EARTH_R) * (180 / Math.PI);
        report.lon = lon0 + (center.x / (EARTH_R * Math.cos((lat0 * Math.PI) / 180))) * (180 / Math.PI);
        const shift = Math.hypot(center.x, center.y);
        if (shift > 3) {
          report.notes.push(`The address point was ${shift.toFixed(0)} m from the building's center; images aim at the building.`);
        }
      } else if (pick) {
        report.notes.push('No building outline was found within 15 m of the point picked on the map; images aim at the picked point.');
      } else if (elements.length > 0 || records.length > 0) {
        report.notes.push('No building outline was found at the address; images aim at the geocoded point.');
      }

      const c0 = center;
      const rel = (pts: Vec2[]): [number, number][] =>
        pts.map((q) => [Math.round((q.x - c0.x) * 100) / 100, Math.round((q.y - c0.y) * 100) / 100]);

      if (records.length > 0) {
        report.neighbors = records
          .filter((r) => r !== choice.record)
          .map((r): NearbyBuilding | null => {
            let pts = localLatLonRing(r.outline);
            if (pts.length < 3) return null;
            if (polyArea(pts) < 0) pts = pts.reverse();
            const c = centroid(pts);
            const d = Math.hypot(c.x - c0.x, c.y - c0.y);
            if (d <= 1 || d >= 110) return null;
            return {
              address: r.address,
              center: [Math.round((c.x - c0.x) * 10) / 10, Math.round((c.y - c0.y) * 10) / 10],
              outline: rel(pts),
              areaM2: r.areaM2,
              heightM: r.heightM,
            };
          })
          .filter((n): n is NearbyBuilding => n !== null)
          .sort((a, b) => Math.hypot(a.center[0], a.center[1]) - Math.hypot(b.center[0], b.center[1]));
      } else {
        const mainOsm = choice.osmIndex !== undefined ? buildings[choice.osmIndex] : undefined;
        report.neighbors = buildings
          .filter((el) => el !== mainOsm)
          .map((el): NearbyBuilding | null => {
            let pts = local(el.geometry);
            if (pts.length < 3) return null;
            if (polyArea(pts) < 0) pts = pts.reverse();
            const c = centroid(pts);
            const d = Math.hypot(c.x - c0.x, c.y - c0.y);
            if (d <= 1 || d >= 110) return null;
            const addr = [el.tags?.['addr:housenumber'], el.tags?.['addr:street']].filter(Boolean).join(' ');
            return {
              address: addr || undefined,
              center: [Math.round((c.x - c0.x) * 10) / 10, Math.round((c.y - c0.y) * 10) / 10],
              outline: rel(pts),
              areaM2: Math.round(Math.abs(polyArea(pts)) * 10) / 10,
            };
          })
          .filter((n): n is NearbyBuilding => n !== null)
          .sort((a, b) => Math.hypot(a.center[0], a.center[1]) - Math.hypot(b.center[0], b.center[1]));
      }
      report.nearbyBuildings = report.neighbors.length;

      report.addressCheck = {
        typedNumber: new ParsedAddress(report.address).number,
        recordAddress: choice.record?.address,
        sightings: [],
        neighborAddresses: report.neighbors
          .slice(0, 8)
          .map((n) => n.address)
          .filter((a): a is string => Boolean(a)),
        verdict: 'unverified',
        summary: '',
      };

      const streetTypes = new Set(['residential', 'living_street', 'unclassified', 'tertiary', 'secondary', 'primary', 'trunk', 'road']);
      const features: SiteFeature[] = [];
      const mainId = choice.osmIndex !== undefined ? buildings[choice.osmIndex]?.id : undefined;
      for (const el of elements) {
        if (mainId !== undefined && el.id === mainId) continue;
        const t = el.tags ?? {};
        if (t.building) continue;
        let pts: Vec2[] = [];
        if (Array.isArray(el.geometry) && el.geometry.length) pts = local(el.geometry);
        else if (typeof el.lat === 'number' && typeof el.lon === 'number') pts = [toLocal(lat0, lon0, el.lat, el.lon)];
        else continue;

        const closed =
          pts.length > 2 &&
          Array.isArray(el.geometry) &&
          el.geometry.length > 2 &&
          Math.hypot(
            el.geometry[0].lat - el.geometry[el.geometry.length - 1].lat,
            el.geometry[0].lon - el.geometry[el.geometry.length - 1].lon,
          ) < 1e-9;
        const near = pts.length > 1 ? distToRing(center, pts, closed).nearest : pts[0];
        const d = Math.hypot(near.x - center.x, near.y - center.y);
        const b = bearingDeg(center, near);

        let kind: string | null = null;
        if (t.highway) {
          if (streetTypes.has(t.highway)) {
            const ft: SiteFeature = { kind: 'street', name: t.name, distanceM: d, bearingDeg: b };
            if (t.name && (!report.street || d < report.street.distanceM)) report.street = ft;
            kind = 'street';
          } else if (t.highway === 'service') kind = t.service === 'driveway' ? 'driveway' : 'service road';
          else if (['footway', 'path', 'pedestrian', 'steps', 'cycleway'].includes(t.highway)) {
            kind = t.footway === 'sidewalk' ? 'sidewalk' : t.highway === 'steps' ? 'steps' : 'footpath';
          }
        } else if (t.natural === 'tree') kind = `tree${t.species ? ` (${t.species})` : t.leaf_type ? ` (${t.leaf_type})` : ''}`;
        else if (t.natural) kind = String(t.natural).replace(/_/g, ' ');
        else if (t.barrier) kind = String(t.barrier).replace(/_/g, ' ') + (t.material ? ` (${t.material})` : '');
        else if (t.leisure) kind = String(t.leisure).replace(/_/g, ' ');
        else if (t.amenity === 'parking') kind = 'parking';
        else if (t.landuse) kind = String(t.landuse);
        if (!kind) continue;
        features.push({ kind, name: t.name, distanceM: Math.round(d * 10) / 10, bearingDeg: Math.round(b) });
      }
      const seenStreets = new Set<string>();
      const perKind = new Map<string, number>();
      report.features = features
        .sort((a, b) => a.distanceM - b.distanceM)
        .filter((ft) => {
          if (ft.kind === 'street') {
            const key = ft.name ?? 'unnamed';
            if (seenStreets.has(key)) return false;
            seenStreets.add(key);
            return true;
          }
          const c = (perKind.get(ft.kind) ?? 0) + 1;
          perKind.set(ft.kind, c);
          return c <= 3;
        });
      step('Building and site features found');

      checkAbort();
      emit('Looking up tax parcel & USGS 3DEP 1 m terrain elevation…');
      const elevSize = 80;
      const county = choice.record?.county ?? records[0]?.county;
      const state = choice.record?.state ?? records[0]?.state;

      const parcelRun = logger.begin('site.parcel', 'County tax parcel (lot lines)');
      const terrainRun = logger.begin('site.terrain', 'Terrain elevation');
      const [parcel, dep] = await Promise.all([
        fetchParcelAt(report.lat, report.lon, county, state),
        fetch3DEPDetailed(report.lat, report.lon, elevSize, 81),
      ]);
      for (const a of dep.attempts) {
        terrainRun.attempt.requests.push({
          url: dep.url,
          status: a.status,
          ms: a.ms,
          error: a.error,
        });
        terrainRun.attempt.requestCount = (terrainRun.attempt.requestCount ?? 0) + 1;
      }
      checkAbort();

      if (parcel) {
        report.parcel = parcel;
        const lotLocal = localLatLonRing(parcel.outline);
        report.parcelOutline = rel(lotLocal);
        if (report.addressCheck) report.addressCheck.parcelAddress = parcel.address;
        report.sources.push(`Lot lines and assessor details: ${parcel.source} (public record)`);
        parcelRun.ok(parcel.source);
      } else {
        parcelRun.fail(`No parcel found${county ? ` in ${county}${state ? `, ${state}` : ''}` : ''}: the county's parcel service may not cover this address, or it didn't answer.`);
      }
      if (report.addressCheck) {
        report.addressCheck = judgeAddressCheck(report.addressCheck, report.address);
      }

      if (dep.grid) {
        report.slope = fitSlope(dep.grid, 81, 81, elevSize);
        report.terrainSource = 'USGS 3DEP lidar-derived bare earth, 1 m';
        report.sources.push(USGS_3DEP_TERRAIN_CREDIT);
        terrainRun.ok('USGS 3DEP, 1 m');
      } else {
        const why = dep.error ?? 'USGS 3DEP 1 m terrain was unavailable';
        const elev = await fetchTerrariumGrid(report.lat, report.lon, elevSize, 17, 17);
        if (elev) {
          report.slope = fitSlope(elev, 17, 17, elevSize);
          report.terrainSource = 'coarse public elevation data, ~5 m';
          report.sources.push('Terrain elevation: Terrarium tiles (Mapzen / AWS open data, from USGS and other public sources)');
          terrainRun.partial(`${why}; used coarse ~5 m Terrarium tiles.`, why);
        } else {
          report.notes.push(`Terrain elevation wasn't available: ${why}`);
          terrainRun.fail(`Neither USGS 3DEP nor Terrarium elevation answered. ${why}`, why);
        }
      }
      step('Tax parcel & terrain elevation done');
      await writeReportFiles();
    }

    // Start USGS 3DEP LiDAR point-cloud analysis concurrently alongside imagery downloads
    let lidarTask: Promise<void> = Promise.resolve();
    if (options.lidar) {
      lidarRunning = true;
      lidarStatus = 'Starting…';
      emit('');
      const finishLidar = (status: string) => {
        lidarRunning = false;
        lidarStatus = status;
        done++;
        emit('');
      };
      const lidarRun = logger.begin('lidar', 'USGS LiDAR');
      const neighborOutlines = (report.neighbors ?? []).map((n) => n.outline);
      lidarTask = analyzeLidar({
        lat: report.lat,
        lon: report.lon,
        radiusM: 60,
        footprint: report.footprint,
        buildings: neighborOutlines,
        lot: report.parcelOutline,
        folder,
        signal,
        onProgress: (msg) => {
          if (!lidarRunning) return;
          lidarStatus = msg;
          emit('');
        },
      })
        .then((summary) => {
          report.lidar = assignPlantIDs(summary);
          report.sources.push(`Lidar: USGS 3DEP ${summary.survey} (public domain), read with laspy`);
          const ridgeTxt = summary.building ? `roof ridge ${summary.building.ridgeM.toFixed(1)} m, ` : '';
          finishLidar(`Done: ${ridgeTxt}${summary.trees.length} trees, survey ${summary.survey}`);
          lidarRun.ok(`${summary.survey}: ${summary.trees.length} trees${summary.building ? `, ridge ${summary.building.ridgeM.toFixed(1)} m` : ', no roof points'}`);
        })
        .catch((err) => {
          if (signal.aborted || (err as Error)?.name === 'AbortError') {
            finishLidar('Stopped');
            lidarRun.skip('Stopped when the capture was cancelled.');
            return;
          }
          const msg = errorText(err);
          lidarRun.fail("Lidar wasn't available", errorText(err, 4000));
          report.notes.push(`Lidar wasn't available: ${msg}`);
          finishLidar(`Unavailable: ${msg}`);
        });
    }

    // 2. Top-down Esri aerial + annotated + close-up
    const span = Math.max(80, (buildingSize ?? 18) * 4);
    if (options.aerial) {
      checkAbort();
      emit('Downloading Esri World Imagery aerial…');
      const esriRun = logger.begin('aerial.esri', 'Esri World Imagery aerial');
      const esri = await stitchTiles(
        report.lat,
        report.lon,
        span,
        'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}',
        19,
      );
      const esriMissing = logTiles(esriRun, esri);
      if (esri.loaded > 0) {
        const plainUrl = canvasToJpegDataUrl(esri.canvas, 0.9);
        await saveJpeg('aerial/esri_top_down.jpg', plainUrl);
        report.images.push({
          file: 'aerial/esri_top_down.jpg',
          source: 'Esri World Imagery',
          kind: 'aerial',
          description: `Top-down aerial photo, north up, ${(esri.px * esri.mpp).toFixed(0)} m square, ${esri.mpp.toFixed(2)} m per pixel`,
          lookDownDeg: 90,
          key: false,
        });
        step('Esri aerial saved', plainUrl, 'aerial/esri_top_down.jpg');

        const annotatedCanvas = annotateAerial(
          esri.canvas,
          esri.mpp,
          report.footprint,
          report.parcelOutline,
          report.neighbors,
        );
        plantBase = { plain: esri.canvas, annotated: annotatedCanvas, mpp: esri.mpp, source: 'Esri World Imagery' };
        const annotatedUrl = canvasToJpegDataUrl(annotatedCanvas, 0.9);
        await saveJpeg('aerial/esri_top_down_annotated.jpg', annotatedUrl);
        const annotatedParts = [
          report.footprint ? 'the building outline (red)' : null,
          report.parcelOutline ? 'the lot lines (dashed yellow)' : null,
          report.neighbors?.length ? 'neighboring buildings (white)' : null,
          'a scale bar and a north arrow',
        ].filter(Boolean);
        report.images.push({
          file: 'aerial/esri_top_down_annotated.jpg',
          source: 'Esri World Imagery',
          kind: 'aerial',
          description: `Same aerial with ${annotatedParts.join(', ')}`,
          lookDownDeg: 90,
          key: true,
        });
        step('Annotated aerial saved', annotatedUrl, 'aerial/esri_top_down_annotated.jpg');
        esriRun.image('aerial/esri_top_down.jpg');
        esriRun.image('aerial/esri_top_down_annotated.jpg');
        if (esriMissing) esriRun.partial(esriMissing);
        else esriRun.ok(`${(esri.px * esri.mpp).toFixed(0)} m square`);

        checkAbort();
        emit('Downloading close-up roof & yard aerial…');
        const closeSpan = Math.max(32, (buildingSize ?? 14) * 2);
        const closeRun = logger.begin('aerial.esri_closeup', 'Esri close-up aerial');
        const close = await stitchTiles(
          report.lat,
          report.lon,
          closeSpan,
          'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}',
          19,
        );
        const closeMissing = logTiles(closeRun, close);
        if (close.loaded > 0) {
          const closeUrl = canvasToJpegDataUrl(close.canvas, 0.92);
          closeRun.image('aerial/esri_closeup.jpg');
          if (closeMissing) closeRun.partial(closeMissing);
          else closeRun.ok(`${(close.px * close.mpp).toFixed(0)} m square`);
          await saveJpeg('aerial/esri_closeup.jpg', closeUrl);
          report.images.push({
            file: 'aerial/esri_closeup.jpg',
            source: 'Esri World Imagery',
            kind: 'aerial',
            description: `Close-up top-down aerial, north up, ${(close.px * close.mpp).toFixed(0)} m square`,
            lookDownDeg: 90,
            key: true,
          });
          step('Close-up aerial saved', closeUrl, 'aerial/esri_closeup.jpg');
        } else {
          closeRun.fail(`No tiles loaded${closeMissing ? `: ${closeMissing}` : ''}`);
          step('Close-up aerial unavailable');
        }
        report.sources.push('Top-down aerial: Esri World Imagery (Esri, Maxar, Earthstar Geographics and the GIS user community)');
      } else {
        report.notes.push("Esri aerial imagery wasn't available.");
        esriRun.fail(`No tiles loaded${esriMissing ? `: ${esriMissing}` : ''}`);
        step('Esri aerial unavailable');
        step('');
        step('');
      }
      await writeReportFiles();
    }

    await runHostSources('aerial');

    // 3. USGS National Map orthoimagery
    if (options.usgsAerial) {
      checkAbort();
      emit('Downloading USGS public-domain aerial…');
      const usgsRun = logger.begin('aerial.usgs', 'USGS aerial');
      const usgs = await stitchTiles(
        report.lat,
        report.lon,
        span,
        'https://basemap.nationalmap.gov/arcgis/rest/services/USGSImageryOnly/MapServer/tile/{z}/{y}/{x}',
        16,
      );
      const usgsMissing = logTiles(usgsRun, usgs);
      if (usgs.loaded > 0) {
        const url = canvasToJpegDataUrl(usgs.canvas, 0.9);
        usgsRun.image('aerial/usgs_top_down.jpg');
        if (usgsMissing) usgsRun.partial(usgsMissing);
        else usgsRun.ok(`${(usgs.px * usgs.mpp).toFixed(0)} m square at zoom ${usgs.zoom}`);
        await saveJpeg('aerial/usgs_top_down.jpg', url);
        report.images.push({
          file: 'aerial/usgs_top_down.jpg',
          source: 'USGS National Map',
          kind: 'aerial',
          description: `USGS public-domain aerial, north up, ${(usgs.px * usgs.mpp).toFixed(0)} m square`,
          lookDownDeg: 90,
          key: false,
        });
        report.sources.push('US Orthoimagery: USGS The National Map (public domain)');
        step('USGS aerial saved', url, 'aerial/usgs_top_down.jpg');
      } else {
        usgsRun.fail(`No tiles loaded${usgsMissing ? `: ${usgsMissing}` : ''}`);
        step('USGS aerial unavailable');
      }
    }

    // 4. Google Static Satellite (same Google key): the whole lot at zoom 19, then the house at zoom 20.
    if (options.googleSatellite && !googleKey) {
      logger.note('aerial.google_satellite', 'Google satellite', 'skipped', 'No Google access (sign in with Google).');
    } else if (options.googleSatellite) {
      checkAbort();
      emit('Downloading Google Static Satellite view…');
      const satRun = logger.begin('aerial.google_satellite', 'Google satellite');
      const satUrl = `https://maps.googleapis.com/maps/api/staticmap?center=${report.lat},${report.lon}&zoom=19&size=640x640&scale=2&maptype=satellite&key=${encodeURIComponent(googleKey)}`;
      const res = await googleDataUrl(satRun, satUrl).catch(() => null);
      if (res && res.status === 200 && res.dataUrl.startsWith('data:image/')) {
        await saveJpeg('aerial/google_satellite_top_down.jpg', res.dataUrl);
        satRun.image('aerial/google_satellite_top_down.jpg');
        satRun.ok('Zoom 19, 1280 px');
        report.images.push({
          file: 'aerial/google_satellite_top_down.jpg',
          source: 'Google Static Maps',
          kind: 'aerial',
          description: 'Google Satellite top-down view, zoom 19, north up',
          lookDownDeg: 90,
          key: true,
        });
        report.sources.push("Satellite view: Google Maps Static API (used with your API key; Google's terms apply)");
        step('Google satellite saved', res.dataUrl, 'aerial/google_satellite_top_down.jpg');

        // A sharper close-up of the house and the beds around it (Google often has zoom 20 where Esri stops at 19).
        checkAbort();
        const closeRun = logger.begin('aerial.google_closeup', 'Google satellite close-up');
        const closeUrl = satUrl.replace('zoom=19', 'zoom=20');
        const close = await googleDataUrl(closeRun, closeUrl).catch(() => null);
        if (close && close.status === 200 && close.dataUrl.startsWith('data:image/')) {
          await saveJpeg('aerial/google_satellite_closeup.jpg', close.dataUrl);
          closeRun.image('aerial/google_satellite_closeup.jpg');
          closeRun.ok('Zoom 20, 1280 px');
          const span = Math.round(1280 * metersPerPixel(report.lat, 21));
          report.images.push({
            file: 'aerial/google_satellite_closeup.jpg',
            source: 'Google Static Maps',
            kind: 'aerial',
            description: `Google Satellite close-up of the house and the yard around it, zoom 20, north up, about ${span} m square`,
            lookDownDeg: 90,
            key: true,
          });
          emit('Google satellite close-up saved', close.dataUrl, 'aerial/google_satellite_closeup.jpg');
        } else {
          closeRun.fail(`Google returned ${close?.status ?? 'no answer'} for zoom 20.`, close ? dataUrlText(close.dataUrl) : undefined);
        }
      } else {
        const note = googleFailureNote('the Google Satellite view', 'Maps Static API', res?.status, res ? dataUrlText(res.dataUrl) : '');
        report.notes.push(note);
        satRun.fail(note, res ? dataUrlText(res.dataUrl) || `HTTP ${res.status}` : 'network error');
        step('Google satellite unavailable');
      }
    }

    // 5. OpenStreetMap street map (300m)
    if (options.osmMap) {
      checkAbort();
      emit('Downloading OpenStreetMap street map (300 m)…');
      const mapRun = logger.begin('map.osm', 'OpenStreetMap street map');
      const osm = await stitchTiles(
        report.lat,
        report.lon,
        300,
        'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
        18,
        '#f2efe9',
      );
      const mapMissing = logTiles(mapRun, osm);
      if (osm.loaded > 0) {
        mapRun.image('maps/osm_map_300m.jpg');
        if (mapMissing) mapRun.partial(mapMissing);
        else mapRun.ok();
        const pinned = drawPinOnMap(osm.canvas);
        const url = canvasToJpegDataUrl(pinned, 0.9);
        await saveJpeg('maps/osm_map_300m.jpg', url);
        report.images.push({
          file: 'maps/osm_map_300m.jpg',
          source: 'OpenStreetMap',
          kind: 'map',
          description: 'Street map, north up, 300 m square, centered on the building',
          key: false,
        });
        step('Street map saved', url, 'maps/osm_map_300m.jpg');
      } else {
        mapRun.fail(`No tiles loaded${mapMissing ? `: ${mapMissing}` : ''}`);
        step('Street map unavailable');
      }
      await writeReportFiles();
    }

    await runHostSources('streetLevel');

    // 6. Google Street View (with user's API key)
    if (options.streetView) {
      if (!googleKey) {
        report.notes.push('Google Street View was skipped: no API key was set.');
        logger.note('street.streetview', 'Google Street View', 'skipped', 'No Google access (sign in with Google).');
      } else {
        const svRun = logger.begin('street.streetview', 'Google Street View');
        let svTried = 0;
        const panos: Array<{ id: string; lat: number; lon: number; date?: string }> = [];
        let denied = false;
        for (let i = 0; i < svRings.length; i++) {
          checkAbort();
          emit(`Finding Street View panoramas (${i + 1} of ${svRings.length})…`);
          const pt = svRings[i];
          const c = offsetLatLon(report.lat, report.lon, pt.bearing, pt.meters);
          const metaUrl = `https://maps.googleapis.com/maps/api/streetview/metadata?location=${c.lat},${c.lon}&radius=50&source=outdoor&key=${encodeURIComponent(googleKey)}`;
          try {
            const r = await googleText(svRun, metaUrl);
            const m = JSON.parse(r.text) as {
              status?: string;
              pano_id?: string;
              location?: { lat: number; lng: number };
              date?: string;
              error_message?: string;
            };
            markJsonStatus(svRun, m.status, m.error_message);
            if (m.status === 'REQUEST_DENIED' || m.status === 'OVER_QUERY_LIMIT') {
              const note = googleFailureNote('the Street View photos', 'Street View Static API', m.status, m.error_message ?? '');
              report.notes.push(note);
              svRun.fail(note, `${m.status}: ${m.error_message ?? ''}`);
              total -= svRings.length - i - 1 + streetViewPanoLimit(options.coverage) * 4;
              step('Street View unavailable');
              denied = true;
              break;
            }
            if (m.status === 'OK' && m.pano_id && m.location && !panos.some((p) => p.id === m.pano_id)) {
              panos.push({ id: m.pano_id, lat: m.location.lat, lon: m.location.lng, date: m.date });
            }
          } catch {
            /* skip failed probe */
          }
          step('');
        }

        if (!denied) {
          const limit = streetViewPanoLimit(options.coverage);
          const chosen = panos
            .sort((a, b) => {
              const da = toLocal(report.lat, report.lon, a.lat, a.lon);
              const db = toLocal(report.lat, report.lon, b.lat, b.lon);
              return Math.hypot(da.x, da.y) - Math.hypot(db.x, db.y);
            })
            .slice(0, limit);
          total -= (limit - chosen.length) * 4;
          if (!chosen.length) {
            report.notes.push('Google Street View has no outdoor panoramas near this address.');
            svRun.fail(`No outdoor panoramas within 50 m of ${svRings.length} points around the house.`);
          } else {
            report.sources.push("Street-level photos: Google Street View (Street View Static API, used with your API key; Google's terms apply)");
            for (let n = 0; n < chosen.length; n++) {
              const p = chosen[n];
              const pos = toLocal(report.lat, report.lon, p.lat, p.lon);
              const toHouse = bearingDeg(pos, { x: 0, y: 0 });
              const dist = Math.hypot(pos.x, pos.y);
              // With close-ups on, the aimed close-ups cover the detail: one wide view per panorama here.
              // Framed on the house with some yard around it: a fixed 75° left a distant house small behind lawn and trunks.
              const span = (report.stats?.lengthM ?? 15) + 12;
              const fit = (2 * Math.atan(span / 2 / Math.max(1, dist)) * 180) / Math.PI;
              const wide = { h: toHouse, fov: Math.round(Math.max(35, Math.min(75, fit))), pitch: 6, what: 'facing the building' };
              const shots: Array<{ h: number; fov: number; pitch: number; what: string }> =
                closeupsOn && report.footprint
                  ? [wide]
                  : [
                      wide,
                      { h: toHouse, fov: 40, pitch: 10, what: 'zoomed on the building' },
                      { h: toHouse - 40, fov: 75, pitch: 5, what: 'left of the building' },
                      { h: toHouse + 40, fov: 75, pitch: 5, what: 'right of the building' },
                    ];
              if (shots.length === 1) total -= 3;
              for (const s of shots) {
                checkAbort();
                const h = ((s.h % 360) + 360) % 360;
                emit(`Street View panorama ${n + 1} of ${chosen.length}, heading ${Math.round(h)}°…`);
                const imgUrl =
                  `https://maps.googleapis.com/maps/api/streetview?size=640x640&pano=${encodeURIComponent(p.id)}` +
                  `&heading=${h.toFixed(1)}&pitch=${s.pitch}&fov=${s.fov}&return_error_code=true&key=${encodeURIComponent(googleKey)}`;
                svTried++;
                const res = await googleDataUrl(svRun, imgUrl).catch(() => null);
                if (!res || res.status !== 200) {
                  step('Street View image unavailable');
                  continue;
                }
                const rel = `street-level/streetview_${String(n + 1).padStart(2, '0')}_h${String(Math.round(h)).padStart(3, '0')}_fov${String(Math.round(s.fov)).padStart(2, '0')}.jpg`;
                await saveJpeg(rel, res.dataUrl);
                svRun.image(rel);
                streetViewImages++;
                report.images.push({
                  file: rel,
                  source: 'Google Street View',
                  kind: 'street',
                  description: `From the street ${Math.round(dist)} m ${compass(bearingDeg({ x: 0, y: 0 }, pos))} of the building, ${s.what}`,
                  headingDeg: Math.round(h),
                  lookDownDeg: -s.pitch,
                  distanceM: Math.round(dist),
                  camera: [Math.round(pos.x * 10) / 10, Math.round(pos.y * 10) / 10, 2.5],
                  fovDeg: s.fov,
                  key: n === 0 && s.fov === 75 && s.h === toHouse,
                  date: p.date,
                  panoID: p.id,
                  panoLatLon: [p.lat, p.lon],
                  focalPx: Math.round((320 / Math.tan(((s.fov / 2) * Math.PI) / 180)) * 10) / 10,
                });
                step('Street View image saved', res.dataUrl, rel);
              }
            }
            const dates = chosen.map((p) => p.date).filter(Boolean).sort();
            const what = `${svRun.attempt.images.length} of ${svTried} photos from ${chosen.length} panoramas (${panos.length} found)${dates.length ? `, dated ${dates[0]}${dates.at(-1) !== dates[0] ? ` to ${dates.at(-1)}` : ''}` : ''}`;
            if (!svRun.attempt.images.length) svRun.fail(what);
            else if (svRun.attempt.images.length < svTried) svRun.partial(what);
            else svRun.ok(what);
          }
        }
        // Aimed close-ups of the front, the beds and the side yards from up to three panoramas.
        if (!denied && !closeupsOn) logger.note('street.closeups', 'Street View close-ups', 'off', offNote);
        else if (!denied && !report.footprint) logger.note('street.closeups', 'Street View close-ups', 'skipped', 'No building outline to aim the close-ups at.');
        if (!denied && closeupsOn && report.footprint) {
          checkAbort();
          emit('Taking Street View close-ups of the house…');
          const cuRun = logger.begin('street.closeups', 'Street View close-ups');
          let cuTried = 0;
          const panos: Pano[] = [];
          for (const pt of closeupProbePoints(report)) {
            const ll = localToLatLon(pt.x, pt.y);
            const pano = await nearestPano(ll.lat, ll.lon, 30, cuRun);
            if (pano && !panos.some((q) => q.id === pano.id)) panos.push(pano);
          }
          for (let i = 0; i < panos.length; i++) {
            checkAbort();
            const pos = toLocal(report.lat, report.lon, panos[i].lat, panos[i].lon);
            for (const aim of closeupShots(report, i, pos)) {
              cuTried++;
              const im = await streetViewShot(panos[i], aim, cuRun);
              if (im) emit(`Close-up saved (${aim.file.split('/').pop()})`, savedImages.get(im.file), im.file);
            }
          }
          const got = cuRun.attempt.images.length;
          const what = `${got} of ${cuTried} close-ups from ${panos.length} panoramas`;
          if (!panos.length) cuRun.fail('No panorama within 30 m of the front, beds or side yards.');
          else if (!got) cuRun.fail(what);
          else if (got < cuTried) cuRun.partial(what);
          else cuRun.ok(what);
          if (panos.length) {
            report.notes.push(
              'Street View close-ups (street-level/closeups/) record their panorama position, heading, pitch, field of view and focal length in metadata.json; the Landscape Logics design has a saved view matching each one (named "Photo: " and the file name without .jpg, like "Photo: pano1_front").',
            );
          }
        }
        // House numbers: narrow shots across the property's front (and its neighbors' when the
        // property shows none), read by the host (the Mac's Vision); browsers can't read text.
        if (!denied && host?.readNumbers) {
          const targets: Array<{ which: string; address?: string; outline: Vec2[] }> = [];
          if (report.footprint) targets.push({ which: 'target', address: report.buildingRecord?.address ?? report.address, outline: report.footprint.map(([x, y]) => ({ x, y })) });
          (report.neighbors ?? []).slice(0, 2).forEach((n, i) => targets.push({ which: `neighbor${i + 1}`, address: n.address, outline: n.outline.map(([x, y]) => ({ x, y })) }));
          if (targets.length) emit('Reading house numbers…');
          for (const [bi, t] of targets.entries()) {
            checkAbort();
            // Neighbors only help when the property itself showed no number.
            if (bi > 0 && report.addressCheck?.sightings.some((sg) => sg.building === 'target')) break;
            const c = t.outline.reduce((acc, p) => ({ x: acc.x + p.x / t.outline.length, y: acc.y + p.y / t.outline.length }), { x: 0, y: 0 });
            const ll = localToLatLon(c.x, c.y);
            const pano = await nearestPano(ll.lat, ll.lon, 60);
            if (!pano || t.outline.length < 3) continue;
            const what = bi === 0 ? 'the property' : t.address ?? 'a neighbor';
            const found: string[] = [];
            for (const aim of houseNumberShots(toLocal(report.lat, report.lon, pano.lat, pano.lon), t.outline, t.which, what)) {
              const im = await streetViewShot(pano, aim);
              if (!im) continue;
              const nums = await host.readNumbers(im.file, bi === 0 ? report.addressCheck?.typedNumber : undefined).catch(() => []);
              if (!nums.length) continue;
              im.numbers = nums;
              for (const n of nums) if (!found.includes(n)) found.push(n);
              report.addressCheck?.sightings.push({ file: im.file, numbers: nums, building: bi === 0 ? 'target' : t.address });
            }
            emit(found.length ? `Read ${found.join(', ')} on ${what}` : `No house number readable on ${what}`);
          }
        }
        await writeReportFiles();
      }
    }

    // 7. Google 3D views (Photorealistic 3D Tiles), landscape first: neighborhood, yard from above, yard low, house
    if (options.google3d) {
      if (!googleKey) {
        report.notes.push('Google 3D views were skipped: no API key was set.');
      } else {
        checkAbort();
        await captureGoogle3D(options.coverage);
        await writeReportFiles();
      }
    }
    await runHostSources('views3d');

    // Wait for background LiDAR analysis before building the Landscape Logics design
    checkAbort();
    if (lidarRunning) {
      emit('Waiting for the lidar analysis to finish…');
    }
    await lidarTask;
    checkAbort();
    if (report.lidar) {
      await writeReportFiles();
    }

    // Landscape first: with the trees known, number them on the aerial, photograph the ones the
    // street can see, rule the walls on the front close-ups, and make a board for each part of the yard.
    if (plantBase && report.lidar) {
      emit('Numbering the trees and shrubs on the aerial…');
      const numbered = drawPlantAerial(plantBase.annotated, plantBase.mpp, report.lidar);
      if (numbered) {
        const url = canvasToJpegDataUrl(numbered, 0.9);
        await saveJpeg('aerial/plants_numbered.jpg', url);
        report.images.push({
          file: 'aerial/plants_numbered.jpg',
          source: `Landscape Logics over ${plantBase.source}`,
          kind: 'aerial',
          description:
            'Top-down aerial with every lidar tree circled at its crown and labeled T1…, shrub patches labeled S1…, the house outline (red) and lot lines (dashed yellow); the labels match the plant table',
          lookDownDeg: 90,
          key: true,
        });
        emit('Numbered the plants on the aerial', url, 'aerial/plants_numbered.jpg');
      }
    }
    if (options.streetView && googleKey && options.treePhotos !== false && !report.lidar) {
      logger.note('street.trees', 'Tree photos', 'skipped', options.lidar ? 'Lidar found no trees to aim at.' : 'Needs USGS LiDAR for the tree positions.');
    }
    if (options.streetView && googleKey && options.treePhotos !== false && report.lidar) {
      checkAbort();
      const treeRun = logger.begin('street.trees', 'Tree photos');
      const limit = treePhotoLimit(options.coverage);
      let taken = 0;
      let lookups = 0;
      emit('Finding street views of the trees…');
      for (const t of treePhotoCandidates(report)) {
        checkAbort();
        if (taken >= limit || lookups >= 30) break;
        lookups++;
        const ll = localToLatLon(t.x, t.y);
        const pano = await nearestPano(ll.lat, ll.lon, 50, treeRun);
        if (!pano) continue;
        const shots = treeShots(report, t, toLocal(report.lat, report.lon, pano.lat, pano.lon), yardDescription(report, t.x, t.y));
        if (!shots) continue;
        taken++;
        emit(`Photographing tree ${t.id}…`);
        const whole = await streetViewShot(pano, { ...shots.whole, key: taken <= 4 }, treeRun);
        if (whole) {
          whole.plantID = t.id;
          // Mark the tree's trunk and top, so a neighboring tree isn't mistaken for it.
          const cam = streetCamera(whole);
          const marker = cam && treeMarker(cam, t);
          const img = marker && (await savedCanvas(whole.file));
          if (cam && marker && img) await saveJpeg(whole.file, canvasToJpegDataUrl(drawTreeMarker(img, cam, t, marker), 0.9));
          emit(`Tree ${t.id} photographed`, savedImages.get(whole.file), whole.file);
        }
        const crown = await streetViewShot(pano, shots.crown, treeRun);
        if (crown) crown.plantID = t.id;
      }
      const treesSeen = report.lidar.trees.length;
      if (taken > 0) treeRun.ok(`${taken} of ${treesSeen} lidar trees photographed (${lookups} looked up, limit ${limit})`);
      else treeRun.fail(`No street panorama sees any of the ${treesSeen} lidar trees (${lookups} looked up).`);
      if (taken > 0) {
        report.notes.push(
          "Tree photos (street-level/trees/) are aimed at the trees the street can see, biggest first; each file starts with the tree's ID from the plant table. Trees behind the house have no street view: name them from the 3D views and the aerial, with lower confidence.",
        );
      }
      await writeReportFiles();
    }
    if (options.streetView && googleKey && closeupsOn) {
      const walls = captureWalls(report);
      const eave = eaveEstimate(report).m;
      let made = 0;
      if (walls.length) emit('Drawing wall rulers on the close-ups…');
      for (const im of walls.length ? report.images.filter(isRulerSource) : []) {
        const cam = streetCamera(im);
        const img = cam && (await savedCanvas(im.file));
        if (!cam || !img) continue;
        const rulers = wallRulers(walls, eave, cam);
        if (!rulers.length) continue;
        const file = im.file.replace(/\.jpg$/, '_ruler.jpg');
        const url = canvasToJpegDataUrl(drawWallRulers(img, cam, rulers), 0.9);
        await saveJpeg(file, url);
        const drawn = rulers.map((r) => r.wall.index);
        report.images.push({
          ...im,
          file,
          description: `Same view as \`${im.file}\` with a measuring overlay on wall${drawn.length === 1 ? '' : 's'} ${drawn.map((w) => `E${w}`).join(', ')}: ground line, eave line, corners, and a tick every meter from each wall's start corner`,
          walls: drawn,
        });
        made++;
      }
      if (made > 0) {
        report.notes.push(
          `The \`_ruler\` close-ups are drawn from each photo's recorded camera with the eaves at ${eave.toFixed(1)} m. Street View's camera height and the street's grade can shift the lines up or down by about half a meter; the meter ticks along each wall are the reliable part.`,
        );
      }
    }
    if (plantBase) {
      checkAbort();
      emit('Making a board for each part of the yard…');
      let made = 0;
      for (const zone of yardZones(report)) {
        const photos: Array<{ im: CapturedImage; img: HTMLImageElement }> = [];
        for (const im of boardPhotos(report, zone)) {
          const img = await savedCanvas(im.file);
          if (img) photos.push({ im, img });
        }
        const url = canvasToJpegDataUrl(drawZoneBoard(zone, report, plantBase.plain, plantBase.mpp, photos), 0.88);
        await saveJpeg(zone.file, url);
        report.images.push({
          file: zone.file,
          source: 'Landscape Logics',
          kind: 'board',
          description: `${zone.title}: the aerial with a 1 m grid in this file's coordinates (labels every 5 m), plant IDs, house outline and lot lines${photos.length ? `, beside ${photos.map((p) => `\`${p.im.file}\``).join(' and ')}` : ''}`,
          lookDownDeg: 90,
          key: true,
        });
        emit(`${zone.title} board saved`, url, zone.file);
        made++;
      }
      if (made > 0) {
        report.notes.push(
          "Zone boards (boards/) put each part of the yard on one image: the aerial with a 1 m grid in this file's coordinates, plus the best street photo and 3D view of it.",
        );
      }
      await writeReportFiles();
    }
    // Read house numbers in every street-level photo, then judge the address against all of it.
    if (host?.readNumbers) {
      emit('Reading house numbers in the street photos…');
      for (const im of report.images) {
        if (im.kind !== 'street' || im.numbers || im.file.includes('/numbers/') || im.source === 'Landscape Logics Field') continue;
        const nums = await host.readNumbers(im.file, report.addressCheck?.typedNumber).catch(() => []);
        if (!nums.length) continue;
        im.numbers = nums;
        report.addressCheck?.sightings.push({ file: im.file, numbers: nums });
      }
      if (report.addressCheck) report.addressCheck = judgeAddressCheck(report.addressCheck, report.address);
    }
    if (streetViewImages > 0) {
      report.notes.push(
        `This capture downloaded ${streetViewImages} Google Street View images (billable after Google's free monthly allowance; metadata lookups are free).`,
      );
    }

    // Image checks: sharpness, empty areas and tree cover of every photo and aerial the sources saved.
    checkAbort();
    emit('Checking image quality…');
    for (const im of report.images.filter((x) => ['aerial', 'street', 'orbit', 'map'].includes(x.kind) && !x.source.startsWith('Landscape Logics') && !x.file.endsWith('_ruler.jpg')).slice(0, 80)) {
      const url = await imageDataUrl(im.file);
      const c = url ? await checkImage(im.file, url).catch(() => undefined) : undefined;
      if (c) logger.addImageCheck(c);
    }

    // 8. Contact sheets
    checkAbort();
    emit('Making contact sheets…');
    for (const [kind, fileName, title] of [
      ['aerial', 'contact_sheet_aerial.jpg', 'Aerial & Maps'],
      ['street', 'contact_sheet_street_level.jpg', 'Street level'],
      ['orbit', 'contact_sheet_3d_orbit.jpg', '3D views'],
    ] as const) {
      const list = report.images.filter((im) => im.kind === kind || (kind === 'aerial' && im.kind === 'map'));
      const entries: Array<{ name: string; dataUrl: string }> = [];
      const onSheet: CapturedImage[] = [];
      for (const im of list) {
        const dataUrl = await imageDataUrl(im.file);
        if (!dataUrl) continue;
        entries.push({ name: im.file.split('/').pop() ?? im.file, dataUrl });
        onSheet.push(im);
      }
      const sheetUrl = await buildContactSheet(entries);
      if (sheetUrl) {
        await saveJpeg(fileName, sheetUrl);
        report.images.push({
          file: fileName,
          source: 'Landscape Logics',
          kind: 'contact-sheet',
          description: contactSheetDescription(title, onSheet),
          key: true,
        });
        emit(`${title} contact sheet saved`, sheetUrl, fileName);
      }
    }
    step('Contact sheets done');

    // 9. Landscape Logics design: house, lot lines, neighbors, LiDAR trees/shrubs, aerial, 1 m 3DEP terrain, and Street View cameras
    checkAbort();
    let design: Project | undefined;
    emit('Writing the Landscape Logics design…');
    const designRun = logger.begin('design', 'Landscape Logics design');
    if (report.footprint) {
      report.notes.push(
        'The Landscape Logics model uses the recorded footprint and available height measurements. Doors, windows and façade details are editable estimates.',
      );
    }
    try {
      const built = await buildCaptureDesign(report, (s) => emit(s));
      design = built.project;
      if (built.terrainFetch) {
        const designTerrain = logger.begin('design.terrain', 'Design terrain (USGS 3DEP)');
        for (const a of built.terrainFetch.attempts) {
          designTerrain.attempt.requests.push({
            url: built.terrainFetch.url,
            status: a.status,
            ms: a.ms,
            error: a.error,
          });
          designTerrain.attempt.requestCount = (designTerrain.attempt.requestCount ?? 0) + 1;
        }
        if (built.project.terrain.gis && !built.usedTerrarium) {
          designTerrain.ok('USGS 3DEP, 1 m');
        } else if (built.usedTerrarium) {
          const why = built.terrainFetch.error ?? 'USGS 3DEP 1 m terrain was unavailable';
          designTerrain.partial(`${why}; the design used coarse ~5 m Terrarium tiles.`, why);
        } else {
          designTerrain.fail(built.terrainFetch.error ?? 'USGS 3DEP 1 m terrain was unavailable', built.terrainFetch.error);
        }
      }
      await writeCaptureFileNative(folder, built.fileName, { text: projectFileText(built.project) });
      report.designFile = built.fileName;
      designRun.ok(built.fileName);
    } catch (e) {
      report.notes.push(`The Landscape Logics design could not be written: ${errorText(e)}`);
      designRun.fail('The Landscape Logics design could not be written', errorText(e, 4000));
    }
    step(report.designFile ? `Landscape Logics design saved (${report.designFile})` : 'Landscape Logics design skipped');

    // 10. Final context.md + metadata.json
    report.notes.push(
      host?.sources?.length
        ? 'Captured in Landscape Logics using USA Structures, OpenStreetMap, county tax parcels, USGS 3DEP, Esri, Terrarium, Apple Maps (MapKit) and optional Google APIs.'
        : 'Captured in Landscape Logics using USA Structures, OpenStreetMap, county tax parcels, USGS 3DEP, Esri, Terrarium, and optional Google APIs (Apple MapKit Flyover / Look Around are macOS-only; Google 3D views stand in for Flyover here).',
    );
    await writeReportFiles();
    step('Capture complete — context.md written');
    return { folder, report, design, log: logger.log };
  } catch (err) {
    // Preserve partial results on cancel/error just like Landscape Logics for Mac
    try {
      await writeReportFiles();
    } catch {
      /* ignore */
    }
    throw err;
  }
}
