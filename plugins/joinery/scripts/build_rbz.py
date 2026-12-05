"""Package the Joinery Studio SketchUp extension."""

import argparse
from hashlib import sha256
from pathlib import Path
import re
from tempfile import NamedTemporaryFile
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo


ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "src"
EXTENSION = "joinery_studio"
LOADER = f"{EXTENSION}.rb"
MEMBERS = (LOADER,) + tuple(
    f"{EXTENSION}/{path}"
    for path in (
        "assets/joinery-16.png",
        "assets/joinery-24.png",
        "config/constants.rb",
        "config/joint_examples.json",
        "config/preset_store.rb",
        "core/geometry/apply_joint.rb",
        "core/geometry/axes_protector.rb",
        "core/geometry/mortise_conflict_suggestions.rb",
        "core/geometry/prism.rb",
        "core/geometry/solid_operator.rb",
        "core/geometry/stored_cut_conflicts.rb",
        "core/math/contact_analyzer.rb",
        "core/math/matrix_decomposer.rb",
        "core/math/obb_collider.rb",
        "core/math/oriented_box.rb",
        "core/math/vector3.rb",
        "core/registry/joint_record.rb",
        "core/registry/storage_manager.rb",
        "core/registry/sync_checker.rb",
        "core/validation/instancing_guard.rb",
        "core/validation/structural_validator.rb",
        "ecosystem_bridge.rb",
        "exporters/cutlist_bridge.rb",
        "exporters/dxf_25d_exporter.rb",
        "exporters/outline_union.rb",
        "joints/angled_tenon.rb",
        "joints/base_joint.rb",
        "joints/bridle_joint.rb",
        "joints/cam_lock.rb",
        "joints/casework_corner.rb",
        "joints/catalog.rb",
        "joints/cnc_profile.rb",
        "joints/dado_rabbet.rb",
        "joints/dowel_domino.rb",
        "joints/dovetail.rb",
        "joints/finger_joint.rb",
        "joints/half_lap.rb",
        "joints/mortise_tenon.rb",
        "main.rb",
        "tools/joinery_tool.rb",
        "tools/occurrence.rb",
        "tools/preview_renderer.rb",
        "ui/dialog_controller.rb",
        "ui/joint_diagram.rb",
        "ui/joint_session.rb",
        "ui/web/app.js",
        "ui/web/index.html",
        "ui/web/joint-diagram.js",
        "ui/web/joint-guide.js",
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
    with NamedTemporaryFile(dir=output.parent, prefix=".joinery-", delete=False) as handle:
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
        output = args.output or ROOT / "dist" / f"Joinery-Studio-{version[1].decode()}.rbz"
        if output.suffix.lower() != ".rbz":
            raise ValueError("Output must have an .rbz extension")
        digest = build(output, contents)
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")
    print(f"Verified {len(contents)} RBZ members, CRC and source bytes: {output.resolve()}")
    print(f"SHA-256 {digest}")


if __name__ == "__main__":
    main()
