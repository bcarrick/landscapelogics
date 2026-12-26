#!/usr/bin/env node
// Compares the Mac connector's tool list (Sources/LandscapeLogicsConnector/ToolSchemas.swift) with the web connector's
// (landscapelogics/mcp/server.mjs). The Mac runs its own tool code (AgentTools.swift, AgentHost.swift), so the two may
// differ, but only where it's listed below on purpose; anything else that differs is drift and fails the check.
// When the web connector changes, decide for each difference whether the Mac should follow (edit ToolSchemas.swift
// and, if needed, the Mac tool code) or keep its own (list it here with the reason).
//
//   node scripts/check-tool-schemas.mjs [path/to/landscapelogics]
//
// The web connector is the monorepo's own mcp/ folder (two folders up), which needs `npm install`.
import { readFileSync, existsSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { isDeepStrictEqual } from 'node:util';
import { fileURLToPath, pathToFileURL } from 'node:url';

// The intended differences.
const MAC = {
  // [web text, Mac text] in the instructions.
  instructions: [
    ["open in the user's browser. These tools edit the live design.",
      "open on the user's Mac (Landscape Logics for Mac). These tools edit the open design in the frontmost project window."],
    ['save_project when the user is happy.',
      'save_project when the user is happy (it saves the document; for a new design macOS asks the user where to save).'],
    ['render_plan (top view with dimensions) and render_3d (perspective) to check your work, then fix problems with update_object or delete_objects.',
      'render_plan (top view with dimensions) and render_3d (perspective) to check your work, then fix problems with update_object or delete_objects. For a captured property, compare_view checks each "Photo: …" view against its real photo, and ground_point measures positions from the photo\'s pixels.'],
    ['adjust everything you do.',
      'adjust everything you do.\n\nNative app notes: fog shows in the live 3D view only, not in render_3d images. export_ar makes a USDZ for AR Quick Look on iPhone, iPad or Vision Pro.'],
  ],
  // Tools only the Mac offers, and why.
  macOnlyTools: {
    compare_view: 'needs the capture folder next to the .landscapelogics document, which only the desktop app can read',
    ground_point: 'measures on the photo behind a saved photo view, with compare_view',
  },
  // Tools whose description says something different on the Mac, and why.
  descriptions: {
    new_project: 'opens the design in a new window instead of replacing the open one',
    add_object: 'water and irrigation settings are their own options on the Mac (water_depth, coverage_radius, bearing_deg, sweep_deg), not properties',
    set_environment: 'the Mac also sets fog',
    render_3d: 'the Mac also takes fov',
    save_project: 'saves a .landscapelogics document instead of browser storage',
    export_ar: 'the Mac writes the file next to the document with different options (scale, house, surroundings)',
  },
  // Options only one side offers, per tool.
  macOnly: {
    add_object: ['water_depth', 'coverage_radius', 'bearing_deg', 'sweep_deg'],
    set_environment: ['fog'],
    render_3d: ['fov'],
    export_ar: ['scale', 'include_house', 'include_surroundings'],
  },
  webOnly: {
    export_ar: ['include_terrain'],
  },
  // Options both offer but describe differently.
  options: {
    'export_ar.format': 'the Mac has no Blender export and defaults to usdz',
  },
};

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const webRepo = resolve(process.argv.slice(2).find((a) => !a.startsWith('--')) ?? join(root, '..', '..'));
const lister = join(webRepo, 'mcp', 'list-tools.mjs');
if (!existsSync(lister)) {
  console.error(`Can't find the web connector's tool list at ${lister}. Pass the landscapelogics repo path.`);
  process.exit(1);
}
const { listConnectorTools } = await import(pathToFileURL(lister).href);
const web = await listConnectorTools();
const swift = readFileSync(join(root, 'Sources', 'LandscapeLogicsConnector', 'ToolSchemas.swift'), 'utf8');
const mac = JSON.parse(swift.slice(swift.indexOf('#"""\n') + 5, swift.indexOf('\n"""#')));

const problems = [];
const problem = (m) => problems.push(m);

let expected = web.instructions;
for (const [from, to] of MAC.instructions) {
  if (expected.split(from).length !== 2) problem(`The web instructions no longer contain exactly one "${from}".`);
  else expected = expected.replace(from, () => to);
}
if (expected !== mac.instructions) problem('The Mac instructions differ from the web ones beyond the listed changes.');

const names = (list) => list.map((t) => t.name);
for (const name of Object.keys(MAC.macOnlyTools)) {
  if (!mac.tools.some((t) => t.name === name)) problem(`${name}: listed as Mac-only, but the Mac doesn't offer it; remove it from the list.`);
  if (web.tools.some((t) => t.name === name)) problem(`${name}: listed as Mac-only, but the web connector offers it too; remove it from the list.`);
}
mac.tools = mac.tools.filter((t) => !(t.name in MAC.macOnlyTools));
if (!isDeepStrictEqual(names(web.tools), names(mac.tools))) {
  problem(`The tools differ. Web: ${names(web.tools).join(', ')}. Mac: ${names(mac.tools).join(', ')}.`);
}
const macTools = new Map(mac.tools.map((t) => [t.name, t]));
const used = { descriptions: new Set(), options: new Set() };
for (const w of web.tools) {
  const m = macTools.get(w.name);
  if (!m) continue;
  if (w.description !== m.description) {
    if (MAC.descriptions[w.name]) used.descriptions.add(w.name);
    else problem(`${w.name}: the description differs.\n    web: ${w.description}\n    mac: ${m.description}`);
  }
  if (Boolean(w.annotations?.readOnlyHint) !== Boolean(m.annotations?.readOnlyHint)) problem(`${w.name}: read-only differs.`);
  const { properties: wp = {}, $schema, ...wRest } = w.inputSchema;
  const { properties: mp = {}, ...mRest } = m.inputSchema;
  if (!isDeepStrictEqual(wRest, mRest)) problem(`${w.name}: the input schema differs outside its options (${JSON.stringify(wRest)} vs ${JSON.stringify(mRest)}).`);
  const only = (a, b) => Object.keys(a).filter((k) => !(k in b)).sort();
  const sameList = (a, b = []) => isDeepStrictEqual(a, [...b].sort());
  if (!sameList(only(mp, wp), MAC.macOnly[w.name])) problem(`${w.name}: Mac-only options are ${JSON.stringify(only(mp, wp))}; listed: ${JSON.stringify(MAC.macOnly[w.name] ?? [])}.`);
  if (!sameList(only(wp, mp), MAC.webOnly[w.name])) problem(`${w.name}: web-only options are ${JSON.stringify(only(wp, mp))}; listed: ${JSON.stringify(MAC.webOnly[w.name] ?? [])}.`);
  for (const k of Object.keys(wp).filter((k) => k in mp)) {
    if (isDeepStrictEqual(wp[k], mp[k])) continue;
    if (MAC.options[`${w.name}.${k}`]) used.options.add(`${w.name}.${k}`);
    else problem(`${w.name}.${k} differs.\n    web: ${JSON.stringify(wp[k])}\n    mac: ${JSON.stringify(mp[k])}`);
  }
}
// Keep the list honest: a listed difference that no longer exists should be removed.
for (const k of Object.keys(MAC.descriptions)) if (!used.descriptions.has(k)) problem(`${k}: listed as a different description, but it now matches; remove it from the list.`);
for (const k of Object.keys(MAC.options)) if (!used.options.has(k)) problem(`${k}: listed as a different option, but it now matches; remove it from the list.`);

if (problems.length) {
  console.error(`The Mac tool list has drifted from the web connector:\n- ${problems.join('\n- ')}`);
  process.exit(1);
}
console.log(`The Mac tool list matches the web connector except for the listed differences (${mac.tools.length} tools).`);
