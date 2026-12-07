"""Package the CadOps Studio SketchUp extension."""

import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess
from tempfile import NamedTemporaryFile
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo


ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "src"
EXTENSION = "cadops_studio"
LOADER = f"{EXTENSION}.rb"
TARGET = "x86_64-pc-windows-msvc"
BINARY_LIMIT = 16 * 1024 * 1024
SOURCE_MEMBERS = (LOADER,) + tuple(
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
        "core/boolean_kernel.rb",
        "core/forma_bridge.rb",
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
        "ui/profile_preview_overlay.rb",
        "ui/tool_preview_content.rb",
        "ui/web/app.js",
        "ui/web/index.html",
        "ui/web/style.css",
    )
)
WORKER_BIN_MEMBER = f"{EXTENSION}/bin/{TARGET}/{EXTENSION}-backend.exe"
WORKER_MANIFEST_MEMBER = f"{EXTENSION}/bin/{TARGET}/manifest.json"
MEMBERS = SOURCE_MEMBERS + (WORKER_BIN_MEMBER, WORKER_MANIFEST_MEMBER)


def build_worker() -> bytes:
    crate = ROOT / "native" / "cadops_kernel"
    target_dir = crate / "target"
    subprocess.run(
        [
            "cargo",
            "build",
            "--locked",
            "--release",
            "--manifest-path",
            str(crate / "Cargo.toml"),
            "--target-dir",
            str(target_dir),
            "--target",
            TARGET,
        ],
        check=True,
    )
    binary = target_dir / TARGET / "release" / "cadops_kernel.exe"
    image = binary.read_bytes()
    if not image.startswith(b"MZ") or len(image) > BINARY_LIMIT:
        raise ValueError(f"Invalid Windows x64 worker binary: {binary}")
    return image


def read_sources(include_worker: bool = True) -> dict[str, bytes]:
    root = SRC.resolve(strict=True)
    result = {}
    for member in SOURCE_MEMBERS:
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

    if include_worker:
        image = build_worker()
        manifest = {
            "schema_version": 1,
            "target": TARGET,
            "sha256": sha256(image).hexdigest(),
        }
        result[WORKER_BIN_MEMBER] = image
        result[WORKER_MANIFEST_MEMBER] = (json.dumps(manifest, sort_keys=True) + "\n").encode("utf-8")
    return result


def build(output: Path, contents: dict[str, bytes]) -> str:
    output.parent.mkdir(parents=True, exist_ok=True)
    expected_members = list(contents.keys())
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
            if archive.namelist() != expected_members or archive.testzip() is not None:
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
    parser.add_argument("--ruby-only", action="store_true", help="Package Ruby/UI files without compiling the Rust worker")
    args = parser.parse_args()
    try:
        contents = read_sources(include_worker=not args.ruby_only)
        version = re.search(rb"VERSION\s*=\s*'(\d+\.\d+\.\d+)'", contents[LOADER])
        if not version:
            raise ValueError("Missing extension version")
        suffix = "" if args.ruby_only else "-windows-x64"
        output = args.output or ROOT / "dist" / f"CadOps-Studio-{version[1].decode()}{suffix}.rbz"
        if output.suffix.lower() != ".rbz":
            raise ValueError("Output must have an .rbz extension")
        digest = build(output, contents)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f"{error}\n")
    print(f"Verified {len(contents)} RBZ members, CRC and source bytes: {output.resolve()}")
    print(f"SHA-256 {digest}")


if __name__ == "__main__":
    main()
