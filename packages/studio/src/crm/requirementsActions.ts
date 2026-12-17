// Saving the client's requirements from the open design (the CRM panel and the Design with AI dialog).
import { store } from '../app/store';
import { defaultProjectCrm, type ClientRecord } from './types';
import { getClient, saveClient } from './clients';
import { cleanRequirements } from './requirements';

/**
 * Save requirements on the open design and, when it has a saved client, on that client (shared by all of the
 * client's designs and synced). Returns the client as saved, or null when the design has no saved client.
 */
export async function saveOpenProjectRequirements(text: string): Promise<ClientRecord | null> {
  const value = cleanRequirements(text);
  const before = store.get().project;
  if ((before.crm?.requirements ?? '') !== value) {
    store.update(
      (d) => {
        if (!d.crm) d.crm = defaultProjectCrm(d.id);
        d.crm.requirements = value;
      },
      { history: false },
    );
  }
  const clientId = before.crm?.clientId;
  if (!clientId) return null;
  const client = await getClient(clientId);
  if (!client) return null;
  if ((client.requirements ?? '') === value) return client;
  return saveClient({ ...client, requirements: value });
}
