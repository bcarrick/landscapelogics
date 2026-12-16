// The download links on the landing page. The Publish downloads workflow
// (.github/workflows/publish-downloads.yml) writes client/public/downloads.json at build time with
// scripts/write-downloads.mjs; the prerender inlines it into the page so the links are in the static HTML.
//
// Windows builds are assets on the rolling prerelease `downloads-latest`, uploaded under fixed names, so these URLs
// never change. Android is never a direct APK link: it goes to the invite-gated /android-beta page.

export const RELEASE_DOWNLOAD_BASE =
  "https://github.com/bcarrick/landscapelogics/releases/download/downloads-latest/";
export const ANDROID_BETA_PATH = "/android-beta";

export const WINDOWS_ASSETS = {
  x64: "LandscapeLogics-Setup-x64.exe",
  arm64: "LandscapeLogics-Setup-arm64.exe",
  x64Portable: "LandscapeLogics-win-x64-portable.zip",
  arm64Portable: "LandscapeLogics-win-arm64-portable.zip",
} as const;

export type WindowsDownloads = Record<keyof typeof WINDOWS_ASSETS, string>;

export type Downloads = {
  /** Windows app version, from the installer's name. */
  version: string;
  /** When the Windows builds were published (ISO 8601). */
  date: string;
  /** The main commit the Windows builds came from. */
  commit: string;
  windows: WindowsDownloads | null;
  android: { url: string };
};

const VERSION = /^\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.-]+)?$/;
const COMMIT = /^[0-9a-f]{7,40}$/;

/**
 * Reads downloads.json defensively: anything unexpected becomes "no Windows builds yet", and only links to the
 * downloads-latest release and the Android beta page are ever rendered, whatever the file says.
 */
export function parseDownloads(value: unknown): Downloads | null {
  if (!value || typeof value !== "object") return null;
  const data = value as Record<string, unknown>;
  const version =
    typeof data.version === "string" && VERSION.test(data.version)
      ? data.version
      : "";
  const commit =
    typeof data.commit === "string" && COMMIT.test(data.commit)
      ? data.commit
      : "";
  const date =
    typeof data.date === "string" && !Number.isNaN(Date.parse(data.date))
      ? data.date
      : "";

  let windows: WindowsDownloads | null = null;
  const rawWindows = data.windows as Record<string, unknown> | null | undefined;
  if (
    version &&
    commit &&
    date &&
    rawWindows &&
    typeof rawWindows === "object"
  ) {
    const entries = Object.entries(WINDOWS_ASSETS).map(([key, file]) => [
      key,
      rawWindows[key] === RELEASE_DOWNLOAD_BASE + file
        ? RELEASE_DOWNLOAD_BASE + file
        : "",
    ]);
    if (entries.every(([, url]) => url))
      windows = Object.fromEntries(entries) as WindowsDownloads;
  }

  return {
    version: windows ? version : "",
    date: windows ? date : "",
    commit: windows ? commit : "",
    windows,
    android: { url: ANDROID_BETA_PATH },
  };
}

/** "Dec 16, 2026" in UTC, so the prerendered page and the browser agree. */
export function formatBuildDate(date: string): string {
  return new Date(date).toLocaleDateString("en-US", {
    month: "short",
    day: "numeric",
    year: "numeric",
    timeZone: "UTC",
  });
}

/** The inlined copy the prerender writes into the page, if any. */
export function readInlineDownloads(): Downloads | null {
  if (typeof document === "undefined") return null;
  const element = document.getElementById("ll-downloads");
  if (!element?.textContent) return null;
  try {
    return parseDownloads(JSON.parse(element.textContent));
  } catch {
    return null;
  }
}
