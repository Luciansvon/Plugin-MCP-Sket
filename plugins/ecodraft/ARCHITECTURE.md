# Arsitektur EcoDraft (`plugins/ecodraft`)

`EcoDraft` adalah pengaya papan gambar kerja 2D berstandar CAD untuk SketchUp Desktop Windows x64 yang terhubung langsung ke Hub `Plugin-MCP-Sket`. Rancangan teknis lengkap tersedia di [Cetak Biru EcoDraft](docs/BLUEPRINT.md).

```text
Model SketchUp 3D + 4 Kamus Metadata
  │
  ▼ (Ruby main thread: extractor + satuan mm + koreksi mirror)
Worker Rust Lokal (native/backend, terverifikasi SHA-256)
  │  ├── scene3d / hlr  : BVH, potongan SectionPlane, garis tampak/terhalang, arsiran
  │  ├── doc / cad2d    : multi-lembar, OSNAP, jangkar dimensi anti-putus
  │  └── export_pdf/dxf : Vector PDF & Clean DXF (ARC/CIRCLE asli + 9 lapisan cetak, 1 noncetak)
  ▼
UI::HtmlDialog (Apple Kaca Cair Terang/Gelap) ◄──► Hub MCP ($BIMA_SKETCHUP_MCP_REGISTRY_QUEUE)
```

## Komponen

- `src/ecodraft.rb` — loader SketchUp dan versi ekstensi.
- `src/ecodraft/{extractor,metadata_reader,workspace}.rb` — snapshot dalam mm, jalur instance, metadata, dan pemeriksaan model/revisi saat hasil job kembali.
- `src/ecodraft/{backend,store}.rb` — worker Windows x64 dengan SHA-256, pembungkus JSON v1 berukuran maksimal 32 MiB, tenggat 45 detik atau 150 detik untuk PNG, dan penulisan atomik hingga 48 MiB untuk ekspor.
- `src/ecodraft/{panel,ecosystem_bridge}.rb` dan `src/ecodraft/ui/` menangani HtmlDialog, edit dokumen, indeks OSNAP, dimensi, riwayat papan, serta koneksi Hub. Canvas 2D menyimpan lembar dan pratinjau di dua lapisan. Jalur gambar, indeks OSNAP, dan indeks sumber dimensi viewport dipakai ulang sampai gambar atau posisi viewport berubah.
- `native/backend/` — satu crate Rust 1.92 untuk proyeksi, HLR, potongan dan arsiran, model lembar, PDF berfont tertanam, DXF, SVG dan PNG. PNG diraster per pita untuk membatasi memori. Tanda geometri viewport dapat memuat `measure` berisi titik model, data kurva, atau kedalaman perspektif. Panel menyimpan parameter snap pada entitas sumber agar angka tetap dapat dihitung saat viewport digeser, diubah skalanya, atau dipendekkan.
- `native/backend/src/draft_kernel.rs` dikompilasi sebagai bagian dari worker dan sebagai WebAssembly untuk panel. Kernel menangani skala, koordinat dan hubungan antartampak, pengukuran, lingkaran tiga titik, dan uji seleksi. Panel menyimpan tautan tampak turunan secara opsional di berkas `.ecodraft`.

Ekspor **DXF Model** mengambil geometri hasil proyeksi dari viewport aktif dengan ukuran asli mm. Ekspor **DXF Kertas** mengambil isi lembar beserta anotasi dan edit papan. Proyek `.ecodraft` menyimpan konfigurasi lembar dan geometri agar bisa dibuka ulang. Sync memakai snapshot baru untuk seluruh viewport dalam dokumen yang terhubung ke model aktif.

## Kontrak Data Lintas Pengaya

EcoDraft membaca empat kamus atribut ekosistem dan mengambil profil sambungan lokal dari registry Joinery.
1. `pulgin_namer` (**Sket Namer**)
2. `bima_bom` (**BOM Workshop**)
3. `EcoCAD_Meta` (**CadOps Studio**)
4. `JoineryStudio_Meta` (**Joinery Studio**)
