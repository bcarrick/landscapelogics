// Landscape Logics' Google API access, tied to the user's Google sign-in. Runs in landscape-logics, which
// must be on Blaze. Every function checks: a valid Firebase App Check token (logged in monitoring mode, required
// once ENFORCE_APP_CHECK is true), a Firebase sign-in with a verified email on the access list, and per-user limits.
//
//   summarizeNotes  Landscape Logics Field's AI note summary (Android and iOS). The prompt lives here.
//   designGenerate  The web Studio's design assistant (plan and build requests, structured JSON).
//   mapsKey         The signed-in person's own Google Maps key (userKeys.ts) for capture or the browser property map,
//                   kept only in memory by the apps.
//   apiKeyStatus, setApiKey, clearApiKey
//                   Settings → Google Maps key: whether the person's key is set (last 4 characters only), replace it,
//                   or clear it. Keys live in Secret Manager and are never logged or returned by these.
//   feedbackEmail   Firestore trigger: emails the designer when a homeowner leaves feedback on a proposal link
//                   (feedbackEmail.ts). Sends nothing until EMAIL_API_KEY is set up; see the README.
//
// Gemini runs on Vertex AI with this function's service account, so no Gemini key exists anywhere.
import { initializeApp } from 'firebase-admin/app';
import { logger, setGlobalOptions } from 'firebase-functions/v2';
import { HttpsError, onCall } from 'firebase-functions/v2/https';
import { onDocumentCreated } from 'firebase-functions/v2/firestore';
import { getAuth } from 'firebase-admin/auth';
import { FieldValue, getFirestore } from 'firebase-admin/firestore';
import { defineSecret, defineString, projectID } from 'firebase-functions/params';
import { GoogleGenAI, ThinkingLevel } from '@google/genai';
import { defineBoolean } from 'firebase-functions/params';
import { ENFORCE_APP_CHECK, OWNER_EMAIL, requireMember } from './guard.js';
import { KEY_PATTERN, UserKeys } from './userKeys.js';
import { SecretManagerKeyStore } from './secretStore.js';
import { takeQuota, tryQuota } from './rateLimit.js';
import { SUMMARY_INSTRUCTIONS, SUMMARY_MAX_BYTES, SUMMARY_MODEL, THINKING_MODELS } from './model.js';
import { validateDesignRequest } from './validate.js';
import { parseMapsKeyPurpose } from './mapsKey.js';
import {
  OWNER_EMAIL_LIMITS,
  SHARE_EMAIL_LIMITS,
  buildFeedbackEmail,
  createSender,
  feedbackEmailOn,
  parseFeedback,
  parseProvider,
} from './feedbackEmail.js';

initializeApp();

setGlobalOptions({
  region: 'us-central1',
  serviceAccount: 'landscape-logics-functions@landscape-logics.iam.gserviceaccount.com',
});

/** Vertex AI location for Gemini. 'global' serves the newest models; change it if a model isn't offered there. */
const GEMINI_LOCATION = defineString('GEMINI_LOCATION', { default: 'global' });
/** Capture-only Maps Platform key: Street View Static, Maps Static and Map Tiles. */
const MAPS_API_KEY = defineSecret('MAPS_API_KEY');
/** Browser-only Maps Platform key: Maps JavaScript with the Studio hosting referrers configured in setup.sh. */
const MAPS_BROWSER_API_KEY = defineSecret('MAPS_BROWSER_API_KEY');
/**
 * Off (the default): everyone, the owner included, uses their own key, and someone without one is asked to set it
 * up. On: the owner (OWNER_EMAIL) falls back to the shared keys above while they have no key of their own.
 */
const OWNER_SHARED_MAPS_KEY_FALLBACK = defineBoolean('OWNER_SHARED_MAPS_KEY_FALLBACK', {
  default: false,
  description: 'Let the owner use the shared Maps keys when they have no per-user key.',
});

const userKeys = new UserKeys(new SecretManagerKeyStore(() => projectID.value()));

const guarded = { enforceAppCheck: ENFORCE_APP_CHECK, consumeAppCheckToken: true } as const;

let genai: GoogleGenAI | null = null;
function gemini(): GoogleGenAI {
  genai ??= new GoogleGenAI({ vertexai: true, project: projectID.value(), location: GEMINI_LOCATION.value() });
  return genai;
}

/** Gemini's own error text is passed on, so the apps can tell a rate limit, a timeout and a missing model apart. */
function geminiError(fn: string, uid: string, error: unknown): HttpsError {
  if (error instanceof HttpsError) return error;
  const raw = (error as Error)?.message ?? String(error);
  const status = Number((error as { status?: number })?.status);
  logger.error(`${fn} failed`, { uid, status, error: raw.slice(0, 2000) });
  const message = raw.slice(0, 1500);
  if (status === 429 || /RESOURCE_EXHAUSTED|\b429\b/.test(raw)) return new HttpsError('resource-exhausted', message);
  if (status === 504 || /DEADLINE_EXCEEDED|Deadline expired/.test(raw)) return new HttpsError('deadline-exceeded', message);
  if (status === 404 || /NOT_FOUND/.test(raw)) return new HttpsError('not-found', message);
  if (status === 400 || /INVALID_ARGUMENT/.test(raw)) return new HttpsError('invalid-argument', message);
  return new HttpsError('unavailable', message || 'Gemini is not responding right now. Try again in a minute.');
}

export const summarizeNotes = onCall(
  { ...guarded, timeoutSeconds: 120, memory: '512MiB', maxInstances: 5, concurrency: 20 },
  async (req) => {
    const member = await requireMember(req, 'summarizeNotes');
    const data = (req.data ?? {}) as { text?: unknown };
    const text = typeof data.text === 'string' ? data.text.trim() : '';
    if (!text) throw new HttpsError('invalid-argument', 'Nothing to summarize.');
    const bytes = Buffer.byteLength(text, 'utf8');
    if (bytes > SUMMARY_MAX_BYTES) throw new HttpsError('invalid-argument', 'This context is too long to summarize together.');

    await takeQuota(member.uid, 'summary', [
      { name: 'per minute', windowSeconds: 60, max: 6 },
      { name: 'per day', windowSeconds: 86_400, max: 100 },
    ]);
    await takeQuota('all', 'summary', [{ name: 'team per day', windowSeconds: 86_400, max: 1_000 }]);

    try {
      const response = await gemini().models.generateContent({
        model: SUMMARY_MODEL,
        contents: text,
        config: { systemInstruction: SUMMARY_INSTRUCTIONS, temperature: 0.2, maxOutputTokens: 2_048 },
      });
      const summary = response.text?.trim() ?? '';
      // Sizes only: client notes never go to the logs.
      logger.info('summarizeNotes', { uid: member.uid, inputBytes: bytes, outputChars: summary.length });
      if (!summary) throw new HttpsError('internal', 'Gemini returned no summary for this context.');
      return { summary, model: SUMMARY_MODEL };
    } catch (error) {
      throw geminiError('summarizeNotes', member.uid, error);
    }
  },
);

export const designGenerate = onCall(
  { ...guarded, timeoutSeconds: 300, memory: '1GiB', maxInstances: 5, concurrency: 10 },
  async (req) => {
    const member = await requireMember(req, 'designGenerate');
    const r = validateDesignRequest(req.data);

    // A proposal is about 3 requests per option, so these leave room for a full afternoon of design work.
    await takeQuota(member.uid, 'design', [
      { name: 'per minute', windowSeconds: 60, max: 15 },
      { name: 'per day', windowSeconds: 86_400, max: 300 },
    ]);
    await takeQuota('all', 'design', [{ name: 'team per day', windowSeconds: 86_400, max: 2_000 }]);

    try {
      const response = await gemini().models.generateContent({
        model: r.model,
        contents: r.contents,
        config: {
          systemInstruction: r.systemInstruction,
          responseMimeType: 'application/json',
          responseSchema: r.responseSchema,
          maxOutputTokens: 32_768,
          ...(r.thinking && THINKING_MODELS.includes(r.model) ? { thinkingConfig: { thinkingLevel: ThinkingLevel.LOW } } : {}),
        },
      });
      const text = response.text ?? '';
      logger.info('designGenerate', { uid: member.uid, model: r.model, turns: r.contents.length, outputChars: text.length });
      if (!text) throw new HttpsError('internal', 'Gemini returned an empty answer.');
      return { text, model: r.model };
    } catch (error) {
      throw geminiError('designGenerate', member.uid, error);
    }
  },
);

export const mapsKey = onCall(
  { ...guarded, secrets: [MAPS_API_KEY, MAPS_BROWSER_API_KEY], timeoutSeconds: 10, maxInstances: 3 },
  async (req) => {
    const member = await requireMember(req, 'mapsKey');
    const purpose = parseMapsKeyPurpose(req.data ?? {});
    if (!purpose) throw new HttpsError('invalid-argument', 'Unknown Maps key purpose.');
    // Checked before the quota, so someone without a key isn't charged a request for the refusal.
    const fallback = OWNER_SHARED_MAPS_KEY_FALLBACK.value() && member.email === OWNER_EMAIL
      ? () => (purpose === 'browser' ? MAPS_BROWSER_API_KEY.value() : MAPS_API_KEY.value())
      : undefined;
    const { key, source } = await userKeys.resolve(member.email, fallback);
    await takeQuota(member.uid, 'maps', [
      { name: 'per hour', windowSeconds: 3_600, max: 10 },
      { name: 'per day', windowSeconds: 86_400, max: 30 },
    ]);
    await takeQuota('all', 'maps', [{ name: 'team per day', windowSeconds: 86_400, max: 300 }]);
    logger.info('mapsKey', { uid: member.uid, purpose, source });
    // The apps keep this in memory for one operation and never save it.
    return { key, source };
  },
);

const keySettings = { ...guarded, timeoutSeconds: 20, maxInstances: 2 } as const;

/** Settings: is my Google Maps key set? Only the last 4 characters ever leave the server. */
export const apiKeyStatus = onCall(keySettings, async (req) => {
  const member = await requireMember(req, 'apiKeyStatus');
  await takeQuota(member.uid, 'keySettings', [{ name: 'per hour', windowSeconds: 3_600, max: 60 }]);
  return userKeys.status(member.email);
});

/** Settings: replace my Google Maps key. */
export const setApiKey = onCall(keySettings, async (req) => {
  const member = await requireMember(req, 'setApiKey');
  const data = req.data;
  if (data === null || typeof data !== 'object' || Array.isArray(data) || Object.keys(data).some((k) => k !== 'key')) {
    throw new HttpsError('invalid-argument', 'Send only { key }.');
  }
  const input = (data as { key?: unknown }).key;
  // Validated before the quota and before anything is written.
  if (typeof input !== 'string' || !KEY_PATTERN.test(input.trim())) {
    throw new HttpsError('invalid-argument', 'That doesn’t look like a Google API key (it starts with AIza and is 39 characters).');
  }
  await takeQuota(member.uid, 'keySettings', [{ name: 'per hour', windowSeconds: 3_600, max: 60 }]);
  const status = await userKeys.set(member.email, input);
  logger.info('setApiKey', { uid: member.uid });
  return status;
});

/** Settings: remove my Google Maps key (its Secret Manager versions are disabled, not destroyed). */
export const clearApiKey = onCall(keySettings, async (req) => {
  const member = await requireMember(req, 'clearApiKey');
  await takeQuota(member.uid, 'keySettings', [{ name: 'per hour', windowSeconds: 3_600, max: 60 }]);
  const status = await userKeys.clear(member.email);
  logger.info('clearApiKey', { uid: member.uid });
  return status;
});

// ------------------------------------------------------------------ homeowner feedback email

/** Which email service sends feedback emails: resend, postmark or sendgrid (feedbackEmail.ts). */
const EMAIL_PROVIDER = defineString('EMAIL_PROVIDER', { default: 'resend' });
/** The sender. Its domain (notifications.landscapelogics.com, a subdomain as Resend recommends) must be verified with the provider. */
const EMAIL_FROM = defineString('EMAIL_FROM', { default: 'Landscape Logics <noreply@notifications.landscapelogics.com>' });
/** The web app; the email links to it and to the proposal at {APP_URL}/p/{shareId}. */
const APP_URL = defineString('APP_URL', { default: 'https://app.landscapelogics.com' });
/** Secret Manager secret holding the provider's API key. Read at send time, so the function runs without it. */
const EMAIL_KEY_SECRET = 'EMAIL_API_KEY';

const emailKeys = new SecretManagerKeyStore(() => projectID.value());
let emailKeyCache: { key: string | null; at: number } | null = null;
async function emailKey(): Promise<string | null> {
  const ttl = emailKeyCache?.key ? 5 * 60_000 : 30_000;
  if (emailKeyCache && Date.now() - emailKeyCache.at < ttl) return emailKeyCache.key;
  const key = (await emailKeys.read(EMAIL_KEY_SECRET))?.trim() || null;
  emailKeyCache = { key, at: Date.now() };
  return key;
}

export const feedbackEmail = onDocumentCreated(
  { document: 'shares/{shareId}/feedback/{feedbackId}', timeoutSeconds: 30, maxInstances: 3 },
  async (event) => {
    const { shareId, feedbackId } = event.params;
    const f = parseFeedback(event.data?.data());
    if (!f) return;
    const db = getFirestore();
    const shareSnap = await db.doc(`shares/${shareId}`).get();
    const share = shareSnap.data();
    if (!share || share.revoked === true || typeof share.ownerUid !== 'string') return;
    const ownerUid: string = share.ownerUid;

    const prefs = await db.doc(`users/${ownerUid}/preferences/notifications`).get();
    if (!feedbackEmailOn(prefs.data())) {
      logger.info('feedbackEmail skipped: turned off', { ownerUid, shareId });
      return;
    }

    const provider = parseProvider(EMAIL_PROVIDER.value());
    if (!provider) {
      logger.error('feedbackEmail: EMAIL_PROVIDER must be resend, postmark or sendgrid');
      return;
    }
    let key: string | null;
    try {
      key = await emailKey();
    } catch (error) {
      logger.error('feedbackEmail: could not read the EMAIL_API_KEY secret', { error: String((error as Error)?.message ?? error).slice(0, 300) });
      return;
    }
    if (!key) {
      logger.info('feedbackEmail skipped: email is not set up yet (no EMAIL_API_KEY secret)', { shareId });
      return;
    }

    let to: string | undefined;
    try {
      const user = await getAuth().getUser(ownerUid);
      if (user.emailVerified) to = user.email;
    } catch {
      /* no such user */
    }
    if (!to) {
      logger.warn('feedbackEmail skipped: the link owner has no verified email', { ownerUid, shareId });
      return;
    }

    if (!(await tryQuota(shareId, 'feedbackEmailShare', SHARE_EMAIL_LIMITS)) || !(await tryQuota(ownerUid, 'feedbackEmailOwner', OWNER_EMAIL_LIMITS))) {
      logger.warn('feedbackEmail skipped: email limit reached', { ownerUid, shareId });
      return;
    }

    // Triggers can fire more than once; the first run claims the entry.
    const marker = db.doc(`feedbackEmails/${shareId}_${feedbackId}`);
    try {
      await marker.create({ ownerUid, shareId, feedbackId, status: 'sending', createdAt: FieldValue.serverTimestamp() });
    } catch (error) {
      const code = (error as { code?: unknown })?.code;
      if (code === 6 || code === 'already-exists') return;
      throw error;
    }

    const app = APP_URL.value().replace(/\/+$/, '');
    const options = Array.isArray(share.options)
      ? (share.options as { id?: unknown; label?: unknown }[]).map((o) => ({ id: String(o.id ?? ''), label: String(o.label ?? '') }))
      : [];
    const message = buildFeedbackEmail(
      to,
      { clientName: String(share.clientName ?? ''), title: String(share.title ?? ''), options },
      f,
      { proposal: `${app}/p/${shareId}`, app },
    );
    try {
      await createSender(provider, key, EMAIL_FROM.value()).send(message);
      await marker.update({ status: 'sent', sentAt: FieldValue.serverTimestamp() });
      // No addresses or feedback text in the logs.
      logger.info('feedbackEmail sent', { ownerUid, shareId, kind: f.kind, provider });
    } catch (error) {
      const text = String((error as Error)?.message ?? error).slice(0, 500);
      await marker.update({ status: 'failed', error: text });
      logger.error('feedbackEmail failed', { ownerUid, shareId, provider, error: text });
    }
  },
);
