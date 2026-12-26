# Landscape Logics Field

This app lives in the landscapelogics monorepo as `apps/field`. It serves two things:

- **Landscape Logics Field**, the site-visit app for phones: `src/field`, `field.html`, the native `ios/` (SwiftUI) and `android/` (Android Views) projects, which sit in Capacitor's project layout, and the Node `server/`. It also runs in the browser as an installable web app.
- **Field's copy of Studio**, with the `field` edition (`edition.tsx`): projects stay in the browser, Field visits start switched on, and nothing needs sign-in. Studio itself is the shared `packages/studio`, with the web app's platform layer (`apps/web/platform.ts`).

Run `npm install` once at the top of the monorepo, then the commands below from this folder. Paths below that start with `src/`, other than `src/field`, are in `packages/studio`. Studio's features, Property Capture, the assistants and the release overview are described in the [main README](../../README.md).

## Run Field's Studio

```bash
npm run dev
```

Open http://localhost:5178 (the same port as the web app, so run one at a time). It opens without sign-in, which makes it the quickest way to try a Studio change. `npm run build` writes `dist/`, and `npm run build:single` a single self-contained `index.html`.

## Landscape Logics Field

Landscape Logics Field is the mobile companion to Landscape Logics Studio. It includes a browser-installable web app and native iOS (SwiftUI) and Android (Android Views) apps, whose screens don't use a WebView. Both native apps use platform location, compass/tilt motion, camera, audio, offline English speech transcription, and system share sheets to export and sync the Landscape Logics visit ZIP.

The full-capture ZIP and its cloud record are specified in [docs/field-visit-package.md](docs/field-visit-package.md). `npm run test:package` checks the sample packages from iOS and the web app against it; add `-- <visit.zip>` to check any other package, such as one exported from an Android phone. A full capture includes the downloaded offline job pack (`job-pack.json`) and all referenced raster maps, and can be up to 200 MB.

### Run and test locally

Use Node 22 or later. After `npm install` at the top of the monorepo, from this folder:

```sh
npm run field:assets
npm run typecheck
npm run build
npm start
```

Open `http://127.0.0.1:5180/field/` on the development Mac. The practice visit uses fictional map geometry and works without a connected server. Use **Field settings → Appearance** to choose any of the six Studio themes. The choice is stored locally on the device and never blocks capture; when the browser already has a signed-in Studio account, the shared account preference also follows that Google account across Studio devices. For a real property, approve location or search by address, open the matching parcel, and download its job pack under **Job pack**. The browser app downloads its English model separately there. The native apps bundle the model.

Field visits and downloaded job packs are isolated in IndexedDB by the verified Google account UID. While signed out, new records go into an explicit unowned space. Signing in or switching accounts immediately clears the visible list and loads only that account's records. Legacy visits from older Field builds remain available only in the signed-out space: **Field settings → Google account** reports how many can be claimed and requires a confirmation before copying them to the signed-in account. The claim never runs automatically, and practice visits remain unowned. The locally saved appearance choice is separate from visit ownership.

iPhone users install the browser version from Safari’s **Share → Add to Home Screen**. Android users install it from Chrome’s **Install app** menu. Serve it over trusted HTTPS for installation and on-device capture outside localhost. The offline pack uses the public 2023 NYS orthoimagery service for Monroe County, approximately 12-inch resolution, and USGS 3DEP bare-earth elevation. Esri imagery is an online layer. GPS accuracy is shown in the field app. Record tape measurements for dimensions that need higher precision.

### 3D views of the property

In a visit's **Job pack → 3D views**, the native apps take 3D views of the property for the design, landscape first: wide views of the lot and its trees, then the yard from above, then the house. They go into the visit ZIP under `3d-orbit/`, in `metadata.json` (`images` with kind `orbit`, and `fieldVisit.views3d`) and in `context.md`.

- **Google 3D (iPhone and Android)**: Google Photorealistic 3D Tiles, 16 views. Sign in with Google under **Field settings → Landscape Logics cloud sync**; each capture then gets the Google Maps key from the `mapsKey` Cloud Function (`apps/web/functions`) and keeps it in memory for that capture only. Each capture is one billed request (1,000 a month are free). The views are drawn by `google3d.html` (`src/field/google3d/`, the same renderer as Studio's Property Capture), which `npm run build:native` (or `npm run build:google3d`) builds into `dist-native/` and copies into the iPhone app's `Google3D` folder; Android's Gradle build copies it from `dist-native/`. On iPhone, the App target's `Build Field's engine page` phase (`scripts/ios-engine-page.sh`) also builds it when it's missing or out of date, so a plain Xcode build includes it, and the build stops if it can't. The same page also writes the phones' visit packages (context.md, metadata.json, zones.geojson and the design) with the web app's code (`visitPackageText` in `src/field/files.ts`), so a phone build needs it to export or sync visits too.
- **Apple Maps 3D Flyover (iPhone)**: MapKit snapshots, free and without a key. Where Apple has no 3D coverage they are satellite imagery draped on terrain, and `context.md` says to check.

Keep the phone on the Job pack screen while the views are taken (a minute or two): the screen stays on, and the phone pauses a hidden web view.

### Capture a property (iPhone and Android)

**Capture a property** on the home screen runs Studio's Property Capture on the phone: pick the property by GPS, street address or coordinates and tap **Start capture**. It gathers the same aerials, maps and parcel, Street View and Google 3D views as Studio (`runPropertyCapture` in `packages/studio`), drawn in `google3d.html` (`src/field/capture/run.ts`), with the same stages on screen as Studio's capture dialog. Keep Field on the capture screen until it finishes (a few minutes); the screen stays on. Google's sources need the sign-in under **Field settings** (the `mapsKey` Cloud Function); without it the capture skips them.

When it finishes, tap **Take on-site photo** to add photos of the yard as it is today. Each keeps the phone's GPS fix, compass heading and look-down angle, and its time and optional note. They go into the capture as `onsite/onsite_NN_hHHH.jpg`, first in `metadata.json` (source `field`, `onsite: true`) and under **On-site photos** in `context.md`, which tells the AI to trust them over the map sources.

Signed in, each capture saves to the account in the same place as Studio's saved captures (`fieldArchivePlan` in `packages/studio/src/gis/fieldCapture.ts`): files under `users/{uid}/captures/{captureId}/{captureId}/` in Storage with `capture-manifest.json`, and the record at `users/{uid}/captures/{captureId}` in Firestore. Studio's **Capture data** panel finds it on any project at the same address. Adding or removing an on-site photo saves it again, uploading only what changed; a capture that couldn't be saved retries when the connection returns. Captures are kept on the phone (iPhone: Application Support/native-field/captures; Android: app files/captures) until **Remove from phone**.

### Walk and talk

On a visit's **Notes** tab, **Start walk and talk** records while the crew walks the yard and talks about what they see. **Take photo** ends the stretch of talk and opens the camera, and what was said goes with that photo; the recording then carries on until **End walk**. Each stretch is saved as a voice memo note (with `walkId` and `photoId`, `src/field/walk.ts`) and transcribed offline in the background, so it works with no signal. The photo list shows the words under each photo, and the visit package adds a **Walk and talk** section to `context.md` and the design's notes, which Studio's AI proposal options start from. Same on iPhone (`FieldStore.swift`) and Android (`MainActivity.java`).

### Sync visits to the Landscape Logics cloud

Sign in to the same Google account as the Landscape Logics web app in **Field settings**. In a regular visit’s **Job pack → Handoff**, optionally choose **Link CRM project**, then tap **Finish & sync**. Use **Sync visit to Studio** to upload without closing the visit. A queued visit stays on the phone and retries when the connection returns or the app reopens. Only that account can upload a visit already queued for it. Practice visits can be exported for training.

On the Landscape Logics website, open **Field visits** with the same account to review the inbox and open a shared design. Full visit ZIPs are stored privately in Firebase Storage, and Firestore tracks the latest successful revision under `users/{uid}/fieldVisits/{visitId}`. Cloud Storage requires billing-linked Blaze plus a provisioned bucket and deployed Storage and Firestore rules. The standard mobile app does not need a server address or a team key for this flow.

### Use an existing self-hosted visit inbox

Run one Node server with `GW_FIELD_KEY` set to a random secret of at least 24 characters and `GW_FIELD_DATA` set to a persistent private directory outside `dist`. By default the server binds to `127.0.0.1:5180`. For use from phones, place it behind your HTTPS reverse proxy, or supply `GW_TLS_CERT` and `GW_TLS_KEY` and bind to the intended interface using `GW_HOST`. The server must be reachable by the phone and Studio, including from outside the shop when field sync is needed. Share the key only with your crew. The inbox stores the latest two uploaded revisions per visit. Server operators control access to the data directory and handle removal and backups there.

On the native app, enter the same HTTPS origin and team key under **Field settings**. In Studio, open **Field Visits → Sync inbox** and enter the key. Visits queue locally and retry when connectivity returns while Field is active or when the app next opens. A practice visit is excluded from automatic sync. Using **Export visit ZIP** also works without a team server.

The Studio inbox accepts the synced visit or a saved ZIP. Choose an existing georeferenced project or create a new design. A repeat import of the same visit refreshes its objects, camera views, field checklist, and project photos. The desktop Landscape Logics app can open the included `.landscapelogics` design. The ZIP also contains `metadata.json`, `context.md`, `zones.geojson`, any field photos, audio memos and 3D views, and the downloaded `job-pack.json`, raster maps and elevation grid. The context summarizes the visit notes, checklist, zones and photos for people and AI tools. The Studio proposal editor can include the imported checklist in the client PDF. Packages are limited to 200 MB; their expanded contents are limited to 400 MB.

### Build the native test versions

- **iOS (SwiftUI)** — Open `ios/App/App.xcodeproj` in Xcode, choose the `App` scheme and an iPhone simulator, then Run. For your own iPhone, connect and trust the device, enable Developer Mode under **Settings → Privacy & Security → Developer Mode**, and choose your Apple Account’s team under **Signing & Capabilities**. Xcode supports free personal-device testing. For TestFlight and store distribution, use a team enrolled in the Apple Developer Program. The development bundle ID is `app.groundwork.field`. Confirm the publisher and final bundle ID before creating a store record.
- **Android (Native Views)** — Run `npm run field:assets` once from the project root so `public/field/speech/en-us.model` is present, then open `android/` in Android Studio with Java 21 and Android SDK 36. Run on an emulator or on a USB-debugging device. For the command line, `./gradlew :app:assembleDebug` from `android/` builds without a Maps key and uses the local offline fallback. To enable Google satellite imagery locally, optionally export `GW_ANDROID_MAPS_API_KEY` before the Gradle command; see [the Android key setup](android/README.md) for the build-time injection and required package/SHA-1 restrictions. The release workflow always requires that key secret and fails instead of publishing the fallback. To prepare a Play upload, create an upload keystore in Android Studio and generate a signed Android App Bundle. The Gradle alternative is to set `GW_ANDROID_STORE_FILE`, `GW_ANDROID_STORE_PASSWORD`, `GW_ANDROID_KEY_ALIAS`, and `GW_ANDROID_KEY_PASSWORD` outside the repo and run `./gradlew :app:bundleRelease`. Keep the upload key and Maps key backed up and never commit either. Confirm the application ID `app.groundwork.field` before the first Play upload.

## Releases

Pushing a `field-vMAJOR.MINOR.PATCH` tag runs [the Field release workflow](../../.github/workflows/release-field.yml). The workflow stops unless the tag version exactly matches Android's `versionName` and every iOS `MARKETING_VERSION`, and tagged releases stop before building if any Android upload signing secret or `GW_ANDROID_MAPS_API_KEY` is absent. It runs the web/native checks, syncs Capacitor for Android and iOS, signs Android with the upload key, signs iOS when its secrets are set, and publishes one [GitHub Release](https://github.com/bcarrick/landscapelogics/releases) (releases before the move, tagged `v*`, are in the archived landscapelogics-mobile-app repo) containing:

- `LandscapeLogics-Field-<version>.aab` for Google Play upload
- `LandscapeLogics-Field-<version>.apk`, signed and directly installable
- `LandscapeLogics-Field-<version>.ipa`, signed for the supplied provisioning profile (only when the Apple secrets are set)

Android upload signing is required for tagged releases, so a release always has `LandscapeLogics-Field-<version>.apk` and `.aab`, not a debug-signed fallback. A manual workflow run without upload signing secrets intentionally produces `LandscapeLogics-Field-<version>-debug.apk`; it requires the stable Firebase-registered debug keystore and will fail before Gradle runs if that secret or the Maps key is absent. Without the Apple secrets, which need a paid Apple Developer Program membership, the manual or tagged build keeps the existing unsigned `LandscapeLogics-Field-<version>-unsigned.ipa`. An iPhone won't install it as is: re-sign it with a free Apple ID (for example with a sideloading tool), or install from Xcode with a free Apple ID; either way the app runs for 7 days before it needs reinstalling.

For workflow builds, configure `GW_ANDROID_MAPS_API_KEY` as an encrypted repository secret in **Settings → Secrets and variables → Actions**. Tagged releases require all four Android upload signing secrets. Manual debug runs instead require `GW_ANDROID_DEBUG_KEYSTORE_BASE64`:

| Secret | Value |
|---|---|
| `GW_ANDROID_MAPS_API_KEY` | Required for every Android release artifact, signed or debug. Google Maps SDK for Android key restricted to package `app.groundwork.field` and both the release and debug SHA-1 fingerprints; include the Play app-signing SHA-1 too for Play-installed builds. |
| `GW_ANDROID_KEYSTORE_BASE64` | Base64-encoded Android upload keystore |
| `GW_ANDROID_STORE_PASSWORD` | Keystore store password |
| `GW_ANDROID_KEY_ALIAS` | Upload key alias |
| `GW_ANDROID_KEY_PASSWORD` | Upload key password |
| `GW_ANDROID_DEBUG_KEYSTORE_BASE64` | Required for manual builds that intentionally omit upload signing. Base64-encoded debug keystore (`~/.android/debug.keystore`) whose SHA-1 is registered in Firebase, so the debug-signed APK can use Google sign-in. A missing key stops the workflow before the build. |
| `GW_IOS_DISTRIBUTION_P12_BASE64` | Base64-encoded Apple Distribution `.p12` |
| `GW_IOS_DISTRIBUTION_P12_PASSWORD` | Password for that `.p12` |
| `GW_IOS_PROVISIONING_PROFILE_BASE64` | Base64-encoded App Store or ad-hoc profile for `app.groundwork.field` |

The iOS certificate and profile must belong to team `G7Z6VGL633`, and the profile's bundle identifier must be `app.groundwork.field`. Encode a signing file without line wrapping, for example:

```sh
base64 < path/to/signing-file | tr -d '\n'
```

The workflow passes the Maps key to Gradle at build time for manifest injection, decodes signing files only into the runner's temporary directory, and removes signing files without uploading them. Never commit a keystore, `.p12`, provisioning profile, password, decoded profile plist, or Google Maps key.

To publish, first update and commit the native versions and build numbers as needed, then create and push an exact semantic version tag:

```sh
git tag field-v0.2.0
git push origin field-v0.2.0
```

To get an installable APK without tagging, run the workflow manually on `main` (**Actions → Release · Field → Run workflow**). That run replaces the `field-latest` prerelease, whose assets are the newest APK and IPA. A manual run on another branch only leaves the files as run artifacts for 7 days.

The signed AAB is for Google Play and is not directly installable. The signed APK can be downloaded from GitHub Releases and sideloaded after allowing installs from the relevant Android source. An IPA can only be installed by devices authorized by an ad-hoc profile; an App Store profile's IPA must go through TestFlight or the App Store instead. This workflow creates release files but does not upload them to Google Play or App Store Connect.

### Enable AI note summaries on iOS and Android

In the native app, sign in with Google under **Field settings → Landscape Logics cloud sync**, save a note or transcript, then choose **Notes → Summarize notes with AI → Send to Gemini**. The app sends the saved text in the selected scope to the `summarizeNotes` Cloud Function (`apps/web/functions`), which checks the sign-in and the access list, applies per-person limits, and calls Gemini on Vertex AI (paid terms: Google doesn't use the notes to train its models). **Whole property** includes the notes filed at the property level. Choose a zone to summarize its notes. The result opens as a draft you can review and copy. The app holds no Gemini key; the function picks the model, `gemini-3.1-flash-lite` (single source: `ai-model.txt`; `npm run check:ai-model` verifies the function and this file).

1. Register an Apple app and an Android app in the data Firebase project (`landscape-logics`) with the identifier `app.groundwork.field` used by both builds, and deploy the functions as `apps/web/functions/README.md` describes.
2. Save the Apple configuration as `ios/App/App/Firebase/GoogleService-Info.plist` and the Android configuration as `android/app/google-services.json`, then rebuild. Builds without a local registration omit the AI action and can still capture and export visits.
3. Run a Debug build on each platform (Android testers get an App Distribution build that uses the debug provider too: the `internal` build type on tagged releases, the debug APK on manual runs), sign in, save a fictional note, and try a summary to print the App Check debug token. Look in the Xcode console or Android Logcat. If the iOS token does not appear, add `-FIRDebugEnabled` under the Xcode scheme’s Run arguments. Register each token under **App Check → Apps → Manage debug tokens**. Keep debug tokens private. Until `ENFORCE_APP_CHECK` is turned on, the functions log an unverified call and still answer it. [App Check debug provider (Android)](https://firebase.google.com/docs/app-check/android/debug-provider) · [(Apple)](https://firebase.google.com/docs/app-check/ios/debug-provider)
4. For release, register the Apple app for **App Attest** with the production Apple team and configure **Play Integrity** with the Android app-signing SHA-256 certificate. Play Integrity only vouches for an app installed from Google Play, so the `release` build passes it only once it comes from a Play track (internal testing is enough); a sideloaded or App Distribution copy of it fails. That's why App Distribution gets the `internal` build. Verify summaries on a signed physical iPhone build and a Play-installed release Android build before turning on enforcement. [App Attest setup](https://firebase.google.com/docs/app-check/ios/app-attest-provider) · [Play Integrity setup](https://firebase.google.com/docs/app-check/android/play-integrity-provider)

### Use web CRM context on a phone

Use the **same Firebase project as the signed-in Landscape Logics web app** for the native registration files. In the native app choose **Notes → Summarize notes with AI → Add CRM context**, sign in with the same Google account, and select the project. The picker shows the synced project name, address, and option label when available. Review the linked client’s **Client Notes & Wish List** and the project’s **open change requests** before sending them to Gemini with any saved notes in the current scope.

- **iOS** — Create the ignored file `ios/App/Firebase.local.xcconfig` with `GW_IOS_GOOGLE_URL_SCHEME = <REVERSED_CLIENT_ID from GoogleService-Info.plist>`, using the actual value without brackets or quotes. Rebuild. [Google sign-in for iOS](https://firebase.google.com/docs/auth/ios/google-signin)
- **Android** — Add the SHA-1 fingerprints of the signing certificates used for testing and distribution to the Android Firebase registration (the release workflow prints each APK's SHA-1 in its log; for a Play-installed build, also add the Play app-signing SHA-1 from Play Console), then download a fresh `google-services.json` containing the OAuth client configuration. Rebuild. [Google sign-in for Android](https://firebase.google.com/docs/auth/android/google-signin)
- **Access and verification** — Use an existing account with Landscape Logics web access and a project already synced to Firestore. With a fictional project and two different Google accounts, confirm only the owning account can open the project, only the wish list and open requests appear in the preview, and **Send to Gemini** remains an explicit choice. The native apps use the web app’s existing account-level Firestore access rules.

To sync a reviewed draft back, keep the CRM project selected, generate a draft, edit the text and choose **Save reviewed summary**. Saving requires a connection. Refresh the matching web project once its **Reviewed field summaries** section has been deployed. Firestore stores each reviewed summary under `users/{uid}/projects/{projectId}/fieldSummaries/{summaryId}`. The document ID is a UUID and the fields are `schemaVersion: 1`, `text: string`, `visitId: string`, and `reviewedAt: Timestamp` (server assigned). The mobile app reuses the same ID when retrying and checks that the project still exists.

### From first phone test to store release

Landscape Logics isn't in the paid Apple Developer Program today, so iPhones use the unsigned IPA or a free-Apple-ID install from Xcode (7 days at a time). These steps are for when the app goes to the stores.

1. **Test the candidate on iPhone and Android.** Use a public or test property. Allow and deny individual permissions, download a pack, enable airplane mode, close and reopen Field, then draw a measured edge, capture a photo, and record and transcribe a memo. Compare the compass direction, tilt, and GPS accuracy against observations on each handset. Restore connectivity and confirm the visit imports to Studio. Reimport it to check that the zone and photo count stays stable. Record the device, OS, build, expected result and actual result for each failure.
2. **Choose the publisher and create the store accounts.** Apple charges **US$99 per year** for the Developer Program. Google Play charges **US$25 once** to register. That is **US$124 in the first year** if you use both. Hosting for the private sync service is separate. Pick individual or organization enrollment based on who should own and appear as the publisher. Apple organization enrollment requires a legal entity and, in most cases, a D‑U‑N‑S number. [Apple enrollment](https://developer.apple.com/help/account/membership/program-enrollment/) · [Google Play registration](https://support.google.com/googleplay/android-developer/answer/6112435)
3. **Ship a private beta before requesting production review.** For Apple, create the App Store Connect record, select the enrolled signing team in Xcode, archive for iOS, then use **Distribute App → App Store Connect**. Assign the processed build to an internal TestFlight group. Use external TestFlight after its review if testers are outside your team. In Play Console, create the app, turn on Play App Signing, upload the signed `.aab` to **Internal testing**, and share the tester opt-in link with the invited testers. New Google Play personal accounts generally need a closed test with **12 opted-in testers for 14 continuous days**, followed by an application for production access. [TestFlight](https://developer.apple.com/testflight/) · [Google Play testing requirements](https://support.google.com/googleplay/android-developer/answer/14151465) · [Android app signing](https://developer.android.com/studio/publish/app-signing)
4. **Prepare the listing and review access.** Start with the name **Landscape Logics Field** and the description **Map landscape site visits, capture tagged photos and voice notes, and bring field observations into Landscape Logics Studio.** Capture screenshots on the tested native builds using the practice visit. Add a publisher support URL and serve `/privacy.html` at the launch HTTPS origin. Review the privacy text with the actual server operator and publish the exact policy, support, and retention details for that deployment. Complete App Privacy and Play Data safety based on the release’s actual collection, including optional precise location, photos, audio, and notes sent to a paired server. Give reviewers the practice workflow and a separate demo server key if sync is part of review. Confirm both age-rating questionnaires and current screenshot requirements in the consoles. [Apple App Privacy](https://developer.apple.com/app-store/app-privacy-details/) · [App Store screenshots](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications) · [Google Play Data safety](https://support.google.com/googleplay/android-developer/answer/10787469)
5. **Review, then choose the release date.** Increment the native build number or Android version code on every upload. For the first release, use Apple’s manual release option. On Play, publish a reviewed production release after checking the listing, target regions, and access requirements. Record the version and retain the signed artifacts locally. The iOS project uses the installed Xcode 27 SDK and the Android project targets API 36. Recheck the current store requirements when ready to upload. [Apple SDK requirements](https://developer.apple.com/support/upcoming-requirements/requirement-20260428a) · [Google Play API requirements](https://support.google.com/googleplay/android-developer/answer/11926878)

Browser regression test after building and starting a local server with a test team key. Install Playwright browsers on the development machine, then run `node tests/field-browser.mjs` with `GW_PLAYWRIGHT` pointing to Playwright’s `index.mjs`, or make `playwright` available to the project. The test uses synthetic parcel and imagery fixtures.

Use the same browser setup for `node tests/field-appearance.mjs`. To check speech without a microphone, set `GW_SPEECH_FIXTURE` to an English WAV that contains “patio” or “drainage” and run `node tests/field-speech.mjs`.
