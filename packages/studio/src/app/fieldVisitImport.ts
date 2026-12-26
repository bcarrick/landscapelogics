// Importing a Landscape Logics Field visit: unzip its package, open the embedded .landscapelogics design with the normal
// project-file parser, and keep it as a project of its own.
//
// Rules:
//  - One project per visit, whatever the revision: its id is derived from the visit (fieldProjectId), so a second
//    import, another tab or another computer finds the same project instead of making a copy.
//  - A newer revision updates that project in place (applyNewerRevision). If the designer hasn't changed the project
//    since the phone's design was last put in it, the new design replaces it. If they have, their design is kept and
//    only the revision's new photos and media are added, with a note in the activity log. Nothing they made is lost.
//  - Revisions imported before Dec 2026 as projects of their own (importedProjectId(visit, revision)) are left as they are.
//  - Other projects are never overwritten. A visit linked to a CRM project becomes a design for the same client;
//    the linked project only gains one activity entry (keyed by visit revision, so added once), written to its
//    latest saved copy so nothing else in it changes.
// Storage access is injected (ImportDeps) so this runs in the unit tests as well as the app.
import { Unzip, UnzipInflate, unzipSync, strFromU8 } from 'fflate';
import type { Project } from '../model/types';
import type { ActivityEntry } from '../crm/types';
import { defaultProjectCrm, generateQuoteNumber } from '../crm/types';
import { DESIGN_FILE_NAME, parseProjectText } from './projectFile';
import { fieldProjectId, importedProjectId, importedProjectName, type FieldVisit } from '../cloud/fieldVisitModel';

/** Largest design file we'll unpack from a package (guards against ZIP bombs). */
export const MAX_DESIGN_BYTES = 256 * 1024 * 1024;
/** Field's package limit is 200 MB compressed / 400 MB expanded. */
export const MAX_EXPANDED_PACKAGE_BYTES = 400 * 1024 * 1024;
export const MAX_PACKAGE_ARCHIVE_BYTES = 200 * 1024 * 1024;
export const MAX_MANIFEST_BYTES = 16 * 1024 * 1024;
export const MEMORY_PACKAGE_FALLBACK_BYTES = 16 * 1024 * 1024;
export const PACKAGE_STREAM_CHUNK_BYTES = 8 * 1024;
const PACKAGE_PENDING_BYTES = 8 * 1024 * 1024;

const SAFE_ID = /^[A-Za-z0-9._-]{1,200}$/;
const PHOTO_PATH = /^photos\/([A-Za-z0-9._-]{1,200})\.(jpe?g|png|webp)$/i;
const MEMO_PATH = /^memos\/([A-Za-z0-9._-]{1,200})\.(m4a|webm)$/i;
const VIEW3D_PATH = /^3d-orbit\/((?:orbit|flyover)_[a-z0-9_-]+)\.jpg$/i;
const MAP_PATH = /^maps\/([a-z0-9][a-z0-9._-]{0,127})\.(jpe?g|png|webp)$/i;

export type ImportedVisitMediaKind = 'photo' | 'audio' | 'image';
export type ImportedVisitAssetCategory = 'photo' | 'memo' | '3d-orbit' | 'map';

export interface ImportedVisitAsset {
  /** Stable package-local id. Photos retain the original photo id for compatibility. */
  id: string;
  category: ImportedVisitAssetCategory;
  kind: ImportedVisitMediaKind;
  name: string;
  blob: Blob;
  created: number;
  /** Original photo or memo id, when the asset has one in the package manifest. */
  sourceId?: string;
}

export interface ImportedVisitPhoto {
  id: string;
  blob: Blob;
  created: number;
}

export interface ExtractedVisitPackage {
  designText: string;
  /** Every referenced photo, memo, 3D view and job-pack map. */
  assets: ImportedVisitAsset[];
  /** Backwards-compatible view of the photo subset. */
  photos: Array<ImportedVisitPhoto & { name: string }>;
  memos: ImportedVisitAsset[];
  views3d: ImportedVisitAsset[];
  maps: ImportedVisitAsset[];
}

export type VisitPackageSource = Uint8Array | Blob | {
  data: Uint8Array | Blob;
  dispose?(): Promise<void>;
};

interface OpfsWritable {
  write(data: Uint8Array): Promise<void>;
  close(): Promise<void>;
  abort?(): Promise<void>;
}
interface OpfsFile {
  createWritable(): Promise<OpfsWritable>;
  getFile(): Promise<File>;
}
export interface VisitPackageOpfsDirectory {
  getFileHandle(name: string, options: { create: boolean }): Promise<OpfsFile>;
  removeEntry(name: string): Promise<void>;
}
export interface VisitPackageSpool {
  write(data: Uint8Array): Promise<void>;
  close(): Promise<Blob>;
  dispose(): Promise<void>;
  abort(): Promise<void>;
}
export interface VisitPackageSpoolFactory {
  create(name: string, mime?: string): Promise<VisitPackageSpool>;
}

export function createVisitPackageSpoolFactory(options: {
  opfs?: () => Promise<VisitPackageOpfsDirectory | undefined>;
  fallbackBytes?: number;
} = {}): VisitPackageSpoolFactory {
  const fallbackBytes = options.fallbackBytes ?? MEMORY_PACKAGE_FALLBACK_BYTES;
  const provider = options.opfs ?? (async () => {
    const getDirectory = (navigator as typeof navigator & {
      storage?: { getDirectory?: () => Promise<VisitPackageOpfsDirectory> };
    }).storage?.getDirectory;
    return getDirectory ? getDirectory.call(navigator.storage) : undefined;
  });
  let directory: Promise<VisitPackageOpfsDirectory | undefined> | undefined;
  let fallbackUsed = 0;
  return {
    async create(requestedName, mime = 'application/octet-stream') {
      directory ??= provider().catch(() => undefined);
      const root = await directory;
      if (root) {
        const name = `import-${crypto.randomUUID()}-${requestedName.replaceAll(/[^A-Za-z0-9._-]/g, '_')}`;
        const handle = await root.getFileHandle(name, { create: true });
        const writable = await handle.createWritable();
        let finished = false;
        let removed = false;
        const dispose = async () => {
          if (removed) return;
          removed = true;
          await root.removeEntry(name).catch(() => undefined);
        };
        return {
          write: async (data) => writable.write(new Uint8Array(data)),
          close: async () => {
            if (!finished) {
              finished = true;
              await writable.close();
            }
            return handle.getFile();
          },
          dispose,
          abort: async () => {
            if (!finished) {
              finished = true;
              await writable.abort?.().catch(() => undefined);
            }
            await dispose();
          },
        };
      }
      const chunks: Uint8Array<ArrayBuffer>[] = [];
      let bytes = 0;
      let released = false;
      const release = () => {
        if (released) return;
        released = true;
        fallbackUsed -= bytes;
        bytes = 0;
        chunks.length = 0;
      };
      return {
        write: async (data) => {
          if (fallbackUsed + data.byteLength > fallbackBytes) {
            throw new Error(`This browser can only process ${Math.round(fallbackBytes / 1048576)} MB without Origin Private File System (OPFS) support.`);
          }
          const copy = new Uint8Array(data);
          chunks.push(copy);
          bytes += copy.byteLength;
          fallbackUsed += copy.byteLength;
        },
        close: async () => new Blob(chunks, { type: mime }),
        dispose: async () => release(),
        abort: async () => release(),
      };
    },
  };
}

type JsonObject = Record<string, unknown>;
const isObject = (value: unknown): value is JsonObject => !!value && typeof value === 'object' && !Array.isArray(value);

function safeArchivePath(raw: string): string | null {
  const directory = raw.endsWith('/');
  const name = directory ? raw.slice(0, -1) : raw;
  if (!name || /[\x00-\x1f\x7f]/.test(name) || name.includes('\\') || name.startsWith('/') || /^[A-Za-z]:/.test(name)) return null;
  const segments = name.split('/');
  if (segments.some((segment) => !segment || segment === '.' || segment === '..' || /%2e|%2f|%5c/i.test(segment))) return null;
  return segments.join('/');
}

function safeRelativeAssetPath(value: unknown, at: string): string {
  if (typeof value !== 'string') throw new Error(`The visit package ${at} is missing a safe file path.`);
  const name = safeArchivePath(value);
  if (!name || name.endsWith('/')) throw new Error(`The visit package ${at} has an unsafe file path.`);
  return name;
}

function assetMime(name: string): string {
  const ext = name.toLowerCase().split('.').pop();
  if (ext === 'png') return 'image/png';
  if (ext === 'webp') return 'image/webp';
  if (ext === 'm4a') return 'audio/mp4';
  if (ext === 'webm') return 'audio/webm';
  if (ext === 'jpg' || ext === 'jpeg') return 'image/jpeg';
  return 'application/octet-stream';
}

function finiteTimestamp(value: unknown, fallback: number): number {
  return typeof value === 'number' && Number.isFinite(value) ? value : fallback;
}

function parseJson(bytes: Uint8Array | undefined, name: string): JsonObject {
  if (!bytes) throw new Error(`The visit package is missing ${name}.`);
  try {
    const value = JSON.parse(strFromU8(bytes));
    if (!isObject(value)) throw new Error();
    return value;
  } catch {
    throw new Error(`The visit package has an unreadable ${name} manifest.`);
  }
}

function mediaPath(name: string): boolean {
  return PHOTO_PATH.test(name) || MEMO_PATH.test(name) || VIEW3D_PATH.test(name) || MAP_PATH.test(name);
}

function archivedMediaPath(name: string): boolean {
  const segments = name.split('/');
  for (let i = 0; i < segments.length; i++) {
    if (mediaPath(segments.slice(i).join('/'))) return true;
  }
  return false;
}

/** Find and decode the .landscapelogics design and every media file referenced by a visit package. */
export function extractVisitPackage(
  zip: Uint8Array,
  maxBytes = MAX_DESIGN_BYTES,
  fallbackCreated = 0,
  maxExpandedBytes = MEMORY_PACKAGE_FALLBACK_BYTES,
): ExtractedVisitPackage {
  if (zip.byteLength > MEMORY_PACKAGE_FALLBACK_BYTES) {
    throw new Error('The in-memory package fallback is limited to small archives; use the streaming import for larger Field visits.');
  }
  const designs: { name: string; size: number }[] = [];
  const candidates = new Set<string>();
  const seenPaths = new Set<string>();
  let files: Record<string, Uint8Array>;
  let expanded = 0;
  try {
    files = unzipSync(zip, {
      filter: (f) => {
        const safe = safeArchivePath(f.name);
        if (!safe) throw new Error(`The visit package contains an unsafe archive path “${f.name}”.`);
        if (seenPaths.has(safe)) throw new Error(`The visit package contains a duplicate archive path “${f.name}”.`);
        seenPaths.add(safe);
        expanded += f.originalSize;
        if (expanded > maxExpandedBytes) throw new Error('The visit package expands beyond the import limit.');
        const base = safe.split('/').pop() ?? '';
        if (f.name.endsWith('/') || safe.startsWith('__MACOSX/') || base.startsWith('._')) return false;
        const design = DESIGN_FILE_NAME.test(base);
        const metadata = base === 'metadata.json';
        const jobPack = base === 'job-pack.json';
        if (design) {
          if (f.originalSize > maxBytes) throw new Error(`The design in this package is too large to open (${Math.round(f.originalSize / 1048576)} MB).`);
          designs.push({ name: safe, size: f.originalSize });
        } else if (metadata || jobPack || archivedMediaPath(safe)) {
          candidates.add(safe);
        } else {
          return false;
        }
        return true;
      },
    });
  } catch (e) {
    if (e instanceof Error && (
      e.message.startsWith('The design')
      || e.message.startsWith('The visit package')
    )) throw e;
    throw new Error('The visit package isn’t a readable ZIP file.');
  }
  if (designs.length === 0) throw new Error('The visit package doesn’t contain a .landscapelogics design.');
  // Prefer a design at the top of the ZIP; more than one candidate at the same level is ambiguous.
  const depth = (n: string) => n.split('/').length;
  const shallowest = Math.min(...designs.map((d) => depth(d.name)));
  const top = designs.filter((d) => depth(d.name) === shallowest);
  if (top.length > 1) throw new Error(`The visit package contains ${top.length} designs; expected one.`);
  const designName = top[0].name;
  const bytes = files[designName];
  if (!bytes || bytes.length > maxBytes) throw new Error('The design in this package is too large to open.');
  const root = designName.includes('/') ? designName.slice(0, designName.lastIndexOf('/') + 1) : '';
  const metadataName = [...candidates].find((name) => name === `${root}metadata.json`);
  const jobPackName = [...candidates].find((name) => name === `${root}job-pack.json`);
  const assets: ImportedVisitAsset[] = [];
  const referenced = new Set<string>();
  const ids = new Set<string>();
  let validMetadata = false;

  const addAsset = (ref: {
    id: string;
    sourceId?: string;
    category: ImportedVisitAssetCategory;
    kind: ImportedVisitMediaKind;
    name: string;
    created: number;
    pattern: RegExp;
  }) => {
    const name = safeRelativeAssetPath(ref.name, `${ref.category} reference`);
    if (!ref.pattern.test(name)) throw new Error(`The visit package ${ref.category} manifest references an invalid file “${name}”.`);
    if (!SAFE_ID.test(ref.id) || ids.has(ref.id)) throw new Error(`The visit package repeats or has an invalid ${ref.category} asset id “${ref.id}”.`);
    const archiveName = `${root}${name}`;
    const data = files[archiveName];
    if (!data) throw new Error(`The visit package is missing ${ref.category} asset “${name}”.`);
    ids.add(ref.id);
    referenced.add(archiveName);
    assets.push({
      id: ref.id,
      sourceId: ref.sourceId,
      category: ref.category,
      kind: ref.kind,
      name,
      created: ref.created,
      blob: new Blob([Uint8Array.from(data)], { type: assetMime(name) }),
    });
  };

  let fieldVisit: JsonObject | undefined;
  if (metadataName) {
    try {
      const metadata = parseJson(files[metadataName], 'metadata.json');
      if (isObject(metadata.fieldVisit)) {
        fieldVisit = metadata.fieldVisit;
        validMetadata = true;
      }
    } catch (e) {
      // A damaged optional photo manifest did not prevent design-only imports before package media was supported.
      // Keep that compatibility for packages which contain no other referenced media.
      const hasNonPhotoMedia = [...candidates].some((name) => {
        if (!name.startsWith(root)) return false;
        const relative = name.slice(root.length);
        return mediaPath(relative) && !PHOTO_PATH.test(relative);
      });
      if (hasNonPhotoMedia) throw e;
    }
  }

  if (validMetadata && fieldVisit) {
    const photos = fieldVisit.photos;
    if (photos !== undefined && !Array.isArray(photos)) throw new Error('The visit package metadata.json photos manifest isn’t a list.');
    for (const [index, value] of (Array.isArray(photos) ? photos : []).entries()) {
      if (!isObject(value) || typeof value.id !== 'string' || !SAFE_ID.test(value.id)) {
        throw new Error(`The visit package metadata.json photo ${index + 1} has an invalid id.`);
      }
      const name = safeRelativeAssetPath(value.file, `photo ${index + 1}`);
      const match = PHOTO_PATH.exec(name);
      if (!match || match[1] !== value.id) throw new Error(`The visit package photo “${value.id}” doesn’t match its manifest file.`);
      addAsset({
        id: value.id,
        sourceId: value.id,
        category: 'photo',
        kind: 'photo',
        name,
        created: finiteTimestamp(value.created, fallbackCreated),
        pattern: PHOTO_PATH,
      });
    }

    const notes = fieldVisit.notes;
    if (notes !== undefined && !Array.isArray(notes)) throw new Error('The visit package metadata.json memos manifest isn’t a list.');
    for (const [index, value] of (Array.isArray(notes) ? notes : []).entries()) {
      if (!isObject(value) || typeof value.id !== 'string' || !SAFE_ID.test(value.id)) {
        throw new Error(`The visit package metadata.json memo ${index + 1} has an invalid id.`);
      }
      if (value.file === undefined || value.file === null) continue;
      const name = safeRelativeAssetPath(value.file, `memo ${index + 1}`);
      const match = MEMO_PATH.exec(name);
      if (!match || match[1] !== value.id) throw new Error(`The visit package memo “${value.id}” doesn’t match its manifest file.`);
      addAsset({
        id: `memo-${value.id}`,
        sourceId: value.id,
        category: 'memo',
        kind: 'audio',
        name,
        created: finiteTimestamp(value.created, finiteTimestamp(fieldVisit.updated, fallbackCreated)),
        pattern: MEMO_PATH,
      });
    }

    const views3d = fieldVisit.views3d;
    if (views3d !== undefined && !Array.isArray(views3d)) throw new Error('The visit package metadata.json 3D views manifest isn’t a list.');
    for (const [setIndex, set] of (Array.isArray(views3d) ? views3d : []).entries()) {
      if (!isObject(set) || !Array.isArray(set.views)) throw new Error(`The visit package metadata.json 3D view set ${setIndex + 1} isn’t a list.`);
      for (const [index, value] of set.views.entries()) {
        if (!isObject(value)) throw new Error(`The visit package metadata.json 3D view ${setIndex + 1}.${index + 1} is invalid.`);
        const name = safeRelativeAssetPath(value.file, `3D view ${setIndex + 1}.${index + 1}`);
        const match = VIEW3D_PATH.exec(name);
        if (!match) throw new Error(`The visit package 3D view manifest references an invalid file “${name}”.`);
        addAsset({
          id: `3d-${match[1]}`,
          category: '3d-orbit',
          kind: 'image',
          name,
          created: finiteTimestamp(set.captured, finiteTimestamp(fieldVisit.updated, fallbackCreated)),
          pattern: VIEW3D_PATH,
        });
      }
    }
  } else {
    // Legacy packages written before Studio started reading the full manifest still get their photos by file name.
    for (const archiveName of candidates) {
      if (!archiveName.startsWith(root)) continue;
      const name = archiveName.slice(root.length);
      const match = PHOTO_PATH.exec(name);
      if (!match) continue;
      addAsset({
        id: match[1],
        sourceId: match[1],
        category: 'photo',
        kind: 'photo',
        name,
        created: fallbackCreated,
        pattern: PHOTO_PATH,
      });
    }
  }

  if (jobPackName) {
    const jobPack = parseJson(files[jobPackName], 'job-pack.json');
    const tiles = jobPack.tiles;
    if (!Array.isArray(tiles)) throw new Error('The visit package job-pack.json tiles manifest isn’t a list.');
    const paths = new Set<string>();
    for (const [index, value] of tiles.entries()) {
      if (!isObject(value) || typeof value.id !== 'string' || !SAFE_ID.test(value.id)) {
        throw new Error(`The visit package job-pack.json tile ${index + 1} has an invalid id.`);
      }
      const name = safeRelativeAssetPath(value.file, `map tile ${index + 1}`);
      if (!MAP_PATH.test(name)) throw new Error(`The visit package job-pack.json tile “${value.id}” has an invalid map file.`);
      if (paths.has(name)) throw new Error(`The visit package job-pack.json repeats map file “${name}”.`);
      paths.add(name);
      addAsset({
        id: `map-${value.id}`,
        sourceId: value.id,
        category: 'map',
        kind: 'image',
        name,
        created: finiteTimestamp(jobPack.savedAt, fallbackCreated),
        pattern: MAP_PATH,
      });
    }
  }

  for (const archiveName of candidates) {
    if (!archiveName.startsWith(root)) continue;
    const relative = archiveName.slice(root.length);
    if (mediaPath(relative) && !referenced.has(archiveName)) {
      throw new Error(`The visit package has unreferenced media asset “${relative}”.`);
    }
  }

  const photos = assets
    .filter((asset) => asset.category === 'photo')
    .map(({ id, name, blob, created }) => ({ id, name, blob, created }));
  return {
    designText: strFromU8(bytes),
    assets,
    photos,
    memos: assets.filter((asset) => asset.category === 'memo'),
    views3d: assets.filter((asset) => asset.category === '3d-orbit'),
    maps: assets.filter((asset) => asset.category === 'map'),
  };
}

/** Backwards-compatible design-only helper used by package checks and callers. */
export function extractDesignText(zip: Uint8Array, maxBytes = MAX_DESIGN_BYTES): string {
  return extractVisitPackage(zip, maxBytes).designText;
}

export type ImportedVisitAssetReference = Omit<ImportedVisitAsset, 'blob'>;

export interface InspectedVisitPackage {
  designText: string;
  root: string;
  archiveNames: Set<string>;
  assets: ImportedVisitAssetReference[];
  photoIds: string[];
}

interface ArchiveWalkTarget {
  name: string;
  maxBytes?: number;
  onComplete(blob: Blob, dispose: () => Promise<void>): Promise<void>;
}

interface ArchiveWalkOptions {
  chunkBytes?: number;
  spoolFactory?: VisitPackageSpoolFactory;
  maxCompressedBytes?: number;
  maxExpandedBytes?: number;
}

function packageBytes(source: VisitPackageSource): Uint8Array | Blob {
  return source instanceof Blob || source instanceof Uint8Array ? source : source.data;
}

async function walkVisitArchive(
  source: VisitPackageSource,
  select: (name: string, file: { originalSize?: number }) => ArchiveWalkTarget | null,
  options: ArchiveWalkOptions = {},
  observe?: (name: string) => void,
): Promise<void> {
  const data = packageBytes(source);
  const size = data instanceof Blob ? data.size : data.byteLength;
  const maxCompressed = options.maxCompressedBytes ?? MAX_PACKAGE_ARCHIVE_BYTES;
  const maxExpanded = options.maxExpandedBytes ?? MAX_EXPANDED_PACKAGE_BYTES;
  if (size > maxCompressed) throw new Error(`The visit package is too large to import (${Math.round(size / 1048576)} MB).`);
  const factory = options.spoolFactory ?? createVisitPackageSpoolFactory();
  const chunkBytes = Math.max(1, options.chunkBytes ?? PACKAGE_STREAM_CHUNK_BYTES);
  const seen = new Set<string>();
  const spools = new Set<VisitPackageSpool>();
  let declaredExpanded = 0;
  let actualExpanded = 0;
  let pendingBytes = 0;
  let failure: unknown;
  let writes = Promise.resolve();
  const unzip = new Unzip((file) => {
    if (failure) return;
    const name = safeArchivePath(file.name);
    if (!name) {
      failure = new Error(`The visit package contains an unsafe archive path “${file.name}”.`);
      return;
    }
    if (seen.has(name)) {
      failure = new Error(`The visit package contains a duplicate archive path “${name}”.`);
      return;
    }
    seen.add(name);
    if (file.name.endsWith('/')) return;
    observe?.(name);
    if (file.originalSize !== undefined) declaredExpanded += file.originalSize;
    if (declaredExpanded > maxExpanded) {
      failure = new Error('The visit package expands beyond the import limit.');
      return;
    }
    let target: ArchiveWalkTarget | null;
    try {
      target = select(name, { originalSize: file.originalSize });
    } catch (error) {
      failure = error;
      return;
    }
    const ready = target ? factory.create(target.name, assetMime(name)) : null;
    if (ready) {
      const tracked: VisitPackageSpool = {
        write: async (chunk) => (await ready).write(chunk),
        close: async () => (await ready).close(),
        dispose: async () => (await ready).dispose(),
        abort: async () => {
          const spool = await ready.catch(() => undefined);
          if (spool) await spool.abort();
        },
      };
      spools.add(tracked);
    }
    let targetBytes = 0;
    file.ondata = (error, chunk, final) => {
      if (error) { failure ??= error; return; }
      if ((chunk?.byteLength ?? 0) + pendingBytes > PACKAGE_PENDING_BYTES) {
        failure ??= new Error('The visit package reader exceeded its bounded chunk queue.');
      }
      const copy = !failure && chunk?.byteLength ? new Uint8Array(chunk) : undefined;
      if (copy) {
        actualExpanded += copy.byteLength;
        targetBytes += copy.byteLength;
        pendingBytes += copy.byteLength;
        if (actualExpanded > maxExpanded) failure ??= new Error('The visit package expands beyond the import limit.');
        if (target?.maxBytes !== undefined && targetBytes > target.maxBytes) {
          failure ??= new Error(`The ${DESIGN_FILE_NAME.test(target.name) ? 'design' : 'manifest'} in this package is too large to open.`);
        }
        if (pendingBytes > PACKAGE_PENDING_BYTES) failure ??= new Error('The visit package reader exceeded its bounded chunk queue.');
      }
      writes = writes.then(async () => {
        if (failure) throw failure;
        if (target && copy) await (await ready)!.write(copy);
        if (copy) pendingBytes -= copy.byteLength;
        if (target && final) {
          const blob = await (await ready)!.close();
          await target.onComplete(blob, () => (ready as Promise<VisitPackageSpool>).then((spool) => spool.dispose()));
        }
      }).catch((error) => {
        failure ??= error;
      });
    };
    file.start();
  });
  unzip.register(UnzipInflate);
  try {
    for (let offset = 0; offset < size; offset += chunkBytes) {
      if (failure) throw failure;
      const end = Math.min(size, offset + chunkBytes);
      const chunk = data instanceof Blob
        ? new Uint8Array(await data.slice(offset, end).arrayBuffer())
        : data.subarray(offset, end);
      unzip.push(chunk, end === size);
      await writes;
      if (failure) throw failure;
    }
    await writes;
    if (failure) throw failure;
  } catch (error) {
    await Promise.all([...spools].map((spool) => spool.abort().catch(() => undefined)));
    if (error instanceof FieldVisitImportCancelled) throw error;
    if (error instanceof Error && (
      error.message.startsWith('The visit package')
      || error.message.startsWith('The design')
      || error.message.startsWith('The manifest')
      || error.message.startsWith('This browser can only process')
    )) throw error;
    throw new Error('The visit package isn’t a readable ZIP file.');
  }
}

function referencesFromManifests(
  root: string,
  metadata: JsonObject | undefined,
  jobPack: JsonObject | undefined,
  archiveNames: Set<string>,
  fallbackCreated: number,
): ImportedVisitAssetReference[] {
  const assets: ImportedVisitAssetReference[] = [];
  const referenced = new Set<string>();
  const ids = new Set<string>();
  const fieldVisit = isObject(metadata?.fieldVisit) ? metadata.fieldVisit : undefined;
  const add = (ref: ImportedVisitAssetReference) => {
    const archiveName = `${root}${ref.name}`;
    if (!SAFE_ID.test(ref.id) || ids.has(ref.id)) throw new Error(`The visit package repeats or has an invalid ${ref.category} asset id “${ref.id}”.`);
    if (!archiveNames.has(archiveName)) throw new Error(`The visit package is missing ${ref.category} asset “${ref.name}”.`);
    ids.add(ref.id);
    referenced.add(archiveName);
    assets.push(ref);
  };
  if (fieldVisit) {
    const photos = fieldVisit.photos;
    if (photos !== undefined && !Array.isArray(photos)) throw new Error('The visit package metadata.json photos manifest isn’t a list.');
    for (const [index, value] of (Array.isArray(photos) ? photos : []).entries()) {
      if (!isObject(value) || typeof value.id !== 'string' || !SAFE_ID.test(value.id)) throw new Error(`The visit package metadata.json photo ${index + 1} has an invalid id.`);
      const name = safeRelativeAssetPath(value.file, `photo ${index + 1}`);
      const match = PHOTO_PATH.exec(name);
      if (!match || match[1] !== value.id) throw new Error(`The visit package photo “${value.id}” doesn’t match its manifest file.`);
      add({ id: value.id, sourceId: value.id, category: 'photo', kind: 'photo', name, created: finiteTimestamp(value.created, fallbackCreated) });
    }
    const notes = fieldVisit.notes;
    if (notes !== undefined && !Array.isArray(notes)) throw new Error('The visit package metadata.json memos manifest isn’t a list.');
    for (const [index, value] of (Array.isArray(notes) ? notes : []).entries()) {
      if (!isObject(value) || typeof value.id !== 'string' || !SAFE_ID.test(value.id)) throw new Error(`The visit package metadata.json memo ${index + 1} has an invalid id.`);
      if (value.file === undefined || value.file === null) continue;
      const name = safeRelativeAssetPath(value.file, `memo ${index + 1}`);
      const match = MEMO_PATH.exec(name);
      if (!match || match[1] !== value.id) throw new Error(`The visit package memo “${value.id}” doesn’t match its manifest file.`);
      add({ id: `memo-${value.id}`, sourceId: value.id, category: 'memo', kind: 'audio', name, created: finiteTimestamp(value.created, finiteTimestamp(fieldVisit.updated, fallbackCreated)) });
    }
    const views = fieldVisit.views3d;
    if (views !== undefined && !Array.isArray(views)) throw new Error('The visit package metadata.json 3D views manifest isn’t a list.');
    for (const [setIndex, set] of (Array.isArray(views) ? views : []).entries()) {
      if (!isObject(set) || !Array.isArray(set.views)) throw new Error(`The visit package metadata.json 3D view set ${setIndex + 1} isn’t a list.`);
      for (const [index, value] of set.views.entries()) {
        if (!isObject(value)) throw new Error(`The visit package metadata.json 3D view ${setIndex + 1}.${index + 1} is invalid.`);
        const name = safeRelativeAssetPath(value.file, `3D view ${setIndex + 1}.${index + 1}`);
        const match = VIEW3D_PATH.exec(name);
        if (!match) throw new Error(`The visit package 3D view manifest references an invalid file “${name}”.`);
        add({ id: `3d-${match[1]}`, category: '3d-orbit', kind: 'image', name, created: finiteTimestamp(set.captured, finiteTimestamp(fieldVisit.updated, fallbackCreated)) });
      }
    }
  } else {
    for (const archiveName of archiveNames) {
      if (!archiveName.startsWith(root)) continue;
      const name = archiveName.slice(root.length);
      const match = PHOTO_PATH.exec(name);
      if (match) add({ id: match[1], sourceId: match[1], category: 'photo', kind: 'photo', name, created: fallbackCreated });
    }
  }
  if (jobPack) {
    if (!Array.isArray(jobPack.tiles)) throw new Error('The visit package job-pack.json tiles manifest isn’t a list.');
    const paths = new Set<string>();
    for (const [index, value] of jobPack.tiles.entries()) {
      if (!isObject(value) || typeof value.id !== 'string' || !SAFE_ID.test(value.id)) throw new Error(`The visit package job-pack.json tile ${index + 1} has an invalid id.`);
      const name = safeRelativeAssetPath(value.file, `map tile ${index + 1}`);
      if (!MAP_PATH.test(name)) throw new Error(`The visit package job-pack.json tile “${value.id}” has an invalid map file.`);
      if (paths.has(name)) throw new Error('The visit package job-pack.json repeats a map file.');
      paths.add(name);
      add({ id: `map-${value.id}`, sourceId: value.id, category: 'map', kind: 'image', name, created: finiteTimestamp(jobPack.savedAt, fallbackCreated) });
    }
  }
  for (const archiveName of archiveNames) {
    if (!archiveName.startsWith(root)) continue;
    const relative = archiveName.slice(root.length);
    if (mediaPath(relative) && !referenced.has(archiveName)) throw new Error(`The visit package has unreferenced media asset “${relative}”.`);
  }
  return assets;
}

/** Incrementally inspect a downloaded archive without retaining the expanded package in JavaScript memory. */
export async function inspectVisitPackage(
  source: VisitPackageSource,
  options: ArchiveWalkOptions & { fallbackCreated?: number; maxDesignBytes?: number } = {},
): Promise<InspectedVisitPackage> {
  const texts = new Map<string, { blob: Blob; dispose(): Promise<void> }>();
  const designs: string[] = [];
  const archiveNames = new Set<string>();
  const factory = options.spoolFactory ?? createVisitPackageSpoolFactory();
  const select = (name: string): ArchiveWalkTarget | null => {
    const base = name.split('/').pop() ?? '';
    if (!DESIGN_FILE_NAME.test(base) && base !== 'metadata.json' && base !== 'job-pack.json') return null;
    if (DESIGN_FILE_NAME.test(base)) designs.push(name);
    const maxBytes = DESIGN_FILE_NAME.test(base) ? (options.maxDesignBytes ?? MAX_DESIGN_BYTES) : MAX_MANIFEST_BYTES;
    return {
      name,
      maxBytes,
      onComplete: async (blob, dispose) => {
        texts.set(name, { blob, dispose });
      },
    };
  };
  await walkVisitArchive(source, select, { ...options, spoolFactory: factory }, (name) => archiveNames.add(name));
  const disposeAll = async () => Promise.all([...texts.values()].map(({ dispose }) => dispose().catch(() => undefined))).then(() => undefined);
  try {
    if (!designs.length) throw new Error('The visit package doesn’t contain a .landscapelogics design.');
    const depth = (name: string) => name.split('/').length;
    const shallow = Math.min(...designs.map(depth));
    const top = designs.filter((name) => depth(name) === shallow);
    if (top.length > 1) throw new Error(`The visit package contains ${top.length} designs; expected one.`);
    const designName = top[0];
    const root = designName.includes('/') ? designName.slice(0, designName.lastIndexOf('/') + 1) : '';
    const designRecord = texts.get(designName);
    if (!designRecord) throw new Error('The visit package doesn’t contain a readable .landscapelogics design.');
    const designText = await designRecord.blob.text();
    const readJson = async (name: string) => {
      const record = texts.get(`${root}${name}`);
      if (!record) return undefined;
      return parseJson(new Uint8Array(await record.blob.arrayBuffer()), name);
    };
    const metadata = await readJson('metadata.json');
    const jobPack = await readJson('job-pack.json');
    const assets = referencesFromManifests(root, metadata, jobPack, archiveNames, options.fallbackCreated ?? 0);
    return {
      designText,
      root,
      archiveNames,
      assets,
      photoIds: assets.filter((asset) => asset.category === 'photo').map((asset) => asset.id),
    };
  } finally {
    await disposeAll();
  }
}

/** Stream every referenced asset and hand it to persistence before moving to the next entry. */
export async function streamVisitPackageAssets(
  source: VisitPackageSource,
  inspection: InspectedVisitPackage,
  onAsset: (asset: ImportedVisitAsset) => Promise<void>,
  options: ArchiveWalkOptions = {},
): Promise<void> {
  const refs = new Map(inspection.assets.map((asset) => [`${inspection.root}${asset.name}`, asset]));
  const seen = new Set<string>();
  let completed = 0;
  await walkVisitArchive(source, (name) => {
    const ref = refs.get(name);
    if (!ref) return null;
    seen.add(name);
    return {
      name,
      onComplete: async (blob, dispose) => {
        try {
          await onAsset({ ...ref, blob });
          completed++;
        } finally {
          await dispose().catch(() => undefined);
        }
      },
    };
  }, options);
  if (completed !== inspection.assets.length || seen.size !== refs.size) {
    const missing = [...refs.keys()].find((name) => !seen.has(name));
    throw new Error(`The retained visit package is missing asset “${missing?.slice(inspection.root.length) ?? 'unknown'}”.`);
  }
}

export interface ImportDeps {
  /** The account UID whose storage and package folder these dependencies target. */
  accountId?: string;
  /** Distinguishes two sessions that happen to use the same UID after switching accounts. */
  sessionKey?: string | number;
  /** Invalidated when the UI selects another account; all asynchronous steps stop at the next await. */
  isActive?(): boolean;
  signal?: AbortSignal;
  /** A saved project in this account, or null. */
  getProject(id: string): Promise<Project | null>;
  /** The visit's package ZIP. The signal is forwarded when the downloader supports cancellation. */
  download(visit: FieldVisit, signal?: AbortSignal): Promise<VisitPackageSource>;
  /** Test/browser injection for OPFS-backed temporary extraction files. */
  archiveSpoolFactory?: VisitPackageSpoolFactory;
  archiveChunkBytes?: number;
  /** Save a brand-new project (never called for an id that already exists). */
  saveNewProject(p: Project, signal?: AbortSignal): Promise<void>;
  /**
   * Put a newer revision into the visit's existing project, only if the saved copy's `modified` is still
   * `expectedModified` (otherwise false, and nothing is written). Without it, newer revisions aren't applied.
   */
  replaceProject?(p: Project, expectedModified: number, signal?: AbortSignal): Promise<boolean>;
  /** Whether the project is open in the editor right now; a newer revision waits until it's closed. */
  isOpen?(projectId: string): boolean;
  /** Add an activity to a saved project unless one with the same id is already there. */
  addActivityOnce(projectId: string, entry: ActivityEntry, signal?: AbortSignal): Promise<void>;
  /** Attach a package asset to the project's account-bound local media library. */
  attachMedia?(
    projectId: string,
    asset: { id: string; mediaId?: string; kind: ImportedVisitMediaKind; blob: Blob; created: number },
    name: string,
    signal?: AbortSignal,
  ): Promise<void>;
  /** Existing project media, used to hydrate a cloud-synced Field project on another Studio device. */
  listMedia?(projectId: string): Promise<Array<{ id: string }>>;
  /** Persist the upgraded lightweight manifest ref without replacing any project fields. */
  updateMediaReference?(
    projectId: string,
    reference: Pick<NonNullable<Project['fieldVisit']>, 'assetIds' | 'photoIds'>,
    signal?: AbortSignal,
  ): Promise<void>;
  now?(): number;
}

export type ImportResult =
  | { status: 'imported' | 'already-imported'; project: Project }
  /** A newer revision reached the visit's project. `designKept`: the designer had changed it, so only media was added. */
  | { status: 'updated'; project: Project; revision: number; designKept: boolean; addedPhotos: number };

/** A newer revision couldn't go in yet (its project is open, or changed while downloading); try again later. */
export class FieldVisitUpdateDeferred extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'FieldVisitUpdateDeferred';
  }
}

export class FieldVisitImportCancelled extends Error {
  constructor() {
    super('The Field visit import was cancelled because the account changed.');
    this.name = 'FieldVisitImportCancelled';
  }
}

function assertImportActive(deps: Pick<ImportDeps, 'isActive' | 'signal'>) {
  if (deps.signal?.aborted || deps.isActive?.() === false) throw new FieldVisitImportCancelled();
}

async function awaitImport<T>(deps: ImportDeps, job: Promise<T>): Promise<T> {
  const result = await job;
  assertImportActive(deps);
  return result;
}

export interface OwnedImportResult<T> {
  value: T;
  dispose(): Promise<void>;
}

/**
 * Await a disposable result and take ownership before checking cancellation.
 *
 * A post-resolution cancellation check cannot safely sit in `awaitImport`: that
 * would reject before a caller can receive (and dispose) the resolved resource.
 */
export async function awaitImportOwned<T>(
  deps: Pick<ImportDeps, 'isActive' | 'signal'>,
  job: Promise<T>,
  dispose: (value: T) => void | Promise<void>,
): Promise<OwnedImportResult<T>> {
  const value = await job;
  let disposed = false;
  const owned: OwnedImportResult<T> = {
    value,
    dispose: async () => {
      if (disposed) return;
      disposed = true;
      await dispose(value);
    },
  };
  try {
    assertImportActive(deps);
    return owned;
  } catch (error) {
    await owned.dispose().catch(() => undefined);
    throw error;
  }
}

export function linkedActivityId(visit: Pick<FieldVisit, 'id' | 'revision'>): string {
  return `act_${importedProjectId(visit.id, visit.revision).slice(4)}`;
}

export function fieldPhotoMediaId(projectId: string, photoId: string): string {
  return `field-photo-${projectId}-${photoId}`;
}

export function fieldAssetMediaId(projectId: string, assetId: string): string {
  return `field-asset-${projectId}-${assetId}`;
}

export function fieldVisitAssetMediaId(projectId: string, asset: Pick<ImportedVisitAsset, 'id' | 'category' | 'sourceId'>): string {
  return asset.category === 'photo'
    ? fieldPhotoMediaId(projectId, asset.sourceId ?? asset.id)
    : fieldAssetMediaId(projectId, asset.id);
}

/** Build the project for a visit from its design text (pure: no storage). */
export function projectFromVisit(
  visit: FieldVisit,
  designText: string,
  linked: Project | null,
  now: number,
  photoIds: string[] = [],
  assetIds: string[] = photoIds,
): Project {
  const p = parseProjectText(designText);
  const id = fieldProjectId(visit.id);
  const base = defaultProjectCrm(id);
  const own = p.crm ?? base;
  p.id = id;
  p.name = importedProjectName(visit);
  p.created = now;
  p.modified = now;
  p.fieldVisit = {
    visitId: visit.id,
    revision: visit.revision,
    packageId: visit.packageId,
    photoIds: [...new Set(photoIds)],
    assetIds: [...new Set(assetIds)],
    linkedProjectId: visit.projectId,
    importedAt: now,
    appliedModified: now,
  };
  const lc = linked?.crm;
  p.crm = {
    ...own,
    // A new design gets its own quote number and history, even if the phone embedded the linked project's.
    quoteNumber: generateQuoteNumber(id),
    activities: [
      {
        id: linkedActivityId(visit),
        date: now,
        kind: 'visit',
        text: `Imported from field visit “${visit.title || 'Untitled'}” (revision ${visit.revision})${linked ? `, linked to “${linked.name}”` : ''}`,
      },
    ],
    revisions: own.revisions ?? [],
    ...(lc ? { clientId: lc.clientId ?? own.clientId, status: lc.status ?? own.status, leadSource: lc.leadSource ?? own.leadSource, budgetRange: lc.budgetRange ?? own.budgetRange, budgetTarget: lc.budgetTarget ?? own.budgetTarget } : {}),
  };
  if (linked) {
    // Fill in client details the design doesn't have from the linked project.
    for (const k of ['client', 'clientPhone', 'clientEmail', 'address'] as const) {
      if (!p.info[k] && linked.info[k]) (p.info as Record<string, unknown>)[k] = linked.info[k];
    }
  }
  return p;
}

function safeIds(ids: unknown): string[] {
  return Array.isArray(ids)
    ? [...new Set(ids.filter((id): id is string => typeof id === 'string' && SAFE_ID.test(id)))]
    : [];
}

async function hydrateFieldAssets(
  project: Project,
  visit: FieldVisit,
  deps: ImportDeps,
  supplied?: InspectedVisitArchive,
): Promise<void> {
  const origin = project.fieldVisit;
  const photoIds = safeIds(origin?.photoIds);
  const legacyReference = !Array.isArray(origin?.assetIds);
  const discoverLegacyAssets = legacyReference && !!deps.updateMediaReference;
  const expectedIds = [...new Set([...safeIds(origin?.assetIds), ...photoIds])];
  const photoSet = new Set(photoIds);
  if (!origin || !deps.attachMedia) return;
  assertImportActive(deps);
  const local = deps.listMedia ? await awaitImport(deps, deps.listMedia(project.id)) : [];
  const localIds = new Set(local.map((item) => item.id));
  const expectedMediaIds = new Map(expectedIds.map((id) => [
    id,
    photoSet.has(id) ? fieldPhotoMediaId(project.id, id) : fieldAssetMediaId(project.id, id),
  ]));
  const missing = expectedIds.filter((id) => !localIds.has(expectedMediaIds.get(id)!));
  if (!missing.length && !discoverLegacyAssets && !supplied) return;

  assertImportActive(deps);
  const archive = supplied ?? await openInspectedVisitArchive(visit, deps);
  const ownArchive = !supplied;
  try {
    const assets = new Map(archive.inspection.assets.map((asset) => [asset.id, asset]));
    const packagePhotoIds = archive.inspection.photoIds;
    const packageAssetIds = archive.inspection.assets.map((asset) => asset.id);
    const wanted = new Set<string>();
    if (discoverLegacyAssets) packageAssetIds.forEach((id) => wanted.add(id));
    else missing.forEach((id) => wanted.add(id));
    const assetsToAttach = wanted.size
      ? { ...archive.inspection, assets: archive.inspection.assets.filter((asset) => wanted.has(asset.id)) }
      : { ...archive.inspection, assets: [] };
    if (assetsToAttach.assets.length) {
      await streamVisitPackageAssets(archive.source, assetsToAttach, async (asset) => {
        assertImportActive(deps);
        await awaitImport(deps, deps.attachMedia!(project.id, {
          id: asset.id,
          mediaId: fieldVisitAssetMediaId(project.id, asset),
          kind: asset.kind,
          blob: asset.blob,
          created: asset.created,
        }, asset.name, deps.signal));
      }, importArchiveOptions(deps));
    }
    for (const id of missing) {
      if (!assets.has(id)) throw new Error(`The retained Field package is missing asset “${id}”.`);
    }
    if (deps.updateMediaReference && (
      legacyReference
      || packageAssetIds.some((id) => !expectedIds.includes(id))
      || packagePhotoIds.some((id) => !photoIds.includes(id))
    )) {
      assertImportActive(deps);
      await awaitImport(deps, deps.updateMediaReference(project.id, {
        assetIds: packageAssetIds,
        photoIds: packagePhotoIds,
      }, deps.signal));
      project.fieldVisit = {
        ...project.fieldVisit!,
        assetIds: packageAssetIds,
        photoIds: packagePhotoIds,
      };
    }
  } finally {
    if (ownArchive) await archive.dispose();
  }
}

interface InspectedVisitArchive {
  source: VisitPackageSource;
  inspection: InspectedVisitPackage;
  dispose(): Promise<void>;
}

function importArchiveOptions(deps: ImportDeps): ArchiveWalkOptions {
  return { spoolFactory: deps.archiveSpoolFactory, chunkBytes: deps.archiveChunkBytes };
}

async function openInspectedVisitArchive(visit: FieldVisit, deps: ImportDeps): Promise<InspectedVisitArchive> {
  assertImportActive(deps);
  let owned: OwnedImportResult<VisitPackageSource> | undefined;
  let transferred = false;
  try {
    owned = await awaitImportOwned(
      deps,
      deps.download(visit, deps.signal),
      async (downloaded) => {
        if (!(downloaded instanceof Blob) && !(downloaded instanceof Uint8Array)) {
          await downloaded.dispose?.();
        }
      },
    );
    const downloaded = owned.value;
    const inspection = await inspectVisitPackage(downloaded, {
      ...importArchiveOptions(deps),
      fallbackCreated: visit.updatedAt ?? 0,
    });
    assertImportActive(deps);
    const archive = { source: packageBytes(downloaded), inspection, dispose: owned.dispose };
    transferred = true;
    return archive;
  } finally {
    if (!transferred) await owned?.dispose();
  }
}

/** The "New from Field" notice for an import this device just did (another device's import shows only its dot). */
export function fieldArrivalNotice(res: ImportResult): string | null {
  const name = res.project.name;
  if (res.status === 'imported') return `New from Field: “${name}” is in your projects`;
  if (res.status !== 'updated') return null;
  const photos = res.addedPhotos ? ` with ${res.addedPhotos} new photo${res.addedPhotos === 1 ? '' : 's'}` : '';
  return res.designKept
    ? `New from Field: revision ${res.revision} of “${name}” arrived${photos}. Your design changes were kept.`
    : `New from Field: “${name}” was updated${photos}`;
}

/** Whether the designer changed the visit's project since the phone's design was last put in it. */
export function designChangedSinceField(project: Project): boolean {
  const origin = project.fieldVisit;
  if (!origin) return true;
  const applied = origin.appliedModified ?? origin.importedAt;
  return !(typeof applied === 'number' && Number.isFinite(applied)) || project.modified > applied;
}

/**
 * The visit's project with a newer revision in it (pure). `stamp` is the new `modified`: derived from the saved copy
 * and the visit, so two computers applying the same revision write the same time and sync sees no clash.
 */
export function projectWithRevision(
  existing: Project,
  visit: FieldVisit,
  designText: string,
  linked: Project | null,
  photoIds: string[],
  assetIds: string[],
): { project: Project; designKept: boolean; addedPhotos: number } {
  const origin = existing.fieldVisit!;
  const stamp = Math.max(existing.modified + 1, visit.updatedAt ?? 0);
  const designKept = designChangedSinceField(existing);
  const hadPhotos = new Set(origin.photoIds ?? []);
  const addedPhotos = [...new Set(photoIds)].filter((id) => !hadPhotos.has(id)).length;
  const title = visit.title || 'Untitled';
  const photosText = addedPhotos ? `${addedPhotos} new photo${addedPhotos === 1 ? '' : 's'}` : '';
  const entry: ActivityEntry = {
    id: linkedActivityId(visit),
    date: stamp,
    kind: 'visit',
    text: designKept
      ? `Field visit “${title}” revision ${visit.revision} arrived${photosText ? ` with ${photosText}` : ''}. Your design changes were kept; the phone’s updated sketch wasn’t applied.`
      : `Updated from field visit “${title}” (revision ${visit.revision})${photosText ? `: ${photosText}` : ''}`,
  };
  const crm = { ...defaultProjectCrm(existing.id), ...(existing.crm ?? {}) };
  crm.activities = [entry, ...(crm.activities ?? []).filter((a) => a.id !== entry.id)];
  if (designKept) {
    return {
      designKept,
      addedPhotos,
      project: {
        ...existing,
        modified: stamp,
        crm,
        fieldVisit: {
          ...origin,
          revision: visit.revision,
          packageId: visit.packageId,
          // The revision's package is the only one kept in the cloud, so the reference follows it. Media already on
          // this device from earlier revisions stays in the project's library.
          photoIds: [...new Set(photoIds)],
          assetIds: [...new Set(assetIds)],
        },
      },
    };
  }
  const fresh = projectFromVisit(visit, designText, linked, stamp, photoIds, assetIds);
  const info = { ...fresh.info };
  for (const [k, v] of Object.entries(existing.info ?? {})) {
    if (typeof v === 'string' && v) (info as Record<string, string>)[k] = v;
  }
  return {
    designKept,
    addedPhotos,
    project: {
      ...fresh,
      id: existing.id,
      name: existing.name,
      created: existing.created,
      modified: stamp,
      info,
      crm,
      fieldVisit: { ...fresh.fieldVisit!, importedAt: origin.importedAt, appliedModified: stamp },
    },
  };
}

async function applyNewerRevision(existing: Project, visit: FieldVisit, deps: ImportDeps): Promise<ImportResult> {
  if (!deps.replaceProject) {
    await hydrateFieldAssets(existing, visit, deps);
    return { status: 'already-imported', project: existing };
  }
  if (deps.isOpen?.(existing.id)) throw new FieldVisitUpdateDeferred(`“${existing.name}” is open. The Field update goes in once it’s closed.`);
  const archive = await openInspectedVisitArchive(visit, deps);
  try {
    assertImportActive(deps);
    const linked = visit.projectId ? await awaitImport(deps, deps.getProject(visit.projectId)) : null;
    const { project, designKept, addedPhotos } = projectWithRevision(
      existing,
      visit,
      archive.inspection.designText,
      linked,
      archive.inspection.photoIds,
      archive.inspection.assets.map((asset) => asset.id),
    );
    if (deps.isOpen?.(existing.id)) throw new FieldVisitUpdateDeferred(`“${existing.name}” is open. The Field update goes in once it’s closed.`);
    assertImportActive(deps);
    const written = await awaitImport(deps, deps.replaceProject(project, existing.modified, deps.signal));
    if (!written) {
      // Changed meanwhile: by this designer (try again with their copy) or by another computer applying the same revision.
      const now = await awaitImport(deps, deps.getProject(existing.id));
      if (now?.fieldVisit && now.fieldVisit.revision >= visit.revision) {
        await hydrateFieldAssets(now, visit, deps, archive);
        return { status: 'already-imported', project: now };
      }
      throw new FieldVisitUpdateDeferred(`“${existing.name}” changed while the Field update downloaded. It will try again.`);
    }
    await hydrateFieldAssets(project, visit, deps, archive);
    return { status: 'updated', project, revision: visit.revision, designKept, addedPhotos };
  } finally {
    await archive.dispose();
  }
}

export async function importFieldVisit(visit: FieldVisit, deps: ImportDeps): Promise<ImportResult> {
  assertImportActive(deps);
  const now = deps.now?.() ?? Date.now();
  const id = fieldProjectId(visit.id);
  // A revision imported as a project of its own before revisions updated one project: keep using that copy.
  const legacyId = importedProjectId(visit.id, visit.revision);
  if (legacyId !== id) {
    const legacy = await awaitImport(deps, deps.getProject(legacyId));
    if (legacy) {
      await hydrateFieldAssets(legacy, visit, deps);
      return { status: 'already-imported', project: legacy };
    }
  }
  const existing = await awaitImport(deps, deps.getProject(id));
  if (existing) {
    if ((existing.fieldVisit?.revision ?? 1) < visit.revision) return applyNewerRevision(existing, visit, deps);
    await hydrateFieldAssets(existing, visit, deps);
    return { status: 'already-imported', project: existing };
  }

  const archive = await openInspectedVisitArchive(visit, deps);
  try {
    assertImportActive(deps);
    const linked = visit.projectId ? await awaitImport(deps, deps.getProject(visit.projectId)) : null;
    const project = projectFromVisit(
      visit,
      archive.inspection.designText,
      linked,
      now,
      archive.inspection.photoIds,
      archive.inspection.assets.map((asset) => asset.id),
    );

    // Another tab or a sync may have finished the same import while we downloaded; keep theirs.
    const raced = await awaitImport(deps, deps.getProject(id));
    if (raced) {
      if ((raced.fieldVisit?.revision ?? 1) < visit.revision) return applyNewerRevision(raced, visit, deps);
      await hydrateFieldAssets(raced, visit, deps, archive);
      return { status: 'already-imported', project: raced };
    }
    // Stable ids make the same project/media write harmless if another Studio tab finishes concurrently.
    try {
      assertImportActive(deps);
      await awaitImport(deps, deps.saveNewProject(project, deps.signal));
    } catch (error) {
      assertImportActive(deps);
      const raced = await awaitImport(deps, deps.getProject(id));
      if (raced) {
        await hydrateFieldAssets(raced, visit, deps, archive);
        return { status: 'already-imported', project: raced };
      }
      throw error;
    }
    await hydrateFieldAssets(project, visit, deps, archive);

    if (linked) {
      assertImportActive(deps);
      await awaitImport(deps, deps.addActivityOnce(linked.id, {
        id: linkedActivityId(visit),
        date: now,
        kind: 'visit',
        text: `Field visit “${visit.title || 'Untitled'}” (revision ${visit.revision}) imported as “${project.name}”`,
      }, deps.signal));
    }
    return { status: 'imported', project };
  } finally {
    await archive.dispose();
  }
}
