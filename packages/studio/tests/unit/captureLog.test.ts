// Capture diagnostics (src/gis/captureLog.ts): the per-capture log of sources, errors, image checks and
// missed opportunities, its health score, and what context.md and the capture windows get from it.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  CaptureLogger,
  captureGapLines,
  compareCaptureLogs,
  findOpportunities,
  healthHeadline,
  imageStats,
  imageVerdict,
  redactUrl,
  renderCaptureLogMarkdown,
  type CaptureFacts,
} from '../../src/gis/captureLog';
import { renderContextMarkdown, type PropertyReport } from '../../src/gis/captureReport';

const facts = (over: Partial<CaptureFacts['options']> = {}, report: Partial<CaptureFacts['report']> = {}): CaptureFacts => ({
  report: { images: [], footprint: [[0, 0], [10, 0], [10, 8], [0, 8]], parcelOutline: [[0, 0]], ...report },
  options: { streetView: true, googleSatellite: true, google3d: true, lidar: true, coverage: 'standard', ...over },
  year: 2026,
});

const logger = (googleKey: 'none' | 'set' = 'set', hostSources: string[] = []) => {
  let t = 0;
  return new CaptureLogger(
    { address: '1144 Amberwood Ln', createdAt: '2026-12-11T20:00:00.000Z', app: 'Landscape Logics for Windows 0.3.0', options: {}, googleKey, hostSources },
    () => (t += 100),
  );
};

test('redactUrl hides keys and tokens', () => {
  assert.equal(
    redactUrl('https://maps.googleapis.com/maps/api/staticmap?center=1,2&key=AIzaSECRET&zoom=19'),
    'https://maps.googleapis.com/maps/api/staticmap?center=1,2&key=…&zoom=19',
  );
  assert.equal(redactUrl('https://tile.googleapis.com/v1/3dtiles/x.glb?session=abc&key=k'), 'https://tile.googleapis.com/v1/3dtiles/x.glb?session=…&key=…');
});

test('a Google 403 is logged in full, becomes a high opportunity with the setup fix, and a gap line', async () => {
  const lg = logger();
  const run = lg.begin('aerial.google_satellite', 'Google satellite');
  const body = '{"error_message":"This API project is not authorized to use this API. Please ensure this API is activated in the Google Developers Console: https://console.cloud.google.com/apis/api/static_maps_backend?project=_"}';
  await run.request('https://maps.googleapis.com/maps/api/staticmap?key=SECRET', async () => ({ status: 403, body }), (r) => r.body);
  run.fail('Setup needed', body);
  const log = lg.update(facts());
  const rec = log.sources[0].requests[0];
  assert.equal(rec.status, 403);
  assert.ok(!rec.url.includes('SECRET'));
  assert.match(rec.error ?? '', /static_maps_backend\?project=_/, 'the whole reason, URL included');
  const opp = log.opportunities[0];
  assert.equal(opp.impact, 'high');
  assert.match(opp.what, /Google refused the Maps Static API \(403/);
  assert.match(opp.fix ?? '', /enable Maps Static API/);
  assert.equal(log.score, 100 - 12);
  assert.ok(captureGapLines(log).some((l) => l.includes('Google satellite view failed')));
  const md = renderCaptureLogMarkdown(log);
  assert.match(md, /Capture health: 88\/100/);
  assert.match(md, /## Errors, in full/);
  assert.ok(!md.includes('SECRET'));
});

test('a refused Street View metadata status (REQUEST_DENIED over HTTP 200) counts as a refusal', () => {
  const lg = logger();
  const run = lg.begin('street.streetview', 'Google Street View');
  run.attempt.requests.push({ url: 'x', status: 'REQUEST_DENIED', ms: 5, error: 'The provided API key is invalid.' });
  run.fail('Setup needed');
  const log = lg.update(facts());
  assert.match(log.opportunities[0].what, /Street View Static API \(REQUEST_DENIED: The provided API key is invalid/);
  assert.ok(captureGapLines(log)[0].startsWith('No Street View photos'));
});

test('Google Satellite left off with a key is a missed opportunity, but not on the Mac (Apple satellite)', () => {
  const off = findOpportunities({ sources: [], imageChecks: [], googleKey: 'set', hostSources: [] }, facts({ googleSatellite: false }));
  assert.ok(off.some((o) => o.what.startsWith('Google Satellite was turned off')));
  const mac = findOpportunities({ sources: [], imageChecks: [], googleKey: 'set', hostSources: ['appleAerial', 'lookAround', 'flyover'] }, facts({ googleSatellite: false }));
  assert.ok(!mac.some((o) => o.what.startsWith('Google Satellite')));
});

test('web captures explain that point-cloud LiDAR is desktop-only', () => {
  const opps = findOpportunities(
    { sources: [], imageChecks: [], googleKey: 'set', hostSources: [], app: 'Landscape Logics Web 0.1.0' },
    facts({ lidar: false }),
  );
  const lidar = opps.find((o) => /LiDAR|lidar/i.test(o.what));
  assert.ok(lidar);
  assert.equal(lidar!.impact, 'low');
  assert.match(lidar!.what, /desktop|Windows and Mac/i);
  assert.doesNotMatch(lidar!.what, /was off/);
  assert.doesNotMatch(lidar!.fix ?? '', /Tick USGS LiDAR/);
});

test('no key, lidar off and no outline are high; old Street View is flagged', () => {
  const opps = findOpportunities(
    { sources: [], imageChecks: [], googleKey: 'none', hostSources: [] },
    facts({ lidar: false }, { footprint: undefined, images: [{ file: 'a.jpg', source: 'Google Street View', kind: 'street', description: '', key: true, date: '2018-07' }] }),
  );
  assert.ok(opps.filter((o) => o.impact === 'high').length >= 3);
  assert.ok(opps.some((o) => /2018-07, 8 years old/.test(o.what)));
});

test('a source left running counts as failed, and partial tiles are reported', () => {
  const lg = logger();
  lg.begin('views3d.google', 'Google 3D views');
  const esri = lg.begin('aerial.esri', 'Esri World Imagery aerial');
  esri.tiles({ loaded: 14, total: 16, failures: { 'HTTP 404': 2 }, zoom: 19 });
  esri.image('aerial/esri_top_down.jpg');
  esri.partial('2 of 16 tiles missing (2 × HTTP 404)');
  const log = lg.update(facts());
  assert.equal(log.sources[0].status, 'failed');
  assert.match(log.sources[0].detail ?? '', /stopped before it finished/);
  assert.equal(log.summary.partial, 1);
  assert.match(renderCaptureLogMarkdown(log), /14 of 16 tiles at zoom 19/);
});

test('imageStats tells a blank, a soft and a sharp image apart', () => {
  const w = 64;
  const h = 64;
  const make = (f: (x: number, y: number) => [number, number, number]) => {
    const px = new Uint8ClampedArray(w * h * 4);
    for (let y = 0; y < h; y++)
      for (let x = 0; x < w; x++) {
        const [r, g, b] = f(x, y);
        px.set([r, g, b, 255], (y * w + x) * 4);
      }
    return px;
  };
  const blank = imageStats(make(() => [122, 138, 106]), w, h);
  assert.equal(imageVerdict(blank), 'blank');
  const soft = imageStats(make((x) => [100 + x, 120 + x, 90 + x]), w, h);
  assert.equal(imageVerdict(soft), 'soft');
  const sharp = imageStats(make((x, y) => ((x * 7 + y * 13) % 5 < 2 ? [30, 80, 30] : [200, 210, 190])), w, h);
  assert.equal(imageVerdict(sharp), 'ok');
  const canopy = imageStats(make(() => [40, 75, 35]), w, h);
  assert.ok(canopy.canopyShare > 0.9);
});

test('heavy canopy and soft aerials reach context.md as gaps; the health headline is short', () => {
  const lg = logger();
  lg.addImageCheck({ file: 'aerial/esri_closeup.jpg', width: 512, height: 512, meanLuma: 70, contrast: 20, sharpness: 3.1, blankShare: 0, canopyShare: 0.72, verdict: 'soft' });
  const log = lg.update(facts());
  const gaps = captureGapLines(log);
  assert.ok(gaps.some((g) => g.includes('`aerial/esri_closeup.jpg` is blurry')));
  assert.ok(gaps.some((g) => g.includes('Tree canopy covers about 72%')));
  const report = {
    address: '1144 Amberwood Ln',
    resolvedAddress: '1144 Amberwood Ln',
    lat: 43.2,
    lon: -77.4,
    geocodedLat: 43.2,
    geocodedLon: -77.4,
    createdAt: '2026-12-11T20:00:00.000Z',
    buildingTags: {},
    nearbyBuildings: 0,
    features: [],
    images: [],
    notes: [],
    sources: [],
    captureGaps: gaps,
  } as PropertyReport;
  const md = renderContextMarkdown(report);
  assert.match(md, /## What this capture is missing\n\n- `aerial\/esri_closeup.jpg` is blurry/);
  const head = healthHeadline(log);
  assert.ok(head.lines.length <= 4);
  assert.match(head.title, /^Capture health \d+\/100/);
});

test('compareCaptureLogs says what got better between two captures', () => {
  const a = logger();
  const sat = a.begin('aerial.google_satellite', 'Google satellite');
  sat.attempt.requests.push({ url: 'x', status: 403, ms: 1, error: 'not authorized' });
  sat.fail('Setup needed');
  const older = a.update(facts());
  const b = logger();
  const sat2 = b.begin('aerial.google_satellite', 'Google satellite');
  sat2.image('aerial/google_satellite_top_down.jpg');
  sat2.ok();
  const newer = b.update(facts());
  const lines = compareCaptureLogs(older, newer);
  assert.match(lines[0], /Health 88 → 100 \(\+12\)/);
  assert.ok(lines.some((l) => l.startsWith('Google satellite: FAILED (0 images) → OK (1 images)')));
  assert.ok(lines.some((l) => l.startsWith('Fixed: Google refused the Maps Static API')));
});
