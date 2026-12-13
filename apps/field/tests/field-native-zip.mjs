import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createServer } from 'vite';

const files = process.argv.slice(2);
if (!files.length) {
  console.error('Usage: node tests/field-native-zip.mjs <zip1> [zip2 ...]');
  process.exit(1);
}

const server = await createServer({
  server: { middlewareMode: true },
  appType: 'custom',
  logLevel: 'error',
});

try {
  const { decodeVisit, newProjectFromVisit, mergeVisit } = await server.ssrLoadModule('/src/field/files.ts');

  for (const path of files) {
    const bytes = await readFile(path);
    const blob = new Blob([bytes], { type: 'application/zip' });
    const imported = await decodeVisit(blob);

    // 1. Verify decoded visit contract
    assert.equal(imported.visit.title, 'Practice property', `${path}: title`);
    assert.equal(imported.visit.zones.length, 4, `${path}: 4 zones (3 practice + Back patio)`);
    const patio = imported.visit.zones.find((z) => z.name === 'Back patio');
    assert.ok(patio, `${path}: Back patio zone present`);
    assert.equal(patio.tapeFeet, 98.5, `${path}: tapeFeet preserved`);
    assert.equal(patio.tapeSqFt, 610, `${path}: tapeSqFt preserved`);
    assert.equal(imported.visit.photos.length, 1, `${path}: 1 photo`);
    assert.equal(imported.visit.photos[0].heading, 142.5, `${path}: photo heading`);
    assert.equal(imported.visit.photos[0].lookDown, 12.0, `${path}: photo tilt`);
    assert.equal(imported.visit.photos[0].parcelMatch, 'gps', `${path}: photo parcelMatch`);
    assert.equal(imported.visit.photos[0].zoneId, patio.id, `${path}: photo zoneId`);
    assert.equal(imported.visit.notes.length, 1, `${path}: 1 note`);
    assert.equal(imported.visit.tasks.length, 1, `${path}: 1 checklist task`);
    assert.ok(imported.terrain && imported.terrain.size === 41, `${path}: 41x41 terrain patch`);

    // 2. Verify context.md
    assert.match(imported.context, /### (?:Landscape Logics|Blender) field visit instructions/, `${path}: field visit instructions section`);
    assert.match(imported.context, /Client wants flagstone patio/, `${path}: note in context`);
    assert.match(imported.context, /Client wants patio/, `${path}: checklist item in context`);
    assert.match(imported.context, /tape 98\.5 ft/, `${path}: tape ft in context`);
    assert.match(imported.context, /tape 610(?:\.0)? sq ft/, `${path}: tape sq ft in context`);
    assert.match(imported.context, /photos\/[a-f0-9-]+\.jpg/, `${path}: photo link in context`);
    assert.match(imported.context, /142\.5° true/, `${path}: heading in context`);
    assert.match(imported.context, /12\.0° look-down/, `${path}: tilt in context`);

    // 3. Verify 3D Landscape Logics project generation & zone placement
    const project = newProjectFromVisit(imported);
    const hardscapes = project.objects.filter((o) => o.type === 'hardscape');
    const plants = project.objects.filter((o) => o.type === 'plant');
    const propLines = project.objects.filter((o) => o.type === 'propertyLine');
    assert.equal(hardscapes.length, 3, `${path}: 3 hardscape/bed/lawn zones in 3D`);
    assert.ok(hardscapes.every((h) => h.followTerrain && h.points.length >= 3), `${path}: 3D hardscapes follow terrain`);
    assert.equal(plants.length, 1, `${path}: 1 existing tree plant in 3D`);
    assert.ok(propLines.length >= 1, `${path}: parcel propertyLine in 3D`);
    assert.ok(project.terrain.gis && project.terrain.gis.nx === 41, `${path}: 3D GIS terrain grid populated`);
    assert.equal(project.cameras.filter((c) => c.id.startsWith('field-')).length, 1, `${path}: 3D saved camera from tagged field photo`);
    assert.equal(project.crm?.fieldChecklist?.length, 1, `${path}: proposal checklist populated`);
    assert.match(project.info.notes, /### (?:Landscape Logics|Blender) field visit instructions/, `${path}: notes include field visit instructions`);

    // 4. Verify idempotent mergeVisit into existing georeferenced project
    const merged1 = mergeVisit(project, imported);
    const merged2 = mergeVisit(merged1, imported);
    assert.equal(merged1.objects.length, merged2.objects.length, `${path}: repeat merge keeps object count stable`);
    assert.equal(merged1.cameras.length, merged2.cameras.length, `${path}: repeat merge keeps camera count stable`);
    assert.equal(merged1.crm?.fieldChecklist?.length, merged2.crm?.fieldChecklist?.length, `${path}: repeat merge keeps checklist count stable`);

    await imported.dispose();
    console.log(`✓ Verified ${path}: decodeVisit, 3D zone/camera/terrain placement, Blender context, and idempotent mergeVisit all passed.`);
  }
} finally {
  await server.close();
}
