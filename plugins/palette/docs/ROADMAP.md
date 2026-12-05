# Roadmap pengembangan

`plugin-palleteGen` menargetkan alur eksplorasi material furnitur dari palet hingga spesifikasi produksi. Versi `1.0.0` mengimplementasikan seluruh kapabilitas Sprint 1 sampai Sprint 5 dalam satu ekstensi Ruby 2.7 + `UI::HtmlDialog` mandiri.

| Sprint | Hasil yang dituju | Status (`1.0.0`) | Bukti yang dibutuhkan |
| --- | --- | --- | --- |
| 1 · Fondasi | Loader, menu dan toolbar, panel, bridge dua arah, observer 150 ms, aksi warna solid yang bisa di-Undo, registrasi Hub | Selesai | Uji panel dan paket offline. Uji instalasi, seleksi, warna, Undo, dan Hub di Desktop |
| 2 · Pemetaan dan serat | Pemetaan peran 60–30–10 dari nama/tag dan luas permukaan, Auto-Grain sumbu terpanjang, normalisasi skala, flip 90°, tukar slot | Selesai (uji offline) | Model kabinet dengan grup bertingkat, instance definisi bersama, komponen tercermin dan nonuniform scale |
| 3 · Generator V1 | Preset dan simpan kustom, Custom dengan harmoni dan lock, Smart Random per kategori, JPG/PNG/SKM lokal, Auto-Tint, 1–5 snapshot, selective purge | Selesai (uji offline) | Skenario apply, snapshot, lock, Undo, referensi material dari slot lain, dan perbandingan ukuran SKP sebelum/sesudah |
| 4 · Produksi V2 | Katalog HPL/Duco/Kain/Kayu/Logam dan tier harga, pasangan edging, interior dan backing, Warmth/Tone, Client Matrix HTML, Spec Card PNG, metadata Cutlist/BOM | Selesai (uji offline) | Kode template workshop, kabinet contoh, hasil export PNG/HTML, dan metadata `palette_craft_meta` |
| 5 · Visual V3 | UV Jitter dan Continuous Grain, konteks dinding/lantai, ekstraksi warna moodboard, grayscale dan Kelvin, tag kesiapan render | Selesai (uji offline) | Fixture lintas pintu, simulasi kontras, dan uji per render engine |

Catatan implementasi:
- Pemetaan 60–30–10 + 4 mengutamakan kata kunci eksplisit pada nama/definisi/tag, dilanjutkan deteksi `backing` (<= 6 mm) dan `edging` (<= 30 mm profil sempit), dan fallback ke luas permukaan ruang model terbesar ke terkecil.
- Pembersihan material (`purge_unused_drafts`) memeriksa atribut kepemilikan `palette_craft_meta` dan seluruh referensi entitas/definisi sebelum menghapus material draft.
- Katalog produksi berisi template workshop generik (`WS-*`) agar tidak mengarang SKU merek tertentu.
