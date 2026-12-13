import { archiveLimit, disposeArchiveBlob, exportVisit, spoolArchiveResponse, type ArchiveSpoolFactory } from './files';
import { isNativeField } from './native';
import { acknowledge, getPack, loadVisits, type FieldStorage } from './storage';

const endpoint = '/api/field-visits';
const serverName = 'groundwork-field-server';
export const getTeamServer = () => isNativeField ? localStorage.getItem(serverName) ?? '' : location.origin;
export function validateServer(input: string) {
  if (!isNativeField) return location.origin;
  const url = new URL(input.trim());
  if (url.protocol !== 'https:' || url.username || url.password || url.pathname !== '/' || url.search || url.hash) {
    throw new Error('Enter the HTTPS address of the Landscape Logics server, with no path.');
  }
  return url.origin;
}
const keyName = 'groundwork-field-team-key';
export const getTeamKey = () => localStorage.getItem(keyName) ?? '';
export function setTeamConfiguration(key: string, server: string) {
  if (key) {
    localStorage.setItem(keyName, key);
    if (isNativeField) localStorage.setItem(serverName, validateServer(server));
  } else {
    localStorage.removeItem(keyName);
    localStorage.removeItem(serverName);
  }
}

async function send(path: string, key: string, options: RequestInit = {}, server = getTeamServer(), request: typeof fetch = fetch) {
  if (!server) throw new Error('Enter the Landscape Logics server address in Field settings.');
  const response = await request(server + endpoint + path, {
    ...options, redirect: 'error', cache: 'no-store', signal: AbortSignal.timeout(90_000),
    headers: { Authorization: `Bearer ${key}`, ...options.headers },
  });
  if (!response.ok) {
    const error = await response.json().catch(() => ({})) as { error?: string };
    throw new Error(error.error ?? `Landscape Logics responded with HTTP ${response.status}.`);
  }
  return response;
}
export interface InboxEntry { id: string; revision: number; updated: number; bytes: number }
export async function readInbox(key: string, server = getTeamServer()): Promise<InboxEntry[]> {
  const body = await (await send('', key, {}, server)).json();
  if (!Array.isArray(body)) throw new Error('This server is not configured for field visit sync.');
  return body;
}
interface ReceiveDependencies {
  fetch?: typeof fetch;
  spoolFactory?: ArchiveSpoolFactory;
  maxBytes?: number;
  chunkBytes?: number;
}
export async function receive(
  entry: InboxEntry,
  key: string,
  server = getTeamServer(),
  dependencies: ReceiveDependencies = {},
) {
  const maxBytes = dependencies.maxBytes ?? archiveLimit;
  if (entry.bytes > archiveLimit) throw new Error('This visit exceeds the 200 MB full-capture limit.');
  if (entry.bytes > maxBytes) throw new Error(`This visit exceeds the ${Math.round(maxBytes / 1048576)} MB full-capture limit.`);
  const response = await send(`/${entry.id}/${entry.revision}`, key, {}, server, dependencies.fetch);
  return spoolArchiveResponse(response, `visit-${entry.id}-r${entry.revision}.zip`, {
    expectedBytes: entry.bytes,
    maxBytes,
    chunkBytes: dependencies.chunkBytes,
    spoolFactory: dependencies.spoolFactory,
  });
}

interface SyncDependencies {
  online?: () => boolean;
  upload?: (visitId: string, revision: number, blob: Blob, key: string, server: string) => Promise<{ revision?: number }>;
}

async function uploadVisit(visitId: string, revision: number, blob: Blob, key: string, server: string) {
  const response = await send(`/${visitId}/${revision}`, key, {
    method: 'PUT', headers: { 'Content-Type': 'application/zip' }, body: blob,
  }, server);
  return await response.json() as { revision?: number };
}

/** Drain one immutable storage handle. A later account switch cannot redirect any of these reads or writes. */
export async function syncVisitQueue(
  storage: FieldStorage,
  key: string,
  progress: (text: string) => void,
  server = getTeamServer(),
  dependencies: SyncDependencies = {},
) {
  if (!key || !(dependencies.online?.() ?? navigator.onLine)) return;
  const upload = dependencies.upload ?? uploadVisit;
  const pending = (await loadVisits(storage)).filter((visit) => !visit.practice && (visit.syncedRevision ?? 0) < visit.revision);
  let firstError: unknown;
  for (const visit of pending) {
    try {
      progress(`Syncing ${visit.title}…`);
      const blob = await exportVisit(visit, await getPack(storage, visit.id));
      try {
        const result = await upload(visit.id, visit.revision, blob, key, server);
        if (!Number.isInteger(result.revision) || result.revision! < visit.revision) throw new Error('The server did not acknowledge this revision.');
        await acknowledge(storage, visit.id, visit.revision);
      } finally {
        await disposeArchiveBlob(blob);
      }
    } catch (error) {
      firstError ??= error;
    }
  }
  if (firstError) throw firstError;
}

const running = new Map<string, Promise<void>>();
export function syncVisits(storage: FieldStorage, key: string, progress: (text: string) => void) {
  const server = getTeamServer();
  const runKey = `${storage.namespace}\n${server}\n${key}`;
  const active = running.get(runKey);
  if (active) return active;
  const job = (async () => {
    // Avoid rebuilding ZIPs when disconnected. The visit record is already in IndexedDB.
    await syncVisitQueue(storage, key, progress, server);
  })().finally(() => { if (running.get(runKey) === job) running.delete(runKey); });
  running.set(runKey, job);
  return job;
}
