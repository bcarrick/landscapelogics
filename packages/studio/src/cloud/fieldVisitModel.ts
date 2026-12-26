// Field visits saved by Landscape Logics Field (iOS/Android): the document shape and the pure rules around it.
// No Firebase or storage imports here, so the unit tests (tests/unit) can run it directly.
//
// Firestore: users/{uid}/fieldVisits/{visitId}
//   { schemaVersion: 1, title, revision, projectId ('' if unlinked), updatedAt (timestamp), bytes, packageId,
//     seenRevision? (written by Studio when the designer opens the visit's project; the phone's next save drops it) }
// Storage:   users/{uid}/fieldVisits/{visitId}/{packageId}   a ZIP with the visit's .landscapelogics design inside.
// The package and this record are specified in the Landscape Logics Field repo: docs/field-visit-package.md.

export const FIELD_VISIT_SCHEMA = 1;

export interface FieldVisit {
  id: string;
  title: string;
  /** Goes up each time the phone saves the visit again; imports are kept per revision. */
  revision: number;
  /** The CRM project (users/{uid}/projects/{id}) the visit is linked to, or '' if unlinked. */
  projectId: string;
  /** Milliseconds since the epoch, or null if the server hasn't stamped it yet. */
  updatedAt: number | null;
  /** Size of the ZIP in Storage, in bytes. */
  bytes: number;
  packageId: string;
  /** The revision the designer last opened in Studio (0 if never). The phone's next save removes it, so a newer
   *  revision is unread again. */
  seenRevision: number;
}

/** Firestore Timestamp, or anything else with toMillis (the emulator and tests use the same shape). */
type TimestampLike = { toMillis(): number };

const SEGMENT = /^[A-Za-z0-9._-]{1,200}$/;
/** A single Storage/Firestore path segment: no slashes, not "." or "..". */
export function isSafeSegment(s: unknown): s is string {
  return typeof s === 'string' && SEGMENT.test(s) && s !== '.' && s !== '..';
}

/**
 * Read one visit document. Returns null for documents this version can't show (newer schema, missing or
 * wrongly typed fields, unsafe ids), so one bad document never hides the rest of the inbox.
 */
export function parseVisitDoc(id: string, data: Record<string, unknown> | undefined): FieldVisit | null {
  if (!data || !isSafeSegment(id)) return null;
  const { schemaVersion, title, revision, projectId, updatedAt, bytes, packageId, seenRevision } = data as Record<string, any>;
  if (schemaVersion !== FIELD_VISIT_SCHEMA) return null;
  if (typeof title !== 'string') return null;
  if (!Number.isInteger(revision) || revision < 1) return null;
  if (typeof projectId !== 'string' || (projectId !== '' && !isSafeSegment(projectId))) return null;
  if (!Number.isInteger(bytes) || bytes < 0) return null;
  if (!isSafeSegment(packageId)) return null;
  let at: number | null = null;
  if (updatedAt && typeof (updatedAt as TimestampLike).toMillis === 'function') at = (updatedAt as TimestampLike).toMillis();
  else if (updatedAt !== null && updatedAt !== undefined) return null;
  const seen = Number.isInteger(seenRevision) && seenRevision > 0 ? Math.min(seenRevision, revision) : 0;
  return { id, title, revision, projectId, updatedAt: at, bytes, packageId, seenRevision: seen };
}

/** Newest first by updatedAt; visits the server hasn't stamped yet are the newest of all (they were just saved). */
export function sortVisits(items: FieldVisit[]): FieldVisit[] {
  const key = (v: FieldVisit) => v.updatedAt ?? Infinity;
  return [...items].sort((a, b) => key(b) - key(a) || a.id.localeCompare(b.id));
}

/** The visit's ZIP in Firebase Storage, always under the signed-in account's own folder. */
export function packagePath(uid: string, visit: Pick<FieldVisit, 'id' | 'packageId'>): string {
  if (!isSafeSegment(uid) || !isSafeSegment(visit.id) || !isSafeSegment(visit.packageId)) throw new Error('Invalid field visit package path');
  return `users/${uid}/fieldVisits/${visit.id}/${visit.packageId}`;
}

function hash36(s: string): string {
  let h = 2166136261;
  for (let i = 0; i < s.length; i++) h = Math.imul(h ^ s.charCodeAt(i), 16777619);
  return (h >>> 0).toString(36);
}

/**
 * The project id an import of this visit revision got before Dec 2026, when every revision was a project of its own.
 * Revision 1's id is still the visit's project (fieldProjectId); later revisions update that project in place.
 * Deterministic, so importing the same visit twice (double click, two tabs, two computers via sync) finds the same
 * project instead of making another.
 */
export function importedProjectId(visitId: string, revision: number): string {
  const safe = visitId.replace(/[^A-Za-z0-9_-]/g, '').slice(0, 40);
  return `prj_fv_${safe}_${hash36(visitId)}_r${revision}`;
}

/** The one project a visit lands in, whatever its revision (the same id as the Mac's FieldVisits.fieldProjectID). */
export function fieldProjectId(visitId: string): string {
  return importedProjectId(visitId, 1);
}

/** Every project id this visit's current revision can be in: its own project, and the older per-revision copy. */
export function visitProjectIds(visit: Pick<FieldVisit, 'id' | 'revision'>): string[] {
  const home = fieldProjectId(visit.id);
  const legacy = importedProjectId(visit.id, visit.revision);
  return legacy === home ? [home] : [home, legacy];
}

/** The project in this account that shows the visit, or null when it hasn't landed yet. */
export function projectIdForVisit(visit: Pick<FieldVisit, 'id' | 'revision'>, projectIds: ReadonlySet<string>): string | null {
  return visitProjectIds(visit).find((id) => projectIds.has(id)) ?? null;
}

/** The visit a project came from, if it's one of these visits' projects. */
export function visitForProject<V extends Pick<FieldVisit, 'id' | 'revision'>>(projectId: string, visits: V[]): V | undefined {
  return visits.find((v) => visitProjectIds(v).includes(projectId));
}

/** Name for the imported design: the visit's title. Later revisions update the same project, so no revision suffix. */
export function importedProjectName(visit: Pick<FieldVisit, 'title'>): string {
  return visit.title.trim() || 'Field visit';
}

/** Unread dots start with this release: visits last saved before it count as seen, so old projects don't all light up. */
export const UNREAD_SINCE_MS = Date.UTC(2026, 11, 20);

/** A visit revision the designer hasn't opened in Studio yet (shown with a blue dot). */
export function visitIsUnread(v: Pick<FieldVisit, 'revision' | 'seenRevision' | 'updatedAt'>): boolean {
  return v.seenRevision < v.revision && (v.updatedAt === null || v.updatedAt >= UNREAD_SINCE_MS);
}

/** Projects to show with a blue dot: the ones holding an unread visit revision. */
export function unreadFieldProjectIds(visits: FieldVisit[], projectIds: ReadonlySet<string>): Set<string> {
  const out = new Set<string>();
  for (const v of visits) {
    if (!visitIsUnread(v)) continue;
    const id = projectIdForVisit(v, projectIds);
    if (id) out.add(id);
  }
  return out;
}

/**
 * Revisions to pass through the deterministic import path, newest first as supplied. `alreadyStarted` holds
 * importedProjectId(visit, revision) keys; a visit whose project was deleted (a cloud tombstone on either id) is left
 * alone so a later save on the phone can't bring it back.
 */
export function fieldVisitImportsNeeded(
  visits: FieldVisit[],
  alreadyStarted: ReadonlySet<string> = new Set(),
  cloudTombstones: Iterable<string> = [],
): FieldVisit[] {
  const deleted = new Set(cloudTombstones);
  return visits.filter((visit) => {
    const key = importedProjectId(visit.id, visit.revision);
    return !alreadyStarted.has(key) && !visitProjectIds(visit).some((id) => deleted.has(id));
  });
}

export interface LinkableProject {
  id: string;
  name: string;
  client?: string;
  status?: string;
}

export type VisitLink<P extends LinkableProject = LinkableProject> =
  | { kind: 'unlinked' }
  | { kind: 'linked'; project: P }
  /** Linked on the phone, but that project isn't in this account's projects (deleted, or not synced yet). */
  | { kind: 'missing'; projectId: string };

export function resolveLink<P extends LinkableProject>(visit: Pick<FieldVisit, 'projectId'>, projects: P[]): VisitLink<P> {
  if (!visit.projectId) return { kind: 'unlinked' };
  const project = projects.find((p) => p.id === visit.projectId);
  return project ? { kind: 'linked', project } : { kind: 'missing', projectId: visit.projectId };
}

/**
 * What to tell the designer when a package download fails, from the Storage error code. `online` is
 * navigator.onLine: when the SDK gives up retrying while the browser is online, the request was most likely
 * blocked before it reached Landscape Logics (the bucket's CORS setting doesn't allow this site, or a network filter).
 */
export function downloadErrorMessage(code: string, online: boolean, fallback: string): string {
  if (code === 'storage/object-not-found') return 'The visit’s package isn’t in the cloud yet. Wait for the phone to finish uploading, then try again.';
  if (code === 'storage/unauthorized' || code === 'storage/unauthenticated') return 'Your account can’t download this visit’s package.';
  if (code === 'storage/cannot-slice-blob' || code === 'storage/server-file-wrong-size') return 'The package changed while downloading. Try again.';
  if (code === 'storage/retry-limit-exceeded' || code === 'storage/unknown') {
    return online
      ? 'The download was blocked before it reached Landscape Logics. Cloud Storage probably isn’t set to allow downloads from this site (its CORS setting); whoever manages Landscape Logics’s Firebase project can fix that. Then try again.'
      : 'You’re offline. Connect to the internet and try again.';
  }
  if (code === 'storage/canceled') return 'The download was canceled. Try again.';
  return fallback;
}
