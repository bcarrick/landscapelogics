// Every PDF made for a design (client proposal, nursery order, crew build sheet, lighting and irrigation sheet,
// construction plans), kept in the account with its quote number: the save that runs after each download, the
// project's Saved documents section, and the list on the client page. Storage and Firestore are in
// cloud/savedDocuments.ts.
import { useState } from 'react';
import { ChevronRight, Download, ExternalLink, FileText, Trash2 } from 'lucide-react';
import { store, useStore } from '../app/store';
import { downloadBlob } from '../app/persistence';
import { useAuth } from '../cloud/auth';
import { deleteSavedDocument, loadSavedDocument, saveDocumentToAccount, savedDocumentUrl, useSavedDocuments } from '../cloud/savedDocuments';
import { keepVersion } from '../cloud/versions';
import { formatBytes } from '../cloud/captureArchiveModel';
import { savedDocumentTitle, type SavedDocument, type SavedDocumentKind } from '../cloud/savedDocumentsModel';
import type { Project } from '../model/types';
import { fmtMoney } from '../lib/units';
import { Button, EmptyState, IconButton, ListSkeleton, Section, requestConfirm } from '../ui/kit';

/** A made PDF: what the generators hand back after downloading it. */
export interface MadePdf {
  blob: Blob;
  fileName: string;
}

/**
 * Saves a PDF that was just downloaded to the account, in the background, and says so. Signed out (or in Field's
 * Studio) it does nothing: the download is the only copy, as before.
 */
export function keepPdfInAccount(project: Project, kind: SavedDocumentKind, pdf: MadePdf | null | undefined, total?: number): void {
  if (!pdf) return;
  // The design as the client saw it goes in Version history, so it can be opened or restored later.
  if (kind === 'proposal') keepVersion(project, 'proposal');
  void saveDocumentToAccount({ project, kind, blob: pdf.blob, fileName: pdf.fileName, total })
    .then((saved) => {
      if (saved) store.toast(`Kept ${saved.quoteNumber ? saved.quoteNumber + ' ' : 'the PDF '}in your account, under Saved documents on this design and the client's page`, 'success');
    })
    .catch((e: unknown) => {
      store.toast('The PDF downloaded, but it could not be saved to your account: ' + (e instanceof Error ? e.message : String(e)), 'error');
    });
}

function docDate(ms: number): string {
  return new Date(ms).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' });
}

/** The rows of saved documents with Open, Download and Delete. */
export function SavedDocumentsList({ documents, showProject }: { documents: SavedDocument[]; showProject?: boolean }) {
  const [busy, setBusy] = useState<string | null>(null);

  const open = async (d: SavedDocument) => {
    try {
      window.open(await savedDocumentUrl(d), '_blank', 'noopener');
    } catch (e) {
      store.toast('Could not open the PDF: ' + (e instanceof Error ? e.message : String(e)), 'error');
    }
  };
  const download = async (d: SavedDocument) => {
    if (busy) return;
    setBusy(d.id);
    try {
      downloadBlob(await loadSavedDocument(d), d.fileName);
    } catch (e) {
      store.toast('Could not download the PDF: ' + (e instanceof Error ? e.message : String(e)), 'error');
    }
    setBusy(null);
  };
  const remove = async (d: SavedDocument) => {
    const ok = await requestConfirm({
      title: 'Delete saved PDF?',
      message: `Delete the saved ${savedDocumentTitle(d)} from ${docDate(d.createdAt)}? It will be removed from your account on every device.`,
      confirmLabel: 'Delete',
      danger: true,
    });
    if (!ok) return;
    try {
      await deleteSavedDocument(d);
      store.toast('Deleted the saved PDF', 'success');
    } catch (e) {
      store.toast('Could not delete the PDF: ' + (e instanceof Error ? e.message : String(e)), 'error');
    }
  };

  return (
    <div className="capture-data-list saved-docs-list">
      {documents.map((d) => (
        <div
          key={d.id}
          role="button"
          tabIndex={0}
          className="capture-data-item saved-doc-item interactive-row"
          onClick={() => void open(d)}
          onKeyDown={(e) => {
            if (e.key === 'Enter' || e.key === ' ') {
              e.preventDefault();
              void open(d);
            }
          }}
        >
          <div className="saved-doc-icon"><FileText size={18} /></div>
          <div className="capture-data-info">
            <div className="capture-data-title" title={d.fileName}>{savedDocumentTitle(d)}</div>
            <div className="muted tabular-nums">
              {showProject && d.projectName ? `${d.projectName} · ` : ''}
              {docDate(d.createdAt)} · {formatBytes(d.bytes)}
              {d.total > 0 ? ` · ${fmtMoney(d.total)}` : ''}
            </div>
            <div className="capture-data-actions" onClick={(e) => e.stopPropagation()}>
              <Button small icon={<ExternalLink size={13} />} onClick={() => void open(d)}>Open</Button>
              <Button small icon={<Download size={13} />} disabled={busy === d.id} onClick={() => void download(d)}>
                {busy === d.id ? 'Downloading…' : 'Download'}
              </Button>
              <IconButton label="Delete saved PDF" onClick={() => void remove(d)}><Trash2 size={13} /></IconButton>
            </div>
          </div>
          <ChevronRight size={15} className="ll-row-chevron" style={{ alignSelf: 'center' }} aria-hidden="true" />
        </div>
      ))}
    </div>
  );
}

/** The project's CRM panel: every PDF made for this design. */
export function SavedDocumentsSection() {
  const signedIn = useAuth().status === 'signed-in';
  const projectId = useStore((s) => s.project.id);
  const { documents, loading, error } = useSavedDocuments(signedIn ? [projectId] : []);
  if (!signedIn) return null;
  return (
    <Section id="crm-saved-documents" title="Saved documents" summary={documents.length ? `${documents.length} saved` : undefined}>
      {loading && !documents.length && <ListSkeleton rows={2} label="Looking for saved PDFs" />}
      {error && <EmptyState icon={<FileText size={16} />} title="Couldn't load saved PDFs" text={error} tone="error" />}
      {!loading && !error && !documents.length && (
        <div className="tip">No saved PDFs yet. Each proposal PDF, nursery order, crew sheet and plan set you make for this design is kept here with its quote number.</div>
      )}
      <SavedDocumentsList documents={documents} />
    </Section>
  );
}

/** The client page: every PDF made for the client's designs. */
export function ClientSavedDocuments({ clientId, projectIds }: { clientId: string; projectIds: string[] }) {
  const signedIn = useAuth().status === 'signed-in';
  const { documents, loading, error } = useSavedDocuments(signedIn ? projectIds : [], signedIn ? clientId : undefined);
  if (!signedIn) return null;
  return (
    <>
      <div className="home-section-label" style={{ marginTop: 14 }}>
        <FileText size={12} /> Saved proposals &amp; PDFs ({documents.length})
      </div>
      {loading && !documents.length && <ListSkeleton rows={2} label="Looking for saved PDFs" />}
      {error && <EmptyState icon={<FileText size={16} />} title="Couldn't load saved PDFs" text={error} tone="error" />}
      {!loading && !error && !documents.length && (
        <EmptyState
          icon={<FileText size={16} />}
          title="No saved PDFs yet"
          text="Proposal PDFs and crew sheets made from this client's designs are kept here automatically."
        />
      )}
      <SavedDocumentsList documents={documents} showProject />
    </>
  );
}
