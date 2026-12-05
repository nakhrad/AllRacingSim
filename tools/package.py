#!/usr/bin/env python3
"""Package the BeamNG.drive mod as an installable ZIP."""

import argparse
import json
import re
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZIP_DEFLATED, ZipFile


ROOT = Path(__file__).resolve().parents[1]
VERSION_ENTRY = "allracingsim/version.json"
LICENSE_ENTRY = "allracingsim/LICENSE"


def package_mod(source: Path, destination: Path, version: str) -> int:
    source = source.resolve()
    destination = destination.resolve()
    if not re.fullmatch(r"[A-Za-z0-9_-]+\.zip", destination.name):
        raise ValueError("Use a .zip name with letters, numbers, underscores, or hyphens.")
    if destination.is_relative_to(source):
        raise ValueError("The ZIP output must be outside the mod directory.")

    files = sorted(path for path in source.rglob("*") if path.is_file())
    if not files:
        raise ValueError(f"No mod files found in {source}")
    for entry in (VERSION_ENTRY, LICENSE_ENTRY):
        if (source / entry).exists():
            raise ValueError(f"{entry} is reserved by the packager.")

    destination.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=destination.parent, prefix=".package-") as temporary:
        archive_path = Path(temporary) / destination.name
        with ZipFile(archive_path, "w", compression=ZIP_DEFLATED) as archive:
            for path in files:
                archive.write(path, path.relative_to(source).as_posix())
            archive.write(ROOT / "LICENSE", LICENSE_ENTRY)
            archive.writestr(VERSION_ENTRY, json.dumps({"version": version}) + "\n")
        archive_path.replace(destination)

    return len(files) + 2


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--output",
        type=Path,
        default=ROOT / "dist" / "AllRacingSim.zip",
        help="output ZIP path (default: dist/AllRacingSim.zip)",
    )
    args = parser.parse_args()

    try:
        version = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
        if not re.fullmatch(r"v(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*)){2}", version):
            raise ValueError("VERSION must use vMAJOR.MINOR.PATCH.")
        file_count = package_mod(ROOT / "mod", args.output, version)
    except (OSError, ValueError) as error:
        parser.exit(1, f"{parser.prog}: {error}\n")

    print(f"Packaged AllRacingSim {version} ({file_count} files) in {args.output.resolve()}")


if __name__ == "__main__":
    main()
