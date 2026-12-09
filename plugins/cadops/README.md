# CadOps Studio (`plugin-CadOps` v0.3.0)

Ekstensi SketchUp untuk pemodelan CAD visual & presisi (`Bevel`, `Deform`, `Boolean`, `Tools`) yang dapat berjalan **100% mandiri** maupun terhubung ke Hub **Plugin-MCP-Sket**.

## Fitur Utama (`0.3.0`)

- **UI Visual-Pertama (Apple Liquid-Glass, Dark & Light Mode)**:
  - 4 tab ringkas dengan istilah standar CAD: **`Bevel`**, **`Deform`**, **`Boolean`**, dan **`Tools`**.
  - **Live SVG Preview** di tiap tab yang langsung berubah mengikuti parameter, lengkap dengan grid kartu bentuk bergambar SVG dan tombol **`Apply`**.
- **Tab `Bevel` + Viewport Interactive Tool**:
  - 7 profil parametrik (`Fillet`, `Chamfer`, `Cove`, `Ogee`, `Step`, `2-Step`, `Bead`) dengan kontrol `W`, `H`, `1:1` lock, `Segments`, `Flip`, `Invert`, `Soften`, `Round/Sharp`, serta pratinjau 3D langsung di viewport (`Pick` mode `Edge / Loop / Face / Object`).
- **Tab `Deform`**:
  - `Taper`, `Bend`, `Twist`, `Shear`, dan `Stretch` (Box Stretch menjaga ujung tidak ikut melar) dengan auto-subdivide pada `Bend`/`Twist`.
- **Tab `Boolean`**:
  - `Subtract`, `Union`, `Intersect`, dan `Split` (aman menjaga status `ComponentInstance` & material dominan, dengan opsi `Keep Cutter`).
- **Tab `Tools`**:
  - `Clean` (hapus garis lepas, sebidang bermaterial sama, **dan face sekat internal** yang semua tepinya dipakai ≥3 face), `Mirror` (`X / Y / Z`, opsi `Copy`), dan `Lock BOM` (`raw_stock_bounds_mm` pada `EcoCAD_Meta`).

## Uji & Pemasangan

- Bangun paket `.rbz`: `python scripts/build_rbz.py` -> `dist/CadOps-Studio-0.3.0-windows-x64.rbz`
- Pasang ke SketchUp 2027: `python scripts/install_local.py --version 2027`
- Uji Ruby: `ruby tests/test_core.rb`, `ruby tests/test_engines.rb`, `ruby tests/test_extension.rb`
- Cek JS & Python: `node --check src/cadops_studio/ui/web/app.js` & `python -m unittest discover -s tests -v`
- Uji panel visual di Edge: `uv run --with playwright python tests/panel_smoke.py --browser "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"`

Lihat [arsitektur](ARCHITECTURE.md), [master plan v2](docs/MASTER-PLAN.md), [roadmap](docs/ROADMAP.md), dan [bukti verifikasi](docs/VERIFICATION.md).

## Kredit & Kontributor

- **Bima** ([@Luciansvon](https://github.com/Luciansvon)) — Pengembang arsitektur, engine CAD, dan antarmuka CadOps Studio.
- **Reskian** ([@akmalyaafi2006-web](https://github.com/akmalyaafi2006-web)) — Kolaborator pengembang CadOps Studio.
