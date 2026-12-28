// Property Capture from Landscape Logics Field (src/gis/fieldCapture.ts): the phones' progress snapshots and the
// on-site photos crews add to a capture, which must lead context.md's images and carry their GPS, heading and time.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  captureTextFiles,
  FieldCaptureTracker,
  fieldCaptureOptions,
  onsiteFileName,
  onsiteImage,
  withOnsitePhotos,
  type FieldOnsitePhoto,
} from '../../src/gis/fieldCapture';
import { FIELD_SOURCE, startImages, type PropertyReport } from '../../src/gis/captureReport';
import { captureImageTitle, galleryGroupOf } from '../../src/gis/captureProgress';

function report(): PropertyReport {
  return {
    address: '12 Test Lane, Webster, NY',
    resolvedAddress: '12 Test Lane, Webster, NY 14580',
    lat: 43.2,
    lon: -77.4,
    createdAt: '2026-12-16T20:00:00.000Z',
    buildingTags: {},
    nearbyBuildings: 0,
    features: [],
    images: [
      { file: 'aerial/esri_annotated.jpg', source: 'Esri World Imagery', kind: 'aerial', description: 'Annotated aerial', key: true },
      { file: '3d-orbit/orbit_yard_d060_tilt55_h000.jpg', source: 'Google Photorealistic 3D Tiles', kind: 'orbit', description: 'Yard', key: true },
    ],
    notes: [],
    sources: ['Address match: Landscape Logics Field'],
  } as PropertyReport;
}

const photo = (n: number, extra: Partial<FieldOnsitePhoto> = {}): FieldOnsitePhoto => ({
  file: onsiteFileName(n, 90),
  created: Date.UTC(2026, 11, 16, 21, n),
  // 10 m east and 5 m north of the capture's center.
  fix: { point: [-77.4 + 10 / (111320 * Math.cos((43.2 * Math.PI) / 180)), 43.2 + 5 / 111320], accuracy: 4.2 },
  heading: 90,
  lookDown: 12,
  reference: 'true',
  ...extra,
});

test('a phone captures what Studio captures; Google sources only with Google access', () => {
  const on = fieldCaptureOptions(true);
  assert.equal(on.streetView && on.googleSatellite && on.google3d, true);
  assert.equal(on.lidar, false);
  assert.equal(on.coverage, 'standard');
  const off = fieldCaptureOptions(false);
  assert.equal(off.streetView || off.googleSatellite || off.google3d, false);
  assert.equal(off.aerial && off.usgsAerial && off.osmMap && off.siteInfo, true);
});

test('the tracker walks the same stages as the live view and counts saved images', () => {
  let now = 1000;
  const t = new FieldCaptureTracker(fieldCaptureOptions(false), false, 1000, () => now);
  let p = t.snapshot('running');
  assert.deepEqual(
    p.stages.map((s) => [s.id, s.state]),
    [['site', 'pending'], ['aerial', 'pending'], ['street', 'skipped'], ['orbit', 'skipped'], ['finish', 'pending']],
  );
  p = t.event({ done: 1, total: 10, message: 'Looking up the building in USA Structures and OpenStreetMap…' });
  assert.equal(p.stage, 'site');
  t.file('aerial/esri_wide.jpg');
  t.file('metadata.json');
  now = 6000;
  p = t.event({ done: 4, total: 10, message: 'Downloading Esri World Imagery aerial…', file: 'aerial/esri_close.jpg' });
  assert.equal(p.stage, 'aerial');
  assert.equal(p.stages.find((s) => s.id === 'site')?.state, 'done');
  assert.equal(p.stages.find((s) => s.id === 'aerial')?.state, 'active');
  assert.equal(p.images, 2);
  assert.equal(p.percent, 40);
  assert.equal(p.elapsedMs, 5000);
  // An earlier stage's message doesn't pull it back.
  p = t.event({ done: 5, total: 10, message: 'Looking up tax parcel…' });
  assert.equal(p.stage, 'aerial');
  const end = t.snapshot('finished');
  assert.equal(end.percent, 100);
  assert.ok(end.stages.filter((s) => s.state !== 'skipped').every((s) => s.state === 'done'));
  const failed = t.snapshot('failed', 'No network');
  assert.equal(failed.message, 'No network');
  assert.equal(failed.error, 'No network');
});

test('on-site photo names are numbered, carry the heading, and read well in the gallery', () => {
  assert.equal(onsiteFileName(1, 92.4), 'onsite/onsite_01_h092.jpg');
  assert.equal(onsiteFileName(12, -10), 'onsite/onsite_12_h350.jpg');
  assert.equal(onsiteFileName(3, null), 'onsite/onsite_03.jpg');
  assert.equal(galleryGroupOf('onsite/onsite_01_h092.jpg'), 'onsite');
  assert.equal(captureImageTitle('onsite/onsite_01_h092.jpg'), 'On-site photo 1 facing E');
  assert.equal(captureImageTitle('onsite/onsite_03.jpg'), 'On-site photo 3');
});

test('an on-site photo is a Field photo tagged on-site with its GPS, heading and time', () => {
  const im = onsiteImage(photo(1, { note: ' Front bed by the walk ' }));
  assert.equal(im.source, FIELD_SOURCE);
  assert.equal(im.kind, 'street');
  assert.equal(im.onsite, true);
  assert.equal(im.headingDeg, 90);
  assert.equal(im.lookDownDeg, 12);
  assert.equal(im.gpsAccuracyM, 4.2);
  assert.equal(im.takenAt, '2026-12-16T21:01:00.000Z');
  assert.equal(im.note, 'Front bed by the walk');
  assert.ok(im.gps && Math.abs(im.gps[0] - 43.2) < 1e-3 && Math.abs(im.gps[1] + 77.4) < 1e-3);
  assert.match(im.description, /facing east: Front bed by the walk$/);
  const bare = onsiteImage({ file: 'onsite/onsite_02.jpg', created: 0, fix: null, heading: null });
  assert.equal(bare.gps, undefined);
  assert.equal(bare.headingDeg, undefined);
});

test('on-site photos lead the images to attach and get their own context.md section', () => {
  const r = withOnsitePhotos(report(), [photo(2), photo(1, { note: 'Maple by the drive' })]);
  assert.deepEqual(
    r.images.filter((im) => im.onsite).map((im) => im.file),
    ['onsite/onsite_01_h090.jpg', 'onsite/onsite_02_h090.jpg'],
  );
  assert.equal(startImages(r)[0].file, 'aerial/esri_annotated.jpg');
  assert.equal(startImages(r)[1].file, 'onsite/onsite_01_h090.jpg');
  const files = captureTextFiles(r);
  assert.deepEqual(Object.keys(files).sort(), ['context.md', 'metadata.json', 'prompt.txt']);
  const md = files['context.md'];
  assert.match(md, /## On-site photos/);
  assert.match(md, /2 photos were taken at the property with Landscape Logics Field/);
  assert.match(md, /`onsite\/onsite_01_h090\.jpg`, taken 2026-12-16 21:01 UTC, from \(10\.0, 5\.0\) m ±4 m, .*facing 90° east, tilted 12° down: "Maple by the drive"/);
  assert.equal(files['prompt.txt'], 'Follow context.md and build this property through MCP');
  assert.match(md, /Field photos taken on site outrank everything else/);
  assert.match(md, /Build this property in Landscape Logics now/);
  assert.match(md, /## MCP instructions/);
  assert.equal(JSON.parse(files['metadata.json']).images.length, 4);
  assert.ok(r.sources.some((s) => s.startsWith('On-site photos')));
});

test('adding on-site photos again replaces them, and removing them all clears the section', () => {
  const once = withOnsitePhotos(report(), [photo(1), photo(2)]);
  const again = withOnsitePhotos(once, [photo(1)]);
  assert.equal(again.images.filter((im) => im.onsite).length, 1);
  assert.equal(again.sources.filter((s) => s.startsWith('On-site photos')).length, 1);
  assert.equal(again.notes.length, 1);
  const none = withOnsitePhotos(again, []);
  assert.equal(none.images.length, 2);
  assert.equal(none.notes.length, 0);
  assert.doesNotMatch(captureTextFiles(none)['context.md'], /## On-site photos/);
});

test('fieldArchivePlan saves a Field capture in the same folder, manifest and record as Studio', async () => {
  const { fieldArchivePlan } = await import('../../src/gis/fieldCapture');
  const { groupImages } = await import('../../src/cloud/captureArchiveModel');
  const withPhotos = withOnsitePhotos(report(), [{ file: 'onsite/onsite_01_h090.jpg', created: Date.UTC(2026, 11, 16, 15), heading: 90 }]);
  const files = [
    { path: 'aerial/esri_top_down.jpg', size: 2000 },
    { path: 'context.md', size: 500 },
    { path: 'onsite/onsite_01_h090.jpg', size: 3000 },
    { path: 'capture-manifest.json', size: 10 },
    { path: 'empty.txt', size: 0 },
  ];
  const plan = fieldArchivePlan({ uid: 'user1', captureId: 'cap-20261216-150000-abc123', address: '1 Main St, Webster, NY', createdAt: 1000, files, report: withPhotos, uploaded: 1, now: 5000 });
  assert.equal(plan.folder, 'users/user1/captures/cap-20261216-150000-abc123/cap-20261216-150000-abc123');
  assert.deepEqual(plan.files.map((f) => f.storageName), ['onsite__onsite_01_h090.jpg', 'aerial__esri_top_down.jpg', 'context.md']);
  assert.equal(plan.files[0].storagePath, `${plan.folder}/onsite__onsite_01_h090.jpg`);
  assert.equal(plan.files[0].contentType, 'image/jpeg');
  assert.equal(plan.manifestPath, `${plan.folder}/capture-manifest.json`);
  assert.equal(plan.record.fileCount, 3);
  assert.equal(plan.record.uploadedCount, 1);
  assert.equal(plan.record.status, 'uploading');
  assert.equal(plan.record.totalBytes, 5500);
  assert.equal(plan.record.coverFile, 'onsite__onsite_01_h090.jpg');
  assert.equal(plan.record.addressKey, '12 test ln webster ny');
  assert.equal(plan.manifest.files.length, 3);
  assert.equal(groupImages(plan.manifest.files)[0].label, 'On-site photos');

  const linked = fieldArchivePlan({ uid: 'user1', captureId: 'cap-1', propertyId: 'proj-9', linkedProjectIds: ['proj-9', 'bad id!'], address: 'x', createdAt: 1, files, uploaded: 99, complete: true });
  assert.equal(linked.folder, 'users/user1/captures/proj-9/cap-1');
  assert.deepEqual(linked.record.propertyIds, ['proj-9']);
  assert.equal(linked.record.status, 'complete');
  assert.equal(linked.record.uploadedCount, 3);
  const partial = fieldArchivePlan({ uid: 'u', captureId: 'c', address: 'x', createdAt: 1, files, uploaded: 2, complete: true });
  assert.equal(partial.record.status, 'partial');
});
