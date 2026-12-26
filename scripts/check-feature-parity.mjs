#!/usr/bin/env node
// Keeps Settings → Features the same on every app. Studio (web, Windows, Field) gets the list from
// packages/studio/src/app/features.ts. The Mac and WinUI apps aren't built on Studio and keep their own copies, so
// this reads them and fails when they drift:
//
// - Mac: the StudioFeature enum in apps/mac/Sources/LandscapeLogicsCore/StudioFeatures.swift (ids, labels, defaultOn).
//   Its descriptions are worded for the Mac's own controls on purpose, so they aren't compared.
// - WinUI: FeatureToggles in apps/winui/LandscapeLogics.WinUI/Menus.cs (ids and labels).
// - feature-parity.json says for each of those apps whether it has each feature's toggle: true, or a sentence saying
//   why not yet. Every feature needs an entry for every app, so a new feature in features.ts fails until the same
//   pull request decides about the Mac and WinUI.
//
//   node scripts/check-feature-parity.mjs   (npm run features:check)
import { readFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
process.removeAllListeners('warning');
process.on('warning', (w) => !/localStorage/.test(w.message) && console.warn(w));
await import(pathToFileURL(join(root, 'packages', 'studio', 'tests', 'support', 'register-ts.mjs')).href); // lets Node load src/*.ts
const { FEATURES } = await import(pathToFileURL(join(root, 'packages', 'studio', 'src', 'app', 'features.ts')).href);

const problems = [];
const notes = [];
const ids = FEATURES.map((f) => f.id);
const byId = Object.fromEntries(FEATURES.map((f) => [f.id, f]));
const read = (...p) => readFileSync(join(root, ...p), 'utf8');

// feature-parity.json
const parity = JSON.parse(read('feature-parity.json'));
const has = (app, id) => parity.apps?.[app]?.[id] === true;
for (const [app, entries] of Object.entries(parity.apps ?? {})) {
  for (const id of ids) {
    const v = entries[id];
    if (v === undefined) problems.push(`feature-parity.json: ${app} has no entry for "${id}". Add the toggle to ${app} (true) or say why not yet.`);
    else if (v !== true && (typeof v !== 'string' || !v.trim())) problems.push(`feature-parity.json: ${app}.${id} must be true or a sentence saying why it's missing.`);
  }
  for (const id of Object.keys(entries)) if (!ids.includes(id)) problems.push(`feature-parity.json: ${app}.${id} isn't in features.ts any more.`);
  const gaps = ids.filter((id) => typeof entries[id] === 'string');
  if (gaps.length) notes.push(`${app} doesn't have ${gaps.join(', ')} yet (see feature-parity.json)`);
}

// Compares one app's own list with features.ts and with what feature-parity.json says about it.
function compare(app, file, list) {
  const found = new Map(list.map((f) => [f.id, f]));
  for (const id of ids) {
    if (has(app, id) && !found.has(id)) problems.push(`${app}: feature-parity.json says "${id}" is there, but ${file} doesn't have it.`);
    if (!has(app, id) && found.has(id)) problems.push(`${app}: ${file} has "${id}"; set ${app}.${id} to true in feature-parity.json.`);
  }
  for (const f of list) {
    const shared = byId[f.id];
    if (!shared) { problems.push(`${app}: ${file} has "${f.id}", which isn't in features.ts.`); continue; }
    if (f.label !== undefined && f.label !== shared.label) problems.push(`${app}: "${f.id}" is labelled "${f.label}" in ${file} but "${shared.label}" in features.ts.`);
    if (f.default !== undefined && f.default !== shared.default) problems.push(`${app}: "${f.id}" is ${f.default ? 'on' : 'off'} by default in ${file} but ${shared.default ? 'on' : 'off'} in features.ts.`);
  }
}

// Mac: enum StudioFeature { case …; var label { switch … }; var defaultOn { switch … } }
const macFile = 'apps/mac/Sources/LandscapeLogicsCore/StudioFeatures.swift';
const swift = read(macFile);
const enumBody = swift.match(/enum\s+StudioFeature\b[^{]*\{([\s\S]*?)\n\}/)?.[1];
if (!enumBody) {
  problems.push(`Couldn't find enum StudioFeature in ${macFile}.`);
} else {
  const cases = [...enumBody.matchAll(/^\s*case\s+([A-Za-z_]\w*(?:\s*,\s*[A-Za-z_]\w*)*)\s*$/gm)].flatMap((m) => m[1].split(/\s*,\s*/));
  const block = (name) => enumBody.match(new RegExp(`var\\s+${name}\\s*:[^{]*\\{([\\s\\S]*?)\\n    \\}`))?.[1] ?? '';
  const labels = Object.fromEntries([...block('label').matchAll(/case\s+\.(\w+)\s*:\s*"([^"]*)"/g)].map((m) => [m[1], m[2]]));
  const defaults = {};
  for (const m of block('defaultOn').matchAll(/case\s+([.\w\s,]+?)\s*:\s*(true|false)/g)) {
    for (const c of m[1].split(',')) defaults[c.trim().replace(/^\./, '')] = m[2] === 'true';
  }
  if (!cases.length) problems.push(`Couldn't read the cases of StudioFeature in ${macFile}.`);
  for (const c of cases) {
    if (!(c in labels)) problems.push(`mac: couldn't read the label of .${c} in ${macFile}.`);
    if (!(c in defaults)) problems.push(`mac: couldn't read defaultOn for .${c} in ${macFile}.`);
  }
  compare('mac', macFile, cases.map((id) => ({ id, label: labels[id], default: defaults[id] })));
}

// WinUI: FeatureToggles = { ("id", "Label"), … };
const winuiFile = 'apps/winui/LandscapeLogics.WinUI/Menus.cs';
const block = read(winuiFile).match(/FeatureToggles\s*=\s*\{([\s\S]*?)\};/)?.[1];
if (!block) problems.push(`Couldn't find FeatureToggles in ${winuiFile}.`);
else compare('winui', winuiFile, [...block.matchAll(/\(\s*"(\w+)"\s*,\s*"([^"]*)"\s*\)/g)].map((m) => ({ id: m[1], label: m[2] })));

for (const n of notes) console.warn(`note: ${n}`);
if (problems.length) {
  for (const p of problems) console.error(p);
  console.error('Feature toggles differ between apps. See "Feature toggles" in README.md.');
  process.exit(1);
}
console.log(`feature toggles: ${ids.length} features match on Studio, Mac and WinUI`);
