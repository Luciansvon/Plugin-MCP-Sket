# Skenario Beban Balok Acuan (`KASUS-01-PAPAN-KANTILEVER`)

Dokumen ini menetapkan satu skenario masukan uji yang identik dan dapat diulang untuk membandingkan tiga jalur pada tahap validasi elastis linear:

- Perhitungan rumus tangan (`#4`)
- Uji pembanding di Autodesk Inventor (`#15`)
- StressTest Plugin di SketchUp Desktop (`#20`)

Mengikuti struktur pencatatan pada [panduan pengujian](../README.md) dan tahapan di [roadmap pengembangan](../../docs/ROADMAP.md).

---

## 1. Identitas dan Tujuan Kasus Uji

- **ID kasus:** `KASUS-01-PAPAN-KANTILEVER`
- **Tujuan:** Mengukur respons lentur elastis sebuah papan kayu/multipleks kantilever saat satu ujungnya dijepit penuh dan ujung bebasnya diberi gaya beban vertikal ke bawah sebesar `150 N`.
- **Rentang uji:** Elastis linear statis (tanpa memperhitungkan retak, plastisitas, atau kegagalan sambungan).

---

## 2. Model Acuan dan Orientasi Sumbu Lokal

- **Berkas model resmi:** [papan-test.skp](papan-test.skp)
- **Sidik berkas (SHA-256):** `43c2025512211d4c7be5e46966b5b5632ebf8efd30d5e8ceb9acdb194034207b`
- **Struktur entitas:** 1 `Group` utuh (6 bidang) dengan transformasi identitas (`0°`, sejajar sumbu global SketchUp).

| Sumbu Lokal | Warna di SketchUp | Peran Dimensi | Ukuran (mm) | Rentang Koordinat |
| --- | --- | --- | --- | --- |
| **X** | Merah | Panjang bentang ($L$) | `1381 mm` | `0 mm` hingga `1381 mm` |
| **Y** | Hijau | Lebar papan ($b$) | `994 mm` | `0 mm` hingga `994 mm` |
| **Z** | Biru | Tebal papan ($h$) | `20 mm` | `0 mm` hingga `20 mm` |

```text
Tumpuan jepit penuh (X = 0 mm)
          ║═══════════════════════════════════════════════●  Ujung bebas (X = 1381 mm)
          ║   L = 1381 mm · b = 994 mm · h = 20 mm        ↓
          ║                                               Gaya beban total 150 N (-Z)
```

---

## 3. Material Acuan dan Sumber Data Elastis

- **Nama material acuan:** `Multipleks 20 mm (Acuan Isotropik Linear Tahap 1)`
- **Sumber rujukan:**
  - *Handbook of Finnish Plywood* (Finnish Forest Industries Federation / VTT, standar **EN 636** dan **EN 323** untuk panel multipleks birch struktural ketebalan `18–21 mm` pada kondisi acuan kelembapan relatif `65%` dan suhu `20 °C`).
  - Rentang rasio Poisson panel multipleks birch untuk pemodelan elemen hingga mekanika kayu (`0,30–0,45`).

> **Catatan model material Tahap 1:** Multipleks asli di lapangan bersifat ortotropik (kekakuan sejajar dan tegak lurus arah serat muka berbeda). Khusus untuk uji validasi dasar tiga arah pada Tahap 1—agar masukan pada rumus tangan (`#4`), Autodesk Inventor (`#15`), dan StressTest Plugin (`#20`) **100% seragam**—material disepakati memakai pendekatan **elastis linear isotropik** dengan satu set nilai tetap di bawah ini.

| Parameter | Simbol | Nilai Tetap | Satuan | Keterangan Sumber |
| --- | --- | --- | --- | --- |
| **Modulus elastis** | $E$ | `9858` | `MPa` (`N/mm²`) | Mengacu $E_m$ sejajar serat muka multipleks birch `21 mm` (*Handbook of Finnish Plywood*, rentang `18–21 mm`: `9858–10048 MPa`). |
| **Rasio Poisson** | $\nu$ | `0.35` | *(tanpa satuan)* | Nilai tengah acuan pemodelan elemen hingga panel birch (`0,30–0,45`). |
| **Modulus geser turunan** | $G$ | `3651.11` | `MPa` (`N/mm²`) | Dihitung otomatis dari hubungan isotropik $G = E / (2(1 + \nu))$. |
| **Batas kuat lentur acuan** | $f_{m,k}$ | `35` | `MPa` (`N/mm²`) | Diambil di dalam rentang kekuatan lentur karakteristik EN 636 (`30–41 MPa`) sebagai batas rujukan status aman elastis. |
| **Massa jenis** | $\rho$ | `680` | `kg/m³` | Massa jenis rata-rata resmi multipleks birch EN 323 (`680 kg/m³` = `6.80e-7 kg/mm³`). |

---

## 4. Kondisi Batas (Tumpuan Jepit Penuh)

- **Jenis tumpuan:** Jepit penuh (*Fixed Constraint* pada Autodesk Inventor: seluruh derajat kebebasan translasi $u_x = u_y = u_z = 0$ dan rotasi $\theta_x = \theta_y = \theta_z = 0$ ditahan).
- **Bidang yang dijepit:** Seluruh permukaan bidang sisi pendek di pangkal papan pada **`X = 0 mm`** (ukuran bidang `994 × 20 mm`, meliputi rentang `Y = 0..994 mm` dan `Z = 0..20 mm`).

---

## 5. Gaya Beban dan Asumsi Uji Dasar

- **Besar gaya total:** **`150 N`** (seratus lima puluh newton, setara beban sekitar `15,29 kg` pada $g = 9{,}81\text{ m/s}^2$).
- **Arah gaya:** Vertikal lurus **ke bawah** searah sumbu **`-Z`**, yaitu vektor gaya $(F_x,\; F_y,\; F_z) = (0,\; 0,\; -150)\text{ N}$.
- **Lokasi penerapan beban:** Terdistribusi merata sepanjang **garis tepi atas ujung bebas** pada **`X = 1381 mm, Z = 20 mm`** (membentang dari `Y = 0 mm` sampai `Y = 994 mm`).
  - *Catatan untuk uji Autodesk Inventor (`#15`):* Jika penerapan gaya di Inventor lebih praktis ditempatkan merata pada **bidang ujung bebas** (`X = 1381 mm`, luas `994 × 20 mm`) daripada garis tepi atas, pastikan total gaya tetap tepat **`150 N`** ke arah **`-Z`** dan catat pilihan penerapannya pada laporan `#15`.
- **Berat sendiri (gravitasi):** **Dinonaktifkan / tidak diikutkan** pada skenario dasar Tahap 1 ini agar rumus balok sederhana (`#4`), Autodesk Inventor (`#15`), dan StressTest Plugin (`#20`) membandingkan respons beban murni `150 N` tanpa selisih akibat gravitasi tambahan.

---

## 6. Konsistensi Satuan untuk Tahap Berikutnya

Pastikan ketiga jalur (`#4`, `#15`, dan `#20`) memakai konversi satuan yang konsisten sebelum membandingkan angka hasil:

| Besaran | Satuan Wajib Dokumen | Konversi Setara |
| --- | --- | --- |
| Panjang / Dimensi / Lendutan | `mm` | `1 m = 1000 mm`, `1 inchi = 25.4 mm` |
| Gaya Beban | `N` | `1 kN = 1000 N` |
| Tegangan / Modulus Elastis | `MPa` | `1 MPa = 1 N/mm² = 10⁶ Pa` |
| Massa Jenis | `kg/m³` | `680 kg/m³ = 6.80 × 10⁻⁷ kg/mm³` |

Perhitungan nilai acuan lendutan dan tegangan beserta rentang toleransi resmi dicatat terpisah pada `tests/balok-acuan/nilai-acuan.md` (`#4`) setelah hasil uji pembanding Autodesk Inventor (`#15`) tersedia.
