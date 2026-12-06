# EcoDraft — Cetak Biru Arsitektur & Spesifikasi Drafting Lengkap (Ruby + Rust)

**Peran sistem:** Papan gambar kerja 2D berstandar CAD lengkap pendamping SketchUp Desktop (pengganti SketchUp LayOut) di dalam ekosistem `Plugin-MCP-Sket`.
**Fondasi teknis:** Ruby (jembatan model SketchUp, pembaca 4 kamus metadata, jendela `UI::HtmlDialog` bergaya **Apple kaca cair**, dan Hub MCP) + Rust (mesin proyeksi 3D→2D, potongan bidang, penghilangan garis terhalang, arsiran otomatis, skala anotatif, OSNAP R-Tree, kernel edit 2D, jangkar dimensi anti-putus, dan pengekspor PDF/DXF/SVG/PNG).

---

## 1. Ringkasan Eksekutif & Posisi Sistem

`EcoDraft` menggabungkan ketelitian papan gambar teknik 2D berstandar industri dengan sinkronisasi langsung ke model 3D SketchUp serta seluruh metadata konstruksi ekosistem (`Namer`, `Joinery Studio`, `BOM Workshop`, dan `CadOps`).

| Dimensi | SketchUp LayOut | Rancangan Awal (Kompleks) | EcoDraft Revisi (Lengkap, Ramping, & Efisien) |
| --- | --- | --- | --- |
| **Wadah Tampilan** | Aplikasi terpisah, lambat pada model padat | Aplikasi desktop baru (`Tauri v2` / `wgpu` + `egui`) | **`UI::HtmlDialog` Chromium SketchUp 2027** (proses terpisah berakselerasi GPU, bebas digeser ke monitor kedua, kanvas `60–120 FPS`, gaya **Apple kaca cair** terang & gelap) |
| **Struktur Backend Rust** | Tidak ada | 8 crate terpisah (`draft-*`) | **1 crate Rust** (`native/backend`) dengan modul internal rapi per domain |
| **Jalur Komunikasi & MCP** | Tidak ada | Named Pipe/daemon + peladen RPC kedua | **Worker lokal terverifikasi `SHA-256`** + **stopkontak resmi Hub MCP** (`$BIMA_SKETCHUP_MCP_REGISTRY_QUEUE`) |
| **Integrasi Metadata** | Tidak membaca metadata bengkel | Mengira semua pengaya memakai `EcoCAD_Meta` | **Pembaca gabungan 4 kamus nyata** (`EcoCAD_Meta`, `bima_bom`, `JoineryStudio_Meta`, `pulgin_namer`) |
| **Kelengkapan Drafting 2D** | Terbatas (tanpa skala anotatif/CAD penuh) | Rencana besar tanpa rincian standar kertas, proyeksi, & simbol produksi | **Standar ISO lengkap**: skala ISO 5455 & anotatif, proyeksi sudut ke-1 & ke-3, potongan penuh/setengah/bertingkat/lokal/pemendek, dimensi koordinat/3-lapis/toleransi, simbol kayu/engsel/arsitektur, & profil cetak |
| **Paket Pemasangan** | Aplikasi terpasang terpisah | Installer desktop + `.rbz` terpisah | **1 paket `.rbz` mandiri** sesuai [Kontrak Ekosistem](../../../docs/ECOSYSTEM-PLUGIN-CONTRACT.md) |

---

## 2. Enam Penyederhanaan Arsitektur Tanpa Mengurangi Kualitas

1. **Tampilan memakai `UI::HtmlDialog` bergaya Apple kaca cair (bukan `Tauri v2` / `wgpu` terpisah):**
   - Di SketchUp Desktop 2027, `UI::HtmlDialog` berjalan di proses Chromium terpisah (`sketchup_webhelper.exe`) dengan akselerasi GPU, mendukung kanvas 2D/WebGL2 `60–120 FPS`, dan jendelanya bebas dipindahkan ke monitor kedua tanpa memblokir viewport 3D SketchUp.
   - Estetika mengikuti standar ekosistem di [DESIGN.md](../../../DESIGN.md) (kaca cair Apple, mode gelap & terang, tipografi angka tabular, kontras tinggi, patuh *Reduced Motion*).
2. **Satu crate Rust bermodul rapi (bukan 8 crate terpisah):**
   - Seluruh mesin berat berada di `native/backend/` dengan pemisahan berkas per domain (`scene3d.rs`, `hlr.rs`, `doc.rs`, `cad2d.rs`, `dim_engine.rs`, `export_pdf.rs`, `export_dxf.rs`). Kompilasi cepat, uji cukup `cargo test --locked`, dan otomatis ikut teruji di `scripts/dev_check.py`.
3. **Satu jalur pekerja lokal + stopkontak resmi Hub MCP (tanpa Named Pipe atau peladen RPC kedua):**
   - Ruby mengekstrak snapshot model di main thread, menjalankan worker `ecodraft-backend.exe` secara terisolasi berbatas waktu dengan cek `SHA-256`, dan memantau proses tanpa membekukan SketchUp.
   - Semua alat AI memakai antrean resmi `$BIMA_SKETCHUP_MCP_REGISTRY_QUEUE` sehingga kunci **Hanya lihat** dan **1 langkah Undo** selalu terjaga. Paket biner `Array#pack` baru ditambahkan jika uji beban nyata pada `> 50.000` segitiga menunjukkan serialisasi menjadi penghambat.
4. **Pembaca gabungan 4 kamus metadata nyata tanpa membongkar pengaya lama:**
   - Tiap pengaya ekosistem menyimpan atribut di kamusnya sendiri: `EcoCAD_Meta` (`CadOps`), `bima_bom` (`BOM Workshop`), `JoineryStudio_Meta` (`Joinery Studio`), dan `pulgin_namer` (`Sket Namer`).
   - `EcoDraft` menyediakan satu pembaca gabungan baca-saja untuk menyatukan nama bagian, kelas material, arah serat, kode BOM, pelapis tepi, dan titik sambungan tanpa mengubah kode empat pengaya tersebut.
5. **Ketergantungan pustaka Rust hemat per tahap:**
   - **Ekspor Clean DXF** ditulis dengan pembentuk teks DXF murni yang ringan (mengikuti pola bersih di [dxf_25d_exporter.rb](../../joinery/src/joinery_studio/exporters/dxf_25d_exporter.rb)) untuk menghasilkan `ARC`, `CIRCLE`, `LINE`, `LWPOLYLINE`, dan tabel `LAYER` sejati.
   - **Ekspor Vector PDF** memakai satu pustaka Rust matang (`pdf-writer` atau `krilla`), bukan keduanya.
   - **Geometri & Edit 2D** menggunakan BVH 3D ringkas + `i_overlay` sejak M1, sedangkan `rstar`, `cavalier_contours`, dan `kurbo` masuk di M2/M3.
6. **Urutan pengiriman bertahap berorientasi manfaat cepat:**
   - **M1** langsung menghadirkan inti pengganti LayOut (proyeksi 3D→2D, skala ISO, potongan, garis terhalang, arsiran material, kop gambar, dan ekspor PDF/DXF/SVG/PNG) sebelum fitur kanvas & edit 2D interaktif penuh di **M2–M3**.

---

## 3. Arsitektur Inti & Pembagian Tanggung Jawab

```mermaid
flowchart LR
  SU["SketchUp Desktop + Ruby Bridge"] -->|"Snapshot model mm + 4 kamus metadata"| WK["Worker Rust (native/backend)"]
  WK -->|"Vektor HLR, arsiran, dimensi, ekspor PDF/DXF/SVG/PNG"| SU
  SU -->|"Tampilan papan kerja & inspektor"| UI["UI::HtmlDialog (Apple Kaca Cair)"]
  MCP["Hub SketchUp MCP"] <-->|"list_ecosystem_plugins / call_plugin_tool"| SU
```

| Lapisan | Lokasi di `plugins/ecodraft/` | Tanggung Jawab | Batasan Keras |
| --- | --- | --- | --- |
| **SketchUp Bridge (Ruby)** | `src/ecodraft/` | Ekstraksi mesh ter-triangulasi, rusuk, `Sketchup::ArcCurve`, `SectionPlane`, `persistent_id`, 4 kamus metadata, konversi inci→mm (`× 25.4`), pembalikan winding komponen cermin (`determinant < 0`), penyimpanan berkas proyek `.ecodraft`, dan *highlight* balik 3D. | Akses SketchUp API wajib di main thread; dilarang menghitung HLR/geometri berat di Ruby; alat tulis MCP wajib menyerahkan Undo ke Hub. |
| **Kernel Geometri (Rust)** | `native/backend/` | BVH 3D, proyeksi sudut ke-1/ke-3, pemotongan `SectionPlane` (penuh/setengah/bertingkat/lokal), HLR paralel, penghapus *coplanar seam*, poligon tertutup & arsiran, skala anotatif, dokumen multi-lembar, OSNAP R-Tree, kernel edit 2D, jangkar `AnchorRef`, serta penulis PDF/DXF/SVG. | Semua hitungan internal mutlak dalam milimeter (`f64`, epsilon $10^{-4}\text{ mm}$); validasi batas input ketat; dilarang memakai `.unwrap()` di kode produksi. |
| **Antarmuka Papan 2D** | `src/ecodraft/ui/` *(M1+)* | Jendela papan gambar `UI::HtmlDialog` bergaya **Apple kaca cair** (mode gelap/terang, kanvas 2D berakselerasi GPU, penggaris tepi mm, pratinjau ketebalan garis, *Command Bar*, dan inspektor kontekstual). | Tidak menyimpan logika CAD berat; seluruh hitungan presisi berasal dari Rust/Ruby. |

---

## 4. Spesifikasi Drafting Lengkap (Standar CAD & Gambar Kerja)

### 4.1 Sistem Skala, Skala Anotatif, & Satuan Kerja (ISO 5455)
- **Skala independen per viewport:** Setiap bingkai pandangan (*viewport*) pada satu lembar kertas dapat memiliki skala sendiri tanpa mengubah ukuran model 3D asli:
  - **Skala pembesaran (Detail):** `2:1`, `5:1`, `10:1`
  - **Skala penuh:** `1:1` (khusus cetakan mal potong CNC / pola 1:1)
  - **Skala pengecilan furnitur & produk:** `1:2`, `1:5`, `1:10`, `1:15`, `1:20`, `1:25`
  - **Skala pengecilan interior & arsitektur:** `1:50`, `1:75`, `1:100`, `1:200`, `1:500`
  - **Skala kustom bebas** (misalnya `1:12` atau `3:5`) dan tombol **Pas ke Bingkai (*Fit to Frame*)** yang otomatis memilih skala standar ISO terdekat.
  - **Kunci skala viewport:** Mencegah perubahan skala tidak sengaja saat pengguna menggeser atau membesar-kecilkan tampilan kerja.
- **Skala Anotatif (*Annotative Scaling*):**
  - Ukuran teks dimensi, label notasi, tinggi panah, jarak garis bantu, pola garis putus-putus, dan kerapatan arsiran **didefinisikan dalam milimeter kertas cetak** (misalnya tinggi teks `2,5 mm`, panjang panah `2,5 mm`), lalu disesuaikan otomatis pada layar sesuai skala viewport agar tampak seragam di lembar `1:20` maupun kotak detail `1:2`.
- **Batang Skala Grafis (*Scale Bar*):** Elemen batang skala metrik yang tertaut otomatis ke skala viewport pilihan (ikut berubah saat skala diubah).
- **Pengaturan Satuan & Format Angka:** Pilihan satuan tampilan (`mm`, `cm`, `m`, `inci` atau satuan ganda `mm [inci]`), ketelitian desimal (`0`, `0,0`, `0,00`, `0,000`), pemisah desimal koma/titik, serta opsi menyembunyikan angka nol di belakang koma.

### 4.2 Pengaturan Kertas, Multi-Lembar Master, Kop Gambar & Revisi
- **Ukuran Kertas Standar & Kustom:** `A4`, `A3`, `A2`, `A1`, `A0` (orientasi *Portrait* dan *Landscape*) serta ukuran kertas bebas dalam mm.
- **Tata Letak Bingkai Cetak:** Pengaturan margin cetak aman (kiri/atas/kanan/bawah, termasuk ruang jilid 20 mm), garis tepi otomatis, zona kisi referensi tepi (`A–F` vertikal, `1–8` horizontal) untuk memudahkan pencarian detail di gambar besar, dan tanda lipat kertas (*folding marks*) untuk A2–A0.
- **Lembar Induk (*Master Sheet* / Lapisan Bersama):** Elemen kop gambar, logo, garis tepi, dan catatan standar perusahaan yang dibagi otomatis ke seluruh halaman, sambil tetap bisa dikecualikan pada halaman sampul/khusus.
- **Kop Gambar Dinamis Bervariabel:**
  - Mengisi otomatis kolom kop dari metadata proyek dan halaman: `{{project_name}}`, `{{sheet_no}}`, `{{total_sheets}}`, `{{sheet_title}}`, `{{scale_summary}}`, `{{projection_symbol}}`, `{{date}}`, `{{revision}}`, `{{drawn_by}}`, `{{checked_by}}`, dan `{{client}}`.
  - Mendukung pengubahan nama, duplikasi, penataan ulang urutan halaman, dan penomoran ulang otomatis seluruh halaman.
- **Awan Revisi (`REVCLOUD`) & Tabel Riwayat Revisi:** Alat menggambar awan revisi di sekitar bagian gambar yang berubah, tertaut ke baris revisi (`Rev A`, `Rev B`, tanggal, ringkasan perubahan, oleh siapa) pada kop gambar.
- **Preset Lembar Kerja Siap Pakai:**
  1. *Furnitur Standar A3* (Tampak Depan, Samping, Atas, Isometri).
  2. *Potongan & Detail Sambungan A3* (Potongan A-A/B-B berarsir + 2–3 kotak detail `1:2`).
  3. *Produksi & Daftar Potong A4/A3* (Pandangan berbalon nomor + tabel BOM langsung + pola `1:1` bila muat).
  4. *Interior / Ruang A3–A1* (Denah `1:50`/`1:100` + tampak dinding + elevasi).

### 4.3 Proyeksi Standar, Jenis Pandangan, Potongan, & Pemendek
- **Standar Proyeksi Ortografis:** Dapat dipilih per proyek atau per lembar antara **Proyeksi Sudut Ketiga (*Third-Angle*, Amerika/ANSI)** dan **Proyeksi Sudut Pertama (*First-Angle*, Eropa/ISO)**, lengkap dengan simbol proyeksi kerucut otomatis di dalam kop gambar.
- **Pandangan Ortografis Terkunci (*Aligned Views*) & Pembantu (*Auxiliary View*):**
  - Menghasilkan tampak Depan, Belakang, Kiri, Kanan, Atas, dan Bawah dari satu pandangan induk dengan penjajaran sejajar yang tetap terkunci saat digeser.
  - **Pandangan Pembantu (*Auxiliary View*):** Proyeksi tegak lurus terhadap bidang miring tertentu (misalnya kaki meja miring atau atap miring) agar panjang dan sudut aslinya terbaca benar.
- **Pandangan 3D & Mode Tampil Viewport:**
  - Mendukung pandangan Isometri, Aksonometri, Perspektif, dan **Pandangan Ledakan (*Exploded View*)** dengan jarak ledakan teratur per komponen beserta garis jejak sumbu (*explode trail lines*).
  - **Mode Render Viewport:** `Vector Linework` (garis tajam murni), `Shaded` (warna/tekstur datar cepat), `Hybrid` (isi warna datar dengan garis tepi vektor HLR tajam di atasnya), serta sakelar tampil/sembunyi garis putus-putus terhalang (`HIDDEN`).
- **Jenis Potongan Lengkap & Pemendek Batang:**
  - **Potongan Penuh (`Full Section`):** Memotong seluruh benda mengikuti satu bidang `SectionPlane` atau garis potong bebas `A–A`.
  - **Potongan Setengah (`Half Section`):** Menampilkan separuh tampak luar dan separuh potongan dalam untuk benda simetris.
  - **Potongan Bertingkat / Berbelok (`Offset / Stepped Section`):** Garis potong berbelok melewati beberapa fitur penting (misalnya lubang engsel dan rel laci) dalam satu gambar potongan.
  - **Potongan Lokal (`Broken-Out Section`):** Memotong hanya di area batas poligon tertentu untuk memperlihatkan konstruksi dalam tanpa membelah seluruh objek.
  - **Garis Putus Pemendek (`Break View`):** Memotong bagian tengah benda panjang yang seragam (misalnya kaki meja 2,4 m atau rel panjang) dengan garis zig-zag/gelombang standar CAD sehingga muat di kertas skala besar tanpa memotong angka dimensi aslinya.
  - **Kotak Detail (`Detail Viewport`):** Mengambil lingkaran atau persegi pembesaran (`1:2`, `1:5`, `2:1`) dari bagian gambar utama dengan label otomatis (`DETAIL A — SKALA 1:2`).
  - **Pengecualian Arsiran Komponen Keras (*Hardware*):** Sekrup, baut, dowel logam, dan engsel yang dikenali lewat metadata `Joinery`/`Namer` dapat dipilih untuk tetap digambar utuh (tidak diarsir terbelah) saat terkena bidang potong sesuai kaidah gambar teknik ISO.

### 4.4 Sistem Dimensi Lengkap, Gaya Dimensi, & Jangkar Anti-Putus
- **Jenis Dimensi Lengkap:**
  - **Linier (`DLI`):** Horizontal dan vertikal terkunci sumbu kertas.
  - **Sejajar Miring (`DAL`):** Mengukur jarak sejajar bidang/rusuk miring.
  - **Berantai (`DCO` / Continue):** Menyambung berderet rapi sejajar satu baris.
  - **Bertingkat dari Patokan (`DBA` / Baseline):** Mengukur bertingkat dari satu titik nol tepi papan dengan jarak baris otomatis.
  - **Koordinat Titik Bor (`DOR` / Ordinate):** Mengukur posisi `X` dan `Y` tiap lubang bor/sambungan dari satu sudut patokan `(0, 0)` papan tanpa garis panah yang menumpuk.
  - **Sudut (`DAN`):** Mengukur sudut antara dua garis atau busur.
  - **Jari-jari (`DRA`), Diameter (`DDI`), & Panjang Busur (`DAR`):** Tersambung langsung ke data `ArcCurve` asli.
  - **Dimensi Otomatis 3-Lapis Anti-Tabrak:** Satu klik menghasilkan 3 lapis ukuran rapi pada tampak furnitur (Lapis 1: posisi lubang/sambungan, Lapis 2: ukuran tiap komponen, Lapis 3: ukuran total luar) dengan pergeseran otomatis bila teks terlalu rapat.
- **Manajer Gaya Dimensi (*Dimension Style*):**
  - Pilihan ujung garis: Panah tertutup tajam (ISO), garis miring arsitektur (*architectural tick* `45°`), titik solid, atau panah terbuka.
  - Pengaturan tinggi teks, celah garis ukur, perpanjangan garis bantu (*extension line*), posisi teks (di atas garis / memotong garis / keluar otomatis saat sempit dengan garis penunjuk).
  - Dukungan awalan/akhiran standar manufaktur (`Ø`, `R`, `±`, `TYP`, `2×`, kedalaman bor `↧`, tembus `THRU`, *countersink* `⌵`) serta toleransi manufaktur (`±0,2 mm` atau batas atas/bawah `+0,1 / -0,0`).
- **Jangkar Topologi Anti-Putus (`AnchorRef`):**
  - Setiap dimensi dan balon diikat ke `(group_pid, entity_pid)` + `AnchorRole` (`StartPoint`, `EndPoint`, `MidPoint`, `ArcCenter`, `JointOrigin`) + sidik jari cadangan `fallback_sig` (`part_id` + normal terkuantisasi + rasio pusat massa).
  - Status pemulihan saat sinkronisasi 3D: **`Bound`** (terhitung ulang otomatis), **`ReboundViaFallback`** (ID berubah pasca *Explode* tapi tertaut ulang otomatis), atau **`Detached`** (geometri 3D dihapus; dimensi bertahan dengan tanda peringatan kuning agar diperiksa).

```rust
#[derive(Clone, Debug)]
pub enum AnchorRole {
    StartPoint,
    EndPoint,
    MidPoint,
    ArcCenter,
    JointOrigin { joint_id: String },
}

#[derive(Clone, Debug)]
pub enum AnchorStatus {
    Bound,
    ReboundViaFallback,
    Detached,
}

#[derive(Clone, Debug)]
pub struct AnchorRef {
    pub viewport_id: ViewportId,
    pub group_pid: u64,
    pub entity_pid: u64,
    pub role: AnchorRole,
    pub fallback_sig: u64,
    pub cached_pos_mm: [f64; 2],
    pub status: AnchorStatus,
}
```

### 4.5 Notasi, Simbol Gambar Teknik, & Pustaka Simbol (*Scrapbook*)
- **Penunjuk Keterangan (`ML` Multileader) & Balon Nomor (`Balloon`):**
  - Menarik otomatis nama part, material, ketebalan, dan kode BOM (`bom_code`) dari 4 kamus metadata.
  - Penjajaran otomatis baris balon nomor (*Magnetic Leader Alignment*) agar rapi lurus sejajar tepi gambar.
- **Simbol Khusus Furnitur & Interior/Arsitektur Bawaan:**
  - **Panah Arah Serat Kayu (*Grain Direction*):** Otomatis muncul mengikuti `grain_axis` pada material kayu/HPL.
  - **Tanda Pelapis Tepi (*Edging / Edge-Banding*):** Simbol tepi tipis/tebal (misalnya segitiga/garis rangkap untuk PVC `0,4 mm`, `1 mm`, `2 mm`) pada sisi panel yang dilapis.
  - **Simbol Engsel & Arah Buka Pintu/Laci:** Garis putus-putus engsel standar gambar kerja furnitur/arsitektur dan panah geser pintu/laci.
  - **Simbol Gambar Teknik Umum:** Penanda garis potong `A–A` dengan panah arah pandang, penanda elevasi ketinggian (`+0.00` / `+750`), gelembung sumbu struktur (*grid bubble* `1, 2, A, B`), simbol arah utara, dan tanda kehalusan/finishing permukaan.
- **Pustaka Simbol (*Scrapbook*) 2D:** Panel simbol siap seret-lepas untuk menyimpan blok 2D buatan sendiri (logo bengkel, detail sekrup standar, figur skala manusia/kursi).

### 4.6 Alat Gambar & Ubah 2D, Bantuan Presisi, & Penyimpanan Dokumen
- **Bantuan Presisi Menggambar:**
  - **OSNAP R-Tree (`F3`)** berkecepatan `< 1 ms` dengan radius tangkap adaptif terhadap zoom ($r_{\text{hit}} = 10\text{ px} / \text{zoom}_{\text{px/mm}}$): `Endpoint`, `Midpoint`, `Center`, `Intersection`, `Apparent Intersection`, `Perpendicular`, `Tangent`, `Quadrant`, `Node` (titik pusat sambungan), `Nearest`, dan garis bantu perpanjangan (`Extension` / `Object Snap Tracking`).
  - **`Ortho` (`F8`)**, **`Polar Tracking` (`F10`)** dengan sudut kelipatan kustom (`15°`, `30°`, `45°`, `90°`), **`Grid & Snap` (`F7`/`F9`)**.
  - **Input Dinamis & Kalkulator Rumus Langsung:** Mendukung koordinat relatif (`@Lebar,Tinggi`), polar (`@Panjang<Sudut`), maupun rumus cepat di kolom ketik (misalnya `1200/3` atau `600-18*2`).
- **Alat Gambar 2D & Anotasi:**
  - `L` (Line), `PL` (Polyline bersegmen lurus & busur/`bulge`), `XL` (Construction Line / Garis Bantu Tak Terbatas), `REC` (Rectangle `@W,H`), `POL` (Polygon beraturan), `C` (Circle Radius/Diameter/2P/3P), `A` (Arc 3-titik/Center-Start-End), `EL` (Ellipse), `SPL` (Spline mulus), `REVCLOUD` (Awan Revisi), Teks 1-baris & Paragraf berpemformatan, serta Tabel Bebas + **Tabel BOM Hidup** (otomatis menghitung jumlah dan ukuran).
- **Alat Ubah & Inspeksi 2D:**
  - `M` (Move), `CO` (Copy), `RO` (Rotate), `SC` (Scale faktor atau referensi), `MI` (Mirror), `TR` (Trim), `EX` (Extend), `O` (Offset sejajar & lengkung via `cavalier_contours`), `F` (Fillet radius `0` untuk menyambung sudut tajam maupun radius `R`), `CHA` (Chamfer), `AR` (Array persegi & melingkar), `S` (Stretch / Regang area), `X` (Explode) & `J` (Join), `DI` (Ukur Jarak & Sudut cepat) & `AA` (Hitung Luas & Keliling), serta **Blok 2D (*Group/Block*)** yang bisa disunting ulang tanpa memecah.
- **Kontrol Kenyamanan Kerja & Penyimpanan Mandiri (`.ecodraft`):**
  - Penggaris tepi kertas (`Ruler` dalam mm) + garis bantu tarik (*guides*), sakelar pratinjau ketebalan garis nyata (**`LWT` / *Lineweight Preview***), penyorotan dua arah (klik part di 2D menyorot objeknya di SketchUp 3D dan sebaliknya), serta riwayat **Undo/Redo** mandiri penuh di papan 2D.
  - **Format Simpan Proyek (`.ecodraft`):** Berkas proyek ringan (JSON terkemas) yang menyimpan seluruh lembar, skala viewport, jangkar `AnchorRef`, dimensi, blok 2D, dan riwayat revisi terhubung ke `.skp` tanpa mengotori berkas model SketchUp asli.

---

## 5. Standar Lapisan, Pustaka Arsiran Material, & Profil Cetak

### 5.1 Sepuluh Lapisan Standar & Kontrol Lapisan

Setiap lapisan memiliki kontrol tampil/sembunyi, kunci, warna layar, warna cetak, tipe garis, dan ketebalan plot dalam milimeter:

| Nama Lapisan | Sumber Otomatis | Ketebalan Plot (mm) | Tipe Garis |
| --- | --- | --- | --- |
| `00_BORDER` | Kop gambar, zona tepi, & garis batas kertas | `0.50` / `0.25` | Continuous |
| `01_CUT` | Garis irisan `SectionPlane` | `0.35` | Continuous |
| `02_VISIBLE` | Rusuk tampak depan hasil HLR | `0.18` | Continuous |
| `03_HIDDEN` | Rusuk terhalang hasil HLR | `0.10` | Dashed (`3 mm / 1,5 mm`) |
| `04_CENTER` | Sumbu busur & sumbu bor `Joinery` | `0.10` | Centerline (`Long-Short`) |
| `05_HATCH` | Pola arsiran otomatis berbasis material | `0.08` | Continuous |
| `06_DIM` | Garis & teks dimensi berjangkar | `0.13` | Continuous |
| `07_ANNO` | Balon BOM, multileader, simbol serat/engsel, catatan | `0.18` | Continuous |
| `08_DETAIL` | Lingkaran & tanda referensi detail serta `Break View` | `0.25` | Phantom / Dashed |
| `99_DEFPOINTS` | Garis bantu `XL`, bingkai viewport tanpa garis, catatan internal (**tidak ikut tercetak/ekspor**) | `0.00` *(Non-Plot)* | Dotted |

### 5.2 Pustaka Pola Arsiran Material (*Auto-Hatching*)
Terhubung otomatis ke `material_class` dari 4 kamus metadata maupun dipilih manual untuk arsiran batas tertutup (`H`):
- Kayu solid potong melintang (*end grain* — garis lengkung serat tahunan)
- Kayu solid potong membujur (*long grain* — garis sejajar arah serat)
- Multipleks / *Plywood* (garis lapis silang bergantian)
- MDF / HMR / *Particle Board* (pola titik-titik rapat + diagonal halus)
- Baja / Besi (garis miring `45°` tunggal)
- Aluminium / Logam non-besi (garis miring `45°` berpasangan)
- Kaca / Akrilik (garis miring pendek terputus khas kaca)
- Busa / Kain pelapis / Jok (pola gelombang/silang lembut)
- Beton / Semen, Batu Bata, Isolasi / Karet, dan Isian Warna Solid/Transparan (*Solid Fill*).

### 5.3 Profil Cetak (*Plot Style*) & Ekspor Multi-Format (`export_pdf` / `export_dxf` / `SVG` / `PNG`)
- **Profil Cetak (*Plot Style*):**
  1. **Monokrom Teknis (`Monochrome.ctb`):** Seluruh garis kerja tercetak hitam pekat sesuai ketebalan mm tiap lapisan (standar gambar bengkel/cetak laser).
  2. **Skala Abu-Abu (`Grayscale`):** Mengubah warna menjadi tingkat keabuan proporsional.
  3. **Berwarna (`Color`):** Mempertahankan warna lapisan dan warna isian material apa adanya.
- **Format Keluaran:**
  - **Vector PDF:** Konversi eksak mm ke poin PDF ($1\text{ mm} = 2{,}83464567\text{ pt}$), ketebalan garis mm nyata, pola *dash array*, penyematan font yang tetap bisa dicari teksnya, opsi cetak **1 lembar aktif / rentang lembar / semua lembar sekaligus** dalam 1 PDF.
  - **Clean DXF:** Ekspor **Model Space skala `1:1`** (untuk langsung dipakai di AutoCAD, QCAD, dan mesin CNC/CAM) maupun skala kertas, lengkap dengan tabel `LAYER`, `LTYPE`, *lineweight*, serta entitas `ARC` dan `CIRCLE` sejati.
  - **SVG Vektor & PNG Resolusi Tinggi (`300 / 600 DPI`):** Untuk dokumentasi cepat, presentasi klien, atau pratinjau di panel MCP.

---

## 6. Rancangan Tata Letak UI Gaya Apple Kaca Cair (`UI::HtmlDialog`)

Antarmuka papan gambar mengikuti prinsip [DESIGN.md](../../../DESIGN.md) (ringkas, lapang, kaca cair terarah hanya di bilah navigasi/alat & komposer, kontras tinggi di mode terang dan gelap, angka tabular):

```text
┌────────────────────────────────────────────────────────────────────────────┐
│ [EcoDraft]  Lembar: 1/3 ▾  │ [Sync 3D] │ Skala 1:10 ▾ │ Kertas A3 ▾ │ LWT │ Ekspor ▾ │ ◐ │
├──────┬──────────────────────────────────────────────────────┬──────────────┤
│ Rel  │   0    100   200   300   400  (Penggaris mm)         │ Inspektor    │
│ Alat │ ┌──────────────────────────────────────────────────┐ │ Kontekstual  │
│      │ │                                                  │ │              │
│ Kaca │ │                                                  │ │ • Properti   │
│ Cair │ │           Kanvas Kertas & Viewport 2D            │ │ • Skala      │
│      │ │              (Akselerasi GPU 60+ FPS)            │ │ • Lapisan    │
│ • L  │ │                                                  │ │ • Dimensi    │
│ • PL │ │                                                  │ │ • Simbol/BOM │
│ • D  │ │                                                  │ │ • Sambungan  │
│ • TR │ └──────────────────────────────────────────────────┘ │   Joinery    │
├──────┴──────────────────────────────────────────────────────┴──────────────┤
│ Perintah > _                        │ X: 245,0  Y: 120,5 │ OSNAP ORTHO LWT │ Bound 18 │
└────────────────────────────────────────────────────────────────────────────┘
```

- **Bilah Atas Ringkas:** Pemilih lembar, tombol **Sync 3D** dengan indikator status perubahan model SketchUp, pemilih skala & ukuran kertas cepat, sakelar **LWT** (tebal garis nyata), menu **Ekspor** (PDF/DXF/SVG/PNG), dan sakelar tema **Terang / Gelap**.
- **Rel Alat Kiri (Kaca Cair):** Alat pilih, gambar 2D, dimensi, potongan/detail, simbol, dan ubah — ringkas dengan tooltip pintasan keyboard.
- **Kanvas Tengah Lapang:** Penggaris tepi mm, tab lembar cepat di bawah kanvas bila multi-halaman, dan area kerja bersih tanpa menumpuk kartu.
- **Inspektor Kanan Kontekstual (Kaca Cair):** Hanya menampilkan pengaturan yang relevan dengan objek/alat yang sedang dipilih (Viewport → skala/proyeksi/potongan; Dimensi → gaya/toleransi/awalan; Kosong → pengaturan kertas/kop/lapisan).
- **Bilah Perintah & Status Bawah:** Kolom *Command Bar* (`L`, `DLI`, `@100,50`, `1200/3`), pembacaan koordinat langsung berangka tabular, sakelar cepat `OSNAP`, `ORTHO`, `POLAR`, `GRID`, `LWT`, serta jumlah status jangkar (`Bound` / `Detached`).

---

## 7. Integrasi 4 Kamus Metadata & Ekosistem `Plugin-MCP-Sket`

| Pengaya Sumber | Kamus Atribut | Data yang Dibaca `EcoDraft` (Baca-Saja) | Kegunaan Langsung di Gambar Kerja |
| --- | --- | --- | --- |
| **Sket Namer** | `pulgin_namer` | Nama bagian, kategori (`FRAME`, `PANEL`, `HARDWARE`), visibilitas | Pengelompokan lapisan otomatis, label multileader, dan pengecualian arsiran *hardware*. |
| **BOM Workshop** | `bima_bom` | `bom_code`, ukuran bersih, jenis material, jumlah | Tabel BOM langsung di lembar kerja & balon nomor otomatis yang ikut terbarui saat part bertambah. |
| **CadOps Studio** | `EcoCAD_Meta` | `raw_stock_bounds_mm`, `dominant_material`, riwayat operasi | Pola arsiran otomatis (`Auto-Hatch`) & informasi ukuran bahan mentah. |
| **Joinery Studio** | `JoineryStudio_Meta` | `origin_mm`, `axis`, `bore_diameter_mm`, `bore_depth_mm`, jenis sambungan | Garis sumbu bor (`04_CENTER`), satu-klik *Detail Viewport* `1:2`/`1:5`, & dimensi koordinat titik bor (`DOR`). |
| **Hub MCP** | `$BIMA_SKETCHUP_MCP_REGISTRY_QUEUE` | Pemanggilan alat `call_plugin_tool` | AI dapat menyusun draf multi-lembar A3 otomatis, mengatur skala, memasang viewport potongan, dan mengekspor PDF/DXF sambil menghormati kunci **Hanya lihat**. |

---

## 8. Struktur Folder Proyek di Monorepo

```text
plugins/ecodraft/
├── .bima/audit.json              # Daftar berkas wajib untuk audit DEV-INFRA
├── .gitattributes                # Aturan akhir baris LF & biner
├── .gitignore                    # Abaikan dist/, target/, .artifacts/, dan biner .exe
├── AGENTS.md                     # Aturan agen pengembang EcoDraft
├── ARCHITECTURE.md               # Ringkasan arsitektur & kontrak modul
├── README.md                     # Ringkasan penggunaan & perintah bangun/pasang
├── docs/
│   ├── BLUEPRINT.md              # Cetak biru lengkap versi revisi ini
│   └── ROADMAP.md                # Peta jalan Milestone M0–M4 & kriteria uji
├── native/backend/
│   ├── Cargo.toml                # 1 crate Rust dengan modul internal per domain
│   ├── Cargo.lock                # Versi dependensi terkunci
│   └── src/main.rs               # Pintu masuk worker & protokol JSON v1
├── scripts/
│   ├── build_rbz.py              # Kompilasi Rust + kemas .rbz terverifikasi
│   ├── install_local.py          # Pemasangan lokal ke SketchUp Plugins
│   └── package_plugin.py         # Pengemas bersama dengan rollback atomik
├── src/
│   ├── ecodraft.rb               # Loader ekstensi SketchUp (VERSION reload-aman)
│   └── ecodraft/
│       ├── main.rb               # Menu, toolbar, dan siklus hidup pengaya
│       ├── backend.rb            # Runner pekerja Rust + verifikasi SHA-256
│       └── ecosystem_bridge.rb   # Pendaftaran alat ke Hub MCP
└── tests/
    └── README.md                 # Rencana uji unit, kesetaraan, UI, dan ekspor
```

---

## 9. Risiko Teknis & Mitigasi Wajib

| Risiko | Penyebab Akar | Strategi Mitigasi |
| --- | --- | --- |
| **SketchUp macet saat sinkronisasi** | Menghitung HLR atau menunggu socket secara sinkron di main thread Ruby | Semua HLR & ekspor dijalankan di worker Rust; Ruby memantau proses secara non-blocking lewat `UI.start_timer`. |
| **Teks & panah terlalu kecil/besar antar skala** | Ukuran anotasi digambar dalam satuan model 3D bukan mm kertas | Terapkan **Skala Anotatif** sejak model dokumen inti sehingga tinggi teks cetak (mis. `2,5 mm`) konsisten di semua skala viewport. |
| **Dimensi putus setelah grup di-Explode** | `persistent_id` berubah saat grup dibongkar lalu dibuat ulang | Simpan `fallback_sig` pada `AnchorRef`, tautkan ulang otomatis bila cocok, dan tandai `Detached` jika geometri benar-benar hilang. |
| **Garis kembar / artefak tumpang-tindih** | Dua bidang menempel rapat memicu galat pembulatan | Terapkan epsilon global $10^{-4}\text{ mm}$, gabung segmen kolinear, dan saring *coplanar seam* antar-grup. |
| **Normal & arsiran terbalik pada komponen cermin** | Matriks transformasi berdeterminan negatif | Deteksi `determinant < 0` saat ekstraksi di Ruby lalu balik urutan indeks segitiga sebelum dikirim ke Rust. |
| **Busur pecah menjadi poligon di DXF/dimensi** | SketchUp menyimpan lingkaran sebagai segmen poligon | Ekstrak `Sketchup::ArcCurve` secara eksplisit agar DXF menulis `ARC`/`CIRCLE` sejati dan PDF menggambar kurva mulus. |

Lihat pembagian tahap pengembangan di [Peta Jalan EcoDraft](ROADMAP.md) dan aturan pengembangan di [Panduan Agen EcoDraft](../AGENTS.md).
