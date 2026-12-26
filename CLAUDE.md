# Working in this repo

Read README.md first for the layout. This file holds the rules that keep the apps level with each other.

## Every change reaches every app

Landscape Logics ships as four apps: web (`apps/web`), Windows (`apps/winui`, native shell with Studio in WebView2), Field (`apps/field`) and Mac (`apps/mac`). Code in `packages/studio` reaches web, Windows and Field's Studio by itself. It does **not** reach:

- **Mac** (`apps/mac`): a separate Swift and SwiftUI rewrite. Only what the export scripts write (catalogs, `web-interop.js`) and the capture text reach it. It keeps its own copy of the feature toggle list.
- **WinUI's native parts** (`apps/winui/LandscapeLogics.WinUI`): menus, Home, the inspector pane and the capture window are C#.
- **Field's native apps** (`apps/field/ios`, `apps/field/android`): SwiftUI and Android code for visits, sign-in and AI summaries.

So a change people would notice (a feature, a setting, a toggle, a menu item, how sign-in or keys work, a Cloud Function an app calls) is done only when every app that has that part has it. In the same pull request either make the change on each of those apps, or say in the description which app is left out and why. A miss here has happened twice: the Settings → Features toggles (PR 8) and the move to the `mapsKey` function (PR 41, fixed for the Mac in PR 54) both skipped the Mac.

Before calling a change done:

1. Search `apps/mac/Sources`, `apps/winui/LandscapeLogics.WinUI` and `apps/field/ios` / `apps/field/android` for the thing you changed (its name, its menu label, the key or function it uses).
2. Run the exports and their checks after changing shared code: `npm run catalogs:native` and `npm run interop:native` (each takes `-- --check`), and `npm run features:check`.
3. Fill in the platform checklist in the pull request template.

## Feature toggles

The list lives in `packages/studio/src/app/features.ts`. The Mac (`StudioFeature` in `apps/mac/Sources/LandscapeLogicsCore/StudioFeatures.swift`) and WinUI (`FeatureToggles` in `apps/winui/LandscapeLogics.WinUI/Menus.cs`) keep their own copies. When you add, rename or remove a feature or change a default, change both copies in the same pull request, and update `feature-parity.json`: each native app needs `true` or a sentence saying why it doesn't have the toggle yet. `npm run features:check` (run by the Checks workflow) fails when an id, label or Mac default differs from `features.ts` or an entry is missing.

## Mac checks

**Checks · Mac** (the Swift tests) runs only for pull requests that change `apps/mac`, because macOS runner minutes cost ten times as much. A pull request that changes only shared code doesn't run it, so when a change should reach the Mac, change `apps/mac` in the same pull request (which runs the tests), or say why it doesn't need to.

## Landing page

The public site (landscapelogics.com) is `website/`, a standalone pnpm project outside the npm workspaces. A change that only affects the landing page stays in `website/`. Build it there with `pnpm build` (output `dist/public`) and deploy with `firebase deploy --only hosting:landing`, which targets the Hosting site `landscapelogics-home` only. Firestore and Storage rules stay in `apps/web`; do not deploy rules from `website/`. See README.md. The Publish downloads workflow (`.github/workflows/publish-downloads.yml`) also deploys it, Hosting target `landing` only, and fills the Windows and Android download cards from `downloads.json`. Both point at fixed assets on the `downloads-latest` prerelease. The Android asset is `LandscapeLogics-Field-android.apk`. There is no invite page.
