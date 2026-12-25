// Small UI kit used by all panels.
import React, { useEffect, useMemo, useRef, useState } from 'react';
import { ChevronDown, ChevronRight, Search, X } from 'lucide-react';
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

export function Button(p: React.ButtonHTMLAttributes<HTMLButtonElement> & { variant?: 'primary' | 'ghost' | 'danger' | 'default'; small?: boolean; active?: boolean; icon?: React.ReactNode }) {
  const { variant = 'default', small, active, icon, className, children, ...rest } = p;
  return (
    <button {...rest} className={cx('btn', `btn-${variant}`, small && 'btn-sm', active && 'active', className)}>
      {icon}
      {children && <span>{children}</span>}
    </button>
  );
}

export function IconButton(p: React.ButtonHTMLAttributes<HTMLButtonElement> & { active?: boolean; label: string }) {
  const { active, label, className, children, ...rest } = p;
  return (
    <button {...rest} title={label} aria-label={label} className={cx('icon-btn', active && 'active', className)}>
      {children}
    </button>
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
      <div
        className="section-head"
        role="button"
        tabIndex={0}
        aria-expanded={open}
        onClick={() => setOpen(!open)}
        onKeyDown={(e) => (e.key === 'Enter' || e.key === ' ') && (e.preventDefault(), setOpen(!open))}
      >
        {open ? <ChevronDown size={14} /> : <ChevronRight size={14} />}
        <span>{p.title}</span>
        {!open && p.summary ? <span className="section-summary">{p.summary}</span> : <div className="grow" />}
        <div onClick={(e) => e.stopPropagation()}>{p.right}</div>
      </div>
      {open && <div className="section-body">{p.children}</div>}
    </div>
  );
}

/** "More options" disclosure inside a section, for settings people rarely change. */
export function More(p: { children: React.ReactNode; label?: string; id: string }) {
  return (
    <details className="more-opts" open={readSections()['more:' + p.id] ?? false} onToggle={(e) => {
      try {
        localStorage.setItem(SECTION_KEY, JSON.stringify({ ...readSections(), ['more:' + p.id]: (e.currentTarget as HTMLDetailsElement).open }));
      } catch {
        /* ignore */
      }
    }}>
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
      className="input"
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
          const v = p.value + (e.key === 'ArrowUp' ? step : -step) * (e.shiftKey ? 10 : 1);
          p.onChange(p.min !== undefined ? Math.max(p.min, v) : v);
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
        className="input"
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
    <span
      className={cx('toggle', p.value && 'on', p.disabled && 'disabled')}
      onClick={(e) => (e.preventDefault(), change())}
      onKeyDown={(e) => {
        if (e.key === 'Enter' || e.key === ' ') (e.preventDefault(), change());
      }}
      role="switch"
      tabIndex={p.disabled ? -1 : 0}
      aria-checked={p.value}
      aria-disabled={p.disabled || undefined}
    >
      <span className="knob" />
      {p.label && <span className="toggle-label">{p.label}</span>}
    </span>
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
      <span>{p.value}</span>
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

export function Segmented<T extends string>(p: { value: T; onChange: (v: T) => void; options: { value: T; label: React.ReactNode; title?: string }[] }) {
  return (
    <span className="segmented" role="group">
      {p.options.map((o) => (
        <button
          key={o.value}
          title={o.title}
          // Named by its own label: inside a <Row> (a <label>) the first button would otherwise take the whole row's text.
          aria-label={typeof o.label === 'string' ? o.label : o.title}
          aria-pressed={p.value === o.value}
          className={cx(p.value === o.value && 'active')}
          onClick={(e) => (e.preventDefault(), p.onChange(o.value))}
        >
          {o.label}
        </button>
      ))}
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
    const h = (window as any).requestIdleCallback ? (window as any).requestIdleCallback(draw, { timeout: 400 }) : setTimeout(draw, 10);
    return () => {
      cancelled = true;
      if ((window as any).cancelIdleCallback) (window as any).cancelIdleCallback(h);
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
  const currentRef = useRef<HTMLDivElement>(null);
  return (
    <div className="mat-field">
      <div ref={currentRef} className="mat-current" onClick={() => setOpen(!open)}>
        <Swatch id={p.value.id} tint={p.value.tint} size={30} />
        <span className="mat-name">{materialName(p.value.id)}</span>
        <ChevronDown size={14} />
      </div>
      {open && (
        <AnchoredMenu anchorRef={currentRef} className="mat-browser-pop" role="dialog" onClose={() => setOpen(false)}>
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
          <span title="Tint color">
            <input type="color" value={p.value.tint ?? '#ffffff'} onChange={(e) => p.onChange({ ...p.value, tint: e.target.value === '#ffffff' ? undefined : e.target.value })} />
          </span>
          <span className="mini-label">Rotate</span>
          <NumberInput value={p.value.rot ?? 0} step={15} suffix="°" onChange={(v) => p.onChange({ ...p.value, rot: v })} />
          <span className="mini-label">Scale</span>
          <NumberInput value={p.value.scale ?? 1} step={0.1} min={0.1} max={10} onChange={(v) => p.onChange({ ...p.value, scale: v })} />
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
  const list = useMemo(() => {
    const ql = q.toLowerCase();
    let l = MATERIALS.filter((m) => (!p.categories || p.categories.includes(m.category)) && (!cat || m.category === cat || ql));
    if (ql) l = MATERIALS.filter((m) => m.name.toLowerCase().includes(ql) || m.category.includes(ql) || m.tags?.some((t) => t.includes(ql)));
    return l;
  }, [q, cat, p.categories]);
  return (
    <div className={cx('mat-browser', p.inline && 'inline')}>
      <div className="mat-browser-head">
        <Search size={14} />
        <input className="input" autoFocus={!p.inline} placeholder="Search materials" value={q} onChange={(e) => setQ(e.target.value)} />
        {p.onClose && (
          <button className="icon-btn" onClick={p.onClose} aria-label="Close">
            <X size={14} />
          </button>
        )}
      </div>
      <div className="chips">
        <button className={cx('chip', !cat && 'active')} onClick={() => setCat('')}>
          All
        </button>
        {custom.length > 0 && (
          <button className={cx('chip', cat === 'custom' && 'active')} onClick={() => setCat('custom')}>
            My Materials
          </button>
        )}
        {cats.map((c) => (
          <button key={c} className={cx('chip', cat === c && 'active')} onClick={() => setCat(c)}>
            {MATERIAL_CATEGORY_LABELS[c] ?? c}
          </button>
        ))}
      </div>
      <div className="mat-grid">
        {(cat === 'custom' ? custom.map((c) => ({ id: c.id, name: c.name })) : list).map((m) => (
          <div key={m.id} className={cx('mat-cell', p.selected === m.id && 'selected')} onClick={() => p.onPick(m.id)} title={m.name}>
            <Swatch id={m.id} size={52} />
            <span>{m.name}</span>
          </div>
        ))}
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
