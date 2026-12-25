# LandscapeLogics TV

Apple TV (`tvOS 18+`) Studio and Client Showroom for the `landscape-logics` Firebase project. This build uses slug `mai`, bundle ID `com.brettcarrick.landscapelogics.tv.mai`, and display name `LL TV (MAI)`.

## Build

Requires Xcode 27 (or later) and the tvOS 18+ SDK.

```bash
cd apps/tv
xcodebuild -project LandscapeLogicsTV.xcodeproj \
  -scheme LandscapeLogicsTV \
  -configuration Debug \
  -destination 'generic/platform=tvOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

For the device:

```bash
xcodebuild -project LandscapeLogicsTV.xcodeproj \
  -scheme LandscapeLogicsTV \
  -configuration Debug \
  -destination 'generic/platform=tvOS' \
  DEVELOPMENT_TEAM=G7Z6VGL633 \
  build
```

## Tests

```bash
xcrun simctl list devices tvOS
xcodebuild -project LandscapeLogicsTV.xcodeproj \
  -scheme LandscapeLogicsTV \
  -destination 'id=<TVOS_SIMULATOR_IDENTIFIER>' \
  CODE_SIGNING_ALLOWED=NO test
```

Tests cover typed Firestore decoding, secure session storage, proposal math, Field brief/photo mapping, and presentation filtering.

## Install on Apple TV

After a device-signed build, locate the product in DerivedData and install it:

```bash
xcrun devicectl list devices
xcrun devicectl device install app \
  --device <APPLE_TV_IDENTIFIER> \
  "$HOME/Library/Developer/Xcode/DerivedData/<BUILD>/Build/Products/Debug-appletvos/LandscapeLogicsTV.app"
```

Pair Apple TV in Xcode's Devices & Simulators window first. Do not commit signing profiles.

## Sign-in and data

Google Device Authorization displays a QR code and short code; the companion browser exchanges a Google identity token for the existing Firebase account. Refresh and access tokens are stored only in Keychain. The app reads the existing account-scoped Firestore and Storage REST paths and calls `designGenerate`, `mapsKey`, and `aiLocalConfigStatus` using the existing callable contracts.

The TV app polls account collections every 30 seconds, so homeowner approvals, new website leads, Field visits, project media and proposal changes stay live without changing Firestore rules. Presentation Mode is UI-only and never removes or edits shared project data.

## Shared assets

`App/Assets.xcassets` contains the tvOS parallax icon, launch image and Top Shelf art derived from `brand/`. `App/Catalog` is copied from the generated native catalogs used by the Mac app:

```bash
cp ../mac/Sources/GroundworkCore/Resources/plants.json App/Catalog/
cp ../mac/Sources/GroundworkCore/Resources/items.json App/Catalog/
cp ../mac/Sources/GroundworkCore/Resources/materials.json App/Catalog/
```

Regenerate the sources with `npm run catalogs:native` at repository root; then refresh these files.

## Platform scope

tvOS is a presentation and command-center client. It does not replace desktop 2D/3D authoring, drawing aids, construction-sheet authoring, or Field data collection. Those capabilities surface as synced plans, aerials, catalogs, takeoffs, renders, videos, briefs and proposals. See [feature-parity.md](feature-parity.md).
