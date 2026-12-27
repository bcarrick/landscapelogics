// Left Mac-style Library sidebar: Draw palette, Plants, Objects, and Materials.
import { useEffect, useMemo, useRef, useState } from 'react';
import {
  Trash2,
  MousePointer2,
  Check,
  Home,
  LayoutGrid,
  Footprints,
  Car,
  Sprout,
  Flower2,
  Fence,
  Box,
  Grid3x3,
  Waves,
  Droplets,
  Flame,
  Lightbulb,
  BrickWall,
  Shield,
  Trees,
  PenLine,
  ArrowUpCircle,
  ArrowDownCircle,
  MinusCircle,
  Paintbrush,
  MapPin,
  Spline,
  Cable,
  Ruler,
  Type,
  MessageSquare,
  Scissors,
  DoorOpen,
  Layers,
  Image as ImageIcon,
  SlidersHorizontal,
  Sparkles,
  Route,
  Filter,
} from 'lucide-react';
import { store, useStore, addObjects, type ToolId, type CreateSpec } from '../app/store';
import { startDrawing, startPlacing } from '../app/tools';
import { PLANTS, PLANT_CATEGORY_LABELS, CONTAINER_SIZES } from '../plants/catalog';
import { ITEMS, ITEM_CATEGORY_LABELS } from '../items/catalog';
import { thumbs } from '../three/thumbs';
import { listTemplates, deleteTemplate, onTemplatesChange } from '../app/templates';
import { newIrrigationPipe, newSprinkler, newIrrigationValve } from '../model/defaults';
import { pickFile, readFileAsDataURL } from '../app/persistence';
import { uid } from '../lib/random';
import { MaterialBrowser, cx, Select, Toggle, Slider, Button, Section, SearchInput, EmptyState, SpringPill, ViewTransition, requestConfirm, requestPrompt } from './kit';
import { useFeature } from '../app/featureState';
import { fmtLen, FT } from '../lib/units';
import { defaultRibbonWidth, isRibbonKind } from '../geom/freehand';

export function Thumb(p: { kind: 'item' | 'plant'; id: string; size?: number }) {
  const ref = useRef<HTMLCanvasElement>(null);
  const size = p.size ?? 76;
  useEffect(() => {
    let done = false;
    const draw = () => {
      const c = thumbs.get(p.kind, p.id, 'persp', 128);
      if (c && ref.current) {
        const ctx = ref.current.getContext('2d')!;
        ctx.clearRect(0, 0, size, size);
        ctx.drawImage(c, 0, 0, size, size);
        done = true;
      }
      return !!c;
    };
    if (draw()) return;
    const unsub = thumbs.onReady(() => {
      if (!done) draw();
    });
    return () => {
      unsub();
    };
  }, [p.kind, p.id, size]);
  return <canvas ref={ref} width={size} height={size} />;
}

function useVisible<T extends HTMLElement>(): [React.RefObject<T | null>, boolean] {
  const ref = useRef<T>(null);
  const [vis, setVis] = useState(false);
  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    const io = new IntersectionObserver((e) => {
      if (e[0].isIntersecting) {
        setVis(true);
        io.disconnect();
      }
    });
    io.observe(el);
    return () => io.disconnect();
  }, []);
  return [ref, vis];
}

function Card(p: { kind: 'item' | 'plant'; id: string; title: string; sub?: string; badge?: string; active: boolean; onClick: () => void }) {
  const [ref, vis] = useVisible<HTMLButtonElement>();
  return (
    <button
      ref={ref}
      type="button"
      className={cx('lib-card lib-card-btn', p.active && 'active')}
      aria-pressed={p.active}
      onClick={p.onClick}
      title={p.title + (p.sub ? ` (${p.sub})` : '')}
    >
      <div className="lib-thumb">{vis && <Thumb kind={p.kind} id={p.id} />}</div>
      <span>{p.title}</span>
      {p.sub && <span className="lib-sub">{p.sub}</span>}
      {p.badge && <span className="zone-badge">{p.badge}</span>}
    </button>
  );
}

type LibTab = 'draw' | 'plants' | 'items' | 'materials';

export function Library() {
  const rawTab = useStore((s) => s.library.tab);
  const tab: LibTab = rawTab === 'plants' || rawTab === 'items' || rawTab === 'materials' ? rawTab : 'draw';

  const setTab = (next: LibTab) => {
    store.set((s) => ({
      library: { ...s.library, tab: next },
      materialBrush: next === 'materials' ? s.materialBrush : null,
      tool: next === 'draw' ? s.tool : 'select',
      create: next === 'draw' ? s.create : null,
      placing: next === 'plants' || next === 'items' ? s.placing : null,
    }));
  };

  return (
    <>
      <div className="lib-top-seg">
        <div className="lib-seg-bar" role="tablist" aria-label="Library categories">
          {(
            [
              ['draw', 'Draw'],
              ['plants', 'Plants'],
              ['items', 'Objects'],
              ['materials', 'Materials'],
            ] as [LibTab, string][]
          ).map(([id, label]) => (
            <button
              type="button"
              role="tab"
              aria-selected={tab === id}
              key={id}
              className={cx(tab === id && 'active')}
              onClick={() => setTab(id)}
            >
              {tab === id && <SpringPill layoutId="library-cat-pill" />}
              {label}
            </button>
          ))}
        </div>
      </div>
      <ViewTransition viewKey={tab} className="lib-tab-pane">
        {tab === 'draw' && <DrawPalette />}
        {tab === 'plants' && <PlantsLibrary />}
        {tab === 'items' && <ItemsLibrary />}
        {tab === 'materials' && <MaterialsLibrary />}
      </ViewTransition>
    </>
  );
}

// ------------------------------------------------------------------ Draw Palette (Mac Native style)
interface ShapeDef {
  id: string;
  label: string;
  icon: React.ReactNode;
  tool: ToolId;
  create: CreateSpec;
}

const SHAPE_CARDS: ShapeDef[] = [
  { id: 'house', label: 'House', icon: <Home size={16} />, tool: 'rect', create: { type: 'house', closed: true } },
  { id: 'patio', label: 'Patio', icon: <LayoutGrid size={16} />, tool: 'rect', create: { type: 'hardscape', kind: 'patio', closed: true } },
  { id: 'walkway', label: 'Walkway', icon: <Footprints size={16} />, tool: 'freehand', create: { type: 'hardscape', kind: 'walkway', closed: true } },
  { id: 'driveway', label: 'Driveway', icon: <Car size={16} />, tool: 'rect', create: { type: 'hardscape', kind: 'driveway', closed: true } },
  { id: 'lawn', label: 'Lawn', icon: <Sprout size={16} />, tool: 'rect', create: { type: 'hardscape', kind: 'lawn', closed: true } },
  { id: 'bed', label: 'Planting Bed', icon: <Flower2 size={16} />, tool: 'freehand', create: { type: 'hardscape', kind: 'bed', closed: true } },
  { id: 'deck', label: 'Wood Deck', icon: <Layers size={16} />, tool: 'rect', create: { type: 'deck', closed: true } },
  { id: 'planter', label: 'Raised Planter', icon: <Box size={16} />, tool: 'rect', create: { type: 'planter', closed: true } },
  { id: 'custom', label: 'Custom Shape', icon: <Box size={16} />, tool: 'line', create: { type: 'custom', closed: true } },
  { id: 'pergola', label: 'Pergola', icon: <Grid3x3 size={16} />, tool: 'rect', create: { type: 'pergola', closed: true } },
  { id: 'pool', label: 'Pool', icon: <Waves size={16} />, tool: 'line', create: { type: 'hardscape', kind: 'pool', closed: true } },
  { id: 'spa', label: 'Spa / Hot Tub', icon: <Flame size={16} />, tool: 'circle', create: { type: 'hardscape', kind: 'spa', closed: true } },
  { id: 'pond', label: 'Pond', icon: <Droplets size={16} />, tool: 'freehand', create: { type: 'hardscape', kind: 'pond', closed: true } },
  { id: 'stream', label: 'Stream', icon: <Spline size={16} />, tool: 'freehand', create: { type: 'hardscape', kind: 'stream', closed: true } },
  { id: 'kitchen', label: 'Kitchen Island', icon: <SlidersHorizontal size={16} />, tool: 'line', create: { type: 'kitchen', closed: false } },
  { id: 'lights', label: 'String Lights', icon: <Lightbulb size={16} />, tool: 'line', create: { type: 'stringLights', closed: false } },
];

const DRAW_MODES: { tool: ToolId; label: string; title: string; closedOnly?: boolean }[] = [
  { tool: 'freehand', label: 'Pen', title: 'Smooth Pen: click and drag like a brush to fit a smooth curve' },
  { tool: 'rect', label: 'Rect', title: 'Drag from corner to corner', closedOnly: true },
  { tool: 'line', label: 'Poly', title: 'Click points to trace straight segments' },
  { tool: 'curve', label: 'Curve', title: 'Click control points for a smooth spline' },
  { tool: 'arc', label: 'Arc', title: 'Click start, end, and bend to draw arcs' },
  { tool: 'circle', label: 'Circle', title: 'Drag from center outward', closedOnly: true },
];

function DrawPalette() {
  const tool = useStore((s) => s.tool);
  const create = useStore((s) => s.create);
  const brush = useStore((s) => s.materialBrush);
  const units = useStore((s) => s.config.units);
  const penWidth = useStore((s) => s.toolOpts.penWidth as number | undefined);
  const construction = useFeature('construction');

  const isSelect = tool === 'select' && !brush;
  const sameCreate = (spec: CreateSpec) =>
    create?.type === spec.type && (spec.kind === undefined || create?.kind === spec.kind);

  const pickShape = (s: ShapeDef) => {
    store.set((st) => ({
      materialBrush: null,
      placing: null,
      toolOpts: isRibbonKind(s.create.type, s.create.kind)
        ? { ...st.toolOpts, penWidth: defaultRibbonWidth(s.create.kind) }
        : st.toolOpts,
    }));
    startDrawing(s.tool, s.create);
  };

  const pickTool = (t: ToolId, spec: CreateSpec | null = null, opts?: Record<string, any>) => {
    store.set((st) => ({
      materialBrush: null,
      placing: null,
      ...(opts ? { toolOpts: { ...st.toolOpts, ...opts } } : {}),
    }));
    startDrawing(t, spec);
  };

  const addQuickIrrigation = (kind: 'pipe' | 'sprinkler' | 'valve') => {
    const s = store.get().project.site;
    const cx0 = s.x + s.width / 2;
    const cy0 = s.y + s.depth / 2;
    if (kind === 'pipe') {
      const pipe = newIrrigationPipe(
        [
          { x: cx0 - 3, y: cy0 },
          { x: cx0 + 3, y: cy0 },
        ],
        '1"',
        'Zone 1',
      );
      addObjects([pipe]);
      store.toast('Added irrigation pipe — drag vertices in 2D to route it.', 'success');
    } else if (kind === 'sprinkler') {
      const head = newSprinkler(cx0, cy0);
      addObjects([head]);
      store.toast('Added sprinkler head — drag to position and edit radius/sweep on the right.', 'success');
    } else {
      const v = newIrrigationValve(cx0, cy0 - 1, 'Zone 1');
      addObjects([v]);
      store.toast('Added irrigation valve', 'success');
    }
  };

  return (
    <>
      <div className="draw-pinned">
        <button
          className={cx('select-pill', isSelect && 'active')}
          onClick={() => {
            store.set({ tool: 'select', create: null, placing: null, materialBrush: null });
          }}
        >
          <MousePointer2 size={15} />
          <span>Select and Move</span>
          {isSelect && (
            <span className="check-dot">
              <Check size={11} strokeWidth={3} />
            </span>
          )}
        </button>

        {create && (
          <div className="draw-mode-strip" title="Shape drawing mode">
            {DRAW_MODES.filter((m) => create.closed || !m.closedOnly).map((m) => (
              <button
                key={m.tool}
                className={cx((tool === m.tool || (tool === 'road' && m.tool === 'line')) && 'active')}
                title={m.title}
                onClick={() => startDrawing(m.tool, create)}
              >
                {m.label}
              </button>
            ))}
          </div>
        )}

        {tool === 'freehand' && isRibbonKind(create?.type, create?.kind) && (
          <div className="draw-width-strip" role="group" aria-label="Path brush width">
            <span className="draw-width-label">Width</span>
            {(units === 'metric'
              ? [
                  { label: '0.9m', v: 0.9 },
                  { label: '1.2m', v: 1.2 },
                  { label: '1.5m', v: 1.5 },
                  { label: '1.8m', v: 1.8 },
                ]
              : [
                  { label: "3'", v: 3 * FT },
                  { label: "4'", v: 4 * FT },
                  { label: "5'", v: 5 * FT },
                  { label: "6'", v: 6 * FT },
                ]
            ).map((opt) => {
              const cur = penWidth ?? defaultRibbonWidth(create?.kind);
              const active = Math.abs(cur - opt.v) < 0.05;
              return (
                <button
                  key={opt.label}
                  type="button"
                  className={cx(active && 'active')}
                  onClick={() => store.set((st) => ({ toolOpts: { ...st.toolOpts, penWidth: opt.v } }))}
                >
                  {opt.label}
                </button>
              );
            })}
          </div>
        )}
      </div>

      <div className="draw-scroll draw-sections">
        <Section id="draw-shapes" title="Shapes" defaultOpen={true}>
          <div className="shape-grid">
            {SHAPE_CARDS.map((s) => (
              <button
                key={s.id}
                className={cx('shape-card', sameCreate(s.create) && tool !== 'select' && 'active')}
                onClick={() => pickShape(s)}
              >
                {s.icon}
                <span>{s.label}</span>
              </button>
            ))}
          </div>
        </Section>

        <Section id="draw-boundaries" title="Boundaries & Roads" defaultOpen={true}>
          <div className="tool-list">
            {(
              [
                ['wall', 'Wall', <BrickWall size={15} />],
                ['retaining', 'Retaining Wall', <Shield size={15} />],
                ['fence', 'Fence', <Fence size={15} />],
                ['hedge', 'Hedge', <Trees size={15} />],
                ['railing', 'Railing', <Layers size={15} />],
              ] as [string, string, React.ReactNode][]
            ).map(([kind, label, icon]) => {
              const spec: CreateSpec = { type: 'wall', kind, closed: false };
              return (
                <button
                  key={kind}
                  className={cx('tool-row', sameCreate(spec) && tool !== 'select' && 'active')}
                  onClick={() => pickTool('line', spec, { wallKind: kind })}
                >
                  {icon}
                  <span>{label}</span>
                </button>
              );
            })}
            <button
              className={cx('tool-row', create?.type === 'propertyLine' && tool !== 'select' && 'active')}
              onClick={() => pickTool('line', { type: 'propertyLine', closed: true })}
            >
              <PenLine size={15} />
              <span>Property Line</span>
            </button>
            <button
              className={cx('tool-row', (tool === 'road' || (create?.type === 'hardscape' && create?.kind === 'road')) && tool !== 'select' && 'active')}
              title="Click points or switch to Pen to drag a smooth curved road centerline"
              onClick={() => pickTool('line', { type: 'hardscape', kind: 'road', closed: false })}
            >
              <Route size={15} />
              <span>Road Centerline</span>
            </button>
          </div>
        </Section>

        <Section id="draw-openings" title="Openings & Details" defaultOpen={false}>
          <div className="tool-list">
            <button className={cx('tool-row', tool === 'opening' && 'active')} onClick={() => pickTool('opening')}>
              <DoorOpen size={15} />
              <span>Door / Window on House</span>
            </button>
            <button className={cx('tool-row', tool === 'gate' && 'active')} onClick={() => pickTool('gate')}>
              <Fence size={15} />
              <span>Gate on Wall / Fence</span>
            </button>
            <button className={cx('tool-row', tool === 'stairs' && 'active')} onClick={() => pickTool('stairs')}>
              <Footprints size={15} />
              <span>Steps / Stairs</span>
            </button>
            <button className={cx('tool-row', tool === 'deck-stair' && 'active')} onClick={() => pickTool('deck-stair')}>
              <Layers size={15} />
              <span>Deck Stairs</span>
            </button>
            <button className={cx('tool-row', tool === 'carve' && 'active')} onClick={() => pickTool('carve')}>
              <Scissors size={15} />
              <span>Carve Cutout</span>
            </button>
          </div>
        </Section>

        <Section id="draw-terrain" title="Terrain" defaultOpen={false}>
          <div className="tool-list">
            <button className={cx('tool-row', tool === 'terrain-raise' && 'active')} onClick={() => pickTool('terrain-raise')}>
              <ArrowUpCircle size={15} />
              <span>Raise</span>
            </button>
            <button className={cx('tool-row', tool === 'terrain-lower' && 'active')} onClick={() => pickTool('terrain-lower')}>
              <ArrowDownCircle size={15} />
              <span>Lower</span>
            </button>
            <button className={cx('tool-row', tool === 'terrain-smooth' && 'active')} onClick={() => pickTool('terrain-smooth')}>
              <Waves size={15} />
              <span>Smooth</span>
            </button>
            <button className={cx('tool-row', tool === 'terrain-flatten' && 'active')} onClick={() => pickTool('terrain-flatten')}>
              <MinusCircle size={15} />
              <span>Flatten</span>
            </button>
            <button
              className={cx('tool-row', tool === 'terrain-paint' && 'active')}
              onClick={() => pickTool('terrain-paint', null, { paintErase: false })}
            >
              <Paintbrush size={15} />
              <span>Paint Ground Cover</span>
            </button>
            <button className={cx('tool-row', tool === 'terrain-point' && 'active')} onClick={() => pickTool('terrain-point')}>
              <MapPin size={15} />
              <span>Elevation Point</span>
            </button>
            <button
              className={cx('tool-row', create?.type === 'terrainLine' && tool !== 'select' && 'active')}
              onClick={() => pickTool('line', { type: 'terrainLine', closed: false })}
            >
              <Spline size={15} />
              <span>Terrain Line</span>
            </button>
          </div>
        </Section>

        {construction && (
          <Section id="draw-construction" title="Construction & Irrigation" defaultOpen={false}>
            <div className="tool-list">
              <button className={cx('tool-row', tool === 'markup-line' && 'active')} onClick={() => pickTool('markup-line')}>
                <Cable size={15} />
                <span>Utility Line</span>
              </button>
              <button className={cx('tool-row', tool === 'dimension' && 'active')} onClick={() => pickTool('dimension')}>
                <Ruler size={15} />
                <span>Dimension</span>
              </button>
              <button className={cx('tool-row', tool === 'text' && 'active')} onClick={() => pickTool('text')}>
                <Type size={15} />
                <span>Text</span>
              </button>
              <button className={cx('tool-row', tool === 'callout' && 'active')} onClick={() => pickTool('callout')}>
                <MessageSquare size={15} />
                <span>Callout</span>
              </button>
              <button className={cx('tool-row', tool === 'section' && 'active')} onClick={() => pickTool('section')}>
                <Scissors size={15} />
                <span>Cross Section</span>
              </button>
              <button className={cx('tool-row', tool === 'measure' && 'active')} onClick={() => pickTool('measure')}>
                <Ruler size={15} />
                <span>Measure Distance</span>
              </button>
              <button className="tool-row" onClick={() => addQuickIrrigation('pipe')}>
                <Spline size={15} />
                <span>+ Irrigation Pipe</span>
              </button>
              <button className="tool-row" onClick={() => addQuickIrrigation('sprinkler')}>
                <Droplets size={15} />
                <span>+ Sprinkler Head</span>
              </button>
              <button className="tool-row" onClick={() => addQuickIrrigation('valve')}>
                <SlidersHorizontal size={15} />
                <span>+ Irrigation Valve</span>
              </button>
            </div>
          </Section>
        )}
      </div>
    </>
  );
}

// ------------------------------------------------------------------ Plants
function PlantsLibrary() {
  const [q, setQ] = useState('');
  const [cat, setCat] = useState('');
  const [onlyUsed, setOnlyUsed] = useState(false);
  const [showFilters, setShowFilters] = useState(false);
  const placing = useStore((s) => s.placing);
  const zone = useStore((s) => s.project.site.zone);
  const zoneFilter = useStore((s) => s.project.plantZoneFilter);
  const objects = useStore((s) => s.project.objects);
  const container = useStore((s) => s.toolOpts.container ?? '5gal');
  const scale = useStore((s) => s.toolOpts.plantScale ?? 1);
  const usedSpecies = useMemo(() => {
    const set = new Set<string>();
    for (const o of objects) if (o.type === 'plant') set.add(o.species);
    return set;
  }, [objects]);
  const list = useMemo(() => {
    const ql = q.toLowerCase();
    return PLANTS.filter(
      (p) =>
        (!cat || p.category === cat) &&
        (!ql || p.common.toLowerCase().includes(ql) || p.botanical.toLowerCase().includes(ql) || p.tags?.some((t) => t.includes(ql))) &&
        (!zoneFilter || !zone || (zone >= p.zones[0] && zone <= p.zones[1])) &&
        (!onlyUsed || usedSpecies.has(p.id)),
    );
  }, [q, cat, zone, zoneFilter, onlyUsed, usedSpecies]);
  const cats = [...new Set(PLANTS.map((p) => p.category))];
  const activeFilterCount = (cat ? 1 : 0) + (zoneFilter && zone ? 1 : 0) + (onlyUsed ? 1 : 0);
  return (
    <>
      <div className="plants-toolbar">
        <SearchInput
          ariaLabel="Search plants"
          placeholder={`Search ${PLANTS.length} plants & trees…`}
          value={q}
          onChange={setQ}
        />
        <div className="plants-quick-row">
          <Button
            small
            variant="primary"
            className="grow"
            icon={<Sparkles size={12} />}
            onClick={() => store.set({ dialog: { kind: 'auto-populate', data: { objectId: store.get().selection[0] } } })}
          >
            Auto-Fill
          </Button>
          <Button
            small
            icon={<Route size={12} />}
            onClick={() => store.set({ dialog: { kind: 'space-along-path', data: { objectId: store.get().selection[0] } } })}
            title="Space plants or lights evenly along a path or edge"
          >
            Along Path
          </Button>
          <Button
            small
            active={showFilters || activeFilterCount > 0}
            icon={<Filter size={12} />}
            onClick={() => setShowFilters((v) => !v)}
            title="Plant category, USDA zone, and container size options"
          >
            {activeFilterCount > 0 ? activeFilterCount : ''}
          </Button>
        </div>
        {showFilters && (
          <div className="plants-filter-panel">
            <div className="row">
              <span className="row-label">Category</span>
              <Select value={cat} onChange={setCat} options={[{ value: '', label: 'All plants' }, ...cats.map((c) => ({ value: c, label: PLANT_CATEGORY_LABELS[c] }))]} />
            </div>
            <div className="row">
              <span className="row-label">Zone filter</span>
              <span className="row-ctl">
                <Toggle value={zoneFilter} onChange={(v) => store.update((p) => void (p.plantZoneFilter = v))} label={zone ? `USDA ${zone}` : 'Set in Site'} />
              </span>
            </div>
            <div className="row">
              <span className="row-label">Used only</span>
              <span className="row-ctl">
                <Toggle value={onlyUsed} onChange={setOnlyUsed} label={`In plan (${usedSpecies.size})`} />
              </span>
            </div>
            <div className="row">
              <span className="row-label">Container</span>
              <Select value={container} onChange={(v) => store.set((s) => ({ toolOpts: { ...s.toolOpts, container: v } }))} options={CONTAINER_SIZES.map((c) => ({ value: c.id, label: c.label }))} />
            </div>
            <div className="row">
              <span className="row-label">Size</span>
              <Slider value={scale} min={0.15} max={1.5} step={0.05} format={(v) => (v >= 0.99 && v <= 1.01 ? 'mature' : Math.round(v * 100) + '%')} onChange={(v) => store.set((s) => ({ toolOpts: { ...s.toolOpts, plantScale: v } }))} />
            </div>
          </div>
        )}
      </div>
      <div className="lib-body">
        <div className="lib-grid">
          {list.map((p) => (
            <Card key={p.id} kind="plant" id={p.id} title={p.common} sub={`${fmtLen(p.height, { short: true })} tall`} badge={`Z${p.zones[0]}-${p.zones[1]}`} active={placing?.id === p.id} onClick={() => startPlacing('plant', p.id)} />
          ))}
        </div>
        {!list.length && (
          <EmptyState
            icon={<Sprout size={18} />}
            title="No matching plants"
            text="Try clearing the search or loosening your category and USDA zone filters."
          />
        )}
      </div>
    </>
  );
}

// ------------------------------------------------------------------ Objects
function ItemsLibrary() {
  const [tab, setTab] = useState<'objects' | 'templates'>('objects');
  const [q, setQ] = useState('');
  const [cat, setCat] = useState('');
  const placing = useStore((s) => s.placing);
  const [tpls, setTpls] = useState(listTemplates());
  useEffect(() => onTemplatesChange(() => setTpls(listTemplates())), []);
  const list = useMemo(() => {
    const ql = q.toLowerCase();
    return ITEMS.filter((i) => (!cat || i.category === cat) && (!ql || i.name.toLowerCase().includes(ql) || i.tags?.some((t) => t.includes(ql))));
  }, [q, cat]);
  const cats = [...new Set(ITEMS.map((i) => i.category))];
  return (
    <>
      <div className="lib-tabs">
        <button className={cx(tab === 'objects' && 'active')} onClick={() => setTab('objects')}>
          Objects ({ITEMS.length})
        </button>
        <button
          className={cx(tab === 'templates' && 'active')}
          onClick={() => {
            setTpls(listTemplates());
            setTab('templates');
          }}
        >
          My Templates
        </button>
      </div>
      {tab === 'objects' ? (
        <>
          <div style={{ padding: '8px 10px 4px' }}>
            <SearchInput ariaLabel="Search objects" placeholder="Search furniture, lights, decor…" value={q} onChange={setQ} />
          </div>
          <div className="chips">
            <button className={cx('chip', !cat && 'active')} onClick={() => setCat('')}>
              All
            </button>
            {cats.map((c) => (
              <button key={c} className={cx('chip', cat === c && 'active')} onClick={() => setCat(c)}>
                {ITEM_CATEGORY_LABELS[c]}
              </button>
            ))}
          </div>
          <div className="lib-body">
            <div className="lib-grid">
              {list.map((i) => (
                <Card key={i.id} kind="item" id={i.id} title={i.name} active={placing?.id === i.id} onClick={() => startPlacing('item', i.id)} />
              ))}
            </div>
            {!list.length && (
              <EmptyState
                icon={<Box size={18} />}
                title="No matching objects"
                text="Try a different keyword or select All categories."
              />
            )}
          </div>
        </>
      ) : (
        <div className="lib-body">
      <div className="panel-sub" style={{ paddingTop: 10 }}>
        Select objects, right-click, and choose &quot;Save to library as template&quot;. Click a template, then click in the plan to insert it.
      </div>
      {tpls.map((t) => (
        <div
          key={t.id}
          role="button"
          tabIndex={0}
          className={cx('list-item', placing?.id === t.id && 'active')}
          onClick={() => startPlacing('template', t.id)}
          onKeyDown={(e) => (e.key === 'Enter' || e.key === ' ') && (e.preventDefault(), startPlacing('template', t.id))}
        >
          <span className="grow">
            <b>{t.name}</b>
            <br />
            <span className="lib-sub">{t.count} objects</span>
          </span>
          <button
            type="button"
            className="icon-btn"
            aria-label={`Delete template ${t.name}`}
            title="Delete template"
            onClick={(e) => {
              e.stopPropagation();
              void requestConfirm({
                title: 'Delete template?',
                message: `Delete "${t.name}" from your saved templates?`,
                confirmLabel: 'Delete',
                danger: true,
              }).then((ok) => {
                if (!ok) return;
                deleteTemplate(t.id);
                setTpls(listTemplates());
              });
            }}
          >
            <Trash2 size={14} />
          </button>
        </div>
      ))}
          {!tpls.length && <div className="empty">No templates yet.</div>}
        </div>
      )}
    </>
  );
}

// ------------------------------------------------------------------ Materials
function MaterialsLibrary() {
  const brush = useStore((s) => s.materialBrush);
  return (
    <>
      <div className="section-body" style={{ paddingTop: 8, paddingBottom: 8, borderBottom: '1px solid var(--border)' }}>
        <div style={{ fontSize: 11.5, color: 'var(--text-2)', lineHeight: 1.4 }}>
          Pick a material, then click any surface in 2D or 3D to apply it. Hold Shift for coping/roof/cap.
        </div>
        <div className="btn-row">
          <Button
            small
            icon={<ImageIcon size={13} />}
            onClick={async () => {
              const f = await pickFile('image/*');
              if (!f) return;
              const url = await readFileAsDataURL(f);
              const w = await requestPrompt({
                title: 'Import texture',
                label: "Real-world width (e.g. 4' or 1.2m)",
                defaultValue: "4'",
                confirmLabel: 'Import texture',
              });
              if (w === null) return;
              const { parseLength } = await import('../lib/units');
              const size = parseLength(w || "4'") ?? 1.2;
              const id = 'custom:' + uid('m');
              store.update((p) => void p.customMaterials.push({ id, name: f.name.replace(/\.[^.]+$/, ''), image: url, size, roughness: 0.8, color: '#9a9a9a' }));
              store.set({ materialBrush: id, tool: 'select' });
            }}
          >
            Import texture…
          </Button>
          {brush && (
            <Button small onClick={() => store.set({ materialBrush: null })}>
              Stop painting
            </Button>
          )}
        </div>
      </div>
      <MaterialBrowser inline selected={brush ?? undefined} onPick={(id) => store.set({ materialBrush: id, tool: 'select', create: null, placing: null })} />
    </>
  );
}
