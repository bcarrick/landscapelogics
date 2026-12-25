# LL TV (Grok)

Landscape Logics for Apple TV (`tvOS 18+`). This is Grok's bake-off build: bundle ID `com.brettcarrick.landscapelogics.tv.grok`, display name **LL TV (Grok)**, so it can sit beside other models' installs on the same Apple TV.

The app talks to the live `landscape-logics` Firebase project over REST (Auth, Firestore, Storage, Cloud Functions). It does not ship Gemini or Maps keys. It does not change Firestore or Storage rules.

GroundworkCore is macOS-only (`platforms: [.macOS(.v15)]`), so this target cannot link that package. Catalogs are the same JSON files `npm run catalogs:native` writes for the Mac (`Resources/Catalog`). Collection paths, unread rules, share URLs, `designGenerate`, `mapsKey` and `aiLocalConfigStatus` match `apps/mac/Sources/GroundworkCore` and `apps/web`.

## Sign-in

The living-room flow is Google OAuth 2.0 Device Authorization Grant: a short code plus a QR code. The Google ID token is exchanged with Firebase Auth (`accounts:signInWithIdp`), stored in the Keychain, and refreshed automatically.

Google device flow needs an OAuth client of type **TVs and Limited Input devices** in the `landscape-logics` Google Cloud project. Stamp it at build time:

```bash
export LL_TV_OAUTH_CLIENT_ID='….apps.googleusercontent.com'
export LL_TV_OAUTH_CLIENT_SECRET=''   # only if that client has a secret
```

Without those variables the app still builds and tries the existing desktop client ID. If Google rejects device flow for that client, create the TV client and rebuild.

App Check uses a per-install debug token (same pattern as the Mac). Copy it from Settings and register it under Firebase console → App Check → the web app → Manage debug tokens.

## Build on a Mac

Xcode 16 or later, tvOS 18 SDK. Team `G7Z6VGL633`.

```bash
cd apps/tv
# optional: regenerate the committed project after adding files
python3 scripts/generate-xcodeproj.py
# or: xcodegen generate

xcodebuild \
  -project LandscapeLogicsTV.xcodeproj \
  -scheme LandscapeLogicsTV \
  -destination 'generic/platform=tvOS' \
  -configuration Release \
  -derivedDataPath build \
  DEVELOPMENT_TEAM=G7Z6VGL633 \
  LL_TV_OAUTH_CLIENT_ID="$LL_TV_OAUTH_CLIENT_ID" \
  LL_TV_OAUTH_CLIENT_SECRET="$LL_TV_OAUTH_CLIENT_SECRET" \
  build

xcodebuild \
  -project LandscapeLogicsTV.xcodeproj \
  -scheme LandscapeLogicsTV \
  -destination 'platform=tvOS Simulator,name=Apple TV 4K (3rd generation)' \
  -configuration Debug \
  test
```

## Install on Brett's Family Room Apple TV

Pair the Apple TV in Xcode once, then:

```bash
xcrun devicectl list devices

xcodebuild \
  -project apps/tv/LandscapeLogicsTV.xcodeproj \
  -scheme LandscapeLogicsTV \
  -destination 'generic/platform=tvOS' \
  -configuration Release \
  -derivedDataPath apps/tv/build \
  DEVELOPMENT_TEAM=G7Z6VGL633 \
  build

xcrun devicectl device install app \
  --device '<Apple TV identifier or name>' \
  apps/tv/build/Build/Products/Release-appletvos/LandscapeLogicsTV.app
```

## Remote

- Tab bar: Home, Catalog, Showroom, Settings
- Play/Pause: Ambient Showroom
- Menu/Back: leave Studio, gallery inspector, or Showroom
- Siri Remote dictation: Home and Catalog search

## Assets

Layered App Icon, Top Shelf banners and launch art are generated from `brand/` geometry:

```bash
python3 apps/tv/scripts/make-assets.py
```
