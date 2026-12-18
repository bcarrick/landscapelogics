// Node stand-in for idb-keyval (tests/support/cloudStubs.ts turns it on): each store is a Map in memory, so
// persistence.ts can save, copy and load projects in a test. resetIdb() empties every store.
type Store = Map<IDBValidKey, unknown> & { __name?: string };
const all: Map<string, Store> = ((globalThis as any).__idbStores ??= new Map());
const defaultStore = () => createStore('keyval-store', 'keyval');

export type UseStore = Store;
export function createStore(dbName: string, storeName: string): any {
  const key = `${dbName}/${storeName}`;
  if (!all.has(key)) all.set(key, new Map());
  return all.get(key)!;
}
export async function get<T = any>(key: IDBValidKey, store: Store = defaultStore()): Promise<T | undefined> {
  const v = store.get(key);
  return v === undefined ? undefined : structuredClone(v as T);
}
export async function set(key: IDBValidKey, value: unknown, store: Store = defaultStore()): Promise<void> {
  store.set(key, structuredClone(value));
}
export async function del(key: IDBValidKey, store: Store = defaultStore()): Promise<void> {
  store.delete(key);
}
export async function keys(store: Store = defaultStore()): Promise<IDBValidKey[]> {
  return [...store.keys()];
}
export async function update<T = any>(key: IDBValidKey, fn: (old: T | undefined) => T, store: Store = defaultStore()): Promise<void> {
  store.set(key, structuredClone(fn(structuredClone(store.get(key) as T | undefined))));
}
export async function promisifyRequest(): Promise<void> {}
export function resetIdb() {
  for (const s of all.values()) s.clear();
}
