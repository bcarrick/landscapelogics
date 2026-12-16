import { defineConfig } from '@playwright/test';

// Landing-page product captures (.github/workflows/landing-captures.yml). Not a test suite: each spec drives the
// real Studio and Field builds with sample data and writes PNGs to artifacts/captures for the website.
export default defineConfig({
  testDir: 'capture',
  timeout: 240_000,
  expect: { timeout: 60_000 },
  retries: 0,
  workers: 1,
  reporter: [['list']],
  outputDir: 'artifacts/capture-runs',
  use: {
    trace: 'off',
    screenshot: 'off',
    video: 'off',
    colorScheme: 'light',
    timezoneId: 'America/New_York',
    locale: 'en-US',
    launchOptions: {
      // Software WebGL2 so Studio's 3D view renders on a GPU-less runner.
      args: ['--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist', '--enable-webgl'],
    },
  },
});
