// Prints website/PRODUCT_CAPTURES.json for the landing page's product captures: when and how they were taken,
// and each WebP's size and SHA-256. Usage: node e2e/capture/manifest.mjs website/client/public/product-captures
import { createHash } from 'node:crypto';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

const dir = process.argv[2];
function size(b) {
  const chunk = b.toString('ascii', 12, 16);
  if (chunk === 'VP8X') return { width: 1 + b.readUIntLE(24, 3), height: 1 + b.readUIntLE(27, 3) };
  if (chunk === 'VP8 ') return { width: b.readUInt16LE(26) & 0x3fff, height: b.readUInt16LE(28) & 0x3fff };
  if (chunk === 'VP8L') {
    const bits = b.readUInt32LE(21);
    return { width: 1 + (bits & 0x3fff), height: 1 + ((bits >> 14) & 0x3fff) };
  }
  throw new Error(`Not a WebP image: ${chunk}`);
}
const images = readdirSync(dir).filter((f) => f.endsWith('.webp')).sort().map((f) => {
  const b = readFileSync(join(dir, f));
  return { file: `client/public/product-captures/${f}`, ...size(b), sha256: createHash('sha256').update(b).digest('hex') };
});
console.log(JSON.stringify({
  capturedAt: new Date().toISOString().slice(0, 10),
  method: 'GitHub Actions (.github/workflows/landing-captures.yml): Studio web dev server against the Firebase emulators with an emulator-only account and the built-in Sample Backyard; Field browser build with its built-in practice visit and one fictional note typed in. Headless Chromium, software WebGL.',
  commit: process.env.GITHUB_SHA ?? null,
  images,
}, null, 2));
