#!/usr/bin/env node
// Regenerates apps/winui/mcp-helper/src/tool_schemas.json, the tool list the bundled landscapelogics-mcp.exe connector
// advertises, from the web connector (landscapelogics/mcp/server.mjs). Landscape Logics for Windows runs the same
// src/agent/agentTools.ts as the web app, so the web connector's schemas describe what Windows can do; only
// the wording below differs. Every change is an exact text replacement, so this fails if the web wording
// moves and the replacement would silently miss.
//
//   npm run mcp:schemas -w @landscapelogics/winui              write tool_schemas.json
//   npm run mcp:schemas -w @landscapelogics/winui -- --check   exit 1 if it is out of date
//
// The web connector is the monorepo's own mcp/ folder (two folders up from apps/winui), which needs `npm install`.
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
const args = process.argv.slice(2);
const check = args.includes('--check');
const webRepo = resolve(args.find((a) => !a.startsWith('--')) ?? join(root, '..', '..'));
const lister = join(webRepo, 'mcp', 'list-tools.mjs');
const out = join(root, 'mcp-helper', 'src', 'tool_schemas.json');
if (!existsSync(lister)) fail(`Can't find the web connector's tool list at ${lister}. Pass the landscapelogics repo path.`);

// Changes from the web wording. ['instructions', 'tool' or 'tool.property' (its description), web text, Windows text]
const TEXT = [
  ['instructions', "open in the user's browser. These tools edit the live design.", 'open in Landscape Logics for Windows on the user\'s PC. These tools edit the live design.'],
  ['instructions', 'save_project when the user is happy.', "save_project when the user is happy (it saves to Landscape Logics' project list on this PC)."],
  ['save_project', "Save the design in the app's browser storage (it appears under Recent projects).", "Save the design in Landscape Logics' project list on this PC (it appears under Recent projects on Home)."],
  ['export_ar', "Export the design as a 3D model the user's browser downloads:", 'Export the design as a 3D model; Landscape Logics for Windows shows a Save dialog for the user:'],
  ['export_ar', '; blender for a ZIP (GLB, aerial photo, build_blend.py and double-click launchers) that builds an organized, ready-to-render .blend file with collections, sun, cameras for saved views and lights.', '.'],
  ['export_ar.include_terrain', 'false for usdz; always included for blender)', 'false for usdz)'],
];
// Formats the web app has that Windows doesn't (agentTools.ts export_ar has no Blender export here).
const DROP_ENUM = [['export_ar', 'format', 'blender']];

const { listConnectorTools } = await import(pathToFileURL(lister).href);
const listed = await listConnectorTools();
const schemas = { instructions: listed.instructions, tools: listed.tools.map(cleanTool) };
for (const [where, from, to] of TEXT) {
  if (where === 'instructions') {
    schemas.instructions = replaceOnce(schemas.instructions, from, to, where);
    continue;
  }
  const [name, prop] = where.split('.');
  const target = prop ? tool(name).inputSchema.properties?.[prop] : tool(name);
  if (!target) fail(`The web ${name} tool has no ${prop} option.`);
  target.description = replaceOnce(target.description ?? '', from, to, where);
}
for (const [name, prop, value] of DROP_ENUM) {
  const p = tool(name).inputSchema.properties?.[prop];
  if (!p?.enum?.includes(value)) fail(`${name}.${prop} no longer offers "${value}"; update DROP_ENUM.`);
  p.enum = p.enum.filter((v) => v !== value);
}
const text = JSON.stringify(schemas, null, 2) + '\n';

if (check) {
  const current = existsSync(out) ? readFileSync(out, 'utf8') : '';
  if (current !== text) fail('tool_schemas.json is out of date. Run: npm run mcp:schemas -w @landscapelogics/winui');
  console.log(`tool_schemas.json is up to date (${schemas.tools.length} tools).`);
} else {
  writeFileSync(out, text);
  console.log(`Wrote ${out} (${schemas.tools.length} tools).`);
}

function tool(name) {
  const t = schemas.tools.find((x) => x.name === name);
  if (!t) fail(`The web connector has no ${name} tool.`);
  return t;
}

// Keep only what landscapelogics-mcp.exe serves; it rebuilds the annotations itself.
function cleanTool({ name, description, inputSchema, annotations }) {
  const { $schema, ...schema } = inputSchema ?? { type: 'object', properties: {} };
  return { name, description, inputSchema: schema, ...(annotations?.readOnlyHint ? { annotations: { readOnlyHint: true } } : {}) };
}

function replaceOnce(s, from, to, where) {
  const n = s.split(from).length - 1;
  if (n !== 1) fail(`Expected the web ${where} text to contain this exactly once (found ${n}):\n  ${from}`);
  return s.replace(from, () => to);
}

function fail(message) {
  console.error(message);
  process.exit(1);
}
