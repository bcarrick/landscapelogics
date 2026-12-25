# Landscape Logics for Apple TV

The studio hub and client showroom for an Apple TV 4K on tvOS 18 or later. It signs in to the live `landscape-logics` Firebase project and reads the same projects, leads, Field visits and homeowner links as the web, Windows, Mac and Field apps.

- Display name `LL TV (Claude)`, bundle ID `com.brettcarrick.landscapelogics.tv.claude`, team `G7Z6VGL633`
- Swift 6, SwiftUI and SceneKit, no third-party packages

## One-time setup: Google sign-in

Google only gives TV sign-in codes to an OAuth client of type **TVs and Limited Input devices**. None of the client IDs already in this repo is one.

1. In Google Cloud Console, open the `landscape-logics` project, then **APIs & Services → Credentials → Create credentials → OAuth client ID → TVs and Limited Input devices**.
2. In Firebase Console, open **Authentication → Sign-in method → Google → Whitelist client IDs from external projects** and add the new ID if sign-in reports an audience mismatch.
3. `cp Config/Secrets.example.xcconfig Config/Secrets.xcconfig` and fill in the ID and secret. Git ignores the copy.

Without this the app builds and runs, and the sign-in screen says what's missing.

## Build

From `apps/tv`, with Xcode 26 or later. `-derivedDataPath` keeps build output out of the repo.

```sh
# Simulator
xcodebuild -project LLTV.xcodeproj -scheme LLTV -destination 'generic/platform=tvOS Simulator' -derivedDataPath /tmp/lltv build

# Apple TV
xcodebuild -project LLTV.xcodeproj -scheme LLTV -configuration Release -destination 'generic/platform=tvOS' \
  -derivedDataPath /tmp/lltv -allowProvisioningUpdates build
```

## Install on an Apple TV

Pair it first: on the TV, **Settings → Remotes and Devices → Remote App and Devices**; in Xcode, **Window → Devices and Simulators**.

```sh
xcrun devicectl list devices
xcrun devicectl device install app --device <identifier> /tmp/lltv/Build/Products/Release-appletvos/LLTV.app
xcrun devicectl device process launch --device <identifier> com.brettcarrick.landscapelogics.tv.claude
```

The app and its Top Shelf share the App Group `group.com.brettcarrick.landscapelogics.tv.claude`, so the signing team needs that capability.

## Test

```sh
DEST='platform=tvOS Simulator,name=Apple TV 4K (4th generation) (at 1080p)'

# Unit tests: Firestore decoding, Keychain and token refresh, proposal totals, brief and photo numbers, Presentation Mode
xcodebuild test -project LLTV.xcodeproj -scheme LLTV -destination "$DEST" -derivedDataPath /tmp/lltv -only-testing:LLTVTests

# Everything, including the scene renders and the Siri Remote tests
TEST_RUNNER_LL_DEMO_DIR="$PWD/../mac/Tests/GroundworkCoreTests/Fixtures" TEST_RUNNER_LL_SHOTS=/tmp/lltv-shots \
  xcodebuild test -project LLTV.xcodeproj -scheme LLTV -destination "$DEST" -derivedDataPath /tmp/lltv
```

The remote tests move through every screen with the Siri Remote only. They run on the Mac tests' sample files (`App/Core/DemoStudio.swift`), which exist only in debug builds and only when `LL_DEMO_DIR` is set; without it these tests are skipped. `LL_SHOTS` must be an existing folder and gets a picture of each screen.

## The remote

| Screen | Select | Swipe or arrows | Hold Select | Play/Pause |
|---|---|---|---|---|
| Home and other tabs | Open | Move | | Ambient showcase |
| Project | Open | Move | | Before & After |
| Before & After | Side by side | Move the wipe | | Play the wipe |
| Gallery and site plan | Zoom | Next, or pan when zoomed | Fit | Play, or change layers |
| 3D model | Walk or orbit | Look around, up and down to zoom | Day or evening | Guided tour |

Back always leaves the current screen. In Client Presentation Mode it asks first.

## How it's built

| Folder | What's in it |
|---|---|
| `App/` | Screens, theme, remote handling and assets |
| `TopShelf/` | The home screen extension: recent designs, each opening its project |
| `Kit/Sources/ShowroomKit` | Sign-in, the live studio store, proposals, briefs, Design with AI, image cache |
| `Kit/Sources/ShowroomScene` | 3D and plan drawing |
| `Tests/`, `UITests/`, `Kit/Tests` | Unit tests, Siri Remote tests, render tests |
| `scripts/make-art.swift` | Draws the layered icon, Top Shelf banners and launch art from `brand/` |

**Shared code.** Models, catalogs, Firestore and Storage access come from `GroundworkCore` in `apps/mac`, which also builds for tvOS. Because a tvOS bundle can't be signed with a folder named `Resources` in it, that package lists its resource files one by one: a new file in `apps/mac/Sources/GroundworkCore/Resources` must be added to `coreResources` in `apps/mac/Package.swift`.

**3D.** The Mac draws with RealityKit APIs that start at tvOS 26. `npm run scene:tv` copies the Mac's scene builders into `Kit/Sources/ShowroomScene/Generated`, where they compile against a small SceneKit layer in `Shim`. Run it after changing the Mac's scene code; `npm run scene:tv -- --check` only compares.

**Live updates.** The app talks to Firestore over REST like the Mac, so it checks for changes: every 45 seconds or so for the hub, every 4 seconds for homeowner feedback while a proposal is open.

**Design with AI.** `designGenerate` returns plans and edits, not pictures. The TV applies them as a new option, draws it at 3840×2160 and saves both to the project. The function decides between Gemini and Local AI.

**Security.** Refresh tokens are kept only in the Keychain. The app uses the signed-in person's own access; no Firestore or Storage rules changed.

## Left to the other apps

Accepting or declining a lead, drawing and editing a design, and making the proposal PDF. When a PDF is attached to the homeowner link, the proposal screen says so and the phone page offers it.
