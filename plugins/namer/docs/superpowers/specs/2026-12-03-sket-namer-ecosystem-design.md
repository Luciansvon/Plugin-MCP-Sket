# Desain Gelombang 1: Sket Namer v0.4.0 + Hub Ekosistem Plug-and-Play SketchUp MCP v0.6.0

Tanggal: 2026-12-03
Status: Disetujui oleh pengguna (Pilihan 1 + Stopkontak Plug-and-Play)

## 1. Tujuan dan Batasan

- Menjadikan `sket-plugin-namer` (tampilan: **Sket Namer**) alat harian yang stabil di SketchUp Desktop 2027 untuk penamaan grup/komponen, meteran sorot kursor 3D, kendali tampilan 3 tahap (Utuh, Tembus Pandang, Tersembunyi), dan pemindaian kerapian model.
- Menghubungkan `sket-plugin-namer` dengan proyek saudara `Plugin-MCP-Sket` melalui hub registri bebas urutan muat agar penambahan pengaya SketchUp baru di masa depan langsung terdeteksi oleh server MCP tanpa mengubah kode inti `Plugin-MCP-Sket`.
- Batasan: penyimpanan awan dan render studio Cycles tetap berada di `Plugin-MCP-Sket`. Semua berkas teks sumber di repositori ini wajib UTF-8 tanpa BOM, berakhiran baris LF, dan bebas karakter em-dash.

## 2. Arsitektur Hub Ekosistem Plug-and-Play

1. **Antrean Global & Registri (`Luciansvon::SketchUpMcp::Registry`)**:
   - Pengaya mana pun mendaftarkan spesifikasinya ke `$BIMA_SKETCHUP_MCP_REGISTRY_QUEUE` lalu memanggil `Luciansvon::SketchUpMcp::Registry.flush_queue` jika sudah tersedia, sehingga urutan muat alfabetis SketchUp tidak pernah mematahkan koneksi.
   - Spesifikasi mencakup `id`, `name`, `version`, `description`, `on_model_changed`, dan daftar `tools` (`name`, `description`, `writes_model`, `auto_undo`, `parameters`, `handler`).
   - `Plugin-MCP-Sket` menegakkan validasi `model_id`, mode `read_only`, `editing_group`, pembungkusan Undo aman, log aktivitas panel MCP, serta menyiarkan `on_model_changed` ke seluruh pengaya terdaftar.
2. **Alat MCP Universal + Jalan Pintas Sket Namer**:
   - Universal: `list_ecosystem_plugins`, `call_plugin_tool`.
   - Jalan pintas bertipe kuat untuk Sket Namer: `namer_inspect_object`, `namer_rename`, `namer_set_visibility`, `namer_focus_object`, `namer_health_scan`.
3. **Otomasi Pemasangan Ekosistem**:
   - `scripts/install_local.py` di tiap proyek pengaya + `Plugin-MCP-Sket/scripts/install_ecosystem.py` menyinkronkan dan memverifikasi seluruh pengaya saudara ke SketchUp Desktop 2027 dalam satu perintah.

## 3. Rincian Gelombang 1 Sket Namer (v0.4.0)

- **Core (`src/pulgin_namer/core/`)**:
  - `inspector.rb`: ukuran nyata dunia (memperbaiki pemetaan X/Y/Z `Geom::BoundingBox` dan transformasi bersarang/miring), deteksi skala non-seragam, deteksi desimal janggal, pencarian target by `pid_path` atau `group_id`.
  - `namer.rb`: ganti nama aman (cek kunci, validasi, Undo aman), format urutan, format pola `[Kategori]_[PxLxT]_[Urut]`, pratinjau dan terapkan penamaan massal dalam 1 Undo.
  - `visibility_manager.rb`: hapus `find_entity_by_id`, 3 tahap nyata (`solid`, `ghost`, `hidden`), `unhide_all_deep` tanpa duplikasi definisi komponen kembar, isolasi multi-objek dengan memori keadaan, dan 4 slot setelan tampilan tanpa menggeser kamera.
  - `health_scanner.rb`: deteksi geometri lepas, bidang terbalik, objek tanpa nama, outlier jarak > 50 m, dan skala non-seragam.
  - `ecosystem_bridge.rb`: pendaftaran plug-and-play dengan 7 alat (`inspect_object`, `rename_sequence`, `batch_rename`, `set_visibility`, `unhide_all_deep`, `focus_object`, `health_scan`) serta refresh otomatis saat model berubah.
- **Viewport & Observer (`src/pulgin_namer/viewport/`, `main.rb`)**:
  - `EcosystemOverlay < Sketchup::Overlay`: menggambar kerangka tembus pandang (`ghost`) non-destruktif dan tembus klik, sorotan merah objek tanpa nama, dan kartu fokus kamera.
  - `HudTool`: kartu sorot kursor kontras tinggi, tombol `R` untuk ganti nama cepat di kursor, mode penamaan beruntun sekali klik, dan pembersihan status saat keluar.
  - `main.rb`: observer model/entitas dengan debounce agar papan kontrol selalu sinkron.
- **UI (`src/pulgin_namer/ui/`)**:
  - Bahasa Indonesia penuh, gaya kaca biru gradasi serasi dengan `Plugin-MCP-Sket`, 3 tab (**Objek & Mata**, **Penama**, **Kerapian**), jaga posisi guliran saat aksi dijalankan, pencarian ekspresi ukuran (`T > 200cm`), dan ganti nama langsung di baris.
