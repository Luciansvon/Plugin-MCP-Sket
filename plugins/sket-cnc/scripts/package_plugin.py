"""Build the platform worker and collect a reproducible SketchUp payload."""

import hashlib
import json
import os
import re
import shlex
import shutil
import struct
import subprocess
import tomllib
from collections.abc import Mapping
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PLUGIN_ID = "sket_cnc"
LOADER = f"{PLUGIN_ID}.rb"
TARGET = "x86_64-pc-windows-msvc"
SOURCE_TYPES = {".rb", ".html", ".css", ".js", ".json", ".png", ".svg", ".jpg", ".jpeg", ".webp", ".woff2"}
PE_MACHINE_AMD64 = 0x8664
PE_MAGIC_PE32_PLUS = 0x020B
PE_EXECUTABLE_IMAGE = 0x0002
PE_DLL = 0x2000
MAX_WORKER_BYTES = 16 * 1024 * 1024
INSTALL_STAGE_NAME = f".{PLUGIN_ID}-installing"
_WINDOWS_INVALID = set('<>:"|?*')
_WINDOWS_RESERVED = {"CON", "PRN", "AUX", "NUL", *(f"COM{i}" for i in range(1, 10)), *(f"LPT{i}" for i in range(1, 10))}


def validate_members(members: Mapping[str, bytes], *, allowed_roots: set[str] | None = None) -> dict[str, bytes]:
    """Validate and copy a package manifest before any filesystem mutation."""
    if not isinstance(members, Mapping) or not members:
        raise ValueError("Daftar anggota paket harus berupa mapping yang tidak kosong.")
    checked: dict[str, bytes] = {}
    folded: dict[str, str] = {}
    dir_prefixes: dict[str, str] = {}
    for raw_name, data in members.items():
        if not isinstance(raw_name, str) or not raw_name or "\\" in raw_name:
            raise ValueError(f"Nama anggota paket tidak valid: {raw_name!r}")
        if raw_name.startswith("/") or re.match(r"^[A-Za-z]:", raw_name):
            raise ValueError(f"Path absolut tidak diizinkan: {raw_name!r}")
        parts = raw_name.split("/")
        if any(part in {"", ".", ".."} for part in parts):
            raise ValueError(f"Path relatif tidak diizinkan: {raw_name!r}")
        for part in parts:
            if any(ord(char) < 32 or ord(char) == 0x7F or char in _WINDOWS_INVALID for char in part) or part.endswith((" ", ".")):
                raise ValueError(f"Nama anggota tidak aman untuk Windows: {raw_name!r}")
            stem = part.split(".", 1)[0].rstrip(" .").upper()
            if stem in _WINDOWS_RESERVED:
                raise ValueError(f"Nama perangkat Windows tidak diizinkan: {raw_name!r}")
        if allowed_roots is not None and parts[0] not in allowed_roots:
            raise ValueError(f"Path anggota berada di luar root yang diizinkan: {raw_name!r}")
        if allowed_roots == {LOADER, PLUGIN_ID}:
            if parts[0] == LOADER and len(parts) != 1:
                raise ValueError(f"Loader tidak boleh memiliki turunan: {raw_name!r}")
            if parts[0] == PLUGIN_ID and len(parts) < 2:
                raise ValueError(f"Anggota plugin harus berada di dalam direktori {PLUGIN_ID}: {raw_name!r}")
        key = raw_name.casefold()
        if key in folded:
            raise ValueError(f"Nama anggota bentrok tanpa membedakan kapitalisasi: {folded[key]!r} dan {raw_name!r}")
        if key in dir_prefixes:
            raise ValueError(f"Nama berkas bentrok dengan direktori anggota lain: {raw_name!r} dan {dir_prefixes[key]!r}")
        for depth in range(1, len(parts)):
            prefix_key = "/".join(parts[:depth]).casefold()
            if prefix_key in folded:
                raise ValueError(f"Nama direktori bentrok dengan berkas anggota lain: {raw_name!r} dan {folded[prefix_key]!r}")
            dir_prefixes.setdefault(prefix_key, raw_name)
        if not isinstance(data, bytes):
            raise TypeError(f"Isi anggota harus berupa bytes: {raw_name!r}")
        folded[key] = raw_name
        checked[raw_name] = data
    return checked


def _contained_path(root: Path, relative: str) -> Path:
    destination = root.joinpath(*relative.split("/"))
    try:
        destination.resolve(strict=False).relative_to(root.resolve(strict=True))
    except ValueError as error:
        raise ValueError(f"Target anggota berada di luar root yang diizinkan: {relative}") from error
    return destination


def _split_rustflags(raw: str) -> list[str]:
    lexer = shlex.shlex(raw, posix=True)
    lexer.escape = ""
    lexer.commenters = ""
    lexer.whitespace_split = True
    return list(lexer)


def _parse_config_rustflags(value: object) -> list[str]:
    if isinstance(value, str):
        return _split_rustflags(value) if value.strip() else []
    if isinstance(value, list):
        return [str(flag) for flag in value]
    return []


def _cargo_build_environment(crate: Path, base_env: Mapping[str, str] | None = None) -> tuple[dict[str, str], list[str]]:
    environment = dict(os.environ if base_env is None else base_env)
    absolute = crate.resolve()
    prefixes: dict[str, str] = {}

    def add_prefix(path: Path | str, replacement: str) -> None:
        value = str(path)
        if not value:
            return
        for candidate in (value, value.replace("\\", "/"), value.replace("/", "\\")):
            prefixes.setdefault(candidate, replacement)

    add_prefix(absolute, ".")
    add_prefix("native/backend", ".")
    add_prefix("./native/backend", ".")
    add_prefix(".\\native\\backend", ".")

    def env_home(name: str, fallback: Path | None = None) -> Path | None:
        value = environment.get(name)
        if value is None:
            return fallback
        stripped = value.strip()
        return Path(stripped) if stripped else fallback

    home = env_home("USERPROFILE") or env_home("HOME") or Path.home()

    add_prefix(env_home("CARGO_HOME", home / ".cargo"), "CARGO_HOME")
    add_prefix(env_home("RUSTUP_HOME", home / ".rustup"), "RUSTUP_HOME")
    remap_args = [argument for prefix, replacement in prefixes.items() for argument in ("--remap-path-prefix", f"{prefix}={replacement}")]

    # The Windows linker otherwise embeds timestamps and a random PDB identifier.
    remap_args.extend(["-C", "link-arg=/Brepro"])
    target_rustflags_var = f"CARGO_TARGET_{TARGET.upper().replace('-', '_')}_RUSTFLAGS"
    rustflags_env = environment.get("RUSTFLAGS", "").strip()
    target_env = environment.get(target_rustflags_var, "").strip()
    build_env = environment.get("CARGO_BUILD_RUSTFLAGS", "").strip()

    if "CARGO_ENCODED_RUSTFLAGS" in environment:
        encoded_flags = environment["CARGO_ENCODED_RUSTFLAGS"]
        flags = encoded_flags.split("\x1f") if encoded_flags else []
    elif rustflags_env or target_env or build_env:
        selected = rustflags_env or target_env or build_env
        flags = _split_rustflags(selected)
    else:
        # No environment override: keep rustflags already declared in the crate config.
        for key in ("RUSTFLAGS", "CARGO_BUILD_RUSTFLAGS", target_rustflags_var):
            if key in environment and not environment[key].strip():
                environment.pop(key)
        config_path = absolute / ".cargo" / "config.toml"
        configured: list[str] = []
        if config_path.is_file():
            with config_path.open("rb") as handle:
                config_data = tomllib.load(handle)
            target_flags = _parse_config_rustflags(
                config_data.get("target", {}).get(TARGET, {}).get("rustflags", [])
            )
            build_flags = _parse_config_rustflags(
                config_data.get("build", {}).get("rustflags", [])
            )
            configured = target_flags if target_flags else build_flags
        config = f"target.{TARGET}.rustflags={json.dumps([*configured, *remap_args])}"
        return environment, ["--config", config]

    flags.extend(remap_args)
    environment["CARGO_ENCODED_RUSTFLAGS"] = "\x1f".join(flags)
    environment.pop("CARGO_BUILD_RUSTFLAGS", None)
    environment.pop("RUSTFLAGS", None)
    environment.pop(target_rustflags_var, None)
    return environment, []


def _validate_windows_x64_pe32_plus(image: bytes) -> None:
    if len(image) < 0x40 or image[:2] != b"MZ":
        raise ValueError("Worker tidak memiliki header DOS PE yang valid.")

    pe_offset = struct.unpack_from("<I", image, 0x3C)[0]
    if (
        pe_offset < 0x40
        or pe_offset > len(image) - 24
        or image[pe_offset : pe_offset + 4] != b"PE\0\0"
    ):
        raise ValueError("Worker tidak memiliki header PE yang lengkap.")

    machine = struct.unpack_from("<H", image, pe_offset + 4)[0]
    section_count = struct.unpack_from("<H", image, pe_offset + 6)[0]
    optional_header_size = struct.unpack_from("<H", image, pe_offset + 20)[0]
    characteristics = struct.unpack_from("<H", image, pe_offset + 22)[0]
    optional_header = pe_offset + 24
    if machine != PE_MACHINE_AMD64:
        raise ValueError("Worker harus berarsitektur Windows x64 (PE machine 0x8664).")
    if not characteristics & PE_EXECUTABLE_IMAGE or characteristics & PE_DLL:
        raise ValueError("Worker PE harus berupa executable dan bukan DLL.")
    if section_count == 0:
        raise ValueError("Worker PE tidak memiliki section.")
    if optional_header_size < 2 or optional_header + optional_header_size > len(image):
        raise ValueError("Optional header worker PE tidak lengkap.")
    section_table = optional_header + optional_header_size
    section_table_end = section_table + section_count * 40
    if section_table_end > len(image):
        raise ValueError("Tabel section worker PE tidak lengkap.")
    magic = struct.unpack_from("<H", image, optional_header)[0]
    if magic != PE_MAGIC_PE32_PLUS:
        raise ValueError("Worker harus memakai format PE32+ (0x020B).")
    for index in range(section_count):
        header = section_table + index * 40
        raw_size, raw_offset = struct.unpack_from("<II", image, header + 16)
        if raw_size and (raw_offset < section_table_end or raw_offset > len(image) or raw_size > len(image) - raw_offset):
            raise ValueError("Data section worker PE tidak lengkap.")


def worker_bytes() -> bytes:
    crate = ROOT / "native" / "backend"
    target_dir = crate / "target"
    environment, rustflags_options = _cargo_build_environment(crate)
    subprocess.run(
        ["cargo", "build", "--locked", "--release", "--manifest-path", str(crate / "Cargo.toml"),
         "--target-dir", str(target_dir), "--target", TARGET, *rustflags_options],
        check=True,
        cwd=ROOT,
        env=environment,
    )
    binary = target_dir / TARGET / "release" / "sketchup_plugin_backend.exe"
    image = binary.read_bytes()
    if len(image) > MAX_WORKER_BYTES:
        raise ValueError(f"Worker Windows x64 tidak valid: {binary}")
    _validate_windows_x64_pe32_plus(image)
    return image


def payload() -> tuple[str, dict[str, bytes]]:
    source = (ROOT / "src").resolve(strict=True)
    plugin = source / PLUGIN_ID
    files = [source / LOADER]
    for path in sorted(plugin.rglob("*")):
        relative = path.relative_to(plugin)
        if (not relative.parts or relative.parts[0].casefold() != "bin") and path.is_file() and path.suffix.lower() in SOURCE_TYPES:
            files.append(path)
    members: dict[str, bytes] = {}
    for path in files:
        if path.resolve(strict=True) != path or not path.is_file():
            raise ValueError(f"Path berkas sumber tidak valid: {path}")
        data = path.read_bytes()
        if path.suffix.lower() in {".rb", ".html", ".css", ".js", ".json", ".svg"}:
            data = data.replace(b"\r\n", b"\n")
            if data.startswith(b"\xef\xbb\xbf") or not data.decode("utf-8").strip():
                raise ValueError(f"Sumber UTF-8 kosong atau memakai BOM: {path}")
        members[path.relative_to(source).as_posix()] = data
    members = validate_members(members, allowed_roots={PLUGIN_ID, LOADER})
    version = re.search(rb"^\s*VERSION\s*=\s*'(\d+\.\d+\.\d+)'", members[LOADER], re.MULTILINE)
    if not version or f"{PLUGIN_ID}/main.rb" not in members:
        raise ValueError("Loader VERSION atau file main.rb tidak ditemukan.")

    prefix = f"{PLUGIN_ID}/bin/{TARGET}"
    image = worker_bytes()
    members[f"{prefix}/{PLUGIN_ID}-backend.exe"] = image
    manifest = {"schema_version": 1, "target": TARGET, "sha256": hashlib.sha256(image).hexdigest()}
    members[f"{prefix}/manifest.json"] = (json.dumps(manifest, sort_keys=True) + "\n").encode()
    return version[1].decode(), members


def find_plugins(version: int | None) -> Path:
    appdata = os.environ.get("APPDATA")
    if not appdata:
        raise ValueError("Gunakan --target untuk menunjuk direktori Plugins.")
    versions = Path(appdata) / "SketchUp"
    candidates = []
    for item in versions.glob("SketchUp *"):
        year = item.name.removeprefix("SketchUp ")
        plugins = item / "SketchUp" / "Plugins"
        if year.isdecimal() and plugins.is_dir() and (version is None or int(year) == version):
            candidates.append((int(year), plugins))
    if not candidates:
        raise ValueError("Direktori Plugins SketchUp tidak ditemukan.")
    return max(candidates)[1]


def install(target: Path, members: dict[str, bytes]) -> Path:
    root = target.resolve(strict=True)
    if not root.is_dir():
        raise ValueError("Target Plugins harus berupa direktori.")
    members = validate_members(members, allowed_roots={LOADER, PLUGIN_ID})
    names = (LOADER, PLUGIN_ID)
    for name in names:
        destination = _contained_path(root, name)
        if destination.is_symlink() or (destination.exists() and destination.resolve(strict=True) != destination):
            raise ValueError(f"Path plugin terpasang tidak aman: {destination}")

    stage = root / INSTALL_STAGE_NAME
    if stage.exists() or stage.is_symlink():
        raise ValueError(f"Staging lama ditemukan: {stage}; pulihkan atau pindahkan folder ini sebelum memasang ulang.")
    stage.mkdir()
    if stage.resolve(strict=True).parent != root:
        raise ValueError("Direktori transaksional installer berada di luar target.")
    incoming = stage / "new"
    previous = stage / "old"
    saved, installed = [], []
    keep_recovery = False
    try:
        previous.mkdir()
        incoming.mkdir()
        for path, data in members.items():
            destination = _contained_path(incoming, path)
            destination.parent.mkdir(parents=True, exist_ok=True)
            destination.write_bytes(data)
        for name in names:
            current = root / name
            if current.exists():
                current.replace(previous / name)
                saved.append(name)
        for name in reversed(names):
            (incoming / name).replace(root / name)
            installed.append(name)
        for path, data in members.items():
            if _contained_path(root, path).read_bytes() != data:
                raise OSError(f"Verifikasi hasil pemasangan gagal: {path}")
    except BaseException:
        try:
            for name in reversed(installed):
                (root / name).replace(incoming / name)
            for name in reversed(saved):
                (previous / name).replace(root / name)
        except OSError as error:
            keep_recovery = True
            raise OSError(f"Rollback perlu pemulihan manual dari {stage}") from error
        raise
    finally:
        if not keep_recovery:
            shutil.rmtree(stage)
    return root
