# REA Autodesk Fusion — Peta Fitur & Rencana Implementasi Rust

Tanggal: 2026-12-11. Target: `plugins/sket-cnc` (CAM) dan `plugins/stress-test` (FEA).

**Status: dokumentasi hasil reverse-engineering.** Implementasi batch pertama CNC sudah dikerjakan (`post_processor.rs`, `phase1_prep.rs`, validasi `main.rs`, 4 tes regresi); lihat catatan di bawah.

## 1. Batas pembuktian

- **Observasi (shipped artifact, lokal):** installer Fusion 360 yang sedang berjalan di mesin ini, direktori `C:\Users\shint\AppData\Local\Autodesk\webdeploy\production\dad436f0fa7ae4c40cb28318de703cf712be1dc7`. File versi: `fusion_version.txt`. Tidak ada Login/akun yang dipakai; tidak ada koneksi ke layanan Autodesk.
- **Observasi (REA):** `analyze_javascript_application` pada `FremontJsLib/` menghasilkan Evidence `ev_dc850b67dcbd7979cb053415189d8e33f768e7c9bf6fbcd06789e719550f5739` (ringkasan `ev_2bf2f04708a9ec063a526a4afd01cc6d5ef0765993d8444fa033c684dcb94a81`), artifact SHA-256 `c6d69e4acd813feac64c889b33ec3eb8e8b94c7386c9295ed0155b7889ec03ff`: 22 berkas relevan, 18 berkas JS ter-parse, 5.911.779 node AST, 588 findings. Cakupan semantik `partial` (batas heap 2 GiB, timeout 180 s).
- **Observasi (sumber daya bawaan):** 2.890 topik bantuan CAM bahasa Inggris di `NeuCAM/UI/NeuCAMUI/Resources/Help/en-html/`, 34 berkas `CommandDefinitions.xml`, 43 template laporan simulasi di `Simulation/Server/Common/Resources/ReportTemplates/`. Ini adalah sumber daftar fitur paling bisa dipertanggungjawabkan.
- **Gagal/belum:** dekompilasi native tidak menghasilkan bukti. `open_binary` pada `CAMXInterface10.dll` sukses (SHA-256 `1ea3f7dc332a1a5a2e75a1bc420602deefeb89b977811774d418f32953e42b7a`), tetapi `binary_overview` ditolak: Ghidra belum dikonfigurasi (`GHIDRA_INSTALL_DIR` kosong), Hopper tidak didukung di Windows, IDA belum didaftarkan, dan Java yang ada 17 (REA butuh JDK 21+). Jadi **tidak ada klaim algoritma hasil dekompilasi** di bawah.
- **Inferensi:** semua catatan "Cara implementasi Rust" adalah rancangan rekayasa berdasarkan semantik fitur dan struktur plugin kita, bukan kode Fusion yang disalin. Tidak ada aset, string UI, atau biner Fusion yang disalin ke repo.
- **Legal:** EULA Autodesk umumnya membatasi reverse engineering; dokumen ini dipakai untuk riset/interoperabilitas TA, bukan untuk mendistribusikan karya turunan.

## 2. Peta fitur Manufacturing / CAM → `sket-cnc`

Status: **ADA** = sudah ada di kode kita; **SEBAGIAN** = ada tapi terbatas; **GAP** = belum ada.

| Fitur Fusion (bukti topik/help) | Status `sket-cnc` | Cara implementasi di Rust | Prio |
| :-- | :-- | :-- | :-- |
| Setup & WCS: `job_wcsCode`, `job_wcsFormat`, `overrideJobWCS`, `wcs_orientation_axisX`, `wcs_model_point` | SEBAGIAN (`G54` belum konsisten) | Modul `setup.rs`: `WorkCoordinate { origin:[f64;3], axes:[[f64;3];3], code:String }`; terapkan transformasi ke semua toolpath sebelum post; validasi ortogonalitas & determinan; `post_processor` wajib emit `G54` + `G90` + `G21` + `G94`. | P0 |
| Stock/Fixture/Clearance: `additionalStock`, `axialStockToLeave`, `axialFixtureClearance`, `clearanceHeightFromHighest_checkStock`, `bottomHeightFromHighest_checkFixture`, `allowToolOutsideStock` | SEBAGIAN (`safe_z`, `stock_to_leave`) | `stock.rs`: `StockSpec { bounds, material_allowance_axial/radial, fixture: Vec<Aabb>, clearance_height, retract_policy }`. Metode `is_clear(point, tool)` dipakai oleh `sim_engine` dan generator jalur. Stop条件 memakai `max(safe_z, fixture_top + clearance)`. | P0 |
| Tool fisik: `tool`, `holder`, `fluteLength`, `tipRadius`, `cutDirection`, `chamferTipOffset` | ADA (17 pisau + field fisik) | Perluas `ToolSpec` dengan `flute_length_mm`, `shank_diameter_mm`, `holder_clearance_mm`, `tip_radius_mm`; `tool_z_offset` sudah memakai ini untuk gouge check. Tambah validasi `flute_length > pass_depth`. | P1 |
| Pocket/adaptive: `flatOptimizeOpenPockets`, `shallowOptimizeOpenPockets`, `pocket_recognition`, `maximumStepover`, `maximumStepdown`, `fineStepdown`, `doFinishingPasses`, `doMultipleFinishingPasses` | SEBAGIAN (`raster` + `pocket`) | Modul `toolpath/adaptive.rs`: offset polygon berulang dengan **constant engagement** (trochoid/roll-around) alih-alih raster; kontrol `max_stepover`, `max_stepdown`, `finishing_stepdown`, `finishing_overlap`. Hentikan iterasi saat signed area ≤ 0 atau `area_new >= area_prev` (menutup bug osilasi 49×). | P1 |
| Kontur/profile: `contours`, `contourMode`, `alwaysMakeContourRamp`, `doLeadIn`, `doLeadOut`, `leadAngle`, `contactRampAngle` | SEBAGIAN | `toolpath/contour.rs`: `lead_in/out` dengan ramp sudut ≤ 5°, `ramp_len` tidak dipaksa ≥15% sisi, plus segmen cleanup datar di `z_target` sebelum retract (menutup baji kayu). | P0 |
| Pemboran: `peck`, `peckingDepth`, `accumulatedPeckingDepth`, `peckRetract`, `peckingDepthReduction`, `helicalRampDiameter`, `useHelicalLeads`, `holeRecog_*` | SEBAGIAN (`peck`/`helical`) | `toolpath/drill.rs`: pilih mode otomatis — `peck` hanya untuk lubang ≤ tool, `helical` untuk lubang > tool dengan `orbit_r=(D_hole-D_tool)/2`; validasi `diameter_mm > 0`; error bila Ø lubang < Ø bor (jangan diam-diam ganti tool). | P0 |
| 3D surfacing: `cuspHeightStepover`, `doRoughingClearingPass`, `finishingStepover`, `useDegouge`, `gougeAllowance`, `contactRampAngle` | SEBAGIAN (`phase4_surface3d`) | `toolpath/surface3d.rs`: drop-cutter analitik terhadap segitiga (gantikan grid 96×96 tetap); resolusi gouge-check ≤ `radius*0.25`; `stock_to_leave` di-clamp ≥ 0; tier roughing/finishing dengan stepdown. | P1 |
| Multi-axis: `multiAxisMachiningType`, `toolAxisMode`, `tiltTool`, `advancedSwarfSurfaces`, `smoothingDistanceCollisionAvoidance` | GAP | `tool.axis_mode` + `tilt` + 5× transform; `smoothing_distance` untuk transisi sudut. **Tidak direkomendasikan untuk production trial** — UI GRBL kita 3 sumbu. | P3 |
| Verifikasi/simulasi: `simulation_volume`, `showToolpath`, `showToolpathPoints`, `ProcessSimulations_CheckMesh`, `collisionHandling`, `ignoreLinkGouges` | SEBAGIAN (`sim_engine` + WebGL) | `verify/heightfield.rs`: eksekusi G-code/text toolpath ke heightfield `Z_top/Z_bottom`, hitung `removed_volume_pct`, `through_cut`, `rapid_collision`, `shank_gouge`, `spoilboard_hit`; `collision_handling` = `avoid|balanced|balanced_with_excess` dengan `gouge_allowance`. Sudah ada fondasi `sim_engine.rs`. | P1 |
| Nesting/arrange: `arrange_arrangement_type`, `arrange_avoidinterlocking_method` (translasi vs bounding box), `arrange_component_rotation`, `arrange_component_priority_options`, `arrange_ceiling_clearance` | SEBAGIAN (MaxRects) | `nesting/true_shape.rs`: SAT polygon + rotasi 0/90/180/270, priority queue, gap di keempat sisi (menutup bug F-012). Simpan `sheet_index` tiap pass agar file per sheet. | P1 |
| Post-processing: `job_groupPostVars`, `job_wcsCode`, `machine`, `CoordinateSystemCommand` | SEBAGIAN | `post/mod.rs` state machine: dialek GRBL/Mach3/LinuxCNC, modal G/X/Y/Z/F tracking, `M5/M6/M0` saat ganti tool, throughput aman GRBL 80 byte, `M30` untuk Mach3. | P0 |
| Probing: `probe_mode`, `probe_displaySetupWCS`, `probe_check_for_occlusions`, `do_probe_askew_action` | GAP | `probe.rs`: rencanatitik + urutan bidirectional + filter halangan; hasil probing menulis `WorkCoordinate.origin`. Butuh dukungan mesin, jadi P2. | P2 |
| Turning / laser / additive | GAP (di luar scope) | `turning.rs`, `laser.rs`, `additive.rs` terpisah; jangan dicampur ke CAM kayu 3 sumbu. | P3 |

Contoh definisi help yang dipakai: `maximumStepdown_xoxx_1270613749.html` ("maximum distance between consecutive Z-level of passes"), `maximumStepover_xoxx_1811548266.html` ("maximum horizontal stepover... NOT the same as optimal load settings with adaptive roughing"), `collisionHandling_xoxx_3507883148.html` ("how to handle gouges... Avoid gouging / Balanced / Balanced with excess"), `useDegouge_xoxx_3507883148.html`, `job_wcsCode_xxxx.html` ("G-code of the coordinate system that drives the operations"), `simulation_volume_xxxx.html` ("final volume of the stock after running the simulated NC program"), `arrange_avoidinterlocking_method_xxxx.html` ("translational vs bounding box method").

## 3. Peta fitur Simulation → `stress-test`

Bukti: `CommandDefinitions.xml` pada `Simulation/Extensions/{LinearStaticStress,FluidDynamics,InjectionMolding,ThermalSteady,ThermalStress,Shared}` dan `Simulation/UI/{CommonUI,PostProcessingUI,StructuralAttributesUI,ThermalAttributesUI}`, plus 43 report template.

| Fitur Fusion (evidence) | Status `stress-test` | Cara implementasi di Rust | Prio |
| :-- | :-- | :-- | :-- |
| Linear static study (`SimLSSResultsCmd`, `SimFEACSSolveCmd`) | ADA (`contract.rs`, `calculix.rs`) | Pertahankan. Pisahkan `StudyType::LinearStatic` agar solver dispatch bisa diperluas tanpa mengubah field lama (`#[serde(default)]`). | P0 |
| Modal / mass participation (`SimModalResultsCmd`, `SimMassParticipationCommand`) | GAP | `StudyType::Modal { n_modes }`; CalculiX `*FREQUENCY`; hasil: eigenfrequency + effective mass participation per arah. Ekstrak ke `AnalysisResult.modal_modes`. | P1 |
| Buckling (`SimBucklingResultsCmd`) | GAP | `StudyType::Buckling { n_modes }`; `*BUCKLE`; hasil eigenvalue factor + mode shape. | P1 |
| Nonlinear static (`SimNLSSResultsCmd`) | GAP | `StudyType::NonlinearStatic` dengan `*STATIC, NLGEOM`; parameter load increments & convergence; deteksi non-konvergen sebagai `warning`. | P2 |
| Thermal steady/transient + thermal stress (`ThermalSteady`, `ThermalTransient`, `ThermalStress`) | GAP | `StudyType::Thermal{Transient}`; field `temperature_c`, `heat_flux`; coupling ke `*TEMPERATURE` + `*STATIC`. | P2 |
| Fatigue/lifetime (`FatigueStudy.htm`, `FatigueCase.htm`) | SEBAGIAN (`lifetime.rs`) | Perluas `LifetimeOptionsInput` dengan S-N curve per material, mean-stress correction (Goodman), cycle counting (rainflow) dari result history. | P1 |
| Contacts (`SimGlobalExplicitContactsCommand`, `SimExplicitContactsManagerCommand`, `DoraReportTemplates/ContactsTable.htm`) | SEBAGIAN (`joints`) | `ContactPair { master, slave, kind: Bonded|Separation|Sliding, tolerance_mm }`; auto-generate pairs dari proximity; validasi overlapping pairs. | P1 |
| Mesh control (`SimFEACSEditSolveCmd`, `LocalMesh.htm`, `ProcessSimulations_FEAMesh`) | SEBAGIAN (`mesher.rs`) | `MeshControl { region, max_element_mm, curvature_refine, element_order }`; local refinement pada region yang dipilih; statistik elemen per part. | P1 |
| Idealization (`Idealizations/`, `Idealization.htm`) | SEBAGIAN | `Idealization { shells: Vec<FaceId>, beams: Vec<EdgeId> }`; konversi ke elemen shell/beam sebelum meshing. | P2 |
| Constraints & loads (`Constraint.htm`, `Load.htm`, `LoadCase.htm`) | ADA | Tambah `LoadCase` (multi-case) dan kombinasi faktorisasi; `ConstraintInput` perlu tanda sumbu lokal/ref frame. | P1 |
| Results & post-processing (`PostProcessingUI`, `DoraReportTemplates/{Reaction,Result,ResultSummary,SubResult}.htm`, `SimThresholdsCommand`) | SEBAGIAN (`stress_overlay`, `report_store`) | `ResultField` enum (von Mises, principal, displacement, reaction, safety factor) + `LegendSpec` + threshold check; renderer memakai field generic. | P1 |
| Topology/shape optimization (`SimFEACSTopologyOptimizationSolveCmd`, `ShapeOptimization.htm`, `TOStudy.htm`) | GAP | `StudyType::TopologyOpt { volume_fraction, objective }`; iterasi SIMP (density field) di Rust, hasil berupa elemen density → overlay. | P2 |
| Design variations (`SimDesignVariationsUI`) | GAP | `StudyVariation { parameter, values[] }` + job queue; jalankan solver per varian, agregat metric. | P3 |
| Pre-solve check (`SimFEACSPreSolveCheckCmd`, `InjectionMoldingPreSolveCheckCommand`) | SEBAGIAN | Kumpulkan `checks: Vec<Check>` dengan level `info|warning|error`; blokir solve bila `error`, mirip gate di `sket-cnc`. | P0 |

## 4. Urutan implementasi yang disarankan

1. **Gate dulu (P0 kedua plugin):** WCS/`G54`, fixture clearance, tool-change `M5/M0/M3`, validasi angka, pre-solve check. Ini menutup sebagian bug Pass-1/Pass-2 yang masih terbuka.
2. **CAM P1:** adaptive pocket, drill mode selector, contour lead/ramp, drop-cutter 3D, true-shape nesting, sim collision handling.
3. **FEA P1:** `StudyType` enum + modal/buckling + contacts + local mesh + result field generik + fatigue.
4. **Fitur lanjutan (P2/P3):** multi-axis, probing, nonlinear/thermal, topology optimization, design variations.
5. Setiap task: tulis test gagal dulu di `native/backend/src/main.rs` / `tests/stress_solver_tests.rs`, implementasi, jalankan `cargo test`, `ruby tests/...`, `panel_smoke.py`, lalu rebuild RBZ dan pasang di SketchUp.

## 4a. Batch pertama yang sudah diimplementasi

1. **Setup/WCS + post-processor (P0):** semua dialek kini memancarkan `G21 G90 G17 G94 G54`; `G40 G49 G80` untuk Mach3/LinuxCNC; `G0 Z` sebelum ganti tool; `M5` + `M0` untuk GRBL; akhir program `G0 Z{max(safe_z,15)}`, `M5`, `G0 X0 Y0`, `M30`; panis komentar dibatasi 76 karakter agar baris ≤80 byte.
2. **Stock/safe-Z (P0):** validasi Rust menolak `safe_z <= 0.5`, overcut di luar 0–10 mm, tab_count > 200, diameter/RPM tool invalid, ketebalan/qty/koordinat di luar batas.
3. **Nesting (P0/P1):** `split_free_rect` kini memberi `gap_mm` di keempat sisi (menutup kasus `d=0 mm` di `produk-TA.nc`).
4. Verifikasi: `cargo test` 27/27, Ruby 7 runs/58 asersi, `panel_smoke.py` OK; RBZ 21 member SHA-256 `153e85b4…dda6`.

Masih menggantung dari peta ini: adaptive pocket, drill-mode selector, lead/ramp cleanup, drop-cutter 3D, true-shape rotasi, probing, dan seluruh batch FEA.

## 5. Yang belum terjawab

- Algoritma internal Fusion (strategi adaptive trochoid, solver FEA, toleransi kontak) **tidak** diverifikasi lewat dekompilasi karena provider native tidak tersedia. Perlu Ghidra 12.1.x + JDK 21+ atau IDA MCP bila ingin bukti level fungsi.
- Topik bantuan hanya menjelaskan parameter, bukan rumus. Semua detail numerik di atas (sudut ≤5°, gap, resolusi grid, dll.) berasal dari audit plugin kita dan praktik rekayasa, bukan dari Fusion.
- Cakupan REA JS `partial`; 588 findings belum dipetakan satu per satu ke fitur. Bila diperlukan, lanjut dengan `trace_application_feature` pada Evidence `ev_dc850b67…` setelah seed literal ditentukan.
- Tidak ada pengukuran mesin atau uji SketchUp Desktop yang dilakukan untuk dokumen ini.
