import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { createWriteStream } from 'node:fs';
import { cp, mkdir, mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';

const temporary = await mkdtemp(join(tmpdir(), 'landscapelogics-speech-'));
const out = resolve('public/field/speech');
const inputs = [
  ['vosk.tgz', 'https://registry.npmjs.org/vosk-browser/-/vosk-browser-0.0.8.tgz', 'fd16fc7e64c935d7a79cf07c8f67d84232b6485376a59144af8a234979a9a4b4'],
  ['english.zip', 'https://alphacephei.com/vosk/models/vosk-model-small-en-us-0.15.zip', '30f26242c4eb449f948e42cb302dd7a686cb29a3423a8367f99ff41780942498'],
  ['LICENSE.txt', 'https://www.apache.org/licenses/LICENSE-2.0.txt', 'cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30'],
];
function run(command, args) {
  const result = spawnSync(command, args, { cwd: temporary, stdio: 'inherit' });
  if (result.status !== 0) throw new Error(`${command} could not prepare the speech files.`);
}
try {
  for (const [index, [filename, url, digest]] of inputs.entries()) {
    const path = join(temporary, filename);
    const source = process.argv[index + 2];
    if (source) await cp(resolve(source), path);
    else {
      console.log(`Downloading ${filename}…`);
      const response = await fetch(url, { signal: AbortSignal.timeout(240_000) });
      if (!response.ok || !response.body) throw new Error(`Could not download ${filename} (HTTP ${response.status}).`);
      await pipeline(Readable.fromWeb(response.body), createWriteStream(path));
    }
    if (createHash('sha256').update(await readFile(path)).digest('hex') !== digest) throw new Error(`Checksum mismatch for ${filename}.`);
  }
  run('tar', ['-xzf', 'vosk.tgz', 'package/dist/vosk.js']);
  run('unzip', ['-q', 'english.zip']);
  // Create the archive in the format expected by Vosk in its virtual Emscripten filesystem.
  run('tar', ['-czf', 'en-us.tar.gz', 'vosk-model-small-en-us-0.15']);
  await mkdir(out, { recursive: true });
  await cp(join(temporary, 'package/dist/vosk.js'), join(out, 'vosk.js'));
  await cp(join(temporary, 'en-us.tar.gz'), join(out, 'en-us.model'));
  await cp(join(temporary, 'LICENSE.txt'), join(out, 'LICENSE.txt'));
  await cp(join(temporary, 'vosk-model-small-en-us-0.15/README'), join(out, 'English-model-README.txt'));
  console.log('Offline English speech assets are ready.');
} finally {
  await rm(temporary, { recursive: true, force: true });
}
