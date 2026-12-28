// The account's saved Property Captures for the open property: the Site tab's Capture data section, its viewer
// (images by phase, context.md and the AI prompt, every file) with Download all as ZIP, and the one-line saving
// status the capture window shows. Saving and reading are in cloud/captureArchive.ts.
import { useEffect, useMemo, useState } from 'react';
import { createPortal } from 'react-dom';
import { Camera, Check, ChevronRight, Copy, Download, ExternalLink, FileText, Images, Trash2, X } from 'lucide-react';
import { store, useStore } from '../app/store';
import { useAuth } from '../cloud/auth';
import {
  captureFileUrl,
  deleteCapture,
  downloadCaptureZip,
  loadCaptureManifest,
  loadCaptureText,
  useCaptureUploads,
  linkCaptureToProject,
  usePropertyCaptures,
  type CaptureUploadJob,
} from '../cloud/captureArchive';
import { formatBytes, groupImages, isImagePath, type CaptureManifest, type CaptureRecord, type ManifestFile } from '../cloud/captureArchiveModel';
import { BUILD_PROMPT_FILE, CAPTURE_PROMPT_FILE } from '../gis/captureReport';
import { Button, Dialog, ListSkeleton, Section, StatusBadge, requestConfirm } from './kit';

function jobLine(job: CaptureUploadJob): string {
  const { done, failed, total, bytesDone, bytesTotal } = job.progress;
  if (job.state === 'uploading') return `Saving to your account… ${done + failed} of ${total} files (${formatBytes(bytesDone)} of ${formatBytes(bytesTotal)})`;
  if (job.state === 'complete') return `Saved to your account (${total} files). It's under Site → Capture data on this property.`;
  if (job.state === 'partial') return `Saved to your account, but ${failed} of ${total} files didn't upload.`;
  return `Could not save to your account: ${job.error ?? 'unknown error'}. Download the ZIP to keep it.`;
}

function ProgressBar({ value }: { value: number }) {
  return (
    <div className="capture-data-bar" role="progressbar" aria-valuemin={0} aria-valuemax={100} aria-valuenow={Math.round(value * 100)}>
      <span style={{ width: `${Math.min(100, Math.max(0, value * 100))}%` }} />
    </div>
  );
}

/** The capture window's line about saving a finished capture to the account. */
export function CaptureSaveStatus({ captureId }: { captureId: string }) {
  const job = useCaptureUploads().find((j) => j.captureId === captureId);
  if (!job) return null;
  const { done, failed, total } = job.progress;
  return (
    <div className={'capture-data-status ' + job.state} role="status" aria-live="polite">
      <div>{jobLine(job)}</div>
      {job.state === 'uploading' && <ProgressBar value={(done + failed) / Math.max(1, total)} />}
    </div>
  );
}

function captureDate(ms: number): string {
  return new Date(ms).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' });
}

function CoverThumb({ record }: { record: CaptureRecord }) {
  const [src, setSrc] = useState<string | null>(null);
  useEffect(() => {
    let live = true;
    setSrc(null);
    if (record.coverFile && record.status !== 'uploading') {
      void captureFileUrl(record, record.coverFile).then((u) => live && setSrc(u)).catch(() => {});
    }
    return () => { live = false; };
  }, [record.id, record.coverFile, record.status]);
  return (
    <div className="capture-data-cover">
      {src ? <img src={src} alt="" loading="lazy" /> : <Camera size={18} />}
    </div>
  );
}

/** Site tab: the property's saved captures, with View and Download ZIP. */
export function CaptureDataSection() {
  const signedIn = useAuth().status === 'signed-in';
  const projectId = useStore((s) => s.project.id);
  const address = useStore((s) => s.project.info.address);
  const { captures, loading, error } = usePropertyCaptures(signedIn ? projectId : undefined, signedIn ? address : undefined);
  const jobs = useCaptureUploads();
  useEffect(() => {
    if (!signedIn || !projectId) return;
    for (const record of captures) {
      if (!record.propertyIds.includes(projectId)) void linkCaptureToProject(record, projectId).catch(() => undefined);
    }
  }, [signedIn, projectId, captures]);
  const [viewing, setViewing] = useState<CaptureRecord | null>(null);
  const [zipping, setZipping] = useState<{ id: string; done: number; total: number } | null>(null);

  if (!signedIn) return null;

  const downloadZip = async (record: CaptureRecord) => {
    if (zipping) return;
    setZipping({ id: record.id, done: 0, total: record.uploadedCount || record.fileCount });
    try {
      await downloadCaptureZip(record, (done, total) => setZipping({ id: record.id, done, total }));
      store.toast('Downloaded the capture as a ZIP', 'success');
    } catch (e) {
      store.toast('Capture download: ' + (e instanceof Error ? e.message : String(e)), 'error');
    }
    setZipping(null);
  };

  return (
    <Section id="site-captures" title="Capture data" summary={captures.length ? `${captures.length} saved` : undefined}>
      {loading && !captures.length && <ListSkeleton rows={2} label="Loading saved captures" />}
      {error && <div className="tip">Couldn't load saved captures: {error}</div>}
      {!loading && !error && !captures.length && (
        <div className="tip">No saved captures for this property yet. Run Capture below and its photos, context.md and the AI prompt are saved here automatically.</div>
      )}
      <div className="capture-data-list">
        {captures.map((record) => {
          const job = jobs.find((j) => j.captureId === record.id && j.state === 'uploading');
          const z = zipping?.id === record.id ? zipping : null;
          const canOpen = !(record.status === 'uploading' && !!job);
          return (
            <div
              key={record.id}
              role="button"
              tabIndex={canOpen ? 0 : -1}
              className="capture-data-item interactive-row"
              onClick={() => canOpen && setViewing(record)}
              onKeyDown={(e) => {
                if ((e.key === 'Enter' || e.key === ' ') && canOpen) {
                  e.preventDefault();
                  setViewing(record);
                }
              }}
            >
              <CoverThumb record={record} />
              <div className="capture-data-info">
                <div className="capture-data-title" title={record.address}>{record.address || 'Property capture'}</div>
                <div className="muted tabular-nums">
                  {captureDate(record.createdAt)} · {record.uploadedCount || record.fileCount} files · {formatBytes(record.totalBytes)}
                </div>
                {record.status === 'partial' && <StatusBadge tone="warn">Some files missing</StatusBadge>}
                {job ? (
                  <>
                    <div className="muted">{jobLine(job)}</div>
                    <ProgressBar value={(job.progress.done + job.progress.failed) / Math.max(1, job.progress.total)} />
                  </>
                ) : record.status === 'uploading' ? (
                  <div className="muted">Still saving (or the upload stopped before it finished).</div>
                ) : null}
                {z && <ProgressBar value={z.done / Math.max(1, z.total)} />}
                <div className="capture-data-actions" onClick={(e) => e.stopPropagation()}>
                  <Button small icon={<Images size={13} />} disabled={!canOpen} onClick={() => setViewing(record)}>
                    View
                  </Button>
                  <Button small icon={<Download size={13} />} disabled={!!zipping || !canOpen} onClick={() => void downloadZip(record)}>
                    {z ? `Zipping ${z.done}/${z.total}` : 'Download ZIP'}
                  </Button>
                </div>
              </div>
              <ChevronRight size={15} className="ll-row-chevron" style={{ alignSelf: 'center' }} aria-hidden="true" />
            </div>
          );
        })}
      </div>
      {viewing && createPortal(
        <CaptureViewer
          record={captures.find((c) => c.id === viewing.id) ?? viewing}
          onClose={() => setViewing(null)}
          onDownload={(r) => void downloadZip(r)}
          zipping={zipping?.id === viewing.id ? zipping : null}
        />,
        document.body,
      )}
    </Section>
  );
}

function CaptureViewer({
  record,
  onClose,
  onDownload,
  zipping,
}: {
  record: CaptureRecord;
  onClose: () => void;
  onDownload: (r: CaptureRecord) => void;
  zipping: { done: number; total: number } | null;
}) {
  const [manifest, setManifest] = useState<CaptureManifest | null>(null);
  const [error, setError] = useState('');
  const [urls, setUrls] = useState<Record<string, string>>({});
  const [context, setContext] = useState<string | null>(null);
  const [contextError, setContextError] = useState(false);
  const [copied, setCopied] = useState<string | null>(null);
  const [deleting, setDeleting] = useState(false);

  useEffect(() => {
    let live = true;
    setManifest(null);
    setError('');
    setUrls({});
    setContext(null);
    setContextError(false);
    void loadCaptureManifest(record).then(async (m) => {
      if (!live) return;
      setManifest(m);
      const contextFile = m.files.find((f) => f.path === 'context.md');
      if (contextFile) {
        void loadCaptureText(record, contextFile.storageName)
          .then((t) => { if (live) setContext(t); })
          .catch(() => { if (live) { setContext(''); setContextError(true); } });
      } else {
        setContext('');
      }
      // Links for every file, a few at a time.
      const queue = [...m.files];
      const worker = async () => {
        while (queue.length && live) {
          const f = queue.shift()!;
          const url = await captureFileUrl(record, f.storageName).catch(() => '');
          if (live && url) setUrls((u) => ({ ...u, [f.storageName]: url }));
        }
      };
      await Promise.all([worker(), worker(), worker(), worker()]);
    }).catch((e) => live && setError(e instanceof Error ? e.message : String(e)));
    return () => { live = false; };
  }, [record.id]);

  const groups = useMemo(() => (manifest ? groupImages(manifest.files) : []), [manifest]);
  const otherFiles = manifest?.files.filter((f) => !isImagePath(f.path)) ?? [];
  const contextFile = manifest?.files.find((f) => f.path === 'context.md');

  const copyText = async (which: string, text: () => Promise<string>) => {
    try {
      await navigator.clipboard.writeText(await text());
      setCopied(which);
      setTimeout(() => setCopied(null), 2000);
      store.toast(`Copied ${which} to the clipboard`, 'success');
    } catch (e) {
      store.toast('Could not copy: ' + (e instanceof Error ? e.message : String(e)), 'info');
    }
  };
  const fileText = (path: string) => async () => {
    const f = manifest?.files.find((x) => x.path === path);
    if (!f) throw new Error(`${path} isn't in this capture`);
    return loadCaptureText(record, f.storageName);
  };

  const remove = async () => {
    const ok = await requestConfirm({
      title: 'Delete saved capture?',
      message: `Delete this saved capture of ${record.address || 'the property'}? Its ${record.fileCount} files will be removed from your account.`,
      confirmLabel: 'Delete capture',
      danger: true,
    });
    if (!ok) return;
    setDeleting(true);
    try {
      await deleteCapture(record);
      store.toast('Deleted the saved capture', 'success');
      onClose();
    } catch (e) {
      store.toast('Could not delete the capture: ' + (e instanceof Error ? e.message : String(e)), 'error');
      setDeleting(false);
    }
  };

  return (
    <Dialog
      title={`Capture data · ${record.address || 'Property'} · ${captureDate(record.createdAt)}`}
      icon={<Images size={16} />}
      wide
      className="capture-data-viewer"
      onClose={onClose}
      foot={
        <>
          <Button variant="danger" icon={<Trash2 size={14} />} disabled={deleting} onClick={() => void remove()}>
            {deleting ? 'Deleting…' : 'Delete'}
          </Button>
          <span className="grow" />
          <Button icon={<Download size={14} />} disabled={!manifest || !!zipping} onClick={() => onDownload(record)}>
            {zipping ? `Zipping ${zipping.done}/${zipping.total}` : 'Download all (ZIP)'}
          </Button>
          <Button variant="primary" onClick={onClose}>Done</Button>
        </>
      }
    >
      {error && <div className="tip">{error}</div>}
      {!manifest && !error && <div className="tip">Loading the capture…</div>}
      {manifest && (
        <>
          <div className="capture-data-context">
            <div className="capture-data-heading">
              <FileText size={14} /> <span className="grow">context.md (the AI prompt)</span>
            </div>
            <pre>
              {context === null
                ? 'Loading…'
                : context
                  ? context
                  : contextError
                    ? 'Could not preview context.md inline (open it directly below).'
                    : 'This capture has no context.md.'}
            </pre>
            <div className="capture-data-actions">
              {contextError && contextFile && urls[contextFile.storageName] && (
                <a className="ll-btn ll-btn-sm" href={urls[contextFile.storageName]} target="_blank" rel="noopener noreferrer">
                  <ExternalLink size={13} /> Open context.md
                </a>
              )}
              <Button small icon={copied === 'context.md' ? <Check size={13} /> : <Copy size={13} />} disabled={!context} onClick={() => void copyText('context.md', async () => context ?? '')}>
                Copy context.md
              </Button>
              {manifest.files.some((f) => f.path === CAPTURE_PROMPT_FILE) ? (
                <Button small icon={copied === 'the AI prompt' ? <Check size={13} /> : <Copy size={13} />} onClick={() => void copyText('the AI prompt', fileText(CAPTURE_PROMPT_FILE))}>
                  Copy AI prompt
                </Button>
              ) : manifest.files.some((f) => f.path === BUILD_PROMPT_FILE) ? (
                <Button small icon={copied === 'the AI prompt' ? <Check size={13} /> : <Copy size={13} />} onClick={() => void copyText('the AI prompt', fileText(BUILD_PROMPT_FILE))}>
                  Copy AI prompt
                </Button>
              ) : null}
            </div>
          </div>

          {groups.map((g) => (
            <div key={g.label} className="capture-data-group">
              <div className="capture-data-heading">{g.label} <span className="muted">({g.files.length})</span></div>
              <div className="capture-data-grid">
                {g.files.map((f) => (
                  <a key={f.storageName} href={urls[f.storageName]} target="_blank" rel="noopener noreferrer" title={`${f.path} · open full size`}
                    className="capture-data-thumb" onClick={(e) => !urls[f.storageName] && e.preventDefault()}>
                    {urls[f.storageName] ? <img src={urls[f.storageName]} alt={f.path} loading="lazy" /> : <span className="muted">…</span>}
                    <span className="capture-data-name">{f.path.split('/').pop()}</span>
                  </a>
                ))}
              </div>
            </div>
          ))}

          {otherFiles.length > 0 && (
            <div className="capture-data-group">
              <div className="capture-data-heading">Other files <span className="muted">({otherFiles.length})</span></div>
              <ul className="capture-data-files">
                {otherFiles.map((f) => (
                  <li key={f.storageName}>
                    {urls[f.storageName] ? (
                      <a href={urls[f.storageName]} target="_blank" rel="noopener noreferrer">{f.path} <ExternalLink size={11} /></a>
                    ) : f.path}
                    <span className="muted"> · {formatBytes(f.size)}</span>
                  </li>
                ))}
              </ul>
            </div>
          )}
        </>
      )}
    </Dialog>
  );
}
