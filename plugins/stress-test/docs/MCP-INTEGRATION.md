# StressTest di SketchUp MCP

StressTest mendaftar sebagai `luciansvon_stress_test`. Muat ekstensi dari RBZ atau sinkronkan dengan installer ekosistem. Panel **StressTest** tersedia melalui tombol pengaya di Hub dan melalui menu ekstensi SketchUp (`Extensions -> StressTest -> Cek Dimensi`).

## Tool MCP yang Tersedia (Read-Only / Non-Destruktif)

Seluruh 11 tool pada pengaya ini memiliki `writes_model: false` karena visualisasi kontur 3D dirender menggunakan `Sketchup::Overlay` tanpa memodifikasi entitas model SketchUp:

1. `backend_status` — memeriksa ketersediaan executable Rust (`sketchup_plugin_backend.exe`).
2. `solver_status` — memeriksa kesiapan paket solver FEA portabel (`gmsh.exe` 4.15.2 dan `ccx.exe` 2.24).
3. `inspect_selection` — membaca dimensi part tunggal terpilih dalam mm (`panjang_mm`, `lebar_mm`, `tebal_mm`).
4. `material_catalog` — membaca katalog material (`multipleks_20`, `kayu_jati`, `mdf_18`) dan opsi tumpuan.
5. `measure_selection_start` — memulai pengukuran bounding-box dunia part terpilih dengan worker Rust.
6. `analyze_selection_start` — mengekspor geometri solid watertight dan memulai analisis tegangan FEA 3D portabel (`Gmsh + CalculiX`). Parameter opsional: `material_id`, `force_n`, `load_direction` (`-Z`, `normal`, `+Z`, `-X`, `+X`, `-Y`, `+Y`), `support_face_pid`, `load_pid`, `load_entity_type`.
7. `backend_job_status` — memantau status/hasil worker berdasarkan `job_id`; bila job analisis selesai, hasil & kontur `WebGL2` tersedia di **StressTest Studio** (dan *overlay* SketchUp dapat dinyalakan opsional lewat `set_stress_visualization(visible: true)` atau sakelar di Studio).
8. `backend_job_cancel` — membatalkan job worker aktif berdasarkan `job_id`.
9. `get_analysis_summary` — mengambil ringkasan tegangan Von Mises, lendutan, faktor keamanan, kesetimbangan reaksi, dan metadata legenda.
10. `set_stress_visualization` — mengatur `metric` (`von_mises_mpa`, `displacement_mm`, `safety_factor`), `visible`, `scale_mode` (`undeformed`, `true`, `auto`), `load_factor` (`0.0..1.0`), atau `playing` (`true`/`false`).
11. `clear_stress_overlay` — membersihkan kontur 3D StressTest Overlay dari viewport.

## Alur Coba & Pengujian

1. Bangun paket Windows x64 dengan `python scripts/build_rbz.py`. Pasang berkas di `dist/` lewat Extension Manager SketchUp atau jalankan `python scripts/install_local.py --target <folder-Plugins-uji>`.
2. Pastikan solver portabel terpasang dengan `python scripts/install_solver.py --check`.
3. Pilih satu Group atau Component solid tertutup di SketchUp, tandai bidang tumpuan dan tepi/bidang beban di panel **StressTest**, lalu klik **Jalankan Analisis** atau panggil `analyze_selection_start` lewat MCP.

Referensi lanjut: [Roadmap](ROADMAP.md) · [Keputusan Mesin Hitung](keputusan-mesin-hitung.md) · [Pengujian StressTest](../tests/README.md)
