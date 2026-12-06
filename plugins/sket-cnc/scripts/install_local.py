"""Sync the plugin into a SketchUp Plugins directory."""

import argparse
import subprocess
from pathlib import Path

from package_plugin import find_plugins, install, payload


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", type=int, help="Versi SketchUp, misalnya 2027")
    parser.add_argument("--target", type=Path, help="Direktori Plugins untuk instalasi atau pengujian")
    args = parser.parse_args()
    try:
        target = args.target if args.target is not None else find_plugins(args.version)
        _, members = payload()
        root = install(target, members)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{error}\n")
    print(f"Installed and verified {len(members)} files into {root}")


if __name__ == "__main__":
    main()
