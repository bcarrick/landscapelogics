// In-app design assistant: Gemini through Landscape Logics' designGenerate Cloud Function (apps/web/functions), which
// checks the Google sign-in, the access list and App Check, applies per-user limits and calls Gemini on Vertex AI.
// No Gemini key or AI project lives in the app. Two jobs:
//   1. planProposals(): read the customer's wishes plus the captured "before" design and write a brief and
//      several proposal options (structured JSON).
//   2. runDesignAgent(): carry out one option, or an edit request, by calling the same design tools the
//      MCP connector uses (runAgentTool), live in the editor. Every change is one undo step.
import { callable, SignInRequiredError, hasErrorCode, APP_CHECK_TRACKING_UNAVAILABLE, TRY_AGAIN_MESSAGE, AI_LOCAL_FAILED } from '../cloud/functions';
import { auth } from '../cloud/firebase';
import { runAgentTool } from '../agent/agentTools';
import { store } from '../app/store';
import { accountPrices, computeEstimate } from '../data/smartData';
import {
  DEFAULT_MODEL,
  FALLBACK_MODELS,
  BUILD_MODEL,
  DESIGN_RULES,
  PLAN_SCHEMA,
  BATCH_SCHEMA,
  EDIT_TOOLS,
  REVIEW_PASSES,
  errText,
  isRateLimit,
  isBillingError,
  isTimeout,
  isUnavailable,
  isDailyQuota,
  retrySeconds,
  explainAiError as explainAiErrorFor,
  priceList as priceListFor,
  catalogDigest as catalogDigestFor,
  planPromptText,
  budgetNote,
  buildPromptText,
  budgetCheck,
  isOverBudget,
  reviewPromptText,
  usd,
  normalizePlan,
  parseModelJson,
  parseBatch,
  planRetryText,
  BAD_REPLY_TEXT,
  DEFAULT_PLAN_STYLE,
  siteLayoutText,
  type PlanInput,
  type ProposalPlan,
  type ProposalOption,
} from './designPrompts';
import { IDEAS_SCHEMA, ideasPromptText, normalizeIdeas, remixBudget, remixPromptText, type DesignIdea, type IdeasInput, type RemixKind } from './ideas';

// The rules, schemas and prompt text live in designPrompts.ts so Landscape Logics for Mac sends Gemini exactly the same.
export { DEFAULT_MODEL, FALLBACK_MODELS, BUILD_MODEL, isBillingError } from './designPrompts';
export { optionInstructions, DEFAULT_PLAN_STYLE, type Tier, type ProposalOption, type ProposalPlan, type PlanInput, type PlanStyle } from './designPrompts';

/** Turn errors from the designGenerate function (and Gemini behind it) into something a designer can act on. */
export function explainAiError(e: unknown): string {
  if (e instanceof SignInRequiredError) return e.message;
  const code = (e as { code?: string })?.code ?? '';
  const msg = errText(e);
  // The function's own refusals already say what to do (sign in, access list, App Check, request too large).
  if (/^functions\/(unauthenticated|permission-denied|invalid-argument|failed-precondition)$/.test(code)) return msg;
  // The replay check couldn't run (details.code APP_CHECK_TRACKING_UNAVAILABLE): a retry usually works.
  if (code === 'functions/unavailable' && hasErrorCode(e, APP_CHECK_TRACKING_UNAVAILABLE)) return TRY_AGAIN_MESSAGE;
  // Settings → AI Routing sent this to the designer's own endpoint, it failed, and Gemini fallback is off.
  if (hasErrorCode(e, AI_LOCAL_FAILED)) return msg;
  if (code === 'functions/not-found' && !/model/i.test(msg)) return 'The AI designer is not set up on the server yet (the designGenerate Cloud Function is not deployed).';
  if (/SERVICE_DISABLED|has not been used in project|API has not been enabled/i.test(msg)) return `Vertex AI is not turned on for the Landscape Logics Firebase project yet. (${msg.slice(0, 400)})`;
  return explainAiErrorFor(e, modelName());
}

/** Installed unit prices the estimate uses (the project's own prices, then the account's price list, then the defaults). */
function priceList(): string {
  return priceListFor({ ...accountPrices(), ...(store.get().project.prices ?? {}) });
}

/** Compact catalog so Gemini never spends a request searching for ids. Plants are filtered to the site's zone. */
async function catalogDigest(zone?: number | null): Promise<string> {
  const [{ PLANTS }, { MATERIALS }, { ITEMS }] = await Promise.all([import('../plants/catalog'), import('../materials/catalog'), import('../items/catalog')]);
  return catalogDigestFor({ plants: PLANTS, materials: MATERIALS, items: ITEMS }, zone);
}

const MODEL_KEY = 'groundwork.aiModel';

export function modelName(): string {
  try {
    return localStorage.getItem(MODEL_KEY)?.trim() || DEFAULT_MODEL;
  } catch {
    return DEFAULT_MODEL;
  }
}

// ------------------------------------------------------------------ the designGenerate function

type Part = { text: string } | { inlineData: { mimeType: string; data: string } };
interface Content {
  role: 'user' | 'model';
  parts: Part[];
}
interface DesignRequest {
  model: string;
  systemInstruction: string;
  responseSchema: unknown;
  thinking: boolean;
  contents: Content[];
}

// Google's deadline for a whole-yard build is about 3 minutes; the function allows 5.
const designGenerate = callable<DesignRequest, { text: string; model: string }>('designGenerate', { timeout: 300_000 });

/** One structured-JSON request. Errors keep Gemini's own text so the fallback below can read them. */
async function generate(model: string, schema: unknown, contents: Content[]): Promise<string> {
  if (!auth.currentUser) throw new SignInRequiredError('the AI designer');
  const res = await designGenerate({
    model,
    systemInstruction: DESIGN_RULES,
    responseSchema: schema,
    // Full Flash thinks long by default and can hit Google's ~3 min deadline on a whole-yard build; LOW keeps
    // the better layouts and answers in time. (Flash-Lite models don't take thinking levels.)
    thinking: model === BUILD_MODEL,
    contents,
  });
  return res.data.text;
}

// ------------------------------------------------------------------ model fallback
// Each model has its own free daily request pool (in this project: gemini-3.5-flash-lite 500, gemini-3.8-flash 20;
// gemini-3.1-flash-lite is the default). When one runs out, requests move to the next model instead of failing.

const EXHAUSTED_KEY = 'groundwork.aiExhausted';


/** model -> epoch ms when its daily pool resets (remembered across reloads so used-up models are skipped). */
function exhaustedUntil(): Record<string, number> {
  try {
    const all = JSON.parse(localStorage.getItem(EXHAUSTED_KEY) || '{}') as Record<string, number>;
    return Object.fromEntries(Object.entries(all).filter(([, t]) => t > Date.now()));
  } catch {
    return {};
  }
}

function markExhausted(model: string, err: unknown, seconds?: number) {
  const secs = seconds ?? retrySeconds((err as Error)?.message ?? '') ?? 6 * 3600;
  try {
    localStorage.setItem(EXHAUSTED_KEY, JSON.stringify({ ...exhaustedUntil(), [model]: Date.now() + secs * 1000 }));
  } catch {
    /* ignore */
  }
}

function hasOverride(): boolean {
  try {
    return !!localStorage.getItem(MODEL_KEY)?.trim();
  } catch {
    return false;
  }
}

/** Models to try, preferred first, skipping those whose daily pool is used up. `prefer` goes first unless overridden. */
export function modelOrder(prefer?: string): string[] {
  const first = prefer && !hasOverride() ? prefer : modelName();
  const all = [first, ...FALLBACK_MODELS.filter((m) => m !== first)];
  const out = exhaustedUntil();
  const ready = all.filter((m) => !out[m]);
  // Everything used up: try the one that resets first, so the error shows a real retry time.
  return ready.length ? ready : [...all].sort((a, b) => out[a] - out[b]).slice(0, 1);
}


const LAST_ERROR_KEY = 'groundwork.aiLastError';
/** Keep the raw error text (console + localStorage) so a refused request can be diagnosed later. */
function recordError(model: string, e: unknown) {
  const raw = errText(e);
  console.warn(`[Landscape Logics AI] ${model} refused the request:`, raw);
  try {
    localStorage.setItem(LAST_ERROR_KEY, JSON.stringify({ at: new Date().toISOString(), model, error: raw.slice(0, 4000) }));
  } catch {
    /* ignore */
  }
}

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

let lastModel: string | null = null;
/** The model that answered the most recent request. */
export function lastModelUsed(): string {
  return lastModel ?? modelName();
}

/**
 * Run a request on the first model with quota left.
 * - Daily limit: the model is remembered as used up until its reset and the next model is tried.
 * - Any other rate limit (per-minute, or the model is busy): wait briefly and retry once on the same model;
 *   if it is refused again, set the model aside for a few minutes and try the next one.
 * Other errors are thrown as-is.
 */
async function withFallback<T>(
  call: (model: string, previous: string | null) => Promise<T>,
  onSwitch?: (from: string, to: string, why: 'daily' | 'busy' | 'timeout') => void,
  onWait?: (model: string, seconds: number) => void,
  prefer?: string,
): Promise<T> {
  let lastErr: unknown;
  let previous: string | null = null;
  let why: 'daily' | 'busy' | 'timeout' = 'busy';
  for (const model of modelOrder(prefer)) {
    if (previous) onSwitch?.(previous, model, why);
    for (let attempt = 0; ; attempt++) {
      try {
        const r = await call(model, previous);
        lastModel = model;
        return r;
      } catch (e) {
        // The designer's own endpoint failed with Gemini fallback off (Settings → AI Routing): another Gemini model
        // wouldn't be tried by the server either, so say so at once.
        if (hasErrorCode(e, AI_LOCAL_FAILED)) throw e;
        if (isBillingError(e)) {
          recordError(model, e);
          throw e;
        }
        if (isTimeout(e)) {
          recordError(model, e);
          lastErr = e;
          why = 'timeout';
          break;
        }
        if (!isRateLimit(e) && !isUnavailable(e)) throw e;
        recordError(model, e);
        lastErr = e;
        if (isDailyQuota(e)) {
          markExhausted(model, e);
          why = 'daily';
          break;
        }
        const secs = retrySeconds(errText(e));
        if (attempt === 0 && (secs == null || secs <= 30)) {
          const wait = Math.min(30, Math.max(5, Math.ceil(secs ?? 10)));
          onWait?.(model, wait);
          await sleep(wait * 1000);
          continue;
        }
        markExhausted(model, e, Math.max(120, Math.min(secs ?? 0, 15 * 60)));
        why = 'busy';
        break;
      }
    }
    previous = model;
  }
  throw lastErr;
}


// ------------------------------------------------------------------ shared context


/**
 * Ask Gemini for a brief and one option per requested tier, using the design summary and plan image. The answer is
 * normalized (exactly the requested tiers, in order, budgets rising good → best); if it comes back short of options
 * it asks once more. Stops early, without an answer, when `signal` aborts.
 */
export async function planProposals(input: PlanInput, signal?: AbortSignal): Promise<ProposalPlan> {
  const style = input.style ?? DEFAULT_PLAN_STYLE;
  const stopped = () => {
    if (signal?.aborted) throw new DOMException('Stopped', 'AbortError');
  };
  const design = await runAgentTool('get_design', {});
  const parts: Part[] = [{ text: planPromptText(input, priceList(), design.text) }];
  try {
    const plan = await runAgentTool('render_plan', { width: 1024, height: 1024 });
    if (plan.image) parts.push({ text: 'Site plan with the aerial photo:' }, { inlineData: { mimeType: plan.image.mimeType, data: plan.image.data } });
  } catch {
    /* the plan image is helpful, not required */
  }
  const ask = async (contents: Content[]) => {
    const text = await abortable(withFallback((model) => generate(model, PLAN_SCHEMA, contents)), signal);
    stopped();
    return { text, ...normalizePlan(parseModelJson(text), input.tiers, style, input.perTier) };
  };
  const first: Content[] = [{ role: 'user', parts }];
  let got = await ask(first);
  if (got.missing.length) {
    try {
      const again = await ask([...first, { role: 'model', parts: [{ text: got.text }] }, { role: 'user', parts: [{ text: planRetryText(got.plan.options.length, input.tiers, input.perTier) }] }]);
      if (again.plan.options.length > got.plan.options.length) got = again;
    } catch (e) {
      if ((e as Error)?.name === 'AbortError' || !got.plan.options.length) throw e;
    }
  }
  if (!got.plan.options.length) throw new Error('Gemini returned no options. Try adding more detail to the customer input.');
  return got.plan;
}

/**
 * Fresh idea cards for this property (ideas.ts), from one quick request on the default (fast) model. Nothing in the
 * design changes. Ideas named in `input.avoid` aren't repeated.
 */
export async function suggestIdeas(input: IdeasInput, signal?: AbortSignal): Promise<DesignIdea[]> {
  const design = await runAgentTool('get_design', {});
  const contents: Content[] = [{ role: 'user', parts: [{ text: ideasPromptText(input, priceList(), design.text, siteLayoutText(design.text)) }] }];
  const text = await abortable(withFallback((model) => generate(model, IDEAS_SCHEMA, contents)), signal);
  const ideas = normalizeIdeas(parseModelJson(text), input.avoid ?? []);
  if (!ideas.length) throw new Error('Gemini sent no usable ideas. Try again.');
  return ideas;
}

/**
 * Redraft option `index` of a plan: another idea at the same budget, a cheaper version or a bigger one. Returns the
 * new option on the same tier (its budget kept near the target when the model leaves it out).
 */
export async function remixOption(plan: ProposalPlan, index: number, how: RemixKind, customerInput: string, signal?: AbortSignal): Promise<ProposalOption> {
  const opt = plan.options[index];
  if (!opt) throw new Error('That option is no longer in the set.');
  const design = await runAgentTool('get_design', {});
  const contents: Content[] = [{ role: 'user', parts: [{ text: remixPromptText(plan, index, how, customerInput, priceList(), design.text, siteLayoutText(design.text)) }] }];
  const text = await abortable(withFallback((model) => generate(model, PLAN_SCHEMA, contents)), signal);
  const got = normalizePlan(parseModelJson(text), [opt.tier], plan.style ?? DEFAULT_PLAN_STYLE).plan.options[0];
  if (!got) throw new Error('Gemini sent no option back. Try again.');
  return { ...got, tier: opt.tier, budget: got.budget || remixBudget(opt.budget, how) || opt.budget, ...(opt.group ? { group: opt.group } : {}), ...(opt.shown ? { shown: true } : {}) };
}

/** A promise that rejects with an AbortError as soon as `signal` aborts (the request itself keeps running on the server). */
function abortable<T>(p: Promise<T>, signal?: AbortSignal): Promise<T> {
  if (!signal) return p;
  if (signal.aborted) return Promise.reject(new DOMException('Stopped', 'AbortError'));
  return new Promise<T>((resolve, reject) => {
    const onAbort = () => reject(new DOMException('Stopped', 'AbortError'));
    signal.addEventListener('abort', onAbort, { once: true });
    p.then(
      (v) => (signal.removeEventListener('abort', onAbort), resolve(v)),
      (e) => (signal.removeEventListener('abort', onAbort), reject(e)),
    );
  });
}

// ------------------------------------------------------------------ pricing (the same numbers get_quantities uses)


function estimate() {
  const lines = computeEstimate(store.get().project, store.site());
  return { total: lines.reduce((t, l) => t + l.total, 0), lines };
}


// ------------------------------------------------------------------ 2. design agent (function calling)

export type AgentEvent =
  | { kind: 'tool'; name: string; args: unknown }
  | { kind: 'tool-result'; name: string; ok: boolean; text: string }
  | { kind: 'text'; text: string };

export interface AgentRun {
  instructions: string;
  onEvent?: (e: AgentEvent) => void;
  signal?: AbortSignal;
  /** model turns before stopping (each turn may call several tools) */
  maxTurns?: number;
  /** Target installed cost of the new work in USD. Builds that land more than 10% over get extra passes to cut back. */
  budget?: number;
}

// Request-efficient builds. The free tier counts requests, not tokens, so instead of one request per tool
// round trip (20-40 per option) Gemini gets everything up front (design, plan image, catalog digest, tool
// reference) and answers with the whole ordered list of edits. The app runs them, then sends one review
// (errors, quantities, fresh plan image) for corrections. About 2-3 requests per option.



function imagePart(img?: { data: string; mimeType: string }): Part[] {
  return img ? [{ inlineData: { mimeType: img.mimeType, data: img.data } }] : [];
}

async function planImage(): Promise<Part[]> {
  try {
    return imagePart((await runAgentTool('render_plan', { width: 1024, height: 1024 })).image);
  } catch {
    return [];
  }
}

/** Build or edit the open design with Gemini in a few batched requests. Returns its summary. */
export async function runDesignAgent(run: AgentRun): Promise<string> {
  if (store.get().screen !== 'editor') throw new Error('Open a project first.');
  // The conversation as of the last successful reply. Each request sends it whole (the function keeps nothing),
  // so if a model's daily pool runs out the same conversation continues on the next model.
  let history: Content[] = [];
  const send = (parts: Part[], prefer?: string) =>
    withFallback(
      async (model) => {
        const contents: Content[] = [...history, { role: 'user', parts }];
        const text = await generate(model, BATCH_SCHEMA, contents);
        history = [...contents, { role: 'model', parts: [{ text }] }];
        return text;
      },
      (from, to, why) => run.onEvent?.({ kind: 'text', text: `${from} ${why === 'daily' ? 'reached its daily limit' : why === 'timeout' ? 'ran out of time on this request' : 'is busy right now'}; continuing with ${to}.` }),
      (model, secs) => run.onEvent?.({ kind: 'text', text: `${model} is busy or rate-limited; retrying in ${secs} s…` }),
      prefer,
    );
  const reviews = run.maxTurns ?? REVIEW_PASSES;
  const stop = () => {
    if (run.signal?.aborted) throw new DOMException('Stopped', 'AbortError');
  };

  // The budget is for the new work only: whatever the "before" already estimates is the baseline.
  const baseline = estimate().total;
  const budget = run.budget && run.budget > 0 ? run.budget : 0;
  const note = budgetNote(budget, baseline);
  run.onEvent?.({ kind: 'tool', name: 'get_design', args: {} });
  const design = await runAgentTool('get_design', {});
  run.onEvent?.({ kind: 'tool', name: 'render_plan', args: {} });
  let msg: Part[] = [
    {
      text: buildPromptText({
        instructions: run.instructions,
        designText: design.text,
        catalog: await catalogDigest(store.get().project.site.zone),
        prices: priceList(),
        budgetNote: note,
      }),
    },
    ...(await planImage()),
  ];

  let summary = '';
  // Budget-only passes on top of the normal reviews, used only while the build is over budget.
  const maxRounds = reviews + (budget ? 2 : 0);
  let newWork = 0;
  for (let round = 0; round <= maxRounds; round++) {
    stop();
    run.onEvent?.({ kind: 'text', text: round === 0 ? 'Planning the full build…' : `Reviewing the result (pass ${round})…` });
    // Round 0 lays out the whole design: give it the stronger model. Corrections stay on the default.
    const res = await abortable(send(msg, round === 0 ? BUILD_MODEL : undefined), run.signal);
    if (round === 0) run.onEvent?.({ kind: 'text', text: `Layout by ${lastModelUsed()}.` });
    let out: ReturnType<typeof parseBatch>;
    try {
      out = parseBatch(res);
    } catch (e) {
      // A reply that isn't valid JSON (cut off, or prose): ask for it again rather than failing the whole option.
      if (round === maxRounds) throw e;
      run.onEvent?.({ kind: 'text', text: 'The reply could not be read; asking again…' });
      msg = [{ text: BAD_REPLY_TEXT }];
      continue;
    }
    summary = out.summary || summary;
    const errors: string[] = [];
    for (const [i, a] of out.actions.entries()) {
      stop();
      let args: unknown = {};
      try {
        args = JSON.parse(a.args_json || '{}');
      } catch {
        errors.push(`#${i + 1} ${a.tool}: args_json is not valid JSON`);
        continue;
      }
      run.onEvent?.({ kind: 'tool', name: a.tool, args });
      try {
        if (!EDIT_TOOLS.includes(a.tool)) throw new Error(`${a.tool} is not allowed in a batch`);
        await runAgentTool(a.tool, args);
      } catch (e) {
        const text = (e as Error).message;
        errors.push(`#${i + 1} ${a.tool}: ${text}`);
        run.onEvent?.({ kind: 'tool-result', name: a.tool, ok: false, text });
      }
    }
    const est = estimate();
    newWork = est.total - baseline;
    const over = isOverBudget(newWork, budget);
    if (!over && ((out.done && !errors.length) || round >= reviews || !out.actions.length)) break;
    if (round === maxRounds) break;
    if (over) run.onEvent?.({ kind: 'text', text: `New work estimates ${usd(newWork)}, over the ${usd(budget)} target; asking for cuts.` });
    const check = budgetCheck(newWork, budget, est.lines);
    run.onEvent?.({ kind: 'tool', name: 'get_quantities', args: {} });
    const [now, qty] = [await runAgentTool('get_design', {}), await runAgentTool('get_quantities', {})];
    msg = [
      {
        text: reviewPromptText({ ran: out.actions.length, errors, designText: now.text, quantitiesText: qty.text, budgetCheck: check }),
      },
      ...(await planImage()),
    ];
  }
  // The model's own cost claims are guesses; report the real estimate.
  const cost = budget ? ` Estimated new work: ${usd(newWork)} (target ${usd(budget)}).` : '';
  return (summary || 'Done.') + cost;
}
