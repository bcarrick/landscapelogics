#!/usr/bin/env node
// Copies the Mac app's 3D scene builders and 2D plan drawing into the TV app, so both draw a design the same way.
// The Mac draws with RealityKit, which starts at tvOS 26; the TV supports tvOS 18, so the copies compile against
// Kit/Sources/ShowroomScene/Shim, which gives the same names on top of SceneKit and UIKit.
//
//   node apps/tv/scripts/sync-scene.mjs            write Kit/Sources/ShowroomScene/Generated
//   node apps/tv/scripts/sync-scene.mjs --check    fail when the copies are out of date
import { mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const tv = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const mac = join(tv, '..', 'mac', 'Sources', 'GroundworkApp');
const out = join(tv, 'Kit', 'Sources', 'ShowroomScene', 'Generated');
const check = process.argv.includes('--check');

const scene = ['Mesh', 'SceneBuilder', 'SceneDetails', 'SceneLighting', 'SceneMeasure', 'SceneModeling', 'SceneMotion', 'SceneOpenings',
  'SceneRealism', 'SceneRoad', 'SceneRoofs', 'SceneSlabs', 'SceneStringLights', 'SceneSurroundings', 'SceneWater', 'Colors', 'PlanMarkup'];
const folders = ['Plants', 'Items'];
const read = (f) => readFileSync(join(mac, f), 'utf8');
const banner = (f) => `// Copied from apps/mac/Sources/GroundworkApp/${f} by apps/tv/scripts/sync-scene.mjs. Don't edit it here.\n\n`;

function adapt(source) {
  return source
    .replace(/^import (AppKit|SwiftUI)$/gm, 'import UIKit')
    .replace(/^import (RealityKit|PDFKit)\n/gm, '')
    .replace(/RealityKit\.Material/g, 'Material')
    .replace(/\b(\w+)\.draw\(at: /g, '$1.drawUpright(in: ctx, at: ');
}

// The text of a declaration that starts with `head`, to its closing brace.
function block(source, head) {
  const at = source.indexOf(head);
  if (at < 0) throw new Error(`PlanView.swift no longer has: ${head}`);
  let depth = 0;
  for (let i = source.indexOf('{', at); i < source.length; i++) {
    if (source[i] === '{') depth++;
    if (source[i] === '}' && --depth === 0) return source.slice(source.lastIndexOf('\n', at) + 1, i + 1);
  }
  throw new Error(`Unclosed declaration: ${head}`);
}

const files = new Map();
for (const f of scene) files.set(`${f}.swift`, banner(`${f}.swift`) + adapt(read(`${f}.swift`)));
for (const d of folders) {
  for (const f of readdirSync(join(mac, d)).filter((n) => n.endsWith('.swift'))) files.set(f, banner(`${d}/${f}`) + adapt(read(`${d}/${f}`)));
}

// The sky image comes from SceneSky.swift; SceneKit shows it as the scene's background, so the dome isn't needed.
files.set('SceneSky.swift', banner('SceneSky.swift') + 'import GroundworkCore\nimport ImageIO\nimport UIKit\n\n' + adapt(block(read('SceneSky.swift'), 'extension LightingState')) + '\n');

// The drawing half of the Mac's plan canvas; the TV has its own view and remote controls around it.
const plan = read('PlanView.swift');
const parts = ['func toView(', 'private func toPlan(', 'func cgPath(', 'private func planMaterial(', 'var planAppearance: PlanAppearance {', 'func planInk(',
  'private func drawSiteAndGrid(', 'private func drawScreenScale(', 'private func drawBackground(', 'private func drawPaint(', 'private func drawContours(', 'private func drawOrder(', 'private func fillStroke(',
  'private func draw(_ o: DesignObject', 'private func ringsPath(', 'private func drawScoring(', 'private func drawHatch(', 'private func drawDimension(',
  'func plantLook(', 'private func itemQuad(', 'private func stairQuads(', 'private func kitchenQuads(', 'private func inset('];
files.set('PlanDrawing.swift', banner('PlanView.swift') + 'import GroundworkCore\nimport UIKit\n\nextension PlanCanvas {\n'
  + parts.map((p) => adapt(block(plan, p)).replace(/^    private func/gm, '    func').replace(/^    private var/gm, '    var')).join('\n\n') + '\n}\n');

let stale = [];
const have = (() => { try { return readdirSync(out); } catch { return []; } })();
for (const [name, text] of files) {
  let old = null;
  try { old = readFileSync(join(out, name), 'utf8'); } catch {}
  if (old !== text) stale.push(name);
}
stale.push(...have.filter((n) => !files.has(n)));
if (check) {
  if (stale.length) { console.error(`TV scene copies are out of date: ${stale.join(', ')}\nRun: npm run scene:tv`); process.exit(1); }
  console.log(`TV scene copies match the Mac (${files.size} files).`);
} else {
  rmSync(out, { recursive: true, force: true });
  mkdirSync(out, { recursive: true });
  for (const [name, text] of files) writeFileSync(join(out, name), text);
  console.log(`Wrote ${files.size} files to Kit/Sources/ShowroomScene/Generated (${stale.length} changed).`);
}
