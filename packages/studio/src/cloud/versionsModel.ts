// Saved versions of a design, kept in the account so "the version I showed the client on Tuesday" can be found and
// restored on any device. A version is taken by itself when a client proposal PDF is made or a homeowner link is
// created or updated, before a restore, whenever the designer clicks Save version, and when cloud sync finds a design
// changed on two devices (the copy that doesn't stay in place is kept as a version). Pure (no Firebase or browser
// APIs), so it's unit tested; cloud/versions.ts does the uploads.
//
// Storage:   users/{uid}/versions/{projectId}/{versionId}   the design (the same JSON cloud sync keeps, application/json)
// Firestore: users/{uid}/versions/{versionId}               the record that lists it in Version history (firestore.rules).
//                                                           Records never change once written.
// The Mac writes the same two things (apps/mac GroundworkCore/Cloud/DesignVersions.swift).
import type { Project } from '../model/types';
import type { ActivityEntry } from '../crm/types';

export const SAFE_ID = /^[A-Za-z0-9._-]{1,200}$/;
/** Same cap as storage.rules and firestore.rules. */
export const MAX_VERSION_BYTES = 50 * 1024 * 1024;

export const VERSION_REASONS = ['manual', 'proposal', 'share', 'restore', 'conflict'] as const;
export type VersionReason = (typeof VERSION_REASONS)[number];

const REASON_LABELS: Record<VersionReason, string> = {
  manual: 'Saved version',
  proposal: 'Client proposal made',
  share: 'Homeowner link published',
  restore: 'Before a restore',
  conflict: 'Kept from a two-device clash',
};

export function versionReasonLabel(reason: VersionReason): string {
  return REASON_LABELS[reason] ?? 'Version';
}

/** users/{uid}/versions/{versionId} in Firestore. */
export interface DesignVersion {
  schemaVersion: 1;
  id: string;
  /** The design it was taken from (and the Storage folder its copy is in). */
  projectId: string;
  projectName: string;
  /** The design's saved client ('' when it has none). */
  clientId: string;
  client: string;
  reason: VersionReason;
  /** The name the designer gave it ('' for automatic ones). */
  label: string;
  /** The design's quote number when it was taken. */
  quoteNumber: string;
  /** How many objects the design had, so the list can show what changed at a glance. */
  objects: number;
  bytes: number;
  /** The design's own last-changed time when it was taken. */
  modified: number;
  createdAt: number;
}

const clip = (s: unknown, n: number) => (typeof s === 'string' ? s : '').slice(0, n);
const MAX_MS = 8_640_000_000_000_000;

export function versionPath(uid: string, projectId: string, versionId: string): string {
  if (!SAFE_ID.test(uid) || !SAFE_ID.test(projectId) || !SAFE_ID.test(versionId) || [projectId, versionId].some((s) => s === '.' || s === '..')) {
    throw new Error('The version id is not safe.');
  }
  return `users/${uid}/versions/${projectId}/${versionId}`;
}

/** A new version id, like the app's other ids ("ver_" + time + random, all path-safe). */
export function newVersionId(now: number = Date.now(), random: () => number = Math.random): string {
  const r = Math.floor(random() * 36 ** 6).toString(36).padStart(6, '0');
  return `ver_${now.toString(36)}${r}`;
}

/** The record for a version that was just taken. */
export function newDesignVersion(input: {
  id: string;
  project: Pick<Project, 'id' | 'name' | 'modified' | 'objects'> & { crm?: { clientId?: string; quoteNumber?: string }; info?: { client?: string } };
  reason: VersionReason;
  label?: string;
  bytes: number;
  now?: number;
}): DesignVersion {
  const p = input.project;
  const clientId = p.crm?.clientId && SAFE_ID.test(p.crm.clientId) ? p.crm.clientId : '';
  const modified = typeof p.modified === 'number' && Number.isFinite(p.modified) && p.modified >= 0 && p.modified <= MAX_MS ? p.modified : 0;
  return {
    schemaVersion: 1,
    id: input.id,
    projectId: p.id,
    projectName: clip(p.name, 1000),
    clientId,
    client: clip(p.info?.client, 1000),
    reason: input.reason,
    label: clip(input.label, 200).trim(),
    quoteNumber: clip(p.crm?.quoteNumber, 200).trim(),
    objects: Array.isArray(p.objects) ? p.objects.length : 0,
    bytes: Math.max(0, Math.round(input.bytes)),
    modified,
    createdAt: input.now ?? Date.now(),
  };
}

/** A Firestore record read back; null when it doesn't look like a version. */
export function parseDesignVersion(id: string, value: unknown): DesignVersion | null {
  if (!value || typeof value !== 'object') return null;
  const r = value as Partial<DesignVersion>;
  const num = (v: unknown) => (typeof v === 'number' && Number.isFinite(v) && v >= 0 ? v : null);
  if (r.schemaVersion !== 1 || !SAFE_ID.test(id) || typeof r.projectId !== 'string' || !SAFE_ID.test(r.projectId)) return null;
  if (!VERSION_REASONS.includes(r.reason as VersionReason)) return null;
  const createdAt = num(r.createdAt);
  if (createdAt === null) return null;
  return {
    schemaVersion: 1,
    id,
    projectId: r.projectId,
    projectName: clip(r.projectName, 1000),
    clientId: typeof r.clientId === 'string' && SAFE_ID.test(r.clientId) ? r.clientId : '',
    client: clip(r.client, 1000),
    reason: r.reason as VersionReason,
    label: clip(r.label, 200),
    quoteNumber: clip(r.quoteNumber, 200),
    objects: Math.round(num(r.objects) ?? 0),
    bytes: num(r.bytes) ?? 0,
    modified: num(r.modified) ?? 0,
    createdAt,
  };
}

/** Newest first. */
export function sortVersions(list: DesignVersion[]): DesignVersion[] {
  return [...list].sort((a, b) => b.createdAt - a.createdAt || b.id.localeCompare(a.id));
}

/** "Client proposal made · LL-2026-12345", or the name the designer gave it. */
export function versionTitle(v: Pick<DesignVersion, 'reason' | 'label' | 'quoteNumber'>): string {
  if (v.label) return v.label;
  const label = versionReasonLabel(v.reason);
  return v.quoteNumber && (v.reason === 'proposal' || v.reason === 'share') ? `${label} · ${v.quoteNumber}` : label;
}

/**
 * The design to put in place when a version is restored: the version's drawing, plants, site and settings, but the
 * current design's id, name and pipeline (stage, quote, client, activity), with a note in the activity log. The
 * pipeline stays because restoring a drawing shouldn't undo a sale or lose calls and emails logged since.
 */
export function restoredProject(current: Project, version: Project, versionTakenAt: number, now: number, activityId: string): Project {
  const out: Project = { ...version, id: current.id, name: current.name, created: current.created, modified: now };
  if (current.crm) {
    const when = new Date(versionTakenAt).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' });
    const note: ActivityEntry = { id: activityId, date: now, kind: 'revision', text: `Restored the design from the version saved ${when}` };
    out.crm = { ...current.crm, activities: [note, ...(current.crm.activities ?? [])] };
  } else {
    delete (out as Partial<Project>).crm;
  }
  return out;
}
