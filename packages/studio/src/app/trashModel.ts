// The Trash's plain data rules, kept apart from storage so they can be tested: keys, how long items stay, how the
// list is put together, and how the account's trash documents are checked (users/{uid}/trash, see firestore.rules).
import type { ClientRecord } from '../crm/types';
import { parseCloudClient } from '../cloud/clientSync';

export const TRASH_DAYS = 30;
const DAY_MS = 24 * 60 * 60 * 1000;
export const TRASH_MS = TRASH_DAYS * DAY_MS;

export type TrashKind = 'project' | 'client';

export function trashKey(kind: TrashKind, itemId: string): string {
  return `${kind}.${itemId}`;
}

/** The account's copy of a trashed item (users/{uid}/trash). */
export type CloudTrashRecord =
  | { kind: 'project'; itemId: string; name: string; detail: string; trashedAt: number; version: number; chunks: number }
  | { kind: 'client'; itemId: string; name: string; detail: string; trashedAt: number; rec: ClientRecord };

/** One row of the Trash list. */
export interface TrashItem {
  key: string;
  kind: TrashKind;
  itemId: string;
  name: string;
  detail: string;
  trashedAt: number;
  /** When it's emptied automatically. */
  expiresAt: number;
  thumb?: string;
}

/** Whole days until an item is emptied, counting part of a day as a day. */
export function trashDaysLeft(expiresAt: number, now = Date.now()): number {
  return Math.max(0, Math.ceil((expiresAt - now) / DAY_MS));
}

export interface TrashSource {
  key: string;
  kind: TrashKind;
  itemId: string;
  name: string;
  detail: string;
  trashedAt: number;
  thumb?: string;
}

/**
 * The Trash list: this device's entries first (they carry a thumbnail), then the account's, one row per item,
 * newest first. An item that's live again (restored somewhere, or saved again) isn't shown.
 */
export function mergeTrashItems(
  local: TrashSource[],
  remote: TrashSource[],
  live: { projects: ReadonlySet<string>; clients: ReadonlySet<string> },
): TrashItem[] {
  const byKey = new Map<string, TrashItem>();
  for (const s of [...local, ...remote]) {
    if ((s.kind === 'project' ? live.projects : live.clients).has(s.itemId)) continue;
    if (byKey.has(s.key)) continue;
    byKey.set(s.key, { ...s, expiresAt: s.trashedAt + TRASH_MS });
  }
  return [...byKey.values()].sort((a, b) => b.trashedAt - a.trashedAt);
}

const SAFE_ID = /^[A-Za-z0-9._-]{1,200}$/;
const MAX_MILLISECOND_TIMESTAMP = 8_640_000_000_000_000;

export function isSafeTrashKey(key: string): boolean {
  return SAFE_ID.test(key);
}

/** Validate a downloaded trash document; null when it isn't one of ours. */
export function parseCloudTrash(docId: string, data: Record<string, unknown> | undefined): CloudTrashRecord | null {
  if (!data) return null;
  const allowed = ['schemaVersion', 'kind', 'itemId', 'name', 'detail', 'trashedAt', 'version', 'chunks', 'rec'];
  if (Object.keys(data).some((k) => !allowed.includes(k))) return null;
  const { schemaVersion, kind, itemId, name, detail, trashedAt } = data;
  if (schemaVersion !== 1 || (kind !== 'project' && kind !== 'client')) return null;
  if (typeof itemId !== 'string' || !SAFE_ID.test(itemId) || docId !== trashKey(kind, itemId)) return null;
  if (typeof name !== 'string' || typeof detail !== 'string') return null;
  if (typeof trashedAt !== 'number' || !Number.isFinite(trashedAt) || trashedAt < 0 || trashedAt > MAX_MILLISECOND_TIMESTAMP) return null;
  if (kind === 'project') {
    if ('rec' in data) return null;
    const { version, chunks } = data;
    if (!Number.isInteger(version) || (version as number) <= 0) return null;
    if (!Number.isInteger(chunks) || (chunks as number) <= 0 || (chunks as number) > 1000) return null;
    return { kind, itemId, name, detail, trashedAt, version: version as number, chunks: chunks as number };
  }
  if ('version' in data || 'chunks' in data) return null;
  const rec = data.rec as Record<string, unknown> | undefined;
  const parsed = rec && typeof rec === 'object' ? parseCloudClient(itemId, { rec, modified: rec.modified, deleted: false }) : null;
  if (!parsed?.rec) return null;
  return { kind, itemId, name, detail, trashedAt, rec: parsed.rec };
}

/** The document written for a trashed item. */
export function trashDocument(r: CloudTrashRecord): Record<string, unknown> {
  const base = { schemaVersion: 1, kind: r.kind, itemId: r.itemId, name: r.name, detail: r.detail, trashedAt: r.trashedAt };
  return r.kind === 'project' ? { ...base, version: r.version, chunks: r.chunks } : { ...base, rec: r.rec };
}
