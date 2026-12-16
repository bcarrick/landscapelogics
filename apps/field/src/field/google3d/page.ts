// Landscape Logics Field's Google 3D views page. The iPhone and Android apps are native, so they load this one
// self-contained page (built by `npm run build:google3d` into dist-native/google3d.html) in a WebView and
// let it render Google Photorealistic 3D Tiles with the same code as Studio's Property Capture
// (packages/studio src/gis/google3dTiles.ts and orbit3d.ts). The app starts a capture with
// window.gwGoogle3D.start(request) and gets one message per view back; it writes the JPEGs into the visit.
//
// Messages go to window.webkit.messageHandlers.gw (iOS) or window.GWAndroid.post (Android).
//
// It is also the phones' copy of the shared visit-package writer: window.gwFieldPackage(visitJson, packJson)
// returns the package's text files (metadata.json, context.md, zones.geojson, the design, elevation.json) as
// JSON, from the same code as this web app's export (src/field/files.ts visitPackageText), so the iPhone and
// Android packages match the web one. The app adds the photos, memos and 3D views it lists.
//
// And it runs Property Capture on the phones: window.gwPropertyCapture (../capture/run.ts) runs the same engine
// as Studio and posts every file, progress snapshot and the summary to the app the same way.

import { captureGoogle3DViews } from '@landscapelogics/studio/gis/google3dStudio';
import { visitPackageText, type PackagePack, type PackageVisit } from '../files';
import { describeView3D, google3DNotes, planGoogle3D, type View3DRequest, type View3DMessage } from './plan';
import { archivePlanJson, cancelPropertyCapture, onsiteTextFiles, startPropertyCapture, type PropertyCaptureMessage, type PropertyCaptureRequest } from '../capture/run';

declare global {
  interface Window {
    gwGoogle3D?: { start: (req: View3DRequest) => void; cancel: () => void };
    gwFieldPackage?: (visit: string, pack: string | null) => string;
    gwPropertyCapture?: { start: (req: PropertyCaptureRequest) => void; cancel: (captureId?: string) => void; onsite: (metadata: string, photos: string) => string; archive: (request: string, metadata: string) => string };
    webkit?: { messageHandlers?: { gw?: { postMessage: (m: unknown) => void } } };
    GWAndroid?: { post: (json: string) => void };
  }
}

const preview = document.getElementById('preview') as HTMLImageElement | null;
const status = document.getElementById('status');

function post(m: View3DMessage | PropertyCaptureMessage) {
  if (m.type === 'status' && status) status.textContent = m.message;
  if (window.webkit?.messageHandlers?.gw) window.webkit.messageHandlers.gw.postMessage(m);
  else if (window.GWAndroid) window.GWAndroid.post(JSON.stringify(m));
  else window.parent?.postMessage({ gwGoogle3D: m }, '*');
}

/** WebGL is the one thing this needs from the phone; say so plainly when it's missing. */
function hasWebGL() {
  try {
    const c = document.createElement('canvas');
    return !!(c.getContext('webgl2') || c.getContext('webgl'));
  } catch {
    return false;
  }
}

let controller: AbortController | null = null;

async function start(req: View3DRequest) {
  controller?.abort();
  const ctl = new AbortController();
  controller = ctl;
  if (!req.apiKey) return post({ type: 'done', saved: 0, error: 'Sign in with Google in Field settings to take Google 3D views.', notes: [], sources: [] });
  if (!hasWebGL()) return post({ type: 'done', saved: 0, error: 'This phone’s web view has no WebGL, so it can’t draw Google’s 3D tiles.', notes: [], sources: [] });
  const plan = planGoogle3D(req);
  let saved = 0;
  post({ type: 'status', message: 'Loading Google 3D tiles…' });
  try {
    const res = await captureGoogle3DViews({
      apiKey: req.apiKey,
      lat: req.lat,
      lon: req.lon,
      target: plan.target,
      baseDistance: plan.baseDistance,
      shots: plan.shots,
      fetchBytes: async (url) => {
        const r = await fetch(url, { signal: ctl.signal });
        return { status: r.status, contentType: r.headers.get('content-type') || 'application/octet-stream', bytes: new Uint8Array(await r.arrayBuffer()) };
      },
      signal: ctl.signal,
      tuning: { errorTarget: req.errorTarget ?? 6, maxCacheMB: req.maxCacheMB ?? 220 },
      onStatus: (message) => post({ type: 'status', message }),
      onShot: async (r, shot, i) => {
        if (!r) return;
        saved++;
        if (preview) preview.src = r.dataUrl;
        post({
          type: 'shot',
          index: i,
          total: plan.shots.length,
          ...describeView3D(shot, plan.baseDistance),
          distanceM: r.distanceM,
          camera: r.camera,
          attribution: r.attribution,
          jpegBase64: r.dataUrl.slice(r.dataUrl.indexOf(',') + 1),
        });
        post({ type: 'status', message: `Google 3D view ${i + 1} of ${plan.shots.length} saved` });
      },
    });
    if (res.error) return post({ type: 'done', saved, error: res.error, notes: [], sources: [] });
    post({ type: 'done', saved, ...google3DNotes(plan.target, res.attribution, !!res.lowDetail) });
  } catch (e) {
    const cancelled = e instanceof DOMException && e.name === 'AbortError';
    post({ type: 'done', saved, cancelled, error: cancelled ? 'Cancelled.' : `Google 3D views failed: ${e instanceof Error ? e.message : String(e)}`, notes: [], sources: [] });
  } finally {
    if (controller === ctl) controller = null;
  }
}

window.gwGoogle3D = {
  start: (req) => void start(req),
  cancel: () => controller?.abort(),
};
/** `{ folder, files, media }` as JSON, or `{ error }` when the visit can't be written. */
window.gwFieldPackage = (visit, pack) => {
  try {
    const parsed = JSON.parse(pack ?? 'null') as PackagePack | null;
    return JSON.stringify(visitPackageText(JSON.parse(visit) as PackageVisit, parsed ?? undefined));
  } catch (e) {
    return JSON.stringify({ error: `Couldn't write the visit package: ${e instanceof Error ? e.message : String(e)}` });
  }
};
window.gwPropertyCapture = {
  start: (req) =>
    void startPropertyCapture(
      req,
      (m) => {
        if (m.type === 'capture.progress' && status) status.textContent = m.progress.message;
        post(m);
      },
      (dataUrl) => {
        if (preview) preview.src = dataUrl;
      },
    ),
  cancel: (captureId) => cancelPropertyCapture(captureId),
  onsite: (metadata, photos) => onsiteTextFiles(metadata, photos),
  archive: (request, metadata) => archivePlanJson(request, metadata),
};
post({ type: 'ready' });
