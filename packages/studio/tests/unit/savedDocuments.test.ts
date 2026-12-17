// Saved PDFs (src/cloud/savedDocumentsModel.ts): Storage paths, the Firestore record, reading it back and merging
// the project and client lookups.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  MAX_SAVED_DOCUMENT_BYTES,
  SAVED_DOCUMENT_KINDS,
  chunkIds,
  mergeSavedDocuments,
  newSavedDocument,
  newSavedDocumentId,
  parseSavedDocument,
  savedDocumentLabel,
  savedDocumentPath,
  savedDocumentTitle,
  type SavedDocument,
} from '../../src/cloud/savedDocumentsModel';

const SAFE = /^[A-Za-z0-9._-]{1,200}$/;

test('document paths are under the account and refuse unsafe ids', () => {
  assert.equal(savedDocumentPath('u1', 'p1', 'doc_1'), 'users/u1/documents/p1/doc_1');
  assert.throws(() => savedDocumentPath('u1', '../p', 'doc_1'));
  assert.throws(() => savedDocumentPath('u1', 'p1', '..'));
  assert.throws(() => savedDocumentPath('u/1', 'p1', 'doc_1'));
});

test('new ids are path-safe and differ', () => {
  const a = newSavedDocumentId(1000, () => 0.1);
  const b = newSavedDocumentId(1000, () => 0.2);
  assert.match(a, SAFE);
  assert.ok(a.startsWith('doc_'));
  assert.notEqual(a, b);
  assert.match(newSavedDocumentId(), SAFE);
});

test('a new record keeps the quote number and cleans what the rules would refuse', () => {
  const d = newSavedDocument({
    id: 'doc_1',
    projectId: 'p1',
    projectName: 'Smith backyard',
    clientId: 'bad/id',
    client: 'Pat Smith',
    kind: 'proposal',
    quoteNumber: '  LL-2026-12345 ',
    fileName: 'Smith-Proposal.pdf',
    bytes: 1234.4,
    total: 18250.567,
    now: 5,
  });
  assert.deepEqual(d, {
    schemaVersion: 1,
    id: 'doc_1',
    projectId: 'p1',
    projectName: 'Smith backyard',
    clientId: '',
    client: 'Pat Smith',
    kind: 'proposal',
    quoteNumber: 'LL-2026-12345',
    fileName: 'Smith-Proposal.pdf',
    bytes: 1234,
    total: 18250.57,
    createdAt: 5,
  });
  const bare = newSavedDocument({ id: 'doc_2', projectId: 'p1', kind: 'plans', fileName: '', bytes: 1, total: Number.NaN });
  assert.equal(bare.fileName, 'document.pdf');
  assert.equal(bare.total, 0);
  assert.equal(bare.quoteNumber, '');
  assert.equal(newSavedDocument({ id: 'd', projectId: 'p', kind: 'plans', fileName: 'x', bytes: 1, quoteNumber: 'q'.repeat(300) }).quoteNumber.length, 200);
});

test('records read back, and anything else is ignored', () => {
  const d = newSavedDocument({ id: 'doc_1', projectId: 'p1', clientId: 'c1', kind: 'crew-sheet', fileName: 'a.pdf', bytes: 3, now: 9 });
  assert.deepEqual(parseSavedDocument('doc_1', d), d);
  assert.equal(parseSavedDocument('doc_1', { ...d, kind: 'invoice' }), null);
  assert.equal(parseSavedDocument('doc_1', { ...d, schemaVersion: 2 }), null);
  assert.equal(parseSavedDocument('../x', d), null);
  assert.equal(parseSavedDocument('doc_1', { ...d, projectId: 'a/b' }), null);
  assert.equal(parseSavedDocument('doc_1', { ...d, createdAt: -1 }), null);
  assert.equal(parseSavedDocument('doc_1', null), null);
  assert.equal(parseSavedDocument('doc_1', { ...d, clientId: 'a b' })?.clientId, '');
});

test('the project and client lookups merge into one list, newest first', () => {
  const mk = (id: string, createdAt: number): SavedDocument =>
    newSavedDocument({ id, projectId: 'p1', kind: 'proposal', fileName: `${id}.pdf`, bytes: 1, now: createdAt });
  const merged = mergeSavedDocuments([mk('a', 1), mk('b', 3)], [mk('b', 3), mk('c', 2)]);
  assert.deepEqual(merged.map((d) => d.id), ['b', 'c', 'a']);
});

test('project ids split into groups Firestore can query', () => {
  const ids = Array.from({ length: 65 }, (_, i) => `p${String(i).padStart(2, '0')}`);
  const groups = chunkIds([...ids, 'p00', 'bad/id']);
  assert.deepEqual(groups.map((g) => g.length), [30, 30, 5]);
  assert.deepEqual(chunkIds([]), []);
});

test('every kind has a label and titles carry the quote number', () => {
  for (const k of SAVED_DOCUMENT_KINDS) assert.notEqual(savedDocumentLabel(k), 'Document');
  assert.equal(savedDocumentTitle({ kind: 'proposal', quoteNumber: 'LL-2026-12345' }), 'Client proposal · LL-2026-12345');
  assert.equal(savedDocumentTitle({ kind: 'plans', quoteNumber: '' }), 'Construction plans');
  assert.equal(MAX_SAVED_DOCUMENT_BYTES, 100 * 1024 * 1024);
});
