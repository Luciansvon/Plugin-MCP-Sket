# Verifikasi Joinery Studio

## Pemilih jenis dan urutan pemilihan part

Uji Chromium memakai katalog Ruby dan callback tiruan. Pemilih keyboard membuka 8 jenis dan 24 skema. Panel menampilkan arahan pemilihan sesuai peran, jarak kontak, validasi, serta tindakan koreksi. Bukti awal 344 × 568, minimum 304 × 350, dan laporan editor ada di `.artifacts/ui-fix-2026-12-06/joinery/` dari root monorepo.

## Rilis 0.2.1 pada 5 Desember 2026

| Pemeriksaan | Hasil dan bukti |
| --- | --- |
| Panel SketchUp 2027 (`27.0.277`) | 14 pemeriksaan lulus. Ke-24 varian menampilkan skema berbeda dan panduan sebelum part dipilih. Setelah dua klik di viewport, Dowel menampilkan **Profil potong model**. Perubahan diameter memperbarui gambar dan tombol **Terapkan** aktif. `.artifacts/native/diagram-catalog/20261205-190110-201/result.json`, `desktop.png`, dan `dowel-panel.png`. |
| Panel Chromium | 22 pemeriksaan lulus, termasuk skema, panduan, editor ukuran, navigasi keyboard, mode terang dan gelap, dan tombol utama pada panel hingga 304 × 330 px untuk editor dan 300 × 520 px untuk tahap pemilihan. Nol galat browser dan permintaan HTTP. `.artifacts/verification/joinery-0.2.1-browser.log`. |
| Suite lokal dan Hub | Ruby 69 tes dan 450 asersi, uji rollback installer Python, dan cek sintaks JavaScript lulus. Pipeline Hub `dev_check.py --skip-build` menghasilkan `DEV_CHECK_PIPELINE_OK`, termasuk 14 tes Python dan 132 subtes. `.artifacts/verification/joinery-0.2.1-tests.log`, `.artifacts/verification/ecosystem-0.2.1-offline.log`. |
| Paket dan installer | Dua build RBZ identik. Seluruh 51 berkas cocok dengan paket pada instalasi 2027 serta hasil installer Hub pada folder uji. SHA-256 `4f03c5b3bcf71fb1cdb3c9cbedae90ed6aa5be5ce78447d16fa01ebe6614a76a`. `.artifacts/verification/joinery-0.2.1-build.log`, `.artifacts/verification/joinery-0.2.1-native-install.log`, `.artifacts/verification/ecosystem-0.2.1-install.log`. |
| Registrasi live | `live_audit.py --reload` memuat Joinery Studio 0.2.1 dengan enam alat MCP. Delapan pemeriksaan baca lulus dan identitas model kerja tetap sama. `.artifacts/verification/ecosystem-0.2.1-live.json` dan `.log`. |

Uji native rilis ini mencakup panel dan pratinjau pada salinan model dua balok, dengan hash `.skp` yang sama sebelum dan sesudah uji. Matriks geometri **Terapkan**, **Regenerate**, dan **Undo** pada SketchUp 2027 dan 2023 tercatat pada rilis 0.2.0 di bawah.

Audit bersama B.I.M.A-DEV-INFRA menggunakan pin `07ab3086e79a8daff13f225fd587d4cd5fea75ba` dengan bukti di `.artifacts/verification/release-0.2.1-audit/`.

## Rilis 0.2.0 pada 5 Desember 2026

### SketchUp Desktop

| Pemeriksaan | Hasil dan bukti |
| --- | --- |
| Preview di viewport | Dua pick SketchUp menghasilkan **Kontak bidang**, celah 0,00 mm dan poligon 25 × 55 mm. Uji juga memeriksa rotasi, mirror, hierarki, dan toleransi celah 0,8 serta 1,1 mm. Paket final terlihat di `.artifacts/native/phase0/20261205-112914-923/desktop.png`. `result.json` mencatat 27 pemeriksaan lulus. |
| Katalog | 24 dari 24 varian lulus pada 2027 dan 2023. Tiap fixture memeriksa volume, solid, Regenerate, Undo dan registry, termasuk Minifix dengan lubang beririsan. Hasil ada di `catalog-results.json` untuk `.artifacts/native/catalog/20261205-112543-162/` (2027) dan `20261205-112543-375/` (2023). Ruby di kedua paket uji identik dengan paket final. Versi final memperbarui tampilan angka di `app.js` dan `style.css`. |
| Alur panel | Apply Blind 10 × 25 × 20 mm mengubah volume masing-masing part tepat 5.000 mm³. Setelah tiga edit (18, 16, 18 mm), Undo mundur satu edit dan Redo memulihkan hasil terakhir. **Sinkronkan semua** memindah pocket 25 mm dan mempertahankan UUID. `.artifacts/native/lifecycle/20261205-112543-537/result.json` dan `lifecycle-after-sync.skp`. Alur dasar panel pada 2023 tercatat di `.artifacts/native/lifecycle/20261204-183502-639/result.json`. |
| Geometri dan definisi | 47 pemeriksaan native lulus, termasuk nested level 3, mirror, dua sambungan dan chamfer manual, normalisasi skala dengan satu Undo, Make Unique, dan empat pasangan simetris. Preview mendeteksi tabrakan lalu memvalidasi perbaikan 45° serta kedalaman 13 mm. Chamfer 1,5 mm terukur saat Apply dan Regenerate. `.artifacts/native/geometry-matrix/20261205-112543-444/result.json`. |
| Presisi CNC | Dogbone, T-Bone, Rounded Tenon, dan potongan miring lulus uji native. Staging 100× menangani slot 0,0127 mm dan menjaga identitas face asli. Slot 0,0001 mm pada fixture ditolak dengan rollback. `.artifacts/native/cnc-precision/20261205-112506-651/result.json`. |

### Keluaran produksi dan ekosistem

| Pemeriksaan | Hasil dan bukti |
| --- | --- |
| BOM dan OpenCutList | SketchUp 2027 membuka ulang `.skp` dan menemukan UUID asli. BOM Workshop 0.2.1 mengukur antar-bahu 300 mm dan bruto 318 mm. OpenCutList 7.1.0 membaca 318 × 25 × 55 mm dengan sumbu merah sebagai panjang dan material berserat. `.artifacts/native/reopen/20261205-113006-157/bom-report.json` dan `opencutlist-readback.json`. |
| DXF 2.5D | ezdxf 1.4.5 membaca file dalam mm tanpa galat atau perbaikan audit. Hasilnya memuat kontur luar tertutup, pocket 10 × 25 mm sedalam 18 mm, dado 18 × 250 mm sedalam 6 mm, serta empat bor Ø8 mm dengan jarak 24 mm. LibreCAD 2.2.1.6 merender ketiganya. `.artifacts/native/reopen/20261205-113006-157/external-readback.json`, `librecad-readback.json`. |
| Pipeline Hub | `DEV_CHECK_PIPELINE_OK` dan uji installer ekosistem terisolasi. Alat tulis Hub diuji pada salinan `.skp` melalui dispatcher produksi di kedua versi. Apply ditolak dalam mode baca. Satu Undo memulihkan kedua solid serta registry. `.artifacts/verification/ecosystem-0.2.0-release-offline.log`. |
| Paket dan audit live | Dua build RBZ identik. Seluruh 47 berkas Joinery dan 13 berkas BOM cocok dengan instalasi 2027. `live_audit.py --reload` menjalankan 8 pemeriksaan baca dengan 0 gagal, serta memuat Joinery 0.2.0 dan BOM 0.2.1. SHA-256 paket Joinery `b04182be703fdfe473c41e94f6c166b7acc935c06128fa559c99e882ced6eaa4`. `.artifacts/verification/release-0.2.0-build.log`, `ecosystem-0.2.0-release-live.json`. |
| Suite otomatis | Ruby 69 tes / 450 asersi, uji rollback installer Python, sintaks JS, dan 21 pemeriksaan Chromium. Editor panel diuji dengan kontrak callback Ruby asli. `.artifacts/verification/joinery-0.2.0-release-automated.log`, `.artifacts/panel/browser-editor-smoke.json`. |

Audit bersama B.I.M.A-DEV-INFRA memakai pin `07ab3086e79a8daff13f225fd587d4cd5fea75ba` dan konfigurasi audit masing-masing repo. Bukti snapshot Git lokal dan JSON kanonik di `.artifacts/verification/release-0.2.0-audit/`.

### Batas verifikasi

Instalasi Windows yang tersedia adalah SketchUp 2023 (23.0.419) dan 2027 (27.0.277). Uji native untuk 2022, 2024, 2025 dan 2026 masih terbuka. Pengujian CAD mencakup pembacaan geometri DXF 2.5D untuk arah potong tegak lurus. Pengujian fabrikasi pada mesin CNC fisik berada di luar bukti ini. Preset Minifix memakai ukuran baut Häfele S100 yang tercantum di panel.

### Riwayat 0.1.0

4 Desember 2026, WIB. Bukti mesin dan audit tersimpan di `.artifacts/verification/`. Bukti browser tersimpan di `.artifacts/panel/`.

## Joinery Studio

| Pemeriksaan | Hasil dan bukti |
| --- | --- |
| Geometri, viewport dan loader | Ruby 3.4.9 dan 2.7.7 masing-masing lulus 26 tes, 188 asersi, 0 gagal. `ruby-3.4.9.log`, `ruby-2.7.7.log`. |
| Panel Chromium | Chromium 158.0.8127.18 memverifikasi lima callback panel, keyboard, enam status hasil, tema terang/gelap, dan empat ukuran panel. Galat konsol dan permintaan HTTP tercatat 0. `browser-smoke.json`, `panel-kontak-330.png`. |
| Installer | Uji kegagalan penerbitan loader membuktikan rollback paket lama dan pemasangan ulang berhasil. Instalasi di folder sementara cocok dengan seluruh 18 anggota `.rbz`. `installer-tests.log`, `rbz-build.log`. |
| Paket RBZ | Dua build menghasilkan byte identik. Manifest, CRC, dan isi per anggota terverifikasi. SHA-256 `5c3b742ceef7b8655e2069c61f541e795503c86b8d4ac9f789e56470a05043ee`. |
| Model uji | SketchUp C API 2027 membaca ulang `.skp` dengan dua grup, masing-masing 6 face dan 12 edge. Bidang kontak 25 × 55 mm dan celah 0 mm. `fixture.json`. |
| Audit DEV-INFRA | Audit snapshot lokal dengan pin `07ab3086e79a8daff13f225fd587d4cd5fea75ba` memeriksa 35 berkas dan 4 tautan lokal dengan 0 temuan. `dev-infra-audit/report.md`, `dev-infra-canonical/canonical.json`. |

## Ekosistem SketchUp MCP

| Pemeriksaan | Hasil dan bukti |
| --- | --- |
| Pipeline Hub offline | `python scripts/dev_check.py --skip-build` menghasilkan `DEV_CHECK_PIPELINE_OK`. Suite Python Hub mencatat 14 tes dan 132 subtes lulus. Opsi ini menjalankan pengujian empat repo awal, sedangkan build Joinery diuji terpisah. `ecosystem-offline.log`. |
| Panel Hub | Uji resmi `tests/panel_smoke.py` lulus di Chromium untuk aksi panel, mode baca, tombol keyboard, dan tiga tampilan pada lebar 360, 445, 640, serta 900 px. `hub-panel-smoke.log`. |
| Installer ekosistem | `install_ecosystem.py --target` pada folder uji menemukan 5 repo. Paket Joinery terpasang dan 18 anggota cocok byte per byte dengan RBZ. `ecosystem-install-isolated.log`. |
| SketchUp 2027 (`27.0.277`) aktif | Joinery disinkronkan ke Plugins versi 2027. `live_audit.py --reload` mencatat 8 pemeriksaan, 0 gagal. Registry menemukan Joinery 0.1.0 dan memuat ulang 13 berkas Ruby. Instalasi Desktop, RBZ, dan source cocok untuk seluruh 18 berkas. `native-joinery-sync.log`, `ecosystem-live-readonly.log`, `native-source-parity.log`. |
| Alat baca Joinery | `call_plugin_tool` memanggil `joinery_studio.analyze_selection` pada Desktop, mengonfirmasi `writes_model: false`, batas toleransi, dan pesan untuk seleksi yang kurang dari dua part. ID model dan mode akses sama pada awal dan akhir uji. `joinery-mcp-live.json`. |
| Hasil analisis lewat Hub | Dispatcher dan Registry Hub produksi mengembalikan `contact`, celah 0 mm, dan empat titik yang membentuk bidang 25 × 55 mm. Seleksi SketchUp pada uji ini memakai fixture. `joinery-mcp-fixture.json`. |

## Mengulang uji visual

Buka salinan `tests/fixtures/kontak-dua-balok.skp`, klik **Tiang** lalu **Rel**, dan cek status **Kontak bidang** dengan celah `0,00 mm`. Tekan `Tab` untuk menukar peran dan `Esc` untuk memilih ulang. Uji tulis memakai salinan model yang memang disiapkan untuk pengujian.
