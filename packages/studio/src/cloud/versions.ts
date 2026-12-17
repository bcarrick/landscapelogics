// Keeps saved versions of a design in the signed-in account (the design's JSON in Storage, a record in Firestore), and
// reads them back for Version history. Paths and the pure helpers are in versionsModel.ts.
import { useEffect, useState } from 'react';
import { collection, deleteDoc, doc, getDocs, onSnapshot, query, setDoc, where } from 'firebase/firestore';
import { deleteObject, getDownloadURL, ref, uploadBytes } from 'firebase/storage';
import type { Project } from '../model/types';
import { migrate } from '../app/projectFile';
import { store } from '../app/store';
import { db, storage } from './firebase';
import { currentUser } from './auth';
import { isRetryableStorageError, withRetry } from './captureArchiveModel';
import {
  MAX_VERSION_BYTES,
  SAFE_ID,
  newDesignVersion,
  newVersionId,
  parseDesignVersion,
  sortVersions,
  versionPath,
  type DesignVersion,
  type VersionReason,
} from './versionsModel';

/**
 * Saves a copy of the design to the account and returns its record, or null when nobody is signed in (Field's
 * Studio, signed-out web). Throws when the upload fails, so the caller can say so.
 */
export async function saveVersionToAccount(input: { project: Project; reason: VersionReason; label?: string }): Promise<DesignVersion | null> {
  const user = currentUser();
  if (!user || !SAFE_ID.test(input.project.id)) return null;
  const json = JSON.stringify(input.project);
  const blob = new Blob([json], { type: 'application/json' });
  if (blob.size > MAX_VERSION_BYTES) throw new Error('The design is over 50 MB, so no version was kept.');
  const record = newDesignVersion({ id: newVersionId(), project: input.project, reason: input.reason, label: input.label, bytes: blob.size });
  const uid = user.uid;
  await withRetry(
    () => uploadBytes(ref(storage, versionPath(uid, record.projectId, record.id)), blob, {
      contentType: 'application/json',
      customMetadata: { reason: record.reason, quoteNumber: record.quoteNumber },
    }),
    { attempts: 4, retryable: isRetryableStorageError },
  );
  try {
    await withRetry(() => setDoc(doc(db, 'users', uid, 'versions', record.id), record), { attempts: 3, retryable: isRetryableStorageError });
  } catch (e) {
    // No record means nothing lists the copy, so don't leave it behind in Storage.
    await deleteObject(ref(storage, versionPath(uid, record.projectId, record.id))).catch(() => undefined);
    throw e;
  }
  return record;
}

/**
 * Keeps a version of a design in the account, in the background (a proposal PDF made, a homeowner link published).
 * Signed out (or in Field's Studio) it does nothing.
 */
export function keepVersion(project: Project, reason: VersionReason, label?: string): void {
  void saveVersionToAccount({ project, reason, label }).catch((e: unknown) =>
    store.toast(`A version of ${project.name} could not be kept in your account: ${e instanceof Error ? e.message : String(e)}`, 'error'));
}

/** A hook: the account's versions of a design, newest first, live. */
export function useVersions(projectId: string): { versions: DesignVersion[]; loading: boolean; error: string | null } {
  const uid = currentUser()?.uid ?? null;
  const [state, setState] = useState<{ versions: DesignVersion[]; loading: boolean; error: string | null }>({ versions: [], loading: true, error: null });
  useEffect(() => {
    if (!uid || !SAFE_ID.test(projectId)) {
      setState({ versions: [], loading: false, error: null });
      return;
    }
    setState((s) => ({ ...s, loading: true, error: null }));
    return onSnapshot(
      query(collection(db, 'users', uid, 'versions'), where('projectId', '==', projectId)),
      (snap) => setState({ versions: sortVersions(snap.docs.flatMap((d) => parseDesignVersion(d.id, d.data()) ?? [])), loading: false, error: null }),
      (e) => setState((s) => ({ ...s, loading: false, error: e.message })),
    );
  }, [uid, projectId]);
  return state;
}

/** The account's versions of a design, newest first, read once. */
export async function listVersions(projectId: string): Promise<DesignVersion[]> {
  const uid = currentUser()?.uid;
  if (!uid || !SAFE_ID.test(projectId)) return [];
  const snap = await getDocs(query(collection(db, 'users', uid, 'versions'), where('projectId', '==', projectId)));
  return sortVersions(snap.docs.flatMap((d) => parseDesignVersion(d.id, d.data()) ?? []));
}

function requireUid(): string {
  const uid = currentUser()?.uid;
  if (!uid) throw new Error('Sign in to see saved versions.');
  return uid;
}

/** The design as it was when the version was taken. */
export async function loadVersionProject(v: DesignVersion): Promise<Project> {
  const uid = requireUid();
  const text = await withRetry(async () => {
    const url = await getDownloadURL(ref(storage, versionPath(uid, v.projectId, v.id)));
    const res = await fetch(url);
    if (!res.ok) throw new Error(`Download failed (${res.status})`);
    return res.text();
  }, { attempts: 3, retryable: isRetryableStorageError });
  const parsed = JSON.parse(text) as Project;
  if (!parsed || typeof parsed !== 'object' || !Array.isArray(parsed.objects)) throw new Error('The saved version could not be read.');
  return migrate(parsed);
}

/** Removes a version's copy and its record. */
export async function deleteVersion(v: DesignVersion): Promise<void> {
  const uid = requireUid();
  await deleteObject(ref(storage, versionPath(uid, v.projectId, v.id))).catch((e) => {
    if ((e as { code?: string })?.code !== 'storage/object-not-found') throw e;
  });
  await deleteDoc(doc(db, 'users', uid, 'versions', v.id));
}
