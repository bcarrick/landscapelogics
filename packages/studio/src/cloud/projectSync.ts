import type { ProjectMeta } from '../app/projectMeta';
import type { Project } from '../model/types';

export interface CloudProject {
  meta: ProjectMeta;
  modified: number;
  version: number;
  chunks: number;
  deleted: boolean;
}

export type ProjectSyncDecision = 'download' | 'remove' | 'upload' | 'keep' | 'conflict';
const MAX_MILLISECOND_TIMESTAMP = 8_640_000_000_000_000;

export interface SyncSessionIdentity {
  uid: string;
  generation: number;
}

export interface SyncReadiness {
  uid: string | null;
  initialComplete: boolean;
}

/** Pure generation check used at every sync await boundary. */
export function syncSessionIsCurrent(
  expected: SyncSessionIdentity,
  current: SyncSessionIdentity | null,
): boolean {
  return !!current && current.generation === expected.generation && current.uid === expected.uid;
}

/** Automatic imports must wait until the matching account's complete project snapshot has merged. */
export function automaticFieldVisitImportReady(
  featureEnabled: boolean,
  visitUid: string | null,
  gateReadyFor: string | null,
  sync: SyncReadiness,
): boolean {
  return featureEnabled
    && !!visitUid
    && gateReadyFor === visitUid
    && sync.uid === visitUid
    && sync.initialComplete;
}

export const SIGN_OUT_UPLOAD_FLUSH_TIMEOUT_MS = 3_000;

export type SignOutUploadFlushResult = 'skipped-offline' | 'flushed' | 'timed-out';

/** Offline sign-out never starts network work; online sign-out gives pending uploads a finite window. */
export async function flushUploadsForSignOut(
  online: boolean,
  flush: () => Promise<void>,
  timeoutMs = SIGN_OUT_UPLOAD_FLUSH_TIMEOUT_MS,
): Promise<SignOutUploadFlushResult> {
  if (!online) return 'skipped-offline';
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    return await Promise.race([
      Promise.resolve().then(flush).then(() => 'flushed' as const),
      new Promise<'timed-out'>((resolve) => {
        timer = setTimeout(() => resolve('timed-out'), timeoutMs);
      }),
    ]);
  } finally {
    if (timer !== undefined) clearTimeout(timer);
  }
}

export function projectUploadRevisionMatches(
  id: string,
  project: Pick<Project, 'id' | 'modified'>,
  meta: Pick<ProjectMeta, 'id' | 'modified'>,
): boolean {
  return project.id === id && meta.id === id && project.modified === meta.modified;
}

const OPTIONAL_META_STRING_KEYS = [
  'client',
  'clientId',
  'clientPhone',
  'clientEmail',
  'address',
  'status',
  'followUpDate',
  'followUpNote',
  'optionTier',
  'optionLabel',
  'quoteNumber',
] as const;
const META_KEYS = new Set([
  'id',
  'name',
  'modified',
  'objects',
  'thumb',
  'estimateTotal',
  'pendingRevisions',
  ...OPTIONAL_META_STRING_KEYS,
]);

/** Validate the cross-app project-record shape before trusting a Firestore download. */
export function parseCloudProject(id: string, data: Record<string, unknown> | undefined): CloudProject | null {
  if (!data || typeof id !== 'string' || !/^[A-Za-z0-9._-]{1,200}$/.test(id)) return null;
  if (Object.keys(data).some((key) => !['meta', 'modified', 'version', 'chunks', 'deleted'].includes(key))) return null;
  const { meta: rawMeta, modified, version, chunks, deleted } = data;
  if (typeof modified !== 'number' || !Number.isFinite(modified)
      || modified < 0 || modified > MAX_MILLISECOND_TIMESTAMP) return null;
  if (!Number.isSafeInteger(version) || (version as number) < 0) return null;
  if (!Number.isSafeInteger(chunks) || (chunks as number) < 0 || (chunks as number) > 1000) return null;
  const recordModified = modified as number;
  const recordVersion = version as number;
  const recordChunks = chunks as number;
  if (typeof deleted !== 'boolean' || !rawMeta || typeof rawMeta !== 'object' || Array.isArray(rawMeta)) return null;
  const meta = rawMeta as Record<string, unknown>;
  if (Object.keys(meta).some((key) => !META_KEYS.has(key))) return null;
  if (meta.id !== id || typeof meta.name !== 'string' || meta.name.length > 1000) return null;
  if (typeof meta.modified !== 'number' || !Number.isFinite(meta.modified)
      || meta.modified > MAX_MILLISECOND_TIMESTAMP || meta.modified !== modified) return null;
  if (!Number.isSafeInteger(meta.objects) || (meta.objects as number) < 0 || (meta.objects as number) > 1_000_000) return null;
  for (const key of OPTIONAL_META_STRING_KEYS) {
    if (meta[key] !== undefined && typeof meta[key] !== 'string') return null;
  }
  if (meta.thumb !== undefined && (typeof meta.thumb !== 'string' || meta.thumb.length > 1_000_000)) return null;
  const stringLimits: Partial<Record<typeof OPTIONAL_META_STRING_KEYS[number], number>> = {
    client: 1000,
    clientId: 200,
    clientPhone: 200,
    clientEmail: 500,
    address: 1000,
    status: 100,
    followUpDate: 100,
    followUpNote: 2000,
    optionTier: 100,
    optionLabel: 500,
    quoteNumber: 200,
  };
  for (const key of OPTIONAL_META_STRING_KEYS) {
    const value = meta[key];
    if (typeof value === 'string' && value.length > (stringLimits[key] ?? 1000)) return null;
  }
  if (meta.estimateTotal !== undefined && (typeof meta.estimateTotal !== 'number' || !Number.isFinite(meta.estimateTotal))) return null;
  if (meta.pendingRevisions !== undefined && (!Number.isSafeInteger(meta.pendingRevisions) || (meta.pendingRevisions as number) < 0)) return null;
  if (deleted) {
    if (recordVersion !== 0 || recordChunks !== 0 || meta.name !== '' || meta.objects !== 0) return null;
  } else if (recordVersion <= 0 || recordChunks < 1) return null;
  return { meta: meta as unknown as ProjectMeta, modified: recordModified, version: recordVersion, chunks: recordChunks, deleted };
}

/**
 * Whether a design was changed both here and in the account since this device last synced it. `base` is the cloud
 * record's `modified` that this device's copy was last downloaded from or uploaded as (null when it isn't known yet:
 * a device that synced before this check existed, or a design new to this device). Comparing against the base, not
 * clock against clock, means two devices whose clocks disagree still spot a clash.
 */
export function projectSyncClash(localModified: number | null, rec: Pick<CloudProject, 'modified'>, base: number | null): boolean {
  return base !== null
    && localModified !== null
    && localModified !== base
    && rec.modified !== base
    && localModified !== rec.modified;
}

/**
 * The decision for a cloud project record. When both sides changed since the last sync (projectSyncClash), it is a
 * 'conflict' (both copies are kept, see resolveProjectClash in sync.ts), or 'keep' while the design is open with
 * unsaved edits (its next save meets the clash at upload); a design edited here but deleted elsewhere is uploaded
 * again, so the edits aren't thrown away. Otherwise last write wins: equal timestamps deliberately keep the existing
 * cloud record, and an actively edited local project is never replaced by a remote write or tombstone.
 */
export function projectSyncDecision(
  localModified: number | null,
  rec: CloudProject,
  activeDirty = false,
  base: number | null = null,
): ProjectSyncDecision {
  if (projectSyncClash(localModified, rec, base)) {
    if (rec.deleted) return 'upload';
    return activeDirty ? 'keep' : 'conflict';
  }
  if (activeDirty && (localModified === null || localModified <= rec.modified)) return 'keep';
  if (rec.deleted) {
    if (localModified === null) return 'keep';
    return localModified <= rec.modified ? 'remove' : 'upload';
  }
  if (localModified === null || rec.modified > localModified) return 'download';
  if (localModified > rec.modified) return 'upload';
  return 'keep';
}

/**
 * At upload time: may this device's copy replace the account's record? No when the account changed since this copy's
 * last sync and this copy changed too (a clash: keep both), or, with no base known, when the account copy is as new or
 * newer (last write wins, as before).
 */
export function projectUploadAllowed(
  localModified: number,
  cloud: Pick<CloudProject, 'modified' | 'deleted'> | null,
  base: number | null,
): 'upload' | 'skip' | 'conflict' {
  if (!cloud) return 'upload';
  if (projectSyncClash(localModified, cloud, base)) return cloud.deleted ? 'upload' : 'conflict';
  return cloud.modified >= localModified ? 'skip' : 'upload';
}

/** The name of the copy kept when a clash's other copy can't be saved as a version: "Backyard (conflicted copy, Dec 17)". */
export function conflictedCopyName(name: string, now: number): string {
  const day = new Date(now).toLocaleDateString(undefined, { month: 'short', day: 'numeric' });
  return `${name || 'Project'} (conflicted copy, ${day})`.slice(0, 1000);
}
