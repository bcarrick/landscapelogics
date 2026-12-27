// Finishing a Property Capture saves the starter design without opening it; Open Design reuses that project.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import '../support/cloudStubs';
await import('../../src/ui/App');
const { store } = await import('../../src/app/store');
const { listProjects, loadProject } = await import('../../src/app/persistence');
const { keepCapturedProject, openCapturedProject, captureLinkIds, designForCapture } = await import('../../src/app/captureKeep');
const { applyCaptureHandoff } = await import('../../src/app/captureHandoff');
const { newProject } = await import('../../src/model/defaults');
const { resetIdb } = await import('../support/stubs/idb-keyval');

test('captureLinkIds keeps the captured design and a saved open project, once each', () => {
  assert.deepEqual(captureLinkIds('design-1'), ['design-1']);
  assert.deepEqual(captureLinkIds('design-1', 'open-1'), ['design-1', 'open-1']);
  assert.deepEqual(captureLinkIds('design-1', 'design-1'), ['design-1']);
  assert.deepEqual(captureLinkIds('design-1', null), ['design-1']);
});

test('finishing a capture saves the project without opening the editor', async () => {
  resetIdb();
  store.set({ screen: 'home' });
  const design = newProject('12 Main St, Webster, NY');
  design.info.address = '12 Main St, Webster, NY';
  const kept = await keepCapturedProject(design);
  assert.equal(kept.created, true);
  assert.equal(store.get().screen, 'home');
  const list = await listProjects();
  assert.equal(list.length, 1);
  assert.equal(list[0].id, design.id);
  const saved = await loadProject(design.id);
  assert.equal(saved?.info.address, '12 Main St, Webster, NY');
});

test('the kept capture project keeps its USGS 3DEP terrain grid', async () => {
  resetIdb();
  const design = newProject('213 Robinwood Ave');
  design.terrain.gis = { nx: 2, ny: 2, data: 'AAAAAA==' };
  await keepCapturedProject(design);
  const saved = await loadProject(design.id);
  assert.deepEqual(saved?.terrain.gis, design.terrain.gis);
});

test('keeping the same capture twice does not create a second project', async () => {
  resetIdb();
  const design = newProject('12 Main St');
  await keepCapturedProject(design);
  const again = await keepCapturedProject(design);
  assert.equal(again.created, false);
  assert.equal((await listProjects()).length, 1);
});

test('Open Design opens the already-saved capture project without duplicating it', async () => {
  resetIdb();
  const design = newProject('12 Main St');
  await keepCapturedProject(design);
  const opened = await openCapturedProject(design);
  assert.equal(opened.id, design.id);
  assert.equal(store.get().project.id, design.id);
  assert.equal(store.get().screen, 'editor');
  assert.equal((await listProjects()).length, 1);
});

test('a lead hand-off is saved with the capture and is not applied twice', async () => {
  resetIdb();
  const design = newProject('12 Maple Ct');
  const handoff = {
    leadId: 'lead-1',
    address: '12 Maple Ct',
    clientId: 'cli_1',
    clientName: 'Juniper Lane',
    leadSource: 'Website',
    input: 'patio',
    plan: null,
    from: 'website form',
  };
  const kept = await keepCapturedProject(design, { handoff });
  assert.equal(kept.project.crm?.status, 'lead');
  assert.equal(kept.project.crm?.clientId, 'cli_1');
  const again = await keepCapturedProject(design, { handoff });
  assert.equal(again.created, false);
  assert.equal((again.project.crm?.activities ?? []).filter((a) => /Property captured from the lead/.test(a.text)).length, 1);
  const opened = await openCapturedProject(kept.project, { handoff });
  assert.equal(opened.crm?.status, 'lead');
  assert.equal((await listProjects()).length, 1);
  assert.equal(designForCapture(design, handoff).crm?.status, applyCaptureHandoff(design, handoff).crm?.status);
});
