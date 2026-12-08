# SketchUp MCP (v0.7.0)

**SketchUp MCP** adalah penghubung utama (*Hub*) untuk SketchUp Desktop 2023+ (Windows) yang memungkinkan asisten AI membaca, memotret, merapikan, hingga membantu memodelkan proyek SketchUp Anda secara langsung melalui jalur MCP `stdio`.

Pada rilis **v0.7.0**, tersedia **43 tool** yang mencakup **Hub Ekosistem Plug-and-Play** (`list_ecosystem_plugins`, `call_plugin_tool`, `reload_ecosystem_plugins`, tombol buka panel pengaya langsung dari tab **Model**, serta jalan pintas `namer_*` untuk **Sket Namer** dan `bom_*` untuk **BOM Workshop**), kapasitas jalur bridge 1 MB, alat pemodelan dan kamera, pratinjau gambar PNG, render fotorealistis tajam **2K/4K Blender Cycles GPU (`AgX`)**, ekspor/impor aset 3D, material tekstur PBR, serta antarmuka panel bergaya **kaca cair biru gradasi** yang bersih dan nyaman dipakai.

Selain Hub utama, repositori ini menghimpun **8 Pengaya Ekosistem** yang dapat dipasang satuan lewat berkas `.rbz` atau dipasang serentak dengan satu perintah.

---

## Unduh Plugin & Daftar Ekosistem (Rilis v0.7.0)

Anda dapat mengunduh paket siap pasang (`.rbz`) untuk masing-masing komponen melalui halaman **GitHub Releases v0.7.0** di bawah ini:

| Komponen | Versi | Folder | Unduh (`.rbz`) | Fungsi Utama |
| --- | --- | --- | --- | --- |
| **SketchUp MCP (Hub)** | `0.7.0` | `extension/` | [SketchUp-MCP-0.7.0.rbz](https://github.com/Luciansvon/Plugin-MCP-Sket/releases/download/v0.7.0/SketchUp-MCP-0.7.0.rbz) | Penghubung utama AI ke SketchUp (43 tool), pengelola pengaya ekosistem, pratinjau viewport, ekspor/impor 3D, dan render Blender Cycles GPU. |
| **BOM Workshop** | `0.2.1` | [`plugins/bom`](plugins/bom/README.md) | [BOM-Workshop-0.2.1.rbz](https://github.com/Luciansvon/Plugin-MCP-Sket/releases/download/v0.7.0/BOM-Workshop-0.2.1.rbz) | Membaca grup dan komponen kabinet menjadi daftar potong, kebutuhan finishing HPL, daftar belanja bahan, serta estimasi HPP dan harga jual (RAB). |
| **CadOps Studio** | `0.3.0` | [`plugins/cadops`](plugins/cadops/README.md) | [CadOps-Studio-0.3.0-windows-x64.rbz](https://github.com/Luciansvon/Plugin-MCP-Sket/releases/download/v0.7.0/CadOps-Studio-0.3.0-windows-x64.rbz) | Alat pemodelan CAD visual & presisi (`Bevel`, `Deform`, `Boolean`, pembersihan, pencerminan, dan kunci dimensi BOM) dengan pratinjau SVG dan viewport langsung. |
| **EcoDraft** | `0.3.2` | [`plugins/ecodraft`](plugins/ecodraft/README.md) | [ecodraft-0.3.2-windows-x64.rbz](https://github.com/Luciansvon/Plugin-MCP-Sket/releases/download/v0.7.0/ecodraft-0.3.2-windows-x64.rbz) | Papan gambar kerja 2D berstandar CAD pendamping SketchUp (pengganti LayOut) dengan skala ISO, proyeksi, dimensi otomatis, serta ekspor Vector PDF, DXF, SVG, dan PNG. |
| **Joinery Studio** | `0.2.1` | [`plugins/joinery`](plugins/joinery/README.md) | [Joinery-Studio-0.2.1.rbz](https://github.com/Luciansvon/Plugin-MCP-Sket/releases/download/v0.7.0/Joinery-Studio-0.2.1.rbz) | Pembuat sambungan kayu dan furnitur parametrik (seperti *Mortise & Tenon*) lengkap dengan pratinjau potongan 3D, toleransi celah, dan ekspor DXF. |
| **Sket Namer** | `0.6.0` | [`plugins/namer`](plugins/namer/README.md) | [pulgin_namer-0.6.0.rbz](https://github.com/Luciansvon/Plugin-MCP-Sket/releases/download/v0.7.0/pulgin_namer-0.6.0.rbz) | Penamaan grup dan komponen terstruktur, HUD dimensi langsung di viewport, kontrol visibilitas 3 tahap (*Solid*, *Ghost*, *Hidden*), heatmap ketebalan, dan pemeriksa kerapian model. |
| **plugin-palleteGen** | `1.0.0` | [`plugins/palette`](plugins/palette/README.md) | [plugin-palleteGen-1.0.0.rbz](https://github.com/Luciansvon/Plugin-MCP-Sket/releases/download/v0.7.0/plugin-palleteGen-1.0.0.rbz) | Pengatur palet warna 60–30–10, tekstur lokal, orientasi serat kayu otomatis, pratinjau pencahayaan ruang, dan ekspor kartu spesifikasi klien. |
| **Sket CNC** | `0.1.0` | [`plugins/sket-cnc`](plugins/sket-cnc/README.md) | [sket_cnc-0.1.0-windows-x64.rbz](https://github.com/Luciansvon/Plugin-MCP-Sket/releases/download/v0.7.0/sket_cnc-0.1.0-windows-x64.rbz) | Penyiapan papan, penataan lembaran (*nesting*), pustaka mata pisau, jalur potong 2,5D, ukir huruf V, potong dua sisi, ukiran 3D, serta ekspor DXF dan G-code (GRBL, Mach3, LinuxCNC). |
| **StressTest Plugin** | `0.6.0` | [`plugins/stress-test`](plugins/stress-test/README.md) | [luciansvon_stress_test-0.6.0-windows-x64.rbz](https://github.com/Luciansvon/Plugin-MCP-Sket/releases/download/v0.7.0/luciansvon_stress_test-0.6.0-windows-x64.rbz) | Simulasi analisis tegangan, lendutan, dan ilustrasi retak komponen akibat beban menggunakan mesin hitung Gmsh + CalculiX dengan pemutaran 3D dan ekspor video. |

---

## Cara Pasang & Menjalankan Panel

### Opsi 1: Pasang langsung lewat `.rbz` di SketchUp

1. Unduh file `.rbz` yang diinginkan dari tabel rilis di atas, atau bangun sendiri paket dari repo memakai Python 3.11+:

   ```powershell
   python scripts/build_rbz.py
   ```

   Hasil paket `.rbz` lokal akan tersimpan di folder `dist/`.

2. Di SketchUp Desktop, buka **Extension Manager → Install Extension**, lalu pilih berkas `SketchUp-MCP-0.7.0.rbz` (dan `.rbz` pengaya lain yang ingin Anda pakai).
3. Buka menu **Extensions → SketchUp MCP → Buka panel**. Anda bisa langsung mencoba tombol **Balok**, **Silinder**, atau mengetik perintah di kolom bawah lalu klik **Jalankan**.

### Opsi 2: Pasang seluruh ekosistem sekaligus (dari repo)

Jika Anda mengkloning repositori ini untuk pengembangan lokal, pasang Hub dan seluruh pengaya secara serentak ke SketchUp lokal dengan:

```powershell
python scripts/install_ecosystem.py --version 2027
```

Target produk adalah **SketchUp Desktop 2023+** di Windows (beberapa pengaya seperti StressTest Plugin memiliki syarat versi minimum tersendiri sesuai dokumen verifikasi). Lihat status uji dan syarat distribusi di [Verifikasi](docs/VERIFICATION.md).

---

## Kelola Ekosistem dari Satu Repo

Kode sumber Hub berada di `extension/` dan `server/`, sedangkan kedelapan pengaya berada di `plugins/`. Untuk membuat pengaya baru dengan backend Rust, gunakan [template Rust](templates/sketchup-rust-plugin/README.md). Lihat juga [Peta folder dan perintah](docs/Project_Folders_Structure_Blueprint.md).

```powershell
python scripts/install_ecosystem.py --list
python scripts/dev_check.py --offline
```

- Tambahkan `--plugin <nama-folder>` pada `install_ecosystem.py` bila hanya ingin menyinkronkan pengaya tertentu.
- Flag `--offline` pada `dev_check.py` memverifikasi build dan pemasangan ekosistem ke folder uji sementara tanpa mengganggu instalasi utama.

---

## Hubungkan Asisten AI (Host MCP)

1. Siapkan dependency server Python dari lockfile memakai `uv`:

   ```powershell
   uv sync --project .\server --locked
   ```

2. Daftarkan server ke host MCP `stdio` (contoh untuk Codex CLI dari root folder `Plugin-MCP-Sket`):

   ```powershell
   codex mcp add sketchup-mcp -- uv run --project (Resolve-Path .\server).Path --locked sketchup-mcp
   ```

   Host MCP lain dapat menjalankan perintah yang sama mulai dari `uv`, dengan path absolut menuju folder `server` pada pengaturannya.

3. Buka model di SketchUp lalu klik **MCP nonaktif** di panel untuk mengaktifkan koneksi MCP (atau buka menu **Extensions → SketchUp MCP → Aktifkan MCP**).
4. Saat asisten AI mulai bekerja, panggil `get_model_info` dan gunakan `model_id` yang dikembalikan. Jika ingin memastikan AI hanya menilai dan memotret model tanpa mengubah bentuknya, aktifkan tombol **Mode ubah → Hanya lihat** di kanan atas panel.

**Catatan penggunaan:**
- SketchUp harus tetap terbuka dengan status bridge aktif selama asisten AI bekerja.
- Hasil potret PNG viewport tersimpan di `%LOCALAPPDATA%\BimaSketchUpMCP\renders` (maksimal 20 berkas terbaru disimpan otomatis).
- Gunakan **Undo** di SketchUp atau tombol **Urungkan** di panel untuk membatalkan langkah terakhir. Klik **Contoh** di panel untuk melihat contoh format perintah.

---

## Dokumentasi & Catatan Proyek

- [Peta struktur folder dan perintah](docs/Project_Folders_Structure_Blueprint.md)
- [Template plugin dengan backend Rust](templates/sketchup-rust-plugin/README.md)
- [Scope, susunan folder, dan kontrak](ARCHITECTURE.md)
- [Desain panel dan kaca cair biru](DESIGN.md)
- [Riset arsitektur](docs/RESEARCH.md)
- [Hasil review Anti-Slop](docs/UI-REVIEW.md)
- [Standar UI seluruh pengaya](docs/UI-STANDARD.md)
- [Audit UI seluruh pengaya · 6 Desember 2026](docs/UI-AUDIT-2026-12-06.md)
- [Kontrak Pengaya Ekosistem Plug-and-Play](docs/ECOSYSTEM-PLUGIN-CONTRACT.md)
- [Verifikasi ekosistem](docs/VERIFICATION.md)
- [Handoff agent](HANDOFF.md)

---

## Lisensi

Proyek ini dilisensikan di bawah **MIT License** — lihat berkas [LICENSE](LICENSE) untuk teks lengkapnya (`Copyright (c) 2026 Luciansvon (Bima)`, dengan hak cipta kolaborasi untuk StressTest Plugin & CadOps Studio bersama Reskian).

> **Catatan komponen pihak ketiga opsional:** Pengaya seperti **StressTest Plugin** menggunakan paket biner eksternal opsional (**Gmsh** dan **CalculiX**) yang tetap tunduk pada lisensi **`GPL-2.0`** masing-masing.

---

## Kredit & Kontributor

- **Bima** ([@Luciansvon](https://github.com/Luciansvon)) — Penggagas ekosistem, pengembang Hub **SketchUp MCP** serta pengaya `BOM Workshop`, `EcoDraft`, `Joinery Studio`, `Sket Namer`, `plugin-palleteGen`, dan `Sket CNC`.
- **Bima** ([@Luciansvon](https://github.com/Luciansvon)) & **Reskian** ([@akmalyaafi2006-web](https://github.com/akmalyaafi2006-web)) — Kolaborator pengembang khusus untuk **StressTest Plugin** dan **CadOps Studio** (termasuk riset fitur pembanding Autodesk Inventor, pemilihan mesin hitung FEA, serta uji kompatibilitas SketchUp 2025).
