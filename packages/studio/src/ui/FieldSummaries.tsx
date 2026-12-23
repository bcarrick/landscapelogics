// "Reviewed field summaries": read-only list of AI summaries reviewed and saved in Landscape Logics Field on a phone.
// Used in the desktop Details tab (Panel.tsx) and the mobile viewer's Details tab (MobileEditor.tsx).
// SiteVisitNotes: the newest one, sorted under its headings with the visit's photos beside the lines that name them,
// in the client's Requirements (crm/ProjectCrmSection.tsx). Design with AI starts from the same brief.
import { useEffect, useMemo, useState } from 'react';
import { CloudOff, Loader2, Lock, Smartphone } from 'lucide-react';
import { useFieldSummaries, type FieldSummariesState } from '../cloud/fieldSummaries';
import { listMedia, syncMedia, type MediaItem } from '../app/persistence';
import { fieldPhotoMediaId } from '../app/fieldVisitImport';
import { parseVisitBrief, photoIdForNumber } from '../crm/visitNotes';
import { useStore } from '../app/store';
import { cx } from './kit';

const dateFmt = new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeStyle: 'short' });

export function fmtReviewed(ms: number | null) {
  return ms === null ? 'Review date pending' : `Reviewed ${dateFmt.format(new Date(ms))}`;
}

export function summariesCountLabel(s: FieldSummariesState) {
  return s.status === 'ready' && s.items.length ? String(s.items.length) : undefined;
}

/** The list itself; `variant` picks desktop inspector or mobile sheet styling. */
export function FieldSummariesList({ variant = 'desktop' }: { variant?: 'desktop' | 'mobile' }) {
  const id = useStore((s) => s.project.id);
  const fieldVisit = useStore((s) => s.project.fieldVisit);
  const s = useFieldSummaries({ id, fieldVisit });
  return <FieldSummariesView state={s} variant={variant} />;
}

export function FieldSummariesView({ state: s, variant }: { state: FieldSummariesState; variant: 'desktop' | 'mobile' }) {
  const note = (icon: React.ReactNode, text: string) => (
    <div className="fs-note" role="status">
      {icon}
      <span>{text}</span>
    </div>
  );
  let body: React.ReactNode;
  if (s.status === 'loading') body = note(<Loader2 size={13} className="spin" />, 'Loading summaries…');
  else if (s.status === 'signed-out') body = note(<Lock size={13} />, 'Sign in to see summaries saved from Landscape Logics Field.');
  else if (s.status === 'denied') body = note(<Lock size={13} />, 'Your account can’t view summaries for this project. It may have been deleted, or it belongs to another account.');
  else if (s.status === 'error') body = note(<CloudOff size={13} />, `Couldn’t load summaries: ${s.message}`);
  else {
    body = (
      <>
        {s.offline && note(<CloudOff size={13} />, s.items.length ? 'Offline: showing summaries saved on this device.' : 'Offline: summaries will load when you reconnect.')}
        {s.items.length === 0 && !s.offline && note(<Smartphone size={13} />, 'No reviewed summaries yet. Summaries reviewed and saved in Landscape Logics Field on a phone show up here.')}
        {s.items.length > 0 && (
          <ul className="fs-list">
            {s.items.map((it) => (
              <li key={it.id} className="fs-item">
                <div className="fs-date">{fmtReviewed(it.reviewedAt)}</div>
                <div className="fs-text">{it.text}</div>
              </li>
            ))}
          </ul>
        )}
      </>
    );
  }
  return (
    <div className={cx('fs', variant === 'mobile' && 'fs-mobile')} aria-label="Reviewed field summaries">
      {body}
    </div>
  );
}

/** The open design's Field photos on this device, by imported photo id, as object URLs (revoked when they change). */
function useFieldPhotoUrls(projectId: string, wanted: string[]): Map<string, string> {
  const [items, setItems] = useState<MediaItem[]>([]);
  const key = wanted.join(',');
  useEffect(() => {
    if (!key) {
      setItems([]);
      return;
    }
    let live = true;
    const ids = new Set(key.split(',').map((photoId) => fieldPhotoMediaId(projectId, photoId)));
    const load = () => listMedia(projectId).then((all) => live && setItems(all.filter((m) => ids.has(m.id))));
    // What's on this device first, then what the account has from the computer that imported the visit.
    void load().then(() => syncMedia(projectId)).then((changed) => {
      if (changed && live) void load();
    });
    return () => {
      live = false;
    };
  }, [projectId, key]);
  const urls = useMemo(() => {
    const m = new Map<string, string>();
    for (const it of items) m.set(it.id, URL.createObjectURL(it.blob));
    return m;
  }, [items]);
  useEffect(() => () => urls.forEach((u) => URL.revokeObjectURL(u)), [urls]);
  return useMemo(() => {
    const byPhoto = new Map<string, string>();
    for (const photoId of key ? key.split(',') : []) {
      const url = urls.get(fieldPhotoMediaId(projectId, photoId));
      if (url) byPhoto.set(photoId, url);
    }
    return byPhoto;
  }, [urls, key, projectId]);
}

/**
 * Dan's sorted walk and talk notes from the newest brief reviewed in Field, in the client's Requirements: each heading
 * (client wishes, problems, measurements…) with its lines, and the visit's photos beside the lines that name them.
 */
export function SiteVisitNotes() {
  const id = useStore((s) => s.project.id);
  const fieldVisit = useStore((s) => s.project.fieldVisit);
  const state = useFieldSummaries({ id, fieldVisit });
  const latest = state.status === 'ready' ? state.items.find((it) => it.text.trim()) : undefined;
  const usableCount = state.status === 'ready' ? state.items.filter((it) => it.text.trim()).length : 0;
  const sections = useMemo(() => (latest ? parseVisitBrief(latest.text) : []), [latest]);
  const photoIds = useMemo(() => {
    const out: string[] = [];
    for (const sec of sections) for (const line of sec.lines) for (const n of line.photos) {
      const pid = photoIdForNumber(fieldVisit, n);
      if (pid && !out.includes(pid)) out.push(pid);
    }
    return out;
  }, [sections, fieldVisit]);
  const urls = useFieldPhotoUrls(id, photoIds);
  const [open, setOpen] = useState<string | null>(null);
  if (!latest || !sections.length) return null;
  const earlier = Math.max(0, usableCount - 1);
  return (
    <div className="svn" aria-label="Site visit notes">
      <div className="svn-head">
        <Smartphone size={12} />
        <span>From the site visit · {fmtReviewed(latest.reviewedAt)} in Landscape Logics Field</span>
      </div>
      {sections.map((sec, si) => (
        <div key={`${sec.heading}-${si}`} className="svn-section">
          {sec.heading && <div className="svn-heading">{sec.heading}</div>}
          <ul className="svn-lines">
            {sec.lines.map((line, li) => {
              const pics = line.photos
                .map((n) => ({ n, pid: photoIdForNumber(fieldVisit, n) }))
                .map(({ n, pid }) => ({ n, pid, url: pid ? urls.get(pid) : undefined }))
                .filter((p): p is { n: number; pid: string; url: string } => !!p.url);
              const shown = pics.find((p) => `${si}.${li}.${p.pid}` === open);
              return (
                <li key={li} className="svn-line">
                  <div className="svn-row">
                    <span className="svn-text">{line.text}</span>
                    {pics.length > 0 && (
                      <span className="svn-thumbs">
                        {pics.map((p) => (
                          <button
                            key={p.pid}
                            type="button"
                            className={cx('svn-thumb', shown?.pid === p.pid && 'on')}
                            title={`Photo ${p.n}`}
                            aria-label={`Show photo ${p.n}`}
                            aria-pressed={shown?.pid === p.pid}
                            onClick={() => setOpen((o) => (o === `${si}.${li}.${p.pid}` ? null : `${si}.${li}.${p.pid}`))}
                          >
                            <img src={p.url} alt={`Photo ${p.n} from the site visit`} />
                          </button>
                        ))}
                      </span>
                    )}
                  </div>
                  {shown && <img className="svn-photo" src={shown.url} alt={`Photo ${shown.n} from the site visit`} />}
                </li>
              );
            })}
          </ul>
        </div>
      ))}
      {earlier > 0 && (
        <div className="crm-empty-mini">
          {earlier} earlier brief{earlier === 1 ? ' is' : 's are'} under Reviewed field summaries.
        </div>
      )}
      <div className="crm-empty-mini">Design with AI adds these notes to what it starts from.</div>
    </div>
  );
}
