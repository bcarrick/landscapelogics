import type { ClientRecord } from '../crm/types';
import { REQUIREMENTS_MAX } from '../crm/requirements';

export interface CloudClient {
  rec: ClientRecord | null;
  modified: number;
  deleted: boolean;
}

export function nextClientModified(previous: number | undefined, now = Date.now()): number {
  return typeof previous === 'number' && Number.isFinite(previous) && previous >= now
    ? previous + 1
    : now;
}

export function clientRecordForCloud(client: ClientRecord): ClientRecord {
  return {
    id: client.id,
    name: client.name,
    phone: client.phone,
    email: client.email,
    address: client.address,
    leadSource: client.leadSource,
    budgetRange: client.budgetRange,
    notes: client.notes,
    ...(client.requirements !== undefined ? { requirements: client.requirements } : {}),
    ...(client.captureFolder !== undefined ? { captureFolder: client.captureFolder } : {}),
    created: client.created,
    modified: client.modified,
  };
}

const MAX_MILLISECOND_TIMESTAMP = 8_640_000_000_000_000;
const CLIENT_KEYS = new Set([
  'id',
  'name',
  'phone',
  'email',
  'address',
  'leadSource',
  'budgetRange',
  'notes',
  'requirements',
  'captureFolder',
  'created',
  'modified',
]);
const REQUIRED_CLIENT_STRING_KEYS = [
  'id',
  'name',
  'phone',
  'email',
  'address',
  'leadSource',
  'budgetRange',
  'notes',
] as const;
const CLIENT_STRING_LIMITS: Record<typeof REQUIRED_CLIENT_STRING_KEYS[number] | 'captureFolder' | 'requirements', number> = {
  id: 200,
  name: 1000,
  phone: 200,
  email: 500,
  address: 1000,
  leadSource: 100,
  budgetRange: 100,
  notes: 100000,
  requirements: REQUIREMENTS_MAX,
  captureFolder: 1000,
};

/** Validate the cross-app client-record shape before trusting a Firestore download. */
export function parseCloudClient(id: string, data: Record<string, unknown> | undefined): CloudClient | null {
  if (!data || typeof id !== 'string' || !/^[A-Za-z0-9._-]{1,200}$/.test(id)) return null;
  if (Object.keys(data).some((key) => !['rec', 'modified', 'deleted'].includes(key))) return null;
  const { rec: rawRec, modified, deleted } = data;
  if (typeof modified !== 'number' || !Number.isFinite(modified)
      || modified < 0 || modified > MAX_MILLISECOND_TIMESTAMP) return null;
  if (typeof deleted !== 'boolean') return null;
  if (deleted) return rawRec === null ? { rec: null, modified, deleted: true } : null;
  if (!rawRec || typeof rawRec !== 'object' || Array.isArray(rawRec)) return null;

  const rec = rawRec as Record<string, unknown>;
  if (Object.keys(rec).some((key) => !CLIENT_KEYS.has(key))) return null;
  for (const key of REQUIRED_CLIENT_STRING_KEYS) {
    if (typeof rec[key] !== 'string' || (rec[key] as string).length > CLIENT_STRING_LIMITS[key]) return null;
  }
  if (rec.requirements !== undefined
      && (typeof rec.requirements !== 'string' || rec.requirements.length > CLIENT_STRING_LIMITS.requirements)) return null;
  if (rec.captureFolder !== undefined
      && (typeof rec.captureFolder !== 'string' || rec.captureFolder.length > CLIENT_STRING_LIMITS.captureFolder)) return null;
  if (rec.id !== id) return null;
  if (typeof rec.created !== 'number' || !Number.isFinite(rec.created)
      || rec.created < 0 || rec.created > MAX_MILLISECOND_TIMESTAMP) return null;
  if (typeof rec.modified !== 'number' || !Number.isFinite(rec.modified)
      || rec.modified < 0 || rec.modified > MAX_MILLISECOND_TIMESTAMP
      || rec.modified !== modified) return null;

  return { rec: rec as unknown as ClientRecord, modified, deleted: false };
}

type ClientSyncGuard = () => boolean;

export interface ClientSyncLocal {
  getClient(id: string): Promise<ClientRecord | null>;
  putClient(client: ClientRecord, guard?: ClientSyncGuard): Promise<void>;
  removeClient(id: string, deletedAt?: number, guard?: ClientSyncGuard): Promise<void>;
}

export type ClientMergeResult =
  | { action: 'stale' }
  | { action: 'keep' }
  | { action: 'apply' }
  | { action: 'remove' }
  | { action: 'upload'; client: ClientRecord };

/**
 * Track the newest client tombstone seen in one live-sync generation. An older active record may never undo it,
 * while a strictly newer active record is a legitimate LWW resurrection.
 */
export function observeCloudClient(
  tombstones: Map<string, number>,
  id: string,
  cloud: CloudClient,
): boolean {
  const tombstone = tombstones.get(id);
  if (cloud.deleted) {
    if (tombstone === undefined || cloud.modified > tombstone) tombstones.set(id, cloud.modified);
    return tombstone === undefined || cloud.modified >= tombstone;
  }
  if (tombstone !== undefined) {
    if (cloud.modified <= tombstone) return false;
    tombstones.delete(id);
  }
  return true;
}

/** Equal or older revisions already have a queued/settled write in this sync generation. */
export function clientWriteIsDuplicate(lastModified: number | undefined, modified: number): boolean {
  return lastModified !== undefined && lastModified >= modified;
}

/** Re-read and merge one cloud client; the bound store makes the eventual write conditional atomically. */
export async function applyRemoteClient(
  local: ClientSyncLocal,
  id: string,
  cloud: CloudClient,
  guard: ClientSyncGuard = () => true,
): Promise<ClientMergeResult> {
  if (!guard()) return { action: 'stale' };
  const mine = await local.getClient(id);
  if (!guard()) return { action: 'stale' };

  if (cloud.deleted) {
    if (!mine) return { action: 'keep' };
    if (mine.modified > cloud.modified) return { action: 'upload', client: mine };
    await local.removeClient(id, cloud.modified, guard);
    return guard() ? { action: 'remove' } : { action: 'stale' };
  }
  if (!cloud.rec) return { action: 'keep' };
  if (!mine || cloud.modified > mine.modified) {
    await local.putClient(cloud.rec, guard);
    return guard() ? { action: 'apply' } : { action: 'stale' };
  }
  if (mine.modified > cloud.modified) return { action: 'upload', client: mine };
  return { action: 'keep' };
}
