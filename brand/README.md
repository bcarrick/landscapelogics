# Landscape Logics brand

The mark is a white **L** (a stem and a ground line) with a yellow leaf growing in its corner, on a tile that runs
from lime through emerald to teal. It reads at 16 px as a white L and a yellow dot.

| File | Use |
|---|---|
| `landscape-logics-mark.svg` | App mark, rounded tile (favicons, docs, anywhere a square logo goes) |
| `landscape-logics-mark-square.svg` | Same, square corners, for platforms that round the icon themselves (iOS, maskable web icons) |
| `landscape-logics-mac-tile.svg` | macOS icon grid: 824 px tile on a transparent 1024 canvas |
| `landscape-logics-foreground.svg` | Android adaptive icon foreground (glyph only, inside the safe zone) |
| `landscape-logics-document.svg` | Windows document icon for `.landscapelogics` files |
| `landscape-logics-wordmark.svg`, `-light.svg` | Mark plus name, for light and dark backgrounds |

Colors: lime `#B6F23A`, emerald `#19C37D`, teal `#0B9FC4`, leaf `#FFE14D`, ink `#0E2A22`. The wordmark is
Inter Display Bold converted to outlines, so it needs no font.

`make_logo.py` regenerates the SVGs (needs `fonttools` and `cairosvg`). The Mac app icon is drawn in code by
`apps/mac/scripts/make-icon.swift` to the same geometry; the PNG and ICO icons in `apps/field` and
`apps/winui/icons` were rendered from these SVGs.
