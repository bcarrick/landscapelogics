// The Design with AI flows (AI Proposal Options and Edit Design with AI) on the shared Sample Backyard, with the
// designGenerate Cloud Function replaced by scripted Gemini replies (tests/support/cloudStubs.ts). The real model's
// output quality still needs a live check; these pin down everything the app does around it.
import { test, describe, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import '../support/cloudStubs';
import type { ProposalPlan } from '../../src/ai/designPrompts';
// Static imports are all resolved before any module runs, so the app modules load after the stubs are in place.
await import('../../src/ui/App'); // loads the editions first (the store's import order otherwise trips a circular import)
const { onCallable } = await import('../support/stubs/functions');
const { store } = await import('../../src/app/store');
const { openAndKeep } = await import('../../src/app/persistence');
const { buildSampleBackyardBefore, SAMPLE_REQUESTS } = await import('../../src/demo/sampleProperty');
const { planProposals, runDesignAgent, optionInstructions } = await import('../../src/ai/gemini');
const { normalizePlan, parseBatch, parseModelJson, planPromptText, siteLayoutText } = await import('../../src/ai/designPrompts');
const { makeAiPlan, readAiPlan } = await import('../../src/crm/requirements');
const { defaultProjectCrm } = await import('../../src/crm/types');
const { runAgentTool } = await import('../../src/agent/agentTools');

type Req = { model: string; contents: { role: string; parts: { text?: string }[] }[] };
const lastUserText = (r: Req) => (r.contents.at(-1)?.parts ?? []).map((p) => p.text ?? '').join('\n');

/** Script designGenerate: each call takes the next reply (a string, or an object sent as JSON). */
function script(replies: (string | object | ((r: Req) => string | object | Promise<string | object>))[]) {
  const seen: Req[] = [];
  onCallable('designGenerate', async (req: Req) => {
    seen.push(req);
    const next = replies.shift();
    if (next === undefined) throw new Error('no scripted reply left');
    const v = typeof next === 'function' ? await next(req) : next;
    return { text: typeof v === 'string' ? v : JSON.stringify(v), model: req.model };
  });
  return seen;
}

async function openSample() {
  await openAndKeep(buildSampleBackyardBefore());
}

const opt = (tier: string, name: string, budget: number | string, scope: string[] = ['16 x 20 ft flagstone patio south of the house']) => ({ tier, name, summary: `${name} for the family.`, scope, budget });

describe('normalizePlan', () => {
  const tiers = ['good', 'better', 'best'] as const;

  test('puts the options in tier order with budgets rising good to best', () => {
    const { plan, missing } = normalizePlan({ brief: ' A family yard. ', options: [opt('best', 'Full Vision', 52000), opt('good', 'Simple Terrace', 24000), opt('better', 'Dining Garden', 36000)] }, [...tiers]);
    assert.deepEqual(missing, []);
    assert.deepEqual(plan.options.map((o) => [o.tier, o.name, o.budget]), [['good', 'Simple Terrace', 24000], ['better', 'Dining Garden', 36000], ['best', 'Full Vision', 52000]]);
    assert.equal(plan.brief, 'A family yard.');
    assert.equal(plan.style, 'ideas');
  });

  test('hands the tiers out by price when the model mixes them up', () => {
    const { plan } = normalizePlan({ brief: '', options: [opt('good', 'Big', 60000), opt('better', 'Small', 20000), opt('best', 'Middle', 35000)] }, [...tiers], 'sizes');
    assert.deepEqual(plan.options.map((o) => [o.tier, o.name]), [['good', 'Small'], ['better', 'Middle'], ['best', 'Big']]);
    assert.equal(plan.style, 'sizes');
  });

  test('fills a missing or repeated tier from the spare options, reads "$30,000" budgets and drops blank scope lines', () => {
    const { plan, missing } = normalizePlan(
      { brief: 'b', options: [opt('good', 'A', '$22,000', ['- patio', '', '  ']), opt('good', 'B', 31000), opt('premium', 'C', '45,000')] },
      [...tiers],
    );
    assert.deepEqual(missing, []);
    assert.deepEqual(plan.options.map((o) => [o.tier, o.name, o.budget]), [['good', 'A', 22000], ['better', 'B', 31000], ['best', 'C', 45000]]);
    assert.deepEqual(plan.options[0].scope, ['patio']);
  });

  test('reports tiers it could not fill and keeps custom after the ladder', () => {
    const { plan, missing } = normalizePlan({ brief: 'b', options: [opt('custom', 'Their Sketch', 80000), opt('good', 'A', 20000)] }, ['good', 'better', 'best', 'custom']);
    assert.deepEqual(plan.options.map((o) => o.tier), ['good', 'custom']);
    assert.deepEqual(missing, ['better', 'best']);
  });

  test('survives junk', () => {
    assert.deepEqual(normalizePlan(null, [...tiers]).plan.options, []);
    assert.deepEqual(normalizePlan({ options: [null, 3, {}, { tier: 'good' }] }, [...tiers]).plan.options, []);
  });
});

describe('reading replies', () => {
  test('parseModelJson takes a fenced reply and explains a broken one', () => {
    assert.deepEqual(parseModelJson('```json\n{"a":1}\n```'), { a: 1 });
    assert.throws(() => parseModelJson('{"actions": [ {"tool": "add_obj'), /could not be read/);
  });

  test('parseBatch tolerates missing actions, object args and junk entries', () => {
    assert.deepEqual(parseBatch('{"done": true, "summary": "ok"}'), { actions: [], done: true, summary: 'ok' });
    const b = parseBatch(JSON.stringify({ actions: [{ tool: 'place_items', args_json: { item: 'birdbath', positions: [[0, 0, 0]] } }, null, { args_json: '{}' }], done: false }));
    assert.equal(b.actions.length, 1);
    assert.deepEqual(JSON.parse(b.actions[0].args_json), { item: 'birdbath', positions: [[0, 0, 0]] });
    assert.equal(b.done, false);
  });
});

describe('prompts on the Sample Backyard', () => {
  beforeEach(openSample);

  test('the site layout puts the street north and the back yard south of the house', async () => {
    const text = siteLayoutText((await runAgentTool('get_design', {})).text);
    assert.match(text, /street and the front of the house are on the north side/);
    assert.match(text, /back yard is south of the house: about 80 x 63 ft/);
    assert.equal(siteLayoutText('not json'), '');
    assert.equal(siteLayoutText('{"objects": []}'), '');
  });

  test('the planning prompt asks for distinct ideas or one plan at three sizes', async () => {
    const design = (await runAgentTool('get_design', {})).text;
    const base = { customerInput: SAMPLE_REQUESTS.family, tiers: ['good', 'better', 'best'] as const, budget: '$25,000 - $40,000' };
    const ideas = planPromptText({ ...base, tiers: [...base.tiers] }, 'PRICES', design);
    assert.match(ideas, /exactly 3, one for each of these tiers, in this order: good, better, best/);
    assert.match(ideas, /3 DIFFERENT design ideas/);
    assert.match(ideas, /good < better < best/);
    assert.match(ideas, /SITE LAYOUT/);
    const sizes = planPromptText({ ...base, tiers: [...base.tiers], style: 'sizes' }, 'PRICES', design);
    assert.match(sizes, /ONE design at 3 sizes/);
    assert.doesNotMatch(sizes, /DIFFERENT design ideas/);
    const one = planPromptText({ customerInput: 'x', tiers: ['custom'] }, 'PRICES', design);
    assert.doesNotMatch(one, /Budgets must rise/);
  });

  test('a larger size is told to match the smaller ones; an idea is told to stand on its own', () => {
    const plan: ProposalPlan = { brief: 'b', style: 'sizes', options: [opt('good', 'Essentials', 24000) as never, opt('better', 'Comfort', 34000) as never, opt('best', 'Full Vision', 48000) as never] };
    assert.match(optionInstructions(plan, plan.options[2], 'x'), /same design as "Essentials" and "Comfort"/);
    assert.doesNotMatch(optionInstructions(plan, plan.options[0], 'x'), /same design as/);
    assert.match(optionInstructions({ ...plan, style: 'ideas' }, plan.options[1], 'x'), /several different design ideas/);
    const blank = { ...plan.options[0], scope: ['patio', '', '  '] };
    assert.doesNotMatch(optionInstructions(plan, blank, 'x'), /^- \s*$/m);
  });
});

describe('AI Proposal Options: planning', () => {
  beforeEach(openSample);

  test('three options in order with rising budgets, even when Gemini shuffles them', async () => {
    const seen = script([{ brief: 'Family yard.', options: [opt('best', 'Evening Garden', 52000), opt('good', 'Play Lawn', 22000), opt('better', 'Dining Terrace', 34000)] }]);
    const plan = await planProposals({ customerInput: SAMPLE_REQUESTS.family, tiers: ['good', 'better', 'best'], budget: '$25,000 - $40,000', zone: 7 });
    assert.equal(seen.length, 1);
    assert.deepEqual(plan.options.map((o) => o.tier), ['good', 'better', 'best']);
    assert.ok(plan.options[0].budget < plan.options[1].budget && plan.options[1].budget < plan.options[2].budget);
    assert.equal(plan.style, 'ideas');
    assert.match(lastUserText(seen[0]), /SITE LAYOUT/);
  });

  test('asks once more when an answer is short, and keeps the fuller one', async () => {
    const seen = script([
      { brief: 'b', options: [opt('good', 'Only One', 22000)] },
      { brief: 'b', options: [opt('good', 'Play Lawn', 22000), opt('better', 'Dining Terrace', 34000), opt('best', 'Evening Garden', 52000)] },
    ]);
    const plan = await planProposals({ customerInput: 'x', tiers: ['good', 'better', 'best'], style: 'sizes' });
    assert.equal(seen.length, 2);
    assert.match(lastUserText(seen[1]), /Your answer had 1 usable option\. Answer again with exactly 3/);
    assert.equal(plan.options.length, 3);
    assert.equal(plan.style, 'sizes');
  });

  test('keeps a short answer when asking again fails, and fails clearly on no options', async () => {
    script([{ brief: 'b', options: [opt('good', 'A', 1), opt('better', 'B', 2)] }, 'not json']);
    assert.equal((await planProposals({ customerInput: 'x', tiers: ['good', 'better', 'best'] })).options.length, 2);
    script([{ brief: 'b', options: [] }, { brief: 'b', options: [] }]);
    await assert.rejects(planProposals({ customerInput: 'x', tiers: ['good'] }), /no options/);
    script(['{"brief": "b", "options": [']);
    await assert.rejects(planProposals({ customerInput: 'x', tiers: ['good'] }), /could not be read/);
  });

  test('Stop works while drafting', async () => {
    script([() => new Promise(() => undefined)]);
    const ctl = new AbortController();
    const p = planProposals({ customerInput: 'x', tiers: ['good', 'better', 'best'] }, ctl.signal);
    setTimeout(() => ctl.abort(), 20);
    await assert.rejects(p, (e: Error) => e.name === 'AbortError');
  });

  test('the drafting style is saved with the plan and read back', () => {
    const saved = makeAiPlan({ brief: 'b', style: 'sizes', options: [opt('good', 'A', 1, ['patio', '']) as never] }, 'input', 5);
    assert.equal(saved.style, 'sizes');
    assert.deepEqual(saved.options[0].scope, ['patio']);
    const crm = { ...defaultProjectCrm('p'), aiPlan: saved };
    assert.equal(readAiPlan(crm)?.style, 'sizes');
    assert.equal(readAiPlan({ ...crm, aiPlan: { ...saved, style: 'weird' } })?.style, undefined);
  });
});

const BUILD = {
  actions: [
    { tool: 'add_object', args_json: JSON.stringify({ type: 'hardscape', kind: 'patio', name: 'Dining terrace', shape: { rect: { x: -12, y: -8, width: 20, depth: 16 } }, material: 'flagstone-bluestone' }) },
    { tool: 'add_object', args_json: JSON.stringify({ type: 'fence', name: 'East privacy fence', shape: { points: [[39, -58], [39, -2]] }, preset: 'cedar-privacy-6' }) },
    { tool: 'place_plants', args_json: JSON.stringify({ species: 'skip-laurel', row: { from: [36, -55], to: [36, -6], count: 10 }, container: '15gal' }) },
    { tool: 'place_items', args_json: JSON.stringify({ item: 'dining-set-6', positions: [[-12, -8, 0]] }) },
    { tool: 'place_items', args_json: JSON.stringify({ item: 'path-light', positions: [[-23, -2, 0], [-23, -14, 0], [-1, -2, 0], [-1, -14, 0]] }) },
    { tool: 'place_plants', args_json: JSON.stringify({ species: 'not-a-real-plant', positions: [[0, -30]] }) },
    { tool: 'place_items', args_json: '{"item": "fire-pit-round", "positions": [[' },
    { tool: 'get_quantities', args_json: '{}' },
  ],
  done: false,
  summary: 'Added a bluestone dining terrace, an east privacy fence with laurels, and path lights.',
};

describe('building an option and editing (runDesignAgent)', () => {
  beforeEach(openSample);

  test('runs a realistic build on the "before", reports the failures and finishes after review', async () => {
    const before = store.get().project.objects.length;
    const seen = script([BUILD, { actions: [], done: true, summary: 'Bluestone dining terrace, cedar privacy fence along the east line with skip laurels, and four path lights.' }]);
    const summary = await runDesignAgent({ instructions: 'Build the Dining Terrace option.', budget: 35000 });
    assert.equal(seen.length, 2);
    const objs = store.get().project.objects;
    assert.ok(objs.length >= before + 5, `added ${objs.length - before} objects`);
    assert.ok(objs.some((o) => o.type === 'hardscape' && (o as { name?: string }).name === 'Dining terrace'));
    const review = lastUserText(seen[1]);
    assert.match(review, /#6 place_plants: /);
    assert.match(review, /#7 place_items: args_json is not valid JSON/);
    assert.match(review, /#8 get_quantities: get_quantities is not allowed in a batch/);
    assert.match(summary, /Estimated new work: \$[\d,]+ \(target \$35,000\)/);
    // the existing trees the client wants kept are still there
    assert.equal(objs.filter((o) => o.type === 'plant' && (o as { estimatedExisting?: boolean }).estimatedExisting).length, 5);
  });

  test('asks again when a reply is not valid JSON instead of failing the option', async () => {
    const seen = script(['{"actions": [{"tool": "add_object", "args_json": "{\\"type', BUILD, { actions: [], done: true, summary: 'Done.' }]);
    await runDesignAgent({ instructions: 'Build it.' });
    assert.equal(seen.length, 3);
    assert.match(lastUserText(seen[1]), /not valid JSON for the response schema/);
  });

  test('a reply with no actions field does not crash the budget pass', async () => {
    script([{ done: false, summary: 'Nothing to do.' }]);
    assert.match(await runDesignAgent({ instructions: 'Build it.', budget: 1 }), /Nothing to do/);
  });

  test('Stop interrupts a long request', async () => {
    script([() => new Promise(() => undefined)]);
    const ctl = new AbortController();
    const p = runDesignAgent({ instructions: 'x', signal: ctl.signal });
    setTimeout(() => ctl.abort(), 20);
    await assert.rejects(p, (e: Error) => e.name === 'AbortError');
  });

  test('an AI edit in a transaction is one undo step', async () => {
    const before = store.get().project;
    script([{ actions: BUILD.actions.slice(0, 5), done: true, summary: 'ok' }]);
    store.begin('AI edit');
    await runDesignAgent({ instructions: 'Add a dining terrace.' });
    store.commit();
    assert.notEqual(store.get().project.objects.length, before.objects.length);
    store.undo();
    assert.equal(store.get().project.objects.length, before.objects.length);
  });
});
