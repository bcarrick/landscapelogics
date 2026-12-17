// Keeps every source file imported into a design's site (plot plans, DXF drawings, survey files, typed-in bearings)
// in the signed-in account (the file in Storage, a record in Firestore), and reads them back for the Site tab's Site
// files section. Paths and the pure helpers are in siteFilesModel.ts.
import { useEffect, useState } from 'react';
import { collection, deleteDoc, doc, getDocs, onSnapshot, query, setDoc, where } from 'firebase/firestore';
import { deleteObject, getDownloadURL, ref, uploadBytes } from 'firebase/storage';
import { db, storage } from './firebase';
import { currentUser } from './auth';
import { isRetryableStorageError, withRetry } from './captureArchiveModel';
import {
  MAX_SITE_FILE_BYTES,
  newSiteFile,
  newSiteFileId,
  overlayFileName,
  overlayNeedsKeeping,
  parseSiteFile,
  siteFilePath,
  sortSiteFiles,
  type SiteFile,
  type SiteFileKind,
} from './siteFilesModel';

/**
 * Saves an imported file to the account and returns its record, or null when nobody is signed in (Field's Studio,
 * signed-out web). Throws when the upload fails, so the caller can say so; the import itself worked either way.
 */
export async function saveSiteFileToAccount(input: {
  project: { id: string; name: string };
  kind: SiteFileKind;
  blob: Blob;
  fileName: string;
  summary?: string;
}): Promise<SiteFile | null> {
  const user = currentUser();
  if (!user) return null;
  if (input.blob.size > MAX_SITE_FILE_BYTES) throw new Error('The file is over 100 MB, so it was imported but not kept.');
  const record = newSiteFile({
    id: newSiteFileId(),
    projectId: input.project.id,
    projectName: input.project.name,
    kind: input.kind,
    fileName: input.fileName,
    contentType: input.blob.type,
    bytes: input.blob.size,
    summary: input.summary,
  });
  const uid = user.uid;
  const path = siteFilePath(uid, record.projectId, record.id);
  await withRetry(
    () => uploadBytes(ref(storage, path), input.blob, {
      contentType: record.contentType,
      customMetadata: { kind: record.kind, fileName: record.fileName },
    }),
    { attempts: 4, retryable: isRetryableStorageError },
  );
  await withRetry(() => setDoc(doc(db, 'users', uid, 'siteFiles', record.id), record), { attempts: 3, retryable: isRetryableStorageError });
  return record;
}

/** The account's site files for one design, newest first. */
export async function listSiteFiles(projectId: string): Promise<SiteFile[]> {
  const uid = currentUser()?.uid;
  if (!uid) return [];
  const snap = await getDocs(query(collection(db, 'users', uid, 'siteFiles'), where('projectId', '==', projectId)));
  return sortSiteFiles(snap.docs.flatMap((d) => parseSiteFile(d.id, d.data()) ?? []));
}

/**
 * Before an overlay is replaced: keeps the current one as a plot plan when it's a picture in the design that isn't in
 * the site files yet (an overlay from before files were kept). Returns the record, or null when nothing was needed.
 */
export async function keepReplacedOverlay(project: { id: string; name: string; background: { image: string; source?: string } | null }): Promise<SiteFile | null> {
  const bg = project.background;
  if (!currentUser() || !bg || !overlayNeedsKeeping(bg, [])) return null;
  if (!overlayNeedsKeeping(bg, await listSiteFiles(project.id))) return null;
  const blob = await (await fetch(bg.image)).blob();
  return saveSiteFileToAccount({ project, kind: 'plot-plan', blob, fileName: overlayFileName(bg), summary: 'Kept when another plot plan replaced it' });
}

/** A hook: the account's site files for this design, newest first, live. */
export function useSiteFiles(projectId: string | undefined): { files: SiteFile[]; loading: boolean; error: string | null } {
  const uid = currentUser()?.uid ?? null;
  const [state, setState] = useState<{ files: SiteFile[]; loading: boolean; error: string | null }>({ files: [], loading: true, error: null });
  useEffect(() => {
    if (!uid || !projectId) {
      setState({ files: [], loading: false, error: null });
      return;
    }
    setState((s) => ({ ...s, loading: true, error: null }));
    return onSnapshot(
      query(collection(db, 'users', uid, 'siteFiles'), where('projectId', '==', projectId)),
      (snap) => setState({ files: sortSiteFiles(snap.docs.flatMap((d) => parseSiteFile(d.id, d.data()) ?? [])), loading: false, error: null }),
      (e) => setState((s) => ({ ...s, loading: false, error: e.message })),
    );
  }, [uid, projectId]);
  return state;
}

function requireUid(): string {
  const uid = currentUser()?.uid;
  if (!uid) throw new Error('Sign in to see site files.');
  return uid;
}

/** A link to the saved file. */
export async function siteFileUrl(f: SiteFile): Promise<string> {
  return getDownloadURL(ref(storage, siteFilePath(requireUid(), f.projectId, f.id)));
}

/** The saved file's bytes. */
export async function loadSiteFile(f: SiteFile): Promise<Blob> {
  return withRetry(async () => {
    const res = await fetch(await siteFileUrl(f));
    if (!res.ok) throw new Error(`Download failed (${res.status})`);
    return new Blob([await res.arrayBuffer()], { type: f.contentType });
  }, { attempts: 3, retryable: isRetryableStorageError });
}

/** Removes a saved file and its record. */
export async function deleteSiteFile(f: SiteFile): Promise<void> {
  const uid = requireUid();
  await deleteObject(ref(storage, siteFilePath(uid, f.projectId, f.id))).catch((e) => {
    if ((e as { code?: string })?.code !== 'storage/object-not-found') throw e;
  });
  await deleteDoc(doc(db, 'users', uid, 'siteFiles', f.id));
}
