// Writes client/public/downloads.json for the landing page's download cards.
//
//   pnpm exec tsx scripts/write-downloads.ts [path/to/downloads-manifest.json]
//
// The manifest is the downloads-manifest.json asset the Publish downloads workflow uploads to the downloads-latest
// prerelease ({ version, commit, date, runId, android }). Without one (nothing published yet, or a local build) the
// file still gets written, with windows and android set to null, and the page shows that builds are on the way.
// URLs come from constants here, never from the manifest, and this script does not print them.
import { mkdir, readFile, writeFile } from "node:fs/promises";
import path from "node:path";
import {
  ANDROID_ASSET,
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
      `No usable manifest at ${manifestPath}; writing downloads.json without builds.`
    );
  }
}

const rawAndroid = manifest.android as Record<string, unknown> | undefined;
const android =
  rawAndroid &&
  typeof rawAndroid === "object" &&
  (rawAndroid.asset === undefined || rawAndroid.asset === ANDROID_ASSET)
    ? {
        url: RELEASE_DOWNLOAD_BASE + ANDROID_ASSET,
        version: rawAndroid.version,
        commit: rawAndroid.commit,
        date: rawAndroid.date,
      }
    : null;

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
  android,
};
const downloads: Downloads = parseDownloads(candidate) ?? {
  version: "",
  date: "",
  commit: "",
  windows: null,
  android: null,
};
if (manifestPath && manifest.version && !downloads.windows) {
  console.warn(
    "The manifest's Windows version, commit or date didn't check out; leaving the Windows links off."
  );
}
if (manifestPath && rawAndroid && !downloads.android) {
  console.warn(
    "The manifest's Android version, commit or date didn't check out; leaving the Android link off."
  );
}

const out = path.resolve(
  import.meta.dirname,
  "../client/public/downloads.json"
);
await mkdir(path.dirname(out), { recursive: true });
await writeFile(out, `${JSON.stringify(downloads, null, 2)}\n`);
const parts = [
  downloads.windows
    ? `Windows ${downloads.version} (${downloads.commit.slice(0, 7)})`
    : null,
  downloads.android
    ? `Android ${downloads.android.version} (${downloads.android.commit.slice(0, 7)})`
    : null,
].filter(Boolean);
console.log(
  parts.length
    ? `Wrote downloads.json for ${parts.join(" and ")}.`
    : "Wrote downloads.json with no published builds."
);
