// Field visit packages against the spec (docs/field-visit-package.md, checked by src/field/packageSpec.ts):
// the sample packages from Field for iOS and this web app conform and open in Studio, the web writer still
// produces a conforming package, and broken packages are caught. Pass more ZIPs to check them too, such as a
// package exported from Field for Android:
//   node tests/field-package-spec.mjs [visit.zip ...]
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { unzipSync, zipSync, strFromU8, strToU8, Zip, ZipPassThrough } from 'fflate';
import { createServer } from 'vite';

const fixtures = new URL('./fixtures/field-visit/', import.meta.url);
const samples = { ios: 'ios-practice.zip', web: 'web-practice.zip' };
const extra = process.argv.slice(2);

const server = await createServer({ server: { middlewareMode: true }, appType: 'custom', logLevel: 'error' });
const { checkVisitPackage, MAX_EXPANDED_BYTES, MAX_PACKAGE_BYTES } = await server.ssrLoadModule('/src/field/packageSpec.ts');
const { createArchiveSpoolFactory, decodeVisit, disposeArchiveBlob, exportVisit, streamZipArchive, validatePackageSize, visitPackageText } = await server.ssrLoadModule('/src/field/files.ts');
const { receive } = await server.ssrLoadModule('/src/field/sync.ts');
const { shareZipWithDependencies } = await server.ssrLoadModule('/src/field/native.ts');
const { themeChoices } = await server.ssrLoadModule('/src/field/themeChoices.ts');
const { practiceVisit } = await server.ssrLoadModule('/src/field/practice.ts');
const { boundsContain, packBoundsWithTiles, reusableTiles, withTileBounds } = await server.ssrLoadModule('/src/field/model.ts');
const { downloadPack } = await server.ssrLoadModule('/src/field/gis.ts');
const { createFieldStorage, getPack, savePack } = await server.ssrLoadModule('/src/field/storage.ts');
const read = async (name) => new Uint8Array(await readFile(new URL(name, fixtures)));

function fakeOpfs() {
  const files = new Map();
  const removed = new Set();
  const writes = [];
  const root = {
    async getFileHandle(name) {
      files.set(name, []);
      let closed = false;
      return {
        async createWritable() {
          return {
            async write(data) { assert.equal(closed, false); writes.push(data.byteLength); files.get(name).push(new Uint8Array(data)); },
            async close() { closed = true; },
            async abort() { closed = true; },
          };
        },
        async getFile() { return new File(files.get(name) ?? [], name, { type: 'application/zip' }); },
      };
    },
    async removeEntry(name) { removed.add(name); files.delete(name); },
  };
  return { root, files, writes, removed, factory: createArchiveSpoolFactory({ opfs: async () => root }) };
}

test('the sample packages conform to the spec', async () => {
  for (const [writer, name] of Object.entries(samples)) {
    const zip = await read(name);
    assert.deepEqual(checkVisitPackage(zip), [], `${writer} sample`);
    const entries = unzipSync(zip);
    const root = Object.keys(entries).find((file) => file.endsWith('/metadata.json')).slice(0, -'metadata.json'.length);
    assert.ok(entries[root + 'job-pack.json'], `${writer}: job pack`);
    assert.ok(entries[root + 'maps/nys-0.png'], `${writer}: downloaded map`);
  }
});

test('a visit without a downloaded job pack remains valid', async () => {
  const entries = unzipSync(await read(samples.web));
  const root = Object.keys(entries).find((file) => file.endsWith('/metadata.json')).slice(0, -'metadata.json'.length);
  delete entries[root + 'job-pack.json'];
  delete entries[root + 'maps/nys-0.png'];
  assert.deepEqual(checkVisitPackage(zipSync(entries)), []);
});

test('Studio opens both samples with their zones, photo, memo, checklist and terrain', async () => {
  for (const [writer, name] of Object.entries(samples)) {
    const decoded = await decodeVisit(new Blob([await read(name)]));
    try {
      const { visit, terrain } = decoded;
      assert.equal(visit.title, 'Practice property', writer);
      assert.ok(visit.zones.length >= 3, `${writer}: zones`);
      assert.equal(visit.photos.length, 1, `${writer}: photo`);
      assert.ok(visit.photos[0].blob.size > 0, `${writer}: photo file`);
      assert.equal(visit.notes.length, 1, `${writer}: note`);
      assert.ok(visit.notes[0].audio?.size > 0, `${writer}: memo file`);
      assert.deepEqual(visit.tasks.map((t) => t.tag), ['Drainage issue', 'Client wants patio'], `${writer}: checklist`);
      assert.ok(terrain, `${writer}: terrain`);
    } finally {
      await decoded.dispose();
    }
  }
});

test('the web writer produces a conforming package', async () => {
  const { visit, pack } = practiceVisit();
  pack.tiles.push({ id: 'nys-0', bounds: pack.bounds, blob: new Blob([new Uint8Array([137, 80, 78, 71])], { type: 'image/png' }) });
  const [lawn, bed] = visit.zones;
  visit.photos.push({ id: crypto.randomUUID(), blob: new Blob([new Uint8Array([0xff, 0xd8, 0xff, 0xd9])], { type: 'image/jpeg' }), created: Date.now(),
    fix: { point: visit.target, accuracy: 4, altitude: null, time: Date.now() }, zoneId: lawn.id, parcelId: 'training', checkpointId: null,
    parcelMatch: 'gps', heading: 20, lookDown: 6, reference: 'true', fovDeg: 63 });
  visit.notes.push({ id: crypto.randomUUID(), zoneId: bed.id, created: Date.now(), text: 'Bed edge is sinking.', audio: new Blob([new Uint8Array([1, 2, 3])], { type: 'audio/mp4' }), transcription: 'transcribed' });
  visit.views3d = [{ source: 'Field 3D', captured: Date.now(), sources: [], notes: [], views: [{
    file: '3d-orbit/orbit_landscape_0.jpg', ring: 'landscape', description: 'Landscape view', headingDeg: 0,
    lookDownDeg: 45, distanceM: 60, camera: [0, -30, 40], key: true,
    blob: new Blob([new Uint8Array([0xff, 0xd8, 0xff, 0xd9])], { type: 'image/jpeg' }),
  }] }];
  visit.tasks.push({ zoneId: lawn.id, tag: 'Drainage issue', done: false });
  const zip = new Uint8Array(await (await exportVisit(visit, pack)).arrayBuffer());
  assert.deepEqual(checkVisitPackage(zip), []);
  const files = unzipSync(zip);
  const root = Object.keys(files).find((name) => name.endsWith('/metadata.json')).slice(0, -'metadata.json'.length);
  const jobPack = JSON.parse(strFromU8(files[root + 'job-pack.json']));
  assert.equal(jobPack.tiles[0].file, 'maps/nys-0.png');
  assert.deepEqual(jobPack.bounds, pack.bounds);
  assert.ok(files[root + 'maps/nys-0.png']);
  assert.ok(files[root + '3d-orbit/orbit_landscape_0.jpg']);
  const opened = await decodeVisit(new Blob([zip]));
  assert.equal(opened.visit.photos.length, 1);
  await opened.dispose();
});

test('broken packages are reported', async () => {
  const original = unzipSync(await read(samples.ios));
  const root = Object.keys(original).find((n) => n.endsWith('/metadata.json')).slice(0, -'metadata.json'.length);
  const broken = (change) => {
    const files = { ...original };
    change(files);
    return checkVisitPackage(zipSync(files));
  };
  const editJson = (name, edit) => (files) => {
    const value = JSON.parse(strFromU8(files[root + name]));
    edit(value);
    files[root + name] = strToU8(JSON.stringify(value));
  };
  const has = (problems, text) => assert.ok(problems.some((p) => p.includes(text)), `expected "${text}" in ${JSON.stringify(problems)}`);

  has(checkVisitPackage(new Uint8Array([1, 2, 3])), 'Not a readable ZIP');
  has(broken((f) => delete f[root + 'zones.geojson']), 'Missing zones.geojson');
  const photo = Object.keys(original).find((n) => n.includes('/photos/'));
  has(broken((f) => delete f[photo]), 'is missing from the package');
  has(broken((f) => { f[root + 'notes.txt'] = strToU8('x'); }), 'Unexpected file "notes.txt"');
  // The samples were exported before the December 2026 rename, so their design is still a .gwnative.
  has(broken((f) => { f[root + 'Copy.landscapelogics'] = original[Object.keys(original).find((n) => n.endsWith('.gwnative'))]; }), 'Expected one .landscapelogics');
  has(broken(editJson('zones.geojson', (z) => { z.features[0].properties.kind = 'pond'; })), 'unknown kind "pond"');
  has(broken(editJson('zones.geojson', (z) => { z.features[0].geometry = { type: 'Point', coordinates: [-77.6, 43.1] }; })), 'must be a Polygon');
  has(broken(editJson('metadata.json', (m) => { m.fieldVisit.id = m.fieldVisit.id.toUpperCase(); })), 'lowercase UUID');
  has(broken(editJson('metadata.json', (m) => { m.fieldVisit.version = 2; })), 'fieldVisit.version must be 1');
  has(broken(editJson('metadata.json', (m) => { m.fieldVisit.tasks[0].tag = 'Regrade'; })), 'tag "Regrade"');
  has(broken(editJson('metadata.json', (m) => { m.fieldVisit.photos[0].zoneId = 'no-such-zone'; })), 'zoneId must be the id of a zone');
  has(broken(editJson('metadata.json', (m) => { m.designFile = 'Other.landscapelogics'; })), 'designFile');
});

test('3D views from the phones conform, and stray or broken ones are reported', async () => {
  const original = unzipSync(await read(samples.ios));
  const root = Object.keys(original).find((n) => n.endsWith('/metadata.json')).slice(0, -'metadata.json'.length);
  const jpeg = new Uint8Array([0xff, 0xd8, 0xff, 0xd9]);
  const view = (file, ring) => ({ file, ring, description: 'The yard from above, from the south', headingDeg: 0, lookDownDeg: 60, fovDeg: 45, distanceM: 60, camera: [0, -30, 52], key: true });
  const withViews = (edit = () => {}) => {
    const files = { ...original };
    const meta = JSON.parse(strFromU8(files[root + 'metadata.json']));
    meta.fieldVisit.views3d = [
      { source: 'Apple Maps 3D Flyover', captured: Date.now(), views: [view('3d-orbit/flyover_landscape_d264_tilt50_h000.jpg', 'landscape')], sources: ['Apple'], notes: ['Flat where Apple has no 3D.'] },
      { source: 'Google Photorealistic 3D Tiles', captured: Date.now(), views: [view('3d-orbit/orbit_yard_d060_tilt60_h000.jpg', 'yard')], sources: ['Google'], notes: [] },
    ];
    files[root + '3d-orbit/flyover_landscape_d264_tilt50_h000.jpg'] = jpeg;
    files[root + '3d-orbit/orbit_yard_d060_tilt60_h000.jpg'] = jpeg;
    edit(files, meta);
    files[root + 'metadata.json'] = strToU8(JSON.stringify(meta));
    return checkVisitPackage(zipSync(files));
  };
  const has = (problems, text) => assert.ok(problems.some((p) => p.includes(text)), `expected "${text}" in ${JSON.stringify(problems)}`);
  assert.deepEqual(withViews(), []);
  has(withViews((f) => { f[root + '3d-orbit/orbit_house_d045_tilt22_h000.jpg'] = jpeg; }), "isn't referenced");
  has(withViews((f) => { delete f[root + '3d-orbit/orbit_yard_d060_tilt60_h000.jpg']; }), 'is missing from the package');
  has(withViews((_, m) => { m.fieldVisit.views3d[1].views[0].ring = 'roof'; }), 'ring must be');
  has(withViews((_, m) => { m.fieldVisit.views3d[1].views[0].camera = [1, 2]; }), 'camera must be');
  // Studio opens the package; it skips the 3D views it doesn't import.
  const files = { ...original };
  files[root + '3d-orbit/orbit_yard_d060_tilt60_h000.jpg'] = jpeg;
  const meta = JSON.parse(strFromU8(files[root + 'metadata.json']));
  meta.fieldVisit.views3d = [{ source: 'Google Photorealistic 3D Tiles', captured: Date.now(), views: [view('3d-orbit/orbit_yard_d060_tilt60_h000.jpg', 'yard')], sources: ['Google'], notes: [] }];
  files[root + 'metadata.json'] = strToU8(JSON.stringify(meta));
  const decoded = await decodeVisit(new Blob([zipSync(files)]));
  assert.equal(decoded.visit.title, 'Practice property');
  await decoded.dispose();
  const streamed = await decodeVisit(new Blob([zipSync(files)]), { spoolFactory: fakeOpfs().factory, chunkBytes: 7 });
  assert.deepEqual(streamed.assets.map(({ category }) => category), ['photo', 'memo', '3d-orbit', 'map']);
  await streamed.dispose();
});

test('a phone-shaped visit (media as files, with 3D views) writes a conforming package from the shared code', async () => {
  // The iPhone and Android apps call visitPackageText through their engine page (window.gwFieldPackage) with
  // their stored visit JSON, then add the media files it lists.
  const { visit, pack } = practiceVisit();
  const [lawn, bed] = visit.zones;
  const photoId = crypto.randomUUID(), noteId = crypto.randomUUID();
  const view = (file, ring) => ({ file, ring, description: `The ${ring}`, headingDeg: 0, lookDownDeg: 50, fovDeg: 45, distanceM: 60, camera: [0, -30, 40], key: true });
  const phone = {
    ...visit,
    photos: [{ id: photoId, file: `photos/${photoId}.jpg`, created: Date.now(), fix: { point: visit.target, accuracy: 4, altitude: null, time: Date.now() },
      zoneId: lawn.id, parcelId: 'training', checkpointId: null, parcelMatch: 'gps', heading: 20, lookDown: 6, reference: 'true', fovDeg: 63 }],
    notes: [{ id: noteId, zoneId: bed.id, created: Date.now(), text: 'Bed edge is sinking.', file: `memos/${noteId}.m4a`, transcription: 'recorded' }],
    tasks: [{ zoneId: lawn.id, tag: 'Drainage issue', done: false }],
    views3d: [
      { source: 'Google Photorealistic 3D Tiles', captured: Date.now(), views: [view('3d-orbit/orbit_house_d045_tilt22_h000.jpg', 'house'), view('3d-orbit/orbit_landscape_d200_tilt45_h000.jpg', 'landscape')], sources: ['Google Photorealistic 3D Tiles'], notes: ['Google 3D note.'] },
      { source: 'Apple Maps 3D Flyover', captured: Date.now(), views: [view('3d-orbit/flyover_yard_d060_tilt60_h000.jpg', 'yard')], sources: ['Apple Maps'], notes: [] },
    ],
  };
  const tilesFree = { ...pack, tiles: [{ id: 'nys-0', file: 'maps/nys-0.png', bounds: pack.bounds }] };
  const out = JSON.parse(JSON.stringify(visitPackageText(JSON.parse(JSON.stringify(phone)), JSON.parse(JSON.stringify(tilesFree)))));
  assert.equal(out.folder, 'Practice property.landscapelogics');
  assert.deepEqual(out.media, [`photos/${photoId}.jpg`, '3d-orbit/orbit_landscape_d200_tilt45_h000.jpg', '3d-orbit/flyover_yard_d060_tilt60_h000.jpg', '3d-orbit/orbit_house_d045_tilt22_h000.jpg', `memos/${noteId}.m4a`, 'maps/nys-0.png']);
  const files = {};
  for (const [name, body] of Object.entries(out.files)) files[name] = strToU8(body);
  for (const name of out.media) files[name] = new Uint8Array([0xff, 0xd8, 0xff, 0xd9]);
  assert.deepEqual(checkVisitPackage(zipSync({ [out.folder]: files })), []);
  const context = out.files['context.md'];
  assert.match(context, /### 3D views \(landscape, yard, then house\)/);
  assert.match(context, /Google 3D/);
  assert.ok(!/Blender/.test(context), 'no Blender in context.md');
  const meta = JSON.parse(out.files['metadata.json']);
  assert.deepEqual(meta.images.map((i) => i.kind), ['street', 'orbit', 'orbit', 'orbit']);
  assert.equal(meta.fieldVisit.views3d.length, 2);
  assert.ok(meta.sources.includes('Apple Maps'));
  const jobPack = JSON.parse(out.files['job-pack.json']);
  assert.deepEqual(jobPack.tiles, [{ id: 'nys-0', file: 'maps/nys-0.png', bounds: pack.bounds }]);
  assert.deepEqual(jobPack.terrain, pack.terrain);
});

test('walk and talk notes (phone-shaped) go with their photos and are checked', async () => {
  // The phones store each stretch of a walk as a memo note with walkId, and photoId for the photo taken after it.
  const { visit, pack } = practiceVisit();
  const [lawn] = visit.zones;
  const walkId = crypto.randomUUID(), photoId = crypto.randomUUID(), said = crypto.randomUUID(), tail = crypto.randomUUID();
  const phone = {
    ...visit,
    photos: [{ id: photoId, file: `photos/${photoId}.jpg`, created: 2000, fix: { point: visit.target, accuracy: 4, altitude: null, time: 2000 },
      zoneId: lawn.id, parcelId: 'training', checkpointId: null, parcelMatch: 'gps', heading: 20, lookDown: 6, reference: 'true', fovDeg: 63 }],
    notes: [
      { id: tail, zoneId: null, created: 3000, text: 'They want somewhere for the kids.', file: `memos/${tail}.m4a`, transcription: 'transcribed', walkId, photoId: null },
      { id: said, zoneId: lawn.id, created: 1500, text: 'Big oak here, water pools by the fence.', file: `memos/${said}.m4a`, transcription: 'transcribed', walkId, photoId },
    ],
    tasks: [],
  };
  const write = (v) => {
    const out = JSON.parse(JSON.stringify(visitPackageText(JSON.parse(JSON.stringify(v)), JSON.parse(JSON.stringify({ ...pack, tiles: [] })))));
    const files = {};
    for (const [name, body] of Object.entries(out.files)) files[name] = strToU8(body);
    for (const name of out.media) files[name] = new Uint8Array([0xff, 0xd8, 0xff, 0xd9]);
    return { out, files: { [out.folder]: files } };
  };
  const { out, files } = write(phone);
  assert.deepEqual(checkVisitPackage(zipSync(files)), []);
  const context = out.files['context.md'];
  assert.match(context, /### Walk and talk/);
  assert.match(context, /- Photo 1 \(Back lawn\) · Big oak here, water pools by the fence\./);
  assert.ok(context.indexOf('Big oak here') < context.indexOf('somewhere for the kids'), 'walk notes in the order they were said');
  assert.ok(!/### Notes and voice memos\n\n- .*Big oak/.test(context), 'walk notes are not repeated under Notes and voice memos');
  const meta = JSON.parse(out.files['metadata.json']);
  assert.match(meta.images[0].description, /Said here: "Big oak here, water pools by the fence\."/);
  assert.equal(meta.fieldVisit.notes.find((n) => n.id === said).photoId, photoId);
  // The design Studio opens carries the walk in its notes, where the AI proposal options start from.
  const design = JSON.parse(out.files[`${out.folder.replace(/\.landscapelogics$/, '')}.landscapelogics`] ?? Object.entries(out.files).find(([n]) => n.endsWith('.landscapelogics'))[1]);
  assert.match(design.info.notes, /Walk and talk/);

  const bad = (notes) => checkVisitPackage(zipSync(write({ ...phone, notes }).files));
  assert.ok(bad([{ ...phone.notes[1], photoId: crypto.randomUUID() }]).some((p) => p.includes('photoId must be the id of a photo')));
  assert.ok(bad([{ ...phone.notes[1], walkId: 'not-a-uuid' }]).some((p) => p.includes('walkId must be a lowercase UUID')));
  assert.ok(bad([{ ...phone.notes[1], walkId: null }]).some((p) => p.includes('only allowed on a walk note')));
});

test('job-pack maps must be present, referenced, safely named and correctly bounded', async () => {
  const { visit, pack } = practiceVisit();
  pack.tiles.push({ id: 'nys-0', bounds: pack.bounds, blob: new Blob([new Uint8Array([137, 80, 78, 71])], { type: 'image/png' }) });
  const base = unzipSync(new Uint8Array(await (await exportVisit(visit, pack)).arrayBuffer()));
  const root = Object.keys(base).find((name) => name.endsWith('/metadata.json')).slice(0, -'metadata.json'.length);
  const editJob = (edit) => {
    const files = { ...base };
    const job = JSON.parse(strFromU8(files[root + 'job-pack.json']));
    edit(job, files);
    files[root + 'job-pack.json'] = strToU8(JSON.stringify(job));
    return checkVisitPackage(zipSync(files));
  };
  const has = (problems, text) => assert.ok(problems.some((p) => p.includes(text)), `expected "${text}" in ${JSON.stringify(problems)}`);

  assert.deepEqual(checkVisitPackage(zipSync(base)), []);
  assert.throws(() => visitPackageText(visit, { ...pack, tiles: [{ id: 'unsafe', file: 'maps/../secret.png', bounds: pack.bounds }] }), /unsafe maps file name/);
  has(editJob((_job, files) => { delete files[root + 'maps/nys-0.png']; }), 'is missing from the package');
  has(editJob((_job, files) => { files[root + 'maps/extra.png'] = new Uint8Array([1]); }), "isn't referenced by job-pack.json");
  has(editJob((job) => { job.tiles[0].file = 'maps/../nys-0.png'; }), 'safe maps/... PNG, JPEG or WebP name');
  has(editJob((job) => { job.tiles[0].file = 'maps/nys-0.exe'; }), 'safe maps/... PNG, JPEG or WebP name');
  has(editJob((job) => { job.bounds = [job.bounds[2], job.bounds[1], job.bounds[0], job.bounds[3]]; }), 'needs bounds');
  has(editJob((job) => { job.tiles[0].bounds = [job.bounds[2] + 0.01, job.bounds[1], job.bounds[2] + 0.02, job.bounds[3]]; }), 'overlap the job pack bounds');
});

// The NYS 2023 imagery service answers a request for a box that is square on the ground with an extent that is
// square in degrees, so each tile reaches 12–20 m past the pack's south (bottom row) or north (top row) edge.
const METER = 1 / 111_320;
const png = () => new Blob([new Uint8Array([137, 80, 78, 71])], { type: 'image/png' });
function nysTiles(bounds, overhangs = [12, 15, 18, 20]) {
  const [w, s, e, n] = bounds;
  return overhangs.map((meters, i) => {
    const column = i % 2, row = Math.floor(i / 2);
    const stretch = meters * METER;
    return {
      id: `nys-${i}`, blob: png(),
      bounds: [w + column / 2 * (e - w), s + row / 2 * (n - s) - stretch, w + (column + 1) / 2 * (e - w), s + (row + 1) / 2 * (n - s) + stretch],
    };
  });
}
async function packaged(visit, pack) {
  const entries = unzipSync(new Uint8Array(await (await exportVisit(visit, pack)).arrayBuffer()));
  const root = Object.keys(entries).find((name) => name.endsWith('/metadata.json')).slice(0, -'metadata.json'.length);
  return { entries, job: JSON.parse(strFromU8(entries[root + 'job-pack.json'])) };
}

test('a pack whose NYS tiles stick out 12–20 m north and south packages, and its bounds contain every tile', async () => {
  const { visit, pack } = practiceVisit();
  const tiles = nysTiles(pack.bounds);
  assert.ok(tiles.some((tile) => !boundsContain(pack.bounds, tile.bounds)), 'the tiles stick out past the requested box');
  // As the download now saves it: the pack bounds are the union of the visit's box and every tile.
  const saved = { ...pack, bounds: packBoundsWithTiles(pack.bounds, tiles), tiles };
  for (const tile of tiles) assert.ok(boundsContain(saved.bounds, tile.bounds), `${tile.id} inside the pack`);
  assert.ok(boundsContain(saved.bounds, pack.bounds), 'the pack still covers the visit');
  assert.equal(saved.bounds[0], pack.bounds[0], 'west is unchanged');
  assert.equal(saved.bounds[2], pack.bounds[2], 'east is unchanged');
  assert.ok(Math.abs((pack.bounds[1] - saved.bounds[1]) / METER - 15) < 1e-6, 'south widened by the bottom row overhang');
  assert.ok(Math.abs((saved.bounds[3] - pack.bounds[3]) / METER - 20) < 1e-6, 'north widened by the top row overhang');
  assert.equal(withTileBounds(saved), saved, 'widening a widened pack changes nothing');
  const { entries, job } = await packaged(visit, saved);
  assert.deepEqual(job.bounds, saved.bounds);
  for (const tile of job.tiles) assert.ok(boundsContain(job.bounds, tile.bounds), `${tile.id} inside job-pack.json bounds`);
  assert.deepEqual(checkVisitPackage(zipSync(entries)), []);
});

test('the job pack download keeps covering tiles and saves bounds that contain them', async () => {
  const { visit, pack } = practiceVisit();
  const previous = { ...pack, tiles: nysTiles(pack.bounds) };
  // Terrain, footprints and tiles all come from the saved pack, so nothing is fetched.
  const saved = await downloadPack(visit, previous, () => {});
  assert.deepEqual(saved.tiles, previous.tiles);
  for (const tile of saved.tiles) assert.ok(boundsContain(saved.bounds, tile.bounds), `${tile.id} inside the pack`);
  assert.deepEqual(saved.bounds, packBoundsWithTiles(pack.bounds, previous.tiles));
});

test('a new download keeps saved tiles only while they cover the visit', () => {
  const { pack } = practiceVisit();
  const tiles = nysTiles(pack.bounds);
  assert.deepEqual(reusableTiles(tiles, pack.bounds), { tiles, covers: true });
  assert.deepEqual(reusableTiles(undefined, pack.bounds), { tiles: [], covers: false });
  // The parcel moved 300 m north: none of the old tiles overlap the new box.
  const moved = [pack.bounds[0], pack.bounds[1] + 300 * METER, pack.bounds[2], pack.bounds[3] + 300 * METER];
  assert.deepEqual(reusableTiles(tiles, moved), { tiles: [], covers: false });
  // The parcel grew east: the old tiles still overlap, but no longer cover it, so the imagery is downloaded again.
  const wider = [pack.bounds[0], pack.bounds[1], pack.bounds[2] + (pack.bounds[2] - pack.bounds[0]), pack.bounds[3]];
  assert.deepEqual(reusableTiles(tiles, wider), { tiles, covers: false });
  // A tile that no longer overlaps is dropped; one with broken bounds is never kept.
  const shifted = [pack.bounds[0], pack.bounds[1] + (pack.bounds[3] - pack.bounds[1]) * 0.75, pack.bounds[2], pack.bounds[3] + 60 * METER];
  const kept = reusableTiles([...tiles, { id: 'bad', bounds: [NaN, 0, 1, 1] }], shifted);
  assert.deepEqual(kept.tiles.map((tile) => tile.id), ['nys-2', 'nys-3']);
  assert.equal(kept.covers, false);
});

test('a pack saved by 0.2.1 (tiles outside its bounds) is widened when packaged', async () => {
  const { visit, pack } = practiceVisit();
  const old = { ...pack, tiles: nysTiles(pack.bounds) };
  const { entries, job } = await packaged(visit, old);
  assert.deepEqual(job.bounds, packBoundsWithTiles(pack.bounds, old.tiles));
  for (const tile of job.tiles) assert.ok(boundsContain(job.bounds, tile.bounds), `${tile.id} inside job-pack.json bounds`);
  assert.deepEqual(checkVisitPackage(zipSync(entries)), []);
  // The phones hand the writer their stored JSON (no blobs, tiles named by file).
  const phonePack = { ...old, tiles: old.tiles.map(({ blob: _blob, ...tile }) => ({ ...tile, file: `maps/${tile.id}.png` })) };
  const phone = visitPackageText(JSON.parse(JSON.stringify({ ...visit, photos: [], notes: [] })), JSON.parse(JSON.stringify(phonePack)));
  assert.deepEqual(JSON.parse(phone.files['job-pack.json']).bounds, job.bounds);
});

test('a pack saved on this device by 0.2.1 gets corrected bounds once, kept in storage, and then syncs', async () => {
  const values = new Map();
  let writes = 0;
  const store = {
    entries: async () => [...values.entries()],
    get: async (key) => values.get(key),
    set: async (key, value) => { writes++; values.set(key, value); },
    update: async (key, change) => { writes++; values.set(key, change(values.get(key))); },
  };
  const storage = createFieldStorage('account-a', { open: () => store });
  const { visit, pack } = practiceVisit();
  await savePack(storage, visit.id, { ...pack, tiles: nysTiles(pack.bounds) });
  const before = values.get(visit.id).bounds;
  assert.deepEqual(before, pack.bounds, 'saved as 0.2.1 did, with tiles outside its bounds');
  writes = 0;
  const loaded = await getPack(storage, visit.id);
  for (const tile of loaded.tiles) assert.ok(boundsContain(loaded.bounds, tile.bounds), `${tile.id} inside the loaded pack`);
  assert.equal(writes, 1, 'the corrected bounds are written back');
  assert.deepEqual(values.get(visit.id).bounds, loaded.bounds);
  assert.ok(values.get(visit.id).tiles[0].blob.bytes, 'tile images are kept as they were stored');
  writes = 0;
  assert.deepEqual((await getPack(storage, visit.id)).bounds, loaded.bounds);
  assert.equal(writes, 0, 'a corrected pack is not written again');
  const { entries } = await packaged(visit, loaded);
  assert.deepEqual(checkVisitPackage(zipSync(entries)), []);
});

test('the writer and Studio still reject tile bounds that are NaN, inverted or empty', async () => {
  const { visit, pack } = practiceVisit();
  const [w, s, e, n] = pack.bounds;
  for (const bounds of [[NaN, s, e, n], [w, s, Infinity, n], [e, s, w, n], [w, n, e, s], [w, s, w, n], [w, s, e, s], [w, s, e], 'nope']) {
    assert.throws(() => visitPackageText(visit, { ...pack, tiles: [{ id: 'nys-0', file: 'maps/nys-0.png', bounds }] }), /tile 1 has invalid bounds/, JSON.stringify(bounds));
  }
  const { entries } = await packaged(visit, { ...pack, tiles: nysTiles(pack.bounds) });
  const root = Object.keys(entries).find((name) => name.endsWith('/metadata.json')).slice(0, -'metadata.json'.length);
  const check = (edit) => {
    const job = JSON.parse(strFromU8(entries[root + 'job-pack.json']));
    edit(job);
    return checkVisitPackage(zipSync({ ...entries, [root + 'job-pack.json']: strToU8(JSON.stringify(job)) }));
  };
  // A 0.2.1 package: tiles that stick out past the pack bounds but overlap them are accepted.
  assert.deepEqual(check((job) => { job.bounds = pack.bounds; }), []);
  const needsBounds = (problems) => assert.ok(problems.some((p) => p.includes('tiles[0] needs bounds')), JSON.stringify(problems));
  needsBounds(check((job) => { job.tiles[0].bounds = [null, s, e, n]; })); // NaN is written as null in JSON
  needsBounds(check((job) => { job.tiles[0].bounds = [e, s, w, n]; }));
  needsBounds(check((job) => { job.tiles[0].bounds = [w, n, e, s]; }));
  needsBounds(check((job) => { job.tiles[0].bounds = [w, s, w, n]; }));
  needsBounds(check((job) => { job.tiles[0].bounds = []; }));
});

test('duplicate ZIP paths are rejected', async () => {
  const { visit, pack } = practiceVisit();
  const original = unzipSync(new Uint8Array(await (await exportVisit(visit, pack)).arrayBuffer()));
  const duplicate = Object.keys(original).find((name) => name.endsWith('/metadata.json'));
  const chunks = [];
  const zip = new Zip((error, data) => {
    if (error) throw error;
    chunks.push(data);
  });
  for (const [name, bytes] of Object.entries(original)) {
    const file = new ZipPassThrough(name);
    zip.add(file);
    file.push(bytes, true);
  }
  const second = new ZipPassThrough(duplicate);
  zip.add(second);
  second.push(original[duplicate], true);
  zip.end();
  const bytes = new Uint8Array(chunks.reduce((size, chunk) => size + chunk.length, 0));
  let offset = 0;
  for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.length; }
  assert.ok(checkVisitPackage(bytes).some((problem) => problem.includes('Duplicate path "')));
});

test('the 200 MB package and 400 MB expansion boundaries are exact', () => {
  assert.equal(MAX_PACKAGE_BYTES, 200 * 1024 * 1024);
  assert.equal(MAX_EXPANDED_BYTES, 400 * 1024 * 1024);
  assert.doesNotThrow(() => validatePackageSize(MAX_PACKAGE_BYTES));
  assert.throws(() => validatePackageSize(MAX_PACKAGE_BYTES + 1), /200 MB/);
});

test('streamed ZIP reads bounded chunks and enforces limits before a large allocation', async () => {
  let slices = 0;
  let largestSlice = 0;
  class TrackedBlob extends Blob {
    slice(start, end, type) {
      slices++;
      largestSlice = Math.max(largestSlice, (end ?? this.size) - (start ?? 0));
      return super.slice(start, end, type);
    }
  }
  const text = new TextEncoder().encode('{"schema":1}');
  const media = new TrackedBlob([new Uint8Array([1, 2, 3, 4, 5, 6, 7, 8, 9])], { type: 'image/jpeg' });
  const entries = [{ name: 'metadata.json', data: text, compress: true }, { name: 'photos/a.jpg', data: media, compress: false }];
  const blob = await streamZipArchive('Boundary.landscapelogics', entries, { chunkBytes: 3 });
  const zip = new Uint8Array(await blob.arrayBuffer());
  const expanded = unzipSync(zip);
  assert.deepEqual([...expanded['Boundary.landscapelogics/photos/a.jpg']], [1, 2, 3, 4, 5, 6, 7, 8, 9]);
  assert.ok(slices >= 3, 'media should be read in several bounded slices');
  assert.equal(largestSlice, 3, 'media reads must never exceed the configured chunk');
  assert.equal(zip[0], 0x50);

  await streamZipArchive('Boundary.landscapelogics', entries, { chunkBytes: 3, packageBytes: blob.size, expandedBytes: text.length + media.size });
  await assert.rejects(
    streamZipArchive('Boundary.landscapelogics', entries, { chunkBytes: 3, packageBytes: blob.size - 1 }),
    /200 MB/,
  );
  await assert.rejects(
    streamZipArchive('Boundary.landscapelogics', entries, { chunkBytes: 3, expandedBytes: text.length + media.size - 1 }),
    /400 MB/,
  );
});

test('ZIP output is file-backed in OPFS and the fallback limit is graceful', async () => {
  const opfs = fakeOpfs();
  const data = new Uint8Array(13).fill(7);
  const output = await streamZipArchive('Opfs.landscapelogics', [
    { name: 'data.bin', data, compress: true },
  ], { chunkBytes: 3, spoolFactory: opfs.factory });
  assert.equal(output instanceof File, true);
  assert.ok(opfs.writes.length > 1);
  assert.deepEqual([...unzipSync(new Uint8Array(await output.arrayBuffer()))['Opfs.landscapelogics/data.bin']], [...data]);
  const bounded = createArchiveSpoolFactory({ opfs: async () => undefined, fallbackBytes: 4 });
  await assert.rejects(
    streamZipArchive('Fallback.landscapelogics', [{ name: 'data.bin', data, compress: true }], {
      chunkBytes: 3,
      spoolFactory: bounded,
    }),
    /only process .* without Origin Private File System/,
  );
});

test('team downloads stream in bounded chunks and abort partial OPFS files over the limit', async () => {
  const good = fakeOpfs();
  let request;
  const payload = new Uint8Array([1, 2, 3, 4, 5]);
  const packageBlob = await receive(
    { id: 'visit-id', revision: 7, updated: 1, bytes: payload.byteLength },
    'team-secret',
    'https://team.example',
    {
      fetch: async (url, options) => {
        request = { url, options };
        return new Response(new ReadableStream({
          start(controller) {
            controller.enqueue(payload.subarray(0, 3));
            controller.enqueue(payload.subarray(3));
            controller.close();
          },
        }), { headers: { 'content-length': String(payload.byteLength), 'content-type': 'application/zip' } });
      },
      spoolFactory: good.factory,
      maxBytes: payload.byteLength,
      chunkBytes: 2,
    },
  );
  assert.equal(request.url, 'https://team.example/api/field-visits/visit-id/7');
  assert.equal(request.options.headers.Authorization, 'Bearer team-secret');
  assert.equal(packageBlob instanceof File, true);
  assert.deepEqual([...new Uint8Array(await packageBlob.arrayBuffer())], [...payload]);
  assert.ok(good.writes.every((size) => size <= 2));
  await disposeArchiveBlob(packageBlob);
  assert.equal(good.files.size, 0);

  const failed = fakeOpfs();
  await assert.rejects(
    receive(
      { id: 'visit-id', revision: 8, updated: 1, bytes: 4 },
      'team-secret',
      'https://team.example',
      {
        fetch: async () => new Response(new ReadableStream({
          start(controller) {
            controller.enqueue(new Uint8Array([1, 2, 3, 4]));
            controller.enqueue(new Uint8Array([5, 6]));
            controller.close();
          },
        })),
        spoolFactory: failed.factory,
        maxBytes: 5,
        chunkBytes: 2,
      },
    ),
    /full-capture limit/,
  );
  assert.equal(failed.files.size, 0);
  assert.ok(failed.writes.length > 0, 'the response should be partially streamed before the limit failure');
});

test('decoded OPFS assets remain usable until their composite disposal, including decode failure cleanup', async () => {
  const entries = unzipSync(await read(samples.ios));
  const root = Object.keys(entries).find((name) => name.endsWith('/metadata.json')).slice(0, -'metadata.json'.length);
  const jpeg = Object.values(entries).find((bytes) => bytes.byteLength > 4);
  assert.ok(jpeg);
  entries[root + '3d-orbit/orbit_landscape_0.jpg'] = jpeg;
  const metadata = JSON.parse(strFromU8(entries[root + 'metadata.json']));
  metadata.fieldVisit.views3d = [{ source: 'Field 3D', captured: Date.now(), sources: [], notes: [], views: [{
    file: '3d-orbit/orbit_landscape_0.jpg', ring: 'landscape', description: 'Landscape', headingDeg: 0,
    lookDownDeg: 45, distanceM: 60, camera: [0, -30, 40], key: true,
  }] }];
  entries[root + 'metadata.json'] = strToU8(JSON.stringify(metadata));
  const opfs = fakeOpfs();
  const decoded = await decodeVisit(new Blob([zipSync(entries)]), { spoolFactory: opfs.factory, chunkBytes: 7 });
  assert.ok(opfs.files.size >= decoded.assets.length);
  assert.ok(decoded.visit.photos[0].blob.size > 0);
  assert.deepEqual([...new Uint8Array(await decoded.assets[0].blob.arrayBuffer())].length, decoded.assets[0].blob.size);
  await decoded.dispose();
  await decoded.dispose();
  assert.equal(opfs.files.size, 0);

  const failed = fakeOpfs();
  const broken = { ...entries, [root + 'zones.geojson']: strToU8('not-json') };
  await assert.rejects(
    decodeVisit(new Blob([zipSync(broken)]), { spoolFactory: failed.factory, chunkBytes: 7 }),
  );
  assert.equal(failed.files.size, 0);
});

test('native sharing removes its cache directory only after success or failure is complete', async () => {
  let finishShare;
  const started = new Promise((resolve) => { finishShare = resolve; });
  const events = [];
  const run = shareZipWithDependencies(new Blob(['12345']), 'visit.zip', {
    bytesPerWrite: 2,
    base64: async (chunk) => await chunk.text(),
    writeFile: async (path) => { events.push(['write', path]); },
    appendFile: async (path) => { events.push(['append', path]); },
    getUri: async (path) => { events.push(['uri', path]); return `file://${path}`; },
    share: async () => { events.push(['share-start']); await started; events.push(['share-end']); },
    removeDirectory: async (path) => { events.push(['remove', path]); },
  });
  await new Promise((resolve) => setTimeout(resolve, 0));
  assert.equal(events.some(([event]) => event === 'remove'), false);
  finishShare();
  await run;
  assert.deepEqual(events.at(-2), ['share-end']);
  assert.equal(events.at(-1)[0], 'remove');
  const failure = new Error('share failed');
  const failedEvents = [];
  await assert.rejects(
    shareZipWithDependencies(new Blob(['123']), 'visit.zip', {
      base64: async (chunk) => await chunk.text(),
      writeFile: async () => { failedEvents.push('write'); },
      appendFile: async () => {},
      getUri: async () => 'file://visit.zip',
      share: async () => { failedEvents.push('share'); throw failure; },
      removeDirectory: async () => { failedEvents.push('remove'); },
    }),
    failure,
  );
  assert.deepEqual(failedEvents, ['write', 'share', 'remove']);
});

test('Field exposes the six Studio theme ids without a System choice', () => {
  assert.deepEqual(themeChoices.map(({ id }) => id), ['dark', 'light', 'blueprint', 'terracotta', 'dusk', 'signal']);
});

for (const path of extra) {
  test(`${path} conforms to the spec`, async () => {
    assert.deepEqual(checkVisitPackage(new Uint8Array(await readFile(path))), []);
  });
}

test.after(() => server.close());
