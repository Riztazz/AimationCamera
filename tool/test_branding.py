"""Verify AImation Camera iOS, Android, and Flutter branding assets and app labels."""

from __future__ import annotations

import json
import plistlib
import sys
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

from PIL import Image

REPO_ROOT = Path(__file__).resolve().parents[1]

ANDROID_LEGACY_SIZES = {
    "mdpi": 48,
    "hdpi": 72,
    "xhdpi": 96,
    "xxhdpi": 144,
    "xxxhdpi": 192,
}

ANDROID_ADAPTIVE_SIZES = {
    "mdpi": 108,
    "hdpi": 162,
    "xhdpi": 216,
    "xxhdpi": 324,
    "xxxhdpi": 432,
}

ANDROID_NS = "{http://schemas.android.com/apk/res/android}"


class BrandingVerificationTest(unittest.TestCase):
    def test_ios_app_icons_exist_exact_sizes_and_opaque_rgb(self) -> None:
        appicon_dir = REPO_ROOT / "ios" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
        contents = json.loads((appicon_dir / "Contents.json").read_text(encoding="utf-8"))
        entries = contents["images"]
        self.assertEqual(len(entries), 19, "Expected 19 entries in AppIcon Contents.json")

        for entry in entries:
            filename = entry["filename"]
            base_size = float(entry["size"].split("x")[0])
            scale = int(entry["scale"].rstrip("x"))
            expected_px = int(round(base_size * scale))
            icon_path = appicon_dir / filename
            self.assertTrue(icon_path.is_file(), f"Missing iOS icon: {icon_path}")
            with Image.open(icon_path) as img:
                self.assertEqual(
                    img.size,
                    (expected_px, expected_px),
                    f"{filename} expected {expected_px}x{expected_px}, got {img.size}",
                )
                self.assertEqual(
                    img.mode,
                    "RGB",
                    f"{filename} must be opaque RGB (no alpha channel), got {img.mode}",
                )

    def test_android_legacy_and_adaptive_mipmaps(self) -> None:
        res_dir = REPO_ROOT / "android" / "app" / "src" / "main" / "res"

        for density, expected_px in ANDROID_LEGACY_SIZES.items():
            path = res_dir / f"mipmap-{density}" / "ic_launcher.png"
            self.assertTrue(path.is_file(), f"Missing legacy icon: {path}")
            with Image.open(path) as img:
                self.assertEqual(img.size, (expected_px, expected_px), f"{path} size mismatch")

        for density, expected_px in ANDROID_ADAPTIVE_SIZES.items():
            for layer in ("ic_launcher_foreground.png", "ic_launcher_monochrome.png"):
                path = res_dir / f"mipmap-{density}" / layer
                self.assertTrue(path.is_file(), f"Missing adaptive layer: {path}")
                with Image.open(path) as img:
                    self.assertEqual(img.size, (expected_px, expected_px), f"{path} size mismatch")
                    self.assertEqual(img.mode, "RGBA", f"{path} must be RGBA")

    def test_android_adaptive_xml_and_colors(self) -> None:
        res_dir = REPO_ROOT / "android" / "app" / "src" / "main" / "res"

        adaptive_xml = res_dir / "mipmap-anydpi-v26" / "ic_launcher.xml"
        self.assertTrue(adaptive_xml.is_file(), f"Missing {adaptive_xml}")
        root = ET.parse(adaptive_xml).getroot()
        self.assertEqual(root.tag, "adaptive-icon")
        bg = root.find("background")
        fg = root.find("foreground")
        mono = root.find("monochrome")
        self.assertIsNotNone(bg)
        self.assertIsNotNone(fg)
        self.assertIsNotNone(mono)
        self.assertEqual(bg.attrib.get(f"{ANDROID_NS}drawable"), "@color/ic_launcher_background")
        self.assertEqual(fg.attrib.get(f"{ANDROID_NS}drawable"), "@mipmap/ic_launcher_foreground")
        self.assertEqual(mono.attrib.get(f"{ANDROID_NS}drawable"), "@mipmap/ic_launcher_monochrome")

        colors_xml = res_dir / "values" / "colors.xml"
        self.assertTrue(colors_xml.is_file(), f"Missing {colors_xml}")
        colors_root = ET.parse(colors_xml).getroot()
        color_map = {el.attrib["name"]: (el.text or "").strip().upper() for el in colors_root.findall("color")}
        self.assertEqual(color_map.get("ic_launcher_background"), "#141720")

        for rel in ("drawable/launch_background.xml", "drawable-v21/launch_background.xml"):
            launch_xml = res_dir / rel
            if launch_xml.is_file():
                lroot = ET.parse(launch_xml).getroot()
                items = lroot.findall("item")
                self.assertTrue(
                    any(it.attrib.get(f"{ANDROID_NS}drawable") == "@color/ic_launcher_background" for it in items),
                    f"{rel} must reference @color/ic_launcher_background",
                )

    def test_app_labels_use_aimation_capitalization(self) -> None:
        manifest_path = REPO_ROOT / "android" / "app" / "src" / "main" / "AndroidManifest.xml"
        manifest_root = ET.parse(manifest_path).getroot()
        app_el = manifest_root.find("application")
        self.assertIsNotNone(app_el)
        self.assertEqual(app_el.attrib.get(f"{ANDROID_NS}label"), "AImation Camera")

        plist_path = REPO_ROOT / "ios" / "Runner" / "Info.plist"
        with plist_path.open("rb") as fh:
            plist_data = plistlib.load(fh)
        self.assertEqual(plist_data.get("CFBundleDisplayName"), "AImation Camera")

    def test_flutter_branding_mark_exists(self) -> None:
        mark_path = REPO_ROOT / "assets" / "branding" / "aimation_mark.png"
        self.assertTrue(mark_path.is_file(), f"Missing Flutter branding mark: {mark_path}")
        with Image.open(mark_path) as img:
            self.assertEqual(img.size, (192, 192))
            self.assertEqual(img.mode, "RGBA")


if __name__ == "__main__":
    suite = unittest.defaultTestLoader.loadTestsFromTestCase(BrandingVerificationTest)
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    sys.exit(0 if result.wasSuccessful() else 1)
