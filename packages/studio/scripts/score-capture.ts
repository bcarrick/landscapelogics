// Scores a Landscape Logics design that an assistant built from the reference capture against its ground truth.
//
//   npm run capture:score -w @landscapelogics/studio -- <design.landscapelogics> [--label "what changed"] [--log] [--json]
//                                                  [--truth <ground-truth.json>]
//
// Prints a report card (trees found and where, sizes, species, house outline, eave height, roof, openings).
// --log appends a row to tests/fixtures/reference-capture/scores.md, so prompt and context.md changes can be
// compared over time. See tests/fixtures/reference-capture/README.md for the whole loop.
import { appendFileSync, existsSync, readFileSync, writeFileSync } from 'node:fs';
import { execSync } from 'node:child_process';
import { resolve } from 'node:path';
import { parseProjectText } from '../src/app/projectFile';
import { scoreCaptureDesign, scoreMarkdown, type CaptureGroundTruth } from '../src/gis/captureScore';

const args = process.argv.slice(2);
const flag = (name: string) => args.includes(name);
const option = (name: string) => {
  const i = args.indexOf(name);
  return i >= 0 ? args[i + 1] : undefined;
};
const designPath = args.find((a, i) => !a.startsWith('--') && !['--label', '--truth'].includes(args[i - 1] ?? ''));
if (!designPath) {
  console.error('Usage: npm run capture:score -w @landscapelogics/studio -- <design.landscapelogics> [--label text] [--log] [--json]');
  process.exit(2);
}

const fixture = new URL('../tests/fixtures/reference-capture/', import.meta.url);
const truthPath = option('--truth') ? resolve(process.env.INIT_CWD ?? '.', option('--truth')!) : new URL('ground-truth.json', fixture);
const truth = JSON.parse(readFileSync(truthPath, 'utf8')) as CaptureGroundTruth;
const project = parseProjectText(readFileSync(resolve(process.env.INIT_CWD ?? '.', designPath), 'utf8'));
const score = scoreCaptureDesign(project, truth);
const label = option('--label') ?? project.name;

if (flag('--json')) console.log(JSON.stringify(score, null, 2));
else console.log(scoreMarkdown(score, label));

if (flag('--log')) {
  const log = new URL('scores.md', fixture);
  if (!existsSync(log)) {
    writeFileSync(log, '# Reference capture scores\n\nOne row per design scored with `--log`. Commit = the prompt/context.md version it was built from.\n\n| Date | Commit | Label | Total | ' + Object.keys(score.parts).join(' | ') + ' |\n|' + '---|'.repeat(4 + Object.keys(score.parts).length) + '\n');
  }
  let commit = '';
  try {
    commit = execSync('git rev-parse --short HEAD', { encoding: 'utf8' }).trim();
  } catch { /* not in git */ }
  const cells = Object.values(score.parts).map((p) => `${Math.round(p.score * 100)}%`);
  appendFileSync(log, `| ${new Date().toISOString().slice(0, 10)} | ${commit} | ${label.replace(/\|/g, '/')} | ${score.total} | ${cells.join(' | ')} |\n`);
  console.log(`\nLogged to ${log.pathname}`);
}
