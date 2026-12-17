// Version history: saved versions of the open design, kept in the account so they show on every device (web,
// Windows, Mac). A version is taken by itself when a client proposal PDF is made or a homeowner link is published,
// before a restore, and when the designer clicks Save version. The dialog lists them with Restore, Open a copy,
// Download and Delete, plus the few backups this browser keeps on its own. Storage and Firestore are in
// cloud/versions.ts.
import { useEffect, useState } from 'react';
import { Copy, Download, History, RotateCcw, Save, Trash2 } from 'lucide-react';
import { store, useStore } from '../app/store';
import { exportProjectFile, flushSave, listAutosaves, openAndKeep } from '../app/persistence';
import { useAuth } from '../cloud/auth';
import { deleteVersion, loadVersionProject, saveVersionToAccount, useVersions } from '../cloud/versions';
import { formatBytes } from '../cloud/captureArchiveModel';
import { restoredProject, versionReasonLabel, versionTitle, type DesignVersion, type VersionReason } from '../cloud/versionsModel';
import { copiedProjectCrm } from '../crm/types';
import type { Project } from '../model/types';
import { uid } from '../lib/random';
import { Modal } from './Dialogs';
import { Button, IconButton, TextInput } from './kit';

const errText = (e: unknown) => (e instanceof Error ? e.message : String(e));
const when = (ms: number) => new Date(ms).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' });

/** Puts a saved copy of the open design in place, keeping its name and pipeline, as one undoable change. */
export async function restoreInto(version: Project, takenAt: number, before: VersionReason = 'restore'): Promise<void> {
  const current = store.get().project;
  // Keep what's there now first, so the restore itself can be taken back on any device.
  await saveVersionToAccount({ project: current, reason: before, label: `Before restoring the ${when(takenAt)} version` }).catch(() => null);
  store.replaceProject(restoredProject(current, version, takenAt, Date.now(), uid('act')));
  await flushSave();
}

/** Opens a saved copy as a new design of its own (the original stays as it is). */
async function openAsCopy(version: Project, takenAt: number): Promise<void> {
  await flushSave();
  const now = Date.now();
  const copy: Project = JSON.parse(JSON.stringify(version));
  copy.id = uid('prj');
  copy.name = `${version.name} (${new Date(takenAt).toLocaleDateString(undefined, { dateStyle: 'medium' })} version)`;
  copy.created = now;
  copy.modified = now;
  copy.crm = {
    ...copiedProjectCrm(version.crm, copy.id),
    optionTier: '',
    optionLabel: '',
    activities: [{ id: uid('act'), date: now, kind: 'note', text: `Opened from the version of "${version.name}" saved ${when(takenAt)}` }],
  };
  await openAndKeep(copy);
}

export function VersionHistoryDialog({ onClose }: { onClose: () => void }) {
  const signedIn = useAuth().status === 'signed-in';
  const project = useStore((s) => s.project);
  const { versions, loading, error } = useVersions(signedIn ? project.id : '');
  const [label, setLabel] = useState('');
  const [busy, setBusy] = useState<string | null>(null);
  const [backups, setBackups] = useState<{ t: number; p: Project }[]>([]);

  useEffect(() => {
    void listAutosaves(project.id).then(setBackups).catch(() => setBackups([]));
    // Only when another design opens: an autosave backup is taken every few minutes, not on each edit.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [project.id]);

  const run = async (key: string, job: () => Promise<void>) => {
    if (busy) return;
    setBusy(key);
    try {
      await job();
    } catch (e) {
      store.toast(errText(e), 'error');
    }
    setBusy(null);
  };

  const saveNow = () => run('save', async () => {
    await flushSave();
    const saved = await saveVersionToAccount({ project: store.get().project, reason: 'manual', label });
    if (saved) {
      setLabel('');
      store.toast('Saved a version of this design in your account', 'success');
    }
  });

  const restore = (v: DesignVersion) => {
    if (!window.confirm(`Restore the design to the version from ${when(v.createdAt)}?\n\nThe drawing, plants and settings go back to that version. The name, client, stage and activity log stay as they are. What's there now is kept as a version first, and Undo takes the restore back.`)) return;
    void run(v.id, async () => {
      await restoreInto(await loadVersionProject(v), v.createdAt);
      store.toast('Restored the design. Undo takes it back.', 'success');
      onClose();
    });
  };

  const restoreBackup = (b: { t: number; p: Project }) => {
    if (!window.confirm(`Restore the design to this browser's backup from ${when(b.t)}?\n\nThe name, client, stage and activity log stay as they are, and Undo takes it back.`)) return;
    void run('b' + b.t, async () => {
      await restoreInto({ ...b.p, id: project.id }, b.t);
      store.toast('Restored the backup. Undo takes it back.', 'success');
      onClose();
    });
  };

  const copy = (v: DesignVersion) => run(v.id + 'c', async () => {
    await openAsCopy(await loadVersionProject(v), v.createdAt);
    store.toast('Opened the version as a new design', 'success');
    onClose();
  });

  const download = (v: DesignVersion) => run(v.id + 'd', async () => {
    const p = await loadVersionProject(v);
    exportProjectFile({ ...p, name: `${p.name} ${new Date(v.createdAt).toISOString().slice(0, 10)}` });
  });

  const remove = (v: DesignVersion) => {
    if (!window.confirm(`Delete the version from ${when(v.createdAt)}? It's removed from your account on every device.`)) return;
    void run(v.id + 'x', async () => {
      await deleteVersion(v);
      store.toast('Deleted the version', 'success');
    });
  };

  return (
    <Modal title={`Version history · ${project.name}`} wide onClose={onClose}>
      {!signedIn ? (
        <div className="tip">Sign in to keep versions of this design in your account, so you can go back to the one you showed the client on any device.</div>
      ) : (
        <>
          <div className="version-save-row">
            <TextInput value={label} onChange={setLabel} placeholder="Name this version (optional), e.g. Shown to client Tuesday" onEnter={() => void saveNow()} />
            <Button variant="primary" icon={<Save size={14} />} disabled={!!busy} onClick={() => void saveNow()}>
              {busy === 'save' ? 'Saving…' : 'Save version'}
            </Button>
          </div>
          <div className="tip">
            A version is also kept by itself each time you make a client proposal PDF or publish a homeowner link. Versions are in your account, so the web app, Windows and the Mac all see them.
          </div>
          {loading && !versions.length && <div className="tip">Looking for saved versions…</div>}
          {error && <div className="tip">Couldn't load versions: {error}</div>}
          {!loading && !error && !versions.length && <div className="tip">No versions yet.</div>}
          <div className="capture-data-list version-list">
            {versions.map((v) => (
              <div key={v.id} className="capture-data-item version-item">
                <div className="saved-doc-icon"><History size={18} /></div>
                <div className="capture-data-info">
                  <div className="capture-data-title">{versionTitle(v)}</div>
                  <div className="muted">
                    {when(v.createdAt)}
                    {v.label ? ` · ${versionReasonLabel(v.reason)}` : ''}
                    {` · ${v.objects} object${v.objects === 1 ? '' : 's'} · ${formatBytes(v.bytes)}`}
                  </div>
                  <div className="capture-data-actions">
                    <Button small icon={<RotateCcw size={13} />} disabled={!!busy} onClick={() => restore(v)}>
                      {busy === v.id ? 'Restoring…' : 'Restore'}
                    </Button>
                    <Button small icon={<Copy size={13} />} disabled={!!busy} onClick={() => void copy(v)}>
                      {busy === v.id + 'c' ? 'Opening…' : 'Open a copy'}
                    </Button>
                    <Button small icon={<Download size={13} />} disabled={!!busy} onClick={() => void download(v)}>
                      {busy === v.id + 'd' ? 'Downloading…' : 'Download'}
                    </Button>
                    <IconButton label="Delete version" disabled={!!busy} onClick={() => remove(v)}><Trash2 size={13} /></IconButton>
                  </div>
                </div>
              </div>
            ))}
          </div>
        </>
      )}
      {backups.length > 0 && (
        <>
          <div className="home-section-label" style={{ marginTop: 14 }}>Backups in this browser only</div>
          <div className="capture-data-list version-list">
            {backups.map((b) => (
              <div key={b.t} className="capture-data-item version-item">
                <div className="capture-data-info">
                  <div className="capture-data-title">Autosave backup</div>
                  <div className="muted">{when(b.t)} · {b.p.objects.length} object{b.p.objects.length === 1 ? '' : 's'}</div>
                  <div className="capture-data-actions">
                    <Button small icon={<RotateCcw size={13} />} disabled={!!busy} onClick={() => restoreBackup(b)}>
                      {busy === 'b' + b.t ? 'Restoring…' : 'Restore'}
                    </Button>
                  </div>
                </div>
              </div>
            ))}
          </div>
        </>
      )}
    </Modal>
  );
}
