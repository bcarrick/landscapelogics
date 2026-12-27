// Landscape Logics for Windows' platform layer: the same functions as the old Tauri build's platform.ts, done by
// the native WinUI 3 app (LandscapeLogics.WinUI/HostBridge.cs) through WebView2 messages. Under `npm run dev` in a plain
// browser they fall back to what the browser can do, like the Tauri build's.
import { blobToBase64, inWindowsApp, invokeHost, onHostEvent } from './host';

/** True inside the desktop app. Studio calls this `isTauri` (the name it had when Windows was a Tauri app); it means
 *  "the Windows desktop app": native dialogs, disk access, the app's own HTTP and LiDAR. */
export function isTauri(): boolean {
  return inWindowsApp();
}

export interface FileFilter {
  name: string;
  extensions: string[];
}

/** A design file's own ending: .landscapelogics, or .gwnative from before December 2026. */
const DESIGN_FILE = /\.(landscapelogics|gwnative)$/i;

function filtersForFilename(filename: string): FileFilter[] {
  const lower = filename.toLowerCase();
  if (lower.endsWith('.landscapelogics')) {
    return [
      { name: 'Landscape Logics Design (Mac and Windows)', extensions: ['landscapelogics'] },
      { name: 'Landscape Logics Web Project (.landscapelogics.json)', extensions: ['json'] },
    ];
  }
  if (lower.endsWith('.json')) {
    return [{ name: 'Landscape Logics Project', extensions: ['json'] }];
  }
  const dot = lower.lastIndexOf('.');
  if (dot > 0 && dot < lower.length - 1) {
    const ext = lower.slice(dot + 1);
    return [{ name: `${ext.toUpperCase()} File`, extensions: [ext] }];
  }
  return [];
}

function isTextFilename(filename: string): boolean {
  const lower = filename.toLowerCase();
  return lower.endsWith('.json') || DESIGN_FILE.test(lower) || lower.endsWith('.dxf') || lower.endsWith('.csv') || lower.endsWith('.obj') || lower.endsWith('.txt');
}

/** Shows the Windows Save dialog and writes the file there; null if the user cancelled. */
export async function saveBlobNative(blob: Blob, filename: string): Promise<string | null> {
  let target = await invokeHost<string | null>('save_file_dialog', { suggestedName: filename, filters: filtersForFilename(filename) });
  if (!target) return null;
  if (filename.toLowerCase().endsWith('.landscapelogics') && target.toLowerCase().endsWith('.json') && !target.toLowerCase().endsWith('.landscapelogics.json')) {
    target = target.slice(0, -5) + '.landscapelogics.json';
  }
  if (isTextFilename(filename)) {
    await invokeHost('write_text_file', { path: target, content: await blob.text() });
  } else {
    await invokeHost('write_binary_file', { path: target, base64: await blobToBase64(blob) });
  }
  return target;
}

export async function openProjectTextNative(): Promise<{ path: string; text: string } | null> {
  const path = await invokeHost<string | null>('open_file_dialog', {
    filters: [{ name: 'Landscape Logics Design', extensions: ['landscapelogics', 'gwnative', 'json'] }],
  });
  if (!path) return null;
  const text = await invokeHost<string>('read_project_file', { path });
  return { path, text };
}

export interface NativeHttpResponse {
  status: number;
  content_type: string;
  base64: string;
}

type FetchOpts = { method?: string; body?: string; contentType?: string; timeoutSecs?: number };

export async function nativeFetchBase64(url: string, opts?: FetchOpts): Promise<NativeHttpResponse> {
  if (inWindowsApp()) {
    return invokeHost<NativeHttpResponse>('http_fetch_base64', {
      url,
      method: opts?.method ?? 'GET',
      body: opts?.body ?? null,
      contentType: opts?.contentType ?? null,
      timeoutSecs: opts?.timeoutSecs ?? null,
    });
  }
  const ctrl = opts?.timeoutSecs ? new AbortController() : undefined;
  const timer = ctrl && opts?.timeoutSecs ? setTimeout(() => ctrl.abort(), opts.timeoutSecs * 1000) : undefined;
  let resp: Response;
  try {
    resp = await fetch(url, {
      method: opts?.method ?? 'GET',
      body: opts?.body,
      headers: opts?.contentType ? { 'Content-Type': opts.contentType } : undefined,
      signal: ctrl?.signal,
    });
  } finally {
    if (timer !== undefined) clearTimeout(timer);
  }
  const buf = new Uint8Array(await resp.arrayBuffer());
  let bin = '';
  for (let i = 0; i < buf.length; i += 0x8000) bin += String.fromCharCode(...buf.subarray(i, i + 0x8000));
  return { status: resp.status, content_type: resp.headers.get('content-type') || 'application/octet-stream', base64: btoa(bin) };
}

export async function nativeFetchBytes(url: string, opts?: FetchOpts): Promise<{ status: number; contentType: string; bytes: Uint8Array }> {
  const res = await nativeFetchBase64(url, opts);
  const bin = atob(res.base64);
  const bytes = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
  return { status: res.status, contentType: res.content_type, bytes };
}

export async function nativeFetchText(url: string, opts?: FetchOpts): Promise<{ status: number; text: string }> {
  const res = await nativeFetchBytes(url, opts);
  return { status: res.status, text: new TextDecoder('utf-8').decode(res.bytes) };
}

export async function nativeFetchDataUrl(url: string): Promise<{ status: number; dataUrl: string }> {
  const res = await nativeFetchBase64(url);
  const mime = res.content_type.split(';')[0].trim() || 'image/jpeg';
  return { status: res.status, dataUrl: `data:${mime};base64,${res.base64}` };
}

export async function defaultCaptureFolder(): Promise<string> {
  if (!inWindowsApp()) return 'Landscape Logics Property Captures';
  return invokeHost<string>('default_capture_folder');
}

export async function pickFolderNative(_defaultPath?: string): Promise<string | null> {
  if (!inWindowsApp()) return null;
  return invokeHost<string | null>('pick_folder_dialog');
}

/** Creates `baseDir/<name><suffix>`, or `<name> 2<suffix>`, `<name> 3<suffix>`… when it already exists. */
export async function createUniqueFolderNative(baseDir: string, name: string, suffix = ''): Promise<string> {
  if (!inWindowsApp()) return `${baseDir}/${name}${suffix}`;
  return invokeHost<string>('create_unique_folder', { baseDir, name, suffix });
}

export async function writeCaptureFileNative(folder: string, relativePath: string, data: { base64?: string; text?: string }): Promise<string> {
  if (!inWindowsApp()) return `${folder}/${relativePath}`;
  return invokeHost<string>('write_capture_file', {
    folder,
    relativePath,
    base64Data: data.base64 ?? null,
    textData: data.text ?? null,
  });
}

export async function openInExplorerNative(path: string): Promise<void> {
  if (!inWindowsApp()) return;
  await invokeHost('open_in_explorer', { path });
}

export async function openPathDefaultNative(path: string): Promise<void> {
  if (!inWindowsApp()) return;
  await invokeHost('open_path_default', { path });
}

export async function getMcpHelperPathNative(): Promise<string> {
  if (!inWindowsApp()) return '%LOCALAPPDATA%\\Programs\\Landscape Logics\\landscapelogics-mcp.exe';
  return invokeHost<string>('get_mcp_helper_path');
}

/** Writes Landscape Logics' connector into Claude Desktop's config (keeping every other setting) and says what happened. */
export function canAddClaudeDesktopConnector(): boolean {
  return inWindowsApp();
}

export async function addClaudeDesktopConnectorNative(): Promise<{ ok: boolean; message: string }> {
  return invokeHost<{ ok: boolean; message: string }>('add_claude_desktop_connector');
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

/** An image file on disk as a data URL (folder browser thumbnails and viewer). */
export async function readImageDataUrlNative(path: string): Promise<string> {
  return invokeHost<string>('read_image_data_url', { path });
}

export async function listQuickFoldersNative(): Promise<QuickFolder[]> {
  if (!inWindowsApp()) return [];
  return invokeHost<QuickFolder[]>('list_quick_folders');
}

export async function listDirectoryEntriesNative(path: string): Promise<DirEntryInfo[]> {
  if (!inWindowsApp()) return [];
  return invokeHost<DirEntryInfo[]>('list_directory_entries', { path });
}

export async function readProjectFileNative(path: string): Promise<string> {
  return invokeHost<string>('read_project_file', { path });
}

/** The file Landscape Logics was opened with (double-click in Explorer, or File → Open Recent before the page was ready). */
export async function takeStartupProjectPathNative(): Promise<string | null> {
  if (!inWindowsApp()) return null;
  try {
    return await invokeHost<string | null>('take_startup_project_path');
  } catch {
    return null;
  }
}

export async function setWindowTitleNative(title: string): Promise<void> {
  if (!inWindowsApp()) return;
  try {
    await invokeHost('set_window_title', { title });
  } catch {
    /* ignore */
  }
}

/** Closes the window without asking again (Studio already saved or the user chose Don't Save). */
export async function destroyWindowNative(): Promise<void> {
  if (!inWindowsApp()) return;
  try {
    await invokeHost('destroy_window');
  } catch {
    /* ignore */
  }
}

/** When the window's close button (or File → Exit, or Alt+F4) is used, the app asks this page first. If
 *  `shouldBlock` says changes are unsaved, the window stays open and `onBlocked` shows Studio's Save dialog. */
export async function onCloseRequestedNative(shouldBlock: () => boolean, onBlocked: () => void): Promise<() => void> {
  if (!inWindowsApp()) return () => {};
  return onHostEvent('close-requested', () => {
    if (shouldBlock()) {
      void invokeHost('close_blocked').catch(() => undefined);
      onBlocked();
    } else void invokeHost('destroy_window').catch(() => undefined);
  });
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

export async function cancelLidarAnalysisNative(jobId: string): Promise<void> {
  if (!inWindowsApp()) return;
  try {
    await invokeHost('cancel_lidar_analysis', { jobId });
  } catch {
    /* ignore */
  }
}

export async function runLidarAnalysisNative<T>(req: NativeLidarRequest): Promise<T> {
  if (!inWindowsApp()) throw new Error('USGS LiDAR point-cloud analysis requires the Landscape Logics desktop app.');
  if (req.signal?.aborted) throw new DOMException('Capture cancelled', 'AbortError');
  const onAbort = () => void cancelLidarAnalysisNative(req.jobId);
  req.signal?.addEventListener('abort', onAbort, { once: true });
  const stop = onHostEvent<{ job_id: string; message: string }>('lidar-progress', (p) => {
    if (p?.job_id === req.jobId && p.message) req.onProgress?.(p.message);
  });
  try {
    return await invokeHost<T>('run_lidar_analysis', {
      jobId: req.jobId,
      lat: req.lat,
      lon: req.lon,
      radiusM: req.radiusM,
      footprint: req.footprint ?? null,
      buildings: req.buildings,
      lot: req.lot ?? null,
      folder: req.folder,
    });
  } catch (err) {
    if (req.signal?.aborted) throw new DOMException('Capture cancelled', 'AbortError');
    throw err instanceof Error ? err : new Error(String(err));
  } finally {
    req.signal?.removeEventListener('abort', onAbort);
    stop();
  }
}

// Property Capture writes straight into the chosen folder on disk here, so nothing waits in memory for a ZIP.
export function captureFolderFileCount(_folder: string): number {
  return 0;
}

export async function downloadCaptureFolder(_folder: string): Promise<boolean> {
  return false;
}

export function discardCaptureFolder(_folder: string): void {}

/** Captures are kept in a folder on disk; read them back so they can be saved to the account. */
export function captureFolderFiles(_folder: string): { path: string; bytes: Uint8Array }[] | null {
  return null;
}

export async function readCaptureFolderFiles(folder: string): Promise<{ path: string; bytes: Uint8Array }[] | null> {
  if (!inWindowsApp() || !folder) return null;
  const files = await invokeHost<{ path: string; base64: string }[]>('read_capture_folder', { folder });
  if (!files?.length) return null;
  return files.map((f) => ({ path: f.path, bytes: base64ToBytesWin(f.base64) }));
}

function base64ToBytesWin(b64: string): Uint8Array {
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

/** Where Google's sign-in page redirected to (OAuthLoopback.cs). */
export interface OAuthRedirect {
  redirect_uri: string;
  code: string | null;
  state: string | null;
  error: string | null;
}

/** Google sign-in: opens `authUrl` (whose `{redirect_uri}` is filled in) in the default browser and waits up to
 *  5 minutes for its redirect to a one-time loopback listener in the app. */
export async function oauthLoopbackNative(authUrl: string): Promise<OAuthRedirect> {
  return invokeHost<OAuthRedirect>('oauth_loopback', { authUrl, timeoutSecs: 300 });
}

/** Stops a sign-in that is waiting for the browser. */
export async function cancelOAuthLoopbackNative(): Promise<void> {
  await invokeHost('cancel_oauth_loopback');
}
