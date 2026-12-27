// Small UI kit used by all panels and dialogs.
// Note: apps/winui/inspectorKit.tsx wraps the inspector primitives exported here for the native Windows inspector,
// so keep existing component names and prop signatures backwards-compatible.
import React, { useEffect, useId, useMemo, useRef, useState } from 'react';
import { ChevronDown, ChevronRight, Search, X } from 'lucide-react';
import { AnimatePresence, motion } from 'motion/react';
import { fmtLen, fmtSmall, parseLength, getUnits } from '../lib/units';
import type { MatRef } from '../model/types';
import { MATERIALS, MATERIAL_CATEGORY_LABELS } from '../materials/catalog';
import type { MaterialCategory } from '../materials/types';
import { materials } from '../three/materials';
import { store, useStore } from '../app/store';
import { AnchoredMenu } from './AnchoredMenu';

export function cx(...a: (string | false | null | undefined)[]) {
  return a.filter(Boolean).join(' ');
}

// ------------------------------------------------------------------ Shared Motion Presets (emilkowalski/skills)

export const SPRING_PILL = { type: 'spring' as const, duration: 0.4, bounce: 0.16 };
export const EASE_OUT_BEZIER = [0.23, 1, 0.32, 1] as const;
export const VIEW_SWAP_TRANSITION = { duration: 0.18, ease: EASE_OUT_BEZIER };
export const TOAST_TRANSITION = { duration: 0.2, ease: EASE_OUT_BEZIER };

/** Shared-layout spring indicator placed inside an active tab/pill/nav item. */
export function SpringPill(p: {
  layoutId: string;
  variant?: 'accent' | 'surface' | 'soft';
  pill?: boolean;
  className?: string;
}) {
  return (
    <motion.span
      layoutId={p.layoutId}
      transition={SPRING_PILL}
      className={cx('seg-spring-pill', p.variant && p.variant !== 'accent' && p.variant, p.pill && 'pill', p.className)}
      aria-hidden="true"
    />
  );
}

/** Smooth under-200ms view/tab swap with AnimatePresence mode="popLayout" (zero layout jump or double-stacking). */
export function ViewTransition(p: { viewKey: string; className?: string; children: React.ReactNode }) {
  return (
    <AnimatePresence mode="popLayout" initial={false}>
      <motion.div
        key={p.viewKey}
        initial={{ opacity: 0, y: 4, filter: 'blur(2px)' }}
        animate={{ opacity: 1, y: 0, filter: 'blur(0px)' }}
        exit={{ opacity: 0, y: -3, filter: 'blur(1px)' }}
        transition={VIEW_SWAP_TRANSITION}
        className={cx('ll-view-swap', p.className)}
      >
        {p.children}
      </motion.div>
    </AnimatePresence>
  );
}

export function Button(
  p: React.ButtonHTMLAttributes<HTMLButtonElement> & {
    variant?: 'primary' | 'ghost' | 'danger' | 'default';
    small?: boolean;
    active?: boolean;
    icon?: React.ReactNode;
  },
) {
  const { variant = 'default', small, active, icon, className, children, type = 'button', ...rest } = p;
  return (
    <button type={type} {...rest} className={cx('btn', `btn-${variant}`, small && 'btn-sm', active && 'active', className)}>
      {icon}
      {children && <span>{children}</span>}
    </button>
  );
}

export function IconButton(p: React.ButtonHTMLAttributes<HTMLButtonElement> & { active?: boolean; label: string }) {
  const { active, label, className, children, type = 'button', ...rest } = p;
  return (
    <button type={type} {...rest} title={label} aria-label={label} className={cx('icon-btn', active && 'active', className)}>
      {children}
    </button>
  );
}

// ------------------------------------------------------------------ Native <dialog> primitive & Confirm/Prompt host

export function Dialog(p: {
  title: React.ReactNode;
  icon?: React.ReactNode;
  headerRight?: React.ReactNode;
  children: React.ReactNode;
  foot?: React.ReactNode;
  wide?: boolean;
  size?: 'sm' | 'md' | 'lg' | 'xl';
  className?: string;
  bodyClassName?: string;
  canClose?: boolean;
  onClose: () => void;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  const titleId = useId();
  const canClose = p.canClose !== false;
  const closeRef = useRef(p.onClose);
  closeRef.current = p.onClose;
  const canCloseRef = useRef(canClose);
  canCloseRef.current = canClose;
  const pressedBackdropRef = useRef(false);

  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    const prevFocus = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    if (typeof el.showModal === 'function') {
      if (!el.open) {
        try {
          el.showModal();
        } catch {
          el.setAttribute('open', '');
        }
      }
    } else {
      el.setAttribute('open', '');
    }
    const onCancel = (e: Event) => {
      e.preventDefault();
      if (canCloseRef.current) closeRef.current();
    };
    el.addEventListener('cancel', onCancel);
    return () => {
      el.removeEventListener('cancel', onCancel);
      if (el.open && typeof el.close === 'function') el.close();
      if (prevFocus && document.contains(prevFocus)) prevFocus.focus();
    };
  }, []);

  const sizeClass = p.size ? `modal-${p.size}` : p.wide ? 'wide' : '';
  const isOutside = (e: React.PointerEvent<HTMLDialogElement>) => {
    const el = ref.current;
    if (!el) return false;
    const r = el.getBoundingClientRect();
    return e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom;
  };

  return (
    <dialog
      ref={ref}
      className={cx('modal-dialog', 'modal', sizeClass, p.className)}
      aria-labelledby={titleId}
      {...({ closedby: canClose ? 'any' : 'none' } as Record<string, string>)}
      onPointerDown={(e) => {
        pressedBackdropRef.current = e.target === ref.current && isOutside(e);
      }}
      onPointerUp={(e) => {
        if (pressedBackdropRef.current && e.target === ref.current && isOutside(e) && canClose) {
          p.onClose();
        }
        pressedBackdropRef.current = false;
      }}
    >
      <div className="modal-surface" onPointerDown={(e) => e.stopPropagation()}>
        <div className="modal-head">
          {p.icon}
          <span id={titleId} className="grow modal-title-text">
            {p.title}
          </span>
          {p.headerRight}
          <button
            type="button"
            className="icon-btn"
            disabled={!canClose}
            onClick={() => canClose && p.onClose()}
            aria-label="Close"
            title="Close (Esc)"
          >
            <X size={16} />
          </button>
        </div>
        <div className={cx('modal-body', p.bodyClassName)}>{p.children}</div>
        {p.foot && <div className="modal-foot">{p.foot}</div>}
      </div>
    </dialog>
  );
}

type ConfirmReq = {
  kind: 'confirm';
  title: string;
  message: string;
  confirmLabel?: string;
  cancelLabel?: string;
  danger?: boolean;
  resolve: (ok: boolean) => void;
};

type PromptReq = {
  kind: 'prompt';
  title: string;
  label?: string;
  message?: string;
  defaultValue?: string;
  placeholder?: string;
  confirmLabel?: string;
  cancelLabel?: string;
  resolve: (value: string | null) => void;
};

type ActiveRequest = ConfirmReq | PromptReq;
const promptListeners = new Set<(req: ActiveRequest | null) => void>();
let activePromptRequest: ActiveRequest | null = null;

function setPromptRequest(req: ActiveRequest | null) {
  activePromptRequest = req;
  for (const fn of promptListeners) fn(req);
}

/** In-app themed replacement for window.confirm(). */
export function requestConfirm(opts: {
  title: string;
  message: string;
  confirmLabel?: string;
  cancelLabel?: string;
  danger?: boolean;
}): Promise<boolean> {
  if (typeof document === 'undefined' || promptListeners.size === 0) {
    return Promise.resolve(typeof window !== 'undefined' && typeof window.confirm === 'function' ? window.confirm(opts.message) : false);
  }
  return new Promise<boolean>((resolve) => {
    setPromptRequest({ kind: 'confirm', ...opts, resolve });
  });
}

/** In-app themed replacement for window.prompt(). Returns null when canceled. */
export function requestPrompt(opts: {
  title: string;
  label?: string;
  message?: string;
  defaultValue?: string;
  placeholder?: string;
  confirmLabel?: string;
  cancelLabel?: string;
}): Promise<string | null> {
  if (typeof document === 'undefined' || promptListeners.size === 0) {
    return Promise.resolve(
      typeof window !== 'undefined' && typeof window.prompt === 'function' ? window.prompt(opts.label || opts.title, opts.defaultValue ?? '') : null,
    );
  }
  return new Promise<string | null>((resolve) => {
    setPromptRequest({ kind: 'prompt', ...opts, resolve });
  });
}

/** Mounted once in App.tsx to serve requestConfirm() and requestPrompt() via native top-layer <dialog>. */
export function PromptHost() {
  const [req, setReq] = useState<ActiveRequest | null>(activePromptRequest);
  const [value, setValue] = useState('');

  useEffect(() => {
    promptListeners.add(setReq);
    return () => {
      promptListeners.delete(setReq);
    };
  }, []);

  useEffect(() => {
    if (req?.kind === 'prompt') setValue(req.defaultValue ?? '');
  }, [req]);

  if (!req) return null;

  if (req.kind === 'confirm') {
    const finish = (ok: boolean) => {
      setPromptRequest(null);
      req.resolve(ok);
    };
    return (
      <Dialog
        title={req.title}
        size="sm"
        onClose={() => finish(false)}
        foot={
          <>
            <Button onClick={() => finish(false)} autoFocus={!!req.danger}>
              {req.cancelLabel ?? 'Cancel'}
            </Button>
            <Button variant={req.danger ? 'danger' : 'primary'} onClick={() => finish(true)} autoFocus={!req.danger}>
              {req.confirmLabel ?? 'Continue'}
            </Button>
          </>
        }
      >
        <p className="confirm-message">{req.message}</p>
      </Dialog>
    );
  }

  const finishPrompt = (out: string | null) => {
    setPromptRequest(null);
    req.resolve(out);
  };
  return (
    <Dialog
      title={req.title}
      size="sm"
      onClose={() => finishPrompt(null)}
      foot={
        <>
          <Button onClick={() => finishPrompt(null)}>{req.cancelLabel ?? 'Cancel'}</Button>
          <Button variant="primary" onClick={() => finishPrompt(value)}>
            {req.confirmLabel ?? 'Save'}
          </Button>
        </>
      }
    >
      {req.message && <p className="confirm-message">{req.message}</p>}
      <Row label={req.label ?? 'Value'}>
        <TextInput value={value} placeholder={req.placeholder} autoFocus onChange={setValue} onEnter={() => finishPrompt(value)} />
      </Row>
    </Dialog>
  );
}

// ------------------------------------------------------------------ Shared UI primitives

export function SearchInput(p: {
  value: string;
  onChange: (v: string) => void;
  placeholder?: string;
  ariaLabel?: string;
  className?: string;
  autoFocus?: boolean;
}) {
  return (
    <div className={cx('search-input', p.className)}>
      <Search size={14} className="search-input-ic" aria-hidden="true" />
      <input
        className="input"
        type="search"
        value={p.value}
        placeholder={p.placeholder ?? 'Search…'}
        aria-label={p.ariaLabel ?? p.placeholder ?? 'Search'}
        autoFocus={p.autoFocus}
        onChange={(e) => p.onChange(e.target.value)}
      />
      {p.value && (
        <button
          type="button"
          className="search-input-clear"
          aria-label="Clear search"
          title="Clear search"
          onClick={() => p.onChange('')}
        >
          <X size={12} />
        </button>
      )}
    </div>
  );
}

export function EmptyState(p: { icon?: React.ReactNode; title: string; text?: React.ReactNode; action?: React.ReactNode; tone?: 'muted' | 'error' }) {
  return (
    <div className={cx('empty-state', p.tone === 'error' && 'error')} role={p.tone === 'error' ? 'alert' : 'status'}>
      {p.icon && <div className="empty-state-ic" aria-hidden="true">{p.icon}</div>}
      <h3>{p.title}</h3>
      {p.text && <p>{p.text}</p>}
      {p.action && <div className="empty-state-action">{p.action}</div>}
    </div>
  );
}

export function StatusDot(p: { color: string; size?: number; label?: string }) {
  const s = p.size ?? 8;
  return (
    <span
      className="status-dot"
      role={p.label ? 'img' : undefined}
      aria-label={p.label}
      aria-hidden={p.label ? undefined : true}
      style={{ width: s, height: s, background: p.color }}
    />
  );
}

/** Exception-only status indicator: healthy/normal statuses render quietly; warn/danger/info stand out. */
export function StatusBadge(p: {
  tone?: 'quiet' | 'warn' | 'danger' | 'info';
  dotColor?: string;
  icon?: React.ReactNode;
  title?: string;
  className?: string;
  children: React.ReactNode;
}) {
  const tone = p.tone ?? 'quiet';
  return (
    <span className={cx('ll-badge', tone, p.className)} title={p.title}>
      {p.dotColor && <StatusDot color={p.dotColor} size={6} />}
      {p.icon}
      <span>{p.children}</span>
    </span>
  );
}

/** Progressive disclosure panel for grouping secondary options in dense forms and dialogs. */
export function Disclosure(p: {
  title: React.ReactNode;
  summary?: React.ReactNode;
  defaultOpen?: boolean;
  icon?: React.ReactNode;
  className?: string;
  children: React.ReactNode;
}) {
  const [open, setOpen] = useState(p.defaultOpen ?? false);
  return (
    <div className={cx('ll-disclosure', open && 'open', p.className)}>
      <button
        type="button"
        className="ll-disclosure-trigger"
        aria-expanded={open}
        onClick={() => setOpen((v) => !v)}
      >
        {open ? <ChevronDown size={14} aria-hidden="true" /> : <ChevronRight size={14} aria-hidden="true" />}
        {p.icon}
        <span>{p.title}</span>
        {!open && p.summary && <span className="ll-disclosure-summary">{p.summary}</span>}
      </button>
      {open && <div className="ll-disclosure-body">{p.children}</div>}
    </div>
  );
}

/** Geometry-matched shimmer skeletons for loading states. */
export function Skeleton(p: { width?: number | string; height?: number | string; className?: string }) {
  return <span className={cx('ll-skeleton', p.className)} style={{ width: p.width, height: p.height }} aria-hidden="true" />;
}

export function ProjectGridSkeleton(p: { cards?: number; showKpis?: boolean }) {
  const count = p.cards ?? 6;
  return (
    <div aria-label="Loading projects" role="status">
      {p.showKpis && (
        <div className="ll-skeleton-kpis">
          {Array.from({ length: 4 }, (_, i) => (
            <div key={i} className="ll-skeleton-kpi">
              <Skeleton width="48%" height={10} className="ll-skeleton-line" />
              <Skeleton width="66%" height={20} className="ll-skeleton-line" />
              <Skeleton width="55%" height={10} className="ll-skeleton-line" />
            </div>
          ))}
        </div>
      )}
      <div className="home-skeleton-grid">
        {Array.from({ length: count }, (_, i) => (
          <div key={i} className="ll-skeleton-card">
            <Skeleton className="ll-skeleton-thumb" />
            <div className="ll-skeleton-body">
              <Skeleton width="72%" height={13} className="ll-skeleton-line" />
              <Skeleton width="52%" height={10} className="ll-skeleton-line" />
              <Skeleton width="38%" height={10} className="ll-skeleton-line" />
            </div>
          </div>
        ))}
      </div>
    </div>
  );
}

export function ListSkeleton(p: { rows?: number; label?: string }) {
  const count = p.rows ?? 4;
  return (
    <div className="fv-list" aria-label={p.label ?? 'Loading'} role="status">
      {Array.from({ length: count }, (_, i) => (
        <div key={i} className="ll-skeleton-row">
          <Skeleton width={32} height={32} />
          <div style={{ flex: 1, display: 'flex', flexDirection: 'column', gap: 6 }}>
            <Skeleton width="42%" height={13} className="ll-skeleton-line" />
            <Skeleton width="68%" height={10} className="ll-skeleton-line" />
          </div>
          <Skeleton width={76} height={26} />
        </div>
      ))}
    </div>
  );
}

const SECTION_KEY = 'groundwork.sections.v1';
function readSections(): Record<string, boolean> {
  try {
    return JSON.parse(localStorage.getItem(SECTION_KEY) || '{}');
  } catch {
    return {};
  }
}

/**
 * Collapsible inspector section. With an `id`, whether it's open is remembered across sessions; `summary`
 * is shown in the header while it's collapsed so the panel stays short but still informative.
 */
export function Section(p: { title: string; children: React.ReactNode; defaultOpen?: boolean; right?: React.ReactNode; id?: string; summary?: React.ReactNode }) {
  const [open, setOpenState] = useState(() => (p.id && p.id in readSections() ? readSections()[p.id] : (p.defaultOpen ?? true)));
  const setOpen = (v: boolean) => {
    setOpenState(v);
    if (!p.id) return;
    try {
      localStorage.setItem(SECTION_KEY, JSON.stringify({ ...readSections(), [p.id]: v }));
    } catch {
      /* ignore */
    }
  };
  return (
    <div className={cx('section', !open && 'collapsed')}>
      <div className="section-head">
        <button
          type="button"
          className="section-toggle"
          aria-expanded={open}
          onClick={() => setOpen(!open)}
        >
          {open ? <ChevronDown size={14} aria-hidden="true" /> : <ChevronRight size={14} aria-hidden="true" />}
          <span className="section-title-text">{p.title}</span>
          {!open && p.summary ? <span className="section-summary">{p.summary}</span> : <span className="grow" />}
        </button>
        {p.right && <div className="section-actions">{p.right}</div>}
      </div>
      {open && <div className="section-body">{p.children}</div>}
    </div>
  );
}

/** "More options" disclosure inside a section, for settings people rarely change. */
export function More(p: { children: React.ReactNode; label?: string; id: string }) {
  const [open, setOpen] = useState(() => readSections()['more:' + p.id] ?? false);
  return (
    <details
      className="more-opts"
      open={open}
      onToggle={(e) => {
        const next = (e.currentTarget as HTMLDetailsElement).open;
        setOpen(next);
        try {
          localStorage.setItem(SECTION_KEY, JSON.stringify({ ...readSections(), ['more:' + p.id]: next }));
        } catch {
          /* ignore */
        }
      }}
    >
      <summary>{p.label ?? 'More options'}</summary>
      <div className="more-body">{p.children}</div>
    </details>
  );
}

export function Row(p: { label: string; children: React.ReactNode; hint?: string }) {
  return (
    <label className="row" title={p.hint}>
      <span className="row-label">{p.label}</span>
      <span className="row-ctl">{p.children}</span>
    </label>
  );
}

/** Length input: shows formatted units, accepts typed values like 12' 6", 3.5m. */
export function LengthInput(p: { value: number; onChange: (v: number) => void; small?: boolean; min?: number; max?: number; step?: number; disabled?: boolean }) {
  useStore((s) => s.config.units);
  const fmt = (v: number) => (p.small ? fmtSmall(v) : fmtLen(v));
  const [text, setText] = useState(fmt(p.value));
  const [focus, setFocus] = useState(false);
  useEffect(() => {
    if (!focus) setText(fmt(p.value));
  }, [p.value, focus, getUnits()]);
  const commit = () => {
    const v = parseLength(text, getUnits(), p.small ? (getUnits() === 'metric' ? 'cm' : 'in') : undefined);
    if (v !== null && isFinite(v)) {
      let c = v;
      if (p.min !== undefined) c = Math.max(p.min, c);
      if (p.max !== undefined) c = Math.min(p.max, c);
      // Say so when the typed value was out of range, instead of quietly changing it.
      if (Math.abs(c - v) > 1e-9) store.toast(`${c > v ? 'The smallest' : 'The largest'} allowed is ${fmt(c)}, so it was set to that.`, 'info');
      if (Math.abs(c - p.value) > 1e-9) p.onChange(c);
      setText(fmt(c));
    } else setText(fmt(p.value));
  };
  const step = p.step ?? (p.small ? 0.0254 : 0.0762);
  return (
    <input
      className="input tabular-nums"
      disabled={p.disabled}
      value={text}
      onFocus={(e) => {
        setFocus(true);
        e.target.select();
      }}
      onBlur={() => {
        setFocus(false);
        commit();
      }}
      onChange={(e) => setText(e.target.value)}
      onKeyDown={(e) => {
        if (e.key === 'Enter') (e.target as HTMLInputElement).blur();
        if (e.key === 'ArrowUp' || e.key === 'ArrowDown') {
          e.preventDefault();
          let v = p.value + (e.key === 'ArrowUp' ? step : -step) * (e.shiftKey ? 10 : 1);
          if (p.min !== undefined) v = Math.max(p.min, v);
          if (p.max !== undefined) v = Math.min(p.max, v);
          p.onChange(v);
        }
      }}
    />
  );
}

export function NumberInput(p: { value: number; onChange: (v: number) => void; min?: number; max?: number; step?: number; suffix?: string; disabled?: boolean }) {
  const [text, setText] = useState(String(round(p.value)));
  const [focus, setFocus] = useState(false);
  useEffect(() => {
    if (!focus) setText(String(round(p.value)));
  }, [p.value, focus]);
  const commit = () => {
    const v = Number(text);
    if (isFinite(v)) {
      let c = v;
      if (p.min !== undefined) c = Math.max(p.min, c);
      if (p.max !== undefined) c = Math.min(p.max, c);
      p.onChange(c);
      setText(String(round(c)));
    } else setText(String(round(p.value)));
  };
  return (
    <span className="num-wrap">
      <input
        className="input tabular-nums"
        disabled={p.disabled}
        value={text}
        onFocus={(e) => {
          setFocus(true);
          e.target.select();
        }}
        onBlur={() => {
          setFocus(false);
          commit();
        }}
        onChange={(e) => setText(e.target.value)}
        onKeyDown={(e) => {
          if (e.key === 'Enter') (e.target as HTMLInputElement).blur();
          if (e.key === 'ArrowUp' || e.key === 'ArrowDown') {
            e.preventDefault();
            const st = (p.step ?? 1) * (e.shiftKey ? 10 : 1);
            let v = p.value + (e.key === 'ArrowUp' ? st : -st);
            if (p.min !== undefined) v = Math.max(p.min, v);
            if (p.max !== undefined) v = Math.min(p.max, v);
            p.onChange(v);
          }
        }}
      />
      {p.suffix && <span className="suffix">{p.suffix}</span>}
    </span>
  );
}

function round(v: number) {
  return Math.round(v * 1000) / 1000;
}

export function Slider(p: { value: number; onChange: (v: number) => void; min: number; max: number; step?: number; format?: (v: number) => string; onCommit?: () => void }) {
  return (
    <span className="slider">
      <input type="range" min={p.min} max={p.max} step={p.step ?? 0.01} value={p.value} onChange={(e) => p.onChange(Number(e.target.value))} onPointerUp={p.onCommit} />
      <span className="slider-val">{p.format ? p.format(p.value) : round(p.value)}</span>
    </span>
  );
}

export function Toggle(p: { value: boolean; onChange: (v: boolean) => void; label?: string; disabled?: boolean }) {
  const change = () => {
    if (!p.disabled) p.onChange(!p.value);
  };
  return (
    <button
      type="button"
      className={cx('toggle', p.value && 'on', p.disabled && 'disabled')}
      onClick={(e) => {
        e.preventDefault();
        change();
      }}
      role="switch"
      disabled={p.disabled}
      aria-checked={p.value}
    >
      <span className="knob" />
      {p.label && <span className="toggle-label">{p.label}</span>}
    </button>
  );
}

export function Select<T extends string>(p: { value: T; onChange: (v: T) => void; options: { value: T; label: string }[]; label?: string }) {
  return (
    <select className="input" aria-label={p.label} value={p.value} onChange={(e) => p.onChange(e.target.value as T)}>
      {p.options.map((o) => (
        <option key={o.value} value={o.value}>
          {o.label}
        </option>
      ))}
    </select>
  );
}

export function ColorInput(p: { value: string; onChange: (v: string) => void }) {
  return (
    <span className="color-input">
      <input type="color" value={p.value} onChange={(e) => p.onChange(e.target.value)} />
      <span className="tabular-nums">{p.value}</span>
    </span>
  );
}

export function TextInput(p: { value: string; onChange: (v: string) => void; placeholder?: string; multiline?: boolean; autoFocus?: boolean; onEnter?: () => void }) {
  if (p.multiline) return <textarea className="input" rows={3} value={p.value} placeholder={p.placeholder} onChange={(e) => p.onChange(e.target.value)} />;
  return (
    <input
      className="input"
      value={p.value}
      placeholder={p.placeholder}
      autoFocus={p.autoFocus}
      onFocus={p.autoFocus ? (e) => e.currentTarget.select() : undefined}
      onKeyDown={p.onEnter ? (e) => e.key === 'Enter' && p.onEnter!() : undefined}
      onChange={(e) => p.onChange(e.target.value)}
    />
  );
}

export function Segmented<T extends string>(p: {
  value: T;
  onChange: (v: T) => void;
  options: { value: T; label: React.ReactNode; title?: string }[];
  layoutId?: string;
}) {
  const autoId = useId();
  const pillId = p.layoutId ?? `seg-${autoId}`;
  return (
    <span className="segmented" role="group">
      {p.options.map((o) => {
        const isActive = p.value === o.value;
        return (
          <button
            key={o.value}
            type="button"
            title={o.title}
            // Named by its own label: inside a <Row> (a <label>) the first button would otherwise take the whole row's text.
            aria-label={typeof o.label === 'string' ? o.label : o.title}
            aria-pressed={isActive}
            className={cx(isActive && 'active')}
            onClick={(e) => (e.preventDefault(), p.onChange(o.value))}
          >
            {isActive && <SpringPill layoutId={pillId} />}
            {o.label}
          </button>
        );
      })}
    </span>
  );
}

// ------------------------------------------------------------------ material swatches & picker

export function Swatch(p: { id: string; size?: number; tint?: string; title?: string }) {
  const ref = useRef<HTMLCanvasElement>(null);
  const size = p.size ?? 36;
  useEffect(() => {
    const c = ref.current;
    if (!c) return;
    const ctx = c.getContext('2d')!;
    let cancelled = false;
    const draw = () => {
      if (cancelled) return;
      const src = materials.canvasFor(p.id, 128);
      ctx.clearRect(0, 0, size, size);
      if (src) ctx.drawImage(src, 0, 0, size, size);
      else {
        ctx.fillStyle = materials.colorOf(p.id);
        ctx.fillRect(0, 0, size, size);
      }
      if (p.tint) {
        ctx.globalCompositeOperation = 'multiply';
        ctx.fillStyle = p.tint;
        ctx.fillRect(0, 0, size, size);
        ctx.globalCompositeOperation = 'source-over';
      }
    };
    // defer generation so lists render quickly
    const hasIdle = typeof (window as any).requestIdleCallback === 'function';
    const h = hasIdle ? (window as any).requestIdleCallback(draw, { timeout: 400 }) : window.setTimeout(draw, 10);
    return () => {
      cancelled = true;
      if (hasIdle && typeof (window as any).cancelIdleCallback === 'function') (window as any).cancelIdleCallback(h);
      else window.clearTimeout(h);
    };
  }, [p.id, p.tint, size]);
  return <canvas ref={ref} width={size} height={size} className="swatch" title={p.title} style={{ width: size, height: size }} />;
}

export function materialName(id: string): string {
  const custom = store.get().project.customMaterials.find((c) => c.id === id);
  if (custom) return custom.name;
  return MATERIALS.find((m) => m.id === id)?.name ?? id;
}

export function MaterialField(p: { value: MatRef; onChange: (v: MatRef) => void; categories?: MaterialCategory[]; showAdjust?: boolean }) {
  const [open, setOpen] = useState(false);
  const currentRef = useRef<HTMLButtonElement>(null);
  return (
    <div className="mat-field">
      <button
        type="button"
        ref={currentRef}
        className="mat-current"
        aria-haspopup="dialog"
        aria-expanded={open}
        onClick={() => setOpen(!open)}
      >
        <Swatch id={p.value.id} tint={p.value.tint} size={28} />
        <span className="mat-name">{materialName(p.value.id)}</span>
        <ChevronDown size={14} aria-hidden="true" />
      </button>
      {open && (
        <AnchoredMenu anchorRef={currentRef} className="mat-browser-pop" role="dialog" ariaLabel="Choose material" onClose={() => setOpen(false)}>
          <MaterialBrowser
            categories={p.categories}
            selected={p.value.id}
            onPick={(id) => {
              p.onChange({ ...p.value, id });
              setOpen(false);
            }}
            onClose={() => setOpen(false)}
          />
        </AnchoredMenu>
      )}
      {p.showAdjust !== false && (
        <div className="mat-adjust">
          <label className="mat-adjust-item mat-adjust-tint" title="Tint color">
            <span className="mini-label">Tint</span>
            <input type="color" aria-label="Material tint color" value={p.value.tint ?? '#ffffff'} onChange={(e) => p.onChange({ ...p.value, tint: e.target.value === '#ffffff' ? undefined : e.target.value })} />
          </label>
          <label className="mat-adjust-item">
            <span className="mini-label">Rot</span>
            <NumberInput value={p.value.rot ?? 0} step={15} suffix="°" onChange={(v) => p.onChange({ ...p.value, rot: v })} />
          </label>
          <label className="mat-adjust-item">
            <span className="mini-label">Scale</span>
            <NumberInput value={p.value.scale ?? 1} step={0.1} min={0.1} max={10} onChange={(v) => p.onChange({ ...p.value, scale: v })} />
          </label>
        </div>
      )}
    </div>
  );
}

export function MaterialBrowser(p: { categories?: MaterialCategory[]; selected?: string; onPick: (id: string) => void; onClose?: () => void; inline?: boolean }) {
  const [q, setQ] = useState('');
  const [cat, setCat] = useState<string>(p.categories?.[0] ?? '');
  const custom = useStore((s) => s.project.customMaterials);
  const cats = useMemo(() => {
    const all = [...new Set(MATERIALS.map((m) => m.category))];
    return p.categories ? all.filter((c) => p.categories!.includes(c)) : all;
  }, [p.categories]);
  useEffect(() => {
    if (cat && cat !== 'custom' && p.categories && !p.categories.includes(cat as MaterialCategory)) {
      setCat(p.categories[0] ?? '');
    }
  }, [p.categories, cat]);
  const list = useMemo(() => {
    const ql = q.trim().toLowerCase();
    const scoped = p.categories ? MATERIALS.filter((m) => p.categories!.includes(m.category)) : MATERIALS;
    if (ql) return scoped.filter((m) => m.name.toLowerCase().includes(ql) || m.category.includes(ql) || m.tags?.some((t) => t.includes(ql)));
    return cat ? scoped.filter((m) => m.category === cat) : scoped;
  }, [q, cat, p.categories]);
  const shown = cat === 'custom' ? custom.filter((c) => !q.trim() || c.name.toLowerCase().includes(q.trim().toLowerCase())).map((c) => ({ id: c.id, name: c.name })) : list;

  return (
    <div className={cx('mat-browser', p.inline && 'inline')}>
      <div className="mat-browser-head">
        <SearchInput value={q} onChange={setQ} placeholder="Search materials" autoFocus={!p.inline} className="grow" />
        {p.onClose && (
          <IconButton label="Close" onClick={p.onClose}>
            <X size={14} />
          </IconButton>
        )}
      </div>
      <div className="chips">
        <button type="button" className={cx('chip', !cat && 'active')} onClick={() => setCat('')}>
          All
        </button>
        {custom.length > 0 && (
          <button type="button" className={cx('chip', cat === 'custom' && 'active')} onClick={() => setCat('custom')}>
            My Materials
          </button>
        )}
        {cats.map((c) => (
          <button type="button" key={c} className={cx('chip', cat === c && 'active')} onClick={() => setCat(c)}>
            {MATERIAL_CATEGORY_LABELS[c] ?? c}
          </button>
        ))}
      </div>
      <div className="mat-grid">
        {shown.length === 0 ? (
          <div className="empty mat-empty">No materials match &ldquo;{q}&rdquo;.</div>
        ) : (
          shown.map((m) => (
            <button
              type="button"
              key={m.id}
              className={cx('mat-cell', p.selected === m.id && 'selected')}
              onClick={() => p.onPick(m.id)}
              title={m.name}
            >
              <Swatch id={m.id} size={52} />
              <span>{m.name}</span>
            </button>
          ))
        )}
      </div>
    </div>
  );
}

export function Empty(p: { children: React.ReactNode }) {
  return <div className="empty">{p.children}</div>;
}

export function Kbd(p: { children: React.ReactNode }) {
  return <kbd className="kbd">{p.children}</kbd>;
}

export function InfoGrid(p: { items: [string, React.ReactNode][] }) {
  return (
    <div className="info-grid">
      {p.items.map(([k, v]) => (
        <React.Fragment key={k}>
          <span className="info-k">{k}</span>
          <span className="info-v">{v}</span>
        </React.Fragment>
      ))}
    </div>
  );
}
