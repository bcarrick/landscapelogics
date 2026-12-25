# Landscape Logics for Apple TV — `LL TV (Gemini)`

Flagship **tvOS 18+ / Swift 6** Apple TV Showroom & Studio app for Landscape Logics (`landscape-logics` Firebase project / `app.landscapelogics.com`).

- **Display Name:** `LL TV (Gemini)`
- **Bundle ID:** `com.brettcarrick.landscapelogics.tv.gemini`
- **Top Shelf Extension:** `com.brettcarrick.landscapelogics.tv.gemini.topshelf`
- **App Group:** `group.com.brettcarrick.landscapelogics.tv.gemini`
- **Deep Link Scheme:** `lltv-gemini://` (`lltv-gemini://project/<id>`, `lltv-gemini://ambient`)
- **Development Team:** `G7Z6VGL633`

---

## Architecture

- **`apps/tv/Packages/LLTVCore`**: Swift 6 strict-concurrency library shared by both the main tvOS app and Top Shelf extension. Implements Firebase Auth REST, Google OAuth 2.0 Device Authorization Grant, multi-account Keychain persistence, App Check debug token exchange, Firestore REST decoding (`projects`, `chunks`, `clients`, `leads`, `fieldVisits`, `fieldSummaries`, `captures`, `shares`, `feedback`, `preferences/aiRouting`), Firebase Storage REST + in-memory `ZipReader`, Cloud Functions (`designGenerate`, `mapsKey`, `apiKeyStatus`, `aiLocalConfigStatus`, `testAiRouting`), `SmartDataCalculator`, `VisitNotes`, `PresentationFilter`, and the shared native catalog loader.
- **`apps/tv/LandscapeLogicsTV`**: Native tvOS 18+ SwiftUI app with dark botanical glass surfaces derived from `brand/`, Siri Remote ergonomics, 60fps downsampled image cache, layered `.brandassets` parallax icons, and Top Shelf wide banners.
- **`apps/tv/LandscapeLogicsTVTopShelf`**: Native `TVTopShelfContentProvider` extension showcasing recent projects and AI renders right on the Apple TV home screen.
- **Shared Native Catalogs**: Bundled automatically at build time from `apps/mac/Sources/GroundworkCore/Resources/{plants,items,materials,wall-presets}.json` (single source of truth via `npm run catalogs:native`).

---

## Zero-Friction Apple TV Sign-In

1. **Google OAuth 2.0 Device Authorization Grant (Primary):** Pass your Google Cloud TV/Limited Input OAuth credentials at build time (`LL_TV_OAUTH_CLIENT_ID` and `LL_TV_OAUTH_CLIENT_SECRET`), or stamp them via `xcodebuild` build settings. On launch, the Apple TV displays a large verification code and scannable QR code (`google.com/device`), polls for approval, exchanges the Google ID token into Firebase Auth for `landscape-logics`, verifies `access/{email}`, and persists the session in Keychain with automatic token refresh and multi-account switching.
2. **Companion Phone QR Handoff (Zero-Config LAN):** Built-in local Wi-Fi companion server (`http://<apple-tv-ip>:<port>/pair?code=...`) lets you scan a QR code on iPhone and pair directly into `landscape-logics` with zero TV keyboard input.

---

## Build, Test & Deploy via CLI

### 1. Run Swift 6 Unit Tests (`LLTVCore`)

```bash
swift test --package-path apps/tv/Packages/LLTVCore
```

Covers Firestore decoding (including real repo fixtures), Auth/Keychain multi-account token lifecycle, Google Device Flow state transitions, SmartData proposal/option calculations, Field walk-and-talk brief + numbered site photo mapping, and Client Presentation Mode filtering.

### 2. Regenerate Layered tvOS Brand Assets or Xcode Project (Optional)

```bash
swift apps/tv/scripts/generate-tv-assets.swift apps/tv/LandscapeLogicsTV/Assets.xcassets
python3 apps/tv/scripts/generate-xcodeproj.py
```

### 3. Build for Apple TV Device (`tvOS`)

```bash
xcodebuild \
  -project apps/tv/LandscapeLogicsTV.xcodeproj \
  -scheme LandscapeLogicsTV \
  -configuration Release \
  -sdk appletvos \
  -destination "generic/platform=tvOS" \
  -derivedDataPath apps/tv/.build/DerivedData \
  DEVELOPMENT_TEAM=G7Z6VGL633 \
  LL_TV_OAUTH_CLIENT_ID="${LL_TV_OAUTH_CLIENT_ID:-}" \
  LL_TV_OAUTH_CLIENT_SECRET="${LL_TV_OAUTH_CLIENT_SECRET:-}" \
  build
```

For an unsigned CI / verification build without provisioning profiles:

```bash
xcodebuild \
  -project apps/tv/LandscapeLogicsTV.xcodeproj \
  -scheme LandscapeLogicsTV \
  -sdk appletvos \
  -destination "generic/platform=tvOS" \
  -derivedDataPath /tmp/lltv-derived \
  CODE_SIGNING_ALLOWED=NO \
  build
```

### 4. Deploy Directly to an Apple TV with `xcrun devicectl`

Find your paired Apple TV's device identifier:

```bash
xcrun devicectl list devices
```

Install and launch `LL TV (Gemini)` side-by-side without overwriting other models' builds:

```bash
xcrun devicectl device install app \
  --device <APPLE_TV_DEVICE_ID> \
  apps/tv/.build/DerivedData/Build/Products/Release-appletvos/LandscapeLogicsTV.app

xcrun devicectl device process launch \
  --device <APPLE_TV_DEVICE_ID> \
  com.brettcarrick.landscapelogics.tv.gemini
```

---

## Repo Checks

From the repository root:

```bash
npm run features:check
npm run catalogs:native -- --check
```
