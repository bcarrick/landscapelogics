import { strToU8, Unzip, UnzipInflate, Zip, ZipDeflate, ZipPassThrough } from 'fflate';
import { ensureCCWPath } from '@landscapelogics/studio/geom/path';
import { captureFolderName, designFileName, projectFromReport, settleCaptureProject } from '@landscapelogics/studio/gis/captureDesign';
import { computeFootprintStats, renderContextMarkdown, type CapturedImage, type PropertyReport } from '@landscapelogics/studio/gis/propertyCapture';
import { newGuide, newHardscape, newLabel, newPlant, newPropertyLine } from '@landscapelogics/studio/model/defaults';
import type { FieldChecklistItem } from '@landscapelogics/studio/crm/types';
import { defaultProjectCrm } from '@landscapelogics/studio/crm/types';
import { SiteModel } from '@landscapelogics/studio/model/site';
import type { Project, SavedCamera } from '@landscapelogics/studio/model/types';
import { projectFileText } from '@landscapelogics/studio/app/interop';
import { encodeF32 } from '@landscapelogics/studio/terrain/terrain';
import { buildingsOnSite } from './gis';
import { boundsContain, closedRing, dimensions, distance, kinds, openRing, projectPoint, terrainAt, validBounds, validPosition, withTileBounds, type Bounds, type FieldNote, type FieldPhoto, type JobPack, type Position, type TerrainPatch, type Visit, type Zone } from './model';
import { MAX_EXPANDED_BYTES, MAX_PACKAGE_BYTES } from './packageSpec';
import { isWalkNote, photoWords } from './walk';

export const archiveLimit = MAX_PACKAGE_BYTES;
const mediaType = (name: string) => name.endsWith('.jpg') ? 'image/jpeg' : name.endsWith('.png') ? 'image/png' :
  name.endsWith('.webp') ? 'image/webp' : name.endsWith('.m4a') ? 'audio/mp4' : 'audio/webm';
const imageExt = (blob: Blob) => blob.type === 'image/png' ? 'png' : blob.type === 'image/webp' ? 'webp' : 'jpg';
const mapImageExt = (blob: Blob) => {
  const type = blob.type.split(';')[0].toLowerCase();
  return type === 'image/png' ? 'png' : type === 'image/webp' ? 'webp' :
    type === 'image/jpeg' || type === 'image/jpg' ? 'jpg' : '';
};
const mapTilePath = /^maps\/[a-z0-9][a-z0-9._-]{0,127}\.(?:jpg|png|webp)$/;

/** One 3D view the phones captured (Google Photorealistic 3D or Apple Flyover), stored in 3d-orbit/. */
export interface View3D {
  file: string; ring: string; description: string; headingDeg: number; lookDownDeg: number; fovDeg?: number;
  distanceM: number; camera: number[]; key: boolean; attribution?: string; blob?: Blob;
}
export interface Views3DSet { source: string; captured: number; views: View3D[]; sources: string[]; notes: string[] }
/** A visit as any writer holds it: this web app keeps media as blobs, the phone apps as files under the visit. */
export type PackagePhoto = Omit<FieldPhoto, 'blob'> & { blob?: Blob; file?: string };
export type PackageNote = Omit<FieldNote, 'audio'> & { audio?: Blob | { type: string }; file?: string };
export type PackageVisit = Omit<Visit, 'photos' | 'notes'> & { photos: PackagePhoto[]; notes: PackageNote[]; views3d?: Views3DSet[] };
export interface PackageTile { id: string; bounds: Bounds; file?: string; blob?: Blob }
export type PackagePack = Omit<JobPack, 'tiles'> & { tiles: PackageTile[] };
const ringOrder = ['landscape', 'yard', 'yard-low', 'house'];
const photoFile = (photo: PackagePhoto) => photo.file ?? `photos/${photo.id}.${imageExt(photo.blob!)}`;
const noteFile = (note: PackageNote) => note.file ?? (note.audio ? `memos/${note.id}${note.audio.type.includes('mp4') ? '.m4a' : '.webm'}` : undefined);
/** 3D views after the photos (readers match images to photos by position), landscape first. */
const views3D = (visit: PackageVisit) => (visit.views3d ?? []).flatMap((set) => set.views.map((view) => ({ set, view })))
  .sort((a, b) => ((ringOrder.indexOf(a.view.ring) + 10) % 10) - ((ringOrder.indexOf(b.view.ring) + 10) % 10) || a.set.source.localeCompare(b.set.source));

export function validatePackageSize(bytes: number, subject = 'This visit') {
  if (bytes > archiveLimit) throw new Error(`${subject} exceeds the 200 MB full-capture limit.`);
}

function validTerrain(terrain: TerrainPatch | null | undefined) {
  return terrain === null || terrain === undefined || (validBounds(terrain.bounds) && Number.isInteger(terrain.size) &&
    terrain.size >= 2 && terrain.size <= 361 && Array.isArray(terrain.values) &&
    terrain.values.length === terrain.size ** 2 && terrain.values.every(Number.isFinite));
}

function jobPackAssets(saved: PackagePack) {
  if (!validBounds(saved.bounds)) throw new Error('The job pack has invalid bounds.');
  if (!Array.isArray(saved.tiles)) throw new Error('The job pack has no valid tile list.');
  // Packs saved before 0.2.2 kept the requested box as their bounds while the NYS tiles stick out past it. Widen
  // them to their tiles (as the phones and this app now do when they save a pack) before checking containment.
  const pack = withTileBounds(saved);
  if (typeof pack.imagery !== 'string' || (pack.buildings !== null && !Array.isArray(pack.buildings))) {
    throw new Error('The job pack metadata is incomplete.');
  }
  if (!validTerrain(pack.terrain)) throw new Error('The job pack has invalid terrain metadata.');
  if (pack.savedAt !== undefined && !Number.isFinite(pack.savedAt)) throw new Error('The job pack has an invalid saved time.');
  if (!Array.isArray(pack.tiles)) throw new Error('The job pack has no valid tile list.');
  const files = new Set<string>();
  const ids = new Set<string>();
  const tiles = pack.tiles.map((tile, index) => {
    if (!tile || typeof tile.id !== 'string' || !tile.id || ids.has(tile.id)) throw new Error('The job pack contains an invalid or duplicate tile id.');
    ids.add(tile.id);
    if (!validBounds(tile.bounds) || !boundsContain(pack.bounds, tile.bounds)) throw new Error(`The job pack tile ${index + 1} has invalid bounds.`);
    const extension = tile.blob ? mapImageExt(tile.blob) : '';
    const file = tile.file ?? (extension ? `maps/${tile.id}.${extension}` : '');
    if (!mapTilePath.test(file)) throw new Error(`The job pack tile "${tile.id}" has an unsafe maps file name.`);
    if (files.has(file)) throw new Error(`The job pack references "${file}" more than once.`);
    if (!tile.file && !tile.blob) throw new Error(`The job pack tile "${tile.id}" has no downloaded file.`);
    files.add(file);
    return { id: tile.id, file, bounds: tile.bounds, blob: tile.blob };
  });
  return {
    json: JSON.stringify({
      bounds: pack.bounds, imagery: pack.imagery, buildings: pack.buildings,
      terrain: pack.terrain, savedAt: pack.savedAt, tiles: tiles.map(({ blob: _blob, ...tile }) => tile),
    }),
    tiles,
  };
}

function uniqueMedia(paths: string[]) {
  const seen = new Set<string>();
  for (const path of paths) {
    if (seen.has(path)) throw new Error(`The visit package contains "${path}" more than once.`);
    seen.add(path);
  }
  return paths;
}

export function visitReport(visit: PackageVisit, pack?: PackagePack) {
  const buildings = buildingsOnSite(visit as Visit, pack as JobPack);
  const main = buildings[0];
  const outline = main?.points;
  const origin: Position = outline
    ? outline.reduce<Position>((sum, p) => [sum[0] + p[0] / outline.length, sum[1] + p[1] / outline.length], [0, 0])
    : visit.target;
  const ground = pack?.terrain ? terrainAt(pack.terrain, origin) : null;
  const local = (p: Position): [number, number] => {
    const { x, y } = projectPoint(origin, p);
    return [x, y];
  };
  const photos = visit.photos.map((photo) => {
    const height = photo.fix && pack?.terrain ? terrainAt(pack.terrain, photo.fix.point) : null;
    return {
      file: photoFile(photo), source: 'Landscape Logics Field', kind: 'street',
      date: new Date(photo.created).toISOString(), key: true,
      description: [visit.zones.find((z) => z.id === photo.zoneId)?.name ?? 'Site photo',
        photo.checkpointId ? `Perimeter ${photo.checkpointId}` : null,
        photoWords(visit.notes, photo.id) ? `Said here: "${photoWords(visit.notes, photo.id)}"` : null].filter(Boolean).join(' · '),
      headingDeg: photo.heading ?? undefined, lookDownDeg: photo.lookDown ?? undefined, fovDeg: photo.fovDeg,
      camera: photo.fix ? [...local(photo.fix.point), height !== null && ground !== null ? height - ground + 1.6 : 1.6] : undefined,
    } satisfies CapturedImage;
  });
  const orbits = views3D(visit).map(({ set, view }) => ({
    file: view.file, source: set.source, kind: 'orbit', description: view.description, key: view.key,
    headingDeg: view.headingDeg, lookDownDeg: view.lookDownDeg, distanceM: view.distanceM, fovDeg: view.fovDeg,
    camera: view.camera.length === 3 ? view.camera as [number, number, number] : undefined,
    attribution: view.attribution || undefined,
  } satisfies CapturedImage));
  const footprint = outline?.map(local);
  const report: PropertyReport = {
    address: visit.title, resolvedAddress: visit.parcel?.record.address || visit.title,
    lat: origin[1], lon: origin[0], geocodedLat: visit.target[1], geocodedLon: visit.target[0],
    buildingTags: {}, createdAt: new Date(visit.created).toISOString().replace(/\.\d{3}Z$/, 'Z'), footprint,
    stats: footprint ? computeFootprintStats(footprint.map(([x, y]) => ({ x, y }))) : undefined,
    targetMethod: main ? main.record.source : 'Field visit location',
    buildingRecord: main?.record, parcel: visit.parcel?.record,
    parcelOutline: visit.parcel?.rings[0] ? openRing(visit.parcel.rings[0]).map(local) : undefined,
    nearbyBuildings: Math.max(0, buildings.length - 1),
    neighbors: buildings.slice(1).map(({ record, points }) => ({
      address: record.address, center: local([record.lon, record.lat]), outline: points.map(local), areaM2: record.areaM2, heightM: record.heightM,
    })),
    features: [], images: [...photos, ...orbits],
    notes: [...visit.notes.filter((n) => n.text).map((n) => n.text), ...(visit.views3d ?? []).flatMap((set) => set.notes)],
    sources: [...new Set([visit.parcel?.record.source, pack?.tiles.length ? pack.imagery : undefined,
      pack?.terrain ? 'USGS 3DEP bare-earth DEM' : undefined, ...buildings.map((b) => b.record.source),
      ...(visit.views3d ?? []).flatMap((set) => set.sources)]
      .filter((s): s is string => Boolean(s)))],
    terrainSource: pack?.terrain ? 'USGS 3DEP bare-earth DEM' : undefined,
    designFile: designFileName(visit.title),
  };
  return { report, origin };
}

function featureFor(zone: Zone, origin: Position) {
  const shape = kinds[zone.kind].shape;
  const { feet, sqFt } = dimensions(zone.points, shape === 'polygon');
  const points = shape === 'polygon' ? closedRing(zone.points) : zone.points;
  return {
    type: 'Feature', id: zone.id,
    geometry: shape === 'polygon' ? { type: 'Polygon', coordinates: [points] }
      : shape === 'line' ? { type: 'LineString', coordinates: points }
      : { type: 'Point', coordinates: points[0] },
    properties: { name: zone.name, kind: zone.kind, method: zone.method, mapFeet: feet, mapSqFt: sqFt,
      tapeFeet: zone.tapeFeet, tapeSqFt: zone.tapeSqFt, traceAccuracyM: zone.traceAccuracyM,
      localMeters: points.map((p) => { const { x, y } = projectPoint(origin, p); return [x, y]; }),
    },
  };
}

/** "Walk and talk": what the crew said while walking the yard, in order, each stretch with the photo taken after it. */
function walkSection(visit: PackageVisit, nameFor: (id: string | null) => string, oneLine: (s: string) => string): string[] {
  const walk = visit.notes.filter(isWalkNote).sort((a, b) => a.created - b.created);
  if (!walk.length) return [];
  return ['', '### Walk and talk', '',
    'Recorded while walking the yard. Each line is what was said before the photo named on it (photos are numbered as under Field photos), so it describes what that photo shows.', '',
    ...walk.map((note) => {
      const index = note.photoId ? visit.photos.findIndex((p) => p.id === note.photoId) : -1;
      const photo = index >= 0 ? visit.photos[index] : undefined;
      const where = photo ? `Photo ${index + 1} (${oneLine(nameFor(photo.zoneId))})` : oneLine(nameFor(note.zoneId));
      return `- ${where} · ${oneLine(note.text) || 'Not transcribed yet'}${noteFile(note) ? ` · [Recording](${noteFile(note)})` : ''}`;
    })];
}

function fieldSummary(visit: PackageVisit, report: PropertyReport) {
  const nameFor = (id: string | null) => visit.zones.find((z) => z.id === id)?.name ?? 'Whole property';
  const oneLine = (s: string) => s.replace(/[\r\n]+/g, ' ').trim();
  return [
    '## Field visit', '',
    'Use `zones.geojson` for feature geometry. Its coordinates are WGS84 and each feature also carries `localMeters` in this report’s east/north frame.',
    'Use the field photos below to verify site conditions. Compass references are recorded individually. Camera heights are estimates.', '',
    '### Proposal checklist', '',
    ...visit.tasks.map((task) => `- [${task.done ? 'x' : ' '}] ${nameFor(task.zoneId)} · ${task.tag}`),
    '', '### Zone measurements', '',
    ...visit.zones.map((zone) => {
      const shape = kinds[zone.kind].shape;
      const { feet, sqFt } = dimensions(zone.points, shape === 'polygon');
      const map = shape === 'point' ? '' : ` · map ${feet.toFixed(1)} ft${shape === 'polygon' ? ` · ${sqFt.toFixed(1)} sq ft` : ''}`;
      const tape = [zone.tapeFeet === undefined ? '' : `tape ${zone.tapeFeet} ft`, zone.tapeSqFt === undefined ? '' : `tape ${zone.tapeSqFt} sq ft`].filter(Boolean);
      return `- ${oneLine(zone.name)} · ${kinds[zone.kind].name}${map}${tape.length ? ' · ' + tape.join(' · ') : ''}`;
    }),
    '', '### Notes and voice memos', '',
    ...visit.notes.filter((note) => !isWalkNote(note)).map((note) => `- ${oneLine(nameFor(note.zoneId))} · ${oneLine(note.text) || 'Audio memo'}${noteFile(note) ? ` · [Recording](${noteFile(note)})` : ''}`),
    ...walkSection(visit, nameFor, oneLine),
    '', '### Field photos', '',
    ...visit.photos.map((photo, i) => {
      const geo = photo.fix ? `${photo.fix.point[1].toFixed(6)}, ${photo.fix.point[0].toFixed(6)} (±${photo.fix.accuracy.toFixed(1)} m)` : 'GPS unavailable';
      const heading = photo.heading === null ? 'heading unavailable' : `${photo.heading.toFixed(1)}° ${photo.reference ?? ''}`;
      const tilt = photo.lookDown === null ? 'tilt unavailable' : `${photo.lookDown.toFixed(1)}° look-down`;
      return `- Photo ${i + 1}: [${oneLine(report.images[i].description)}](${report.images[i].file}) · ${geo} · ${heading} · ${tilt}`;
    }),
    ...(visit.views3d?.length ? ['', '### 3D views (landscape, yard, then house)', '',
      ...visit.views3d.flatMap((set) => set.notes.map((n) => `- ${oneLine(n)}`)),
      ...views3D(visit).map(({ set, view }) => `- [${oneLine(view.description)}](${view.file}) · ${set.source} · camera ${view.camera.map((c) => c.toFixed(1)).join(', ')} m`)] : []),
    '',
    '### Landscape Logics field visit instructions', '',
    'Paste the message under "Prompt: build this property in Landscape Logics" into your AI assistant. It builds the property immediately from the capture. Field photos and tape measurements outrank every map source; the field zones and trees are already in the design at their recorded points. Mark what is existing and what is proposed work.', '',
  ].join('\n');
}

function zoneObjects(visit: PackageVisit, origin: Position) {
  return visit.zones.flatMap<Project['objects'][number]>((zone) => {
    const pts = zone.points.map((p) => projectPoint(origin, p));
    const id = `field-${visit.id}-${zone.id}`;
    const shape = kinds[zone.kind].shape;
    if (shape === 'polygon') {
      const obj = newHardscape(ensureCCWPath(pts), zone.kind === 'hardscape' ? 'other' : zone.kind as 'bed' | 'lawn');
      return [{ ...obj, id, followTerrain: true, name: zone.name }];
    }
    if (shape === 'line') {
      return pts.slice(0, -1).map((p, i) => ({ ...newGuide(p, pts[i + 1]), id: `${id}-${i}`, name: zone.name }));
    }
    if (zone.kind === 'tree') {
      return [{ ...newPlant('red-maple', pts[0].x, pts[0].y), id, name: zone.name, estimatedExisting: true }];
    }
    return [{ ...newLabel(pts[0].x, pts[0].y, zone.name), id, name: zone.name, show3d: true }];
  });
}

function fieldCameras(visit: PackageVisit, report: PropertyReport, height: (photo: PackagePhoto, camera: [number, number, number]) => number): SavedCamera[] {
  return visit.photos.flatMap((photo, i) => {
    const image = report.images[i];
    if (!image.camera || photo.heading === null || photo.lookDown === null) return [];
    const [x, y] = image.camera;
    const z = height(photo, image.camera);
    const az = photo.heading * Math.PI / 180, tilt = -photo.lookDown * Math.PI / 180, d = 15;
    return [{
      id: `field-${visit.id}-${photo.id}`, name: `Field photo · ${image.description}${photo.reference === 'magnetic' ? ' (magnetic)' : ''}`,
      position: [x, z, -y],
      target: [x + d * Math.sin(az) * Math.cos(tilt), z + d * Math.sin(tilt), -y - d * Math.cos(az) * Math.cos(tilt)],
      fov: photo.fovDeg ?? 55,
    }];
  });
}

function assignTerrain(project: Project, terrain: TerrainPatch, origin: Position) {
  const n = Math.min(161, terrain.size), samples = new Float32Array(n * n);
  const unitLat = projectPoint(origin, [origin[0], origin[1] + 0.001]).y * 1000;
  const unitLon = projectPoint(origin, [origin[0] + 0.001, origin[1]]).x * 1000;
  const ground = terrainAt(terrain, origin) ?? 0;
  for (let row = 0; row < n; row++) {
    for (let col = 0; col < n; col++) {
      const lon = origin[0] + (project.site.x + project.site.width * col / (n - 1)) / unitLon;
      const lat = origin[1] + (project.site.y + project.site.depth * row / (n - 1)) / unitLat;
      const [w, s, e, t] = terrain.bounds;
      const h = terrainAt(terrain, [Math.max(w, Math.min(e, lon)), Math.max(s, Math.min(t, lat))]);
      samples[row * n + col] = (h ?? ground) - ground;
    }
  }
  project.terrain.gis = { nx: n, ny: n, data: encodeF32(samples) };
  settleCaptureProject(project);
}

function proposalChecklist(visit: PackageVisit): FieldChecklistItem[] {
  return visit.tasks.map((task) => ({
    visitId: visit.id, id: `${task.zoneId ?? 'site'}-${task.tag}`,
    zone: visit.zones.find((z) => z.id === task.zoneId)?.name ?? 'Whole property', text: task.tag, done: task.done,
  }));
}

function designForVisit(visit: PackageVisit, pack: PackagePack | undefined, report: PropertyReport, origin: Position, summary: string) {
  const project = projectFromReport({ ...report, parcelOutline: undefined });
  const outlines = visit.parcel?.rings ?? [];
  const xy = [...outlines.flat(), ...visit.zones.flatMap((z) => z.points)].map((p) => projectPoint(origin, p));
  const span = Math.max(project.site.width, ...xy.map(({ x, y }) => Math.max(Math.abs(x), Math.abs(y)) * 2 + 12));
  Object.assign(project.site, { width: span, depth: span, x: -span / 2, y: -span / 2 });
  project.info.notes = summary;
  project.crm = { ...defaultProjectCrm(project.id), ...project.crm, fieldChecklist: proposalChecklist(visit) };
  project.objects.push(...outlines.map((ring) => ({
    ...newPropertyLine(openRing(ring).map((p) => projectPoint(origin, p)), true), name: 'Monroe County parcel boundary',
  })), ...zoneObjects(visit, origin));
  if (pack?.terrain) assignTerrain(project, pack.terrain, origin);
  project.cameras.push(...fieldCameras(visit, report, (_, camera) => camera[2]));
  return project;
}

/**
 * Every text file of a visit package (metadata.json, context.md, zones.geojson, the design and elevation.json),
 * by its name inside `<folder>/`, and the media files it lists. This web app and the Field phone apps (through
 * their engine page, src/field/google3d/page.ts) all write packages with it, so they match.
 */
export function visitPackageText(visit: PackageVisit, pack?: PackagePack) {
  const { report, origin } = visitReport(visit, pack);
  const summary = fieldSummary(visit, report);
  const project = designForVisit(visit, pack, report, origin, summary);
  const jobPack = pack ? jobPackAssets(pack) : undefined;
  const zones = { type: 'FeatureCollection', features: visit.zones.map((zone) => featureFor(zone, origin)) };
  const fieldVisit = {
    version: 1, id: visit.id, revision: visit.revision, updated: visit.updated, created: visit.created,
    title: visit.title, target: visit.target, origin, parcel: visit.parcel, projectId: visit.projectId, projectName: visit.projectName,
    photos: visit.photos.map(({ blob: _blob, ...photo }, i) => ({ ...photo, file: report.images[i].file })),
    notes: visit.notes.map(({ audio: _audio, ...note }, i) => ({ ...note, file: noteFile(visit.notes[i]) })),
    tasks: visit.tasks,
    views3d: visit.views3d?.length ? visit.views3d.map((set) => ({
      ...set,
      views: set.views.map(({ blob: _blob, ...view }) => view),
    })) : undefined,
  };
  const files: Record<string, string> = {
    'metadata.json': JSON.stringify({ ...report, fieldVisit }, null, 2),
    'context.md': renderContextMarkdown(report)
      .replace('from public map sources', 'from site observations and public map sources') + '\n\n' + summary,
    'zones.geojson': JSON.stringify(zones, null, 2),
    [report.designFile!]: projectFileText(project),
  };
  if (pack?.terrain) files['elevation.json'] = JSON.stringify(pack.terrain);
  if (jobPack) files['job-pack.json'] = jobPack.json;
  const media = uniqueMedia([...fieldVisit.photos.map((p) => p.file), ...views3D(visit).map(({ view }) => view.file),
    ...fieldVisit.notes.flatMap((n) => n.file ? [n.file] : []), ...(jobPack?.tiles.map((tile) => tile.file) ?? [])]);
  return { folder: captureFolderName(visit.title) + '.landscapelogics', files, media };
}

export interface ZipArchiveEntry { name: string; data: Blob | Uint8Array; compress?: boolean }
interface ZipArchiveOptions {
  chunkBytes?: number;
  packageBytes?: number;
  expandedBytes?: number;
  spoolFactory?: ArchiveSpoolFactory;
}

const ZIP_CHUNK_BYTES = 256 * 1024;
const UNZIP_CHUNK_BYTES = 8 * 1024;
const ZIP_PENDING_BYTES = 8 * 1024 * 1024;
export const MEMORY_ARCHIVE_FALLBACK_BYTES = 16 * 1024 * 1024;

interface OpfsWritable {
  write(data: Uint8Array): Promise<void>;
  close(): Promise<void>;
  abort?(): Promise<void>;
}
interface OpfsFile {
  createWritable(): Promise<OpfsWritable>;
  getFile(): Promise<File>;
}
export interface OpfsDirectory {
  getFileHandle(name: string, options: { create: boolean }): Promise<OpfsFile>;
  removeEntry(name: string): Promise<void>;
}
export interface ArchiveSpool {
  write(data: Uint8Array): Promise<void>;
  close(): Promise<Blob>;
  dispose(): Promise<void>;
  abort(): Promise<void>;
}
export interface ArchiveSpoolFactory {
  create(name: string, mime?: string): Promise<ArchiveSpool>;
}
const archiveDisposals = new WeakMap<Blob, () => Promise<void>>();

/** Release a temporary OPFS/fallback export after the native share or browser download has finished using it. */
export async function disposeArchiveBlob(blob: Blob) {
  await archiveDisposals.get(blob)?.();
}

export async function spoolArchiveResponse(
  response: Response,
  name: string,
  options: {
    expectedBytes?: number;
    maxBytes?: number;
    chunkBytes?: number;
    spoolFactory?: ArchiveSpoolFactory;
  } = {},
) {
  const maxBytes = options.maxBytes ?? MAX_PACKAGE_BYTES;
  const expectedBytes = options.expectedBytes ?? 0;
  if (expectedBytes > maxBytes) throw new Error(`This visit exceeds the ${Math.round(maxBytes / 1048576)} MB full-capture limit.`);
  const length = Number(response.headers.get('content-length'));
  if (Number.isFinite(length) && length > maxBytes) {
    await response.body?.cancel().catch(() => undefined);
    throw new Error(`This visit exceeds the ${Math.round(maxBytes / 1048576)} MB full-capture limit.`);
  }
  if (!response.body) throw new Error('This browser cannot stream a large visit download. Try a current browser with OPFS and Fetch streaming support.');
  const output = await (options.spoolFactory ?? createArchiveSpoolFactory()).create(
    name,
    response.headers.get('content-type')?.split(';')[0] || 'application/zip',
  );
  const reader = response.body.getReader();
  const chunkBytes = Math.max(1, options.chunkBytes ?? ZIP_CHUNK_BYTES);
  let received = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      received += value.byteLength;
      if (received > maxBytes) throw new Error(`This visit exceeds the ${Math.round(maxBytes / 1048576)} MB full-capture limit.`);
      for (let offset = 0; offset < value.byteLength; offset += chunkBytes) {
        await output.write(value.subarray(offset, Math.min(value.byteLength, offset + chunkBytes)));
      }
    }
    if (expectedBytes > 0 && received !== expectedBytes) {
      throw new Error('The visit package does not match this revision. Try refreshing the inbox.');
    }
    const blob = await output.close();
    archiveDisposals.set(blob, () => output.dispose());
    return blob;
  } catch (error) {
    await reader.cancel(error).catch(() => undefined);
    await output.abort();
    throw error;
  } finally {
    reader.releaseLock();
  }
}

type OpfsProvider = () => Promise<OpfsDirectory | undefined>;

/**
 * Use OPFS for archive-sized files. Browsers without it get one deliberately small, shared
 * in-memory budget, so an old WebView fails predictably instead of attempting a 200 MB allocation.
 */
export function createArchiveSpoolFactory(options: {
  opfs?: OpfsProvider;
  fallbackBytes?: number;
} = {}): ArchiveSpoolFactory {
  const fallbackBytes = options.fallbackBytes ?? MEMORY_ARCHIVE_FALLBACK_BYTES;
  const provider: OpfsProvider = options.opfs ?? (async () => {
    const getDirectory = (navigator as typeof navigator & {
      storage?: { getDirectory?: () => Promise<OpfsDirectory> };
    }).storage?.getDirectory;
    return getDirectory ? getDirectory.call(navigator.storage) : undefined;
  });
  let directory: Promise<OpfsDirectory | undefined> | undefined;
  let fallbackUsed = 0;
  return {
    async create(requestedName, mime = 'application/octet-stream') {
      directory ??= provider().catch(() => undefined);
      const root = await directory;
      if (root) {
        const name = `field-${crypto.randomUUID()}-${requestedName.replaceAll(/[^A-Za-z0-9._-]/g, '_')}`;
        const handle = await root.getFileHandle(name, { create: true });
        const writable = await handle.createWritable();
        let finished = false;
        let removed = false;
        const dispose = async () => {
          if (removed) return;
          removed = true;
          await root.removeEntry(name).catch(() => undefined);
        };
        return {
          write: async (data) => { await writable.write(new Uint8Array(data)); },
          close: async () => {
            if (!finished) {
              finished = true;
              await writable.close();
            }
            return handle.getFile();
          },
          dispose,
          abort: async () => {
            if (!finished) {
              finished = true;
              await writable.abort?.().catch(() => undefined);
            }
            await dispose();
          },
        };
      }
      const chunks: Uint8Array<ArrayBuffer>[] = [];
      let bytes = 0;
      let released = false;
      const release = () => {
        if (released) return;
        released = true;
        fallbackUsed -= bytes;
        bytes = 0;
        chunks.length = 0;
      };
      return {
        write: async (data) => {
          if (fallbackUsed + data.byteLength > fallbackBytes) {
            throw new Error(`This browser can only process ${Math.round(fallbackBytes / 1048576)} MB without Origin Private File System (OPFS) support.`);
          }
          const copy = new Uint8Array(data);
          chunks.push(copy);
          bytes += copy.byteLength;
          fallbackUsed += copy.byteLength;
        },
        close: async () => new Blob(chunks, { type: mime }),
        dispose: async () => release(),
        abort: async () => release(),
      };
    },
  };
}

/**
 * Build a ZIP from one source at a time. Media is sliced into bounded reads, fed to fflate's
 * streaming writer, and emitted as Blob chunks; the complete uncompressed archive is never
 * materialized alongside the compressed result.
 */
export async function streamZipArchive(folder: string, entries: ZipArchiveEntry[], options: ZipArchiveOptions = {}) {
  const chunkBytes = Math.max(1, options.chunkBytes ?? ZIP_CHUNK_BYTES);
  const packageBytes = options.packageBytes ?? MAX_PACKAGE_BYTES;
  const expandedBytes = options.expandedBytes ?? MAX_EXPANDED_BYTES;
  const spoolFactory = options.spoolFactory ?? createArchiveSpoolFactory();
  const output = await spoolFactory.create(`${folder}.zip`, 'application/zip');
  let outputBytes = 0;
  let inputBytes = 0;
  let pendingBytes = 0;
  let writes = Promise.resolve();
  let failure: unknown;
  const zip = new Zip((error, data) => {
    if (error) { failure ??= error; return; }
    if (data && !failure) {
      outputBytes += data.length;
      pendingBytes += data.byteLength;
      if (outputBytes > packageBytes) {
        failure = new Error('This visit exceeds the 200 MB full-capture limit.');
      } else if (pendingBytes > ZIP_PENDING_BYTES) {
        failure = new Error('The ZIP writer exceeded its bounded output queue.');
      } else {
        const copy = new Uint8Array(data);
        writes = writes.then(async () => {
          await output.write(copy);
          pendingBytes -= copy.byteLength;
        }).catch((error) => {
          failure ??= error;
        });
      }
    }
  });
  const drain = async () => {
    await writes;
    if (failure) throw failure;
  };
  const write = async (bytes: Uint8Array, final: boolean, stream: ZipPassThrough | ZipDeflate) => {
    inputBytes += bytes.length;
    if (inputBytes > expandedBytes) throw new Error('This visit expands beyond the 400 MB full-capture limit.');
    stream.push(bytes, final);
    await drain();
  };
  try {
    for (const entry of entries) {
      const source = entry.data;
      const name = `${folder}/${entry.name}`;
      const stream = entry.compress === false || source instanceof Blob
        ? new ZipPassThrough(name)
        : new ZipDeflate(name, { level: 3 });
      zip.add(stream);
      if (source instanceof Blob) {
        if (source.size === 0) await write(new Uint8Array(), true, stream);
        for (let offset = 0; offset < source.size; offset += chunkBytes) {
          const end = Math.min(source.size, offset + chunkBytes);
          const bytes = new Uint8Array(await source.slice(offset, end).arrayBuffer());
          await write(bytes, end === source.size, stream);
        }
      } else if (source.length === 0) {
        await write(new Uint8Array(), true, stream);
      } else {
        for (let offset = 0; offset < source.length; offset += chunkBytes) {
          const end = Math.min(source.length, offset + chunkBytes);
          await write(source.subarray(offset, end), end === source.length, stream);
        }
      }
    }
    zip.end();
    await drain();
    const blob = await output.close();
    validatePackageSize(blob.size);
    archiveDisposals.set(blob, () => output.dispose());
    return blob;
  } catch (error) {
    zip.terminate();
    await output.abort();
    throw error;
  }
}

export async function exportVisit(visit: Visit & { views3d?: Views3DSet[] }, pack?: JobPack) {
  const { folder, files: text } = visitPackageText(visit, pack);
  const media = [
    ...visit.photos.map((photo) => ({ file: photoFile(photo), blob: photo.blob })),
    ...visit.notes.flatMap((note) => note.audio ? [{ file: noteFile(note)!, blob: note.audio }] : []),
    ...views3D(visit).map(({ view }) => {
      if (!view.blob) throw new Error(`The 3D view "${view.file}" is not available for export.`);
      return { file: view.file, blob: view.blob };
    }),
    ...(pack ? jobPackAssets(pack).tiles.map((tile) => {
      if (!tile.blob) throw new Error(`The job pack tile "${tile.id}" is not available for export.`);
      return { file: tile.file, blob: tile.blob };
    }) : []),
  ];
  return streamZipArchive(folder, [
    ...Object.entries(text).map(([name, body]) => ({ name, data: strToU8(body), compress: true })),
    ...media.map(({ file, blob }) => ({ name: file, data: blob, compress: false })),
  ]);
}

export interface ImportedFieldAsset {
  id: string;
  category: 'photo' | 'memo' | '3d-orbit' | 'map';
  kind: 'photo' | 'audio' | 'image';
  name: string;
  blob: Blob;
  created: number;
}
export interface ImportedVisit {
  visit: Visit;
  report: PropertyReport;
  context: string;
  terrain?: TerrainPatch;
  assets: ImportedFieldAsset[];
  /** Release every file-backed archive asset after callers have copied or finished using it. */
  dispose(): Promise<void>;
}

type SpoolRecord = { blob: Blob; dispose(): Promise<void> };

async function streamFieldArchive(blob: Blob, options: {
  chunkBytes?: number;
  spoolFactory?: ArchiveSpoolFactory;
} = {}): Promise<Map<string, SpoolRecord>> {
  validatePackageSize(blob.size, 'This Landscape Logics ZIP');
  const chunkBytes = Math.max(1, options.chunkBytes ?? UNZIP_CHUNK_BYTES);
  const spoolFactory = options.spoolFactory ?? createArchiveSpoolFactory();
  const entries = new Map<string, SpoolRecord>();
  const allSpools = new Set<ArchiveSpool>();
  const seen = new Set<string>();
  let expanded = 0;
  let actualExpanded = 0;
  let queued = 0;
  let failure: unknown;
  let writes = Promise.resolve();
  const unzip = new Unzip((file) => {
    if (failure) return;
    const directory = file.name.endsWith('/');
    const name = safeFieldArchivePath(file.name);
    if (!name) {
      failure = new Error(`The visit package contains an unsafe archive path "${file.name}".`);
      return;
    }
    if (seen.has(name)) {
      failure = new Error(`The visit package contains a duplicate archive path "${name}".`);
      return;
    }
    seen.add(name);
    if (directory) return;
    if (file.originalSize !== undefined) {
      expanded += file.originalSize;
      if (expanded > MAX_EXPANDED_BYTES) failure = new Error('This ZIP expands beyond the 400 MB import limit.');
    }
    if (failure || file.compression !== 0 && file.compression !== 8) {
      failure ??= new Error(`The visit package uses unsupported ZIP compression for "${name}".`);
      return;
    }
    let spool: ArchiveSpool | undefined;
    const ready = spoolFactory.create(name, mediaType(name));
    allSpools.add(awaitableSpool(ready, allSpools));
    file.ondata = (error, data, final) => {
      if (error) { failure ??= error; return; }
      if ((data?.byteLength ?? 0) + queued > ZIP_PENDING_BYTES) {
        failure ??= new Error('The ZIP reader exceeded its bounded output queue.');
      }
      const copy = !failure && data?.length ? new Uint8Array(data) : undefined;
      if (copy) {
        actualExpanded += copy.byteLength;
        if (actualExpanded > MAX_EXPANDED_BYTES) failure ??= new Error('This ZIP expands beyond the 400 MB import limit.');
      }
      if (copy) {
        queued += copy.byteLength;
        if (queued > ZIP_PENDING_BYTES) failure ??= new Error('The ZIP reader exceeded its bounded output queue.');
      }
      writes = writes.then(async () => {
        if (failure) throw failure;
        spool ??= await ready;
        if (copy) await spool.write(copy);
        if (copy) queued -= copy.byteLength;
        if (final && spool) {
          const output = await spool.close();
          entries.set(name, { blob: output, dispose: () => spool!.dispose() });
        }
      }).catch((error) => {
        failure ??= error;
      });
    };
    file.start();
  });
  unzip.register(UnzipInflate);
  const fail = async () => {
    await writes.catch(() => undefined);
    if (failure) throw failure;
  };
  try {
    for (let offset = 0; offset < blob.size; offset += chunkBytes) {
      if (failure) throw failure;
      const end = Math.min(blob.size, offset + chunkBytes);
      const bytes = new Uint8Array(await blob.slice(offset, end).arrayBuffer());
      unzip.push(bytes, end === blob.size);
      await writes;
      if (failure) throw failure;
    }
    await fail();
    return entries;
  } catch (error) {
    await Promise.all([...allSpools].map((spool) => spool.abort().catch(() => undefined)));
    throw error instanceof Error && (
      error.message.startsWith('The ZIP')
      || error.message.startsWith('The visit package')
      || error.message.startsWith('This browser can only process')
    )
      ? error
      : new Error('The visit package isn’t a readable ZIP file.');
  }
}

function awaitableSpool(ready: Promise<ArchiveSpool>, all: Set<ArchiveSpool>): ArchiveSpool {
  return {
    write: async (data) => (await ready).write(data),
    close: async () => (await ready).close(),
    dispose: async () => (await ready).dispose(),
    abort: async () => {
      const spool = await ready.catch(() => undefined);
      if (spool) {
        await spool.abort();
        all.delete(spool);
      }
    },
  };
}

function safeFieldArchivePath(raw: string): string | null {
  const name = raw.endsWith('/') ? raw.slice(0, -1) : raw;
  if (!name || /[\x00-\x1f\x7f]/.test(name) || name.includes('\\') || name.startsWith('/') || /^[A-Za-z]:/.test(name)) return null;
  const segments = name.split('/');
  if (segments.some((segment) => !segment || segment === '.' || segment === '..' || /%2e|%2f|%5c/i.test(segment))) return null;
  return segments.join('/');
}

export async function decodeVisit(blob: Blob, options: {
  chunkBytes?: number;
  spoolFactory?: ArchiveSpoolFactory;
} = {}): Promise<ImportedVisit> {
  validatePackageSize(blob.size, 'This Landscape Logics ZIP');
  const all = await streamFieldArchive(blob, options);
  let retained = false;
  try {
  const names = [...all.keys()];
  const retainedAssets = new Set<string>();
  const index = names.filter((name) => name.endsWith('/metadata.json'));
  if (index.length !== 1) throw new Error('Choose a Landscape Logics Field visit ZIP.');
  const root = index[0].slice(0, -'metadata.json'.length);
  const read = async (key: string, needed = true) => {
    const name = root + key;
    const record = all.get(name);
    if (!record) {
      if (needed) throw new Error(`The visit ZIP is missing ${key}.`);
      return undefined;
    }
    return record.blob.text();
  };
  const json = async (key: string, needed = true) => {
    const text = await read(key, needed);
    return text === undefined ? undefined : JSON.parse(text);
  };
  const report = await json('metadata.json') as PropertyReport & { fieldVisit?: Record<string, unknown> };
  const meta = report.fieldVisit as (Omit<Visit, 'zones' | 'photos' | 'notes'> & { version: number; photos: (Omit<FieldPhoto, 'blob'> & { file: string })[]; notes: (Omit<Visit['notes'][number], 'audio'> & { file?: string })[] }) | undefined;
  if (!meta || meta.version !== 1 || typeof meta.id !== 'string' || !/^[a-f0-9-]{36}$/i.test(meta.id) || !validPosition(meta.target) || !Array.isArray(meta.photos) || !Array.isArray(meta.notes) || !Array.isArray(meta.tasks) ||
    !validPosition([report.lon, report.lat]) || typeof meta.title !== 'string') throw new Error('The ZIP is missing valid field visit metadata.');
  const geometry = (await json('zones.geojson'))?.features as ReturnType<typeof featureFor>[] | undefined;
  if (!Array.isArray(geometry)) throw new Error('The visit ZIP is missing zones.geojson.');
  const zones: Zone[] = geometry.map((feature) => {
    const kind = feature.properties?.kind;
    if (!Object.hasOwn(kinds, kind) || typeof feature.id !== 'string' || typeof feature.properties.name !== 'string') throw new Error('The ZIP contains an invalid zone.');
    const coordinates = feature.geometry?.coordinates;
    const points = feature.geometry?.type === 'Polygon' ? openRing((coordinates as Position[][])[0] ?? [])
      : feature.geometry?.type === 'LineString' ? coordinates as Position[] : [coordinates as Position];
    const min = kinds[kind].shape === 'point' ? 1 : kinds[kind].shape === 'polygon' ? 3 : 2;
    if (!Array.isArray(points) || points.length < min || !points.every(validPosition)) throw new Error('The ZIP contains invalid zone coordinates.');
    return { id: feature.id, points, ...feature.properties };
  });
  const media = (file: string) => {
    const name = root + file;
    const record = all.get(name);
    if (!record) throw new Error('A photo or audio memo is missing from the ZIP.');
    retainedAssets.add(name);
    return record.blob.slice(0, record.blob.size, mediaType(file));
  };
  const visit: Visit = { ...meta, zones,
    photos: meta.photos.map(({ file, ...photo }) => ({ ...photo, blob: media(file) })),
    notes: meta.notes.map(({ file, ...note }) => ({ ...note, audio: file ? media(file) : undefined })),
  };
  const assets: ImportedFieldAsset[] = [];
  for (const photo of visit.photos) {
    const original = meta.photos.find((item) => item.id === photo.id)!;
    assets.push({ id: photo.id, category: 'photo', kind: 'photo', name: original.file, blob: photo.blob, created: photo.created });
  }
  for (const [index, note] of visit.notes.entries()) {
    const file = meta.notes[index].file;
    if (note.audio && file) assets.push({ id: `memo-${note.id}`, category: 'memo', kind: 'audio', name: file, blob: note.audio, created: note.created });
  }
  const sets = (meta as unknown as Pick<PackageVisit, 'views3d'>).views3d ?? [];
  for (const set of sets) for (const view of set.views) {
    const record = media(view.file);
    const match = /(?:orbit|flyover)_([a-z0-9_-]+)\.jpg$/i.exec(view.file);
    if (!match) throw new Error(`The visit ZIP contains an invalid 3D view path "${view.file}".`);
    assets.push({ id: `3d-${match[0].slice(0, -4)}`, category: '3d-orbit', kind: 'image', name: view.file, blob: record, created: set.captured });
  }
  const pack = await json('job-pack.json', false) as PackagePack | undefined;
  for (const tile of pack?.tiles ?? []) {
    if (!tile.file) continue;
    const record = media(tile.file);
    assets.push({ id: `map-${tile.id}`, category: 'map', kind: 'image', name: tile.file, blob: record, created: pack?.savedAt ?? meta.updated });
  }
  const context = await read('context.md', false) ?? '';
  const terrain = await json('elevation.json', false) as TerrainPatch | undefined;
  const usableTerrain = terrain && Array.isArray(terrain.bounds) && terrain.bounds.length === 4 &&
    terrain.bounds.every(Number.isFinite) && terrain.bounds[0] < terrain.bounds[2] && terrain.bounds[1] < terrain.bounds[3] &&
    Number.isInteger(terrain.size) && terrain.size > 1 && terrain.size <= 361 &&
    Array.isArray(terrain.values) && terrain.values.length === terrain.size ** 2 && terrain.values.every(Number.isFinite);
  const retainedRecords = [...all]
    .filter(([name]) => retainedAssets.has(name))
    .map(([, record]) => record);
  await Promise.all([...all]
    .filter(([name]) => !retainedAssets.has(name))
    .map(([, record]) => record.dispose()));
  let disposed: Promise<void> | undefined;
  const dispose = () => disposed ??= Promise.all(
    retainedRecords.map((record) => record.dispose()),
  ).then(() => undefined);
  retained = true;
  return { visit, report, context, terrain: usableTerrain ? terrain : undefined, assets, dispose };
  } finally {
    if (!retained) await Promise.all([...all.values()].map((record) => record.dispose()));
  }
}

export function mergeVisit(project: Project, data: ImportedVisit) {
  const { visit, report } = data;
  if (project.site.lat == null || project.site.lon == null) throw new Error('Set this project’s geographic location before importing a field visit.');
  const origin: Position = [project.site.lon, project.site.lat];
  const gap = distance(origin, [report.lon, report.lat]);
  if (gap > Math.max(80, Math.hypot(project.site.width, project.site.depth))) throw new Error('This visit is outside the project’s site. Choose the matching property or open it as a new design.');
  const prefix = `field-${visit.id}-`;
  const cx = project.site.x + project.site.width / 2, cy = project.site.y + project.site.depth / 2;
  // The Landscape Logics GIS loaders store geographic north along +Y and offset the origin to the site center.
  const objects = zoneObjects(visit, origin);
  for (const object of objects) {
    if (object.type === 'hardscape') object.points = object.points.map((p) => ({ ...p, x: p.x + cx, y: p.y + cy }));
    if (object.type === 'plant' || object.type === 'label') { object.x += cx; object.y += cy; }
    if (object.type === 'guide') { object.a.x += cx; object.a.y += cy; object.b.x += cx; object.b.y += cy; }
  }
  const offset = projectPoint(origin, [report.lon, report.lat]);
  const site = new SiteModel(project);
  const cameras = fieldCameras(visit, report, (_, camera) =>
    site.surfaceAt(camera[0] + offset.x + cx, camera[1] + offset.y + cy).h + 1.6);
  for (const camera of cameras) {
    camera.position[0] += offset.x + cx;
    camera.position[2] -= offset.y + cy;
    camera.target[0] += offset.x + cx;
    camera.target[2] -= offset.y + cy;
  }
  const start = `[Field visit ${visit.id}]`;
  const end = `[/Field visit ${visit.id}]`;
  const oldNotes = project.info.notes;
  const previous = oldNotes.indexOf(start), last = oldNotes.indexOf(end, previous + start.length);
  const base = previous >= 0 && last >= 0 ? oldNotes.slice(0, previous) + oldNotes.slice(last + end.length) : oldNotes;
  const summary = fieldSummary(visit, report);
  return {
    ...project,
    objects: [...project.objects.filter((o) => !o.id.startsWith(prefix)), ...objects],
    cameras: [...project.cameras.filter((c) => !c.id.startsWith(prefix)), ...cameras],
    crm: { ...defaultProjectCrm(project.id), ...project.crm, fieldChecklist: [
      ...(project.crm?.fieldChecklist ?? []).filter((item) => item.visitId !== visit.id), ...proposalChecklist(visit),
    ] },
    info: { ...project.info, notes: [base.trim(), start, summary, end].filter(Boolean).join('\n\n') },
  };
}

export function newProjectFromVisit(data: ImportedVisit, pack?: JobPack) {
  const terrainPack = data.terrain ? { bounds: data.terrain.bounds, terrain: data.terrain, tiles: [], buildings: null, imagery: '' } : undefined;
  return designForVisit(data.visit, pack ?? terrainPack, data.report, [data.report.lon, data.report.lat], fieldSummary(data.visit, data.report));
}
