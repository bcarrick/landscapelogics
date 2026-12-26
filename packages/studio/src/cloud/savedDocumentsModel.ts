// The account's copy of every PDF Studio makes for a project (the client proposal, nursery order, crew build sheet,
// lighting and irrigation sheet, construction plans), so a sent proposal can be found again later, on any device, by
// its quote number. Pure (no Firebase or browser APIs), so it's unit tested; cloud/savedDocuments.ts does the uploads.
//
// Storage:   users/{uid}/documents/{projectId}/{docId}   the PDF (storage.rules)
// Firestore: users/{uid}/documents/{docId}               the record that lists it on the project and client pages
//                                                         (firestore.rules). Records never change once written.
// The Mac writes the same two things (apps/mac LandscapeLogicsCore/Cloud/SavedDocuments.swift).

export const SAFE_ID = /^[A-Za-z0-9._-]{1,200}$/;
export const SAVED_DOCUMENT_VERSION = 1;
/** Same cap as storage.rules and firestore.rules. */
export const MAX_SAVED_DOCUMENT_BYTES = 100 * 1024 * 1024;

export const SAVED_DOCUMENT_KINDS = ['proposal', 'nursery-order', 'crew-sheet', 'lighting-irrigation', 'tear-sheet', 'plans'] as const;
export type SavedDocumentKind = (typeof SAVED_DOCUMENT_KINDS)[number];

const KIND_LABELS: Record<SavedDocumentKind, string> = {
  proposal: 'Client proposal',
  'nursery-order': 'Nursery order',
  'crew-sheet': 'Crew build sheet',
  'lighting-irrigation': 'Lighting & irrigation sheet',
  'tear-sheet': 'Crew & nursery tear sheet',
  plans: 'Construction plans',
};

export function savedDocumentLabel(kind: SavedDocumentKind): string {
  return KIND_LABELS[kind] ?? 'Document';
}

/** users/{uid}/documents/{docId} in Firestore. */
export interface SavedDocument {
  schemaVersion: 1;
  id: string;
  /** The design it was made from (and the Storage folder the PDF is in). */
  projectId: string;
  projectName: string;
  /** The design's saved client ('' when it has none), so the client page lists it. */
  clientId: string;
  client: string;
  kind: SavedDocumentKind;
  /** The design's quote number when the PDF was made. */
  quoteNumber: string;
  /** The name it downloads as. */
  fileName: string;
  bytes: number;
  /** The estimate total in the PDF (0 when it has none). */
  total: number;
  createdAt: number;
}

const clip = (s: unknown, n: number) => (typeof s === 'string' ? s : '').slice(0, n);

export function savedDocumentPath(uid: string, projectId: string, docId: string): string {
  if (!SAFE_ID.test(uid) || !SAFE_ID.test(projectId) || !SAFE_ID.test(docId) || [projectId, docId].some((s) => s === '.' || s === '..')) {
    throw new Error('The document id is not safe.');
  }
  return `users/${uid}/documents/${projectId}/${docId}`;
}

/** A new document id, like the app's other ids ("doc_" + time + random, all path-safe). */
export function newSavedDocumentId(now: number = Date.now(), random: () => number = Math.random): string {
  const r = Math.floor(random() * 36 ** 6).toString(36).padStart(6, '0');
  return `doc_${now.toString(36)}${r}`;
}

/** The record for a PDF that was just made. */
export function newSavedDocument(input: {
  id: string;
  projectId: string;
  projectName?: string;
  clientId?: string;
  client?: string;
  kind: SavedDocumentKind;
  quoteNumber?: string;
  fileName: string;
  bytes: number;
  total?: number;
  now?: number;
}): SavedDocument {
  const clientId = input.clientId && SAFE_ID.test(input.clientId) ? input.clientId : '';
  const total = typeof input.total === 'number' && Number.isFinite(input.total) && input.total > 0 ? Math.round(input.total * 100) / 100 : 0;
  return {
    schemaVersion: 1,
    id: input.id,
    projectId: input.projectId,
    projectName: clip(input.projectName, 1000),
    clientId,
    client: clip(input.client, 1000),
    kind: input.kind,
    quoteNumber: clip(input.quoteNumber, 200).trim(),
    fileName: clip(input.fileName, 300) || 'document.pdf',
    bytes: Math.max(0, Math.round(input.bytes)),
    total,
    createdAt: input.now ?? Date.now(),
  };
}

/** A Firestore record read back; null when it doesn't look like a saved document. */
export function parseSavedDocument(id: string, value: unknown): SavedDocument | null {
  if (!value || typeof value !== 'object') return null;
  const r = value as Partial<SavedDocument>;
  const num = (v: unknown) => (typeof v === 'number' && Number.isFinite(v) && v >= 0 ? v : null);
  if (r.schemaVersion !== 1 || !SAFE_ID.test(id) || typeof r.projectId !== 'string' || !SAFE_ID.test(r.projectId)) return null;
  if (!SAVED_DOCUMENT_KINDS.includes(r.kind as SavedDocumentKind)) return null;
  const createdAt = num(r.createdAt);
  if (createdAt === null) return null;
  return {
    schemaVersion: 1,
    id,
    projectId: r.projectId,
    projectName: clip(r.projectName, 1000),
    clientId: typeof r.clientId === 'string' && SAFE_ID.test(r.clientId) ? r.clientId : '',
    client: clip(r.client, 1000),
    kind: r.kind as SavedDocumentKind,
    quoteNumber: clip(r.quoteNumber, 200),
    fileName: clip(r.fileName, 300) || 'document.pdf',
    bytes: num(r.bytes) ?? 0,
    total: num(r.total) ?? 0,
    createdAt,
  };
}

/** Records from several lookups (by project and by client), one per document, newest first. */
export function mergeSavedDocuments(...lists: SavedDocument[][]): SavedDocument[] {
  const byId = new Map<string, SavedDocument>();
  for (const list of lists) for (const d of list) byId.set(d.id, d);
  return [...byId.values()].sort((a, b) => b.createdAt - a.createdAt || a.id.localeCompare(b.id));
}

/** Splits ids into groups of at most `size` (Firestore's "in" filter takes 30 values). */
export function chunkIds(ids: string[], size = 30): string[][] {
  const unique = [...new Set(ids.filter((id) => SAFE_ID.test(id)))].sort();
  const out: string[][] = [];
  for (let i = 0; i < unique.length; i += size) out.push(unique.slice(i, i + size));
  return out;
}

/** "Client proposal · LL-2026-12345" style title for a list row. */
export function savedDocumentTitle(d: Pick<SavedDocument, 'kind' | 'quoteNumber'>): string {
  const label = savedDocumentLabel(d.kind);
  return d.quoteNumber ? `${label} · ${d.quoteNumber}` : label;
}
