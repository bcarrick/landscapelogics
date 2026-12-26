// The account's copy of every source file imported into a design's site: plot plans (images, or PDFs on the Mac),
// DXF drawings, survey CSV / TSV / Excel files and the bearings and distances typed in. Importing used to keep only
// what was parsed out of them (and a plot plan only as the one overlay image, so a second replaced the first); now
// the original is kept too, listed on the Site tab under Site files with view, download and, for a plot plan, "Use
// as overlay". Pure (no Firebase or browser APIs), so it's unit tested; cloud/siteFiles.ts does the uploads.
//
// Storage:   users/{uid}/siteFiles/{projectId}/{fileId}   the original file (storage.rules)
// Firestore: users/{uid}/siteFiles/{fileId}               the record that lists it on the design (firestore.rules).
//                                                         Records never change once written.
// The Mac writes the same two things (apps/mac LandscapeLogicsCore/Cloud/SiteFiles.swift). Same layout as the saved PDFs
// (savedDocumentsModel.ts), which sit beside the Property Capture files (captureArchiveModel.ts).

import { SAFE_ID } from './savedDocumentsModel';

export const SITE_FILE_VERSION = 1;
/** Same cap as storage.rules and firestore.rules. */
export const MAX_SITE_FILE_BYTES = 100 * 1024 * 1024;

export const SITE_FILE_KINDS = ['plot-plan', 'dxf', 'survey', 'bearings'] as const;
export type SiteFileKind = (typeof SITE_FILE_KINDS)[number];

const KIND_LABELS: Record<SiteFileKind, string> = {
  'plot-plan': 'Plot plan',
  dxf: 'CAD drawing (DXF)',
  survey: 'Survey elevations',
  bearings: 'Bearings & distances',
};

export function siteFileLabel(kind: SiteFileKind): string {
  return KIND_LABELS[kind] ?? 'Site file';
}

/** The content types a site file may be stored as (storage.rules and firestore.rules allow exactly these). */
export const SITE_FILE_CONTENT_TYPE = /^(image\/(png|jpeg|gif|webp|bmp|tiff|heic|heif)|application\/pdf|text\/plain|text\/csv|text\/tab-separated-values|application\/dxf|application\/vnd\.openxmlformats-officedocument\.spreadsheetml\.sheet|application\/octet-stream)$/;

const BY_EXTENSION: Record<string, string> = {
  png: 'image/png',
  jpg: 'image/jpeg',
  jpeg: 'image/jpeg',
  gif: 'image/gif',
  webp: 'image/webp',
  bmp: 'image/bmp',
  tif: 'image/tiff',
  tiff: 'image/tiff',
  heic: 'image/heic',
  heif: 'image/heif',
  pdf: 'application/pdf',
  txt: 'text/plain',
  csv: 'text/csv',
  tsv: 'text/tab-separated-values',
  dxf: 'application/dxf',
  xlsx: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
};

/**
 * The content type a file is stored as: the browser's type when it's one the rules allow, else one from the file's
 * extension, else application/octet-stream (so nothing is ever served as HTML or SVG).
 */
export function siteFileContentType(fileName: string, browserType?: string): string {
  const t = (browserType ?? '').toLowerCase().split(';')[0].trim();
  if (t && SITE_FILE_CONTENT_TYPE.test(t)) return t;
  const ext = /\.([A-Za-z0-9]+)$/.exec(fileName)?.[1]?.toLowerCase() ?? '';
  return BY_EXTENSION[ext] ?? 'application/octet-stream';
}

/** A plot plan the browser can put back as the overlay (an image; a PDF plot plan works on the Mac). */
export function canUseAsOverlay(f: Pick<SiteFile, 'kind' | 'contentType'>): boolean {
  return f.kind === 'plot-plan' && /^image\/(png|jpeg|gif|webp|bmp)$/.test(f.contentType);
}

/** users/{uid}/siteFiles/{fileId} in Firestore. */
export interface SiteFile {
  schemaVersion: 1;
  id: string;
  /** The design it was imported into (and the Storage folder the file is in). */
  projectId: string;
  projectName: string;
  kind: SiteFileKind;
  /** The file's own name (bearings typed in get "bearings-<date>.txt"). */
  fileName: string;
  contentType: string;
  bytes: number;
  /** What the import made of it, like "42 survey points" or "Used as the overlay" ('' when nothing). */
  summary: string;
  createdAt: number;
}

const clip = (s: unknown, n: number) => (typeof s === 'string' ? s : '').slice(0, n);

export function siteFilePath(uid: string, projectId: string, fileId: string): string {
  if (!SAFE_ID.test(uid) || !SAFE_ID.test(projectId) || !SAFE_ID.test(fileId) || [projectId, fileId].some((s) => s === '.' || s === '..')) {
    throw new Error('The site file id is not safe.');
  }
  return `users/${uid}/siteFiles/${projectId}/${fileId}`;
}

/** A new site file id, like the app's other ids ("sf_" + time + random, all path-safe). */
export function newSiteFileId(now: number = Date.now(), random: () => number = Math.random): string {
  const r = Math.floor(random() * 36 ** 6).toString(36).padStart(6, '0');
  return `sf_${now.toString(36)}${r}`;
}

/** The record for a file that was just imported. */
export function newSiteFile(input: {
  id: string;
  projectId: string;
  projectName?: string;
  kind: SiteFileKind;
  fileName: string;
  contentType?: string;
  bytes: number;
  summary?: string;
  now?: number;
}): SiteFile {
  const fileName = clip(input.fileName, 300).trim() || `${input.kind}.txt`;
  return {
    schemaVersion: 1,
    id: input.id,
    projectId: input.projectId,
    projectName: clip(input.projectName, 1000),
    kind: input.kind,
    fileName,
    contentType: siteFileContentType(fileName, input.contentType),
    bytes: Math.max(0, Math.round(input.bytes)),
    summary: clip(input.summary, 500),
    createdAt: input.now ?? Date.now(),
  };
}

/** A Firestore record read back; null when it doesn't look like a site file. */
export function parseSiteFile(id: string, value: unknown): SiteFile | null {
  if (!value || typeof value !== 'object') return null;
  const r = value as Partial<SiteFile>;
  const num = (v: unknown) => (typeof v === 'number' && Number.isFinite(v) && v >= 0 ? v : null);
  if (r.schemaVersion !== 1 || !SAFE_ID.test(id) || typeof r.projectId !== 'string' || !SAFE_ID.test(r.projectId)) return null;
  if (!SITE_FILE_KINDS.includes(r.kind as SiteFileKind)) return null;
  const createdAt = num(r.createdAt);
  if (createdAt === null) return null;
  const fileName = clip(r.fileName, 300) || 'site-file';
  return {
    schemaVersion: 1,
    id,
    projectId: r.projectId,
    projectName: clip(r.projectName, 1000),
    kind: r.kind as SiteFileKind,
    fileName,
    contentType: typeof r.contentType === 'string' && SITE_FILE_CONTENT_TYPE.test(r.contentType) ? r.contentType : 'application/octet-stream',
    bytes: num(r.bytes) ?? 0,
    summary: clip(r.summary, 500),
    createdAt,
  };
}

/** Newest first, one per id. */
export function sortSiteFiles(files: SiteFile[]): SiteFile[] {
  const byId = new Map<string, SiteFile>();
  for (const f of files) byId.set(f.id, f);
  return [...byId.values()].sort((a, b) => b.createdAt - a.createdAt || a.id.localeCompare(b.id));
}

/** "bearings-2026-12-17.txt": the name the typed-in bearings are kept under. */
export function bearingsFileName(now: number = Date.now()): string {
  const d = new Date(now);
  const pad = (n: number) => String(n).padStart(2, '0');
  return `bearings-${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}.txt`;
}

/**
 * Whether an overlay that's about to be replaced still needs keeping: it's a picture held in the design (a data: URL,
 * not a map tile link) and no plot plan with its name is in the design's site files yet.
 */
export function overlayNeedsKeeping(bg: { image?: string; source?: string } | null | undefined, files: Pick<SiteFile, 'kind' | 'fileName'>[]): boolean {
  if (!bg || typeof bg.image !== 'string' || !/^data:image\/(png|jpeg|gif|webp|bmp);base64,/.test(bg.image)) return false;
  const names = new Set([(bg.source ?? '').trim(), overlayFileName(bg as { image: string; source?: string })].filter(Boolean));
  return !files.some((f) => f.kind === 'plot-plan' && names.has(f.fileName));
}

/** A file name for an overlay kept from the design: its source name, with an extension that matches the picture. */
export function overlayFileName(bg: { image: string; source?: string }): string {
  const type = /^data:(image\/[a-z]+);/.exec(bg.image)?.[1] ?? 'image/png';
  const ext = type === 'image/jpeg' ? 'jpg' : type.split('/')[1];
  const base = clip(bg.source, 280).trim().replace(/[\\/:]/g, '-') || 'earlier-overlay';
  return /\.[A-Za-z0-9]{2,5}$/.test(base) ? base : `${base}.${ext}`;
}
