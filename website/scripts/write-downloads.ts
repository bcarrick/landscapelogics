// Writes client/public/downloads.json for the landing page's download cards.
//
//   pnpm exec tsx scripts/write-downloads.ts [path/to/downloads-manifest.json]
//
// The manifest is the downloads-manifest.json asset the Publish downloads workflow uploads to the downloads-latest
// prerelease next to the Windows builds ({ version, commit, date }). Without one (no Windows build published yet, or
// a local build) the file still gets written, with windows set to null, and the page shows that builds are on the way.
// URLs come from constants here, never from the manifest.
import { mkdir, readFile, writeFile } from "node:fs/promises";
import path from "node:path";
import {
  ANDROID_BETA_PATH,
  RELEASE_DOWNLOAD_BASE,
  WINDOWS_ASSETS,
  parseDownloads,
  type Downloads,
} from "../client/src/lib/downloads";

const manifestPath = process.argv[2];
let manifest: Record<string, unknown> = {};
if (manifestPath) {
  try {
    manifest = JSON.parse(await readFile(manifestPath, "utf8"));
  } catch {
    console.warn(
      `No usable manifest at ${manifestPath}; writing downloads.json without Windows builds.`
    );
  }
}

const candidate = {
  version: manifest.version,
  commit: manifest.commit,
  date: manifest.date,
  windows: Object.fromEntries(
    Object.entries(WINDOWS_ASSETS).map(([key, file]) => [
      key,
      RELEASE_DOWNLOAD_BASE + file,
    ])
  ),
  android: { url: ANDROID_BETA_PATH },
};
const downloads: Downloads = parseDownloads(candidate) ?? {
  version: "",
  date: "",
  commit: "",
  windows: null,
  android: { url: ANDROID_BETA_PATH },
};
if (manifestPath && !downloads.windows) {
  console.warn(
    "The manifest's version, commit or date didn't check out; leaving the Windows links off."
  );
}

const out = path.resolve(
  import.meta.dirname,
  "../client/public/downloads.json"
);
await mkdir(path.dirname(out), { recursive: true });
await writeFile(out, `${JSON.stringify(downloads, null, 2)}\n`);
console.log(
  downloads.windows
    ? `Wrote downloads.json for Windows ${downloads.version} (${downloads.commit.slice(0, 7)}).`
    : "Wrote downloads.json without Windows builds."
);
