// Local persistence (IndexedDB): projects, autosave revisions, and project media.
// Each signed-in account gets its own set of databases (useUserStorage); projects and clients are also
// synced to that account in the cloud (src/cloud/sync.ts), with these databases as the fast offline copy.
import { createStore, get, set, del, keys } from 'idb-keyval';
import type { Project } from '../model/types';
import type { ActivityEntry, ClientRecord, OptionTier, ProjectCrm, ProjectStatus } from '../crm/types';
import { defaultProjectCrm, stageMeta } from '../crm/types';
import { syncClientFromProject } from '../crm/clients';
import { store } from './store';
import { uid } from '../lib/random';
import { isTauri, openProjectTextNative, saveBlobNative } from '@landscapelogics/platform';
import { projectFileText } from './interop';
import { metaFromProject, type ProjectMeta } from './projectMeta';
import { migrate, parseProjectText } from './projectFile';

export { migrate, parseProjectText };
import { edition } from '@landscapelogics/edition';
import { listClients, putClientLocal, removeClientLocal, useClientStorage, legacyClientsDB, clientsStore } from '../crm/clients';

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

/** Point all local storage at one account's own databases (separate per user on a shared computer). */
export function useUserStorage(userId: string) {
  const ns = (name: string) => `${name}-${userId}`;
  projectsDB = createStore(ns('groundwork-projects'), 'projects');
  metaDB = createStore(ns('groundwork-meta'), 'meta');
  mediaDB = createStore(ns('groundwork-media'), 'media');
  autosaveDB = createStore(ns('groundwork-autosave'), 'autosave');
  useClientStorage(userId);
}

const LEGACY_MOVED = 'groundwork.legacyDataMovedTo';
/**
 * Move projects saved before sign-in existed (the shared, un-namespaced databases) into the first account
 * that signs in on this browser. Runs once per browser; later accounts start empty.
 */
export async function adoptLegacyData(userId: string): Promise<number> {
  if (localStorage.getItem(LEGACY_MOVED)) return 0;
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
  await copyAll(legacy.projects, projectsDB);
  await copyAll(legacy.autosave, autosaveDB);
  await copyAll(legacy.media, mediaDB);
  await copyAll(legacyClientsDB, clientsStore());
  const oldIndex = ((await get('index', legacy.meta)) as ProjectMeta[] | undefined) ?? [];
  const newIndex = ((await get('index', metaDB)) as ProjectMeta[] | undefined) ?? [];
  const merged = [...newIndex, ...oldIndex.filter((m) => !newIndex.some((n) => n.id === m.id))];
  await set('index', merged, metaDB);
  localStorage.setItem(LEGACY_MOVED, userId);
  return moved;
}

/** The local side of cloud sync: reads and writes that don't trigger another upload. */
/** This device's project and client storage, as the cloud sync (where there is one) reads and writes it. */
export interface LocalStore {
  listProjects(): Promise<ProjectMeta[]>;
  getProject(id: string): Promise<Project | null>;
  /** Write a downloaded project locally without scheduling another upload. */
  putProject(p: Project, meta: ProjectMeta): Promise<void>;
  removeProject(id: string): Promise<void>;
  listClients(): Promise<ClientRecord[]>;
  putClient(c: ClientRecord): Promise<void>;
  removeClient(id: string): Promise<void>;
}

export const localStore: LocalStore = {
  listProjects: () => listProjects(),
  getProject: (id) => get(id, projectsDB) as Promise<Project | null>,
  putProject: async (p, meta) => {
    await set(p.id, p, projectsDB);
    await writeIndex(meta, { upload: false });
  },
  removeProject: (id) => deleteProject(id, { cloud: false }),
  listClients: () => listClients(),
  putClient: (c) => putClientLocal(c),
  removeClient: (id) => removeClientLocal(id),
};

export type { ProjectMeta } from './projectMeta';

export interface MediaItem {
  id: string;
  projectId: string;
  kind: 'photo' | 'video';
  name: string;
  created: number;
  blob: Blob;
  width?: number;
  height?: number;
}

type StoredMediaItem = MediaItem | (Omit<MediaItem, 'blob'> & { bytes: ArrayBuffer; mime: string });

async function saveMediaItem({ blob, ...item }: MediaItem) {
  await set(item.id, { ...item, bytes: await blob.arrayBuffer(), mime: blob.type }, mediaDB);
}

export async function listProjects(): Promise<ProjectMeta[]> {
  const list = ((await get('index', metaDB)) as ProjectMeta[] | undefined) ?? [];
  return list.sort((a, b) => b.modified - a.modified);
}

/** Every change to a saved project ends here, so this is also where its cloud upload is scheduled. */
async function writeIndex(meta: ProjectMeta, opts: { upload?: boolean } = {}) {
  const list = ((await get('index', metaDB)) as ProjectMeta[] | undefined) ?? [];
  const i = list.findIndex((m) => m.id === meta.id);
  if (i >= 0) list[i] = { ...list[i], ...meta };
  else list.push(meta);
  await set('index', list, metaDB);
  if (opts.upload !== false) edition.cloud?.scheduleProjectUpload(meta.id);
}

let thumbProvider: (() => Promise<string | undefined>) | null = null;
export function setThumbnailProvider(fn: () => Promise<string | undefined>) {
  thumbProvider = fn;
}

export async function saveProject(p: Project = store.get().project, opts: { thumb?: boolean } = {}): Promise<void> {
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
  await set(copy.id, copy, projectsDB);
  let thumb: string | undefined;
  if (opts.thumb !== false && thumbProvider) {
    try {
      thumb = await thumbProvider();
    } catch {
      thumb = undefined;
    }
  }
  await writeIndex(metaFromProject(copy, thumb));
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
  const meta = metaFromProject(updated);
  await writeIndex(meta);
  return meta;
}

/**
 * Keep a project that isn't open in the editor (Field visit imports). Refuses to overwrite a saved project,
 * and leaves the client directory alone (the import copies the client link instead of re-syncing details).
 */
export async function saveNewProject(p: Project): Promise<void> {
  if (await get(p.id, projectsDB)) throw new Error(`A project with id ${p.id} already exists`);
  await set(p.id, p, projectsDB);
  await writeIndex(metaFromProject(p));
}

/** Add one activity to a saved project's CRM log unless an entry with that id is there; nothing else changes. */
export async function addProjectActivityOnce(id: string, entry: ActivityEntry): Promise<void> {
  const existing = (await get(id, projectsDB)) as Project | undefined;
  if (!existing || existing.crm?.activities?.some((a) => a.id === entry.id)) return;
  const crm: ProjectCrm = { ...defaultProjectCrm(existing.id), ...(existing.crm ?? {}) };
  crm.activities = [entry, ...(crm.activities ?? [])];
  const updated: Project = { ...existing, crm, modified: Date.now() };
  await set(id, updated, projectsDB);
  const list = ((await get('index', metaDB)) as ProjectMeta[] | undefined) ?? [];
  await writeIndex(metaFromProject(updated, list.find((m) => m.id === id)?.thumb));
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
  const baseCrm = defaultProjectCrm(copy.id);
  copy.crm = {
    ...baseCrm,
    ...(src.crm ?? {}),
    quoteNumber: baseCrm.quoteNumber,
    optionTier: opts.optionTier ?? '',
    optionLabel: opts.optionLabel ?? '',
    activities: [
      { id: uid('act'), date: now, kind: 'note', text: `Created design option from "${src.name}"` },
    ],
  };
  await set(copy.id, copy, projectsDB);
  const existingList = ((await get('index', metaDB)) as ProjectMeta[] | undefined) ?? [];
  const srcThumb = existingList.find((m) => m.id === sourceId)?.thumb;
  await writeIndex(metaFromProject(copy, srcThumb));
  return copy;
}

/** Rename a saved project from the Home screen. */
export async function renameProject(id: string, name: string): Promise<void> {
  const p = await loadProject(id);
  const clean = name.trim();
  if (!p || !clean || clean === p.name) return;
  const updated: Project = { ...p, name: clean, modified: Date.now() };
  await set(id, updated, projectsDB);
  await writeIndex({ ...metaFromProject(updated), modified: updated.modified });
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
  copy.crm = { ...defaultProjectCrm(copy.id), ...(src.crm ?? {}), quoteNumber: defaultProjectCrm(copy.id).quoteNumber, activities: [] };
  await set(copy.id, copy, projectsDB);
  const list = ((await get('index', metaDB)) as ProjectMeta[] | undefined) ?? [];
  await writeIndex(metaFromProject(copy, list.find((m) => m.id === id)?.thumb));
  return copy.id;
}

/** Download a saved project as a .gwnative file without opening it. */
export async function exportSavedProject(id: string): Promise<void> {
  const p = await loadProject(id);
  if (p) exportProjectFile(p);
}

export async function loadProject(id: string): Promise<Project | null> {
  const p = (await get(id, projectsDB)) as Project | undefined;
  return p ? migrate(p) : null;
}

export async function deleteProject(id: string, opts: { cloud?: boolean } = {}) {
  if (opts.cloud !== false) void edition.cloud?.deleteCloudProject(id);
  await del(id, projectsDB);
  await del(id, autosaveDB);
  const list = ((await get('index', metaDB)) as ProjectMeta[] | undefined) ?? [];
  await set(
    'index',
    list.filter((m) => m.id !== id),
    metaDB,
  );
  for (const k of await keys(mediaDB)) {
    const m = await get<StoredMediaItem>(k, mediaDB);
    if (m && m.projectId === id) await del(k, mediaDB);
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
  const s = store.get();
  if (s.screen !== 'editor' || !thumbProvider) return;
  const meta = (await listProjects()).find((m) => m.id === s.project.id);
  if (!meta) return;
  const thumb = await thumbProvider().catch(() => undefined);
  if (!thumb) return;
  await writeIndex({ ...meta, thumb });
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
    const revs = ((await get(s.project.id, autosaveDB)) as { t: number; p: Project }[] | undefined) ?? [];
    revs.unshift({ t: Date.now(), p: s.project });
    await set(s.project.id, revs.slice(0, 3), autosaveDB);
  }, minutes * 60 * 1000);
}

export async function latestAutosave(id: string): Promise<{ t: number; p: Project } | null> {
  const revs = ((await get(id, autosaveDB)) as { t: number; p: Project }[] | undefined) ?? [];
  return revs[0] ?? null;
}

// ------------------------------------------------------------------ media
export async function addMedia(kind: 'photo' | 'video', blob: Blob, name: string, size?: { w: number; h: number }): Promise<MediaItem> {
  const m: MediaItem = { id: uid('md'), projectId: store.get().project.id, kind, name, created: Date.now(), blob, width: size?.w, height: size?.h };
  await saveMediaItem(m);
  return m;
}

/** Stable IDs make a repeated import of the same field visit safe. */
export async function attachFieldMedia(projectId: string, photo: { id: string; blob: Blob; created: number }, name: string) {
  const media: MediaItem = { id: `field-photo-${projectId}-${photo.id}`, projectId, kind: 'photo', name, blob: photo.blob, created: photo.created };
  await saveMediaItem(media);
}

export async function listMedia(projectId = store.get().project.id): Promise<MediaItem[]> {
  const out: MediaItem[] = [];
  for (const k of await keys(mediaDB)) {
    const m = await get<StoredMediaItem>(k, mediaDB);
    if (m?.projectId !== projectId) continue;
    if ('blob' in m) out.push(m);
    else {
      const { bytes, mime, ...item } = m;
      out.push({ ...item, blob: new Blob([bytes], { type: mime }) });
    }
  }
  return out.sort((a, b) => b.created - a.created);
}

export async function deleteMedia(id: string) {
  await del(id, mediaDB);
}

// ------------------------------------------------------------------ files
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

/** Saves the design as "<name>.gwnative", the file Landscape Logics for Mac opens; the Save dialog also
 *  offers .groundwork.json. Either way the JSON is the shared format (see interop.ts). */
export function exportProjectFile(p: Project = store.get().project) {
  const blob = new Blob([projectFileText(p)], { type: 'application/json' });
  downloadBlob(blob, `${safeName(p.name)}.gwnative`);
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
      const f = await pickFile('.json,.groundwork.json,.gwnative,application/json');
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
