// The homeowner's proposal page (/p/{shareId}): no account. Spin around each design option in 3D, compare them,
// choose an option (favorite for now or approved to go ahead), send comments, and download the proposal PDF.
// Data: shareCloud.ts. The 3D view is Studio's own viewport.
// in view-only mode, fed from the shared store with the downloaded design.
import { Component, Fragment, lazy, Suspense, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { AnimatePresence, MotionConfig, motion } from 'motion/react';
import { Heart, Send, Check, Loader2, MessageSquare, Download, BadgeCheck } from 'lucide-react';
import { fmtMoney } from '../lib/units';
import { hasWebGL2 } from '../ui/webgl';
import { BrandMark } from '../ui/BrandMark';
import { EASE_OUT_BEZIER } from '../ui/kit';
import { downloadSharePdf, submitFeedback, watchShare } from './shareCloud';
import { FEEDBACK_NAME_MAX, FEEDBACK_TEXT_MAX, newShareId, optionCardViewLabel, type ShareDoc, type ShareOption } from './shareModel';
import './homeowner.css';

const Homeowner3D = lazy(() => import('./Homeowner3D').then((m) => ({ default: m.Homeowner3D })));

type Load = { state: 'loading' } | { state: 'missing' } | { state: 'error' } | { state: 'ready'; share: ShareDoc };

const localKey = (id: string, k: string) => `groundwork.share.${id}.${k}`;
const readLocal = (k: string) => {
  try {
    return localStorage.getItem(k) ?? '';
  } catch {
    return '';
  }
};
const writeLocal = (k: string, v: string) => {
  try {
    localStorage.setItem(k, v);
  } catch {
    /* private mode */
  }
};

interface SavedApproval {
  optionId: string;
  name: string;
  at: number;
}
function readApproval(shareId: string): SavedApproval | null {
  try {
    const v: unknown = JSON.parse(readLocal(localKey(shareId, 'approval')) || 'null');
    const a = v as SavedApproval | null;
    return a && typeof a.optionId === 'string' && typeof a.name === 'string' && typeof a.at === 'number' ? a : null;
  } catch {
    return null;
  }
}

function fmtBytes(n: number) {
  return n >= 1024 * 1024 ? `${(n / (1024 * 1024)).toFixed(1)} MB` : `${Math.max(1, Math.round(n / 1024))} KB`;
}

export function HomeownerView({ shareId }: { shareId: string }) {
  const [load, setLoad] = useState<Load>({ state: 'loading' });
  useEffect(() => {
    return watchShare(
      shareId,
      (share) => setLoad(share && share.options.length ? { state: 'ready', share } : { state: 'missing' }),
      (error) => {
        if ((error as { code?: string })?.code === 'permission-denied') {
          setLoad({ state: 'missing' });
          return;
        }
        console.error('Could not load homeowner proposal', error);
        setLoad({ state: 'error' });
      },
    );
  }, [shareId]);

  if (load.state === 'loading')
    return (
      <MotionConfig reducedMotion="user">
        <Centered>
          <div className="ho-status-card">
            <BrandMark size={30} />
            <div style={{ display: 'inline-flex', alignItems: 'center', gap: 8, fontWeight: 600, color: 'var(--ho-text)' }}>
              <Loader2 className="ho-spin" size={18} /> Opening your proposal…
            </div>
          </div>
        </Centered>
      </MotionConfig>
    );
  if (load.state === 'missing')
    return (
      <MotionConfig reducedMotion="user">
        <Centered>
          <div className="ho-status-card">
            <BrandMark size={30} />
            <p>This proposal link isn’t available any more. Ask your landscape designer for a new one.</p>
          </div>
        </Centered>
      </MotionConfig>
    );
  if (load.state === 'error')
    return (
      <MotionConfig reducedMotion="user">
        <Centered>
          <div className="ho-status-card">
            <BrandMark size={30} />
            <p>Couldn’t open this proposal. Check your connection and try again, or ask your landscape designer for a new link.</p>
          </div>
        </Centered>
      </MotionConfig>
    );
  return (
    <MotionConfig reducedMotion="user">
      <ProposalBoundary shareId={shareId}>
        <Proposal shareId={shareId} share={load.share} />
      </ProposalBoundary>
    </MotionConfig>
  );
}

/** Forget what this browser saved for a link (favorite, sent comments), so a bad saved value can't break the page. */
function clearSaved(shareId: string) {
  try {
    const prefix = localKey(shareId, '');
    for (let i = localStorage.length - 1; i >= 0; i--) {
      const k = localStorage.key(i);
      if (k?.startsWith(prefix)) localStorage.removeItem(k);
    }
  } catch {
    /* private mode */
  }
}

/** Keeps a crash in the proposal from leaving the homeowner a blank page. */
class ProposalBoundary extends Component<{ shareId: string; children: ReactNode }, { error: Error | null }> {
  state: { error: Error | null } = { error: null };
  static getDerivedStateFromError(error: Error) {
    return { error };
  }
  componentDidCatch(error: Error) {
    console.error('Homeowner proposal crashed', error);
  }
  render() {
    if (!this.state.error) return this.props.children;
    return (
      <div className="ho-center ho-problem" role="alert">
        <div>
          <p>Something went wrong showing this proposal.</p>
          <button
            type="button"
            className="ho-send"
            onClick={() => {
              clearSaved(this.props.shareId);
              location.reload();
            }}
          >
            Reload the page
          </button>
        </div>
      </div>
    );
  }
}

function Centered({ children }: { children: React.ReactNode }) {
  return <div className="ho-center">{children}</div>;
}

function Proposal({ shareId, share }: { shareId: string; share: ShareDoc }) {
  const [activeId, setActiveId] = useState(share.options[0].id);
  const [favorite, setFavorite] = useState(() => share.decision?.kind === 'favorite'
    ? share.decision.optionId
    : share.decision ? '' : readLocal(localKey(shareId, 'favorite')));
  const [choiceError, setChoiceError] = useState(false);
  const [approval, setApproval] = useState<SavedApproval | null>(() => share.decision?.kind === 'approve'
    ? { optionId: share.decision.optionId, name: '', at: share.decision.updatedAt }
    : share.decision ? null : readApproval(shareId));
  /** The option whose choice panel is open. */
  const [choosing, setChoosing] = useState<string | null>(null);
  const [pdfState, setPdfState] = useState<'idle' | 'busy' | 'error'>('idle');
  const active = share.options.find((o) => o.id === activeId) ?? share.options[0];

  // Without 3D graphics (turned off, or an old device) the page still shows the options, prices and comment box.
  const [no3d, setNo3d] = useState(() => !hasWebGL2());
  useEffect(() => {
    document.title = `${share.title || 'Your landscape proposal'}${share.company ? ` · ${share.company}` : ''}`;
  }, [share.title, share.company]);
  useEffect(() => {
    const decision = share.decision;
    if (!decision) return;
    setChoiceError(false);
    if (decision.kind === 'approve') {
      setFavorite('');
      setApproval((prev) => {
        const preservedName = prev?.optionId === decision.optionId && prev.name ? prev.name : '';
        const next = { optionId: decision.optionId, name: preservedName, at: decision.updatedAt };
        writeLocal(localKey(shareId, 'approval'), JSON.stringify(next));
        return next;
      });
      writeLocal(localKey(shareId, 'favorite'), '');
    } else {
      setFavorite(decision.optionId);
      setApproval(null);
      writeLocal(localKey(shareId, 'favorite'), decision.optionId);
      writeLocal(localKey(shareId, 'approval'), '');
    }
    setChoosing(null);
  }, [shareId, share.decision?.kind, share.decision?.optionId, share.decision?.updatedAt]);

  const pickFavorite = async (o: ShareOption, requestId: string): Promise<boolean> => {
    const before = favorite;
    setChoiceError(false);
    setFavorite(o.id);
    try {
      await submitFeedback(shareId, share, { kind: 'favorite', optionId: o.id, name: readLocal('groundwork.share.name'), text: '' }, requestId);
      writeLocal(localKey(shareId, 'favorite'), o.id);
      return true;
    } catch {
      setFavorite(before);
      setChoiceError(true);
      return false;
    }
  };

  const downloadPdf = async () => {
    if (!share.pdf || pdfState === 'busy') return;
    setPdfState('busy');
    try {
      await downloadSharePdf(shareId, share.pdf);
      setPdfState('idle');
    } catch {
      setPdfState('error');
    }
  };
  const approvedOption = approval ? share.options.find((o) => o.id === approval.optionId) ?? null : null;
  const lowestTotal = useMemo(() => {
    if (!share.showPrices || share.options.length < 2) return 0;
    const priced = share.options.map((o) => o.total ?? 0).filter((n) => n > 0);
    return priced.length >= 2 ? Math.min(...priced) : 0;
  }, [share.showPrices, share.options]);

  return (
    <div className="ho-page">
      <header className="ho-head">
        <div className="ho-head-left">
          {share.logo ? <img className="ho-logo" src={share.logo} alt="" /> : <BrandMark size={30} />}
          <div className="ho-head-text">
            <div className="ho-kicker">{share.company || 'Landscape proposal'}</div>
            <h1>{share.title || `Landscape design${share.clientName ? ` for ${share.clientName}` : ''}`}</h1>
          </div>
        </div>
        {share.pdf && (
          <div className="ho-head-actions">
            <button type="button" className="ho-download-btn" onClick={() => void downloadPdf()} disabled={pdfState === 'busy'}>
              {pdfState === 'busy' ? <Loader2 className="ho-spin" size={14} /> : <Download size={14} />} Proposal PDF ({fmtBytes(share.pdf.bytes)})
            </button>
          </div>
        )}
      </header>

      <div className={'ho-main' + (no3d ? ' no3d' : '')}>
        {!no3d && (
          <Suspense fallback={<section className="ho-stage ho-stage-loading"><Loader2 className="ho-spin" size={20} /> Opening 3D…</section>}>
            <Homeowner3D
              shareId={shareId}
              options={share.options}
              active={active}
              favorite={favorite === active.id}
              onUnavailable={() => setNo3d(true)}
            />
          </Suspense>
        )}

        <aside className="ho-side">
          {no3d && (
            <div className="ho-no3d">
              3D isn’t available on this device. You can still compare the options, choose one and send comments.
            </div>
          )}
          {share.message && <p className="ho-message">{share.message}</p>}
          <AnimatePresence initial={false}>
            {approvedOption && approval && (
              <motion.div
                key="approved-banner"
                className="ho-approved"
                role="status"
                initial={{ opacity: 0, y: -4 }}
                animate={{ opacity: 1, y: 0 }}
                exit={{ opacity: 0, y: -4 }}
                transition={{ duration: 0.2, ease: EASE_OUT_BEZIER }}
              >
                <BadgeCheck size={16} />
                <div>
                  <b>{approvedOption.label}</b> was approved on {new Date(approval.at).toLocaleDateString()}.{' '}
                  {share.company || 'Your designer'} will be in touch about next steps.
                </div>
              </motion.div>
            )}
          </AnimatePresence>
          {share.pdf && (
            <div className="ho-download">
              <button type="button" className="ho-download-btn" onClick={() => void downloadPdf()} disabled={pdfState === 'busy'}>
                {pdfState === 'busy' ? <Loader2 className="ho-spin" size={14} /> : <Download size={14} />} Download proposal PDF ({fmtBytes(share.pdf.bytes)})
              </button>
              {pdfState === 'error' && <div className="ho-err">Couldn’t download it. Check your connection and try again.</div>}
            </div>
          )}
          <h2>
            {share.options.length > 1 ? `Compare ${share.options.length} options` : 'Your design'}
          </h2>
          <div className="ho-options">
            {share.options.map((o) => (
              <Fragment key={o.id}>
                <OptionCard
                  option={o}
                  active={o.id === active.id}
                  favorite={o.id === favorite}
                  decision={approval ? (approval.optionId === o.id ? 'approved' : null) : o.id === favorite ? 'favorite' : null}
                  showPrice={share.showPrices}
                  baseTotal={lowestTotal}
                  onView={() => setActiveId(o.id)}
                  locked={approval !== null}
                  onChoose={() => {
                    setActiveId(o.id);
                    setChoosing(o.id);
                  }}
                  no3d={no3d}
                />
                <AnimatePresence initial={false}>
                  {choosing === o.id && !approval && (
                    <motion.div
                      key={`decision-${o.id}`}
                      initial={{ opacity: 0, y: -6, scale: 0.985 }}
                      animate={{ opacity: 1, y: 0, scale: 1 }}
                      exit={{ opacity: 0, y: -4, scale: 0.985 }}
                      transition={{ duration: 0.19, ease: EASE_OUT_BEZIER }}
                    >
                      <DecisionBox
                        shareId={shareId}
                        share={share}
                        option={o}
                        onCancel={() => setChoosing(null)}
                        onFavorite={async (requestId) => {
                          const saved = await pickFavorite(o, requestId);
                          if (saved) setChoosing(null);
                          return saved;
                        }}
                        onApproved={(a) => {
                          setApproval(a);
                          setFavorite('');
                          writeLocal(localKey(shareId, 'favorite'), '');
                          setChoosing(null);
                        }}
                      />
                    </motion.div>
                  )}
                </AnimatePresence>
              </Fragment>
            ))}
          </div>
          {choiceError && <div className="ho-err" role="alert">Couldn’t save your choice. Try again.</div>}
          <FeedbackBox shareId={shareId} share={share} activeId={active.id} />
          <footer className="ho-foot">
            {share.designer ? `Designed by ${share.designer}` : ''}
            {share.designer && share.company ? ' · ' : ''}
            {share.company}
          </footer>
        </aside>
      </div>
    </div>
  );
}

function OptionCard(p: {
  option: ShareOption;
  active: boolean;
  favorite: boolean;
  decision: 'favorite' | 'approved' | null;
  showPrice: boolean;
  baseTotal?: number;
  /** This device can't show the 3D view, so the card selects the option instead of showing it in 3D. */
  no3d?: boolean;
  locked: boolean;
  onView: () => void;
  onChoose: () => void;
}) {
  const o = p.option;
  const priceDelta = p.showPrice && p.baseTotal && o.total && o.total > p.baseTotal ? o.total - p.baseTotal : 0;
  return (
    <div className={'ho-card' + (p.active ? ' active' : '') + (p.favorite ? ' fav' : '') + (p.decision === 'approved' ? ' approved' : '')}>
      <button type="button" className="ho-card-main" onClick={p.onView} aria-pressed={p.active}>
        <div className="ho-card-top">
          <b>{o.label}</b>
          {p.showPrice && o.total != null && o.total > 0 && (
            <span className="ho-price-group">
              <span className="ho-price">{fmtMoney(o.total)}</span>
              {priceDelta > 0 && <span className="ho-price-delta">+{fmtMoney(priceDelta)}</span>}
            </span>
          )}
        </div>
        {o.highlights.length > 0 && (
          <ul className="ho-hl">
            {o.highlights.map((h, i) => (
              <li key={i}>
                {h.label}
                <span>
                  {fmtQty(h.qty)} {h.unit}
                </span>
              </li>
            ))}
          </ul>
        )}
        <span className="ho-card-view">
          {p.active && <span className="ho-card-view-dot" aria-hidden="true" />}
          {optionCardViewLabel(p.active, !!p.no3d)}
        </span>
      </button>
      <div className="ho-card-actions">
        <button
          type="button"
          className={'ho-choose' + (p.decision === 'approved' ? ' is-approved' : p.decision === 'favorite' ? ' on' : '')}
          onClick={p.onChoose}
          disabled={p.locked}
          aria-pressed={p.decision !== null}
        >
          {p.decision === 'approved' ? <BadgeCheck size={14} /> : <Heart size={14} fill={p.decision === 'favorite' ? 'currentColor' : 'none'} />}
          {p.decision === 'approved' ? 'Approved' : p.decision === 'favorite' ? 'Your choice — change it' : p.locked ? 'Decision complete' : 'Choose this option'}
        </button>
      </div>
    </div>
  );
}

function fmtQty(n: number) {
  return n >= 100 ? Math.round(n).toLocaleString() : String(n);
}

/**
 * Choosing an option: keep it provisional as a favorite, or approve it with a typed name and optional note.
 * Approval tells the designer and closes the decision flow; it isn't a signature or a contract.
 */
function DecisionBox(p: {
  shareId: string;
  share: ShareDoc;
  option: ShareOption;
  onCancel: () => void;
  onFavorite: (requestId: string) => Promise<boolean>;
  onApproved: (a: SavedApproval) => void;
}) {
  const [name, setName] = useState(() => readLocal('groundwork.share.name'));
  const [note, setNote] = useState('');
  const [state, setState] = useState<'idle' | 'sending' | 'error'>('idle');
  const ref = useRef<HTMLFormElement>(null);
  const [favoriteRequest] = useState(newShareId);
  const [approvalRequest] = useState(newShareId);
  useEffect(() => ref.current?.scrollIntoView({ block: 'nearest', behavior: 'smooth' }), []);
  const who = p.share.company || 'your designer';
  const ok = name.trim().length > 1;

  const approve = async () => {
    if (!ok || state === 'sending') return;
    setState('sending');
    writeLocal('groundwork.share.name', name.trim());
    try {
      const sent = await submitFeedback(
        p.shareId,
        p.share,
        { kind: 'approve', optionId: p.option.id, name, text: note },
        approvalRequest,
      );
      if (!sent) throw new Error('nothing to send');
      const a = { optionId: p.option.id, name: name.trim(), at: Date.now() };
      writeLocal(localKey(p.shareId, 'approval'), JSON.stringify(a));
      p.onApproved(a);
    } catch {
      setState('error');
    }
  };

  return (
    <form
      className="ho-decision-box"
      ref={ref}
      onSubmit={(e) => {
        e.preventDefault();
        void approve();
      }}
    >
      <h2>
        <Heart size={15} /> Choose {p.option.label}
      </h2>
      <p className="ho-approve-text">
        Mark this as your favorite for now, or approve it to let {who} know you’d like to go ahead
        {p.share.showPrices && p.option.total ? ` (estimated ${fmtMoney(p.option.total)})` : ''}.
      </p>
      <button
        type="button"
        className="ho-favorite-choice"
        onClick={async () => {
          setState('sending');
          if (!(await p.onFavorite(favoriteRequest))) setState('idle');
        }}
        disabled={state === 'sending'}
      >
        {state === 'sending' ? <Loader2 className="ho-spin" size={15} /> : <Heart size={15} />} Keep as my favorite for now
      </button>
      <div className="ho-choice-divider"><span>or approve and move forward</span></div>
      <label>
        Name for the approval
        <input value={name} maxLength={FEEDBACK_NAME_MAX} autoComplete="name" onChange={(e) => setName(e.target.value)} />
      </label>
      <label>
        Anything to add? (optional)
        <textarea value={note} maxLength={FEEDBACK_TEXT_MAX} rows={2} onChange={(e) => setNote(e.target.value)} />
      </label>
      <div className="ho-send-row">
        <button type="button" className="ho-cancel" onClick={p.onCancel} disabled={state === 'sending'}>
          Cancel
        </button>
        <button type="submit" className="ho-send" disabled={!ok || state === 'sending'}>
          {state === 'sending' ? <Loader2 className="ho-spin" size={14} /> : <BadgeCheck size={14} />} Approve and move forward
        </button>
      </div>
      <p className="ho-choice-note">Approval records your choice; it isn’t a contract or payment.</p>
      {state === 'error' && (
        <div className="ho-err" role="alert">
          Couldn’t complete this decision. The proposal may already be approved; reload to see its current status.
        </div>
      )}
    </form>
  );
}

function FeedbackBox({ shareId, share, activeId }: { shareId: string; share: ShareDoc; activeId: string }) {
  const [name, setName] = useState(() => readLocal('groundwork.share.name'));
  const [text, setText] = useState('');
  const [about, setAbout] = useState<string>(activeId);
  const [state, setState] = useState<'idle' | 'sending' | 'sent' | 'error'>('idle');
  const sentKey = localKey(shareId, 'sent');
  const [sent, setSent] = useState<{ text: string; about: string; at: number }[]>(() => {
    try {
      const saved: unknown = JSON.parse(readLocal(sentKey) || '[]');
      return Array.isArray(saved)
        ? saved.filter((s): s is { text: string; about: string; at: number } => !!s && typeof s.text === 'string' && typeof s.about === 'string')
        : [];
    } catch {
      return [];
    }
  });
  useEffect(() => setAbout(activeId), [activeId]);
  const labelOf = useMemo(() => new Map(share.options.map((o) => [o.id, o.label])), [share]);

  const send = async () => {
    if (!text.trim() || state === 'sending') return;
    setState('sending');
    writeLocal('groundwork.share.name', name.trim());
    try {
      await submitFeedback(shareId, share, { kind: 'comment', optionId: about, name, text });
      const next = [{ text: text.trim(), about, at: Date.now() }, ...sent].slice(0, 20);
      setSent(next);
      writeLocal(sentKey, JSON.stringify(next));
      setText('');
      setState('sent');
    } catch {
      setState('error');
    }
  };

  return (
    <form
      className="ho-feedback"
      onSubmit={(e) => {
        e.preventDefault();
        void send();
      }}
    >
      <h2>
        <MessageSquare size={15} /> Questions or changes?
      </h2>
      <label>
        About
        <select value={about} onChange={(e) => setAbout(e.target.value)}>
          {share.options.map((o) => (
            <option key={o.id} value={o.id}>
              {o.label}
            </option>
          ))}
          <option value="">The whole proposal</option>
        </select>
      </label>
      <textarea
        value={text}
        maxLength={FEEDBACK_TEXT_MAX}
        rows={4}
        placeholder="e.g. Could the patio be a little bigger? We love the maple by the gate."
        onChange={(e) => {
          setText(e.target.value);
          if (state !== 'sending') setState('idle');
        }}
      />
      <div className="ho-send-row">
        <input value={name} maxLength={FEEDBACK_NAME_MAX} placeholder="Your name (optional)" onChange={(e) => setName(e.target.value)} />
        <button type="submit" className="ho-send" disabled={!text.trim() || state === 'sending'}>
          {state === 'sending' ? <Loader2 className="ho-spin" size={14} /> : <Send size={14} />} Send
        </button>
      </div>
      {state === 'sent' && (
        <div className="ho-ok">
          <Check size={14} /> Sent. {share.company || 'Your designer'} will see it.
        </div>
      )}
      {state === 'error' && <div className="ho-err">Couldn’t send. Check your connection and try again.</div>}
      {sent.length > 0 && (
        <div className="ho-sent">
          <div className="ho-sent-h">You sent</div>
          {sent.map((s, i) => (
            <div key={i} className="ho-sent-item">
              <span>{s.about ? labelOf.get(s.about) ?? 'An option' : 'Whole proposal'}</span>
              {s.text}
            </div>
          ))}
        </div>
      )}
    </form>
  );
}
