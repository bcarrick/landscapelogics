# Landscape Logics Field for Android

## Google Maps key

The native map uses the Google Maps SDK for Android in satellite mode. Supply a
Google **Maps SDK for Android** API key at build time:

```sh
export GW_ANDROID_MAPS_API_KEY='...'
./gradlew :app:assembleDebug
```

The same value can be supplied as a Gradle property with
`-PGW_ANDROID_MAPS_API_KEY='...'`. Gradle injects it into the built manifest as
`com.google.android.geo.API_KEY`; it is never read from or written to
application storage. No key or placeholder key is committed. The value is
necessarily packaged in the APK/AAB manifest so the Android SDK can use it.

Restrict the key to an Android app in Google Cloud, with package
`app.groundwork.field`, the **Maps SDK for Android** API, and both the release
and debug SHA-1 fingerprints (also include the Play app-signing SHA-1 for
Play-installed builds). Do not use an unrestricted, browser, or server key.

Local development remains optional: a debug build without the variable is
installable and shows the native offline plan/vector map with an explanation
that satellite imagery is unavailable. Field's release workflow does not allow
that fallback. Both its signed release and debug-signed artifact paths require
the `GW_ANDROID_MAPS_API_KEY` repository secret and fail with a clear error
before producing an artifact when it is absent. Field's ephemeral Cloud
Function `mapsKey` flow remains separate and is used for Google 3D capture; it
cannot satisfy the Android SDK's manifest-key requirement.

## Account preferences and visit packages

Studio's six appearance themes are stored per Firebase account at
`users/{uid}/preferences/studio`. Field keeps an account-bound local cache,
uses Firestore's persistent offline queue and listener, and applies the newest
`modified` record after an account switch or reconnect. Locally created visits
are owned by only the currently verified account; visits created while signed
out remain explicitly unowned and are never claimed automatically. Ownerless
visits from before ownership was enabled are marked as legacy-claimable. They
stay out of normal account lists: while signed out, Field shows them in a
separate Local legacy section for manual export only and never syncs them.
While signed in, Field settings shows the claimable count and requires an
explicit **Claim N legacy visits for <email>** action before assigning and
queueing those visits for that account.

Visit ZIP exports and cloud handoffs include the shared writer's photos, audio,
3D views and map capture media, with a 200 MB package limit. Relative media
paths are restricted to Field's private media folders.

## Test and build

From this directory, with the Field speech assets prepared by
`npm run field:assets` in `apps/field`:

```sh
./gradlew :app:testDebugUnitTest
./gradlew :app:assembleDebug
```
