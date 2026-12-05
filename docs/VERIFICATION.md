# Verifikasi v0.7.0 & Ekosistem

Tanggal pengujian: 4 Desember 2026, WIB. Seluruh rangkaian otomasi lintas 4 repositori (`scripts/dev_check.py`) dan audit langsung mode baca pada **SketchUp Desktop 27.0.277** (`scripts/live_audit.py --reload`) telah dijalankan dan lulus seluruhnya.

| Pemeriksaan | Hasil dan bukti aktual |
| --- | --- |
| MCP Python, Aset & Hub Ekosistem (`server/tests/test_server.py`, `server/tests/test_assets.py`, `tests/test_integration.py`) | **LULUS**: `14 passed, 132 subtests passed` (`uv run --project server --with pytest --with pytest-asyncio pytest -q ...`). |
| Uji Ruby seluruh 4 repo (`Ruby 3.2.11`) | **LULUS**: `Plugin-MCP-Sket` (`commands_test.rb`: 16/123, `main_autostart_test.rb`: 3/24, `registry_test.rb`: 3/19), `pulgin-namer` (`test_core.rb`: 12/135), `plugin-BOM` (`test_bom.rb`: 12/64, `test_integration.rb`: 3/53, `test_scanner.rb`: 6/21), `plugin-palleteGen` (`foundation_test.rb`: 29/482). |
| Sintaks JS, Scaffold & Smoke Panel Chromium (`158.0.4370.45`) | **LULUS**: `node --check` nol galat di semua panel JS, `verify_scaffold.ps1` (`AUDIT_AND_LF_VERIFIED_OK`), `panel_smoke.py` lulus pada `Plugin-MCP-Sket`, `pulgin-namer` (`PASS_SKET_NAMER_PANEL_SMOKE`), dan `plugin-palleteGen` (4 viewport terang/gelap). |
| Paket RBZ & Pemasangan Ekosistem (`scripts/install_ecosystem.py --version 2027`) | **LULUS**: `DEV_CHECK_PIPELINE_OK` dan `ECOSYSTEM_INSTALL_VERIFIED_OK` — `Plugin-MCP-Sket` (9 berkas, SHA-256 `ff855eb21fdec2a971ada82fe8b0c51226699400671a9f4cb0cbcc9b932d8fe3`), `pulgin-namer` (21 berkas), `plugin-BOM` (13 berkas), dan `plugin-palleteGen` (22 berkas) tersalin dan terverifikasi identik ke `%APPDATA%\SketchUp\SketchUp 2027\SketchUp\Plugins`. |
| Audit Langsung SketchUp Desktop 27.0.277 (`scripts/live_audit.py --reload`, model `produk-TA`) | **LULUS 8/8 (`failed: 0`)**: `bima_bom` v0.2.0 (8 berkas), `palette_craft_su` v1.0.0 (14 berkas), dan `pulgin_namer` v0.6.0 (12 berkas) berhasil hot-reload langsung di memori SketchUp; seluruh pengecekan baca (`list_ecosystem_plugins`, `list_groups`, `namer_inspect_object`, `namer_health_scan`, `bom_scan_model_summary`, `palette_craft_su_readonly`) lulus. |

## Panduan Ringkas untuk Agent & Pengembang

1. Untuk memverifikasi perubahan di seluruh ekosistem secara offline beserta sinkronisasi ke SketchUp 2027, jalankan:
   ```powershell
   python scripts/dev_check.py
   ```
2. Untuk memuat ulang pengaya yang baru diperbarui dan menguji langsung terhadap SketchUp yang sedang berjalan tanpa menyentuh geometri model pengguna (jembatan MCP kini menyala otomatis sebagai bawaan saat SketchUp dibuka), jalankan:
   ```powershell
   uv run --project .\server python scripts/live_audit.py --reload
   ```
3. Untuk menjalankan pengujian tulis menyeluruh lintas 4 pengaya pada tab kosong mandiri tanpa menyentuh file kerja yang sedang terbuka (setelah SketchUp dibuka ulang sekali pasca pembaruan jembatan MCP), jalankan:
   ```powershell
   uv run --project .\server python scripts/live_audit.py --sandbox-tab
   ```
4. Lihat kontrak teknis lengkap di [Kontrak Pengaya Ekosistem](ECOSYSTEM-PLUGIN-CONTRACT.md).

## Verifikasi Konsolidasi Monorepo (5 Desember 2026 — Uji Luar Aplikasi)

Tanggal pengujian: 5 Desember 2026, WIB. Pengujian dijalankan dari dalam `Plugin-MCP-Sket` setelah 5 direktori pengaya dan template lama dipindahkan ke arsip cadangan (sementara `plugin-JoinCreate` dan `StressTest-Plugin` masih di tempat semula karena terkunci proses lain), tanpa menyentuh pemasangan SketchUp Desktop 2027 yang sedang aktif.

| Pemeriksaan | Hasil dan bukti aktual |
| --- | --- |
| Inventarisasi Komponen (`python scripts/install_ecosystem.py --list`) | **LULUS**: Mendeteksi tepat 7 komponen (`hub`, `bom`, `cadops`, `joinery`, `namer`, `palette`, `stress-test`) di dalam `Plugin-MCP-Sket`. |
| Pipeline Offline Terpadu (`python scripts/dev_check.py --offline`) | **LULUS (`DEV_CHECK_PIPELINE_OK`, `ECOSYSTEM_INSTALL_VERIFIED_OK`)**: `pytest` (`17 passed, 132 subtests passed`), `Ruby` 17 berkas uji (`0 failures, 0 errors, 0 skips`), `Python unittest` pengaya (`bom` 1, `cadops` 2, `joinery` 1, `palette` 2), `Rust cargo test --locked` untuk `stress-test` (`3 passed, 0 failed`), `verify_scaffold.ps1` (`AUDIT_AND_LF_VERIFIED_OK`), `node --check` seluruh berkas JS, `Panel Smoke` Chromium `158.0.4370.45` (`hub`, `cadops`, `namer`, `palette`), pembuatan 7 paket `.rbz`, serta verifikasi pasang ke folder sementara. Catatan: `Joinery Browser Smoke` dilewati karena Node Playwright belum tersedia di host. |
| Audit Repositori Standar DEV-INFRA (`repository_audit.py` terhadap `.bima/audit.json`) | **LULUS**: `status: pass`, `355` berkas diperiksa, `119` tautan lokal diperiksa, `0` temuan. |
| Audit Langsung SketchUp Desktop | **TIDAK DIJALANKAN ULANG**: Sengaja dilewati agar profil SketchUp 2027 yang sedang aktif tidak disentuh selama konsolidasi. |
