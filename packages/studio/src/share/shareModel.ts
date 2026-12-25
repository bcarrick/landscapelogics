// Homeowner proposal links: what a shared proposal holds and how a design is trimmed before it leaves the account.
// Pure (no Firebase or browser APIs) so it can be unit tested. Storage is in shareCloud.ts; rules in firestore.rules.
//
// Firestore layout (see apps/web/firestore.rules):
//   shares/{shareId}                       ShareDoc. Anyone with the link may get it (not list) unless revoked.
//   shares/{shareId}/designs/{optId}_{v}_{i}  { d }  a trimmed design's JSON, split into chunks (like cloud/sync.ts)
//   shares/{shareId}/feedback/{autoId}     FeedbackDoc. Anyone with the link may comment; favorite/approval writes
//                                          go through submitShareDecision and update the share's public decision atomically.
// Storage (see apps/web/storage.rules):
//   shares/{shareId}/proposal.pdf          the proposal PDF the homeowner can download (ShareDoc.pdf). Anyone with the
//                                          link may read it while the share isn't revoked; only the owner writes it.
import type { Project } from '../model/types';
import type { OptionTier } from '../crm/types';
import type { EstimateLine } from '../data/types';

export const SHARE_SCHEMA = 1;
/** Characters per design chunk (Firestore allows 1 MiB per document). */
export const SHARE_CHUNK = 700_000;
export const FEEDBACK_NAME_MAX = 80;
export const FEEDBACK_TEXT_MAX = 2000;
/** Where a link's downloadable proposal PDF is kept in Storage. */
export const sharePdfPath = (shareId: string) => `shares/${shareId}/proposal.pdf`;
/** Same cap as storage.rules. */
export const SHARE_PDF_MAX_BYTES = 100 * 1024 * 1024;

/** A file name that is safe in a Content-Disposition header and on any disk. */
export function safePdfName(name: string): string {
  const base = name.replace(/\.pdf$/i, '').replace(/[^A-Za-z0-9 ._()-]+/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 120);
  return `${base || 'Proposal'}.pdf`;
}

/** The proposal PDF attached to a link for the homeowner to download. */
export interface SharePdf {
  /** The name it downloads as. */
  fileName: string;
  bytes: number;
  /** The saved document it was copied from (users/{uid}/documents/{docId}), so the dialog can tell it's current. */
  sourceId: string;
  /** When the PDF was made (epoch ms). */
  madeAt: number;
}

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

/** Public, server-owned summary of the homeowner's current decision. */
export interface ShareDecision {
  kind: 'favorite' | 'approve';
  optionId: string;
  /** Milliseconds since the epoch, written by the server. */
  updatedAt: number;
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
  /** Authoritative across devices; older links may not have one yet. */
  decision?: ShareDecision | null;
  /** The proposal PDF the homeowner can download, if the designer attached one (older links have no field). */
  pdf?: SharePdf | null;
}

/**
 * comment: a question or change request. favorite: the option they like best (they can change it).
 * approve: they approve an option and want to go ahead, with their typed full name. A clear record of who approved
 * what and when, not a signature or a contract.
 */
export type FeedbackKind = 'comment' | 'favorite' | 'approve';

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
  if (input.kind === 'approve') return optionId && name ? { kind: 'approve', optionId, name, text } : null;
  if (!text) return null;
  return { kind: 'comment', optionId, name, text };
}

/** The homeowner's current pick: the newest "favorite" entry. */
export function currentFavorite(feedback: FeedbackEntry[]): FeedbackEntry | null {
  let best: FeedbackEntry | null = null;
  for (const f of feedback) if (f.kind === 'favorite' && (!best || f.createdAt > best.createdAt)) best = f;
  return best;
}

/** The homeowner's approval: the newest "approve" entry (they can approve a different option later). */
export function currentApproval(feedback: FeedbackEntry[]): FeedbackEntry | null {
  let best: FeedbackEntry | null = null;
  for (const f of feedback) if (f.kind === 'approve' && (!best || f.createdAt > best.createdAt)) best = f;
  return best;
}

/** The homeowner's current decision: approval is final, otherwise the newest favorite is provisional. */
export function currentDecision(feedback: FeedbackEntry[]): FeedbackEntry | null {
  return currentApproval(feedback) ?? currentFavorite(feedback);
}

/** The text a feedback entry adds to the option's CRM activity log. */
export function feedbackActivityText(f: FeedbackEntry, optionLabel: (id: string) => string): string {
  const who = f.name || 'Homeowner';
  if (f.kind === 'approve') return `${who} approved ${optionLabel(f.optionId)} on the proposal link${f.text ? `: “${f.text}”` : ''}`;
  if (f.kind === 'favorite') return `${who} picked ${optionLabel(f.optionId)} as their favorite on the proposal link${f.text ? `: “${f.text}”` : ''}`;
  return `${who} commented on the proposal link${f.optionId ? ` (${optionLabel(f.optionId)})` : ''}: “${f.text}”`;
}

/** The action line on a homeowner option card. Without 3D the card only selects the option, so it never promises a 3D view. */
export function optionCardViewLabel(active: boolean, no3d: boolean): string {
  if (no3d) return active ? 'Selected' : 'Select this option';
  return active ? 'Showing in 3D' : 'View in 3D';
}
