# Arsitektur Plugin MCP SketchUp

## Scope v0.5

Targetnya SketchUp Desktop 2023+ di Windows (dukungan penuh impor `.glb` bawaan dan material PBR Metallic-Roughness tersedia mulai SketchUp 2025/2027). Asisten dapat membaca model dan pilihan layar aktif, membuat bentuk dasar maupun bentuk poligon bebas, mengubah posisi/rotasi/skala/nama/salinan grup, menghapus grup, mengatur material warna maupun material tekstur PBR, mencari serta mengimpor aset 3D dan tekstur PBR otomatis dari **Poly Haven**, **ambientCG**, **Poly Pizza**, **Sketchfab** (OAuth 2.0 resmi), dan pustaka lokal (`.skp`/`.glb`/`.dae`/`.3ds`/`.stl`/`.usdz`), mengatur kamera, mengekspor pratinjau viewport maupun mengekspor scene untuk render fotorealistis otomatis **Blender Cycles GPU** (`AgX`, mikro-bevel, kaca arsitektural, Depth of Field optik, multi-sudut fokus produk utama) sambil mengirim pratinjau bertahap dan galeri sudut langsung ke Panel **Preview**, membatalkan langkah terakhir, serta menjalankan perintah paket dalam satu operasi Undo.

| Tool | Aksi |
| --- | --- |
| `get_model_info` | Ambil judul, versi SketchUp, status edit grup, status kunci baca-saja, dan `model_id` untuk panggilan berikutnya. |
| `list_groups` | Baca grup tingkat teratas, ID, material, dan batas ukuran dalam mm. |
| `create_box`, `create_cylinder`, `create_polygon` | Buat balok, silinder, atau ekstrusi poligon 2D sepanjang sumbu Z sebagai grup solid tertutup. |
| `move_group`, `rotate_group`, `scale_group` | Geser, putar (sumbu X/Y/Z dalam derajat), atau ubah skala grup. |
| `duplicate_group`, `rename_group`, `delete_group` | Gandakan grup berderet (1–20 salinan), ganti nama, atau hapus grup yang tidak terkunci. |
| `create_material`, `create_textured_material`, `apply_material`, `list_materials` | Buat material warna `#RRGGBB` atau material tekstur/PBR dari gambar lokal, pasang ke grup, atau baca daftar material model. |
| `import_asset`, `export_model` | Impor berkas 3D lokal atau ekspor model aktif diam-diam (`.usdz`, `.obj`, `.fbx`, `.dae`) ke map lokal MCP. |
| `configure_asset_providers`, `connect_sketchfab` | Simpan kunci API Poly Pizza, konfigurasi & token OAuth 2.0 Sketchfab otomatis di `%LOCALAPPDATA%\BimaSketchUpMCP\credentials.json`, dan daftar folder aset lokal. |
| `search_3d_assets`, `import_3d_asset` | Cari model 3D lintas Poly Haven, Poly Pizza, Sketchfab, dan folder lokal, kemas `.gltf` menjadi `.glb`, lalu impor ke SketchUp. |
| `search_textures`, `apply_external_texture` | Cari dan unduh paket tekstur PBR CC0 dari Poly Haven atau ambientCG, buat material PBR skala milimeter, lalu pasang ke grup opsional. |
| `get_selection`, `select_group` | Baca grup yang sedang dipilih pengguna di layar SketchUp atau sorot grup tertentu. |
| `set_camera`, `render_view`, `push_render_preview` | Atur kamera, ekspor pratinjau cepat PNG, atau kirim progres serta gambar pratinjau langsung ke tab **Preview** di panel SketchUp. |
| `render_studio_cycles`, `render_studio_gallery` | Render foto fotorealistis fokus produk utama (1 sudut atau galeri multi-sudut: `hero`, `left`, `front`, `detail_chair`, `detail_desk`, `isometric`) memakai **Blender Cycles GPU (`AgX`)** sambil menayangkan progres dan pratinjau langsung di panel. |
| `undo`, `run_batch` | Batalkan aksi terakhir atau jalankan 1–25 perintah dalam satu langkah Undo (mendukung rujukan `$step_N`). |

## Struktur project

```text
Plugin-MCP-Sket/
├── extension/     Loader .rbz (v0.4.0), koneksi lokal, panel kaca cair biru, dan operasi SketchUp
├── server/        Server MCP Python (v0.4.0), pengolah aset 3D/PBR, pengemas .glb, dan renderer Cycles Blender
├── tests/         Uji Python MCP & aset, uji Ruby, integrasi bridge, dan smoke panel Chromium
├── scripts/       Pembuatan paket .rbz
├── docs/          Riset, review UI, dan bukti verifikasi
└── .bima/         Input audit B.I.M.A-DEV-INFRA
```

## Jalur perintah

```mermaid
flowchart LR
    A[Klien MCP lokal] -->|stdio| B[Server Python MCP]
    B -->|JSON via TCP 127.0.0.1| C[Extension Ruby]
    C -->|UI timer di main thread| D[Model dan viewport SketchUp]
    C -->|Push status & aktivitas| F[Panel HtmlDialog]
    D --> E[PNG preview di folder lokal]
```

Ruby API mengubah model aktif dari dalam SketchUp pada main thread. Benchmark dan pengujian bridge dapat berjalan di luar SketchUp. Uji geometri, Undo, dan gambar asli perlu aplikasi SketchUp. [API Ruby resmi](https://ruby.sketchup.com/), [TestUp](https://github.com/SketchUp/testup-2).

Server Python memakai SDK MCP resmi lewat stdio, sehingga host MCP menjalankan server sebagai proses lokal. Extension Ruby membuka bridge saat pengguna menekan **MCP nonaktif** di panel atau **Start Bridge** di menu, dan menutupnya lewat **MCP aktif** / **Stop Bridge**. [Spesifikasi transport MCP](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports), [SDK MCP Python](https://github.com/modelcontextprotocol/python-sdk).

## Kontrak tool

- Mulai dari `get_model_info`. Responsnya punya `model_id`, `title`, `sketchup_version`, `editing_group`, `units` (`mm`), dan `read_only`. `model_id` adalah ID sesi. Server memeriksanya pada setiap panggilan berikutnya agar pergantian dokumen tidak mengarahkan perubahan ke model yang salah.
- Mode **Hanya lihat** (`read_only = true`) di Panel menolak seluruh tool tulis model dengan kode `read_only_mode`, sementara pembacaan model, daftar grup/material, pilihan layar, kamera, dan ekspor pratinjau tetap diizinkan.
- Panjang 1–100.000 mm, koordinat atau delta antara −1.000.000 dan 1.000.000 mm per sumbu, poligon 3–64 titik berluas positif, segmen silinder 8–64, sudut putar −360 sampai 360 derajat, faktor skala 0,01–100, duplikasi 1–20 salinan per panggilan, batch 1–25 langkah, nama 1–80 karakter, opacity 0–1, dan resolusi PNG 128–2048 px per sisi. `list_groups` dan `list_materials` menerima limit 1–100 dan offset mulai 0. Kode warna memakai `#RRGGBB`.
- `render_view` menyegarkan viewport sebelum memotret, menyimpan maksimal 20 file PNG terbaru di subfolder `renders/`, dan melampirkan `ImageContent` (`image/png`) saat `include_image=true` (bawaan).

## Kontrak koneksi lokal v1

State default ada di `%LOCALAPPDATA%\BimaSketchUpMCP`. `BIMA_SKETCHUP_MCP_DIR` bisa menunjuk folder absolut khusus untuk pengujian. `bridge.json` berisi `version`, `port`, dan `token` dan dipakai oleh klien lokal. Hanya satu bridge aktif per folder state. PNG disimpan ke subfolder `renders/`, unduhan aset & tekstur disimpan ke subfolder `assets/`, dan kredensial/konfigurasi provider disimpan di `credentials.json` (tidak pernah di dalam repo).

TCP beralamat tetap `127.0.0.1` dengan port yang dipilih OS. Setiap koneksi menangani satu request dan satu response berupa JSON UTF-8 berakhiran newline, masing-masing maksimal 65.536 byte termasuk newline. Klien membatasi sambung awal maksimal 3 detik dan total batas waktu 30 detik. Bridge memberi toleransi selisih jam lokal 5 detik pada `expires_at_ms` dan menjaga deadline koneksi paralel yang sedang mengantre agar tidak putus saat perintah sebelumnya masih berjalan.
