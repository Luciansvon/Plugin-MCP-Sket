"""Build a reproducible SketchUp RBZ from the extension's runtime files."""

import argparse
import hashlib
from pathlib import Path
import re
import stat
import tempfile
from zipfile import ZIP_STORED, ZipFile, ZipInfo


ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "src"
LOADER = "palette_craft_su.rb"
RUNTIME = SRC / "palette_craft_su"
TEXT_SUFFIXES = {".rb", ".html", ".js", ".css", ".json"}


def read_sources() -> dict[str, bytes]:
    paths = [SRC / LOADER, *sorted(path for path in RUNTIME.rglob("*") if path.is_file())]
    sources = {}
    for path in paths:
        name = path.relative_to(SRC).as_posix()
        contents = path.read_bytes()
        if not contents:
            raise ValueError(f"Empty runtime file: {name}")
        if path.suffix in TEXT_SUFFIXES:
            contents = contents.replace(b"\r\n", b"\n")
            contents.decode("utf-8")
        sources[name] = contents
    if "palette_craft_su/main.rb" not in sources:
        raise ValueError("Missing extension entry point")
    return sources


def build(output: Path, sources: dict[str, bytes]) -> str:
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=output.parent, suffix=".rbz", delete=False) as file:
        pending = Path(file.name)
    try:
        with ZipFile(pending, "w", compression=ZIP_STORED) as archive:
            for name, contents in sources.items():
                info = ZipInfo(name, (1980, 1, 1, 0, 0, 0))
                info.create_system = 3
                info.external_attr = (stat.S_IFREG | 0o644) << 16
                archive.writestr(info, contents)
        with ZipFile(pending) as archive:
            if archive.namelist() != list(sources) or archive.testzip() is not None:
                raise ValueError("Invalid RBZ layout or checksum")
            for name, contents in sources.items():
                if archive.read(name) != contents:
                    raise ValueError(f"Archive member differs from source: {name}")
        digest = hashlib.sha256(pending.read_bytes()).hexdigest()
        pending.replace(output)
        return digest
    finally:
        pending.unlink(missing_ok=True)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    sources = read_sources()
    name = re.search(rb"^\s*NAME = '([A-Za-z0-9_-]+)'$", sources[LOADER], re.MULTILINE)
    version = re.search(rb"^\s*VERSION = '([0-9]+\.[0-9]+\.[0-9]+)'$", sources[LOADER], re.MULTILINE)
    if name is None or version is None:
        parser.error("NAME or VERSION is missing or invalid in the extension loader")
    package = f"{name[1].decode('ascii')}-{version[1].decode('ascii')}.rbz"
    output = args.output or ROOT / "dist" / package
    digest = build(output.resolve(), sources)
    print(f"RBZ_VERIFIED {len(sources)} files · {output.resolve()}")
    print(f"SHA-256 {digest}")


if __name__ == "__main__":
    main()
