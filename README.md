# Landscape Logics

Landscape Logics is a platform for selling landscape services. A contractor types in a client's address, and Landscape Logics captures the home and its existing landscaping as a 3D design from free public data (aerials, building outlines, parcels, terrain and lidar). From there the contractor designs the new landscape in 2D and 3D, prices it, presents Good / Better / Best options, sends the homeowner a link to compare them, and produces construction plans, all from the same project file. Its design tools follow VizTerra (Structure Studios), but it is an original implementation: all materials, plants and 3D objects are generated in code, so there are no third-party assets.

## One repo, four apps

This repository is an npm workspaces monorepo. The design app, called Studio, is written once in `packages/studio` and each platform is a thin shell around it. The Mac app is a separate native rewrite that reads the same catalogs and project files. The public landing page lives in `website/` and keeps its own pnpm project, outside these workspaces ([Landing page](#landing-page)).

| App | Folder | Built with | Runs on | Builds |
|---|---|---|---|---|
| Landscape Logics (web) | `apps/web` | Studio + Vite, Firebase (Auth, Firestore, Storage, Hosting, Cloud Functions) | Any desktop browser with WebGL2 | Deployed by hand to Firebase Hosting |
| Landscape Logics for Windows | `apps/winui` | Native WinUI 3 app (C#, Windows App SDK) with Studio in WebView2 for the design surface | Windows 10 and 11 | `winui-v*` tags; every `main` push leaves the installer as an Actions artifact |
| Landscape Logics Field | `apps/field` | Native SwiftUI (iOS) and Android Views apps in Capacitor projects, a browser version, and Field's copy of Studio | iPhone, Android, and the browser as an installable web app | `field-v*` tags |
| Landscape Logics for Mac | `apps/mac` | Swift, SwiftUI and RealityKit (its own Swift package) | macOS 15 or later | `mac-v*` tags, plus a `mac-build-*` release for every `main` push that changes `apps/mac` |

Every app opens and saves the same project files (`.landscapelogics`, and the older `.gwnative` and `.groundwork.json`), and Property Capture writes the same `<address>.landscapelogics` folder on every desktop app, so a design can move between them.

## Repository layout

- `packages/studio`: the shared Studio app (`src/`), its unit tests and the native interop entry. It imports two modules by name that each shell provides: `@landscapelogics/edition` (implements `src/app/editionTypes.ts`: sign-in, cloud sync, Field inbox, AI designer) and `@landscapelogics/platform` (file dialogs, disk access, native HTTP, LiDAR). Each app maps both names in its `vite.config.ts` and `tsconfig.json`.
- `apps/web`: the web app. `edition.tsx` and `platform.ts` (browser implementations), `main.ts` (which also routes homeowner links), and the Firebase config, rules and rules tests. Run Firebase commands from this folder.
- `apps/winui`: Landscape Logics for Windows, a native WinUI 3 app (`LandscapeLogics.WinUI/`, C#) whose design surface is Studio in WebView2 (`platform.ts`, `host.ts`, `hostMenu.ts`), plus the Windows edition (`windowsEdition.tsx`), the `landscapelogics-mcp` helper (`mcp-helper/`) and the Windows-only scripts. See [apps/winui/README.md](apps/winui/README.md).
- `apps/field`: the Landscape Logics Field site-visit app (`src/field`, `field.html`, the Capacitor `ios/` and `android/` projects and its Node `server/`) and Field's copy of Studio (the `field` edition, with the web platform layer). See [apps/field/README.md](apps/field/README.md).
- `apps/mac`: Landscape Logics for Mac. It loads catalogs, the interop bundle and the LiDAR script generated from the shared code. See [apps/mac/README.md](apps/mac/README.md).
- `mcp/`: the Landscape Logics MCP server, which lets Claude, ChatGPT or Gemini design in the live app. See [mcp/README.md](mcp/README.md).
- `website/`: the public landing page (landscapelogics.com). A standalone Vite site with its own pnpm lockfile, deployed to the Firebase Hosting site `landscapelogics-home` by the Publish downloads workflow (or by hand). See [Landing page](#landing-page).
- `scripts/`: exports from the shared code into `apps/mac` (`npm run catalogs:native`, `npm run interop:native`), and the feature toggle check (`npm run features:check`).
- `.github/workflows/`: `checks.yml`, `checks-mac.yml`, `release-winui.yml`, `release-field.yml` and `release-mac.yml`.

In the rest of this README, paths that start with `src/` are in `packages/studio`.

## Build and run

Install once, at the top of the repo (Node.js 22):

```bash
npm install
```

**Web.** `npm run dev` serves it at http://localhost:5178 (Chrome is recommended for MP4 export). It opens only after Google sign-in (below). `npm run build` writes `apps/web/dist/`, and `npm run build:single` writes a single self-contained `index.html` for client presentation exports. To publish, from `apps/web`: `firebase deploy --only hosting` (the default project is `landscape-logics`, and its `web` target is `landscape-logics.web.app`). The landing page at landscapelogics.com is the Hosting site `landscapelogics-home` in that same project; its source is `website/` ([Landing page](#landing-page)). Its launch list's rule (`waitlist`) is in `apps/web/firestore.rules`. No workflow deploys the app's Hosting site (Publish downloads deploys only the landing page's), and rules changes go live with `firebase deploy --only firestore:rules,storage` from `apps/web`.

**Studio without sign-in.** `npx -w @landscapelogics/field vite` runs Field's copy of Studio at http://localhost:5178. Projects stay in the browser, which makes it the quickest way to try a change.

**Windows (WinUI).** On Windows 10 or 11 with Node.js 22 and the .NET 8 SDK: `cd apps\winui`, then `.\build.ps1 -Run`, or `.\build.ps1 -Installer` for the installer. Details in [apps/winui/README.md](apps/winui/README.md).

**Field.** `cd apps/field`, then `npm run field:assets` once, `npm run build` and `npm start` for the Field app at http://127.0.0.1:5180/field/. The iOS and Android projects open in Xcode and Android Studio. Details in [apps/field/README.md](apps/field/README.md).

**Mac.** On a Mac with Xcode 26 (the app uses the macOS 26 SDK): `cd apps/mac`, `scripts/build-app.sh`, then `open "build/Landscape Logics.app"`. Run its tests with `xcrun --sdk macosx swift test`. Details in [apps/mac/README.md](apps/mac/README.md).

**MCP connector.** `npm run build` once, then `cd mcp && npm install`. Assistant setup is in [mcp/README.md](mcp/README.md), and in the app under **Assistants → Set Up Assistants…**.

## Landing page

`website/` is the public landing page (landscapelogics.com). It stays a standalone pnpm project, with its own `pnpm-lock.yaml` (pnpm 10.18.0) and its own `package.json`. The root `npm install` and the Checks workflow do not install or build it. It stays outside the npm workspaces because it uses pnpm (including a patched dependency), its package name is `landscapelogics` (the same name as the root package), and it pins TypeScript 5.9 while the apps use the TypeScript at the repo root.

From `website/`, with Node.js 22:

```bash
pnpm install --frozen-lockfile
pnpm dev      # http://localhost:3000
pnpm check    # TypeScript
pnpm test     # Vitest
pnpm build    # writes dist/public
```

`pnpm build` runs Vite, then prerenders `dist/public/index.html` and writes a non-indexable `dist/public/404.html`. Firebase Hosting serves `dist/public`.

To publish, from `website/`: `firebase deploy --only hosting:landing`. `firebase.json` serves `dist/public` for the Hosting target `landing`, and `.firebaserc` maps that target to the site `landscapelogics-home` in the `landscape-logics` project. The predeploy hook runs `pnpm build`. That deploy is Hosting only. Firestore and Storage rules stay in `apps/web`; `website/` has no rules files and no rules deploy target. The launch list writes `waitlist/{email}` under the rule in `apps/web/firestore.rules`.

**Downloads, published automatically.** `.github/workflows/publish-downloads.yml` runs on every main push that touches `apps/winui`, `packages/studio`, `apps/field`, `website` or `package-lock.json`, and whenever **Release · Windows (WinUI)** finishes on main:

- **Windows:** it takes that run's installers and portable zips (it never builds Windows itself) and uploads them under fixed names to the rolling prerelease `downloads-latest` with `gh release upload --clobber`, so `https://github.com/bcarrick/landscapelogics/releases/download/downloads-latest/LandscapeLogics-Setup-x64.exe` (and `-arm64.exe`, `LandscapeLogics-win-x64-portable.zip`, `LandscapeLogics-win-arm64-portable.zip`) always point at the newest build. A `downloads-manifest.json` asset records its version, commit, date and run, and the Android build when one has been published. Being a prerelease, it never becomes `/releases/latest`, which stays on the Mac build.
- **Android:** when Field or shared code changed, it builds the debug-signed Field APK (the upload-signing secrets are unset, so this is the stable debug key, not a Play upload) and uploads it under the fixed name `LandscapeLogics-Field-android.apk` on that same prerelease. `https://github.com/bcarrick/landscapelogics/releases/download/downloads-latest/LandscapeLogics-Field-android.apk` always points at the newest build. The manifest's `android` object records its version, commit, date and run. A copy is still sent to the App Distribution group in `FIREBASE_TESTER_GROUPS` (default `field-testers`). The landing page's Android button is that URL. The app itself asks for a sign-in; there is no invite page. The workflow does not print the signed, one-hour App Distribution link. **Release · Field** stays manual (tags and Run workflow only).
- **Landing page:** `scripts/write-downloads.ts` writes `client/public/downloads.json` from the manifest, the site is built with pnpm and prerendered (the Windows and Android cards read the inlined copy), and it's deployed with `firebase deploy --only hosting:landing` to `landscapelogics-home` only. The deploy signs in with Workload Identity Federation as the service account named in the repository variable `LANDING_DEPLOY_SERVICE_ACCOUNT`; while that variable is unset the job builds and tests the site but doesn't deploy.

## Checks and tests

- `npm run typecheck`: type-checks the shared code against every app's own edition and platform layer.
- `npm test`: Studio's unit tests (`packages/studio/tests/unit`).
- `npm run test:rules`: Firestore and Storage rules in the Firebase emulators (needs Java).
- The **Checks** workflow runs these on pull requests and `main`, builds the web app, the WinUI Studio page and Field, and fails when the Mac catalogs, interop bundle, `lidar_analyze.py` or the connector tool lists drift from the shared code. Regenerate them with `npm run catalogs:native`, `npm run interop:native`, `npm run lidar:sync -w @landscapelogics/winui` and `npm run mcp:schemas -w @landscapelogics/winui`; the Mac connector's tool list is updated by hand, and `node apps/mac/scripts/check-tool-schemas.mjs` shows what differs. It also fails when the feature toggles drift between apps (`npm run features:check`, see [Feature toggles](#feature-toggles)).
- **Checks · Mac** runs the Swift tests on a `macos-26` runner for pull requests that change `apps/mac`.

## Releases and builds

| App | How to release | What you get |
|---|---|---|
| Windows (WinUI) | Push a `winui-v*` tag. Every `main` push that changes `apps/winui` or `packages/studio` also builds. | `LandscapeLogics-Setup-<version>-x64.exe` (per-user, no admin) and a portable zip: on the GitHub Release for a tag, or under the run's artifacts. Unsigned, so SmartScreen asks once (**More info → Run anyway**). |
| Field | Push a `field-vMAJOR.MINOR.PATCH` tag matching Android's `versionName` and iOS's `MARKETING_VERSION`. Running the workflow by hand builds from a branch without a release. | A signed Android `.apk` and `.aab` (tagged builds require all Android signing secrets), and an unsigned iOS `.ipa`. |
| Mac | Push a `mac-v*` tag matching `CFBundleShortVersionString`. Every `main` push that changes `apps/mac` publishes an Apple silicon `mac-build-<run>-<commit>` release. For a `mac-test-*` prerelease of a branch, run **Actions → Release · Mac → Run workflow** on it. | `LandscapeLogics-Mac-<version>.dmg`, signed ad hoc and not notarized. |

Landscape Logics isn't in the paid Apple Developer Program, so Apple builds are unsigned on purpose:

- **Mac:** the first time, right-click the app and choose **Open**, or use **Open Anyway** in System Settings → Privacy & Security.
- **iPhone:** install Field from Xcode with a free Apple ID, or re-sign the unsigned IPA with a free Apple ID. Either way it runs for 7 days before it needs reinstalling.

The workflows still sign and notarize if the Apple secrets are ever added; the secrets are listed in [apps/mac/README.md](apps/mac/README.md#github-release-setup) and [apps/field/README.md](apps/field/README.md#releases). Releases from before the monorepo are tagged `v*` in the archived landscapelogics-windows, landscapelogics-mobile-app and landscapelogics-native repos.

## Property Capture

Property Capture turns an address into a ready-to-edit Landscape Logics design of the property as it is today. It's on every app: **Capture Property** on Home or Site → Capture Property from Address in Studio (web, Windows, Field's Studio), and **File → Capture Property from Address…** in Landscape Logics for Mac. You search an address, click the right building on the aerial, and Landscape Logics collects:

- Esri aerials (plain, annotated with outlines, lot, scale bar and north arrow, and a close-up), USGS public-domain aerials and a 300 m OpenStreetMap street map; Apple Flyover, Look Around and satellite views on the Mac
- the building outline and tags (USA Structures, with OpenStreetMap as a fallback), nearby buildings and site features, and county parcel and assessor details where the county publishes them
- 1 m USGS 3DEP bare-earth terrain (Terrarium fallback) and the slope
- optional Google Street View photos, Google Static satellite imagery and Google 3D views (`3d-orbit/`, Photorealistic 3D Tiles, taken landscape first: the lot and its trees, the yard from above and low, then the house), once you sign in with Google (see [Turning on the Google sources](#turning-on-the-google-sources-street-view-satellite-3d-views))
- on Windows and Mac, the USGS 3DEP lidar analysis (it needs Python on the computer): roof heights and pitch, and every tree and shrub patch with its height and crown
- contact sheets, `metadata.json` and `context.md`
- the Landscape Logics design itself: the aerial, terrain, lot lines, the house from its outline (with windows and a street-side door), neighbors, the measured trees and shrubs as placeholders (`T1 (species to confirm)`…), and a saved view for each Street View photo and key 3D view

**Open in Landscape Logics** opens the design right away. Studio's **Download ZIP** saves everything as `<address>.landscapelogics.zip`; Windows and Mac write the `<address>.landscapelogics` folder directly. The code is in `packages/studio/src/gis` (`propertyCapture.ts`, `captureDesign.ts`) and `apps/mac/Sources/LandscapeLogicsCore/PropertyCapture`. Every app writes context.md, the capture prompt and the images-to-attach list from one shared file, `packages/studio/src/gis/captureReport.ts`; the Mac runs it through JavaScriptCore from `Resources/web-interop.js` (`npm run interop:native`), so change capture text there, never in Swift. Studio (web, Windows) now takes the Mac's landscape-first extras too: Street View close-ups with wall rulers, tree photos, the numbered plant aerial and zone boards (`captureExtras.ts` for the geometry, `captureDrawing.ts` for the drawing).

**Finishing the design with an assistant.** `context.md` opens with one MCP instruction for a frontier AI model connected to Landscape Logics through the Landscape Logics MCP server (**Assistants → Set Up AI Assistants…**; AI assistants is on by default in Settings → Features). The companion chat prompt is saved as `prompt.txt` (Studio's **Copy AI prompt** copies it): `Follow context.md and build this property through MCP`. The assistant opens the captured project, calls `get_design`, and builds the property in one run: each plant's species, the beds and hardscape, and the house's windows and doors, in the open capture design. It never edits the project JSON directly. The assistant works with Landscape Logics' own tools (`get_design`, `place_plants`, `add_object`, `add_opening`, `render_3d`, `save_project`), so the result is always a Landscape Logics file, never a Blender script or another app's model. The order is the landscape first (each tree and shrub with its species and a confidence), then the yard (beds, lawn, driveway, walks, patios, fences), then the house (windows, doors and materials from the street photos), and it checks its work by rendering each `Photo:` saved view against the matching photo. Pause only if the user explicitly asks for a survey review.

### Turning on the Google sources (Street View, satellite, 3D views)

Each person uses their own Google Maps key, kept on the server (Settings → Google Maps key on the web and Windows apps shows whether yours is set). Every app gets your key for one capture at a time from the `mapsKey` Cloud Function (`apps/web/functions`), which checks your Google sign-in and the access list and applies per-person limits; without a key it asks you to set one up in Settings. The apps keep the key in memory for that capture and never save it. On the Mac, the Google 3D views come alongside Apple Flyover's.

1. Sign in with Google with an account on the access list (on the Mac: the **Account** menu).
2. In **Capture Property**, turn on **Street View**, **Google Satellite** or **Google 3D views** (on the Mac: **Google Street View** or **3D views (Google Photorealistic 3D)**).

The key itself is the `MAPS_API_KEY` secret in the `landscape-logics` project, with **Street View Static API**, **Maps Static API** and **Map Tiles API** enabled; see [apps/web/functions/README.md](apps/web/functions/README.md).

Cost: each capture makes one billed 3D Tiles request, plus one per Street View photo and one for the satellite image. Google's free monthly usage is 1,000 3D Tiles captures and 10,000 Street View and Static Maps requests ([pricing](https://developers.google.com/maps/billing-and-pricing/pricing)). When you're signed out, or if Google refuses a request, those steps are skipped and `context.md` says what to enable. Google's imagery stays under its terms: keep it for your own reference and modeling, and don't republish it.

## Homeowner proposal links

**Share with homeowner** (under Estimates & proposals) publishes a client's design options as a link, `https://<site>/p/<id>`, that a homeowner opens with no account: a small 3D viewer to compare the options, keep one as a favorite or approve it, and send comments. The server owns a single decision for the link, so status stays consistent across devices; approval is final and favorites stay provisional. The contractor sees the decision in the share dialog, and feedback is copied into the option's activity log. Links can be turned off and on again, and prices can be hidden.

The page is part of the web app (`apps/web/main.ts` routes `/p/…` to `packages/studio/src/share/`). Data lives in Firestore `shares/{id}`, with `designs` and `feedback` subcollections; the rules are in `apps/web/firestore.rules` and tested by `tests/shares.rules.test.mjs`. Hosting and the rules are deployed by hand from `apps/web` (`firebase deploy --only hosting,firestore:rules`).

## Feature toggles

**Settings → Features** in Studio hides the buttons and panels of tools a business doesn't use; projects keep all their data. The choices are saved with the rest of the app settings (`config.features`). **Show everything** turns them all on and **Defaults** forgets your choices and goes back to the lean set, which then follows any later change to the defaults:

| On by default | Off by default (listed under "Specialist tools") |
|---|---|
| Property capture, Presentation, Estimates & proposals, AI assistants (Design with AI, AI proposal options, Claude and ChatGPT connectors), Precision drawing aids (snap toggles, the 2D **Layers** button, cycling overlapping objects) | Construction plans, Site analysis, Advanced camera, Field visits |

AI assistants and Precision drawing aids came on by default in Dec 2026. Anyone who never touched them, or who last pressed the old **Defaults** button, now has them on; anyone who switched them (or anything else) themselves keeps their choice (`upgradeSavedFeatures` in `features.ts`).

The list is in `packages/studio/src/app/features.ts` and the store wiring in `featureState.ts`. Gate new optional UI with `useFeature('<id>')` (or `isFeatureOn` outside React). Field's Studio starts with Field visits on. Landscape Logics for Mac has the same nine toggles, names and defaults in its own **Settings → Features** (`StudioFeature` in `apps/mac/Sources/LandscapeLogicsCore/StudioFeatures.swift`, stored as JSON under `groundwork.features`), and so does its **Invert zoom** setting. A few things behind the toggles aren't on the Mac yet: the status-bar snap toggles (Precision), the slope map overlay (Site analysis), fast edit mode (Advanced camera), and the full-screen client walkthrough and media viewer (Presentation).

The Mac and WinUI apps aren't built on Studio and keep their own copies of the list (`StudioFeature` in the Mac's `StudioFeatures.swift`, `FeatureToggles` in WinUI's `Menus.cs`). `npm run features:check` reads both and fails when an id, label or default (the Mac's) differs from `features.ts`. `feature-parity.json` says for every feature whether each of those apps has its toggle (`true`) or why not yet, so a feature added to Studio fails the **Checks** workflow until the same pull request decides about every app.

## Workflow stages

| Stage | What you can do |
|---|---|
| Property | Enter client info, lot size, units and USDA zone. Load a lot from an address (GIS: aerial imagery, terrain, building footprints), or run Property Capture (below). Import survey elevations from CSV/TSV. Draw a property line or enter bearings and distances. Import a plot plan image or DXF and scale it from two points. Add labels and guides. |
| House | Draw house footprints. Set wall height (one story, two story, or roof-only patio cover), hip, gable, shed or flat roofs with pitch, overhang and per-side gables, and add doors, windows, sliders and garage doors. |
| Walls & Fences | Draw walls, retaining walls with backfill, fences in 13 styles, railings and hedges. Add pillars and caps, gates, and presets. Walls step or slope with the terrain. |
| Terrain | Set a single slope, add elevation points and terrain (contour) lines, sculpt in 3D (raise, lower, smooth, flatten), and paint ground cover. View contours, a slope map, and cut/fill volumes. |
| Water | Freeform pools, spas, ponds and streams with depth, water level, tint, liner, coping, entry stairs, spillover weir, spa jets and underwater lights. The terrain is carved for the basin. |
| Hardscape & Decks | Draw patios, walkways, driveways, steps, lawn, bed and gravel areas, coping and borders, concrete score lines, carved holes, and wood decks with real boards, framing, skirt, railings and stairs. Includes steps with a code check and outdoor kitchen islands. |
| Planters | Raised or sunken planters with curbs and fill volume. |
| Shapes & Pergolas | Custom extruded shapes (bevel or bullnose edges, per-point heights, tilt upright, fire feature), pergolas and patio covers (solid, louvered, polycarbonate, shade cloth), and string lights. |
| Plants | 403 species with USDA zone and "currently used" filters, container sizes, plan symbols, a growth preview by year, Smart Auto-Populate for planting beds, and spacing along a path. |
| Irrigation | Pipes, valves and sprinkler heads (radius, bearing, sweep, GPM, zone) with coverage arcs in the plan, quantities and a DXF `IRRIGATION` layer. |
| Objects | 220 objects: furniture, kitchen appliances, fire features, lights, shade structures, decor, play equipment, vehicles, people and more. You can change object colors and add 3D images. |
| Materials | 270 procedural materials, applied by clicking. Includes tint, rotation, scale, and texture import. |
| Time & Lights | Day, dusk and night, true sun position by date and location, sky, surroundings, seasons, snow cover, imported 360° skies, and automatic night lighting and fire. |
| Present | Saved camera locations (each with its own lighting), photos up to 8K with artistic effects and captions, 360° panoramas, layered Photo Design over client photos, a video storyboard rendered to MP4 with music, presentation mode with walk/fly and ambient sound, WebXR VR/AR, and GLB/USDZ/OBJ export. |
| Smart Data | Automatic quantities per category, selected-object data, a plant schedule, an editable cost estimate with custom line items (labor, delivery, permits) and CSV export, a live budget gauge, site compliance checks, sun and drainage analysis, and a bloom calendar. |
| Clients & Proposals | A client directory and drag-and-drop project pipeline (lead to done), branded proposal PDFs with Good / Better / Best options, plant tear sheets, a proposal email draft, and CSV export for Jobber, QuickBooks, HubSpot or Excel. |
| Construction | Markup layers (electrical, plumbing, gas, irrigation), dimensions, callouts, symbols, revision clouds, cross sections, and A/B triangulation. Lay out pages with plan views at engineering scales, title block, north arrow, scale bar, legends, quantity tables and 3D views. Export PDF, PNG/JPG and DXF, or print. |

## Sign-in and cloud storage

Landscape Logics is private: it opens only after signing in with Google, for the owner (`OWNER_EMAIL` in `src/cloud/firebase.ts`) and the people on the access list. Admins edit that list on the fly from **Manage access** (the people icon by the account on Home): add a Google address as a Member or Admin, change a role, or remove someone; it's stored in Firestore at `access/{email}` and enforced on the server by `firestore.rules`, so no redeploy is needed. Each account's projects and clients are stored in Firestore under `users/{uid}`, with the browser's IndexedDB as a fast offline copy (one set of databases per account), so they follow you to any computer. Projects saved in a browser before sign-in existed move into the first account that signs in there. Rendered photos and videos stay on the device.

Firebase setup: Google sign-in enabled, `landscape-logics.web.app` and `app.landscapelogics.com` (the app's custom domain; landscapelogics.com itself is the landing page) under Authentication → Authorized domains, and a Firestore database.

Projects save automatically in the browser (IndexedDB) a moment after each change, and a rolling set of backup snapshots is kept. The Home screen lists them with search, sorting, and Rename, Duplicate, Download and (undoable) Delete on each card; drop a project file anywhere on Home to open it. **Export** saves a `.landscapelogics` file, which opens in Landscape Logics on the web, on Windows (Landscape Logics for Windows) and on Mac (Landscape Logics for Mac); **Open** reads `.landscapelogics` and `.landscapelogics.json` (and the older `.gwnative` and `.groundwork.json`) from any of them. Fields the apps store differently are converted on save and open (`src/app/interop.ts`), and fields only one app knows are carried through untouched.

## Field visits

**Field visits** on Home lists the visits saved in Landscape Logics Field on a phone for the signed-in account, newest first, from Firestore `users/{uid}/fieldVisits/{visitId}` (version 1: `schemaVersion`, `title`, `revision`, `projectId`, `updatedAt`, `bytes`, `packageId`). Each row shows the CRM project the visit is linked to (or that it's unlinked, or linked to a project that isn't in your projects). **Import design** downloads the visit's ZIP from Storage at `users/{uid}/fieldVisits/{visitId}/{packageId}` and opens the `.landscapelogics` design inside it with the normal project-file parser. Imports are kept per visit revision: importing the same revision again opens the earlier import, and a newer revision becomes a new project, so edits are never overwritten. A visit linked to a CRM project becomes a new design for the same client; the linked project only gains one activity entry. Code: `src/cloud/fieldVisitModel.ts`, `src/cloud/fieldVisits.ts`, `src/app/fieldVisitImport.ts`, `src/ui/FieldVisits.tsx`.

Firebase setup (from `apps/web`): Storage enabled, `storage.rules` deployed (`firebase deploy --only storage,firestore:rules`), and CORS on the bucket allowing GET from the app's hosts (the browser downloads packages directly), for example with `gsutil cors set cors.json gs://<bucket>`.

Tests: `npm test` (unit tests, including importing a fictional ZIP and the inbox's states) and `npm run test:rules` (Firestore and Storage rules in the emulators; needs Java).

## Working in the editor

With nothing selected, the right-hand inspector shows Project Settings in four tabs: **Site** (lot size, site data imports, terrain), **Scene** (time of day, lighting, sky and season), **Analysis** (setbacks, sun hours, drainage) and **Details** (client, pipeline, object list). Only the most-used section of each tab starts open; the others collapse to a one-line summary and remember whether you opened them.

The first time you use each tool, shape or mode, a short tip explains it and lists its keys (⌘ on a Mac, Ctrl elsewhere). Each tip shows once; turn tips off, or show them all again, under Settings → Tool tips. The tips live in `src/ui/tips.tsx`, and Landscape Logics for Windows and Landscape Logics for Mac use the same ids and text.

## Phones and tablets

On phones and touch tablets (up to iPad Pro size), Landscape Logics opens a touch-friendly viewer instead of the editor: orbit and pinch the 3D view or pan the plan, tap anything to see what it is, jump between saved views and times of day, and see the estimate. The design itself is view-only there; client details, notes, the pipeline stage and the project name can be edited, and they save and sync as usual. Home becomes a single column. Add `?layout=desktop` (or tap "open the full editor") to use the full editor on a tablet with a keyboard and mouse, and `?layout=auto` to go back.

## AI proposal options (Gemini, in the app)

Open a project (usually a Property Capture "before"), then **Assistants → AI Proposal Options…** (the Assistants menu shows while AI assistants is on in Settings → Features, which it is by default). Type what the client told you (prefilled from the project and client notes and any open revision items) and pick Good, Better, Best and/or Custom. Gemini reads the design and the aerial plan, then drafts a brief and one option per tier, each with a scope list and a target price. You can edit them before building. **Build** copies the "before" once per option (the original stays untouched) and Gemini builds each option live in the editor. Each copy is saved as a linked design option with its tier set, ready for Proposal Studio. **Edit Design with AI…** applies a plain-language change to the open design instead. Every change is one undo step.

Gemini calls the same design tools as the MCP connector (`runAgentTool` in `src/agent/agentTools.ts`), declared in `src/ai/toolDeclarations.ts`; no local connector is needed. The app never holds a Gemini key: `src/ai/gemini.ts` calls the `designGenerate` Cloud Function (`apps/web/functions`), which checks the Google sign-in and the access list, applies per-person limits, and calls Gemini on Vertex AI in `landscape-logics` with the function's own service account. Property Capture gets its Google Maps key from the `mapsKey` function the same way, for one capture at a time. See [apps/web/functions/README.md](apps/web/functions/README.md) for setup.

1. App Check (Security → App Check): register a reCAPTCHA Enterprise key for the web app and put its site key in `APP_CHECK_SITE_KEY` in `src/cloud/firebase.ts`. On localhost the debug provider is used: copy the debug token from the browser console and add it under **Manage debug tokens**. The functions log calls without a valid App Check token and only refuse them once `ENFORCE_APP_CHECK` is turned on.
2. The model defaults to `gemini-3.1-flash-lite` (single source: `ai-model.txt`, checked by `npm test`), with `gemini-3.5-flash-lite` and `gemini-3.8-flash` as fallbacks when a daily pool runs out. The functions accept only these three (`apps/web/functions/src/model.ts`). To try one of them in one browser, set `localStorage['groundwork.aiModel']`.

## Design with AI assistants

The `mcp/` folder contains a connector that lets Claude (Desktop or Code), ChatGPT (Codex) or Gemini (Antigravity) design in Landscape Logics. The assistant adds houses, patios, pools, plants and more in the live app, and renders views to check its work. In the app, the top-bar **Assistants** menu (shown while AI assistants is on under Settings → Features, the default) turns each assistant on, and **Set Up Assistants…** shows copy-ready setup for each one. On http://localhost the app talks to the connector over a local WebSocket. On https://app.landscapelogics.com it uses a Firebase cloud relay (pair the computer once in that dialog) so Safari and other browsers are not blocked from reaching 127.0.0.1. See [mcp/README.md](mcp/README.md).

## Differences from VizTerra

- It runs in the browser, as Windows and Mac desktop apps, and in Landscape Logics Field on phones, instead of as a Windows-only desktop app.
- GIS uses free public sources. County parcel lines are loaded where the county publishes them; elsewhere you trace them over the aerial image.
- DWG files must be converted to DXF before import.
- Lighting uses real-time rasterization rather than ray tracing.
- AR uses WebXR or exported USDZ/GLB files instead of a native iPad app.

## Code map

Paths are in `packages/studio`.

- `src/model`: project data model, object factories, site and elevation resolver
- `src/terrain`: heightfield (slope, RBF constraints, sculpt, grading), contours
- `src/geom`: arc-capable paths, Clipper offsets and booleans, triangulation
- `src/three`: 3D viewport, scene sync, builders per object type, environment, effects
- `src/plan`: 2D plan renderer and interactive canvas
- `src/app`: store (undo/redo), tools, snapping, commands, persistence, templates
- `src/materials`, `src/plants`, `src/items`: procedural libraries. Landscape Logics for Mac loads the same catalogs and wall presets as JSON; after changing them, run `npm run catalogs:native` (writes into `apps/mac`; `-- --check` only compares)
- `src/data`, `src/construction`, `src/presentation`, `src/gis`: finalize-stage features (`src/gis` also holds Property Capture)
- `src/crm`, `src/analysis`: clients, pipeline and proposals; site, sun and drainage analysis
- `src/share`: homeowner proposal links (the share dialog and the public `/p/…` page)
- `src/agent`: assistant tools, the connector bridge and the Assistants menu
- `apps/web/platform.ts`: the web platform layer (browser implementations of what Landscape Logics for Windows does natively), imported as `@landscapelogics/platform`
- `src/ui`: React UI

## Name history

The product was called Groundwork until December 2026 and is now **Landscape Logics** (landscapelogics.com). Everything uses the new name except the identifiers below, which stay because changing them would break installed apps, sign-in, saved files or settings. Don't use the old name for anything new.

- App and bundle IDs: `app.groundwork.native` (Mac, with its keychain entries and the `app.groundwork.native.design` file type), `app.groundwork.field` (Field iOS/Android, and its Java package), and `com.groundwork.windows` (the old Tauri build's data folder, copied on first start). Changing these would make each a different app that can't update the installed one, and they are registered with Apple, Google and Firebase.
- Hosting addresses: the `groundwork-3d` and `groundwork-apc` Firebase sites. A site can't be renamed.
- Inside project files: the `"format": "groundwork"` field and the built-in plan symbol ids (`groundwork-tree`, `groundwork-valve`, `groundwork-bench`).
- Saved settings and local data: localStorage keys, IndexedDB and cache names, and UserDefaults keys.
- Old connector entries: adding the connector from the app removes a `groundwork-native` / `groundwork-windows` entry.

Designs save as `.landscapelogics`, and Property Capture folders and Field visit ZIPs use the same ending (so check that something is a file before treating it as a design). Files from before the rename still open: `.gwnative` and `.groundwork.json` designs, and `.groundwork` folders and visit packages. Apps from before the rename don't recognize the new endings.
