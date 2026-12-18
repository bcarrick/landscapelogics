// What Design with AI made for a design, kept and shown again (crm/aiHistory.ts):
//   SavedOptionSets   every set of proposal options, newest first: open to edit or build, or show the client
//   SavedAiEdits      every "Edit this design" request, with what Gemini did and a way back to before it
//   OptionSetShowcase a set laid out for the client: the brief and each option side by side, lowest budget first
import { useEffect, useState } from 'react';
import { Check, ChevronDown, ChevronRight, FolderOpen, MonitorPlay, Pencil, RotateCcw, Trash2, Wand2, X } from 'lucide-react';
import { listProjects } from '../app/persistence';
import { Button } from '../ui/kit';
import { Markdown } from './Markdown';
import {
  OPTION_STYLE_LABEL,
  TIER_LABEL,
  money,
  optionsByBudget,
  setBudgetRange,
  setTitle,
  type AiEditRecord,
  type AiOptionSet,
  type SetOption,
} from '../crm/aiHistory';

const card: React.CSSProperties = {
  border: '1px solid var(--border-strong)',
  borderRadius: 10,
  padding: 12,
  display: 'flex',
  flexDirection: 'column',
  gap: 8,
  background: 'rgb(var(--overlay-rgb) / 0.03)',
};

const TIER_COLOR: Record<SetOption['tier'], string> = { good: '#69a37f', better: '#4dabf7', best: '#e0a84a', custom: '#a78bfa' };

function TierPill({ tier }: { tier: SetOption['tier'] }) {
  return (
    <span
      style={{
        fontSize: 11,
        fontWeight: 700,
        letterSpacing: 0.3,
        textTransform: 'uppercase',
        color: TIER_COLOR[tier],
        border: `1px solid ${TIER_COLOR[tier]}`,
        borderRadius: 999,
        padding: '1px 8px',
        whiteSpace: 'nowrap',
      }}
    >
      {TIER_LABEL[tier]}
    </span>
  );
}

const when = (ms: number) => (ms ? new Date(ms).toLocaleString(undefined, { month: 'short', day: 'numeric', year: 'numeric', hour: 'numeric', minute: '2-digit' }) : '');

/** The saved thumbnails of the designs built from options, by design id. */
export function useDesignThumbs(ids: string[]): Map<string, string> {
  const key = ids.join(',');
  const [thumbs, setThumbs] = useState<Map<string, string>>(new Map());
  useEffect(() => {
    if (!ids.length) return;
    let live = true;
    void listProjects()
      .then((list) => {
        if (!live) return;
        const want = new Set(ids);
        setThumbs(new Map(list.filter((m) => want.has(m.id) && m.thumb).map((m) => [m.id, m.thumb as string])));
      })
      .catch(() => undefined);
    return () => {
      live = false;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key]);
  return thumbs;
}

export const builtIds = (sets: AiOptionSet[]) => sets.flatMap((s) => s.options.flatMap((o) => (o.designId ? [o.designId] : [])));

// ---------------------------------------------------------------------------------------------------------------

export function SavedOptionSets(p: {
  sets: AiOptionSet[];
  /** the sets are another design's (the "before" this option was built from): show and present only */
  readOnly?: boolean;
  currentDesignId: string;
  onOpen?: (set: AiOptionSet) => void;
  onPresent: (set: AiOptionSet) => void;
  onOpenDesign: (id: string) => void;
  onRename?: (set: AiOptionSet, title: string) => void;
  onRemove?: (set: AiOptionSet) => void;
}) {
  const [expanded, setExpanded] = useState<string | null>(p.sets[0]?.id ?? null);
  const [renaming, setRenaming] = useState<{ id: string; text: string } | null>(null);
  if (!p.sets.length)
    return (
      <div className="muted" style={{ fontSize: 13, padding: '18px 4px', lineHeight: 1.5 }}>
        No saved options yet. Each time you draft proposal options they're kept here with the design, so you can show the client the
        different directions later.
      </div>
    );
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
      {p.sets.map((s, n) => {
        const open = expanded === s.id;
        const built = s.options.filter((o) => o.designId).length;
        const range = setBudgetRange(s);
        return (
          <div key={s.id} style={card}>
            <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
              <button
                className="icon-btn"
                aria-label={open ? 'Hide options' : 'Show options'}
                onClick={() => setExpanded(open ? null : s.id)}
                style={{ flexShrink: 0 }}
              >
                {open ? <ChevronDown size={16} /> : <ChevronRight size={16} />}
              </button>
              <div style={{ flex: 1, minWidth: 0 }}>
                {renaming?.id === s.id ? (
                  <form
                    style={{ display: 'flex', gap: 6 }}
                    onSubmit={(e) => {
                      e.preventDefault();
                      p.onRename?.(s, renaming.text);
                      setRenaming(null);
                    }}
                  >
                    <input
                      className="input"
                      autoFocus
                      value={renaming.text}
                      placeholder={setTitle({ title: '', created: s.created })}
                      onChange={(e) => setRenaming({ id: s.id, text: e.target.value })}
                      onKeyDown={(e) => e.key === 'Escape' && setRenaming(null)}
                      style={{ flex: 1 }}
                    />
                    <Button small variant="primary" icon={<Check size={13} />} type="submit">
                      Save
                    </Button>
                  </form>
                ) : (
                  <div style={{ fontWeight: 600, cursor: 'pointer' }} onClick={() => setExpanded(open ? null : s.id)}>
                    {setTitle(s)}
                    {n === 0 && <span className="muted" style={{ fontWeight: 400, fontSize: 12 }}> · latest</span>}
                  </div>
                )}
                <div className="muted" style={{ fontSize: 12 }}>
                  {s.title ? `${when(s.created)} · ` : ''}
                  {s.style ? `${OPTION_STYLE_LABEL[s.style]} · ` : ''}
                  {s.options.length} option{s.options.length === 1 ? '' : 's'}
                  {range ? ` · ${range}` : ''}
                  {built ? ` · ${built} built` : ''}
                </div>
              </div>
              <Button small variant="primary" icon={<MonitorPlay size={13} />} onClick={() => p.onPresent(s)} title="Show these options to the client">
                Show client
              </Button>
              {!p.readOnly && p.onOpen && (
                <Button small icon={<Wand2 size={13} />} onClick={() => p.onOpen?.(s)} title="Edit these options or build the ones not built yet">
                  Open
                </Button>
              )}
            </div>
            {!open && (
              <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap', paddingLeft: 34 }}>
                {s.options.map((o, i) => (
                  <span key={i} style={{ fontSize: 12, display: 'inline-flex', gap: 6, alignItems: 'center' }}>
                    <TierPill tier={o.tier} />
                    {o.name}
                    {o.budget > 0 && <span className="muted">{money(o.budget)}</span>}
                  </span>
                ))}
              </div>
            )}
            {open && (
              <div style={{ display: 'flex', flexDirection: 'column', gap: 8, paddingLeft: 34 }}>
                <div style={{ fontSize: 13, lineHeight: 1.5 }}>{s.brief}</div>
                {s.options.map((o, i) => (
                  <div key={i} style={{ display: 'flex', gap: 10, alignItems: 'flex-start', borderTop: '1px solid var(--border)', paddingTop: 8 }}>
                    <div style={{ minWidth: 70 }}>
                      <TierPill tier={o.tier} />
                    </div>
                    <div style={{ flex: 1, minWidth: 0 }}>
                      <div style={{ fontWeight: 600 }}>
                        {o.name} {o.budget > 0 && <span className="muted" style={{ fontWeight: 400 }}>· about {money(o.budget)}</span>}
                      </div>
                      <div className="muted" style={{ fontSize: 12.5, lineHeight: 1.45 }}>{o.summary}</div>
                    </div>
                    {o.designId ? (
                      <Button
                        small
                        icon={<FolderOpen size={13} />}
                        disabled={o.designId === p.currentDesignId}
                        onClick={() => p.onOpenDesign(o.designId as string)}
                        title={o.designName ? `Open "${o.designName}"` : 'Open the design built from this option'}
                      >
                        {o.designId === p.currentDesignId ? 'Open now' : 'Open design'}
                      </Button>
                    ) : (
                      <span className="muted" style={{ fontSize: 12, whiteSpace: 'nowrap' }}>Not built</span>
                    )}
                  </div>
                ))}
                {s.input.trim() && (
                  <details style={{ fontSize: 12.5 }}>
                    <summary className="muted" style={{ cursor: 'pointer' }}>Customer input it was drafted from</summary>
                    <div style={{ whiteSpace: 'pre-wrap', lineHeight: 1.45, marginTop: 6 }}>{s.input}</div>
                  </details>
                )}
                {!p.readOnly && (
                  <div style={{ display: 'flex', gap: 6, justifyContent: 'flex-end' }}>
                    {p.onRename && (
                      <Button small variant="ghost" icon={<Pencil size={13} />} onClick={() => setRenaming({ id: s.id, text: s.title })}>
                        Rename
                      </Button>
                    )}
                    {p.onRemove && (
                      <Button small variant="ghost" icon={<Trash2 size={13} />} onClick={() => p.onRemove?.(s)}>
                        Remove from history
                      </Button>
                    )}
                  </div>
                )}
              </div>
            )}
          </div>
        );
      })}
    </div>
  );
}

// ---------------------------------------------------------------------------------------------------------------

export function SavedAiEdits(p: { edits: AiEditRecord[]; onReuse: (request: string) => void; onGoBack?: (edit: AiEditRecord) => void; onRemove?: (edit: AiEditRecord) => void }) {
  if (!p.edits.length)
    return (
      <div className="muted" style={{ fontSize: 13, padding: '18px 4px', lineHeight: 1.5 }}>
        No AI edits yet. Each change you ask for is kept here with what Gemini did, and you can go back to the design as it was before it.
      </div>
    );
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
      {p.edits.map((e) => (
        <div key={e.id} style={card}>
          <div style={{ display: 'flex', gap: 8, alignItems: 'flex-start' }}>
            <div style={{ flex: 1, minWidth: 0 }}>
              <div style={{ fontWeight: 600, whiteSpace: 'pre-wrap' }}>“{e.request.length > 300 ? `${e.request.slice(0, 300)}…` : e.request}”</div>
              <div className="muted" style={{ fontSize: 12 }}>
                {when(e.created)}
                {e.model ? ` · ${e.model}` : ''}
                {!e.ok && <span style={{ color: 'var(--danger)' }}> · didn't finish</span>}
              </div>
            </div>
            <Button small icon={<Wand2 size={13} />} onClick={() => p.onReuse(e.request)} title="Put this request back in the box to run it again or change it">
              Use again
            </Button>
            {e.versionId && p.onGoBack && (
              <Button small icon={<RotateCcw size={13} />} onClick={() => p.onGoBack?.(e)} title="Put the design back the way it was just before this edit">
                Go back to before
              </Button>
            )}
            {p.onRemove && (
              <button className="icon-btn" aria-label="Remove from history" title="Remove from history" onClick={() => p.onRemove?.(e)}>
                <Trash2 size={14} />
              </button>
            )}
          </div>
          {e.summary && (
            <details style={{ fontSize: 12.5 }}>
              <summary className="muted" style={{ cursor: 'pointer' }}>{e.ok ? 'What Gemini changed' : 'What happened'}</summary>
              <div style={{ marginTop: 6, lineHeight: 1.45 }}>
                <Markdown text={e.summary} />
              </div>
            </details>
          )}
        </div>
      ))}
    </div>
  );
}

// ---------------------------------------------------------------------------------------------------------------

/** A set laid out for showing the client: full screen, the brief on top and each option as a card, lowest budget first. */
export function OptionSetShowcase(p: {
  set: AiOptionSet;
  propertyName: string;
  clientName?: string;
  onOpenDesign: (id: string) => void;
  onClose: () => void;
}) {
  const thumbs = useDesignThumbs(builtIds([p.set]));
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => e.key === 'Escape' && p.onClose();
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [p]);
  const opts = optionsByBudget(p.set);
  return (
    <div
      role="dialog"
      aria-label="Design options"
      style={{ position: 'fixed', inset: 0, zIndex: 1000, background: 'var(--bg)', color: 'var(--text)', overflow: 'auto', display: 'flex', flexDirection: 'column' }}
    >
      <div style={{ display: 'flex', alignItems: 'center', gap: 12, padding: '18px 28px', borderBottom: '1px solid var(--border)' }}>
        <div style={{ flex: 1 }}>
          <div style={{ fontSize: 22, fontWeight: 700 }}>Design options{p.clientName ? ` for ${p.clientName}` : ''}</div>
          <div className="muted" style={{ fontSize: 13 }}>
            {p.propertyName}
            {p.set.created ? ` · ${new Date(p.set.created).toLocaleDateString(undefined, { dateStyle: 'long' })}` : ''}
          </div>
        </div>
        <button className="icon-btn" aria-label="Close" onClick={p.onClose}>
          <X size={20} />
        </button>
      </div>
      <div style={{ padding: '20px 28px 32px', display: 'flex', flexDirection: 'column', gap: 20, maxWidth: 1400, width: '100%', margin: '0 auto' }}>
        <div style={{ fontSize: 15.5, lineHeight: 1.6, maxWidth: 900 }}>{p.set.brief}</div>
        {p.set.style === 'sizes' && (
          <div className="muted" style={{ fontSize: 13.5, marginTop: -10 }}>One plan at three sizes: each option builds on the one before it.</div>
        )}
        <div style={{ display: 'grid', gridTemplateColumns: `repeat(auto-fit, minmax(280px, 1fr))`, gap: 18, alignItems: 'stretch' }}>
          {opts.map(({ option: o, index }) => {
            const thumb = o.designId ? thumbs.get(o.designId) : undefined;
            return (
              <div key={index} style={{ ...card, padding: 0, overflow: 'hidden', borderTop: `4px solid ${TIER_COLOR[o.tier]}` }}>
                {thumb ? (
                  <img src={thumb} alt={o.name} style={{ width: '100%', aspectRatio: '16 / 10', objectFit: 'cover', display: 'block', background: 'var(--panel)' }} />
                ) : null}
                <div style={{ padding: 16, display: 'flex', flexDirection: 'column', gap: 10, flex: 1 }}>
                  <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                    <TierPill tier={o.tier} />
                  </div>
                  <div style={{ fontSize: 19, fontWeight: 700, lineHeight: 1.25 }}>{o.name}</div>
                  {o.budget > 0 && (
                    <div>
                      <span style={{ fontSize: 24, fontWeight: 700 }}>{money(o.budget)}</span>
                      <span className="muted" style={{ fontSize: 12.5 }}> estimated</span>
                    </div>
                  )}
                  <div style={{ fontSize: 14, lineHeight: 1.5 }}>{o.summary}</div>
                  {o.scope.filter((x) => x.trim()).length > 0 && (
                    <ul style={{ margin: 0, paddingLeft: 18, fontSize: 13.5, lineHeight: 1.55 }}>
                      {o.scope
                        .filter((x) => x.trim())
                        .map((x, i) => (
                          <li key={i}>{x.replace(/^[•\-*]\s*/, '')}</li>
                        ))}
                    </ul>
                  )}
                  <span style={{ flex: 1 }} />
                  {o.designId && (
                    <Button icon={<FolderOpen size={14} />} onClick={() => p.onOpenDesign(o.designId as string)}>
                      Open this design
                    </Button>
                  )}
                </div>
              </div>
            );
          })}
        </div>
        <div className="muted" style={{ fontSize: 12 }}>Budgets are estimates for planning and will be confirmed in the proposal.</div>
      </div>
    </div>
  );
}
