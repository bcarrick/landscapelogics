import { HttpsError } from 'firebase-functions/v2/https';
import { FieldValue, getFirestore } from 'firebase-admin/firestore';

export interface Limit {
  name: string;
  windowSeconds: number;
  max: number;
}

interface Window {
  start: number;
  count: number;
}

/** Applies the limits to one stored set of windows. Pure, so it can be unit tested. */
export function applyLimits(
  stored: Record<string, Window>,
  limits: Limit[],
  now: number,
): { windows: Record<string, Window> } | { blocked: Limit; retryAfterSeconds: number } {
  const windows: Record<string, Window> = {};
  for (const limit of limits) {
    const current = stored[limit.name];
    const expired = !current || now - current.start >= limit.windowSeconds * 1000;
    const start = expired ? now : current.start;
    const count = expired ? 0 : current.count;
    if (count >= limit.max) {
      const retryAfterSeconds = Math.max(1, Math.ceil((start + limit.windowSeconds * 1000 - now) / 1000));
      return { blocked: limit, retryAfterSeconds };
    }
    windows[limit.name] = { start, count: count + 1 };
  }
  return { windows };
}

/**
 * Fixed-window counters in rateLimits/{bucket}_{key}. Only the Admin SDK touches them; firestore.rules denies
 * every client. Throws resource-exhausted with retryAfterSeconds when a limit is reached.
 */
export async function takeQuota(key: string, bucket: string, limits: Limit[]): Promise<void> {
  const db = getFirestore();
  const ref = db.collection('rateLimits').doc(`${bucket}_${key}`);
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const stored = (snap.data()?.windows ?? {}) as Record<string, Window>;
    const result = applyLimits(stored, limits, Date.now());
    if ('blocked' in result) {
      const { blocked, retryAfterSeconds } = result;
      throw new HttpsError(
        'resource-exhausted',
        `Landscape Logics' ${blocked.name} limit for this is reached (429 RESOURCE_EXHAUSTED). Please retry in ${retryAfterSeconds}s.`,
        { retryAfterSeconds, limit: blocked.name },
      );
    }
    tx.set(ref, { windows: result.windows, updatedAt: FieldValue.serverTimestamp() }, { merge: true });
  });
}

/** takeQuota without the error: true when the request fits every limit (and is counted), false when one is reached. */
export async function tryQuota(key: string, bucket: string, limits: Limit[]): Promise<boolean> {
  try {
    await takeQuota(key, bucket, limits);
    return true;
  } catch (error) {
    if (error instanceof HttpsError && error.code === 'resource-exhausted') return false;
    throw error;
  }
}
