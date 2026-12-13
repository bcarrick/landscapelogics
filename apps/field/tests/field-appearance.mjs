import assert from 'node:assert/strict';
import { mkdir } from 'node:fs/promises';
import { join } from 'node:path';

const { chromium, webkit } = await import(process.env.GW_PLAYWRIGHT ?? 'playwright');
const origin = process.env.GW_TEST_ORIGIN ?? 'http://127.0.0.1:5180';
const shots = process.env.GW_SCREENSHOT_DIR;

const linear = (value) => {
  const s = value / 255;
  return s < 0.04045 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
};
const luminance = (css) => {
  const [r, g, b] = css.match(/[\d.]+/g).map(Number).map(linear);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
};
const contrast = (a, b) => {
  const channels = [luminance(a), luminance(b)];
  return (Math.max(...channels) + 0.05) / (Math.min(...channels) + 0.05);
};

for (const [name, engine] of [['Chromium', chromium], ['WebKit', webkit]]) {
  const browser = await engine.launch();
  try {
    const context = await browser.newContext({ viewport: { width: 393, height: 852 }, hasTouch: true, isMobile: true, colorScheme: 'dark' });
    const page = await context.newPage();
    await page.goto(origin + '/field/');
    await page.getByRole('heading', { name: 'Field visits', exact: true }).waitFor();
    await page.waitForFunction(() => document.documentElement.dataset.studioTheme === 'dark');
    if (shots && name === 'Chromium') {
      await mkdir(shots, { recursive: true });
      await page.screenshot({ path: join(shots, 'dark-home.png'), fullPage: true });
    }
    await page.getByRole('button', { name: 'Field settings' }).click();
    const appearance = page.getByRole('group', { name: 'Appearance' });
    assert.deepEqual(await appearance.getByRole('radio').evaluateAll((items) => items.map((item) => item.value)), ['dark', 'light', 'blueprint', 'terracotta', 'dusk', 'signal']);
    await appearance.getByRole('radio', { name: /Daylight/ }).check();
    await page.waitForFunction(() => document.documentElement.dataset.studioTheme === 'light');
    await page.reload();
    await page.waitForFunction(() => document.documentElement.dataset.studioTheme === 'light');
    await page.getByRole('button', { name: 'Field settings' }).click();
    await appearance.getByRole('radio', { name: /Dusk/ }).check();
    await page.waitForFunction(() => document.documentElement.dataset.studioTheme === 'dusk');
    await page.emulateMedia({ colorScheme: 'light' });
    assert.equal(await page.evaluate(() => document.documentElement.dataset.studioTheme), 'dusk', 'system appearance must not replace the explicit Studio theme');
    await page.emulateMedia({ colorScheme: 'dark' });
    await appearance.getByRole('radio', { name: /Landscape Logics/ }).check();
    await page.waitForFunction(() => document.documentElement.dataset.studioTheme === 'dark');

    await page.getByRole('button', { name: 'Back', exact: true }).click();
    await page.getByRole('button', { name: /Open a practice visit/ }).click();
    await page.getByLabel('Site map', { exact: true }).waitFor();
    if (shots && name === 'Chromium') {
      await page.getByRole('button', { name: 'LiDAR terrain' }).waitFor();
      await page.screenshot({ path: join(shots, 'dark-site-map.png'), fullPage: true });
    }
    await page.getByRole('button', { name: 'Notes', exact: true }).click();
    const colors = await page.evaluate(() => {
      const input = getComputedStyle(document.querySelector('textarea'));
      const button = getComputedStyle(document.querySelector('.note-actions .field-btn.primary'));
      const body = getComputedStyle(document.documentElement);
      return { input: [input.color, input.backgroundColor], button: [button.color, button.backgroundColor], body: [body.color, body.backgroundColor] };
    });
    for (const [surface, [ink, bg]] of Object.entries(colors)) {
      assert(contrast(ink, bg) >= 7, `${surface} contrast is below 7:1`);
    }
    console.log(`${name}: six Studio themes, saved choice, system-independent selection and 7:1 dark contrast passed.`);
  } finally { await browser.close(); }
}
