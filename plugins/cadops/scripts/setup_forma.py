"""Build, install, and verify wrong-nebula/forma sidecar binaries for CadOps Studio."""

from __future__ import annotations

import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
from tempfile import NamedTemporaryFile


UPSTREAM_URL = "https://github.com/wrong-nebula/forma.git"
DEFAULT_TARGET = "x86_64-pc-windows-msvc"
BINARY_LIMIT = 32 * 1024 * 1024
REQUIRED_BIN_FILES = (
    "forma.exe",
    "forma-mcp.exe",
    "LICENSE",
    "README-LICENSE.txt",
    "manifest.json",
)


def default_install_dir() -> Path:
    local_app_data = os.environ.get("LOCALAPPDATA")
    if local_app_data:
        return Path(local_app_data) / "Luciansvon" / "forma"
    return Path.home() / ".local" / "share" / "Luciansvon" / "forma"


def sha256_file(path: Path) -> str:
    digest = sha256()
    with path.open("rb") as handle:
        while chunk := handle.read(65536):
            digest.update(chunk)
    return digest.hexdigest()


def atomic_write_bytes(destination: Path, data: bytes) -> None:
    destination.parent.mkdir(parents=True, exist_ok=True)
    with NamedTemporaryFile(dir=destination.parent, prefix=f".{destination.name}.", delete=False) as handle:
        pending = Path(handle.name)
        handle.write(data)
    try:
        pending.replace(destination)
    finally:
        pending.unlink(missing_ok=True)


def check_installation(install_dir: Path) -> dict[str, object]:
    bin_dir = install_dir / "bin"
    if not bin_dir.is_dir():
        raise ValueError(f"Forma bin directory does not exist: {bin_dir}")

    for filename in REQUIRED_BIN_FILES:
        file_path = bin_dir / filename
        if not file_path.is_file():
            raise ValueError(f"Missing required Forma file: {file_path}")

    manifest_path = bin_dir / "manifest.json"
    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise ValueError(f"Invalid Forma manifest.json: {error}") from error

    binaries = manifest.get("binaries")
    if not isinstance(binaries, dict):
        raise ValueError("Manifest is missing 'binaries' map")

    actual_hashes: dict[str, str] = {}
    is_windows = platform.system().lower().startswith("win")
    for exe_name in ("forma.exe", "forma-mcp.exe"):
        exe_path = bin_dir / exe_name
        raw_head = exe_path.read_bytes()[:4]
        size = exe_path.stat().st_size
        if size == 0 or size > BINARY_LIMIT:
            raise ValueError(f"Invalid size for {exe_name}: {size} bytes")
        if is_windows and not raw_head.startswith(b"MZ"):
            raise ValueError(f"Expected PE/MZ Windows executable for {exe_name}")

        expected_entry = binaries.get(exe_name)
        expected_sha = expected_entry.get("sha256") if isinstance(expected_entry, dict) else None
        if not isinstance(expected_sha, str) or len(expected_sha) != 64:
            raise ValueError(f"Manifest missing valid sha256 for {exe_name}")

        actual_sha = sha256_file(exe_path)
        if actual_sha.lower() != expected_sha.lower():
            raise ValueError(
                f"SHA-256 mismatch for {exe_name}: expected {expected_sha}, got {actual_sha}"
            )
        actual_hashes[exe_name] = actual_sha

    forma_exe = bin_dir / "forma.exe"
    probe = subprocess.run(
        [str(forma_exe), "--version"],
        capture_output=True,
        text=True,
        timeout=10,
        check=False,
    )
    if probe.returncode != 0:
        detail = (probe.stderr or probe.stdout).strip()
        raise ValueError(f"forma.exe --version failed (exit {probe.returncode}): {detail}")

    return {
        "ok": True,
        "install_dir": str(install_dir),
        "bin_dir": str(bin_dir),
        "version": manifest.get("version") or probe.stdout.strip(),
        "cli_version_output": probe.stdout.strip(),
        "commit": manifest.get("commit"),
        "license": manifest.get("license", "GPL-3.0-or-later"),
        "binaries": actual_hashes,
    }


def ensure_source_repo(source_dir: Path | None, install_dir: Path) -> Path:
    if source_dir is not None:
        resolved = source_dir.resolve(strict=True)
        if not (resolved / "Cargo.toml").is_file():
            raise ValueError(f"Missing Cargo.toml in source directory: {resolved}")
        return resolved

    repo_dir = install_dir / "repo"
    if (repo_dir / "Cargo.toml").is_file():
        return repo_dir

    git = shutil.which("git")
    if not git:
        raise ValueError("git is required to clone wrong-nebula/forma when --source is omitted")
    repo_dir.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run([git, "clone", UPSTREAM_URL, str(repo_dir)], check=True)
    return repo_dir


def read_git_commit(repo_dir: Path) -> str:
    git = shutil.which("git")
    if not git or not (repo_dir / ".git").exists():
        return "unknown"
    probe = subprocess.run(
        [git, "-C", str(repo_dir), "rev-parse", "HEAD"],
        capture_output=True,
        text=True,
        check=False,
    )
    return probe.stdout.strip() if probe.returncode == 0 and probe.stdout.strip() else "unknown"


def build_and_install(
    source_dir: Path | None,
    install_dir: Path,
    target: str,
    target_dir: Path | None,
) -> dict[str, object]:
    cargo = shutil.which("cargo")
    if not cargo:
        raise ValueError("cargo (Rust toolchain) is required to build forma")

    repo_dir = ensure_source_repo(source_dir, install_dir)
    build_target_dir = (target_dir or (repo_dir / "target")).resolve()
    subprocess.run(
        [
            cargo,
            "build",
            "--locked",
            "--release",
            "--manifest-path",
            str(repo_dir / "Cargo.toml"),
            "--target-dir",
            str(build_target_dir),
            "--target",
            target,
            "-p",
            "forma-cli",
            "-p",
            "forma-mcp",
        ],
        check=True,
    )

    release_dir = build_target_dir / target / "release"
    forma_src = release_dir / "forma.exe"
    mcp_src = release_dir / "forma-mcp.exe"
    license_src = repo_dir / "LICENSE"
    for req in (forma_src, mcp_src, license_src):
        if not req.is_file():
            raise ValueError(f"Expected build artifact not found: {req}")

    bin_dir = install_dir / "bin"
    bin_dir.mkdir(parents=True, exist_ok=True)
    forma_bytes = forma_src.read_bytes()
    mcp_bytes = mcp_src.read_bytes()
    license_bytes = license_src.read_bytes()

    atomic_write_bytes(bin_dir / "forma.exe", forma_bytes)
    atomic_write_bytes(bin_dir / "forma-mcp.exe", mcp_bytes)
    atomic_write_bytes(bin_dir / "LICENSE", license_bytes)

    probe = subprocess.run(
        [str(bin_dir / "forma.exe"), "--version"],
        capture_output=True,
        text=True,
        timeout=10,
        check=True,
    )
    ver_line = probe.stdout.strip()
    version = ver_line.removeprefix("forma ").strip() or "unknown"
    commit = read_git_commit(repo_dir)

    readme_text = (
        "Forma Native Windows x64 Binaries (forma.exe, forma-mcp.exe)\n"
        f"Version: {ver_line}\n"
        f"Upstream Repository: {UPSTREAM_URL}\n"
        f"Commit: {commit}\n"
        "License: GNU General Public License v3.0 or later (GPL-3.0-or-later)\n\n"
        "See the accompanying LICENSE file in this directory for the full GPL-3.0 text.\n"
        "Corresponding source code is available in the upstream repository above "
        "(and locally at ..\\repo when cloned by setup_forma.py).\n\n"
        "Out-of-process Sidecar Notice:\n"
        "These binaries are invoked strictly out-of-process as standalone executables via "
        "CLI/JSON-RPC by B.I.M.A CadOps Studio so they remain an independent separate program under GPL-3.0.\n"
    )
    atomic_write_bytes(bin_dir / "README-LICENSE.txt", readme_text.encode("utf-8"))

    manifest = {
        "schema_version": 1,
        "name": "forma",
        "version": version,
        "target": target,
        "license": "GPL-3.0-or-later",
        "upstream": UPSTREAM_URL,
        "commit": commit,
        "binaries": {
            "forma.exe": {
                "sha256": sha256(forma_bytes).hexdigest(),
                "bytes": len(forma_bytes),
            },
            "forma-mcp.exe": {
                "sha256": sha256(mcp_bytes).hexdigest(),
                "bytes": len(mcp_bytes),
            },
        },
    }
    atomic_write_bytes(
        bin_dir / "manifest.json",
        (json.dumps(manifest, indent=2) + "\n").encode("utf-8"),
    )
    return check_installation(install_dir)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--check",
        action="store_true",
        help="Verify existing Forma sidecar binaries, license files, and manifest SHA-256 without building",
    )
    parser.add_argument(
        "--source",
        type=Path,
        help="Existing local clone directory of wrong-nebula/forma (clones upstream into <install-dir>/repo if omitted)",
    )
    parser.add_argument(
        "--install-dir",
        type=Path,
        default=default_install_dir(),
        help="Target installation directory outside the Git repository (default: %%LOCALAPPDATA%%\\Luciansvon\\forma)",
    )
    parser.add_argument(
        "--target",
        default=DEFAULT_TARGET,
        help=f"Rust target triple (default: {DEFAULT_TARGET})",
    )
    parser.add_argument(
        "--target-dir",
        type=Path,
        help="Explicit Cargo target directory to isolate build artifacts from global .cargo/config.toml",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="Print structured JSON result",
    )
    args = parser.parse_args()

    try:
        if args.check:
            result = check_installation(args.install_dir)
        else:
            result = build_and_install(args.source, args.install_dir, args.target, args.target_dir)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        if args.json:
            print(json.dumps({"ok": False, "error": str(error)}))
        else:
            print(f"FORMA_SETUP_ERROR: {error}", file=sys.stderr)
        sys.exit(1)

    if args.json:
        print(json.dumps(result, indent=2))
    else:
        print(
            f"FORMA_SETUP_OK version={result['version']} bin={result['bin_dir']} "
            f"forma_sha256={result['binaries']['forma.exe']}"
        )


if __name__ == "__main__":
    main()
