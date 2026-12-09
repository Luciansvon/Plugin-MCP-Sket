# Keputusan Mesin Hitung Analisis Tegangan & Kontrak Data SketchUp (`#16`)

> **Isu GitHub:** `#16` (Tahap 2 — Keputusan Mesin Hitung & Kontrak Data) · **Cabang target:** `docs/keputusan-mesin-hitung`  
> **Status:** Usulan keputusan arsitektur & kontrak data v1 (`schema_version: 1`) mengacu pada hasil acuan `#4`, REA Autodesk Inventor `#12`–`#15`, panel masukan `#17`, jembatan `#18`, overlay `#19`, validasi 3 arah `#20`, simulasi `#21`, ekspor video `#26`, dan prospek retak `#22`.  
> **Dokumen terkait:** [Roadmap pengembangan](ROADMAP.md) · [Alur kerja tim](alur-kerja-tim.md) · [Target SketchUp](target-sketchup.md) · [Indeks REA Inventor](rea-inventor/README.md) · [Arsitektur hitung & visual Inventor (`#14`)](rea-inventor/03-arsitektur-hitung-dan-visual.md) · [Nilai acuan rumus tangan (`#4`)](../tests/balok-acuan/nilai-acuan.md) · [Pembanding Autodesk Inventor (`#15`)](../tests/balok-acuan/pembanding-inventor.md)

---

## 1. Ringkasan Keputusan Arsitektur (ADR)

| Komponen / Aspek | Keputusan Resmi v1 | Alasan Utama & Pemenuhan Syarat Proyek |
| --- | --- | --- |
| **Mesin Hitung Utama (Tahap 3 Elastis 3D)** | **CalculiX CrunchiX (`ccx`, GPL-2.0)** | Biner portabel Windows x64 (`ccx.exe`) tanpa butuh Python/WSL/Admin; mendukung elemen tetrahedral kuadratik 10-simpul **`C3D10`** (setara *curved mesh elements* Inventor) yang mencegah *shear locking* pada papan tipis `20 mm` ($L/h = 69{,}05$); siap untuk material ortotropik kayu (`*ELASTIC, TYPE=ENGINEERING CONSTANTS`) dan kontak/degradasi kekakuan pada tahap lanjut. |
| **Pembangkit Jaring 3D Utama (*Mesher*)** | **Gmsh (`gmsh.exe`, GPL-2.0+)** | Biner portabel Windows x64; mengonversi permukaan segitiga tertutup (*watertight STL*) dari SketchUp langsung menjadi jaring volumetrik kuadratik `C3D10` (`Mesh.ElementOrder = 2`, `Mesh.SecondOrderIncomplete = 1`) dalam format `.inp` dengan kontrol ukuran elemen lokal dan minimum 2 lapis elemen pada ketebalan papan. |
| **Arsitektur Integrasi SketchUp** | **Sidecar *Out-of-Process* (CLI terpisah) + Adapter Agnostik Solver** | Mencerminkan pemisahan proses Autodesk Inventor ([REA #12](rea-inventor/01-peta-modul-dan-alur.md), [REA #14](rea-inventor/03-arsitektur-hitung-dan-visual.md)). Pengaya Ruby SketchUp (`#18`) tidak menghitung matriks di utas UI SketchUp dan tidak melakukan *linking* C ke pustaka GPL, melainkan bertukar berkas `analysis_request.json` + `surface.stl` → `analysis_result.json` dengan worker eksternal secara asinkron. |
| **Cadangan / Opsi Adapter Alternatif** | **MYSTRAN (MIT)** atau **Elmer FEM (GPL-2.0 / LGPL-2.1)** | Karena panel `#17`, jembatan `#18`, dan overlay `#19` hanya bergantung pada kontrak JSON v1, adapter backend di worker dapat diganti tanpa mengubah antarmuka SketchUp maupun kode `Sketchup::Overlay`. |
| **Kesiapan Tahap Retak & Patah (`#22`)** | **Bertahap (Tahap 5A Zona Gagal → Tahap 5B Fisika Retak Tervalidasi)** | Tahap 5A memetakan zona kegagalan (`SF < 1` & *1st Principal Stress* vs $f_{m,k}$) dan mewajibkan label **`Ilustrasi retak`** bila animasi prototipe menampilkan retakan visual. Tahap 5B menyiapkan ekstensi blok `fracture` di kontrak JSON untuk CZM/degradasi kekakuan CalculiX atau backend retak khusus (**code_aster** XFEM/CZM, **FEniCSx** *Phase-Field*, atau **MOOSE**). |

---

## 2. Kebutuhan Teknis dari REA Inventor (`#12`–`#15`), Acuan `#4`, dan Panel `#17`

### 2.1 Syarat Akurasi & Kasus Acuan (`KASUS-01-PAPAN-KANTILEVER`)

Mengacu pada [kasus-uji.md](../tests/balok-acuan/kasus-uji.md), [nilai-acuan.md](../tests/balok-acuan/nilai-acuan.md), dan [pembanding-inventor.md](../tests/balok-acuan/pembanding-inventor.md), mesin hitung terpilih wajib memodelkan skenario acuan secara konsisten:

- **Geometri & Material:** papan solid **`1381 × 994 × 20 mm`**, material acuan `Multipleks 20 mm` ($E = 9858\text{ MPa}$, $\nu = 0{,}35$, $f_{m,k} = 35\text{ MPa}$, $\rho = 680\text{ kg/m}^3$), gravitasi dinonaktifkan pada uji dasar Tahap 1–3.
- **Kondisi Batas:** jepit penuh pada seluruh bidang sisi pendek pangkal `X = 0 mm` (`994 × 20 mm`) dan gaya beban total `150 N` arah `-Z` di garis tepi atas ujung bebas (`X = 1381 mm, Z = 20 mm`).
- **Target Angka & Batas Toleransi (`#4` & `#15`):**
  - **Kunci jawaban Inventor Mesh 2 (`0.040`, `22.073` simpul / `12.976` elemen `C3D10`):**
    - Gaya reaksi $R_z = +150{,}000\text{ N}$ dan momen reaksi $M_y = -207{,}150\text{ N}\cdot\text{m}$ (**kesetimbangan eksak `0,000%`**).
    - Lendutan total maksimum **`18,8534 mm`** ($u_z = -18{,}8523\text{ mm}$), tepat di tengah rentang analitik balok–pelat lebar `[17,69 .. 20,16] mm`.
    - Tegangan *Von Mises* maksimum **`3,06890 MPa`** (selisih `-1,83%` terhadap tegangan lentur nominal balok `3,1260 MPa`), *Safety Factor* minimum **`11,4047 ul`**.
  - **Batas toleransi pengaya SketchUp (`#4` / PR `#43`):**
    - Lendutan maksimum: **`±5%`** dari acuan Inventor (`17,9107 – 19,7961 mm`).
    - Tegangan *Von Mises* maksimum: **`±10%`** dari acuan Inventor (`2,76201 – 3,37579 MPa`).
    - Pemeriksaan kesetimbangan gaya & momen reaksi: galat wajib **`< 1%`**.

> **Mengapa elemen tetrahedral kuadratik (`C3D10`) wajib dan elemen linear (`C3D4`) ditolak?**  
> Rasio bentang-terhadap-tebal pada papan acuan adalah $L/h = 1381 / 20 = 69{,}05$ (pelat sangat tipis). Elemen tetrahedral linear 4-simpul (`C3D4`) memiliki interpolasi perpindahan linear dan regangan konstan sehingga mengalami ***shear locking*** parah pada lenturan pelat tipis — hasilnya jauh terlalu kaku dan lendutan meleset puluhan persen kecuali jumlah elemen sangat masif. Sebaliknya, elemen tetrahedral kuadratik 10-simpul (`C3D10`, memiliki *mid-side nodes* setara *Create Curved Mesh Elements* di Autodesk Inventor) merepresentasikan medan regangan linear secara akurat dengan jumlah simpul yang masih ringan dijalankan di laptop pengguna biasa.

### 2.2 Temuan Penting Arsitektur SketchUp 2025–2027 & Keselarasan dengan `#17`

1. **Satuan Internal & Rotasi Grup/Komponen (`#17` & `#18`):**
   - API Ruby SketchUp menyimpan seluruh koordinat dalam **inci**. Pengaya di `#18` wajib mengonversi simpul ke **`mm`** (`× 25,4` / `.to_mm`) serta mengirim matriks transformasi dunia 4×4 atau mengekspor `surface.stl` dalam kerangka koordinat dunia/terstandardisasi yang konsisten dengan titik pilih `RegionPickerTool` (`world_points` di `src/luciansvon_stress_test/region_picker_tool.rb`). Uji SketchUp 2025 pada papan yang diputar `37°` (Z) dan `23°` (X) membuktikan pembacaan dimensi tetap `1381 × 994 × 20 mm`; alur `#18` wajib menjaga konsistensi transformasi yang sama agar `support_pick` dan `load_pick` tetap menempel akurat pada `surface.stl`.
2. **Batasan `Sketchup::Overlay` & `Sketchup::View#draw` (`#19` & `#21`):**
   - Pada SketchUp Desktop 2025–2027, `Sketchup::Overlay` menggambar ke viewport melalui `Sketchup::View#draw(GL_TRIANGLES, points)` dengan warna tunggal aktif lewat `view.drawing_color=`. **`View#draw` tidak mendukung interpolasi warna *per-vertex* (Gouraud shading) pada satu panggilan array segitiga.**
   - **Solusi pada Kontrak Data v1:** worker tidak perlu mengirim seluruh jaring volumetrik `C3D10` ke Ruby (yang berat dan lambat). Worker mengekstrak **jaring kulit permukaan luar terpisah (`surface_mesh`)**, menghitung skalar simpul maupun **skalar rata-rata per segitiga (`triangle_scalars`)**, dan menyertakan konfigurasi kuantisasi warna (`color_bins: 24`, gradasi biru → sian → hijau → kuning → merah). Dengan begitu, `#19` cukup mengelompokkan segitiga ke dalam 24 *batch* warna (`24` kali panggilan `view.draw(GL_TRIANGLES, batch)`), dan `#21` dapat menganimasikan deformasi `0% → 100%` secara mulus tanpa membebani CPU/GPU viewport.
3. **Keselarasan Langsung dengan `#17` (`feat/input-bahan-tumpuan-beban`):**
   - Kode `MaterialCatalog` (`material_catalog.rb`) dan `PanelDialog` (`panel_dialog.rb`) pada `#17` sudah menghasilkan `draft_payload` dengan `object_badge`, `dimensions_mm` (`panjang`, `lebar`, `tebal`), `material` (`id`, `name`, `elastic_modulus_mpa`, `poisson_ratio`, `bending_strength_mpa`, `density_kg_m3`), `support` (`type`, `label`, `entity_type`, `entity_pid`), dan `load` (`direction`, `force_n`, `label`, `entity_type`, `entity_pid`). Kontrak v1 memperluas struktur tersebut tanpa memutus kompatibilitas.

---

## 3. Matriks Perbandingan Kandidat Mesin Hitung Terbuka & Pembangkit Jaring 3D

### 3.1 Perbandingan 9 Kandidat Mesin Hitung FEA Terbuka

| Kandidat Solver | Lisensi | Kompatibilitas Windows & SketchUp 2025–2027 | Kemudahan Instalasi Pengguna Biasa | Akurasi Kasus `#4` & `#15` (Pelat Tipis 3D) | Prospek Tahap Retak (`#22`) | Keputusan |
| --- | --- | --- | --- | --- | --- | --- |
| **CalculiX (`ccx`)** | **GPL-2.0** | Native Win64 `.exe` (tanpa Python/WSL), dipanggil *out-of-process* dari Ruby | **Tinggi** — biner portabel ~15–25 MB, pola teruji di PrePoMax & FreeCAD | **Sangat Tinggi** — mendukung `C3D10` penuh, ortotropik, kontak, dan keseimbangan reaksi `.dat` | **Menengah** — kuat untuk zona gagal & material/kontak CZM; retak diskrit penuh perlu UMAT/strategi remesh | **DIPILIH (Utama)** |
| **Elmer FEM** | GPL-2.0 / LGPL-2.1 | Native Win64 installer/biner, CLI `ElmerSolver.exe` | **Menengah-Tinggi** — bundel lengkap lebih besar karena cakupan multifisika | **Tinggi** — mendukung tet kuadratik & elastisitas linear/non-linear | **Menengah-Rendah** — berfokus pada multiphysics, fitur retak struktur lebih terbatas | **Cadangan #1** |
| **MYSTRAN** | **MIT** | Native Win64 CLI, ringan, membaca kartu NASTRAN (`.bdf`/`.dat`) | **Tinggi** — biner kecil & lisensi MIT paling permisif | **Baik** untuk statik linear, tetapi ekosistem 3D tet kuadratik & dokumentasi kontak jauh lebih ramping dibanding CalculiX | **Rendah** — fokus analisis statik/modal linear; tidak memiliki mekanika retak/non-linear lanjut | **Cadangan #2 (Opsi MIT murni)** |
| **code_aster** | GPL-3.0 | Utama di Linux; di Windows memerlukan WSL2, Docker, atau Salome-Meca VM | **Rendah** untuk pengguna akhir awam (ukuran GB & prasyarat WSL/Linux) | **Sangat Tinggi** — kelas industri EDF | **Sangat Kuat** — XFEM, CZM, dan mekanika retak industri lengkap | **Kandidat Backend `#22` (Lanjutan)** |
| **FEniCSx / DOLFINx** | LGPL-3.0 | Di Windows umumnya lewat Conda, Docker, atau WSL2 | **Rendah** untuk pengguna akhir awam tanpa lingkungan Python/Conda | **Sangat Tinggi** — formulasi PDE fleksibel | **Sangat Kuat** — sangat populer untuk *Phase-Field Fracture* | **Kandidat Riset `#22`** |
| **OpenSees** | BSD-like (UC Berkeley) | Native Win64 CLI (skrip Tcl/Python) | **Menengah** — berbasis skrip, dioptimalkan untuk rangka bangunan & geoteknik | **Kurang Cocok** untuk solid 3D bervolume otomatis dari model CAD umum | **Terbatas** ke sendi plastis / elemen struktur sipil | Ditolak untuk inti solid 3D |
| **FEBio** | MIT | Native Win64 installer | **Menengah** — paket besar & berorientasi biomekanika jaringan lunak | **Kurang Cocok** untuk panel kayu & alur CAD arsitektur/mebel | **Rendah** untuk retak kayu/pelat rekayasa umum | Ditolak |
| **Z88OS / Z88Aurora** | GPL-2.0 (Z88OS) / Freeware (Aurora) | Native Win64 | **Menengah** — Z88Aurora lebih berorientasi GUI tertutup; Z88OS CLI lebih terbatas elemen & formatnya | **Baik** pada kasus dasar, tetapi otomasi `.inp` kalah matang dari CalculiX | **Rendah** | Ditolak |
| **MFEM / deal.II / GetFEM / Solver Ruby/C kustom** | BSD-3 / LGPL | Memerlukan kompilasi C++/CMake dan pustaka aljabar jarang (Eigen/MUMPS/PETSc) | **Tinggi (jika dikompilasi sendiri)** namun **biaya rekayasa & risiko bug numerik sangat tinggi** | Bergantung implementasi sendiri & butuh validasi mendalam | Harus menulis formulasi retak dari nol | Ditolak untuk Tahap 3 |

### 3.2 Perbandingan 5 Kandidat Pembangkit Jaring 3D Terbuka (*3D Tet Meshers*)

| Kandidat Mesher | Lisensi | Dukungan Windows & CLI | Kemampuan `STL → C3D10` & Ekspor `.inp` | Catatan Seleksi | Keputusan |
| --- | --- | --- | --- | --- | --- |
| **Gmsh** | **GPL-2.0+** | Native Win64 single portable executable (`gmsh.exe`), kontrol lengkap via CLI / skrip `.geo` | **Langsung mendukung** klasifikasi permukaan STL diskrit → volume 3D → orde ke-2 `C3D10` → ekspor Abaqus/CalculiX `.inp` | Stabil, ringan, berlisensi GPL-2.0+, teruji lintas platform (FreeCAD & alur CalculiX) | **DIPILIH (Utama)** |
| **Netgen (`NGSolve`)** | LGPL-2.1 | Native Win64, dipakai di FreeCAD FEM | Kuat pada `STEP`/`BREP` dan `C3D10`, tetapi dependensi runtime untuk konversi STL diskrit murni lebih kompleks dibanding skrip `.geo` Gmsh | Cadangan kuat bila kelak ada jalur impor BREP/STEP | **Cadangan #1** |
| **TetGen** | **AGPL-3.0** | Native Win64 CLI, sangat cepat untuk tetrahedral | Menghasilkan mesh tet berkualitas dari PLC/STL, tetapi format keluaran butuh konversi tambahan ke `.inp` kuadratik | **Lisensi AGPL-3.0** berisiko tinggi bila proyek kelak menyediakan layanan awan/remote solver | Ditolak karena AGPL-3.0 |
| **fTetWild** | MPL-2.0 | Build C++ CLI | Sangat tangguh menangani STL kotor / tidak sempurna (*non-watertight*), namun lebih berat di RAM/waktu dan berorientasi tet linear | Dapat dipertimbangkan sebagai alat *repair* opsional di masa depan | Ditolak untuk v1 |
| **CGAL `Mesh_3` / MMG** | GPL-3.0+ / LGPL-3.0+ | Pustaka C++ (tanpa CLI siap pakai tunggal untuk `.inp` kuadratik) | Butuh pembungkus C++ kustom | Menambah kompleksitas *build toolchain* tanpa keunggulan langsung atas Gmsh | Ditolak |

---

## 4. Arsitektur Sistem, Strategi Lisensi, & Distribusi Pengguna Biasa

### 4.1 Alur Pipa *Out-of-Process* (Terinspirasi Temuan REA Inventor `#12`/`#14`)

```mermaid
flowchart LR
  UI["Panel HtmlDialog (#17)"] -->|"setup & aksi Hitung"| Bridge["Jembatan Ruby & Ekspor STL (#18)"]
  Bridge -->|"tulis job temp (satuan mm, N, MPa)"| Req["analysis_request.json + surface.stl"]
  Req -->|"spawn asinkron (tanpa blok UI)"| Worker["Sidecar Worker (stresstest_worker)"]
  Worker -->|"mesh STL ke tet C3D10"| Mesher["Gmsh CLI (gmsh.exe)"]
  Mesher -->|"model.inp"| Solver["CalculiX CLI (ccx.exe)"]
  Solver -->|"model.frd + reaksi .dat"| Post["Ekstraktor Kulit & Kalibrasi"]
  Post -->|"tulis hasil & warna terkuantisasi"| Res["analysis_result.json"]
  Res -->|"baca via UI.start_timer"| Panel["Angka Tegangan, Lendutan & SF (#18)"]
  Res -->|"24 batch GL_TRIANGLES"| Overlay["Sketchup::Overlay 3D (#19)"]
  Overlay -->|"interpolasi t = 0..1"| Anim["Putar Simulasi (#21) & Ekspor MP4 (#26)"]
```

### 4.2 Batas Lisensi Aman (`GPL-2.0` vs Pengaya SketchUp)

Sesuai klarifikasi resmi GNU GPL (*Mere Aggregation* & komunikasi antar-program lewat berkas/pipa):
1. **Pengaya Ruby SketchUp (`src/luciansvon_stress_test/`):** hanya menulis/membaca berkas JSON dan STL serta memanggil proses terpisah melalui sistem operasi. Kode Ruby tidak di-*link* secara statis maupun dinamis dengan pustaka internal CalculiX maupun Gmsh.
2. **Paket Sidecar Worker (`gmsh.exe` & `ccx.exe`):** didistribusikan sebagai executable terpisah pada bundel *solver runtime*, lengkap dengan berkas `LICENSE-GPL-2.0.txt`, atribusi penulis asli (Guido Dhondt & Christophe Geuzaine/Jean-François Remacle), dan tautan ke kode sumber hulu.

### 4.3 Pengalaman Instalasi Pengguna Biasa di Windows (SketchUp 2025–2027)

1. **Paket `.rbz` pengaya tetap kecil (`< 1 MB`):** ramah dipasang via *Extension Manager* SketchUp dan memenuhi ketentuan repositori & *Extension Warehouse*.
2. **Instalasi *Sidecar Solver* Portabel (Tanpa Admin, Python, WSL, maupun Docker):**
   - Biner `gmsh.exe` + `ccx.exe` + DLL MinGW/OpenMP + `stresstest_worker.exe` dikemas dalam satu arsip portabel (`stresstest-solver-win64-v1.zip`, estimasi ~35–55 MB) di `%LOCALAPPDATA%\Luciansvon\StressTest\solver\`.
   - Pengguna cukup menekan satu tombol **"Pasang Mesin Hitung"** di panel (mengunduh rilis GitHub resmi + verifikasi **SHA-256** otomatis) atau memilih arsip/folder lokal untuk komputer luring (*offline*).
3. **Eksekusi Non-Blocking & Kontrol Keamanan UI:**
   - Pada Ruby 3.2/3.4 di SketchUp Windows, worker dijalankan asinkron di latar belakang dengan *polling* ringan (`UI.start_timer(0.15, true)`) membaca `progress.json` / `analysis_result.json`. Antarmuka SketchUp tetap responsif (bisa dibatalkan dan dilindungi batas waktu baku `120` detik).
4. **Konvensi Satuan Konsisten (`mm–N–MPa–tonne`):**
   - Seluruh kontrak JSON wajib memakai **`mm`**, **`N`**, **`MPa` (`N/mm²`)**, dan **`kg/m³`**.
   - Secara internal sebelum menulis kartu `.inp` CalculiX, worker mengonversi massa jenis bila gravitasi diaktifkan (`rho_tonne_mm3 = density_kg_m3 * 1.0e-12`, percepatan gravitasi `g = 9806.65 mm/s²`) agar hasil tegangan CalculiX langsung keluar dalam **`MPa`** dan perpindahan dalam **`mm`**.

---

## 5. Kontrak Data Resmi v1 (`schema_version: 1`)

Pertukaran data per pekerjaan analisis memakai direktori sementara unik `%TEMP%\LuciansvonStressTest\job_<uuid>\` berisi:
- `surface.stl` — mesh permukaan tertutup benda dalam **`mm`** (orientasi normal konsisten ke luar).
- `analysis_request.json` — spesifikasi masukan lengkap dari `#17` & `#18`.
- `progress.json` *(opsional selama proses)* — `{ "stage": "meshing|solving|postprocessing", "percent": 0..100, "message": "..." }`.
- `analysis_result.json` — hasil metrik, keseimbangan, peta warna permukaan, dan data animasi untuk `#18`, `#19`, `#21`, `#26`.

### 5.1 Spesifikasi Kontrak Masukan (`analysis_request.json`)

Skema ini memperluas `draft_payload` yang sudah ada di `MaterialCatalog.validate_setup` (`#17`) dengan blok geometri `surface_stl`, daftar `constraints` dan `loads` berbasis titik/bidang dunia dalam `mm`, serta parameter `mesh` dan `solver`:

| Field JSON | Tipe | Satuan | Wajib | Keterangan & Aturan Validasi |
| --- | --- | --- | --- | --- |
| `schema_version` | `integer` | — | Ya | Harus `1` pada kontrak v1. |
| `job_id` | `string` | — | Ya | Pengenal unik pekerjaan (UUID / timestamp) untuk mencocokkan hasil. |
| `units` | `object` | — | Ya | Tetap `{ "length": "mm", "force": "N", "stress": "MPa", "density": "kg/m3" }`. |
| `model` | `object` | `mm` | Ya | Berisi `object_badge`, `target_pid`, `dimensions_mm` (`panjang`, `lebar`, `tebal`), `coordinate_frame`, dan `surface_stl_path` (relatif ke folder job). |
| `material` | `object` | `MPa`, `kg/m³` | Ya | Selaras dengan `MaterialCatalog` (`id`, `name`, `elastic_modulus_mpa > 0`, `poisson_ratio` dalam `(0, 0.49)`, `bending_strength_mpa > 0`, `density_kg_m3 > 0`, `model_type`: `"isotropic"` / cadangan `"orthotropic"`). |
| `constraints` | `array<object>` | `mm` | Ya | Minimal 1 tumpuan. Untuk `fixed_end`, memuat `entity_type` (`Face`), `entity_pid`, `label`, `world_points_mm` (poligon batas bidang dalam `mm`), `plane_normal`, dan `selection_tolerance_mm` (baku `0.5`). |
| `loads` | `array<object>` | `N`, `mm` | Ya | Minimal 1 beban luar (`force_n > 0`, maks `100000 N`), `direction_vector` ternormalisasi (baku `[0.0, 0.0, -1.0]`), `entity_type` (`Edge`/`Face`), `entity_pid`, `world_points_mm`, dan `selection_tolerance_mm`. |
| `gravity` | `object` | `mm/s²` | Ya | `{ "enabled": false, "direction_vector": [0.0, 0.0, -1.0], "magnitude_mm_s2": 9806.65 }` (`enabled: false` untuk uji dasar `#4`/`#15`/`#20`). |
| `mesh_options` | `object` | `mm` | Ya | `element_type`: `"C3D10"`, `element_order`: `2`, `target_size_ratio`: `0.04`–`0.10`, `min_thickness_layers`: `2`, `auto_size_mm` (dihitung otomatis bila `0` berdasarkan tebal minimum & diagonal kotak pembatas). |
| `solver_options` | `object` | — | Ya | `preferred_engine`: `"calculix"`, `analysis_type`: `"linear_static"`, `timeout_seconds`: `120`, `color_bins`: `24`, `fracture_requested`: `false` (cadangan `#22`). |

**Contoh konkret `analysis_request.json` untuk `KASUS-01-PAPAN-KANTILEVER`:**

```json
{
  "schema_version": 1,
  "job_id": "kasus-01-papan-kantilever-001",
  "units": {
    "length": "mm",
    "force": "N",
    "stress": "MPa",
    "density": "kg/m3"
  },
  "model": {
    "object_badge": "Grup • papan-test",
    "target_pid": 42,
    "dimensions_mm": {
      "panjang": 1381.0,
      "lebar": 994.0,
      "tebal": 20.0
    },
    "coordinate_frame": "world_mm_shifted_min_corner",
    "surface_stl_path": "surface.stl"
  },
  "material": {
    "id": "multipleks_20",
    "name": "Multipleks 20 mm (Acuan Tahap 1)",
    "model_type": "isotropic",
    "elastic_modulus_mpa": 9858.0,
    "poisson_ratio": 0.35,
    "bending_strength_mpa": 35.0,
    "density_kg_m3": 680.0
  },
  "constraints": [
    {
      "id": "fixed_1",
      "type": "fixed_end",
      "constraint": "fixed",
      "label": "Bidang 994 × 20 mm",
      "entity_type": "Face",
      "entity_pid": 108,
      "world_points_mm": [
        [0.0, 0.0, 0.0],
        [0.0, 994.0, 0.0],
        [0.0, 994.0, 20.0],
        [0.0, 0.0, 20.0]
      ],
      "plane_normal": [-1.0, 0.0, 0.0],
      "selection_tolerance_mm": 0.5
    }
  ],
  "loads": [
    {
      "id": "force_1",
      "type": "force",
      "direction": "-Z",
      "direction_vector": [0.0, 0.0, -1.0],
      "force_n": 150.0,
      "label": "Tepi 994 mm (-Z)",
      "entity_type": "Edge",
      "entity_pid": 115,
      "world_points_mm": [
        [1381.0, 0.0, 20.0],
        [1381.0, 994.0, 20.0]
      ],
      "selection_tolerance_mm": 0.5
    }
  ],
  "gravity": {
    "enabled": false,
    "direction_vector": [0.0, 0.0, -1.0],
    "magnitude_mm_s2": 9806.65
  },
  "mesh_options": {
    "element_type": "C3D10",
    "element_order": 2,
    "target_size_ratio": 0.04,
    "min_thickness_layers": 2,
    "min_element_size_mm": 8.0,
    "max_element_size_mm": 40.0
  },
  "solver_options": {
    "preferred_engine": "calculix",
    "analysis_type": "linear_static",
    "timeout_seconds": 120,
    "color_bins": 24,
    "fracture_requested": false
  }
}
```

### 5.2 Spesifikasi Kontrak Keluaran (`analysis_result.json`)

| Field JSON | Tipe | Satuan | Konsumen Utama | Keterangan |
| --- | --- | --- | --- | --- |
| `schema_version`, `job_id`, `status` | `int`, `str`, `str` | — | `#18` | `status`: `"ok"` atau `"error"`. |
| `error` | `object \| null` | — | `#18` | Berisi `code`, `message` (Bahasa Indonesia ramah pengguna), dan `detail` jika `status == "error"`. |
| `solver_info` | `object` | `ms` | `#18`, `#20` | `engine`, `engine_version`, `mesher`, `element_type` (`"C3D10"`), `volume_nodes`, `volume_elements`, `runtime_ms`. |
| `equilibrium_check` | `object` | `N`, `N·m` | `#18`, `#20` | `applied_force_n`, `reaction_force_n` `[Rx, Ry, Rz]`, `reaction_moment_nm` `[Mx, My, Mz]`, `force_error_percent`, `moment_error_percent`, `valid` (`< 1%`). |
| `summary` | `object` | `MPa`, `mm`, `ul` | `#18`, `#19`, `#21` | `max_von_mises_mpa`, `min_von_mises_mpa`, `max_displacement_mm`, `min_displacement_z_mm`, `min_safety_factor`, `status_aman` (`SF >= 1.0`), `recommended_deformation_scale` (`Actual 1x` atau pengali otomatis `Adjusted`), `markers` (`max_stress_mm`, `min_stress_mm`, `max_displacement_mm`). |
| `legend` | `object` | — | `#19`, `#21` | Konfigurasi skala warna biru → sian → hijau → kuning → merah, `color_bins`, `invert_for_safety_factor: true`. |
| `surface_mesh` | `object` | `mm`, `MPa` | `#19`, `#21`, `#26` | Hanya kulit luar: `vertices_undeformed_mm` (`[[x,y,z], ...]`), `displacements_mm` (`[[dx,dy,dz], ...]`), `triangles` (`[[i0,i1,i2], ...]`), `vertex_scalars` (`von_mises_mpa`, `displacement_mm`, `safety_factor`), dan `triangle_scalars` (skalar per segitiga untuk pewarnaan cepat per *batch* di `Sketchup::Overlay`). |
| `fracture` | `object` | — | `#22`, `#21` | Ekstensi tahap retak: `available: false`, `mode: "none"`, `is_illustrative: false`, `label_required: "Ilustrasi retak"`, `failure_zone_triangle_indices`. Untuk kegagalan sambungan: `mode: "joint_separation"`, `failure_cause: "joint_failure"`, `label_required: "Ilustrasi sambungan lepas"`, `joint_failures[]` berisi `detached_part_index`, `is_fully_detached`, `contact_center_mm`, `contact_normal`, `separation_dir`, `fastener_points_mm`, dan `contact_outline_segments_mm`. |
| `warnings` | `array<string>` | — | `#18` | Peringatan non-fatal (misal `aspect ratio` atau pendekatan zona gagal). |

**Contoh struktur konkret `analysis_result.json` (angka contoh selaras dengan skenario `#4` & `#15`):**

```json
{
  "schema_version": 1,
  "job_id": "kasus-01-papan-kantilever-001",
  "status": "ok",
  "error": null,
  "units": {
    "length": "mm",
    "force": "N",
    "stress": "MPa"
  },
  "solver_info": {
    "engine": "calculix",
    "engine_version": "2.21",
    "mesher": "gmsh",
    "mesher_version": "4.13.1",
    "element_type": "C3D10",
    "volume_nodes": 22073,
    "volume_elements": 12976,
    "runtime_ms": 1840
  },
  "equilibrium_check": {
    "applied_force_n": [0.0, 0.0, -150.0],
    "reaction_force_n": [0.0, 0.0, 150.0],
    "reaction_moment_nm": [0.0, -207.15, 0.0],
    "force_error_percent": 0.0,
    "moment_error_percent": 0.0,
    "valid": true
  },
  "summary": {
    "max_von_mises_mpa": 3.07,
    "min_von_mises_mpa": 0.02,
    "max_displacement_mm": 18.85,
    "min_displacement_z_mm": -18.85,
    "min_safety_factor": 11.4,
    "safety_factor_limit_mpa": 35.0,
    "status_aman": "AMAN",
    "recommended_deformation_scale": 5.0,
    "markers": {
      "max_stress_mm": [0.0, 497.0, 20.0],
      "min_stress_mm": [1381.0, 497.0, 10.0],
      "max_displacement_mm": [1381.0, 497.0, 10.0]
    }
  },
  "legend": {
    "color_bins": 24,
    "palette": ["#1d4ed8", "#06b6d4", "#22c55e", "#eab308", "#dc2626"],
    "invert_for_safety_factor": true,
    "metrics": {
      "von_mises_mpa": { "title": "Tegangan Von Mises", "unit": "MPa", "min": 0.02, "max": 3.07 },
      "displacement_mm": { "title": "Lendutan Total", "unit": "mm", "min": 0.0, "max": 18.85 },
      "safety_factor": { "title": "Faktor Keamanan", "unit": "ul", "min": 11.4, "max": 15.0 }
    }
  },
  "surface_mesh": {
    "vertex_count": 3,
    "triangle_count": 1,
    "vertices_undeformed_mm": [
      [0.0, 0.0, 20.0],
      [1381.0, 0.0, 20.0],
      [1381.0, 994.0, 20.0]
    ],
    "displacements_mm": [
      [0.0, 0.0, 0.0],
      [0.0, 0.0, -18.85],
      [0.0, 0.0, -18.85]
    ],
    "triangles": [
      [0, 1, 2]
    ],
    "vertex_scalars": {
      "von_mises_mpa": [3.07, 0.02, 0.02],
      "displacement_mm": [0.0, 18.85, 18.85],
      "safety_factor": [11.4, 15.0, 15.0]
    },
    "triangle_scalars": {
      "von_mises_mpa": [1.04],
      "displacement_mm": [12.57],
      "safety_factor": [13.8]
    }
  },
  "fracture": {
    "available": false,
    "mode": "none",
    "is_illustrative": false,
    "label_required": "Ilustrasi retak",
    "failure_zone_triangle_indices": []
  },
  "warnings": []
}
```

### 5.3 Pemetaan Kontrak ke Konsumen Hilir (`#18`, `#19`, `#21`, `#26`, `#22`)

| Konsumen | Bagian JSON yang Dipakai | Cara Kerja di SketchUp |
| --- | --- | --- |
| **Panel Angka (`#18`)** | `summary`, `equilibrium_check`, `solver_info`, `error`, `warnings` | Menampilkan **Tegangan Maksimum (`MPa`)**, **Lendutan Ujung (`mm`)**, **Faktor Keamanan**, lencana `AMAN / KRITIS`, serta pesan galat terstruktur jika hitungan gagal. |
| **Peta Warna 3D (`#19`)** | `surface_mesh.vertices_undeformed_mm`, `displacements_mm`, `triangles`, `triangle_scalars`, `legend`, `summary.markers` | Merender *batch* `GL_TRIANGLES` berdasarkan `color_bins` di `Sketchup::Overlay`, menggambar penanda 3D `Max`/`Min`, dan menampilkan `Color Bar` legenda di HUD/viewport atau panel. |
| **Putar Simulasi (`#21`) & Ekspor MP4 (`#26`)** | `vertices_undeformed_mm`, `displacements_mm`, `triangle_scalars`, `legend`, `fracture` | Untuk faktor beban $t \in [0, 1]$ dan skala perbesaran $s$, posisi simpul dihitung instan via interpolasi linear $P(t) = P_0 + (t \cdot s)\cdot u$ dan nilai kontur via $t \cdot \sigma$ **tanpa memanggil ulang solver** ([temuan REA #14](rea-inventor/03-arsitektur-hitung-dan-visual.md#L64-L72)). |
| **Studi Retak/Patah (`#22`)** | `fracture` & `vertex_scalars.safety_factor` | Menampung zona gagal (`SF < 1`) maupun jalur retak masa depan dengan pengaman eksplisit `label_required: "Ilustrasi retak"`. Kegagalan sambungan memakai `joint_separation` dan `joint_failures[]`; visualisasi mengutamakan animasi pemisahan/retak, pin dan pil teks di atas model hanya cadangan bila data animasi tidak tersedia. |

### 5.4 Kode Galat Baku (`error.code`)

| Kode Galat | Penyebab Teknis | Pesan Panduan untuk Pengguna di Panel `#18` |
| --- | --- | --- |
| `ERR_SOLVER_NOT_INSTALLED` | Biner sidecar `gmsh.exe`/`ccx.exe` belum ditemukan di `%LOCALAPPDATA%` | Mesin hitung belum terpasang. Klik *Pasang Mesin Hitung* atau arahkan ke folder solver portabel. |
| `ERR_NON_WATERTIGHT_MESH` | `Group`/`Component` SketchUp berlubang atau memiliki bidang ganda/*stray edges* | Geometri papan belum tertutup rapat (*solid/manifold*). Periksa sisi terbuka atau rapikan komponen terlebih dahulu. |
| `ERR_MESH_FAILED` | Gmsh gagal membentuk tet `C3D10` dari STL masukan | Jaring hitung gagal dibuat untuk geometri ini. Pastikan komponen berbentuk solid tunggal dan ukuran tidak nol. |
| `ERR_UNCONSTRAINED_RIGID_BODY` | Tidak ada simpul terjepit pada toleransi bidang tumpuan / model bergerak bebas | Bidang tumpuan jepit belum menempel tepat ke simpul benda. Pilih ulang bidang tumpuan pada permukaan solid. |
| `ERR_EQUILIBRIUM_MISMATCH` | Selisih gaya/momen reaksi terhadap beban luar melebihi ambang wajar (`> 1%`) | Hasil hitung tidak setimbang; periksa lokasi tumpuan dan beban atau rapatkan ukuran jaring. |
| `ERR_SOLVER_TIMEOUT` | Proses melebihi `timeout_seconds` (`120` detik baku) | Perhitungan terlalu lama/berat dan dihentikan otomatis. Sederhanakan detail kecil pada model lalu coba lagi. |
| `ERR_INVALID_SCHEMA` | Payload `analysis_request.json` gagal validasi kontrak v1 | Masukan internal tidak sesuai kontrak v1; periksa versi ekstensi dan worker sidecar. |

---

## 6. Rencana Validasi 3 Arah (`#20`) & Prospek Pertumbuhan Retak (`#22`)

1. **Gerbang Uji Elastis `#20` (`KASUS-01-PAPAN-KANTILEVER` + Sapuan Beban):**
   - Jalankan model resmi `tests/balok-acuan/papan-test.skp` (`1381 × 994 × 20 mm`) di **SketchUp Desktop 2025 (`25.0.634`)** dan **SketchUp Desktop 2027 (`27.0.277`)** pada beban dasar **`150 N`** serta uji linearitas beban **`75 N`** dan **`300 N`**.
   - **Kriteria Lulus Wajib (`#4` & `#15`):**
     - Kesetimbangan reaksi CalculiX: galat gaya & momen `< 1%`.
     - Lendutan ujung maksimum masuk rentang **`17,9107 – 19,7961 mm`** (`±5%` dari acuan Inventor `18,8534 mm`).
     - Tegangan *Von Mises* maksimum masuk rentang **`2,76201 – 3,37579 MPa`** (`±10%` dari acuan Inventor `3,06890 MPa`).
2. **Prospek Tahap Pertumbuhan Retak (`#22`):**
   - **Tahap 5A (Jangka Pendek, Terjangkau di CalculiX):** mendeteksi zona kritis (`SF < 1`, tegangan tarik utama melebihi kuat lentur $f_{m,k}$) serta mengeksplorasi elemen kohesif/degradasi kekakuan lokal untuk pola retak sederhana. Selama belum divalidasi uji patah nyata, tampilan retak wajib memuat label **`Ilustrasi retak`**.
   - **Tahap 5B (Jangka Menengah, Apabila Fisika Retak Penuh Dibutuhkan):** mengevaluasi pemakaian backend retak khusus di luar solver elastis dasar (seperti **code_aster** dengan XFEM/CZM atau **FEniCSx** *Phase-Field Fracture*) yang terhubung lewat blok JSON `fracture` tanpa mengubah alur UI `#17`–`#19`.

### 6.1 Uji awal Gmsh dan CalculiX di Windows (5 Desember 2026)

Gmsh 4.15.2 membuat mesh tetrahedral dari balok OpenCASCADE `1381 × 994 × 20 mm`. Ukuran minimum dan maksimum mesh disetel ke nilai yang sama pada tiap percobaan. Elemen dinaikkan ke orde dua dan urutan dua simpul tengah terakhir dipertukarkan saat menulis konektivitas `C3D10` ke `.inp`. CalculiX 2.24 menjalankan analisis statis linear dengan `E = 9858 MPa`, `ν = 0,35`, dan gravitasi mati.

Semua simpul pada bidang `X = 0 mm` dijepit. Pada tiap segmen kuadratik di tepi `X = 1381 mm, Z = 20 mm`, bagian dari gaya `150 N` sebanding dengan panjang segmen. Beban arah `−Z` dibagikan dengan bobot `1/6` untuk tiap simpul ujung dan `2/3` untuk simpul tengah. Lendutan dan tensor tegangan simpul dibaca dari `.frd`, lalu von Mises dihitung dari tensor tersebut. Gaya reaksi dijumlahkan dari `.dat` dan momen dihitung terhadap pusat bidang jepit.

| Ukuran mesh Gmsh | Simpul / elemen | Lendutan total maksimum | Von Mises maksimum | Reaksi `Rz` / `My` |
| --- | ---: | ---: | ---: | ---: |
| `20 mm` | `53.062 / 26.583` | `18,84214 mm` (`−0,06%`) | `3,37950 MPa` (`+10,12%`) | `149,99999 N` / `−207,15000 N·m` |
| `16 mm` | `79.302 / 39.219` | `18,85144 mm` (`−0,01%`) | `3,36381 MPa` (`+9,61%`) | `149,99993 N` / `−207,15000 N·m` |

Selisih pada tabel dihitung terhadap Inventor Mesh 2 di [nilai acuan](../tests/balok-acuan/nilai-acuan.md#4-toleransi-pembanding). Kedua percobaan memenuhi batas lendutan dan kesetimbangan. Mesh `16 mm` juga memenuhi batas von Mises, sementara mesh `20 mm` sedikit melampauinya. Lokasi puncak von Mises bergeser dari `X ≈ 17,22 mm` ke `X ≈ 12,63 mm` saat mesh dipadatkan. Percobaan `10 mm` dihentikan saat penggunaan memori proses mencapai sekitar `5 GB`, sebelum menghasilkan keluaran solver.

Uji ini memakai geometri balok langsung di Gmsh. Untuk `#18` dan `#20`, ulangi dengan ekspor STL dari SketchUp, periksa jumlah lapisan elemen sepanjang ketebalan, dan catat metode pemulihan tegangan serta lokasi puncak bersama angka hasil.

---

## 7. Risiko Teknis & Mitigasi

| Risiko | Dampak | Mitigasi Teknis yang Diterapkan |
| --- | --- | --- |
| **Geometri SketchUp tidak *watertight*** | Gmsh gagal membentuk volume 3D (`ERR_MESH_FAILED`) | Sebelum memanggil Gmsh, `#18` memeriksa `Sketchup::Group#manifold?` dan melakukan penggabungan simpul duplikat STL; jika tetap terbuka, panel memberi petunjuk perbaikan jelas. |
| ***Shear locking* pada papan tipis** | Lendutan meleset jauh terlalu kecil | Mengunci `Mesh.ElementOrder = 2` (`C3D10`) dan `min_thickness_layers = 2` (minimal 2 lapis tet melintasi tebal `20 mm`). |
| **Simpul tumpuan/beban terlewat saat pemetaan `Entity → Mesh`** | *Rigid body mode* atau gaya tidak tersalur penuh (`150 N` tidak utuh) | Worker memproyeksikan titik simpul permukaan `.inp` ke poligon bidang (`Fixed`) dan segmen garis (`Force`) dalam toleransi `selection_tolerance_mm`, lalu menormalisasi bobot distribusi gaya nodus agar $\sum F_i$ tepat sama dengan `force_n`, serta memverifikasi `equilibrium_check`. |
| **Lag saat animasi `Sketchup::Overlay` (`#21`)** | Frame rate viewport turun saat mesh rapat | Kontrak hanya mengembalikan `surface_mesh` luar + `triangle_scalars` terkuantisasi ke `24` *batch* warna; animasi menginterpolasi simpul di memori Ruby tanpa memanggil solver ulang. |
| **Peringatan Antivirus / SmartScreen Windows** | Biner `.exe` baru kadang dicurigai Defender | Paket biner resmi disertai checksum SHA-256, rilis terverifikasi GitHub Actions, dokumentasi sumber hulu, dan opsi verifikasi tanda tangan rilis di Tahap 5. |

---

## 8. Katalog Sumber Referensi Terverifikasi (`74` Sumber)

Sesuai ketentuan `docs/ROADMAP.md` dan `Issue #16` (minimal 50 sumber relevan sebelum menetapkan arsitektur), seluruh **74 sumber teknis** berikut telah dikumpulkan dan diverifikasi tautan aktifnya:

### A. Mesin Hitung FEA Terbuka & Ekosistem Integrasi (29 Sumber)

1. CalculiX Official Site (Guido Dhondt) — <https://www.calculix.de/>
2. CalculiX Official Documentation & Binaries Mirror — <https://www.dhondt.de/>
3. CalculiX Official GitHub Repository (`Dhondtguido/CalculiX`) — <https://github.com/Dhondtguido/CalculiX>
4. CalculiX CrunchiX (`ccx`) User Manual Online (MIT Mirror) — <https://web.mit.edu/calculix_v2.7/CalculiX/ccx_2.7/doc/ccx/ccx.html>
5. PrePoMax Official Site (Windows CalculiX Pre/Post Processor) — <https://prepomax.fs.um.si/>
6. PrePoMax GitLab Repository (Referensi Pemaketan CalculiX Windows) — <https://gitlab.com/MatejB/PrePoMax>
7. FreeCAD FEM Workbench Documentation — <https://wiki.freecad.org/FEM_Workbench>
8. FreeCAD FEM CalculiX Cxxtools Solver Integration — <https://wiki.freecad.org/FEM_SolverCalculixCxxtools>
9. Elmer FEM GitHub Repository (CSC Finland) — <https://github.com/ElmerCSC/elmerfem>
10. code_aster Official Portal (EDF) — <https://code-aster.org/>
11. code_aster Official GitLab Repository (`codeaster/src`) — <https://gitlab.com/codeaster/src>
12. FEniCS Project Official Site (FEniCSx / DOLFINx) — <https://fenicsproject.org/>
13. DOLFINx GitHub Repository — <https://github.com/FEniCS/dolfinx>
14. MFEM Official Site (Lawrence Livermore National Laboratory) — <https://mfem.org/>
15. MFEM GitHub Repository — <https://github.com/mfem/mfem>
16. OpenSees GitHub Repository (UC Berkeley) — <https://github.com/OpenSees/OpenSees>
17. OpenSeesPy Official Documentation — <https://openseespydoc.readthedocs.io/en/latest/>
18. MYSTRAN Official Site (MIT Open-Source NASTRAN Solver) — <https://www.mystran.com/>
19. MYSTRAN GitHub Repository — <https://github.com/MYSTRANsolver/MYSTRAN>
20. FEBio Official Site — <https://febio.org/>
21. FEBio GitHub Repository — <https://github.com/febiosoftware/FEBio>
22. Z88 / Z88Aurora Official Site (University of Bayreuth) — <https://en.z88.de/>
23. deal.II Official Site (C++ Finite Element Library) — <https://www.dealii.org/>
24. MOOSE Framework GitHub Repository (Idaho National Laboratory) — <https://github.com/idaholab/moose>
25. GetFEM Official Documentation — <https://getfem.org/>
26. Kratos Multiphysics GitHub Repository — <https://github.com/KratosMultiphysics/Kratos>
27. NASA NASTRAN-95 Open-Source Repository — <https://github.com/nasa/NASTRAN-95>
28. pyNastran GitHub Repository (BDF/OP2 Reader & Writer) — <https://github.com/SteveDoyle2/pyNastran>
29. SfePy (Simple Finite Elements in Python) GitHub Repository — <https://github.com/sfepy/sfepy>

### B. Pembangkit Jaring 3D Terbuka & Konversi Mesh (11 Sumber)

30. Gmsh Official Site — <https://gmsh.info/>
31. Gmsh Official Reference Manual (`C3D10`, Abaqus `.inp`, STL-to-Volume) — <https://gmsh.info/doc/texinfo/gmsh.html>
32. Gmsh Official GitLab Repository (Onelab) — <https://gitlab.onelab.info/gmsh/gmsh>
33. NGSolve / Netgen Official Site — <https://ngsolve.org/>
34. Netgen GitHub Repository — <https://github.com/NGSolve/netgen>
35. TetGen Official Site (WIAS Berlin) — <https://wias-berlin.de/software/index.jsp?id=TetGen&lang=1>
36. TetGen GitHub Mirror — <https://github.com/ufz/tetgen>
37. fTetWild GitHub Repository (Robust Wild Tetrahedral Meshing) — <https://github.com/wildmeshing/fTetWild>
38. MMG Platform (3D Tetrahedral Remeshing Tools) — <https://www.mmgtools.org/>
39. CGAL 3D Mesh Generation Documentation — <https://doc.cgal.org/latest/Mesh_3/index.html>
40. Meshio GitHub Repository (Multi-Format FEA Mesh Converter) — <https://github.com/nschloe/meshio>

### C. Arsitektur SketchUp 2025–2027 Ruby API, C Extension & IPC Windows (12 Sumber)

41. SketchUp Ruby API Documentation Home — <https://ruby.sketchup.com/>
42. `Sketchup::Overlay` Class Reference (Rendering Overlay 3D Non-Destruktif) — <https://ruby.sketchup.com/Sketchup/Overlay.html>
43. `Sketchup::View` Class Reference (`draw`, `GL_TRIANGLES`, `drawing_color=`) — <https://ruby.sketchup.com/Sketchup/View.html>
44. `UI::HtmlDialog` Class Reference — <https://ruby.sketchup.com/UI/HtmlDialog.html>
45. `SketchupExtension` Class Reference — <https://ruby.sketchup.com/SketchupExtension.html>
46. `Geom::PolygonMesh` Class Reference (Triangulasi Permukaan) — <https://ruby.sketchup.com/Geom/PolygonMesh.html>
47. `Sketchup::Face` Class Reference (`Face#mesh`) — <https://ruby.sketchup.com/Sketchup/Face.html>
48. SketchUp Ruby API Release Notes (Kompatibilitas 2025–2026+) — <https://ruby.sketchup.com/file.ReleaseNotes.html>
49. SketchUp Ruby C Extension Examples (GitHub) — <https://github.com/SketchUp/ruby-c-extension-examples>
50. SketchUp Extension Development Best Practices — <https://extensions.sketchup.com/developer_center/extension_development_best_practices>
51. Ruby 3.2 `Open3` Standard Library Documentation — <https://docs.ruby-lang.org/en/3.2/Open3.html>
52. Ruby 3.2 `JSON` Standard Library Documentation — <https://docs.ruby-lang.org/en/3.2/JSON.html>

### D. Teori Elemen Hingga, Pelat Tipis, Benchmark & Standar Kayu (8 Sumber)

53. NAFEMS Engineering Simulation Quality & Benchmarks — <https://www.nafems.org/>
54. Autodesk Inventor 2025 Stress Analysis Help (Mesh & Convergence) — <https://help.autodesk.com/view/INVNTOR/2025/ENU/?guid=GUID-22D644B4-6B50-45E1-AC02-1C94827CD92C>
55. Finite Element Method Overview (Elemen Kuadratik vs Linear & *Shear Locking*) — <https://en.wikipedia.org/wiki/Finite_element_method>
56. Euler–Bernoulli Beam Theory — <https://en.wikipedia.org/wiki/Euler%E2%80%93Bernoulli_beam_theory>
57. Kirchhoff–Love Plate Theory (Kekakuan Pelat Lebar $1 - \nu^2$) — <https://en.wikipedia.org/wiki/Kirchhoff%E2%80%93Love_plate_theory>
58. Mindlin–Reissner Plate Theory (Efek Deformasi Geser Melintang) — <https://en.wikipedia.org/wiki/Mindlin%E2%80%93Reissner_plate_theory>
59. Von Mises Yield Criterion — <https://en.wikipedia.org/wiki/Von_Mises_yield_criterion>
60. Eurocode 5 (`EN 1995-1-1`) Design of Timber Structures Overview — <https://en.wikipedia.org/wiki/Eurocode_5:_Design_of_timber_structures>

### E. Kelayakan Pertumbuhan Retak & Patah untuk Tahap 5 (`#22`) (6 Sumber)

61. Extended Finite Element Method (XFEM) Overview — <https://en.wikipedia.org/wiki/Extended_finite_element_method>
62. Cohesive Zone Model (CZM) Overview — <https://en.wikipedia.org/wiki/Cohesive_zone_model>
63. Miehe et al. (2010), *A phase field model for rate-independent crack propagation*, CMAME (DOI) — <https://doi.org/10.1016/j.cma.2010.04.011>
64. DOLFINx Official Demos (Fondasi Elastisitas & PDE Variasional Retak) — <https://docs.fenicsproject.org/dolfinx/main/python/demos.html>
65. FRANC3D 3D Fracture Analysis Reference — <https://fracanalysis.com/>
66. Peridigm (Sandia Open-Source Peridynamics for Fracture) — <https://github.com/peridigm/peridigm>

### F. Lisensi Terbuka, Batas IPC *Out-of-Process* & Standar Skema JSON (8 Sumber)

67. GNU General Public License v2.0 (CalculiX, Gmsh, Elmer) — <https://www.gnu.org/licenses/old-licenses/gpl-2.0.html>
68. GNU GPL FAQ — *Mere Aggregation* & Program Terpisah via Pipa/Exec — <https://www.gnu.org/licenses/gpl-faq.html#MereAggregation>
69. GNU Lesser General Public License v2.1 (Netgen & pustaka Elmer) — <https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html>
70. GNU General Public License v3.0 (`code_aster`) — <https://www.gnu.org/licenses/gpl-3.0.html>
71. GNU Affero General Public License v3.0 (Pertimbangan lisensi TetGen) — <https://www.gnu.org/licenses/agpl-3.0.html>
72. OSI MIT License (MYSTRAN, FEBio) — <https://opensource.org/license/mit>
73. OSI BSD 3-Clause License (MFEM, tipe OpenSees) — <https://opensource.org/license/bsd-3-clause>
74. JSON Schema Specification Draft 2020-12 — <https://json-schema.org/draft/2020-12>
