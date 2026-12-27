// The Field visits list and its loading / signed-out / denied / error / empty / offline states. Purely
// presentational (no Firebase or storage imports), so tests/unit renders it directly. Container: FieldVisits.tsx.
import { AlertTriangle, CheckCircle2, ChevronRight, CloudOff, Download, ExternalLink, Link2, Link2Off, Loader2, Lock, Smartphone } from 'lucide-react';
import type { ReactNode } from 'react';
import type { ProjectMeta } from '../app/persistence';
import type { FieldVisitsState } from '../cloud/fieldVisits';
import { importedProjectId, projectIdForVisit, resolveLink, visitIsUnread, type FieldVisit } from '../cloud/fieldVisitModel';
import { stageMeta } from '../crm/types';
import { EmptyState, ListSkeleton, StatusBadge, cx } from './kit';

const dateFmt = new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeStyle: 'short' });

function fmtBytes(n: number) {
  if (n < 1024) return `${n} B`;
  if (n < 1024 * 1024) return `${(n / 1024).toFixed(1)} KB`;
  return `${(n / (1024 * 1024)).toFixed(1)} MB`;
}

/** How many visit revisions haven't been opened in Studio yet (the blue count on the Field visits tab). */
export function newVisitCount(state: FieldVisitsState, _projects?: Pick<ProjectMeta, 'id'>[]): number {
  if (state.status !== 'ready') return 0;
  return state.items.filter(visitIsUnread).length;
}

export interface FieldVisitsViewProps {
  state: FieldVisitsState;
  projects: ProjectMeta[];
  query: string;
  busy: Record<string, boolean>;
  errors: Record<string, string>;
  onImport: (v: FieldVisit) => void;
  onOpenProject: (id: string) => void;
}

export function FieldVisitsView({ state: s, projects, query, busy, errors, onImport, onOpenProject }: FieldVisitsViewProps) {
  const note = (icon: ReactNode, title: string, text: string, tone: 'muted' | 'error' = 'muted') => (
    <EmptyState icon={icon} title={title} text={text} tone={tone} />
  );

  if (s.status === 'loading') {
    return (
      <div className="fv" aria-label="Field visits">
        <div className="fv-meta" role="status">Loading field visits…</div>
        <ListSkeleton rows={3} label="Loading field visits" />
      </div>
    );
  }
  if (s.status === 'signed-out') return note(<Lock size={20} />, 'Sign in to see field visits', 'Visits saved in Landscape Logics Field show up here for the account that saved them.');
  if (s.status === 'denied') return note(<Lock size={20} />, 'Field visits aren’t available', 'Your account isn’t allowed to read field visits. Ask an admin to check your access.', 'error');
  if (s.status === 'error') return note(<AlertTriangle size={20} />, 'Couldn’t load field visits', s.message, 'error');

  const ids = new Set(projects.map((p) => p.id));
  const q = query.trim().toLowerCase();
  const rows = s.items
    .map((v) => ({ v, link: resolveLink(v, projects), importedId: importedProjectId(v.id, v.revision), projectId: projectIdForVisit(v, ids) }))
    .filter(({ v, link }) => !q || v.title.toLowerCase().includes(q) || (link.kind === 'linked' && `${link.project.name} ${link.project.client ?? ''}`.toLowerCase().includes(q)));

  return (
    <div className="fv" aria-label="Field visits">
      {s.offline && (
        <div className="fv-banner" role="status">
          <CloudOff size={13} /> {s.items.length ? 'Offline: showing visits saved on this device. New ones are added when you reconnect.' : 'Offline: field visits will load when you reconnect.'}
        </div>
      )}
      {s.skipped > 0 && (
        <div className="fv-banner" role="status">
          <AlertTriangle size={13} /> {s.skipped === 1 ? '1 visit was' : `${s.skipped} visits were`} saved by a newer version of Landscape Logics Field and can’t be shown here.
        </div>
      )}
      {s.items.length === 0 && !s.offline
        ? note(<Smartphone size={20} />, 'No field visits yet', 'Visits saved in Landscape Logics Field on a phone show up here and in your projects by themselves.')
        : rows.length === 0 && q
          ? note(<Smartphone size={18} />, `No visits match “${query}”`, 'Try searching by visit title, linked project, or client name.')
          : (
            <ul className="fv-list">
              {rows.map(({ v, link, importedId, projectId }) => {
                const isBusy = !!busy[importedId];
                const err = errors[importedId];
                const unread = visitIsUnread(v);
                const rowClick = () => {
                  if (projectId) onOpenProject(projectId);
                  else if (!isBusy && !s.offline) onImport(v);
                };
                return (
                  <li
                    key={v.id}
                    className={cx('fv-item', unread && 'is-unread', (projectId || (!isBusy && !s.offline)) && 'is-clickable')}
                    data-visit={v.id}
                    onClick={rowClick}
                  >
                    <div className="fv-ic"><Smartphone size={16} /></div>
                    <div className="fv-body">
                      <div className="fv-title">
                        {unread && <span className="unread-dot" role="img" aria-label="New" title="New from Field" />}
                        {v.title || 'Untitled visit'}
                      </div>
                      <div className="fv-meta">
                        Revision {v.revision} · {v.updatedAt === null ? 'Saving…' : `Updated ${dateFmt.format(new Date(v.updatedAt))}`} · {fmtBytes(v.bytes)}
                      </div>
                      <div className={`fv-link fv-link-${link.kind}`}>
                        {link.kind === 'linked' ? (
                          <>
                            <Link2 size={12} /> Linked to{' '}
                            <button
                              className="link-btn"
                              onClick={(e) => {
                                e.stopPropagation();
                                onOpenProject(link.project.id);
                              }}
                              title="Open the linked CRM project"
                            >
                              {link.project.name}
                            </button>
                            {link.project.client && <span> · {link.project.client}</span>}
                            <span className="fv-stage">{stageMeta(link.project.status).label}</span>
                          </>
                        ) : link.kind === 'missing' ? (
                          <>
                            <AlertTriangle size={12} /> Linked to a CRM project that isn’t in your projects (it may have been deleted)
                          </>
                        ) : (
                          <>
                            <Link2Off size={12} /> Not linked to a CRM project
                          </>
                        )}
                      </div>
                      {err && <div className="fv-error" role="alert"><AlertTriangle size={12} /> {err}</div>}
                    </div>
                    <div className="fv-actions" onClick={(e) => e.stopPropagation()}>
                      {projectId ? (
                        <>
                          <StatusBadge tone="quiet" icon={<CheckCircle2 size={12} color="var(--success-text)" />}>In your projects</StatusBadge>
                          <button type="button" className="btn btn-sm" onClick={() => onOpenProject(projectId)}>
                            <ExternalLink size={13} /> Open design
                          </button>
                        </>
                      ) : (
                        <button type="button" className="btn btn-sm btn-primary" disabled={isBusy || s.offline} onClick={() => onImport(v)} title="Visits are added to your projects by themselves; this adds this one now.">
                          {isBusy ? <Loader2 size={13} className="spin" /> : <Download size={13} />} {isBusy ? 'Adding…' : err ? 'Try again' : 'Add now'}
                        </button>
                      )}
                      <ChevronRight size={15} className="ll-row-chevron" aria-hidden="true" />
                    </div>
                  </li>
                );
              })}
            </ul>
          )}
    </div>
  );
}
