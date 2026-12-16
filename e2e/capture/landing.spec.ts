import { test, type Page } from '@playwright/test';
import { mkdirSync } from 'node:fs';
import { join } from 'node:path';

// Captures the landing page's product screenshots from the real apps:
//  - Studio: the web app's dev server against the Firebase emulators, signed in with an emulator-only account,
//    showing the built-in Sample Backyard ("Explore the sample").
//  - Field: the browser build's built-in practice visit, with one fictional note typed in through the UI.
// Nothing here talks to the real Firebase project. Output: e2e/artifacts/captures/*.png
const OUT = join(process.cwd(), 'artifacts', 'captures');
mkdirSync(OUT, { recursive: true });
const STUDIO = process.env.STUDIO_URL ?? 'http://127.0.0.1:5178';
const FIELD = process.env.FIELD_URL ?? 'http://127.0.0.1:5180';
// The emulator account's name, shown in Studio's account chip (the sign-in token otherwise says "Field E2E").
const DEMO_NAME = 'Sample Designer';

function logPage(page: Page) {
  page.on('console', (m) => { if (m.type() === 'error') console.log(`[browser error] ${m.text().slice(0, 300)}`); });
  page.on('pageerror', (e) => console.log(`[browser exception] ${e.message.slice(0, 300)}`));
}

async function dump(page: Page, label: string) {
  const text = await page.locator('body').innerText().catch((e) => `(no text: ${e})`);
  console.log(`----- ${label}: page text (${page.url()}) -----\n${text.slice(0, 3000)}\n-----`);
}

async function shot(page: Page, name: string) {
  await page.screenshot({ path: join(OUT, `${name}.png`), animations: 'disabled', caret: 'hide' });
  console.log(`captured ${name}.png`);
}

async function settle(page: Page, ms: number) {
  await page.waitForLoadState('networkidle', { timeout: 20_000 }).catch(() => undefined);
  await page.waitForTimeout(ms);
}

test('Studio: Sample Backyard and projects', async ({ browser }) => {
  test.setTimeout(720_000); // software WebGL on a CI runner can take minutes per 3D view
  const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2 });
  const page = await context.newPage();
  logPage(page);
  // The editor warns before leaving an unsaved sample; accept so navigation can go on.
  page.on('dialog', (dialog) => dialog.accept().catch(() => undefined));
  const gl = await page.evaluate(() => Boolean(document.createElement('canvas').getContext('webgl2'))).catch(() => false);
  console.log(`WebGL2 available: ${gl}`);
  // Rename the emulator account before it is created, so the name is right everywhere Studio reads it.
  await page.route('**/accounts:signInWithIdp**', async (route) => {
    const body = (route.request().postData() ?? '')
      .replaceAll('Field E2E', DEMO_NAME)
      .replaceAll('Field%20E2E', encodeURIComponent(DEMO_NAME))
      .replaceAll('Field+E2E', DEMO_NAME.replaceAll(' ', '+'))
      .replaceAll('Field%2520E2E', encodeURIComponent(encodeURIComponent(DEMO_NAME)));
    await route.continue({ postData: body });
  });
  try {
    await page.goto(STUDIO + '/');
    const signIn = page.getByRole('button', { name: /Continue with Google/ });
    await signIn.waitFor({ state: 'visible', timeout: 60_000 }).catch(() => undefined);
    if (await signIn.isVisible()) await signIn.click();
    await page.getByRole('button', { name: /New project/ }).first().waitFor({ timeout: 90_000 });
    await settle(page, 4_000);
    await shot(page, 'studio-projects');

    // Open the built-in sample and let the 3D scene, plants and textures load.
    await page.getByRole('button', { name: /Explore the sample/ }).first().click();
    await page.getByRole('button', { name: 'Split', exact: true }).waitFor({ timeout: 90_000 });
    await page.keyboard.press('Escape');
    await page.getByRole('button', { name: 'Split', exact: true }).click();
    await settle(page, 12_000);
    await shot(page, 'studio-split');

    await page.getByRole('button', { name: '3D', exact: true }).click();
    await settle(page, 10_000);
    await shot(page, 'studio-3d');

    await page.getByRole('button', { name: 'Plan', exact: true }).click();
    await settle(page, 5_000);
    await shot(page, 'studio-plan');

    // Save the sample, then go back to the projects home, which should now list it.
    const save = page.getByRole('button', { name: /Not saved/ });
    if (await save.isVisible().catch(() => false)) {
      await save.click().catch(() => undefined);
      await settle(page, 3_000);
      await page.keyboard.press('Escape');
    }
    await page.goto(STUDIO + '/', { waitUntil: 'domcontentloaded', timeout: 60_000 });
    await page.getByRole('button', { name: /New project/ }).first().waitFor({ timeout: 60_000 });
    await settle(page, 6_000);
    await shot(page, 'studio-projects-saved');
    const pipeline = page.getByRole('button', { name: /^Pipeline$/ });
    if (await pipeline.isVisible().catch(() => false)) {
      await pipeline.click();
      await settle(page, 3_000);
      await shot(page, 'studio-pipeline');
    }
  } catch (e) {
    await dump(page, 'Studio');
    await shot(page, 'studio-failure').catch(() => undefined);
    throw e;
  } finally {
    await context.close();
  }
});

async function openPractice(page: Page) {
  await page.goto(FIELD + '/field/');
  await page.getByRole('button', { name: /Open a practice visit/ }).click({ timeout: 90_000 });
  await page.getByRole('button', { name: /Site map/ }).waitFor({ timeout: 60_000 });
  await settle(page, 4_000);
}

async function addNote(page: Page) {
  await page.getByRole('button', { name: /^Notes$/ }).click();
  await page.locator('select').first().selectOption({ label: 'Back lawn' }).catch(() => undefined);
  await page.getByPlaceholder('What should the proposal account for?')
    .fill('Low spot by the back fence holds water after rain. Regrade and add a dry creek bed before the new planting.');
  await page.getByRole('button', { name: /Save note/ }).click();
  for (const tag of ['Drainage issue', 'Client wants patio']) {
    const button = page.getByRole('button', { name: tag, exact: true });
    if (await button.isVisible().catch(() => false)) await button.click();
  }
  const dismiss = page.getByRole('button', { name: /^Dismiss$/ });
  if (await dismiss.isVisible().catch(() => false)) await dismiss.click();
  await settle(page, 1_500);
}

for (const device of [
  { name: 'desktop', viewport: { width: 1600, height: 1000 }, deviceScaleFactor: 1.5, isMobile: false, hasTouch: false },
  { name: 'phone', viewport: { width: 430, height: 932 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true },
]) {
  test(`Field: practice visit (${device.name})`, async ({ browser }) => {
    const { name, ...options } = device;
    const context = await browser.newContext(options);
    const page = await context.newPage();
    logPage(page);
    try {
      await page.goto(FIELD + '/field/');
      await page.getByRole('button', { name: /Open a practice visit/ }).waitFor({ timeout: 90_000 });
      await settle(page, 2_000);
      await shot(page, `field-${name}-home`);
      await openPractice(page);
      await shot(page, `field-${name}-map`);
      await addNote(page);
      await page.evaluate(() => window.scrollTo(0, 0));
      await shot(page, `field-${name}-notes`);
    } catch (e) {
      await dump(page, `Field ${name}`);
      await shot(page, `field-${name}-failure`).catch(() => undefined);
      throw e;
    } finally {
      await context.close();
    }
  });
}
