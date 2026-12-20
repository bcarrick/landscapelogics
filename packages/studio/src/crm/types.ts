// Design-to-Close CRM types, pipeline stage definitions, and formatting helpers.

export type ProjectStatus =
  | 'lead'
  | 'site-visit'
  | 'designing'
  | 'proposal-sent'
  | 'approved'
  | 'in-construction'
  | 'completed'
  | 'archived';

export type OptionTier = '' | 'good' | 'better' | 'best';

export type ActivityKind = 'note' | 'call' | 'email' | 'visit' | 'proposal' | 'revision' | 'status';

export interface ActivityEntry {
  id: string;
  /** epoch ms */
  date: number;
  kind: ActivityKind;
  text: string;
}

export interface RevisionItem {
  id: string;
  text: string;
  done: boolean;
  createdAt: number;
  /** optional estimated price delta (+/- USD) for change orders */
  costDelta?: number;
}

export interface FieldChecklistItem {
  visitId: string;
  id: string;
  zone: string;
  text: string;
  done: boolean;
}

export interface ProposalAddOn {
  id: string;
  label: string;
  description?: string;
  price: number;
  selected?: boolean;
}

export interface SetbackConfig {
  enabled: boolean;
  /** meters */
  front: number;
  rear: number;
  side: number;
  /** max allowable impervious lot coverage percent (e.g. 45) */
  maxImperviousPct: number;
}

export interface FinancingConfig {
  enabled: boolean;
  /** annual percentage rate (e.g. 7.99) */
  apr: number;
  /** term in months (e.g. 120) */
  termMonths: number;
  /** optional lender / financing partner label (e.g. "HFS Financial") */
  provider?: string;
}

export interface ProjectCrm {
  status: ProjectStatus;
  clientId?: string;
  optionTier?: OptionTier;
  optionLabel?: string;
  /** ISO YYYY-MM-DD */
  followUpDate?: string;
  followUpNote?: string;
  leadSource?: string;
  budgetRange?: string;
  /** numeric target budget in USD for live editor gauge */
  budgetTarget?: number;
  setbacks?: SetbackConfig;
  financing?: FinancingConfig;
  quoteNumber?: string;
  /** ISO YYYY-MM-DD */
  validUntil?: string;
  depositPercent?: number;
  paymentSchedule?: string;
  terms?: string;
  optionalAddOns?: ProposalAddOn[];
  fieldChecklist?: FieldChecklistItem[];
  activities?: ActivityEntry[];
  revisions?: RevisionItem[];
  /** what the client asked for, when the design has no saved client (see crm/requirements.ts) */
  requirements?: string;
  /** the Design with AI dialog's drafted brief and options on the "before" design (crm/requirements.ts SavedAiPlan) */
  aiPlan?: unknown;
  /** on a design option the AI built: the brief and the option it came from (crm/requirements.ts SavedAiBrief) */
  aiBrief?: unknown;
  /** every set of proposal options Design with AI drafted on this design, newest first (crm/aiHistory.ts) */
  aiOptionSets?: unknown;
  /** every "Edit this design" request Design with AI ran on this design, newest first (crm/aiHistory.ts) */
  aiEdits?: unknown;
  /** the newest idea cards Gemini suggested for this design in AI proposal options (ai/ideas.ts SavedIdeas) */
  aiIdeas?: unknown;
}

export interface ClientRecord {
  id: string;
  name: string;
  phone: string;
  email: string;
  address: string;
  leadSource: string;
  budgetRange: string;
  notes: string;
  /** what the client asked for: the Design with AI dialog fills it in and starts from it (crm/requirements.ts) */
  requirements?: string;
  captureFolder?: string;
  created: number;
  modified: number;
}

export interface StageMeta {
  id: ProjectStatus;
  label: string;
  short: string;
  color: string;
  bg: string;
  active: boolean;
}

export const PIPELINE_STAGES: StageMeta[] = [
  { id: 'lead', label: 'Lead', short: 'Lead', color: '#74c0fc', bg: 'rgba(116, 192, 252, 0.14)', active: true },
  { id: 'site-visit', label: 'Site Visit', short: 'Site Visit', color: '#66d9e8', bg: 'rgba(102, 217, 232, 0.14)', active: true },
  { id: 'designing', label: 'Designing', short: 'Designing', color: '#b197fc', bg: 'rgba(177, 151, 252, 0.14)', active: true },
  { id: 'proposal-sent', label: 'Proposal Sent', short: 'Proposal', color: '#ffd43b', bg: 'rgba(255, 212, 59, 0.16)', active: true },
  { id: 'approved', label: 'Approved', short: 'Approved', color: '#63e6be', bg: 'rgba(99, 230, 190, 0.16)', active: true },
  { id: 'in-construction', label: 'In Construction', short: 'Building', color: '#ffa94d', bg: 'rgba(255, 169, 77, 0.16)', active: true },
  { id: 'completed', label: 'Completed', short: 'Done', color: '#8ce99a', bg: 'rgba(140, 233, 154, 0.14)', active: false },
  { id: 'archived', label: 'Archived / Lost', short: 'Archived', color: '#868e96', bg: 'rgba(134, 142, 150, 0.14)', active: false },
];

export const ACTIVE_BOARD_STAGES: ProjectStatus[] = [
  'lead',
  'site-visit',
  'designing',
  'proposal-sent',
  'approved',
  'in-construction',
  'completed',
];

export const LEAD_SOURCES = [
  'Referral',
  'Website',
  'Google Search',
  'Instagram / Social',
  'Yard Sign',
  'Repeat Client',
  'Builder / Architect',
  'Houzz / Nextdoor',
  'Other',
];

export const BUDGET_RANGES = [
  'Under $15k',
  '$15k – $30k',
  '$30k – $60k',
  '$60k – $100k',
  '$100k – $200k',
  '$200k+',
];

export const DEFAULT_PAYMENT_SCHEDULE =
  '50% deposit upon proposal approval; 40% upon mobilization & material delivery; 10% balance upon final walkthrough and completion.';

export const DEFAULT_PROPOSAL_TERMS =
  '1. Scope: Work includes materials, installation, and site cleanup as detailed in this proposal and accompanying plans.\n' +
  '2. Pricing & Validity: Pricing is valid for 30 days from issue date. Unforeseen underground utilities, rock excavation, or client-requested changes will be billed via written change order.\n' +
  '3. Permits & Utilities: Public utility locates will be requested prior to excavation. Client is responsible for HOA architectural approvals unless otherwise specified.\n' +
  '4. Plant Warranty: Nursery stock is guaranteed healthy at installation; warranty coverage requires proper watering and maintenance per care instructions.';

export function stageMeta(status?: ProjectStatus): StageMeta {
  return PIPELINE_STAGES.find((s) => s.id === status) ?? PIPELINE_STAGES[2];
}

export function todayISO(offsetDays = 0): string {
  const d = new Date();
  d.setDate(d.getDate() + offsetDays);
  const y = d.getFullYear();
  const m = String(d.getMonth() + 1).padStart(2, '0');
  const day = String(d.getDate()).padStart(2, '0');
  return `${y}-${m}-${day}`;
}

/** A new quote's number, LL-<year>-<10000…99999>, from the project id (the Mac's FieldVisits.quoteNumber matches). */
export function generateQuoteNumber(projectId?: string): string {
  const yr = new Date().getFullYear();
  let hash = 0;
  const src = projectId || String(Date.now());
  for (let i = 0; i < src.length; i++) hash = (hash * 31 + src.charCodeAt(i)) & 0xfffffff;
  return `LL-${yr}-${String(10000 + (hash % 90000))}`;
}

/** Stages a copied design starts over from: a copy hasn't been sent, approved or built yet. */
const EARLY_STAGES: ProjectStatus[] = ['lead', 'site-visit', 'designing'];

/** The CRM fields of a copy of a project (Duplicate, Branch Option): a fresh quote, back to Designing at most. */
export function copiedProjectCrm(src: ProjectCrm | undefined, copyId: string): ProjectCrm {
  const base = defaultProjectCrm(copyId);
  const crm: ProjectCrm = { ...base, ...(src ?? {}), quoteNumber: base.quoteNumber, validUntil: base.validUntil, activities: [], revisions: [] };
  if (!EARLY_STAGES.includes(crm.status)) crm.status = 'designing';
  delete crm.followUpDate;
  delete crm.followUpNote;
  // The drafted AI plan belongs to the design it was drafted on (the "before"), not to its copies.
  delete crm.aiPlan;
  delete crm.aiOptionSets;
  delete crm.aiEdits;
  delete crm.aiIdeas;
  return crm;
}

export const DEFAULT_SETBACKS: SetbackConfig = {
  enabled: false,
  front: 6.096, // 20 ft
  rear: 4.572, // 15 ft
  side: 1.524, // 5 ft
  maxImperviousPct: 45,
};

export const DEFAULT_FINANCING: FinancingConfig = {
  enabled: true,
  apr: 7.99,
  termMonths: 120,
};

export function monthlyPayment(principal: number, apr: number, months: number): number {
  if (principal <= 0 || months <= 0) return 0;
  if (apr <= 0.0001) return principal / months;
  const r = apr / 100 / 12;
  const pow = Math.pow(1 + r, months);
  return (principal * (r * pow)) / (pow - 1);
}

/** Extracts an upper numeric target from labels like "$30k – $60k" or "$200k+". */
export function parseBudgetRangeTarget(range?: string): number {
  if (!range) return 0;
  const matches = [...range.matchAll(/\$(\d+(?:\.\d+)?)\s*([kKmM])?/g)];
  if (!matches.length) return 0;
  const last = matches[matches.length - 1];
  const n = Number(last[1]);
  const mult = last[2]?.toLowerCase() === 'm' ? 1_000_000 : last[2]?.toLowerCase() === 'k' ? 1000 : 1;
  return isFinite(n) ? n * mult : 0;
}

export function defaultProjectCrm(projectId?: string): ProjectCrm {
  return {
    status: 'designing',
    optionTier: '',
    optionLabel: '',
    setbacks: { ...DEFAULT_SETBACKS },
    financing: { ...DEFAULT_FINANCING },
    quoteNumber: generateQuoteNumber(projectId),
    validUntil: todayISO(30),
    depositPercent: 50,
    paymentSchedule: DEFAULT_PAYMENT_SCHEDULE,
    terms: DEFAULT_PROPOSAL_TERMS,
    optionalAddOns: [],
    activities: [],
    revisions: [],
  };
}

/** Days until followUpDate (negative = overdue, 0 = due today, positive = upcoming). */
export function followUpDaysDiff(isoDate?: string): number | null {
  if (!isoDate) return null;
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(isoDate.trim());
  if (!m) return null;
  const target = new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3]));
  const now = new Date();
  const today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
  return Math.round((target.getTime() - today.getTime()) / (24 * 60 * 60 * 1000));
}

export function formatFollowUpBadge(isoDate?: string): { text: string; tone: 'overdue' | 'today' | 'soon' | 'future' } | null {
  const diff = followUpDaysDiff(isoDate);
  if (diff === null) return null;
  if (diff < 0) return { text: `Overdue ${Math.abs(diff)}d`, tone: 'overdue' };
  if (diff === 0) return { text: 'Due today', tone: 'today' };
  if (diff <= 3) return { text: `In ${diff}d`, tone: 'soon' };
  return { text: isoDate!, tone: 'future' };
}

export function optionTierLabel(tier?: OptionTier, custom?: string): string {
  if (custom && custom.trim()) return custom.trim();
  if (tier === 'good') return 'Good (Option A)';
  if (tier === 'better') return 'Better (Option B)';
  if (tier === 'best') return 'Best (Option C)';
  return '';
}
