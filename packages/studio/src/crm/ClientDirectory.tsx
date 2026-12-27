// Central Client Directory with Good / Better / Best Multi-Option Design Comparison.
import { useMemo, useRef, useState, type FormEvent } from 'react';
import {
  Users,
  UserPlus,
  Mail,
  Phone,
  MapPin,
  Copy,
  FilePlus2,
  Trash2,
  Edit3,
  Download,
  ExternalLink,
  Layers,
  X,
  Check,
  ChevronRight,
} from 'lucide-react';
import {
  LEAD_SOURCES,
  BUDGET_RANGES,
  stageMeta,
  optionTierLabel,
  defaultProjectCrm,
  type ClientRecord,
  type OptionTier,
} from './types';
import { saveClient } from './clients';
import { restoreTrashItem, trashClient, trashKey, TRASH_DAYS } from '../app/trash';
import { exportClientsAndPipeline, type CrmExportPlatform } from './exports';
import { duplicateProjectAsOption, type ProjectMeta, openAndKeep } from '../app/persistence';
import { store } from '../app/store';
import { newProject } from '../model/defaults';
import { fmtMoney } from '../lib/units';
import { EmptyState, ViewTransition, cx, requestConfirm } from '../ui/kit';
import { edition } from '@landscapelogics/edition';
import { currentUser } from '../cloud/auth';
import { findShareForClient, setShareRevoked } from '../share/shareCloud';
import { ClientSavedDocuments } from './SavedDocuments';
import { AnchoredMenu } from '../ui/AnchoredMenu';

function clientProjects(c: ClientRecord, projects: ProjectMeta[]): ProjectMeta[] {
  const nl = c.name.trim().toLowerCase();
  const el = c.email.trim().toLowerCase();
  return projects.filter(
    (p) =>
      p.clientId === c.id ||
      (el && (p.clientEmail ?? '').trim().toLowerCase() === el) ||
      (nl && (p.client ?? '').trim().toLowerCase() === nl),
  );
}

const TIER_ORDER: Record<string, number> = { good: 0, better: 1, best: 2, '': 3 };

export function ClientDirectory({
  clients,
  projects,
  query,
  onOpenProject,
  onRefresh,
}: {
  clients: ClientRecord[];
  projects: ProjectMeta[];
  query: string;
  onOpenProject: (id: string) => void;
  onRefresh: () => void;
}) {
  const [selectedId, setSelectedId] = useState<string | null>(clients[0]?.id ?? null);
  const [editing, setEditing] = useState<Partial<ClientRecord> | null>(null);
  const [exportOpen, setExportOpen] = useState(false);
  const exportBtnRef = useRef<HTMLButtonElement>(null);

  const q = query.trim().toLowerCase();
  const filtered = useMemo(() => {
    return clients.filter(
      (c) =>
        !q ||
        c.name.toLowerCase().includes(q) ||
        c.email.toLowerCase().includes(q) ||
        c.phone.toLowerCase().includes(q) ||
        c.address.toLowerCase().includes(q) ||
        c.leadSource.toLowerCase().includes(q),
    );
  }, [clients, q]);

  const activeClient = useMemo(
    () => clients.find((c) => c.id === selectedId) ?? filtered[0] ?? null,
    [clients, filtered, selectedId],
  );

  const linkedOptions = useMemo(() => {
    if (!activeClient) return [];
    return clientProjects(activeClient, projects).sort((a, b) => {
      const ta = TIER_ORDER[a.optionTier ?? ''] ?? 3;
      const tb = TIER_ORDER[b.optionTier ?? ''] ?? 3;
      if (ta !== tb) return ta - tb;
      return (a.estimateTotal ?? 0) - (b.estimateTotal ?? 0);
    });
  }, [activeClient, projects]);

  const lowestEstimate = useMemo(() => {
    const vals = linkedOptions.map((o) => o.estimateTotal ?? 0).filter((v) => v > 0);
    return vals.length ? Math.min(...vals) : 0;
  }, [linkedOptions]);

  const startNewProjectForClient = (c: ClientRecord, tier: OptionTier = '') => {
    const cfg = store.get().config;
    const tierSuffix = tier === 'good' ? ' — Option A (Good)' : tier === 'better' ? ' — Option B (Better)' : tier === 'best' ? ' — Option C (Best)' : '';
    const p = newProject(`${c.name} Landscape${tierSuffix}`);
    p.units = cfg.units;
    p.info.client = c.name;
    p.info.clientPhone = c.phone;
    p.info.clientEmail = c.email;
    p.info.address = c.address;
    p.info.designer = cfg.designer;
    p.info.company = cfg.company;
    p.crm = {
      ...defaultProjectCrm(p.id),
      clientId: c.id,
      leadSource: c.leadSource,
      budgetRange: c.budgetRange,
      optionTier: tier,
    };
    void openAndKeep(p);
    store.toast(`Started new design for ${c.name}`, 'success');
  };

  const handleBranchOption = async (src: ProjectMeta) => {
    const usedTiers = new Set(linkedOptions.map((o) => o.optionTier ?? ''));
    const nextTier: OptionTier = !usedTiers.has('better') ? 'better' : !usedTiers.has('best') ? 'best' : 'good';
    const nextLabel = nextTier === 'better' ? 'Option B (Better)' : nextTier === 'best' ? 'Option C (Best)' : 'Option A (Good)';
    const baseName = src.name.replace(/\s*[—–-]\s*Option\s+[ABC].*$/i, '').trim();
    const created = await duplicateProjectAsOption(src.id, {
      name: `${baseName} — ${nextLabel}`,
      optionTier: nextTier,
      optionLabel: nextLabel,
    });
    if (created) {
      onRefresh();
      store.toast(`Created ${created.name} — click Open to customize it`, 'success');
    }
  };

  const handleSaveClient = async (e: FormEvent) => {
    e.preventDefault();
    if (!editing || !(editing.name ?? '').trim()) {
      store.toast('Client name is required', 'error');
      return;
    }
    const saved = await saveClient({
      id: editing.id,
      name: editing.name!.trim(),
      phone: editing.phone ?? '',
      email: editing.email ?? '',
      address: editing.address ?? '',
      leadSource: editing.leadSource ?? '',
      budgetRange: editing.budgetRange ?? '',
      notes: editing.notes ?? '',
      requirements: editing.requirements ?? '',
    });
    setEditing(null);
    setSelectedId(saved.id);
    onRefresh();
    store.toast(`Saved client ${saved.name}`, 'success');
  };

  const handleDeleteClient = async (c: ClientRecord) => {
    const ok = await requestConfirm({
      title: `Move ${c.name} to the Trash?`,
      message: `You can restore the client from Home → Trash for ${TRASH_DAYS} days. Saved project designs stay as they are, and any homeowner link for this client will be turned off.`,
      confirmLabel: 'Move to Trash',
      danger: true,
    });
    if (!ok) return;
    // The link is reached only from the client's page, so turn it off now or nobody could later.
    const uid = currentUser()?.uid;
    if (uid) {
      try {
        const share = await findShareForClient(uid, c.id);
        if (share && !share.revoked) await setShareRevoked(share.id, true);
      } catch {
        store.toast(`Couldn’t turn off ${c.name}’s homeowner link. Check your connection and try again.`, 'error');
        return;
      }
    }
    await trashClient(c.id);
    setSelectedId(null);
    onRefresh();
    store.toast(`Moved ${c.name} to the Trash`, 'info', {
      label: 'Undo',
      run: () => {
        void restoreTrashItem(trashKey('client', c.id))
          .then(onRefresh)
          .catch((e: unknown) => store.toast(e instanceof Error ? e.message : String(e), 'error'));
      },
    });
  };

  return (
    <div className="clients-shell">
      {/* Left Client List Column */}
      <div className="clients-list-col">
        <div className="clients-list-head">
          <span className="home-section-label" style={{ margin: 0 }}>
            <Users size={12} /> Clients ({filtered.length})
          </span>
          <div style={{ display: 'flex', gap: 6 }}>
            <div style={{ position: 'relative' }}>
              <button ref={exportBtnRef} className="btn btn-sm" onClick={() => setExportOpen((v) => !v)} title="Export Clients CSV">
                <Download size={12} />
              </button>
              {exportOpen && (
                <AnchoredMenu anchorRef={exportBtnRef} className="crm-export-menu" role="menu" closeOnMouseLeave onClose={() => setExportOpen(false)}>
                  {(
                    [
                      ['jobber', 'Jobber Clients CSV'],
                      ['quickbooks', 'QuickBooks Customers CSV'],
                      ['hubspot', 'HubSpot Contacts CSV'],
                      ['universal', 'All Clients & Deals CSV'],
                    ] as [CrmExportPlatform, string][]
                  ).map(([pid, label]) => (
                    <button
                      key={pid}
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
            <button
              className="btn btn-sm btn-primary"
              onClick={() =>
                setEditing({ name: '', phone: '', email: '', address: '', leadSource: 'Referral', budgetRange: '$30k – $60k', notes: '' })
              }
            >
              <UserPlus size={13} /> New Client
            </button>
          </div>
        </div>

        <div className="clients-list-scroll">
          {filtered.length === 0 ? (
            <EmptyState
              icon={<Users size={18} />}
              title={clients.length === 0 ? 'No clients yet' : 'No matching clients'}
              text={
                clients.length === 0
                  ? 'Add a client here or save any project with a client name to populate your directory automatically.'
                  : 'Try searching by client name, email, phone, address, or lead source.'
              }
            />
          ) : (
            filtered.map((c) => {
              const opts = clientProjects(c, projects);
              const maxEst = opts.reduce((mx, o) => Math.max(mx, o.estimateTotal ?? 0), 0);
              const isSel = activeClient?.id === c.id;
              return (
                <button
                  type="button"
                  key={c.id}
                  className={cx('client-row', isSel && 'active')}
                  aria-pressed={isSel}
                  onClick={() => {
                    setSelectedId(c.id);
                    setEditing(null);
                  }}
                >
                  <div className="client-avatar">{c.name.slice(0, 2).toUpperCase()}</div>
                  <div className="client-row-info">
                    <b>{c.name}</b>
                    <span>{c.address || c.email || c.phone || 'No contact details yet'}</span>
                  </div>
                  <div className="client-row-right">
                    <span className="client-opt-count">{opts.length} opt{opts.length === 1 ? '' : 's'}</span>
                    {maxEst > 0 && <span className="client-est">{fmtMoney(maxEst)}</span>}
                  </div>
                  <ChevronRight size={14} className="ll-row-chevron" aria-hidden="true" />
                </button>
              );
            })
          )}
        </div>
      </div>

      {/* Right Client Detail & Multi-Option Comparison Column */}
      <div className="clients-detail-col">
        <ViewTransition viewKey={editing ? `edit-${editing.id ?? 'new'}` : activeClient ? `client-${activeClient.id}` : 'none'}>
        {editing ? (
          <form className="client-form" onSubmit={(e) => void handleSaveClient(e)}>
            <div className="client-detail-head">
              <h3>{editing.id ? 'Edit Client' : 'New Client'}</h3>
              <button type="button" className="icon-btn" aria-label="Close" title="Close" onClick={() => setEditing(null)}>
                <X size={15} />
              </button>
            </div>
            <div className="client-form-grid">
              <label>
                <span>Client Name *</span>
                <input className="input" value={editing.name ?? ''} onChange={(e) => setEditing({ ...editing, name: e.target.value })} placeholder="e.g. Sarah & Mark Smith" required />
              </label>
              <label>
                <span>Phone</span>
                <input className="input" value={editing.phone ?? ''} onChange={(e) => setEditing({ ...editing, phone: e.target.value })} placeholder="(555) 234-5678" />
              </label>
              <label>
                <span>Email</span>
                <input className="input" type="email" value={editing.email ?? ''} onChange={(e) => setEditing({ ...editing, email: e.target.value })} placeholder="sarah@example.com" />
              </label>
              <label>
                <span>Property Address</span>
                <input className="input" value={editing.address ?? ''} onChange={(e) => setEditing({ ...editing, address: e.target.value })} placeholder="1420 Oak Creek Rd, Austin, TX 78704" />
              </label>
              <label>
                <span>Lead Source</span>
                <select className="input" value={editing.leadSource ?? ''} onChange={(e) => setEditing({ ...editing, leadSource: e.target.value })}>
                  <option value="">Select source…</option>
                  {LEAD_SOURCES.map((s) => (
                    <option key={s} value={s}>
                      {s}
                    </option>
                  ))}
                </select>
              </label>
              <label>
                <span>Target Budget</span>
                <select className="input" value={editing.budgetRange ?? ''} onChange={(e) => setEditing({ ...editing, budgetRange: e.target.value })}>
                  <option value="">Select range…</option>
                  {BUDGET_RANGES.map((b) => (
                    <option key={b} value={b}>
                      {b}
                    </option>
                  ))}
                </select>
              </label>
            </div>
            <label style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
              <span style={{ fontSize: 11.5, color: 'var(--text-2)' }}>Client Notes &amp; Wish List</span>
              <textarea
                className="input"
                rows={3}
                value={editing.notes ?? ''}
                onChange={(e) => setEditing({ ...editing, notes: e.target.value })}
                placeholder="Low-maintenance natives, outdoor kitchen, dog-friendly turf, HOA fence guidelines…"
              />
            </label>
            <label style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
              <span style={{ fontSize: 11.5, color: 'var(--text-2)' }}>Requirements (Design with AI starts from these)</span>
              <textarea
                className="input"
                rows={4}
                value={editing.requirements ?? ''}
                onChange={(e) => setEditing({ ...editing, requirements: e.target.value })}
                placeholder="How they use the yard, must-haves, style, plants they like or hate, kids and pets, problem areas, timeline…"
              />
            </label>
            <div className="btn-row" style={{ justifyContent: 'flex-end' }}>
              <button type="button" className="btn" onClick={() => setEditing(null)}>
                Cancel
              </button>
              <button type="submit" className="btn btn-primary">
                <Check size={14} /> Save Client
              </button>
            </div>
          </form>
        ) : activeClient ? (
          <div className="client-detail">
            <div className="client-detail-head">
              <div>
                <h3>{activeClient.name}</h3>
                <div className="client-contact-pills">
                  {activeClient.phone && (
                    <span className="contact-pill">
                      <Phone size={12} /> {activeClient.phone}
                    </span>
                  )}
                  {activeClient.email && (
                    <a className="contact-pill link" href={`mailto:${activeClient.email}`}>
                      <Mail size={12} /> {activeClient.email}
                    </a>
                  )}
                  {activeClient.address && (
                    <span className="contact-pill">
                      <MapPin size={12} /> {activeClient.address}
                    </span>
                  )}
                </div>
              </div>
              <div className="btn-row">
                <button className="btn btn-sm" onClick={() => setEditing({ ...activeClient })}>
                  <Edit3 size={13} /> Edit
                </button>
                <button className="btn btn-sm btn-primary" onClick={() => startNewProjectForClient(activeClient, linkedOptions.length === 0 ? 'good' : '')}>
                  <FilePlus2 size={13} /> New Design
                </button>
                <button className="icon-btn" title="Delete client" aria-label="Delete client" onClick={() => void handleDeleteClient(activeClient)}>
                  <Trash2 size={14} />
                </button>
              </div>
            </div>

            <div className="client-meta-strip">
              <div>
                <span>Lead Source</span>
                <b>{activeClient.leadSource || '—'}</b>
              </div>
              <div>
                <span>Target Budget</span>
                <b>{activeClient.budgetRange || '—'}</b>
              </div>
              <div>
                <span>Design Options</span>
                <b>{linkedOptions.length}</b>
              </div>
              <div>
                <span>Estimate Range</span>
                <b>
                  {linkedOptions.length > 0 && lowestEstimate > 0
                    ? linkedOptions.length === 1
                      ? fmtMoney(lowestEstimate)
                      : `${fmtMoney(lowestEstimate)} – ${fmtMoney(Math.max(...linkedOptions.map((o) => o.estimateTotal ?? 0)))}`
                    : '—'}
                </b>
              </div>
            </div>

            {activeClient.notes && <div className="client-notes-box">{activeClient.notes}</div>}
            {activeClient.requirements?.trim() && (
              <div className="client-notes-box" style={{ whiteSpace: 'pre-wrap' }}>
                <b>Requirements.</b> {activeClient.requirements.trim()}
              </div>
            )}

            {/* Good / Better / Best Side-by-Side Option Comparison */}
            <div className="home-section-label" style={{ marginTop: 14 }}>
              <Layers size={12} /> Design Options &amp; Good / Better / Best Comparison ({linkedOptions.length})
              {edition.ShareButton && linkedOptions.length > 0 && (
                <span style={{ marginLeft: 'auto', textTransform: 'none', letterSpacing: 0, fontWeight: 400 }}>
                  <edition.ShareButton client={activeClient} options={linkedOptions} onRefresh={onRefresh} />
                </span>
              )}
            </div>

            {linkedOptions.length === 0 ? (
              <EmptyState
                icon={<Layers size={18} />}
                title={`No designs linked to ${activeClient.name}`}
                text="Start Option A with their contact and property details pre-filled, or link an existing design from the project pipeline."
                action={
                  <button className="btn btn-sm btn-primary" onClick={() => startNewProjectForClient(activeClient, 'good')}>
                    <FilePlus2 size={13} /> New Design
                  </button>
                }
              />
            ) : (
              <>
                <div className="options-compare-grid">
                  {linkedOptions.map((opt) => {
                    const st = stageMeta(opt.status);
                    const tierText = optionTierLabel(opt.optionTier, opt.optionLabel) || 'Standard Option';
                    const est = opt.estimateTotal ?? 0;
                    const delta = lowestEstimate > 0 && est > lowestEstimate ? est - lowestEstimate : 0;
                    return (
                      <div key={opt.id} className={cx('option-card', opt.optionTier && `tier-${opt.optionTier}`)}>
                        <div
                          className="option-thumb"
                          style={opt.thumb ? { backgroundImage: `url(${opt.thumb})` } : undefined}
                          onClick={() => onOpenProject(opt.id)}
                        >
                          <span className="option-tier-pill">{tierText}</span>
                          <span className="card-stage-badge" style={{ color: st.color, background: 'rgba(18,20,24,0.88)', borderColor: st.color + '55' }}>
                            {st.short}
                          </span>
                        </div>
                        <div className="option-body">
                          <b className="option-title" onClick={() => onOpenProject(opt.id)}>
                            {opt.name}
                          </b>
                          <div className="option-price-row">
                            <span className="option-price">{est > 0 ? fmtMoney(est) : 'No estimate yet'}</span>
                            {delta > 0 && <span className="option-delta">+{fmtMoney(delta)} vs base</span>}
                          </div>
                          <div className="option-stats">
                            <span>{opt.objects} design elements</span>
                            {opt.quoteNumber && <span>{opt.quoteNumber}</span>}
                          </div>
                          <div className="btn-row" style={{ marginTop: 8 }}>
                            <button className="btn btn-sm btn-primary grow" onClick={() => onOpenProject(opt.id)}>
                              <ExternalLink size={12} /> Open Design
                            </button>
                            <button
                              className="btn btn-sm"
                              title="Clone this design as an additional Good / Better / Best option for comparison"
                              onClick={() => void handleBranchOption(opt)}
                            >
                              <Copy size={12} /> Branch Option
                            </button>
                          </div>
                        </div>
                      </div>
                    );
                  })}
                </div>
              </>
            )}

            <ClientSavedDocuments clientId={activeClient.id} projectIds={linkedOptions.map((o) => o.id)} />
          </div>
        ) : (
          <EmptyState
            icon={<Users size={20} />}
            title="Select or add a client"
            text="Track homeowner contact details, project requirements, and Good / Better / Best design comparisons in one place."
            action={
              <button
                className="btn btn-sm btn-primary"
                onClick={() =>
                  setEditing({ name: '', phone: '', email: '', address: '', leadSource: 'Referral', budgetRange: '$30k – $60k', notes: '' })
                }
              >
                <UserPlus size={13} /> New Client
              </button>
            }
          />
        )}
        </ViewTransition>
      </div>
    </div>
  );
}
