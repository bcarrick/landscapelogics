import { describe, test } from 'node:test';
import assert from 'node:assert/strict';
import {
  REQUIREMENTS_MAX,
  VISIT_BRIEF_HEADING,
  aiDialogPrefill,
  cleanRequirements,
  makeAiBrief,
  makeAiPlan,
  readAiBrief,
  readAiPlan,
  requirementsFor,
} from '../../src/crm/requirements';
import { clientRecordForCloud, parseCloudClient } from '../../src/cloud/clientSync';
import { copiedProjectCrm, defaultProjectCrm, type ClientRecord, type ProjectCrm } from '../../src/crm/types';

function client(over: Partial<ClientRecord> = {}): ClientRecord {
  return {
    id: 'cli-1',
    name: 'Ada Lovelace',
    phone: '',
    email: '',
    address: '',
    leadSource: '',
    budgetRange: '',
    notes: '',
    created: 100,
    modified: 200,
    ...over,
  };
}

const plan = {
  brief: 'A low-maintenance family yard with a patio for eight.',
  options: [
    { tier: 'good' as const, name: 'Simple patio', summary: 'Pavers and natives.', scope: ['Paver patio', 'Native beds'], budget: 18000 },
    { tier: 'best' as const, name: 'Outdoor room', summary: 'Kitchen and fire pit.', scope: ['Kitchen'], budget: 64000 },
  ],
};

describe('client requirements', () => {
  test('the client record carries requirements to the cloud and back', () => {
    const rec = client({ requirements: 'Dog-friendly turf, no thorny plants.' });
    const cloud = clientRecordForCloud(rec);
    assert.equal(cloud.requirements, 'Dog-friendly turf, no thorny plants.');
    assert.deepEqual(parseCloudClient(rec.id, { rec: cloud, modified: 200, deleted: false })?.rec, rec);
    // Clients saved before requirements existed still parse, and don't gain the key.
    assert.equal('requirements' in clientRecordForCloud(client()), false);
  });

  test('cloud downloads reject requirements that are not a string or too long', () => {
    const base = client();
    assert.equal(parseCloudClient(base.id, { rec: { ...base, requirements: 7 }, modified: 200, deleted: false }), null);
    assert.equal(parseCloudClient(base.id, { rec: { ...base, requirements: 'x'.repeat(REQUIREMENTS_MAX + 1) }, modified: 200, deleted: false }), null);
    assert.ok(parseCloudClient(base.id, { rec: { ...base, requirements: 'x'.repeat(REQUIREMENTS_MAX) }, modified: 200, deleted: false }));
  });

  test("a design uses its client's requirements, else its own", () => {
    const crm: ProjectCrm = { ...defaultProjectCrm('prj-1'), clientId: 'cli-1', requirements: 'Own copy' };
    assert.equal(requirementsFor(crm, client({ requirements: '  From the client  ' })), 'From the client');
    assert.equal(requirementsFor(crm, client({ requirements: '' })), 'Own copy');
    assert.equal(requirementsFor(crm, null), 'Own copy');
    // Another client's requirements never apply.
    assert.equal(requirementsFor(crm, client({ id: 'cli-2', requirements: 'Someone else' })), 'Own copy');
  });

  test('cleanRequirements trims and caps the text', () => {
    assert.equal(cleanRequirements('  patio  '), 'patio');
    assert.equal(cleanRequirements('x'.repeat(REQUIREMENTS_MAX + 50)).length, REQUIREMENTS_MAX);
  });
});

describe('Design with AI prefill', () => {
  test('starts from saved requirements plus open revisions', () => {
    const crm: ProjectCrm = {
      ...defaultProjectCrm('prj-1'),
      clientId: 'cli-1',
      revisions: [
        { id: 'r1', text: 'Add path lights', done: false, createdAt: 1 },
        { id: 'r2', text: 'Done one', done: true, createdAt: 1 },
      ],
    };
    assert.equal(
      aiDialogPrefill('Project notes', crm, client({ requirements: 'Patio for 8', notes: 'Client notes' })),
      'Patio for 8\n\n- Add path lights',
    );
    // Requirements saved from an earlier draft already hold the revisions: they aren't added twice.
    assert.equal(aiDialogPrefill('', crm, client({ requirements: 'Patio for 8\n\n- Add path lights' })), 'Patio for 8\n\n- Add path lights');
  });

  test('without requirements it falls back to the notes, as before', () => {
    const crm: ProjectCrm = { ...defaultProjectCrm('prj-1'), clientId: 'cli-1' };
    assert.equal(aiDialogPrefill(' Project notes ', crm, client({ notes: 'Client notes' })), 'Project notes\n\nClient notes');
    assert.equal(aiDialogPrefill('Same', crm, client({ notes: 'Same' })), 'Same');
    assert.equal(aiDialogPrefill(undefined, undefined, null), '');
    // The site visit brief reviewed on the phone is added after the rest, once.
    const brief = 'Client wishes\n- Patio off the back door (Photo 2)';
    assert.equal(aiDialogPrefill('', crm, client({ requirements: 'Patio for 8' }), brief),
      `Patio for 8\n\n${VISIT_BRIEF_HEADING}\n${brief}`);
    assert.equal(aiDialogPrefill('', undefined, null, `  ${brief} `), `${VISIT_BRIEF_HEADING}\n${brief}`);
    assert.equal(aiDialogPrefill('', crm, client({ requirements: `Patio for 8\n\n${VISIT_BRIEF_HEADING}\n${brief}` }), brief),
      `Patio for 8\n\n${VISIT_BRIEF_HEADING}\n${brief}`);
    assert.equal(aiDialogPrefill('Notes', undefined, null, '   '), 'Notes');
  });
});

describe('saved AI plan and brief', () => {
  test('a drafted plan is kept on the design and read back', () => {
    const saved = makeAiPlan(plan, 'Patio for 8', 1234);
    const crm: ProjectCrm = { ...defaultProjectCrm('prj-1'), aiPlan: JSON.parse(JSON.stringify(saved)) };
    assert.deepEqual(readAiPlan(crm), saved);
    assert.equal(readAiPlan(defaultProjectCrm('prj-1')), null);
  });

  test('a saved plan from another app or an older file is cleaned, and a broken one is ignored', () => {
    const crm = {
      ...defaultProjectCrm('prj-1'),
      aiPlan: {
        brief: 'Brief',
        input: 42,
        options: [
          { tier: 'better', name: 'Mid', summary: 'S', scope: ['a', 3, 'b'], budget: 'lots' },
          { tier: 'platinum', name: 'Nope', summary: '', scope: [], budget: 1 },
        ],
      },
    } as ProjectCrm;
    assert.deepEqual(readAiPlan(crm), {
      brief: 'Brief',
      input: '',
      created: 0,
      options: [{ tier: 'better', name: 'Mid', summary: 'S', scope: ['a', 'b'], budget: 0 }],
    });
    assert.equal(readAiPlan({ ...defaultProjectCrm('prj-1'), aiPlan: { brief: 'B', options: [] } }), null);
    assert.equal(readAiPlan({ ...defaultProjectCrm('prj-1'), aiPlan: 'text' }), null);
  });

  test('each built option keeps the brief and the option it came from', () => {
    const brief = makeAiBrief(plan, plan.options[1], 99);
    assert.deepEqual(readAiBrief({ ...defaultProjectCrm('prj-2'), aiBrief: brief }), { brief: plan.brief, option: plan.options[1], created: 99 });
    assert.equal(readAiBrief({ ...defaultProjectCrm('prj-2'), aiBrief: { brief: 'x' } }), null);
  });

  test("copies keep the requirements and brief but not the before design's plan", () => {
    const src: ProjectCrm = {
      ...defaultProjectCrm('prj-1'),
      requirements: 'Patio for 8',
      aiPlan: makeAiPlan(plan, 'Patio for 8', 1),
      aiBrief: makeAiBrief(plan, plan.options[0], 1),
    };
    const copy = copiedProjectCrm(src, 'prj-copy');
    assert.equal(copy.requirements, 'Patio for 8');
    assert.equal(copy.aiPlan, undefined);
    assert.ok(readAiBrief(copy));
  });
});
