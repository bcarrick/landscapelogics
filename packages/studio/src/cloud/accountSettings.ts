// Settings that follow the signed-in account to every browser and the Windows app: units, grid, quality, tips,
// zoom and walk options, backup interval, company, designer, logo, Settings → Features and saved templates.
// Stored at users/{uid}/preferences/settings (see firestore.rules); the newer copy wins. The theme keeps its own
// preference document (studioPreferences.ts), which the Mac and Field apps also read.
import { doc, onSnapshot, setDoc } from 'firebase/firestore';
import { auth, db } from './firebase';
import { store } from '../app/store';
import { listTemplates, onTemplatesChange, replaceTemplates } from '../app/templates';
import {
  applySyncedConfig,
  parseAccountSettings,
  settingsFingerprint,
  settingsForCloud,
  type AccountSettings,
} from './accountSettingsModel';

const LOCAL_PREFIX = 'groundwork.accountSettings.v1:';
const SAVE_DELAY_MS = 1500;

interface LocalState {
  /** The modified time of the copy this browser last saved or applied. */
  modified: number;
  /** settingsFingerprint of that copy. */
  fingerprint: string;
}

interface Session {
  uid: string;
  local: LocalState;
  /** Set once the account's copy has been read, so this browser's defaults never replace it. */
  ready: boolean;
  timer: number | null;
  stop: (() => void)[];
}

let session: Session | null = null;

function readLocal(uid: string): LocalState {
  try {
    const raw = JSON.parse(localStorage.getItem(LOCAL_PREFIX + uid) ?? 'null');
    if (raw && typeof raw.modified === 'number' && typeof raw.fingerprint === 'string') return raw;
  } catch {
    /* fall through */
  }
  return { modified: 0, fingerprint: '' };
}

function writeLocal(s: Session) {
  try {
    localStorage.setItem(LOCAL_PREFIX + s.uid, JSON.stringify(s.local));
  } catch {
    /* the cloud copy is still saved */
  }
}

const current = () => settingsFingerprint(store.get().config, listTemplates());
const settingsRef = (uid: string) => doc(db, 'users', uid, 'preferences', 'settings');
const live = (s: Session) => session === s && auth.currentUser?.uid === s.uid;

function upload(s: Session) {
  if (!live(s)) return;
  const modified = Math.max(Date.now(), s.local.modified + 1);
  const data = settingsForCloud(store.get().config, listTemplates(), modified);
  s.local = { modified, fingerprint: current() };
  writeLocal(s);
  setDoc(settingsRef(s.uid), data).catch((e) => console.warn('Settings could not be saved to the account:', e));
}

function apply(s: Session, remote: AccountSettings) {
  store.set((st) => ({ config: applySyncedConfig(st.config, remote.config) }));
  if (remote.templates) replaceTemplates(remote.templates);
  s.local = { modified: remote.modified, fingerprint: current() };
  writeLocal(s);
}

function changed(s: Session) {
  if (!live(s) || !s.ready) return;
  if (s.timer != null) clearTimeout(s.timer);
  s.timer = window.setTimeout(() => {
    s.timer = null;
    if (live(s) && current() !== s.local.fingerprint) upload(s);
  }, SAVE_DELAY_MS);
}

export function startAccountSettings(uid: string): void {
  stopAccountSettings();
  const s: Session = { uid, local: readLocal(uid), ready: false, timer: null, stop: [] };
  session = s;

  let lastConfig = store.get().config;
  s.stop.push(store.subscribe(() => {
    const config = store.get().config;
    if (config === lastConfig) return;
    lastConfig = config;
    changed(s);
  }));
  s.stop.push(onTemplatesChange(() => changed(s)));

  s.stop.push(onSnapshot(
    settingsRef(uid),
    { includeMetadataChanges: false },
    (snap) => {
      if (!live(s)) return;
      if (!snap.exists()) {
        if (snap.metadata.fromCache) return; // wait for the server before seeding the account
        s.ready = true;
        upload(s);
        return;
      }
      const remote = parseAccountSettings(snap.data());
      if (!remote) return;
      const wasReady = s.ready;
      s.ready = true;
      if (remote.modified > s.local.modified) apply(s, remote);
      else if (remote.modified < s.local.modified || (!wasReady && current() !== s.local.fingerprint)) upload(s);
    },
    (e) => console.warn('Settings could not be read from the account:', e),
  ));
}

/** Save a pending change now (before sign-out). */
export function flushAccountSettings(): void {
  const s = session;
  if (!s || s.timer == null) return;
  clearTimeout(s.timer);
  s.timer = null;
  if (live(s) && s.ready && current() !== s.local.fingerprint) upload(s);
}

export function stopAccountSettings(): void {
  const s = session;
  session = null;
  if (!s) return;
  if (s.timer != null) clearTimeout(s.timer);
  s.stop.forEach((f) => f());
}
