import { describe, test } from 'node:test';
import assert from 'node:assert/strict';
import {
  MAX_AI_EDITS,
  MAX_OPTION_SETS,
  addAiEdit,
  addOptionSet,
  markOptionBuilt,
  optionsByBudget,
  readAiEdits,
  readOptionSets,
  removeAiEdit,
  removeOptionSet,
  renameOptionSet,
  setBudgetRange,
  setPlan,
  setTitle,
  updateOptionSet,
} from '../../src/crm/aiHistory';
import { makeAiBrief, makeAiPlan, readAiBrief, readAiPlan } from '../../src/crm/requirements';
import { copiedProjectCrm, defaultProjectCrm, type ProjectCrm } from '../../src/crm/types';
import { buildSampleBackyardBefore, SAMPLE_REQUESTS } from '../../src/demo/sampleProperty';

const plan = {
  brief: 'A low-maintenance family yard with a patio for eight.',
  options: [
    { tier: 'good' as const, name: 'Simple patio', summary: 'Pavers and natives.', scope: ['Paver patio', 'Native beds'], budget: 18000 },
    { tier: 'better' as const, name: 'Patio and pergola', summary: 'Shade and lighting.', scope: ['Pergola'], budget: 32000 },
    { tier: 'best' as const, name: 'Outdoor room', summary: 'Kitchen and fire pit.', scope: ['Kitchen'], budget: 64000 },
  ],
};

const crm = (): ProjectCrm => defaultProjectCrm('prj-1');
/** As the project comes back from storage or another device. */
const roundTrip = (c: ProjectCrm): ProjectCrm => JSON.parse(JSON.stringify(c));

describe('AI option sets', () => {
  test('each drafted set is kept, newest first, and the newest is mirrored as aiPlan', () => {
    const c = crm();
    addOptionSet(c, { id: 'set-a', plan, customerInput: 'Patio for 8', model: 'gemini-x', style: 'sizes', now: 100 });
    addOptionSet(c, { id: 'set-b', plan: { ...plan, brief: 'Second idea' }, customerInput: 'More shade', now: 200 });
    const sets = readOptionSets(roundTrip(c));
    assert.deepEqual(sets.map((s) => s.id), ['set-b', 'set-a']);
    assert.equal(sets[1].model, 'gemini-x');
    assert.equal(sets[1].style, 'sizes');
    assert.equal(sets[0].style, undefined);
    assert.equal(sets[1].input, 'Patio for 8');
    // Older apps still read the newest as the single saved plan.
    const legacy = readAiPlan(roundTrip(c));
    assert.equal(legacy?.brief, 'Second idea');
    assert.equal(legacy?.input, 'More shade');
  });

  test('a plan saved only as aiPlan (older app) shows as a set, once', () => {
    const c = crm();
    c.aiPlan = makeAiPlan(plan, 'Patio for 8', 50);
    let sets = readOptionSets(roundTrip(c));
    assert.equal(sets.length, 1);
    assert.equal(sets[0].brief, plan.brief);
    // Drafting a new set keeps the old one in the history.
    addOptionSet(c, { id: 'set-new', plan: { ...plan, brief: 'New' }, customerInput: '', now: 60 });
    sets = readOptionSets(roundTrip(c));
    assert.deepEqual(sets.map((s) => s.brief), ['New', plan.brief]);
    // And reading again doesn't double it (the mirror points at the newest set).
    assert.equal(readOptionSets(roundTrip(c)).length, 2);
  });

  test('a newer aiPlan written by an app that only knows aiPlan joins the history', () => {
    const c = crm();
    addOptionSet(c, { id: 'set-a', plan, customerInput: '', now: 100 });
    c.aiPlan = makeAiPlan({ ...plan, brief: 'From the old Mac app' }, '', 500);
    const sets = readOptionSets(roundTrip(c));
    assert.deepEqual(sets.map((s) => s.brief), ['From the old Mac app', plan.brief]);
  });

  test("edits keep the set's id and the built links of unchanged options", () => {
    const c = crm();
    addOptionSet(c, { id: 's', plan, customerInput: 'x', now: 1 });
    assert.ok(markOptionBuilt(c, 's', 0, { id: 'prj-good', name: 'Yard – Simple patio' }, 5));
    const edited = { ...plan, options: plan.options.map((o, i) => (i === 0 ? { ...o, name: 'Simple patio, bigger', budget: 21000 } : o)) };
    updateOptionSet(c, 's', edited, 'x and y', 9);
    const [s] = readOptionSets(roundTrip(c));
    assert.equal(s.options[0].name, 'Simple patio, bigger');
    assert.equal(s.options[0].designId, 'prj-good');
    assert.equal(s.options[0].designName, 'Yard – Simple patio');
    assert.equal(s.options[1].designId, undefined);
    assert.equal(s.input, 'x and y');
    assert.equal(s.modified, 9);
    // A tier change drops the link (it's a different option now).
    updateOptionSet(c, 's', { ...edited, options: edited.options.map((o, i) => (i === 0 ? { ...o, tier: 'custom' as const } : o)) });
    assert.equal(readOptionSets(roundTrip(c))[0].options[0].designId, undefined);
  });

  test('rename, remove, and an unknown id changes nothing', () => {
    const c = crm();
    addOptionSet(c, { id: 'a', plan, customerInput: '', now: 1 });
    addOptionSet(c, { id: 'b', plan, customerInput: '', now: 2 });
    renameOptionSet(c, 'a', '  First visit  ');
    assert.equal(readOptionSets(c).find((s) => s.id === 'a')?.title, 'First visit');
    assert.equal(markOptionBuilt(c, 'nope', 0, { id: 'x', name: 'x' }), false);
    assert.equal(updateOptionSet(c, 'nope', plan), null);
    removeOptionSet(c, 'b');
    assert.deepEqual(readOptionSets(c).map((s) => s.id), ['a']);
    assert.equal(readAiPlan(c)?.created, 1);
    removeOptionSet(c, 'a');
    assert.deepEqual(readOptionSets(c), []);
    assert.equal(c.aiPlan, undefined);
  });

  test('the history is capped, dropping the oldest', () => {
    const c = crm();
    for (let i = 1; i <= MAX_OPTION_SETS + 3; i++) addOptionSet(c, { id: `s${i}`, plan, customerInput: '', now: i });
    const sets = readOptionSets(c);
    assert.equal(sets.length, MAX_OPTION_SETS);
    assert.equal(sets[0].id, `s${MAX_OPTION_SETS + 3}`);
    assert.equal(sets.at(-1)?.id, 's4');
  });

  test('junk from another app or an older version is left out, not thrown', () => {
    const c = crm();
    c.aiOptionSets = [null, 'x', { id: 'ok', brief: 'B', created: 3, options: [{ tier: 'best', name: 'N', budget: -4 }, { tier: 'wow', name: 'bad' }] }, { id: 'empty', brief: 'B', options: [] }];
    const sets = readOptionSets(c);
    assert.equal(sets.length, 1);
    assert.deepEqual(sets[0].options, [{ tier: 'best', name: 'N', summary: '', scope: [], budget: 0 }]);
    assert.equal(sets[0].modified, 3);
  });

  test('labels: budget range, title, client order', () => {
    const c = crm();
    const s = addOptionSet(c, { id: 's', plan: { ...plan, options: [plan.options[2], plan.options[0], plan.options[1]] }, customerInput: '', now: Date.UTC(2026, 11, 18, 17) });
    assert.equal(setBudgetRange(s), '$18,000 to $64,000');
    assert.equal(setBudgetRange({ options: [{ ...plan.options[0], budget: 0 }] }), '');
    assert.match(setTitle(s, 'en-US'), /Dec 18/);
    assert.equal(setTitle({ ...s, title: 'After the budget talk' }), 'After the budget talk');
    assert.deepEqual(optionsByBudget(s).map((o) => o.option.tier), ['good', 'better', 'best']);
    assert.deepEqual(optionsByBudget(s).map((o) => o.index), [1, 2, 0]);
    assert.deepEqual(setPlan(s).options.map((o) => Object.keys(o).sort()), Array(3).fill(['budget', 'name', 'scope', 'summary', 'tier']));
  });

  test('copies of a design do not carry its history', () => {
    const c = crm();
    addOptionSet(c, { id: 's', plan, customerInput: '', now: 1 });
    addAiEdit(c, { id: 'e', created: 1, request: 'Add a fire pit', summary: 'Added', ok: true });
    const copy = copiedProjectCrm(c, 'prj-2');
    assert.equal(copy.aiOptionSets, undefined);
    assert.equal(copy.aiEdits, undefined);
    assert.equal(copy.aiPlan, undefined);
  });
});

describe('AI edits', () => {
  test('kept newest first with the version from before, capped', () => {
    const c = crm();
    addAiEdit(c, { id: 'e1', created: 1, request: 'Move the patio 4 ft east', summary: 'Moved it.', ok: true, model: 'm', versionId: 'v1' });
    addAiEdit(c, { id: 'e2', created: 2, request: 'Add a fire pit', summary: 'Quota', ok: false });
    const edits = readAiEdits(roundTrip(c));
    assert.deepEqual(edits.map((e) => e.id), ['e2', 'e1']);
    assert.equal(edits[1].versionId, 'v1');
    assert.equal(edits[0].ok, false);
    removeAiEdit(c, 'e2');
    assert.deepEqual(readAiEdits(c).map((e) => e.id), ['e1']);
    removeAiEdit(c, 'e1');
    assert.equal(c.aiEdits, undefined);
    for (let i = 0; i < MAX_AI_EDITS + 5; i++) addAiEdit(c, { id: `x${i}`, created: i, request: 'r', summary: '', ok: true });
    assert.equal(readAiEdits(c).length, MAX_AI_EDITS);
  });
});

describe('built option brief', () => {
  test('links back to the before design and the set', () => {
    const b = makeAiBrief(plan, plan.options[1], 7, { sourceId: 'prj-before', setId: 'set-1' });
    const read = readAiBrief({ ...defaultProjectCrm('prj-2'), aiBrief: JSON.parse(JSON.stringify(b)) });
    assert.equal(read?.sourceId, 'prj-before');
    assert.equal(read?.setId, 'set-1');
    assert.deepEqual(read?.option, plan.options[1]);
  });
});

describe('on the sample backyard', () => {
  test('three runs, edits, builds and a copy, through a save and reload', () => {
    const before = buildSampleBackyardBefore();
    const crm = before.crm!;
    const plan = (brief: string, base: number) => ({
      brief,
      options: (['good', 'better', 'best'] as const).map((tier, i) => ({ tier, name: `${brief} ${tier}`, summary: '', scope: ['Patio'], budget: base * (i + 1) })),
    });
    addOptionSet(crm, { id: 's1', plan: plan('Family', 15000), customerInput: SAMPLE_REQUESTS.family, style: 'ideas', now: 1 });
    addOptionSet(crm, { id: 's2', plan: plan('Low upkeep', 12000), customerInput: SAMPLE_REQUESTS.family, style: 'sizes', now: 2 });
    addOptionSet(crm, { id: 's3', plan: plan('Entertaining', 20000), customerInput: SAMPLE_REQUESTS.family, now: 3 });
    const edited = plan('Family', 15000);
    edited.options[1].budget = 31000;
    updateOptionSet(crm, 's1', edited, undefined, 4);
    markOptionBuilt(crm, 's1', 1, { id: 'prj-better', name: 'Backyard – Better' }, 5);
    addAiEdit(crm, { id: 'e1', created: 6, request: 'Move the patio 4 ft east', summary: 'Moved it.', ok: true, versionId: 'v1' });

    const reopened = JSON.parse(JSON.stringify(before)) as typeof before;
    const sets = readOptionSets(reopened.crm);
    assert.deepEqual(sets.map((s) => s.id), ['s3', 's2', 's1']);
    assert.equal(sets[1].style, 'sizes');
    assert.equal(sets[2].options[1].budget, 31000);
    assert.equal(sets[2].options[1].designId, 'prj-better');
    assert.equal(setBudgetRange(sets[2]), '$15,000 to $45,000');
    assert.equal(readAiPlan(reopened.crm)?.brief, 'Entertaining');
    assert.equal(readAiEdits(reopened.crm)[0].versionId, 'v1');
    // The requirements the sample came with are untouched.
    assert.equal(reopened.crm?.requirements, before.crm?.requirements);

    const copy = copiedProjectCrm(reopened.crm, 'prj-copy');
    assert.equal(copy?.aiOptionSets, undefined);
    assert.equal(copy?.aiEdits, undefined);
    assert.equal(copy?.aiPlan, undefined);
  });
});

test('how the options were drafted travels with the set, its plan and the aiPlan copy', () => {
  const crm = defaultProjectCrm('prj-style');
  const plan = { brief: 'B', style: 'sizes' as const, options: [{ tier: 'good' as const, name: 'G', summary: '', scope: [], budget: 100 }] };
  addOptionSet(crm, { id: 's', plan, customerInput: '', now: 1 });
  const set = readOptionSets(crm)[0];
  assert.equal(set.style, 'sizes');
  assert.equal(setPlan(set).style, 'sizes');
  assert.equal(readAiPlan(crm)?.style, 'sizes');
});
