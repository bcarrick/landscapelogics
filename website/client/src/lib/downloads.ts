// The download links on the landing page. The Publish downloads workflow
// (.github/workflows/publish-downloads.yml) writes client/public/downloads.json at build time with
// scripts/write-downloads.ts; the prerender inlines it into the page so the links are in the static HTML.
//
// Windows and Android builds are assets on the rolling prerelease `downloads-latest`, uploaded under fixed names,
// so these URLs never change.

export const RELEASE_DOWNLOAD_BASE =
  "https://github.com/bcarrick/landscapelogics/releases/download/downloads-latest/";

export const WINDOWS_ASSETS = {
  x64: "LandscapeLogics-Setup-x64.exe",
  arm64: "LandscapeLogics-Setup-arm64.exe",
  x64Portable: "LandscapeLogics-win-x64-portable.zip",
  arm64Portable: "LandscapeLogics-win-arm64-portable.zip",
} as const;

export const ANDROID_ASSET = "LandscapeLogics-Field-android.apk";

export type WindowsDownloads = Record<keyof typeof WINDOWS_ASSETS, string>;

export type AndroidDownload = {
  url: string;
  version: string;
  date: string;
  commit: string;
};

export type Downloads = {
  /** Windows app version, from the installer's name. */
  version: string;
  /** When the Windows builds were published (ISO 8601). */
  date: string;
  /** The main commit the Windows builds came from. */
  commit: string;
  windows: WindowsDownloads | null;
  android: AndroidDownload | null;
};

const VERSION = /^\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.-]+)?$/;
const COMMIT = /^[0-9a-f]{7,40}$/;
const ANDROID_URL = RELEASE_DOWNLOAD_BASE + ANDROID_ASSET;

function buildIdentity(data: Record<string, unknown>) {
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
  if (!version || !commit || !date) return null;
  return { version, commit, date };
}

/**
 * Reads downloads.json defensively. Anything unexpected becomes "no build yet" for that platform.
 * Only the fixed downloads-latest asset URLs are ever rendered, whatever the file says.
 */
export function parseDownloads(value: unknown): Downloads | null {
  if (!value || typeof value !== "object") return null;
  const data = value as Record<string, unknown>;
  const windowsIdentity = buildIdentity(data);

  let windows: WindowsDownloads | null = null;
  const rawWindows = data.windows as Record<string, unknown> | null | undefined;
  if (windowsIdentity && rawWindows && typeof rawWindows === "object") {
    const entries = Object.entries(WINDOWS_ASSETS).map(([key, file]) => [
      key,
      rawWindows[key] === RELEASE_DOWNLOAD_BASE + file
        ? RELEASE_DOWNLOAD_BASE + file
        : "",
    ]);
    if (entries.every(([, url]) => url))
      windows = Object.fromEntries(entries) as WindowsDownloads;
  }

  let android: AndroidDownload | null = null;
  const rawAndroid = data.android as Record<string, unknown> | null | undefined;
  if (rawAndroid && typeof rawAndroid === "object") {
    const identity = buildIdentity(rawAndroid);
    if (identity && rawAndroid.url === ANDROID_URL) {
      android = { url: ANDROID_URL, ...identity };
    }
  }

  return {
    version: windows && windowsIdentity ? windowsIdentity.version : "",
    date: windows && windowsIdentity ? windowsIdentity.date : "",
    commit: windows && windowsIdentity ? windowsIdentity.commit : "",
    windows,
    android,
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
