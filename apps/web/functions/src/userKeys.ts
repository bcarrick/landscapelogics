// Per-user Google Maps keys. Each person on the access list has their own Maps Platform key, kept only on the server
// in Secret Manager (secret user-maps-key-<16 hex of the SHA-256 of their lowercase email>). mapsKey resolves the
// signed-in person's key on every call (after requireMember), so usage and quota are tied to one Google account and
// one key can be rotated or revoked without touching anyone else. Keys are never logged; clients only ever see
// whether a key is set and its last four characters (except mapsKey, which hands the key itself to its owner for
// one capture, as before).
import { createHash } from 'node:crypto';
import { HttpsError } from 'firebase-functions/v2/https';

/** Machine-readable reason in HttpsError details ({ code }) so every app can send people to Settings. */
export const API_KEY_MISSING = 'api-key-missing';
/** The person has no Secret Manager slot and the functions may not create one (see README, Per-user Maps keys). */
export const API_KEY_SLOT_MISSING = 'api-key-slot-missing';

/** A Google API key: AIza and 35 more URL-safe characters. */
export const KEY_PATTERN = /^AIza[0-9A-Za-z_-]{35}$/;

/** The Secret Manager secret ID that holds this person's key. Hashing keeps emails out of resource names. */
export function userKeySecretId(email: string): string {
  return 'user-maps-key-' + createHash('sha256').update(email.trim().toLowerCase()).digest('hex').slice(0, 16);
}

export function lastFour(key: string): string {
  return key.slice(-4);
}

export function missingKeyError(): HttpsError {
  return new HttpsError('failed-precondition', 'Set up your API key in Settings first.', { code: API_KEY_MISSING });
}

/** Where keys live. The real one is Secret Manager (secretStore.ts); tests use a Map. */
export interface KeyStore {
  /** The current key, or null when there is no secret or no enabled version. */
  read(secretId: string): Promise<string | null>;
  /** Stores a new current key (older versions are disabled). */
  write(secretId: string, key: string): Promise<void>;
  /** Disables every version. Returns false when there was nothing to clear. */
  clear(secretId: string): Promise<boolean>;
}

export interface KeyStatus {
  set: boolean;
  last4: string | null;
}

export interface Resolved {
  key: string;
  source: 'user' | 'shared';
}

interface Cached {
  key: string | null;
  at: number;
}

/**
 * Resolves, sets and clears per-user keys with a short in-memory cache (per function instance). A found key is
 * cached for ttlMs, a missing one for missingTtlMs, so a newly provisioned key shows up within seconds.
 */
export class UserKeys {
  private cache = new Map<string, Cached>();
  private ttlMs: number;
  private missingTtlMs: number;
  private now: () => number;

  constructor(
    private store: KeyStore,
    opts: { ttlMs?: number; missingTtlMs?: number; now?: () => number } = {},
  ) {
    this.ttlMs = opts.ttlMs ?? 5 * 60_000;
    this.missingTtlMs = opts.missingTtlMs ?? 30_000;
    this.now = opts.now ?? Date.now;
  }

  private async current(email: string): Promise<string | null> {
    const id = userKeySecretId(email);
    const hit = this.cache.get(id);
    const now = this.now();
    if (hit && now - hit.at < (hit.key ? this.ttlMs : this.missingTtlMs)) return hit.key;
    const raw = await this.store.read(id);
    const key = raw && raw.trim() ? raw.trim() : null;
    this.cache.set(id, { key, at: now });
    return key;
  }

  /**
   * The signed-in person's key. With no key, uses sharedFallback when one is given (the owner fallback flag),
   * otherwise throws failed-precondition with details.code = api-key-missing.
   */
  async resolve(email: string, sharedFallback?: () => string | null | undefined): Promise<Resolved> {
    const key = await this.current(email);
    if (key) return { key, source: 'user' };
    const shared = sharedFallback?.();
    if (shared) return { key: shared, source: 'shared' };
    throw missingKeyError();
  }

  async status(email: string): Promise<KeyStatus> {
    const key = await this.current(email);
    return key ? { set: true, last4: lastFour(key) } : { set: false, last4: null };
  }

  async set(email: string, input: unknown): Promise<KeyStatus> {
    const key = typeof input === 'string' ? input.trim() : '';
    if (!KEY_PATTERN.test(key)) {
      throw new HttpsError('invalid-argument', 'That doesn’t look like a Google API key (it starts with AIza and is 39 characters).');
    }
    const id = userKeySecretId(email);
    await this.store.write(id, key);
    this.cache.set(id, { key, at: this.now() });
    return { set: true, last4: lastFour(key) };
  }

  async clear(email: string): Promise<KeyStatus> {
    const id = userKeySecretId(email);
    await this.store.clear(id);
    this.cache.set(id, { key: null, at: this.now() });
    return { set: false, last4: null };
  }
}
