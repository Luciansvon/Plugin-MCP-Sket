"""List and sync the Hub and plugins in this repository into SketchUp Desktop."""

from __future__ import annotations

import argparse
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def discover_installers(repo_root: Path) -> list[tuple[str, Path]]:
    """Find the Hub and the direct plugin folders under plugins/."""
    repo_root = repo_root.resolve()
    plugins_dir = repo_root / "plugins"
    candidates = [("hub", repo_root / "scripts" / "install_local.py")]
    if plugins_dir.is_dir() and plugins_dir.resolve() == plugins_dir:
        for child in sorted(plugins_dir.iterdir(), key=lambda path: path.name.casefold()):
            if not child.is_dir() or child.name.startswith(".") or child.resolve() != child:
                continue
            if child.name.casefold() != "hub":
                candidates.append((child.name, child / "scripts" / "install_local.py"))
    return [
        (name, path)
        for name, path in candidates
        if path.is_file() and path.resolve() == path
    ]


def main() -> None:
    installers = discover_installers(ROOT)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--list", action="store_true", help="List available components without installing")
    parser.add_argument(
        "--plugin",
        action="append",
        choices=[name for name, _ in installers],
        help="Install the named component only (repeat to select more)",
    )
    parser.add_argument("--version", type=int, help="Target SketchUp year (e.g. 2027)")
    parser.add_argument("--target", type=Path, help="Explicit Plugins directory path")
    args = parser.parse_args()

    if not installers:
        parser.exit(1, f"No ecosystem installers found under {ROOT}\n")
    if args.plugin:
        installers = [(name, path) for name, path in installers if name in args.plugin]

    if args.list:
        for name, installer in installers:
            print(f"{name}\t{installer.relative_to(ROOT).as_posix()}")
        return

    extra_args: list[str] = []
    if args.version is not None:
        extra_args.extend(["--version", str(args.version)])
    if args.target is not None:
        extra_args.extend(["--target", str(args.target.resolve())])

    print(f"Found {len(installers)} ecosystem component(s) in {ROOT}:", flush=True)
    for name, installer in installers:
        print(f"-> Installing {name} ({installer.relative_to(ROOT).as_posix()})", flush=True)
        result = subprocess.run(
            [sys.executable, str(installer), *extra_args],
            cwd=installer.parents[1],
            check=False,
        )
        if result.returncode != 0:
            parser.exit(result.returncode, f"Installer failed for {name}\n")

    print("ECOSYSTEM_INSTALL_VERIFIED_OK")


if __name__ == "__main__":
    main()
