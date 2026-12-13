import { describe, test } from 'node:test';
import assert from 'node:assert/strict';
import {
  decideLegacyMigrationClaim,
  migrateLegacyStorage,
  type LegacyMigrationMarker,
  type LegacyMigrationPrimitives,
} from '../../src/app/legacyStorageMigration';

function migrationMemory(serialLock = false) {
  let stored: unknown = null;
  let queue = Promise.resolve();
  const claim = async (owner: string, startedAt: number) => {
    const result = decideLegacyMigrationClaim(stored, owner, startedAt);
    if (result.action === 'copy') stored = result.marker;
    return result;
  };
  const primitives: LegacyMigrationPrimitives = {
    withLock: serialLock
      ? async (run) => {
          const next = queue.catch(() => undefined).then(run);
          queue = next.then(() => undefined, () => undefined);
          return next;
        }
      : (run) => run(),
    claim,
    complete: async (marker, completedAt) => {
      const existing = decideLegacyMigrationClaim(stored, marker.owner, marker.startedAt).marker;
      if (existing?.owner === marker.owner) {
        stored = { ...marker, phase: 'complete', completedAt };
      }
    },
    now: () => 100,
  };
  return {
    primitives,
    seed(value: unknown) { stored = value; },
    marker() { return stored as LegacyMigrationMarker | string | null; },
  };
}

describe('legacy storage migration', () => {
  test('concurrent A/B calls let only the first account copy with a lock or sentinel', async () => {
    for (const serialLock of [true, false]) {
      const memory = migrationMemory(serialLock);
      let release!: () => void;
      const entered = new Promise<void>((resolve) => {
        release = resolve;
      });
      const copiedBy: string[] = [];

      const accountA = migrateLegacyStorage('A', async () => {
        copiedBy.push('A');
        await entered;
        return 2;
      }, memory.primitives);
      await Promise.resolve();
      const accountB = migrateLegacyStorage('B', async () => {
        copiedBy.push('B');
        return 1;
      }, memory.primitives);
      release();

      assert.deepEqual(await Promise.all([accountA, accountB]), [2, 0]);
      assert.deepEqual(copiedBy, ['A']);
      assert.deepEqual(memory.marker(), { owner: 'A', phase: 'complete', startedAt: 100, completedAt: 100 });
    }
  });

  test('an interrupted claimant blocks another account', async () => {
    const memory = migrationMemory();
    let attempts = 0;
    await assert.rejects(
      migrateLegacyStorage('A', async () => {
        attempts++;
        throw new Error('interrupted');
      }, memory.primitives),
      /interrupted/,
    );

    const movedByB = await migrateLegacyStorage('B', async () => {
      attempts++;
      return 1;
    }, memory.primitives);

    assert.equal(movedByB, 0);
    assert.equal(attempts, 1);
    assert.deepEqual(memory.marker(), { owner: 'A', phase: 'copying', startedAt: 100 });
  });

  test('the same UID resumes an interrupted copy idempotently', async () => {
    const memory = migrationMemory();
    const copied = new Set<string>();
    const copy = async () => {
      let moved = 0;
      for (const id of ['one', 'two']) {
        if (!copied.has(id)) {
          copied.add(id);
          moved++;
        }
      }
      if (moved === 2) throw new Error('interrupted');
      return moved;
    };

    await assert.rejects(migrateLegacyStorage('A', copy, memory.primitives), /interrupted/);
    assert.equal(await migrateLegacyStorage('A', copy, memory.primitives), 0);
    assert.deepEqual([...copied], ['one', 'two']);
    assert.equal((memory.marker() as LegacyMigrationMarker).phase, 'complete');
  });

  test('old string and structured completed markers prevent another copy', async () => {
    for (const marker of [
      'A',
      JSON.stringify({ owner: 'A', phase: 'complete', startedAt: 10, completedAt: 20 }),
    ]) {
      const memory = migrationMemory();
      memory.seed(marker);
      let copies = 0;
      const copy = async () => {
        copies++;
        return 1;
      };
      assert.equal(await migrateLegacyStorage('A', copy, memory.primitives), 0);
      assert.equal(await migrateLegacyStorage('B', copy, memory.primitives), 0);
      assert.equal(copies, 0);
    }
  });
});
