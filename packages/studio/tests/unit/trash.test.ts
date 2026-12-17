import { describe, test } from 'node:test';
import assert from 'node:assert/strict';
import {
  mergeTrashItems,
  parseCloudTrash,
  TRASH_MS,
  trashDaysLeft,
  trashDocument,
  trashKey,
  type CloudTrashRecord,
} from '../../src/app/trashModel';
import type { ClientRecord } from '../../src/crm/types';

const DAY = 24 * 60 * 60 * 1000;

function client(over: Partial<ClientRecord> = {}): ClientRecord {
  return {
    id: 'cli-1', name: 'Rivera', phone: '', email: 'r@example.com', address: '', leadSource: '',
    budgetRange: '', notes: '', created: 1, modified: 50, ...over,
  };
}

const project: CloudTrashRecord = { kind: 'project', itemId: 'prj-1', name: 'Juniper', detail: 'Rivera', trashedAt: 1000, version: 210, chunks: 2 };
const clientRec: CloudTrashRecord = { kind: 'client', itemId: 'cli-1', name: 'Rivera', detail: 'r@example.com', trashedAt: 2000, rec: client() };

describe('trash documents', () => {
  test('a project and a client survive a round trip', () => {
    assert.deepEqual(parseCloudTrash('project.prj-1', trashDocument(project)), project);
    assert.deepEqual(parseCloudTrash('client.cli-1', trashDocument(clientRec)), clientRec);
  });

  test('documents that are not ours are ignored', () => {
    const doc = trashDocument(project);
    assert.equal(parseCloudTrash('project.other', doc), null, 'id must match the document name');
    assert.equal(parseCloudTrash('project.prj-1', { ...doc, extra: 1 }), null);
    assert.equal(parseCloudTrash('project.prj-1', { ...doc, schemaVersion: 2 }), null);
    assert.equal(parseCloudTrash('project.prj-1', { ...doc, chunks: 0 }), null);
    assert.equal(parseCloudTrash('project.prj-1', { ...doc, version: 1.5 }), null);
    assert.equal(parseCloudTrash('project.prj-1', { ...doc, rec: client() }), null);
    assert.equal(parseCloudTrash('project.prj-1', { ...doc, trashedAt: -1 }), null);
    assert.equal(parseCloudTrash('client.cli-1', { ...trashDocument(clientRec), version: 3 }), null);
    assert.equal(parseCloudTrash('client.cli-1', { ...trashDocument(clientRec), rec: client({ id: 'cli-2' }) }), null);
    assert.equal(parseCloudTrash('project.prj-1', undefined), null);
  });
});

describe('the Trash list', () => {
  const local = [{ key: trashKey('project', 'prj-1'), kind: 'project' as const, itemId: 'prj-1', name: 'Juniper', detail: '', trashedAt: 1000, thumb: 'data:x' }];
  const remote = [
    { key: trashKey('project', 'prj-1'), kind: 'project' as const, itemId: 'prj-1', name: 'Juniper', detail: '', trashedAt: 1000 },
    { key: trashKey('client', 'cli-1'), kind: 'client' as const, itemId: 'cli-1', name: 'Rivera', detail: '', trashedAt: 3000 },
    { key: trashKey('project', 'prj-2'), kind: 'project' as const, itemId: 'prj-2', name: 'Maple', detail: '', trashedAt: 2000 },
  ];

  test('one row per item, newest first, keeping this device\'s thumbnail', () => {
    const items = mergeTrashItems(local, remote, { projects: new Set(), clients: new Set() });
    assert.deepEqual(items.map((i) => i.key), ['client.cli-1', 'project.prj-2', 'project.prj-1']);
    assert.equal(items[2].thumb, 'data:x');
    assert.equal(items[2].expiresAt, 1000 + TRASH_MS);
  });

  test('items that are live again are left out', () => {
    const items = mergeTrashItems(local, remote, { projects: new Set(['prj-1']), clients: new Set(['cli-1']) });
    assert.deepEqual(items.map((i) => i.key), ['project.prj-2']);
  });

  test('days left count part of a day as a day and stop at zero', () => {
    assert.equal(TRASH_MS, 30 * DAY);
    assert.equal(trashDaysLeft(30 * DAY, 0), 30);
    assert.equal(trashDaysLeft(30 * DAY, 29 * DAY + 1), 1);
    assert.equal(trashDaysLeft(30 * DAY, 31 * DAY), 0);
  });
});
