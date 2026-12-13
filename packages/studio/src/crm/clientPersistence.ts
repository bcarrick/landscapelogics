import { promisifyRequest, type UseStore } from 'idb-keyval';
import type { ClientRecord } from './types';

export type ClientStore = UseStore;
export type ClientStorageGuard = () => boolean;

type ClientMutation =
  | { action: 'keep' }
  | { action: 'put'; record: ClientRecord }
  | { action: 'delete' };

async function mutateClientLocal(
  id: string,
  database: ClientStore,
  mutation: (existing: ClientRecord | undefined) => ClientMutation,
  guard?: ClientStorageGuard,
): Promise<boolean> {
  if (guard && !guard()) return false;
  return database('readwrite', (objectStore) => new Promise<boolean>((resolve, reject) => {
    const request = objectStore.get(id);
    request.onsuccess = () => {
      try {
        if (guard && !guard()) {
          resolve(promisifyRequest(objectStore.transaction).then(() => false));
          return;
        }
        const next = mutation(request.result as ClientRecord | undefined);
        if (next.action === 'put') objectStore.put(next.record, id);
        else if (next.action === 'delete') objectStore.delete(id);
        resolve(promisifyRequest(objectStore.transaction).then(() => next.action !== 'keep'));
      } catch (error) {
        reject(error);
      }
    };
    request.onerror = () => reject(request.error);
  }));
}

/** Atomically apply a downloaded client without replacing a local record that is at least as new. */
export function putClientLocal(
  client: ClientRecord,
  database: ClientStore,
  guard?: ClientStorageGuard,
): Promise<boolean> {
  return mutateClientLocal(client.id, database, (existing) => (
    existing && existing.modified >= client.modified
      ? { action: 'keep' }
      : { action: 'put', record: client }
  ), guard);
}

/** Atomically apply a tombstone without deleting a local edit newer than the tombstone. */
export function removeClientLocal(
  id: string,
  database: ClientStore,
  deletedAt?: number,
  guard?: ClientStorageGuard,
): Promise<boolean> {
  return mutateClientLocal(id, database, (existing) => (
    existing && (deletedAt === undefined || existing.modified <= deletedAt)
      ? { action: 'delete' }
      : { action: 'keep' }
  ), guard);
}
