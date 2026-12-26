// The site visit brief reviewed in Landscape Logics Field, read for the client's Requirements (pure, no Firebase).
//
// The phone's summarizeNotes brief (apps/web/functions/src/model.ts SUMMARY_INSTRUCTIONS) sorts the walk and talk notes
// under fixed headings with short dash lines, and keeps "Photo 3" on a line about the third photo of the visit
// (FieldNoteSummary on iOS and Android numbers the visit's photos from 1, in the order they were taken). The imported
// design keeps those photos in the same order (fieldVisit.photoIds), so a number finds its picture again.
//
// Where the briefs are: the phone saves them on the Landscape Logics project picked there
// (users/{uid}/projects/{that id}/fieldSummaries, each with the visit's id). A design imported from that visit is its own
// project (fieldVisit.linkedProjectId names the picked one), so it reads both: its own briefs, and the linked project's
// briefs for this visit. The Mac app (LandscapeLogicsCore VisitNotes.swift) does the same.
import type { FieldVisitOrigin } from '../model/types';

/** The brief's headings, in the order the AI writes them. */
export const VISIT_NOTE_HEADINGS = ['Client wishes', 'Problems on site', 'Keep as is', 'Measurements', 'Open questions'] as const;

export interface VisitNoteLine {
  text: string;
  /** Photo numbers the line names, from 1, in the order named. */
  photos: number[];
}

export interface VisitNoteSection {
  /** One of VISIT_NOTE_HEADINGS, another heading the brief used, or '' for lines before any heading. */
  heading: string;
  lines: VisitNoteLine[];
}

const BULLET = /^\s*(?:[-–—•*]|\d+[.)])\s+/;

function cleanHeading(line: string): string | null {
  // "Client wishes", "Client wishes:", "**Client wishes**", "## Client wishes", "CLIENT WISHES (2)"
  const bare = line.replace(/^\s*#{1,6}\s*/, '').replace(/\*\*|__/g, '').trim().replace(/:$/, '').replace(/\s*\(\d+\)$/, '').trim();
  if (!bare) return null;
  const known = VISIT_NOTE_HEADINGS.find((h) => h.toLowerCase() === bare.toLowerCase());
  if (known) return known;
  // Another short title line written as a heading ("Notes:", "## Access") counts too; plain sentences don't.
  const marked = /^\s*#{1,6}\s/.test(line) || /:\s*$/.test(line) || /^\s*(\*\*|__).+(\*\*|__)\s*:?\s*$/.test(line);
  return marked && bare.length <= 40 && !/[.!?]$/.test(bare) ? bare : null;
}

/**
 * The photo numbers a line names: "Photo 3", "photo #3", "Photos 2 and 4", "Photos 2, 3 & 5", "(photos 1–3)".
 * In the order named, each once.
 */
export function photoNumbers(line: string): number[] {
  const out: number[] = [];
  const add = (n: number) => {
    if (Number.isInteger(n) && n > 0 && n <= 999 && !out.includes(n)) out.push(n);
  };
  // A dash makes a range only when it has no spaces ("Photos 1-3"), so "Photo 2 - 12 ft" stays photo 2.
  const re = /\bphotos?\s*#?\s*(\d+(?:(?:\s*(?:,|&|\band\b|\bto\b)\s*|[-–—])#?\d+)*)/gi;
  for (const m of line.matchAll(re)) {
    const list = m[1];
    const parts = list.split(/\s*(?:,|&|\band\b)\s*/i).filter(Boolean);
    for (const part of parts) {
      const range = /^#?(\d+)(?:\s*\bto\b\s*|[-–—])#?(\d+)$/i.exec(part.trim());
      if (range) {
        const a = Number(range[1]);
        const b = Number(range[2]);
        if (b >= a && b - a <= 50) for (let n = a; n <= b; n++) add(n);
        else {
          add(a);
          add(b);
        }
      } else add(Number(part.replace('#', '').trim()));
    }
  }
  return out;
}

/** The brief sorted into its headings, each line with the photos it names. Empty headings are dropped. */
export function parseVisitBrief(text: string): VisitNoteSection[] {
  const sections: VisitNoteSection[] = [];
  let current: VisitNoteSection | null = null;
  for (const raw of text.split(/\r?\n/)) {
    if (!raw.trim()) continue;
    const isBullet = BULLET.test(raw);
    const heading = isBullet ? null : cleanHeading(raw);
    if (heading !== null) {
      current = sections.find((s) => s.heading === heading) ?? null;
      if (!current) sections.push((current = { heading, lines: [] }));
      continue;
    }
    const lineText = raw.replace(BULLET, '').trim();
    if (!lineText) continue;
    if (!current) sections.push((current = { heading: '', lines: [] }));
    current.lines.push({ text: lineText, photos: photoNumbers(lineText) });
  }
  return sections.filter((s) => s.lines.length > 0);
}

/** The imported photo id for a photo number in the brief (from 1), or null if the design has no such photo. */
export function photoIdForNumber(origin: Pick<FieldVisitOrigin, 'photoIds'> | undefined, n: number): string | null {
  const ids = origin?.photoIds ?? [];
  return Number.isInteger(n) && n >= 1 && n <= ids.length ? ids[n - 1] : null;
}

/** Where a design's site visit briefs are saved: its own project, and the phone's linked project for its visit. */
export interface SummarySource {
  projectId: string;
  /** Only briefs for this visit count (set for the linked project, which may hold other visits' briefs). */
  visitId?: string;
}

export function summarySources(project: { id: string; fieldVisit?: Pick<FieldVisitOrigin, 'visitId' | 'linkedProjectId'> }): SummarySource[] {
  const out: SummarySource[] = project.id ? [{ projectId: project.id }] : [];
  const fv = project.fieldVisit;
  if (fv?.linkedProjectId && fv.linkedProjectId !== project.id && fv.visitId) out.push({ projectId: fv.linkedProjectId, visitId: fv.visitId });
  return out;
}

/** The briefs from each source that count for the design, newest first, each once. */
export function mergeSummaries<T extends { id: string; visitId: string; reviewedAt: number | null }>(
  lists: { source: SummarySource; items: T[] }[],
): T[] {
  const byId = new Map<string, T>();
  for (const { source, items } of lists) {
    for (const it of items) {
      if (source.visitId && it.visitId !== source.visitId) continue;
      const existing = byId.get(it.id);
      if (!existing || (it.reviewedAt !== null && (existing.reviewedAt === null || it.reviewedAt > existing.reviewedAt))) {
        byId.set(it.id, it);
      }
    }
  }
  return [...byId.values()].sort((a, b) => (b.reviewedAt ?? -Infinity) - (a.reviewedAt ?? -Infinity));
}
