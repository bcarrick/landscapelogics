// Smart Auto-Populate Planting Bed Studio Dialog
// Interactive live-preview planting designer with 10 styles, layer controls, sun-map & zone matching,
// color harmony, evergreen %, container tiers, budget cap, and 1-click species Pin / Swap.
import { useEffect, useMemo, useRef, useState } from 'react';
import {
  Sparkles,
  Shuffle,
  Pin,
  Ban,
  Sun,
  Layers,
  Check,
  AlertTriangle,
  Plus,
  RotateCcw,
  SlidersHorizontal,
} from 'lucide-react';
import { store, useStore, select } from '../app/store';
import type { HardscapeObj, PlanterObj } from '../model/types';
import { objectDisplayName } from '../app/hittest';
import { PLANTS, getPlantDef } from './catalog';
import {
  AUTO_POPULATE_STYLES,
  defaultAutoPopulateOptions,
  generateAutoPopulate,
  type AutoPopulateOptions,
  type AutoPopulateOrientation,
  type AutoPopulatePattern,
  type ColorHarmony,
  type ContainerTier,
  type PlantLayerRole,
} from './autoPopulate';
import { Button, Dialog, Disclosure, SearchInput, Select, Segmented, Slider, Toggle, cx } from '../ui/kit';
import { fmtArea, fmtLen, fmtMoney } from '../lib/units';

const LAYER_META: Record<PlantLayerRole, { label: string; color: string }> = {
  accent: { label: 'Accent Tree', color: '#e8590c' },
  back: { label: 'Back Tall', color: '#2b8a3e' },
  mid: { label: 'Mid Layer', color: '#15aabf' },
  front: { label: 'Front Border', color: '#ae3ec9' },
};

export function AutoPopulateDialog({ objectId, onClose }: { objectId?: string; onClose: () => void }) {
  const project = useStore((s) => s.project);

  // Eligible beds & planters
  const eligibleBeds = useMemo(
    () =>
      project.objects.filter(
        (o): o is HardscapeObj | PlanterObj =>
          !o.hidden &&
          ((o.type === 'hardscape' && !o.water && o.kind !== 'pool' && o.kind !== 'spa' && o.kind !== 'pond' && o.kind !== 'stream') ||
            o.type === 'planter'),
      ),
    [project.objects],
  );

  const initialBedId = useMemo(() => {
    if (objectId && eligibleBeds.some((b) => b.id === objectId)) return objectId;
    const preferred = eligibleBeds.find((b) => (b.type === 'hardscape' && b.kind === 'bed') || b.type === 'planter');
    return preferred?.id ?? eligibleBeds[0]?.id ?? '';
  }, [objectId, eligibleBeds]);

  const [bedId, setBedId] = useState(initialBedId);
  const [opts, setOpts] = useState<AutoPopulateOptions>(() => defaultAutoPopulateOptions(project));
  const [hoverSpecies, setHoverSpecies] = useState<string | null>(null);
  const [pinQuery, setPinQuery] = useState('');
  const previewRef = useRef<HTMLCanvasElement>(null);

  const bed = useMemo(() => eligibleBeds.find((b) => b.id === bedId) ?? null, [eligibleBeds, bedId]);

  const setOpt = <K extends keyof AutoPopulateOptions>(key: K, val: AutoPopulateOptions[K]) => {
    setOpts((prev) => ({ ...prev, [key]: val }));
  };

  const result = useMemo(() => {
    if (!bed) return null;
    return generateAutoPopulate(project, store.site(), bed, opts);
  }, [project, bed, opts]);

  // Draw live 2D planting preview canvas
  useEffect(() => {
    const canvas = previewRef.current;
    if (!canvas || !result) return;
    const dpr = Math.min(2, window.devicePixelRatio || 1);
    const cssW = canvas.clientWidth || 440;
    const cssH = canvas.clientHeight || 300;
    canvas.width = Math.max(1, Math.floor(cssW * dpr));
    canvas.height = Math.max(1, Math.floor(cssH * dpr));
    const ctx = canvas.getContext('2d');
    if (!ctx) return;

    ctx.save();
    ctx.scale(dpr, dpr);
    ctx.fillStyle = '#121814';
    ctx.fillRect(0, 0, cssW, cssH);

    // Subtle grid
    ctx.strokeStyle = 'rgba(255,255,255,0.04)';
    ctx.lineWidth = 1;
    for (let x = 0; x < cssW; x += 24) {
      ctx.beginPath();
      ctx.moveTo(x, 0);
      ctx.lineTo(x, cssH);
      ctx.stroke();
    }
    for (let y = 0; y < cssH; y += 24) {
      ctx.beginPath();
      ctx.moveTo(0, y);
      ctx.lineTo(cssW, y);
      ctx.stroke();
    }

    const outer = result.outer;
    if (outer.length < 3) {
      ctx.restore();
      return;
    }

    let minX = Infinity,
      minY = Infinity,
      maxX = -Infinity,
      maxY = -Infinity;
    for (const p of outer) {
      if (p.x < minX) minX = p.x;
      if (p.y < minY) minY = p.y;
      if (p.x > maxX) maxX = p.x;
      if (p.y > maxY) maxY = p.y;
    }
    const pad = 28;
    const spanX = Math.max(0.5, maxX - minX);
    const spanY = Math.max(0.5, maxY - minY);
    const scale = Math.min((cssW - pad * 2) / spanX, (cssH - pad * 2) / spanY);
    const cx = (minX + maxX) / 2;
    const cy = (minY + maxY) / 2;
    const toScreen = (x: number, y: number): [number, number] => [
      cssW / 2 + (x - cx) * scale,
      cssH / 2 - (y - cy) * scale,
    ];

    // Bed polygon fill (mulch tone)
    ctx.beginPath();
    outer.forEach((p, idx) => {
      const [sx, sy] = toScreen(p.x, p.y);
      if (idx === 0) ctx.moveTo(sx, sy);
      else ctx.lineTo(sx, sy);
    });
    ctx.closePath();
    for (const h of result.holes) {
      h.forEach((p, idx) => {
        const [sx, sy] = toScreen(p.x, p.y);
        if (idx === 0) ctx.moveTo(sx, sy);
        else ctx.lineTo(sx, sy);
      });
      ctx.closePath();
    }
    ctx.fillStyle = '#3b2e22';
    ctx.fill('evenodd');
    ctx.strokeStyle = 'rgba(180, 210, 175, 0.55)';
    ctx.lineWidth = 1.6;
    ctx.stroke();

    // Back / Tallest edge indicator arrow
    if (result.backVec) {
      const [ox, oy] = [cssW / 2, cssH / 2];
      const bx = result.backVec.x * (Math.min(cssW, cssH) * 0.34);
      const by = -result.backVec.y * (Math.min(cssW, cssH) * 0.34);
      ctx.save();
      ctx.strokeStyle = 'rgba(255,255,255,0.22)';
      ctx.lineWidth = 1.4;
      ctx.setLineDash([4, 4]);
      ctx.beginPath();
      ctx.moveTo(ox - bx * 0.45, oy - by * 0.45);
      ctx.lineTo(ox + bx * 0.78, oy + by * 0.78);
      ctx.stroke();
      ctx.setLineDash([]);
      ctx.fillStyle = 'rgba(255,255,255,0.68)';
      ctx.font = '600 9px Inter, system-ui, sans-serif';
      ctx.textAlign = 'center';
      ctx.fillText('TALLER BACK', ox + bx * 0.92, oy + by * 0.92);
      ctx.restore();
    } else {
      ctx.save();
      ctx.fillStyle = 'rgba(255,255,255,0.45)';
      ctx.font = '600 9px Inter, system-ui, sans-serif';
      ctx.textAlign = 'center';
      ctx.fillText('ISLAND CENTER', cssW / 2, cssH / 2);
      ctx.restore();
    }

    // Draw plants from largest to smallest so border plants stay crisp
    const drawOrder = result.placements
      .map((p, idx) => ({ p, layer: result.placementLayers[idx], def: getPlantDef(p.species) }))
      .sort((a, bb) => (bb.def?.spread ?? 1) - (a.def?.spread ?? 1));

    for (const item of drawOrder) {
      if (!item.def) continue;
      const [sx, sy] = toScreen(item.p.x, item.p.y);
      const rPx = Math.max(5, (item.def.spread * 0.44) * scale);
      const isHi = hoverSpecies === item.def.id;
      const dimmed = hoverSpecies !== null && !isHi;

      ctx.save();
      ctx.globalAlpha = dimmed ? 0.25 : 0.92;
      ctx.beginPath();
      ctx.arc(sx, sy, rPx, 0, Math.PI * 2);
      ctx.fillStyle = item.def.foliage;
      ctx.fill();

      ctx.strokeStyle = isHi ? '#ffffff' : LAYER_META[item.layer].color;
      ctx.lineWidth = isHi ? 2.5 : 1.5;
      ctx.stroke();

      // Flower accent dots if plant blooms
      if (item.def.flower) {
        ctx.fillStyle = item.def.flower;
        const dots = Math.min(5, Math.max(2, Math.round(rPx / 4)));
        for (let k = 0; k < dots; k++) {
          const ang = (k / dots) * Math.PI * 2 + (item.p.seed % 10);
          ctx.beginPath();
          ctx.arc(sx + Math.cos(ang) * rPx * 0.48, sy + Math.sin(ang) * rPx * 0.48, Math.max(1.8, rPx * 0.16), 0, Math.PI * 2);
          ctx.fill();
        }
      }

      // Center stem dot
      ctx.beginPath();
      ctx.arc(sx, sy, 1.8, 0, Math.PI * 2);
      ctx.fillStyle = 'rgba(255,255,255,0.8)';
      ctx.fill();
      ctx.restore();
    }

    ctx.restore();
  }, [result, hoverSpecies]);

  const pinMatches = useMemo(() => {
    const q = pinQuery.trim().toLowerCase();
    if (!q) return [];
    return PLANTS.filter(
      (p) =>
        !opts.pinnedSpecies.includes(p.id) &&
        (p.common.toLowerCase().includes(q) || p.botanical.toLowerCase().includes(q) || p.category.includes(q)),
    ).slice(0, 8);
  }, [pinQuery, opts.pinnedSpecies]);

  const togglePin = (id: string) => {
    setOpts((prev) => {
      const has = prev.pinnedSpecies.includes(id);
      return {
        ...prev,
        pinnedSpecies: has ? prev.pinnedSpecies.filter((x) => x !== id) : [...prev.pinnedSpecies, id],
        excludedSpecies: prev.excludedSpecies.filter((x) => x !== id),
      };
    });
  };

  const excludeSpecies = (id: string) => {
    setOpts((prev) => ({
      ...prev,
      pinnedSpecies: prev.pinnedSpecies.filter((x) => x !== id),
      excludedSpecies: prev.excludedSpecies.includes(id) ? prev.excludedSpecies : [...prev.excludedSpecies, id],
    }));
  };

  const applyToBed = () => {
    if (!result || !result.placements.length) return;
    const removeIds = opts.replaceExisting ? new Set(result.existingInsideIds) : new Set<string>();
    const newIds = result.placements.map((p) => p.id);
    store.update((d) => {
      if (removeIds.size > 0) {
        d.objects = d.objects.filter((o) => !removeIds.has(o.id));
      }
      d.objects.push(...result.placements);
    });
    select(newIds, false);
    store.toast(
      `Auto-populated ${result.totalCount} plants (${result.summary.length} species · ${fmtMoney(result.totalCost)})`,
      'success',
    );
    onClose();
  };

  if (eligibleBeds.length === 0) {
    return (
      <Dialog
        title="Smart Auto-Populate Planting Bed"
        icon={<Sparkles size={16} color="var(--accent-bright)" />}
        size="sm"
        onClose={onClose}
        foot={<Button variant="primary" onClick={onClose}>Got it</Button>}
      >
        <div className="empty">
          Draw a <strong>Planting Bed</strong>, <strong>Planter</strong>, or closed ground shape first, then run Smart Auto-Populate to fill it with layered, zone-aware plants.
        </div>
      </Dialog>
    );
  }

  return (
    <Dialog
      title="Smart Auto-Populate Planting Studio"
      icon={<Sparkles size={16} color="var(--accent-bright)" />}
      className="ap-modal"
      bodyClassName="ap-modal-body"
      headerRight={
        eligibleBeds.length > 1 ? (
          <div style={{ width: 220 }}>
            <Select
              value={bedId}
              onChange={setBedId}
              options={eligibleBeds.map((b) => ({
                value: b.id,
                label: objectDisplayName(b),
              }))}
            />
          </div>
        ) : undefined
      }
      onClose={onClose}
      foot={
        <>
          <Button icon={<RotateCcw size={13} />} onClick={() => setOpts(defaultAutoPopulateOptions(project))}>
            Reset
          </Button>
          <Button icon={<Shuffle size={13} />} onClick={() => setOpt('seed', opts.seed + 17)}>
            Shuffle
          </Button>
          <div className="grow" />
          {result && (
            <span className="muted" style={{ fontSize: 12, fontVariantNumeric: 'tabular-nums', whiteSpace: 'nowrap' }}>
              {result.totalCount} plants · {result.summary.length} species · <strong style={{ color: 'var(--text)' }}>{fmtMoney(result.totalCost)}</strong>
            </span>
          )}
          <Button onClick={onClose}>Cancel</Button>
          <Button
            variant="primary"
            icon={<Check size={14} />}
            disabled={!result || result.totalCount === 0}
            onClick={applyToBed}
          >
            Apply to Bed
          </Button>
        </>
      }
    >
        <div className="ap-body">
          {/* LEFT: Rich Dynamic Controls */}
          <div className="ap-controls">
            {/* 1. Landscape Style Gallery */}
            <div className="ll-form-group">
              <div className="ll-form-group-head">
                <Sparkles size={13} /> Landscape Style
              </div>
              <div className="ap-style-grid">
                {AUTO_POPULATE_STYLES.map((st) => (
                  <button
                    key={st.id}
                    type="button"
                    className={cx('ap-style-card', opts.style === st.id && 'active')}
                    onClick={() => setOpt('style', st.id)}
                  >
                    <span className="ap-style-dot" style={{ background: st.accentHex }} />
                    <div className="ap-style-text">
                      <div className="ap-style-name">{st.label}</div>
                      <div className="ap-style-tag">{st.tagline}</div>
                    </div>
                  </button>
                ))}
              </div>
            </div>

            {/* 2. Layering, Orientation & Pattern */}
            <div className="ll-form-group">
              <div className="ll-form-group-head">
                <Layers size={13} /> Height Layering &amp; Composition
              </div>
              <div className="ap-layer-chips">
                {(['accent', 'back', 'mid', 'front'] as PlantLayerRole[]).map((role) => (
                  <button
                    key={role}
                    type="button"
                    className={cx('ap-chip', opts.layers[role] && 'active')}
                    onClick={() => setOpt('layers', { ...opts.layers, [role]: !opts.layers[role] })}
                  >
                    <span className="ap-dot" style={{ background: LAYER_META[role].color }} />
                    {LAYER_META[role].label}
                  </button>
                ))}
              </div>
              <div className="ap-row2">
                <div>
                  <div className="ap-lbl">Height Orientation</div>
                  <Select
                    value={opts.orientation}
                    onChange={(v) => setOpt('orientation', v as AutoPopulateOrientation)}
                    options={[
                      { value: 'auto', label: 'Auto (house/wall back)' },
                      { value: 'island', label: 'Island (tall center)' },
                      { value: 'north', label: 'North edge tall' },
                      { value: 'south', label: 'South edge tall' },
                      { value: 'east', label: 'East edge tall' },
                      { value: 'west', label: 'West edge tall' },
                    ]}
                  />
                </div>
                <div>
                  <div className="ap-lbl">Planting Pattern</div>
                  <Segmented
                    layoutId="ap-pattern-pill"
                    value={opts.pattern}
                    onChange={(v) => setOpt('pattern', v as AutoPopulatePattern)}
                    options={[
                      { value: 'drifts', label: 'Drifts' },
                      { value: 'organic', label: 'Organic' },
                      { value: 'formal', label: 'Formal' },
                    ]}
                  />
                </div>
              </div>
            </div>

            {/* 3. Climate, Sun & Palette */}
            <Disclosure
              title="Microclimate, Color & Structure"
              icon={<Sun size={13} />}
              summary={`${opts.sun === 'auto-sunmap' ? (result?.detectedSunHours != null ? `Auto (${result.detectedSunHours.toFixed(1)}h)` : 'Auto sun') : opts.sun} · ${opts.useZone ? `Zone ${opts.zoneOverride ?? project.site.zone ?? 7}` : 'Any zone'} · ${opts.minEvergreenPct}% evg`}
            >
              <div className="ap-row2">
                <div>
                  <div className="ap-lbl">Sun Exposure</div>
                  <Select
                    value={opts.sun}
                    onChange={(v) => setOpt('sun', v as AutoPopulateOptions['sun'])}
                    options={[
                      {
                        value: 'auto-sunmap',
                        label:
                          result?.detectedSunHours != null
                            ? `Auto Sun-Map (${result.detectedSunHours.toFixed(1)}h)`
                            : 'Auto Sun-Map',
                      },
                      { value: 'any', label: 'Any Sun' },
                      { value: 'full', label: 'Full Sun (6h+)' },
                      { value: 'part', label: 'Part Sun (3–6h)' },
                      { value: 'shade', label: 'Shade (<3h)' },
                    ]}
                  />
                </div>
                <div>
                  <div className="ap-lbl">Water Budget</div>
                  <Select
                    value={opts.water}
                    onChange={(v) => setOpt('water', v as AutoPopulateOptions['water'])}
                    options={[
                      { value: 'any', label: 'Any Water' },
                      { value: 'low', label: 'Low / Drought-Tolerant' },
                      { value: 'medium', label: 'Medium / Standard' },
                      { value: 'high', label: 'High / Lush' },
                    ]}
                  />
                </div>
              </div>
              <div className="ap-row2">
                <div>
                  <div className="ap-lbl">Color Harmony</div>
                  <Select
                    value={opts.colorHarmony}
                    onChange={(v) => setOpt('colorHarmony', v as ColorHarmony)}
                    options={[
                      { value: 'all', label: 'Full Natural Palette' },
                      { value: 'whites-greens', label: 'Whites & Crisp Greens' },
                      { value: 'purples-blues', label: 'Purples, Blues & Silver' },
                      { value: 'warm-sunset', label: 'Warm Sunset (Yellow/Orange/Red)' },
                      { value: 'pinks-pastels', label: 'Pinks, Rose & Pastels' },
                    ]}
                  />
                </div>
                <div>
                  <div className="ap-lbl">USDA Hardiness Zone</div>
                  <div style={{ display: 'flex', gap: 6, alignItems: 'center' }}>
                    <Toggle value={opts.useZone} onChange={(v) => setOpt('useZone', v)} />
                    <div className="grow">
                      <Select
                        value={String(opts.zoneOverride ?? project.site.zone ?? 7)}
                        onChange={(v) => {
                          setOpt('useZone', true);
                          setOpt('zoneOverride', Number(v));
                        }}
                        options={Array.from({ length: 13 }, (_, i) => ({ value: String(i + 1), label: `Zone ${i + 1}` }))}
                      />
                    </div>
                  </div>
                </div>
              </div>
              <div className="ap-slider-row">
                <span>Min Evergreen Backbone</span>
                <div className="grow">
                  <Slider
                    value={opts.minEvergreenPct}
                    min={0}
                    max={100}
                    step={5}
                    onChange={(v) => setOpt('minEvergreenPct', v)}
                    format={(v) => `${Math.round(v)}%`}
                  />
                </div>
              </div>
            </Disclosure>

            {/* 4. Density, Variety, Container Tier & Budget */}
            <Disclosure
              title="Density, Nursery Size & Budget"
              icon={<SlidersHorizontal size={13} />}
              summary={`${opts.density.toFixed(2)}× · ${opts.maxSpecies} spp · ${opts.containerTier}${opts.maxBudget ? ` · ≤${fmtMoney(opts.maxBudget)}` : ''}`}
            >
              <div className="ap-slider-row">
                <span>Spacing / Fill</span>
                <div className="grow">
                  <Slider
                    value={opts.density}
                    min={0.65}
                    max={1.15}
                    step={0.05}
                    onChange={(v) => setOpt('density', v)}
                    format={(v) => (v <= 0.75 ? `Lush (${v.toFixed(2)}×)` : v >= 1.0 ? `Mature (${v.toFixed(2)}×)` : `Balanced (${v.toFixed(2)}×)`)}
                  />
                </div>
              </div>
              <div className="ap-slider-row">
                <span>Max Species Variety</span>
                <div className="grow">
                  <Slider
                    value={opts.maxSpecies}
                    min={3}
                    max={12}
                    step={1}
                    onChange={(v) => setOpt('maxSpecies', Math.round(v))}
                    format={(v) => `${Math.round(v)} species`}
                  />
                </div>
              </div>
              <div className="ap-slider-row">
                <span>Edge Inset Margin</span>
                <div className="grow">
                  <Slider
                    value={opts.edgeMargin}
                    min={0.15}
                    max={0.8}
                    step={0.05}
                    onChange={(v) => setOpt('edgeMargin', v)}
                    format={(v) => fmtLen(v, { short: true })}
                  />
                </div>
              </div>
              <div className="ap-row2">
                <div>
                  <div className="ap-lbl">Nursery Container Tier</div>
                  <Segmented
                    layoutId="ap-container-pill"
                    value={opts.containerTier}
                    onChange={(v) => setOpt('containerTier', v as ContainerTier)}
                    options={[
                      { value: 'budget', label: 'Budget' },
                      { value: 'standard', label: 'Standard' },
                      { value: 'impact', label: 'Instant' },
                    ]}
                  />
                </div>
                <div>
                  <div className="ap-lbl">Max Bed Budget ($)</div>
                  <input
                    className="input"
                    type="number"
                    min={0}
                    step={250}
                    placeholder="No limit"
                    value={opts.maxBudget ?? ''}
                    onChange={(e) => setOpt('maxBudget', e.target.value === '' ? null : Math.max(0, Number(e.target.value)))}
                  />
                </div>
              </div>
              <div className="ap-toggle-row">
                <span>Replace existing plants inside bed ({result?.existingInsideIds.length ?? 0})</span>
                <Toggle value={opts.replaceExisting} onChange={(v) => setOpt('replaceExisting', v)} />
              </div>
            </Disclosure>

            {/* 5. Pin Must-Have Species */}
            <Disclosure
              title="Pin or Exclude Species"
              icon={<Pin size={13} />}
              defaultOpen={opts.pinnedSpecies.length > 0 || opts.excludedSpecies.length > 0}
              summary={
                opts.pinnedSpecies.length || opts.excludedSpecies.length
                  ? `${opts.pinnedSpecies.length} pinned · ${opts.excludedSpecies.length} excluded`
                  : 'Optional'
              }
            >
              <SearchInput
                placeholder="Search catalog to force-include (e.g. Lavender, Maple)…"
                value={pinQuery}
                onChange={setPinQuery}
              />
              {pinMatches.length > 0 && (
                <div className="ap-pin-results">
                  {pinMatches.map((p) => (
                    <button
                      key={p.id}
                      type="button"
                      className="ap-pin-opt"
                      onClick={() => {
                        togglePin(p.id);
                        setPinQuery('');
                      }}
                    >
                      <Plus size={12} />
                      <span>{p.common}</span>
                      <span className="ap-pin-bot">{p.botanical}</span>
                    </button>
                  ))}
                </div>
              )}
              {(opts.pinnedSpecies.length > 0 || opts.excludedSpecies.length > 0) && (
                <div className="ap-tags">
                  {opts.pinnedSpecies.map((id) => (
                    <span key={id} className="ap-tag pin">
                      <Pin size={10} /> {getPlantDef(id)?.common ?? id}
                      <button type="button" onClick={() => togglePin(id)}>×</button>
                    </span>
                  ))}
                  {opts.excludedSpecies.map((id) => (
                    <span key={id} className="ap-tag ban">
                      <Ban size={10} /> {getPlantDef(id)?.common ?? id}
                      <button
                        type="button"
                        onClick={() =>
                          setOpt(
                            'excludedSpecies',
                            opts.excludedSpecies.filter((x) => x !== id),
                          )
                        }
                      >
                        ×
                      </button>
                    </span>
                  ))}
                </div>
              )}
            </Disclosure>
          </div>

          {/* RIGHT: Live Preview Canvas + Species Breakdown */}
          <div className="ap-preview-col">
            <div className="ap-preview-wrap">
              <canvas ref={previewRef} className="ap-canvas" />
              <div className="ap-preview-badge">
                {result?.detectedBackLabel} · {result ? fmtArea(result.bedArea) : ''}
              </div>
              <button
                className="ap-shuffle-float"
                onClick={() => setOpt('seed', opts.seed + 17)}
                title="Generate a fresh variation with these exact settings"
              >
                <Shuffle size={13} /> Shuffle Layout
              </button>
            </div>

            {result && (
              <>
                <div className="ap-stats">
                  <div className="ap-stat">
                    <span>Plants</span>
                    <strong>{result.totalCount}</strong>
                  </div>
                  <div className="ap-stat">
                    <span>Species</span>
                    <strong>{result.summary.length}</strong>
                  </div>
                  <div className="ap-stat">
                    <span>Evergreen</span>
                    <strong>{result.evergreenPct}%</strong>
                  </div>
                  <div className="ap-stat accent">
                    <span>Est. Cost</span>
                    <strong>{fmtMoney(result.totalCost)}</strong>
                  </div>
                </div>

                {result.warnings.length > 0 && (
                  <div className="ap-warnings">
                    {result.warnings.map((w, i) => (
                      <div key={i} className="ap-warn-line">
                        <AlertTriangle size={12} /> {w}
                      </div>
                    ))}
                  </div>
                )}

                <div className="ap-species-list">
                  <div className="ap-species-head">
                    <span>Selected Palette (hover to highlight · pin or swap any species)</span>
                  </div>
                  {result.summary.map((s) => {
                    const isPinned = opts.pinnedSpecies.includes(s.speciesId);
                    return (
                      <div
                        key={s.speciesId}
                        className={cx('ap-sp-row', hoverSpecies === s.speciesId && 'hover')}
                        onMouseEnter={() => setHoverSpecies(s.speciesId)}
                        onMouseLeave={() => setHoverSpecies(null)}
                      >
                        <span className="ap-sp-swatch" style={{ background: s.def.foliage, borderColor: LAYER_META[s.layer].color }}>
                          {s.def.flower && <span className="ap-sp-flower" style={{ background: s.def.flower }} />}
                        </span>
                        <div className="ap-sp-info">
                          <div className="ap-sp-name">
                            {s.def.common}
                            <span className="ap-sp-layer" style={{ color: LAYER_META[s.layer].color }}>
                              {LAYER_META[s.layer].label}
                            </span>
                          </div>
                          <div className="ap-sp-sub">
                            {s.count} × {s.container} · {s.def.evergreen ? 'Evergreen' : 'Deciduous'} · {fmtMoney(s.subtotal)}
                          </div>
                        </div>
                        <button
                          className={cx('icon-btn', isPinned && 'active')}
                          title={isPinned ? 'Unpin species' : 'Pin this species when shuffling'}
                          onClick={() => togglePin(s.speciesId)}
                        >
                          <Pin size={13} />
                        </button>
                        <button
                          className="icon-btn"
                          title="Exclude & swap this species for another"
                          onClick={() => excludeSpecies(s.speciesId)}
                        >
                          <Ban size={13} />
                        </button>
                      </div>
                    );
                  })}
                  {result.summary.length === 0 && (
                    <div className="empty">Adjust filters or spacing to preview plants.</div>
                  )}
                </div>
              </>
            )}
          </div>
        </div>
    </Dialog>
  );
}
