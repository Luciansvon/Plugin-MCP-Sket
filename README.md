# SketchUp MCP

Extension untuk SketchUp Desktop 2023+ (Windows) yang menghubungkan asisten AI melalui MCP stdio dengan model SketchUp aktif. Versi **0.7.0** menghadirkan **43 tool** termasuk **Hub Ekosistem Plug-and-Play** (`list_ecosystem_plugins`, `call_plugin_tool`, `reload_ecosystem_plugins`, pembukaan panel ekosistem langsung dari tab Model, jalan pintas `namer_*` untuk **Sket Namer**, dan jalan pintas `bom_*` untuk **BOM Workshop**), kapasitas jalur bridge 1 MB, pemodelan, kamera, pratinjau PNG, render fotorealistis tajam **2K/4K Blender Cycles GPU (`AgX`)**, ekspor/impor aset 3D, material tekstur PBR, dan Panel kaca cair biru gradasi.

## Kelola ekosistem dari satu repo

Hub ada di `extension/` dan `server/`. Pengaya ada di `plugins/`. Buat plugin baru langsung di folder itu dengan [template Rust](templates/sketchup-rust-plugin/README.md). [Peta folder dan perintah](docs/Project_Folders_Structure_Blueprint.md)

```powershell
python scripts/install_ecosystem.py --list
python scripts/dev_check.py --offline
```

Untuk sinkronisasi pengaya tertentu, tambahkan `--plugin <nama-folder>` pada installer. `--offline` memverifikasi build dan pemasangan pada folder uji temporer.

## Jalankan panel

1. Buat paket dengan Python 3.11+ dari folder repo (atau pasang seluruh ekosistem sekaligus ke folder SketchUp lokal memakai `python scripts/install_ecosystem.py --version 2027`).

   ```powershell
   python scripts/build_rbz.py
   ```

2. Di SketchUp Desktop, buka **Extension Manager → Install Extension** dan pilih paket `SketchUp-MCP-0.7.0.rbz` di folder **dist**.
3. Buka **Extensions → SketchUp MCP → Buka panel**. Pilih **Balok**, **Silinder**, atau tulis perintah di kolom bawah, lalu klik **Jalankan**.

Target produk adalah SketchUp Desktop 2023+ di Windows. Lihat status uji dan syarat distribusi di [Verifikasi](docs/VERIFICATION.md).

## Hubungkan agent

1. Siapkan dependency dari lockfile dengan uv.

   ```powershell
   uv sync --project .\server --locked
   ```

2. Untuk host MCP stdio (seperti Codex CLI), daftar server dari root repo.

   ```powershell
   codex mcp add sketchup-mcp -- uv run --project (Resolve-Path .\server).Path --locked sketchup-mcp
   ```

   Host MCP lain bisa menjalankan perintah yang sama mulai dari `uv`. Gunakan path absolut ke folder `server` di konfigurasi host.

3. Buka model dan klik **MCP nonaktif** di panel untuk mengaktifkan MCP. Menu **Extensions → SketchUp MCP → Aktifkan MCP** membuka koneksi yang sama.
4. Panggil `get_model_info`, kemudian gunakan `model_id` yang dikembalikan. Saat Anda perlu mengunci model agar AI hanya bisa menilai dan memotret tanpa mengubah geometri, aktifkan tombol **Mode ubah → Hanya lihat** di kanan atas panel.

SketchUp harus terbuka dan bridge aktif selama agent bekerja. PNG viewport tersimpan di **%LOCALAPPDATA%\BimaSketchUpMCP\renders** (maksimal 20 berkas terbaru disimpan otomatis). Gunakan **Undo** SketchUp atau **Urungkan** di panel untuk mengembalikan langkah terakhir. Klik **Contoh** untuk melihat format perintah.

## Catatan project

- [Scope, susunan folder, dan kontrak](ARCHITECTURE.md)
- [Desain panel dan kaca cair biru](DESIGN.md)
- [Riset arsitektur](docs/RESEARCH.md)
- [Hasil review Anti-Slop](docs/UI-REVIEW.md)
- [Standar UI seluruh pengaya](docs/UI-STANDARD.md)
- [Audit UI seluruh pengaya · 6 Desember 2026](docs/UI-AUDIT-2026-12-06.md)
- [Kontrak Pengaya Ekosistem Plug-and-Play](docs/ECOSYSTEM-PLUGIN-CONTRACT.md)
- [Verifikasi](docs/VERIFICATION.md)
- [Handoff agent](HANDOFF.md)
