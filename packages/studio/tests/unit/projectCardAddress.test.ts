import { test } from 'node:test';
import assert from 'node:assert/strict';
import { DEFAULT_NEW_PROJECT_NAME, projectCardAddress, resolvedNewProjectName } from '../../src/app/projectCardAddress';

test('project cards show the address unless it is already the project name', () => {
  assert.equal(projectCardAddress('Smith Patio', '12 Main St, Webster, NY'), '12 Main St, Webster, NY');
  assert.equal(projectCardAddress('12 Main St, Webster, NY', '12 Main St, Webster, NY'), null);
  assert.equal(projectCardAddress('12 Main St, Webster, NY', '12 main st, webster, ny'), null);
  assert.equal(projectCardAddress('Patio', ''), null);
  assert.equal(projectCardAddress('Patio', undefined), null);
});

test('an empty New project name falls back to the default', () => {
  assert.equal(resolvedNewProjectName(''), DEFAULT_NEW_PROJECT_NAME);
  assert.equal(resolvedNewProjectName('   '), DEFAULT_NEW_PROJECT_NAME);
  assert.equal(resolvedNewProjectName('Oak Lot'), 'Oak Lot');
});
