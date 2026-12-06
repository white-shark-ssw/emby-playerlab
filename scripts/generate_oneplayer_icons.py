#!/usr/bin/env python3
from pathlib import Path
import json
import shutil
import subprocess

# 1024px sources chosen by the user (scripts/assets/app-icons/src has the SVGs and drawing script).
ICON_DIR = Path("scripts/assets/app-icons")
PRIMARY_SOURCE = "OnePlayerIconDefault.png"
# Alternate icon set -> source file. OnePlayerAltIcon keeps its name because main's Build IPA validation checks it.
# Keep in sync with AppIconOption in Sources/UI/AppIconSettings.swift and ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES.
ALTERNATE_ICONS = {"OnePlayerAltIcon": "OnePlayerIconHalo.png", "OnePlayerIconWeave": "OnePlayerIconWeave.png"}

SLOTS = [
    ("20@2x", "iphone", "2x", "20x20", 40), ("20@3x", "iphone", "3x", "20x20", 60),
    ("29@2x", "iphone", "2x", "29x29", 58), ("29@3x", "iphone", "3x", "29x29", 87),
    ("40@2x", "iphone", "2x", "40x40", 80), ("40@3x", "iphone", "3x", "40x40", 120),
    ("60@2x", "iphone", "2x", "60x60", 120), ("60@3x", "iphone", "3x", "60x60", 180),
    ("20-ipad@1x", "ipad", "1x", "20x20", 20), ("20-ipad@2x", "ipad", "2x", "20x20", 40),
    ("29-ipad@1x", "ipad", "1x", "29x29", 29), ("29-ipad@2x", "ipad", "2x", "29x29", 58),
    ("40-ipad@1x", "ipad", "1x", "40x40", 40), ("40-ipad@2x", "ipad", "2x", "40x40", 80),
    ("76@1x", "ipad", "1x", "76x76", 76), ("76@2x", "ipad", "2x", "76x76", 152),
    ("83.5@2x", "ipad", "2x", "83.5x83.5", 167), ("1024", "ios-marketing", "1x", "1024x1024", 1024),
]

ASSETS = Path("Resources/Assets.xcassets")


def resize(source: Path, target: Path, pixels: int) -> None:
    target.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["/usr/bin/sips", "-s", "format", "png", "-z", str(pixels), str(pixels), str(source), "--out", str(target)], check=True, stdout=subprocess.DEVNULL)
    if not target.is_file() or target.stat().st_size == 0:
        raise SystemExit(f"failed to generate {target}")


def source(filename: str) -> Path:
    path = ICON_DIR / filename
    if not path.is_file():
        raise SystemExit(f"missing icon source {path}")
    return path


def write_json(path: Path, payload: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(payload, indent=2) + "\n")


def write_contents(icon_name: str, prefix: str) -> None:
    images = [{"filename": f"{prefix}-{suffix}.png", "idiom": idiom, "scale": scale, "size": size} for suffix, idiom, scale, size, _ in SLOTS]
    write_json(ASSETS / f"{icon_name}.appiconset/Contents.json", {"images": images, "info": {"author": "xcode", "version": 1}})


def write_preview_contents(preview_name: str) -> None:
    write_json(ASSETS / f"{preview_name}.imageset/Contents.json", {"images": [{"filename": f"{preview_name}.png", "idiom": "universal", "scale": "1x"}], "info": {"author": "xcode", "version": 1}})


def generate(icon_name: str, prefix: str, source: Path, preview_name: str) -> None:
    for suffix, _, _, _, pixels in SLOTS:
        resize(source, ASSETS / f"{icon_name}.appiconset/{prefix}-{suffix}.png", pixels)
    resize(source, ASSETS / f"{preview_name}.imageset/{preview_name}.png", 256)
    print(f"{icon_name} generated: {len(SLOTS)} + preview")


def write_all_contents() -> None:
    # The primary set's Contents.json is hand-maintained; alternates are derived from ALTERNATE_ICONS.
    for name in ALTERNATE_ICONS:
        write_contents(name, name)
        write_preview_contents(f"{name}Preview")


def main() -> None:
    # The legacy OSPlayerIcon set references CI-generated files. OnePlayer builds use the OnePlayer icon sets instead.
    shutil.rmtree(ASSETS / "OSPlayerIcon.appiconset", ignore_errors=True)
    write_all_contents()
    generate("OnePlayerIcon", "OnePlayer", source(PRIMARY_SOURCE), "OnePlayerDefaultPreview")
    for name, filename in ALTERNATE_ICONS.items():
        generate(name, name, source(filename), f"{name}Preview")


if __name__ == "__main__":
    import sys
    if sys.argv[1:] == ["--contents-only"]:
        write_all_contents()
    else:
        main()
