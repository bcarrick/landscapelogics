// Imported site files (src/cloud/siteFilesModel.ts): Storage paths, content types, the Firestore record, reading it
// back, and when an overlay that's about to be replaced still needs keeping.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  MAX_SITE_FILE_BYTES,
  SITE_FILE_CONTENT_TYPE,
  SITE_FILE_KINDS,
  bearingsFileName,
  canUseAsOverlay,
  newSiteFile,
  newSiteFileId,
  overlayFileName,
  overlayNeedsKeeping,
  parseSiteFile,
  siteFileContentType,
  siteFileLabel,
  siteFilePath,
  sortSiteFiles,
} from '../../src/cloud/siteFilesModel';

const SAFE = /^[A-Za-z0-9._-]{1,200}$/;
const PNG = 'data:image/png;base64,iVBORw0KGgo=';

test('site file paths are per user and design, and refuse unsafe ids', () => {
  assert.equal(siteFilePath('u1', 'design-1', 'sf_1'), 'users/u1/siteFiles/design-1/sf_1');
  assert.throws(() => siteFilePath('u1', '..', 'sf_1'));
  assert.throws(() => siteFilePath('u1', 'design-1', 'a/b'));
  assert.throws(() => siteFilePath('u/1', 'design-1', 'sf_1'));
  assert.equal(MAX_SITE_FILE_BYTES, 100 * 1024 * 1024);
});

test('new ids are path-safe and unique', () => {
  const a = newSiteFileId(1000, () => 0.1);
  assert.match(a, /^sf_/);
  assert.match(a, SAFE);
  assert.notEqual(newSiteFileId(), newSiteFileId());
});

test('content types come from the browser when allowed, else from the extension, never HTML or SVG', () => {
  assert.equal(siteFileContentType('plan.png', 'image/png'), 'image/png');
  assert.equal(siteFileContentType('plan.JPG', ''), 'image/jpeg');
  assert.equal(siteFileContentType('site.dxf', ''), 'application/dxf');
  assert.equal(siteFileContentType('site.dxf', 'image/vnd.dxf'), 'application/dxf');
  assert.equal(siteFileContentType('pts.csv', 'text/csv; charset=utf-8'), 'text/csv');
  assert.equal(siteFileContentType('pts.xlsx', ''), 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
  assert.equal(siteFileContentType('pts.xlsm', ''), 'application/octet-stream');
  assert.equal(siteFileContentType('evil.html', 'text/html'), 'application/octet-stream');
  assert.equal(siteFileContentType('logo.svg', 'image/svg+xml'), 'application/octet-stream');
  for (const t of ['image/png', 'application/pdf', 'text/plain', 'application/octet-stream']) assert.match(t, SITE_FILE_CONTENT_TYPE);
  assert.doesNotMatch('text/html', SITE_FILE_CONTENT_TYPE);
});

test('a new record is cleaned the way the rules expect', () => {
  const r = newSiteFile({ id: 'sf_1', projectId: 'design-1', projectName: 'Smith', kind: 'survey', fileName: ' pts.csv ', contentType: 'text/csv', bytes: 12.4, summary: 'x'.repeat(600), now: 5 });
  assert.deepEqual(Object.keys(r).sort(), ['bytes', 'contentType', 'createdAt', 'fileName', 'id', 'kind', 'projectId', 'projectName', 'schemaVersion', 'summary']);
  assert.equal(r.fileName, 'pts.csv');
  assert.equal(r.bytes, 12);
  assert.equal(r.summary.length, 500);
  assert.equal(r.createdAt, 5);
  assert.equal(newSiteFile({ id: 'sf_2', projectId: 'd', kind: 'bearings', fileName: '', bytes: 1 }).fileName, 'bearings.txt');
});

test('records read back, and bad ones are dropped', () => {
  const r = newSiteFile({ id: 'sf_1', projectId: 'design-1', kind: 'dxf', fileName: 'a.dxf', bytes: 3, now: 9 });
  assert.deepEqual(parseSiteFile('sf_1', r), r);
  assert.equal(parseSiteFile('sf_1', { ...r, kind: 'invoice' }), null);
  assert.equal(parseSiteFile('sf_1', { ...r, projectId: '../x' }), null);
  assert.equal(parseSiteFile('a/b', r), null);
  assert.equal(parseSiteFile('sf_1', { ...r, schemaVersion: 2 }), null);
  assert.equal(parseSiteFile('sf_1', { ...r, contentType: 'text/html' })?.contentType, 'application/octet-stream');
  assert.equal(parseSiteFile('sf_1', null), null);
});

test('lists sort newest first, one per id', () => {
  const a = newSiteFile({ id: 'a', projectId: 'd', kind: 'dxf', fileName: 'a.dxf', bytes: 1, now: 1 });
  const b = newSiteFile({ id: 'b', projectId: 'd', kind: 'dxf', fileName: 'b.dxf', bytes: 1, now: 2 });
  assert.deepEqual(sortSiteFiles([a, b, a]).map((f) => f.id), ['b', 'a']);
});

test('labels, overlay use and the bearings file name', () => {
  for (const k of SITE_FILE_KINDS) assert.ok(siteFileLabel(k).length > 0);
  assert.equal(canUseAsOverlay({ kind: 'plot-plan', contentType: 'image/jpeg' }), true);
  assert.equal(canUseAsOverlay({ kind: 'plot-plan', contentType: 'application/pdf' }), false);
  assert.equal(canUseAsOverlay({ kind: 'dxf', contentType: 'image/png' }), false);
  assert.match(bearingsFileName(new Date(2026, 11, 7).getTime()), /^bearings-2026-12-07\.txt$/);
});

test('an overlay is kept before it is replaced only when it is a picture not already kept', () => {
  assert.equal(overlayNeedsKeeping(null, []), false);
  assert.equal(overlayNeedsKeeping({ image: 'https://tile.example/x.png', source: 'Aerial' }, []), false);
  assert.equal(overlayNeedsKeeping({ image: PNG, source: 'scan.png' }, []), true);
  assert.equal(overlayNeedsKeeping({ image: PNG, source: 'scan.png' }, [{ kind: 'plot-plan', fileName: 'scan.png' }]), false);
  assert.equal(overlayNeedsKeeping({ image: PNG, source: 'scan.png' }, [{ kind: 'dxf', fileName: 'scan.png' }]), true);
  assert.equal(overlayNeedsKeeping({ image: PNG, source: 'Aerial' }, [{ kind: 'plot-plan', fileName: 'Aerial.png' }]), false);
  assert.equal(overlayFileName({ image: PNG, source: 'Aerial' }), 'Aerial.png');
  assert.equal(overlayFileName({ image: 'data:image/jpeg;base64,xx', source: '' }), 'earlier-overlay.jpg');
  assert.equal(overlayFileName({ image: PNG, source: 'a/b:c.png' }), 'a-b-c.png');
});
