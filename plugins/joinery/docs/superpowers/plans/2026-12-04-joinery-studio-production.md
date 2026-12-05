# Rencana Implementasi Joinery Studio

> Kerjakan checklist per tahap. Gunakan eksekusi langsung atau agen paralel sesuai kendala tiap tugas. Koordinator memegang kontrak data, integrasi, dan penerimaan rilis.

Hasil eksekusi, ukuran yang terbukti, dan versi Windows yang masih menunggu lingkungan uji tersedia dalam [verifikasi rilis 0.2.0](../../VERIFICATION.md).

**Tujuan**  
Selesaikan cakupan master plan Joinery Engine v2 sampai pengguna dapat membuat, mengedit, menyinkronkan, dan mengekspor sambungan dari SketchUp Desktop.

**Arsitektur**  
Pakai loader, penangkap `InstancePath`, analisis kontak, panel `HtmlDialog`, dan registrasi MCP yang sudah ada. Solver menghitung profil dengan data Ruby murni. Adaptor SketchUp menerapkan profil pada model dalam satu operasi Undo dan menyimpan catatan sambungan. SketchUp menjalankan operasi model secara berurutan. [SketchUp Model API](https://ruby.sketchup.com/Sketchup/Model.html#start_operation-instance_method)

**Stack**  
SketchUp Ruby API, Ruby + Minitest, HTML/CSS/JS lokal, RBZ, Plugin-MCP-Sket, B.I.M.A-DEV-INFRA.

**Spesifikasi**  
`C:/Users/shint/Downloads/rancangan_arsitektur_master_plan_plugin_joinery_sketchup.md`, terutama §2–11. [Roadmap proyek](../../ROADMAP.md) · [Bukti 0.1.0](../../VERIFICATION.md)

```text
Pilih part → Cek kontak → Preview → Apply → Edit / Sync → BOM / DXF
```

## Titik awal dan definisi jadi

Build 0.1.0 mencatat 26 tes Ruby per runtime, panel Chromium, serta hot-reload dan validasi input MCP pada SketchUp 2027. Alur dua klik, sorotan, dan hasil kontak untuk dua part masih memerlukan bukti di Desktop. Operasi Apply, Undo, Edit, Sync, dan keluaran produksi adalah pekerjaan implementasi berikutnya. [Bukti 0.1.0](../../VERIFICATION.md)

1. Dari panel Apple, pengguna memilih dua part, melihat ukuran dan preview, lalu membuat sambungan yang terukur.
2. Apply, Edit, dan Sync memperbarui geometri dan metadata dalam satu Undo per aksi. Simpan dan buka ulang `.skp` mempertahankan sambungan.
3. Katalog §7 master plan tercakup. Setiap keluarga sambungan memiliki fixture ukuran, kasus gagal, dan hasil yang terlihat di SketchUp.
4. BOM membaca panjang produksi yang benar. DXF memuat kontur dan layer sesuai operasi, dengan ukuran yang cocok setelah dibuka di CAD/CAM.
5. RBZ rilis terpasang pada versi SketchUp yang dinyatakan didukung. Bukti uji native, log offline, audit ekosistem, dan SHA-256 paket tercatat di [VERIFICATION.md](../../VERIFICATION.md).

## Kendala proyek

- Gunakan inci saat memanggil SketchUp Ruby API. Simpan parameter produksi dalam mm dan tampilkan satuan model saat pengguna mengisi ukuran. Toleransi celah pada preview berkisar 0–1 mm.
- Preview dan observer bekerja dalam mode baca. Uji tulis hanya pada salinan fixture `.skp` dengan izin Bima. Pada model kerja, ikuti audit baca Hub.
- Pertahankan sumbu lokal, origin, material, tag, dan penyesuaian manual part yang masih sah. Konfirmasi pilihan part bersama sebelum Apply. Geometri dan catatan tersimpan dalam transaksi yang sama.
- Hub menjalankan akses model di thread utama. Alat MCP baca tetap tersedia. Saat aksi tulis diekspos melalui Hub, tetapkan satu pemilik Undo dan jalankan dengan pemeriksaan model aktif, mode baca, dan konteks edit yang sama dengan UI.
- Gunakan konfigurasi `.bima/audit.json` dan workflow reusable DEV-INFRA. Simpan bukti di `.artifacts/` dan catat hasil aktual di repositori. Teruskan kegagalan yang berasal dari runner shared ke DEV-INFRA. Promosikan akar masalah yang sama setelah muncul di dua proyek.

## Risiko yang harus tertangkap uji

| Risiko | Uji yang menutupnya |
| --- | --- |
| Transform induk terhitung dua kali pada edit bersarang atau arah potong terbalik pada mirror | Tahap 1 menguji kedalaman 1 dan 3, parent berotasi, mirror, serta perbandingan ukuran dunia. |
| Satu potongan mengubah kaki lain yang berbagi definisi | Tahap 3 membandingkan definisi dan volume keempat kaki sebelum dan sesudah Apply. |
| Regenerate menghapus chamfer manual atau bagian dari sambungan lain | Tahap 3 menguji dua sambungan pada satu tiang dan perubahan manual sebelum edit. |
| Preview lama dipakai setelah part dipindah, dihapus, atau model berpindah | Tahap 2–3 memeriksa kembali jalur instance dan matriks pada Apply dan Sync. |
| Unit atau sumbu berubah ketika data dibaca BOM atau CAD/CAM | Tahap 4 mengukur panjang, uraian serat, dan kontur dari hasil yang diimpor ulang. |

## 1. Buktikan fitur preview di SketchUp Desktop

**File kerja**  
`tests/fixtures/kontak-dua-balok.skp`, `src/joinery_studio/tools/occurrence.rb`, `tools/joinery_tool.rb`, `tools/preview_renderer.rb`, `ui/dialog_controller.rb` dalam `src/joinery_studio/`. Tambahkan pemeriksaan native khusus Joinery di `tests/sketchup/phase0_preview.rb` bila diperlukan untuk mengulang pembacaan hasil.

- [ ] Buka salinan [fixture dua balok](../../../tests/fixtures/kontak-dua-balok.skp) pada SketchUp Desktop 2027. Catat nomor build, hash RBZ, dan file yang diuji.
- [ ] Jalankan **Extensions → Joinery Studio → Pilih komponen → Tiang → Rel**. Catat status **Kontak bidang**, celah **0,00 mm**, dan poligon **25 × 55 mm**. Rekam sorotan native dan panel pada tangkapan yang sama.
- [ ] Uji arah peran dengan `Tab`, pembatalan dengan `Esc`, dan kasus celah terukur 0,8 mm serta 1,1 mm pada fixture khusus. Catat respons saat toleransi 0 lalu 1 mm.
- [ ] Uji bentuk bersarang, orientasi 17,5°/45°/90°, mirror, skala ortogonal, edge contact, dan shear. Gunakan dua part terpilih untuk memanggil `joinery_studio.analyze_selection` lewat Hub dan bandingkan posisi poligon dengan fixture.
- [ ] Perbaiki regresi yang ditemukan pada jalur native. Simpan bukti sebelum dan sesudah di `.artifacts/native/phase0/`. Tahap ini lulus setelah panel dan sorotan bekerja di Desktop.

## 2. Buat satu sambungan utuh

**Hasil**  
Blind mortise & tenon dari Preview dan Apply sampai Undo/Redo. Satu jenis sambungan ini menjadi uji bagi seluruh jalur hitung, potong, dan simpan.

| File di `src/joinery_studio/` | Kontrak |
| --- | --- |
| `joints/base_joint.rb`, `joints/mortise_tenon.rb` | `MortiseTenon.solve(input:, params:)` mengembalikan `GeometrySpec` murni. Input berisi jalur host dan guest, bidang kontak, dan transform. Operasi berisi target, profil dan arah lokal, kedalaman, serta jenis tambah atau potong. |
| `core/validation/structural_validator.rb`, `core/validation/instancing_guard.rb` | `StructuralValidator.check(spec:, existing:, profile:)` menghasilkan daftar temuan berisi kode, tingkat, nilai ukur, dan pesan. `InstancingGuard.check(pair:)` menghasilkan jumlah instance terdampak serta pilihan Apply yang valid. |
| `core/geometry/apply_joint.rb`, `core/geometry/solid_sanitizer.rb`, `core/geometry/axes_protector.rb` | `ApplyJoint.call(model:, spec:, instancing:, manage_operation: true)` menyelesaikan ulang instance, memvalidasi ulang, memotong dan memeriksa kedua solid, lalu mengembalikan `JointRecord`. Jalur UI memakai transaksi milik `ApplyJoint`. Jalur MCP bertanda `auto_undo: true` memakai transaksi Hub dan memanggilnya dengan `manage_operation: false`. |
| `core/registry/joint_record.rb`, `core/registry/storage_manager.rb` | `JointRecord` mengikuti schema v2 dengan UUID, jenis, part dan jalur persisten, parameter, snapshot transform relatif, dan metadata. `StorageManager.read(model, uuid)` dan `write(model, record)` menggunakan tiga dictionary di §5.1. |
| `ui/dialog_controller.rb`, `ui/web/`, `tools/joinery_tool.rb` | Panel menyajikan input dimensi, tingkat validasi, preview, dan aksi Apply. `Tab` menukar peran, `X` menampilkan X-Ray, `E` menampilkan exploded view, `Enter` menjalankan Apply, dan `Esc` membatalkan preview. |

- [ ] Buat `tests/test_joint_solver.rb` dan `tests/sketchup/blind_mortise_tenon.rb`. Fixture sintetik memakai lidah 10 × 25 × 20 mm, clearance eksplisit 0, dan profil persegi. Sejajarkan ukuran dan posisi lubang dengan fixture.
- [ ] Jalankan preflight terhadap bentuk aktual part. OBB mengusulkan bidang kontak. Apply memerlukan kondisi terukur yang cocok dengan jenis potong. Uji rasio tebal, pipi mortise, jarak ujung serat, punggung lubang, dan tabrakan antar lubang sebagai aturan desain yang dapat diperiksa.
- [ ] Buat dan ukur sambungan di fixture. Bersihkan sisi internal dan garis coplanar yang dihasilkan potongan. Periksa solid, volume, sumbu, origin, dan UUID. Simulasikan kegagalan setelah part pertama dipotong. Setelah abort, geometri dan metadata harus cocok dengan snapshot awal.
- [ ] Tampilkan parameter alignment, offset, ukuran, status instancing, dan hasil validasi di panel Apple. Terapkan material kaca pada header dan permukaan matte pada bagian input. Uji callback dan status visual menggunakan Chromium serta Desktop. [Apple HIG Materials](https://developer.apple.com/design/human-interface-guidelines/materials)
- [ ] Terapkan sambungan dari UI, Undo satu kali, lalu Redo satu kali. Ukur ulang kedua part dan verifikasi UUID ikut dipulihkan. Simpan log ukuran dan rekaman native di `.artifacts/native/blind/`.

## 3. Lengkapi sambungan inti, Edit, dan Sync

**File kerja**  
`joints/half_lap.rb`, `joints/dado_rabbet.rb`, `joints/mortise_tenon.rb`, `core/geometry/mesh_healer.rb`, `core/registry/sync_checker.rb`, `tools/sync_inspector_tool.rb`, dan adaptor panel. Tambahkan skenario berulang di `tests/sketchup/joint_lifecycle.rb`.

- [ ] Lengkapi Mortise & Tenon dengan Through, Haunched, Offset/Flush, Mitred Corner, dan Drawbore Peg Hole. Buat Half-Lap untuk Corner, T dan Cross beserta clearance/chamfer, serta Dado tembus, Stopped Dado dengan notched corner, dan Rabbet. Uji opsi Auto Mitred 45° dan Auto Shorten Depth pada dua lubang yang bertabrakan.
- [ ] Implementasikan Edit dan Regenerate per UUID. Periksa tag entitas dan bangun ulang bidang induk dengan mempertahankan batas sambungan lain. Uji chamfer manual, dua mortise pada satu kaki, dan tiga kali Edit diikuti Undo/Redo.
- [ ] Simpan dan buka ulang `.skp` di Desktop. Pulihkan catatan dengan jalur persisten. Uji part yang diganti nama, dipindah, digandakan, atau dihapus. Uji model lama tanpa registry serta record yang rusak atau berasal dari schema versi mendatang. Record tak dikenal tetap tersimpan dan muncul sebagai status yang dapat ditindaklanjuti. [SketchUp InstancePath API](https://ruby.sketchup.com/Sketchup/InstancePath.html)
- [ ] Implementasikan `SyncChecker.status(model:, record:)` dengan ambang selisih posisi di atas 0,05 mm atau rotasi di atas 0,1°. Observer hanya menghitung status. Geser rel 25 mm, pastikan berstatus stale, lalu verifikasi **Sync Selected** dan **Sync All** menutup lubang lama serta membentuk lubang baru.
- [ ] Buktikan skenario dua definisi unik, empat kaki bersama, dua part dengan definisi sama, opsi **Make Unique**, dan **Terapkan ke Semua Simetris**. Hitung juga instance terdampak dari parent bersama. Uji mirror, normalisasi definisi dan kompensasi skala lokal sesuai §4.2, serta kasus tepat di ambang skala `1e-4` dan shear `1e-3`. Uji perubahan model saat preview terbuka dan periksa hasil pulih jika instance rusak atau konflik.

Tahap inti naik ke produksi setelah Apply, Edit, Sync, Undo, Redo, dan buka ulang model lulus dengan bukti Desktop pada semua keluarga inti. Jika alat tulis tersedia dari MCP, uji penolakan saat mode baca dan periksa satu aksi Undo dari panggilan Hub pada fixture.

## 4. Lengkapi CNC, sambungan produksi, dan keluaran kerja

**File kerja**  
`core/geometry/cnc_corner_builder.rb`, `joints/bridle_joint.rb`, `joints/dowel_domino.rb`, `config/presets_default.json`, `ui/web/`, `exporters/cutlist_bridge.rb`, dan `exporters/dxf_25d_exporter.rb`. Kontrak keluaran diuji di `tests/test_production_exports.rb` dan `tests/sketchup/production_case.rb`.

- [ ] Implementasikan preset Square, Dogbone, T-Bone, dan Rounded Tenon. Ukur clearance pipi 0,15 mm per sisi, tepi 0,20 mm per sisi, kantong lem 2,0 mm, dan tip chamfer 1,5 mm sebagai default master plan. Periksa radius Dogbone/T-Bone sebesar diameter mata bor dibagi dua ditambah 0,1 mm. Uji profil kecil, winding mirror, serta pendekatan skala sementara 100× untuk profil yang memerlukan stabilitas geometri.
- [ ] Tambah Twin Tenon, Wedged Through, Angled/Mitred Rail Tenon, Corner/T-Bridle, serta array Dowel dan Loose Tenon. Uji ukuran, jarak, arah, hasil simetris, dan dua potongan yang bertabrakan. Tampilkan saran Twin atau Haunched pada rel di atas 120 mm sesuai rancangan.
- [ ] Tambah preset bengkel yang bisa disimpan dan dimuat. Validasi impor JSON dan uji ekspor-impor ulang. Periksa format angka mm/cm/inch tetap menghasilkan ukuran model yang sama.
- [ ] Lengkapi `CutlistBridge.describe(part:)` dengan `net_shoulder_length_mm`, `gross_length_mm`, dan `joints_summary`. Uji plugin-BOM membaca kontrak Joinery dan OpenCutList menghitung ukuran serta arah serat melalui sumbu part. Scanner BOM saat ini membaca bounds. Gunakan pengujian kontrak sebelum mengubah konsumen metadata. [Dokumentasi OpenCutList](https://docs.opencutlist.org/getting-started/components)
- [ ] Buat `Dxf25dExporter.export(parts:, path:)` dalam mm. Uji loop luar tertutup dan layer `CUT_OUTSIDE_Z{thickness}`, `POCKET_MORTISE_Z{depth}`, `POCKET_DADO_Z{depth}`, dan `DRILL_D{diameter}_Z{depth}`. Muat ulang DXF pada parser dan CAD/CAM, lalu ukur satu kontur, satu pocket, dan satu drill. [Autodesk DXF Units](https://help.autodesk.com/cloudhelp/2024/ENU/AutoCAD-DXF/files/GUID-A85E8E67-27CD-4C59-BE61-4DC9FADBE74A.htm) · [Autodesk Closed Polylines](https://help.autodesk.com/cloudhelp/2024/ENU/AutoCAD-DXF/files/GUID-748FC305-F3F2-4F74-825A-61F04D757A50.htm)

Selesaikan pilihan baru untuk integrasi yang belum jelas setelah riset minimal 50 sumber relevan sesuai AGENTS. Catat sumber, hasil eksperimen fixture, dan keputusan pada repo. Prioritaskan dokumentasi API, kode dan isu dari maintainer, kasus komunitas yang dapat direproduksi, serta referensi geometri dan fabrikasi yang relevan.

## 5. Lengkapi katalog dan rilis

**File kerja**  
`joints/finger_joint.rb`, `joints/dovetail.rb`, `joints/cam_lock.rb`, dan fixture katalog. Perbarui `scripts/build_rbz.py`, `docs/VERIFICATION.md`, dan panduan pengguna sesuai hasil.

- [ ] Tambah Finger/Box Joint, Through dan Half-Blind Dovetail, Cam-Lock/Minifix, serta shelf pin. Untuk setiap jenis, uji preview, ukuran potong, Edit, dan Undo pada fixture Desktop.
- [ ] Jalankan matriks native Windows 2022–2026 dari master plan dan 2027 yang dipakai Bima. Mulai pada instalasi 2023 dan 2027 yang sudah ditemukan. Catat hasil dan hambatan per versi. Gunakan API pemeriksaan solid yang tersedia pada versi tersebut. [SketchUp ComponentDefinition API](https://ruby.sketchup.com/Sketchup/ComponentDefinition.html#manifold%3F-instance_method)
- [ ] Jalankan tiga suite Ruby awal dan suite tambahan, uji Chromium, `python scripts/dev_check.py --skip-build` dari Hub, serta audit DEV-INFRA. Periksa laporan aktual dan jalankan ulang regresi yang gagal dalam cakupan Joinery.
- [ ] Bangun RBZ dua kali, cocokkan SHA-256 dan isi paket, lalu uji instalasi dengan installer bersama pada folder Plugins terisolasi. Lakukan satu putaran instalasi dan uji fitur dari paket itu di SketchUp Desktop. Audit `live_audit.py --reload` dalam mode baca pada model kerja.
- [ ] Perbarui panduan pengguna dan catatan rilis. Arsipkan fixture, data ukuran sebelum/sesudah, log perintah, paket, laporan audit, dan screenshot asli untuk setiap tahap. Rilis selesai ketika matriks fungsional dan kompatibilitas yang dijanjikan memiliki bukti.

## Urutan dan estimasi

| Tahap | Perkiraan usaha | Perkiraan beban limit mingguan |
| --- | --- | --- |
| 1. Tutup uji preview native | 1–2 hari kerja | Rendah–sedang |
| 2. Satu sambungan dengan Apply dan Undo | 3–5 hari kerja | Sedang–tinggi |
| 3. Sambungan inti dan lifecycle | 7–12 hari kerja | Tinggi |
| 4. Produksi, BOM, dan CNC | 8–15 hari kerja | Tinggi |
| 5. Katalog akhir dan rilis | 5–10 hari kerja | Sedang–tinggi |

Perkiraan awal 24–44 hari kerja. Sesuaikan setelah melihat hasil pertama di Desktop, ketersediaan versi uji, dan alat CAD/CAM. Setelah kontrak solver dan kasus sambungan pertama stabil, pekerjaan solver varian, panel, dan fixture bisa dibagi per modul. Satu koordinator memverifikasi semuanya pada paket yang sama.
