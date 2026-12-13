// Starting and ending a signed-in session: switch to the account's own storage, merge with the cloud, and on
// sign-out finish any pending saves and uploads first.
import type { User } from 'firebase/auth';
import { useUserStorage, adoptLegacyData, flushSave } from '../app/persistence';
import { startSync, stopSync, flushUploads } from './sync';
import { flushUploadsForSignOut } from './projectSync';
import { signOut } from './auth';
import { store } from '../app/store';
import { flushStudioPreferences, startStudioPreferences, stopStudioPreferences } from './studioPreferences';

export async function startUserSession(user: User, onProgress: (msg: string) => void): Promise<void> {
  stopSync();
  startStudioPreferences(user.uid);
  const storage = useUserStorage(user.uid);
  const moved = await adoptLegacyData(user.uid, storage);
  if (!storage.isCurrent()) return;
  if (moved) onProgress(`Moving ${moved} project${moved === 1 ? '' : 's'} into your account…`);
  if (!storage.isCurrent()) return;
  await startSync(user.uid, storage, onProgress);
}

export async function endUserSession(): Promise<void> {
  try {
    await flushSave();
    await flushUploadsForSignOut(navigator.onLine, () => Promise.all([
      flushUploads(),
      flushStudioPreferences(),
    ]).then(() => undefined));
  } finally {
    stopSync();
    stopStudioPreferences();
    store.set({ screen: 'home', selection: [], dialog: null });
    await signOut();
  }
}
