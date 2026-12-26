# Landscape Logics Field visit package, version 1

This is the format Landscape Logics Field uses to hand a site visit to Landscape Logics Studio: a ZIP file (the *package*) and, for cloud sync, a Firestore record that points to it. Every writer must produce exactly this, and every reader may rely on it.

| | Code |
|---|---|
| Writers | One shared writer, `src/field/files.ts` (`visitPackageText`), makes every text file. The Field web app zips it with its blobs (`exportVisit`). Field for iOS (`ios/App/App/FieldExport.swift`, `FieldPackageWriter`) and Android (`android/.../FieldPackageWriter.java`) run it in the bundled engine page (`google3d.html`, `window.gwFieldPackage`) and add every media file it lists, including downloaded job-pack maps (`exportVisitZip`). |
| Firestore record writers | Field for iOS: `ios/App/App/FieldCrm.swift` (`uploadVisit`) · Field for Android: `android/.../FieldCrm.java` (`uploadVisit`) |
| Readers | Field: `apps/field/src/field/files.ts` (`decodeVisit`) · Landscape Logics web app: `packages/studio/src/app/fieldVisitImport.ts`, `packages/studio/src/cloud/fieldVisitModel.ts` and `apps/web/firestore.rules` / `storage.rules` · Landscape Logics for Mac, design only: `apps/mac/Sources/LandscapeLogicsCore/Model/FieldDesign.swift` · Self-hosted inbox: `server/field-inbox.mjs` (stores packages without opening them) |
| Checker | `src/field/packageSpec.ts` (`checkVisitPackage`) lists every way a ZIP differs from this spec |
| Sample packages | `tests/fixtures/field-visit/ios-practice.zip` (written by Field for iOS) and `web-practice.zip` (written by the Field web app), both for the fictional practice property. They now include the downloaded pack and map; the tests separately verify that omitting a pack remains valid. |
| Tests | `npm run test:package` here (also `npm run test:package -- <visit.zip>` to check any package, such as one exported from Field for Android) · `packages/studio/tests/unit/fieldVisitPackage.test.ts` · `FieldDesignTests.swift` in `apps/mac` |

Coordinates on the map are WGS84 `[longitude, latitude]`. Times are milliseconds since 1970 (UTC). Ids are lowercase UUIDs unless noted.

## The ZIP

Everything is inside one folder named `<title>.landscapelogics/`, where `<title>` is the visit title made safe for file names (`captureFolderName` in `src/gis/captureDesign.ts`: no `<>:"/\|?*` or control characters, spaces collapsed, at most 120 characters). Nothing else may be in the ZIP. Packages from before December 2026 have a `<title>.groundwork/` folder and a `<title>.gwnative` design; readers accept both. Entries may be stored or deflated; folder entries are optional.

| File | Required | Contents |
|---|---|---|
| `metadata.json` | yes | The property report, with the visit itself under `fieldVisit` (below) |
| `zones.geojson` | yes | The zones the crew drew or walked (below) |
| `context.md` | yes | A readable summary for people and AI tools (notes, walk and talk, checklist, photos, 3D views, and how to build the property in Landscape Logics through its MCP tools). Free text; readers don't parse it |
| `<title>.landscapelogics` | yes, exactly one | The visit as a Landscape Logics design (below) |
| `job-pack.json` | with a downloaded job pack | The full offline pack metadata: `bounds`, `imagery`, `buildings`, `terrain`, optional `savedAt`, and a `tiles` list. Each tile contains `id`, `file`, and `bounds` |
| `maps/<name>.jpg` | for each downloaded map tile | The referenced raster map; `.png` and `.webp` are also allowed. Names must be safe lowercase `maps/<name>.<extension>` paths |
| `elevation.json` | no | The terrain grid from the job pack (below) |
| `photos/<id>.jpg` | for each photo | `.jpg`, `.png` or `.webp`, named after the photo's id |
| `memos/<id>.m4a` | for each note with audio | `.m4a` or `.webm`, named after the note's id |
| `3d-orbit/orbit_*.jpg`, `3d-orbit/flyover_*.jpg` | for each 3D view | Google Photorealistic 3D Tiles (`orbit_`) and Apple Maps 3D Flyover (`flyover_`) views of the property, listed in `fieldVisit.views3d` |

Every photo, memo and 3D view file must be referenced by a photo, note or 3D view in `fieldVisit`, every map must be referenced by `job-pack.json`, and every reference must have its file. Paths must be unique. No other files are allowed.

Limits: the ZIP is at most 200 MB, matching the account Storage cap and the phone/upload/open limit, and the files inside add up to at most 400 MB. The Field web writer feeds fflate's streaming `Zip` with bounded media slices, tracks compressed output and expanded input while writing, and assembles the emitted chunks into the download Blob; it does not hold every uncompressed media array and a full ZIP array at the same time. A visit without a job pack is still a valid package.

## metadata.json

The property report Landscape Logics' Property Capture also writes (`PropertyReport` in `packages/studio/src/gis/captureReport.ts`), plus `fieldVisit`. Readers need these report fields:

| Field | Type | Meaning |
|---|---|---|
| `lat`, `lon` | number | The visit's origin: where the local east/north meters in this package are measured from |
| `designFile` | string | The name of the `.landscapelogics` file in the folder |
| `images` | list | One entry per photo, in the same order as `fieldVisit.photos`: `file`, `description`, `camera` ([x, y, height] in local meters), `headingDeg`, `lookDownDeg`, `fovDeg` and so on. Then one entry per 3D view, `kind` `"orbit"`, landscape views first, then the yard, then the house |

The other report fields (`address`, `parcel`, `sources`, `notes`, `features`, `neighbors` and so on) are informational.

### fieldVisit

| Field | Type | Meaning |
|---|---|---|
| `version` | `1` | This spec's version |
| `id` | UUID | The visit. Stays the same across revisions |
| `revision` | integer ≥ 1 | Goes up each time the phone saves the visit; Studio puts every revision in the visit's one project |
| `created`, `updated` | ms | |
| `title` | string | |
| `target` | `[lon, lat]` | The property the visit is for |
| `origin` | `[lon, lat]` | Same as the report's `lon`, `lat` |
| `parcel` | object, optional | `{ id, record, rings }`: the parcel the crew opened, with its outline rings in `[lon, lat]` |
| `projectId`, `projectName` | string, optional | The Studio CRM project the visit is linked to |
| `photos` | list | `{ id, file, created, fix?, zoneId?, parcelId?, checkpointId?, parcelMatch?, heading?, lookDown?, reference?, fovDeg? }` |
| `notes` | list | `{ id, created, text, zoneId?, file?, transcription?, walkId?, photoId? }`. A note with `walkId` is one stretch of a walk and talk (below) |
| `tasks` | list | The proposal checklist: `{ tag, done, zoneId? }` |
| `views3d` | list, optional | 3D views taken on the phone, one set per source: `{ source, captured, views, sources, notes }`. Each view is `{ file, ring, description, headingDeg, lookDownDeg, fovDeg?, distanceM, camera, key, attribution? }`: `ring` is `landscape`, `yard`, `yard-low` or `house`, and `camera` is [x, y, z] meters from the origin (z above the ground at the aim point). The set's `sources` and `notes` are also in the report's `sources` and `notes` |

Optional fields may be left out or `null`. Allowed values:

- `photos[].file`: `photos/<id>.jpg` (or `.png`, `.webp`); `notes[].file`: `memos/<id>.m4a` (or `.webm`).
- `zoneId` (photos, notes, tasks): the id of a zone in `zones.geojson`; none means the whole property.
- `fix`: `{ point: [lon, lat], accuracy (m), altitude (m or null), time (ms) }`.
- `heading`, `lookDown`, `fovDeg`: degrees. `reference`: `"true"` or `"magnetic"` (north for `heading`).
- `parcelMatch`: `"gps"` or `"visit"`. `transcription`: `"recorded"` or `"transcribed"`.
- `notes[].walkId`: a lowercase UUID shared by every stretch of one walk and talk. `notes[].photoId`: only on a walk note, the id of a photo in `photos`, the one taken right after that stretch, so the words describe what that photo shows. A walk note with no `photoId` was said after the last photo (or the photo was cancelled). Readers that don't know walks read these as ordinary memo notes.
- `tasks[].tag`: one of `Drainage issue`, `Remove tree`, `Client wants patio`, `Sun/shade` (`tags` in `src/field/model.ts`, `proposalTags` in iOS, `TAGS` in Android).

## zones.geojson

A GeoJSON `FeatureCollection` with one `Feature` per zone:

- `id`: the zone's id, unique in the package.
- `properties`: `name`, `kind`, `method` (`"map"` or `"gps"`), `localMeters` (the points in local east/north meters from the origin), and the optional numbers `mapFeet`, `mapSqFt`, `tapeFeet`, `tapeSqFt`, `traceAccuracyM`.
- `geometry`, by kind:

| Kind | Geometry |
|---|---|
| `bed`, `lawn`, `hardscape` | `Polygon` with one closed ring (first point repeated last), at least three distinct points |
| `edge` | `LineString`, at least two points |
| `tree`, `spigot`, `utility`, `slope` | `Point` |

## The design (.landscapelogics)

The visit as a Landscape Logics design, so it opens in Studio and in Landscape Logics for Mac without the rest of the package. Either:

- **Field's slim design** (Field for iOS and Android): the project model with no `format` field, the project name in `info.name` and the units in `site.units`, and objects that carry only what Field knows: `propertyLine` (the parcel), `hardscape` (bed, lawn and other areas), `guide` (measured edges), `plant` (trees), `label` (spigots, utilities, slopes), saved views from the photos, the terrain grid, and the checklist in `crm.fieldChecklist`. Readers fill in every other field from the defaults for a new project or object (`fromFieldDesign` and `migrate` in the web app's `projectFile.ts`; `FieldDesign.swift` on the Mac).
- **A complete project file** (the Field web app): `format: "groundwork"`, `version: 1`, the same file Studio saves.

Both have `version: 1` and an `objects` list where every object has an `id` and a `type`.

## elevation.json

The job pack's terrain: `{ bounds: [west, south, east, north], size, values }`, with `size` from 2 to 361 and `size × size` heights in meters above sea level, south row first. Readers ignore a grid that doesn't fit these rules.

## job-pack.json

When a visit has a downloaded offline job pack, `job-pack.json` preserves its complete metadata:

```json
{
  "bounds": [-77.65, 43.12, -77.63, 43.14],
  "imagery": "Imagery source and attribution",
  "buildings": [],
  "terrain": { "bounds": [-77.65, 43.12, -77.63, 43.14], "size": 2, "values": [100, 100, 100, 100] },
  "savedAt": 1700000000000,
  "tiles": [
    { "id": "nys-0", "file": "maps/nys-0.png", "bounds": [-77.65, 43.12, -77.63, 43.14] }
  ]
}
```

Pack and tile bounds are geographic `[west, south, east, north]`, have finite coordinates with west < east and south < north. Writers save pack bounds that contain every tile: the NYS imagery service returns each tile's extent stretched north and south of the box it was asked for, so the pack bounds are the union of the visit's box and every tile (Field 0.2.2 and later; packs saved earlier are widened when they are next read or packaged). Readers accept a tile that sticks out past the pack bounds as long as it overlaps them, because packages from Field 0.2.1 and earlier have such tiles. Map names contain no traversal, absolute path, backslash, URL encoding or duplicate file reference. The referenced file is included under `maps/`; downloaded tiles are stored, not placeholder URLs.

## Cloud sync

Field for iOS and Android upload the package to Firebase Storage, then write its record in Firestore, in the signed-in account's own folder:

- Storage: `users/{uid}/fieldVisits/{visitId}/{packageId}`, where `packageId` is a new lowercase UUID plus `.zip` for every upload, with content type `application/zip`.
- Firestore: `users/{uid}/fieldVisits/{visitId}`, with exactly these fields:

| Field | Type | Meaning |
|---|---|---|
| `schemaVersion` | `1` | |
| `title` | string, at most 500 characters | The visit title (the phones cut it to 240) |
| `revision` | integer ≥ 1 | The package's `fieldVisit.revision`; never goes backwards |
| `projectId` | string | The linked CRM project, or `''` |
| `updatedAt` | server timestamp | |
| `bytes` | integer | The package size |
| `packageId` | string | The Storage file name above |

The phones write the record whole (a set, not a merge), on every upload, as soon as an edit is saved and the phone is online; no tap is needed for a visit started while signed in. Studio adds one field of its own, `seenRevision` (integer, at most `revision`), when the designer opens the visit's project; it's what clears the project's blue "new" dot on every device. Because the phone's next save replaces the record, that field drops off and the newer revision shows as new again. Phones ignore it.

`visitId`, `projectId` (when set) and `packageId` match `^[A-Za-z0-9._-]{1,200}$`. The web app's `apps/web/firestore.rules` and `apps/web/storage.rules` enforce this record and path, and its `parseVisitDoc` skips any record that doesn't match.

## Changing the format

Adding an optional field that older readers can ignore doesn't need a new version. Any other change (renaming, removing or retyping a field, a new required file, new zone kinds or checklist tags) needs `version: 2` in `fieldVisit` (and `schemaVersion: 2` for a changed record), because readers refuse versions they don't know. When the format changes, update this document, `src/field/packageSpec.ts`, all three writers and the sample packages together.
