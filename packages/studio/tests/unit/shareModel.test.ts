// Homeowner proposal links: link ids, what a shared design leaves out, highlights, chunking and feedback cleanup.
// Run: npm test. Everything here is fictional.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { newProject } from '../../src/model/defaults';
import { defaultProjectCrm } from '../../src/crm/types';
import {
  SHARE_ID_RE,
  chunkId,
  compareHighlights,
  cleanFeedback,
  currentApproval,
  currentDecision,
  currentFavorite,
  feedbackActivityText,
  newShareId,
  safePdfName,
  sharePdfPath,
  shareHighlights,
  splitChunks,
  trimProjectForShare,
  type FeedbackEntry,
} from '../../src/share/shareModel';

test('link ids are 24 unguessable characters the rules accept', () => {
  const ids = new Set(Array.from({ length: 200 }, () => newShareId()));
  assert.equal(ids.size, 200);
  for (const id of ids) assert.match(id, SHARE_ID_RE);
  for (const id of ids) assert.equal(id.length, 24);
});

test('a shared design keeps the 3D model but drops private CRM data', () => {
  const p = newProject('Juniper Lane — Option B');
  p.info.client = 'Pat Example';
  p.info.clientEmail = 'pat@example.com';
  p.info.clientPhone = '555-0100';
  p.info.notes = 'Budget is tight, push the lighting add-on';
  p.crm = { ...defaultProjectCrm(p.id), activities: [{ id: 'a', date: 1, kind: 'note', text: 'private' }] };
  p.prices = { 'paver-patio': 24 };
  const t = trimProjectForShare(p);
  assert.equal(t.crm, undefined);
  assert.deepEqual(t.prices, {});
  assert.equal(t.info.clientEmail, '');
  assert.equal(t.info.clientPhone, '');
  assert.equal(t.info.notes, '');
  assert.equal(t.info.client, 'Pat Example');
  assert.deepEqual(t.objects, p.objects);
  assert.deepEqual(t.site, p.site);
  assert.ok(p.crm, 'the original is untouched');
  assert.ok(!JSON.stringify(t).includes('push the lighting'));
});

test('highlights are the biggest lines, quantities only', () => {
  const line = (label: string, qty: number, total: number) => ({ key: label, label, qty, unit: 'ea', unitPrice: total / (qty || 1), total, category: 'x' });
  const h = shareHighlights([line('Mulch', 3, 150), line('Patio', 420.33, 9000), line('Maple', 2, 800), line('Free', 1, 0)], 2);
  assert.deepEqual(h, [
    { label: 'Patio', qty: 420.3, unit: 'ea' },
    { label: 'Maple', qty: 2, unit: 'ea' },
  ]);
  assert.ok(!('total' in h[0]));
});

test('designs split into chunks that join back up', () => {
  const json = 'x'.repeat(25);
  const parts = splitChunks(json, 10);
  assert.equal(parts.length, 3);
  assert.equal(parts.join(''), json);
  assert.deepEqual(splitChunks('', 10), ['']);
  assert.equal(chunkId('prj1', 5, 2), 'prj1_5_2');
});

test('feedback is trimmed and tied to a real option', () => {
  const share = { optionIds: ['a', 'b'] };
  assert.deepEqual(cleanFeedback({ kind: 'comment', optionId: 'a', name: '  Pat ', text: ' Bigger patio? ' }, share), {
    kind: 'comment',
    optionId: 'a',
    name: 'Pat',
    text: 'Bigger patio?',
  });
  assert.equal(cleanFeedback({ kind: 'comment', optionId: 'a', name: '', text: '   ' }, share), null);
  assert.equal(cleanFeedback({ kind: 'comment', optionId: 'zzz', name: '', text: 'hi' }, share)?.optionId, '');
  assert.equal(cleanFeedback({ kind: 'favorite', optionId: 'zzz', name: '', text: '' }, share), null);
  assert.equal(cleanFeedback({ kind: 'comment', optionId: '', name: 'n'.repeat(500), text: 't'.repeat(5000) }, share)?.text.length, 2000);
});

test('the newest favorite wins, and feedback reads well in the activity log', () => {
  const fb = (id: string, kind: 'comment' | 'favorite', optionId: string, createdAt: number, name = ''): FeedbackEntry => ({
    id,
    schemaVersion: 1,
    kind,
    optionId,
    name,
    text: kind === 'comment' ? 'Love the maple' : '',
    createdAt,
  });
  const list = [fb('1', 'favorite', 'a', 10), fb('2', 'comment', 'b', 30), fb('3', 'favorite', 'b', 20, 'Pat')];
  assert.equal(currentFavorite(list)?.id, '3');
  assert.equal(currentFavorite([list[1]]), null);
  const label = (id: string) => (id === 'a' ? 'Option A' : 'Option B');
  assert.equal(feedbackActivityText(list[2], label), 'Pat picked Option B as their favorite on the proposal link');
  assert.equal(feedbackActivityText(list[1], label), 'Homeowner commented on the proposal link (Option B): “Love the maple”');
});

test('side-by-side highlights lead with what differs between options', () => {
  const line = (key: string, qty: number, total: number) => ({ key, label: key, qty, unit: 'ea', unitPrice: 1, total, category: 'x' });
  const a = [line('Patio', 500, 9000), line('Fence', 200, 4000), line('Maple', 1, 400)];
  const b = [line('Patio', 500, 9000), line('Fence', 200, 4000), line('Maple', 3, 1200), line('Lighting', 8, 2400)];
  const [ha, hb] = compareHighlights([a, b], 3);
  assert.deepEqual(ha.map((h) => h.label), ['Maple', 'Patio', 'Fence']);
  assert.deepEqual(hb.map((h) => h.label), ['Lighting', 'Maple', 'Patio']);
});

test('option cards only promise a 3D view when the device can show one', async () => {
  const { optionCardViewLabel } = await import('../../src/share/shareModel');
  assert.equal(optionCardViewLabel(true, false), 'Showing in 3D');
  assert.equal(optionCardViewLabel(false, false), 'View in 3D');
  assert.doesNotMatch(optionCardViewLabel(true, true), /3D/);
  assert.doesNotMatch(optionCardViewLabel(false, true), /3D/);
});

test('an approval needs an option and a typed name, and the newest one counts', () => {
  const share = { optionIds: ['a', 'b'] };
  assert.deepEqual(cleanFeedback({ kind: 'approve', optionId: 'b', name: '  Pat Doe ', text: ' Start in April ' }, share), {
    kind: 'approve',
    optionId: 'b',
    name: 'Pat Doe',
    text: 'Start in April',
  });
  assert.equal(cleanFeedback({ kind: 'approve', optionId: 'b', name: '   ', text: '' }, share), null, 'no name, no approval');
  assert.equal(cleanFeedback({ kind: 'approve', optionId: '', name: 'Pat', text: '' }, share), null, 'must name an option');
  assert.equal(cleanFeedback({ kind: 'approve', optionId: 'zzz', name: 'Pat', text: '' }, share), null, 'only a shared option');

  const entry = (id: string, kind: 'approve' | 'favorite', optionId: string, createdAt: number, text = ''): FeedbackEntry => ({
    id,
    schemaVersion: 1,
    kind,
    optionId,
    name: 'Pat Doe',
    text,
    createdAt,
  });
  const list = [entry('1', 'approve', 'a', 10), entry('2', 'favorite', 'b', 40), entry('3', 'approve', 'b', 30, 'Start in April')];
  assert.equal(currentApproval(list)?.id, '3');
  assert.equal(currentApproval([list[1]]), null);
  assert.equal(currentDecision(list)?.id, '3', 'approval supersedes a later favorite');
  assert.equal(currentDecision([list[1]])?.id, '2', 'favorite is the decision before approval');
  const label = (id: string) => (id === 'a' ? 'Option A' : 'Option B');
  assert.equal(feedbackActivityText(list[2], label), 'Pat Doe approved Option B on the proposal link: “Start in April”');
  assert.equal(feedbackActivityText(list[0], label), 'Pat Doe approved Option A on the proposal link');
});

test('the downloadable proposal PDF has a safe name and a fixed place', () => {
  assert.equal(sharePdfPath('AbCdEfGhIjKlMnOpQrStUvWx'), 'shares/AbCdEfGhIjKlMnOpQrStUvWx/proposal.pdf');
  assert.equal(safePdfName('Proposal Q-1042 (Ruiz).pdf'), 'Proposal Q-1042 (Ruiz).pdf');
  assert.equal(safePdfName('a"b\r\nc/../d.PDF'), 'a b c .. d.pdf');
  assert.equal(safePdfName(''), 'Proposal.pdf');
  assert.ok(safePdfName('x'.repeat(400)).length <= 124);
});
