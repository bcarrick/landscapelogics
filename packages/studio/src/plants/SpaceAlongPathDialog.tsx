// Space-Along-Path Tool: evenly space plants, path lights, bollards, or items along any path, wall, fence, or edge.
import { useEffect, useMemo, useRef, useState } from 'react';
import { Route, Check, Sparkles, ArrowLeftRight, SlidersHorizontal } from 'lucide-react';
import { store, useStore, select } from '../app/store';
import type { AnyObject, ItemObj, PathPoint, PlantObj, Vec2 } from '../model/types';
import { isClosedShape } from '../model/transform';
import { objectDisplayName } from '../app/hittest';
import { PLANTS, getPlantDef } from './catalog';
import { ITEMS, getItemDef } from '../items/catalog';
import { newItem, newPlant } from '../model/defaults';
import { tessellate, dist } from '../geom/path';
import { Button, Dialog, Disclosure, LengthInput, NumberInput, SearchInput, Segmented, Slider, Toggle, cx } from '../ui/kit';
import { FT, fmtLen, fmtMoney } from '../lib/units';
import { estimatePlantPrice } from './autoPopulate';
import { unitPriceFor } from '../data/smartData';

type TargetKind = 'plant' | 'item';
type SpacingMode = 'distance' | 'count';
type RowPattern = 'single' | 'staggered' | 'both-sides';

interface PathSample {
  x: number;
  y: number;
  nx: number;
  ny: number;
  angle: number;
}

function samplePolyline(pts: Vec2[], closed: boolean, spacing: number, mode: SpacingMode, count: number, margin: number): { samples: PathSample[]; totalLen: number } {
  if (pts.length < 2) return { samples: [], totalLen: 0 };
  const segs: { a: Vec2; b: Vec2; len: number; cumStart: number }[] = [];
  const n = closed ? pts.length : pts.length - 1;
  let total = 0;
  for (let i = 0; i < n; i++) {
    const a = pts[i];
    const b = pts[(i + 1) % pts.length];
    const L = dist(a, b);
    if (L < 1e-4) continue;
    segs.push({ a, b, len: L, cumStart: total });
    total += L;
  }
  if (total < 0.05 || !segs.length) return { samples: [], totalLen: total };

  const m = Math.max(0, Math.min(total * 0.45, margin));
  const usable = Math.max(0.01, total - m * 2);

  let distances: number[] = [];
  if (mode === 'count') {
    const c = Math.max(1, Math.min(200, Math.round(count)));
    if (c === 1) distances = [total / 2];
    else {
      const denom = closed ? c : c - 1;
      for (let i = 0; i < c; i++) {
        distances.push(m + (i / denom) * usable);
      }
    }
  } else {
    const sp = Math.max(0.25, spacing);
    const c = Math.max(1, Math.min(200, Math.floor(usable / sp) + (closed ? 0 : 1)));
    if (c === 1) distances = [total / 2];
    else {
      const actualStep = closed ? usable / c : usable / (c - 1);
      for (let i = 0; i < c; i++) {
        distances.push(m + i * actualStep);
      }
    }
  }

  const samples: PathSample[] = [];
  for (const d of distances) {
    const clamped = Math.max(0, Math.min(total, d));
    const seg = segs.find((s) => clamped <= s.cumStart + s.len + 1e-6) ?? segs[segs.length - 1];
    const t = Math.max(0, Math.min(1, (clamped - seg.cumStart) / seg.len));
    const dx = (seg.b.x - seg.a.x) / seg.len;
    const dy = (seg.b.y - seg.a.y) / seg.len;
    // Left normal (-dy, dx)
    samples.push({
      x: seg.a.x + (seg.b.x - seg.a.x) * t,
      y: seg.a.y + (seg.b.y - seg.a.y) * t,
      nx: -dy,
      ny: dx,
      angle: Math.atan2(dy, dx),
    });
  }
  return { samples, totalLen: total };
}

function seededRand(i: number): number {
  const x = Math.sin(i * 127.1 + 311.7) * 43758.5453;
  return x - Math.floor(x);
}

interface QuickPreset {
  label: string;
  kind: TargetKind;
  match: (id: string) => boolean;
  spacing: number;
  offset: number;
  pattern: RowPattern;
}

const QUICK_PRESETS: QuickPreset[] = [
  { label: 'Path Lights', kind: 'item', match: (id) => id === 'path-light', spacing: 8 * FT, offset: 0.35, pattern: 'both-sides' },
  { label: 'Modern Lights', kind: 'item', match: (id) => id === 'path-light-modern', spacing: 8 * FT, offset: 0.3, pattern: 'single' },
  { label: 'Bollard Lights', kind: 'item', match: (id) => id === 'bollard-light', spacing: 10 * FT, offset: 0.4, pattern: 'single' },
  { label: 'Boxwood Border', kind: 'plant', match: (id) => id.includes('boxwood'), spacing: 3 * FT, offset: 0.45, pattern: 'single' },
  { label: 'Privacy Hedge', kind: 'plant', match: (id) => id.includes('arborvitae') || id.includes('thuja') || id.includes('cypress'), spacing: 4 * FT, offset: 0.7, pattern: 'single' },
  { label: 'Orn. Grasses', kind: 'plant', match: (id) => getPlantDef(id)?.category === 'grass', spacing: 3.5 * FT, offset: 0.5, pattern: 'staggered' },
];

export function SpaceAlongPathDialog({ objectId, onClose }: { objectId?: string; onClose: () => void }) {
  const project = useStore((s) => s.project);

  const eligiblePaths = useMemo(
    () =>
      project.objects.filter(
        (o) => !o.hidden && 'points' in o && Array.isArray((o as any).points) && (o as any).points.length >= 2 && o.type !== 'house',
      ),
    [project.objects],
  );

  const [pathId, setPathId] = useState(() => (objectId && eligiblePaths.some((p) => p.id === objectId) ? objectId : eligiblePaths[0]?.id ?? ''));
  const targetObj = useMemo(() => eligiblePaths.find((o) => o.id === pathId) ?? null, [eligiblePaths, pathId]);

  const [kind, setKind] = useState<TargetKind>(() => {
    const o = eligiblePaths.find((x) => x.id === (objectId ?? ''));
    if (o && o.type === 'hardscape' && (o.kind === 'walkway' || o.kind === 'driveway')) return 'item';
    return 'plant';
  });

  const defaultPlantId = useMemo(() => PLANTS.find((p) => p.id.includes('boxwood'))?.id ?? PLANTS[0]?.id ?? '', []);
  const defaultItemId = useMemo(() => ITEMS.find((i) => i.id === 'path-light')?.id ?? ITEMS[0]?.id ?? '', []);

  const [speciesId, setSpeciesId] = useState(defaultPlantId);
  const [itemId, setItemId] = useState(defaultItemId);
  const [search, setSearch] = useState('');
  const [mode, setMode] = useState<SpacingMode>('distance');
  const [spacing, setSpacing] = useState(4 * FT);
  const [count, setCount] = useState(8);
  const [offset, setOffset] = useState(0.45);
  const [pattern, setPattern] = useState<RowPattern>('single');
  const [staggerGap, setStaggerGap] = useState(0.55);
  const [margin, setMargin] = useState(0.35);
  const [jitter, setJitter] = useState(0);
  const [alignRot, setAlignRot] = useState(true);
  const [container, setContainer] = useState('5gal');
  const previewRef = useRef<HTMLCanvasElement>(null);

  const filteredCatalog = useMemo(() => {
    const q = search.trim().toLowerCase();
    if (kind === 'plant') {
      return PLANTS.filter((p) => !q || p.common.toLowerCase().includes(q) || p.botanical.toLowerCase().includes(q) || p.category.includes(q)).slice(0, 60);
    }
    return ITEMS.filter((i) => !q || i.name.toLowerCase().includes(q) || i.category.includes(q)).slice(0, 60);
  }, [kind, search]);

  const applyPreset = (pr: QuickPreset) => {
    setKind(pr.kind);
    if (pr.kind === 'plant') {
      const hit = PLANTS.find((p) => pr.match(p.id));
      if (hit) {
        setSpeciesId(hit.id);
        setContainer(hit.containers[Math.floor(hit.containers.length / 2)] ?? '5gal');
      }
    } else {
      const hit = ITEMS.find((i) => pr.match(i.id));
      if (hit) setItemId(hit.id);
    }
    setMode('distance');
    setSpacing(pr.spacing);
    setOffset(pr.offset);
    setPattern(pr.pattern);
  };

  const generated = useMemo(() => {
    if (!targetObj || !('points' in targetObj)) return { objects: [] as (PlantObj | ItemObj)[], pts: [] as Vec2[], closed: false, totalLen: 0, cost: 0 };
    const closed = isClosedShape(targetObj as AnyObject);
    const pts = tessellate((targetObj as any).points as PathPoint[], closed);
    const { samples, totalLen } = samplePolyline(pts, closed, spacing, mode, count, margin);

    const out: (PlantObj | ItemObj)[] = [];
    const planterElev = targetObj.type === 'planter' ? Math.max(0, Math.abs(targetObj.height) - targetObj.fillDepth) : 0;

    const emitAt = (x: number, y: number, angle: number, idx: number) => {
      const jx = jitter > 0 ? (seededRand(idx * 3 + 1) - 0.5) * 2 * jitter * spacing : 0;
      const jy = jitter > 0 ? (seededRand(idx * 3 + 2) - 0.5) * 2 * jitter * spacing : 0;
      const fx = x + jx;
      const fy = y + jy;
      if (kind === 'plant') {
        const pl = newPlant(speciesId, fx, fy, 1000 + idx * 37);
        pl.container = container;
        pl.elevation = planterElev;
        pl.rotation = alignRot ? angle : seededRand(idx * 5) * Math.PI * 2;
        out.push(pl);
      } else {
        const it = newItem(itemId, fx, fy, alignRot ? angle : 0);
        out.push(it);
      }
    };

    let idx = 0;
    for (let i = 0; i < samples.length; i++) {
      const s = samples[i];
      if (pattern === 'single') {
        emitAt(s.x + s.nx * offset, s.y + s.ny * offset, s.angle, idx++);
      } else if (pattern === 'both-sides') {
        const off = Math.abs(offset) < 0.05 ? 0.35 : Math.abs(offset);
        emitAt(s.x + s.nx * off, s.y + s.ny * off, s.angle, idx++);
        emitAt(s.x - s.nx * off, s.y - s.ny * off, s.angle + Math.PI, idx++);
      } else {
        // staggered double row
        const rowShift = i % 2 === 0 ? offset : offset + (offset >= 0 ? staggerGap : -staggerGap);
        emitAt(s.x + s.nx * rowShift, s.y + s.ny * rowShift, s.angle, idx++);
      }
    }

    let unitCost = 55;
    if (kind === 'plant') {
      unitCost = estimatePlantPrice(container, project);
    } else {
      const def = getItemDef(itemId);
      const key = def?.light ? 'light:fixture' : 'object:allowance';
      unitCost = unitPriceFor(project.prices, key) ?? 185;
    }

    return { objects: out, pts, closed, totalLen, cost: out.length * unitCost };
  }, [targetObj, kind, speciesId, itemId, mode, spacing, count, offset, pattern, staggerGap, margin, jitter, alignRot, container, project]);

  // Draw preview canvas
  useEffect(() => {
    const canvas = previewRef.current;
    if (!canvas || !generated.pts.length) return;
    const dpr = Math.min(2, window.devicePixelRatio || 1);
    const w = canvas.clientWidth || 380;
    const h = canvas.clientHeight || 220;
    canvas.width = Math.max(1, Math.floor(w * dpr));
    canvas.height = Math.max(1, Math.floor(h * dpr));
    const ctx = canvas.getContext('2d');
    if (!ctx) return;

    ctx.save();
    ctx.scale(dpr, dpr);
    ctx.fillStyle = '#121814';
    ctx.fillRect(0, 0, w, h);

    let minX = Infinity,
      minY = Infinity,
      maxX = -Infinity,
      maxY = -Infinity;
    const expand = (x: number, y: number) => {
      if (x < minX) minX = x;
      if (y < minY) minY = y;
      if (x > maxX) maxX = x;
      if (y > maxY) maxY = y;
    };
    for (const p of generated.pts) expand(p.x, p.y);
    for (const o of generated.objects) expand(o.x, o.y);

    const pad = 24;
    const sc = Math.min((w - pad * 2) / Math.max(0.5, maxX - minX), (h - pad * 2) / Math.max(0.5, maxY - minY));
    const cx = (minX + maxX) / 2;
    const cy = (minY + maxY) / 2;
    const toS = (x: number, y: number): [number, number] => [w / 2 + (x - cx) * sc, h / 2 - (y - cy) * sc];

    // Draw reference path/shape
    ctx.beginPath();
    generated.pts.forEach((p, idx) => {
      const [sx, sy] = toS(p.x, p.y);
      if (idx === 0) ctx.moveTo(sx, sy);
      else ctx.lineTo(sx, sy);
    });
    if (generated.closed) {
      ctx.closePath();
      ctx.fillStyle = 'rgba(255,255,255,0.06)';
      ctx.fill();
    }
    ctx.strokeStyle = 'rgba(130, 201, 145, 0.7)';
    ctx.lineWidth = 2;
    ctx.stroke();

    // Draw placed items/plants
    const pDef = kind === 'plant' ? getPlantDef(speciesId) : null;
    const iDef = kind === 'item' ? getItemDef(itemId) : null;
    const radM = kind === 'plant' ? (pDef?.spread ?? 1) * 0.44 : Math.max(0.22, (iDef?.size[0] ?? 0.4) * 0.5);

    for (const o of generated.objects) {
      const [sx, sy] = toS(o.x, o.y);
      const r = Math.max(4.5, radM * sc);
      ctx.beginPath();
      ctx.arc(sx, sy, r, 0, Math.PI * 2);
      if (kind === 'plant') {
        ctx.fillStyle = pDef?.foliage ?? '#4c9a52';
        ctx.fill();
        ctx.strokeStyle = '#d3f9d8';
        ctx.lineWidth = 1.2;
        ctx.stroke();
      } else {
        ctx.fillStyle = iDef?.light ? '#fcc419' : '#4dabf7';
        ctx.fill();
        ctx.strokeStyle = '#fff';
        ctx.lineWidth = 1.2;
        ctx.stroke();
      }
    }

    ctx.restore();
  }, [generated, kind, speciesId, itemId]);

  const apply = () => {
    if (!generated.objects.length) return;
    const ids = generated.objects.map((o) => o.id);
    store.update((d) => {
      d.objects.push(...generated.objects);
    });
    select(ids, false);
    store.toast(`Placed ${generated.objects.length} ${kind === 'plant' ? 'plants' : 'items'} along ${targetObj ? objectDisplayName(targetObj) : 'path'}`, 'success');
    onClose();
  };

  if (!eligiblePaths.length) {
    return (
      <Dialog
        title="Space Along Path"
        icon={<Route size={16} />}
        size="sm"
        onClose={onClose}
        foot={<Button variant="primary" onClick={onClose}>OK</Button>}
      >
        <div className="empty">Select or draw a walkway, wall, fence, planting bed, deck, or property line first.</div>
      </Dialog>
    );
  }

  const activePlant = getPlantDef(speciesId);

  return (
    <Dialog
      title="Space Plants & Lights Along Path"
      icon={<Route size={16} color="var(--accent-bright)" />}
      className="ap-modal ap-modal-narrow"
      bodyClassName="ap-modal-body"
      headerRight={
        <select className="input" aria-label="Target path" style={{ width: 210 }} value={pathId} onChange={(e) => setPathId(e.target.value)}>
          {eligiblePaths.map((p) => (
            <option key={p.id} value={p.id}>
              {objectDisplayName(p)}
            </option>
          ))}
        </select>
      }
      onClose={onClose}
      foot={
        <>
          <div className="grow" />
          <span className="muted" style={{ fontSize: 12, fontVariantNumeric: 'tabular-nums', whiteSpace: 'nowrap' }}>
            {generated.objects.length} {kind === 'plant' ? 'plants' : 'objects'} · <strong style={{ color: 'var(--text)' }}>{fmtMoney(generated.cost)}</strong>
          </span>
          <Button onClick={onClose}>Cancel</Button>
          <Button variant="primary" icon={<Check size={14} />} disabled={generated.objects.length === 0} onClick={apply}>
            Place {generated.objects.length} {kind === 'plant' ? 'Plants' : 'Objects'}
          </Button>
        </>
      }
    >
        <div className="ap-body" style={{ gridTemplateColumns: '1.05fr 0.95fr' }}>
          <div className="ap-controls">
            {/* Quick presets */}
            <div className="ll-form-group">
              <div className="ll-form-group-head"><Sparkles size={13} /> Quick Presets</div>
              <div className="ap-layer-chips">
                {QUICK_PRESETS.map((pr) => (
                  <button key={pr.label} type="button" className="ap-chip" onClick={() => applyPreset(pr)}>
                    {pr.label}
                  </button>
                ))}
              </div>
            </div>

            {/* Object type & picker */}
            <div className="ll-form-group">
              <div className="ll-form-group-head">Choose Plant or Fixture</div>
              <Segmented
                layoutId="sap-kind-pill"
                value={kind}
                onChange={(v) => { setKind(v as TargetKind); setSearch(''); }}
                options={[
                  { value: 'plant', label: 'Plants & Hedges' },
                  { value: 'item', label: 'Lights & Objects' },
                ]}
              />
              <SearchInput
                placeholder={kind === 'plant' ? 'Filter plants (boxwood, lavender, grass)…' : 'Filter objects (path light, bollard, pot)…'}
                value={search}
                onChange={setSearch}
              />
              <div className="sap-picker">
                {filteredCatalog.map((entry: any) => {
                  const id = entry.id;
                  const active = kind === 'plant' ? speciesId === id : itemId === id;
                  return (
                    <button
                      key={id}
                      type="button"
                      className={cx('sap-item', active && 'active')}
                      onClick={() => {
                        if (kind === 'plant') {
                          setSpeciesId(id);
                          const def = getPlantDef(id);
                          if (def) {
                            setContainer(def.containers[Math.floor(def.containers.length / 2)] ?? '5gal');
                          }
                        } else {
                          setItemId(id);
                        }
                      }}
                    >
                      <span>{kind === 'plant' ? entry.common : entry.name}</span>
                      <span className="sap-sub">
                        {kind === 'plant' ? fmtLen(entry.spread, { short: true }) + ' wide' : entry.category}
                      </span>
                    </button>
                  );
                })}
              </div>
            </div>

            {/* Spacing & geometry */}
            <div className="ll-form-group">
              <div className="ll-form-group-head">Spacing &amp; Pattern</div>
              <div className="ap-row2">
                <div>
                  <div className="ap-lbl">Distribution</div>
                  <Segmented
                    layoutId="sap-mode-pill"
                    value={mode}
                    onChange={(v) => setMode(v as SpacingMode)}
                    options={[
                      { value: 'distance', label: 'By Spacing' },
                      { value: 'count', label: 'Fixed Count' },
                    ]}
                  />
                </div>
                <div>
                  <div className="ap-lbl">Row Pattern</div>
                  <Segmented
                    layoutId="sap-pattern-pill"
                    value={pattern}
                    onChange={(v) => setPattern(v as RowPattern)}
                    options={[
                      { value: 'single', label: 'Single' },
                      { value: 'staggered', label: 'Zig-Zag' },
                      { value: 'both-sides', label: 'Both Sides' },
                    ]}
                  />
                </div>
              </div>

              {mode === 'distance' ? (
                <div className="ap-row2" style={{ alignItems: 'end' }}>
                  <div>
                    <div className="ap-lbl">On-Center Spacing</div>
                    <LengthInput value={spacing} min={0.25} max={25} onChange={setSpacing} />
                  </div>
                  {kind === 'plant' && activePlant && (
                    <Button small onClick={() => setSpacing(Math.max(0.35, activePlant.spread * 0.85))}>
                      Auto from spread ({fmtLen(activePlant.spread * 0.85, { short: true })})
                    </Button>
                  )}
                </div>
              ) : (
                <div>
                  <div className="ap-lbl">Count Along Path</div>
                  <NumberInput value={count} min={1} max={150} step={1} onChange={setCount} />
                </div>
              )}
            </div>

            <Disclosure
              title="Offset, Margins & Alignment"
              icon={<SlidersHorizontal size={13} />}
              summary={`Offset ${fmtLen(offset, { short: true })} · Margin ${fmtLen(margin, { short: true })}${jitter > 0 ? ` · ${Math.round(jitter * 100)}% jitter` : ''}`}
            >
              <div className="ap-row2" style={{ alignItems: 'end' }}>
                <div>
                  <div className="ap-lbl">Lateral Offset from Edge</div>
                  <LengthInput value={offset} min={-5} max={5} onChange={setOffset} />
                </div>
                <Button small icon={<ArrowLeftRight size={12} />} onClick={() => setOffset(-offset)}>
                  Flip Side
                </Button>
              </div>

              {pattern === 'staggered' && (
                <div>
                  <div className="ap-lbl">Second Row Stagger Depth</div>
                  <LengthInput value={staggerGap} min={0.2} max={3} onChange={setStaggerGap} />
                </div>
              )}

              <div className="ap-row2">
                <div>
                  <div className="ap-lbl">Start / End Margin</div>
                  <LengthInput value={margin} min={0} max={5} onChange={setMargin} />
                </div>
                <div>
                  <div className="ap-lbl">Organic Jitter</div>
                  <Slider value={jitter} min={0} max={0.3} step={0.02} onChange={setJitter} format={(v) => `${Math.round(v * 100)}%`} />
                </div>
              </div>

              <div className="ap-toggle-row">
                <span>Align rotation along path tangent</span>
                <Toggle value={alignRot} onChange={setAlignRot} />
              </div>
            </Disclosure>
          </div>

          {/* RIGHT: Preview */}
          <div className="ap-preview-col">
            <div className="ap-preview-wrap" style={{ height: 240 }}>
              <canvas ref={previewRef} className="ap-canvas" />
              <div className="ap-preview-badge">
                Path length: {fmtLen(generated.totalLen)}
              </div>
            </div>
            <div className="ap-stats" style={{ gridTemplateColumns: 'repeat(3, 1fr)' }}>
              <div className="ap-stat">
                <span>Total Placed</span>
                <strong>{generated.objects.length}</strong>
              </div>
              <div className="ap-stat">
                <span>Pattern</span>
                <strong style={{ fontSize: 12, textTransform: 'capitalize' }}>{pattern.replace('-', ' ')}</strong>
              </div>
              <div className="ap-stat accent">
                <span>Est. Cost</span>
                <strong>{fmtMoney(generated.cost)}</strong>
              </div>
            </div>
            <div className="tip" style={{ marginTop: 4 }}>
              Tip: Use <strong>Both Sides</strong> with Path Lights along a walkway or driveway to illuminate both edges in one click, or <strong>Zig-Zag</strong> with Ornamental Grasses &amp; Hedges along a fence for lush natural depth.
            </div>
          </div>
        </div>
    </Dialog>
  );
}
