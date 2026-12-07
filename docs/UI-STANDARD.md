# Standar UI Ekosistem SketchUp MCP

Berlaku untuk panel, toolbar, menu, dialog, overlay, dan status bar Hub serta seluruh pengaya. Mulai dari tugas pengguna pada layar itu. Pastikan pengguna dapat menemukan tindakan berikutnya dan memahami hasilnya.

## 1. Putuskan apakah teks perlu tampil

| Jika teks menjawab | Tempatnya |
| --- | --- |
| Apa yang bisa saya lakukan, pada objek mana, dengan satuan apa? | Label tombol atau kolom. Tampilkan objek, cakupan, dan satuan ketika memengaruhi tindakan. |
| Apa yang terjadi sekarang, dan apa yang perlu saya perbaiki? | Satu pesan di dekat tindakan atau kolom terkait. Tampilkan ketika kondisinya terjadi. |
| Apa akibat perubahan ini? | Tampilkan sebelum tindakan untuk model penuh, definisi komponen bersama, hapus, timpa, atau simpan ke disk. |
| Bagaimana cara memakai opsi yang jarang dipakai? | `Contoh`, `Bantuan`, atau bagian lanjutan yang bisa dibuka dengan keyboard. |
| Apakah tindakan dan hasil masih jelas saat teks ini dihapus? | Hapus pengantar yang berulang, badge versi, jumlah fitur, dan judul yang sekadar mengulang nama tab. Gunakan Extension Manager untuk versi dan `Detail` untuk diagnostik. |

## 2. Susun layar menurut urutan kerja

1. **Satu tombol utama untuk langkah aktif.** Saat belum ada objek, arahkan pengguna untuk memilih atau memuat. Setelah siap, tonjolkan tindakan berikutnya. Simpan tindakan rutin pendamping sebagai tombol sekunder.
2. **Mulai tanpa paragraf pengantar.** Pakai judul pendek jika menambah konteks. Tambahkan maksimal satu kalimat bantuan untuk keadaan aktif. Pecah langkah yang membutuhkan beberapa petunjuk menjadi instruksi per langkah.
3. **Gunakan kata kerja dan objek.** Contoh `Pindai pilihan`, `Muat palet`, `Terapkan ke model`, dan `Simpan CSV`. Bedakan `Batal` untuk menghentikan langkah dan `Urungkan` untuk mengembalikan hasil yang sudah diterapkan.
4. **Dekatkan keterangan dengan keputusan.** Tampilkan satuan di label, mode izin di dekat aksi, dan dampak ke target lain sebelum terapkan. Gunakan istilah CAD yang sudah dikenal jika lebih mudah dikenali. Beri nama aksesibel pada tombol ikon.
5. **Buka detail saat diperlukan.** Letakkan pengaturan lanjutan di bagian yang dapat dibuka. Pertahankan hasil inti, angka, cakupan, peringatan, dan pemulihan yang mengubah keputusan. Toolbar/Ribbon tetap menunjukkan satu langkah berikutnya ketika panel tertutup.

```text
Terlihat saat dibuka          Setelah siap                 Saat perlu tindakan
Pilih 2 komponen              2 komponen dipilih           Komponen terkunci
[Pilih di model]              [Periksa sambungan]          Buka kunci atau pilih yang lain
```

## 3. Tulis pesan sesuai keadaan

| Keadaan | Contoh | Letak |
| --- | --- | --- |
| Kosong | `Pilih komponen di SketchUp.` | Area yang akan terisi. Tombol terkait cukup sekali di layar awal. |
| Memproses | `Memindai pilihan…` | Gantikan petunjuk kosong pada area itu. Tampilkan persentase jika diukur. |
| Berhasil | `3 komponen diperbarui.` | Hasil atau status dekat aksi. Jika hasil sudah menyampaikan perubahan, gunakan hasil itu sebagai umpan balik. |
| Belum lengkap | `3 harga belum diisi.` | Dekat HPP dengan jalan langsung ke input yang kurang. |
| Gagal | `File tidak dapat disimpan. Pilih lokasi lain.` | Dekat aksi. Pertahankan input. Tampilkan detail diagnostik saat diminta. |

Status yang sama cukup muncul sekali dalam satu tampilan. Gunakan `role="status"` untuk pembaruan biasa dan `role="alert"` untuk masalah mendesak yang perlu diberitahukan. Jangan mengandalkan warna, hover, atau pesan yang hilang untuk langkah pemulihan. [WCAG 2.2](https://www.w3.org/TR/WCAG22/#status-messages), [GOV.UK Design System](https://design-system.service.gov.uk/components/error-message/#how-to-write-error-messages)

## 4. Pemeriksaan sebelum menyelesaikan perubahan UI

1. **Buktikan manfaat setiap teks baru.** Di ringkasan perubahan, catat layar/keadaan, teks baru atau yang dipangkas, dan tindakan yang jadi lebih jelas. Hapus teks baru yang tidak punya alasan konkret.
2. **Rekam layar sebelum dan sesudah.** Uji ukuran awal dan minimum dialog masing-masing pengaya, termasuk Ribbon bila ada. Sebelum menggulir, tindakan utama atau pemulihannya terlihat. Jika data tersedia, baris yang dapat digunakan atau area kerja inti sudah terlihat. Cek teks panjang, fokus keyboard, dan pergeseran saat status berubah. [Skala jendela HtmlDialog](https://ruby.sketchup.com/UI/HtmlDialog.html), [WCAG 2.2](https://www.w3.org/TR/WCAG22/#focus-not-obscured-minimum)
3. **Verifikasi jalur utama dan penghalang yang relevan.** Uji kondisi kosong, siap, memproses, hasil, dan gagal yang berlaku. Cocokkan status sukses dengan jumlah perubahan. Cocokkan label angka dengan ukuran dan cakupan yang dihitung, termasuk satuannya. Jika beberapa tab memakai pemilih yang sama, periksa teks setiap opsi dan perubahan saat opsi dipilih di setiap tab.
4. **Pakai alat yang sudah ada.** Jalankan panel smoke yang sesuai modul. Untuk Panel ↔ Ribbon, cek ukuran jendela SketchUp saat beralih dua arah dan saat dibuka ulang. Catat bukti native secara terpisah dari fixture Chromium. Batas ukuran HtmlDialog ditetapkan saat jendela dibuat. [Kontrak ekosistem](ECOSYSTEM-PLUGIN-CONTRACT.md) · [SketchUp HtmlDialog](https://ruby.sketchup.com/UI/HtmlDialog.html#initialize-instance_method)

Jika Panel dan Ribbon membutuhkan batas ukuran berbeda, buat ulang HtmlDialog ketika mode berubah. Simpan ukuran dan posisi dengan kunci preferensi masing-masing mode.

Aturan tentang kepadatan teks diturunkan dari prinsip informasi yang relevan pada saat dibutuhkan. Batas satu aksi utama dan satu kalimat bantuan adalah standar kerja repo ini. [Nielsen Norman Group](https://www.nngroup.com/articles/ten-usability-heuristics/)
