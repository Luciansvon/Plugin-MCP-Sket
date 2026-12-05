"""Build and verify the Sket Namer (pulgin_namer) SketchUp extension archive."""

from __future__ import annotations

import argparse
import hashlib
import re
import stat
import tempfile
from pathlib import Path
from zipfile import ZIP_STORED, BadZipFile, ZipFile, ZipInfo

REPO_ROOT = Path(__file__).resolve().parents[1]
SRC_DIR = REPO_ROOT / "src"
LOADER = "pulgin_namer.rb"
SUBDIR = "pulgin_namer"
ZIP_TIME = (1980, 1, 1, 0, 0, 0)
TEXT_EXTENSIONS = {".rb", ".html", ".css", ".js", ".json", ".md"}


def collect_members(src_root: Path) -> list[str]:
    members = [LOADER]
    sub_root = src_root / SUBDIR
    for path in sorted(sub_root.rglob("*"), key=lambda p: p.as_posix()):
        if path.is_file():
            members.append(path.relative_to(src_root).as_posix())
    return members


def read_sources(src_root: Path) -> tuple[list[str], dict[str, bytes]]:
    members = collect_members(src_root)
    sources: dict[str, bytes] = {}
    for member in members:
        path = src_root / member
        data = path.read_bytes()
        if path.suffix.lower() in TEXT_EXTENSIONS:
            data = data.replace(b"\r\n", b"\n")
            data.decode("utf-8")
        if not data:
            raise ValueError(f"Extension member is empty: {path}")
        sources[member] = data
    return members, sources


def verify_archive(path: Path, members: list[str], sources: dict[str, bytes]) -> None:
    with ZipFile(path, "r") as archive:
        if archive.namelist() != members:
            raise BadZipFile("Unexpected RBZ file layout")
        bad_member = archive.testzip()
        if bad_member is not None:
            raise BadZipFile(f"RBZ member has an invalid CRC: {bad_member}")
        for member in members:
            if archive.read(member) != sources[member]:
                raise BadZipFile(f"RBZ member differs from source: {member}")


def build_archive(output: Path, members: list[str], sources: dict[str, bytes]) -> str:
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(
        prefix=".pulgin-namer-", dir=output.parent, delete=False
    ) as file:
        pending = Path(file.name)
    try:
        with ZipFile(pending, "w") as archive:
            for name in members:
                info = ZipInfo(name, ZIP_TIME)
                info.create_system = 3
                info.external_attr = (stat.S_IFREG | 0o644) << 16
                archive.writestr(info, sources[name], compress_type=ZIP_STORED)
        verify_archive(pending, members, sources)
        sha256 = hashlib.sha256(pending.read_bytes()).hexdigest()
        pending.replace(output)
        return sha256
    finally:
        pending.unlink(missing_ok=True)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, help="Path for the generated .rbz")
    args = parser.parse_args()

    members, sources = read_sources(SRC_DIR)
    version = re.search(
        rb"^\s*PLUGIN_VERSION\s*=\s*['\"]([0-9]+\.[0-9]+\.[0-9]+)['\"]",
        sources[LOADER],
        re.MULTILINE,
    )
    if version is None:
        parser.exit(1, "The extension loader is missing PLUGIN_VERSION\n")
    release = version[1].decode("ascii")
    output = (
        args.output or (REPO_ROOT / ".artifacts" / f"pulgin_namer-{release}.rbz")
    ).absolute()
    sha256 = build_archive(output, members, sources)

    # Also keep .artifacts/pulgin_namer.rbz updated as documented in README
    latest = (REPO_ROOT / ".artifacts" / "pulgin_namer.rbz").absolute()
    if output != latest:
        build_archive(latest, members, sources)

    print(f"Verified ZIP layout and CRC for {len(members)} members in {output}")
    print(f"SHA-256 {sha256}")


if __name__ == "__main__":
    main()
