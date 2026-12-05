"""Sync CadOps Studio into a SketchUp Plugins directory for development."""

import argparse
import os
from pathlib import Path
from shutil import rmtree
import subprocess

from build_rbz import EXTENSION, LOADER, read_sources


def find_target(version: int | None) -> Path:
    app_data = os.environ.get("APPDATA")
    if not app_data:
        raise ValueError("Use --target to specify a SketchUp Plugins directory")
    candidates = []
    for entry in (Path(app_data) / "SketchUp").glob("SketchUp *"):
        year = entry.name.removeprefix("SketchUp ")
        plugins = entry / "SketchUp" / "Plugins"
        if year.isdigit() and (version is None or int(year) == version) and plugins.is_dir():
            candidates.append((int(year), plugins))
    if not candidates:
        raise ValueError("No matching SketchUp Plugins directory")
    return max(candidates)[1]


def install(target: Path, contents: dict[str, bytes]) -> Path:
    root = target.resolve(strict=True)
    if not root.is_dir():
        raise ValueError("Plugins target must be a directory")

    for entry, check in ((root / LOADER, Path.is_file), (root / EXTENSION, Path.is_dir)):
        if entry.resolve() != entry or (entry.exists() and not check(entry)):
            raise ValueError(f"Invalid installation path: {entry}")

    stage = root / ".cadops-studio-installing"
    try:
        stage.mkdir()
    except FileExistsError as error:
        raise OSError(f"Install already in progress or recovery data exists at {stage}") from error
    if stage.resolve().parent != root:
        raise OSError("Installation staging path resolved outside Plugins")

    prepared = stage / "new"
    backup = stage / "old"
    backed_up = []
    published = []
    keep_backup = False
    try:
        backup.mkdir()
        for member, data in contents.items():
            destination = prepared / member
            destination.parent.mkdir(parents=True, exist_ok=True)
            destination.write_bytes(data)
        for name in (LOADER, EXTENSION):
            if (root / name).exists():
                (root / name).replace(backup / name)
                backed_up.append(name)
        for name in (EXTENSION, LOADER):
            (prepared / name).replace(root / name)
            published.append(name)
        for member, data in contents.items():
            if (root / member).read_bytes() != data:
                raise OSError(f"Installed file differs from source: {member}")
    except BaseException as error:
        recovery_errors = []
        moves = ((reversed(published), root, prepared), (reversed(backed_up), backup, root))
        for names, origin, destination in moves:
            for name in names:
                try:
                    (origin / name).replace(destination / name)
                except OSError as recovery_error:
                    recovery_errors.append(str(recovery_error))
        if recovery_errors:
            keep_backup = True
            raise OSError(f"{error}. Recovery files at {stage}: {recovery_errors}") from error
        raise
    finally:
        if not keep_backup:
            rmtree(stage)
    return root


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", type=Path)
    parser.add_argument("--version", type=int)
    parser.add_argument("--ruby-only", action="store_true", help="Install Ruby/UI files without building the Rust worker")
    args = parser.parse_args()
    try:
        contents = read_sources(include_worker=not args.ruby_only)
        root = install(args.target or find_target(args.version), contents)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f"{error}\n")
    print(f"Installed and verified {len(contents)} source files into {root}")


if __name__ == "__main__":
    main()
