import { describe, test } from 'node:test';
import assert from 'node:assert/strict';
import { saveNewProjectCompensated } from '../../src/app/newProjectPersistence';

describe('new project persistence', () => {
  test('rolls back an invisible body after index failure and succeeds on retry', async () => {
    const project = { id: 'prj-field-1', name: 'Field visit' };
    let body: typeof project | undefined;
    let index: typeof project | undefined;
    let failIndex = true;

    const persistence = {
      insert: async (candidate: typeof project) => {
        if (body) return false;
        body = structuredClone(candidate);
        return true;
      },
      writeIndex: async (candidate: typeof project) => {
        if (failIndex) throw new Error('index unavailable');
        index = structuredClone(candidate);
      },
      rollback: async (candidate: typeof project) => {
        if (JSON.stringify(body) === JSON.stringify(candidate)) body = undefined;
      },
    };

    await assert.rejects(saveNewProjectCompensated(project, persistence), /index unavailable/);
    assert.equal(body, undefined);
    assert.equal(index, undefined);

    failIndex = false;
    await saveNewProjectCompensated(project, persistence);
    assert.deepEqual(body, project);
    assert.deepEqual(index, project);
  });

  test('never rolls back a body inserted by a concurrent import', async () => {
    const project = { id: 'prj-field-1', name: 'Field visit' };
    let rollbackCalls = 0;
    const persistence = {
      insert: async () => false,
      writeIndex: async () => undefined,
      rollback: async () => { rollbackCalls++; },
    };

    await assert.rejects(saveNewProjectCompensated(project, persistence), /already exists/);
    assert.equal(rollbackCalls, 0);
  });

  test('rolls back an index that committed just before the account generation changed', async () => {
    const project = { id: 'prj-field-a', name: 'Account A' };
    let currentAccount = 'A';
    let release!: () => void;
    const paused = new Promise<void>((resolve) => { release = resolve; });
    let body: typeof project | undefined;
    let index: typeof project | undefined;
    let indexStarted = false;
    const persistence = {
      insert: async (candidate: typeof project) => {
        body = structuredClone(candidate);
        return true;
      },
      writeIndex: async (candidate: typeof project) => {
        indexStarted = true;
        await paused;
        index = structuredClone(candidate);
      },
      rollback: async (candidate: typeof project) => {
        if (JSON.stringify(body) === JSON.stringify(candidate)) body = undefined;
        if (JSON.stringify(index) === JSON.stringify(candidate)) index = undefined;
      },
    };
    const job = saveNewProjectCompensated(project, persistence, () => currentAccount === 'A');
    while (!indexStarted) await Promise.resolve();
    currentAccount = 'B';
    release();
    await assert.rejects(job, /account session changed/);
    assert.equal(body, undefined);
    assert.equal(index, undefined);
  });
});
