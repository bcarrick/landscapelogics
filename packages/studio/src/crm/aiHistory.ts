// The history of what Design with AI made for a design, kept in the design itself so it syncs with it and outlasts
// the dialog:
//   crm.aiOptionSets   on the "before" design: every set of proposal options Gemini drafted, newest first. Each set
//                      keeps the customer input, the brief, the options (as edited) and, for each option that was
//                      built, the design option it was built into.
//   crm.aiPlan         the newest set again, in the shape older apps read (crm/requirements.ts SavedAiPlan).
//   crm.aiEdits        on any design: every "Edit this design" request and what Gemini said it did, newest first.
//   crm.aiBrief        on a built option (crm/requirements.ts): also the "before" design and set it came from.
// The Mac app (AIHistory.swift) reads and writes the same fields.
import type { ProjectCrm } from './types';
import type { ProposalOption, ProposalPlan, Tier } from '../ai/designPrompts';
import { REQUIREMENTS_MAX } from './requirements';

/** Sets kept on a design (the oldest go first). */
export const MAX_OPTION_SETS = 30;
/** Edit records kept on a design. */
export const MAX_AI_EDITS = 60;
/** Options kept in one set (nine drafted, three per tier, plus ideas added to it). */
export const MAX_OPTIONS = 16;

export interface SetOption extends ProposalOption {
  /** the design option this was built into */
  designId?: string;
  designName?: string;
  /** epoch ms */
  builtAt?: number;
}

/**
 * How the options in a set relate: three different design ideas at rising budgets, or one plan at three sizes where
 * Better and Best add on to Good. Older sets have none.
 */
export type OptionStyle = 'ideas' | 'sizes';
export const OPTION_STYLE_LABEL: Record<OptionStyle, string> = { ideas: 'Different ideas', sizes: 'One plan, three sizes' };
const STYLES: readonly OptionStyle[] = ['ideas', 'sizes'];

export interface AiOptionSet {
  id: string;
  /** epoch ms */
  created: number;
  /** epoch ms: last edit, build or rename */
  modified: number;
  /** what the designer called it ("First visit", "After the budget talk"); empty: the date */
  title: string;
  /** the customer input it was drafted from */
  input: string;
  brief: string;
  options: SetOption[];
  /** the Gemini model that drafted it */
  model?: string;
  style?: OptionStyle;
}

export interface AiEditRecord {
  id: string;
  /** epoch ms */
  created: number;
  request: string;
  /** what Gemini said it changed (or the error) */
  summary: string;
  ok: boolean;
  model?: string;
  /** a saved version of the design from just before the edit (Version history), when one was kept */
  versionId?: string;
}

const TIERS: readonly Tier[] = ['good', 'better', 'best', 'custom'];
export const TIER_LABEL: Record<Tier, string> = { good: 'Good', better: 'Better', best: 'Best', custom: 'Custom' };

function str(v: unknown, max: number): string | null {
  return typeof v === 'string' ? v.slice(0, max) : null;
}
function num(v: unknown): number {
  return typeof v === 'number' && Number.isFinite(v) && v > 0 ? v : 0;
}

function cleanSetOption(raw: unknown): SetOption | null {
  if (!raw || typeof raw !== 'object') return null;
  const o = raw as Record<string, unknown>;
  const tier = TIERS.includes(o.tier as Tier) ? (o.tier as Tier) : null;
  const name = str(o.name, 300);
  if (!tier || name === null) return null;
  const out: SetOption = {
    tier,
    name,
    summary: str(o.summary, 4000) ?? '',
    scope: Array.isArray(o.scope) ? o.scope.filter((s): s is string => typeof s === 'string').slice(0, 60).map((s) => s.slice(0, 1000)) : [],
    budget: num(o.budget),
  };
  if (typeof o.group === 'number' && Number.isInteger(o.group) && o.group >= 1 && o.group <= 9) out.group = o.group;
  if (o.shown === true) out.shown = true;
  const designId = str(o.designId, 200);
  if (designId) {
    out.designId = designId;
    out.designName = str(o.designName, 1000) ?? '';
    out.builtAt = num(o.builtAt);
  }
  return out;
}

function cleanSet(raw: unknown): AiOptionSet | null {
  if (!raw || typeof raw !== 'object') return null;
  const s = raw as Record<string, unknown>;
  const id = str(s.id, 200);
  const brief = str(s.brief, 8000);
  const options = Array.isArray(s.options) ? s.options.map(cleanSetOption).filter((o): o is SetOption => !!o).slice(0, MAX_OPTIONS) : [];
  if (!id || brief === null || !options.length) return null;
  const created = num(s.created);
  const set: AiOptionSet = {
    id,
    created,
    modified: num(s.modified) || created,
    title: str(s.title, 200) ?? '',
    input: str(s.input, REQUIREMENTS_MAX) ?? '',
    brief,
    options,
  };
  const model = str(s.model, 100);
  if (model) set.model = model;
  if (STYLES.includes(s.style as OptionStyle)) set.style = s.style as OptionStyle;
  return set;
}

function cleanEdit(raw: unknown): AiEditRecord | null {
  if (!raw || typeof raw !== 'object') return null;
  const e = raw as Record<string, unknown>;
  const id = str(e.id, 200);
  const request = str(e.request, REQUIREMENTS_MAX);
  if (!id || !request) return null;
  const out: AiEditRecord = { id, created: num(e.created), request, summary: str(e.summary, 8000) ?? '', ok: e.ok !== false };
  const model = str(e.model, 100);
  if (model) out.model = model;
  const versionId = str(e.versionId, 200);
  if (versionId) out.versionId = versionId;
  return out;
}

/** An option as drafted and edited (no build link): tier, name, summary, scope, budget, and its group and client pick. */
function plainOption(o: ProposalOption): ProposalOption {
  return {
    tier: o.tier,
    name: o.name,
    summary: o.summary,
    scope: [...o.scope],
    budget: o.budget,
    ...(o.group ? { group: o.group } : {}),
    ...(o.shown ? { shown: true } : {}),
  };
}

/** A set made from a plan (the brief and options Gemini drafted, as edited). */
function setFromPlan(id: string, plan: ProposalPlan, input: string, now: number, model?: string, style?: OptionStyle): AiOptionSet {
  const set: AiOptionSet = {
    id,
    created: now,
    modified: now,
    title: '',
    input: input.slice(0, REQUIREMENTS_MAX),
    brief: plan.brief,
    options: plan.options.slice(0, MAX_OPTIONS).map(plainOption),
  };
  if (model) set.model = model;
  if (style && STYLES.includes(style)) set.style = style;
  return set;
}

/** The legacy single plan (crm.aiPlan) as a set, when it's there and readable. */
function legacySet(crm: ProjectCrm | undefined): AiOptionSet | null {
  const raw = (crm as { aiPlan?: unknown } | undefined)?.aiPlan;
  if (!raw || typeof raw !== 'object') return null;
  const p = raw as Record<string, unknown>;
  const created = num(p.created);
  return cleanSet({ ...p, id: str(p.setId, 200) || `set-${created || 'saved'}` });
}

const sameDraft = (a: AiOptionSet, b: AiOptionSet) => a.brief === b.brief && a.created === b.created;

/**
 * The design's option sets, newest first. A plan saved only as crm.aiPlan (by an older app, or one that hasn't been
 * updated yet) shows as a set of its own.
 */
export function readOptionSets(crm: ProjectCrm | undefined): AiOptionSet[] {
  const raw = (crm as { aiOptionSets?: unknown } | undefined)?.aiOptionSets;
  const sets = Array.isArray(raw) ? raw.map(cleanSet).filter((s): s is AiOptionSet => !!s) : [];
  const legacy = legacySet(crm);
  if (legacy && !sets.some((s) => s.id === legacy.id || sameDraft(s, legacy))) sets.push(legacy);
  // De-duplicate by id (a sync from two devices), newest first.
  const seen = new Set<string>();
  return sets
    .filter((s) => (seen.has(s.id) ? false : (seen.add(s.id), true)))
    .sort((a, b) => b.created - a.created);
}

export function readAiEdits(crm: ProjectCrm | undefined): AiEditRecord[] {
  const raw = (crm as { aiEdits?: unknown } | undefined)?.aiEdits;
  return (Array.isArray(raw) ? raw.map(cleanEdit).filter((e): e is AiEditRecord => !!e) : []).sort((a, b) => b.created - a.created);
}

/** Writes the sets (newest first, capped) and mirrors the newest as crm.aiPlan for older apps. */
function writeSets(crm: ProjectCrm, sets: AiOptionSet[]): void {
  const kept = [...sets].sort((a, b) => b.created - a.created).slice(0, MAX_OPTION_SETS);
  crm.aiOptionSets = kept.map((s) => JSON.parse(JSON.stringify(s)));
  const newest = kept[0];
  if (newest) {
    crm.aiPlan = {
      brief: newest.brief,
      options: newest.options.map(plainOption),
      input: newest.input,
      created: newest.created,
      setId: newest.id,
      ...(newest.style ? { style: newest.style } : {}),
    };
  } else {
    delete crm.aiPlan;
  }
}

/** Adds a newly drafted set (newest first) and returns it. */
export function addOptionSet(
  crm: ProjectCrm,
  input: { id: string; plan: ProposalPlan; customerInput: string; model?: string; style?: OptionStyle; now?: number },
): AiOptionSet {
  const set = setFromPlan(input.id, input.plan, input.customerInput, input.now ?? Date.now(), input.model, input.style ?? input.plan.style);
  writeSets(crm, [set, ...readOptionSets(crm)]);
  return set;
}

/**
 * Keeps the designer's edits to a set's brief and options. Options that were already built keep their link when
 * their tier and position are unchanged.
 */
export function updateOptionSet(crm: ProjectCrm, id: string, plan: ProposalPlan, customerInput?: string, now = Date.now()): AiOptionSet | null {
  const sets = readOptionSets(crm);
  const i = sets.findIndex((s) => s.id === id);
  if (i < 0) return null;
  const old = sets[i];
  const next: AiOptionSet = {
    ...old,
    modified: now,
    brief: plan.brief,
    input: customerInput === undefined ? old.input : customerInput.slice(0, REQUIREMENTS_MAX),
    options: plan.options.slice(0, MAX_OPTIONS).map((o, j) => {
      const prev = old.options[j];
      const opt: SetOption = plainOption(o);
      if (prev?.designId && prev.tier === o.tier) Object.assign(opt, { designId: prev.designId, designName: prev.designName, builtAt: prev.builtAt });
      return opt;
    }),
  };
  sets[i] = next;
  writeSets(crm, sets);
  return next;
}

/** Records the design option an option of a set was built into. */
export function markOptionBuilt(crm: ProjectCrm, setId: string, optionIndex: number, design: { id: string; name: string }, now = Date.now()): boolean {
  const sets = readOptionSets(crm);
  const set = sets.find((s) => s.id === setId);
  const opt = set?.options[optionIndex];
  if (!set || !opt) return false;
  opt.designId = design.id;
  opt.designName = design.name;
  opt.builtAt = now;
  set.modified = now;
  writeSets(crm, sets);
  return true;
}

export function renameOptionSet(crm: ProjectCrm, id: string, title: string, now = Date.now()): void {
  const sets = readOptionSets(crm);
  const set = sets.find((s) => s.id === id);
  if (!set) return;
  set.title = title.trim().slice(0, 200);
  set.modified = now;
  writeSets(crm, sets);
}

/** Removes a set from the history (the designs built from it stay). */
export function removeOptionSet(crm: ProjectCrm, id: string): void {
  writeSets(crm, readOptionSets(crm).filter((s) => s.id !== id));
}

export function addAiEdit(crm: ProjectCrm, rec: AiEditRecord): void {
  const list = [rec, ...readAiEdits(crm).filter((e) => e.id !== rec.id)].slice(0, MAX_AI_EDITS);
  crm.aiEdits = list.map((e) => ({ ...e, request: e.request.slice(0, REQUIREMENTS_MAX), summary: e.summary.slice(0, 8000) }));
}

export function removeAiEdit(crm: ProjectCrm, id: string): void {
  const list = readAiEdits(crm).filter((e) => e.id !== id);
  if (list.length) crm.aiEdits = list;
  else delete crm.aiEdits;
}

/** The plan a set holds, for the dialog's review step. */
export function setPlan(set: AiOptionSet): ProposalPlan {
  return {
    brief: set.brief,
    options: set.options.map(plainOption),
    ...(set.style ? { style: set.style } : {}),
  };
}

/** "$18,000" (no cents). */
export function money(n: number): string {
  return `$${Math.round(n).toLocaleString('en-US')}`;
}

/** "$18,000 to $64,000", or one figure, or '' when no option has a budget. */
export function setBudgetRange(set: Pick<AiOptionSet, 'options'>): string {
  const b = set.options.map((o) => o.budget).filter((x) => x > 0);
  if (!b.length) return '';
  const lo = Math.min(...b);
  const hi = Math.max(...b);
  return lo === hi ? money(lo) : `${money(lo)} to ${money(hi)}`;
}

/** What a set is called in lists: its title, else when it was drafted ("Dec 18, 2:05 PM"). */
export function setTitle(set: Pick<AiOptionSet, 'title' | 'created'>, locale?: string): string {
  if (set.title.trim()) return set.title.trim();
  if (!set.created) return 'Saved options';
  return new Date(set.created).toLocaleString(locale, { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
}

/** Whether the designer picked any options of a set to show the client. */
export function hasClientPicks(set: Pick<AiOptionSet, 'options'>): boolean {
  return set.options.some((o) => o.shown);
}

/**
 * Which options to show first when a set is drafted with several per tier: the first idea (group 1) at each tier,
 * so the client sees one option per price point until the designer picks others.
 */
export function defaultClientPicks(options: Pick<ProposalOption, 'tier' | 'group'>[]): boolean[] {
  const several = options.some((o) => (o.group ?? 1) > 1);
  if (!several) return options.map(() => false);
  const seen = new Set<Tier>();
  return options.map((o) => (seen.has(o.tier) ? false : (seen.add(o.tier), true)));
}

/**
 * Options in budget order (lowest first), with their place in the set, for showing a client: only those the designer
 * picked to show, when any are picked.
 */
export function optionsByBudget(set: Pick<AiOptionSet, 'options'>): { option: SetOption; index: number }[] {
  const order: Record<Tier, number> = { good: 0, better: 1, best: 2, custom: 3 };
  const picks = hasClientPicks(set);
  return set.options
    .map((option, index) => ({ option, index }))
    .filter(({ option }) => !picks || option.shown)
    .sort((a, b) => (a.option.budget || Infinity) - (b.option.budget || Infinity) || order[a.option.tier] - order[b.option.tier]);
}

// ---- what became of the designs built from a set

/** A built option's design: in the projects, in the Trash, or deleted for good (or never reached this device). */
export type BuiltState = 'live' | 'trash' | 'gone';

/**
 * Where each built design is now. `live` and `trashed` are the project ids in the list and in the Trash; with
 * `known` false (the list hasn't been read yet) every built design counts as live, as before.
 */
export function builtStates(sets: AiOptionSet[], live: Set<string>, trashed: Set<string>, known = true): Map<string, BuiltState> {
  const out = new Map<string, BuiltState>();
  for (const s of sets) {
    for (const o of s.options) {
      if (!o.designId) continue;
      out.set(o.designId, !known || live.has(o.designId) ? 'live' : trashed.has(o.designId) ? 'trash' : 'gone');
    }
  }
  return out;
}

/** The options of a set whose design is still in the projects ("3 built"). */
export function liveBuiltCount(set: AiOptionSet, states: Map<string, BuiltState>): number {
  return set.options.filter((o) => o.designId && (states.get(o.designId) ?? 'live') === 'live').length;
}

/** Which options to tick when a set is opened again: those never built, or whose design is gone for good. */
export function optionsToBuild(set: AiOptionSet, states: Map<string, BuiltState>): boolean[] {
  const unbuilt = set.options.map((o) => !o.designId || states.get(o.designId) === 'gone');
  return unbuilt.some(Boolean) ? unbuilt : set.options.map(() => true);
}
