// The Trash: deleting a project or client moves it here for 30 days, where it can be restored or deleted for good.
// Anything older than 30 days is emptied automatically.
//
// This device keeps its own copy of what it trashed (IndexedDB, one database per account): the whole design and
// its list entry, or the client record. A project's media stays in the media database meanwhile, so a restore
// brings it back. While signed in, the account keeps a copy too (cloud/trashSync.ts), so the item shows in the
// Trash on every device and can be restored on any of them:
//   - a project is deleted in the account the usual way (a tombstone, which every app and older version
//     understands), but its newest design chunks and media stay until it's emptied (cloud/sync.ts);
//   - a client is deleted the usual way too, and the trash document holds its record.
// A restore saves the item again with a new timestamp, which is newer than the delete everywhere.
import { createStore, del, get, keys, set } from 'idb-keyval';
import { edition } from '@landscapelogics/edition';
import type { Project } from '../model/types';
import type { ClientRecord } from '../crm/types';
import type { ProjectMeta } from './projectMeta';
import {
  listProjects,
  readProjectForTrash,
  removeProjectForTrash,
  removeProjectMedia,
  restoreProjectFromTrash,
  storageAccountId,
} from './persistence';
import { deleteClient, getClient, listClients, restoreClient } from '../crm/clients';

import { mergeTrashItems, TRASH_MS, trashKey, type CloudTrashRecord, type TrashItem, type TrashKind } from './trashModel';

export { TRASH_DAYS, TRASH_MS, trashDaysLeft, trashKey } from './trashModel';
export type { CloudTrashRecord, TrashItem, TrashKind } from './trashModel';

/** What this device keeps for an item it trashed. */
export interface LocalTrashEntry {
  key: string;
  kind: TrashKind;
  itemId: string;
  name: string;
  /** A second line for the Trash list: the client and address, or the client's email or phone. */
  detail: string;
  trashedAt: number;
  project?: Project;
  meta?: ProjectMeta;
  client?: ClientRecord;
  /** The delete reached the account (the project's tombstone was written). */
  tombstoned: boolean;
  /** The account's trash document was written, or isn't needed. */
  synced: boolean;
}

/** The account's trash documents, as cloud/trashSync.ts reads and writes them. */
export interface TrashCloud {
  uid: string;
  put(r: CloudTrashRecord): Promise<void>;
  remove(key: string): Promise<void>;
  /** `authoritative` is true when the list came from the server with nothing of ours still pending. */
  subscribe(onChange: (records: CloudTrashRecord[], authoritative: boolean) => void): () => void;
}

// ------------------------------------------------------------------ local store
const stores = new Map<string, ReturnType<typeof createStore>>();
function trashDB() {
  const account = storageAccountId();
  const name = account ? `groundwork-trash-${account}` : 'groundwork-trash';
  let s = stores.get(name);
  if (!s) {
    s = createStore(name, 'trash');
    stores.set(name, s);
  }
  return s;
}

async function localEntries(): Promise<LocalTrashEntry[]> {
  const database = trashDB();
  const out: LocalTrashEntry[] = [];
  for (const k of await keys(database)) {
    const e = await get<LocalTrashEntry>(k, database);
    if (e && e.key === k) out.push(e);
  }
  return out;
}

async function patchEntry(key: string, patch: Partial<LocalTrashEntry>) {
  const database = trashDB();
  const e = await get<LocalTrashEntry>(key, database);
  if (e) await set(key, { ...e, ...patch }, database);
}

// ------------------------------------------------------------------ change listeners
const listeners = new Set<() => void>();
export function onTrashChange(listener: () => void): () => void {
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
  };
}
function emit() {
  listeners.forEach((l) => l());
}

// ------------------------------------------------------------------ the account's copy
let cloud: TrashCloud | null = null;
let stopCloud: (() => void) | null = null;
let cloudRecords = new Map<string, CloudTrashRecord>();
let cloudSeen = false;
let reconciling: Promise<void> | null = null;
let reconcileAgain = false;
/** Items whose account copy this session already tried to write, so a refused write isn't repeated endlessly. */
const retried = new Set<string>();

/** Start (signed in) or stop (signed out) following the account's Trash. Set by cloud/session.ts. */
export function setTrashCloud(next: TrashCloud | null) {
  stopCloud?.();
  stopCloud = null;
  cloud = next;
  cloudRecords = new Map();
  cloudSeen = false;
  retried.clear();
  emit();
  if (!next) return;
  stopCloud = next.subscribe((records, authoritative) => {
    if (cloud !== next) return;
    cloudRecords = new Map(records.map((r) => [trashKey(r.kind, r.itemId), r]));
    emit();
    if (!authoritative) return;
    const first = !cloudSeen;
    cloudSeen = true;
    void reconcile(next).then(() => {
      if (first && cloud === next) return purgeExpiredTrash();
    }).catch(() => undefined);
  });
}

/**
 * Bring this device's copy in line with the account's: drop what was restored or emptied on another device, and
 * send the account anything trashed here that never reached it.
 */
function reconcile(target: TrashCloud): Promise<void> {
  if (reconciling) {
    reconcileAgain = true;
    return reconciling;
  }
  const run = async () => {
    do {
      reconcileAgain = false;
      if (cloud !== target) return;
      const liveProjects = new Set((await listProjects()).map((m) => m.id));
      const liveClients = new Set((await listClients()).map((c) => c.id));
      let changed = false;
      for (const e of await localEntries()) {
        if (cloud !== target) return;
        const live = e.kind === 'project' ? liveProjects.has(e.itemId) : liveClients.has(e.itemId);
        if (live) {
          // Restored on another device (or saved again there), and back on this one.
          await del(e.key, trashDB());
          changed = true;
        } else if (e.synced && !cloudRecords.has(e.key)) {
          // Restored or emptied on another device. If it comes back, its media downloads again when it's opened.
          await del(e.key, trashDB());
          if (e.kind === 'project') await removeProjectMedia(e.itemId, { onlyUploaded: true }).catch(() => undefined);
          changed = true;
        } else if (!e.synced && !retried.has(e.key)) {
          retried.add(e.key);
          await sendToAccount(e).catch(() => undefined);
        }
      }
      if (changed) emit();
    } while (reconcileAgain && cloud === target);
  };
  reconciling = run().finally(() => {
    reconciling = null;
  });
  return reconciling;
}

/** Delete the item in the account and write its trash document. Safe to repeat. */
async function sendToAccount(e: LocalTrashEntry): Promise<void> {
  const target = cloud;
  const accountId = storageAccountId() ?? undefined;
  if (e.kind === 'project') {
    const c = edition.cloud;
    if (!c || !e.project || !e.meta) return;
    if (!c.trashCloudProject) {
      // An edition without the account Trash: an ordinary delete, restorable on this device only.
      if (!e.tombstoned) await c.deleteCloudProject(e.itemId, accountId);
      await patchEntry(e.key, { tombstoned: true, synced: true });
      return;
    }
    const kept = await c.trashCloudProject(e.itemId, e.project, e.meta, accountId);
    if (kept === null) return;
    await patchEntry(e.key, { tombstoned: true });
    if (kept === 'none' || !target) {
      if (kept === 'none') await patchEntry(e.key, { synced: true });
      return;
    }
    await target.put({ kind: 'project', itemId: e.itemId, name: e.name, detail: e.detail, trashedAt: e.trashedAt, ...kept });
    await patchEntry(e.key, { synced: true });
  } else {
    if (!e.client || !target) return;
    await target.put({ kind: 'client', itemId: e.itemId, name: e.name, detail: e.detail, trashedAt: e.trashedAt, rec: e.client });
    await patchEntry(e.key, { synced: true });
  }
  if (target === cloud) emit();
}

// ------------------------------------------------------------------ actions
function projectDetail(meta: ProjectMeta): string {
  return [meta.client, meta.address].filter(Boolean).join(' · ');
}

/**
 * Move a saved project to the Trash: it leaves the project list here at once and, while signed in, on every
 * device. Returns false when there's no such project.
 */
export async function trashProject(id: string): Promise<boolean> {
  const found = await readProjectForTrash(id);
  if (!found) return false;
  const { project, meta } = found;
  const entry: LocalTrashEntry = {
    key: trashKey('project', id),
    kind: 'project',
    itemId: id,
    name: meta.name || project.name || 'Untitled',
    detail: projectDetail(meta),
    trashedAt: Date.now(),
    project,
    meta,
    tombstoned: !edition.cloud,
    synced: !edition.cloud,
  };
  await set(entry.key, entry, trashDB());
  await removeProjectForTrash(id);
  emit();
  void sendToAccount(entry).catch(() => undefined);
  return true;
}

/**
 * Move a client to the Trash. The caller turns off the client's homeowner link first (it can't be reached once
 * the client is gone). Saved projects stay as they are.
 */
export async function trashClient(id: string): Promise<boolean> {
  const client = await getClient(id);
  if (!client) return false;
  const entry: LocalTrashEntry = {
    key: trashKey('client', id),
    kind: 'client',
    itemId: id,
    name: client.name || 'Unnamed client',
    detail: client.email || client.phone || client.address || '',
    trashedAt: Date.now(),
    client,
    tombstoned: true,
    synced: !cloud,
  };
  await set(entry.key, entry, trashDB());
  await deleteClient(id);
  emit();
  void sendToAccount(entry).catch(() => undefined);
  return true;
}

/** Everything in the Trash, newest first: this device's and the account's, without items that are back in use. */
export async function listTrash(): Promise<TrashItem[]> {
  const liveProjects = new Set((await listProjects()).map((m) => m.id));
  const liveClients = new Set((await listClients()).map((c) => c.id));
  const local = (await localEntries()).map((e) => ({ key: e.key, kind: e.kind, itemId: e.itemId, name: e.name, detail: e.detail, trashedAt: e.trashedAt, thumb: e.meta?.thumb }));
  const remote = [...cloudRecords].map(([key, r]) => ({ key, kind: r.kind, itemId: r.itemId, name: r.name, detail: r.detail, trashedAt: r.trashedAt }));
  return mergeTrashItems(local, remote, { projects: liveProjects, clients: liveClients });
}

/** Put an item from the Trash back. Throws with a message for people when it can't. */
export async function restoreTrashItem(key: string): Promise<void> {
  const local = await get<LocalTrashEntry>(key, trashDB());
  const remote = cloudRecords.get(key);
  const kind = local?.kind ?? remote?.kind;
  const itemId = local?.itemId ?? remote?.itemId;
  if (!kind || !itemId) throw new Error('That item is no longer in the Trash.');
  const target = cloud;
  if (kind === 'project') {
    let project = local?.project ?? null;
    if (!project && remote?.kind === 'project') {
      project = await edition.cloud?.downloadTrashedProject?.(itemId, { version: remote.version, chunks: remote.chunks }, storageAccountId() ?? undefined) ?? null;
    }
    if (!project) throw new Error('Couldn’t get this project back. Check your connection and try again.');
    const live = (await listProjects()).some((m) => m.id === itemId);
    if (!live) {
      const restored: Project = { ...project, modified: Math.max(Date.now(), project.modified + 1) };
      await restoreProjectFromTrash(restored, local?.meta?.thumb);
    }
  } else {
    const rec = local?.client ?? (remote?.kind === 'client' ? remote.rec : null);
    if (!rec) throw new Error('Couldn’t get this client back.');
    await restoreClient(rec);
  }
  await del(key, trashDB());
  if (target) {
    cloudRecords.delete(key);
    await target.remove(key).catch(() => undefined);
  }
  emit();
}

/** Delete an item in the Trash for good: here, and its kept design and media in the account. */
export async function deleteTrashItemForever(key: string): Promise<void> {
  const local = await get<LocalTrashEntry>(key, trashDB());
  const remote = cloudRecords.get(key);
  const kind = local?.kind ?? remote?.kind;
  const itemId = local?.itemId ?? remote?.itemId;
  if (!kind || !itemId) return;
  const target = cloud;
  if (kind === 'project') {
    const live = (await listProjects()).some((m) => m.id === itemId);
    if (!live) {
      const c = edition.cloud;
      // Only once the account confirms the project is still deleted there do its design and media go.
      const purged = c?.purgeCloudProject ? await c.purgeCloudProject(itemId, storageAccountId() ?? undefined) : !c;
      await removeProjectMedia(itemId, { cloud: purged });
    }
  }
  await del(key, trashDB());
  if (target) {
    cloudRecords.delete(key);
    await target.remove(key);
  }
  emit();
}

/** Delete everything in the Trash for good. */
export async function emptyTrash(): Promise<void> {
  for (const item of await listTrash()) await deleteTrashItemForever(item.key);
}

let purging: Promise<void> | null = null;
/** Empty what's been in the Trash longer than 30 days. Runs when the account's Trash first loads and on Home. */
export function purgeExpiredTrash(now = Date.now()): Promise<void> {
  if (purging) return purging;
  purging = (async () => {
    for (const item of await listTrash()) {
      if (item.expiresAt <= now) await deleteTrashItemForever(item.key).catch(() => undefined);
    }
  })().finally(() => {
    purging = null;
  });
  return purging;
}
