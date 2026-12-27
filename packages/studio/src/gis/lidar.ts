// USGS 3DEP elevation and LiDAR point-cloud analysis for Property Capture,
// ported from Landscape Logics for Mac's Lidar.swift:
// 1) 1 m bare-earth terrain elevation from USGS 3DEP ImageServer (32-bit float GeoTIFF, tiled or stripped)
// 2) Classified LiDAR point cloud from The National Map / AWS usgs-lidar-public (Entwine + LAZ) via lidar_analyze.py

import { nativeFetchBytes, runLidarAnalysisNative } from '@landscapelogics/platform';

export interface LidarRoofPlane {
  pitchDeg: number;
  pitch12?: number | null;
  /** Compass direction the plane faces (downhill); null/undefined for flat roofs. */
  facesDeg?: number | null;
  areaM2: number;
}

export interface LidarBuilding {
  /** Ground elevation at the house (meters above the survey's vertical datum). */
  groundZ: number;
  /** Heights above the ground at the house. */
  ridgeM: number;
  eaveM?: number | null;
  meanRoofM: number;
  roofPoints: number;
  roofPlanes: LidarRoofPlane[];
}

export interface LidarTree {
  x: number;
  y: number;
  heightM: number;
  crownRadiusM: number;
  /** Inside the tax parcel's lot lines, when the lot is known. */
  onLot?: boolean;
  /** T1, T2…: the label in context.md and on the plant photos. */
  id?: string;
}

/** A patch of low vegetation (0.5-3 m): a shrub, hedge, or group of them. */
export interface LidarShrub {
  x: number;
  y: number;
  areaM2: number;
  heightM: number;
  lengthM: number;
  /** S1, S2…: the label in context.md. */
  id?: string;
}

export interface LidarSummary {
  survey: string;
  tiles: string[];
  radiusM: number;
  pointCount: number;
  classes: Record<string, number>;
  groundZ: number;
  terrainRangeM: number;
  building?: LidarBuilding | null;
  trees: LidarTree[];
  shrubs?: LidarShrub[];
  /** Share of the lot under tree canopy taller than 3 m. */
  canopyOnLotPercent?: number | null;
  files: string[];
  /** Which survey was used and why, when a newer whole-tile survey was passed over. */
  notes?: string[];
}

export const USGS_3DEP_EXPORT_URL =
  'https://elevation.nationalmap.gov/arcgis/rest/services/3DEPElevation/ImageServer/exportImage';

export const USGS_3DEP_TERRAIN_CREDIT =
  'Terrain elevation: USGS 3DEP 1 m bare-earth elevation (public domain)';

/**
 * Reads an uncompressed, single-band, 32-bit IEEE754 float TIFF (tiled or stripped, little or big endian).
 * Port of `GIS.floatTIFF` in Landscape Logics for Mac's `Lidar.swift`.
 */
/**
 * Labels every tree T1, T2… (on the lot first, then nearest the house) and every shrub patch S1, S2…
 * (nearest first), and keeps both lists in that order, so context.md, the photos and a returned survey
 * name each plant the same way. Matches Landscape Logics for Mac's LidarSummary.assignPlantIDs.
 */
export function assignPlantIDs(summary: LidarSummary): LidarSummary {
  const onLot = (t: LidarTree) => t.onLot ?? Math.hypot(t.x, t.y) < 30;
  const trees = [...summary.trees]
    .sort((a, b) => (onLot(a) !== onLot(b) ? (onLot(a) ? -1 : 1) : Math.hypot(a.x, a.y) - Math.hypot(b.x, b.y)))
    .map((t, i) => ({ ...t, id: `T${i + 1}` }));
  const shrubs = summary.shrubs
    ? [...summary.shrubs].sort((a, b) => Math.hypot(a.x, a.y) - Math.hypot(b.x, b.y)).map((s, i) => ({ ...s, id: `S${i + 1}` }))
    : undefined;
  return { ...summary, trees, ...(shrubs ? { shrubs } : {}) };
}

export function floatTIFF(bytes: Uint8Array): { width: number; height: number; pixels: Float32Array } | null {
  if (bytes.byteLength <= 8) return null;
  const b0 = bytes[0];
  const b1 = bytes[1];
  if (!((b0 === 0x49 && b1 === 0x49) || (b0 === 0x4d && b1 === 0x4d))) return null;
  const le = b0 === 0x49;
  const dv = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);

  const u16 = (o: number): number => (o >= 0 && o + 2 <= bytes.byteLength ? dv.getUint16(o, le) : 0);
  const u32 = (o: number): number => (o >= 0 && o + 4 <= bytes.byteLength ? dv.getUint32(o, le) : 0);

  const ifd = u32(4);
  if (ifd <= 0 || ifd + 2 > bytes.byteLength) return null;
  const count = u16(ifd);

  let w = 0;
  let h = 0;
  let bits = 0;
  let compression = 1;
  let format = 1;
  let tw = 0;
  let th = 0;
  let rowsPerStripTag = 0;
  let offsets: number[] = [];
  let tileOffsets: number[] = [];

  for (let k = 0; k < count; k++) {
    const e = ifd + 2 + k * 12;
    if (e + 12 > bytes.byteLength) break;
    const tag = u16(e);
    const type = u16(e + 2);
    const cnt = u32(e + 4);
    const val = () => (type === 3 ? u16(e + 8) : u32(e + 8));

    switch (tag) {
      case 256:
        w = val();
        break;
      case 257:
        h = val();
        break;
      case 258:
        bits = val();
        break;
      case 259:
        compression = val();
        break;
      case 278:
        rowsPerStripTag = val();
        break;
      case 339:
        format = val();
        break;
      case 273:
      case 324: {
        let list: number[];
        if (cnt === 1) {
          list = [val()];
        } else {
          const base = u32(e + 8);
          list = [];
          for (let i = 0; i < cnt; i++) {
            list.push(type === 3 ? u16(base + i * 2) : u32(base + i * 4));
          }
        }
        if (tag === 273) offsets = list;
        else tileOffsets = list;
        break;
      }
      case 322:
        tw = val();
        break;
      case 323:
        th = val();
        break;
      default:
        break;
    }
  }

  if (w <= 0 || h <= 0 || bits !== 32 || compression !== 1 || format !== 3) {
    return null;
  }

  if (tileOffsets.length > 0 && tw > 0 && th > 0) {
    const px = new Float32Array(w * h);
    const across = Math.floor((w + tw - 1) / tw);
    for (let t = 0; t < tileOffsets.length; t++) {
      const off = tileOffsets[t];
      const tx = (t % across) * tw;
      const ty = Math.floor(t / across) * th;
      for (let r = 0; r < th; r++) {
        if (ty + r >= h) continue;
        for (let c = 0; c < tw; c++) {
          if (tx + c >= w) continue;
          const o = off + (r * tw + c) * 4;
          if (o < 0 || o + 4 > bytes.byteLength) return null;
          px[(ty + r) * w + tx + c] = dv.getFloat32(o, le);
        }
      }
    }
    return { width: w, height: h, pixels: px };
  }

  if (offsets.length === 0) return null;
  const px = new Float32Array(w * h);
  const rowsPerStrip = rowsPerStripTag > 0 ? rowsPerStripTag : Math.max(1, Math.floor(h / offsets.length));
  let written = 0;
  for (let si = 0; si < offsets.length; si++) {
    const off = offsets[si];
    const rows = Math.min(rowsPerStrip, h - si * rowsPerStrip);
    const countPx = rows * w;
    for (let k = 0; k < countPx; k++) {
      const o = off + k * 4;
      if (o < 0 || o + 4 > bytes.byteLength || written >= w * h) return null;
      px[written++] = dv.getFloat32(o, le);
    }
  }
  return written === w * h ? { width: w, height: h, pixels: px } : null;
}

function sleepMs(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

/**
 * Bare-earth elevation from the USGS 3DEP service on an `n x n` grid over a square of `sizeM` meters
 * around (lat, lon), flipped so row 0 is the south edge. US only; returns null elsewhere or on failure.
 */
export interface Fetch3DEPResult {
  grid: Float32Array | null;
  url: string;
  status?: number;
  ms: number;
  error?: string;
  attempts: { status?: number; ms: number; error?: string }[];
}

/**
 * Bare-earth elevation from the USGS 3DEP service, with the HTTP status and error of every attempt
 * so the capture log can say why 1 m terrain was missing. USGS often answers 502/504; three tries.
 */
export async function fetch3DEPDetailed(lat: number, lon: number, sizeM: number, n: number): Promise<Fetch3DEPResult> {
  const dLat = sizeM / 2 / 111320;
  const dLon = sizeM / 2 / (111320 * Math.cos((lat * Math.PI) / 180));
  const params = new URLSearchParams({
    bbox: `${lon - dLon},${lat - dLat},${lon + dLon},${lat + dLat}`,
    bboxSR: '4326',
    imageSR: '4326',
    size: `${n},${n}`,
    format: 'tiff',
    pixelType: 'F32',
    noData: '-9999',
    interpolation: 'RSP_BilinearInterpolation',
    f: 'image',
  });
  const url = `${USGS_3DEP_EXPORT_URL}?${params.toString()}`;
  const attempts: Fetch3DEPResult['attempts'] = [];
  const t0 = Date.now();
  let parsed: { width: number; height: number; pixels: Float32Array } | null = null;
  let lastStatus: number | undefined;
  let lastError: string | undefined;
  for (let attempt = 0; attempt < 3 && !parsed; attempt++) {
    if (attempt > 0) await sleepMs(1500 * attempt);
    const a0 = Date.now();
    try {
      const res = await nativeFetchBytes(url, { timeoutSecs: 60 });
      lastStatus = res.status;
      if (res.status === 200) {
        parsed = floatTIFF(res.bytes);
        if (!parsed) lastError = `USGS 3DEP returned ${res.bytes.byteLength} bytes that were not a float GeoTIFF`;
        else lastError = undefined;
      } else {
        lastError = `USGS 3DEP HTTP ${res.status}`;
      }
      attempts.push({ status: res.status, ms: Date.now() - a0, error: lastError });
    } catch (e) {
      lastError = e instanceof Error ? e.message : String(e);
      attempts.push({ ms: Date.now() - a0, error: lastError });
    }
  }

  if (!parsed || parsed.width !== n || parsed.height !== n) {
    return {
      grid: null,
      url,
      status: lastStatus,
      ms: Date.now() - t0,
      error: lastError ?? (parsed ? `USGS 3DEP grid was ${parsed.width}×${parsed.height}, expected ${n}×${n}` : 'USGS 3DEP returned no elevation grid'),
      attempts,
    };
  }
  // TIFF rows run north to south; flip so row 0 is the south edge.
  const out = new Float32Array(n * n);
  for (let j = 0; j < n; j++) {
    for (let i = 0; i < n; i++) {
      const v = parsed.pixels[(n - 1 - j) * n + i];
      if (!Number.isFinite(v) || v < -1000) {
        return { grid: null, url, status: lastStatus, ms: Date.now() - t0, error: 'USGS 3DEP grid had no-data or invalid elevations', attempts };
      }
      out[j * n + i] = v;
    }
  }
  return { grid: out, url, status: lastStatus ?? 200, ms: Date.now() - t0, attempts };
}

/**
 * Bare-earth elevation grid, or null on failure. HTTP status, endpoint and error stay on
 * `fetch3DEPDetailed` so the capture log can record a USGS 502/504 instead of a silent miss.
 */
export async function fetch3DEP(lat: number, lon: number, sizeM: number, n: number): Promise<Float32Array | null> {
  return (await fetch3DEPDetailed(lat, lon, sizeM, n)).grid;
}

/** Runs USGS 3DEP LiDAR point-cloud analysis around the building and writes `lidar/` into `folder`. */
export async function analyzeLidar(params: {
  lat: number;
  lon: number;
  radiusM: number;
  footprint?: [number, number][];
  buildings: [number, number][][];
  lot?: [number, number][];
  folder: string;
  signal?: AbortSignal;
  onProgress?: (msg: string) => void;
}): Promise<LidarSummary> {
  const jobId = `lidar-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
  return runLidarAnalysisNative<LidarSummary>({
    jobId,
    lat: params.lat,
    lon: params.lon,
    radiusM: params.radiusM,
    footprint: params.footprint,
    buildings: params.buildings,
    lot: params.lot,
    folder: params.folder,
    signal: params.signal,
    onProgress: params.onProgress,
  });
}
