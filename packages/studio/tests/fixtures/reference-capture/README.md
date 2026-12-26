# Reference capture: 1144 Amberwood Lane, Webster NY

One real Property Capture, kept in the repo so changes to the capture prompt and `context.md` can be checked
against the same property every time, instead of judged by eye on whatever was captured last.

## What's here

| File | What it is |
|---|---|
| `metadata.json` | The capture's full report (the same file the capture writes). Everything else is generated from it. |
| `*.landscapelogics` | The starting design the capture wrote (what `get_design` returns before the assistant builds). |
| `aerial/`, `street-level/`, … | Only the images the prompt starts with, shrunk to keep the repo small. |
| `snapshots/` | `context.md` and the prompt(s) as the current code writes them for this capture. |
| `ground-truth.json` | What the property really has: trees and shrubs (with species once confirmed), the house outline, eave and ridge heights, roof style, and windows/doors per numbered wall (E0, E1…). `provenance` says where each part came from and whether a person has checked it. |
| `scores.md` | One row per design scored with `--log`. |
| `capture-log.json`, `capture-log.md` | The capture's own log: every source tried, its result or full error, image checks and missed opportunities, with a health score. |
| `health.md` | One row per capture logged with `npm run capture:health -- <folder> --log`. |

## The loop for a prompt or context.md change

1. Change the prompt or context.md code (`packages/studio/src/gis/propertyCapture.ts`).
2. `npm test -w @landscapelogics/studio` fails on the reference capture's snapshots. Run
   `npm run capture:snapshot -w @landscapelogics/studio` and read the diff in `snapshots/`: that's exactly what the
   assistant will see differently. Commit the snapshots with the change.
3. Build the design: open this folder's `.landscapelogics` in Landscape Logics, connect an AI assistant (Assistants),
   and paste the prompt from `snapshots/` with `context.md` and the start images attached. Save the design.
4. Score it:
   `npm run capture:score -w @landscapelogics/studio -- "<saved design>.landscapelogics" --label "what changed" --log`
5. Compare with earlier rows in `scores.md`. A change is better if the total goes up, or a part you were
   targeting goes up without the others dropping. Assistants vary run to run, so build twice when the
   difference is small (under about 5 points).

## How the score works

`src/gis/captureScore.ts`, out of 100. Parts with nothing to check yet drop out of the weighting.

| Part | Weight | Full marks when |
|---|---|---|
| trees | 30 | every tree within 40 m of the house is placed within 1 m (counts down to 0 at 4 m; extra trees cost half a tree) |
| treeSize | 10 | heights and crown sizes match |
| treeSpecies | 15 | confirmed species match (same genus counts) |
| shrubs | 10 | each shrub group has a plant within 2.5 m |
| footprint | 15 | the house outline overlaps the true one (IoU 0.95 or better) |
| eave | 10 | eave height within a few cm (0 at 1.5 m off) |
| roof | 5 | roof style matches |
| openings | 5 | window and door counts per wall match |

A design plant counts as tree T3 when it's named "T3 …" and stands within 4 m, otherwise the nearest free
plant within 4 m. The house is the design house that overlaps the true outline most.

## Ground truth

`ground-truth.json` starts out seeded from the capture's own measurements (`npm run capture:fixture`): the
building outline, LiDAR heights, LiDAR trees and shrub groups. Those are good for positions and heights, but
species, roof style and window/door counts start as `null` (not scored) until someone fills them in from a site
visit or the photos, and flips `verified` in `provenance`. Fill them in: species are where the prompt matters most.

## Replacing the capture

`npm run capture:fixture -w @landscapelogics/studio -- "<path to the .landscapelogics capture folder>"`, then shrink the
images, then `npm run capture:snapshot -w @landscapelogics/studio`. It never overwrites `ground-truth.json`.

## Capture health over time

Every capture writes `capture-log.json` and `capture-log.md` next to `context.md`: each source tried (Esri,
USGS, Google Satellite, Street View, 3D views, lidar, parcel…), whether it worked, partly worked, failed,
couldn't run or was off, the full error (Google's own reason included, keys hidden), image checks
(sharpness, missing tiles, tree canopy), and missed opportunities with their fixes. The health score is 100
less 12 for each high, 6 for each medium and 2 for each low miss (`src/gis/captureLog.ts`).

Compare captures of the same property over time:

`npm run capture:health -w @landscapelogics/studio -- "<folder holding your captures>" --log`

It prints a row per capture and, for an address captured more than once, what changed between its last two
captures (sources that started or stopped working, problems fixed or new). `--log` keeps the rows in
`health.md`. A capture change is better when health goes up without the design score going down.
