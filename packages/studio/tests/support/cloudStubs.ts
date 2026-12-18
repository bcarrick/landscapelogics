// Import this first in a test that loads app modules touching Firebase (the store, the AI designer, the agent tools).
// It swaps src/cloud/firebase.ts and src/cloud/functions.ts for the stand-ins in ./stubs, so nothing reaches the
// network and the user is signed in. register-ts.mjs reads the map below when it resolves each import.
const stubs = ((globalThis as any).__studioStubs ??= {}) as Record<string, string>;
stubs['/src/cloud/firebase.ts'] = new URL('./stubs/firebase.ts', import.meta.url).href;
stubs['/src/cloud/functions.ts'] = new URL('./stubs/functions.ts', import.meta.url).href;

// The little of a browser that app modules touch when they load: window events, localStorage and sessionStorage.
const g = globalThis as any;
g.window ??= g;
g.addEventListener ??= () => undefined;
g.removeEventListener ??= () => undefined;
g.dispatchEvent ??= () => true;
g.matchMedia ??= () => ({ matches: false, addEventListener() {}, removeEventListener() {}, addListener() {}, removeListener() {} });
g.requestAnimationFrame ??= (cb: (t: number) => void) => setTimeout(() => cb(Date.now()), 16);
g.cancelAnimationFrame ??= (id: any) => clearTimeout(id);
g.devicePixelRatio ??= 1;
g.location ??= new URL('http://localhost:5173/');
const el = (): any => ({ style: {}, classList: { add() {}, remove() {}, toggle() {}, contains: () => false }, setAttribute() {}, getAttribute: () => null, appendChild() {}, removeChild() {}, addEventListener() {}, removeEventListener() {}, getContext: () => null, querySelector: () => null, querySelectorAll: () => [] });
g.document ??= { ...el(), createElement: el, createElementNS: el, body: el(), head: el(), documentElement: el(), getElementById: () => null, visibilityState: 'visible', hidden: false, fonts: { ready: Promise.resolve() } };
g.innerWidth ??= 1440;
g.innerHeight ??= 900;
class MemoryStorage {
  private m = new Map<string, string>();
  get length() {
    return this.m.size;
  }
  key(i: number) {
    return [...this.m.keys()][i] ?? null;
  }
  getItem(k: string) {
    return this.m.has(k) ? this.m.get(k)! : null;
  }
  setItem(k: string, v: string) {
    this.m.set(k, String(v));
  }
  removeItem(k: string) {
    this.m.delete(k);
  }
  clear() {
    this.m.clear();
  }
}
// Node 22 has a localStorage getter that warns without --localstorage-file; replace it.
for (const name of ['localStorage', 'sessionStorage'])
  if (!(g[name] instanceof MemoryStorage)) Object.defineProperty(g, name, { value: new MemoryStorage(), configurable: true, writable: true });

// IndexedDB (idb-keyval) as Maps in memory.
stubs['/node_modules/idb-keyval/dist/index.js'] = new URL('./stubs/idb-keyval.ts', import.meta.url).href;
