// Settings → AI Routing: reading and writing users/{uid}/preferences/aiRouting, and keeping the app's lists in step
// with the Cloud Functions (apps/web/functions/src/model.ts, aiRoutingPrefs.ts) and firestore.rules.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  AI_FEATURES,
  GEMINI_MODELS,
  LOCAL_MODEL_PRESETS,
  AI_ROUTING_SETTINGS_EMAIL,
  aiRoutingDocument,
  baseUrlProblem,
  canConfigureAiRouting,
  defaultAiRouting,
  formatMs,
  localModelChoices,
  localTimeoutFor,
  parseAiRouting,
  withFeature,
} from '../../src/cloud/aiRoutingModel.ts';

const root = new URL('../../', import.meta.url);
const read = (p: string) => readFileSync(new URL(p, root), 'utf8');
const ids = AI_FEATURES.map((f) => f.id);

test('nothing saved: every feature on Gemini, automatic model, fallback on, low effort, 45 s', () => {
  const d = parseAiRouting(undefined);
  assert.deepEqual(d, defaultAiRouting());
  assert.deepEqual(ids, ['designGenerate', 'summarizeNotes', 'leadRead', 'leadDraft', 'leadReplyDraft']);
  for (const id of ids) {
    assert.equal(d.features[id].route, 'gemini');
    assert.equal(d.features[id].geminiModel, 'auto');
  }
  assert.equal(d.fallbackToGemini, true);
  assert.equal(d.localReasoningEffort, 'low');
  assert.equal(d.localTimeoutMs, 45_000);
});

test('bad stored values fall back one field at a time', () => {
  const p = parseAiRouting({
    fallbackToGemini: false,
    localTimeoutMs: 1,
    localReasoningEffort: 'xhigh',
    modified: 42,
    features: {
      designGenerate: { route: 'local', geminiModel: 'gpt-5', localModel: 'muse-glimmer-1.5' },
      leadRead: { route: 'nowhere', localModel: 'has space' },
      junk: { route: 'local' },
    },
  });
  assert.equal(p.fallbackToGemini, false);
  assert.equal(p.localTimeoutMs, 5_000);
  assert.equal(p.localReasoningEffort, 'low');
  assert.equal(p.modified, 42);
  assert.deepEqual(p.features.designGenerate, { route: 'local', geminiModel: 'auto', localModel: 'muse-glimmer-1.5' });
  assert.deepEqual(p.features.leadRead, { route: 'gemini', geminiModel: 'auto', localModel: 'fast' });
  assert.equal((p.features as Record<string, unknown>).junk, undefined);
  assert.equal(parseAiRouting({ localTimeoutMs: 1e9 }).localTimeoutMs, 120_000);
});

test('the written document has exactly the rule fields and a newer modified', () => {
  const p = withFeature(defaultAiRouting(), 'summarizeNotes', { route: 'local', localModel: 'fast' });
  const doc = aiRoutingDocument({ ...p, extra: 'x' } as never, 5_000_000_000_000, 1);
  assert.deepEqual(Object.keys(doc).sort(), ['fallbackToGemini', 'features', 'localReasoningEffort', 'localTimeoutMs', 'modified', 'schemaVersion']);
  assert.deepEqual(Object.keys(doc.features).sort(), [...ids].sort());
  for (const id of ids) assert.deepEqual(Object.keys(doc.features[id]).sort(), ['geminiModel', 'localModel', 'route']);
  assert.equal(doc.modified, 5_000_000_000_001);
  assert.equal(doc.features.summarizeNotes.route, 'local');
  assert.equal(aiRoutingDocument(p, 10, 1_700_000_000_000).modified, 1_700_000_000_000);
  assert.ok(Number.isInteger(doc.localTimeoutMs));
});

test('withFeature changes one row only', () => {
  const d = defaultAiRouting();
  const next = withFeature(d, 'leadDraft', { route: 'local' });
  assert.equal(next.features.leadDraft.route, 'local');
  assert.equal(next.features.leadDraft.localModel, 'big');
  assert.equal(d.features.leadDraft.route, 'gemini');
  assert.equal(next.features.designGenerate, d.features.designGenerate);
});

test('base URL hints: https on a public host', () => {
  assert.equal(baseUrlProblem('https://llm.example.com/v1'), null);
  assert.equal(baseUrlProblem('https://studio.tail1234.ts.net/v1'), null);
  for (const bad of ['', 'llm.example.com', 'http://llm.example.com/v1', 'https://localhost:4000/v1', 'https://mac-studio.local/v1', 'https://192.168.1.10/v1',
    'https://10.0.0.2/v1', 'https://169.254.169.254', 'https://metadata.google.internal', 'https://mac-studio/v1', 'https://k:s@llm.example.com', 'https://llm.example.com/v1?x=1']) {
    assert.ok(baseUrlProblem(bad), bad);
  }
});

test('local model choices: the endpoint’s list when known, else presets, always with the current pick', () => {
  assert.deepEqual(localModelChoices([], 'big'), LOCAL_MODEL_PRESETS);
  assert.deepEqual(localModelChoices(['a', 'b'], 'a'), ['a', 'b']);
  assert.deepEqual(localModelChoices(['a', 'b'], 'custom'), ['custom', 'a', 'b']);
  assert.deepEqual(LOCAL_MODEL_PRESETS, ['big', 'muse-glimmer-1.5', 'qwen3.8-27b', 'fast']);
});

test('timeouts shown match the server: proposals the full setting, short jobs 25/45 of it', () => {
  assert.equal(localTimeoutFor('designGenerate', 45_000), 45_000);
  assert.equal(localTimeoutFor('summarizeNotes', 45_000), 25_000);
  assert.equal(localTimeoutFor('leadDraft', 120_000), 90_000);
  assert.equal(localTimeoutFor('leadRead', 120_000), 60_000);
  assert.equal(formatMs(640), '640 ms');
  assert.equal(formatMs(1834), '1.8 s');
  assert.equal(formatMs(45_000), '45 s');
  assert.equal(formatMs(null), '–');
});

test('AI routing Settings is limited to one account, case-insensitively', () => {
  assert.equal(AI_ROUTING_SETTINGS_EMAIL, 'brett.carrick@gmail.com');
  assert.equal(canConfigureAiRouting('brett.carrick@gmail.com'), true);
  assert.equal(canConfigureAiRouting('Brett.Carrick@Gmail.com'), true);
  assert.equal(canConfigureAiRouting('  brett.carrick@gmail.com  '), true);
  assert.equal(canConfigureAiRouting('armstrongpropertycareco@gmail.com'), false);
  assert.equal(canConfigureAiRouting('dan@example.com'), false);
  assert.equal(canConfigureAiRouting(''), false);
  assert.equal(canConfigureAiRouting(null), false);
  assert.equal(canConfigureAiRouting(undefined), false);
});

test('in step with the Cloud Functions and firestore.rules', () => {
  const model = read('../../apps/web/functions/src/model.ts');
  const server = [...(/DESIGN_MODELS = \[([^\]]*)\]/.exec(model)?.[1] ?? '').matchAll(/'(gemini-[^']+)'/g)].map((m) => m[1]);
  assert.deepEqual(GEMINI_MODELS, server);
  const features = [...(/AI_FEATURES = \[([^\]]*)\]/.exec(model)?.[1] ?? '').matchAll(/'([^']+)'/g)].map((m) => m[1]);
  assert.deepEqual(ids, features);
  const prefs = read('../../apps/web/functions/src/aiRoutingPrefs.ts');
  assert.match(prefs, /LOCAL_MODEL_PRESETS = \['big', 'muse-glimmer-1\.5', 'qwen3\.8-27b', 'fast'\]/);
  assert.match(prefs, /AI_ROUTING_SETTINGS_EMAIL = 'brett\.carrick@gmail\.com'/);
  for (const [f, cap] of [['designGenerate', '120_000'], ['summarizeNotes', '60_000'], ['leadRead', '60_000'], ['leadDraft', '90_000'], ['leadReplyDraft', '60_000']]) {
    assert.match(prefs, new RegExp(`${f}: ${cap},`), `${f} cap`);
  }
  const rules = read('../../apps/web/firestore.rules');
  for (const id of ids) assert.ok(rules.includes(`'${id}'`), id);
});
