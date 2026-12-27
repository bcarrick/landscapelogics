// First-use tool tips: a short coach mark the first time each tool, shape or mode is used.
//
// The same catalogue drives Landscape Logics for Windows and Landscape Logics for Mac (see the "First-Use Tool Tips" doc), so
// keep ids stable. Key names use tokens rendered per platform: "Mod" = ⌘ on a Mac, Ctrl elsewhere.
import { useEffect, useState } from 'react';
import { Lightbulb, X } from 'lucide-react';
import { store, useStore } from '../app/store';

export interface Tip {
  title: string;
  body: string;
  /** Key combo → what it does. Tokens: Mod, Shift, Alt, Enter, Esc, Delete, plus literal keys. */
  keys?: [string, string][];
}

/** How each drawing method works; added under an object's tip. */
export const METHOD_TIPS: Record<string, Tip> = {
  rect: { title: 'Rectangle', body: 'Drag from one corner to the opposite corner.' },
  line: {
    title: 'Polyline',
    body: 'Click each corner. Click the first point or press Enter to finish.',
    keys: [
      ['Shift', 'lock the angle'],
      ['type a length + Enter', 'exact segment length'],
      ['Esc', 'cancel'],
    ],
  },
  curve: { title: 'Curve', body: 'Click points along the edge for a smooth curve. Double-click to finish.', keys: [['Esc', 'cancel']] },
  circle: { title: 'Circle', body: 'Drag from the center outward.' },
  arc: { title: 'Arc', body: 'Click the start, click the end, then move to bend it and click. Double-click to finish.' },
  freehand: { title: 'Smooth Pen', body: 'Press and drag like a brush from A to B; release to fit a smooth curve.', keys: [['Esc', 'cancel']] },
};

/** Tips keyed by object type/kind (shapes and boundaries), tool id, or mode. */
export const TIPS: Record<string, Tip> = {
  // ---- shapes
  house: { title: 'House', body: 'Outline the footprint. Then set wall height, roof style and pitch on the right, and add doors and windows with the Door / Window tool.' },
  patio: { title: 'Patio', body: 'Draw the paved area. Pick its surface under Materials, and turn on coping for a finished edge.' },
  walkway: { title: 'Walkway', body: 'Drag from A to B with Smooth Pen to brush a curved path (pick width below Pen), or switch to Poly/Curve to trace a custom outline.' },
  driveway: { title: 'Driveway', body: 'Draw the drive. Concrete drives can get score lines with the Score tool.' },
  lawn: { title: 'Lawn', body: 'Draw the turf area. It sits just above grade so beds and paths read clearly against it.' },
  bed: { title: 'Planting bed', body: 'Draw a curved bed, then fill it from the Plants tab, or select it and use Auto-Populate to plant it for you.' },
  deck: { title: 'Wood deck', body: 'Draw the deck outline. Boards, framing, skirt and railings are built for you; set the height and railing on the right.' },
  planter: { title: 'Raised planter', body: 'Draw the planter. Set wall height and width on the right; the fill volume shows in Data.' },
  custom: { title: 'Custom shape', body: 'Extrude any outline: benches, bars, columns, fire-pit surrounds. Set height, edge profile and materials on the right.' },
  pergola: { title: 'Pergola', body: 'Draw the footprint. Choose an open, louvered, polycarbonate or shade-cloth cover on the right.' },
  pool: { title: 'Pool', body: 'Click the pool’s corners (or switch to Curve for freeform). Depth, coping, steps and lights are on the right; the ground is dug out for you.' },
  spa: { title: 'Spa / hot tub', body: 'Drag out from the center. Jets, lights and a spillover edge are on the right.' },
  pond: { title: 'Pond', body: 'Click points for a natural edge. Set the water depth and liner on the right.' },
  stream: { title: 'Stream', body: 'Click along the course of the water, then adjust its width and depth on the right.' },
  kitchen: { title: 'Outdoor kitchen', body: 'Click along the back of the counter run. Add a grill, sink and fridge from Objects.' },
  stringLights: { title: 'String lights', body: 'Click from post to post. They glow automatically after sunset.' },
  // ---- boundaries
  wall: { title: 'Wall', body: 'Click along the wall’s path. It steps or slopes with the ground; set height, cap and pillars on the right.' },
  retaining: { title: 'Retaining wall', body: 'Draw it along the slope; the high side is backfilled for you. Set the height on the right.' },
  fence: { title: 'Fence', body: 'Click along the fence line. Pick from 13 styles or a preset on the right, and add gates with the Gate tool.' },
  hedge: { title: 'Hedge', body: 'Click along the hedge line, then set its height and width on the right.' },
  railing: { title: 'Railing', body: 'Click along the edge that needs a guard, such as a raised patio or steps.' },
  propertyLine: { title: 'Property line', body: 'Click the lot corners and click the first one to close it. You can also enter bearings and distances under Site.' },
  terrainLine: { title: 'Contour line', body: 'Click along a line of equal height, then set its elevation on the right. The ground is shaped to pass through it.' },
  // ---- tools
  opening: { title: 'Doors & windows', body: 'Click on a house wall to place one. Pick the type, size and sill height on the right first.' },
  gate: { title: 'Gate', body: 'Click on a wall or fence where the gate goes.' },
  stairs: { title: 'Steps', body: 'Click the top edge, then drag in the direction they go down. The step count follows the height change, with a code check.' },
  'deck-stair': { title: 'Deck stairs', body: 'Click on a deck edge to add stairs down to the ground.' },
  carve: { title: 'Cut a hole', body: 'Select an object first, then draw a closed shape inside it to cut out a planting pocket or opening.' },
  sculpt: { title: 'Sculpt the ground', body: 'Drag on the site to raise, lower, smooth or flatten. Brush size and strength are on the right.', keys: [['Mod+Z', 'undo a stroke']] },
  'terrain-paint': { title: 'Paint ground cover', body: 'Drag to paint mulch, gravel or soil onto the ground. Pick the material and brush size on the right.' },
  'terrain-point': { title: 'Elevation point', body: 'Click to pin a spot height, then type the elevation on the right. The terrain bends to pass through it.' },
  'markup-line': { title: 'Markup line', body: 'Draws on the active markup layer (electrical, irrigation, gas…) for construction plans. Double-click to finish.' },
  dimension: { title: 'Dimension', body: 'Click two points, then click where the dimension line should sit.' },
  text: { title: 'Text', body: 'Click to place a label, then type it on the right.' },
  callout: { title: 'Callout', body: 'Click the thing to call out, then click where the note goes.' },
  section: { title: 'Cross section', body: 'Click two points across the site. The section view appears under Plans.' },
  measure: { title: 'Measure', body: 'Drag between two points to read the distance and the change in elevation. Nothing is added to the design.', keys: [['M', 'measure anytime']] },
  measure3d: { title: '3D measure', body: 'In the 3D view, click two points on any surface.' },
  symbol: { title: 'Symbol', body: 'Click to place a plan symbol on the active layer.' },
  guide: { title: 'Guide line', body: 'Click two points. Shapes snap to guides while you draw.' },
  triangulate: { title: 'A/B layout', body: 'Pick reference points A and B, then click shapes to add measurements a crew can lay out from.' },
  'background-scale': { title: 'Scale the plot plan', body: 'Click two points a known distance apart on the image, then type that distance.' },
  // ---- modes
  'place-plant': { title: 'Placing plants', body: 'Click to drop the plant; keep clicking to place more. Set the zone under Site to see only plants that survive there.', keys: [['[ ]', 'rotate'], ['Esc', 'stop placing']] },
  'place-item': { title: 'Placing objects', body: 'Click to place it; keep clicking for more. Select one afterwards to change its colors.', keys: [['[ ]', 'rotate'], ['Esc', 'stop placing']] },
  'place-template': { title: 'Placing a preset', body: 'Click to drop the whole group. Ungroup it to edit the pieces.', keys: [['Mod+Shift+G', 'ungroup']] },
  'material-brush': { title: 'Material brush', body: 'Click any surface in 2D or 3D to paint it with this material. Click Done in the bar below when you’re finished.', keys: [['Shift+click', 'paint the coping, roof or cap']] },
  selection: {
    title: 'Editing a selection',
    body: 'Drag to move it, or drag its points to reshape. Exact sizes, heights and materials are on the right.',
    keys: [
      ['R', 'rotate 15°'],
      ['Mod+D', 'duplicate'],
      ['Delete', 'remove'],
      ['arrows', 'nudge'],
    ],
  },
};

const STORAGE = 'groundwork.tips.v1';
interface TipState {
  off: boolean;
  seen: string[];
}
function readState(): TipState {
  try {
    const s = JSON.parse(localStorage.getItem(STORAGE) || '{}');
    return { off: !!s.off, seen: Array.isArray(s.seen) ? s.seen : [] };
  } catch {
    return { off: false, seen: [] };
  }
}
function writeState(s: TipState) {
  try {
    localStorage.setItem(STORAGE, JSON.stringify(s));
  } catch {
    /* ignore */
  }
}
export function tipsEnabled() {
  return !readState().off;
}
export function setTipsEnabled(on: boolean) {
  writeState({ ...readState(), off: !on });
}
export function resetTips() {
  writeState({ off: false, seen: [] });
}

/** True on a Mac, iPhone or iPad, where shortcuts use ⌘. */
export const isMacKeys = typeof navigator !== 'undefined' && /Mac|iPhone|iPad/.test(navigator.platform || navigator.userAgent);
/** Render key tokens for this platform: Mod → ⌘ / Ctrl, Alt → ⌥ / Alt, Shift → ⇧ / Shift, Enter → Return / Enter. */
export function platformKeys(k: string): string {
  if (isMacKeys) return k.replace(/Mod\+?/g, '⌘').replace(/Alt\+?/g, '⌥').replace(/Shift\+?/g, '⇧').replace(/Delete/g, '⌫').replace(/\bEnter\b/g, 'Return');
  return k.replace(/Mod/g, 'Ctrl');
}

/** Which tip applies to what the user is doing right now, if any. */
function currentTipKey(s: ReturnType<typeof store.get>): { key: string; method?: string } | null {
  if (s.materialBrush) return { key: 'material-brush' };
  if (s.placing) return { key: `place-${s.placing.kind}` };
  if (s.create) {
    const key = s.create.type === 'wall' ? (s.create.kind ?? 'wall') : (s.create.kind ?? s.create.type);
    return TIPS[key] ? { key, method: s.tool } : METHOD_TIPS[s.tool] ? { key: `method-${s.tool}`, method: s.tool } : null;
  }
  if (s.tool.startsWith('terrain-') && s.tool !== 'terrain-paint' && s.tool !== 'terrain-point') return { key: 'sculpt' };
  if (s.tool !== 'select' && TIPS[s.tool]) return { key: s.tool };
  if (s.tool === 'select' && s.selection.length > 0) return { key: 'selection' };
  return null;
}

/** Coach mark shown over the canvas the first time each tool is used. */
export function TipCoach() {
  const tool = useStore((s) => s.tool);
  const create = useStore((s) => s.create);
  const placing = useStore((s) => s.placing);
  const brush = useStore((s) => s.materialBrush);
  const hasSel = useStore((s) => s.selection.length > 0);
  const presentation = useStore((s) => s.presentation);
  const [shown, setShown] = useState<{ key: string; method?: string } | null>(null);

  useEffect(() => {
    const cur = currentTipKey(store.get());
    // A tip stays while its tool is active and closes as soon as the user switches to something else.
    if (!cur || presentation) {
      setShown(null);
      return;
    }
    if (shown && shown.key === cur.key) return;
    const st = readState();
    if (st.off || st.seen.includes(cur.key)) {
      setShown(null);
      return;
    }
    writeState({ ...st, seen: [...st.seen, cur.key] });
    setShown(cur);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [tool, create, placing, brush, hasSel, presentation]);

  if (!shown) return null;
  const tip = shown.key.startsWith('method-') ? METHOD_TIPS[shown.key.slice(7)] : TIPS[shown.key];
  if (!tip) return null;
  const method = shown.method && !shown.key.startsWith('method-') ? METHOD_TIPS[shown.method] : undefined;
  const keys = [...(method?.keys ?? []), ...(tip.keys ?? [])];

  return (
    <div className="tip-coach" role="dialog" aria-live="polite" aria-label={`Tip: ${tip.title}`}>
      <div className="tip-coach-head">
        <Lightbulb size={14} />
        <b>{tip.title}</b>
        <button className="tip-coach-x" aria-label="Close tip" onClick={() => setShown(null)}>
          <X size={13} />
        </button>
      </div>
      <p>{tip.body}</p>
      {method && <p className="tip-coach-method">{method.body}</p>}
      {keys.length > 0 && (
        <ul className="tip-coach-keys">
          {keys.map(([k, what]) => (
            <li key={k + what}>
              <kbd>{platformKeys(k)}</kbd> {what}
            </li>
          ))}
        </ul>
      )}
      <div className="tip-coach-foot">
        <button
          className="link-btn subtle"
          onClick={() => {
            setTipsEnabled(false);
            setShown(null);
            store.toast('Tool tips are off. Turn them back on in Settings.', 'info', { label: 'Undo', run: () => setTipsEnabled(true) });
          }}
        >
          Turn off tips
        </button>
        <button className="btn btn-sm btn-primary" onClick={() => setShown(null)}>
          Got it
        </button>
      </div>
    </div>
  );
}
