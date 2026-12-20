// Website leads: the document shape the leadIntake and leadRead Cloud Functions write at users/{uid}/leads/{leadId}
// (apps/web/functions/src/leads.ts), and the pure rules the Leads inbox uses: reading a document, ordering, matching
// a lead to an existing client, and what accepting a lead puts on the client. No Firebase imports, so tests/unit
// covers it directly. Live data: cloud/leads.ts. Screen: ui/LeadsInbox.tsx.
import type { ClientRecord } from '../crm/types';
import { REQUIREMENTS_MAX } from '../crm/requirements';

export type LeadStatus = 'new' | 'accepted' | 'rejected';
export type LeadPhotoKind = 'yard' | 'inspiration' | 'plan' | 'other';

export interface LeadPhoto {
  path: string;
  contentType: string;
  bytes: number;
}

export interface LeadReading {
  status: 'pending' | 'done' | 'failed' | 'skipped';
  error: string;
  isLead: boolean | null;
  leadReason: string;
  summary: string;
  requestedWork: string[];
  addressFromMessage: string;
  budget: string;
  timeline: string;
  photos: { index: number; kind: LeadPhotoKind; description: string }[];
  requirements: string;
  openQuestions: string[];
}

export interface ConceptOption {
  tier: 'good' | 'better' | 'best';
  name: string;
  summary: string;
  scope: string[];
  budget: number;
  low: number;
  high: number;
}

/** Phase 2 (the leadDraft Cloud Function): a quick look at the property and three concept options with cost ranges. */
export interface LeadDraft {
  status: 'pending' | 'done' | 'failed' | 'skipped';
  error: string;
  style: 'ideas' | 'sizes';
  brief: string;
  options: ConceptOption[];
  /** priced from the designer's own price list (Settings → Price list) */
  ownPrices: boolean;
  model: string;
  look: { lat: number | null; lon: number | null; label: string; aerialPath: string; streetPath: string; note: string; streetNote: string };
}

export interface Lead {
  id: string;
  status: LeadStatus;
  source: string;
  site: string;
  /** Milliseconds, or null while the server time is still pending. */
  receivedAt: number | null;
  name: string;
  phone: string;
  email: string;
  address: string;
  service: string;
  message: string;
  photosAttached: number;
  photos: LeadPhoto[];
  photoError: boolean;
  ai: LeadReading;
  decidedAt: number | null;
  clientId: string;
  /** When the designer first looked at it in Studio (ms), or null: unread, shown with a blue dot on every device. */
  seenAt: number | null;
  /** null until the server starts drafting */
  draft: LeadDraft | null;
  /** a reply to the homeowner, drafted on request; never sent by the app */
  replyDraft: string;
}

/** Not-a-lead entries go for good this long after they were set aside. */
export const REJECTED_LEAD_DAYS = 30;

const str = (v: unknown, max = 10_000) => (typeof v === 'string' ? v.slice(0, max) : '');
const strList = (v: unknown) => (Array.isArray(v) ? v.filter((x): x is string => typeof x === 'string' && !!x.trim()) : []);
const KINDS: LeadPhotoKind[] = ['yard', 'inspiration', 'plan', 'other'];

function millis(v: unknown): number | null {
  if (typeof v === 'number' && Number.isFinite(v)) return v;
  if (v && typeof v === 'object') {
    const t = v as { toMillis?: () => number; seconds?: number; nanoseconds?: number };
    if (typeof t.toMillis === 'function') return t.toMillis();
    if (typeof t.seconds === 'number') return t.seconds * 1000 + Math.floor((t.nanoseconds ?? 0) / 1e6);
  }
  return null;
}

function parseReading(v: unknown): LeadReading {
  const r = (v && typeof v === 'object' ? v : {}) as Record<string, unknown>;
  const status = r.status === 'done' || r.status === 'failed' || r.status === 'skipped' ? r.status : 'pending';
  const photos: LeadReading['photos'] = [];
  if (Array.isArray(r.photos)) {
    for (const p of r.photos) {
      if (!p || typeof p !== 'object') continue;
      const index = Number((p as { index?: unknown }).index);
      if (!Number.isInteger(index) || index < 0) continue;
      const kind = (p as { kind?: unknown }).kind as LeadPhotoKind;
      photos.push({ index, kind: KINDS.includes(kind) ? kind : 'other', description: str((p as { description?: unknown }).description, 1000) });
    }
  }
  return {
    status,
    error: str(r.error, 500),
    isLead: typeof r.isLead === 'boolean' ? r.isLead : null,
    leadReason: str(r.leadReason, 300),
    summary: str(r.summary, 600),
    requestedWork: strList(r.requestedWork),
    addressFromMessage: str(r.addressFromMessage, 300),
    budget: str(r.budget, 120),
    timeline: str(r.timeline, 120),
    photos,
    requirements: str(r.requirements, 6000),
    openQuestions: strList(r.openQuestions).slice(0, 3),
  };
}

const TIERS = ['good', 'better', 'best'] as const;

function parseDraft(v: unknown): LeadDraft | null {
  if (!v || typeof v !== 'object') return null;
  const d = v as Record<string, unknown>;
  const status = d.status === 'done' || d.status === 'failed' || d.status === 'skipped' ? d.status : 'pending';
  const num = (n: unknown) => (typeof n === 'number' && Number.isFinite(n) && n > 0 ? Math.round(n) : 0);
  const options: ConceptOption[] = (Array.isArray(d.options) ? d.options : []).flatMap((o, i) => {
    if (!o || typeof o !== 'object') return [];
    const x = o as Record<string, unknown>;
    const name = str(x.name, 120);
    if (!name) return [];
    const tier = TIERS.includes(x.tier as ConceptOption['tier']) ? (x.tier as ConceptOption['tier']) : TIERS[Math.min(i, 2)];
    return [{ tier, name, summary: str(x.summary, 500), scope: strList(x.scope).slice(0, 12), budget: num(x.budget), low: num(x.low), high: num(x.high) }];
  });
  const l = (d.look && typeof d.look === 'object' ? d.look : {}) as Record<string, unknown>;
  const coord = (n: unknown) => (typeof n === 'number' && Number.isFinite(n) ? n : null);
  return {
    status,
    error: str(d.error, 300),
    style: d.style === 'sizes' ? 'sizes' : 'ideas',
    brief: str(d.brief, 1500),
    options,
    ownPrices: d.ownPrices === true,
    model: str(d.model, 80),
    look: {
      lat: coord(l.lat), lon: coord(l.lon), label: str(l.label, 300), aerialPath: str(l.aerialPath, 500),
      streetPath: str(l.streetPath, 500), note: str(l.note, 300), streetNote: str(l.streetNote, 300),
    },
  };
}

/** A lead document, or null when this version can't read it (newer schema or malformed). */
export function parseLeadDoc(id: string, d: Record<string, unknown> | undefined): Lead | null {
  if (!d || d.schemaVersion !== 1) return null;
  const name = str(d.name, 200);
  const email = str(d.email, 300);
  if (!name && !email) return null;
  const status: LeadStatus = d.status === 'accepted' || d.status === 'rejected' ? d.status : 'new';
  const photos: LeadPhoto[] = Array.isArray(d.photos)
    ? d.photos.flatMap((p) => {
      const path = str((p as { path?: unknown })?.path, 500);
      if (!path) return [];
      return [{ path, contentType: str((p as { contentType?: unknown }).contentType, 100), bytes: Number((p as { bytes?: unknown }).bytes) || 0 }];
    })
    : [];
  return {
    id,
    status,
    source: str(d.source, 100) || 'Website form',
    site: str(d.site, 120),
    receivedAt: millis(d.receivedAt),
    name,
    phone: str(d.phone, 100),
    email,
    address: str(d.address, 300),
    service: str(d.service, 120),
    message: str(d.message, 5000),
    photosAttached: Number(d.photosAttached) || photos.length,
    photos,
    photoError: d.photoError === true,
    ai: parseReading(d.ai),
    decidedAt: millis(d.decidedAt),
    clientId: str(d.clientId, 200),
    seenAt: millis(d.seenAt),
    draft: parseDraft(d.draft),
    replyDraft: str((d.replyDraft as { text?: unknown } | undefined)?.text, 4000),
  };
}

/** Newest first; a lead still waiting for the server's time sorts on top. */
export function sortLeads(leads: Lead[]): Lead[] {
  return [...leads].sort((a, b) => (b.receivedAt ?? Infinity) - (a.receivedAt ?? Infinity) || a.id.localeCompare(b.id));
}

export function newLeadCount(leads: Lead[]): number {
  return leads.filter((l) => l.status === 'new').length;
}

/** A lead nobody has looked at yet: new, never shown in Studio. Accepting or setting it aside also reads it. */
export function leadIsUnread(lead: Pick<Lead, 'status' | 'seenAt'>): boolean {
  return lead.status === 'new' && lead.seenAt === null;
}

/** The blue count on the Leads tab. */
export function unreadLeadCount(leads: Lead[]): number {
  return leads.filter(leadIsUnread).length;
}

/** Not-a-lead entries set aside longer than REJECTED_LEAD_DAYS ago, to remove. */
export function expiredLeads(leads: Lead[], now = Date.now()): Lead[] {
  const cutoff = now - REJECTED_LEAD_DAYS * 86_400_000;
  return leads.filter((l) => l.status === 'rejected' && l.decidedAt !== null && l.decidedAt < cutoff);
}

/** The address to use: the form's box, else one Gemini found in the message. */
export function leadAddress(lead: Lead): { address: string; fromMessage: boolean } {
  if (lead.address.trim()) return { address: lead.address.trim(), fromMessage: false };
  const found = lead.ai.status === 'done' ? lead.ai.addressFromMessage.trim() : '';
  return { address: found, fromMessage: !!found };
}

/** Digits only, without a leading US country code, so 585-555-0101 and (585) 555-0101 match. */
export function phoneKey(phone: string): string {
  const digits = phone.replace(/\D+/g, '');
  return digits.length === 11 && digits.startsWith('1') ? digits.slice(1) : digits;
}

/** An existing client with the same email, else the same phone (7 digits or more). Never matched by name alone. */
export function matchClient(lead: Pick<Lead, 'email' | 'phone'>, clients: ClientRecord[]): ClientRecord | null {
  const email = lead.email.trim().toLowerCase();
  if (email) {
    const byEmail = clients.find((c) => c.email.trim().toLowerCase() === email);
    if (byEmail) return byEmail;
  }
  const phone = phoneKey(lead.phone);
  if (phone.length >= 7) return clients.find((c) => phoneKey(c.phone) === phone) ?? null;
  return null;
}

const dateFmt = (ms: number | null) =>
  ms === null ? 'today' : new Intl.DateTimeFormat('en-US', { dateStyle: 'medium' }).format(new Date(ms));

/** The requirements text accepting a lead adds: Gemini's draft when there is one, then the homeowner's own words. */
export function leadRequirements(lead: Lead): string {
  const lines: string[] = [`Website request, ${dateFmt(lead.receivedAt)}${lead.service ? ` (${lead.service})` : ''}`];
  if (lead.ai.status === 'done' && lead.ai.requirements.trim()) lines.push('', lead.ai.requirements.trim());
  const inspiration = lead.ai.photos.filter((p) => p.kind === 'inspiration' && p.description.trim());
  if (inspiration.length) lines.push('', 'Inspiration photo:', ...inspiration.map((p) => `- ${p.description.trim()}`));
  if (lead.message.trim()) lines.push('', 'In their words:', lead.message.trim());
  return lines.join('\n');
}

/** The note accepting a lead adds to the client. */
export function leadNote(lead: Lead): string {
  const parts = [`From ${lead.site || 'the website form'} on ${dateFmt(lead.receivedAt)}.`];
  if (lead.service) parts.push(`Service: ${lead.service}.`);
  if (lead.photosAttached) parts.push(`${lead.photosAttached === 1 ? '1 photo' : `${lead.photosAttached} photos`} sent (in the lead and the email).`);
  if (lead.ai.budget) parts.push(`Budget: ${lead.ai.budget}.`);
  if (lead.ai.timeline) parts.push(`Timeline: ${lead.ai.timeline}.`);
  return parts.join(' ');
}

function append(existing: string | undefined, add: string, max: number): string {
  const base = (existing ?? '').trim();
  const joined = base ? `${base}\n\n${add}` : add;
  return joined.length > max ? joined.slice(0, max) : joined;
}

/**
 * What saveClient gets when a lead is accepted: a new client, or the matched one with the request added to its
 * requirements and notes (its own details are kept; blanks are filled from the lead).
 */
export function clientFromLead(lead: Lead, match: ClientRecord | null): Partial<ClientRecord> & { name: string } {
  const { address } = leadAddress(lead);
  if (match) {
    return {
      id: match.id,
      name: match.name,
      phone: match.phone || lead.phone,
      email: match.email || lead.email,
      address: match.address || address,
      requirements: append(match.requirements, leadRequirements(lead), REQUIREMENTS_MAX),
      notes: append(match.notes, leadNote(lead), 100_000),
    };
  }
  return {
    name: lead.name || lead.email,
    phone: lead.phone,
    email: lead.email,
    address,
    leadSource: 'Website',
    budgetRange: '',
    notes: leadNote(lead),
    requirements: leadRequirements(lead).slice(0, REQUIREMENTS_MAX),
  };
}

/** Every Storage file that belongs to a lead: the homeowner's photos and the quick look's aerial and street view. */
export function leadFiles(uid: string, lead: Lead): string[] {
  const prefix = `users/${uid}/leads/${lead.id}/`;
  return [...lead.photos.map((p) => p.path), lead.draft?.look.aerialPath ?? '', lead.draft?.look.streetPath ?? '']
    .filter((p) => p.startsWith(prefix));
}

/** "$18k to $24k" */
export function costRangeText(o: Pick<ConceptOption, 'low' | 'high' | 'budget'>): string {
  const k = (n: number) => (n >= 1000 ? `$${(Math.round(n / 100) / 10).toString()}k` : `$${n}`);
  if (o.low && o.high) return `${k(o.low)} to ${k(o.high)}`;
  return o.budget ? `about ${k(o.budget)}` : '';
}

/**
 * Phase 3: the concepts as a Design with AI option set (crm/aiHistory.ts addOptionSet), so the dialog opens with them
 * on the lead's design and can build any one without planning again.
 */
export function conceptPlan(lead: Lead): { brief: string; options: { tier: 'good' | 'better' | 'best'; name: string; summary: string; scope: string[]; budget: number }[]; style: 'ideas' | 'sizes' } | null {
  const d = lead.draft;
  if (!d || d.status !== 'done' || d.options.length === 0) return null;
  return {
    brief: d.brief,
    style: d.style,
    options: d.options.map((o) => ({ tier: o.tier, name: o.name, summary: o.summary, scope: o.scope, budget: o.budget })),
  };
}

/** A mailto: link that opens the reply in the designer's own email app, addressed to the homeowner. Nothing is sent. */
export function replyMailto(lead: Lead, text: string): string {
  const subject = `Your estimate request${lead.service ? `: ${lead.service}` : ''}`;
  return `mailto:${encodeURIComponent(lead.email)}?subject=${encodeURIComponent(subject)}&body=${encodeURIComponent(text)}`;
}
