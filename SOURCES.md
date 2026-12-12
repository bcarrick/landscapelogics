# Landscape Logics source notes

## User-provided facts

Landscape Logics is a multi-platform product from PRIME Prototypes for small property-care businesses, field technicians, and solo operators. Target platforms: iOS, Android, Web. Free/open-source or $1 launch under consideration; free launch is the working default, with no pricing tiers. Philosophy: ship simply, put it in front of real people, improve through feedback.

Repositories are on the user's Mac under `~/Developer/`, including intentionally misspelled “Groudwork Moblie App”. GitHub account: `bcarrick`. The user said `groundwork-backend` does not exist on GitHub; no backend repository link was invented.

## Private source access resolved, 2026-12-06

The initial public GitHub check returned only unrelated public repositories. That was an access limitation, not evidence that Landscape Logics source did not exist. Authorized GitHub access now identifies the account as `bcarrick` and exposes these private repositories, cloned under `/home/ubuntu/groundwork-source/`:

| Repository                       | Checked-out commit | Verified role                                                                                                         |
| -------------------------------- | ------------------ | --------------------------------------------------------------------------------------------------------------------- |
| `bcarrick/groundwork`            | `01400a1`          | Browser-based Landscape Logics Studio, 2D/3D landscape design with client/project/proposal workflow and Google sign-in      |
| `bcarrick/groundwork-mobile-app` | `24ba45b`          | Landscape Logics Field native SwiftUI iOS, native Android Views, browser companion, and an included Studio browser snapshot |
| `bcarrick/groundwork-native`     | `50c0ab8`          | Native macOS Swift/SwiftUI/RealityKit Studio                                                                          |
| `bcarrick/groundwork-windows`    | `912df39`          | Windows Tauri/React/Three.js Studio                                                                                   |

Private repository links are not advertised as publicly available source or downloadable releases. No license or release status has been inferred.

## Actual browser builds and captures

`npm ci --no-audit --no-fund` and `npm run build` succeeded unmodified in both `groundwork` and `groundwork-mobile-app`. The canonical Studio browser build serves on local port 5178 and has its source-defined Google sign-in gate. No sign-in, access-list change, or customer-data access was used or bypassed.

The Field repository's compiled app serves on local port 5180 using its own `npm start`. Its included Studio snapshot, described in its README as based on web rebuild `3d43712f035c0dbf986df5708e191c3cf6fb2048`, has a built-in **Sample Backyard**. That existing sample was opened through its own UI. The Field browser app at `/field/` has an **Open a practice visit** workflow with fictional map geometry. It was opened through that existing UI. No source modifications or invented UI were used to produce these screenshots.

Playwright with local Chromium captured actual running app pixels. The Studio split 2D/3D editor required software WebGL and a longer rendering window; the successful capture uses `--use-angle=swiftshader --enable-unsafe-swiftshader`. Original PNGs and capture scripts are under `/home/ubuntu/groundwork-captures/`. WebP copies preserve dimensions and content; no generated imagery, overlaid labels, retouched UI, or fabricated customer records were inserted. Checked-in backups are in `client/public/product-captures/`; rendered versions are also uploaded through the site's public asset storage.

| Original capture                        | Dimensions  | Content                                                                                |
| --------------------------------------- | ----------- | -------------------------------------------------------------------------------------- |
| `groundwork-studio-sample-backyard.png` | 1440 × 900  | Included Studio snapshot's real split 2D/3D landscape editor, built-in Sample Backyard |
| `groundwork-studio-projects.png`        | 1600 × 1000 | Included Studio snapshot's real home/project pipeline, empty local workspace           |
| `groundwork-field-desktop-map.png`      | 1600 × 1000 | Field browser practice map, zone list, and field tools                                 |
| `groundwork-field-desktop-notes.png`    | 1600 × 1000 | Field browser notes and proposal checklist, fictional practice visit                   |
| `groundwork-field-practice-map.png`     | 860 × 1864  | Same real Field browser practice workflow at 430 × 932 CSS px, 2× density              |
| `groundwork-field-practice-notes.png`   | 860 × 1864  | Same real Field browser notes at phone size, 2× density                                |

The landing-page gallery and hero phone now display real source-built **browser** captures. They are not native iOS/Android screenshots, screenshots of the newest sign-in-gated Studio editor, or proof of released app-store downloads. The decorative garden hero photo remains an illustration of property care, not a product screenshot.

### Presentation frames

Two 2560 × 1440 presentation images were composed for stakeholder review: one around the Studio Sample Backyard capture, one around the Field practice map. Only the outer frame, typography and lighting were generated; the captured interface was inserted unchanged, proportionally fitted without cropping. Provenance is recorded in `PRODUCT_CAPTURES.json` and `/home/ubuntu/groundwork-captures/glamour/presentation-provenance.json`.

The landing page now features both images in `SignatureShowcase.tsx`, above the raw capture gallery, with links to the untouched browser captures. The site serves optimized 2560 × 1440 WebP derivatives; the PNG masters are retained under `docs/stakeholder-review/assets/`. The images are not native screenshots and do not add claims beyond the browser captures they contain.

## Native platform work

The actual native Android Views debug APK built successfully from unchanged mobile commit `24ba45b60d3ee38e7a5b953168dceb885b4971fc`. Artifact: `/home/ubuntu/groundwork-source/groundwork-mobile-app/android/app/build/outputs/apk/debug/app-debug.apk` (96,582,805 bytes), package `app.groundwork.field`, version 0.2.0/code 2, minSDK 24/targetSDK 36. Google's `apksigner` verifies its debug v2 signature; SHA-256 is `f1379a1d86a915d6737b3d24be6b6730e577c90280a884f089ef11c30d8959ee`. The original checksum-pinned offline speech assets were generated and bundled without stubs. Java 21, official SDK 36 and Gradle/AGP were used; the exact x86 Google aapt2 binary ran through a sandbox-only QEMU wrapper on ARM64. No source or package-lock edits were required. The Android unit-test task reports `NO-SOURCE`, not passed tests. Full evidence is in `/home/ubuntu/groundwork-build-tools/ANDROID-BUILD-RESULT.md`.

Native execution remains unverified: no Android device is connected, and this ARM64 Linux sandbox lacks KVM and a compatible official host emulator. No native Android screenshot has been captured. Both Macs were online at the latest check but had no workspace shared with this task. The user has been asked to share `~/Developer/` through the task's Mac/workspace selector. iOS requires Xcode/iOS Simulator; the native Mac app requires macOS 15+ and Xcode. Neither Apple app has been built or captured here. Do not claim native runtime verification or relabel the browser screenshots as native.

## Source-grounded feature scope

Verified from repository documentation and code: Field site maps, zones/pins, photos, scoped notes, voice-memo controls, proposal checklist, practice mode, local visit packages and handoff to Studio; Studio 2D/3D landscape design, client directory, project pipeline, estimates, proposals and construction-plan tools. Screenshots use fictional data and do not establish field accuracy, production reliability, current distribution availability, or measured time savings.

The source is landscape-design/site-visit software rather than a demonstrated invoicing or client-messaging product. The landing-page features and gallery captions have been made concrete to that source. User-requested invoicing/client-follow-up aspirations remain explicitly sample testimonial copy, not claims that those functions ship.

## Solo-operator testimonial drafts

The user supplied the exact names Dan Armstrong and Katie Short, later requesting emphasis on saving time invoicing and communicating with clients. No actual feedback, role verification, or approved quotes was supplied. `Testimonials.tsx` therefore uses prominently labeled sample/draft copy and sample profiles, with no ratings, measured savings, fabricated business names, or customer portraits. Replace with their approved words before presenting these as real endorsements.
