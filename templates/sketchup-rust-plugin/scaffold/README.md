# Pengaya __PLUGIN_ID__

Backend Rust menghitung data numerik. Ruby mengakses model SketchUp, mendaftarkan pengaya di Hub, dan mengambil hasil worker lokal di main thread. Paket awal menargetkan SketchUp Desktop Windows x64.

## Bangun dan pasang

1. Jalankan `cargo test --locked --manifest-path native/backend/Cargo.toml`.
2. Jalankan `python scripts/build_rbz.py`. Installer memakai `cargo build --locked --release` dan menampilkan checksum paket di `dist/`.
3. Pasang RBZ melalui **Extension Manager → Install Extension**. Untuk pengembangan, jalankan `python scripts/install_local.py --target <folder-Plugins-uji>` atau `python scripts/install_local.py --version 2027`.
4. Buka menu **Extensions** untuk melihat status backend. Hub menampilkan `__PLUGIN_ID__` melalui `list_ecosystem_plugins`.

## Jalur panggilan MCP

| Alat | Keluaran |
| --- | --- |
| `backend_status` | Ketersediaan executable dan versi protokol. |
| `measure_bounds_start` | `job_id` untuk menghitung ukuran kotak batas XYZ dari `points_mm`. Coba `[[0,0,0],[10,20,30]]`. |
| `backend_job_status` | Jalankan dengan `job_id` pada model yang sama. Hasil contoh `size_mm: [10,20,30]`. |
| `backend_job_cancel` | Minta pembatalan job aktif dengan `job_id`. |

Tambahkan operasi domain di `native/backend/src/main.rs` dan registrasi alat di `src/__PLUGIN_ID__/ecosystem_bridge.rb`. Backend menerima permintaan JSON versi 1 dan membalas hasil dengan ID job yang sama. Worker menjalankan satu job per proses, dan Ruby membatasi satu job aktif per instance plugin. Hasil terakhir tersedia sampai job berikutnya dimulai. Untuk kerja yang mengubah model, validasi revisi serta instance saat menerapkan hasil dan gunakan satu transaksi Undo sesuai kontrak Hub.

Audit memakai workflow bersama B.I.M.A-DEV-INFRA dari root monorepo. Kebijakan `.bima/audit.json` mendata berkas yang dibutuhkan oleh modul ini. Simpan log Cargo, hasil aplikasi dan hash RBZ untuk revisi yang diuji.
