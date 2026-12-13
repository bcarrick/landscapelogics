import assert from 'node:assert/strict';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { createServer } from 'vite';

const server = await createServer({
  root: fileURLToPath(new URL('../', import.meta.url)),
  server: { middlewareMode: true }, appType: 'custom', logLevel: 'error',
});
const storage = await server.ssrLoadModule('/src/field/storage.ts');
const { syncVisitQueue } = await server.ssrLoadModule('/src/field/sync.ts');

function memoryFactory() {
  const databases = new Map();
  return {
    open(dbName, storeName) {
      const key = `${dbName}/${storeName}`;
      let values = databases.get(key);
      if (!values) { values = new Map(); databases.set(key, values); }
      return {
        entries: async () => [...values.entries()],
        get: async (id) => values.get(id),
        set: async (id, value) => { values.set(id, value); },
        update: async (id, change) => { values.set(id, change(values.get(id))); },
      };
    },
  };
}

function visit(title, id, revision = 1, practice = false) {
  return {
    id, created: 1, updated: revision, revision, title, target: [-77.6, 43.1],
    zones: [], photos: [], notes: [], tasks: [], ...(practice ? { practice: true } : {}),
  };
}

test('verified UID stores cannot read another account or the legacy fixed store', async () => {
  const factory = memoryFactory();
  const a = storage.createFieldStorage('account-a', factory);
  const b = storage.createFieldStorage('account-b', factory);
  const unowned = storage.createFieldStorage(null, factory);
  const old = visit('Old signed-out visit', '00000000-0000-4000-8000-000000000001');
  const aVisit = visit('Account A', '00000000-0000-4000-8000-00000000000a');
  const bVisit = visit('Account B', '00000000-0000-4000-8000-00000000000b');

  await unowned.legacy.visits.set(old.id, old);
  await storage.saveVisit(a, aVisit);
  await storage.saveVisit(b, bVisit);
  assert.deepEqual((await storage.loadVisits(a)).map(({ title }) => title), ['Account A']);
  assert.deepEqual((await storage.loadVisits(b)).map(({ title }) => title), ['Account B']);
  assert.deepEqual((await storage.loadVisits(unowned)).map(({ title }) => title), ['Old signed-out visit']);
});

test('legacy visits require explicit claiming and practice stays unowned', async () => {
  const factory = memoryFactory();
  const unowned = storage.createFieldStorage(null, factory);
  const account = storage.createFieldStorage('verified-account', factory);
  const old = visit('Legacy regular visit', '00000000-0000-4000-8000-000000000010');
  const practice = visit('Training visit', '00000000-0000-4000-8000-000000000011', 1, true);
  await unowned.legacy.visits.set(old.id, old);
  await unowned.legacy.packs.set(old.id, {
    bounds: [-77.7, 43, -77.5, 43.2], imagery: 'training', buildings: null, terrain: null,
    tiles: [{ id: 'legacy-map', bounds: [-77.7, 43, -77.5, 43.2], blob: new Blob([new Uint8Array([1, 2, 3])], { type: 'image/png' }) }],
  });
  await storage.saveVisit(unowned, practice);
  assert.equal(await storage.countUnownedVisits(unowned), 1);
  assert.equal((await storage.loadVisits(account)).length, 0, 'sign-in does not auto-claim');

  assert.equal(await storage.claimUnownedVisits(account, unowned), 1);
  assert.deepEqual((await storage.loadVisits(account)).map(({ title }) => title), ['Legacy regular visit']);
  assert.equal((await storage.getPack(account, old.id)).tiles[0].blob.size, 3);
  assert.deepEqual((await storage.loadVisits(unowned)).map(({ title }) => title), ['Training visit']);
  assert.equal(await storage.countUnownedVisits(unowned), 0);
});

test('an in-flight A queue keeps its store through an account switch', async () => {
  const factory = memoryFactory();
  const a = storage.createFieldStorage('queue-a', factory);
  const b = storage.createFieldStorage('queue-b', factory);
  const aVisit = visit('A queued', '00000000-0000-4000-8000-0000000000a1');
  const bVisit = visit('B queued', '00000000-0000-4000-8000-0000000000b1');
  await storage.saveVisit(a, aVisit);
  await storage.saveVisit(b, bVisit);
  let releaseA;
  const waitingForA = new Promise((resolve) => { releaseA = resolve; });
  const uploaded = [];
  const upload = async (id, revision) => {
    uploaded.push(id);
    if (id === aVisit.id) await waitingForA;
    return { revision };
  };

  const queueA = syncVisitQueue(a, 'team-key', () => {}, 'https://studio.example', { online: () => true, upload });
  const queueB = syncVisitQueue(b, 'team-key', () => {}, 'https://studio.example', { online: () => true, upload });
  await queueB;
  assert.equal((await storage.loadVisits(b))[0].syncedRevision, 1, 'B acknowledges in B');
  assert.equal((await storage.loadVisits(a))[0].syncedRevision, undefined, 'A is still waiting and cannot touch B');
  releaseA();
  await queueA;
  assert.deepEqual(uploaded.sort(), [aVisit.id, bVisit.id].sort());
  assert.equal((await storage.loadVisits(a))[0].syncedRevision, 1);
  assert.equal((await storage.loadVisits(b))[0].syncedRevision, 1);
});

test('editing an old fixed-store visit migrates the result to explicit unowned storage', async () => {
  const factory = memoryFactory();
  const unowned = storage.createFieldStorage(null, factory);
  const old = visit('Old before edit', '00000000-0000-4000-8000-000000000020');
  await unowned.legacy.visits.set(old.id, old);
  const updated = await storage.changeVisit(unowned, old.id, (current) => ({ ...current, title: 'Old after edit' }));
  assert.equal(updated.title, 'Old after edit');
  assert.equal((await storage.loadVisits(unowned))[0].title, 'Old after edit');
  assert.equal((await unowned.visits.get(old.id)).title, 'Old after edit');
  assert.equal((await unowned.legacy.visits.get(old.id)).claimedBy, 'unowned:migrated');
});

test.after(() => server.close());
