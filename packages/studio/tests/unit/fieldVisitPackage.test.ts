// A real Landscape Logics Field package against this app's import. tests/fixtures/field-visit/ios-practice.zip was written
// by Field for iOS (FieldExport.exportVisitZip) for the fictional practice property; it's one of the sample packages
// of the Field visit package spec (docs/field-visit-package.md in the Landscape Logics Field repo, where the same file and
// a web-written sample are checked against the spec).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { extractVisitPackage } from '../../src/app/fieldVisitImport';
import { parseProjectText } from '../../src/app/projectFile';
import { parseVisitDoc } from '../../src/cloud/fieldVisitModel';

const zip = new Uint8Array(readFileSync(new URL('../fixtures/field-visit/ios-practice.zip', import.meta.url)));

test('the iOS sample package opens as a design', () => {
  const extracted = extractVisitPackage(zip);
  const p = parseProjectText(extracted.designText);
  assert.equal(p.name, 'Practice property');
  assert.equal(p.units, 'imperial');
  const counts: Record<string, number> = {};
  for (const o of p.objects) counts[o.type] = (counts[o.type] ?? 0) + 1;
  assert.deepEqual(counts, { propertyLine: 1, hardscape: 3, guide: 2, plant: 1, label: 2 });
  assert.deepEqual(p.crm?.fieldChecklist?.map((i) => [i.zone, i.text, i.done]), [
    ['Back lawn', 'Drainage issue', false],
    ['Whole property', 'Client wants patio', true],
  ]);
  assert.ok(p.terrain.gis);
  assert.equal(extracted.photos.length, 1);
  assert.equal(extracted.memos.length, 1);
  assert.equal(extracted.memos[0].blob.type, 'audio/mp4');
  assert.equal(extracted.maps.length, 0);
});

test('the Firestore record the phones write for it is accepted', () => {
  // Field for iOS and Android write exactly these fields (FieldCrm.uploadVisit), with updatedAt stamped by the server.
  const record = {
    schemaVersion: 1, revision: 2, title: 'Practice property', projectId: '', updatedAt: { toMillis: () => 1_700_000_100_000 },
    bytes: zip.byteLength, packageId: '1f0e2d3c-4b5a-4968-8776-655443322110.zip',
  };
  assert.deepEqual(parseVisitDoc('3125e8c7-ae19-419d-a3c7-2ffd08c10291', record), {
    id: '3125e8c7-ae19-419d-a3c7-2ffd08c10291', title: 'Practice property', revision: 2, projectId: '', updatedAt: 1_700_000_100_000,
    bytes: zip.byteLength, packageId: '1f0e2d3c-4b5a-4968-8776-655443322110.zip', seenRevision: 0,
  });
});
