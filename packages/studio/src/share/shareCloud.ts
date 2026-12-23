// Homeowner proposal links in Firestore: the contractor publishes trimmed copies of a client's design options,
// the homeowner opens them without an account and leaves feedback. Layout and types: shareModel.ts.
import {
  addDoc,
  collection,
  doc,
  getDoc,
  getDocs,
  limit,
  onSnapshot,
  orderBy,
  query,
  serverTimestamp,
  setDoc,
  updateDoc,
  where,
  writeBatch,
  type Timestamp,
} from 'firebase/firestore';
import { deleteObject, getDownloadURL, ref, uploadBytes } from 'firebase/storage';
import { db, storage } from '../cloud/firebase';
import { callable } from '../cloud/functions';
import type { Project } from '../model/types';
import type { OptionTier } from '../crm/types';
import type { EstimateLine } from '../data/types';
import {
  SHARE_SCHEMA,
  chunkId,
  cleanFeedback,
  newShareId,
  SHARE_PDF_MAX_BYTES,
  sharePdfPath,
  safePdfName,
  compareHighlights,
  splitChunks,
  trimProjectForShare,
  type FeedbackEntry,
  type FeedbackKind,
  type ShareDecision,
  type ShareDoc,
  type ShareOption,
  type SharePdf,
} from './shareModel';

const sharesCol = () => collection(db, 'shares');
const shareDoc = (id: string) => doc(db, 'shares', id);
const designsCol = (id: string) => collection(db, 'shares', id, 'designs');
const feedbackCol = (id: string) => collection(db, 'shares', id, 'feedback');
const submitDecision = callable<
  { shareId: string; requestId: string; kind: 'favorite' | 'approve'; optionId: string; name: string; text: string },
  { decision: ShareDecision; duplicate: boolean }
>('submitShareDecision', { limitedUseAppCheckTokens: false });

/** Logos are stored as data URLs in Settings; a very large one is left off the public page. */
const LOGO_MAX = 200_000;

export interface PublishOption {
  project: Project;
  label: string;
  tier: OptionTier;
  total: number;
  lines: EstimateLine[];
}

export interface PublishInput {
  ownerUid: string;
  clientId: string;
  title: string;
  clientName: string;
  company: string;
  designer: string;
  logo: string;
  message: string;
  showPrices: boolean;
  options: PublishOption[];
  /**
   * The proposal PDF the homeowner can download: a new one to attach, null to take it off, or undefined to keep
   * whatever the link already has.
   */
  pdf?: { blob: Blob; fileName: string; sourceId: string; madeAt: number } | null;
}

/** The contractor's existing link for a client, if there is one. */
export async function findShareForClient(ownerUid: string, clientId: string): Promise<(ShareDoc & { id: string }) | null> {
  const snap = await getDocs(query(sharesCol(), where('ownerUid', '==', ownerUid), where('clientId', '==', clientId), limit(1)));
  const d = snap.docs[0];
  return d ? { ...(d.data() as ShareDoc), id: d.id } : null;
}

/**
 * Create or refresh a client's link with the given options. Returns the link id. The share record is written
 * first (so the rules can check ownership of the design chunks), then each design, then the option list.
 */
export async function publishShare(input: PublishInput, existingId: string | null, onProgress?: (msg: string) => void): Promise<string> {
  const id = existingId ?? newShareId();
  const now = Date.now();
  const base: ShareDoc = {
    schemaVersion: SHARE_SCHEMA,
    ownerUid: input.ownerUid,
    clientId: input.clientId,
    title: input.title.slice(0, 200),
    clientName: input.clientName.slice(0, 200),
    company: input.company.slice(0, 200),
    designer: input.designer.slice(0, 200),
    logo: input.logo.length <= LOGO_MAX ? input.logo : '',
    message: input.message.slice(0, 4000),
    showPrices: input.showPrices,
    revoked: false,
    createdAt: now,
    updatedAt: now,
    options: [],
    optionIds: [],
  };
  if (!existingId) await setDoc(shareDoc(id), base);
  else {
    const prev = await getDoc(shareDoc(id));
    if (prev.exists()) {
      const previous = prev.data() as ShareDoc;
      base.createdAt = previous.createdAt ?? now;
      base.pdf = previous.pdf ?? null;
      if (previous.decision) base.decision = previous.decision;
    }
  }

  // The proposal PDF goes up once the share record exists (the Storage rules check its owner through it).
  if (input.pdf) {
    if (input.pdf.blob.size > SHARE_PDF_MAX_BYTES) throw new Error('The proposal PDF is over 100 MB, so it can’t be attached.');
    onProgress?.('Uploading the proposal PDF…');
    await uploadBytes(ref(storage, sharePdfPath(id)), input.pdf.blob, {
      contentType: 'application/pdf',
      contentDisposition: `attachment; filename="${safePdfName(input.pdf.fileName)}"`,
    });
    base.pdf = { fileName: safePdfName(input.pdf.fileName), bytes: input.pdf.blob.size, sourceId: input.pdf.sourceId, madeAt: input.pdf.madeAt };
  } else if (input.pdf === null && base.pdf) {
    await deleteObject(ref(storage, sharePdfPath(id))).catch((e) => {
      if ((e as { code?: string })?.code !== 'storage/object-not-found') throw e;
    });
    base.pdf = null;
  }

  const options: ShareOption[] = [];
  const keep = new Set<string>();
  const highlights = compareHighlights(input.options.map((o) => o.lines));
  for (const [n, o] of input.options.entries()) {
    onProgress?.(`Uploading ${o.label}…`);
    const version = Date.now();
    const parts = splitChunks(JSON.stringify(trimProjectForShare(o.project)));
    for (let start = 0; start < parts.length; start += 8) {
      const b = writeBatch(db);
      for (let i = start; i < Math.min(parts.length, start + 8); i++) {
        const cid = chunkId(o.project.id, version, i);
        keep.add(cid);
        b.set(doc(designsCol(id), cid), { d: parts[i] });
      }
      await b.commit();
    }
    options.push({
      id: o.project.id,
      label: o.label.slice(0, 200),
      tier: o.tier,
      total: input.showPrices ? Math.round(o.total) : null,
      highlights: highlights[n],
      version,
      chunks: parts.length,
    });
  }
  onProgress?.('Publishing the link…');
  const optionIds = options.map((o) => o.id);
  if (base.decision && !optionIds.includes(base.decision.optionId)) delete base.decision;
  await setDoc(shareDoc(id), { ...base, options, optionIds, updatedAt: Date.now() });

  // Remove designs from earlier publishes.
  const stale = (await getDocs(designsCol(id))).docs.filter((d) => !keep.has(d.id));
  for (let i = 0; i < stale.length; i += 400) {
    const b = writeBatch(db);
    stale.slice(i, i + 400).forEach((d) => b.delete(d.ref));
    await b.commit();
  }
  return id;
}

/** Turn a link off (the homeowner sees "no longer available") or back on. */
export async function setShareRevoked(id: string, revoked: boolean): Promise<void> {
  await updateDoc(shareDoc(id), { revoked, updatedAt: Date.now() });
}

/** The public address of a link. The hosted web app serves it; desktop copies link to the hosted site. */
export function shareUrl(id: string): string {
  const hosted = /^https:$/.test(location.protocol) && !/tauri|localhost/.test(location.hostname);
  const origin = hosted ? location.origin : 'https://landscape-logics.web.app';
  return `${origin}/p/${id}`;
}

// ------------------------------------------------------------------ homeowner side (no account)

/** The link's proposal, or null if it doesn't exist or was turned off. */
export async function loadShare(id: string): Promise<ShareDoc | null> {
  try {
    const snap = await getDoc(shareDoc(id));
    if (!snap.exists()) return null;
    const d = snap.data() as ShareDoc;
    return d.revoked ? null : d;
  } catch (e) {
    if ((e as { code?: string }).code === 'permission-denied') return null;
    throw e;
  }
}

/** Live public proposal state, so another tab or device sees the saved decision immediately. */
export function watchShare(id: string, changed: (share: ShareDoc | null) => void, error: (error: unknown) => void): () => void {
  return onSnapshot(
    shareDoc(id),
    (snap) => {
      const share = snap.exists() ? (snap.data() as ShareDoc) : null;
      changed(share?.revoked ? null : share);
    },
    error,
  );
}

const designCache = new Map<string, Promise<Project>>();
/** One option's design, downloaded once per page load. */
export function loadShareDesign(id: string, o: ShareOption): Promise<Project> {
  const key = `${id}/${o.id}/${o.version}`;
  let p = designCache.get(key);
  if (!p) {
    p = (async () => {
      const parts = await Promise.all(
        Array.from({ length: o.chunks }, (_, i) => getDoc(doc(designsCol(id), chunkId(o.id, o.version, i)))),
      );
      if (parts.some((c) => !c.exists())) throw new Error('This design is still being updated. Reload in a minute.');
      return JSON.parse(parts.map((c) => (c.data() as { d: string }).d).join('')) as Project;
    })();
    p.catch(() => designCache.delete(key));
    designCache.set(key, p);
  }
  return p;
}

/**
 * Downloads the link's proposal PDF to the homeowner's device. Falls back to opening it in a new tab when the
 * browser can't save a file from the page (some in-app browsers).
 */
export async function downloadSharePdf(id: string, pdf: SharePdf): Promise<void> {
  const url = await getDownloadURL(ref(storage, sharePdfPath(id)));
  try {
    const res = await fetch(url);
    if (!res.ok) throw new Error(`Download failed (${res.status})`);
    const blob = new Blob([await res.arrayBuffer()], { type: 'application/pdf' });
    const href = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = href;
    a.download = pdf.fileName || 'Proposal.pdf';
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(href), 60_000);
  } catch {
    window.open(url, '_blank', 'noopener');
  }
}

export async function submitFeedback(
  id: string,
  share: ShareDoc,
  input: { kind: FeedbackKind; optionId: string; name: string; text: string },
  requestId = newShareId(),
): Promise<boolean> {
  const clean = cleanFeedback(input, share);
  if (!clean) return false;
  if (clean.kind === 'favorite' || clean.kind === 'approve') {
    await submitDecision({
      shareId: id,
      requestId,
      kind: clean.kind,
      optionId: clean.optionId,
      name: clean.name,
      text: clean.text,
    });
  } else {
    await addDoc(feedbackCol(id), { schemaVersion: SHARE_SCHEMA, ...clean, createdAt: serverTimestamp() });
  }
  return true;
}

// ------------------------------------------------------------------ contractor side

/** Everything homeowners have sent on a link, newest first. Owner only. */
export async function listFeedback(id: string): Promise<FeedbackEntry[]> {
  const snap = await getDocs(query(feedbackCol(id), orderBy('createdAt', 'desc')));
  return snap.docs.map((d) => {
    const v = d.data() as Omit<FeedbackEntry, 'id' | 'createdAt'> & { createdAt: Timestamp | null };
    return { ...v, id: d.id, createdAt: v.createdAt ? v.createdAt.toMillis() : Date.now() };
  });
}

// ------------------------------------------------------------------ feedback email switch

/** users/{uid}/preferences/notifications, read by the feedbackEmail Cloud Function. A missing document means on. */
const notificationsDoc = (uid: string) => doc(db, 'users', uid, 'preferences', 'notifications');

/** Whether the person gets an email when a homeowner sends feedback on one of their links. */
export async function getFeedbackEmail(uid: string): Promise<boolean> {
  const snap = await getDoc(notificationsDoc(uid));
  return (snap.data() as { feedbackEmail?: unknown } | undefined)?.feedbackEmail !== false;
}

/** Turn feedback emails on or off for the person (every link they own). */
export async function setFeedbackEmail(uid: string, on: boolean): Promise<void> {
  const prev = (await getDoc(notificationsDoc(uid))).data() as { modified?: number } | undefined;
  const modified = Math.max(Date.now(), (prev?.modified ?? 0) + 1);
  await setDoc(notificationsDoc(uid), { schemaVersion: 1, feedbackEmail: on, modified });
}
