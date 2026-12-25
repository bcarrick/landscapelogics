// The heavy 3D half of the homeowner proposal. Kept in a lazy chunk so comparison-only devices never load the editor runtime.
import { useEffect, useRef, useState } from 'react';
import { Box, Camera, Eye, Heart, Loader2, Moon, RotateCw, Sun, Sunset } from 'lucide-react';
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
  const host = useRef<HTMLDivElement>(null);
  const onUnavailable = useRef(p.onUnavailable);
  onUnavailable.current = p.onUnavailable;
  const [state, setState] = useState<'loading' | 'ready' | 'error'>('loading');
  const [viewer, setViewer] = useState<Viewport3D | null>(null);

  useEffect(() => {
    store.set({ viewOnly: true, tool: 'select', presentation: false, walk: null });
  }, []);

  useEffect(() => {
    let live = true;
    setViewer(null);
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
    if (state !== 'ready' || !host.current) return;
    let vp: Viewport3D;
    try {
      vp = new Viewport3D(host.current);
      setViewport(vp);
      setViewer(vp);
    } catch {
      onUnavailable.current();
      return;
    }
    return () => {
      vp.dispose();
      setViewport(null);
    };
  }, [state]);

  useEffect(() => {
    if (state !== 'ready') return;
    for (const option of p.options) {
      if (option.id !== p.active.id) void loadShareDesign(p.shareId, option).catch(() => undefined);
    }
  }, [state, p.shareId, p.options, p.active.id]);

  return (
    <section className="ho-stage" aria-label="3D view">
      <div className="ho-vp" ref={host} />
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
      {viewer && <ViewChips viewer={viewer} />}
      {viewer && (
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
