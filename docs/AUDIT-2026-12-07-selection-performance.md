# Audit 2026-12-07 — Seleksi berat & opsi Rust

## Pertanyaan

1. Mengapa `plugin-palleteGen` terasa berat saat memilih objek?
2. Apakah menulis ulang dengan Rust lebih cepat/optimal?
3. Audit `cadops`, `bom`, `ecodraft` dengan cakupan yang sama.

## Metode

Tiga auditor independen (performa algoritma, tiga plugin lain, horizon & opsi Rust) membaca kode tanpa mengubahnya. Moderator memeriksa silang klaim. Tidak ada profiling SketchUp Desktop; semua angka waktu adalah perkiraan.

## Temuan

- **P1 — 4× traversal per refresh.** `selection_watcher.rb:6,40-50` menjadwalkan refresh 150 ms. `dialog_controller.rb:158` memanggil `resolve_targets` untuk signature, lalu `:165` memanggil `describe`. Di `selection_context.rb:129,138-143`, `status` dipanggil dua kali dan masing-masing memanggil `resolve_targets`, ditambah satu panggilan eksplisit di `:141`. Total 4 resolusi penuh per refresh; 8 bila semua target hardware dan fallback `:95-100` jalan.
- **P1 — grouping O(n²).** Tiap resolusi diakhiri `RoleMapper.assign_roles` → `group_similar_targets` (`role_mapper.rb:174-212`), yang membandingkan semua pasangan i<j. `normalized_base_name` (`:258-280`) menjalankan delapan `gsub` per pasangan.
- **P1 — Cadops timer menumpuk.** `plugins/cadops/src/cadops_studio/ui/dialog_controller.rb:791-801` memakai `UI.start_timer(0.05, false)` tanpa handle dan tanpa `UI.stop_timer`; observer `:816-849` memicu `push_state` → `inspect_mesh` penuh per timer. BOM sudah benar (`bom/main.rb:110-119,234-240`).
- **Tidak terbukti — `run_batch` 25 notifikasi.** Klaim auditor bahwa `run_batch` menghasilkan 25× `notify_model_changed` **ditolak**: langkah batch memanggil metode write langsung (`commands.rb:811-814`), bukan `execute`, sehingga notifikasi hanya terjadi sekali untuk `run_batch` itu sendiri (`:167-170`). Tidak perlu mengubah Hub.
- **P2 — Rust bukan perbaikan otomatis.** Worker Rust di repo adalah proses terpisah yang menerima JSON (`ecodraft/src/ecodraft/backend.rb:54-66,110-132`), satu job aktif, Windows x64. Rust tidak mengakses `Sketchup::Entity`. Benchmark template: Rust+JSON 46,4 ms vs Ruby 26,4 ms untuk 100.000 titik (`templates/sketchup-rust-plugin/README.md:37`).
- **P2 — celah uji.** Uji palette memakai 1–11 target (`tests/foundation_test.rb:225-263`); tidak ada benchmark refresh maupun ukuran payload.

## Keputusan

Perbaiki urutan pemanggilan dan kompleksitas algoritma dulu. Rust hanya dipertimbangkan setelah profil Desktop menunjukkan komputasi murni masih dominan. Mode "Hanya lihat" dan `merge_bom` EcoDraft dicatat sebagai indikasi terpisah, bukan bagian dari perbaikan ini.
