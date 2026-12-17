// Changed on two devices: cloud sync found a design edited both here and on another device since this one last synced
// (cloud/sync.ts resolveProjectClash). The other device's copy is now in place and this device's copy was kept, as a
// version in Version history or as a new "conflicted copy" design. Here the designer picks which one to keep working on.
import { useState } from 'react';
import { store } from '../app/store';
import { flushSave, loadProject } from '../app/persistence';
import { loadVersionProject } from '../cloud/versions';
import type { SyncClash } from '../cloud/sync';
import { restoreInto } from './VersionHistory';
import { Modal } from './Dialogs';
import { Button } from './kit';

const when = (ms: number) => new Date(ms).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' });
const errText = (e: unknown) => (e instanceof Error ? e.message : String(e));

/** Opens a saved design in the editor (saving whatever is open first). False when it isn't on this device. */
async function openSaved(id: string): Promise<boolean> {
  if (store.get().screen === 'editor' && store.get().project.id === id) return true;
  await flushSave();
  const p = await loadProject(id);
  if (!p) return false;
  store.loadProject(p);
  return true;
}

export function SyncClashDialog({ clash, onClose }: { clash: SyncClash; onClose: () => void }) {
  const [busy, setBusy] = useState(false);
  const kept = clash.kept;

  const run = async (job: () => Promise<void>) => {
    if (busy) return;
    setBusy(true);
    try {
      await job();
      onClose();
    } catch (e) {
      store.toast(errText(e), 'error');
      setBusy(false);
    }
  };

  const useMine = () => run(async () => {
    if (kept.kind !== 'version') return;
    if (!(await openSaved(clash.projectId))) throw new Error('That design isn’t on this device any more.');
    await restoreInto(await loadVersionProject(kept.version), kept.version.createdAt);
    store.toast('Your edits are back in place. The other device’s copy is kept in Version history.', 'success');
  });

  const openMine = () => run(async () => {
    if (kept.kind !== 'copy') return;
    if (!(await openSaved(kept.projectId))) throw new Error('The conflicted copy isn’t on this device yet.');
  });

  const openTheirs = () => run(async () => {
    if (!(await openSaved(clash.projectId))) throw new Error('That design isn’t on this device any more.');
  });

  return (
    <Modal
      title="Changed on two devices"
      onClose={onClose}
      foot={
        <>
          {kept.kind === 'version' ? (
            <Button disabled={busy} onClick={() => void useMine()}>{busy ? 'Restoring…' : 'Use my edits instead'}</Button>
          ) : (
            <Button disabled={busy} onClick={() => void openMine()}>Open my copy</Button>
          )}
          <Button variant="primary" disabled={busy} onClick={() => void openTheirs()}>Keep the other device’s</Button>
        </>
      }
    >
      <p>
        “{clash.projectName}” was saved on another device ({when(clash.theirsModified)}) after this one last synced, and it was
        changed here too ({when(clash.mineModified)}). Nothing was lost: both copies are kept.
      </p>
      {kept.kind === 'version' ? (
        <p className="muted">
          The design now has the other device’s changes. Your edits from this device are saved in its Version history, so
          you can switch back now or later.
        </p>
      ) : (
        <p className="muted">
          The design now has the other device’s changes. Your edits from this device are in a new design, “{kept.name}”.
        </p>
      )}
    </Modal>
  );
}
