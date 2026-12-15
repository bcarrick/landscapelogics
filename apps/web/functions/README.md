# Groundwork Cloud Functions

The only place Groundwork's apps reach Gemini or the Google Maps key. Field (Android and iOS), the web app and the
Windows capture window call these callable functions with the user's Firebase sign-in; no app ships or saves a
Gemini or Maps key.

| Function | Used by | What it does | Limits per person |
| --- | --- | --- | --- |
| `summarizeNotes` | Field | Summarizes field notes with Gemini (`SUMMARY_MODEL` in `src/model.ts`) | 6 a minute, 100 a day (team 1,000 a day) |
| `designGenerate` | Web app | Runs one AI design or proposal turn with one of `DESIGN_MODELS` | 15 a minute, 300 a day (team 2,000 a day) |
| `mapsKey` | Web, Windows, Field | Hands out either the capture-only key or the referrer-restricted Maps JavaScript browser key | 10 an hour, 30 a day (team 300 a day) |

Each call must come from a verified Google account that is the owner or on the `access` list (the same list the
Firestore rules use). Gemini runs on Vertex AI in `landscape-logics` with the functions' service
account, so there is no Gemini key, and the paid Vertex terms apply (Google does not train on the prompts).
Counters live in Firestore under `rateLimits/`, which the rules close to every client.

## App Check

Every function asks for a one-time App Check token. While `ENFORCE_APP_CHECK` is `false` (the default) a call
without a valid token is logged (`App Check token not valid`) and still answered, so testers on debug builds and
old installs keep working. Once the logs show only expected callers, put `ENFORCE_APP_CHECK=true` in
`functions/.env` (ignored by git) and redeploy.

App Check's own replay flag (`alreadyConsumed`) is sometimes missing on a reused one-time token, so `guard.ts` also
records each token once in Firestore `appCheckTokens/{id}` (a SHA-256 of its `jti`, or of the raw token). A token that
is already recorded counts as replayed. These records are closed to every client by the rules and carry `expireAt`,
which a Firestore TTL policy on the `appCheckTokens` collection group deletes after the token expires.

How each app gets a token:

| App | Provider | Before turning enforcement on |
|---|---|---|
| Web (app.landscapelogics.com) | reCAPTCHA Enterprise | The site key's domain list includes app.landscapelogics.com, and the web app is registered for it under App Check → Apps. |
| Windows (WinUI and Tauri) | Debug token per install (`packages/studio/src/cloud/appCheckToken.ts`) | Register each install's token under App Check → Apps → the web app → Manage debug tokens. An App Check error in the app shows the token. |
| Mac | Debug token per Mac, over App Check's REST API (`apps/mac/Sources/GroundworkCore/Cloud/AppCheck.swift`) | Register each Mac's token the same way: **Landscape Logics → Copy App Check Token for This Mac**. |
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

`npm test` builds the functions and runs the rate-limit and request-validation tests. CI runs it on every pull
request.
