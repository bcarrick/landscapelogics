import { test, type Page } from '@playwright/test';

export const PROJECT = process.env.PROJECT ?? 'E2E Garden TEST';
export const E2E_EMAIL = (process.env.E2E_EMAIL ?? 'field-e2e@example.com').toLowerCase();
export const NOTE = 'TEST note from the end-to-end run: keep the maple, regrade the swale';
export const TAPE_FT = 24;

/** Opens Studio with the Field visits inbox switched on and signs in with the emulator-only test account. */
export async function openStudioSignedIn(page: Page) {
  // CI can't download artifacts here, so the browser's own messages and errors go to the job log.
  page.on('console', (m) => { if (m.type() === 'error' || m.type() === 'warning') console.log(`[browser ${m.type()}] ${m.text()}`); });
  page.on('pageerror', (e) => console.log(`[browser exception] ${e.message}`));
  await page.addInitScript(() => {
    const key = 'groundwork.config.v1';
    const saved = JSON.parse(localStorage.getItem(key) ?? '{}');
    saved.features = { ...(saved.features ?? {}), fieldVisits: true };
    localStorage.setItem(key, JSON.stringify(saved));
  });
  await page.goto('/');
  const signIn = page.getByRole('button', { name: /Continue with Google/ });
  await signIn.waitFor({ state: 'visible', timeout: 60_000 }).catch(() => undefined);
  if (await signIn.isVisible()) await signIn.click();
  await page.getByRole('button', { name: /New project/ }).first().waitFor({ timeout: 60_000 });
}

/** After a failed test, prints what the page showed, since the job log is all CI keeps that we can read. */
export function dumpPageOnFailure() {
  test.afterEach(async ({ page }, info) => {
    if (info.status === info.expectedStatus) return;
    const text = await page.locator('body').innerText().catch((e) => `(no text: ${e})`);
    console.log(`----- page text at failure (${page.url()}) -----\n${text.slice(0, 4000)}\n-----`);
  });
}
