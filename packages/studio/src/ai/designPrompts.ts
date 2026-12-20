// The in-app AI designer's rules and words, kept apart from any SDK or editor so every app sends Gemini the same
// thing: the web app and Landscape Logics for Windows (src/ai/gemini.ts), and Landscape Logics for Mac, which runs this file through
// JavaScriptCore (scripts/native-interop-entry.ts → Resources/web-interop.js) and makes the same requests over REST.
// Models, error handling, the design rules, response schemas, price list, catalog digest and every prompt.
import { DESIGN_TOOL_DECLARATIONS } from './toolDeclarations';
import { DEFAULT_PRICES } from '../data/smartData';
import { appCheckMessage, isAppCheckError } from '../cloud/appCheckToken';
import { picksText } from './ideas';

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
  /** with several options per tier: which idea (or, one plan at three sizes, which plan) it belongs to, from 1 */
  group?: number;
  /** picked by the designer to show the client (the client view shows only these when any are picked) */
  shown?: boolean;
}

/** Most options asked for per tier (nine options in all: three at each of Good, Better and Best). */
export const MAX_PER_TIER = 3;

/**
 * How the options relate. 'ideas': a different design idea per option at rising budgets (the default).
 * 'sizes': one design at three sizes, each tier keeping everything in the one below and adding to it.
 */
export type PlanStyle = 'ideas' | 'sizes';
export const PLAN_STYLES: readonly PlanStyle[] = ['ideas', 'sizes'];
export const DEFAULT_PLAN_STYLE: PlanStyle = 'ideas';

export interface ProposalPlan {
  brief: string;
  options: ProposalOption[];
  /** how the options were drafted (missing on plans saved before Dec 2026: treat as 'sizes', the old behaviour) */
  style?: PlanStyle;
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
          group: { type: 'integer', description: 'when several options share a tier: which idea or plan this one belongs to, from 1' },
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
  /** default 'ideas' */
  style?: PlanStyle;
  /** options wanted per tier (default 1; 3 drafts nine for the designer to choose from). Custom always gets one. */
  perTier?: number;
  /** idea cards the designer picked (ideas.ts): each steers an option, or all of them the one plan */
  picks?: { name: string; pitch: string; scope: string[] }[];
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
const TIER_ORDER: readonly Tier[] = ['good', 'better', 'best', 'custom'];
const LADDER: readonly Tier[] = ['good', 'better', 'best'];

/** What the options should be, for the planning prompt. */
function styleText(style: PlanStyle, tiers: Tier[], perTier = 1): string {
  const ladder = tiers.filter((t) => t !== 'custom');
  if (perTier > 1 && ladder.length) {
    const custom = tiers.includes('custom') ? ' The one custom option follows the client\'s request exactly, at whatever budget it needs.' : '';
    const rising = ladder.length > 1 ? `Within each group, budgets rise ${ladder.join(' < ')}, each at least 20% above the one before.` : '';
    return style === 'sizes'
      ? `Make ${perTier} DIFFERENT plans (group 1 to ${perTier}), each with its own main feature, layout and character, and give each plan ${ladder.length > 1 ? `${ladder.length} sizes (${ladder.join(', ')})` : `a ${ladder[0]} size`}: within a group, each larger option keeps everything in the smaller one (same layout, same materials) and adds to it. List every item in each option's scope, repeating the smaller option's items, because each option is built on its own. Name each option after its plan and size. ${rising}${custom}`
      : `Make every option a DIFFERENT design idea: ${perTier} distinct concepts at each tier (number them group 1 to ${perTier} within the tier), each with its own main feature, layout and character, so the designer has a wide choice and can pick the best ones to show the client. No two options should share a concept. Every option still meets the client's must-haves. Give each a distinct, client-friendly name. ${rising} The cheaper ideas are simpler, not worse: each should look finished on its own.${custom}`;
  }
  const custom = tiers.includes('custom') ? ' Custom follows the client\'s request exactly, at whatever budget it needs.' : '';
  if (ladder.length < 2) return `Make the ${ladder[0] ?? 'custom'} option the best fit for the client.${custom}`;
  const rising = `Budgets must rise in that order (${ladder.join(' < ')}), each at least 20% above the one before.`;
  return style === 'sizes'
    ? `Make the ${ladder.join(', ')} options ONE design at ${ladder.length} sizes: good is the essential scope, better is good plus comfort and features, best is better plus the full vision. Each larger option keeps everything in the smaller one (same layout, same materials) and adds to it, so the client can see what each step up buys. List every item in each option's scope, repeating the smaller option's items, because each option is built on its own. ${rising}${custom}`
    : `Make the ${ladder.join(', ')} options ${ladder.length} DIFFERENT design ideas, not one plan at different sizes: each has its own main feature, layout and character (for example a dining terrace by the house, a play lawn with a shaded seating corner, a fire-pit garden at the back), so the client has a real choice. Every option still meets the client's must-haves. Give each a distinct, client-friendly name. ${rising} The cheaper ideas are simpler, not worse: each should look finished on its own.${custom}`;
}

export function planPromptText(input: PlanInput, prices: string, designText: string): string {
  const style = input.style ?? DEFAULT_PLAN_STYLE;
  const ladder = input.tiers.filter((t) => t !== 'custom');
  const k = perTierOf(input.perTier);
  return [
    'Write proposal options for this property. Do not edit anything yet; another step will build each option.',
    k > 1 && ladder.length
      ? `Options wanted: exactly ${wantedCount(input.tiers, k)}: ${k} for each of these tiers (${ladder.join(', ')})${input.tiers.includes('custom') ? ' and 1 custom' : ''}, with group set from 1 to ${k} within each tier. Keep each option's scope to 4-7 items.`
      : `Options wanted: exactly ${input.tiers.length}, one for each of these tiers, in this order: ${input.tiers.join(', ')}.`,
    styleText(style, input.tiers, k),
    picksText(input.picks ?? [], input.tiers, style, k),
    input.budget
      ? ladder.length > 1
        ? `Client budget: ${input.budget}. Keep "${ladder[0]}" below or at the low end of it, ${ladder.length > 2 ? `"${ladder[1]}" near it, ` : ''}and "${ladder[ladder.length - 1]}" at the top of it or up to 25% above.`
        : `Client budget: ${input.budget}. Stay within it.`
      : '',
    input.zone ? `USDA zone: ${input.zone}.` : '',
    `${prices}\nSize each option's scope so it fits its budget at these prices.`,
    'Write every scope item as something to build, with its size, material and where it goes relative to the house (for example "16 x 20 ft flagstone patio off the back door, south of the house").',
    `Customer input (from the site visit / client conversation):\n"""${input.customerInput.trim() || '(none given: propose a balanced backyard upgrade)'}"""`,
    siteLayoutText(designText),
    `Current design (the "before"):\n${designText}`,
  ]
    .filter(Boolean)
    .join('\n\n');
}

/** Options per tier, kept to 1..MAX_PER_TIER. */
export function perTierOf(n: unknown): number {
  const v = typeof n === 'number' && Number.isFinite(n) ? Math.round(n) : 1;
  return Math.max(1, Math.min(MAX_PER_TIER, v));
}

/** How many options a plan asks for: `perTier` for each ladder tier, one custom. */
export function wantedCount(tiers: Tier[], perTier = 1): number {
  const k = perTierOf(perTier);
  return tiers.reduce((n, t) => n + (t === 'custom' ? 1 : k), 0);
}

/** The asking-again note when a plan came back short of options. */
export function planRetryText(got: number, tiers: Tier[], perTier = 1): string {
  const k = perTierOf(perTier);
  if (k > 1) return `Your answer had ${got} usable option${got === 1 ? '' : 's'}. Answer again with exactly ${wantedCount(tiers, k)}: ${k} for each of ${tiers.filter((t) => t !== 'custom').join(', ')}${tiers.includes('custom') ? ' and 1 custom' : ''}, group 1 to ${k} within each tier.`;
  return `Your answer had ${got} usable option${got === 1 ? '' : 's'}. Answer again with exactly ${tiers.length}, one for each of these tiers in this order: ${tiers.join(', ')}.`;
}

// ------------------------------------------------------------------ reading the model's answers

/** JSON from a model reply, allowing a ```json fence around it. Throws a readable error. */
export function parseModelJson(text: string): unknown {
  const t = String(text ?? '').trim().replace(/^```(?:json)?\s*/i, '').replace(/\s*```$/, '');
  try {
    return JSON.parse(t);
  } catch {
    throw new Error('Gemini sent a reply that could not be read (not valid JSON). Try again.');
  }
}

function money(v: unknown): number {
  const n = typeof v === 'number' ? v : typeof v === 'string' ? Number(v.replace(/[^0-9.]/g, '')) : NaN;
  return Number.isFinite(n) && n > 0 ? n : 0;
}

/**
 * A drafted plan, made dependable: exactly the requested tiers (`perTier` of each ladder tier, one custom, in tier
 * order; options with a missing or repeated tier fill the gaps), budgets that rise from good to best (within each
 * group when there are several per tier: if the model mixed them up, the cheapest becomes good and so on), and blank
 * scope lines dropped. With several per tier each option gets a group (1..perTier). `missing` lists one tier for
 * every slot it could not fill.
 */
export function normalizePlan(raw: unknown, tiers: Tier[], style: PlanStyle = DEFAULT_PLAN_STYLE, perTier = 1): { plan: ProposalPlan; missing: Tier[] } {
  const k = perTierOf(perTier);
  const r = (raw && typeof raw === 'object' ? raw : {}) as { brief?: unknown; options?: unknown };
  const wanted = TIER_ORDER.filter((t) => tiers.includes(t));
  const slotsFor = (t: Tier) => (t === 'custom' ? 1 : k);
  const all: (ProposalOption & { g: number })[] = (Array.isArray(r.options) ? r.options : [])
    .map((o): (ProposalOption & { g: number }) | null => {
      if (!o || typeof o !== 'object') return null;
      const x = o as Record<string, unknown>;
      const scope = (Array.isArray(x.scope) ? x.scope : typeof x.scope === 'string' ? x.scope.split('\n') : [])
        .map((s) => String(s ?? '').replace(/^\s*[-•*]\s*/, '').trim())
        .filter(Boolean);
      const name = typeof x.name === 'string' ? x.name.trim() : '';
      if (!name && !scope.length) return null;
      const tier = String(x.tier ?? '').toLowerCase().trim() as Tier;
      const g = typeof x.group === 'number' && Number.isInteger(x.group) && x.group >= 1 && x.group <= k ? x.group : 0;
      return { tier, name: name || 'Option', summary: typeof x.summary === 'string' ? x.summary.trim() : '', scope, budget: money(x.budget), g };
    })
    .filter((o): o is ProposalOption & { g: number } => !!o);
  const used = new Set<object>();
  const byTier = new Map<Tier, (ProposalOption & { g: number })[]>(wanted.map((t) => [t, []]));
  for (const t of wanted) {
    for (const o of all) {
      if (byTier.get(t)!.length >= slotsFor(t)) break;
      if (!used.has(o) && o.tier === t) (used.add(o), byTier.get(t)!.push(o));
    }
  }
  const spare = all.filter((o) => !used.has(o));
  for (const t of wanted) while (byTier.get(t)!.length < slotsFor(t) && spare.length) byTier.get(t)!.push(spare.shift()!);
  // Groups within a tier: the model's own when it gave distinct ones, otherwise the next free number.
  for (const t of wanted) {
    const list = byTier.get(t)!;
    const taken = new Set<number>();
    for (const o of list) if (o.g && !taken.has(o.g)) taken.add(o.g);
    else o.g = 0;
    for (const o of list) {
      if (o.g) continue;
      let g = 1;
      while (taken.has(g)) g++;
      o.g = g;
      taken.add(g);
    }
    list.sort((a, b) => a.g - b.g);
  }
  // good < better < best: within each group, hand the ladder tiers out by price.
  for (let g = 1; g <= k; g++) {
    const ladderTiers = wanted.filter((t) => LADDER.includes(t) && byTier.get(t)!.some((o) => o.g === g));
    const opts = ladderTiers.map((t) => byTier.get(t)!.find((o) => o.g === g)!).sort((a, b) => a.budget - b.budget);
    const lists = ladderTiers.map((t) => byTier.get(t)!.filter((o) => o.g !== g));
    ladderTiers.forEach((t, i) => byTier.set(t, [...lists[i], opts[i]].sort((a, b) => a.g - b.g)));
  }
  const options = wanted.flatMap((t) =>
    byTier.get(t)!.map(({ g, ...o }) => (k > 1 && t !== 'custom' ? { ...o, tier: t, group: g } : { ...o, tier: t })),
  );
  return {
    plan: { brief: typeof r.brief === 'string' ? r.brief.trim() : '', options, style },
    missing: wanted.flatMap((t) => Array.from({ length: Math.max(0, slotsFor(t) - byTier.get(t)!.length) }, () => t)),
  };
}

/** One batch reply, made safe to run: actions with a tool name (args_json as text), done and summary. Throws on bad JSON. */
export function parseBatch(text: string): { actions: { tool: string; args_json: string }[]; done: boolean; summary: string } {
  const r = (parseModelJson(text) ?? {}) as Record<string, unknown>;
  const actions = (Array.isArray(r.actions) ? r.actions : [])
    .filter((a): a is Record<string, unknown> => !!a && typeof a === 'object' && typeof (a as { tool?: unknown }).tool === 'string')
    .map((a) => ({ tool: String(a.tool), args_json: typeof a.args_json === 'string' ? a.args_json : JSON.stringify(a.args_json ?? a.args ?? {}) }));
  return { actions, done: r.done === true, summary: typeof r.summary === 'string' ? r.summary : '' };
}

/** The asking-again note after a batch reply that could not be read. */
export const BAD_REPLY_TEXT = 'Your last reply was not valid JSON for the response schema, so none of it was run. Send the complete list of edits again as valid JSON.';

// ------------------------------------------------------------------ where things are on the lot

type Box = { minX: number; maxX: number; minY: number; maxY: number };
const SIDES = ['north', 'south', 'east', 'west'] as const;
type Side = (typeof SIDES)[number];
const OPPOSITE: Record<Side, Side> = { north: 'south', south: 'north', east: 'west', west: 'east' };

/**
 * A plain sentence or two on the lot's layout, worked out from a get_design summary: which side the street and
 * front are on, where the back yard is and how big. The model otherwise has to infer it from coordinates and
 * often puts the "back" patio out front. Empty when the summary has no lot or house.
 */
export function siteLayoutText(designText: string): string {
  let d: any;
  try {
    d = JSON.parse(designText);
  } catch {
    return '';
  }
  const xr = d?.site?.x_range, yr = d?.site?.y_range;
  const objs: any[] = Array.isArray(d?.objects) ? d.objects : [];
  // The center is the shape's centroid, so an L-shaped house's box comes from its corners when it has them.
  const box = (o: any): Box | null =>
    Array.isArray(o?.corners) && o.corners.length > 2 && o.corners.every((c: unknown) => Array.isArray(c))
      ? { minX: Math.min(...o.corners.map((c: number[]) => c[0])), maxX: Math.max(...o.corners.map((c: number[]) => c[0])), minY: Math.min(...o.corners.map((c: number[]) => c[1])), maxY: Math.max(...o.corners.map((c: number[]) => c[1])) }
      : Array.isArray(o?.center) && Array.isArray(o?.size)
      ? { minX: o.center[0] - o.size[0] / 2, maxX: o.center[0] + o.size[0] / 2, minY: o.center[1] - o.size[1] / 2, maxY: o.center[1] + o.size[1] / 2 }
      : null;
  const lotObj = objs.find((o) => o?.type === 'propertyLine');
  const lot = box(lotObj) ?? (Array.isArray(xr) && Array.isArray(yr) ? { minX: xr[0], maxX: xr[1], minY: yr[0], maxY: yr[1] } : null);
  const houses = objs.filter((o) => o?.type === 'house' && box(o)).sort((a, b) => b.size[0] * b.size[1] - a.size[0] * a.size[1]);
  if (!lot || !houses.length) return '';
  const h = box(houses[0])!;
  const room: Record<Side, number> = { north: lot.maxY - h.maxY, south: h.minY - lot.minY, east: lot.maxX - h.maxX, west: h.minX - lot.minX };
  const nearestEdge = (b: Box): Side => {
    const dist: Record<Side, number> = { north: lot.maxY - b.maxY, south: b.minY - lot.minY, east: lot.maxX - b.maxX, west: b.minX - lot.minX };
    return SIDES.reduce((a, s) => (dist[s] < dist[a] ? s : a));
  };
  const drive = objs.find((o) => o?.type === 'hardscape' && o?.kind === 'driveway' && box(o));
  const street: Side | null = drive ? nearestEdge(box(drive)!) : null;
  const back: Side = street ? OPPOSITE[street] : SIDES.reduce((a, s) => (room[s] > room[a] ? s : a));
  const u = d?.units === 'm' ? 'm' : 'ft';
  const r = (n: number) => Math.max(0, Math.round(n));
  const backDepth = room[back];
  const backWidth = back === 'north' || back === 'south' ? lot.maxX - lot.minX : lot.maxY - lot.minY;
  const sides = SIDES.filter((s) => s !== back && s !== street);
  return [
    'SITE LAYOUT (worked out from the design below; x = east, y = north):',
    street
      ? `- The street and the front of the house are on the ${street} side (the driveway reaches that edge). The back yard is ${back} of the house: about ${r(backWidth)} x ${r(backDepth)} ${u} between the house and the ${back} lot line.`
      : `- The largest open area is ${back} of the house: about ${r(backWidth)} x ${r(backDepth)} ${u}.`,
    `- Room beside the house: ${sides.map((s) => `${s} ${r(room[s])} ${u}`).join(', ')}.`,
    `- Put outdoor living (patios, dining, fire, play) in the ${street ? 'back yard' : `${back} area`} unless the client asks otherwise; keep the front for curb appeal.`,
  ].join('\n');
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
  const smaller = LADDER.includes(opt.tier)
    ? plan.options.filter((o) => o !== opt && (o.group ?? 1) === (opt.group ?? 1) && LADDER.includes(o.tier) && LADDER.indexOf(o.tier) < LADDER.indexOf(opt.tier))
    : [];
  return [
    `Build this proposal option on the open design (a copy of the client's "before").`,
    `Design brief: ${plan.brief}`,
    `Customer input:\n"""${customerInput.trim()}"""`,
    `Option: ${opt.name} (${opt.tier}). ${opt.summary}`,
    `Target installed cost: about $${Math.round(opt.budget).toLocaleString()}.`,
    `Scope:\n${opt.scope.filter((s) => s.trim()).map((s) => `- ${s.trim()}`).join('\n')}`,
    plan.style === 'sizes' && smaller.length
      ? `This is a larger size of the same design as ${smaller.map((o) => `"${o.name}"`).join(' and ')}, which other copies get. Use the same layout, positions and materials for what they share, so the options look like steps up of one plan.`
      : plan.style === 'ideas' && plan.options.length > 1
        ? 'This is one of several different design ideas for the client. Build this one\'s own concept; do not hedge toward the others.'
        : '',
  ]
    .filter(Boolean)
    .join('\n\n');
}
