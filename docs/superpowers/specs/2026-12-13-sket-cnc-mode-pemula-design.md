# Sket CNC — Mode Pemula (3 Langkah), Multi-Opsi Pisau & Ringkasan Koordinasi Operator PT

**Tanggal:** 2026-12-13  
**Plugin:** `plugins/sket-cnc` (`Plugin-MCP-Sket`)  
**Status:** Disetujui setelah audit logika 3 auditor + uji silang

---

## 1. Masalah & Tujuan
Desainer furnitur di SketchUp sering bukan operator mesin CNC, dan mesin CNC beserta stok pisau fisik berada di PT. Antarmuka 5 halaman saat ini menampilkan terlalu banyak parameter teknis operator sejak awal serta hanya menampilkan satu pilihan pisau utama tanpa daftar cadangan yang terjamin lolos perhitungan CAM.

**Tujuan:**
1. Menyediakan tampilan awal **Mode Pemula 3 Langkah** yang menggunakan bahasa sehari-hari, tanpa mengubah alur 5 halaman lengkap yang tetap utuh pada **Mode Ahli**.
2. Memberikan **2–3 pilihan pisau aman (Utama + Cadangan 1 + Cadangan 2)** yang **memakai aturan kelayakan yang sama persis dengan backend Rust (`phase2_cam25d.rs`)** sehingga opsi yang ditawarkan pasti lulus hitung CAM untuk ketebalan & bahan terpilih.
3. Menyediakan **Ringkasan Koordinasi Operator PT** siap salin yang membedakan tahap koordinasi awal (ringkasan + DXF) dan tahap siap simpan kode mesin (`GRBL`/`Mach3`/`LinuxCNC`), serta tidak pernah kedaluwarsa.

## 2. Arsitektur & Kontrak Antarmuka
- **Mode Tampilan (`state.uiMode` = `'beginner'` | `'expert'`, default `'beginner'`)**:
  - Satu pengendali visibilitas terpusat (`syncUiMode()`) mengatur `.segments`, `#beginner-workspace`, `#beg-step-1/2/3`, dan `#view-parts/tools/ops25d/advanced/output`.
  - `#scan-warning` dan `#scan-skipped-banner` ditempatkan di area utama (`main.workspace`) agar selalu terlihat pada Mode Pemula maupun Mode Ahli.
  - Mode Pemula Langkah 3 menampilkan `#view-output` (Simulasi 3D solid, pratinjau jalur 2D, dan daftar pemeriksaan) secara langsung tanpa duplikasi kanvas WebGL.
- **Alur 3 Langkah:**
  1. **Langkah 1 — Pindai & Cek Papan:** Pindai pilihan/model, ringkasan ketebalan papan, peringatan **nasihat** untuk benda sangat kecil (`sisi terpanjang <= 20 mm`, bukan pembuangan otomatis), helper pemisahan papan sangat tebal (`> 28 mm`) dengan pencatatan akar pilihan `state.originalSelection`, serta tata papan & ekspor DXF koordinasi.
  2. **Langkah 2 — Bahan & Pilihan Pisau Aman:** Pilih bahan (`softwood`, `hardwood`, `mdf`, `plywood_hpl`, `acrylic`), tampilkan setelan dua sisi hanya jika relevan (`hasBottomFeatures || #ds-enabled`), rekomendasikan 2–3 kartu pisau aman (`Utama`, `Cadangan 1`, `Cadangan 2`), tangani impor katalog aman (`clampedToolNumber()`, batas 99 slot, penandaan wajib simpan manual tanpa menulis diam-diam ke model), serta guard coakan sudut (`#relief-dia` tidak berubah diam-diam tanpa centang pengguna).
  3. **Langkah 3 — Simulasi, Pemulihan & Ringkasan Operator PT:** Pemilih pengendali mesin PT (`GRBL`, `Mach3`, `LinuxCNC`), hitung & periksa jalur, terjemahan peringatan teknis ke bahasa awam (`translateSafetyCheck`) sambil menjaga `code` asli dan pesan asli di `<details>`, tombol `#review-safe-all` ketat untuk `review-tabs` saja, tombol simpan DXF / G-code, dan kotak ringkasan PT yang selalu diperbarui (`buildOperatorSummary`).

## 3. Enam Invarian Audit Logika (Wajib Terjaga)
1. **P0 — Jenis Mesin, Titik Nol & Anti-Stale Ringkasan PT:** Ringkasan memuat pengendali mesin PT + ekstensi, instruksi titik nol meja `G54`, `filename_hint` aktual dari `gcode_files` saat siap, dan status *perlu hitung ulang* seketika setiap kali setelan/pisau/mesin berubah.
2. **P0 — Kesetaraan Aturan Backend & Status Katalog:** Filter `checkToolEligibility()` menyaring `cam_supported !== false`, `catalog_only !== true`, kecukupan `flute >= maxThickness + overcut`, aturan `deep_pass`, serta aturan khusus `plywood_hpl` untuk tipe `compression` (`comp_6 >= 6.0`, `comp_8 >= 8.0` setelah pengali `0.8`, lainnya ditolak) — plus label jujur `Pustaka aktif` vs `Kandidat katalog (konfirmasi ke operator PT)`.
3. **P0 — Tombol Saran Aman Ketat & Guard Coakan Sudut:** `#review-safe-all` hanya mencentang `#review-tabs`; pergantian kartu pisau tidak pernah mengubah `#relief-dia` tanpa centang konfirmasi eksplisit `#beg-relief-sync`.
4. **P1 — Pembatalan Hasil Eksplisit, Kunci Sibuk & Satu Sumber Visibilitas:** Klik kartu pisau memanggil `invalidateResults()` meskipun pisau sudah ada di pustaka; seluruh tombol Pemula masuk `BUSY_BUTTONS`; `switchView()` saat Mode Pemula aktif memetakan tab tujuan ke langkah Pemula agar layar tidak runtuh ke Mode Ahli.
5. **P1 — Nomor Pisau Bebas, Batas 99 & Simpan Eksplisit:** Impor kartu katalog memakai `clampedToolNumber()`, menolak bersih bila 99 slot penuh, menghapus properti metadata katalog, dan menandai pustaka belum tersimpan di `#beg-save-tools-bar` tanpa auto-write ke model.
6. **P2 — Terjemahan Tampilan Saja & Peringatan Benda Kecil Konservatif:** `translateSafetyCheck` hanya memformat tampilan; `cam_review.js` tetap mencocokkan `check.code`; `<details>` menyimpan teks teknis operator; batas `<= 20 mm` hanya memberi peringatan cek tanpa salah menghapus papan kecil asli seperti `42 × 17 × 10 mm`.

## 4. Batas Lingkup
- Tidak mengubah kode Rust (`native/backend/`) maupun Ruby (`src/sket_cnc/*.rb`).
- Wajib lulus ketat CSP (`default-src 'self'`, tanpa `style=""` inline, tanpa `onclick`/`innerHTML`), hanya 1 `role="alert"` aktif sekaligus, `UI-STANDARD.md`, dan pengujian Chromium pada `1040×720` serta `420×520`.
- Pengujian fisik pada mesin CNC di PT tidak termasuk dalam perubahan perangkat lunak ini dan wajib diverifikasi bersama operator PT sebelum pemotongan nyata.
