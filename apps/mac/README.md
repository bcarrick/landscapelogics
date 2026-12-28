# Landscape Logics for Mac

A native Mac rewrite of Landscape Logics, the 3D landscape design app, in Swift, SwiftUI and RealityKit. It saves designs as `.landscapelogics` files (Landscape Logics for Mac designs: the same JSON as the web version's `.landscapelogics.json` files, with their own icon and Kind in Finder, and a double-click opens them here). It still opens `.landscapelogics.json` files and the older `.gwnative` and `.groundwork.json`, and Save As can still write one for the web version.

It lives in the landscapelogics monorepo as `apps/mac`, next to the web, Windows and Field apps. It is its own Swift package (open `apps/mac/Package.swift`), and it loads catalogs, the interop bundle and the LiDAR script generated from the shared TypeScript code (`npm run catalogs:native` and `npm run interop:native` at the top of the monorepo; the Checks workflow fails when they are out of date).

Landscape Logics for Mac supports the full design workflow and connects to ChatGPT, Claude Desktop, and Claude Code. See [ROADMAP.md](ROADMAP.md) for architecture and project history and [FEATURE_COMPARISON.md](FEATURE_COMPARISON.md) for the Realtime Landscaping Architect comparison and feature locations.

## Build and run

The app runs on macOS 15 or later. Building it needs Xcode 26, because it uses the macOS 26 SDK. From this folder (`apps/mac`):

```bash
scripts/build-app.sh
open "build/Landscape Logics.app"
```

The script builds a universal (Apple silicon and Intel) app, bundles the plant, object and material catalogs, draws the icon, and signs it ad hoc.

Run the tests:

```bash
xcrun --sdk macosx swift test
```

You can also open `Package.swift` in Xcode.

## Using designs in Blender and Unity

Choose **File > Export 3D Model…** (Shift-Command-E) and pick a format. Every format is in meters with Y up and north toward −Z, centered on the middle of the site at ground level. Lights, sky and the horizon are left out; **Include neighboring houses and trees** adds the surroundings.

| App | Best format | How to import |
|---|---|---|
| Blender | GLB | File > Import > glTF 2.0 (.glb/.gltf). Materials, textures, leaf cutouts and shared plant meshes come through. |
| Blender | OBJ | File > Import > Wavefront (.obj), pick the `.obj` inside the exported folder. |
| Unity | GLB | Install Unity's free **glTFast** package (Window > Package Manager > Unity Registry), then drag the `.glb` into Assets. |
| Unity | OBJ | Drag the exported folder into Assets; no packages needed. Set leaf and petal materials to Cutout (Standard shader, Rendering Mode) so leaves aren't drawn as squares. |
| Other apps | OBJ or GLB | Most 3D apps open one or both. |

GLB keeps one copy of each plant model and repeats it, so it stays small. OBJ can't do that, so every plant is written out in full and files are larger; tinted textures are baked into copies so the colors survive importers that ignore the material color, and cutout leaves get grayscale alpha masks. USDZ also opens in Blender (File > Import > Universal Scene Description) and is the format for AR Quick Look.

Claude's `export_ar` tool writes any of the three (`format`: `usdz`, `glb` or `obj`).

## Capturing a property for 3D modeling

Choose **File > Capture Property from Address…** (Option-Command-N), type an address, pick the match and press **Start Capture**. The window shows a progress bar and the images as they arrive. Everything goes into a new folder named `<address>.landscapelogics` (by default in `~/Documents/Landscape Logics Property Captures`):

| Folder or file | What it holds | Source |
|---|---|---|
| `3d-orbit/` | Views from every side at several tilts, all centered on the building; with a Google key, also Google 3D views framed on the lot, landscape first (`orbit_landscape_*`, `orbit_yard_*`, `orbit_yard-low_*`, `orbit_house_*`) | Apple Maps 3D Flyover (MapKit); Google Photorealistic 3D Tiles (Map Tiles API, rendered by the shared capture engine in `Resources/capture`, generated from the shared Studio code by `npm run interop:native`) |
| `street-level/` | Street views toward the house | Apple Look Around; Google Street View once you sign in with Google |
| `aerial/` | Top-down photo to scale, plus a copy with the building outline, scale bar and north arrow | Esri World Imagery, Apple satellite |
| `maps/` | Street map around the property | Apple Maps |
| `contact_sheet_*.jpg` | All orbit or street images on one page, for chats that take few attachments | |
| `context.md` | Only what the assistant needs to build the model: the prompt to paste, the images to attach, the trees and shrubs by ID, the yard (street side, slope, lot lines) and the house (size, height, roof planes, numbered walls). Everything else, including each image's camera, is in `metadata.json` | OpenStreetMap, Terrarium elevation |
| `metadata.json` | The same, for scripts | |

**Picking the house.** After you pick the address match, a satellite map shows the recorded building outlines around it, labeled with their house numbers, plus the county parcel outline when one is available, and highlights the building the capture will use (the building recorded at that address, or the nearest one to the address point). Click a different building to capture that one instead.

**Address check.** In the US, the capture finds the building by its recorded address (USA Structures, FEMA/ORNL), loads the county tax parcel (lot lines plus assessor details such as year built, stories and living area; owner names are never read), and with a Google key reads the house number in narrow Street View shots of the front with Apple's Vision text recognition. The result (confirmed, may not be the right house, or not verified) appears in the window and at the top of `context.md`, with the neighbors' addresses for orientation.

**Street View close-ups.** With Google Street View on (signed in), the capture also takes about 15 aimed close-ups from up to three panoramas in front of the house: the whole front, each half, the foundation beds, the front yard and both side yards (`street-level/closeups/`). Every Street View image records its panorama, heading, pitch, field of view and focal length, so a saved view in the design can be matched to it. The capture reports how many billable Street View images it used.

**Lidar (US).** Turn on **USGS lidar** to measure the house and yard from the public 3DEP lidar survey: roof ridge and eave heights, the pitch and direction of each roof plane, every tree with its height and crown radius, a classified point cloud (`lidar/points.ply`) and a bare-earth mesh (`lidar/terrain_1m.obj`) in the same coordinates as `context.md`. The points come from the USGS cloud copy on AWS (only the pieces around the house, in seconds). Where the newest survey isn't on the cloud copy yet, the capture uses the newest one that is and says so in `context.md`; it downloads whole tiles from the USGS tile server (often 100 MB or more each) only when no survey there is on the cloud copy. Lidar runs alongside the images, and the progress screen shows its status on its own line, plus the time elapsed and a rough time left. The first time, the app sets up a small Python environment with laspy, numpy and pyproj in `~/Library/Application Support/Landscape Logics for Mac/lidar-venv` (Python 3 from the Xcode Command Line Tools). Site facts also use the USGS 1 m bare-earth elevation for the slope when it's available.

**Landscape.** With lidar on, `context.md` lists the trees on the lot (front, back or side yard, position, height and crown spread) and patches of low planting such as shrubs and hedges, each with its ID (T1…, S1…) and the photos that show it.

**Landscape Logics design.** When the capture finds the building, it also writes `<address>.landscapelogics` into the folder: the aerial photo and terrain, the house from its outline (with lidar heights and roof pitch when measured), the lot lines, neighboring buildings, trees and shrubs at their measured positions and sizes (species are placeholders), and a saved view matching each Street View photo. **Open in Landscape Logics** in the finished capture window opens it. Signed in, that design is also kept in the account and syncs to the web app and other devices; signed out, it stays on this Mac until you sign in. The assistants' `render_3d` tool also takes a `fov` (horizontal degrees) to match a photo's field of view.

**Finishing it with an assistant.** Open the `.landscapelogics` design, connect through the Landscape Logics MCP for your client (**Assistants > Set Up AI Assistants…**), attach `context.md` and the images it lists, and paste the AI prompt (`prompt.txt`: `Follow context.md and build this property through MCP`). `context.md` opens with the MCP instructions: call `get_design` and verify the project, never edit the project JSON directly, then survey, build, check the renders and save in one run. The assistant builds the property in the open design through Landscape Logics' MCP tools (`get_design`, `place_plants`, `add_object`, `add_opening`, `render_3d`, `save_project`), so the result is a Landscape Logics design, not a Blender script: the landscape first (each tree and shrub's species with a confidence), then the yard, then the house. Coordinates are meters from the building center with x east, y north and z up, the design's own coordinates. Coverage (Quick, Standard, Detailed) sets how many 3D views are taken; Detailed rings are dense enough to try photogrammetry. Everything is fetched through each provider's official interface; imagery stays subject to their terms.

## Releasing

**Google sign-in secret.** The desktop sign-in OAuth client ID is in `CloudConfig.swift`; its client secret is not in the repository. Put `LL_DESKTOP_OAUTH_CLIENT_SECRET=...` in the gitignored `.env.local` at the top of the monorepo (or export it) and `scripts/build-app.sh` stamps it into the app's Info.plist; `swift run` and `swift test` read the same environment variable. The release workflow passes the `LL_DESKTOP_OAUTH_CLIENT_SECRET` Actions secret. Without it everything still builds, and Sign In says desktop sign-in isn't configured. The Windows apps take `VITE_LL_DESKTOP_OAUTH_CLIENT_SECRET` from the same `.env.local` or from the build environment.

GitHub Actions (`.github/workflows/release-mac.yml` at the top of the monorepo) builds `LandscapeLogics-Mac-<version>.dmg` with `scripts/release.sh` after every push to `main` that changes `apps/mac` (a `mac-build-<run>-<commit>` release, Apple silicon only), and for `mac-v*` tags (a universal, versioned release). To try a branch before it merges, run **Actions → Release · Mac → Run workflow** on it: that publishes a `mac-test-*` prerelease. macOS runner minutes cost ten times Linux minutes, so these builds don't run on their own for branches.

Landscape Logics isn't in the paid Apple Developer Program, so these DMGs are signed ad hoc and not notarized. They run on any Mac once the first launch is allowed: right-click the app and choose **Open**, or use **Open Anyway** in System Settings > Privacy & Security. The Developer ID and notarization steps below only matter if that changes.

### Local release setup (Developer ID)

1. Join the Apple Developer Program, then create a **Developer ID Application** certificate (developer.apple.com > Certificates, or Xcode > Settings > Accounts > Manage Certificates). It goes into your login keychain.
2. Create an app-specific password at account.apple.com (Sign-In and Security > App-Specific Passwords).
3. Save notary credentials in the keychain. Use your Apple ID and your 10-character team ID; the command asks for the app-specific password:

```bash
xcrun notarytool store-credentials landscapelogics-notary --apple-id YOUR_APPLE_ID --team-id YOUR_TEAM_ID
```

Then, for a local release, set the version in `App/Info.plist` (`CFBundleShortVersionString` and `CFBundleVersion`) and run:

```bash
scripts/release.sh
```

It finds the Developer ID certificate, builds with the hardened runtime, makes and signs the disk image, submits it to Apple, waits for the result, and staples the ticket. `SIGN_IDENTITY` picks a specific certificate and `NOTARY_PROFILE` a different keychain profile. `SIGN_IDENTITY=- SKIP_NOTARIZE=1 scripts/release.sh` runs everything except the Apple steps, for testing.

### GitHub Release setup

Without these secrets (they need a paid Apple Developer Program membership), the workflow publishes the ad hoc signed DMG described above.

For a Developer ID signed, notarized DMG, add these repository secrets under **Settings > Secrets and variables > Actions**:

| Secret | Value |
|---|---|
| `MACOS_CERTIFICATE_P12_BASE64` | The Developer ID Application certificate and private key exported as a `.p12`, encoded with `base64 < certificate.p12 \| tr -d '\n'` |
| `MACOS_CERTIFICATE_P12_PASSWORD` | The password chosen when exporting the `.p12` file |
| `APPLE_ID` | The Apple ID used for notarization |
| `APPLE_TEAM_ID` | The 10-character Apple Developer team ID |
| `APPLE_APP_SPECIFIC_PASSWORD` | An app-specific password for that Apple ID |

The workflow imports the certificate and notary credentials into an ephemeral keychain on the macOS runner. The built-in GitHub token only receives `contents: write` permission for creating the release and uploading its asset.

Every push to `main` that changes `apps/mac` creates a uniquely named `mac-build-<run>-<commit>` release, so merging a pull request or pushing a direct change produces a new downloadable DMG without manual tagging. The app version in `App/Info.plist` still controls the version in the app and DMG filename.

For a user-facing versioned release:

1. Set `CFBundleShortVersionString` in `App/Info.plist` to the release version and update `CFBundleVersion` as needed.
2. Commit and push the change.
3. Create and push a tag whose name, without its `mac-v` prefix, exactly matches `CFBundleShortVersionString`, for example:

   ```bash
   git tag mac-v0.2
   git push origin mac-v0.2
   ```

The workflow stops if an explicit `mac-v*` tag and the app version do not match. For both a `main` push and a version tag, successful tests, signing (and notarization, when the secrets are set) and packaging create or update a GitHub Release and upload `LandscapeLogics-Mac-<version>.dmg` as a release asset.

To download it, open this repository on GitHub, select **Releases** in the right-hand sidebar (or open the repository's **Releases** page), choose the tag, expand **Assets**, and download the `.dmg` file.

## What works now

- New, open, save and autosave projects, with undo and redo
- Projects from the web app open unchanged, and saving keeps every field (tested against the web sample project)
- 3D view: drag to orbit, Option-drag or right-drag to pan, scroll or pinch to zoom, F to frame the site
- Walk and fly through the design (switch in the 3D view's corner): W A S D or arrow keys to move, drag to look, Shift to go faster. Walking keeps eye height over terrain, decks and patios, and stops at house walls and fences (gates open); flying goes anywhere above the ground
- 2D plan: pan with two fingers, pinch or Command-scroll to zoom, click to select, drag to move, Delete to remove
- Draw houses, patios, walkways, driveways, lawns, beds, decks, planters, custom shapes and pergolas: drag for a rectangle or click points for any shape. Walls, retaining walls, fences and hedges are clicked lines
- Reshape a selected object: drag corners, drag the round handle in the middle of an edge to curve it, double-click an edge to add a point, Option-click a corner (or right-click it) to delete it
- Place any of the 403 plants and 220 objects from the searchable library
- 3D view with orbit controls: terrain, all 270 procedural materials, 33 plant forms with seasons, all 220 objects, skeleton roofs, doors and windows, fences, decks with framing, coping and curbs
- Environment settings in the inspector (nothing selected): time of day, real sun position by date, season, surroundings, landscape lights, fire, and fog. Dusk and night lighting includes fixtures, fire and glowing windows. Fog shows in the live 3D view only, not in photos, video or other renders
- Terrain tools: sculpt brushes, ground-cover paint, elevation points and lines, overall slope, contours in the plan
- Present menu: saved views, high-resolution photos with effects, and video tours rendered to MP4 with music
- Smart Data: quantities, plant schedule and an editable cost estimate, with CSV export
- Construction documents: markup and cross sections on the plan, sheets with title block, legends, quantities and 3D views, exported as vector PDF, PNG or DXF, or printed
- Plot plan (image or PDF) and DXF import
- View in AR: export a USDZ at real-world or tabletop size, preview it in Quick Look, and send it to an iPhone, iPad or Apple Vision Pro for AR Quick Look; or save a GLB for Android AR, the web, Blender and other 3D apps
- Load Lot from Address: aerial imagery, terrain elevation and building footprints for a real property (the address is sent to OpenStreetMap)
- Inspector for each object type: sizes in feet and inches or meters, materials, colors, roof style and pitch
- The Site inspector shows an Apple satellite map for located projects, with the property address and closed property lines at the plan's rotation and scale
- Six native Studio appearances in **Settings → Appearance**; the choice is stored per account, syncs in the background, and remains available offline without changing a design's plan style
- Signed-in account projects stay in sync with Studio; with **Field visits** enabled, new visit revisions import automatically in the background, and account projects refresh periodically and when the app becomes active without replacing an open document underneath you
- **Share with Homeowner…** in the Client Directory makes the same proposal link as the web app (one per client, at `https://landscape-logics.web.app/p/…`): pick the designs and their names, a message and whether prices show, then copy, open or email the link, turn it off or on, and read the homeowner's favorite and comments, which are copied into each option's activity log. Deleting a client turns their link off
- **Present → Project Media…** lists a project's photos, renders and videos. Photos, 360° panoramas, path-traced renders and videos you save are added to it, and while signed in they sync with the account's media in Firebase Storage (`users/{uid}/media/{projectId}/…`), so they show on the web and in Windows, and theirs show here. Deleting an account project deletes its media too
- Signing out or switching accounts closes only that account's project editors, using the normal Save/Cancel/Don't Save flow before account data disappears; local projects in Documents or Desktop stay open

## Design with ChatGPT

Connect Landscape Logics to ChatGPT through [OpenAI Secure MCP Tunnel](https://developers.openai.com/api/docs/guides/secure-mcp-tunnels). ChatGPT can inspect the project you share, search the catalog, report quantities, and request plan and 3D images. With write access it can also edit that project. Edits appear in Landscape Logics' undo history and use the existing project file format.

### Set up once

You need a ChatGPT workspace that allows custom MCP servers, a private tunnel associated with that workspace, and a tunnel runtime key with **Tunnels Read + Use**. Whoever creates the tunnel needs **Tunnels Read + Manage**. Full read and write access is available on eligible Business, Enterprise, and Edu workspaces. Pro custom servers have read and fetch access. [ChatGPT workspace requirements](https://help.openai.com/en/articles/12584461-connecting-custom-mcp-servers-in-chatgpt)

1. Install [OpenAI's tunnel client](https://github.com/openai/tunnel-client#install-with-homebrew) on the Mac running Landscape Logics. Create or select a private tunnel in [OpenAI Platform tunnel settings](https://platform.openai.com/settings/organization/tunnels) and associate it with your ChatGPT workspace.
2. In Landscape Logics, open **Assistants → ChatGPT…**. **Copy Tunnel Setup Command** uses the installed app's helper path. The example below assumes the app is in Applications and Terminal is using zsh.

   ```zsh
   read -r 'CONTROL_PLANE_TUNNEL_ID?Tunnel ID: '
   read -rs 'CONTROL_PLANE_API_KEY?Tunnel runtime key: '
   printf '\n'
   export CONTROL_PLANE_API_KEY

   landscapelogics_helper='/Applications/Landscape Logics.app/Contents/Helpers/landscapelogics-mcp'
   tunnel-client init --sample sample_mcp_stdio_local --profile landscapelogics \
     --tunnel-id "$CONTROL_PLANE_TUNNEL_ID" \
     --mcp-command "'$landscapelogics_helper' --client chatgpt"
   tunnel-client doctor --profile landscapelogics --explain
   tunnel-client run --profile landscapelogics
   ```

3. While the tunnel is running, open [ChatGPT Plugins](https://chatgpt.com/plugins) on the web. Select **+ → Add custom MCP server**. Name it **Landscape Logics for Mac**, choose **Tunnel**, and select your private tunnel. For this local stdio setup select **No authentication** for the server connection. The tunnel runtime uses its OpenAI key. Create and install the plugin for your use. [ChatGPT custom MCP setup](https://developers.openai.com/api/docs/guides/custom-mcp-server)

On later sessions, load the runtime key into `CONTROL_PLANE_API_KEY` in the current terminal and run `tunnel-client run --profile landscapelogics`.

### Share and verify a project

1. Open a project in Landscape Logics and select **Assistants → ChatGPT… → Share This Project**. ChatGPT stays on that project while you work in other windows. If you ask ChatGPT to create a project, sharing moves to the new project.
2. Start a chat, mention **@Landscape Logics for Mac**, and ask “Summarize the current site and show me the plan.” Check the project name and plan image. On a disposable project with write access, ask it to add a small patio, then undo the edit in Landscape Logics.
3. Select **Stop Sharing** or close the shared project to end Landscape Logics' session. Keep one tunnel client running per tunnel ID while you use ChatGPT. Stop it with Control-C when you're done.

The helper runs over stdio and Landscape Logics communicates with it over loopback. The private tunnel reaches OpenAI over an outbound connection. For local troubleshooting, the [tunnel client's development proxy](https://github.com/openai/tunnel-client/blob/master/docs/development.md#mcp-tunnel-proxy-test-patterns) can verify the helper with `tunnel-client dev proxy --mcp-command "'$landscapelogics_helper' --client chatgpt" --print-json`. A successful local test verifies the connector independently of ChatGPT workspace access.

### Use Codex locally in the ChatGPT desktop app

For a local Codex chat, add a server under **Settings → MCP servers → Add server** and choose **STDIO**. Name it `landscapelogics-mac`, set the command to `/Applications/Landscape Logics.app/Contents/Helpers/landscapelogics-mcp`, and add `--client` and `chatgpt` as two arguments. Save and restart when prompted. Share a project in Landscape Logics, then use `/mcp` to check the connection in a new local Codex chat. Hosted ChatGPT Chat and Work use the private tunnel setup above. [Local MCP settings](https://learn.chatgpt.com/docs/extend/mcp)

## Design with Claude

Landscape Logics for Mac includes a connector that lets Claude Desktop or Claude Code design in the app, with the same 18 tools as the web version plus `export_ar`, which saves a USDZ for AR Quick Look or a GLB.

1. Choose **Landscape Logics for Mac > Add Connector to Claude Desktop**, then restart Claude Desktop. (For Claude Code: `claude mcp add landscapelogics-mac -- "/Applications/Landscape Logics.app/Contents/Helpers/landscapelogics-mcp"`.)
2. Open or create a project and choose **Assistants → Set Up AI Assistants…** in the toolbar, pick Claude and press **Turn On**. The Assistants button shows connection status. Landscape Logics remembers the Claude setting and reconnects next time.
3. Ask Claude to design. If Landscape Logics is closed, the connector opens it.

Claude works on the project window it opened with new_project, or otherwise the frontmost project window. Each change is one undo step named after the tool (for example "Claude: Add Object").

Both connectors listen only on your Mac (127.0.0.1) and reject browser connections. Claude uses ports 7521–7530 and ChatGPT uses 7531–7540. For local testing, set `LANDSCAPELOGICS_NATIVE_PORT` on both the app and helper to shift the starting port for both ranges.

## Layout

| Path | Contents |
|---|---|
| `Sources/LandscapeLogicsCore` | Model, geometry, catalogs, units, and shared assistant tools |
| `Sources/LandscapeLogicsApp` | SwiftUI documents, plan canvas, RealityKit scene, inspector, renderers, and assistant bridge |
| `Sources/LandscapeLogicsConnector` | `landscapelogics-mcp`, the stdio server bundled in the app's Helpers folder |
| `Tests/LandscapeLogicsCoreTests` | Tests, including a lossless round trip of a web project |
| `App/Info.plist` | App bundle settings |
| `scripts/` | Build script and icon generator |

## Debugging

`LANDSCAPELOGICS_DEBUG_SNAPSHOT_DIR=/some/folder` makes each opened document write `plan.png`, `scene.png` and `window.png` to that folder, rendered offscreen.
