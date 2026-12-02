# SketchUp MCP

Extension untuk SketchUp Desktop 2023+ (Windows) yang menghubungkan asisten AI melalui MCP stdio dengan model SketchUp aktif. Versi **0.5.0** menghadirkan **32 tool** (pemodelan, kamera, pratinjau PNG, render fotorealistis **Blender Cycles GPU (`AgX`, mikro-bevel, multi-sudut fokus produk utama)** yang menayangkan pratinjau serta bilah progres langsung di dalam tab **Preview** panel, galeri perbandingan sudut, ekspor scene `.usdz`/`.obj`/`.fbx`/`.dae`, impor aset 3D `.skp`/`.glb`/`.dae`, material tekstur PBR, pencarian otomatis ke **Poly Haven**, **ambientCG**, **Poly Pizza**, **Sketchfab** OAuth 2.0, dan pustaka lokal) serta Panel kaca cair biru gradasi.

## Jalankan panel

1. Buat paket dengan Python 3.11+ dari folder repo.

   ```powershell
   python scripts/build_rbz.py
   ```

2. Di SketchUp Desktop, buka **Extension Manager → Install Extension** dan pilih paket `SketchUp-MCP-0.5.0.rbz` di folder **dist**.
3. Buka **Extensions → SketchUp MCP → Open Panel**. Pilih **Balok**, **Silinder**, atau tulis perintah di kolom bawah, lalu klik **Jalankan**.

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

3. Buka model dan klik **MCP nonaktif** di panel untuk menyalakan bridge (atau gunakan **Extensions → SketchUp MCP → Start Bridge**).
4. Panggil `get_model_info`, kemudian gunakan `model_id` yang dikembalikan. Saat Anda perlu mengunci model agar AI hanya bisa menilai dan memotret tanpa mengubah geometri, aktifkan tombol **Mode ubah → Hanya lihat** di kanan atas panel.

SketchUp harus terbuka dan bridge aktif selama agent bekerja. PNG viewport tersimpan di **%LOCALAPPDATA%\BimaSketchUpMCP\renders** (maksimal 20 berkas terbaru disimpan otomatis). Gunakan **Undo** SketchUp atau tombol **Batal** di panel untuk membatalkan langkah terakhir. Klik **Contoh** di panel untuk melihat seluruh format perintah cepat.

## Catatan project

- [Scope, susunan folder, dan kontrak](ARCHITECTURE.md)
- [Desain panel dan kaca cair biru](DESIGN.md)
- [Riset arsitektur](docs/RESEARCH.md)
- [Hasil review Anti-Slop](docs/UI-REVIEW.md)
- [Verifikasi](docs/VERIFICATION.md)
- [Handoff agent](HANDOFF.md)
