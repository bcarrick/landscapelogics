// The Firebase emulators' REST APIs, as an administrator ("Bearer owner" skips security rules). Emulator only:
// these hosts are the local emulators, never landscape-logics itself.
export const PROJECT_ID = 'landscape-logics';
export const BUCKET = 'landscape-logics.firebasestorage.app';
const host = process.env.EMULATOR_HOST_FOR_TESTS ?? '127.0.0.1';
const FIRESTORE = `http://${host}:8080/v1/projects/${PROJECT_ID}/databases/(default)/documents`;
const STORAGE = `http://${host}:9199/v0/b/${BUCKET}/o`;
const ADMIN = { Authorization: 'Bearer owner' };

export interface Doc {
  path: string; // users/{uid}/projects/{id}
  id: string;
  data: Record<string, unknown>;
}

function decode(value: any): unknown {
  if (value == null) return null;
  if ('stringValue' in value) return value.stringValue;
  if ('integerValue' in value) return Number(value.integerValue);
  if ('doubleValue' in value) return value.doubleValue;
  if ('booleanValue' in value) return value.booleanValue;
  if ('timestampValue' in value) return value.timestampValue;
  if ('nullValue' in value) return null;
  if ('mapValue' in value) return decodeFields(value.mapValue.fields ?? {});
  if ('arrayValue' in value) return (value.arrayValue.values ?? []).map(decode);
  return value;
}

function decodeFields(fields: Record<string, any>): Record<string, unknown> {
  return Object.fromEntries(Object.entries(fields).map(([k, v]) => [k, decode(v)]));
}

/** Every document in a collection group (for example all users' projects). */
export async function collectionGroup(collectionId: string): Promise<Doc[]> {
  const res = await fetch(`${FIRESTORE}:runQuery`, {
    method: 'POST',
    headers: { ...ADMIN, 'Content-Type': 'application/json' },
    body: JSON.stringify({ structuredQuery: { from: [{ collectionId, allDescendants: true }] } }),
  });
  if (!res.ok) throw new Error(`Firestore query ${collectionId}: ${res.status} ${await res.text()}`);
  const rows = (await res.json()) as any[];
  return rows
    .filter((r) => r.document)
    .map((r) => {
      const path = String(r.document.name).split('/documents/')[1];
      return { path, id: path.split('/').pop()!, data: decodeFields(r.document.fields ?? {}) };
    });
}

/** Polls until `find` returns something, or fails after `timeoutMs`. */
export async function waitFor<T>(what: string, find: () => Promise<T | undefined>, timeoutMs = 90_000): Promise<T> {
  const end = Date.now() + timeoutMs;
  let last: unknown;
  while (Date.now() < end) {
    try {
      const found = await find();
      if (found !== undefined) return found;
    } catch (e) {
      last = e;
    }
    await new Promise((r) => setTimeout(r, 1500));
  }
  throw new Error(`Timed out waiting for ${what}${last ? `: ${last}` : ''}`);
}

/** One Storage object's bytes. */
export async function download(path: string): Promise<Uint8Array> {
  const res = await fetch(`${STORAGE}/${encodeURIComponent(path)}?alt=media`, { headers: ADMIN });
  if (!res.ok) throw new Error(`Storage ${path}: ${res.status} ${await res.text()}`);
  return new Uint8Array(await res.arrayBuffer());
}
