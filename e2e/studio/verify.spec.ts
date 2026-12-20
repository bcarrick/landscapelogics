// Step 3 of the run, after Field: the visit Field synced is in Firestore and Storage, it's a valid package with
// what the Field flow recorded, and Studio shows it in Field visits, linked to the project, and adds it to the projects.
import { test, expect } from '@playwright/test';
import { execFileSync } from 'node:child_process';
import { mkdirSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { unzipSync, strFromU8 } from 'fflate';
import { collectionGroup, download, waitFor, type Doc } from './emulator';
import { NOTE, PROJECT, TAPE_FT, dumpPageOnFailure, openStudioSignedIn } from './shared';

dumpPageOnFailure();

const platform = process.env.FIELD_PLATFORM ?? 'android';
let visit: Doc;
let project: Doc;
let zipPath: string;

test.describe.configure({ mode: 'serial' });
test.use({ screenshot: platform === 'ios' ? 'only-on-failure' : 'on' });

test('the Field visit reached Firestore, linked to the TEST project', async () => {
  project = await waitFor('the TEST project', async () =>
    (await collectionGroup('projects')).find((d) => (d.data.meta as any)?.name === PROJECT && !d.data.deleted),
  );
  visit = await waitFor('the Field visit record', async () => (await collectionGroup('fieldVisits'))[0], 120_000);
  console.log(`Visit ${visit.id}: ${JSON.stringify(visit.data)}`);
  expect(visit.data.schemaVersion).toBe(1);
  expect(visit.data.projectId).toBe(project.id);
  expect(Number(visit.data.bytes)).toBeGreaterThan(0);
  expect(visit.path.split('/')[1]).toBe(project.path.split('/')[1]); // same signed-in user
});

test('the visit package in Storage is valid and holds what Field recorded', async () => {
  const uid = visit.path.split('/')[1];
  const bytes = await download(`users/${uid}/fieldVisits/${visit.id}/${visit.data.packageId}`);
  mkdirSync('artifacts', { recursive: true });
  zipPath = resolve('artifacts', `field-visit-${platform}.zip`);
  writeFileSync(zipPath, bytes);

  // The repo's own package validator (apps/field/tests/field-package-spec.mjs) on this ZIP.
  execFileSync('node', ['tests/field-package-spec.mjs', zipPath], { cwd: resolve('../apps/field'), stdio: 'inherit' });

  const files = unzipSync(bytes);
  const root = Object.keys(files).find((f) => f.endsWith('/metadata.json'))!.slice(0, -'metadata.json'.length);
  const meta = JSON.parse(strFromU8(files[root + 'metadata.json']));
  const zones = JSON.parse(strFromU8(files[root + 'zones.geojson']));
  const fv = meta.fieldVisit;
  console.log(`Package: ${zones.features.length} zones, ${fv.notes.length} notes, ${fv.photos.length} photos, project ${fv.projectId}`);

  expect(fv.projectId).toBe(project.id);
  const kinds = zones.features.map((f: any) => f.geometry?.type);
  expect(kinds).toContain('Polygon');
  expect(kinds).toContain('Point');
  expect(zones.features.some((f: any) => Math.round(Number(f.properties?.tapeFeet)) === TAPE_FT)).toBe(true);
  expect(fv.notes.some((n: any) => String(n.text).includes(NOTE))).toBe(true);
  if (platform === 'android') {
    expect(fv.photos.length).toBeGreaterThan(0);
    for (const p of fv.photos) expect(files[root + p.file], `photo ${p.file}`).toBeTruthy();
  }
});

test('Studio lists the visit in Field visits, linked to the project, and imports it', async ({ page }) => {
  test.setTimeout(300_000);
  await openStudioSignedIn(page);
  await page.getByRole('button', { name: /Field visits/ }).first().click();
  const row = page.locator(`li[data-visit="${visit.id}"]`);
  await expect(row).toBeVisible({ timeout: 60_000 });
  await expect(row).toContainText(`Linked to ${PROJECT}`);
  await page.screenshot({ path: `artifacts/studio-03-field-visits-${platform}.png` });

  // Studio adds Field visits to the projects on its own; press Add now if it hasn't yet.
  const imported = row.getByText('In your projects');
  const importBtn = row.getByRole('button', { name: /Add now|Try again/ });
  if (await importBtn.isVisible().catch(() => false)) await importBtn.click();
  await expect(imported).toBeVisible({ timeout: 60_000 });

  await row.getByRole('button', { name: /Open design/ }).click();
  await expect(page.getByText('Site plan', { exact: true })).toBeVisible({ timeout: 120_000 });
  if (platform !== 'ios') {
    await page.waitForTimeout(3000);
    await page.screenshot({ path: `artifacts/studio-04-design-${platform}.png` });
  }
});
