// Field visits inbox: document parsing, ordering, account-scoped package paths, CRM links, ZIP extraction, the
// import rules (idempotent per revision, existing projects preserved) and the inbox's UI states.
// Run: npm test. Everything here is fictional: "Juniper Lane", "Maple Court" and their clients don't exist.
import { test, describe } from 'node:test';
import assert from 'node:assert/strict';
import { zipSync, strToU8 } from 'fflate';
import { createElement } from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import type { Project } from '../../src/model/types';
import type { ActivityEntry } from '../../src/crm/types';
import { newProject } from '../../src/model/defaults';
import { projectFileText } from '../../src/app/interop';
import {
  importedProjectId,
  importedProjectName,
  downloadErrorMessage,
  packagePath,
  parseVisitDoc,
  resolveLink,
  sortVisits,
  fieldVisitImportsNeeded,
  fieldProjectId,
  projectIdForVisit,
  unreadFieldProjectIds,
  UNREAD_SINCE_MS,
  visitForProject,
  visitIsUnread,
  visitProjectIds,
  type FieldVisit,
} from '../../src/cloud/fieldVisitModel';
import {
  awaitImportOwned,
  createVisitPackageSpoolFactory,
  MAX_DESIGN_BYTES,
  extractDesignText,
  extractVisitPackage,
  fieldArrivalNotice,
  fieldAssetMediaId,
  fieldPhotoMediaId,
  FieldVisitUpdateDeferred,
  importFieldVisit,
  inspectVisitPackage,
  streamVisitPackageAssets,
  type ImportDeps,
} from '../../src/app/fieldVisitImport';
import { isFieldDesign, parseProjectText } from '../../src/app/projectFile';
import { saveNewProjectCompensated } from '../../src/app/newProjectPersistence';
import { FieldVisitsView, newVisitCount } from '../../src/ui/FieldVisitsView';
import type { FieldVisitsState } from '../../src/cloud/fieldVisits';

const ts = (ms: number) => ({ toMillis: () => ms });
const T0 = Date.UTC(2026, 10, 3, 15, 30);

function visitDoc(over: Record<string, unknown> = {}) {
  return { schemaVersion: 1, title: 'Juniper Lane backyard', revision: 1, projectId: '', updatedAt: ts(T0), bytes: 1234, packageId: 'pkg-1.zip', ...over };
}
function visit(over: Partial<FieldVisit> = {}): FieldVisit {
  return { id: 'visit-juniper', title: 'Juniper Lane backyard', revision: 1, projectId: '', updatedAt: T0, bytes: 1234, packageId: 'pkg-1.zip', seenRevision: 0, ...over };
}

/** A fictional design as the phone would embed it: the shared .landscapelogics format, with two objects. */
function fictionalDesign(name = 'Juniper Lane (field sketch)'): Project {
  const p = newProject();
  p.name = name;
  p.info = { ...p.info, client: 'Rowan & Ellis Fairweather', address: '42 Juniper Lane, Springfield' };
  p.objects = [
    { id: 'obj-patio', type: 'hardscape', kind: 'patio', points: [[0, 0], [4, 0], [4, 3], [0, 3]] } as never,
    { id: 'obj-birch', type: 'plant', plantId: 'betula-nigra', x: 6, y: 2 } as never,
  ];
  return p;
}
function fictionalZip(files: Record<string, string> = { 'Juniper Lane.landscapelogics': projectFileText(fictionalDesign()) }) {
  return zipSync(Object.fromEntries(Object.entries(files).map(([k, v]) => [k, strToU8(v)])));
}

function fullAssetZip() {
  return fictionalZip({
    'visit/metadata.json': JSON.stringify({
      fieldVisit: {
        photos: [{ id: 'photo-1', file: 'photos/photo-1.jpg', created: T0 }],
        notes: [{ id: 'memo-1', file: 'memos/memo-1.m4a', created: T0 + 100 }],
        views3d: [{ captured: T0 + 200, views: [{ file: '3d-orbit/orbit_landscape_0.jpg' }] }],
      },
    }),
    'visit/job-pack.json': JSON.stringify({ savedAt: T0 + 300, tiles: [{ id: 'tile-1', file: 'maps/tile-1.png' }] }),
    'visit/photos/photo-1.jpg': 'jpeg bytes',
    'visit/memos/memo-1.m4a': 'memo bytes',
    'visit/3d-orbit/orbit_landscape_0.jpg': 'orbit bytes',
    'visit/maps/tile-1.png': 'map bytes',
    'visit/design.landscapelogics': projectFileText(fictionalDesign()),
  });
}

/**
 * A fictional design in the shape Landscape Logics Field writes into a visit package (seen on a real package, 2026-12-06):
 * no `format`, the name in info.name, the units in site.units, a GIS grid, one property line.
 */
function fictionalFieldDesign() {
  return {
    cameras: [],
    objects: [{ closed: true, name: 'County parcel 000.00-0-00.000', id: 'pl000001', type: 'propertyLine', points: [{ x: -20, y: -15 }, { x: 22, y: -15 }, { x: 22, y: 18 }, { x: -20, y: 18 }] }],
    terrain: { gis: { nx: 3, ny: 3, data: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' } },
    crm: { fieldChecklist: [] },
    version: 1,
    info: { name: '12 Quarry Rd', notes: 'Fictional notes: slope to the back fence; keep the maple.' },
    site: { units: 'imperial', lon: -77.5, x: -48.2, width: 96.4, depth: 96.4, lat: 43.2, y: -48.2 },
    id: '00000000-0000-4000-8000-000000000001',
  };
}

/** In-memory stand-in for this account's saved projects, with the same contract as persistence.ts. */
function memoryDeps(zip: Uint8Array, seed: Project[] = []) {
  const projects = new Map(seed.map((p) => [p.id, structuredClone(p)]));
  const media = new Map<string, { id: string; projectId: string }>();
  const calls = { download: 0, save: 0, activity: 0 };
  const deps: ImportDeps = {
    getProject: async (id) => (projects.has(id) ? structuredClone(projects.get(id)!) : null),
    download: async () => {
      calls.download++;
      return zip;
    },
    saveNewProject: async (p) => {
      calls.save++;
      if (projects.has(p.id)) throw new Error('would overwrite ' + p.id);
      projects.set(p.id, structuredClone(p));
    },
    replaceProject: async (p, expected) => {
      const current = projects.get(p.id);
      if (!current || current.modified !== expected) return false;
      projects.set(p.id, structuredClone(p));
      return true;
    },
    addActivityOnce: async (id, entry: ActivityEntry) => {
      calls.activity++;
      const p = projects.get(id);
      if (!p || p.crm?.activities?.some((a) => a.id === entry.id)) return;
      p.crm = { ...p.crm!, activities: [entry, ...(p.crm?.activities ?? [])] };
    },
    attachMedia: async (projectId, asset) => {
      const id = asset.mediaId ?? (asset.kind === 'photo'
        ? fieldPhotoMediaId(projectId, asset.id)
        : fieldAssetMediaId(projectId, asset.id));
      media.set(id, { id, projectId });
    },
    listMedia: async (projectId) => [...media.values()].filter((item) => item.projectId === projectId),
    updateMediaReference: async (projectId, reference) => {
      const project = projects.get(projectId);
      if (project?.fieldVisit) {
        project.fieldVisit = { ...project.fieldVisit, ...reference };
      }
    },
    now: () => T0 + 60_000,
  };
  return { deps, projects, media, calls };
}

function deferred<T>() {
  let resolve!: (value: T | PromiseLike<T>) => void;
  const promise = new Promise<T>((r) => { resolve = r; });
  return { promise, resolve };
}

function fakeOpfs(fallbackBytes = 0) {
  const files = new Map<string, Uint8Array<ArrayBuffer>[]>();
  const removed = new Set<string>();
  const writes: number[] = [];
  let open = 0;
  const root = {
    async getFileHandle(name: string) {
      files.set(name, []);
      let closed = false;
      return {
        async createWritable() {
          open++;
          return {
            async write(data: Uint8Array) {
              assert.ok(!closed);
              writes.push(data.byteLength);
              files.get(name)!.push(new Uint8Array(data));
            },
            async close() { if (!closed) open--; closed = true; },
            async abort() { if (!closed) open--; closed = true; },
          };
        },
        async getFile() {
          const data = files.get(name) ?? [];
          const bytes = new Blob(data);
          return new File([bytes], name, { type: 'application/octet-stream' });
        },
      };
    },
    async removeEntry(name: string) {
      removed.add(name);
      files.delete(name);
    },
  };
  return {
    root,
    files,
    writes,
    removed,
    get open() { return open; },
    factory: createVisitPackageSpoolFactory({ opfs: async () => root, fallbackBytes }),
  };
}

/** An existing CRM project with edits made in Landscape Logics that an import must not touch. */
function existingCrmProject(): Project {
  const p = newProject();
  p.id = 'prj_maple';
  p.name = 'Maple Court front yard';
  p.info = { ...p.info, client: 'Dana Okafor', clientPhone: '555-0142', clientEmail: 'dana@example.com', address: '7 Maple Court' };
  p.objects = [{ id: 'obj-edited-wall', type: 'wall', points: [[0, 0], [9, 0]] } as never];
  p.crm = { ...p.crm!, status: 'proposal-sent' as never, clientId: 'cli_dana', quoteNumber: 'GW-2026-4242', activities: [{ id: 'act_old', date: 1, kind: 'call', text: 'Discussed budget' }] };
  return p;
}

describe('visit documents', () => {
  test('reads a version 1 document', () => {
    assert.deepEqual(parseVisitDoc('visit-juniper', visitDoc({ projectId: 'prj_maple' })), visit({ projectId: 'prj_maple' }));
  });
  test('a visit the server has not stamped yet is shown as pending', () => {
    assert.equal(parseVisitDoc('v1', visitDoc({ updatedAt: null }))?.updatedAt, null);
  });
  test('skips documents this version cannot read', () => {
    const bad: Record<string, unknown>[] = [
      visitDoc({ schemaVersion: 2 }),
      visitDoc({ schemaVersion: '1' }),
      visitDoc({ title: 7 }),
      visitDoc({ revision: 0 }),
      visitDoc({ revision: 1.5 }),
      visitDoc({ projectId: undefined }),
      visitDoc({ projectId: '../other' }),
      visitDoc({ bytes: -1 }),
      visitDoc({ packageId: '' }),
      visitDoc({ packageId: '../../secrets.zip' }),
      visitDoc({ packageId: '..' }),
      visitDoc({ updatedAt: '2026-11-03' }),
    ];
    for (const d of bad) assert.equal(parseVisitDoc('v1', d), null, JSON.stringify(d));
    assert.equal(parseVisitDoc('bad/id', visitDoc()), null);
    assert.equal(parseVisitDoc('v1', undefined), null);
  });
  test('newest first by updatedAt, unsaved (pending) visits on top', () => {
    const items = [visit({ id: 'old', updatedAt: T0 - 1000 }), visit({ id: 'new', updatedAt: T0 + 1000 }), visit({ id: 'pending', updatedAt: null }), visit({ id: 'mid', updatedAt: T0 })];
    assert.deepEqual(sortVisits(items).map((v) => v.id), ['pending', 'new', 'mid', 'old']);
  });
});

describe('account isolation (client side)', () => {
  test('packages are always read from the signed-in account’s own folder', () => {
    assert.equal(packagePath('uid-alice', visit()), 'users/uid-alice/fieldVisits/visit-juniper/pkg-1.zip');
    assert.equal(packagePath('uid-bob', visit()), 'users/uid-bob/fieldVisits/visit-juniper/pkg-1.zip');
  });
  test('ids cannot climb out of the account folder', () => {
    assert.throws(() => packagePath('uid-alice', visit({ packageId: '../../uid-bob/fieldVisits/x/y.zip' })));
    assert.throws(() => packagePath('uid-alice', visit({ id: '..' })));
    assert.throws(() => packagePath('../uid-bob', visit()));
  });
});

describe('download errors', () => {
  test('a blocked download while online points at the CORS setting, not the connection', () => {
    const msg = downloadErrorMessage('storage/retry-limit-exceeded', true, 'raw');
    assert.match(msg, /blocked before it reached Landscape Logics/);
    assert.match(msg, /CORS/);
    assert.doesNotMatch(msg, /connection/i);
  });
  test('the same failure while offline says so', () => {
    assert.match(downloadErrorMessage('storage/retry-limit-exceeded', false, 'raw'), /You’re offline/);
  });
  test('known Storage errors get plain messages; others pass through', () => {
    assert.match(downloadErrorMessage('storage/object-not-found', true, 'raw'), /isn’t in the cloud yet/);
    assert.match(downloadErrorMessage('storage/unauthorized', true, 'raw'), /can’t download/);
    assert.match(downloadErrorMessage('storage/canceled', true, 'raw'), /canceled/);
    assert.equal(downloadErrorMessage('storage/quota-exceeded', true, 'raw text'), 'raw text');
  });
});

describe('CRM link', () => {
  const projects = [{ id: 'prj_maple', name: 'Maple Court front yard', client: 'Dana Okafor', status: 'proposal-sent' }];
  test('linked, unlinked and missing', () => {
    assert.deepEqual(resolveLink(visit({ projectId: 'prj_maple' }), projects), { kind: 'linked', project: projects[0] });
    assert.deepEqual(resolveLink(visit(), projects), { kind: 'unlinked' });
    assert.deepEqual(resolveLink(visit({ projectId: 'prj_gone' }), projects), { kind: 'missing', projectId: 'prj_gone' });
  });
});

describe('import ids', () => {
  test('one id per visit revision, stable across calls', () => {
    assert.equal(importedProjectId('visit-juniper', 1), importedProjectId('visit-juniper', 1));
    assert.notEqual(importedProjectId('visit-juniper', 1), importedProjectId('visit-juniper', 2));
    assert.notEqual(importedProjectId('a.b', 1), importedProjectId('ab', 1), 'ids that sanitize alike still differ');
  });
  test('names are the visit title (later revisions update the same project)', () => {
    assert.equal(importedProjectName({ title: 'Juniper' }), 'Juniper');
    assert.equal(importedProjectName({ title: '  ' }), 'Field visit');
  });
  test('every revision lands in the visit’s one project; older per-revision copies are still found', () => {
    assert.equal(fieldProjectId('visit-a'), importedProjectId('visit-a', 1));
    assert.deepEqual(visitProjectIds({ id: 'visit-a', revision: 1 }), [importedProjectId('visit-a', 1)]);
    assert.deepEqual(visitProjectIds({ id: 'visit-a', revision: 3 }), [importedProjectId('visit-a', 1), importedProjectId('visit-a', 3)]);
    const legacyOnly = new Set([importedProjectId('visit-a', 3)]);
    assert.equal(projectIdForVisit({ id: 'visit-a', revision: 3 }, legacyOnly), importedProjectId('visit-a', 3));
    const both = new Set([importedProjectId('visit-a', 1), importedProjectId('visit-a', 3)]);
    assert.equal(projectIdForVisit({ id: 'visit-a', revision: 3 }, both), importedProjectId('visit-a', 1));
    assert.equal(projectIdForVisit({ id: 'visit-b', revision: 1 }, both), null);
    assert.equal(visitForProject(importedProjectId('visit-a', 1), [visit({ id: 'visit-a', revision: 4 })])?.id, 'visit-a');
  });
  test('unread: a revision nobody opened since this release; the phone’s next save makes it unread again', () => {
    const NEW = UNREAD_SINCE_MS + 1000;
    assert.equal(visitIsUnread(visit({ updatedAt: NEW })), true);
    assert.equal(visitIsUnread(visit({ updatedAt: NEW, seenRevision: 1 })), false);
    assert.equal(visitIsUnread(visit({ updatedAt: NEW, revision: 2, seenRevision: 1 })), true);
    assert.equal(visitIsUnread(visit({ updatedAt: null })), true, 'just saved');
    assert.equal(visitIsUnread(visit({ updatedAt: UNREAD_SINCE_MS - 1 })), false, 'older visits don’t all light up');
    const projects = new Set([importedProjectId('visit-a', 1)]);
    assert.deepEqual([...unreadFieldProjectIds([
      visit({ id: 'visit-a', revision: 2, updatedAt: NEW }),
      visit({ id: 'visit-b', updatedAt: NEW }),
      visit({ id: 'visit-c', updatedAt: NEW, seenRevision: 1 }),
    ], projects)], [importedProjectId('visit-a', 1)]);
    assert.equal(parseVisitDoc('v', visitDoc({ revision: 2, seenRevision: 2 }))?.seenRevision, 2);
    assert.equal(parseVisitDoc('v', visitDoc({ revision: 2, seenRevision: 9 }))?.seenRevision, 2);
    assert.equal(parseVisitDoc('v', visitDoc({ seenRevision: 'x' }))?.seenRevision, 0);
  });
  test('automatic candidates include saved revisions for hydration and exclude in-flight or deleted revisions', () => {
    const items = [visit({ id: 'visit-a', revision: 1 }), visit({ id: 'visit-a', revision: 2 })];
    const started = new Set([importedProjectId('visit-a', 2)]);
    assert.deepEqual(fieldVisitImportsNeeded(items, started), [items[0]]);
    assert.deepEqual(fieldVisitImportsNeeded(
      [visit({ id: 'visit-deleted' })],
      new Set(),
      [importedProjectId('visit-deleted', 1)],
    ), []);
    assert.deepEqual(fieldVisitImportsNeeded(
      [visit({ id: 'visit-deleted', revision: 3 })],
      new Set(),
      [importedProjectId('visit-deleted', 1)],
    ), [], 'a newer revision doesn’t bring back a deleted project');
  });
});

describe('package ZIP', () => {
  const design = projectFileText(fictionalDesign());
  test('finds the design at the top of the ZIP, next to photos and notes', () => {
    const zip = fictionalZip({ 'notes.txt': 'Gate is on the left.', 'photos/IMG_0001.jpg': 'jpeg', 'Juniper Lane.landscapelogics': design });
    assert.equal(extractDesignText(zip), design);
  });
  test('finds a design in a folder, and prefers the top-level one', () => {
    assert.equal(extractDesignText(fictionalZip({ 'visit/Design.LANDSCAPELOGICS': design })), design);
    assert.equal(extractDesignText(fictionalZip({ 'old/other.landscapelogics': '{}', 'main.landscapelogics': design })), design);
  });
  test('ignores macOS metadata entries', () => {
    assert.equal(extractDesignText(fictionalZip({ '__MACOSX/._a.landscapelogics': 'junk', '._b.landscapelogics': 'junk', 'a.landscapelogics': design })), design);
  });
  test('extracts package photos with the manifest id and timestamp', () => {
    const metadata = JSON.stringify({ fieldVisit: { photos: [{ id: 'photo-1', file: 'photos/photo-1.jpg', created: T0 }] } });
    const extracted = extractVisitPackage(fictionalZip({
      'visit/metadata.json': metadata,
      'visit/photos/photo-1.jpg': 'jpeg bytes',
      'visit/design.landscapelogics': design,
    }));
    assert.equal(extracted.photos.length, 1);
    assert.equal(extracted.photos[0].id, 'photo-1');
    assert.equal(extracted.photos[0].created, T0);
    assert.equal(extracted.photos[0].name, 'photos/photo-1.jpg');
    assert.equal(extracted.photos[0].blob.type, 'image/jpeg');
  });
  test('extracts every referenced package asset with the right MIME type', () => {
    const metadata = JSON.stringify({
      fieldVisit: {
        updated: T0 + 700,
        photos: [{ id: 'photo-1', file: 'photos/photo-1.webp', created: T0 }],
        notes: [
          { id: 'memo-1', file: 'memos/memo-1.m4a', created: T0 + 100 },
          { id: 'memo-2', file: 'memos/memo-2.webm', created: T0 + 200 },
        ],
        views3d: [{ captured: T0 + 300, views: [{ file: '3d-orbit/orbit_landscape_0.jpg' }] }],
      },
    });
    const jobPack = JSON.stringify({ savedAt: T0 + 400, tiles: [
      { id: 'aerial-0', file: 'maps/aerial-0.png' },
      { id: 'detail-0', file: 'maps/detail-0.jpg' },
    ] });
    const extracted = extractVisitPackage(fictionalZip({
      'visit/metadata.json': metadata,
      'visit/job-pack.json': jobPack,
      'visit/photos/photo-1.webp': 'webp',
      'visit/memos/memo-1.m4a': 'm4a',
      'visit/memos/memo-2.webm': 'webm',
      'visit/3d-orbit/orbit_landscape_0.jpg': '3d',
      'visit/maps/aerial-0.png': 'png',
      'visit/maps/detail-0.jpg': 'jpeg',
      'visit/design.landscapelogics': design,
    }));
    assert.deepEqual(extracted.assets.map((asset) => [asset.id, asset.category, asset.blob.type]), [
      ['photo-1', 'photo', 'image/webp'],
      ['memo-memo-1', 'memo', 'audio/mp4'],
      ['memo-memo-2', 'memo', 'audio/webm'],
      ['3d-orbit_landscape_0', '3d-orbit', 'image/jpeg'],
      ['map-aerial-0', 'map', 'image/png'],
      ['map-detail-0', 'map', 'image/jpeg'],
    ]);
    assert.equal(extracted.memos.length, 2);
    assert.equal(extracted.views3d.length, 1);
    assert.equal(extracted.maps.length, 2);
  });
  test('rejects unsafe, mismatched, missing and unreferenced media paths', () => {
    assert.throws(() => extractVisitPackage(fictionalZip({
      '../visit/design.landscapelogics': design,
    })), /unsafe archive path/);
    assert.throws(() => extractVisitPackage(fictionalZip({
      'visit/metadata.json': JSON.stringify({ fieldVisit: { photos: [{ id: 'photo-1', file: 'photos/other.jpg' }] } }),
      'visit/photos/other.jpg': 'jpeg',
      'visit/design.landscapelogics': design,
    })), /doesn’t match its manifest/);
    assert.throws(() => extractVisitPackage(fictionalZip({
      'visit/metadata.json': JSON.stringify({ fieldVisit: { photos: [{ id: 'photo-1', file: 'photos/photo-1.jpg' }] } }),
      'visit/design.landscapelogics': design,
    })), /missing photo asset/);
    assert.throws(() => extractVisitPackage(fictionalZip({
      'visit/metadata.json': JSON.stringify({ fieldVisit: { photos: [] } }),
      'visit/photos/unlisted.jpg': 'jpeg',
      'visit/design.landscapelogics': design,
    })), /unreferenced media asset/);
    assert.throws(() => extractVisitPackage(fictionalZip({
      'visit/metadata.json': JSON.stringify({ fieldVisit: { notes: [{ id: 'memo-1', file: '../memos/memo-1.m4a' }] } }),
      'visit/design.landscapelogics': design,
    })), /unsafe file path/);
  });
  test('clear errors for packages it can’t use', () => {
    // Visits exported before the December 2026 rename.
    assert.equal(extractDesignText(fictionalZip({ 'Juniper Lane.groundwork/Juniper Lane.gwnative': design })), design);
    assert.throws(() => extractDesignText(fictionalZip({ 'notes.txt': 'x' })), /doesn’t contain a \.landscapelogics/);
    assert.throws(() => extractDesignText(fictionalZip({ 'a.landscapelogics': design, 'b.landscapelogics': design })), /contains 2 designs/);
    assert.throws(() => extractDesignText(strToU8('not a zip at all')), /isn’t a readable ZIP/);
    assert.throws(() => extractDesignText(fictionalZip({ 'a.landscapelogics': design }), 100), /too large/);
    assert.throws(
      () => extractVisitPackage(fictionalZip({ 'notes.txt': '12345678', 'a.landscapelogics': design }), MAX_DESIGN_BYTES, T0, 16),
      /expands beyond the import limit/,
    );
  });
  test('streams inspection and every asset through one file-backed OPFS entry at a time', async () => {
    const zip = fullAssetZip();
    let largestSlice = 0;
    class TrackedBlob extends Blob {
      slice(start = 0, end = this.size, type = '') {
        largestSlice = Math.max(largestSlice, end - start);
        return super.slice(start, end, type);
      }
    }
    const opfs = fakeOpfs();
    const inspection = await inspectVisitPackage(new TrackedBlob([zip]), {
      spoolFactory: opfs.factory,
      chunkBytes: 5,
    });
    assert.equal(inspection.photoIds.join(','), 'photo-1');
    assert.deepEqual(inspection.assets.map(({ id, category }) => [id, category]), [
      ['photo-1', 'photo'],
      ['memo-memo-1', 'memo'],
      ['3d-orbit_landscape_0', '3d-orbit'],
      ['map-tile-1', 'map'],
    ]);
    const attachments: Array<[string, string]> = [];
    const assetOpfs = fakeOpfs();
    await streamVisitPackageAssets(new TrackedBlob([zip]), inspection, async (asset) => {
      assert.equal(assetOpfs.open, 0, 'the previous OPFS entry is closed before the asset is persisted');
      attachments.push([asset.id, await asset.blob.text()]);
      assert.equal(assetOpfs.open, 0, 'persistence is immediate and the writer is already closed');
    }, { spoolFactory: assetOpfs.factory, chunkBytes: 5 });
    assert.deepEqual(attachments, [
      ['photo-1', 'jpeg bytes'],
      ['memo-memo-1', 'memo bytes'],
      ['3d-orbit_landscape_0', 'orbit bytes'],
      ['map-tile-1', 'map bytes'],
    ]);
    assert.equal(largestSlice, 5);
    assert.ok(opfs.writes.every((size) => size <= 8 * 1024 * 1024), 'decompressed writes remain bounded by the pending queue');
    assert.equal(opfs.removed.size > 0, true, 'inspection temporary files are removed');
  });
  test('awaiting ownership disposes a result when cancellation lands before assignment', async () => {
    let selected = 'A';
    let disposed = 0;
    const downloaded = { data: new Blob([fictionalZip()]) };
    const job = Promise.resolve().then(() => {
      queueMicrotask(() => { selected = 'B'; });
      return downloaded;
    });

    await assert.rejects(
      awaitImportOwned(
        { isActive: () => selected === 'A' },
        job,
        async () => { disposed++; },
      ),
      /account changed/,
    );
    assert.equal(disposed, 1);
  });
  test('the in-memory fallback fails at its stated limit instead of growing a large archive', async () => {
    const factory = createVisitPackageSpoolFactory({ opfs: async () => undefined, fallbackBytes: 32 });
    await assert.rejects(
      inspectVisitPackage(fullAssetZip(), { spoolFactory: factory, chunkBytes: 4 }),
      /only process .* without Origin Private File System/,
    );
  });
});

describe('Landscape Logics Field design files', () => {
  test('recognised by shape; shared-format and other JSON are not', () => {
    assert.equal(isFieldDesign(fictionalFieldDesign()), true);
    assert.equal(isFieldDesign(JSON.parse(projectFileText(fictionalDesign()))), false);
    assert.equal(isFieldDesign({ version: 1, objects: [] }), false);
    assert.equal(isFieldDesign({ ...fictionalFieldDesign(), format: 'other' }), false);
  });

  test('the existing parser opens them, with name, units, site and objects in place', () => {
    const p = parseProjectText(JSON.stringify(fictionalFieldDesign()));
    assert.equal(p.format, 'groundwork');
    assert.equal(p.name, '12 Quarry Rd');
    assert.equal(p.units, 'imperial');
    assert.equal(p.info.notes, 'Fictional notes: slope to the back fence; keep the maple.');
    assert.equal((p.info as Record<string, unknown>).name, undefined);
    assert.deepEqual({ ...p.site }, { x: -48.2, y: -48.2, width: 96.4, depth: 96.4, lat: 43.2, lon: -77.5, north: 0, address: '', zone: null });
    assert.deepEqual(p.terrain.gis, { nx: 3, ny: 3, data: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' });
    assert.ok(p.terrain.resolution > 0 && Array.isArray(p.terrain.paint), 'other terrain fields come from the defaults');
    const line = p.objects[0] as Record<string, unknown>;
    assert.equal(line.type, 'propertyLine');
    assert.equal(line.setback, 0);
    assert.equal(line.showBearings, true);
    assert.equal((line.points as unknown[]).length, 4);
    assert.deepEqual((p.crm as Record<string, unknown>).fieldChecklist, [], 'fields only Field knows pass through');
    assert.notEqual(p.id, '00000000-0000-4000-8000-000000000001', 'fresh id');
  });

  test('metric units, and no units at all', () => {
    const metric = fictionalFieldDesign();
    metric.site.units = 'metric';
    assert.equal(parseProjectText(JSON.stringify(metric)).units, 'metric');
    const none = fictionalFieldDesign() as Record<string, any>;
    delete none.site.units;
    assert.equal(parseProjectText(JSON.stringify(none)).units, newProject().units, 'falls back to the default');
  });

  test('a visit package with a Field design imports', async () => {
    const zip = fictionalZip({ '00000000-0000-4000-8000-000000000001.landscapelogics': JSON.stringify(fictionalFieldDesign()) });
    const { deps, projects } = memoryDeps(zip);
    const res = await importFieldVisit(visit({ id: 'visit-quarry', title: '12 Quarry Rd', revision: 2 }), deps);
    assert.equal(res.status, 'imported');
    assert.equal(res.project.name, '12 Quarry Rd');
    assert.equal(res.project.objects[0].type, 'propertyLine');
    assert.equal(projects.size, 1);
  });
});

describe('importing a fictional visit', () => {
  test('account switch after download resolution disposes the OPFS package', async () => {
    const zip = fictionalZip();
    const opfs = fakeOpfs();
    const controller = new AbortController();
    let selected = 'A';
    const base = memoryDeps(zip);
    base.deps.accountId = 'A';
    base.deps.signal = controller.signal;
    base.deps.isActive = () => selected === 'A';
    base.deps.download = async (_visit, signal) => {
      assert.equal(signal, controller.signal);
      const name = 'studio-test-visit.zip';
      const handle = await opfs.root.getFileHandle(name);
      const writable = await handle.createWritable();
      await writable.write(zip);
      await writable.close();
      const data = await handle.getFile();
      queueMicrotask(() => { selected = 'B'; });
      return { data, dispose: () => opfs.root.removeEntry(name) };
    };

    await assert.rejects(importFieldVisit(visit(), base.deps), /account changed/);
    assert.equal(opfs.open, 0);
    assert.equal(opfs.files.size, 0);
    assert.equal(opfs.removed.size, 1);
    assert.equal(base.projects.size, 0);
  });

  test('an account switch during the download cannot write A’s body into B', async () => {
    let selected = 'A';
    const b = new Map<string, Project>();
    const started = deferred<void>();
    const release = deferred<void>();
    const base = memoryDeps(fictionalZip());
    const aSave = base.deps.saveNewProject;
    base.deps.accountId = 'A';
    base.deps.isActive = () => selected === 'A';
    base.deps.download = async () => {
      started.resolve();
      await release.promise;
      return fictionalZip();
    };
    base.deps.saveNewProject = async (p, signal) => {
      if (selected !== 'A') b.set(p.id, p);
      else await aSave(p, signal);
    };

    const job = importFieldVisit(visit(), base.deps);
    await started.promise;
    selected = 'B';
    release.resolve();
    await assert.rejects(job, /account changed/);
    assert.equal(base.projects.size, 0);
    assert.equal(b.size, 0);
  });

  test('an account switch while the index is paused rolls the captured A body back', async () => {
    let selected = 'A';
    const started = deferred<void>();
    const release = deferred<void>();
    const base = memoryDeps(fictionalZip());
    const indexes = new Map<string, Project>();
    base.deps.accountId = 'A';
    base.deps.isActive = () => selected === 'A';
    base.deps.saveNewProject = (p, signal) => saveNewProjectCompensated(p, {
      insert: async (project) => {
        base.projects.set(project.id, project);
        return true;
      },
      writeIndex: async (project) => {
        started.resolve();
        await release.promise;
        indexes.set(project.id, project);
      },
      rollback: async (project) => {
        base.projects.delete(project.id);
        indexes.delete(project.id);
      },
    }, () => selected === 'A' && !signal?.aborted);

    const job = importFieldVisit(visit(), base.deps);
    await started.promise;
    selected = 'B';
    release.resolve();
    await assert.rejects(job);
    assert.equal(base.projects.size, 0);
    assert.equal(indexes.size, 0);
  });

  test('an account switch during photo insertion never exposes A media in B', async () => {
    let selected = 'A';
    const started = deferred<void>();
    const release = deferred<void>();
    const photoZip = fictionalZip({
      'visit/metadata.json': JSON.stringify({ fieldVisit: { photos: [{ id: 'photo-1', file: 'photos/photo-1.jpg', created: T0 }] } }),
      'visit/photos/photo-1.jpg': 'private A photo',
      'visit/design.landscapelogics': projectFileText(fictionalDesign()),
    });
    const base = memoryDeps(photoZip);
    const aMedia = new Map<string, string>();
    const bMedia = new Map<string, string>();
    base.deps.accountId = 'A';
    base.deps.isActive = () => selected === 'A';
    base.deps.attachMedia = async (projectId, photo) => {
      started.resolve();
      await release.promise;
      // The storage handle for A remains A even after the global selection moves to B.
      aMedia.set(fieldPhotoMediaId(projectId, photo.id), await photo.blob.text());
    };

    const job = importFieldVisit(visit(), base.deps);
    await started.promise;
    selected = 'B';
    release.resolve();
    await assert.rejects(job, /account changed/);
    assert.equal(aMedia.get(`field-photo-${importedProjectId('visit-juniper', 1)}-photo-1`), 'private A photo');
    assert.equal(bMedia.size, 0);
    assert.equal(base.media.size, 0);
  });
  test('an account switch during a generic memo attachment keeps it bound to account A', async () => {
    let selected = 'A';
    const started = deferred<void>();
    const release = deferred<void>();
    const base = memoryDeps(fullAssetZip());
    const baseAttach = base.deps.attachMedia!;
    const aMedia = new Map<string, string>();
    const bMedia = new Map<string, string>();
    base.deps.accountId = 'A';
    base.deps.isActive = () => selected === 'A';
    base.deps.attachMedia = async (projectId, asset, name, signal) => {
      if (asset.kind !== 'audio') return baseAttach(projectId, asset, name, signal);
      started.resolve();
      await release.promise;
      aMedia.set(asset.mediaId!, await asset.blob.text());
    };

    const job = importFieldVisit(visit(), base.deps);
    await started.promise;
    selected = 'B';
    release.resolve();
    await assert.rejects(job, /account changed/);
    assert.equal(
      aMedia.get(fieldAssetMediaId(importedProjectId('visit-juniper', 1), 'memo-memo-1')),
      'memo bytes',
    );
    assert.equal(bMedia.size, 0);
  });

  test('attaches every capture photo to the revision’s project media', async () => {
    const metadata = JSON.stringify({ fieldVisit: { photos: [{ id: 'photo-1', file: 'photos/photo-1.jpg', created: T0 }] } });
    const { deps } = memoryDeps(fictionalZip({
      'visit/metadata.json': metadata,
      'visit/photos/photo-1.jpg': 'jpeg bytes',
      'visit/design.landscapelogics': projectFileText(fictionalDesign()),
    }));
    const attached: Array<{ projectId: string; id: string; name: string; text: string }> = [];
    deps.attachMedia = async (projectId, photo, name) => attached.push({ projectId, id: photo.id, name, text: await photo.blob.text() });
    const res = await importFieldVisit(visit(), deps);
    assert.deepEqual(attached, [{
      projectId: res.project.id,
      id: 'photo-1',
      name: 'photos/photo-1.jpg',
      text: 'jpeg bytes',
    }]);
    assert.deepEqual(res.project.fieldVisit?.photoIds, ['photo-1']);
  });
  test('imports and hydrates photos, memos, 3D views and maps with stable ids', async () => {
    const { deps, media, calls } = memoryDeps(fullAssetZip());
    const attached: Array<{ id: string; name: string; kind: string; text: string }> = [];
    const originalAttach = deps.attachMedia!;
    deps.attachMedia = async (projectId, asset, name, signal) => {
      attached.push({ id: asset.id, name, kind: asset.kind, text: await asset.blob.text() });
      await originalAttach(projectId, asset, name, signal);
    };
    const first = await importFieldVisit(visit(), deps);
    assert.deepEqual(first.project.fieldVisit?.photoIds, ['photo-1']);
    assert.deepEqual(first.project.fieldVisit?.assetIds, [
      'photo-1',
      'memo-memo-1',
      '3d-orbit_landscape_0',
      'map-tile-1',
    ]);
    assert.deepEqual(attached.map(({ id, name, kind }) => [id, name, kind]), [
      ['photo-1', 'photos/photo-1.jpg', 'photo'],
      ['memo-memo-1', 'memos/memo-1.m4a', 'audio'],
      ['3d-orbit_landscape_0', '3d-orbit/orbit_landscape_0.jpg', 'image'],
      ['map-tile-1', 'maps/tile-1.png', 'image'],
    ]);
    assert.deepEqual([...media.keys()], [
      fieldPhotoMediaId(first.project.id, 'photo-1'),
      fieldAssetMediaId(first.project.id, 'memo-memo-1'),
      fieldAssetMediaId(first.project.id, '3d-orbit_landscape_0'),
      fieldAssetMediaId(first.project.id, 'map-tile-1'),
    ]);

    await importFieldVisit(visit(), deps);
    assert.equal(calls.download, 1, 'a complete local media set is not downloaded again');
    assert.equal(attached.length, 4);
  });

  test('unlinked visit becomes a new project parsed with the .landscapelogics parser', async () => {
    const { deps, projects, calls } = memoryDeps(fictionalZip());
    const res = await importFieldVisit(visit(), deps);
    assert.equal(res.status, 'imported');
    const p = projects.get(importedProjectId('visit-juniper', 1))!;
    assert.ok(p, 'saved under the revision’s id');
    assert.equal(p.name, 'Juniper Lane backyard');
    assert.equal(p.format, 'groundwork');
    assert.deepEqual(p.objects.map((o) => o.id), ['obj-patio', 'obj-birch']);
    assert.equal(p.info.client, 'Rowan & Ellis Fairweather');
    assert.deepEqual(p.fieldVisit, { visitId: 'visit-juniper', revision: 1, packageId: 'pkg-1.zip', photoIds: [], assetIds: [], linkedProjectId: '', importedAt: T0 + 60_000, appliedModified: T0 + 60_000 });
    assert.ok(p.layers.length > 0 && p.env, 'migrated to the current project shape');
    assert.equal(p.crm?.activities?.length, 1);
    assert.equal(calls.activity, 0, 'no linked project to log on');
  });

  test('importing the same revision again opens the first import without downloading', async () => {
    const { deps, projects, calls } = memoryDeps(fictionalZip());
    const first = await importFieldVisit(visit(), deps);
    const second = await importFieldVisit(visit(), deps);
    assert.equal(second.status, 'already-imported');
    assert.equal(second.project.id, first.project.id);
    assert.equal(projects.size, 1);
    assert.deepEqual(calls, { download: 1, save: 1, activity: 0 });
  });

  test('edits to an imported design survive a repeat import of that revision', async () => {
    const { deps, projects } = memoryDeps(fictionalZip());
    const { project } = await importFieldVisit(visit(), deps);
    const edited = projects.get(project.id)!;
    edited.name = 'Juniper Lane – option A';
    edited.objects = [...edited.objects, { id: 'obj-new-bed', type: 'bed' } as never];
    const again = await importFieldVisit(visit(), deps);
    assert.equal(again.project.name, 'Juniper Lane – option A');
    assert.equal(again.project.objects.length, 3);
  });

  test('an existing cloud-synced import hydrates missing photos once without replacing local edits', async () => {
    const metadata = JSON.stringify({ fieldVisit: { photos: [{ id: 'photo-1', file: 'photos/photo-1.jpg', created: T0 }] } });
    const zip = fictionalZip({
      'visit/metadata.json': metadata,
      'visit/photos/photo-1.jpg': 'jpeg bytes',
      'visit/design.landscapelogics': projectFileText(fictionalDesign()),
    });
    const id = importedProjectId('visit-juniper', 1);
    const existing = fictionalDesign('Locally edited imported option');
    existing.id = id;
    existing.fieldVisit = {
      visitId: 'visit-juniper',
      revision: 1,
      packageId: 'pkg-1.zip',
      photoIds: ['photo-1'],
      linkedProjectId: '',
      importedAt: T0,
    };
    const { deps, projects, calls } = memoryDeps(zip, [existing]);
    const first = await importFieldVisit(visit(), deps);
    const second = await importFieldVisit(visit(), deps);
    assert.equal(first.project.name, 'Locally edited imported option');
    assert.equal(second.status, 'already-imported');
    assert.equal(projects.get(id)?.name, 'Locally edited imported option');
    assert.equal(calls.download, 1, 'the retained package is not downloaded after all photos exist');
    assert.equal(calls.save, 0);
  });
  test('upgrades a legacy photo-only reference without replacing project edits', async () => {
    const id = importedProjectId('visit-juniper', 1);
    const existing = fictionalDesign('Locally edited before full media support');
    existing.id = id;
    existing.fieldVisit = {
      visitId: 'visit-juniper',
      revision: 1,
      packageId: 'pkg-1.zip',
      photoIds: ['photo-1'],
      linkedProjectId: '',
      importedAt: T0,
    };
    const { deps, projects, media, calls } = memoryDeps(fullAssetZip(), [existing]);
    const photoId = fieldPhotoMediaId(id, 'photo-1');
    media.set(photoId, { id: photoId, projectId: id });

    const result = await importFieldVisit(visit(), deps);
    assert.equal(result.project.name, 'Locally edited before full media support');
    assert.equal(projects.get(id)?.name, 'Locally edited before full media support');
    assert.deepEqual(projects.get(id)?.fieldVisit?.assetIds, [
      'photo-1',
      'memo-memo-1',
      '3d-orbit_landscape_0',
      'map-tile-1',
    ]);
    assert.equal(media.size, 4);
    await importFieldVisit(visit(), deps);
    assert.equal(calls.download, 1);
    assert.equal(calls.save, 0);
  });

  test('a newer revision updates the same project when the designer hasn’t changed it', async () => {
    const { deps, projects } = memoryDeps(fictionalZip());
    const r1 = await importFieldVisit(visit(), deps);
    projects.get(r1.project.id)!.name = 'Juniper (renamed)';
    projects.get(r1.project.id)!.crm!.status = 'proposal';
    const r2 = await importFieldVisit(visit({ revision: 2, packageId: 'pkg-2.zip', updatedAt: T0 + 120_000 }), deps);
    assert.equal(r2.status, 'updated');
    assert.equal(r2.project.id, r1.project.id);
    assert.equal(projects.size, 1, 'no "(rev 2)" copy');
    const saved = projects.get(r1.project.id)!;
    assert.equal(saved.fieldVisit?.revision, 2);
    assert.equal(saved.fieldVisit?.packageId, 'pkg-2.zip');
    assert.equal(saved.fieldVisit?.appliedModified, saved.modified);
    assert.equal(saved.modified, T0 + 120_000, 'deterministic, so two computers write the same time');
    assert.equal(saved.name, 'Juniper (renamed)', 'name and CRM stay the designer’s');
    assert.equal(saved.crm?.status, 'proposal');
    assert.match(saved.crm!.activities![0].text, /Updated from field visit .*revision 2/);
    assert.equal(r2.status === 'updated' && r2.designKept, false);
    const again = await importFieldVisit(visit({ revision: 2, packageId: 'pkg-2.zip' }), deps);
    assert.equal(again.status, 'already-imported');
  });

  test('a newer revision keeps the design when the designer changed it, and only adds its media', async () => {
    const { deps, projects } = memoryDeps(fictionalZip());
    const r1 = await importFieldVisit(visit(), deps);
    const edited = projects.get(r1.project.id)!;
    edited.objects = edited.objects.slice(0, 1);
    edited.modified += 5000;
    const r2 = await importFieldVisit(visit({ revision: 2, packageId: 'pkg-2.zip' }), deps);
    assert.equal(r2.status, 'updated');
    assert.equal(r2.status === 'updated' && r2.designKept, true);
    const saved = projects.get(r1.project.id)!;
    assert.deepEqual(saved.objects.map((o) => o.id), ['obj-patio'], 'the designer’s design is untouched');
    assert.equal(saved.fieldVisit?.revision, 2);
    assert.ok(saved.modified > saved.fieldVisit!.appliedModified!, 'still counts as changed by the designer');
    assert.match(saved.crm!.activities![0].text, /design changes were kept/);
    assert.equal(projects.size, 1);
  });

  test('a newer revision waits while its project is open, then goes in', async () => {
    const { deps, projects } = memoryDeps(fictionalZip());
    await importFieldVisit(visit(), deps);
    let open = true;
    deps.isOpen = () => open;
    await assert.rejects(importFieldVisit(visit({ revision: 2, packageId: 'pkg-2.zip' }), deps), FieldVisitUpdateDeferred);
    assert.equal(projects.get(fieldProjectId('visit-juniper'))!.fieldVisit?.revision, 1);
    open = false;
    const res = await importFieldVisit(visit({ revision: 2, packageId: 'pkg-2.zip' }), deps);
    assert.equal(res.status, 'updated');
  });

  test('a revision kept as its own project before this change is left alone', async () => {
    const legacy = { ...fictionalDesign('Juniper (rev 2)'), id: importedProjectId('visit-juniper', 2) };
    const { deps, projects } = memoryDeps(fictionalZip(), [legacy]);
    const res = await importFieldVisit(visit({ revision: 2, packageId: 'pkg-2.zip' }), deps);
    assert.equal(res.status, 'already-imported');
    assert.equal(res.project.id, legacy.id);
    assert.equal(projects.size, 1);
  });

  test('the "New from Field" notice', () => {
    const project = { ...fictionalDesign(), name: 'Juniper' };
    assert.equal(fieldArrivalNotice({ status: 'imported', project }), 'New from Field: “Juniper” is in your projects');
    assert.equal(fieldArrivalNotice({ status: 'updated', project, revision: 3, designKept: false, addedPhotos: 2 }), 'New from Field: “Juniper” was updated with 2 new photos');
    assert.match(fieldArrivalNotice({ status: 'updated', project, revision: 3, designKept: true, addedPhotos: 1 })!, /revision 3 .*1 new photo\. Your design changes were kept/);
    assert.equal(fieldArrivalNotice({ status: 'already-imported', project }), null);
  });

  test('an import finished elsewhere during the download wins (no overwrite)', async () => {
    const { deps, projects, calls } = memoryDeps(fictionalZip());
    const id = importedProjectId('visit-juniper', 1);
    const theirs = { ...fictionalDesign('Imported in another tab'), id };
    const download = deps.download;
    deps.download = async (v) => {
      projects.set(id, theirs);
      return download(v);
    };
    const res = await importFieldVisit(visit(), deps);
    assert.equal(res.status, 'already-imported');
    assert.equal(res.project.name, 'Imported in another tab');
    assert.equal(calls.save, 0);
  });

  test('linked visit: new design for the same client; the CRM project only gains one activity', async () => {
    const maple = existingCrmProject();
    const { deps, projects } = memoryDeps(fictionalZip({ 'design.landscapelogics': projectFileText({ ...fictionalDesign('Maple sketch'), info: { ...fictionalDesign().info, client: '', address: '' } }) }), [maple]);
    const v = visit({ id: 'visit-maple', title: 'Maple Court walkthrough', projectId: 'prj_maple' });
    const res = await importFieldVisit(v, deps);
    assert.equal(res.status, 'imported');
    const p = res.project;
    assert.notEqual(p.id, 'prj_maple');
    assert.equal(p.crm?.clientId, 'cli_dana');
    assert.equal(p.crm?.status, 'proposal-sent');
    assert.notEqual(p.crm?.quoteNumber, 'GW-2026-4242', 'own quote number');
    assert.equal(p.info.client, 'Dana Okafor', 'blank client details filled from the linked project');
    assert.equal(p.info.address, '7 Maple Court');
    assert.equal(p.fieldVisit?.linkedProjectId, 'prj_maple');

    const after = projects.get('prj_maple')!;
    const { crm: crmAfter, ...restAfter } = after;
    const { crm: crmBefore, ...restBefore } = maple;
    assert.deepEqual(restAfter, restBefore, 'design, name and details of the CRM project unchanged');
    assert.deepEqual({ ...crmAfter, activities: undefined }, { ...crmBefore, activities: undefined });
    assert.equal(crmAfter!.activities!.length, 2);
    assert.match(crmAfter!.activities![0].text, /Maple Court walkthrough.*revision 1.*imported as/);
    assert.equal(crmAfter!.activities![1].id, 'act_old');

    // Logging is keyed by visit revision too, so retrying can't add a second entry.
    await deps.addActivityOnce('prj_maple', { ...crmAfter!.activities![0], date: 99 });
    await importFieldVisit(v, deps);
    assert.equal(projects.get('prj_maple')!.crm!.activities!.length, 2);
  });

  test('linked project missing on this device: imports unlinked details, no activity', async () => {
    const { deps, calls } = memoryDeps(fictionalZip());
    const res = await importFieldVisit(visit({ projectId: 'prj_deleted' }), deps);
    assert.equal(res.status, 'imported');
    assert.equal(res.project.fieldVisit?.linkedProjectId, 'prj_deleted');
    assert.equal(calls.activity, 0);
  });

  test('a bad package saves nothing', async () => {
    for (const zip of [fictionalZip({ 'readme.txt': 'no design' }), fictionalZip({ 'a.landscapelogics': '{"format":"other"}' }), fictionalZip({ 'a.landscapelogics': 'not json' })]) {
      const { deps, projects } = memoryDeps(zip);
      await assert.rejects(importFieldVisit(visit(), deps));
      assert.equal(projects.size, 0);
    }
  });

  test('a failed download saves nothing', async () => {
    const { deps, projects } = memoryDeps(fictionalZip());
    deps.download = async () => {
      throw new Error('The visit’s package isn’t in the cloud yet.');
    };
    await assert.rejects(importFieldVisit(visit(), deps), /isn’t in the cloud yet/);
    assert.equal(projects.size, 0);
  });
});

describe('inbox UI states', () => {
  const projects = [
    { id: 'prj_maple', name: 'Maple Court front yard', client: 'Dana Okafor', status: 'proposal-sent' as never, modified: 1, objects: 1 },
    { id: importedProjectId('visit-done', 1), name: 'Done', modified: 1, objects: 1 },
  ];
  const render = (state: FieldVisitsState, extra: Record<string, unknown> = {}) =>
    renderToStaticMarkup(createElement(FieldVisitsView, { state, projects, query: '', busy: {}, errors: {}, onImport: () => {}, onOpenProject: () => {}, ...extra }));
  const ready = (items: FieldVisit[], over = {}): FieldVisitsState => ({ status: 'ready', items, skipped: 0, offline: false, ...over });

  test('loading', () => assert.match(render({ status: 'loading' }), /Loading field visits/));
  test('signed out', () => assert.match(render({ status: 'signed-out' }), /Sign in to see field visits/));
  test('denied', () => assert.match(render({ status: 'denied' }), /role="alert".*isn’t allowed to read field visits/s));
  test('error', () => assert.match(render({ status: 'error', message: 'Backend unavailable' }), /Couldn’t load field visits.*Backend unavailable/s));
  test('empty', () => assert.match(render(ready([])), /No field visits yet/));
  test('offline with nothing cached', () => {
    const html = render(ready([], { offline: true }));
    assert.match(html, /field visits will load when you reconnect/);
    assert.doesNotMatch(html, /No field visits yet/);
  });
  test('skipped newer-schema documents are mentioned', () => assert.match(render(ready([visit()], { skipped: 2 })), /2 visits were saved by a newer version/));

  test('list: order, CRM link, imported state, per-visit errors', () => {
    const items = sortVisits([
      visit({ id: 'visit-a', title: 'Older unlinked', updatedAt: T0 - 5000 }),
      visit({ id: 'visit-maple', title: 'Maple walkthrough', projectId: 'prj_maple', updatedAt: T0 }),
      visit({ id: 'visit-gone', title: 'Orphan', projectId: 'prj_gone', updatedAt: T0 - 9000 }),
      visit({ id: 'visit-done', title: 'Already in', updatedAt: T0 - 7000 }),
    ]);
    const html = render(ready(items), { errors: { [importedProjectId('visit-a', 1)]: 'Your account can’t download this visit’s package.' } });
    const order = [...html.matchAll(/data-visit="([^"]+)"/g)].map((m) => m[1]);
    assert.deepEqual(order, ['visit-maple', 'visit-a', 'visit-done', 'visit-gone']);
    assert.match(html, /Linked to.*Maple Court front yard.*Dana Okafor.*Proposal/s);
    assert.match(html, /Not linked to a CRM project/);
    assert.match(html, /isn’t in your projects/);
    assert.match(html, /data-visit="visit-done".*?In your projects.*?Open design/s);
    assert.match(html, /role="alert"[^>]*>.*can’t download this visit’s package/s);
    assert.equal(newVisitCount(ready(items), projects), 0, 'visits saved before unread dots count as seen');
    assert.equal(newVisitCount(ready([visit({ updatedAt: UNREAD_SINCE_MS + 1 }), visit({ id: 'v2', updatedAt: UNREAD_SINCE_MS + 1, seenRevision: 1 })]), projects), 1);
    assert.doesNotMatch(html, /unread-dot/);
    assert.match(render(ready([visit({ updatedAt: UNREAD_SINCE_MS + 1 })])), /unread-dot/);
  });

  test('importing shows progress and disables the button', () => {
    const html = render(ready([visit()]), { busy: { [importedProjectId('visit-juniper', 1)]: true } });
    assert.match(html, /disabled="".*Adding…/s);
  });

  test('search filters by title and linked project', () => {
    const items = [visit({ id: 'v1', title: 'Juniper' }), visit({ id: 'v2', title: 'Walkthrough', projectId: 'prj_maple' })];
    assert.deepEqual([...render(ready(items), { query: 'okafor' }).matchAll(/data-visit="([^"]+)"/g)].map((m) => m[1]), ['v2']);
    assert.match(render(ready(items), { query: 'zzz' }), /No visits match/);
  });
});
