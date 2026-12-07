# Arsitektur CadOps Studio (`plugin-CadOps` v0.2.0)

`src/cadops_studio.rb` mendaftarkan ekstensi **CadOps Studio** (`Bima::CadOps` v0.2.0). `src/cadops_studio/main.rb` menyiapkan menu, toolbar, pengontrol panel `UI::HtmlDialog`, serta registrasi ke Hub `Plugin-MCP-Sket`.

```text
Panel Visual (Bevel / Deform / Boolean / Tools) ──┐
Viewport BevelTool + OpenGL PreviewRenderer ──────┼→ Bima::CadOps::API → Engines + Layer 2 Guards → Model + EcoCAD_Meta
MCP Hub (cadops_studio, 18 tools) ────────────────┘
                                                       └→ Out-of-process Sidecar: FormaBridge → forma.exe (GPL-3.0)
```

## Modul Inti & Mesin CAD (`src/cadops_studio/`)

- `config/constants.rb`: konstanta satuan (`25.4 mm/inci`), faktor skala sandbox (`100x`), nama kamus metadata (`EcoCAD_Meta`, `bima_bom`, `JoineryStudio_Meta`), dan deteksi kemampuan versi SketchUp.
- `core/`: `instance_resolver.rb`, `metadata_manager.rb`, `transaction_guard.rb`, `geometry_writer.rb`, `semantic_selector.rb`, `preflight_validator.rb`, `mesh_sanitizer.rb`, `boolean_kernel.rb` (jembatan ke kernel Rust opsional), dan `forma_bridge.rb` (jembatan sidecar out-of-process ke `forma.exe`).
- `native/cadops_kernel/`: mesin pekerja Rust (`cadops_kernel.exe` Windows x64) dengan akselerasi BVH untuk klasifikasi Mesh CSG `BooleanEngine` berkapasitas besar.
- `engines/`:
  - `bevel_profiles.rb` & `bevel_engine.rb`: 7 profil bevel parametrik, solver sudut 1/2/3+ rusuk (`round` & `sharp`), auto-scale mikro `100x`, dan pengaman komponen kembar.
  - `deform_engine.rb`: `Taper`, `Bend`, `Twist`, `Shear`, `Stretch` + auto-subdivide `Bend`/`Twist` + `transform_by_vectors`.
  - `boolean_engine.rb`: `Subtract`, `Union`, `Intersect`, `Split` dalam sandbox aman dengan pelestarian `ComponentInstance` & pewarisan material dominan.
  - `mirror_engine.rb`: refleksi `X / Y / Z` (salin atau balik di tempat).
- `tools/`: `preview_renderer.rb` dan `bevel_tool.rb` untuk pemilihan `Edge / Loop / Face / Object` serta pratinjau 3D langsung di viewport SketchUp.
- `ecosystem_bridge.rb`: penghubung ke `$BIMA_SKETCHUP_MCP_REGISTRY_QUEUE` (`id: 'cadops_studio'`, **18 alat MCP**, termasuk `forma_status`, `forma_inspect_selection`, dan `forma_generate_group`).
- `scripts/setup_forma.py` & [docs/FORMA-INTEGRATION.md](docs/FORMA-INTEGRATION.md): skrip setup/verifikasi reproduksibel dan panduan kepatuhan sidecar GPL-3.0 `wrong-nebula/forma`.
- `ui/`: `dialog_controller.rb` & `ui/web/` (panel visual-pertama Apple Liquid-Glass Dark/Light dengan SVG preview real-time).

## Audit & Infrastruktur Bersama

Audit memakai [workflow bersama di root repo](../../.github/workflows/bima-shared-audit.yml) dan [kebijakan root](../../.bima/audit.json).
