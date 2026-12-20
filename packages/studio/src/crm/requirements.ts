// The client's requirements (what they asked for) and the AI brief, kept so they outlast the Design with AI dialog.
//   client.requirements   on the client record (synced at users/{uid}/clients), shared by all of that client's designs
//   crm.requirements      on the project, for a design with no saved client (and a copy of the client's when the
//                         dialog drafts options, so the design keeps what it was drafted from)
//   crm.aiPlan            on the "before" design: the customer input, Gemini's brief and the drafted options, so the
//                         dialog can reopen them without another AI call. aiPlan.style is how they were drafted:
//                         'ideas' (different ideas at rising budgets) or 'sizes' (one design at three sizes);
//                         missing on plans from before Dec 2026
//   crm.aiBrief           on each built option: the brief and the option it was built from
// The Mac app (AIDesignSheet.swift, ClientRecord in CRM.swift) reads and writes the same fields.
import type { ClientRecord, ProjectCrm } from './types';
import { PLAN_STYLES, type PlanStyle, type ProposalOption, type ProposalPlan, type Tier } from '../ai/designPrompts';

/** Longest requirements text kept (also the Firestore rules' limit on client.requirements). */
export const REQUIREMENTS_MAX = 20000;

export interface SavedAiPlan extends ProposalPlan {
  /** the customer input the plan was drafted from */
  input: string;
  /** epoch ms */
  created: number;
}

export interface SavedAiBrief {
  brief: string;
  option: ProposalOption;
  /** epoch ms */
  created: number;
  /** the "before" design it was built from, and the option set there (crm/aiHistory.ts) */
  sourceId?: string;
  setId?: string;
}

const TIERS: readonly Tier[] = ['good', 'better', 'best', 'custom'];

function str(v: unknown, max: number): string | null {
  return typeof v === 'string' ? v.slice(0, max) : null;
}

function cleanOption(raw: unknown): ProposalOption | null {
  if (!raw || typeof raw !== 'object') return null;
  const o = raw as Record<string, unknown>;
  const tier = TIERS.includes(o.tier as Tier) ? (o.tier as Tier) : null;
  const name = str(o.name, 300);
  const summary = str(o.summary, 4000) ?? '';
  const scope = Array.isArray(o.scope) ? o.scope.filter((s): s is string => typeof s === 'string').slice(0, 60).map((s) => s.slice(0, 1000)) : [];
  const budget = typeof o.budget === 'number' && Number.isFinite(o.budget) ? Math.max(0, o.budget) : 0;
  if (!tier || name === null) return null;
  return { tier, name, summary, scope, budget };
}

function cleanCreated(v: unknown): number {
  return typeof v === 'number' && Number.isFinite(v) && v > 0 ? v : 0;
}

/** A saved plan read back from a project (which may come from another app or an older version), or null. */
export function readAiPlan(crm: ProjectCrm | undefined): SavedAiPlan | null {
  const raw = (crm as { aiPlan?: unknown } | undefined)?.aiPlan;
  if (!raw || typeof raw !== 'object') return null;
  const p = raw as Record<string, unknown>;
  const brief = str(p.brief, 8000);
  const options = Array.isArray(p.options) ? p.options.map(cleanOption).filter((o): o is ProposalOption => !!o) : [];
  if (brief === null || !options.length) return null;
  const style = PLAN_STYLES.includes(p.style as PlanStyle) ? (p.style as PlanStyle) : undefined;
  return { brief, options, ...(style ? { style } : {}), input: str(p.input, REQUIREMENTS_MAX) ?? '', created: cleanCreated(p.created) };
}

/** The brief a built option was made from, or null. */
export function readAiBrief(crm: ProjectCrm | undefined): SavedAiBrief | null {
  const raw = (crm as { aiBrief?: unknown } | undefined)?.aiBrief;
  if (!raw || typeof raw !== 'object') return null;
  const b = raw as Record<string, unknown>;
  const brief = str(b.brief, 8000);
  const option = cleanOption(b.option);
  if (brief === null || !option) return null;
  const out: SavedAiBrief = { brief, option, created: cleanCreated(b.created) };
  const sourceId = str(b.sourceId, 200);
  const setId = str(b.setId, 200);
  if (sourceId) out.sourceId = sourceId;
  if (setId) out.setId = setId;
  return out;
}

export function makeAiPlan(plan: ProposalPlan, input: string, now = Date.now()): SavedAiPlan {
  return {
    brief: plan.brief,
    options: plan.options.map((o) => ({ tier: o.tier, name: o.name, summary: o.summary, scope: o.scope.map((s) => s.trim()).filter(Boolean), budget: o.budget })),
    ...(plan.style ? { style: plan.style } : {}),
    input: input.slice(0, REQUIREMENTS_MAX),
    created: now,
  };
}

export function makeAiBrief(plan: ProposalPlan, option: ProposalOption, now = Date.now(), from?: { sourceId: string; setId?: string }): SavedAiBrief {
  const b: SavedAiBrief = {
    brief: plan.brief,
    option: { tier: option.tier, name: option.name, summary: option.summary, scope: [...option.scope], budget: option.budget },
    created: now,
  };
  if (from) {
    b.sourceId = from.sourceId;
    if (from.setId) b.setId = from.setId;
  }
  return b;
}

/** The requirements for a design: its client's when it has a saved client with some, else the design's own. */
export function requirementsFor(crm: ProjectCrm | undefined, client: ClientRecord | null | undefined): string {
  const fromClient = client && crm?.clientId === client.id ? (client.requirements ?? '').trim() : '';
  return fromClient || (crm?.requirements ?? '').trim();
}

/** The heading the site visit brief goes under in the dialog's customer input (also the Mac's ClientRequirements). */
export const VISIT_BRIEF_HEADING = 'From the site visit (reviewed in Landscape Logics Field):';

/**
 * What the Design with AI dialog starts from: the saved requirements, else what the CRM already knows (the design's
 * notes and the client's notes), with the open revisions added either way. `visitBrief` is the newest field summary
 * reviewed on the phone for this design (cloud/fieldSummaries.ts: the walk and talk notes, sorted into client wishes,
 * problems and measurements); it's added unless the text already holds it.
 */
export function aiDialogPrefill(
  notes: string | undefined,
  crm: ProjectCrm | undefined,
  client: ClientRecord | null | undefined,
  visitBrief?: string,
): string {
  const revisions = (crm?.revisions ?? []).filter((r) => !r.done).map((r) => `- ${r.text}`).join('\n');
  const req = requirementsFor(crm, client);
  const n = notes?.trim() ?? '';
  const cn = client?.notes?.trim() ?? '';
  const base = req
    ? [req, revisions && !req.includes(revisions) ? revisions : ''].filter(Boolean).join('\n\n')
    : [n, cn && cn !== n ? cn : '', revisions].filter(Boolean).join('\n\n');
  const brief = visitBrief?.trim() ?? '';
  return brief && !base.includes(brief) ? [base, `${VISIT_BRIEF_HEADING}\n${brief}`].filter(Boolean).join('\n\n') : base;
}

/** Requirements text as saved: trimmed and capped. */
export function cleanRequirements(text: string): string {
  return text.trim().slice(0, REQUIREMENTS_MAX);
}
