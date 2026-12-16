// Loads the Google Maps JavaScript API for the property satellite map.
//
// The script is requested with `loading=async`, so its `load` event only means the small bootstrap has run:
// `google.maps` exists and has `importLibrary`, but classes such as `google.maps.Map` arrive later, once their
// libraries finish loading. Using the namespace straight after `load` worked on a warm (cached) reload and failed
// on a cold first load with "undefined is not a constructor". So the loader always finishes with
// `importLibrary` and hands back only constructors it has checked.

export type LatLng = { lat: number; lng: number };
export type MapHandle = { setCenter(p: LatLng): void; fitBounds(bounds: unknown): void };
export type Overlay = { setMap(map: MapHandle | null): void };
export type MapsApi = {
  Map: new (element: HTMLElement, options: Record<string, unknown>) => MapHandle;
  Marker: new (options: Record<string, unknown>) => Overlay;
  Polygon: new (options: Record<string, unknown>) => Overlay;
  LatLngBounds: new () => { extend(point: LatLng): void };
  event?: { clearInstanceListeners(instance: MapHandle): void };
};
type Library = Record<string, unknown>;
/** What `window.google.maps` may hold: the bootstrap's `importLibrary`, and the classes once they've loaded. */
export type MapsNamespace = Partial<MapsApi> & { importLibrary?: (name: string) => Promise<Library> };

declare global {
  interface Window {
    google?: { maps?: MapsNamespace };
    gm_authFailure?: () => void;
  }
}

type ScriptLike = {
  src: string;
  async: boolean;
  defer: boolean;
  dataset: Record<string, string | undefined>;
  addEventListener(type: 'load' | 'error', listener: () => void): void;
  removeEventListener(type: 'load' | 'error', listener: () => void): void;
  remove(): void;
};

export interface MapsLoaderEnv {
  win: {
    google?: { maps?: MapsNamespace };
    gm_authFailure?: () => void;
    setTimeout(handler: () => void, ms: number): number;
    clearTimeout(id: number): void;
  };
  doc: { createScript(): ScriptLike; appendScript(script: ScriptLike): void };
  fetchKey(): Promise<string>;
  /** How long the script and its libraries may take, once the key is known. */
  timeoutMs?: number;
}

const isConstructor = (value: unknown) => typeof value === 'function';

function hasClasses(api: Partial<MapsApi>): api is MapsApi {
  return isConstructor(api.Map) && isConstructor(api.Marker) && isConstructor(api.Polygon) && isConstructor(api.LatLngBounds);
}

/** Turns a loaded (or still loading) `google.maps` namespace into checked constructors, waiting for libraries. */
export async function completeMapsApi(ns: MapsNamespace): Promise<MapsApi> {
  let api: Partial<MapsApi> = { Map: ns.Map, Marker: ns.Marker, Polygon: ns.Polygon, LatLngBounds: ns.LatLngBounds, event: ns.event };
  if (!hasClasses(api) && typeof ns.importLibrary === 'function') {
    const [maps, marker, core] = await Promise.all([ns.importLibrary('maps'), ns.importLibrary('marker'), ns.importLibrary('core')]);
    api = {
      Map: (maps.Map as MapsApi['Map'] | undefined) ?? ns.Map,
      Polygon: (maps.Polygon as MapsApi['Polygon'] | undefined) ?? ns.Polygon,
      Marker: (marker.Marker as MapsApi['Marker'] | undefined) ?? ns.Marker,
      LatLngBounds: (core.LatLngBounds as MapsApi['LatLngBounds'] | undefined) ?? ns.LatLngBounds,
      event: (core.event as MapsApi['event'] | undefined) ?? ns.event,
    };
  }
  if (!hasClasses(api)) throw new Error('The Maps JavaScript API loaded without its map classes.');
  return api;
}

function loadOnce(env: MapsLoaderEnv): Promise<MapsApi> {
  const { win, doc } = env;
  return new Promise<MapsApi>((resolve, reject) => {
    let script: ScriptLike | null = null;
    let timeout: number | null = null;
    let settled = false;
    const oldAuthFailure = win.gm_authFailure;
    const finish = (error: unknown, api?: MapsApi) => {
      if (settled) return;
      settled = true;
      if (timeout !== null) win.clearTimeout(timeout);
      script?.removeEventListener('load', loaded);
      script?.removeEventListener('error', failed);
      // A failed script tag is removed so "Try again" can add a fresh one.
      if (error) script?.remove();
      win.gm_authFailure = oldAuthFailure;
      if (error) reject(error);
      else resolve(api!);
    };
    const startTimer = () => {
      if (timeout === null) timeout = win.setTimeout(() => finish(new Error('The Maps JavaScript API did not load.')), env.timeoutMs ?? 20_000);
    };
    const complete = (ns: MapsNamespace) => {
      startTimer();
      completeMapsApi(ns).then((api) => finish(null, api), finish);
    };
    const loaded = () => {
      const ns = win.google?.maps;
      if (ns) complete(ns);
      else finish(new Error('The Maps JavaScript API did not load.'));
    };
    const failed = () => finish(new Error('The Maps JavaScript API did not load.'));
    win.gm_authFailure = () => finish(new Error('The Google Maps key was rejected.'));

    // Another mount (or an earlier attempt) may already have the bootstrap on the page.
    const existing = win.google?.maps;
    if (existing) {
      complete(existing);
      return;
    }
    env.fetchKey().then((key) => {
      if (settled) return;
      const now = win.google?.maps;
      if (now) {
        complete(now);
        return;
      }
      script = doc.createScript();
      script.async = true;
      script.defer = true;
      script.dataset.landscapelogicsMaps = 'true';
      script.src = `https://maps.googleapis.com/maps/api/js?key=${encodeURIComponent(key)}&v=weekly&loading=async`;
      script.addEventListener('load', loaded);
      script.addEventListener('error', failed);
      startTimer();
      doc.appendScript(script);
    }, finish);
  });
}

/** One shared load per page; a failed load is forgotten so the next call tries again. */
export function createMapsApiLoader(env: MapsLoaderEnv): () => Promise<MapsApi> {
  let pending: Promise<MapsApi> | null = null;
  return () => {
    if (pending) return pending;
    const job = loadOnce(env);
    pending = job;
    job.catch(() => {
      if (pending === job) pending = null;
    });
    return job;
  };
}
