// Property editors for the selected object(s).
import React from 'react';
import { Trash2, Lock, Unlock, Sparkles, Route } from 'lucide-react';
import type { Draft } from 'immer';
import { store, useStore, updateObj } from '../app/store';
import type { RoadSpec, AnyObject, FenceStyle, ObjOf } from '../model/types';
import { Section, Row, Toggle, Select, Slider, LengthInput, NumberInput, TextInput, Segmented, MaterialField, ColorInput, InfoGrid, IconButton, Button } from './kit';
import { TYPE_LABELS } from '../model/defaults';
import { deleteSelection, duplicateSelection, rotateSelection, setLocked, alignSelection } from '../app/commands';
import { pathArea, pathLength, segAt, segLength, segCount } from '../geom/path';
import { isClosedShape } from '../model/transform';
import { fmtArea, fmtLen, fmtVolume, fmtLinear, FT, IN } from '../lib/units';
import { withRoad } from '../model/road';
import { getPlantDef, CONTAINER_SIZES } from '../plants/catalog';
import { PLANT_SYMBOL_LABELS } from '../plants/symbols';
import { getItemDef } from '../items/catalog';
import { MARKUP_SYMBOLS } from '../plan/render';
import { Thumb } from './Library';

const FENCE_STYLES: { value: FenceStyle; label: string }[] = [
  { value: 'privacy', label: 'Privacy' },
  { value: 'board-on-board', label: 'Board on board' },
  { value: 'picket', label: 'Picket' },
  { value: 'horizontal', label: 'Horizontal slat' },
  { value: 'lattice-top', label: 'Lattice top' },
  { value: 'split-rail', label: 'Split rail' },
  { value: 'ranch', label: 'Ranch rail' },
  { value: 'wrought-iron', label: 'Ornamental iron' },
  { value: 'chain-link', label: 'Chain link' },
  { value: 'vinyl', label: 'Vinyl' },
  { value: 'glass', label: 'Glass panel' },
  { value: 'cable', label: 'Cable' },
  { value: 'baluster', label: 'Baluster' },
];

type Up<T extends AnyObject> = (fn: (o: Draft<T>) => void) => void;

export function Properties() {
  const sel = useStore((s) => s.selection);
  const objs = useStore((s) => s.project.objects);
  const items = sel.map((id) => objs.find((o) => o.id === id)).filter(Boolean) as AnyObject[];
  if (!items.length) return null;
  if (items.length > 1) return <MultiProps items={items} />;
  const o = items[0];
  const up: Up<any> = (fn) => updateObj(o.id, fn as any);
  return (
    <div>
      <Section
        id="prop-object"
        title={TYPE_LABELS[o.type] ?? o.type}
        right={
          <span style={{ display: 'flex', gap: 2 }}>
            <IconButton label={o.locked ? 'Unlock' : 'Lock'} onClick={() => setLocked([o.id], !o.locked)}>
              {o.locked ? <Lock size={14} /> : <Unlock size={14} />}
            </IconButton>
            <IconButton label="Delete" onClick={deleteSelection}>
              <Trash2 size={14} />
            </IconButton>
          </span>
        }
      >
        <Row label="Name">
          <TextInput value={o.name ?? ''} placeholder={TYPE_LABELS[o.type]} onChange={(v) => up((d: any) => void (d.name = v || undefined))} />
        </Row>
        <ObjectInfo o={o} />
        <ContextualPopulateActions o={o} />
      </Section>
      <TypeProps o={o} up={up} />
      <SegmentEditor o={o} />
    </div>
  );
}

function ContextualPopulateActions({ o }: { o: AnyObject }) {
  const canAutoPopulate =
    (o.type === 'hardscape' && !o.water && o.kind !== 'pool' && o.kind !== 'spa' && o.kind !== 'pond' && o.kind !== 'stream') ||
    o.type === 'planter';
  const canSpaceAlong =
    'points' in o && Array.isArray((o as any).points) && (o as any).points.length >= 2 && o.type !== 'house';

  if (!canAutoPopulate && !canSpaceAlong) return null;
  return (
    <div className="btn-row" style={{ marginTop: 6 }}>
      {canAutoPopulate && (
        <Button
          small
          variant="primary"
          className="grow"
          icon={<Sparkles size={13} />}
          onClick={() => store.set({ dialog: { kind: 'auto-populate', data: { objectId: o.id } } })}
        >
          Auto-Fill Plants
        </Button>
      )}
      {canSpaceAlong && (
        <Button
          small
          className="grow"
          icon={<Route size={13} />}
          onClick={() => store.set({ dialog: { kind: 'space-along-path', data: { objectId: o.id } } })}
        >
          Space Along
        </Button>
      )}
    </div>
  );
}

function MultiProps({ items }: { items: AnyObject[] }) {
  const counts = new Map<string, number>();
  for (const o of items) counts.set(o.type, (counts.get(o.type) ?? 0) + 1);
  return (
    <Section title={`${items.length} selected`}>
      <div className="panel-sub" style={{ padding: 0 }}>
        {[...counts].map(([t, n]) => `${n} ${TYPE_LABELS[t] ?? t}`).join(', ')}
      </div>
      <div className="btn-row">
        <Button small onClick={duplicateSelection}>
          Duplicate
        </Button>
        <Button small onClick={() => rotateSelection(90)}>
          Rotate 90°
        </Button>
        <Button small variant="danger" onClick={deleteSelection}>
          Delete
        </Button>
      </div>
      <Row label="Align">
        <Select
          value=""
          onChange={(v) => v && alignSelection(v as any)}
          options={[
            { value: '', label: 'Choose…' },
            { value: 'left', label: 'Left edges' },
            { value: 'right', label: 'Right edges' },
            { value: 'top', label: 'Top edges' },
            { value: 'bottom', label: 'Bottom edges' },
            { value: 'hcenter', label: 'Centers (horizontal)' },
            { value: 'vcenter', label: 'Centers (vertical)' },
            { value: 'hdist', label: 'Distribute horizontally' },
            { value: 'vdist', label: 'Distribute vertically' },
          ]}
        />
      </Row>
    </Section>
  );
}

function ObjectInfo({ o }: { o: AnyObject }) {
  const items: [string, React.ReactNode][] = [];
  if ('points' in o && Array.isArray((o as any).points)) {
    const closed = isClosedShape(o);
    const pts = (o as any).points;
    if (closed && o.type !== 'markup') {
      const area = pathArea(pts, (o as any).holes ?? []);
      items.push(['Area', fmtArea(area)]);
      items.push(['Perimeter', fmtLen(pathLength(pts, true))]);
      if (o.type === 'hardscape') {
        items.push(['Volume', fmtVolume(area * (o.followTerrain ? o.thickness : Math.max(o.thickness, o.height)))]);
        if (o.coping.enabled) items.push(['Coping', fmtLinear(pathLength(pts, true))]);
      }
      if (o.type === 'planter') items.push(['Fill volume', fmtVolume(area * Math.max(0.05, Math.abs(o.height) - o.fillDepth))]);
      if (o.type === 'deck') items.push(['Boards', fmtLinear((area / (o.boards.width + o.boards.gap)) * 1.1)]);
    } else items.push(['Length', fmtLen(pathLength(pts, closed))]);
    if (o.type === 'wall') {
      const L = pathLength(pts, o.closed);
      items.push(['Face area', fmtArea(L * o.height)]);
      if (o.kind === 'wall' || o.kind === 'retaining') items.push(['Blocks (16"×8")', String(Math.ceil((L * o.height) / (16 * IN * 8 * IN)))]);
      if (o.kind === 'fence' || o.kind === 'railing') items.push(['Posts', String(Math.ceil(L / o.fence.postSpacing) + 1)]);
    }
  }
  if (o.type === 'stairs') {
    const ok = o.riser >= 4 * IN && o.riser <= 7.75 * IN && o.tread >= 10 * IN;
    items.push(['Total rise', fmtLen(o.steps * o.riser)]);
    items.push(['Total run', fmtLen(o.steps * o.tread)]);
    items.push(['Code check', <span className={ok ? 'ok' : 'warn'}>{ok ? 'Riser and tread OK' : 'Riser 4"–7¾", tread ≥ 10"'}</span>]);
  }
  if (o.type === 'plant') {
    const d = getPlantDef(o.species);
    if (d) {
      items.push(['Mature size', `${fmtLen(d.height)} × ${fmtLen(d.spread)}`]);
      items.push(['Zones', `${d.zones[0]}–${d.zones[1]}`]);
      items.push(['Sun / water', `${d.sun} / ${d.water}`]);
    }
  }
  if (!items.length) return null;
  return <InfoGrid items={items} />;
}

function SegmentEditor({ o }: { o: AnyObject }) {
  const sub = useStore((s) => s.sub);
  if (!sub || !('points' in o) || !Array.isArray((o as any).points)) return null;
  const pts = (o as any).points as { x: number; y: number; b?: number }[];
  if (sub.vertex !== undefined && pts[sub.vertex]) {
    const p = pts[sub.vertex];
    return (
      <Section title={`Point ${sub.vertex + 1}`}>
        <Row label="X">
          <LengthInput value={p.x} onChange={(v) => updateObj(o.id, (d: any) => void (d.points[sub.vertex!].x = v))} />
        </Row>
        <Row label="Y">
          <LengthInput value={p.y} onChange={(v) => updateObj(o.id, (d: any) => void (d.points[sub.vertex!].y = v))} />
        </Row>
        {o.type === 'custom' && (
          <Row label="Point height">
            <LengthInput
              value={o.pointHeights[sub.vertex] ?? 0}
              onChange={(v) =>
                updateObj(o.id, (d: any) => {
                  if (d.pointHeights.length !== d.points.length) d.pointHeights = d.points.map(() => 0);
                  d.pointHeights[sub.vertex!] = v;
                })
              }
            />
          </Row>
        )}
      </Section>
    );
  }
  if (sub.edge !== undefined && sub.edge < segCount(pts as any, isClosedShape(o))) {
    const [a, b] = segAt(pts as any, sub.edge);
    const L = segLength(a, b, a.b);
    return (
      <Section title={`Side ${sub.edge + 1}`}>
        <Row label="Length" hint="Moves the end point along the side">
          <LengthInput
            value={L}
            min={0.05}
            onChange={(v) =>
              updateObj(o.id, (d: any) => {
                const i = sub.edge!;
                const n = d.points.length;
                const A = d.points[i],
                  B = d.points[(i + 1) % n];
                const dl = Math.hypot(B.x - A.x, B.y - A.y) || 1;
                B.x = A.x + ((B.x - A.x) / dl) * v;
                B.y = A.y + ((B.y - A.y) / dl) * v;
              })
            }
          />
        </Row>
        <Row label="Curve">
          <Slider value={a.b ?? 0} min={-1} max={1} step={0.01} onChange={(v) => updateObj(o.id, (d: any) => void (d.points[sub.edge!].b = Math.abs(v) < 0.01 ? undefined : v))} />
        </Row>
      </Section>
    );
  }
  return null;
}

function TypeProps({ o, up }: { o: AnyObject; up: Up<any> }) {
  switch (o.type) {
    case 'house':
      return <HouseProps o={o} up={up} />;
    case 'wall':
      return <WallProps o={o} up={up} />;
    case 'hardscape':
      return <HardscapeProps o={o} up={up} />;
    case 'deck':
      return <DeckProps o={o} up={up} />;
    case 'planter':
      return <PlanterProps o={o} up={up} />;
    case 'custom':
      return <CustomProps o={o} up={up} />;
    case 'pergola':
      return <PergolaProps o={o} up={up} />;
    case 'stairs':
      return <StairsProps o={o} up={up} />;
    case 'kitchen':
      return <KitchenProps o={o} up={up} />;
    case 'plant':
      return <PlantProps o={o} up={up} />;
    case 'item':
      return <ItemProps o={o} up={up} />;
    case 'terrainLine':
      return (
        <Section title="Terrain line">
          <Row label="Elevation">
            <LengthInput value={o.elevation} onChange={(v) => up((d: any) => void (d.elevation = v))} />
          </Row>
          <Row label="Blend distance">
            <LengthInput value={o.radius} min={0.5} onChange={(v) => up((d: any) => void (d.radius = v))} />
          </Row>
          <Row label="Closed loop">
            <Toggle value={o.closed} onChange={(v) => up((d: any) => void (d.closed = v))} />
          </Row>
        </Section>
      );
    case 'terrainPoint':
      return (
        <Section title="Elevation point">
          <Row label="Elevation">
            <LengthInput value={o.elevation} onChange={(v) => up((d: any) => void (d.elevation = v))} />
          </Row>
          <Row label="Blend distance">
            <LengthInput value={o.radius} min={0.5} onChange={(v) => up((d: any) => void (d.radius = v))} />
          </Row>
        </Section>
      );
    case 'propertyLine':
      return (
        <Section title="Property line">
          <Row label="Show bearings">
            <Toggle value={o.showBearings} onChange={(v) => up((d: any) => void (d.showBearings = v))} />
          </Row>
          <Row label="Setback">
            <LengthInput value={o.setback} min={0} onChange={(v) => up((d: any) => void (d.setback = v))} />
          </Row>
          <Row label="Closed">
            <Toggle value={o.closed} onChange={(v) => up((d: any) => void (d.closed = v))} />
          </Row>
        </Section>
      );
    case 'label':
      return (
        <Section title="Label">
          <Row label="Text">
            <TextInput value={o.text} onChange={(v) => up((d: any) => void (d.text = v))} />
          </Row>
          <Row label="Text height">
            <LengthInput value={o.size} min={0.05} onChange={(v) => up((d: any) => void (d.size = v))} />
          </Row>
          <Row label="Color">
            <ColorInput value={o.color} onChange={(v) => up((d: any) => void (d.color = v))} />
          </Row>
          <Row label="Show in 3D">
            <Toggle value={o.show3d} onChange={(v) => up((d: any) => void (d.show3d = v))} />
          </Row>
        </Section>
      );
    case 'markup':
      return <MarkupProps o={o} up={up} />;
    case 'measure':
      return (
        <Section title="3D measurement">
          <InfoGrid
            items={[
              ['Distance', fmtLen(Math.hypot(o.b.x - o.a.x, o.b.y - o.a.y, o.b.z - o.a.z))],
              ['Vertical', fmtLen(Math.abs(o.b.z - o.a.z))],
              ['Horizontal', fmtLen(Math.hypot(o.b.x - o.a.x, o.b.y - o.a.y))],
            ]}
          />
          <Row label="Show in 3D">
            <Toggle value={o.show3d} onChange={(v) => up((d: any) => void (d.show3d = v))} />
          </Row>
        </Section>
      );
    case 'image3d':
      return (
        <Section title="3D image">
          <Row label="Width">
            <LengthInput value={o.width} min={0.1} onChange={(v) => up((d: any) => void ((d.height = (d.height / d.width) * v), (d.width = v)))} />
          </Row>
          <Row label="Elevation">
            <LengthInput value={o.elevation} onChange={(v) => up((d: any) => void (d.elevation = v))} />
          </Row>
          <Row label="Always face camera">
            <Toggle value={o.billboard} onChange={(v) => up((d: any) => void (d.billboard = v))} />
          </Row>
        </Section>
      );
    case 'stringLights':
      return (
        <Section title="String lights">
          <Row label="Hang height">
            <LengthInput value={o.heights[0] ?? 2.4} onChange={(v) => up((d: any) => void (d.heights = d.points.map(() => v)))} />
          </Row>
          <Row label="Sag">
            <LengthInput value={o.sag} min={0} onChange={(v) => up((d: any) => void (d.sag = v))} />
          </Row>
          <Row label="Bulb spacing">
            <LengthInput value={o.spacing} min={0.1} onChange={(v) => up((d: any) => void (d.spacing = v))} />
          </Row>
          <Row label="Bulb">
            <Select value={o.bulb} onChange={(v) => up((d: any) => void (d.bulb = v))} options={[{ value: 'globe', label: 'Globe' }, { value: 'edison', label: 'Edison' }, { value: 'fairy', label: 'Fairy' }]} />
          </Row>
          <Row label="Color">
            <ColorInput value={o.color} onChange={(v) => up((d: any) => void (d.color = v))} />
          </Row>
        </Section>
      );
    case 'section':
      return (
        <Section title="Cross section">
          <Row label="Label">
            <TextInput value={o.label} onChange={(v) => up((d: any) => void (d.label = v))} />
          </Row>
          <Row label="View depth">
            <LengthInput value={o.depth} min={0} onChange={(v) => up((d: any) => void (d.depth = v))} />
          </Row>
        </Section>
      );
    default:
      return null;
  }
}

function ElevationRow({ o, up, field, label }: { o: any; up: Up<any>; field: string; label: string }) {
  return (
    <>
      <Row label={label}>
        <LengthInput value={o[field]} onChange={(v) => up((d: any) => void (d[field] = v))} />
      </Row>
      <Row label="Measured from" hint="Relative: from the existing ground at the shape's center. Absolute: from the site datum.">
        <Segmented value={o.elevationMode} onChange={(v) => up((d: any) => void (d.elevationMode = v))} options={[{ value: 'relative', label: 'Ground' }, { value: 'absolute', label: 'Datum' }]} />
      </Row>
    </>
  );
}

function HouseProps({ o, up }: { o: ObjOf<'house'>; up: Up<ObjOf<'house'>> }) {
  return (
    <>
      <Section title="House">
        <Row label="Wall height">
          <LengthInput value={o.wallHeight} min={0.5} onChange={(v) => up((d) => void (d.wallHeight = v))} />
        </Row>
        <div className="btn-row">
          <Button small onClick={() => up((d) => void ((d.wallHeight = 10 * FT), (d.roofOnly = false)))}>
            One story
          </Button>
          <Button small onClick={() => up((d) => void ((d.wallHeight = 20 * FT), (d.roofOnly = false)))}>
            Two story
          </Button>
          <Button small onClick={() => up((d) => void ((d.roofOnly = true), (d.wallHeight = 9 * FT)))}>
            Roof only
          </Button>
        </div>
        <Row label="Floor above grade">
          <LengthInput value={o.floorHeight} min={0} onChange={(v) => up((d) => void (d.floorHeight = v))} />
        </Row>
        <Row label="Roof only (cover)">
          <Toggle value={o.roofOnly} onChange={(v) => up((d) => void (d.roofOnly = v))} />
        </Row>
        <Row label="Walls">
          <MaterialField value={o.wall} categories={['siding', 'stucco', 'brick', 'wall-stone', 'paint', 'wood']} onChange={(m) => up((d) => void (d.wall = m))} />
        </Row>
        <Row label="Trim">
          <MaterialField value={o.trim} showAdjust={false} categories={['paint', 'wood', 'metal']} onChange={(m) => up((d) => void (d.trim = m))} />
        </Row>
        <Row label="Foundation">
          <MaterialField value={o.foundation} showAdjust={false} categories={['block', 'concrete', 'wall-stone', 'brick']} onChange={(m) => up((d) => void (d.foundation = m))} />
        </Row>
        <Row label="Windows glow at night">
          <Toggle value={o.interiorLights} onChange={(v) => up((d) => void (d.interiorLights = v))} />
        </Row>
      </Section>
      <Section title="Roof">
        <Row label="Style">
          <Select value={o.roof.style} onChange={(v) => up((d) => void (d.roof.style = v))} options={[{ value: 'hip', label: 'Hip' }, { value: 'gable', label: 'Gable' }, { value: 'shed', label: 'Shed' }, { value: 'flat', label: 'Flat' }, { value: 'none', label: 'None' }]} />
        </Row>
        <Row label="Pitch">
          <Select value={String(Math.round(o.roof.pitch * 12))} onChange={(v) => up((d) => void (d.roof.pitch = Number(v) / 12))} options={[2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 14].map((n) => ({ value: String(n), label: `${n}/12` }))} />
        </Row>
        <Row label="Overhang">
          <LengthInput value={o.roof.overhang} min={0} onChange={(v) => up((d) => void (d.roof.overhang = v))} />
        </Row>
        <Row label="Roofing">
          <MaterialField value={o.roofMat} categories={['roofing']} onChange={(m) => up((d) => void (d.roofMat = m))} />
        </Row>
        {(o.roof.style === 'hip' || o.roof.style === 'gable') && (
          <Row label="Gable ends on" hint="Choose wall sides that get a gable end">
            <span className="btn-row">
              {o.points.map((_, i) => {
                const on = o.roof.gableEdges.includes(i);
                return (
                  <Button key={i} small active={on} onClick={() => up((d) => void (d.roof.gableEdges = on ? d.roof.gableEdges.filter((e) => e !== i) : [...d.roof.gableEdges, i]))}>
                    {i + 1}
                  </Button>
                );
              })}
            </span>
          </Row>
        )}
        {o.roof.style === 'shed' && (
          <Row label="Low side">
            <Select value={String(o.roof.shedEdge)} onChange={(v) => up((d) => void (d.roof.shedEdge = Number(v)))} options={o.points.map((_, i) => ({ value: String(i), label: `Side ${i + 1}` }))} />
          </Row>
        )}
        {o.roof.style === 'flat' && (
          <Row label="Parapet">
            <LengthInput value={o.roof.parapet} min={0} onChange={(v) => up((d) => void (d.roof.parapet = v))} />
          </Row>
        )}
      </Section>
      {o.openings.length > 0 && (
        <Section title={`Doors & windows (${o.openings.length})`}>
          {o.openings.map((op, i) => (
            <div key={op.id} style={{ borderBottom: '1px solid var(--border)', paddingBottom: 6, display: 'flex', flexDirection: 'column', gap: 5 }}>
              <Row label={`${i + 1}. ${op.kind}`}>
                <span className="btn-row">
                  <IconButton label="Remove" onClick={() => up((d) => void d.openings.splice(i, 1))}>
                    <Trash2 size={14} />
                  </IconButton>
                </span>
              </Row>
              <Row label="Width">
                <LengthInput value={op.width} min={0.3} onChange={(v) => up((d) => void (d.openings[i].width = v))} />
              </Row>
              <Row label="Height">
                <LengthInput value={op.height} min={0.3} onChange={(v) => up((d) => void (d.openings[i].height = v))} />
              </Row>
              <Row label="Sill">
                <LengthInput value={op.sill} min={0} onChange={(v) => up((d) => void (d.openings[i].sill = v))} />
              </Row>
              <Row label="From corner">
                <LengthInput value={op.offset} min={0} onChange={(v) => up((d) => void (d.openings[i].offset = v))} />
              </Row>
              <Row label="Recess">
                <LengthInput small value={op.recess ?? o.wallThickness * 0.35} min={0.01} onChange={(v) => up((d) => void (d.openings[i].recess = v))} />
              </Row>
              <Row label="Color">
                <ColorInput value={op.color ?? '#ffffff'} onChange={(v) => up((d) => void (d.openings[i].color = v))} />
              </Row>
              {op.sill > 0 && (
                <Row label="Shutters">
                  <Toggle value={!!op.shutters} onChange={(v) => up((d) => void (d.openings[i].shutters = v))} />
                </Row>
              )}
            </div>
          ))}
        </Section>
      )}
    </>
  );
}

function WallProps({ o, up }: { o: ObjOf<'wall'>; up: Up<ObjOf<'wall'>> }) {
  const fence = o.kind === 'fence' || o.kind === 'railing';
  return (
    <>
      <Section title={o.kind === 'hedge' ? 'Hedge' : fence ? 'Fence / railing' : 'Wall'}>
        <Row label="Type">
          <Select value={o.kind} onChange={(v) => up((d) => void (d.kind = v))} options={[{ value: 'wall', label: 'Wall' }, { value: 'retaining', label: 'Retaining wall' }, { value: 'fence', label: 'Fence' }, { value: 'railing', label: 'Railing' }, { value: 'hedge', label: 'Hedge' }]} />
        </Row>
        <Row label="Height">
          <LengthInput value={o.height} min={0.05} onChange={(v) => up((d) => void (d.height = v))} />
        </Row>
        {!fence && (
          <Row label="Width">
            <LengthInput value={o.thickness} min={0.05} onChange={(v) => up((d) => void (d.thickness = v))} />
          </Row>
        )}
        <Row label="Follow terrain">
          <Segmented value={o.follow} onChange={(v) => up((d) => void (d.follow = v))} options={[{ value: 'step', label: 'Step' }, { value: 'slope', label: 'Slope' }, { value: 'level', label: 'Level' }]} />
        </Row>
        {o.follow === 'step' && (
          <Row label="Step length">
            <LengthInput value={o.stepLength} min={0.6} onChange={(v) => up((d) => void (d.stepLength = v))} />
          </Row>
        )}
        <Row label="Line position">
          <Segmented value={o.align} onChange={(v) => up((d) => void (d.align = v))} options={[{ value: 'left', label: 'Left' }, { value: 'center', label: 'Center' }, { value: 'right', label: 'Right' }]} />
        </Row>
        <Row label="Closed loop">
          <Toggle value={o.closed} onChange={(v) => up((d) => void (d.closed = v))} />
        </Row>
        {!fence && o.kind !== 'hedge' && (
          <Row label="Material">
            <MaterialField value={o.material} categories={['wall-stone', 'block', 'brick', 'stucco', 'concrete', 'natural-stone', 'wood']} onChange={(m) => up((d) => void (d.material = m))} />
          </Row>
        )}
        {fence && (
          <>
            <Row label="Style">
              <Select value={o.fence.style} onChange={(v) => up((d) => void (d.fence.style = v))} options={FENCE_STYLES} />
            </Row>
            <Row label="Post spacing">
              <LengthInput value={o.fence.postSpacing} min={0.5} onChange={(v) => up((d) => void (d.fence.postSpacing = v))} />
            </Row>
            <Row label="Post size">
              <LengthInput small value={o.fence.postSize} min={0.03} onChange={(v) => up((d) => void (d.fence.postSize = v))} />
            </Row>
            <Row label="Color">
              <ColorInput value={o.fence.color} onChange={(v) => up((d) => void (d.fence.color = v))} />
            </Row>
            <Row label="Wood">
              <MaterialField value={o.fence.material} showAdjust={false} categories={['wood', 'wood-decking', 'composite-decking', 'paint', 'metal']} onChange={(m) => up((d) => void (d.fence.material = m))} />
            </Row>
          </>
        )}
      </Section>
      {!fence && o.kind !== 'hedge' && (
        <Section title="Wall cap" defaultOpen={o.cap.enabled}>
          <Row label="Cap">
            <Toggle value={o.cap.enabled} onChange={(v) => up((d) => void (d.cap.enabled = v))} />
          </Row>
          {o.cap.enabled && (
            <>
              <Row label="Overhang">
                <LengthInput small value={o.cap.overhang} min={0} onChange={(v) => up((d) => void (d.cap.overhang = v))} />
              </Row>
              <Row label="Thickness">
                <LengthInput small value={o.cap.height} min={0.01} onChange={(v) => up((d) => void (d.cap.height = v))} />
              </Row>
              <Row label="Material">
                <MaterialField value={o.cap.material} showAdjust={false} onChange={(m) => up((d) => void (d.cap.material = m))} />
              </Row>
            </>
          )}
        </Section>
      )}
      {o.kind !== 'hedge' && (
        <Section title="Pillars" defaultOpen={o.pillars.enabled}>
          <Row label="Pillars">
            <Toggle value={o.pillars.enabled} onChange={(v) => up((d) => void (d.pillars.enabled = v))} />
          </Row>
          {o.pillars.enabled && (
            <>
              <Row label="Width">
                <LengthInput small value={o.pillars.width} min={0.1} onChange={(v) => up((d) => void (d.pillars.width = v))} />
              </Row>
              <Row label="Extra height">
                <LengthInput small value={o.pillars.extra} min={0} onChange={(v) => up((d) => void (d.pillars.extra = v))} />
              </Row>
              <Row label="Spacing">
                <LengthInput value={o.pillars.spacing} min={0.8} onChange={(v) => up((d) => void (d.pillars.spacing = v))} />
              </Row>
              <Row label="Round">
                <Toggle value={o.pillars.round} onChange={(v) => up((d) => void (d.pillars.round = v))} />
              </Row>
              <Row label="Cap style">
                <Select value={o.pillars.cap} onChange={(v) => up((d) => void (d.pillars.cap = v))} options={[{ value: 'flat', label: 'Flat' }, { value: 'pyramid', label: 'Pyramid' }, { value: 'ball', label: 'Ball' }, { value: 'light', label: 'Lantern' }, { value: 'none', label: 'None' }]} />
              </Row>
              <Row label="Material">
                <MaterialField value={o.pillars.material} showAdjust={false} onChange={(m) => up((d) => void (d.pillars.material = m))} />
              </Row>
            </>
          )}
        </Section>
      )}
      {o.kind === 'retaining' && (
        <Section title="Retaining">
          <Row label="Backfill terrain">
            <Toggle value={o.retain.backfill} onChange={(v) => up((d) => void (d.retain.backfill = v))} />
          </Row>
          <Row label="High side">
            <Segmented value={o.retain.side} onChange={(v) => up((d) => void (d.retain.side = v))} options={[{ value: 'left', label: 'Left' }, { value: 'right', label: 'Right' }]} />
          </Row>
          <Row label="Backfill distance">
            <LengthInput value={o.retain.distance} min={0.3} onChange={(v) => up((d) => void (d.retain.distance = v))} />
          </Row>
        </Section>
      )}
      {o.gates.length > 0 && (
        <Section title={`Gates (${o.gates.length})`}>
          {o.gates.map((g, i) => (
            <div key={g.id} style={{ display: 'flex', flexDirection: 'column', gap: 5 }}>
              <Row label={`Gate ${i + 1}`}>
                <Select value={g.style} onChange={(v) => up((d) => void (d.gates[i].style = v))} options={[{ value: 'single', label: 'Single' }, { value: 'double', label: 'Double' }, { value: 'arched', label: 'Arched' }, { value: 'opening', label: 'Opening only' }]} />
                <IconButton label="Remove" onClick={() => up((d) => void d.gates.splice(i, 1))}>
                  <Trash2 size={14} />
                </IconButton>
              </Row>
              <Row label="Width">
                <LengthInput value={g.width} min={0.4} onChange={(v) => up((d) => void (d.gates[i].width = v))} />
              </Row>
            </div>
          ))}
        </Section>
      )}
    </>
  );
}

function HardscapeProps({ o, up }: { o: ObjOf<'hardscape'>; up: Up<ObjOf<'hardscape'>> }) {
  const isWater = !!o.water || o.kind === 'pool' || o.kind === 'spa' || o.kind === 'pond' || o.kind === 'stream';
  const ensureWater = (d: ObjOf<'hardscape'>) => {
    if (!d.water) {
      d.water = {
        kind: (d.kind === 'pool' || d.kind === 'spa' || d.kind === 'pond' || d.kind === 'stream' ? d.kind : 'pool') as any,
        depth: d.kind === 'pool' ? 1.5 : d.kind === 'spa' ? 0.9 : 0.7,
        waterLevel: 0.14,
        waterColor: d.kind === 'pond' || d.kind === 'stream' ? '#2c6b68' : '#2a9fd6',
      };
    }
    return d.water;
  };
  // Roads (the Road Centerline tool, or Landscape Logics for Mac): the same settings as there; the outline follows.
  const road = o.road;
  const setRoad = (patch: Partial<RoadSpec>) =>
    up((d) => {
      if (!road) return;
      const next = withRoad(o, { ...road, ...patch });
      d.road = next.road as any;
      d.points = next.points as any;
    });
  return (
    <>
      {road && (
        <Section title="Road">
          <Row label="Lanes">
            <NumberInput value={road.laneCount} min={1} max={8} step={1} onChange={(v) => setRoad({ laneCount: Math.round(Math.min(8, Math.max(1, v))) })} />
          </Row>
          <Row label="Lane width">
            <LengthInput value={road.laneWidth} onChange={(v) => setRoad({ laneWidth: Math.min(8, Math.max(0.7, v)) })} />
          </Row>
          <Row label="Shoulder">
            <LengthInput value={road.shoulder} onChange={(v) => setRoad({ shoulder: Math.min(5, Math.max(0, v)) })} />
          </Row>
          <Row label="Sidewalk">
            <LengthInput value={road.sidewalk} onChange={(v) => setRoad({ sidewalk: Math.min(5, Math.max(0, v)) })} />
          </Row>
          <Row label="Raised curb">
            <Toggle value={road.curb} onChange={(v) => setRoad({ curb: v })} />
          </Row>
          <Row label="Lane marking">
            <Select
              value={road.marking}
              onChange={(v) => setRoad({ marking: v })}
              options={[
                { value: 'none', label: 'None' },
                { value: 'dashed', label: 'Dashed' },
                { value: 'solid', label: 'Solid' },
                { value: 'double', label: 'Double' },
              ]}
            />
          </Row>
          <Row label="Crosswalk at end">
            <Toggle value={road.crosswalk} onChange={(v) => setRoad({ crosswalk: v })} />
          </Row>
        </Section>
      )}
      <Section title={isWater ? 'Water Feature' : 'Hardscape'}>
        <Row label="Kind">
          <Select
            value={o.kind}
            onChange={(v) =>
              up((d) => {
                d.kind = v;
                if (v === 'pool' || v === 'spa' || v === 'pond' || v === 'stream') {
                  const wf = ensureWater(d);
                  wf.kind = v;
                } else {
                  d.water = undefined;
                }
              })
            }
            options={['patio', 'walkway', 'driveway', 'step', 'lawn', 'bed', 'gravel', 'kitchen', 'pool', 'spa', 'pond', 'stream', 'other'].map((k) => ({ value: k as any, label: k[0].toUpperCase() + k.slice(1) }))}
          />
        </Row>
        {isWater && (
          <>
            <Row label="Depth">
              <LengthInput value={o.water?.depth ?? 1.5} min={0.2} onChange={(v) => up((d) => void (ensureWater(d).depth = v))} />
            </Row>
            <Row label="Water level">
              <LengthInput small value={o.water?.waterLevel ?? 0.14} min={0.02} onChange={(v) => up((d) => void (ensureWater(d).waterLevel = v))} />
            </Row>
            <Row label="Water tint">
              <ColorInput value={o.water?.waterColor ?? '#2a9fd6'} onChange={(v) => up((d) => void (ensureWater(d).waterColor = v))} />
            </Row>
            <Row label="Entry stairs">
              <Toggle value={!!o.water?.stairs} onChange={(v) => up((d) => void (ensureWater(d).stairs = v))} />
            </Row>
            <Row label="Spillover weir">
              <Toggle value={!!o.water?.spillover} onChange={(v) => up((d) => void (ensureWater(d).spillover = v))} />
            </Row>
            <Row label="Spa jets">
              <Toggle value={!!o.water?.jets} onChange={(v) => up((d) => void (ensureWater(d).jets = v))} />
            </Row>
            <Row label="Underwater lights">
              <Toggle value={!!o.water?.lighting} onChange={(v) => up((d) => void (ensureWater(d).lighting = v))} />
            </Row>
            {o.water?.lighting && (
              <Row label="Light color">
                <ColorInput value={o.water?.lightColor ?? '#7be3ff'} onChange={(v) => up((d) => void (ensureWater(d).lightColor = v))} />
              </Row>
            )}
          </>
        )}
        <Row label="Follow terrain">
          <Toggle value={o.followTerrain} onChange={(v) => up((d) => void (d.followTerrain = v))} label={o.followTerrain ? 'slopes with ground' : 'level surface'} />
        </Row>
        <ElevationRow o={o} up={up} field="height" label={o.followTerrain ? 'Above ground' : 'Height'} />
        <Row label="Slab thickness">
          <LengthInput small value={o.thickness} min={0.02} onChange={(v) => up((d) => void (d.thickness = v))} />
        </Row>
        {!o.followTerrain && (
          <Row label="Grade around" hint="Distance over which the surrounding ground is graded to meet this level surface">
            <LengthInput value={o.grade} min={0} onChange={(v) => up((d) => void (d.grade = v))} />
          </Row>
        )}
        <Row label="Surface">
          <MaterialField value={o.surface} onChange={(m) => up((d) => void (d.surface = m))} />
        </Row>
        <Row label="Sides">
          <MaterialField value={o.sides ?? o.surface} showAdjust={false} onChange={(m) => up((d) => void (d.sides = m))} />
        </Row>
      </Section>
      <Section title="Coping / border" defaultOpen={o.coping.enabled}>
        <Row label="Coping">
          <Toggle value={o.coping.enabled} onChange={(v) => up((d) => void (d.coping.enabled = v))} />
        </Row>
        {o.coping.enabled && (
          <>
            <Row label="Width">
              <LengthInput small value={o.coping.width} min={0.02} onChange={(v) => up((d) => void (d.coping.width = v))} />
            </Row>
            <Row label="Lip overhang">
              <LengthInput small value={o.coping.lip} min={0} onChange={(v) => up((d) => void (d.coping.lip = v))} />
            </Row>
            <Row label="Raise">
              <LengthInput small value={o.coping.raise} onChange={(v) => up((d) => void (d.coping.raise = v))} />
            </Row>
            <Row label="Material">
              <MaterialField value={o.coping.material} onChange={(m) => up((d) => void (d.coping.material = m))} />
            </Row>
          </>
        )}
      </Section>
      <Section title="Scoring & railing" defaultOpen={false}>
        <Row label="Score grid">
          <LengthInput value={o.scoring.grid} min={0} onChange={(v) => up((d) => void (d.scoring.grid = v))} />
        </Row>
        <Row label="Grid angle">
          <NumberInput value={o.scoring.gridAngle} step={15} suffix="°" onChange={(v) => up((d) => void (d.scoring.gridAngle = v))} />
        </Row>
        {o.scoring.lines.length > 0 && (
          <Button small onClick={() => up((d) => void (d.scoring.lines = []))}>
            Clear {o.scoring.lines.length} score lines
          </Button>
        )}
        <Row label="Railing">
          <Toggle value={o.railing.enabled} onChange={(v) => up((d) => void (d.railing.enabled = v))} />
        </Row>
        {o.railing.enabled && (
          <>
            <Row label="Style">
              <Select value={o.railing.style} onChange={(v) => up((d) => void (d.railing.style = v))} options={FENCE_STYLES} />
            </Row>
            <Row label="Color">
              <ColorInput value={o.railing.color} onChange={(v) => up((d) => void (d.railing.color = v))} />
            </Row>
          </>
        )}
      </Section>
    </>
  );
}

function DeckProps({ o, up }: { o: ObjOf<'deck'>; up: Up<ObjOf<'deck'>> }) {
  return (
    <>
      <Section title="Wood deck">
        <ElevationRow o={o} up={up} field="height" label="Deck height" />
        <Row label="Boards">
          <MaterialField value={o.boards.material} showAdjust={false} categories={['wood-decking', 'composite-decking']} onChange={(m) => up((d) => void (d.boards.material = m))} />
        </Row>
        <Row label="Board direction">
          <NumberInput value={o.boards.angle} step={15} suffix="°" onChange={(v) => up((d) => void (d.boards.angle = v))} />
        </Row>
        <Row label="Board width">
          <LengthInput small value={o.boards.width} min={0.05} onChange={(v) => up((d) => void (d.boards.width = v))} />
        </Row>
        <Row label="Gap">
          <LengthInput small value={o.boards.gap} min={0} onChange={(v) => up((d) => void (d.boards.gap = v))} />
        </Row>
        <Row label="Picture frame">
          <Toggle value={o.boards.pictureFrame} onChange={(v) => up((d) => void (d.boards.pictureFrame = v))} />
        </Row>
      </Section>
      <Section title="Framing" defaultOpen={false}>
        <Row label="Joist spacing">
          <Select value={String(Math.round(o.framing.joistSpacing / IN))} onChange={(v) => up((d) => void (d.framing.joistSpacing = Number(v) * IN))} options={[12, 16, 24].map((n) => ({ value: String(n), label: `${n}" on center` }))} />
        </Row>
        <Row label="Joist depth">
          <LengthInput small value={o.framing.joistDepth} min={0.1} onChange={(v) => up((d) => void (d.framing.joistDepth = v))} />
        </Row>
        <Row label="Post spacing">
          <LengthInput value={o.framing.postSpacing} min={0.6} onChange={(v) => up((d) => void (d.framing.postSpacing = v))} />
        </Row>
        <Row label="Post size">
          <LengthInput small value={o.framing.postSize} min={0.05} onChange={(v) => up((d) => void (d.framing.postSize = v))} />
        </Row>
        <Row label="Fascia">
          <Toggle value={o.fascia.enabled} onChange={(v) => up((d) => void (d.fascia.enabled = v))} />
        </Row>
        <Row label="Skirt">
          <Toggle value={o.skirt.enabled} onChange={(v) => up((d) => void (d.skirt.enabled = v))} />
        </Row>
        {o.skirt.enabled && (
          <Row label="Skirt material">
            <MaterialField value={o.skirt.material} showAdjust={false} onChange={(m) => up((d) => void (d.skirt.material = m))} />
          </Row>
        )}
      </Section>
      <Section title="Railing & stairs">
        <Row label="Railing">
          <Toggle value={o.railing.enabled} onChange={(v) => up((d) => void (d.railing.enabled = v))} />
        </Row>
        {o.railing.enabled && (
          <>
            <Row label="Style">
              <Select value={o.railing.style} onChange={(v) => up((d) => void (d.railing.style = v))} options={FENCE_STYLES} />
            </Row>
            <Row label="Height">
              <LengthInput value={o.railing.height} min={0.5} onChange={(v) => up((d) => void (d.railing.height = v))} />
            </Row>
            <Row label="Color">
              <ColorInput value={o.railing.color} onChange={(v) => up((d) => void (d.railing.color = v))} />
            </Row>
            <Row label="Sides without railing">
              <span className="btn-row">
                {o.points.map((_, i) => {
                  const off = o.railing.skipEdges.includes(i);
                  return (
                    <Button key={i} small active={off} onClick={() => up((d) => void (d.railing.skipEdges = off ? d.railing.skipEdges.filter((e) => e !== i) : [...d.railing.skipEdges, i]))}>
                      {i + 1}
                    </Button>
                  );
                })}
              </span>
            </Row>
          </>
        )}
        {o.stairs.map((st, i) => (
          <Row key={st.id} label={`Stairs ${i + 1}`}>
            <LengthInput value={st.width} min={0.6} onChange={(v) => up((d) => void (d.stairs[i].width = v))} />
            <IconButton label="Remove" onClick={() => up((d) => void d.stairs.splice(i, 1))}>
              <Trash2 size={14} />
            </IconButton>
          </Row>
        ))}
      </Section>
    </>
  );
}

function PlanterProps({ o, up }: { o: ObjOf<'planter'>; up: Up<ObjOf<'planter'>> }) {
  return (
    <>
      <Section title="Planter">
        <Row label="Height" hint="Negative values cut the planter into the ground">
          <LengthInput value={o.height} onChange={(v) => up((d) => void (d.height = v))} />
        </Row>
        <Row label="Follow terrain">
          <Toggle value={o.followTerrain} onChange={(v) => up((d) => void (d.followTerrain = v))} />
        </Row>
        <Row label="Wall width">
          <LengthInput small value={o.wallThickness} min={0.03} onChange={(v) => up((d) => void (d.wallThickness = v))} />
        </Row>
        <Row label="Wall">
          <MaterialField value={o.wall} onChange={(m) => up((d) => void (d.wall = m))} />
        </Row>
        <Row label="Fill">
          <MaterialField value={o.fill} showAdjust={false} categories={['mulch', 'soil', 'gravel', 'grass', 'sand']} onChange={(m) => up((d) => void (d.fill = m))} />
        </Row>
        <Row label="Fill below top">
          <LengthInput small value={o.fillDepth} min={0} onChange={(v) => up((d) => void (d.fillDepth = v))} />
        </Row>
        <Row label="Cap">
          <Toggle value={o.cap.enabled} onChange={(v) => up((d) => void (d.cap.enabled = v))} />
        </Row>
        {o.cap.enabled && (
          <Row label="Cap material">
            <MaterialField value={o.cap.material} showAdjust={false} onChange={(m) => up((d) => void (d.cap.material = m))} />
          </Row>
        )}
      </Section>
      <Section title="Curb / edging" defaultOpen={o.curb.enabled}>
        <Row label="Curb">
          <Toggle value={o.curb.enabled} onChange={(v) => up((d) => void (d.curb.enabled = v))} />
        </Row>
        {o.curb.enabled && (
          <>
            <Row label="Width">
              <LengthInput small value={o.curb.width} min={0.02} onChange={(v) => up((d) => void (d.curb.width = v))} />
            </Row>
            <Row label="Height">
              <LengthInput small value={o.curb.height} min={0} onChange={(v) => up((d) => void (d.curb.height = v))} />
            </Row>
            <Row label="Sunken">
              <LengthInput small value={o.curb.sunken} min={0} onChange={(v) => up((d) => void (d.curb.sunken = v))} />
            </Row>
            <Row label="Position">
              <Segmented value={o.curb.inside ? 'in' : 'out'} onChange={(v) => up((d) => void (d.curb.inside = v === 'in'))} options={[{ value: 'in', label: 'Inside' }, { value: 'out', label: 'Outside' }]} />
            </Row>
            <Row label="Material">
              <MaterialField value={o.curb.material} showAdjust={false} onChange={(m) => up((d) => void (d.curb.material = m))} />
            </Row>
          </>
        )}
      </Section>
    </>
  );
}

function CustomProps({ o, up }: { o: ObjOf<'custom'>; up: Up<ObjOf<'custom'>> }) {
  return (
    <Section title="Custom shape">
      <Row label="Height">
        <LengthInput value={o.height} min={0.01} onChange={(v) => up((d) => void (d.height = v))} />
      </Row>
      <ElevationRow o={o} up={up} field="elevation" label="Elevation" />
      <Row label="Tilt (stand up)">
        <NumberInput value={o.tilt.x} step={15} suffix="°" onChange={(v) => up((d) => void (d.tilt.x = v))} />
      </Row>
      <Row label="Tilt sideways">
        <NumberInput value={o.tilt.y} step={15} suffix="°" onChange={(v) => up((d) => void (d.tilt.y = v))} />
      </Row>
      <Row label="Edge">
        <Segmented value={o.edge.profile} onChange={(v) => up((d) => void (d.edge.profile = v))} options={[{ value: 'square', label: 'Square' }, { value: 'bevel', label: 'Bevel' }, { value: 'bullnose', label: 'Bullnose' }]} />
      </Row>
      {o.edge.profile !== 'square' && (
        <Row label="Edge size">
          <LengthInput small value={o.edge.size} min={0.005} onChange={(v) => up((d) => void (d.edge.size = v))} />
        </Row>
      )}
      <Row label="Material">
        <MaterialField value={o.material} onChange={(m) => up((d) => void (d.material = m))} />
      </Row>
      <Row label="Sides">
        <MaterialField value={o.sideMaterial ?? o.material} showAdjust={false} onChange={(m) => up((d) => void (d.sideMaterial = m))} />
      </Row>
      <Row label="Fire feature">
        <Toggle value={!!o.fire} onChange={(v) => up((d) => void (d.fire = v))} />
      </Row>
      <div className="tip">Select a point (blue square) to give it its own height for sloped tops and ramps.</div>
    </Section>
  );
}

function PergolaProps({ o, up }: { o: ObjOf<'pergola'>; up: Up<ObjOf<'pergola'>> }) {
  return (
    <>
      <Section title="Pergola">
        <Row label="Clear height">
          <LengthInput value={o.height} min={1.5} onChange={(v) => up((d) => void (d.height = v))} />
        </Row>
        <Row label="Rafter direction">
          <NumberInput value={o.angle} step={15} suffix="°" onChange={(v) => up((d) => void (d.angle = v))} />
        </Row>
        <Row label="Material">
          <MaterialField value={o.material} showAdjust={false} categories={['wood', 'metal', 'paint', 'wood-decking']} onChange={(m) => up((d) => void (d.material = m))} />
        </Row>
        <Row label="Attached side">
          <Select value={String(o.posts.attachedEdge)} onChange={(v) => up((d) => void (d.posts.attachedEdge = Number(v)))} options={[{ value: '-1', label: 'Freestanding' }, ...o.points.map((_, i) => ({ value: String(i), label: `Side ${i + 1}` }))]} />
        </Row>
      </Section>
      <Section title="Members" defaultOpen={false}>
        <Row label="Post size">
          <LengthInput small value={o.posts.size} min={0.05} onChange={(v) => up((d) => void (d.posts.size = v))} />
        </Row>
        <Row label="Post spacing">
          <LengthInput value={o.posts.spacing} min={1} onChange={(v) => up((d) => void (d.posts.spacing = v))} />
        </Row>
        <Row label="Round posts">
          <Toggle value={o.posts.round} onChange={(v) => up((d) => void (d.posts.round = v))} />
        </Row>
        <Row label="Double beams">
          <Toggle value={o.beams.double} onChange={(v) => up((d) => void (d.beams.double = v))} />
        </Row>
        <Row label="Beam depth">
          <LengthInput small value={o.beams.depth} min={0.05} onChange={(v) => up((d) => void (d.beams.depth = v))} />
        </Row>
        <Row label="Rafter spacing">
          <LengthInput small value={o.rafters.spacing} min={0.1} onChange={(v) => up((d) => void (d.rafters.spacing = v))} />
        </Row>
        <Row label="Rafter overhang">
          <LengthInput small value={o.rafters.overhang} min={0} onChange={(v) => up((d) => void (d.rafters.overhang = v))} />
        </Row>
        <Row label="Top slats">
          <Toggle value={o.slats.enabled} onChange={(v) => up((d) => void (d.slats.enabled = v))} />
        </Row>
        {o.slats.enabled && (
          <Row label="Slat spacing">
            <LengthInput small value={o.slats.spacing} min={0.03} onChange={(v) => up((d) => void (d.slats.spacing = v))} />
          </Row>
        )}
      </Section>
      <Section title="Cover">
        <Row label="Cover">
          <Select value={o.cover.kind} onChange={(v) => up((d) => void (d.cover.kind = v))} options={[{ value: 'none', label: 'Open' }, { value: 'solid', label: 'Solid roof' }, { value: 'louvers', label: 'Louvers' }, { value: 'polycarbonate', label: 'Polycarbonate' }, { value: 'shade-cloth', label: 'Shade cloth' }]} />
        </Row>
        <Row label="Slope">
          <NumberInput value={o.cover.tilt} step={1} min={0} max={30} suffix="°" onChange={(v) => up((d) => void (d.cover.tilt = v))} />
        </Row>
        {o.cover.kind === 'louvers' && (
          <Row label="Louver angle">
            <Slider value={o.cover.louverAngle} min={0} max={90} step={5} onChange={(v) => up((d) => void (d.cover.louverAngle = v))} />
          </Row>
        )}
        {o.cover.kind === 'solid' && (
          <Row label="Roofing">
            <MaterialField value={o.cover.material} showAdjust={false} categories={['roofing', 'metal']} onChange={(m) => up((d) => void (d.cover.material = m))} />
          </Row>
        )}
      </Section>
    </>
  );
}

function StairsProps({ o, up }: { o: ObjOf<'stairs'>; up: Up<ObjOf<'stairs'>> }) {
  return (
    <Section title="Steps">
      <Row label="Steps">
        <NumberInput value={o.steps} min={1} max={40} onChange={(v) => up((d) => void ((d.steps = Math.round(v)), (d.topElevation = Math.round(v) * d.riser)))} />
      </Row>
      <Row label="Riser">
        <LengthInput small value={o.riser} min={0.05} onChange={(v) => up((d) => void ((d.riser = v), (d.topElevation = d.steps * v)))} />
      </Row>
      <Row label="Tread">
        <LengthInput small value={o.tread} min={0.15} onChange={(v) => up((d) => void (d.tread = v))} />
      </Row>
      <Row label="Width">
        <LengthInput value={o.width} min={0.4} onChange={(v) => up((d) => void (d.width = v))} />
      </Row>
      <ElevationRow o={o} up={up} field="topElevation" label="Top height" />
      <Row label="Curved sweep">
        <NumberInput value={o.sweep} min={0} max={270} step={15} suffix="°" onChange={(v) => up((d) => void (d.sweep = v))} />
      </Row>
      {o.sweep > 0 && (
        <Row label="Inner radius">
          <LengthInput value={o.radius} min={0.2} onChange={(v) => up((d) => void (d.radius = v))} />
        </Row>
      )}
      <Row label="Material">
        <MaterialField value={o.material} onChange={(m) => up((d) => void (d.material = m))} />
      </Row>
      <Row label="Side walls">
        <Select value={o.sides.kind} onChange={(v) => up((d) => void (d.sides.kind = v))} options={[{ value: 'none', label: 'None' }, { value: 'wall', label: 'Cheek walls' }, { value: 'stringer', label: 'Stepped' }]} />
      </Row>
      <Row label="Railing">
        <Toggle value={o.railing.enabled} onChange={(v) => up((d) => void (d.railing.enabled = v))} />
      </Row>
      {o.railing.enabled && (
        <Row label="Railing style">
          <Select value={o.railing.style} onChange={(v) => up((d) => void (d.railing.style = v))} options={FENCE_STYLES} />
        </Row>
      )}
    </Section>
  );
}

function KitchenProps({ o, up }: { o: ObjOf<'kitchen'>; up: Up<ObjOf<'kitchen'>> }) {
  return (
    <Section title="Kitchen island">
      <Row label="Counter height">
        <LengthInput value={o.height} min={0.3} onChange={(v) => up((d) => void (d.height = v))} />
      </Row>
      <Row label="Depth">
        <LengthInput value={o.depth} min={0.3} onChange={(v) => up((d) => void (d.depth = v))} />
      </Row>
      <Row label="Counter side">
        <Segmented value={o.side} onChange={(v) => up((d) => void (d.side = v))} options={[{ value: 'left', label: 'Left' }, { value: 'right', label: 'Right' }]} />
      </Row>
      <Row label="Overhang">
        <LengthInput small value={o.overhang} min={0} onChange={(v) => up((d) => void (d.overhang = v))} />
      </Row>
      <Row label="Base">
        <MaterialField value={o.base} onChange={(m) => up((d) => void (d.base = m))} />
      </Row>
      <Row label="Countertop">
        <MaterialField value={o.counter} showAdjust={false} categories={['countertop', 'natural-stone', 'concrete', 'tile']} onChange={(m) => up((d) => void (d.counter = m))} />
      </Row>
      <Row label="Raised bar">
        <Toggle value={o.bar.enabled} onChange={(v) => up((d) => void (d.bar.enabled = v))} />
      </Row>
      {o.bar.enabled && (
        <Row label="Bar height">
          <LengthInput value={o.bar.height} min={o.height} onChange={(v) => up((d) => void (d.bar.height = v))} />
        </Row>
      )}
    </Section>
  );
}

function PlantProps({ o, up }: { o: ObjOf<'plant'>; up: Up<ObjOf<'plant'>> }) {
  const def = getPlantDef(o.species);
  return (
    <Section title={def?.common ?? 'Plant'}>
      <div style={{ display: 'flex', gap: 10, alignItems: 'center' }}>
        <div className="lib-thumb">
          <Thumb kind="plant" id={o.species} />
        </div>
        <div style={{ fontSize: 12, lineHeight: 1.5 }}>
          <i>{def?.botanical}</i>
          <br />
          {def && `${def.evergreen ? 'Evergreen' : 'Deciduous'} · ${def.category}`}
        </div>
      </div>
      <Row label="Size">
        <Slider value={o.scale} min={0.1} max={2} step={0.05} format={(v) => Math.round(v * 100) + '%'} onChange={(v) => up((d) => void (d.scale = v))} />
      </Row>
      <Row label="Crown width">
        <Slider value={o.crownScale ?? 1} min={0.4} max={2} step={0.05} format={(v) => Math.round(v * 100) + '%'} onChange={(v) => up((d) => void (d.crownScale = v))} />
      </Row>
      <Row label="Container">
        <Select value={o.container} onChange={(v) => up((d) => void (d.container = v))} options={CONTAINER_SIZES.map((c) => ({ value: c.id, label: c.label }))} />
      </Row>
      <Row label="Plan symbol">
        <Select value={o.symbol ?? ''} onChange={(v) => up((d) => void (d.symbol = v || undefined))} options={[{ value: '', label: 'Default' }, ...Object.entries(PLANT_SYMBOL_LABELS).map(([k, l]) => ({ value: k, label: l as string }))]} />
      </Row>
      <Row label="Foliage tint">
        <ColorInput value={o.tint ?? def?.foliage ?? '#4c7a36'} onChange={(v) => up((d) => void (d.tint = v))} />
      </Row>
      <Row label="Variation">
        <Button small onClick={() => up((d) => void (d.seed = Math.floor(Math.random() * 1e6)))}>
          Randomize
        </Button>
      </Row>
      <Row label="Rotation">
        <NumberInput value={Math.round((o.rotation * 180) / Math.PI)} step={15} suffix="°" onChange={(v) => up((d) => void (d.rotation = (v * Math.PI) / 180))} />
      </Row>
    </Section>
  );
}

function ItemProps({ o, up }: { o: ObjOf<'item'>; up: Up<ObjOf<'item'>> }) {
  const def = getItemDef(o.item);
  return (
    <Section title={def?.name ?? 'Object'}>
      <div className="lib-thumb">
        <Thumb kind="item" id={o.item} />
      </div>
      <Row label="Rotation">
        <NumberInput value={Math.round((o.rotation * 180) / Math.PI)} step={15} suffix="°" onChange={(v) => up((d) => void (d.rotation = (v * Math.PI) / 180))} />
      </Row>
      <Row label="Scale">
        <Slider value={o.scale} min={0.25} max={3} step={0.05} onChange={(v) => up((d) => void (d.scale = v))} />
      </Row>
      <Row label="Sit on surfaces">
        <Toggle value={o.autoElevate} onChange={(v) => up((d) => void (d.autoElevate = v))} />
      </Row>
      <Row label={o.autoElevate ? 'Raise by' : 'Elevation'}>
        <LengthInput value={o.elevation} onChange={(v) => up((d) => void (d.elevation = v))} />
      </Row>
      {(def?.colorSlots ?? []).map((s) => (
        <Row key={s.key} label={s.label}>
          <ColorInput value={o.colors[s.key] ?? s.default} onChange={(v) => up((d) => void (d.colors[s.key] = v))} />
        </Row>
      ))}
      {def?.light && (
        <>
          <Row label="Light on">
            <Toggle value={o.light?.on !== false} onChange={(v) => up((d) => void (d.light = { ...(d.light ?? { on: true }), on: v }))} />
          </Row>
          <Row label="Light color">
            <ColorInput value={o.light?.color ?? def.light.color} onChange={(v) => up((d) => void (d.light = { ...(d.light ?? { on: true }), color: v }))} />
          </Row>
          <Row label="Brightness">
            <Slider value={o.light?.intensity ?? 1} min={0.1} max={3} onChange={(v) => up((d) => void (d.light = { ...(d.light ?? { on: true }), intensity: v }))} />
          </Row>
          {def.light.kind === 'spot' && (def.light.dir?.[1] ?? -1) > 0 && (
            <Row label="Aim tilt">
              <Slider value={o.light?.tilt ?? 15} min={0} max={80} step={1} onChange={(v) => up((d) => void (d.light = { ...(d.light ?? { on: true }), tilt: v }))} />
            </Row>
          )}
        </>
      )}
    </Section>
  );
}

function MarkupProps({ o, up }: { o: ObjOf<'markup'>; up: Up<ObjOf<'markup'>> }) {
  const layers = useStore((s) => s.project.layers);
  return (
    <Section title={`Markup: ${o.kind}`}>
      <Row label="Layer">
        <Select value={o.layer} onChange={(v) => up((d) => void (d.layer = v))} options={layers.map((l) => ({ value: l.id, label: l.name }))} />
      </Row>
      {(o.kind === 'text' || o.kind === 'callout' || o.kind === 'dimension') && (
        <Row label="Text">
          <TextInput multiline={o.kind !== 'dimension'} value={o.text ?? ''} onChange={(v) => up((d) => void (d.text = v))} />
        </Row>
      )}
      {o.kind === 'symbol' && (
        <Row label="Symbol">
          <Select value={o.symbol ?? 'outlet'} onChange={(v) => up((d) => void (d.symbol = v))} options={MARKUP_SYMBOLS.map((s) => ({ value: s.id, label: s.label }))} />
        </Row>
      )}
      <Row label="Text / symbol size">
        <LengthInput value={o.fontSize ?? 0.3} min={0.05} onChange={(v) => up((d) => void (d.fontSize = v))} />
      </Row>
      <Row label="Color">
        <ColorInput value={o.color ?? '#222222'} onChange={(v) => up((d) => void (d.color = v))} />
      </Row>
      {(o.kind === 'line' || o.kind === 'rect' || o.kind === 'circle' || o.kind === 'irrigationPipe') && (
        <>
          <Row label="Line">
            <Select value={o.dash ?? 'solid'} onChange={(v) => up((d) => void (d.dash = v))} options={[{ value: 'solid', label: 'Solid' }, { value: 'dash', label: 'Dashed' }, { value: 'dot', label: 'Dotted' }, { value: 'dashdot', label: 'Dash-dot' }]} />
          </Row>
          <Row label="Width">
            <NumberInput value={o.width ?? 1.5} min={0.5} max={8} step={0.5} onChange={(v) => up((d) => void (d.width = v))} />
          </Row>
          <Row label="Line label">
            <TextInput value={o.lineLabel ?? ''} placeholder="e.g. G, W, E, IR" onChange={(v) => up((d) => void (d.lineLabel = v || undefined))} />
          </Row>
        </>
      )}
      {o.kind === 'irrigationPipe' && (
        <>
          <Row label="Pipe size">
            <TextInput value={o.pipeSize ?? '1"'} onChange={(v) => up((d) => void (d.pipeSize = v))} />
          </Row>
          <Row label="Zone">
            <TextInput value={o.zone ?? 'Zone 1'} onChange={(v) => up((d) => void (d.zone = v))} />
          </Row>
        </>
      )}
      {o.kind === 'sprinkler' && (
        <>
          <Row label="Radius">
            <LengthInput value={o.radius ?? 3.6} min={0.3} onChange={(v) => up((d) => void (d.radius = v))} />
          </Row>
          <Row label="Bearing">
            <NumberInput value={o.bearing ?? 0} step={15} suffix="°" onChange={(v) => up((d) => void (d.bearing = v))} />
          </Row>
          <Row label="Sweep">
            <NumberInput value={o.sweep ?? 180} min={15} max={360} step={15} suffix="°" onChange={(v) => up((d) => void (d.sweep = Math.max(15, Math.min(360, v))))} />
          </Row>
          <Row label="Flow (GPM)">
            <NumberInput value={o.flowGpm ?? 1.5} min={0.1} step={0.25} onChange={(v) => up((d) => void (d.flowGpm = v))} />
          </Row>
          <Row label="Zone">
            <TextInput value={o.zone ?? 'Zone 1'} onChange={(v) => up((d) => void (d.zone = v))} />
          </Row>
        </>
      )}
      {o.kind === 'irrigationValve' && (
        <Row label="Zone">
          <TextInput value={o.zone ?? o.text ?? 'Zone 1'} onChange={(v) => up((d) => void ((d.zone = v), (d.text = v)))} />
        </Row>
      )}
      {(o.kind === 'rect' || o.kind === 'circle') && (
        <Row label="Fill">
          <ColorInput value={o.fill ?? '#ffffff'} onChange={(v) => up((d) => void (d.fill = v === '#ffffff' ? undefined : v))} />
        </Row>
      )}
    </Section>
  );
}
