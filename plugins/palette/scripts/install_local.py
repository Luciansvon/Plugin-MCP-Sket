"""Sync plugin-palleteGen into the SketchUp MCP ecosystem's Plugins directory."""

from __future__ import annotations

import argparse
import os
from pathlib import Path
from shutil import copy2, rmtree
import sys
from tempfile import mkdtemp

SCRIPTS_DIR = Path(__file__).resolve().parent
if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

from build_rbz import LOADER, read_sources  # noqa: E402


def find_target(version: int | None) -> Path:
    app_data = os.environ.get("APPDATA")
    if not app_data:
        raise ValueError("Use --target to specify a SketchUp Plugins directory")
    candidates = []
    for entry in (Path(app_data) / "SketchUp").glob("SketchUp *"):
        year = entry.name.removeprefix("SketchUp ")
        plugins = entry / "SketchUp" / "Plugins"
        if year.isdigit() and (version is None or version == int(year)) and plugins.is_dir():
            candidates.append((int(year), plugins))
    if not candidates:
        raise ValueError("No matching SketchUp Plugins directory")
    return max(candidates)[1]


def install(target: Path, contents: dict[str, bytes]) -> None:
    root = target.resolve(strict=True)
    if not root.is_dir():
        raise ValueError("Target Plugins path must be a directory")
    members = [member for member in contents if member != LOADER] + [LOADER]
    for member in members:
        destination = root / member
        if destination.resolve() != destination or (destination.exists() and not destination.is_file()):
            raise ValueError(f"Invalid installation path: {member}")

    stage = Path(mkdtemp(prefix=".bima-palette-", dir=root))
    if stage.resolve().parent != root:
        raise ValueError("Installation staging directory is outside the Plugins directory")
    applied = []
    keep_backup = False
    try:
        prepared = []
        for index, member in enumerate(members):
            destination = root / member
            pending = stage / f"new-{index}"
            backup = stage / f"old-{index}" if destination.is_file() else None
            pending.write_bytes(contents[member])
            if backup:
                copy2(destination, backup)
            prepared.append((member, destination, pending, backup))

        for member, destination, pending, backup in prepared:
            destination.parent.mkdir(parents=True, exist_ok=True)
            pending.replace(destination)
            applied.append((destination, backup))
            if destination.read_bytes() != contents[member]:
                raise OSError(f"Installed file did not match: {member}")
    except OSError as error:
        rollback_errors = []
        for destination, backup in reversed(applied):
            try:
                if backup:
                    backup.replace(destination)
                else:
                    destination.unlink()
            except OSError as rollback_error:
                rollback_errors.append(str(rollback_error))
        if rollback_errors:
            keep_backup = True
            raise OSError(f"{error}. Backup files remain at {stage}: {rollback_errors}") from error
        raise
    finally:
        if not keep_backup:
            rmtree(stage)
    print(f"Installed and verified {len(members)} files into {root}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", type=int)
    parser.add_argument("--target", type=Path)
    args = parser.parse_args()
    try:
        install(args.target or find_target(args.version), read_sources())
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
