// The Property Capture live view's stages, gallery groups and file titles (src/gis/captureProgress.ts).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  advanceStage,
  captureImageTitle,
  countInMessage,
  formatElapsed,
  galleryGroupOf,
  plannedStages,
  stageOfMessage,
  stageStates,
} from '../../src/gis/captureProgress';

const allOn = { siteInfo: true, aerial: true, usgsAerial: true, osmMap: true, googleSatellite: true, streetView: true, google3d: true };

test('status messages from runPropertyCapture map to their stage', () => {
  const cases: Array<[string, ReturnType<typeof stageOfMessage>]> = [
    ['Starting capture of 1 Test Lane…', null],
    ['Getting Google access…', null],
    ['Looking up the building in USA Structures and OpenStreetMap…', 'site'],
    ['OpenStreetMap was busy - retrying with buildings only…', 'site'],
    ['Looking up tax parcel & USGS 3DEP 1 m terrain elevation…', 'site'],
    ['Downloading Esri World Imagery aerial…', 'aerial'],
    ['Downloading close-up roof & yard aerial…', 'aerial'],
    ['Google satellite close-up saved', 'aerial'],
    ['Downloading OpenStreetMap street map (300 m)…', 'aerial'],
    ['Finding Street View panoramas (2 of 3)…', 'street'],
    ['Street View panorama 3 of 6, heading 120°…', 'street'],
    ['Close-up saved (pano1_front.jpg)', 'street'],
    ['Read 42 on the mailbox', 'street'],
    ['Loading Google 3D tiles…', 'orbit'],
    ['3D view 7 of 44 saved (landscape)', 'orbit'],
    ['Numbering the trees and shrubs on the aerial…', 'finish'],
    ['Photographing tree T3…', 'finish'],
    ['Making a board for each part of the yard…', 'finish'],
    ['Aerial & Maps contact sheet saved', 'finish'],
    ['Writing the Landscape Logics design…', 'finish'],
  ];
  for (const [message, stage] of cases) assert.equal(stageOfMessage(message), stage, message);
});

test('the current stage only moves forward', () => {
  let s = advanceStage(null, 'Starting capture…');
  assert.equal(s, null);
  s = advanceStage(s, '3D view 1 of 28 saved (landscape)');
  assert.equal(s, 'orbit');
  // Tree photos and house numbers come after the 3D views; the stepper stays put or moves on, never back.
  s = advanceStage(s, 'Reading house numbers in the street photos…');
  assert.equal(s, 'orbit');
  s = advanceStage(s, 'Making contact sheets…');
  assert.equal(s, 'finish');
  s = advanceStage(s, 'Downloading Esri World Imagery aerial…');
  assert.equal(s, 'finish');
});

test('planned stages follow the options and Google access', () => {
  assert.deepEqual([...plannedStages(allOn, true)], ['site', 'aerial', 'street', 'orbit', 'finish']);
  assert.deepEqual([...plannedStages(allOn, false)], ['site', 'aerial', 'finish']);
  assert.deepEqual([...plannedStages({ ...allOn, siteInfo: false, aerial: false, usgsAerial: false, osmMap: false }, true)], ['aerial', 'street', 'orbit', 'finish']);
});

test('stage states for the stepper', () => {
  const planned = plannedStages(allOn, false);
  assert.deepEqual(stageStates(planned, 'aerial', 'running'), { site: 'done', aerial: 'active', street: 'skipped', orbit: 'skipped', finish: 'pending' });
  assert.deepEqual(stageStates(planned, 'aerial', 'finished'), { site: 'done', aerial: 'done', street: 'skipped', orbit: 'skipped', finish: 'done' });
  assert.equal(stageStates(planned, 'aerial', 'cancelled').aerial, 'pending');
});

test('files go to their gallery group', () => {
  assert.equal(galleryGroupOf('aerial/esri_topdown.jpg'), 'aerial');
  assert.equal(galleryGroupOf('maps/osm_map_300m.jpg'), 'aerial');
  assert.equal(galleryGroupOf('street-level/trees/T1_whole.jpg'), 'street');
  assert.equal(galleryGroupOf('3d-orbit/orbit_yard_d040_tilt60_h090.jpg'), 'orbit');
  assert.equal(galleryGroupOf('boards/zone_front.jpg'), 'boards');
  assert.equal(galleryGroupOf('contact_sheet_aerial.jpg'), 'boards');
  assert.equal(galleryGroupOf('lidar/heights.png'), 'other');
});

test('readable titles for captured files', () => {
  // A camera looking east (heading 90) stands west of the house.
  assert.equal(captureImageTitle('3d-orbit/orbit_landscape_d085_tilt45_h090.jpg'), 'Landscape view from the W');
  assert.equal(captureImageTitle('3d-orbit/orbit_yard-low_d040_tilt35_h180.jpg'), 'Low yard view from the N');
  assert.equal(captureImageTitle('street-level/streetview_03_h120_fov60.jpg'), 'Street View 3 facing SE');
  assert.equal(captureImageTitle('contact_sheet_3d_orbit.jpg'), '3D orbit contact sheet');
  assert.equal(captureImageTitle('maps/osm_map_300m.jpg'), 'OSM map 300m');
  assert.equal(captureImageTitle('aerial/google_satellite_closeup.jpg'), 'Google satellite closeup');
});

test('counts and elapsed time', () => {
  assert.deepEqual(countInMessage('3D view 7 of 44 saved (landscape)'), { n: 7, of: 44 });
  assert.equal(countInMessage('Downloading USGS public-domain aerial…'), null);
  assert.equal(formatElapsed(42_400), '42 s');
  assert.equal(formatElapsed(187_000), '3:07');
  assert.equal(formatElapsed(3_729_000), '1:02:09');
});

test('the live view renders whole images, the stepper and the gallery', async () => {
  const { createElement } = await import('react');
  const { renderToStaticMarkup } = await import('react-dom/server');
  const { CaptureProgressView } = await import('../../src/gis/CaptureProgressView');
  const thumb = (file: string, i: number) => ({ id: `${file}-${i}`, src: `data:image/jpeg;base64,${i}`, file, title: captureImageTitle(file), group: galleryGroupOf(file) });
  const thumbs = [thumb('3d-orbit/orbit_yard_d040_tilt60_h090.jpg', 3), thumb('street-level/streetview_01_h000_fov60.jpg', 2), thumb('aerial/esri_topdown.jpg', 1)];
  const props = {
    address: '1 Test Lane',
    statusMsg: '3D view 7 of 44 saved (yard)',
    done: 30,
    total: 60,
    thumbs,
    stage: 'orbit' as const,
    planned: plannedStages(allOn, true),
    startedAt: 0,
    endedAt: 65_000,
  };
  const running = renderToStaticMarkup(createElement(CaptureProgressView, { ...props, phase: 'running' }));
  assert.match(running, /cap-hero-img cap-fade/);
  assert.doesNotMatch(running, /object-fit:\s*cover/);
  assert.match(running, />50<small>%<\/small>/);
  assert.match(running, /1:05/);
  assert.match(running, /cap-stage active[^>]*aria-current="step"/);
  assert.match(running, /7 of 44/);
  assert.match(running, /Yard view from the W/);
  assert.match(running, /All <b>3<\/b>/);
  assert.match(running, /cap-scan/);
  const finished = renderToStaticMarkup(createElement(CaptureProgressView, { ...props, phase: 'finished', statusMsg: 'Captured 3 images' }));
  assert.equal((finished.match(/cap-stage done/g) ?? []).length, 5);
  assert.doesNotMatch(finished, /cap-scan/);
  assert.match(finished, /cap-strip wrap/);
  const empty = renderToStaticMarkup(createElement(CaptureProgressView, { ...props, thumbs: [], stage: null, phase: 'running' }));
  assert.match(empty, /Locating the property/);
});
