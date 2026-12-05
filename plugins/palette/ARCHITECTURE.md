# Arsitektur plugin-palleteGen

`plugin-palleteGen` (`1.0.0`) adalah ekstensi Ruby mandiri dengan panel `UI::HtmlDialog` lokal. Loader, folder modul, build RBZ, dan pengujian mengikuti tata letak BOM Workshop dan Sket Namer. Kontrak registrasi ada di [dokumen Hub](../../docs/ECOSYSTEM-PLUGIN-CONTRACT.md) dalam repo ini.

```text
src/
├── palette_craft_su.rb                    Loader SketchUp (ID, NAME, VERSION, DESCRIPTION)
└── palette_craft_su/
    ├── main.rb                            Menu, toolbar, dan handler hot-reload
    ├── core/
    │   ├── selection_context.rb           Inspeksi multi-seleksi & hierarki ruang model
    │   ├── role_mapper.rb                 Pemetaan peran 60-30-10 + 4, backing, edging
    │   ├── color_harmony.rb               HEX/RGB/HSL, harmoni, acak pintar, warmth/tone
    │   ├── grain_engine.rb                Auto-Grain, Flip 90°, UV Jitter, Continuous Grain
    │   ├── material_engine.rb             apply_solid, apply_palette, tekstur lokal, BOM, purge
    │   ├── snapshot_manager.rb            Simpan/pulihkan/hapus 5 slot snapshot model
    │   ├── spec_exporter.rb               Ekspor Kartu Spesifikasi HTML & PNG
    │   ├── preset_store.rb                Katalog preset, produksi, dan preset kustom
    │   └── ecosystem_bridge.rb            Registrasi Hub dan 8 alat MCP ekosistem
    ├── data/
    │   ├── presets.json                   12 preset palet bawaan
    │   └── production_catalog.json        Template material workshop (HPL, Duco, Kain, Kayu Solid, Logam)
    └── ui/
        ├── selection_watcher.rb           Observer seleksi (debounce 150 ms) & model aktif
        ├── dialog_controller.rb           Kontroler HtmlDialog 390x640, callback, reload_ui!
        └── web/                           Panel 4 tab Vanilla HTML/CSS/JS tanpa dependensi luar
scripts/                                   Build RBZ & instalasi lokal
tests/                                     Uji Ruby, paket, dan panel Chromium
docs/                                      Roadmap, rencana, dan bukti verifikasi
```

- **SketchUp → panel.** `SelectionWatcher` menunggu 150 ms setelah perubahan terakhir lalu mengirim `receiveSelection` berisi `status`, `count`, `paintable_count`, `summary`, `role_preview`, dan daftar `targets`. `AppObserver` memindahkan pemantauan ke model aktif.
- **Katalog palet.** Panel menampilkan palet kustom lebih dulu dalam kisi kartu yang sama dengan preset bawaan. `PresetStore` menyimpan katalog pengguna di `%APPDATA%\plugin-palleteGen\custom_presets.json` pada Windows. Saat berkas belum ada, plugin membaca preferensi SketchUp lama dan membawa isinya ke katalog pengguna pada perubahan pertama. Penulisan dikunci dan mengganti berkas setelah JSON selesai ditulis.
- **Panel → SketchUp.** Callback `DialogController` memvalidasi revisi seleksi, model aktif, dan daftar ID target. Aksi menulis (`apply_solid`, `apply_palette`, `grain_action`, `purge_unused_materials`, `snapshot_action`) dibungkus dalam satu transaksi Undo (`manage_operation: true`). Saat hot-reload, `reload_ui!` memanggil `set_file` dan `panel_ready` mengirim ulang seluruh state, katalog, dan snapshot.
- **Hub.** ID `palette_craft_su`, antrean `$BIMA_SKETCHUP_MCP_REGISTRY_QUEUE`, pembuka panel, `on_model_changed`, `on_reload`, serta 8 alat MCP (`get_selection`, `list_presets`, `apply_palette`, `apply_solid`, `flip_grain`, `save_snapshot`, `restore_snapshot`, `purge_unused_materials`). Alat penulis memakai `writes_model: true, auto_undo: true` dengan `manage_operation: false`.
- **Kompatibilitas.** Target SketchUp 2021+ (Ruby 2.7, Vanilla JS ES6 kompatibel `UI::HtmlDialog`, UTF-8 tanpa BOM, LF). Kebijakan audit ada di `.bima/audit.json`.
