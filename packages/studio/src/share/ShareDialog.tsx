// "Share with homeowner": publish a client's design options as a no-account link (/p/{id}), with the client's newest
// saved proposal PDF to download, and see what the homeowner sent back (their approval, favorite and comments). Feedback is also copied into each option's CRM activity log.
import { useEffect, useMemo, useState } from 'react';
import { Link2, Copy, ExternalLink, Mail, Heart, MessageSquare, Loader2, RefreshCw, EyeOff, Eye, BadgeCheck, SlidersHorizontal } from 'lucide-react';
import { store } from '../app/store';
import { addProjectActivityOnce, loadProject, type ProjectMeta } from '../app/persistence';
import { computeEstimate } from '../data/smartData';
import { SiteModel } from '../model/site';
import { optionTierLabel, type ClientRecord } from '../crm/types';
import { currentUser } from '../cloud/auth';
import { edition } from '@landscapelogics/edition';
import { Button, Dialog, Disclosure, ListSkeleton, SearchInput, StatusBadge, Toggle, cx } from '../ui/kit';
import { keepVersion } from '../cloud/versions';
import { loadSavedDocument, useSavedDocuments } from '../cloud/savedDocuments';
import {
  findShareForClient,
  getFeedbackEmail,
  listFeedback,
  publishShare,
  setFeedbackEmail,
  setShareRevoked,
  shareUrl,
  type PublishOption,
} from './shareCloud';
import { currentDecision, feedbackActivityText, type FeedbackEntry, type ShareDoc } from './shareModel';

const MAX_OPTIONS = 12;

export function ShareDialog({ client, options, onClose, onRefresh }: { client: ClientRecord; options: ProjectMeta[]; onClose: () => void; onRefresh: () => void }) {
  const uid = currentUser()?.uid ?? null;
  const [share, setShare] = useState<(ShareDoc & { id: string }) | null>(null);
  const [feedback, setFeedback] = useState<FeedbackEntry[]>([]);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState('');
  const [error, setError] = useState('');
  const [picked, setPicked] = useState<Record<string, boolean>>(() => Object.fromEntries(options.slice(0, MAX_OPTIONS).map((o) => [o.id, true])));
  const [labels, setLabels] = useState<Record<string, string>>(() =>
    Object.fromEntries(options.map((o) => [o.id, optionTierLabel(o.optionTier, o.optionLabel) || o.name])),
  );
  const firstName = client.name.trim().split(/\s+/)[0] || 'there';
  const [message, setMessage] = useState(
    `Hi ${firstName}, here are the designs for your yard. Look them over, choose your preferred option, and send me any questions or changes.`,
  );
  const [showPrices, setShowPrices] = useState(true);
  /** Attach the client's newest saved proposal PDF so the homeowner can download it. */
  const [attachPdf, setAttachPdf] = useState(true);
  const [optionQuery, setOptionQuery] = useState('');
  const saved = useSavedDocuments(
    options.map((o) => o.id),
    client.id,
  );
  // The newest client proposal made from this client's designs (records come newest first).
  const newestProposal = saved.documents.find((d) => d.kind === 'proposal') ?? null;
  /** null until read from the account. */
  const [emailMe, setEmailMe] = useState<boolean | null>(null);

  useEffect(() => {
    if (!uid) return;
    getFeedbackEmail(uid).then(setEmailMe, () => setEmailMe(true));
  }, [uid]);

  const changeEmailMe = async (on: boolean) => {
    if (!uid) return;
    const before = emailMe;
    setEmailMe(on);
    try {
      await setFeedbackEmail(uid, on);
    } catch (e) {
      setEmailMe(before);
      setError(e instanceof Error ? e.message : String(e));
    }
  };

  const refresh = async () => {
    if (!uid) return;
    setLoading(true);
    setError('');
    try {
      const s = await findShareForClient(uid, client.id);
      setShare(s);
      if (s) {
        setMessage(s.message);
        setShowPrices(s.showPrices);
        setAttachPdf(!!s.pdf);
        const shared = new Set(s.optionIds);
        setPicked(Object.fromEntries(options.map((o) => [o.id, shared.has(o.id)])));
        setLabels((prev) => ({ ...prev, ...Object.fromEntries(s.options.map((o) => [o.id, o.label])) }));
        const fb = await listFeedback(s.id);
        setFeedback(fb);
        await logFeedback(s, fb);
      }
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    } finally {
      setLoading(false);
    }
  };
  useEffect(() => {
    void refresh();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [uid, client.id]);

  /** Copy new feedback into each option's activity log (once per entry), so it shows with the project. */
  const logFeedback = async (s: ShareDoc, fb: FeedbackEntry[]) => {
    const labelOf = (id: string) => s.options.find((o) => o.id === id)?.label ?? 'an option';
    const touched = new Set<string>();
    for (const f of fb) {
      const target = f.optionId || s.optionIds[0];
      if (!target) continue;
      await addProjectActivityOnce(target, { id: `act_share_${f.id}`, date: f.createdAt, kind: 'note', text: feedbackActivityText(f, labelOf) });
      touched.add(target);
    }
    touched.forEach((id) => edition.cloud?.scheduleProjectUpload(id));
    if (touched.size) onRefresh();
  };

  const chosen = options.filter((o) => picked[o.id]);
  const visibleOptions = useMemo(() => {
    const q = optionQuery.trim().toLowerCase();
    if (!q) return options;
    return options.filter((o) => o.name.toLowerCase().includes(q) || (labels[o.id] ?? '').toLowerCase().includes(q));
  }, [options, optionQuery, labels]);

  const publish = async () => {
    if (!uid || busy || !chosen.length) return;
    if (chosen.length > MAX_OPTIONS) {
      setError(`Choose no more than ${MAX_OPTIONS} options for one link.`);
      return;
    }
    setError('');
    try {
      setBusy('Preparing designs…');
      const opts: PublishOption[] = [];
      for (const m of chosen.slice(0, MAX_OPTIONS)) {
        const p = await loadProject(m.id);
        if (!p) throw new Error(`Couldn’t open “${m.name}”.`);
        const lines = computeEstimate(p, new SiteModel(p));
        opts.push({
          project: p,
          label: labels[m.id]?.trim() || m.name,
          tier: m.optionTier ?? '',
          total: lines.reduce((s, l) => s + l.total, 0),
          lines,
        });
      }
      let pdf: { blob: Blob; fileName: string; sourceId: string; madeAt: number } | null | undefined;
      if (!attachPdf) pdf = null;
      else if (newestProposal && share?.pdf?.sourceId !== newestProposal.id) {
        setBusy('Getting the proposal PDF…');
        pdf = {
          blob: await loadSavedDocument(newestProposal),
          fileName: newestProposal.fileName,
          sourceId: newestProposal.id,
          madeAt: newestProposal.createdAt,
        };
      }
      const cfg = store.get().config;
      const first = opts[0].project;
      const id = await publishShare(
        {
          ownerUid: uid,
          clientId: client.id,
          title: `Landscape design for ${client.name}`,
          clientName: client.name,
          company: cfg.company || first.info.company || '',
          designer: cfg.designer || first.info.designer || '',
          logo: cfg.logo || '',
          message: message.trim(),
          showPrices,
          options: opts,
          pdf,
        },
        share?.id ?? null,
        setBusy,
      );
      store.toast(share ? 'Proposal link updated' : 'Proposal link created', 'success');
      // Each design as the homeowner sees it goes in its Version history.
      for (const o of opts) keepVersion(o.project, 'share');
      if (!share) void navigator.clipboard?.writeText(shareUrl(id)).catch(() => undefined);
      await refresh();
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    } finally {
      setBusy('');
    }
  };

  const toggleRevoked = async () => {
    if (!share) return;
    setBusy(share.revoked ? 'Turning the link back on…' : 'Turning the link off…');
    try {
      await setShareRevoked(share.id, !share.revoked);
      await refresh();
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    } finally {
      setBusy('');
    }
  };

  const url = share ? shareUrl(share.id) : '';
  const decision = useMemo(() => {
    const saved = share?.decision;
    if (!saved) return currentDecision(feedback);
    const detail = feedback.find((entry) => entry.kind === saved.kind && entry.optionId === saved.optionId);
    return detail ?? {
      id: 'share-decision',
      schemaVersion: 1 as const,
      kind: saved.kind,
      optionId: saved.optionId,
      name: '',
      text: '',
      createdAt: saved.updatedAt,
    };
  }, [feedback, share?.decision]);
  const approval = decision?.kind === 'approve' ? decision : null;
  const fav = decision?.kind === 'favorite' ? decision : null;
  const labelOf = (id: string) => share?.options.find((o) => o.id === id)?.label ?? labels[id] ?? 'Removed option';
  const comments = feedback.filter((f) => f.kind === 'comment');
  const mailto = share
    ? `mailto:${encodeURIComponent(client.email)}?subject=${encodeURIComponent('Your landscape design')}&body=${encodeURIComponent(`${message.trim()}\n\n${url}`)}`
    : '';

  return (
    <Dialog
      title={`Share with ${client.name}`}
      icon={<Link2 size={15} color="var(--accent-bright)" />}
      wide
      canClose={!busy}
      onClose={onClose}
      foot={
        uid ? (
          <>
            {share && (
              <Button disabled={!!busy} onClick={() => void toggleRevoked()} icon={share.revoked ? <Eye size={13} /> : <EyeOff size={13} />}>
                {share.revoked ? 'Turn link back on' : 'Turn link off'}
              </Button>
            )}
            <span className="grow share-muted" style={{ fontVariantNumeric: 'tabular-nums' }}>
              {busy || `${chosen.length} option${chosen.length === 1 ? '' : 's'} selected`}
            </span>
            <Button disabled={!!busy} onClick={onClose}>
              Close
            </Button>
            <Button
              variant="primary"
              disabled={!!busy || loading || !chosen.length}
              onClick={() => void publish()}
              icon={busy ? <Loader2 size={13} className="spin" /> : <Link2 size={13} />}
            >
              {share ? 'Update link' : 'Create link'}
            </Button>
          </>
        ) : (
          <Button onClick={onClose}>Close</Button>
        )
      }
    >
      {!uid ? (
        <div className="share-muted">Sign in to share designs with homeowners.</div>
      ) : loading && !share ? (
        <ListSkeleton rows={3} label="Checking for an existing link" />
      ) : (
        <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
          {share && (
            <div className="share-link-box">
              <div style={{ display: 'flex', alignItems: 'center', gap: 8, marginBottom: 6 }}>
                <span style={{ fontSize: 12, fontWeight: 600 }}>Published Link</span>
                {share.revoked ? (
                  <StatusBadge tone="warn">Turned off</StatusBadge>
                ) : (
                  <StatusBadge tone="quiet" dotColor="var(--accent-bright)">Live</StatusBadge>
                )}
              </div>
              <div className="share-link-row">
                <input readOnly value={url} onFocus={(e) => e.currentTarget.select()} className={cx(share.revoked && 'revoked')} />
                <button type="button" className="btn btn-sm" onClick={() => void navigator.clipboard?.writeText(url).then(() => store.toast('Link copied', 'success'))}>
                  <Copy size={12} /> Copy
                </button>
                {!share.revoked && (
                  <a className="btn btn-sm" href={url} target="_blank" rel="noreferrer">
                    <ExternalLink size={12} /> Open
                  </a>
                )}
                {!share.revoked && client.email && (
                  <a className="btn btn-sm" href={mailto}>
                    <Mail size={12} /> Email
                  </a>
                )}
              </div>
              <div className="share-muted" style={{ fontSize: 11.5 }}>
                {share.revoked
                  ? 'This link is turned off. The homeowner sees “no longer available”.'
                  : `Anyone with this link can view ${share.options.length} option${share.options.length === 1 ? '' : 's'} and choose one${share.pdf ? ', and download the proposal PDF' : ''}. No account needed. Last updated ${new Date(share.updatedAt).toLocaleString()}.`}
              </div>
            </div>
          )}

          {share && (
            <div className="share-feedback">
              <div className="home-section-label">
                <Heart size={12} /> Homeowner feedback
                <button type="button" className="icon-btn" style={{ marginLeft: 'auto' }} aria-label="Check for new feedback" title="Check for new feedback" disabled={loading || !!busy} onClick={() => void refresh()}>
                  <RefreshCw size={13} className={cx(loading && 'spin')} />
                </button>
              </div>
              {approval && (
                <div className="share-approved">
                  <BadgeCheck size={14} /> {approval.name || 'The homeowner'} approved <b>{labelOf(approval.optionId)}</b>{' '}
                  <span className="share-muted">{new Date(approval.createdAt).toLocaleString()}</span>
                  {approval.text && <div className="share-approved-note">“{approval.text}”</div>}
                </div>
              )}
              {fav ? (
                <div className="share-fav">
                  <Heart size={13} fill="currentColor" /> {fav.name || 'The homeowner'} picked <b>{labelOf(fav.optionId)}</b>{' '}
                  <span className="share-muted">{new Date(fav.createdAt).toLocaleDateString()}</span>
                </div>
              ) : !approval ? (
                <div className="share-muted">No favorite picked yet.</div>
              ) : null}
              {comments.length === 0 ? (
                <div className="share-muted">No comments yet.</div>
              ) : (
                <div className="share-comments">
                  {comments.map((c) => (
                    <div key={c.id} className="share-comment">
                      <div className="share-comment-meta">
                        <MessageSquare size={11} /> {c.name || 'Homeowner'} · {c.optionId ? labelOf(c.optionId) : 'Whole proposal'} ·{' '}
                        {new Date(c.createdAt).toLocaleString()}
                      </div>
                      {c.text}
                    </div>
                  ))}
                </div>
              )}
              <div className="share-muted" style={{ fontSize: 11.5 }}>
                Feedback is also added to each option’s activity log.
              </div>
            </div>
          )}

          <div className="ll-form-group">
            <div className="ll-form-group-head" style={{ justifyContent: 'space-between' }}>
              <span>{share ? 'Update what the link shows' : 'What the link shows'}</span>
              <span className="share-muted" style={{ fontWeight: 500, fontVariantNumeric: 'tabular-nums' }}>{chosen.length} of {MAX_OPTIONS} selected</span>
            </div>
            {options.length > 4 && (
              <SearchInput value={optionQuery} onChange={setOptionQuery} placeholder="Filter client designs…" />
            )}
            {options.length === 0 ? (
              <div className="share-muted">This client has no designs yet.</div>
            ) : visibleOptions.length === 0 ? (
              <div className="share-muted">No designs match “{optionQuery}”.</div>
            ) : (
              <div className="share-options">
                {visibleOptions.map((o) => (
                  <label key={o.id} className="share-option">
                    <input
                      type="checkbox"
                      checked={!!picked[o.id]}
                      disabled={!!busy || (!picked[o.id] && chosen.length >= MAX_OPTIONS)}
                      onChange={(e) => setPicked((p) => ({ ...p, [o.id]: e.target.checked }))}
                    />
                    <input
                      className="share-option-label"
                      value={labels[o.id] ?? ''}
                      disabled={!!busy || !picked[o.id]}
                      onChange={(e) => setLabels((l) => ({ ...l, [o.id]: e.target.value }))}
                      aria-label={`Name shown for ${o.name}`}
                    />
                    <span className="share-muted share-option-src">{o.name}</span>
                  </label>
                ))}
              </div>
            )}
            <label className="share-field">
              Message to the homeowner
              <textarea rows={3} value={message} disabled={!!busy} onChange={(e) => setMessage(e.target.value)} />
            </label>
          </div>

          <Disclosure
            title="Pricing, PDF & Notifications"
            icon={<SlidersHorizontal size={13} />}
            summary={`${showPrices ? 'Prices shown' : 'Prices hidden'} · ${attachPdf ? 'PDF attached' : 'No PDF'} · ${(emailMe ?? true) ? 'Email on' : 'Email off'}`}
          >
            <Toggle value={showPrices} onChange={setShowPrices} label="Show each option’s estimated price" disabled={!!busy} />
            <Toggle value={attachPdf} onChange={setAttachPdf} label="Let the homeowner download the proposal PDF" disabled={!!busy} />
            {attachPdf && (
              <div className="share-muted" style={{ fontSize: 11.5 }}>
                {saved.loading && !newestProposal
                  ? 'Looking for a saved proposal…'
                  : newestProposal
                    ? `${share?.pdf?.sourceId === newestProposal.id ? 'Attached' : 'Attaches'}: ${newestProposal.fileName}, made ${new Date(newestProposal.createdAt).toLocaleDateString()} (the newest client proposal for ${client.name}).${showPrices ? '' : ' It shows the prices it was made with.'}`
                    : share?.pdf
                      ? `Attached: ${share.pdf.fileName}.`
                      : 'No saved proposal yet. Make one with Client proposal, then press Update.'}
              </div>
            )}
            <Toggle
              value={emailMe ?? true}
              onChange={(on) => void changeEmailMe(on)}
              label="Email me when a homeowner sends feedback"
              disabled={!!busy}
            />
            <div className="share-muted" style={{ fontSize: 11.5 }}>
              Goes to {currentUser()?.email || 'your sign-in email'}, for every link you share. Your notes, activity log, unit prices, and construction pages stay private.
            </div>
          </Disclosure>
        </div>
      )}
      {error && <div className="share-error">{error}</div>}
    </Dialog>
  );
}
