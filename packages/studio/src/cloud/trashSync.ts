// The account's copy of the Trash, so a project or client deleted on one device can be restored on another.
// One document per trashed item at users/{uid}/trash/{kind}.{itemId} (see firestore.rules):
//   { schemaVersion: 1, kind: 'project', itemId, name, detail, trashedAt, version, chunks }
//     the project's newest design stays at users/{uid}/projects/{itemId}/chunks/{version}_{i} until it's emptied
//   { schemaVersion: 1, kind: 'client', itemId, name, detail, trashedAt, rec }   rec is the client record
// The item itself is deleted the usual way (a tombstone), so every app and older version removes its copy.
import { collection, deleteDoc, doc, onSnapshot, setDoc } from 'firebase/firestore';
import { db } from './firebase';
import type { CloudTrashRecord, TrashCloud } from '../app/trash';
import { isSafeTrashKey, parseCloudTrash, trashDocument, trashKey } from '../app/trashModel';

export { parseCloudTrash };

export function createTrashCloud(uid: string): TrashCloud {
  const col = collection(db, 'users', uid, 'trash');
  return {
    uid,
    async put(r) {
      await setDoc(doc(col, trashKey(r.kind, r.itemId)), trashDocument(r));
    },
    async remove(key) {
      if (!isSafeTrashKey(key)) return;
      await deleteDoc(doc(col, key));
    },
    subscribe(onChange) {
      return onSnapshot(
        col,
        { includeMetadataChanges: true },
        (snap) => {
          const records: CloudTrashRecord[] = [];
          for (const d of snap.docs) {
            const r = parseCloudTrash(d.id, d.data());
            if (r) records.push(r);
          }
          onChange(records, !snap.metadata.fromCache && !snap.metadata.hasPendingWrites);
        },
        () => undefined,
      );
    },
  };
}
