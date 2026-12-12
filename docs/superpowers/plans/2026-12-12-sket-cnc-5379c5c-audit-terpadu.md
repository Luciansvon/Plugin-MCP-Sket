# Sket CNC — Rencana implementasi dan verifikasi audit 5–1.000 putaran

> **Untuk pelaksana** Gunakan `subagent-driven-development` atau `executing-plans` saat implementasi. Koordinator memegang kontrak antarmodul, keputusan kode, integrasi dan penilaian bukti. Subagen yang diminta Bima memakai GPT‑6 Luna High.

**Tujuan** — Cegah pekerjaan yang salah ukuran, tidak lengkap atau sudah kedaluwarsa mencapai ekspor. Buktikan hasilnya dari pemindaian papan sampai program per lembar dan sisi.

**Arsitektur** — Ruby memindai model, menyimpan hasil dan menulis file. Worker Rust memvalidasi, menata, merencanakan lintasan, mensimulasikan dan membuat keluaran. Panel JavaScript menampilkan hasil dan mengirim perubahan melalui HtmlDialog.

**Teknologi** — SketchUp Desktop 2023+ di Windows x64, Ruby, Rust, JavaScript, WebGL/Canvas, Python dan Chromium. Target lokal untuk uji host adalah SketchUp 2027.

**Spesifikasi** — [Indeks tujuh laporan dan dua rekaman JSON](#sumber) · [Peta seluruh ID](#peta-id) · [Bukti dan perintah uji](#verifikasi). Acuan kode [5379c5c](https://github.com/Luciansvon/Plugin-MCP-Sket/tree/5379c5cf4680815366aa7dc56c501afe7188e73d/plugins/sket-cnc).

## Keputusan untuk Bima

**Kandidat uji lokal. Tahan produksi.** Sepuluh kasus kritis telah diuji dengan rekonstruksi sintetis. Lihat [hasil dan batas tiap paket](../../../plugins/sket-cnc/docs/VERIFICATION.md) sebelum memakai daftar ini. Kotak di bawah adalah kriteria penerimaan awal. Bukti yang masih dibutuhkan mencakup proyek TA asli, pemeriksaan independen, SketchUp Desktop dan uji operator.


| Urutan | Hasil yang harus terlihat | Paket dan ketergantungan |
| --- | --- | --- |
| 1 | Job lama tidak bisa diekspor setelah input berubah. Gagal menyimpan tidak merusak file lama. | 01–04. Mulai 01 dan 03 paralel. Tetapkan identitas job sebelum 02 dan 04. |
| 2 | Dimensi, lubang, posisi dan ketebalan papan cocok dari SketchUp sampai lembar. | 05–07 dan aturan alat 08. Kerjakan 05, 06 dan 08 paralel setelah 01. Gabungkan ke 07. |
| 3 | Bor, kantong, tab, ukiran dan relief menghormati batas benda kerja. | 09–14 memakai hasil 05–08. Pisahkan pemilik file Rust. |
| 4 | Simulasi, ekspor per sisi dan panel memperlihatkan operasi yang sama. | 15–18. Uji panel 17–18 bisa disiapkan sejak 02, cek akhir sesudah 15–16. |
| 5 | Paket yang diuji identik dengan yang dipasang. Job asli dan mesin sasaran punya bukti tersendiri. | 19 dapat disiapkan paralel. 20 mengikuti seluruh paket terkait. |

**Estimasi implementasi** — 12–20 hari-orang untuk perangkat lunak, dengan ketidakpastian terbesar pada geometri dan relief 3D. Hitung ulang setelah satu paket geometri lulus. Jadwal bengkel, pengumpulan job dan validasi katalog bergantung pada ketersediaan data.

### Pembagian tanggung jawab

| Pemilik | Paket | Titik serah ke koordinator |
| --- | --- | --- |
| Koordinator | 01, 07, 15, 20 | Kontrak `main.rs` dan `model.rs`, skema ID, penataan efektif, urutan operasi, pemeriksaan ulang dan keputusan rilis |
| Geometri dan CAM 2,5D | 06, 09, 10, 11 | Kontur valid dan sapuan terukur. Kerjakan 09 → 10 → 11 berurutan karena ketiganya mengubah `phase2_cam25d.rs`. |
| CAM lanjutan dan simulasi | 12, 13, 14, 16 | Ukir, permukaan dan balik papan. Selesaikan 12 sebelum 14 di `phase3_advanced.rs`. Sepakati transformasi dengan 06. |
| Ruby dan paket | 03, 04, 05, 19 | Siklus job, ekspor, model dan installer. Koordinator menggabungkan perubahan ke `dialog_controller.rb` bersama 02. |
| Panel dan pustaka | 02, 08, 17, 18 | Revisi hasil, data alat, kontrol dan render. Satukan edit `app.js` dan uji panel. Serahkan aturan alat Rust pada 08 sebelum 09. |

Tiga investigasi Luna High yang sudah selesai mencakup geometri dan nesting, relief 3D, serta Tab 5 dan ekspor. Koordinator mengulang pengukuran origin dan persilangan, memeriksa kontrak Z, menguji validasi lintas perintah dan menyuntikkan kegagalan penyimpanan di direktori uji. Tabel di atas membagi pekerjaan implementasi berikutnya.

## Batas kerja bersama

- Satuan geometri mm. Definisikan sumbu lokal dan permukaan atas sebelum CAM. Gunakan satu transformasi untuk seluruh fitur, satu identitas unik per instans, lembar, sisi dan operasi.
- Pertahankan pembacaan model lama dan `schema_version=1` untuk penambahan opsional. Perubahan makna parameter memerlukan migrasi eksplisit. Pertahankan batas 200 part, 500 instans dan `MAX_POINTS=100_000` dengan hitung aman sebelum alokasi.
- SketchUp API tetap di thread utama. Pasangkan operasi Undo hanya dengan operasi yang berhasil dimulai. Pisahkan batas pesan Hub 1 MiB, IPC Rust 32 MiB dan potongan pratinjau 128 KiB.
- Untuk masalah keselamatan, hasil harus berupa penolakan terstruktur atau `safety_checks.level=error` dengan `gcode_files=[]`. Simpan diagnostik. Periksa semua lembar sebelum mengizinkan ekspor satu set.
- Uji mesin dan konfigurasi pengendali memerlukan bukti bengkel. Angka katalog, SKU dan angka audit adalah masukan untuk verifikasi. Jangan menjadikannya batas mesin universal.

## Fokus pemeriksaan

1. Model berubah saat hitung, lalu hasil lama datang terlambat. Uji 02–03 mengikat hasil ke model dan revisi permintaan.
2. Lengan tipis berpindah titik acuan setelah relief atau rotasi. Uji 05–07 memeriksa posisi terhadap titik desain yang tetap.
3. Pustaka model lama memakai nomor T yang berbeda dari tabel baru. Uji 08 menjaga identitas dan pengaturan tersimpan.
4. Pulau berbentuk huruf, sekat dan komponen tetangga harus tetap utuh. Uji 09–13 dan 16 mengukur seluruh sapuan pisau.
5. Hasil beda lembar, sisi atau pengendali tidak boleh tercampur. Uji 04, 14–16, 18 dan 20 membandingkan keluaran dengan model uji.

## Sepuluh kasus kritis

Status berikut mengukur perilaku versi awal. Angka lokal berasal dari fixture sintetis pada worker Windows dengan SHA-256 `68954245395614165a2aa930294985c508845d59f6379b9537af17b8899110e7`. Setiap baris tetap terbuka sampai uji setelah perbaikan berhasil.

| ID dan paket | Bukti sebelum perbaikan | Syarat lulus |
| --- | --- | --- |
| S200-01 · 06 | Lengan L 2 mm, T-bone Ø6. Kontur bergeser +1,04939 mm terhadap kelima fitur. Kontrol tanpa relief dan lengan 8 mm memberi nol. | Selisih relatif terhadap sudut asli ≤0,001 mm untuk setiap fitur yang valid. Tolak relief yang menembus dinding. |
| S200-02 · 06 | Pada Z −3,5 dan −6 mm, bentuk C menghasilkan 30 persilangan per lapis. Enam di antaranya terjadi dalam cincin yang sama pada tiap lapis. Kerusakan fisik belum diukur. | Tidak ada persilangan diri pada setiap cincin atau sapuan di luar area izin. Blokir hasil ambigu. |
| S200-03 · 07 | Papan 12 dan 18 mm masuk satu lembar dan satu program. | Dua kelompok stok, dua lembar, dua keluaran pada contoh satu sisi. |
| S200-04 · 13 | Pada benda 1.200 × 20 mm, lintasan di puncak desain Z=0 turun ke −1,122 mm. Pada pembanding lebar 500 mm, selisihnya masih 0,468 mm. | Bandingkan dengan referensi lebih rapat. Target regresi yang diusulkan untuk kedua fixture ≤0,05 mm. Uji terpisah material sisa radial dan aksial. |
| S200-05 · 08 | Ukir V menerima `endmill_6` dan menghasilkan program. | Operasi ukir V dan chamfer menolak jenis atau sudut yang tak sesuai sebelum pembentukan lintasan. |
| S200-06 · 09 | Bor Ø120 pada papan 80 × 80, margin 80. Pusat keluar 17,276 mm dan satu program tetap dibuat. | Tolak di batas part meskipun masih di dalam lembar, termasuk pada lekukan. |
| S500-27 · 10 | Kantong 200 × 200. Jalur terdekat dari pusat berjarak 97 mm setelah dogbone/T-bone, kontrol 2,5 mm. | Ukur cakupan seluruh area target pada kedalaman akhir. Nol pulau tak direncanakan. |
| S500-28 · 07 | Jarak pusat 8 mm ke papan sebelah dengan radius 12,5 mm menghasilkan tumpang tindih 4,5 mm. | Tidak ada irisan sapuan dengan part lain setelah pembulatan koordinat keluaran. |
| S500-29 · 13 | Satu vertex +8 mm mengubah kedalaman terendah relief datar dari 0 ke −8 mm. | Tolak data di luar acuan. Bidang valid seluruhnya −3 mm tetap −3 mm. |
| S1000-76 · 12 | Huruf O sintetis memiliki 24 segmen potong sepenuhnya di dalam pulau sampai −4 mm. | Pulau O/A/B/8 utuh dan area ukir sekitarnya benar-benar dikerjakan. |

## Debug integrasi

- **Validasi** — Pada papan 100 × 80 × 18 mm, `qty=0` atau `gap_mm=101` masih menghasilkan DXF di `nest_and_dxf`. CAM menolak keduanya. Kedua jalur sudah menolak celah −1. Tes harus membedakan ketiga kasus.
- **Ruby 3.2.11** — Respons kosong memicu `NoMethodError` pada `bytesize` dan status tertinggal `running`. Kunci pemilik bernilai sama pada objek string berbeda menghasilkan `unknown_job`. Pustaka `[null]` memicu `ArgumentError`.
- **Penyimpanan** — Simulasi disk penuh pada file kedua menimpa file pertama dengan isi uji. Payload kosong yang ditolak tetap membuat folder. Uji dilakukan di direktori sementara.
- **Panel** — Chromium dengan bridge tiruan masih mengirim `export_gcode` setelah bahan diubah ke `plywood_hpl`. Saat HUD memberi `playing=false` pada 100%, tombol tetap “Jeda”. Belum diuji di HtmlDialog native.

## Cara mengerjakan setiap paket

File Rust di bawah mengacu ke `plugins/sket-cnc/native/backend/src/`, Ruby ke `plugins/sket-cnc/src/sket_cnc/`, JavaScript dan HTML ke subfolder `ui/`. Jalur `tests/` dan `scripts/` mengacu ke root plugin kecuali dinyatakan lain. [Kontrak repo](../../../ARCHITECTURE.md) · [Kontrak pengaya](../../ECOSYSTEM-PLUGIN-CONTRACT.md) · [Standar UI](../../UI-STANDARD.md).

Untuk setiap paket, simpan fixture minimal dan keluaran awal, pastikan uji gagal karena gejala yang dimaksud, ubah fungsi yang ditunjuk dan jalankan ulang beserta kontrol valid. Koordinator meninjau diff, hasil uji dan dampak ke paket dependen sebelum commit terpisah. Satu pemilik edit per file, termasuk berkas uji bersama. Nama uji di bawah adalah target penambahan.

### 01 · Satu validator sebelum dua jalur hitung

- [ ] **Uji** `same_validation_for_nest_and_cam` dalam `main.rs` melalui `solve` dan `tests/production_smoke.py`. Kirim part uji di atas, ID ganda, total 501, koordinat non-finite, sudut/stepover tak valid, kedalaman ekstrem dan sheet 10⁹ mm. Kontrol 500 instans di uji validator.
- [ ] **Kode** Panggil `validate_generate_command(&Command) -> Result<(), JobError>` sebelum kedua cabang. Samakan pemeriksaan di `phase1_prep.rs::run_nest_and_dxf` untuk pemanggil langsung. Gunakan akumulasi yang menolak overflow, hitung seluruh titik dan biaya ekspansi berdasarkan qty. Tolak parameter di luar rentang efektif serta nilai yang membulat menjadi nol. Normalisasi kapitalisasi enum, tolak ejaan asing.
- [ ] **Lulus** Nilai invalid menghasilkan kode kesalahan konsisten sebelum alokasi dan tanpa keluaran. Uji `model.rs::ToolSpecWire` untuk membedakan kolom lama yang absen dan nilai invalid eksplisit. Verifikasi job ID, versi skema, ukuran dan penulisan sementara unik di `main.rs::run/write_response`, termasuk percobaan ulang setelah file sementara tersisa.

### 02 · Cache panel, DXF dan MCP

- [ ] **Uji** `test_export_requires_current_revision` di `tests/test_sket_cnc.rb` dan `tests/panel_smoke.py`. Hitung A, ubah bahan, mesin, pisau, jumlah atau lembar, lalu coba ekspor A. Ulangi saat hitungan B gagal mulai, B selesai terlambat, model berganti, dan nesting baru berhasil setelah CAM gagal.
- [ ] **Kode** Di `app.js::bindEvents/init/clearDerivedResults` pisahkan revisi geometri dan CAM. `dialog_controller.rb::dispatch/start_panel_job/panel_job_status/remember_cam/remember_nest` menyimpan hasil sukses beserta model, revisi, sumber dan job ID. Validasi ulang ketika ekspor atau preview di dialog serta `ecosystem_bridge.rb::export_files`. Jangan pilih DXF dengan mengutamakan cache lama secara mutlak.
- [ ] **Lulus** Ekspor yang tidak cocok ditolak sebelum dialog simpan. Hasil lama boleh dilihat sebagai riwayat. DXF dari nesting baru dapat diekspor sendiri. Tombol Simpan pustaka menunggu `panel_ready`. Pembatalan dan respons tertunda tidak mengaktifkan ulang hasil basi.

### 03 · Job Ruby dan perantara SketchUp

- [ ] **Uji** `test_job_finishes_once` di `tests/test_sket_cnc.rb`. Sisipkan respons kosong, terpotong dan terlalu besar, owner string salinan, owner model lain, dua start bersamaan, pembatalan, kegagalan spawn, akses sementara ditolak, indeks bagian `2**100` dan perpindahan model.
- [ ] **Kode** Di `backend.rb::start/find_job/read_response_file/finish/cleanup` lindungi transisi job, cocokkan nilai owner dan ID, periksa nil sebelum ukuran, tutup job dengan status terminal dan coba ulang pembersihan secara terbatas. Validasi rentang indeks sebelum `byteslice`. Di `app.js::callHost/runBackend` batasi waktu tunggu dan batalkan polling saat panel ditutup.
- [ ] **Lulus** Tepat satu job aktif, job berikutnya bisa berjalan setelah gagal, tidak ada PID yatim. Di `ecosystem_bridge.rb::register!/resolve_parts` deklarasikan `tools`, tolak scope atau payload invalid tanpa memindai model diam-diam. Pastikan notifikasi kesalahan dan encoding balasan aman untuk teks arbitrer. Uji 100 part melalui jalur Ruby dan potongan panel.

### 04 · Ekspor banyak file yang dapat dipulihkan

- [ ] **Uji** `test_export_rolls_back_second_failure` di `tests/test_sket_cnc.rb`. Uji file baru dan file yang sudah ada, kegagalan kedua akibat disk penuh atau izin, sufiks berbeda kapitalisasi, tujuan duplikat, link, UNC, ADS, nama perangkat dan isi kosong.
- [ ] **Kode** Pisahkan validasi murni dari pembuatan folder di `exporter.rb::validate_target!/export_gcode`. Normalisasi jalur Windows untuk perbandingan, siapkan semua hasil di volume tujuan, simpan cadangan sementara dan jurnal pemulihan sebelum menerbitkan satu set. Pulihkan file lama ketika langkah berikut gagal. Hitung byte DXF setelah encoding.
- [ ] **Lulus** Setelah injeksi kegagalan, isi semua file lama identik dan file baru parsial tidak tersisa. Jika pemulihan terhalang, tunjukkan lokasi salinan pemulihan. Input yang ditolak tidak membuat folder. Uji percobaan ulang setelah interupsi.

### 05 · Pemindaian SketchUp

- [ ] **Uji** `test_scanner_preserves_local_frame` di `tests/test_sket_cnc.rb`. Papan 18 mm diputar 45°, dicerminkan, berada dalam grup yang sedang diedit, diskalakan, memiliki bidang terbelah diagonal, muka kosong, anak tersembunyi dan lubang Ø10 di dasar Ø11,5.
- [ ] **Kode** Di `model_scanner.rb::collect_candidates/nested_leaf_parts/extract_part` bentuk sumbu bidang lokal, gabungkan transformasi induk dan konteks edit tepat sekali. Pisahkan arah normal dan urutan vertex saat refleksi. Gabungkan bidang koplanar, pertahankan loop dalam, periksa visibilitas dan atribut serat instans/definisi. Tangani transformasi singular dan mesh yang melampaui batas dengan diagnostik.
- [ ] **Lulus** Ketebalan tetap 18 mm pada rotasi murni, hanya skala yang mengubah ukuran. Kedua fitur konsentris dan semua anak yang relevan muncul tepat sekali, bidang miring 20° tidak berubah menjadi kantong datar. Verifikasi lagi di model uji SketchUp.

### 06 · Geometri 2D dan koordinat fitur

- [ ] **Uji** `relief_keeps_design_anchor` dan `offset_rejects_crossings` di `phase1_prep.rs` serta `geom2d.rs`. Pakai L 2/8 mm, bentuk C, jam pasir, angka delapan asimetris, slot miring, sekat 4 mm, sudut lancip, jitter dan lingkaran D. Bandingkan titik desain, termasuk setelah rotasi.
- [ ] **Kode** Terapkan koreksi `-o_min` yang sama setelah relief ke `outline`, `drills[].center`, `through_holes`, `pockets[].points`, `v_carve_contours` dan XY `surface_triangles`. Gunakan tipe nyata di `model.rs`. Perbaiki `clean_polygon/fit_circle/offset_polygon/raster_x_intervals`, gunakan toleransi jarak dan sudut serta indeks spasial untuk sisi non-bertetangga. Periksa arah, kesederhanaan, dinding dan sisa area setiap hasil offset.
- [ ] **Lulus** Kontrol valid bertahan, busur terbuka dan lubang D tidak menjadi lingkaran penuh, fitur terbuka dikenali sebelum relief. Jalur gagal memberi alasan per fitur. Uji poligon padat agar pemeriksaan pasangan sisi tidak tumbuh tanpa batas.

### 07 · Ketebalan, penempatan dan ruang bebas

- [ ] **Uji** `nest_separates_stock_and_tool_sweeps` di `phase1_prep.rs` dan `tests/production_smoke.py`. Uji 12/18 mm, dua ketebalan berdekatan, papan serat terkunci, papan miring bebas serat, radius 3D 12,5 mm pada celah 8 mm dan chamfer lebih lebar dari profil.
- [ ] **Kode** Di `nest_parts/find_best_rect` pilih hanya kelompok stok yang cocok. Gunakan ketebalan yang dinormalisasi sesuai presisi input tanpa pembulatan kasar ke 0,1 mm. Indeks lembar global harus berurutan. `main.rs::generate_cam` menghitung ruang efektif dari semua operasi aktif termasuk offset lateral dan radius. Kembalikan nilai efektif untuk preview dan periksa kembali sapuan aktual.
- [ ] **Lulus** Papan tak muat dilaporkan. Keluaran mengikuti penataan CAM terakhir, dengan pemberitahuan bila berbeda dari nesting awal. Posisi fitur dan arah serat konsisten. Tidak ada kontur keluar batas walau hanya karena pembulatan.

### 08 · Pustaka alat dan usulan 55 pisau

- [ ] **Uji** `test_legacy_tool_numbers_survive_catalog_import` di `tests/test_sket_cnc.rb` dan `tool_capability_rejects_invalid_operations` di `main.rs`. Masukkan 17 preset lama, alat kustom dengan nomor bentrok, pustaka penuh 99, `[null]`, material asing, alat khusus untuk profil, V-bit sudut nol dan endmill untuk ukir V.
- [ ] **Kode** Pisahkan identitas katalog dari nomor T milik model. Gunakan satu data katalog teruji untuk `phase2_cam25d.rs::default_tools` dan `tool_library.rb::fallback_tools`. Impor pilihan secara eksplisit di `merge_missing_defaults/load/validate_tools!` dan `app.js::toolFromForm/saveTools`. Pertahankan data tersimpan, laporkan entri rusak per baris, cegah simpan kosong, sediakan hapus/pulihkan pilihan tanpa merusak referensi.
- [ ] **Aturan alat** Di `model.rs::ToolSpecWire`, `effective_tool/compression_hpl_entry/z_passes` dan validasi CAM periksa kemampuan operasi, sudut tip, arah, diameter, flute, RPM, feed dan batas setelah pengali material. Hindari ketergantungan pada ID bawaan dan pembulatan yang menaikkan batas per lapis. Jika kemampuan belum diketahui, hentikan operasi terkait.
- [ ] **Lulus** Semua 17 nomor lama dan alat kustom bertahan. Bandingkan data Rust/Ruby/JS untuk 55 entri × 5 material, termasuk penolakan yang diharapkan. Periksa `plywood_hpl` pada alat kustom dan operasi dangkal. Katalog pilihan hanya diaktifkan setelah kecocokan geometri, SKU dan batas per alat dikonfirmasi.

**Keputusan katalog** — Tabel, cuplikan Rust dan Ruby memuat 55 pasangan ID/nomor dengan jenis yang sama. Semua 17 ID yang sudah dikenal berpindah nomor dalam usulan, misalnya `endmill_6` T2 → T7. Sebanyak 38 ID adalah tambahan. Empat entri O-flute ditulis sebagai `end_mill` dalam data walaupun narasi mengusulkan `o_flute`. Simpan ciri O-flute secara eksplisit dan migrasikan hanya saat seluruh lapisan mendukungnya. Untuk `dovetail` dan `bowl_tray`, jangan gunakan simulasi endmill generik. Tempatkan merek, kata pencarian dan alternatif custom sebagai metadata referensi. Klaim merek serta kondisi potong fisik belum diverifikasi dalam diagnosis ini.

### 09 · Lubang dan rekomendasi yang bisa dipakai

- [ ] **Uji** `drill_sweep_and_reach` di `phase2_cam25d.rs` dan `tests/production_smoke.py`. Bor Ø120 pada bidang 80 × 80, pusat dekat sudut cekung, lubang pas Ø6 dan sedikit lebih besar, slot 6 mm, lubang besar dan dua alat berdiameter sama dengan flute berbeda.
- [ ] **Kode** Di `generate_25d_for_sheet/build_drill_segments` periksa pusat di dalam part serta jarak minimum ke setiap segmen dan batas terlarang. Pilih alat sesuai operasi yang mencapai seluruh kedalaman. Batasi peck dengan kemampuan efektif, uji pitch dan jalur balik. Gunakan strategi pengosongan penuh bila satu orbit menyisakan inti.
- [ ] **Lulus** Dimensi lubang sesuai, tidak ada inti lepas atau pilar yang tersisa. Ukur ruang dari lintasan yang valid, bukan hanya kotak pembatas. Pada papan 18 mm dengan target 18,3 mm, alat flute 15 mm tidak boleh direkomendasikan. Bila tidak ada pilihan, sebutkan diameter dan jangkauan yang diperlukan. Saran tidak mengganti alat otomatis.

### 10 · Kantong tertutup dan terbuka

- [ ] **Uji** `pocket_clears_target_mask` di `phase2_cam25d.rs` dan `tests/production_smoke.py`. Bandingkan persegi 200 dan 360 mm, bantuan sudut aktif/nonaktif, lengan L sempit, takikan tepi terbuka, kantong bertingkat dan kasus empat lapisan.
- [ ] **Kode** Di `build_pocket_segments` gunakan batas kerja dari ukuran dan stepover, pantau kemajuan luas setiap cincin. Bila offset pecah atau berhenti, isi area tersisa dengan jalur raster terpotong pada area izin atau tolak secara eksplisit. Pisahkan dinding terbuka, pulau, kedalaman sebelumnya dan `PocketFeature.kind`. Buat satu pembersihan dinding per kedalaman.
- [ ] **Lulus** Empat lapisan menghasilkan empat pembersihan. Peta sisa material menguji seluruh area serta sudut, termasuk ring ke-49. Tidak ada pengulangan bolak-balik, putaran mikro atau material terpotong di luar sasaran. Periksa kembali kasus bor besar 09.

### 11 · Jembatan penahan dan masuk potong

- [ ] **Uji** `tabs_survive_all_passes` di `phase2_cam25d.rs`. Rib kursi waffle dengan slot presisi, sudut 90° dan 15°, lintasan pendek, tab bertumpuk, nilai tab nol/negatif, ramp lebih panjang dari sisi awal.
- [ ] **Kode** Di `build_profile_segments` pilih interval tab pada sisi yang menyediakan lebar utuh setelah kompensasi radius. Hindari slot, lekukan dan tabrakan dengan sisi berhadapan. Hormati tinggi tab pada semua lapisan. Hitung ramp menggunakan panjang lintasan kumulatif dan laju vertikal. Hormati tinggi aman yang diminta selama pendekatan.
- [ ] **Lulus** Ukur lebar dan tinggi tab yang benar-benar tersisa. Jika jumlah permintaan mustahil, tampilkan jumlah tercapai dan blokir pelepasan yang meragukan. Uji arah potong, lapisan pertama dan pembersihan akhir. Perlakukan pilihan arah baru sebagai keputusan fitur terpisah.

### 12 · Huruf berpulau dan talang tepi

- [ ] **Uji** `vcarve_keeps_nested_islands` di `phase3_advanced.rs`. O/A/B/8 dengan urutan dan arah kurva terbalik, kontur bersarang tiga tingkat, garis dua titik, serif 0,5 mm, bidang lebar, stok 5 mm, talang terlalu lebar dan konfigurasi nol.
- [ ] **Kode** Di `generate_vcarve_for_sheet` klasifikasikan hubungan kontur sebelum menyamakan winding. Bangun area genap-ganjil, lindungi pulau dari semua lintasan dan tolak kontur ambigu. `generate_chamfer_for_sheet` memeriksa lebar aktual terhadap kerucut, flute dan ketebalan. Nyatakan cakupan tepi luar/dalam. Gunakan batas validasi yang sama dengan 01 dan 08.
- [ ] **Lulus** Pulau utuh, tiap fitur valid memiliki lintasan dan kedalaman sesuai. Bila input ambigu atau geometri tak terjangkau, tampilkan galat spesifik. Verifikasi `v_carve_contours` melalui payload eksplisit dan alur panel. `model_scanner.rb` saat ini mengembalikan daftar kosong, sehingga asal kontur dari SketchUp perlu dipastikan sebelum menyatakan uji native lulus.

### 13 · Relief 3D

- [ ] **Uji** `surface_respects_datum_and_tool_footprint` di `phase4_surface3d.rs`. Dinding pada lebar 1.200 mm, benda 50 × 2.000 mm, bidang −3 mm, satu titik +8 mm, segitiga degeneratif, potongan L, ujung tapered dan kanal sempit yang luput dari roughing.
- [ ] **Kode** Di `generate_3d_surface_passes` ikuti datum scanner `p[thick_axis] - thickness_mm`. Validasi rentang Z dan sistem koordinat masukan lama. Hitung kontak konservatif antara tapak alat dan area sel atau segitiga. Mengganti `floor` menjadi `ceil` saja masih dapat membuang tetangga lewat filter jarak pusat. Terapkan sisa material XY dan Z, batasi area dengan poligon part, tentukan langkah dari ujung efektif serta anggaran jumlah sel.
- [ ] **Lulus** Bandingkan dengan referensi independen yang lebih rapat pada dinding dan lembah. `append_finish_row` menghormati sisa material aktual, langkah vertikal dan laju turun. Arah raster yang tidak didukung harus dinyatakan. Bila akurasi belum tercapai dalam anggaran, hentikan dengan diagnostik. Uji sisi bawah, rotasi dan beberapa lembar. `append_finish_row` sudah membatasi komponen vertikal laju gerak. Untuk S1000-79 ukur sudut, laju aktual dan perpindahan setelah pembulatan secara terpisah sebelum mengubah rumus.

### 14 · Dua sisi, pin registrasi dan DXF

- [ ] **Uji** `flip_and_layers_per_sheet` di `phase3_advanced.rs` dan `phase1_prep.rs`. Uji x/X/y/Y dan sumbu salah, stok 12/18/25 mm, dua lembar, fitur bawah tanpa mode balik, target pasak terhalang, radius DXF nol dan poligon dengan dua titik.
- [ ] **Kode** Di `mirror_sheet_for_bottom/build_registration_pins` cerminkan tepat sekali dengan winding yang benar. Simpan pin per lembar, periksa bentang, margin, kecocokan alat dan ketercapaian. Pertahankan makna minimum total `pin_depth_mm` sesuai label UI lama. Jika perlu kedalaman tambahan gunakan bidang terpisah, cegah konflik antarbidang. Satukan allowance dengan 16.
- [ ] **Lulus** Tanda registrasi sejajar setelah balik, fitur tembus dikerjakan sekali, fitur bawah tak bisa hilang diam-diam. `build_dxf/fmt_num/write_circle/write_lwpolyline` menulis layer lembar/sisi yang jelas, koordinat cocok, tanpa entitas degeneratif atau nol bertanda. Buka kembali DXF di pembaca independen untuk menilai struktur AC1015.

### 15 · Urutan, program dan ringkasan

- [ ] **Uji** `emitted_motion_matches_plan` di `post_processor.rs` dan `tests/production_smoke.py::check_gcode`. Gunakan job gabungan relief, ukir, drill, kantong dan profil. Cek tiga dialek, dua lembar dua sisi, satu alat dengan RPM berubah, restart di tengah dan transisi baris 99.999.
- [ ] **Kode** Susun satu urutan di `operation_rank/prepare_toolpaths`. Jadwalkan roughing dan finishing sebelum detail yang bisa terhapus. Pertahankan dependensi dan pelepasan profil luar terakhir. Kelompokkan alat hanya dalam operasi independen. `generate_gcode_outputs/render_side` menggunakan urutan yang sama. Hitung waktu dan panjang per file dari gerak aktual termasuk penghubung, tulis total global terpisah.
- [ ] **Lulus** Bandingkan jalur simulasi dengan gerak hasil parsing file. Periksa batas line, komentar aman, nama pendek unik, spindle, tinggi, perubahan alat, status modal dan akhir program. Hilangkan gerak nol yang terbukti redundan. Tes restart dari keadaan kosong hanya untuk mode yang didukung. Jika belum tervalidasi, labeli penanda sebatas navigasi. Uji unit dwell dan offset per profil pengendali. Hindari asumsi posisi parkir mesin. Ukur jumlah ganti alat pada 200 part tanpa mengorbankan urutan.

### 16 · Kesetaraan simulasi Rust dan JavaScript

- [ ] **Uji** `simulation_matches_both_sides` di `sim_engine.rs` dan `tests/panel_smoke.py`. Sertakan lintasan cepat yang melintasi tab tipis, ujung lebih kecil dari sel, tepi pahat lebar, leher alat, kantong bertingkat, lembar kosong, pin dan overcut. Uji dua kantong berimpit 12 + 10 mm pada stok 18 mm.
- [ ] **Kode** Selaraskan `simulate_sheet/footprint_radius/tool_z_offset` dengan `sim_kernel.js::normalizeTool/detectCollision/stamp`. Evaluasi sapuan sepanjang segmen, shank dan batas lembar. Satukan kedalaman dua sisi dalam koordinat stok. Bedakan fitur tembus yang disengaja. Gunakan anggaran langkah dan memori yang menolak kasus ekstrem secara terukur.
- [ ] **Lulus** Bandingkan jenis, sisi, segmen, lokasi dan sumber tabrakan per lembar. Verifikasi sisa material dan volume dengan pembanding terpisah. Batas tampilan tidak menghilangkan blokir backend. Kedalaman berlebih dan toleransi pasak mengikuti batas pekerjaan yang eksplisit.

### 17 · Tab 5 dan interaksi panel

- [ ] **Uji** `exercise_sim_integration` di `tests/panel_smoke.py`. Selesaikan playback pada 5×, ulangi, mundur di 0%, maju satu langkah, lompat ke tabrakan backend pada lembar lain, pindah tab dan kembali saat panel tersembunyi. Uji 120.000 segmen dan data kosong.
- [ ] **Kode** `app.js::updateSimHud` mengambil `hud.playing` dari `sim_player.js`. Hapus pembalikan status lokal yang bersaing. Perbaiki `stepPrev/stepNext/jumpToNextCollision`. `sim_kernel.js::seekToSegment` melanjutkan dari posisi valid saat maju, memulihkan titik simpan saat mundur, dan menghapus bekas pahatan saat kembali ke nol. Hentikan animasi tersembunyi, pertahankan kecepatan, pilihan, kamera dan fokus.
- [ ] **Lulus** Label di akhir “Putar”, klik selanjutnya benar-benar memutar. Panel tetap bisa dipulihkan setelah pan, pause atau ganti tab. Bandingkan waktu langkah dan sel hasil dengan pemutaran ulang penuh. Di `renderCamResult`, Ruby dan MCP, tampilkan satu alasan utama per fitur, tanpa tanda baca ganda, dengan jumlah sisanya dan detail. Uji dua rangka laminasi dan `skpAE6E` serta navigasi keyboard, kontras, ARIA dan overflow pada kedua ukuran dialog.

### 18 · Penampil 3D, alternatif 2D dan viewport

- [ ] **Uji** `check_sket_cnc_simulation` di `tests/panel_smoke.py`. Pakai komponen asimetris terotasi, lubang bawah, tampilan seluruh lembar, dua sheet dua sisi, shader gagal, layer jalur dinonaktifkan dan lebih dari 6.000 segmen.
- [ ] **Kode** `sim_renderer_webgl.js::drawArrays/drawIndexed/drawLines` mengatur atribut sesuai program aktif dan memakai ulang buffer. `collectSegments` menyampling merata sampai segmen akhir. Samakan origin, Y dan Z sisi bawah dengan Canvas, gambar dinding, normal, pencahayaan dan penanda tabrakan independen. Di `tool_preview.js` betulkan profil V, cincin tapered, label arah, framing dan pembersihan listener.
- [ ] **Lulus** Cek `gl.getError()` dan piksel nyata untuk garis, grid, tanda bahaya dan sisi bawah. Kamera bawah melihat pahatan, mode fallback dilabeli tepat. `viewport_preview.rb::show/clear` memisahkan sisi dengan lebar lembar aktual, menolak koordinat non-finite, menyatakan penyederhanaan preview dan memulihkan layer dalam satu Undo.

### 19 · Distribusi Windows

- [ ] **Uji** `tests/test_packaging.py` mencakup nama anggota bermasalah, jalur absolut/relatif, separator campur, bentrok kapitalisasi, aset huruf besar, folder bin bertingkat, staging tersisa, PE DLL/non-executable/tanpa section, path berspasi dan kegagalan instalasi parsial.
- [ ] **Kode** Di `scripts/package_plugin.py` dan `scripts/build_rbz.py` validasi daftar anggota bersama sebelum staging atau penulisan. Pastikan setiap target tetap di root yang diizinkan. Periksa header PE lengkap, digest, flags Cargo dan pemetaan path crate, Cargo dan Rustup. Pertahankan rollback installer dan profil release di `native/backend/Cargo.toml`.
- [ ] **Lulus** Dua build bersih menghasilkan hash sama di lingkungan identik. Uji direktori build kedua dan laporkan pengaruh linker secara terpisah. Verifikasi CRC, manifest, file terpasang dan pemulihan versi lama. Tambahkan pemeriksaan keberadaan `scripts/package_plugin.py` serta `src/sket_cnc/main.rb` ke `.bima/audit.json` plugin saat mengubah kebijakan paket.

### 20 · Integrasi dan persetujuan rilis

- [ ] **Regresi** Jalankan T1–T10 serta sepuluh kasus kritis pada worker release yang diambil dari paket kandidat. Bandingkan program, DXF, tabrakan, jumlah operasi dan nama file. Hasil ditolak tidak boleh kehilangan alasan ketika daftar peringatan dipotong. Rekam RAM, waktu, jumlah segmen, ukuran respons dan hash untuk dua pengulangan input yang sama.
- [ ] **Korpus** Jalankan ulang J1 kabinet HPL, J2 kursi dua sisi, J3 akrilik, J4 rak MDF dan J5 jig bertingkat. Tambahkan enam kasus laporan 1.000 putaran berupa kitchen set, bodi gitar, bingkai Jepara, kursi waffle, 200 part dan Mach3 >100 ribu baris. Tandai setiap rekonstruksi sintetis. Versi persis menunggu input asli.
- [ ] **Bengkel** Regenerasi proyek TA dari model dan setelan yang cocok dengan `produk-TAa.nc`. Periksa hasil dengan simulator independen, inspeksi pola dan alignment dua sisi di SketchUp, lalu catat uji tanpa pemotongan oleh operator pada setiap profil pengendali yang akan dirilis. Semua temuan yang dapat merusak benda kerja atau mengekspor hasil salah wajib selesai atau operasinya diblokir dengan alasan yang jelas.
- [ ] **Keputusan** Koordinator memeriksa bukti per ID, commit dan hash kandidat yang diuji. Laporan final mencantumkan kasus gagal, belum dijalankan dan selisih yang diterima beserta alasannya. Perbarui `plugins/sket-cnc/docs/VERIFICATION.md` dan `plugins/sket-cnc/README.md` termasuk kelima material serta batas dukungan. Sampai bukti terpenuhi, gunakan status paket uji.

## Peta ID

Satu baris menunjukkan penanggung jawab utama tiap ID. Temuan majemuk tetap memerlukan uji lintas paket. Contohnya `S200-11` mencakup bor 09 dan raster 10, `S500-47` mencakup relief 06 dan DXF 14, serta `S500-57` mencakup tab 11, DXF 14 dan ringkasan 15. Pemilik utama menutup ID sesudah semua bagian terverifikasi.

| Paket | Temuan pada 5379c5c | Regresi dari 51ad2b7 |
| --- | --- | --- |
| 01 · Validasi input dan batas komputasi | S200-14, S200-20, S500-33, S500-36, S500-50, S500-51 | V5-06, BG20-10, BG20-13, PR30-17, PR30-26 |
| 02 · Hasil aktif dan hak ekspor | S200-17, S500-44, S500-55, S1000-109 | V5-08 |
| 03 · Siklus job, respons, pembatalan | S200-18, S500-45, S500-56, S1000-110, S1000-113 | PR30-21, PR30-22 |
| 04 · Ekspor sebagai satu set | S1000-104, S1000-111, S1000-112 | BG20-21, PR30-20 |
| 05 · Pemindaian bidang dan sumbu lokal | S200-16, S500-46, S1000-106, S1000-107, S1000-108, S1000-115 | V5-05, N10-08, N10-13, PR30-19 |
| 06 · Kontur, relief, dan titik acuan | S200-01, S200-02, S200-15, S500-47, S1000-65, S1000-67 | N10-11, BG20-01, BG20-11, BG20-18, PR30-01, PR30-02, PR30-11, PR30-18 |
| 07 · Nesting, ketebalan, dan jarak antarpart | S200-03, S500-28, S500-35, S1000-69 | V5-04 |
| 08 · Alat, material, dan migrasi katalog | S200-05, S200-24, S500-31, S500-34, S500-38, S500-39, S500-52, S1000-59, S1000-62, S1000-64, S1000-105, S1000-114 | BG20-05, BG20-24, PR30-03, PR30-13 |
| 09 · Pengeboran dan rekomendasi pisau | S200-06, S200-07, S1000-61, S1000-63, S1000-70 | BG20-09, BG20-12, BG20-19, PR30-12 |
| 10 · Kantong dan sisa material | S200-11, S200-12, S500-27, S500-32, S1000-66, S1000-68, S1000-71 | V5-02, N10-12, PR30-27 |
| 11 · Tab penahan dan masuk potong | S200-21, S500-49, S1000-72, S1000-73, S1000-74, S1000-75, S1000-121 | V5-09, N10-02, BG20-02, BG20-15, PR30-04 |
| 12 · Ukir V dan chamfer | S200-22, S1000-76, S1000-78, S1000-81, S1000-82 | N10-03, N10-04 |
| 13 · Relief 3D dan resolusi | S200-04, S500-29, S500-43, S500-54, S1000-60, S1000-79, S1000-80 | N10-06, N10-07, BG20-06, BG20-07, PR30-08, PR30-14 |
| 14 · Dua sisi, pasak, dan DXF | S200-13, S500-37, S500-48, S500-57 | N10-05, BG20-08, BG20-17, BG20-20, PR30-07, PR30-25 |
| 15 · Urutan operasi dan keluaran mesin | S200-10, S500-53, S500-58, S1000-77, S1000-83, S1000-84, S1000-85, S1000-86 | N10-01, BG20-03, BG20-04, BG20-16, BG20-22, PR30-05, PR30-06, PR30-10 |
| 16 · Simulasi dan deteksi tabrakan | S200-09, S500-30, S500-40, S500-41, S500-42, S1000-87, S1000-88, S1000-89, S1000-91 | V5-03, BG20-14, PR30-09, PR30-15 |
| 17 · Tab 5 dan kontrol simulasi | S200-08, S200-23, S200-26, S1000-90, S1000-98, S1000-99, S1000-100, S1000-102 | V5-10, N10-09, N10-15, PR30-16 |
| 18 · WebGL, Canvas, dan pratinjau | S1000-92, S1000-93, S1000-94, S1000-95, S1000-96, S1000-97, S1000-101, S1000-103 | V5-01, V5-07, N10-10 |
| 19 · Paket Windows dan instalasi | S200-19, S200-25, S1000-116, S1000-117, S1000-118, S1000-119, S1000-120 | N10-14, PR30-23, PR30-24 |
| 20 · Regresi terpadu dan keputusan rilis | Semua paket | BG20-23, BG20-25, PR30-28 |

**Duplikasi yang sudah dipetakan** — S200-08 dan S1000-98 berbagi kasus Jeda. S500-32 dan S1000-71 membahas batas 48 cincin. S200-11 bersinggungan dengan S1000-66 dan S1000-70. S200-19 dan S1000-116 membahas remap Cargo. Gunakan satu perbaikan per akar masalah dan pertahankan setiap variasi input.

**Warisan audit 5 putaran** — Laporan mencatat AUD-01/02/03/04/07 pernah ditutup, AUD-06 mengalami regresi dan AUD-05/08/09/10 masih parsial. Cakup ulang di 01–04, 06–11 dan 17–19. Sertakan backlog tanpa ID berupa CSP, keyboard, target sentuh, kontras, observer, pelepasan buffer dan listener, timeout, Undo, serta perilaku model kosong. Gunakan [catatan audit terdahulu](../../../plugins/sket-cnc/docs/AUDIT-HANDOFF-2026-12-11.md) untuk riwayat sebelum `51ad2b7`.

## Sumber

Sembilan sumber unik berikut dicocokkan dengan lampiran menggunakan SHA-256. Kolom hash menampilkan 12 karakter pertama.

| Putaran | Sumber dan awalan SHA-256 | Pemakaian |
| --- | --- | --- |
| 5 | `laporan_audit_5_putaran_sket_cnc_51ad2b7.md` · `92ffcc097648` | 10 ID V5 dan backlog tanpa ID |
| 10 | `laporan_audit_10_putaran_sket_cnc_51ad2b7.md` · `033a187f0cce` dan `audit-record-sket-cnc-51ad2b7-10round.json` · `f8295b352312` | 15 ID N10 |
| 20 | `laporan-audit-20-putaran-backend-gcode-51ad2b7.md` · `e7ba6acf90fb` dan `audit-record-sket-cnc-51ad2b7-20round-backend-gcode.json` · `3c480a51ed75` | 25 ID BG20 |
| 30 | `laporan_audit_30_putaran_produksi_sket_cnc_51ad2b7.md` · `7e506a48b1ff` | 28 ID PR30 dan T1–T10 |
| 200 | `laporan_lengkap_audit_code_fixes_dan_json_sket_cnc_5379c5c.md` · `90adbc76b49e` | 26 ID S200 |
| 500 | `laporan_lengkap_500_putaran_audit_code_fixes_dan_json_sket_cnc_5379c5c.md` · `646460a1aaef` | 26 ID lama + 32 ID S500 |
| 1.000 | `laporan_lengkap_1000_putaran_audit_katalog_pisau_code_fixes_dan_json_sket_cnc_5379c5c.md` · `91468a4b35dc` | 58 ID lama + 63 ID S1000, katalog dan enam batch |

**Rekonsiliasi** — 78 ID historis mengikuti perubahan di [riwayat perbaikan](../../../plugins/sket-cnc/docs/VERIFICATION.md). Ketiga rekaman terakhir mempertahankan ID dan prioritas antargelombang. Ada 121 ID pada `5379c5c` dengan 10 P0, 56 P1, 42 P2 dan 13 P3. Peta mencatat 199 ID lintas dua versi. Beberapa menggambarkan gejala yang sama, dan beberapa usulan seperti pilihan arah potong memerlukan keputusan fitur.

## Verifikasi

**Bukti lokal diagnosis** — Dalam `plugins/sket-cnc/artifacts/audit-1000/`, lihat `debug-integration.json`, `debug-origin.json`, `debug-geometry.json`, `debug-offset-review.json`, `debug-surface.json` dan `debug-panel.json`. Bukti sebelumnya ada di `.worktrees/sket-cnc-51ad2b7-full-fix/plugins/sket-cnc/artifacts/pr30-smoke/`, khususnya `audit-200-intake.json`, `audit-500-intake.json` dan `audit-1000-intake.json`. File hasil uji lokal dikecualikan dari Git. Metrik utama sudah dicatat di dokumen ini.

**Kasus yang perlu dibaca bersama** — Dua kontrol dogbone di `debug-geometry.json` tidak menunjukkan pergeseran. Uji lanjutan di `debug-origin.json` mengisolasi perubahan titik acuan dengan T-bone pada lengan tipis. Untuk S200-02, `debug-offset-review.json` memisahkan perpotongan dalam satu cincin dari perpotongan antarcincin. Untuk S500-48, [label di panel](../../../plugins/sket-cnc/src/sket_cnc/ui/index.html) menyebut kedalaman minimum. Uji model tersimpan sebelum mengubah arti kolom ini.

**Perintah untuk pelaksanaan** — Jalankan dari root repo, simpan hasil per commit di folder artefak baru. Hentikan ketika ada kegagalan dan cocokkan hasil aktual dengan syarat lulus paket. Nama paket atau sukses kompilasi saja tidak membuktikan isi program.

```powershell
$cnc = 'plugins/sket-cnc'
cargo test --locked --manifest-path "$cnc/native/backend/Cargo.toml"
cargo test --release --locked --manifest-path "$cnc/native/backend/Cargo.toml"
ruby "$cnc/tests/test_sket_cnc.rb" --verbose
python "$cnc/tests/test_packaging.py"
uv run --with playwright python "$cnc/tests/panel_smoke.py"
python "$cnc/scripts/build_rbz.py"
```

Untuk menguji Ruby dengan worker pada salinan instalasi, buat direktori terisolasi. Gunakan worker di bawah `src` hasil instalasi dan bandingkan byte dengan isi RBZ. `test_sket_cnc.rb` mencari folder `../src` relatif ke berkas uji.

```powershell
$trial = Join-Path "$cnc/artifacts" ("audit-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path "$trial/src","$trial/tests" | Out-Null
python "$cnc/scripts/install_local.py" --target "$trial/src"
Copy-Item -LiteralPath "$cnc/tests/test_sket_cnc.rb" -Destination "$trial/tests"
ruby "$trial/tests/test_sket_cnc.rb" --verbose
$worker = "$trial/src/sket_cnc/bin/x86_64-pc-windows-msvc/sket_cnc-backend.exe"
python "$cnc/tests/production_smoke.py" --backend $worker --output "$trial/smoke"
python scripts/dev_check.py --offline
```

**Bukti yang diharapkan** — Unit dan integrasi tanpa kegagalan. Catat setiap skip dan ulangi uji worker terpasang sampai kedua jalur nyata lulus. Panel harus menunjukkan `SKET_CNC_PANEL_SMOKE_OK` serta bukti 1040 × 720 dan 420 × 520. Pipeline utuh perlu `DEV_CHECK_PIPELINE_OK` dan `ECOSYSTEM_INSTALL_VERIFIED_OK`. Gunakan [workflow bersama B.I.M.A-DEV-INFRA](../../../.github/workflows/bima-shared-audit.yml) dengan kebijakan repo. Simpan hasil pemeriksaan dan hash. Pisahkan pemeriksaan repositori, uji worker Windows, Chromium tiruan, SketchUp Desktop dan mesin fisik dalam laporan hasil.
