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
import { mergeSummaries, summarySources, type SummarySource } from '../crm/visitNotes';
import type { FieldVisitOrigin } from '../model/types';

/** The design whose briefs are wanted: a design imported from a Field visit also reads the phone's linked project. */
export type SummaryProject = string | { id: string; fieldVisit?: Pick<FieldVisitOrigin, 'visitId' | 'linkedProjectId'> };

function sourcesFor(project: SummaryProject | null | undefined): SummarySource[] {
  if (!project) return [];
  return summarySources(typeof project === 'string' ? { id: project } : project);
}

function readSummary(id: string, data: { text?: unknown; visitId?: unknown; reviewedAt?: Timestamp | null }): FieldSummary {
  return {
    id,
    text: typeof data.text === 'string' ? data.text : '',
    visitId: typeof data.visitId === 'string' ? data.visitId : '',
    reviewedAt: data.reviewedAt && typeof data.reviewedAt.toMillis === 'function' ? data.reviewedAt.toMillis() : null,
  };
}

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
 *  none, nobody is signed in, or it can't be read right now. A design imported from a Field visit also finds the
 *  briefs the phone saved for that visit on its linked project (crm/visitNotes.ts). */
export async function latestFieldSummary(project: SummaryProject): Promise<string> {
  return (await fieldSummariesFor(project))[0]?.text.trim() ?? '';
}

/** Every reviewed brief for a design, newest first ([] when signed out or unreadable). */
export async function fieldSummariesFor(project: SummaryProject): Promise<FieldSummary[]> {
  const uid = auth.currentUser?.uid;
  const sources = sourcesFor(project);
  if (!uid || !sources.length) return [];
  const lists = await Promise.all(
    sources.map(async (source) => {
      try {
        // The linked project may hold other visits' briefs, so it's read whole and filtered here (no extra index).
        const q = source.visitId
          ? query(fieldSummariesCol(uid, source.projectId), orderBy('reviewedAt', 'desc'))
          : query(fieldSummariesCol(uid, source.projectId), orderBy('reviewedAt', 'desc'), limit(20));
        const snap = await getDocs(q);
        return { source, items: snap.docs.map((d) => readSummary(d.id, d.data({ serverTimestamps: 'estimate' }))) };
      } catch {
        return { source, items: [] as FieldSummary[] };
      }
    }),
  );
  return mergeSummaries(lists).filter((s) => s.text.trim());
}

/** Live list of a design's reviewed field summaries for the signed-in account (its own, and for a design imported from
 *  a Field visit, the ones saved for that visit on the phone's linked project). */
export function useFieldSummaries(project: SummaryProject | null | undefined): FieldSummariesState {
  const { status: authStatus, user } = useAuth();
  const uid = authStatus === 'signed-in' ? (user?.uid ?? null) : null;
  const online = useOnline();
  const [state, setState] = useState<FieldSummariesState>({ status: 'loading' });
  const sources = sourcesFor(project);
  const key = sources.map((s) => `${s.projectId}|${s.visitId ?? ''}`).join(',');

  useEffect(() => {
    const list = key ? key.split(',').map((k) => {
      const [projectId, visitId] = k.split('|');
      return visitId ? { projectId, visitId } : { projectId };
    }) : [];
    if (!uid || !list.length) {
      setState(authStatus === 'loading' ? { status: 'loading' } : { status: 'signed-out' });
      return;
    }
    setState({ status: 'loading' });
    // Each source answers on its own; the list shows once the design's own project has answered.
    const answers: ({ items: FieldSummary[]; offline: boolean } | null)[] = list.map(() => null);
    const publish = () => {
      if (!answers[0]) return;
      const ready = answers.map((a, i) => ({ source: list[i], items: a?.items ?? [] }));
      setState({ status: 'ready', items: mergeSummaries(ready), offline: answers.some((a) => a?.offline) });
    };
    const stops = list.map((source, i) =>
      onSnapshot(
        query(fieldSummariesCol(uid, source.projectId), orderBy('reviewedAt', 'desc')),
        { includeMetadataChanges: true },
        (snap) => {
          const items = snap.docs.map((d) => readSummary(d.id, d.data({ serverTimestamps: 'estimate' })));
          // A cache-only snapshot while online is just the first paint before the server answers.
          if (snap.metadata.fromCache && navigator.onLine && items.length === 0) return;
          answers[i] = { items, offline: snap.metadata.fromCache };
          publish();
        },
        (err) => {
          if (i > 0) {
            // The linked project may be deleted or unreadable; the design's own briefs still show.
            answers[i] = { items: [], offline: false };
            publish();
          } else if (err.code === 'permission-denied') setState({ status: 'denied' });
          else setState({ status: 'error', message: err.message });
        },
      ),
    );
    return () => stops.forEach((stop) => stop());
  }, [uid, key, authStatus]);

  // While offline, the listener may never answer if nothing is cached; show the offline state instead of loading.
  if (!online && state.status === 'loading' && uid && key) return { status: 'ready', items: [], offline: true };
  if (state.status === 'ready' && !online && !state.offline) return { ...state, offline: true };
  return state;
}
