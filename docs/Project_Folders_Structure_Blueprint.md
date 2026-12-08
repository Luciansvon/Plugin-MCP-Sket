# Struktur repo SketchUp MCP

Buka folder `Plugin-MCP-Sket` untuk mengembangkan Hub dan kedelapan pengaya. Semua kode dilacak dari Git root yang sama. Tiap komponen menghasilkan RBZ sendiri sesuai aturan loader dan folder Ruby SketchUp. [Persyaratan ekstensi SketchUp](https://ruby.sketchup.com/file.extension_requirements.html)

```text
Plugin-MCP-Sket/
├── extension/        Hub Ruby dan panel SketchUp
├── server/           Server MCP Python dan uv.lock
├── plugins/
│   ├── bom/          BOM Workshop
│   ├── cadops/       CadOps Studio
│   ├── ecodraft/     EcoDraft
│   ├── joinery/      Joinery Studio
│   ├── namer/        Sket Namer
│   ├── palette/      plugin-palleteGen
│   ├── sket-cnc/     Sket CNC
│   └── stress-test/  StressTest Plugin
├── templates/        Template plugin dengan backend Rust
├── scripts/          Build Hub, installer dan cek ekosistem
├── tests/            Uji Hub dan tata letak repo
└── docs/             Kontrak, keputusan dan bukti proyek
```

| Folder pengaya | ID yang dipakai MCP |
| --- | --- |
| [`plugins/bom`](../plugins/bom/README.md) | `bima_bom` |
| [`plugins/cadops`](../plugins/cadops/README.md) | `cadops_studio` |
| [`plugins/ecodraft`](../plugins/ecodraft/README.md) | `ecodraft` |
| [`plugins/joinery`](../plugins/joinery/README.md) | `joinery_studio` |
| [`plugins/namer`](../plugins/namer/README.md) | `pulgin_namer` |
| [`plugins/palette`](../plugins/palette/README.md) | `palette_craft_su` |
| [`plugins/sket-cnc`](../plugins/sket-cnc/README.md) | `sket_cnc` |
| [`plugins/stress-test`](../plugins/stress-test/README.md) | `luciansvon_stress_test` |

Nama folder pengaya memakai huruf kecil dan tanda hubung. ID, loader, namespace Ruby, dan lokasi data SketchUp mengikuti kontrak paket masing-masing. Kode ada di `src/`, build dan installer di `scripts/`, serta uji di `tests/`. Untuk proyek Rust, source dan `Cargo.lock` ada di `native/`. Keluaran build dan bukti mentah lokal diabaikan Git.

## Jalankan dari root

| Pekerjaan | Perintah |
| --- | --- |
| Lihat semua komponen | `python scripts/install_ecosystem.py --list` |
| Pasang hanya StressTest | `python scripts/install_ecosystem.py --plugin stress-test --version 2027` |
| Bangun RBZ hanya CadOps | `python plugins/cadops/scripts/build_rbz.py` |
| Tes, build dan verifikasi pemasangan di folder uji | `python scripts/dev_check.py --offline` |
| Buat plugin baru | `python templates/sketchup-rust-plugin/create_plugin.py ukur_mesh --name "Ukur Mesh"` |

Generator membuat `plugins/ukur-mesh/` dengan ID MCP `ukur_mesh`. Installer mendeteksi modul dari `scripts/install_local.py`. [Panduan template](../templates/sketchup-rust-plugin/README.md) · [Kontrak Hub](ECOSYSTEM-PLUGIN-CONTRACT.md)

## Dasar migrasi 5 Desember 2026

| Checkout asal | Folder tujuan | Dasar impor |
| --- | --- | --- |
| `plugin-BOM`, `plugin-CadOps`, `plugin-JoinCreate` | `plugins/bom`, `plugins/cadops`, `plugins/joinery` | Source di workspace. |
| `pulgin-namer` | `plugins/namer` | `885def1` beserta perubahan lokal. |
| `plugin-palleteGen` | `plugins/palette` | `f86e495` beserta perubahan lokal. |
| `StressTest-Plugin` | `plugins/stress-test` | `65117c2` beserta integrasi lokal. Fixture balok acuan dan dokumen pembanding dari `7a16cdc`. |
| `templates/sketchup-rust-plugin` | `templates/sketchup-rust-plugin` | Template worker Rust dan generator paket. |

Monorepo memakai remote Hub yang sudah ada. Arsip lokal migrasi menyimpan checkout lama beserta histori Git, artefak dan perubahan kerja yang ada. Model kerja furnitur disimpan sebagai proyek desain terpisah.

Audit repo memakai satu caller [B.I.M.A-DEV-INFRA](../.github/workflows/bima-shared-audit.yml) dan [kebijakan root](../.bima/audit.json). [Rujukan keputusan](MONOREPO-REFERENCES.md)
