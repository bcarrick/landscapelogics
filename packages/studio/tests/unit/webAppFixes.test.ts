// Fixes from the Dec 2026 web app test pass: copies start a fresh pipeline, quote numbers carry the Landscape
// Logics prefix, settings follow the account, and project media has a safe cloud path and round-trips its details.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { copiedProjectCrm, defaultProjectCrm, generateQuoteNumber } from '../../src/crm/types';
import {
  applySyncedConfig,
  parseAccountSettings,
  settingsFingerprint,
  settingsForCloud,
  LOGO_LIMIT,
} from '../../src/cloud/accountSettingsModel';
import { mediaFromMetadata, mediaMetadata, mediaPath } from '../../src/cloud/mediaSync';

test('quote numbers use the Landscape Logics prefix', () => {
  assert.match(generateQuoteNumber('prj_abc'), /^LL-\d{4}-\d{5}$/);
  assert.equal(generateQuoteNumber('prj_abc'), generateQuoteNumber('prj_abc'));
});

test('a copied project starts over in the pipeline with its own quote', () => {
  const src = {
    ...defaultProjectCrm('prj_src'),
    status: 'proposal-sent',
    clientName: 'Ada',
    followUpDate: '2026-12-20',
    followUpNote: 'Call back',
    activities: [{ id: 'a1', t: 1, kind: 'note', text: 'Sent' }],
  } as any;
  const copy = copiedProjectCrm(src, 'prj_copy');
  assert.equal(copy.status, 'designing');
  assert.equal(copy.clientName, 'Ada');
  assert.notEqual(copy.quoteNumber, src.quoteNumber);
  assert.deepEqual(copy.activities, []);
  assert.equal(copy.followUpDate, undefined);
  assert.equal(copy.followUpNote, undefined);
  assert.equal(copiedProjectCrm({ ...src, status: 'site-visit' }, 'prj_copy').status, 'site-visit');
});

test('account settings keep only the synced keys and drop an oversize logo', () => {
  const config = { units: 'metric', company: 'Acme', theme: 'dark', logo: 'x'.repeat(LOGO_LIMIT + 1) } as any;
  const s = settingsForCloud(config, [], 5);
  assert.deepEqual(s.config, { units: 'metric', company: 'Acme' });
  assert.equal(s.modified, 5);
  assert.deepEqual(s.templates, []);
  const parsed = parseAccountSettings({ ...s, config: { ...s.config, theme: 'light' } });
  assert.deepEqual(parsed?.config, { units: 'metric', company: 'Acme' });
  assert.equal(parseAccountSettings({ schemaVersion: 2, modified: 1, config: {} }), null);
  assert.equal(applySyncedConfig({ theme: 'dark', units: 'imperial' } as any, { units: 'metric' } as any).theme, 'dark');
  assert.notEqual(settingsFingerprint(config, []), settingsFingerprint({ ...config, company: 'B' }, []));
});

test('project media paths are safe and its details round-trip through file metadata', () => {
  assert.equal(mediaPath('u1', 'prj_1', 'md_1'), 'users/u1/media/prj_1/md_1');
  assert.throws(() => mediaPath('u1', '../x', 'md_1'));
  const blob = new Blob([new Uint8Array([1])], { type: 'image/png' });
  const item = { id: 'md_1', projectId: 'prj_1', kind: 'photo' as const, name: 'Render.png', created: 42, blob, width: 10, height: 20 };
  const back = mediaFromMetadata('prj_1', 'md_1', mediaMetadata(item), blob);
  assert.deepEqual({ ...back, blob: undefined }, { ...item, blob: undefined });
  assert.equal(mediaFromMetadata('prj_1', 'md_1', { kind: 'script' }, blob), null);
});
