// The message channel between this page and the native Landscape Logics for Windows app (LandscapeLogics.WinUI, C#), over
// WebView2's postMessage. A call is { type: 'invoke', id, cmd, args } and is answered by { type: 'result', id, ok,
// value | error }; the app also sends { type: 'event', name, payload } (menu commands, LiDAR progress, closing).
// The C# side is LandscapeLogics.WinUI/HostBridge.cs.

interface WebViewHost {
  postMessage(message: unknown): void;
  addEventListener(type: 'message', listener: (ev: { data: any }) => void): void;
}

const webview: WebViewHost | undefined =
  typeof window !== 'undefined' ? (window as unknown as { chrome?: { webview?: WebViewHost } }).chrome?.webview : undefined;

/** True when this page runs inside the Landscape Logics for Windows app. */
export function inWindowsApp(): boolean {
  return !!webview;
}

type Pending = { resolve: (v: any) => void; reject: (e: Error) => void };
const pending = new Map<number, Pending>();
const listeners = new Map<string, Set<(payload: any) => void>>();
let nextId = 1;

webview?.addEventListener('message', (ev) => {
  const m = ev.data;
  if (!m || typeof m !== 'object') return;
  if (m.type === 'result') {
    const p = pending.get(m.id);
    if (!p) return;
    pending.delete(m.id);
    if (m.ok) p.resolve(m.value ?? null);
    else p.reject(new Error(typeof m.error === 'string' ? m.error : 'The Windows app could not do that.'));
  } else if (m.type === 'event' && typeof m.name === 'string') {
    for (const fn of listeners.get(m.name) ?? []) {
      try {
        fn(m.payload);
      } catch (e) {
        console.error(`[host] ${m.name} listener failed`, e);
      }
    }
  }
});

/** Runs a command in the native app (see HostBridge.cs for the list). */
export function invokeHost<T = unknown>(cmd: string, args: Record<string, unknown> = {}): Promise<T> {
  if (!webview) return Promise.reject(new Error('This needs the Landscape Logics for Windows app.'));
  const id = nextId++;
  return new Promise<T>((resolve, reject) => {
    pending.set(id, { resolve, reject });
    webview.postMessage({ type: 'invoke', id, cmd, args });
  });
}

/** Sends a message the app doesn't answer (menu state, ready). */
export function notifyHost(type: string, payload: unknown): void {
  webview?.postMessage({ type, payload });
}

/** Listens for an event from the app; returns the function that stops listening. */
export function onHostEvent<T = any>(name: string, fn: (payload: T) => void): () => void {
  let set = listeners.get(name);
  if (!set) listeners.set(name, (set = new Set()));
  set.add(fn);
  return () => set!.delete(fn);
}

/** A Blob as base64 (no data: prefix), for files the app writes to disk. */
export function blobToBase64(blob: Blob): Promise<string> {
  return new Promise((resolve, reject) => {
    const r = new FileReader();
    r.onload = () => {
      const s = String(r.result);
      resolve(s.slice(s.indexOf(',') + 1));
    };
    r.onerror = () => reject(r.error ?? new Error('Could not read the file data'));
    r.readAsDataURL(blob);
  });
}
