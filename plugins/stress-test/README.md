# StressTest Plugin

StressTest Plugin adalah proyek ekstensi SketchUp Desktop untuk melihat bagaimana komponen merespons beban. Tujuannya membantu perancang mengetahui bagian mana yang menerima tegangan tinggi, seberapa jauh benda melendut, dan bagaimana retak berkembang sampai komponen patah.

**Status proyek (`v0.6.0`).** Fondasi repositori, target versi SketchUp Desktop (`2025` sebagai versi minimum, `2027` untuk uji awal), jendela **StressTest Studio 3D (`WebGL2`)** bergaya EcoDraft, impor langsung dari SketchUp maupun berkas **`.stl`**, pemilihan bidang tumpuan dan sisi beban langsung di layar Studio, penamaan grup otomatis, mesin hitung **Gmsh + CalculiX** portabel, pemutaran deformasi `60 FPS` pada kartu grafis, serta **Ekspor Video Simulasi (`.mp4` / `.webm`)** sudah aktif dan terverifikasi. [Roadmap pengembangan](docs/ROADMAP.md) · [Keputusan Mesin Hitung](docs/keputusan-mesin-hitung.md)

## Contoh penggunaan

Papan yang menjorok dari dinding bisa dimodelkan sebagai satu balok dengan ujung yang dijepit. Saat gaya diberikan pada ujung bebas, balok melendut. Contoh ini dipakai untuk mengecek apakah lendutan yang dihitung sesuai dengan nilai acuan.

```text
Tumpuan jepit
          ║────────────────────────●
                                   ↓ Gaya di ujung bebas
```

## Alur yang direncanakan

1. **Pilih komponen dan material.** Tentukan benda yang ingin dianalisis di model SketchUp, lalu pilih material untuk kasus tersebut.
2. **Atur tumpuan dan beban.** Tentukan bagian yang ditahan serta lokasi, arah, dan besar gaya dalam newton (N).
3. **Baca hasil analisis.** Peta warna menunjukkan distribusi tegangan dalam megapascal (MPa). Lendutan menunjukkan jarak pergeseran dari bentuk awal dalam milimeter (mm).
4. **Putar hasil.** Lihat perubahan tegangan dan lendutan saat beban dinaikkan. Setelah perhitungan retak tervalidasi, pemutaran juga menunjukkan awal retak, jalur rambatnya, dan bagian yang terpisah jika benda patah.

## Cara memeriksa hasil

Pada uji papan acuan pertama (`1381 × 994 × 20 mm`), bandingkan lendutan dan tegangan dari pengaya SketchUp terhadap nilai acuan rumus tangan serta hasil uji pembanding di Autodesk Inventor. Catat material, satuan, dan toleransi sebelum uji, lalu simpan angka hasilnya. Untuk tahap retak, bandingkan beban saat retak mulai dan jalur rambatnya dengan data uji. Retak yang digambar untuk prototipe diberi label **Ilustrasi retak**. [Panduan pengujian](tests/README.md) · [Nilai Acuan](tests/balok-acuan/nilai-acuan.md)

Kegagalan sambungan ditampilkan terutama lewat **animasi pemisahan bagian** (`joint_separation`), bukan pin atau garis anotasi di atas model. Pin merah dan pil "Ilustrasi sambungan lepas" hanya muncul sebagai cadangan bila data titik-ke-bagian tidak cukup untuk membuat animasi. Kegagalan sebagian tetap dianimasikan dengan jarak lepas setengahnya; label "Ilustrasi sambungan lepas" tetap tercatat di laporan PDF/Excel dan video ekspor.

## Mulai berkontribusi

```bash
git clone https://github.com/Luciansvon/Plugin-MCP-Sket.git
cd Plugin-MCP-Sket/plugins/stress-test
```

| Folder | Isi |
| --- | --- |
| [`src/`](src/) | Tempat kode ekstensi, UI panel, overlay 3D, dan aset yang dimuat di SketchUp. |
| [`native/`](native/) | Worker Rust lokal untuk validasi geometri, orkestrasi mesher/solver, dan pasca-proses hasil. |
| [`scripts/`](scripts/) | Skrip build worker Rust, pengemasan `.rbz`, dan pemasangan lokal. |
| [`docs/`](docs/) | Roadmap, [keputusan mesin hitung](docs/keputusan-mesin-hitung.md), [panduan alur kerja tim](docs/alur-kerja-tim.md), [indeks REA Inventor](docs/rea-inventor/README.md), dan [blueprint struktur](docs/Project_Folders_Structure_Blueprint.md). |
| [`tests/`](tests/) | Tempat model uji `.skp`, data masukan, nilai pembanding Inventor, serta uji otomatis Ruby/Python. |

Untuk kerja berdua, **Bima** (`@Luciansvon`) mengerjakan ekstensi, worker, dan tampilan panel/overlay di SketchUp (`src/` & `native/`), sementara **Reskian** (`@akmalyaafi2006-web`) mengerjakan REA fitur analisis tegangan Autodesk Inventor (`docs/rea-inventor/`), riset keputusan mesin hitung FEA, serta uji kompatibilitas SketchUp 2025. Gunakan pull request kecil untuk meninjau perubahan dan bukti hasil bersama sesuai [panduan alur kerja tim](docs/alur-kerja-tim.md).

Audit repositori dan format bukti mengacu pada infrastruktur bersama B.I.M.A-DEV-INFRA. Konfigurasi, kasus uji, dan acuan analisis ada di repo ini. [B.I.M.A-DEV-INFRA](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA)

## Integrasi SketchUp MCP

Panduan paket Windows x64, alat MCP, dan worker Rust tersedia di [Integrasi SketchUp MCP](docs/MCP-INTEGRATION.md).
