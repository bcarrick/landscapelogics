// Proposal Studio modal: configure quote details, optional add-ons, sections, and generate a Branded Client Proposal PDF.
import { useMemo, useState } from 'react';
import { X, FileText, Plus, Trash2, Mail, Sparkles } from 'lucide-react';
import { store, useStore } from '../app/store';
import { uid } from '../lib/random';
import { defaultProjectCrm, DEFAULT_FINANCING, monthlyPayment, type ProposalAddOn } from './types';
import { generateProposalPDF } from './proposalPdf';
import { keepPdfInAccount } from './SavedDocuments';
import { launchEmailProposal } from './exports';
import { computeEstimate } from '../data/smartData';
import { fmtMoney } from '../lib/units';
import { Row, Button, TextInput, NumberInput, Toggle } from '../ui/kit';

function ensureCrm(d: any) {
  if (!d.crm) d.crm = defaultProjectCrm(d.id);
  return d.crm;
}

export function ProposalDialog({ onClose }: { onClose: () => void }) {
  const project = useStore((s) => s.project);
  const crm = { ...defaultProjectCrm(project.id), ...(project.crm ?? {}) };
  const est = useMemo(() => computeEstimate(project, store.site()), [project]);
  const subtotal = useMemo(() => est.reduce((s, l) => s + l.total, 0), [est]);
  const depositPct = crm.depositPercent ?? 50;
  const depositAmt = (subtotal * depositPct) / 100;
  const fin = { ...DEFAULT_FINANCING, ...(crm.financing ?? {}) };
  const monthlyAmt = fin.enabled && subtotal > 0 ? monthlyPayment(subtotal, fin.apr, fin.termMonths) : 0;
  const addOns: ProposalAddOn[] = crm.optionalAddOns ?? [];

  const [includeSitePlan, setIncludeSitePlan] = useState(true);
  const [includeGallery, setIncludeGallery] = useState(true);
  const [includePlants, setIncludePlants] = useState(true);
  const [includeBloomCalendar, setIncludeBloomCalendar] = useState(true);
  const [includeFieldChecklist, setIncludeFieldChecklist] = useState(false);
  const [includeTerms, setIncludeTerms] = useState(true);
  const [markSent, setMarkSent] = useState(crm.status !== 'approved' && crm.status !== 'in-construction' && crm.status !== 'completed');
  const [busy, setBusy] = useState('');

  const addOptionalLine = () => {
    store.update((d) => {
      const c = ensureCrm(d);
      if (!c.optionalAddOns) c.optionalAddOns = [];
      c.optionalAddOns.push({
        id: uid('add'),
        label: 'Low-Voltage Landscape Lighting Package',
        description: 'Transformer + path & uplights installed',
        price: 2850,
      });
    });
  };

  const handleGenerate = async () => {
    if (busy) return;
    setBusy('Preparing proposal…');
    try {
      const pdf = await generateProposalPDF(project, store.site(), {
        includeSitePlan,
        includeGallery,
        includePlants,
        includeBloomCalendar,
        includeTerms,
        includeFieldChecklist,
        onProgress: setBusy,
      });
      keepPdfInAccount(project, 'proposal', pdf, subtotal);
      store.update((d) => {
        const c = ensureCrm(d);
        if (markSent && c.status !== 'approved' && c.status !== 'in-construction' && c.status !== 'completed') {
          c.status = 'proposal-sent';
        }
        c.activities = [
          {
            id: uid('act'),
            date: Date.now(),
            kind: 'proposal',
            text: `Generated Branded Proposal PDF (${c.quoteNumber || 'Quote'}) — ${fmtMoney(subtotal)}`,
          },
          ...(c.activities ?? []),
        ];
      });
      store.toast('Proposal PDF generated!', 'success');
      onClose();
    } catch (e) {
      store.toast('Proposal PDF failed: ' + (e as Error).message, 'error');
    } finally {
      setBusy('');
    }
  };

  return (
    <div className="modal-back" onPointerDown={(e) => e.target === e.currentTarget && !busy && onClose()}>
      <div className="modal wide">
        <div className="modal-head">
          <Sparkles size={15} color="var(--accent-bright)" />
          <span className="grow">Branded Client Proposal PDF</span>
          <button className="icon-btn" disabled={!!busy} onClick={onClose} aria-label="Close">
            <X size={16} />
          </button>
        </div>

        <div className="modal-body" style={{ gap: 10 }}>
          {/* Live Summary Banner */}
          <div className="proposal-summary-bar">
            <div>
              <span>Client</span>
              <b>{project.info.client || 'Not set (edit in Details)'}</b>
            </div>
            <div>
              <span>Estimated Total</span>
              <b style={{ color: 'var(--accent-bright)' }}>{fmtMoney(subtotal)}</b>
            </div>
            <div>
              <span>Deposit ({depositPct}%)</span>
              <b>{fmtMoney(depositAmt)}</b>
            </div>
            <div>
              <span>Est. Financing</span>
              <b>{fin.enabled && monthlyAmt > 0 ? `${fmtMoney(monthlyAmt)}/mo` : 'Off'}</b>
            </div>
          </div>

          <div className="proposal-cols">
            {/* Left column: Quote metadata & sections */}
            <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
              <div className="proposal-subhead">Quote &amp; Payment Terms</div>
              <Row label="Quote #">
                <TextInput value={crm.quoteNumber ?? ''} onChange={(v) => store.update((d) => void (ensureCrm(d).quoteNumber = v))} />
              </Row>
              <Row label="Valid until">
                <input
                  className="input"
                  type="date"
                  value={crm.validUntil ?? ''}
                  onChange={(e) => store.update((d) => void (ensureCrm(d).validUntil = e.target.value))}
                />
              </Row>
              <Row label="Deposit %">
                <NumberInput
                  value={depositPct}
                  min={0}
                  max={100}
                  step={5}
                  suffix="%"
                  onChange={(v) => store.update((d) => void (ensureCrm(d).depositPercent = v))}
                />
              </Row>
              <Row label="Payment schedule">
                <TextInput
                  multiline
                  value={crm.paymentSchedule ?? ''}
                  onChange={(v) => store.update((d) => void (ensureCrm(d).paymentSchedule = v))}
                />
              </Row>

              <div className="proposal-subhead" style={{ marginTop: 4 }}>Included PDF Sections</div>
              <Row label="2D Color Site Plan">
                <Toggle value={includeSitePlan} onChange={setIncludeSitePlan} />
              </Row>
              <Row label="3D Render Showcase">
                <Toggle value={includeGallery} onChange={setIncludeGallery} label={project.cameras.length ? `${Math.min(4, project.cameras.length)} saved views` : 'Auto hero + eye-level'} />
              </Row>
              <Row label="Illustrated Plant Schedule">
                <Toggle value={includePlants} onChange={setIncludePlants} />
              </Row>
              <Row label="4-Season Bloom Calendar">
                <Toggle value={includeBloomCalendar} onChange={setIncludeBloomCalendar} label="12-mo color + care guide" />
              </Row>
              {Boolean(crm.fieldChecklist?.length) && <>
                <Row label="Field visit checklist">
                  <Toggle value={includeFieldChecklist} onChange={setIncludeFieldChecklist} label="Include in client PDF" />
                </Row>
                {crm.fieldChecklist!.map((item) => <label key={`${item.visitId}/${item.id}`} className="row">
                  <input aria-label={`${item.zone} · ${item.text}`} type="checkbox" checked={item.done}
                    onChange={(e) => {
                      const done = e.target.checked;
                      store.update((d) => {
                        const entry = d.crm?.fieldChecklist?.find((value) => value.visitId === item.visitId && value.id === item.id);
                        if (entry) entry.done = done;
                      });
                    }} />
                  <span>{item.zone} · {item.text}</span>
                </label>)}
              </>}
              <Row label="Show Monthly Financing">
                <Toggle
                  value={fin.enabled}
                  onChange={(v) =>
                    store.update((d) => {
                      const c = ensureCrm(d);
                      c.financing = { ...DEFAULT_FINANCING, ...(c.financing ?? {}), enabled: v };
                    })
                  }
                />
              </Row>
              {fin.enabled && (
                <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 6 }}>
                  <Row label="APR">
                    <NumberInput
                      value={fin.apr}
                      min={0}
                      max={25}
                      step={0.25}
                      suffix="%"
                      onChange={(v) =>
                        store.update((d) => {
                          const c = ensureCrm(d);
                          c.financing = { ...DEFAULT_FINANCING, ...(c.financing ?? {}), apr: v };
                        })
                      }
                    />
                  </Row>
                  <Row label="Months">
                    <NumberInput
                      value={fin.termMonths}
                      min={12}
                      max={240}
                      step={12}
                      onChange={(v) =>
                        store.update((d) => {
                          const c = ensureCrm(d);
                          c.financing = { ...DEFAULT_FINANCING, ...(c.financing ?? {}), termMonths: v };
                        })
                      }
                    />
                  </Row>
                </div>
              )}
              <Row label="Terms & Signature Block">
                <Toggle value={includeTerms} onChange={setIncludeTerms} />
              </Row>
              <Row label="Mark Proposal Sent">
                <Toggle value={markSent} onChange={setMarkSent} label="Advance pipeline stage" />
              </Row>
            </div>

            {/* Right column: Optional Enhancements & Terms */}
            <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
              <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
                <div className="proposal-subhead">Optional Enhancements (Upsells)</div>
                <Button small icon={<Plus size={12} />} onClick={addOptionalLine}>
                  Add Option
                </Button>
              </div>
              {addOns.length === 0 ? (
                <div className="tip">
                  Add optional upgrades (e.g., lighting, fire feature, audio) that appear with client initial checkboxes on the quote page.
                </div>
              ) : (
                <div style={{ display: 'flex', flexDirection: 'column', gap: 6, maxHeight: 175, overflowY: 'auto' }}>
                  {addOns.map((a) => (
                    <div key={a.id} className="proposal-addon-row">
                      <input
                        className="input"
                        style={{ flex: 1 }}
                        value={a.label}
                        placeholder="Enhancement name"
                        onChange={(e) =>
                          store.update((d) => {
                            const item = (ensureCrm(d).optionalAddOns ?? []).find((x: ProposalAddOn) => x.id === a.id);
                            if (item) item.label = e.target.value;
                          })
                        }
                      />
                      <input
                        className="input"
                        type="number"
                        style={{ width: 82 }}
                        value={a.price}
                        onChange={(e) =>
                          store.update((d) => {
                            const item = (ensureCrm(d).optionalAddOns ?? []).find((x: ProposalAddOn) => x.id === a.id);
                            if (item) item.price = Number(e.target.value) || 0;
                          })
                        }
                      />
                      <button
                        className="icon-btn"
                        title="Remove option"
                        onClick={() =>
                          store.update((d) => {
                            const c = ensureCrm(d);
                            c.optionalAddOns = (c.optionalAddOns ?? []).filter((x: ProposalAddOn) => x.id !== a.id);
                          })
                        }
                      >
                        <Trash2 size={12} />
                      </button>
                    </div>
                  ))}
                </div>
              )}

              <div className="proposal-subhead" style={{ marginTop: 4 }}>Terms &amp; Conditions</div>
              <TextInput
                multiline
                value={crm.terms ?? ''}
                onChange={(v) => store.update((d) => void (ensureCrm(d).terms = v))}
              />
              <div className="tip">
                Tip: Add your company name, designer name, and logo in Settings (F7) so every proposal carries your brand.
              </div>
            </div>
          </div>

          {busy && <div className="proposal-progress">{busy}</div>}
        </div>

        <div className="modal-foot">
          <Button
            icon={<Mail size={14} />}
            disabled={!!busy}
            onClick={() => launchEmailProposal(project, store.site())}
          >
            Email Proposal
          </Button>
          <span className="grow" />
          <Button disabled={!!busy} onClick={onClose}>
            Cancel
          </Button>
          <Button variant="primary" icon={<FileText size={14} />} disabled={!!busy} onClick={() => void handleGenerate()}>
            {busy ? 'Generating…' : 'Download Proposal PDF'}
          </Button>
        </div>
      </div>
    </div>
  );
}
