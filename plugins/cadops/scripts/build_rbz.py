"""Package the CadOps Studio SketchUp extension."""

import argparse
from hashlib import sha256
from pathlib import Path
import re
from tempfile import NamedTemporaryFile
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo


ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "src"
EXTENSION = "cadops_studio"
LOADER = f"{EXTENSION}.rb"
MEMBERS = (LOADER,) + tuple(
    f"{EXTENSION}/{path}"
    for path in (
        "api.rb",
        "assets/cadops-16.png",
        "assets/cadops-24.png",
        "assets/tool-bevel.svg",
        "assets/tool-boolean.svg",
        "assets/tool-clean.svg",
        "assets/tool-close-hole.svg",
        "assets/tool-deform.svg",
        "assets/tool-loft.svg",
        "assets/tool-mirror.svg",
        "assets/tool-panel.svg",
        "assets/tool-shell.svg",
        "assets/tool-slice.svg",
        "assets/tool-thicken.svg",
        "config/constants.rb",
        "core/geometry_writer.rb",
        "core/instance_resolver.rb",
        "core/mesh_sanitizer.rb",
        "core/metadata_manager.rb",
        "core/preflight_validator.rb",
        "core/semantic_selector.rb",
        "core/transaction_guard.rb",
        "ecosystem_bridge.rb",
        "engines/bevel_engine.rb",
        "engines/bevel_profiles.rb",
        "engines/boolean_engine.rb",
        "engines/deform_engine.rb",
        "engines/loft_engine.rb",
        "engines/mirror_engine.rb",
        "engines/shell_engine.rb",
        "engines/slice_engine.rb",
        "engines/thicken_engine.rb",
        "main.rb",
        "tools/bevel_tool.rb",
        "tools/boolean_pick_tool.rb",
        "tools/preview_renderer.rb",
        "ui/dialog_controller.rb",
        "ui/web/app.js",
        "ui/web/index.html",
        "ui/web/style.css",
    )
)


def read_sources() -> dict[str, bytes]:
    root = SRC.resolve(strict=True)
    result = {}
    for member in MEMBERS:
        path = root / member
        if path.resolve(strict=True) != path or not path.is_file():
            raise ValueError(f"Invalid source file: {member}")
        data = path.read_bytes()
        if path.suffix == ".png":
            if not data.startswith(b"\x89PNG\r\n\x1a\n"):
                raise ValueError(f"Expected a PNG icon: {member}")
        else:
            data = data.replace(b"\r\n", b"\n")
            text = data.decode("utf-8")
            if not text.strip() or text.startswith("\ufeff"):
                raise ValueError(f"Expected UTF-8 source: {member}")
        result[member] = data
    return result


def build(output: Path, contents: dict[str, bytes]) -> str:
    output.parent.mkdir(parents=True, exist_ok=True)
    with NamedTemporaryFile(dir=output.parent, prefix=".cadops-", delete=False) as handle:
        pending = Path(handle.name)
    try:
        with ZipFile(pending, "w") as archive:
            for member, data in contents.items():
                info = ZipInfo(member, date_time=(1980, 1, 1, 0, 0, 0))
                info.create_system = 3
                info.external_attr = 0o100644 << 16
                archive.writestr(info, data, compress_type=ZIP_DEFLATED, compresslevel=9)
        with ZipFile(pending) as archive:
            if archive.namelist() != list(MEMBERS) or archive.testzip() is not None:
                raise ValueError("RBZ verification failed: manifest or CRC mismatch")
            for member, data in contents.items():
                if archive.read(member) != data:
                    raise ValueError(f"RBZ member differs from source: {member}")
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
            raise ValueError("Missing extension version")
        output = args.output or ROOT / "dist" / f"CadOps-Studio-{version[1].decode()}.rbz"
        if output.suffix.lower() != ".rbz":
            raise ValueError("Output must have an .rbz extension")
        digest = build(output, contents)
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")
    print(f"Verified {len(contents)} RBZ members, CRC and source bytes: {output.resolve()}")
    print(f"SHA-256 {digest}")


if __name__ == "__main__":
    main()
