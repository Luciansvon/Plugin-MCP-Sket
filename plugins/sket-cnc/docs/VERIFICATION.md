# Verifikasi Sket CNC

Catatan bukti uji untuk pengaya **Sket CNC** (`sket_cnc` v0.1.0). Semua pemeriksaan berikut dijalankan secara lokal di luar SketchUp Desktop.

## Periksa masalah dan terapkan pilihan di CAM

**Kandidat uji 13 Desember 2026** · SHA-256 RBZ `d7f8db6a1c57c7c3bd3530e06cd3ae398516a8a57ea4ba25e4245c3da478552e`. Bukti lokal tersimpan di `artifacts/audit-1000/review/`.

- Panel menampilkan pilihan perbaikan ketika ekspor terblokir. Tidak ada pilihan yang dicentang otomatis. Tombol terapkan memulai hitungan baru. Urungkan mengembalikan pilihan sebelumnya dan menghitung ulang. Perubahan input, pemindaian baru, dan kegagalan hitung tidak mengaktifkan kembali ekspor lama.
- Worker memeriksa kecocokan pasak pada seluruh lembar. Pengurangan tab ditawarkan per ID papan setelah percobaan lintasan, dengan minimum dua. Pemeriksaan tersebut tidak membuktikan kekuatan penahan atau keberadaan alat fisik.
- Pengubahan lubang berundak menjadi persegi panjang memperbesar lubang di sudut. Pengguna harus memastikan ukuran dasar cocok dan menyetujui perubahan. Kedalaman baru untuk pasangan coakan buntu harus diisi dari gambar kerja. Kedua pilihan memengaruhi salinan CAM dan DXF selama sesi. Model SketchUp tetap utuh. Memilih lewati 3D menghilangkan seluruh operasi relief 3D dari hitungan.
- Chromium 1040×720 dan 420×520 menguji pilihan, pembatalan, penguncian jika hitungan gagal, dan pemulihan geometri. Dengan data 20 papan, worker Windows dan host panel tiruan, enam masalah menjadi empat setelah memilih pasak 5 mm dan tiga tab pada dua pengait kecil. Urungkan mengembalikan enam masalah. Semua tahap memblokir ekspor. Lihat `e2e.log`, `panel.log` dan `panel/actual.png`.
- Uji paket mencakup 94 tes Rust release, 42 Ruby dengan worker, 14 I/O, 10 katalog, 13 packaging, T1–T10 dan 32 kasus regresi berulang. SketchUp Desktop 2027 berhasil memuat ulang pengaya, memeriksa backend dan memindai 20 papan tanpa diagnostik. Seluruh 23 berkas terpasang cocok. Alur tombol belum diuji lewat klik di HtmlDialog native. Belum ada pengujian pemotongan fisik.

## Perbaikan Tata papan sesudah muat ulang

**13 Desember 2026.** SketchUp 2027 memuat ulang modul Ruby dengan definisi Job lama sehingga konstruksi job menolak parameter `response_path`. Pengujian awal yang hanya memanggil status dan katalog tidak menangkap masalah ini. Sekarang kelas job lama diperbarui saat reload, respons job lama tetap dapat dibaca dan objek job dibuat sebelum proses dimulai.

- Pemindaian memakai batas sisi seberang jika sisi atas memendek akibat lantai coakan ujung dan luas proyeksinya cocok. Sudut terbuka tidak diberi relief internal tambahan. Lantai cembung yang seluruh titiknya berada di tepi disesuaikan dengan profil luar setelah relief. Hasil tetap diperiksa terhadap batas akhir.
- Uji pada seleksi asli melalui MCP di SketchUp 27.0.277 memindai dan menata 20 papan tanpa sisa. Lembar 1220 x 2440 mm, jarak 8 mm, margin 10 mm, dogbone 6 mm. Tiga kelompok stok terpisah berisi 16 papan 18 mm, dua papan 18,002 mm dan dua papan 9,001 mm. Tidak ada pembulatan untuk menggabungkan stok.
- Jalur asinkron panel dari dispatch sampai pembacaan dua potong respons diuji di host Ruby tiruan dengan data pemindaian yang sama dan worker dari RBZ. Pengujian juga mencakup 94 tes Rust release, 42 tes Ruby dengan worker, 14 tes I/O, T1 sampai T10 dan 26 regresi. Bukti lokal di `artifacts/audit-1000/hotfix/`.
- SHA-256 paket uji `5d8d0b310ae2eca0fd86189b952587aa21acdbcf9957db18f5c5e9c17a6a0f90`. Semua 22 berkas terpasang diverifikasi. Uji ini tidak mencakup klik pada HtmlDialog native, CAM proyek asli, ekspor mesin atau pemotongan fisik.

## Kandidat uji dari audit 5379c5c

**Status 12 Desember 2026. Tahan produksi.** [Rencana terpadu](../../../docs/superpowers/plans/2026-12-12-sket-cnc-5379c5c-audit-terpadu.md) memetakan 199 ID dari dua versi. Hasil di sini hanya mencakup kasus yang dijalankan. Bukti lokal ada di `plugins/sket-cnc/artifacts/audit-1000/` dan tidak disertakan dalam Git.

| Objek | Hasil terukur | Bukti lokal |
| --- | --- | --- |
| Paket Windows x64 | 22 anggota, CRC dan byte sumber cocok. Dua build bersih pada jalur berbeda identik dengan kandidat | `build.log`, `rebuilds.log` |
| Worker | 91 tes Rust debug dan 91 release lulus | `rust-release.log` |
| Ruby dengan worker dari RBZ | 41 tes, 257 asersi, tanpa gagal atau skip. Mencakup transfer panel bertahap dan job sinkron | `ruby-isolated.log` |
| I/O dan katalog | 13 tes transaksi, 43 asersi. 10 tes katalog, 79 asersi. Rust memeriksa 49 entri yang dapat diimpor pada lima bahan | `io.log`, `catalog.log` |
| Panel dan renderer | Chromium 1040x720 dan 420x520, 11 profil, 5 uji renderer. Host SketchUp tiruan | `panel.log`, `renderer.log`, `.artifacts/panel/` di root plugin |
| Skenario produksi sintetis | T1 sampai T10 menghasilkan 23 program yang diperiksa dan sejumlah penolakan yang diharapkan | `production3.log` |
| Audit kritis dan beban | 26 skenario, masing-masing 2 eksekusi dengan SHA respons identik. 19 diterima, 7 diblokir tanpa program. 25 program diperiksa | `critical/evidence.json` |
| DXF dua sisi | ezdxf membaca AC1015, satuan mm, lima entitas termasuk dua bor bawah. Audit menghasilkan nol error dan nol koreksi | `ezdxf.log` |
| Distribusi | 13 tes packaging lulus. Pipeline integrasi offline memverifikasi instalasi sembilan komponen di folder sementara | `packaging.log`, `dev-check.log` |

SHA-256 RBZ `2484378ebb3cd001471904de9f49098131e289a3b256e6b2d64c39e98004104a`. SHA-256 worker `caeb64da84a614eb2b91f75cebb6279678752d68891f36608c1db2af3739eff5`. Pemeriksaan ekosistem dilakukan selama integrasi. Uji terfokus dan dua build bersih diulang pada kandidat akhir.

### Hasil per paket

| Paket | Perubahan dan pengujian | Batas yang masih berlaku |
| --- | --- | --- |
| 01 | Validator bersama untuk nesting dan CAM, batas instans, geometri, alat, operasi dan respons | Input lebih besar harus dibagi |
| 02 | Model, revisi, sumber, job dan ID hasil dicocokkan saat ekspor. Respons lama dibatalkan | Perlu uji perubahan model di SketchUp asli |
| 03 | Kontrol job terserialisasi, waktu tunggu dan ukuran respons terbatas | Belum diuji pada CEF dengan pekerjaan nyata |
| 04 | Ekspor beberapa file memakai staging, jurnal dan pemeriksaan hash saat pemulihan | Uji kegagalan disuntikkan, belum menguji kehilangan daya |
| 05 | Skala bertingkat, normal, batas bidang cekung, geometri tersembunyi, mesh dan transformasi singular | Host tiruan. Bidang bercabang ditolak |
| 06 | S200-01 menolak lengan 2 mm yang rusak dan menguji acuan lengan 8 mm. S200-02 menguji sapuan kantong C | Pemeriksaan sapuan berupa sampel |
| 07 | S200-03 memisahkan stok 12 dan 18 mm. S500-28 memperbesar celah mengikuti alat. Rotasi bebas hanya saat part tanpa serat tidak muat secara aksial | Pencarian orientasi terbatas pada arah tepi dan 2.048 titik |
| 08 | S200-05 menolak endmill untuk ukiran V. Migrasi menjaga slot pengguna | Katalog berisi usulan yang belum diuji fisik |
| 09 | S200-06 menolak bor 120 mm di papan 80 mm. Uji kontinuitas dan sapuan dasar lubang besar | Saran pisau kantong terbatas pada kandidat yang cocok secara geometris |
| 10 | S500-27 menguji dogbone dan T-bone pada kisi 2 mm di dalam kantong. Uji slot pas, C, 360 mm dan jig bertingkat | Belum ada pembuktian lengkap sisa material di sudut dan kantong terbuka |
| 11 | Tab di tepi yang cukup panjang, kontrol lebar dan tinggi serta penolakan permintaan yang mustahil | Ramp dibatasi ruang pada sisi awal. Kasus pendek dapat kembali ke gerak turun langsung |
| 12 | S1000-76 memeriksa tapak V di sekitar pulau O. Huruf terpisah yang tidak terjangkau membatalkan pekerjaan | Tidak membuktikan seluruh variasi A, B, 8 atau kontur font nyata |
| 13 | S200-04 mencapai Z=0 pada kedua puncak sintetis lebar 500 dan 1.200 mm. S500-29 menolak titik +8 mm. Datum bidang negatif tetap | Belum diverifikasi lewat simulator penghilangan material independen |
| 14 | Pembalikan X/Y, bor bawah, pasak per lembar, penolakan jika alat tidak cocok, kontrol stok 12 mm dan pembacaan DXF | Kecocokan fisik setelah balik belum terukur |
| 15 | Parser mengecek titik awal dan akhir, gerak cepat dan feed setelah penempatan XY awal pada 48 program. Mach3 130.703 baris | Waktu sebatas estimasi gerak. Pengendali fisik, dwell dan restart belum diuji |
| 16 | Dua kantong buntu 12 dan 10 mm pada stok 18 mm diblokir di kedua sumbu. Grid kerja dipisah dari layar | Grid diskret dapat melewatkan detail lebih kecil dari sel |
| 17 | Uji hasil terlambat, perubahan 2.5D, tombol Putar, pratinjau dan pustaka | Perlu HtmlDialog native |
| 18 | Uji WebGL, Canvas2D, seek, jeda saat tersembunyi dan jarak tampilan lembar | Perlu GPU dan viewport SketchUp sasaran |
| 19 | Uji PE, nama anggota, staging, rollback dan reproduksibilitas lintas folder | Satu lingkungan Windows x64 |
| 20 | T1 sampai T10, sepuluh P0, J1 sampai J5, kitchen set, bodi gitar, bingkai, waffle, 200 part, Mach3 panjang | Seluruh korpus rekonstruksi sintetis. Job TA, simulator independen, SketchUp Desktop dan uji tanpa pemotongan oleh operator masih terbuka |

### Ulangi di folder plugin

Gunakan direktori uji baru. Perintah ini memisahkan berkas uji dari instalasi SketchUp aktif.

```powershell
$out = Join-Path $env:TEMP ("sket-cnc-" + [guid]::NewGuid())
New-Item -ItemType Directory -Path "$out/src" -Force
python scripts/build_rbz.py --output "$out/test.rbz"
python -m zipfile -e "$out/test.rbz" "$out/src"
Copy-Item -LiteralPath tests -Destination "$out/tests" -Recurse
$worker = "$out/src/sket_cnc/bin/x86_64-pc-windows-msvc/sket_cnc-backend.exe"
cargo test --locked --release --manifest-path native/backend/Cargo.toml
ruby "$out/tests/test_scanner.rb"
ruby tests/test_io.rb
ruby tests/test_catalog.rb
python tests/test_packaging.py
uv run --with playwright python tests/panel_smoke.py
uv run --with playwright python tests/test_renderer.py
python tests/production_smoke.py --backend $worker --output "$out/production"
python tests/audit_regression.py --backend $worker --output "$out/critical"
```

## Perbaikan Audit `51ad2b7`

Paket Windows x64 sudah lolos pengujian lokal untuk instalasi uji. Rilis produksi menunggu regresi job TA asli, verifikasi SketchUp Desktop, dan *air-cut* pada pengendali yang dipakai.

| Pemeriksaan | Hasil yang diamati |
| --- | --- |
| Unit test Rust `--release --locked` | 57 lulus, 0 gagal |
| Ruby pada salinan instalasi dengan worker Windows | 31 tes, 203 asersi, 0 gagal, 0 dilewati. Roundtrip worker sinkron serta CAM panel asinkron dengan transfer bertahap lulus. |
| Panel Chromium | 1040Ã—720 dan 420Ã—520 lulus. Rust/JS diuji terhadap geometri 11 profil mata pisau. WebGL memakai rumus kernel yang sama. |
| Smoke biner rilis | 10 skenario audit dibuat ulang dengan data sintetis. T5 juga menguji stok 12 mm. T7 memeriksa Mach3 dan LinuxCNC. T8 menolak kuantitas nol serta kedalaman potong dan laju ekstrem sebelum ekspor. |
| Paket dan audit repositori | 6 tes packaging lulus. Dua build RBZ menghasilkan hash yang sama dengan 21 anggota terverifikasi. Audit bersama B.I.M.A-DEV-INFRA pada pin `07ab3086` menghasilkan 0 temuan. |

Bukti lokal berada di `plugins/sket-cnc/artifacts/pr30-smoke/`. Log utama adalah `rust-release.log`, `ruby-installed.log`, `production.log`, `rbz-build.log`, dan `dev-infra/combined/result.json`.

Percobaan awal pipeline offline mencatat satu kegagalan tes *buckling* StressTest. Tes yang sama lulus saat dijalankan sendiri, lalu seluruh 31 tes StressTest lulus saat pipeline diulang dengan `RUST_TEST_THREADS=1`. Log pengulangan ada di `ecosystem-final.log`. Uji browser opsional Joinery dilewati karena Node Playwright tidak tersedia.

Sesi pengulangan terhenti saat build RBZ Ecodraft. Build dilanjutkan dari Ecodraft dengan skrip yang sama dan pemasangan 9 komponen berhasil di folder uji sementara. Bukti `ECOSYSTEM_INSTALL_VERIFIED_OK` ada di `ecosystem-final-resume.log`. RBZ Sket CNC dari pipeline memiliki SHA-256 yang sama dengan paket uji `sket_cnc-0.1.0-audit-windows-x64.rbz`.

Pada fixture T1, jarak antarjalur tengah pahat D6 minimal 6,5 mm dan sisi luar pisau tetap berada di dalam lembar. Untuk menjaga jarak tersebut, CAM dapat memakai celah dan margin efektif lebih besar sesuai diameter pisau. T4 menghasilkan dua program untuk dua lembar. T5 memakai flip `Y`, mengerjakan lubang tembus di sisi atas, lalu menyelesaikan potong keliling di sisi bawah. T9 menghasilkan 10 program unik untuk 100 part pada 10 lembar. T10 menghasilkan lintasan kasar dan perapian dari 9.800 segitiga.

Eksportir memakai tinggi aman dalam koordinat kerja `G54`, menghapus offset sementara lewat `G92.1`, dan memakai `G61` untuk perpindahan cepat. Perintah parkir `G53` perlu koordinat mesin target yang diketahui. Penanda `RESTART` menunjukkan lokasi operasi dalam program. Pemulihan setelah gangguan memerlukan pemeriksaan posisi, offset, dan status pengendali. [Manual LinuxCNC tentang sistem koordinat](https://linuxcnc.org/docs/html/gcode/coordinates.html) Â· [Referensi Mach3Mill](https://www.machsupport.com/ftp/Docs/Mach3Mill_1.84.pdf)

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

3. **Uji Langsung Ruby â†’ Biner Rust Terpasang (Fase 1â€“4, 3 Pengendali Mesin)**:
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
