// Home → Trash: projects and clients deleted in the last 30 days, with Restore and Delete forever.
import { useEffect, useState } from 'react';
import { ChevronRight, Kanban, RotateCcw, Trash2, Users } from 'lucide-react';
import { store } from '../app/store';
import {
  TRASH_DAYS,
  trashDaysLeft,
  deleteTrashItemForever,
  emptyTrash,
  listTrash,
  onTrashChange,
  purgeExpiredTrash,
  restoreTrashItem,
  type TrashItem,
} from '../app/trash';
import { onProjectListChange } from '../app/persistence';
import { onClientListChange } from '../crm/clients';
import { EmptyState, ListSkeleton, StatusBadge, requestConfirm } from './kit';


function fmtDate(ms: number) {
  try {
    return new Date(ms).toLocaleDateString(undefined, { month: 'short', day: 'numeric' });
  } catch {
    return '';
  }
}

function daysLeft(item: TrashItem, now: number) {
  const days = trashDaysLeft(item.expiresAt, now);
  return days <= 1 ? 'Deleted for good within a day' : `${days} days left`;
}

/** The Trash list; `onRestored` refreshes Home's lists after a restore. */
export function TrashView({ query, onRestored }: { query: string; onRestored?: () => void }) {
  const [items, setItems] = useState<TrashItem[] | null>(null);
  const [busy, setBusy] = useState<string | null>(null);

  useEffect(() => {
    let live = true;
    const refresh = () => {
      void listTrash().then((list) => {
        if (live) setItems(list);
      });
    };
    refresh();
    void purgeExpiredTrash().then(refresh).catch(() => undefined);
    const offTrash = onTrashChange(refresh);
    const offProjects = onProjectListChange(refresh);
    const offClients = onClientListChange(refresh);
    return () => {
      live = false;
      offTrash();
      offProjects();
      offClients();
    };
  }, []);

  const q = query.trim().toLowerCase();
  const shown = (items ?? []).filter((i) => !q || `${i.name} ${i.detail}`.toLowerCase().includes(q));
  const now = Date.now();

  const restore = async (item: TrashItem) => {
    setBusy(item.key);
    try {
      await restoreTrashItem(item.key);
      store.toast(`Restored "${item.name}"`, 'success');
      onRestored?.();
    } catch (e) {
      store.toast(e instanceof Error ? e.message : String(e), 'error');
    } finally {
      setBusy(null);
    }
  };

  const deleteForever = async (item: TrashItem) => {
    const what = item.kind === 'project' ? 'project, its design and its media' : 'client';
    const ok = await requestConfirm({
      title: 'Delete forever?',
      message: `Delete "${item.name}" for good? The ${what} can't be restored after this.`,
      confirmLabel: 'Delete forever',
      danger: true,
    });
    if (!ok) return;
    setBusy(item.key);
    try {
      await deleteTrashItemForever(item.key);
    } catch {
      store.toast('Couldn’t delete it for good. Check your connection and try again.', 'error');
    } finally {
      setBusy(null);
    }
  };

  const empty = async () => {
    if (!items?.length) return;
    const ok = await requestConfirm({
      title: 'Empty Trash?',
      message: `Delete all ${items.length} item${items.length === 1 ? '' : 's'} in the Trash for good? This can't be undone.`,
      confirmLabel: 'Empty Trash',
      danger: true,
    });
    if (!ok) return;
    setBusy('all');
    try {
      await emptyTrash();
    } catch {
      store.toast('Couldn’t empty the Trash. Check your connection and try again.', 'error');
    } finally {
      setBusy(null);
    }
  };

  return (
    <>
      <div className="home-section-label" style={{ justifyContent: 'space-between' }}>
        <span style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
          <Trash2 size={12} /> Deleted in the last {TRASH_DAYS} days
        </span>
        {!!items?.length && (
          <button className="btn btn-sm btn-danger" disabled={busy !== null} onClick={() => void empty()}>
            Empty Trash
          </button>
        )}
      </div>
      {items === null ? (
        <ListSkeleton rows={3} label="Loading Trash" />
      ) : shown.length === 0 ? (
        <EmptyState
          icon={<Trash2 size={20} />}
          title={items.length === 0 ? 'The Trash is empty' : 'Nothing matches your search'}
          text={
            items.length === 0
              ? `Deleted projects and clients stay here for ${TRASH_DAYS} days before being permanently removed.`
              : `No deleted items match “${query}”.`
          }
        />
      ) : (
        <div className="file-list">
          {shown.map((item) => {
            const left = trashDaysLeft(item.expiresAt, now);
            const expiringSoon = left <= 3;
            return (
              <div
                key={item.key}
                role="button"
                tabIndex={0}
                className="file-row interactive-row"
                onClick={() => busy === null && void restore(item)}
                onKeyDown={(e) => {
                  if ((e.key === 'Enter' || e.key === ' ') && busy === null) {
                    e.preventDefault();
                    void restore(item);
                  }
                }}
                title={`Click to restore "${item.name}"`}
              >
                {item.thumb ? (
                  <img src={item.thumb} alt="" style={{ width: 44, height: 30, objectFit: 'cover', borderRadius: 5 }} />
                ) : item.kind === 'project' ? (
                  <Kanban size={16} color="var(--text-3)" />
                ) : (
                  <Users size={16} color="var(--text-3)" />
                )}
                <div style={{ flex: 1, minWidth: 0 }}>
                  <div className="file-row-name">{item.name}</div>
                  <div className="file-row-meta">
                    {item.kind === 'project' ? 'Project' : 'Client'}
                    {item.detail ? ` · ${item.detail}` : ''}
                  </div>
                </div>
                {expiringSoon ? (
                  <StatusBadge tone="warn" title={`Deleted ${fmtDate(item.trashedAt)}`}>
                    {daysLeft(item, now)}
                  </StatusBadge>
                ) : (
                  <div className="file-row-meta" title={`Deleted ${fmtDate(item.trashedAt)}`}>
                    Deleted {fmtDate(item.trashedAt)} · {daysLeft(item, now)}
                  </div>
                )}
                <div style={{ display: 'inline-flex', alignItems: 'center', gap: 6 }} onClick={(e) => e.stopPropagation()}>
                  <button type="button" className="btn btn-sm" disabled={busy !== null} onClick={() => void restore(item)}>
                    <RotateCcw size={12} /> Restore
                  </button>
                  <button type="button" className="btn btn-sm btn-danger" disabled={busy !== null} onClick={() => void deleteForever(item)}>
                    Delete forever
                  </button>
                </div>
                <ChevronRight size={15} className="ll-row-chevron" aria-hidden="true" />
              </div>
            );
          })}
        </div>
      )}
    </>
  );
}
