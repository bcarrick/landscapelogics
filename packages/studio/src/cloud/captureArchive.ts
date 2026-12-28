// Saves each Property Capture to the signed-in account, so its images, context.md and prompts stay with the property
// after the capture window closes, and reads them back for the Site tab's Capture data panel. Uploads run in the
// background, a few files at a time with retries; the paths and the pure helpers are in captureArchiveModel.ts.
import { useEffect, useState, useSyncExternalStore } from 'react';
import { collection, deleteDoc, doc, onSnapshot, query, setDoc, updateDoc, where, type Unsubscribe } from 'firebase/firestore';
import { deleteObject, getBytes, getDownloadURL, getMetadata, listAll, ref, uploadBytes } from 'firebase/storage';
import { zipSync, type Zippable } from 'fflate';
import { saveBlobNative } from '@landscapelogics/platform';
import type { PropertyReport } from '../gis/captureReport';
import { addressLookupKeys, addressesMatch, canonicalAddressKey } from '../gis/addressLookup';
import { db, storage } from './firebase';
import { currentUser } from './auth';
import {
  MANIFEST_FILE,
  MAX_CAPTURE_FILE_BYTES,
  MAX_PROPERTY_LINKS,
  buildCaptureManifest,
  captureFilePath,
  captureFolderPath,
  contentTypeFor,
  coverPath,
  isRetryableStorageError,
  manifestFromStorageItems,
  mergeCaptureRecords,
  newCaptureId,
  newCaptureRecord,
  parseCaptureManifest,
  parseCaptureRecord,
  safePropertyId,
  storageNameFor,
  uploadAll,
  withRetry,
  type CaptureFile,
  type CaptureManifest,
  type CaptureRecord,
  type UploadProgress,
} from './captureArchiveModel';

// ------------------------------------------------------------------ uploads in progress (this browser tab)

export interface CaptureUploadJob {
  captureId: string;
  address: string;
  propertyIds: string[];
  state: 'uploading' | 'complete' | 'partial' | 'failed';
  progress: UploadProgress;
  error?: string;
}

let jobs: CaptureUploadJob[] = [];
const listeners = new Set<() => void>();
const emit = () => {
  jobs = [...jobs];
  for (const l of listeners) l();
};
const setJob = (captureId: string, patch: Partial<CaptureUploadJob>) => {
  const job = jobs.find((j) => j.captureId === captureId);
  if (job) Object.assign(job, patch);
  emit();
};
const subscribe = (l: () => void) => {
  listeners.add(l);
  return () => void listeners.delete(l);
};

/** A hook: the captures this tab is saving or has saved since it opened. */
export function useCaptureUploads(): CaptureUploadJob[] {
  return useSyncExternalStore(subscribe, () => jobs, () => jobs);
}

// Closing the tab mid-upload would lose the rest of the capture, so the browser asks first.
const warnBeforeUnload = (e: BeforeUnloadEvent) => {
  e.preventDefault();
  e.returnValue = '';
};
const syncUnloadWarning = () => {
  if (typeof window === 'undefined') return;
  window.removeEventListener('beforeunload', warnBeforeUnload);
  if (jobs.some((j) => j.state === 'uploading')) window.addEventListener('beforeunload', warnBeforeUnload);
};

async function saveRecord(uid: string, record: CaptureRecord): Promise<void> {
  await withRetry(() => setDoc(doc(db, 'users', uid, 'captures', record.id), record), { attempts: 3, retryable: isRetryableStorageError });
}

/**
 * Starts saving a finished capture to the account and returns its id, or null when nobody is signed in or there's
 * nothing to save. `propertyId` is the captured design's project id (the Storage folder); `linkedProjectIds` adds
 * other projects that should list it (the project that was open when the capture ran).
 */
export function saveCaptureToAccount(input: {
  files: CaptureFile[];
  report: PropertyReport | null;
  address: string;
  propertyId?: string;
  linkedProjectIds?: (string | undefined)[];
  onFinished?: (job: CaptureUploadJob) => void;
}): string | null {
  const user = currentUser();
  const files = input.files.filter((f) => f.bytes.byteLength > 0 && f.bytes.byteLength <= MAX_CAPTURE_FILE_BYTES);
  if (!user || !files.length) return null;
  const uid = user.uid;
  const captureId = newCaptureId();
  const propertyId = safePropertyId(input.propertyId, captureId);
  const taken = new Set<string>();
  const items = files.map((f) => ({ ...f, bytes: f.bytes.slice(), storageName: storageNameFor(f.path, taken), size: f.bytes.byteLength }));
  const cover = coverPath(items.map((i) => i.path), input.report ?? undefined);
  const record = newCaptureRecord({
    id: captureId,
    propertyId,
    propertyIds: input.linkedProjectIds ?? [],
    address: input.address,
    addressKey: canonicalAddressKey(input.address) || addressLookupKeys(input.address)[0] || '',
    createdAt: input.report?.createdAt ? Date.parse(input.report.createdAt) || Date.now() : Date.now(),
    fileCount: items.length,
    totalBytes: items.reduce((n, i) => n + i.size, 0),
    coverFile: items.find((i) => i.path === cover)?.storageName ?? '',
  });
  const job: CaptureUploadJob = {
    captureId,
    address: input.address,
    propertyIds: record.propertyIds,
    state: 'uploading',
    progress: { done: 0, failed: 0, total: items.length, bytesDone: 0, bytesTotal: record.totalBytes },
  };
  jobs = [...jobs, job];
  emit();
  syncUnloadWarning();

  void (async () => {
    try {
      await saveRecord(uid, record);
      const { failed } = await uploadAll(
        items,
        async (item) => {
          await uploadBytes(ref(storage, captureFilePath(uid, propertyId, captureId, item.storageName)), item.bytes, {
            contentType: contentTypeFor(item.path),
            customMetadata: { path: item.path.slice(0, 500) },
          });
        },
        { concurrency: 3, attempts: 4, retryable: isRetryableStorageError, onProgress: (progress) => setJob(captureId, { progress }) },
      );
      const saved = items.filter((i) => !failed.includes(i));
      const manifest = buildCaptureManifest({ captureId, propertyId, files: saved, report: input.report, address: input.address });
      await withRetry(
        () => uploadBytes(
          ref(storage, captureFilePath(uid, propertyId, captureId, MANIFEST_FILE)),
          new TextEncoder().encode(JSON.stringify(manifest, null, 2)),
          { contentType: 'application/json' },
        ),
        { attempts: 4, retryable: isRetryableStorageError },
      );
      const state = failed.length ? 'partial' : 'complete';
      await saveRecord(uid, { ...record, status: state, uploadedCount: saved.length, modified: Date.now() });
      setJob(captureId, { state });
    } catch (e) {
      setJob(captureId, { state: 'failed', error: e instanceof Error ? e.message : String(e) });
    } finally {
      // The bytes were only kept for the upload.
      for (const item of items) item.bytes = new Uint8Array(0);
      syncUnloadWarning();
      const done = jobs.find((j) => j.captureId === captureId);
      if (done) input.onFinished?.(done);
    }
  })();
  return captureId;
}

// ------------------------------------------------------------------ reading captures back

/** A hook: the account's saved captures for a project (by project id, or by the same address), newest first, live. */
export function usePropertyCaptures(projectId: string | undefined, address: string | undefined): {
  captures: CaptureRecord[];
  loading: boolean;
  error: string | null;
} {
  const uid = currentUser()?.uid ?? null;
  const keys = address ? addressLookupKeys(address) : [];
  const keySig = keys.join('\0');
  const [state, setState] = useState<{ captures: CaptureRecord[]; loading: boolean; error: string | null }>({ captures: [], loading: true, error: null });
  useEffect(() => {
    if (!uid || (!projectId && !keys.length)) {
      setState({ captures: [], loading: false, error: null });
      return;
    }
    setState((s) => ({ ...s, loading: true, error: null }));
    const col = collection(db, 'users', uid, 'captures');
    const lists: Record<string, CaptureRecord[]> = { project: [], all: [] };
    const pending = new Set<string>();
    const subs: Unsubscribe[] = [];
    const publish = () => {
      const byAddress = address
        ? lists.all.filter((r) => addressesMatch(r.address, address) || keys.includes(r.addressKey) || keys.includes(canonicalAddressKey(r.address)))
        : [];
      setState({ captures: mergeCaptureRecords(lists.project, byAddress), loading: pending.size > 0, error: null });
    };
    const watch = (name: string, q: ReturnType<typeof query> | typeof col) => {
      pending.add(name);
      subs.push(onSnapshot(q, (snap) => {
        lists[name] = snap.docs.flatMap((d) => parseCaptureRecord(d.id, d.data()) ?? []);
        pending.delete(name);
        publish();
      }, (e) => {
        pending.delete(name);
        setState((s) => ({ ...s, loading: pending.size > 0, error: e.message }));
      }));
    };
    if (projectId) watch('project', query(col, where('propertyIds', 'array-contains', projectId)));
    // Address keys drifted (ZIP present on one side only, "Street" vs "St"). Read the account's
    // captures and match in the app so a new project at the same property still finds them.
    if (keys.length) watch('all', col);
    else lists.all = [];
    return () => subs.forEach((u) => u());
  }, [uid, projectId, keySig, address]);
  return state;
}

/** Attach a saved capture to another project at the same property (Site tab → Capture data). */
export async function linkCaptureToProject(record: CaptureRecord, projectId: string): Promise<void> {
  if (!projectId || record.propertyIds.includes(projectId)) return;
  const uid = requireUid();
  const propertyIds = [...new Set([...record.propertyIds, projectId])].slice(0, MAX_PROPERTY_LINKS);
  await withRetry(
    () => updateDoc(doc(db, 'users', uid, 'captures', record.id), { propertyIds, modified: Date.now() }),
    { attempts: 3, retryable: isRetryableStorageError },
  );
}

function requireUid(): string {
  const uid = currentUser()?.uid;
  if (!uid) throw new Error('Sign in to see saved captures.');
  return uid;
}

/** A link to one file of a saved capture (images open full size in a new tab). */
export async function captureFileUrl(record: CaptureRecord, storageName: string): Promise<string> {
  return getDownloadURL(ref(storage, captureFilePath(requireUid(), record.propertyId, record.id, storageName)));
}

async function fetchBytes(record: CaptureRecord, storageName: string, opts: { attempts?: number; signal?: AbortSignal } = {}): Promise<Uint8Array> {
  const path = captureFilePath(requireUid(), record.propertyId, record.id, storageName);
  return withRetry(async () => {
    try {
      const res = await fetch(await getDownloadURL(ref(storage, path)), { signal: opts.signal });
      if (res.ok) return new Uint8Array(await res.arrayBuffer());
      throw new Error(`Download failed (${res.status})`);
    } catch (fetchErr) {
      if (opts.signal?.aborted) throw fetchErr;
      // Fallback to authenticated SDK download (handles missing/revoked download tokens).
      try {
        return new Uint8Array(await getBytes(ref(storage, path), MAX_CAPTURE_FILE_BYTES));
      } catch {
        throw fetchErr;
      }
    }
  }, { attempts: opts.attempts ?? 2, retryable: isRetryableStorageError, signal: opts.signal });
}

async function listManifestFromStorage(record: CaptureRecord): Promise<CaptureManifest | null> {
  const uid = requireUid();
  const listing = await listAll(ref(storage, captureFolderPath(uid, record.propertyId, record.id)));
  const fileRefs = listing.items.filter((item) => item.name !== MANIFEST_FILE);
  if (!fileRefs.length) return null;
  const items: { storageName: string; path?: string; size?: number }[] = new Array(fileRefs.length);
  let next = 0;
  const worker = async () => {
    while (next < fileRefs.length) {
      const idx = next++;
      const itemRef = fileRefs[idx];
      const meta = await getMetadata(itemRef).catch(() => null);
      items[idx] = {
        storageName: itemRef.name,
        path: meta?.customMetadata?.path,
        size: meta?.size,
      };
    }
  };
  await Promise.all(Array.from({ length: Math.min(6, fileRefs.length) }, worker));
  return manifestFromStorageItems(record, items);
}

export async function loadCaptureManifest(record: CaptureRecord): Promise<CaptureManifest> {
  const bytes = await fetchBytes(record, MANIFEST_FILE, { attempts: 1 }).catch(() => null);
  let manifest: CaptureManifest | null = null;
  if (bytes) {
    try {
      manifest = parseCaptureManifest(JSON.parse(new TextDecoder().decode(bytes)));
    } catch {
      manifest = null;
    }
  }
  if (manifest && manifest.files.length > 0) return manifest;
  // When capture-manifest.json is missing, unreadable, or blocked by bucket download CORS,
  // list the capture folder directly via the Firebase Storage metadata API so images still display.
  const listed = await listManifestFromStorage(record).catch(() => null);
  if (listed) return listed;
  if (record.coverFile) {
    const coverOnly = manifestFromStorageItems(record, [{ storageName: record.coverFile }]);
    if (coverOnly) return coverOnly;
  }
  if (record.status === 'uploading') throw new Error('This capture is still saving. Try again when it finishes.');
  throw new Error('This capture has no file list.');
}

export async function loadCaptureText(record: CaptureRecord, storageName: string): Promise<string> {
  return new TextDecoder().decode(await fetchBytes(record, storageName));
}

/** The capture's folder name for its ZIP ("12 Main St property capture"). */
export function captureZipName(record: CaptureRecord): string {
  const day = new Date(record.createdAt).toISOString().slice(0, 10);
  const name = (record.address || 'Property').replace(/[\\/:*?"<>|]+/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 120);
  return `${name} capture ${day}`;
}

/** Downloads every file of a saved capture and saves them as one ZIP with the original folder layout. */
export async function downloadCaptureZip(record: CaptureRecord, onProgress?: (done: number, total: number) => void): Promise<void> {
  const manifest = await loadCaptureManifest(record);
  const folder = captureZipName(record);
  const tree: Zippable = {};
  let done = 0;
  let failedCount = 0;
  let firstError: unknown = null;
  const abort = new AbortController();
  const failFastLimit = Math.min(4, manifest.files.length);
  const { failed } = await uploadAll(
    manifest.files,
    async (f) => {
      try {
        const bytes = await fetchBytes(record, f.storageName, { attempts: 1, signal: abort.signal });
        // Images are already compressed: store them as they are to keep zipping fast.
        tree[`${folder}/${f.path}`] = [bytes, { level: f.contentType.startsWith('image/') ? 0 : 6 }];
        onProgress?.(++done, manifest.files.length);
      } catch (e) {
        if (!firstError) firstError = e;
        failedCount++;
        // Stop immediately instead of hanging at 0/N when direct Storage downloads are blocked (e.g. CORS).
        if (done === 0 && failedCount >= failFastLimit) abort.abort();
        throw e;
      }
    },
    { concurrency: 4, attempts: 1, signal: abort.signal },
  );
  if (done === 0) {
    if (firstError instanceof TypeError) {
      throw new Error('Could not download files from storage (blocked by browser CORS or network). Open individual files in View, or check the bucket CORS configuration.');
    }
    throw new Error('None of the files could be downloaded.');
  }
  const zipped = zipSync(tree);
  await saveBlobNative(new Blob([zipped as BlobPart], { type: 'application/zip' }), `${folder}.zip`);
  if (failed.length) throw new Error(`${failed.length} of ${manifest.files.length} files could not be downloaded; the ZIP has the rest.`);
}

/** Removes a saved capture's files and its record. */
export async function deleteCapture(record: CaptureRecord): Promise<void> {
  const uid = requireUid();
  const res = await listAll(ref(storage, captureFolderPath(uid, record.propertyId, record.id)));
  await Promise.all(res.items.map((item) => deleteObject(item).catch((e) => {
    if ((e as { code?: string })?.code !== 'storage/object-not-found') throw e;
  })));
  await deleteDoc(doc(db, 'users', uid, 'captures', record.id));
}
