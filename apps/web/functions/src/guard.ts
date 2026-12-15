import { createHash } from 'node:crypto';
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

/**
 * Our own replay tracking. App Check's `alreadyConsumed` (from consumeAppCheckToken) is sometimes missing on a
 * reused limited-use token, so the token is also recorded once in appCheckTokens/{id}: an atomic create that fails
 * with ALREADY_EXISTS (gRPC 6) when the same token comes back. Records carry expireAt so a Firestore TTL policy can
 * delete them after the token expires. firestore.rules closes appCheckTokens to every client.
 * Returns true when the token was already used. If Firestore fails for another reason, logs it and returns false,
 * leaving App Check's own result in charge.
 */
async function seenBefore(req: CallableRequest<unknown>, fn: string): Promise<boolean> {
  const app = req.app!;
  const jti = typeof app.token?.jti === 'string' && app.token.jti ? app.token.jti : undefined;
  const raw = req.rawRequest.header('X-Firebase-AppCheck');
  // Limited-use tokens carry a jti; fall back to a hash of the raw token. Hash either way so the ID is a safe doc ID.
  const id = createHash('sha256').update(jti ? 'jti:' + jti : 'raw:' + (raw ?? JSON.stringify(app.token))).digest('hex');
  const exp = typeof app.token?.exp === 'number' ? app.token.exp * 1000 : Date.now() + 3_600_000;
  try {
    await getFirestore().doc(`appCheckTokens/${id}`).create({
      fn,
      at: FieldValue.serverTimestamp(),
      expireAt: Timestamp.fromMillis(exp),
    });
    return false;
  } catch (error) {
    const code = (error as { code?: unknown }).code;
    if (code === 6 || code === 'already-exists') return true;
    logger.error('App Check replay tracking failed', { fn, error: String((error as Error)?.message ?? error).slice(0, 500) });
    return false;
  }
}

export interface Member {
  uid: string;
  email: string;
}

/** Signed in with a verified Google email that is on the Landscape Logics access list, and (when enforced) App Check. */
export async function requireMember(req: CallableRequest<unknown>, fn: string): Promise<Member> {
  const appCheck = !req.app
    ? 'missing'
    : req.app.alreadyConsumed || (await seenBefore(req, fn))
      ? 'replayed'
      : 'valid';
  if (appCheck !== 'valid') {
    // Monitoring mode logs these; enforcement turns them away.
    logger.warn('App Check token not valid', { fn, appCheck, uid: req.auth?.uid ?? null });
    if (ENFORCE_APP_CHECK.value()) {
      throw new HttpsError('unauthenticated', 'This copy of the app could not be verified (App Check).');
    }
  }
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
