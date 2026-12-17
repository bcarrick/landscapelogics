// The live view of a running (or finished) Property Capture: a large preview that crossfades to each image as it is
// saved, the overall percent and elapsed time, a stepper for the capture's stages, and a gallery of every image at
// its own shape (never cropped), filterable by group. Clicking a thumbnail pins it in the preview; "Live" goes back
// to following the newest image.

import { useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { Check, Images, LandPlot, MapPin, Orbit, PersonStanding, Radio, Satellite, Sparkles, Timer } from 'lucide-react';
import {
  CAPTURE_STAGES,
  GALLERY_GROUPS,
  countInMessage,
  formatElapsed,
  stageStates,
  type CaptureStageId,
  type GalleryGroup,
} from './captureProgress';

export interface CaptureThumb {
  id: string;
  src: string;
  /** Path inside the capture folder, like 3d-orbit/orbit_yard_d040_tilt60_h090.jpg. */
  file: string;
  title: string;
  group: GalleryGroup;
}

const STAGE_ICON: Record<CaptureStageId, typeof Satellite> = {
  site: LandPlot,
  aerial: Satellite,
  street: PersonStanding,
  orbit: Orbit,
  finish: Sparkles,
};

/** The gallery group each stage fills, for the image count under the stage. */
const STAGE_GROUP: Partial<Record<CaptureStageId, GalleryGroup>> = { aerial: 'aerial', street: 'street', orbit: 'orbit', finish: 'boards' };

export function CaptureProgressView({
  phase,
  address,
  statusMsg,
  done,
  total,
  thumbs,
  stage,
  planned,
  startedAt,
  endedAt,
  lidarStatus,
  children,
}: {
  phase: 'running' | 'finished' | 'cancelled' | 'failed';
  address: string;
  statusMsg: string;
  done: number;
  total: number;
  /** Newest first. */
  thumbs: CaptureThumb[];
  stage: CaptureStageId | null;
  planned: Set<CaptureStageId>;
  startedAt: number | null;
  endedAt: number | null;
  lidarStatus?: string;
  /** Result cards shown under the stepper once the capture ends (address check, capture health, files). */
  children?: ReactNode;
}) {
  const running = phase === 'running';
  const pct = phase === 'finished' ? 100 : Math.min(100, Math.round((done / Math.max(1, total)) * 100));

  // Elapsed time ticks once a second while running.
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    if (!running) return;
    const t = window.setInterval(() => setNow(Date.now()), 1000);
    return () => window.clearInterval(t);
  }, [running]);
  const elapsed = startedAt != null ? (endedAt ?? (running ? now : Date.now())) - startedAt : 0;

  const [filter, setFilter] = useState<GalleryGroup | 'all'>('all');
  const [pinnedId, setPinnedId] = useState<string | null>(null);
  const pinned = pinnedId ? thumbs.find((t) => t.id === pinnedId) : undefined;
  const hero = pinned ?? thumbs[0];

  // Two stacked layers so a new image fades in over the one before it. Updated during render (not in an effect) so
  // the first image shows on the very first paint, also when the window comes back from minimized.
  const [layer, setLayer] = useState<{ prev?: CaptureThumb; cur?: CaptureThumb }>({ cur: hero });
  if (layer.cur?.id !== hero?.id) setLayer({ prev: layer.cur, cur: hero });
  const layers = { prev: layer.cur?.id === hero?.id ? layer.prev : layer.cur, cur: hero };

  const counts = useMemo(() => {
    const c: Record<GalleryGroup, number> = { onsite: 0, aerial: 0, street: 0, orbit: 0, boards: 0, other: 0 };
    for (const t of thumbs) c[t.group]++;
    return c;
  }, [thumbs]);
  const shown = filter === 'all' ? thumbs : thumbs.filter((t) => t.group === filter);
  const states = stageStates(planned, stage, phase);
  const activeCount = countInMessage(statusMsg);
  const heroIndex = hero ? thumbs.length - thumbs.indexOf(hero) : 0;
  const groupLabel = (g: GalleryGroup) => GALLERY_GROUPS.find((x) => x.id === g)?.label ?? '';

  // Keep the newest thumbnail in view while following live.
  const stripRef = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!pinnedId && running) stripRef.current?.scrollTo({ left: 0, top: 0, behavior: 'smooth' });
  }, [thumbs.length, pinnedId, running]);

  return (
    <div className={'cap-run ' + phase}>
      <div className="cap-hero">
        {layers.cur ? (
          <>
            <img className="cap-hero-bg" key={'bg-' + layers.cur.id} src={layers.cur.src} alt="" aria-hidden />
            {layers.prev && <img className="cap-hero-img cap-fade-out" key={layers.prev.id} src={layers.prev.src} alt="" aria-hidden />}
            <img className="cap-hero-img cap-fade" key={layers.cur.id} src={layers.cur.src} alt={layers.cur.title} />
          </>
        ) : (
          <div className="cap-hero-empty">
            <div className="cap-radar" aria-hidden>
              <span />
              <span />
              <span />
              <MapPin size={22} />
            </div>
            <div className="cap-hero-empty-title">{running ? 'Locating the property' : 'No images captured'}</div>
            <div className="cap-hero-empty-sub">{address}</div>
          </div>
        )}
        {running && <div className="cap-scan" aria-hidden />}
        <div className="cap-viewfinder" aria-hidden>
          <i />
          <i />
          <i />
          <i />
        </div>
        <div className="cap-hero-top">
          {running && !pinned && (
            <span className="cap-chip live">
              <span className="cap-dot" /> Live
            </span>
          )}
          {pinned && (
            <button type="button" className="cap-chip action" onClick={() => setPinnedId(null)} title="Follow the newest image again">
              {running ? (
                <>
                  <span className="cap-dot" /> Back to live
                </>
              ) : (
                'Show newest'
              )}
            </button>
          )}
          <span className="grow" />
          {hero && <span className="cap-chip">{groupLabel(hero.group)}</span>}
        </div>
        {hero && (
          <div className="cap-hero-caption">
            <strong>{hero.title}</strong>
            <span>
              Image {heroIndex} of {thumbs.length}
            </span>
          </div>
        )}
      </div>

      <div className="cap-summary">
        <div className="cap-pct" aria-label={`${pct} percent`}>
          {pct}
          <small>%</small>
        </div>
        <div className="cap-summary-text">
          <div className="cap-status" aria-live="polite">
            {statusMsg}
          </div>
          <div className="cap-meta">
            <span>
              <Images size={12} /> {thumbs.length} {thumbs.length === 1 ? 'image' : 'images'}
            </span>
            <span>
              <Timer size={12} /> {formatElapsed(elapsed)}
            </span>
            <span>
              Step {Math.min(done, total)} of {total}
            </span>
          </div>
        </div>
      </div>
      <div className={'cap-bar' + (running ? ' running' : '')} role="progressbar" aria-valuenow={pct} aria-valuemin={0} aria-valuemax={100}>
        <div style={{ width: `${pct}%` }} />
      </div>

      <ol className="cap-stages">
        {CAPTURE_STAGES.map((s) => {
          const state = states[s.id];
          const Icon = STAGE_ICON[s.id];
          const group = STAGE_GROUP[s.id];
          const n = group ? counts[group] : 0;
          const sub =
            state === 'skipped'
              ? s.id === 'street' || s.id === 'orbit'
                ? 'Off or needs sign-in'
                : 'Off'
              : state === 'active' && activeCount
                ? `${activeCount.n} of ${activeCount.of}`
                : n
                  ? `${n} ${n === 1 ? 'image' : 'images'}`
                  : state === 'done'
                    ? 'Done'
                    : s.detail;
          return (
            <li key={s.id} className={'cap-stage ' + state} aria-current={state === 'active' ? 'step' : undefined}>
              <span className="cap-stage-icon">{state === 'done' ? <Check size={14} strokeWidth={3} /> : <Icon size={14} />}</span>
              <span className="cap-stage-text">
                <span className="cap-stage-label">{s.label}</span>
                <span className="cap-stage-sub">{sub}</span>
              </span>
            </li>
          );
        })}
      </ol>

      {lidarStatus && (
        <div className="cap-note">
          <Radio size={13} />
          <span>LiDAR: {lidarStatus}</span>
        </div>
      )}

      {children && <div className="cap-cards">{children}</div>}

      {thumbs.length > 0 && (
        <div className="cap-gallery">
          <div className="cap-filters" role="tablist" aria-label="Captured images">
            <button type="button" role="tab" aria-selected={filter === 'all'} className={filter === 'all' ? 'on' : ''} onClick={() => setFilter('all')}>
              All <b>{thumbs.length}</b>
            </button>
            {GALLERY_GROUPS.filter((g) => counts[g.id] > 0).map((g) => (
              <button
                key={g.id}
                type="button"
                role="tab"
                aria-selected={filter === g.id}
                className={filter === g.id ? 'on' : ''}
                onClick={() => setFilter(g.id)}
              >
                {g.label} <b>{counts[g.id]}</b>
              </button>
            ))}
          </div>
          <div ref={stripRef} className={'cap-strip' + (running ? '' : ' wrap')}>
            {shown.map((t) => (
              <button
                key={t.id}
                type="button"
                className={'cap-thumb' + (hero?.id === t.id ? ' on' : '')}
                title={t.title}
                aria-label={`Show ${t.title}`}
                onClick={() => setPinnedId(t.id === thumbs[0]?.id && running ? null : t.id)}
              >
                <img src={t.src} alt="" loading="lazy" />
              </button>
            ))}
          </div>
        </div>
      )}
    </div>
  );
}
