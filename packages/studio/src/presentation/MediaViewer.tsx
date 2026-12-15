// Media viewer: browse, play, download, share and delete project media.
import { useEffect, useMemo, useState } from 'react';
import { X, Download, Trash2, Share2 } from 'lucide-react';
import { listMedia, deleteMedia, downloadBlob, syncMedia, type MediaItem } from '../app/persistence';
import { IconButton } from '../ui/kit';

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
    <div className="modal-back" onPointerDown={(e) => e.target === e.currentTarget && p.onClose()}>
      <div className="modal wide">
        <div className="modal-head">
          <span className="grow">Media viewer ({items.length})</span>
          <button className="icon-btn" onClick={p.onClose} aria-label="Close">
            <X size={16} />
          </button>
        </div>
        <div className="modal-body">
          {items.length === 0 ? (
            <div className="empty">No project media yet. Capture it in the Present stage or import a Field visit.</div>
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
                        if (!confirm('Delete this file from the media viewer?')) return;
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
        </div>
      </div>
    </div>
  );
}
