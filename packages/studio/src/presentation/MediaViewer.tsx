// Media viewer: browse, play, download, share and delete project media.
import { useEffect, useMemo, useState } from 'react';
import { Download, Trash2, Share2, Images } from 'lucide-react';
import { listMedia, deleteMedia, downloadBlob, syncMedia, type MediaItem } from '../app/persistence';
import { Button, Dialog, EmptyState, IconButton, requestConfirm } from '../ui/kit';

export function MediaViewer(p: { onClose: () => void }) {
  const [items, setItems] = useState<MediaItem[]>([]);
  const refresh = () => listMedia().then(setItems);
  useEffect(() => {
    let open = true;
    // Show what's on this device at once, then add what the account has from other devices.
    void refresh().then(() => syncMedia()).then((changed) => {
      if (changed && open) void refresh();
    });
    return () => {
      open = false;
    };
  }, []);
  const urls = useMemo(() => new Map(items.map((m) => [m.id, URL.createObjectURL(m.blob)])), [items]);
  useEffect(() => () => urls.forEach((u) => URL.revokeObjectURL(u)), [urls]);
  return (
    <Dialog
      title={`Media viewer (${items.length})`}
      icon={<Images size={15} color="var(--accent-bright)" />}
      wide
      onClose={p.onClose}
      foot={<Button variant="primary" onClick={p.onClose}>Done</Button>}
    >
      {items.length === 0 ? (
        <EmptyState
          icon={<Images size={20} />}
          title="No project media yet"
          text="Capture photos, 360° panoramas, or videos in Present, or import a Field visit."
        />
      ) : (
        <div className="media-grid">
          {items.map((m) => (
            <div key={m.id} className="media-card">
              {m.kind === 'photo' || m.kind === 'image' ? (
                <img src={urls.get(m.id)} alt={m.name} />
              ) : m.kind === 'audio' ? (
                <div className="media-audio">
                  <audio src={urls.get(m.id)} controls preload="metadata" aria-label={m.name} />
                </div>
              ) : (
                <video src={urls.get(m.id)} controls preload="metadata" aria-label={m.name} />
              )}
              <div className="meta">
                <span className="grow" title={m.name}>
                  {m.width ? `${m.width}×${m.height} · ` : ''}
                  {m.name.split('/').pop()} · {' '}
                  {new Date(m.created).toLocaleDateString()}
                </span>
                <IconButton label="Download" onClick={() => downloadBlob(m.blob, m.name)}>
                  <Download size={14} />
                </IconButton>
                {'share' in navigator && (
                  <IconButton
                    label="Share"
                    onClick={() => {
                      const f = new File([m.blob], m.name, { type: m.blob.type });
                      (navigator as any).share({ files: [f], title: m.name }).catch(() => undefined);
                    }}
                  >
                    <Share2 size={14} />
                  </IconButton>
                )}
                <IconButton
                  label="Delete"
                  onClick={async () => {
                    const ok = await requestConfirm({
                      title: 'Delete media file?',
                      message: `Delete "${m.name.split('/').pop()}" from the media viewer?`,
                      confirmLabel: 'Delete',
                      danger: true,
                    });
                    if (!ok) return;
                    await deleteMedia(m.id);
                    refresh();
                  }}
                >
                  <Trash2 size={14} />
                </IconButton>
              </div>
            </div>
          ))}
        </div>
      )}
    </Dialog>
  );
}
