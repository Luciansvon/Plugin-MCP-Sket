# StressTest Plugin

StressTest Plugin adalah proyek ekstensi SketchUp Desktop untuk melihat bagaimana komponen merespons beban. Tujuannya membantu perancang mengetahui bagian mana yang menerima tegangan tinggi, seberapa jauh benda melendut, dan bagaimana retak berkembang sampai komponen patah.

**Status proyek.** Fondasi repositori sudah tersedia. Tahap berikutnya menetapkan versi SketchUp Desktop, material, dan satu kasus uji acuan. [Roadmap pengembangan](docs/ROADMAP.md)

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

Pada uji balok pertama, bandingkan lendutan ujung dengan nilai acuan dari rumus balok. Catat material, satuan, dan toleransi sebelum uji, lalu simpan angka hasilnya. Untuk tahap retak, bandingkan beban saat retak mulai dan jalur rambatnya dengan data uji. Retak yang digambar untuk prototipe diberi label **Ilustrasi retak**. [Panduan pengujian](tests/README.md)

## Mulai berkontribusi

```bash
git clone https://github.com/Luciansvon/Plugin-MCP-Sket.git
cd Plugin-MCP-Sket/plugins/stress-test
```

| Folder | Isi |
| --- | --- |
| [`src/`](src/) | Tempat kode ekstensi dan aset yang dimuat di SketchUp. |
| [`docs/`](docs/) | Roadmap, keputusan proyek, dan [blueprint struktur](docs/Project_Folders_Structure_Blueprint.md). |
| [`tests/`](tests/) | Tempat model uji, data masukan, nilai pembanding, dan panduan bukti. |

Untuk kerja berdua, satu kontributor bisa menyiapkan model, skenario beban, dan alur di SketchUp. Rekannya bisa mengerjakan ekstensi dan perhitungan. Gunakan pull request untuk meninjau perubahan dan bukti hasil bersama.

Audit repositori dan format bukti mengacu pada infrastruktur bersama B.I.M.A-DEV-INFRA. Konfigurasi, kasus uji, dan acuan analisis ada di repo plugin. [B.I.M.A-DEV-INFRA](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA)

## Integrasi SketchUp MCP

Panduan paket Windows x64, alat MCP, dan worker Rust tersedia di [Integrasi SketchUp MCP](docs/MCP-INTEGRATION.md).
