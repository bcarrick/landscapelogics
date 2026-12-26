// The Landscape Logics Field visit package (version 1), as a checker. docs/field-visit-package.md is the written spec;
// this checks a ZIP against it and lists every problem, so a package from any writer (this web app, Field for iOS,
// Field for Android) can be tested and opened with the same constraints.
import { unzipSync, strFromU8 } from 'fflate';
import { boundsOverlap, kinds, tags, validBounds } from './model';

export const PACKAGE_VERSION = 1;
/** Largest package the phones upload and Studio opens. */
export const MAX_PACKAGE_BYTES = 200 * 1024 * 1024;
/** Largest total of the files inside it. */
export const MAX_EXPANDED_BYTES = 2 * MAX_PACKAGE_BYTES;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const PHOTO = /^photos\/([0-9a-f-]{36})\.(jpg|png|webp)$/;
const MEMO = /^memos\/([0-9a-f-]{36})\.(m4a|webm)$/;
/** Google (orbit_*) and Apple (flyover_*) 3D views of the property, listed in fieldVisit.views3d. */
const VIEW3D = /^3d-orbit\/(?:orbit|flyover)_[a-z0-9_-]+\.jpg$/;
const MAP_TILE = /^maps\/[a-z0-9][a-z0-9._-]{0,127}\.(jpg|png|webp)$/;
const ROOT_FILES = ['metadata.json', 'zones.geojson', 'context.md', 'job-pack.json', 'elevation.json'];

type Json = Record<string, any>;
const isObj = (v: unknown): v is Json => !!v && typeof v === 'object' && !Array.isArray(v);
const isNum = (v: unknown): v is number => typeof v === 'number' && Number.isFinite(v);
const isPosition = (p: unknown) => Array.isArray(p) && p.length === 2 && isNum(p[0]) && isNum(p[1]) && Math.abs(p[0]) <= 180 && Math.abs(p[1]) <= 90;
const optional = (v: unknown, ok: (v: unknown) => boolean) => v === undefined || v === null || ok(v);

function archivePaths(zip: Uint8Array): string[] {
  const bytes = new DataView(zip.buffer, zip.byteOffset, zip.byteLength);
  let end = -1;
  for (let i = zip.byteLength - 22; i >= Math.max(0, zip.byteLength - 65_557); i--) {
    if (bytes.getUint32(i, true) === 0x06054b50) { end = i; break; }
  }
  if (end < 0 || bytes.getUint16(end + 4, true) || bytes.getUint16(end + 6, true)) return [];
  const count = bytes.getUint16(end + 10, true);
  let offset = bytes.getUint32(end + 16, true);
  const paths: string[] = [];
  for (let i = 0; i < count && offset + 46 <= zip.byteLength; i++) {
    if (bytes.getUint32(offset, true) !== 0x02014b50) break;
    const length = bytes.getUint16(offset + 28, true);
    const extra = bytes.getUint16(offset + 30, true);
    const comment = bytes.getUint16(offset + 32, true);
    if (offset + 46 + length > zip.byteLength) break;
    paths.push(strFromU8(zip.subarray(offset + 46, offset + 46 + length)));
    offset += 46 + length + extra + comment;
  }
  return paths;
}

/** Every way `zip` differs from a version 1 visit package; an empty list means it conforms. */
export function checkVisitPackage(zip: Uint8Array): string[] {
  const problems: string[] = [];
  const problem = (msg: string) => problems.push(msg);
  if (zip.byteLength > MAX_PACKAGE_BYTES) return [`The package is ${zip.byteLength} bytes; the limit is ${MAX_PACKAGE_BYTES}.`];

  const archiveNames = archivePaths(zip);
  const seenPaths = new Set<string>();
  for (const name of archiveNames) {
    if (seenPaths.has(name)) problem(`Duplicate path "${name}".`);
    seenPaths.add(name);
  }

  let entries: Record<string, Uint8Array>;
  let expanded = 0;
  try {
    entries = unzipSync(zip, {
      filter: (file) => {
        expanded += file.originalSize;
        return expanded <= MAX_EXPANDED_BYTES;
      },
    });
  } catch {
    return [...problems, 'Not a readable ZIP file.'];
  }
  if (expanded > MAX_EXPANDED_BYTES) {
    problem(`The files inside add up to ${expanded} bytes; the limit is ${MAX_EXPANDED_BYTES}.`);
    return problems;
  }
  const names = Object.keys(entries).filter((n) => !n.endsWith('/'));

  // Layout: one top folder "<name>.landscapelogics/" holding everything.
  const roots = new Set(names.map((n) => n.split('/')[0]));
  if (roots.size !== 1 || names.some((n) => !n.includes('/'))) {
    problem(`Everything must be inside one "<name>.landscapelogics/" folder; found: ${[...roots].join(', ') || 'nothing'}.`);
    return problems;
  }
  const root = [...roots][0];
  // Visits exported before December 2026 have a .groundwork folder and a .gwnative design; both stay valid.
  if (!/\.(landscapelogics|groundwork)$/.test(root)) problem(`The top folder "${root}" must end in ".landscapelogics".`);
  const files = new Map(names.map((n) => [n.slice(root.length + 1), entries[n]]));
  const designs = [...files.keys()].filter((f) => !f.includes('/') && /\.(landscapelogics|gwnative)$/.test(f));
  for (const f of files.keys()) {
    if (!ROOT_FILES.includes(f) && !designs.includes(f) && !PHOTO.test(f) && !MEMO.test(f) && !VIEW3D.test(f) && !MAP_TILE.test(f)) problem(`Unexpected file "${f}".`);
  }
  for (const f of ['metadata.json', 'zones.geojson', 'context.md']) if (!files.has(f)) problem(`Missing ${f}.`);
  if (designs.length !== 1) problem(`Expected one .landscapelogics design; found ${designs.length}.`);

  const json = (f: string): unknown => {
    const bytes = files.get(f);
    if (!bytes) return undefined;
    try {
      return JSON.parse(strFromU8(bytes));
    } catch {
      problem(`${f} isn't valid JSON.`);
      return undefined;
    }
  };

  // zones.geojson: one Feature per zone, in WGS84 [longitude, latitude].
  const zoneIds = new Set<string>();
  const zones = json('zones.geojson');
  if (zones !== undefined) {
    if (!isObj(zones) || zones.type !== 'FeatureCollection' || !Array.isArray(zones.features)) problem('zones.geojson must be a FeatureCollection.');
    else zones.features.forEach((f: unknown, i: number) => checkZone(f, `zones.geojson feature ${i + 1}`, zoneIds, problem));
  }

  // metadata.json: the property report plus the visit itself under fieldVisit.
  const meta = json('metadata.json');
  const referenced = new Set<string>();
  if (meta !== undefined) {
    if (!isObj(meta)) problem('metadata.json must be an object.');
    else {
      if (!isPosition([meta.lon, meta.lat])) problem('metadata.json needs lat and lon.');
      if (!Array.isArray(meta.images)) problem('metadata.json needs an images list.');
      if (designs.length === 1 && meta.designFile !== designs[0]) problem(`metadata.json designFile is "${meta.designFile}"; the design is "${designs[0]}".`);
      checkVisit(meta.fieldVisit, zoneIds, files, referenced, problem);
    }
  }
  for (const f of files.keys()) if ((PHOTO.test(f) || MEMO.test(f) || VIEW3D.test(f)) && !referenced.has(f)) problem(`${f} isn't referenced by any photo, note or 3D view.`);

  const elevation = json('elevation.json');
  if (elevation !== undefined && !validTerrain(elevation)) problem('elevation.json needs bounds [west, south, east, north], size 2–361 and size² finite values.');

  const jobPack = json('job-pack.json');
  if (jobPack !== undefined) checkJobPack(jobPack, files, referenced, problem);
  for (const f of files.keys()) if (MAP_TILE.test(f) && !referenced.has(f)) problem(`${f} isn't referenced by job-pack.json.`);

  if (designs.length === 1) checkDesign(json(designs[0]), designs[0], problem);
  return problems;
}

function validTerrain(value: unknown): value is Json {
  if (!isObj(value) || !validBounds(value.bounds)) return false;
  const size = value.size;
  return Number.isInteger(size) && size >= 2 && size <= 361 &&
    Array.isArray(value.values) && value.values.length === size ** 2 && value.values.every(isNum);
}

function checkJobPack(value: unknown, files: Map<string, Uint8Array>, referenced: Set<string>, problem: (m: string) => void) {
  if (!isObj(value)) return problem('job-pack.json must be an object.');
  if (!validBounds(value.bounds)) problem('job-pack.json needs bounds [west, south, east, north].');
  if (typeof value.imagery !== 'string') problem('job-pack.json imagery must be a string.');
  if (value.buildings !== null && !Array.isArray(value.buildings)) problem('job-pack.json buildings must be a list or null.');
  if (value.terrain !== null && !validTerrain(value.terrain)) problem('job-pack.json terrain must be null or a valid terrain patch.');
  if (!optional(value.savedAt, isNum)) problem('job-pack.json savedAt must be a number.');
  if (!Array.isArray(value.tiles)) return problem('job-pack.json tiles must be a list.');
  const mapFiles = new Set<string>();
  const tileIds = new Set<string>();
  value.tiles.forEach((tile: unknown, i: number) => {
    const at = `job-pack.json tiles[${i}]`;
    if (!isObj(tile)) return problem(`${at} must be an object.`);
    if (typeof tile.id !== 'string' || !tile.id) problem(`${at} needs an id.`);
    else if (tileIds.has(tile.id)) problem(`${at} repeats id "${tile.id}".`);
    else tileIds.add(tile.id);
    // Writers from 0.2.2 save pack bounds that contain every tile. Packages from Field 0.2.1 and earlier have NYS
    // tiles that stick out 10–30 m past the pack's north and south edges (the service stretches each tile's extent),
    // so the pack is read as the union of its bounds and tiles: a tile only has to overlap the pack.
    if (!validBounds(tile.bounds)) problem(`${at} needs bounds [west, south, east, north].`);
    else if (validBounds(value.bounds) && !boundsOverlap(value.bounds, tile.bounds)) problem(`${at} bounds must overlap the job pack bounds.`);
    if (typeof tile.file !== 'string' || !MAP_TILE.test(tile.file)) problem(`${at} file must be a safe maps/... PNG, JPEG or WebP name.`);
    else {
      if (mapFiles.has(tile.file)) problem(`${at} repeats map file "${tile.file}".`);
      mapFiles.add(tile.file);
      referenced.add(tile.file);
      if (!files.has(tile.file)) problem(`${at} file ${tile.file} is missing from the package.`);
    }
  });
}

function checkZone(f: unknown, at: string, ids: Set<string>, problem: (m: string) => void) {
  if (!isObj(f) || f.type !== 'Feature' || !isObj(f.properties) || !isObj(f.geometry)) return problem(`${at} must be a Feature with properties and geometry.`);
  if (typeof f.id !== 'string' || !f.id) problem(`${at} needs a string id.`);
  else if (ids.has(f.id)) problem(`${at} repeats id ${f.id}.`);
  else ids.add(f.id);
  const p = f.properties;
  if (typeof p.name !== 'string') problem(`${at} needs a name.`);
  if (!Object.hasOwn(kinds, p.kind)) return problem(`${at} has unknown kind "${p.kind}".`);
  if (p.method !== 'map' && p.method !== 'gps') problem(`${at} method must be "map" or "gps".`);
  if (!Array.isArray(p.localMeters)) problem(`${at} needs localMeters.`);
  for (const k of ['mapFeet', 'mapSqFt', 'tapeFeet', 'tapeSqFt', 'traceAccuracyM']) if (!optional(p[k], isNum)) problem(`${at} ${k} must be a number.`);
  const shape = kinds[p.kind as keyof typeof kinds].shape;
  const type = { polygon: 'Polygon', line: 'LineString', point: 'Point' }[shape];
  const c = f.geometry.coordinates;
  if (f.geometry.type !== type) return problem(`${at} is a ${p.kind} zone, so its geometry must be a ${type}.`);
  if (shape === 'point' && !isPosition(c)) problem(`${at} needs one [longitude, latitude] point.`);
  if (shape === 'line' && !(Array.isArray(c) && c.length >= 2 && c.every(isPosition))) problem(`${at} needs at least two points.`);
  if (shape === 'polygon') {
    const ring = Array.isArray(c) && c.length === 1 ? c[0] : null;
    const closed = Array.isArray(ring) && ring.length >= 4 && ring.every(isPosition) && ring[0][0] === ring.at(-1)[0] && ring[0][1] === ring.at(-1)[1];
    if (!closed) problem(`${at} needs one closed ring of at least three points.`);
  }
}

function checkVisit(v: unknown, zoneIds: Set<string>, files: Map<string, Uint8Array>, referenced: Set<string>, problem: (m: string) => void) {
  if (!isObj(v)) return problem('metadata.json needs fieldVisit.');
  if (v.version !== PACKAGE_VERSION) problem(`fieldVisit.version must be ${PACKAGE_VERSION}.`);
  if (typeof v.id !== 'string' || !UUID.test(v.id)) problem('fieldVisit.id must be a lowercase UUID.');
  if (!Number.isInteger(v.revision) || v.revision < 1) problem('fieldVisit.revision must be a whole number from 1.');
  if (!isNum(v.created) || !isNum(v.updated)) problem('fieldVisit needs created and updated (milliseconds).');
  if (typeof v.title !== 'string') problem('fieldVisit.title must be a string.');
  if (!isPosition(v.target)) problem('fieldVisit.target must be [longitude, latitude].');
  if (!isPosition(v.origin)) problem('fieldVisit.origin must be [longitude, latitude].');
  for (const k of ['projectId', 'projectName']) if (!optional(v[k], (x) => typeof x === 'string')) problem(`fieldVisit.${k} must be a string.`);
  const zoneRef = (z: unknown) => optional(z, (x) => typeof x === 'string' && zoneIds.has(x));
  const media = (file: unknown, pattern: RegExp, id: unknown, at: string) => {
    const m = typeof file === 'string' ? pattern.exec(file) : null;
    if (!m || m[1] !== id) return problem(`${at} file must be named after its id ("${pattern === PHOTO ? 'photos/<id>.jpg' : 'memos/<id>.m4a'}").`);
    if (!files.has(file as string)) problem(`${at} file ${file} is missing from the package.`);
    referenced.add(file as string);
  };

  if (!Array.isArray(v.photos)) problem('fieldVisit.photos must be a list.');
  else v.photos.forEach((p: Json, i: number) => {
    const at = `fieldVisit.photos[${i}]`;
    if (!isObj(p)) return problem(`${at} must be an object.`);
    if (typeof p.id !== 'string' || !UUID.test(p.id)) problem(`${at}.id must be a lowercase UUID.`);
    if (!isNum(p.created)) problem(`${at}.created must be a number.`);
    media(p.file, PHOTO, p.id, at);
    if (!zoneRef(p.zoneId)) problem(`${at}.zoneId must be the id of a zone in zones.geojson.`);
    for (const k of ['heading', 'lookDown', 'fovDeg']) if (!optional(p[k], isNum)) problem(`${at}.${k} must be a number.`);
    if (!optional(p.reference, (x) => x === 'true' || x === 'magnetic')) problem(`${at}.reference must be "true" or "magnetic".`);
    if (!optional(p.parcelMatch, (x) => x === 'gps' || x === 'visit')) problem(`${at}.parcelMatch must be "gps" or "visit".`);
    if (!optional(p.fix, (x) => isObj(x) && isPosition(x.point) && isNum(x.accuracy) && isNum(x.time))) problem(`${at}.fix needs point, accuracy and time.`);
  });

  const photoIds = new Set<string>(Array.isArray(v.photos) ? v.photos.flatMap((p: Json) => isObj(p) && typeof p.id === 'string' ? [p.id] : []) : []);
  if (!Array.isArray(v.notes)) problem('fieldVisit.notes must be a list.');
  else v.notes.forEach((n: Json, i: number) => {
    const at = `fieldVisit.notes[${i}]`;
    if (!isObj(n)) return problem(`${at} must be an object.`);
    if (typeof n.id !== 'string' || !UUID.test(n.id)) problem(`${at}.id must be a lowercase UUID.`);
    if (!isNum(n.created)) problem(`${at}.created must be a number.`);
    if (typeof n.text !== 'string') problem(`${at}.text must be a string.`);
    if (n.file !== undefined && n.file !== null) media(n.file, MEMO, n.id, at);
    if (!zoneRef(n.zoneId)) problem(`${at}.zoneId must be the id of a zone in zones.geojson.`);
    if (!optional(n.transcription, (x) => x === 'recorded' || x === 'transcribed')) problem(`${at}.transcription must be "recorded" or "transcribed".`);
    if (!optional(n.walkId, (x) => typeof x === 'string' && UUID.test(x))) problem(`${at}.walkId must be a lowercase UUID.`);
    if (!optional(n.photoId, (x) => typeof x === 'string' && photoIds.has(x))) problem(`${at}.photoId must be the id of a photo in fieldVisit.photos.`);
    if (n.photoId !== undefined && n.photoId !== null && (n.walkId === undefined || n.walkId === null)) problem(`${at}.photoId is only allowed on a walk note (with walkId).`);
  });

  if (!optional(v.views3d, Array.isArray)) problem('fieldVisit.views3d must be a list.');
  else (v.views3d ?? []).forEach((set: Json, i: number) => {
    const at = `fieldVisit.views3d[${i}]`;
    if (!isObj(set) || typeof set.source !== 'string' || !Array.isArray(set.views)) return problem(`${at} needs source and views.`);
    for (const k of ['sources', 'notes']) if (!optional(set[k], (x) => Array.isArray(x) && x.every((s) => typeof s === 'string'))) problem(`${at}.${k} must be a list of strings.`);
    set.views.forEach((view: Json, k: number) => {
      const vat = `${at}.views[${k}]`;
      if (!isObj(view)) return problem(`${vat} must be an object.`);
      if (typeof view.file !== 'string' || !VIEW3D.test(view.file)) return problem(`${vat}.file must be 3d-orbit/orbit_….jpg or 3d-orbit/flyover_….jpg.`);
      if (!files.has(view.file)) problem(`${vat} file ${view.file} is missing from the package.`);
      referenced.add(view.file);
      if (!['landscape', 'yard', 'yard-low', 'house'].includes(view.ring)) problem(`${vat}.ring must be landscape, yard, yard-low or house.`);
      for (const n of ['headingDeg', 'lookDownDeg', 'distanceM']) if (!isNum(view[n])) problem(`${vat}.${n} must be a number.`);
      if (!Array.isArray(view.camera) || view.camera.length !== 3 || !view.camera.every(isNum)) problem(`${vat}.camera must be [x, y, z] meters.`);
    });
  });

  if (!Array.isArray(v.tasks)) problem('fieldVisit.tasks must be a list.');
  else v.tasks.forEach((t: Json, i: number) => {
    const at = `fieldVisit.tasks[${i}]`;
    if (!isObj(t)) return problem(`${at} must be an object.`);
    if (!(tags as readonly string[]).includes(t.tag)) problem(`${at}.tag "${t.tag}" isn't one of: ${tags.join(', ')}.`);
    if (typeof t.done !== 'boolean') problem(`${at}.done must be true or false.`);
    if (!zoneRef(t.zoneId)) problem(`${at}.zoneId must be the id of a zone in zones.geojson.`);
  });
}

/** The design is either Field's slim design or a complete project file; both open in Studio and on the Mac. */
function checkDesign(d: unknown, name: string, problem: (m: string) => void) {
  if (!isObj(d)) return problem(`${name} isn't a JSON object.`);
  const slim = d.format === undefined;
  if (!slim && d.format !== 'groundwork') problem(`${name} format must be "groundwork" (or left out in Field's slim design).`);
  if (d.version !== 1) problem(`${name} version must be 1.`);
  if (slim && (!isObj(d.info) || typeof d.info.name !== 'string' || !isObj(d.site))) problem(`${name} is a slim design, so it needs info.name and site.`);
  if (!Array.isArray(d.objects) || !d.objects.every((o: unknown) => isObj(o) && typeof o.id === 'string' && typeof o.type === 'string')) {
    problem(`${name} needs an objects list where every object has an id and a type.`);
  }
}
