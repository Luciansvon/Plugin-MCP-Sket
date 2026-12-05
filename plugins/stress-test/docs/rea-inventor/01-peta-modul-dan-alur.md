# REA Tahap 1 — Peta Modul dan Alur Kerja Stress Analysis Autodesk Inventor

> **Isu GitHub:** `#12` · **Cabang PR target:** `rea/inventor-peta-modul`  
> **Status:** Terverifikasi langsung di **Autodesk Inventor Professional 2025** (2025.5, Build 498 / 29.50.49800.0000) dengan bukti tangkapan layar terlampir pada PR #36.
> **Indeks & panduan:** [Indeks REA Inventor](README.md) · [Roadmap pengembangan](../ROADMAP.md) · [Alur kerja tim](../alur-kerja-tim.md)

---

## 1. Identitas Lingkungan

| Komponen | Nilai Terverifikasi di Mesin Uji |
| --- | --- |
| **Perangkat lunak utama** | Autodesk Inventor Professional 2025 (`Inventor Professional 2025.5 Update`) |
| **Versi / Build aplikasi** | `29.50.49800.0000` (Bahasa Inggris) |
| **Lokasi instalasi lokal** | `C:\Program Files\Autodesk\Inventor 2025` |
| **Add-in analisis utama** | `Simulation: Stress Analysis` (`autodesk.simulationstressanalysis.inventor.addin`, entry `FEA_Application_Common.dll`, `DataVersion=14`) |
| **Add-in simulasi pendamping** | `Simulation: Frame Analysis` (`IFAAddIn.dll`) dan `Simulation: Dynamic Simulation` (`DynamicSimulation.dll`) |
| **Add-in terpisah (Nastran)** | **Autodesk Inventor Nastran** *(produk add-in berbayar terpisah)* — **tidak terpasang** pada mesin ini; namun mesin solver internal `Bin\NASTRANSolver\Nastran.exe` sudah terbundel di bawah modul Stress Analysis bawaan |
| **Karakteristik runtime (REA)** | Inspeksi direktori *read-only* `rea inspect-desktop-application` (`ev_e1e78c6c...dfc117d52`) menunjukkan arsitektur hibrid **C++ native (`MSVC` runtime)** + **Qt 6** + **.NET assemblies** |
| **Sistem operasi** | Windows 11 Home Single Language 64-bit (`10.0.26200`, build `26200`) |
| **Kontributor** | `@akmalyaafi2006-web` |

### Pembedaan Stress Analysis Bawaan vs Autodesk Inventor Nastran

Agar cakupan **StressTest Plugin** di SketchUp tetap realistis pada **Versi 1**, penting memisahkan kapabilitas modul **Stress Analysis** bawaan Inventor Professional (yang di balik layar memakai solver internal terbundel `Bin\NASTRANSolver\Nastran.exe` + `AdskNastranCustomMKL.dll` + `pcglss.dll`) dari produk ekstensi **Autodesk Inventor Nastran** yang terpasang terpisah:

| Aspek | Stress Analysis Bawaan (Inventor Professional) | Autodesk Inventor Nastran *(Tidak Terpasang)* |
| --- | --- | --- |
| **Fokus utama** | Analisis cepat pada tingkat *part* (`.ipt`) dan *assembly* (`.iam`) untuk desain harian | Simulasi struktural, termal, kelelahan (*fatigue*), *buckling*, komposit, dan non-linear lanjutan |
| **Jenis studi bawaan** | *Static Analysis* (elastis linear) dan *Modal Analysis* (frekuensi alami) | Linear/non-linear statis, dinamis, *explicit*, komposit, rambat retak/kelelahan |
| **Model material** | Umumnya isotropik elastis linear (untuk komponen standar) | Isotropik, ortotropik, anisotropik, hiperelastis, plastisitas |
| **Antarmuka pengguna** | Terintegrasi penuh di tab `Environments → Stress Analysis` dengan alur kiri-ke-kanan | Ribbon & *Model Tree* Nastran khusus dengan kontrol solver lebih dalam |
| **Relevansi untuk StressTest** | **Acuan utama Tahap 1–4** (alur sederhana, elastis linear, cocok untuk pengguna SketchUp) | Referensi konseptual jangka panjang untuk studi kelayakan tahap retak (`#22`) |

---

## 2. Temuan Inti: Peta Urutan Alur Kerja (7 Tahap)

Pada lingkungan **Stress Analysis** bawaan Autodesk Inventor 2025, seluruh proses simulasi mengikuti urutan linier dari tab **`Environments → Stress Analysis`** (berkas *part* `.ipt` maupun *assembly* `.iam`).

```text
[1. Persiapan Model] ──▶ [2. Buat Studi] ──▶ [3. Tetapkan Bahan] ──▶ [4. Pasang Tumpuan]
         (.ipt/.iam)      (Static Analysis)     (Material/Override)    (Constraints)
                                                                              │
[7. Baca Hasil] ◀── [6. Buat Mesh & Hitung] ◀── [5. Beri Gaya/Beban] ◀────────┘
(Tegangan, Lendutan,   (Mesh View & Simulate)       (Loads: Force, dll.)
 Safety Factor, Animasi)
```

### Rincian Input–Output Tiap Tahap

| Tahap | Menu / Perintah di Inventor | Masukan Pengguna | Keluaran / Perubahan Status |
| --- | --- | --- | --- |
| **1. Persiapan Model** | Modeling `.ipt` / `.iam` | Geometri solid 3D bersih (tanpa tumpang-tindih), satuan dokumen konsisten (`mm`) | Bodi solid siap masuk lingkungan simulasi |
| **2. Buat Studi** | `Environments → Stress Analysis → Create Study` | Nama studi, tipe studi (**Static Analysis**), opsi deteksi kontak (*assembly*), mode desain | Terbentuk *browser node* studi baru beserta sub-pohon: *Materials*, *Constraints*, *Loads*, *Mesh*, *Results* |
| **3. Penetapan Bahan** | Panel **Material → Assign** | Pemilihan material standar atau *Override Material* ($E$, $\nu$, *Yield/Ultimate Strength*, $\rho$) | Material terikat ke komponen; ikon status kuning hilang bila valid |
| **4. Pemasangan Tumpuan** | Panel **Constraints** (`Fixed`, `Pin`, `Frictionless`) | Bidang, tepi, atau titik yang ditahan beserta jenis penahanan derajat kebebasan | Kondisi batas tercatat di pohon *Constraints* + glif panah/penahan di viewport 3D |
| **5. Pemberian Beban** | Panel **Loads** (`Force`, `Pressure`, `Moment`, `Gravity`, dll.) | Bidang/tepi target, arah vektor atau normal, besar gaya/beban (`N`, `MPa`, `N·mm`) | Beban tercatat di pohon *Loads* + panah vektor 3D pada model |
| **6. Pembagian Jaring & Hitung** | Panel **Mesh** (`Mesh Settings`, `Mesh View`) → **Solve → Simulate** | Ukuran jaring (*Average/Min Element Size*, *Grading Factor*) & eksekusi solver | Mesh tetrahedral 3D terbentuk; solver menghasilkan medan perpindahan & tegangan |
| **7. Pembacaan Hasil** | Panel **Result** & **Display** | Pemilihan jenis plot (*Von Mises*, *Displacement*, *Safety Factor*), skala deformasi, *Probe*, *Animate* | Peta warna 3D + legenda satuan, nilai *Min/Max*, animasi beban, dan ekspor laporan |

---

## 3. Peta Modul Arsitektur Teramati (*Out-of-Process*) & Antarmuka Otomatisasi

Berdasarkan inspeksi struktur aplikasi desktop (`rea inspect-desktop-application` dan manifes `.addin` di `C:\Program Files\Autodesk\Inventor 2025\Bin`, tanpa menyalin atau mendekompile kode hak cipta), fitur **Stress Analysis** di Inventor menerapkan arsitektur **5 lapis terpisah (*decoupled out-of-process*)**:

1. **Lapisan Add-In UI, Manajemen Studi & Pelacakan Perubahan:**
   - Ditandai oleh add-in `autodesk.simulationstressanalysis.inventor.addin` dengan pintu masuk `FEA_Application_Common.dll`, didukung `FEA_Addin_Utils.dll`, `FEAManager.dll`, `FEA_Logic.dll`, serta `FEA_Change_Machinery.dll` untuk menjaga sinkronisasi saat geometri CAD berubah.
2. **Lapisan Komunikasi & Server Komputasi Terpisah (*IPC / Out-of-Process*):**
   - Komputasi berat tidak dijalankan langsung di thread UI utama Inventor, melainkan dipisahkan melalui `FEACommunicator.dll`, `FEAComputeServer.exe`, dan `FEAComputeServerPS.dll` agar layar CAD tetap responsif.
3. **Lapisan Pembentuk Jaring 3D (*Volumetric Tetrahedral Mesher*):**
   - Didukung sub-modul khusus `Bin\VolMesh\` (`mg-tetra.exe`, `mg-tetra.dll`, `meshgems.dll`) yang mendiskritisasi geometri B-Rep solid menjadi elemen tetrahedral 3D.
4. **Lapisan Kernel Solver FEA:**
   - Menggunakan kernel `FEACSKernel10.dll` serta solver internal terbundel pada `Bin\NASTRANSolver\` (`Nastran.exe`, `AdskNastranCustomMKL.dll`, `pcglss.dll`) untuk menyusun matriks kekakuan $[K]\{u\} = \{F\}$ dan menghitung perpindahan serta tegangan.
5. **Lapisan Penangan Berkas Hasil & Templat Laporan Terstruktur:**
   - Berkas hasil dikelola melalui `FEAFilesHandler.exe`, sedangkan keluaran laporan HTML di `Design Data\Simulation\Report\` dipisah menjadi bagian terstruktur: `Main`, `Simulation`, `Configuration`, `Material`, `Constraint`, `Load`, `Contact`, `Shell`, `ReactionForces`, dan `Figure`.

### Pelajaran Arsitektur & Antarmuka Otomatisasi untuk StressTest Plugin

- **Pemisahan Proses Hitung dari Viewport UI (`#16`, `#18`):** Inventor sengaja memisahkan *mesher* (`mg-tetra.exe`) dan *solver* (`FEAComputeServer.exe` / `Nastran.exe`) ke proses terpisah di luar proses utama UI. Pola ini memvalidasi rancangan jembatan data `#18` di SketchUp agar proses Ruby + `Sketchup::Overlay` tidak membeku saat menghitung.
- **Lingkungan Kontekstual & Model Pohon Objek (*Browser Tree*):** Stress Analysis muncul di dalam aplikasi CAD utama (`Environments → Stress Analysis`) dengan pohon terstruktur (*Materials*, *Constraints*, *Loads*, *Mesh*, *Results*), sehingga pengguna bisa menyunting atau menekan (*suppress*) item satu per satu tanpa mengulang studi dari awal.
- **Pemisahan Kontrak Data Netral:** Pre-processor mengemas geometri, sifat mekanik, tumpuan, dan beban secara terstruktur sebelum dikirim ke solver — pola yang diadopsi langsung pada kontrak data `#16`.

---

## 4. Implikasi untuk StressTest Plugin SketchUp

Alur 7 tahap pada Inventor terlalu padat jika seluruhnya dibuka di panel samping SketchUp **Versi 1**, namun struktur logisnya dapat dipetakan secara bersih menjadi **4 langkah ringkas** di panel `StressTest`:

| Alur Inventor (7 Tahap) | Pemetaan di Panel StressTest SketchUp | Keputusan Ruang Lingkup |
| --- | --- | --- |
| 1. Persiapan Model | **1. Objek & Ukuran** *(sudah aktif via `Cek Dimensi` & `Daftar Bagian`)* | **Adopsi Versi 1:** pilih 1 `Group` / `ComponentInstance`, validasi dimensi lokal (mm). |
| 2. Buat Studi | Implisit otomatis (*Static Linear Analysis* tunggal per sesi objek) | **Adopsi Versi 1:** tanpa wizard *Create Study* berlapis agar ringkas; multi-studi ditunda ke versi berikutnya. |
| 3. Penetapan Bahan | **2. Bahan & Beban — Pilih Material** | **Adopsi Versi 1:** katalog bahan elastis linear isotropik bawaan (termasuk `Multipleks 20 mm`). |
| 4. Tumpuan + 5. Beban | **2. Bahan & Beban — Alat Pilih Bidang/Tepi 3D** | **Adopsi Versi 1:** jepit penuh (`Fixed`) + gaya terpusat/merata (`Force` dalam `N`). Jenis lain ditunda (lihat `02-spesifikasi-masukan.md` pada `#13`). |
| 6. Jaring Hitung & Hitung | **Tombol `Jalankan Analisis`** *(jembatan data `#18` + mesin hitung `#16`)* | **Adopsi Versi 1:** parameter mesh otomatis/bawaan yang stabil; kontrol mesh lanjutan di balik opsi lanjutan/tahap berikutnya. |
| 7. Pembacaan Hasil | **3. Hasil Analisis** + **4. Putar Simulasi** | **Adopsi Versi 1:** angka Max Stress (`MPa`), Max Displacement (`mm`), Status Aman/SF, peta warna 3D (`#19`), animasi (`#21`), dan ekspor MP4 (`#26`). |

---

## 5. Daftar Periksa Bukti (Untuk Lampiran PR `#12`)

Sebelum mengajukan PR ke cabang `rea/inventor-peta-modul`, lengkapi tangkapan layar dari Autodesk Inventor Professional 2025 pada direktori bukti PR:

- [x] Tangkapan layar `About Autodesk Inventor Professional 2025` (terverifikasi `Build: 498, Release: 2025.5`).
- [x] Tangkapan layar tab **`Analysis` (Stress Analysis)** pada *ribbon* Inventor 2025.5 (Nastran add-in terpisah tidak terpasang).
- [x] Tangkapan layar dialog **`Create New Study`** (`Static Analysis:1`, `Single Point`).
- [x] Verifikasi **Study Browser Tree** (`Materials`, `Constraints`, `Loads`, `Contacts`, `Shells`, `Mesh`) dan setup model 3D di viewport.
- [x] Tangkapan layar tampilan viewport 3D saat **Result** (`Von Mises Stress`, peta warna, dan legenda `MPa`) aktif.

### Kepatuhan Batas Aman REA

Seluruh catatan pada dokumen ini disusun menggunakan bahasa sendiri berdasarkan konsep antarmuka pengguna, alur kerja simulasi, dan spesifikasi perilaku fitur. Tidak ada kode program, hasil dekompilasi, pustaka biner, maupun berkas berhak cipta milik Autodesk yang disalin atau diunggah ke repositori ini.
