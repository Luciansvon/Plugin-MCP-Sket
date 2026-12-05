# Master Plan v2: Ekosistem Plugin CAD SketchUp (`CadOps Studio`)

Dokumen ini merupakan hasil audit teknis menyeluruh dan pengembangan dari rancangan awal `CadOps` agar 100% selaras dengan kondisi nyata 5 plugin eksisting di ekosistem (`Plugin-MCP-Sket`, `pulgin-namer`, `plugin-JoinCreate`, `plugin-BOM`, `plugin-palleteGen`), batasan sistem Windows/Ruby/SketchUp (2023, 2024, 2027), dan standar lisensi komersial yang aman.

---

## 1. Ringkasan Eksekutif & Tujuan Sistem

Tujuan `plugin-CadOps` (**CadOps Studio**) adalah menyediakan ekosistem pemodelan CAD presisi yang dapat berjalan **100% mandiri** di SketchUp sekaligus terorkestrasi rapi melalui **Hub `Plugin-MCP-Sket`**, mencakup:
- **Pemotong Pintar (*Smart Boolean*)**: tahan objek non-solid/berlubang, grup bersarang (*nested*), tetap menjaga status `ComponentInstance`, serta opsi pemotong kawat hidup (*Live Wireframe Cutter*).
- **Pengubah Bentuk (*Deformation*)**: *Taper, Bend, Twist, Shear, Box Stretch*, dan *Lattice FFD* dengan pembagian ruas otomatis dan pelestarian arah serat material (`plugin-palleteGen`).
- **Pingul & Lengkung (*2D/3D Bevel, Chamfer & Fillet*)**: dukungan 2D bebas garis silang dan 3D rapi pada pertemuan 3+ rusuk, dengan kalkulator pra-eksekusi batas aman dan preset furnitur.
- **Permukaan & Utilitas (*Surface & Utilities*)**: *Loft*, *Upright Sweep/Pipe*, *Shell/3D Offset*, *Helix*, *3-Point Mirror*, *Parametric Array*, dan *Auto-Sanitizer*.

---

## 2. Hasil Audit Nyata (7 Temuan Kritis Ekosistem + 8 Audit Geometri)

### A. 7 Temuan Audit Terhadap Sistem Nyata
1. **Jalur MCP & Kepemilikan Undo**: `Plugin-MCP-Sket` sudah memiliki bridge `127.0.0.1` (batas pesan 1 MB, batas waktu 30 detik) dan `Registry` pembungkus Undo otomatis. `CadOps` wajib memakai antrean resmi `$BIMA_SKETCHUP_MCP_REGISTRY_QUEUE`, mengirim ringkasan ringan (< 64 KB), dan memakai `manage_operation: false` saat dipanggil dari MCP Hub agar `Ctrl+Z` tetap tunggal dan bersih.
2. **Anti-Lock Windows & Batas Audit 1 MB**: Memuat `.dll` langsung via `Fiddle` di Windows mengunci berkas sehingga `install_local.py` dan hot-reload gagal menimpa berkas, serta biner > 1 MB melanggar aturan `.bima/audit.json`. Solusi: repositori hanya menyimpan **sumber Rust** (`native/cadops_kernel/`), sedangkan biner dirakit saat packaging `.rbz` dan dijalankan lewat proses pembantu lokal atau salinan bayangan `%TEMP%` (isolasi anti-crash bagi SketchUp).
3. **Lisensi & Toolchain Rust**: Modul CGAL *Straight Skeleton* dan *Alpha Wrap* berlisensi GPL v3, sedangkan mesin ini belum memiliki `cmake` atau MSVC `cl.exe`, namun **Rust 1.97.0 (`rustc`/`cargo`)** sudah terpasang siap pakai. Solusi: gunakan 100% crate murni Rust berlisensi MIT/Apache-2.0 (`robust`, `parry3d`, kernel CSG + *Fast Winding Number* murni Rust).
4. **Kontrak Nyata Lintas Plugin**:
   - `pulgin-namer`: bertanggung jawab atas penamaan hierarki, kesehatan model dasar, dan visibilitas. `CadOps` berfokus pada perbaikan jaring 3D & operasi CAD tanpa tumpang-tindih.
   - `plugin-BOM`: membaca atribut kamus **`bima_bom`** (bukan `EcoCAD_Meta`). `CadOps` mengunci `raw_stock_bounds_mm` di `EcoCAD_Meta` sekaligus membaca indikator `bima_bom`.
   - `plugin-JoinCreate`: memakai kamus **`JoineryStudio_Meta`**. `CadOps` mendeteksi keberadaan sambungan dan menampilkan peringatan kuning sebelum part ditekuk atau dipingul.
   - `stress simualasi`: belum tersedia di workspace saat ini; antarmuka publik `Bima::CadOps::API` disiapkan agar siap dihubungkan kapan saja.
5. **Ruang Kerja Skala Aman 100x & Serat Kayu**: Menskalakan definisi komponen secara langsung berisiko mengganggu salinan kembar dan observer plugin lain. Solusi: seluruh operasi mikro dijalankan dalam grup sandbox sementara (`with_scaled_sandbox`) dengan blok `ensure` pembersih, melepas kurva sebelum deformasi, dan memelihara koordinat UV kayu.
6. **Deteksi Kemampuan Lintas Versi SketchUp**: `Sketchup::Procedure` baru tersedia di SketchUp 2027, `Sketchup::Overlay` di 2023+, dan `Sketchup::EntitiesBuilder` di 2022+. Seluruh fitur wajib memeriksa ketersediaan API secara dinamis (`capabilities`) dan turun mulus ke fallback pada versi lama.
7. **Standar Pengujian Ekosistem**: Menggunakan 5 lapis pengujian nyata yang terbukti berjalan di lingkungan ini: unit test Minitest Ruby offline, `cargo test` Rust, `node --check` + Playwright panel smoke di Edge/Chromium, `unittest` Python untuk `.rbz` & rollback installer, serta skrip uji native terisolasi (`tests/sketchup/run_native.ps1`).

### B. 8 Keputusan Audit Geometri (Ringkasan)
1. **Boolean 2-Tier**: Tier-1 Ruby ringan + Tier-2 Rust murni (*Fast Winding Number* + predikat eksak Shewchuk + voxel/grid wrap cadangan).
2. **Pemisahan Engine Native**: Biner Rust terpisah/terisolasi agar bebas ketergantungan ABI Ruby dan aman terhadap hot-reload Windows.
3. **EntitiesBuilder Utama**: `Sketchup::EntitiesBuilder` untuk SU 2022+ dengan fallback otomatis ke `add_face` / `PolygonMesh`.
4. **Pipeline Bevel 4-Tahap**: Klasifikasi rusuk -> Clamp Overlap + Pre-Flight -> Corner Patching -> Sandbox Scale 100x.
5. **Loft & Sweep**: Centripetal Catmull-Rom ($\alpha = 0.5$) + Rotation Minimizing Frame (*Double Reflection*).
6. **3D Shell**: *Plane-Intersection Vertex Offset* + deteksi *self-intersection*.
7. **Semantic Topological Selector**: Seleksi rusuk/bidang di ruang lokal (`definition.bounds`) + `InstancePath#persistent_id_path`.
8. **Toleransi & Keamanan**: Pembungkus skala 100x terisolasi, pelindung `make_unique` eksplisit untuk komponen kembar, dan pelestarian `raw_stock_bounds_mm`.

---

## 3. Pengembangan Fitur Praktis Bengkel & Furnitur

1. **Preset Cepat Furnitur**: Tombol 1-klik untuk Fillet R2 / R3 / R5 mm, Chamfer 1,5 / 3 mm, dan Taper Kaki 5° / 8°.
2. **Indikator Pra-Eksekusi & Tombol "Pakai Ukuran Aman"**: Validasi batas ketebalan sebelum dijalankan; jika melebihi batas aman (`0.45 x ketebalan minimum`), tampilkan peringatan merah + saran ukuran maksimum dengan tombol penyesuaian 1-klik.
3. **Pelindung Komponen Kembar**: Saat target berbagi definisi dengan salinan lain (`instance_count > 1`), wajib pilih kebijakan `unique` (jadikan unik) atau `shared` (ubah semua salinan) sebelum memodifikasi geometri.
4. **Kunci Bahan Baku BOM & Pengawas Sambungan**: Mengunci `raw_stock_bounds_mm` sebelum perubahan bentuk dan memberi peringatan bila target memiliki data `JoineryStudio_Meta`.

---

## 4. Arsitektur Sistem 5 Lapis & Metadata `EcoCAD_Meta`

- **Lapis 1 (Antarmuka & Orkestrasi)**: Panel `UI::HtmlDialog` bergaya Apple *Liquid Glass*, alat viewport, API Ruby publik `Bima::CadOps::API`, dan `EcosystemBridge` (`cadops_studio`).
- **Lapis 2 (Resolver, Transaksi & Pengaman)**: `InstanceResolver`, `MetadataManager`, `TransactionGuard`, `PreflightValidator`, `MeshSanitizer`.
- **Lapis 3 (Engine CAD Modular)**: Boolean, Deformasi, Bevel 2D/3D, Permukaan, Utilitas.
- **Lapis 4 (Kernel Eksekusi)**: Tier-1 Ruby (`EntitiesBuilder` / `GeometryWriter`) dan Tier-2 Rust (`native/cadops_kernel` di Tahap 2+).
- **Lapis 5 (Model SketchUp & Metadata)**: Atribut persisten `EcoCAD_Meta` (`raw_stock_bounds_mm`, `raw_stock_locked`, `dominant_material`, `operations_history`), serta pembacaan silang `bima_bom` dan `JoineryStudio_Meta`.

---

## 5. Roadmap 5 Tahap

| Tahap | Versi | Ruang Lingkup | Kriteria Selesai |
| --- | --- | --- | --- |
| **Tahap 1** | `0.1.0` | Fondasi, templat repo, `InstanceResolver`, `SemanticSelector`, `MetadataManager`, `TransactionGuard` (100x sandbox), `GeometryWriter`, `PreflightValidator`, `MeshSanitizer`, panel gaya Apple 5 tab, `EcosystemBridge` (6 tool), paket `.rbz`. | Seluruh uji Ruby, JS, Python, Playwright panel smoke hijau; `CadOps-Studio-0.1.0.rbz` terverifikasi. |
| **Tahap 2** | `0.2.0` | Smart Boolean 2-Tier (Ruby + kernel murni Rust anti-lock Windows), Mode Solid/Non-Solid/Sheet-Cut, Recursive Nested, Component-Safe, Live Wireframe Cutter. | Uji potong non-solid, berlubang, skala mm, dan nested component lulus 100%. |
| **Tahap 3** | `0.3.0` | Taper, Bend (+ auto-subdivide & kunci UV), Twist, Shear, Box Stretch, FFD; 2D Fillet/Chamfer/Offset; 3D Bevel/Fillet 4-tahap + Live Procedure (SU 2027). | Deformasi menjaga UV & BOM; Fillet 2 mm pada sudut 3 rusuk bebas lubang. |
| **Tahap 4** | `0.4.0` | Loft (Centripetal Catmull-Rom), Upright Pipe (RMF), 3D Shell, Helix, 3-Point Mirror, Parametric Array, Overlay pratinjau tanpa ubah model saat drag. | Pratinjau viewport mulus; pipa vertikal bebas pelintiran. |
| **Tahap 5** | `1.0.0` | `cad_batch_execute` atomik + self-correcting error contract penuh & uji ujung-ke-ujung 6 plugin (`Plugin-MCP-Sket`, `pulgin-namer`, `plugin-JoinCreate`, `plugin-BOM`, `plugin-palleteGen`, `plugin-CadOps`). | Skenario multi-langkah AI lewat MCP Hub lulus deterministik dan pulih mandiri. |
