# Landscape Logics for Mac roadmap

Landscape Logics for Mac is a full rewrite of Landscape Logics as a Mac app in Swift, SwiftUI and RealityKit. It replaces the web app (bcarrick/landscapelogics), which is frozen: no new work goes into it.

## Decisions

| Topic | Decision |
|---|---|
| Repository | `apps/mac` in the landscapelogics monorepo (Dec 2026), its own Swift package next to the shared TypeScript code; it started as the separate landscapelogics-native repo |
| Platforms | macOS 15 and later, Apple silicon and Intel |
| UI | SwiftUI, with AppKit views where SwiftUI falls short (the 2D plan canvas) |
| 3D | RealityKit (`RealityView`), custom meshes built from the project model |
| File format | The web app's project JSON format, version 1, so existing projects open unchanged |
| Documents | Standard Mac documents (`DocumentGroup`): open, save, autosave, versions, undo |
| Claude | Required from the first version. Same tool contract as the web app's connector |
| Claude connector | A Swift helper (`landscapelogics-mcp`) inside the app bundle, on port 7521. No Node.js needed. The web connector keeps port 7520, so both can be installed |
| Connecting | Manual: a **Connect to Claude** button in the app |
| App closed | The connector launches Landscape Logics and waits for the user to connect |
| Web app | Frozen and kept as is (bcarrick/landscapelogics, hosted on Firebase). The WebKit Mac wrapper was removed on 2026-11-30 |

## Architecture

```
Sources/
  LandscapeLogicsCore/       Platform-independent code, unit tested
    Model/              Codable project model (mirrors the web app's src/model/types.ts)
    Geometry/           Arc-aware paths, polygons, triangulation, offsets
    Catalog/            Plants (403), objects (220), materials (270), loaded from JSON
    Terrain/            Heightfield, slope, constraints, sculpt, contours (phase 2)
    Agent/              Claude tool implementations (phase 1b)
  LandscapeLogicsApp/        The SwiftUI app: documents, editor, plan canvas, 3D view, inspector
  LandscapeLogicsConnector/  landscapelogics-mcp: the MCP server Claude starts (stdio), bridged to the app
```

### Claude integration

The connector and app talk the same way the web app does today, so the tool contract stays identical:

1. Claude Desktop (or Claude Code) starts `Landscape Logics.app/Contents/Helpers/landscapelogics-mcp` over stdio.
2. The helper listens on `127.0.0.1:7521`, refuses connections from web pages, and launches Landscape Logics if it isn't running.
3. The user clicks **Connect to Claude** in Landscape Logics. The app connects over a local WebSocket.
4. The helper forwards each tool call to the app. The app runs it as one undoable edit on the open document and returns text and, for renders, an image.

The 18 tools match the web connector: `get_design`, `search_catalog`, `new_project`, `set_site`, `load_lot_from_address`, `add_object`, `add_opening`, `place_plants`, `place_items`, `update_object`, `delete_objects`, `set_terrain`, `set_environment`, `render_3d`, `render_plan`, `get_quantities`, `save_project`, `undo`. Each tool is enabled once the feature behind it exists natively.

## Phases

Rough sizes are relative, not dates.

### Phase 1: foundation and core design loop
- [x] Repo, Swift package, build script for the app bundle
- [x] Codable model that round-trips the web format, with tests against real projects
- [x] Arc-aware path math, polygon area, centroid, hit testing, triangulation
- [x] Plant, object and material catalogs
- [x] Document app: new, open, save `.landscapelogics.json`, undo and redo
- [x] 2D plan: site, objects, plants, labels; pan, zoom, select, move, delete
- [x] Offscreen plan and 3D renderers (for Claude's render tools and tests)
- [x] 3D view: terrain plane, houses (hip, gable and shed roofs on rectangles; flat roofs on other outlines until phase 2), hardscape, decks, planters, walls, fences, custom shapes, pergolas, steps, kitchens, plants, objects
- [x] Inspector for the selected object
- [x] Drawing tools: rectangle shapes; click-to-place polylines for walls, retaining walls, fences, hedges
- [x] Drawing tools: free polygons (click points with any shape tool; drag still draws a rectangle), with arcs from edge handles
- [x] Plant and object library with search; click to place
- [x] Point editing: drag corners, drag edge handles to curve (near the chord snaps straight), double-click an edge to add a point, Option-click or right-click to delete; house doors, windows and roof edge settings follow their edges

### Phase 1b: Claude
- [x] `landscapelogics-mcp` helper (stdio MCP server + local WebSocket bridge on port 7521), bundled in the app
- [x] Connect to Claude button and status in the toolbar (the choice is remembered, so the app reconnects after a restart)
- [x] All 18 tools answer. Fully working: get_design, search_catalog, new_project, set_site, add_object, add_opening, place_plants, place_items, update_object, delete_objects, render_3d, render_plan, save_project, undo
- [x] Partly working: set_terrain and set_environment store their settings, but the 3D view doesn't show them yet; get_quantities has no cost estimate yet
- [x] load_lot_from_address (done with GIS in phase 3)
- [x] Launch Landscape Logics from the helper when it isn't running
- [x] Claude Desktop setup: Landscape Logics for Mac > Add Connector to Claude Desktop

### Phase 2: fidelity (done, except fog)
- [x] Procedural materials: all 270 generators ported to Core Graphics, byte-identical to the web output (albedo, normal, roughness), about 21 ms each; applied at real-world scale in 3D
- [x] Procedural plant models: all 33 web forms (trees, conifers, palms, shrubs, perennials, grasses, ferns, tropicals, succulents, cacti, yuccas, bamboo, vines, topiary), shared meshes per species and seed variant
- [x] Object models: all 220 (furniture, dining, kitchen, fire, lighting, shade, pots, decor, structures, play, utility, rocks, vehicles, people, animals) with color slots, shared meshes, and lamp parts that glow when lights are on
- [x] Terrain: slope, elevation points and lines, sculpt and GIS grids (read from files), grading by houses, patios, decks and planters, retaining wall backfill, contours in the plan, cut/fill volumes; every object sits on the ground
- [x] Terrain editing tools: raise, lower, smooth and flatten brushes, ground-cover paint (with erase), elevation points and terrain lines, overall slope controls, clear sculpting and paint
- [x] Polygon offsets (miter, round, square joins), strokes and booleans in pure Swift; used for grading and planter insets
- [x] Slabs with holes, hardscape coping with lip and raise, planter walls with caps, fill and curbs, mitered corners on level walls
- [x] Roofs from a straight skeleton (hip, gable, shed, flat, per-edge gables and hips) for any simple outline, with gable walls and fascia
- [x] House openings: doors, windows, picture windows, French doors, sliders, garage doors (framed panels on the wall face; windows glow at night)
- [x] Deck stairs; railings that open at stairs and skip house walls; all 13 fence styles; gates; wall pillars with caps
- [x] Deck boards at the board angle, picture-frame border, fascia, skirt or exposed framing (joists, beams, posts on footings)
- [x] Time of day and real sun (date and location), warm low sun, dusk and night skies, fixture lights, fire light, glowing windows
- [x] Seasons for plants (spring bloom, fall color, bare winter branches)
- [x] Surroundings: suburban (neighbor houses and trees), forest, meadow, mountains, desert, ocean
- [x] Fog in the live 3D view (a depth-based post-process with the horizon color). Photos, video and other offscreen renders have no fog: RealityKit's offscreen renderer doesn't expose depth, and a depth-pass material would need the Metal Toolchain at build time
- [x] Environment controls in the inspector: time, real sun and date, season, surroundings, landscape lights, fire, fog

### Phase 3: finalize
- [x] Smart Data: quantities for every category (with step code checks), plant schedule, editable cost estimate saved with the project, CSV export; Claude's get_quantities matches the web format
- [x] Construction: markup tools on layers (utility lines with repeating labels, dimensions, text, callouts, revision clouds, arrows, rectangles, circles), cross-section lines and profiles, a page editor (templates, paper sizes, drag and resize blocks, engineering scales), vector PDF, printing, PNG and DXF export
- [x] Presentation: own orbit camera in the 3D view (drag, pan, scroll, pinch, animated moves), saved views (Claude can render them by name), photos up to 8K with 7 effects and captions, video storyboard to H.264 MP4 (holds, smooth/linear/fade/cut transitions, per-view time of day, title, captions, music with fade-out)
- [x] Walk and fly modes: first-person look and keyboard movement, walking at 1.65 m eye height over the walkable surface with collisions against houses, walls, fences and hedges (gates open, low seat walls can be stepped over), flying with up and down keys
- [x] AR: USDZ export (UsdPreviewSurface materials with the procedural textures, instanced plants, real-world or tabletop scale, passes `usdchecker --arkit`), Quick Look preview, sharing, and Claude's export_ar
- [x] GLB export: binary glTF 2.0 from the same scene (metallic-roughness materials, cutout leaves, shared plant meshes, embedded JPEG/PNG textures); checked by loading in three.js
- [x] OBJ export for Unity and Blender without add-ons (flattened instances, baked tiling and tints, grayscale cutout masks, PBR MTL extension); File > Export 3D Model with GLB, OBJ and USDZ; checked by loading in three.js. Not yet opened in Blender or Unity themselves
- [x] GIS: address lookup (OpenStreetMap), aerial imagery (Esri or USGS) in the plan and draped on the 3D terrain, elevation (Terrarium tiles, bilinear), building footprints (Overpass, with a mirror fallback); Claude's load_lot_from_address works natively
- [x] Plot plan and DXF import: images or PDFs as the plan background with two-click scale calibration; DXF lines, polylines, arcs, circles and text as markup or hardscape

### Phase 4: release
- [ ] Developer ID signing and notarization: `scripts/release.sh` is ready (hardened runtime, signed DMG, notarytool, stapling) and tested ad hoc; it needs a Developer ID certificate and notary credentials to run for real
- [x] Performance pass on large projects (stress test: 1,945 objects on a 300 by 400 ft lot, release build):
  - The 3D view updates incrementally: moving a plant or item takes 3 ms (was 550 ms), moving a patio, wall or deck 90 ms (was 550 ms)
  - Opening a large design shows the ground and structures in 0.3 s and fills in plants over the next frames instead of freezing for 2.8 s
  - The neighborhood is cached, so full renders for photos, video and export are about 40% faster
  - Plan drawing (44 ms), loading and saving (11 to 12 ms), Smart Data (4 ms) were already fast
  - `LANDSCAPELOGICS_DEBUG_PERF=1` reruns the measurements and checks the live scene against a fresh build
- [x] Retire the WebKit Mac app: removed from bcarrick/landscapelogics (the web app itself is unchanged) and uninstalled

## Porting notes

- Plan coordinates: x east, y north, meters. 3D: (x, height, -y). Rotation is counter-clockwise in plan, which is a positive rotation about +Y in RealityKit.
- Paths use DXF bulges (`b` = tan(sweep/4)) exactly as in the web app's `src/geom/path.ts`.
- Fields the native app doesn't use yet (pages, storyboard, cameras, markup and so on) are kept as raw JSON so saving never drops data.
- The Claude connector's tools (`Sources/LandscapeLogicsConnector/ToolSchemas.swift`) match the web connector's except for the differences listed in `scripts/check-tool-schemas.mjs`; run it after either changes. `AgentToolSchemaTests` checks that the Mac code reads every option the list offers.
- Catalog JSON in `Sources/LandscapeLogicsCore/Resources` (plants, items, materials, wall presets) is generated from the web app's TypeScript catalogs: don't edit it here. After a catalog changes there, run `npm run catalogs:native` at the top of the monorepo (`-- --check` only compares).
