// Local persistence (IndexedDB): projects, autosave revisions, and project media.
// Each signed-in account gets its own set of databases (useUserStorage); projects and clients are also
// synced to that account in the cloud (src/cloud/sync.ts), with these databases as the fast offline copy.
import { createStore, get, set, update, del, keys } from 'idb-keyval';
import type { Project } from '../model/types';
import type { ActivityEntry, ClientRecord, OptionTier, ProjectCrm, ProjectStatus } from '../crm/types';
import { copiedProjectCrm, defaultProjectCrm, stageMeta } from '../crm/types';
import { syncClientFromProject } from '../crm/clients';
import { store } from './store';
import { uid } from '../lib/random';
import { isTauri, openProjectTextNative, saveBlobNative } from '@landscapelogics/platform';
import { projectFileText } from './interop';
import { metaFromProject, type ProjectMeta } from './projectMeta';
import { stackLinksOf, stackSourceOf } from '../crm/projectStacks';
import { migrate, parseProjectText } from './projectFile';
import { saveNewProjectCompensated } from './newProjectPersistence';
import {
  browserLegacyMigrationPrimitives,
  migrateLegacyStorage,
  type LegacyMigrationPrimitives,
} from './legacyStorageMigration';

export { migrate, parseProjectText };
import { edition } from '@landscapelogics/edition';
import { getClient, listClients, putClientLocal, removeClientLocal, useClientStorage, legacyClientsDB, clientsStore } from '../crm/clients';

type Store = ReturnType<typeof createStore>;
const legacy = {
  projects: createStore('groundwork-projects', 'projects'),
  meta: createStore('groundwork-meta', 'meta'),
  media: createStore('groundwork-media', 'media'),
  autosave: createStore('groundwork-autosave', 'autosave'),
};
let projectsDB: Store = legacy.projects;
let metaDB: Store = legacy.meta;
let mediaDB: Store = legacy.media;
let autosaveDB: Store = legacy.autosave;
const projectListListeners = new Set<() => void>();
let storageScope = 'legacy';
let storageGeneration = 0;
let activeUserStorage: UserStorage | null = null;
const newProjectLocks = new Map<string, Promise<void>>();

export function onProjectListChange(listener: () => void) {
  projectListListeners.add(listener);
  return () => {
    projectListListeners.delete(listener);
  };
}

function emitProjectListChange() {
  projectListListeners.forEach((listener) => listener());
}

interface StorageDatabases {
  projects: Store;
  meta: Store;
  media: Store;
  autosave: Store;
  clients: Store;
}

export type StorageGuard = () => boolean;

function stillCurrent(handle: UserStorage, guard?: StorageGuard) {
  return handle.isCurrent() && (guard?.() ?? true);
}

function abortStorageOperation(): never {
  throw new DOMException('The account session changed before storage completed.', 'AbortError');
}

/** A LocalStore/session handle whose database references never follow a later account switch. */
export class UserStorage implements LocalStore {
  readonly userId: string;
  readonly generation: number;
  readonly databases: StorageDatabases;

  constructor(userId: string, generation: number, databases: StorageDatabases) {
    this.userId = userId;
    this.generation = generation;
    this.databases = databases;
  }

  isCurrent() {
    return activeUserStorage === this;
  }

  listProjects(): Promise<ProjectMeta[]> {
    backfillStackLinks(this.databases.projects, this.databases.meta, () => this.isCurrent());
    return listProjectsFrom(this.databases.meta);
  }

  getProject(id: string): Promise<Project | null> {
    return withNewProjectLock(this.userId, id, () => getProjectFrom(id, this.databases.projects));
  }

  async putProject(p: Project, meta: ProjectMeta, guard?: StorageGuard): Promise<void> {
    if (!stillCurrent(this, guard)) return;
    await set(p.id, p, this.databases.projects);
    if (!stillCurrent(this, guard)) return;
    await writeIndexRecord(withStackLink(meta, p), this.databases.meta);
    if (!this.isCurrent()) return;
    emitProjectListChange();
  }

  async removeProject(id: string, guard?: StorageGuard): Promise<void> {
    if (!stillCurrent(this, guard)) return;
    await removeProjectFrom(id, this.databases, guard);
    if (this.isCurrent() && (guard?.() ?? true)) emitProjectListChange();
  }

  listClients(): Promise<ClientRecord[]> {
    return listClients(this.databases.clients);
  }

  getClient(id: string): Promise<ClientRecord | null> {
    return getClient(id, this.databases.clients);
  }

  async putClient(c: ClientRecord, guard?: StorageGuard): Promise<void> {
    if (!stillCurrent(this, guard)) return;
    await putClientLocal(c, this.databases.clients, () => stillCurrent(this, guard));
  }

  async removeClient(id: string, deletedAt?: number, guard?: StorageGuard): Promise<void> {
    if (!stillCurrent(this, guard)) return;
    await removeClientLocal(id, this.databases.clients, deletedAt, () => stillCurrent(this, guard));
  }

  async getSyncBase(id: string): Promise<number | null> {
    const v = await get<unknown>(syncBaseKey(id), this.databases.meta);
    return typeof v === 'number' && Number.isFinite(v) ? v : null;
  }

  async setSyncBase(id: string, modified: number | null, guard?: StorageGuard): Promise<void> {
    if (!stillCurrent(this, guard)) return;
    if (modified === null) await del(syncBaseKey(id), this.databases.meta);
    else await set(syncBaseKey(id), modified, this.databases.meta);
  }

  saveNewProject(p: Project, signal?: AbortSignal): Promise<void> {
    return saveNewProjectForStorage(this, p, signal);
  }

  addActivityOnce(id: string, entry: ActivityEntry, signal?: AbortSignal): Promise<void> {
    return addProjectActivityOnceForStorage(this, id, entry, signal);
  }

  attachMedia(projectId: string, attachment: ProjectMediaAttachment, name: string, signal?: AbortSignal): Promise<void> {
    return attachMediaForStorage(this, projectId, attachment, name, signal);
  }

  attachFieldMedia(projectId: string, photo: { id: string; blob: Blob; created: number }, name: string, signal?: AbortSignal): Promise<void> {
    return attachFieldMediaForStorage(this, projectId, photo, name, signal);
  }

  listMedia(projectId: string): Promise<MediaItem[]> {
    return listMediaFrom(projectId, this.databases.media);
  }

  updateFieldVisitMediaReference(
    projectId: string,
    reference: Pick<NonNullable<Project['fieldVisit']>, 'assetIds' | 'photoIds'>,
    signal?: AbortSignal,
  ): Promise<void> {
    return updateFieldVisitMediaReferenceForStorage(this, projectId, reference, signal);
  }

  /** Put a newer Field revision into its project, only if the saved copy is still the one it was built from. */
  replaceFieldVisitProject(p: Project, expectedModified: number, signal?: AbortSignal): Promise<boolean> {
    return replaceFieldVisitProjectForStorage(this, p, expectedModified, signal);
  }
}

/** Point global UI persistence at one account and return a permanently account-bound handle. */
export function useUserStorage(userId: string): UserStorage {
  if (activeUserStorage?.userId === userId && storageScope === userId) return activeUserStorage;
  const generation = ++storageGeneration;
  const ns = (name: string) => `${name}-${userId}`;
  const projects = createStore(ns('groundwork-projects'), 'projects');
  const meta = createStore(ns('groundwork-meta'), 'meta');
  const media = createStore(ns('groundwork-media'), 'media');
  const autosave = createStore(ns('groundwork-autosave'), 'autosave');
  const clients = useClientStorage(userId);
  const handle = new UserStorage(userId, generation, { projects, meta, media, autosave, clients });
  storageScope = userId;
  projectsDB = projects;
  metaDB = meta;
  mediaDB = media;
  autosaveDB = autosave;
  activeUserStorage = handle;
  return handle;
}

/** Capture the currently selected account. Detached/cross-account imports cannot use a global store. */
export function currentUserStorage(userId: string): UserStorage {
  const current = activeUserStorage;
  if (!current || current.userId !== userId) {
    throw new Error('The selected account’s local storage is not ready.');
  }
  return current;
}

/**
 * Move projects saved before sign-in existed (the shared, un-namespaced databases) into the first account
 * that signs in on this browser. Runs once per browser; later accounts start empty.
 */
export async function adoptLegacyData(
  userId: string,
  target = currentUserStorage(userId),
  overrides: Partial<LegacyMigrationPrimitives> = {},
): Promise<number> {
  const defaults = browserLegacyMigrationPrimitives();
  const primitives = { ...defaults, ...overrides };
  return migrateLegacyStorage(userId, async () => {
    let moved = 0;
    const copyAll = async (from: Store, to: Store) => {
      for (const k of await keys(from)) {
        const v = await get(k, from);
        if (v !== undefined && (await get(k, to)) === undefined) {
          await set(k, v, to);
          if (from === legacy.projects) moved++;
        }
      }
    };
    await copyAll(legacy.projects, target.databases.projects);
    if (!target.isCurrent()) abortStorageOperation();
    await copyAll(legacy.autosave, target.databases.autosave);
    if (!target.isCurrent()) abortStorageOperation();
    await copyAll(legacy.media, target.databases.media);
    if (!target.isCurrent()) abortStorageOperation();
    await copyAll(legacyClientsDB, target.databases.clients);
    if (!target.isCurrent()) abortStorageOperation();
    const oldIndex = ((await get('index', legacy.meta)) as ProjectMeta[] | undefined) ?? [];
    if (!target.isCurrent()) abortStorageOperation();
    await update('index', (current: ProjectMeta[] | undefined) => {
      const next = current ?? [];
      return [...next, ...oldIndex.filter((m) => !next.some((n) => n.id === m.id))];
    }, target.databases.meta);
    if (!target.isCurrent()) abortStorageOperation();
    return moved;
  }, primitives);
}

/** The local side of cloud sync: reads and writes that don't trigger another upload. */
/** This device's project and client storage, as the cloud sync (where there is one) reads and writes it. */
export interface LocalStore {
  listProjects(): Promise<ProjectMeta[]>;
  getProject(id: string): Promise<Project | null>;
  /** Write a downloaded project locally without scheduling another upload. */
  putProject(p: Project, meta: ProjectMeta, guard?: StorageGuard): Promise<void>;
  removeProject(id: string, guard?: StorageGuard): Promise<void>;
  listClients(): Promise<ClientRecord[]>;
  getClient(id: string): Promise<ClientRecord | null>;
  putClient(c: ClientRecord, guard?: StorageGuard): Promise<void>;
  removeClient(id: string, deletedAt?: number, guard?: StorageGuard): Promise<void>;
  /**
   * The cloud record's `modified` this device's copy of a design was last synced with (downloaded from or uploaded
   * as), so cloud sync can tell when a design changed on two devices since then. Null when not known.
   */
  getSyncBase?(id: string): Promise<number | null>;
  setSyncBase?(id: string, modified: number | null, guard?: StorageGuard): Promise<void>;
  /** Keep a brand new design locally (and upload it): the conflicted copy a sync clash may make. */
  saveNewProject?(p: Project): Promise<void>;
}

/** Where a design's sync base lives in the account's meta database (next to the project index). */
const syncBaseKey = (id: string) => `syncBase:${id}`;

export const localStore: LocalStore = {
  listProjects: () => listProjects(),
  getProject: (id) => get(id, projectsDB) as Promise<Project | null>,
  putProject: async (p, meta) => {
    await set(p.id, p, projectsDB);
    await writeIndex(withStackLink(meta, p), { upload: false });
  },
  removeProject: (id) => deleteProject(id, { cloud: false }),
  listClients: () => listClients(),
  getClient: (id) => getClient(id),
  putClient: (c) => putClientLocal(c),
  removeClient: (id, deletedAt) => removeClientLocal(id, clientsStore(), deletedAt),
};

export type { ProjectMeta } from './projectMeta';

export type ProjectMediaKind = 'photo' | 'video' | 'audio' | 'image';

export interface ProjectMediaAttachment {
  id: string;
  /** Full IndexedDB key for attachments whose package-local id differs from their project media id. */
  mediaId?: string;
  kind: ProjectMediaKind;
  blob: Blob;
  created: number;
  width?: number;
  height?: number;
}

export interface MediaItem {
  id: string;
  projectId: string;
  kind: ProjectMediaKind;
  name: string;
  created: number;
  blob: Blob;
  width?: number;
  height?: number;
  /** True once this item is in the account's cloud copy (cloud/mediaSync.ts). */
  uploaded?: boolean;
}

type StoredMediaItem = MediaItem | (Omit<MediaItem, 'blob'> & { bytes: ArrayBuffer; mime: string });

async function saveMediaItem({ blob, ...item }: MediaItem, database = mediaDB) {
  await set(item.id, {
    ...item,
    blob: blob.type === projectMediaMimeType(item.name, blob.type, item.kind)
      ? blob
      : new Blob([blob], { type: projectMediaMimeType(item.name, blob.type, item.kind) }),
  }, database);
}

/**
 * A project's line in this device's project list: its summary (the account's record, metaFromProject) plus the
 * design Design with AI built it from, which only this device's list keeps (ProjectMeta.stackOf).
 */
function indexMeta(p: Project, thumb?: string): ProjectMeta {
  return withStackLink(metaFromProject(p, thumb), p);
}

function withStackLink(meta: ProjectMeta, p: Pick<Project, 'id' | 'crm'>): ProjectMeta {
  const src = stackSourceOf(p);
  // A design whose link was found from its before's option sets (backfillStackLinks) keeps it: the list merges.
  return src ? { ...meta, stackOf: src } : meta;
}

const STACK_LINKS_DONE = 'stackLinks:v1';
const stackLinksRun = new WeakMap<Store, Promise<void>>();

/**
 * Once per project list: fill in ProjectMeta.stackOf for designs saved before the list kept it, from the designs
 * themselves (each body read once). Runs in the background; the list updates when it's done.
 */
function backfillStackLinks(projects: Store, meta: Store, isCurrent: () => boolean = () => true): void {
  if (stackLinksRun.has(meta)) return;
  const job = (async () => {
    if (await get(STACK_LINKS_DONE, meta)) return;
    const list = ((await get('index', meta)) as ProjectMeta[] | undefined) ?? [];
    const bodies: Pick<Project, 'id' | 'crm'>[] = [];
    for (const m of list) {
      const p = (await get(m.id, projects)) as Project | undefined;
      if (p) bodies.push({ id: p.id, crm: p.crm });
    }
    const links = stackLinksOf(bodies);
    if (!isCurrent()) return;
    if (links.size) {
      await update('index', (current: ProjectMeta[] | undefined) =>
        (current ?? []).map((m) => (links.has(m.id) && !m.stackOf ? { ...m, stackOf: links.get(m.id) } : m)), meta);
    }
    await set(STACK_LINKS_DONE, true, meta);
    if (links.size && isCurrent()) emitProjectListChange();
  })().catch(() => {
    stackLinksRun.delete(meta);
  });
  stackLinksRun.set(meta, job);
}

async function listProjectsFrom(database: Store): Promise<ProjectMeta[]> {
  const list = ((await get('index', database)) as ProjectMeta[] | undefined) ?? [];
  return list.sort((a, b) => b.modified - a.modified);
}

export async function listProjects(): Promise<ProjectMeta[]> {
  backfillStackLinks(projectsDB, metaDB);
  return listProjectsFrom(metaDB);
}

async function getProjectFrom(id: string, database: Store): Promise<Project | null> {
  const project = (await get(id, database)) as Project | undefined;
  return project ? migrate(project) : null;
}

/** Every change to a saved project ends here, so this is also where its cloud upload is scheduled. */
async function writeIndex(meta: ProjectMeta, opts: { upload?: boolean } = {}) {
  await writeIndexRecord(meta, metaDB);
  emitProjectListChange();
  if (opts.upload !== false) edition.cloud?.scheduleProjectUpload(meta.id, storageScope === 'legacy' ? undefined : storageScope);
}

async function writeIndexRecord(meta: ProjectMeta, database: Store = metaDB) {
  await update('index', (current: ProjectMeta[] | undefined) => {
    const list = current ? [...current] : [];
    const i = list.findIndex((m) => m.id === meta.id);
    if (i >= 0) list[i] = { ...list[i], ...meta };
    else list.push(meta);
    return list;
  }, database);
}

let thumbProvider: (() => Promise<string | undefined>) | null = null;
export function setThumbnailProvider(fn: () => Promise<string | undefined>) {
  thumbProvider = fn;
}

export async function saveProject(p: Project = store.get().project, opts: { thumb?: boolean } = {}): Promise<void> {
  const handle = activeUserStorage;
  const projectDatabase = projectsDB;
  const indexDatabase = metaDB;
  const accountId = handle?.userId;
  const stillCurrent = () => !handle || handle.isCurrent();
  const crm: ProjectCrm = { ...defaultProjectCrm(p.id), ...(p.crm ?? {}) };
  let copy: Project = { ...p, crm, modified: Date.now() };
  try {
    const syncedClient = await syncClientFromProject(copy);
    if (syncedClient && syncedClient.id !== copy.crm?.clientId) {
      copy = { ...copy, crm: { ...crm, clientId: syncedClient.id } };
    }
  } catch {
    /* ignore client directory sync errors */
  }
  if (!stillCurrent()) abortStorageOperation();
  await set(copy.id, copy, projectDatabase);
  if (!stillCurrent()) abortStorageOperation();
  let thumb: string | undefined;
  if (opts.thumb !== false && thumbProvider) {
    try {
      thumb = await thumbProvider();
    } catch {
      thumb = undefined;
    }
  }
  if (!stillCurrent()) abortStorageOperation();
  await writeIndexRecord(indexMeta(copy, thumb), indexDatabase);
  if (!stillCurrent()) abortStorageOperation();
  emitProjectListChange();
  edition.cloud?.scheduleProjectUpload(copy.id, accountId);
  // Only mark the editor clean if nothing changed while this save was running.
  const unchanged = store.get().project === p;
  // If saving the active editor project and clientId was newly assigned, persist it on the store silently
  const cur = store.get().project;
  if (cur.id === copy.id && copy.crm?.clientId && cur.crm?.clientId !== copy.crm.clientId) {
    store.update((d) => {
      if (!d.crm) d.crm = defaultProjectCrm(d.id);
      d.crm.clientId = copy.crm!.clientId;
    }, { history: false });
  }
  if (cur.id === copy.id) store.set(unchanged ? { dirty: false, lastSaved: Date.now(), notSaved: false } : { lastSaved: Date.now(), notSaved: false });
}

/** Update CRM metadata (status, follow-up date/note, client link, option tier) directly from Home/Pipeline without opening the editor. */
export async function updateProjectCrmFromHome(
  id: string,
  patch: Partial<Pick<ProjectCrm, 'status' | 'followUpDate' | 'followUpNote' | 'optionTier' | 'optionLabel' | 'clientId'>>,
  logText?: string,
): Promise<ProjectMeta | null> {
  const existing = await loadProject(id);
  if (!existing) return null;
  const crm: ProjectCrm = { ...defaultProjectCrm(existing.id), ...(existing.crm ?? {}), ...patch };
  if (logText) {
    crm.activities = [
      { id: uid('act'), date: Date.now(), kind: patch.status ? 'status' : 'note', text: logText },
      ...(crm.activities ?? []),
    ];
  } else if (patch.status && patch.status !== existing.crm?.status) {
    crm.activities = [
      { id: uid('act'), date: Date.now(), kind: 'status', text: `Moved stage to ${stageMeta(patch.status).label}` },
      ...(crm.activities ?? []),
    ];
  }
  const updated: Project = { ...existing, crm, modified: Date.now() };
  await set(updated.id, updated, projectsDB);
  const meta = indexMeta(updated);
  await writeIndex(meta);
  return meta;
}

/**
 * Change the CRM fields of a saved design, open or not (Design with AI records the design options it built on the
 * "before" design after the editor has moved on to the option). The open design changes in the editor, as one
 * change that isn't an undo step; any other is changed where it's saved, and uploaded.
 */
export async function updateSavedProjectCrm(id: string, change: (crm: ProjectCrm) => void): Promise<boolean> {
  if (store.get().project.id === id) {
    store.update(
      (d) => {
        if (!d.crm) d.crm = defaultProjectCrm(d.id);
        change(d.crm);
      },
      { history: false },
    );
    return true;
  }
  const existing = await loadProject(id);
  if (!existing) return false;
  const crm: ProjectCrm = JSON.parse(JSON.stringify({ ...defaultProjectCrm(existing.id), ...(existing.crm ?? {}) }));
  change(crm);
  const updated: Project = { ...existing, crm, modified: Date.now() };
  await set(updated.id, updated, projectsDB);
  const list = ((await get('index', metaDB)) as ProjectMeta[] | undefined) ?? [];
  await writeIndex(indexMeta(updated, list.find((m) => m.id === id)?.thumb));
  return true;
}

/**
 * Keep a project that isn't open in the editor (Field visit imports). Refuses to overwrite a saved project,
 * and leaves the client directory alone (the import copies the client link instead of re-syncing details).
 */
export async function saveNewProject(p: Project): Promise<void> {
  const handle = activeUserStorage;
  if (handle) return saveNewProjectForStorage(handle, p);
  await withNewProjectLock('legacy', p.id, async () => {
    await saveNewProjectCompensated(p, {
      insert: async (project) => {
        let inserted = false;
        await update(project.id, (existing) => {
          if (existing !== undefined) return existing;
          inserted = true;
          return project;
        }, projectsDB);
        return inserted;
      },
      writeIndex: (project) => writeIndexRecord(indexMeta(project)),
      rollback: rollbackNewProjectBody,
    });
    emitProjectListChange();
    edition.cloud?.scheduleProjectUpload(p.id);
  });
}

async function saveNewProjectForStorage(handle: UserStorage, p: Project, signal?: AbortSignal): Promise<void> {
  const isActive = () => handle.isCurrent() && !signal?.aborted;
  if (!isActive()) abortStorageOperation();
  const { databases } = handle;
  await withNewProjectLock(handle.userId, p.id, async () => {
    await saveNewProjectCompensated(p, {
      insert: async (project) => {
        if (!isActive()) abortStorageOperation();
        let inserted = false;
        await update(project.id, (existing) => {
          if (existing !== undefined) return existing;
          inserted = true;
          return project;
        }, databases.projects);
        return inserted;
      },
      writeIndex: async (project) => {
        if (!isActive()) abortStorageOperation();
        await writeIndexRecord(indexMeta(project), databases.meta);
        if (!isActive()) abortStorageOperation();
      },
      rollback: (project) => rollbackNewProjectForStorage(project, databases),
    }, isActive);
    if (!isActive()) abortStorageOperation();
    emitProjectListChange();
    edition.cloud?.scheduleProjectUpload(p.id, handle.userId);
  });
}

async function withNewProjectLock<T>(scope: string, projectId: string, run: () => Promise<T>): Promise<T> {
  const name = `landscapelogics-new-project-${scope}-${projectId}`;
  const locks = typeof navigator === 'undefined' ? undefined : navigator.locks;
  if (locks) {
    let entered = false;
    try {
      return await locks.request(name, async () => {
        entered = true;
        return run();
      });
    } catch (error) {
      if (entered) throw error;
    }
  }

  const previous = newProjectLocks.get(name) ?? Promise.resolve();
  const job = previous.catch(() => undefined).then(run);
  const settled = job.then(() => undefined, () => undefined);
  newProjectLocks.set(name, settled);
  try {
    return await job;
  } finally {
    if (newProjectLocks.get(name) === settled) newProjectLocks.delete(name);
  }
}

async function rollbackNewProjectBody(project: Project): Promise<void> {
  await projectsDB('readwrite', (objectStore) => new Promise<void>((resolve, reject) => {
    const transaction = objectStore.transaction;
    transaction.oncomplete = () => resolve();
    transaction.onabort = transaction.onerror = () => reject(transaction.error ?? new Error('Could not roll back project body'));
    const request = objectStore.get(project.id);
    request.onsuccess = () => {
      if (JSON.stringify(request.result) === JSON.stringify(project)) {
        objectStore.delete(project.id);
      }
    };
    request.onerror = () => reject(request.error ?? new Error('Could not read project body for rollback'));
  }));
}

async function rollbackNewProjectForStorage(project: Project, databases: StorageDatabases): Promise<void> {
  let removedBody = false;
  await databases.projects('readwrite', (objectStore) => new Promise<void>((resolve, reject) => {
    const transaction = objectStore.transaction;
    transaction.oncomplete = () => resolve();
    transaction.onabort = transaction.onerror = () => reject(transaction.error ?? new Error('Could not roll back project body'));
    const request = objectStore.get(project.id);
    request.onsuccess = () => {
      if (JSON.stringify(request.result) === JSON.stringify(project)) {
        removedBody = true;
        objectStore.delete(project.id);
      }
    };
    request.onerror = () => reject(request.error ?? new Error('Could not read project body for rollback'));
  }));
  if (removedBody) {
    await update('index', (current: ProjectMeta[] | undefined) =>
      (current ?? []).filter((meta) => meta.id !== project.id || meta.modified !== project.modified), databases.meta);
  }
}

/** Add one activity to a saved project's CRM log unless an entry with that id is there; nothing else changes. */
export async function addProjectActivityOnce(id: string, entry: ActivityEntry): Promise<void> {
  if (activeUserStorage) return addProjectActivityOnceForStorage(activeUserStorage, id, entry);
  return addProjectActivityOnceFrom(id, entry, { projects: projectsDB, meta: metaDB }, undefined);
}

async function addProjectActivityOnceForStorage(
  handle: UserStorage,
  id: string,
  entry: ActivityEntry,
  signal?: AbortSignal,
): Promise<void> {
  if (!handle.isCurrent() || signal?.aborted) abortStorageOperation();
  await addProjectActivityOnceFrom(id, entry, handle.databases, () => handle.isCurrent() && !signal?.aborted);
}

async function addProjectActivityOnceFrom(
  id: string,
  entry: ActivityEntry,
  databases: Pick<StorageDatabases, 'projects' | 'meta'>,
  guard?: StorageGuard,
): Promise<void> {
  const existing = (await get(id, databases.projects)) as Project | undefined;
  if (guard && !guard()) abortStorageOperation();
  if (!existing || existing.crm?.activities?.some((a) => a.id === entry.id)) return;
  const crm: ProjectCrm = { ...defaultProjectCrm(existing.id), ...(existing.crm ?? {}) };
  crm.activities = [entry, ...(crm.activities ?? [])];
  const updated: Project = { ...existing, crm, modified: Date.now() };
  if (guard && !guard()) abortStorageOperation();
  await set(id, updated, databases.projects);
  if (guard && !guard()) return;
  const list = ((await get('index', databases.meta)) as ProjectMeta[] | undefined) ?? [];
  if (guard && !guard()) return;
  await writeIndexRecord(indexMeta(updated, list.find((m) => m.id === id)?.thumb), databases.meta);
  if (guard && !guard()) return;
  emitProjectListChange();
  edition.cloud?.scheduleProjectUpload(id, activeUserStorage?.userId);
}

/** Duplicate an existing saved project as a new Good/Better/Best design option linked to the same client. */
export async function duplicateProjectAsOption(
  sourceId: string,
  opts: { name: string; optionTier?: OptionTier; optionLabel?: string },
): Promise<Project | null> {
  const src = await loadProject(sourceId);
  if (!src) return null;
  const now = Date.now();
  const copy: Project = JSON.parse(JSON.stringify(src));
  copy.id = uid('prj');
  copy.name = opts.name.trim() || `${src.name} (Copy)`;
  copy.created = now;
  copy.modified = now;
  copy.crm = {
    ...copiedProjectCrm(src.crm, copy.id),
    optionTier: opts.optionTier ?? '',
    optionLabel: opts.optionLabel ?? '',
    activities: [
      { id: uid('act'), date: now, kind: 'note', text: `Created design option from "${src.name}"` },
    ],
  };
  await set(copy.id, copy, projectsDB);
  const existingList = ((await get('index', metaDB)) as ProjectMeta[] | undefined) ?? [];
  const srcThumb = existingList.find((m) => m.id === sourceId)?.thumb;
  await writeIndex(indexMeta(copy, srcThumb));
  return copy;
}

/** Rename a saved project from the Home screen. */
export async function renameProject(id: string, name: string): Promise<void> {
  const p = await loadProject(id);
  const clean = name.trim();
  if (!p || !clean || clean === p.name) return;
  const updated: Project = { ...p, name: clean, modified: Date.now() };
  await set(id, updated, projectsDB);
  await writeIndex({ ...indexMeta(updated), modified: updated.modified });
  if (store.get().project.id === id) store.update((d) => void (d.name = clean), { history: false });
}

/** Copy a saved project ("Name (copy)") and return the new one's id. Keeps the thumbnail. */
export async function duplicateProject(id: string): Promise<string | null> {
  const src = await loadProject(id);
  if (!src) return null;
  const now = Date.now();
  const copy: Project = JSON.parse(JSON.stringify(src));
  copy.id = uid('prj');
  copy.name = `${src.name} (copy)`;
  copy.created = now;
  copy.modified = now;
  // A plain copy isn't another design option of the client: it takes no Good/Better/Best slot until one is set.
  copy.crm = { ...copiedProjectCrm(src.crm, copy.id), optionTier: '', optionLabel: '' };
  await set(copy.id, copy, projectsDB);
  const list = ((await get('index', metaDB)) as ProjectMeta[] | undefined) ?? [];
  await writeIndex(indexMeta(copy, list.find((m) => m.id === id)?.thumb));
  return copy.id;
}

/** Download a saved project as a .landscapelogics file without opening it. */
export async function exportSavedProject(id: string): Promise<void> {
  const p = await loadProject(id);
  if (p) exportProjectFile(p);
}

export async function loadProject(id: string): Promise<Project | null> {
  // Don't let another tab observe a new body in the gap before its index commit or rollback.
  return withNewProjectLock(storageScope, id, () => getProjectFrom(id, projectsDB));
}

export async function deleteProject(id: string, opts: { cloud?: boolean } = {}) {
  const handle = activeUserStorage;
  const accountId = handle?.userId;
  const databases = handle?.databases ?? { projects: projectsDB, meta: metaDB, media: mediaDB, autosave: autosaveDB, clients: clientsStore() };
  if (opts.cloud !== false) {
    void edition.cloud?.deleteCloudProject(id, accountId);
    void mediaCloud?.removeProject(id).catch(() => undefined);
  }
  await removeProjectFrom(id, databases);
  if (!handle || handle.isCurrent()) emitProjectListChange();
}

// ------------------------------------------------------------------ trash (app/trash.ts)
/** The signed-in account these databases belong to, or null before sign-in (the shared legacy databases). */
export function storageAccountId(): string | null {
  return activeUserStorage?.userId ?? null;
}

/** The current account's databases, with the shared ones before sign-in. */
function currentDatabases(): StorageDatabases {
  return activeUserStorage?.databases ?? { projects: projectsDB, meta: metaDB, media: mediaDB, autosave: autosaveDB, clients: clientsStore() };
}

/** A saved project and its list entry, read together (for moving it to the Trash). */
export async function readProjectForTrash(id: string): Promise<{ project: Project; meta: ProjectMeta } | null> {
  const databases = currentDatabases();
  const project = await getProjectFrom(id, databases.projects);
  if (!project) return null;
  const meta = (await listProjectsFrom(databases.meta)).find((m) => m.id === id) ?? indexMeta(project);
  return { project, meta };
}

/**
 * Take a project off this device for the Trash: its design, backups and list entry go, but its media stays so a
 * restore brings the photos and renders back. Nothing changes in the account (app/trash.ts does that).
 */
export async function removeProjectForTrash(id: string): Promise<void> {
  const handle = activeUserStorage;
  await removeProjectFrom(id, currentDatabases(), undefined, { keepMedia: true });
  if (!handle || handle.isCurrent()) emitProjectListChange();
}

/**
 * Put a project from the Trash back in the list and upload it. Refuses (false) when a project with its id is
 * already saved here. `thumb` is the card picture it had.
 */
export async function restoreProjectFromTrash(p: Project, thumb?: string): Promise<boolean> {
  const handle = activeUserStorage;
  const databases = currentDatabases();
  const scope = handle?.userId ?? 'legacy';
  let inserted = false;
  await withNewProjectLock(scope, p.id, async () => {
    await update(p.id, (existing) => {
      if (existing !== undefined) return existing;
      inserted = true;
      return p;
    }, databases.projects);
    if (!inserted) return;
    await writeIndexRecord(indexMeta(p, thumb), databases.meta);
  });
  if (!inserted) return false;
  if (!handle || handle.isCurrent()) emitProjectListChange();
  edition.cloud?.scheduleProjectUpload(p.id, handle?.userId);
  return true;
}

/**
 * Drop a project's media from this device, for a project emptied from the Trash. `onlyUploaded` keeps items that
 * never reached the account. With `cloud`, the account's copies go too.
 */
export async function removeProjectMedia(id: string, opts: { onlyUploaded?: boolean; cloud?: boolean } = {}): Promise<void> {
  const database = currentDatabases().media;
  const cloud = mediaCloud;
  for (const k of await keys(database)) {
    const m = await get<StoredMediaItem>(k, database);
    if (m && m.projectId === id && (!opts.onlyUploaded || m.uploaded)) await del(k, database);
  }
  if (opts.cloud && cloud) await cloud.removeProject(id);
}

async function removeProjectFrom(id: string, databases: StorageDatabases, guard?: StorageGuard, opts: { keepMedia?: boolean } = {}) {
  if (guard && !guard()) return;
  await del(id, databases.projects);
  if (guard && !guard()) return;
  await del(id, databases.autosave);
  if (guard && !guard()) return;
  await del(syncBaseKey(id), databases.meta);
  if (guard && !guard()) return;
  await update(
    'index',
    (list: ProjectMeta[] | undefined) => (list ?? []).filter((m) => m.id !== id),
    databases.meta,
  );
  if (guard && !guard()) return;
  if (opts.keepMedia) return;
  for (const k of await keys(databases.media)) {
    if (guard && !guard()) return;
    const m = await get<StoredMediaItem>(k, databases.media);
    if (guard && !guard()) return;
    if (m && m.projectId === id) await del(k, databases.media);
  }
}

// ------------------------------------------------------------------ autosave
// Every change is saved to the project library shortly after it's made (like a document in Google Docs),
// so the Home screen always shows the latest version and nothing is lost if the tab closes. Saves run one
// at a time; the 3D thumbnail is refreshed at most every THUMB_EVERY_MS. A rolling set of revision
// snapshots (every few minutes) is kept as a second safety net.
const SAVE_DELAY_MS = 1200;
const THUMB_EVERY_MS = 30_000;
let saveTimer: number | null = null;
let saving: Promise<void> | null = null;
let lastThumbAt = 0;
let lastThumbProject = '';
/** True when the project was saved since its thumbnail was last taken, so the card on Home would be out of date. */
let thumbStale = false;
let watching = false;

/** Take a fresh thumbnail of the open project and store it on its card, without saving the project again. */
async function refreshThumbnail(): Promise<void> {
  const handle = activeUserStorage;
  const indexDatabase = metaDB;
  const s = store.get();
  if (s.screen !== 'editor' || !thumbProvider) return;
  const meta = (await listProjectsFrom(indexDatabase)).find((m) => m.id === s.project.id);
  if (handle && !handle.isCurrent()) return;
  if (!meta) return;
  const thumb = await thumbProvider().catch(() => undefined);
  if (handle && !handle.isCurrent()) return;
  if (!thumb) return;
  await writeIndexRecord({ ...meta, thumb }, indexDatabase);
  if (handle && !handle.isCurrent()) return;
  emitProjectListChange();
  edition.cloud?.scheduleProjectUpload(meta.id, handle?.userId);
  thumbStale = false;
  lastThumbAt = Date.now();
  lastThumbProject = s.project.id;
}

function runSave(withThumb: boolean): Promise<void> {
  const s = store.get();
  if (s.screen !== 'editor' || !s.dirty) {
    // Nothing to save, but the last autosaves may have skipped the thumbnail: catch it up before leaving the editor.
    if (withThumb && thumbStale && s.screen === 'editor') {
      const job = (saving ?? Promise.resolve()).catch(() => undefined).then(refreshThumbnail).catch(() => undefined);
      saving = job.finally(() => {
        if (saving === job) saving = null;
      });
      return saving;
    }
    return saving ?? Promise.resolve();
  }
  const thumb = withThumb || lastThumbProject !== s.project.id || Date.now() - lastThumbAt > THUMB_EVERY_MS;
  const job = (saving ?? Promise.resolve())
    .catch(() => undefined)
    .then(async () => {
      const cur = store.get();
      if (cur.screen !== 'editor' || !cur.dirty) return;
      store.set({ saveState: 'saving' });
      try {
        await saveProject(cur.project, { thumb });
        if (thumb) {
          lastThumbAt = Date.now();
          lastThumbProject = cur.project.id;
          thumbStale = false;
        } else thumbStale = true;
        store.set({ saveState: 'idle' });
      } catch (e) {
        store.set({ saveState: 'error' });
        throw e;
      }
    });
  saving = job.finally(() => {
    if (saving === job) saving = null;
  });
  return saving;
}

function scheduleSave() {
  if (saveTimer) clearTimeout(saveTimer);
  saveTimer = window.setTimeout(() => {
    saveTimer = null;
    // Don't save half-way through a drag; the end of the gesture triggers another change.
    if (store.inTransaction()) return scheduleSave();
    runSave(false).catch((e) => store.toast('Autosave failed: ' + (e as Error).message, 'error'));
  }, SAVE_DELAY_MS);
}

/** Save pending changes right away (before leaving the editor, closing the tab, exporting...). */
export async function flushSave(): Promise<void> {
  if (saveTimer) {
    clearTimeout(saveTimer);
    saveTimer = null;
  }
  await runSave(true);
}

/** Open a project in the editor and keep it in the library straight away (new, imported, captured). */
export async function openAndKeep(p: Project): Promise<void> {
  store.loadProject(p);
  store.set({ dirty: true });
  await flushSave();
}

let autosaveTimer: number | null = null;
export function startAutosave() {
  if (!watching) {
    watching = true;
    let lastProject = store.get().project;
    store.subscribe(() => {
      const s = store.get();
      if (s.project !== lastProject) {
        lastProject = s.project;
        if (s.screen === 'editor' && s.dirty) scheduleSave();
      }
    });
    // Leaving the tab (switching apps, closing, reloading) saves immediately.
    document.addEventListener('visibilitychange', () => {
      if (document.visibilityState === 'hidden') void flushSave().catch(() => undefined);
    });
    window.addEventListener('pagehide', () => void flushSave().catch(() => undefined));
  }
  if (autosaveTimer) clearInterval(autosaveTimer);
  const minutes = Math.max(1, Math.min(60, store.get().config.autosaveMinutes || 5));
  autosaveTimer = window.setInterval(async () => {
    const s = store.get();
    if (s.screen !== 'editor' || !s.dirty) return;
    const handle = activeUserStorage;
    const database = autosaveDB;
    const revs = ((await get(s.project.id, database)) as { t: number; p: Project }[] | undefined) ?? [];
    if (handle && !handle.isCurrent()) return;
    revs.unshift({ t: Date.now(), p: s.project });
    await set(s.project.id, revs.slice(0, 3), database);
  }, minutes * 60 * 1000);
}

/** The rolling backups this browser keeps of a design (every few minutes while it's being edited), newest first. */
export async function listAutosaves(id: string): Promise<{ t: number; p: Project }[]> {
  const revs = ((await get(id, autosaveDB)) as { t: number; p: Project }[] | undefined) ?? [];
  return revs.filter((r) => r && typeof r.t === 'number' && r.p).map((r) => ({ t: r.t, p: migrate(r.p) }));
}

export async function latestAutosave(id: string): Promise<{ t: number; p: Project } | null> {
  const revs = ((await get(id, autosaveDB)) as { t: number; p: Project }[] | undefined) ?? [];
  return revs[0] ?? null;
}

// ------------------------------------------------------------------ media
/**
 * The signed-in account's cloud copy of project media (renders, videos, field photos), so they show on every
 * browser and computer the account signs in on. Set by cloud/session.ts while signed in; null otherwise.
 */
export interface MediaCloud {
  upload(item: MediaItem): Promise<void>;
  /** Ids of the project's media in the cloud. */
  list(projectId: string): Promise<string[]>;
  download(projectId: string, id: string): Promise<MediaItem | null>;
  remove(projectId: string, id: string): Promise<void>;
  removeProject(projectId: string): Promise<void>;
}
let mediaCloud: MediaCloud | null = null;
export function setMediaCloud(cloud: MediaCloud | null) {
  mediaCloud = cloud;
}

/** Upload in the background; the local copy is already saved, and a failed upload is retried by syncMedia. */
function uploadMediaInBackground(item: MediaItem, database: Store) {
  const cloud = mediaCloud;
  if (!cloud) return;
  void cloud.upload(item).then(async () => {
    const stored = await get<StoredMediaItem>(item.id, database);
    if (stored) await set(item.id, { ...stored, uploaded: true }, database);
  }).catch(() => undefined);
}

export async function addMedia(kind: 'photo' | 'video', blob: Blob, name: string, size?: { w: number; h: number }): Promise<MediaItem> {
  const m: MediaItem = { id: uid('md'), projectId: store.get().project.id, kind, name, created: Date.now(), blob, width: size?.w, height: size?.h };
  await saveMediaItem(m);
  uploadMediaInBackground(m, mediaDB);
  return m;
}

/** Attach one stable, project-owned media item to the selected account's database. */
export async function attachProjectMedia(
  projectId: string,
  attachment: ProjectMediaAttachment,
  name: string,
  signal?: AbortSignal,
): Promise<void> {
  if (activeUserStorage) return attachMediaForStorage(activeUserStorage, projectId, attachment, name, signal);
  await saveMediaItem(mediaItemFromAttachment(projectId, attachment, name));
}

/** Stable IDs make a repeated import of the same field visit safe. */
export async function attachFieldMedia(projectId: string, photo: { id: string; blob: Blob; created: number }, name: string) {
  const mediaId = `field-photo-${projectId}-${photo.id}`;
  return attachProjectMedia(projectId, {
    id: photo.id,
    mediaId,
    kind: 'photo',
    blob: photo.blob,
    created: photo.created,
  }, name);
}

function mediaItemFromAttachment(projectId: string, attachment: ProjectMediaAttachment, name: string): MediaItem {
  const id = attachment.mediaId ?? `project-media-${projectId}-${attachment.id}`;
  if (!/^[A-Za-z0-9._-]+$/.test(projectId) || !/^[A-Za-z0-9._-]+$/.test(attachment.id)) {
    throw new Error('The project media id is not safe.');
  }
  if (!/^[A-Za-z0-9._-]+$/.test(id)) throw new Error('The media attachment id is not safe.');
  if (attachment.mediaId && ![
    `field-photo-${projectId}-`,
    `field-asset-${projectId}-`,
    `project-media-${projectId}-`,
  ].some((prefix) => id.startsWith(prefix))) {
    throw new Error('The media attachment id does not belong to this project.');
  }
  return {
    id,
    projectId,
    kind: attachment.kind,
    name,
    blob: new Blob([attachment.blob], { type: projectMediaMimeType(name, attachment.blob.type, attachment.kind) }),
    created: attachment.created,
    width: attachment.width,
    height: attachment.height,
  };
}

async function attachMediaForStorage(
  handle: UserStorage,
  projectId: string,
  attachment: ProjectMediaAttachment,
  name: string,
  signal?: AbortSignal,
) {
  if (!handle.isCurrent() || signal?.aborted) abortStorageOperation();
  const media = mediaItemFromAttachment(projectId, attachment, name);
  const item = {
    id: media.id,
    projectId: media.projectId,
    kind: media.kind,
    name: media.name,
    created: media.created,
    width: media.width,
    height: media.height,
    blob: media.blob,
  };
  await set(item.id, item, handle.databases.media);
  if (!handle.isCurrent() || signal?.aborted) abortStorageOperation();
  uploadMediaInBackground(item, handle.databases.media);
}

function attachFieldMediaForStorage(
  handle: UserStorage,
  projectId: string,
  photo: { id: string; blob: Blob; created: number },
  name: string,
  signal?: AbortSignal,
) {
  return attachMediaForStorage(handle, projectId, {
    id: photo.id,
    mediaId: `field-photo-${projectId}-${photo.id}`,
    kind: 'photo',
    blob: photo.blob,
    created: photo.created,
  }, name, signal);
}

async function replaceFieldVisitProjectForStorage(
  handle: UserStorage,
  next: Project,
  expectedModified: number,
  signal?: AbortSignal,
): Promise<boolean> {
  if (!handle.isCurrent() || signal?.aborted) abortStorageOperation();
  let written = false;
  await handle.databases.projects('readwrite', (objectStore) => new Promise<void>((resolve, reject) => {
    const transaction = objectStore.transaction;
    transaction.oncomplete = () => resolve();
    transaction.onabort = transaction.onerror = () => reject(transaction.error ?? new Error('Could not save the Field update'));
    const request = objectStore.get(next.id);
    request.onsuccess = () => {
      const current = request.result as Project | undefined;
      if (!current || current.modified !== expectedModified || !handle.isCurrent() || signal?.aborted) return;
      objectStore.put(next, next.id);
      written = true;
    };
    request.onerror = () => reject(request.error ?? new Error('Could not read the project for the Field update'));
  }));
  if (!written) return false;
  if (!handle.isCurrent() || signal?.aborted) abortStorageOperation();
  const list = ((await get('index', handle.databases.meta)) as ProjectMeta[] | undefined) ?? [];
  await writeIndexRecord(indexMeta(next, list.find((m) => m.id === next.id)?.thumb), handle.databases.meta);
  if (!handle.isCurrent()) return true;
  emitProjectListChange();
  edition.cloud?.scheduleProjectUpload(next.id, handle.userId);
  return true;
}

async function updateFieldVisitMediaReferenceForStorage(
  handle: UserStorage,
  projectId: string,
  reference: Pick<NonNullable<Project['fieldVisit']>, 'assetIds' | 'photoIds'>,
  signal?: AbortSignal,
) {
  if (!handle.isCurrent() || signal?.aborted) abortStorageOperation();
  let updated: Project | null = null;
  await handle.databases.projects('readwrite', (objectStore) => new Promise<void>((resolve, reject) => {
    const transaction = objectStore.transaction;
    transaction.oncomplete = () => resolve();
    transaction.onabort = transaction.onerror = () => reject(transaction.error ?? new Error('Could not update Field media reference'));
    const request = objectStore.get(projectId);
    request.onsuccess = () => {
      const current = request.result as Project | undefined;
      if (!current?.fieldVisit || !handle.isCurrent() || signal?.aborted) return;
      updated = {
        ...current,
        modified: Math.max(Date.now(), current.modified + 0.001),
        fieldVisit: {
          ...current.fieldVisit,
          assetIds: [...new Set(reference.assetIds ?? [])],
          photoIds: [...new Set(reference.photoIds ?? [])],
        },
      };
      objectStore.put(updated, projectId);
    };
    request.onerror = () => reject(request.error ?? new Error('Could not read project for Field media update'));
  }));
  if (!handle.isCurrent() || signal?.aborted) abortStorageOperation();
  if (!updated) return;
  await writeIndexRecord(indexMeta(updated), handle.databases.meta);
  if (!handle.isCurrent() || signal?.aborted) abortStorageOperation();
  const open = store.get();
  if (open.project.id === projectId && open.project.fieldVisit) {
    store.set({ project: {
      ...open.project,
      fieldVisit: {
        ...open.project.fieldVisit,
        assetIds: [...(reference.assetIds ?? [])],
        photoIds: [...(reference.photoIds ?? [])],
      },
    } });
  }
  emitProjectListChange();
  edition.cloud?.scheduleProjectUpload(projectId, handle.userId);
}

async function listMediaFrom(projectId: string, database: Store): Promise<MediaItem[]> {
  const out: MediaItem[] = [];
  for (const k of await keys(database)) {
    const m = await get<StoredMediaItem>(k, database);
    if (m?.projectId !== projectId) continue;
    if ('blob' in m) out.push(m);
    else {
      const { bytes, mime, ...item } = m;
      out.push({ ...item, blob: new Blob([bytes], { type: projectMediaMimeType(item.name, mime, item.kind) }) });
    }
  }
  return out.sort((a, b) => b.created - a.created);
}

export async function listMedia(projectId = store.get().project.id): Promise<MediaItem[]> {
  return listMediaFrom(projectId, mediaDB);
}

/**
 * Bring this project's media in line with the account's cloud copy: download what another device added, upload
 * what never made it up, and drop local items that were uploaded and since deleted elsewhere. Returns whether the
 * local list changed. Offline, signed out or on any cloud error it changes nothing.
 */
export async function syncMedia(projectId = store.get().project.id): Promise<boolean> {
  const cloud = mediaCloud;
  const database = mediaDB;
  if (!cloud || (typeof navigator !== 'undefined' && !navigator.onLine)) return false;
  const current = () => cloud === mediaCloud && database === mediaDB;
  try {
    const remote = new Set(await cloud.list(projectId));
    if (!current()) return false;
    const local = await listMediaFrom(projectId, database);
    let changed = false;
    for (const m of local) {
      if (remote.has(m.id)) {
        if (!m.uploaded) await set(m.id, { ...(await get<StoredMediaItem>(m.id, database)), uploaded: true }, database);
      } else if (m.uploaded) {
        await del(m.id, database);
        changed = true;
      } else {
        uploadMediaInBackground(m, database);
      }
    }
    const have = new Set(local.map((m) => m.id));
    for (const id of remote) {
      if (have.has(id)) continue;
      const m = await cloud.download(projectId, id);
      if (!current()) return changed;
      if (!m) continue;
      await saveMediaItem({ ...m, projectId, uploaded: true }, database);
      changed = true;
    }
    return changed;
  } catch {
    return false;
  }
}

export async function deleteMedia(id: string) {
  const database = mediaDB;
  const item = await get<StoredMediaItem>(id, database);
  await del(id, database);
  if (item && mediaCloud) await mediaCloud.remove(item.projectId, id).catch(() => undefined);
}

// ------------------------------------------------------------------ files
export function projectMediaMimeType(name: string, supplied = '', kind?: ProjectMediaKind): string {
  if (supplied && supplied !== 'application/octet-stream') return supplied;
  const ext = name.toLowerCase().split('.').pop();
  if (ext === 'png') return 'image/png';
  if (ext === 'webp') return 'image/webp';
  if (ext === 'jpg' || ext === 'jpeg') return 'image/jpeg';
  if (ext === 'm4a') return 'audio/mp4';
  if (ext === 'webm') return kind === 'video' || supplied.includes('video/') ? 'video/webm' : 'audio/webm';
  if (ext === 'mp3') return 'audio/mpeg';
  if (ext === 'wav') return 'audio/wav';
  if (ext === 'mp4') return 'video/mp4';
  return supplied || 'application/octet-stream';
}

export function downloadBlob(blob: Blob, filename: string) {
  if (isTauri()) {
    void saveBlobNative(blob, filename)
      .then((savedPath) => {
        if (savedPath) store.toast(`Saved ${filename}`, 'success');
      })
      .catch((e: unknown) => {
        store.toast('Could not save file: ' + (e instanceof Error ? e.message : String(e)), 'error');
      });
    return;
  }
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = filename;
  document.body.appendChild(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 5000);
}

export function safeName(s: string) {
  return (s || 'project').replace(/[^a-z0-9\- _]+/gi, '').trim().replace(/\s+/g, '-') || 'project';
}

/** Saves the design as "<name>.landscapelogics", the file Landscape Logics for Mac opens; the Save dialog also
 *  offers .landscapelogics.json. Either way the JSON is the shared format (see interop.ts). */
export function exportProjectFile(p: Project = store.get().project) {
  const blob = new Blob([projectFileText(p)], { type: 'application/json' });
  downloadBlob(blob, `${safeName(p.name)}.landscapelogics`);
}

export function pickFile(accept: string): Promise<File | null> {
  return new Promise((resolve) => {
    const input = document.createElement('input');
    input.type = 'file';
    input.accept = accept;
    input.onchange = () => resolve(input.files?.[0] ?? null);
    input.oncancel = () => resolve(null);
    input.click();
  });
}


export async function importProjectFile(): Promise<Project | null> {
  try {
    let text: string;
    if (isTauri()) {
      const picked = await openProjectTextNative();
      if (!picked) return null;
      text = picked.text;
    } else {
      const f = await pickFile('.json,.landscapelogics,.gwnative,application/json');
      if (!f) return null;
      text = await f.text();
    }
    return parseProjectText(text);
  } catch (e) {
    store.toast('Could not open that file: ' + (e as Error).message, 'error');
    return null;
  }
}

export function readFileAsDataURL(f: Blob): Promise<string> {
  return new Promise((res, rej) => {
    const r = new FileReader();
    r.onload = () => res(r.result as string);
    r.onerror = rej;
    r.readAsDataURL(f);
  });
}
