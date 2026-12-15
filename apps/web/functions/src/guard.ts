import { createHash, randomUUID } from 'node:crypto';
import { HttpsError, type CallableRequest } from 'firebase-functions/v2/https';
import { logger } from 'firebase-functions/v2';
import { defineBoolean } from 'firebase-functions/params';
import { FieldValue, Timestamp, getFirestore } from 'firebase-admin/firestore';

/**
 * App Check rollout switch. Leave it false while watching the "appCheck" field in the logs (monitoring mode), then
 * set ENFORCE_APP_CHECK=true in apps/web/functions/.env and redeploy to reject calls without a valid, unused token.
 */
export const ENFORCE_APP_CHECK = defineBoolean('ENFORCE_APP_CHECK', {
  default: false,
  description: 'Reject calls without a valid, unused Firebase App Check token.',
});

// The same people firestore.rules lets in: the owner, plus anyone with a document at access/{lowercase email}.
export const OWNER_EMAIL = 'armstrongpropertycareco@gmail.com';

/** What our own replay tracking found for an App Check token. */
export type Tracking = 'fresh' | 'replayed' | 'tracking-failed';

/** The slice of Firestore the replay tracking uses, so tests can pass a fake. */
export interface TokenStore {
  doc(path: string): {
    create(data: Record<string, unknown>): Promise<unknown>;
    get(): Promise<{ exists: boolean; get(field: string): unknown }>;
  };
}

/** The slice of the functions logger the guard uses. */
export interface GuardLogger {
  warn(message: string, data: Record<string, unknown>): void;
  error(message: string, data: Record<string, unknown>): void;
}

function alreadyExists(error: unknown): boolean {
  const code = (error as { code?: unknown })?.code;
  return code === 6 || code === 'already-exists';
}

function errorText(error: unknown): string {
  return String((error as Error)?.message ?? error).slice(0, 500);
}

/**
 * Our own replay tracking. App Check's `alreadyConsumed` (from consumeAppCheckToken) is sometimes missing on a
 * reused limited-use token, so the token is also recorded once in appCheckTokens/{id}: an atomic create that fails
 * with ALREADY_EXISTS (gRPC 6) when the same token comes back. Records carry expireAt so a Firestore TTL policy can
 * delete them after the token expires. firestore.rules closes appCheckTokens to every client.
 *
 * Fails closed: any other Firestore error is retried once after a short backoff, and if that fails too the result is
 * 'tracking-failed' (requireMember refuses it under enforcement). Each attempt writes a random per-request nonce. If
 * the first create timed out but actually committed, the retry sees ALREADY_EXISTS for our own write; reading the
 * record back and comparing nonces tells that apart from a real replay (same nonce: our write, so 'fresh'; another
 * nonce: someone else used the token first, so 'replayed'; record unreadable: 'tracking-failed').
 * The token, its jti and the raw header are never logged; only the hashed record ID is stored.
 */
export async function trackToken(
  db: TokenStore,
  id: string,
  record: Record<string, unknown>,
  opts: { fn: string; log: GuardLogger; backoffMs?: number; nonce?: string },
): Promise<Tracking> {
  const nonce = opts.nonce ?? randomUUID();
  const ref = db.doc(`appCheckTokens/${id}`);
  try {
    await ref.create({ ...record, nonce });
    return 'fresh';
  } catch (error) {
    if (alreadyExists(error)) return 'replayed';
    opts.log.warn('App Check replay tracking failed; retrying', { fn: opts.fn, error: errorText(error) });
  }
  await new Promise((resolve) => setTimeout(resolve, opts.backoffMs ?? 150));
  try {
    await ref.create({ ...record, nonce });
    return 'fresh';
  } catch (error) {
    if (!alreadyExists(error)) {
      opts.log.error('App Check replay tracking failed', { fn: opts.fn, error: errorText(error) });
      return 'tracking-failed';
    }
  }
  // ALREADY_EXISTS on the retry: our first attempt may have committed after all. Check whose record it is.
  try {
    const snap = await ref.get();
    return snap.exists && snap.get('nonce') === nonce ? 'fresh' : 'replayed';
  } catch (error) {
    opts.log.error('App Check replay tracking failed', { fn: opts.fn, error: errorText(error) });
    return 'tracking-failed';
  }
}

function seenBefore(req: CallableRequest<unknown>, fn: string, db: TokenStore, log: GuardLogger): Promise<Tracking> {
  const app = req.app!;
  const jti = typeof app.token?.jti === 'string' && app.token.jti ? app.token.jti : undefined;
  const raw = req.rawRequest.header('X-Firebase-AppCheck');
  // Limited-use tokens carry a jti; fall back to a hash of the raw token. Hash either way so the ID is a safe doc ID.
  const id = createHash('sha256').update(jti ? 'jti:' + jti : 'raw:' + (raw ?? JSON.stringify(app.token))).digest('hex');
  const exp = typeof app.token?.exp === 'number' ? app.token.exp * 1000 : Date.now() + 3_600_000;
  return trackToken(db, id, { fn, at: FieldValue.serverTimestamp(), expireAt: Timestamp.fromMillis(exp) }, { fn, log });
}

/** HttpsError details.code when replay tracking couldn't be checked under enforcement. */
export const APP_CHECK_TRACKING_UNAVAILABLE = 'APP_CHECK_TRACKING_UNAVAILABLE';

/**
 * The App Check part of requireMember. Monitoring mode (enforce false) logs problems and lets the call through;
 * enforcement refuses a missing or replayed token (unauthenticated) and a token whose replay check couldn't be done
 * (unavailable, details.code APP_CHECK_TRACKING_UNAVAILABLE), so a Firestore outage can't reopen replays.
 */
export async function checkAppCheck(
  req: CallableRequest<unknown>,
  fn: string,
  deps: { db: TokenStore; enforce: boolean; log: GuardLogger },
): Promise<void> {
  const appCheck = !req.app
    ? 'missing'
    : req.app.alreadyConsumed
      ? 'replayed'
      : await seenBefore(req, fn, deps.db, deps.log);
  if (appCheck === 'fresh') return;
  if (appCheck === 'tracking-failed') {
    deps.log.warn('App Check token not verified', { fn, appCheck, uid: req.auth?.uid ?? null });
    if (deps.enforce) {
      throw new HttpsError('unavailable', 'Could not verify this request right now. Please try again.', {
        code: APP_CHECK_TRACKING_UNAVAILABLE,
      });
    }
    return;
  }
  // Monitoring mode logs these; enforcement turns them away.
  deps.log.warn('App Check token not valid', { fn, appCheck, uid: req.auth?.uid ?? null });
  if (deps.enforce) {
    throw new HttpsError('unauthenticated', 'This copy of the app could not be verified (App Check).');
  }
}

export interface Member {
  uid: string;
  email: string;
}

/** Signed in with a verified Google email that is on the Landscape Logics access list, and (when enforced) App Check. */
export async function requireMember(req: CallableRequest<unknown>, fn: string): Promise<Member> {
  await checkAppCheck(req, fn, { db: getFirestore(), enforce: ENFORCE_APP_CHECK.value(), log: logger });
  if (!req.auth) {
    throw new HttpsError('unauthenticated', 'Sign in with Google to use this.');
  }
  const token = req.auth.token;
  if (token.email_verified !== true || typeof token.email !== 'string') {
    throw new HttpsError('permission-denied', 'This Google account has no verified email.');
  }
  const email = token.email.toLowerCase();
  if (email !== OWNER_EMAIL) {
    const entry = await getFirestore().doc(`access/${email}`).get();
    if (!entry.exists) {
      throw new HttpsError('permission-denied', 'This Google account is not on the Landscape Logics access list.');
    }
  }
  return { uid: req.auth.uid, email };
}
