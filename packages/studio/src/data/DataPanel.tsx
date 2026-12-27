// Smart Data panel: automatic quantities, selected data, and estimate.
import { useMemo, useState } from 'react';
import { Download, AlertTriangle, Plus, Trash2, FileText, Mail, Sprout, Hammer, Zap } from 'lucide-react';
import { store, useStore, select, selectedObjects } from '../app/store';
import { uid } from '../lib/random';
import { computeSmartData, computeEstimate, DEFAULT_PRICES } from './smartData';
import type { DataCategory, DataValue } from './types';
import { Section, Segmented, Select, Button, Swatch, EmptyState, ViewTransition, requestConfirm } from '../ui/kit';
import { fmtArea, fmtLen, fmtVolume, fmtMoney, getUnits } from '../lib/units';
import { downloadBlob, safeName } from '../app/persistence';
import { getMaterialDef } from '../materials/catalog';
import { CRM_EXPORT_PLATFORMS, exportProjectForPlatform, launchEmailProposal, type CrmExportPlatform } from '../crm/exports';
import { computeBloomCalendar, MONTH_SHORT } from '../crm/bloomCalendar';
import { computeLightingLoad, generateNurseryOrderPDF, generateHardscapeCrewPDF, generateLightingIrrigationPDF } from '../crm/tearSheets';
import { keepPdfInAccount } from '../crm/SavedDocuments';
import { DEFAULT_FINANCING, monthlyPayment } from '../crm/types';

export function fmtValue(v: DataValue | undefined): string {
  if (!v) return '';
  if (v.kind === 'text') return String(v.v);
  const n = v.v as number;
  if (v.kind === 'area') return n > 0 ? fmtArea(n) : '–';
  if (v.kind === 'length') return n > 0 ? fmtLen(n) : '–';
  if (v.kind === 'volume') return n > 0 ? fmtVolume(n) : '–';
  return n ? String(Math.round(n)) : '–';
}

export function categoriesToCSV(cats: DataCategory[]): string {
  const out: string[] = [];
  const q = (s: string) => `"${s.replace(/"/g, '""')}"`;
  for (const c of cats) {
    out.push(q(c.label));
    out.push(['Item', ...c.columns.map((x) => x.label)].map(q).join(','));
    for (const r of c.rows) out.push([r.label, ...c.columns.map((x) => fmtValue(r.values[x.key]))].map(q).join(','));
    out.push(['Total', ...c.columns.map((x) => fmtValue(c.totals[x.key]))].map(q).join(','));
    out.push('');
  }
  return out.join('\n');
}

export function DataTable({ c }: { c: DataCategory }) {
  return (
    <div style={{ overflowX: 'auto' }}>
    <table className="data">
      <thead>
        <tr>
          <th>Item</th>
          {c.columns.map((col) => (
            <th key={col.key} style={{ textAlign: col.key === 'material' || col.key === 'botanical' || col.key === 'category' || col.key === 'fill' || col.key === 'counter' || col.key === 'cover' || col.key === 'container' ? 'left' : 'right' }}>
              {col.label}
            </th>
          ))}
        </tr>
      </thead>
      <tbody>
        {c.rows.map((r) => (
          <tr key={r.key} style={{ cursor: r.ids.length ? 'pointer' : undefined }} onClick={() => r.ids.length && select(r.ids)}>
            <td>
              <span style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                {r.ref && getMaterialDef(r.ref) && <Swatch id={r.ref} size={18} />}
                {r.label}
                {r.warning && (
                  <span title={r.warning}>
                    <AlertTriangle size={13} color="#b35c00" />
                  </span>
                )}
              </span>
            </td>
            {c.columns.map((col) => (
              <td key={col.key} className={r.values[col.key]?.kind === 'text' ? '' : 'num'}>
                {fmtValue(r.values[col.key])}
              </td>
            ))}
          </tr>
        ))}
        {c.rows.length > 1 && Object.keys(c.totals).length > 0 && (
          <tr className="total">
            <td>Total</td>
            {c.columns.map((col) => (
              <td key={col.key} className="num">
                {fmtValue(c.totals[col.key])}
              </td>
            ))}
          </tr>
        )}
      </tbody>
    </table>
    </div>
  );
}

export function DataPanel() {
  const project = useStore((s) => s.project);
  const sel = useStore((s) => s.selection);
  const [tab, setTab] = useState<'auto' | 'selected' | 'estimate' | 'bloom'>('auto');
  const [crmPlatform, setCrmPlatform] = useState<CrmExportPlatform>('jobber');
  const [tearBusy, setTearBusy] = useState<string | null>(null);
  useStore((s) => s.config.units);
  const data = useMemo(() => computeSmartData(project, store.site()), [project, getUnits()]);
  const selData = useMemo(() => (sel.length ? computeSmartData(project, store.site(), selectedObjects()) : null), [project, sel]);
  const est = useMemo(() => computeEstimate(project, store.site()), [project]);
  const total = est.reduce((s, l) => s + l.total, 0);
  const bloom = useMemo(() => computeBloomCalendar(project), [project]);
  const lightingLoad = useMemo(() => computeLightingLoad(project), [project]);
  const fin = { ...DEFAULT_FINANCING, ...(project.crm?.financing ?? {}) };
  const estMonthly = total > 0 ? monthlyPayment(total, fin.apr, fin.termMonths) : 0;

  const runTearSheet = async (kind: 'nursery' | 'hardscape' | 'mep') => {
    if (tearBusy) return;
    setTearBusy(kind);
    try {
      const pdf = kind === 'nursery'
        ? await generateNurseryOrderPDF(project, store.site())
        : kind === 'hardscape'
          ? await generateHardscapeCrewPDF(project, store.site())
          : await generateLightingIrrigationPDF(project, store.site());
      store.toast('Field tear-sheet PDF exported (pricing omitted)', 'success');
      keepPdfInAccount(project, kind === 'nursery' ? 'nursery-order' : kind === 'hardscape' ? 'crew-sheet' : 'lighting-irrigation', pdf);
    } catch (e) {
      store.toast('PDF export failed: ' + (e as Error).message, 'error');
    } finally {
      setTearBusy(null);
    }
  };
  return (
    <div>
      <div className="panel-sub">Quantities update as you design. Click a row to select those objects. Export for ordering or pricing.</div>
      <div style={{ padding: '0 14px 10px' }}>
        <Segmented
          layoutId="data-tabs-pill"
          value={tab}
          onChange={setTab}
          options={[
            { value: 'auto', label: 'Data' },
            { value: 'selected', label: `Sel (${sel.length})` },
            { value: 'estimate', label: 'Estimate' },
            { value: 'bloom', label: 'Bloom' },
          ]}
        />
      </div>
      <ViewTransition viewKey={tab}>
      {tab === 'auto' &&
        (data.categories.length ? (
          data.categories.map((c) => (
            <Section key={c.id} title={c.label}>
              <DataTable c={c} />
            </Section>
          ))
        ) : (
          <div style={{ padding: '0 14px' }}>
            <EmptyState
              icon={<FileText size={16} />}
              title="Nothing to calculate yet"
              text="Draw hardscapes, walls, decks, or place plants to see live quantities."
            />
          </div>
        ))}
      {tab === 'selected' &&
        (selData && selData.categories.length ? (
          selData.categories.map((c) => (
            <Section key={c.id} title={c.label}>
              <DataTable c={c} />
            </Section>
          ))
        ) : (
          <div style={{ padding: '0 14px' }}>
            <EmptyState
              icon={<FileText size={16} />}
              title="Nothing selected"
              text="Select objects in the 2D plan or 3D view to inspect their combined quantities."
            />
          </div>
        ))}
      {tab === 'estimate' && (
        <Section title="Estimate">
          <div style={{ overflowX: 'auto' }}>
          <table className="data">
            <thead>
              <tr>
                <th>Item</th>
                <th style={{ textAlign: 'right' }}>Qty</th>
                <th>Unit</th>
                <th style={{ textAlign: 'right' }}>Unit price</th>
                <th style={{ textAlign: 'right' }}>Total</th>
              </tr>
            </thead>
            <tbody>
              {est.map((l) => {
                const isCustom = l.key.startsWith('custom:');
                const cid = isCustom ? l.key.slice('custom:'.length) : '';
                return (
                  <tr key={l.key}>
                    <td>
                      {isCustom ? (
                        <input
                          className="input"
                          value={l.label}
                          onChange={(e) =>
                            store.update((p) => {
                              const item = (p.customEstimateItems ?? []).find((x) => x.id === cid);
                              if (item) item.label = e.target.value;
                            })
                          }
                        />
                      ) : (
                        l.label
                      )}
                    </td>
                    <td className="num">
                      {isCustom ? (
                        <input
                          className="input"
                          type="number"
                          style={{ width: 64 }}
                          value={l.qty}
                          onChange={(e) => {
                            const v = Number(e.target.value);
                            store.update((p) => {
                              const item = (p.customEstimateItems ?? []).find((x) => x.id === cid);
                              if (item) item.qty = v;
                            });
                          }}
                        />
                      ) : (
                        l.qty.toLocaleString()
                      )}
                    </td>
                    <td>{l.unit}</td>
                    <td className="num">
                      <div style={{ display: 'flex', alignItems: 'center', gap: 4, justifyContent: 'flex-end' }}>
                        <input
                          className="input"
                          type="number"
                          value={l.unitPrice}
                          onChange={(e) => {
                            const v = Number(e.target.value);
                            store.update((p) => {
                              if (isCustom) {
                                const item = (p.customEstimateItems ?? []).find((x) => x.id === cid);
                                if (item) item.unitPrice = v;
                              } else {
                                p.prices[l.key] = v;
                              }
                            });
                          }}
                        />
                        {isCustom && (
                          <button
                            className="icon-btn"
                            aria-label={`Delete ${l.label}`}
                            title="Delete custom line"
                            onClick={() =>
                              store.update((p) => {
                                p.customEstimateItems = (p.customEstimateItems ?? []).filter((x) => x.id !== cid);
                              })
                            }
                          >
                            <Trash2 size={12} />
                          </button>
                        )}
                      </div>
                    </td>
                    <td className="num">{fmtMoney(l.total)}</td>
                  </tr>
                );
              })}
              <tr className="total">
                <td colSpan={4}>Project total</td>
                <td className="num">{fmtMoney(total)}</td>
              </tr>
            </tbody>
          </table>
          </div>
          <div className="tip">Unit prices are editable placeholders (installed cost, US averages). Imperial units are used for pricing. Edits are saved with the project.</div>
          <div className="btn-row">
            <Button
              small
              icon={<Plus size={14} />}
              onClick={() =>
                store.update((p) => {
                  if (!p.customEstimateItems) p.customEstimateItems = [];
                  p.customEstimateItems.push({ id: uid('est'), label: 'Labor / Delivery / Permit', category: 'custom', qty: 1, unit: 'ea', unitPrice: 500 });
                })
              }
            >
              Add custom line
            </Button>
            <Button
              small
              onClick={() => {
                void requestConfirm({
                  title: 'Reset project prices?',
                  message: `Restore all ${Object.keys(DEFAULT_PRICES).length} unit prices on this project back to your default price list?`,
                  confirmLabel: 'Reset prices',
                  danger: true,
                }).then((ok) => {
                  if (ok) store.update((p) => void (p.prices = {}));
                });
              }}
            >
              Reset prices ({Object.keys(DEFAULT_PRICES).length} items)
            </Button>
          </div>
          {total > 0 && (
            <div className="fin-preview-card">
              <div className="fp-row">
                <span>Est. Monthly Financing ({fin.apr}% APR · {fin.termMonths} mo)</span>
                <strong>~{fmtMoney(estMonthly)}/mo</strong>
              </div>
              <div className="fp-sub">Customize APR/term or toggle visibility in Branded Proposal PDF.</div>
            </div>
          )}
          {lightingLoad.totalFixtures > 0 && (
            <div className="fin-preview-card">
              <div className="fp-row">
                <span style={{ display: 'flex', alignItems: 'center', gap: 5 }}>
                  <Zap size={12} color="#fab005" /> 12V Lighting Load ({lightingLoad.totalFixtures} fixtures)
                </span>
                <strong>{lightingLoad.totalWatts} W → {lightingLoad.recommendedTransformerVA} VA</strong>
              </div>
              <div className="fp-sub">Recommended cable: {lightingLoad.recommendedWireGauge} ({lightingLoad.recommendedZones} circuit{lightingLoad.recommendedZones > 1 ? 's' : ''})</div>
            </div>
          )}
        </Section>
      )}
      {tab === 'bloom' && (
        <Section title={`4-Season Bloom Calendar (${bloom.rows.length} species)`}>
          {bloom.rows.length === 0 ? (
            <EmptyState
              icon={<Sprout size={16} />}
              title="No plants placed yet"
              text="Place plants or run Auto-Fill on a planting bed to build a 12-month bloom calendar and care guide."
            />
          ) : (
            <>
              <div className="bloom-seasons">
                <div className="bs-box">
                  <span>Spring</span>
                  <strong>{bloom.seasons.spring}%</strong>
                </div>
                <div className="bs-box">
                  <span>Summer</span>
                  <strong>{bloom.seasons.summer}%</strong>
                </div>
                <div className="bs-box">
                  <span>Fall</span>
                  <strong>{bloom.seasons.fall}%</strong>
                </div>
                <div className="bs-box">
                  <span>Winter</span>
                  <strong>{bloom.seasons.winter}%</strong>
                </div>
              </div>
              <div className="bloom-table-wrap">
                <table className="bloom-table">
                  <thead>
                    <tr>
                      <th>Species</th>
                      {MONTH_SHORT.map((m) => (
                        <th key={m}>{m[0]}</th>
                      ))}
                    </tr>
                  </thead>
                  <tbody>
                    {bloom.rows.map((r) => (
                      <tr
                        key={r.speciesId}
                        title={`${r.def.common} (${r.def.botanical}) — ${r.careTip}`}
                        onClick={() => {
                          const ids = project.objects.filter((o) => !o.hidden && o.type === 'plant' && o.species === r.speciesId).map((o) => o.id);
                          if (ids.length) select(ids);
                        }}
                      >
                        <td>
                          <div className="bt-name">{r.def.common}</div>
                          <div className="bt-cnt">×{r.count}</div>
                        </td>
                        {r.months.map((cell, mi) => (
                          <td key={mi}>
                            {cell.kind !== 'dormant' && (
                              <span
                                className={`bt-cell ${cell.kind}`}
                                style={{ background: cell.color }}
                                title={`${MONTH_SHORT[mi]}: ${cell.kind}`}
                              />
                            )}
                          </td>
                        ))}
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
              <div className="bloom-legend">
                <span><i className="bt-cell bloom" style={{ background: '#e64980' }} /> Bloom</span>
                <span><i className="bt-cell fall" style={{ background: '#e8590c' }} /> Fall Color</span>
                <span><i className="bt-cell evergreen" style={{ background: '#37b24d' }} /> Evergreen</span>
                <span><i className="bt-cell foliage" style={{ background: '#8ce99a' }} /> Foliage</span>
              </div>
              {bloom.careTips.length > 0 && (
                <div className="bloom-tips">
                  {bloom.careTips.map((t, i) => (
                    <div key={i} className="bloom-tip">• {t}</div>
                  ))}
                </div>
              )}
            </>
          )}
        </Section>
      )}
      </ViewTransition>
      <Section title="Field & Vendor Tear-Sheet PDFs (No Pricing)">
        <div className="tip" style={{ marginBottom: 6 }}>
          Clean field packets with zero pricing — ready for wholesale nurseries, hardscape crews, and lighting/irrigation techs.
        </div>
        <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
          <Button
            small
            className="btn-block"
            icon={<Sprout size={13} />}
            disabled={!!tearBusy}
            onClick={() => runTearSheet('nursery')}
          >
            {tearBusy === 'nursery' ? 'Generating…' : 'Wholesale Nursery Order / Bid Sheet PDF'}
          </Button>
          <Button
            small
            className="btn-block"
            icon={<Hammer size={13} />}
            disabled={!!tearBusy}
            onClick={() => runTearSheet('hardscape')}
          >
            {tearBusy === 'hardscape' ? 'Generating…' : 'Hardscape & Structures Crew Build Sheet PDF'}
          </Button>
          <Button
            small
            className="btn-block"
            icon={<Zap size={13} />}
            disabled={!!tearBusy}
            onClick={() => runTearSheet('mep')}
          >
            {tearBusy === 'mep' ? 'Generating…' : 'Lighting (12V Load) & Irrigation Field Sheet PDF'}
          </Button>
        </div>
      </Section>
      <Section title="Client Proposal & CRM Handoff">
        <div className="btn-row">
          <Button
            small
            variant="primary"
            className="grow"
            icon={<FileText size={14} />}
            onClick={() => store.set({ dialog: { kind: 'proposal' } })}
          >
            Branded Proposal PDF…
          </Button>
          <Button
            small
            icon={<Mail size={14} />}
            onClick={() => launchEmailProposal(project, store.site())}
          >
            Email Proposal
          </Button>
        </div>
        <div className="crm-export-inline">
          <Select<CrmExportPlatform>
            value={crmPlatform}
            onChange={setCrmPlatform}
            options={CRM_EXPORT_PLATFORMS.map((p) => ({ value: p.id, label: p.label }))}
          />
          <Button
            small
            icon={<Download size={13} />}
            onClick={() => exportProjectForPlatform(project, store.site(), crmPlatform)}
          >
            Export for CRM
          </Button>
        </div>
        <div className="btn-row">
          <Button
            small
            icon={<Download size={13} />}
            onClick={() => downloadBlob(new Blob([categoriesToCSV(data.categories)], { type: 'text/csv' }), `${safeName(project.name)}-quantities.csv`)}
          >
            Quantities CSV
          </Button>
          <Button
            small
            icon={<Download size={13} />}
            onClick={() => {
              const rows = ['Item,Qty,Unit,Unit price,Total', ...est.map((l) => `"${l.label}",${l.qty},${l.unit},${l.unitPrice},${l.total.toFixed(2)}`), `Total,,,,${total.toFixed(2)}`];
              downloadBlob(new Blob([rows.join('\n')], { type: 'text/csv' }), `${safeName(project.name)}-estimate.csv`);
            }}
          >
            Raw Estimate CSV
          </Button>
        </div>
      </Section>
    </div>
  );
}
