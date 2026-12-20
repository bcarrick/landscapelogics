// Reviewed AI field summaries saved by Landscape Logics Field (iOS/Android), read-only on the web.
//
// Firestore: users/{uid}/projects/{projectId}/fieldSummaries/{mobile UUID}
//   { schemaVersion: 1, text: string, visitId: string, reviewedAt: server timestamp }
// They live in their own subcollection, apart from the chunked design payload in sync.ts, so saving a design
// never touches them. firestore.rules makes them create-only and readable only by the owning account while
// the project is active.
import { collection, getDocs, limit, onSnapshot, orderBy, query, type Timestamp } from 'firebase/firestore';
import { useEffect, useState } from 'react';
import { auth, db } from './firebase';
import { useAuth } from './auth';

export interface FieldSummary {
  id: string;
  text: string;
  visitId: string;
  /** Milliseconds since the epoch, or null if the server hasn't stamped it yet. */
  reviewedAt: number | null;
}

export type FieldSummariesState =
  | { status: 'loading' }
  | { status: 'signed-out' }
  | { status: 'denied' }
  | { status: 'error'; message: string }
  /** `offline`: showing the copy cached on this device (possibly empty) because there's no connection. */
  | { status: 'ready'; items: FieldSummary[]; offline: boolean };

export const fieldSummariesCol = (uid: string, projectId: string) => collection(db, 'users', uid, 'projects', projectId, 'fieldSummaries');

/** Newest first by reviewedAt; documents without a timestamp sort last. */
export function sortSummaries(items: FieldSummary[]): FieldSummary[] {
  return [...items].sort((a, b) => (b.reviewedAt ?? -Infinity) - (a.reviewedAt ?? -Infinity));
}

export function useOnline() {
  const [online, setOnline] = useState(() => navigator.onLine);
  useEffect(() => {
    const up = () => setOnline(true);
    const down = () => setOnline(false);
    window.addEventListener('online', up);
    window.addEventListener('offline', down);
    return () => {
      window.removeEventListener('online', up);
      window.removeEventListener('offline', down);
    };
  }, []);
  return online;
}

/** The newest reviewed field summary's text for a design (for Design with AI's starting text), or '' when there's
 *  none, nobody is signed in, or it can't be read right now. */
export async function latestFieldSummary(projectId: string): Promise<string> {
  const uid = auth.currentUser?.uid;
  if (!uid || !projectId) return '';
  try {
    const snap = await getDocs(query(fieldSummariesCol(uid, projectId), orderBy('reviewedAt', 'desc'), limit(1)));
    const text = snap.docs[0]?.data().text;
    return typeof text === 'string' ? text.trim() : '';
  } catch {
    return '';
  }
}

/** Live list of a project's reviewed field summaries for the signed-in account. */
export function useFieldSummaries(projectId: string | null | undefined): FieldSummariesState {
  const { status: authStatus, user } = useAuth();
  const uid = authStatus === 'signed-in' ? (user?.uid ?? null) : null;
  const online = useOnline();
  const [state, setState] = useState<FieldSummariesState>({ status: 'loading' });

  useEffect(() => {
    if (!uid || !projectId) {
      setState(authStatus === 'loading' ? { status: 'loading' } : { status: 'signed-out' });
      return;
    }
    setState({ status: 'loading' });
    const q = query(fieldSummariesCol(uid, projectId), orderBy('reviewedAt', 'desc'));
    return onSnapshot(
      q,
      { includeMetadataChanges: true },
      (snap) => {
        const items = snap.docs.map((d) => {
          const data = d.data({ serverTimestamps: 'estimate' }) as { text?: unknown; visitId?: unknown; reviewedAt?: Timestamp | null };
          return {
            id: d.id,
            text: typeof data.text === 'string' ? data.text : '',
            visitId: typeof data.visitId === 'string' ? data.visitId : '',
            reviewedAt: data.reviewedAt && typeof data.reviewedAt.toMillis === 'function' ? data.reviewedAt.toMillis() : null,
          };
        });
        // A cache-only snapshot while online is just the first paint before the server answers.
        if (snap.metadata.fromCache && navigator.onLine && items.length === 0) return;
        setState({ status: 'ready', items: sortSummaries(items), offline: snap.metadata.fromCache });
      },
      (err) => {
        if (err.code === 'permission-denied') setState({ status: 'denied' });
        else setState({ status: 'error', message: err.message });
      },
    );
  }, [uid, projectId, authStatus]);

  // While offline, the listener may never answer if nothing is cached; show the offline state instead of loading.
  if (!online && state.status === 'loading' && uid && projectId) return { status: 'ready', items: [], offline: true };
  if (state.status === 'ready' && !online && !state.offline) return { ...state, offline: true };
  return state;
}
