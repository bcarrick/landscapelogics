// Step 1 of the run, before Field: sign in to Studio and create the CRM project that the Field visit links to.
import { test, expect } from '@playwright/test';
import { collectionGroup, waitFor } from './emulator';
import { PROJECT, dumpPageOnFailure, openStudioSignedIn } from './shared';

dumpPageOnFailure();

test('Studio creates the TEST project that Field will link to', async ({ page }) => {
  await openStudioSignedIn(page);
  await page.screenshot({ path: 'artifacts/studio-01-signed-in.png' });

  await page.getByRole('button', { name: /New project/ }).first().click();
  const dialog = page.locator('.modal'); // Studio's Modal has no dialog role
  await expect(dialog.getByText('Project name')).toBeVisible();
  const name = dialog.locator('input:focus');
  await name.fill(PROJECT);
  await dialog.getByRole('button', { name: 'Create project' }).click();

  const project = await waitFor('the project in Firestore', async () =>
    (await collectionGroup('projects')).find((d) => (d.data.meta as any)?.name === PROJECT && !d.data.deleted),
  );
  console.log(`Seeded project ${project.id} at ${project.path}`);
  await page.screenshot({ path: 'artifacts/studio-02-project-created.png' });
});
