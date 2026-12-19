// The Leads inbox on Home: estimate requests from the designer's own website form, each with what AI read from the
// message and photos, and Accept / Not a lead. Purely presentational (no Firebase or storage imports), so tests/unit
// renders it directly. Container: LeadsInbox.tsx. Data: cloud/leads.ts and cloud/leadModel.ts.
import { AlertTriangle, CheckCircle2, CloudOff, Image as ImageIcon, Inbox, Loader2, Lock, RotateCcw, Sparkles, Trash2, UserPlus, XCircle } from 'lucide-react';
import { useState, type ReactNode } from 'react';
import type { ClientRecord } from '../crm/types';
import type { LeadsState } from '../cloud/leads';
import { leadAddress, matchClient, type Lead, type LeadStatus } from '../cloud/leadModel';
import { cx } from './kit';

const dateFmt = new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeStyle: 'short' });
const KIND_LABEL: Record<string, string> = { yard: 'Their yard', inspiration: 'Inspiration', plan: 'Plan or sketch', other: 'Photo' };

export interface LeadsViewProps {
  state: LeadsState;
  clients: ClientRecord[];
  query: string;
  busy: Record<string, boolean>;
  errors: Record<string, string>;
  /** Signed photo URLs by `${leadId}:${index}`, loaded by the container. */
  photoUrls: Record<string, string>;
  onAccept: (lead: Lead, match: ClientRecord | null) => void;
  onDecide: (lead: Lead, status: LeadStatus) => void;
  onDelete: (lead: Lead) => void;
  onOpenClients: () => void;
}

type Tab = 'new' | 'accepted' | 'rejected';

function matches(lead: Lead, q: string): boolean {
  if (!q) return true;
  return [lead.name, lead.email, lead.phone, lead.address, lead.service, lead.message, lead.ai.summary]
    .some((s) => s.toLowerCase().includes(q));
}

export function LeadsView(p: LeadsViewProps) {
  const [tab, setTab] = useState<Tab>('new');
  const s = p.state;
  const note = (icon: ReactNode, title: string, text: string, tone: 'muted' | 'error' = 'muted') => (
    <div className={`fv-empty${tone === 'error' ? ' fv-empty-error' : ''}`} role={tone === 'error' ? 'alert' : 'status'}>
      <div className="fv-empty-ic">{icon}</div>
      <h3>{title}</h3>
      <p>{text}</p>
    </div>
  );

  if (s.status === 'loading') return note(<Loader2 size={20} className="spin" />, 'Loading leads…', 'Checking for estimate requests from your website.');
  if (s.status === 'signed-out') return note(<Lock size={20} />, 'Sign in to see leads', 'Estimate requests from your website form show up here for your account.');
  if (s.status === 'denied') return note(<Lock size={20} />, 'Leads aren’t available', 'Your account isn’t allowed to read leads. Ask an admin to check your access.', 'error');
  if (s.status === 'error') return note(<AlertTriangle size={20} />, 'Couldn’t load leads', s.message, 'error');

  const q = p.query.trim().toLowerCase();
  const counts = { new: 0, accepted: 0, rejected: 0 };
  for (const l of s.items) counts[l.status]++;
  const rows = s.items.filter((l) => l.status === tab && matches(l, q));
  const tabs: { id: Tab; label: string }[] = [
    { id: 'new', label: 'New' },
    { id: 'accepted', label: 'Accepted' },
    { id: 'rejected', label: 'Not a lead' },
  ];

  return (
    <div className="fv leads" aria-label="Leads">
      {s.offline && (
        <div className="fv-banner" role="status">
          <CloudOff size={13} /> Offline: showing leads saved on this device. Decisions need a connection.
        </div>
      )}
      {s.skipped > 0 && (
        <div className="fv-banner" role="status">
          <AlertTriangle size={13} /> {s.skipped === 1 ? '1 lead was' : `${s.skipped} leads were`} saved by a newer version of Landscape Logics and can’t be shown here.
        </div>
      )}
      <div className="leads-tabs" role="tablist">
        {tabs.map((t) => (
          <button key={t.id} role="tab" aria-selected={tab === t.id} className={cx('chip', tab === t.id && 'active')} onClick={() => setTab(t.id)}>
            {t.label}{counts[t.id] > 0 && <span className="leads-tab-count">{counts[t.id]}</span>}
          </button>
        ))}
      </div>
      {s.items.length === 0 && !s.offline
        ? note(<Inbox size={20} />, 'No leads yet', 'Estimate requests from your website form land here. Set the form up in Settings → Website leads.')
        : rows.length === 0
          ? <div className="empty" style={{ padding: 24 }}>{q ? `No leads match “${p.query}”.` : tab === 'new' ? 'No new leads. You’re all caught up.' : tab === 'accepted' ? 'No accepted leads yet.' : 'Nothing set aside as not a lead.'}</div>
          : (
            <ul className="fv-list">
              {rows.map((lead) => (
                <LeadCard key={lead.id} lead={lead} {...p} offline={s.offline} />
              ))}
            </ul>
          )}
    </div>
  );
}

function LeadCard({ lead, clients, busy, errors, photoUrls, offline, onAccept, onDecide, onDelete, onOpenClients }: LeadsViewProps & { lead: Lead; offline: boolean }) {
  const [showMessage, setShowMessage] = useState(false);
  const ai = lead.ai;
  const { address, fromMessage } = leadAddress(lead);
  const match = lead.status === 'new' ? matchClient(lead, clients) : null;
  const acceptedTo = lead.status === 'accepted' ? clients.find((c) => c.id === lead.clientId) ?? null : null;
  const isBusy = !!busy[lead.id];
  const err = errors[lead.id];
  const flaggedSpam = ai.status === 'done' && ai.isLead === false;

  return (
    <li className="fv-item lead-item" data-lead={lead.id}>
      <div className="fv-ic"><Inbox size={16} /></div>
      <div className="fv-body">
        <div className="fv-title">{lead.name || lead.email}</div>
        <div className="fv-meta">
          {lead.receivedAt === null ? 'Just now' : dateFmt.format(new Date(lead.receivedAt))} · {lead.site || lead.source}
          {lead.service && <> · {lead.service}</>}
        </div>
        <div className="lead-contact">
          <span>{lead.phone}</span>
          <span>{lead.email}</span>
          <span className={cx(!address && 'lead-missing', fromMessage && 'lead-guess')} title={fromMessage ? 'AI found this address in the message' : undefined}>
            {address ? <>{address}{fromMessage && ' (from the message)'}</> : 'No address given'}
          </span>
        </div>

        {ai.status === 'pending' && <div className="lead-ai lead-ai-muted"><Loader2 size={12} className="spin" /> AI is reading the message and photos…</div>}
        {(ai.status === 'failed' || ai.status === 'skipped') && <div className="lead-ai lead-ai-muted"><AlertTriangle size={12} /> {ai.error || 'AI didn’t read this request.'}</div>}
        {ai.status === 'done' && (
          <div className="lead-ai">
            {flaggedSpam && <div className="lead-flag"><AlertTriangle size={12} /> AI thinks this may not be a real lead{ai.leadReason ? `: ${ai.leadReason}` : '.'}</div>}
            {ai.summary && <p className="lead-summary"><Sparkles size={12} /> {ai.summary}</p>}
            {ai.requestedWork.length > 0 && (
              <div className="lead-work">{ai.requestedWork.map((w) => <span key={w} className="fv-stage">{w}</span>)}</div>
            )}
            {(ai.budget || ai.timeline) && (
              <div className="fv-meta">{ai.budget && <>Budget: {ai.budget}</>}{ai.budget && ai.timeline && ' · '}{ai.timeline && <>Timeline: {ai.timeline}</>}</div>
            )}
            {ai.openQuestions.length > 0 && (
              <div className="lead-questions">To ask: {ai.openQuestions.join(' · ')}</div>
            )}
          </div>
        )}

        {lead.photosAttached > 0 && (
          <div className="lead-photos">
            {lead.photos.map((ph, i) => {
              const url = photoUrls[`${lead.id}:${i}`];
              const read = ai.photos.find((x) => x.index === i);
              return (
                <figure key={ph.path} className="lead-photo" title={read?.description || undefined}>
                  {url ? <a href={url} target="_blank" rel="noreferrer"><img src={url} alt={read?.description || `Photo ${i + 1}`} /></a> : <div className="lead-photo-ph"><ImageIcon size={16} /></div>}
                  <figcaption>{read ? KIND_LABEL[read.kind] : `Photo ${i + 1}`}</figcaption>
                </figure>
              );
            })}
            {lead.photos.length < lead.photosAttached && (
              <span className="fv-meta">{lead.photoError ? 'Photos couldn’t be saved here; they’re in the email.' : `${lead.photosAttached - lead.photos.length} more in the email.`}</span>
            )}
          </div>
        )}

        {lead.message && (
          <div className="lead-message">
            <button className="link-btn" onClick={() => setShowMessage((v) => !v)}>{showMessage ? 'Hide their message' : 'Show their message'}</button>
            {showMessage && <blockquote>{lead.message}</blockquote>}
          </div>
        )}

        {match && <div className="fv-link"><UserPlus size={12} /> Same {match.email.trim().toLowerCase() === lead.email.trim().toLowerCase() ? 'email' : 'phone'} as your client <strong>{match.name}</strong>. Accepting adds this request to them.</div>}
        {lead.status === 'accepted' && (
          <div className="fv-link"><CheckCircle2 size={12} /> {acceptedTo ? <>Added to <button className="link-btn" onClick={onOpenClients}>{acceptedTo.name}</button> with their requirements.</> : 'Added to your clients.'}</div>
        )}
        {err && <div className="fv-error" role="alert"><AlertTriangle size={12} /> {err}</div>}
      </div>
      <div className="fv-actions lead-actions">
        {lead.status === 'new' ? (
          <>
            <button className="btn btn-sm btn-primary" disabled={isBusy || offline} onClick={() => onAccept(lead, match)}>
              {isBusy ? <Loader2 size={13} className="spin" /> : <UserPlus size={13} />} {match ? `Add to ${match.name}` : 'Accept'}
            </button>
            <button className="btn btn-sm" disabled={isBusy || offline} onClick={() => onDecide(lead, 'rejected')}>
              <XCircle size={13} /> Not a lead
            </button>
          </>
        ) : lead.status === 'rejected' ? (
          <>
            <button className="btn btn-sm" disabled={isBusy || offline} onClick={() => onDecide(lead, 'new')}><RotateCcw size={13} /> Move to New</button>
            <button className="btn btn-sm btn-ghost" disabled={isBusy || offline} onClick={() => onDelete(lead)} title="Delete now (the email stays in your inbox)"><Trash2 size={13} /> Delete</button>
          </>
        ) : (
          <span className="fv-badge"><CheckCircle2 size={12} /> Accepted</span>
        )}
      </div>
    </li>
  );
}
