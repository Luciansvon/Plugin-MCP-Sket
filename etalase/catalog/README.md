# Menambah atau memperbarui plugin

1. Tambah satu entri di `catalog/plugins.json`. Isi ID unik (jangan ganti ID lama supaya link kartu tetap berlaku), nama, versi, platform, ringkasan, dan detail.
2. Taruh preview WebP 720 × 360 di `dist/assets/plugins/`, lalu isi `image` dengan nama filenya dan `imageAlt` dengan deskripsi. Kalau belum ada preview, lewati keduanya: kartu tetap tampil.
3. Untuk rilis unduhan, pakai `status: "available"`, `size`, dan `downloadUrl` berupa URL file RBZ dari GitHub Releases publik. Uji unduhan tanpa login. Untuk yang masih diperiksa, pakai `status: "held"` dan hilangkan `downloadUrl`.
4. Jalankan `node scripts/build-catalog.mjs`, lalu `node scripts/build-catalog.mjs --check --test`. Tidak perlu npm install. Publikasikan output di Etalase.

Jangan edit daftar plugin langsung di `dist/index.html`: file itu dihasilkan dari `src/index.template.html` dan JSON. Kategori, pencarian, dan detail mengikuti ID dan isi entri tanpa menambah kode. Kartu dan unduhan tetap ada saat JavaScript dimatikan. Preview ImageGen menggambarkan fungsi, bukan screenshot atau bukti pengujian.
