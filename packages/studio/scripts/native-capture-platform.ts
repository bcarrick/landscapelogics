// @landscapelogics/platform for Property Capture inside Landscape Logics for Mac. The Mac runs the shared capture
// engine (src/gis/propertyCapture.ts) in a hidden web view (apps/mac Sources/LandscapeLogicsCore/PropertyCapture/
// SharedCapture.swift); every native call here is a message the app answers: network requests go out
// through URLSession (no CORS, no referrer), files are written into the capture folder, and lidar runs in
// the app's Python environment. Bundled with scripts/native-capture-entry.ts by scripts/export-native-interop.mjs.

declare global {
  interface Window {
    webkit?: { messageHandlers?: Record<string, { postMessage(m: unknown): Promise<unknown> | void }> };
  }
}

/** Sends a message to the app and waits for its answer (WKScriptMessageHandlerWithReply). */
export async function call<T>(type: string, payload: Record<string, unknown> = {}): Promise<T> {
  const handler = window.webkit?.messageHandlers?.gwcap;
  if (!handler) throw new Error('Landscape Logics for Mac isn’t connected to this page.');
  return (await handler.postMessage({ type, ...payload })) as T;
}

/** Fire and forget: progress for the app's window. */
export function post(type: string, payload: Record<string, unknown> = {}) {
  try {
    void window.webkit?.messageHandlers?.gwcap?.postMessage({ type, ...payload });
  } catch {
    /* the app went away */
  }
}

/** Requests go through the app, the way Landscape Logics for Windows sends them through Tauri. */
export function isTauri(): boolean {
  return true;
}

type FetchOpts = { method?: string; body?: string; contentType?: string; timeoutSecs?: number };

export async function nativeFetchBase64(url: string, opts?: FetchOpts): Promise<{ status: number; content_type: string; base64: string }> {
  const r = await call<{ status: number; contentType: string; base64: string }>('fetch', {
    url,
    method: opts?.method ?? 'GET',
    body: opts?.body ?? null,
    contentType: opts?.contentType ?? null,
    timeoutSecs: opts?.timeoutSecs ?? 30,
  });
  return { status: r.status, content_type: r.contentType || 'application/octet-stream', base64: r.base64 };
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

export function createUniqueFolderNative(baseDir: string, name: string, suffix = ''): Promise<string> {
  return call<string>('mkdir', { baseDir, name, suffix });
}

export function writeCaptureFileNative(folder: string, relativePath: string, data: { base64?: string; text?: string }): Promise<string> {
  return call<string>('write', { folder, path: relativePath, base64: data.base64 ?? null, text: data.text ?? null });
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

const lidarProgress = new Map<string, (msg: string) => void>();
/** The app reports lidar progress here while the analysis runs. */
export function lidarStatus(jobId: string, message: string) {
  lidarProgress.get(jobId)?.(message);
}

export async function runLidarAnalysisNative<T>(req: NativeLidarRequest): Promise<T> {
  if (req.onProgress) lidarProgress.set(req.jobId, req.onProgress);
  try {
    return await call<T>('lidar', {
      jobId: req.jobId,
      lat: req.lat,
      lon: req.lon,
      radiusM: req.radiusM,
      footprint: req.footprint ?? null,
      buildings: req.buildings,
      lot: req.lot ?? null,
      folder: req.folder,
    });
  } finally {
    lidarProgress.delete(req.jobId);
  }
}
