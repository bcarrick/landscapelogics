// Visual Project Pipeline: KPI bar, Follow-Ups Due strip, 1-click status filters, Grid cards & drag-and-drop Kanban board.
import { useEffect, useMemo, useRef, useState } from 'react';
import { AnchoredMenu } from '../ui/AnchoredMenu';
import {
  LayoutGrid,
  Kanban,
  Bell,
  CheckCircle2,
  Clock,
  Trash2,
  Download,
  ListChecks,
  CalendarClock,
  MoreHorizontal,
  Pencil,
  Copy,
  FolderOpen,
  ArrowDownUp,
  Layers,
  ChevronsDownUp,
} from 'lucide-react';
import {
  PIPELINE_STAGES,
  ACTIVE_BOARD_STAGES,
  stageMeta,
  formatFollowUpBadge,
  followUpDaysDiff,
  todayISO,
  optionTierLabel,
  type ProjectStatus,
  type ClientRecord,
} from './types';
import { exportClientsAndPipeline, type CrmExportPlatform } from './exports';
import { updateProjectCrmFromHome, renameProject, duplicateProject, exportSavedProject, type ProjectMeta } from '../app/persistence';
import { restoreTrashItem, trashKey, trashProject, TRASH_DAYS } from '../app/trash';
import { store } from '../app/store';
import { useMobileLayout } from '../ui/device';
import { fmtMoney } from '../lib/units';
import { EmptyState, SpringPill, ViewTransition, cx } from '../ui/kit';
import { optionCountLabel, readOpenStacks, stackMembersOf, stackProjects, writeOpenStack } from './projectStacks';
import { projectCardAddress } from '../app/projectCardAddress';

/** "Edited just now", "Edited 5 min ago", "Edited yesterday", "Edited Mar 3". */
function fmtEdited(ms: number) {
  if (!ms) return '';
  const s = Math.round((Date.now() - ms) / 1000);
  if (s < 60) return 'Edited just now';
  const m = Math.round(s / 60);
  if (m < 60) return `Edited ${m} min ago`;
  const h = Math.round(m / 60);
  if (h < 24) return `Edited ${h} hr ago`;
  const d = Math.round(h / 24);
  if (d === 1) return 'Edited yesterday';
  if (d < 7) return `Edited ${d} days ago`;
  const date = new Date(ms);
  const sameYear = date.getFullYear() === new Date().getFullYear();
  return 'Edited ' + date.toLocaleDateString(undefined, { month: 'short', day: 'numeric', ...(sameYear ? {} : { year: 'numeric' }) });
}

type SortKey = 'edited' | 'name' | 'client' | 'value';
const SORT_KEY = 'groundwork.projectSort.v1';

/** Project title that turns into a text field when Rename is chosen in the card menu. */
function EditableTitle({ m, editing, onDone, className }: { m: ProjectMeta; editing: boolean; onDone: () => void; className: string }) {
  const [val, setVal] = useState(m.name);
  const ref = useRef<HTMLInputElement>(null);
  useEffect(() => {
    if (editing) {
      setVal(m.name);
      requestAnimationFrame(() => ref.current?.select());
    }
  }, [editing, m.name]);
  if (!editing) return <b className={className} title={m.name}>{m.name}</b>;
  const commit = async () => {
    if (val.trim() && val.trim() !== m.name) await renameProject(m.id, val);
    onDone();
  };
  return (
    <input
      ref={ref}
      className="card-rename"
      value={val}
      aria-label="Project name"
      onClick={(e) => e.stopPropagation()}
      onChange={(e) => setVal(e.target.value)}
      onBlur={() => void commit()}
      onKeyDown={(e) => {
        e.stopPropagation();
        if (e.key === 'Enter') void commit();
        if (e.key === 'Escape') onDone();
      }}
    />
  );
}

/** The "⋯" menu on a project card. */
function CardMenu({
  m,
  onOpen,
  onRename,
  onDuplicate,
  onDelete,
  stackCount = 0,
  onDeleteStack,
}: {
  m: ProjectMeta;
  onOpen: () => void;
  onRename: () => void;
  onDuplicate: () => void;
  onDelete: () => void;
  /** AI options built from this design (it heads a stack on the Projects page) */
  stackCount?: number;
  onDeleteStack?: () => void;
}) {
  const [open, setOpen] = useState(false);
  const btnRef = useRef<HTMLButtonElement>(null);
  const item = (icon: React.ReactNode, label: string, run: () => void, danger = false) => (
    <button
      type="button"
      className={cx('card-menu-item', danger && 'danger')}
      role="menuitem"
      onClick={(e) => {
        e.stopPropagation();
        setOpen(false);
        run();
      }}
    >
      {icon}
      {label}
    </button>
  );
  return (
    <div className={cx('card-menu-wrap', open && 'open')} onClick={(e) => e.stopPropagation()}>
      <button
        ref={btnRef}
        type="button"
        title={`More actions for ${m.name}`}
        aria-label={`More actions for ${m.name}`}
        aria-haspopup="menu"
        aria-expanded={open}
        className={cx('icon-btn', 'card-menu-btn', open && 'active')}
        onClick={() => setOpen((v) => !v)}
      >
        <MoreHorizontal size={15} />
      </button>
      {open && (
        <AnchoredMenu anchorRef={btnRef} className="card-menu" role="menu" onClose={() => setOpen(false)}>
          {item(<FolderOpen size={13} />, 'Open', onOpen)}
          {item(<Pencil size={13} />, 'Rename', onRename)}
          {item(<Copy size={13} />, 'Duplicate', onDuplicate)}
          {item(<Download size={13} />, 'Download file', () => void exportSavedProject(m.id))}
          <div className="card-menu-sep" />
          {stackCount > 0 && onDeleteStack ? (
            <>
              {item(<Trash2 size={13} />, `Delete with its ${optionCountLabel(stackCount)}`, onDeleteStack, true)}
              {item(<Trash2 size={13} />, 'Delete only this design', onDelete, true)}
            </>
          ) : (
            item(<Trash2 size={13} />, 'Delete', onDelete, true)
          )}
        </AnchoredMenu>
      )}
    </div>
  );
}

export function PipelineView({
  projects,
  clients,
  query,
  onOpen,
  onRefresh,
  pipeline = true,
  unread,
}: {
  /** Projects that just arrived from Field and haven't been opened yet: shown with a blue "New" dot. */
  unread?: ReadonlySet<string>;
  /** False when Settings → Features → Estimates & proposals is off: plain project cards with no stages, dollar
   *  figures, follow-ups, CRM export or Pipeline board. */
  pipeline?: boolean;
  projects: ProjectMeta[];
  clients: ClientRecord[];
  query: string;
  onOpen: (id: string) => void;
  onRefresh: () => void;
}) {
  const [chosenLayout, setLayout] = useState<'grid' | 'kanban'>('grid');
  const [chosenFilter, setStatusFilter] = useState<'all' | 'due' | 'won' | ProjectStatus>('all');
  const layout = pipeline ? chosenLayout : 'grid';
  const statusFilter = pipeline ? chosenFilter : 'all';
  const [dragId, setDragId] = useState<string | null>(null);
  const [dropStage, setDropStage] = useState<ProjectStatus | null>(null);
  const [exportOpen, setExportOpen] = useState(false);
  const exportBtnRef = useRef<HTMLButtonElement>(null);
  const mobile = useMobileLayout();
  const [renaming, setRenaming] = useState<string | null>(null);
  const [hidden, setHidden] = useState<Set<string>>(() => new Set());
  const [chosenSort, setSort] = useState<SortKey>(() => (localStorage.getItem(SORT_KEY) as SortKey) || 'edited');
  const sort: SortKey = !pipeline && chosenSort === 'value' ? 'edited' : chosenSort;
  useEffect(() => {
    try {
      localStorage.setItem(SORT_KEY, chosenSort);
    } catch {
      /* ignore */
    }
  }, [chosenSort]);
  const q = query.trim().toLowerCase();

  // Compute pipeline KPIs across all saved projects
  const live = useMemo(() => projects.filter((p) => !hidden.has(p.id)), [projects, hidden]);
  const kpis = useMemo(() => {
    let activeTotal = 0;
    let activeCount = 0;
    let proposalTotal = 0;
    let proposalCount = 0;
    let wonTotal = 0;
    let wonCount = 0;
    let dueCount = 0;
    const byStatus: Record<string, number> = {};

    for (const p of live) {
      const st = p.status ?? 'designing';
      byStatus[st] = (byStatus[st] ?? 0) + 1;
      const val = p.estimateTotal ?? 0;
      const meta = stageMeta(st);
      if (meta.active) {
        activeTotal += val;
        activeCount++;
      }
      if (st === 'proposal-sent') {
        proposalTotal += val;
        proposalCount++;
      }
      if (st === 'approved' || st === 'in-construction') {
        wonTotal += val;
        wonCount++;
      }
      const diff = followUpDaysDiff(p.followUpDate);
      if (diff !== null && diff <= 3 && st !== 'completed' && st !== 'archived') {
        dueCount++;
      }
    }
    return { activeTotal, activeCount, proposalTotal, proposalCount, wonTotal, wonCount, dueCount, byStatus };
  }, [live]);

  const dueFollowUps = useMemo(() => {
    return live
      .filter((p) => {
        const st = p.status ?? 'designing';
        if (st === 'completed' || st === 'archived') return false;
        const diff = followUpDaysDiff(p.followUpDate);
        return diff !== null && diff <= 3;
      })
      .sort((a, b) => (followUpDaysDiff(a.followUpDate) ?? 999) - (followUpDaysDiff(b.followUpDate) ?? 999));
  }, [live]);

  const filtered = useMemo(() => {
    const list = live.filter((p) => {
      const st = p.status ?? 'designing';
      if (statusFilter === 'due') {
        const diff = followUpDaysDiff(p.followUpDate);
        if (diff === null || diff > 3 || st === 'completed' || st === 'archived') return false;
      } else if (statusFilter === 'won') {
        if (st !== 'approved' && st !== 'in-construction') return false;
      } else if (statusFilter !== 'all' && st !== statusFilter) {
        return false;
      }
      if (!q) return true;
      return (
        p.name.toLowerCase().includes(q) ||
        (p.client ?? '').toLowerCase().includes(q) ||
        (p.address ?? '').toLowerCase().includes(q) ||
        (p.quoteNumber ?? '').toLowerCase().includes(q) ||
        stageMeta(st).label.toLowerCase().includes(q)
      );
    });
    const by: Record<SortKey, (a: ProjectMeta, b: ProjectMeta) => number> = {
      edited: (a, b) => b.modified - a.modified,
      name: (a, b) => a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: 'base' }),
      client: (a, b) => (a.client || '\uffff').localeCompare(b.client || '\uffff', undefined, { sensitivity: 'base' }) || b.modified - a.modified,
      value: (a, b) => (b.estimateTotal ?? 0) - (a.estimateTotal ?? 0),
    };
    return list.sort(by[sort]);
  }, [live, statusFilter, q, sort]);

  // AI options built from a design show as one stacked card with it, which fans out (crm/projectStacks.ts).
  const stacked = useMemo(() => stackProjects(filtered), [filtered]);
  const [openStacks, setOpenStacks] = useState<Set<string>>(() => readOpenStacks());
  const toggleStack = (id: string) => setOpenStacks(writeOpenStack(id, !openStacks.has(id)));

  const baseBoardStages: ProjectStatus[] = filtered.some((p) => p.status === 'archived') ? [...ACTIVE_BOARD_STAGES, 'archived'] : ACTIVE_BOARD_STAGES;
  const boardStages: ProjectStatus[] =
    statusFilter === 'won'
      ? baseBoardStages.filter((s) => s === 'approved' || s === 'in-construction')
      : statusFilter !== 'all' && statusFilter !== 'due'
        ? [statusFilter]
        : baseBoardStages;

  const moveStage = async (id: string, nextStatus: ProjectStatus) => {
    await updateProjectCrmFromHome(id, { status: nextStatus });
    onRefresh();
  };

  const completeFollowUp = async (p: ProjectMeta) => {
    await updateProjectCrmFromHome(
      p.id,
      { followUpDate: '', followUpNote: '' },
      `Completed follow-up${p.followUpNote ? `: ${p.followUpNote}` : ''}`,
    );
    onRefresh();
  };

  const snoozeFollowUp = async (p: ProjectMeta, days: number) => {
    const nextDate = todayISO(days);
    await updateProjectCrmFromHome(p.id, { followUpDate: nextDate }, `Rescheduled follow-up to ${nextDate}`);
    onRefresh();
  };

  // Delete moves the project to the Trash (Home → Trash) for 30 days; Undo puts it straight back. A design that heads
  // a stack of AI options can go with its options (they'd otherwise be left as cards of their own): all of them move
  // to the Trash together, and Undo brings them all back.
  const handleDelete = (m: ProjectMeta, alsoIds: ProjectMeta[] = []) => {
    const all = [m, ...alsoIds];
    const ids = all.map((x) => x.id);
    setHidden((h) => new Set([...h, ...ids]));
    const unhide = () => setHidden((h) => {
      const n = new Set(h);
      for (const id of ids) n.delete(id);
      return n;
    });
    void (async () => {
      const moved: ProjectMeta[] = [];
      for (const x of all) if (await trashProject(x.id)) moved.push(x);
      return moved;
    })().then(
      (moved) => {
        onRefresh();
        unhide();
        if (!moved.length) return;
        const what = moved.length === 1 ? `"${moved[0].name}"` : `"${m.name}" and its ${optionCountLabel(moved.length - (moved[0] === m ? 1 : 0))}`;
        store.toast(`Moved ${what} to the Trash. ${moved.length === 1 ? "It's" : "They're"} kept for ${TRASH_DAYS} days.`, 'info', {
          label: 'Undo',
          run: () => {
            void Promise.all(moved.map((x) => restoreTrashItem(trashKey('project', x.id))))
              .then(onRefresh)
              .catch((e: unknown) => store.toast(e instanceof Error ? e.message : String(e), 'error'));
          },
        });
      },
      () => {
        unhide();
        store.toast(`Couldn’t delete "${m.name}". Try again.`, 'error');
      },
    );
  };
  const handleDuplicate = async (m: ProjectMeta) => {
    const id = await duplicateProject(m.id);
    if (id) {
      onRefresh();
      store.toast(`Made a copy of "${m.name}"`, 'success');
    }
  };
  const menuFor = (m: ProjectMeta) => {
    const options = stackMembersOf(m.id, live);
    return (
      <CardMenu
        m={m}
        onOpen={() => onOpen(m.id)}
        onRename={() => setRenaming(m.id)}
        onDuplicate={() => void handleDuplicate(m)}
        onDelete={() => handleDelete(m)}
        stackCount={options.length}
        onDeleteStack={() => handleDelete(m, options)}
      />
    );
  };
  const finishRename = () => {
    setRenaming(null);
    onRefresh();
  };

  const renderCard = (m: ProjectMeta, stack?: { count: number; open: boolean }, inStack = false) => {
    const st = stageMeta(m.status);
    const fu = formatFollowUpBadge(m.followUpDate);
    const opt = optionTierLabel(m.optionTier, m.optionLabel);
    return (
      <div key={m.id} className={cx('recent-card crm-card', stack && !stack.open && 'is-stack', inStack && 'in-stack')} onClick={() => onOpen(m.id)}>
        <div
          className="recent-thumb"
          style={m.thumb ? { backgroundImage: `url(${m.thumb})` } : undefined}
        >
          {pipeline && <span className="card-stage-badge" style={{ color: st.color, background: 'rgba(18, 20, 24, 0.88)', borderColor: st.color + '55' }}>
            <span className="stage-dot" style={{ background: st.color }} />
            {st.label}
          </span>}
          {pipeline && opt && <span className="card-opt-badge">{opt}</span>}
          {unread?.has(m.id) && <span className="card-unread-badge" title="New from Field. Opening it clears the dot."><span className="unread-dot" /> New</span>}
          {stack && (
            <button
              className="card-stack-btn"
              title={stack.open ? 'Stack the AI options under this design again' : `Fan out the ${optionCountLabel(stack.count)} built from this design`}
              aria-expanded={stack.open}
              onClick={(e) => {
                e.stopPropagation();
                toggleStack(m.id);
              }}
            >
              {stack.open ? <ChevronsDownUp size={12} /> : <Layers size={12} />}
              {stack.open ? 'Stack' : optionCountLabel(stack.count)}
            </button>
          )}
        </div>
        <div className="recent-meta">
          <div className="crm-card-top">
            <div style={{ minWidth: 0, flex: 1 }}>
              <EditableTitle m={m} editing={renaming === m.id} onDone={finishRename} className="crm-card-title" />
            </div>
            {pipeline && (m.estimateTotal ?? 0) > 0 && (
              <span className="crm-card-price">{fmtMoney(m.estimateTotal!)}</span>
            )}
          </div>
          {projectCardAddress(m.name, m.address) && (
            <span className="crm-card-address" title={m.address}>{projectCardAddress(m.name, m.address)}</span>
          )}
          <span className="crm-card-sub">
            {m.client ? `${m.client} · ` : ''}
            {fmtEdited(m.modified)}
          </span>
          <div className="crm-card-foot" onClick={(e) => e.stopPropagation()}>
            {pipeline && <select
              className="card-stage-select"
              value={m.status ?? 'designing'}
              onChange={(e) => void moveStage(m.id, e.target.value as ProjectStatus)}
              title="Change pipeline stage"
            >
              {PIPELINE_STAGES.map((s) => (
                <option key={s.id} value={s.id}>
                  {s.label}
                </option>
              ))}
            </select>}
            <div className="grow" />
            {(m.pendingRevisions ?? 0) > 0 && (
              <span className="card-mini-chip" title={`${m.pendingRevisions} open revision items`}>
                <ListChecks size={11} /> {m.pendingRevisions}
              </span>
            )}
            {pipeline && fu && (
              <span className={cx('fu-badge', fu.tone)} title={m.followUpNote || 'Next follow-up'}>
                <CalendarClock size={10} /> {fu.text}
              </span>
            )}
          </div>
        </div>
        {menuFor(m)}
      </div>
    );
  };

  return (
    <div className="crm-pipeline">
      {/* KPI Summary Bar */}
      {pipeline && projects.length > 0 && (
        <div className="crm-kpi-row" role="group" aria-label="Pipeline metrics">
          <button
            type="button"
            className={cx('crm-kpi', statusFilter === 'all' && 'active')}
            aria-pressed={statusFilter === 'all'}
            onClick={() => setStatusFilter('all')}
          >
            <span className="crm-kpi-label">Active Pipeline</span>
            <span className="crm-kpi-val">{fmtMoney(kpis.activeTotal)}</span>
            <span className="crm-kpi-sub">{kpis.activeCount} active project{kpis.activeCount === 1 ? '' : 's'}</span>
          </button>
          <button
            type="button"
            className={cx('crm-kpi', statusFilter === 'proposal-sent' && 'active')}
            aria-pressed={statusFilter === 'proposal-sent'}
            onClick={() => setStatusFilter(statusFilter === 'proposal-sent' ? 'all' : 'proposal-sent')}
          >
            <span className="crm-kpi-label">Proposals Sent</span>
            <span className="crm-kpi-val tone-warn">{fmtMoney(kpis.proposalTotal)}</span>
            <span className="crm-kpi-sub">{kpis.proposalCount} awaiting approval</span>
          </button>
          <button
            type="button"
            className={cx('crm-kpi', statusFilter === 'won' && 'active')}
            aria-pressed={statusFilter === 'won'}
            onClick={() => setStatusFilter(statusFilter === 'won' ? 'all' : 'won')}
          >
            <span className="crm-kpi-label">Approved &amp; Building</span>
            <span className="crm-kpi-val tone-success">{fmtMoney(kpis.wonTotal)}</span>
            <span className="crm-kpi-sub">{kpis.wonCount} won project{kpis.wonCount === 1 ? '' : 's'}</span>
          </button>
          <button
            type="button"
            className={cx('crm-kpi', kpis.dueCount > 0 && 'alert', statusFilter === 'due' && 'active')}
            aria-pressed={statusFilter === 'due'}
            onClick={() => setStatusFilter(statusFilter === 'due' || kpis.dueCount === 0 ? 'all' : 'due')}
          >
            <span className="crm-kpi-label">Follow-Ups Due</span>
            <span className={cx('crm-kpi-val', kpis.dueCount > 0 ? 'tone-warn' : 'tone-muted')}>
              {kpis.dueCount}
            </span>
            <span className="crm-kpi-sub">{kpis.dueCount > 0 ? 'Click to filter due' : 'All caught up'}</span>
          </button>
        </div>
      )}

      {/* Overdue / Due-Soon Follow-Ups Strip */}
      {pipeline && dueFollowUps.length > 0 && (
        <div className="followup-strip">
          <div className="followup-head">
            <Bell size={13} color="var(--warning-text, #ffa94d)" />
            <span>Follow-Ups Due ({dueFollowUps.length})</span>
          </div>
          <div className="followup-list">
            {dueFollowUps.map((p) => {
              const badge = formatFollowUpBadge(p.followUpDate);
              return (
                <div key={p.id} className="followup-card">
                  {badge && <span className={cx('fu-badge', badge.tone)}>{badge.text}</span>}
                  <div className="followup-info" onClick={() => onOpen(p.id)}>
                    <b>{p.name}</b>
                    <span>
                      {p.client ? `${p.client} · ` : ''}
                      {p.followUpNote || `Stage: ${stageMeta(p.status).label}`}
                    </span>
                  </div>
                  <div className="followup-actions">
                    <button className="btn btn-sm" onClick={() => onOpen(p.id)}>
                      Open
                    </button>
                    <button className="btn btn-sm" title="Snooze 3 days" onClick={() => void snoozeFollowUp(p, 3)}>
                      <Clock size={12} /> +3d
                    </button>
                    <button className="btn btn-sm btn-primary" title="Mark follow-up done" onClick={() => void completeFollowUp(p)}>
                      <CheckCircle2 size={12} /> Done
                    </button>
                  </div>
                </div>
              );
            })}
          </div>
        </div>
      )}

      {/* Filter Pills + Grid/Kanban Switcher + Export */}
      <div className="pipeline-toolbar">
        {pipeline ? (
        <div className="pipeline-filters" role="group" aria-label="Filter projects by stage">
          <button
            type="button"
            className={cx('stage-pill', statusFilter === 'all' && 'active')}
            aria-pressed={statusFilter === 'all'}
            onClick={() => setStatusFilter('all')}
          >
            {statusFilter === 'all' && <SpringPill layoutId="pipeline-filter-pill" variant="soft" pill />}
            All <span className="stage-count">{live.length}</span>
          </button>
          {PIPELINE_STAGES.filter((s) => s.id !== 'archived' || (kpis.byStatus.archived ?? 0) > 0).map((s) => {
            const count = kpis.byStatus[s.id] ?? 0;
            const active = statusFilter === s.id;
            return (
              <button
                type="button"
                key={s.id}
                className={cx('stage-pill', active && 'active')}
                aria-pressed={active}
                onClick={() => setStatusFilter(active ? 'all' : s.id)}
              >
                {active && <SpringPill layoutId="pipeline-filter-pill" variant="soft" pill />}
                <span className="stage-dot" style={{ background: s.color }} />
                {s.short}
                {count > 0 && <span className="stage-count">{count}</span>}
              </button>
            );
          })}
        </div>
        ) : (
          <div className="pipeline-filters" />
        )}

        <div className="pipeline-right">
          <label className="sort-select" title="Sort projects">
            <ArrowDownUp size={13} />
            <select value={sort} onChange={(e) => setSort(e.target.value as SortKey)} aria-label="Sort projects">
              <option value="edited">Last edited</option>
              <option value="name">Name</option>
              <option value="client">Client</option>
              {pipeline && <option value="value">Estimate</option>}
            </select>
          </label>
          {pipeline && !mobile && (
          <div style={{ position: 'relative' }}>
            <button
              ref={exportBtnRef}
              type="button"
              className="btn btn-sm"
              aria-haspopup="menu"
              aria-expanded={exportOpen}
              onClick={() => setExportOpen((v) => !v)}
              title="Export Pipeline & Clients CSV for Jobber, QuickBooks, HubSpot, or Excel"
            >
              <Download size={13} /> Export CRM
            </button>
            {exportOpen && (
              <AnchoredMenu anchorRef={exportBtnRef} className="crm-export-menu" role="menu" ariaLabel="Export CRM" closeOnMouseLeave onClose={() => setExportOpen(false)}>
                {(
                  [
                    ['jobber', 'Jobber (Clients CSV)'],
                    ['hubspot', 'HubSpot (Pipeline Deals CSV)'],
                    ['quickbooks', 'QuickBooks (Customers CSV)'],
                    ['universal', 'Universal Pipeline CSV'],
                  ] as [CrmExportPlatform, string][]
                ).map(([pid, label]) => (
                  <button
                    key={pid}
                    type="button"
                    role="menuitem"
                    className="crm-export-opt"
                    onClick={() => {
                      setExportOpen(false);
                      exportClientsAndPipeline(clients, projects, pid);
                    }}
                  >
                    {label}
                  </button>
                ))}
              </AnchoredMenu>
            )}
          </div>

          )}
          {pipeline && !mobile && (
          <div className="view-toggle" role="group" aria-label="Project layout">
            <button type="button" className={cx(layout === 'grid' && 'active')} aria-pressed={layout === 'grid'} onClick={() => setLayout('grid')} title="Card grid view">
              {layout === 'grid' && <SpringPill layoutId="pipeline-view-pill" variant="surface" />}
              <LayoutGrid size={13} style={{ verticalAlign: -2, marginRight: 4 }} />
              Grid
            </button>
            <button type="button" className={cx(layout === 'kanban' && 'active')} aria-pressed={layout === 'kanban'} onClick={() => setLayout('kanban')} title="Drag-and-drop Pipeline board">
              {layout === 'kanban' && <SpringPill layoutId="pipeline-view-pill" variant="surface" />}
              <Kanban size={13} style={{ verticalAlign: -2, marginRight: 4 }} />
              Pipeline
            </button>
          </div>
          )}
        </div>
      </div>

      {/* Empty state / Grid <-> Kanban Animated Swap */}
      {projects.length === 0 ? (
        <EmptyState
          icon={<LayoutGrid size={18} />}
          title="No saved projects yet"
          text="Create a new project, capture a property from an address, or load the sample backyard to start your pipeline."
        />
      ) : (
        <ViewTransition viewKey={mobile ? 'grid' : layout}>
          {layout === 'grid' || mobile ? (
            filtered.length === 0 ? (
              <EmptyState
                icon={<LayoutGrid size={18} />}
                title="No matching projects"
                text="Clear the current stage filter or search term to see all projects."
                action={
                  statusFilter !== 'all' ? (
                    <button type="button" className="btn btn-sm" onClick={() => setStatusFilter('all')}>
                      Show all projects
                    </button>
                  ) : undefined
                }
              />
            ) : (
          <div className="recent-grid">
            {stacked.map((item) => {
              if (item.kind === 'single') return renderCard(item.meta);
              const { root, options } = item;
              const open = openStacks.has(root.id);
              if (!open) return renderCard(root, { count: options.length, open });
              const prices = options.map((o) => o.estimateTotal ?? 0).filter((v) => v > 0);
              return (
                <div key={`stack-${root.id}`} className="project-stack-open" role="group" aria-label={`${root.name} and its ${optionCountLabel(options.length)}`}>
                  <div className="project-stack-head">
                    <Layers size={13} />
                    <b>{root.name}</b>
                    <span>
                      {optionCountLabel(options.length)}
                      {pipeline && prices.length > 0 ? ` · ${fmtMoney(Math.min(...prices))} to ${fmtMoney(Math.max(...prices))}` : ''}
                    </span>
                    <div className="grow" />
                    <button className="btn btn-sm" onClick={() => toggleStack(root.id)} title="Stack the AI options under this design again">
                      <ChevronsDownUp size={12} /> Stack
                    </button>
                  </div>
                  <div className="recent-grid">
                    {renderCard(root, { count: options.length, open })}
                    {options.map((o) => renderCard(o, undefined, true))}
                  </div>
                </div>
              );
            })}
          </div>
        )
      ) : (
        /* Drag-and-drop Kanban Pipeline Board. Archived projects get their own column whenever the filter shows any,
           so a project set to Archived / Lost never vanishes from the board. */
        <>
        {filtered.length === 0 && (q || statusFilter !== 'all') && <div className="empty">No projects match this filter or search.</div>}
        <div className="kanban-board" style={{ gridTemplateColumns: `repeat(${boardStages.length}, minmax(210px, 1fr))` }}>
          {boardStages.map((stageId) => {
            const st = stageMeta(stageId);
            const colStacked = stackProjects(filtered.filter((p) => (p.status ?? 'designing') === stageId));
            const colItems = colStacked.flatMap((entry) =>
              entry.kind === 'single'
                ? [{ meta: entry.meta, stackCount: 0, open: false, inStack: false }]
                : openStacks.has(entry.root.id)
                  ? [
                      { meta: entry.root, stackCount: entry.options.length, open: true, inStack: false },
                      ...entry.options.map((o) => ({ meta: o, stackCount: 0, open: false, inStack: true })),
                    ]
                  : [{ meta: entry.root, stackCount: entry.options.length, open: false, inStack: false }],
            );
            const colTotal = colItems.reduce((s, item) => s + (item.meta.estimateTotal ?? 0), 0);
            return (
              <div
                key={stageId}
                className={cx('kanban-col', dropStage === stageId && 'drag-over')}
                onDragOver={(e) => {
                  e.preventDefault();
                  if (dropStage !== stageId) setDropStage(stageId);
                }}
                onDragLeave={() => setDropStage((cur) => (cur === stageId ? null : cur))}
                onDrop={(e) => {
                  e.preventDefault();
                  const id = e.dataTransfer.getData('text/plain') || dragId;
                  setDragId(null);
                  setDropStage(null);
                  if (id) void moveStage(id, stageId);
                }}
              >
                <div className="kanban-col-head">
                  <span className="stage-dot" style={{ background: st.color }} />
                  <span className="kanban-col-title">{st.label}</span>
                  <span className="kanban-col-count">{colItems.length}</span>
                </div>
                <div className="kanban-col-sum">{colTotal > 0 ? fmtMoney(colTotal) : '$0'}</div>
                <div className="kanban-col-body">
                  {colItems.map(({ meta: m, stackCount, open: stackOpen, inStack }) => {
                    const fu = formatFollowUpBadge(m.followUpDate);
                    const opt = optionTierLabel(m.optionTier, m.optionLabel);
                    return (
                      <div
                        key={m.id}
                        className={cx('kanban-card', stackCount > 0 && !stackOpen && 'is-stack', inStack && 'in-stack')}
                        draggable
                        onDragStart={(e) => {
                          setDragId(m.id);
                          e.dataTransfer.setData('text/plain', m.id);
                        }}
                        onDragEnd={() => {
                          setDragId(null);
                          setDropStage(null);
                        }}
                        onClick={() => onOpen(m.id)}
                      >
                        {m.thumb && (
                          <div className="kanban-thumb" style={{ backgroundImage: `url(${m.thumb})` }} />
                        )}
                        <div className="kanban-card-head">
                          <div className="kanban-card-title">
                            {unread?.has(m.id) && <span className="unread-dot" role="img" aria-label="New" title="New from Field" />}
                            <EditableTitle m={m} editing={renaming === m.id} onDone={finishRename} className="kanban-card-title-text" />
                          </div>
                          {menuFor(m)}
                        </div>
                        <div className="kanban-card-client">
                          {m.client || 'Unassigned client'}
                          {opt ? ` · ${opt}` : ''}
                        </div>
                        {projectCardAddress(m.name, m.address) && (
                          <div className="kanban-card-address" title={m.address}>{projectCardAddress(m.name, m.address)}</div>
                        )}
                        <div className="kanban-card-meta">
                          <span className="kanban-price">
                            {(m.estimateTotal ?? 0) > 0 ? fmtMoney(m.estimateTotal!) : '—'}
                          </span>
                          <div className="grow" />
                          {stackCount > 0 && (
                            <button
                              type="button"
                              className="card-mini-chip kanban-stack-chip"
                              title={stackOpen ? 'Collapse options' : `Show ${optionCountLabel(stackCount)}`}
                              onClick={(e) => {
                                e.stopPropagation();
                                toggleStack(m.id);
                              }}
                            >
                              {stackOpen ? <ChevronsDownUp size={10} /> : <Layers size={10} />}
                              {stackOpen ? 'Stack' : stackCount}
                            </button>
                          )}
                          {(m.pendingRevisions ?? 0) > 0 && (
                            <span className="card-mini-chip">
                              <ListChecks size={10} /> {m.pendingRevisions}
                            </span>
                          )}
                          {fu && <span className={cx('fu-badge', fu.tone)}>{fu.text}</span>}
                        </div>
                      </div>
                    );
                  })}
                  {colItems.length === 0 && <div className="kanban-empty">Drop project here</div>}
                </div>
              </div>
            );
          })}
        </div>
        </>
      )}
        </ViewTransition>
      )}
    </div>
  );
}
