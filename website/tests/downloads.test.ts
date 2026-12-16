import { describe, expect, it } from "vitest";
import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import {
  ANDROID_BETA_PATH,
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
const valid = {
  version: "0.3.1",
  date: "2026-12-16T02:55:00Z",
  commit: "9289e46aabbccddeeff00112233445566778899a",
  windows,
  android: { url: ANDROID_BETA_PATH },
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
    for (const url of Object.values(windows)) {
      expect(url).toMatch(
        /^https:\/\/github\.com\/bcarrick\/landscapelogics\/releases\/download\/downloads-latest\/LandscapeLogics-/
      );
      expect(url).not.toContain("/releases/latest");
    }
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

  it("always sends Android to the invite-gated page, whatever the file says", () => {
    expect(
      parseDownloads({
        ...valid,
        android: { url: "https://example.com/app.apk" },
      })?.android.url
    ).toBe("/android-beta");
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
  });

  it("says the Windows build is on its way when none is published", async () => {
    const html = await renderHome(null);
    expect(html).toContain("The first Windows build is on its way.");
    expect(html).not.toContain("downloads-latest");
  });

  it("never links an APK: Android goes to the beta page", async () => {
    for (const downloads of [valid, null]) {
      const html = await renderHome(downloads);
      expect(html).toContain('href="/android-beta"');
      expect(html).not.toMatch(/\.apk/i);
    }
  });
});

describe("the Android beta page", () => {
  it("asks for an email and links no download", async () => {
    const { default: AndroidBeta } = await import(
      "../client/src/pages/AndroidBeta"
    );
    const { ThemeProvider } = await import(
      "../client/src/contexts/ThemeContext"
    );
    const html = renderToStaticMarkup(
      createElement(
        ThemeProvider,
        { defaultTheme: "light", switchable: true },
        createElement(AndroidBeta)
      )
    );
    expect(html).toContain("Request an invite");
    expect(html).toContain('type="email"');
    expect(html).not.toMatch(/\.apk|releases\/download/i);
  });

  it("puts requests on the launch list as Android", async () => {
    const { readFileSync } = await import("node:fs");
    const { resolve } = await import("node:path");
    const source = readFileSync(
      resolve(import.meta.dirname, "../client/src/pages/AndroidBeta.tsx"),
      "utf8"
    );
    expect(source).toContain('platform: "android"');
    expect(source).not.toMatch(/^import .*firebase/m);
  });
});
