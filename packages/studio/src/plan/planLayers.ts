// 2D plan layers. Hiding a group hides those object types on the site plan only; the 3D view is unchanged.
// The choice is not saved. It lasts until the plan is shown again or Precision drawing aids is turned off,
// which clears it (featureState.closeFeature). Mac (PlanLayers.swift) and the WinUI title-bar flyout
// follow this list.

export interface PlanLayerGroup {
  id: string;
  label: string;
  color: string;
  /** Object `type` values this row shows and hides together. */
  types: string[];
}

export const PLAN_LAYER_GROUPS: PlanLayerGroup[] = [
  { id: 'plants', label: 'Plants & Trees', color: '#58b368', types: ['plant'] },
  { id: 'items', label: 'Furniture & Lights', color: '#f59f00', types: ['item', 'stringLights', 'image3d'] },
  { id: 'structures', label: 'Pergolas & Kitchens', color: '#d08c60', types: ['pergola', 'kitchen', 'custom'] },
  { id: 'walls', label: 'Walls & Fences', color: '#9aa5b1', types: ['wall'] },
  { id: 'decks', label: 'Decks & Stairs', color: '#b57b4c', types: ['deck', 'stairs'] },
  { id: 'planters', label: 'Planters', color: '#8d6e63', types: ['planter'] },
  { id: 'hardscape', label: 'Patios, Paths & Pools', color: '#4dabf7', types: ['hardscape'] },
  { id: 'house', label: 'House', color: '#e5989b', types: ['house'] },
  { id: 'site', label: 'Site, Terrain & Markup', color: '#94a3b8', types: ['propertyLine', 'terrainLine', 'terrainPoint', 'markup', 'label', 'measure', 'guide', 'section'] },
];

export interface PlanLayerObject {
  type: string;
  hidden?: boolean;
}

export interface PlanLayerRow {
  id: string;
  label: string;
  color: string;
  /** Objects of this group that are not individually hidden. */
  count: number;
  /** Every type in the group is in the hidden set. */
  hidden: boolean;
  /** Every other plan-layer type is hidden, and this group is not fully hidden. */
  solo: boolean;
}

const allTypes = () => PLAN_LAYER_GROUPS.flatMap((g) => g.types);

export function planLayerHidden(group: PlanLayerGroup, hidden: readonly string[]): boolean {
  const cur = new Set(hidden);
  return group.types.every((t) => cur.has(t));
}

export function planLayerSolo(group: PlanLayerGroup, hidden: readonly string[]): boolean {
  const cur = new Set(hidden);
  const others = allTypes().filter((t) => !group.types.includes(t));
  return !planLayerHidden(group, hidden) && others.length > 0 && others.every((t) => cur.has(t));
}

/** Hide every type in the group, or show them when they are already all hidden. */
export function togglePlanLayer(hidden: readonly string[], types: readonly string[]): string[] {
  const next = new Set(hidden);
  const allHidden = types.every((t) => next.has(t));
  for (const t of types) {
    if (allHidden) next.delete(t);
    else next.add(t);
  }
  return [...next];
}

/** Hide every other plan-layer type. A second solo of a group that is already alone shows everything. */
export function soloPlanLayer(hidden: readonly string[], types: readonly string[]): string[] {
  const all = allTypes();
  const target = new Set(types);
  const others = all.filter((t) => !target.has(t));
  const cur = new Set(hidden);
  const alreadySolo = others.every((t) => cur.has(t)) && types.every((t) => !cur.has(t));
  return alreadySolo ? [] : others;
}

export function hiddenPlanGroupCount(hidden: readonly string[]): number {
  return PLAN_LAYER_GROUPS.filter((g) => planLayerHidden(g, hidden)).length;
}

export function planLayerCount(objects: readonly PlanLayerObject[], types: readonly string[]): number {
  return objects.filter((o) => types.includes(o.type) && !o.hidden).length;
}

export function planLayerRows(objects: readonly PlanLayerObject[], hidden: readonly string[]): PlanLayerRow[] {
  return PLAN_LAYER_GROUPS.map((g) => ({
    id: g.id,
    label: g.label,
    color: g.color,
    count: planLayerCount(objects, g.types),
    hidden: planLayerHidden(g, hidden),
    solo: planLayerSolo(g, hidden),
  }));
}

export function planLayerGroup(id: string): PlanLayerGroup | undefined {
  return PLAN_LAYER_GROUPS.find((g) => g.id === id);
}
