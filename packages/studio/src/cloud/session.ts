// Starting and ending a signed-in session: switch to the account's own storage, merge with the cloud, and on
// sign-out finish any pending saves and uploads first.
import type { User } from 'firebase/auth';
import { useUserStorage, adoptLegacyData, flushSave, setMediaCloud } from '../app/persistence';
import { createMediaCloud } from './mediaSync';
import { createTrashCloud } from './trashSync';
import { setTrashCloud } from '../app/trash';
import { startSync, stopSync, flushUploads } from './sync';
import { flushUploadsForSignOut } from './projectSync';
import { signOut } from './auth';
import { store } from '../app/store';
import { flushStudioPreferences, startStudioPreferences, stopStudioPreferences } from './studioPreferences';
import { flushAccountSettings, startAccountSettings, stopAccountSettings } from './accountSettings';

export async function startUserSession(user: User, onProgress: (msg: string) => void): Promise<void> {
  stopSync();
  setTrashCloud(null);
  startStudioPreferences(user.uid);
  startAccountSettings(user.uid);
  setMediaCloud(createMediaCloud(user.uid));
  const storage = useUserStorage(user.uid);
  const moved = await adoptLegacyData(user.uid, storage);
  if (!storage.isCurrent()) return;
  if (moved) onProgress(`Moving ${moved} project${moved === 1 ? '' : 's'} into your account…`);
  if (!storage.isCurrent()) return;
  await startSync(user.uid, storage, onProgress);
  // After the first project merge, so the Trash compares against this account's own list.
  if (storage.isCurrent()) setTrashCloud(createTrashCloud(user.uid));
}

export async function endUserSession(): Promise<void> {
  try {
    await flushSave();
    flushAccountSettings();
    await flushUploadsForSignOut(navigator.onLine, () => Promise.all([
      flushUploads(),
      flushStudioPreferences(),
    ]).then(() => undefined));
  } finally {
    stopSync();
    setTrashCloud(null);
    stopStudioPreferences();
    stopAccountSettings();
    setMediaCloud(null);
    store.set({ screen: 'home', selection: [], dialog: null });
    await signOut();
  }
}
