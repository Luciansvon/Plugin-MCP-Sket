# Bukti Verifikasi CadOps Studio (`plugin-CadOps` v0.3.0)

## Ribbon ringkas dan Profile Preview pada viewport

CadOps dibuka dalam Ribbon terang. Pada uji browser, kontrol kelima tab muat di 760 dan 980 px. Tinggi konten saat normal 46 px dan bertambah sampai 75 px pada skenario pengaman yang diuji. Panel lengkap tetap tersedia lewat `Panel`.

Pada SketchUp `27.0.277`, 13 pemeriksaan UI lulus. `Profile Preview` tampil di kanan bawah viewport saat `Bevel` aktif di Ribbon. Uji mengganti Fillet 3 × 3 mm ke Chamfer 5 × 5 mm, berpindah ke Create dan Panel, lalu membuka dan menutup Ribbon. Semua 46 berkas pemasangan cocok dengan paket uji. Bukti ada di `.artifacts/cadops-ribbon-2026-12-07/desktop-062708-034566/` dari root monorepo. [SketchUp Overlay](https://ruby.sketchup.com/Sketchup/Overlay.html)

### Pratinjau Create, Deform, Boolean, dan Tools

Kartu kanan bawah Ribbon menampilkan diagram skematis dan parameter atau status target dari operasi aktif. Uji langsung di SketchUp `27.0.277` mencakup 17 operasi di empat tab, profil Bevel, dan hilangnya kartu saat beralih ke Panel. Di sesi uji, perubahan parameter tampak pada Shell 8 mm dengan bukaan depan, Twist X −25°, Slice Y 65%, dan Mirror Z. Semua 47 berkas CadOps yang terpasang cocok dengan paket yang diuji. Bukti UI dan log ada di `.artifacts/cadops-tool-previews-2026-12-07/desktop-064214-756610/`.

## Riwayat ukuran jendela Ribbon

Controller membuat jendela tersendiri untuk batas ukuran Ribbon 76–86 px. Uji Ruby memverifikasi pergantian Panel → Ribbon → Panel, batas maksimum, dan pemulihan tab, tema, serta parameter. Uji Chromium membuka pemilih 7 profil, cakupan komponen bersama, dan Fit Safe pada 760 × 86 serta 980 × 86. Dua proses SketchUp 2027 terpisah belum menghasilkan laporan RubyStartup. Bukti Ruby dan Chromium ada di `.artifacts/ui-fix-2026-12-06/cadops/` dari root monorepo.

## Teks opsi Ribbon di SketchUp 2027

Uji browser mereproduksi tiga label Create yang kosong. Pemilih sekarang membaca label katalog operasi serta nama profil Bevel. Uji langsung di SketchUp `27.0.277` merekam masalah pada paket sebelum perubahan dan meluluskan 13 pemeriksaan native di dua ukuran. Shell, Thicken, dan Loft tersedia, dan pemilihan Thicken serta Loft menampilkan kolom yang sesuai. CadOps dimuat ulang setelah semua 45 berkas pemasangan dicocokkan dengan RBZ yang diuji. Lihat `ribbon-options/desktop-115839-264938/` di folder bukti untuk `create-native.png`, `result.json`, dan `install.json`.

Dokumen ini mencatat bukti pengujian nyata untuk **rilis `0.3.0`** (Layout **Opsi C** `Ribbon ⇄ Panel` + Toolbar permanen atas + 5 fitur wajib Gelombang 1: `Close Hole`, `Slice`, `Shell`, `Thicken`, `Loft`).

## 1. Ringkasan Hasil Uji Otomatis (Offline & Browser)

| Pemeriksaan | Perintah | Hasil Aktual | Cakupan |
| --- | --- | --- | --- |
| **Unit Test Core Ruby** | `ruby tests/test_core.rb` | **PASS** (8 runs, 43 assertions, 0 failures, 0 errors) | `InstanceResolver`, `SemanticSelector`, `PreflightValidator`, `MetadataManager` (`EcoCAD_Meta`), `MeshSanitizer` (termasuk `make_unique` otomatis pada `Group` bersalinan), `TransactionGuard` (cleanup sandbox `100x`), `GeometryWriter`. |
| **Unit Test 4 Mesin CAD** | `ruby tests/test_engines.rb` | **PASS** (7 runs, 53 assertions, 0 failures, 0 errors) | `BevelProfiles` (7 profil simetris), matematika sudut 3-arah `BevelEngine`, `BooleanEngine` (`bounds_overlap?`, `point_in_triangles?`), matematika murni `SliceEngine`, `ShellEngine`, `ThickenEngine`, `LoftEngine`, `MeshSanitizer.trace_open_loops`, `DeformEngine`, `MirrorEngine`. |
| **Unit Test Ekstensi & Bridge** | `ruby tests/test_extension.rb` | **PASS** (3 runs, 63 assertions, 0 failures, 0 errors) | Pemuat `src/cadops_studio.rb` v0.3.0, registrasi **15 alat MCP**, callback `set_layout_mode` (`Ribbon 980x86` ⇄ `Panel 364x678`), `update_create`, `swap_boolean_targets`, dan `reload_panel`. |
| **Cek Sintaks JS Panel** | `node --check src/cadops_studio/ui/web/app.js` | **PASS** (exit code 0) | Validasi sintaks JavaScript UI dual-mode Ribbon & Panel. |
| **Uji Pengemas & Rollback Installer** | `python -m unittest discover -s tests -v` | **PASS** (2 tests OK) | Manifest seluruh `41` berkas `.rbz` (termasuk 11 ikon SVG toolbar) dan pemulihan atomik `install_local.py`. |
| **Kemas Paket `.rbz`** | `python scripts/build_rbz.py` | **PASS** (41 berkas terverifikasi) | Menghasilkan `dist/CadOps-Studio-0.3.0.rbz` dengan `SHA-256`: `01f7c15b0a1a7aaf8f87a0a0582d4a1cf481a9ca82d88557b495fd2107c0e5d2`. |
| **Uji Panel & Ribbon di Edge** | `uv run --with playwright python tests/panel_smoke.py --browser "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"` | **PASS** (`CADOPS_PANEL_SMOKE_OK`) | Uji Panel (`364x678` Dark & Light) + **Ribbon horizontal (`980x86` Dark)**, 5 tab (`Bevel`, `Create`, `Deform`, `Boolean`, `Tools`), cip A⇄B. Tangkapan layar: `panel-dark-364x678.png`, `panel-light-364x678.png`, `ribbon-dark-980x86.png`. |

## 2. Hasil Pemasangan & Uji Live End-to-End di SketchUp 2027 (`27.0.277`)

Seluruh operasi CAD nyata diuji langsung di **SketchUp Desktop `27.0.277`** melalui **MCP Bridge** (`tests/live_mcp_test.py`) menggunakan kotak uji sekali pakai yang dibersihkan kembali:

| Fitur / Tab | Hasil Aktual Live di SketchUp `27.0.277` |
| --- | --- |
| **Pasang & Hot-Reload** | `install_local.py --version 2027` (`41` file terverifikasi); `live_audit.py --reload` memuat ulang `cadops_studio` (`25` file, versi `0.3.0`, **`15` tools**) dengan `failed: 0 / 8`. |
| **Bevel (`Fillet` 3mm, 4 seg)** | **PASS** — `edges_beveled: 4`, `faces_created: 21`, `face_count_after: 22`, **`manifold: true`** (watertight solid), **`raw_stock_locked: true`**. |
| **Bevel 3-Arah (`Fillet` 2mm, 6 seg, `hard_edges`, `Soften` ON)** | **PASS** — `face_count: 366`, `edge_count: 588`, **`soft_edges: 588/588`**, **`smooth_edges: 564`**, **`hard_creases >= 30°: 0`**, **`dae_smooth_verts: 200`**, **`manifold: true`**. |
| **Bevel (`Cove` 7mm pada panel 14mm, 6 seg)** | **PASS** — auto-clamped aman (`Auto-clamped to 6.44 mm to prevent corner overlap.`), `soft_edges: 516`, `smooth_edges: 516`, **`manifold: true`**. |
| **Seluruh 7 Profil 3-Arah (`chamfer`, `ogee`, `step`, `double_step`, `bead`, 2mm)** | **PASS** — 100% **`manifold: true`**, `solid_ready: true`, `stray_edges: 0`, `open_boundary_edges: 0`, `reversed_face_seams: 0`. |
| **Bevel (`Chamfer` 2mm)** | **PASS** — `edges_beveled: 4`, `face_count_after: 10`. |
| **Deform (`Taper` 10°)** | **PASS** — `vertices_moved: 8`, `ok: true`. |
| **Deform (`Bend` 30°, 8 seg)** | **PASS** — auto-subdivide aktif, `face_count: 34`, `bounds_after_mm: [74.596, 60.0, 252.797]`. |
| **Deform (`Twist` 45°, 8 seg)** | **PASS** — auto-subdivide aktif, `face_count: 66`, `verts: 36`. |
| **Deform (`Shear` 15°)** | **PASS** — lebar X tergeser menjadi `133.59 mm`. |
| **Deform (`Stretch` +50mm Z)** | **PASS** — tinggi Z bertambah presisi dari `200.0 mm` menjadi `250.0 mm`. |
| **Boolean (`Subtract`)** | **PASS** — `method: solid_tools_sandbox`, `face_count_after: 10`, `manifold: true`, hapus cutter otomatis (`keep_cutter: false`). |
| **Boolean (`Union` & `Intersect`)** | **PASS** — `Union` menggabung menjadi `180.0 x 120.0 x 40.0 mm` (`manifold: true`); `Intersect` menghasilkan irisan presisi `60.0 x 80.0 x 30.0 mm` (`manifold: true`). |
| **Boolean (`Split` Solid Nyata)** | **PASS** — `method: solid_split`, membelah menjadi `2` grup solid independen (`main_manifold: true`, `piece_manifold: true`). |
| **Boolean (Objek Rotasi + Silinder)** | **PASS** — `CadOps_LiveTest_BoolRotA` (rotasi `30°`, tebal `18mm`) dilubangi silinder menjadi `22` face, `manifold: true`. |
| **Tools (`Mirror`, `Clean`, `Close Hole`, `Lock BOM`)** | **PASS** — `Mirror X (Copy)` (`created_id: 143900`); `Clean` & `Close Hole` mengembalikan `solid_ready: true`, `manifold: true`, `raw_stock_locked: true`. |
| **Gelombang 1 — `Slice` (X @ 40%)** | **PASS** — membelah boks `120mm` presisi menjadi `48.0 x 80.0 x 30.0 mm` dan `72.0 x 80.0 x 30.0 mm`, **keduanya `manifold: true`**. |
| **Gelombang 1 — `Shell` (`6mm` Box & `5mm` Silinder)** | **PASS** — boks berongga `11` face (`manifold: true`) dan silinder berongga `51` face (`manifold: true`). |
| **Gelombang 1 — `Thicken` (`+6mm`)** | **PASS** — tebal bertambah presisi menjadi `92.0 x 72.0 x 24.0 mm` (`manifold: true`). |
| **Gelombang 1 — `Loft` (3 penampang Kotak→Bulat→Kotak)** | **PASS** — `profiles_used: 3`, `face_count: 386`, tertutup rapat **`manifold: true`**. |
| **Panel Visual & Cleanup** | `open_plugin_panel('cadops_studio')` -> `opened: true`; pembersihan `CLEANUP_DONE (deleted=35, extra_cleaned=0)`. |

## 3. Akselerasi Kernel Rust Boolean (5 Desember 2026 — Uji Luar Aplikasi)

Pengujian dijalankan di luar SketchUp Desktop setelah menghubungkan mesin pekerja Rust (`native/cadops_kernel`, `cadops_kernel.exe` Windows x64) ke jalur cadangan Mesh CSG `BooleanEngine` (`src/cadops_studio/core/boolean_kernel.rb`):

| Pemeriksaan | Perintah | Hasil Aktual |
| --- | --- | --- |
| **Uji Unit Rust** | `cargo test --locked --manifest-path native/cadops_kernel/Cargo.toml` | **PASS** (3 passed, 0 failed, 0 ignored — kesetaraan BVH vs brute-force, uji kubus 4 label, dan penolakan input tidak valid). |
| **Uji Kesetaraan Ruby vs Rust** | `ruby tests/test_boolean_kernel.rb` | **PASS** (3 runs, 16 assertions, 0 failures, 0 errors — hasil sama persis pada kubus & silinder 1.000 segitiga, serta uji mundur otomatis ke Ruby saat biner rusak). |
| **Uji Kemasan & Installer** | `python -m unittest discover -s tests -v` | **PASS** (3 tests OK — verifikasi 44 berkas `.rbz` termasuk `cadops_studio-backend.exe` + `manifest.json`, rollback atomik, dan `BooleanKernel.available? == true` di folder pasang uji). |
| **Tolok Ukur 1.008 Segitiga/Objek** | `ruby tests/benchmark_boolean_kernel.rb` | Ruby `86,82 ms` vs Rust total `64,71 ms` (inti Rust `0,40 ms`) — **1,34x lebih cepat**, hasil klasifikasi 100% identik. |
| **Tolok Ukur 10.008 Segitiga/Objek** | `ruby tests/benchmark_boolean_kernel.rb` | Ruby `1.149,00 ms` vs Rust total `291,52 ms` (inti Rust `5,23 ms`) — **3,94x lebih cepat**, hasil klasifikasi 100% identik. |
| **Tolok Ukur 39.996 Segitiga/Objek** | `ruby tests/benchmark_boolean_kernel.rb` | Ruby `3.829,56 ms` vs Rust total `850,83 ms` (inti Rust `24,40 ms`) — **4,50x lebih cepat**, hasil klasifikasi 100% identik. |
| **Uji Langsung SketchUp Desktop** | — | **TIDAK DIJALANKAN ULANG**: Sengaja dilewati agar pemasangan SketchUp 2027 yang sedang aktif tidak disentuh. |

## 4. Integrasi Sidecar `wrong-nebula/forma` (Uji Luar Aplikasi)

Biner native Windows x64 `wrong-nebula/forma` (`v0.4.5`, commit `fe9e2886e33d8c5ec50b74b6c34364dbba582e89`, lisensi `GPL-3.0-or-later`) dipasang terpisah di `%LOCALAPPDATA%\Luciansvon\forma\bin\` dan dihubungkan secara *out-of-process* oleh `Bima::CadOps::Core::FormaBridge` (`18` alat MCP total).

| Pemeriksaan | Perintah | Hasil Aktual |
| --- | --- | --- |
| **Verifikasi Setup Sidecar** | `python scripts/setup_forma.py --check` | **PASS** (`FORMA_SETUP_OK`, memverifikasi `forma.exe` SHA-256 `ca8fc05b5a1e5b8da2871a30d24db75e054c75ceffdbf77f0a75c9856f561d7e`, `forma-mcp.exe` SHA-256 `0a854f3f6a4e53243c56b7ffdbc61d542cd334b8d354b61a0e3e1636717a1f1a`, `LICENSE`, `README-LICENSE.txt`, dan `manifest.json`). |
| **Uji Biner CLI & MCP Stdio Langsung** | `forma.exe spec`, `eval --strict --unit mm`, `lint --json`, `inspect --unit mm --json`, serta `forma-mcp.exe` (`initialize`, `tools/list`, `tools/call` `eval`/`inspect`/`export`) | **PASS** — `box(100, 50, 20) \| cut(cyl(10, 30))` menghasilkan `.glb`, `.stl`, `.png`, `.svg` valid (`WT=true`, `NM=0`, `clean=true`); `forma-mcp.exe` merespons 5 JSON-RPC stdio (`eval`, `inspect`, `export` termasuk blok gambar PNG). |
| **Unit & Integrasi FormaBridge** | `ruby tests/test_forma_bridge.rb` | **PASS** (5 runs, 91 assertions, 0 failures, 0 errors, 0 skips — resolusi env override, penolakan script kosong/timeout, round-trip STL biner/ASCII, integrasi `forma.exe` `eval`/`inspect`/`lint`/`render`, deteksi non-watertight, dan kontrak `EcosystemBridge` `forma_status`, `forma_inspect_selection`, `forma_generate_group`). |
| **Unit Test Ekstensi & Bridge** | `ruby tests/test_extension.rb` | **PASS** (3 runs, 65 assertions, 0 failures, 0 errors — memverifikasi **18 alat MCP** termasuk 3 alat Forma dan kontrak `writes_model` / `auto_undo`). |
| **Unit Test Python (Packaging + Setup)** | `python -m unittest discover -s tests -v` | **PASS** (5 tests OK — `test_installer.py` + `test_setup_forma.py`). |
| **Kemas Paket `.rbz`** | `python scripts/build_rbz.py` | **PASS** (45 berkas terverifikasi termasuk `core/forma_bridge.rb`, `cadops_studio-backend.exe`, dan `manifest.json`). |

## 5. Pembersihan Face Sekat Internal pada `Clean` (9 Desember 2026)

`MeshSanitizer.sanitize!` sebelumnya hanya membuang *stray edge* dan edge sebidang bermaterial sama. Face sekat internal (tepi yang dipakai ≥3 face) hanya dilaporkan di `inspect_mesh`, sehingga part hasil `boolean_subtract` / `mesh_csg_fallback` tetap `non-manifold` walau sudah di-`Clean` — impor gagal. Sekarang face yang **semua tepinya** dipakai ≥3 face dihapus lebih dulu, dilaporkan sebagai `removed_partition_faces`, lalu diagnostik dihitung ulang sebelum pembersihan sebidang.

| Pemeriksaan | Perintah | Hasil Aktual |
| --- | --- | --- |
| **Uji Unit Terpisah** | `ruby tests/test_mesh_partition_cleanup.rb` | **PASS** (2 runs, 12 assertions, 0 failures, 0 errors) — kotak bersekat 4 tepi internal menjadi 0 dan kulit solid tidak ikut terhapus. |
| **Regresi Ruby CadOps** | `ruby tests/test_core.rb`, `test_extension.rb`, `test_boolean_kernel.rb`, `test_refresh_debounce.rb` | **PASS** (9/6/3/2 runs, 0 failures). |
| **Uji Langsung SketchUp `27.0.277` (model `produk-TA`)** | `reload_ecosystem_plugins` + `cadops_studio.sanitize_mesh` per part via MCP Hub | **PASS** — 4 part `pengunci rangka dudukan` (2 nakas `4 → 0`, 2 kursi `12 → 0` internal partition edge) dan 4 part `pengunci rangka bawah` (`stray_edges: 1 → 0`, `coplanar_redundant_edges: 2 → 0`). |
| **Audit Solid Menyeluruh** | `cadops_studio.inspect_target` pada 39 part daun | **PASS** — 39/39 `manifold: true`, `solid_ready: true`, 0 stray / open boundary / internal partition / reversed seam. |

Catatan: hasil `sanitize_mesh` memuat kunci baru `removed_partition_faces`; alat MCP `sanitize_mesh` memakai `manage_operation: false` sehingga setiap pembersihan menjadi satu operasi Undo milik Hub. File yang diubah: `src/cadops_studio/core/mesh_sanitizer.rb` dan `tests/test_mesh_partition_cleanup.rb`.
