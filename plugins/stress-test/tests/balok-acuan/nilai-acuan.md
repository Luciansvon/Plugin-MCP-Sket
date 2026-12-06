# Nilai Acuan Lendutan dan Tegangan Balok (`KASUS-01-PAPAN-KANTILEVER`)

> **Status dokumen** — Perbandingan rumus tangan dan Inventor tersedia. Toleransi pembanding untuk papan acuan 150 N sudah disepakati.

Dokumen ini mencatat perhitungan analitik dan [hasil pembanding Inventor #15](pembanding-inventor.md) untuk skenario [kasus-uji.md](kasus-uji.md) pada model [papan-test.skp](papan-test.skp). Panduan pencatatan tersedia di [panduan pengujian](../README.md) dan [roadmap pengembangan](../../docs/ROADMAP.md).

---

## 1. Ringkasan Masukan (`KASUS-01-PAPAN-KANTILEVER`)

| Parameter | Nilai | Satuan |
| --- | --- | --- |
| Panjang bentang ($L$, sumbu X) | `1381` | `mm` |
| Lebar papan ($b$, sumbu Y) | `994` | `mm` |
| Tebal papan ($h$, sumbu Z) | `20` | `mm` |
| Modulus elastis ($E$) | `9858` | `MPa` (`N/mm²`) |
| Rasio Poisson ($\nu$) | `0.35` | *(tanpa satuan)* |
| Modulus geser turunan ($G$) | `3651.11` | `MPa` (`N/mm²`) |
| Batas kuat lentur acuan ($f_{m,k}$) | `35` | `MPa` (`N/mm²`) |
| Massa jenis ($\rho$) | `680` | `kg/m³` |
| Tumpuan | Jepit penuh di `X = 0 mm` | — |
| Gaya beban total ($F$) | `150` arah `-Z` sepanjang tepi atas ujung bebas di `X = 1381 mm, Z = 20 mm` | `N` |
| Berat sendiri (gravitasi) | Dinonaktifkan pada uji dasar Tahap 1 | — |

---

## 2. Langkah Perhitungan Rumus Tangan

### 2.1 Sifat Penampang Persegi Panjang

- **Luas penampang ($A$):**
  $$A = b \cdot h = 994 \times 20 = 19{.}880{,}00\text{ mm}^2$$
- **Momen inersia terhadap sumbu lentur ($I$):**
  $$I = \frac{b \cdot h^3}{12} = \frac{994 \times 20^3}{12} = 662{.}666{,}67\text{ mm}^4$$
- **Jarak serat terluar ($c$):**
  $$c = \frac{h}{2} = \frac{20}{2} = 10\text{ mm}$$
- **Modulus penampang ($W$):**
  $$W = \frac{I}{c} = \frac{b \cdot h^2}{6} = \frac{994 \times 20^2}{6} = 66{.}266{,}67\text{ mm}^3$$
- **Rasio geometri papan:**
  - $L / b = 1381 / 994 \approx 1{,}39$ (pelat lebar)
  - $L / h = 1381 / 20 = 69{,}05$ (pelat tipis)

### 2.2 Momen Lentur dan Gaya Geser Maksimum di Pangkal Jepit (`X = 0 mm`)

- **Gaya geser maksimum ($V_{\max}$):**
  $$V_{\max} = F = 150\text{ N}$$
- **Momen lentur maksimum ($M_{\max}$):**
  $$M_{\max} = F \cdot L = 150 \times 1381 = 207{.}150{,}00\text{ N}\cdot\text{mm} = 207{,}15\text{ N}\cdot\text{m}$$

### 2.3 Lendutan Ujung Bebas (`X = 1381 mm`)

1. **Rumus balok ramping Euler–Bernoulli**
   $$\delta_{\text{balok}} = \frac{F \cdot L^3}{3 \cdot E \cdot I} = \frac{150 \times 1381^3}{3 \times 9858 \times 662{.}666{,}67} = 20{,}1589\text{ mm} \approx \mathbf{20{,}16\text{ mm}}$$

2. **Pendekatan pelat isotropik dengan kelengkungan melintang nol**
   Pada pendekatan ideal ini, kekakuan lentur efektif sepanjang bentang menjadi $EI/(1-\nu^2)$. Dengan $1 - 0{,}35^2 = 0{,}8775$, hasil perkiraannya adalah
   $$\delta_{\text{pelat}} = \delta_{\text{balok}} \cdot (1 - \nu^2) = 20{,}1589 \times 0{,}8775 = 17{,}6894\text{ mm} \approx \mathbf{17{,}69\text{ mm}}$$

3. **Kontribusi deformasi geser melintang Timoshenko ($\kappa = 5/6$):**
   $$\delta_{\text{geser}} = \frac{F \cdot L}{\kappa \cdot G \cdot A} = \frac{150 \times 1381}{(5/6) \times 3651{,}11 \times 19{.}880} = 0{,}0034\text{ mm}$$
   Kontribusi geser hanya sekitar `0,02%` dari lendutan lentur sehingga dapat diabaikan pada papan setipis ini ($L/h = 69{,}05 \gg 10$).

Kedua model analitik memberikan perkiraan lendutan berdasarkan asumsi lentur masing-masing. Lihat [rumus lendutan balok MIT](https://ocw.mit.edu/courses/1-050-solid-mechanics-fall-2004/resources/emech10_04/) dan [kekakuan lentur pelat MIT](https://ocw.mit.edu/courses/2-080j-structural-mechanics-fall-2013/de27f1d8f647ff995771d4b8d48d34bc_MIT2_080JF13_Recitation5.pdf#page=1).

### 2.4 Tegangan Maksimum dan Faktor Keamanan di Pangkal Jepit (`X = 0 mm`)

- **Tegangan lentur maksimum nominal ($\sigma_{\max}$):**
  $$\sigma_{\max} = \frac{M_{\max} \cdot c}{I} = \frac{6 \cdot F \cdot L}{b \cdot h^2} = \frac{207{.}150 \times 10}{662{.}666{,}67} = 3{,}1260\text{ MPa} \approx \mathbf{3{,}13\text{ MPa}}$$
- **Tegangan geser maksimum nominal pada sumbu netral ($\tau_{\max}$):**
  $$\tau_{\max} = \frac{3 \cdot V_{\max}}{2 \cdot A} = \frac{3 \times 150}{2 \times 19{.}880} = 0{,}0113\text{ MPa}$$
- **Faktor keamanan lentur terhadap batas acuan $f_{m,k} = 35\text{ MPa}$:**
  $$\text{SF} = \frac{f_{m,k}}{\sigma_{\max}} = \frac{35}{3{,}1260} \approx \mathbf{11{,}20\times}$$
  Rasio menggunakan batas kekuatan yang ditetapkan untuk bahan isotropik pada kasus acuan.

Tegangan nominal pada serat terluar ini mengikuti arah bentang papan. Nilai 3D di sekitar tumpuan dipengaruhi kekangan melintang dan kerapatan jaring, sebagaimana terlihat pada hasil Inventor di bawah.

---

## 3. Tabel Perbandingan Tiga Arah

[Laporan Inventor #15](pembanding-inventor.md) memakai papan, material, jepitan, gaya, dan kondisi gravitasi yang sama dengan [skenario resmi](kasus-uji.md). Gaya **150 N** terdistribusi sepanjang tepi atas pada `X = 1381 mm, Z = 20 mm`. Pembanding numerik adalah **Mesh 2** dengan pengaturan `0.040`, `22.073` simpul, dan `12.976` elemen. Besaran reaksi yang dilaporkan adalah `Rz = +150,000 N` dan `My = −207,150 N·m`, sesuai keseimbangan gaya dan momen.

| Besaran | Rumus tangan | Inventor Mesh 1 (`0.100`) | Inventor Mesh 2 (`0.040`) | StressTest Plugin (#20) |
| --- | --- | --- | --- | --- |
| **Lendutan total maksimum di ujung bebas (`X = 1381 mm`)** | `20,1589 mm` (balok) · `17,6894 mm` (pendekatan pelat) | `18,7395 mm` | **`18,8534 mm`** | **`18,8143 mm`** (galat `−0,21%`) |
| **Perpindahan Z minimum** | `−20,1589 mm` (balok) | `−18,7384 mm` | `−18,8523 mm` | `−18,8134 mm` (galat `−0,21%`) |
| **Tegangan aksial `σxx` dekat pangkal jepit** | `±3,1260 MPa` pada serat terluar, nominal | `−4,258 hingga +4,217 MPa` | `−3,845 hingga +3,720 MPa` | — (ringkasan mengekspor von Mises) |
| **Tegangan von Mises maksimum, di dekat pangkal jepit** | — | `2,93833 MPa` | **`3,06890 MPa`** | **`3,12362 MPa`** (galat `+1,78%`) |
| **Faktor keamanan terhadap acuan `35 MPa`** | `11,20×` dari tegangan lentur nominal | `11,9115×` | `11,4047×` | `11,2050×` (AMAN, galat `−1,75%`) |

- Lendutan total Mesh 2 **6,48% lebih rendah** dari hasil balok dan **6,58% lebih tinggi** dari pendekatan pelat. Persentase dihitung terhadap masing-masing hasil analitik.
- Dari Mesh 1 ke Mesh 2, lendutan total naik **0,61%** dan puncak von Mises naik **4,44%**, dihitung terhadap Mesh 1. Dua jaring ini memberi ukuran sensitivitas awal. Puncak tegangan di dekat jepitan perlu dicatat bersama lokasi dan pengaturan jaringnya. [NAFEMS, konvergensi jaring](https://www.nafems.org/publications/knowledge-base/the-importance-of-mesh-convergence-part-1/)
- Tegangan lentur nominal dari rumus tangan adalah komponen aksial `σxx`. Gunakan nilai von Mises Inventor untuk membandingkan keluaran von Mises StressTest. Faktor keamanan minimum Inventor memakai rasio kekuatan acuan terhadap tegangan ekuivalen dengan kriteria `Yield Strength`. [Autodesk, material simulasi](https://help.autodesk.com/cloudhelp/2026/ENU/Inventor-Help/files/GUID-BA67E8B9-6925-4079-A853-57B68EF6D342.htm)

---

## 4. Toleransi Pembanding

**Disepakati 1 Desember 2026.** Rentang berikut berlaku untuk kasus papan acuan 150 N. Untuk tiap besaran, hitung galat relatif terhadap hasil Inventor Mesh 2 sebelum pembulatan tampilan. [Catatan keputusan #4](https://github.com/Luciansvon/StressTest-Plugin/issues/4#issuecomment-7313726925)

$$
\text{Galat (\%)} = \frac{\lvert r_{\text{StressTest}} - r_{\text{Inventor, Mesh 2}} \rvert}{\lvert r_{\text{Inventor, Mesh 2}} \rvert} \times 100
$$

| Metrik #20 | Acuan Mesh 2 | Galat maksimum | Rentang nilai (dibulatkan) |
| --- | --- | --- | --- |
| **Lendutan total maksimum pada ujung bebas** | `18,8534 mm` | **5%** | `17,9107–19,7961 mm` |
| **Tegangan von Mises maksimum** | `3,06890 MPa` | **10%** | `2,76201–3,37579 MPa` |

Batas **5%** untuk lendutan memberi ruang di atas perubahan antardua jaring sebesar **0,61%**. Batas **10%** untuk tegangan memberi kelonggaran lebih besar karena nilai puncak di sekitar jepitan berubah **4,44%** saat jaring dirapatkan.

Saat uji #20, gunakan masukan dan definisi besaran yang sama. Catat lokasi puncak, ukuran jaring, serta metode pemulihan tegangan. Laporkan selisih terhadap rumus tangan sebagai pemeriksaan perilaku lentur dan satuan.
