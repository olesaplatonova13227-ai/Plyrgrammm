#!/usr/bin/env python3
"""Validate that bundled PlyrGram artwork is present and registered for Flutter."""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MOBILE = ROOT / "mobile"
ASSET_ROOT = MOBILE / "assets" / "plyrgram"
PUBSPEC = MOBILE / "pubspec.yaml"
DART_FILES = list((MOBILE / "lib").rglob("*.dart"))


def fail(message: str) -> None:
    print(f"ERROR: {message}", file=sys.stderr)
    raise SystemExit(1)


def main() -> None:
    if not PUBSPEC.exists():
        fail("mobile/pubspec.yaml is missing")
    pubspec = PUBSPEC.read_text(encoding="utf-8")
    asset_dirs = sorted(p for p in ASSET_ROOT.iterdir() if p.is_dir())
    if not asset_dirs:
        fail("No asset folders found")

    files: set[str] = set()
    count = 0
    for folder in asset_dirs:
        rel_dir = folder.relative_to(MOBILE).as_posix() + "/"
        if rel_dir not in pubspec:
            fail(f"Asset folder is not declared in pubspec.yaml: {rel_dir}")
        folder_count = 0
        for path in folder.iterdir():
            if not path.is_file():
                continue
            rel = path.relative_to(MOBILE).as_posix()
            files.add(rel)
            count += 1
            folder_count += 1
            data = path.read_bytes()
            if path.suffix.lower() == ".png" and not data.startswith(b"\x89PNG\r\n\x1a\n"):
                fail(f"Invalid PNG header: {rel}")
            if path.suffix.lower() in {".jpg", ".jpeg"} and not data.startswith(b"\xff\xd8"):
                fail(f"Invalid JPEG header: {rel}")
        if folder_count == 0:
            fail(f"Empty declared asset folder: {rel_dir}")

    # Verify all literal asset references in Dart sources resolve to real files.
    refs: set[str] = set()
    for dart_file in DART_FILES:
        source = dart_file.read_text(encoding="utf-8")
        refs.update(ref for ref in re.findall(r"['\"](assets/plyrgram/[^'\"]+\.(?:png|jpe?g|webp))['\"]", source)
                    if "$" not in ref)
    image_files = {path for path in files if Path(path).suffix.lower() in {".png", ".jpg", ".jpeg", ".webp"}}
    missing = sorted(ref for ref in refs if ref not in files)
    if missing:
        fail("Dart code references missing asset(s):\n" + "\n".join(missing))
    unused = sorted(image_files - refs)
    if unused:
        fail("Asset(s) are not referenced in the app/library code:\n" + "\n".join(unused))

    manifest_path = ASSET_ROOT / "asset_manifest.json"
    if not manifest_path.exists():
        fail("asset_manifest.json is missing")
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    actual_counts = {folder.name: sum(1 for path in folder.iterdir() if path.is_file()) for folder in asset_dirs}
    if manifest.get("counts") != actual_counts or manifest.get("total_images") != count:
        fail("asset_manifest.json does not match the files on disk")

    # Pattern assets are selected by generated index-based paths in collectible artwork.
    patterns = sorted((ASSET_ROOT / "collectible_patterns").glob("pattern_*.png"))
    expected_patterns = {f"pattern_{index:02d}.png" for index in range(1, 31)}
    found_patterns = {path.name for path in patterns}
    if expected_patterns != found_patterns:
        fail("Collectible pattern files must be pattern_01.png through pattern_30.png")
    stickers = sorted((ASSET_ROOT / "stickers").glob("sticker_*.png"))
    avatars = sorted((ASSET_ROOT / "avatars").glob("avatar_*.png"))
    wallpapers = sorted((ASSET_ROOT / "wallpapers").glob("wallpaper_*.jpg"))
    if not all((stickers, avatars, wallpapers)):
        fail("Sticker, avatar, and wallpaper catalogues must all be populated")

    print(f"Asset validation passed: {len(image_files)} images and {count - len(image_files)} metadata file(s) in {len(asset_dirs)} folders")
    print(f"All image assets are referenced in app/library code: {len(refs)}")
    print(f"Stickers: {len(stickers)} | Avatars: {len(avatars)} | Wallpapers: {len(wallpapers)} | Patterns: {len(patterns)}")


if __name__ == "__main__":
    main()
