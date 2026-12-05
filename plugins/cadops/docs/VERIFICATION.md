# Bukti Verifikasi CadOps Studio (`plugin-CadOps` v0.3.0)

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
