// Change history: after cloud sync saves a design to the account, keep a copy of it as a 'change' version, so the
// designer can go back to any day, or any single change, from Version history on any device. Quick edits are grouped:
// at most one change per design every CHANGE_INTERVAL_MS (the first save is kept at once, and if more saves come
// inside the window, the design as it is when the window ends is kept too, so the end of a burst isn't lost). After
// keeping one, aged-out changes are removed (changesToPrune). Only the device that made the edits keeps them; a design
// that arrives from another device was already kept there. Signed out (or in Field's Studio) nothing is kept.
import type { Project } from '../model/types';
import { currentUser } from './auth';
import { deleteVersion, listVersions, saveVersionToAccount } from './versions';
import { changeRecordDecision, changesToPrune } from './versionsModel';

/** At most this many aged-out changes are removed after each one kept, so a long-unused design catches up gradually. */
const PRUNE_BATCH = 40;

interface DesignState {
  last: number | null;
  timer: ReturnType<typeof setTimeout> | null;
}

const designs = new Map<string, DesignState>();
const keyOf = (uid: string, projectId: string) => `${uid}\n${projectId}`;

export interface ChangeSource {
  uid: string;
  projectId: string;
  /** The design as this device has it now. */
  load: () => Promise<Project | null>;
  /** False once the account session that saved it has ended. */
  stillCurrent: () => boolean;
}

/** Cloud sync just saved this design to the account. */
export function noteDesignSynced(source: ChangeSource, now: number = Date.now()): void {
  const key = keyOf(source.uid, source.projectId);
  const state = designs.get(key) ?? { last: null, timer: null };
  designs.set(key, state);
  const decision = changeRecordDecision(state.last, now);
  if (decision.kind === 'now') {
    if (state.timer) clearTimeout(state.timer);
    state.timer = null;
    state.last = now;
    void keepChange(source);
    return;
  }
  if (state.timer) return; // the end of this window is already booked
  state.timer = setTimeout(() => {
    state.timer = null;
    state.last = Date.now();
    void keepChange(source);
  }, Math.max(0, decision.at - now));
}

/** Drops pending changes (signed out, or the account changed). */
export function stopChangeHistory(): void {
  for (const s of designs.values()) if (s.timer) clearTimeout(s.timer);
  designs.clear();
}

async function keepChange(source: ChangeSource): Promise<void> {
  try {
    if (!source.stillCurrent() || currentUser()?.uid !== source.uid) return;
    const project = await source.load();
    if (!project || project.id !== source.projectId || !source.stillCurrent() || currentUser()?.uid !== source.uid) return;
    const kept = await saveVersionToAccount({ project, reason: 'change' });
    if (!kept) return;
    const stale = changesToPrune(await listVersions(source.projectId), Date.now()).slice(0, PRUNE_BATCH);
    for (const v of stale) {
      if (!source.stillCurrent() || currentUser()?.uid !== source.uid) return;
      await deleteVersion(v);
    }
  } catch (e) {
    // History is a convenience: a failed save here never interrupts the designer (sync itself already succeeded).
    console.warn('Change history: could not keep a change', e);
  }
}
