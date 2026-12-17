// Property Capture from Landscape Logics Field (iPhone and Android). The phones run the same engine as Studio
// (runPropertyCapture, in Field's engine page apps/field/src/field/google3d/page.ts) and draw their own native
// progress screen from the snapshots here, with the same stages as Studio's live view (captureProgress.ts).
// Crews can then add their own photos taken at the property: each goes into the capture under onsite/ as a
// Field photo (source FIELD_SOURCE) with its GPS fix, compass heading and time, and context.md, metadata.json
// and the two prompts are written again so the photos lead "Images to attach". Pure, so it can be tested.

import type { CaptureEvent, CaptureOptions } from './propertyCapture';
import {
  advanceStage,
  CAPTURE_STAGES,
  captureImageTitle,
  countInMessage,
  plannedStages,
  stageStates,
  type CaptureStageId,
  type CaptureStageState,
} from './captureProgress';
import {
  BUILD_PROMPT_FILE,
  buildCapturePrompt,
  compass,
  FIELD_SOURCE,
  renderContextMarkdown,
  SURVEY_PROMPT_FILE,
  surveyCapturePrompt,
  type CapturedImage,
  type PropertyReport,
} from './captureReport';
import { addressKey } from './addressLookup';
import {
  MANIFEST_FILE,
  MAX_CAPTURE_FILE_BYTES,
  buildCaptureManifest,
  captureFolderPath,
  contentTypeFor,
  coverPath,
  newCaptureRecord,
  safePropertyId,
  storageNameFor,
  type CaptureManifest,
  type CaptureRecord,
} from '../cloud/captureArchiveModel';

/**
 * What a phone captures: the same sources as Studio on the web. LiDAR needs the desktop app, and the Google
 * sources need Google access (a signed-in member), so they're off when the phone isn't signed in.
 */
export function fieldCaptureOptions(google: boolean): CaptureOptions {
  return {
    siteInfo: true,
    lidar: false,
    aerial: true,
    usgsAerial: true,
    osmMap: true,
    streetView: google,
    googleSatellite: google,
    google3d: google,
    coverage: 'standard',
  };
}

export type FieldCapturePhase = 'running' | 'finished' | 'cancelled' | 'failed';

/** What the phone's progress screen shows, sent with every capture event. */
export interface FieldCaptureProgress {
  phase: FieldCapturePhase;
  done: number;
  total: number;
  /** 0 to 100. */
  percent: number;
  message: string;
  /** The background LiDAR line, when there is one. */
  background?: string;
  stage: CaptureStageId | null;
  stages: Array<{ id: CaptureStageId; label: string; detail: string; state: CaptureStageState }>;
  /** "7 of 44" in the current message, for the active stage. */
  count?: { n: number; of: number };
  /** Images saved so far, and the latest one with a readable name. */
  images: number;
  lastFile?: string;
  lastTitle?: string;
  elapsedMs: number;
  error?: string;
}

const IMAGE = /\.(jpe?g|png|webp)$/i;

/** Follows a capture's events into the snapshots the phones draw. */
export class FieldCaptureTracker {
  private readonly planned: Set<CaptureStageId>;
  private stage: CaptureStageId | null = null;
  private done = 0;
  private total = 1;
  private message = 'Starting…';
  private background: string | undefined;
  private readonly files = new Set<string>();
  private lastFile: string | undefined;

  constructor(
    options: CaptureOptions,
    google: boolean,
    private readonly startedAt = Date.now(),
    private readonly now: () => number = Date.now,
  ) {
    this.planned = plannedStages(options, google);
  }

  /** A file the engine wrote; images count toward the gallery. */
  file(path: string): void {
    if (!IMAGE.test(path)) return;
    this.files.add(path);
    this.lastFile = path;
  }

  event(ev: CaptureEvent): FieldCaptureProgress {
    this.done = ev.done;
    this.total = Math.max(1, ev.total);
    if (ev.message) this.message = ev.message;
    this.background = ev.background;
    this.stage = advanceStage(this.stage, ev.message);
    if (ev.file) this.file(ev.file);
    return this.snapshot('running');
  }

  snapshot(phase: FieldCapturePhase, error?: string): FieldCaptureProgress {
    const states = stageStates(this.planned, this.stage, phase);
    const finished = phase === 'finished';
    const done = finished ? this.total : Math.min(this.done, this.total);
    return {
      phase,
      done,
      total: this.total,
      percent: Math.round((100 * done) / this.total),
      message: finished ? 'Capture finished' : phase === 'cancelled' ? 'Capture stopped' : phase === 'failed' ? (error ?? 'Capture failed') : this.message,
      background: this.background,
      stage: this.stage,
      stages: CAPTURE_STAGES.map((s) => ({ ...s, state: states[s.id] })),
      count: phase === 'running' ? (countInMessage(this.message) ?? undefined) : undefined,
      images: this.files.size,
      lastFile: this.lastFile,
      lastTitle: this.lastFile ? captureImageTitle(this.lastFile) : undefined,
      elapsedMs: Math.max(0, this.now() - this.startedAt),
      error,
    };
  }
}

/** A photo taken at the property, as the phones keep it (the same fields as a visit photo). */
export interface FieldOnsitePhoto {
  /** Its path in the capture: onsite/onsite_01_h123.jpg (onsiteFileName). */
  file: string;
  /** When it was taken, in ms since 1970. */
  created: number;
  /** The phone's GPS fix: point is [lon, lat], accuracy in meters. */
  fix?: { point: [number, number]; accuracy: number; altitude?: number; time?: number } | null;
  /** Compass heading the camera faced and how far it looked down, in degrees, from the phone's sensors. */
  heading?: number | null;
  lookDown?: number | null;
  /** "true" or "magnetic" north. */
  reference?: string | null;
  note?: string | null;
}

/** The on-site photo's file name: numbered in the order taken, with its heading when the compass had one. */
export function onsiteFileName(index: number, heading?: number | null): string {
  const n = String(Math.max(1, Math.round(index))).padStart(2, '0');
  const h = heading != null && Number.isFinite(heading) ? `_h${String(Math.round(((heading % 360) + 360) % 360) % 360).padStart(3, '0')}` : '';
  return `onsite/onsite_${n}${h}.jpg`;
}

const finite = (v: unknown): v is number => typeof v === 'number' && Number.isFinite(v);

/** An on-site photo as a capture image. */
export function onsiteImage(photo: FieldOnsitePhoto): CapturedImage {
  const heading = finite(photo.heading) ? ((photo.heading % 360) + 360) % 360 : undefined;
  const point = photo.fix?.point;
  const gps: [number, number] | undefined = point && finite(point[0]) && finite(point[1]) ? [point[1], point[0]] : undefined;
  const taken = new Date(photo.created);
  const facing = heading != null ? `, facing ${compass(heading)}` : '';
  return {
    file: photo.file,
    source: FIELD_SOURCE,
    kind: 'street',
    description: `Photo taken on site with Landscape Logics Field${facing}${photo.note ? `: ${photo.note.trim()}` : ''}`,
    headingDeg: heading != null ? Math.round(heading * 10) / 10 : undefined,
    lookDownDeg: finite(photo.lookDown) ? Math.round(photo.lookDown * 10) / 10 : undefined,
    key: true,
    onsite: true,
    gps,
    gpsAccuracyM: gps && finite(photo.fix?.accuracy) ? Math.round(photo.fix!.accuracy * 10) / 10 : undefined,
    takenAt: Number.isNaN(taken.getTime()) ? undefined : taken.toISOString(),
    note: photo.note?.trim() || undefined,
  };
}

const ONSITE_SOURCE = 'On-site photos: Landscape Logics Field (phone camera, GPS and compass)';
const ONSITE_NOTE =
  'On-site photos (onsite/) were taken at the property with Landscape Logics Field after the map capture. Their headings come from the phone compass, which can be off by 10° or more near cars and metal.';

/** The report with these on-site photos in place of any it had, after the map images. */
export function withOnsitePhotos(report: PropertyReport, photos: FieldOnsitePhoto[]): PropertyReport {
  const images = report.images.filter((im) => !im.onsite);
  const onsite = [...photos].sort((a, b) => a.created - b.created).map(onsiteImage);
  const sources = report.sources.filter((s) => s !== ONSITE_SOURCE);
  const notes = report.notes.filter((n) => n !== ONSITE_NOTE);
  if (onsite.length) {
    sources.push(ONSITE_SOURCE);
    notes.push(ONSITE_NOTE);
  }
  return { ...report, images: [...images, ...onsite], sources, notes };
}

/** The capture's text files that change with its images, written the same way the engine writes them. */
export function captureTextFiles(report: PropertyReport): Record<string, string> {
  return {
    'metadata.json': JSON.stringify(report, null, 2),
    'context.md': renderContextMarkdown(report),
    [SURVEY_PROMPT_FILE]: surveyCapturePrompt(report),
    [BUILD_PROMPT_FILE]: buildCapturePrompt(report),
  };
}

// ------------------------------------------------------------------ saving to the account

/** One file the phone uploads: where it goes in Storage and with what content type. */
export interface FieldArchiveFile {
  path: string;
  storageName: string;
  storagePath: string;
  contentType: string;
  size: number;
}

/** Everything a phone needs to save a capture the same way Studio does (cloud/captureArchive.ts). */
export interface FieldArchivePlan {
  folder: string;
  files: FieldArchiveFile[];
  manifestPath: string;
  manifest: CaptureManifest;
  record: CaptureRecord;
}

/**
 * The account copy of a Field capture, in the same Storage folder, manifest and Firestore record as a capture from
 * Studio, so the Site tab's Capture data panel lists it (by address, or by the linked project). On-site photos come
 * first so they lead the gallery. The phone uploads the files, then the manifest, then writes the record with
 * `uploaded` files counted. Storage names are stable when more on-site photos are added later.
 */
export function fieldArchivePlan(input: {
  uid: string;
  captureId: string;
  propertyId?: string;
  linkedProjectIds?: string[];
  address: string;
  createdAt: number;
  files: { path: string; size: number }[];
  report?: PropertyReport | null;
  uploaded?: number;
  complete?: boolean;
  now?: number;
}): FieldArchivePlan {
  const propertyId = safePropertyId(input.propertyId, input.captureId);
  const folder = captureFolderPath(input.uid, propertyId, input.captureId);
  const keep = input.files.filter((f) => f.size > 0 && f.size <= MAX_CAPTURE_FILE_BYTES && f.path !== MANIFEST_FILE);
  const ordered = [...keep].sort((a, b) => {
    const onsite = Number(b.path.startsWith('onsite/')) - Number(a.path.startsWith('onsite/'));
    return onsite || (a.path < b.path ? -1 : a.path > b.path ? 1 : 0);
  });
  const taken = new Set<string>();
  const files = ordered.map((f) => {
    const storageName = storageNameFor(f.path, taken);
    return { path: f.path, storageName, storagePath: `${folder}/${storageName}`, contentType: contentTypeFor(f.path), size: f.size };
  });
  const savedAt = new Date(input.now ?? Date.now());
  const manifest = buildCaptureManifest({ captureId: input.captureId, propertyId, files, report: input.report, address: input.address, savedAt });
  const onsite = files.find((f) => f.path.startsWith('onsite/'));
  const cover = onsite?.path ?? coverPath(files.map((f) => f.path), input.report ?? undefined);
  const record = newCaptureRecord({
    id: input.captureId,
    propertyId,
    propertyIds: input.linkedProjectIds ?? [],
    address: input.report?.address || input.address,
    addressKey: addressKey(input.report?.address || input.address),
    createdAt: input.createdAt,
    fileCount: files.length,
    totalBytes: files.reduce((n, f) => n + f.size, 0),
    coverFile: files.find((f) => f.path === cover)?.storageName ?? '',
    now: savedAt.getTime(),
  });
  const uploaded = Math.max(0, Math.min(files.length, input.uploaded ?? 0));
  record.uploadedCount = uploaded;
  record.status = uploaded >= files.length ? 'complete' : input.complete ? 'partial' : 'uploading';
  return { folder, files, manifestPath: `${folder}/${MANIFEST_FILE}`, manifest, record };
}
