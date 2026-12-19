// Property Capture on Landscape Logics Field's phones: the shared engine (runPropertyCapture, the same code as
// Studio on the web, Windows and the Mac) run in Field's engine page. The iPhone and Android apps start it with
// window.gwPropertyCapture.start(request) and get back every file as it is written (they save them on disk),
// progress snapshots for their native progress screen, and a summary at the end. On-site photos the crew adds
// later go through window.gwPropertyCapture.onsite(), which writes the capture's text files again with them, and
// window.gwPropertyCapture.archive() says where each file goes in the account (the same layout as Studio's).

import { runPropertyCapture, type CoverageLevel } from '@landscapelogics/studio/gis/propertyCapture';
import { healthHeadline } from '@landscapelogics/studio/gis/captureLog';
import { appBuild } from '@landscapelogics/studio/app/buildInfo';
import type { CaptureGenerator, PropertyReport } from '@landscapelogics/studio/gis/captureReport';
import {
  captureTextFiles,
  fieldArchivePlan,
  FieldCaptureTracker,
  fieldCaptureOptions,
  withOnsitePhotos,
  type FieldCaptureProgress,
  type FieldOnsitePhoto,
} from '@landscapelogics/studio/gis/fieldCapture';
import { routeCaptureFiles } from './platform';

export interface PropertyCaptureRequest {
  /** The app's id for this capture; every message carries it. */
  captureId: string;
  /** The address as the crew picked it, and where it is. */
  address: string;
  lat: number;
  lon: number;
  /** Where the location came from ("Field address search", "Phone GPS"). */
  source?: string;
  /** Google Maps key for this capture only (from the mapsKey function); without it the Google sources are skipped. */
  googleKey?: string;
  coverage?: CoverageLevel;
  /** The app and its version; this page adds its own build. */
  generator?: CaptureGenerator;
}

export interface PropertyCaptureSummary {
  address: string;
  resolvedAddress: string;
  lat: number;
  lon: number;
  createdAt: string;
  images: number;
  designFile?: string;
  health?: { score: number; title: string; lines: string[] };
}

export type PropertyCaptureMessage =
  | { type: 'capture.file'; captureId: string; path: string; base64?: string; text?: string }
  | { type: 'capture.progress'; captureId: string; progress: FieldCaptureProgress }
  | { type: 'capture.done'; captureId: string; progress: FieldCaptureProgress; summary?: PropertyCaptureSummary };

type Post = (m: PropertyCaptureMessage) => void;

let running: { id: string; ctl: AbortController } | null = null;

/** The app's own name and version with this page's build (commit and build time). */
function generatorFor(req: PropertyCaptureRequest): CaptureGenerator {
  const page = appBuild();
  return { ...page, ...req.generator, app: req.generator?.app || page?.app || 'Landscape Logics Field', commit: page?.commit, builtAt: page?.builtAt };
}

export async function startPropertyCapture(req: PropertyCaptureRequest, post: Post, preview: (dataUrl: string) => void): Promise<void> {
  running?.ctl.abort();
  const ctl = new AbortController();
  running = { id: req.captureId, ctl };
  const google = !!req.googleKey?.trim();
  const options = { ...fieldCaptureOptions(google), coverage: req.coverage ?? 'standard' };
  const tracker = new FieldCaptureTracker(options, google);
  let lastSent = 0;
  let lastStage: string | null = null;
  const progress = (p: FieldCaptureProgress, force = false) => {
    const now = Date.now();
    if (!force && p.stage === lastStage && now - lastSent < 300) return;
    lastSent = now;
    lastStage = p.stage;
    post({ type: 'capture.progress', captureId: req.captureId, progress: p });
  };
  routeCaptureFiles((path, data) => {
    tracker.file(path);
    post({ type: 'capture.file', captureId: req.captureId, path, ...data });
  }, req.captureId);
  progress(tracker.snapshot('running'), true);
  try {
    const res = await runPropertyCapture({
      match: { id: `field:${req.lat},${req.lon}`, lat: req.lat, lon: req.lon, label: req.address, source: req.source || 'Landscape Logics Field' },
      address: req.address,
      options,
      googleKey: req.googleKey,
      baseFolder: 'Landscape Logics Field',
      generator: generatorFor(req),
      signal: ctl.signal,
      onEvent: (ev) => {
        if (ev.previewDataUrl) preview(ev.previewDataUrl);
        progress(tracker.event(ev));
      },
    });
    const health = healthHeadline(res.log);
    post({
      type: 'capture.done',
      captureId: req.captureId,
      progress: tracker.snapshot('finished'),
      summary: {
        address: res.report.address,
        resolvedAddress: res.report.resolvedAddress,
        lat: res.report.lat,
        lon: res.report.lon,
        createdAt: res.report.createdAt,
        images: res.report.images.length,
        designFile: res.report.designFile,
        health: { score: health.score, title: health.title, lines: health.lines },
      },
    });
  } catch (e) {
    const cancelled = ctl.signal.aborted || (e instanceof DOMException && e.name === 'AbortError');
    const message = e instanceof Error ? e.message : String(e);
    post({ type: 'capture.done', captureId: req.captureId, progress: tracker.snapshot(cancelled ? 'cancelled' : 'failed', cancelled ? undefined : message) });
  } finally {
    routeCaptureFiles(null);
    if (running?.ctl === ctl) running = null;
  }
}

export function cancelPropertyCapture(captureId?: string) {
  if (running && (!captureId || running.id === captureId)) running.ctl.abort();
}

/**
 * The capture's text files (metadata.json, context.md and the capture prompt) written again with its on-site
 * photos, as JSON `{ files }`, or `{ error }`. `metadata` is the capture's metadata.json.
 */
export function onsiteTextFiles(metadata: string, photos: string): string {
  try {
    const report = JSON.parse(metadata) as PropertyReport;
    if (!report || !Array.isArray(report.images)) throw new Error('metadata.json has no image list');
    const list = JSON.parse(photos) as FieldOnsitePhoto[];
    return JSON.stringify({ files: captureTextFiles(withOnsitePhotos(report, Array.isArray(list) ? list : [])) });
  } catch (e) {
    return JSON.stringify({ error: `Couldn't add the on-site photos to the capture: ${e instanceof Error ? e.message : String(e)}` });
  }
}

/**
 * Where a capture goes in the signed-in account (the same folder, manifest and record as Studio's saved captures):
 * JSON `{ folder, files, manifestPath, manifest, record }`, or `{ error }`. `request` is JSON with uid, captureId,
 * address, createdAt, files [{path, size}], uploaded, complete and optionally propertyId and linkedProjectIds;
 * `metadata` is the capture's metadata.json ('' when it has none).
 */
export function archivePlanJson(request: string, metadata: string): string {
  try {
    const req = JSON.parse(request) as Parameters<typeof fieldArchivePlan>[0];
    const report = metadata ? (JSON.parse(metadata) as PropertyReport) : null;
    return JSON.stringify(fieldArchivePlan({ ...req, report: report && Array.isArray(report.images) ? report : null }));
  } catch (e) {
    return JSON.stringify({ error: `Couldn't plan the upload: ${e instanceof Error ? e.message : String(e)}` });
  }
}
