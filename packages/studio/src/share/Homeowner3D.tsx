// The heavy 3D half of the homeowner proposal. Kept in a lazy chunk so comparison-only devices never load the editor runtime.
import { useEffect, useRef, useState } from 'react';
import { AnimatePresence, motion } from 'motion/react';
import { Box, Camera, Eye, Heart, Loader2, Maximize2, Minimize2, Moon, RotateCw, Sun, Sunset } from 'lucide-react';
import { store, useStore } from '../app/store';
import { Viewport3D, setViewport } from '../three/Viewport3D';
import { EASE_OUT_BEZIER, SPRING_PILL } from '../ui/kit';
import { loadShareDesign } from './shareCloud';
import type { ShareOption } from './shareModel';

export function Homeowner3D(p: {
  shareId: string;
  options: ShareOption[];
  active: ShareOption;
  favorite: boolean;
  onUnavailable: () => void;
}) {
  const stageRef = useRef<HTMLElement>(null);
  const host = useRef<HTMLDivElement>(null);
  const onUnavailable = useRef(p.onUnavailable);
  onUnavailable.current = p.onUnavailable;
  const [state, setState] = useState<'loading' | 'ready' | 'error'>('loading');
  const [viewer, setViewer] = useState<Viewport3D | null>(null);
  const [hintDismissed, setHintDismissed] = useState(false);
  const [isFullscreen, setIsFullscreen] = useState(false);

  // Create a single persistent WebGL viewport for the whole session so switching options never tears down the GPU context.
  useEffect(() => {
    store.set({ viewOnly: true, tool: 'select', presentation: false, walk: null });
    const el = host.current;
    if (!el) return;
    let vp: Viewport3D;
    try {
      vp = new Viewport3D(el);
      setViewport(vp);
      setViewer(vp);
    } catch {
      onUnavailable.current();
      return;
    }
    return () => {
      vp.dispose();
      setViewport(null);
      setViewer(null);
    };
  }, []);

  useEffect(() => {
    const onFs = () => setIsFullscreen(document.fullscreenElement === stageRef.current);
    document.addEventListener('fullscreenchange', onFs);
    return () => document.removeEventListener('fullscreenchange', onFs);
  }, []);

  useEffect(() => {
    let live = true;
    setState('loading');
    loadShareDesign(p.shareId, p.active)
      .then((project) => {
        if (!live) return;
        store.loadProject(project);
        store.set({ viewOnly: true, selection: [] });
        setState('ready');
      })
      .catch(() => live && setState('error'));
    return () => {
      live = false;
    };
  }, [p.shareId, p.active.id, p.active.version]);

  useEffect(() => {
    if (state !== 'ready') return;
    for (const option of p.options) {
      if (option.id !== p.active.id) void loadShareDesign(p.shareId, option).catch(() => undefined);
    }
  }, [state, p.shareId, p.options, p.active.id]);

  const toggleFullscreen = () => {
    const el = stageRef.current;
    if (!el) return;
    if (document.fullscreenElement === el) {
      void document.exitFullscreen?.();
    } else {
      void el.requestFullscreen?.();
    }
  };

  const canFullscreen = typeof document !== 'undefined' && !!document.fullscreenEnabled;

  return (
    <section ref={stageRef} className="ho-stage" aria-label="3D view">
      <div className="ho-vp" ref={host} onPointerDown={() => !hintDismissed && setHintDismissed(true)} />
      <AnimatePresence>
        {state !== 'ready' && (
          <motion.div
            key="ho-cover"
            className="ho-vp-cover"
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
            transition={{ duration: 0.18, ease: EASE_OUT_BEZIER }}
          >
            {state === 'loading' ? (
              <>
                <Loader2 className="ho-spin" size={20} /> Loading {p.active.label}…
              </>
            ) : (
              'This design couldn’t be loaded. Reload the page to try again.'
            )}
          </motion.div>
        )}
      </AnimatePresence>
      <div className="ho-vp-title">
        {p.active.label}
        {p.favorite && <Heart size={14} fill="currentColor" />}
      </div>
      {canFullscreen && viewer && (
        <button
          type="button"
          className="ho-fs-btn"
          aria-label={isFullscreen ? 'Exit full screen' : 'Full screen 3D view'}
          title={isFullscreen ? 'Exit full screen' : 'Full screen'}
          onClick={toggleFullscreen}
        >
          {isFullscreen ? <Minimize2 size={15} /> : <Maximize2 size={15} />}
        </button>
      )}
      {viewer && state === 'ready' && <ViewChips viewer={viewer} />}
      <AnimatePresence>
        {viewer && state === 'ready' && !hintDismissed && (
          <motion.div
            key="ho-hint"
            className="ho-hint"
            initial={{ opacity: 0, y: 4 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0, y: 4 }}
            transition={{ duration: 0.18, ease: EASE_OUT_BEZIER }}
          >
            <RotateCw size={13} /> Drag to spin · scroll or pinch to zoom
          </motion.div>
        )}
      </AnimatePresence>
    </section>
  );
}

const TIME_PRESETS = [
  { id: 'day', label: 'Daytime', value: 13, icon: Sun, match: (t: number) => t >= 7 && t < 17.5 },
  { id: 'dusk', label: 'Dusk', value: 19.6, icon: Sunset, match: (t: number) => t >= 17.5 && t < 20.5 },
  { id: 'night', label: 'Night', value: 22, icon: Moon, match: (t: number) => t >= 20.5 || t < 7 },
] as const;

function ViewChips({ viewer }: { viewer: Viewport3D }) {
  const cameras = useStore((s) => s.project.cameras);
  const time = useStore((s) => s.project.env.time);
  const setTime = (value: number) => store.update((d) => void (d.env.time = value), { history: false });
  return (
    <div className="ho-chips">
      <button type="button" onClick={() => viewer.frameSite()}>
        <Box size={14} /> Whole yard
      </button>
      <button type="button" onClick={() => viewer.frameEyeLevel()}>
        <Eye size={14} /> Eye level
      </button>
      {cameras.slice(0, 6).map((camera) => (
        <button
          key={camera.id}
          type="button"
          onClick={() => {
            if (camera.time !== undefined) setTime(camera.time);
            viewer.animateTo({ position: camera.position, target: camera.target, fov: camera.fov }, 0.8);
          }}
        >
          <Camera size={14} /> {camera.name}
        </button>
      ))}
      <div className="ho-time-group" role="group" aria-label="Time of day">
        {TIME_PRESETS.map((preset) => {
          const active = preset.match(time);
          const Icon = preset.icon;
          return (
            <button
              key={preset.id}
              type="button"
              className={'ho-time-btn' + (active ? ' on' : '')}
              onClick={() => setTime(preset.value)}
              aria-label={preset.label}
              aria-pressed={active}
              title={preset.label}
            >
              {active && <motion.span layoutId="ho-time-pill" className="ho-time-pill" transition={SPRING_PILL} aria-hidden="true" />}
              <Icon size={14} />
            </button>
          );
        })}
      </div>
    </div>
  );
}
