#!/usr/bin/env python3
"""Validate Dart part-library paths used by the modular Flutter source tree.

This is a structural check, not a substitute for `flutter analyze`.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LIB = ROOT / "mobile" / "lib"
PART_RE = re.compile(r"^\s*part\s+'([^']+)'\s*;\s*$", re.MULTILINE)
PART_OF_RE = re.compile(r"^\s*part\s+of\s+'([^']+)'\s*;\s*$", re.MULTILINE)
IMPORT_RE = re.compile(r"^\s*(?:import|export)\s+", re.MULTILINE)


def validate_library(library: Path, lib_root: Path = LIB) -> list[str]:
    errors: list[str] = []
    if not library.is_file():
        return [f"library does not exist: {library}"]

    source = library.read_text(encoding="utf-8")
    declared = PART_RE.findall(source)
    if not declared:
        return [f"no part files declared in {library.relative_to(lib_root)}"]

    seen: set[Path] = set()
    for relative in declared:
        part = (library.parent / relative).resolve()
        try:
            part.relative_to(lib_root.resolve())
        except ValueError:
            errors.append(f"part escapes mobile/lib: {relative} in {library.name}")
            continue
        if part in seen:
            errors.append(f"part included more than once: {relative}")
            continue
        seen.add(part)
        if not part.is_file():
            errors.append(f"missing part file: {relative} (from {library.name})")
            continue

        part_source = part.read_text(encoding="utf-8")
        part_of = PART_OF_RE.search(part_source)
        if part_of is None:
            errors.append(f"missing `part of` directive: {part.relative_to(lib_root)}")
        else:
            owner = (part.parent / part_of.group(1)).resolve()
            if owner != library.resolve():
                errors.append(
                    f"wrong part owner in {part.relative_to(lib_root)}: {part_of.group(1)}"
                )
        if IMPORT_RE.search(part_source):
            errors.append(f"part file must not contain imports/exports: {part.relative_to(lib_root)}")

    return errors


def main() -> int:
    libraries = (LIB / "main.dart", LIB / "online" / "online_hub_page.dart")
    failures: list[str] = []
    part_count = 0
    for library in libraries:
        errors = validate_library(library)
        if errors:
            failures.extend(errors)
        else:
            count = len(PART_RE.findall(library.read_text(encoding="utf-8")))
            part_count += count
            print(f"OK {library.relative_to(ROOT)}: {count} modules")
    if failures:
        print("Dart module layout validation failed:", file=sys.stderr)
        for failure in failures:
            print(f"- {failure}", file=sys.stderr)
        return 1
    print(f"Validated {len(libraries)} Dart libraries and {part_count} part modules.")
    print("Note: Flutter analyze/test are still required for semantic compilation checks.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
