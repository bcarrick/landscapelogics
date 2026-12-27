// Platform layer for the web edition of Landscape Logics.
//
// Landscape Logics for Windows (Tauri) implements these functions with native dialogs, disk access and a Rust HTTP
// client. The web app keeps the same function names, since the shared Studio code imports this file as
// '@landscapelogics/platform' (see apps/web/vite.config.ts), but implements them with browser APIs:
//  - files are saved as downloads and opened with a file picker;
//  - Property Capture writes into an in-memory folder that the user downloads as a ZIP;
//  - every data source used by the app sends CORS headers, so plain fetch() works;
//  - features that need the local machine (the folder browser, LiDAR point-cloud analysis via Python)
//    report themselves unavailable and the UI hides them.
import { zipSync } from 'fflate';

/** Always false here: the web edition never runs inside the Tauri desktop shell. */
export function isTauri(): boolean {
  return false;
}

/** Saves through the browser's download mechanism. Returns the file name that was offered. */
export async function saveBlobNative(blob: Blob, filename: string): Promise<string | null> {
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = filename;
  document.body.appendChild(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 5000);
  return filename;
}

export async function openProjectTextNative(): Promise<{ path: string; text: string } | null> {
  return null;
}

// ------------------------------------------------------------------ HTTP

export interface NativeHttpResponse {
  status: number;
  content_type: string;
  base64: string;
}

type FetchOpts = { method?: string; body?: string; contentType?: string; timeoutSecs?: number };

/** Same default as the desktop app's HTTP client, so a stalled server can't hang a capture. */
const DEFAULT_TIMEOUT_SECS = 45;

async function fetchRaw(url: string, opts?: FetchOpts): Promise<Response> {
  const secs = Math.min(180, Math.max(5, opts?.timeoutSecs ?? DEFAULT_TIMEOUT_SECS));
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), secs * 1000);
  try {
    // The body has to arrive within the timeout too, so read it here before clearing the timer.
    const resp = await fetch(url, {
      method: opts?.method ?? 'GET',
      body: opts?.body,
      headers: opts?.contentType ? { 'Content-Type': opts.contentType } : undefined,
      signal: ctrl.signal,
    });
    const body = await resp.arrayBuffer();
    const nullBody = resp.status === 204 || resp.status === 205 || resp.status === 304;
    return new Response(nullBody ? null : body, { status: resp.status, statusText: resp.statusText, headers: resp.headers });
  } catch (e) {
    if (ctrl.signal.aborted) throw new Error(`timed out after ${secs} s (${new URL(url).host})`);
    throw e;
  } finally {
    clearTimeout(timer);
  }
}

function bytesToBase64(buf: Uint8Array): string {
  let bin = '';
  const chunk = 0x8000;
  for (let i = 0; i < buf.length; i += chunk) bin += String.fromCharCode(...buf.subarray(i, i + chunk));
  return btoa(bin);
}

function base64ToBytes(b64: string): Uint8Array {
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

export async function nativeFetchBytes(url: string, opts?: FetchOpts): Promise<{ status: number; contentType: string; bytes: Uint8Array }> {
  const resp = await fetchRaw(url, opts);
  return {
    status: resp.status,
    contentType: resp.headers.get('content-type') || 'application/octet-stream',
    bytes: new Uint8Array(await resp.arrayBuffer()),
  };
}

export async function nativeFetchBase64(url: string, opts?: FetchOpts): Promise<NativeHttpResponse> {
  const r = await nativeFetchBytes(url, opts);
  return { status: r.status, content_type: r.contentType, base64: bytesToBase64(r.bytes) };
}

export async function nativeFetchText(url: string, opts?: FetchOpts): Promise<{ status: number; text: string }> {
  const resp = await fetchRaw(url, opts);
  return { status: resp.status, text: await resp.text() };
}

export async function nativeFetchDataUrl(url: string): Promise<{ status: number; dataUrl: string }> {
  const r = await nativeFetchBytes(url);
  const mime = r.contentType.split(';')[0].trim() || 'image/jpeg';
  return { status: r.status, dataUrl: `data:${mime};base64,${bytesToBase64(r.bytes)}` };
}

// ------------------------------------------------------------------ capture folders (in memory → ZIP)

const captureFolders = new Map<string, Map<string, Uint8Array>>();

export async function defaultCaptureFolder(): Promise<string> {
  return 'Landscape Logics Property Captures';
}

/** Folder picking isn't possible in the browser; captures download as a ZIP instead. */
export async function pickFolderNative(_defaultPath?: string): Promise<string | null> {
  return null;
}

/** Creates an in-memory folder named `<name><suffix>` (or `<name> 2<suffix>`… if used this session). */
export async function createUniqueFolderNative(_baseDir: string, name: string, suffix = ''): Promise<string> {
  const clean = name.replace(/[\\/:*?"<>|]+/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 120) || 'Property';
  let folder = `${clean}${suffix}`;
  for (let n = 2; captureFolders.has(folder); n++) folder = `${clean} ${n}${suffix}`;
  captureFolders.set(folder, new Map());
  return folder;
}

export async function writeCaptureFileNative(folder: string, relativePath: string, data: { base64?: string; text?: string }): Promise<string> {
  let files = captureFolders.get(folder);
  if (!files) {
    files = new Map();
    captureFolders.set(folder, files);
  }
  const bytes = data.base64 != null ? base64ToBytes(data.base64) : new TextEncoder().encode(data.text ?? '');
  files.set(relativePath.replace(/\\/g, '/'), bytes);
  return `${folder}/${relativePath}`;
}

/** Number of files written into an in-memory capture folder. */
export function captureFolderFileCount(folder: string): number {
  return captureFolders.get(folder)?.size ?? 0;
}

/** Zips an in-memory capture folder (keeping the folder as the top-level directory) and downloads it. */
export async function downloadCaptureFolder(folder: string): Promise<boolean> {
  const files = captureFolders.get(folder);
  if (!files || files.size === 0) return false;
  const tree: Record<string, Uint8Array> = {};
  for (const [rel, bytes] of files) tree[`${folder}/${rel}`] = bytes;
  // Images are already compressed; store them to keep zipping fast.
  const zipped = zipSync(tree, { level: 0 });
  await saveBlobNative(new Blob([zipped as BlobPart], { type: 'application/zip' }), `${folder}.zip`);
  return true;
}

/** The files of an in-memory capture folder, copied so closing the window cannot empty an upload in flight. */
export function captureFolderFiles(folder: string): { path: string; bytes: Uint8Array }[] | null {
  const files = captureFolders.get(folder);
  return files ? [...files].map(([path, bytes]) => ({ path, bytes: bytes.slice() })) : null;
}

/** Releases the memory held by a capture folder. */
export function discardCaptureFolder(folder: string): void {
  captureFolders.delete(folder);
}

// ------------------------------------------------------------------ desktop-only (no-ops in the browser)

export async function openInExplorerNative(_path: string): Promise<void> {}

export async function openPathDefaultNative(path: string): Promise<void> {
  if (/^(mailto|https?):/i.test(path)) window.open(path, '_blank', 'noopener');
}

export async function getMcpHelperPathNative(): Promise<string> {
  return '';
}

/** Landscape Logics for Windows (WinUI) can write its connector into Claude Desktop's config itself; this build can't. */
export function canAddClaudeDesktopConnector(): boolean {
  return false;
}

export async function addClaudeDesktopConnectorNative(): Promise<{ ok: boolean; message: string }> {
  throw new Error('Adding the connector to Claude Desktop is only built into Landscape Logics for Windows.');
}

export interface QuickFolder {
  id: string;
  name: string;
  path: string;
}

export interface DirEntryInfo {
  name: string;
  path: string;
  is_dir: boolean;
  size: number;
  modified_ms: number;
  is_project: boolean;
  is_capture: boolean;
  /** jpg / png / webp / gif / bmp / avif */
  is_image?: boolean;
  /** capture folders: path of an image that previews the property */
  preview?: string | null;
}

export async function readImageDataUrlNative(_path: string): Promise<string> {
  throw new Error('Reading files from disk requires the Landscape Logics desktop app.');
}

/** No local folders in the browser, so the Home screen's folder browser stays hidden. */
export async function listQuickFoldersNative(): Promise<QuickFolder[]> {
  return [];
}

export async function listDirectoryEntriesNative(_path: string): Promise<DirEntryInfo[]> {
  return [];
}

export async function readProjectFileNative(_path: string): Promise<string> {
  throw new Error('Reading files from disk requires the Landscape Logics desktop app.');
}

export async function takeStartupProjectPathNative(): Promise<string | null> {
  return null;
}

export async function setWindowTitleNative(_title: string): Promise<void> {}

export async function destroyWindowNative(): Promise<void> {}

export async function onCloseRequestedNative(_shouldBlock: () => boolean, _onBlocked: () => void): Promise<() => void> {
  return () => {};
}

export interface NativeLidarRequest {
  jobId: string;
  lat: number;
  lon: number;
  radiusM: number;
  footprint?: [number, number][];
  buildings: [number, number][][];
  lot?: [number, number][];
  folder: string;
  onProgress?: (msg: string) => void;
  signal?: AbortSignal;
}

export async function cancelLidarAnalysisNative(_jobId: string): Promise<void> {}

export async function runLidarAnalysisNative<T>(_req: NativeLidarRequest): Promise<T> {
  throw new Error('USGS LiDAR point-cloud analysis requires the Landscape Logics desktop app.');
}

/** Where Google's sign-in page redirected to (Landscape Logics for Windows only). */
export interface OAuthRedirect {
  redirect_uri: string;
  code: string | null;
  state: string | null;
  error: string | null;
}

/** Not used here: the browser signs in with Firebase's popup (src/cloud/auth.ts). */
export async function oauthLoopbackNative(_authUrl: string): Promise<OAuthRedirect> {
  throw new Error('This sign-in is only used in Landscape Logics for Windows.');
}

export async function cancelOAuthLoopbackNative(): Promise<void> {}
