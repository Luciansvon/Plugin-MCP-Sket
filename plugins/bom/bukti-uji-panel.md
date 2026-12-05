# Bukti uji panel BOM Workshop

3 Desember 2026. Prototipe memakai model kabinet dan tarif contoh. Uji dijalankan di Chromium 158 dalam sandbox penampil Codex. **21 pemeriksaan lulus, 0 error konsol.** Render desktop, ponsel, dan gelap diperiksa secara visual.

## Uji dari folder proyek

- Chromium membuka `index.html` langsung dari folder `plugin-BOM` dan menampilkan ukuran potong awal 598 × 720 mm.
- Edging kiri 2 mm mengubah ukuran menjadi 597 × 720 mm, memperbarui CSV, dan menampilkan edging 2 mm di Belanja.
- Dialog CSV dapat ditutup dengan tombol Tutup. Tab Fase 1 menampilkan alur Superpowers dan ECC.
- Konsol mencatat 0 error selama uji klik.

## Interaksi dan hitungan

| Pemeriksaan | Hasil |
|---|---|
| Potong awal | 600 × 720 mm jadi 598 × 720 mm. Total 7 panel dan 2,77 m². |
| Pemilihan kelima komponen | Nama, gambar, ukuran dan sisi edging mengikuti baris terpilih. |
| Kiri 2 mm | 597 × 720 mm. |
| Kanan 2 mm | 596 × 720 mm setelah sisi kiri juga memakai 2 mm. |
| Atas 2 mm | 596 × 718 mm. |
| Bawah 2 mm | 596 × 716 mm. |
| Edging pecahan 0,4 mm | 598,6 × 720 mm ketika sisi kanan tetap 1 mm. |
| CSV | Lima komponen, nilai sesuai cutlist, Pilih semua menyeleksi teks, tombol Tutup dan Escape menutup dialog. |
| Edging lintas tampilan | Ubah kiri ke 2 mm. Belanja menampilkan 2 m edging 2 mm dan HPP bertambah Rp3.500. |
| Belanja dan pilihan lembar | Tujuh panel tersusun pada dua lembar 1.220 × 2.440 mm. Posisi diperiksa terhadap batas lembar dan kerf 4 mm. Beli satu lembar per jenis HPL, 13 m edging 1 mm, satu kaleng lem, empat engsel, dua handle. |
| Tiga tarif upah | HPP awal Rp1.164.279. Setiap tarif mengubah hasil. Tarif negatif memunculkan pesan dan HPP memakai tarif valid terakhir. |
| Fase 1 | Lima area kerja, alur Superpowers + ECC dan pembagian kerja dengan B.I.M.A-DEV-INFRA terlihat. |

## Tampilan dan aksesibilitas

- **Empat lebar diuji** 1.024, 736, 390 dan 320 px. Semua tampilan muat tanpa overflow horizontal. Kontrol utama yang tampil di lebar 390 dan 320 px mencapai 44 × 44 px pada simulasi sentuh.
- **Keyboard** Enter membuka Potong, Tab memindahkan fokus, Spasi membuka Belanja, dan Escape menutup CSV.
- **Kontras sampel** Minimum 5,11:1 di mode terang dan 5,36:1 di mode gelap pada delapan pasangan warna teks dan latar.
- **Gerak** Lensa menandai tab aktif. Transisinya nonaktif saat reduced motion dinyalakan.
- **Mode gelap** Nilai 598 × 720 mm, kontrol, dan diagram diperiksa melalui render.

## Keputusan Anti-Slop

| Pemeriksaan | Bukti |
|---|---|
| Arah visual | Gaya Apple, energi tenang, komposisi bervariasi antar tampilan dan gerak pendek saat interaksi. |
| Kaca dan elevasi | Kaca di navigasi. Permukaan data matte agar angka mudah dipindai. Dialog CSV terangkat karena sedang aktif. |
| Warna dan fokus | Biru menandai sisi ber-edging, ukuran potong dan pilihan aktif. Veneer membantu mengenali bidang serta arah serat part. |
| Tata letak dan isi | Daftar di kiri, inspector di kanan pada lebar besar. Ukuran kecil menumpuk keduanya. Tiap tab memiliki fungsi nyata dan data diberi label contoh. |
| Implementasi | Gambar panel dihitung dari dimensi dan edging aktif. Bentuk canvas sudah diberi ukuran dan label. Tarif tidak valid menghasilkan pesan yang bisa ditindaklanjuti. |

Panduan yang dipakai. [Anti-Slop UI](https://github.com/miqdadbadjuber/anti-slop/blob/6437589dbe16b664f2f4e09ec93d66ab3452b3b5/skills/antislop-ui/SKILL.md) · [Apple HIG Materials](https://developer.apple.com/design/human-interface-guidelines/materials)

## Penerimaan implementasi SketchUp

- Pilih komponen kabinet uji di SketchUp. Caption sumber panel harus menampilkan nama model aktual.
- Cocokkan nama part, SKU, satuan, dan arah serat Namer dengan data yang diterima BOM.
- Uji panel 600 mm dengan edging kiri dan kanan 1 mm. Ukuran potong harus 598 mm di UI dan CSV.
- Cek pola lembar, belanja HPL dan hardware, serta hitungan upah terhadap model uji yang sama.
- Pakai gate B.I.M.A-DEV-INFRA yang tersedia. Simpan input, log, dan CSV hasil uji bersama konfigurasi proyek.
