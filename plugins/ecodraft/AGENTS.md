# AGENTS.md — EcoDraft (`plugins/ecodraft`)

Panduan kerja agen untuk pengaya **EcoDraft**. Kebijakan audit repositori dikelola dari root monorepo melalui [kebijakan root](../../.bima/audit.json) dan [kebijakan modul](.bima/audit.json).

## Sebelum Mengubah Kode

1. Baca [README](README.md), [Arsitektur](ARCHITECTURE.md), [Cetak Biru Revisi](docs/BLUEPRINT.md), [Peta Jalan](docs/ROADMAP.md), dan [Kontrak Ekosistem Hub](../../docs/ECOSYSTEM-PLUGIN-CONTRACT.md).
2. Pastikan setiap berkas di repo ini berformat UTF-8 tanpa BOM, akhiran baris LF (`\n`), satu baris baru di akhir berkas, dan berukuran di bawah `1048576` byte (`1 MiB`).

## Aturan Proyek

- **Pemisahan bahasa:** Ruby (`src/ecodraft/`) hanya menangani akses SketchUp Ruby API di main thread, ekstraksi snapshot/metadata, antarmuka `UI::HtmlDialog`, dan registrasi Hub MCP. Seluruh hitung berat 3D→2D, HLR, arsiran, dan ekspor PDF/DXF ditulis di Rust (`native/backend/`) dalam satuan milimeter (`f64`).
- **Satu crate Rust:** Simpan seluruh kode Rust dalam 1 crate di `native/backend/` dengan modul internal per domain (`scene3d`, `hlr`, `doc`, `cad2d`, `export_pdf`, `export_dxf`). Jangan memecah menjadi banyak crate atau aplikasi desktop terpisah tanpa bukti kebutuhan baru.
- **Tampilan standar Apple:** Antarmuka papan 2D memakai `UI::HtmlDialog` bergaya **Apple kaca cair** (mode gelap & terang, tipografi angka tabular, animasi terukur, patuh *Reduced Motion*) selaras dengan [DESIGN.md](../../DESIGN.md).
- **Kepatuhan Hub & Undo:** Alat yang mengubah model lewat MCP (`writes_model: true, auto_undo: true`) wajib menyerahkan kendali transaksi Undo kepada Hub dan menghormati mode **Hanya lihat**.
- **Metadata lintas pengaya:** Baca 4 kamus metadata ekosistem (`EcoCAD_Meta`, `bima_bom`, `JoineryStudio_Meta`, `pulgin_namer`) secara terpadu dan bersifat baca-saja dari sisi EcoDraft.
- **Larangan pelacakan biner:** Jangan pernah melacak berkas `.exe`, `.dll`, `.rbz`, `native/*/target/`, atau `src/ecodraft/bin/` ke Git.

## Perintah Uji & Bangun

- Uji unit Rust: `cargo test --locked --manifest-path native/backend/Cargo.toml`
- Kemas `.rbz`: `python scripts/build_rbz.py`
- Uji ekosistem penuh dari root `Plugin-MCP-Sket`: `python scripts/dev_check.py --offline`
- Sinkronisasi ke SketchUp 2027 (jika diminta pengguna): `python ../../scripts/install_ecosystem.py --plugin ecodraft --version 2027`
