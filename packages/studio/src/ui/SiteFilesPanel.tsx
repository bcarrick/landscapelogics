// Source files imported into a design's site, kept in the account: the save that runs after each import (plot plan,
// DXF, survey file, typed-in bearings), the Site tab's Site files section with Open, Download, Use as overlay and
// Delete, and placing a plot plan as the overlay (from a picked file or a saved one). Storage and Firestore are in
// cloud/siteFiles.ts.
import { useState } from 'react';
import { ChevronRight, Compass, Download, ExternalLink, FileCode, Image as ImageIcon, Layers, Mountain, Trash2 } from 'lucide-react';
import { store, useStore } from '../app/store';
import { downloadBlob, readFileAsDataURL } from '../app/persistence';
import { useAuth } from '../cloud/auth';
import { deleteSiteFile, keepReplacedOverlay, loadSiteFile, saveSiteFileToAccount, siteFileUrl, useSiteFiles } from '../cloud/siteFiles';
import { formatBytes } from '../cloud/captureArchiveModel';
import { canUseAsOverlay, siteFileLabel, type SiteFile, type SiteFileKind } from '../cloud/siteFilesModel';
import { Button, IconButton, ListSkeleton, Section, requestConfirm } from './kit';

const errText = (e: unknown) => (e instanceof Error ? e.message : String(e));

/**
 * Keeps a file that was just imported in the account, in the background. Signed out (or in Field's Studio) it does
 * nothing: the import is all there is, as before.
 */
export function keepSiteFile(kind: SiteFileKind, blob: Blob, fileName: string, summary?: string): void {
  const { id, name } = store.get().project;
  void saveSiteFileToAccount({ project: { id, name }, kind, blob, fileName, summary })
    .catch((e: unknown) => store.toast(`Imported, but ${fileName} could not be kept in your account: ${errText(e)}`, 'error'));
}

function imageSize(url: string): Promise<{ width: number; height: number }> {
  return new Promise((resolve, reject) => {
    const img = new Image();
    img.onload = () => resolve({ width: img.width, height: img.height });
    img.onerror = () => reject(new Error('That picture could not be read.'));
    img.src = url;
  });
}

/**
 * Puts a plot plan picture under the design as the overlay, sized to the lot. The overlay it replaces is kept in the
 * site files first when it isn't there yet, so a second plot plan no longer loses the first.
 */
async function placeOverlay(url: string, source: string): Promise<void> {
  const { width, height } = await imageSize(url);
  const before = store.get().project;
  void keepReplacedOverlay(before).then((kept) => {
    if (kept) store.toast(`Kept the earlier overlay (${kept.fileName}) under Site files`, 'success');
  }).catch(() => {});
  const p = store.get().project;
  const scale = p.site.width / width;
  store.update((d) => void (d.background = {
    image: url,
    x: p.site.x,
    y: p.site.y + p.site.depth / 2 + (height * scale) / 2,
    scale,
    rotation: 0,
    opacity: 0.8,
    visible: true,
    show3d: false,
    locked: true,
    source,
  }));
}

/** The Plot plan tile: places the picked picture as the overlay and keeps the original file. */
export async function importPlotPlanFile(f: File): Promise<void> {
  try {
    await placeOverlay(await readFileAsDataURL(f), f.name);
  } catch (e) {
    store.toast('Plot plan import failed: ' + errText(e), 'error');
    return;
  }
  keepSiteFile('plot-plan', f, f.name, 'Imported as the overlay');
  store.toast('Plot plan imported. Use "Scale from 2 points" to match true dimensions.');
}

function fileDate(ms: number): string {
  return new Date(ms).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' });
}

function KindIcon({ kind }: { kind: SiteFileKind }) {
  if (kind === 'plot-plan') return <ImageIcon size={18} />;
  if (kind === 'dxf') return <FileCode size={18} />;
  if (kind === 'survey') return <Mountain size={18} />;
  return <Compass size={18} />;
}

/** Site tab: every file imported into this design, with Open, Download, Use as overlay and Delete. */
export function SiteFilesSection() {
  const signedIn = useAuth().status === 'signed-in';
  const projectId = useStore((s) => s.project.id);
  const overlaySource = useStore((s) => s.project.background?.source ?? '');
  const { files, loading, error } = useSiteFiles(signedIn ? projectId : undefined);
  const [busy, setBusy] = useState<string | null>(null);
  if (!signedIn) return null;

  const open = async (f: SiteFile) => {
    try {
      window.open(await siteFileUrl(f), '_blank', 'noopener');
    } catch (e) {
      store.toast(`Could not open ${f.fileName}: ${errText(e)}`, 'error');
    }
  };
  const download = async (f: SiteFile) => {
    if (busy) return;
    setBusy(f.id);
    try {
      downloadBlob(await loadSiteFile(f), f.fileName);
    } catch (e) {
      store.toast(`Could not download ${f.fileName}: ${errText(e)}`, 'error');
    }
    setBusy(null);
  };
  const useAsOverlay = async (f: SiteFile) => {
    if (busy) return;
    setBusy(f.id);
    try {
      await placeOverlay(await readFileAsDataURL(await loadSiteFile(f)), f.fileName);
      store.toast(`${f.fileName} is the overlay now. Use "Scale 2 pts" to match true dimensions.`, 'success');
    } catch (e) {
      store.toast(`Could not use ${f.fileName} as the overlay: ${errText(e)}`, 'error');
    }
    setBusy(null);
  };
  const remove = async (f: SiteFile) => {
    const ok = await requestConfirm({
      title: 'Delete site file?',
      message: `Delete ${f.fileName} from this design's site files? It will be removed from your account on every device. What was imported stays in the design.`,
      confirmLabel: 'Delete',
      danger: true,
    });
    if (!ok) return;
    try {
      await deleteSiteFile(f);
      store.toast(`Deleted ${f.fileName}`, 'success');
    } catch (e) {
      store.toast(`Could not delete ${f.fileName}: ${errText(e)}`, 'error');
    }
  };

  return (
    <Section id="site-files" title="Site files" summary={files.length ? `${files.length} kept` : undefined}>
      {loading && !files.length && <ListSkeleton rows={2} label="Loading site files" />}
      {error && <div className="tip">Couldn't load site files: {error}</div>}
      {!loading && !error && !files.length && (
        <div className="tip">No site files yet. Plot plans, DXF drawings, survey files and bearings you bring in below are kept here, so you can open, download or reuse the originals.</div>
      )}
      <div className="capture-data-list saved-docs-list">
        {files.map((f) => (
          <div
            key={f.id}
            role="button"
            tabIndex={0}
            className="capture-data-item saved-doc-item interactive-row"
            onClick={() => void open(f)}
            onKeyDown={(e) => {
              if (e.key === 'Enter' || e.key === ' ') {
                e.preventDefault();
                void open(f);
              }
            }}
          >
            <div className="saved-doc-icon"><KindIcon kind={f.kind} /></div>
            <div className="capture-data-info">
              <div className="capture-data-title" title={f.fileName}>{f.fileName}</div>
              <div className="muted tabular-nums">
                {siteFileLabel(f.kind)} · {fileDate(f.createdAt)} · {formatBytes(f.bytes)}
                {f.kind === 'plot-plan' && overlaySource === f.fileName ? ' · current overlay' : ''}
              </div>
              {f.summary && <div className="muted">{f.summary}</div>}
              <div className="capture-data-actions" onClick={(e) => e.stopPropagation()}>
                <Button small icon={<ExternalLink size={13} />} onClick={() => void open(f)}>Open</Button>
                <Button small icon={<Download size={13} />} disabled={busy === f.id} onClick={() => void download(f)}>
                  {busy === f.id ? 'Working…' : 'Download'}
                </Button>
                {canUseAsOverlay(f) && (
                  <Button small icon={<Layers size={13} />} disabled={!!busy} onClick={() => void useAsOverlay(f)}>Use as overlay</Button>
                )}
                <IconButton label="Delete site file" onClick={() => void remove(f)}><Trash2 size={13} /></IconButton>
              </div>
            </div>
            <ChevronRight size={15} className="ll-row-chevron" style={{ alignSelf: 'center' }} aria-hidden="true" />
          </div>
        ))}
      </div>
    </Section>
  );
}
