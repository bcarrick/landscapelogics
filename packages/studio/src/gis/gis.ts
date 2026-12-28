// GIS: geocoding (OpenStreetMap Nominatim), aerial imagery tiles, elevation (open terrain tiles),
// and building footprints (OpenStreetMap Overpass). All requests are made by the app user's own action.
import type { PathPoint, Project } from '../model/types';
import { newHouse } from '../model/defaults';
import { encodeF32 } from '../terrain/terrain';
import { ensureCCWPath } from '../geom/path';
import { isTauri, nativeFetchDataUrl, nativeFetchText } from '@landscapelogics/platform';
import { queryOverpass } from './overpass';

export interface GeoResult {
  lat: number;
  lon: number;
  label: string;
}

export const IMAGERY_SOURCES = [
  { id: 'esri', label: 'Esri World Imagery (high resolution, see Esri terms)', url: 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}', maxZoom: 19 },
  { id: 'usgs', label: 'USGS National Map imagery (public domain, US only)', url: 'https://basemap.nationalmap.gov/arcgis/rest/services/USGSImageryOnly/MapServer/tile/{z}/{y}/{x}', maxZoom: 16 },
];

export async function geocode(q: string): Promise<GeoResult[]> {
  const url = `https://nominatim.openstreetmap.org/search?format=json&limit=5&q=${encodeURIComponent(q)}`;
  if (isTauri()) {
    const r = await nativeFetchText(url);
    if (r.status < 200 || r.status >= 300) throw new Error('Address lookup failed (' + r.status + ')');
    const data = JSON.parse(r.text) as { lat: string; lon: string; display_name: string }[];
    return data.map((d) => ({ lat: Number(d.lat), lon: Number(d.lon), label: d.display_name }));
  }
  const r = await fetch(url, { headers: { Accept: 'application/json' } });
  if (!r.ok) throw new Error('Address lookup failed (' + r.status + ')');
  const data = (await r.json()) as { lat: string; lon: string; display_name: string }[];
  return data.map((d) => ({ lat: Number(d.lat), lon: Number(d.lon), label: d.display_name }));
}

const R = 6378137;
function lonLatToPixel(lon: number, lat: number, z: number) {
  const n = 256 * Math.pow(2, z);
  const x = ((lon + 180) / 360) * n;
  const s = Math.sin((lat * Math.PI) / 180);
  const y = (0.5 - Math.log((1 + s) / (1 - s)) / (4 * Math.PI)) * n;
  return { x, y };
}
export function metersPerPixel(lat: number, z: number) {
  return (2 * Math.PI * R * Math.cos((lat * Math.PI) / 180)) / (256 * Math.pow(2, z));
}

/** Local plan meters (x east, y north) relative to an origin lat/lon. */
export function toLocal(lat0: number, lon0: number, lat: number, lon: number) {
  const x = ((lon - lon0) * Math.PI) / 180 * R * Math.cos((lat0 * Math.PI) / 180);
  const y = ((lat - lat0) * Math.PI) / 180 * R;
  return { x, y };
}

async function loadImage(url: string): Promise<HTMLImageElement> {
  const src = isTauri()
    ? await nativeFetchDataUrl(url).then((r) => {
        if (r.status < 200 || r.status >= 300) throw new Error('tile failed: ' + url);
        return r.dataUrl;
      })
    : url;
  return new Promise((res, rej) => {
    const img = new Image();
    if (!src.startsWith('data:')) img.crossOrigin = 'anonymous';
    img.onload = () => res(img);
    img.onerror = () => rej(new Error('tile failed: ' + url));
    img.src = src;
  });
}

/** Stitch imagery covering `sizeM` meters square around lat/lon. Returns a data URL and meters/pixel. */
export async function fetchAerial(lat: number, lon: number, sizeM: number, sourceId: string): Promise<{ image: string; mpp: number; px: number }> {
  const src = IMAGERY_SOURCES.find((s) => s.id === sourceId) ?? IMAGERY_SOURCES[0];
  let z = src.maxZoom;
  while (z > 12 && (sizeM / metersPerPixel(lat, z)) > 2048) z--;
  const mpp = metersPerPixel(lat, z);
  const half = sizeM / 2 / mpp;
  const c = lonLatToPixel(lon, lat, z);
  const x0 = c.x - half,
    y0 = c.y - half;
  const px = Math.ceil(half * 2);
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = px;
  const ctx = canvas.getContext('2d')!;
  ctx.fillStyle = '#7a8a6a';
  ctx.fillRect(0, 0, px, px);
  const tx0 = Math.floor(x0 / 256),
    ty0 = Math.floor(y0 / 256),
    tx1 = Math.floor((x0 + px) / 256),
    ty1 = Math.floor((y0 + px) / 256);
  const jobs: Promise<void>[] = [];
  for (let ty = ty0; ty <= ty1; ty++)
    for (let tx = tx0; tx <= tx1; tx++) {
      const url = src.url.replace('{z}', String(z)).replace('{x}', String(tx)).replace('{y}', String(ty));
      jobs.push(
        loadImage(url)
          .then((img) => ctx.drawImage(img, tx * 256 - x0, ty * 256 - y0))
          .catch(() => undefined),
      );
    }
  await Promise.all(jobs);
  return { image: canvas.toDataURL('image/jpeg', 0.88), mpp, px };
}

/** Elevation grid (meters, relative to the minimum) over the site from open Terrarium terrain tiles. */
export async function fetchElevation(lat: number, lon: number, widthM: number, depthM: number, nx = 41, ny = 41): Promise<{ nx: number; ny: number; data: Float32Array; min: number; max: number }> {
  const z = 15;
  const cache = new Map<string, ImageData | null>();
  const getTile = async (tx: number, ty: number) => {
    const k = tx + '/' + ty;
    if (cache.has(k)) return cache.get(k)!;
    try {
      const img = await loadImage(`https://s3.amazonaws.com/elevation-tiles-prod/terrarium/${z}/${tx}/${ty}.png`);
      const c = document.createElement('canvas');
      c.width = c.height = 256;
      const ctx = c.getContext('2d')!;
      ctx.drawImage(img, 0, 0);
      const d = ctx.getImageData(0, 0, 256, 256);
      cache.set(k, d);
      return d;
    } catch {
      cache.set(k, null);
      return null;
    }
  };
  const samplePixel = async (gx: number, gy: number): Promise<number | null> => {
    const tx = Math.floor(gx / 256),
      ty = Math.floor(gy / 256);
    const tile = await getTile(tx, ty);
    if (!tile) return null;
    const px = gx - tx * 256,
      py = gy - ty * 256;
    const k = (py * 256 + px) * 4;
    return tile.data[k] * 256 + tile.data[k + 1] + tile.data[k + 2] / 256 - 32768;
  };
  const data = new Float32Array(nx * ny);
  const mPerDegLat = (Math.PI / 180) * R;
  const mPerDegLon = mPerDegLat * Math.cos((lat * Math.PI) / 180);
  let min = Infinity,
    max = -Infinity;
  for (let j = 0; j < ny; j++)
    for (let i = 0; i < nx; i++) {
      const x = -widthM / 2 + (widthM * i) / (nx - 1);
      const y = -depthM / 2 + (depthM * j) / (ny - 1);
      const p = lonLatToPixel(lon + x / mPerDegLon, lat + y / mPerDegLat, z);
      // Bilinear sample across the four nearest Terrarium pixels (avoids ~3.5 m stair-steps).
      const fx = p.x - 0.5,
        fy = p.y - 0.5;
      const x0 = Math.floor(fx),
        y0 = Math.floor(fy);
      const ax = fx - x0,
        ay = fy - y0;
      const [h00, h10, h01, h11] = await Promise.all([
        samplePixel(x0, y0),
        samplePixel(x0 + 1, y0),
        samplePixel(x0, y0 + 1),
        samplePixel(x0 + 1, y0 + 1),
      ]);
      let h = 0;
      if (h00 !== null && h10 !== null && h01 !== null && h11 !== null) {
        h = h00 * (1 - ax) * (1 - ay) + h10 * ax * (1 - ay) + h01 * (1 - ax) * ay + h11 * ax * ay;
      } else {
        const vals = [h00, h10, h01, h11].filter((v): v is number => v !== null);
        if (vals.length) h = vals.reduce((s, v) => s + v, 0) / vals.length;
      }
      data[j * nx + i] = h;
      min = Math.min(min, h);
      max = Math.max(max, h);
    }
  for (let k = 0; k < data.length; k++) data[k] -= min;
  return { nx, ny, data, min, max };
}

/** Building footprints near the point as house outlines in local coordinates. */
export async function fetchBuildings(lat: number, lon: number, radiusM: number): Promise<PathPoint[][]> {
  const q = `[out:json][timeout:20];way["building"](around:${Math.round(radiusM)},${lat},${lon});out geom;`;
  let elements: { geometry?: { lat: number; lon: number }[] }[];
  try {
    elements = (await queryOverpass(q)) as typeof elements;
  } catch (e) {
    throw new Error('Building lookup failed: ' + (e instanceof Error ? e.message : String(e)));
  }
  const out: PathPoint[][] = [];
  for (const el of elements) {
    if (!el.geometry || el.geometry.length < 4) continue;
    const pts = el.geometry.slice(0, -1).map((g) => toLocal(lat, lon, g.lat, g.lon));
    out.push(ensureCCWPath(pts));
  }
  return out;
}

export interface GisOptions {
  imagery: boolean;
  source: string;
  terrain: boolean;
  buildings: boolean;
}

/** Apply GIS results to a project draft (site centered at the location). */
export async function loadGis(p: Project, geo: GeoResult, o: GisOptions, progress: (s: string) => void): Promise<Partial<Project> & { houses: ReturnType<typeof newHouse>[] }> {
  const cx = p.site.x + p.site.width / 2,
    cy = p.site.y + p.site.depth / 2;
  const span = Math.max(p.site.width, p.site.depth) * 1.6;
  const patch: Partial<Project> & { houses: ReturnType<typeof newHouse>[] } = { houses: [] };
  patch.site = { ...p.site, lat: geo.lat, lon: geo.lon, address: geo.label };
  if (o.imagery) {
    progress('Downloading aerial imagery…');
    const a = await fetchAerial(geo.lat, geo.lon, span, o.source);
    const size = a.px * a.mpp;
    patch.background = { image: a.image, x: cx - size / 2, y: cy + size / 2, scale: a.mpp, rotation: 0, opacity: 1, visible: true, show3d: true, locked: true, source: 'GIS ' + o.source };
  }
  if (o.terrain) {
    progress('Downloading terrain elevation…');
    const e = await fetchElevation(geo.lat, geo.lon, p.site.width, p.site.depth);
    patch.terrain = { ...p.terrain, gis: { nx: e.nx, ny: e.ny, data: encodeF32(e.data) } };
  }
  if (o.buildings) {
    progress('Looking up building footprints…');
    try {
      const b = await fetchBuildings(geo.lat, geo.lon, span / 2);
      for (const ring of b) {
        const pts = ring.map((q) => ({ x: q.x + cx, y: q.y + cy }));
        patch.houses.push(newHouse(pts));
      }
    } catch (e) {
      progress('Buildings unavailable: ' + (e as Error).message);
    }
  }
  return patch;
}
