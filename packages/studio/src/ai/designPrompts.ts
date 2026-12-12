// The in-app AI designer's rules and words, kept apart from any SDK or editor so every app sends Gemini the same
// thing: the web app and Landscape Logics for Windows (src/ai/gemini.ts), and Landscape Logics for Mac, which runs this file through
// JavaScriptCore (scripts/native-interop-entry.ts → Resources/web-interop.js) and makes the same requests over REST.
// Models, error handling, the design rules, response schemas, price list, catalog digest and every prompt.
import { DESIGN_TOOL_DECLARATIONS } from './toolDeclarations';
import { DEFAULT_PRICES } from '../data/smartData';
import { appCheckMessage, isAppCheckError } from '../cloud/appCheckToken';

// ------------------------------------------------------------------ models

/** Default model. Keep in sync with ai-model.txt (tests/unit/aiModel.test.ts checks it). Override per browser with localStorage['groundwork.aiModel'] (or move it to Remote Config). */
export const DEFAULT_MODEL = 'gemini-3.1-flash-lite';

/** Tried in this order after the preferred model. Flash-Lite first, the small-pool full Flash last. */
export const FALLBACK_MODELS = [DEFAULT_MODEL, 'gemini-3.5-flash-lite', 'gemini-3.8-flash'];

/**
 * The one step that decides the layout (an option's first full build, or an edit request) runs on the stronger
 * full Flash model; the draft and the review/budget passes stay on the default Flash-Lite. That spends one request
 * from Flash's small daily pool per option. When that pool is used up the build falls back to the normal order.
 * A per-browser override (localStorage['groundwork.aiModel']) wins over this for every step.
 */
export const BUILD_MODEL = 'gemini-3.8-flash';

// ------------------------------------------------------------------ errors

export function errText(e: unknown): string {
  return (e as Error)?.message ?? String(e);
}

/** Any "too many requests" answer: daily or per-minute quota, or the model being short on capacity. */
export function isRateLimit(e: unknown): boolean {
  return /\b429\b|RESOURCE_EXHAUSTED|quota|exhausted/i.test(errText(e));
}

/**
 * The Gemini account itself can't pay (prepaid credits used up, billing off or past due). It applies to every
 * model in the project, so there's no point retrying or falling back: stop and say so.
 */
export const BILLING_RE = /prepayment credits|credits are depleted|BILLING_DISABLED|billing (?:is )?(?:not enabled|disabled|account)|insufficient (?:funds|credit|balance)|payment required|\b402\b/i;
export function isBillingError(e: unknown): boolean {
  return BILLING_RE.test(errText(e));
}

/**
 * The model ran out of time on this request (Google's "Deadline expired" 503/504, or the SDK's own 180 s timeout).
 * That's about this request's size on this model, so retrying the same model would just wait again: move on.
 */
export function isTimeout(e: unknown): boolean {
  return /Deadline expired|DEADLINE_EXCEEDED|\b504\b|Timeout has expired|timed out/i.test(errText(e));
}

/** Google's servers can't take the request right now (503 / UNAVAILABLE without a deadline): treat like busy. */
export function isUnavailable(e: unknown): boolean {
  return /\b503\b|UNAVAILABLE|temporarily unavailable/i.test(errText(e)) && !isTimeout(e);
}

export function isDailyQuota(e: unknown): boolean {
  return isRateLimit(e) && /per ?day|PerDay/i.test(errText(e));
}

/** Turn Firebase AI errors into something a designer can act on. */
export function explainAiError(e: unknown, model: string = DEFAULT_MODEL): string {
  const msg = (e as Error)?.message ?? String(e);
  // Every Firebase AI error names its service host, so match on the error status/reason, never the URL.
  const detail = ` (${msg.slice(0, 400)})`;
  if (isAppCheckError(msg)) return appCheckMessage() + detail;
  if (/SERVICE_DISABLED|has not been used in project|API has not been enabled/i.test(msg)) return 'Firebase AI Logic is not set up for this project. In the Firebase console open AI Services → AI Logic and click Get started (choose the Gemini Developer API).' + detail;
  if (/\b404\b|NOT_FOUND|is not supported/i.test(msg) && /model/i.test(msg)) return `The model "${model}" is not available. Set a different one with localStorage['groundwork.aiModel'] and reload.` + detail;
  if (isBillingError(e))
    return 'Gemini stopped because the project’s AI credits are used up (billing, not a rate limit, so waiting won’t help). Add credits or change the plan in Google AI Studio (ai.studio/projects → this Firebase project → Billing), then try again.' + detail;
  if (/OVERLOADED|overloaded/.test(msg)) return 'Gemini is overloaded right now (Google’s servers are busy; your quota is fine). Try again in a few minutes.' + detail;
  if (/\b429\b|RESOURCE_EXHAUSTED|quota/i.test(msg)) return quotaMessage(msg) + (/per ?day|PerDay|per ?minute|PerMinute/i.test(msg) ? '' : detail);
  return msg;
}

/** Seconds until Gemini accepts requests again, from "Please retry in 3h15m13.06s" or "retryDelay": "11713s". */
export function retrySeconds(msg: string): number | null {
  const m = /retry in\s+((?:\d+h)?(?:\d+m(?!s))?(?:[\d.]+s)?)/i.exec(msg);
  if (m && m[1]) {
    const part = (re: RegExp) => Number(re.exec(m[1])?.[1] ?? 0);
    const s = part(/(\d+)h/) * 3600 + part(/(\d+)m(?!s)/) * 60 + part(/([\d.]+)s/);
    if (s > 0) return s;
  }
  const d = /"retryDelay"\s*:\s*"([\d.]+)s"/.exec(msg);
  return d ? Number(d[1]) : null;
}

function quotaMessage(msg: string): string {
  const daily = /per ?day|PerDay/i.test(msg);
  const limit = /limit:\s*(\d+)/.exec(msg)?.[1];
  const secs = retrySeconds(msg);
  const perMinute = /per ?minute|PerMinute/i.test(msg);
  const what = daily
    ? `Gemini's daily free limit${limit ? ` (${limit} requests a day)` : ''} is used up.`
    : perMinute
      ? `Gemini's per-minute limit${limit ? ` (${limit} requests a minute)` : ''} was reached.`
      : `Gemini's request limit${limit ? ` (${limit})` : ''} was reached.`;
  let when = daily ? ' Try again tomorrow.' : ' Wait a minute and try again.';
  if (secs) {
    const at = new Date(Date.now() + secs * 1000);
    const time = at.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
    const sameDay = at.toDateString() === new Date().toDateString();
    const wait = secs >= 3600 ? `${Math.floor(secs / 3600)} h ${Math.round((secs % 3600) / 60)} min` : secs >= 90 ? `${Math.round(secs / 60)} min` : `${Math.ceil(secs)} s`;
    when = ` Try again ${secs < 90 ? `in ${wait}` : `after ${time}${sameDay ? '' : ' tomorrow'} (in ${wait})`}.`;
  }
  return `${what}${when}${daily ? ' The Blaze plan removes the daily limit.' : ''}`;
}

// ------------------------------------------------------------------ design rules and planning

export const DESIGN_RULES = `You are the design assistant inside Landscape Logics, a 3D landscape and outdoor living design app used by a landscape company to design for and sell to homeowners.

Coordinates and units
- Plan coordinates use the project's units (feet for imperial, meters for metric). Origin = site center. x = east, y = north. get_design reports the site's x_range and y_range and every object's center and size.
- Points are [x, y]; an optional third number in a path is an arc bulge (0.41 ≈ quarter circle).
- Shapes: {"rect": {"x","y","width","depth"}} centered on x,y, {"circle": {"x","y","radius"}}, or {"points": [[x,y], ...]}.
- Hardscape height is the top surface above grade (patios 0 to 0.15 ft). Object rotation 0 faces south; rotation_deg turns counter-clockwise.

The "before"
- The open design was usually made by Property Capture from the real property: aerial photo, terrain, the house from its footprint, neighbors, and existing trees (marked estimatedExisting). Treat all of that as existing conditions.
- Keep the house, neighbors, property lines and existing trees unless the plan explicitly removes them. Build around them; keep new work inside the lot and off the house footprint and neighbors.

How to work
1. Start from the design summary and the plan image (aerial, house, driveway, yard).
2. Use only catalog ids you were given. Prefer plants hardy in the site's USDA zone.
3. Add hardscape (patios, walks), then structures (pergolas, walls, kitchens, fire features), then planting beds and plants, then furniture and lighting.
4. Check your work against the plan image and fix overlaps or misplacements with update_object or delete_objects.
5. Finish with a short plain-language summary (what you added, where, approximate cost). Do not ask questions; make sensible professional choices.`;

// ------------------------------------------------------------------ 1. proposal planning

export type Tier = 'good' | 'better' | 'best' | 'custom';

export interface ProposalOption {
  tier: Tier;
  name: string;
  summary: string;
  scope: string[];
  budget: number;
}

export interface ProposalPlan {
  brief: string;
  options: ProposalOption[];
}

export const PLAN_SCHEMA = {
  type: 'object',
  properties: {
    brief: { type: 'string', description: "2-4 sentence design brief restating the client's goals, constraints, style and budget." },
    options: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          tier: { type: 'string', enum: ['good', 'better', 'best', 'custom'] },
          name: { type: 'string', description: 'short option name, e.g. "Patio Retreat"' },
          summary: { type: 'string', description: 'one sentence for the client' },
          scope: { type: 'array', items: { type: 'string' }, description: '4-10 concrete build items with sizes, materials and locations relative to the house' },
          budget: { type: 'number', description: 'target installed cost in USD' },
        },
        required: ['tier', 'name', 'summary', 'scope', 'budget'],
      },
    },
  },
  required: ['brief', 'options'],
} as const;

export interface PlanInput {
  customerInput: string;
  tiers: Tier[];
  budget?: string;
  zone?: number;
}

// ------------------------------------------------------------------ pricing and catalog

/** Installed unit prices the estimate uses (the project's own prices override the defaults). */
export function priceList(own: Record<string, number> = {}): string {
  const lines = Object.values(DEFAULT_PRICES)
    .filter((d) => d.key !== 'object:allowance')
    .map((d) => `${d.label}: $${own[d.key] ?? d.price}/${d.unit}`);
  return [
    'PRICE LIST (installed USD, used for the estimate):',
    lines.join('; '),
    'Patios/walks price by surface material (pavers, concrete, natural stone); beds count as mulch area; plants price by container (1-3 gal small, 5-7 gal medium, 15 gal large, box/B&B tree); lights per fixture; furniture and decor are not in the estimate.',
  ].join('\n');
}

export const usd = (n: number) => `$${Math.round(n).toLocaleString()}`;

/** Compact catalog so Gemini never spends a request searching for ids. Plants are filtered to the site's zone. */
export function catalogDigest(
  catalogs: { plants: { id: string; common: string; category: string; zones: number[] }[]; materials: { id: string; name: string; category: string }[]; items: { id: string; name: string; category: string }[] },
  zone?: number | null,
): string {
  const plants = catalogs.plants.filter((p) => !zone || (zone >= p.zones[0] && zone <= p.zones[1]));
  const group = <T,>(list: T[], cat: (t: T) => string, line: (t: T) => string) => {
    const m = new Map<string, string[]>();
    for (const t of list) m.set(cat(t), [...(m.get(cat(t)) ?? []), line(t)]);
    return [...m].map(([c, l]) => `[${c}] ${l.join('; ')}`).join('\n');
  };
  return [
    `PLANTS${zone ? ` (hardy in zone ${zone})` : ''} — id=common name:`,
    group(plants, (p) => p.category, (p) => `${p.id}=${p.common}`),
    'MATERIALS — id=name:',
    group(catalogs.materials, (m) => m.category, (m) => `${m.id}=${m.name}`),
    'ITEMS — id=name:',
    group(catalogs.items, (i) => i.category, (i) => `${i.id}=${i.name}`),
  ].join('\n');
}

// ------------------------------------------------------------------ building

/** Tools Gemini may put in a batch. Read-only tools are run by the app and their results sent along. */
export const EDIT_TOOLS = ['add_object', 'add_opening', 'place_plants', 'place_items', 'update_object', 'delete_objects', 'set_terrain', 'set_environment'];

export const BATCH_SCHEMA = {
  type: 'object',
  properties: {
    actions: {
      type: 'array',
      description: 'Edits to run in order.',
      items: {
        type: 'object',
        properties: {
          tool: { type: 'string', enum: EDIT_TOOLS },
          args_json: { type: 'string', description: 'The tool arguments as a JSON object string, following the tool reference.' },
        },
        required: ['tool', 'args_json'],
      },
    },
    done: { type: 'boolean', description: 'true when the design is complete and needs no more edits' },
    summary: { type: 'string', description: 'plain-language summary for the designer: what was added, where, approximate cost' },
  },
  required: ['actions', 'done', 'summary'],
} as const;

/** Tool reference for the prompt, generated from the same declarations the MCP-equivalent tools use. */
export function toolReference(): string {
  return DESIGN_TOOL_DECLARATIONS.filter((d) => EDIT_TOOLS.includes(d.name))
    .map((d) => `${d.name}: ${d.description}\n  args: ${JSON.stringify((d.parameters as any)?.properties ?? {})}`)
    .join('\n');
}

// ------------------------------------------------------------------ prompt text (what Gemini is sent, step by step)

/** The planning request's text; the plan image follows it. */
export function planPromptText(input: PlanInput, prices: string, designText: string): string {
  return [
    'Write proposal options for this property. Do not edit anything yet; another step will build each option.',
    `Options wanted (one each, in this order): ${input.tiers.join(', ')}. Good is the essential scope, Better adds comfort and features, Best is the full vision. Custom follows the client's request exactly.`,
    input.budget ? `Client budget: ${input.budget}. Keep "better" near the budget, "good" below it, "best" may go above.` : '',
    input.zone ? `USDA zone: ${input.zone}.` : '',
    `${prices}\nSize each option's scope so it fits its budget at these prices.`,
    `Customer input (from the site visit / client conversation):\n"""${input.customerInput.trim() || '(none given: propose a balanced backyard upgrade)'}"""`,
    `Current design (the "before"):\n${designText}`,
  ]
    .filter(Boolean)
    .join('\n\n');
}

/** The budget note in the first build request. `baseline` is what the "before" already estimates. */
export function budgetNote(budget: number, baseline: number): string {
  return budget
    ? `BUDGET: the new work must come to about ${usd(budget)} installed (no more than ${usd(budget * 1.1)}). The existing design already estimates ${usd(baseline)}; that does not count. Add up your edits with the price list before replying: sizes of patios, beds and structures, plant counts and containers, and light counts are what drive the cost.`
    : '';
}

/** The first build request's text; the plan image follows it. */
export function buildPromptText(p: { instructions: string; designText: string; catalog: string; prices: string; budgetNote: string }): string {
  return [
    'Return the complete list of edits for this task in one reply, in build order (hardscape, structures, beds, plants, furniture, lighting). Use only ids from the catalog below. Prefer few, larger actions (one place_plants with many positions, not one per plant). New objects get ids you cannot know yet, so do not reference them; you will get a review step with the new ids. Set done=true only if nothing else is needed.',
    `TASK:\n${p.instructions}`,
    `CURRENT DESIGN:\n${p.designText}`,
    `TOOL REFERENCE (args_json must match these):\n${toolReference()}`,
    p.catalog,
    p.prices,
    p.budgetNote,
    'The site plan image with the aerial photo follows.',
  ].join('\n\n');
}

export interface EstimateLineLike {
  label: string;
  qty: number;
  unit: string;
  unitPrice: number;
  total: number;
}

/** Whether a build is more than 10% over its budget (budget 0 = no budget). */
export const isOverBudget = (newWork: number, budget: number) => budget > 0 && newWork > budget * 1.1;

/** The budget part of a review request. */
export function budgetCheck(newWork: number, budget: number, lines: EstimateLineLike[]): string {
  const biggest = [...lines]
    .sort((a, b) => b.total - a.total)
    .slice(0, 8)
    .map((l) => `- ${l.label}: ${l.qty} ${l.unit} x $${l.unitPrice} = ${usd(l.total)}`)
    .join('\n');
  return isOverBudget(newWork, budget)
    ? `OVER BUDGET: the new work estimates ${usd(newWork)} against a target of ${usd(budget)}, ${usd(newWork - budget)} over. Bring it to ${usd(budget)} or less: shrink or delete objects starting with the biggest lines below (smaller patio or beds, cheaper surface material, fewer or smaller-container plants, fewer lights). Do not add anything new. Keep the client's must-haves.\nBiggest cost lines:\n${biggest}`
    : budget
      ? `Budget check: new work estimates ${usd(newWork)} against ${usd(budget)}. Stay at or under it.`
      : '';
}

/** A review request's text, after running a batch; the plan image follows it. */
export function reviewPromptText(p: { ran: number; errors: string[]; designText: string; quantitiesText: string; budgetCheck: string }): string {
  return [
    `Ran ${p.ran} edits.${p.errors.length ? ` These failed:\n${p.errors.join('\n')}` : ' All succeeded.'}`,
    `DESIGN NOW (with the new ids):\n${p.designText}`,
    `QUANTITIES AND COST:\n${p.quantitiesText}`,
    p.budgetCheck,
    'Check the plan image below for overlaps, misplacements, things off the lot or on the house, and the budget. Return only the corrective edits (update_object / delete_objects / additions), or done=true with an empty list and the final summary.',
  ].join('\n\n');
}

/** The instruction for edit mode: a plain request applied to the open design. */
export const editInstructions = (request: string) => `Make these changes to the open design, keeping everything else as it is:\n"""${request.trim()}"""`;

/** How many review passes a build gets (plus 2 budget-only passes when it has a budget). */
export const REVIEW_PASSES = 2;

/** Instructions for building one proposal option on a copy of the "before". */
export function optionInstructions(plan: ProposalPlan, opt: ProposalOption, customerInput: string): string {
  return [
    `Build this proposal option on the open design (a copy of the client's "before").`,
    `Design brief: ${plan.brief}`,
    `Customer input:\n"""${customerInput.trim()}"""`,
    `Option: ${opt.name} (${opt.tier}). ${opt.summary}`,
    `Target installed cost: about $${Math.round(opt.budget).toLocaleString()}.`,
    `Scope:\n${opt.scope.map((s) => `- ${s}`).join('\n')}`,
  ].join('\n\n');
}
