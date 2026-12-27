// Version history: the open design's change history and saved versions, kept in the account so they show on every
// device (web, Windows, Mac). Changes are kept by themselves as the designer works (cloud/changeHistory.ts); a
// version is also taken when a client proposal PDF is made or a homeowner link is published, before a restore, and
// when the designer clicks Save version. The dialog lists them by day, each day collapsed to a count, with Restore
// end of day, and each entry with Restore, Open a copy, Download and Delete, plus the few backups this browser keeps
// on its own. Every restore keeps what's there now first, so history stays one line and a restore can be undone.
// Storage and Firestore are in cloud/versions.ts.
import { useEffect, useMemo, useState } from 'react';
import { ChevronDown, ChevronRight, Copy, Download, History, Pencil, RotateCcw, Save, Trash2 } from 'lucide-react';
import { store, useStore } from '../app/store';
import { exportProjectFile, flushSave, listAutosaves, openAndKeep } from '../app/persistence';
import { useAuth } from '../cloud/auth';
import { deleteVersion, loadVersionProject, saveVersionToAccount, useVersions } from '../cloud/versions';
import { formatBytes } from '../cloud/captureArchiveModel';
import {
  CHANGE_INTERVAL_MS,
  KEEP_DAILY_CHANGE_DAYS,
  KEEP_EVERY_CHANGE_DAYS,
  historyByDay,
  historyDaySummary,
  localDayKey,
  objectDeltas,
  restoredProject,
  versionReasonLabel,
  versionTitle,
  type DesignVersion,
  type HistoryDay,
  type VersionReason,
} from '../cloud/versionsModel';
import { copiedProjectCrm } from '../crm/types';
import type { Project } from '../model/types';
import { uid } from '../lib/random';
import { Modal } from './Dialogs';
import { Button, EmptyState, IconButton, ListSkeleton, StatusBadge, TextInput, requestConfirm } from './kit';

const errText = (e: unknown) => (e instanceof Error ? e.message : String(e));
const when = (ms: number) => new Date(ms).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' });
const time = (ms: number) => new Date(ms).toLocaleTimeString(undefined, { timeStyle: 'short' });

/** "Today", "Yesterday" or "Tue, Dec 16, 2026" for a YYYY-MM-DD day key. */
function dayTitle(key: string, now: number = Date.now()): string {
  if (key === localDayKey(now)) return 'Today';
  if (key === localDayKey(now - 24 * 60 * 60 * 1000)) return 'Yesterday';
  const [y, m, d] = key.split('-').map(Number);
  return new Date(y, m - 1, d).toLocaleDateString(undefined, { weekday: 'short', month: 'short', day: 'numeric', year: 'numeric' });
}

const objectsText = (n: number, delta: number | undefined) =>
  `${n} object${n === 1 ? '' : 's'}${delta ? ` (${delta > 0 ? '+' : '−'}${Math.abs(delta)})` : ''}`;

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
  const [open, setOpen] = useState<Set<string>>(() => new Set());
  const days = useMemo(() => historyByDay(versions), [versions]);
  const deltas = useMemo(() => objectDeltas(versions), [versions]);
  const toggleDay = (key: string) => setOpen((s) => {
    const next = new Set(s);
    if (next.has(key)) next.delete(key);
    else next.add(key);
    return next;
  });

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

  const restore = async (v: DesignVersion, day?: HistoryDay) => {
    const what = day ? `how it was at the end of ${dayTitle(day.key).replace(/^(Today|Yesterday)$/, (t) => t.toLowerCase())} (last saved ${time(v.createdAt)})` : `the version from ${when(v.createdAt)}`;
    const ok = await requestConfirm({
      title: 'Restore design version?',
      message: `Restore the design to ${what}? The drawing, plants and settings go back to that point while the name, client, stage and activity log stay as they are. What's there now is kept as a version first, and Undo reverses the restore.`,
      confirmLabel: 'Restore version',
    });
    if (!ok) return;
    void run(day ? 'day' + day.key : v.id, async () => {
      await restoreInto(await loadVersionProject(v), v.createdAt);
      store.toast('Restored the design. Undo takes it back.', 'success');
      onClose();
    });
  };

  const restoreBackup = async (b: { t: number; p: Project }) => {
    const ok = await requestConfirm({
      title: 'Restore browser backup?',
      message: `Restore the design to this browser's backup from ${when(b.t)}? The name, client, stage and activity log stay as they are, and Undo reverses it.`,
      confirmLabel: 'Restore backup',
    });
    if (!ok) return;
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

  const remove = async (v: DesignVersion) => {
    const ok = await requestConfirm({
      title: v.reason === 'change' ? 'Delete change?' : 'Delete version?',
      message: `Delete ${v.reason === 'change' ? 'the change' : 'the version'} from ${when(v.createdAt)}? It will be removed from your account on every device.`,
      confirmLabel: 'Delete',
      danger: true,
    });
    if (!ok) return;
    void run(v.id + 'x', async () => {
      await deleteVersion(v);
      store.toast(v.reason === 'change' ? 'Deleted the change from the history' : 'Deleted the version', 'success');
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
            Your changes are kept here by themselves as you work, at most one every {Math.round(CHANGE_INTERVAL_MS / 60000)} minutes. A version is also kept each time you make a client proposal PDF or publish a homeowner link. Every change stays for {KEEP_EVERY_CHANGE_DAYS} days, then the last one of each day stays for a year ({KEEP_DAILY_CHANGE_DAYS} days). It's all in your account, so the web app, Windows and the Mac see the same history.
          </div>
          {loading && !versions.length && <ListSkeleton rows={3} label="Loading version history" />}
          {error && <EmptyState icon={<History size={18} />} title="Couldn't load version history" text={error} tone="error" />}
          {!loading && !error && !versions.length && (
            <EmptyState
              icon={<History size={18} />}
              title="No history yet"
              text="Changes save automatically as you work, and whenever you generate a proposal PDF or publish a homeowner link."
            />
          )}
          <div className="version-list">
            {days.map((day) => {
              const expanded = open.has(day.key);
              return (
                <div key={day.key} className="history-day">
                  <div className="history-day-head">
                    <button type="button" className="history-day-toggle" aria-expanded={expanded} onClick={() => toggleDay(day.key)}>
                      {expanded ? <ChevronDown size={15} /> : <ChevronRight size={15} />}
                      <span className="history-day-title">{dayTitle(day.key)}</span>
                      <span className="muted">{historyDaySummary(day)}</span>
                    </button>
                    {day.restorePoint && (
                      <Button small icon={<RotateCcw size={13} />} disabled={!!busy} onClick={() => restore(day.restorePoint!, day)}>
                        {busy === 'day' + day.key ? 'Restoring…' : 'Restore end of day'}
                      </Button>
                    )}
                  </div>
                  {expanded && (
                    <div className="capture-data-list">
                      {day.entries.map((v) => (
                        <div
                          key={v.id}
                          role="button"
                          tabIndex={0}
                          className="capture-data-item version-item interactive-row"
                          onClick={() => !busy && void restore(v)}
                          onKeyDown={(e) => {
                            if ((e.key === 'Enter' || e.key === ' ') && !busy) {
                              e.preventDefault();
                              void restore(v);
                            }
                          }}
                        >
                          <div className="saved-doc-icon">{v.reason === 'change' ? <Pencil size={16} /> : <History size={18} />}</div>
                          <div className="capture-data-info">
                            <div className="capture-data-title" style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                              <span>{v.reason === 'change' ? `Changes at ${time(v.createdAt)}` : versionTitle(v)}</span>
                              {v.reason === 'conflict' && <StatusBadge tone="warn">Sync clash</StatusBadge>}
                            </div>
                            <div className="muted tabular-nums">
                              {v.reason === 'change' ? '' : `${time(v.createdAt)} · `}
                              {v.label && v.reason !== 'change' ? `${versionReasonLabel(v.reason)} · ` : ''}
                              {`${objectsText(v.objects, v.reason === 'conflict' ? undefined : deltas.get(v.id))} · ${formatBytes(v.bytes)}`}
                            </div>
                            <div className="capture-data-actions" onClick={(e) => e.stopPropagation()}>
                              <Button small icon={<RotateCcw size={13} />} disabled={!!busy} onClick={() => restore(v)}>
                                {busy === v.id ? 'Restoring…' : 'Restore'}
                              </Button>
                              <Button small icon={<Copy size={13} />} disabled={!!busy} onClick={() => void copy(v)}>
                                {busy === v.id + 'c' ? 'Opening…' : 'Open a copy'}
                              </Button>
                              <Button small icon={<Download size={13} />} disabled={!!busy} onClick={() => void download(v)}>
                                {busy === v.id + 'd' ? 'Downloading…' : 'Download'}
                              </Button>
                              <IconButton label="Delete from history" disabled={!!busy} onClick={() => remove(v)}><Trash2 size={13} /></IconButton>
                            </div>
                          </div>
                          <ChevronRight size={15} className="ll-row-chevron" style={{ alignSelf: 'center' }} aria-hidden="true" />
                        </div>
                      ))}
                    </div>
                  )}
                </div>
              );
            })}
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
