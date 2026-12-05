# Panduan Alur Kerja Tim (Berdua)

Dokumen ini mengatur cara kerja berdua antara `@Luciansvon` dan `@akmalyaafi2006-web` supaya pengembangan pengaya SketchUp dan pembedahan (**REA**) fitur analisis tegangan **Autodesk Inventor** berjalan bersamaan tanpa bentrok berkas atau saling menunggu.

## 1. Langkah Hari Pertama untuk Rekan (`@akmalyaafi2006-web`)

1. **Terima undangan kolaborator** di halaman undangan repositori: `https://github.com/Luciansvon/StressTest-Plugin/invitations`.
2. **Salin repositori ke komputer:**
   ```bash
   git clone https://github.com/Luciansvon/StressTest-Plugin.git
   cd StressTest-Plugin
   ```
3. **Bereskan uji kompatibilitas SketchUp 2025 (Tahap 0):**
   - Uji paket `.rbz` pada PR `#7` (Issue `#5`) di SketchUp Desktop 2025, catat nomor build, sistem operasi, dan tangkapan layar Extension Manager pada PR `#7`.
   - Setelah itu, uji paket `.rbz` pada PR `#9` (Issue `#8`) dengan papan acuan `1381 × 994 × 20 mm`, lalu laporkan hasilnya pada PR `#9`.
4. **Mulai jalur REA Autodesk Inventor (Tahap 1):**
   - Buka daftar isu berlabel `jalur:rea-inventor` dan `siap-diambil` (`#12`, `#13`, `#14`).
   - Tulis komentar `Ambil` di salah satu isu sebelum mulai mengerjakan. Lihat panduan tiap tahap di [indeks REA Inventor](rea-inventor/README.md).

## 2. Pembagian Map Kerja (Anti Bentrok)

Setiap kontributor bekerja pada wilayah berkas masing-masing agar tidak terjadi konflik saat penggabungan:

| Jalur Kerja | Pemilik Utama | Map / Berkas yang Dikelola |
| --- | --- | --- |
| Pengaya SketchUp & Panel | `@Luciansvon` | `src/` |
| REA Autodesk Inventor | `@akmalyaafi2006-web` | `docs/rea-inventor/` dan `tests/balok-acuan/pembanding-inventor.md` |
| Kasus Uji & Dokumen Bersama | Bergantian (1 orang per isu) | `docs/ROADMAP.md`, `tests/balok-acuan/` |

## 3. Aturan Klaim, Cabang Kerja, dan Penggabungan

1. **Satu isu = satu pemegang:**
   - Tulis komentar `Ambil` di isu GitHub sebelum mulai bekerja.
   - Jika berhenti atau ingin mengoper ke rekan, tulis komentar `Lepas`.
2. **Jangan langsung bekerja di cabang `main`:** buat cabang baru dari `main` untuk setiap isu dengan awalan seragam:
   - `feat/...` untuk fitur pengaya SketchUp
   - `rea/...` untuk catatan REA Autodesk Inventor
   - `uji/...` untuk model dan laporan pengujian
   - `docs/...` untuk dokumentasi proyek
   - `chore/...` untuk pemeliharaan dan integrasi DEV-INFRA
3. **Kirim Pull Request (PR) kecil dengan bukti:**
   - Tautkan PR ke nomor isu (`Closes #<nomor>`).
   - Sertakan bukti nyata sesuai syarat selesai di isu (tangkapan layar, angka hasil, atau laporan ringkas) agar rekan bisa meninjau dengan cepat sebelum digabung ke `main`.

## 4. Penanda (Label) & Tonggak Tahap di GitHub

- **Penanda jalur:** `jalur:sketchup`, `jalur:rea-inventor`, `jalur:mesin-hitung`, `jalur:pengujian`
- **Penanda kondisi:** `siap-diambil` (boleh langsung dikerjakan), `menunggu-syarat` (menunggu isu sebelumnya selesai), `butuh-uji-2025` (perlu bukti tes di SketchUp 2025)
- **Tonggak tahap:** `Tahap 0` hingga `Tahap 5` mengikuti urutan pada [Roadmap pengembangan](ROADMAP.md).

## 5. Batas Aman Pengerjaan REA Autodesk Inventor

- **Yang dikumpulkan:** alur kerja pengguna, urutan langkah analisis, daftar masukan wajib (sifat bahan, jenis tumpuan, jenis beban), cara kerja jaring hitung, jenis hasil angka, pola peta warna, perilaku animasi, serta angka kunci jawaban pembanding pada model papan acuan yang sama.
- **Yang dilarang:** menyalin atau mengunggah kode program, pustaka biner, maupun berkas berhak cipta milik Autodesk ke dalam repositori ini. Hindari juga mengunggah file biner berukuran sangat besar langsung ke Git.
