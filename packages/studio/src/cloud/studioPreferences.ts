// Account-owned Studio appearance, shared by web and Windows. Firestore's persistent cache is the online queue;
// a strict, per-account localStorage fallback applies immediately when the account opens.
import { useSyncExternalStore } from 'react';
import { doc, getDoc, onSnapshot, setDoc } from 'firebase/firestore';
import { auth, db } from './firebase';
import { store } from '../app/store';
import { readStudioTheme, type StudioTheme } from '../app/themes';
import {
  nextStudioPreferenceModified,
  parseStudioPreference,
  studioPreferenceSessionIsCurrent,
  StudioPreferenceCoordinator,
  type StudioPreference,
  type StudioPreferenceIdentity,
} from './studioPreferenceModel';

export type { StudioPreference } from './studioPreferenceModel';

const LOCAL_PREFIX = 'groundwork.studioPreference.v1:';
const LEGACY_CLAIMED = 'groundwork.studioPreference.legacyClaimed.v1';

export type StudioPreferenceSaveState = 'local' | 'saving' | 'synced' | 'offline' | 'error';
export interface StudioPreferenceStatus {
  uid: string | null;
  state: StudioPreferenceSaveState;
  error: string | null;
}

interface PreferenceSession {
  identity: StudioPreferenceIdentity;
  unsubscribe: (() => void) | null;
  hasLocalPreference: boolean;
  legacyCandidate: boolean;
  writes: Map<number, Promise<void>>;
}

let generation = 0;
let session: PreferenceSession | null = null;
let status: StudioPreferenceStatus = { uid: null, state: 'local', error: null };
const listeners = new Set<() => void>();

function setStatus(next: StudioPreferenceStatus) {
  status = next;
  listeners.forEach((listener) => listener());
}

function applyPreference(
  identity: StudioPreferenceIdentity,
  preference: StudioPreference,
) {
  if (!session || auth.currentUser?.uid !== identity.uid
      || !studioPreferenceSessionIsCurrent(identity, session.identity)) return;
  store.set((state) => ({
    config: {
      ...state.config,
      webTheme: preference.studioTheme,
      webThemeModified: preference.modified,
    },
  }));
}

const coordinator = new StudioPreferenceCoordinator(applyPreference);

function localKey(uid: string) {
  return `${LOCAL_PREFIX}${uid}`;
}

function readLocalPreference(uid: string): StudioPreference | null {
  try {
    const raw = localStorage.getItem(localKey(uid));
    return raw ? parseStudioPreference(JSON.parse(raw)) : null;
  } catch {
    return null;
  }
}

function writeLocalPreference(uid: string, preference: StudioPreference) {
  try {
    localStorage.setItem(localKey(uid), JSON.stringify(preference));
  } catch {
    // The in-memory config still applies; Firestore remains the durable account copy.
  }
}

function abortAccountChanged(): never {
  throw new DOMException('The signed-in account changed before the Studio preference completed.', 'AbortError');
}

function currentSession(uid: string): PreferenceSession {
  if (auth.currentUser?.uid !== uid || !session || session.identity.uid !== uid
      || !studioPreferenceSessionIsCurrent(session.identity, coordinator.currentIdentity())) {
    abortAccountChanged();
  }
  return session;
}

function preferenceRef(uid: string) {
  return doc(db, 'users', uid, 'preferences', 'studio');
}

function readableError(error: unknown) {
  const code = (error as { code?: string }).code;
  if (code === 'permission-denied') return 'Your account is not allowed to save appearance settings.';
  if (code === 'unavailable') return 'Appearance settings could not reach the cloud yet.';
  return error instanceof Error ? error.message : String(error);
}

function online(): boolean {
  return typeof navigator === 'undefined' || navigator.onLine;
}

async function queueCloudPreference(
  identity: StudioPreferenceIdentity,
  preference: StudioPreference,
): Promise<void> {
  const active = currentSession(identity.uid);
  if (!studioPreferenceSessionIsCurrent(identity, active.identity)) abortAccountChanged();
  const existing = active.writes.get(preference.modified);
  if (existing) return existing;

  setStatus({
    uid: identity.uid,
    state: online() ? 'saving' : 'offline',
    error: null,
  });
  const write = setDoc(preferenceRef(identity.uid), preference)
    .then(() => {
      if (session !== active || !studioPreferenceSessionIsCurrent(identity, active.identity)) return;
      const current = coordinator.currentPreference();
      if (current?.modified === preference.modified) {
        setStatus({ uid: identity.uid, state: 'synced', error: null });
      }
    })
    .catch((error) => {
      if (session === active && studioPreferenceSessionIsCurrent(identity, active.identity)) {
        setStatus({ uid: identity.uid, state: online() ? 'error' : 'offline', error: readableError(error) });
      }
    })
    .finally(() => {
      if (active.writes.get(preference.modified) === write) active.writes.delete(preference.modified);
    });
  active.writes.set(preference.modified, write);
  return write;
}

function acceptCloudPreference(
  identity: StudioPreferenceIdentity,
  preference: StudioPreference | null,
  fromCache = false,
) {
  const active = currentSession(identity.uid);
  if (!preference) {
    if (active.legacyCandidate && fromCache) return;
    if (active.legacyCandidate) {
      const legacy = coordinator.currentPreference();
      if (legacy) {
        active.legacyCandidate = false;
        const seeded = { ...legacy, modified: nextStudioPreferenceModified(legacy.modified) };
        writeLocalPreference(identity.uid, seeded);
        coordinator.accept(identity, seeded);
        active.hasLocalPreference = true;
        void queueCloudPreference(identity, seeded);
      }
    } else if (active.hasLocalPreference) {
      const local = coordinator.currentPreference();
      if (local) void queueCloudPreference(identity, local);
    }
    return;
  }
  const result = coordinator.accept(identity, preference, active.legacyCandidate);
  if (result === 'stale') return;
  if (result === 'apply') {
    active.legacyCandidate = false;
    active.hasLocalPreference = true;
    writeLocalPreference(identity.uid, preference);
    setStatus({ uid: identity.uid, state: 'synced', error: null });
    return;
  }
  const local = coordinator.currentPreference();
  if (local && local.modified > preference.modified) {
    void queueCloudPreference(identity, local);
  } else if (local?.modified === preference.modified) {
    writeLocalPreference(identity.uid, preference);
    setStatus({ uid: identity.uid, state: 'synced', error: null });
  }
}

/** Read the signed-in account's preference. A changed account turns into an AbortError. */
export async function getStudioPreference(uid: string): Promise<StudioPreference | null> {
  const active = currentSession(uid);
  const expected = active.identity;
  const snap = await getDoc(preferenceRef(uid));
  if (auth.currentUser?.uid !== uid
      || !studioPreferenceSessionIsCurrent(expected, active.identity)
      || session !== active) abortAccountChanged();
  if (!snap.exists()) return null;
  const parsed = parseStudioPreference(snap.data());
  if (!parsed) {
    setStatus({ uid, state: 'error', error: 'The appearance preference saved to this account is invalid.' });
    return null;
  }
  return parsed;
}

/** Subscribe for the current signed-in account; every callback is generation guarded. */
export function listenStudioPreference(
  uid: string,
  onPreference: (preference: StudioPreference | null, fromCache: boolean) => void,
  onError: (error: unknown) => void,
): () => void {
  const active = currentSession(uid);
  const expected = active.identity;
  return onSnapshot(
    preferenceRef(uid),
    (snap) => {
      if (auth.currentUser?.uid !== uid || session !== active
          || !studioPreferenceSessionIsCurrent(expected, active.identity)) return;
      if (!snap.exists()) return onPreference(null, snap.metadata.fromCache);
      const parsed = parseStudioPreference(snap.data());
      if (!parsed) {
        setStatus({ uid, state: 'error', error: 'The appearance preference saved to this account is invalid.' });
        return;
      }
      onPreference(parsed, snap.metadata.fromCache);
    },
    (error) => {
      if (auth.currentUser?.uid === uid && session === active
          && studioPreferenceSessionIsCurrent(expected, active.identity)) onError(error);
    },
  );
}

function firstPreferenceForAccount(uid: string): {
  preference: StudioPreference;
  isLocalChoice: boolean;
  legacyCandidate: boolean;
} {
  const saved = readLocalPreference(uid);
  if (saved) return { preference: saved, isLocalChoice: true, legacyCandidate: false };

  let claimLegacy = false;
  try {
    claimLegacy = !localStorage.getItem(LEGACY_CLAIMED);
  } catch {
    // Do not claim a browser-global legacy choice when storage is unavailable.
  }
  if (claimLegacy) {
    const config = store.get().config;
    const preference: StudioPreference = {
      schemaVersion: 1,
      studioTheme: readStudioTheme(config.webTheme ?? config.theme),
      modified: config.webThemeModified,
    };
    writeLocalPreference(uid, preference);
    try {
      localStorage.setItem(LEGACY_CLAIMED, uid);
    } catch {
      // The cloud copy and per-account fallback are still attempted.
    }
    return { preference, isLocalChoice: true, legacyCandidate: true };
  }

  // Never let account A's global visual setting become B's preference while B's local/cloud copy is loading.
  return {
    preference: { schemaVersion: 1, studioTheme: 'dark', modified: 0 },
    isLocalChoice: false,
    legacyCandidate: false,
  };
}

/**
 * Apply this account's local fallback immediately, then listen to Firestore for the cross-device value.
 * `get` starts in parallel so an uncached remote choice is applied soon after the account gate opens.
 */
export function startStudioPreferences(uid: string): void {
  stopStudioPreferences();
  if (auth.currentUser?.uid !== uid) abortAccountChanged();
  const { preference, isLocalChoice, legacyCandidate } = firstPreferenceForAccount(uid);
  const identity = { uid, generation: ++generation };
  const next: PreferenceSession = {
    identity,
    unsubscribe: null,
    hasLocalPreference: isLocalChoice,
    legacyCandidate,
    writes: new Map(),
  };
  session = next;
  coordinator.begin(uid, identity.generation, preference);
  setStatus({ uid, state: isLocalChoice ? (online() ? 'saving' : 'offline') : 'local', error: null });

  next.unsubscribe = listenStudioPreference(
    uid,
    (cloud, fromCache) => acceptCloudPreference(identity, cloud, fromCache),
    (error) => setStatus({ uid, state: online() ? 'error' : 'offline', error: readableError(error) }),
  );
  void getStudioPreference(uid)
    .then((cloud) => {
      if (session === next && studioPreferenceSessionIsCurrent(identity, next.identity)) {
        acceptCloudPreference(identity, cloud);
      }
    })
    .catch((error) => {
      if (session === next && studioPreferenceSessionIsCurrent(identity, next.identity)
          && (error as { name?: string }).name !== 'AbortError') {
        setStatus({ uid, state: online() ? 'local' : 'offline', error: readableError(error) });
      }
    });
}

/** Save locally first so a manual choice survives reloads and offline work, then queue the LWW cloud write. */
export async function saveStudioPreference(studioTheme: StudioTheme, accountId?: string): Promise<void> {
  const active = session;
  if (!active) throw new DOMException('Sign in before changing the account appearance.', 'AbortError');
  const uid = accountId ?? active.identity.uid;
  if (active.identity.uid !== uid) abortAccountChanged();
  const previous = coordinator.currentPreference()?.modified;
  const configModified = store.get().config.webThemeModified;
  const preference: StudioPreference = {
    schemaVersion: 1,
    studioTheme,
    modified: nextStudioPreferenceModified(Math.max(previous ?? 0, configModified ?? 0)),
  };
  active.hasLocalPreference = true;
  active.legacyCandidate = false;
  writeLocalPreference(uid, preference);
  coordinator.accept(active.identity, preference);
  return queueCloudPreference(active.identity, preference);
}

export function flushStudioPreferences(uid?: string): Promise<void> {
  if (!session || (uid && uid !== session.identity.uid)) return Promise.resolve();
  return Promise.allSettled([...session.writes.values()]).then(() => undefined);
}

export function stopStudioPreferences(): void {
  const old = session;
  session = null;
  coordinator.stop();
  generation++;
  old?.unsubscribe?.();
  old?.writes.clear();
  setStatus({ uid: null, state: 'local', error: null });
}

export function useStudioPreferenceStatus(): StudioPreferenceStatus {
  return useSyncExternalStore(
    (listener) => {
      listeners.add(listener);
      return () => listeners.delete(listener);
    },
    () => status,
  );
}
