# Perbaikan Performa Seleksi Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turunkan biaya satu refresh seleksi palette dari 4 traversal penuh menjadi 1 (maksimal 2 saat signature berubah), hilangkan grouping O(n²), dan hentikan penumpukan timer refresh Cadops.

**Architecture:** Satu snapshot seleksi dibangun sekali lalu dipakai ulang untuk signature, status, dan payload UI. RoleMapper tetap berAPI sama, tetapi pencarian pasangan kembar memakai bucket indeks sebagai kandidat sebelum perbandingan toleransi. Cadops memakai pola debounce BOM: satu handle timer yang dihentikan sebelum dijadwalkan ulang.

**Tech Stack:** Ruby 2.7 (SketchUp 2021+), Minitest, `UI::HtmlDialog`, SketchUp `SelectionObserver`, tanpa dependensi baru.

**Spec:** `docs/AUDIT-2026-12-07-selection-performance.md`

## Global Constraints

- Semua akses SketchUp Ruby API berjalan di main thread.
- Mutasi dari UI dibungkus satu transaksi Undo; alat MCP memakai `manage_operation: false`.
- Ruby 2.7+, UTF-8 tanpa BOM, akhiran baris LF, setiap berkas < 1 MiB.
- Tidak menambah dependensi, biner, atau perubahan format payload yang dipakai panel.
- Perubahan perilaku harus dibuktikan dengan tes Minitest yang dijalankan di luar SketchUp, lalu uji Chromium/desktop bila tersedia.

## Review Focus

- `family_overrides` harus tetap di-reset saat signature ids berubah, dan role hasil override harus muncul di payload yang dikirim.
- Target terkunci tetap tersaring dari `paintable_targets`; `skipped_hardware_count` tetap dihitung seperti sebelumnya.
- Urutan `family_1..family_N` harus stabil agar override pengguna tidak bergeser setelah grouping diindeks.
- `status(model)` dari alat Hub `get_selection` harus tetap mengembalikan string status yang sama.
- Timer Cadops harus berhenti saat panel ditutup dan tidak boleh dua timer aktif setelah 20 event cepat.

---

### Task 1: Snapshot seleksi tunggal pada palette

**Files:**
- Modify: `plugins/palette/src/palette_craft_su/core/selection_context.rb:116-163`
- Modify: `plugins/palette/src/palette_craft_su/ui/dialog_controller.rb:156-169`
- Test: `plugins/palette/tests/test_selection_snapshot.rb` (baru)

**Interfaces:**
- Consumes: `SelectionContext.resolve_targets(model, mapping_options = {}, skipped_counter: nil)` (existing), `Target#to_h`.
- Produces:
  - `SelectionContext.build_snapshot(model, mapping_options = {}) -> Hash` dengan kunci `'status'`, `'count'`, `'paintable_count'`, `'target_count'`, `'skipped_hardware_count'`, `'summary'`, `'role_preview'`, `'families'`, `'target'`, `'targets'`, dan `:target_objects` (array `Target`, dipakai internal saja).
  - `SelectionContext.describe(model, _legacy_instance = nil, mapping_options: {}, snapshot: nil) -> Hash` — bila `snapshot` diberikan, tidak boleh memanggil `resolve_targets`.
  - `SelectionContext.paintable_targets(model, mapping_options = {}, snapshot: nil) -> Array<Target>`.
  - `DialogController#publish_selection` memanggil `build_snapshot` paling banyak dua kali per refresh (dua hanya saat signature berubah karena reset `family_overrides`).

- [ ] **Step 1: Tulis tes yang gagal** di `plugins/palette/tests/test_selection_snapshot.rb`: dengan satu grup terpilih, hitung pemanggilan `resolve_targets` lewat `Module#prepend` penghitung; panggil `describe(model)` dan `publish_selection` lewat callback `panel_ready`; asserted `describe` ≤ 1 resolve dan `publish_selection` ≤ 2 resolve.
- [ ] **Step 2: Jalankan** `ruby tests/test_selection_snapshot.rb` dari `plugins/palette`. Expected: FAIL karena `build_snapshot` belum ada / jumlah resolve masih 3–4.
- [ ] **Step 3: Implementasi** `build_snapshot` dengan satu `resolve_targets`; ubah `status`, `describe`, dan `paintable_targets` agar menerima `snapshot:`; ubah `publish_selection` memakai snapshot yang sama untuk raw ids dan `describe`. Pertahankan reset `family_overrides` bila signature berubah, lalu bangun ulang snapshot sekali.
- [ ] **Step 4: Jalankan** `ruby tests/foundation_test.rb` dan `ruby tests/test_selection_snapshot.rb`. Expected: PASS, termasuk tes lama untuk status, hierarchy, lock, dan hardware.
- [ ] **Step 5: Commit** `git add plugins/palette/src/palette_craft_su/core/selection_context.rb plugins/palette/src/palette_craft_su/ui/dialog_controller.rb plugins/palette/tests/test_selection_snapshot.rb && git commit -m "perf(palette): build one selection snapshot per refresh"`

### Task 2: Grouping RoleMapper berindeks

**Files:**
- Modify: `plugins/palette/src/palette_craft_su/core/role_mapper.rb:174-212`
- Test: `plugins/palette/tests/test_role_mapper_perf.rb` (baru)

**Interfaces:**
- Consumes: `same_family?(a, b)`, `same_definition_twins?`, `geometric_twins?`, `name_twins?`, `normalized_base_name`, `sorted_dims` (existing).
- Produces: `RoleMapper.group_similar_targets(items) -> Array<Array<Integer>>` dengan kontrak yang sama (indeks stabil, urutan family sesuai kemunculan pertama). Hitungan perbandingan `$LAST_GROUPING_COMPARISONS` hanya untuk tes, tidak dipakai produksi.

- [ ] **Step 1: Tulis tes** di `plugins/palette/tests/test_role_mapper_perf.rb`: 400 target sintetis dengan kombinasi `definition_id`, `dims_mm`, dan nama; prepend module penghitung ke `same_family?`; asserted hasil grouping identik dengan implementasi lama untuk fixture 6 target di `foundation_test.rb`, dan jumlah perbandingan < 10% dari `n*(n-1)/2`.
- [ ] **Step 2: Jalankan** `ruby tests/test_role_mapper_perf.rb`. Expected: FAIL (perbandingan masih ~79.800).
- [ ] **Step 3: Implementasi** kandidat pasangan dari tiga bucket: `definition_id` non-kosong, `normalized_base_name` non-kosong, dan kunci `sorted_dims` dibulatkan ke 2 mm beserta bucket tetangga ±1; jalankan `same_family?` hanya untuk kandidat unik. Simpan `$LAST_GROUPING_COMPARISONS`, lalu kumpulkan hasil dengan `find_root` dan urutan indeks pertama yang sama seperti sebelum ini.
- [ ] **Step 4: Jalankan** `ruby tests/foundation_test.rb` dan `ruby tests/test_role_mapper_perf.rb`. Expected: PASS; role `primary/secondary/backing/edging` pada fixture lama tidak berubah.
- [ ] **Step 5: Commit** `git add plugins/palette/src/palette_craft_su/core/role_mapper.rb plugins/palette/tests/test_role_mapper_perf.rb && git commit -m "perf(palette): index twin grouping candidates"`

### Task 3: Debounce refresh Cadops

**Files:**
- Modify: `plugins/cadops/src/cadops_studio/ui/dialog_controller.rb:789-801,816-849`
- Test: `plugins/cadops/tests/test_refresh_debounce.rb` (baru)

**Interfaces:**
- Consumes: pola `@selection_timer` di `plugins/bom/src/bima_furniture_bom/main.rb:110-119,234-240`.
- Produces: `schedule_refresh` menyimpan handle di `@refresh_timer`, menghentikan timer lama sebelum menjadwalkan ulang; `set_on_closed` menghentikan timer.

- [ ] **Step 1: Tulis tes** memakai stub `UI.start_timer`/`UI.stop_timer` yang sudah ada di `plugins/cadops/tests/support/sketchup_stub.rb`: picu 20 event SelectionObserver berturut-turut; asserted jumlah timer aktif ≤ 1 dan `push_state` dipanggil sekali setelah timer dijalankan.
- [ ] **Step 2: Jalankan** `ruby tests/test_refresh_debounce.rb` dari `plugins/cadops`. Expected: FAIL (20 timer aktif).
- [ ] **Step 3: Implementasi** handle timer + `UI.stop_timer` sebelum `start_timer`, dan hentikan di `set_on_closed`. Jangan mengubah delay 0,05 s.
- [ ] **Step 4: Jalankan** `ruby tests/test_core.rb`, `ruby tests/test_extension.rb`, dan `ruby tests/test_refresh_debounce.rb`. Expected: PASS.
- [ ] **Step 5: Commit** `git add plugins/cadops/src/cadops_studio/ui/dialog_controller.rb plugins/cadops/tests/test_refresh_debounce.rb && git commit -m "perf(cadops): debounce panel refresh timer"`

### Task 4: Verifikasi terpadu dan publikasi

**Files:**
- Modify: `plugins/palette/docs/VERIFICATION.md`, `plugins/cadops/docs/VERIFICATION.md`

**Interfaces:**
- Consumes: tiga commit dari Task 1–3.

- [ ] **Step 1: Jalankan** dari root: `python scripts/dev_check.py --offline`.
- [ ] **Step 2: Jalankan** dari `plugins/palette`: `ruby tests/foundation_test.rb`, `python -m unittest discover -s tests -v`, `node --check src/palette_craft_su/ui/web/app.js`, `python scripts/build_rbz.py`.
- [ ] **Step 3: Jalankan** dari `plugins/cadops`: `ruby tests/test_core.rb`, `ruby tests/test_extension.rb`, `node --check src/cadops_studio/ui/web/app.js`, `python scripts/build_rbz.py`.
- [ ] **Step 4: Perbarui** kedua `docs/VERIFICATION.md` dengan hasil aktual; tandakan uji Desktop/Chromium terpisah dari uji stub bila tidak dijalankan.
- [ ] **Step 5: Commit dan push** ke `origin main` setelah `git fetch` dan konfirmasi `main` tidak tertinggal.
