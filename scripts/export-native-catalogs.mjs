#!/usr/bin/env node
// Writes the catalogs Landscape Logics for Mac loads from Sources/LandscapeLogicsCore/Resources, straight from this app's
// TypeScript catalogs, so the plants, objects, materials and wall presets stay the same in both apps. The files are
// compact JSON.stringify output, exactly what Native's Catalog.swift and Codable models read.
//
//   node scripts/export-native-catalogs.mjs [path/to/mac-app]          write the four files
//   node scripts/export-native-catalogs.mjs [path/to/mac-app] --check  exit 1 if any differs
//
// Landscape Logics for Mac is apps/mac in this monorepo.
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
// app/templates.ts (the wall presets) loads the app store, which asks for localStorage; Node warns that it has none.
process.removeAllListeners('warning');
process.on('warning', (w) => !/localStorage/.test(w.message) && console.warn(w));
await import(pathToFileURL(join(root, 'packages', 'studio', 'tests', 'support', 'register-ts.mjs')).href); // lets Node load src/*.ts
const src = (p) => import(pathToFileURL(join(root, 'packages', 'studio', 'src', p)).href);

const args = process.argv.slice(2);
const check = args.includes('--check');
const nativeRepo = resolve(args.find((a) => !a.startsWith('--')) ?? join(root, 'apps', 'mac'));
const resources = join(nativeRepo, 'Sources', 'LandscapeLogicsCore', 'Resources');
if (!existsSync(resources)) {
  console.error(`Can't find ${resources}. Pass the Landscape Logics for Mac folder.`);
  process.exit(1);
}

const [{ PLANTS, CONTAINER_SIZES }, { ITEMS }, { SPECS }, { WALL_PRESETS }] = await Promise.all([
  src('plants/catalog.ts'),
  src('items/catalog.ts'),
  src('materials/specs.ts'),
  src('app/templates.ts'),
]);
const files = {
  'plants.json': { plants: PLANTS, containers: CONTAINER_SIZES },
  'items.json': ITEMS,
  'materials.json': SPECS,
  'wall-presets.json': WALL_PRESETS,
};

let stale = 0;
for (const [name, data] of Object.entries(files)) {
  const path = join(resources, name);
  const text = JSON.stringify(data);
  const current = existsSync(path) ? readFileSync(path, 'utf8') : '';
  if (current === text) {
    console.log(`${name}: up to date`);
  } else if (check) {
    stale++;
    console.error(`${name}: differs from the TypeScript catalog`);
  } else {
    writeFileSync(path, text);
    console.log(`${name}: written`);
  }
}
if (stale) {
  console.error('Run: npm run catalogs:native');
  process.exit(1);
}
