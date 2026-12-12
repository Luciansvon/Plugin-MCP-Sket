# Verifikasi Sket CNC

Catatan bukti uji untuk pengaya **Sket CNC** (`sket_cnc` v0.1.0). Semua pemeriksaan berikut dijalankan secara lokal di luar SketchUp Desktop.

## Perbaikan Audit `51ad2b7`

Paket Windows x64 sudah lolos pengujian lokal untuk instalasi uji. Rilis produksi menunggu regresi job TA asli, verifikasi SketchUp Desktop, dan *air-cut* pada pengendali yang dipakai.

| Pemeriksaan | Hasil yang diamati |
| --- | --- |
| Unit test Rust `--release --locked` | 57 lulus, 0 gagal |
| Ruby pada salinan instalasi dengan worker Windows | 31 tes, 203 asersi, 0 gagal, 0 dilewati. Roundtrip worker sinkron serta CAM panel asinkron dengan transfer bertahap lulus. |
| Panel Chromium | 1040×720 dan 420×520 lulus. Rust/JS diuji terhadap geometri 11 profil mata pisau. WebGL memakai rumus kernel yang sama. |
| Smoke biner rilis | 10 skenario audit dibuat ulang dengan data sintetis. T5 juga menguji stok 12 mm. T7 memeriksa Mach3 dan LinuxCNC. T8 menolak kuantitas nol serta kedalaman potong dan laju ekstrem sebelum ekspor. |
| Paket dan audit repositori | 6 tes packaging lulus. Dua build RBZ menghasilkan hash yang sama dengan 21 anggota terverifikasi. Audit bersama B.I.M.A-DEV-INFRA pada pin `07ab3086` menghasilkan 0 temuan. |

Bukti lokal berada di `plugins/sket-cnc/artifacts/pr30-smoke/`. Log utama adalah `rust-release.log`, `ruby-installed.log`, `production.log`, `rbz-build.log`, dan `dev-infra/combined/result.json`.

Percobaan awal pipeline offline mencatat satu kegagalan tes *buckling* StressTest. Tes yang sama lulus saat dijalankan sendiri, lalu seluruh 31 tes StressTest lulus saat pipeline diulang dengan `RUST_TEST_THREADS=1`. Log pengulangan ada di `ecosystem-final.log`. Uji browser opsional Joinery dilewati karena Node Playwright tidak tersedia.

Sesi pengulangan terhenti saat build RBZ Ecodraft. Build dilanjutkan dari Ecodraft dengan skrip yang sama dan pemasangan 9 komponen berhasil di folder uji sementara. Bukti `ECOSYSTEM_INSTALL_VERIFIED_OK` ada di `ecosystem-final-resume.log`. RBZ Sket CNC dari pipeline memiliki SHA-256 yang sama dengan paket uji `sket_cnc-0.1.0-audit-windows-x64.rbz`.

Pada fixture T1, jarak antarjalur tengah pahat D6 minimal 6,5 mm dan sisi luar pisau tetap berada di dalam lembar. Untuk menjaga jarak tersebut, CAM dapat memakai celah dan margin efektif lebih besar sesuai diameter pisau. T4 menghasilkan dua program untuk dua lembar. T5 memakai flip `Y`, mengerjakan lubang tembus di sisi atas, lalu menyelesaikan potong keliling di sisi bawah. T9 menghasilkan 10 program unik untuk 100 part pada 10 lembar. T10 menghasilkan lintasan kasar dan perapian dari 9.800 segitiga.

Eksportir memakai tinggi aman dalam koordinat kerja `G54`, menghapus offset sementara lewat `G92.1`, dan memakai `G61` untuk perpindahan cepat. Perintah parkir `G53` perlu koordinat mesin target yang diketahui. Penanda `RESTART` menunjukkan lokasi operasi dalam program. Pemulihan setelah gangguan memerlukan pemeriksaan posisi, offset, dan status pengendali. [Manual LinuxCNC tentang sistem koordinat](https://linuxcnc.org/docs/html/gcode/coordinates.html) · [Referensi Mach3Mill](https://www.machsupport.com/ftp/Docs/Mach3Mill_1.84.pdf)

`produk-TAa.nc` yang tersedia adalah keluaran lama. Regenerasi produksi masih memerlukan input CAM asli dan `sket_cnc_independent_sim.py` dari audit. Smoke lokal memeriksa keluaran biner untuk fixture sintetis. Pengukuran kecepatan potong dan beban serpih pada 85 kombinasi alat dan material memerlukan data mata pisau dan pengendali bengkel.

Empat preset bor bawaan memakai batas RPM yang diperbarui saat CAM membaca pengaturan lama dari model. Batas ini diterapkan pada ID preset bawaan.

Uji biner tambahan membuktikan pin registrasi stok 12 mm dibuat sedalam 14 mm, sementara kedalaman, laju makan, dan laju turun ekstrem ditolak sebelum ekspor. Panel menjalankan nest/CAM secara asinkron. Dalam uji Ruby 100 part, 10 program lengkap tetap tersedia untuk ekspor dan pratinjau 3,67 MB ditransfer dalam 29 bagian dengan batas 128 KiB per bagian. Pengukuran ini memakai bridge Ruby dengan worker terpasang. Latensi panel native masih memerlukan uji di SketchUp Desktop.

## Bukti Sebelum Perbaikan Audit

1. **Uji Mesin Hitung Cepat (Rust)**:
   - Perintah: `cargo test --locked --manifest-path plugins/sket-cnc/native/backend/Cargo.toml`
   - Hasil: **36 lulus, 0 gagal** (mencakup deteksi lingkaran sejati, coakan sudut `dogbone`/`t_bone`, penataan lembaran multi-sheet dengan arah serat dan kepingan tak muat, validitas berkas DXF `AC1015`, jalur 2,5D dengan `ramp` dan jembatan penahan `tabs`, keruk kantong keliling & zig-zag, bor bertahap & melingkar, peringatan keamanan, ukir huruf V & talang tepi, potong dua sisi dengan 3 lubang pasak asimetris, ukir permukaan 3D kasar + perapian akhir + simulasi kikisan, serta keluaran **GRBL**, **Mach3**, dan **LinuxCNC**).

2. **Uji Modul Ruby SketchUp (Stub Headless)**:
   - Perintah: `ruby plugins/sket-cnc/tests/test_sket_cnc.rb`
   - Hasil: **17 lulus, 108 asersi, 0 gagal, 0 error, 1 dilewati** (uji roundtrip biner dilewati saat dijalankan langsung dari `src/` sebelum pemasangan biner ke folder terpasang).

3. **Uji Langsung Ruby → Biner Rust Terpasang (Fase 1–4, 3 Pengendali Mesin)**:
   - Pemasangan terisolasi via `python plugins/sket-cnc/scripts/install_local.py --target <temp>` lalu pemanggilan langsung `Backend.run_sync` untuk `grbl`, `mach3`, dan `linuxcnc`:
   - Hasil aktual: `ops=8`, `est=102.8m`, `files=2` (sisi atas & bawah), `pins=3`, `dxf_bytes=2033`, `sim_removed=1.8%`.

4. **Uji Antarmuka Panel Chromium**:
   - Perintah: `uv run --with playwright python plugins/sket-cnc/tests/panel_smoke.py`
   - Hasil: `SKET_CNC_PANEL_SMOKE_OK at 1040x720 and 420x520` (tangkapan layar tersimpan di `plugins/sket-cnc/.artifacts/panel/`). Skenario tambahan menguji API `SketSimKernel` / `SketSimRenderer` / `SketSimPlayer` / `SketToolPreview`, scrubbing mundur, fallback non-WebGL, tool degeneratif, XSS `renderParts`, toggle tema, integrasi toolpath nyata dengan >1 warna piksel `#sim-canvas`, preset kamera, dan tombol lompat tabrakan.

5. **Paket Rilis RBZ & Pemeriksaan Ekosistem Menyeluruh**:
   - Perintah: `python scripts/dev_check.py --offline`
   - Hasil: `DEV_CHECK_PIPELINE_OK` dan `ECOSYSTEM_INSTALL_VERIFIED_OK` (9 komponen ekosistem terpasang bersih ke direktori uji sementara).
   - Paket RBZ: `plugins/sket-cnc/dist/sket_cnc-0.1.0-windows-x64.rbz` (21 berkas terverifikasi CRC, SHA-256 `c56c1eb1b62623fc1d8e0a62cc358ca4d048682ee5aac90b8a09657c4b48b1c9`).

## Cakupan yang Belum Diuji di SketchUp Desktop Aktif

- Penarikan geometri langsung dari jendela SketchUp Desktop 2023+ aktif dan pemutaran `UI::HtmlDialog` native belum dijalankan di sesi SketchUp Desktop yang terbuka.
