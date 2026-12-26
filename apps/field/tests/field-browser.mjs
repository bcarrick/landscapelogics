/** Run against a local, built Landscape Logics server with GW_FIELD_KEY configured. */
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { strFromU8, unzipSync } from 'fflate';
import { connectionTo } from './field-connection.mjs';

const { chromium, webkit } = await import(process.env.GW_PLAYWRIGHT ?? 'playwright');
const origin = process.env.GW_TEST_ORIGIN ?? 'http://127.0.0.1:5180';
const key = process.env.GW_FIELD_KEY ?? 'landscapelogics-test-team-key-321';
const screenshot = process.env.GW_FIELD_SCREENSHOT;
const launch = { headless: true };
const fix = { longitude: -77.5813, latitude: 43.1283, accuracy: 2 };
const jpeg = await readFile(new URL('../public/field/icon-192.png', import.meta.url));
const parcel = { features: [{
  attributes: { OBJECTID: 1, COUNTYSBL: 'TRAINING-01', PRINTKEY: 'TEST-1', PARCELADDRESS: 'Example property' },
  geometry: { rings: [[[-77.58175, 43.12795], [-77.58090, 43.12795],
    [-77.58090, 43.12865], [-77.58175, 43.12865], [-77.58175, 43.12795]]] },
}] };

async function run(name, engine) {
  const connection = await connectionTo(origin);
  const server = connection.origin;
  const browser = await engine.launch(name === 'Chromium' ? { ...launch,
    args: ['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream'] } : launch);
  try {
    const context = await browser.newContext({ viewport: { width: 393, height: 852 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true,
      geolocation: fix });
    await connection.install(context);
    await context.grantPermissions(['geolocation']);
    const page = await context.newPage();
    const bugs = [];
    page.on('pageerror', (e) => bugs.push(e.message));
    page.on('requestfailed', req => { if (name === 'WebKit') console.log('Request failed', req.url(), req.failure()); });
    await context.route(/services1\.arcgis\.com.*Monroe_County_Parcels.*query/, (route) => route.fulfill({
      json: parcel, headers: { 'Access-Control-Allow-Origin': '*' },
    }));
    await context.route(/orthos\.its\.ny\.gov.*MapServer\/export/, (route) => {
      const url = new URL(route.request().url());
      const [xmin, ymin, xmax, ymax] = url.searchParams.get('bbox').split(',').map(Number);
      const headers = { 'Access-Control-Allow-Origin': '*' };
      return url.searchParams.get('f') === 'json'
        ? route.fulfill({ json: { extent: { xmin, ymin, xmax, ymax } }, headers })
        : route.fulfill({ body: jpeg, contentType: 'image/png', headers });
    });
    // A page-local fetch fixture bypasses network interception differences between Chromium
    // and WebKit, which can hand remote binary CORS requests to their own network process.
    await page.addInitScript((tiffs) => {
      const fetchLive = window.fetch.bind(window);
      window.fetch = (value, options) => {
        const uri = typeof value === 'string' ? value : value.url ?? String(value);
        const url = new URL(uri, location.href);
        if (url.host !== 'elevation.nationalmap.gov' || !url.pathname.endsWith('/exportImage')) return fetchLive(value, options);
        const size = url.searchParams.get('size')?.split(',')[0];
        const encoded = tiffs[size];
        if (!encoded) throw new Error('Unexpected 3DEP fixture grid size ' + size);
        return Promise.resolve(new Response(Uint8Array.from(atob(encoded), (x) => x.charCodeAt(0)), { headers: { 'Content-Type': 'image/tiff' } }));
      };
    }, Object.fromEntries([106].map((n) => [n, fixtureTiff(n).toString('base64')])));
    await context.route(/USA_Structures_View.*query/, (route) => route.fulfill({
      json: { features: [{
        attributes: { PROP_ADDR: 'Public test property', LATITUDE: fix.latitude, LONGITUDE: fix.longitude },
        geometry: { rings: [[[-77.58134, 43.12827], [-77.58126, 43.12827], [-77.58126, 43.12831], [-77.58134, 43.12827]]] },
      }] }, headers: { 'Access-Control-Allow-Origin': '*' },
    }));

    await page.goto(server + '/field/');
    await page.waitForFunction(() => Boolean(navigator.serviceWorker.controller));
    const manifest = await page.evaluate(() => fetch('/field/manifest.webmanifest').then((r) => r.json()));
    assert.equal(manifest.display, 'standalone');
    if (screenshot && name === 'Chromium') await page.screenshot({ path: join(dirname(screenshot), 'field-home.png'), fullPage: true });
    await page.getByRole('button', { name: 'Start visit' }).click({ timeout: 25_000 });
    await page.getByRole('button', { name: 'Job pack', exact: true }).click();
    await page.getByRole('button', { name: 'Download job pack' }).click();
    try { await page.getByText('The job pack is ready for offline use.').waitFor({timeout: 15000}); } catch(error) {
      console.error(name, await page.locator('.field-pack-list').allTextContents(), await page.locator('.field-banner').allTextContents());
      throw error;
    }
    await page.getByRole('button', { name: 'Field settings' }).click();
    await page.getByLabel('Team key').fill(key);
    await page.getByRole('button', { name: 'Connect', exact: true }).click();
    await page.getByText('Landscape Logics is connected. Saved visits will sync automatically.').waitFor();
    await page.getByRole('button', { name: 'Back', exact: true }).click();
    // Reopen the map while connected once, then verify navigation and persistence offline.
    await page.getByRole('button', { name: 'Site map', exact: true }).click();
    await connection.online(page, false);
    await page.goto(server + '/field/?offline-check=1');
    await page.getByRole('button', { name: 'Draw zone', exact: true }).click();
    const map = page.getByLabel('Site map', { exact: true });
    const box = await map.boundingBox();
    assert(box && box.width <= 393);
    await page.getByLabel('Name', { exact: true }).fill('Entry garden');
    for (const [x, y] of [[.35, .44], [.61, .44], [.59, .60], [.38, .64]]) {
      await page.mouse.click(box.x + box.width * x, box.y + box.height * y);
    }
    await page.getByRole('button', { name: 'Save feature' }).click();
    await page.getByLabel('Tape length (ft)').fill('48.5');
    await page.getByLabel('Tape area (sq ft)').fill('105');
    await page.getByRole('button', { name: 'Save measurements' }).click();
    await page.getByRole('button', { name: 'Zone notes' }).click();
    await page.getByLabel('New note').fill('Client asked about a patio near the entry.');
    await page.getByRole('button', { name: 'Save note' }).click();
    await page.getByRole('button', { name: 'Client wants patio' }).click();
    const task = page.getByRole('checkbox', { name: /Client wants patio/ });
    await task.click();
    await page.waitForFunction(() => document.querySelector('.field-task-list input')?.checked);

    await page.getByRole('button', { name: 'Site map', exact: true }).click();
    await page.getByRole('button', { name: 'Walk perimeter' }).click();
    await page.getByRole('button', { name: 'Capture', exact: true }).click();
    if (name === 'Chromium') {
      await page.getByRole('button', { name: 'Start camera' }).click();
      await page.evaluate(() => window.dispatchEvent(new DeviceOrientationEvent('deviceorientationabsolute',
        { absolute: true, alpha: 0, beta: 85, gamma: 0 })));
      await page.getByRole('button', { name: 'Take photo' }).click();
    } else {
      await page.locator('.camera-dialog input[type=file]').setInputFiles({ name: 'test.png', mimeType: 'image/png', buffer: jpeg });
    }
    await page.getByText('Side 1 · 2 of', { exact: false }).waitFor();
    await page.getByRole('button', { name: 'Pause', exact: true }).click();
    await page.getByRole('button', { name: 'Trace GPS', exact: true }).click();
    await page.getByLabel('Name', { exact: true }).fill('Test GPS edge');
    for (const step of [1, 2]) {
      await context.setGeolocation({ ...fix, longitude: fix.longitude + step * 0.0001 });
      await page.waitForFunction((minimum) => Number(document.querySelector('.zone-editor .field-measures span b')?.textContent ?? 0) >= minimum, step);
    }
    await page.getByRole('button', { name: 'Save feature' }).click();
    if (screenshot && name === 'Chromium') await page.screenshot({ path: screenshot, fullPage: true });
    await page.getByRole('button', { name: 'Job pack', exact: true }).click();
    const downloading = page.waitForEvent('download');
    await page.getByRole('button', { name: 'Export visit ZIP' }).click();
    const archive = await downloading;
    const output = join('/tmp', `landscapelogics-field-test-${name.toLowerCase()}.zip`);
    await archive.saveAs(output);
    const contents = unzipSync(await readFile(output));
    const file = (pattern) => Object.keys(contents).find((f) => f.endsWith(pattern));
    const report = JSON.parse(strFromU8(contents[file('/metadata.json')]));
    const features = JSON.parse(strFromU8(contents[file('/zones.geojson')]));
    assert.equal(report.fieldVisit.tasks[0].done, true);
    assert.equal(report.fieldVisit.notes[0].text, 'Client asked about a patio near the entry.');
    assert.equal(report.fieldVisit.photos.length, 1);
    assert.equal(report.fieldVisit.photos[0].checkpointId, '0-corner-0');
    assert.equal(features.features[0].properties.tapeSqFt, 105);
    assert.equal(features.features[0].properties.tapeFeet, 48.5);
    const trace = features.features.find((feature) => feature.properties.name === 'Test GPS edge');
    assert.equal(trace.geometry.type, 'LineString');
    assert.equal(trace.properties.method, 'gps');
    assert(trace.properties.mapFeet > 20);
    assert(file('.landscapelogics') && file('/elevation.json'));
    assert.match(strFromU8(contents[file('/context.md')]), /Landscape Logics field visit instructions/);
    assert(Object.keys(contents).some((f) => f.endsWith('.jpg')));
    if (name === 'Chromium') { assert.equal(report.fieldVisit.photos[0].heading, 0); assert.equal(report.fieldVisit.photos[0].fix.accuracy, 2); }

    await page.goto(server + '/field/?offline-check=2');
    await page.getByRole('button', { name: 'Job pack', exact: true }).click();
    await page.getByText('Map resources are saved on this device.').waitFor();
    await connection.online(page, true);
    await page.getByRole('button', { name: 'Field settings' }).click();
    await page.getByRole('button', { name: 'Sync now' }).click();
    await page.getByText('0 pending visits').waitFor({ timeout: 30_000 });
    const list = await context.request.get(server + '/api/field-visits', { headers: { Authorization: `Bearer ${key}` } });
    const entry = (await list.json()).find((x) => x.id === report.fieldVisit.id);
    assert.equal(entry.revision, report.fieldVisit.revision);
    const forbidden = await context.request.get(server + '/api/field-visits');
    assert.equal(forbidden.status(), 401);
    await page.getByRole('button', { name: 'Sync inbox' }).click();
    await page.getByRole('button', { name: 'Open visit ZIP' }).waitFor();
    await page.locator('input[accept=".zip,application/zip"]').setInputFiles(output);
    await page.getByRole('button', { name: 'Open in Landscape Logics' }).click();
    await page.waitForURL(server + '/');
    await page.getByRole('button', { name: /Open project file/i }).waitFor();
    const design = await page.evaluate(() => new Promise((resolve, reject) => {
      const open = indexedDB.open('groundwork-projects');
      open.onerror = () => reject(open.error);
      open.onsuccess = () => {
        const read = open.result.transaction('projects').objectStore('projects').getAll();
        read.onerror = () => reject(read.error);
        read.onsuccess = () => resolve(read.result[0]);
      };
    }));
    assert(design.objects.some((obj) => obj.type === 'hardscape' && obj.name === 'Entry garden'));
    assert.deepEqual(design.crm.fieldChecklist.map(({ text, done }) => ({ text, done })), [{ text: 'Client wants patio', done: true }]);
    assert.deepEqual(bugs, []);
    console.log(`${name}: installable shell, job pack, offline drawing/notes/photo/ZIP, reconnect sync, and Studio import passed.`);
  } finally {
    await browser.close();
    connection.close();
  }
}

function fixtureTiff(size) {
  // Uncompressed, one strip, little endian Float32 (same wire layout used by USGS 3DEP).
  const tags = [
    [256, 4, size], [257, 4, size], [258, 3, 32], [259, 3, 1],
    [273, 4, 0], [277, 3, 1], [278, 4, size], [279, 4, size * size * 4], [339, 3, 3],
  ];
  const offset = 8 + 2 + tags.length * 12 + 4;
  tags[4][2] = offset;
  const out = Buffer.alloc(offset + size * size * 4);
  out.write('II', 0); out.writeUInt16LE(42, 2); out.writeUInt32LE(8, 4); out.writeUInt16LE(tags.length, 8);
  tags.forEach(([tag, type, value], i) => {
    const position = 10 + i * 12;
    out.writeUInt16LE(tag, position); out.writeUInt16LE(type, position + 2); out.writeUInt32LE(1, position + 4);
    out.writeUInt32LE(value, position + 8);
  });
  for (let i = 0; i < size * size; i++) out.writeFloatLE(121 + i / size / 100, offset + i * 4);
  return out;
}

const selected = process.argv.slice(2);
if (!selected.length || selected.includes('chromium')) await run('Chromium', chromium);
if (!selected.length || selected.includes('webkit')) await run('WebKit', webkit);
