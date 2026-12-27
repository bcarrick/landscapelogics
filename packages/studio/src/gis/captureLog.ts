// Capture diagnostics: a log of every source a Property Capture tried, what each one returned (or the
// whole error), how good the saved images look, and what a better capture would have had. The engine
// (propertyCapture.ts) writes it next to context.md as capture-log.json (for scripts and comparing
// captures over time: `npm run capture:health`) and capture-log.md (for a person). context.md gets only
// the short "what this capture is missing" lines that change how the assistant should read the images.

import { inlineText, type PropertyReport } from './captureReport';
import { googleSetupSteps, type GoogleApi } from './googleSetup';

export const CAPTURE_LOG_JSON = 'capture-log.json';
export const CAPTURE_LOG_MD = 'capture-log.md';

/**
 * ok: worked. partial: worked with something missing (some tiles, some photos, a fallback).
 * failed: was asked for and got nothing. skipped: was asked for but couldn't run (no key, nothing to aim at).
 * off: not selected in the capture options.
 */
export type SourceStatus = 'ok' | 'partial' | 'failed' | 'skipped' | 'off';

export interface RequestRecord {
  /** The URL with any key or token replaced by "…". */
  url: string;
  status?: number | string;
  ms: number;
  bytes?: number;
  /** The network error, or the server's error text (Google's reason, an error page) in one line. */
  error?: string;
}

export interface SourceAttempt {
  id: string;
  name: string;
  status: SourceStatus;
  detail?: string;
  /** The whole error, not cut to fit a note. */
  error?: string;
  ms: number;
  images: string[];
  /** Failed requests all, successful ones up to 40 (`requestCount` has the total). */
  requests: RequestRecord[];
  requestCount?: number;
  tiles?: { loaded: number; total: number; failures: Record<string, number>; zoom?: number; mpp?: number };
}

export type ImageVerdict = 'ok' | 'soft' | 'dark' | 'partly blank' | 'blank';

export interface ImageCheck {
  file: string;
  width: number;
  height: number;
  /** 0–255. */
  meanLuma: number;
  /** Standard deviation of luma, 0–255. */
  contrast: number;
  /** Mean luma step between neighboring pixels at full resolution; blurry imagery is low. */
  sharpness: number;
  /** Share of the image in flat, featureless blocks (missing tiles, "no imagery" placeholders, fill). */
  blankShare: number;
  /** Rough share of dark green (tree canopy) pixels, for aerials. */
  canopyShare: number;
  verdict: ImageVerdict;
}

export type Impact = 'high' | 'medium' | 'low';

export interface Opportunity {
  impact: Impact;
  /** What was missed, in one sentence. */
  what: string;
  /** How to get it next time. */
  fix?: string;
  source?: string;
}

export interface CaptureLog {
  version: 1;
  address: string;
  createdAt: string;
  updatedAt: string;
  /** "Landscape Logics for Windows 0.3.0, build 412, commit abc1234" (generatorLabel). */
  app: string;
  options: Record<string, unknown>;
  /** Whether a Google key was there; the key itself is never logged. */
  googleKey: 'none' | 'set';
  /** Sources the hosting app plugged in (the Mac's Apple sources). */
  hostSources: string[];
  sources: SourceAttempt[];
  imageChecks: ImageCheck[];
  opportunities: Opportunity[];
  /** 0–100: 100 less the missed opportunities (high 12, medium 6, low 2). */
  score: number;
  summary: { ok: number; partial: number; failed: number; skipped: number; off: number; images: number; requests: number; seconds: number };
}

/** Replaces keys, tokens and signatures in a URL with "…", and keeps it to a readable length. */
export function redactUrl(url: string): string {
  const s = String(url).replace(/([?&](?:key|token|session|signature|access_token|apikey|api_key)=)[^&#]*/gi, '$1…');
  return s.length > 400 ? `${s.slice(0, 399)}…` : s;
}

/** Stats for one image from its RGBA pixels (any size; the engine passes a ≤384 px copy). */
export function imageStats(px: Uint8ClampedArray | Uint8Array, w: number, h: number): Omit<ImageCheck, 'file' | 'width' | 'height' | 'verdict'> {
  const n = w * h;
  if (!n) return { meanLuma: 0, contrast: 0, sharpness: 0, blankShare: 1, canopyShare: 0 };
  const luma = new Float32Array(n);
  let sum = 0;
  let canopy = 0;
  for (let i = 0; i < n; i++) {
    const r = px[i * 4];
    const g = px[i * 4 + 1];
    const b = px[i * 4 + 2];
    const l = 0.299 * r + 0.587 * g + 0.114 * b;
    luma[i] = l;
    sum += l;
    if (g > r + 6 && g >= b && l < 105) canopy++;
  }
  const mean = sum / n;
  let varSum = 0;
  for (let i = 0; i < n; i++) varSum += (luma[i] - mean) ** 2;
  let grad = 0;
  let gradN = 0;
  for (let y = 0; y < h - 1; y++) {
    for (let x = 0; x < w - 1; x++) {
      const i = y * w + x;
      grad += Math.abs(luma[i + 1] - luma[i]) + Math.abs(luma[i + w] - luma[i]);
      gradN += 2;
    }
  }
  // Flat 8×8 blocks: missing tiles, fill color, "map data not yet available" placeholders.
  let blocks = 0;
  let flat = 0;
  for (let by = 0; by + 8 <= h; by += 8) {
    for (let bx = 0; bx + 8 <= w; bx += 8) {
      let s = 0;
      let s2 = 0;
      for (let y = by; y < by + 8; y++) {
        for (let x = bx; x < bx + 8; x++) {
          const l = luma[y * w + x];
          s += l;
          s2 += l * l;
        }
      }
      const m = s / 64;
      if (s2 / 64 - m * m < 2.5) flat++;
      blocks++;
    }
  }
  const round = (v: number, d = 2) => Math.round(v * 10 ** d) / 10 ** d;
  return {
    meanLuma: round(mean, 1),
    contrast: round(Math.sqrt(varSum / n), 1),
    sharpness: round(gradN ? grad / gradN : 0, 1),
    blankShare: round(blocks ? flat / blocks : 0),
    canopyShare: round(canopy / n),
  };
}

/** Below this full-resolution sharpness an image reads as blurry (photos of yards run about 8–25). */
export const SOFT_SHARPNESS = 4;

export function imageVerdict(s: Pick<ImageCheck, 'meanLuma' | 'sharpness' | 'blankShare'>): ImageVerdict {
  if (s.blankShare > 0.6) return 'blank';
  if (s.blankShare > 0.15) return 'partly blank';
  if (s.meanLuma < 45) return 'dark';
  if (s.sharpness < SOFT_SHARPNESS) return 'soft';
  return 'ok';
}

/** One source while it runs. Say how it ended with ok/partial/fail/skip; one left open counts as failed. */
export class SourceRun {
  private readonly started: number;
  private ended = false;
  constructor(
    readonly attempt: SourceAttempt,
    private readonly now: () => number,
  ) {
    this.started = now();
  }
  /** Times a request and records it; a thrown error is recorded and thrown again. */
  async request<T extends { status: number | string }>(url: string, run: () => Promise<T>, errorOf?: (r: T) => string, sizeOf?: (r: T) => number): Promise<T> {
    const t0 = this.now();
    try {
      const r = await run();
      const failed = typeof r.status === 'number' ? r.status < 200 || r.status >= 300 : r.status !== 'OK' && r.status !== 'ZERO_RESULTS';
      this.attempt.requestCount = (this.attempt.requestCount ?? 0) + 1;
      if (!failed && this.attempt.requests.filter((x) => !x.error).length >= 40) return r;
      this.attempt.requests.push({
        url: redactUrl(url),
        status: r.status,
        ms: Math.round(this.now() - t0),
        bytes: sizeOf?.(r),
        error: failed ? inlineText(errorOf?.(r) ?? '', 2000) || undefined : undefined,
      });
      return r;
    } catch (e) {
      this.attempt.requestCount = (this.attempt.requestCount ?? 0) + 1;
      this.attempt.requests.push({ url: redactUrl(url), ms: Math.round(this.now() - t0), error: inlineText(e instanceof Error ? e.message : String(e), 2000) || 'network error' });
      throw e;
    }
  }
  image(file: string) {
    if (!this.attempt.images.includes(file)) this.attempt.images.push(file);
  }
  tiles(t: NonNullable<SourceAttempt['tiles']>) {
    this.attempt.tiles = t;
  }
  ok(detail?: string) {
    this.end('ok', detail);
  }
  partial(detail: string, error?: string) {
    this.end('partial', detail, error);
  }
  fail(detail: string, error?: string) {
    this.end('failed', detail, error);
  }
  skip(detail: string) {
    this.end('skipped', detail);
  }
  /** Ends it from what it got: ok with images, failed without. */
  settle(detail?: string) {
    if (this.ended) return;
    if (this.attempt.images.length) this.ok(detail);
    else this.fail(detail ?? 'Nothing was saved.');
  }
  get done() {
    return this.ended;
  }
  private end(status: SourceStatus, detail?: string, error?: string) {
    this.attempt.status = status;
    if (detail) this.attempt.detail = inlineText(detail, 600);
    if (error) this.attempt.error = inlineText(error, 4000);
    this.attempt.ms = Math.round(this.now() - this.started);
    this.ended = true;
  }
}

/** What the rules for missed opportunities look at besides the log itself. */
export interface CaptureFacts {
  report: Pick<PropertyReport, 'images' | 'footprint' | 'parcelOutline' | 'lidar' | 'osmLookupError'>;
  options: {
    streetView?: boolean;
    googleSatellite?: boolean;
    google3d?: boolean;
    lidar?: boolean;
    closeups?: boolean;
    treePhotos?: boolean;
    coverage?: string;
  };
  /** Google 3D views were saved before every detailed tile loaded. */
  views3dLowDetail?: boolean;
  /** The year this capture ran, for judging Street View dates. */
  year?: number;
}

const PENALTY: Record<Impact, number> = { high: 12, medium: 6, low: 2 };

/** How much each source matters to building the yard, when it fails without a more specific rule. */
const SOURCE_IMPACT: Record<string, Impact> = {
  'site.outline': 'high',
  'site.parcel': 'medium',
  'site.terrain': 'low',
  'site.osm': 'medium',
  lidar: 'high',
  'aerial.esri': 'high',
  'aerial.esri_closeup': 'medium',
  'aerial.usgs': 'low',
  'aerial.google_satellite': 'medium',
  'aerial.google_closeup': 'low',
  'map.osm': 'low',
  'street.streetview': 'high',
  'street.closeups': 'medium',
  'street.trees': 'medium',
  'views3d.google': 'high',
  design: 'high',
};

const GOOGLE_API: Record<string, GoogleApi> = {
  'aerial.google_satellite': 'Maps Static API',
  'aerial.google_closeup': 'Maps Static API',
  'street.streetview': 'Street View Static API',
  'street.closeups': 'Street View Static API',
  'street.trees': 'Street View Static API',
  'views3d.google': 'Map Tiles API',
};

/** A Google refusal (key, API or billing setup) in a source's requests: 401/403 or REQUEST_DENIED. */
function googleRefusal(s: SourceAttempt): RequestRecord | undefined {
  if (!GOOGLE_API[s.id]) return undefined;
  return s.requests.find((r) => r.status === 401 || r.status === 403 || r.status === 'REQUEST_DENIED');
}

/** Point-cloud USGS LiDAR (Python) runs in the desktop apps only. Web and Field captures cannot tick it. */
export function captureHasPointCloudLidar(app: string | undefined): boolean {
  if (!app) return true;
  return !/Landscape Logics (Web|Field)\b/.test(app);
}

/** The missed opportunities in a capture, most important first. */
export function findOpportunities(log: Pick<CaptureLog, 'sources' | 'imageChecks' | 'googleKey' | 'hostSources'> & { app?: string }, facts: CaptureFacts): Opportunity[] {
  const out: Opportunity[] = [];
  const add = (o: Opportunity) => {
    if (!out.some((x) => x.what === o.what)) out.push(o);
  };
  const handled = new Set<string>();

  // Google setup: one line per refused API, with the fix.
  const refusedApis = new Map<GoogleApi, { sources: string[]; rec: RequestRecord }>();
  for (const s of log.sources) {
    const rec = googleRefusal(s);
    if (!rec) continue;
    const api = GOOGLE_API[s.id];
    const entry = refusedApis.get(api) ?? { sources: [], rec };
    entry.sources.push(s.name);
    refusedApis.set(api, entry);
    handled.add(s.id);
  }
  for (const [api, { sources, rec }] of refusedApis) {
    add({
      impact: 'high',
      what: `Google refused the ${api} (${rec.status}${rec.error ? `: ${inlineText(rec.error, 200)}` : ''}), so ${sources.join(' and ')} ${sources.length > 1 ? 'are' : 'is'} missing.`,
      fix: googleSetupSteps(api),
      source: api,
    });
  }

  if (log.googleKey === 'none' && (facts.options.streetView || facts.options.google3d || facts.options.googleSatellite)) {
    add({
      impact: 'high',
      what: 'Google access was off (signed out, or no Google key on the server), so there are no Street View photos, Google satellite view or Google 3D views: the assistant has to name plants and read the yard from aerials alone.',
      fix: 'Sign in with Google (Landscape Logics access list), then capture again. Google sources come with the sign-in.',
    });
  } else if (log.googleKey === 'none') {
    add({
      impact: 'high',
      what: 'No Google access and no Google sources: street-level photos and 3D views are the best way to see the yard, and this capture has neither.',
      fix: 'Sign in with Google and turn on Street View and Google 3D views.',
    });
  }

  const hasHostAerial = log.hostSources.some((id) => /aerial|satellite/i.test(id));
  if (log.googleKey !== 'none' && !facts.options.googleSatellite && !hasHostAerial) {
    add({
      impact: 'medium',
      what: 'Google Satellite was turned off although a Google key was set; it is often sharper and newer than the Esri aerial.',
      fix: 'Tick "Google Static Satellite" in the capture window (it is on by default from this build on).',
      source: 'aerial.google_satellite',
    });
  }
  if (log.googleKey !== 'none' && !facts.options.streetView) {
    add({ impact: 'high', what: 'Street View was turned off: there are no street-level photos to name plants and read the house from.', fix: 'Tick Google Street View.' });
  }
  if (log.googleKey !== 'none' && !facts.options.google3d && !log.hostSources.some((id) => /flyover/i.test(id))) {
    add({ impact: 'medium', what: 'Google 3D views were turned off: the back yard has no view except the aerials.', fix: 'Tick Google 3D views (needs the Map Tiles API on the key).' });
  }
  if (!facts.options.lidar) {
    if (captureHasPointCloudLidar(log.app)) {
      add({
        impact: 'high',
        what: 'USGS LiDAR was off: trees have no measured positions or heights, so there are no plant IDs, tree photos, numbered aerial or zone boards.',
        fix: 'Tick USGS LiDAR (sets up Python once; US only).',
      });
    } else {
      add({
        impact: 'low',
        what: 'Point-cloud USGS LiDAR (measured tree positions and heights) runs only in Landscape Logics for Windows and Mac. This web capture estimated trees from aerials and photos.',
        fix: 'For measured trees, roof planes and a point cloud, capture again in the Windows or Mac app with USGS LiDAR on.',
      });
    }
  }
  if (facts.options.streetView && facts.options.closeups === false) {
    add({ impact: 'medium', what: 'Street View close-ups were off, so no aimed shots of the beds, front and side yards and no wall rulers.', fix: 'Leave close-ups on.' });
  }
  if (facts.options.streetView && facts.options.treePhotos === false) {
    add({ impact: 'medium', what: 'Tree photos were off, so species have to be guessed from wide shots.', fix: 'Leave tree photos on.' });
  }
  if (facts.options.coverage === 'quick') {
    add({ impact: 'low', what: 'Coverage was Quick: fewer Street View panoramas and 3D views.', fix: 'Use Standard or Detailed for a property you will build.' });
  }

  // Failures without a specific rule above.
  for (const s of log.sources) {
    if (handled.has(s.id)) continue;
    if (s.status === 'failed' || s.status === 'partial' || (s.status === 'skipped' && !/no (google )?api key/i.test(s.detail ?? ''))) {
      const impact = SOURCE_IMPACT[s.id] ?? 'low';
      const lower = s.status === 'partial' ? (impact === 'high' ? 'medium' : 'low') : impact;
      add({
        impact: lower,
        what: `${s.name} ${s.status === 'partial' ? 'was incomplete' : s.status === 'skipped' ? "couldn't run" : 'failed'}${s.detail ? `: ${inlineText(s.detail, 240)}` : '.'}`,
        fix: s.status === 'failed' && s.requests.some((r) => r.status === undefined) ? 'A network error: capture again, or check the connection and any firewall.' : undefined,
        source: s.id,
      });
    }
  }

  if (!facts.report.footprint) {
    add({ impact: 'high', what: 'No building outline was found, so the house in the design is a placeholder.', fix: 'Pick the house on the capture map, then capture again.' });
  }
  if (facts.report.osmLookupError) {
    add({ impact: 'medium', what: 'OpenStreetMap was unreachable, so roads, fences and mapped trees are missing.', fix: 'Capture again in a few minutes (its servers are often busy).' });
  }

  // Image quality.
  const soft = log.imageChecks.filter((c) => c.verdict !== 'ok');
  for (const c of soft.slice(0, 6)) {
    add({
      impact: c.verdict === 'blank' ? 'medium' : 'low',
      what: `\`${c.file}\` looks ${c.verdict}${c.verdict === 'soft' ? ` (sharpness ${c.sharpness})` : c.verdict.includes('blank') ? ` (${Math.round(c.blankShare * 100)}% featureless)` : ''}.`,
      fix: c.file.includes('esri') ? 'Esri has no sharper imagery here at this zoom; Google Satellite or a state orthoimagery service may.' : undefined,
      source: c.file,
    });
  }
  const closeAerial = log.imageChecks.find((c) => c.file.endsWith('esri_closeup.jpg')) ?? log.imageChecks.find((c) => c.file.includes('aerial/'));
  if (closeAerial && closeAerial.canopyShare >= 0.5) {
    add({
      impact: 'medium',
      what: `Tree canopy covers about ${Math.round(closeAerial.canopyShare * 100)}% of \`${closeAerial.file}\`, so beds, lawn edges and paths under the trees are hidden from above.`,
      fix: 'Leaf-off aerials (taken in early spring; many states publish them, NY through its GIS clearinghouse) and Field photos from the yard would show the ground.',
    });
  }

  // Street View age.
  const year = facts.year ?? new Date().getFullYear();
  const dates = facts.report.images.filter((im) => im.source === 'Google Street View' && im.date).map((im) => im.date as string);
  if (dates.length) {
    const newest = dates.sort().at(-1)!;
    const age = year - Number(newest.slice(0, 4));
    if (age >= 4) {
      add({
        impact: age >= 7 ? 'medium' : 'low',
        what: `The newest Street View panorama is from ${newest}, ${age} years old: plantings may have changed since.`,
        fix: 'A Field visit with phone photos would show the yard as it is now.',
      });
    }
  }
  if (facts.views3dLowDetail) {
    add({ impact: 'low', what: 'Some Google 3D views were saved before every detailed tile loaded.', fix: 'Capture again on a faster connection.' });
  }

  const order: Record<Impact, number> = { high: 0, medium: 1, low: 2 };
  return out.sort((a, b) => order[a.impact] - order[b.impact]);
}

export function healthScore(opps: Opportunity[]): number {
  return Math.max(0, 100 - opps.reduce((n, o) => n + PENALTY[o.impact], 0));
}

/** Collects the log while a capture runs. */
export class CaptureLogger {
  readonly log: CaptureLog;
  private readonly runs: SourceRun[] = [];
  private readonly t0: number;
  constructor(
    init: Pick<CaptureLog, 'address' | 'createdAt' | 'app' | 'options' | 'googleKey' | 'hostSources'>,
    private readonly now: () => number = () => Date.now(),
  ) {
    this.t0 = now();
    this.log = {
      version: 1,
      ...init,
      updatedAt: init.createdAt,
      sources: [],
      imageChecks: [],
      opportunities: [],
      score: 100,
      summary: { ok: 0, partial: 0, failed: 0, skipped: 0, off: 0, images: 0, requests: 0, seconds: 0 },
    };
  }
  begin(id: string, name: string): SourceRun {
    const attempt: SourceAttempt = { id, name, status: 'failed', ms: 0, images: [], requests: [] };
    this.log.sources.push(attempt);
    const run = new SourceRun(attempt, this.now);
    this.runs.push(run);
    return run;
  }
  /** A source that wasn't selected, or couldn't run at all. */
  note(id: string, name: string, status: 'off' | 'skipped', detail: string) {
    this.log.sources.push({ id, name, status, detail, ms: 0, images: [], requests: [] });
  }
  addImageCheck(c: ImageCheck) {
    this.log.imageChecks = this.log.imageChecks.filter((x) => x.file !== c.file);
    this.log.imageChecks.push(c);
  }
  /** Brings the summary, opportunities and score up to date (safe to call after every step). */
  update(facts: CaptureFacts): CaptureLog {
    const log = this.log;
    for (const r of this.runs) {
      if (!r.done && r.attempt.status === 'failed' && !r.attempt.detail) r.attempt.detail = 'Still running, or stopped before it finished.';
    }
    const count = (s: SourceStatus) => log.sources.filter((x) => x.status === s).length;
    log.summary = {
      ok: count('ok'),
      partial: count('partial'),
      failed: count('failed'),
      skipped: count('skipped'),
      off: count('off'),
      images: log.sources.reduce((n, s) => n + s.images.length, 0),
      requests: log.sources.reduce((n, s) => n + (s.requestCount ?? s.requests.length), 0),
      seconds: Math.round((this.now() - this.t0) / 1000),
    };
    log.updatedAt = new Date().toISOString();
    log.opportunities = findOpportunities(log, facts);
    log.score = healthScore(log.opportunities);
    return log;
  }
}

/** What the assistant should know about gaps in this capture, for context.md (one line each). */
export function captureGapLines(log: CaptureLog): string[] {
  const by = new Map(log.sources.map((s) => [s.id, s]));
  const missing = (id: string) => {
    const s = by.get(id);
    return !!s && (s.status === 'failed' || s.status === 'skipped' || s.status === 'off') && !s.images.length;
  };
  const lines: string[] = [];
  if (missing('street.streetview')) lines.push('No Street View photos: name plants and read the house from the 3D views and aerials, and say in the survey which identifications are guesses.');
  if (missing('views3d.google') && !log.hostSources.some((id) => /flyover/i.test(id))) lines.push('No 3D views: judge heights and bed shapes from the street photos, the lidar measurements and the aerials; the back yard is seen only from above.');
  if (missing('aerial.google_satellite') && by.get('aerial.google_satellite')?.status !== 'off') lines.push('The Google satellite view failed: use the Esri aerials for the top-down view.');
  if (missing('lidar')) lines.push('No lidar: tree positions, heights and crown sizes are estimates from the aerials and photos, not measurements.');
  if (missing('site.parcel')) lines.push('No lot lines: keep the design inside what the aerials show as this yard.');
  for (const c of log.imageChecks) {
    if (c.verdict === 'soft') lines.push(`\`${c.file}\` is blurry: don't read small plants or edges from it.`);
    else if (c.verdict === 'blank' || c.verdict === 'partly blank') lines.push(`\`${c.file}\` is ${c.verdict === 'blank' ? 'mostly' : 'partly'} empty (missing imagery): ignore the flat areas.`);
  }
  const close = log.imageChecks.find((c) => c.file.endsWith('esri_closeup.jpg'));
  if (close && close.canopyShare >= 0.5) lines.push(`Tree canopy covers about ${Math.round(close.canopyShare * 100)}% of the close-up aerial: what is under the trees (beds, paths, lawn edges) is hidden from above; check the street photos and 3D views before drawing it.`);
  const age = log.opportunities.find((o) => o.what.startsWith('The newest Street View panorama'));
  if (age) lines.push(age.what);
  return lines.slice(0, 8);
}

const STATUS_LABEL: Record<SourceStatus, string> = { ok: 'OK', partial: 'Partial', failed: 'FAILED', skipped: 'Skipped', off: 'Off' };

function cell(s: string): string {
  return inlineText(s).replace(/\|/g, '\\|');
}

/** capture-log.md: the whole story of one capture, for a person. */
export function renderCaptureLogMarkdown(log: CaptureLog): string {
  const md: string[] = [];
  const s = log.summary;
  md.push(`# Capture log: ${log.address}`);
  md.push('');
  md.push(`Made with ${log.app} on ${log.createdAt.slice(0, 16).replace('T', ' ')} UTC; took ${Math.floor(s.seconds / 60)} min ${s.seconds % 60} s. Google key: ${log.googleKey === 'none' ? 'none' : 'set'}.`);
  md.push('');
  md.push(
    `**Capture health: ${log.score}/100.** ${s.ok} sources worked, ${s.partial} partly, ${s.failed} failed, ${s.skipped} couldn't run, ${s.off} off. ${s.images} images from ${s.requests} logged requests.`,
  );
  md.push('');
  if (log.opportunities.length) {
    md.push('## Fix these to get a better capture');
    md.push('');
    log.opportunities.forEach((o, i) => md.push(`${i + 1}. **${o.impact}**: ${o.what}${o.fix ? ` *Fix:* ${o.fix}` : ''}`));
    md.push('');
  }
  md.push('## Sources');
  md.push('');
  md.push('| Source | Result | Images | Time | Details |');
  md.push('|---|---|---|---|---|');
  for (const src of log.sources) {
    const tiles = src.tiles ? ` ${src.tiles.loaded} of ${src.tiles.total} tiles${src.tiles.zoom ? ` at zoom ${src.tiles.zoom}` : ''}${src.tiles.mpp ? `, ${src.tiles.mpp.toFixed(2)} m/px` : ''}.` : '';
    md.push(`| ${cell(src.name)} | ${STATUS_LABEL[src.status]} | ${src.images.length || ''} | ${src.ms ? `${(src.ms / 1000).toFixed(1)} s` : ''} | ${cell(`${src.detail ?? ''}${tiles}`)} |`);
  }
  md.push('');
  const errs = log.sources.filter((x) => x.error || x.requests.some((r) => r.error) || (x.tiles && Object.keys(x.tiles.failures).length));
  if (errs.length) {
    md.push('## Errors, in full');
    md.push('');
    for (const src of errs) {
      md.push(`### ${src.name}`);
      md.push('');
      if (src.error) md.push(`- ${src.error}`);
      if (src.tiles && Object.keys(src.tiles.failures).length) {
        md.push(`- Tiles that failed: ${Object.entries(src.tiles.failures).map(([k, v]) => `${v} × ${k}`).join(', ')}`);
      }
      for (const r of src.requests.filter((x) => x.error).slice(0, 5)) {
        md.push(`- \`${r.url}\` → ${r.status ?? 'no answer'} after ${r.ms} ms: ${r.error}`);
      }
      const more = src.requests.filter((x) => x.error).length - 5;
      if (more > 0) md.push(`- …and ${more} more like these (all in capture-log.json).`);
      md.push('');
    }
  }
  if (log.imageChecks.length) {
    md.push('## Image checks');
    md.push('');
    md.push('Sharpness is the average step between neighboring pixels (blurry is under 4); featureless is the share of flat blocks (missing tiles, "no imagery"); canopy is a rough share of dark green.');
    md.push('');
    md.push('| Image | Size | Looks | Sharpness | Featureless | Canopy | Brightness |');
    md.push('|---|---|---|---|---|---|---|');
    for (const c of log.imageChecks) {
      md.push(`| \`${c.file}\` | ${c.width}×${c.height} | ${c.verdict} | ${c.sharpness} | ${Math.round(c.blankShare * 100)}% | ${Math.round(c.canopyShare * 100)}% | ${Math.round(c.meanLuma)} |`);
    }
    md.push('');
  }
  md.push('## Options');
  md.push('');
  md.push(
    Object.entries(log.options)
      .map(([k, v]) => `${k}: ${typeof v === 'boolean' ? (v ? 'on' : 'off') : String(v)}`)
      .join(' · '),
  );
  if (log.hostSources.length) md.push(`\nThe app's own sources: ${log.hostSources.join(', ')}.`);
  md.push('');
  md.push('Compare captures over time with `npm run capture:health -w @landscapelogics/studio -- <folder of captures>`.');
  md.push('');
  return md.join('\n');
}

/** The few lines a capture window shows when it finishes. */
export function healthHeadline(log: CaptureLog): { score: number; title: string; lines: string[]; severity: 'success' | 'warning' | 'error' } {
  const severity = log.score >= 80 ? 'success' : log.score >= 50 ? 'warning' : 'error';
  const failed = log.summary.failed + log.summary.partial;
  return {
    score: log.score,
    severity,
    title: `Capture health ${log.score}/100${failed ? ` · ${failed} source${failed === 1 ? '' : 's'} failed or incomplete` : ''}`,
    lines: log.opportunities.slice(0, 4).map((o) => o.what),
  };
}

/** One table row for comparing captures (`npm run capture:health`). */
export function healthRow(log: CaptureLog): string {
  const s = log.summary;
  const top = log.opportunities[0];
  return `| ${log.createdAt.slice(0, 16).replace('T', ' ')} | ${cell(log.address)} | ${cell(log.app)} | ${log.score} | ${s.ok}/${s.partial}/${s.failed}/${s.skipped}/${s.off} | ${s.images} | ${top ? cell(`${top.impact}: ${inlineText(top.what, 120)}`) : ''} |`;
}

export const HEALTH_TABLE_HEADER = ['| Captured (UTC) | Address | Made with | Health | OK/partial/failed/skipped/off | Images | Biggest miss |', '|---|---|---|---|---|---|---|'];

/** What changed between two captures (older first): score, sources and missed opportunities. */
export function compareCaptureLogs(older: CaptureLog, newer: CaptureLog): string[] {
  const out: string[] = [];
  const d = newer.score - older.score;
  out.push(`Health ${older.score} → ${newer.score} (${d >= 0 ? '+' : ''}${d}); images ${older.summary.images} → ${newer.summary.images}.`);
  const before = new Map(older.sources.map((x) => [x.id, x]));
  const after = new Map(newer.sources.map((x) => [x.id, x]));
  for (const id of new Set([...before.keys(), ...after.keys()])) {
    const a = before.get(id);
    const b = after.get(id);
    if (!a && b) out.push(`New source: ${b.name} (${STATUS_LABEL[b.status]}${b.images.length ? `, ${b.images.length} images` : ''}).`);
    else if (a && !b) out.push(`No longer tried: ${a.name} (was ${STATUS_LABEL[a.status]}).`);
    else if (a && b && (a.status !== b.status || a.images.length !== b.images.length)) {
      out.push(`${b.name}: ${STATUS_LABEL[a.status]} (${a.images.length} images) → ${STATUS_LABEL[b.status]} (${b.images.length} images).`);
    }
  }
  const was = new Set(older.opportunities.map((o) => o.what));
  const now = new Set(newer.opportunities.map((o) => o.what));
  for (const o of older.opportunities) if (!now.has(o.what)) out.push(`Fixed: ${o.what}`);
  for (const o of newer.opportunities) if (!was.has(o.what)) out.push(`New problem (${o.impact}): ${o.what}`);
  return out;
}
