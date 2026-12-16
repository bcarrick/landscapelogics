import { createStore, entries, get, set, update, type UseStore } from 'idb-keyval';
import { withTileBounds, type FieldNote, type FieldPhoto, type JobPack, type Visit } from './model';

// Store byte arrays rather than file-backed Blobs. Some WebKit environments abort transactions
// containing media Blobs. Objects returned to the capture UI still use a Blob for playback/export.
type Media = Blob | { bytes: ArrayBuffer; mime: string };
type StoredVisit = Omit<Visit, 'photos' | 'notes'> & {
  photos: (Omit<FieldPhoto, 'blob'> & { blob: Media })[];
  notes: (Omit<FieldNote, 'audio'> & { audio?: Media })[];
  claimedBy?: string;
};
type StoredPack = Omit<JobPack, 'tiles'> & { tiles: (Omit<JobPack['tiles'][number], 'blob'> & ({ blob: Media } | Exclude<Media, Blob>))[] };

interface ValueStore {
  entries(): Promise<[string, unknown][]>;
  get(key: string): Promise<unknown>;
  set(key: string, value: unknown): Promise<void>;
  update(key: string, updater: (value: unknown) => unknown): Promise<void>;
}

export interface FieldStorageFactory {
  open(dbName: string, storeName: string): ValueStore;
}

export interface FieldStorage {
  /** The immutable namespace captured by this handle. Never change it after an async operation starts. */
  readonly namespace: string;
  readonly uid: string | null;
  readonly visits: ValueStore;
  readonly packs: ValueStore;
  /** The old fixed databases. Only an unowned handle can access these. */
  readonly legacy?: { visits: ValueStore; packs: ValueStore };
}

function indexedValueStore(custom: UseStore): ValueStore {
  return {
    entries: () => entries<string, unknown>(custom),
    get: (key) => get<unknown>(key, custom),
    set: (key, value) => set(key, value, custom),
    update: (key, updater) => update<unknown>(key, updater, custom),
  };
}

const indexedFactory: FieldStorageFactory = {
  open: (dbName, storeName) => indexedValueStore(createStore(dbName, storeName)),
};

/** Create a storage handle from a verified Firebase UID. `null` is the explicit signed-out namespace. */
export function createFieldStorage(uid: string | null, factory = indexedFactory): FieldStorage {
  const namespace = uid ? `uid:${uid}` : 'unowned';
  const encoded = uid ? `uid-${encodeURIComponent(uid)}` : 'unowned';
  return {
    namespace, uid,
    visits: factory.open(`groundwork-field-v2-${encoded}`, 'visits'),
    packs: factory.open(`groundwork-field-v2-${encoded}-packs`, 'packs'),
    ...(!uid ? {
      legacy: {
        visits: factory.open('groundwork-field', 'visits'),
        packs: factory.open('groundwork-field-packs', 'packs'),
      },
    } : {}),
  };
}

const browserStores = new Map<string, FieldStorage>();
/** Stable handles let queue and mutation work retain the exact account store they started with. */
export function fieldStorage(uid: string | null): FieldStorage {
  const namespace = uid ? `uid:${uid}` : 'unowned';
  let storage = browserStores.get(namespace);
  if (!storage) {
    storage = createFieldStorage(uid);
    browserStores.set(namespace, storage);
  }
  return storage;
}

const original = new WeakMap<Blob, Exclude<Media, Blob>>();

function toBlob(media: Media) {
  if (media instanceof Blob) return media;
  const blob = new Blob([media.bytes], { type: media.mime });
  original.set(blob, media);
  return blob;
}

async function fromBlob(blob: Blob) {
  const existing = original.get(blob);
  if (existing) return existing;
  const media = { bytes: await blob.arrayBuffer(), mime: blob.type };
  original.set(blob, media);
  return media;
}

function toVisit(stored: StoredVisit): Visit {
  const { claimedBy: _claimedBy, ...visit } = stored;
  return {
    ...visit,
    photos: visit.photos.map((photo) => ({ ...photo, blob: toBlob(photo.blob) })),
    notes: visit.notes.map((note) => ({ ...note, audio: note.audio ? toBlob(note.audio) : undefined })),
  };
}

async function fromVisit(visit: Visit): Promise<StoredVisit> {
  const [photos, notes] = await Promise.all([
    Promise.all(visit.photos.map(async (photo) => ({ ...photo, blob: await fromBlob(photo.blob) }))),
    Promise.all(visit.notes.map(async (note) => ({ ...note, audio: note.audio ? await fromBlob(note.audio) : undefined }))),
  ]);
  return { ...visit, photos, notes };
}

async function loadStored(storage: FieldStorage) {
  const sources: { visit: StoredVisit; store: ValueStore }[] = [];
  for (const store of [storage.visits, storage.legacy?.visits]) {
    if (!store) continue;
    for (const [, value] of await store.entries()) {
      const visit = value as StoredVisit;
      if (!visit.claimedBy) sources.push({ visit, store });
    }
  }
  const newest = new Map<string, { visit: StoredVisit; store: ValueStore }>();
  for (const source of sources) {
    const current = newest.get(source.visit.id);
    if (!current || source.visit.revision > current.visit.revision ||
      (source.visit.revision === current.visit.revision && source.visit.updated > current.visit.updated)) {
      newest.set(source.visit.id, source);
    }
  }
  return [...newest.values()].sort((a, b) => b.visit.updated - a.visit.updated);
}

export async function loadVisits(storage: FieldStorage) {
  return (await loadStored(storage)).map(({ visit }) => toVisit(visit));
}

export async function saveVisit(storage: FieldStorage, visit: Visit) {
  await storage.visits.set(visit.id, await fromVisit(visit));
}

async function readPack(storage: FieldStorage, id: string): Promise<JobPack | undefined> {
  let pack = await storage.packs.get(id) as StoredPack | undefined;
  const primary = !!pack;
  if (!pack && storage.legacy) pack = await storage.legacy.packs.get(id) as StoredPack | undefined;
  if (!pack) return undefined;
  // Packs saved before 0.2.2 kept the requested box as their bounds while their NYS tiles stick out past it, which
  // the package writer rejects. Widen them to their tiles, and keep the corrected bounds so this happens once.
  const widened = withTileBounds(pack);
  if (widened !== pack && primary) {
    try {
      await storage.packs.update(id, (value) => value ? withTileBounds(value as StoredPack) : value);
    } catch {
      // This read still uses the corrected bounds; a later read saves them.
    }
  }
  return {
    ...widened,
    tiles: widened.tiles.map((tile) => ({ id: tile.id, bounds: tile.bounds, blob: toBlob('blob' in tile ? tile.blob : tile) })),
  };
}

export async function getPack(storage: FieldStorage, id: string) {
  return readPack(storage, id);
}

export async function savePack(storage: FieldStorage, id: string, pack: JobPack) {
  const tiles = await Promise.all(pack.tiles.map(async (tile) => ({ ...tile, blob: await fromBlob(tile.blob) })));
  await storage.packs.set(id, { ...pack, tiles });
}

// Prepare binary assets outside the IndexedDB transaction. Compare the revision again in the
// write transaction to preserve edits from a second tab and acknowledgements from the sync queue.
export async function changeVisit(storage: FieldStorage, id: string, change: (visit: Visit) => Visit) {
  for (let retry = 0; retry < 5; retry++) {
    const source = (await loadStored(storage)).find(({ visit }) => visit.id === id);
    if (!source) throw new Error('This visit is missing from this device.');
    const previous = source.visit;
    const proposed = { ...change(toVisit(previous)), revision: previous.revision + 1, updated: Date.now() };
    const stored = await fromVisit(proposed);
    let success = false;
    let syncedRevision: number | undefined;
    if (source.store === storage.legacy?.visits) {
      const current = await source.store.get(id) as StoredVisit | undefined;
      if (!current) throw new Error('This visit is missing from this device.');
      if (current.revision !== previous.revision) continue;
      await storage.visits.set(id, { ...stored, syncedRevision: current.syncedRevision });
      await source.store.update(id, (raw) => {
        const latest = raw as StoredVisit | undefined;
        if (!latest) throw new Error('This visit is missing from this device.');
        if (latest.revision !== previous.revision) return latest;
        success = true;
        syncedRevision = latest.syncedRevision;
        return { ...latest, claimedBy: 'unowned:migrated' };
      });
    } else {
      await source.store.update(id, (raw) => {
        const current = raw as StoredVisit | undefined;
        if (!current) throw new Error('This visit is missing from this device.');
        if (current.revision !== previous.revision) return current;
        success = true;
        syncedRevision = current.syncedRevision;
        return { ...stored, syncedRevision };
      });
    }
    if (success) return { ...proposed, syncedRevision };
  }
  throw new Error('The visit changed in another window. Try saving again.');
}

export function acknowledge(storage: FieldStorage, id: string, revision: number) {
  const record = async () => {
    const source = (await loadStored(storage)).find(({ visit }) => visit.id === id);
    if (!source) throw new Error('This visit is missing from this device.');
    if (source.store === storage.legacy?.visits) {
      const visit = await source.store.get(id) as StoredVisit | undefined;
      if (!visit) throw new Error('This visit is missing from this device.');
      const migrated = {
        ...visit,
        syncedRevision: Math.max(visit.syncedRevision ?? 0, Math.min(visit.revision, revision)),
      };
      await storage.visits.set(id, migrated);
      await source.store.update(id, (raw) => {
        const latest = raw as StoredVisit | undefined;
        if (!latest) throw new Error('This visit is missing from this device.');
        return latest.revision === visit.revision ? { ...latest, claimedBy: 'unowned:migrated' } : latest;
      });
    } else {
      await source.store.update(id, (raw) => {
        const visit = raw as StoredVisit | undefined;
        if (!visit) throw new Error('This visit is missing from this device.');
        return { ...visit, syncedRevision: Math.max(visit.syncedRevision ?? 0, Math.min(visit.revision, revision)) };
      });
    }
  };
  return record();
}

/** Claimable legacy and explicit-unowned visits. Practice visits intentionally stay unowned. */
export async function countUnownedVisits(storage = fieldStorage(null)) {
  if (storage.namespace !== 'unowned') throw new Error('The unowned visit store is required.');
  return (await loadStored(storage)).filter(({ visit }) => !visit.practice).length;
}

/**
 * Copy every regular unowned visit and its pack to an account, then atomically mark each copied
 * source record as claimed. Marking is revision-checked, so an edit made in another tab remains
 * unowned and can be claimed on a later attempt. Practice visits are deliberately left in unowned.
 */
export async function claimUnownedVisits(
  destination: FieldStorage,
  source: FieldStorage = fieldStorage(null),
) {
  if (!destination.uid) throw new Error('Sign in before claiming visits.');
  if (source.namespace !== 'unowned') throw new Error('The unowned visit store is required.');
  const visits = (await loadStored(source)).filter(({ visit }) => !visit.practice);
  const claimedIds = new Set<string>();
  for (const snapshot of visits) {
    const visit = toVisit(snapshot.visit);
    const pack = await readPack(source, visit.id);
    const existing = await destination.visits.get(visit.id) as StoredVisit | undefined;
    if (!existing || existing.revision <= visit.revision) await destination.visits.set(visit.id, await fromVisit(visit));
    if (pack) {
      const existingPack = await destination.packs.get(visit.id) as StoredPack | undefined;
      if (!existing || !existingPack || existing.revision <= visit.revision) {
        await destination.packs.set(visit.id, {
          ...pack,
          tiles: await Promise.all(pack.tiles.map(async (tile) => ({ ...tile, blob: await fromBlob(tile.blob) }))),
        });
      }
    }
    // Mark all old/new copies. A concurrent newer revision is not marked and stays available.
    for (const store of [source.visits, source.legacy?.visits]) {
      if (!store) continue;
      const before = await store.get(visit.id) as StoredVisit | undefined;
      if (!before) continue;
      await store.update(visit.id, (raw) => {
        const current = raw as StoredVisit | undefined;
        if (!current) throw new Error('The unowned visit changed while it was being claimed.');
        return current.revision <= visit.revision ? { ...current, claimedBy: destination.uid! } : current;
      });
      const stored = await store.get(visit.id) as StoredVisit | undefined;
      if (stored?.claimedBy === destination.uid && stored.revision <= visit.revision) claimedIds.add(visit.id);
    }
  }
  return claimedIds.size;
}
