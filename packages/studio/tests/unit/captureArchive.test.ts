// Saved Property Captures (src/cloud/captureArchiveModel.ts): Storage names and paths, the manifest, the Firestore
// record, merging the two lookups, and the upload queue's retries.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  MANIFEST_FILE,
  buildCaptureManifest,
  captureFilePath,
  contentTypeFor,
  coverPath,
  groupImages,
  isRetryableStorageError,
  manifestFromStorageItems,
  mergeCaptureRecords,
  newCaptureId,
  newCaptureRecord,
  parseCaptureManifest,
  parseCaptureRecord,
  pathFromStorageName,
  safePropertyId,
  storageNameFor,
  uploadAll,
  withRetry,
  type CaptureRecord,
} from '../../src/cloud/captureArchiveModel';
import type { PropertyReport } from '../../src/gis/captureReport';

const SAFE = /^[A-Za-z0-9._-]{1,200}$/;

test('Storage names flatten subfolders, stay safe and never collide', () => {
  const taken = new Set<string>();
  assert.equal(storageNameFor('aerial/esri_top_down.jpg', taken), 'aerial__esri_top_down.jpg');
  assert.equal(storageNameFor('context.md', taken), 'context.md');
  assert.equal(storageNameFor('aerial__esri_top_down.jpg', taken), 'aerial__esri_top_down_2.jpg');
  for (const odd of ['../../etc/passwd', 'street/Front yard (1).jpg', '.hidden', 'a\\b.txt', '', MANIFEST_FILE, 'x'.repeat(400) + '.jpg']) {
    const name = storageNameFor(odd, taken);
    assert.match(name, SAFE, odd);
    assert.notEqual(name, MANIFEST_FILE);
    assert.ok(!name.startsWith('.'), name);
  }
  assert.equal(storageNameFor('../../etc/passwd', new Set()), 'etc__passwd');
});

test('paths refuse unsafe ids', () => {
  assert.equal(captureFilePath('u1', 'p1', 'cap-1', 'a.jpg'), 'users/u1/captures/p1/cap-1/a.jpg');
  assert.throws(() => captureFilePath('u1', '../p', 'cap-1', 'a.jpg'));
  assert.throws(() => captureFilePath('u1', 'p1', 'cap-1', 'a/b.jpg'));
  assert.throws(() => captureFilePath('u1', 'p1', 'cap-1', '..'));
});

test('capture ids sort by time and project ids fall back when unsafe', () => {
  const a = newCaptureId(Date.UTC(2026, 11, 16, 22, 30, 5), () => 0.5);
  const b = newCaptureId(Date.UTC(2026, 11, 16, 22, 31, 0), () => 0.1);
  assert.match(a, /^cap-20261216-223005-[0-9a-z]{6}$/);
  assert.ok(a < b);
  assert.equal(safePropertyId('proj_123', 'cap-x'), 'proj_123');
  assert.equal(safePropertyId('bad/id', 'cap-x'), 'cap-x');
  assert.equal(safePropertyId(undefined, 'cap-x'), 'cap-x');
});

test('content types and the cover image', () => {
  assert.equal(contentTypeFor('aerial/x.JPG'), 'image/jpeg');
  assert.equal(contentTypeFor('context.md'), 'text/markdown; charset=utf-8');
  assert.equal(contentTypeFor('12 Main St.landscapelogics'), 'application/json');
  assert.equal(contentTypeFor('12 Main St.gwnative'), 'application/json');
  assert.equal(contentTypeFor('mystery.bin'), 'application/octet-stream');
  assert.equal(coverPath(['context.md', 'street/a.jpg', 'aerial/usgs_top_down.jpg']), 'aerial/usgs_top_down.jpg');
  assert.equal(coverPath(['context.md', 'street/a.jpg', 'street/b.jpg'], { images: [{ file: 'street/b.jpg', key: true } as never] }), 'street/b.jpg');
  assert.equal(coverPath(['context.md']), '');
});

const report = {
  address: '12 Main St, Webster, NY',
  resolvedAddress: '12 Main Street, Webster, NY 14580',
  lat: 43.2,
  lon: -77.4,
  createdAt: '2026-12-16T22:00:00.000Z',
  generator: { app: 'Landscape Logics Web', version: '0.1.0', commit: 'abc123' },
  captureHealth: 82,
  designFile: '12 Main St.landscapelogics',
  images: [
    { file: 'street/sv_01.jpg', kind: 'street', source: 'Google', description: 'Front', key: true, headingDeg: 180 },
    { file: 'aerial/esri_top_down.jpg', kind: 'aerial', source: 'Esri', description: 'Top down', key: true },
    { file: 'views3d/orbit_01.jpg', kind: 'orbit', source: 'Google 3D', description: 'Orbit', key: false },
  ],
} as unknown as PropertyReport;

test('the manifest groups images by phase and keeps every file with its original path', () => {
  const m = buildCaptureManifest({
    captureId: 'cap-1',
    propertyId: 'p1',
    address: 'typed',
    report,
    savedAt: new Date('2026-12-16T22:05:00Z'),
    files: [
      { path: 'aerial/esri_top_down.jpg', storageName: 'aerial__esri_top_down.jpg', size: 100 },
      { path: 'street/sv_01.jpg', storageName: 'street__sv_01.jpg', size: 80 },
      { path: 'context.md', storageName: 'context.md', size: 10 },
    ],
  });
  assert.equal(m.address, '12 Main St, Webster, NY');
  assert.equal(m.createdAt, '2026-12-16T22:00:00.000Z');
  assert.equal(m.savedAt, '2026-12-16T22:05:00.000Z');
  assert.equal(m.generator, 'Landscape Logics Web 0.1.0 abc123');
  assert.deepEqual(m.phases.map((p) => p.kind), ['aerial', 'street', 'orbit']);
  assert.equal(m.files.find((f) => f.path === 'street/sv_01.jpg')?.kind, 'street');
  assert.equal(m.files.find((f) => f.path === 'context.md')?.contentType, 'text/markdown; charset=utf-8');

  const back = parseCaptureManifest(JSON.parse(JSON.stringify(m)));
  assert.deepEqual(back?.files.map((f) => f.path), ['aerial/esri_top_down.jpg', 'street/sv_01.jpg', 'context.md']);
  assert.equal(parseCaptureManifest({ schemaVersion: 2 }), null);
  const tampered = parseCaptureManifest({ ...m, files: [...m.files, { path: '../x', storageName: 'x', size: 1 }, { path: 'y', storageName: 'a/b', size: 1 }] });
  assert.equal(tampered?.files.length, 3);
});

test('images group by phase for the viewer', () => {
  const groups = groupImages([
    { path: 'aerial/a.jpg', storageName: 'a', size: 1, contentType: 'image/jpeg', kind: 'aerial' },
    { path: 'street/b.jpg', storageName: 'b', size: 1, contentType: 'image/jpeg' },
    { path: 'context.md', storageName: 'c', size: 1, contentType: 'text/markdown' },
    { path: 'zones/z.jpg', storageName: 'z', size: 1, contentType: 'image/jpeg' },
  ]);
  assert.deepEqual(groups.map((g) => [g.label, g.files.length]), [['Aerials', 1], ['Street View', 1], ['Zones', 1]]);
});

test('records link every project once and read back safely', () => {
  const r = newCaptureRecord({
    id: 'cap-1', propertyId: 'design1', propertyIds: ['open1', 'design1', undefined, 'bad/id'],
    address: '12 Main St', addressKey: '12 main street', createdAt: 1000, fileCount: 3, totalBytes: 190, coverFile: 'aerial__esri_top_down.jpg', now: 2000,
  });
  assert.deepEqual(r.propertyIds, ['design1', 'open1']);
  assert.equal(r.status, 'uploading');
  assert.deepEqual(parseCaptureRecord('cap-1', r), r);
  assert.equal(parseCaptureRecord('cap-1', { ...r, schemaVersion: 2 }), null);
  assert.equal(parseCaptureRecord('cap-1', { ...r, propertyId: '../x' }), null);
  assert.equal(parseCaptureRecord('cap-1', { ...r, coverFile: 'a/b' })?.coverFile, '');
});

test('records from both lookups merge, newest capture first', () => {
  const rec = (id: string, createdAt: number, modified = createdAt): CaptureRecord =>
    ({ ...newCaptureRecord({ id, propertyId: 'p', propertyIds: [], address: '', addressKey: '', createdAt, fileCount: 1, totalBytes: 1, coverFile: '' }), modified });
  const merged = mergeCaptureRecords([rec('a', 1), rec('b', 3)], [rec('b', 3, 9), rec('c', 2)]);
  assert.deepEqual(merged.map((r) => r.id), ['b', 'c', 'a']);
  assert.equal(merged[0].modified, 9);
});

test('withRetry backs off, then gives up; refusals stop at once', async () => {
  const waits: number[] = [];
  let calls = 0;
  const ok = await withRetry(async () => {
    if (++calls < 3) throw Object.assign(new Error('net'), { code: 'storage/retry-limit-exceeded' });
    return 'done';
  }, { attempts: 4, baseDelayMs: 10, sleep: async (ms) => void waits.push(ms), retryable: isRetryableStorageError });
  assert.equal(ok, 'done');
  assert.deepEqual(waits, [10, 20]);

  calls = 0;
  await assert.rejects(withRetry(async () => {
    calls++;
    throw Object.assign(new Error('no'), { code: 'storage/unauthorized' });
  }, { attempts: 4, sleep: async () => {}, retryable: isRetryableStorageError }), /no/);
  assert.equal(calls, 1);
});

test('uploadAll keeps going past a failed file and reports progress', async () => {
  const items = [1, 2, 3, 4, 5].map((n) => ({ n, size: n * 10 }));
  const seen: number[] = [];
  const tries = new Map<number, number>();
  const { failed } = await uploadAll(items, async (item) => {
    tries.set(item.n, (tries.get(item.n) ?? 0) + 1);
    if (item.n === 3) throw new Error('always fails');
    if (item.n === 4 && tries.get(4) === 1) throw new Error('flaky');
  }, { concurrency: 2, attempts: 3, sleep: async () => {}, onProgress: (p) => seen.push(p.done + p.failed) });
  assert.deepEqual(failed.map((f) => f.n), [3]);
  assert.equal(tries.get(3), 3);
  assert.equal(tries.get(4), 2);
  assert.equal(seen.at(-1), 5);
});

test('manifestFromStorageItems rebuilds a grouped manifest when capture-manifest.json is unavailable', () => {
  assert.equal(pathFromStorageName('aerial__esri_top_down.jpg'), 'aerial/esri_top_down.jpg');
  const rec = newCaptureRecord({
    id: 'cap-2', propertyId: 'p1', propertyIds: ['p1'],
    address: 'allenboro', addressKey: 'allenboro', createdAt: 1000, fileCount: 4, totalBytes: 500, coverFile: 'aerial__esri_top_down.jpg', now: 2000,
  });
  const m = manifestFromStorageItems(rec, [
    { storageName: MANIFEST_FILE, size: 120 },
    { storageName: 'aerial__esri_top_down.jpg', path: 'aerial/esri_top_down.jpg', size: 200 },
    { storageName: 'street__sv_01.jpg', size: 150 },
    { storageName: 'onsite__onsite_01_h180.jpg', size: 100 },
    { storageName: 'contact_sheet_aerial.jpg', size: 80 },
    { storageName: 'context.md', path: 'context.md', size: 50 },
    { storageName: '../bad', size: 10 },
  ]);
  assert.ok(m);
  // On-site photos lead, manifest file and unsafe names are dropped, paths unflatten cleanly.
  assert.deepEqual(m.files.map((f) => f.path), [
    'onsite/onsite_01_h180.jpg',
    'aerial/esri_top_down.jpg',
    'contact_sheet_aerial.jpg',
    'context.md',
    'street/sv_01.jpg',
  ]);
  assert.deepEqual(
    groupImages(m.files).map((g) => [g.label, g.files.length]),
    [['On-site photos', 1], ['Aerials', 1], ['Contact sheets', 1], ['Street View', 1]],
  );
  assert.equal(manifestFromStorageItems(rec, [{ storageName: MANIFEST_FILE, size: 10 }]), null);
});
