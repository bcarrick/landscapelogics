// What the Assistants menu says about a Claude/ChatGPT/Gemini connection in each state.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { describeAssistant, NOT_FOUND_AFTER_MS, ERROR_VISIBLE_MS, type AssistantStatusInput } from '../../src/agent/assistantStatus';

const NOW = 1_000_000;
const ctx = { now: NOW, host: 'web' as const };
const base: AssistantStatusInput = { enabled: true, status: 'connected', port: 7520, lastTool: null, lastAt: null, calls: 0, error: null };

test('off, looking, and not found after a while with a fix', () => {
  assert.equal(describeAssistant({ ...base, enabled: false, status: 'off' }, 'Claude', ctx).tone, 'off');
  const looking = describeAssistant({ ...base, status: 'waiting', searchingSince: NOW - 2000 }, 'Claude', ctx);
  assert.equal(looking.tone, 'searching');
  const missing = describeAssistant({ ...base, status: 'waiting', searchingSince: NOW - NOT_FOUND_AFTER_MS - 1 }, 'Claude', ctx);
  assert.equal(missing.tone, 'error');
  assert.match(missing.title, /not found/);
  assert.match(missing.fix ?? '', /Claude Desktop/);
});

test('a hosted https page is told to use the cloud relay', () => {
  const d = describeAssistant({ ...base, status: 'waiting', searchingSince: NOW - 60000, transport: 'relay' }, 'Claude', { ...ctx, hostedPage: true });
  assert.match(d.fix ?? '', /cloud relay/);
  assert.match(d.detail, /cloud relay/);
  assert.doesNotMatch(d.fix ?? '', /localhost:7520/);
});

test('connected names the assistant app and the last action', () => {
  const d = describeAssistant({ ...base, lastTool: 'place_plants', lastAt: NOW - 20000, connector: { mcpClient: 'Claude Desktop 1.2' } }, 'Claude', ctx);
  assert.equal(d.tone, 'ok');
  assert.match(d.title, /Claude Desktop 1\.2/);
  assert.match(d.detail, /placing plants, 20 s ago/);
});

test('working shows the tool and how long it has run', () => {
  const d = describeAssistant({ ...base, busy: { tool: 'render_3d', since: NOW - 50000 } }, 'Claude', ctx);
  assert.equal(d.tone, 'busy');
  assert.match(d.title, /rendering 3D/);
  assert.match(d.detail, /50 s/);
});

test('a failed action stays visible for a while, then clears', () => {
  const failed = { ...base, lastError: { tool: 'add_object', message: 'Unknown material "foo"', at: NOW - 1000 } };
  const d = describeAssistant(failed, 'Claude', ctx);
  assert.equal(d.tone, 'error');
  assert.match(d.detail, /Adding an element: Unknown material/);
  assert.equal(describeAssistant(failed, 'Claude', { ...ctx, now: NOW + ERROR_VISIBLE_MS }).tone, 'ok');
});

test('a dropped connection says why', () => {
  const d = describeAssistant({ ...base, status: 'waiting', error: 'Claude closed its Landscape Logics connector.' }, 'Claude', ctx);
  assert.equal(d.title, 'Claude disconnected');
  assert.match(d.detail, /closed/);
});

test('a window that another window took over says so and offers Retry now, not "keeps trying"', () => {
  const d = describeAssistant(
    { ...base, status: 'waiting', takenOver: true, error: 'Another Landscape Logics window or tab took over Claude. Press Retry now to use Claude here instead.' },
    'Claude',
    ctx,
  );
  assert.equal(d.title, 'Claude is in another window');
  assert.match(d.fix ?? '', /Retry now/);
  assert.doesNotMatch(d.fix ?? '', /keeps trying/);
});
