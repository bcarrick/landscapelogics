// What the Property Capture window shows while a capture runs: which stage the capture is in, which gallery group a
// saved image belongs to, and readable names for the files. Pure helpers so the stepper and gallery can be tested
// without a browser. Stages follow the order runPropertyCapture works in (propertyCapture.ts, steps 1 to 10).

import type { CaptureOptions } from './propertyCapture';

export type CaptureStageId = 'site' | 'aerial' | 'street' | 'orbit' | 'finish';
export type CaptureStageState = 'pending' | 'active' | 'done' | 'skipped';

export interface CaptureStage {
  id: CaptureStageId;
  label: string;
  /** One line under the label: what this stage collects. */
  detail: string;
}

export const CAPTURE_STAGES: readonly CaptureStage[] = [
  { id: 'site', label: 'Site & records', detail: 'Outline, parcel, terrain' },
  { id: 'aerial', label: 'Aerials & maps', detail: 'Esri, USGS, Google, OSM' },
  { id: 'street', label: 'Street level', detail: 'Street View & close-ups' },
  { id: 'orbit', label: '3D views', detail: 'Photorealistic orbit' },
  { id: 'finish', label: 'Boards & design', detail: 'Trees, boards, design' },
];

const STAGE_ORDER: Record<CaptureStageId, number> = { site: 0, aerial: 1, street: 2, orbit: 3, finish: 4 };

/** The stages a capture with these options will run. Google stages need Google access (a signed-in member). */
export function plannedStages(options: Pick<CaptureOptions, 'siteInfo' | 'aerial' | 'usgsAerial' | 'osmMap' | 'googleSatellite' | 'streetView' | 'google3d'>, google: boolean): Set<CaptureStageId> {
  const planned = new Set<CaptureStageId>();
  if (options.siteInfo) planned.add('site');
  if (options.aerial || options.usgsAerial || options.osmMap || (options.googleSatellite && google)) planned.add('aerial');
  if (options.streetView && google) planned.add('street');
  if (options.google3d && google) planned.add('orbit');
  planned.add('finish');
  return planned;
}

/**
 * The stage a status message belongs to, or null for messages that say nothing about the stage ("Starting capture…").
 * The later steps that also take photos (tree photos, wall rulers, boards) count as the last stage, so the stepper
 * never walks backwards once the 3D views are done.
 */
export function stageOfMessage(message: string): CaptureStageId | null {
  const m = message.trim();
  if (!m) return null;
  if (/lidar analysis|numbering the trees|numbered the plants|\btrees?\b|wall ruler|\bboard\b|image quality|contact sheet|\bdesign\b/i.test(m)) return 'finish';
  if (/\b3D\b/.test(m)) return 'orbit';
  if (/aerial|satellite|street map|orthoimagery/i.test(m)) return 'aerial';
  if (/street view|panorama|close-?up|house number|^read .+ on /i.test(m)) return 'street';
  if (/usa structures|openstreetmap|parcel|3dep|terrain|building/i.test(m)) return 'site';
  return null;
}

/** Moves the current stage forward only: a message from an earlier stage doesn't pull it back. */
export function advanceStage(current: CaptureStageId | null, message: string): CaptureStageId | null {
  const next = stageOfMessage(message);
  if (!next) return current;
  if (!current) return next;
  return STAGE_ORDER[next] > STAGE_ORDER[current] ? next : current;
}

/** Each stage's state for the stepper. */
export function stageStates(
  planned: Set<CaptureStageId>,
  current: CaptureStageId | null,
  phase: 'running' | 'finished' | 'cancelled' | 'failed',
): Record<CaptureStageId, CaptureStageState> {
  const out = {} as Record<CaptureStageId, CaptureStageState>;
  const at = current ? STAGE_ORDER[current] : -1;
  for (const s of CAPTURE_STAGES) {
    const i = STAGE_ORDER[s.id];
    if (!planned.has(s.id)) out[s.id] = 'skipped';
    else if (phase === 'finished') out[s.id] = 'done';
    else if (i < at) out[s.id] = 'done';
    else if (i === at) out[s.id] = phase === 'running' ? 'active' : 'pending';
    else out[s.id] = 'pending';
  }
  return out;
}

export type GalleryGroup = 'onsite' | 'aerial' | 'street' | 'orbit' | 'boards' | 'other';

export const GALLERY_GROUPS: ReadonlyArray<{ id: GalleryGroup; label: string }> = [
  { id: 'onsite', label: 'On site' },
  { id: 'aerial', label: 'Aerial & maps' },
  { id: 'street', label: 'Street level' },
  { id: 'orbit', label: '3D views' },
  { id: 'boards', label: 'Boards & sheets' },
  { id: 'other', label: 'Other' },
];

/** The gallery group of a saved file, from its folder in the capture. */
export function galleryGroupOf(file: string): GalleryGroup {
  const f = file.replace(/\\/g, '/');
  if (/^onsite\//.test(f)) return 'onsite';
  if (/^(aerial|maps)\//.test(f)) return 'aerial';
  if (/^street-level\//.test(f)) return 'street';
  if (/^3d-orbit\//.test(f)) return 'orbit';
  if (/^boards\//.test(f) || /contact_sheet/.test(f)) return 'boards';
  return 'other';
}

const compass = (deg: number) => ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'][Math.round((((deg % 360) + 360) % 360) / 45) % 8];
const cap = (s: string) => s.charAt(0).toUpperCase() + s.slice(1);

/** A readable name for a captured file: "Yard view from the SW", "Street View 3 facing E", "Zone front board". */
export function captureImageTitle(file: string): string {
  const name = (file.replace(/\\/g, '/').split('/').pop() ?? file).replace(/\.(jpe?g|png|webp)$/i, '');
  const orbit = /^orbit_([a-z-]+)_d\d+_tilt(\d+)_h(\d+)$/.exec(name);
  if (orbit) {
    const ring = orbit[1] === 'yard-low' ? 'Low yard' : cap(orbit[1]);
    // The camera sits opposite its heading: a camera looking north stands south of the house.
    return `${ring} view from the ${compass(Number(orbit[3]) + 180)}`;
  }
  const onsite = /^onsite_(\d+)(?:_h(\d+))?/.exec(name);
  if (onsite) return `On-site photo ${Number(onsite[1])}${onsite[2] ? ` facing ${compass(Number(onsite[2]))}` : ''}`;
  const street = /^streetview_(\d+)_h(\d+)/.exec(name);
  if (street) return `Street View ${Number(street[1])} facing ${compass(Number(street[2]))}`;
  const sheet = /^contact_sheet_(.+)$/.exec(name);
  if (sheet) return `${cap(sheet[1].replace(/_/g, ' ').replace(/\b3d\b/, '3D'))} contact sheet`;
  return cap(name.replace(/[_-]+/g, ' ').replace(/\b3d\b/gi, '3D').replace(/\bosm\b/gi, 'OSM').replace(/\busgs\b/gi, 'USGS').trim());
}

/** "7 of 44" in a status message, for the active stage's own count. */
export function countInMessage(message: string): { n: number; of: number } | null {
  const m = /(\d+) of (\d+)/.exec(message);
  if (!m) return null;
  const n = Number(m[1]);
  const of = Number(m[2]);
  return of > 0 && n <= of ? { n, of } : null;
}

/** Elapsed time as "42 s" under a minute, then "3:07" or "1:02:09". */
export function formatElapsed(ms: number): string {
  const s = Math.max(0, Math.floor(ms / 1000));
  if (s < 60) return `${s} s`;
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  const ss = String(s % 60).padStart(2, '0');
  return h ? `${h}:${String(m).padStart(2, '0')}:${ss}` : `${m}:${ss}`;
}
