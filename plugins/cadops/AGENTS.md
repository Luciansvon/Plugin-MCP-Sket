# CadOps Studio (`plugin-CadOps`)

Panduan kerja proyek `plugin-CadOps`. Aturan infrastruktur bersama dan alur audit lintas proyek berada di `B.I.M.A-DEV-INFRA` dengan kebijakan repo di `.bima/audit.json`.

## Sebelum Mengubah Kode

1. Baca [README](README.md), [arsitektur](ARCHITECTURE.md), [master plan v2](docs/MASTER-PLAN.md), [roadmap](docs/ROADMAP.md), dan [bukti verifikasi](docs/VERIFICATION.md).
2. Pastikan `VERSION` di `src/cadops_studio.rb` selaras dengan nama paket `.rbz` pada `scripts/build_rbz.py` dan `docs/ROADMAP.md`.

## Aturan Proyek

- Simpan loader dan kode sumber ekstensi di `src/` (`src/cadops_studio.rb` dan `src/cadops_studio/`). Semua logika matematika/seleksi murni harus bisa diuji di luar SketchUp.
- Pertahankan sintaks Ruby 2.7+ / 3.2 / 3.4, UTF-8 tanpa BOM, akhiran baris LF (`\n`), dan ukuran setiap berkas terlacak di bawah 1 MB (`1048576` byte).
- Semua akses SketchUp Ruby API berjalan di main thread. Operasi tulis dari UI panel membungkus transaksi Undo (`manage_operation: true`), sedangkan alat tulis yang dipanggil via MCP Hub (`writes_model: true, auto_undo: true`) wajib memakai `manage_operation: false` agar Hub menjadi pemilik tunggal transaksi Undo.
- Jangan menulis langsung biner `.dll`/`.exe` berukuran besar ke repo; kode kernel Rust disimpan di `native/cadops_kernel/` (Tahap 2+) dan biner hasil kompilasi dirakit terpisah serta diabaikan di `.gitignore`.
- Gunakan deteksi kemampuan API SketchUp (`capabilities`) sebelum memanggil `Sketchup::EntitiesBuilder` (2022+), `Sketchup::Overlay` (2023+), atau `Sketchup::Procedure` (2027+).
- Jangan jalankan uji tulis (`--write-smoke`) pada sesi SketchUp yang sedang membuka model kerja pengguna.

## Perintah Uji & Sinkronisasi

- Uji Ruby inti: `ruby tests/test_core.rb`
- Uji Ruby ekstensi & bridge MCP: `ruby tests/test_extension.rb`
- Cek sintaks skrip uji native: `ruby -c tests/sketchup/phase1_smoke.rb`
- Cek sintaks JS panel: `node --check src/cadops_studio/ui/web/app.js`
- Uji installer & paket Python: `python -m unittest discover -s tests -v`
- Uji panel browser: `uv run --with playwright python tests/panel_smoke.py --browser "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"`
- Kemas `.rbz`: `python scripts/build_rbz.py`
- Sinkronisasi ke SketchUp Desktop: `python scripts/install_local.py --version 2027` (atau via `../../scripts/install_ecosystem.py --version 2027`)
