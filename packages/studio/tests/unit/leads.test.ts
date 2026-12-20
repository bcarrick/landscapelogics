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
  unreadLeadCount,
  leadIsUnread,
  parseLeadDoc,
  phoneKey,
  sortLeads,
  type Lead,
  costRangeText,
  conceptPlan,
  leadFiles,
  replyMailto,
} from '../../src/cloud/leadModel';
import { DEFAULT_PRICES as SERVER_PRICES } from '../../../../apps/web/functions/src/leadDraft';
import { DEFAULT_PRICES, cleanPrices, setAccountPrices, unitPriceFor } from '../../src/data/smartData';
import { applyCaptureHandoff, leadHandoff } from '../../src/app/captureHandoff';
import { readOptionSets } from '../../src/crm/aiHistory';
import { newProject } from '../../src/model/defaults';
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
  assert.equal(unreadLeadCount([a, b, c, lead({ seenAt: 1700000000000 }, 'd')]), 2, 'new and never looked at');
  assert.equal(leadIsUnread(lead({ seenAt: 1700000000000 })), false);
  assert.equal(leadIsUnread(b), false, 'a decided lead isn’t unread');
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

const draft = {
  status: 'done', style: 'ideas', brief: 'A patio and beds.', model: 'gemini-3.1-flash-lite', ownPrices: true,
  look: { lat: 43.2, lon: -77.4, label: '12 MAPLE CT', aerialPath: 'users/u1/leads/lead-1/aerial.jpg', streetPath: 'users/u1/leads/lead-1/street.jpg' },
  options: [
    { tier: 'good', name: 'Patio Start', summary: 'Basic.', scope: ['300 sq ft paver patio'], budget: 12000, low: 10000, high: 14500 },
    { tier: 'better', name: 'Patio and Beds', summary: 'More.', scope: ['400 sq ft paver patio', 'two 20 ft beds'], budget: 22000, low: 18500, high: 26500 },
    { tier: 'best', name: 'Full Retreat', summary: 'All in.', scope: ['600 sq ft stone patio'], budget: 40000, low: 34000, high: 48000 },
  ],
};

test('the server prices the lead concepts with the same list as the app', () => {
  const app = Object.values(DEFAULT_PRICES).filter((d) => d.key !== 'object:allowance');
  assert.deepEqual(SERVER_PRICES, app.map(({ key, label, unit, price }) => ({ key, label, unit, price })));
});

test("the account price list sits between a design's prices and the defaults", () => {
  assert.deepEqual(cleanPrices({ 'hardscape:pavers': 24, 'object:allowance': 9, 'made:up': 1, 'plant:tree': -5 }), { 'hardscape:pavers': 24 });
  setAccountPrices({ 'hardscape:pavers': 24 });
  try {
    assert.equal(unitPriceFor({}, 'hardscape:pavers'), 24);
    assert.equal(unitPriceFor({ 'hardscape:pavers': 30 }, 'hardscape:pavers'), 30);
    assert.equal(unitPriceFor({}, 'hardscape:concrete'), 10);
  } finally {
    setAccountPrices({});
  }
  assert.equal(unitPriceFor({}, 'hardscape:pavers'), 22);
});

test('drafts parse into concepts with ranges, files and a Design with AI plan', () => {
  const l = lead({ draft, replyDraft: { text: 'Hi Juniper, thanks for reaching out.' } });
  assert.equal(l.draft?.status, 'done');
  assert.equal(l.draft?.options.length, 3);
  assert.equal(costRangeText(l.draft!.options[1]), '$18.5k to $26.5k');
  assert.equal(costRangeText({ low: 0, high: 0, budget: 900 }), 'about $900');
  assert.deepEqual(leadFiles('u1', l), ['users/u1/leads/lead-1/photo-1.jpg', 'users/u1/leads/lead-1/aerial.jpg', 'users/u1/leads/lead-1/street.jpg']);
  assert.deepEqual(leadFiles('u2', l), []);
  const plan = conceptPlan(l);
  assert.equal(plan?.options[2].name, 'Full Retreat');
  assert.equal(conceptPlan(lead({ draft: { ...draft, status: 'pending' } })), null);
  assert.equal(l.replyDraft, 'Hi Juniper, thanks for reaching out.');
  assert.match(replyMailto(l, 'Hi there'), /^mailto:Juniper%40Example\.com\?subject=Your%20estimate%20request%3A%20Landscaping%20%26%20design&body=Hi%20there$/);
});

test("a captured lead design is the client's, at the Lead stage, with the concepts ready to build", () => {
  const l = lead({ draft, status: 'accepted', clientId: 'cli_1' });
  const h = leadHandoff(l, { id: 'cli_1', name: 'Juniper Lane' });
  assert.equal(h.address, '12 Maple Ct');
  const captured = newProject('12 Maple Ct');
  const out = applyCaptureHandoff(captured, h, 1_766_100_000_000);
  assert.equal(out.info.client, 'Juniper Lane');
  assert.equal(out.crm?.status, 'lead');
  assert.equal(out.crm?.clientId, 'cli_1');
  assert.equal(out.crm?.leadSource, 'Website');
  const sets = readOptionSets(out.crm);
  assert.equal(sets.length, 1);
  assert.deepEqual(sets[0].options.map((o) => o.name), ['Patio Start', 'Patio and Beds', 'Full Retreat']);
  assert.equal(sets[0].style, 'ideas');
  assert.match(sets[0].input, /In their words:/);
  assert.match(out.crm?.activities?.[0].text ?? '', /Lead from the Armstrong Property Care form/);
  assert.equal(captured.crm?.clientId, undefined, 'the captured design itself is left as it was');
  const noConcepts = applyCaptureHandoff(captured, leadHandoff(lead({ status: 'accepted' }), { id: 'cli_1', name: 'Juniper Lane' }));
  assert.equal(readOptionSets(noConcepts.crm).length, 0);
});

test('the inbox shows concepts, the quick look and a reply that is never sent', () => {
  const html = render({
    state: { status: 'ready', items: [lead({ draft, replyDraft: { text: 'Hi Juniper' } })], skipped: 0, offline: false },
    onRedraft: () => {}, onDraftReply: () => {}, onCopy: () => {},
  });
  assert.match(html, /Draft, not reviewed/);
  assert.match(html, /Patio and Beds/);
  assert.match(html, /\$18\.5k to \$26\.5k/);
  assert.match(html, /From above/);
  assert.match(html, /priced from your price list/);
  assert.match(html, /Draft as one plan at three sizes/);
  assert.match(html, /Not sent/);
  assert.match(html, /Open in my email/);
  assert.match(html, /never sends it/);
  const accepted = render({
    state: { status: 'ready', items: [lead({ draft, status: 'accepted' })], skipped: 0, offline: false },
    captureOn: true, onCapture: () => {},
  });
  assert.match(accepted, /No new leads/);
});

test('an unread lead shows a blue dot and a blue count on the New tab', () => {
  const html = render({ state: { status: 'ready', items: [lead({}, 'u'), lead({ seenAt: 1700000000000 }, 's')], skipped: 0, offline: false } });
  assert.equal((html.match(/class="unread-dot"/g) ?? []).length, 1);
  assert.match(html, /data-lead="u"/);
  assert.match(html, /leads-tab-count unread/);
});
