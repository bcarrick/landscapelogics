// The pieces of AI proposal options (AiDesignDialog.tsx) that make it quick and visual:
//   IdeaBoard     idea cards for this yard, shown the moment the form opens (instant starters, then fresh AI ideas);
//                 tap to pick, and each picked idea steers an option
//   VibeChips     one tap adds a common wish ("Low maintenance") to the customer input
//   StyleCards    how the options differ: different ideas, or one plan at three sizes, and which tiers
//   OptionBoard   the drafted options side by side, each editable, with Remix (another idea, cheaper, bigger)
//   MoreIdeas     ideas not used yet, added to the set as one more option with one tap
import { useState } from 'react';
import { Check, ChevronDown, ChevronUp, Eye, EyeOff, Loader2, Plus, RefreshCw, Shuffle, Sparkles, TrendingDown, TrendingUp, X } from 'lucide-react';
import { MAX_OPTIONS } from '../crm/aiHistory';
import { Button, cx } from '../ui/kit';
import { REMIX_LABEL, VIBES, hasVibe, toggleVibe, type DesignIdea, type RemixKind } from './ideas';
import type { PlanStyle, ProposalOption, ProposalPlan, Tier } from './designPrompts';

export const TIER_LABEL: Record<Tier, string> = { good: 'Good', better: 'Better', best: 'Best', custom: 'Custom' };
export const TIER_COLOR: Record<Tier, string> = { good: '#69a37f', better: '#4dabf7', best: '#e0a84a', custom: '#a78bfa' };

const usd = (n: number) => (n > 0 ? `$${Math.round(n).toLocaleString('en-US')}` : '');
/** "$16k", "$4.5k" for a card's corner. */
export function shortUsd(n: number): string {
  if (!(n > 0)) return '';
  if (n < 1000) return `$${Math.round(n)}`;
  const k = n / 1000;
  return `$${k >= 10 ? Math.round(k) : Math.round(k * 10) / 10}k`;
}

// ------------------------------------------------------------------ idea cards

export function IdeaCard(p: { idea: DesignIdea; picked?: boolean; order?: number; onToggle?: () => void; onAdd?: () => void; addLabel?: string; disabled?: boolean }) {
  const { idea } = p;
  return (
    <button
      type="button"
      className={cx('ai-idea', p.picked && 'picked', idea.source === 'ai' && 'fresh')}
      onClick={p.onToggle ?? p.onAdd}
      disabled={p.disabled}
      aria-pressed={p.onToggle ? !!p.picked : undefined}
      title={[idea.pitch, ...idea.scope.map((s) => `• ${s}`)].join('\n')}
    >
      <span className="ai-idea-top">
        <span className="ai-idea-emoji" aria-hidden>
          {idea.emoji}
        </span>
        {idea.source === 'ai' && <span className="ai-idea-badge">New</span>}
        <span className="grow" />
        {idea.budget > 0 && <span className="ai-idea-cost">~{shortUsd(idea.budget)}</span>}
        {p.onToggle && <span className="ai-idea-check">{p.picked ? (p.order ? p.order : <Check size={12} />) : <Plus size={12} />}</span>}
        {p.onAdd && (
          <span className="ai-idea-check">
            <Plus size={12} />
          </span>
        )}
      </span>
      <span className="ai-idea-name">{idea.name}</span>
      <span className="ai-idea-pitch">{idea.pitch}</span>
      {idea.why && <span className="ai-idea-why">{idea.why}</span>}
      {p.addLabel && <span className="ai-idea-add">{p.addLabel}</span>}
    </button>
  );
}

function IdeaShimmer() {
  return (
    <div className="ai-idea shimmer" aria-hidden>
      <span className="ai-shimmer-line" style={{ width: 28, height: 22 }} />
      <span className="ai-shimmer-line" style={{ width: '70%' }} />
      <span className="ai-shimmer-line" style={{ width: '95%' }} />
      <span className="ai-shimmer-line" style={{ width: '55%' }} />
    </div>
  );
}

export function IdeaBoard(p: {
  ideas: DesignIdea[];
  picked: string[];
  onToggle: (id: string) => void;
  loading: boolean;
  note?: string;
  onMore?: () => void;
  onClearPicks?: () => void;
  tiers: number;
  style: PlanStyle;
}) {
  const fresh = p.ideas.filter((i) => i.source === 'ai');
  const hint = p.picked.length
    ? p.style === 'sizes'
      ? `${p.picked.length} picked: they're combined into one plan at three sizes.`
      : p.picked.length >= p.tiers
        ? `${p.picked.length} picked: each becomes an option.`
        : `${p.picked.length} picked: AI fills the other ${p.tiers - p.picked.length === 1 ? 'option' : `${p.tiers - p.picked.length} options`} with its own ideas.`
    : 'Tap the ideas you like. Each one you pick becomes an option, or skip this and let AI choose.';
  return (
    <div className="ai-section">
      <div className="ai-section-head">
        <Sparkles size={15} className="ai-spark" />
        <b>Ideas for this yard</b>
        {p.loading && (
          <span className="muted ai-thinking">
            <Loader2 size={12} className="spin" /> thinking up more…
          </span>
        )}
        <span className="grow" />
        {p.picked.length > 0 && p.onClearPicks && (
          <Button small variant="ghost" onClick={p.onClearPicks}>
            Clear picks
          </Button>
        )}
        {p.onMore && (
          <Button small icon={<Shuffle size={13} />} onClick={p.onMore} disabled={p.loading} title="Ask AI for another batch of ideas">
            {fresh.length ? 'More ideas' : 'AI ideas'}
          </Button>
        )}
      </div>
      <div className="muted ai-hint">{hint}</div>
      <div className="ai-idea-grid">
        {p.ideas.map((idea) => {
          const at = p.picked.indexOf(idea.id);
          return <IdeaCard key={idea.id} idea={idea} picked={at >= 0} order={at >= 0 && p.picked.length > 1 ? at + 1 : undefined} onToggle={() => p.onToggle(idea.id)} />;
        })}
        {p.loading && !fresh.length && [0, 1, 2].map((i) => <IdeaShimmer key={i} />)}
      </div>
      {p.note && <div className="muted ai-hint">{p.note}</div>}
    </div>
  );
}

// ------------------------------------------------------------------ quick wishes

export function VibeChips(p: { input: string; onChange: (v: string) => void }) {
  return (
    <div className="ai-vibes">
      {VIBES.map((v) => {
        const on = hasVibe(p.input, v.text);
        return (
          <button key={v.label} type="button" className={cx('ai-vibe', on && 'on')} aria-pressed={on} onClick={() => p.onChange(toggleVibe(p.input, v.text))}>
            {on ? <Check size={11} /> : <Plus size={11} />} {v.label}
          </button>
        );
      })}
    </div>
  );
}

// ------------------------------------------------------------------ how the options differ

const STYLE_CARDS: Record<PlanStyle, { emoji: string; title: string; text: string }> = {
  ideas: { emoji: '🎨', title: 'Different ideas', text: 'A different look for each option, at rising budgets.' },
  sizes: { emoji: '📐', title: 'One plan, three sizes', text: 'The same design, small to full vision. Each step adds on.' },
};

export function StyleCards(p: {
  style: PlanStyle;
  onStyle: (s: PlanStyle) => void;
  tiers: Record<Tier, boolean>;
  onTier: (t: Tier, on: boolean) => void;
  budget?: string;
  perTier: number;
  onPerTier: (n: number) => void;
}) {
  const ladder = (['good', 'better', 'best'] as Tier[]).filter((t) => p.tiers[t]).length;
  const custom = p.tiers.custom ? 1 : 0;
  return (
    <div className="ai-section">
      <div className="ai-section-head">
        <b>How should the options differ?</b>
        <span className="grow" />
        {p.budget && <span className="ai-chip">Budget {p.budget}</span>}
      </div>
      <div className="ai-style-row">
        {(Object.keys(STYLE_CARDS) as PlanStyle[]).map((s) => (
          <button key={s} type="button" className={cx('ai-style', p.style === s && 'on')} aria-pressed={p.style === s} onClick={() => p.onStyle(s)}>
            <span className="ai-style-emoji" aria-hidden>
              {STYLE_CARDS[s].emoji}
            </span>
            <span>
              <b>{STYLE_CARDS[s].title}</b>
              <span className="muted">{STYLE_CARDS[s].text}</span>
            </span>
          </button>
        ))}
      </div>
      <div className="ai-tiers">
        <span className="muted">How many:</span>
        {[1, 3].map((n) => (
          <button
            key={n}
            type="button"
            className={cx('ai-vibe', p.perTier === n && 'on')}
            aria-pressed={p.perTier === n}
            title={n === 1 ? 'One option per tier, all shown to the client' : 'Three ideas at each tier for you to choose from; you pick which ones the client sees'}
            onClick={() => p.onPerTier(n)}
          >
            {p.perTier === n ? <Check size={11} /> : <Plus size={11} />} {n === 1 ? `${ladder + custom || 3} options` : `${ladder * 3 + custom || 9} to choose from`}
          </button>
        ))}
      </div>
      <div className="ai-tiers">
        <span className="muted">Tiers:</span>
        {(Object.keys(TIER_LABEL) as Tier[]).map((t) => (
          <button
            key={t}
            type="button"
            className={cx('ai-tier', p.tiers[t] && 'on')}
            style={{ ['--tier' as string]: TIER_COLOR[t] }}
            aria-pressed={p.tiers[t]}
            title={t === 'custom' ? 'An extra option that follows the client\u2019s request exactly, at whatever budget it needs' : undefined}
            onClick={() => p.onTier(t, !p.tiers[t])}
          >
            {p.tiers[t] ? <Check size={11} /> : <Plus size={11} />} {TIER_LABEL[t]}
          </button>
        ))}
      </div>
    </div>
  );
}

// ------------------------------------------------------------------ the drafted options

export interface BuiltNote {
  text: string;
  tone: 'ok' | 'warn';
  onOpen?: () => void;
}

export function OptionBoard(p: {
  plan: ProposalPlan;
  include: boolean[];
  onInclude: (i: number, v: boolean) => void;
  onEdit: (i: number, patch: Partial<ProposalOption>) => void;
  onRemix: (i: number, how: RemixKind) => void;
  remixing: { index: number; how: RemixKind } | null;
  canRemove: (i: number) => boolean;
  onRemove: (i: number) => void;
  built: (i: number) => BuiltNote | null;
}) {
  const many = p.plan.options.some((o) => (o.group ?? 1) > 1);
  const shown = p.plan.options.filter((o) => o.shown).length;
  return (
    <>
    {many && (
      <div className="ai-hint">
        <Eye size={12} style={{ verticalAlign: -2 }} /> The client sees only the options marked <b>Client sees this</b> ({shown} of {p.plan.options.length}). Pick the best ones; Build makes designs of the ticked ones.
      </div>
    )}
    <div className="ai-option-grid">
      {p.plan.options.map((o, i) => (
        <OptionCard
          key={i}
          option={o}
          on={!!p.include[i]}
          onInclude={(v) => p.onInclude(i, v)}
          onEdit={(patch) => p.onEdit(i, patch)}
          onRemix={(how) => p.onRemix(i, how)}
          remixing={p.remixing?.index === i ? p.remixing.how : null}
          busy={!!p.remixing}
          onRemove={p.canRemove(i) ? () => p.onRemove(i) : undefined}
          built={p.built(i)}
          anyShown={shown > 0}
          label={o.group ? (p.plan.style === 'sizes' ? `Plan ${String.fromCharCode(64 + o.group)}` : `Idea ${o.group}`) : ''}
        />
      ))}
    </div>
    </>
  );
}

function OptionCard(p: {
  option: ProposalOption;
  on: boolean;
  onInclude: (v: boolean) => void;
  onEdit: (patch: Partial<ProposalOption>) => void;
  onRemix: (how: RemixKind) => void;
  remixing: RemixKind | null;
  busy: boolean;
  onRemove?: () => void;
  built: BuiltNote | null;
  label?: string;
  anyShown: boolean;
}) {
  const o = p.option;
  const [editing, setEditing] = useState(false);
  const color = TIER_COLOR[o.tier];
  return (
    <div className={cx('ai-option', !p.on && 'off', p.remixing && 'remixing')} style={{ ['--tier' as string]: color }}>
      <div className="ai-option-band" />
      <div className="ai-option-head">
        <span className="ai-option-tier">{TIER_LABEL[o.tier]}</span>
        {p.label && <span className="ai-option-group">{p.label}</span>}
        <span className="grow" />
        <button
          type="button"
          className={cx('ai-show', o.shown && 'on')}
          aria-pressed={!!o.shown}
          title={
            o.shown
              ? 'The client sees this option. Click to hide it from the client view.'
              : p.anyShown
                ? 'Hidden from the client view. Click to show it.'
                : 'The client sees every option until you pick some. Click to show only the ones you pick.'
          }
          onClick={() => p.onEdit({ shown: !o.shown })}
        >
          {o.shown ? <Eye size={12} /> : <EyeOff size={12} />} {o.shown ? 'Client sees this' : p.anyShown ? 'Hidden from client' : 'Pick for client'}
        </button>
        <label className="ai-option-build" title="Build this option">
          <input type="checkbox" checked={p.on} onChange={(e) => p.onInclude(e.target.checked)} /> Build
        </label>
        {p.onRemove && (
          <button type="button" className="icon-btn" aria-label="Remove from the set" title="Remove from the set" onClick={p.onRemove}>
            <X size={13} />
          </button>
        )}
      </div>
      <input className="ai-option-name" value={o.name} onChange={(e) => p.onEdit({ name: e.target.value })} aria-label="Option name" />
      <label className="ai-option-budget">
        <span>$</span>
        <input type="number" min={0} step={500} value={Math.round(o.budget)} onChange={(e) => p.onEdit({ budget: Number(e.target.value) || 0 })} aria-label="Target budget" />
      </label>
      <textarea className="ai-option-summary" rows={2} value={o.summary} onChange={(e) => p.onEdit({ summary: e.target.value })} aria-label="Summary for the client" />
      {editing ? (
        <textarea
          className="input"
          rows={Math.min(10, o.scope.length + 2)}
          value={o.scope.join('\n')}
          autoFocus
          onChange={(e) => p.onEdit({ scope: e.target.value.split('\n') })}
          aria-label="Scope, one item per line"
        />
      ) : (
        <ul className="ai-option-scope">
          {o.scope.filter((s) => s.trim()).map((s, j) => (
            <li key={j}>{s}</li>
          ))}
        </ul>
      )}
      <button type="button" className="ai-link" onClick={() => setEditing((v) => !v)}>
        {editing ? <ChevronUp size={12} /> : <ChevronDown size={12} />} {editing ? 'Done editing' : 'Edit what\u2019s included'}
      </button>
      {p.built && (
        <div className={cx('ai-option-built', p.built.tone)}>
          <span className="grow">{p.built.text}</span>
          {p.built.onOpen && (
            <Button small onClick={p.built.onOpen}>
              Open
            </Button>
          )}
        </div>
      )}
      <div className="ai-remix">
        {p.remixing ? (
          <span className="muted">
            <Loader2 size={12} className="spin" /> {p.remixing === 'new' ? 'Coming up with another idea…' : p.remixing === 'cheaper' ? 'Trimming it down…' : 'Making it bigger…'}
          </span>
        ) : (
          (['new', 'cheaper', 'bigger'] as RemixKind[]).map((how) => (
            <button key={how} type="button" className="ai-remix-btn" disabled={p.busy} onClick={() => p.onRemix(how)} title={`Remix with AI: ${REMIX_LABEL[how].toLowerCase()}`}>
              {how === 'new' ? <RefreshCw size={11} /> : how === 'cheaper' ? <TrendingDown size={11} /> : <TrendingUp size={11} />} {REMIX_LABEL[how]}
            </button>
          ))
        )}
      </div>
    </div>
  );
}

/** Ideas not used in the set yet, each added as one more option with a tap. */
export function MoreIdeas(p: { ideas: DesignIdea[]; onAdd: (idea: DesignIdea) => void; full: boolean; loading?: boolean; onMore?: () => void }) {
  if (!p.ideas.length && !p.onMore) return null;
  return (
    <div className="ai-section">
      <div className="ai-section-head">
        <Sparkles size={15} className="ai-spark" />
        <b>Also worth a look</b>
        <span className="muted ai-hint">{p.full ? `The set is full (${MAX_OPTIONS} options).` : 'Tap one to add it to the set as an extra option.'}</span>
        <span className="grow" />
        {p.onMore && (
          <Button small icon={p.loading ? <Loader2 size={13} className="spin" /> : <Shuffle size={13} />} onClick={p.onMore} disabled={p.loading}>
            More ideas
          </Button>
        )}
      </div>
      <div className="ai-idea-grid compact">
        {p.ideas.map((idea) => (
          <IdeaCard key={idea.id} idea={idea} onAdd={() => p.onAdd(idea)} disabled={p.full} />
        ))}
      </div>
    </div>
  );
}

export { usd };
