# End-to-end tests: Field to Studio

One run goes the whole way: Studio (web) makes a CRM project, Landscape Logics Field on a phone signs in, starts
a visit, uses its features and syncs it, and Studio then shows the visit linked to that project and imports it.
`.github/workflows/e2e.yml` runs it on GitHub Actions for both phones:

| Job | Phone | Studio | Where it runs |
| --- | --- | --- | --- |
| Field for Android to Studio | Android emulator (API 34) | web, Chromium | `ubuntu-latest` |
| Field for iOS to Studio | iPhone simulator | web, Chromium | `macos-26` |

The repository is public, so these standard runners cost nothing. Nothing needs installing on your own computers.
Each job uploads its screenshots, Maestro's report and the synced visit ZIP as an artifact (`e2e-android`, `e2e-ios`).

## How the test signs in without weakening production

Google sign-in can't be scripted, and App Check is there to stop bots, so the run never touches the real
`landscape-logics` project. It runs against the **Firebase Local Emulator Suite** (Auth, Firestore, Storage) on the
runner, loaded with the repository's real `firestore.rules` and `storage.rules` (`apps/web/firebase.e2e.json`).

- The Auth emulator accepts an unsigned Google token for a test account (`field-e2e@example.com`); real Firebase never does.
- Only test builds can point at the emulators: Field for iOS in **Debug** builds (`FieldTestMode` in `FieldCrm.swift`),
  Field for Android in the **debug** source set (`src/debug/.../FieldTestMode.java`; the release set has a no-op), and
  Studio on the **Vite dev server** (`VITE_FIREBASE_EMULATORS`, ignored in production builds).
  The Android debug build allows plain HTTP only to the emulator host addresses; the iOS job allows local networking
  in its own copy of `Info.plist` and doesn't commit it.
- The test account gets Studio access the same way a real member does (`access/{email}`, role `member`), so the
  rules are exercised, not skipped.
- `scripts/emulator-data.mjs cleanup` deletes every account, document and file the run made and fails if any is left.

## What the Field flow covers

`maestro/field-to-studio.yaml`: sign in, see Studio's project, open its design read-only, start a visit at a
location, draw a zone and tape-measure an edge, drop a pin, write a note, take a photo (Android emulator camera),
link the visit to the CRM project, and Finish & sync. `studio/verify.spec.ts` then checks Firestore and Storage, runs
the repository's package validator (`apps/field/tests/field-package-spec.mjs`) on the synced ZIP, checks the zones,
tape length, note, photo and project link, and opens the visit in Studio's Field visits.

## What isn't covered

- **AI note summaries and the AI designer** in the apps' screens: the functions behind them are checked by the live tests below.
- **Google 3D views and job-pack map downloads** in the apps: the live tests check the Maps key, the 3D Tiles root and Street View metadata, not the rendering.
- **Voice memos**: emulators and simulators have no microphone.
- **Photos on iOS**: the simulator has no camera; the Android job covers photos.
- **The Mac and Windows Studio apps**: they share Studio's code and the same visit reader, but there is no free
  hosted way to drive them; check them by hand.
- **Production itself**: only the functions, App Check and Maps access, through the live tests below.

## Live tests (the real landscape-logics project)

`.github/workflows/live-tests.yml` checks what the emulator run can't: the deployed Cloud Functions, Gemini, App Check
and Google Maps access. It runs only by hand (Actions > Live tests > Run workflow) or every Monday at 14:00 UTC, only
from main, in the `live-test` environment, which needs Brett's approval for every run. It never runs on push or pull
request, because this repository is public and its logs are public.

`live/live.test.mjs` (no dependencies, Node's own test runner):

| Test | What passes |
| --- | --- |
| App Check exchange | The CI debug token ("CI live tests" on the Landscape Logics web app) trades for a limited-use token |
| Sign-in | A custom token for the test user gives an ID token with the verified email the functions require |
| No sign-in, forged ID token | Refused as unauthenticated |
| No App Check token, forged token, replayed token | With `LL_LIVE_EXPECT_APP_CHECK_ENFORCED=true` (or unset): `summarizeNotes`, `designGenerate` and `mapsKey` each refuse a signed-in call without a token, and a forged or replayed token is refused, all as unauthenticated. With `false`: the same calls still reach the functions (monitoring mode), and the run says so if they don't |
| Invalid input | Empty notes, an unknown design model and an unknown Maps key purpose are refused (free: checked before quota) |
| AI summaries | `summarizeNotes` returns a brief from `gemini-3.1-flash-lite` (what Field's Summarize notes with AI calls) |
| AI design | `designGenerate` returns JSON in the requested shape |
| Maps keys (user key used) | `apiKeyStatus` says the test user's own key is set (last 4 only), and `mapsKey` returns that key (`source: 'user'`, same last 4) for capture and the browser map |
| No key set | With `LL_LIVE_NO_KEY_UID` (a second access-list user with no key): `apiKeyStatus` is `{ set: false }` and `mapsKey` refuses with `FAILED_PRECONDITION`, details `{ code: 'api-key-missing' }`. Skipped when unset |
| 3D maps | Google Photorealistic 3D Tiles root (`tile.googleapis.com/v1/3dtiles/root.json`) answers 200 with a session |
| Street View | Street View metadata for the test site is OK (a free call) |

**Sign-in without a key.** GitHub's OIDC token for the `live-test` environment becomes a 10-minute access token for
`ll-live-test@landscape-logics.iam.gserviceaccount.com` (Workload Identity pool `github`). That service account can
only sign its own JWTs: `lib.mjs` signs a Firebase custom token for the test user with the IAM Credentials API and
signs in through Identity Toolkit. No service-account key exists.

**If Google Cloud authentication fails with `iam.serviceAccounts.getAccessToken` denied**, the GitHub identity
cannot impersonate `ll-live-test` (or the service account does not exist). A Google Cloud IAM administrator must
repair the service account's IAM policy; changing the workflow cannot grant this permission.

1. Confirm the `live-test` GitHub environment requires approval and allows deployments only from `main`. The
   environment subject does not include the branch, so the workflow's `if` alone is not a cloud trust boundary.
2. Inspect the provider mapping and the service account policy:

   ```sh
   gcloud iam workload-identity-pools providers describe github-actions --project=landscape-logics \
     --location=global --workload-identity-pool=github
   gcloud iam service-accounts get-iam-policy ll-live-test@landscape-logics.iam.gserviceaccount.com \
     --project=landscape-logics
   ```

3. If the account exists and the intended subject is missing `roles/iam.workloadIdentityUser`, grant that role
   **on this service account** to the exact `google.subject` mapped for this repository's `live-test` environment:

   ```sh
   gcloud iam service-accounts add-iam-policy-binding ll-live-test@landscape-logics.iam.gserviceaccount.com \
     --project=landscape-logics \
     --role=roles/iam.workloadIdentityUser \
     --member="principal://iam.googleapis.com/projects/604835957340/locations/global/workloadIdentityPools/github/subject/SUBJECT"
   ```

   Replace `SUBJECT` with the actual mapped subject, not a token. With `google.subject=assertion.sub` and GitHub's
   legacy default subject it is `repo:bcarrick/landscapelogics:environment:live-test`; customized or immutable
   GitHub subjects differ. Verify the provider's issuer and conditions and the GitHub OIDC subject settings first.
   Do not grant the whole pool or all repositories access. If an existing binding is conditional, diagnose its
   condition instead of adding a broader binding.
4. Re-run the approved live workflow on `main`. Authentication must succeed before the live tests can verify
   the separate `signJwt`, Firebase, App Check and Maps permissions.

**Cost and data.** Each run makes at most 2 Gemini calls, 2 `mapsKey` calls and 1 billable 3D Tiles root request
(`BUDGET` in `lib.mjs` fails the run past that). Nothing is written except the functions' own rate-limit counters
for the test user. The test user's per-person limits (6 summaries a minute, 10 Maps keys an hour) are shared with
that account's normal use.

**Secrets.** Every derived token and key is masked with `::add-mask::` the moment it exists, and nothing is printed.
No artifacts are uploaded.

| Name | Where | Value |
| --- | --- | --- |
| `LL_LIVE_APPCHECK_DEBUG_TOKEN` | secret, environment `live-test` | The "CI live tests" App Check debug token |
| `LL_LIVE_TESTS_ENABLED` | repository variable | `true` to run; anything else turns the workflow off. It must be a repository variable: the job's `if:` is decided before the environment's variables load |
| `LL_LIVE_TEST_UID`, `LL_LIVE_TEST_EMAIL` | variables (environment `live-test`) | The test user (must be on the access list and have their own Maps key: `apps/web/functions/scripts/provision-user-key.sh`) |
| `LL_LIVE_NO_KEY_UID` | variable (optional) | A second test user on the access list with no Maps key, for the "no key set" test |
| `LL_LIVE_EXPECT_APP_CHECK_ENFORCED` | variable (environment `live-test`) | `false` while the functions are in App Check monitoring mode; `true` (or unset) once `ENFORCE_APP_CHECK=true` is deployed. Any other value stops the run |

**Turning on enforcement later.** Deploy the functions with `ENFORCE_APP_CHECK=true`, set
`LL_LIVE_EXPECT_APP_CHECK_ENFORCED=true`, and run the workflow by hand. It passes only if every function turns away a
missing, forged or replayed token and still answers the CI token.

**If "Authenticate to Google Cloud" fails** with `Permission 'iam.serviceAccounts.getAccessToken' denied`, GitHub's
token isn't allowed to act as `ll-live-test`. Because the job runs in the `live-test` environment, GitHub's token
subject is `repo:bcarrick/landscapelogics:environment:live-test`, not a branch. Assuming the `github-actions` provider
maps `google.subject` to `assertion.sub` (check with `gcloud iam workload-identity-pools providers describe
github-actions --workload-identity-pool=github --location=global --project=landscape-logics`), this grants it:

```sh
gcloud iam service-accounts add-iam-policy-binding ll-live-test@landscape-logics.iam.gserviceaccount.com \
  --project=landscape-logics --role=roles/iam.workloadIdentityUser \
  --member='principal://iam.googleapis.com/projects/604835957340/locations/global/workloadIdentityPools/github/subject/repo:bcarrick/landscapelogics:environment:live-test'
```

A new IAM binding can take a few minutes to apply.

`live/setup-test-user.mjs` sets up the test user idempotently (dry run unless `--apply`): it reuses an existing
account without touching its sign-in, or creates one with a fixed uid and no password, and adds `access/{email}`
with role member when it is missing.

Run it on a Mac (needs Service Account Token Creator on `ll-live-test` for your own account, or a token for it):

```sh
GOOGLE_ACCESS_TOKEN=... LL_LIVE_TEST_SERVICE_ACCOUNT=ll-live-test@landscape-logics.iam.gserviceaccount.com \
LL_LIVE_TEST_UID=... LL_LIVE_TEST_EMAIL=... LL_LIVE_APPCHECK_DEBUG_TOKEN=... node --test e2e/live/live.test.mjs
```

## Running it on a Mac

```sh
npm ci && npm ci --prefix e2e && npx --prefix e2e playwright install chromium
e2e/scripts/start-backend.sh                 # emulators + Studio dev server, seeds the test account
(cd e2e && npx playwright test studio/seed.spec.ts)
# Build Field in Debug for a simulator, install it, then:
maestro test e2e/maestro/field-to-studio.yaml --env EMULATOR_HOST=127.0.0.1 --env E2E_EMAIL=field-e2e@example.com --env PROJECT="E2E Garden TEST"
(cd e2e && FIELD_PLATFORM=ios npx playwright test studio/verify.spec.ts)
node e2e/scripts/emulator-data.mjs cleanup
```
