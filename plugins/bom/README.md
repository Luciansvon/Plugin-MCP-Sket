# BOM Workshop

Pengaya SketchUp untuk membaca grup dan komponen kabinet menjadi daftar potong, finishing HPL, belanja bahan, dan estimasi HPP. Data berasal dari model yang dipindai. Tarif dan harga diisi di panel.

## Pasang dan coba

1. Buka Extension Manager di SketchUp, pilih **Install Extension**, lalu pilih `dist/BOM-Workshop-0.2.1.rbz` (atau pasang serentak lewat `install_ecosystem.py`).
2. Pilih grup atau komponen panel. Klik tombol bilah alat **BOM Workshop** atau buka **Extensions → BOM Workshop**.
3. Ubah edging, arah serat, harga beli, tarif upah, margin keuntungan, dan biaya tambahan. Pakai **Simpan setelan** agar perubahan ikut file SketchUp saat disimpan.
4. Klik **Sorot di SketchUp** untuk mengarahkan kamera ke papan terpilih, pilih tab yang diperlukan, lalu klik **Ekspor CSV** atau **Ekspor Penawaran (CSV)**.

Pindai seluruh model dari luar mode edit grup. Untuk melihat part di dalam grup yang sedang diedit, pilih part dan gunakan **Pindai pilihan**.

## Ekosistem Plugin MCP

Plugin MCP v0.7.0 menemukan pengaya sebagai `bima_bom` dan menyediakan pintasan `bom_scan` (mendukung `summary_only: true`), `bom_update_settings`, dan `bom_export_csv`. Panel BOM Workshop juga dapat dibuka langsung dari tab **Model → Pengaya Ekosistem** di panel SketchUp MCP.

Nama dan tag dari Sket Namer dibaca langsung dari komponen. Awalan `Pintu`, `Laci`, `Engsel`, `Handle`, dan `Rel` dikenali otomatis, termasuk nama berurutan seperti `Pintu01` atau `Laci_01`.

Saat Joinery Studio tersedia, laporan `bom_scan` menyertakan panjang bruto, panjang antar-bahu, dan ringkasan sambungan per part di `joinery_parts`.

## Lingkup hitungan

- Ukuran panel berasal dari kotak pembatas lokal setelah rotasi dan skala diterapkan. Komponen berbentuk khusus tetap perlu cek ukuran di workshop.
- Pola potong memakai susunan baris dengan arah serat dan kerf, serta menampilkan persentase efisiensi bahan terpakai dan sisa terbuang per lembar. Ukuran lembar bawaan 1.220 × 2.440 mm dapat diubah.
- Finishing menghitung HPL depan dan belakang serta kebutuhan lem. Aksesori pintu dan rel laci yang tergambar dibandingkan dengan kebutuhan otomatis.
- HPP memakai kuantitas beli dan upah borongan per part, m² HPL, dan unit hardware, lalu ditambah margin keuntungan (%) dan biaya tambahan untuk menghasilkan **Estimasi Harga Jual (RAB)**.
- Setelan edging, serat, HPL, harga, upah, margin, dan biaya tambahan dapat disimpan di atribut model dalam satu operasi Undo.

## Sumber dan uji

Kode RBZ berada di `src/bima_furniture_bom.rb` dan `src/bima_furniture_bom/`. `index.html` di root adalah preview konsep awal.

`python scripts/build_rbz.py` membuat RBZ. `scripts/install_local.py` menerima `--version` atau `--target` untuk dipakai oleh installer ekosistem. Lihat `docs/bom-contract.schema.json` untuk format laporan dan `docs/VERIFICATION.md` untuk bukti uji.
