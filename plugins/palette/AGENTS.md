# plugin-palleteGen

1. Baca [README](README.md), [arsitektur](ARCHITECTURE.md), [roadmap](docs/ROADMAP.md), dan [bukti verifikasi](docs/VERIFICATION.md) sebelum melanjutkan sprint.
2. Pertahankan loader `src/palette_craft_su.rb` dan folder pasangannya di root RBZ. Gunakan sintaks Ruby 2.7 dan JavaScript yang berjalan di HtmlDialog SketchUp 2021.
3. Akses model melalui thread UI SketchUp. Jalankan mutasi dari UI dalam satu transaksi Undo. Untuk alat MCP yang kelak menulis model, pilih satu pemilik transaksi sesuai kontrak Hub.
4. Simpan kode dan bukti khusus plugin ini di sini. Jalankan audit repo melalui B.I.M.A-DEV-INFRA dengan kebijakan `.bima/audit.json`.
5. Perbarui bukti dengan hasil aktual. Catat versi SketchUp saat uji native dan pisahkan hasilnya dari uji stub atau Chromium.
6. Pertahankan UTF-8 tanpa BOM dan akhiran baris LF pada berkas teks terlacak. Untuk uji lengkap sebelum selesai:
   - `ruby tests/foundation_test.rb`
   - `python -m unittest discover -s tests -v`
   - `node --check src/palette_craft_su/ui/web/app.js`
   - `uv run --with playwright python tests/panel_smoke.py --browser "<path-ke-chromium-atau-msedge>"`
   - `python scripts/build_rbz.py`
7. Untuk sinkronisasi ke SketchUp 2027, pipeline monorepo, dan hot-reload live aman, jalankan dari root repo `../..` (lihat `../../docs/ECOSYSTEM-PLUGIN-CONTRACT.md`):
   - `python scripts/dev_check.py --offline`
   - `python scripts/install_ecosystem.py --version 2027`
   - `uv run --project .\server python scripts/live_audit.py --reload` (mode baca tanpa `--write-smoke` saat model pengguna sedang terbuka).
