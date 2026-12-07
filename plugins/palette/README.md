# plugin-palleteGen

`plugin-palleteGen` (`1.0.0`) membantu desainer furnitur mencoba palet warna, tekstur lokal, orientasi serat kayu, spesifikasi produksi workshop, dan kartu spesifikasi klien langsung di SketchUp.

1. Pasang `dist/plugin-palleteGen-1.0.0.rbz` lewat **Extension Manager → Install Extension**.
2. Buka **Extensions → plugin-palleteGen** (atau lewat **Model → Pengaya Ekosistem** saat Hub SketchUp MCP terpasang).
3. Pilih satu grup/komponen (hierarki anak di dalamnya otomatis diinspeksi) atau beberapa grup/komponen sekaligus.
4. Atur **Palet Aktif 4 Slot** (60% Utama, 30% Sekunder, 10% Aksen, 4/Detail) melalui tab **Katalog**, **Generator**, **Serat & Produksi**, atau **Pratinjau**.
5. Klik **Terapkan 1 Palet** untuk memetakan seluruh peran sekaligus dalam satu transaksi **Undo**, atau **Terapkan 1 Warna** untuk satu warna solid.

Untuk menyimpan palet aktif, buka **Opsi palet**, isi nama, lalu klik **Simpan palet**. Kartu palet kustom muncul di awal katalog dan tersedia saat panel dibuka lagi. Untuk tekstur lokal, pilih slot dan buka **Serat & Produksi → Pilih file**.

## Fitur Utama 1.0.0

- **Seleksi Multi-Objek & Hierarki**: Inspeksi rekursif grup/komponen bersarang serta multi-seleksi dengan ringkasan luas permukaan model, ketebalan, dan peran.
- **Pemetaan Peran 60–30–10 + 4 & Pengelompokan Bagian Kembar**: Otomatis mengelompokkan bagian kembar/duplikat (definisi komponen sama, dimensi & geometri identik termasuk putar/cermin, atau nama dasar sama seperti `tundan depan`/`tundan belakang`) ke satu peran yang sama. Kata kunci nama/tag (`primary`, `secondary`, `accent`, `detail`, `backing`, `edging`) diprioritaskan, deteksi ketebalan hanya untuk lembaran tipis `backing` (`<= 6 mm`, lebar `>= 100 mm`) dan strip tipis `edging` (`<= 3,5 mm`, lebar `<= 45 mm`), lalu sisanya jatuh ke urutan luas permukaan terbesar ke terkecil.
- **Generator Warna & Moodboard**: Harmoni (`monochrome`, `analogous`, `complementary`, `triadic`, `split_complementary`), Acak Pintar per gaya furnitur, slider Warmth (-50..+50) & Tone (-30..+30), ekstraksi 4 warna dominan dari gambar moodboard, kunci slot, tukar slot, dan simpan palet kustom.
- **Mesin Serat & UV**: Auto-Grain sumbu terpanjang dengan normalisasi skala cermin/non-seragam, Putar Serat 90°, UV Jitter deterministik, dan Continuous Grain lintas panel.
- **Produksi, Tekstur, & Snapshot**: Tekstur lokal (`JPG`/`PNG`/`SKM`) + Auto-Tint, template katalog workshop (`HPL`, `Duco`, `Kain`, `Kayu Solid`, `Logam`), tag kesiapan render (`Matte`/`Satin`/`Gloss`), metadata BOM (`palette_craft_meta`), pembersihan selektif material draft, 5 slot snapshot model, pratinjau Dinding/Lantai (Skala Abu-abu & 3000K/4000K/6500K), serta ekspor Kartu Spesifikasi (PNG/HTML).
- **Bridge MCP Ekosistem**: 8 alat (`get_selection`, `list_presets`, `apply_palette`, `apply_solid`, `flip_grain`, `save_snapshot`, `restore_snapshot`, `purge_unused_materials`).

Target kompatibilitas SketchUp Desktop 2021+ (Ruby 2.7+). [Bukti verifikasi](docs/VERIFICATION.md)

## Build, Uji, dan Audit

```powershell
# Uji unit Ruby, paket RBZ, installer lokal, dan sintaks JS
ruby tests/foundation_test.rb
python -m unittest discover -s tests -v
node --check src/palette_craft_su/ui/web/app.js

# Uji tampilan panel Chromium (mode terang & gelap)
uv run --with playwright python tests/panel_smoke.py --browser "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"

# Kemas RBZ dan pasang plugin-palleteGen ke SketchUp lokal
python scripts/build_rbz.py
python scripts/install_local.py --version 2027
```

Audit struktur repo memakai workflow bersama [B.I.M.A-DEV-INFRA](../../.github/workflows/bima-shared-audit.yml) dan kebijakan [.bima/audit.json](.bima/audit.json).

Jalankan tes ekosistem dari root repo `../..`. Gunakan `python scripts/dev_check.py --offline` untuk membangun RBZ dan memverifikasi instalasi pada folder uji.

```powershell
python scripts/dev_check.py --skip-build
```

Untuk pemasangan seluruh ekosistem dan audit mode baca pada SketchUp yang aktif, jalankan dari folder Hub yang sama. Nyalakan **Start Bridge** dari panel SketchUp MCP jika bridge belum aktif.

```powershell
python scripts/install_ecosystem.py --version 2027
uv run --project .\server python scripts/live_audit.py --reload
```

[Arsitektur](ARCHITECTURE.md) · [Roadmap](docs/ROADMAP.md) · [Rencana Sprint 1](docs/superpowers/plans/2026-12-04-palettecraft-sprint-1.md)
