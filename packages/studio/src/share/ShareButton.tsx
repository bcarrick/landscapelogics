// The "Share with homeowner" button on a client's page: opens ShareDialog, and shows a badge when the homeowner
// has sent feedback since the dialog was last opened. Web and Windows only (edition.ShareButton).
import { useEffect, useState } from 'react';
import { Link2 } from 'lucide-react';
import type { ProjectMeta } from '../app/persistence';
import type { ClientRecord } from '../crm/types';
import { currentUser } from '../cloud/auth';
import { findShareForClient, listFeedback } from './shareCloud';
import { ShareDialog } from './ShareDialog';
import { useFeature } from '../app/featureState';

const seenKey = (clientId: string) => `groundwork.share.seen.${clientId}`;

export function ShareButton({ client, options, onRefresh }: { client: ClientRecord; options: ProjectMeta[]; onRefresh: () => void }) {
  const [open, setOpen] = useState(false);
  const [unseen, setUnseen] = useState(0);
  const uid = currentUser()?.uid;
  // Part of Settings → Features → Estimates & proposals.
  const on = useFeature('estimates');

  useEffect(() => {
    let live = true;
    setUnseen(0);
    if (!uid || open || !on) return;
    void (async () => {
      try {
        const s = await findShareForClient(uid, client.id);
        if (!s || !live) return;
        const seen = Number(localStorage.getItem(seenKey(client.id)) || 0);
        const fb = await listFeedback(s.id);
        if (live) setUnseen(fb.filter((f) => f.createdAt > seen).length);
      } catch {
        /* offline or no access: no badge */
      }
    })();
    return () => {
      live = false;
    };
  }, [uid, client.id, open, on]);

  if (!uid || !on) return null;
  return (
    <>
      <button
        className="btn btn-sm"
        title="Send the homeowner a link to compare the designs, choose an option and leave comments"
        onClick={() => {
          localStorage.setItem(seenKey(client.id), String(Date.now()));
          setOpen(true);
        }}
      >
        <Link2 size={12} /> Share with homeowner
        {unseen > 0 && <span className="share-badge">{unseen} new</span>}
      </button>
      {open && <ShareDialog client={client} options={options} onClose={() => setOpen(false)} onRefresh={onRefresh} />}
    </>
  );
}
