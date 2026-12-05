"""Build the platform worker and collect a reproducible SketchUp payload."""

import hashlib
import json
import os
import re
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PLUGIN_ID = "luciansvon_stress_test"
LOADER = f"{PLUGIN_ID}.rb"
TARGET = "x86_64-pc-windows-msvc"
SOURCE_TYPES = {".rb", ".html", ".css", ".js", ".json", ".png", ".svg", ".jpg", ".jpeg", ".webp", ".woff2"}


def worker_bytes() -> bytes:
    crate = ROOT / "native" / "backend"
    target_dir = crate / "target"
    subprocess.run(
        ["cargo", "build", "--locked", "--release", "--manifest-path", str(crate / "Cargo.toml"),
         "--target-dir", str(target_dir), "--target", TARGET],
        check=True,
    )
    binary = target_dir / TARGET / "release" / "sketchup_plugin_backend.exe"
    image = binary.read_bytes()
    if not image.startswith(b"MZ") or len(image) > 16 * 1024 * 1024:
        raise ValueError(f"Worker Windows x64 tidak valid: {binary}")
    return image


def payload() -> tuple[str, dict[str, bytes]]:
    source = (ROOT / "src").resolve(strict=True)
    plugin = source / PLUGIN_ID
    files = [source / LOADER]
    for path in sorted(plugin.rglob("*")):
        if "bin" not in path.relative_to(plugin).parts and path.is_file() and path.suffix in SOURCE_TYPES:
            files.append(path)
    members: dict[str, bytes] = {}
    for path in files:
        if path.resolve(strict=True) != path or not path.is_file():
            raise ValueError(f"Path berkas sumber tidak valid: {path}")
        data = path.read_bytes()
        if path.suffix in {".rb", ".html", ".css", ".js", ".json", ".svg"}:
            data = data.replace(b"\r\n", b"\n")
            if data.startswith(b"\xef\xbb\xbf") or not data.decode("utf-8").strip():
                raise ValueError(f"Sumber UTF-8 kosong atau memakai BOM: {path}")
        members[path.relative_to(source).as_posix()] = data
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
    names = (LOADER, PLUGIN_ID)
    for name in names:
        destination = root / name
        if destination.resolve() != destination:
            raise ValueError(f"Path plugin terpasang tidak aman: {destination}")

    stage = root / f".{PLUGIN_ID}-installing"
    stage.mkdir()
    if stage.resolve().parent != root:
        raise ValueError("Direktori transaksional installer berada di luar target.")
    incoming = stage / "new"
    previous = stage / "old"
    saved, installed = [], []
    keep_recovery = False
    try:
        previous.mkdir()
        for path, data in members.items():
            destination = incoming / path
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
            if (root / path).read_bytes() != data:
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
