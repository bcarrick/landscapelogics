import { createStore, update } from 'idb-keyval';

export const LEGACY_MIGRATION_MARKER = 'groundwork.legacyDataMovedTo';

const MIGRATION_LOCK = 'landscapelogics-legacy-storage-migration';
const MIGRATION_CLAIM = 'owner';
const claimStore = createStore('groundwork-legacy-storage-migration', 'claims');

export interface LegacyMigrationMarker {
  owner: string;
  phase: 'copying' | 'complete';
  startedAt: number;
  completedAt?: number;
}

export type LegacyMigrationClaim =
  | { action: 'copy'; marker: LegacyMigrationMarker }
  | { action: 'resume'; marker: LegacyMigrationMarker }
  | { action: 'blocked'; marker: LegacyMigrationMarker }
  | { action: 'complete'; marker: LegacyMigrationMarker };

export interface LegacyMigrationPrimitives {
  withLock<T>(run: () => Promise<T>): Promise<T>;
  claim(owner: string, startedAt: number): Promise<LegacyMigrationClaim>;
  complete(marker: LegacyMigrationMarker, completedAt: number): Promise<void>;
  now?(): number;
}

function validMarker(value: unknown): LegacyMigrationMarker | null {
  if (typeof value === 'string') {
    return value ? { owner: value, phase: 'complete', startedAt: 0 } : null;
  }
  if (!value || typeof value !== 'object') return null;
  const record = value as Partial<LegacyMigrationMarker>;
  if (typeof record.owner !== 'string' || !record.owner) return null;
  if (record.phase !== 'copying' && record.phase !== 'complete') return null;
  const startedAt = typeof record.startedAt === 'number' && Number.isFinite(record.startedAt)
    ? record.startedAt
    : 0;
  const completedAt = typeof record.completedAt === 'number' && Number.isFinite(record.completedAt)
    ? record.completedAt
    : undefined;
  return { owner: record.owner, phase: record.phase, startedAt, ...(completedAt === undefined ? {} : { completedAt }) };
}

export function parseLegacyMigrationMarker(raw: unknown): LegacyMigrationMarker | null {
  if (typeof raw !== 'string') return validMarker(raw);
  try {
    const parsed = JSON.parse(raw) as unknown;
    const marker = validMarker(parsed);
    if (marker) return marker;
  } catch {
    // The first version wrote the owner directly rather than JSON.
  }
  // Unknown non-empty strings are old completed markers. Treat malformed marker JSON as occupied too,
  // so a newer version never steals or overwrites a claim it cannot safely interpret.
  return raw ? { owner: raw, phase: 'complete', startedAt: 0 } : null;
}

export function decideLegacyMigrationClaim(
  current: unknown,
  owner: string,
  startedAt: number,
): LegacyMigrationClaim {
  const marker = parseLegacyMigrationMarker(current);
  if (!marker) {
    if (current !== null && current !== undefined && current !== '') {
      return {
        action: 'blocked',
        marker: { owner: String(current), phase: 'complete', startedAt: 0 },
      };
    }
    return { action: 'copy', marker: { owner, phase: 'copying', startedAt } };
  }
  if (marker.owner !== owner) return { action: 'blocked', marker };
  if (marker.phase === 'complete') return { action: 'complete', marker };
  return { action: 'resume', marker };
}

function readMarker(): string | null {
  return localStorage.getItem(LEGACY_MIGRATION_MARKER);
}

function writeMarker(marker: LegacyMigrationMarker): void {
  localStorage.setItem(LEGACY_MIGRATION_MARKER, JSON.stringify(marker));
}

function sameOrAbsentLocalMarker(owner: string): LegacyMigrationMarker | null {
  const raw = readMarker();
  const marker = parseLegacyMigrationMarker(raw);
  if (marker && marker.owner !== owner) return null;
  return marker ?? { owner, phase: 'copying', startedAt: 0 };
}

async function claimWithWebLock(owner: string, startedAt: number): Promise<LegacyMigrationClaim> {
  const result = decideLegacyMigrationClaim(readMarker(), owner, startedAt);
  if (result.action === 'copy') writeMarker(result.marker);
  return result;
}

async function completeWithWebLock(marker: LegacyMigrationMarker, completedAt: number): Promise<void> {
  const current = sameOrAbsentLocalMarker(marker.owner);
  if (!current) return;
  writeMarker({ ...marker, phase: 'complete', completedAt });
}

async function claimWithSentinel(owner: string, startedAt: number): Promise<LegacyMigrationClaim> {
  const local = decideLegacyMigrationClaim(readMarker(), owner, startedAt);
  if (local.action !== 'copy') return local;

  let transactionResult: LegacyMigrationClaim | undefined;
  await update(MIGRATION_CLAIM, (current: unknown) => {
    transactionResult = decideLegacyMigrationClaim(current, owner, startedAt);
    return transactionResult.action === 'copy' ? transactionResult.marker : current;
  }, claimStore);
  const claimed = transactionResult ?? local;

  if (claimed.action === 'blocked' || claimed.action === 'complete') return claimed;

  // localStorage is the backwards-compatible marker. Publish it before any copy only after the
  // IndexedDB transaction has atomically established the owner.
  const published = parseLegacyMigrationMarker(readMarker());
  if (published && published.owner !== owner) return { action: 'blocked', marker: published };
  if (published?.phase === 'complete') return { action: 'complete', marker: published };
  writeMarker(claimed.marker);
  return claimed;
}

async function completeWithSentinel(marker: LegacyMigrationMarker, completedAt: number): Promise<void> {
  let ownsSentinel = false;
  let blocked = false;
  let completed: LegacyMigrationMarker = { ...marker, phase: 'complete', completedAt };
  await update(MIGRATION_CLAIM, (current: unknown) => {
    if (current !== null && current !== undefined && !parseLegacyMigrationMarker(current)) {
      blocked = true;
      return current;
    }
    const existing = parseLegacyMigrationMarker(current);
    if (existing && existing.owner !== marker.owner) {
      blocked = true;
      return current;
    }
    if (existing?.phase === 'complete') {
      completed = existing;
      return current;
    }
    else {
      ownsSentinel = true;
      completed = { ...(existing ?? marker), phase: 'complete', completedAt };
    }
    return completed;
  }, claimStore);
  if (blocked) return;
  if (!ownsSentinel && completed.owner !== marker.owner) return;
  const local = parseLegacyMigrationMarker(readMarker());
  if (local && local.owner !== marker.owner) return;
  writeMarker(completed);
}

export function browserLegacyMigrationPrimitives(): LegacyMigrationPrimitives {
  const locks = typeof navigator === 'undefined' ? undefined : navigator.locks;
  if (locks) {
    return {
      withLock: (run) => locks.request(MIGRATION_LOCK, run),
      claim: claimWithWebLock,
      complete: completeWithWebLock,
    };
  }
  return {
    withLock: (run) => run(),
    claim: claimWithSentinel,
    complete: completeWithSentinel,
  };
}

/** Claim first, copy idempotently, and leave the claim resumable by its owner if copying fails. */
export async function migrateLegacyStorage(
  owner: string,
  copy: () => Promise<number>,
  primitives: LegacyMigrationPrimitives,
): Promise<number> {
  return primitives.withLock(async () => {
    const now = primitives.now ?? Date.now;
    const claim = await primitives.claim(owner, now());
    if (claim.action === 'blocked' || claim.action === 'complete') return 0;
    const moved = await copy();
    await primitives.complete(claim.marker, now());
    return moved;
  });
}
