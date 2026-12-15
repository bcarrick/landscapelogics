// The account's cloud copy of project media (renders, videos, field photos) in Firebase Storage, so they show on
// every browser and computer the account signs in on. The local IndexedDB copy (app/persistence.ts) stays the fast
// offline one. Files live at users/{uid}/media/{projectId}/{mediaId} (storage.rules), with the item's details in
// the file's custom metadata.
import { deleteObject, getDownloadURL, getMetadata, listAll, ref, uploadBytes } from 'firebase/storage';
import type { MediaCloud, MediaItem, ProjectMediaKind } from '../app/persistence';

const SAFE_ID = /^[A-Za-z0-9._-]{1,200}$/;
const KINDS: ProjectMediaKind[] = ['photo', 'video', 'audio', 'image'];
/** Same cap as storage.rules. */
export const MAX_MEDIA_BYTES = 500 * 1024 * 1024;

export function mediaPath(uid: string, projectId: string, id: string): string {
  if (!SAFE_ID.test(uid) || !SAFE_ID.test(projectId) || !SAFE_ID.test(id)) throw new Error('The media id is not safe.');
  return `users/${uid}/media/${projectId}/${id}`;
}

/** The custom metadata stored with a media file (strings only). */
export function mediaMetadata(item: MediaItem): Record<string, string> {
  const meta: Record<string, string> = { kind: item.kind, name: item.name, created: String(item.created) };
  if (item.width) meta.width = String(item.width);
  if (item.height) meta.height = String(item.height);
  return meta;
}

/** Rebuild a media item from a downloaded file and its metadata; null when the metadata isn't ours. */
export function mediaFromMetadata(
  projectId: string,
  id: string,
  meta: Record<string, string> | undefined,
  blob: Blob,
): MediaItem | null {
  const kind = meta?.kind as ProjectMediaKind | undefined;
  if (!meta || !kind || !KINDS.includes(kind)) return null;
  const created = Number(meta.created);
  const num = (v: string | undefined) => (v && Number.isFinite(Number(v)) && Number(v) > 0 ? Number(v) : undefined);
  return {
    id,
    projectId,
    kind,
    name: (meta.name || id).slice(0, 300),
    created: Number.isFinite(created) && created > 0 ? created : Date.now(),
    blob,
    width: num(meta.width),
    height: num(meta.height),
  };
}

export function createMediaCloud(uid: string): MediaCloud {
  const storage = async () => (await import('./firebase')).storage;
  return {
    async upload(item) {
      if (item.blob.size > MAX_MEDIA_BYTES) return;
      await uploadBytes(ref(await storage(), mediaPath(uid, item.projectId, item.id)), item.blob, {
        contentType: item.blob.type || undefined,
        customMetadata: mediaMetadata(item),
      });
    },
    async list(projectId) {
      if (!SAFE_ID.test(projectId)) return [];
      const res = await listAll(ref(await storage(), `users/${uid}/media/${projectId}`));
      return res.items.map((i) => i.name).filter((n) => SAFE_ID.test(n));
    },
    async download(projectId, id) {
      const file = ref(await storage(), mediaPath(uid, projectId, id));
      const meta = await getMetadata(file);
      if (meta.size > MAX_MEDIA_BYTES) return null;
      const response = await fetch(await getDownloadURL(file));
      if (!response.ok) throw new Error(`Media download failed (${response.status})`);
      const blob = await response.blob();
      return mediaFromMetadata(projectId, id, meta.customMetadata, meta.contentType ? new Blob([blob], { type: meta.contentType }) : blob);
    },
    async remove(projectId, id) {
      await deleteObject(ref(await storage(), mediaPath(uid, projectId, id))).catch((e) => {
        if ((e as { code?: string })?.code !== 'storage/object-not-found') throw e;
      });
    },
    async removeProject(projectId) {
      if (!SAFE_ID.test(projectId)) return;
      const res = await listAll(ref(await storage(), `users/${uid}/media/${projectId}`));
      await Promise.all(res.items.map((i) => deleteObject(i).catch(() => undefined)));
    },
  };
}
