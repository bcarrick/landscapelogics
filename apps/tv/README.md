# Landscape Logics for Apple TV (Manus)

Native SwiftUI showroom app for tvOS 18+, isolated on branch `tv-manus`. Bundle identifier: `com.brettcarrick.landscapelogics.tv.manus`; display name: **LL TV (Manus)**; signing team setting: `G7Z6VGL633`.

## Build and test

From the repository root, with Xcode and Swift 6 installed:

```sh
cd apps/tv
swift test --scratch-path /tmp/lltv-swiftpm-build \
  --cache-path /tmp/lltv-swiftpm-cache \
  --config-path /tmp/lltv-swiftpm-config \
  --security-path /tmp/lltv-swiftpm-security

xcodebuild -project LandscapeLogicsTV.xcodeproj \
  -scheme LandscapeLogicsTV \
  -destination 'generic/platform=tvOS' \
  -derivedDataPath /tmp/lltv-derived-data \
  CODE_SIGNING_ALLOWED=NO build
```

### Verification status

On Xcode 27.3, `swift test` passed all 9 tests, and the unsigned generic tvOS `xcodebuild` completed successfully. The resulting app bundle was checked for its expected identifier and resources: 403 plants plus 13 containers, 220 objects, 270 materials, and the Landscape Logics brand mark. This verifies compilation and packaging only; no simulator or physical Apple TV install/sign-in was performed.

The app build phase bundles the current native catalogs from `apps/mac/Sources/GroundworkCore/Resources/{plants,items,materials}.json` and the brand mark from `brand/`. Regenerate native exports with `npm run catalogs:native` from the repository root before a build if Studio catalog data has changed. This app does not change or deploy those sources.

## Firebase setup

This app uses the existing `landscape-logics` Firebase project over Firebase Auth, Firestore REST, and Storage REST. Sign-in uses Google’s limited-input device authorization flow (code displayed on the TV) and exchanges the Google token with Firebase Auth; no password is entered on the TV. Firebase refresh tokens are stored in Keychain with device-only accessibility. Firestore paths remain account-scoped and reads are subject to the existing rules. Signing out clears the local session and account data.

Before real sign-in, register a **Google OAuth client for TVs / limited-input devices** and provide its client ID through the `LLTVOAuthClientID` Xcode build setting (or the matching Info.plist value). The desktop OAuth client is not a substitute. Do not use a service account, broaden Firestore/Storage rules, or deploy Firebase resources.

The AI call uses the existing `designGenerate` callable with the authenticated Firebase ID token and limited-use App Check exchange. Calls stay disabled unless a tvOS Firebase App ID and App Check debug token are supplied via `LLTVFirebaseAppID` and `LLTVAppCheckDebugToken`. This is deliberately fail-closed: the repository does not include an Apple TV Firebase App Check registration or production token, and this project does not register one. AI output is a written concept only; it does not claim to render or save a 3D design.

## Install and launch on an Apple TV

A connected, paired Apple TV appears in `xcrun devicectl list devices`. For a signed device build, first ensure the Apple Developer team has a tvOS provisioning profile for the bundle ID. Build with that team/profile available:

```sh
xcodebuild -project LandscapeLogicsTV.xcodeproj \
  -scheme LandscapeLogicsTV \
  -destination 'generic/platform=tvOS' \
  -derivedDataPath /tmp/lltv-device-data \
  DEVELOPMENT_TEAM=G7Z6VGL633 \
  CODE_SIGNING_ALLOWED=YES build

xcrun devicectl device install app --device <APPLE-TV-UDID> \
  /tmp/lltv-device-data/Build/Products/Debug-appletvos/LandscapeLogicsTV.app
xcrun devicectl device process launch --device <APPLE-TV-UDID> \
  com.brettcarrick.landscapelogics.tv.manus
```

For a simulator, use `-destination 'platform=tvOS Simulator,name=Apple TV 4K (3rd generation)'` (choose a runtime/device installed in Xcode), then use `xcrun simctl install` and `xcrun simctl launch`.

## Included experience

The app has a six-tab command center; account-scoped project, client, lead and Field visit reads; project media and reviewed Field summaries; homeowner share status/decision, feedback history and a QR handoff; a real catalog browser; client presentation filtering; a written AI concept action gated on Firebase App Check; an ambient photo showcase; account/AI-routing diagnostics; and remote/D-pad-friendly SwiftUI focus targets. It uses the existing Firebase and website contracts rather than writing cloud data.

The app needs network access after sign-in for live data, and remote project imagery is memory-cached. An Apple TV hardware install is optional for compilation/tests and requires a signing profile; `CODE_SIGNING_ALLOWED=NO` is the supported unsigned simulator/generic-build path.

## Scope limits

This showroom is not a replacement for the Studio editor: site plans/aerials are not rendered as an editable scene on TV. Field visit records and reviewed summaries are read, and a photo is shown beside a brief only when both contain the same explicit photo number; Field ZIP import is not implemented. Homeowner decisions remain on the existing secure web proposal page opened by QR—the TV app displays status and feedback but does not submit homeowner decisions. AI currently returns written concept text, not a generated or saved 3D render. A Top Shelf extension and layered `.brandassets` icon are not included. Google limited-input OAuth and Firebase tvOS/App Check registrations are prerequisites for live sign-in/AI and have not been provisioned or end-to-end tested.
