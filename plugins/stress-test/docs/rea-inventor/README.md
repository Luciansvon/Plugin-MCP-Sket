# Indeks REA Autodesk Inventor

Folder ini menyimpan hasil pembedahan (**REA**) fitur analisis tegangan di **Autodesk Inventor** yang dikerjakan pada jalur paralel oleh `@akmalyaafi2006-web`. Tujuannya merancang alur kerja, struktur masukan, tampilan peta warna, serta kunci jawaban pembanding untuk **StressTest Plugin** di SketchUp Desktop.

## Peta 4 Tahap REA

| Tahap | Isu GitHub | Berkas Tujuan | Status & Syarat |
| --- | --- | --- | --- |
| **REA Tahap 1** — Peta Modul & Alur Kerja | `#12` | `01-peta-modul-dan-alur.md` | Siap diambil langsung (`siap-diambil`). |
| **REA Tahap 2** — Spesifikasi Masukan (Bahan, Tumpuan, Beban) | `#13` | `02-spesifikasi-masukan.md` | Siap diambil langsung (`siap-diambil`). |
| **REA Tahap 3** — Jaring Hitung, Hasil Angka, Peta Warna & Animasi | `#14` | `03-arsitektur-hitung-dan-visual.md` | Siap diambil langsung (`siap-diambil`). |
| **REA Tahap 4** — Uji Papan Acuan sebagai Kunci Jawaban Pembanding | `#15` | `../../tests/balok-acuan/pembanding-inventor.md` | Menunggu model `#1` (`1381 × 994 × 20 mm`) dan skenario beban `#3` selesai. |

## Format Ringkas Tiap Dokumen

Agar mudah dibaca oleh seluruh tim dan langsung dipakai saat memilih mesin hitung (`#16`), setiap laporan REA cukup memuat:
1. **Identitas lingkungan:** versi Autodesk Inventor, edisi, dan sistem operasi.
2. **Temuan inti:** poin terstruktur (daftar sifat, tabel masukan-keluaran, dan urutan langkah).
3. **Implikasi untuk StressTest SketchUp:** apa yang perlu diadopsi pada **versi 1** dan apa yang ditunda ke tahap berikutnya.
4. **Bukti:** tautan tangkapan layar yang relevan di PR masing-masing.

## Batas Aman REA

- Dokumentasikan **konsep, alur kerja, parameter, tampilan visual, dan angka hasil pembanding** dengan bahasa sendiri.
- **Dilarang** menyalin kode program, dekompilasi berhak cipta, atau mengunggah berkas instalasi/pustaka milik Autodesk ke repositori.
- Untuk aturan cabang kerja dan klaim isu, ikuti [panduan alur kerja tim](../alur-kerja-tim.md).
