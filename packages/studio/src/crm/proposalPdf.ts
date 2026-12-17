// One-click Branded Client Proposal PDF generator (Cover + Hero 3D Render + 2D Site Plan + 3D Gallery + Plant Schedule + Itemized Estimate + Optional Add-Ons + Terms & Signature Block).
import { jsPDF } from 'jspdf';
import type { Project } from '../model/types';
import type { SiteModel } from '../model/site';
import { store } from '../app/store';
import { viewport } from '../three/Viewport3D';
import { drawPlan, type PlanView } from '../plan/render';
import { selectionBounds } from '../model/transform';
import { computeSmartData, computeEstimate } from '../data/smartData';
import { thumbs } from '../three/thumbs';
import { downloadBlob, safeName } from '../app/persistence';
import { fmtMoney, fmtLen } from '../lib/units';
import {
  defaultProjectCrm,
  optionTierLabel,
  todayISO,
  DEFAULT_PAYMENT_SCHEDULE,
  DEFAULT_PROPOSAL_TERMS,
  DEFAULT_FINANCING,
  monthlyPayment,
} from './types';
import { computeBloomCalendar, MONTH_SHORT } from './bloomCalendar';

export interface ProposalPdfOptions {
  includeSitePlan: boolean;
  includeGallery: boolean;
  includePlants: boolean;
  includeBloomCalendar?: boolean;
  includeTerms: boolean;
  includeFieldChecklist?: boolean;
  onProgress?: (msg: string) => void;
}

const FOREST: [number, number, number] = [29, 59, 46];
const FOREST_LIGHT: [number, number, number] = [56, 102, 79];
const SLATE: [number, number, number] = [38, 45, 52];
const MUTED: [number, number, number] = [108, 118, 128];
const PAPER_TINT: [number, number, number] = [245, 246, 242];
const BORDER: [number, number, number] = [218, 222, 218];
const ACCENT_GOLD: [number, number, number] = [184, 142, 62];

function renderPlanSnapshot(project: Project, site: SiteModel, widthPx = 1800, heightPx = 1220): string {
  const c = document.createElement('canvas');
  c.width = widthPx;
  c.height = heightPx;
  const ctx = c.getContext('2d')!;
  ctx.fillStyle = '#f8f8f5';
  ctx.fillRect(0, 0, widthPx, heightPx);

  const s = project.site;
  const ob = selectionBounds(project.objects.filter((o) => !o.hidden));
  const minX = ob ? Math.min(ob.minX, s.x) : s.x;
  const minY = ob ? Math.min(ob.minY, s.y) : s.y;
  const maxX = ob ? Math.max(ob.maxX, s.x + s.width) : s.x + s.width;
  const maxY = ob ? Math.max(ob.maxY, s.y + s.depth) : s.y + s.depth;
  const pad = Math.max(maxX - minX, maxY - minY) * 0.08 + 1;
  const wM = Math.max(2, maxX - minX + pad * 2);
  const hM = Math.max(2, maxY - minY + pad * 2);
  const zoom = Math.min((widthPx - 80) / wM, (heightPx - 80) / hM);
  const view: PlanView = {
    cx: (minX + maxX) / 2,
    cy: (minY + maxY) / 2,
    zoom,
    w: widthPx,
    h: heightPx,
  };

  drawPlan(ctx, view, project, site, {
    mode: 'color',
    textures: true,
    grid: false,
    contours: true,
    slopeMap: false,
    labels: true,
    dims: 'none',
    markup: true,
    stage: 'project',
    selection: new Set(),
    hover: null,
    showSite: true,
    showBackground: true,
    hiddenTypes: new Set(['guide', 'section', 'terrainLine', 'terrainPoint']),
    editor: false,
    textScale: 1.5,
    gridSize: 0.3048,
  });

  return c.toDataURL('image/jpeg', 0.92);
}

async function captureHeroAndGallery(
  project: Project,
  wantGallery: boolean,
  onProgress?: (msg: string) => void,
): Promise<{ hero: string | null; gallery: { label: string; img: string }[] }> {
  const gallery: { label: string; img: string }[] = [];
  let hero: string | null = null;

  if (!viewport) {
    // Fallback to saved camera thumbnails if 3D viewport isn't mounted
    for (const cam of project.cameras.slice(0, 4)) {
      if (cam.thumb) {
        if (!hero) hero = cam.thumb;
        if (wantGallery) gallery.push({ label: cam.name, img: cam.thumb });
      }
    }
    return { hero, gallery };
  }

  const prevCam = viewport.getCamera();
  try {
    onProgress?.('Capturing hero 3D rendering…');
    if (project.cameras.length > 0) {
      const c0 = project.cameras[0];
      const canvas = await viewport.capture(1440, 810, { position: c0.position, target: c0.target, fov: c0.fov });
      hero = canvas.toDataURL('image/jpeg', 0.9);
      if (wantGallery) {
        gallery.push({ label: c0.name || 'Primary Perspective', img: hero });
        for (let i = 1; i < Math.min(4, project.cameras.length); i++) {
          const cam = project.cameras[i];
          onProgress?.(`Capturing 3D view ${i + 1} of ${Math.min(4, project.cameras.length)}…`);
          const gc = await viewport.capture(1120, 680, { position: cam.position, target: cam.target, fov: cam.fov });
          gallery.push({ label: cam.name || `View ${i + 1}`, img: gc.toDataURL('image/jpeg', 0.88) });
        }
      }
    } else {
      const heroCanvas = await viewport.capture(1440, 810);
      hero = heroCanvas.toDataURL('image/jpeg', 0.9);
      if (wantGallery) {
        gallery.push({ label: 'Aerial 3D Overview', img: hero });
        // Also capture an automatic human eye-level perspective
        onProgress?.('Capturing eye-level 3D perspective…');
        const ob = selectionBounds(project.objects.filter((o) => !o.hidden && o.type !== 'propertyLine'));
        const s = project.site;
        const cx = ob ? (ob.minX + ob.maxX) / 2 : s.x + s.width / 2;
        const cy = ob ? (ob.minY + ob.maxY) / 2 : s.y + s.depth / 2;
        const span = ob ? Math.max(ob.maxX - ob.minX, ob.maxY - ob.minY) : Math.max(s.width, s.depth);
        const dist = Math.max(10, Math.min(24, span * 0.65));
        const px = cx + dist * 0.42;
        const py = cy - dist * 0.84;
        const gh = store.site().surfaceAt(px, py).h;
        const th = store.site().surfaceAt(cx, cy).h;
        const eyeCanvas = await viewport.capture(1120, 680, {
          position: [px, gh + 1.7, -py],
          target: [cx, th + 1.35, -cy],
          fov: 46,
        });
        gallery.push({ label: 'Backyard Eye-Level View', img: eyeCanvas.toDataURL('image/jpeg', 0.88) });
      }
    }
  } finally {
    viewport.setCamera(prevCam);
  }
  return { hero, gallery };
}

function drawPageChrome(doc: jsPDF, title: string, company: string, quoteNo: string, pageNum: number, totalPages: number) {
  const W = 8.5;
  const H = 11;
  // Top thin bar
  doc.setFillColor(...FOREST);
  doc.rect(0, 0, W, 0.52, 'F');
  doc.setTextColor(255, 255, 255);
  doc.setFont('helvetica', 'bold');
  doc.setFontSize(10);
  doc.text(title.toUpperCase(), 0.55, 0.33);
  doc.setFont('helvetica', 'normal');
  doc.setFontSize(8.5);
  doc.text(fitText(doc, `${company}${quoteNo ? `   |   ${quoteNo}` : ''}`, 3.6), W - 0.55, 0.33, { align: 'right' });

  // Bottom hairline & page number
  doc.setDrawColor(...BORDER);
  doc.setLineWidth(0.01);
  doc.line(0.55, H - 0.52, W - 0.55, H - 0.52);
  doc.setTextColor(...MUTED);
  doc.setFontSize(8);
  doc.text(`Prepared with Landscape Logics Landscape Studio`, 0.55, H - 0.32);
  doc.text(`Page ${pageNum} of ${totalPages}`, W - 0.55, H - 0.32, { align: 'right' });
}

/** Shorten text with an ellipsis so it fits in maxW inches at the current font. */
function fitText(doc: jsPDF, text: string, maxW: number): string {
  if (doc.getTextWidth(text) <= maxW) return text;
  let t = text;
  while (t.length > 1 && doc.getTextWidth(t + '…') > maxW) t = t.slice(0, -1);
  return t.trimEnd() + '…';
}

function addImageSafe(doc: jsPDF, dataUrl: string, x: number, y: number, w: number, h: number) {
  try {
    const fmt = dataUrl.startsWith('data:image/png') ? 'PNG' : 'JPEG';
    doc.addImage(dataUrl, fmt, x, y, w, h, undefined, 'FAST');
  } catch {
    /* skip invalid image data */
  }
}

/** Generate and download a complete, client-ready branded proposal PDF. */
export async function generateProposalPDF(project: Project, site: SiteModel, opts: ProposalPdfOptions): Promise<{ blob: Blob; fileName: string }> {
  const cfg = store.get().config;
  const crm = { ...defaultProjectCrm(project.id), ...(project.crm ?? {}) };
  const company = project.info.company || cfg.company || 'Landscape Logics Landscape Studio';
  const designer = project.info.designer || cfg.designer || '';
  const logo = cfg.logo || '';
  const quoteNo = crm.quoteNumber || `LL-${new Date().getFullYear()}`;
  const issueDate = todayISO(0);
  const validUntil = crm.validUntil || todayISO(30);
  const depositPct = Math.max(0, Math.min(100, crm.depositPercent ?? 50));
  const optText = optionTierLabel(crm.optionTier, crm.optionLabel);

  const est = computeEstimate(project, site);
  const smart = computeSmartData(project, site);
  const plantCat = smart.categories.find((c) => c.id === 'plants');
  const subtotal = est.reduce((s, l) => s + l.total, 0);
  const depositAmt = (subtotal * depositPct) / 100;
  const fin = { ...DEFAULT_FINANCING, ...(crm.financing ?? {}) };
  const monthlyAmt = fin.enabled && subtotal > 0 ? monthlyPayment(subtotal, fin.apr, fin.termMonths) : 0;
  const bloomData = computeBloomCalendar(project);
  const addOns = (crm.optionalAddOns ?? []).filter((a) => a.label.trim());

  const { hero, gallery } = await captureHeroAndGallery(project, opts.includeGallery, opts.onProgress);

  // Pre-warm 3D plant thumbnails so every species row in the Plant Schedule has a crisp illustration
  if (opts.includePlants && plantCat && plantCat.rows.length > 0) {
    opts.onProgress?.('Rendering plant schedule thumbnails…');
    for (const r of plantCat.rows) if (r.ref) thumbs.get('plant', r.ref, 'persp', 128);
    await thumbs.idle(2500);
  }

  opts.onProgress?.('Composing branded proposal pages…');
  const doc = new jsPDF({ orientation: 'portrait', unit: 'in', format: 'letter' });
  const W = 8.5;
  const H = 11;
  // Header title for each page, by page number: a section that runs onto more pages keeps its title there.
  const pageTitles: string[] = [];
  const titleNewPages = (title: string) => {
    for (let p = 1; p <= doc.getNumberOfPages(); p++) pageTitles[p] ??= title;
  };

  // =========================================================================
  // PAGE 1: BRANDED COVER PAGE
  // =========================================================================
  doc.setFillColor(...FOREST);
  doc.rect(0, 0, W, 1.48, 'F');
  doc.setFillColor(...ACCENT_GOLD);
  doc.rect(0, 1.48, W, 0.05, 'F');

  let titleLeft = 0.55;
  if (logo && logo.startsWith('data:image')) {
    addImageSafe(doc, logo, 0.55, 0.28, 0.92, 0.92);
    titleLeft = 1.62;
  }

  doc.setTextColor(255, 255, 255);
  doc.setFont('helvetica', 'bold');
  doc.setFontSize(17);
  doc.text(fitText(doc, company, W - 2.6 - titleLeft), titleLeft, 0.68);
  doc.setFont('helvetica', 'normal');
  doc.setFontSize(9.5);
  doc.setTextColor(200, 224, 210);
  doc.text(designer ? `Landscape Design & Build  ·  ${designer}` : 'Landscape Architecture & Outdoor Living Proposal', titleLeft, 0.94);

  doc.setTextColor(255, 255, 255);
  doc.setFont('helvetica', 'bold');
  doc.setFontSize(9);
  doc.text('DESIGN PROPOSAL', W - 0.55, 0.56, { align: 'right' });
  doc.setFont('helvetica', 'normal');
  doc.setFontSize(8.5);
  doc.setTextColor(215, 232, 222);
  doc.text(`Quote: ${quoteNo}`, W - 0.55, 0.80, { align: 'right' });
  doc.text(`Issued: ${issueDate}`, W - 0.55, 1.00, { align: 'right' });
  doc.text(`Valid Through: ${validUntil}`, W - 0.55, 1.20, { align: 'right' });

  // Hero 3D Render frame
  const heroY = 1.82;
  const heroH = 4.18;
  doc.setFillColor(235, 238, 234);
  doc.roundedRect(0.55, heroY, W - 1.1, heroH, 0.08, 0.08, 'F');
  if (hero) {
    addImageSafe(doc, hero, 0.58, heroY + 0.03, W - 1.16, heroH - 0.06);
  } else {
    const planFallback = renderPlanSnapshot(project, site, 1440, 810);
    addImageSafe(doc, planFallback, 0.58, heroY + 0.03, W - 1.16, heroH - 0.06);
  }
  doc.setDrawColor(...BORDER);
  doc.setLineWidth(0.015);
  doc.roundedRect(0.55, heroY, W - 1.1, heroH, 0.08, 0.08, 'S');

  // Project Title & Option Badge
  let y = heroY + heroH + 0.42;
  doc.setTextColor(...FOREST);
  doc.setFont('helvetica', 'bold');
  doc.setFontSize(22);
  // A long name wraps to a second, smaller line instead of running off the page.
  const projectTitle = project.name || 'Outdoor Living Master Plan';
  if (doc.getTextWidth(projectTitle) > W - 1.1) {
    doc.setFontSize(16);
    const lines: string[] = doc.splitTextToSize(projectTitle, W - 1.1);
    doc.text(lines[0], 0.55, y - 0.12);
    if (lines.length > 1) doc.text(fitText(doc, lines.slice(1).join(' '), W - 1.1), 0.55, y + 0.12);
    y += 0.12;
  } else {
    doc.text(projectTitle, 0.55, y);
  }

  if (optText) {
    y += 0.28;
    doc.setFillColor(...FOREST_LIGHT);
    const pillW = Math.min(3.5, doc.getTextWidth(optText) * 0.45 + 0.45);
    doc.roundedRect(0.55, y - 0.17, pillW, 0.24, 0.05, 0.05, 'F');
    doc.setTextColor(255, 255, 255);
    doc.setFont('helvetica', 'bold');
    doc.setFontSize(8.5);
    doc.text(optText.toUpperCase(), 0.68, y - 0.01);
  }

  // Two-column Executive Summary Card
  y += 0.34;
  const cardH = 2.05;
  doc.setFillColor(...PAPER_TINT);
  doc.roundedRect(0.55, y, W - 1.1, cardH, 0.08, 0.08, 'F');
  doc.setDrawColor(...BORDER);
  doc.roundedRect(0.55, y, W - 1.1, cardH, 0.08, 0.08, 'S');

  // Left: Prepared For
  const lx = 0.8;
  let ly = y + 0.34;
  doc.setTextColor(...FOREST_LIGHT);
  doc.setFont('helvetica', 'bold');
  doc.setFontSize(8);
  doc.text('PREPARED FOR', lx, ly);
  ly += 0.26;
  doc.setTextColor(...SLATE);
  doc.setFont('helvetica', 'bold');
  doc.setFontSize(13);
  doc.text(fitText(doc, project.info.client || 'Valued Homeowner', 3.5), lx, ly);
  ly += 0.24;
  doc.setFont('helvetica', 'normal');
  doc.setFontSize(9.5);
  doc.setTextColor(...MUTED);
  if (project.info.address) {
    const addrLines = doc.splitTextToSize(project.info.address, 3.3);
    doc.text(addrLines, lx, ly);
    ly += addrLines.length * 0.19;
  }
  if (project.info.clientPhone) {
    doc.text(`Phone: ${project.info.clientPhone}`, lx, ly);
    ly += 0.19;
  }
  if (project.info.clientEmail) {
    doc.text(`Email: ${project.info.clientEmail}`, lx, ly);
  }

  // Vertical divider
  doc.setDrawColor(...BORDER);
  doc.line(4.55, y + 0.22, 4.55, y + cardH - 0.22);

  // Right: Investment Summary
  const rx = 4.82;
  let ry = y + 0.34;
  doc.setTextColor(...FOREST_LIGHT);
  doc.setFont('helvetica', 'bold');
  doc.setFontSize(8);
  doc.text('ESTIMATED INVESTMENT', rx, ry);
  ry += 0.4;
  doc.setTextColor(...FOREST);
  doc.setFont('helvetica', 'bold');
  doc.setFontSize(22);
  doc.text(fmtMoney(subtotal), rx, ry);
  ry += 0.28;
  doc.setFont('helvetica', 'normal');
  doc.setFontSize(9);
  doc.setTextColor(...SLATE);
  doc.text(`Deposit to Schedule (${depositPct}%): ${fmtMoney(depositAmt)}`, rx, ry);
  ry += 0.21;
  if (fin.enabled && monthlyAmt > 0) {
    doc.setFont('helvetica', 'bold');
    doc.setTextColor(...FOREST_LIGHT);
    doc.text(`Est. Financing: ${fmtMoney(monthlyAmt)}/mo (${fin.apr}% APR · ${fin.termMonths} mo)`, rx, ry);
    doc.setFont('helvetica', 'normal');
    ry += 0.21;
  }
  doc.setTextColor(...MUTED);
  doc.text(`Valid Through: ${validUntil}`, rx, ry);
  ry += 0.21;
  if (addOns.length > 0) {
    doc.text(`+ ${addOns.length} Optional Enhancement${addOns.length === 1 ? '' : 's'} Available`, rx, ry);
  }

  if (project.info.notes?.trim()) {
    const noteY = y + cardH + 0.28;
    doc.setFont('helvetica', 'bold');
    doc.setFontSize(8);
    doc.setTextColor(...FOREST_LIGHT);
    doc.text('PROJECT OVERVIEW & NOTES', 0.55, noteY);
    doc.setFont('helvetica', 'normal');
    doc.setFontSize(9);
    doc.setTextColor(...SLATE);
    const wrapped = doc.splitTextToSize(project.info.notes.trim(), W - 1.1).slice(0, 4);
    doc.text(wrapped, 0.55, noteY + 0.18);
  }

  titleNewPages('Cover');

  // =========================================================================
  // PAGE 2: 2D COLOR SITE PLAN
  // =========================================================================
  if (opts.includeSitePlan) {
    opts.onProgress?.('Rendering high-resolution 2D site plan…');
    doc.addPage();
    const planImg = renderPlanSnapshot(project, site);
    doc.setFillColor(...PAPER_TINT);
    doc.roundedRect(0.55, 0.78, W - 1.1, 7.6, 0.06, 0.06, 'F');
    addImageSafe(doc, planImg, 0.6, 0.83, W - 1.2, 7.5);
    doc.setDrawColor(...BORDER);
    doc.roundedRect(0.55, 0.78, W - 1.1, 7.6, 0.06, 0.06, 'S');

    // Site summary strip below plan
    const sy = 8.62;
    doc.setFillColor(...PAPER_TINT);
    doc.roundedRect(0.55, sy, W - 1.1, 1.5, 0.06, 0.06, 'F');
    doc.setDrawColor(...BORDER);
    doc.roundedRect(0.55, sy, W - 1.1, 1.5, 0.06, 0.06, 'S');
    doc.setFont('helvetica', 'bold');
    doc.setFontSize(9);
    doc.setTextColor(...FOREST);
    doc.text('SITE & DESIGN HIGHLIGHTS', 0.78, sy + 0.3);

    const plantCount = project.objects.filter((o) => !o.hidden && o.type === 'plant').length;
    const hardscapeCount = project.objects.filter((o) => !o.hidden && o.type === 'hardscape').length;
    const lightCount = project.objects.filter((o) => !o.hidden && o.type === 'stringLights').length;
    const stats = [
      `Lot Dimensions: ${fmtLen(project.site.width, { short: true })} × ${fmtLen(project.site.depth, { short: true })}`,
      `USDA Zone: ${project.site.zone ? `Zone ${project.site.zone}` : 'Standard'}`,
      `Design Elements: ${project.objects.filter((o) => !o.hidden).length} total (${plantCount} plants, ${hardscapeCount} hardscape/water areas${lightCount ? `, ${lightCount} light runs` : ''})`,
      `Property: ${project.info.address || project.name}`,
    ];
    doc.setFont('helvetica', 'normal');
    doc.setFontSize(9);
    doc.setTextColor(...SLATE);
    stats.forEach((line, i) => {
      doc.text(`•  ${line}`, 0.78, sy + 0.56 + i * 0.22);
    });
  }

  titleNewPages('2D Site Plan');

  // =========================================================================
  // PAGE 3: 3D RENDER SHOWCASE
  // =========================================================================
  if (opts.includeGallery && gallery.length > 0) {
    doc.addPage();
    doc.setFont('helvetica', 'bold');
    doc.setFontSize(12);
    doc.setTextColor(...FOREST);
    doc.text('3D Perspective Views', 0.55, 0.92);
    doc.setFont('helvetica', 'normal');
    doc.setFontSize(9);
    doc.setTextColor(...MUTED);
    doc.text('Photorealistic 3D views illustrating materials, plantings, structures, and atmosphere.', 0.55, 1.14);

    if (gallery.length <= 2) {
      // Large 2-up stacked showcase
      gallery.forEach((g, idx) => {
        const gy = 1.38 + idx * 4.45;
        addImageSafe(doc, g.img, 0.55, gy, W - 1.1, 3.95);
        doc.setDrawColor(...BORDER);
        doc.rect(0.55, gy, W - 1.1, 3.95, 'S');
        doc.setFont('helvetica', 'bold');
        doc.setFontSize(9);
        doc.setTextColor(...SLATE);
        doc.text(g.label, 0.55, gy + 4.16);
      });
    } else {
      // 2x2 grid
      const cw = 3.55;
      const ch = 2.65;
      gallery.slice(0, 4).forEach((g, idx) => {
        const col = idx % 2;
        const row = Math.floor(idx / 2);
        const gx = 0.55 + col * (cw + 0.3);
        const gy = 1.45 + row * (ch + 0.65);
        addImageSafe(doc, g.img, gx, gy, cw, ch);
        doc.setDrawColor(...BORDER);
        doc.rect(gx, gy, cw, ch, 'S');
        doc.setFont('helvetica', 'bold');
        doc.setFontSize(9);
        doc.setTextColor(...SLATE);
        doc.text(g.label, gx, gy + ch + 0.22);
      });
    }
  }

  titleNewPages('3D Render Showcase');

  // =========================================================================
  // PAGE 4: ILLUSTRATED PLANT SCHEDULE
  // =========================================================================
  if (opts.includePlants && plantCat && plantCat.rows.length > 0) {
    doc.addPage();
    let py = 0.92;
    doc.setFont('helvetica', 'bold');
    doc.setFontSize(12);
    doc.setTextColor(...FOREST);
    doc.text(`Planting Schedule (${plantCat.totals.qty?.v ?? plantCat.rows.length} Total Plants)`, 0.55, py);
    py += 0.28;

    const drawPlantHeader = (topY: number) => {
      doc.setFillColor(...FOREST);
      doc.rect(0.55, topY, W - 1.1, 0.28, 'F');
      doc.setTextColor(255, 255, 255);
      doc.setFont('helvetica', 'bold');
      doc.setFontSize(8.5);
      doc.text('Plant', 1.05, topY + 0.18);
      doc.text('Botanical Name', 3.45, topY + 0.18);
      doc.text('Size', 5.65, topY + 0.18);
      doc.text('Spread', 6.65, topY + 0.18);
      doc.text('Qty', W - 0.68, topY + 0.18, { align: 'right' });
      return topY + 0.28;
    };

    py = drawPlantHeader(py);

    for (let i = 0; i < plantCat.rows.length; i++) {
      const r = plantCat.rows[i];
      const rowH = 0.46;
      if (py + rowH > H - 0.85) {
        doc.addPage();
        py = drawPlantHeader(0.85);
      }
      if (i % 2 === 1) {
        doc.setFillColor(...PAPER_TINT);
        doc.rect(0.55, py, W - 1.1, rowH, 'F');
      }
      if (r.ref) {
        const th = thumbs.get('plant', r.ref, 'persp', 128);
        if (th) {
          addImageSafe(doc, th.toDataURL('image/png'), 0.62, py + 0.04, 0.36, 0.36);
        }
      }
      doc.setFont('helvetica', 'bold');
      doc.setFontSize(9);
      doc.setTextColor(...SLATE);
      doc.text(r.label.slice(0, 32), 1.05, py + 0.27);
      doc.setFont('helvetica', 'italic');
      doc.setFontSize(8.5);
      doc.setTextColor(...MUTED);
      doc.text(String(r.values.botanical?.v ?? '').slice(0, 30), 3.45, py + 0.27);
      doc.setFont('helvetica', 'normal');
      doc.setTextColor(...SLATE);
      doc.text(String(r.values.container?.v ?? ''), 5.65, py + 0.27);
      const spVal = Number(r.values.spacing?.v ?? 0);
      doc.text(spVal > 0 ? fmtLen(spVal, { short: true }) : '–', 6.65, py + 0.27);
      doc.setFont('helvetica', 'bold');
      doc.text(String(Math.round(Number(r.values.qty?.v ?? 0))), W - 0.68, py + 0.27, { align: 'right' });
      doc.setDrawColor(232, 235, 232);
      doc.line(0.55, py + rowH, W - 0.55, py + rowH);
      py += rowH;
    }
  }

  titleNewPages('Planting Schedule');

  // =========================================================================
  // 4-SEASON BLOOM CALENDAR & HOMEOWNER CARE GUIDE
  // =========================================================================
  if (opts.includeBloomCalendar !== false && bloomData.rows.length > 0) {
    opts.onProgress?.('Building 4-season bloom calendar…');
    doc.addPage();
    let by = 0.92;
    doc.setFont('helvetica', 'bold');
    doc.setFontSize(12);
    doc.setTextColor(...FOREST);
    doc.text('4-Season Bloom Calendar & Care Guide', 0.55, by);
    by += 0.2;
    doc.setFont('helvetica', 'normal');
    doc.setFontSize(8.8);
    doc.setTextColor(...MUTED);
    doc.text(
      `Year-round color & foliage timeline across ${bloomData.rows.length} species (${bloomData.totalPlants} plants · ${bloomData.evergreenPct}% evergreen backbone).`,
      0.55,
      by,
    );
    by += 0.28;

    // 4-Season Balance Strip
    const seasons = [
      { label: 'Spring (Mar–May)', val: bloomData.seasons.spring, col: [47, 158, 68] as [number, number, number] },
      { label: 'Summer (Jun–Aug)', val: bloomData.seasons.summer, col: [232, 89, 12] as [number, number, number] },
      { label: 'Fall (Sep–Nov)', val: bloomData.seasons.fall, col: [184, 142, 62] as [number, number, number] },
      { label: 'Winter (Dec–Feb)', val: bloomData.seasons.winter, col: [28, 126, 214] as [number, number, number] },
    ];
    const boxW = (W - 1.1 - 0.3) / 4;
    seasons.forEach((sn, idx) => {
      const bx = 0.55 + idx * (boxW + 0.1);
      doc.setFillColor(...PAPER_TINT);
      doc.roundedRect(bx, by, boxW, 0.56, 0.05, 0.05, 'F');
      doc.setDrawColor(...BORDER);
      doc.roundedRect(bx, by, boxW, 0.56, 0.05, 0.05, 'S');
      doc.setFont('helvetica', 'bold');
      doc.setFontSize(7.8);
      doc.setTextColor(...MUTED);
      doc.text(sn.label, bx + 0.1, by + 0.2);
      doc.setFontSize(12);
      doc.setTextColor(...sn.col);
      doc.text(`${sn.val}%`, bx + 0.1, by + 0.44);
    });
    by += 0.76;

    // 12-Month Matrix Header
    const nameW = 2.65;
    const cellW = (W - 1.1 - nameW) / 12;
    const drawBloomHeader = (topY: number) => {
      doc.setFillColor(...FOREST);
      doc.rect(0.55, topY, W - 1.1, 0.26, 'F');
      doc.setTextColor(255, 255, 255);
      doc.setFont('helvetica', 'bold');
      doc.setFontSize(7.8);
      doc.text('Species', 0.65, topY + 0.17);
      MONTH_SHORT.forEach((m, i) => {
        doc.text(m, 0.55 + nameW + i * cellW + cellW / 2, topY + 0.17, { align: 'center' });
      });
      return topY + 0.26;
    };

    const hexToRgb = (hex: string): [number, number, number] => {
      const clean = hex.replace('#', '');
      const n = parseInt(clean.length === 3 ? clean.split('').map((c) => c + c).join('') : clean, 16);
      return [(n >> 16) & 255, (n >> 8) & 255, n & 255];
    };

    by = drawBloomHeader(by);
    const bRowH = 0.28;
    bloomData.rows.slice(0, 22).forEach((row, rIdx) => {
      if (by + bRowH > H - 2.0) {
        doc.addPage();
        by = drawBloomHeader(0.92);
      }
      if (rIdx % 2 === 1) {
        doc.setFillColor(...PAPER_TINT);
        doc.rect(0.55, by, W - 1.1, bRowH, 'F');
      }
      doc.setFont('helvetica', 'bold');
      doc.setFontSize(8);
      doc.setTextColor(...SLATE);
      doc.text(`${row.def.common.slice(0, 26)} (×${row.count})`, 0.64, by + 0.18);

      row.months.forEach((cell, mi) => {
        const cx = 0.55 + nameW + mi * cellW + 0.04;
        const cw = cellW - 0.08;
        if (cell.kind === 'bloom') {
          doc.setFillColor(...hexToRgb(cell.color));
          doc.roundedRect(cx, by + 0.05, cw, bRowH - 0.1, 0.04, 0.04, 'F');
        } else if (cell.kind === 'fall') {
          doc.setFillColor(...hexToRgb(cell.color));
          doc.roundedRect(cx, by + 0.07, cw, bRowH - 0.14, 0.03, 0.03, 'F');
        } else if (cell.kind === 'evergreen') {
          doc.setFillColor(125, 168, 134);
          doc.rect(cx, by + 0.1, cw, bRowH - 0.2, 'F');
        } else if (cell.kind === 'foliage') {
          doc.setFillColor(200, 218, 202);
          doc.rect(cx, by + 0.12, cw, bRowH - 0.24, 'F');
        }
      });
      doc.setDrawColor(232, 235, 232);
      doc.line(0.55, by + bRowH, W - 0.55, by + bRowH);
      by += bRowH;
    });

    // Legend + Care Guide
    by += 0.18;
    doc.setFont('helvetica', 'normal');
    doc.setFontSize(7.8);
    doc.setTextColor(...MUTED);
    doc.text('Legend: Rounded vivid bar = Active Bloom  •  Amber/Red bar = Fall Foliage  •  Green bar = Evergreen Structure  •  Pale bar = Summer Foliage', 0.55, by);
    by += 0.28;

    if (bloomData.careTips.length > 0 && by + 1.2 < H - 0.65) {
      doc.setFillColor(...PAPER_TINT);
      doc.roundedRect(0.55, by, W - 1.1, 0.34 + bloomData.careTips.length * 0.2, 0.06, 0.06, 'F');
      doc.setDrawColor(...BORDER);
      doc.roundedRect(0.55, by, W - 1.1, 0.34 + bloomData.careTips.length * 0.2, 0.06, 0.06, 'S');
      doc.setFont('helvetica', 'bold');
      doc.setFontSize(8.5);
      doc.setTextColor(...FOREST);
      doc.text('HOMEOWNER PLANT CARE & WATERING GUIDE', 0.72, by + 0.24);
      doc.setFont('helvetica', 'normal');
      doc.setFontSize(8.2);
      doc.setTextColor(...SLATE);
      bloomData.careTips.forEach((tip, ti) => {
        doc.text(`•  ${tip.slice(0, 108)}`, 0.72, by + 0.44 + ti * 0.19);
      });
    }
  }

  titleNewPages('Bloom Calendar & Care Guide');

  const fieldPages = new Set<number>();
  const fieldItems = opts.includeFieldChecklist ? crm.fieldChecklist ?? [] : [];
  if (fieldItems.length) {
    const startFieldPage = () => {
      doc.addPage();
      fieldPages.add(doc.getNumberOfPages());
      doc.setFont('helvetica', 'bold');
      doc.setFontSize(12);
      doc.setTextColor(...FOREST);
      doc.text('Field Visit Checklist', 0.55, 0.92);
      doc.setFont('helvetica', 'normal');
      doc.setFontSize(10);
      doc.setTextColor(...SLATE);
      return 1.28;
    };
    let y = startFieldPage();
    for (const item of fieldItems) {
      const lines: string[] = doc.splitTextToSize(`${item.zone} · ${item.text}`, W - 1.5);
      const height = 0.20 * lines.length + 0.10;
      if (y + height > H - 0.65) y = startFieldPage();
      doc.setDrawColor(...FOREST);
      doc.rect(0.57, y - 0.105, 0.12, 0.12);
      if (item.done) {
        doc.line(0.59, y - 0.04, 0.62, y - 0.012);
        doc.line(0.62, y - 0.012, 0.675, y - 0.086);
      }
      doc.text(lines, 0.8, y);
      y += height;
    }
  }

  titleNewPages('Field Visit Checklist');

  // =========================================================================
  // ESTIMATE, OPTIONAL ENHANCEMENTS, PAYMENT SCHEDULE, TERMS & SIGNATURE
  // =========================================================================
  doc.addPage();
  let ey = 0.92;
  doc.setFont('helvetica', 'bold');
  doc.setFontSize(12);
  doc.setTextColor(...FOREST);
  doc.text('Itemized Investment Estimate', 0.55, ey);
  ey += 0.26;

  const drawEstHeader = (topY: number) => {
    doc.setFillColor(...FOREST);
    doc.rect(0.55, topY, W - 1.1, 0.28, 'F');
    doc.setTextColor(255, 255, 255);
    doc.setFont('helvetica', 'bold');
    doc.setFontSize(8.5);
    doc.text('Scope Item', 0.68, topY + 0.18);
    doc.text('Qty', 4.75, topY + 0.18, { align: 'right' });
    doc.text('Unit', 5.05, topY + 0.18);
    doc.text('Unit Price', 6.45, topY + 0.18, { align: 'right' });
    doc.text('Total', W - 0.68, topY + 0.18, { align: 'right' });
    return topY + 0.28;
  };

  ey = drawEstHeader(ey);
  const rowH = 0.28;
  est.forEach((l, idx) => {
    if (ey + rowH > H - 1.0) {
      doc.addPage();
      ey = drawEstHeader(0.85);
    }
    if (idx % 2 === 1) {
      doc.setFillColor(...PAPER_TINT);
      doc.rect(0.55, ey, W - 1.1, rowH, 'F');
    }
    doc.setFont('helvetica', 'normal');
    doc.setFontSize(9);
    doc.setTextColor(...SLATE);
    doc.text(l.label.slice(0, 46), 0.68, ey + 0.19);
    doc.text(l.qty.toLocaleString(), 4.75, ey + 0.19, { align: 'right' });
    doc.text(l.unit, 5.05, ey + 0.19);
    doc.text(fmtMoney(l.unitPrice), 6.45, ey + 0.19, { align: 'right' });
    doc.setFont('helvetica', 'bold');
    doc.text(fmtMoney(l.total), W - 0.68, ey + 0.19, { align: 'right' });
    ey += rowH;
  });

  // Total & Deposit summary band
  if (ey + 0.85 > H - 0.85) {
    doc.addPage();
    ey = 0.85;
  }
  doc.setFillColor(...FOREST);
  doc.rect(0.55, ey + 0.04, W - 1.1, 0.36, 'F');
  doc.setTextColor(255, 255, 255);
  doc.setFont('helvetica', 'bold');
  doc.setFontSize(10.5);
  doc.text('TOTAL PROJECT INVESTMENT', 0.72, ey + 0.27);
  doc.text(fmtMoney(subtotal), W - 0.72, ey + 0.27, { align: 'right' });
  ey += 0.46;

  doc.setFillColor(...PAPER_TINT);
  doc.rect(0.55, ey, W - 1.1, 0.3, 'F');
  doc.setTextColor(...FOREST);
  doc.setFont('helvetica', 'bold');
  doc.setFontSize(9);
  doc.text(`Deposit Required Upon Approval (${depositPct}%)`, 0.72, ey + 0.2);
  doc.text(fmtMoney(depositAmt), W - 0.72, ey + 0.2, { align: 'right' });
  ey += 0.34;

  if (fin.enabled && monthlyAmt > 0) {
    doc.setFillColor(238, 245, 240);
    doc.rect(0.55, ey, W - 1.1, 0.32, 'F');
    doc.setTextColor(...FOREST_LIGHT);
    doc.setFont('helvetica', 'bold');
    doc.setFontSize(8.8);
    doc.text(
      `Estimated Monthly Financing (${fin.apr}% APR · ${fin.termMonths} mos${fin.provider ? ` · ${fin.provider}` : ''})`,
      0.72,
      ey + 0.21,
    );
    doc.text(`~${fmtMoney(monthlyAmt)}/mo*`, W - 0.72, ey + 0.21, { align: 'right' });
    ey += 0.36;
  }
  ey += 0.14;

  // Optional Enhancements / Add-Ons Table
  if (addOns.length > 0) {
    // Keep the heading with at least the first two options.
    if (ey + 0.34 + Math.min(2, addOns.length) * 0.38 > H - 0.85) {
      doc.addPage();
      ey = 0.92;
    }
    doc.setFont('helvetica', 'bold');
    doc.setFontSize(10.5);
    doc.setTextColor(...FOREST);
    doc.text('Optional Enhancements (Initial to Include)', 0.55, ey);
    ey += 0.18;
    for (const a of addOns) {
      if (ey + 0.38 > H - 0.85) {
        doc.addPage();
        ey = 0.92;
      }
      doc.setFillColor(...PAPER_TINT);
      doc.roundedRect(0.55, ey, W - 1.1, 0.32, 0.04, 0.04, 'F');
      doc.setDrawColor(...BORDER);
      doc.rect(0.68, ey + 0.08, 0.16, 0.16, 'S');
      doc.setFont('helvetica', 'bold');
      doc.setFontSize(9);
      doc.setTextColor(...SLATE);
      const priceW = 1.3;
      const labelW = a.description ? 2.0 : W - 1.1 - 0.41 - priceW;
      doc.text(fitText(doc, a.label, labelW), 0.96, ey + 0.21);
      if (a.description) {
        doc.setFont('helvetica', 'normal');
        doc.setFontSize(8);
        doc.setTextColor(...MUTED);
        doc.text(fitText(doc, `— ${a.description}`, W - 0.72 - priceW - 3.1), 3.1, ey + 0.21);
      }
      doc.setFont('helvetica', 'bold');
      doc.setFontSize(9);
      doc.setTextColor(...FOREST);
      doc.text(`+ ${fmtMoney(a.price)}`, W - 0.72, ey + 0.21, { align: 'right' });
      ey += 0.38;
    }
    ey += 0.16;
  }

  // Payment Schedule, Terms & Signature Block
  if (opts.includeTerms) {
    const payText = crm.paymentSchedule || DEFAULT_PAYMENT_SCHEDULE;
    const termsText = crm.terms || DEFAULT_PROPOSAL_TERMS;
    const payLines = doc.splitTextToSize(payText, W - 1.1);
    const termLines = doc.splitTextToSize(termsText, W - 1.1);
    const neededH = 0.45 + payLines.length * 0.16 + 0.4 + termLines.length * 0.15 + 1.65;
    if (ey + neededH > H - 0.7) {
      doc.addPage();
      ey = 0.92;
    }
    // Long text runs onto the next page a line at a time instead of off the bottom of this one.
    const writeLines = (lines: string[], lineH: number) => {
      for (const line of lines) {
        if (ey > H - 0.75) {
          doc.addPage();
          ey = 0.92;
        }
        doc.text(line, 0.55, ey);
        ey += lineH;
      }
    };

    doc.setFont('helvetica', 'bold');
    doc.setFontSize(9.5);
    doc.setTextColor(...FOREST);
    doc.text('PAYMENT SCHEDULE', 0.55, ey);
    ey += 0.18;
    doc.setFont('helvetica', 'normal');
    doc.setFontSize(8.8);
    doc.setTextColor(...SLATE);
    writeLines(payLines, 0.16);
    ey += 0.22;

    doc.setFont('helvetica', 'bold');
    doc.setFontSize(9.5);
    doc.setTextColor(...FOREST);
    doc.text('TERMS & CONDITIONS', 0.55, ey);
    ey += 0.18;
    doc.setFont('helvetica', 'normal');
    doc.setFontSize(8.2);
    doc.setTextColor(...MUTED);
    writeLines(termLines, 0.15);
    ey += 0.32;

    // Client Approval & Signature Box
    if (ey + 1.45 > H - 0.65) {
      doc.addPage();
      ey = 0.92;
    }
    doc.setFillColor(...PAPER_TINT);
    doc.roundedRect(0.55, ey, W - 1.1, 1.38, 0.06, 0.06, 'F');
    doc.setDrawColor(...FOREST_LIGHT);
    doc.setLineWidth(0.015);
    doc.roundedRect(0.55, ey, W - 1.1, 1.38, 0.06, 0.06, 'S');

    doc.setFont('helvetica', 'bold');
    doc.setFontSize(9.5);
    doc.setTextColor(...FOREST);
    doc.text('PROPOSAL ACCEPTANCE & AUTHORIZATION', 0.75, ey + 0.26);
    doc.setFont('helvetica', 'normal');
    doc.setFontSize(8);
    doc.setTextColor(...MUTED);
    doc.text(
      `By signing below, Client approves the scope, estimate, and terms of Quote ${quoteNo} and authorizes work to be scheduled.`,
      0.75,
      ey + 0.45,
    );

    const lineY = ey + 1.02;
    doc.setDrawColor(...SLATE);
    doc.setLineWidth(0.01);
    // Client signature + Date
    doc.line(0.75, lineY, 3.6, lineY);
    doc.line(3.8, lineY, 4.7, lineY);
    // Contractor signature + Date
    doc.line(5.0, lineY, 7.05, lineY);
    doc.line(7.2, lineY, 7.75, lineY);

    doc.setFontSize(7.5);
    doc.setTextColor(...MUTED);
    doc.text(fitText(doc, `Client Signature (${project.info.client || 'Homeowner'})`, 2.95), 0.75, lineY + 0.16);
    doc.text('Date', 3.8, lineY + 0.16);
    doc.text(fitText(doc, `Authorized Representative (${company})`, 2.1), 5.0, lineY + 0.16);
    doc.text('Date', 7.2, lineY + 0.16);
  }

  titleNewPages('Investment Estimate & Acceptance');

  // Stamp consistent header/footer chrome on pages 2..N
  const totalPages = doc.getNumberOfPages();
  for (let p = 2; p <= totalPages; p++) {
    doc.setPage(p);
    const title = fieldPages.has(p) ? 'Field Visit Checklist' : pageTitles[p] ?? 'Investment Estimate & Acceptance';
    drawPageChrome(doc, title, company, quoteNo, p, totalPages);
  }

  opts.onProgress?.('Saving PDF…');
  const filename = `${safeName(project.name)}-Proposal-${safeName(quoteNo)}.pdf`;
  const blob = doc.output('blob');
  downloadBlob(blob, filename);
  return { blob, fileName: filename };
}
