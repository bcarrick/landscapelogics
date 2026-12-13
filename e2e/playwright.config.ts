import { defineConfig } from '@playwright/test';

// Studio (the web app's dev server, started with VITE_FIREBASE_EMULATORS) against the Firebase emulators.
export default defineConfig({
  testDir: 'studio',
  timeout: 180_000,
  expect: { timeout: 30_000 },
  retries: 0,
  workers: 1,
  reporter: [['list'], ['html', { open: 'never', outputFolder: 'artifacts/playwright-report' }]],
  outputDir: 'artifacts/playwright',
  use: {
    baseURL: process.env.STUDIO_URL ?? 'http://127.0.0.1:5178',
    viewport: { width: 1440, height: 900 },
    trace: 'retain-on-failure',
    screenshot: 'on',
    video: 'retain-on-failure',
  },
});
