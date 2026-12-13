// Landscape Logics' Google API access, tied to the user's Google sign-in. Runs in landscape-logics, which
// must be on Blaze. Every function checks: a valid Firebase App Check token (logged in monitoring mode, required
// once ENFORCE_APP_CHECK is true), a Firebase sign-in with a verified email on the access list, and per-user limits.
//
//   summarizeNotes  Landscape Logics Field's AI note summary (Android and iOS). The prompt lives here.
//   designGenerate  The web Studio's design assistant (plan and build requests, structured JSON).
//   mapsKey         A purpose-restricted Google Maps key for capture or the browser property map, kept only in memory.
//
// Gemini runs on Vertex AI with this function's service account, so no Gemini key exists anywhere.
import { initializeApp } from 'firebase-admin/app';
import { logger, setGlobalOptions } from 'firebase-functions/v2';
import { HttpsError, onCall } from 'firebase-functions/v2/https';
import { defineSecret, defineString, projectID } from 'firebase-functions/params';
import { GoogleGenAI, ThinkingLevel } from '@google/genai';
import { ENFORCE_APP_CHECK, requireMember } from './guard.js';
import { takeQuota } from './rateLimit.js';
import { SUMMARY_INSTRUCTIONS, SUMMARY_MAX_BYTES, SUMMARY_MODEL, THINKING_MODELS } from './model.js';
import { validateDesignRequest } from './validate.js';
import { parseMapsKeyPurpose } from './mapsKey.js';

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
    await takeQuota(member.uid, 'maps', [
      { name: 'per hour', windowSeconds: 3_600, max: 10 },
      { name: 'per day', windowSeconds: 86_400, max: 30 },
    ]);
    await takeQuota('all', 'maps', [{ name: 'team per day', windowSeconds: 86_400, max: 300 }]);
    const key = purpose === 'browser' ? MAPS_BROWSER_API_KEY.value() : MAPS_API_KEY.value();
    if (!key) throw new HttpsError('failed-precondition', 'The Google Maps key is not set up on the server yet.');
    logger.info('mapsKey', { uid: member.uid, purpose });
    // The apps keep this in memory for one operation and never save it.
    return { key };
  },
);
