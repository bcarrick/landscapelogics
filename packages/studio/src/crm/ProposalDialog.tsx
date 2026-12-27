// Proposal Studio modal: configure quote details, optional add-ons, sections, and generate a Branded Client Proposal PDF.
import { useMemo, useRef, useState } from 'react';
import { FileText, Plus, Trash2, Mail, Sparkles } from 'lucide-react';
import { store, useStore } from '../app/store';
import { uid } from '../lib/random';
import { defaultProjectCrm, DEFAULT_FINANCING, monthlyPayment, type ProposalAddOn } from './types';
import { generateProposalPDF } from './proposalPdf';
import { keepPdfInAccount } from './SavedDocuments';
import { launchEmailProposal } from './exports';
import { computeEstimate } from '../data/smartData';
import { fmtMoney } from '../lib/units';
import { Dialog, Disclosure, Row, Button, TextInput, NumberInput, Toggle } from '../ui/kit';

function ensureCrm(d: any) {
  if (!d.crm) d.crm = defaultProjectCrm(d.id);
  return d.crm;
}

export function ProposalDialog({ onClose }: { onClose: () => void }) {
  const project = useStore((s) => s.project);
  // Snapshot CRM before editing so edits don't flood canvas undo history and Cancel restores cleanly.
  const initialCrmRef = useRef<string>(JSON.stringify(project.crm ?? null));
  const crm = { ...defaultProjectCrm(project.id), ...(project.crm ?? {}) };
  const est = useMemo(() => computeEstimate(project, store.site()), [project]);
  const subtotal = useMemo(() => est.reduce((s, l) => s + l.total, 0), [est]);
  const depositPct = crm.depositPercent ?? 50;
  const depositAmt = (subtotal * depositPct) / 100;
  const fin = { ...DEFAULT_FINANCING, ...(crm.financing ?? {}) };
  const monthlyAmt = fin.enabled && subtotal > 0 ? monthlyPayment(subtotal, fin.apr, fin.termMonths) : 0;
  const addOns: ProposalAddOn[] = crm.optionalAddOns ?? [];

  const updateCrmSilent = (fn: (d: any) => void) => store.update(fn, { history: false });
  const handleCancel = () => {
    if (busy) return;
    try {
      const prev = JSON.parse(initialCrmRef.current);
      store.update((d) => {
        d.crm = prev ?? undefined;
      }, { history: false });
    } catch {
      /* ignore */
    }
    onClose();
  };

  const [includeSitePlan, setIncludeSitePlan] = useState(true);
  const [includeGallery, setIncludeGallery] = useState(true);
  const [includePlants, setIncludePlants] = useState(true);
  const [includeBloomCalendar, setIncludeBloomCalendar] = useState(true);
  const [includeFieldChecklist, setIncludeFieldChecklist] = useState(false);
  const [includeTerms, setIncludeTerms] = useState(true);
  const [markSent, setMarkSent] = useState(crm.status !== 'approved' && crm.status !== 'in-construction' && crm.status !== 'completed');
  const [busy, setBusy] = useState('');

  const addOptionalLine = () => {
    updateCrmSilent((d) => {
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
    <Dialog
      title="Branded Client Proposal PDF"
      icon={<Sparkles size={15} color="var(--accent-bright)" />}
      wide
      canClose={!busy}
      onClose={handleCancel}
      foot={
        <>
          <Button
            icon={<Mail size={14} />}
            disabled={!!busy}
            onClick={() => launchEmailProposal(project, store.site())}
          >
            Email Proposal
          </Button>
          <span className="grow" />
          <span className="proposal-foot-total">
            <span>Total</span>
            <strong>{fmtMoney(subtotal)}</strong>
            <span>· Deposit {fmtMoney(depositAmt)}</span>
          </span>
          <Button disabled={!!busy} onClick={handleCancel}>
            Cancel
          </Button>
          <Button variant="primary" icon={<FileText size={14} />} disabled={!!busy} onClick={() => void handleGenerate()}>
            {busy ? 'Generating…' : 'Download Proposal PDF'}
          </Button>
        </>
      }
    >
      {/* Live Summary Banner */}
      <div className="proposal-summary-bar">
        <div>
          <span>Client</span>
          <b>{project.info.client || 'Not set (edit in Details)'}</b>
        </div>
        <div>
          <span>Estimated Total</span>
          <b className="tone-accent">{fmtMoney(subtotal)}</b>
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
        <div className="proposal-col">
          <div className="ll-form-group">
            <div className="ll-form-group-head">Quote &amp; Payment Terms</div>
            <Row label="Quote #">
              <TextInput value={crm.quoteNumber ?? ''} onChange={(v) => updateCrmSilent((d) => void (ensureCrm(d).quoteNumber = v))} />
            </Row>
            <Row label="Valid until">
              <input
                className="input tabular-nums"
                type="date"
                value={crm.validUntil ?? ''}
                onChange={(e) => updateCrmSilent((d) => void (ensureCrm(d).validUntil = e.target.value))}
              />
            </Row>
            <Row label="Deposit %">
              <NumberInput
                value={depositPct}
                min={0}
                max={100}
                step={5}
                suffix="%"
                onChange={(v) => updateCrmSilent((d) => void (ensureCrm(d).depositPercent = v))}
              />
            </Row>
            <Row label="Payment schedule">
              <TextInput
                multiline
                value={crm.paymentSchedule ?? ''}
                onChange={(v) => updateCrmSilent((d) => void (ensureCrm(d).paymentSchedule = v))}
              />
            </Row>
          </div>

          <div className="ll-form-group">
            <div className="ll-form-group-head">Included PDF Sections</div>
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
                    updateCrmSilent((d) => {
                      const entry = d.crm?.fieldChecklist?.find((value: any) => value.visitId === item.visitId && value.id === item.id);
                      if (entry) entry.done = done;
                    });
                  }} />
                <span>{item.zone} · {item.text}</span>
              </label>)}
            </>}
            <Row label="Terms & Signature Block">
              <Toggle value={includeTerms} onChange={setIncludeTerms} />
            </Row>
            <Row label="Mark Proposal Sent">
              <Toggle value={markSent} onChange={setMarkSent} label="Advance pipeline stage" />
            </Row>
          </div>

          <Disclosure
            title="Monthly Financing Options"
            summary={fin.enabled && monthlyAmt > 0 ? `${fmtMoney(monthlyAmt)}/mo (${fin.apr}% · ${fin.termMonths} mo)` : 'Hidden on PDF'}
            defaultOpen={fin.enabled}
          >
            <Row label="Show Financing">
              <Toggle
                value={fin.enabled}
                onChange={(v) =>
                  updateCrmSilent((d) => {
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
                      updateCrmSilent((d) => {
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
                      updateCrmSilent((d) => {
                        const c = ensureCrm(d);
                        c.financing = { ...DEFAULT_FINANCING, ...(c.financing ?? {}), termMonths: v };
                      })
                    }
                  />
                </Row>
              </div>
            )}
          </Disclosure>
        </div>

        {/* Right column: Optional Enhancements & Terms */}
        <div className="proposal-col">
          <div className="ll-form-group">
            <div className="ll-form-group-head">
              <span>Optional Enhancements ({addOns.length})</span>
              <Button small icon={<Plus size={12} />} onClick={addOptionalLine}>
                Add Option
              </Button>
            </div>
            {addOns.length === 0 ? (
              <div className="tip">
                Add optional upgrades (e.g., lighting, fire feature, audio) that appear with client initial checkboxes on the quote page.
              </div>
            ) : (
              <div style={{ display: 'flex', flexDirection: 'column', gap: 6, maxHeight: 220, overflowY: 'auto' }}>
                {addOns.map((a) => (
                  <div key={a.id} className="proposal-addon-row">
                    <input
                      className="input"
                      style={{ flex: 1 }}
                      aria-label="Enhancement name"
                      value={a.label}
                      placeholder="Enhancement name"
                      onChange={(e) =>
                        updateCrmSilent((d) => {
                          const item = (ensureCrm(d).optionalAddOns ?? []).find((x: ProposalAddOn) => x.id === a.id);
                          if (item) item.label = e.target.value;
                        })
                      }
                    />
                    <span className="proposal-addon-price">
                      <span>$</span>
                      <input
                        className="input tabular-nums"
                        type="number"
                        aria-label={`${a.label || 'Enhancement'} price`}
                        style={{ width: 82 }}
                        value={a.price}
                        onChange={(e) =>
                          updateCrmSilent((d) => {
                            const item = (ensureCrm(d).optionalAddOns ?? []).find((x: ProposalAddOn) => x.id === a.id);
                            if (item) item.price = Number(e.target.value) || 0;
                          })
                        }
                      />
                    </span>
                    <button
                      type="button"
                      className="icon-btn"
                      title="Remove option"
                      aria-label={`Remove ${a.label || 'option'}`}
                      onClick={() =>
                        updateCrmSilent((d) => {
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
          </div>

          <Disclosure
            title="Terms & Conditions"
            summary={crm.terms?.trim() ? `${crm.terms.trim().length} chars` : 'Default terms'}
            defaultOpen={false}
          >
            <TextInput
              multiline
              value={crm.terms ?? ''}
              onChange={(v) => updateCrmSilent((d) => void (ensureCrm(d).terms = v))}
            />
          </Disclosure>
          <div className="tip">
            Add your company name, designer name, and logo in Settings → Company &amp; Pricing so every proposal carries your brand.
          </div>
        </div>
      </div>

      {busy && <div className="proposal-progress">{busy}</div>}
    </Dialog>
  );
}
