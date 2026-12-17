// Zero-Pricing Field Tear-Sheet PDFs & Low-Voltage Lighting Load / Transformer Calculator:
// 1) Wholesale Nursery Order / Bid Sheet (NO prices)
// 2) Hardscape & Structures Crew Build Sheet (NO prices)
// 3) Lighting & Irrigation Field Install Sheet with 12V Transformer VA & Wire Gauge Sizing (NO prices)
import { jsPDF } from 'jspdf';
import type { Project } from '../model/types';
import type { SiteModel } from '../model/site';
import { store } from '../app/store';
import { drawPlan, type PlanView } from '../plan/render';
import { selectionBounds } from '../model/transform';
import { computeSmartData } from '../data/smartData';
import { getItemDef } from '../items/catalog';
import { thumbs } from '../three/thumbs';
import { downloadBlob, safeName } from '../app/persistence';
import { fmtLen, fmtArea, fmtVolume } from '../lib/units';
import { pathLength } from '../geom/path';
import { defaultProjectCrm, todayISO } from './types';

// =========================================================================
// LOW-VOLTAGE 12V LIGHTING LOAD & TRANSFORMER CALCULATOR
// =========================================================================

export interface LightingFixtureLine {
  id: string;
  name: string;
  count: number;
  wattsEach: number;
  totalWatts: number;
}

export interface LightingLoadReport {
  fixtures: LightingFixtureLine[];
  totalFixtures: number;
  totalWatts: number;
  /** NEC 80% continuous-load recommended transformer VA (standard taps: 150, 300, 600, 900, 1200 VA) */
  recommendedTransformerVA: number;
  recommendedWireGauge: string;
  recommendedZones: number;
}

function estimateFixtureWatts(itemId: string, intensity = 4): number {
  if (itemId.includes('flood')) return 12;
  if (itemId.includes('well') || itemId.includes('spot')) return 7;
  if (itemId.includes('post') || itemId.includes('lamp-post')) return 9;
  if (itemId.includes('bollard') || itemId.includes('wall-sconce') || itemId.includes('pendant')) return 6;
  if (itemId.includes('step') || itemId.includes('cap')) return 2.5;
  if (itemId.includes('path')) return 3.5;
  if (intensity >= 20) return 8;
  return 4;
}

export function computeLightingLoad(project: Project): LightingLoadReport {
  const byId = new Map<string, LightingFixtureLine>();

  for (const o of project.objects) {
    if (o.hidden) continue;
    if (o.type === 'item') {
      const def = getItemDef(o.item);
      if (!def || !def.light) continue;
      const w = estimateFixtureWatts(def.id, def.light.intensity);
      const cur = byId.get(def.id);
      if (cur) {
        cur.count++;
        cur.totalWatts += w;
      } else {
        byId.set(def.id, { id: def.id, name: def.name, count: 1, wattsEach: w, totalWatts: w });
      }
    } else if (o.type === 'stringLights') {
      const len = pathLength(o.points, false);
      const bulbs = Math.max(4, Math.round(len / Math.max(0.25, o.spacing)));
      const w = Math.round(bulbs * 1.5);
      const key = 'string-lights';
      const cur = byId.get(key);
      if (cur) {
        cur.count++;
        cur.totalWatts += w;
      } else {
        byId.set(key, { id: key, name: 'Bistro String Light Run (LED)', count: 1, wattsEach: w, totalWatts: w });
      }
    }
  }

  const fixtures = [...byId.values()].sort((a, b) => b.totalWatts - a.totalWatts);
  const totalFixtures = fixtures.reduce((s, f) => s + f.count, 0);
  const totalWatts = Math.round(fixtures.reduce((s, f) => s + f.totalWatts, 0) * 10) / 10;

  // Standard 12V LED landscape transformers (load <= 80% capacity)
  const requiredVA = totalWatts / 0.8;
  const standardSizes = [150, 300, 600, 900, 1200];
  const recommendedTransformerVA =
    totalWatts === 0 ? 0 : standardSizes.find((sz) => sz >= requiredVA) ?? Math.ceil(requiredVA / 300) * 300;
  const recommendedWireGauge = totalWatts <= 60 ? '14/2 UF Direct-Burial' : totalWatts <= 140 ? '12/2 UF Direct-Burial' : '10/2 UF Direct-Burial (Home-Run Hubs)';
  const recommendedZones = totalWatts === 0 ? 0 : Math.max(1, Math.ceil(totalWatts / 80));

  return {
    fixtures,
    totalFixtures,
    totalWatts,
    recommendedTransformerVA,
    recommendedWireGauge,
    recommendedZones,
  };
}

// =========================================================================
// SHARED PDF HELPERS
// =========================================================================

const FOREST: [number, number, number] = [29, 59, 46];
const SLATE: [number, number, number] = [38, 45, 52];
const MUTED: [number, number, number] = [108, 118, 128];
const PAPER_TINT: [number, number, number] = [245, 246, 242];
const BORDER: [number, number, number] = [215, 220, 216];

function renderFieldPlan(project: Project, site: SiteModel, hiddenExtra: string[] = [], bw = false): string {
  const W = 1800;
  const H = 1120;
  const c = document.createElement('canvas');
  c.width = W;
  c.height = H;
  const ctx = c.getContext('2d')!;
  ctx.fillStyle = bw ? '#ffffff' : '#f8f8f5';
  ctx.fillRect(0, 0, W, H);

  const s = project.site;
  const ob = selectionBounds(project.objects.filter((o) => !o.hidden));
  const minX = ob ? Math.min(ob.minX, s.x) : s.x;
  const minY = ob ? Math.min(ob.minY, s.y) : s.y;
  const maxX = ob ? Math.max(ob.maxX, s.x + s.width) : s.x + s.width;
  const maxY = ob ? Math.max(ob.maxY, s.y + s.depth) : s.y + s.depth;
  const pad = Math.max(maxX - minX, maxY - minY) * 0.08 + 1;
  const zoom = Math.min((W - 80) / Math.max(2, maxX - minX + pad * 2), (H - 80) / Math.max(2, maxY - minY + pad * 2));
  const view: PlanView = { cx: (minX + maxX) / 2, cy: (minY + maxY) / 2, zoom, w: W, h: H };

  drawPlan(ctx, view, project, site, {
    mode: bw ? 'bw' : 'color',
    textures: !bw,
    grid: false,
    contours: true,
    slopeMap: false,
    labels: true,
    dims: 'all',
    markup: true,
    stage: 'project',
    selection: new Set(),
    hover: null,
    showSite: true,
    showBackground: !bw,
    hiddenTypes: new Set(['guide', 'section', 'terrainLine', 'terrainPoint', ...hiddenExtra]),
    editor: false,
    textScale: 1.5,
    gridSize: 0.3048,
  });
  return c.toDataURL('image/jpeg', 0.9);
}

function drawSheetHeader(doc: jsPDF, title: string, subtitle: string, project: Project, badge: string) {
  const W = doc.internal.pageSize.getWidth();
  const cfg = store.get().config;
  doc.setFillColor(...FOREST);
  doc.rect(0, 0, W, 0.72, 'F');
  doc.setTextColor(255, 255, 255);
  doc.setFont('helvetica', 'bold');
  doc.setFontSize(13);
  doc.text(title, 0.5, 0.33);
  doc.setFont('helvetica', 'normal');
  doc.setFontSize(8.5);
  doc.setTextColor(215, 232, 222);
  doc.text(`${cfg.company || 'Landscape Logics Landscape Studio'}  •  ${subtitle}`, 0.5, 0.54);

  // Badge on right
  doc.setFillColor(255, 255, 255);
  doc.roundedRect(W - 2.35, 0.16, 1.85, 0.4, 0.05, 0.05, 'F');
  doc.setTextColor(...FOREST);
  doc.setFont('helvetica', 'bold');
  doc.setFontSize(8);
  doc.text(badge, W - 1.425, 0.4, { align: 'center' });

  // Meta bar
  doc.setFillColor(...PAPER_TINT);
  doc.rect(0.5, 0.82, W - 1.0, 0.42, 'F');
  doc.setDrawColor(...BORDER);
  doc.rect(0.5, 0.82, W - 1.0, 0.42, 'S');
  doc.setTextColor(...SLATE);
  doc.setFont('helvetica', 'bold');
  doc.setFontSize(8.5);
  doc.text(`Project: ${project.name || 'Untitled'}`, 0.65, 1.07);
  doc.setFont('helvetica', 'normal');
  doc.text(`Address: ${project.info.address || '—'}`, 3.3, 1.07);
  doc.text(`Date: ${todayISO()}`, W - 0.65, 1.07, { align: 'right' });
}

function addFooters(doc: jsPDF, label: string) {
  const total = doc.getNumberOfPages();
  const W = doc.internal.pageSize.getWidth();
  const H = doc.internal.pageSize.getHeight();
  for (let i = 1; i <= total; i++) {
    doc.setPage(i);
    doc.setDrawColor(...BORDER);
    doc.setLineWidth(0.01);
    doc.line(0.5, H - 0.5, W - 0.5, H - 0.5);
    doc.setFont('helvetica', 'normal');
    doc.setFontSize(7.5);
    doc.setTextColor(...MUTED);
    doc.text(`${label}  —  PRICING OMITTED FOR FIELD / VENDOR USE`, 0.5, H - 0.3);
    doc.text(`Page ${i} of ${total}`, W - 0.5, H - 0.3, { align: 'right' });
  }
}

// =========================================================================
// 1. WHOLESALE NURSERY ORDER / BID SHEET PDF (NO PRICING)
// =========================================================================

export async function generateNurseryOrderPDF(project: Project, site: SiteModel): Promise<{ blob: Blob; fileName: string }> {
  const smart = computeSmartData(project, site);
  const plantCat = smart.categories.find((c) => c.id === 'plants');

  // Pre-warm thumbnails
  if (plantCat) {
    for (const r of plantCat.rows) {
      if (r.ref) thumbs.get('plant', r.ref, 'persp', 128);
    }
    await thumbs.idle(2000);
  }

  const doc = new jsPDF({ orientation: 'portrait', unit: 'in', format: 'letter' });
  const W = 8.5;
  const H = 11;

  drawSheetHeader(doc, 'WHOLESALE NURSERY ORDER & BID SHEET', 'Planting Schedule & Quantities (No Pricing)', project, 'NURSERY COPY');

  // Compact planting plan snapshot
  const planImg = renderFieldPlan(project, site, ['item', 'stringLights'], false);
  doc.setDrawColor(...BORDER);
  doc.addImage(planImg, 'JPEG', 0.5, 1.38, W - 1.0, 3.65, undefined, 'FAST');
  doc.rect(0.5, 1.38, W - 1.0, 3.65, 'S');

  let y = 5.28;
  doc.setFont('helvetica', 'bold');
  doc.setFontSize(10.5);
  doc.setTextColor(...FOREST);
  const totalQty = plantCat ? Math.round(Number(plantCat.totals.qty?.v ?? 0)) : 0;
  doc.text(`PLANTING MATERIAL LIST  (${plantCat?.rows.length ?? 0} Species · ${totalQty} Total Plants · Zone ${project.site.zone ?? '—'})`, 0.5, y);
  y += 0.16;

  const drawCols = (topY: number) => {
    doc.setFillColor(...FOREST);
    doc.rect(0.5, topY, W - 1.0, 0.28, 'F');
    doc.setTextColor(255, 255, 255);
    doc.setFont('helvetica', 'bold');
    doc.setFontSize(8);
    doc.text('Common Name', 0.96, topY + 0.18);
    doc.text('Botanical Name', 3.15, topY + 0.18);
    doc.text('Size / Container', 5.3, topY + 0.18);
    doc.text('Qty', 6.65, topY + 0.18, { align: 'right' });
    doc.text('Vendor Quote', W - 0.62, topY + 0.18, { align: 'right' });
    return topY + 0.28;
  };

  y = drawCols(y);
  const rowH = 0.4;

  if (!plantCat || plantCat.rows.length === 0) {
    doc.setFont('helvetica', 'italic');
    doc.setFontSize(9);
    doc.setTextColor(...MUTED);
    doc.text('No plants placed in this design yet.', 0.65, y + 0.3);
  } else {
    plantCat.rows.forEach((r, idx) => {
      if (y + rowH > H - 0.85) {
        doc.addPage();
        drawSheetHeader(doc, 'WHOLESALE NURSERY ORDER & BID SHEET (CONT.)', 'Planting Schedule & Quantities', project, 'NURSERY COPY');
        y = drawCols(1.4);
      }
      if (idx % 2 === 1) {
        doc.setFillColor(...PAPER_TINT);
        doc.rect(0.5, y, W - 1.0, rowH, 'F');
      }
      if (r.ref) {
        const th = thumbs.get('plant', r.ref, 'persp', 128);
        if (th) {
          try {
            doc.addImage(th.toDataURL('image/png'), 'PNG', 0.56, y + 0.04, 0.32, 0.32, undefined, 'FAST');
          } catch {
            // ignore
          }
        }
      }
      doc.setFont('helvetica', 'bold');
      doc.setFontSize(8.5);
      doc.setTextColor(...SLATE);
      doc.text(r.label.slice(0, 30), 0.96, y + 0.24);
      doc.setFont('helvetica', 'italic');
      doc.setFontSize(8);
      doc.setTextColor(...MUTED);
      doc.text(String(r.values.botanical?.v ?? '').slice(0, 30), 3.15, y + 0.24);
      doc.setFont('helvetica', 'normal');
      doc.setTextColor(...SLATE);
      doc.text(String(r.values.container?.v ?? ''), 5.3, y + 0.24);
      doc.setFont('helvetica', 'bold');
      doc.text(String(Math.round(Number(r.values.qty?.v ?? 0))), 6.65, y + 0.24, { align: 'right' });
      // Blank vendor quote fill line
      doc.setDrawColor(190, 195, 190);
      doc.line(7.0, y + 0.28, W - 0.62, y + 0.28);
      doc.setDrawColor(232, 235, 232);
      doc.line(0.5, y + rowH, W - 0.5, y + rowH);
      y += rowH;
    });
  }

  addFooters(doc, `Nursery Bid Sheet — ${project.name}`);
  const blob = doc.output('blob');
  const fileName = `${safeName(project.name)}-nursery-order.pdf`;
  downloadBlob(blob, fileName);
  return { blob, fileName };
}

// =========================================================================
// 2. HARDSCAPE & STRUCTURES CREW BUILD SHEET PDF (NO PRICING)
// =========================================================================

export async function generateHardscapeCrewPDF(project: Project, site: SiteModel): Promise<{ blob: Blob; fileName: string }> {
  const smart = computeSmartData(project, site);
  const crm = { ...defaultProjectCrm(project.id), ...(project.crm ?? {}) };
  const doc = new jsPDF({ orientation: 'portrait', unit: 'in', format: 'letter' });
  const W = 8.5;
  const H = 11;

  drawSheetHeader(doc, 'HARDSCAPE & STRUCTURES CREW SHEET', 'Field Dimensions, Takeoffs & Spec Notes (No Pricing)', project, 'CREW BUILD COPY');

  const planImg = renderFieldPlan(project, site, ['plant'], false);
  doc.setDrawColor(...BORDER);
  doc.addImage(planImg, 'JPEG', 0.5, 1.38, W - 1.0, 3.8, undefined, 'FAST');
  doc.rect(0.5, 1.38, W - 1.0, 3.8, 'S');

  let y = 5.42;
  const targetCats = smart.categories.filter((c) => c.id !== 'plants' && c.id !== 'irrigation' && c.id !== 'lighting');

  const fmtCell = (v: any): string => {
    if (!v) return '—';
    if (v.kind === 'text') return String(v.v);
    const n = Number(v.v);
    if (v.kind === 'area') return n > 0 ? fmtArea(n) : '—';
    if (v.kind === 'length') return n > 0 ? fmtLen(n) : '—';
    if (v.kind === 'volume') return n > 0 ? fmtVolume(n) : '—';
    return n ? String(Math.round(n)) : '—';
  };

  for (const cat of targetCats) {
    if (y + 0.8 > H - 0.85) {
      doc.addPage();
      drawSheetHeader(doc, 'HARDSCAPE & STRUCTURES CREW SHEET (CONT.)', 'Field Dimensions & Takeoffs', project, 'CREW BUILD COPY');
      y = 1.45;
    }
    doc.setFont('helvetica', 'bold');
    doc.setFontSize(9.5);
    doc.setTextColor(...FOREST);
    doc.text(cat.label.toUpperCase(), 0.5, y);
    y += 0.14;

    doc.setFillColor(...FOREST);
    doc.rect(0.5, y, W - 1.0, 0.24, 'F');
    doc.setTextColor(255, 255, 255);
    doc.setFontSize(7.5);
    doc.text('Element', 0.62, y + 0.16);
    const cols = cat.columns.slice(0, 4);
    const colStart = 3.1;
    const colW = (W - 0.6 - colStart) / Math.max(1, cols.length);
    cols.forEach((col, i) => {
      doc.text(col.label, colStart + i * colW + colW * 0.85, y + 0.16, { align: 'right' });
    });
    y += 0.24;

    cat.rows.forEach((r, idx) => {
      if (y + 0.25 > H - 0.85) {
        doc.addPage();
        y = 1.1;
      }
      if (idx % 2 === 1) {
        doc.setFillColor(...PAPER_TINT);
        doc.rect(0.5, y, W - 1.0, 0.24, 'F');
      }
      doc.setFont('helvetica', 'normal');
      doc.setFontSize(8);
      doc.setTextColor(...SLATE);
      doc.text(r.label.slice(0, 36), 0.62, y + 0.16);
      cols.forEach((col, i) => {
        doc.text(fmtCell(r.values[col.key]).slice(0, 22), colStart + i * colW + colW * 0.85, y + 0.16, { align: 'right' });
      });
      y += 0.24;
    });
    y += 0.22;
  }

  // Open Change Orders / Field Checklist
  const openRevs = (crm.revisions ?? []).filter((r) => !r.done);
  if (openRevs.length > 0) {
    if (y + 0.5 + openRevs.length * 0.22 > H - 0.8) {
      doc.addPage();
      y = 1.1;
    }
    doc.setFont('helvetica', 'bold');
    doc.setFontSize(9.5);
    doc.setTextColor(...FOREST);
    doc.text('FIELD NOTES & REVISION CHECKLIST', 0.5, y);
    y += 0.2;
    doc.setFont('helvetica', 'normal');
    doc.setFontSize(8.5);
    doc.setTextColor(...SLATE);
    for (const rev of openRevs) {
      doc.rect(0.55, y - 0.11, 0.12, 0.12, 'S');
      doc.text(rev.text.slice(0, 92), 0.78, y);
      y += 0.22;
    }
  }

  addFooters(doc, `Crew Build Sheet — ${project.name}`);
  const blob = doc.output('blob');
  const fileName = `${safeName(project.name)}-crew-build-sheet.pdf`;
  downloadBlob(blob, fileName);
  return { blob, fileName };
}

// =========================================================================
// 3. LIGHTING & IRRIGATION FIELD SHEET PDF (WITH TRANSFORMER SIZING)
// =========================================================================

export async function generateLightingIrrigationPDF(project: Project, site: SiteModel): Promise<{ blob: Blob; fileName: string }> {
  const smart = computeSmartData(project, site);
  const load = computeLightingLoad(project);
  const irrCat = smart.categories.find((c) => c.id === 'irrigation');

  const doc = new jsPDF({ orientation: 'portrait', unit: 'in', format: 'letter' });
  const W = 8.5;
  const H = 11;

  drawSheetHeader(doc, 'LIGHTING & IRRIGATION FIELD SHEET', '12V Transformer Load, Wire Sizing & Irrigation Schedule (No Pricing)', project, 'MEP / FIELD COPY');

  const planImg = renderFieldPlan(project, site, [], false);
  doc.setDrawColor(...BORDER);
  doc.addImage(planImg, 'JPEG', 0.5, 1.38, W - 1.0, 3.65, undefined, 'FAST');
  doc.rect(0.5, 1.38, W - 1.0, 3.65, 'S');

  let y = 5.26;
  // Transformer sizing highlight box
  doc.setFillColor(...PAPER_TINT);
  doc.roundedRect(0.5, y, W - 1.0, 0.92, 0.06, 0.06, 'F');
  doc.setDrawColor(...BORDER);
  doc.roundedRect(0.5, y, W - 1.0, 0.92, 0.06, 0.06, 'S');
  doc.setFont('helvetica', 'bold');
  doc.setFontSize(9.5);
  doc.setTextColor(...FOREST);
  doc.text('LOW-VOLTAGE 12V LIGHTING ELECTRICAL SUMMARY', 0.68, y + 0.26);
  doc.setFont('helvetica', 'normal');
  doc.setFontSize(8.5);
  doc.setTextColor(...SLATE);
  doc.text(`Total Fixtures: ${load.totalFixtures}   •   Connected Load: ${load.totalWatts} W   •   Recommended Transformer (80% Rule): ${load.recommendedTransformerVA > 0 ? `${load.recommendedTransformerVA} VA` : 'None'}`, 0.68, y + 0.52);
  doc.text(`Cable Spec: ${load.recommendedWireGauge}   •   Recommended Home-Run Circuits: ${load.recommendedZones}`, 0.68, y + 0.74);
  y += 1.16;

  // Lighting fixtures table
  doc.setFont('helvetica', 'bold');
  doc.setFontSize(9.5);
  doc.setTextColor(...FOREST);
  doc.text('LIGHTING FIXTURE SCHEDULE', 0.5, y);
  y += 0.14;

  doc.setFillColor(...FOREST);
  doc.rect(0.5, y, W - 1.0, 0.24, 'F');
  doc.setTextColor(255, 255, 255);
  doc.setFontSize(8);
  doc.text('Fixture Type', 0.62, y + 0.16);
  doc.text('Qty', 5.2, y + 0.16, { align: 'right' });
  doc.text('Watts / Ea', 6.4, y + 0.16, { align: 'right' });
  doc.text('Total Load', W - 0.62, y + 0.16, { align: 'right' });
  y += 0.24;

  if (load.fixtures.length === 0) {
    doc.setFont('helvetica', 'italic');
    doc.setFontSize(8.5);
    doc.setTextColor(...MUTED);
    doc.text('No landscape lighting fixtures placed yet.', 0.62, y + 0.22);
    y += 0.42;
  } else {
    load.fixtures.forEach((f, idx) => {
      if (y + 0.26 > H - 0.85) {
        doc.addPage();
        y = 1.1;
      }
      if (idx % 2 === 1) {
        doc.setFillColor(...PAPER_TINT);
        doc.rect(0.5, y, W - 1.0, 0.24, 'F');
      }
      doc.setFont('helvetica', 'normal');
      doc.setFontSize(8.5);
      doc.setTextColor(...SLATE);
      doc.text(f.name, 0.62, y + 0.16);
      doc.text(String(f.count), 5.2, y + 0.16, { align: 'right' });
      doc.text(`${f.wattsEach} W`, 6.4, y + 0.16, { align: 'right' });
      doc.setFont('helvetica', 'bold');
      doc.text(`${Math.round(f.totalWatts * 10) / 10} W`, W - 0.62, y + 0.16, { align: 'right' });
      y += 0.24;
    });
    y += 0.24;
  }

  // Irrigation table
  if (irrCat && irrCat.rows.length > 0) {
    if (y + 0.8 > H - 0.85) {
      doc.addPage();
      y = 1.1;
    }
    doc.setFont('helvetica', 'bold');
    doc.setFontSize(9.5);
    doc.setTextColor(...FOREST);
    doc.text('IRRIGATION ZONES, PIPE & HEADS', 0.5, y);
    y += 0.14;
    doc.setFillColor(...FOREST);
    doc.rect(0.5, y, W - 1.0, 0.24, 'F');
    doc.setTextColor(255, 255, 255);
    doc.setFontSize(8);
    doc.text('Component', 0.62, y + 0.16);
    doc.text('Details', 4.5, y + 0.16);
    doc.text('Qty / Length', W - 0.62, y + 0.16, { align: 'right' });
    y += 0.24;

    irrCat.rows.forEach((r, idx) => {
      if (y + 0.25 > H - 0.85) {
        doc.addPage();
        y = 1.1;
      }
      if (idx % 2 === 1) {
        doc.setFillColor(...PAPER_TINT);
        doc.rect(0.5, y, W - 1.0, 0.24, 'F');
      }
      doc.setFont('helvetica', 'normal');
      doc.setFontSize(8.5);
      doc.setTextColor(...SLATE);
      doc.text(r.label.slice(0, 40), 0.62, y + 0.16);
      const spec = Object.entries(r.values)
        .filter(([, v]) => v.kind === 'text')
        .map(([, v]) => String(v.v))
        .join(' · ');
      doc.text(spec.slice(0, 32) || '—', 4.5, y + 0.16);
      const numVal = Object.values(r.values).find((v) => v.kind !== 'text');
      const numStr = numVal
        ? numVal.kind === 'length'
          ? fmtLen(Number(numVal.v))
          : String(Math.round(Number(numVal.v)))
        : '—';
      doc.setFont('helvetica', 'bold');
      doc.text(numStr, W - 0.62, y + 0.16, { align: 'right' });
      y += 0.24;
    });
  }

  addFooters(doc, `Lighting & Irrigation Field Sheet — ${project.name}`);
  const blob = doc.output('blob');
  const fileName = `${safeName(project.name)}-lighting-irrigation-sheet.pdf`;
  downloadBlob(blob, fileName);
  return { blob, fileName };
}
