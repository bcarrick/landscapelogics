# Landscape Logics legacy Windows shell

Legacy Tauri v2 shell for the Landscape Logics Studio code. The supported Windows application is the native WinUI build in `apps/winui`; this folder remains for local compatibility work and shared Windows edition/MCP resources and is not released.

It lives in the landscapelogics monorepo as `apps/windows`: a Tauri shell around the shared Studio code in `packages/studio`. Only `edition.tsx` (the Windows edition), `platform.ts` (Tauri dialogs, disk access, Rust HTTP, LiDAR jobs), `src-tauri/` and the scripts here are specific to Windows. Paths below that start with `src/` are in `packages/studio`.

It opens and saves `.groundwork.json` (format `"groundwork"`, version `1`) project files compatible with **Landscape Logics for Mac** (macOS).

## Release status

The Tauri shell has no GitHub Actions release workflow and does not publish `windows-v*` tags or installers. Install Landscape Logics for Windows from the supported [WinUI release](../winui/README.md) instead.

## What's Included

- **2D Plan & 3D Viewport**: full drawing/editing tools, houses with straight-skeleton roofs & openings, walls/fences/gates, hardscape & coping, wood decks with framing & stairs, planters, pergolas, outdoor kitchens, custom shapes
- **Procedural Libraries**: 270 procedural materials, all 403 plant species, 220 3D objects
- **Terrain & Environment**: slope, elevation points/lines, 3D sculpt & ground-cover paint, contours, cut/fill volumes, real sun position, dusk/night lights & fire, walk/fly modes
- **Workflows & Exports**: Smart Data (quantities & cost estimate CSV), Construction documents (markup, cross sections, page layouts, PDF/PNG/DXF), Presentation (8K photos, 360° panoramas, Photo Design, MP4 video tours, GLB / OBJ / USDZ export), GIS Load Lot from Address
- **Windows Property Capture**: Capture Property from Address downloads Esri World Imagery (top-down, annotated with OSM outline/scale bar/north arrow, and close-up), USGS public-domain aerials, 300 m OSM street map, Terrarium terrain slope, optional Google Street View, Google Static Satellite and Google 3D views (Photorealistic 3D Tiles, landscape first; with your API key, see [Turning on the Google sources](../../README.md#turning-on-the-google-sources-street-view-satellite-3d-views)), labeled contact sheets, `metadata.json`, and `context.md` (with the prompt for Claude or ChatGPT to finish the design in Landscape Logics through the Landscape Logics MCP server) into a folder named `<address>.groundwork` (in `Documents\Landscape Logics Property Captures`), the same name Landscape Logics for Mac uses. It also writes `<address>.gwnative` into the folder: a Landscape Logics design with the aerial photo and terrain, the house from its outline (with windows and a street-side door), neighboring buildings, measured trees and shrubs as placeholders when lidar is on, and a saved view matching each Street View photo. **Open in Landscape Logics** in the finished capture window opens it. The USGS lidar analysis (`src-tauri/resources/lidar_analyze.py`) is the same script Landscape Logics for Mac runs; edit it there and copy it here with `npm run lidar:sync` (`-- --check` only compares).
- **Files shared with Landscape Logics for Mac**: Export saves `<name>.gwnative` (the Save dialog also offers `.groundwork.json`), and Open reads both, from either app. The few fields the two apps store differently (ground texture variation, imported sky, plan style, photo design, imported models and materials, estimate line items, and pools/spas/ponds/streams) are converted when a file is saved or opened (`src/app/interop.ts`), and fields only one app knows are carried through untouched, so a design can go Windows → Mac → Windows or the reverse without losing anything either app made. `scripts/mac-compat/check_mac_compat.py` reads the Mac app's Swift model and reports anything in a file that Landscape Logics for Mac would refuse to open:

  ```
  python scripts/mac-compat/check_mac_compat.py ../mac/Sources/GroundworkCore "My Design.gwnative"
  ```
- **ChatGPT & Claude Assistants**: Top-bar **Assistants** menu with ChatGPT Secure MCP Tunnel setup (PowerShell), local Codex support, Claude connect, and a bundled Windows `landscapelogics-mcp.exe` sidecar inside the installer. The tools it offers (`src-tauri/mcp/src/tool_schemas.json`) are generated from the web connector (`mcp/server.mjs` at the top of the monorepo), since both apps run the same `src/agent/agentTools.ts`: after a tool changes there, run `npm run mcp:schemas` (or add `-- --check` to only test it)
- **Native Windows File Dialogs**: `.gwnative` and `.groundwork.json`, PDF, PNG/JPG, DXF, CSV, GLB, USDZ, and MP4 exports open Windows native Save/Open dialogs via Tauri v2, alongside local IndexedDB autosave

## Working in the editor

With nothing selected, the right-hand inspector shows Project Settings in four tabs: **Site** (lot size, site data imports, terrain), **Scene** (time of day, lighting, sky and season), **Analysis** (setbacks, sun hours, drainage) and **Details** (client, pipeline, object list). Only the most-used section of each tab starts open; the others collapse to a one-line summary and remember whether you opened them.

The first time you use each tool, shape or mode, a short tip explains it and lists its keys (Ctrl, Shift, Enter, Delete). Each tip shows once; turn tips off, or show them all again, under Settings → Tool tips. The tips live in `src/ui/tips.tsx`, with the same ids and text as Landscape Logics on the web and Landscape Logics for Mac.

## Local Development Prerequisites (Windows 10 / 11)

1. **Node.js 22+** — https://nodejs.org
2. **Rust toolchain (rustup)** — https://rustup.rs
3. **Visual Studio C++ Build Tools** (Desktop development with C++)
4. **WebView2 Runtime** — pre-installed on Windows 11 (and most Windows 10 systems)

```powershell
npm install            # at the top of the monorepo
cd apps/windows
npm run tauri dev
```

To build a local legacy Tauri bundle:

```powershell
npm run tauri build
```

See [ROADMAP.md](ROADMAP.md) for remaining parity items with Landscape Logics for Mac.
