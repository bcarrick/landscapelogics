// Homeowner proposal links: what a shared proposal holds and how a design is trimmed before it leaves the account.
// Pure (no Firebase or browser APIs) so it can be unit tested. Storage is in shareCloud.ts; rules in firestore.rules.
//
// Firestore layout (see apps/web/firestore.rules):
//   shares/{shareId}                       ShareDoc. Anyone with the link may get it (not list) unless revoked.
//   shares/{shareId}/designs/{optId}_{v}_{i}  { d }  a trimmed design's JSON, split into chunks (like cloud/sync.ts)
//   shares/{shareId}/feedback/{autoId}     FeedbackDoc. Anyone with the link may add one; only the owner reads them.
import type { Project } from '../model/types';
import type { OptionTier } from '../crm/types';
import type { EstimateLine } from '../data/types';

export const SHARE_SCHEMA = 1;
/** Characters per design chunk (Firestore allows 1 MiB per document). */
export const SHARE_CHUNK = 700_000;
export const FEEDBACK_NAME_MAX = 80;
export const FEEDBACK_TEXT_MAX = 2000;

export interface ShareHighlight {
  label: string;
  qty: number;
  unit: string;
}

export interface ShareOption {
  /** The contractor's project id. */
  id: string;
  label: string;
  tier: OptionTier;
  /** Estimated total in USD, or null when the contractor hides prices. */
  total: number | null;
  /** The biggest items in the estimate (quantities only), so options can be compared at a glance. */
  highlights: ShareHighlight[];
  /** Where the trimmed design's chunks are. */
  version: number;
  chunks: number;
}

export interface ShareDoc {
  schemaVersion: 1;
  ownerUid: string;
  clientId: string;
  title: string;
  clientName: string;
  company: string;
  designer: string;
  logo: string;
  message: string;
  showPrices: boolean;
  revoked: boolean;
  createdAt: number;
  updatedAt: number;
  options: ShareOption[];
  /** The option ids again, as a flat list the security rules can check feedback against. */
  optionIds: string[];
}

export type FeedbackKind = 'comment' | 'favorite';

export interface FeedbackDoc {
  schemaVersion: 1;
  kind: FeedbackKind;
  /** The option the feedback is about ('' = the proposal as a whole). */
  optionId: string;
  name: string;
  text: string;
  /** Server time (a Firestore Timestamp in storage; epoch ms once read). */
  createdAt: number;
}

export interface FeedbackEntry extends FeedbackDoc {
  id: string;
}

/** An unguessable link id: 24 characters from a 62-letter alphabet (about 143 bits). */
export function newShareId(rand: (n: number) => Uint8Array = defaultRandom): string {
  const abc = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  let out = '';
  while (out.length < 24) {
    for (const b of rand(32)) {
      if (b < 248 && out.length < 24) out += abc[b % 62];
    }
  }
  return out;
}
function defaultRandom(n: number) {
  return crypto.getRandomValues(new Uint8Array(n));
}

export const SHARE_ID_RE = /^[A-Za-z0-9]{20,64}$/;

/**
 * The copy of a design a homeowner gets: what the 3D view needs, without the contractor's CRM log, internal
 * notes, unit prices, construction pages or the client's own contact details.
 */
export function trimProjectForShare(p: Project): Project {
  const copy: Project = JSON.parse(JSON.stringify(p));
  delete copy.crm;
  delete copy.fieldVisit;
  delete copy.customEstimateItems;
  delete copy.designLibraries;
  copy.prices = {};
  copy.pages = [];
  copy.layers = [];
  copy.info = { ...copy.info, clientPhone: '', clientEmail: '', notes: '' };
  return copy;
}

/** The largest few estimate lines, quantities only (prices stay with the option total). */
export function shareHighlights(lines: EstimateLine[], max = 5): ShareHighlight[] {
  return [...lines]
    .filter((l) => l.total > 0 && l.qty > 0)
    .sort((a, b) => b.total - a.total)
    .slice(0, max)
    .map((l) => ({ label: l.label, qty: Math.round(l.qty * 10) / 10, unit: l.unit }));
}

/**
 * Highlights for several options side by side: lines that differ between the options come first (they're what
 * the homeowner is choosing between), then the biggest shared lines fill up to `max`.
 */
export function compareHighlights(perOption: EstimateLine[][], max = 5): ShareHighlight[][] {
  const qtyIn = (lines: EstimateLine[], key: string) => lines.filter((l) => l.key === key).reduce((s, l) => s + l.qty, 0);
  return perOption.map((lines, i) => {
    if (perOption.length < 2) return shareHighlights(lines, max);
    const others = perOption.filter((_, j) => j !== i);
    const differs = (l: EstimateLine) => others.some((o) => Math.abs(qtyIn(o, l.key) - l.qty) > Math.max(0.05, l.qty * 0.02));
    const usable = lines.filter((l) => l.total > 0 && l.qty > 0);
    const distinct = shareHighlights(usable.filter(differs), max);
    return distinct.length >= max ? distinct : [...distinct, ...shareHighlights(usable.filter((l) => !differs(l)), max - distinct.length)];
  });
}

export function splitChunks(json: string, size = SHARE_CHUNK): string[] {
  const n = Math.max(1, Math.ceil(json.length / size));
  return Array.from({ length: n }, (_, i) => json.slice(i * size, (i + 1) * size));
}

export const chunkId = (optionId: string, version: number, i: number) => `${optionId}_${version}_${i}`;

/** A homeowner's feedback, cleaned up for saving; null when there's nothing to send. */
export function cleanFeedback(
  input: { kind: FeedbackKind; optionId: string; name: string; text: string },
  share: Pick<ShareDoc, 'optionIds'>,
): Omit<FeedbackDoc, 'createdAt' | 'schemaVersion'> | null {
  const optionId = input.optionId && share.optionIds.includes(input.optionId) ? input.optionId : '';
  const name = input.name.trim().slice(0, FEEDBACK_NAME_MAX);
  const text = input.text.trim().slice(0, FEEDBACK_TEXT_MAX);
  if (input.kind === 'favorite') return optionId ? { kind: 'favorite', optionId, name, text } : null;
  if (!text) return null;
  return { kind: 'comment', optionId, name, text };
}

/** The homeowner's current pick: the newest "favorite" entry. */
export function currentFavorite(feedback: FeedbackEntry[]): FeedbackEntry | null {
  let best: FeedbackEntry | null = null;
  for (const f of feedback) if (f.kind === 'favorite' && (!best || f.createdAt > best.createdAt)) best = f;
  return best;
}

/** The text a feedback entry adds to the option's CRM activity log. */
export function feedbackActivityText(f: FeedbackEntry, optionLabel: (id: string) => string): string {
  const who = f.name || 'Homeowner';
  if (f.kind === 'favorite') return `${who} picked ${optionLabel(f.optionId)} as their favorite on the proposal link${f.text ? `: “${f.text}”` : ''}`;
  return `${who} commented on the proposal link${f.optionId ? ` (${optionLabel(f.optionId)})` : ''}: “${f.text}”`;
}

/** The action line on a homeowner option card. Without 3D the card only selects the option, so it never promises a 3D view. */
export function optionCardViewLabel(active: boolean, no3d: boolean): string {
  if (no3d) return active ? 'Selected' : 'Select this option';
  return active ? 'Showing in 3D' : 'View in 3D';
}
