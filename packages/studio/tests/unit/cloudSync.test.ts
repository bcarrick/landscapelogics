import { describe, test } from 'node:test';
import assert from 'node:assert/strict';
import {
  migrateStudioThemeConfig,
} from '../../src/app/themes';
import {
  automaticFieldVisitImportReady,
  flushUploadsForSignOut,
  conflictedCopyName,
  parseCloudProject,
  projectSyncClash,
  projectSyncDecision,
  projectUploadAllowed,
  projectUploadRevisionMatches,
  syncSessionIsCurrent,
  type CloudProject,
} from '../../src/cloud/projectSync';
import {
  applyRemoteClient,
  clientWriteIsDuplicate,
  clientRecordForCloud,
  nextClientModified,
  observeCloudClient,
  parseCloudClient,
  type ClientSyncLocal,
} from '../../src/cloud/clientSync';
import {
  nextStudioPreferenceModified,
  parseStudioPreference,
  StudioPreferenceCoordinator,
} from '../../src/cloud/studioPreferenceModel';
import {
  putClientLocal,
  removeClientLocal,
  type ClientStore,
} from '../../src/crm/clientPersistence';
import type { ClientRecord } from '../../src/crm/types';

function record(over: Partial<CloudProject> = {}): CloudProject {
  return {
    meta: { id: 'prj-1', name: 'Juniper', modified: 200, objects: 3 },
    modified: 200,
    version: 210,
    chunks: 2,
    deleted: false,
    ...over,
  };
}

function client(modified: number, name = 'Local client'): ClientRecord {
  return {
    id: 'cli-1',
    name,
    phone: '',
    email: '',
    address: '',
    leadSource: '',
    budgetRange: '',
    notes: '',
    created: 1,
    modified,
  };
}

function memoryClientStore(initial: ClientRecord) {
  const records = new Map<string, ClientRecord>([[initial.id, initial]]);
  const store: ClientStore = async (_mode, callback) => {
    const transaction = {} as IDBTransaction;
    const objectStore = {
      transaction,
      get(key: IDBValidKey) {
        const request = { result: records.get(String(key)) } as IDBRequest;
        queueMicrotask(() => {
          request.onsuccess?.(new Event('success'));
          queueMicrotask(() => transaction.oncomplete?.(new Event('complete')));
        });
        return request;
      },
      put(value: ClientRecord, key: IDBValidKey) {
        records.set(String(key), value);
      },
      delete(key: IDBValidKey) {
        records.delete(String(key));
      },
    } as unknown as IDBObjectStore;
    return callback(objectStore);
  };
  return { records, store };
}

describe('cloud project records', () => {
  test('accepts the existing cross-app record and a valid tombstone', () => {
    assert.deepEqual(parseCloudProject('prj-1', record()), record());
    assert.ok(parseCloudProject('prj-1', record({
      meta: { id: 'prj-1', name: '', modified: 200, objects: 0 },
      version: 0,
      chunks: 0,
      deleted: true,
    })));
  });

  test('accepts finite fractional millisecond timestamps from legacy Mac records', () => {
    const fractional = record({
      meta: { id: 'prj-1', name: 'Juniper', modified: 200.125, objects: 3 },
      modified: 200.125,
    });
    assert.deepEqual(parseCloudProject('prj-1', fractional), fractional);
    assert.equal(parseCloudProject('prj-1', { ...fractional, modified: Number.NaN }), null);
    assert.equal(parseCloudProject('prj-1', { ...fractional, modified: Number.POSITIVE_INFINITY }), null);
    assert.equal(parseCloudProject('prj-1', { ...fractional, modified: Number.MAX_VALUE }), null);
  });

  test('rejects path, schema and metadata mismatches', () => {
    assert.equal(parseCloudProject('bad/id', record()), null);
    assert.equal(parseCloudProject('prj-1', { ...record(), extra: true }), null);
    assert.equal(parseCloudProject('prj-1', { ...record(), chunks: 0 }), null);
    assert.equal(parseCloudProject('prj-1', { ...record(), meta: { id: 'other', name: 'x', modified: 200, objects: 1 } }), null);
    assert.equal(parseCloudProject('prj-1', { ...record(), modified: 201 }), null);
    assert.equal(parseCloudProject('prj-1', { ...record(), deleted: true }), null);
    assert.equal(parseCloudProject('prj-1', { ...record(), version: 210.5 }), null);
    assert.equal(parseCloudProject('prj-1', { ...record(), chunks: 2.5 }), null);
    assert.equal(parseCloudProject('prj-1', {
      ...record(),
      meta: { id: 'prj-1', name: 'Juniper', modified: 200, objects: 3.5 },
    }), null);
  });
});

describe('cloud client records', () => {
  test('accepts Studio and Mac records plus a valid tombstone', () => {
    const rec = client(200.125);
    const active = { rec, modified: rec.modified, deleted: false };
    assert.deepEqual(parseCloudClient(rec.id, active), active);
    assert.ok(parseCloudClient(rec.id, {
      rec: { ...rec, captureFolder: 'Juniper Lane.landscapelogics' },
      modified: rec.modified,
      deleted: false,
    }));
    assert.deepEqual(
      parseCloudClient(rec.id, { rec: null, modified: 300.5, deleted: true }),
      { rec: null, modified: 300.5, deleted: true },
    );
  });

  test('uploads only ClientRecord fields and omits an undefined capture folder', () => {
    const rec = { ...client(200), captureFolder: undefined, legacy: true };
    assert.deepEqual(clientRecordForCloud(rec), client(200));
  });

  test('rejects invalid, mismatched and non-finite client records', () => {
    const rec = client(200);
    const active = { rec, modified: 200, deleted: false };
    assert.equal(parseCloudClient('bad/id', active), null);
    assert.equal(parseCloudClient(rec.id, { ...active, extra: true }), null);
    assert.equal(parseCloudClient(rec.id, { ...active, modified: 201 }), null);
    assert.equal(parseCloudClient(rec.id, { ...active, rec: { ...rec, id: 'other' } }), null);
    assert.equal(parseCloudClient(rec.id, { ...active, rec: { ...rec, schemaVersion: 1 } }), null);
    assert.equal(parseCloudClient(rec.id, { ...active, rec: { ...rec, phone: undefined } }), null);
    assert.equal(parseCloudClient(rec.id, { ...active, rec: null }), null);
    assert.equal(parseCloudClient(rec.id, { ...active, deleted: true }), null);
    assert.equal(parseCloudClient(rec.id, { ...active, modified: Number.NaN }), null);
    assert.equal(parseCloudClient(rec.id, { ...active, modified: Number.POSITIVE_INFINITY }), null);
    assert.equal(parseCloudClient(rec.id, { ...active, modified: Number.MAX_VALUE }), null);
  });

  test('equal or future local timestamps get a strictly newer value', () => {
    assert.equal(nextClientModified(undefined, 100), 100);
    assert.equal(nextClientModified(99, 100), 100);
    assert.equal(nextClientModified(100, 100), 101);
    assert.equal(nextClientModified(100.5, 100), 101.5);
  });
});

describe('live cloud client records', () => {
  test('client tombstones suppress older snapshots and allow only a newer resurrection', () => {
    const tombstones = new Map<string, number>();
    assert.equal(observeCloudClient(tombstones, 'cli-1', {
      rec: null,
      modified: 300,
      deleted: true,
    }), true);
    assert.equal(observeCloudClient(tombstones, 'cli-1', {
      rec: client(250, 'Old active copy'),
      modified: 250,
      deleted: false,
    }), false);
    assert.equal(observeCloudClient(tombstones, 'cli-1', {
      rec: null,
      modified: 299,
      deleted: true,
    }), false);
    assert.equal(observeCloudClient(tombstones, 'cli-1', {
      rec: client(301, 'Legitimate resurrection'),
      modified: 301,
      deleted: false,
    }), true);
    assert.equal(tombstones.has('cli-1'), false);
  });

  test('an identical queued or settled client write is not uploaded twice', () => {
    assert.equal(clientWriteIsDuplicate(undefined, 100), false);
    assert.equal(clientWriteIsDuplicate(100, 99), true);
    assert.equal(clientWriteIsDuplicate(100, 100), true);
    assert.equal(clientWriteIsDuplicate(100, 101), false);
  });
});

describe('Studio account preferences', () => {
  const preference = (studioTheme: 'dark' | 'light' | 'blueprint' | 'terracotta' | 'dusk' | 'signal', modified: number) => ({
    schemaVersion: 1 as const,
    studioTheme,
    modified,
  });

  test('accepts the six exact theme ids and strictly shaped versioned records', () => {
    for (const theme of ['dark', 'light', 'blueprint', 'terracotta', 'dusk', 'signal'] as const) {
      assert.deepEqual(parseStudioPreference(preference(theme, 100.5)), preference(theme, 100.5));
    }
    assert.equal(parseStudioPreference({ ...preference('dark', 1), extra: true }), null);
    assert.equal(parseStudioPreference({ studioTheme: 'dark', modified: 1 }), null);
    assert.equal(parseStudioPreference(preference('dark', Number.NaN)), null);
    assert.equal(parseStudioPreference({ ...preference('dark', 1), studioTheme: 'ocean' }), null);
    assert.equal(parseStudioPreference({ ...preference('dark', 1), schemaVersion: 2 }), null);
  });

  test('manual saves receive strictly newer monotonic timestamps', () => {
    assert.equal(nextStudioPreferenceModified(undefined, 100), 100);
    assert.equal(nextStudioPreferenceModified(99, 100), 100);
    assert.equal(nextStudioPreferenceModified(100, 100), 101);
    assert.equal(nextStudioPreferenceModified(100.5, 100), 101.5);
  });

  test('legacy light/dark config migrates while preserving an account timestamp', () => {
    assert.deepEqual(migrateStudioThemeConfig({ theme: 'light' }), { webTheme: 'light', webThemeModified: 0 });
    assert.deepEqual(
      migrateStudioThemeConfig({ theme: 'dark', webTheme: 'terracotta', webThemeModified: 42 }),
      { webTheme: 'terracotta', webThemeModified: 42 },
    );
    assert.deepEqual(
      migrateStudioThemeConfig({ theme: 'light', webThemeModified: Number.NaN }),
      { webTheme: 'light', webThemeModified: 0 },
    );
  });

  test('a stale listener cannot apply account A data after switching to B', () => {
    const applied: Array<{ uid: string; theme: string; modified: number }> = [];
    const coordinator = new StudioPreferenceCoordinator((identity, incoming) => {
      applied.push({ uid: identity.uid, theme: incoming.studioTheme, modified: incoming.modified });
    });
    const accountA = coordinator.begin('A', 1, preference('light', 10));
    const accountB = coordinator.begin('B', 2, preference('dusk', 20));
    assert.equal(coordinator.accept(accountA, preference('signal', 30)), 'stale');
    assert.equal(coordinator.accept(accountB, preference('blueprint', 30)), 'apply');
    assert.deepEqual(applied, [
      { uid: 'A', theme: 'light', modified: 10 },
      { uid: 'B', theme: 'dusk', modified: 20 },
      { uid: 'B', theme: 'blueprint', modified: 30 },
    ]);
  });

  test('a newer remote preference applies, but equal or older values do not', () => {
    const applied: string[] = [];
    const coordinator = new StudioPreferenceCoordinator((_identity, incoming) => {
      applied.push(incoming.studioTheme);
    });
    const account = coordinator.begin('A', 1, preference('dark', 10));
    assert.equal(coordinator.accept(account, preference('terracotta', 11)), 'apply');
    assert.equal(coordinator.accept(account, preference('signal', 11)), 'keep');
    assert.equal(coordinator.accept(account, preference('dusk', 9)), 'keep');
    assert.deepEqual(applied, ['dark', 'terracotta']);
  });

  test('an existing cloud preference supersedes an un-timestamped legacy device candidate', () => {
    const applied: string[] = [];
    const coordinator = new StudioPreferenceCoordinator((_identity, incoming) => {
      applied.push(incoming.studioTheme);
    });
    const account = coordinator.begin('A', 1, preference('light', 0));
    assert.equal(coordinator.accept(account, preference('blueprint', 1), true), 'apply');
    assert.equal(coordinator.currentPreference()?.modified, 1);
    assert.deepEqual(applied, ['light', 'blueprint']);
  });
});

describe('last-write-wins decisions', () => {
  test('an upload only uses a body and index from the same local revision', () => {
    const meta = { id: 'prj-1', modified: 200 };
    assert.equal(projectUploadRevisionMatches('prj-1', { id: 'prj-1', modified: 200 }, meta), true);
    assert.equal(projectUploadRevisionMatches('prj-1', { id: 'prj-1', modified: 201 }, meta), false);
    assert.equal(projectUploadRevisionMatches('prj-1', { id: 'other', modified: 200 }, meta), false);
  });

  test('newer remote downloads, newer local uploads, equal timestamps keep the cloud record', () => {
    const cloud = record();
    assert.equal(projectSyncDecision(199, cloud), 'download');
    assert.equal(projectSyncDecision(201, cloud), 'upload');
    assert.equal(projectSyncDecision(200, cloud), 'keep');
    assert.equal(projectSyncDecision(null, cloud), 'download');
  });

  test('an active dirty editor is not replaced by a newer live remote update or deletion', () => {
    assert.equal(projectSyncDecision(150, record(), true), 'keep');
    const tomb = record({ meta: { id: 'prj-1', name: '', modified: 300, objects: 0 }, modified: 300, version: 0, chunks: 0, deleted: true });
    assert.equal(projectSyncDecision(150, tomb, true), 'keep');
  });

  test('tombstones remove equal or older local copies, but a newer local copy can resurrect', () => {
    const tomb = record({ meta: { id: 'prj-1', name: '', modified: 200, objects: 0 }, version: 0, chunks: 0, deleted: true });
    assert.equal(projectSyncDecision(100, tomb), 'remove');
    assert.equal(projectSyncDecision(200, tomb), 'remove');
    assert.equal(projectSyncDecision(201, tomb), 'upload');
  });
});

describe('two-device clashes', () => {
  // The cloud record is at 200. This device last synced the design at `base`.
  test('a clash needs changes on both sides since the last sync', () => {
    const cloud = record();
    assert.equal(projectSyncClash(150, cloud, 100), true);
    assert.equal(projectSyncClash(250, cloud, 100), true, 'a later local clock still clashes');
    assert.equal(projectSyncClash(100, cloud, 100), false, 'unchanged here: plain download');
    assert.equal(projectSyncClash(250, cloud, 200), false, 'account unchanged: plain upload');
    assert.equal(projectSyncClash(200, cloud, 100), false, 'the same save on both sides');
    assert.equal(projectSyncClash(150, cloud, null), false, 'no base known: last write wins as before');
    assert.equal(projectSyncClash(null, cloud, 100), false);
  });

  test('a clash is a conflict, held while the open design has unsaved edits', () => {
    assert.equal(projectSyncDecision(250, record(), false, 100), 'conflict');
    assert.equal(projectSyncDecision(150, record(), false, 100), 'conflict');
    assert.equal(projectSyncDecision(250, record(), true, 100), 'keep');
    assert.equal(projectSyncDecision(100, record(), false, 100), 'download');
    assert.equal(projectSyncDecision(250, record(), false, 200), 'upload');
    assert.equal(projectSyncDecision(200, record(), false, 200), 'keep');
  });

  test('edits here keep a design deleted elsewhere', () => {
    const tomb = record({ meta: { id: 'prj-1', name: '', modified: 300, objects: 0 }, modified: 300, version: 0, chunks: 0, deleted: true });
    assert.equal(projectSyncDecision(150, tomb, false, 100), 'upload');
    assert.equal(projectSyncDecision(100, tomb, false, 100), 'remove', 'unchanged here: the delete stands');
  });

  test('an upload never replaces an account copy that changed since the last sync', () => {
    assert.equal(projectUploadAllowed(300, null, null), 'upload');
    assert.equal(projectUploadAllowed(300, { modified: 200, deleted: false }, 200), 'upload');
    assert.equal(projectUploadAllowed(300, { modified: 250, deleted: false }, 200), 'conflict');
    assert.equal(projectUploadAllowed(150, { modified: 250, deleted: false }, 100), 'conflict');
    assert.equal(projectUploadAllowed(300, { modified: 250, deleted: true }, 200), 'upload');
    assert.equal(projectUploadAllowed(300, { modified: 250, deleted: false }, null), 'upload', 'no base: newer local wins');
    assert.equal(projectUploadAllowed(200, { modified: 250, deleted: false }, null), 'skip', 'no base: newer cloud wins');
    assert.equal(projectUploadAllowed(250, { modified: 250, deleted: false }, 200), 'skip', 'already uploaded');
  });

  test('a conflicted copy is named after the design', () => {
    const name = conflictedCopyName('Smith Backyard', Date.UTC(2026, 11, 17, 12));
    assert.match(name, /^Smith Backyard \(conflicted copy, .+\)$/);
    assert.match(conflictedCopyName('', 0), /^Project \(conflicted copy/);
    assert.ok(conflictedCopyName('x'.repeat(2000), 0).length <= 1000);
  });
});

describe('sync generations', () => {
  test('an account switch invalidates every paused operation from the old session', () => {
    const accountA = { uid: 'A', generation: 1 };
    const accountB = { uid: 'B', generation: 2 };
    assert.equal(syncSessionIsCurrent(accountA, accountA), true);
    assert.equal(syncSessionIsCurrent(accountA, accountB), false);
    assert.equal(syncSessionIsCurrent(accountA, null), false);
  });

  test('switching back to the same UID still invalidates an older generation', () => {
    const oldA = { uid: 'A', generation: 1 };
    for (const next of [
      { uid: 'B', generation: 2 },
      { uid: 'A', generation: 3 },
    ]) {
      assert.equal(syncSessionIsCurrent(oldA, next), false);
    }
    const currentA = { uid: 'A', generation: 3 };
    assert.equal(syncSessionIsCurrent(currentA, currentA), true);
  });
});

describe('cloud client merge races', () => {
  test('a local edit after update planning wins the atomic cloud apply', async () => {
    const old = client(100);
    const cloud = client(200, 'Cloud client');
    const localEdit = client(300, 'New local edit');
    const memory = memoryClientStore(old);
    let injectEdit = true;
    const local: ClientSyncLocal = {
      getClient: async (id) => memory.records.get(id) ?? null,
      putClient: async (record, guard) => {
        if (injectEdit) {
          injectEdit = false;
          memory.records.set(record.id, localEdit);
        }
        await putClientLocal(record, memory.store, guard);
      },
      removeClient: async (id, deletedAt, guard) => {
        await removeClientLocal(id, memory.store, deletedAt, guard);
      },
    };

    await applyRemoteClient(local, cloud.id, { rec: cloud, modified: 200, deleted: false });

    assert.equal(memory.records.get(cloud.id), localEdit);
  });

  test('a local edit after deletion planning survives the atomic tombstone apply', async () => {
    const old = client(100);
    const localEdit = client(300, 'New local edit');
    const memory = memoryClientStore(old);
    let injectEdit = true;
    const local: ClientSyncLocal = {
      getClient: async (id) => memory.records.get(id) ?? null,
      putClient: async (record, guard) => {
        await putClientLocal(record, memory.store, guard);
      },
      removeClient: async (id, deletedAt, guard) => {
        if (injectEdit) {
          injectEdit = false;
          memory.records.set(id, localEdit);
        }
        await removeClientLocal(id, memory.store, deletedAt, guard);
      },
    };

    await applyRemoteClient(local, old.id, { rec: null, modified: 200, deleted: true });

    assert.equal(memory.records.get(old.id), localEdit);
  });

  test('an equal-timestamp local record is not replaced by a cloud client', async () => {
    const localCopy = client(200, 'Local equal record');
    const memory = memoryClientStore(localCopy);

    await putClientLocal(client(200, 'Cloud client'), memory.store);

    assert.equal(memory.records.get(localCopy.id), localCopy);
  });
});

describe('account-gate readiness', () => {
  test('automatic imports wait after the timeout for the matching account project merge to finish', () => {
    const pending = { uid: 'A', initialComplete: false };
    assert.equal(automaticFieldVisitImportReady(true, 'A', 'A', pending), false);
    assert.equal(automaticFieldVisitImportReady(true, 'A', 'A', { ...pending, initialComplete: true }), true);
    assert.equal(automaticFieldVisitImportReady(true, 'B', 'A', { uid: 'A', initialComplete: true }), false);
    assert.equal(automaticFieldVisitImportReady(true, 'A', 'A', { uid: 'B', initialComplete: true }), false);
    assert.equal(automaticFieldVisitImportReady(false, 'A', 'A', { uid: 'A', initialComplete: true }), false);
  });
});

describe('sign-out upload flushing', () => {
  test('offline sign-out skips the network flush', async () => {
    let calls = 0;
    const result = await flushUploadsForSignOut(false, async () => { calls++; });
    assert.equal(result, 'skipped-offline');
    assert.equal(calls, 0);
  });

  test('online sign-out waits only for the bounded flush window', async () => {
    const result = await flushUploadsForSignOut(true, () => new Promise<void>(() => undefined), 5);
    assert.equal(result, 'timed-out');
  });
});
