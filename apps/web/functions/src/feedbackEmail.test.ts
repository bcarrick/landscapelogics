import { test } from 'node:test';
import assert from 'node:assert/strict';
import { buildFeedbackEmail, createSender, escapeHtml, feedbackEmailOn, parseFeedback, parseFrom, parseProvider } from './feedbackEmail.js';

const share = { clientName: 'Dana Ruiz', title: 'Landscape design for Dana Ruiz', options: [{ id: 'p1', label: 'Better (Option B)' }] };
const links = { proposal: 'https://app.landscapelogics.com/p/abc', app: 'https://app.landscapelogics.com' };

test('the switch is on unless it was turned off', () => {
  assert.equal(feedbackEmailOn(undefined), true);
  assert.equal(feedbackEmailOn({}), true);
  assert.equal(feedbackEmailOn({ feedbackEmail: true }), true);
  assert.equal(feedbackEmailOn({ feedbackEmail: false }), false);
});

test('parseFeedback keeps comments with text and favorites', () => {
  assert.equal(parseFeedback({ kind: 'comment', optionId: '', name: '', text: '  ' }), null);
  assert.equal(parseFeedback({ kind: 'other' }), null);
  assert.equal(parseFeedback(null), null);
  assert.deepEqual(parseFeedback({ kind: 'favorite', optionId: 'p1', name: 'Dana', text: '' }), { kind: 'favorite', optionId: 'p1', name: 'Dana', text: '' });
});

test('a comment email names the client and option and quotes the comment, escaped in HTML', () => {
  const m = buildFeedbackEmail('d@example.com', share, { kind: 'comment', optionId: 'p1', name: 'Dana', text: 'Love it <b>but</b>\nmore trees?' }, links);
  assert.equal(m.to, 'd@example.com');
  assert.equal(m.subject, 'Dana left a comment on Dana Ruiz’s proposal');
  assert.match(m.text, /about Better \(Option B\)/);
  assert.match(m.text, /> Love it <b>but<\/b>\n> more trees\?/);
  assert.match(m.text, /See the proposal: https:\/\/app\.landscapelogics\.com\/p\/abc/);
  assert.ok(m.html.includes('Love it &lt;b&gt;but&lt;/b&gt;'));
  assert.ok(!m.html.includes('<b>but</b>'));
});

test('parseFeedback keeps approvals only with an option and a name', () => {
  assert.deepEqual(parseFeedback({ kind: 'approve', optionId: 'p1', name: 'Dana Ruiz', text: '' }), { kind: 'approve', optionId: 'p1', name: 'Dana Ruiz', text: '' });
  assert.equal(parseFeedback({ kind: 'approve', optionId: '', name: 'Dana', text: '' }), null);
  assert.equal(parseFeedback({ kind: 'approve', optionId: 'p1', name: '  ', text: '' }), null);
});

test('an approval email says who approved which option, with their note', () => {
  const m = buildFeedbackEmail('d@example.com', share, { kind: 'approve', optionId: 'p1', name: 'Dana Ruiz', text: 'Start in April' }, links);
  assert.equal(m.subject, 'Dana Ruiz approved Better (Option B) on Dana Ruiz’s proposal');
  assert.match(m.text, /Dana Ruiz approved Better \(Option B\) on the proposal for Dana Ruiz and would like to go ahead\./);
  assert.match(m.text, /> Start in April/);
});

test('a favorite email says which option they picked', () => {
  const m = buildFeedbackEmail('d@example.com', share, { kind: 'favorite', optionId: 'p1', name: '', text: '' }, links);
  assert.equal(m.subject, 'Your client picked Better (Option B) on Dana Ruiz’s proposal');
});

test('the subject has no line breaks from a homeowner name', () => {
  const m = buildFeedbackEmail('d@example.com', share, { kind: 'comment', optionId: '', name: 'Eve\r\nBcc: x@y.z', text: 'hi' }, links);
  assert.ok(!/[\r\n]/.test(m.subject));
});

test('escapeHtml', () => assert.equal(escapeHtml(`<a href="x">'&'</a>`), '&lt;a href=&quot;x&quot;&gt;&#39;&amp;&#39;&lt;/a&gt;'));

test('parseProvider and parseFrom', () => {
  assert.equal(parseProvider(' Resend '), 'resend');
  assert.equal(parseProvider('mailchimp'), null);
  assert.deepEqual(parseFrom('Landscape Logics <n@landscapelogics.com>'), { email: 'n@landscapelogics.com', name: 'Landscape Logics' });
  assert.deepEqual(parseFrom('n@landscapelogics.com'), { email: 'n@landscapelogics.com' });
});

test('a sender posts to its provider and keeps the key out of errors', async () => {
  const calls: { url: string; headers: Record<string, string>; body: string }[] = [];
  const ok = async (url: string, init: { headers: Record<string, string>; body: string }) => {
    calls.push({ url, headers: init.headers, body: init.body });
    return { ok: true, status: 200, text: async () => '' };
  };
  const m = { to: 'd@example.com', subject: 's', text: 't', html: 'h' };
  await createSender('resend', 'KEY123', 'LL <n@landscapelogics.com>', ok).send(m);
  assert.equal(calls[0].url, 'https://api.resend.com/emails');
  assert.equal(calls[0].headers.Authorization, 'Bearer KEY123');
  assert.deepEqual(JSON.parse(calls[0].body).to, ['d@example.com']);
  await createSender('postmark', 'KEY123', 'n@landscapelogics.com', ok).send(m);
  assert.equal(calls[1].headers['X-Postmark-Server-Token'], 'KEY123');
  await createSender('sendgrid', 'KEY123', 'n@landscapelogics.com', ok).send(m);
  assert.deepEqual(JSON.parse(calls[2].body).personalizations, [{ to: [{ email: 'd@example.com' }] }]);

  const bad = async () => ({ ok: false, status: 401, text: async () => 'bad key KEY123' });
  await assert.rejects(createSender('resend', 'KEY123', 'n@landscapelogics.com', bad).send(m), (e: Error) => !e.message.includes('KEY123') && e.message.includes('401'));
});
