// Presentation stage panel: photo mode, video storyboard, presentation mode, AR/VR.
import { useEffect, useRef, useState } from 'react';
import { Camera, Plus, Play, Square, Film, Music, Download, X, Pin, Glasses, Smartphone, Box, Presentation, Compass, Image as ImageIcon, Trash2, FileText, Mail } from 'lucide-react';
import { launchEmailProposal } from '../crm/exports';
import { store, useStore } from '../app/store';
import { viewport } from '../three/Viewport3D';
import { uid } from '../lib/random';
import { Section, Row, Button, Select, Segmented, TextInput, NumberInput, ColorInput, Slider, ViewTransition, cx } from '../ui/kit';
import { EFFECTS, applyEffect, drawCaption, type PhotoEffect, type Caption } from './effects';
import { previewStoryboard, stopPreview, renderVideo, totalDuration, RES } from './video';
import { addMedia, downloadBlob, safeName, pickFile, readFileAsDataURL } from '../app/persistence';
import { exportGLB, exportOBJ, exportUSDZ, startXR, xrSupported } from './xr';
import { exportForBlender } from './blenderExport';
import { fmtTime } from '../ui/Editor';
import type { PhotoDesignLayer, VideoKey } from '../model/types';
import { PLANTS } from '../plants/catalog';
import { ITEMS } from '../items/catalog';
import { thumbs } from '../three/thumbs';

const PHOTO_RES: Record<string, [number, number]> = { '1080p': [1920, 1080], '2K': [2560, 1440], '4K': [3840, 2160], '8K': [7680, 4320] };

async function thumbOf(): Promise<string | undefined> {
  if (!viewport) return undefined;
  const c = await viewport.capture(240, 135);
  return c.toDataURL('image/jpeg', 0.7);
}

export function PresentationPanel() {
  const [tab, setTab] = useState<'photo' | 'video' | 'photo-design' | 'present'>('photo');
  useEffect(() => {
    if (store.get().view === '2d') store.set({ view: '3d' });
  }, []);
  return (
    <div>
      <div className="panel-sub">Save camera views, capture photos & 360° panoramas, design over client photos, and build video tours.</div>
      <div style={{ padding: '0 14px 10px' }}>
        <Segmented
          layoutId="present-tabs-pill"
          value={tab}
          onChange={setTab}
          options={[
            { value: 'photo', label: 'Photos' },
            { value: 'video', label: 'Video' },
            { value: 'photo-design', label: 'Photo Design' },
            { value: 'present', label: 'Present & AR' },
          ]}
        />
      </div>
      <ViewTransition viewKey={tab}>
        {tab === 'photo' && <PhotoMode />}
        {tab === 'video' && <VideoMode />}
        {tab === 'photo-design' && <PhotoDesignMode />}
        {tab === 'present' && <PresentMode />}
      </ViewTransition>
    </div>
  );
}

function Locations() {
  const cams = useStore((s) => s.project.cameras);
  const [active, setActive] = useState<string | null>(null);
  return (
    <Section title={`Saved locations (${cams.length})`}>
      <div className="loc-strip" style={{ flexWrap: 'wrap' }}>
        {cams.map((c, i) => (
          <div
            key={c.id}
            className={cx('loc-thumb', active === c.id && 'active')}
            title={c.name}
            onClick={() => {
              setActive(c.id);
              viewport?.animateTo({ position: c.position, target: c.target, fov: c.fov }, 1);
              store.update(
                (p) => {
                  if (c.time !== undefined) p.env.time = c.time;
                  if (c.sunDate !== undefined) p.env.date = c.sunDate;
                  if (c.realSun !== undefined) p.env.realSun = c.realSun;
                },
                { history: false },
              );
            }}
          >
            {c.thumb ? <img src={c.thumb} /> : <div style={{ height: 58 }} />}
            <span>
              {i + 1}. {c.name}
            </span>
            <button className="x" onClick={(e) => (e.stopPropagation(), store.update((p) => void p.cameras.splice(i, 1)))} aria-label="Delete">
              <X size={11} />
            </button>
          </div>
        ))}
      </div>
      <div className="btn-row">
        <Button
          small
          icon={<Plus size={14} />}
          onClick={async () => {
            if (!viewport) return;
            const cam = viewport.getCamera();
            const thumb = await thumbOf();
            store.update((p) => void p.cameras.push({ id: uid('cam'), name: `View ${p.cameras.length + 1}`, ...cam, time: p.env.time, sunDate: p.env.date, realSun: p.env.realSun, thumb }));
          }}
        >
          Save current view
        </Button>
        {active && (
          <Button
            small
            icon={<Pin size={14} />}
            onClick={async () => {
              if (!viewport) return;
              const cam = viewport.getCamera();
              const thumb = await thumbOf();
              store.update((p) => {
                const c = p.cameras.find((x) => x.id === active);
                if (c) Object.assign(c, cam, { thumb, time: p.env.time, sunDate: p.env.date, realSun: p.env.realSun });
              });
            }}
          >
            Update selected
          </Button>
        )}
      </div>
    </Section>
  );
}

function PhotoMode() {
  const [res, setRes] = useState('4K');
  const [fmt, setFmt] = useState<'png' | 'jpg'>('jpg');
  const [effect, setEffect] = useState<PhotoEffect>('none');
  const [cap, setCap] = useState<Caption>({ text: '', position: 'bottom', color: '#ffffff', size: 0.045 });
  const [busy, setBusy] = useState(false);
  const name = useStore((s) => s.project.name);
  const capture = async () => {
    if (!viewport) return;
    setBusy(true);
    try {
      const [w, h] = PHOTO_RES[res];
      let c = await viewport.capture(w, h);
      c = applyEffect(c, effect);
      drawCaption(c, cap);
      const blob = await new Promise<Blob>((r) => c.toBlob((b) => r(b!), fmt === 'png' ? 'image/png' : 'image/jpeg', 0.93));
      const fname = `${safeName(name)}-${Date.now().toString(36)}.${fmt}`;
      await addMedia('photo', blob, fname, { w, h });
      downloadBlob(blob, fname);
      store.toast(`Saved ${res} photo to the media viewer`, 'success');
    } catch (e) {
      store.toast('Capture failed: ' + (e as Error).message, 'error');
    }
    setBusy(false);
  };
  const capture360 = async () => {
    if (!viewport) return;
    setBusy(true);
    try {
      const c = await viewport.capturePanorama(4096, 2048);
      const blob = await new Promise<Blob>((r) => c.toBlob((b) => r(b!), 'image/jpeg', 0.93));
      const fname = `${safeName(name)}-360-${Date.now().toString(36)}.jpg`;
      await addMedia('photo', blob, fname, { w: 4096, h: 2048 });
      downloadBlob(blob, fname);
      store.toast('Saved 360° equirectangular panorama JPEG', 'success');
    } catch (e) {
      store.toast('360° panorama failed: ' + (e as Error).message, 'error');
    }
    setBusy(false);
  };
  return (
    <>
      <Locations />
      <Section title="Capture photo">
        <Row label="Resolution">
          <Segmented value={res} onChange={setRes} options={Object.keys(PHOTO_RES).map((k) => ({ value: k, label: k }))} />
        </Row>
        <Row label="Format">
          <Segmented value={fmt} onChange={setFmt} options={[{ value: 'jpg', label: 'JPG' }, { value: 'png', label: 'PNG' }]} />
        </Row>
        <Row label="Effect">
          <Select value={effect} onChange={setEffect} options={EFFECTS.map((e) => ({ value: e.id, label: e.label }))} />
        </Row>
        <Row label="Caption">
          <TextInput value={cap.text} placeholder="Optional text on the photo" onChange={(v) => setCap({ ...cap, text: v })} />
        </Row>
        {cap.text && (
          <>
            <Row label="Caption position">
              <Segmented value={cap.position} onChange={(v) => setCap({ ...cap, position: v })} options={[{ value: 'top', label: 'Top' }, { value: 'bottom', label: 'Bottom' }]} />
            </Row>
            <Row label="Caption color">
              <ColorInput value={cap.color} onChange={(v) => setCap({ ...cap, color: v })} />
            </Row>
            <Row label="Caption size">
              <Slider value={cap.size} min={0.02} max={0.1} step={0.005} onChange={(v) => setCap({ ...cap, size: v })} />
            </Row>
          </>
        )}
        <div className="btn-row">
          <Button variant="primary" icon={<Camera size={14} />} disabled={busy} onClick={capture}>
            {busy ? 'Rendering…' : 'Capture photo'}
          </Button>
          <Button small icon={<Compass size={14} />} disabled={busy} onClick={capture360}>
            360° Panorama
          </Button>
        </div>
        <Button small onClick={() => store.set({ dialog: { kind: 'media' } })}>
          Open media viewer
        </Button>
      </Section>
    </>
  );
}

function PhotoDesignMode() {
  const name = useStore((s) => s.project.name);
  const pd = useStore((s) => s.project.photoDesign) ?? { layers: [] };
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [kind, setKind] = useState<'plant' | 'item'>('plant');
  const [refId, setRefId] = useState(PLANTS[0]?.id ?? '');
  const canvasRef = useRef<HTMLCanvasElement>(null);

  const upPD = (fn: (d: { background?: string; backgroundName?: string; layers: PhotoDesignLayer[] }) => void) =>
    store.update((p) => {
      if (!p.photoDesign) p.photoDesign = { layers: [] };
      fn(p.photoDesign);
    });

  const renderComposite = async (target: HTMLCanvasElement, exportSize = false) => {
    const ctx = target.getContext('2d')!;
    const bgImg = pd.background
      ? await new Promise<HTMLImageElement>((res, rej) => {
          const im = new Image();
          im.onload = () => res(im);
          im.onerror = rej;
          im.src = pd.background!;
        }).catch(() => null)
      : null;
    const w = exportSize && bgImg ? bgImg.naturalWidth : 640;
    const h = exportSize && bgImg ? bgImg.naturalHeight : bgImg ? Math.round((640 * bgImg.naturalHeight) / bgImg.naturalWidth) : 380;
    target.width = w;
    target.height = h;
    ctx.clearRect(0, 0, w, h);
    if (bgImg) {
      ctx.drawImage(bgImg, 0, 0, w, h);
    } else {
      ctx.fillStyle = '#e9ecef';
      ctx.fillRect(0, 0, w, h);
      ctx.fillStyle = '#6c757d';
      ctx.font = '14px system-ui, sans-serif';
      ctx.textAlign = 'center';
      ctx.fillText('Load a client yard photo to start layering plants & objects', w / 2, h / 2);
    }
    for (const layer of pd.layers) {
      let src: HTMLImageElement | HTMLCanvasElement | null = null;
      if (layer.image) {
        src = await new Promise<HTMLImageElement>((res, rej) => {
          const im = new Image();
          im.onload = () => res(im);
          im.onerror = rej;
          im.src = layer.image!;
        }).catch(() => null);
      } else if (layer.refId && (layer.kind === 'plant' || layer.kind === 'item')) {
        src = thumbs.get(layer.kind, layer.refId, 'persp', 256);
      }
      if (!src) continue;
      const lw = w * layer.scale;
      const aspect = 'naturalHeight' in src ? src.naturalHeight / (src.naturalWidth || 1) : src.height / (src.width || 1);
      const lh = lw * aspect;
      ctx.save();
      ctx.globalAlpha = layer.opacity ?? 1;
      ctx.translate(layer.x * w, layer.y * h);
      if (layer.flipX) ctx.scale(-1, 1);
      ctx.drawImage(src, -lw / 2, -lh / 2, lw, lh);
      ctx.restore();
    }
  };

  useEffect(() => {
    if (canvasRef.current) void renderComposite(canvasRef.current, false);
  }, [pd.background, pd.layers]);

  const sel = pd.layers.find((l) => l.id === selectedId) ?? null;

  return (
    <Section title="Photo-based design">
      <div className="btn-row">
        <Button
          small
          icon={<ImageIcon size={14} />}
          onClick={async () => {
            const f = await pickFile('image/*');
            if (!f) return;
            const url = await readFileAsDataURL(f);
            upPD((d) => {
              d.background = url;
              d.backgroundName = f.name;
            });
          }}
        >
          {pd.background ? 'Change photo…' : 'Load yard photo…'}
        </Button>
        <Button
          small
          icon={<Download size={14} />}
          disabled={!pd.background}
          onClick={async () => {
            const out = document.createElement('canvas');
            await renderComposite(out, true);
            const blob = await new Promise<Blob>((r) => out.toBlob((b) => r(b!), 'image/png'));
            downloadBlob(blob, `${safeName(name)}-photo-design.png`);
          }}
        >
          Export PNG
        </Button>
      </div>
      <canvas ref={canvasRef} style={{ width: '100%', borderRadius: 6, border: '1px solid var(--border)', marginTop: 8 }} />
      <Row label="Add cutout">
        <Segmented
          value={kind}
          onChange={(v) => {
            setKind(v);
            setRefId(v === 'plant' ? PLANTS[0]?.id ?? '' : ITEMS[0]?.id ?? '');
          }}
          options={[
            { value: 'plant', label: 'Plant' },
            { value: 'item', label: 'Object' },
          ]}
        />
      </Row>
      <Row label={kind === 'plant' ? 'Species' : 'Item'}>
        <Select
          value={refId}
          onChange={setRefId}
          options={kind === 'plant' ? PLANTS.slice(0, 120).map((p) => ({ value: p.id, label: p.common })) : ITEMS.slice(0, 120).map((i) => ({ value: i.id, label: i.name }))}
        />
      </Row>
      <Button
        small
        icon={<Plus size={14} />}
        onClick={() => {
          const label = kind === 'plant' ? PLANTS.find((p) => p.id === refId)?.common ?? refId : ITEMS.find((i) => i.id === refId)?.name ?? refId;
          const id = uid('pd');
          upPD((d) => void d.layers.push({ id, kind, refId, label, x: 0.5, y: 0.6, scale: 0.22, opacity: 1 }));
          setSelectedId(id);
        }}
      >
        Add layer
      </Button>
      {pd.layers.length > 0 && (
        <div style={{ display: 'flex', flexDirection: 'column', gap: 4, marginTop: 8 }}>
          {pd.layers.map((l) => (
            <div
              key={l.id}
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: 6,
                padding: '3px 6px',
                borderRadius: 4,
                fontSize: 12,
                background: l.id === selectedId ? 'rgba(47,107,59,0.16)' : 'transparent',
                cursor: 'pointer',
              }}
              onClick={() => setSelectedId(l.id)}
            >
              <span style={{ flex: 1 }}>{l.label}</span>
              <button
                className="icon-btn"
                onClick={(e) => {
                  e.stopPropagation();
                  upPD((d) => void (d.layers = d.layers.filter((x) => x.id !== l.id)));
                  if (selectedId === l.id) setSelectedId(null);
                }}
              >
                <Trash2 size={12} />
              </button>
            </div>
          ))}
        </div>
      )}
      {sel && (
        <div style={{ marginTop: 8 }}>
          <Row label="Horizontal">
            <Slider value={sel.x} min={0} max={1} step={0.01} onChange={(v) => upPD((d) => void ((d.layers.find((x) => x.id === sel.id)!.x = v)))} />
          </Row>
          <Row label="Vertical">
            <Slider value={sel.y} min={0} max={1} step={0.01} onChange={(v) => upPD((d) => void ((d.layers.find((x) => x.id === sel.id)!.y = v)))} />
          </Row>
          <Row label="Scale">
            <Slider value={sel.scale} min={0.05} max={0.8} step={0.01} onChange={(v) => upPD((d) => void ((d.layers.find((x) => x.id === sel.id)!.scale = v)))} />
          </Row>
        </div>
      )}
    </Section>
  );
}

function VideoMode() {
  const sb = useStore((s) => s.project.storyboard);
  const [playing, setPlaying] = useState(false);
  const [progress, setProgress] = useState<number | null>(null);
  const [signal] = useState({ cancel: false });
  const up = (fn: (k: VideoKey[]) => void) => store.update((p) => void fn(p.storyboard.keys));
  const render = async () => {
    signal.cancel = false;
    setProgress(0);
    try {
      const blob = await renderVideo(sb, setProgress, signal);
      const ext = blob.type.includes('mp4') ? 'mp4' : 'webm';
      const fname = `${safeName(store.get().project.name)}-tour.${ext}`;
      await addMedia('video', blob, fname, { w: RES[sb.resolution][0], h: RES[sb.resolution][1] });
      downloadBlob(blob, fname);
      store.toast(`Video saved (${ext.toUpperCase()})`, 'success');
    } catch (e) {
      if ((e as Error).message !== 'canceled') store.toast('Video failed: ' + (e as Error).message, 'error');
    }
    setProgress(null);
  };
  return (
    <>
      <Section title={`Storyboard (${sb.keys.length} shots, ${totalDuration(sb.keys).toFixed(1)} s)`}>
        {sb.keys.map((k, i) => (
          <div key={k.id} style={{ display: 'grid', gridTemplateColumns: '96px 1fr', gap: 8, borderBottom: '1px solid var(--border)', paddingBottom: 8 }}>
            <div className="loc-thumb" onClick={() => viewport?.animateTo({ position: k.position, target: k.target, fov: k.fov }, 0.8)}>
              {k.thumb ? <img src={k.thumb} /> : <div style={{ height: 58 }} />}
              <span>{i + 1}</span>
              <button className="x" onClick={(e) => (e.stopPropagation(), up((ks) => void ks.splice(i, 1)))} aria-label="Delete shot">
                <X size={11} />
              </button>
            </div>
            <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
              <Row label="Hold (s)">
                <NumberInput value={k.hold} min={0} step={0.5} onChange={(v) => up((ks) => void (ks[i].hold = v))} />
              </Row>
              {i < sb.keys.length - 1 && (
                <>
                  <Row label="Move (s)">
                    <NumberInput value={k.duration} min={0.2} step={0.5} onChange={(v) => up((ks) => void (ks[i].duration = v))} />
                  </Row>
                  <Row label="Transition">
                    <Select value={k.transition} onChange={(v) => up((ks) => void (ks[i].transition = v))} options={[{ value: 'smooth', label: 'Smooth' }, { value: 'linear', label: 'Linear' }, { value: 'fade', label: 'Fade' }, { value: 'cut', label: 'Cut' }]} />
                  </Row>
                </>
              )}
              <Row label="Time of day">
                <Select value={k.time === undefined ? '' : String(k.time)} onChange={(v) => up((ks) => void (ks[i].time = v === '' ? undefined : Number(v)))} options={[{ value: '', label: 'Keep current' }, ...[9, 12, 15, 18, 19.5, 20.5, 22].map((t) => ({ value: String(t), label: fmtTime(t) }))]} />
              </Row>
              <Row label="Title text">
                <TextInput value={k.text ?? ''} onChange={(v) => up((ks) => void (ks[i].text = v || undefined))} />
              </Row>
            </div>
          </div>
        ))}
        <div className="btn-row">
          <Button
            small
            icon={<Plus size={14} />}
            onClick={async () => {
              if (!viewport) return;
              const cam = viewport.getCamera();
              const thumb = await thumbOf();
              up((ks) => void ks.push({ id: uid('k'), ...cam, duration: 4, hold: 1, transition: 'smooth', thumb }));
            }}
          >
            Add current view
          </Button>
          <Button
            small
            onClick={() =>
              store.update((p) => {
                p.storyboard.keys = p.cameras.map((c) => ({ id: uid('k'), position: c.position, target: c.target, fov: c.fov, duration: 4, hold: 1, transition: 'smooth', thumb: c.thumb, time: c.time }));
              })
            }
          >
            Use saved locations
          </Button>
        </div>
      </Section>
      <Section title="Render">
        <Row label="Resolution">
          <Segmented value={sb.resolution} onChange={(v) => store.update((p) => void (p.storyboard.resolution = v))} options={[{ value: '720p', label: 'HD' }, { value: '1080p', label: 'Full HD' }, { value: '1440p', label: 'QHD' }]} />
        </Row>
        <Row label="Frame rate">
          <Segmented value={String(sb.fps) as '24' | '30' | '60'} onChange={(v) => store.update((p) => void (p.storyboard.fps = Number(v) as 24 | 30 | 60))} options={[{ value: '24', label: '24' }, { value: '30', label: '30' }, { value: '60', label: '60' }]} />
        </Row>
        <Row label="Music">
          <span className="btn-row">
            <Button
              small
              icon={<Music size={14} />}
              onClick={async () => {
                const f = await pickFile('audio/*');
                if (!f) return;
                const url = await readFileAsDataURL(f);
                store.update((p) => void ((p.storyboard.music = url), (p.storyboard.musicName = f.name)));
              }}
            >
              {sb.musicName ? sb.musicName.slice(0, 22) : 'Add MP3'}
            </Button>
            {sb.music && (
              <Button small onClick={() => store.update((p) => void ((p.storyboard.music = undefined), (p.storyboard.musicName = undefined)))}>
                Remove
              </Button>
            )}
          </span>
        </Row>
        <div className="btn-row">
          <Button
            small
            icon={playing ? <Square size={14} /> : <Play size={14} />}
            disabled={!sb.keys.length || progress !== null}
            onClick={() => {
              if (playing) {
                stopPreview();
                setPlaying(false);
              } else {
                setPlaying(true);
                previewStoryboard(sb, () => setPlaying(false));
              }
            }}
          >
            {playing ? 'Stop preview' : 'Preview'}
          </Button>
          <Button small variant="primary" icon={<Film size={14} />} disabled={sb.keys.length < 1 || progress !== null} onClick={render}>
            Render MP4
          </Button>
        </div>
        {progress !== null && (
          <>
            <div className="progress">
              <div style={{ width: `${Math.round(progress * 100)}%` }} />
            </div>
            <Button small onClick={() => (signal.cancel = true)}>
              Cancel ({Math.round(progress * 100)}%)
            </Button>
          </>
        )}
      </Section>
    </>
  );
}

function PresentMode() {
  const [vr, setVr] = useState(false);
  const [ar, setAr] = useState(false);
  useEffect(() => {
    xrSupported('immersive-vr').then(setVr);
    xrSupported('immersive-ar').then(setAr);
  }, []);
  return (
    <>
      <Section title="Client Proposal">
        <div className="panel-sub" style={{ padding: 0 }}>
          Bundle your company logo, hero 3D renders, 2D color plan, illustrated plant schedule, estimate, terms &amp; signature line into one PDF.
        </div>
        <div className="btn-row">
          <Button small variant="primary" icon={<FileText size={14} />} onClick={() => store.set({ dialog: { kind: 'proposal' } })}>
            Branded Proposal PDF…
          </Button>
          <Button small icon={<Mail size={14} />} onClick={() => launchEmailProposal(store.get().project, store.site())}>
            Email Proposal
          </Button>
        </div>
      </Section>
      <Section title="Presentation mode">
        <div className="panel-sub" style={{ padding: 0 }}>
          Full screen, interactive tour for the client. Number keys jump to saved locations; walk and fly with the keyboard; change the time of day live.
        </div>
        <Button variant="primary" icon={<Presentation size={14} />} onClick={() => store.set({ presentation: true, view: '3d', selection: [] })}>
          Start presentation
        </Button>
      </Section>
      <Section title="Augmented & virtual reality">
        <div className="btn-row">
          <Button small icon={<Glasses size={14} />} disabled={!vr} onClick={() => startXR('immersive-vr').catch((e) => store.toast((e as Error).message, 'error'))}>
            Enter VR
          </Button>
          <Button small icon={<Smartphone size={14} />} disabled={!ar} onClick={() => startXR('immersive-ar').catch((e) => store.toast((e as Error).message, 'error'))}>
            View in AR
          </Button>
        </div>
        {!vr && !ar && <div className="panel-sub" style={{ padding: 0 }}>This browser has no WebXR headset or AR support. Export a model below instead.</div>}
        <div className="btn-row">
          <Button small icon={<Box size={14} />} onClick={() => exportGLB(true)}>
            Export GLB
          </Button>
          <Button small icon={<Download size={14} />} onClick={() => exportOBJ(true)}>
            Export OBJ
          </Button>
          <Button small icon={<Download size={14} />} onClick={() => exportUSDZ(false)}>
            Export USDZ
          </Button>
        </div>
        <div className="tip">Open USDZ on iPhone/iPad for AR Quick Look; GLB and OBJ import into Unity, Android Scene Viewer, and other 3D apps.</div>
      </Section>
      <BlenderExport />
    </>
  );
}

function BlenderExport() {
  const [busy, setBusy] = useState(false);
  return (
    <Section title="Blender">
      <div className="panel-sub" style={{ padding: 0 }}>
        Downloads a folder that builds a ready-to-render .blend: objects sorted into House, Hardscape, Structures, Plants, Furniture, Lighting &amp; Terrain collections, a sun for the design&rsquo;s time of day, a camera per saved view, and the aerial photo on the ground.
      </div>
      <Button
        small
        icon={<Box size={14} />}
        disabled={busy}
        onClick={async () => {
          setBusy(true);
          try {
            await exportForBlender();
            store.toast('Unzip it and double-click Build-Blend-File to make the .blend', 'success');
          } catch (e) {
            store.toast('Blender export failed: ' + (e as Error).message, 'error');
          } finally {
            setBusy(false);
          }
        }}
      >
        {busy ? 'Preparing…' : 'Export for Blender'}
      </Button>
      <div className="tip">Needs Blender 4.2 or newer. Unzip, then double-click Build-Blend-File (Mac or Windows), or run build_blend.py from Blender&rsquo;s Scripting tab.</div>
    </Section>
  );
}
