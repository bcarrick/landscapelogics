import { describe, test } from 'node:test';
import assert from 'node:assert/strict';
import { compareOptions, optionCountLabel, stackLinksOf, stackMembersOf, stackProjects, stackSourceOf } from '../../src/crm/projectStacks';
import { addOptionSet, builtStates, liveBuiltCount, markOptionBuilt, optionsToBuild, readOptionSets } from '../../src/crm/aiHistory';
import { makeAiBrief } from '../../src/crm/requirements';
import { defaultProjectCrm } from '../../src/crm/types';
import { cloudMeta, type ProjectMeta } from '../../src/app/projectMeta';
import { parseCloudProject } from '../../src/cloud/projectSync';

const m = (id: string, extra: Partial<ProjectMeta> = {}): ProjectMeta => ({ id, name: id, modified: 0, objects: 0, ...extra });

const plan = {
  brief: 'A family yard.',
  options: [
    { tier: 'good' as const, name: 'Floral', summary: '', scope: [], budget: 15000 },
    { tier: 'better' as const, name: 'Lush', summary: '', scope: [], budget: 28000 },
    { tier: 'best' as const, name: 'Botanical', summary: '', scope: [], budget: 45000 },
  ],
};

describe('Projects page stacks', () => {
  // As in Brett's Projects page: the before and its three options, sorted by last edited.
  const sorted = [
    m('good', { name: 'New Backyard – Floral Garden Retreat', stackOf: 'before', optionTier: 'good' }),
    m('best', { name: 'New Backyard – Botanical Sanctuary', stackOf: 'before', optionTier: 'best' }),
    m('before', { name: 'New Backyard' }),
    m('better', { name: 'New Backyard – The Lush Entertainment Oasis', stackOf: 'before', optionTier: 'better' }),
    m('other', { name: 'Smith front yard' }),
  ];

  test('a design and its AI options become one stack, options Good, Better, Best', () => {
    const items = stackProjects(sorted);
    assert.equal(items.length, 2);
    assert.equal(items[0].kind, 'stack');
    if (items[0].kind !== 'stack') return;
    assert.equal(items[0].root.id, 'before');
    assert.deepEqual(items[0].options.map((o) => o.id), ['good', 'better', 'best']);
    assert.deepEqual(items[1], { kind: 'single', meta: sorted[4] });
  });

  test('the stack sits where its first member falls in the sort', () => {
    const items = stackProjects([sorted[4], ...sorted.slice(0, 4)]);
    assert.deepEqual(items.map((i) => (i.kind === 'stack' ? `stack:${i.root.id}` : i.meta.id)), ['other', 'stack:before']);
  });

  test('designs with no options look as they did', () => {
    const plain = [m('a'), m('b'), m('c')];
    assert.deepEqual(stackProjects(plain), plain.map((meta) => ({ kind: 'single', meta })));
  });

  test("an option whose before isn't in the list shows on its own", () => {
    const items = stackProjects(sorted.filter((x) => x.id !== 'before'));
    assert.ok(items.every((i) => i.kind === 'single'));
    assert.equal(items.length, 4);
  });

  test('an option built from another option joins the stack at the top', () => {
    const list = [m('a'), m('b', { stackOf: 'a', optionTier: 'better' }), m('c', { stackOf: 'b', optionTier: 'good' })];
    const items = stackProjects(list);
    assert.equal(items.length, 1);
    assert.ok(items[0].kind === 'stack' && items[0].root.id === 'a');
    if (items[0].kind === 'stack') assert.deepEqual(items[0].options.map((o) => o.id), ['c', 'b']);
  });

  test('two designs that point at each other stay single', () => {
    const items = stackProjects([m('a', { stackOf: 'b' }), m('b', { stackOf: 'a' })]);
    assert.deepEqual(items.map((i) => i.kind), ['single', 'single']);
  });

  test("a design that points at itself isn't a stack", () => {
    assert.deepEqual(stackProjects([m('a', { stackOf: 'a' })]).map((i) => i.kind), ['single']);
  });

  test('stack members for deleting a design with its options', () => {
    assert.deepEqual(stackMembersOf('before', sorted).map((o) => o.id), ['good', 'better', 'best']);
    assert.deepEqual(stackMembersOf('other', sorted), []);
  });

  test('options without a tier come after Best, by name', () => {
    const list = [m('z', { name: 'Zen' }), m('best', { name: 'B', optionTier: 'best' }), m('alpha', { name: 'Alpha', optionTier: '' })];
    assert.deepEqual([...list].sort(compareOptions).map((x) => x.id), ['best', 'alpha', 'z']);
    assert.equal(optionCountLabel(1), '1 AI option');
    assert.equal(optionCountLabel(3), '3 AI options');
  });
});

describe('Where the stack link comes from', () => {
  test('a built option names its before in crm.aiBrief', () => {
    const crm = { ...defaultProjectCrm('opt'), aiBrief: makeAiBrief(plan, plan.options[0], 1, { sourceId: 'before' }) };
    assert.equal(stackSourceOf({ id: 'opt', crm }), 'before');
    assert.equal(stackSourceOf({ id: 'before', crm }), undefined);
    assert.equal(stackSourceOf({ id: 'x', crm: defaultProjectCrm('x') }), undefined);
  });

  test("older options are found through the before's saved option sets", () => {
    const before = defaultProjectCrm('before');
    addOptionSet(before, { id: 'set-1', plan, customerInput: '', now: 10 });
    markOptionBuilt(before, 'set-1', 0, { id: 'old-good', name: 'Old Good' });
    markOptionBuilt(before, 'set-1', 1, { id: 'new-better', name: 'New Better' });
    const better = { ...defaultProjectCrm('new-better'), aiBrief: makeAiBrief(plan, plan.options[1], 1, { sourceId: 'before', setId: 'set-1' }) };
    const links = stackLinksOf([{ id: 'before', crm: before }, { id: 'old-good', crm: defaultProjectCrm('old-good') }, { id: 'new-better', crm: better }]);
    assert.deepEqual(Object.fromEntries(links), { 'old-good': 'before', 'new-better': 'before' });
  });

  test("the link stays on this device: the account's record keeps the shape every app reads", () => {
    const meta = m('opt', { name: 'Option', modified: 5, stackOf: 'before' });
    const out = cloudMeta(meta);
    assert.equal('stackOf' in out, false);
    assert.equal(meta.stackOf, 'before');
    assert.ok(parseCloudProject('opt', { meta: out, modified: 5, version: 1, chunks: 1, deleted: false }));
    assert.equal(parseCloudProject('opt', { meta, modified: 5, version: 1, chunks: 1, deleted: false }), null);
  });
});

describe('Built options whose designs were deleted', () => {
  const crm = defaultProjectCrm('before');
  addOptionSet(crm, { id: 'set-1', plan, customerInput: '', now: 10 });
  markOptionBuilt(crm, 'set-1', 0, { id: 'd-good', name: 'Good' });
  markOptionBuilt(crm, 'set-1', 1, { id: 'd-better', name: 'Better' });
  markOptionBuilt(crm, 'set-1', 2, { id: 'd-best', name: 'Best' });
  const sets = readOptionSets(crm);

  test('each built design is in the projects, in the Trash, or gone', () => {
    const states = builtStates(sets, new Set(['d-good']), new Set(['d-better']));
    assert.deepEqual(Object.fromEntries(states), { 'd-good': 'live', 'd-better': 'trash', 'd-best': 'gone' });
    assert.equal(liveBuiltCount(sets[0], states), 1);
  });

  test('before the lists are read, every built design counts as there', () => {
    const states = builtStates(sets, new Set(), new Set(), false);
    assert.equal(liveBuiltCount(sets[0], states), 3);
  });

  test('opening the set again ticks the options deleted for good, not those in the Trash', () => {
    const states = builtStates(sets, new Set(['d-good']), new Set(['d-better']));
    assert.deepEqual(optionsToBuild(sets[0], states), [false, false, true]);
    assert.deepEqual(optionsToBuild(sets[0], builtStates(sets, new Set(['d-good', 'd-better', 'd-best']), new Set())), [true, true, true]);
  });
});
