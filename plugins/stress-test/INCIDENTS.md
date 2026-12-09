# Catatan Insiden StressTest Studio

Dokumen ini mencatat insiden khusus `StressTest Studio` agar akar penyebabnya terlacak dan tidak terulang.

---

## INC-0001 - Notifikasi galat impor menempel permanen dan menabrak skala warna

Status: Resolved  
First observed: 2026-12-06  
Resolved in version: `0.5.0`  
Affected version/commit: `0.4.0`  
Environment: SketchUp Desktop 27.0.277 (Windows 11, UI::HtmlDialog Edge WebView2)  

### Symptom

Pita galat merah (`#viewport-error-banner`) bertuliskan *"Pilih tepat satu Grup atau Komponen solid tertutup di SketchUp terlebih dahulu sebelum klik Impor."* tetap tampil permanen di bagian bawah layar 3D dan menumpuki kotak skala warna (`#viewport-legend-card`), walaupun pengguna sudah memilih komponen, menandai tumpuan dan beban, serta selesai menjalankan analisis hingga kontur lendutan muncul.

### Reproduction

1. Buka **StressTest Studio** saat tidak ada komponen terpilih di SketchUp (atau salah memilih).
2. Klik tombol **Impor dari SketchUp** sehingga muncul pesan galat merah di layar 3D.
3. Pilih komponen di SketchUp, tandai tumpuan/beban atau klik **Jalankan Analisis** sampai hasil kontur 3D tampil.
4. Pita pesan galat merah di bagian bawah tetap menempel dan menindih kotak skala warna di kiri bawah.

### Evidence

- Tangkapan layar langsung dari SketchUp 2027 menampilkan `KRITIS · SF 0.54x`, `65.25 MPa`, `223.54 mm`, dan pita `#viewport-error-banner` menindih kotak skala `Lendutan Total (mm)` di pojok kiri bawah.

### Root cause

1. Di `src/luciansvon_stress_test/panel_dialog.rb`, `state[:studio_error]` diisi saat `import_selected_from_sketchup(quiet: false)` gagal, namun tidak pernah dibersihkan oleh aksi lanjutan (`handle_run_analysis`, `handle_select_studio_region`, `clear_picks`, `set_material`, ataupun saat pilihan SketchUp berubah menjadi valid).
2. Di `src/luciansvon_stress_test/ui/panel.html` dan `ui/studio.js`, elemen `#viewport-error-banner` belum memiliki tombol tutup (`×`) maupun pembersihan otomatis (*auto-dismiss* / dibersihkan saat aksi berikutnya dimulai).
3. Di `src/luciansvon_stress_test/ui/studio.css`, posisi `.viewport-error-banner` dipasang pada `bottom: 52px` sehingga bertabrakan dengan `.viewport-legend-card` (`bottom: 12px` dengan tinggi sekitar `62px`).

### Planned Fix

1. Kosongkan `state[:studio_error] = nil` otomatis di `panel_dialog.rb` setiap kali aksi baru dijalankan (`handle_run_analysis`, `handle_select_studio_region`, `clear_picks`, `handle_import_stl`, atau saat `selection_data[:ok]` valid pada `refresh`).
2. Tambahkan tombol tutup (`×`) serta pembersihan otomatis pada pesan sementara di `#viewport-error-banner`.
3. Pindahkan posisi `#viewport-error-banner` ke area atas tengah layar 3D (di bawah bilah kamera, sejajar slot `#viewport-pick-banner`) agar tidak pernah menabrak kotak skala warna di kiri bawah.

### Recurrence risk

Sedang — setiap pesan status di atas kanvas `WebGL2` wajib memiliki batas hidup (*state clearing* + tombol tutup) dan posisi yang tidak tumpang tindih dengan kotak skala warna atau tombol kamera.

### Verification & Resolution (`0.5.0`)

- `panel_dialog.rb`: pesan `state[:studio_error]` otomatis dibersihkan lewat `clear_studio_error!` pada aksi impor valid, pemilihan bidang/sisi/bagian 3D, penyesuaian bahan/sambungan/beban, `clear_picks`, `clear_overlay`, `handle_run_analysis`, `refresh` saat pilihan valid, serta callback `dismiss_studio_error`.
- `ui/panel.html`, `ui/studio.css`, `ui/studio.js`: `#viewport-error-banner` dilengkapi tombol tutup `#btn-dismiss-error` (`×`) serta dipindahkan ke bagian atas tengah layar 3D (`top: 56px; z-index: 6`) sehingga tidak menindih `#viewport-legend-card` di pojok kiri bawah.
- Terbukti lolos lewat uji unit Ruby (`test_inc0001_studio_error_clears_on_dismiss_and_valid_actions`), uji Playwright `tests/panel_smoke.py` (`STRESSTEST_PANEL_SMOKE_OK`), serta pemasangan & *live reload* `0.5.0` di SketchUp Desktop 27.0.277 (`15` berkas dimuat ulang, `8/8` pemeriksaan lulus).

### Global promotion check

- [ ] Same root cause seen in another project
- [ ] Root cause belongs to shared infrastructure
- [ ] Shared prevention/change required

---

## INC-0002 - Anotasi pin merah menutupi visualisasi kegagalan sambungan

Status: Resolved  
First observed: 2026-12-09  
Environment: SketchUp Desktop 27.0.277 (Windows 11, UI::HtmlDialog Edge WebView2), StressTest `0.6.0`

### Symptom

Saat analisis assembly menghasilkan `mode: "joint_separation"`, layar 3D menampilkan outline kotak merah dan pin bintang merah di sepanjang sambungan, disertai pil "Ilustrasi sambungan lepas" di atas model. Anotasi ini menutupi geometri dan bentuk kegagalan, sehingga pengguna lebih mudah salah membaca bagian mana yang benar-benar lepas.

### Root cause

`ui/viewport3d.js` menggambar `failedJointMarkers` (outline + pin) tanpa memeriksa apakah animasi pemisahan sudah berjalan. `studio.js:379-394` (`syncCrackHud`) juga menampilkan pil teks hanya dari `isCrackVisible()`, yang bernilai benar karena marker aktif. Data `joint_failures[]` dari Rust sudah memuat `detached_part_index` dan `is_fully_detached`, sehingga animasi dapat dibuat langsung tanpa anotasi tambahan.

### Fix

- `ui/viewport3d.js`: saat `fractureSplit.active && fractureSplit.style === "joint_separation"`, pin dan outline tidak digambar, `isCrackVisible()` tidak menganggap marker sebagai retak, dan shader memberi kode sisi `2` untuk lepas penuh serta `1` untuk lepas sebagian (setengah jarak).
- `ui/studio.js`: pil teks disembunyikan selama animasi berjalan; teks cadangan di banner hasil tidak lagi menyebut pin merah.
- Pin dan pil tetap tampil sebagai cadangan bila `vertex_part_indices` tidak ada sehingga animasi tidak dapat dibuat. Label "Ilustrasi sambungan lepas" tetap tercatat di laporan dan video ekspor.

### Verification

- `node --check` pada `studio.js` dan `viewport3d.js`: lulus.
- `ruby tests/test_stress_core.rb`: 34 runs, 498 assertions, 0 failures.
- Alur Playwright yang tersentuh: CAD/material/load, overload fracture, V-fold, stale invalidation, dan joint separation lulus. Satu alur ekspor video gagal dengan `0 byte` juga pada kode sebelum perubahan ini, sehingga bukan regresi INC-0002.
- `cargo test --manifest-path native/backend/Cargo.toml`: 15 + 31 test lulus.

### Recurrence risk

Sedang. Setiap penanda kegagalan baru wajib memeriksa status animasi aktif sebelum menggambar overlay di atas model, dan uji Playwright perlu memeriksa `jointIndicatorsVisible: false` saat animasi berjalan.
