# Rencana implementasi EcoDraft

**Hasil akhir** — Dari model furnitur di SketchUp, EcoDraft menghasilkan satu set gambar kerja berdimensi, berpotongan, dan bertabel BOM, lalu mengekspornya sebagai PDF vektor dan DXF presisi. Target distribusi awal adalah RBZ untuk SketchUp Desktop 2027 Windows x64.

**Arsitektur** — Ruby mengambil snapshot dari SketchUp dan menghubungkan panel serta Hub. Satu crate Rust mengolah proyeksi, lembar, geometri 2D, dan ekspor. UI memakai `UI::HtmlDialog` dengan navigasi kaca cair sesuai desain repo.

**Acuan fitur** — [Cetak biru](../../BLUEPRINT.md) · [Peta jalan M0–M4](../../ROADMAP.md) · [Aturan EcoDraft](../../../AGENTS.md) · [Kontrak Hub](../../../../../docs/ECOSYSTEM-PLUGIN-CONTRACT.md)

Koordinator memegang kontrak snapshot, hasil proyeksi, dan integrasi akhir. Bagi pekerjaan agen sesuai kepemilikan berkas di tiap tahap. Uji keluaran satu tahap sebelum tahap berikutnya bergantung padanya.

```mermaid
flowchart LR
  M0["M0 · Kerangka"] --> M1["M1 · Model ke lembar A3, PDF, DXF"]
  M1 --> M2["M2 · Dimensi, snap, simpan"]
  M2 --> M3["M3 · Edit, potongan, detail"]
  M3 --> M4["M4 · Multi-lembar, BOM, Hub dan rilis"]
```

## Pemeriksaan EcoDraft

Checkout `f9fbee63a366708e4a6c311ba108e1e1f9f848b0` dengan scaffold EcoDraft lokal. Menu **Extensions → EcoDraft** diarahkan ke pesan status backend. Worker menyediakan `measure_bounds` beserta status dan pembatalan job. Papan gambar, ekstraksi model, dan pengekspor dimulai di M1. [Menu saat ini](../../../src/ecodraft/main.rb) · [Registrasi alat](../../../src/ecodraft/ecosystem_bridge.rb) · [Worker saat ini](../../../native/backend/src/main.rs)

| Pemeriksaan 5 Desember 2026 | Bukti |
| --- | --- |
| Empat berkas Ruby dan unit Rust | Empat `Syntax OK` dan **3 lulus / 0 gagal**. |
| Build dan pasang RBZ di folder uji | Dua build identik, enam berkas lolos CRC dan cocok byte per byte dengan hasil instalasi. SHA-256 RBZ `4d1cec2b626360e2f760fc396c75354ae63625de097229a172f3dbfd281a1ada`. |
| Ruby ke worker Windows | Paket uji menerima dua titik dan mengembalikan `size_mm: [20.0, 12.0, 20.0]`. |
| Pipeline monorepo di salinan kerja | `DEV_CHECK_PIPELINE_OK`, 17 uji Python dan 132 subuji lulus. Delapan RBZ dibangun dan dipasang di folder uji. Uji browser Joinery dilewati karena Node Playwright belum tersedia. |
| Audit DEV-INFRA sebelum rencana | **381 berkas, 147 tautan lokal, 0 temuan**, termasuk scaffold lokal. |
| SketchUp Desktop | Uji melalui host SketchUp dan model fixture masih menunggu pemeriksaan M0 dan M1. |

Log, laporan dan RBZ pemeriksaan tersimpan di `.artifacts/ecodraft-cadcraft-2026-12-05/` dari root monorepo. RBZ M0 menguji fondasi worker.

## Pemeriksaan referensi CADCraft

Halaman ArtCraft menunjuk ke `storytold/cadcraft`. Acuan dipatok ke **v0.21.0** pada commit `8c0f7658a3cadea9c9b303bd1cc80b5108328bc6`. Kode upstream berlisensi MIT atau Apache-2.0 dan aset memiliki atribusi tersendiri. EcoDraft memakai referensi perilaku dan pola uji berikut melalui worker serta panel yang sudah ditetapkan cetak biru. [Halaman ArtCraft](https://getartcraft.com/apps/cadcraft) · [Rilis CADCraft](https://github.com/storytold/cadcraft/releases/tag/v0.21.0) · [Lisensi dan atribusi](https://github.com/storytold/cadcraft/blob/v0.21.0/NOTICE)

| Acuan kode yang diperiksa | Penerapan EcoDraft |
| --- | --- |
| Viewport model ↔ kertas dan regresi panjang pada PDF. [Layout](https://github.com/storytold/cadcraft/blob/v0.21.0/crates/doc/src/entity/layout.rs#L38-L62) · [Uji plot](https://github.com/storytold/cadcraft/blob/v0.21.0/crates/io/tests/it/plot_layout_scale.rs#L8-L31) | M1 mengukur panjang dan ukuran halaman dari operator vektor dalam PDF yang dihasilkan. Laporan plot meleset akibat konversi inci/mm menjadi skenario regresi. [Laporan pengguna #1828](https://github.com/storytold/cadcraft/issues/1828) |
| DXF menyimpan `ARC`, `CIRCLE`, satuan dan flag layer. [Entitas](https://github.com/storytold/cadcraft/blob/v0.21.0/crates/io/src/dxf_write/entity.rs#L128-L143) · [Header](https://github.com/storytold/cadcraft/blob/v0.21.0/crates/io/src/dxf_write/header.rs#L44-L57) · [Layer](https://github.com/storytold/cadcraft/blob/v0.21.0/crates/io/src/dxf_write/sections.rs#L209-L232) | M1 memeriksa tipe dan nilai grup DXF secara independen, lalu membuka file di aplikasi CAD kedua. [Acuan grup Autodesk](https://help.autodesk.com/cloudhelp/2020/ENU/AutoCAD-DXF/files/GUID-D94802B0-8BE8-4AC9-8054-17197688AFDB.htm) |
| OSNAP menyaring kandidat dekat kursor dengan indeks spasial. [Snap](https://github.com/storytold/cadcraft/blob/v0.21.0/crates/engine/src/snap.rs#L233-L303) · [Indeks](https://github.com/storytold/cadcraft/blob/v0.21.0/crates/engine/src/spatial.rs#L112-L135) | M2 menguji ketepatan dan latensi saat pan/zoom dan setelah **Sync 3D**. Laporan indeks pascaedit menjadi fixture regresi. [Laporan pengguna #2468](https://github.com/storytold/cadcraft/issues/2468) |
| Perintah mencatat Undo saat dokumen berubah. [Eksekusi](https://github.com/storytold/cadcraft/blob/v0.21.0/crates/engine/src/session/execute.rs#L28-L90) · [Uji Undo](https://github.com/storytold/cadcraft/blob/v0.21.0/crates/engine/tests/it/undo_count.rs) | M2–M3 menyatukan perubahan dari satu perintah papan 2D ke satu langkah Undo. Perubahan model dari MCP memakai transaksi Hub. |

## Kontrak bersama

1. **Identitas dan satuan** — SketchUp menyimpan panjang dalam inci. Ekstraktor mengubah panjang ke mm satu kali. Pakai jalur instance lengkap dan identitas geometri bersama untuk membedakan dua instance dari definisi sama. Rust memakai `f64` dalam mm. Model mm dan kertas mm dipisah oleh satu transform viewport yang dipakai pratinjau dan eksportir. [Length](https://ruby.sketchup.com/Length.html) · [InstancePath](https://ruby.sketchup.com/Sketchup/InstancePath.html)
2. **Bentuk dan skala** — Bentuk analitik bertahan sampai file ekspor. Transformasi cermin menjaga arah busur dan winding mesh. Hasil proyeksi eliptik memakai representasi elips atau pendekatan dengan galat terukur. Skala kertas memakai rasio positif. Teks, panah, tebal garis dan pola cetak diukur dalam mm kertas. [ArcCurve SketchUp](https://ruby.sketchup.com/Sketchup/ArcCurve.html) · [ARC DXF](https://help.autodesk.com/cloudhelp/2024/ENU/AutoCAD-DXF/files/GUID-0B14D8F1-0EBA-44BF-9108-57D8CE614BC8.htm) · [Skala ISO 5455](https://www.iso.org/standard/11500.html)
3. **Job lokal** — Pertahankan pembungkus JSON v1, `job_id`, status dan cancel. Tambah tipe hasil untuk operasi baru di enum worker. Saat hasil kembali, cocokkan identitas model dan revisi snapshot sebelum mengganti preview atau menulis file. Ukur batas 8 MiB dan tenggat 15 detik memakai fixture sebelum mengubah protokol. Akses SketchUp tetap di main thread. [Runner Ruby](../../../src/ecodraft/backend.rb) · [HtmlDialog](https://ruby.sketchup.com/UI/HtmlDialog.html)
4. **Kepemilikan data** — Pembaca mengambil `pulgin_namer.vis_state` dan nama instance, atribut `bima_bom` seperti `role`, `material`, dan `grain`, serta `EcoCAD_Meta.raw_stock_bounds_mm` dan `dominant_material`. `JoineryStudio_Meta` menyimpan ringkasan sambungan dan ukuran bersih/kotor. Detail sambungan diambil dari record dengan ID melalui adapter baca-saja. Uji atribut kosong, versi lama, dan JSON rusak. [Namer](../../../../namer/src/pulgin_namer/core/visibility_manager.rb) · [BOM](../../../../bom/src/bima_furniture_bom/scanner.rb) · [CadOps](../../../../cadops/src/cadops_studio/core/metadata_manager.rb) · [Joinery](../../../../joinery/src/joinery_studio/core/registry/storage_manager.rb)
5. **Hub dan berkas** — `writes_model: false` untuk snapshot, status, dan ekspor ke folder yang dipilih. Aksi yang benar-benar mengubah model memakai `writes_model: true, auto_undo: true` dan menyerahkan transaksi ke Hub. Papan 2D punya riwayat sendiri. Penyimpanan proyek dan ekspor mengganti file tujuan hanya setelah hasil lengkap dan sesuai job. [Kontrak Hub](../../../../../docs/ECOSYSTEM-PLUGIN-CONTRACT.md)

## Urutan pengerjaan

### M0 · Verifikasi fondasi di SketchUp — ½–1 hari kerja

- [x] Jalankan Cargo, verifikasi isi RBZ dan instalasi terisolasi, jalankan worker dari paket, simpan laporan audit di folder bukti.
- [ ] Pada sesi SketchUp Desktop dengan model fixture, muat RBZ dan buka **Extensions → EcoDraft**. Catat build SketchUp, versi Ruby, hash paket, dan tangkapan layar menu status.
- [ ] Panggil `list_ecosystem_plugins` dan pastikan `ecodraft` muncul sekali. Panggil `backend_status` dan periksa `available: true`. Jalankan `measure_bounds_start` lalu `backend_job_status` untuk titik uji baseline. Ulangi setelah memuat ulang EcoDraft melalui `reload_ecosystem_plugins` dengan `plugin_ids: ["ecodraft"]`.

**Bukti keluar** — Log model uji, registrasi tunggal, dan ukuran `[20, 12, 20]` mm dari Hub. Fixture M1a dapat dikerjakan dari sekarang. Selesaikan uji Desktop M0 sebelum menerima RBZ kandidat M1.

### M1 · Model ke lembar A3, PDF, dan DXF — 6–10 hari kerja

| Urutan dan pemilik | Hasil yang dapat diuji |
| --- | --- |
| **M1a. Ekstraksi Ruby** — `src/ecodraft/{extractor,metadata_reader}.rb`, `tests/test_extractor.rb`, `tests/fixtures/` | `Extractor.snapshot(model, scope:)` mengembalikan snapshot terversi dengan `snapshot_id`, satuan mm, jalur instance, segitiga, kurva, bidang potong, dan metadata. Mulai fixture panel **600 × 300 × 18 mm**, satu lubang **R20 mm** dan satu busur seperempat **R30 mm**. Tambah instance identik bersarang lima lapis, versi cermin, bidang potong, dan kontrol tag tersembunyi. Uji koordinat identik untuk ekstraksi dari root dan edit context yang didukung. |
| **M1b. Geometri Rust** — `native/backend/src/{main,scene3d,hlr}.rs` | Tambah operasi `project_snapshot` ke worker dan kembalikan `Drawing2D` yang mengelompokkan rusuk tampak, terhalang, garis potong dan batas arsiran per view. Uji rusuk yang sebagian tertutup, seam sebidang, irisan berlubang, winding cermin, dan komponen terbuka yang menghasilkan peringatan. Uji penjajaran enam tampak ortografis menurut sudut pertama dan ketiga pada fixture asimetris. Tambah isometri vektor untuk lembar furnitur. [Proyeksi ortografis ISO 5456-2](https://www.iso.org/standard/11502.html) |
| **M1c. Lembar dan keluaran Rust** — `native/backend/src/{doc,export_pdf,export_dxf}.rs` | Satu lembar A3 menggabungkan view dan kop, skala, batang skala, serta layer. Buktikan **600 mm → 30 mm di PDF 1:20**, A3 **420 × 297 mm**, dan anotasi **2,5 mm** pada 1:20 serta 1:2. Uji teks PDF tetap dapat dicari. DXF model 1:1 harus memuat panjang **600 mm**, `$INSUNITS=4`, dan `ARC/CIRCLE` asli pada view yang mempertahankan bentuk lingkaran. Galat geometri digital maksimum **0,01 mm** terhadap fixture pada ruang masing-masing. |
| **M1d. Jalur pengguna** — `src/ecodraft/main.rb`, `src/ecodraft/ui/`, `tests/panel_smoke.py` | Jalankan **Sync 3D → pilih skala/proyeksi → lihat lembar → Ekspor**. Uji mode terang/gelap, Reduced Motion, kesalahan worker, batal, ganti model, dan hasil job kedaluwarsa. Jalankan juga di HtmlDialog asli. |
| **M1e. Lengkapi keluaran M1** — pemilik geometri, lembar, dan panel masing-masing | Tambah preset kertas A4–A0/kustom dengan orientasi, skala standar dan kustom, kunci skala, Fit to Frame, potongan penuh, pustaka arsiran dan pengecualian hardware. Uji DXF skala kertas, ketiga profil cetak, SVG vektor, serta PNG 300/600 DPI. Cantumkan 10 definisi layer di tabel DXF termasuk `99_DEFPOINTS` dengan flag nonplot, dan keluarkan geometri panduan dari file produksi. |

**Bukti keluar** — Fixture sumber, PDF/DXF yang lolos ukuran independen di aplikasi kedua, hasil pengukuran otomatis, screenshot HtmlDialog, log dua format pelengkap, serta RBZ kandidat. Ukur 0,01 mm pada koordinat digital. Cetak **Actual size 100%** dan catat hasil penggaris sebagai uji terpisah.

### M2 · Dimensi, snap, dan dokumen yang bisa dibuka ulang — 6–10 hari kerja

- [ ] Pemilik dokumen memperluas `doc.rs` untuk versi format `.ecodraft`, viewport, elemen pengguna dan Undo/Redo. Uji buka ulang, simpan atomik, versi tak dikenal, dan sumber `.skp` dipindah atau diganti.
- [ ] Pemilik kanvas mengerjakan `cad2d.rs` dan `src/ecodraft/ui/` untuk pan/zoom, penggaris, `LWT`, 11 mode OSNAP, Ortho/Polar/Grid, dan input jarak. Uji kandidat di batas radius layar, layer tersembunyi, indeks setelah Sync, dan sorot 2D↔3D.
- [ ] Pemilik dimensi mengerjakan `dim_engine.rs` untuk seluruh jenis dimensi di cetak biru, gaya, toleransi, format satuan dan angka, dimensi otomatis 3-lapis, serta `AnchorRef`. Uji ukuran berubah → `Bound`, ID berubah dengan satu kandidat cocok → `ReboundViaFallback`, geometri hilang atau kandidat ambigu → `Detached` dengan penanda di lembar.
- [ ] Ukur pan/zoom berkelanjutan pada **lebih dari 50.000 segmen**, target **60 FPS**, dan **p95 pencarian OSNAP < 1 ms**. Catat ukuran indeks, waktu rebuild setelah Sync, sampel mentah, GPU dan build SketchUp. Verifikasi hasil tangkap benar di fixture yang sama.

**Bukti keluar** — Dokumen buka ulang dan revisi model menghasilkan ukuran benar. Tersedia laporan frame time, latensi snap, serta regresi jangkar tiga status.

### M3 · Edit, potongan lanjut, dan simbol produksi — 8–15 hari kerja

- [ ] Pemilik perintah menambah alat gambar dan edit 2D sesuai §4.6 cetak biru di `cad2d.rs` dan panel. Mulai dari Line, Polyline, Circle, Trim dan Offset, lalu lengkapi daftar. Uji cancel, perintah gagal, Undo/Redo, unit, objek terkunci, dan riwayat setelah simpan/buka ulang.
- [ ] Pemilik proyeksi menambah pandangan pembantu, potongan setengah/bertingkat/lokal, kotak detail, dan `Break View` di `scene3d.rs`, `hlr.rs`, dan `doc.rs`. Ukur dimensi asli pada fixture batang 2.400 mm setelah dipendekkan di lembar.
- [ ] Pemilik proyeksi dan panel menambah pandangan aksonometri, perspektif, serta ledakan dengan garis jejak. Uji mode garis, Shaded dan Hybrid dari view yang sama, termasuk saat visibilitas layer berubah.
- [ ] Pemilik integrasi dan panel menambah simbol serat, pelapis tepi, engsel, multileader, awan revisi, blok 2D/Scrapbook, dan detail sambungan. Baca bentuk sambungan dari record atau API Joinery yang ada. [Adapter detail Joinery](../../../../joinery/src/joinery_studio/exporters/cutlist_bridge.rb)

**Bukti keluar** — Satu set gambar kerja furnitur berisi empat tampak, potongan bertingkat, detail 1:2, dimensi koordinat/3-lapis, simbol produksi, dan revisi. Simpan model fixture dan hasil PDF/DXF sebagai bukti.

### M4 · Master Sheet, BOM hidup, dan rilis — 4–7 hari kerja

- [ ] Pemilik lembar menambah preset, margin, zona, tanda lipat, Master Sheet, variabel kop, tabel revisi yang tertaut ke awan, dan ekspor rentang halaman. Uji nomor serta isi kop setelah duplikasi, urut ulang, dan pengecualian lembar sampul.
- [ ] Pemilik integrasi memetakan hasil `scan_bom` ke tabel dan balon lewat identitas jalur part. Uji jumlah berubah, part hilang, dan BOM yang belum tersedia. Catat pembaruan tabel setelah revisi model fixture. [Pengaya BOM](../../../../bom/src/bima_furniture_bom/ecosystem_bridge.rb)
- [ ] Pemilik Hub menambah alat `draft_*` untuk menyusun tiga lembar A3 dan mengekspor melalui jalur job yang sama dengan panel. Uji model yang salah, **Hanya lihat**, tujuan ekspor, dan pembatalan. Jika ada alat tulis, satu panggilan berhasil harus dapat dibatalkan dengan satu Undo Hub.
- [ ] Koordinator menjalankan pengujian rilis dari checkout kandidat, memasang RBZ pada SketchUp uji, dan mengulang alur dari model fixture sampai file CAD dibuka kembali. Lampirkan panduan pasang/rollback, versi target, hash RBZ, contoh keluaran, dan laporan per tahap.

**Bukti keluar** — Tiga lembar A3 lengkap dari Hub dan panel lolos di model uji. RBZ kandidat, SHA-256, fixture, PDF/DXF, dan laporan SketchUp 2027 cocok dengan revisi yang dirilis.

## Eksekusi dan bukti rilis

1. Pakai `cargo test --locked --manifest-path native/backend/Cargo.toml` dari folder plugin. Tempatkan uji Ruby di `tests/test_*.rb` dan uji panel di `tests/panel_smoke.py` agar ditemukan runner root. Bandingkan hasil geometris, status job, dan isi file pada tiap kartu.
2. Jalankan `python scripts/dev_check.py --offline` dari root monorepo untuk paket dan instalasi di folder sementara. Simpan log lengkap, termasuk cek yang dilewati. Bedakan uji Chromium dan uji di SketchUp Desktop. [Runner monorepo](../../../../../scripts/dev_check.py)
3. Kirim kebijakan root `.bima/audit.json` ke caller DEV-INFRA yang sudah dipatok. Pakai kontrak benchmark untuk digest fixture dan laporan M2, serta tooling security/rilis yang relevan sesuai katalog. Catat kegagalan pada runner bersama di DEV-INFRA dan promosikan akar masalah yang terbukti di minimal dua proyek. [Caller audit](../../../../../.github/workflows/bima-shared-audit.yml) · [Katalog DEV-INFRA](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/catalog/workflows.json) · [Kontrak benchmark](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/docs/standards/BENCHMARK-FRAMEWORK.md)

Estimasi seluruh jalur **25–43 hari kerja** sampai kandidat rilis M4. Prioritas implementasi pertama adalah fixture panel M1a yang mengikat ukuran PDF/DXF hingga pengujian rilis.
