# Rencana Sprint 1 plugin-palleteGen

Sprint ini menghasilkan RBZ dengan panel lokal yang bereaksi pada seleksi SketchUp dan membuktikan satu perubahan model melalui alur Undo. Tata letak `src/`, `scripts/`, `tests/`, dan `docs/` mengikuti BOM dan Namer. Registrasi opsional mengikuti kontrak MCP Hub.

1. **Tetapkan kontrak.** `SelectionContext.describe(model)` mengembalikan status, jumlah seleksi, dan ID string untuk satu grup atau komponen. Uji kondisi kosong, seleksi campuran, objek terkunci, dan edit grup.
2. **Bangun alur dialog.** Callback `panel_ready` mengirim state awal, observer menggabungkan perubahan dalam 150 ms, dan `apply_solid(revision, hex)` memeriksa target terkini sebelum mutasi. Uji perubahan model, clear, tutup/buka dialog, dan klik pada seleksi kedaluwarsa.
3. **Buktikan Undo.** `MaterialEngine.apply_solid(model, target, hex)` mengubah material pada instance. Uji commit, abort, penggunaan ulang material, dan nama material yang berbenturan.
4. **Daftarkan dan kemas.** Loader memuat `palette_craft_su/main`. Hub menemukan `palette_craft_su.get_selection` sebelum atau sesudah plugin dimuat. Build menghasilkan dua arsip identik dengan loader di root.
5. **Verifikasi.** Jalankan Ruby, tes paket, Chromium pada 320/340 px, dan validator repo DEV-INFRA. Simpan hasil di [bukti verifikasi](../../VERIFICATION.md).
