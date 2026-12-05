# REA Tahap 3 — Mekanisme Jaring Hitung, Hasil Angka, Peta Warna, dan Animasi di Inventor

> **Isu GitHub:** `#14` · **Cabang PR target:** `rea/inventor-hitung-dan-visual`  
> **Status:** Terverifikasi langsung di **Autodesk Inventor Professional 2025** (2025.5, Build 498 / 29.50.49800.0000) pada *Mesh Settings*, *Convergence Settings*, *Color Bar*, dan *Animate Results* dengan bukti tangkapan layar pada PR #38.
> **Dokumen terkait:** [Indeks REA Inventor](README.md) · `01-peta-modul-dan-alur.md` (`#12`) · `02-spesifikasi-masukan.md` (`#13`) · [Skenario Papan Acuan](../../tests/balok-acuan/kasus-uji.md)

---

## 1. Identitas Lingkungan

- **Perangkat lunak:** Autodesk Inventor Professional 2025 (`2025.5 Update`, build `29.50.49800.0000`, Bahasa Inggris).
- **Lingkungan simulasi:** *Stress Analysis — Static Analysis* bawaan edisi Professional.
- **Sistem operasi:** Windows 11 Home Single Language 64-bit (build `26200`).
- **Keterkaitan dengan isu lain:** Temuan pada dokumen ini menjadi acuan langsung untuk uji pembanding `#15`, pemilihan mesin hitung `#16`, jembatan data `#18`, lapisan peta warna 3D `Sketchup::Overlay` (`#19`), pemutaran simulasi (`#21`), dan ekspor video MP4 (`#26`).

---

## 2. Temuan Inti: Mekanisme Hitung & Visualisasi

### 2.1 Mekanisme Jaring Hitung (*Meshing*)

Pada *Stress Analysis* Inventor, geometri solid 3D dipecah menjadi elemen hingga **tetrahedral 3D** (*curved mesh elements* / elemen berorde tinggi yang mengikuti lengkungan geometri). Dari inspeksi direktori aplikasi (`Bin\`), Inventor mendelegasikan pembangkitan jaring volumetrik ke proses mesher terpisah (`Bin\VolMesh\mg-tetra.exe` / `meshgems.dll`), lalu menjalankan perhitungan pada kernel solver terpisah (`FEACSKernel10.dll` dan solver internal `Bin\NASTRANSolver\Nastran.exe`) serta mengelola berkas hasilnya lewat `FEAFilesHandler.exe`. Pemisahan proses hitung dari rendering viewport ini memperkuat alasan mengapa SketchUp (`#16`, `#18`, `#19`) sebaiknya memisahkan eksekusi mesher/solver dari lapisan visual `Sketchup::Overlay`.

- **Parameter Jaring Bawaan (*Mesh Settings*):**
  - **Average Element Size:** Ukuran rata-rata sisi elemen relatif terhadap dimensi total model (umumnya fraksi dari panjang diagonal kotak pembatas benda, terverifikasi bawaan **`0.100`** (`10%`)).
  - **Minimum Element Size:** Batas ukuran terkecil sebagai fraksi dari *Average Element Size* (mencegah elemen terlalu kecil pada fitur sempit yang tidak kritis).
  - **Grading Factor:** Rasio pertumbuhan ukuran elemen dari area rapat ke area longgar (terverifikasi bawaan **`1.500`**, menjaga transisi ukuran elemen tetap halus).
  - **Maximum Turn Angle:** Sudut belok maksimum elemen pada permukaan lengkung (terverifikasi bawaan **`60.00 deg`**).
  - **Create Curved Mesh Elements:** Mengaktifkan simpul tengah (*mid-side nodes* / elemen kuadratik) agar hasil lendutan dan tegangan jauh lebih akurat pada elemen melengkung maupun papan tipis seperti `1381 × 994 × 20 mm`.
- **Perapatan di Bagian Kritis (*Local Mesh Control*):**
  - Pengguna dapat memilih permukaan atau tepi tertentu (misalnya pangkal jepit `X = 0 mm` tempat momen lentur maksimum terjadi) untuk diberi ukuran elemen absolut yang lebih kecil daripada ukuran global.
  - Khusus geometri tipis seperti papan `20 mm`, penting memastikan minimal ada **2–3 lapis elemen** pada arah ketebalan ($Z$) agar perilaku lentur tidak mengalami penguncian geser (*shear locking*) jika memakai elemen tetrahedral linear.
- **Pengecekan Kestabilan Hasil (*Convergence Settings*):**
  - Inventor menyediakan *Automatic Mesh Convergence* (mengulang pemecahan mesh sampai perubahan nilai target seperti *Von Mises Stress* atau *Displacement* berada di bawah ambang persentase tertentu, bawaan Inventor: `Stop Criteria = 10.000%`, `Maximum Number of h Refinements = 0`, `h Refinement Threshold = 0.750`).
  - Secara manual (wajib dilakukan pada `#15`), kestabilan diperiksa dengan menjalankan simulasi pada **minimal 2 tingkat kerapatan mesh** (misalnya *mesh bawaan* vs *mesh lebih rapat* terutama di sekitar pangkal jepit) lalu memastikan angka lendutan dan tegangan konvergen.

### 2.2 Jenis Keluaran Angka (*Result Types*) dan Satuan

| Kategori Hasil di Inventor | Sub-Hasil Utama | Satuan Baku | Makna Fisik & Kapan Dipakai |
| --- | --- | --- | --- |
| **Stress** *(Tegangan)* | **Von Mises Stress** | `MPa` (`N/mm²`) | Tegangan ekivalen skalar untuk menilai kedekatan terhadap batas luluh/kuat material isotropik. |
| **Stress** *(Tegangan)* | **1st Principal Stress** & **3rd Principal Stress** | `MPa` (`N/mm²`) | Tegangan tarik maksimum (`1st`) dan tekan maksimum (`3rd`); penting untuk material getas/kayu. |
| **Stress** *(Tegangan)* | Komponen sumbu ($\sigma_{xx}, \sigma_{yy}, \sigma_{zz}, \tau_{xy}, \tau_{xz}, \tau_{yz}$) | `MPa` (`N/mm²`) | Melihat tegangan lentur searah sumbu papan (misal $\sigma_{xx}$ sepanjang bentang $L$). |
| **Displacement** *(Lendutan)* | **Displacement (Total)** & komponen **$X, Y, Z$** | `mm` | Besar pergeseran dari bentuk awal. Pada `KASUS-01`, fokus utama adalah pergeseran total dan komponen sumbu **`Z`** (`-Z`) di ujung bebas. |
| **Safety Factor** *(Faktor Keamanan)* | **Safety Factor** | *(tanpa satuan)* | Perbandingan batas kuat material terhadap tegangan kerja ($\text{SF} = \sigma_{\text{batas}} / \sigma_{\text{Von Mises}}$). Nilai `< 1` menandakan zona kritis/gagal. |
| **Strain** *(Regangan — lanjutan)* | *Equivalent / Principal Strain* | *(tanpa satuan / `mm/mm`)* | Deformasi relatif per satuan panjang. |

### 2.3 Pola Peta Warna dan Legenda (*Color Bar & Markers*)

- **Gradasi Peta Warna Tegangan & Lendutan:**
  - Memakai spektrum pelangi teknik standar dari nilai terendah ke tertinggi: **Biru (rendah/aman) → Sian → Hijau → Kuning → Merah (tinggi/kritis)**.
  - Nilai minimum dan maksimum otomatis dipetakan ke ujung bawah (biru) dan ujung atas (merah) legenda, atau dapat dikunci manual ke rentang tertentu oleh pengguna.
- **Inversi Warna pada *Safety Factor*:**
  - Untuk *Safety Factor*, makna aman terbalik: nilai besar berarti aman (**Biru/Hijau**), sedangkan nilai rendah (`< 1` hingga `~1.5`) berisiko gagal sehingga ditandai **Merah/Kuning**.
- **Gaya Tampilan Kontur (*Shading*):**
  - *Smooth Shading* (transisi warna halus kontinu pada permukaan) dan *Contour Shading* (pita warna diskrit berbatas tegas untuk membaca rentang angka dengan cepat).
- **Legenda & Penanda Titik (*Color Bar, Min/Max, Probe*):**
  - Legenda ditempatkan di sisi viewport dengan judul metrik, satuan (`MPa`, `mm`, atau tanpa satuan), dan angka batas tiap segmen warna.
  - Penanda **`Max`** dan **`Min`** menunjuk langsung koordinat 3D lokasi nilai ekstrem (misalnya *Max Stress* di pangkal jepit `X = 0` dan *Max Displacement* di ujung bebas `X = 1381`).
  - Alat **`Probe`** memungkinkan pengguna mengeklik titik mana pun di permukaan mesh untuk membaca angka eksak di lokasi tersebut.

### 2.4 Mekanisme Animasi Perubahan Bentuk (*Deformation & Animation*)

- **Skala Perbesaran Lendutan (*Displacement Scale*):**
  - Karena lendutan struktur nyata sering hanya beberapa milimeter (atau fraksi milimeter), Inventor menyediakan pilihan skala visualisasi:
    - **`Undeformed`**: bentuk awal tanpa pergeseran posisi simpul.
    - **`Actual (1×)`**: pergeseran sesuai skala ukuran nyata (`1:1`).
    - **`Adjusted (×0.5, ×1, ×2, ×5)`**: perbesaran otomatis agar pola lengkungan dan arah lendutan terlihat jelas di layar.
- **Mekanisme Langkah Bingkai (*Steps / Frames*):**
  - Untuk *Static Analysis* linear elastis, animasi bekerja dengan melakukan **interpolasi linear** vektor perpindahan $\{u\}$ dan skala warna dari faktor beban `0%` (posisi awal, warna minimum) hingga `100%` (lendutan penuh & peta warna puncak) selama sejumlah langkah (*Steps*, terverifikasi nilai bawaan dialog **`Animate Results`**: `Steps = 10`, `Speed = Normal`, opsi `Show Original` aktif, serta tombol Play / Stop / Record).
  - Pengguna dapat mengatur kecepatan putar (*Speed*) dan merekam rangkaian bingkai tersebut menjadi video (*Record*).

---

## 3. Implikasi Desain untuk StressTest Plugin SketchUp

Hasil pembedahan tahap ini langsung mengarahkan perancangan `#19` (`Sketchup::Overlay`), `#21` (pemutaran simulasi), dan `#26` (ekspor video MP4):

| Aspek Visual & Hitung | Adopsi pada **Versi 1** (`#18`, `#19`, `#21`, `#26`) | Ditunda ke **Tahap Berikutnya** |
| --- | --- | --- |
| **Mesh & Solver** | Gunakan elemen 3D/mesh yang tahan lentur papan tipis (atau kuadratik/halus) dengan kepadatan otomatis yang tervalidasi terhadap `#4` & `#15`. | Kontrol *Local Mesh Refinement* manual per bidang dan studi konvergensi otomatis multi-iterasi. |
| **Keluaran Angka Panel** | Tampilkan **Tegangan Maksimum (`MPa`)**, **Lendutan Ujung (`mm`)**, **Faktor Keamanan**, dan lencana **Status Aman / Kritis** (`SF >= 1` vs `< 1`). | Pilihan *1st/3rd Principal Stress*, komponen tegangan 6 arah ($\sigma_{xx} \dots \tau_{yz}$), dan *Equivalent Strain*. |
| **Peta Warna 3D (`#19`)** | Render gradasi **Biru → Hijau → Kuning → Merah** di `Sketchup::Overlay` disertai legenda rentang nilai (`MPa` / `mm`) dan penanda titik **Max**. | Alat *Probe* klik-titik bebas pada permukaan mesh 3D dan mode pita *Contour Shading* diskrit. |
| **Skala Deformasi & Animasi (`#21`)** | Interpolasi linear `0% → 100%` dengan penggeser (*slider*), tombol putar/jeda, dan opsi skala **`Actual (1×)`** serta perbesaran otomatis (`Adjusted`). | Mode pemutaran siklik/dinamis non-linear atau efek rambat retak tervalidasi. |
| **Label Retak / Patah** | Jika ada prototipe awal visual retak sebelum solver retak (`#22`) tervalidasi, **wajib tampilkan label `Ilustrasi retak`**. | Simulasi awal retak, jalur rambat retak, dan pemisahan komponen berbasis data uji (`#22`). |
| **Ekspor Video (`#26`)** | Pemotretan bingkai 3D sepanjang tahap `0% → 100%` sesuai sudut kamera terpilih ke format **MP4**. | Jalur kamera sinematik multi-keyframe kompleks di luar *Scenes* & orbit halus. |

---

## 4. Daftar Periksa Bukti (Untuk Lampiran PR `#14`)

Sebelum mengajukan PR ke cabang `rea/inventor-hitung-dan-visual`, lengkapi tangkapan layar dari Autodesk Inventor Professional 2025:

- [x] Tangkapan layar dialog **`Mesh Settings`** (`0.100 / 0.200 / 1.500 / 60.00 deg`) serta tampilan **`Mesh View`** pada 2 kerapatan jaring (`996` elemen dan `12,976` elemen).
- [x] Tangkapan layar dialog **`Convergence Settings`** (`Max h Refinements = 0`, `Stop Criteria = 10.000%`, `Threshold = 0.750`) dan uji 2 tingkat kerapatan jaring.
- [x] Tangkapan layar plot **Von Mises Stress**, **Displacement**, dan **Safety Factor** lengkap dengan **Color Bar / Legenda** serta penanda **`Min`/`Max`**.
- [x] Tangkapan layar dialog **`Animate Results`** (`Speed = Normal`, `Steps = 10`, `Show Original`) dan pita *Display* (`Adjusted x1`, `Smooth Shading`, `Color Bar`).

### Kepatuhan Batas Aman REA

Seluruh uraian dalam dokumen ini menjelaskan mekanisme konseptual, satuan keluaran, pola peta warna, serta perilaku animasi dari sudut pandang pengguna dan spesifikasi teknis. Tidak ada kode sumber, hasil dekompilasi, atau aset berhak cipta milik Autodesk yang disalin ke repositori ini.
