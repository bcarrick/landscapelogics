// The shared capture text (src/gis/captureReport.ts) with what only the Mac collects today: the numbered
// plant aerial, tree photos, `_ruler` close-ups, zone boards and Apple Flyover. These are the Mac's own
// expectations (apps/mac Tests/LandscapeLogicsCoreTests/CaptureRealismTests.swift), since the Mac now renders
// context.md and the capture prompt from this code.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { assignPlantIDs, type LidarSummary } from '../../src/gis/lidar';
import { wallHeight } from '../../src/gis/captureDesign';
import { dataUrlText, googleFailureNote } from '../../src/gis/googleSetup';
import {
  CAPTURE_CHAT_PROMPT,
  captureBuildInstructions,
  capturePrompt,
  contactSheetDescription,
  eaveEstimate,
  inlineText,
  renderContextMarkdown,
  startImages,
  type CapturedImage,
  type PropertyReport,
} from '../../src/gis/captureReport';

function report(images: CapturedImage[]): PropertyReport {
  const lidar = assignPlantIDs({
    survey: 'T',
    tiles: [],
    radiusM: 60,
    pointCount: 1,
    classes: {},
    groundZ: 100,
    terrainRangeM: 2,
    trees: [
      { x: 0, y: 25, heightM: 20, crownRadiusM: 6, onLot: false },
      { x: 8, y: -14, heightM: 12, crownRadiusM: 4, onLot: true },
      { x: -3, y: -12, heightM: 5, crownRadiusM: 2, onLot: true },
    ],
    shrubs: [
      { x: 0, y: 9, areaM2: 4, heightM: 1.5, lengthM: 2 },
      { x: 4, y: -7, areaM2: 3, heightM: 1, lengthM: 2 },
    ],
    files: [],
  } as LidarSummary);
  return {
    address: '1 Test Lane',
    resolvedAddress: '1 Test Lane',
    lat: 43.2,
    lon: -77.5,
    geocodedLat: 43.2,
    geocodedLon: -77.5,
    createdAt: '2027-01-15T08:00:00Z',
    footprint: [[-10, -6], [10, -6], [10, 6], [-10, 6]],
    buildingTags: {},
    nearbyBuildings: 0,
    street: { kind: 'street', name: 'Test Lane', distanceM: 20, bearingDeg: 180 },
    features: [],
    images,
    notes: [],
    sources: [],
    lidar,
  };
}

const img = (file: string, source: string, kind: CapturedImage['kind'], extra: Partial<CapturedImage> = {}): CapturedImage => ({
  file,
  source,
  kind,
  description: file,
  key: false,
  ...extra,
});

test('a Mac capture: tree photos, ruled walls and the numbered aerial lead, landscape first', () => {
  const r = report([
    img('3d-orbit/a.jpg', 'Apple Maps 3D Flyover', 'orbit', { key: true }),
    img('aerial/esri_top_down_annotated.jpg', 'Esri', 'aerial', { key: true }),
    img('street-level/trees/T2_whole.jpg', 'Google Street View', 'street', { plantID: 'T2' }),
    img('street-level/closeups/pano1_front_ruler.jpg', 'Google Street View', 'street', { key: true, walls: [0] }),
    img('aerial/plants_numbered.jpg', 'Landscape Logics', 'aerial', { key: true }),
  ]);
  const md = renderContextMarkdown(r);
  const at = (s: string) => (md.includes(s) ? md.indexOf(s) : Infinity);
  assert.ok(at('## MCP instructions') < at('## How to build this property'));
  assert.ok(at('## How to build this property') < at('## Images to attach'));
  assert.ok(at('## Images to attach') < at('## Landscape'));
  assert.ok(at('## Landscape') < at('## Yard'));
  assert.ok(at('## Yard') < at('## House'));
  assert.match(md, /\| T2 \| front yard/);
  assert.match(md, /\| T2 \| .* \| `street-level\/trees\/T2_whole\.jpg` \|/);
  assert.match(md, /\| T1 \| .* \| aerial only \|/);
  assert.ok(md.includes('the same IDs drawn on `aerial/plants_numbered.jpg` and the tree photos\' file names'));
  assert.ok(md.includes('| E0 | (-10.0, -6.0) | (10.0, -6.0) | 20.0 m | 180° south | front | `street-level/closeups/pano1_front_ruler.jpg` |'));
  assert.ok(md.includes('| E1 |') && /\| E1 \|.*\| none \|/.test(md));
  assert.ok(md.includes("those walls' `_ruler` photos"));
  assert.ok(md.includes('Walls E0 start with no windows or doors'));
  assert.ok(!md.includes('"openings": []'), 'ruled walls keep the other estimates');
  assert.ok(md.includes('`place_plants`') && !/blender/i.test(md));
  const prompt = capturePrompt(r);
  const build = captureBuildInstructions(r);
  assert.equal(prompt, CAPTURE_CHAT_PROMPT);
  assert.ok(build.includes('Build this property in Landscape Logics now') && build.includes('Landscape Logics tools') && build.includes('`place_plants`'));
  assert.ok(build.includes('using `street-level/trees/<ID>_*.jpg`, `aerial/plants_numbered.jpg`, the street-level photos'));
  assert.ok(build.includes('Trust the Street View and Apple Flyover photos'));
  assert.ok(!prompt.includes("Don't change the design yet") && !/claude/i.test(prompt + md + build));
  assert.ok(!md.includes('## Image index') && !md.includes('Google Earth'));
  const start = startImages(r).map((im) => im.file);
  assert.deepEqual(start.slice(0, 3), ['aerial/plants_numbered.jpg', 'street-level/trees/T2_whole.jpg', 'street-level/closeups/pano1_front_ruler.jpg']);
  assert.ok(start.includes('3d-orbit/a.jpg'));
});

test('zone boards lead and the prompt reads positions off their grid', () => {
  const r = report([
    img('boards/zone_front.jpg', 'Landscape Logics', 'board', { description: 'front', key: true }),
    img('3d-orbit/a.jpg', 'Apple', 'orbit', { key: true }),
  ]);
  assert.equal(startImages(r)[0].file, 'boards/zone_front.jpg');
  assert.ok(renderContextMarkdown(r).includes('- `boards/zone_front.jpg`: front'));
  assert.ok(captureBuildInstructions(r).includes("zone boards' 1 m grid"));
});

test('without Mac extras the text is Studio\'s: no photo columns, estimated windows cleared', () => {
  const r = report([img('aerial/esri_top_down_annotated.jpg', 'Esri', 'aerial', { key: true })]);
  const md = renderContextMarkdown(r);
  assert.ok(md.includes('| ID | Where | x, y | Height | Crown spread |\n'));
  assert.ok(md.includes('| Wall | Start (x, y) | End (x, y) | Length | Faces | Seen as |\n'));
  assert.ok(!md.includes('_ruler'));
  assert.ok(captureBuildInstructions(r).includes('"openings": []'));
  assert.ok(md.includes('Every tree has an ID (T1…) and every shrub patch one (S1…); the design holds'));
  assert.equal(startImages(r)[0].file, 'aerial/esri_top_down_annotated.jpg');
});

test('the capture date is the local day', () => {
  const r = report([]);
  const d = new Date(r.createdAt);
  const day = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
  assert.ok(renderContextMarkdown(r).includes(`Captured by Landscape Logics on ${day} `));
});

test('context.md opens with the MCP instructions, then the build that made it', () => {
  const r = { ...report([]), generator: { app: 'Landscape Logics for Mac', version: '0.1', build: '272', commit: 'c02b278', builtAt: '2026-12-11T14:00:00Z' } };
  const md = renderContextMarkdown(r);
  const lines = md.split('\n');
  assert.equal(lines.find((l) => l.startsWith('## ')), '## MCP instructions');
  assert.ok(md.includes('Open the captured property project'));
  assert.ok(md.includes('connect through the Landscape Logics MCP for your client'));
  assert.ok(md.includes('call `get_design` and verify the project'));
  assert.ok(md.includes('If that fails, stop immediately and report the exact error'));
  assert.ok(md.includes('Never edit the project JSON (or `.gwnative`) directly'));
  assert.ok(md.includes('save through MCP in one run'));
  assert.ok(md.includes('Pause only if the user explicitly requests a survey review'));
  assert.ok(md.includes('Made with Landscape Logics for Mac 0.1, build 272, commit c02b278, built 2026-12-11.'));
  assert.ok(md.indexOf('## MCP instructions') < md.indexOf('Made with Landscape Logics for Mac'));
  assert.ok(md.indexOf('## How to build this property') < md.indexOf('## About this capture'));
  assert.ok(renderContextMarkdown(report([])).includes('Made with an unstamped development build of Landscape Logics.'));
  assert.ok(!/blender/i.test(md));
  assert.ok(!/claude prompt/i.test(md));
});

// From a Windows 0.3.0 capture (480 Aria Lane): an Overpass error page's "## What to do" heading landed
// in the notes, the House section and the `_ruler` overlays disagreed on the eave height (6.0 vs 5.8 m),
// "Seen as" was empty when OpenStreetMap had no street, and Google setup failures had no clear fix.
test('server error text stays on one line of the notes', () => {
  const r = report([]);
  r.notes = ['OpenStreetMap feature lookup failed (HTTP 504: Gateway timeout\n\n## What to do\n\n- try again later).'];
  r.osmLookupError = 'no server answered\n# Error\n> busy';
  const md = renderContextMarkdown(r);
  assert.ok(!/^#+ What to do/m.test(md));
  assert.ok(!/^#+ Error/m.test(md));
  assert.ok(md.includes('- OpenStreetMap feature lookup failed (HTTP 504: Gateway timeout What to do - try again later).'));
  assert.ok(md.includes('The OpenStreetMap lookup failed (no server answered Error busy)'));
  assert.equal(inlineText('a'.repeat(50), 10), `${'a'.repeat(9)}…`);
});

test('the House section, the design and the ruler overlays use one eave height', () => {
  const r = report([img('street-level/closeups/pano1_front_ruler.jpg', 'Google Street View', 'street', { walls: [0], key: true })]);
  r.lidar = undefined;
  r.buildingTags = { 'building:levels': '2' };
  const eave = eaveEstimate(r).m;
  assert.equal(eave, 5.8);
  assert.equal(wallHeight(r) + 0.3, eave);
  const md = renderContextMarkdown(r);
  assert.ok(md.includes('the design and the `_ruler` photos put the eaves at 5.8 m'));
  assert.ok(!md.includes('6.0 m to the eaves'));
  // The county's story count wins over OpenStreetMap's, in the text and the design alike.
  r.parcel = { stories: 1 } as PropertyReport['parcel'];
  assert.equal(eaveEstimate(r).m, 3.05);
  assert.ok(renderContextMarkdown(r).includes('With 1 story on record, the design and the `_ruler` photos put the eaves at 3.0 m'));
});

test('"Seen as" comes from the Street View cameras when no street is mapped, else is left out', () => {
  const r = report([img('street-level/pano1_front.jpg', 'Google Street View', 'street', { camera: [0, -25, 2.5] })]);
  r.street = undefined;
  const md = renderContextMarkdown(r);
  assert.ok(md.includes('| Wall | Start (x, y) | End (x, y) | Length | Faces | Seen as |'));
  assert.ok(md.includes('| 180° south | front |'));
  assert.ok(md.includes('the Street View cameras stand to the south'));
  r.images = [];
  const bare = renderContextMarkdown(r);
  assert.ok(bare.includes('| Wall | Start (x, y) | End (x, y) | Length | Faces |\n'));
  assert.ok(!bare.includes('Seen as'));
});

test('Google refusals say what to change in the Cloud console', () => {
  const tiles = googleFailureNote('the 3D tiles', 'Map Tiles API', 403, '{"error":{"message":"Map Tiles API has not been used in project 123"}}');
  assert.ok(tiles.startsWith('Setup needed: Google refused the 3D tiles (403: Map Tiles API has not been used in project 123).'));
  assert.ok(tiles.includes('enable Map Tiles API'));
  const sat = googleFailureNote(
    'the Google Satellite view',
    'Maps Static API',
    403,
    dataUrlText(`data:text/plain;base64,${btoa('The Google Maps Platform server rejected your request. This API project is not authorized to use this API.')}`),
  );
  assert.ok(sat.startsWith('Setup needed: Google refused the Google Satellite view (403: The Google Maps Platform server rejected your request.'));
  assert.ok(sat.includes('enable Maps Static API'));
  assert.equal(dataUrlText('data:image/png;base64,AAAA'), '');
  assert.ok(googleFailureNote('the Google Satellite view', 'Maps Static API', undefined).includes('network error'));
});

// A Windows 0.3.0 capture of 1144 Amberwood (commit 413ab74): the saved-views note lost its "<file name>",
// the Google Satellite reason stopped mid-URL, "Matched as" was gone, and the street contact sheet said
// "all 30 images" to a reader who counted 27 photos.
test('our own <placeholders> survive; only real HTML tags are dropped', () => {
  const r = report([]);
  r.notes = ['Each close-up has a saved view ("Photo: <file name>") and each tree photo starts with <ID>.', '<html><body><h1>Error</h1><p>busy</p></body></html>'];
  const md = renderContextMarkdown(r);
  assert.ok(md.includes('("Photo: <file name>")') && md.includes('starts with <ID>.'));
  assert.ok(md.includes('- Error busy'));
});

test('a long error is cut between words, never inside a URL', () => {
  const text = 'You must enable Billing on the Google Cloud Project at https://console.cloud.google.com/project/_/billing/enable Learn more at https://developers.google.com/maps/gmp-get-started';
  const cut = inlineText(text, 100);
  assert.ok(cut.length <= 100 && cut.endsWith('at…'), cut);
  assert.ok(!cut.includes('https://console'));
  assert.equal(inlineText(text, 400), text);
  const sat = googleFailureNote('the Google Satellite view', 'Maps Static API', 403, text);
  assert.ok(sat.includes('https://developers.google.com/maps/gmp-get-started)'));
});

test('"Matched as" is always in About this capture', () => {
  const md = renderContextMarkdown(report([]));
  assert.ok(md.includes('Matched as: 1 Test Lane (43.200000, -77.500000).'));
});

test('the street contact sheet counts its photos by kind', () => {
  const sv = 'Google Street View';
  const ims = [
    ...[1, 2].map((n) => img(`street-level/streetview_0${n}_h010_fov75.jpg`, sv, 'street')),
    ...[1, 2, 3].map((n) => img(`street-level/closeups/pano${n}_front.jpg`, sv, 'street')),
    img('street-level/closeups/pano1_front_ruler.jpg', sv, 'street'),
    img('street-level/trees/T1_whole.jpg', sv, 'street'),
  ];
  assert.equal(
    contactSheetDescription('Street level', ims),
    'Street level: 7 images on one page (1 `_ruler` overlay, 1 tree photo, 3 close-ups and 2 wide street shots), labeled with their file names',
  );
  assert.equal(contactSheetDescription('3D views', [img('3d-orbit/a.jpg', 'G', 'orbit'), img('3d-orbit/b.jpg', 'G', 'orbit')]), '3D views: 2 images on one page, labeled with their file names');
});

test('the companion prompt is short, and context.md builds immediately through MCP', () => {
  const r = report([img('street-level/closeups/pano1_front_ruler.jpg', 'Google Street View', 'street', { walls: [0] })]);
  const prompt = capturePrompt(r);
  const build = captureBuildInstructions(r);
  const md = renderContextMarkdown(r);
  assert.equal(prompt, 'Follow context.md and build this property through MCP');
  assert.ok(!prompt.includes('survey'));
  assert.ok(build.includes('Build this property in Landscape Logics now'));
  assert.ok(build.includes('Pause only if the user explicitly requests a survey review'));
  assert.ok(build.includes("Read opening offsets and sizes from the `_ruler` photos' meter ticks"));
  assert.ok(build.includes('every other image in the capture folder'));
  assert.ok(build.includes('Read the house massing from the photos'));
  assert.ok(build.includes('The other walls keep their estimated windows'));
  assert.ok(build.includes("ignore any other capture you've seen"));
  assert.ok(build.includes('1. Street, driveway and house massing'));
  assert.ok(build.includes('Place from measurements when the capture has them'));
  assert.ok(build.includes('`save_project` when the property is built and checked'));
  assert.ok(build.includes('If `get_design` fails, stop immediately and report the exact error'));
  assert.ok(!build.includes("Don't change the design yet"));
  assert.ok(!build.includes('Stop when the survey is written'));
  assert.ok(!build.includes('Do not stop after a survey and do not wait for corrections'));
  assert.ok(!/claude/i.test(prompt + build + md));
  assert.ok(!/blender/i.test(prompt + build));
  assert.ok(md.includes(CAPTURE_CHAT_PROMPT));
});
