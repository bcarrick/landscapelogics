// Renders Google Photorealistic 3D Tiles (Map Tiles API) offscreen with three.js and 3d-tiles-renderer,
// for Property Capture's 3D views on Windows and the web (Landscape Logics for Mac uses Apple's Flyover).
//
// - Billing: Google bills only the root tileset request, and one TilesRenderer makes one, so a whole
//   capture costs one request (1,000 a month are free).
// - Requests go through the platform's native fetch (Tauri on Windows), so a key restricted to apps or
//   with no referrer works, and the browser's CORS rules don't apply.
// - Each view carries Google's attribution, as its policies ask: the Google Maps name and the data
//   providers of the tiles in view, along the bottom.
// The web and Windows load it with import() through google3dStudio.ts (which supplies the Draco
// decoder files), so the unit tests (Node) never load three.js; Landscape Logics for Mac runs the same code
// in a hidden web view (scripts/native-google3d-entry.ts, bundled by scripts/export-native-interop.mjs).

import * as THREE from 'three';
import { DRACOLoader } from 'three/examples/jsm/loaders/DRACOLoader.js';
import { TilesRenderer } from '3d-tiles-renderer';
import { GLTFExtensionsPlugin } from '3d-tiles-renderer/plugins';
import { google3DAttribution, orbit3DCamera, ORBIT3D_FOV, ORBIT3D_SIZE, type Orbit3DShot } from './orbit3d';
import { googleFailureNote } from './googleSetup';

const ROOT_URL = 'https://tile.googleapis.com/v1/3dtiles/root.json';
const TILE_HOST = 'tile.googleapis.com';

export type FetchBytes = (url: string) => Promise<{ status: number; contentType: string; bytes: Uint8Array }>;

/** Adds the key and session token to Google's tile requests and sends them through the native fetch. */
class GoogleTilesAuth {
  name = 'LANDSCAPELOGICS_GOOGLE_3D_AUTH';
  session: string | null = null;
  rootError: string | null = null;

  constructor(
    private apiKey: string,
    private fetchBytes: FetchBytes,
  ) {}

  async fetchData(url: string, options?: RequestInit): Promise<Response> {
    const u = new URL(url);
    const google = u.host === TILE_HOST;
    if (google) {
      u.searchParams.set('key', this.apiKey);
      if (this.session && !u.searchParams.has('session')) u.searchParams.set('session', this.session);
    }
    const r = await this.fetchBytes(u.toString());
    if (options?.signal?.aborted) throw new DOMException('Capture cancelled', 'AbortError');
    const isRoot = google && u.pathname === '/v1/3dtiles/root.json';
    if (isRoot && r.status !== 200) this.rootError = googleError(r.status, new TextDecoder().decode(r.bytes));
    // Google's root tileset names the session in its children's URLs; later files need it too.
    if (google && this.session === null && r.status === 200 && u.pathname.endsWith('.json')) {
      const m = /[?&]session=([^&"\\]+)/.exec(new TextDecoder().decode(r.bytes));
      if (m) this.session = decodeURIComponent(m[1]);
    }
    if (r.status < 200 || r.status > 599) throw new Error(`Network error loading ${u.pathname}`);
    return new Response(r.bytes as unknown as BodyInit, { status: r.status, headers: { 'content-type': r.contentType } });
  }
}

function googleError(status: number, body: string): string {
  return googleFailureNote('the 3D tiles', 'Map Tiles API', status, body);
}

export interface Google3DShotResult {
  shot: Orbit3DShot;
  dataUrl: string;
  /** Camera in meters from the house center (x east, y north, z above the ground at the aim point). */
  camera: [number, number, number];
  distanceM: number;
  attribution: string;
}

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

/**
 * Takes the planned views of the property from Google's 3D tiles. `target` and the cameras are in
 * meters from (lat, lon), x east and y north. Calls onShot as each view is ready; throws only when
 * cancelled, and returns an error string when Google refuses the tiles or nothing loads.
 */
export async function captureGoogle3DViews(p: {
  apiKey: string;
  lat: number;
  lon: number;
  target: [number, number];
  baseDistance: number;
  shots: Orbit3DShot[];
  fetchBytes: FetchBytes;
  /** URLs of three.js's Draco decoder (draco_wasm_wrapper.js and draco_decoder.wasm). */
  dracoPaths: { js: string; wasm: string };
  /** For phones: a coarser errorTarget (default 4) and a smaller tile cache, restored afterwards. */
  tuning?: { errorTarget?: number; maxCacheMB?: number };
  signal: AbortSignal;
  onStatus: (message: string) => void;
  onShot: (result: Google3DShotResult | null, shot: Orbit3DShot, index: number) => Promise<void>;
}): Promise<{ error?: string; attribution: string; lowDetail?: boolean }> {
  const { width, height } = ORBIT3D_SIZE;
  const canvas = document.createElement('canvas');
  canvas.width = width;
  canvas.height = height;
  const renderer = new THREE.WebGLRenderer({ canvas, antialias: true, preserveDrawingBuffer: true, alpha: false });
  renderer.setPixelRatio(1);
  renderer.setSize(width, height, false);
  renderer.outputColorSpace = THREE.SRGBColorSpace;

  const scene = new THREE.Scene();
  scene.background = new THREE.Color('#cfdbe6');
  scene.add(new THREE.AmbientLight(0xffffff, 3));
  const camera = new THREE.PerspectiveCamera(ORBIT3D_FOV, width / height, 1, 30000);

  const draco = new DRACOLoader().setDecoderPath(p.dracoPaths as unknown as string);
  const auth = new GoogleTilesAuth(p.apiKey, p.fetchBytes);
  const tiles = new TilesRenderer(ROOT_URL);
  tiles.registerPlugin(auth);
  tiles.registerPlugin(new GLTFExtensionsPlugin({ dracoLoader: draco }));
  // Sharper than Google's suggested 20: these are stills, worth the extra tiles.
  tiles.errorTarget = p.tuning?.errorTarget ?? 4;
  // The tile cache is shared by every TilesRenderer; shrink it for this capture only.
  const cache = tiles.lruCache;
  const savedCache = { min: cache.minBytesSize, max: cache.maxBytesSize };
  if (p.tuning?.maxCacheMB) {
    cache.maxBytesSize = p.tuning.maxCacheMB * 1024 * 1024;
    cache.minBytesSize = Math.min(savedCache.min, cache.maxBytesSize * 0.75);
  }
  let loadErrors = 0;
  tiles.addEventListener('load-error', () => {
    loadErrors++;
  });

  // Work in the house's east-north-up frame: x east, y north, z up, in meters above the ellipsoid.
  const enu = new THREE.Matrix4();
  tiles.ellipsoid.getEastNorthUpFrame((p.lat * Math.PI) / 180, (p.lon * Math.PI) / 180, 0, enu);
  tiles.group.matrixAutoUpdate = false;
  tiles.group.matrix.copy(enu).invert();
  tiles.group.updateMatrixWorld(true);
  scene.add(tiles.group);

  const stats = () => (tiles as unknown as { stats: { downloading: number; parsing: number; queued?: number } }).stats;
  const abortCheck = () => {
    if (p.signal.aborted) throw new DOMException('Capture cancelled', 'AbortError');
  };
  /** Updates until every tile this view needs is in, or the time runs out. */
  const settle = async (maxMs: number) => {
    camera.updateMatrixWorld(true);
    tiles.setCamera(camera);
    tiles.setResolutionFromRenderer(camera, renderer);
    const start = performance.now();
    let calm = 0;
    while (performance.now() - start < maxMs) {
      abortCheck();
      if (auth.rootError) return false;
      tiles.update();
      const s = stats();
      const busy = s.downloading > 0 || s.parsing > 0 || (s.queued ?? 0) > 0 || tiles.loadProgress < 1;
      calm = !busy && tiles.visibleTiles.size > 0 ? calm + 1 : 0;
      if (calm >= 4) return true;
      await sleep(busy ? 60 : 30);
    }
    return false;
  };
  const look = (pos: THREE.Vector3, at: THREE.Vector3, up = new THREE.Vector3(0, 0, 1)) => {
    const d = pos.distanceTo(at);
    camera.near = Math.max(0.5, d / 400);
    camera.far = Math.max(4000, d * 4);
    camera.updateProjectionMatrix();
    camera.position.copy(pos);
    camera.up.copy(up);
    camera.lookAt(at);
  };
  const raycaster = new THREE.Raycaster();
  /** The lowest surface among points around the aim point: the ground of the yard, not a roof or tree. */
  const groundAt = (cx: number, cy: number, fromZ: number) => {
    const hits: number[] = [];
    for (const [dx, dy] of [[0, 0], [12, 0], [-12, 0], [0, 12], [0, -12], [20, 20], [-20, 20], [20, -20], [-20, -20]]) {
      raycaster.set(new THREE.Vector3(cx + dx, cy + dy, fromZ), new THREE.Vector3(0, 0, -1));
      const h = raycaster.intersectObject(tiles.group, true)[0];
      if (h) hits.push(h.point.z);
    }
    hits.sort((a, b) => a - b);
    return hits.length ? hits[Math.min(1, hits.length - 1)] : undefined;
  };

  const [tx, ty] = p.target;
  let attribution = '';
  let lowDetail = false;
  try {
    // Find the ground: first from high up (the ground may be well above sea level), then closer.
    p.onStatus('Loading Google 3D tiles…');
    look(new THREE.Vector3(tx, ty, 9000), new THREE.Vector3(tx, ty, 0), new THREE.Vector3(0, 1, 0));
    await settle(30000);
    if (auth.rootError) return { error: auth.rootError, attribution };
    let ground = groundAt(tx, ty, 9000);
    if (ground === undefined) {
      return { error: loadErrors ? 'Google 3D tiles did not load (network error).' : 'Google has no 3D tiles at this address.', attribution };
    }
    look(new THREE.Vector3(tx, ty, ground + 350), new THREE.Vector3(tx, ty, ground), new THREE.Vector3(0, 1, 0));
    await settle(30000);
    ground = groundAt(tx, ty, ground + 350) ?? ground;

    const all: string[] = [];
    for (let i = 0; i < p.shots.length; i++) {
      abortCheck();
      const shot = p.shots[i];
      const cam = orbit3DCamera(shot, p.target, p.baseDistance);
      look(new THREE.Vector3(cam[0], cam[1], ground + cam[2]), new THREE.Vector3(tx, ty, ground));
      const complete = await settle(25000);
      if (!complete) lowDetail = true;
      renderer.render(scene, camera);
      const copyrights = [...tiles.visibleTiles]
        .map((t) => (t as unknown as { engineData?: { metadata?: { asset?: { copyright?: string } } } }).engineData?.metadata?.asset?.copyright ?? '')
        .filter(Boolean);
      all.push(...copyrights);
      const credit = google3DAttribution(copyrights);
      const dataUrl = stampAttribution(canvas, credit);
      await p.onShot(
        { shot, dataUrl, camera: cam, distanceM: Math.round(p.baseDistance * shot.distance), attribution: credit },
        shot,
        i,
      );
    }
    attribution = google3DAttribution(all);
    return { attribution, lowDetail };
  } finally {
    cache.minBytesSize = savedCache.min;
    cache.maxBytesSize = savedCache.max;
    tiles.dispose();
    draco.dispose();
    renderer.dispose();
    renderer.forceContextLoss();
  }
}

/** Copies the render and writes Google's attribution along the bottom, as its policies ask. */
function stampAttribution(src: HTMLCanvasElement, credit: string): string {
  const c = document.createElement('canvas');
  c.width = src.width;
  c.height = src.height;
  const g = c.getContext('2d')!;
  g.drawImage(src, 0, 0);
  const h = 26;
  g.fillStyle = 'rgba(0,0,0,0.45)';
  g.fillRect(0, c.height - h, c.width, h);
  g.textBaseline = 'middle';
  g.fillStyle = '#fff';
  g.font = 'bold 15px Arial, sans-serif';
  const logo = 'Google Maps';
  g.fillText(logo, 10, c.height - h / 2);
  const logoW = g.measureText(logo).width;
  g.font = '12px Arial, sans-serif';
  let text = credit;
  const room = c.width - logoW - 34;
  while (text && g.measureText(text).width > room) text = `${text.slice(0, -2)}…`;
  if (text) {
    g.textAlign = 'right';
    g.fillText(text, c.width - 10, c.height - h / 2);
  }
  return c.toDataURL('image/jpeg', 0.9);
}
