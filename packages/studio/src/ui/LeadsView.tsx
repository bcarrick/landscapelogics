// The Leads inbox on Home: estimate requests from the designer's own website form, each with what AI read from the
// message and photos, and Accept / Not a lead. Purely presentational (no Firebase or storage imports), so tests/unit
// renders it directly. Container: LeadsInbox.tsx. Data: cloud/leads.ts and cloud/leadModel.ts.
import { AlertTriangle, Camera, CheckCircle2, ChevronDown, ChevronRight, CloudOff, Copy, Image as ImageIcon, Inbox, Loader2, Lock, Mail, RefreshCw, RotateCcw, Sparkles, Trash2, UserPlus, XCircle } from 'lucide-react';
import { useEffect, useRef, useState, type ReactNode } from 'react';
import type { ClientRecord } from '../crm/types';
import type { LeadsState } from '../cloud/leads';
import { costRangeText, leadAddress, leadIsUnread, matchClient, replyMailto, type Lead, type LeadStatus } from '../cloud/leadModel';
import { EmptyState, ListSkeleton, SpringPill, StatusBadge, cx } from './kit';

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
  /** Signed URLs for the quick look's aerial and street view, by Storage path. */
  fileUrls?: Record<string, string>;
  /** What's running for a lead besides accept/decide: 'redraft' or 'reply'. */
  working?: Record<string, string>;
  onRedraft?: (lead: Lead, style: 'ideas' | 'sizes') => void;
  onDraftReply?: (lead: Lead) => void;
  /** Property Capture is on (Settings → Features) and the app can run it. */
  captureOn?: boolean;
  onCapture?: (lead: Lead) => void;
  onCopy?: (text: string) => void;
  /** An unread lead has been on screen for a moment (or was clicked): mark it read. */
  onSeen?: (lead: Lead) => void;
}

/** How long an unread lead stays on screen before it counts as read. */
export const LEAD_SEEN_AFTER_MS = 1500;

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
    <EmptyState icon={icon} title={title} text={text} tone={tone} />
  );

  if (s.status === 'loading') {
    return (
      <div className="fv leads" aria-label="Leads">
        <div className="fv-meta" role="status">Loading leads…</div>
        <ListSkeleton rows={3} label="Loading leads" />
      </div>
    );
  }
  if (s.status === 'signed-out') return note(<Lock size={20} />, 'Sign in to see leads', 'Estimate requests from your website form show up here for your account.');
  if (s.status === 'denied') return note(<Lock size={20} />, 'Leads aren’t available', 'Your account isn’t allowed to read leads. Ask an admin to check your access.', 'error');
  if (s.status === 'error') return note(<AlertTriangle size={20} />, 'Couldn’t load leads', s.message, 'error');

  const q = p.query.trim().toLowerCase();
  const counts = { new: 0, accepted: 0, rejected: 0 };
  for (const l of s.items) counts[l.status]++;
  const unread = s.items.filter(leadIsUnread).length;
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
        {tabs.map((t) => {
          const active = tab === t.id;
          return (
            <button
              type="button"
              key={t.id}
              role="tab"
              aria-selected={active}
              className={cx('stage-pill', active && 'active')}
              onClick={() => setTab(t.id)}
            >
              {active && <SpringPill layoutId="leads-tab-pill" variant="soft" pill />}
              {t.label}
              {counts[t.id] > 0 && (
                <span className={cx('leads-tab-count', t.id === 'new' && unread > 0 && 'unread')} title={t.id === 'new' && unread > 0 ? `${unread} unread` : undefined}>
                  {counts[t.id]}
                </span>
              )}
            </button>
          );
        })}
      </div>
      {s.items.length === 0 && !s.offline
        ? note(<Inbox size={20} />, 'No leads yet', 'Estimate requests from your website form land here. Set the form up in Settings → Integrations & AI.')
        : rows.length === 0
          ? (
            <EmptyState
              icon={<Inbox size={18} />}
              title={q ? `No leads match “${p.query}”` : tab === 'new' ? 'No new leads' : tab === 'accepted' ? 'No accepted leads yet' : 'Nothing set aside'}
              text={q ? 'Try a different name, email, address, or service keyword.' : tab === 'new' ? 'No new leads. You’re all caught up.' : tab === 'accepted' ? 'Accepted leads move into your Clients directory.' : 'Nothing set aside as not a lead.'}
            />
          )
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

function LeadCard(props: LeadsViewProps & { lead: Lead; offline: boolean }) {
  const { lead, clients, busy, errors, photoUrls, offline, onAccept, onDecide, onDelete, onOpenClients } = props;
  const [showMessage, setShowMessage] = useState(false);
  const ai = lead.ai;
  const { address, fromMessage } = leadAddress(lead);
  const match = lead.status === 'new' ? matchClient(lead, clients) : null;
  const acceptedTo = lead.status === 'accepted' ? clients.find((c) => c.id === lead.clientId) ?? null : null;
  const isBusy = !!busy[lead.id];
  const err = errors[lead.id];
  const flaggedSpam = ai.status === 'done' && ai.isLead === false;
  const unread = leadIsUnread(lead);
  const ref = useRef<HTMLLIElement>(null);
  const onSeen = props.onSeen;

  // Read once it has been on screen for a moment, like a message in a chat app.
  useEffect(() => {
    const el = ref.current;
    if (!unread || !onSeen || !el || typeof IntersectionObserver === 'undefined') return;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const io = new IntersectionObserver(([entry]) => {
      if (entry?.isIntersecting) timer ??= setTimeout(() => onSeen(lead), LEAD_SEEN_AFTER_MS);
      else if (timer) {
        clearTimeout(timer);
        timer = undefined;
      }
    }, { threshold: 0.5 });
    io.observe(el);
    return () => {
      io.disconnect();
      if (timer) clearTimeout(timer);
    };
  }, [unread, onSeen, lead]);

  return (
    <li
      ref={ref}
      className={cx('fv-item lead-item', unread && 'is-unread', (lead.message || (unread && onSeen)) && 'is-clickable')}
      data-lead={lead.id}
      onClick={() => {
        if (unread && onSeen) onSeen(lead);
        else if (lead.message) setShowMessage((v) => !v);
      }}
    >
      <div className="fv-ic"><Inbox size={16} /></div>
      <div className="fv-body">
        <div className="fv-title">
          {unread && <span className="unread-dot" role="img" aria-label="Unread" title="New lead" />}
          {lead.name || lead.email}
        </div>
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

        <LeadConcepts {...props} />
        <LeadReply {...props} />

        {lead.message && (
          <div className="lead-message" onClick={(e) => e.stopPropagation()}>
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
      <div className="fv-actions lead-actions" onClick={(e) => e.stopPropagation()}>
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
          <>
            <StatusBadge tone="quiet" icon={<CheckCircle2 size={12} color="var(--success-text)" />}>Accepted</StatusBadge>
            {props.captureOn && address && props.onCapture && (
              <button className="btn btn-sm btn-primary" disabled={offline} onClick={() => props.onCapture!(lead)} title="Capture the property; its design opens with the concepts ready to build">
                <Camera size={13} /> Capture property
              </button>
            )}
          </>
        )}
      </div>
      <ChevronRight size={15} className="ll-row-chevron" style={{ marginTop: 8 }} aria-hidden="true" />
    </li>
  );
}

const STYLE_LABEL = { ideas: 'three different ideas', sizes: 'one plan at three sizes' } as const;
const TIER_LABEL = { good: 'Good', better: 'Better', best: 'Best' } as const;

/** Phase 2: the quick look and the three concept drafts. */
function LeadConcepts({ lead, fileUrls = {}, working = {}, offline, onRedraft }: LeadsViewProps & { lead: Lead; offline: boolean }) {
  const [openScope, setOpenScope] = useState<number | null>(null);
  const [expanded, setExpanded] = useState(true);
  const d = lead.draft;
  if (!d) return null;
  const other = d.style === 'ideas' ? 'sizes' : 'ideas';
  const redrafting = working[lead.id] === 'redraft' || d.status === 'pending';
  const aerial = d.look.aerialPath ? fileUrls[d.look.aerialPath] : undefined;
  const street = d.look.streetPath ? fileUrls[d.look.streetPath] : undefined;
  return (
    <div className="lead-concepts" onClick={(e) => e.stopPropagation()}>
      <div className="lead-concepts-head">
        <button
          type="button"
          className="lead-collapse-btn"
          aria-expanded={expanded}
          onClick={() => setExpanded((v) => !v)}
        >
          {expanded ? <ChevronDown size={13} /> : <ChevronRight size={13} />}
          <Sparkles size={12} /> Concepts
          {d.status === 'done' && d.options.length > 0 && <span className="lead-concepts-count">{d.options.length}</span>}
        </button>
        <span className="lead-draft-tag">Draft, not reviewed</span>
      </div>
      {expanded && (
        <>
      {d.status === 'pending' && <div className="lead-ai lead-ai-muted"><Loader2 size={12} className="spin" /> Looking at the property and drafting three concepts…</div>}
      {(d.status === 'failed' || d.status === 'skipped') && <div className="lead-ai lead-ai-muted"><AlertTriangle size={12} /> {d.error || 'No concepts were drafted.'}</div>}
      {(d.look.aerialPath || d.look.streetPath || d.look.note) && (
        <div className="lead-photos">
          {d.look.aerialPath && (
            <figure className="lead-photo lead-look">
              {aerial ? <a href={aerial} target="_blank" rel="noreferrer"><img src={aerial} alt="Aerial view of the property" /></a> : <div className="lead-photo-ph"><ImageIcon size={16} /></div>}
              <figcaption>From above</figcaption>
            </figure>
          )}
          {d.look.streetPath && (
            <figure className="lead-photo lead-look">
              {street ? <a href={street} target="_blank" rel="noreferrer"><img src={street} alt="Street view of the property" /></a> : <div className="lead-photo-ph"><ImageIcon size={16} /></div>}
              <figcaption>From the street</figcaption>
            </figure>
          )}
          {(d.look.note || d.look.streetNote) && <span className="fv-meta">{d.look.note || d.look.streetNote}</span>}
        </div>
      )}
      {d.status === 'done' && (
        <>
          {d.brief && <p className="lead-summary">{d.brief}</p>}
          <ol className="lead-options">
            {d.options.map((o, i) => (
              <li key={`${o.tier}-${o.name}`} className="lead-option">
                <div className="lead-option-head">
                  <span className="fv-stage">{TIER_LABEL[o.tier]}</span>
                  <strong>{o.name}</strong>
                  <span className="lead-option-range">{costRangeText(o)}</span>
                </div>
                {o.summary && <div className="lead-option-summary">{o.summary}</div>}
                {o.scope.length > 0 && (
                  <button className="link-btn" onClick={() => setOpenScope(openScope === i ? null : i)}>{openScope === i ? 'Hide scope' : `Show scope (${o.scope.length} items)`}</button>
                )}
                {openScope === i && <ul className="lead-scope">{o.scope.map((line) => <li key={line}>{line}</li>)}</ul>}
              </li>
            ))}
          </ol>
          <div className="fv-meta">
            Drafted as {STYLE_LABEL[d.style]}, priced from {d.ownPrices ? 'your price list' : 'the built-in prices (set yours in Settings → Company & Pricing)'}, before any site visit.
          </div>
        </>
      )}
      {onRedraft && d.status === 'skipped' && (
        <div className="lead-row-actions">
          <button className="btn btn-sm" disabled={redrafting || offline} onClick={() => onRedraft(lead, d.style)}>
            {redrafting ? <Loader2 size={13} className="spin" /> : <Sparkles size={13} />} Draft concepts anyway
          </button>
        </div>
      )}
      {onRedraft && d.status !== 'skipped' && (
        <div className="lead-row-actions">
          <button className="btn btn-sm" disabled={redrafting || offline} onClick={() => onRedraft(lead, d.style)}>
            {redrafting ? <Loader2 size={13} className="spin" /> : <RefreshCw size={13} />} Draft again
          </button>
          <button className="btn btn-sm btn-ghost" disabled={redrafting || offline} onClick={() => onRedraft(lead, other)}>
            Draft as {STYLE_LABEL[other]}
          </button>
        </div>
      )}
        </>
      )}
    </div>
  );
}

/** Phase 3: a reply to the homeowner, drafted on request, for the designer to edit and send themselves. */
function LeadReply({ lead, working = {}, offline, onDraftReply, onCopy }: LeadsViewProps & { lead: Lead; offline: boolean }) {
  const [text, setText] = useState<string | null>(null);
  if (!onDraftReply || lead.status === 'rejected') return null;
  const drafting = working[lead.id] === 'reply';
  const value = text ?? lead.replyDraft;
  if (!lead.replyDraft) {
    return (
      <div className="lead-row-actions" onClick={(e) => e.stopPropagation()}>
        <button className="btn btn-sm" disabled={drafting || offline} onClick={() => onDraftReply(lead)}>
          {drafting ? <Loader2 size={13} className="spin" /> : <Mail size={13} />} {drafting ? 'Drafting a reply…' : 'Draft a reply'}
        </button>
      </div>
    );
  }
  return (
    <div className="lead-reply" onClick={(e) => e.stopPropagation()}>
      <div className="lead-concepts-head">
        <span><Mail size={12} /> Reply to {lead.email}</span>
        <span className="lead-draft-tag">Not sent</span>
      </div>
      <textarea className="input" rows={7} value={value} onChange={(e) => setText(e.target.value)} aria-label={`Reply to ${lead.name || lead.email}`} />
      <div className="lead-row-actions">
        <a className="btn btn-sm btn-primary" href={replyMailto(lead, value)}><Mail size={13} /> Open in my email</a>
        {onCopy && <button className="btn btn-sm" onClick={() => onCopy(value)}><Copy size={13} /> Copy</button>}
        <button className="btn btn-sm btn-ghost" disabled={drafting || offline} onClick={() => { setText(null); onDraftReply(lead); }}>
          {drafting ? <Loader2 size={13} className="spin" /> : <RefreshCw size={13} />} Draft again
        </button>
      </div>
      <div className="fv-meta">Landscape Logics never sends it. It opens in your own email app for you to edit and send.</div>
    </div>
  );
}
