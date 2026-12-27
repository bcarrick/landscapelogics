// Phone and tablet project viewer. The design is view-only here (orbit/pinch the 3D, pan/zoom the plan, tap
// to inspect); what people do on a phone is look, present, and fill in text: client details, notes, stage.
// Drawing and moving stay on the desktop editor. `store.viewOnly` makes the plan and 3D refuse edits.
import { useEffect, useMemo, useRef, useState } from 'react';
import { AnimatePresence, motion } from 'motion/react';
import {
  ChevronLeft,
  Box,
  Map as MapIcon,
  Maximize2,
  Phone,
  Mail,
  MapPin,
  Sun,
  Sunset,
  Moon,
  Eye,
  Camera,
  X,
  Check,
  Loader2,
  CloudOff,
} from 'lucide-react';
import { store, useStore } from '../app/store';
import { goHomeFlow, saveNow } from '../app/commands';
import { PlanCanvas } from '../plan/PlanCanvas';
import { Viewport3D, setViewport, viewport } from '../three/Viewport3D';
import { setThumbnailProvider } from '../app/persistence';
import { computeEstimate } from '../data/smartData';
import { fmtArea, fmtLen, fmtMoney } from '../lib/units';
import { pathArea, pathLength } from '../geom/path';
import { isClosedShape } from '../model/transform';
import { TYPE_LABELS } from '../model/defaults';
import { getPlantDef } from '../plants/catalog';
import { getItemDef } from '../items/catalog';
import { PIPELINE_STAGES, defaultProjectCrm, type ProjectStatus } from '../crm/types';
import { fmtTime } from './Editor';
import { SpringPill, ViewTransition, cx } from './kit';
import { setLayoutOverride } from './device';
import { edition } from '@landscapelogics/edition';
import { useFeature } from '../app/featureState';
import type { AnyObject } from '../model/types';

type SheetTab = 'details' | 'views' | 'estimate';

function useLandscapeTablet(): boolean {
  const [land, setLand] = useState(() =>
    typeof window !== 'undefined' && typeof window.matchMedia === 'function'
      ? window.matchMedia('(orientation: landscape) and (min-width: 900px)').matches
      : false,
  );
  useEffect(() => {
    if (typeof window === 'undefined' || typeof window.matchMedia !== 'function') return;
    const mq = window.matchMedia('(orientation: landscape) and (min-width: 900px)');
    const onChange = () => setLand(mq.matches);
    onChange();
    mq.addEventListener('change', onChange);
    return () => mq.removeEventListener('change', onChange);
  }, []);
  return land;
}

export function MobileEditor() {
  const project = useStore((s) => s.project);
  const dirty = useStore((s) => s.dirty);
  const saveState = useStore((s) => s.saveState);
  const selection = useStore((s) => s.selection);
  const estimatesOn = useFeature('estimates');
  const landscape = useLandscapeTablet();
  const [view, setView] = useState<'3d' | 'plan'>('3d');
  const [chosenTab, setTab] = useState<SheetTab>('details');
  const tab: SheetTab = chosenTab === 'estimate' && !estimatesOn ? 'details' : chosenTab;
  const [sheetOpen, setOpen] = useState(false);
  const open = landscape || sheetOpen;
  const planRef = useRef<HTMLCanvasElement>(null);
  const vpHost = useRef<HTMLDivElement>(null);
  const plan = useRef<PlanCanvas | null>(null);
  const framed3d = useRef(false);
  const fittedPlan = useRef(false);
  const skipNextFrame = useRef(false);
  const dragStartY = useRef<number | null>(null);

  useEffect(() => {
    store.set({ tool: 'select', create: null, placing: null, materialBrush: null, walk: null, presentation: false, selection: [] });
    const pc = new PlanCanvas(planRef.current!);
    plan.current = pc;
    const vp = new Viewport3D(vpHost.current!);
    setViewport(vp);
    setThumbnailProvider(async () => (await vp.capture(320, 200)).toDataURL('image/jpeg', 0.75));
    return () => {
      pc.dispose();
      vp.dispose();
      setViewport(null);
    };
  }, []);

  // Resize canvases when view or sheet layout changes without destroying the user's camera angle.
  useEffect(() => {
    viewport?.setVisible(view === '3d');
    requestAnimationFrame(() => {
      plan.current?.resize();
      viewport?.resize();
      if (view === 'plan' && !fittedPlan.current) {
        fittedPlan.current = true;
        plan.current?.fit();
      } else if (view === '3d' && !framed3d.current) {
        framed3d.current = true;
        if (!skipNextFrame.current) viewport?.frameSite();
      }
      skipNextFrame.current = false;
    });
  }, [view, open]);

  const selected = selection.length ? (project.objects.find((o) => o.id === selection[0]) ?? null) : null;
  useEffect(() => {
    if (selected) setOpen(true);
  }, [selected?.id]);

  const pickTab = (t: SheetTab) => {
    if (landscape) {
      setTab(t);
      return;
    }
    if (t === tab) setOpen((v) => !v);
    else {
      setTab(t);
      setOpen(true);
    }
  };

  const tabs: [SheetTab, string][] = estimatesOn
    ? [
        ['details', 'Details'],
        ['views', 'Views'],
        ['estimate', 'Estimate'],
      ]
    : [
        ['details', 'Details'],
        ['views', 'Views'],
      ];

  const busy = dirty || saveState === 'saving';
  return (
    <div className={cx('m-editor', open && 'sheet-open')}>
      <header className="m-top">
        <button type="button" className="m-icon" aria-label="All projects" onClick={goHomeFlow}>
          <ChevronLeft size={22} />
        </button>
        <input
          className="m-title"
          value={project.name}
          aria-label="Project name"
          onChange={(e) => store.update((d) => void (d.name = e.target.value), { history: false })}
        />
        {saveState === 'error' ? (
          <button type="button" className="m-icon m-save error" aria-label="Save failed. Tap to retry" onClick={() => void saveNow()}>
            <CloudOff size={18} />
          </button>
        ) : (
          <span className="m-save" aria-live="polite" title={busy ? 'Saving…' : 'Saved'}>
            {busy ? <Loader2 size={16} className="spin" /> : <Check size={16} />}
          </span>
        )}
      </header>

      <div className="m-stage">
        <div className={cx('m-canvas plan-paper', view !== 'plan' && 'hidden')}>
          <canvas ref={planRef} />
        </div>
        <div ref={vpHost} className={cx('m-canvas', view !== '3d' && 'hidden')} />
        <div className="m-float">
          <div className="m-seg" role="tablist" aria-label="View">
            <button type="button" role="tab" aria-selected={view === '3d'} className={cx(view === '3d' && 'active')} onClick={() => setView('3d')}>
              {view === '3d' && <SpringPill layoutId="mobile-view-pill" />}
              <Box size={15} /> 3D
            </button>
            <button type="button" role="tab" aria-selected={view === 'plan'} className={cx(view === 'plan' && 'active')} onClick={() => setView('plan')}>
              {view === 'plan' && <SpringPill layoutId="mobile-view-pill" />}
              <MapIcon size={15} /> Plan
            </button>
          </div>
          <button
            type="button"
            className="m-icon m-fab"
            aria-label="Show the whole site"
            onClick={() => (view === 'plan' ? plan.current?.fit() : viewport?.frameSite())}
          >
            <Maximize2 size={17} />
          </button>
        </div>
        <div key={view} className="m-hint">{view === '3d' ? 'Drag to orbit · pinch to zoom · tap to inspect' : 'Drag to move · pinch to zoom · tap to inspect'}</div>
      </div>

      <section className="m-sheet" aria-label="Project panel">
        {!landscape && (
          <button
            type="button"
            className="m-handle"
            aria-label={open ? 'Collapse panel' : 'Expand panel'}
            onClick={() => setOpen((v) => !v)}
            onPointerDown={(e) => {
              dragStartY.current = e.clientY;
            }}
            onPointerUp={(e) => {
              if (dragStartY.current === null) return;
              const dy = e.clientY - dragStartY.current;
              dragStartY.current = null;
              if (dy < -24) setOpen(true);
              else if (dy > 24) setOpen(false);
            }}
          >
            <span />
          </button>
        )}
        {selected && <SelectedCard o={selected} />}
        <nav className="m-tabs" role="tablist">
          {tabs.map(([id, label]) => {
            const active = tab === id && open;
            return (
              <button type="button" key={id} role="tab" aria-selected={active} className={cx(tab === id && 'active')} onClick={() => pickTab(id)}>
                {active && <SpringPill layoutId="mobile-sheet-tab-pill" variant="soft" className="m-sheet-tab-pill" />}
                {label}
              </button>
            );
          })}
        </nav>
        <AnimatePresence initial={false}>
          {open && (
            <motion.div
              key="m-sheet-body"
              className="m-sheet-body"
              initial={landscape ? false : { opacity: 0, height: 0 }}
              animate={{ opacity: 1, height: 'auto' }}
              exit={landscape ? undefined : { opacity: 0, height: 0 }}
              transition={{ duration: 0.26, ease: [0.32, 0.72, 0, 1] }}
            >
              <ViewTransition viewKey={tab}>
                {tab === 'details' && <DetailsTab />}
                {tab === 'views' && (
                  <ViewsTab
                    onPick={() => {
                      skipNextFrame.current = true;
                      setView('3d');
                    }}
                  />
                )}
                {tab === 'estimate' && <EstimateTab />}
              </ViewTransition>
            </motion.div>
          )}
        </AnimatePresence>
      </section>
    </div>
  );
}

function SelectedCard({ o }: { o: AnyObject }) {
  const pts = (o as { points?: { x: number; y: number }[] }).points;
  const kind = (o as { kind?: string }).kind;
  const closed = isClosedShape(o);
  const area = closed && pts && pts.length > 2 ? pathArea(pts as never, ((o as { holes?: never[] }).holes ?? []) as never) : 0;
  const len = !closed && pts && pts.length >= 2 ? pathLength(pts as never, false) : 0;
  const plantDef = o.type === 'plant' ? getPlantDef((o as { species: string }).species) : undefined;
  const catalogName = plantDef?.common ?? (o.type === 'item' ? getItemDef((o as { item: string }).item)?.name : undefined);
  const name = (o as { name?: string }).name || catalogName;
  const label = TYPE_LABELS[o.type] ?? o.type;
  const extra = area > 0.5 ? ` · ${fmtArea(area)}` : len > 0.1 ? ` · ${fmtLen(len)}` : plantDef?.botanical ? ` · ${plantDef.botanical}` : '';
  return (
    <div className="m-selected">
      <div>
        <b>{name || (kind ? kind[0].toUpperCase() + kind.slice(1) : label)}</b>
        <span>
          {label}
          {extra}
        </span>
      </div>
      <button type="button" className="m-icon" aria-label="Clear selection" onClick={() => store.set({ selection: [], sub: null })}>
        <X size={17} />
      </button>
    </div>
  );
}

function Field(p: { label: string; value: string; onChange: (v: string) => void; type?: string; multiline?: boolean; action?: React.ReactNode; placeholder?: string; autoComplete?: string }) {
  return (
    <label className="m-field">
      <span>{p.label}</span>
      <div className="m-field-row">
        {p.multiline ? (
          <textarea rows={4} value={p.value} placeholder={p.placeholder} onChange={(e) => p.onChange(e.target.value)} />
        ) : (
          <input type={p.type ?? 'text'} value={p.value} placeholder={p.placeholder} autoComplete={p.autoComplete} onChange={(e) => p.onChange(e.target.value)} />
        )}
        {p.action}
      </div>
    </label>
  );
}

function DetailsTab() {
  const info = useStore((s) => s.project.info);
  const status = useStore((s) => s.project.crm?.status ?? 'designing');
  const set = (k: keyof typeof info, v: string) => store.update((d) => void ((d.info as Record<string, string>)[k] = v), { history: false });
  const phone = info.clientPhone?.trim();
  const email = info.clientEmail?.trim();
  const addr = info.address?.trim();
  return (
    <div className="m-form">
      <Field label="Client" value={info.client ?? ''} onChange={(v) => set('client', v)} autoComplete="name" />
      <Field
        label="Phone"
        type="tel"
        value={info.clientPhone ?? ''}
        onChange={(v) => set('clientPhone', v)}
        autoComplete="tel"
        action={phone ? <a className="m-act" href={`tel:${phone}`} aria-label="Call"><Phone size={17} /></a> : null}
      />
      <Field
        label="Email"
        type="email"
        value={info.clientEmail ?? ''}
        onChange={(v) => set('clientEmail', v)}
        autoComplete="email"
        action={email ? <a className="m-act" href={`mailto:${email}`} aria-label="Email"><Mail size={17} /></a> : null}
      />
      <Field
        label="Address"
        value={info.address ?? ''}
        onChange={(v) => set('address', v)}
        autoComplete="street-address"
        action={
          addr ? (
            <a className="m-act" href={`https://maps.google.com/?q=${encodeURIComponent(addr)}`} target="_blank" rel="noreferrer" aria-label="Open in Maps">
              <MapPin size={17} />
            </a>
          ) : null
        }
      />
      <label className="m-field">
        <span>Stage</span>
        <select
          value={status}
          onChange={(e) =>
            store.update(
              (d) => void (d.crm = { ...defaultProjectCrm(d.id), ...(d.crm ?? {}), status: e.target.value as ProjectStatus }),
              { history: false },
            )
          }
        >
          {PIPELINE_STAGES.map((s) => (
            <option key={s.id} value={s.id}>
              {s.label}
            </option>
          ))}
        </select>
      </label>
      <Field label="Notes" multiline value={info.notes ?? ''} onChange={(v) => set('notes', v)} placeholder="Site visit notes, client wishes, measurements…" />
      {edition.FieldSummariesList && (
        <>
          <div className="m-group-label">Reviewed field summaries</div>
          <edition.FieldSummariesList variant="mobile" />
        </>
      )}
      <p className="m-note">
        Everything here saves automatically (field summaries are read-only). Drawing and moving things is done in the full editor, best with a mouse:{' '}
        <button className="link-btn" onClick={() => setLayoutOverride('desktop')}>
          open the full editor
        </button>
        .
      </p>
    </div>
  );
}

function ViewsTab({ onPick }: { onPick: () => void }) {
  const cameras = useStore((s) => s.project.cameras);
  const time = useStore((s) => s.project.env.time);
  const setTime = (t: number) => store.update((d) => void (d.env.time = t), { history: false });
  return (
    <div className="m-form">
      <div className="m-group-label">Look from</div>
      <div className="m-chips">
        <button
          onClick={() => {
            onPick();
            viewport?.frameSite();
          }}
        >
          <Box size={15} /> Whole site
        </button>
        <button
          onClick={() => {
            onPick();
            viewport?.frameEyeLevel();
          }}
        >
          <Eye size={15} /> Eye level
        </button>
        {cameras.map((c) => (
          <button
            key={c.id}
            onClick={() => {
              onPick();
              if (c.time !== undefined) setTime(c.time);
              viewport?.animateTo({ position: c.position, target: c.target, fov: c.fov }, 0.8);
            }}
          >
            <Camera size={15} /> {c.name}
          </button>
        ))}
      </div>
      <div className="m-group-label">Time of day · {fmtTime(time)}</div>
      <div className="m-chips">
        <button className={cx(time >= 7 && time < 17.5 && 'active')} onClick={() => setTime(13)}>
          <Sun size={15} /> Day
        </button>
        <button className={cx(time >= 17.5 && time < 20.5 && 'active')} onClick={() => setTime(19.6)}>
          <Sunset size={15} /> Dusk
        </button>
        <button className={cx((time >= 20.5 || time < 7) && 'active')} onClick={() => setTime(22)}>
          <Moon size={15} /> Night
        </button>
      </div>
      <input
        className="m-range"
        type="range"
        min={5}
        max={23.5}
        step={0.25}
        value={time}
        aria-label="Time of day"
        onChange={(e) => setTime(Number(e.target.value))}
      />
    </div>
  );
}

const CATEGORY_LABELS: Record<string, string> = { Plant: 'Plants', Light: 'Lighting', Wall: 'Walls', Stairs: 'Steps', Planter: 'Planters', Fence: 'Fencing' };

function EstimateTab() {
  const project = useStore((s) => s.project);
  const lines = useMemo(() => {
    try {
      return computeEstimate(project, store.site());
    } catch {
      return [];
    }
  }, [project]);
  const total = lines.reduce((s, l) => s + l.total, 0);
  const byCat = useMemo(() => {
    const m = new Map<string, number>();
    for (const l of lines) m.set(l.category, (m.get(l.category) ?? 0) + l.total);
    return [...m.entries()].filter(([, v]) => v > 0).sort((a, b) => b[1] - a[1]);
  }, [lines]);
  return (
    <div className="m-form">
      <div className="m-total">
        <span>Estimated installed cost</span>
        <b>{fmtMoney(total)}</b>
      </div>
      {byCat.length === 0 ? (
        <p className="m-note">Nothing to estimate yet. Add hardscape, plants and structures on a computer.</p>
      ) : (
        <ul className="m-lines">
          {byCat.map(([cat, v]) => (
            <li key={cat}>
              <span>{CATEGORY_LABELS[cat] ?? cat}</span>
              <b>{fmtMoney(v)}</b>
            </li>
          ))}
        </ul>
      )}
      <p className="m-note">A rough guide from current quantities. Edit prices and line items in Data on a computer.</p>
    </div>
  );
}
