// Container for the Leads inbox (LeadsView.tsx): loads photo URLs, and runs Accept (save the client with the
// request as its requirements, then mark the lead accepted), Not a lead, Move to New and Delete.
import { useEffect, useRef, useState } from 'react';
import { store } from '../app/store';
import type { ClientRecord } from '../crm/types';
import { saveClient } from '../crm/clients';
import { decideLead, leadPhotoUrl, removeLead, type LeadsState } from '../cloud/leads';
import { clientFromLead, type Lead, type LeadStatus } from '../cloud/leadModel';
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
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [photoUrls, setPhotoUrls] = useState<Record<string, string>>({});
  const requested = useRef(new Set<string>());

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

  const onAccept = (lead: Lead, match: ClientRecord | null) => void run(lead, async () => {
    const client = await saveClient(clientFromLead(lead, match));
    await decideLead(uid!, lead.id, 'accepted', client.id);
    onRefresh();
    store.toast(match ? `Added the request to ${client.name}` : `Added ${client.name} to your clients`, 'success', { label: 'Open Clients', run: onOpenClients });
  });

  const onDecide = (lead: Lead, status: LeadStatus) => void run(lead, async () => {
    await decideLead(uid!, lead.id, status);
    if (status === 'rejected') store.toast('Set aside as not a lead. It’s removed after 30 days.', 'info', { label: 'Undo', run: () => void decideLead(uid!, lead.id, 'new') });
  });

  const onDelete = (lead: Lead) => void run(lead, async () => {
    await removeLead(uid!, lead);
    store.toast('Lead deleted. The email is still in your inbox.', 'info');
  });

  return (
    <LeadsView
      state={state}
      clients={clients}
      query={query}
      busy={busy}
      errors={errors}
      photoUrls={photoUrls}
      onAccept={onAccept}
      onDecide={onDecide}
      onDelete={onDelete}
      onOpenClients={onOpenClients}
    />
  );
}
