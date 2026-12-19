// Website leads, phase 3: capturing an accepted lead's property. The Leads inbox opens Property Capture with the
// lead's address and this hand-off; when the capture finishes, its design becomes the lead's design: linked to the
// client, at the Lead stage, with the lead's concept options saved as a Design with AI option set, so the dialog can
// build any of them without planning again. Pure, so tests/unit covers it.
import type { Project } from '../model/types';
import { defaultProjectCrm, type ActivityEntry } from '../crm/types';
import { addOptionSet } from '../crm/aiHistory';
import type { ProposalPlan } from '../ai/designPrompts';
import { uid } from '../lib/random';
import type { ClientRecord } from '../crm/types';
import { conceptPlan, leadAddress, leadRequirements, type Lead } from '../cloud/leadModel';

export interface CaptureHandoff {
  leadId: string;
  address: string;
  clientId: string;
  clientName: string;
  /** "Website" */
  leadSource: string;
  /** the request the concepts were drafted from (the option set's customer input) */
  input: string;
  /** the lead's three concepts, or null when none were drafted */
  plan: ProposalPlan | null;
  model?: string;
  /** e.g. "Armstrong Property Care website form, Dec 18, 2026" */
  from: string;
}

/** The captured design, made the lead's design. Returns a changed copy. */
export function applyCaptureHandoff(design: Project, h: CaptureHandoff, now = Date.now()): Project {
  const p: Project = structuredClone(design);
  p.info.client = h.clientName || p.info.client;
  if (!p.info.address?.trim()) p.info.address = h.address;
  const crm = p.crm ?? defaultProjectCrm(p.id);
  crm.status = 'lead';
  crm.clientId = h.clientId;
  crm.leadSource = h.leadSource || crm.leadSource;
  const activity: ActivityEntry = { id: uid('act'), date: now, kind: 'note', text: `Lead from the ${h.from}. Property captured from the lead.` };
  crm.activities = [activity, ...(crm.activities ?? [])];
  if (h.plan && h.plan.options.length) {
    addOptionSet(crm, { id: uid('set'), plan: h.plan, customerInput: h.input, model: h.model, style: h.plan.style, now });
  }
  p.crm = crm;
  return p;
}

const dateFmt = new Intl.DateTimeFormat('en-US', { dateStyle: 'medium' });

/** What Property Capture needs to make the captured design the lead's design. */
export function leadHandoff(lead: Lead, client: Pick<ClientRecord, 'id' | 'name'>): CaptureHandoff {
  return {
    leadId: lead.id,
    address: leadAddress(lead).address,
    clientId: client.id,
    clientName: client.name,
    leadSource: 'Website',
    input: leadRequirements(lead),
    plan: conceptPlan(lead),
    model: lead.draft?.model || undefined,
    from: `${lead.site || 'website'} form${lead.receivedAt ? `, ${dateFmt.format(new Date(lead.receivedAt))}` : ''}`,
  };
}
