import { test } from 'node:test';
import assert from 'node:assert/strict';
import { newProject, newPropertyLine } from '../../src/model/defaults';
import { localMetersToWgs84, projectPropertyOutline } from '../../src/gis/propertyMap';

test('local east/north meters become WGS84 relative to the site origin', () => {
  const east = localMetersToWgs84(0, 0, { x: 111_319.490793, y: 0 })!;
  const north = localMetersToWgs84(0, 0, { x: 0, y: 111_319.490793 })!;
  assert.ok(Math.abs(east.lng - 1) < 1e-6);
  assert.ok(Math.abs(east.lat) < 1e-9);
  assert.ok(Math.abs(north.lat - 1) < 3e-5);
  assert.ok(Math.abs(north.lng) < 1e-9);
});

test('site north rotates plan coordinates into geographic east/north', () => {
  const point = localMetersToWgs84(40, -75, { x: 10, y: 0 }, 90)!;
  assert.ok(Math.abs(point.lng + 75) < 1e-10, 'plan east at north=90 points geographically north');
  assert.ok(point.lat > 40);
});

test('property map uses the visible closed property line, or no outline', () => {
  const project = newProject();
  project.site.lat = 43;
  project.site.lon = -77;
  project.site.north = 0;
  project.objects = [newPropertyLine([{ x: 0, y: 0 }, { x: 20, y: 0 }, { x: 20, y: 10 }], true)];
  assert.equal(projectPropertyOutline(project)?.length, 3);
  project.objects[0] = { ...project.objects[0], hidden: true } as never;
  assert.equal(projectPropertyOutline(project), null);
});

test('property points are centered on a shifted site before north rotation', () => {
  const project = newProject();
  project.site.lat = 43;
  project.site.lon = -77;
  project.site.x = 100;
  project.site.y = 200;
  project.site.width = 40;
  project.site.depth = 60;
  project.site.north = 90;
  const center = { x: 120, y: 230 };
  project.objects = [newPropertyLine([
    { x: center.x + 10, y: center.y },
    { x: center.x, y: center.y },
    { x: center.x, y: center.y + 10 },
  ], true)];
  const outline = projectPropertyOutline(project)!;
  assert.ok(Math.abs(outline[0].lng - project.site.lon!) < 1e-10, 'plan east at north=90 points geographically north');
  assert.ok(outline[0].lat > project.site.lat!, 'point was rotated around the site center');
  assert.ok(Math.abs(outline[1].lat - project.site.lat!) < 1e-10);
  assert.ok(Math.abs(outline[1].lng - project.site.lon!) < 1e-10);
});

test('invalid geographic inputs are rejected', () => {
  assert.equal(localMetersToWgs84(95, 0, { x: 0, y: 0 }), null);
  assert.equal(localMetersToWgs84(0, 0, { x: Number.NaN, y: 0 }), null);
});
