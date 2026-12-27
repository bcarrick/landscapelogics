// What the native Property Capture window (LandscapeLogics.WinUI/CaptureWindow.cs) asks of Studio. The capture itself
// (runPropertyCapture), address lookups, the map's building outlines and lot lines, and the prompts stay in the
// shared TypeScript, so Landscape Logics for Windows captures exactly what the web and the Tauri build do; the window
// only shows it. Progress goes to the app as 'capture-event' messages, the end as 'capture-done'.
import { store, addObjects } from '@landscapelogics/studio/app/store';
import { listProjects, type ProjectMeta } from '@landscapelogics/studio/app/persistence';
import { captureLinkIds, keepCapturedProject, openCapturedProject, savedOpenProjectId } from '@landscapelogics/studio/app/captureKeep';
import { saveCaptureToAccount } from '@landscapelogics/studio/cloud/captureArchive';
import type { Project } from '@landscapelogics/studio/model/types';
import {
  capturePrompt as makeCapturePrompt,
  runPropertyCapture,
  searchAddresses,
  type AddressMatch,
  type CaptureOptions,
  type PropertyReport,
} from '@landscapelogics/studio/gis/propertyCapture';
import { loadGis } from '@landscapelogics/studio/gis/gis';
import { likelyBuilding, outlineContains } from '@landscapelogics/studio/gis/CaptureTargetPicker';
import { fetchParcelAt, fetchUSAStructuresNear, ParsedAddress, type BuildingRecord } from '@landscapelogics/studio/gis/publicRecords';
import {
  addressCoordinates,
  addressKey,
  canSuggestAddresses,
  findNysAddresses,
  matchesAddress,
  suggestNysAddresses,
  type AddressLocation,
} from '@landscapelogics/studio/gis/addressLookup';
import { defaultCaptureFolder, readCaptureFolderFiles } from './platform';
import { notifyHost } from './host';
import { healthHeadline } from '@landscapelogics/studio/gis/captureLog';
import { auth } from '@landscapelogics/studio/cloud/firebase';
import { fetchMapsKey, forgetStoredMapsKey } from '@landscapelogics/studio/cloud/functions';

// The same folder key Studio's capture dialog uses, so the folder carries over. The Google Maps key is no longer typed
// or stored: the mapsKey Cloud Function hands it to a signed-in member for one capture (memory only).
const FOLDER_KEY = 'groundwork.captureFolder.v1';

// The map: Esri World Imagery at zoom 19, 600 × 300, as Studio's CaptureTargetPicker draws it.
const TILE_URL = 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
const ZOOM = 19;
const VIEW_W = 600;
const VIEW_H = 300;

function project(lat: number, lon: number): { x: number; y: number } {
  const n = 256 * Math.pow(2, ZOOM);
  const s = Math.sin((lat * Math.PI) / 180);
  return { x: ((lon + 180) / 360) * n, y: (0.5 - Math.log((1 + s) / (1 - s)) / (4 * Math.PI)) * n };
}

function unproject(x: number, y: number): { lat: number; lon: number } {
  const n = 256 * Math.pow(2, ZOOM);
  return { lon: (x / n) * 360 - 180, lat: (Math.atan(Math.sinh(Math.PI * (1 - (2 * y) / n))) * 180) / Math.PI };
}

const local = {
  get(key: string): string {
    try {
      return localStorage.getItem(key) || '';
    } catch {
      return '';
    }
  },
  set(key: string, value: string) {
    try {
      if (value) localStorage.setItem(key, value);
      else localStorage.removeItem(key);
    } catch {
      /* ignore */
    }
  },
};

/** The capture now running or last finished. */
const session: {
  abort: AbortController | null;
  report: PropertyReport | null;
  design: Project | null;
  match: AddressMatch | null;
  address: string;
  folder: string | null;
  startProjectId: string | null;
} = { abort: null, report: null, design: null, match: null, address: '', folder: null, startProjectId: null };

/** The map for one address match: buildings and the picked one, cached so a click only re-draws. */
const mapCache = new Map<string, { buildings: BuildingRecord[]; lots: Map<string, [number, number][] | null> }>();

let savedProjects: ProjectMeta[] | null = null;

function toMatch(loc: AddressLocation, source: string): AddressMatch {
  const [lon, lat] = loc.point;
  return { id: `${source}:${lon},${lat}`, label: loc.label, lat, lon, source };
}

async function lotFor(cacheKey: string, at: { lat: number; lon: number; county?: string; state?: string }) {
  const entry = mapCache.get(cacheKey)!;
  const k = `${at.lat.toFixed(6)},${at.lon.toFixed(6)}`;
  if (!entry.lots.has(k)) {
    const parcel = await fetchParcelAt(at.lat, at.lon, at.county, at.state).catch(() => null);
    entry.lots.set(k, parcel && parcel.outline.length > 2 ? parcel.outline : null);
  }
  return entry.lots.get(k) ?? null;
}

/** Everything the native map draws, in pixels of the 600 × 300 view. */
async function mapModel(a: { lat: number; lon: number; address: string; pick?: { lat: number; lon: number } | null }) {
  const cacheKey = `${a.lat},${a.lon}`;
  if (!mapCache.has(cacheKey)) {
    const buildings = await fetchUSAStructuresNear(a.lat, a.lon, 110).catch(() => [] as BuildingRecord[]);
    mapCache.set(cacheKey, { buildings, lots: new Map() });
  }
  const { buildings } = mapCache.get(cacheKey)!;
  const pick = a.pick ?? undefined;
  const chosen = pick ? buildings.find((b) => outlineContains(b.outline, pick.lat, pick.lon)) : likelyBuilding(buildings, a.address, a.lat, a.lon);
  const lot = await lotFor(cacheKey, chosen ? { lat: chosen.lat, lon: chosen.lon, county: chosen.county, state: chosen.state } : pick ?? { lat: a.lat, lon: a.lon });

  const c = project(a.lat, a.lon);
  const x0 = c.x - VIEW_W / 2;
  const y0 = c.y - VIEW_H / 2;
  const px = (la: number, lo: number) => {
    const p = project(la, lo);
    return [Math.round((p.x - x0) * 10) / 10, Math.round((p.y - y0) * 10) / 10] as [number, number];
  };
  const tiles: Array<{ url: string; left: number; top: number }> = [];
  const maxTile = Math.pow(2, ZOOM);
  for (let ty = Math.floor(y0 / 256); ty <= Math.floor((y0 + VIEW_H) / 256); ty++) {
    for (let tx = Math.floor(x0 / 256); tx <= Math.floor((x0 + VIEW_W) / 256); tx++) {
      if (ty < 0 || ty >= maxTile) continue;
      const wx = ((tx % maxTile) + maxTile) % maxTile;
      tiles.push({
        url: TILE_URL.replace('{z}', String(ZOOM)).replace('{y}', String(ty)).replace('{x}', String(wx)),
        left: tx * 256 - x0,
        top: ty * 256 - y0,
      });
    }
  }

  const typedNumber = new ParsedAddress(a.address).number;
  const name = chosen?.address ?? 'the highlighted building';
  const note = !buildings.length
    ? pick
      ? 'Capturing the building at the red pin.'
      : 'No recorded building outlines here (outside the US?). The capture aims at the address point (red) or the nearest OpenStreetMap building; click the house to aim elsewhere.'
    : pick
      ? chosen
        ? `Capturing ${name}, picked on the map. Click another building to change it.`
        : 'Capturing the building at the red pin.'
      : chosen?.address && typedNumber && new ParsedAddress(chosen.address).same(new ParsedAddress(a.address))
        ? `${name} matches the address. Click another building if this isn't the house.`
        : `No building here is recorded as ${a.address.split(',')[0] || 'this address'}. Highlighted: ${name}, nearest to the address point. Click the right house.`;

  return {
    width: VIEW_W,
    height: VIEW_H,
    tiles,
    buildings: buildings.map((b) => ({
      points: b.outline.map(([la, lo]) => px(la, lo)),
      chosen: b === chosen,
      number: (b.address ? new ParsedAddress(b.address).number : undefined) ?? null,
      center: px(b.lat, b.lon),
    })),
    lot: lot ? lot.map(([la, lo]) => px(la, lo)) : null,
    addressPoint: px(a.lat, a.lon),
    pickPoint: pick && !chosen ? px(pick.lat, pick.lon) : null,
    picked: !!pick,
    note,
    credit: `Esri World Imagery · USA Structures${lot ? ' · county parcel' : ''}`,
  };
}

export const captureMethods: Record<string, (args: any) => Promise<unknown>> = {
  async captureDefaults() {
    savedProjects = await listProjects().catch(() => []);
    forgetStoredMapsKey();
    let folder = local.get(FOLDER_KEY);
    if (!folder) folder = await defaultCaptureFolder();
    return {
      address: store.get().project.info.address || '',
      // "Built in" tells the window to hide its key box: Google access now comes with the sign-in.
      googleKey: '',
      builtInKey: true,
      folder,
      running: !!session.abort,
    };
  },

  /** Suggestions while typing: saved projects' addresses first, then New York's address points. */
  async captureSuggest(a: { text: string }) {
    const text = String(a.text ?? '');
    const seen = new Set<string>();
    const saved = (savedProjects ?? []).flatMap((p) => {
      const label = p.address?.trim();
      if (!label || !matchesAddress(label, text) || seen.has(addressKey(label))) return [];
      seen.add(addressKey(label));
      return [{ label, detail: `Saved project · ${p.name}`, key: null as string | null }];
    }).slice(0, 5);
    const exact = saved.some((s) => addressKey(s.label) === addressKey(text));
    const pub = !exact && canSuggestAddresses(text) ? await suggestNysAddresses(text.trim()).catch(() => []) : [];
    return [...saved, ...pub.filter((s) => !seen.has(addressKey(s.label))).map((s) => ({ label: s.label, detail: null, key: s.key }))];
  },

  /** Finds an address (or "lat, lon"), as the capture dialog's Search does. */
  async captureSearch(a: { text: string; key?: string | null }) {
    const q = String(a.text ?? '').trim();
    if (!q) return { matches: [], suggestions: [], error: null };
    const coordinates = a.key ? undefined : addressCoordinates(q);
    if (coordinates) return { matches: [toMatch(coordinates, 'Coordinates')], suggestions: [], error: null };
    if (a.key) return { matches: (await findNysAddresses(q, a.key)).map((m) => toMatch(m, 'NYS Geospatial Services')), suggestions: [], error: null };
    let found: AddressMatch[] = [];
    let searchError: unknown;
    try {
      found = await searchAddresses(q);
    } catch (e) {
      searchError = e;
    }
    if (!found.length && canSuggestAddresses(q)) {
      found = (await findNysAddresses(q).catch(() => [])).map((m) => toMatch(m, 'NYS Geospatial Services'));
      if (!found.length) {
        const alternatives = await suggestNysAddresses(q).catch(() => []);
        if (alternatives.length) return { matches: [], suggestions: alternatives.map((s) => ({ label: s.label, detail: null, key: s.key })), error: null };
      }
    }
    if (!found.length && searchError) return { matches: [], suggestions: [], error: searchError instanceof Error ? searchError.message : String(searchError) };
    return {
      matches: found,
      suggestions: [],
      error: found.length ? null : 'No matching address. Check the street number and add a city or ZIP code.',
    };
  },

  async captureMap(a: { lat: number; lon: number; address: string; pick?: { lat: number; lon: number } | null }) {
    return mapModel(a);
  },

  /** A click on the map at (x, y) in view pixels: a building picks its center, elsewhere the point. */
  async capturePick(a: { lat: number; lon: number; address: string; x: number; y: number }) {
    const c = project(a.lat, a.lon);
    const ll = unproject(c.x - VIEW_W / 2 + a.x, c.y - VIEW_H / 2 + a.y);
    const buildings = mapCache.get(`${a.lat},${a.lon}`)?.buildings ?? [];
    const b = buildings.find((bb) => outlineContains(bb.outline, ll.lat, ll.lon));
    const pick = b ? { lat: b.lat, lon: b.lon } : ll;
    return { pick, map: await mapModel({ ...a, pick }) };
  },

  async captureStart(a: { match: AddressMatch; address: string; options: CaptureOptions; googleKey: string; folder: string; pick?: { lat: number; lon: number } | null }) {
    if (session.abort) throw new Error('A capture is already running.');
    const wantsGoogle = a.options?.streetView || a.options?.googleSatellite || a.options?.google3d;
    const key = wantsGoogle && auth.currentUser ? await fetchMapsKey() : '';
    const folder = String(a.folder ?? '').trim() || (await defaultCaptureFolder());
    local.set(FOLDER_KEY, folder);
    const ctrl = new AbortController();
    const startProjectId = await savedOpenProjectId();
    Object.assign(session, { abort: ctrl, report: null, design: null, match: a.match, address: a.address.trim() || a.match.label, folder: null, startProjectId });
    void runPropertyCapture({
      match: a.match,
      address: session.address,
      options: { ...a.options, targetLat: a.pick?.lat, targetLon: a.pick?.lon },
      googleKey: key,
      baseFolder: folder,
      signal: ctrl.signal,
      onFolder: (f) => {
        session.folder = f;
        notifyHost('capture-event', { folder: f });
      },
      onEvent: (ev) => notifyHost('capture-event', ev),
    })
      .then(async (res) => {
        session.report = res.report;
        session.design = res.design ?? null;
        session.folder = res.folder;
        if (res.design) {
          try {
            const kept = await keepCapturedProject(res.design);
            session.design = kept.project;
          } catch (e) {
            store.toast('Could not save the captured project: ' + (e instanceof Error ? e.message : String(e)), 'error');
          }
        }
        if (auth.currentUser && res.folder) {
          const files = await readCaptureFolderFiles(res.folder).catch(() => null);
          if (files?.length) {
            const label = res.report.resolvedAddress || session.address;
            saveCaptureToAccount({
              files,
              report: res.report,
              address: label,
              propertyId: session.design?.id,
              linkedProjectIds: captureLinkIds(session.design?.id ?? '', session.startProjectId),
              onFinished: (job) => {
                if (job.state === 'complete') store.toast(`Capture saved to your account: ${label}`, 'success');
                else if (job.state === 'partial') store.toast(`Capture saved, but ${job.progress.failed} files didn't upload: ${label}`, 'info');
                else store.toast(`Could not save the capture to your account: ${job.error ?? 'unknown error'}`, 'error');
              },
            });
          }
        }
        const check = res.report.addressCheck;
        notifyHost('capture-done', {
          outcome: 'finished',
          folder: res.folder,
          hasDesign: !!res.design,
          designFile: res.report.designFile ?? null,
          images: res.report.images.length,
          notes: res.report.notes,
          health: healthHeadline(res.log),
          check: check ? { verdict: check.verdict, summary: check.summary } : null,
        });
      })
      .catch((e: unknown) => {
        const aborted = (e as Error)?.name === 'AbortError';
        notifyHost('capture-done', {
          outcome: aborted ? 'cancelled' : 'failed',
          folder: session.folder,
          error: aborted ? null : e instanceof Error ? e.message : String(e),
        });
      })
      .finally(() => {
        session.abort = null;
      });
    return { folder };
  },

  async captureCancel() {
    session.abort?.abort();
  },

  async captureOpenDesign() {
    if (!session.design) throw new Error('This capture has no design to open.');
    await openCapturedProject(session.design);
    store.toast(`Opened ${session.report?.designFile ?? 'the captured design'} — it's in your projects`, 'success');
  },

  /** Loads the captured lot's imagery, terrain and buildings into the design that's open. */
  async captureLoadLot() {
    const m = session.match;
    if (!m) throw new Error('Capture a property first.');
    if (store.get().screen !== 'editor') throw new Error('Open a design first, then load the lot into it.');
    const geo = { lat: session.report?.lat ?? m.lat, lon: session.report?.lon ?? m.lon, label: m.label };
    const patch = await loadGis(store.get().project, geo, { imagery: true, source: 'esri', terrain: true, buildings: true }, () => undefined);
    const { houses, ...rest } = patch;
    store.update((p) => {
      Object.assign(p, rest);
      p.info.address = session.address;
    });
    if (houses.length) addObjects(houses, false);
    store.toast('Loaded captured lot imagery, terrain, and buildings into editor', 'success');
  },

  async capturePrompt(_a?: { which?: string }) {
    if (!session.report) throw new Error('Capture a property first.');
    return makeCapturePrompt(session.report);
  },
};

/** Studio's buttons that open Property Capture (Home, toolbar, Library) open the native window instead. */
export function routeCaptureToWindow(): void {
  store.subscribe(() => {
    const s = store.get();
    if (s.dialog?.kind !== 'property-capture') return;
    store.set({ dialog: null, capture: null });
    notifyHost('open-capture', {});
  });
}
