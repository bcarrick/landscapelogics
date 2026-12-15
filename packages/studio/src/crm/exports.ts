// Clean handoff to external CRMs & accounting tools (Jobber, QuickBooks, LMN, Aspire, HubSpot) + Email Proposal launcher.
import type { Project } from '../model/types';
import type { SiteModel } from '../model/site';
import type { ClientRecord } from './types';
import { defaultProjectCrm, stageMeta, todayISO } from './types';
import type { ProjectMeta } from '../app/persistence';
import { downloadBlob, safeName } from '../app/persistence';
import { computeEstimate } from '../data/smartData';
import { fmtMoney } from '../lib/units';
import { isTauri, openPathDefaultNative } from '@landscapelogics/platform';
import { store } from '../app/store';
import { uid } from '../lib/random';

export type CrmExportPlatform = 'jobber' | 'quickbooks' | 'lmn' | 'aspire' | 'hubspot' | 'universal';

export const CRM_EXPORT_PLATFORMS: { id: CrmExportPlatform; label: string; desc: string }[] = [
  { id: 'jobber', label: 'Jobber', desc: 'Quote & client CSV formatted for Jobber import' },
  { id: 'quickbooks', label: 'QuickBooks Online', desc: 'Estimate & customer CSV for QuickBooks' },
  { id: 'lmn', label: 'LMN', desc: 'Landscape takeoff CSV with work areas & cost codes' },
  { id: 'aspire', label: 'Aspire', desc: 'Opportunity & item takeoff CSV for Aspire' },
  { id: 'hubspot', label: 'HubSpot', desc: 'Contacts & Deals pipeline CSV for HubSpot' },
  { id: 'universal', label: 'Universal CSV', desc: 'Clean spreadsheet CSV for Excel / Google Sheets' },
];

function csvCell(v: unknown): string {
  const s = v === null || v === undefined ? '' : String(v);
  if (/[",\r\n]/.test(s)) return `"${s.replace(/"/g, '""')}"`;
  return s;
}

function toCsv(headers: string[], rows: unknown[][]): string {
  return [headers.map(csvCell).join(','), ...rows.map((r) => r.map(csvCell).join(','))].join('\r\n');
}

function splitName(full: string): [string, string] {
  const parts = full.trim().split(/\s+/).filter(Boolean);
  if (parts.length === 0) return ['', ''];
  if (parts.length === 1) return [parts[0], ''];
  return [parts[0], parts.slice(1).join(' ')];
}

function splitAddress(addr: string): { street: string; city: string; state: string; zip: string } {
  const parts = addr.split(',').map((s) => s.trim());
  const street = parts[0] ?? '';
  const city = parts[1] ?? '';
  const sz = (parts[2] ?? '').trim();
  const m = /^([A-Za-z]{2})\s+(\d{5}(?:-\d{4})?)$/.exec(sz);
  return {
    street,
    city,
    state: m ? m[1] : sz,
    zip: m ? m[2] : parts[3] ?? '',
  };
}

/** Export a single project's estimate & client record formatted for the chosen CRM / accounting platform. */
export function exportProjectForPlatform(project: Project, site: SiteModel, platform: CrmExportPlatform) {
  const est = computeEstimate(project, site);
  const crm = { ...defaultProjectCrm(project.id), ...(project.crm ?? {}) };
  const total = est.reduce((s, l) => s + l.total, 0);
  const issueDate = todayISO(0);
  const expDate = crm.validUntil || todayISO(30);
  const clientName = project.info.client || project.name;
  const [first, last] = splitName(clientName);
  const addr = splitAddress(project.info.address || '');
  const stage = stageMeta(crm.status);

  let csv = '';
  let suffix: string = platform;

  switch (platform) {
    case 'jobber': {
      csv = toCsv(
        ['Client Name', 'First Name', 'Last Name', 'Email', 'Phone Number', 'Property Street', 'Quote Number', 'Item Name', 'Description', 'Quantity', 'Unit', 'Unit Cost', 'Total'],
        est.map((l) => [
          clientName,
          first,
          last,
          project.info.clientEmail,
          project.info.clientPhone,
          project.info.address,
          crm.quoteNumber ?? '',
          l.label,
          `${project.name} — ${l.category}`,
          l.qty,
          l.unit,
          l.unitPrice.toFixed(2),
          l.total.toFixed(2),
        ]),
      );
      suffix = 'jobber-quote';
      break;
    }
    case 'quickbooks': {
      csv = toCsv(
        ['*EstimateNo', '*Customer', '*EstimateDate', 'ExpirationDate', 'CustomerEmail', 'BillingAddress', 'Product/Service', 'Description', 'Qty', 'Rate', 'Amount'],
        est.map((l) => [
          crm.quoteNumber ?? project.id,
          clientName,
          issueDate,
          expDate,
          project.info.clientEmail,
          project.info.address,
          l.label,
          `${l.category} (${l.unit})`,
          l.qty,
          l.unitPrice.toFixed(2),
          l.total.toFixed(2),
        ]),
      );
      suffix = 'quickbooks-estimate';
      break;
    }
    case 'lmn': {
      csv = toCsv(
        ['Estimate Name', 'Customer', 'Work Area', 'Cost Code', 'Item Name', 'Quantity', 'Unit', 'Unit Price', 'Extended Price'],
        est.map((l) => [
          project.name,
          clientName,
          l.category.charAt(0).toUpperCase() + l.category.slice(1),
          l.key,
          l.label,
          l.qty,
          l.unit,
          l.unitPrice.toFixed(2),
          l.total.toFixed(2),
        ]),
      );
      suffix = 'lmn-takeoff';
      break;
    }
    case 'aspire': {
      csv = toCsv(
        ['Opportunity Name', 'Property Name', 'Property Address', 'Contact Name', 'Contact Email', 'Service Group', 'Item', 'Quantity', 'Unit', 'Unit Price', 'Total Price'],
        est.map((l) => [
          project.name,
          `${clientName} Residence`,
          project.info.address,
          clientName,
          project.info.clientEmail,
          l.category,
          l.label,
          l.qty,
          l.unit,
          l.unitPrice.toFixed(2),
          l.total.toFixed(2),
        ]),
      );
      suffix = 'aspire-opportunity';
      break;
    }
    case 'hubspot': {
      csv = toCsv(
        ['Email', 'First Name', 'Last Name', 'Phone Number', 'Street Address', 'City', 'State/Region', 'Postal Code', 'Deal Name', 'Deal Stage', 'Amount', 'Close Date', 'Lead Source', 'Quote Number'],
        [
          [
            project.info.clientEmail,
            first,
            last,
            project.info.clientPhone,
            addr.street,
            addr.city,
            addr.state,
            addr.zip,
            project.name,
            stage.label,
            total.toFixed(2),
            expDate,
            crm.leadSource ?? '',
            crm.quoteNumber ?? '',
          ],
        ],
      );
      suffix = 'hubspot-deal';
      break;
    }
    default: {
      csv = toCsv(
        ['Quote #', 'Project', 'Client', 'Stage', 'Category', 'Item', 'Qty', 'Unit', 'Unit Price', 'Total'],
        [
          ...est.map((l) => [
            crm.quoteNumber ?? '',
            project.name,
            clientName,
            stage.label,
            l.category,
            l.label,
            l.qty,
            l.unit,
            l.unitPrice.toFixed(2),
            l.total.toFixed(2),
          ]),
          ['', project.name, clientName, stage.label, 'TOTAL', 'Project Total', '', '', '', total.toFixed(2)],
        ],
      );
      suffix = 'estimate-crm';
      break;
    }
  }

  const filename = `${safeName(project.name)}-${suffix}.csv`;
  downloadBlob(new Blob([csv], { type: 'text/csv;charset=utf-8' }), filename);
  store.toast(`Exported ${filename}`, 'success');
}

/** Export the full Client Directory + Pipeline deals from the Home screen. */
export function exportClientsAndPipeline(
  clients: ClientRecord[],
  projects: ProjectMeta[],
  platform: CrmExportPlatform,
) {
  let csv = '';
  let name = `landscapelogics-${platform}-export.csv`;

  if (platform === 'jobber') {
    csv = toCsv(
      ['First Name', 'Last Name', 'Company Name', 'Email', 'Phone Number', 'Street 1', 'City', 'State', 'Zip', 'Lead Source', 'Notes'],
      clients.map((c) => {
        const [f, l] = splitName(c.name);
        const a = splitAddress(c.address);
        return [f, l, '', c.email, c.phone, a.street, a.city, a.state, a.zip, c.leadSource, c.notes];
      }),
    );
    name = 'landscapelogics-jobber-clients.csv';
  } else if (platform === 'quickbooks') {
    csv = toCsv(
      ['Name', 'Email', 'Phone', 'Street', 'City', 'State', 'ZIP', 'Notes'],
      clients.map((c) => {
        const a = splitAddress(c.address);
        return [c.name, c.email, c.phone, a.street, a.city, a.state, a.zip, `${c.budgetRange ? `Budget: ${c.budgetRange}. ` : ''}${c.notes}`];
      }),
    );
    name = 'landscapelogics-quickbooks-customers.csv';
  } else if (platform === 'hubspot') {
    csv = toCsv(
      ['Deal Name', 'Deal Stage', 'Amount', 'Client Name', 'Email', 'Phone Number', 'Property Address', 'Quote Number', 'Follow-Up Date', 'Option'],
      projects.map((p) => [
        p.name,
        stageMeta(p.status).label,
        (p.estimateTotal ?? 0).toFixed(2),
        p.client ?? '',
        p.clientEmail ?? '',
        p.clientPhone ?? '',
        p.address ?? '',
        p.quoteNumber ?? '',
        p.followUpDate ?? '',
        p.optionLabel || p.optionTier || '',
      ]),
    );
    name = 'landscapelogics-hubspot-pipeline.csv';
  } else {
    csv = toCsv(
      ['Project', 'Option', 'Stage', 'Estimate ($)', 'Client', 'Phone', 'Email', 'Address', 'Quote #', 'Follow-Up Date', 'Open Revisions', 'Last Modified'],
      projects.map((p) => [
        p.name,
        p.optionLabel || p.optionTier || '',
        stageMeta(p.status).label,
        (p.estimateTotal ?? 0).toFixed(2),
        p.client ?? '',
        p.clientPhone ?? '',
        p.clientEmail ?? '',
        p.address ?? '',
        p.quoteNumber ?? '',
        p.followUpDate ?? '',
        p.pendingRevisions ?? 0,
        new Date(p.modified).toISOString().slice(0, 10),
      ]),
    );
    name = 'landscapelogics-pipeline.csv';
  }

  downloadBlob(new Blob([csv], { type: 'text/csv;charset=utf-8' }), name);
  store.toast(`Exported ${name}`, 'success');
}

/** Open the user's default email client with a polished, pre-filled proposal email and log the touchpoint. */
export function launchEmailProposal(project: Project, site: SiteModel) {
  const est = computeEstimate(project, site);
  const total = est.reduce((s, l) => s + l.total, 0);
  const crm = { ...defaultProjectCrm(project.id), ...(project.crm ?? {}) };
  const to = (project.info.clientEmail || '').trim();
  const clientFirst = splitName(project.info.client || '')[0] || 'there';
  const company = project.info.company || store.get().config.company || 'Landscape Logics Landscape Studio';
  const designer = project.info.designer || store.get().config.designer || '';
  const topLines = est
    .filter((l) => l.total > 0)
    .sort((a, b) => b.total - a.total)
    .slice(0, 5)
    .map((l) => `  • ${l.label}: ${fmtMoney(l.total)}`)
    .join('\n');

  const subject = `Landscape Design Proposal — ${project.name}${crm.quoteNumber ? ` (${crm.quoteNumber})` : ''}`;
  const bodyLines = [
    `Hi ${clientFirst},`,
    '',
    `Thank you for the opportunity to design ${project.info.address ? `your outdoor space at ${project.info.address}` : 'your outdoor living space'}.`,
    '',
    `Here is a summary of your proposal (${crm.quoteNumber || project.name}):`,
    topLines ? `\nScope Highlights:\n${topLines}\n` : '',
    `Estimated Project Investment: ${fmtMoney(total)}`,
    crm.depositPercent ? `Deposit to Schedule: ${crm.depositPercent}% (${fmtMoney((total * crm.depositPercent) / 100)})` : '',
    crm.validUntil ? `Proposal Valid Through: ${crm.validUntil}` : '',
    '',
    'I have attached the full illustrated proposal PDF with 3D renderings, the 2D site plan, plant schedule, and itemized estimate. Please let me know if you have any questions or would like to walk through any options together.',
    '',
    'Best regards,',
    designer || company,
    designer && company ? company : '',
  ]
    .filter((line, idx, arr) => !(line === '' && arr[idx - 1] === ''))
    .join('\n');

  const mailto = `mailto:${encodeURIComponent(to)}?subject=${encodeURIComponent(subject)}&body=${encodeURIComponent(bodyLines)}`;

  if (isTauri()) {
    void openPathDefaultNative(mailto).catch(() => {
      window.location.href = mailto;
    });
  } else {
    window.location.href = mailto;
  }

  // Record the email touchpoint on the active project
  if (store.get().project.id === project.id) {
    store.update((d) => {
      if (!d.crm) d.crm = defaultProjectCrm(d.id);
      d.crm.activities = [
        {
          id: uid('act'),
          date: Date.now(),
          kind: 'email',
          text: `Prepared proposal email${to ? ` to ${to}` : ''} (${fmtMoney(total)})`,
        },
        ...(d.crm.activities ?? []),
      ];
    });
  }
  store.toast(to ? `Opened email draft to ${to}` : 'Opened email draft (add client email in Details to pre-fill)', 'info');
}
