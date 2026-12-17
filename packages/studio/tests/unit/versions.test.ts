// Saved design versions (src/cloud/versionsModel.ts): Storage paths, the Firestore record, reading it back, titles,
// and what a restore keeps from the current design.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  MAX_VERSION_BYTES,
  VERSION_REASONS,
  newDesignVersion,
  newVersionId,
  parseDesignVersion,
  restoredProject,
  sortVersions,
  versionPath,
  versionTitle,
} from '../../src/cloud/versionsModel';
import { newProject } from '../../src/model/defaults';
import type { Project } from '../../src/model/types';

const SAFE = /^[A-Za-z0-9._-]{1,200}$/;

function design(over: Partial<Project> = {}): Project {
  return { ...newProject(), ...over } as Project;
}

test('version paths are per user and design, and refuse unsafe ids', () => {
  assert.equal(versionPath('u1', 'design-1', 'ver_1'), 'users/u1/versions/design-1/ver_1');
  assert.throws(() => versionPath('u1', '..', 'ver_1'));
  assert.throws(() => versionPath('u1', 'design-1', 'a/b'));
  assert.throws(() => versionPath('u/1', 'design-1', 'ver_1'));
  assert.equal(MAX_VERSION_BYTES, 50 * 1024 * 1024);
});

test('new version ids are path-safe and differ', () => {
  const a = newVersionId(1_700_000_000_000, () => 0.1);
  const b = newVersionId(1_700_000_000_000, () => 0.2);
  assert.match(a, SAFE);
  assert.ok(a.startsWith('ver_'));
  assert.notEqual(a, b);
});

test('a new record takes the design name, client, quote number and object count', () => {
  const p = design({ id: 'design-1', name: 'Smith backyard', modified: 5000 });
  p.objects = [{ id: 'a' }, { id: 'b' }] as unknown as Project['objects'];
  p.info = { ...p.info, client: 'Jane Smith' };
  p.crm = { status: 'designing', clientId: 'cli_1', quoteNumber: ' LL-2026-12345 ' };
  const v = newDesignVersion({ id: 'ver_1', project: p, reason: 'proposal', label: '  ', bytes: 1234.4, now: 9000 });
  assert.deepEqual(v, {
    schemaVersion: 1,
    id: 'ver_1',
    projectId: 'design-1',
    projectName: 'Smith backyard',
    clientId: 'cli_1',
    client: 'Jane Smith',
    reason: 'proposal',
    label: '',
    quoteNumber: 'LL-2026-12345',
    objects: 2,
    bytes: 1234,
    modified: 5000,
    createdAt: 9000,
  });
  const unsafeClient = newDesignVersion({ id: 'ver_2', project: { ...p, crm: { status: 'designing', clientId: '../x' } }, reason: 'manual', label: 'x'.repeat(300), bytes: 1 });
  assert.equal(unsafeClient.clientId, '');
  assert.equal(unsafeClient.label.length, 200);
});

test('records read back are checked', () => {
  const v = newDesignVersion({ id: 'ver_1', project: design({ id: 'design-1' }), reason: 'share', bytes: 10, now: 1 });
  assert.deepEqual(parseDesignVersion('ver_1', { ...v }), v);
  assert.equal(parseDesignVersion('ver_1', { ...v, schemaVersion: 2 }), null);
  assert.equal(parseDesignVersion('ver_1', { ...v, reason: 'other' }), null);
  assert.equal(parseDesignVersion('ver_1', { ...v, projectId: '../x' }), null);
  assert.equal(parseDesignVersion('bad id', v), null);
  assert.equal(parseDesignVersion('ver_1', { ...v, createdAt: -1 }), null);
  assert.equal(parseDesignVersion('ver_1', null), null);
  assert.deepEqual([...VERSION_REASONS], ['manual', 'proposal', 'share', 'restore', 'conflict', 'change']);
});

test('versions sort newest first and have readable titles', () => {
  const mk = (id: string, createdAt: number) => newDesignVersion({ id, project: design({ id: 'd' }), reason: 'manual', bytes: 1, now: createdAt });
  assert.deepEqual(sortVersions([mk('a', 1), mk('b', 3), mk('c', 2)]).map((v) => v.id), ['b', 'c', 'a']);
  assert.equal(versionTitle({ reason: 'manual', label: 'Shown Tuesday', quoteNumber: '' }), 'Shown Tuesday');
  assert.equal(versionTitle({ reason: 'manual', label: '', quoteNumber: 'LL-1' }), 'Saved version');
  assert.equal(versionTitle({ reason: 'proposal', label: '', quoteNumber: 'LL-1' }), 'Client proposal made · LL-1');
  assert.equal(versionTitle({ reason: 'share', label: '', quoteNumber: '' }), 'Homeowner link published');
  assert.equal(versionTitle({ reason: 'restore', label: '', quoteNumber: 'LL-1' }), 'Before a restore');
});

test('a restore keeps the design id, name and pipeline, and logs it', () => {
  const current = design({ id: 'design-1', name: 'Smith backyard (final)', created: 100, modified: 900 });
  current.crm = { status: 'approved', clientId: 'cli_1', quoteNumber: 'LL-2', activities: [{ id: 'act_0', date: 800, kind: 'call', text: 'Called' }] };
  const old = design({ id: 'design-1', name: 'Smith backyard', created: 100, modified: 300 });
  old.objects = [{ id: 'old-bed' }] as unknown as Project['objects'];
  old.crm = { status: 'designing', quoteNumber: 'LL-1', activities: [] };
  const out = restoredProject(current, old, 300, 1000, 'act_1');
  assert.equal(out.id, 'design-1');
  assert.equal(out.name, 'Smith backyard (final)');
  assert.equal(out.modified, 1000);
  assert.equal(out.created, 100);
  assert.deepEqual(out.objects, old.objects);
  assert.equal(out.crm?.status, 'approved');
  assert.equal(out.crm?.quoteNumber, 'LL-2');
  assert.deepEqual(out.crm?.activities?.map((a) => a.id), ['act_1', 'act_0']);
  assert.equal(out.crm?.activities?.[0].kind, 'revision');
  // A design with no pipeline gets none from the version either.
  const bare = design({ id: 'design-2' });
  delete bare.crm;
  assert.equal(restoredProject(bare, { ...old, id: 'design-2' }, 300, 1000, 'act_2').crm, undefined);
});

// ---- Change history ----

import {
  CHANGE_INTERVAL_MS,
  changeRecordDecision,
  changesToPrune,
  historyByDay,
  historyDaySummary,
  objectDeltas,
} from '../../src/cloud/versionsModel';
import type { DesignVersion, VersionReason } from '../../src/cloud/versionsModel';

const DAY = 24 * 60 * 60 * 1000;
const T0 = Date.UTC(2026, 11, 17, 12, 0, 0);
const utcDay = (ms: number) => new Date(ms).toISOString().slice(0, 10);

function ver(id: string, createdAt: number, reason: VersionReason = 'change', objects = 1): DesignVersion {
  return {
    schemaVersion: 1, id, projectId: 'design-1', projectName: 'Smith', clientId: '', client: '', reason, label: '',
    quoteNumber: '', objects, bytes: 100, modified: createdAt, createdAt,
  };
}

test('change records parse; quick edits are grouped into one change per window', () => {
  const r = { ...ver('ver_c', T0) } as Record<string, unknown>;
  assert.equal(parseDesignVersion('ver_c', r)?.reason, 'change');
  assert.deepEqual(changeRecordDecision(null, T0), { kind: 'now' });
  assert.deepEqual(changeRecordDecision(T0, T0 + 60_000), { kind: 'later', at: T0 + CHANGE_INTERVAL_MS });
  assert.deepEqual(changeRecordDecision(T0, T0 + CHANGE_INTERVAL_MS), { kind: 'now' });
  // A clock that went backwards doesn't hold changes back.
  assert.deepEqual(changeRecordDecision(T0, T0 - 1000), { kind: 'now' });
});

test('history groups by day, newest first, with the end-of-day restore point', () => {
  const list = [
    ver('a', T0 - DAY + 1000, 'change', 3),
    ver('b', T0 - DAY + 5000, 'proposal', 4),
    ver('c', T0 + 1000, 'change', 4),
    ver('d', T0 + 2000, 'conflict', 9),
    ver('e', T0 + 3000, 'change', 6),
  ];
  const days = historyByDay(list, utcDay);
  assert.deepEqual(days.map((d) => d.key), ['2026-12-17', '2026-12-16']);
  assert.deepEqual(days[0].entries.map((v) => v.id), ['e', 'd', 'c']);
  assert.equal(days[0].changes, 2);
  assert.equal(days[0].others, 1);
  assert.equal(days[0].restorePoint?.id, 'e');
  assert.equal(days[1].restorePoint?.id, 'b');
  assert.equal(historyDaySummary(days[0]), '2 changes · 1 saved version');
  assert.equal(historyDaySummary({ changes: 1, others: 0 }), '1 change');
  // A day with only a clash copy has no restore point (that copy is another device's edits).
  assert.equal(historyByDay([ver('x', T0, 'conflict')], utcDay)[0].restorePoint, null);
  // Object counts compare with the version before on the design's own line, skipping clash copies.
  const deltas = objectDeltas(list);
  assert.equal(deltas.get('e'), 2);
  assert.equal(deltas.get('c'), 0);
  assert.equal(deltas.get('b'), 1);
  assert.equal(deltas.has('a'), false);
  assert.equal(deltas.has('d'), false);
});

test('aged-out changes are pruned: all kept 14 days, then the last of each day for a year; other versions never', () => {
  const now = T0;
  const list = [
    ver('recent1', now - 1 * DAY),
    ver('recent2', now - 1 * DAY + 60_000),
    ver('old-early', now - 20 * DAY - 3_600_000),
    ver('old-late', now - 20 * DAY),
    ver('old-proposal', now - 20 * DAY - 7_200_000, 'proposal'),
    ver('ancient', now - 400 * DAY),
    ver('ancient-manual', now - 400 * DAY, 'manual'),
  ];
  const pruned = changesToPrune(list, now, utcDay).map((v) => v.id).sort();
  assert.deepEqual(pruned, ['ancient', 'old-early']);
  // On a day that straddles the 14-day line, the day's newer changes count as its last one.
  const straddle = [ver('in', now - 14 * DAY + 1000), ver('out', now - 14 * DAY - 1000)];
  assert.deepEqual(changesToPrune(straddle, now, () => 'same-day').map((v) => v.id), ['out']);
});
