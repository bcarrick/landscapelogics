// Landscape Logics' Google API access, tied to the user's Google sign-in. Runs in landscape-logics, which
// must be on Blaze. Member-only functions check a valid Firebase App Check token (logged in monitoring mode,
// required once ENFORCE_APP_CHECK is true), a verified-email access-list member, and per-user limits. The public
// submitShareDecision function is the exception: it is authorized by the proposal's unguessable link id and only
// writes one validated decision.
//
//   summarizeNotes  Landscape Logics Field's AI note summary (Android and iOS). The prompt lives here.
//   designGenerate  The web Studio's design assistant (plan and build requests, structured JSON).
//   mapsKey         The signed-in person's own Google Maps key (userKeys.ts) for capture or the browser property map,
//                   kept only in memory by the apps.
//   apiKeyStatus, setApiKey, clearApiKey
//                   Settings → Google Maps key: whether the person's key is set (last 4 characters only), replace it,
//                   or clear it. Keys live in Secret Manager and are never logged or returned by these.
//   submitShareDecision
//                   Atomically saves a homeowner's favorite or approval on the proposal and in feedback history.
//   feedbackEmail   Firestore trigger: emails the designer when a homeowner leaves feedback on a proposal link
//                   (feedbackEmail.ts). Sends nothing until EMAIL_API_KEY is set up; see the README.
//   leadIntake      HTTPS endpoint for a contractor's own website form (an estimate request as JSON, with the
//                   designer's intake key as a Bearer token). Writes users/{uid}/leads/{leadId} (leads.ts).
//   leadRead        Firestore trigger: Gemini reads a new lead's message and photos into fixed fields.
//   leadIntakeKey   Settings → Website leads: make, check or remove the designer's intake key.
//   leadDraft       Firestore trigger: once a lead is read, a quick look at the property (aerial, Street View) and
//                   three concept options with cost ranges from the designer's price list (leadDraft.ts).
//   leadRedraft     The Leads inbox: draft a lead's concepts again (as three ideas, or one plan at three sizes).
//   leadReplyDraft  The Leads inbox: draft a reply to the homeowner for the designer to edit and send themselves.
//   aiLocalConfigStatus, setAiLocalConfig, clearAiLocalConfig
//                   Settings → AI Routing: the designer's own OpenAI-compatible endpoint and its key (aiLocalConfig.ts),
//                   kept in Secret Manager; the apps see the address and the key's last 4 characters only.
//   testAiRouting   Settings → AI Routing: reach the local endpoint, list its models, and time it against Gemini.
//   mcpRelayPair    Assistants → Set Up AI Assistants: make, check or revoke the pairing token for the cloud relay.
//   mcpRelaySignIn  HTTPS: the local MCP connector exchanges its pairing token for a custom Firebase token that
//                   can only read and write that account's relay documents.
//
// Every AI call goes through aiRouter.ts, which runs it on Gemini or on the designer's local endpoint per
// Settings → AI Routing (users/{uid}/preferences/aiRouting), falling back to Gemini when the local one fails.
// Gemini runs on Vertex AI with this function's service account, so no Gemini key exists anywhere.
import { initializeApp } from 'firebase-admin/app';
import { logger, setGlobalOptions } from 'firebase-functions/v2';
import { HttpsError, onCall, onRequest } from 'firebase-functions/v2/https';
import { onDocumentCreated, onDocumentUpdated } from 'firebase-functions/v2/firestore';
import { getAuth } from 'firebase-admin/auth';
import { FieldValue, getFirestore } from 'firebase-admin/firestore';
import { defineSecret, defineString, projectID } from 'firebase-functions/params';
import { GoogleGenAI, Type } from '@google/genai';
import { lookup } from 'node:dns/promises';
import { getStorage } from 'firebase-admin/storage';
import { randomUUID } from 'node:crypto';
import { defineBoolean } from 'firebase-functions/params';
import { ENFORCE_APP_CHECK, OWNER_EMAIL, requireMember } from './guard.js';
import { KEY_PATTERN, UserKeys } from './userKeys.js';
import { SecretManagerKeyStore } from './secretStore.js';
import { takeQuota, tryQuota } from './rateLimit.js';
import { SUMMARY_INSTRUCTIONS, SUMMARY_MAX_BYTES, SUMMARY_MODEL } from './model.js';
import { AiRouter, LocalAiError, callLocal, listLocalModels, type RouteResult } from './aiRouter.js';
import { AI_LOCAL_SLOT_MISSING, AI_LOCAL_SLOT_MISSING_MESSAGE, AiLocalConfigs, assertPublicHost, normalizeBaseUrl } from './aiLocalConfig.js';
import { canConfigureAiRouting, parseAiRouting } from './aiRoutingPrefs.js';
import { validateDesignRequest } from './validate.js';
import { parseMapsKeyPurpose } from './mapsKey.js';
import { canApplyDecision, parseShareDecision, type ShareDecision } from './shareDecision.js';
import { bearerRelayToken, generateRelayToken, hashRelayToken, pairingIdFromHash, relayAuthUid } from './mcpRelay.js';
import {
  OWNER_EMAIL_LIMITS,
  SHARE_EMAIL_LIMITS,
  buildFeedbackEmail,
  createSender,
  feedbackEmailOn,
  parseFeedback,
  parseProvider,
} from './feedbackEmail.js';
import {
  GEMINI_PHOTO_TYPES,
  INTAKE_ALL_LIMITS,
  INTAKE_KEY_LIMITS,
  LEAD_MAX_BODY_BYTES,
  LEAD_READ_ALL_LIMITS,
  LEAD_READ_INSTRUCTIONS,
  LEAD_READ_LIMITS,
  bearerKey,
  generateIntakeKey,
  hashIntakeKey,
  leadReadPrompt,
  parseIntake,
  parseLeadReading,
} from './leads.js';
import {
  LEAD_DRAFT_ALL_LIMITS,
  LEAD_DRAFT_INSTRUCTIONS,
  LEAD_DRAFT_LIMITS,
  LEAD_REPLY_INSTRUCTIONS,
  accountPrices,
  censusGeocodeUrl,
  esriAerialUrl,
  headingTo,
  leadDraftPrompt,
  leadReplyPrompt,
  parseCensusGeocode,
  parseConceptPlan,
  priceListText,
  type PlanStyle,
} from './leadDraft.js';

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

const aiLocal = new AiLocalConfigs(
  new SecretManagerKeyStore(() => projectID.value(), { message: AI_LOCAL_SLOT_MISSING_MESSAGE, code: AI_LOCAL_SLOT_MISSING }),
);

/** Every address the host resolves to, so aiLocalConfig can refuse private ones. */
async function resolveHost(host: string): Promise<string[]> {
  return (await lookup(host, { all: true, verbatim: true })).map((a) => a.address);
}

/** The person's email for a uid (Firestore triggers only know the uid). */
async function emailFor(uid: string): Promise<string | null> {
  try {
    const user = await getAuth().getUser(uid);
    return user.email ? user.email.toLowerCase() : null;
  } catch {
    return null;
  }
}

const aiRouter = new AiRouter({
  loadPrefs: async (uid) => (await getFirestore().doc(`users/${uid}/preferences/aiRouting`).get()).data(),
  loadLocal: async (uid, email) => {
    const who = email ?? (await emailFor(uid));
    return who ? aiLocal.get(who) : null;
  },
  emailFor,
  gemini: (call) => gemini().models.generateContent(call as Parameters<GoogleGenAI['models']['generateContent']>[0]),
  fetch: (...args) => fetch(...args),
  resolve: resolveHost,
  log: (message, data) => logger.info(message, data),
});

/** What every AI answer reports about where it ran. */
function routeInfo(r: RouteResult) {
  return { model: r.model, route: r.route, fallbackUsed: r.fallbackUsed, ...(r.fallbackReason ? { fallbackReason: r.fallbackReason } : {}), latencyMs: r.latencyMs };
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
      const r = await aiRouter.generate({
        uid: member.uid,
        email: member.email,
        feature: 'summarizeNotes',
        systemInstruction: SUMMARY_INSTRUCTIONS,
        contents: text,
        requestedGeminiModel: SUMMARY_MODEL,
        temperature: 0.2,
        maxOutputTokens: 2_048,
      });
      const summary = r.text.trim();
      // Sizes only: client notes never go to the logs.
      logger.info('summarizeNotes', { uid: member.uid, inputBytes: bytes, outputChars: summary.length, route: r.route, model: r.model });
      if (!summary) throw new HttpsError('internal', 'The AI returned no summary for this context.');
      return { summary, ...routeInfo(r) };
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
      const out = await aiRouter.generate({
        uid: member.uid,
        email: member.email,
        feature: 'designGenerate',
        systemInstruction: r.systemInstruction,
        contents: r.contents,
        responseMimeType: 'application/json',
        responseSchema: r.responseSchema,
        requestedGeminiModel: r.model,
        thinking: r.thinking,
        maxOutputTokens: 32_768,
      });
      logger.info('designGenerate', { uid: member.uid, model: out.model, route: out.route, turns: r.contents.length, outputChars: out.text.length });
      if (!out.text) throw new HttpsError('internal', 'The AI returned an empty answer.');
      return { text: out.text, ...routeInfo(out) };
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

// ------------------------------------------------------------------ Settings → AI Routing

function plainObject(data: unknown, allowed: string[]): Record<string, unknown> {
  if (data === null || data === undefined) return {};
  if (typeof data !== 'object' || Array.isArray(data) || Object.keys(data).some((k) => !allowed.includes(k))) {
    throw new HttpsError('invalid-argument', `Send only { ${allowed.join(', ')} }.`);
  }
  return data as Record<string, unknown>;
}

function requireAiRoutingAccount(member: { email: string }) {
  if (!canConfigureAiRouting(member.email)) {
    throw new HttpsError('permission-denied', 'AI routing isn’t available on this account.');
  }
}

/** Settings → AI Routing: is a local endpoint set up? The address, and the key's last 4 characters only. */
export const aiLocalConfigStatus = onCall(keySettings, async (req) => {
  const member = await requireMember(req, 'aiLocalConfigStatus');
  requireAiRoutingAccount(member);
  await takeQuota(member.uid, 'keySettings', [{ name: 'per hour', windowSeconds: 3_600, max: 60 }]);
  return aiLocal.status(member.email);
});

/** Settings → AI Routing: save the local endpoint's address and, when given, its API key ('' removes the key). */
export const setAiLocalConfig = onCall(keySettings, async (req) => {
  const member = await requireMember(req, 'setAiLocalConfig');
  requireAiRoutingAccount(member);
  const data = plainObject(req.data, ['baseUrl', 'apiKey']);
  // Checked before the quota and before anything is written.
  const baseUrl = normalizeBaseUrl(data.baseUrl);
  if (data.apiKey !== undefined && typeof data.apiKey !== 'string') throw new HttpsError('invalid-argument', 'The API key must be text.');
  await takeQuota(member.uid, 'keySettings', [{ name: 'per hour', windowSeconds: 3_600, max: 60 }]);
  await assertPublicHost(baseUrl, resolveHost);
  const status = await aiLocal.set(member.email, { baseUrl, apiKey: data.apiKey });
  // Never the address or the key.
  logger.info('setAiLocalConfig', { uid: member.uid, keySet: status.keySet });
  return status;
});

/** Settings → AI Routing: forget the local endpoint (its Secret Manager versions are disabled, not destroyed). */
export const clearAiLocalConfig = onCall(keySettings, async (req) => {
  const member = await requireMember(req, 'clearAiLocalConfig');
  requireAiRoutingAccount(member);
  await takeQuota(member.uid, 'keySettings', [{ name: 'per hour', windowSeconds: 3_600, max: 60 }]);
  const status = await aiLocal.clear(member.email);
  logger.info('clearAiLocalConfig', { uid: member.uid });
  return status;
});

const PING_SCHEMA = { type: Type.OBJECT, properties: { ok: { type: Type.BOOLEAN } }, required: ['ok'] };
const PING_PROMPT = 'This is a connection test. Reply with exactly this JSON and nothing else: {"ok": true}';

function testError(error: unknown): { reason: string; error: string } {
  if (error instanceof LocalAiError) return { reason: error.reason, error: error.message };
  if (error instanceof HttpsError) return { reason: error.code, error: error.message };
  return { reason: 'error', error: String((error as Error)?.message ?? error).slice(0, 300) };
}

/**
 * Settings → AI Routing → Test & Refresh Models: reaches the local endpoint, lists its models (GET /models), times
 * a tiny JSON answer from it, and (compare, the default) times the same answer from Gemini. Nothing is saved.
 * { model?: string, compare?: boolean }
 */
export const testAiRouting = onCall({ ...guarded, timeoutSeconds: 120, maxInstances: 2 }, async (req) => {
  const member = await requireMember(req, 'testAiRouting');
  requireAiRoutingAccount(member);
  const data = plainObject(req.data, ['model', 'compare']);
  if (data.model !== undefined && (typeof data.model !== 'string' || !/^[A-Za-z0-9][A-Za-z0-9._:/@+-]{0,199}$/.test(data.model))) {
    throw new HttpsError('invalid-argument', 'That model name isn’t allowed.');
  }
  await takeQuota(member.uid, 'aiTest', [
    { name: 'per hour', windowSeconds: 3_600, max: 30 },
    { name: 'per day', windowSeconds: 86_400, max: 200 },
  ]);
  const prefs = parseAiRouting((await getFirestore().doc(`users/${member.uid}/preferences/aiRouting`).get()).data());

  const localTest = async () => {
    const config = await aiLocal.get(member.email);
    if (!config) return { configured: false as const };
    const out: Record<string, unknown> = { configured: true, baseUrl: config.baseUrl };
    try {
      await assertPublicHost(config.baseUrl, resolveHost);
    } catch (error) {
      return { ...out, reachable: false, ...testError(error) };
    }
    let models: string[] = [];
    const listStart = Date.now();
    try {
      models = await listLocalModels(config, fetch);
      Object.assign(out, { reachable: true, models, modelsLatencyMs: Date.now() - listStart });
    } catch (error) {
      Object.assign(out, { reachable: error instanceof LocalAiError && !!error.status, models: [], modelsLatencyMs: Date.now() - listStart, modelsError: testError(error).error, reason: testError(error).reason });
    }
    const model = (data.model as string | undefined) ?? (models.includes(prefs.features.designGenerate.localModel) ? prefs.features.designGenerate.localModel : models[0] ?? prefs.features.designGenerate.localModel);
    const chatStart = Date.now();
    try {
      const text = await callLocal(
        {
          baseUrl: config.baseUrl,
          apiKey: config.apiKey,
          model,
          messages: [{ role: 'user', content: PING_PROMPT }],
          json: true,
          schema: PING_SCHEMA,
          schemaName: 'connection_test',
          reasoningEffort: prefs.localReasoningEffort,
          maxTokens: 512,
          timeoutMs: Math.min(prefs.localTimeoutMs, 60_000),
        },
        fetch,
      );
      let ok = false;
      try {
        ok = (JSON.parse(text) as { ok?: unknown }).ok === true;
      } catch {
        ok = false;
      }
      out.chat = { ok: true, model, latencyMs: Date.now() - chatStart, jsonOk: ok };
      out.reachable = true;
    } catch (error) {
      out.chat = { ok: false, model, latencyMs: Date.now() - chatStart, ...testError(error) };
    }
    return out;
  };

  const geminiTest = async () => {
    const start = Date.now();
    try {
      const response = await gemini().models.generateContent({
        model: SUMMARY_MODEL,
        contents: PING_PROMPT,
        config: { responseMimeType: 'application/json', responseSchema: PING_SCHEMA, maxOutputTokens: 64, temperature: 0 },
      });
      let jsonOk = false;
      try {
        jsonOk = (JSON.parse(response.text ?? '') as { ok?: unknown }).ok === true;
      } catch {
        jsonOk = false;
      }
      return { ok: true, model: SUMMARY_MODEL, latencyMs: Date.now() - start, jsonOk };
    } catch (error) {
      return { ok: false, model: SUMMARY_MODEL, latencyMs: Date.now() - start, ...testError(error) };
    }
  };

  const [local, geminiResult] = await Promise.all([localTest(), data.compare === false ? Promise.resolve(null) : geminiTest()]);
  logger.info('testAiRouting', {
    uid: member.uid,
    localConfigured: local.configured,
    localOk: (local as { chat?: { ok?: boolean } }).chat?.ok ?? false,
    geminiOk: geminiResult?.ok ?? null,
  });
  return { local, gemini: geminiResult };
});

// ------------------------------------------------------------------ homeowner feedback email

/** Public, anonymous only through the link id. This makes the share decision authoritative and atomic. */
export const submitShareDecision = onCall(
  { enforceAppCheck: false, consumeAppCheckToken: false, timeoutSeconds: 15, maxInstances: 5, concurrency: 20 },
  async (req) => {
    const request = parseShareDecision(req.data);
    if (!request) throw new HttpsError('invalid-argument', 'Send a valid proposal decision.');
    await takeQuota(request.shareId, 'shareDecision', [{ name: 'per hour', windowSeconds: 3_600, max: 60 }]);
    const db = getFirestore();
    const shareRef = db.doc(`shares/${request.shareId}`);
    const feedbackRef = shareRef.collection('feedback').doc(request.requestId);
    const result = await db.runTransaction(async (tx) => {
      const [shareSnap, feedbackSnap] = await Promise.all([tx.get(shareRef), tx.get(feedbackRef)]);
      if (feedbackSnap.exists) {
        const existing = shareSnap.get('decision') as ShareDecision | undefined;
        return existing?.kind === request.kind && existing.optionId === request.optionId ? { decision: existing, duplicate: true } : null;
      }
      if (!shareSnap.exists || shareSnap.get('revoked') === true) {
        throw new HttpsError('not-found', 'This proposal link is no longer available.');
      }
      const optionIds = shareSnap.get('optionIds');
      if (!Array.isArray(optionIds) || !optionIds.includes(request.optionId)) {
        throw new HttpsError('invalid-argument', 'Choose an option on this proposal.');
      }
      const current = shareSnap.get('decision') as ShareDecision | undefined;
      if (!canApplyDecision(current, request.kind)) {
        throw new HttpsError('failed-precondition', 'This proposal has already been approved.');
      }
      const updatedAt = Date.now();
      const decision: ShareDecision = { kind: request.kind, optionId: request.optionId, updatedAt };
      tx.set(feedbackRef, {
        schemaVersion: 1,
        kind: request.kind,
        optionId: request.optionId,
        name: request.name,
        text: request.text,
        createdAt: FieldValue.serverTimestamp(),
      });
      tx.update(shareRef, { decision });
      return { decision, duplicate: false };
    });
    if (!result) throw new HttpsError('failed-precondition', 'That request id has already been used.');
    return result;
  },
);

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

// ------------------------------------------------------------------ website leads

/** The model that reads leads: the same small model as Field's note summaries. */
const LEAD_MODEL = SUMMARY_MODEL;

function intakeUrl(): string {
  return `https://us-central1-${projectID.value()}.cloudfunctions.net/leadIntake`;
}

/** The answer the website form's script gets. Never says whether a key exists beyond "not accepted". */
function sendJson(res: { status(code: number): { json(body: unknown): void } }, code: number, body: Record<string, unknown>) {
  res.status(code).json(body);
}

export const leadIntake = onRequest(
  { invoker: 'public', timeoutSeconds: 60, memory: '512MiB', maxInstances: 3, concurrency: 10, cors: false },
  async (req, res) => {
    if (req.method !== 'POST') return sendJson(res, 405, { ok: false, error: 'POST only.' });
    const key = bearerKey(req.get('authorization'));
    if (!key) return sendJson(res, 401, { ok: false, error: 'Intake key missing or not accepted.' });
    const length = Number(req.get('content-length') ?? 0);
    if (length > LEAD_MAX_BODY_BYTES || (req.rawBody?.length ?? 0) > LEAD_MAX_BODY_BYTES) {
      return sendJson(res, 413, { ok: false, error: 'The request is too large.' });
    }

    const db = getFirestore();
    const hash = hashIntakeKey(key);
    const keySnap = await db.doc(`leadIntakeKeys/${hash}`).get();
    const uid = keySnap.get('uid');
    if (!keySnap.exists || typeof uid !== 'string' || !/^[A-Za-z0-9]{1,128}$/.test(uid)) {
      logger.warn('leadIntake: key not accepted');
      return sendJson(res, 401, { ok: false, error: 'Intake key missing or not accepted.' });
    }

    if (!(await tryQuota(hash.slice(0, 32), 'leadIntake', INTAKE_KEY_LIMITS)) || !(await tryQuota('all', 'leadIntake', INTAKE_ALL_LIMITS))) {
      logger.warn('leadIntake: limit reached', { uid });
      return sendJson(res, 429, { ok: false, error: 'Too many requests right now.' });
    }

    const parsed = parseIntake(req.body);
    if (!parsed.ok) return sendJson(res, 400, { ok: false, error: parsed.error });
    if ('spam' in parsed) {
      logger.info('leadIntake: honeypot filled, dropped', { uid });
      return sendJson(res, 200, { ok: true });
    }
    const lead = parsed.lead;
    const leadId = lead.requestId ?? `lead-${randomUUID()}`;
    const ref = db.doc(`users/${uid}/leads/${leadId}`);
    if ((await ref.get()).exists) return sendJson(res, 200, { ok: true, id: leadId, duplicate: true });

    // Photos go to Storage first; if that fails the lead still lands (the photos are in the email too).
    const photos: { path: string; contentType: string; bytes: number }[] = [];
    let photoError = false;
    if (lead.photos.length) {
      try {
        const bucket = getStorage().bucket();
        for (const [i, p] of lead.photos.entries()) {
          const path = `users/${uid}/leads/${leadId}/photo-${i + 1}.${p.extension}`;
          await bucket.file(path).save(p.data, {
            resumable: false,
            contentType: p.contentType,
            metadata: { cacheControl: 'private, max-age=3600', metadata: { firebaseStorageDownloadTokens: randomUUID() } },
          });
          photos.push({ path, contentType: p.contentType, bytes: p.data.length });
        }
      } catch (error) {
        photoError = true;
        logger.error('leadIntake: photos not saved', { uid, leadId, error: String((error as Error)?.message ?? error).slice(0, 300) });
      }
    }

    try {
      await ref.create({
        schemaVersion: 1,
        status: 'new',
        source: 'Website form',
        site: lead.site,
        receivedAt: FieldValue.serverTimestamp(),
        name: lead.name,
        phone: lead.phone,
        email: lead.email,
        address: lead.address,
        service: lead.service,
        message: lead.message,
        photosAttached: lead.photos.length,
        photos,
        photoError,
        ai: { status: 'pending' },
      });
    } catch (error) {
      const code = (error as { code?: unknown })?.code;
      if (code === 6 || code === 'already-exists') return sendJson(res, 200, { ok: true, id: leadId, duplicate: true });
      throw error;
    }
    await db.doc(`leadIntakeKeys/${hash}`).update({ lastUsedAt: FieldValue.serverTimestamp() }).catch(() => undefined);
    // Sizes and ids only: no names, addresses or message text in the logs.
    logger.info('leadIntake', { uid, leadId, photos: photos.length, photoError, messageChars: lead.message.length });
    return sendJson(res, 200, { ok: true, id: leadId });
  },
);

const LEAD_READ_SCHEMA = {
  type: Type.OBJECT,
  properties: {
    isLead: { type: Type.BOOLEAN },
    leadReason: { type: Type.STRING },
    summary: { type: Type.STRING },
    requestedWork: { type: Type.ARRAY, items: { type: Type.STRING } },
    addressFromMessage: { type: Type.STRING },
    budget: { type: Type.STRING },
    timeline: { type: Type.STRING },
    photos: {
      type: Type.ARRAY,
      items: {
        type: Type.OBJECT,
        properties: {
          index: { type: Type.INTEGER },
          kind: { type: Type.STRING, enum: ['yard', 'inspiration', 'plan', 'other'] },
          description: { type: Type.STRING },
        },
        required: ['index', 'kind', 'description'],
      },
    },
    requirements: { type: Type.STRING },
    openQuestions: { type: Type.ARRAY, items: { type: Type.STRING } },
  },
  required: ['isLead', 'leadReason', 'summary', 'requestedWork', 'addressFromMessage', 'budget', 'timeline', 'photos', 'requirements', 'openQuestions'],
};

export const leadRead = onDocumentCreated(
  { document: 'users/{uid}/leads/{leadId}', timeoutSeconds: 120, memory: '512MiB', maxInstances: 3 },
  async (event) => {
    const { uid, leadId } = event.params;
    const data = event.data?.data();
    if (!data || data.ai?.status !== 'pending') return;
    const ref = event.data!.ref;

    if (!(await tryQuota(uid, 'leadRead', LEAD_READ_LIMITS)) || !(await tryQuota('all', 'leadRead', LEAD_READ_ALL_LIMITS))) {
      await ref.update({ ai: { status: 'skipped', error: 'The daily limit for reading leads was reached.' } });
      return;
    }

    const photos = (Array.isArray(data.photos) ? data.photos : []) as { path?: unknown; contentType?: unknown }[];
    const parts: { text?: string; inlineData?: { mimeType: string; data: string } }[] = [];
    try {
      const bucket = getStorage().bucket();
      for (const p of photos) {
        if (typeof p.path !== 'string' || !p.path.startsWith(`users/${uid}/leads/${leadId}/`)) continue;
        if (typeof p.contentType !== 'string' || !GEMINI_PHOTO_TYPES.includes(p.contentType)) continue;
        const [buf] = await bucket.file(p.path).download();
        parts.push({ inlineData: { mimeType: p.contentType, data: buf.toString('base64') } });
      }
    } catch (error) {
      logger.warn('leadRead: photos not read', { uid, leadId, error: String((error as Error)?.message ?? error).slice(0, 300) });
      parts.length = 0;
    }
    const photoCount = parts.length;
    parts.unshift({
      text: leadReadPrompt({
        service: String(data.service ?? ''),
        address: String(data.address ?? ''),
        message: String(data.message ?? ''),
        photoCount,
      }),
    });

    try {
      const r = await aiRouter.generate({
        uid,
        email: (await emailFor(uid)) ?? undefined,
        feature: 'leadRead',
        systemInstruction: LEAD_READ_INSTRUCTIONS,
        contents: [{ role: 'user', parts }],
        requestedGeminiModel: LEAD_MODEL,
        temperature: 0.2,
        responseMimeType: 'application/json',
        responseSchema: LEAD_READ_SCHEMA,
        maxOutputTokens: 4_096,
      });
      const reading = parseLeadReading(r.text, photoCount);
      if (!reading) throw new Error('The AI returned an answer in the wrong shape.');
      await ref.update({
        ai: { status: 'done', model: r.model, route: r.route, fallbackUsed: r.fallbackUsed, photosRead: photoCount, readAt: FieldValue.serverTimestamp(), ...reading },
      });
      logger.info('leadRead', { uid, leadId, photos: photoCount, isLead: reading.isLead, route: r.route, model: r.model });
    } catch (error) {
      const text = String((error as Error)?.message ?? error).slice(0, 300);
      logger.error('leadRead failed', { uid, leadId, error: text });
      await ref.update({ ai: { status: 'failed', error: 'AI couldn’t read this request. The details from the form are all here.' } });
    }
  },
);

/** Settings → Website leads: { action: 'status' | 'create' | 'revoke' }. A new key is returned once, never again. */
export const leadIntakeKey = onCall(keySettings, async (req) => {
  const member = await requireMember(req, 'leadIntakeKey');
  const data = req.data as { action?: unknown } | null;
  const action = data && typeof data === 'object' ? data.action : undefined;
  if (action !== 'status' && action !== 'create' && action !== 'revoke') throw new HttpsError('invalid-argument', 'Unknown action.');
  await takeQuota(member.uid, 'keySettings', [{ name: 'per hour', windowSeconds: 3_600, max: 60 }]);

  const db = getFirestore();
  const mine = await db.collection('leadIntakeKeys').where('uid', '==', member.uid).get();
  const latest = mine.docs
    .map((d) => d.data())
    .sort((a, b) => (b.createdAt?.toMillis?.() ?? 0) - (a.createdAt?.toMillis?.() ?? 0))[0];
  const status = (doc: FirebaseFirestore.DocumentData | undefined) => ({
    set: !!doc,
    last4: doc ? String(doc.last4 ?? '') : null,
    createdAt: doc?.createdAt?.toMillis?.() ?? null,
    lastUsedAt: doc?.lastUsedAt?.toMillis?.() ?? null,
    url: intakeUrl(),
  });

  if (action === 'status') return status(latest);

  const batch = db.batch();
  for (const d of mine.docs) batch.delete(d.ref);
  if (action === 'revoke') {
    await batch.commit();
    logger.info('leadIntakeKey revoked', { uid: member.uid });
    return status(undefined);
  }
  const key = generateIntakeKey();
  const record = { uid: member.uid, last4: key.slice(-4), createdAt: FieldValue.serverTimestamp() };
  batch.create(db.doc(`leadIntakeKeys/${hashIntakeKey(key)}`), record);
  await batch.commit();
  logger.info('leadIntakeKey created', { uid: member.uid });
  return { ...status({ last4: record.last4 }), createdAt: Date.now(), key };
});

// ------------------------------------------------------------------ website leads, phase 2 and 3

const CONCEPT_SCHEMA = {
  type: Type.OBJECT,
  properties: {
    brief: { type: Type.STRING },
    options: {
      type: Type.ARRAY,
      items: {
        type: Type.OBJECT,
        properties: {
          tier: { type: Type.STRING, enum: ['good', 'better', 'best'] },
          name: { type: Type.STRING },
          summary: { type: Type.STRING },
          scope: { type: Type.ARRAY, items: { type: Type.STRING } },
          budget: { type: Type.NUMBER },
        },
        required: ['tier', 'name', 'summary', 'scope', 'budget'],
      },
    },
  },
  required: ['brief', 'options'],
};

async function fetchWithTimeout(url: string, ms = 12_000, init: RequestInit = {}): Promise<Response> {
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), ms);
  try {
    return await fetch(url, { ...init, signal: ctrl.signal });
  } finally {
    clearTimeout(timer);
  }
}

async function fetchImage(url: string): Promise<Buffer | null> {
  const r = await fetchWithTimeout(url);
  if (!r.ok || !(r.headers.get('content-type') ?? '').startsWith('image/')) return null;
  const buf = Buffer.from(await r.arrayBuffer());
  return buf.length > 1_000 && buf.length < 8 * 1024 * 1024 ? buf : null;
}

function leadRequestText(data: FirebaseFirestore.DocumentData): string {
  const ai = data.ai ?? {};
  const photos = Array.isArray(ai.photos) ? ai.photos : [];
  return [
    typeof ai.requirements === 'string' && ai.requirements ? ai.requirements : '',
    ...photos.filter((p: { description?: unknown }) => typeof p?.description === 'string' && p.description)
      .map((p: { kind?: unknown; description: string }) => `Photo (${String(p.kind ?? 'photo')}): ${p.description}`),
    typeof data.message === 'string' && data.message ? `In their words: ${data.message}` : '',
  ].filter(Boolean).join('\n');
}

/**
 * Phase 2 for one lead: the quick look (address → Census geocoder → Esri aerial, and Street View with the designer's
 * own Maps key) saved next to the lead's photos, then three concept options priced from the designer's price list.
 * Writes the lead's `draft` field; never throws for an expected failure. The automatic draft skips a request the AI
 * read as not a lead; `asked` (the designer pressed a draft button) drafts it anyway.
 */
async function draftLead(uid: string, leadId: string, style: PlanStyle, asked = false): Promise<void> {
  const db = getFirestore();
  const ref = db.doc(`users/${uid}/leads/${leadId}`);
  const data = (await ref.get()).data();
  if (!data) return;
  const ai = data.ai ?? {};
  if (ai.isLead === false && !asked) {
    await ref.update({ draft: { status: 'skipped', style, error: 'AI marked this request as not a lead, so no concepts were drafted.' } });
    return;
  }
  await ref.update({ draft: { status: 'pending', style } });

  const bucket = getStorage().bucket();
  const look: Record<string, unknown> = {};
  const parts: { text?: string; inlineData?: { mimeType: string; data: string } }[] = [];
  const imageNames: string[] = [];
  const address = String(data.address || ai.addressFromMessage || '').trim();
  if (address) {
    try {
      const g = await fetchWithTimeout(censusGeocodeUrl(address));
      const point = g.ok ? parseCensusGeocode(await g.json()) : null;
      if (!point) {
        look.note = 'The address couldn’t be found on the map, so there’s no aerial or street view.';
      } else {
        Object.assign(look, { lat: point.lat, lon: point.lon, label: point.label });
        const aerial = await fetchImage(esriAerialUrl(point.lat, point.lon)).catch(() => null);
        if (aerial) {
          const path = `users/${uid}/leads/${leadId}/aerial.jpg`;
          await bucket.file(path).save(aerial, { resumable: false, contentType: 'image/jpeg', metadata: { metadata: { firebaseStorageDownloadTokens: randomUUID() } } });
          look.aerialPath = path;
          parts.push({ inlineData: { mimeType: 'image/jpeg', data: aerial.toString('base64') } });
          imageNames.push('an aerial photo about 80 m (260 ft) across, north up, the property in the middle');
        }
        try {
          const user = await getAuth().getUser(uid);
          if (user.email) {
            const { key } = await userKeys.resolve(user.email.toLowerCase());
            const meta = await (await fetchWithTimeout(`https://maps.googleapis.com/maps/api/streetview/metadata?location=${point.lat},${point.lon}&radius=60&source=outdoor&key=${encodeURIComponent(key)}`)).json() as { status?: string; pano_id?: string; location?: { lat: number; lng: number } };
            if (meta.status === 'OK' && meta.pano_id && meta.location) {
              const heading = headingTo({ lat: meta.location.lat, lon: meta.location.lng }, point);
              const street = await fetchImage(`https://maps.googleapis.com/maps/api/streetview?size=640x400&pano=${encodeURIComponent(meta.pano_id)}&heading=${heading.toFixed(1)}&pitch=5&fov=75&return_error_code=true&key=${encodeURIComponent(key)}`);
              if (street) {
                const path = `users/${uid}/leads/${leadId}/street.jpg`;
                await bucket.file(path).save(street, { resumable: false, contentType: 'image/jpeg', metadata: { metadata: { firebaseStorageDownloadTokens: randomUUID() } } });
                look.streetPath = path;
                parts.push({ inlineData: { mimeType: 'image/jpeg', data: street.toString('base64') } });
                imageNames.push('a Street View photo from the street toward the house');
              }
            } else {
              look.streetNote = 'Google has no street view near this address.';
            }
          }
        } catch (error) {
          // No Maps key of their own (api-key-missing), or Street View failed: the aerial is enough to go on.
          look.streetNote = error instanceof HttpsError && error.code === 'failed-precondition'
            ? 'Set up your Google Maps key in Settings to add a street view.'
            : 'The street view couldn’t be loaded.';
        }
      }
    } catch (error) {
      look.note = 'The property images couldn’t be loaded.';
      logger.warn('leadDraft: quick look failed', { uid, leadId, error: String((error as Error)?.message ?? error).slice(0, 300) });
    }
  } else {
    look.note = 'No address was given, so there’s no aerial or street view.';
  }

  const settings = (await db.doc(`users/${uid}/preferences/settings`).get()).data();
  const own = accountPrices(settings);
  parts.unshift({
    text: leadDraftPrompt({
      request: leadRequestText(data),
      service: String(data.service ?? ''),
      budget: String(ai.budget ?? ''),
      timeline: String(ai.timeline ?? ''),
      address,
      style,
      prices: priceListText(own),
      images: imageNames,
    }),
  });

  try {
    const r = await aiRouter.generate({
      uid,
      email: (await emailFor(uid)) ?? undefined,
      feature: 'leadDraft',
      systemInstruction: LEAD_DRAFT_INSTRUCTIONS,
      contents: [{ role: 'user', parts }],
      requestedGeminiModel: LEAD_MODEL,
      temperature: 0.5,
      responseMimeType: 'application/json',
      responseSchema: CONCEPT_SCHEMA,
      maxOutputTokens: 8_192,
    });
    const plan = parseConceptPlan(r.text, style);
    if (!plan) throw new Error('The AI returned options in the wrong shape.');
    await ref.update({
      draft: {
        status: 'done', model: r.model, route: r.route, fallbackUsed: r.fallbackUsed, ownPrices: Object.keys(own).length > 0,
        draftedAt: FieldValue.serverTimestamp(), look, ...plan,
      },
    });
    logger.info('leadDraft', { uid, leadId, style, images: imageNames.length, ownPrices: Object.keys(own).length, route: r.route, model: r.model });
  } catch (error) {
    logger.error('leadDraft failed', { uid, leadId, error: String((error as Error)?.message ?? error).slice(0, 300) });
    await ref.update({ draft: { status: 'failed', style, look, error: 'AI couldn’t draft concepts for this request. Try Draft again.' } });
  }
}

export const leadDraft = onDocumentUpdated(
  { document: 'users/{uid}/leads/{leadId}', timeoutSeconds: 180, memory: '512MiB', maxInstances: 3 },
  async (event) => {
    const { uid, leadId } = event.params;
    const before = event.data?.before.data();
    const after = event.data?.after.data();
    if (!after || after.ai?.status !== 'done' || before?.ai?.status === 'done' || after.draft) return;
    if (!(await tryQuota(uid, 'leadDraft', LEAD_DRAFT_LIMITS)) || !(await tryQuota('all', 'leadDraft', LEAD_DRAFT_ALL_LIMITS))) {
      await event.data!.after.ref.update({ draft: { status: 'skipped', style: 'ideas', error: 'The daily limit for drafting concepts was reached.' } });
      return;
    }
    await draftLead(uid, leadId, 'ideas');
  },
);

const leadCallOptions = { ...guarded, timeoutSeconds: 180, memory: '512MiB', maxInstances: 3 } as const;

function leadIdFrom(data: unknown): string {
  const id = (data as { leadId?: unknown } | null)?.leadId;
  if (typeof id !== 'string' || !/^[A-Za-z0-9_-]{1,120}$/.test(id)) throw new HttpsError('invalid-argument', 'Unknown lead.');
  return id;
}

/** Draft a lead's concepts again, as three ideas or one plan at three sizes. */
export const leadRedraft = onCall(leadCallOptions, async (req) => {
  const member = await requireMember(req, 'leadRedraft');
  const leadId = leadIdFrom(req.data);
  const style = (req.data as { style?: unknown }).style === 'sizes' ? 'sizes' : 'ideas';
  const snap = await getFirestore().doc(`users/${member.uid}/leads/${leadId}`).get();
  if (!snap.exists) throw new HttpsError('not-found', 'That lead isn’t in your account.');
  await takeQuota(member.uid, 'leadDraft', LEAD_DRAFT_LIMITS);
  await takeQuota('all', 'leadDraft', LEAD_DRAFT_ALL_LIMITS);
  await draftLead(member.uid, leadId, style, true);
  return { ok: true };
});

/** Draft a reply to the homeowner. Saved on the lead and returned; nothing is sent. */
export const leadReplyDraft = onCall(leadCallOptions, async (req) => {
  const member = await requireMember(req, 'leadReplyDraft');
  const leadId = leadIdFrom(req.data);
  const db = getFirestore();
  const ref = db.doc(`users/${member.uid}/leads/${leadId}`);
  const data = (await ref.get()).data();
  if (!data) throw new HttpsError('not-found', 'That lead isn’t in your account.');
  await takeQuota(member.uid, 'leadReply', [{ name: 'per day', windowSeconds: 86_400, max: 100 }]);
  const settings = (await db.doc(`users/${member.uid}/preferences/settings`).get()).data();
  const config = (settings?.config ?? {}) as { designer?: unknown; company?: unknown };
  const ai = data.ai ?? {};
  try {
    const r = await aiRouter.generate({
      uid: member.uid,
      email: member.email,
      feature: 'leadReplyDraft',
      requestedGeminiModel: LEAD_MODEL,
      systemInstruction: LEAD_REPLY_INSTRUCTIONS,
      temperature: 0.4,
      maxOutputTokens: 1_024,
      contents: leadReplyPrompt({
        customerName: String(data.name ?? '').replace(/^TEST\s+/i, ''),
        signOff: typeof config.designer === 'string' ? config.designer : '',
        company: typeof config.company === 'string' ? config.company : '',
        request: String(data.message ?? ''),
        summary: String(ai.summary ?? ''),
        questions: Array.isArray(ai.openQuestions) ? ai.openQuestions.map(String).slice(0, 3) : [],
      }),
    });
    const text = r.text.trim().slice(0, 4000);
    if (!text) throw new HttpsError('internal', 'The AI returned an empty reply.');
    await ref.update({ replyDraft: { text, model: r.model, route: r.route, fallbackUsed: r.fallbackUsed, draftedAt: FieldValue.serverTimestamp() } });
    logger.info('leadReplyDraft', { uid: member.uid, leadId, chars: text.length, route: r.route, model: r.model });
    return { text, ...routeInfo(r) };
  } catch (error) {
    throw geminiError('leadReplyDraft', member.uid, error);
  }
});

// ------------------------------------------------------------------ MCP cloud relay pairing

async function memberEmailAllowed(email: string): Promise<boolean> {
  if (email === OWNER_EMAIL) return true;
  const entry = await getFirestore().doc(`access/${email}`).get();
  return entry.exists;
}

async function pairingStatus(uid: string) {
  const snap = await getFirestore().doc(`users/${uid}/mcpRelay/pairing`).get();
  const d = snap.data();
  return {
    set: !!d && d.revoked !== true,
    last4: d && d.revoked !== true ? String(d.last4 ?? '') : null,
    createdAt: typeof d?.createdAt === 'number' ? d.createdAt : null,
    lastUsedAt: typeof d?.lastUsedAt === 'number' ? d.lastUsedAt : null,
  };
}

/** Assistants → Set Up AI Assistants: { action: 'status' | 'create' | 'revoke' }. A new token is returned once. */
export const mcpRelayPair = onCall(keySettings, async (req) => {
  const member = await requireMember(req, 'mcpRelayPair');
  const data = req.data as { action?: unknown } | null;
  const action = data && typeof data === 'object' ? data.action : undefined;
  if (action !== 'status' && action !== 'create' && action !== 'revoke') throw new HttpsError('invalid-argument', 'Unknown action.');
  await takeQuota(member.uid, 'keySettings', [{ name: 'per hour', windowSeconds: 3_600, max: 60 }]);

  const db = getFirestore();
  if (action === 'status') return pairingStatus(member.uid);

  const mine = await db.collection('mcpRelayKeys').where('uid', '==', member.uid).get();
  const batch = db.batch();
  for (const d of mine.docs) batch.delete(d.ref);
  const pairingRef = db.doc(`users/${member.uid}/mcpRelay/pairing`);
  if (action === 'revoke') {
    batch.set(pairingRef, { schemaVersion: 1, last4: '', createdAt: Date.now(), lastUsedAt: null, revoked: true });
    await batch.commit();
    logger.info('mcpRelayPair revoked', { uid: member.uid });
    return pairingStatus(member.uid);
  }
  const token = generateRelayToken();
  const hash = hashRelayToken(token);
  const now = Date.now();
  batch.create(db.doc(`mcpRelayKeys/${hash}`), {
    uid: member.uid,
    last4: token.slice(-4),
    pairingId: pairingIdFromHash(hash),
    createdAt: now,
    lastUsedAt: null,
    revoked: false,
  });
  batch.set(pairingRef, { schemaVersion: 1, last4: token.slice(-4), createdAt: now, lastUsedAt: null, revoked: false });
  await batch.commit();
  logger.info('mcpRelayPair created', { uid: member.uid });
  return { ...(await pairingStatus(member.uid)), token };
});

/**
 * The local MCP connector presents its pairing token and receives a custom Firebase token. The custom token's uid
 * is relay_<pairingId>, with claims { mcpRelay, ownerUid }, so Firestore rules can allow only that account's relay
 * documents. The token is never logged.
 */
export const mcpRelaySignIn = onRequest(
  { invoker: 'public', timeoutSeconds: 20, maxInstances: 5, cors: false },
  async (req, res) => {
    const send = (code: number, body: Record<string, unknown>) => {
      res.status(code).json(body);
    };
    if (req.method !== 'POST') return send(405, { ok: false, error: 'POST only.' });
    const token = bearerRelayToken(req.get('authorization'));
    if (!token) return send(401, { ok: false, error: 'Pairing token missing or not accepted.' });

    const db = getFirestore();
    const hash = hashRelayToken(token);
    const keySnap = await db.doc(`mcpRelayKeys/${hash}`).get();
    const uid = keySnap.get('uid');
    if (!keySnap.exists || keySnap.get('revoked') === true || typeof uid !== 'string' || !/^[A-Za-z0-9]{1,128}$/.test(uid)) {
      logger.warn('mcpRelaySignIn: token not accepted');
      return send(401, { ok: false, error: 'Pairing token missing or not accepted.' });
    }

    let email: string | null = null;
    try {
      const user = await getAuth().getUser(uid);
      if (user.emailVerified && user.email) email = user.email.toLowerCase();
    } catch {
      email = null;
    }
    if (!email || !(await memberEmailAllowed(email))) {
      logger.warn('mcpRelaySignIn: account not allowed', { uid });
      return send(403, { ok: false, error: 'This Landscape Logics account cannot use the cloud relay.' });
    }

    const customToken = await getAuth().createCustomToken(relayAuthUid(hash), {
      mcpRelay: true,
      ownerUid: uid,
      pairingId: pairingIdFromHash(hash),
    });
    const now = Date.now();
    await keySnap.ref.update({ lastUsedAt: now }).catch(() => undefined);
    await db.doc(`users/${uid}/mcpRelay/pairing`).set({ lastUsedAt: now }, { merge: true }).catch(() => undefined);
    logger.info('mcpRelaySignIn', { uid });
    return send(200, { ok: true, customToken, ownerUid: uid, expiresIn: 3600 });
  },
);
