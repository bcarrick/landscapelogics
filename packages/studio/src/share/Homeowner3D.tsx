// The heavy 3D half of the homeowner proposal. Kept in a lazy chunk so comparison-only devices never load the editor runtime.
import { useEffect, useRef, useState } from 'react';
import { Box, Camera, Eye, Heart, Loader2, Maximize2, Minimize2, Moon, RotateCw, Sun, Sunset } from 'lucide-react';
import { store, useStore } from '../app/store';
import { Viewport3D, setViewport } from '../three/Viewport3D';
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
      {state !== 'ready' && (
        <div className="ho-vp-cover">
          {state === 'loading' ? (
            <>
              <Loader2 className="ho-spin" size={20} /> Loading {p.active.label}…
            </>
          ) : (
            'This design couldn’t be loaded. Reload the page to try again.'
          )}
        </div>
      )}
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
      {viewer && state === 'ready' && !hintDismissed && (
        <div className="ho-hint">
          <RotateCw size={13} /> Drag to spin · scroll or pinch to zoom
        </div>
      )}
    </section>
  );
}

function ViewChips({ viewer }: { viewer: Viewport3D }) {
  const cameras = useStore((s) => s.project.cameras);
  const time = useStore((s) => s.project.env.time);
  const setTime = (value: number) => store.update((d) => void (d.env.time = value), { history: false });
  return (
    <div className="ho-chips">
      <button onClick={() => viewer.frameSite()}>
        <Box size={14} /> Whole yard
      </button>
      <button onClick={() => viewer.frameEyeLevel()}>
        <Eye size={14} /> Eye level
      </button>
      {cameras.slice(0, 6).map((camera) => (
        <button
          key={camera.id}
          onClick={() => {
            if (camera.time !== undefined) setTime(camera.time);
            viewer.animateTo({ position: camera.position, target: camera.target, fov: camera.fov }, 0.8);
          }}
        >
          <Camera size={14} /> {camera.name}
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
