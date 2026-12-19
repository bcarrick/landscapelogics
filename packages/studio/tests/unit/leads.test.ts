// Website leads inbox: document parsing, ordering, client matching, what Accept saves, and the inbox's states.
// Run: npm test. Everything here is fictional: "Juniper Lane" and "Maple Court" don't exist.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createElement } from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import type { ClientRecord } from '../../src/crm/types';
import {
  clientFromLead,
  expiredLeads,
  leadAddress,
  leadRequirements,
  matchClient,
  newLeadCount,
  parseLeadDoc,
  phoneKey,
  sortLeads,
  type Lead,
} from '../../src/cloud/leadModel';
import { LeadsView, type LeadsViewProps } from '../../src/ui/LeadsView';

const doc = (over: Record<string, unknown> = {}) => ({
  schemaVersion: 1, status: 'new', source: 'Website form', site: 'Armstrong Property Care',
  receivedAt: { seconds: 1_766_000_000, nanoseconds: 0 }, name: 'TEST Juniper Lane', phone: '(585) 555-0101',
  email: 'Juniper@Example.com', address: '', service: 'Landscaping & design', message: 'TEST: a stone patio at 12 Maple Ct.',
  photosAttached: 1, photos: [{ path: 'users/u1/leads/lead-1/photo-1.jpg', contentType: 'image/jpeg', bytes: 1200 }], photoError: false,
  ai: {
    status: 'done', isLead: true, leadReason: 'Asks for a patio', summary: 'Wants a stone patio.', requestedWork: ['Stone patio'],
    addressFromMessage: '12 Maple Ct', budget: '', timeline: 'Spring', requirements: 'A stone patio off the back door.',
    photos: [{ index: 0, kind: 'inspiration', description: 'Flagstone patio with low walls' }], openQuestions: ['Budget?'],
  },
  ...over,
});
const lead = (over: Record<string, unknown> = {}, id = 'lead-1') => parseLeadDoc(id, doc(over)) as Lead;
const client = (over: Partial<ClientRecord> = {}): ClientRecord => ({
  id: 'cli_1', name: 'Juniper Lane', phone: '585.555.0101', email: '', address: '', leadSource: 'Referral', budgetRange: '',
  notes: 'Met at the fair.', requirements: 'Front beds.', created: 1, modified: 1, ...over,
});

test('lead documents parse, and unknown or empty ones are skipped', () => {
  const l = lead();
  assert.equal(l.receivedAt, 1_766_000_000_000);
  assert.equal(l.ai.status, 'done');
  assert.equal(l.photos.length, 1);
  assert.equal(parseLeadDoc('x', { ...doc(), schemaVersion: 2 }), null);
  assert.equal(parseLeadDoc('x', { ...doc(), name: '', email: '' }), null);
  assert.equal(parseLeadDoc('x', undefined), null);
  assert.equal(lead({ ai: { status: 'pending' } }).ai.status, 'pending');
  assert.equal(lead({ status: 'weird' }).status, 'new');
});

test('ordering, counts and 30-day cleanup', () => {
  const a = lead({ receivedAt: { seconds: 10 } }, 'a');
  const b = lead({ receivedAt: { seconds: 20 }, status: 'accepted' }, 'b');
  const c = lead({ receivedAt: null }, 'c');
  assert.deepEqual(sortLeads([a, b, c]).map((l) => l.id), ['c', 'b', 'a']);
  assert.equal(newLeadCount([a, b, c]), 2);
  const now = 100 * 86_400_000;
  const old = lead({ status: 'rejected', decidedAt: now - 31 * 86_400_000 }, 'old');
  const recent = lead({ status: 'rejected', decidedAt: now - 2 * 86_400_000 }, 'recent');
  assert.deepEqual(expiredLeads([old, recent, a], now).map((l) => l.id), ['old']);
});

test('address comes from the form, else from the message when AI found one', () => {
  assert.deepEqual(leadAddress(lead()), { address: '12 Maple Ct', fromMessage: true });
  assert.deepEqual(leadAddress(lead({ address: '9 Juniper Rd' })), { address: '9 Juniper Rd', fromMessage: false });
  assert.deepEqual(leadAddress(lead({ ai: { status: 'pending' } })), { address: '', fromMessage: false });
});

test('clients match by email, then phone, never by name', () => {
  assert.equal(phoneKey('+1 (585) 555-0101'), '5855550101');
  assert.equal(matchClient(lead(), [client({ email: 'juniper@example.com', phone: '' })])?.id, 'cli_1');
  assert.equal(matchClient(lead(), [client()])?.id, 'cli_1');
  assert.equal(matchClient(lead(), [client({ phone: '585-555-9999' })]), null);
  assert.equal(matchClient({ email: '', phone: '12' }, [client({ phone: '12' })]), null);
});

test('accepting makes a client with requirements, or adds to the matched one', () => {
  const l = lead();
  const req = leadRequirements(l);
  assert.match(req, /Website request, .* \(Landscaping & design\)/);
  assert.match(req, /A stone patio off the back door\./);
  assert.match(req, /Flagstone patio with low walls/);
  assert.match(req, /In their words:\nTEST: a stone patio/);
  const fresh = clientFromLead(l, null);
  assert.equal(fresh.name, 'TEST Juniper Lane');
  assert.equal(fresh.leadSource, 'Website');
  assert.equal(fresh.address, '12 Maple Ct');
  assert.equal(fresh.requirements, req);
  assert.match(fresh.notes ?? '', /From Armstrong Property Care on .*1 photo sent/);
  const merged = clientFromLead(l, client());
  assert.equal(merged.id, 'cli_1');
  assert.equal(merged.name, 'Juniper Lane');
  assert.equal(merged.phone, '585.555.0101');
  assert.equal(merged.email, 'Juniper@Example.com');
  assert.ok(merged.requirements?.startsWith('Front beds.\n\nWebsite request'));
  assert.ok(merged.notes?.startsWith('Met at the fair.\n\nFrom'));
});

const props = (over: Partial<LeadsViewProps> = {}): LeadsViewProps => ({
  state: { status: 'ready', items: [lead()], skipped: 0, offline: false }, clients: [], query: '', busy: {}, errors: {}, photoUrls: {},
  onAccept: () => {}, onDecide: () => {}, onDelete: () => {}, onOpenClients: () => {}, ...over,
});
const render = (over: Partial<LeadsViewProps> = {}) => renderToStaticMarkup(createElement(LeadsView, props(over)));

test('the inbox shows a new lead with what AI read', () => {
  const html = render();
  assert.match(html, /TEST Juniper Lane/);
  assert.match(html, /Wants a stone patio\./);
  assert.match(html, /12 Maple Ct \(from the message\)/);
  assert.match(html, /Inspiration/);
  assert.match(html, />.*Accept</);
  assert.match(html, /Not a lead/);
});

test('the inbox offers to add to a matching client, and shows its other states', () => {
  assert.match(render({ clients: [client()] }), /Add to Juniper Lane/);
  assert.match(render({ state: { status: 'ready', items: [lead({ ai: { status: 'pending' } })], skipped: 0, offline: false } }), /AI is reading/);
  assert.match(render({ state: { status: 'ready', items: [lead({ ai: { status: 'done', isLead: false, leadReason: 'Sales pitch' } })], skipped: 0, offline: false } }), /may not be a real lead: Sales pitch/);
  assert.match(render({ state: { status: 'ready', items: [], skipped: 0, offline: false } }), /No leads yet/);
  assert.match(render({ state: { status: 'signed-out' } }), /Sign in to see leads/);
  assert.match(render({ state: { status: 'ready', items: [lead({ status: 'accepted' })], skipped: 0, offline: false } }), /No new leads/);
});
