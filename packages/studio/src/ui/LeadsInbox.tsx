// Container for the Leads inbox (LeadsView.tsx): loads photo and quick-look URLs, and runs Accept (save the client
// with the request as its requirements, then mark the lead accepted), Not a lead, Move to New, Delete, Draft again,
// Draft a reply, and Capture property (phase 3: the captured design becomes the lead's, app/captureHandoff.ts).
import { useCallback, useEffect, useRef, useState } from 'react';
import { store } from '../app/store';
import { useFeature } from '../app/featureState';
import type { ClientRecord } from '../crm/types';
import { saveClient } from '../crm/clients';
import { decideLead, leadFileUrl, leadPhotoUrl, markLeadRead, removeLead, type LeadsState } from '../cloud/leads';
import { draftLeadReply, redraftLead } from '../cloud/functions';
import { clientFromLead, leadAddress, type Lead, type LeadStatus } from '../cloud/leadModel';
import { leadHandoff } from '../app/captureHandoff';
import { LeadsView } from './LeadsView';

export interface LeadsInboxProps {
  uid: string | null;
  state: LeadsState;
  clients: ClientRecord[];
  query: string;
  /** Reload the client list after an accept. */
  onRefresh: () => void;
  onOpenClients: () => void;
}

const message = (e: unknown) => (e instanceof Error ? e.message : String(e));
export function LeadsInbox({ uid, state, clients, query, onRefresh, onOpenClients }: LeadsInboxProps) {
  const [busy, setBusy] = useState<Record<string, boolean>>({});
  const [working, setWorking] = useState<Record<string, string>>({});
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [photoUrls, setPhotoUrls] = useState<Record<string, string>>({});
  const [fileUrls, setFileUrls] = useState<Record<string, string>>({});
  const requested = useRef(new Set<string>());
  const captureOn = useFeature('propertyCapture');

  useEffect(() => {
    if (!uid || state.status !== 'ready' || state.offline) return;
    for (const lead of state.items) {
      lead.photos.forEach((_, i) => {
        const key = `${lead.id}:${i}`;
        if (requested.current.has(key)) return;
        requested.current.add(key);
        void leadPhotoUrl(uid, lead, i)
          .then((url) => url && setPhotoUrls((m) => ({ ...m, [key]: url })))
          .catch(() => requested.current.delete(key));
      });
      for (const path of [lead.draft?.look.aerialPath, lead.draft?.look.streetPath]) {
        if (!path || requested.current.has(path)) continue;
        requested.current.add(path);
        void leadFileUrl(uid, lead, path)
          .then((url) => url && setFileUrls((m) => ({ ...m, [path]: url })))
          .catch(() => requested.current.delete(path));
      }
    }
  }, [uid, state]);

  const run = async (lead: Lead, job: () => Promise<void>) => {
    if (!uid) return;
    setBusy((b) => ({ ...b, [lead.id]: true }));
    setErrors(({ [lead.id]: _, ...rest }) => rest);
    try {
      await job();
    } catch (e) {
      setErrors((m) => ({ ...m, [lead.id]: message(e) }));
    } finally {
      setBusy(({ [lead.id]: _, ...rest }) => rest);
    }
  };

  /** Longer jobs on the server (drafting): the lead stays usable while they run. */
  const work = async (lead: Lead, what: string, job: () => Promise<void>) => {
    if (!uid) return;
    setWorking((w) => ({ ...w, [lead.id]: what }));
    setErrors(({ [lead.id]: _, ...rest }) => rest);
    try {
      await job();
    } catch (e) {
      setErrors((m) => ({ ...m, [lead.id]: message(e) }));
    } finally {
      setWorking(({ [lead.id]: _, ...rest }) => rest);
    }
  };

  const capture = (lead: Lead, client: Pick<ClientRecord, 'id' | 'name'>) => {
    store.set({ dialog: { kind: 'property-capture', data: { handoff: leadHandoff(lead, client) } } });
  };

  const onAccept = (lead: Lead, match: ClientRecord | null) => void run(lead, async () => {
    const client = await saveClient(clientFromLead(lead, match));
    await decideLead(uid!, lead.id, 'accepted', client.id);
    onRefresh();
    const added = match ? `Added the request to ${client.name}` : `Added ${client.name} to your clients`;
    // With an address, accepting goes straight on to the property: Property capture opens on it, looks it up and
    // starts when the lookup finds one property. The captured design becomes the lead's design (captureHandoff).
    if (captureOn && leadAddress(lead).address) {
      store.toast(`${added}. Looking up the property…`, 'success');
      capture(lead, client);
    } else {
      store.toast(added, 'success', { label: 'Open Clients', run: onOpenClients });
    }
  });

  const onCapture = (lead: Lead) => {
    const client = clients.find((c) => c.id === lead.clientId);
    capture(lead, client ?? { id: lead.clientId, name: lead.name || lead.email });
  };

  const onDecide = (lead: Lead, status: LeadStatus) => void run(lead, async () => {
    await decideLead(uid!, lead.id, status);
    if (status === 'rejected') store.toast('Set aside as not a lead. It’s removed after 30 days.', 'info', { label: 'Undo', run: () => void decideLead(uid!, lead.id, 'new') });
  });

  const onDelete = (lead: Lead) => void run(lead, async () => {
    await removeLead(uid!, lead);
    store.toast('Lead deleted. The email is still in your inbox.', 'info');
  });

  const onRedraft = (lead: Lead, style: 'ideas' | 'sizes') => void work(lead, 'redraft', () => redraftLead(lead.id, style));
  const onDraftReply = (lead: Lead) => void work(lead, 'reply', async () => {
    await draftLeadReply(lead.id);
  });
  const seen = useRef(new Set<string>());
  const onSeen = useCallback((lead: Lead) => {
    if (!uid || seen.current.has(lead.id)) return;
    seen.current.add(lead.id);
    void markLeadRead(uid, lead.id).catch(() => seen.current.delete(lead.id));
  }, [uid]);

  const onCopy = (text: string) => {
    void navigator.clipboard?.writeText(text).then(() => store.toast('Reply copied', 'success'), () => store.toast('Couldn’t copy. Select the text and copy it instead.', 'error'));
  };

  return (
    <LeadsView
      state={state}
      clients={clients}
      query={query}
      busy={busy}
      errors={errors}
      photoUrls={photoUrls}
      fileUrls={fileUrls}
      working={working}
      captureOn={captureOn}
      onAccept={onAccept}
      onDecide={onDecide}
      onDelete={onDelete}
      onOpenClients={onOpenClients}
      onRedraft={onRedraft}
      onDraftReply={onDraftReply}
      onCapture={onCapture}
      onCopy={onCopy}
      onSeen={state.status === 'ready' && !state.offline ? onSeen : undefined}
    />
  );
}
