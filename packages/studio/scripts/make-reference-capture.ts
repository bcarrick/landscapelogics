// Makes (or remakes) the reference capture fixture from a Property Capture folder:
//
//   npm run capture:fixture -w @landscapelogics/studio -- "<path>/1144 Amberwood Lane, Webster NY.landscapelogics"
//
// Copies metadata.json, the starting design (.landscapelogics) and the images the prompt starts with into
// tests/fixtures/reference-capture/, and seeds ground-truth.json from the capture's own measurements when
// there isn't one yet (an existing ground-truth.json is never overwritten: it holds checked answers).
// Then run `npm run capture:snapshot -w @landscapelogics/studio` to write the context.md and prompt snapshots.
import { copyFileSync, existsSync, mkdirSync, readdirSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { startImages, type PropertyReport } from '../src/gis/propertyCapture';
import { groundTruthFromReport } from '../src/gis/captureScore';

const src = process.argv[2] && resolve(process.env.INIT_CWD ?? '.', process.argv[2]);
if (!src || !existsSync(join(src, 'metadata.json'))) {
  console.error('Usage: npm run capture:fixture -w @landscapelogics/studio -- <capture folder with metadata.json>');
  process.exit(2);
}
const out = fileURLToPath(new URL('../tests/fixtures/reference-capture/', import.meta.url));
mkdirSync(out, { recursive: true });
const report = JSON.parse(readFileSync(join(src, 'metadata.json'), 'utf8')) as PropertyReport;

const files = new Set<string>(['metadata.json']);
// The capture's log (sources tried, errors, image checks), so its health is kept with it.
for (const f of ['capture-log.json', 'capture-log.md']) if (existsSync(join(src, f))) files.add(f);
const design = readdirSync(src).find((f) => /\.(landscapelogics|gwnative)$/i.test(f));
if (design) files.add(design);
for (const im of startImages(report)) files.add(im.file);
let bytes = 0;
for (const f of files) {
  if (!existsSync(join(src, f))) {
    console.warn(`missing in the capture: ${f}`);
    continue;
  }
  mkdirSync(dirname(join(out, f)), { recursive: true });
  copyFileSync(join(src, f), join(out, f));
  bytes += statSync(join(out, f)).size;
}
console.log(`Copied ${files.size} files (${(bytes / 1e6).toFixed(1)} MB) to ${out}`);

const truth = join(out, 'ground-truth.json');
if (!existsSync(truth)) {
  writeFileSync(truth, JSON.stringify(groundTruthFromReport(report), null, 2) + '\n');
  console.log('Seeded ground-truth.json from the capture. Confirm species, roof style and window/door counts by hand.');
}
