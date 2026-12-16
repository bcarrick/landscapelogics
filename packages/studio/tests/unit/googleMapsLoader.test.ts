import { test } from 'node:test';
import assert from 'node:assert/strict';
import { completeMapsApi, createMapsApiLoader, type MapsLoaderEnv, type MapsNamespace } from '../../src/gis/googleMapsLoader';

class FakeMap {}
class FakeMarker {}
class FakePolygon {}
class FakeBounds {}
const fakeEvent = { clearInstanceListeners() {} };

class FakeScript extends EventTarget {
  src = '';
  async = false;
  defer = false;
  dataset: Record<string, string | undefined> = {};
  removed = false;
  remove() {
    this.removed = true;
  }
}

/** The namespace `loading=async` leaves right after the script's `load` event: only `importLibrary`, no classes yet. */
function bootstrapOnly(ns: MapsNamespace & { imported?: string[] }, libraries = true) {
  ns.imported = [];
  ns.importLibrary = async (name: string) => {
    ns.imported!.push(name);
    await new Promise((r) => setTimeout(r, 5)); // libraries arrive after the bootstrap
    if (!libraries) return {};
    if (name === 'maps') {
      Object.assign(ns, { Map: FakeMap, Polygon: FakePolygon });
      return { Map: FakeMap, Polygon: FakePolygon };
    }
    if (name === 'marker') {
      Object.assign(ns, { Marker: FakeMarker });
      return { Marker: FakeMarker };
    }
    Object.assign(ns, { LatLngBounds: FakeBounds, event: fakeEvent });
    return { LatLngBounds: FakeBounds, event: fakeEvent };
  };
  return ns;
}

function fakeEnv(opts: { onAppend?: (script: FakeScript, env: ReturnType<typeof fakeEnv>) => void } = {}) {
  const scripts: FakeScript[] = [];
  let keyCalls = 0;
  const env = {
    scripts,
    get keyCalls() {
      return keyCalls;
    },
    win: {
      google: undefined as { maps?: MapsNamespace } | undefined,
      gm_authFailure: undefined as (() => void) | undefined,
      setTimeout: (h: () => void, ms: number) => setTimeout(h, ms) as unknown as number,
      clearTimeout: (id: number) => clearTimeout(id as unknown as NodeJS.Timeout),
    },
    doc: {
      createScript: () => new FakeScript(),
      appendScript: (node: unknown) => {
        const script = node as FakeScript;
        scripts.push(script);
        queueMicrotask(() => opts.onAppend?.(script, env));
      },
    },
    fetchKey: async () => {
      keyCalls++;
      return 'test-key';
    },
    timeoutMs: 500,
  };
  return env;
}

/** What a cold first load does: the bootstrap runs and fires `load` before any map class exists. */
const coldLoad = (script: FakeScript, env: ReturnType<typeof fakeEnv>) => {
  env.win.google = { maps: bootstrapOnly({}) };
  script.dispatchEvent(new Event('load'));
};

test('cold first load waits for the map libraries instead of using the bare bootstrap', async () => {
  const env = fakeEnv({ onAppend: coldLoad });
  const api = await createMapsApiLoader(env as unknown as MapsLoaderEnv)();
  assert.equal(api.Map, FakeMap);
  assert.equal(api.Marker, FakeMarker);
  assert.equal(api.Polygon, FakePolygon);
  assert.equal(api.LatLngBounds, FakeBounds);
  assert.equal(api.event, fakeEvent);
  assert.doesNotThrow(() => new api.Map({} as HTMLElement, {}));
  assert.equal(env.scripts.length, 1);
  assert.match(env.scripts[0].src, /loading=async/);
  assert.match(env.scripts[0].src, /key=test-key/);
  assert.deepEqual([...(env.win.google!.maps as { imported: string[] }).imported].sort(), ['core', 'maps', 'marker']);
});

test('a bootstrap already on the page is completed with importLibrary, with no second script', async () => {
  const env = fakeEnv();
  env.win.google = { maps: bootstrapOnly({}) };
  const api = await createMapsApiLoader(env as unknown as MapsLoaderEnv)();
  assert.equal(api.Map, FakeMap);
  assert.equal(env.scripts.length, 0);
  assert.equal(env.keyCalls, 0);
});

test('a fully loaded namespace is used as is', async () => {
  const env = fakeEnv();
  env.win.google = { maps: { Map: FakeMap, Marker: FakeMarker, Polygon: FakePolygon, LatLngBounds: FakeBounds } as unknown as MapsNamespace };
  const api = await createMapsApiLoader(env as unknown as MapsLoaderEnv)();
  assert.equal(api.Map, FakeMap);
  assert.equal(env.scripts.length, 0);
});

test('maps on the page at once share one script and one key request', async () => {
  const env = fakeEnv({ onAppend: coldLoad });
  const load = createMapsApiLoader(env as unknown as MapsLoaderEnv);
  const [a, b] = await Promise.all([load(), load()]);
  assert.equal(a, b);
  assert.equal(env.scripts.length, 1);
  assert.equal(env.keyCalls, 1);
});

test('libraries that never provide the classes reject clearly, and the next try starts over', async () => {
  let first = true;
  const env = fakeEnv({
    onAppend: (script, e) => {
      e.win.google = { maps: bootstrapOnly({}, !first) };
      first = false;
      script.dispatchEvent(new Event('load'));
    },
  });
  const load = createMapsApiLoader(env as unknown as MapsLoaderEnv);
  await assert.rejects(load(), /without its map classes/);
  assert.equal(env.scripts[0].removed, true);
  env.win.google = undefined;
  const api = await load();
  assert.equal(api.Map, FakeMap);
  assert.equal(env.scripts.length, 2);
});

test('a script that fails to load rejects and can be tried again', async () => {
  let fail = true;
  const env = fakeEnv({
    onAppend: (script, e) => {
      if (fail) {
        fail = false;
        script.dispatchEvent(new Event('error'));
      } else coldLoad(script, e);
    },
  });
  const load = createMapsApiLoader(env as unknown as MapsLoaderEnv);
  await assert.rejects(load(), /did not load/);
  const api = await load();
  assert.equal(api.Map, FakeMap);
});

test('a rejected key while libraries load rejects, and the old auth handler comes back', async () => {
  const oldHandler = () => {};
  const env = fakeEnv({
    onAppend: (script, e) => {
      e.win.google = { maps: { importLibrary: () => new Promise(() => {}) } };
      script.dispatchEvent(new Event('load'));
      setTimeout(() => e.win.gm_authFailure?.(), 5);
    },
  });
  env.win.gm_authFailure = oldHandler;
  await assert.rejects(createMapsApiLoader(env as unknown as MapsLoaderEnv)(), /key was rejected/);
  assert.equal(env.win.gm_authFailure, oldHandler);
});

test('libraries that hang time out instead of leaving the map loading forever', async () => {
  const env = fakeEnv({
    onAppend: (script, e) => {
      e.win.google = { maps: { importLibrary: () => new Promise(() => {}) } };
      script.dispatchEvent(new Event('load'));
    },
  });
  env.timeoutMs = 30;
  await assert.rejects(createMapsApiLoader(env as unknown as MapsLoaderEnv)(), /did not load/);
});

test('completeMapsApi refuses a bootstrap with no importLibrary and no classes', async () => {
  await assert.rejects(completeMapsApi({}), /without its map classes/);
});
