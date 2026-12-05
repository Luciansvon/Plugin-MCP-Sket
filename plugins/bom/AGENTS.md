# AGENTS.md

Panduan kerja proyek `plugin-BOM` (**BOM Workshop**). Aturan infrastruktur bersama tetap berada di `B.I.M.A-DEV-INFRA`.

## Sebelum mengubah kode

1. Baca `README.md`, `docs/bom-contract.schema.json`, dan `docs/VERIFICATION.md`.
2. Pastikan `src/bima_furniture_bom.rb` memakai `VERSION` yang selaras dengan paket `.rbz` dan kontrak ekosistem MCP (`Plugin-MCP-Sket/docs/ECOSYSTEM-PLUGIN-CONTRACT.md`).

## Aturan proyek

- Semua operasi SketchUp Ruby API berjalan di main thread dan dibungkus dalam satu transaksi Undo (`start_operation`/`commit_operation`) bila dipanggil dari UI, atau `manage_operation: false` bila dipanggil lewat alat MCP Hub yang sudah membungkus Undo (`auto_undo: true`).
- Pertahankan kompatibilitas kontrak laporan `schema_version: 1` (`docs/bom-contract.schema.json`).
- Setiap perubahan non-sepele harus disertai pembaruan tes (`tests/test_scanner.rb`, `tests/test_bom.rb`, `tests/test_integration.rb`, `tests/test_installer.py`), build `.rbz` (`python scripts/build_rbz.py`), dan catatan verifikasi di `docs/VERIFICATION.md`.

## Perintah Uji, Sinkronisasi, dan Audit

Ikuti kontrak ekosistem bersama di `../../docs/ECOSYSTEM-PLUGIN-CONTRACT.md`:
- Uji Ruby: `ruby tests/test_scanner.rb`, `ruby tests/test_bom.rb`, dan `ruby tests/test_integration.rb`
- Cek sintaks JS panel: `node --check src/bima_furniture_bom/panel/app.js`
- Uji installer & kemasan Python: `python -m unittest discover -s tests -v`
- Kemas RBZ: `python scripts/build_rbz.py`
- Sinkronisasi ke SketchUp 2027, uji monorepo, dan hot-reload live aman (dari root repo `../..`):
  - `python scripts/dev_check.py --offline`
  - `python scripts/install_ecosystem.py --version 2027`
  - `uv run --project .\server python scripts/live_audit.py --reload` (mode baca tanpa mengubah model kerja pengguna).
