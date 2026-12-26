# Landscape Logics and Realtime Landscaping Architect

This comparison uses Idea Spectrum’s Architect overview, pool and spa page, 2026 release notes, and help contents. [Product overview](https://ideaspectrum.com/professional-landscape-software/) · [Pool and spa design](https://ideaspectrum.com/swimming-pool-design-software/) · [2026 features](https://ideaspectrum.com/new-landscape-design-software/) · [Help](https://ideaspectrum.com/help/realtime/realtime-landscaping-plus-pro-and-architect.html)

| Workflow | What Landscape Logics already had | What this update adds |
| --- | --- | --- |
| Plan and 3D editing | Split plan and orbit views, outline and edge editing, measurements, and true DXF arcs | Click a 3D object to inspect it, choose CAD linework or color wash, create exact three-point and tangent arcs, and manage selection, visibility and locks in Design Objects |
| Houses and hardscape | House footprints, roof profiles, decks and railings, patios, paths, driveways, retaining walls, pergolas and kitchens | Editable recessed openings, shutters, and façade trim. Property Capture builds an editable façade from the footprint, known materials and storeys, and estimated door and window locations |
| Pools, spas and water | General hardscape, terrain and materials | Freeform pools, spas, ponds and streams with editable depth, liner, coping, elevation, entry stairs, spillover and fountain effects. Water features cut through terrain and ordinary hardscape and appear in sections and material quantities |
| Irrigation | Irrigation markup layer and generic utility lines | Pipe runs, valves and sprinkler heads with editable bearing, sweep and radius. Coverage is drawn to scale and included in DXF. Smart Data counts fixtures and measures pipe |
| Plants | Searchable plant catalog, mature dimensions, seasonal 3D models and planting schedules | Hardiness-zone filtering, estimated growth from placed size, currently used catalog filters, and lidar crown width and height for captured trees |
| Terrain and survey | Sculpting, contours, aerial basemaps, elevation grids and DXF or PDF/image tracing | Import CSV or tab-delimited survey points, center or fit them to the site, preserve the datum or zero at the lowest point |
| Materials, models and light | Procedural materials, objects, landscape fixtures, time of day, and real sun | Embedded USDZ assets and PBR texture imports, wider ground texture variation, snow cover, imported panoramic skies, recessed-window reflections, and globe, holiday and icicle string-light layouts |
| Client presentation | Saved views, photos and effects, storyboard MP4 with captions and music, vector PDF sheets and 3D exports | Layered design over a property photo with catalog cutouts and PNG export, saved-view lighting, equirectangular JPEG export, and Blender Cycles rendering for perspective photos and spherical panoramas |
| Quantities and quoting | Automatic materials and planting schedules, estimate overrides, and CSV export | Water and irrigation quantities and editable custom estimate lines for labor, delivery, excavation and other charges |

## Advanced workflows

| Workflow | Landscape Logics controls | Scope |
| --- | --- | --- |
| Asset collections | **Project Settings → Site → Design Library** | Includes original CAD symbols and editable scene presets. Library packs can embed models, surface materials, plant photos, symbols and presets with attribution. Idea Spectrum's collections require a separately supplied, licensed pack. |
| Pools and spas | **Draw → Shapes**, then select the basin | Set depth stations and grade direction, glass wall edges, seat and stair placement, width, rise and tread. Preview moving water, steam, spillway flow and jets. Cross sections and volume use the selected depth profile. |
| Irrigation | **Draw → Irrigation**, fixture inspector and **Smart Data** | Set valve pressure, pipe diameter and roughness, and each sprinkler’s nominal demand and pressure requirement. Snap pipe vertices and fixtures within 0.08 m. The report estimates friction and elevation losses for single-supply branched zones and flags loops, disconnected heads, multiple supplies and low pressure. |
| Roads and solids | **Draw → Transportation → Road Centerline** and **Draw → Shapes → Custom Shape** | Edit road alignments, lanes, shoulders, sidewalks, curbs, linework and crosswalks. Create boxes, spheres, cylinders, cones and tapered footprint extrusions with cutouts. Engineering-grade road grading and arbitrary mesh editing remain outside these tools. |
| Materials and motion | **Project Settings → Site**, environment settings, and the string-lights inspector | Project image decals onto site surfaces, and add height-map relief to compatible hardscape. Enable snowfall, birds or butterflies, and set string lights to twinkle or chase. |
| Drawings, models and surveys | **Project Settings → Site** | Open DXF and convert DWG through LibreDWG. Import USDZ and COLLADA directly. Use Blender for OBJ, FBX and glTF, and a compatible Blender importer for 3DS or SketchUp. Survey Elevations reads CSV, delimited text and the first visible worksheet in XLSX or XLSM files, using saved formula results. |
| Video | **Present → Video Storyboard → Renderer** | Choose Realtime or Blender Cycles for H.264 MP4 export. Camera moves, lighting, titles, captions and music use the storyboard timeline. Landscape Logics scene effects can animate in both renderers. |
| Property evidence | **Project Settings → Site → Surveyed Property Detail** | Apply field measurements and identified plants to a captured design. Place an existing scan at a measured scale or reconstruct overlapping site photographs on a Mac with RealityKit Object Capture support. Captured estimates require measured source data for exact façade and species details. |

## Library and field-survey files

Library packs are JSON documents with a `title` and an `attribution`. Optional `models` and `materials` use Landscape Logics’s embedded asset format. `plantPhotos` maps catalog plant IDs to base64 image data. `symbols` use normalized plan paths of two or more points. A preset’s `objects` use Landscape Logics’s design-object format. Placing a preset creates fresh object IDs.

Field survey JSON contains a `source` and optional `facade`, `plants`, and `replaceEstimatedPlants`. Coordinates are in local project meters. The `facade` can specify a `houseID`, `outline`, `wallHeight`, and `openings` using the Landscape Logics opening format. When replacing an outline, supply the openings together using the new edge indices. Each entry in `plants` has a catalog `species`, a `location` with `x` and `y`, and optional `height` and `spread`. `replaceEstimatedPlants` removes unlocked, unidentified estimates when the survey supplies plants.

## Windows port

Reuse the project data and algorithms in `LandscapeLogicsCore` for the new road, pool, irrigation, solid, decal, library and property-evidence fields. Port the SwiftUI and RealityKit editing and preview paths to Windows equivalents. The Blender job script is shared across platforms. Windows needs its own process discovery, H.264 encoder, archive reader, COLLADA conversion and photogrammetry integration.
