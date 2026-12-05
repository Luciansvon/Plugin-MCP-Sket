"""Directly sync the SketchUp MCP extension files into local SketchUp Desktop Plugins."""

from __future__ import annotations

import argparse
import os
import tempfile
from pathlib import Path

from build_rbz import MEMBERS, read_sources


def find_plugins_directories() -> list[tuple[int, Path]]:
    """Find installed SketchUp Desktop Plugins folders sorted newest first."""
    appdata = os.environ.get("APPDATA")
    if not appdata:
        return []
    base = Path(appdata) / "SketchUp"
    if not base.is_dir():
        return []
    found: list[tuple[int, Path]] = []
    for entry in base.iterdir():
        if not entry.is_dir() or not entry.name.startswith("SketchUp "):
            continue
        year_part = entry.name.removeprefix("SketchUp ").strip()
        if not year_part.isdigit():
            continue
        plugins = entry / "SketchUp" / "Plugins"
        if plugins.is_dir():
            found.append((int(year_part), plugins))
    found.sort(key=lambda item: -item[0])
    return found


def install_sources(sources: dict[str, bytes], target: Path) -> list[Path]:
    """Atomically write and byte-verify all extension members into target folder."""
    written: list[Path] = []
    target_resolved = target.resolve()
    for member, data in sources.items():
        dest = (target_resolved / member).resolve()
        if not dest.is_relative_to(target_resolved):
            raise ValueError(f"Unsafe destination path: {dest}")
        dest.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile(
            prefix=".sket-mcp-", dir=dest.parent, delete=False
        ) as handle:
            pending = Path(handle.name)
            handle.write(data)
        try:
            pending.replace(dest)
        finally:
            pending.unlink(missing_ok=True)
        if dest.read_bytes() != data:
            raise OSError(f"Byte verification failed after copying {dest}")
        written.append(dest)
    return written


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", type=int, help="Target SketchUp year (e.g. 2027)")
    parser.add_argument("--target", type=Path, help="Explicit Plugins directory path")
    args = parser.parse_args()

    repo_root = Path(__file__).resolve().parents[1]
    sources = read_sources(repo_root / "extension")

    if args.target:
        target = args.target
        if not target.is_dir():
            parser.exit(1, f"Target Plugins directory does not exist: {target}\n")
    else:
        candidates = find_plugins_directories()
        if args.version is not None:
            candidates = [item for item in candidates if item[0] == args.version]
        if not candidates:
            parser.exit(1, "No installed SketchUp Desktop Plugins directory found.\n")
        target = candidates[0][1]

    installed = install_sources(sources, target)
    print(f"Installed & verified {len(installed)}/{len(MEMBERS)} files into {target}")


if __name__ == "__main__":
    main()
