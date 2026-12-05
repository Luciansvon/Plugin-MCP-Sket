"""Build and verify the SketchUp extension archive."""

import argparse
import hashlib
import re
import stat
import tempfile
from pathlib import Path, PurePosixPath
from zipfile import ZIP_STORED, BadZipFile, ZipFile, ZipInfo

REPO_ROOT = Path(__file__).resolve().parents[1]
EXTENSION = "luciansvon_sketchup_mcp"
LOADER = f"{EXTENSION}.rb"
SUPPORT_FILES = (
    "bridge.rb",
    "commands.rb",
    "main.rb",
    "panel.rb",
    "registry.rb",
    "panel/index.html",
    "panel/panel.js",
    "panel/style.css",
)
MEMBERS = (LOADER, *(f"{EXTENSION}/{file}" for file in SUPPORT_FILES))
ZIP_TIME = (1980, 1, 1, 0, 0, 0)


def read_sources(source: Path) -> dict[str, bytes]:
    sources = {}
    for member in MEMBERS:
        parts = PurePosixPath(member).parts
        for length in range(len(parts) + 1):
            path = source.joinpath(*parts[:length])
            info = path.lstat()
            reparse = (
                getattr(info, "st_file_attributes", 0)
                & stat.FILE_ATTRIBUTE_REPARSE_POINT
            )
            if stat.S_ISLNK(info.st_mode) or reparse:
                raise ValueError(
                    f"Extension path contains a link or reparse point: {path}"
                )
        if not stat.S_ISREG(info.st_mode):
            raise ValueError(f"Extension member is not a regular file: {path}")
        data = path.read_bytes().replace(b"\r\n", b"\n")
        if not data.strip():
            raise ValueError(f"Extension member is empty: {path}")
        data.decode("utf-8")
        sources[member] = data
    return sources


def verify_archive(path: Path, sources: dict[str, bytes]) -> None:
    with ZipFile(path, "r") as archive:
        if archive.namelist() != list(MEMBERS):
            raise BadZipFile("Unexpected RBZ file layout")
        bad_member = archive.testzip()
        if bad_member is not None:
            raise BadZipFile(f"RBZ member has an invalid CRC: {bad_member}")
        for member in MEMBERS:
            if archive.read(member) != sources[member]:
                raise BadZipFile(f"RBZ member differs from source: {member}")


def build_archive(output: Path, sources: dict[str, bytes]) -> str:
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(
        prefix=".sketchup-mcp-", dir=output.parent, delete=False
    ) as file:
        pending = Path(file.name)
    try:
        with ZipFile(pending, "w") as archive:
            for name in MEMBERS:
                info = ZipInfo(name, ZIP_TIME)
                info.create_system = 3
                info.external_attr = (stat.S_IFREG | 0o644) << 16
                archive.writestr(info, sources[name], compress_type=ZIP_STORED)
        verify_archive(pending, sources)
        sha256 = hashlib.sha256(pending.read_bytes()).hexdigest()
        pending.replace(output)
        return sha256
    finally:
        pending.unlink(missing_ok=True)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, help="Path for the generated .rbz")
    args = parser.parse_args()
    try:
        sources = read_sources(REPO_ROOT / "extension")
        version = re.search(
            rb"^\s*VERSION\s*=\s*['\"]([0-9]+\.[0-9]+\.[0-9]+)['\"]",
            sources[LOADER],
            re.MULTILINE,
        )
        if version is None:
            raise ValueError("The extension loader is missing its package version")
        release = version[1].decode("ascii")
        output = (
            args.output or (REPO_ROOT / "dist" / f"SketchUp-MCP-{release}.rbz")
        ).absolute()
        if output.suffix.lower() != ".rbz":
            raise ValueError("The package output path must end in .rbz")
        sha256 = build_archive(output, sources)
    except (OSError, ValueError, BadZipFile) as error:
        parser.exit(1, f"Could not build the RBZ. {error}\n")
    print(f"Verified ZIP layout and CRC for {len(MEMBERS)} members in {output}")
    print(f"SHA-256 {sha256}")


if __name__ == "__main__":
    main()
