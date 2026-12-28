// The account's saved copy of each Property Capture: what goes where in Firebase Storage and Firestore, the manifest
// written beside the files, and the upload queue's retry logic. Pure (no Firebase or browser APIs), so it's unit
// tested; cloud/captureArchive.ts does the uploads.
//
// Storage:   users/{uid}/captures/{propertyId}/{captureId}/{storageName}   one file of the capture folder
//            users/{uid}/captures/{propertyId}/{captureId}/capture-manifest.json
// Firestore: users/{uid}/captures/{captureId}   the record that links a capture to its properties (storage.rules,
//            firestore.rules)
// A capture folder has subfolders (aerial/, street/...); Storage names are flattened ("aerial/esri.jpg" is stored as
// "aerial__esri.jpg") and the manifest keeps each file's original path, so a ZIP rebuilds the same folder.
import type { CapturedImage, PropertyReport } from '../gis/captureReport';

export const SAFE_ID = /^[A-Za-z0-9._-]{1,200}$/;
export const MANIFEST_FILE = 'capture-manifest.json';
/** Same cap as storage.rules for one capture file. */
export const MAX_CAPTURE_FILE_BYTES = 50 * 1024 * 1024;
/** Most properties a capture can be linked to (firestore.rules). */
export const MAX_PROPERTY_LINKS = 10;
export const CAPTURE_RECORD_VERSION = 1;

export type CaptureUploadStatus = 'uploading' | 'complete' | 'partial';

/** users/{uid}/captures/{captureId} in Firestore. */
export interface CaptureRecord {
  schemaVersion: 1;
  id: string;
  /** The Storage folder the files are under (the captured design's project id). */
  propertyId: string;
  /** Every project the capture belongs to: the captured design and the project open when it was taken. */
  propertyIds: string[];
  address: string;
  /** addressKey(address), so a property with the same address finds it too. */
  addressKey: string;
  createdAt: number;
  status: CaptureUploadStatus;
  fileCount: number;
  uploadedCount: number;
  totalBytes: number;
  /** Storage name of the image shown as the capture's cover ('' when none). */
  coverFile: string;
  modified: number;
}

export interface CaptureFile {
  /** Path inside the capture folder ("aerial/esri_top_down.jpg"). */
  path: string;
  bytes: Uint8Array;
}

export interface ManifestFile {
  path: string;
  storageName: string;
  size: number;
  contentType: string;
  /** What kind of view an image is (from the capture's report), when it is one of the report's images. */
  kind?: CapturedImage['kind'];
}

/** capture-manifest.json: the capture's files, its images grouped by phase, and when it was taken and saved. */
export interface CaptureManifest {
  schemaVersion: 1;
  captureId: string;
  propertyId: string;
  address: string;
  resolvedAddress?: string;
  lat?: number;
  lon?: number;
  createdAt: string;
  savedAt: string;
  generator?: string;
  captureHealth?: number;
  designFile?: string;
  /** The report's images in capture order, grouped by kind (aerial, map, street, orbit, board, contact-sheet). */
  phases: { kind: CapturedImage['kind']; images: CapturedImage[] }[];
  files: ManifestFile[];
}

/** A Storage-safe name for a file in the capture folder; unique within the capture. */
export function storageNameFor(path: string, taken: Set<string> = new Set()): string {
  let base = path
    .replace(/\\/g, '/')
    .split('/')
    .filter((part) => part && part !== '.' && part !== '..')
    .join('__')
    .replace(/[^A-Za-z0-9._-]+/g, '_')
    .replace(/^\.+/, '_');
  if (!base) base = 'file';
  if (base.length > 180) base = base.slice(0, 90) + '_' + base.slice(-89);
  if (base === MANIFEST_FILE) base = '_' + base;
  let name = base;
  for (let n = 2; taken.has(name); n++) {
    const dot = base.lastIndexOf('.');
    name = dot > 0 ? `${base.slice(0, dot)}_${n}${base.slice(dot)}` : `${base}_${n}`;
  }
  taken.add(name);
  return name;
}

export function captureFolderPath(uid: string, propertyId: string, captureId: string): string {
  if (!SAFE_ID.test(uid) || !SAFE_ID.test(propertyId) || !SAFE_ID.test(captureId)) throw new Error('The capture id is not safe.');
  return `users/${uid}/captures/${propertyId}/${captureId}`;
}

export function captureFilePath(uid: string, propertyId: string, captureId: string, storageName: string): string {
  if (!SAFE_ID.test(storageName) || storageName === '.' || storageName === '..') throw new Error('The capture file name is not safe.');
  return `${captureFolderPath(uid, propertyId, captureId)}/${storageName}`;
}

/** A new capture id: sortable by time, with a random tail so two captures in the same second don't collide. */
export function newCaptureId(now: number = Date.now(), random: () => number = Math.random): string {
  const stamp = new Date(now).toISOString().replace(/[-:]/g, '').replace(/\..*$/, '').replace('T', '-');
  const tail = Math.floor(random() * 36 ** 6).toString(36).padStart(6, '0');
  return `cap-${stamp}-${tail}`;
}

/** A project id that's safe as a Storage folder, or a fresh one when there's none. */
export function safePropertyId(id: string | undefined, fallback: string): string {
  return id && SAFE_ID.test(id) && id !== '.' && id !== '..' ? id : fallback;
}

const TYPES: Record<string, string> = {
  jpg: 'image/jpeg',
  jpeg: 'image/jpeg',
  png: 'image/png',
  webp: 'image/webp',
  gif: 'image/gif',
  md: 'text/markdown; charset=utf-8',
  txt: 'text/plain; charset=utf-8',
  json: 'application/json',
  csv: 'text/csv; charset=utf-8',
  landscapelogics: 'application/json',
  gwnative: 'application/json', // designs saved before December 2026
  zip: 'application/zip',
  tif: 'image/tiff',
  tiff: 'image/tiff',
  laz: 'application/octet-stream',
};

export function contentTypeFor(path: string): string {
  const ext = path.toLowerCase().split('.').pop() ?? '';
  return TYPES[ext] ?? 'application/octet-stream';
}

export function isImagePath(path: string): boolean {
  return /^image\/(jpeg|png|webp|gif)$/.test(contentTypeFor(path));
}

/** The image a capture is shown with: the plain top-down aerial when there is one, else the first key image. */
export function coverPath(paths: string[], report?: Pick<PropertyReport, 'images'>): string {
  const images = paths.filter(isImagePath);
  const preferred = ['aerial/esri_top_down.jpg', 'aerial/google_satellite_top_down.jpg', 'aerial/usgs_top_down.jpg'];
  for (const p of preferred) if (images.includes(p)) return p;
  const key = report?.images.find((img) => img.key && images.includes(img.file));
  return key?.file ?? images[0] ?? '';
}

const PHASE_ORDER: CapturedImage['kind'][] = ['aerial', 'map', 'street', 'orbit', 'board', 'contact-sheet'];

export function buildCaptureManifest(input: {
  captureId: string;
  propertyId: string;
  files: { path: string; storageName: string; size: number }[];
  report?: PropertyReport | null;
  address: string;
  savedAt?: Date;
}): CaptureManifest {
  const report = input.report ?? undefined;
  const kinds = new Map((report?.images ?? []).map((img) => [img.file, img.kind] as const));
  const phases = PHASE_ORDER.map((kind) => ({ kind, images: (report?.images ?? []).filter((img) => img.kind === kind) }))
    .filter((phase) => phase.images.length > 0);
  const generator = report?.generator;
  return {
    schemaVersion: 1,
    captureId: input.captureId,
    propertyId: input.propertyId,
    address: report?.address || input.address,
    ...(report?.resolvedAddress ? { resolvedAddress: report.resolvedAddress } : {}),
    ...(report ? { lat: report.lat, lon: report.lon } : {}),
    createdAt: report?.createdAt ?? (input.savedAt ?? new Date()).toISOString(),
    savedAt: (input.savedAt ?? new Date()).toISOString(),
    ...(generator ? { generator: [generator.app, generator.version, generator.commit].filter(Boolean).join(' ') } : {}),
    ...(report?.captureHealth !== undefined ? { captureHealth: report.captureHealth } : {}),
    ...(report?.designFile ? { designFile: report.designFile } : {}),
    phases,
    files: input.files.map((f) => {
      const kind = kinds.get(f.path);
      return { path: f.path, storageName: f.storageName, size: f.size, contentType: contentTypeFor(f.path), ...(kind ? { kind } : {}) };
    }),
  };
}

/** Reads a manifest back; null when it isn't one of ours. Drops file entries whose names aren't safe. */
export function parseCaptureManifest(value: unknown): CaptureManifest | null {
  if (!value || typeof value !== 'object') return null;
  const m = value as Partial<CaptureManifest>;
  if (m.schemaVersion !== 1 || typeof m.captureId !== 'string' || !Array.isArray(m.files)) return null;
  const files = m.files.filter((f): f is ManifestFile =>
    !!f && typeof f.path === 'string' && f.path.length <= 500 && !f.path.split('/').includes('..')
    && typeof f.storageName === 'string' && SAFE_ID.test(f.storageName)
    && typeof f.size === 'number' && f.size >= 0);
  return {
    ...(m as CaptureManifest),
    phases: Array.isArray(m.phases) ? m.phases : [],
    files: files.map((f) => ({ ...f, contentType: contentTypeFor(f.path) })),
  };
}

/** Reverses storageNameFor() when customMetadata.path is unavailable ("aerial__esri.jpg" → "aerial/esri.jpg"). */
export function pathFromStorageName(storageName: string): string {
  return storageName.replace(/__/g, '/').replace(/^\/+/, '');
}

function inferImageKind(path: string): CapturedImage['kind'] | undefined {
  if (!isImagePath(path)) return undefined;
  const lower = path.toLowerCase();
  const base = lower.split('/').pop() ?? lower;
  if (base.startsWith('contact_sheet_')) return 'contact-sheet';
  const dir = lower.includes('/') ? lower.split('/')[0] : '';
  if (dir === 'aerial') return 'aerial';
  if (dir === 'map' || dir === 'maps') return 'map';
  if (dir === 'street') return 'street';
  if (dir === 'orbit' || dir === 'views3d' || dir === '3d-orbit') return 'orbit';
  if (dir === 'board' || dir === 'boards') return 'board';
  return undefined;
}

/**
 * Rebuilds a CaptureManifest from the Storage folder listing when capture-manifest.json is missing,
 * unreadable, or blocked by bucket download CORS. Uses each object's saved customMetadata.path when
 * present and falls back to unflattening its Storage name.
 */
export function manifestFromStorageItems(
  record: Pick<CaptureRecord, 'id' | 'propertyId' | 'address' | 'createdAt' | 'modified'>,
  items: { storageName: string; path?: string; size?: number }[],
): CaptureManifest | null {
  const files: ManifestFile[] = [];
  for (const item of items) {
    if (!SAFE_ID.test(item.storageName) || item.storageName === MANIFEST_FILE) continue;
    const raw =
      typeof item.path === 'string' && item.path.trim() && item.path.length <= 500 && !item.path.split('/').includes('..')
        ? item.path.trim()
        : pathFromStorageName(item.storageName);
    const path = raw.replace(/^\/+/, '');
    if (!path) continue;
    const kind = inferImageKind(path);
    files.push({
      path,
      storageName: item.storageName,
      size: typeof item.size === 'number' && Number.isFinite(item.size) && item.size >= 0 ? item.size : 0,
      contentType: contentTypeFor(path),
      ...(kind ? { kind } : {}),
    });
  }
  if (!files.length) return null;
  files.sort((a, b) => {
    const onsite = Number(b.path.startsWith('onsite/')) - Number(a.path.startsWith('onsite/'));
    return onsite || (a.path < b.path ? -1 : a.path > b.path ? 1 : 0);
  });
  return {
    schemaVersion: 1,
    captureId: record.id,
    propertyId: record.propertyId,
    address: record.address,
    createdAt: new Date(record.createdAt).toISOString(),
    savedAt: new Date(record.modified || record.createdAt).toISOString(),
    phases: [],
    files,
  };
}

export function newCaptureRecord(input: {
  id: string;
  propertyId: string;
  propertyIds: (string | undefined)[];
  address: string;
  addressKey: string;
  createdAt: number;
  fileCount: number;
  totalBytes: number;
  coverFile: string;
  now?: number;
}): CaptureRecord {
  const ids = [input.propertyId, ...input.propertyIds].filter((id): id is string => !!id && SAFE_ID.test(id));
  return {
    schemaVersion: 1,
    id: input.id,
    propertyId: input.propertyId,
    propertyIds: [...new Set(ids)].slice(0, MAX_PROPERTY_LINKS),
    address: input.address.slice(0, 1000),
    addressKey: input.addressKey.slice(0, 500),
    createdAt: input.createdAt,
    status: 'uploading',
    fileCount: input.fileCount,
    uploadedCount: 0,
    totalBytes: input.totalBytes,
    coverFile: input.coverFile,
    modified: input.now ?? Date.now(),
  };
}

/** A Firestore record read back; null when it doesn't look like a capture record. */
export function parseCaptureRecord(id: string, value: unknown): CaptureRecord | null {
  if (!value || typeof value !== 'object') return null;
  const r = value as Partial<CaptureRecord>;
  const num = (v: unknown) => (typeof v === 'number' && Number.isFinite(v) && v >= 0 ? v : null);
  if (r.schemaVersion !== 1 || typeof r.propertyId !== 'string' || !SAFE_ID.test(r.propertyId) || !SAFE_ID.test(id)) return null;
  const createdAt = num(r.createdAt);
  if (createdAt === null) return null;
  return {
    schemaVersion: 1,
    id,
    propertyId: r.propertyId,
    propertyIds: Array.isArray(r.propertyIds) ? r.propertyIds.filter((p): p is string => typeof p === 'string') : [r.propertyId],
    address: typeof r.address === 'string' ? r.address : '',
    addressKey: typeof r.addressKey === 'string' ? r.addressKey : '',
    createdAt,
    status: r.status === 'complete' || r.status === 'partial' ? r.status : 'uploading',
    fileCount: num(r.fileCount) ?? 0,
    uploadedCount: num(r.uploadedCount) ?? 0,
    totalBytes: num(r.totalBytes) ?? 0,
    coverFile: typeof r.coverFile === 'string' && (r.coverFile === '' || SAFE_ID.test(r.coverFile)) ? r.coverFile : '',
    modified: num(r.modified) ?? createdAt,
  };
}

/** Records from both lookups (by project and by address), one per capture, newest first. */
export function mergeCaptureRecords(...lists: CaptureRecord[][]): CaptureRecord[] {
  const byId = new Map<string, CaptureRecord>();
  for (const list of lists) for (const r of list) {
    const seen = byId.get(r.id);
    if (!seen || r.modified > seen.modified) byId.set(r.id, r);
  }
  return [...byId.values()].sort((a, b) => b.createdAt - a.createdAt);
}

export interface RetryOptions {
  attempts?: number;
  baseDelayMs?: number;
  sleep?: (ms: number) => Promise<void>;
  signal?: AbortSignal;
  /** Errors that won't get better on a retry (a rules refusal, a missing file) stop at once. */
  retryable?: (e: unknown) => boolean;
}

const realSleep = (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms));

/** Storage errors that a retry can fix: network trouble, quota hiccups, server errors. */
export function isRetryableStorageError(e: unknown): boolean {
  const code = (e as { code?: string } | null)?.code ?? '';
  return !/storage\/(unauthorized|unauthenticated|object-not-found|invalid-argument|canceled|quota-exceeded)/.test(code)
    && !/permission-denied/.test(code);
}

export async function withRetry<T>(run: () => Promise<T>, opts: RetryOptions = {}): Promise<T> {
  const attempts = Math.max(1, opts.attempts ?? 4);
  const sleep = opts.sleep ?? realSleep;
  let last: unknown;
  for (let i = 0; i < attempts; i++) {
    if (opts.signal?.aborted) throw new DOMException('Upload cancelled', 'AbortError');
    try {
      return await run();
    } catch (e) {
      last = e;
      if (i === attempts - 1 || (opts.retryable && !opts.retryable(e))) break;
      await sleep((opts.baseDelayMs ?? 1000) * 2 ** i);
    }
  }
  throw last;
}

export interface UploadProgress {
  done: number;
  failed: number;
  total: number;
  bytesDone: number;
  bytesTotal: number;
}

/**
 * Uploads every item a few at a time, each with retries. Never throws for one file: it reports which failed, so the
 * rest of a capture is still saved.
 */
export async function uploadAll<T extends { size: number }>(
  items: T[],
  upload: (item: T) => Promise<void>,
  opts: RetryOptions & { concurrency?: number; onProgress?: (p: UploadProgress) => void } = {},
): Promise<{ failed: T[] }> {
  const progress: UploadProgress = { done: 0, failed: 0, total: items.length, bytesDone: 0, bytesTotal: items.reduce((n, i) => n + i.size, 0) };
  const failed: T[] = [];
  let next = 0;
  const worker = async () => {
    while (next < items.length) {
      if (opts.signal?.aborted) return;
      const item = items[next++];
      try {
        await withRetry(() => upload(item), opts);
        progress.done++;
        progress.bytesDone += item.size;
      } catch {
        progress.failed++;
        failed.push(item);
      }
      opts.onProgress?.({ ...progress });
    }
  };
  await Promise.all(Array.from({ length: Math.max(1, Math.min(opts.concurrency ?? 3, items.length)) }, worker));
  return { failed };
}

/** "12.4 MB" */
export function formatBytes(n: number): string {
  if (n < 1024) return `${n} B`;
  if (n < 1024 * 1024) return `${(n / 1024).toFixed(0)} KB`;
  if (n < 1024 * 1024 * 1024) return `${(n / (1024 * 1024)).toFixed(1)} MB`;
  return `${(n / (1024 * 1024 * 1024)).toFixed(2)} GB`;
}

const PHASE_LABELS: Record<string, string> = {
  onsite: 'On-site photos',
  aerial: 'Aerials',
  maps: 'Maps',
  map: 'Maps',
  street: 'Street View',
  orbit: '3D views',
  views3d: '3D views',
  board: 'Zone boards',
  'contact-sheet': 'Contact sheets',
};

/** Groups the capture's images by phase (their kind in the report, else their folder). */
export function groupImages(files: ManifestFile[]): { label: string; files: ManifestFile[] }[] {
  const groups = new Map<string, ManifestFile[]>();
  for (const f of files) {
    if (!isImagePath(f.path)) continue;
    // On-site photos from Landscape Logics Field are street-level views too, but they get their own group.
    const key = f.path.startsWith('onsite/') ? 'onsite' : f.kind ?? (f.path.includes('/') ? f.path.split('/')[0] : 'other');
    const label = PHASE_LABELS[key] ?? key.replace(/[-_]/g, ' ').replace(/^\w/, (c) => c.toUpperCase());
    groups.set(label, [...(groups.get(label) ?? []), f]);
  }
  return [...groups].map(([label, list]) => ({ label, files: list }));
}
