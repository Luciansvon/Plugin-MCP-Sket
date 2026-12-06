#!/usr/bin/env python3
"""Check or install official portable Gmsh and CalculiX binaries for StressTest."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import urllib.request
import zipfile
from pathlib import Path

GMSH_VERSION = "4.15.2"
GMSH_URL = f"https://gmsh.info/bin/Windows/gmsh-{GMSH_VERSION}-Windows64.zip"
GMSH_ZIP_SHA256 = "a8208b56aedee3434907a893e303422acacd9003140766e09f2abbc664ba7157"

CCX_VERSION = "2.24"
CCX_URL = "https://www.dhondt.de/calculix_2.24_4win.zip"
CCX_ZIP_SHA256 = "8c22c627a2e134b988121a9028a4b0c20fa9aa834448c94040c5cefadee49905"


def default_solver_dir() -> Path:
    override = os.environ.get("BIMA_STRESSTEST_SOLVER_DIR", "").strip()
    if override:
        return Path(override)
    local = os.environ.get("LOCALAPPDATA") or str(Path.home() / "AppData" / "Local")
    return Path(local) / "Luciansvon" / "StressTest" / "solver"


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 256), b""):
            digest.update(chunk)
    return digest.hexdigest()


def download_verified(url: str, dest: Path, expected_sha256: str) -> None:
    if dest.is_file() and sha256_file(dest) == expected_sha256:
        return
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(".part")
    req = urllib.request.Request(url, headers={"User-Agent": "StressTest-Solver-Setup/1.0"})
    with urllib.request.urlopen(req, timeout=180) as resp, tmp.open("wb") as out:
        shutil.copyfileobj(resp, out, length=1024 * 256)
    actual = sha256_file(tmp)
    if actual != expected_sha256:
        tmp.unlink(missing_ok=True)
        raise ValueError(f"SHA-256 mismatch for {dest.name}: {actual} != {expected_sha256}")
    tmp.replace(dest)


def install_solvers(solver_dir: Path, from_dir: Path | None = None) -> dict:
    solver_dir.mkdir(parents=True, exist_ok=True)
    dl_dir = from_dir if from_dir else (solver_dir / "_downloads")

    gmsh_zip = dl_dir / f"gmsh-{GMSH_VERSION}-Windows64.zip"
    ccx_zip = dl_dir / f"calculix_{CCX_VERSION}_4win.zip"

    if from_dir is None:
        download_verified(GMSH_URL, gmsh_zip, GMSH_ZIP_SHA256)
        download_verified(CCX_URL, ccx_zip, CCX_ZIP_SHA256)
    else:
        for zp, expected in ((gmsh_zip, GMSH_ZIP_SHA256), (ccx_zip, CCX_ZIP_SHA256)):
            if not zp.is_file():
                raise FileNotFoundError(f"Arsip solver tidak ditemukan: {zp}")
            actual = sha256_file(zp)
            if actual != expected:
                raise ValueError(f"Checksum {zp.name} tidak cocok: {actual} != {expected}")

    with zipfile.ZipFile(gmsh_zip) as zf:
        for suffix, out_name in (
            ("/gmsh.exe", "gmsh.exe"),
            ("/LICENSE.txt", "GMSH-LICENSE.txt"),
            ("/CREDITS.txt", "GMSH-CREDITS.txt"),
        ):
            member = next((n for n in zf.namelist() if n.endswith(suffix)), None)
            if member is None:
                raise ValueError(f"Anggota {suffix} tidak ditemukan di arsip Gmsh.")
            (solver_dir / out_name).write_bytes(zf.read(member))

    with zipfile.ZipFile(ccx_zip) as zf:
        for suffix, out_name in (
            ("/ccx_i4_static.exe", "ccx.exe"),
            ("/README_Install", "CALCULIX-README_Install.txt"),
        ):
            member = next((n for n in zf.namelist() if n.endswith(suffix)), None)
            if member is None:
                raise ValueError(f"Anggota {suffix} tidak ditemukan di arsip CalculiX.")
            (solver_dir / out_name).write_bytes(zf.read(member))

    manifest = {
        "schema_version": 1,
        "gmsh": {
            "version": GMSH_VERSION,
            "exe": "gmsh.exe",
            "sha256": sha256_file(solver_dir / "gmsh.exe"),
            "source_zip_sha256": GMSH_ZIP_SHA256,
        },
        "calculix": {
            "version": CCX_VERSION,
            "exe": "ccx.exe",
            "original_name": "ccx_i4_static.exe",
            "sha256": sha256_file(solver_dir / "ccx.exe"),
            "source_zip_sha256": CCX_ZIP_SHA256,
        },
    }
    (solver_dir / "manifest.json").write_text(
        json.dumps(manifest, indent=2) + "\n", encoding="utf-8"
    )
    return check_solvers(solver_dir)


def check_solvers(solver_dir: Path) -> dict:
    gmsh_exe = solver_dir / "gmsh.exe"
    ccx_exe = solver_dir / "ccx.exe"
    manifest_file = solver_dir / "manifest.json"
    manifest = None
    if manifest_file.is_file():
        try:
            manifest = json.loads(manifest_file.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            manifest = None

    gmsh_ok = gmsh_exe.is_file() and gmsh_exe.read_bytes()[:2] == b"MZ"
    ccx_ok = ccx_exe.is_file() and ccx_exe.read_bytes()[:2] == b"MZ"
    if manifest:
        gmsh_ok = gmsh_ok and sha256_file(gmsh_exe) == manifest.get("gmsh", {}).get("sha256")
        ccx_ok = ccx_ok and sha256_file(ccx_exe) == manifest.get("calculix", {}).get("sha256")

    return {
        "available": gmsh_ok and ccx_ok,
        "solver_dir": str(solver_dir),
        "gmsh": {"available": gmsh_ok, "version": GMSH_VERSION if gmsh_ok else None, "path": str(gmsh_exe)},
        "calculix": {"available": ccx_ok, "version": CCX_VERSION if ccx_ok else None, "path": str(ccx_exe)},
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Periksa ketersediaan solver tanpa mengunduh")
    parser.add_argument("--dir", type=Path, help="Direktori tujuan pemasangan solver")
    parser.add_argument("--from-dir", type=Path, help="Pasang dari arsip ZIP lokal di direktori ini")
    parser.add_argument("--json", action="store_true", help="Keluarkan status dalam JSON")
    args = parser.parse_args()

    target = args.dir or default_solver_dir()
    try:
        status = check_solvers(target) if args.check else install_solvers(target, from_dir=args.from_dir)
    except Exception as exc:
        if args.json:
            print(json.dumps({"available": False, "error": str(exc)}, ensure_ascii=False))
        else:
            print(f"ERROR: {exc}")
        return 1

    if args.json:
        print(json.dumps(status, ensure_ascii=False))
    else:
        state = "STRESSTEST_SOLVER_OK" if status["available"] else "STRESSTEST_SOLVER_MISSING"
        print(f"{state} dir={status['solver_dir']}")
    return 0 if status["available"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
