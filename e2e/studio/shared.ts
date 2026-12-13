import type { Page } from '@playwright/test';

export const PROJECT = process.env.PROJECT ?? 'E2E Garden TEST';
export const E2E_EMAIL = (process.env.E2E_EMAIL ?? 'field-e2e@example.com').toLowerCase();
export const NOTE = 'TEST note from the end-to-end run: keep the maple, regrade the swale';
export const TAPE_FT = 24;

/** Opens Studio with the Field visits inbox switched on and signs in with the emulator-only test account. */
export async function openStudioSignedIn(page: Page) {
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
