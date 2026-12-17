"""Generate AniLink Player app icons for all platforms.

The artwork is shared with AniLinkService. `doc/app_icon_cutout.png` is the
transparent illustration (the service icon's white rounded card removed) so the
character's head is never clipped by a launcher mask.
Requires Pillow. Run from the project root:
    python tool/generate_icons.py
"""
from __future__ import annotations

import json
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
SOURCE_PATH = ROOT / "doc" / "app_icon_source.png"
CUTOUT_PATH = ROOT / "doc" / "app_icon_cutout.png"


def rounded_mask(size: int, radius: int) -> Image.Image:
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, size - 1, size - 1), radius=radius, fill=255
    )
    return mask


def linear_gradient(
    size: int, top: tuple[int, int, int], bottom: tuple[int, int, int]
) -> Image.Image:
    img = Image.new("RGBA", (size, size))
    px = img.load()
    for y in range(size):
        t = y / max(1, size - 1)
        color = (
            round(top[0] + (bottom[0] - top[0]) * t),
            round(top[1] + (bottom[1] - top[1]) * t),
            round(top[2] + (bottom[2] - top[2]) * t),
            255,
        )
        for x in range(size):
            px[x, y] = color
    return img


def load_cutout() -> Image.Image:
    cutout = Image.open(CUTOUT_PATH).convert("RGBA")
    return cutout.crop(cutout.getchannel("A").getbbox())


def make_master(size: int) -> Image.Image:
    """Opaque full-bleed icon: warm paper backdrop + transparent artwork."""
    bg = linear_gradient(size, (255, 255, 255), (242, 235, 225))
    cutout = load_cutout()
    art_height = round(size * 760 / 1024)
    art_width = round(cutout.width * art_height / cutout.height)
    art = cutout.resize((art_width, art_height), Image.Resampling.LANCZOS)
    x = (size - art_width) // 2
    y = (size - art_height) // 2

    shadow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    shadow.paste(
        (0, 0, 0, 80),
        (x, y + round(size * 0.018)),
        art.getchannel("A"),
    )
    bg.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(size * 0.023)))
    bg.alpha_composite(art, (x, y))
    return bg


def make_mac_master(size: int, master: Image.Image) -> Image.Image:
    """macOS style: rounded tile with a transparent margin and soft shadow."""
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    tile_size = int(size * 824 / 1024)
    offset = (size - tile_size) // 2
    tile = master.resize((tile_size, tile_size), Image.Resampling.LANCZOS)
    tile.putalpha(rounded_mask(tile_size, int(tile_size * 0.225)))

    shadow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle(
        (
            offset,
            offset + int(size * 0.015),
            offset + tile_size,
            offset + tile_size + int(size * 0.015),
        ),
        radius=int(tile_size * 0.225),
        fill=(0, 0, 0, 70),
    )
    canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(size * 0.022)))
    canvas.alpha_composite(tile, (offset, offset))
    return canvas


def save_resized(img: Image.Image, path: Path, size: int) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    img.resize((size, size), Image.Resampling.LANCZOS).save(path)


def main() -> None:
    master = make_master(1024)
    master.save(ROOT / "doc" / "app_icon_1024.png")
    save_resized(master, ROOT / "assets" / "icon" / "app_icon.png", 1024)

    # Android legacy icons + adaptive foreground (54dp artwork in 108dp canvas,
    # safely inside the 66dp safe zone; the head is never cropped).
    android_res = ROOT / "android" / "app" / "src" / "main" / "res"
    density_map = {"mdpi": 1.0, "hdpi": 1.5, "xhdpi": 2.0, "xxhdpi": 3.0, "xxxhdpi": 4.0}
    cutout = load_cutout()
    for density, factor in density_map.items():
        save_resized(
            master,
            android_res / f"mipmap-{density}" / "ic_launcher.png",
            int(48 * factor),
        )
        fg_size = int(108 * factor)
        art_height = int(54 * factor)
        art_width = round(cutout.width * art_height / cutout.height)
        art = cutout.resize((art_width, art_height), Image.Resampling.LANCZOS)
        fg = Image.new("RGBA", (fg_size, fg_size), (0, 0, 0, 0))
        fg.alpha_composite(
            art, ((fg_size - art_width) // 2, (fg_size - art_height) // 2)
        )
        fg.save(android_res / f"mipmap-{density}" / "ic_launcher_foreground.png")

    (android_res / "mipmap-anydpi-v26").mkdir(parents=True, exist_ok=True)
    (android_res / "mipmap-anydpi-v26" / "ic_launcher.xml").write_text(
        """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background" />
    <foreground android:drawable="@mipmap/ic_launcher_foreground" />
</adaptive-icon>
""",
        encoding="utf-8",
    )
    (android_res / "mipmap-anydpi-v33").mkdir(parents=True, exist_ok=True)
    (android_res / "mipmap-anydpi-v33" / "ic_launcher.xml").write_text(
        """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background" />
    <foreground android:drawable="@mipmap/ic_launcher_foreground" />
    <monochrome android:drawable="@drawable/ic_launcher_monochrome" />
</adaptive-icon>
""",
        encoding="utf-8",
    )
    (android_res / "drawable" / "ic_launcher_monochrome.xml").parent.mkdir(
        parents=True, exist_ok=True
    )
    (android_res / "drawable" / "ic_launcher_monochrome.xml").write_text(
        """<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
    <path
        android:fillColor="#00000000"
        android:strokeColor="#FFFFFFFF"
        android:strokeWidth="5"
        android:pathData="M24,54 a30,30 0 1,0 60,0 a30,30 0 1,0 -60,0" />
    <path
        android:fillColor="#FFFFFFFF"
        android:pathData="M47,39 L47,69 L72,54 Z" />
</vector>
""",
        encoding="utf-8",
    )
    (android_res / "values" / "colors.xml").write_text(
        """<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="ic_launcher_background">#F7F1E8</color>
</resources>
""",
        encoding="utf-8",
    )

    # Linux window icon.
    save_resized(master, ROOT / "linux" / "runner" / "resources" / "app_icon.png", 256)

    # Windows .ico.
    ico = ROOT / "windows" / "runner" / "resources" / "app_icon.ico"
    ico.parent.mkdir(parents=True, exist_ok=True)
    master.save(
        ico,
        format="ICO",
        sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)],
    )

    # iOS AppIcon set (full-bleed).
    ios_set = ROOT / "ios" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
    contents = json.loads((ios_set / "Contents.json").read_text(encoding="utf-8"))
    for entry in contents.get("images", []):
        filename = entry.get("filename")
        if not filename:
            continue
        size_str = entry.get("size", "1024x1024")
        scale = int(str(entry.get("scale", "1x")).replace("x", ""))
        base = float(size_str.split("x")[0])
        save_resized(master, ios_set / filename, int(round(base * scale)))

    # macOS AppIcon set (rounded tile with margin).
    mac_set = ROOT / "macos" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
    mac_master = make_mac_master(1024, master)
    mac_contents = json.loads((mac_set / "Contents.json").read_text(encoding="utf-8"))
    for entry in mac_contents.get("images", []):
        filename = entry.get("filename")
        if not filename:
            continue
        size_str = entry.get("size", "16x16")
        scale = int(str(entry.get("scale", "1x")).replace("x", ""))
        base = float(size_str.split("x")[0])
        save_resized(mac_master, mac_set / filename, int(round(base * scale)))

    print("icons generated")


if __name__ == "__main__":
    main()
