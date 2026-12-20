// Field visits inbox data: live list of users/{uid}/fieldVisits for the signed-in account, and the download of
// a visit's package from Storage. Document shape and pure rules: fieldVisitModel.ts. Import: app/fieldVisitImport.ts.
import { collection, doc, onSnapshot, orderBy, query, updateDoc } from 'firebase/firestore';
import { getDownloadURL, ref } from 'firebase/storage';
import { useEffect, useState } from 'react';
import { useAuth } from './auth';
import { useOnline } from './fieldSummaries';
import { downloadErrorMessage, packagePath, parseVisitDoc, sortVisits, type FieldVisit } from './fieldVisitModel';

export type FieldVisitsState =
  | { status: 'loading' }
  | { status: 'signed-out' }
  | { status: 'denied' }
  | { status: 'error'; message: string }
  /** `skipped`: documents this version can't read (newer schema or malformed). `offline`: cached copy only. */
  | { status: 'ready'; items: FieldVisit[]; skipped: number; offline: boolean };

// The newest list any live inbox has read, for code outside React (Windows' native Home asks for its blue dots).
let latest: FieldVisit[] = [];
/** The visits from the newest live snapshot ([] until one arrives or after sign-out). */
export function latestFieldVisits(): FieldVisit[] {
  return latest;
}

/** Largest package we'll download (the phone keeps packages well under this). */
export const MAX_PACKAGE_BYTES = 200 * 1024 * 1024;

/** Live inbox for the signed-in account, newest first by updatedAt. */
export function useFieldVisits(): { uid: string | null; state: FieldVisitsState } {
  const { status: authStatus, user } = useAuth();
  const uid = authStatus === 'signed-in' ? (user?.uid ?? null) : null;
  const online = useOnline();
  const [state, setState] = useState<FieldVisitsState>({ status: 'loading' });

  useEffect(() => {
    if (!uid) {
      latest = [];
      setState(authStatus === 'loading' ? { status: 'loading' } : { status: 'signed-out' });
      return;
    }
    setState({ status: 'loading' });
    let stopped = false;
    let unsubscribe: (() => void) | undefined;
    void import('./firebase').then(({ db }) => {
      if (stopped) return;
      unsubscribe = onSnapshot(
        query(collection(db, 'users', uid, 'fieldVisits'), orderBy('updatedAt', 'desc')),
        { includeMetadataChanges: true },
        (snap) => {
          let skipped = 0;
          const items: FieldVisit[] = [];
          for (const d of snap.docs) {
            const v = parseVisitDoc(d.id, d.data({ serverTimestamps: 'estimate' }));
            if (v) items.push(v);
            else skipped++;
          }
          if (snap.metadata.fromCache && navigator.onLine && snap.empty) return;
          latest = sortVisits(items);
          setState({ status: 'ready', items: latest, skipped, offline: snap.metadata.fromCache });
        },
        (err) => {
          if (err.code === 'permission-denied') setState({ status: 'denied' });
          else setState({ status: 'error', message: err.message });
        },
      );
    }).catch((error) => {
      if (!stopped) setState({ status: 'error', message: error instanceof Error ? error.message : String(error) });
    });
    return () => {
      stopped = true;
      unsubscribe?.();
    };
  }, [uid, authStatus]);

  let out = state;
  if (!online && state.status === 'loading' && uid) out = { status: 'ready', items: [], skipped: 0, offline: true };
  else if (state.status === 'ready' && !online && !state.offline) out = { ...state, offline: true };
  return { uid, state: out };
}

/**
 * Mark a visit revision as opened in Studio (clears its blue dot on every device). Only `seenRevision` changes; the
 * phone's next save replaces the document without it, so the following revision is unread again.
 */
export async function markVisitSeen(uid: string, visit: Pick<FieldVisit, 'id' | 'revision'>): Promise<void> {
  const { db } = await import('./firebase');
  await updateDoc(doc(db, 'users', uid, 'fieldVisits', visit.id), { seenRevision: visit.revision });
}

/**
 * Bound the signed Storage URL request (the package body itself is fetched once as a stream).
 * This keeps blocked SDK token requests short enough that "Importing…" does not linger.
 */
export const DOWNLOAD_RETRY_MS = 15_000;
export const STREAM_DOWNLOAD_CHUNK_BYTES = 256 * 1024;
export const MEMORY_DOWNLOAD_FALLBACK_BYTES = 16 * 1024 * 1024;

function storageMessage(e: unknown): string {
  const code = (e as { code?: string }).code ?? (e instanceof TypeError ? 'storage/retry-limit-exceeded' : '');
  return downloadErrorMessage(code, navigator.onLine, e instanceof Error ? e.message : String(e));
}

function abortReason(signal?: AbortSignal): unknown {
  if (!signal?.aborted) return undefined;
  return signal.reason ?? new DOMException('The download was cancelled.', 'AbortError');
}

function throwIfAborted(signal?: AbortSignal): void {
  const reason = abortReason(signal);
  if (reason !== undefined) throw reason;
}

function isAbortError(error: unknown): boolean {
  return (error as { name?: string })?.name === 'AbortError';
}

interface OpfsWritable {
  write(data: Uint8Array): Promise<void>;
  close(): Promise<void>;
  abort?(): Promise<void>;
}
interface OpfsFile {
  createWritable(): Promise<OpfsWritable>;
  getFile(): Promise<File>;
}
export interface VisitDownloadOpfsDirectory {
  getFileHandle(name: string, options: { create: boolean }): Promise<OpfsFile>;
  removeEntry(name: string): Promise<void>;
}
export interface VisitDownloadWriter {
  write(data: Uint8Array): Promise<void>;
  close(): Promise<Blob>;
  dispose(): Promise<void>;
  abort(): Promise<void>;
}
export interface VisitDownloadStore {
  create(name: string, mime: string): Promise<VisitDownloadWriter>;
}
export interface DownloadedVisitPackage {
  data: Blob;
  dispose(): Promise<void>;
}

export function createVisitDownloadStore(options: {
  opfs?: () => Promise<VisitDownloadOpfsDirectory | undefined>;
  fallbackBytes?: number;
} = {}): VisitDownloadStore {
  const fallbackBytes = options.fallbackBytes ?? MEMORY_DOWNLOAD_FALLBACK_BYTES;
  const provider = options.opfs ?? (async () => {
    const getDirectory = (navigator as typeof navigator & {
      storage?: { getDirectory?: () => Promise<VisitDownloadOpfsDirectory> };
    }).storage?.getDirectory;
    return getDirectory ? getDirectory.call(navigator.storage) : undefined;
  });
  let directory: Promise<VisitDownloadOpfsDirectory | undefined> | undefined;
  let fallbackUsed = 0;
  return {
    async create(requestedName, mime) {
      directory ??= provider().catch(() => undefined);
      const root = await directory;
      if (root) {
        const name = `studio-${crypto.randomUUID()}-${requestedName.replaceAll(/[^A-Za-z0-9._-]/g, '_')}`;
        const handle = await root.getFileHandle(name, { create: true });
        let writable: OpfsWritable;
        try {
          writable = await handle.createWritable();
        } catch (error) {
          await root.removeEntry(name).catch(() => undefined);
          throw error;
        }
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
            throw new Error(`This browser can only download ${Math.round(fallbackBytes / 1048576)} MB without Origin Private File System (OPFS) support.`);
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

/** Stream a Storage HTTP response into OPFS (or the bounded small-package fallback). */
export async function spoolVisitDownload(
  response: Response,
  expectedBytes: number,
  name: string,
  options: { store?: VisitDownloadStore; chunkBytes?: number; expectedContentType?: string; signal?: AbortSignal } = {},
): Promise<DownloadedVisitPackage> {
  const cancelBody = async () => response.body?.cancel().catch(() => undefined);
  try {
    throwIfAborted(options.signal);
  } catch (error) {
    await cancelBody();
    throw error;
  }
  if (expectedBytes > MAX_PACKAGE_BYTES) {
    await cancelBody();
    throw new Error(`This visit’s package is too large to import (${Math.round(expectedBytes / 1048576)} MB).`);
  }
  if (!response.ok) {
    await cancelBody();
    const code = response.status === 401 || response.status === 403
      ? 'storage/unauthorized'
      : response.status === 404
        ? 'storage/object-not-found'
        : 'storage/unknown';
    throw new Error(downloadErrorMessage(code, navigator.onLine, `HTTP ${response.status}`));
  }
  const lengthHeader = response.headers.get('content-length');
  const length = lengthHeader === null ? undefined : Number(lengthHeader);
  if (length !== undefined && (!Number.isFinite(length) || length < 0)) {
    await cancelBody();
    throw new Error('The visit package has an invalid download size.');
  }
  if (length !== undefined && length > MAX_PACKAGE_BYTES) {
    await cancelBody();
    throw new Error(`This visit’s package is too large to import (${Math.round(length / 1048576)} MB).`);
  }
  if (!response.body) {
    if (
      length === undefined
      || expectedBytes > MEMORY_DOWNLOAD_FALLBACK_BYTES
      || length > MEMORY_DOWNLOAD_FALLBACK_BYTES
    ) {
      throw new Error('This browser cannot stream a large Storage download. Try a current browser with OPFS and Fetch streaming support.');
    }
  }
  const writer = await (options.store ?? createVisitDownloadStore()).create(name, options.expectedContentType ?? 'application/zip');
  let size = 0;
  let reader: ReadableStreamDefaultReader<Uint8Array> | undefined;
  const cancel = () => { void reader?.cancel().catch(() => undefined); };
  options.signal?.addEventListener('abort', cancel, { once: true });
  const write = async (data: Uint8Array) => {
    throwIfAborted(options.signal);
    const chunkBytes = Math.max(1, options.chunkBytes ?? STREAM_DOWNLOAD_CHUNK_BYTES);
    for (let offset = 0; offset < data.byteLength; offset += chunkBytes) {
      throwIfAborted(options.signal);
      await writer.write(data.subarray(offset, Math.min(data.byteLength, offset + chunkBytes)));
    }
  };
  try {
    throwIfAborted(options.signal);
    if (!response.body) {
      const data = new Uint8Array(await response.arrayBuffer());
      throwIfAborted(options.signal);
      if (data.byteLength > MAX_PACKAGE_BYTES) throw new Error('This visit exceeds the 200 MB package limit.');
      if (data.byteLength > MEMORY_DOWNLOAD_FALLBACK_BYTES) throw new Error('The small-package download fallback is limited to 16 MB.');
      await write(data);
      size = data.byteLength;
    } else {
      reader = response.body.getReader();
      for (;;) {
        const { done, value } = await reader.read();
        throwIfAborted(options.signal);
        if (done) break;
        size += value.byteLength;
        if (size > MAX_PACKAGE_BYTES) throw new Error('This visit exceeds the 200 MB package limit.');
        await write(value);
      }
    }
    if (expectedBytes > 0 && size !== expectedBytes) {
      throw new Error('The visit’s package doesn’t match this revision (it may still be uploading, or a newer revision is on its way). Try again in a moment.');
    }
    const data = await writer.close();
    throwIfAborted(options.signal);
    return { data, dispose: () => writer.dispose() };
  } catch (error) {
    await reader?.cancel().catch(() => undefined);
    await writer.abort().catch(() => undefined);
    throw error;
  } finally {
    options.signal?.removeEventListener('abort', cancel);
  }
}

/** Download a visit's package ZIP from the signed-in account's own Storage folder. */
export async function downloadVisitPackage(
  uid: string,
  visit: FieldVisit,
  options: { store?: VisitDownloadStore; fetch?: typeof fetch; signal?: AbortSignal } = {},
): Promise<DownloadedVisitPackage> {
  if (visit.bytes > MAX_PACKAGE_BYTES) throw new Error(`This visit’s package is too large to import (${Math.round(visit.bytes / 1048576)} MB).`);
  throwIfAborted(options.signal);
  if (!navigator.onLine) throw new Error(downloadErrorMessage('storage/retry-limit-exceeded', false, ''));
  const path = packagePath(uid, visit);
  let downloaded: DownloadedVisitPackage | undefined;
  let transferred = false;
  try {
    const { storage } = await import('./firebase');
    throwIfAborted(options.signal);
    storage.maxOperationRetryTime = DOWNLOAD_RETRY_MS;
    const url = await getDownloadURL(ref(storage, path));
    throwIfAborted(options.signal);
    const response = await (options.fetch ?? fetch)(url, { signal: options.signal });
    downloaded = await spoolVisitDownload(response, visit.bytes, path, options);
    throwIfAborted(options.signal);
    transferred = true;
    return downloaded;
  } catch (e) {
    if (isAbortError(e) || abortReason(options.signal) !== undefined) throw e;
    if (e instanceof Error && e.message.startsWith('The visit’s package doesn’t match')) throw e;
    throw new Error(storageMessage(e));
  } finally {
    if (!transferred) await downloaded?.dispose().catch(() => undefined);
  }
}
