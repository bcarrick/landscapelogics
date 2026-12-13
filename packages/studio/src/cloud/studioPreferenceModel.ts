import { readStudioTheme, type StudioTheme } from '../app/themes';

export interface StudioPreference {
  schemaVersion: 1;
  studioTheme: StudioTheme;
  modified: number;
}

export interface StudioPreferenceIdentity {
  uid: string;
  generation: number;
}

const MAX_MILLISECOND_TIMESTAMP = 8_640_000_000_000_000;
const PREFERENCE_KEYS = new Set(['schemaVersion', 'studioTheme', 'modified']);

/** Strictly validate the account-owned Firestore preference before applying it. */
export function parseStudioPreference(data: Record<string, unknown> | undefined): StudioPreference | null {
  if (!data || Object.keys(data).some((key) => !PREFERENCE_KEYS.has(key))) return null;
  if (!('schemaVersion' in data) || !('studioTheme' in data) || !('modified' in data)) return null;
  if (data.schemaVersion !== 1 || typeof data.studioTheme !== 'string') return null;
  if (readStudioTheme(data.studioTheme) !== data.studioTheme) return null;
  if (typeof data.modified !== 'number' || !Number.isFinite(data.modified)
      || data.modified < 0 || data.modified > MAX_MILLISECOND_TIMESTAMP) return null;
  return {
    schemaVersion: 1,
    studioTheme: data.studioTheme as StudioTheme,
    modified: data.modified,
  };
}

/** Every local save is newer than both the previous value and the wall clock's current millisecond. */
export function nextStudioPreferenceModified(previous: number | undefined, now = Date.now()): number {
  return typeof previous === 'number' && Number.isFinite(previous) && previous >= now
    ? previous + 1
    : now;
}

export function studioPreferenceSessionIsCurrent(
  expected: StudioPreferenceIdentity,
  current: StudioPreferenceIdentity | null,
): boolean {
  return !!current && expected.uid === current.uid && expected.generation === current.generation;
}

/**
 * Holds only the newest preference for one account generation. The callback is the single place that applies a
 * remote/local choice to Studio, which makes stale account listeners harmless.
 */
export class StudioPreferenceCoordinator {
  private identity: StudioPreferenceIdentity | null = null;
  private preference: StudioPreference | null = null;

  constructor(private readonly apply: (identity: StudioPreferenceIdentity, preference: StudioPreference) => void) {}

  begin(
    uid: string,
    generation: number,
    initial: StudioPreference | null = null,
  ): StudioPreferenceIdentity {
    const identity = { uid, generation };
    this.identity = identity;
    this.preference = initial;
    if (initial) this.apply(identity, initial);
    return identity;
  }

  accept(
    identity: StudioPreferenceIdentity,
    incoming: StudioPreference,
    preferIncoming = false,
  ): 'apply' | 'keep' | 'stale' {
    if (!studioPreferenceSessionIsCurrent(identity, this.identity)) return 'stale';
    if (!preferIncoming && this.preference && incoming.modified <= this.preference.modified) return 'keep';
    this.preference = incoming;
    this.apply(identity, incoming);
    return 'apply';
  }

  currentIdentity(): StudioPreferenceIdentity | null {
    return this.identity;
  }

  currentPreference(): StudioPreference | null {
    return this.preference;
  }

  stop() {
    this.identity = null;
    this.preference = null;
  }
}
