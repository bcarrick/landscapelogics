// Idea cards for AI proposal options: things worth showing the client for this yard, offered the moment the designer
// opens the options form, before any typing.
//   starterIdeas()   instant, no AI call: a short list picked from what the design already has (no patio, no
//                    lighting...) and words in the customer input (kids, privacy, low maintenance...).
//   ideasPromptText  the quick Gemini request for fresh ideas made for this property (IDEAS_SCHEMA → normalizeIdeas).
//   picksText        how the ideas the designer picked steer the drafted options (in planPromptText).
//   ideaToOption     an idea added to a set as one more option, with no AI call.
//   remixPromptText  redraft one option of a set: another idea, cheaper, or bigger.
// Kept apart from any SDK or editor, like designPrompts.ts, so Landscape Logics for Mac runs the same code through
// JavaScriptCore (scripts/native-interop-entry.ts). The newest batch of ideas is kept on the design as crm.aiIdeas.
import type { ProposalOption, ProposalPlan, Tier } from './designPrompts';

export interface DesignIdea {
  /** a stable slug for a starter idea; 'ai-…' for one Gemini suggested */
  id: string;
  emoji: string;
  name: string;
  /** one sentence for the client */
  pitch: string;
  /** why it suits this yard (AI ideas; starters say which words or gaps they came from) */
  why?: string;
  /** 2-6 things to build, with sizes and places */
  scope: string[];
  /** rough installed cost in USD */
  budget: number;
  source: 'starter' | 'ai';
}

/** What the design already has, read from a get_design summary (JSON text). Unknown text reads as an empty yard. */
export interface YardFeatures {
  patio: boolean;
  walkway: boolean;
  fire: boolean;
  lights: boolean;
  shade: boolean;
  kitchen: boolean;
  water: boolean;
  beds: boolean;
  plants: number;
  lawn: boolean;
  play: boolean;
  pool: boolean;
}

export function yardFeatures(designText: string): YardFeatures {
  let objs: Record<string, unknown>[] = [];
  try {
    const d = JSON.parse(designText);
    if (Array.isArray(d?.objects)) objs = d.objects.filter((o: unknown) => o && typeof o === 'object');
  } catch {
    /* not a summary: nothing known */
  }
  const text = (o: Record<string, unknown>) => [o.type, o.kind, o.name, o.item, o.label, o.common].filter((v) => typeof v === 'string').join(' ').toLowerCase();
  const any = (re: RegExp) => objs.some((o) => re.test(text(o)));
  const kind = (k: string) => objs.some((o) => o.type === 'hardscape' && o.kind === k);
  return {
    patio: kind('patio') || objs.some((o) => o.type === 'deck') || any(/\bpatio\b/),
    walkway: kind('walkway') || kind('step') || any(/\b(walk|path|stepping)/),
    fire: any(/fire/),
    lights: objs.some((o) => o.type === 'stringLights') || any(/\b(light|lantern|sconce|lamp)/),
    shade: objs.some((o) => o.type === 'pergola') || any(/\b(pergola|umbrella|gazebo|shade sail|awning)/),
    kitchen: objs.some((o) => o.type === 'kitchen') || kind('kitchen') || any(/\b(grill|kitchen|bbq)/),
    water: kind('pond') || kind('stream') || any(/\b(fountain|pond|water feature|birdbath)/),
    beds: kind('bed') || objs.some((o) => o.type === 'planter'),
    plants: objs.filter((o) => o.type === 'plant' && !/estimated|existing/i.test(String(o.name ?? ''))).length,
    lawn: kind('lawn'),
    play: any(/\b(swing|play|slide|trampoline|sandbox)/),
    pool: kind('pool') || kind('spa'),
  };
}

interface Starter {
  id: string;
  emoji: string;
  name: string;
  pitch: string;
  scope: string[];
  budget: number;
  /** words in the customer input that make it a strong fit */
  words?: RegExp;
  /** a gap in the design that makes it worth offering */
  gap?: (f: YardFeatures) => boolean;
  /** offered only when its words match */
  onlyIfAsked?: boolean;
  /** small default pull, so a blank yard still gets a balanced list */
  base?: number;
}

const STARTERS: Starter[] = [
  {
    id: 'patio-retreat',
    emoji: '🪑',
    name: 'Patio retreat',
    pitch: 'A roomy patio off the back door for dining and lounging.',
    scope: ['16 x 20 ft paver patio off the back door', 'Dining set for six', 'Low planting bed along the patio edge'],
    budget: 16000,
    words: /\b(patio|entertain|dining|hosting|guests|outdoor living|lounge|seating)/,
    gap: (f) => !f.patio,
    base: 3,
  },
  {
    id: 'fire-pit',
    emoji: '🔥',
    name: 'Fire pit circle',
    pitch: 'A round gathering spot with a fire pit and seating for evenings.',
    scope: ['14 ft round flagstone pad in the back yard', 'Fire pit at the center', 'Four Adirondack chairs'],
    budget: 6500,
    words: /\b(fire|s'?mores|evening|night|cozy|gather)/,
    gap: (f) => !f.fire,
    base: 2,
  },
  {
    id: 'evening-glow',
    emoji: '✨',
    name: 'Evening glow',
    pitch: 'Path lights, uplights on the trees and string lights over the patio.',
    scope: ['Low-voltage path lights along the walk', 'Uplights on the two largest trees', 'String lights over the seating area'],
    budget: 4500,
    words: /\b(light|lighting|night|evening|dark|safety)/,
    gap: (f) => !f.lights,
    base: 2,
  },
  {
    id: 'privacy-screen',
    emoji: '🌲',
    name: 'Privacy screen',
    pitch: 'Evergreens and a slatted screen to block the neighbors\' view.',
    scope: ['Row of evergreen screening shrubs along the back lot line', 'Two 6 ft slatted wood privacy panels by the patio', 'Mulched bed under the screen'],
    budget: 8000,
    words: /\b(privacy|private|neighbou?rs?|screen|block|view|noise|seclud)/,
    base: 1,
  },
  {
    id: 'pollinator-garden',
    emoji: '🦋',
    name: 'Pollinator garden',
    pitch: 'A colorful native border that hums with bees and butterflies.',
    scope: ['Curved 4 ft deep native perennial border', 'Flowering shrubs for spring to fall color', 'Stepping stones through the planting'],
    budget: 5500,
    words: /\b(pollinator|butterfl|bees?\b|native|wildlife|birds?|flowers?|colou?r)/,
    gap: (f) => f.plants < 6,
    base: 1,
  },
  {
    id: 'low-maintenance',
    emoji: '🧹',
    name: 'Easy-care makeover',
    pitch: 'Less mowing and weeding: hardy shrubs, mulch and gravel accents.',
    scope: ['Replace part of the lawn with mulched shrub beds', 'Pea gravel side yard', 'Drip irrigation for the beds'],
    budget: 7500,
    words: /\b(low[- ]?maint|easy|busy|no time|less (mowing|work)|weed|drought|xeri)/,
    onlyIfAsked: true,
  },
  {
    id: 'play-lawn',
    emoji: '⚽',
    name: 'Play lawn',
    pitch: 'Open lawn for games, with a play set tucked to one side.',
    scope: ['Level open lawn in the back yard', 'Play set on a mulch pad at the side', 'Bench where parents can watch'],
    budget: 9000,
    words: /\b(kids?|child|children|play|swing|games?|family|toddler|soccer)/,
    gap: (f) => !f.play,
    onlyIfAsked: true,
  },
  {
    id: 'dog-friendly',
    emoji: '🐕',
    name: 'Dog-friendly yard',
    pitch: 'Tough turf, a run along the fence and plants dogs can\'t wreck.',
    scope: ['Durable lawn area for the dog', 'Gravel run along the side fence', 'Raised beds to keep paws out of plantings'],
    budget: 6000,
    words: /\b(dogs?|pets?|puppy)/,
    onlyIfAsked: true,
  },
  {
    id: 'outdoor-kitchen',
    emoji: '🍔',
    name: 'Grill station',
    pitch: 'A built-in grill and counter right next to the dining area.',
    scope: ['L-shaped grill island with counter space', 'Paver pad joining the patio', 'Bar seating for four'],
    budget: 18000,
    words: /\b(grill|bbq|barbecue|cook|kitchen|entertain|hosting)/,
    gap: (f) => !f.kitchen,
  },
  {
    id: 'shade-pergola',
    emoji: '⛱️',
    name: 'Shade pergola',
    pitch: 'A pergola over the seating so the patio works on hot afternoons.',
    scope: ['12 x 14 ft cedar pergola over the patio', 'Climbing vines on two posts', 'Ceiling fan or string lights under it'],
    budget: 11000,
    words: /\b(shade|sun|hot|heat|pergola|cover)/,
    gap: (f) => !f.shade,
    base: 1,
  },
  {
    id: 'water-feature',
    emoji: '💧',
    name: 'Water feature',
    pitch: 'A bubbling fountain or small pond for sound and calm.',
    scope: ['Bubbling urn fountain beside the patio', 'River rock surround', 'Shade-loving planting around it'],
    budget: 5000,
    words: /\b(water|fountain|pond|calm|relax|zen|peace|sound)/,
    gap: (f) => !f.water,
  },
  {
    id: 'kitchen-garden',
    emoji: '🥕',
    name: 'Kitchen garden',
    pitch: 'Raised beds for vegetables and herbs in the sunniest spot.',
    scope: ['Four 4 x 8 ft cedar raised beds in full sun', 'Gravel paths between the beds', 'Hose bib and drip line'],
    budget: 4800,
    words: /\b(vegetables?|veggies?|herbs?|grow|tomato|garden(ing)?|edible|harvest)/,
    onlyIfAsked: true,
  },
  {
    id: 'curb-appeal',
    emoji: '🏡',
    name: 'Curb appeal refresh',
    pitch: 'New foundation planting and a welcoming walk at the front of the house.',
    scope: ['Layered foundation beds along the front of the house', 'Widened front walk in bluestone', 'Accent tree by the drive'],
    budget: 9500,
    words: /\b(front|curb|entry|entrance|sell|listing|welcome)/,
    base: 1,
  },
  {
    id: 'rain-garden',
    emoji: '🌧️',
    name: 'Rain garden',
    pitch: 'A planted dip that soaks up runoff where the yard stays wet.',
    scope: ['Shallow rain garden at the low spot', 'Dry creek bed from the downspout', 'Water-loving native plants'],
    budget: 5200,
    words: /\b(drain|drainage|wet|puddl|soggy|flood|runoff|downspout|standing water)/,
    onlyIfAsked: true,
  },
  {
    id: 'garden-path',
    emoji: '🪨',
    name: 'Garden path',
    pitch: 'A stepping-stone path that ties the yard together.',
    scope: ['Flagstone stepping-stone path from the patio to the back of the yard', 'Low groundcover between the stones', 'Two path lights'],
    budget: 3800,
    words: /\b(path|walk|stepping|mud)/,
    gap: (f) => !f.walkway,
    base: 1,
  },
  {
    id: 'shade-trees',
    emoji: '🌳',
    name: 'Shade trees',
    pitch: 'Two or three well-placed trees for shade and height in years to come.',
    scope: ['Two shade trees on the south and west sides', 'Ornamental tree near the patio', 'Mulch rings and staking'],
    budget: 4200,
    words: /\b(trees?|shade|bare|empty|height)/,
    gap: (f) => f.plants < 3,
  },
];

const normal = (s: string) => s.toLowerCase();

/**
 * Up to `max` ideas for this yard with no AI call, strongest first: those the customer input asks for, then those
 * that fill a gap in the design (no patio, no lighting...), then a balanced default list.
 */
export function starterIdeas(designText: string, customerInput: string, max = 6): DesignIdea[] {
  const f = yardFeatures(designText);
  const text = normal(customerInput);
  return STARTERS.map((s, order) => {
    const asked = !!s.words && s.words.test(text);
    const gap = !!s.gap && s.gap(f);
    if (s.onlyIfAsked && !asked) return null;
    // A feature the yard already has isn't worth suggesting again unless the client asked about it.
    if (s.gap && !gap && !asked) return null;
    const score = (asked ? 10 : 0) + (gap ? 3 : 0) + (s.base ?? 0);
    const why = asked ? 'Matches what the client asked for' : gap ? 'The yard doesn\u2019t have one yet' : 'A popular upgrade';
    return { score, order, idea: { id: s.id, emoji: s.emoji, name: s.name, pitch: s.pitch, why, scope: [...s.scope], budget: s.budget, source: 'starter' as const } };
  })
    .filter((x): x is NonNullable<typeof x> => !!x && x.score > 0)
    .sort((a, b) => b.score - a.score || a.order - b.order)
    .slice(0, max)
    .map((x) => x.idea);
}

// ------------------------------------------------------------------ quick wishes (one tap adds a line to the customer input)

export const VIBES: { label: string; text: string }[] = [
  { label: 'Low maintenance', text: 'Low maintenance' },
  { label: 'Kid friendly', text: 'Kid friendly, room to play' },
  { label: 'Privacy', text: 'More privacy from the neighbors' },
  { label: 'Entertaining', text: 'Space to entertain guests' },
  { label: 'Native plants', text: 'Native, pollinator-friendly plants' },
  { label: 'Evening lighting', text: 'Lighting for evenings' },
  { label: 'Dog friendly', text: 'Dog friendly' },
  { label: 'Budget friendly', text: 'Keep it budget friendly' },
];

/** Whether the input already holds a wish (case and punctuation ignored). */
export function hasVibe(input: string, text: string): boolean {
  const norm = (s: string) => s.toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim();
  return norm(input).includes(norm(text));
}

/** The input with a wish added on its own line, or taken out again. */
export function toggleVibe(input: string, text: string): string {
  if (hasVibe(input, text)) {
    const esc = text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    // Its own line first; else the words wherever they were typed.
    const line = input.replace(new RegExp(`(^|\\n)[ \\t]*[-•]?[ \\t]*${esc}\\.?[ \\t]*(?=\\n|$)`, 'i'), '');
    const out = line !== input ? line : input.replace(new RegExp(`${esc}[.,;]?\\s?`, 'i'), '');
    return out.replace(/^\n+/, '').trimEnd();
  }
  const base = input.trimEnd();
  return base ? `${base}\n${text}` : text;
}

// ------------------------------------------------------------------ fresh ideas from Gemini

export const IDEAS_SCHEMA = {
  type: 'object',
  properties: {
    ideas: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          emoji: { type: 'string', description: 'one emoji that pictures the idea' },
          name: { type: 'string', description: '2-4 word catchy name, e.g. "Moonlit Dining Terrace"' },
          pitch: { type: 'string', description: 'one short sentence the homeowner would get excited about' },
          why: { type: 'string', description: 'why it suits this particular yard, under 14 words' },
          scope: { type: 'array', items: { type: 'string' }, description: '2-5 concrete build items with sizes, materials and where they go relative to the house' },
          budget: { type: 'number', description: 'rough installed cost in USD' },
        },
        required: ['emoji', 'name', 'pitch', 'why', 'scope', 'budget'],
      },
    },
  },
  required: ['ideas'],
} as const;

export interface IdeasInput {
  customerInput: string;
  budget?: string;
  zone?: number;
  /** names already on screen, so a new batch brings something else */
  avoid?: string[];
  /** how many to ask for (default 6) */
  count?: number;
}

export function ideasPromptText(input: IdeasInput, prices: string, designText: string, siteLayout = ''): string {
  const n = input.count ?? 6;
  return [
    `Suggest ${n} fresh landscape design ideas a designer could show this homeowner. Do not edit anything; these are idea cards, not plans.`,
    'Make them specific to this property (its layout, what it already has, what is missing, the climate) and to what the client said. Make them varied: mix small quick wins with bigger showpieces, and cover different parts of the yard and different moods (relaxing, entertaining, family, garden, curb appeal). Make at least one a surprising idea the client would not think of themselves.',
    'Give each a short, catchy name and one exciting sentence a homeowner would understand, with no jargon.',
    input.budget ? `Client budget for the whole job: ${input.budget}. Ideas can be smaller than that; none should be far above it.` : '',
    input.zone ? `USDA zone: ${input.zone}.` : '',
    input.avoid?.length ? `Already suggested (do not repeat these or close variations): ${input.avoid.slice(0, 40).join('; ')}.` : '',
    `${prices}\nPrice each idea's scope at these prices.`,
    `Customer input:\n"""${input.customerInput.trim() || '(none yet)'}"""`,
    siteLayout,
    `Current design (the "before"):\n${designText}`,
  ]
    .filter(Boolean)
    .join('\n\n');
}

function money(v: unknown): number {
  const n = typeof v === 'number' ? v : typeof v === 'string' ? Number(v.replace(/[^0-9.]/g, '')) : NaN;
  return Number.isFinite(n) && n > 0 ? Math.round(n) : 0;
}

function slug(s: string): string {
  return s.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 40) || 'idea';
}

/** A Gemini ideas reply made safe to show: named ideas with a scope, no repeats (by name, or of `avoid`), at most `max`. */
export function normalizeIdeas(raw: unknown, avoid: string[] = [], max = 8): DesignIdea[] {
  const list = raw && typeof raw === 'object' && Array.isArray((raw as { ideas?: unknown }).ideas) ? ((raw as { ideas: unknown[] }).ideas) : Array.isArray(raw) ? raw : [];
  const seen = new Set(avoid.map((a) => slug(a)));
  const out: DesignIdea[] = [];
  for (const r of list) {
    if (!r || typeof r !== 'object') continue;
    const x = r as Record<string, unknown>;
    const name = typeof x.name === 'string' ? x.name.trim().slice(0, 80) : '';
    if (!name || seen.has(slug(name))) continue;
    const scope = (Array.isArray(x.scope) ? x.scope : typeof x.scope === 'string' ? x.scope.split('\n') : [])
      .map((s) => String(s ?? '').replace(/^\s*[-•*]\s*/, '').trim())
      .filter(Boolean)
      .slice(0, 8);
    const pitch = typeof x.pitch === 'string' ? x.pitch.trim().slice(0, 300) : '';
    if (!scope.length && !pitch) continue;
    seen.add(slug(name));
    const emoji = typeof x.emoji === 'string' && x.emoji.trim() ? [...x.emoji.trim()].slice(0, 2).join('') : '💡';
    const why = typeof x.why === 'string' && x.why.trim() ? x.why.trim().slice(0, 200) : undefined;
    out.push({ id: `ai-${slug(name)}`, emoji, name, pitch, ...(why ? { why } : {}), scope, budget: money(x.budget), source: 'ai' });
    if (out.length >= max) break;
  }
  return out;
}

// ------------------------------------------------------------------ picked ideas steer the options

/**
 * The planning prompt's note on the ideas the designer picked. With different ideas, each option is built around
 * one pick (cheapest pick on the lowest tier); with one plan at three sizes, the picks are combined into one plan.
 * Empty with no picks.
 */
export function picksText(picks: Pick<DesignIdea, 'name' | 'pitch' | 'scope'>[], tierList: Tier[], style: 'ideas' | 'sizes', perTier = 1): string {
  if (!picks.length) return '';
  // One slot per option asked for, so "make the others your own" counts all nine when there are three per tier.
  const tiers: unknown[] = tierList.flatMap((t) => (t === 'custom' ? [t] : Array.from({ length: Math.max(1, Math.min(3, Math.round(perTier) || 1)) }, () => t)));
  const list = picks.map((p, i) => `${i + 1}. ${p.name}: ${p.pitch}${p.scope.length ? ` (${p.scope.join('; ')})` : ''}`).join('\n');
  const how =
    style === 'sizes'
      ? 'Combine these into the one plan: the smallest size has the core of each, the larger sizes grow them.'
      : picks.length >= tiers.length
        ? `Base each option on one of these ideas, in budget order (the least costly idea on the lowest tier).${picks.length > tiers.length ? ' Fold any extra ideas into the option they fit best.' : ''}`
        : `Base ${picks.length === 1 ? 'one option' : `${picks.length} of the options`} on ${picks.length === 1 ? 'this idea' : 'these ideas, one each'}, and make the other${tiers.length - picks.length === 1 ? '' : 's'} your own ideas for the client.`;
  return `The designer picked these ideas to show the client:\n${list}\n${how} Adapt sizes and places to this yard.`;
}

/** An idea as one more option of a set, as it is (no AI call). It goes on the Custom tier. */
export function ideaToOption(idea: Pick<DesignIdea, 'name' | 'pitch' | 'scope' | 'budget'>, tier: Tier = 'custom'): ProposalOption {
  return { tier, name: idea.name, summary: idea.pitch, scope: [...idea.scope], budget: idea.budget };
}

// ------------------------------------------------------------------ redraft one option

export type RemixKind = 'new' | 'cheaper' | 'bigger';

export const REMIX_LABEL: Record<RemixKind, string> = { new: 'Another idea', cheaper: 'Cheaper', bigger: 'Go bigger' };

/** The budget a remix aims at: about 30% less, 40% more, or the same. */
export function remixBudget(budget: number, how: RemixKind): number {
  if (!(budget > 0)) return 0;
  const f = how === 'cheaper' ? 0.7 : how === 'bigger' ? 1.4 : 1;
  return Math.round((budget * f) / 100) * 100;
}

/**
 * The request to redraft option `index` of a plan. Answered with PLAN_SCHEMA holding one option on the same tier,
 * read with normalizePlan(raw, [tier]).
 */
export function remixPromptText(plan: ProposalPlan, index: number, how: RemixKind, customerInput: string, prices: string, designText: string, siteLayout = ''): string {
  const opt = plan.options[index];
  if (!opt) return '';
  const others = plan.options.filter((_, i) => i !== index);
  const target = remixBudget(opt.budget, how);
  const ask =
    how === 'new'
      ? `Replace it with a completely different design idea at about the same budget (${target ? `$${target.toLocaleString()}` : 'similar'}). Do not reuse its concept or the other options' concepts.`
      : how === 'cheaper'
        ? `Make a smaller, less costly version of it, about $${target.toLocaleString()}: keep its concept and the best parts, cut or downsize the rest.`
        : `Make a bigger, more impressive version of it, about $${target.toLocaleString()}: keep its concept and add features, size and finish.`;
  return [
    'Redraft one proposal option. Do not edit anything yet.',
    `Answer with a brief (repeat this one) and exactly one option, tier "${opt.tier}".`,
    `Design brief: ${plan.brief}`,
    `The option to redraft:\n${opt.name}: ${opt.summary}\nBudget: $${Math.round(opt.budget).toLocaleString()}\nScope:\n${opt.scope.map((s) => `- ${s}`).join('\n')}`,
    ask,
    others.length ? `The other options in the set (keep yours distinct from them):\n${others.map((o) => `- ${o.name} ($${Math.round(o.budget).toLocaleString()}): ${o.summary}`).join('\n')}` : '',
    `${prices}\nSize the scope so it fits its budget at these prices.`,
    'Write every scope item as something to build, with its size, material and where it goes relative to the house.',
    `Customer input:\n"""${customerInput.trim() || '(none given)'}"""`,
    siteLayout,
    `Current design (the "before"):\n${designText}`,
  ]
    .filter(Boolean)
    .join('\n\n');
}

// ------------------------------------------------------------------ the newest ideas, kept on the design (crm.aiIdeas)

export interface SavedIdeas {
  /** epoch ms */
  created: number;
  ideas: DesignIdea[];
}

export const MAX_SAVED_IDEAS = 18;

function cleanIdea(raw: unknown): DesignIdea | null {
  if (!raw || typeof raw !== 'object') return null;
  const x = raw as Record<string, unknown>;
  const name = typeof x.name === 'string' ? x.name.trim().slice(0, 80) : '';
  const id = typeof x.id === 'string' ? x.id.slice(0, 60) : '';
  if (!name || !id) return null;
  return {
    id,
    emoji: typeof x.emoji === 'string' ? x.emoji.slice(0, 8) : '💡',
    name,
    pitch: typeof x.pitch === 'string' ? x.pitch.slice(0, 300) : '',
    ...(typeof x.why === 'string' && x.why ? { why: x.why.slice(0, 200) } : {}),
    scope: Array.isArray(x.scope) ? x.scope.filter((s): s is string => typeof s === 'string').slice(0, 8).map((s) => s.slice(0, 300)) : [],
    budget: money(x.budget),
    source: x.source === 'starter' ? 'starter' : 'ai',
  };
}

/** The AI ideas kept on a design, or null. */
export function readSavedIdeas(crm: { aiIdeas?: unknown } | undefined): SavedIdeas | null {
  const raw = crm?.aiIdeas;
  if (!raw || typeof raw !== 'object') return null;
  const r = raw as Record<string, unknown>;
  const ideas = Array.isArray(r.ideas) ? r.ideas.map(cleanIdea).filter((i): i is DesignIdea => !!i) : [];
  if (!ideas.length) return null;
  return { created: typeof r.created === 'number' ? r.created : 0, ideas };
}

/** Keeps the newest AI ideas on the design (newest first, capped). */
export function writeSavedIdeas(crm: { aiIdeas?: unknown }, ideas: DesignIdea[], now = Date.now()): void {
  const seen = new Set<string>();
  const kept = ideas.filter((i) => i.source === 'ai' && (seen.has(i.id) ? false : (seen.add(i.id), true))).slice(0, MAX_SAVED_IDEAS);
  if (kept.length) crm.aiIdeas = { created: now, ideas: kept.map((i) => JSON.parse(JSON.stringify(i))) };
  else delete crm.aiIdeas;
}

/** Ideas kept longer than this are asked for again when the form opens. */
export const IDEAS_FRESH_MS = 3 * 24 * 3600 * 1000;
