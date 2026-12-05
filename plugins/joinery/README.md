# Joinery Studio

Ekstensi SketchUp untuk membuat sambungan furnitur parametrik. Pilih dua part, atur ukuran, dan lihat profil sambungan sebelum menekan **Terapkan**. Pengaturan sambungan ikut tersimpan ketika model `.skp` disimpan.

## Uji di SketchUp

1. Pasang `dist/Joinery-Studio-0.2.1.rbz` lewat **Extension Manager → Install Extension**.
2. Buka [model uji dua balok](tests/fixtures/kontak-dua-balok.skp).
3. Buka **Extensions → Joinery Studio**. Pilih ikon **Mortise & Tenon** dan varian **Blind**. **Cara pilih part** menunjukkan urutan klik dan orientasi part untuk varian yang aktif.
4. Tekan **Pilih di model**, lalu klik **Tiang** dan **Rel**. Panel menunjukkan **Kontak bidang**, celah `0,00 mm`, dan profil potong dari model.
5. Atur ukuran, lalu tekan **Terapkan**. Buka sambungan dari daftar untuk mengedit. Pakai sinkronisasi setelah part dipindah.

Setiap varian mempunyai contoh penempatan. Garis merah menunjukkan volume yang dipotong, dan garis hijau menunjukkan geometri yang ditambahkan. Ukuran, validasi, toleransi, preset, dan ekspor tetap tersedia di bagian panel terkait.

Tombol `Tab` di viewport menukar peran komponen. `X` menyalakan X-Ray, `E` menggeser pratinjau untuk melihat profil, `Enter` menerapkan sambungan, dan `Esc` mengosongkan pilihan. Toleransi celah preview dapat diatur dari 0 hingga 1 mm.

## Dari model ke daftar potong

- Pakai **BOM Workshop 0.2.1** untuk melihat panjang antar-bahu dan panjang bruto, termasuk lidah tenon. Di OpenCutList, pakai solid component dan arahkan sumbu merah lokal sejalan dengan serat. [Panduan komponen OpenCutList](https://docs.opencutlist.org/getting-started/components)
- Pakai **Ekspor DXF** setelah sinkronisasi. File memakai mm dan layer terpisah untuk kontur, pocket, serta lubang bor. Pemotongan DXF 2.5D mensyaratkan arah potong tegak lurus sisi part.
- Pakai **Preset bengkel** untuk menyimpan parameter. **Impor JSON** dan **Ekspor JSON** dapat memindahkan preset ke instalasi lain.

## Jika sambungan tertahan

| Status | Tindakan |
| --- | --- |
| Jarak di atas toleransi | Sejajarkan dua sisi di SketchUp, lalu pilih ulang part. |
| Part berbagi definisi | Pilih opsi untuk membuat part unik jika potongan hanya ditujukan ke part terpilih. Pakai opsi simetris untuk instance yang memang akan dipotong sama. |
| Profil kritis | Periksa pesan dimensi, atur ukuran atau alignment, lalu lihat ulang preview. |
| Mortise beririsan | Klik opsi mitre 45° atau pemendekan jika panel menawarkannya. Periksa preview yang baru sebelum menekan **Terapkan**. |
| Skala part berubah | Kompensasi dimensi berjalan otomatis. **Normalkan skala** tersedia untuk part unik yang belum memiliki sambungan, dengan satu langkah Undo. |
| Sambungan perlu sinkronisasi | Jalankan sinkronisasi dari daftar setelah memindahkan part. Jika part telah terhapus, buat sambungan baru untuk penggantinya. |

## Pengembangan

Paket `.rbz` dibangun dengan `python scripts/build_rbz.py`. Untuk sinkronisasi dari source ke folder Plugins yang sudah ada, jalankan `python scripts/install_local.py --target <folder-Plugins>`. Dari root repo, gunakan `python scripts/install_ecosystem.py --plugin joinery --version 2027` untuk sinkronisasi Joinery. Hub dapat memuat ulang `joinery_studio` dari Ruby Console dengan `Luciansvon::SketchUpMcp::Registry.reload_plugins(['joinery_studio'])`.

## Uji ekosistem

Jalankan pipeline `python scripts/dev_check.py --offline` dari root repo. Pipeline menyertakan pengujian Joinery. Untuk audit pada model kerja aktif, gunakan `uv run --project .\server python scripts/live_audit.py --reload` dalam mode baca. Gunakan `list_ecosystem_plugins` untuk memverifikasi registrasi Joinery dan `call_plugin_tool` dengan `joinery_studio.analyze_selection` untuk memeriksa dua part terpilih.

Lihat [arsitektur](ARCHITECTURE.md), [roadmap](docs/ROADMAP.md), dan [bukti pengujian](docs/VERIFICATION.md).
