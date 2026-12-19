// A project's summary for lists (Home, the pipeline, the cloud record): name, client, stage, estimate and so on.
// Pure (no storage or browser APIs), so Landscape Logics for Mac runs this same code to write cloud records
// (scripts/export-native-interop.mjs).
import type { Project } from '../model/types';
import type { OptionTier, ProjectStatus } from '../crm/types';
import { defaultProjectCrm } from '../crm/types';
import { SiteModel } from '../model/site';
import { computeEstimate } from '../data/smartData';

export interface ProjectMeta {
  id: string;
  name: string;
  modified: number;
  thumb?: string;
  client?: string;
  clientId?: string;
  clientPhone?: string;
  clientEmail?: string;
  address?: string;
  objects: number;
  status?: ProjectStatus;
  estimateTotal?: number;
  followUpDate?: string;
  followUpNote?: string;
  optionTier?: OptionTier;
  optionLabel?: string;
  quoteNumber?: string;
  pendingRevisions?: number;
  /**
   * This device's project list only, never the account's records (other app versions refuse keys they don't know):
   * the design Design with AI built this one from, so the Projects page can stack them (crm/projectStacks.ts).
   */
  stackOf?: string;
}

/** The keys of ProjectMeta kept only in this device's project list. */
const LOCAL_ONLY_META_KEYS = ['stackOf'] as const;

/** A project's summary as the account's record holds it: without the keys kept only on this device. */
export function cloudMeta(meta: ProjectMeta): ProjectMeta {
  const out = { ...meta };
  for (const k of LOCAL_ONLY_META_KEYS) delete out[k];
  return out;
}

function computeProjectEstimateTotal(p: Project): number {
  try {
    const site = new SiteModel(p);
    const est = computeEstimate(p, site);
    return Math.round(est.reduce((sum, l) => sum + l.total, 0) * 100) / 100;
  } catch {
    return 0;
  }
}

export function metaFromProject(copy: Project, thumb?: string): ProjectMeta {
  const crm = copy.crm ?? defaultProjectCrm(copy.id);
  const pendingRevisions = (crm.revisions ?? []).filter((r) => !r.done).length;
  return {
    id: copy.id,
    name: copy.name,
    modified: copy.modified,
    client: copy.info.client || undefined,
    clientId: crm.clientId,
    clientPhone: copy.info.clientPhone || undefined,
    clientEmail: copy.info.clientEmail || undefined,
    address: copy.info.address || undefined,
    objects: copy.objects.length,
    status: crm.status ?? 'designing',
    estimateTotal: computeProjectEstimateTotal(copy),
    followUpDate: crm.followUpDate || undefined,
    followUpNote: crm.followUpNote || undefined,
    optionTier: crm.optionTier || '',
    optionLabel: crm.optionLabel || undefined,
    quoteNumber: crm.quoteNumber || undefined,
    pendingRevisions,
    ...(thumb ? { thumb } : {}),
  };
}
