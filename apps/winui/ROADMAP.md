# Landscape Logics for Windows Roadmap

This roadmap tracks Landscape Logics for Windows. The Windows app and installer are the native WinUI build in `apps/winui`; the earlier Tauri v2 shell was removed from this repository, and the Tauri items below are history.

## Status

### Phase 1: Full App + One-Click Windows Installer (Done)
- [x] Tauri v2 Rust shell with Windows NSIS (`currentUser`, silent WebView2 bootstrapper) & MSI bundles
- [x] Landscape Logics app icons (`32x32.png`, `128x128.png`, `128x128@2x.png`, multi-size `icon.ico`)
- [x] Historical Tauri cloud builds completed; release automation moved to `.github/workflows/release-winui.yml`
- [x] Full React + TypeScript + Three.js Landscape Logics engine integrated (`src/`)
- [x] Native Windows Open/Save dialogs wired for `.landscapelogics.json`, `.landscapelogics`, PDF, PNG/JPG, DXF, CSV, GLB, USDZ, and MP4 exports

### Phase 2: Realtime Landscaping Architect & Mac Native Parity (Done)
- [x] **Schema v1 compatibility**: round-trip support for `hardscape.water`, `opening.recess`, `house.facadeDetail`, `plant.crownScale` & `estimatedExisting`, `item.modelAsset` & `modelSize`, irrigation markup (`irr` layer: `irrigationPipe`, `sprinkler`, `irrigationValve`), `planAppearance`, `photoDesign`, `importedModels`, `importedMaterials`, `initialCameraID`, `customEstimateItems`, `env.plantGrowthYears`, `env.groundVariation`, `env.snowCover`, `env.importedSky`, and `SavedCamera.sunDate`/`realSun`
- [x] **Water features**: freeform pools, spas, ponds, and streams with editable depth, water level, tint, liner, coping, entry stairs, spillover weir, spa jets, underwater lighting, terrain basin carving, cross sections, 2D plan rendering, DXF `WATER` layer, and Smart Data / estimate quantities
- [x] **Irrigation**: pipes, valves, and sprinkler heads with editable radius, bearing, sweep, GPM flow, zone, 2D coverage arcs, Smart Data / estimate quantities, and DXF `IRRIGATION` layer export
- [x] **Editor & Plants**: searchable Design Objects list with visibility/lock toggles, CAD & Color Wash plan styles, USDA Hardiness Zone & Currently Used plant filters, Plant Growth Preview (`plantGrowthYears`), independent crown spread (`crownScale`), recessed openings, shutters, string lights
- [x] **Imports & Appearance**: CSV/TSV survey elevation import, snow cover shader, ground variation anti-repetition, imported 360° panoramic skies
- [x] **Presentation & Estimates**: 360° equirectangular JPEG panorama export, saved-view lighting (`sunDate`/`realSun`), initial camera launch (`initialCameraID`), layered Photo-Based Design with PNG export, editable custom estimate lines (labor/delivery/permits)
- [x] **Assistant tools**: `add_object` extended with `pool`, `spa`, `pond`, `stream`, `irrigation_pipe`, `sprinkler`, `irrigation_valve`; opening `recess` support; lock enforcement in `update_object`, `add_opening`, and `delete_objects`

### Phase 3: Remaining Open Gaps & Follow-Ups

See [FEATURE_COMPARISON.md](FEATURE_COMPARISON.md) for the full comparison. Remaining open items include:

- [ ] **Blender Cycles Windows runner**: covers stills and panoramas (reuse `path_trace.py` once synced from Mac Native and launch `blender.exe`); Video Storyboard remains on Landscape Logics' realtime renderer
- [ ] **Additional import formats**: DWG, FBX, 3DS, DAE, OBJ, SKP, and direct spreadsheet survey imports remain open *(native imports cover USDZ, images, PDF, DXF, and CSV/TSV survey text; exports cover GLB, OBJ, and USDZ)*
- [ ] **Runtime loaders for embedded assets**: load embedded `importedModels` (USDZ/GLB) and custom PBR `importedMaterials` at runtime (preserved losslessly in project files today)
- [ ] **Advanced pools & irrigation**: custom seats and treads, multi-level profiles, glass walls, and animated steam, spillways, flow, and jets *(irrigation coverage is geometric)*
- [ ] **Roads, general 3D modeling & effects**: advanced road suite, general 3D modeling tools, projection decals, displacement maps, animated wildlife and snowfall, and animated holiday effects
- [ ] **Licensed/original asset libraries**: manufacturer catalogs, plant photo library, CAD symbol collection, and preset library require their own licensed or original collections
- [ ] **Property Capture geometry**: captured geometry combines source measurements with editable estimates; exact façade geometry, planting species, and property photogrammetry require additional source data
- [ ] **Windows polish**: merge expanded 403-species plant catalog (`public/catalogs/plants.json`), exact 3-point & tangent arc tools, optional Windows MCP helper (`landscapelogics-mcp.exe`), and Authenticode code signing
