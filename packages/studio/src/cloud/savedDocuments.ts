// Keeps every PDF Studio makes for a project in the signed-in account (the PDF in Storage, a record in Firestore), and
// reads them back for the project's Saved documents section and the client page. Paths and the pure helpers are in
// savedDocumentsModel.ts.
import { useEffect, useState } from 'react';
import { collection, deleteDoc, doc, onSnapshot, query, setDoc, where, type Unsubscribe } from 'firebase/firestore';
import { deleteObject, getDownloadURL, ref, uploadBytes } from 'firebase/storage';
import type { Project } from '../model/types';
import { db, storage } from './firebase';
import { currentUser } from './auth';
import { isRetryableStorageError, withRetry } from './captureArchiveModel';
import {
  MAX_SAVED_DOCUMENT_BYTES,
  chunkIds,
  mergeSavedDocuments,
  newSavedDocument,
  newSavedDocumentId,
  parseSavedDocument,
  savedDocumentPath,
  type SavedDocument,
  type SavedDocumentKind,
} from './savedDocumentsModel';

/**
 * Saves a PDF that was just made to the account and returns its record, or null when nobody is signed in (Field's
 * Studio, signed-out web). Throws when the upload fails, so the caller can say so; the PDF was downloaded either way.
 */
export async function saveDocumentToAccount(input: {
  project: Project;
  kind: SavedDocumentKind;
  blob: Blob;
  fileName: string;
  total?: number;
}): Promise<SavedDocument | null> {
  const user = currentUser();
  if (!user) return null;
  if (input.blob.size > MAX_SAVED_DOCUMENT_BYTES) throw new Error('The PDF is over 100 MB, so it was only downloaded.');
  const { project } = input;
  const record = newSavedDocument({
    id: newSavedDocumentId(),
    projectId: project.id,
    projectName: project.name,
    clientId: project.crm?.clientId,
    client: project.info?.client,
    kind: input.kind,
    quoteNumber: project.crm?.quoteNumber,
    fileName: input.fileName,
    bytes: input.blob.size,
    total: input.total,
  });
  const uid = user.uid;
  const path = savedDocumentPath(uid, record.projectId, record.id);
  await withRetry(
    () => uploadBytes(ref(storage, path), input.blob, {
      contentType: 'application/pdf',
      customMetadata: { kind: record.kind, quoteNumber: record.quoteNumber, fileName: record.fileName },
    }),
    { attempts: 4, retryable: isRetryableStorageError },
  );
  await withRetry(() => setDoc(doc(db, 'users', uid, 'documents', record.id), record), { attempts: 3, retryable: isRetryableStorageError });
  return record;
}

/** A hook: the account's saved documents for these projects and/or this client, newest first, live. */
export function useSavedDocuments(projectIds: string[], clientId?: string): {
  documents: SavedDocument[];
  loading: boolean;
  error: string | null;
} {
  const uid = currentUser()?.uid ?? null;
  const groups = chunkIds(projectIds);
  const key = JSON.stringify([groups, clientId ?? '']);
  const [state, setState] = useState<{ documents: SavedDocument[]; loading: boolean; error: string | null }>({ documents: [], loading: true, error: null });
  useEffect(() => {
    if (!uid || (!groups.length && !clientId)) {
      setState({ documents: [], loading: false, error: null });
      return;
    }
    setState((s) => ({ ...s, loading: true, error: null }));
    const col = collection(db, 'users', uid, 'documents');
    const lists = new Map<string, SavedDocument[]>();
    const pending = new Set<string>();
    const subs: Unsubscribe[] = [];
    const watch = (name: string, q: ReturnType<typeof query>) => {
      pending.add(name);
      subs.push(onSnapshot(q, (snap) => {
        lists.set(name, snap.docs.flatMap((d) => parseSavedDocument(d.id, d.data()) ?? []));
        pending.delete(name);
        setState({ documents: mergeSavedDocuments(...lists.values()), loading: pending.size > 0, error: null });
      }, (e) => {
        pending.delete(name);
        setState((s) => ({ ...s, loading: pending.size > 0, error: e.message }));
      }));
    };
    groups.forEach((ids, i) => watch(`p${i}`, ids.length === 1 ? query(col, where('projectId', '==', ids[0])) : query(col, where('projectId', 'in', ids))));
    if (clientId) watch('client', query(col, where('clientId', '==', clientId)));
    return () => subs.forEach((u) => u());
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [uid, key]);
  return state;
}

function requireUid(): string {
  const uid = currentUser()?.uid;
  if (!uid) throw new Error('Sign in to see saved documents.');
  return uid;
}

/** A link to the saved PDF. */
export async function savedDocumentUrl(d: SavedDocument): Promise<string> {
  return getDownloadURL(ref(storage, savedDocumentPath(requireUid(), d.projectId, d.id)));
}

/** The saved PDF's bytes. */
export async function loadSavedDocument(d: SavedDocument): Promise<Blob> {
  return withRetry(async () => {
    const res = await fetch(await savedDocumentUrl(d));
    if (!res.ok) throw new Error(`Download failed (${res.status})`);
    return new Blob([await res.arrayBuffer()], { type: 'application/pdf' });
  }, { attempts: 3, retryable: isRetryableStorageError });
}

/** Removes a saved PDF and its record. */
export async function deleteSavedDocument(d: SavedDocument): Promise<void> {
  const uid = requireUid();
  await deleteObject(ref(storage, savedDocumentPath(uid, d.projectId, d.id))).catch((e) => {
    if ((e as { code?: string })?.code !== 'storage/object-not-found') throw e;
  });
  await deleteDoc(doc(db, 'users', uid, 'documents', d.id));
}
