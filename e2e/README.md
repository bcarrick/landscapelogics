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

- **AI note summaries and the AI designer**: they call Gemini through Cloud Functions, which cost money and need App Check.
- **Google 3D views and job-pack map downloads**: they need a real Maps key and outside imagery services.
- **Voice memos**: emulators and simulators have no microphone.
- **Photos on iOS**: the simulator has no camera; the Android job covers photos.
- **The Mac and Windows Studio apps**: they share Studio's code and the same visit reader, but there is no free
  hosted way to drive them; check them by hand.
- **Production itself**: see below.

## Testing against production (not set up)

A smoke test against app.landscapelogics.com would need a real account that the test can sign in as without Google's
sign-in page, which means a service-account key or a custom-token signer stored as a GitHub Actions secret
(repository Settings > Secrets and variables > Actions), plus an App Check debug token. Neither is added; production
rules and App Check stay as they are.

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
