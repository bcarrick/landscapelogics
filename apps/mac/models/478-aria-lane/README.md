# 478 Aria Lane, Webster NY: Blender model

Builds a Blender scene of the house, garage, driveway, road, lawn, paving, shrubs, trees and spa covers
from a property capture folder (`aerial/`, `3d-orbit/` and the context files).

## Run

Build the scene and save `house_478_aria_lane.blend` next to the script:

```bash
/Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python build_478_aria_lane.py
```

Add `-- --render` to also render the 16 orbit views into `renders/`.

The capture folder defaults to `~/Documents/Landscape Logics Property Captures/478 aria lane, webster ny.landscapelogics`.
Set `PROPERTY_DIR` to use a different one.

## Not in this repo

- The aerial, map and 3D Flyover images are provider imagery covered by their terms, so they are kept out of git.
- `context.md` and `metadata.json` hold the address and coordinates, so they are kept out of git too.

## Calibration

The 45-degree flyover renders are resampled vertically (scale 1.08 about row 430) to match the photos'
projection. The 25-degree renders are not changed. See `PHOTO_MATCH` in the script for the evidence.
