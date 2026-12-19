// Cloud sync: keeps the signed-in user's projects and clients in Firestore, with the browser's IndexedDB as a
// fast local copy that also works offline.
//
// Firestore layout (all under users/{uid}, readable and writable only by that user — see firestore.rules):
//   projects/{projectId}                 { meta, modified, version, chunks, deleted }
//   projects/{projectId}/chunks/{v}_{i}  { d }   the project JSON split into ≤ CHUNK characters
//   clients/{clientId}                   { rec, modified, deleted }
// A project record is written only after all chunks of its new version exist, so readers never mix versions.
// Deletes leave a small tombstone so another device doesn't upload the project again.
//
// Each device remembers, per design, the cloud record's `modified` its copy was last synced with (its sync base, in
// LocalStore). When the design changed both here and in the account since then, neither copy silently wins: the
// account's copy is put in place (other devices may already have it) and this device's copy is kept as a version in
// Version history (or, if that can't be saved, as a "conflicted copy" design), and the person is told and can pick.
import { collection, doc, getDoc, getDocFromCache, getDocs, onSnapshot, setDoc, writeBatch } from 'firebase/firestore';
import { useSyncExternalStore } from 'react';
import { db } from './firebase';
import type { Project } from '../model/types';
import type { LocalStore, ProjectMeta } from '../app/persistence';
import { cloudMeta } from '../app/projectMeta';
import type { ClientRecord } from '../crm/types';
import { store } from '../app/store';
import {
  applyRemoteClient,
  clientRecordForCloud,
  clientWriteIsDuplicate,
  nextClientModified,
  observeCloudClient,
  parseCloudClient,
  type CloudClient,
} from './clientSync';
import { currentUser } from './auth';
import { saveVersionToAccount } from './versions';
import { noteDesignSynced, stopChangeHistory } from './changeHistory';
import type { DesignVersion } from './versionsModel';
import { copiedProjectCrm } from '../crm/types';
import { uid as newId } from '../lib/random';
import {
  conflictedCopyName,
  parseCloudProject,
  projectSyncDecision,
  projectUploadAllowed,
  projectUploadRevisionMatches,
  syncSessionIsCurrent,
  type CloudProject,
  type SyncSessionIdentity,
} from './projectSync';
export type { CloudProject, ProjectSyncDecision } from './projectSync';
export { parseCloudProject, projectSyncDecision } from './projectSync';
export { parseCloudClient } from './clientSync';

const CHUNK = 700_000;
const CHUNKS_PER_BATCH = 8;
const UPLOAD_DELAY_MS = 2000;

interface SyncSession {
  identity: SyncSessionIdentity;
  uid: string;
  local: LocalStore;
  timers: Map<string, number>;
  running: Map<string, Promise<void>>;
  again: Set<string>;
  processingRemote: Map<string, Promise<boolean>>;
  processingRemoteClients: Map<string, Promise<boolean>>;
  cloudTombstones: Set<string>;
  clientTombstones: Map<string, number>;
  clientWrites: Map<string, { modified: number; pending: Promise<void> | null }>;
  stopProjectSnapshots: (() => void) | null;
  stopClientSnapshots: (() => void) | null;
  initialComplete: boolean;
}

export type SyncStatus = 'off' | 'syncing' | 'synced' | 'offline' | 'error';
export interface SyncStatusSnapshot {
  status: SyncStatus;
  error: string | null;
  uid: string | null;
  initialComplete: boolean;
}
let status: SyncStatus = 'off';
let lastError: string | null = null;
const statusListeners = new Set<() => void>();
let generation = 0;
let activeSession: SyncSession | null = null;

function setStatus(s: SyncStatus, err: string | null = null) {
  status = s;
  lastError = err;
  statusListeners.forEach((l) => l());
}

export function syncStatus() {
  return syncSnapshotValue();
}

export function onSyncStatus(l: () => void) {
  statusListeners.add(l);
  return () => statusListeners.delete(l);
}

function sessionCurrent(session: SyncSession) {
  return activeSession === session
    && syncSessionIsCurrent(session.identity, activeSession?.identity ?? null);
}

function sessionGuard(session: SyncSession) {
  return () => sessionCurrent(session);
}

function currentForAccount(accountId?: string) {
  const session = activeSession;
  return session && (!accountId || session.uid === accountId) ? session : null;
}

function syncSnapshotValue(): SyncStatusSnapshot {
  return {
    status,
    error: lastError,
    uid: activeSession?.uid ?? null,
    initialComplete: activeSession?.initialComplete ?? false,
  };
}

function markInitialComplete(session: SyncSession) {
  if (!sessionCurrent(session) || session.initialComplete) return;
  session.initialComplete = true;
  statusListeners.forEach((l) => l());
}

const projectsCol = (uid: string) => collection(db, 'users', uid, 'projects');
const projectDoc = (uid: string, id: string) => doc(db, 'users', uid, 'projects', id);
const chunksCol = (uid: string, id: string) => collection(db, 'users', uid, 'projects', id, 'chunks');
const clientsCol = (uid: string) => collection(db, 'users', uid, 'clients');
const clientDoc = (uid: string, id: string) => doc(db, 'users', uid, 'clients', id);

function refreshStatus(session = activeSession) {
  if (!session || !sessionCurrent(session)) return setStatus('off');
  const hasClientWrite = [...session.clientWrites.values()].some((write) => write.pending);
  if (session.timers.size || session.running.size || hasClientWrite) {
    return setStatus(navigator.onLine ? 'syncing' : 'offline');
  }
  if (status !== 'error') setStatus(navigator.onLine ? 'synced' : 'offline');
}

window.addEventListener('online', () => refreshStatus());
window.addEventListener('offline', () => refreshStatus());

function errText(e: unknown) {
  const code = (e as { code?: string }).code;
  if (code === 'permission-denied') return 'Your account isn’t allowed to save to the cloud.';
  return e instanceof Error ? e.message : String(e);
}

async function syncBase(session: SyncSession, id: string): Promise<number | null> {
  return (await session.local.getSyncBase?.(id).catch(() => null)) ?? null;
}

async function setSyncBase(session: SyncSession, id: string, modified: number | null): Promise<void> {
  if (!sessionCurrent(session)) return;
  await session.local.setSyncBase?.(id, modified, sessionGuard(session)).catch(() => undefined);
}

/** Best effort: the chunks of an upload whose record was never written (a clash was found at the last moment). */
async function removeChunkVersion(session: SyncSession, id: string, version: number, chunks: number) {
  if (!sessionCurrent(session)) return;
  const b = writeBatch(db);
  for (let i = 0; i < chunks; i++) b.delete(doc(chunksCol(session.uid, id), `${version}_${i}`));
  await b.commit().catch(() => undefined);
}

/** The account's record for a design: from the server when it can be reached, else the local cache. */
async function freshCloudProject(session: SyncSession, id: string): Promise<CloudProject | null> {
  const ref = projectDoc(session.uid, id);
  const snap = await getDoc(ref).catch(() => getDocFromCache(ref).catch(() => null));
  return snap?.exists() ? parseCloudProject(id, snap.data()) : null;
}

async function uploadProject(session: SyncSession, id: string): Promise<void> {
  if (!sessionCurrent(session)) return;
  const p = await session.local.getProject(id);
  if (!sessionCurrent(session)) return;
  const meta = (await session.local.listProjects()).find((m) => m.id === id);
  if (!sessionCurrent(session) || !p || !meta) return;
  if (!projectUploadRevisionMatches(id, p, meta)) {
    scheduleSessionProjectUpload(session, id);
    return;
  }
  const current = await getDocFromCache(projectDoc(session.uid, id)).catch(() => null);
  if (!sessionCurrent(session)) return;
  const cloud = current ? parseCloudProject(current.id, current.data()) : null;
  const base = await syncBase(session, id);
  if (!sessionCurrent(session)) return;
  const verdict = projectUploadAllowed(meta.modified, cloud, base);
  if (verdict === 'conflict' && cloud) {
    void queueRemoteProject(session, id, cloud);
    return;
  }
  if (verdict !== 'upload') return;
  const json = JSON.stringify(p);
  const written = await writeChunks(session, id, json);
  if (!written) return;
  const { version, chunks: n } = written;
  const latest = await session.local.getProject(id);
  if (!sessionCurrent(session)) return;
  const latestMeta = (await session.local.listProjects()).find((m) => m.id === id);
  if (!sessionCurrent(session)) return;
  if (!latest || !latestMeta
      || !projectUploadRevisionMatches(id, latest, latestMeta)
      || latest.modified !== p.modified
      || latestMeta.modified !== meta.modified
      || JSON.stringify(latest) !== json) {
    scheduleSessionProjectUpload(session, id);
    return;
  }
  const rec: CloudProject = { meta: cloudMeta(meta), modified: meta.modified, version, chunks: n, deleted: false };
  if (!sessionCurrent(session)) return;
  // Look again right before the record is replaced: another device may have saved while the chunks went up.
  const latestCloud = await freshCloudProject(session, id);
  if (!sessionCurrent(session)) return;
  const finalVerdict = projectUploadAllowed(meta.modified, latestCloud, base);
  if (finalVerdict !== 'upload') {
    await removeChunkVersion(session, id, version, n);
    if (finalVerdict === 'conflict' && latestCloud) void queueRemoteProject(session, id, latestCloud);
    return;
  }
  await setDoc(projectDoc(session.uid, id), rec);
  if (!sessionCurrent(session)) return;
  await setSyncBase(session, id, meta.modified);
  // Change history: this device made the edits, so it keeps the change (grouped, see changeHistory.ts).
  noteDesignSynced({ uid: session.uid, projectId: id, load: () => session.local.getProject(id), stillCurrent: () => sessionCurrent(session) });
  await removeOldChunks(session, id, version);
}

/** Write a design's JSON as a new chunk version. Null when the account session changed part way. */
async function writeChunks(session: SyncSession, id: string, json: string): Promise<{ version: number; chunks: number } | null> {
  const version = Date.now();
  const n = Math.max(1, Math.ceil(json.length / CHUNK));
  for (let start = 0; start < n; start += CHUNKS_PER_BATCH) {
    if (!sessionCurrent(session)) return null;
    const b = writeBatch(db);
    for (let i = start; i < Math.min(n, start + CHUNKS_PER_BATCH); i++) {
      b.set(doc(chunksCol(session.uid, id), `${version}_${i}`), { d: json.slice(i * CHUNK, (i + 1) * CHUNK) });
    }
    await b.commit();
    if (!sessionCurrent(session)) return null;
  }
  return { version, chunks: n };
}

async function removeOldChunks(session: SyncSession, id: string, keepVersion: number | null) {
  if (!sessionCurrent(session)) return;
  const snap = await getDocs(chunksCol(session.uid, id));
  if (!sessionCurrent(session)) return;
  const stale = snap.docs.filter((d) => {
    if (keepVersion === null) return true;
    const version = Number(d.id.split('_', 1)[0]);
    return Number.isFinite(version) && version < keepVersion;
  });
  for (let i = 0; i < stale.length; i += 400) {
    if (!sessionCurrent(session)) return;
    const b = writeBatch(db);
    stale.slice(i, i + 400).forEach((d) => b.delete(d.ref));
    await b.commit();
    if (!sessionCurrent(session)) return;
  }
}

async function downloadProject(session: SyncSession, id: string, rec: CloudProject): Promise<Project | null> {
  const parts: string[] = [];
  for (let i = 0; i < rec.chunks; i++) {
    if (!sessionCurrent(session)) return null;
    const c = await getDoc(doc(chunksCol(session.uid, id), `${rec.version}_${i}`));
    if (!sessionCurrent(session)) return null;
    if (!c.exists()) return null;
    parts.push((c.data() as { d: string }).d);
  }
  if (!sessionCurrent(session)) return null;
  return JSON.parse(parts.join('')) as Project;
}

function runUpload(session: SyncSession, id: string) {
  session.timers.delete(id);
  if (!sessionCurrent(session)) return;
  if (session.running.has(id)) {
    session.again.add(id);
    return;
  }
  const job = uploadProject(session, id)
    .then(() => {
      if (sessionCurrent(session) && status === 'error') setStatus('syncing');
    })
    .catch((e) => {
      if (sessionCurrent(session)) setStatus('error', errText(e));
    })
    .finally(() => {
      session.running.delete(id);
      if (sessionCurrent(session) && session.again.delete(id)) runUpload(session, id);
      if (sessionCurrent(session)) refreshStatus(session);
    });
  session.running.set(id, job);
  refreshStatus(session);
}

function scheduleSessionProjectUpload(session: SyncSession, id: string) {
  if (!sessionCurrent(session)) return;
  const previous = session.timers.get(id);
  if (previous) clearTimeout(previous);
  session.timers.set(id, window.setTimeout(() => runUpload(session, id), UPLOAD_DELAY_MS));
  refreshStatus(session);
}

/** Upload shortly after a save. An account id, when supplied, prevents stale writes targeting a new user. */
export function scheduleProjectUpload(id: string, accountId?: string) {
  const session = currentForAccount(accountId);
  if (session) scheduleSessionProjectUpload(session, id);
}

export function cloudProjectWasDeleted(id: string): boolean {
  return activeSession?.cloudTombstones.has(id) ?? false;
}

export async function flushUploads(accountId?: string): Promise<void> {
  const session = currentForAccount(accountId);
  if (!session) return;
  for (;;) {
    if (!sessionCurrent(session)) return;
    for (const [id, timer] of [...session.timers]) {
      clearTimeout(timer);
      runUpload(session, id);
    }
    const clientWrites = [...session.clientWrites.values()]
      .flatMap((write) => write.pending ? [write.pending] : []);
    if (!session.timers.size && !session.running.size && !clientWrites.length) return;
    await Promise.allSettled([...session.running.values(), ...clientWrites]);
  }
}

export async function deleteCloudProject(id: string, accountId?: string) {
  const session = currentForAccount(accountId);
  if (!session) return;
  const timer = session.timers.get(id);
  if (timer) clearTimeout(timer);
  session.timers.delete(id);
  try {
    const modified = Date.now();
    const tomb: CloudProject = { meta: { id, name: '', modified, objects: 0 }, modified, version: 0, chunks: 0, deleted: true };
    if (!sessionCurrent(session)) return;
    await setDoc(projectDoc(session.uid, id), tomb);
    if (!sessionCurrent(session)) return;
    session.cloudTombstones.add(id);
    await setSyncBase(session, id, null);
    await removeOldChunks(session, id, modified);
  } catch (e) {
    if (sessionCurrent(session)) setStatus('error', errText(e));
  }
}

/** Where a trashed project's design was kept in the cloud: its chunk version and count. */
export interface KeptProjectChunks {
  version: number;
  chunks: number;
}

/**
 * Move a project to the Trash in the account. Other devices see an ordinary delete (the same tombstone as
 * deleteCloudProject, so every app and older version removes its copy), but the newest design chunks stay so the
 * project can be restored from any device until the Trash is emptied (purgeCloudProject). `project` and `meta`
 * are the copy this device trashed: uploaded first when the cloud copy is older. Returns the kept chunks; 'none'
 * when a newer delete is already in the account (nothing to keep); null when it couldn't run (signed out, an error,
 * or the account session changed), so the caller can try again later.
 */
export async function trashCloudProject(
  id: string,
  project: Project,
  meta: ProjectMeta,
  accountId?: string,
): Promise<KeptProjectChunks | 'none' | null> {
  const session = currentForAccount(accountId);
  if (!session) return null;
  const timer = session.timers.get(id);
  if (timer) clearTimeout(timer);
  session.timers.delete(id);
  session.again.delete(id);
  await session.running.get(id)?.catch(() => undefined);
  try {
    if (!sessionCurrent(session)) return null;
    const ref = projectDoc(session.uid, id);
    const snap = await getDoc(ref).catch(() => getDocFromCache(ref).catch(() => null));
    if (!sessionCurrent(session)) return null;
    const cloud = snap?.exists() ? parseCloudProject(id, snap.data()) : null;
    // Deleted somewhere else after this copy was last saved: nothing newer to keep, and that delete stands.
    if (cloud?.deleted && cloud.modified >= meta.modified) return 'none';
    let kept: KeptProjectChunks | null;
    if (cloud && !cloud.deleted && cloud.modified >= meta.modified) {
      kept = { version: cloud.version, chunks: cloud.chunks };
    } else {
      kept = await writeChunks(session, id, JSON.stringify(project));
      if (!kept) return null;
    }
    if (!sessionCurrent(session)) return null;
    const modified = Math.max(Date.now(), (cloud?.modified ?? 0) + 1);
    const tomb: CloudProject = { meta: { id, name: '', modified, objects: 0 }, modified, version: 0, chunks: 0, deleted: true };
    await setDoc(ref, tomb);
    if (!sessionCurrent(session)) return null;
    session.cloudTombstones.add(id);
    await setSyncBase(session, id, null);
    await removeOldChunks(session, id, kept.version);
    return kept;
  } catch (e) {
    if (sessionCurrent(session)) setStatus('error', errText(e));
    return null;
  }
}

/** Read a trashed project's kept design. Null when it can't be read (offline, or the chunks are gone). */
export async function downloadTrashedProject(id: string, kept: KeptProjectChunks, accountId?: string): Promise<Project | null> {
  const session = currentForAccount(accountId);
  if (!session) return null;
  return downloadProject(session, id, { meta: { id, name: '', modified: 0, objects: 0 }, modified: 0, deleted: true, ...kept });
}

/**
 * Empty a trashed project out of the account: its kept design chunks go. Only while the project is still deleted
 * in the cloud, so a project restored or saved again on another device keeps its design.
 */
export async function purgeCloudProject(id: string, accountId?: string): Promise<boolean> {
  const session = currentForAccount(accountId);
  if (!session) return false;
  const snap = await getDoc(projectDoc(session.uid, id));
  if (!sessionCurrent(session)) return false;
  const cloud = snap.exists() ? parseCloudProject(id, snap.data()) : null;
  if (cloud && !cloud.deleted) return false;
  await removeOldChunks(session, id, null);
  return sessionCurrent(session);
}

async function localProjectMeta(session: SyncSession, id: string): Promise<ProjectMeta | null> {
  const list = await session.local.listProjects();
  if (!sessionCurrent(session)) return null;
  return list.find((m) => m.id === id) ?? null;
}

function editorDirtyOn(id: string): boolean {
  const s = store.get();
  return s.screen === 'editor' && s.project.id === id && s.dirty;
}

async function applyRemoteProject(session: SyncSession, id: string, rec: CloudProject): Promise<void> {
  if (!sessionCurrent(session)) return;
  const activeDirty = editorDirtyOn(id);
  const mine = await localProjectMeta(session, id);
  if (!sessionCurrent(session)) return;
  const base = await syncBase(session, id);
  if (!sessionCurrent(session)) return;
  const decision = projectSyncDecision(mine?.modified ?? null, rec, activeDirty, base);
  if (decision === 'conflict') return resolveProjectClash(session, id, rec);
  if (decision === 'upload') return scheduleSessionProjectUpload(session, id);
  if (decision === 'keep') {
    if (mine && !rec.deleted && mine.modified === rec.modified && base !== rec.modified) await setSyncBase(session, id, rec.modified);
    else if (activeDirty && mine && !rec.deleted && base !== null && rec.modified !== base) warnOpenClash(id, rec);
    return;
  }
  if (decision === 'remove') {
    const latest = await localProjectMeta(session, id);
    if (!sessionCurrent(session)) return;
    const nowDirty = editorDirtyOn(id);
    const latestDecision = projectSyncDecision(latest?.modified ?? null, rec, nowDirty, await syncBase(session, id));
    if (!sessionCurrent(session)) return;
    if (latestDecision === 'upload') return scheduleSessionProjectUpload(session, id);
    if (latestDecision !== 'remove') return;
    await session.local.removeProject(id, sessionGuard(session));
    if (!sessionCurrent(session)) return;
    await setSyncBase(session, id, null);
    const now = store.get();
    if (now.screen === 'editor' && now.project.id === id && !now.dirty) {
      store.set({ screen: 'home', selection: [], dialog: null });
      store.toast('This project was deleted in another Studio window.', 'info');
    }
    return;
  }

  const p = await downloadProject(session, id, rec);
  if (!p || !sessionCurrent(session)) return;
  const latest = await localProjectMeta(session, id);
  if (!sessionCurrent(session)) return;
  const dirtyNow = editorDirtyOn(id);
  const latestDecision = projectSyncDecision(latest?.modified ?? null, rec, dirtyNow, await syncBase(session, id));
  if (!sessionCurrent(session)) return;
  if (latestDecision === 'conflict') return resolveProjectClash(session, id, rec);
  if (latestDecision === 'upload') return scheduleSessionProjectUpload(session, id);
  if (latestDecision !== 'download') return;
  await session.local.putProject(p, rec.meta, sessionGuard(session));
  if (!sessionCurrent(session)) return;
  await setSyncBase(session, id, rec.modified);
  const after = store.get();
  if (after.screen === 'editor' && after.project.id === id && !after.dirty) store.loadProject(p);
}

const warnedClashes = new Set<string>();

/** The open design has unsaved edits and another device just saved it: say so once; the next save keeps both. */
function warnOpenClash(id: string, rec: CloudProject) {
  const key = `${id}@${rec.modified}`;
  if (warnedClashes.has(key)) return;
  warnedClashes.add(key);
  store.toast('This design was just changed on another device too. When your edits save, both copies are kept and you can pick.', 'info');
}

/** What a sync clash kept of this device's copy, shown in the Changed on two devices dialog. */
export type SyncClashKept =
  | { kind: 'version'; version: DesignVersion }
  | { kind: 'copy'; projectId: string; name: string };

export interface SyncClash {
  projectId: string;
  projectName: string;
  /** When this device's copy was last saved, and when the account's copy (now in place) was. */
  mineModified: number;
  theirsModified: number;
  kept: SyncClashKept;
}

/** Keeps this device's copy of a clashed design: a version in the account, or failing that a new "conflicted copy" design. */
async function keepLocalCopy(session: SyncSession, mine: Project): Promise<SyncClashKept | null> {
  if (currentUser()?.uid === session.uid) {
    try {
      const when = new Date(mine.modified).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' });
      const version = await saveVersionToAccount({ project: mine, reason: 'conflict', label: `Edits on this device, saved ${when}` });
      if (version) return { kind: 'version', version };
    } catch {
      // Falls back to a conflicted copy below.
    }
  }
  if (!sessionCurrent(session) || !session.local.saveNewProject) return null;
  const now = Date.now();
  const copy: Project = JSON.parse(JSON.stringify(mine));
  copy.id = newId('prj');
  copy.name = conflictedCopyName(mine.name, now);
  copy.created = now;
  copy.modified = now;
  if (mine.crm) {
    copy.crm = {
      ...copiedProjectCrm(mine.crm, copy.id),
      optionTier: '',
      optionLabel: '',
      activities: [{ id: newId('act'), date: now, kind: 'note', text: `Kept from "${mine.name}" when it was changed on two devices` }],
    };
  }
  try {
    await session.local.saveNewProject(copy);
    return { kind: 'copy', projectId: copy.id, name: copy.name };
  } catch {
    return null;
  }
}

/**
 * The design changed both here and in the account since this device last synced it. Keep this device's copy (as a
 * version, or a conflicted copy), then put the account's copy in place and tell the person, who can switch back.
 * Nothing is replaced unless this device's copy was kept first.
 */
async function resolveProjectClash(session: SyncSession, id: string, rec: CloudProject): Promise<void> {
  if (!sessionCurrent(session) || rec.deleted) return;
  const timer = session.timers.get(id);
  if (timer) clearTimeout(timer);
  session.timers.delete(id);
  session.again.delete(id);
  await session.running.get(id)?.catch(() => undefined);
  if (!sessionCurrent(session)) return;
  const mine = await session.local.getProject(id);
  const mineMeta = await localProjectMeta(session, id);
  if (!sessionCurrent(session) || !mine || !mineMeta || mine.modified !== mineMeta.modified) return;
  const base = await syncBase(session, id);
  if (!sessionCurrent(session) || projectSyncDecision(mineMeta.modified, rec, editorDirtyOn(id), base) !== 'conflict') return;

  const theirs = await downloadProject(session, id, rec);
  if (!theirs || !sessionCurrent(session)) return;
  const kept = await keepLocalCopy(session, mine);
  if (!sessionCurrent(session)) return;
  if (!kept) {
    refreshStatus(session);
    store.toast(`"${mine.name}" was changed on another device too, and your copy couldn't be kept safely, so nothing was replaced. It will try again.`, 'error');
    return;
  }
  // Edited again here while that ran: leave it; the next upload meets the clash again with the newer edits.
  const latest = await localProjectMeta(session, id);
  if (!sessionCurrent(session) || latest?.modified !== mineMeta.modified || editorDirtyOn(id)) return;
  await session.local.putProject(theirs, rec.meta, sessionGuard(session));
  if (!sessionCurrent(session)) return;
  await setSyncBase(session, id, rec.modified);
  const open = store.get();
  if (open.screen === 'editor' && open.project.id === id && !open.dirty) store.loadProject(theirs);
  showSyncClash({ projectId: id, projectName: theirs.name || mine.name, mineModified: mine.modified, theirsModified: rec.modified, kept });
}

/** Tells the person about a clash: the Changed on two devices dialog, or a toast when another dialog is open. */
function showSyncClash(clash: SyncClash) {
  if (!store.get().dialog) {
    store.set({ dialog: { kind: 'sync-clash', data: clash } });
    return;
  }
  store.toast(`"${clash.projectName}" was changed on another device too. Both copies are kept.`, 'info', {
    label: 'Show',
    run: () => store.set({ dialog: { kind: 'sync-clash', data: clash } }),
  });
}

function queueRemoteProject(session: SyncSession, id: string, rec: CloudProject): Promise<boolean> {
  if (!sessionCurrent(session)) return Promise.resolve(false);
  const prior = session.processingRemote.get(id) ?? Promise.resolve(true);
  const job = prior
    .then(() => applyRemoteProject(session, id, rec))
    .then(() => true)
    .catch((e) => {
      if (sessionCurrent(session)) setStatus('error', errText(e));
      return false;
    })
    .finally(() => {
      if (session.processingRemote.get(id) === job) session.processingRemote.delete(id);
    });
  session.processingRemote.set(id, job);
  return job;
}

function startProjectSnapshots(session: SyncSession) {
  if (!sessionCurrent(session) || session.stopProjectSnapshots) return;
  session.stopProjectSnapshots = onSnapshot(
    projectsCol(session.uid),
    (snap) => {
      if (!sessionCurrent(session)) return;
      if (!session.initialComplete && !snap.metadata.fromCache) {
        session.cloudTombstones.clear();
        const records: Array<[string, CloudProject]> = [];
        for (const d of snap.docs) {
          const rec = parseCloudProject(d.id, d.data());
          if (!rec) continue;
          if (rec.deleted) session.cloudTombstones.add(d.id);
          records.push([d.id, rec]);
        }
        void Promise.all(records.map(([id, rec]) => queueRemoteProject(session, id, rec)))
          .then((results) => {
            if (results.every(Boolean)) markInitialComplete(session);
          });
        return;
      }
      for (const change of snap.docChanges()) {
        if (!sessionCurrent(session)) return;
        if (change.type === 'removed') continue;
        const rec = parseCloudProject(change.doc.id, change.doc.data());
        if (!rec) continue;
        if (rec.deleted) session.cloudTombstones.add(change.doc.id);
        else session.cloudTombstones.delete(change.doc.id);
        void queueRemoteProject(session, change.doc.id, rec);
      }
      refreshStatus(session);
    },
    (e) => {
      if (sessionCurrent(session)) setStatus('error', errText(e));
    },
  );
}

async function writeClientForSession(session: SyncSession, id: string, rec: CloudClient): Promise<void> {
  if (!sessionCurrent(session)) return;
  const previous = session.clientWrites.get(id);
  if (clientWriteIsDuplicate(previous?.modified, rec.modified)) return previous?.pending ?? undefined;
  const entry: { modified: number; pending: Promise<void> | null } = { modified: rec.modified, pending: null };
  session.clientWrites.set(id, entry);
  try {
    if (!sessionCurrent(session)) return;
    const pending = setDoc(clientDoc(session.uid, id), rec);
    entry.pending = pending;
    refreshStatus(session);
    await pending;
    if (session.clientWrites.get(id) === entry) entry.pending = null;
    refreshStatus(session);
  } catch (e) {
    if (session.clientWrites.get(id) === entry) session.clientWrites.delete(id);
    if (sessionCurrent(session)) setStatus('error', errText(e));
  }
}

async function uploadClientForSession(session: SyncSession, c: ClientRecord) {
  if (!sessionCurrent(session)) return;
  const tombstone = session.clientTombstones.get(c.id);
  if (tombstone !== undefined && tombstone >= c.modified) return;
  return writeClientForSession(session, c.id, {
    rec: clientRecordForCloud(c),
    modified: c.modified,
    deleted: false,
  });
}

export async function uploadClient(c: ClientRecord, accountId?: string) {
  const session = currentForAccount(accountId);
  if (session) await uploadClientForSession(session, c);
}

export async function deleteCloudClient(id: string, accountId?: string, previousModified?: number) {
  const session = currentForAccount(accountId);
  if (!session) return;
  const previousTombstone = session.clientTombstones.get(id);
  const modified = nextClientModified(
    previousTombstone === undefined
      ? previousModified
      : Math.max(previousTombstone, previousModified ?? previousTombstone),
  );
  session.clientTombstones.set(id, modified);
  await writeClientForSession(session, id, { rec: null, modified, deleted: true });
}

function invalidateActiveSession() {
  const old = activeSession;
  generation++;
  stopChangeHistory();
  if (!old) return;
  old.stopProjectSnapshots?.();
  old.stopProjectSnapshots = null;
  old.stopClientSnapshots?.();
  old.stopClientSnapshots = null;
  for (const timer of old.timers.values()) clearTimeout(timer);
  old.timers.clear();
  old.cloudTombstones.clear();
  old.clientTombstones.clear();
  old.clientWrites.clear();
  activeSession = null;
}

function queueRemoteClient(session: SyncSession, id: string, rec: CloudClient): Promise<boolean> {
  if (!sessionCurrent(session)) return Promise.resolve(false);
  if (!observeCloudClient(session.clientTombstones, id, rec)) return Promise.resolve(true);
  const prior = session.processingRemoteClients.get(id) ?? Promise.resolve(true);
  const job = prior
    .then(async () => {
      if (!sessionCurrent(session)) return;
      const result = await applyRemoteClient(session.local, id, rec, sessionGuard(session));
      if (!sessionCurrent(session)) return;
      if (result.action === 'upload') await uploadClientForSession(session, result.client);
    })
    .then(() => true)
    .catch((e) => {
      if (sessionCurrent(session)) setStatus('error', errText(e));
      return false;
    })
    .finally(() => {
      if (session.processingRemoteClients.get(id) === job) session.processingRemoteClients.delete(id);
    });
  session.processingRemoteClients.set(id, job);
  return job;
}

function startClientSnapshots(session: SyncSession) {
  if (!sessionCurrent(session) || session.stopClientSnapshots) return;
  session.stopClientSnapshots = onSnapshot(
    clientsCol(session.uid),
    (snap) => {
      if (!sessionCurrent(session)) return;
      for (const change of snap.docChanges()) {
        if (!sessionCurrent(session)) return;
        // Firestore never deletes a client document under the rules; an out-of-band removal must not erase a
        // tombstone or trigger an upload of an older local copy.
        if (change.type === 'removed') continue;
        const rec = parseCloudClient(change.doc.id, change.doc.data());
        if (rec) void queueRemoteClient(session, change.doc.id, rec);
      }
    },
    (e) => {
      if (sessionCurrent(session)) setStatus('error', errText(e));
    },
  );
}

/** Start a generation bound to one UID and one exact LocalStore. */
export async function startSync(userId: string, local: LocalStore, onProgress?: (msg: string) => void): Promise<void> {
  invalidateActiveSession();
  const session: SyncSession = {
    identity: { uid: userId, generation },
    uid: userId,
    local,
    timers: new Map(),
    running: new Map(),
    again: new Set(),
    processingRemote: new Map(),
    processingRemoteClients: new Map(),
    cloudTombstones: new Set(),
    clientTombstones: new Map(),
    clientWrites: new Map(),
    stopProjectSnapshots: null,
    stopClientSnapshots: null,
    initialComplete: false,
  };
  activeSession = session;
  setStatus('syncing');
  try {
    onProgress?.('Checking your projects…');
    let cloudSnap;
    let localList;
    try {
      [cloudSnap, localList] = await Promise.all([getDocs(projectsCol(userId)), local.listProjects()]);
    } catch (e) {
      startProjectSnapshots(session);
      startClientSnapshots(session);
      throw e;
    }
    if (!sessionCurrent(session)) return;
    const localById = new Map(localList.map((m) => [m.id, m]));
    const cloudIds = new Set<string>();
    for (const d of cloudSnap.docs) {
      if (!sessionCurrent(session)) return;
      const id = d.id;
      cloudIds.add(id);
      const rec = parseCloudProject(id, d.data());
      if (!rec) continue;
      if (rec.deleted) session.cloudTombstones.add(id);
      else session.cloudTombstones.delete(id);
      const mine = localById.get(id);
      if (projectSyncDecision(mine?.modified ?? null, rec) === 'download') {
        onProgress?.(`Downloading ${rec.meta.name || 'a project'}…`);
      }
      await applyRemoteProject(session, id, rec);
      if (!sessionCurrent(session)) return;
    }
    for (const m of localList) {
      if (!sessionCurrent(session)) return;
      const cloudDoc = cloudSnap.docs.find((d) => d.id === m.id);
      const rec = cloudDoc ? parseCloudProject(cloudDoc.id, cloudDoc.data()) : null;
      if (!cloudIds.has(m.id) || (rec?.deleted && m.modified > rec.modified)) {
        scheduleSessionProjectUpload(session, m.id);
      }
    }
    // Cached results are useful while offline, but cannot prove the current tombstone set is complete.
    if (!cloudSnap.metadata.fromCache) markInitialComplete(session);
    startProjectSnapshots(session);
    if (!sessionCurrent(session)) {
      session.stopProjectSnapshots?.();
      session.stopProjectSnapshots = null;
      return;
    }

    onProgress?.('Checking your clients…');
    let clientSnap;
    let localClients;
    try {
      [clientSnap, localClients] = await Promise.all([getDocs(clientsCol(userId)), local.listClients()]);
    } catch (e) {
      startClientSnapshots(session);
      throw e;
    }
    if (!sessionCurrent(session)) return;
    const cloudClientIds = new Set<string>();
    for (const d of clientSnap.docs) {
      if (!sessionCurrent(session)) return;
      const rec = parseCloudClient(d.id, d.data());
      if (!rec) continue;
      cloudClientIds.add(d.id);
      await queueRemoteClient(session, d.id, rec);
      if (!sessionCurrent(session)) return;
    }
    for (const c of localClients) {
      if (!sessionCurrent(session)) return;
      if (!cloudClientIds.has(c.id)) void uploadClientForSession(session, c);
    }
    if (!sessionCurrent(session)) return;
    startClientSnapshots(session);
    refreshStatus(session);
  } catch (e) {
    if (sessionCurrent(session)) setStatus('error', errText(e));
  }
}

/** Stop syncing (sign-out). Pending uploads are flushed first by the caller. */
export function stopSync() {
  invalidateActiveSession();
  setStatus('off');
}

export function useSyncStatus(): SyncStatusSnapshot {
  return useSyncExternalStore(onSyncStatusBool, syncSnapshot);
}

let snapshot = syncSnapshotValue();
function syncSnapshot() {
  const current = syncSnapshotValue();
  if (snapshot.status !== current.status
      || snapshot.error !== current.error
      || snapshot.uid !== current.uid
      || snapshot.initialComplete !== current.initialComplete) snapshot = current;
  return snapshot;
}
function onSyncStatusBool(l: () => void) {
  statusListeners.add(l);
  return () => {
    statusListeners.delete(l);
  };
}
