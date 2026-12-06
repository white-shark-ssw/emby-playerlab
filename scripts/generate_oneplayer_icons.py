#!/usr/bin/env python3
from pathlib import Path
import base64
import json
import shutil
import subprocess
import tempfile

# Primary icon source is base64 (historical); alternate presets are 1024px PNGs drawn by draw_preset_app_icons.py.
DEFAULT_SOURCE = ("OnePlayerDefault256.b64.*", 2)
ALTERNATE_DIR = Path("scripts/assets/app-icons")
# Keep in sync with AppIconOption in Sources/UI/AppIconSettings.swift and ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES.
ALTERNATE_ICONS = ["OnePlayerAltIcon", "OnePlayerIconAurora", "OnePlayerIconSunset", "OnePlayerIconOcean", "OnePlayerIconFrost", "OnePlayerIconMono"]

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


def decoded_default(target: Path) -> Path:
    pattern, expected_count = DEFAULT_SOURCE
    parts = sorted(Path("scripts/assets").glob(pattern))
    if len(parts) != expected_count:
        raise SystemExit(f"expected exactly {expected_count} OnePlayer icon source part(s) for {pattern}, got {len(parts)}")
    payload = "".join(part.read_text().strip() for part in parts)
    try:
        decoded = base64.b64decode(payload, validate=True)
    except Exception as exc:
        raise SystemExit(f"invalid OnePlayer icon source base64 for {pattern}: {exc}")
    target.write_bytes(decoded)
    if target.stat().st_size == 0:
        raise SystemExit(f"decoded icon source is empty: {pattern}")
    return target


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
    with tempfile.TemporaryDirectory() as temp_dir:
        generate("OnePlayerIcon", "OnePlayer", decoded_default(Path(temp_dir) / "oneplayer-default.jpg"), "OnePlayerDefaultPreview")
    for name in ALTERNATE_ICONS:
        source = ALTERNATE_DIR / f"{name}.png"
        if not source.is_file():
            raise SystemExit(f"missing alternate icon source {source}")
        generate(name, name, source, f"{name}Preview")


if __name__ == "__main__":
    import sys
    if sys.argv[1:] == ["--contents-only"]:
        write_all_contents()
    else:
        main()
