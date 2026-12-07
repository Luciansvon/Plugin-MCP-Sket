# Verifikasi EcoDraft 0.3.2

Uji 7 Desember 2026 memakai SketchUp Desktop 27.0.277 dan RBZ Windows x64. MCP membuat tab uji berisi panel 600 × 350 × 18 mm, menyiapkan satu lembar A3 pada 1:5, lalu membuka EcoDraft. Regresi akhir juga menjalankan input di HtmlDialog SketchUp dengan CEF 149. Tab uji ditutup lewat MCP dan model kerja kembali aktif.

| Uji | Hasil | Bukti di `.artifacts/ecodraft-drafting-live` |
| --- | --- | --- |
| Reproduksi 0.3.1 | Klik Trim meninggalkan garis utuh pada tahap seleksi. Ukur menampilkan hasil di status bawah setelah titik kedua. Klik Teks menghasilkan pesan untuk mengisi Catatan dan tidak memfokuskan input teks. | `baseline-interaction/drafting-toolbar.json` |
| Trim dan Extend | Di SketchUp, klik ruas tengah membuang bagian di antara batas X70 dan X125. Ruas yang tersisa membentang X35–70 dan X125–160. Uji paket juga memotong polyline tertutup, menampilkan pratinjau, dan memakai Lanjut untuk Extend. | `native-drafting.json`, `release-interaction.log` |
| Ukur, dimensi, dan teks | HtmlDialog asli menampilkan 600,0 mm sebelum dan sesudah klik kedua pada tampak 1:5. Dimensi mencatat 600,0. Klik Teks membuka input dan menaruh `Panel uji 600`. Kedua label terbaca di PDF dari dokumen uji. | `native-drafting.json`, `native-drafting.pdf`, `release-evidence.json` |
| Katalog dan ekspor | 84 pemeriksaan perintah, OSNAP, dan regresi lolos. Ke-52 entri katalog diuji dari paket di Edge. PDF isometri memuat 600,0 dan R20,0 dengan panah radius pada kurva. | `tool-audit-after.log`, `release-panel.log`, `artifacts.log` |
| Instalasi dan ekosistem | 25 berkas instalasi cocok byte per byte dengan RBZ. `DEV_CHECK_PIPELINE_OK` tercatat. Uji browser Joinery dilewati karena Node Playwright belum tersedia. | `install.log`, `mcp-after.log`, `mcp-restored.log`, `shared-check.log` |

# Verifikasi EcoDraft 0.3.1

Uji 6 Desember 2026 memakai REA SketchUp LayOut 2027 dan AutoCAD 2026, paket Windows x64 `dist/ecodraft-0.3.1-windows-x64.rbz` (25 berkas, SHA-256 `9f5183661f617ab556f9681f4ae17bcf639574674a687f3acaebcbf512d12f12`), dan SketchUp Desktop `27.0.277`. Bukti disimpan di `.artifacts/ecodraft-v031` pada root monorepo.

## Perbaikan & verifikasi 0.3.1

| Fokus perbaikan | Hasil aktual yang diverifikasi | Bukti |
| --- | --- | --- |
| Label judul & batang skala viewport | Label otomatis (`Kanan 1:15` + `200 mm`) dimatikan secara bawaan (`show_label: false`) pada kanvas, PDF, PNG, SVG, dan DXF. Tombol **Tambah label & skala** di panel Viewport menambahkan keduanya sebagai objek 2D yang bisa dipilih, digeser, dan dihapus (`Delete`). | `cargo test --locked` (14/14), `commands_test.cjs`, `panel_smoke.py` (`ECODRAFT_V031_FIXES_OK`), `artifacts/panel-meja.png` |
| Klik kanan bebas menu browser web | Event `contextmenu` bawaan browser web (*Back, Print, View page source, DevTools, Inspect Element*) ditahan di seluruh jendela luar kanvas; input teks memakai menu salin/tempel/bersihkan EcoDraft sendiri. | `panel_smoke.py` (`ECODRAFT_V031_FIXES_OK`) |
| Ikon & Toolbar SketchUp | Ikon `ecodraft.svg`, `ecodraft-16.png`, dan `ecodraft-24.png` didaftarkan pada `UI::Command` dan `UI::Toolbar` di `main.rb`. | `build_rbz.py` (25 anggota), `install.log`, `live_audit.py --reload` (`EcoDraft 0.3.1`) |
| Garis lengkung tampak pinggir & siluet | Kurva gepeng tampak pinggir diubah menjadi `Shape::Line` utuh (dan fallback poligon di `canvas.js`); `hlr.rs` mencegah segitiga depan di tepi batas memakan garis tepi luar; `scene3d.rs` membangkitkan garis siluet/lipatan lengkungan halus 3D. | `cargo test --locked` (`silhouette_boundary_edge_is_not_occluded_by_adjacent_front_triangle` & `curved_tiered_furniture_vector_shaded_hybrid_and_optional_labels`) |
| Render `Shaded` & `Hybrid` (Layar, PNG, PDF) | Penghalang `profile === "mono"` dihapus dari `canvas.js`, `export.rs`, dan `export_pdf.rs`; rasterizer `raster.rs` ditingkatkan ke `1440 px` + penskalaan garis 2×2 tajam dan menerima segmen kurva + siluet untuk `Shaded`; ekspor PNG mem-premultiply alpha + dukung `crop_circle`/`break_mm`; ekspor PDF merender span Z-buffer bersih tanpa tumpang-tindih. | `cargo test --locked` (14/14), `artifact_smoke.py` (`ECODRAFT_RENDER_OK`), `panel_smoke.py` (`v031-shaded-raster-mono.png`) |
| Palet alat 1 kolom flyout | 13 tombol penuh vertikal gaya AutoCAD/Photoshop (`54 px`) dengan klik kanan / tahan klik membuka grup alat sejenis (mencakup seluruh 52 perintah) tanpa teks terpotong atau gulir horizontal di `1220×790` dan `670×480`. | `v031-flyout-1220x790.png`, `v031-compact-670x480.png`, `panel_smoke.py` (`ECODRAFT_V031_FIXES_OK`) |

## Ringkasan uji ekosistem 0.3.1

- `cargo test --locked --manifest-path plugins/ecodraft/native/backend/Cargo.toml`: **14 passed, 0 failed**.
- `ruby plugins/ecodraft/tests/test_store.rb`: **6 runs, 26 assertions, 0 failures**.
- `node plugins/ecodraft/tests/commands_test.cjs` & `tool_audit.cjs`: **84/84 pass** + uji alias, template, BOM, dan label opsional.
- `artifact_smoke.py`, `panel_smoke.py`, `panel_interaction.py --require-kernel`, dan `panel_performance.py --cpu --mixed-colors` (`errors: []`, `line_preview` p95 `7,0 ms`): seluruhnya lulus.
- `python scripts/dev_check.py --offline --skip-build`: `DEV_CHECK_PIPELINE_OK` (termasuk `stress-test` 8/8 unit & 22/22 solver).
- `install_ecosystem.py --plugin ecodraft --version 2027` (`25 files`, `ECOSYSTEM_INSTALL_VERIFIED_OK`) dan `live_audit.py --reload` (`EcoDraft 0.3.1`, `7` tool Hub, `0` gagal dari `8` pemeriksaan pada model `produkk-TA`).

# Verifikasi EcoDraft 0.3.0

Uji 6 Desember 2026 memakai REA `7.0.0` (SketchUp LayOut 2027 dan AutoCAD 2026), paket Windows x64 `dist/ecodraft-0.3.0-windows-x64.rbz` (22 berkas, SHA-256 `ad33e50fec1e72b2b62fe0fbe0a60de30bff2571d5c9236704092ff194a31cc1`), dan SketchUp Desktop `27.0.277`. Bukti disimpan di `.artifacts/ecodraft-v030` pada root monorepo.

## Delapan perbaikan 0.3.0

| Perbaikan | Hasil aktual yang diverifikasi | Bukti |
| --- | --- | --- |
| Render `Vektor` / `Shaded` / `Hybrid` | Rasterizer Z-buffer 2× supersampling (`raster.rs`) + pencahayaan 3D terarah (`scene3d.rs`) menghilangkan tumpang-tindih poligon pada mode `Shaded`/`Hybrid` serta mempertahankan warna asli di ekspor PNG dan kanvas. | `cargo test --locked` (12/12), `artifact_smoke.py` (`ECODRAFT_RENDER_OK`), `panel/render-shaded.png`, `panel/render-hybrid.png` |
| Drag-select (`Window` / `Crossing`) | Kotak seleksi kiri→kanan dan kanan→kiri kini mencakup viewport dan tabel BOM, serta mencegah seleksi teks browser (`user-select: none` & `preventDefault`) agar klik-seret cepat tidak putus. | `panel_interaction.py` (`ECODRAFT_EDIT_OK`), `panel_smoke.py` (`ECODRAFT_V030_FIXES_OK`) |
| Shortcut keyboard & alias AutoCAD | Mendukung `Delete`/`Backspace` (objek 2D, dimensi, viewport, BOM), `Ctrl+A/C/V/D/Z/Y/S`, `Space`, geser panah `±1 mm` / `Shift+Panah ±10 mm`, serta alias AutoCAD `E`, `CP`, `TB`, `MV`. | `commands_test.cjs`, `panel_smoke.py` (`ECODRAFT_V030_FIXES_OK`) |
| Skala & `1:5` saat terkunci | Dropdown `#scale-preset` tersinkron dengan kolom `#scale`, dan mengubah skala atau `Pas ke bingkai` tidak lagi diblokir oleh `Kunci saat ubah bingkai` (kunci hanya menjaga skala saat menarik pegangan bingkai). | `panel_smoke.py` (`ECODRAFT_V030_FIXES_OK`), `artifact_smoke.py` (`ECODRAFT_LOCKED_RESIZE_PDF_OK`) |
| Templat kop fleksibel | Pengguna bisa memilih `Polos`, `Bingkai tipis`, `Kop ringkas`, atau `Kop ISO` di Inspektor dan menekan `Ubah kop jadi objek 2D` agar kop dapat diedit langsung di lembar. | `cargo test --locked`, `commands_test.cjs`, `panel_smoke.py` (`ECODRAFT_V030_FIXES_OK`) |
| Hapus halaman/lembar | Tombol `×` muncul pada tab lembar aktif, menu klik kanan tab, dan tombol `Hapus` di Inspektor (minimal 1 lembar tersisa, bisa dibatalkan lewat `Undo`). | `panel_smoke.py` (`ECODRAFT_V030_FIXES_OK`) |
| Antarmuka ringkas & responsif | Palet alat kiri 2 kolom (20 tombol), header/tab/perintah/status lebih padat, tampil rapi pada `1220×790` dan `670×480` tanpa gulir horizontal. | `panel/v030-compact-1220x790.png`, `panel/v030-compact-670x480.png` |
| Tabel BOM terstruktur | Tabel `Daftar potong` memiliki header terisi warna, garis sekat kolom dan baris, baris selang-seling, dapat dipilih/digeser/dihapus di kanvas, serta diatur lebar dan batas barisnya dari Inspektor. | `cargo test --locked`, `commands_test.cjs`, `panel/v030-compact-1220x790.png` |

## Kelengkapan uji & instalasi SketchUp 2027

- Uji unit: `cargo test --locked` (`12 passed, 0 failed`), `ruby plugins/ecodraft/tests/test_store.rb` (`6 runs, 26 assertions, 0 failures`), `node plugins/ecodraft/tests/commands_test.cjs`, `node plugins/ecodraft/tests/tool_audit.cjs` (`84/84 pass`).
- Uji paket RBZ & browser: `artifact_smoke.py` (`ECODRAFT_RENDER_OK`, `ECODRAFT_MODEL_MEASURE_OK`, `ECODRAFT_LOCKED_RESIZE_PDF_OK`, `ECODRAFT_DIMENSION_PDF_OK`, `ECODRAFT_EXPORT_OK`), `panel_smoke.py` (`ECODRAFT_V030_FIXES_OK`, `ECODRAFT_PANEL_OK`), `panel_interaction.py --require-kernel` (`ECODRAFT_WASM_OK`, `ECODRAFT_EDIT_OK`, `ECODRAFT_LINKS_OK`, `ECODRAFT_PROJECTION_OK`, `ECODRAFT_PROJECTION_PDF_OK`), dan `panel_performance.py --cpu --mixed-colors` (`hover`/`line_preview` p95 `7,1 ms`, `scene_clears: 0`, `errors: []`).
- Pipeline & SketchUp Desktop: `dev_check.py --offline --skip-build` menghasilkan `DEV_CHECK_PIPELINE_OK`; `install_ecosystem.py --plugin ecodraft --version 2027` memasang 22 berkas cocok (`ECOSYSTEM_INSTALL_VERIFIED_OK`); `live_audit.py --reload` pada model `produkk-TA` (mode aman tanpa modifikasi) melaporkan `EcoDraft 0.3.0` dengan `7` tool Hub dan `0` kegagalan dari `8` pemeriksaan.

# Verifikasi EcoDraft 0.2.8

Uji 6 Desember 2026 memakai REA `7.0.0`, paket Windows x64 `dist/ecodraft-0.2.8-windows-x64.rbz` (SHA-256 `0074e6e82515f27e5874a84519cad1e4b7316e4ca71957e46d0d71326f01124e`), dan SketchUp Desktop `27.0.277`. Bukti disimpan di `.artifacts/ecodraft-v028` pada root monorepo.

## Adaptasi dari SketchUp LayOut 2027

| Pemeriksaan | Hasil aktual | Bukti di `.artifacts/ecodraft-v028/` |
| --- | --- | --- |
| Antigravity & REA MCP | Konfigurasi MCP REA Antigravity diperbarui ke `7.0.0` dengan cadangan versi lama. Handshake JSON-RPC mengembalikan versi `7.0.0`. | `antigravity-rea-verified.json` |
| Sumber model & Scene | `Extractor.scenes` membaca Scene tersimpan (`pages`) dan `Tampak terakhir`. `scene3d.rs` memproyeksikan kamera Scene dengan koordinat 3D `Measure`. Uji Node dan panel membuktikan pilih Scene, status override `Kamera diubah`, dan `Reset ke Scene` tanpa mengubah viewport lain. | `ruby.log`, `rust.log`, `commands.log`, `panel/layout-scene-override.png` |
| Bingkai klip & kunci skala | Fungsi WebAssembly `crop_bound`, `clamp_frame_edge`, dan `unlocked_scale` menjaga skala `1:5` (`0,2`) tetap utuh saat pegangan bingkai ditarik dari 120 mm ke 150 mm. Panel tetap terukur 120,00 mm di kertas dan PDF, bukan 150 mm, serta mendukung `Reset bingkai`. | `rust.log`, `commands.log`, `artifacts-dim.log`, `panel/layout-locked-resize.png` |
| Ketahanan & sambung ulang dimensi | Jangkar kurva `arc` ↔ `ellipse` tetap `Bound` lintas tampak ortografis dan Scene miring, serta bertahan di mode `shaded`. Titik hilang menandai dimensi `Detached` (`△`) dan tombol `Sambungkan ulang` mengembalikan status `Bound` dengan nilai `600,0`. | `commands.log`, `panel.log`, `panel/layout-reconnect.png` |
| Kinerja panel 20.400 garis | Fixture Hybrid 20.400 garis & 10.200 bidang (warna campuran, Edge tanpa WebGL): p95 frame gerak kursor `7,0 ms` (`0` gambar ulang lembar), zoom `14,0 ms`, pan `13,9 ms`, pratinjau garis `7,1 ms`, dimensi `20,9 ms`, dan pindah Scene rata-rata render `5,8 ms` (`1` gambar ulang per ganti Scene). | `panel-performance.json`, `performance.log` |
| Paket RBZ & SketchUp 2027 | Sepuluh uji Rust, 6 uji Ruby, 84 pemeriksaan `tool_audit.cjs`, uji interaksi WASM, uji `artifact_smoke.py`, `panel_smoke.py` (`1220×790` dan `670×480`), serta `dev_check.py --offline --skip-build` (`DEV_CHECK_PIPELINE_OK`) seluruhnya lolos. Pemasangan menyalin 22 berkas cocok ke SketchUp 2027 dan `live_audit.py --reload` memuat `EcoDraft 0.2.8` (7 tool Hub, 0 gagal). | `build-rbz.log`, `interaction.log`, `dev-check.log`, `install.log`, `live-audit.log` |

# Verifikasi EcoDraft 0.2.7

Uji 6 Desember 2026 memakai AutoCAD 2026, SketchUp Desktop 2027, dan paket Windows x64 `dist/ecodraft-0.2.7-windows-x64.rbz`. Bukti disimpan di `.artifacts/ecodraft-autocad-rea` pada root monorepo.

## Referensi AutoCAD Layout dan Drafting

| Pemeriksaan | Hasil | Bukti |
| --- | --- | --- |
| Seleksi Window dan Crossing | Dengan kotak yang sama, Window memilih satu garis yang masuk seluruhnya dan Crossing memilih dua garis, termasuk garis yang memotong kotak. | `core-console-summary.log` |
| Geometri dan dimensi | Core Console membaca radius 20 mm dari entitas CIRCLE dan ukuran 40 mm dari entitas dimensi. | `core-console-summary.log` |
| Layout dan viewport | Layout `REA-A3` memiliki entitas VIEWPORT dengan bit kunci skala `16384`. | `core-console-summary.log` |
| Tampak induk dan turunan | REA membaca resource arah, skala, proyeksi, dan hubungan induk dari `AcModelDocRes.dll` AutoCAD 2026. Alur pratinjau dan peletakan tampak mengikuti dokumentasi Autodesk. | `rea-modeldoc-resources.json`, `modeldoc-string-summary.json` |
| Potongan dan detail | Resource memuat perintah dan pengaturan potongan dan detail. Runtime Core Console memverifikasi registrasi MVIEW dan PAGESETUP. VIEWBASE, VIEWPROJ, VIEWSECTION, dan VIEWDETAIL memerlukan verifikasi terpisah di GUI. | `modeldoc-string-summary.json`, `core-modeldoc-registry-summary.log` |

Core Console versi `25.1.60.0.0` menjalankan skrip pada fixture `fixture/REA-Layout-2026.dwg`. Gestur GUI AutoCAD belum diuji. REA CLI dan MCP melaporkan versi `6.4.0`. Rilis `7.0.0` tersedia dan dokumentasi upstream masih mencatat bahwa capture terminal native Windows belum tersedia. [Dukungan platform REA](https://github.com/morluto/rea/blob/main/docs/guides/runtime/process-capture.md#host-support) · [Rilis REA](https://registry.npmjs.org/rea-agents/latest) · [Autodesk VIEWBASE](https://help.autodesk.com/cloudhelp/2026/ENU/AutoCAD-Core/files/GUID-E0F79E2F-8838-4470-B8D0-8626343A22D2.htm) · [Autodesk VIEWPROJ](https://help.autodesk.com/cloudhelp/2026/ENU/AutoCAD-Core/files/GUID-DC444927-6392-4F3C-88FC-33BBDF9AC464.htm)

## Verifikasi paket EcoDraft

| Pemeriksaan | Hasil | Bukti |
| --- | --- | --- |
| Kernel Rust | Delapan uji Rust dan 84 pemeriksaan katalog alat, OSNAP, dan regresi lolos. Edge memanggil fungsi WebAssembly dari RBZ yang diekstrak. | `rust.log`, `tool-audit.json`, `panel-release.log` |
| Seleksi dan penempatan | Enam pratinjau bentuk, seleksi Window dan Crossing, grip, serta tampak manual lolos uji klik. Tampak turunan mengikuti skala dan posisi induk, bisa digeser sepanjang sumbu, dilepas, dan dipulihkan dengan Undo. Tautan bertahan pada simpan dan buka ulang. Uji RBZ juga memeriksa 52 pintasan katalog, scroll Inspektor, dan rekomendasi perintah. | `panel-release.log`, `panel-full-release.log`, `panel-release/linked-viewport.png` |
| Dimensi dan ekspor | Klik ukuran pada panel RBZ menghasilkan R20,0 dan 600,0 pada PDF. Panah radius berada pada kurva dan leader terpisah dari dimensi linier. Mode Vektor, Shaded, dan Hybrid diperiksa dari keluaran worker, termasuk warna muka dan balik. PDF penempatan manual, DXF, SVG, dan PNG lolos pemeriksaan isi. | `panel-full-release/isometric-measured.json`, `exports.log`, `artifacts/isometric-dimensions.pdf`, `panel-release/orthographic-manual.pdf` |
| SketchUp Desktop | Ke-22 berkas cocok dengan RBZ. Hub memuat EcoDraft 0.2.7 pada SketchUp 27.0.277. Worker mengembalikan ukuran fixture 600 × 350 × 18 mm pada uji dari Hub dan model aktif tetap sama. Interaksi panel diuji pada paket di Edge. | `install.log`, `sketchup-live.json` |
| Kinerja panel | Fixture Hybrid 20.400 garis dan 10.200 bidang dengan warna campuran menghasilkan p95 waktu frame 7,1 ms saat gerak kursor, 13,9 ms saat zoom, dan 13,8 ms saat memasang dimensi. Uji Edge berjalan dengan WebGL dinonaktifkan. | `panel-performance.json` |

Pipeline bersama `scripts/dev_check.py --offline --skip-build` menghasilkan `DEV_CHECK_PIPELINE_OK`. Uji browser Joinery dilewati karena Node Playwright belum tersedia. Audit DEV-INFRA memeriksa 456 berkas dengan nol temuan. Lihat `shared-check.log` dan `repository-audit/result.json`.

# Verifikasi EcoDraft 0.2.5

## Kinerja panel

Tolok ukur memakai Edge headless 158, panel 1.280 × 800 piksel, WebGL dinonaktifkan, dan fixture Hybrid berisi 10.200 bidang, 20.400 garis, 243 kurva, dan 80 bagian. Angka menunjukkan waktu frame persentil ke-95. Versi 0.2.4 diuji dari RBZ rilis. Versi 0.2.5 memakai HTML dan JavaScript yang sama dengan RBZ terbaru.

| Interaksi | 0.2.4 | 0.2.5 |
| --- | ---: | ---: |
| Gerak kursor | 41,7 ms | 7,0 ms |
| Zoom | 41,8 ms | 7,1 ms |
| Selesai menggambar garis | 97,2 ms | 7,2 ms |
| Pasang dimensi | 145,9 ms | 7,0 ms |
| Gerak kursor dengan 80 bagian disorot | 297,8 ms | 7,0 ms |

Penyiapan data saat lembar dibuka memerlukan 107,5 ms pada 0.2.4 dan 119,2 ms pada 0.2.5. Waktu eksekusi gambar pertama turun dari 85,1 ms menjadi 18,1 ms. Gerak kursor, pratinjau garis, dan Esc tanpa pilihan menghasilkan nol penggambaran ulang lembar pada fixture. Profil tambahan menguji kondisi browser dengan WebGL tersedia. Waktu Sync model SketchUp bergantung pada ekstraksi geometri dan penghitungan proyeksi setelah pengguna memilih cakupan.

Dengan warna berbeda pada bagian yang bersebelahan, waktu frame persentil ke-95 turun dari 41,8 ms ke 14,0 ms saat zoom, dari 118,1 ms ke 14,1 ms saat memasang dimensi, dan dari 243,1 ms ke 7,1 ms saat semua bagian disorot. Data mentah ada di `before-mixed.json` dan `after-mixed.json`.

## Regresi alat dan ekspor

- Sync menerapkan hasil ke lembar dan viewport yang benar walau urutan lembar berubah. Hasil penggantian gugur jika viewport asal sudah dihapus. Simpan tetap bisa dipakai saat Sync menunggu hasil.
- Backend membatalkan dan membersihkan proses uji yang masih berjalan. Papan versi lama berhenti memantau pilihan setelah papan baru dibuka. Ekstraksi memeriksa daftar segmen dari setiap busur satu kali per instans. [SketchUp Ruby API untuk timer](https://ruby.sketchup.com/UI.html), [SketchUp Ruby API untuk kurva](https://ruby.sketchup.com/Sketchup/Curve.html)
- Uji browser menggambar 13.000 garis dengan pola putus, tebal, dan warna yang dipilih. Uji ukuran menghasilkan sepuluh dimensi 100,0 mm pada fixture Hybrid dan ukuran 600,0 mm serta R20,0 mm pada viewport isometri. Seluruh 84 pemeriksaan katalog, OSNAP, dan regresi lolos.
- PDF dari RBZ menunjukkan panah radius tepat pada kurva dan garis penunjuk terpisah dari dimensi 600,0. Uji ekspor juga memeriksa data DXF, warna SVG, dan PNG 300 DPI.

## SketchUp Desktop dan integrasi

Ke-21 berkas RBZ dicocokkan dengan instalasi SketchUp 2027. Hub melaporkan satu EcoDraft versi 0.2.5. Worker pada SketchUp 27.0.277 membaca fixture independen berukuran 20 × 12 × 20 mm. Permintaan pembatalan job native yang sudah selesai mengembalikan status selesai. Pembatalan ketika proses masih berjalan dan pelepasan timer diuji terpisah. Pengukuran waktu interaksi memakai fixture di Edge headless, sedangkan alur native menguji instalasi dan worker melalui Hub.

Pemeriksaan bersama `scripts/dev_check.py --offline --skip-build` selesai dengan `DEV_CHECK_PIPELINE_OK`. Audit repositori melaporkan 454 berkas dan nol temuan. Bukti tersedia di `shared-check.log` dan `repository-audit/result.json`.

Bukti ada di `.artifacts/ecodraft-performance` pada root monorepo. Gunakan `before-cpu-final.json` dan `after-cpu-final.json` untuk angka di atas, `panel.log`, `ruby.log` dan `ruby-panel-timers.log` untuk regresi, `native-live.json` untuk SketchUp Desktop, serta `samples/isometric-dimensions.pdf` untuk hasil ekspor.

# Verifikasi EcoDraft 0.2.4

Radius asli fixture adalah 20 mm. PDF 0.2.3 mencetak R20,0, tetapi garis label masuk dari sisi seberang lubang dan menyilang dimensi 600,0. Pada 0.2.4, ujung panah berimpit dengan kurva, garis penunjuk segaris dengan radius, dan label duduk di atas garis datar pendek. Dimensi 600,0 pada fixture ulang diletakkan di luar papan agar kedua anotasi bisa dibaca terpisah.

Uji geometri memeriksa anotasi lingkaran penuh dan busur sebagian. Uji PDF memeriksa elips proyeksi, kepala panah, arah garis, serta kedua nilai teks. Render PDF diperiksa secara visual. Seluruh 84 pemeriksaan dari katalog alat, OSNAP, dan regresi lolos. Bukti ada di .artifacts/ecodraft-radius-review, termasuk before-detail.png, after-detail.png, dan samples/isometric-dimensions.pdf. [Panduan dimensi radius Autodesk](https://help.autodesk.com/view/ACD/2026/ENU/?caas=caas%2Fdocumentation%2FACDLT%2F2014%2FENU%2Ffiles%2FGUID-8F107EE1-CB54-424E-B20A-C9A18CCCF707-htm.html)

# Verifikasi EcoDraft 0.2.3

| Pemeriksaan | Hasil aktual | Bukti di .artifacts/ecodraft-v023 |
| --- | --- | --- |
| Scroll Inspektor | Setelah semua bagian dibuka, isi panel lama setinggi 1.471 piksel membuat bagian bawah keluar dari dialog. Roda mouse dan Home menggulir isi panel pada 1535 × 785 dan 690 × 500. Header tetap terlihat dan zoom kanvas tetap 100%. | scroll-before.log, panel.log, panel/inspector-scroll-1535.png, panel/inspector-scroll-690.png |
| Audit alat | 52 alat diuji terhadap hasil geometri atau draf. Semua tombolnya juga dibuka lewat katalog panel. Sebelas mode OSNAP dan 19 regresi lolos. | tools-before.log, tools.log, tool-audit.json, panel/tool-entrypoints.json |
| Dimensi | Sisi 600 mm di isometri sebelumnya 424,3 mm. Sisi 600 mm setelah Break View sebelumnya 360 mm. Sudut polyline dapat membuat sisi 50 mm terbaca 0. Ukuran aktual kini sesuai dengan ketiga fixture. Pratinjau, geser penempatan, hapus, Undo, dan tautan saat skala berubah lolos. | tool-audit.json, panel/dimension-preview.png, panel/dimension-isometric.png |
| Artefak pekerja | Data 3D pada tiga pandangan miring mempertahankan bentang 600 mm. PDF hasil klik panel memuat 600,0 dan R20,0. Detail Hybrid mempertahankan warna dan DXF kertas mempertahankan entitas CIRCLE. | artifacts.log, samples/isometric-dimensions.pdf, samples/detail-hybrid.svg, samples/detail-paper.dxf |
| Instalasi dan SketchUp 2027 | 21 berkas instalasi cocok dengan RBZ, versi 0.2.3 terdaftar, dan panel terbuka. Model papan-test menghasilkan tiga lembar A3, tiga mode viewport, serta PDF, DXF, SVG, dan PNG. | install.log, live-papan-test/live-result.json |

Titik yang diambil pada tampak ortografis biasa dilaporkan dalam proyeksi model. Pada pandangan miring, dua snap model membawa koordinat 3D agar sisi tidak terpendekkan di angka dimensi. Pemilihan titik kertas dengan titik model tetap berjarak kertas. Viewport lama bisa mengambil data ukur dengan Sync 3D. Rujukan konsep pengukuran di ruang kertas, proyeksi, dan model. [SketchUp LayOut](https://help.sketchup.com/en/layout/marking-dimensions)

Uji roda mouse dan klik dilakukan di Chromium. Pengujian live melalui Hub mengesahkan paket, pembukaan panel, dan keluaran SketchUp. Sesi otomasi Windows gagal menyiapkan kernel. Proses fixture SketchUp terpisah berhenti sebelum skrip startup menghasilkan laporan. Lihat native.log.

Pipeline ekosistem offline lolos. Uji browser Joinery dilewati karena Node Playwright belum tersedia. Audit DEV-INFRA mencatat 0 temuan. Lihat dev-check.log dan repository-audit/report.md.

# Verifikasi EcoDraft 0.2.2

| Pemeriksaan | Hasil aktual | Bukti di .artifacts/ecodraft-v022 |
| --- | --- | --- |
| Klik kanan | Kanvas kosong membuka alat gambar. Pilihan 2D membuka alat edit. Viewport membuka dimensi dan mode render. Saat Polyline sedang berjalan, menu berhenti sebelum menjalankan aksi yang dipilih. | panel.log, panel/menu-kanvas.png, panel/menu-objek.png, panel/menu-viewport.png |
| Akses alat | Shift+F10 membuka menu. Panah, Home, End, dan Esc mengatur fokus. Menu tetap di dalam panel 690 × 500. Pencarian Alat lain menemukan DIMLINEAR dan menampilkan pesan saat tanpa hasil. | panel.log |
| Regresi | Move dari klik kanan memindahkan garis 20 mm mengikuti arah kursor. Polyline tertutup meminta tiga titik. Sembilan jenis dimensi, simpan-buka, BOM, dan ekspor lolos. | commands.log, panel.log, artifacts.log |
| SketchUp 2027 | 21 berkas instalasi cocok dengan RBZ. Panel 0.2.2 terbuka di papan-test. Uji MCP menghasilkan tiga lembar A3, tiga mode viewport, dan empat format. Percobaan pertama berhenti karena model berubah saat snapshot. Snapshot baru lolos. | install.log, live.log, live-papan-test/live-result.json |

Uji menu memakai Chromium. Navigasi keyboard mengikuti [pedoman menu W3C](https://www.w3.org/WAI/ARIA/apg/patterns/menubar/).

# Verifikasi EcoDraft 0.2.1

Rilis Windows x64 diuji pada 6 Desember 2026. Paket ada di `dist/ecodraft-0.2.1-windows-x64.rbz`. Log, gambar, dan berkas CAD tersedia di `.artifacts/ecodraft-v021/` dari root monorepo.

| Pemeriksaan | Hasil | Bukti |
| --- | --- | --- |
| Dimensi dan pengukuran | Garis kertas 100 mm tetap 100 mm saat viewport 1:20 aktif. Ukuran viewport terbaca 600 mm dan berubah menjadi 700 mm setelah Sync. Sembilan tipe dimensi manual, jarak, luas, dan tautan setelah Move lolos. | `commands.log` |
| Panel | Rekomendasi tampil saat mengetik. Garis dan Dimensi tetap aktif untuk pemakaian kedua. Move menampilkan pratinjau dan satu Undo. Piksel warna tetap sama ketika bagian disorot. | `panel-final.log`, `panel-final/` |
| Worker dalam RBZ | Vektor menghasilkan garis. Shaded menjaga warna muka dan balik serta menyertakan data snap. Hybrid menggabungkan warna dan garis. PDF A3, DXF model, SVG, PNG, empat jenis potongan, dan empat jenis pandangan lanjutan lolos pemeriksaan isi. | `artifacts.log`, `samples/` |
| SketchUp Desktop 2027 | Dua puluh berkas instalasi cocok dengan RBZ. Pada `papan-test`, EcoDraft menghasilkan tiga lembar A3 dan empat format ekspor. Ketiga mode dibuktikan dengan isi SVG model aktif. | `live-install.log`, `live-papan-test/live-result.json` |

EcoDraft membawa warna RGB material ke bidang viewport. Tekstur bitmap SketchUp masih berada di model sumber. Pengujian dimensi skala model memakai proyeksi ortografis. Uji klik dan input memakai Chromium. Uji tambahan HtmlDialog pada proses SketchUp terpisah belum menghasilkan laporan startup.

Pipeline monorepo lolos pada tahap EcoDraft. Di pengaya Stress Test, uji balok kantilever menghasilkan 22,0512 mm di luar toleransi 17,9107–19,7961 mm. Pemeriksaan browser Joinery dilewati karena Node Playwright belum tersedia. Lihat `dev-check.log`. Audit DEV-INFRA lolos dengan 0 temuan. Lihat `repository-audit/report.md`.


# Verifikasi EcoDraft 0.2.0

Uji 6 Desember 2026 memakai Windows x64 dan SketchUp Desktop 2027 build 27.0.277. RBZ berada di `dist/ecodraft-0.2.0-windows-x64.rbz`. Bukti tersedia di folder monorepo `.artifacts/ecodraft-v020/`.

## Cakupan implementasi

| Tahap | Jalur yang tersedia | Bukti |
| --- | --- | --- |
| M0 | Daftar pengaya Hub, status worker, verifikasi SHA-256 dan pasang RBZ | `release-build.log`, `live-install.log`, `live-papan-test/live-result.json` |
| M1 | Snapshot komponen bersarang/cermin, HLR, arah proyeksi, skala, pola potongan, dan empat format | `native-fixture/native-result.json`, `release-artifacts.log`, `release-samples/` |
| M2 | OSNAP, dimensi dan jangkar, riwayat papan, simpan serta buka ulang | `panel-release.log`, `panel-release/panel-benchmark.json`, `ruby-store.log` |
| M3 | Perintah gambar dan edit, potongan penuh/setengah/bertingkat/lokal, detail, Break View dan simbol | `commands-test.log`, `release-artifacts.log` |
| M4 | Master Sheet, lembar produksi, BOM, balon, dan tiga lembar A3 lewat Hub | `native-fixture/native-result.json`, `live-papan-test/live-result.json`, `live-papan-test/papan-live.pdf` |

## Pengukuran

- Fixture analitik 600 mm menghasilkan panjang vektor 30 mm pada PDF A3 1:20 dan garis 600 mm di DXF model 1:1. Teks PDF dapat dicari dan DXF mempertahankan entitas ARC dan CIRCLE pada bidang yang sesuai.
- Node menguji operasi gambar, fillet/offset, trim/extend, array, blok, detail melingkar dan tiga status jangkar. Chromium menguji perintah, dimensi, Undo/Redo, simpan/buka ulang dengan callback uji, layer, BOM, dan kontrol ekspor.
- Benchmark Chromium headless dengan WebGL2 memakai 51.000 segmen sintetis. Dari 93 interval, p95 frame 7,1 ms dan rerata sekitar 133 FPS. OSNAP p95 0,1 ms dengan 1.800/1.800 titik tepat. Ukur ulang di HtmlDialog pada model produksi sebelum menetapkan batas performa umum.
- Pada SketchUp 2027, fixture cermin mempertahankan R20 dan R30 pada jalur instance enam tingkat. Hub pada model fixture dalam **Hanya lihat** menghasilkan tiga lembar A3 dan menulis PDF. Pada model pengguna `papan-test`, Hub menghasilkan tiga lembar A3, menulis semua format, dan membuka panel EcoDraft.
- Ekspor ZIP/RBZ, data fixture dan laporan versi dapat dicocokkan melalui hash. Audit DEV-INFRA memeriksa 435 berkas dengan 0 temuan. Pembaca independen ezdxf 1.4.5 membuka hasil fixture DXF dengan 0 error dan 0 koreksi.

## Pemakaian dan penyempurnaan

Validasi paket mencakup model uji analitik, fixture SketchUp, dan `papan-test`. Prioritas penyempurnaan berikutnya mencakup sambungan majemuk, potongan pada mesh terbuka, dan tampilan model dengan puluhan ribu segitiga tumpang tindih. Periksa dimensi output secara digital dan cetak memakai **Actual size 100%** untuk uji fisik printer.

EcoDraft menyimpan ukuran geometri dalam mm dan anotasi dalam mm kertas. DXF Model 1:1 mengambil geometri viewport. DXF kertas memasukkan edit lembar. Font Noto Sans tertanam di PDF, dengan lisensi OFL dalam RBZ. [Sumber font yang dipatok](https://github.com/notofonts/noto-fonts/tree/ffebf8c1ee449e544955a7e813c54f9b73848eac/hinted/ttf/NotoSans) · [Krilla](https://docs.rs/krilla/0.8.2/krilla/)
