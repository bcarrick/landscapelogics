// Saved versions of a design, kept in the account so "the version I showed the client on Tuesday" can be found and
// restored on any device. A version is taken by itself when a client proposal PDF is made or a homeowner link is
// created or updated, before a restore, whenever the designer clicks Save version, and when cloud sync finds a design
// changed on two devices (the copy that doesn't stay in place is kept as a version). Change history adds one more
// kind, 'change': the design as cloud sync saved it, taken by itself as the designer works (at most one every
// CHANGE_INTERVAL_MS per design), listed by day, and thinned out by changesToPrune. Pure (no Firebase or browser
// APIs), so it's unit tested; cloud/versions.ts does the uploads.
//
// Storage:   users/{uid}/versions/{projectId}/{versionId}   the design (the same JSON cloud sync keeps, application/json)
// Firestore: users/{uid}/versions/{versionId}               the record that lists it in Version history (firestore.rules).
//                                                           Records never change once written.
// The Mac writes the same two things (apps/mac LandscapeLogicsCore/Cloud/DesignVersions.swift).
import type { Project } from '../model/types';
import type { ActivityEntry } from '../crm/types';

export const SAFE_ID = /^[A-Za-z0-9._-]{1,200}$/;
/** Same cap as storage.rules and firestore.rules. */
export const MAX_VERSION_BYTES = 50 * 1024 * 1024;

// Builds before change history drop records with a reason they don't know, so 'change' is invisible to them.
export const VERSION_REASONS = ['manual', 'proposal', 'share', 'restore', 'conflict', 'change'] as const;
export type VersionReason = (typeof VERSION_REASONS)[number];

const REASON_LABELS: Record<VersionReason, string> = {
  manual: 'Saved version',
  proposal: 'Client proposal made',
  share: 'Homeowner link published',
  restore: 'Before a restore',
  conflict: 'Kept from a two-device clash',
  change: 'Changes saved',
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

// ---------------------------------------------------------------------------------------------------------------
// Change history: every saved change to a design, grouped by day, with a restore point for each day.

/** Quick edits are grouped: at most one change is kept per design in this window (the Mac uses the same). */
export const CHANGE_INTERVAL_MS = 10 * 60 * 1000;
/** Every change is kept this long... */
export const KEEP_EVERY_CHANGE_DAYS = 14;
/** ...then only the last change of each day, until this age, when it goes too. */
export const KEEP_DAILY_CHANGE_DAYS = 365;
const DAY_MS = 24 * 60 * 60 * 1000;

/**
 * When to keep a change after cloud sync saved the design: 'now' when none was kept for this design in the last
 * CHANGE_INTERVAL_MS, otherwise the time to keep one (the state then) so the end of a burst of edits isn't lost.
 */
export function changeRecordDecision(lastRecordedAt: number | null, now: number): { kind: 'now' } | { kind: 'later'; at: number } {
  if (lastRecordedAt === null || now - lastRecordedAt >= CHANGE_INTERVAL_MS || now < lastRecordedAt) return { kind: 'now' };
  return { kind: 'later', at: lastRecordedAt + CHANGE_INTERVAL_MS };
}

/** The local calendar day a time falls on, as YYYY-MM-DD (in the time zone of whoever's looking). */
export function localDayKey(ms: number): string {
  const d = new Date(ms);
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}

export interface HistoryDay {
  /** YYYY-MM-DD, local time. */
  key: string;
  /** Every version taken that day, newest first. */
  entries: DesignVersion[];
  /** How many of them are recorded changes ('change'). */
  changes: number;
  /** How many are other versions (proposal, homeowner link, saved by hand, before a restore, two-device clash). */
  others: number;
  /** The version that holds the design as it was at the end of the day: the newest one that isn't a two-device clash
   *  copy (that copy is the other device's edits, not the design's own line). Null when the day has only clash copies. */
  restorePoint: DesignVersion | null;
}

/** Versions grouped by local day, newest day first. */
export function historyByDay(list: DesignVersion[], dayKey: (ms: number) => string = localDayKey): HistoryDay[] {
  const days = new Map<string, HistoryDay>();
  for (const v of sortVersions(list)) {
    const key = dayKey(v.createdAt);
    let day = days.get(key);
    if (!day) {
      day = { key, entries: [], changes: 0, others: 0, restorePoint: null };
      days.set(key, day);
    }
    day.entries.push(v);
    if (v.reason === 'change') day.changes++;
    else day.others++;
    if (!day.restorePoint && v.reason !== 'conflict') day.restorePoint = v;
  }
  return [...days.values()];
}

/** "3 changes · 1 saved version" for a collapsed day. */
export function historyDaySummary(day: Pick<HistoryDay, 'changes' | 'others'>): string {
  const parts: string[] = [];
  if (day.changes) parts.push(`${day.changes} change${day.changes === 1 ? '' : 's'}`);
  if (day.others) parts.push(`${day.others} saved version${day.others === 1 ? '' : 's'}`);
  return parts.join(' · ') || 'No changes';
}

/**
 * How many objects each version gained or lost compared with the version before it on the design's own line (clash
 * copies are left out of the line). Versions with nothing older to compare get no entry.
 */
export function objectDeltas(list: DesignVersion[]): Map<string, number> {
  const line = sortVersions(list).filter((v) => v.reason !== 'conflict');
  const out = new Map<string, number>();
  for (let i = 0; i < line.length - 1; i++) out.set(line[i].id, line[i].objects - line[i + 1].objects);
  return out;
}

/**
 * Recorded changes that have aged out: every change is kept for KEEP_EVERY_CHANGE_DAYS, then only the last change of
 * each day, until KEEP_DAILY_CHANGE_DAYS. Only 'change' records are ever pruned; versions kept for a proposal, a
 * homeowner link, by hand, before a restore or from a clash stay until the designer deletes them.
 */
export function changesToPrune(list: DesignVersion[], now: number, dayKey: (ms: number) => string = localDayKey): DesignVersion[] {
  const everyUntil = now - KEEP_EVERY_CHANGE_DAYS * DAY_MS;
  const dailyUntil = now - KEEP_DAILY_CHANGE_DAYS * DAY_MS;
  const seenDays = new Set<string>();
  const out: DesignVersion[] = [];
  for (const v of sortVersions(list)) {
    if (v.reason !== 'change') continue;
    if (v.createdAt >= everyUntil) {
      seenDays.add(dayKey(v.createdAt));
      continue;
    }
    if (v.createdAt < dailyUntil) {
      out.push(v);
      continue;
    }
    const key = dayKey(v.createdAt);
    if (seenDays.has(key)) out.push(v);
    else seenDays.add(key);
  }
  return out;
}
