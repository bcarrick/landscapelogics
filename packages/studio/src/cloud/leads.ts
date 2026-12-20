// Website leads inbox data: the live list of users/{uid}/leads for the signed-in account, deciding on a lead, its
// photos in Storage, and removing not-a-lead entries after 30 days. Shape and pure rules: leadModel.ts. Written by
// the leadIntake and leadRead Cloud Functions (apps/web/functions/src/leads.ts).
import { collection, deleteDoc, doc, onSnapshot, updateDoc } from 'firebase/firestore';
import { deleteObject, getDownloadURL, ref } from 'firebase/storage';
import { useEffect, useState } from 'react';
import { useAuth } from './auth';
import { useOnline } from './fieldSummaries';
import { expiredLeads, leadFiles, parseLeadDoc, sortLeads, type Lead, type LeadStatus } from './leadModel';

export type LeadsState =
  | { status: 'loading' }
  | { status: 'signed-out' }
  | { status: 'denied' }
  | { status: 'error'; message: string }
  | { status: 'ready'; items: Lead[]; skipped: number; offline: boolean };

/** Live inbox for the signed-in account, newest first. */
export function useLeads(): { uid: string | null; state: LeadsState } {
  const { status: authStatus, user } = useAuth();
  const uid = authStatus === 'signed-in' ? (user?.uid ?? null) : null;
  const online = useOnline();
  const [state, setState] = useState<LeadsState>({ status: 'loading' });

  useEffect(() => {
    if (!uid) {
      setState(authStatus === 'loading' ? { status: 'loading' } : { status: 'signed-out' });
      return;
    }
    setState({ status: 'loading' });
    let stopped = false;
    let unsubscribe: (() => void) | undefined;
    let cleaned = false;
    void import('./firebase').then(({ db }) => {
      if (stopped) return;
      unsubscribe = onSnapshot(
        collection(db, 'users', uid, 'leads'),
        { includeMetadataChanges: true },
        (snap) => {
          let skipped = 0;
          const items: Lead[] = [];
          for (const d of snap.docs) {
            const lead = parseLeadDoc(d.id, d.data({ serverTimestamps: 'estimate' }));
            if (lead) items.push(lead);
            else skipped++;
          }
          if (snap.metadata.fromCache && navigator.onLine && snap.empty) return;
          setState({ status: 'ready', items: sortLeads(items), skipped, offline: snap.metadata.fromCache });
          // Once per session: not-a-lead entries older than 30 days go for good.
          if (!cleaned && !snap.metadata.fromCache) {
            cleaned = true;
            for (const lead of expiredLeads(items)) void removeLead(uid, lead).catch(() => undefined);
          }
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

/** Mark a lead accepted (with the client it went to), not a lead, or back to new. */
export async function decideLead(uid: string, leadId: string, status: LeadStatus, clientId = ''): Promise<void> {
  const { db } = await import('./firebase');
  await updateDoc(doc(db, 'users', uid, 'leads', leadId), {
    status,
    decidedAt: Date.now(),
    clientId: status === 'accepted' ? clientId : '',
  });
}

/** Mark a lead as looked at (clears its blue dot on every device). Only `seenAt` changes. */
export async function markLeadRead(uid: string, leadId: string): Promise<void> {
  const { db } = await import('./firebase');
  await updateDoc(doc(db, 'users', uid, 'leads', leadId), { seenAt: Date.now() });
}

/** Delete a lead and its photos from the account (the original email stays in the inbox it went to). */
export async function removeLead(uid: string, lead: Lead): Promise<void> {
  const { db, storage } = await import('./firebase');
  for (const path of leadFiles(uid, lead)) {
    await deleteObject(ref(storage, path)).catch((e: { code?: string }) => {
      if (e?.code !== 'storage/object-not-found') throw e;
    });
  }
  await deleteDoc(doc(db, 'users', uid, 'leads', lead.id));
}

/** A photo's signed URL, for showing it in the inbox. */
export async function leadPhotoUrl(uid: string, lead: Lead, index: number): Promise<string | null> {
  const p = lead.photos[index];
  if (!p || !p.path.startsWith(`users/${uid}/leads/${lead.id}/`)) return null;
  const { storage } = await import('./firebase');
  return getDownloadURL(ref(storage, p.path));
}

/** A signed URL for one of the lead's own files (a quick-look image). */
export async function leadFileUrl(uid: string, lead: Lead, path: string): Promise<string | null> {
  if (!path || !leadFiles(uid, lead).includes(path)) return null;
  const { storage } = await import('./firebase');
  return getDownloadURL(ref(storage, path));
}
