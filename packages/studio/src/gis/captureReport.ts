// Property Capture's report and the text made from it: the PropertyReport that metadata.json holds,
// context.md, the two messages to Claude (survey, then build) and the images to attach. This is the one
// copy every app uses: Studio (web, Windows, Field's Studio) imports it, and the Mac runs it through
// JavaScriptCore (scripts/native-interop-entry.ts), so a capture reads the same wherever it was taken.
//
// Pure data and text, no DOM and no platform calls, so it runs anywhere. What a capture collected
// decides what the text says: Mac-only sources (zone boards, tree photos, `_ruler` close-ups, Apple
// Flyover) and Field photos each add their part only when their images are there.

import type { Vec2 } from '../model/types';
import { ensureCCWPath } from '../geom/path';
import type { BuildingRecord, ParcelRecord } from './publicRecords';
import type { AddressCheck } from './captureTarget';
import type { LidarSummary } from './lidar';

export interface CapturedImage {
  file: string;
  source: string;
  /** board: a zone board (one yard zone's gridded aerial beside its best photos). */
  kind: 'aerial' | 'map' | 'street' | 'orbit' | 'board' | 'contact-sheet';
  description: string;
  headingDeg?: number;
  lookDownDeg?: number;
  distanceM?: number;
  camera?: [number, number, number];
  fovDeg?: number;
  key: boolean;
  date?: string;
  panoID?: string;
  panoLatLon?: [number, number];
  focalPx?: number;
  numbers?: string[];
  /** The tree or shrub (T1…, S1…) a plant photo is aimed at. */
  plantID?: string;
  /** House walls (E numbers) a `_ruler` photo measures. */
  walls?: number[];
  /** Data credit to show with the image (Google 3D tiles). */
  attribution?: string;
  /** Taken at the property with Landscape Logics Field (source FIELD_SOURCE, kind street, under onsite/). */
  onsite?: boolean;
  /** Where the phone was: [lat, lon] from its GPS, with the fix's accuracy in meters. */
  gps?: [number, number];
  gpsAccuracyM?: number;
  /** When the photo was taken (ISO time). */
  takenAt?: string;
  /** What the crew wrote about the photo. */
  note?: string;
}

export interface FootprintStats {
  areaM2: number;
  perimeterM: number;
  lengthM: number;
  widthM: number;
  longAxisBearingDeg: number;
  vertexCount: number;
}

export interface SiteFeature {
  kind: string;
  name?: string;
  distanceM: number;
  bearingDeg: number;
}

/** A building near the target, relative to its center (Landscape Logics for Mac's NearbyBuilding). */
export interface NearbyBuilding {
  address?: string;
  center: [number, number];
  outline: [number, number][];
  areaM2?: number;
  heightM?: number;
}

export interface SlopeInfo {
  rangeM: number;
  gradePercent: number;
  downhillBearingDeg?: number;
  sampledSizeM: number;
}

/** The app and build that made a capture, so captures from different versions can be told apart. */
export interface CaptureGenerator {
  /** "Landscape Logics for Mac", "Landscape Logics Web", "Landscape Logics for Windows"… */
  app: string;
  version?: string;
  /** Commits on main when built. */
  build?: string;
  /** Short git commit, "+changes" when built with uncommitted edits. */
  commit?: string;
  /** ISO 8601 build time. */
  builtAt?: string;
  /** Where the app ran from (the Mac: ~/Applications or /Applications). */
  location?: string;
}

/** "Landscape Logics for Mac 0.1, build 812, commit c02b278, built 2026-12-11". */
export function generatorLabel(g: CaptureGenerator | undefined): string {
  if (!g) return 'an unstamped development build of Landscape Logics';
  const parts = [g.version ? `${g.app} ${g.version}` : g.app];
  if (g.build) parts.push(`build ${g.build}`);
  parts.push(g.commit ? `commit ${g.commit}` : 'development build');
  if (g.builtAt) parts.push(`built ${g.builtAt.slice(0, 10)}`);
  return parts.join(', ');
}

export interface PropertyReport {
  address: string;
  resolvedAddress: string;
  lat: number;
  lon: number;
  geocodedLat: number;
  geocodedLon: number;
  createdAt: string;
  footprint?: [number, number][];
  buildingTags: Record<string, string>;
  /** Set when every OpenStreetMap server failed (so a missing outline means "unknown", not "none"). */
  osmLookupError?: string;
  stats?: FootprintStats;
  nearbyBuildings: number;
  neighbors?: NearbyBuilding[];
  street?: SiteFeature;
  features: SiteFeature[];
  slope?: SlopeInfo;
  images: CapturedImage[];
  notes: string[];
  sources: string[];
  /** How the target building was chosen (USA Structures address match, map pick, or nearest outline). */
  targetMethod?: string;
  /** Addressed building record from FEMA/ORNL/USGS USA Structures when matched. */
  buildingRecord?: BuildingRecord;
  /** County tax parcel & assessor record (Monroe County, NY + ArcGIS Online). */
  parcel?: ParcelRecord;
  /** Lot outline in local meters (x east, y north from building center). */
  parcelOutline?: [number, number][];
  /** Verification of the typed house number against building record, parcel, and street photos. */
  addressCheck?: AddressCheck;
  /** USGS 3DEP LiDAR point-cloud measurements when captured. */
  lidar?: LidarSummary;
  /** Elevation source description ("USGS 3DEP lidar-derived bare earth, 1 m" or coarse fallback). */
  terrainSource?: string;
  /** The Landscape Logics design written into the capture folder ("<address>.gwnative"). */
  designFile?: string;
  /** The app and build that made this capture. */
  generator?: CaptureGenerator;
  /** Capture health, 0–100, from capture-log.json (captureLog.ts). */
  captureHealth?: number;
  /** What this capture is missing that changes how the images should be read, for context.md. */
  captureGaps?: string[];
}

export function bearingDeg(a: Vec2, b: Vec2): number {
  let d = (Math.atan2(b.x - a.x, b.y - a.y) * 180) / Math.PI;
  if (d < 0) d += 360;
  return d;
}

export function compass(deg: number): string {
  const names = ['north', 'northeast', 'east', 'southeast', 'south', 'southwest', 'west', 'northwest'];
  const d = ((deg % 360) + 360) % 360;
  return names[Math.floor((d + 22.5) / 45) % 8];
}

/**
 * Text from outside (a server's error page, an exception message) made safe for one line of
 * context.md: whitespace and line breaks collapsed, Markdown headings, quotes, rules and fences
 * dropped, HTML tags removed, and cut at `max` characters. A raw error page once put a "## What to
 * do" heading into the middle of the notes.
 */
// Real HTML tags only, so our own placeholders like "<file name>" or "<ID>" survive.
const HTML_TAG =
  /<\/?(?:!doctype|html|head|body|title|meta|link|style|script|p|div|span|br|hr|h[1-6]|a|b|i|u|em|strong|pre|code|ul|ol|li|table|thead|tbody|tr|td|th|center|font|img|ins|small|address|form|input|button|label|section|header|footer|main|nav|article)\b[^<>]*>/gi;

export function inlineText(text: string, max = Infinity): string {
  let s = String(text)
    .replace(/<(style|script)\b[^>]*>[\s\S]*?<\/\1\s*>/gi, ' ')
    .replace(HTML_TAG, ' ')
    .replace(/```+/g, ' ')
    .replace(/(^|\n)\s*(#{1,6}|>+|[-*_]{3,})\s*/g, '$1')
    .replace(/\s+/g, ' ')
    .replace(/(^|\s)#{1,6}(?=\s)/g, '$1')
    .replace(/\s+/g, ' ')
    .trim();
  if (s.length > max) {
    // Cut between words, so a URL or a word is never left half there; one long word is cut anyway.
    let cut = s.slice(0, Math.max(0, max - 1));
    const space = cut.lastIndexOf(' ');
    if (s[cut.length] !== ' ' && space > 0) cut = cut.slice(0, space);
    s = `${cut.replace(/[\s,;:(]+$/, '')}…`;
  }
  return s;
}

/** An error's message for a capture note: one line, at most `max` characters. */
export function errorText(e: unknown, max = 240): string {
  return inlineText(e instanceof Error ? e.message : String(e), max);
}

/**
 * A contact sheet's description, counting what is on it by kind ("6 wide shots, 12 close-ups, 9 `_ruler`
 * overlays and 3 tree photos"), so the count matches what a reader sees. A plain "all 30 images" read as
 * a mistake when the reader counted only the street photos.
 */
export function contactSheetDescription(title: string, images: Pick<CapturedImage, 'file' | 'kind' | 'source'>[]): string {
  const groups: Array<[string, string, (im: Pick<CapturedImage, 'file' | 'kind' | 'source'>) => boolean]> = [
    ['field photo', 'field photos', (im) => im.source === FIELD_SOURCE],
    ['`_ruler` overlay', '`_ruler` overlays', (im) => im.file.endsWith('_ruler.jpg')],
    ['tree photo', 'tree photos', (im) => im.file.includes('/trees/')],
    ['house-number photo', 'house-number photos', (im) => im.file.includes('/numbers/')],
    ['close-up', 'close-ups', (im) => im.file.includes('/closeups/')],
    ['wide street shot', 'wide street shots', (im) => im.kind === 'street'],
    ['map', 'maps', (im) => im.kind === 'map'],
    ['aerial', 'aerials', (im) => im.kind === 'aerial'],
    ['3D view', '3D views', (im) => im.kind === 'orbit'],
  ];
  const counts = new Map<number, number>();
  let other = 0;
  for (const im of images) {
    const g = groups.findIndex(([, , test]) => test(im));
    if (g < 0) other++;
    else counts.set(g, (counts.get(g) ?? 0) + 1);
  }
  const parts = groups.flatMap(([one, many], g) => {
    const n = counts.get(g);
    return n ? [`${n} ${n === 1 ? one : many}`] : [];
  });
  if (other) parts.push(`${other} other${other === 1 ? '' : 's'}`);
  const list = parts.length > 1 ? `${parts.slice(0, -1).join(', ')} and ${parts.at(-1)}` : (parts[0] ?? '');
  const n = images.length;
  return `${title}: ${n} image${n === 1 ? '' : 's'} on one page${parts.length > 1 ? ` (${list})` : ''}, labeled with their file names`;
}

/** Meters of wall per floor when no height is measured, and the floor's height above the ground. */
export const STORY_HEIGHT_M = 2.75;
export const FLOOR_ABOVE_GROUND_M = 0.3;

/** Stories on record: the county parcel first, then OpenStreetMap's building:levels. */
export function recordedStories(r: Pick<PropertyReport, 'parcel' | 'buildingTags'>): number | undefined {
  if (r.parcel?.stories != null && r.parcel.stories > 0) return r.parcel.stories;
  const osm = Number(r.buildingTags?.['building:levels']);
  return Number.isFinite(osm) && osm > 0 ? osm : undefined;
}

/**
 * The eave height above the ground that the capture uses everywhere: the design's wall height (plus
 * the floor), the `_ruler` overlays' eave line and the House section of context.md. Lidar's eave when
 * measured, else stories on record × 2.75 m plus the floor, else two stories.
 */
export function eaveEstimate(r: Pick<PropertyReport, 'lidar' | 'parcel' | 'buildingTags'>): {
  m: number;
  from: 'lidar' | 'stories' | 'default';
  stories?: number;
} {
  const lidar = r.lidar?.building?.eaveM;
  if (lidar != null && lidar > 2) return { m: lidar, from: 'lidar' };
  const stories = recordedStories(r);
  if (stories !== undefined) return { m: stories * STORY_HEIGHT_M + FLOOR_ABOVE_GROUND_M, from: 'stories', stories };
  return { m: 2 * STORY_HEIGHT_M + FLOOR_ABOVE_GROUND_M, from: 'default', stories: 2 };
}

/**
 * Which way the street lies from the house: OpenStreetMap's nearest named street, or, when that
 * lookup failed, the average direction of the Street View cameras (they stand on the street).
 */
export function streetBearing(r: Pick<PropertyReport, 'street'> & Partial<Pick<PropertyReport, 'images'>>): { deg: number; from: 'map' | 'cameras' } | undefined {
  if (r.street) return { deg: r.street.bearingDeg, from: 'map' };
  const cams = (r.images ?? [])
    .filter((im) => im.kind === 'street' && im.source !== FIELD_SOURCE && im.camera)
    .map((im) => im.camera as [number, number, number])
    .filter(([x, y]) => Math.hypot(x, y) > 3);
  if (!cams.length) return undefined;
  let sx = 0;
  let sy = 0;
  for (const [x, y] of cams) {
    const d = Math.hypot(x, y);
    sx += x / d;
    sy += y / d;
  }
  // Cameras all around the house (a corner lot, a cul-de-sac) don't point at one street.
  if (Math.hypot(sx, sy) / cams.length < 0.5) return undefined;
  return { deg: bearingDeg({ x: 0, y: 0 }, { x: sx, y: sy }), from: 'cameras' };
}

/**
 * Describes where a point (x east, y north in meters) sits relative to the house
 * (front yard, back yard, left/right side yard as seen from the street, or against the house).
 */
export function yardDescription(
  report: Pick<PropertyReport, 'footprint' | 'street'> & Partial<Pick<PropertyReport, 'images'>>,
  x: number,
  y: number,
): string {
  const d = Math.hypot(x, y);
  const dir = compass(bearingDeg({ x: 0, y: 0 }, { x, y }));
  const fp = report.footprint;
  if (!fp || fp.length <= 2) return `${d.toFixed(0)} m ${dir} of the house`;
  const b = ((streetBearing(report)?.deg ?? 180) * Math.PI) / 180;
  const sx = Math.sin(b);
  const sy = Math.cos(b);
  const tx = sy;
  const ty = -sx;
  const ps = fp.map((p) => p[0] * sx + p[1] * sy);
  const pt = fp.map((p) => p[0] * tx + p[1] * ty);
  const along = x * sx + y * sy;
  const across = x * tx + y * ty;
  let zone: string;
  if (along > Math.max(...ps) + 0.5) zone = 'front yard';
  else if (along < Math.min(...ps) - 0.5) zone = 'back yard';
  else if (across > Math.max(...pt)) zone = 'left side yard';
  else if (across < Math.min(...pt)) zone = 'right side yard';
  else zone = 'against the house';
  return `${zone}, ${d.toFixed(0)} m ${dir} of the house center`;
}

export const SURVEY_PROMPT_FILE = 'prompt-1-survey.txt';
export const BUILD_PROMPT_FILE = 'prompt-2-build.txt';

/** The source of photos taken at the property with Landscape Logics Field. They outrank every map source. */
export const FIELD_SOURCE = 'Landscape Logics Field';

function captureSurveyYear(survey: string): number | undefined {
  const years = (survey.match(/(?:19|20)\d{2}/g) ?? []).map(Number).filter((y) => y >= 1995 && y <= 2100);
  return years.length ? Math.max(...years) : undefined;
}

function hasPlantIDs(report: PropertyReport): boolean {
  return Boolean(report.lidar && (report.lidar.trees.length || report.lidar.shrubs?.length));
}

/** What a capture collected that changes its text: each source adds its part only when its images are there. */
export function captureSources(report: PropertyReport) {
  const im = report.images;
  return {
    /** Lidar trees and shrubs with T…/S… IDs (placeholders in the design). */
    plantIDs: hasPlantIDs(report),
    /** The numbered plant aerial (aerial/plants_numbered.jpg). */
    plantsAerial: im.some((i) => i.file === 'aerial/plants_numbered.jpg'),
    /** Zone boards: each yard zone's gridded aerial beside its best photos. */
    boards: im.some((i) => i.kind === 'board'),
    /** Street View photos aimed at each tree (street-level/trees/<ID>_*.jpg). */
    treePhotos: im.some((i) => i.file.includes('/trees/')),
    /** Walls (E numbers) with `_ruler` photos, which start with no openings in the design. */
    ruledWalls: [...new Set(im.flatMap((i) => i.walls ?? []))].sort((a, b) => a - b),
    /** Photos taken on site with Landscape Logics Field. */
    field: im.some((i) => i.source === FIELD_SOURCE),
    /** Street-level photos from a map source (Street View, Look Around). */
    street: im.some((i) => i.kind === 'street' && i.source !== FIELD_SOURCE),
    /** Google Photorealistic 3D views (3d-orbit/orbit_*). */
    google3d: im.some((i) => i.kind === 'orbit' && i.source.startsWith('Google')),
    /** Apple Flyover 3D views (Mac). */
    flyover: im.some((i) => i.kind === 'orbit' && i.source.startsWith('Apple')),
  };
}

export interface CaptureWall {
  index: number;
  start: Vec2;
  end: Vec2;
  length: number;
  facesDeg: number;
  /** front, back or side, as seen from the street. */
  side?: string;
}

/** The house's walls, numbered like the design's house edges (the footprint, counter-clockwise). */
export function captureWalls(report: Pick<PropertyReport, 'footprint' | 'street'> & Partial<Pick<PropertyReport, 'images'>>): CaptureWall[] {
  const fp = report.footprint;
  if (!fp || fp.length < 3) return [];
  const pts = ensureCCWPath(fp.map(([x, y]) => ({ x, y })));
  const sb = streetBearing(report);
  const b = sb ? (sb.deg * Math.PI) / 180 : undefined;
  const walls: CaptureWall[] = [];
  pts.forEach((a, i) => {
    const e = pts[(i + 1) % pts.length];
    const length = Math.hypot(e.x - a.x, e.y - a.y);
    if (length <= 0.05) return;
    const n = { x: (e.y - a.y) / length, y: -(e.x - a.x) / length };
    let side: string | undefined;
    if (b !== undefined) {
      const d = n.x * Math.sin(b) + n.y * Math.cos(b);
      side = d > 0.45 ? 'front' : d < -0.45 ? 'back' : 'side';
    }
    walls.push({ index: i, start: { x: a.x, y: a.y }, end: { x: e.x, y: e.y }, length, facesDeg: bearingDeg({ x: 0, y: 0 }, n), side });
  });
  return walls;
}

/**
 * Message 1: Claude reads the photos and writes down the landscape, the yard and the house without
 * touching the design, so the person can check it before anything is built.
 */
export function surveyCapturePrompt(report: PropertyReport): string {
  const has = captureSources(report);
  const year = report.lidar ? captureSurveyYear(report.lidar.survey) : undefined;
  const p: string[] = [];
  if (report.addressCheck?.verdict === 'mismatch') {
    p.push(`First: the address check found a mismatch (${report.addressCheck.summary}). Tell me whether the photos show the right house before anything else.`);
    p.push('');
  }
  p.push(
    "Survey this property for a Landscape Logics design. Don't change the design yet: from the attached photos and the property context (context.md), write the survey below. Priority: the landscape first, then the yard, then the house. Mark anything you're guessing.",
  );
  // Named as the photos' sources: Street View, Look Around, Google 3D, Apple Flyover.
  const seenNames = [
    report.images.some((i) => i.kind === 'street' && i.source.includes('Street View')) ? 'Street View' : '',
    report.images.some((i) => i.kind === 'street' && i.source.includes('Look Around')) ? 'Look Around' : '',
    has.google3d ? 'Google 3D' : '',
    has.flyover ? 'Apple Flyover' : '',
  ].filter(Boolean);
  const seen = seenNames.length > 1 ? `${seenNames.slice(0, -1).join(', ')} and ${seenNames.at(-1)}` : seenNames[0];
  const trust = [
    has.field ? 'Field photos taken on site outrank everything else.' : '',
    seen ? `Trust the ${seen} photos for what is there.` : '',
    `Use the aerial, lidar${year ? ` (flown ${year}; plants may have changed since)` : ''} and records for positions and sizes.`,
  ].filter(Boolean);
  p.push(trust.join(' '));
  p.push('');
  const plantPhotos = [
    has.treePhotos ? '`street-level/trees/<ID>_*.jpg`' : '',
    has.boards ? 'the zone boards' : '',
    has.plantsAerial ? '`aerial/plants_numbered.jpg`' : '',
    has.street || has.field ? 'the street-level photos' : '',
  ].filter(Boolean);
  p.push(
    '1. Plants. ' +
      (has.plantIDs
        ? `A table of every tree (T1…) and shrub patch (S1…) in the Landscape section: ID, species (common and botanical name), confidence (high when a photo shows leaves or bark clearly, low when only the aerial does) and what you saw: leaves, needles, bark, form, flowers or fruit.${plantPhotos.length ? ` Use ${plantPhotos.join(', ')}.` : ''}`
        : 'A table of every tree and shrub you can see: species (common and botanical name), confidence (high, medium, low), what you saw, x, y and rough height.') +
      ' Then list plants lidar missed (perennials, groundcovers, small shrubs) with species and x, y.',
  );
  p.push(
    `2. Yard. Each bed, lawn, driveway, walk, patio, fence and garden wall: kind, outline corners as x, y in meters (${has.boards ? "read them off the zone boards' 1 m grid" : 'measure them on the aerial; it has a scale bar'})${has.google3d ? ', using the Google 3D views (`3d-orbit/orbit_yard_*`) for the back and side yards' : ''}, material, edging, and what grows in each bed. Start with the street (its edge, any cul-de-sac or curve) and the driveway from the garage to the street: trace both on the aerial, and check them against the photos that show them.`,
  );
  const ruled = has.ruledWalls;
  p.push(
    '3. House. First its massing: each part (main block, wings, garage, porch) with its x, y extent, stories, wall height, roof style and pitch, which way the ridge runs, and whether it sits forward of or behind the others. Then the openings. ' +
      (ruled.length
        ? `For walls ${ruled.map((w) => `E${w}`).join(', ')}, from their \`_ruler\` photos: every window, door and garage door with kind, offset read off the meter ticks from the wall's start corner, width, height and sill above the floor.`
        : "For each wall the photos show (E numbers from the House section): every window, door and garage door with kind, offset from the wall's start corner, width, height and sill above the floor.") +
      ' Then the siding, trim and roof: materials and colors.',
  );
  p.push('4. Gaps. What no photo shows, and anything in context.md the photos contradict.');
  p.push("5. Limits. Anything the Landscape Logics tools can't show as it is (two roof heights, a garage set forward, a porch), and how you'll model it, for example as separate house objects.");
  p.push('');
  // Answers to what Claude asked before starting on a real capture, so it doesn't have to ask.
  const photoRule = [
    'Use every photo you can see: the attached ones, and every other image in the capture folder if you can open it. Before the survey, list each image file you looked at with one line on what it shows, and name any you couldn\'t open; skipping one is a failure.',
    ruled.length
      ? "Read offsets and sizes only from the `_ruler` photos' meter ticks; use the other close-ups and the wide shots to tell what each opening is and to count them."
      : '',
    ruled.length ? 'Walls with no `_ruler` photo keep their estimated windows, so only note what the photos show of them.' : '',
  ].filter(Boolean);
  p.push(photoRule.join(' '));
  p.push(
    "Work only on this property; ignore any other capture you've seen. Landscape Logics doesn't need to be connected for the survey. Stop when the survey is written: don't call any Landscape Logics tool that changes the design until I've corrected it and sent the build message.",
  );
  return p.join('\n');
}

/** Message 2: build the surveyed property in the open Landscape Logics design through Landscape Logics' MCP tools. */
export function buildCapturePrompt(report: PropertyReport): string {
  const has = captureSources(report);
  const design = report.designFile ? `\`${report.designFile}\`` : "the capture's Landscape Logics design";
  const field = has.field;
  const p: string[] = [];
  p.push(
    'Now build it with the Landscape Logics tools, from your survey and my corrections. Give every length and position with a unit, like "4.2m" (the design may be in feet); positions are x east, y north, in meters from the house center.',
  );
  const measured = [
    has.boards ? "the zone boards' grid" : '',
    'the aerial',
    has.ruledWalls.length ? 'the `_ruler` ticks' : '',
    has.plantIDs ? 'lidar' : '',
  ].filter(Boolean);
  p.push(
    `Place things only from measurements (${measured.join(', ')}). Anything you'd have to guess goes on the guess list at the end, not silently into the design.`,
  );
  p.push('');
  p.push(
    `0. Call \`get_design\`. It should be ${design}, which already has the terrain, the aerial photo, the lot lines, the house from its outline with estimated windows${has.plantIDs ? ' and each measured tree and shrub as a placeholder named after its ID ("T1 (species to confirm)")' : ''}. If a different design is open, stop and ask me to open that file in Landscape Logics and connect Claude.`,
  );
  p.push(
    '1. Street, driveway and house massing. `add_object` the street and any cul-de-sac (hardscape, kind driveway, asphalt) and the driveway as surveyed. If the house has more than one part (a lower wing, a garage, a porch), `delete_objects` the single estimated house and make each part its own house object with its own wall height, floor height and roof, matching the surveyed massing. Render the saved views that show the front and fix these before going on: everything else is placed against them.',
  );
  p.push(
    '2. Plants. ' +
      (has.plantIDs
        ? 'For each surveyed plant, `delete_objects` its placeholder, `place_plants` the species (its catalog id from `search_catalog`) at the same x, y with scale = measured height ÷ the species\' mature height, and `update_object` its name to "<ID> <common name> (<confidence>)". Then place the plants lidar missed.'
        : (field ? 'Trees marked on the field visit are already placed as placeholders: `delete_objects` each and place its species at the same point. ' : '') +
          '`place_plants` each surveyed plant at its x, y with a scale that matches its size.'),
  );
  p.push(
    `3. Yard. ${field ? 'The field zones are already in the design; fix them to match the survey. ' : ''}\`add_object\` type hardscape for each surveyed area, kind bed, lawn, driveway, walkway, patio or gravel, with a matching material; fences and garden walls with type fence or wall.`,
  );
  const opening = '(house id, `edge` = the E number, offset, width, height, sill, kind: window, picture, door, french, slider or garage)';
  const ruled = has.ruledWalls;
  p.push(
    '4. Openings. ' +
      (ruled.length
        ? `Walls ${ruled.map((w) => `E${w}`).join(', ')} start with no windows or doors. \`add_opening\` each surveyed opening ${opening}. The other walls keep their estimated windows. If step 1 split the house, put each opening on the part that has that wall (\`get_design\` lists each part's corners, so find the edge there) and give walls no photo shows windows in the style of the others.`
        : `Clear the estimated windows with \`update_object\` on the house and \`properties: {"openings": []}\`, then \`add_opening\` each surveyed window, door and garage door ${opening}. Give walls no photo shows windows in the style of the others.`) +
      ' Set the siding and roof materials with `update_object`.',
  );
  p.push(
    `5. Check. \`render_3d\` every saved view named "${field ? 'Field photo · …' : 'Photo: …'}" and compare it with the photo of the same name, and \`render_plan\` against the aerial. For each, list every difference with where it is in both images. Move anything off by more than about 1 m (plants first, then beds and hardscape, then the house) and render again; don't go on while a big difference remains.`,
  );
  p.push('6. `save_project` only when the check is clean, then list everything that is still a guess.');
  return p.join('\n');
}

/** The capture's day where it was taken (the machine's time zone), like 2026-12-11. */
function localDate(iso: string): string {
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return iso.slice(0, 10);
  const two = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())}`;
}

const quote = (text: string) => text.split('\n').map((l) => (l ? `> ${l}` : '>'));

/**
 * context.md: only what helps the assistant build the model, landscape first. Everything else the
 * capture found, including each photo's camera, stays in metadata.json.
 */
/** One on-site photo for context.md: file, when, where from (meters from the house center), facing and the crew's note. */
export function onsitePhotoLine(report: Pick<PropertyReport, 'lat' | 'lon'>, im: CapturedImage): string {
  const parts: string[] = [];
  if (im.takenAt) {
    const d = new Date(im.takenAt);
    if (!Number.isNaN(d.getTime())) parts.push(`taken ${d.toISOString().slice(0, 16).replace('T', ' ')} UTC`);
  }
  if (im.gps) {
    const [lat, lon] = im.gps;
    const x = (lon - report.lon) * 111320 * Math.cos((report.lat * Math.PI) / 180);
    const y = (lat - report.lat) * 111320;
    const acc = im.gpsAccuracyM != null ? ` ±${Math.round(im.gpsAccuracyM)} m` : '';
    parts.push(`from (${x.toFixed(1)}, ${y.toFixed(1)}) m${acc}, ${lat.toFixed(6)}, ${lon.toFixed(6)}`);
  } else {
    parts.push('no GPS fix');
  }
  if (im.headingDeg != null) parts.push(`facing ${Math.round(((im.headingDeg % 360) + 360) % 360)}° ${compass(im.headingDeg)}`);
  if (im.lookDownDeg != null && Math.abs(im.lookDownDeg) >= 5) parts.push(im.lookDownDeg > 0 ? `tilted ${Math.round(im.lookDownDeg)}° down` : `tilted ${Math.round(-im.lookDownDeg)}° up`);
  const note = im.note ? `: "${inlineText(im.note, 280)}"` : '';
  return `\`${im.file}\`, ${parts.join(', ')}${note}`;
}

export function renderContextMarkdown(report: PropertyReport): string {
  const f = (v: number, digits = 1) => v.toFixed(digits);
  const md: string[] = [];
  md.push(`# Property context: ${report.address}`);
  md.push('');
  // Which build made this capture, first, so captures from different versions are never mixed up.
  md.push(`Made with ${generatorLabel(report.generator)}.`);
  md.push('');
  const check = report.addressCheck;
  if (check && check.verdict !== 'confirmed') {
    md.push('## Address check');
    md.push('');
    md.push(
      check.verdict === 'mismatch'
        ? `**Warning: this may not be ${report.address}.** ${check.summary} Check the street-level photos before modeling, and recapture with the right address or pick the house on the map.`
        : `**Not verified.** ${check.summary}`,
    );
    md.push('');
  }

  const design = report.designFile ? `\`${report.designFile}\`` : "the capture's Landscape Logics design";
  md.push('## Prompt: build this property in Landscape Logics');
  md.push('');
  md.push(`Open ${design} in Landscape Logics and connect Claude (Assistants). Then, in one Claude chat:`);
  md.push('');
  md.push(
    `1. Attach this file and the images under "Images to attach", and paste the survey message (\`${SURVEY_PROMPT_FILE}\` holds it as plain text). Claude reads the photos and writes down what is there, without changing the design.`,
  );
  md.push(
    `2. Check the survey and correct anything wrong in a reply. Then paste the build message (\`${BUILD_PROMPT_FILE}\`): Claude builds the design from the survey with the Landscape Logics tools.`,
  );
  md.push('');
  md.push('### Message 1: survey');
  md.push('');
  md.push(...quote(surveyCapturePrompt(report)));
  md.push('');
  md.push('### Message 2: build');
  md.push('');
  md.push(...quote(buildCapturePrompt(report)));
  md.push('');

  md.push('## About this capture');
  md.push('');
  // Always said, so the reader can check the geocoder found the right place even when the address was picked from its list.
  md.push(`Matched as: ${report.resolvedAddress} (${report.lat.toFixed(6)}, ${report.lon.toFixed(6)}).`);
  md.push('');
  md.push(
    `Captured by Landscape Logics on ${localDate(report.createdAt)} from public map sources, for building this property as it is today in Landscape Logics through its MCP tools. Positions are meters from the center of the house at ground level: x = east, y = north, z = up, the design's own coordinates (give them with an \`m\` unit, like "4.2m", since the design may be in feet). Everything else the capture found, including each photo's camera, is in \`metadata.json\`.`,
  );
  md.push('');

  const keys = startImages(report);
  if (keys.length) {
    md.push('## Images to attach');
    md.push('');
    md.push('In this order: the landscape first, then the yard, then the house.');
    md.push('');
    for (const im of keys) md.push(`- \`${im.file}\`: ${im.description}`);
    md.push('');
  }

  const onsite = report.images.filter((im) => im.onsite);
  if (onsite.length) {
    md.push('## On-site photos');
    md.push('');
    md.push(
      `${onsite.length} photo${onsite.length === 1 ? ' was' : 's were'} taken at the property with Landscape Logics Field. They show the landscape as it is today, so trust them over the map sources where they disagree, and name plants from them. Each has the phone's GPS position, the way the camera faced (compass heading, from the phone's sensors) and the time; positions are meters from the house center when the GPS fix is there.`,
    );
    md.push('');
    for (const im of onsite) md.push(`- ${onsitePhotoLine(report, im)}`);
    md.push('');
  }

  // Landscape
  const has = captureSources(report);
  const l = report.lidar;
  const osmTrees = report.features.filter((ft) => ft.kind.startsWith('tree'));
  if (l || osmTrees.length) {
    md.push('## Landscape');
    md.push('');
    if (l) {
      md.push(
        `Lidar (USGS 3DEP, survey ${l.survey}) measured where each plant is, how tall and how wide; it can't tell species, and plants may have grown or gone since. Every tree has an ID (T1…) and every shrub patch one (S1…)${drawnOn(has)}; the design holds each one as a placeholder named "T1 (species to confirm)".`,
      );
      for (const n of l.notes ?? []) {
        md.push('');
        md.push(n);
      }
      md.push('');
      // Already in ID order (on the lot, then nearest); older captures without IDs sort by distance.
      const lotTrees = l.trees
        .filter((t) => t.onLot ?? Math.hypot(t.x, t.y) < 30)
        .sort((a, b) => (a.id && b.id ? 0 : Math.hypot(a.x, a.y) - Math.hypot(b.x, b.y)));
      if (lotTrees.length) {
        md.push(`Trees ${l.trees[0]?.onLot !== undefined ? 'on the lot' : 'within 30 m'}:`);
        md.push('');
        // Tree photos (Mac, with Street View) get a column naming each tree's photos.
        const photosOf = (id?: string) => report.images.filter((im) => id && im.plantID === id).map((im) => `\`${im.file}\``);
        md.push(`| ID | Where | x, y | Height | Crown spread |${has.treePhotos ? ' Photos |' : ''}`);
        md.push(`|---|---|---|---|---|${has.treePhotos ? '---|' : ''}`);
        for (const t of lotTrees.slice(0, 30)) {
          const photos = has.treePhotos ? ` ${photosOf(t.id).join(', ') || 'aerial only'} |` : '';
          md.push(`| ${t.id ?? ''} | ${yardDescription(report, t.x, t.y)} | (${f(t.x)}, ${f(t.y)}) | ${f(t.heightM)} m | ${f(t.crownRadiusM * 2)} m |${photos}`);
        }
        md.push('');
      }
      if (l.shrubs?.length) {
        md.push("Shrubs, hedges and bed plantings 0.5–3 m tall (lidar can't tell these from fences or parked cars, so check the photos):");
        md.push('');
        md.push('| ID | Where | x, y | Height | Size |');
        md.push('|---|---|---|---|---|');
        for (const sh of l.shrubs.slice(0, 25)) {
          md.push(
            `| ${sh.id ?? ''} | ${yardDescription(report, sh.x, sh.y)} | (${f(sh.x)}, ${f(sh.y)}) | ${f(sh.heightM)} m | ${f(sh.areaM2, 0)} m², ${f(sh.lengthM)} m long |`,
          );
        }
        md.push('');
      }
    } else {
      md.push(`Trees mapped in OpenStreetMap: ${osmTrees.slice(0, 10).map((t) => `${t.kind}, ${f(t.distanceM, 0)} m ${compass(t.bearingDeg)}`).join('; ')}.`);
      md.push('');
    }
  }

  // Yard
  md.push('## Yard');
  md.push('');
  if (report.street) {
    md.push(
      `- Street: ${report.street.name ?? 'unnamed'}, ${f(report.street.distanceM, 0)} m to the ${compass(report.street.bearingDeg)}. The front of the house most likely faces ${compass(report.street.bearingDeg)}; confirm with the street-level photos.`,
    );
  } else {
    const sb = streetBearing(report);
    if (sb) {
      md.push(
        `- Street: not mapped, but the Street View cameras stand to the ${compass(sb.deg)}, so the front of the house most likely faces ${compass(sb.deg)}; confirm with the street-level photos.`,
      );
    }
  }
  if (report.slope) {
    const s = report.slope;
    md.push(
      s.downhillBearingDeg !== undefined
        ? `- Terrain: about ${f(s.gradePercent)} % grade falling toward the ${compass(s.downhillBearingDeg)}, ${f(s.rangeM)} m of relief (already in the design${report.terrainSource && /coarse|terrarium/i.test(report.terrainSource) ? '; coarse data, so approximate' : ''}).`
        : `- Terrain: essentially flat, ${f(s.rangeM)} m of relief.`,
    );
  }
  const p = report.parcel;
  if (p?.acres !== undefined) md.push(`- Lot: ${f(p.acres, 2)} acres (${f(p.acres * 4046.86, 0)} m²)${p.parcelID ? `, parcel ${p.parcelID}` : ''}.`);
  if (report.parcelOutline && report.parcelOutline.length > 2) {
    md.push('- Lot lines (x, y), already in the design:');
    md.push('');
    md.push('```');
    md.push(report.parcelOutline.map(([x, y]) => `(${f(x)}, ${f(y)})`).join(', '));
    md.push('```');
  } else {
    md.push('- No lot lines were found: keep new work well inside the visible yard.');
  }
  md.push('');

  // House
  md.push('## House');
  md.push('');
  const facts: string[] = [];
  if (report.stats) {
    const s = report.stats;
    facts.push(
      `Footprint: ${f(s.areaM2, 0)} m², ${f(s.lengthM)} m × ${f(s.widthM)} m, long side running ${compass(s.longAxisBearingDeg)}–${compass(s.longAxisBearingDeg + 180)} (traced from aerial imagery; usually within about a meter)`,
    );
  } else {
    facts.push(
      report.osmLookupError && !report.buildingRecord
        ? 'No building outline: the OpenStreetMap lookup failed, so estimate the size from the aerial (it has a scale bar)'
        : 'No building outline was found: estimate the size from the aerial (it has a scale bar)',
    );
  }
  const tags = report.buildingTags;
  const rawLevels = tags['building:levels'] ? parseFloat(tags['building:levels']) : NaN;
  const levels = Number.isFinite(rawLevels) ? rawLevels : p?.stories;
  const rawHeight = tags['height'] ? parseFloat(tags['height']) : NaN;
  const bld = l?.building;
  // The same eave height the design's walls and the `_ruler` overlays use.
  const eave = eaveEstimate(report);
  const used = `the design${has.ruledWalls.length ? ' and the `_ruler` photos' : ''} put${has.ruledWalls.length ? '' : 's'} the eaves at ${f(eave.m)} m`;
  const perFloor = `${f(STORY_HEIGHT_M, 2)} m per floor plus the ${f(FLOOR_ABOVE_GROUND_M)} m floor`;
  if (bld && eave.from === 'lidar') facts.push(`Height (lidar): roof ridge ${f(bld.ridgeM)} m, eaves about ${f(eave.m)} m above the ground`);
  else if (bld) facts.push(`Height (lidar): roof ridge ${f(bld.ridgeM)} m above the ground; the eaves weren't measured, so ${used} (${eave.stories} stor${eave.stories === 1 ? 'y' : 'ies'}, ${perFloor})`);
  else if (Number.isFinite(rawHeight)) facts.push(`Height (mapped): ${f(rawHeight)} m to the top of the roof; ${used}`);
  else if (eave.from === 'stories') facts.push(`Height: none measured. With ${f(eave.stories ?? 0, 0)} stor${eave.stories === 1 ? 'y' : 'ies'} on record, ${used} (${perFloor}), plus the roof`);
  else facts.push(`Height: none measured and no floor count on record, so ${used} (two floors, ${perFloor}); count the floors in the photos`);
  const record: string[] = [];
  if (levels !== undefined) record.push(`${f(levels, levels === Math.round(levels) ? 0 : 1)} stor${levels === 1 ? 'y' : 'ies'}`);
  if (p?.style) record.push(p.style);
  if (p?.yearBuilt !== undefined) record.push(`built ${p.yearBuilt}`);
  if (p?.exteriorWall) record.push(`${p.exteriorWall} walls`);
  for (const [k, label] of [['roof:shape', 'roof'], ['roof:material', 'roof material'], ['building:material', 'wall material'], ['building:colour', 'wall color']]) {
    if (tags[k]) record.push(`${label} ${tags[k]}`);
  }
  if (record.length) facts.push(`On record: ${record.join(', ')} (records can lag behind renovations; trust the photos)`);
  for (const fact of facts) md.push(`- ${fact}.`);
  if (bld?.roofPlanes.length) {
    md.push('');
    md.push('Roof planes from lidar (opposite planes mark a gable or hip ridge between them; four similar planes facing all sides mean a hip roof):');
    md.push('');
    md.push('| Faces | Pitch | Area |');
    md.push('|---|---|---|');
    for (const rp of bld.roofPlanes) {
      const faces = rp.facesDeg != null ? `${f(rp.facesDeg, 0)}° ${compass(rp.facesDeg)}` : 'flat';
      md.push(`| ${faces} | ${f(rp.pitchDeg, 0)}°${rp.pitch12 != null ? ` (${f(rp.pitch12, 1)}/12)` : ''} | ${f(rp.areaM2, 0)} m² |`);
    }
  }
  md.push('');
  const walls = captureWalls(report);
  if (walls.length) {
    const ruler = has.ruledWalls.length > 0;
    md.push(
      `Walls, numbered as Landscape Logics numbers the house's edges. An opening sits at an **offset**: meters from the wall's start corner to the opening's center.${ruler ? " The `_ruler` photos draw each wall's ground line, eave line and a tick every meter from its start corner." : ''} The floor is about 0.3 m above the ground, and sills are measured from the floor.`,
    );
    md.push('');
    // "Seen as" (front, back, side) needs to know where the street is; without it the column is left out.
    const seen = walls.some((w) => w.side);
    md.push(`| Wall | Start (x, y) | End (x, y) | Length | Faces |${seen ? ' Seen as |' : ''}${ruler ? ' Ruler photos |' : ''}`);
    md.push(`|---|---|---|---|---|${seen ? '---|' : ''}${ruler ? '---|' : ''}`);
    for (const w of walls) {
      const photos = report.images.filter((im) => im.walls?.includes(w.index)).map((im) => `\`${im.file}\``);
      md.push(
        `| E${w.index} | (${f(w.start.x)}, ${f(w.start.y)}) | (${f(w.end.x)}, ${f(w.end.y)}) | ${f(w.length)} m | ${f(w.facesDeg, 0)}° ${compass(w.facesDeg)} |${seen ? ` ${w.side ?? ''} |` : ''}${ruler ? ` ${photos.join(', ') || 'none'} |` : ''}`,
      );
    }
    md.push('');
  }

  if (report.captureGaps?.length) {
    md.push('## What this capture is missing');
    md.push('');
    for (const g of report.captureGaps) md.push(`- ${inlineText(g)}`);
    md.push('');
  }

  // Notes can carry text from servers (error pages), so each is kept to one plain line.
  const notes = report.notes.map((n) => inlineText(n)).filter(Boolean);
  if (report.osmLookupError) notes.push(`The OpenStreetMap lookup failed (${inlineText(report.osmLookupError, 240)}): a missing outline or feature means unknown, not absent.`);
  if (notes.length) {
    md.push('## Notes from the capture');
    md.push('');
    for (const n of notes) md.push(`- ${n}`);
    md.push('');
  }

  md.push('## Sources');
  md.push('');
  md.push(`${report.sources.length ? `${report.sources.join('; ')}. ` : ''}Imagery stays subject to its provider's terms: keep it for your own reference and modeling, and don't republish it.`);
  md.push('');
  return md.join('\n');
}

/** Where the plant IDs are drawn, as a clause for the Landscape section ("" when only context.md has them). */
function drawnOn(has: ReturnType<typeof captureSources>): string {
  const where = [
    has.plantsAerial ? '`aerial/plants_numbered.jpg`' : '',
    has.boards ? 'the zone boards' : '',
    has.treePhotos ? "the tree photos' file names" : '',
  ].filter(Boolean);
  if (!where.length) return '';
  const list = where.length > 1 ? `${where.slice(0, -1).join(', ')} and ${where.at(-1)}` : where[0];
  return `, the same IDs drawn on ${list}`;
}

/**
 * The images to attach, most useful first and at most 19 (a claude.ai message takes 20 files, counting
 * context.md): the numbered plant aerial (or the annotated one), Field photos, the zone boards, the tree
 * photos, the ruled front, then the close-ups, the Google yard views, the aerials, street photos, Apple
 * Flyover views and the contact sheets. Landscape first, then the yard, then the house.
 */
export function startImages(report: PropertyReport): CapturedImage[] {
  const plants = report.images.some((im) => im.file === 'aerial/plants_numbered.jpg');
  const rank = (im: CapturedImage): number | undefined => {
    const file = im.file;
    if (file === 'aerial/plants_numbered.jpg') return 0;
    // Without a numbered aerial, the annotated one leads.
    if (!plants && im.kind === 'aerial' && im.key && file.includes('annotated')) return 0;
    // Photos taken on site outrank every map source.
    if (im.source === FIELD_SOURCE) return 1;
    if (im.kind === 'board') return 2;
    if (file.includes('/trees/') && file.endsWith('_whole.jpg')) return 3;
    if (file.includes('/closeups/') && file.endsWith('_front_ruler.jpg')) return 4;
    if (file.includes('/closeups/') && file.endsWith('_front.jpg') && im.key) return 5;
    if (file.includes('/trees/') && file.endsWith('_crown.jpg')) return 6;
    if (file.includes('/closeups/') && (file.includes('beds') || file.includes('yard') || file.includes('-side'))) return 7;
    if (!im.key) return undefined;
    // The Google yard-from-above views show beds and plant masses, the back yard too.
    if (im.kind === 'orbit') return im.source.startsWith('Google') ? 6 : 9;
    if (im.kind === 'aerial') return 8;
    if (im.kind === 'street') return 10;
    if (im.kind === 'contact-sheet') return 11;
    return 12;
  };
  return report.images
    .map((im, i) => ({ im, i, r: rank(im) }))
    .filter((e): e is { im: CapturedImage; i: number; r: number } => e.r !== undefined)
    .sort((a, b) => a.r - b.r || a.i - b.i)
    .slice(0, 19)
    .map((e) => e.im);
}
