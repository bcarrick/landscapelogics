// Central Client Directory backed by IndexedDB (one database per signed-in account), synced to the cloud.
import { cleanRequirements } from './requirements';
import { SAMPLE_CLIENT } from '../demo/demo';
import { createStore, get, set, del, keys } from 'idb-keyval';
import type { ClientRecord } from './types';
import type { Project } from '../model/types';
import { uid } from '../lib/random';
import { nextClientModified } from '../cloud/clientSync';
import {
  putClientLocal as putDownloadedClient,
  removeClientLocal as removeDownloadedClient,
  type ClientStore,
  type ClientStorageGuard,
} from './clientPersistence';

import { edition } from '@landscapelogics/edition';

/** Clients saved before sign-in existed; adopted by the first account (see adoptLegacyData). */
export const legacyClientsDB = createStore('groundwork-clients', 'clients');
let clientsDB: ClientStore = legacyClientsDB;
let clientStorageScope: string | null = null;
const clientListListeners = new Set<() => void>();

export function onClientListChange(listener: () => void) {
  clientListListeners.add(listener);
  return () => {
    clientListListeners.delete(listener);
  };
}

function emitClientListChange() {
  clientListListeners.forEach((listener) => listener());
}

/** Point the client directory at one account's own database. */
export function useClientStorage(userId: string) {
  clientsDB = createStore(`groundwork-clients-${userId}`, 'clients');
  clientStorageScope = userId;
  return clientsDB;
}
export function clientsStore() {
  return clientsDB;
}
/** Write or remove a client locally only (used when applying changes downloaded from the cloud). */
export async function putClientLocal(
  c: ClientRecord,
  database: ClientStore = clientsDB,
  guard?: ClientStorageGuard,
) {
  const changed = await putDownloadedClient(c, database, guard);
  if (changed && database === clientsDB && (guard?.() ?? true)) emitClientListChange();
}
export async function removeClientLocal(
  id: string,
  database: ClientStore = clientsDB,
  deletedAt?: number,
  guard?: ClientStorageGuard,
) {
  const changed = await removeDownloadedClient(id, database, deletedAt, guard);
  if (changed && database === clientsDB && (guard?.() ?? true)) emitClientListChange();
}

export async function listClients(database: ClientStore = clientsDB): Promise<ClientRecord[]> {
  const allKeys = await keys(database);
  const out: ClientRecord[] = [];
  for (const k of allKeys) {
    const rec = (await get(k, database)) as ClientRecord | undefined;
    if (rec && rec.id) out.push(rec);
  }
  return out.sort((a, b) => b.modified - a.modified);
}

export async function getClient(id: string, database: ClientStore = clientsDB): Promise<ClientRecord | null> {
  const rec = (await get(id, database)) as ClientRecord | undefined;
  return rec ?? null;
}

export async function saveClient(
  input: Partial<ClientRecord> & { name: string },
  database: ClientStore = clientsDB,
  accountId: string | null = clientStorageScope,
): Promise<ClientRecord> {
  const now = Date.now();
  const accountStore = database;
  const existing = input.id ? await getClient(input.id, accountStore) : null;
  if (accountStore !== clientsDB) throw new DOMException('The account session changed before the client was saved.', 'AbortError');
  const captureFolder = input.captureFolder ?? existing?.captureFolder;
  const requirements = input.requirements ?? existing?.requirements;
  const rec: ClientRecord = {
    id: existing?.id ?? input.id ?? uid('cli'),
    name: input.name.trim() || 'Unnamed Client',
    phone: input.phone ?? existing?.phone ?? '',
    email: input.email ?? existing?.email ?? '',
    address: input.address ?? existing?.address ?? '',
    leadSource: input.leadSource ?? existing?.leadSource ?? '',
    budgetRange: input.budgetRange ?? existing?.budgetRange ?? '',
    notes: input.notes ?? existing?.notes ?? '',
    ...(requirements !== undefined ? { requirements: cleanRequirements(requirements) } : {}),
    ...(captureFolder !== undefined ? { captureFolder } : {}),
    created: existing?.created ?? now,
    modified: nextClientModified(existing?.modified, now),
  };
  await set(rec.id, rec, accountStore);
  if (accountStore === clientsDB) {
    emitClientListChange();
    void edition.cloud?.uploadClient(rec, accountId ?? undefined);
  }
  return rec;
}

export async function deleteClient(id: string): Promise<void> {
  const accountStore = clientsDB;
  const accountId = clientStorageScope;
  const existing = await getClient(id, accountStore);
  await del(id, accountStore);
  if (accountStore === clientsDB) {
    emitClientListChange();
    void edition.cloud?.deleteCloudClient(id, accountId ?? undefined, existing?.modified);
  }
}

/**
 * Bring a client back from the Trash: saved again with a new timestamp, so it's newer than the delete everywhere
 * and uploads. A client saved here since (same id) wins and is returned unchanged.
 */
export async function restoreClient(rec: ClientRecord): Promise<ClientRecord> {
  const accountStore = clientsDB;
  const accountId = clientStorageScope;
  const existing = await getClient(rec.id, accountStore);
  if (existing) return existing;
  const restored: ClientRecord = { ...rec, modified: nextClientModified(rec.modified) };
  await set(restored.id, restored, accountStore);
  if (accountStore === clientsDB) {
    emitClientListChange();
    void edition.cloud?.uploadClient(restored, accountId ?? undefined);
  }
  return restored;
}

/**
 * Ensures a ClientRecord exists for a project when client info is filled in.
 * Matches by explicit `crm.clientId`, else case-insensitive email or name, or creates a new record.
 */
export async function syncClientFromProject(p: Project): Promise<ClientRecord | null> {
  const name = (p.info.client ?? '').trim();
  if (!name || name === SAMPLE_CLIENT) return null;
  const email = (p.info.clientEmail ?? '').trim().toLowerCase();
  const accountStore = clientsDB;
  const accountId = clientStorageScope;
  const all = await listClients(accountStore);
  if (accountStore !== clientsDB) return null;
  let match: ClientRecord | undefined;
  if (p.crm?.clientId) {
    match = all.find((c) => c.id === p.crm!.clientId);
  }
  if (!match && email) {
    match = all.find((c) => c.email.trim().toLowerCase() === email);
  }
  if (!match) {
    const nl = name.toLowerCase();
    match = all.find((c) => c.name.trim().toLowerCase() === nl);
  }
  return saveClient({
    id: match?.id,
    name,
    phone: p.info.clientPhone || match?.phone || '',
    email: p.info.clientEmail || match?.email || '',
    address: p.info.address || match?.address || '',
    leadSource: p.crm?.leadSource || match?.leadSource || '',
    budgetRange: p.crm?.budgetRange || match?.budgetRange || '',
    notes: match?.notes ?? '',
    captureFolder: match?.captureFolder,
  }, accountStore, accountId);
}
