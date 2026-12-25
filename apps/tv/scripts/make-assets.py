#!/usr/bin/env python3
"""Draw the Landscape Logics tvOS layered icon, Top Shelf banners and launch art from brand geometry."""
from __future__ import annotations

import json
import math
import os
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "Assets.xcassets"

LIME = (182, 242, 58, 255)
EMERALD = (25, 195, 125, 255)
TEAL = (11, 159, 196, 255)
LEAF = (255, 225, 77, 255)
INK = (14, 42, 34, 255)
WHITE = (255, 255, 255, 255)


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(4))


def gradient(size, c0=LIME, c1=EMERALD, c2=TEAL):
    w, h = size
    img = Image.new("RGBA", size)
    px = img.load()
    for y in range(h):
        for x in range(w):
            t = (x / max(w - 1, 1) + y / max(h - 1, 1)) / 2
            px[x, y] = lerp(c0, c1, t / 0.55) if t < 0.55 else lerp(c1, c2, (t - 0.55) / 0.45)
    return img


def draw_mark(draw: ImageDraw.ImageDraw, box, fill_l=WHITE, fill_leaf=LEAF):
    x, y, s = box
    def p(px, py):
        return (x + px / 1024 * s, y + py / 1024 * s)

    # White L: stem + ground line, matching brand/landscape-logics-mark.svg
    stem = [p(308, 300), p(436, 300), p(436, 626), p(720, 626), p(720, 754), p(372, 754), p(308, 690)]
    draw.polygon(stem, fill=fill_l)
    r = 64 / 1024 * s
    cx, cy = p(372, 300)
    draw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=fill_l)
    cx, cy = p(720, 690)
    draw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=fill_l)
    cx, cy = p(372, 690)
    draw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=fill_l)
    # Leaf
    leaf = [p(488, 590), p(488, 352), p(726, 352), p(726, 590)]
    draw.polygon([(leaf[0][0], leaf[0][1]), (leaf[1][0], leaf[1][1]), (leaf[2][0], leaf[2][1]), (leaf[3][0], leaf[3][1])], fill=fill_leaf)
    # quadratic-ish leaf using pieslice overlay
    x0, y0 = p(488, 352)
    x1, y1 = p(726, 590)
    draw.pieslice((x0, y0, x1 + (x1 - x0), y1), 180, 270, fill=fill_leaf)
    draw.rectangle((x0, y0, x1, y1), fill=fill_leaf)
    draw.pieslice((x0 - (x1 - x0), y0, x1, y1), 270, 360, fill=fill_leaf)


def rounded_tile(size, radius_ratio=0.226):
    img = gradient(size)
    mask = Image.new("L", size, 0)
    d = ImageDraw.Draw(mask)
    r = int(min(size) * radius_ratio)
    d.rounded_rectangle((0, 0, size[0] - 1, size[1] - 1), radius=r, fill=255)
    out = Image.new("RGBA", size, (0, 0, 0, 0))
    out.paste(img, mask=mask)
    return out


def font(size):
    for path in (
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
    ):
        if os.path.exists(path):
            return ImageFont.truetype(path, size)
    return ImageFont.load_default()


def save(img: Image.Image, path: Path):
    path.parent.mkdir(parents=True, exist_ok=True)
    img.save(path, "PNG")


def write_contents(folder: Path, payload: dict):
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "Contents.json").write_text(json.dumps(payload, indent=2) + "\n")


def icon_layers(size):
    w, h = size
    back = gradient(size)
    mid = Image.new("RGBA", size, (0, 0, 0, 0))
    d = ImageDraw.Draw(mid)
    inset = int(min(w, h) * 0.12)
    tile = rounded_tile((w - inset * 2, h - inset * 2))
    mid.paste(tile, (inset, inset), tile)
    front = Image.new("RGBA", size, (0, 0, 0, 0))
    fd = ImageDraw.Draw(front)
    mark_s = int(min(w, h) * 0.62)
    draw_mark(fd, ((w - mark_s) / 2, (h - mark_s) / 2, mark_s))
    return back, mid, front


def make_icon_stack(name: str, size_1x, size_2x):
    stack = ASSETS / f"{name}.imagestack"
    write_contents(stack, {"info": {"author": "xcode", "version": 1}, "layers": [
        {"filename": "Front.imagestacklayer"},
        {"filename": "Middle.imagestacklayer"},
        {"filename": "Back.imagestacklayer"},
    ]})
    for layer_name, idx in (("Front", 2), ("Middle", 1), ("Back", 0)):
        layer = stack / f"{layer_name}.imagestacklayer"
        write_contents(layer, {"info": {"author": "xcode", "version": 1}})
        imageset = layer / "Content.imageset"
        files = []
        for scale, size in (("1x", size_1x), ("2x", size_2x)):
            layers = icon_layers(size)
            fname = f"{layer_name.lower()}-{scale}.png"
            save(layers[idx], imageset / fname)
            files.append({"filename": fname, "idiom": "tv", "scale": scale})
        write_contents(imageset, {"images": files, "info": {"author": "xcode", "version": 1}})


def banner(size, title="Landscape Logics"):
    img = gradient(size)
    overlay = Image.new("RGBA", size, (14, 42, 34, 90))
    img = Image.alpha_composite(img, overlay)
    d = ImageDraw.Draw(img)
    mark_s = int(size[1] * 0.62)
    draw_mark(d, (int(size[1] * 0.18), (size[1] - mark_s) / 2, mark_s))
    f = font(int(size[1] * 0.18))
    d.text((int(size[1] * 0.18) + mark_s + 36, size[1] * 0.38), title, font=f, fill=WHITE)
    return img


def launch(size):
    img = Image.new("RGBA", size, INK)
    g = gradient(size)
    img = Image.blend(img, g, 0.35)
    d = ImageDraw.Draw(img)
    mark_s = int(size[1] * 0.28)
    draw_mark(d, ((size[0] - mark_s) / 2, size[1] * 0.28, mark_s))
    f = font(int(size[1] * 0.055))
    text = "Landscape Logics"
    bbox = d.textbbox((0, 0), text, font=f)
    tw = bbox[2] - bbox[0]
    d.text(((size[0] - tw) / 2, size[1] * 0.62), text, font=f, fill=WHITE)
    return img


def catalog_placeholder():
    img = rounded_tile((512, 512), 0.18)
    d = ImageDraw.Draw(img)
    draw_mark(d, (96, 96, 320))
    return img


def main():
    ASSETS.mkdir(parents=True, exist_ok=True)
    write_contents(ASSETS, {"info": {"author": "xcode", "version": 1}})

    # App Icon 400x240 @1x / 800x480 @2x
    make_icon_stack("App Icon", (400, 240), (800, 480))
    # App Store 1280x768
    make_icon_stack("App Icon - App Store", (1280, 768), (1280, 768))

    # Top Shelf
    for name, s1, s2 in (
        ("Top Shelf Image", (1920, 720), (3840, 1440)),
        ("Top Shelf Image Wide", (2320, 720), (4640, 1440)),
    ):
        folder = ASSETS / f"{name}.imageset"
        files = []
        for scale, size in (("1x", s1), ("2x", s2)):
            fname = f"{name.replace(' ', '-').lower()}-{scale}.png"
            save(banner(size), folder / fname)
            files.append({"filename": fname, "idiom": "tv", "scale": scale})
        write_contents(folder, {"images": files, "info": {"author": "xcode", "version": 1}})

    launch_set = ASSETS / "LaunchBackground.imageset"
    save(launch((1920, 1080)), launch_set / "launch-1x.png")
    save(launch((3840, 2160)), launch_set / "launch-2x.png")
    write_contents(launch_set, {"images": [
        {"filename": "launch-1x.png", "idiom": "tv", "scale": "1x"},
        {"filename": "launch-2x.png", "idiom": "tv", "scale": "2x"},
    ], "info": {"author": "xcode", "version": 1}})

    mark_set = ASSETS / "BrandMark.imageset"
    tile = rounded_tile((1024, 1024))
    d = ImageDraw.Draw(tile)
    draw_mark(d, (0, 0, 1024))
    save(tile, mark_set / "mark.png")
    write_contents(mark_set, {"images": [{"filename": "mark.png", "idiom": "universal"}], "info": {"author": "xcode", "version": 1}})

    word = ASSETS / "Wordmark.imageset"
    save(banner((1600, 360), "Landscape Logics"), word / "wordmark.png")
    write_contents(word, {"images": [{"filename": "wordmark.png", "idiom": "universal"}], "info": {"author": "xcode", "version": 1}})

    ph = ASSETS / "CatalogPlaceholder.imageset"
    save(catalog_placeholder(), ph / "placeholder.png")
    write_contents(ph, {"images": [{"filename": "placeholder.png", "idiom": "universal"}], "info": {"author": "xcode", "version": 1}})

    brand = ASSETS / "Brand Assets.brandassets"
    write_contents(brand, {"assets": [
        {"filename": "App Icon.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "400x240"},
        {"filename": "App Icon - App Store.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "1280x768"},
        {"filename": "Top Shelf Image.imageset", "idiom": "tv", "role": "top-shelf-image", "size": "1920x720"},
        {"filename": "Top Shelf Image Wide.imageset", "idiom": "tv", "role": "top-shelf-image-wide", "size": "2320x720"},
    ], "info": {"author": "xcode", "version": 1}})

    # Move stacks/imagesets into brandassets
    for item in [
        "App Icon.imagestack",
        "App Icon - App Store.imagestack",
        "Top Shelf Image.imageset",
        "Top Shelf Image Wide.imageset",
    ]:
        src = ASSETS / item
        dst = brand / item
        if dst.exists():
            import shutil
            shutil.rmtree(dst)
        src.rename(dst)

    print("Wrote tvOS brand assets to", ASSETS)


if __name__ == "__main__":
    main()
