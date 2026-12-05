# Arah Tampilan Panel StressTest Plugin

Ditetapkan pada **30 November 2026** sebagai acuan desain antarmuka panel samping **StressTest Plugin** di SketchUp Desktop (kompatibel mulai SketchUp 2025 hingga 2027).

![Acuan arah tampilan panel StressTest](assets/ui-direction-preview.jpg)

## Karakteristik Visual Utama

- **Gaya:** Panel modern buram lembut dan bersih sesuai foto acuan (bukan efek kaca air atau basah): latar abu-abu mutiara lembut (`#EEF1F5`), kartu putih bersih (`#FFFFFF`) bergaris tepi halus, bayangan lembut, sudut membulat rapi, dan aksen biru solid bersih untuk tombol aksi utama.
- **Tata letak:** Panel samping vertikal mengambang (lebar sekitar `340–380 px`) dengan jarak antar-bagian yang lega dan susunan kartu rapi.
- **Tema warna:** Mode terang sebagai tampilan bawaan dengan indikator hijau tenang untuk status aman, dilengkapi tombol sakelar mode terang/gelap di pojok kanan atas.
- **Tipografi:** Huruf tanpa kait yang bersih dan modern; angka ukuran serta hasil analisis dibuat besar dan tegas agar mudah dipindai mata saat bekerja di SketchUp.

## Struktur 4 Bagian Panel

1. **Objek & Ukuran**
   - Lencana jenis dan nama benda terpilih (contoh: `Grup • papan-test`) beserta tombol **Cek Ulang** dan ikon putar ulang.
   - Kartu tiga kolom sejajar untuk **Panjang**, **Lebar**, dan **Tebal** dalam satuan `mm`.
2. **Bahan & Beban**
   - Pemilih bahan (contoh: `Multipleks 20 mm`).
   - Pemilih jenis tumpuan (contoh: `Jepit Satu Ujung`).
   - Kolom masukan gaya beban dalam satuan newton (`N`).
3. **Hasil Analisis**
   - Dua kartu angka sejajar untuk **Tegangan Maksimum** (`MPa`) dan **Lendutan Ujung** (`mm`), masing-masing disertai lencana status (contoh: `AMAN`).
4. **Putar Simulasi & Aksi**
   - Bilah penggeser simulasi beserta tombol putar dan jeda.
   - Tombol aksi utama berwarna biru solid bersih bertuliskan **Jalankan Analisis**.

## Catatan Implementasi di SketchUp 2025–2027

- Panel dibangun menggunakan `UI::HtmlDialog` (mesin peramban Chromium bawaan SketchUp 2025/2027).
- Karena bingkai jendela `UI::HtmlDialog` pada Windows memiliki latar jendela padat tersendiri yang tidak tembus langsung ke kanvas 3D SketchUp di belakangnya, permukaan panel menerapkan latar abu-abu mutiara lembut dengan kartu putih bersih berbayangan halus sehingga tampil menyatu persis seperti foto acuan.
- Pembangunan antarmuka mengikuti tahapan pada [roadmap pengembangan](ROADMAP.md): tahap awal berfokus pada pembacaan data nyata **Objek & Ukuran** serta sakelar tema tanpa menampilkan angka analisis palsu sebelum mesin hitung siap.
