# Landscape Logics Cloud Functions

The only place Landscape Logics' apps reach Gemini or the Google Maps key. Field (Android and iOS), the web app and the
Windows capture window call these callable functions with the user's Firebase sign-in; no app ships or saves a
Gemini or Maps key.

| Function | Used by | What it does | Limits per person |
| --- | --- | --- | --- |
| `summarizeNotes` | Field | Summarizes field notes with Gemini (`SUMMARY_MODEL` in `src/model.ts`) | 6 a minute, 100 a day (team 1,000 a day) |
| `designGenerate` | Web app | Runs one AI design or proposal turn with one of `DESIGN_MODELS` | 15 a minute, 300 a day (team 2,000 a day) |
| `mapsKey` | Web, Windows, Field, Mac | Hands out the signed-in person's own Google Maps key (see Per-user Maps keys) for a capture or the browser property map | 10 an hour, 30 a day (team 300 a day) |
| `apiKeyStatus`, `setApiKey`, `clearApiKey` | Web, Windows (Settings → Google Maps key) | Whether the person's own key is set (last 4 characters only), replace it, or clear it | 60 an hour together |
| `feedbackEmail` | Firestore trigger on `shares/{id}/feedback/{id}` | Emails the designer who owns a proposal link when a homeowner comments or picks a favorite (see Homeowner feedback email) | 10 an hour and 30 a day per link, 100 a day per designer |
| `leadIntake` | A contractor's website form (HTTPS, intake key) | Saves an estimate request as a lead in `users/{uid}/leads` with its photos (see Website leads) | 20 an hour, 60 a day per key (all forms 500 a day) |
| `leadRead` | Firestore trigger on `users/{uid}/leads/{id}` | Gemini reads the lead's message and photos into fixed fields | 100 a day per designer (team 1,000 a day) |
| `leadIntakeKey` | Web, Windows (Settings → Website leads) | Makes (shown once), checks or removes the designer's intake key | 60 an hour, shared with the key settings |
| `leadDraft` | Firestore trigger on `users/{uid}/leads/{id}` (once read) | Quick look (Census geocoder, Esri aerial, Street View with the designer's own key) and three concept options with cost ranges | 60 a day per designer (team 600 a day), shared with `leadRedraft` |
| `leadRedraft` | Web, Windows, Mac (Leads) | Drafts a lead's concepts again, as three ideas or one plan at three sizes | as `leadDraft` |
| `leadReplyDraft` | Web, Windows, Mac (Leads) | Drafts a reply to the homeowner, saved on the lead; nothing is sent | 100 a day |
| `mcpRelayPair` | Web (Set Up AI Assistants) | Makes (shown once), checks or revokes the MCP cloud-relay pairing token | 60 an hour, shared with the key settings |
| `mcpRelaySignIn` | Local `mcp/server.mjs` (HTTPS, pairing token) | Exchanges the pairing token for a custom Firebase token that can only use that account's relay documents | — |

Each call must come from a verified Google account that is the owner or on the `access` list (the same list the
Firestore rules use). Gemini runs on Vertex AI in `landscape-logics` with the functions' service
account, so there is no Gemini key, and the paid Vertex terms apply (Google does not train on the prompts).
Counters live in Firestore under `rateLimits/`, which the rules close to every client.

## MCP cloud relay

The hosted app at https://app.landscapelogics.com cannot open `ws://127.0.0.1`. The browser and the local connector meet in Firestore (`users/{uid}/mcpRelay`, `mcpRelayConnectors`, `mcpRelayCalls`). Large JPEG results go to Storage at `users/{uid}/mcpRelay/{callId}.jpg`.

- **Pairing.** `mcpRelayPair` stores only the SHA-256 of the token at `mcpRelayKeys/{hash}` (closed to every client). The token is shown once.
- **Connector sign-in.** `mcpRelaySignIn` checks the Bearer token, confirms the account is still on the access list, and returns a custom token whose uid is `relay_<pairingId>` with claims `mcpRelay` and `ownerUid`. That identity cannot read projects or clients.
- **Deploy.** From `apps/web`: `firebase deploy --only functions:mcpRelayPair,functions:mcpRelaySignIn,firestore:rules,storage,hosting:web`. If custom-token minting fails, grant the functions service account **Service Account Token Creator** on itself.

## Homeowner feedback email

`feedbackEmail` (`src/feedbackEmail.ts`) runs when a homeowner adds feedback on a proposal link. It emails the
link's owner at their verified Google sign-in address (read with the Admin SDK, so the functions' service account needs `roles/firebaseauth.viewer`, which `setup.sh` grants): who wrote, which option, the comment, a button to the
proposal (`{APP_URL}/p/{shareId}`) and a link to the app. Addresses and feedback text never go to the logs.

- **On/off.** Each designer's switch is `users/{uid}/preferences/notifications` `{ schemaVersion: 1, feedbackEmail,
  modified }`, set from Share with Homeowner → "Email me when a homeowner sends feedback" (web, Windows, Mac). No
  document means on.
- **Provider.** `EMAIL_PROVIDER` (`resend` by default, or `postmark`, `sendgrid`) sends from `EMAIL_FROM`
  (`Landscape Logics <noreply@notifications.landscapelogics.com>` by default; its domain must be verified with the provider).
  Override either in `functions/.env`.
- **Key.** The provider's API key is the Secret Manager secret `EMAIL_API_KEY`, read when an email is sent (the
  service account's project-wide Secret Accessor from `setup.sh` covers it). Until it exists the function deploys and
  runs, logs "email is not set up yet", and sends nothing. Set it with
  `firebase functions:secrets:set EMAIL_API_KEY --project landscape-logics`; no redeploy needed (picked up within a
  minute).
- **Limits.** Anyone with a link can add feedback, so a link sends at most 10 emails an hour and 30 a day, and a
  designer at most 100 a day. Feedback past a limit is still saved and shown in the app.
- **Once per entry.** `feedbackEmails/{shareId}_{feedbackId}` records each entry it handled (`sent` or `failed` with
  the provider's answer), so a repeated trigger doesn't email twice. The rules close it to every client.

## Website leads

Phase 1 of the email intake plan. A contractor's own website form (today the Armstrong Property Care estimate form,
whose Apps Script lives in `bcarrick/armstrong-property-care`) keeps emailing the contractor as before, and also
POSTs each request as JSON to `leadIntake` with `Authorization: Bearer <intake key>`.

- **Keys.** Each designer makes a key in Settings → Website leads (`leadIntakeKey`). It's shown once; only its
  SHA-256 is stored, at `leadIntakeKeys/{hash}` → `{ uid, last4, createdAt, lastUsedAt }`, which the rules close to
  every client. Making a new key removes the old one.
- **Intake.** `leadIntake` checks the key, its limits, the fields and photos (the form script's own limits: two
  photos, 10 MB each, 18 MB together), drops honeypot hits, and uses the form's `requestId` as the lead's id so a resend
  can't make a second lead. Photos go to Storage at `users/{uid}/leads/{leadId}/photo-N.ext`; if that fails the lead is
  still saved (the photos are in the email). Logs carry ids and sizes only.
- **Reading.** `leadRead` sends the message (as quoted data) and the photos to `SUMMARY_MODEL` with a fixed JSON
  schema and no tools, and writes the answer to the lead's `ai` field: summary, requested work, an address found in
  the message, budget, timeline, each photo's kind (their yard, inspiration, plan) and a requirements draft.
- **Apps.** Home → Leads (web, Windows; the Mac's Projects & CRM → Leads) lists them. Accept saves the client with the
  request as its requirements (or adds it to a client with the same email or phone); Not a lead sets it aside and the
  app removes it after 30 days.
- **Concepts (phase 2).** Once a lead is read (and isn't marked not a lead), `leadDraft` geocodes the address with
  the US Census geocoder (free, no key), saves an Esri World Imagery aerial about 80 m across and, when the designer
  has their own Google Maps key, a Street View photo aimed at the house, next to the lead's photos. It then asks Gemini
  for good, better and best options (three ideas by default, or one plan at three sizes from `leadRedraft`) priced from
  the designer's price list (Settings → Price list, `config.prices` in `users/{uid}/preferences/settings`, else the
  built-in prices in `leadDraft.ts`, which a Studio unit test keeps equal to the app's). Each option shows a range,
  85% to 120% of its target, rounded to $500, and is labelled a draft. No parcel lookup yet. A request the AI reads
  as not a lead gets no automatic draft; Draft concepts anyway on the lead (`leadRedraft`) drafts it regardless.
- **Capture and reply (phase 3).** Accepting a lead with an address opens Property Capture on it, looks the address
  up and starts the capture when the lookup finds one property (several matches wait for a pick; Capture property on
  the lead opens it again); the captured design is saved for the client at the Lead stage with the concepts as a Design with AI option
  set, and Design with AI opens on them (web, Windows). `leadReplyDraft` drafts a reply that opens in the designer's
  own email app; the app never sends it.
- **Setup.** The functions' service account needs `roles/storage.objectAdmin` on the Storage bucket (`setup.sh`
  step 2 adds it). Then deploy `functions:leadIntake,functions:leadRead,functions:leadIntakeKey,functions:leadDraft,`
  `functions:leadRedraft,functions:leadReplyDraft`, `firestore:rules` and `storage`.

## Per-user Maps keys

Each person uses their own Google Maps Platform key, so Maps usage, quota and revocation are per Google account.
There is no Gemini key to split: Gemini runs on Vertex AI with the functions' service account (above), and its use
is already tied to each person by the sign-in and the per-person limits.

- **Where keys live.** Secret Manager in `landscape-logics`, one secret per person:
  `user-maps-key-<first 16 hex characters of SHA-256(lowercase email)>` (`userKeySecretId` in `src/userKeys.ts`;
  hashed so emails stay out of resource names). The newest enabled version is the key. Nothing is in Firestore,
  so the rules don't change.
- **How a call resolves it.** After `requireMember` (App Check, replay tracking and the access list, unchanged),
  `mapsKey` reads the signed-in person's secret (cached per instance for 5 minutes, or 30 seconds while missing),
  then takes the quota and returns `{ key, source }`. Keys are never logged; `apiKeyStatus` and `setApiKey`
  return only `{ set, last4 }`.
- **No key.** `HttpsError('failed-precondition', 'Set up your API key in Settings first.', { code: 'api-key-missing' })`,
  before any quota is taken. Studio shows Settings → Google Maps key; Field (Android, iOS) and the Mac send people
  to that screen on the web or Windows app.
- **Owner fallback.** `OWNER_SHARED_MAPS_KEY_FALLBACK` (default `false`): when `true` in `functions/.env`, the
  owner (`OWNER_EMAIL` in `src/guard.ts`) uses the shared `MAPS_API_KEY` / `MAPS_BROWSER_API_KEY` while they
  have no key of their own. Off by default because both current users have keys and a silent shared-key path
  would hide a missing or revoked key. The shared secrets stay bound to `mapsKey` so the flag works without a
  code change.
- **Settings.** `setApiKey` adds a version and disables older ones; `clearApiKey` disables every version
  (nothing is destroyed). The service account can't create secrets, so someone without a slot gets
  `api-key-slot-missing` until the owner runs the script below.
- **Giving someone a key.** `bash scripts/provision-user-key.sh <email> "<label>" [label]` (gcloud as a project
  Owner) creates the API key "Landscape Logics Maps key (<label>)" restricted to Map Tiles, Maps Static, Street
  View Static and Maps JavaScript, stores it in that person's secret, and grants the functions' service account
  Secret Accessor and Secret Version Manager on that secret only. It never prints the key.
- **Restrictions.** One key per person covers capture (native apps and Windows, no referrer) and the browser map,
  so it has API restrictions only. Set daily quota caps per API, and rotate a key by running the script for a new
  key name or pasting a new key in Settings.

## AI routing (Gemini or a local endpoint)

Each designer can run each AI feature on Vertex AI Gemini or on their own OpenAI-compatible endpoint, such as LiteLLM
on a Mac Studio, from Settings → AI Routing on the web, Windows and Mac apps.

- **One way in.** `summarizeNotes`, `designGenerate`, `leadRead`, `leadDraft`/`leadRedraft` and `leadReplyDraft` all
  call `src/aiRouter.ts`. It reads `users/{uid}/preferences/aiRouting` (`src/aiRoutingPrefs.ts`; the apps write
  it, `firestore.rules` checks its shape). No document means every feature on Gemini with its production model,
  exactly as before. Features: `designGenerate` (proposals and design edits), `summarizeNotes` (Field),
  `leadRead`, `leadDraft` (also `leadRedraft`), `leadReplyDraft`.
- **Local calls.** The Gemini-shaped request becomes `POST {baseUrl}/chat/completions`: the system instruction as a
  system message, turns as user and assistant messages, photos as `data:` image URLs, `response_format`
  `json_schema` (or `json_object`) when JSON is asked for, and `reasoning_effort` (low by default). A server that
  rejects `reasoning_effort` or `json_schema` is asked again without it. Markdown fences are stripped and the JSON
  is checked against the schema.
- **Fallback.** With "Fall back to Gemini" on (the default), a local timeout, refused connection, HTTP error, empty
  answer, invalid JSON or wrong shape reruns the request on the feature's Gemini model. Answers report
  `{ model, route, fallbackUsed, fallbackReason?, latencyMs }`, and leads store `model`, `route` and
  `fallbackUsed` on `ai`, `draft` and `replyDraft`. Logs carry the route, model, timing and reason only.
- **Timeouts.** `localTimeoutMs` (default 45 s, 5 to 120 s). Design requests wait the full setting, lead concepts up
  to 90 s, and summaries, lead reading and replies 25/45 of it (25 s at the default, at most 60 s), so a Gemini
  fallback still fits inside each function's own timeout.
- **The endpoint and its key** live only in Secret Manager, one secret per person:
  `user-ai-local-<first 16 hex characters of SHA-256(lowercase email)>` holding `{ v, baseUrl, apiKey }`
  (`src/aiLocalConfig.ts`). `aiLocalConfigStatus`, `setAiLocalConfig` and `clearAiLocalConfig` return
  `{ configured, baseUrl, keySet, last4 }`, never the key. `testAiRouting` lists the endpoint's models
  (`GET /models`) and times a tiny JSON answer from it and from Gemini.
- **Addresses.** `https://` only, with no user name, query or fragment, on a public host: no localhost, `.local`,
  `.internal`, metadata names, or private, loopback, link-local, carrier-grade NAT or reserved IPs, checked again
  through DNS at save and before every call, and redirects are refused. A home Mac Studio therefore needs a public
  HTTPS address, such as a Cloudflare Tunnel or Tailscale Funnel in front of LiteLLM, with LiteLLM's key set.
- **Giving someone a slot.** The service account can't create secrets, so someone without one gets
  `ai-local-slot-missing` when they save. `bash scripts/provision-ai-local-slot.sh <email> [label]` (gcloud as a
  project Owner) creates the empty secret and grants the functions' service account Secret Accessor and Secret
  Version Manager on it only.
- **Deploy.** `functions:summarizeNotes,functions:designGenerate,functions:leadRead,functions:leadDraft,`
  `functions:leadRedraft,functions:leadReplyDraft,functions:aiLocalConfigStatus,functions:setAiLocalConfig,`
  `functions:clearAiLocalConfig,functions:testAiRouting` and `firestore:rules`.

## App Check

Every function asks for a one-time App Check token. While `ENFORCE_APP_CHECK` is `false` (the default) a call
without a valid token is logged (`App Check token not valid`) and still answered, so testers on debug builds and
old installs keep working. Once the logs show only expected callers, put `ENFORCE_APP_CHECK=true` in
`functions/.env` (ignored by git) and redeploy.

App Check's own replay flag (`alreadyConsumed`) is sometimes missing on a reused one-time token, so `guard.ts` also
records each token once in Firestore `appCheckTokens/{id}` (a SHA-256 of its `jti`, or of the raw token). A token that
is already recorded counts as replayed. These records are closed to every client by the rules and carry `expireAt`,
which a Firestore TTL policy on the `appCheckTokens` collection group deletes after the token expires. The TTL policy is in `firestore.indexes.json` (field override on
`appCheckTokens.expireAt`, `ttl: true`) and goes live with `firebase deploy --only firestore:indexes --project landscape-logics`.
TTL deletes can lag the expiry by a day or so, which is fine: an expired token is refused by App Check itself.

The replay check fails closed. If writing the record fails for any reason other than "already exists", it is retried
once after a short backoff; if that fails too, the call is refused under enforcement with `unavailable`, "Could not
verify this request right now. Please try again.", details `{ code: 'APP_CHECK_TRACKING_UNAVAILABLE' }` (the apps
show a "try again" message). In monitoring mode it is allowed and logged with `appCheck: 'tracking-failed'`. Each
attempt stores a random per-request `nonce` on the record: when the first write timed out but actually committed,
the retry's "already exists" is told apart from a real replay by reading the record back and comparing nonces
(`trackToken` in `src/guard.ts`). The token, its `jti` and the raw header are never logged.

How each app gets a token:

| App | Provider | Before turning enforcement on |
|---|---|---|
| Web (app.landscapelogics.com) | reCAPTCHA Enterprise | The site key's domain list includes app.landscapelogics.com, and the web app is registered for it under App Check → Apps. |
| Windows (WinUI and Tauri) | Debug token per install (`packages/studio/src/cloud/appCheckToken.ts`) | Register each install's token under App Check → Apps → the web app → Manage debug tokens. An App Check error in the app shows the token. |
| Mac | Debug token per Mac, over App Check's REST API (`apps/mac/Sources/LandscapeLogicsCore/Cloud/AppCheck.swift`) | Register each Mac's token the same way: **Landscape Logics → Copy App Check Token for This Mac**. |
| Field, iOS | App Attest (release), debug provider (Debug builds) | App Attest needs a paid Apple developer team. Builds installed from Xcode are Debug, so register their debug token. |
| Field, Android | Play Integrity (release), debug provider (debug builds) | Play Integrity with the app-signing SHA-256 in App Check; a sideloaded release APK may not pass it. |

Debug tokens are secrets, and an app can have at most 20. Check **App Check → APIs → Cloud Functions** (verified
versus unverified requests) or the `App Check token not valid` log lines before you switch enforcement on.

## Setup (once)

`bash scripts/setup.sh` (from `apps/web/functions`, signed in to gcloud and firebase as a project Owner) does this
setup. It is safe to rerun and never prints either key.

1. Create the service account `landscape-logics-functions@landscape-logics.iam.gserviceaccount.com` with
   **Vertex AI User**, **Cloud Datastore User**, **Firebase App Check Token Verifier** and **Secret Manager Secret
   Accessor**, and enable the Vertex AI, Secret Manager, Cloud Functions and Cloud Run APIs.
2. Create the capture key used by `MAPS_API_KEY`, restricted only to **Map Tiles API**, **Maps Static API** and
   **Street View Static API**. Native/web capture callers retain the default `capture` purpose.
3. Create the browser key used by `MAPS_BROWSER_API_KEY`, restricted only to **Maps JavaScript API**. Its HTTP
   referrers are `https://landscape-logics.web.app/*`, `https://app.landscapelogics.com/*`, `http://localhost:*/*`,
   `http://127.0.0.1:*/*`, `http://tauri.localhost/*` and `https://tauri.localhost/*`.
4. Store both keys as Firebase Functions secrets and deploy the functions and Firestore rules. Set daily quota
   caps for each API in Google Cloud Console → APIs & Services → Quotas.

## Checks

`npm test` builds the functions and runs the rate-limit, request-validation and per-user key tests (`src/userKeys.test.ts`). CI runs it on every pull
request.
