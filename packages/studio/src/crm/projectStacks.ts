// AI-built design options shown as instances of the property they came from.
//
// Each design that Design with AI builds is a copy of a "before" design (crm.aiBrief.sourceId on the copy, and
// crm.aiOptionSets[].options[].designId on the before). The Projects page shows the before and its options as one
// stacked card that can fan out. The link lives in this device's project list only (ProjectMeta.stackOf): the
// account's project records keep the shape every app version reads (see cloudMeta in app/projectMeta.ts).
// Pure, apart from the expanded-stack memory at the end, which uses localStorage when there is one.
import type { Project } from '../model/types';
import { readOptionSets } from './aiHistory';
import { readAiBrief } from './requirements';

/** The design a project was built from by Design with AI, from the project itself. */
export function stackSourceOf(p: Pick<Project, 'id' | 'crm'>): string | undefined {
  const src = readAiBrief(p.crm)?.sourceId;
  return src && src !== p.id ? src : undefined;
}

/**
 * For a whole list of projects at once: each AI-built design's "before". Designs built before the link was written on
 * the copy are found through the before's saved option sets (the design each option was built into).
 */
export function stackLinksOf(projects: Pick<Project, 'id' | 'crm'>[]): Map<string, string> {
  const links = new Map<string, string>();
  for (const p of projects) {
    for (const set of readOptionSets(p.crm)) {
      for (const o of set.options) if (o.designId && o.designId !== p.id) links.set(o.designId, p.id);
    }
  }
  for (const p of projects) {
    const src = stackSourceOf(p);
    if (src) links.set(p.id, src);
  }
  return links;
}

export interface StackMember {
  id: string;
  name: string;
  /** the design this one was built from (ProjectMeta.stackOf) */
  stackOf?: string;
  /** good, better, best or '' (ProjectMeta.optionTier) */
  optionTier?: string;
}

export type StackItem<T> = { kind: 'single'; meta: T } | { kind: 'stack'; root: T; options: T[] };

const TIER_ORDER: Record<string, number> = { good: 0, better: 1, best: 2 };
const tierRank = (t?: string) => TIER_ORDER[t ?? ''] ?? 3;

/** Good, Better, Best, then any others by name. */
export function compareOptions(a: StackMember, b: StackMember): number {
  return tierRank(a.optionTier) - tierRank(b.optionTier) || a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: 'base' });
}

/**
 * Groups a sorted, filtered project list into cards: a design with AI options built from it becomes one stack (its
 * options Good, Better, Best), placed where its first member falls in the list; everything else stays a single card.
 * An option built from another option joins the stack of the design at the top. An option whose before isn't in the
 * list (in the Trash, deleted, or filtered out) shows as a card of its own.
 */
export function stackProjects<T extends StackMember>(sorted: T[]): StackItem<T>[] {
  const byId = new Map(sorted.map((m) => [m.id, m]));
  const rootOf = (m: T): string => {
    const seen = new Set([m.id]);
    let at = m;
    for (;;) {
      const up = at.stackOf ? byId.get(at.stackOf) : undefined;
      if (!up) return at.id;
      // A loop (two designs that each say they came from the other) can't be drawn as a stack: leave them single.
      if (seen.has(up.id)) return m.id;
      seen.add(up.id);
      at = up;
    }
  };
  const roots = new Map<string, string>();
  const options = new Map<string, T[]>();
  for (const m of sorted) {
    const r = rootOf(m);
    roots.set(m.id, r);
    if (r !== m.id) options.set(r, [...(options.get(r) ?? []), m]);
  }
  const out: StackItem<T>[] = [];
  const placed = new Set<string>();
  for (const m of sorted) {
    const r = roots.get(m.id) as string;
    const opts = options.get(r);
    if (!opts) {
      out.push({ kind: 'single', meta: m });
      continue;
    }
    if (placed.has(r)) continue;
    placed.add(r);
    out.push({ kind: 'stack', root: byId.get(r) as T, options: [...opts].sort(compareOptions) });
  }
  return out;
}

/** Every design in the stack a design heads: the AI options built from it, and from those, in any order. */
export function stackMembersOf<T extends StackMember>(rootId: string, all: T[]): T[] {
  const item = stackProjects(all).find((i) => i.kind === 'stack' && i.root.id === rootId);
  return item && item.kind === 'stack' ? item.options : [];
}

/** "3 AI options" */
export const optionCountLabel = (n: number) => `${n} AI option${n === 1 ? '' : 's'}`;

// ---- which stacks are fanned out, remembered on this device

const OPEN_KEY = 'groundwork.projectStacks.open.v1';

export function readOpenStacks(): Set<string> {
  try {
    const raw = globalThis.localStorage?.getItem(OPEN_KEY);
    const ids = raw ? (JSON.parse(raw) as unknown) : [];
    return new Set(Array.isArray(ids) ? ids.filter((x): x is string => typeof x === 'string') : []);
  } catch {
    return new Set();
  }
}

export function writeOpenStack(id: string, open: boolean): Set<string> {
  const ids = readOpenStacks();
  if (open) ids.add(id);
  else ids.delete(id);
  try {
    globalThis.localStorage?.setItem(OPEN_KEY, JSON.stringify([...ids].slice(-500)));
  } catch {
    /* ignore: private mode or full */
  }
  return ids;
}
