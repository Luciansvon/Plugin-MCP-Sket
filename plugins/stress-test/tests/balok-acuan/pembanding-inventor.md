# Kunci Jawaban Pembanding Autodesk Inventor (`KASUS-01-PAPAN-KANTILEVER`)

> **Isu GitHub:** `#15` (REA Tahap 4) · **Cabang:** `rea/inventor-pembanding-papan`  
> **Status:** Terverifikasi di **Autodesk Inventor Professional 2025** (`2025.5`, Build `498` / `29.50.49800.0000`) pada **2 tingkat kerapatan jaring** (`0.100` dan `0.040`).  
> **Dokumen terkait:** [Skenario uji resmi (`kasus-uji.md`)](kasus-uji.md) · [Panduan pengujian](../README.md) · [Roadmap pengembangan](../../docs/ROADMAP.md) · [Indeks REA Inventor](../../docs/rea-inventor/README.md)

---

## 1. Identitas Lingkungan & Verifikasi Masukan

| Item | Nilai Terverifikasi dari Laporan Resmi Inventor |
| --- | --- |
| **Perangkat lunak** | Autodesk Inventor Professional 2025 (`2025.5`, Build `295498000, 498`) |
| **Jenis studi** | *Static Analysis* — `Single Point`, *Detect and Eliminate Rigid Body Modes* = `No` |
| **Sistem operasi** | Windows 11 Home Single Language 64-bit (build `26200`) |
| **Model geometri** | Papan solid persegi panjang **`1381 × 994 × 20 mm`** (Luas `2,840,430 mm²`, Volume `27,454,300 mm³`) |
| **Massa & pusat massa** | **`18.6689 kg`**, *Center of Gravity* `x = 690.5 mm, y = 497 mm, z = 10 mm` |
| **Material** | `Multipleks 20 mm (Acuan Tahap 1)` — $E = 9858\text{ MPa}$ (`9.858 GPa`), $\nu = 0.35$, $G = 3651.11\text{ MPa}$ (`3.65111 GPa`), *Yield Strength* $= 35\text{ MPa}$, *Ultimate Tensile Strength* $= 35\text{ MPa}$, $\rho = 680\text{ kg/m}^3$ (`0.68 g/cm³`) |
| **Tumpuan** | `Fixed Constraint:1` pada seluruh bidang sisi pendek pangkal papan **`X = 0 mm`** (`994 × 20 mm`) |
| **Gaya beban** | `Force:1` total **`150.000 N`** searah **`-Z`** (`Fx = 0.000 N`, `Fy = 0.000 N`, `Fz = -150.000 N`) diterapkan pada **garis tepi atas ujung bebas** (`X = 1381 mm, Z = 20 mm`, `Y = 0..994 mm`) |
| **Berat sendiri (gravitasi)** | **Dinonaktifkan** (tidak ditambahkan beban gravitasi, 100% seragam dengan [kasus-uji.md](kasus-uji.md)) |

---

## 2. Pemeriksaan Keseimbangan Gaya Reaksi (*Equilibrium Check*)

Sebelum membandingkan hasil tegangan dan lendutan, kesetimbangan statis pada `Fixed Constraint:1` (`X = 0 mm`) diperiksa dari tabel *Reaction Force and Moment on Constraints*:

| Tingkat Jaring | Gaya Reaksi Total | Komponen Gaya Reaksi $(R_x, R_y, R_z)$ | Momen Reaksi Total | Komponen Momen $(M_x, M_y, M_z)$ | Acuan Analitik ($F = 150\text{ N}$, $M = F \cdot L = 207.15\text{ N}\cdot\text{m}$) |
| --- | --- | --- | --- | --- | --- |
| **Mesh 1 (Bawaan `0.100`)** | `147.427 N` | `(0, 0, +147.427) N` | `207.134 N·m` | `(0, -207.134, 0) N·m` | Gaya `-1.72%`, Momen `-0.008%` (**Valid**) |
| **Mesh 2 (Rapat `0.040`)** | **`150.000 N`** | **`(0, 0, +150.000) N`** | **`207.150 N·m`** | **`(0, -207.150, 0) N·m`** | Gaya `0.00%`, Momen `0.000%` (**Eksak**) |

---

## 3. Hasil Simulasi 2 Tingkat Kerapatan Jaring (Uji Konvergensi)

Kedua pengujian memakai `Min. Element Size = 0.2`, `Grading Factor = 1.5`, `Max. Turn Angle = 60 deg`, dan `Create Curved Mesh Elements = Yes` (elemen tetrahedral kuadratik).

| Metrik Hasil | Mesh 1 (Bawaan `0.100`) | Mesh 2 (Rapat `0.040`) | Perubahan (Mesh 1 → Mesh 2) | Lokasi Titik Ekstrem & Catatan |
| --- | --- | --- | --- | --- |
| **Jumlah Simpul (*Nodes*)** | `2,147` | **`22,073`** | `10.28×` | — |
| **Jumlah Elemen (*Elements*)** | `996` | **`12,976`** | `13.03×` | — |
| **Lendutan Total Maksimum** | `18.7395 mm` | **`18.8534 mm`** | **`+0.61%`** *(stabil)* | Ujung bebas `X = 1381 mm` |
| **Lendutan Arah Z Minimum ($u_z$)** | `-18.7384 mm` | **`-18.8523 mm`** | **`+0.61%`** | Ke arah `-Z` sesuai arah beban |
| **Tegangan Von Mises Maksimum** | `2.93833 MPa` | **`3.06890 MPa`** | `+4.44%` | Dekat pangkal jepit `X = 0 mm` (Min: `0.0203 MPa` di ujung bebas) |
| **Tegangan Utama 1st Principal Maks** | `4.22501 MPa` | **`3.72390 MPa`** | `-11.86%` | Sisi tarik pangkal jepit `X = 0 mm` |
| **Tegangan Utama 3rd Principal Min** | `-4.26544 MPa` | **`-3.91330 MPa`** | `-8.26%` | Sisi tekan pangkal jepit `X = 0 mm` |
| **Tegangan Lentur Aksial ($\sigma_{xx}$)** | `-4.258 .. +4.217 MPa` | **`-3.845 .. +3.720 MPa`** | — | Searah bentang $L$ (sumbu $X$) |
| **Faktor Keamanan Minimum (*Safety Factor*)** | `11.9115 ul` | **`11.4047 ul`** | `-4.25%` | Terhadap *Yield Strength* `35 MPa` (**AMAN**; batas legenda tampilan `15 ul`) |

> **Kesimpulan kestabilan jaring:** Perbedaan lendutan maksimum antara Mesh 1 (`996` elemen) dan Mesh 2 (`12,976` elemen) hanya **`0.61%`**, sedangkan gaya & momen reaksi pada Mesh 2 tepat **`150.000 N`** dan **`207.150 N·m`**. Hasil Mesh 2 (`0.040`) layak dipakai sebagai **kunci jawaban pembanding resmi Inventor** untuk `#4` dan `#20`.

---

## 4. Perbandingan Awal Terhadap Rumus Tangan (`#4`)

Mengacu pada rumus tangan untuk `KASUS-01-PAPAN-KANTILEVER` (`1381 × 994 × 20 mm`, $E = 9858\text{ MPa}$, $\nu = 0.35$, $F = 150\text{ N}$, $f_{m,k} = 35\text{ MPa}$):

| Parameter Uji | Rumus Tangan (`#4`) | Autodesk Inventor Mesh 2 (`#15`) | Selisih & Penjelasan Fisik |
| --- | --- | --- | --- |
| **Lendutan ujung bebas ($\delta_{\max}$)** | `20.16 mm` *(balok Euler–Bernoulli)*<br>`17.69 mm` *(batas pelat lebar $1-\nu^2$)* | **`18.85 mm`** (`18.8534 mm`) | Berada **tepat di tengah rentang teoretis `[17.69, 20.16] mm`** (`-6.48%` dari rumus balok ramping dan `+6.58%` dari batas pelat lebar karena dua tepi panjang $Y$ bebas melengkung). |
| **Tegangan maksimum ($\sigma_{\max}$)** | `3.13 MPa` (`3.1260 MPa`, tegangan lentur nominal $\frac{Mc}{I}$) | **`3.07 MPa`** (*Von Mises* `3.0689 MPa`)<br>`3.72 / -3.91 MPa` (*1st/3rd Principal* / $\sigma_{xx}$) | *Von Mises* puncak hanya berselisih **`-1.83%`** terhadap nominal balok `3.13 MPa`, karena tegangan transversal $\sigma_{yy}, \sigma_{zz}$ akibat pengekangan Poisson di bidang jepit `X = 0` sedikit menurunkan *Von Mises* sementara menaikkan komponen utama lokal $\sigma_{xx}$. |
| **Faktor keamanan (SF)** | `11.20×` (`35 / 3.1260`) | **`11.40×`** (`11.4047 ul`) | Selisih **`+1.83%`** — kedua jalur konsisten menyatakan papan **AMAN** jauh di batas elastis linear. |

---

## 5. Daftar Bukti Visual (Terlampir di PR `#15`)

- **Peta warna tegangan *Von Mises* (Mesh 1 & Mesh 2):** menunjukkan zona kritis merah di pangkal jepit `X = 0 mm` dan zona biru aman di ujung bebas (`Max: 2.938 MPa` → `3.069 MPa`).
- **Peta warna lendutan total (*Displacement* Mesh 1 & Mesh 2):** menunjukkan pola pergeseran progresif dari `0 mm` di `X = 0` hingga puncak `18.74 mm` (Mesh 1) dan `18.85 mm` (Mesh 2) di ujung bebas `X = 1381 mm`.
- **Peta warna *Safety Factor* (Mesh 1 & Mesh 2):** menunjukkan nilai minimum `11.91 ul` (Mesh 1) dan `11.40 ul` (Mesh 2) di pangkal jepit.
