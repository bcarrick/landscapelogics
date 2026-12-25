import { describe, test } from 'node:test';
import assert from 'node:assert/strict';
import { mergeSummaries, parseVisitBrief, photoIdForNumber, photoNumbers, summarySources } from '../../src/crm/visitNotes';

// The shape the summarizeNotes prompt asks for (apps/web/functions/src/model.ts SUMMARY_INSTRUCTIONS).
const BRIEF = `Client wishes
- Patio off the back door, big enough for a table for 8 (Photo 2)
- Low-maintenance beds along the fence

Problems on site
- Water pools by the downspout after rain (Photos 3 and 4)
- Dying arborvitae on the north side, photo #5

Keep as is
- The Japanese maple

Measurements
- Back yard about 40 x 60 ft (Photo 1)
- Photo 2 - 12 ft from the door to the lawn edge

Open questions
- Budget for lighting?`;

describe('site visit notes in Requirements', () => {
  test('sorts the brief under its headings, with the photos each line names', () => {
    const s = parseVisitBrief(BRIEF);
    assert.deepEqual(s.map((x) => x.heading), ['Client wishes', 'Problems on site', 'Keep as is', 'Measurements', 'Open questions']);
    assert.deepEqual(s[0].lines[0], { text: 'Patio off the back door, big enough for a table for 8 (Photo 2)', photos: [2] });
    assert.deepEqual(s[0].lines[1].photos, []);
    assert.deepEqual(s[1].lines.map((l) => l.photos), [[3, 4], [5]]);
    // "Photo 2 - 12 ft" is photo 2, not photos 2 to 12.
    assert.deepEqual(s[3].lines.map((l) => l.photos), [[1], [2]]);
    assert.equal(s[4].lines[0].text, 'Budget for lighting?');
  });

  test('reads headings written with colons, bold or markdown, and keeps lines before any heading', () => {
    const s = parseVisitBrief('Walked the yard with the client.\n\n**Client wishes:**\n* Fire pit\n## Measurements\n1. 20 ft run\nCLIENT WISHES\n- Shade tree');
    assert.deepEqual(s.map((x) => x.heading), ['', 'Client wishes', 'Measurements']);
    assert.equal(s[0].lines[0].text, 'Walked the yard with the client.');
    assert.deepEqual(s[1].lines.map((l) => l.text), ['Fire pit', 'Shade tree']);
    assert.equal(s[2].lines[0].text, '20 ft run');
    assert.deepEqual(parseVisitBrief('Client wishes\n\nMeasurements\n- 10 ft').map((x) => x.heading), ['Measurements']);
    assert.deepEqual(parseVisitBrief(''), []);
  });

  test('finds photo numbers however the line names them', () => {
    assert.deepEqual(photoNumbers('see Photo 3'), [3]);
    assert.deepEqual(photoNumbers('photos 2, 3 & 5'), [2, 3, 5]);
    assert.deepEqual(photoNumbers('(photos 1-3) and Photo 1'), [1, 2, 3]);
    assert.deepEqual(photoNumbers('Photos 4 to 6'), [4, 5, 6]);
    assert.deepEqual(photoNumbers('photography studio, 3 beds'), []);
    assert.deepEqual(photoNumbers('Photo 0'), []);
  });

  test('a photo number finds the imported photo in visit order', () => {
    const origin = { photoIds: ['p-a', 'p-b', 'p-c'] };
    assert.equal(photoIdForNumber(origin, 1), 'p-a');
    assert.equal(photoIdForNumber(origin, 3), 'p-c');
    assert.equal(photoIdForNumber(origin, 4), null);
    assert.equal(photoIdForNumber(origin, 0), null);
    assert.equal(photoIdForNumber(undefined, 1), null);
  });

  test('a design imported from a visit also reads the phone-linked project, for that visit only', () => {
    assert.deepEqual(summarySources({ id: 'p1' }), [{ projectId: 'p1' }]);
    assert.deepEqual(summarySources({ id: 'fv-1', fieldVisit: { visitId: 'v1', linkedProjectId: 'crm-9' } }), [
      { projectId: 'fv-1' },
      { projectId: 'crm-9', visitId: 'v1' },
    ]);
    assert.deepEqual(summarySources({ id: 'fv-1', fieldVisit: { visitId: 'v1', linkedProjectId: '' } }), [{ projectId: 'fv-1' }]);
    assert.deepEqual(summarySources({ id: 'crm-9', fieldVisit: { visitId: 'v1', linkedProjectId: 'crm-9' } }), [{ projectId: 'crm-9' }]);

    const s = (id: string, visitId: string, reviewedAt: number | null) => ({ id, visitId, reviewedAt, text: id });
    const merged = mergeSummaries([
      { source: { projectId: 'fv-1' }, items: [s('own', 'v1', 10), s('copied', 'v1', 20)] },
      { source: { projectId: 'crm-9', visitId: 'v1' }, items: [s('linked-new', 'v1', 30), s('other-visit', 'v2', 40), s('pending', 'v1', null), s('copied', 'v1', 25)] },
    ]);
    assert.deepEqual(merged.map((x) => x.id), ['linked-new', 'copied', 'own', 'pending']);
    assert.equal(merged[1].reviewedAt, 25, 'the same Field record is shown once, using its newest copy');
  });
});
