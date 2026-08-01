# scripts/icon-tools/

Small single-purpose Swift scripts (run directly, no build step — `swift <file>` or `./file.swift`) used to prepare Touch Bar button icons. Grew out of building the favorites-launcher `group` in `items.json` (see `~/Library/Application Support/MTMR/icons/favapps/`), moved here so they're reusable instead of living in a throwaway scratch dir.

All output PNGs are written at 44x44 pixels tagged 144 DPI (`sips -s dpiWidth 144 -s dpiHeight 144 out.png` after generating) — that's AppKit's on-disk convention for a 22x22-point @2x Retina asset, matching every other icon already in `icons/*.png` (`plus-sign.png`, `fullscreen-toggle.png`, etc.). Skipping that DPI tag makes AppKit treat the image as a 44-point image, which then gets shrunk to fit the button and looks small/wrong relative to the rest of the bar.

## trim_icon.swift

```sh
./trim_icon.swift in.png out.png
```

Crops an image to the bounding box of its non-transparent content (alpha > 0.05), square, centered, then resizes to 44x44. Use on any full-canvas source (e.g. an app's `.icns`, extracted via `sips -s format png Icon.icns --out out.png`) that has built-in transparent padding around the actual glyph — without this, the visible artwork ends up much smaller than the button, since AppKit never upscales an image past its native size.

## svg_to_png.swift

```sh
./svg_to_png.swift in.svg out.png '#RRGGBB'
```

Renders a flat single-color SVG glyph (e.g. from [simple-icons](https://simpleicons.org), MIT-licensed brand marks meant exactly for this) to a 44x44 PNG, forcing the given hex as the fill. Needed because most brand SVGs ship with no explicit fill (defaults to black — invisible against the Touch Bar's black background) or, more importantly, are single-flat-color assets by design: this can't reproduce a raster app icon's shading/highlights, only a flat silhouette. If a brand's real app icon already has that shading and you want to keep it, use `remove_bg.swift` on the actual icon instead of this.

## remove_bg.swift

```sh
./remove_bg.swift in.png out.png
```

For a raster app icon (e.g. from `.icns`) that has an opaque background card/square baked into the art (not real canvas transparency) — flood-fills from the midpoint of each edge of the content bounding box to find the *contiguous* background region and clears only that to transparent, leaving any isolated white/light highlight details inside the glyph itself untouched. Seeds are placed at edge midpoints, not corners — a background card's rounded corners are themselves transparent, so a corner-adjacent seed can miss the fill entirely.

## recolor.swift

```sh
./recolor.swift in.png out.png outSizePx
```

Recolors a raster glyph's opaque pixels to solid white (alpha preserved per-pixel), resizing to a square canvas of the given size. Use for a monochrome asset (like MTMR's own `StatusImage.imageset/StatusImage.png` circle-logo) that's black by default and needs to be visible against the Touch Bar. Does a real per-pixel color replacement (not a CoreGraphics clip-to-mask trick) — an earlier version used `clip(to:mask:)` with the source image as its own mask and it introduced a color tint from blending, not a clean white.

**No margin by default** — if the source already fills its canvas edge-to-edge (check with a bounding-box probe first), don't add one, or it'll end up visibly smaller than every other icon that already has its own natural padding baked in.

## badge_icon.swift

```sh
./badge_icon.swift in.png out.png "1"
```

Draws a small white circular badge with the given short text (bottom-right corner) over a copy of an existing 44x44 icon — for cheaply distinguishing two buttons that share the same base glyph (e.g. two browser-profile launcher buttons) without redoing color/shading work on the whole icon.

## General verification

None of these scripts guess whether they worked — after running one, check the actual output before wiring it into `items.json`:

```sh
# bounding box of non-transparent content, and a rough color histogram
swift -e '
import Cocoa
let p = "/path/to/out.png"
let img = NSImage(contentsOfFile: p)!, bmp = NSBitmapImageRep(data: img.tiffRepresentation!)!
print(img.size, bmp.pixelsWide, bmp.pixelsHigh)
'
```

or just read the PNG back as an image directly to eyeball it.
