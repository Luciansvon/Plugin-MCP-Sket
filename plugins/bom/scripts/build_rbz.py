"""Build a deterministic SketchUp RBZ for BOM Workshop."""

import argparse
from hashlib import sha256
from pathlib import Path
import re
from tempfile import NamedTemporaryFile
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo


ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "src"
EXTENSION = "bima_furniture_bom"
LOADER = f"{EXTENSION}.rb"
MEMBERS = (LOADER,) + tuple(
    f"{EXTENSION}/{path}"
    for path in (
        "main.rb", "scanner.rb", "packing.rb", "calculator.rb", "exports.rb", "profile.rb",
        "ecosystem_bridge.rb", "panel/index.html", "panel/style.css", "panel/app.js",
        "panel/icons/bom-16.png", "panel/icons/bom-24.png",
    )
)
BINARY_EXTENSIONS = {".png", ".jpg", ".jpeg"}


def read_sources() -> dict[str, bytes]:
    source_root = SRC.resolve(strict=True)
    contents = {}
    for member in MEMBERS:
        path = SRC / member
        if path.resolve(strict=True) != source_root / member or not path.is_file():
            raise ValueError(f"Invalid extension file: {member}")
        raw = path.read_bytes()
        if path.suffix.lower() in BINARY_EXTENSIONS:
            if not raw:
                raise ValueError(f"Expected non-empty binary file: {member}")
            contents[member] = raw
        else:
            data = raw.replace(b"\r\n", b"\n")
            if not data.strip() or data.decode("utf-8").startswith("\ufeff"):
                raise ValueError(f"Expected non-empty UTF-8 text: {member}")
            contents[member] = data
    return contents


def build(output: Path, contents: dict[str, bytes]) -> str:
    output.parent.mkdir(parents=True, exist_ok=True)
    with NamedTemporaryFile(dir=output.parent, prefix=".bima-bom-", delete=False) as handle:
        pending = Path(handle.name)
    try:
        with ZipFile(pending, "w") as archive:
            for member, data in contents.items():
                info = ZipInfo(member, (1980, 1, 1, 0, 0, 0))
                info.create_system = 3
                info.external_attr = 0o100644 << 16
                archive.writestr(info, data, compress_type=ZIP_DEFLATED, compresslevel=9)
        with ZipFile(pending) as archive:
            if archive.namelist() != list(MEMBERS) or archive.testzip():
                raise ValueError("Unexpected RBZ contents or CRC error")
            if any(archive.read(member) != data for member, data in contents.items()):
                raise ValueError("RBZ contents do not match the extension sources")
        digest = sha256(pending.read_bytes()).hexdigest()
        pending.replace(output)
        return digest
    finally:
        pending.unlink(missing_ok=True)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    try:
        contents = read_sources()
        version = re.search(rb"VERSION\s*=\s*'(\d+\.\d+\.\d+)'", contents[LOADER])
        if not version:
            raise ValueError("Missing version constant")
        output = args.output or ROOT / "dist" / f"BOM-Workshop-{version[1].decode()}.rbz"
        if output.suffix.lower() != ".rbz":
            raise ValueError("Output must have an .rbz extension")
        digest = build(output, contents)
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")
    print(f"Verified {len(contents)} RBZ members and CRC: {output.resolve()}")
    print(f"SHA-256 {digest}")


if __name__ == "__main__":
    main()
