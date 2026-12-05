# AGENTS.md

## Scope

This file governs work in `pulgin-namer`. Application behavior and project decisions stay in this repository; shared workflows and global standards stay in B.I.M.A-DEV-INFRA.

## Before changing code

1. Read `README.md`, `ARCHITECTURE.md`, `docs/FEATURE-BLUEPRINT.md`, and `INCIDENTS.md`.
2. Identify the build, test, and packaging commands that the change affects.
3. Check whether the change alters a shared workflow contract or `.bima/audit.json`.

## Rules

- Run the project build and verification tests before claiming a change works.
- Keep the repository audit passing; do not weaken `.bima/audit.json` to hide a missing file.
- Enforce UTF-8 (no BOM) and LF line endings on all tracked text files.
- Do not commit secrets, client `.skp` models, or compiled `.rbz` artifacts.
- Publish a GitHub Release for every plugin update on `main`. Bump `PLUGIN_VERSION`, run the project checks, and push an annotated tag `v<PLUGIN_VERSION>` on the released commit. Describe changes and compatibility requirements in the tag message. Confirm the Release workflow published the matching `.rbz`.
- Record a project incident in `INCIDENTS.md` when a failure has a confirmed root cause; promote it only when the shared criteria apply.

## Evidence

Every non-trivial change leaves a test result, workflow run, artifact, benchmark, or log. A green claim without one is not evidence.

## Perintah Uji, Sinkronisasi, dan Audit

Ikuti kontrak ekosistem bersama di `../../docs/ECOSYSTEM-PLUGIN-CONTRACT.md`:
- Uji Ruby inti: `ruby -Isrc tests/test_core.rb`
- Cek sintaks JS panel: `node --check src/pulgin_namer/ui/eye_panel.js`
- Cek scaffold, UTF-8, LF, dan larangan karakter tertentu: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/verify_scaffold.ps1`
- Uji panel Chromium: `uv run --with playwright python tests/panel_smoke.py`
- Kemas RBZ: `python scripts/build_rbz.py`
- Sinkronisasi ke SketchUp 2027, uji monorepo, dan hot-reload live aman (dari root repo `../..`):
  - `python scripts/dev_check.py --offline` (pipeline offline lengkap + build RBZ + sync)
  - `python scripts/install_ecosystem.py --version 2027` (sinkronisasi saja)
  - `uv run --project .\server python scripts/live_audit.py --reload` (audit baca + hot-reload pada SketchUp aktif; jangan pakai `--write-smoke` saat model pengguna terbuka kecuali diminta).
