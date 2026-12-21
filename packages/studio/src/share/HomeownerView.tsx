// The homeowner's proposal page (/p/{shareId}): no account. Spin around each design option in 3D, compare them,
// pick a favorite, send comments, approve the option they want to go ahead with, and download the proposal PDF. Data: shareCloud.ts. The 3D view is Studio's own viewport
// in view-only mode, fed from the shared store with the downloaded design.
import { Component, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { Box, Eye, Camera, Sun, Sunset, Moon, Heart, Send, Check, Loader2, MessageSquare, RotateCw, Download, BadgeCheck } from 'lucide-react';
import { store, useStore } from '../app/store';
import { Viewport3D, setViewport, viewport } from '../three/Viewport3D';
import { fmtMoney } from '../lib/units';
import { hasWebGL2 } from '../ui/webgl';
import { downloadSharePdf, loadShare, loadShareDesign, submitFeedback } from './shareCloud';
import { FEEDBACK_NAME_MAX, FEEDBACK_TEXT_MAX, optionCardViewLabel, type ShareDoc, type ShareOption } from './shareModel';
import './homeowner.css';

type Load = { state: 'loading' } | { state: 'missing' } | { state: 'error'; message: string } | { state: 'ready'; share: ShareDoc };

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
    loadShare(shareId)
      .then((share) => setLoad(share && share.options.length ? { state: 'ready', share } : { state: 'missing' }))
      .catch((e) => setLoad({ state: 'error', message: e instanceof Error ? e.message : String(e) }));
  }, [shareId]);

  if (load.state === 'loading') return <Centered><Loader2 className="ho-spin" size={22} /> Opening your proposal…</Centered>;
  if (load.state === 'missing')
    return <Centered>This proposal link isn’t available any more. Ask your landscape designer for a new one.</Centered>;
  if (load.state === 'error') return <Centered>Couldn’t open this proposal: {load.message}</Centered>;
  return (
    <ProposalBoundary shareId={shareId}>
      <Proposal shareId={shareId} share={load.share} />
    </ProposalBoundary>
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
            className="ho-send"
            onClick={() => {
              clearSaved(this.props.shareId);
              location.reload();
            }}
          >
            Reload the page
          </button>
          <p className="ho-problem-detail">{this.state.error.message}</p>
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
  const [designState, setDesignState] = useState<'loading' | 'ready' | 'error'>('loading');
  const [favorite, setFavorite] = useState(() => readLocal(localKey(shareId, 'favorite')));
  const [approval, setApproval] = useState<SavedApproval | null>(() => readApproval(shareId));
  /** The option whose Approve form is open. */
  const [approving, setApproving] = useState<string | null>(null);
  const [pdfState, setPdfState] = useState<'idle' | 'busy' | 'error'>('idle');
  const active = share.options.find((o) => o.id === activeId) ?? share.options[0];
  const vpHost = useRef<HTMLDivElement>(null);

  const [hasDesign, setHasDesign] = useState(false);
  // Without 3D graphics (turned off, or an old device) the page still shows the options, prices and comment box.
  const [no3d, setNo3d] = useState(() => !hasWebGL2());
  useEffect(() => {
    document.title = `${share.title || 'Your landscape proposal'}${share.company ? ` · ${share.company}` : ''}`;
    store.set({ viewOnly: true, tool: 'select', presentation: false, walk: null });
  }, []);
  // Start the 3D view once the first design is here, so a slow phone spends its first seconds downloading.
  useEffect(() => {
    if (!hasDesign || no3d) return;
    let vp: Viewport3D;
    try {
      vp = new Viewport3D(vpHost.current!);
    } catch {
      setNo3d(true);
      return;
    }
    setViewport(vp);
    return () => {
      vp.dispose();
      setViewport(null);
    };
  }, [hasDesign, no3d]);

  useEffect(() => {
    let live = true;
    setDesignState('loading');
    loadShareDesign(shareId, active)
      .then((p) => {
        if (!live) return;
        store.loadProject(p);
        store.set({ viewOnly: true, selection: [] });
        setHasDesign(true);
        setDesignState('ready');
      })
      .catch(() => live && setDesignState('error'));
    return () => {
      live = false;
    };
  }, [shareId, active.id, active.version]);

  // Load the other options in the background so switching is instant.
  useEffect(() => {
    if (designState === 'ready') for (const o of share.options) void loadShareDesign(shareId, o).catch(() => undefined);
  }, [designState]);

  const pickFavorite = async (o: ShareOption) => {
    setFavorite(o.id);
    writeLocal(localKey(shareId, 'favorite'), o.id);
    try {
      await submitFeedback(shareId, share, { kind: 'favorite', optionId: o.id, name: readLocal('groundwork.share.name'), text: '' });
    } catch {
      /* the comment box reports failures; a lost favorite is retried on the next click */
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
  const approvingOption = approving ? share.options.find((o) => o.id === approving) ?? null : null;
  const approvedOption = approval ? share.options.find((o) => o.id === approval.optionId) ?? null : null;

  return (
    <div className="ho-page">
      <header className="ho-head">
        {share.logo && <img className="ho-logo" src={share.logo} alt="" />}
        <div className="ho-head-text">
          <div className="ho-kicker">{share.company || 'Landscape proposal'}</div>
          <h1>{share.title || `Landscape design${share.clientName ? ` for ${share.clientName}` : ''}`}</h1>
        </div>
      </header>

      <div className="ho-main">
        <section className="ho-stage" aria-label="3D view">
          <div className="ho-vp" ref={vpHost} />
          {no3d ? (
            <div className="ho-vp-cover">
              This device can’t show the 3D view. Open this link on a computer or a newer phone to spin around the
              design. You can still compare the options, pick a favorite and send comments here.
            </div>
          ) : designState !== 'ready' && (
            <div className="ho-vp-cover">
              {designState === 'loading' ? (
                <>
                  <Loader2 className="ho-spin" size={20} /> Loading {active.label}…
                </>
              ) : (
                'This design couldn’t be loaded. Reload the page to try again.'
              )}
            </div>
          )}
          <div className="ho-vp-title">
            {active.label}
            {favorite === active.id && <Heart size={14} fill="currentColor" />}
          </div>
          {!no3d && <ViewChips />}
          {!no3d && (
            <div className="ho-hint">
              <RotateCw size={13} /> Drag to spin · scroll or pinch to zoom
            </div>
          )}
        </section>

        <aside className="ho-side">
          {share.message && <p className="ho-message">{share.message}</p>}
          {approvedOption && approval && (
            <div className="ho-approved" role="status">
              <BadgeCheck size={16} />
              <div>
                You approved <b>{approvedOption.label}</b> on {new Date(approval.at).toLocaleDateString()}.{' '}
                {share.company || 'Your designer'} will be in touch about next steps.
              </div>
            </div>
          )}
          {share.pdf && (
            <div className="ho-download">
              <button className="ho-download-btn" onClick={() => void downloadPdf()} disabled={pdfState === 'busy'}>
                {pdfState === 'busy' ? <Loader2 className="ho-spin" size={14} /> : <Download size={14} />} Download the proposal (PDF,{' '}
                {fmtBytes(share.pdf.bytes)})
              </button>
              {pdfState === 'error' && <div className="ho-err">Couldn’t download it. Check your connection and try again.</div>}
            </div>
          )}
          <h2>
            {share.options.length > 1 ? `Compare ${share.options.length} options` : 'Your design'}
          </h2>
          <div className="ho-options">
            {share.options.map((o) => (
              <OptionCard
                key={o.id}
                option={o}
                active={o.id === active.id}
                favorite={o.id === favorite}
                showPrice={share.showPrices}
                onView={() => setActiveId(o.id)}
                onFavorite={() => void pickFavorite(o)}
                approved={approval?.optionId === o.id}
                onApprove={() => setApproving(o.id)}
                single={share.options.length === 1}
                no3d={no3d}
              />
            ))}
          </div>
          {approvingOption && (
            <ApproveBox
              key={approvingOption.id}
              shareId={shareId}
              share={share}
              option={approvingOption}
              onCancel={() => setApproving(null)}
              onApproved={(a) => {
                setApproval(a);
                setApproving(null);
              }}
            />
          )}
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
  showPrice: boolean;
  single: boolean;
  /** This device can't show the 3D view, so the card selects the option instead of showing it in 3D. */
  no3d?: boolean;
  /** The homeowner approved this option. */
  approved?: boolean;
  onView: () => void;
  onFavorite: () => void;
  onApprove?: () => void;
}) {
  const o = p.option;
  return (
    <div className={'ho-card' + (p.active ? ' active' : '') + (p.favorite ? ' fav' : '') + (p.approved ? ' approved' : '')}>
      <button className="ho-card-main" onClick={p.onView} aria-pressed={p.active}>
        <div className="ho-card-top">
          <b>{o.label}</b>
          {p.showPrice && o.total != null && o.total > 0 && <span className="ho-price">{fmtMoney(o.total)}</span>}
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
        <span className="ho-card-view">{optionCardViewLabel(p.active, !!p.no3d)}</span>
      </button>
      <div className="ho-card-actions">
        {!p.single && (
          <button className={'ho-fav' + (p.favorite ? ' on' : '')} onClick={p.onFavorite}>
            <Heart size={14} fill={p.favorite ? 'currentColor' : 'none'} /> {p.favorite ? 'Your favorite' : 'Make this my favorite'}
          </button>
        )}
        {p.onApprove && (
          <button className={'ho-approve' + (p.approved ? ' on' : '')} onClick={p.onApprove} disabled={p.approved}>
            <BadgeCheck size={14} /> {p.approved ? 'Approved' : 'Approve this option'}
          </button>
        )}
      </div>
    </div>
  );
}

function fmtQty(n: number) {
  return n >= 100 ? Math.round(n).toLocaleString() : String(n);
}

function ViewChips() {
  const cameras = useStore((s) => s.project.cameras);
  const time = useStore((s) => s.project.env.time);
  const setTime = (t: number) => store.update((d) => void (d.env.time = t), { history: false });
  return (
    <div className="ho-chips">
      <button onClick={() => viewport?.frameSite()}>
        <Box size={14} /> Whole yard
      </button>
      <button onClick={() => viewport?.frameEyeLevel()}>
        <Eye size={14} /> Eye level
      </button>
      {cameras.slice(0, 6).map((c) => (
        <button
          key={c.id}
          onClick={() => {
            if (c.time !== undefined) setTime(c.time);
            viewport?.animateTo({ position: c.position, target: c.target, fov: c.fov }, 0.8);
          }}
        >
          <Camera size={14} /> {c.name}
        </button>
      ))}
      <span className="ho-chip-sep" />
      <button className={time >= 7 && time < 17.5 ? 'on' : ''} onClick={() => setTime(13)} aria-label="Daytime">
        <Sun size={14} />
      </button>
      <button className={time >= 17.5 && time < 20.5 ? 'on' : ''} onClick={() => setTime(19.6)} aria-label="Dusk">
        <Sunset size={14} />
      </button>
      <button className={time >= 20.5 || time < 7 ? 'on' : ''} onClick={() => setTime(22)} aria-label="Night">
        <Moon size={14} />
      </button>
    </div>
  );
}

/**
 * Approving an option: the homeowner types their full name (and an optional note) and confirms. It records who
 * approved what and when, and tells the designer; it isn't a signature or a contract.
 */
function ApproveBox(p: {
  shareId: string;
  share: ShareDoc;
  option: ShareOption;
  onCancel: () => void;
  onApproved: (a: SavedApproval) => void;
}) {
  const [name, setName] = useState(() => readLocal('groundwork.share.name'));
  const [note, setNote] = useState('');
  const [state, setState] = useState<'idle' | 'sending' | 'error'>('idle');
  const ref = useRef<HTMLDivElement>(null);
  useEffect(() => ref.current?.scrollIntoView({ block: 'nearest', behavior: 'smooth' }), []);
  const who = p.share.company || 'your designer';
  const ok = name.trim().length > 1;

  const approve = async () => {
    if (!ok || state === 'sending') return;
    setState('sending');
    writeLocal('groundwork.share.name', name.trim());
    try {
      const sent = await submitFeedback(p.shareId, p.share, { kind: 'approve', optionId: p.option.id, name, text: note });
      if (!sent) throw new Error('nothing to send');
      const a = { optionId: p.option.id, name: name.trim(), at: Date.now() };
      writeLocal(localKey(p.shareId, 'approval'), JSON.stringify(a));
      p.onApproved(a);
    } catch {
      setState('error');
    }
  };

  return (
    <div className="ho-approve-box" ref={ref}>
      <h2>
        <BadgeCheck size={15} /> Approve {p.option.label}
      </h2>
      <p className="ho-approve-text">
        This lets {who} know you’d like to go ahead with {p.option.label}
        {p.share.showPrices && p.option.total ? ` (estimated ${fmtMoney(p.option.total)})` : ''}. They’ll be in touch about next
        steps.
      </p>
      <label>
        Your full name
        <input value={name} maxLength={FEEDBACK_NAME_MAX} autoComplete="name" onChange={(e) => setName(e.target.value)} />
      </label>
      <label>
        Anything to add? (optional)
        <textarea value={note} maxLength={FEEDBACK_TEXT_MAX} rows={2} onChange={(e) => setNote(e.target.value)} />
      </label>
      <div className="ho-send-row">
        <button className="ho-cancel" onClick={p.onCancel} disabled={state === 'sending'}>
          Cancel
        </button>
        <button className="ho-send" disabled={!ok || state === 'sending'} onClick={() => void approve()}>
          {state === 'sending' ? <Loader2 className="ho-spin" size={14} /> : <BadgeCheck size={14} />} Approve
        </button>
      </div>
      {state === 'error' && <div className="ho-err">Couldn’t send your approval. Check your connection and try again.</div>}
    </div>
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
    <div className="ho-feedback">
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
        maxLength={2000}
        rows={4}
        placeholder="e.g. Could the patio be a little bigger? We love the maple by the gate."
        onChange={(e) => {
          setText(e.target.value);
          if (state !== 'sending') setState('idle');
        }}
      />
      <div className="ho-send-row">
        <input value={name} maxLength={80} placeholder="Your name (optional)" onChange={(e) => setName(e.target.value)} />
        <button className="ho-send" disabled={!text.trim() || state === 'sending'} onClick={() => void send()}>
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
    </div>
  );
}
