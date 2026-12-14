"""Build a verified RBZ for SketchUp Desktop Windows x64."""

import argparse
import hashlib
import subprocess
from pathlib import Path
from tempfile import NamedTemporaryFile
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

from package_plugin import LOADER, PLUGIN_ID, ROOT, payload, validate_members


def build(output: Path, members: dict[str, bytes], allowed_roots: set[str] | None = None) -> str:
    members = validate_members(members, allowed_roots=allowed_roots)
    if output.suffix.lower() != ".rbz":
        raise ValueError("Nama hasil build harus berakhiran .rbz.")
    if output.is_symlink():
        raise ValueError(f"Path hasil build tidak boleh berupa symlink: {output}")
    output.parent.mkdir(parents=True, exist_ok=True)
    output = output.parent.resolve(strict=True) / output.name
    with NamedTemporaryFile(dir=output.parent, prefix=".pack-", delete=False) as handle:
        staging = Path(handle.name)
    try:
        ordered_names = sorted(members)
        with ZipFile(staging, "w") as archive:
            for name in ordered_names:
                data = members[name]
                entry = ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
                entry.create_system = 3
                entry.external_attr = 0o100644 << 16
                archive.writestr(entry, data, compress_type=ZIP_DEFLATED, compresslevel=9)
        with ZipFile(staging) as archive:
            if archive.namelist() != ordered_names or archive.testzip() is not None:
                raise ValueError("Manifest atau CRC paket berbeda.")
            for name in ordered_names:
                data = members[name]
                if archive.read(name) != data:
                    raise ValueError(f"Isi paket berbeda dari sumber: {name}")
        digest = hashlib.sha256(staging.read_bytes()).hexdigest()
        staging.replace(output)
        return digest
    finally:
        staging.unlink(missing_ok=True)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    try:
        version, members = payload()
        output = args.output or ROOT / "dist" / f"{PLUGIN_ID}-{version}-windows-x64.rbz"
        digest = build(output, members, allowed_roots={LOADER, PLUGIN_ID})
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{error}\n")
    print(f"Verified {len(members)} RBZ members, CRC, and source bytes: {output.resolve()}")
    print(f"SHA-256 {digest}")


if __name__ == "__main__":
    main()
