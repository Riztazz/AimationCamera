"""Generate AImation Camera iOS, Android, and Flutter branding assets from the 4K source logo."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

DEFAULT_LOGO_DIR = Path(r"C:\Users\felia\Desktop\Logo")
DEFAULT_REPO_ROOT = Path(__file__).resolve().parents[1]

OBSIDIAN_HEX = "#141720"
OBSIDIAN_RGB = (20, 23, 32)
OBSIDIAN_RGBA = (20, 23, 32, 255)

# iOS AppIcon padding: 10% per side so iOS squircle masking never clips the outer waves.
IOS_MARK_RATIO = 0.80

# Android adaptive icon safe zone is 66/108 dp diameter; a rounded square with 18.2% corner
# radius has max corner distance 0.6317 * side, so 52/108 fits strictly inside the 66/108 circle.
ANDROID_ADAPTIVE_MARK_RATIO = 52.0 / 108.0

ANDROID_LEGACY_DENSITIES: tuple[tuple[str, int], ...] = (
    ("mdpi", 48),
    ("hdpi", 72),
    ("xhdpi", 96),
    ("xxhdpi", 144),
    ("xxxhdpi", 192),
)

ANDROID_ADAPTIVE_DENSITIES: tuple[tuple[str, int], ...] = (
    ("mdpi", 108),
    ("hdpi", 162),
    ("xhdpi", 216),
    ("xxhdpi", 324),
    ("xxxhdpi", 432),
)

FLUTTER_MARK_SIZE = 192

COLORS_XML = f"""<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="ic_launcher_background">{OBSIDIAN_HEX}</color>
</resources>
"""

ADAPTIVE_ICON_XML = """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background" />
    <foreground android:drawable="@mipmap/ic_launcher_foreground" />
    <monochrome android:drawable="@mipmap/ic_launcher_monochrome" />
</adaptive-icon>
"""


def make_dark_plated_icon(src_rgba: Image.Image) -> Image.Image:
    """Composite Logo white.png onto an obsidian #141720 rounded-square plate."""
    w, h = src_rgba.size
    if w != h:
        raise ValueError(f"Expected square icon source, got {w}x{h}")
    radius = int(round(w * 0.182))
    plate = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(plate)
    inset = max(1, w // 400)
    draw.rounded_rectangle(
        [inset, inset, w - 1 - inset, h - 1 - inset],
        radius=radius,
        fill=OBSIDIAN_RGBA,
    )
    return Image.alpha_composite(plate, src_rgba)


def make_monochrome_mark(src_rgba: Image.Image) -> Image.Image:
    """Extract a pure white monochrome silhouette using the source alpha channel."""
    alpha = src_rgba.getchannel("A")
    white = Image.new("L", src_rgba.size, 255)
    return Image.merge("RGBA", (white, white, white, alpha))


def resize_rgba(master: Image.Image, size: int, sharpen_below: int = 48) -> Image.Image:
    """Resize an RGBA image with Lanczos and subtle RGB-only sharpening for small sizes."""
    img = master.resize((size, size), Image.Resampling.LANCZOS)
    if size <= sharpen_below:
        r, g, b, a = img.split()
        rgb = Image.merge("RGB", (r, g, b)).filter(
            ImageFilter.UnsharpMask(radius=0.6, percent=70, threshold=2)
        )
        r2, g2, b2 = rgb.split()
        img = Image.merge("RGBA", (r2, g2, b2, a))
    return img


def render_ios_icon(icon_master: Image.Image, size: int) -> Image.Image:
    """Render a full-bleed opaque RGB iOS AppIcon on obsidian #141720 with 10% padding."""
    canvas = Image.new("RGB", (size, size), OBSIDIAN_RGB)
    mark_size = max(1, int(round(size * IOS_MARK_RATIO)))
    mark = icon_master.resize((mark_size, mark_size), Image.Resampling.LANCZOS)
    offset = (size - mark_size) // 2
    canvas.paste(mark, (offset, offset), mark)
    if size <= 40:
        canvas = canvas.filter(ImageFilter.UnsharpMask(radius=0.6, percent=70, threshold=2))
    return canvas


def render_android_adaptive_layer(src_rgba: Image.Image, size: int) -> Image.Image:
    """Center an RGBA mark inside the 66/108 adaptive safe zone on a transparent canvas."""
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    mark_size = max(1, int(round(size * ANDROID_ADAPTIVE_MARK_RATIO)))
    mark = src_rgba.resize((mark_size, mark_size), Image.Resampling.LANCZOS)
    offset = (size - mark_size) // 2
    canvas.paste(mark, (offset, offset), mark)
    return canvas


def parse_ios_contents(contents_path: Path) -> list[tuple[str, int]]:
    """Return unique (filename, pixel_size) pairs declared in AppIcon Contents.json."""
    data = json.loads(contents_path.read_text(encoding="utf-8"))
    seen: dict[str, int] = {}
    for entry in data["images"]:
        filename = entry["filename"]
        base_size = float(entry["size"].split("x")[0])
        scale = int(entry["scale"].rstrip("x"))
        pixels = int(round(base_size * scale))
        if filename in seen and seen[filename] != pixels:
            raise ValueError(f"Conflicting pixel sizes for {filename}: {seen[filename]} vs {pixels}")
        seen[filename] = pixels
    return list(seen.items())


def generate_all(logo_dir: Path, repo_root: Path) -> None:
    """Generate all iOS, Android, and Flutter branding assets into repo_root."""
    src_path = logo_dir / "4K" / "Logo white.png"
    icon_src = Image.open(src_path).convert("RGBA")
    icon_master = make_dark_plated_icon(icon_src)
    mono_src = make_monochrome_mark(icon_src)

    # 1. iOS AppIcon set (all entries in Contents.json, opaque RGB).
    appicon_dir = repo_root / "ios" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
    ios_specs = parse_ios_contents(appicon_dir / "Contents.json")
    for filename, pixels in ios_specs:
        out_path = appicon_dir / filename
        render_ios_icon(icon_master, pixels).save(out_path, format="PNG", optimize=True)
    print(f"iOS AppIcon: generated {len(ios_specs)} PNG files in {appicon_dir}")

    # 2. Android legacy mipmaps, adaptive foreground/monochrome layers, and XML descriptors.
    res_dir = repo_root / "android" / "app" / "src" / "main" / "res"
    for density, pixels in ANDROID_LEGACY_DENSITIES:
        out_dir = res_dir / f"mipmap-{density}"
        out_dir.mkdir(parents=True, exist_ok=True)
        resize_rgba(icon_master, pixels).save(out_dir / "ic_launcher.png", format="PNG", optimize=True)

    for density, pixels in ANDROID_ADAPTIVE_DENSITIES:
        out_dir = res_dir / f"mipmap-{density}"
        out_dir.mkdir(parents=True, exist_ok=True)
        render_android_adaptive_layer(icon_src, pixels).save(
            out_dir / "ic_launcher_foreground.png", format="PNG", optimize=True
        )
        render_android_adaptive_layer(mono_src, pixels).save(
            out_dir / "ic_launcher_monochrome.png", format="PNG", optimize=True
        )

    colors_path = res_dir / "values" / "colors.xml"
    colors_path.parent.mkdir(parents=True, exist_ok=True)
    colors_path.write_text(COLORS_XML, encoding="utf-8")

    adaptive_xml_path = res_dir / "mipmap-anydpi-v26" / "ic_launcher.xml"
    adaptive_xml_path.parent.mkdir(parents=True, exist_ok=True)
    adaptive_xml_path.write_text(ADAPTIVE_ICON_XML, encoding="utf-8")
    print(f"Android launcher icons: generated legacy + adaptive + monochrome in {res_dir}")

    # 3. In-app Flutter branding asset.
    flutter_mark_path = repo_root / "assets" / "branding" / "aimation_mark.png"
    flutter_mark_path.parent.mkdir(parents=True, exist_ok=True)
    resize_rgba(icon_master, FLUTTER_MARK_SIZE, sharpen_below=0).save(
        flutter_mark_path, format="PNG", optimize=True
    )
    print(f"Flutter mark: generated {flutter_mark_path} ({FLUTTER_MARK_SIZE}x{FLUTTER_MARK_SIZE})")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Generate AImation Camera mobile branding assets.")
    parser.add_argument("--logo-dir", type=Path, default=DEFAULT_LOGO_DIR, help="Directory containing 4K source PNGs.")
    parser.add_argument("--repo-root", type=Path, default=DEFAULT_REPO_ROOT, help="Repository root directory.")
    args = parser.parse_args(argv)
    generate_all(args.logo_dir, args.repo_root)
    return 0


if __name__ == "__main__":
    sys.exit(main())
