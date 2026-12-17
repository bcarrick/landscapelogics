import { describe, expect, it } from "vitest";
import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import {
  ANDROID_ASSET,
  RELEASE_DOWNLOAD_BASE,
  WINDOWS_ASSETS,
  parseDownloads,
} from "../client/src/lib/downloads";

const windows = Object.fromEntries(
  Object.entries(WINDOWS_ASSETS).map(([key, file]) => [
    key,
    RELEASE_DOWNLOAD_BASE + file,
  ])
);
const androidUrl = RELEASE_DOWNLOAD_BASE + ANDROID_ASSET;
const android = {
  url: androidUrl,
  version: "0.2.2",
  date: "2026-12-16T18:00:00Z",
  commit: "a50a58eaa01a8833b7008436934dc271967e7a38",
};
const valid = {
  version: "0.3.1",
  date: "2026-12-16T02:55:00Z",
  commit: "9289e46aabbccddeeff00112233445566778899a",
  windows,
  android,
};

async function renderHome(downloads: unknown) {
  const { default: Home } = await import("../client/src/pages/Home");
  const { ThemeProvider } = await import("../client/src/contexts/ThemeContext");
  return renderToStaticMarkup(
    createElement(
      ThemeProvider,
      { defaultTheme: "light", switchable: true },
      createElement(Home, { downloads: parseDownloads(downloads) })
    )
  );
}

describe("downloads.json", () => {
  it("accepts the file the workflow writes", () => {
    expect(parseDownloads(valid)).toEqual(valid);
  });

  it("uses fixed URLs on the downloads-latest prerelease, never /releases/latest", () => {
    for (const url of [...Object.values(windows), androidUrl]) {
      expect(url).toMatch(
        /^https:\/\/github\.com\/bcarrick\/landscapelogics\/releases\/download\/downloads-latest\/LandscapeLogics-/
      );
      expect(url).not.toContain("/releases/latest");
      expect(url).not.toContain("?");
    }
    expect(androidUrl).toBe(
      "https://github.com/bcarrick/landscapelogics/releases/download/downloads-latest/LandscapeLogics-Field-android.apk"
    );
  });

  it("uses the same Android asset name as the publish workflow", () => {
    const root = resolve(import.meta.dirname, "../..");
    const workflow = readFileSync(
      resolve(root, ".github/workflows/publish-downloads.yml"),
      "utf8"
    );
    const script = readFileSync(
      resolve(root, ".github/scripts/update-downloads-manifest.sh"),
      "utf8"
    );
    expect(workflow).toContain(ANDROID_ASSET);
    expect(script).toContain(`ASSET="${ANDROID_ASSET}"`);
    // A missing lock tag is an HTTP 404. gh prints that JSON on stdout even with
    // --jq, and the publish run treated it as a held lock until it timed out.
    expect(script).toContain("sha_or_empty");
    expect(script).toContain("^[0-9a-f]{40}$");
    const app = readFileSync(
      resolve(import.meta.dirname, "../client/src/App.tsx"),
      "utf8"
    );
    expect(app).not.toContain("android-beta");
  });

  it.each([
    [
      "a link to another site",
      { ...valid, windows: { ...windows, x64: "https://evil.example/x.exe" } },
    ],
    ["a bad version", { ...valid, version: "<script>" }],
    ["a bad commit", { ...valid, commit: "main" }],
    ["a bad date", { ...valid, date: "soon" }],
    ["no Windows builds", { ...valid, windows: null }],
  ])("drops the Windows links for %s", (_, input) => {
    expect(parseDownloads(input)?.windows).toBeNull();
  });

  it.each([
    [
      "a link to another site",
      { ...valid, android: { ...android, url: "https://example.com/app.apk" } },
    ],
    [
      "a signed query string",
      {
        ...valid,
        android: { ...android, url: `${androidUrl}?token=secret` },
      },
    ],
    [
      "the old invite page",
      { ...valid, android: { ...android, url: "/android-beta" } },
    ],
    [
      "a bad version",
      { ...valid, android: { ...android, version: "<script>" } },
    ],
    ["no Android build", { ...valid, android: null }],
  ])("drops the Android link for %s", (_, input) => {
    expect(parseDownloads(input)?.android).toBeNull();
  });

  it("keeps a valid Android link when the Windows block is unusable", () => {
    const parsed = parseDownloads({ ...valid, windows: null });
    expect(parsed?.windows).toBeNull();
    expect(parsed?.android).toEqual(android);
  });

  it("treats a missing or broken file as no downloads", () => {
    expect(parseDownloads(null)).toBeNull();
    expect(parseDownloads("nope")).toBeNull();
  });
});

describe("the download cards", () => {
  it("shows Windows x64 and arm64 buttons with the version from downloads.json", async () => {
    const html = await renderHome(valid);
    expect(html).toContain(`href="${windows.x64}"`);
    expect(html).toContain(`href="${windows.arm64}"`);
    expect(html).toContain("Download for Windows (x64)");
    expect(html).toContain("Windows on Arm (arm64)");
    expect(html).toContain("Version 0.3.1, built Dec 16, 2026");
    expect(html.split(windows.x64).length - 1).toBe(1);
    expect(html.split(windows.arm64).length - 1).toBe(1);
  });

  it("puts both downloads at the top of the hero with the live beta label", async () => {
    const html = await renderHome(valid);
    const hero = html.slice(0, html.indexOf('id="features"'));
    const platforms = html.slice(html.indexOf('id="platforms"'));
    expect(hero).toContain('id="downloads"');
    expect(hero).toContain('id="windows"');
    expect(hero).toContain('id="android"');
    expect(hero.match(/Live — Invite Only Beta/g)).toHaveLength(2);
    expect(hero).toContain("Download the installer and open it.");
    expect(hero).toContain("Download the APK and open it.");
    expect(hero).toContain(`href="${androidUrl}"`);
    expect(platforms).not.toContain("Download for Windows");
    expect(platforms).not.toContain("Download for Android");
    expect(platforms).not.toContain('id="windows"');
    expect(platforms).not.toContain('id="android"');
    expect(platforms).toContain("Live · invite-only beta");
    expect(platforms).toContain("Invite only · TestFlight");
  });

  it("says the Windows build is on its way when none is published", async () => {
    const html = await renderHome(null);
    expect(html).toContain("The first Windows build is on its way.");
    expect(html).not.toContain("downloads-latest");
  });

  it("points Android at the fixed APK and nowhere else", async () => {
    const html = await renderHome(valid);
    expect(html).toContain(`href="${androidUrl}"`);
    expect(html).toContain("Download for Android");
    expect(html).toContain("Version 0.2.2, built Dec 16, 2026");
    expect(html).not.toContain("android-beta");
    expect(html).not.toContain("Request the Android beta");
    expect(html).not.toContain("firebaseappdistribution");
  });

  it("says the Android build is on its way when none is published", async () => {
    const html = await renderHome(null);
    expect(html).toContain("The first Android build is on its way.");
    expect(html).not.toContain(".apk");
    expect(html).not.toContain("android-beta");
  });
});

describe("the launch list", () => {
  it("does not offer Android as an email-gated platform", () => {
    const source = readFileSync(
      resolve(import.meta.dirname, "../client/src/components/LaunchDialog.tsx"),
      "utf8"
    );
    expect(source).not.toContain('value="android"');
    expect(source).not.toContain("android-beta");
  });
});
