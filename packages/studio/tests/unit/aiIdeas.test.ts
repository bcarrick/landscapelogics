// Idea cards for AI proposal options (src/ai/ideas.ts): the instant starters, Gemini's fresh ideas (scripted through
// the designGenerate stub), picked ideas steering the plan, remixing one option, and the ideas kept on the design.
import { test, describe } from 'node:test';
import assert from 'node:assert/strict';
import '../support/cloudStubs';
await import('../../src/ui/App');
const { onCallable } = await import('../support/stubs/functions');
const { openAndKeep } = await import('../../src/app/persistence');
const { buildSampleBackyardBefore } = await import('../../src/demo/sampleProperty');
const { suggestIdeas, remixOption } = await import('../../src/ai/gemini');
const { planPromptText } = await import('../../src/ai/designPrompts');
const {
  starterIdeas,
  yardFeatures,
  normalizeIdeas,
  ideasPromptText,
  picksText,
  ideaToOption,
  remixBudget,
  remixPromptText,
  readSavedIdeas,
  writeSavedIdeas,
  hasVibe,
  toggleVibe,
  MAX_SAVED_IDEAS,
} = await import('../../src/ai/ideas');
const { copiedProjectCrm, defaultProjectCrm } = await import('../../src/crm/types');
const { runAgentTool } = await import('../../src/agent/agentTools');

type Req = { model: string; responseSchema: any; contents: { role: string; parts: { text?: string }[] }[] };
const lastUserText = (r: Req) => (r.contents.at(-1)?.parts ?? []).map((p) => p.text ?? '').join('\n');

function script(replies: (string | object)[]) {
  const seen: Req[] = [];
  onCallable('designGenerate', async (req: Req) => {
    seen.push(req);
    const next = replies.shift();
    if (next === undefined) throw new Error('no scripted reply left');
    return { text: typeof next === 'string' ? next : JSON.stringify(next), model: req.model };
  });
  return seen;
}

const design = (objects: object[]) => JSON.stringify({ name: 'Yard', objects });

describe('starterIdeas (instant, no AI)', () => {
  test('a bare yard gets a balanced list, patio first', () => {
    const ideas = starterIdeas(design([{ type: 'house' }]), '');
    assert.ok(ideas.length >= 4 && ideas.length <= 6);
    assert.equal(ideas[0].id, 'patio-retreat');
    assert.ok(ideas.every((i) => i.source === 'starter' && i.scope.length > 0 && i.budget > 0 && i.emoji));
    // Ideas only offered when asked for stay out.
    assert.ok(!ideas.some((i) => ['play-lawn', 'dog-friendly', 'kitchen-garden'].includes(i.id)));
  });

  test("the client's words come first", () => {
    const ideas = starterIdeas(design([]), 'Two kids and a dog. Want privacy from the neighbors and veggies.');
    const top = ideas.slice(0, 4).map((i) => i.id);
    for (const id of ['play-lawn', 'dog-friendly', 'privacy-screen', 'kitchen-garden']) assert.ok(top.includes(id), `${id} in ${top}`);
    assert.equal(ideas.find((i) => i.id === 'play-lawn')?.why, 'Matches what the client asked for');
  });

  test("what the yard already has isn't offered again unless asked", () => {
    const has = design([
      { type: 'hardscape', kind: 'patio' },
      { type: 'item', item: 'fire-pit-round', label: 'Fire pit' },
      { type: 'stringLights' },
    ]);
    const f = yardFeatures(has);
    assert.equal(f.patio && f.fire && f.lights, true);
    const ids = starterIdeas(has, '').map((i) => i.id);
    assert.ok(!ids.includes('patio-retreat') && !ids.includes('fire-pit') && !ids.includes('evening-glow'));
    assert.ok(starterIdeas(has, 'they want a bigger patio for hosting').some((i) => i.id === 'patio-retreat'));
  });

  test('reads junk as an empty yard', () => {
    assert.equal(yardFeatures('not json').patio, false);
    assert.ok(starterIdeas('', '').length > 0);
    assert.equal(starterIdeas('', '', 2).length, 2);
  });
});

describe('normalizeIdeas', () => {
  test('keeps named ideas with a scope, drops repeats and ones already shown', () => {
    const ideas = normalizeIdeas(
      {
        ideas: [
          { emoji: '🌙', name: ' Moonlit Terrace ', pitch: 'Dine under the stars.', why: 'South-facing back yard', scope: ['- 14 x 18 ft bluestone terrace', ''], budget: '$18,500' },
          { name: 'Moonlit terrace', pitch: 'dup', scope: ['x'] },
          { name: 'Fire Pit Circle', pitch: 'Already shown', scope: ['x'] },
          { name: '', scope: ['no name'] },
          { name: 'Empty', scope: [] },
          { name: 'Herb Spiral', pitch: 'Fresh herbs by the door.', scope: 'Stone herb spiral\nThyme and sage', budget: -3 },
        ],
      },
      ['fire pit circle'],
    );
    assert.deepEqual(ideas.map((i) => i.name), ['Moonlit Terrace', 'Herb Spiral']);
    assert.equal(ideas[0].id, 'ai-moonlit-terrace');
    assert.equal(ideas[0].budget, 18500);
    assert.deepEqual(ideas[0].scope, ['14 x 18 ft bluestone terrace']);
    assert.equal(ideas[0].source, 'ai');
    assert.equal(ideas[1].emoji, '💡');
    assert.equal(ideas[1].budget, 0);
    assert.deepEqual(ideas[1].scope, ['Stone herb spiral', 'Thyme and sage']);
    assert.deepEqual(normalizeIdeas(null), []);
  });

  test('the request names what to avoid, the budget and the zone', () => {
    const text = ideasPromptText({ customerInput: 'Kids', budget: '$40k', zone: 6, avoid: ['Patio retreat'] }, 'PRICES', design([]));
    assert.match(text, /Suggest 6 fresh/);
    assert.match(text, /\$40k/);
    assert.match(text, /USDA zone: 6/);
    assert.match(text, /do not repeat these.*Patio retreat/);
    assert.match(text, /"""Kids"""/);
  });
});

describe('picked ideas steer the plan', () => {
  const picks = [
    { name: 'Fire Pit Circle', pitch: 'Evenings outside.', scope: ['Fire pit'] },
    { name: 'Play Lawn', pitch: 'Room to run.', scope: ['Open lawn'] },
  ];
  test('different ideas: one option per pick, AI fills the rest', () => {
    const t = picksText(picks, ['good', 'better', 'best'], 'ideas');
    assert.match(t, /1\. Fire Pit Circle: Evenings outside\. \(Fire pit\)/);
    assert.match(t, /Base 2 of the options on these ideas, one each, and make the other your own ideas/);
    assert.match(picksText([...picks, picks[0], picks[1]], ['good', 'better', 'best'], 'ideas'), /Fold any extra ideas/);
  });
  test('one plan at three sizes: picks are combined', () => {
    assert.match(picksText(picks, ['good', 'better', 'best'], 'sizes'), /Combine these into the one plan/);
  });
  test('planPromptText carries the picks, and is unchanged without them', () => {
    const base = { customerInput: 'x', tiers: ['good', 'better', 'best'] as const };
    const without = planPromptText({ ...base, tiers: [...base.tiers] }, 'P', design([]));
    assert.equal(planPromptText({ ...base, tiers: [...base.tiers], picks: [] }, 'P', design([])), without);
    assert.match(planPromptText({ ...base, tiers: [...base.tiers], picks }, 'P', design([])), /The designer picked these ideas/);
    assert.equal(picksText([], ['good'], 'ideas'), '');
  });
  test('an idea becomes a Custom option as it is', () => {
    assert.deepEqual(ideaToOption({ name: 'Rain Garden', pitch: 'Soaks up runoff.', scope: ['Dip'], budget: 5200 }), {
      tier: 'custom',
      name: 'Rain Garden',
      summary: 'Soaks up runoff.',
      scope: ['Dip'],
      budget: 5200,
    });
  });
});

describe('remix', () => {
  const plan = {
    brief: 'A family yard.',
    style: 'ideas' as const,
    options: [
      { tier: 'good' as const, name: 'Simple Terrace', summary: 's', scope: ['Patio'], budget: 20000 },
      { tier: 'better' as const, name: 'Dining Garden', summary: 'd', scope: ['Bigger patio'], budget: 30000 },
    ],
  };
  test('aims cheaper, bigger or the same', () => {
    assert.equal(remixBudget(20000, 'cheaper'), 14000);
    assert.equal(remixBudget(20000, 'bigger'), 28000);
    assert.equal(remixBudget(20000, 'new'), 20000);
    assert.equal(remixBudget(0, 'bigger'), 0);
  });
  test('the request names the option, the target and the others', () => {
    const t = remixPromptText(plan, 0, 'cheaper', 'kids', 'P', design([]));
    assert.match(t, /exactly one option, tier "good"/);
    assert.match(t, /Simple Terrace/);
    assert.match(t, /about \$14,000/);
    assert.match(t, /Dining Garden \(\$30,000\)/);
    assert.equal(remixPromptText(plan, 9, 'new', '', 'P', ''), '');
  });

  test('remixOption returns one option on the same tier (Sample Backyard, scripted Gemini)', async () => {
    await openAndKeep(buildSampleBackyardBefore());
    const seen = script([{ brief: 'b', options: [{ tier: 'best', name: 'Lantern Courtyard', summary: 'Glow.', scope: ['Courtyard'], budget: 0 }] }]);
    const o = await remixOption(plan, 1, 'bigger', 'kids');
    assert.equal(o.tier, 'better');
    assert.equal(o.name, 'Lantern Courtyard');
    assert.equal(o.budget, 42000); // the model left it out: the target
    assert.match(lastUserText(seen[0]), /Make a bigger, more impressive version/);
    assert.equal(seen[0].responseSchema.required.includes('options'), true);
  });
});

describe('suggestIdeas (Sample Backyard, scripted Gemini)', () => {
  test('asks once with the design and returns clean ideas', async () => {
    await openAndKeep(buildSampleBackyardBefore());
    const seen = script([{ ideas: [{ emoji: '🌿', name: 'Woodland Walk', pitch: 'A shady stroll.', why: 'Big trees at the back', scope: ['Bark path'], budget: 3000 }, { name: 'Patio retreat', scope: ['x'], pitch: 'y' }] }]);
    const ideas = await suggestIdeas({ customerInput: 'Calm', avoid: ['Patio retreat'] });
    assert.equal(seen.length, 1);
    assert.deepEqual(seen[0].responseSchema.required, ['ideas']);
    const sent = lastUserText(seen[0]);
    assert.match(sent, /Current design/);
    assert.match(sent, /"""Calm"""/);
    assert.deepEqual(ideas.map((i) => i.name), ['Woodland Walk']);
    // The starters read the same design summary.
    const d = await runAgentTool('get_design', {});
    assert.ok(starterIdeas(d.text, '').length > 0);
  });

  test('says so when Gemini sends nothing usable', async () => {
    script([{ ideas: [] }]);
    await assert.rejects(() => suggestIdeas({ customerInput: '' }), /no usable ideas/);
  });
});

describe('ideas kept on the design (crm.aiIdeas)', () => {
  test('keeps AI ideas only, newest first, capped and cleaned; copies drop them', () => {
    const crm = defaultProjectCrm('p1');
    const ai = Array.from({ length: MAX_SAVED_IDEAS + 4 }, (_, i) => ({ id: `ai-${i}`, emoji: '💡', name: `Idea ${i}`, pitch: 'p', scope: ['s'], budget: 100, source: 'ai' as const }));
    writeSavedIdeas(crm, [...ai, { ...ai[0] }, { id: 'patio-retreat', emoji: '🪑', name: 'Patio', pitch: '', scope: [], budget: 1, source: 'starter' }], 5);
    const saved = readSavedIdeas(crm)!;
    assert.equal(saved.created, 5);
    assert.equal(saved.ideas.length, MAX_SAVED_IDEAS);
    assert.ok(saved.ideas.every((i) => i.source === 'ai'));
    assert.equal(copiedProjectCrm(crm, 'p2').aiIdeas, undefined);
    writeSavedIdeas(crm, []);
    assert.equal(crm.aiIdeas, undefined);
    assert.equal(readSavedIdeas({ aiIdeas: { ideas: [{ name: 'no id' }, 7] } }), null);
    assert.equal(readSavedIdeas(undefined), null);
  });
});

describe('quick wishes', () => {
  test('one tap adds a line, a second takes it out', () => {
    const a = toggleVibe('Wants a patio.', 'Low maintenance');
    assert.equal(a, 'Wants a patio.\nLow maintenance');
    assert.equal(hasVibe(a, 'low maintenance'), true);
    assert.equal(toggleVibe(a, 'Low maintenance'), 'Wants a patio.');
    assert.equal(toggleVibe('', 'Dog friendly'), 'Dog friendly');
    assert.equal(toggleVibe('Dog friendly', 'Dog friendly'), '');
    assert.equal(toggleVibe('Keep it low maintenance, please', 'Low maintenance'), 'Keep it please');
  });
});

describe('nine options, the designer picks which the client sees', async () => {
  const { normalizePlan, planRetryText, wantedCount, optionInstructions } = await import('../../src/ai/designPrompts');
  const { addOptionSet, readOptionSets, updateOptionSet, optionsByBudget, defaultClientPicks, hasClientPicks, setPlan, MAX_OPTIONS } = await import('../../src/crm/aiHistory');
  const o = (tier: string, name: string, budget: number, group?: number) => ({ tier, name, summary: `${name}.`, scope: ['Patio'], budget, ...(group ? { group } : {}) });
  const tiers = ['good', 'better', 'best'] as ('good' | 'better' | 'best')[];

  test('asks for three per tier and fills them with groups, budgets rising within each group', () => {
    assert.equal(wantedCount(tiers, 3), 9);
    assert.equal(wantedCount([...tiers, 'custom'], 3), 10);
    const text = planPromptText({ customerInput: 'x', tiers, perTier: 3 }, 'P', design([]));
    assert.match(text, /exactly 9: 3 for each of these tiers \(good, better, best\)/);
    assert.match(text, /3 distinct concepts at each tier/);
    assert.match(planPromptText({ customerInput: 'x', tiers, perTier: 3, style: 'sizes' }, 'P', design([])), /Make 3 DIFFERENT plans/);
    const raw = {
      brief: 'b',
      options: [
        o('good', 'G1', 20000, 1), o('good', 'G2', 21000, 2), o('good', 'G3', 19000), // no group: gets the free one
        o('better', 'B1', 30000, 1), o('better', 'B2', 31000, 2), o('better', 'B3', 29000, 3),
        o('best', 'X1', 45000, 1), o('best', 'X2', 15000, 2), // X2 is cheaper than its group's good option: swapped
      ],
    };
    const { plan, missing } = normalizePlan(raw, tiers, 'ideas', 3);
    assert.deepEqual(missing, ['best']);
    assert.deepEqual(plan.options.map((x) => [x.tier, x.group, x.name]), [
      ['good', 1, 'G1'], ['good', 2, 'X2'], ['good', 3, 'G3'],
      ['better', 1, 'B1'], ['better', 2, 'G2'], ['better', 3, 'B3'],
      ['best', 1, 'X1'], ['best', 2, 'B2'],
    ]);
    assert.match(planRetryText(8, tiers, 3), /exactly 9: 3 for each of good, better, best/);
    // One per tier is as before: no groups.
    assert.equal(normalizePlan({ options: [o('good', 'A', 1)] }, ['good']).plan.options[0].group, undefined);
  });

  test('one plan at three sizes: a bigger size builds on the smaller of its own plan only', () => {
    const plan = { brief: 'b', style: 'sizes' as const, options: [o('good', 'A small', 1, 1), o('good', 'B small', 1, 2), o('better', 'A mid', 2, 1), o('better', 'B mid', 2, 2)] as any };
    const t = optionInstructions(plan, plan.options[3], 'x');
    assert.match(t, /"B small"/);
    assert.doesNotMatch(t, /"A small"/);
  });

  test('the first idea at each tier starts as the client pick, and the client view shows only picks', () => {
    const options = [o('good', 'G1', 20000, 1), o('good', 'G2', 21000, 2), o('better', 'B1', 30000, 1), o('better', 'B2', 32000, 2)] as any[];
    const picks = defaultClientPicks(options);
    assert.deepEqual(picks, [true, false, true, false]);
    assert.deepEqual(defaultClientPicks([o('good', 'A', 1), o('better', 'B', 2)] as any), [false, false]);
    const crm = defaultProjectCrm('p');
    const plan = { brief: 'b', style: 'ideas' as const, options: options.map((x, i) => (picks[i] ? { ...x, shown: true } : x)) };
    addOptionSet(crm, { id: 's1', plan, customerInput: 'x', now: 1 });
    let set = readOptionSets(crm)[0];
    assert.equal(hasClientPicks(set), true);
    assert.deepEqual(optionsByBudget(set).map((x) => x.option.name), ['G1', 'B1']);
    assert.deepEqual(set.options.map((x) => x.group), [1, 2, 1, 2]);
    // The designer swaps the Better pick; it's kept with the set.
    const next = setPlan(set);
    next.options[2].shown = false;
    next.options[3].shown = true;
    updateOptionSet(crm, 's1', next, 'x', 2);
    set = readOptionSets(crm)[0];
    assert.deepEqual(optionsByBudget(set).map((x) => x.option.name), ['G1', 'B2']);
    // A set with no picks shows every option, as before.
    addOptionSet(crm, { id: 's2', plan: { brief: 'b', options: [o('good', 'A', 1), o('better', 'B', 2)] as any }, customerInput: '', now: 3 });
    assert.equal(optionsByBudget(readOptionSets(crm)[0]).length, 2);
    assert.ok(MAX_OPTIONS >= 10);
  });
});
