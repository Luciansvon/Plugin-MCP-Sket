#!/usr/bin/env python3
"""Run MCP and plugin tests, build RBZ packages, and verify installation."""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

from install_ecosystem import ROOT, discover_installers

Projects = list[tuple[str, Path]]


def run_cmd(label: str, cmd: list[str], cwd: Path = ROOT) -> None:
    print(f"\n=== [{label}] ===", flush=True)
    print("$", subprocess.list2cmdline(cmd), flush=True)
    result = subprocess.run(cmd, cwd=cwd, check=False)
    if result.returncode != 0:
        raise RuntimeError(f"Langkah gagal ({label}) dengan exit code {result.returncode}")


def check_js_syntax(projects: Projects) -> None:
    node = shutil.which("node")
    if not node:
        print("\n=== [SKIP: node --check] node tidak ditemukan di PATH ===")
        return
    for name, project in projects:
        source = "extension" if name == "hub" else "src"
        for folder in (project / source, project / "tests"):
            for path in sorted(folder.rglob("*")):
                if path.is_file() and path.suffix in {".js", ".cjs", ".mjs"}:
                    if "node_modules" in path.relative_to(folder).parts:
                        continue
                    run_cmd(f"JS syntax: {path.relative_to(ROOT)}", [node, "--check", str(path)])


def find_chromium_browser() -> Path | None:
    candidates = [
        Path(r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"),
        Path(r"C:\Program Files\Microsoft\Edge\Application\msedge.exe"),
        Path(r"C:\Program Files\Google\Chrome\Application\chrome.exe"),
    ]
    for candidate in candidates:
        if candidate.is_file():
            return candidate
    for name in ("msedge", "chrome", "chromium", "google-chrome"):
        found = shutil.which(name)
        if found:
            return Path(found)
    return None


def run_panel_smoke(uv: str, projects: Projects) -> None:
    probe = subprocess.run(
        [sys.executable, "-c", "import playwright"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=False,
    )
    python = [sys.executable] if probe.returncode == 0 else [uv, "run", "--with", "playwright", "python"]
    browser = find_chromium_browser()
    for name, project in projects:
        script = project / "tests" / "panel_smoke.py"
        if not script.is_file():
            continue
        flags: list[str] = []
        if name in {"hub", "bom", "cadops", "palette", "stress-test", "sket-cnc"}:
            if browser is None:
                print(f"\n=== [SKIP: {name} Panel Smoke] Chromium/Edge tidak ditemukan ===")
                continue
            flags = ["--browser", str(browser)]
        run_cmd(f"Panel Smoke: {name}", [*python, str(script), *flags], cwd=project)


def run_joinery_browser_smoke(project: Path) -> None:
    browser_tests = project / "tests" / "browser"
    test_files = sorted(browser_tests.glob("panel*-smoke.cjs"))
    if not test_files:
        return
    node = shutil.which("node")
    if node:
        probe = subprocess.run(
            [node, "-e", "require.resolve(process.env.JOINERY_PLAYWRIGHT || 'playwright')"],
            cwd=browser_tests,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )
        if probe.returncode == 0:
            for script in test_files:
                run_cmd(f"Joinery Browser: {script.name}", [node, str(script)], cwd=project)
            return
    print("\n=== [SKIP: Joinery Browser Smoke] Node Playwright tidak tersedia ===")


def run_plugin_tests(projects: Projects) -> None:
    ruby = os.environ.get("BIMA_TEST_RUBY") or shutil.which("ruby")
    if not ruby:
        print("\n=== [SKIP: Ruby unit tests] ruby tidak ditemukan di PATH ===")
    for name, project in projects:
        test_dir = project / "tests"
        if ruby:
            ruby_tests = set(test_dir.glob("test_*.rb")) | set(test_dir.glob("*_test.rb"))
            if name == "hub":
                ruby_tests.update((test_dir / "ruby").glob("*_test.rb"))
            for test_file in sorted(ruby_tests):
                run_cmd(f"Ruby test: {test_file.relative_to(ROOT)}", [ruby, str(test_file)], cwd=project)
        if name != "hub" and any(test_dir.glob("test_*.py")):
            run_cmd(
                f"Python tests: {name}",
                [sys.executable, "-m", "unittest", "discover", "-s", str(test_dir)],
                cwd=project,
            )


def run_cargo_tests(projects: Projects) -> None:
    for name, project in projects:
        native = project / "native"
        manifests = [*native.glob("Cargo.toml"), *native.glob("*/Cargo.toml")]
        for manifest in sorted(manifests):
            run_cmd(f"Rust tests: {name}", ["cargo", "test", "--locked", "--manifest-path", str(manifest)], cwd=project)


def sync_installation(version: int, target: Path | None = None) -> None:
    cmd = [sys.executable, str(ROOT / "scripts" / "install_ecosystem.py"), "--version", str(version)]
    if target is not None:
        run_cmd(f"Verify installation: {target}", [*cmd, "--target", str(target.resolve())])
    else:
        run_cmd(f"Sync Ecosystem -> SketchUp {version}", cmd)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", type=int, default=2027, help="Versi SketchUp target sync (bawaan: 2027)")
    parser.add_argument("--skip-build", action="store_true", help="Lewati build RBZ rilis dan instalasi")
    parser.add_argument("--live", action="store_true", help="Jalankan live_audit.py --reload")
    install_mode = parser.add_mutually_exclusive_group()
    install_mode.add_argument("--target", type=Path, help="Verifikasi instalasi ke folder yang sudah ada")
    install_mode.add_argument("--offline", action="store_true", help="Verifikasi instalasi ke folder sementara")
    args = parser.parse_args()
    if args.offline and args.live:
        parser.error("--offline tidak dapat dipakai bersama --live")

    projects = [(name, installer.parents[1]) for name, installer in discover_installers(ROOT)]
    if not projects:
        parser.error(f"Tidak ada installer ekosistem di {ROOT}")
    workspace = dict(projects)
    uv = shutil.which("uv") or "uv"

    try:
        if "namer" in workspace:
            namer = workspace["namer"]
            run_cmd(
                "Scaffold & LF Check (namer)",
                ["powershell", "-ExecutionPolicy", "Bypass", "-File", str(namer / "tests" / "verify_scaffold.ps1")],
                cwd=namer,
            )
        check_js_syntax(projects)
        run_panel_smoke(uv, projects)
        if "joinery" in workspace:
            run_joinery_browser_smoke(workspace["joinery"])
        run_cmd(
            "MCP Server & Integration Pytest Suite",
            [
                uv,
                "run",
                "--project",
                str(ROOT / "server"),
                "--locked",
                "--with",
                "pytest",
                "--with",
                "pytest-asyncio",
                "python",
                "-m",
                "pytest",
                "-q",
                str(ROOT / "server" / "tests"),
                str(ROOT / "tests" / "test_integration.py"),
                str(ROOT / "tests" / "test_ecosystem_layout.py"),
            ],
        )
        run_plugin_tests(projects)
        run_cargo_tests(projects)

        if not args.skip_build:
            for name, project in projects:
                run_cmd(f"Build RBZ: {name}", [sys.executable, str(project / "scripts" / "build_rbz.py")], cwd=project)
            if args.offline:
                with TemporaryDirectory(prefix="sketchup-mcp-install-test-") as target:
                    sync_installation(args.version, Path(target))
            else:
                sync_installation(args.version, args.target)

        if args.live:
            run_cmd(
                "Live SketchUp Audit",
                [uv, "run", "--project", str(ROOT / "server"), "python", str(ROOT / "scripts" / "live_audit.py"), "--reload"],
            )
    except (OSError, RuntimeError) as error:
        print(f"\n{error}", file=sys.stderr)
        return 1

    print("\nDEV_CHECK_PIPELINE_OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
