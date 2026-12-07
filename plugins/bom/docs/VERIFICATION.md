# Verifikasi BOM Workshop

## Status pindai dan ekspor

`tests/panel_smoke.py` memakai laporan dari 3 tes integrasi Ruby dan 53 asersi. Pada 1040 × 720 serta 390 × 480, pindai gagal hanya menampilkan pesan pemulihan, pindai ulang memakai konteks yang tersedia, harga/tarif yang kurang dapat difokuskan dari tab Biaya, dan menu Ekspor mengirim jenis `costs` atau `quotation` sesuai pilihan. Bukti Chromium dan callback tiruan ada di `.artifacts/ui-fix-2026-12-06/bom/` dari root monorepo.

## 0.2.1 · Integrasi Joinery Studio

4 Desember 2026, WIB. Pengujian menggunakan Ruby 3.4.9, Python 3.13.15, dan Node.js 24.14.1.

| Pemeriksaan | Hasil dan bukti |
|---|---|
| Ruby | Scanner 8 tes / 31 asersi, kalkulator 12 / 64, integrasi Hub 3 / 53. Total 23 tes dan 148 asersi, 0 kegagalan, galat, atau skip. Part kayu bernama `Rel` dengan metadata sambungan masuk daftar potong. Bukti di `.artifacts/joinery/`, yaitu `ruby-scanner.log`, `ruby-bom.log`, dan `ruby-integration.log`. |
| Kontrak laporan v1 | Enam laporan penuh `bom_scan` lolos JSON Schema Draft 2020-12. Fixture memuat panjang antar-bahu 700 mm, panjang bruto 720 mm, dan ringkasan `mortise_tenon` di `joinery_parts`. Dimensi potong 600 × 720 × 18 mm cocok pada keenam laporan. Bukti di `.artifacts/joinery/bom-contract-validation.json` dan `.artifacts/joinery/bom-contract-fixtures.json`. |
| Installer Python | Satu uji rollback lulus. Seluruh 13 berkas cocok byte per byte dengan paket. Bukti di `.artifacts/joinery/python-installer.log` dan `.artifacts/joinery/rbz-verification.json`. |
| Sintaks JavaScript | `node --check src/bima_furniture_bom/panel/app.js` selesai dengan kode 0. `.artifacts/joinery/node-syntax.log`. |
| Paket RBZ | Dua hasil build identik, 30.770 byte, dengan 13 anggota dan CRC terverifikasi. Paket `dist/BOM-Workshop-0.2.1.rbz` memiliki SHA-256 `a68f8212b62e3effc94ce5ac1db423fa3ce8ba6044a38703b8a3849302475037`. `.artifacts/joinery/rbz-verification.log`. |

Cakupan hasil 0.2.1 meliputi fixture Ruby dengan `CutlistBridge` dari sumber Joinery Studio dan installer di direktori sementara. Pada 5 Desember 2026, SketchUp 2027 membuka ulang model dengan satu mortise & tenon. BOM Workshop 0.2.1 membaca rel dengan panjang antar-bahu 300 mm, panjang bruto 318 mm, serta UUID sambungan yang sama. JSON dari SketchUp lulus skema v1. Bukti ada di repo Joinery Studio, `.artifacts/native/reopen/20261205-113006-157/`.

## 0.2.0

4 Desember 2026, WIB. Pemeriksaan otomatis mencakup pengujian Ruby lengkap (`tests/test_scanner.rb`: 7 tes / 25 asersi, `tests/test_bom.rb`: 12 tes / 64 asersi, `tests/test_integration.rb`: 3 tes / 53 asersi), `tests/test_installer.py`, pemeriksaan sintaks `panel/app.js`, smoke panel di browser Chromium, build paket `.rbz`, dan sinkronisasi ekosistem ke SketchUp Desktop 2027.

| Pemeriksaan | Bukti aktual |
|---|---|
| Installer (`python -m unittest tests/test_installer.py`) | **LULUS**: 1 uji rollback & verifikasi byte lulus (`OK`). |
| Sintaks JavaScript (`node --check src/bima_furniture_bom/panel/app.js`) | **LULUS**: Nol kesalahan sintaks. |
| Panel di Chromium Playwright | **LULUS**: Tombol **Sorot di SketchUp** (`focus`), metrik **Terpakai / Sisa %** pada tab Belanja, serta kartu **Estimasi Harga Jual (RAB)** menampilkan nominal terformat dengan 0 error konsol (`ALL_3_PANELS_BROWSER_VERIFIED_OK`). |
| Paket RBZ (`python scripts/build_rbz.py`) | **LULUS**: 13 anggota (termasuk ikon toolbar PNG biner `bom-16.png` dan `bom-24.png`) terverifikasi tata letak ZIP dan CRC. `dist/BOM-Workshop-0.2.0.rbz` `SHA-256 41bdb233a73991724645cb364c7457b7949728e19b50b98ce5bd4271a7b06fb9`. |
| Sinkronisasi SketchUp 2027 (`install_ecosystem.py --version 2027`) | **LULUS**: 13/13 berkas tersalin dan terverifikasi identik per byte ke `%APPDATA%\SketchUp\SketchUp 2027\SketchUp\Plugins`. |
| Uji Ruby mandiri (`test_scanner.rb`, `test_bom.rb`, `test_integration.rb`) | **LULUS**: `test_scanner.rb` (7 tes, 25 asersi — termasuk batang `tundan`, filter baut/pin, dan fallback material `hpl_fine`), `test_bom.rb` (12 tes, 64 asersi), dan `test_integration.rb` (3 tes, 53 asersi). |

### Uji cepat di SketchUp Desktop 2027

1. Buka SketchUp Desktop 2027 lalu klik tombol bilah alat **BOM Workshop** (atau **Extensions → BOM Workshop**).
2. Pilih kabinet yang memiliki papan, pintu, dan laci, lalu klik **Pindai pilihan**.
3. Klik salah satu part di tab **Potong** lalu tekan **Sorot di SketchUp** untuk memastikan kamera menyorot panel yang tepat.
4. Cek tab **Belanja** (pastikan muncul rel laci & persentase Terpakai/Sisa per lembar) dan tab **Biaya & upah** (isi margin keuntungan % & biaya tambahan, klik **Hitung HPP & Jual**, lalu coba **Ekspor Penawaran (CSV)**).
