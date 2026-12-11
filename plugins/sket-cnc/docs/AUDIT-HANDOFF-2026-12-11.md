# Audit Handoff — plugins/sket-cnc & produk-TA.nc (2026-12-11)

**Status: DISIMPAN SAJA.** Belum ada perbaikan yang dijalankan dari laporan di bawah. Rencana perbaikan dan eksekusi menunggu persetujuan user.

---

## A. Temuan dari tiga audit paralel sesi ini (sebelum laporan user masuk)

Verifikasi saat itu: `cargo test` 13/13, `ruby tests/test_sket_cnc.rb` 5 runs/40 asersi/1 skip, panel smoke OK 1040x720 & 420x520. Verdict: **belum aman untuk produksi**.

### Rust backend (`native/backend/src/`)

- B1 `post_processor.rs:90,94-113` — `M5` saat ganti tool, `current_rpm` tidak di-reset → spindle mati bila RPM sama.
- B2 `phase3_advanced.rs:225-252` + `phase2_cam25d.rs:512-541` — pin 6 mm dibor pakai drill 5 mm → pasak tidak masuk.
- H1 `post_processor.rs:73-87` — Mach3/LinuxCNC belum emit `G94`/`G54`.
- H2 `post_processor.rs:115-127` — gerak pertama `G0 X Y Z` gabungan dari Z tidak diketahui.
- H3 `post_processor.rs:145` — footer hardcode `Z15`, abaikan `safe_z_mm`.
- H4 `phase2_cam25d.rs:208-255` — tab Edge 0 hilang (`i` mulai 1).
- H5 `phase2_cam25d.rs:684-699` + `geom2d.rs:153-163` — lubang Ø6,0–6,5 mm halus hilang tanpa error.
- H6 `phase4_surface3d.rs:154-170` — level roughing terdalam terlewat (~3,9 mm sisa stok).
- H7 `phase4_surface3d.rs:256-261,292-297` — finishing plunge 15 mm penuh per garis raster.
- H8 `model.rs:237-238` + `ui/app.js:117` — `safe_z_mm` negatif/zero diterima.
- H9 `post_processor.rs:104-106` — GRBL ganti tool tanpa `M5`.
- H10 `main.rs:143-152,216-225` + `phase4_surface3d.rs:230,324` — 3D surface mengabaikan `side` bottom.
- M1 `phase3_advanced.rs:107-115` — chamfer setengah lebar diminta.
- M2 `phase2_cam25d.rs:682-726` — fitur tembus dipotong dua kali di job dua sisi.
- M3 `phase2_cam25d.rs:160-166` — loop step tanpa batas.
- M4 `main.rs:365-371` — response file tanpa `flush`/`sync_all`.
- Non-issue: tidak ada panic di jalur produksi; unit konsisten (inch→mm di Ruby, `$INSUNITS=4`, `G21`).

### Layer Ruby (`src/sket_cnc/`)

- B1 `backend.rb:14,41-95` + `dialog_controller.rb:140,158` — CAM/nesting jalan di main thread, timeout keras 60 s → UI freeze + job gagal.
- B2 `model_scanner.rb:40,47-57,61-81,98` + `ecosystem_bridge.rb:121-125` — `scope='auto'` memakai selection apa pun; container yang punya face menghentikan rekursi → daftar potongan salah tanpa peringatan; recursion tak terjaga.
- H3 `model_scanner.rb:101-113` — transform parent/scale hilang.
- H4 `model_scanner.rb:122-126,140-149` — tebal diambil dari sumbu bbox terpendek.
- H5 `exporter.rb:42-60` — nama file hanya berdasarkan `side`, dua entry top saling menimpa; path tidak dibatasi ke folder pilihan.
- H6 `backend.rb:55-56,114-115,76,215` — stderr/stdout dibuang ke `File::NULL`.
- H7 `tool_library.rb:69-78` + `viewport_preview.rb:11-29,68-70` — `abort_operation` tanpa `start_operation`.
- H8 `ecosystem_bridge.rb:121-125` — agent memanggil CAM tanpa `parts` → auto scan diam-diam.
- M9 RBZ stale vs source (16 member, hash lama).
- M10 `package_plugin.py:88-91` — staging directory lama membuat install gagal.
- M11 `dialog_controller.rb:100-110` — JSON parse gagal → promise JS menggantung.
- M12 `dialog_controller.rb:77-98` — observer tidak dipasang ulang saat model aktif ganti.
- M13 `tool_library.rb:43-48` — worker dipanggil hanya untuk default tool saat panel ready.
- L14 cleanup temp/zombie, offset preview 1350 mm, docs klaim "4 lulus" padahal 5 runs.

### UI, test, packaging

- B1 `ui/app.js:354-355,368-380` + `main.rs:230-240,292-302` — safety check `error` tetap mengizinkan ekspor.
- B2 `ui/app.js:117,118,127,137-138,144` — input numerik tidak divalidasi (`safe_z=-10` masuk G-code).
- B3 `ui/app.js:352-355,450-452,421-423,401-403,481-491` — hasil CAM lama/gagal masih bisa diekspor.
- H1 `app.js:73-88,497-513` — tidak ada lock `busy`, double submission.
- H2 `app.js:546-568` + `tool_library.rb:82-108` — tool list lolos validasi.
- H3 `post_processor.rs:104-106` — GRBL multi-tool tanpa `M0`.
- H4 `post_processor.rs:34-38,73-87` — dialek unknown jadi GRBL diam-diam.
- M1 tes hanya happy path; M2 RBZ stale; M3/M4 a11y tab & aria-live; L1/L2/L3 kontras legenda & verifikasi screenshot-only.

### Perubahan yang SUDAH diterapkan dalam sesi ini (sebelum laporan user masuk)

- `native/backend/src/post_processor.rs`: sanitasi komentar (kurung→`[]`, `Ø`→`D`), `G0 Z` lebih dulu sebelum XY, `G4 P3` setelah `M3`, `M5` saat ganti tool GRBL, `current_rpm = 0` saat ganti tool, 3 tes regresi. `cargo test` 16/16 (red-green sudah diverifikasi).
- `src/sket_cnc/ui/icons/sket-cnc-logo.svg` baru (pictogram tebal), dipakai di `index.html` + `style.css`.
- RBZ di-build ulang: 17 member, SHA-256 `90e6b5669fc50ec332faf69f5642eb6a28303b6f521fa157d936b4dee6a59c92`; `docs/VERIFICATION.md` disesuaikan.
- `C:\Users\shint\Downloads\produk-TA-fixed.nc` — 12 komentar dibersihkan, `Ø`→`D`, 675 retract `G0 Z` dipisah, `G4 P3` ditambahkan.

**Catatan untuk perencana:** laporan di bawah mengulang sebagian pekerjaan di atas (F-001/F-002/F-003) dengan acceptance criteria yang lebih ketat (mis. batas 78 byte, `G54`, `M0`, helical retract). Jangan mengerjakan ulang tanpa membandingkan dengan kode saat ini.

---

## B. Laporan audit dari user (verbatim)

Audit Handoff & Fix Specification — plugins/sket-cnc & produk-TA.ncUntuk Agent Pelaksana: Dokumen ini berisi hasil Deep Logic Audit (real_swarm, 5 auditor independen) dan Open Code Review (23/23 file = 100% coverage) terhadap plugin plugins/sket-cnc serta output G-code produk-TA.nc. Jalankan perbaikan secara berurutan dari Phase 1 (P0) → Phase 2 (P1) → Phase 3 (P2/Low), dan pastikan seluruh Pass/Fail Acceptance Tests lulus sebelum selesai.Ringkasan EksekutifVerdict: BELUM AMAN untuk mesin CNC GRBL 1.1 (produk-TA.nc gagal parser di baris 78 dan memiliki risiko tabrakan/part terlempar).
Cakupan Audit:Output G-code: produk-TA.nc (13.891 baris, 489.706 byte, 70 operasi).
Kode sumber: plugins/sket-cnc — 8/8 file Rust (native/backend/src/*.rs) + 15/15 file Ruby/JS/Python (src/, scripts/, tests/).Aturan Kerja Agent:Jangan ubah kontrak API publik yang sudah ada kecuali diminta secara eksplisit di bawah.Tambahkan unit test / regression test di native/backend/src/main.rs dan tests/test_sket_cnc.rb untuk setiap bug P0/P1 yang diperbaiki.Jalankan cargo test, ruby tests/test_sket_cnc.rb, dan python3 tests/panel_smoke.py setelah perubahan selesai.Phase 1 — P0 Critical Fixes (Wajib Pertama)[F-001] Sanitasi Komentar G-code (Kurung Bersarang & Non-ASCII)Severity: P0 | Status: confirmedLokasi:native/backend/src/post_processor.rs:93, 105native/backend/src/phase2_cam25d.rs:71, 632, 671native/backend/src/phase3_advanced.rs:259, 271Bukti di produk-TA.nc: 12 baris kurung bersarang (L78, L394, L710, L1026, L1342, L1568, L1659, L1885, L1976, L3346, L3690, L5060) dan non-ASCII Ø (0xC3 0x98) di L8.Root Cause: Label operasi mengandung (<depth>mm), (Sisi Atas), Ø, dan ° yang langsung diinterpolasi ke dalam (...) tanpa sanitasi. Parser GRBL 1.1 (protocol.c) dan RS274NGC tidak mendukung kurung bersarang sehingga ) pertama menutup komentar dan sisa teks terbaca sebagai G-code ilegal (error:1/error:2). Byte UTF-8 > 0x7F juga masuk rentang realtime command serial GRBL.Instruksi Perbaikan:Buat helper sanitize_comment(s: &str) -> String di post_processor.rs:Ganti ( → [ dan ) → ].Transliterasi Ø/ø → D, ° → deg, × → x, –/— → -.Buang semua byte di luar printable 7-bit ASCII (0x20..=0x7E), serta larang karakter kontrol GRBL (?, !, ~) di dalam komentar.Potong panjang total baris komentar (termasuk (...)) maksimal 78 byte agar aman dari batas buffer 80-byte GRBL.Terapkan sanitize_comment pada semua writeln!(out, "(...)") di post_processor.rs.Pass/Fail Test:Generate G-code dengan nama part "Panel (A) Ø10°", pocket, drill, V-carve, dan double-sided pin.PASS jika 0 baris memiliki count('(') > 1, count(')') > 1, byte > 127, atau panjang > 78 byte.[F-002] Urutan Safe-Z Awal, Larangan G0 3-Sumbu Gabungan, Retract Bor Helical, & Jeda Spin-Up G4Severity: P0 | Status: confirmedLokasi:native/backend/src/post_processor.rs:73-88, 115-133, 145native/backend/src/phase2_cam25d.rs:506-511Bukti di produk-TA.nc: L10-L11 (M3 S15000 langsung G0 X544.170 Y675.808 Z5.000 tanpa retract Z awal & tanpa G4), L77 (G0 X543.740 Y675.808 Z5.000 dari Z-8.790), L13888 (footer hardcode G0 Z15.000).Root Cause:Header tidak menaikkan Z sebelum gerak XY pertama.Transisi rapid memancarkan G0 X Y Z dalam 1 blok (gerak diagonal 3-sumbu).build_drill_segments (phase2_cam25d.rs:506) melakukan rapid diagonal dari dinding lubang (prev) ke [center[0], center[1], safe_z] saat masih di kedalaman -depth_mm.Tidak ada G4 P<sec> setelah M3 S....Footer meng-hardcode G0 Z15.000 tanpa membaca safe_z_mm (berbahaya jika safe_z_mm > 15.0).Instruksi Perbaikan:Oper safe_z_mm ke render_side di post_processor.rs.Emit preamble standar (G21, G90, G17, G94, G40, G49, G80, G54) diikuti G0 Z{safe_z:.3} sebelum gerak XY pertama.Setelah setiap M3 S..., emit jeda spin-up (mis. G4 P3.0 untuk GRBL/LinuxCNC; sesuaikan satuan dwell untuk Mach3 bila perlu).Pisahkan setiap rapid G0: saat naik/pindah fitur, selalu G0 Z{safe_z:.3} dulu → G0 X{x:.3} Y{y:.3} → baru turun G0 Z{approach:.3} (jangan pernah ubah XY dan Z dalam satu baris G0).Di phase2_cam25d.rs:506-511, sebelum retract dari lubang helical, emit gerak G1 ke [center[0], center[1], -depth_mm] untuk melepas kontak dinding, baru G0 Z{safe_z:.3} vertikal murni.Di footer (post_processor.rs:145), gunakan let park_z = safe_z.max(15.0); sebelum M5, G0 X0.000 Y0.000, dan M30.Pass/Fail Test:PASS jika: (a) perintah gerak pertama setelah header adalah G0 Z... tanpa X/Y; (b) 0 baris G0 mengubah Z sekaligus X/Y; (c) setiap M3 diikuti G4 P>=1.0 sebelum G1; (d) footer retract Z >= safe_z_mm.[F-003] Protokol Ganti Mata Pisau Multi-Tool (GRBL Silent Swap & Mach3/LinuxCNC Dead-Spindle Plunge)Severity: P0 | Status: confirmedLokasi: native/backend/src/post_processor.rs:94-113Root Cause:Pada machine == "grbl", pergantian tool hanya menulis komentar (Ganti Mata Pisau T...) tanpa M5, tanpa retract Z, dan tanpa M0 pause → mesin terus jalan memakai mata pisau lama.Pada mach3 dan linuxcnc, M5 mematikan spindle tetapi variabel current_rpm tidak di-reset ke 0. Jika tool berikutnya memakai RPM yang sama (mis. endmill_3, ball_6, vbit_90_12 sama-sama 16000 RPM), kondisi if current_rpm != pass.spindle_rpm bernilai false sehingga M3 tidak pernah dikirim ulang → pisau menusuk kayu dalam kondisi spindle mati (0 RPM).Instruksi Perbaikan:Pada setiap pergantian tool (current_tool != Some(pass.tool_number)):Jika bukan tool pertama (atau selalu sebelum ganti), naikkan Z ke tinggi aman (G0 Z{tool_change_z:.3}).Reset current_rpm = 0; agar M3 S... + G4 P... selalu dipancarkan ulang.Untuk grbl: emit M5, G0 Z{tool_change_z:.3}, komentar ter-sanitasi, dan M0 (atau sediakan opsi split 1 file .nc per tool).Untuk mach3: M5 → G0 Z... → T{} M6.Untuk linuxcnc: M5 → G0 Z... → T{} M6 G43.Pass/Fail Test:Buat job 2 tool dengan RPM identik (endmill_3 16000 RPM → vbit_90_12 16000 RPM) untuk target grbl, mach3, linuxcnc.PASS jika semua target memancarkan urutan: G0 Z... → M5 → (M0 / T# M6) → M3 S16000 → G4 P....[F-004] Bug Holding Tabs (Edge 0 Hilang, Terpotong Pass Sebelumnya, Putus di Sudut) & 34 Lubang Dalam Tanpa TabSeverity: P0 | Status: confirmedLokasi:native/backend/src/phase2_cam25d.rs:216-265 (tab generation)native/backend/src/phase2_cam25d.rs (inner cutout / Lubang Dalam generation)Bukti di produk-TA.nc: 34/34 Lubang Dalam (L5404–L9911) punya 0 tab; 25 zero-XY plunge-bounce di sudut memutus tab (L11771–L11803, L13834–L13886); 24 tab punya panjang toolpath ≤ 6 mm (0 mm kayu tersisa); 2 tabrakan kerf langsung (PK#8↔PK#20, PK#13↔PK#14).Root Cause:Edge 0 (closed_poly[0] -> closed_poly[1]) di-emit di luar loop pengecekan tab_intervals → Tab #1 selalu hilang pada bentuk persegi panjang.Lompatan tab hanya aktif saat is_final (p_idx + 1 == passes.len()). Jika tab_height_mm > pass_depth_mm, pass sebelum terakhir memotong habis bagian atas tab.State in_tab tidak dipertahankan lintas vertex poligon: setiap akhir segmen memaksa plunge ke Z_full lalu langsung naik lagi ke tab_z di titik yang sama (memutus tab).Lebar tab toolpath tidak mengompensasi diameter pisau (physical_width = tp_len - tool_diameter), sehingga tab ≤ 6 mm terhapus habis oleh pisau 6 mm.Lubang Dalam tembus tidak diberi opsi pocket-clear (untuk lubang kecil) atau tab (untuk potongan besar seperti 198×360 mm).Instruksi Perbaikan:Aktifkan pemotongan/lompatan tab pada setiap Z-pass di mana z_target < tab_z (clamp ke tab_z), dengan tab_z = (-piece_thickness + tab_height).min(0.0) agar overcut_mm tidak memakan tinggi tab.Sertakan Edge 0 dalam loop tab (0..n) dan pertahankan state in_tab lintas vertex (hanya plunge saat transisi in_tab: true -> false).Konversi lebar tab fisik ke panjang toolpath: effective_tab_width = requested_tab_width + tool.diameter_mm, dan batasi/kurangi jumlah tab pada keliling kecil agar total_tab_len <= 0.35 * perimeter.Untuk Lubang Dalam: jadikan pocket-clear otomatis jika dimensi slug < 30–50 mm, atau tambahkan tab pada slug besar.Validasi gap_mm nesting: pastikan jarak antar-part minimal tool_diameter + 2.0 mm (atau beri warning keras jika < tool_diameter agar kerf tidak saling memotong tab tetangga).Pass/Fail Test:Profile persegi 600×400×18 mm (tab_count = 4, tab_height = 4.0, pass_depth = 2.0, tool_dia = 6.0).PASS jika: tepat 4 tab fisik utuh (termasuk Edge 0), 0 gerak vertikal bolak-balik di XY identik, 0 segmen di bawah tab_z di dalam interval tab pada semua Z-pass, dan full_depth_xy / perimeter >= 0.50.[F-005] Osilasi Tak Terbatas Offset Poligon (49× Loop), Bow-Tie Self-Intersection, Dogbone Rusak, & Wall Pass Raster $O(k^2)$Severity: P0 | Status: confirmedLokasi:native/backend/src/geom2d.rs:111-166native/backend/src/phase1_prep.rs:83-116, 217-235native/backend/src/phase2_cam25d.rs:354-398Bukti di produk-TA.nc: skpAE6E (L1976–L5403) mengulang 49 loop identik per level Z (3.428 baris = 24,7% file); L1345–L1355 membentuk bow-tie berpotongan sendiri.Root Cause:offset_polygon memakai miter offset naif tanpa clipping atau deteksi pembalikan signed area → saat stepover melebihi setengah lebar kantong, poligon terbalik dan mengembang balik ke ukuran awal, berosilasi sampai batas iterasi (~50).apply_corner_reliefs menyisipkan takik V (0.95r, padahal matematisnya $r(\sqrt{2}-1) \approx 0.414r$) pada poligon mentah sebelum offset masuk → garis offset saling silang. Selain itu shift_instance_to_origin (phase1_prep.rs:217-235) hanya menggeser outline dengan -o_min tanpa menggeser through_holes, pockets, drills, dan v_carve_contours.Raster pocket (phase2_cam25d.rs:354-398) memanggil build_profile_segments(&wall_loop, -z, ...) di dalam for &z in &passes → menghasilkan $1+2+\dots+k = O(k^2)$ wall pass (mayoritas potong angin).Instruksi Perbaikan:Di geom2d.rs, gunakan polygon clipping (atau minimal cek signed_area + deteksi & potong self-intersection), dan hentikan iterasi pocket segera jika signed_area <= 0, area_new >= area_prev, atau bounding box terlalu sempit.Terapkan dogbone/T-bone langsung pada toolpath hasil offset (geser pusat pisau sepanjang bisektor sebesar $r(\sqrt{2}-1)$), dan pastikan shift_instance_to_origin menggeser semua child feature dengan -o_min.Di raster pocket (phase2_cam25d.rs:385), emit 1 loop wall cleanup pada kedalaman z saat ini (bukan memanggil build_profile_segments dari atas lagi).Pass/Fail Test:Uji pocket 3×4 mm (pisau 6 mm), pocket 80×40 mm dengan dogbone, dan raster pocket 5 Z-level.PASS jika duplicate_loops == 0, self_intersections == 0, dan wall loop raster hanya dilintasi 5× (bukan 15×).[F-006] Bug model_scanner.rb: Pocket Buntu Jadi Tembus, Sisi Bawah Terbalik, Dinding Vertikal Picu 3D, & Transformasi Parent/Skala t[15] HilangSeverity: P0 | Status: confirmedLokasi: src/sket_cnc/model_scanner.rb:51-114, 140-230Root Cause:Baris 165-179 menganggap semua inner loop pada primary_face sebagai lubang tembus (through_holes / depth_mm => thickness_mm). Di SketchUp, pocket/bor buntu hasil Push/Pull pasti membuat inner loop di face atas → diekspor ganda sebagai potong tembus DAN pocket buntu.Baris 185-209 tidak mengecek tanda face.normal[thick_axis] dan selalu hardcode 'side' => 'top' dengan depth_mm = top_val - z_local → pocket sisi bawah diekspor sebagai pocket sisi atas dengan kedalaman terbalik (thickness - actual_depth).Baris 144-148 & 212 memasukkan semua face dengan |normal[thick_axis]| <= 0.96 ke sloped_faces, termasuk 4 dinding samping vertikal (|nz| == 0.0) → setiap papan datar persegi memicu has_3d_surface: true dan mengirim surface_triangles yang membengkakkan payload IPC.nested_leaf_parts (61-81) tidak mengalikan parent_tr * child.transformation, dan extract_part (101-106) menghitung skala tanpa membagi komponen homogen t[15] (Geom::Transformation.scaling(s) menaruh 1/s di t[15]).Instruksi Perbaikan:Akumulasi transformasi dunia (world_tr = parent_tr * entity.transformation) selama rekursi nested_leaf_parts; hitung skala akurat dengan membagi t[15] (atau transformasikan titik lokal langsung dengan world_tr ke ruang dunia sebelum proyeksi mm).Klasifikasi inner loop pada primary_face hanya sebagai through-cut jika memang tembus hingga bottom_face (tidak memiliki lantai/pocket face di kedalaman intermediate pada footprint XY yang sama).Cek face.normal.to_a[thick_axis] (dengan memperhitungkan determinan refleksi): normal positif → 'side' => 'top', depth = top_val - z_local; normal negatif → 'side' => 'bottom', depth = z_local - bot_val.Kecualikan dinding vertikal dari sloped_faces / deteksi 3D: gunakan 0.04 < nz.abs && nz.abs < 0.92.Pass/Fail Test:Tambah test di tests/test_sket_cnc.rb dengan: (a) papan datar dengan dinding vertikal & pocket buntu Push/Pull, (b) pocket sisi bawah (normal: [0,0,-1], z=6mm di papan 18mm), (c) part di dalam parent group berskala 2× (t[15] = 0.5).PASS jika has_3d_surface == false, pocket buntu tidak masuk through_holes, pocket bawah memiliki side == 'bottom' & depth_mm == 6.0, dan dimensi scaled part akurat 2×.Phase 2 — P1 High Fixes[F-007] Nesting Campur Ketebalan, Multi-Sheet Digabung 1 File, Pin Registrasi Dibor Ulang di Sisi Bawah, & Rotasi 3DSeverity: P1 | Status: confirmedLokasi:native/backend/src/phase1_prep.rs:466-561native/backend/src/post_processor.rs:25-54 & native/backend/src/main.rs:104-228native/backend/src/phase3_advanced.rs:231-252native/backend/src/phase4_surface3d.rs:73-86, 346-350Bukti di produk-TA.nc: Ketebalan 18 mm (-18.30), 11 mm (-11.30), dan 9 mm (-9.301) tercampur dalam satu papan, plus 4 pasang pocket duplikat di XY identik (L1342/L1568, L1659/L1885, L1976/L3346, L3690/L5060).Instruksi Perbaikan:Kelompokkan part berdasarkan thickness_mm (kuantisasi 0.1 mm) sebelum nest_parts agar tiap sheet hanya berisi 1 ketebalan material.Deduplikasi pocket dengan footprint XY tumpang tindih (IoU > 0.95) — pertahankan yang terdalam atau urutkan dangkal→dalam bila bertingkat.Di post_processor.rs & main.rs, kelompokkan GcodeOutput per (sheet_index, side) dengan filename_hint unik ({proj}_sheet{N}_{side}.nc).Di phase3_advanced.rs:243-251, jangan emit bot_pin_pass ke G-code sisi bawah (pin hanya dibor sekali dari sisi atas ke papan+spoilboard).Di phase4_surface3d.rs:73-86, terapkan rotasi 90° yang sama seperti rotate_poly_90_cw_shifted pada surface_triangles saat piece.rotated == true; di baris 346-350, inisialisasi ketebalan simulasi dari sheet.pieces (bukan hardcode 18.0).Pass/Fail Test:Nest part 18 mm + 6 mm → sheets.len() == 2; multi-sheet → gcode_files.len() >= 2; double-sided bottom G-code → 0 registration_pin; 3D rotated part → semua titik XY berada di dalam bbox part hasil rotasi.[F-008] DOM XSS di ui/app.js, Jebakan Falsy || 0 Overcut, & Overwrite/Akhiran Ganda di exporter.rbSeverity: P1 | Status: confirmedLokasi:src/sket_cnc/ui/app.js:94-118, 167-180src/sket_cnc/dialog_controller.rb:167-186src/sket_cnc/exporter.rb:42-61Instruksi Perbaikan:Di ui/app.js:167-180, bangun elemen DOM renderParts() memakai document.createElement + setAttribute('aria-label', ...) — jangan interpolasi ${p.name} ke innerHTML.Di ui/app.js:94-118, ganti Number(el(...).value) || fallback dengan helper numOr(val, fallback) berbasis val !== '' && Number.isFinite(Number(val)) agar nilai eksplisit 0 pada overcut_mm, gap_mm, dan border_margin_mm tetap terkirim 0.Di dialog_controller.rb:167-186 & exporter.rb:42-61: batasi ekstensi file export G-code ke .nc/.tap/.ngc/.gcode; gunakan filename_hint unik (per sheet/sisi) agar file bersisi sama tidak saling menimpa dan akhiran _sisi_atas tidak digandakan (meja_sisi_atas_sisi_atas.nc); raise error jika semua content kosong.Pass/Fail Test:Di panel_smoke.py: injeksi p.name = '"><img src=x onerror=window.__xss=1>' → PASS jika window.__xss === undefined; set #ops-overcut ke "0" → PASS jika request mengirim overcut_mm === 0.[F-009] Fisika Potong (Chip Load Rendah, Ramp 47°–76°, Air-Cut Plunge 97,8%, Default Drill 10.000 RPM)Severity: P1 | Status: confirmed (perhitungan & kode) / indication (dampak fisik)Lokasi:native/backend/src/phase2_cam25d.rs:83-95, 354-442, 460-515src/sket_cnc/tool_library.rb:28-30Instruksi Perbaikan:Turunkan default drill_5 RPM dari 10000 ke 2500–3000 RPM di Rust dan Ruby.Sesuaikan default endmill_6 agar chip load 2-flute mencapai >= 0.08–0.12 mm/tooth (mis. feed = 2400–3000 mm/min pada 15000 RPM, atau turunkan RPM ke 10000–12000).Batasi sudut helix/ramp maksimum <= 5° (di produk-TA.nc saat ini 47.3°–76.2° pada F1400).Untuk pocket: gunakan stay-down linking antar-ring sebidang, atau lakukan rapid G0 Z{cleared_z + 0.5} sebelum beralih ke G1 F{plunge} agar tidak membuang ~15 menit air-cut plunge dari Z5.Pass/Fail Test:PASS jika max(ramp_angle) <= 5.0°, drill_5.spindle_rpm <= 3500, dan jarak plunge G1 di atas cleared_z + 1.0 mm adalah 0 mm.Phase 3 — P2 / Medium & Low Fixes[F-010] Bloat Modal G-code (54%), M30, Label Unik, & Estimasi WaktuLokasi: native/backend/src/post_processor.rs, native/backend/src/main.rs:247-259Perbaikan:Lacak state modal {G, X, Y, Z, F} di post_processor.rs dan hanya cetak kata yang berubah (menghemat ~54% ukuran file & mencegah GRBL planner buffer starvation).Ganti M2 di akhir file menjadi M30.Naikkan indeks instance part (#1, #2, ...) alih-alih hardcode #1 pada semua Potong Keliling dan tambah indeks pada Lubang Dalam.Snap kedalaman Z dari SketchUp ke 0.01 mm (hilangkan drift -18.302 / -9.301), cetak min_z header akurat 3 desimal, dan hitung jarak G0 inter-segmen dalam estimasi waktu (main.rs:247-259).[F-011] Reliabilitas Ruby/JS, Error Handling, & Blind Spot Testsrc/sket_cnc/backend.rb:41-95: Panggil Process.waitpid(pid) setelah Process.kill('KILL', pid) saat timeout agar worker.exe tidak terkunci di Windows dan temp dir tidak bocor; pisahkan rescue launch error (backend_launch_failed) dari invalid_response; pertimbangkan pakai API async Backend.start/status agar UI SketchUp tidak freeze, dan jalankan binary dari path instalasi read-only tanpa menyalin .exe setiap kali dipanggil.src/sket_cnc/dialog_controller.rb:140-177 & src/sket_cnc/ui/app.js:391-399: Reset @last_nest = nil dan @last_cam = nil saat scan_parts/on_reload, serta disable ulang tombol #export-dxf-btn, #save-gcode-btn, #preview-su-btn di UI saat re-scan agar tidak mengekspor model sebelumnya.src/sket_cnc/ecosystem_bridge.rb:41-141: Tambahkan KeyError pada blok rescue di tool(), guard model.nil? di generate_cam, dan daftarkan parameter tools di schema parameters:.src/sket_cnc/viewport_preview.rb:26-70: Hitung offset X dinamis berdasarkan lebar sheet aktual (bukan hardcode 1350.0 vs 1400.0 yang saling tumpang tindih), dan hanya panggil model.abort_operation jika start_operation sudah dipanggil.src/sket_cnc/tool_library.rb:69-101 & src/sket_cnc/ui/app.js:246-589: Guard abort_operation hanya setelah start_operation; tolak Float::NAN (.finite?) dan v_angle_deg <= 0 untuk v_bit; jangan hardcode flutes: 2 saat edit tool dan jangan mutasi v_angle_deg: 0 → 90 di fillToolForm; tampilkan peringatan di init() bila ready.backend tidak tersedia.tests/test_sket_cnc.rb:115-339 & native/backend/src/main.rs: Set g.parent_entities = self pada stub Entities#add_group; lengkapi fixture dengan dinding vertikal & pocket buntu Push/Pull; tambahkan G-code Safety Linter di Cargo test yang memvalidasi seluruh aturan F-001 s.d. F-010 secara otomatis pada setiap cargo test.Checklist Verifikasi Akhir (Master Acceptance Gate)[ ] cargo test lulus (termasuk G-code Safety Linter baru untuk target grbl, mach3, linuxcnc).[ ] ruby tests/test_sket_cnc.rb lulus (termasuk uji blind pocket, bottom pocket, vertical walls, scaled parent t[15], dan ViewportPreview.clear).[ ] python3 tests/panel_smoke.py lulus (termasuk uji DOM XSS & input overcut_mm = 0).[ ] File .nc hasil generate ulang lolos semua cek: 0 kurung bersarang, 0 non-ASCII, 0 G0 3-sumbu gabungan, G0 Z awal + G4 spin-up ada, multi-tool punya M5+M0/M6+M3, 0 loop pocket duplikat, 0 tab terputus di sudut, dan 1 ketebalan per sheet.

---

## C. Laporan audit ulang — lampiran user (11 Desember 2026, verbatim)

**Status: juga hanya disimpan.** Baseline `20cacd3`; 10 temuan (2 lama bertahan, 8 baru). Tumpang tindih dengan laporan sebelumnya: F01≈UI-B1, F02≈F-007, F03≈F-003/H9, F04≈H3/F-002, F06≈H5/F-002, F07≈H10/F-007, F08≈UI-B3, F09≈F-006, F10≈Ruby-B1. **F05 (ID pisau tidak valid jatuh ke `endmill_3`) adalah temuan baru** yang belum ada di dua laporan sebelumnya.

# Audit ulang Sket CNC

**Tahan pemakaian G-code di mesin.** 10 temuan: 2 lama bertahan, 8 baru. Delapan didukung uji lokal, dua analisis kode.

**Baseline:** [`Luciansvon/Plugin-MCP-Sket` · `20cacd3`](https://github.com/Luciansvon/Plugin-MCP-Sket/commit/20cacd356f3be9c83c19fe94f04248f8ba9b6946) · `plugins/sket-cnc` · 11 Desember 2026. Satu reviewer, tiga perspektif: geometri, alur kerja, keluaran. Repo tidak diubah; mesin tidak dijalankan.

## Temuan dan syarat lulus

| ID | Temuan | Bukti dan hasil uji | Syarat lulus setelah perbaikan |
|---|---|---|---|
| F01 · P1 · Lama | **Error tidak memblokir ekspor.** | [Rust](https://github.com/Luciansvon/Plugin-MCP-Sket/blob/20cacd356f3be9c83c19fe94f04248f8ba9b6946/plugins/sket-cnc/native/backend/src/main.rs#L230-L240) menandai papan tidak muat sebagai error, tetapi [tetap membuat keluaran](https://github.com/Luciansvon/Plugin-MCP-Sket/blob/20cacd356f3be9c83c19fe94f04248f8ba9b6946/plugins/sket-cnc/native/backend/src/main.rs#L289-L300). Fixture: 1 papan tak muat, 1 file tetap tersedia. [Panel](https://github.com/Luciansvon/Plugin-MCP-Sket/blob/20cacd356f3be9c83c19fe94f04248f8ba9b6946/plugins/sket-cnc/src/sket_cnc/ui/app.js#L352-L379) juga membiarkan Simpan aktif pada stub. | Error menghentikan ekspor di panel **dan** Ruby, termasuk saat masih ada hasil sebelumnya. |
| F02 · P1 · Lama | **Jalur beberapa lembar masuk satu file per sisi.** | [Postprocessor](https://github.com/Luciansvon/Plugin-MCP-Sket/blob/20cacd356f3be9c83c19fe94f04248f8ba9b6946/plugins/sket-cnc/native/backend/src/post_processor.rs#L11-L44) hanya mengelompokkan sisi. Fixture: 2 lembar, 1 file; [simulasi](https://github.com/Luciansvon/Plugin-MCP-Sket/blob/20cacd356f3be9c83c19fe94f04248f8ba9b6946/plugins/sket-cnc/native/backend/src/main.rs#L272-L276) hanya lembar pertama. | File, label, preview, dan simulasi terpisah per lembar dan sisi. |
| F03 · P1 · Baru | **GRBL lanjut saat seharusnya ganti pisau.** | [Cabang GRBL](https://github.com/Luciansvon/Plugin-MCP-Sket/blob/20cacd356f3be9c83c19fe94f04248f8ba9b6946/plugins/sket-cnc/native/backend/src/post_processor.rs#L89-L113) menulis komentar saja. Fixture dua mata pisau: tidak ada perintah jeda atau ganti alat di keluaran. | Pisahkan job per alat atau wajibkan alur pergantian yang didukung pengendali sebelum ekspor diizinkan. |
| F04 · P1 · Baru | **Gerak pulang tidak menghormati tinggi aman job.** | [Penutup program](https://github.com/Luciansvon/Plugin-MCP-Sket/blob/20cacd356f3be9c83c19fe94f04248f8ba9b6946/plugins/sket-cnc/native/backend/src/post_processor.rs#L145-L151) memakai 15 mm tetap. Fixture dengan tinggi aman 20 mm: output turun ke 15 mm sebelum gerak XY. | Pemeriksaan keluaran menolak gerak pulang di bawah batas aman job. |
| F05 · P1 · Baru | **ID pisau salah diam-diam memakai pisau lain.** | [Resolusi alat](https://github.com/Luciansvon/Plugin-MCP-Sket/blob/20cacd356f3be9c83c19fe94f04248f8ba9b6946/plugins/sket-cnc/native/backend/src/phase2_cam25d.rs#L139-L156): ID tidak dikenal berubah menjadi `endmill_3` pada fixture. | ID tidak valid menghasilkan error spesifik dan nol keluaran siap pakai. |
| F06 · P1 · Baru | **Lubang lebih kecil dari pisau tetap diproses.** | [Generator bor](https://github.com/Luciansvon/Plugin-MCP-Sket/blob/20cacd356f3be9c83c19fe94f04248f8ba9b6946/plugins/sket-cnc/native/backend/src/phase2_cam25d.rs#L597-L624) memperingatkan tetapi lanjut. Fixture Ø2 mm tetap punya operasi bor. | Tidak ada jalur untuk diameter yang mustahil; minta ganti alat. |
| F07 · P1 · Baru | **Pahat 3D tidak ikut rotasi nesting.** | [Kontur 2D diputar](https://github.com/Luciansvon/Plugin-MCP-Sket/blob/20cacd356f3be9c83c19fe94f04248f8ba9b6946/plugins/sket-cnc/native/backend/src/phase1_prep.rs#L238-L252); [mesh 3D hanya ditranslasi](https://github.com/Luciansvon/Plugin-MCP-Sket/blob/20cacd356f3be9c83c19fe94f04248f8ba9b6946/plugins/sket-cnc/native/backend/src/phase4_surface3d.rs#L54-L94). Fixture relief asimetris: footprint sama, tapi jalur auto-rotasi berbeda dari geometri yang diputar manual. | Kedua representasi identik dalam batas toleransi geometri yang ditetapkan. |
| F08 · P1 · Baru | **Hasil CAM lama tetap dapat diekspor setelah input berubah.** | [Ekspor memakai hasil cache](https://github.com/Luciansvon/Plugin-MCP-Sket/blob/20cacd356f3be9c83c19fe94f04248f8ba9b6946/plugins/sket-cnc/src/sket_cnc/ui/app.js#L481-L486); [event panel](https://github.com/Luciansvon/Plugin-MCP-Sket/blob/20cacd356f3be9c83c19fe94f04248f8ba9b6946/plugins/sket-cnc/src/sket_cnc/ui/app.js#L507-L516) tidak membatalkan hasil saat tinggi aman berubah. Stub masih mengirim hasil lama. | Setiap perubahan input CAM menandai hasil kedaluwarsa; hitung ulang sebelum simpan. |
| F09 · P1 provisional · Baru | **Bukaan lubang buntu dapat dibaca sebagai tembus.** | [Scanner](https://github.com/Luciansvon/Plugin-MCP-Sket/blob/20cacd356f3be9c83c19fe94f04248f8ba9b6946/plugins/sket-cnc/src/sket_cnc/model_scanner.rb#L157-L207) memberi kedalaman setebal panel pada loop bundar muka utama tanpa memeriksa dasar; permukaan bawah lubang dianalisis terpisah. Bukti statis, belum diuji di SketchUp. | Model referensi lubang buntu dan tembus menghasilkan masing-masing satu fitur dengan kedalaman terukur. |
| F10 · P2 · Baru | **Perhitungan panel menunggu proses secara sinkron.** | [Callback](https://github.com/Luciansvon/Plugin-MCP-Sket/blob/20cacd356f3be9c83c19fe94f04248f8ba9b6946/plugins/sket-cnc/src/sket_cnc/dialog_controller.rb#L133-L159) memanggil [loop tunggu backend](https://github.com/Luciansvon/Plugin-MCP-Sket/blob/20cacd356f3be9c83c19fe94f04248f8ba9b6946/plugins/sket-cnc/src/sket_cnc/backend.rb#L41-L74). Risiko panel tidak responsif belum diukur di SketchUp. | Uji job lambat: UI tetap merespons, status tampil, dan pengguna bisa membatalkan. |

**Arti prioritas:** P1 perlu ditutup sebelum alur terkait dipakai produksi; P2 mengganggu operasional. Tier F09 provisional sampai fixture SketchUp membuktikan jalur lengkap scan → CAM.

## Verifikasi dan cakupan

- **Open Code Review v1.14.11:** `delegate preview` dan `delegate rule` sukses pada snapshot lokal, baseline kosong. Terbaca 29/34 file, 7 grup aturan; pengecualian CLI: 2 Markdown, 1 lockfile, 2 ikon. README dan catatan uji dibaca terpisah. Review temuan dikerjakan oleh reviewer, bukan API model OCR.
- **Logic Auditor:** telusur penyebab, pisahkan bukti kode, uji lokal, dan risiko fisik. **ECC `verification-loop`:** build/test/lint dibedakan dari kelulusan target. **Superpowers:** pembanding geometri dan uji ulang sebelum klaim.
- **Lulus:** build Rust terkunci; 13/13 unit test Rust; cek sintaks JS. Fixture tambahan menegaskan F01–F08 lewat biner Rust atau stub JavaScript. Ini uji diagnosis, bukan bukti perbaikan.
- **Belum lulus verifikasi target:** Ruby/HtmlDialog native, paket Windows RBZ, pascaprosesor di pengendali fisik, dan pengukuran mesin. Smoke test Chromium terblokir: biner browser tidak tersedia.
- Cakupan: scan, nesting, CAM 2,5D/3D, preview, bridge, ekspor. Bukan verifikasi semua cabang atau sertifikasi CNC.

**Urutan kerja:** kunci ekspor dan pisahkan job → perbaiki aturan alat dan tinggi aman → perbaiki geometri dan hasil basi → ulangi regresi di salinan uji, lalu verifikasi di SketchUp sebelum mempertimbangkan uji target yang diawasi.

Rujukan metode: [OCR delegate](https://github.com/alibaba/open-code-review/tree/v1.14.11/skills/open-code-review-delegate) · [Logic Auditor](https://github.com/Luciansvon/Logic-auditor-skill) · [ECC verification-loop](https://github.com/affaan-m/ECC/tree/main/skills/verification-loop) · [Superpowers verification](https://github.com/obra/superpowers/tree/main/skills/verification-before-completion).

---

## D. Permintaan fitur tambahan dari user (11 Desember 2026)

**Status: dicatat saja. Belum dikerjakan, belum dibuatkan plan — menunggu acc.**

- Permintaan: **fitur simulasi pemotongan seperti ArtCAM/Fusion** (playback jalur pahat + material tersisa + deteksi benturan/gouge), bukan sekadar pratinjau statis.
- Yang sudah ada sekarang: `ui/app.js:308-343` menggambar jalur di canvas 2D; `ui/app.js:320-330` menampilkan `simulation.depths_mm` dari `SimulationGrid` (`phase4_surface3d.rs`) berupa peta kikisan statis, plus ringkasan `removed_volume_pct` di `app.js:359`. Ini **bukan** simulasi playback.
- Feasibility awal: **bisa** dengan stack yang ada. Rust sudah punya grid kedalaman/material; tinggal tambah inverter G-code/toolpath → state per frame, bentuk pahat, dan deteksi tabrakan; UI bisa pakai canvas 2D yang sudah ada (top-down + proyeksi isometrik) tanpa dependensi baru.three.js/WebGL hanya perlu jika mau orbit 3D interaktif.
- Catatan untuk perencana: ini fitur baru, **jangan digabung dengan perbaikan bug** dalam satu batch; urutannya tetap P0 → P1 → P2 → fitur, dan verifikasi di SketchUp/RBZ sebelum uji mesin.

---

## E. Audit Pass-2 — Hidden Bugs `F-012`…`F-028` (lampiran user, verbatim)

**Status: juga hanya disimpan.** 17 kelompok / 28+ bug, diklaim 100% baru di luar Pass-1. Tumpang tindih yang perlu dicek saat menyusun plan: F-015≈B2/F-007 (pin 5 vs 6 mm), F-020≈H5/F-006 (lubang < pisau) + F-005 (ID tool invalid), F-021≈UI-B2/H8 (safe_z negatif), F-022≈M1 (chamfer), F-025≈UI-B1/F-008 (error tak blokir ekspor), F-028≈M12/M10 (observer & staging). **Benar-benar baru antara lain**: F-012 (gap nesting 0 mm), F-013 (OOM/overflow), F-014 (pin tidak flip-invariant), F-016 (off-by-one roughing), F-017 (arbitrary file write), F-018 (ramp), F-019 (t-bone terbalik), F-023 (grid 96×96 matikan kompensasi bola), F-024 (stored XSS tools_json), F-026/27 (simulate_stock hang, qty=0/DXF).

# Audit Handoff Pass-2 — Hidden Bugs (`F-012` s.d. `F-028`) — `plugins/sket-cnc`

> **Untuk Agent Pelaksana:** Ini adalah laporan **Pass-2 Deep Hidden-Bug Hunt** (kombinasi **Logic Auditor Deep** `real_swarm` 3 hunter paralel + **ECC Security & Coding Standards** + **Superpowers Systematic Debugging & Boundary Tracing** + **Open Code Review**). Seluruh **17 kelompok temuan (28+ bug konkret)** di bawah ini **100% baru** di luar Pass-1 (`F-001` s.d. `F-011`) dan terverifikasi langsung pada nomor baris kode sumber. Jalankan berurutan: **Phase 1 (P0)** → **Phase 2 (P1)** → **Phase 3 (P2/P3)**, lalu verifikasi dengan *Master Acceptance Gate* (`verification-before-completion`).

---

## Ringkasan Eksekutif Pass-2

- **Metodologi Gabungan:**
  - *Logic Auditor Deep:* `real_swarm` 3 hunter independen paralel (Rust Geometry/CAM 2.5D, Rust 3D/V-Carve/Double-Sided/Post, Full-Stack Contract/ECC Security/UI/Build).
  - *ECC Security & Coding Standards:* audit input validation, arbitrary file write, stored XSS, CSP, OOM/CPU DoS, error handling, dan batas numerik.
  - *Superpowers Systematic Debugging:* pelacakan kontrak lintas-lapis (`ui/app.js` → `dialog_controller.rb` → `backend.rb` → `model.rs` → `phase1..4` → `exporter.rb`) hingga ke akar penyebab.
  - *Open Code Review:* pemeriksaan per file beserta dampak caller/user dan *pass/fail test* deterministik.
- **Total Temuan Baru:** **6 P0 (Critical)**, **8 P1 (High)**, **3 P2/P3 (Medium/Low)** — seluruhnya berstatus `confirmed` dari inspeksi kode langsung.

---

## Phase 1 — P0 Critical Hidden Bugs (Wajib Pertama)

### [F-012] MaxRects Nesting Hanya Memberi `gap_mm` di `+X/+Y` → Tabrakan Part `0 mm` & Kerf Gouging
- **Severity:** `P0` | **Status:** `confirmed`
- **Lokasi:** `native/backend/src/phase1_prep.rs:372-379, 515-521, 548-554, 595-600`
- **Root Cause:** `used` hanya menambah `sheet.gap_mm` pada sisi `+X` dan `+Y` (`w: chosen.w + sheet.gap_mm, h: chosen.h + sheet.gap_mm`). Saat `split_free_rect` membelah ruang kosong di sebelah kiri (`-X`) atau bawah (`-Y`) dari part yang sudah ditempatkan, tepi kanan/atas ruang baru menempel langsung di tepi part dengan jarak `0.0 mm`, lalu `find_best_rect` mengizinkan `req_w <= r.w` tanpa trailing gap. **Ini akar penyebab tabrakan kerf `d = 0.000 mm` yang muncul di `produk-TA.nc`.**
- **Instruksi Perbaikan:** Perluas `used` dengan `gap_mm` di keempat sisi saat splitting (`x: best_rect.x - gap_mm`, `y: best_rect.y - gap_mm`, `w: chosen.w + 2.0 * gap_mm`, `h: chosen.h + 2.0 * gap_mm`), atau wajibkan `req_w + gap_mm <= r.w` kecuali `r` menyentuh batas luar papan (`sheet.width_mm - border_margin_mm`).
- **Pass/Fail Test:** Sheet `1000×1000`, `margin=0`, `gap=10`, 3 part `grain="x"`: A (`500×400`), B (`400×490`), C (`510×100`). **PASS** jika setiap pasangan part dengan rentang Y tumpang tindih memiliki jarak X `>= 10.0 - 1e-4` (dan simetris untuk Y).

---

### [F-013] Input Numerik Tanpa Batas Atas Menyebabkan OOM Abort / `usize` Overflow Panic
- **Severity:** `P0` | **Status:** `confirmed`
- **Lokasi:** `native/backend/src/phase2_cam25d.rs:160-167, 195-203, 466-468`, `native/backend/src/phase1_prep.rs:468-475`
- **Root Cause:** JSON valid dengan `thickness_mm = 1e12`, `overcut_mm = 1e12`, `tab_count = 1_000_000_000`, `dr.depth_mm = 1e308`, atau ribuan part × `qty: 500` tidak dibatasi batas atasnya. `z_passes` dan `(0..tab_count).collect()` memicu alokasi `Vec` multi-terabyte (OOM abort), dan `turns * 16` memicu *integer overflow panic* saat `depth_mm = 1e308`.
- **Instruksi Perbaikan:** Tambahkan validasi batas domain di gerbang request `main.rs`: `0.1 <= thickness_mm <= 500.0`, `0.0 <= overcut_mm <= 10.0`, `tab_count <= 200`, `total_instances <= 2_000`, cap jumlah `z_passes <= 2_000`, dan pakai `turns.saturating_mul(steps_per_turn)` dengan `turns <= 2_000`.
- **Pass/Fail Test:** Kirim `GenerateCam` dengan `thickness_mm: 1e9` atau `tab_count: 500_000_000`. **PASS** jika mengembalikan `JobError { code: "invalid_parameter" }` dalam `< 10 ms` tanpa crash/OOM.

---

### [F-014] Tata Letak Pin Registrasi Double-Sided Tidak Flip-Invariant & Menabrak Tepi/Part
- **Severity:** `P0` | **Status:** `confirmed`
- **Lokasi:** `native/backend/src/phase3_advanced.rs:207-223`
- **Root Cause:** `raw_top` (`[5, 5]`, `[W-5, 12.5]`, `[10, H-5]`) jika dicerminkan (`mirror_xy` X-flip) menjadi `[W-5, 5]`, `[5, 12.5]`, `[W-10, H-5]` — **sama sekali tidak berimpit** dengan `raw_top`. Saat papan dibalik, tidak ada satu pun lubang papan yang sejajar dengan pin di spoilboard! Selain itu `m = 5.0` mengabaikan `pin_diameter_mm` (pin `>= 10 mm` jebol keluar tepi papan) dan tidak mengecek tabrakan dengan `sheet.pieces`.
- **Instruksi Perbaikan:** Tempatkan pin simetris terhadap sumbu balik (`mirror_xy(S) == S`) namun asimetris terhadap rotasi 180° (mis. untuk X-flip: `[margin, y1]`, `[W - margin, y1]`, `[W * 0.5, y2]` dengan `y1 != H - y1` & `y2 != H * 0.5`). Hitung `margin = (pin_diameter_mm * 0.5 + 3.0).max(5.0)` dan pastikan tidak beririsan dengan part mana pun.
- **Pass/Fail Test:** `build_registration_pins` pada papan `1220×2440`, `flip_axis="x"`, `pin_diameter_mm=12.0`. **PASS** jika setiap `p.bottom_xy_mm` cocok dengan salah satu `q.top_xy_mm` (`< 1e-6`), himpunan pin tidak invarian terhadap rotasi 180°, dan semua pin berjarak `>= r + 2.0 mm` dari tepi papan dan semua part.

---

### [F-015] Pin Registrasi Ø6 mm+ Dibor Lurus (`peck`) Memakai Mata Bor Ø5 mm (Lubang Kekecilan)
- **Severity:** `P0` | **Status:** `confirmed`
- **Lokasi:** `native/backend/src/phase3_advanced.rs:225-251`
- **Root Cause:** Default `DoubleSidedConfig` memakai `pin_diameter_mm = 6.0`, tetapi `build_registration_pins` memilih `drill_5` (`diameter_mm = 5.0`, `tool_type = "drill"`) dan memanggil `build_drill_segments(..., "peck", ...)`. Di `phase2_cam25d.rs:456-462`, mode hanya pindah ke `"helical"` jika `tool_type != "drill"` — sehingga lubang pin 6 mm dibor lurus menjadi Ø5.0 mm (dowel 6 mm tidak mungkin masuk).
- **Instruksi Perbaikan:** Pilih mata bor dengan `|diameter_mm - pin_diameter_mm| <= 0.1`, atau fallback ke endmill `diameter_mm <= pin_diameter_mm` dengan mode `"helical"` bila `pin_diameter_mm > tool.diameter_mm + 0.1`; emit `SafetyCheck` error jika tidak ada tool yang sesuai.
- **Pass/Fail Test:** `build_registration_pins` dengan `default_tools()` dan `pin_diameter_mm = 6.0`. **PASS** jika memakai Ø6.0 mm atau endmill `< 6 mm` dengan interpolasi helical radius `(6.0 - d) / 2.0` (bukan peck Ø5 mm).

---

### [F-016] Off-by-One Span Endpoint pada 3D Roughing Menusuk Dinding Permukaan 3D
- **Severity:** `P0` | **Status:** `confirmed`
- **Lokasi:** `native/backend/src/phase4_surface3d.rs:168-197`
- **Root Cause:** Saat baris roughing keluar dari sel potong ke sel dinding padat (`else if let Some(sx) = span_start.take()`), baris `176` menghitung `x1 = piece.x_mm + (ix as f64) * dx` memakai `ix` (**sel dinding padat pertama**) alih-alih `prev_ix` (sel potong terakhir). Pisau roughing menabrak masuk menembus `stock_to_leave_mm` ke dalam permukaan jadi sejauh hingga 1 sel `dx` (`6–10+ mm`).
- **Instruksi Perbaikan:** Simpan `span: Option<(usize, usize)>` berisi `(start_ix, last_valid_ix)` dan gunakan `last_valid_ix` untuk menghitung `x1`.
- **Pass/Fail Test:** Part `100×100` dengan cekungan `z=-10` di `x∈[0,50]` dan dinding `z=0` di `x∈[50,100]`, `stock_to_leave=1.0`. **PASS** jika setiap titik ujung segmen roughing memenuhi `z >= rough_grid_at(x, y) + stock_to_leave_mm - 0.05`.

---

### [F-017] Arbitrary File Write & Extension-Bypass Escalation lewat `export_gcode` / `export_dxf`
- **Severity:** `P0` | **Status:** `confirmed`
- **Lokasi:** `src/sket_cnc/dialog_controller.rb:167-185`, `src/sket_cnc/exporter.rb:10-62`, `src/sket_cnc/ecosystem_bridge.rb:88-101`
- **Root Cause:** `dialog_controller.rb` menerima `data['path']` dan `data['gcode_files']` langsung dari `UI::HtmlDialog` dan melewati `UI.savepanel` bila `path` tidak kosong. `exporter.rb` tidak membatasi ekstensi (`.rb`, `.bat`, dll.), menjalankan `FileUtils.mkdir_p`, dan menimpa target termasuk symlink via `File.rename`. Jika dirantai dengan XSS (F-008 / F-024), penyerang dapat menulis skrip `.rb` ke folder `Plugins/` SketchUp atau Windows Startup.
- **Instruksi Perbaikan:**
  1. Di `dialog_controller.rb`, abaikan `data['path']`, `data['dxf_content']`, dan `data['gcode_files']` dari HtmlDialog — selalu pakai `UI.savepanel` dan ambil konten hanya dari `@last_nest` / `@last_cam`.
  2. Di `exporter.rb`, terapkan allowlist ekstensi (`%w[.nc .tap .ngc .gcode .gc .txt]`), tolak `..`, NUL byte, dan `File.symlink?(target_path)`, serta raise `ArgumentError` jika `written.empty?`.
- **Pass/Fail Test:** `Exporter.export_gcode` dengan `base_path: "plugin.rb"` atau symlink harus raise `ArgumentError`; `DialogController.dispatch(model, 'export_gcode', { 'path' => 'evil.rb', ... })` harus mengabaikan `data['path']`.

---

## Phase 2 — P1 High Hidden Bugs

### [F-018] Profile Ramp Memaksa `ramp_frac >= 0.15`, Menyisakan Baji Kayu 90–300 mm Tak Terpotong, & Salah `.max()` Feedrate
- **Severity:** `P1` | **Status:** `confirmed`
- **Lokasi:** `native/backend/src/phase2_cam25d.rs:220-238, 326-335`
- **Root Cause:** (1) `.clamp(0.15, 0.85)` mengubah ramp 12 mm menjadi ramp **90 mm** di sisi 600 mm (300 mm di sisi 2000 mm); (2) setelah pass terakhir kembali ke `start`, toolpath langsung retract tanpa memotong datar `[start -> (rx, ry)]` di `z_target`, meninggalkan baji kayu tebal `pass_depth_mm` yang menempelkan part ke papan; (3) baris `231` memakai `.max(feed * 0.6)` alih-alih `.min(...)`, membuat sisi pendek 3 mm terjun miring 54° pada `840 mm/min` (hampir 2× plunge rate).
- **Instruksi Perbaikan:** Hitung `ramp_frac = ramp_len.min(e0_len * 0.85) / e0_len` (hapus batas bawah `0.15`); pakai `.min(...)` untuk feed ramp; tambahkan segmen cleanup datar `[start -> (rx, ry)]` di `z_target` setelah pass terakhir sebelum retract.
- **Pass/Fail Test:** Profile `600×400×18 mm`, `ramp_length_mm = 12.0`, `tab_count = 0`. **PASS** jika `rx ≈ 12.0` dan terdapat segmen potong datar `start -> (rx, ry)` di `Z = -18.3` sebelum retract.

---

### [F-019] Corner Relief `t_bone` Terbalik Arah pada Kontur Luar (Membentuk Paku Self-Intersecting)
- **Severity:** `P1` | **Status:** `confirmed`
- **Lokasi:** `native/backend/src/phase1_prep.rs:81, 91-112`
- **Root Cause:** Pada sudut cekung 90° kontur luar CCW (`is_internal_cutout = false`), arah masuk ke material adalah `-u2` dan `+u1` (sama dengan lubang dalam). Mengalikan dengan `sign = -1.0` membalik `tip` keluar ke ruang kosong di atas tepi yang sama, melipat poligon ke dirinya sendiri.
- **Instruksi Perbaikan:** Hapus faktor `sign` di cabang `"t_bone"` (selalu `[-u2[0]*r, -u2[1]*r]` jika `l1 >= l2`, else `[u1[0]*r, u1[1]*r]`).
- **Pass/Fail Test:** `apply_corner_reliefs` mode `"t_bone"`, `d=6.0`, `is_internal=false` pada bentuk L `[(0,0),(100,0),(100,50),(50,50),(50,100),(0,100)]`. **PASS** jika `tip` berada di `(50, 47)` atau `(47, 50)` (di dalam material).

---

### [F-020] Routing Tool Bor Memakai Pisau Kebesaran, `effective_tool` Izinkan `diameter <= 0` & Fallback Diam-Diam, serta Duplikasi/Drop Lubang Tembus
- **Severity:** `P1` | **Status:** `confirmed`
- **Lokasi:** `native/backend/src/phase2_cam25d.rs:139-158, 456-462, 598-625, 647-726`
- **Root Cause:**
  1. Jika `profile_tool = endmill_8` (8 mm) dan `drill_tool = drill_5` (5 mm) untuk lubang `6.0 mm`, baris `612` memilih `endmill_8` dan melakukan *peck* Ø8 mm untuk lubang Ø6 mm tanpa warning; lubang `3.0 mm` hanya diberi warning lalu tetap dibor Ø5 mm.
  2. `effective_tool` tidak memvalidasi `diameter_mm > 0.0` (nilai negatif membalik arah offset) dan diam-diam mengganti `tool_id` tak dikenal dengan `tools[0]` tanpa error.
  3. Di baris `682`, `if piece_is_side || side == "top"` bernilai `true` di kedua sisi saat `piece.side == "bottom"` (memotong `through_holes` 2 kali!). Selain itu, lubang persegi panjang/pocket sempit yang gagal `offset_polygon` di-drop diam-diam tanpa `SafetyCheck` karena `fit_circle` mengembalikan `None`.
- **Instruksi Perbaikan:** Hanya pakai `&tool` untuk bor jika `dr.diameter_mm >= tool.diameter_mm - 0.05`; skip + `error` jika lubang lebih kecil dari tool; validasi `diameter_mm > 0` & tolak `tool_id` tak ditemukan; batasi `through_holes` eksklusif 1 sisi; emit `SafetyCheck` error saat `offset_polygon` mengembalikan `None`.
- **Pass/Fail Test:** Uji lubang Ø6 mm dengan `endmill_8`, `tool_id = "missing"`, `piece.side = "bottom"` double-sided, dan lubang persegi `5×20 mm` dengan `endmill_6`. **PASS** jika tidak ada lubang oversized, `tool_id` tak dikenal menghasilkan error, `through_holes` hanya 1 pass, dan lubang sempit memicu `SafetyCheck` error.

---

### [F-021] Nilai Negatif `safe_z_mm` / `dr.depth_mm` / `overcut_mm` & `NaN`/`Inf` Lintas UI → JSON → Rust
- **Severity:** `P1` | **Status:** `confirmed`
- **Lokasi:** `src/sket_cnc/ui/app.js:90-149, 192`, `native/backend/src/phase2_cam25d.rs:480, 620`, `native/backend/src/phase1_prep.rs:137-158`, `native/backend/src/geom2d.rs:13, 43`
- **Root Cause:** Input di Tab 1/3/4 tidak berada di dalam `<form>` sehingga `min`/`max` HTML tidak ditegakkan. `Number("-5") || 5` bernilai `-5` → `safe_z_mm = -5.0` memancarkan `G0 Z-5` menabrak benda kerja; `dr.depth_mm = -10.0` membor helical ke atas (`Z = +10.0`); `parseInt('-', 10)` menghasilkan `NaN` → `JSON.stringify` mengirim `null` → `serde_json` crash; koordinat `1e200` meluap jadi `Inf`/`NaN` di `signed_area` dan tembus ke G-code (`Xinf Ynan`).
- **Instruksi Perbaikan:** Tambahkan helper `readFiniteNum(id, fallback, min, max)` & `readFiniteInt(...)` di `app.js`; di Rust, tolak `safe_z_mm < 1.0`, `overcut_mm < 0.0`, `dr.depth_mm <= 0.0`, `pk.depth_mm <= 0.0`, koordinat non-finite/`|c| > 1e5`, dan `!signed_area.is_finite()`.
- **Pass/Fail Test:** Input `#ops-safe-z = "-10"` & `#ops-tab-count = "-"` di UI tidak pernah mengirim nilai negatif/`null`; Rust menolak `safe_z_mm: -5.0` dan `dr.depth_mm: -10.0` dengan `JobError`.

---

### [F-022] Geometri Chamfer 50% Kekecilan & Bug V-Carve (Kurang Dalam, Pulau Tengah Tak Terpotong, Abai `pass_depth_mm`, Fallback `0° → 15°`)
- **Severity:** `P1` | **Status:** `confirmed`
- **Lokasi:** `native/backend/src/phase3_advanced.rs:20-72, 104-117`
- **Root Cause:**
  1. **Chamfer (`105-117`):** Offset keluar `W/2` dengan kedalaman `W / tan_half` membuat kerucut hanya memakan `W - W/2 = W/2` ke dalam part (50% kekecilan), dan clamp kedalaman `tool.diameter_mm * 0.5` mengabaikan sudut V sehingga untuk V-bit `> 90°` tangkai silinder menabrak kayu.
  2. **V-Carve (`21-72`):** Loop `offset += step` berhenti sebelum `max_offset` (tidak pernah mencapai `flat_depth_mm`), menyisakan seluruh bagian tengah tak terpotong, terjun langsung ke `-depth` dalam 1 pass tanpa `z_passes(..., pass_depth_mm)`, dan tidak membatasi `max_offset` ke `tool.diameter_mm * 0.5`.
  3. **Fallback V-bit (`20-21, 104-105`):** Jika `tool_id` tak ditemukan, `effective_tool` fallback ke `endmill_3` (`v_angle_deg = 0.0`), lalu `0.0.clamp(15.0, 150.0)` menganggap pisau rata sebagai V-bit 15° (kedalaman 7,6× terlalu dalam!).
- **Instruksi Perbaikan:** Perbaiki offset chamfer (`tip_offset = 0.2..0.5`, `max_cone_depth = r / tan_half`); pada V-carve tambahkan ring akhir di `max_offset`, bersihkan area datar tengah, pecah Z dengan `z_passes`, dan wajibkan `tool_type == "v_bit" && v_angle_deg > 0.0`.
- **Pass/Fail Test:** Chamfer `2.0 mm` dengan `vbit_90_12` memotong lebar aktual `2.0 ± 0.01 mm`; V-carve `100×60`, `flat_depth = 4.0`, `pass_depth = 3.0` mencapai `-4.0 mm`, tiap plunge `<= 3.0 mm`, dan membersihkan pusat `[45..55, 25..35]`; `tool_id` tak dikenal tidak pernah memakai `end_mill`.

---

### [F-023] Batas Grid `96×96` Mematikan Kompensasi Bola 3D di Part > 285 mm & Relief 3D Lokal Tergeser ke Origin
- **Severity:** `P1` | **Status:** `confirmed`
- **Lokasi:** `native/backend/src/phase4_surface3d.rs:63-94, 101-147, 154, 169`
- **Root Cause:**
  1. Pada part `600×400 mm` dengan `ball_6` (`rad = 3.0 mm`), batas `nx, ny <= 96` memaksa `dx = 6.32 mm > 3.0 mm` dan `dy = 4.21 mm > 3.0 mm`. Di `compensate`, semua tetangga `(ox, oy) != (0, 0)` dilewati (`if d > rad { continue; }`) → **kompensasi radius bola mati total** (menggouge semua lereng miring).
  2. Baris `79-80` menggeser `surface_triangles` memakai `min_x, min_y` milik segitiga (bukan `bbox_2d(&src_part.outline).0`), sehingga ukiran relief di tengah papan berpindah ke pojok kiri bawah `(piece.x_mm, piece.y_mm)`.
  3. Ray yang meleset di celah antar-segitiga diisi `final_z = 0.0` (memunculkan tiang tak terpotong selebar `2*rad`), dan `stock_to_leave_mm < 0` memotong lebih dalam dari permukaan jadi.
- **Instruksi Perbaikan:** Gunakan drop-cutter analitik terhadap segitiga (atau pisahkan resolusi gouge-check `<= rad * 0.25` dari stepover raster); normalisasi XY segitiga memakai `bbox_2d(&src_part.outline).0`; simpan ray miss sebagai `Option<f64>`; clamp `stock_to_leave_mm.max(0.0)`.
- **Pass/Fail Test:** Lereng 45° pada part `600×400` dengan `ball_6` harus memenuhi `fin_z >= raw_z + 3.0*(sqrt(2)-1) - 0.1`; relief di `[100..140]` pada papan `200×200` tetap terpotong di `[piece.x+100..piece.x+140]`.

---

### [F-024] Stored XSS di `renderTools()` + Deserialisasi `.skp` `tools_json` / `material` Tanpa Validasi
- **Severity:** `P1` | **Status:** `confirmed`
- **Lokasi:** `src/sket_cnc/ui/app.js:198-215`, `src/sket_cnc/tool_library.rb:52-61`
- **Root Cause:** `ToolLibrary.load` mem-parse `tools_json` dan `material` dari atribut `.skp` tanpa memanggil `validate_tools!` atau cek allowlist material. `renderTools()` menginterpolasi `t.number` dan `t.tool_type` langsung ke `tr.innerHTML` → file `.skp` berbahaya langsung mengeksekusi JS di `UI::HtmlDialog` saat panel dibuka.
- **Instruksi Perbaikan:** Validasi `parsed` lewat `validate_tools!` (fallback ke default saat error) dan cek `saved_mat` di `%w[softwood hardwood mdf acrylic]` pada `tool_library.rb:55-60`; bangun tabel tool di `app.js:202-215` dengan `document.createElement` + `textContent` (tanpa `innerHTML`).
- **Pass/Fail Test:** Muat `.skp` dengan `number: "<b>1</b>"` & `tool_type: "<img src=x onerror=1>"` → `ToolLibrary.load` menormalisasi/fallback dan `renderTools()` menghasilkan `td.children.length === 0`.

---

### [F-025] Kontrak Lintas-Lapis Mati/Bocor: V-Carve Selalu Kosong, `runNest()` Abaikan `unplaced`, & Desync/Double-Submit UI
- **Severity:** `P1` | **Status:** `confirmed`
- **Lokasi:** `src/sket_cnc/model_scanner.rb:248`, `src/sket_cnc/ui/app.js:185-195, 352-356, 388-453, 531-544`
- **Root Cause:**
  1. `model_scanner.rb:248` meng-hardcode `'v_carve_contours' => []` → fitur UI **"Ukir Huruf V & Motif"** selalu menghasilkan 0 pass secara diam-diam tanpa peringatan.
  2. `runNest()` tidak pernah membaca `res.unplaced` dan tetap menampilkan pesan sukses + mengaktifkan tombol Export DXF meski ada panel gagal muat di papan.
  3. `scanParts()` & perubahan `grain`/`qty` tidak menonaktifkan tombol export/preview lama dan tidak membersihkan canvas/ringkasan lama; `renderCamResult()` mengaktifkan `#save-gcode-btn` meski `gcode_files` kosong; tombol aksi tidak punya *in-flight lock* (klik ganda memicu 2× `Backend.run_sync` paralel dan status `previewVisible` terbalik).
- **Instruksi Perbaikan:** Ekstrak kontur V-carve di `model_scanner.rb` (atau emit warning `vcarve_no_contours` di Rust saat `v_carve.enabled && contours.is_empty()`); tampilkan `res.unplaced` sebagai error di `runNest()`; buat `clearDerivedResults()`, gate tombol pada panjang array hasil, dan tambahkan *in-flight busy lock* + token request.
- **Pass/Fail Test:** Uji di `panel_smoke.py`: `unplaced: ["Meja 3m"]` menampilkan `#notice.error` & disable `#export-dxf-btn`; klik ganda `#calc-all-btn` hanya mengirim 1 request; re-scan menonaktifkan semua tombol export/preview.

---

## Phase 3 — P2 / P3 Medium & Low Hidden Bugs

### [F-026] `simulate_stock` Hang Permanen (CPU DoS) & `flip_axis` Case-Sensitive / Metadata Mirror Basi
- **Lokasi:** `native/backend/src/phase4_surface3d.rs:353-398`, `native/backend/src/phase3_advanced.rs:163-197`
- **Perbaikan:**
  1. Di `simulate_stock`, guard `sheet.width_mm <= 0.0 || sheet.length_mm <= 0.0` di awal, clamp `r_cells_x/y <= grid_w/h`, dan iterasi langsung pada rentang ter-clamp `(cy - r).max(0)..=(cy + r).min(grid_h - 1)` (bukan `-isize::MAX..=isize::MAX`).
  2. Di `mirror_xy`, gunakan `flip_axis.trim().eq_ignore_ascii_case("y")` agar `"Y"` tidak salah cermin ke sumbu X; di `mirror_sheet_for_bottom`, perbarui `piece.x_mm`, `piece.y_mm`, dan `piece.circle_outlines`.

### [F-027] `qty: 0` Jadi Part Hantu, DXF `AC1015` Tidak Valid, & Tabrakan `ToolpathPass.id` pada `qty >= 2`
- **Lokasi:** `native/backend/src/phase1_prep.rs:468-475, 681-827`, `native/backend/src/phase2_cam25d.rs:195-205, 628, 667, 713`, `native/backend/src/phase4_surface3d.rs:228, 322`, `native/backend/src/phase3_advanced.rs:76`
- **Perbaikan:**
  1. Skip part jika `part.qty == 0` dan kembalikan `JobError` jika `part.qty > 500` (jangan `.clamp(1, 500)` diam-diam).
  2. Di `build_dxf`, ubah ke R12 (`AC1009`) atau lengkapi section `BLOCKS`, `OBJECTS`, dan `330` owner handle wajib `AC1015`; guard `write_lwpolyline` (`pts.len() >= 2`) dan `write_circle` (`radius > 0.0 && finite`).
  3. Sertakan `piece.instance_index` di semua format `ToolpathPass.id` (drill, pocket, inside, vcarve, 3d_rough, 3d_finish) dan merge `tab_intervals` yang tumpang tindih pada part kecil.

### [F-028] CSP Hilang di `UI::HtmlDialog`, Observer Basi Saat Ganti Model, Skrip Packaging, & A11y/Canvas
- **Lokasi:** `src/sket_cnc/ui/index.html:1-8, 23-29`, `src/sket_cnc/dialog_controller.rb:15-29, 77-98`, `scripts/package_plugin.py:37-39, 88-91`, `src/sket_cnc/ui/app.js:301-340`
- **Perbaikan:**
  1. Hapus inline `style="width:60px"` di `app.js:179` dan tambahkan `<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none';">` di `index.html`.
  2. Tambahkan `onSelectionAdded` / `onSelectionRemoved` di `ModelSelectionWatcher` serta `Sketchup::AppObserver` (`onNewModel`/`onOpenModel`/`onActivateModel`) untuk re-attach observer saat ganti model.
  3. Di `scripts/package_plugin.py`, gunakan `rel.parts[0] != "bin"` dan `path.suffix.lower() in SOURCE_TYPES`; cek `if stage.exists()` sebelum `stage.mkdir()` dengan pesan pemulihan yang jelas.
  4. Tambahkan selector sheet/sisi pada preview canvas 2D (`app.js:340` saat ini mengunci `sheet_index === 0 && side === 'top'`) dan lengkapi navigasi keyboard `role="tablist"`.

---

## Master Verification Gate Pass-2 (`verification-before-completion`)

Sebelum menyatakan selesai, agent pelaksana **wajib menjalankan perintah nyata** dan memastikan seluruh output hijau:

- [ ] `cargo test` — seluruh uji baru lulus: MaxRects 4-sisi gap (`F-012`), OOM/overflow bounds (`F-013`), flip-invariant registration pins (`F-014`), pin Ø6 mm helical (`F-015`), 3D roughing span endpoint (`F-016`), profile ramp cleanup (`F-018`), T-bone outer (`F-019`), drill/tool/through-hole guards (`F-020`–`F-021`), chamfer & V-carve (`F-022`), 3D ball-nose 600×400 & inset relief (`F-023`), `simulate_stock` zero-width & `flip_axis="Y"` (`F-026`), `qty=0` & valid DXF (`F-027`).
- [ ] `ruby tests/test_sket_cnc.rb` — lulus uji arbitrary file write/symlink block (`F-017`), sanitasi `tools_json` korup (`F-024`), serta `SelectionObserver`/`AppObserver` (`F-028`).
- [ ] `python3 tests/panel_smoke.py` — lulus uji Stored XSS `renderTools`, CSP tanpa violation, input negatif/`NaN`, `res.unplaced` warning, double-submit lock, dan reset tombol pasca re-scan (`F-021`, `F-024`, `F-025`, `F-028`).
- [ ] Uji `scripts/package_plugin.py` — aset huruf besar (`.PNG`) ikut terkemas dan `.sket_cnc-installing` yang tersisa memberi `ValueError` informatif (`F-028`).

---

## F. Rencana implementasi simulasi pemotongan 3D + live tool preview (lampiran user, verbatim)

**Status: rencana disimpan, BELUM dieksekusi.** User belum memberi `acc` untuk mulai mengerjakan. Plan ini sendiri meminta `subagent-driven-development`/`executing-plans` saat eksekusi, dan berurutan setelah perbaikan bug Pass-1/Pass-2 sesuai catatan bagian D.

# 3D CNC Cutting Simulation & Live 2D/3D Tool Preview Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:subagent-driven-development` (recommended) or `superpowers:executing-plans` to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Membangun dua fitur visualisasi CNC bergaya ArtCAM / Fusion 360 di `plugins/sket-cnc`: (1) **Simulasi Pemotongan 3D Solid Real-Time** (balok kayu 3D padat dengan 4 dinding samping + meja *spoilboard*, resolusi tinggi `512×1024` + mode Fokus 1 Part `≤0.5 mm/sel`, dukungan balok 3D 2-sisi `Z_top + Z_bottom`, model 3D spindle+collet+pisau bergerak, deteksi tabrakan, dan kontrol playback/scrubber); serta (2) **Live Preview Mata Pisau 2D/3D** yang langsung berubah real-time saat user memilih atau mengedit mata pisau di Tab 2 (*Daftar Mata Pisau*) maupun dropdown pisau di Tab 3 & Tab 4.

**Architecture:** Dua lapis terpisah agar 60 FPS di CEF SketchUp sekaligus teruji deterministik di CI: (1) **Rust Backend (`sim_engine.rs`)** menjalankan analisis tabrakan (*rapid crash*, *shank/collet gouge*, *spoilboard hit*) dan metrik pengikisan akurat untuk setiap `(sheet_index, side)`; (2) **Frontend Modular Offline** (`sim_kernel.js`, `sim_renderer_webgl.js`, `sim_player.js`, `tool_preview.js`) menjalankan pengikisan *dual-heightfield* (`Z_top` & `Z_bottom`) dengan *dirty-rect* GPU texture update + WebGL1 3D solid renderer (dan fallback Canvas2D otomatis bila WebGL tidak tersedia di CEF).

**Tech Stack:** Rust (`native/backend`), Vanilla ES6 JS + WebGL1 / Canvas2D (0 dependensi CDN eksternal), HTML5/CSS3 (`UI::HtmlDialog` SketchUp), Cargo test + Python Playwright (`tests/panel_smoke.py`).

**Spec:** Menggantikan pratinjau statis 64×96 di `native/backend/src/phase4_surface3d.rs:339-424` dan `src/sket_cnc/ui/app.js:320-350`, sambil mematuhi seluruh hasil audit Pass-1 (`F-001`–`F-011`) dan Pass-2 (`F-012`–`F-028`).

---

## Global Constraints

- **100% Offline & Strict CSP:** Nol library CDN eksternal, nol `'unsafe-inline'`, nol `innerHTML` dengan data tak ter-sanitasi.
- **Batas Memori & Performa 60 FPS:**
  - Mode *Full Sheet*: maksimal `512 × 1024` sel memakai `Uint16Array` (kuantisasi kedalaman `0.01 mm` → `1 MB` per permukaan, `2 MB` untuk `Z_top + Z_bottom`), diunggah ke GPU via `texSubImage2D` hanya pada *dirty bounding box* agar tetap 60 FPS.
  - Mode *Fokus 1 Part*: grid `512 × 512` pada bounding box 1 part (`<= 0.5 mm/sel`) agar kerf 6 mm, *holding tab*, dogbone, dan V-carve tajam seperti ArtCAM/Fusion.
- **Backward Compatibility Kontrak IPC:** `SimulationGrid` lama dipertahankan; `sim_reports` ditambahkan secara aditif (`#[serde(default)]`).
- **Bahasa UI:** Seluruh label memakai Bahasa Indonesia ringkas yang konsisten dengan `src/sket_cnc/ui/index.html`.
- **RBZ Packaging:** Semua file `.js` baru di `src/sket_cnc/ui/` otomatis masuk `.rbz` lewat `scripts/package_plugin.py`.

---

## Review Focus (5 Failure Modes Wajib Terkunci di Test)

1. **Dimensi papan `<= 0` atau rasio ekstrem (`1×5000 mm`):** Simulasi tidak boleh hang (`isize::MAX` loop) atau membagi nol — selesai `< 5 ms` dengan grid kosong aman (Task 1 & Task 2).
2. **Scrubbing mundur (`90% → 10%`) pada timeline:** *Dual-heightfield* (`Z_top`/`Z_bottom`) tidak boleh menyisakan bekas potongan masa depan — reset dari keyframe terdekat dan replay deterministik (Task 2 & Task 4).
3. **WebGL tidak tersedia / *context lost* di CEF SketchUp Windows:** Baik *3D Cutting Simulation* maupun *3D Tool Preview* harus otomatis jatuh ke mode Canvas2D shaded tanpa *uncaught exception* (Task 3, Task 5, Task 6).
4. **Parameter pisau degeneratif saat live edit (`diameter_mm <= 0`, `v_angle_deg = 0` atau `180`, `NaN`/string kosong):** Baik kernel simulasi maupun *Live Tool Preview 2D/3D* harus aman tanpa `NaN`/`Infinity` atau crash gambar (Task 1, Task 2, Task 5).
5. **Deteksi *Rapid Collision* (`G0` menabrak stok) & *Shank/Collet Gouge*:** Gerak `G0` di bawah permukaan stok (`Z < stock_z - 0.05`) atau pemotongan melebihi tinggi flute/kerucut V-bit wajib menghasilkan `SimCollision` merah pada segmen & koordinat eksak (Task 1 & Task 6).

---

## Peta Struktur File

| File | Aksi | Tanggung Jawab Tunggal |
| :--- | :--- | :--- |
| `native/backend/src/model.rs` | Modify | Tambah `SimCollision`, `SimReport`, dan field aditif `sim_reports` di `CamResponse`. |
| `native/backend/src/sim_engine.rs` | Create | Engine simulasi & deteksi tabrakan Rust (profil pisau flat/ball/V-bit/drill, *rapid collision*, *shank/collet gouge*, *spoilboard hit*, multi-sheet & top/bottom). |
| `native/backend/src/phase4_surface3d.rs` | Modify | Delegasikan `simulate_stock` ke `sim_engine::simulate_sheet`. |
| `native/backend/src/main.rs` | Modify | Daftarkan `mod sim_engine;`, isi `sim_reports` di `generate_cam`, dan tambah Cargo unit tests. |
| `src/sket_cnc/ui/sim_kernel.js` | Create | Engine pengikisan *dual-heightfield* (`Z_top` & `Z_bottom`) `Uint16Array` inkremental, mode *Full Sheet* (`512×1024`) & *Fokus 1 Part*, *dirty-rect* tracking, dan keyframe cache untuk scrubbing mundur. |
| `src/sket_cnc/ui/sim_renderer_webgl.js` | Create | Renderer WebGL1 **Balok 3D Solid** (permukaan atas + bawah + 4 dinding samping + meja *spoilboard* + lubang tembus transparan + model 3D Spindle/Collet/Pisau + marker tabrakan merah + orbit/pan/zoom 360°) + fallback Canvas2D shaded relief. |
| `src/sket_cnc/ui/sim_player.js` | Create | Controller playback (`play/pause/step/seek/speed/jumpToCollision/jumpToOp/focusPart`) & sinkronisasi HUD. |
| `src/sket_cnc/ui/tool_preview.js` | Create | Komponen **Live Preview Mata Pisau 2D & 3D**: penampang teknis 2D berdimensi (`Ø`, sudut V, radius bola, flute/shank) + model 3D WebGL/Canvas2D berputar/orbit dengan toggle `2D / 3D`. |
| `src/sket_cnc/ui/index.html` | Modify | Tambah panel Preview Pisau 2D/3D di Tab 2 (+ mini-preview saat pilih pisau di Tab 3/4) dan toolbar simulasi 3D lengkap di Tab 5 + muat 4 script lokal. |
| `src/sket_cnc/ui/style.css` | Modify | Styling kartu preview pisau 2D/3D, toolbar playback 3D, scrubber, HUD, dan badge tabrakan. |
| `src/sket_cnc/ui/app.js` | Modify | Hubungkan event klik/edit pisau ke `ToolPreview` dan `renderCamResult`/`clearDerivedResults` ke `SimPlayer`. |
| `tests/panel_smoke.py` | Modify | Tambah uji Playwright end-to-end untuk Simulasi 3D, Fokus 1 Part, Double-Sided, Fallback non-WebGL, dan Live Tool Preview 2D/3D. |

---

### Task 1: Rust Simulation & Collision Engine (`sim_engine.rs`)

**Files:**
- Create: `native/backend/src/sim_engine.rs`
- Modify: `native/backend/src/model.rs`
- Modify: `native/backend/src/phase4_surface3d.rs:339-424`
- Modify: `native/backend/src/main.rs`
- Test: `native/backend/src/main.rs` (`#[cfg(test)]`)

**Interfaces:**
- Consumes: `SheetPlacement`, `ToolpathPass`, `ToolSpec` dari `model.rs`.
- Produces:
  - `pub struct SimCollision { pub kind: String, pub sheet_index: usize, pub side: String, pub pass_id: String, pub seg_index: usize, pub position_mm: [f64; 3], pub severity: String, pub message: String }`
  - `pub struct SimReport { pub sheet_index: usize, pub side: String, pub grid: SimulationGrid, pub collisions: Vec<SimCollision> }`
  - `pub fn tool_z_offset(tool: &ToolSpec, radial_dist_mm: f64) -> Option<f64>` (`end_mill` → `0.0`, `ball_nose` → `R - sqrt(R^2 - r^2)`, `v_bit` → `r / tan(v_angle/2)`, `drill` → `r / tan(59°)`).
  - `pub fn simulate_sheet(sheet: &SheetPlacement, side: &str, toolpaths: &[ToolpathPass], tools: &[ToolSpec]) -> SimReport`

- [ ] **Step 1: Write failing tests in `native/backend/src/main.rs`**

Tambahkan 4 test (`test_sim_tool_z_offset_profiles`, `test_sim_detects_rapid_collision`, `test_sim_detects_shank_gouge_and_spoilboard_hit`, `test_sim_zero_width_sheet_no_hang`) sesuai Review Focus #1, #4, #5.

- [ ] **Step 2: Run test to verify it fails**

Run: `cargo test --manifest-path native/backend/Cargo.toml test_sim_`
Expected: FAIL (`unresolved module sim_engine`).

- [ ] **Step 3: Implement `SimCollision`, `SimReport` in `model.rs` and `sim_engine.rs`**

Implementasikan `tool_z_offset` (guard `diameter_mm <= 0`, `v_angle_deg.clamp(15.0, 150.0)`) dan `simulate_sheet`:
- Guard `width_mm <= 0 || length_mm <= 0`; clamp rentang loop sel langsung ke `0..grid_w` / `0..grid_h`.
- Deteksi `rapid_collision` (`G0` dengan `pz < depths[idx] - 0.05`), `shank_gouge` (kedalaman melebihi tinggi kerucut V-bit atau `flute_length_mm`), dan `spoilboard_hit` (`pz < -thickness_mm - 0.5`).
- Promosikan `SimCollision` ber-severity `"error"` ke `SafetyCheck` di `main.rs::generate_cam`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `cargo test --manifest-path native/backend/Cargo.toml`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add native/backend/src/model.rs native/backend/src/sim_engine.rs native/backend/src/phase4_surface3d.rs native/backend/src/main.rs
git commit -m "feat(sket-cnc): add Rust simulation and collision detection engine"
```

---

### Task 2: Dual-Heightfield Client Kernel (`sim_kernel.js`) — Full-Sheet `512×1024` & Fokus 1 Part

**Files:**
- Create: `src/sket_cnc/ui/sim_kernel.js`
- Test: `tests/panel_smoke.py`

**Interfaces:**
- Consumes: `sheet`, `toolpaths[]`, `tools[]`, optional `focusPiece` (`{ x_mm, y_mm, width_mm, height_mm }`).
- Produces (`window.SketSimKernel`):
  - `createKernel({ widthMm, lengthMm, thicknessMm, originX = 0, originY = 0, maxW = 512, maxH = 1024, toolpaths, tools, doubleSided = false })`
  - `kernel.topDepths`: `Uint16Array` (kuantisasi `0.01 mm` dari `0` sampai `thicknessMm + 2.0`, hemat memori `<= 1 MB`)
  - `kernel.bottomDepths`: `Uint16Array | null` (aktif saat `doubleSided === true`, merekam kikisan dari sisi bawah untuk balok 3D utuh; sel dianggap tembus jika `topDepth + bottomDepth >= thicknessMm - 0.05`)
  - `kernel.dirtyRect`: `{ minX, minY, maxX, maxY }` untuk update *sub-texture* GPU super cepat
  - `kernel.seekToSegment(targetIndex, frac = 1.0)` → `{ pos, activeSegment, collisionsUpToNow, dirtyRect }`
  - `toolZOffset(tool, radialDistMm)`

- [ ] **Step 1: Write failing Playwright kernel tests in `tests/panel_smoke.py`**

Uji via `page.evaluate`:
- Full-sheet `1220×2440×18` menghasilkan `gridW <= 512 && gridH <= 1024` dengan `Uint16Array`.
- Mode Fokus 1 Part (`focusPiece: 200×150 mm`) menghasilkan resolusi `<= 0.5 mm/sel`.
- Scrubbing mundur (`seekToSegment(end)` lalu `seekToSegment(0, 0)`) mengembalikan `topDepths` ke `0` (Review Focus #2).
- `doubleSided: true` menandai sel tembus saat `topDepth + bottomDepth >= thicknessMm - 0.05`.
- `widthMm: 0` dan `v_bit` `v_angle_deg: 0` tidak error / tidak `NaN` (Review Focus #1 & #4).

- [ ] **Step 2: Run test to verify it fails**

Run: `python3 tests/panel_smoke.py`
Expected: FAIL (`SketSimKernel is undefined`).

- [ ] **Step 3: Implement `src/sket_cnc/ui/sim_kernel.js`**

Implementasikan kernel dengan snapshot keyframe setiap `max(60, floor(totalSegments / 20))` segmen, tracking `dirtyRect` per frame, dan fungsi `toolZOffset` yang identik dengan Rust.

- [ ] **Step 4: Run test to verify it passes**

Run: `python3 tests/panel_smoke.py`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add src/sket_cnc/ui/sim_kernel.js tests/panel_smoke.py
git commit -m "feat(sket-cnc): add high-res dual-heightfield simulation kernel with part-focus mode"
```

---

### Task 3: WebGL 3D Solid Block, Spoilboard, & Animated Spindle/Cutter Renderer (`sim_renderer_webgl.js`)

**Files:**
- Create: `src/sket_cnc/ui/sim_renderer_webgl.js`
- Test: `tests/panel_smoke.py`

**Interfaces:**
- Consumes: `canvas`, `kernel` (`topDepths`, `bottomDepths`, `dirtyRect`, `widthMm`, `lengthMm`, `thicknessMm`), `layers` (`{ stock, spoilboard, toolpath, cutter, collisions, rapids }`).
- Produces (`window.SketSimRenderer`):
  - `createRenderer(canvas)` → `renderer` (`renderer.mode`: `'webgl' | 'canvas2d'`)
  - `renderer.setData(kernel, collisions)`
  - `renderer.renderFrame({ pos, activeTool, currentSegIndex, layers })`
  - `renderer.setCameraPreset('iso' | 'top' | 'bottom' | 'front')`
  - `renderer.resetView()` / `renderer.dispose()`

- [ ] **Step 1: Write failing renderer tests in `tests/panel_smoke.py`**

Uji inisialisasi WebGL/Canvas2D, preset kamera (`iso`, `top`, `bottom`, `front`), dan paksa `getContext('webgl') => null` untuk memastikan fallback Canvas2D shaded relief berjalan tanpa error (Review Focus #3).

- [ ] **Step 2: Run test to verify it fails**

Run: `python3 tests/panel_smoke.py`
Expected: FAIL (`SketSimRenderer is undefined`).

- [ ] **Step 3: Implement `src/sket_cnc/ui/sim_renderer_webgl.js`**

Bangun scene 3D solid bergaya ArtCAM/Fusion:
- **Balok 3D Solid:** Permukaan atas (*heightfield* `topDepths`), permukaan bawah (`bottomDepths` bila 2-sisi atau bidang datar `-thicknessMm`), **4 dinding samping balok** (*skirt mesh* setebal `thicknessMm`), serta **discard fragment** pada sel tembus (`top + bottom >= thickness - 0.05`) sehingga lubang benar-benar bolong.
- **Meja Spoilboard 3D:** Bidang meja MDF abu-abu/cokelat ber-grid 100 mm tepat di `Z = -thicknessMm` di bawah balok, terlihat langsung melalui lubang *through-cut*.
- **Pencahayaan Relief Kayu:** Hitung normal gradien di shader untuk *Phong directional + ambient lighting* dengan tekstur serat kayu prosedural (berbeda untuk `softwood`, `hardwood`, `mdf`, `acrylic`).
- **Model 3D Spindle + Collet + Mata Pisau:** Render rakitan 3D bergerak pada `pos = [x, y, z]` sesuai tipe (`end_mill` silinder, `ball_nose` ujung bola, `v_bit` kerucut sudut `v_angle_deg`, `drill` ujung 118°), lengkap dengan shank & collet di atas flute.
- **Overlay & Kamera:** Jalur potong aktif + rapid transparan + pin merah di `collisions`; mouse drag = orbit 360° (termasuk melihat sisi bawah!), Shift/kanan-drag = pan, wheel = zoom.
- **Fallback Canvas2D:** Emboss normal-shaded relief + lubang spoilboard + pisau & tabrakan bila WebGL tidak didukung.

- [ ] **Step 4: Run test to verify it passes**

Run: `python3 tests/panel_smoke.py`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add src/sket_cnc/ui/sim_renderer_webgl.js tests/panel_smoke.py
git commit -m "feat(sket-cnc): add WebGL 3D solid block, spoilboard, and animated cutter renderer"
```

---

### Task 4: Playback Controller (`sim_player.js`)

**Files:**
- Create: `src/sket_cnc/ui/sim_player.js`
- Test: `tests/panel_smoke.py`

**Interfaces:**
- Consumes: `window.SketSimKernel`, `window.SketSimRenderer`, `onHudUpdate`.
- Produces (`window.SketSimPlayer`):
  - `createPlayer({ canvas, onHudUpdate })`
  - `player.load(camResult, { sheetIndex = 0, side = 'top', focusPartId = null, combinedDoubleSided = false })`
  - `player.play()` / `player.pause()` / `player.togglePlay()` / `player.setSpeed(mult)`
  - `player.seekPercent(pct)` / `player.stepNext()` / `player.stepPrev()`
  - `player.jumpToOperation(passId)` / `player.jumpToNextCollision()`
  - `player.setLayer(name, visible)` / `player.setCameraPreset(preset)` / `player.clear()`

- [ ] **Step 1: Write failing playback tests in `tests/panel_smoke.py`**

Uji `load`, `seekPercent(50)` → `seekPercent(10)` (mundur), `focusPartId`, `combinedDoubleSided: true`, dan `jumpToNextCollision()`.

- [ ] **Step 2: Run test to verify it fails**

Run: `python3 tests/panel_smoke.py`
Expected: FAIL (`SketSimPlayer is undefined`).

- [ ] **Step 3: Implement `src/sket_cnc/ui/sim_player.js`**

Loop `requestAnimationFrame` dengan interpolasi posisi halus antar-segmen, kecepatan `1× / 5× / 10× / 25× / 50×`, auto-pause di 100%, dan throttle update HUD ~15 Hz.

- [ ] **Step 4: Run test to verify it passes**

Run: `python3 tests/panel_smoke.py`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add src/sket_cnc/ui/sim_player.js tests/panel_smoke.py
git commit -m "feat(sket-cnc): add simulation playback, scrubbing, and part-focus controller"
```

---

### Task 5: Live Preview Mata Pisau 2D & 3D (`tool_preview.js`)

**Files:**
- Create: `src/sket_cnc/ui/tool_preview.js`
- Test: `tests/panel_smoke.py`

**Interfaces:**
- Consumes: `canvas` element, objek `tool` (`{ name, tool_type, diameter_mm, flute_length_mm, v_angle_deg, flutes, pass_depth_mm, spindle_rpm }`).
- Produces (`window.SketToolPreview`):
  - `createToolPreview(canvas, { mode = '2d' })` → `preview`
  - `preview.setTool(toolSpec)` (langsung menggambar ulang saat pilih baris pisau, ubah dropdown, atau ketik di form edit)
  - `preview.setMode('2d' | '3d')` (switch instan antara penampang teknis 2D berdimensi vs model 3D berputar/orbit)
  - `preview.dispose()`

- [ ] **Step 1: Write failing tool preview tests in `tests/panel_smoke.py`**

Uji via Playwright:
- `createToolPreview(canvas, { mode: '2d' })` lalu `setTool(...)` untuk keempat tipe (`end_mill`, `ball_nose`, `v_bit`, `drill`) menggambar piksel non-kosong tanpa error.
- `setMode('3d')` berjalan di WebGL maupun saat WebGL dipaksa `null` (Canvas2D shaded 3D fallback, Review Focus #3).
- `setTool({ tool_type: 'v_bit', diameter_mm: 0, v_angle_deg: 0 })` (degeneratif, Review Focus #4) tidak melempar error atau menghasilkan `NaN`.

- [ ] **Step 2: Run test to verify it fails**

Run: `python3 tests/panel_smoke.py`
Expected: FAIL (`SketToolPreview is undefined`).

- [ ] **Step 3: Implement `src/sket_cnc/ui/tool_preview.js`**

- **Mode 2D (Engineering Profile Canvas2D):** Gambar profil simetris pisau (collet + shank + bagian potong/flute sesuai `tool_type`), garis sumbu tengah putus-putus, dan anotasi dimensi bersih (`Ø 6.0 mm`, tinggi flute, sudut `90°` untuk `v_bit`, radius `R3.0` untuk `ball_nose`, sudut ujung `118°` untuk `drill`).
- **Mode 3D (Interactive 3D Cutter):** Render mesh revolusi 3D (collet baja gelap, shank abu-abu metalik, flute karbida mengilap dengan spiral/alur visual sesuai jumlah `flutes`) dengan rotasi lambat & drag-orbit (WebGL1 dengan fallback Canvas2D shaded cylinder/cone/sphere otomatis bila WebGL absen).

- [ ] **Step 4: Run test to verify it passes**

Run: `python3 tests/panel_smoke.py`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add src/sket_cnc/ui/tool_preview.js tests/panel_smoke.py
git commit -m "feat(sket-cnc): add interactive 2D and 3D live tool profile preview"
```

---

### Task 6: Integrasi UI (`index.html`, `style.css`, `app.js`) & End-to-End Verification Gate

**Files:**
- Modify: `src/sket_cnc/ui/index.html` (Tab 2 panel preview pisau 2D/3D, Tab 3/4 mini-preview pisau terpilih, Tab 5 kontrol simulasi 3D lengkap, plus `<script>` lokal)
- Modify: `src/sket_cnc/ui/style.css`
- Modify: `src/sket_cnc/ui/app.js`
- Test: `tests/panel_smoke.py`, `cargo test`, `ruby tests/test_sket_cnc.rb`, `scripts/package_plugin.py`

**Interfaces:**
- Consumes: `window.SketToolPreview`, `window.SketSimPlayer`.
- Produces:
  - **Tab 2 (`#view-tools`):** Kartu **Pratinjau Pisau** (`#tool-preview-canvas`, toggle `#tool-preview-2d-btn` / `#tool-preview-3d-btn`) yang otomatis update saat klik baris di tabel pisau **dan** saat mengetik `input`/`change` di `#tool-form` (`#tool-type`, `#tool-dia`, `#tool-vangle`, `#tool-pass`).
  - **Tab 3 & Tab 4:** Mini-preview pisau 2D/3D saat mengganti dropdown `#ops-profile-tool`, `#ops-drill-tool`, `#vcarve-tool-id`, `#chamfer-tool-id`, `#s3d-rough-tool`, `#s3d-finish-tool`.
  - **Tab 5 (`#view-output`):** Kontrol simulasi 3D lengkap (`#sim-play-btn`, `#sim-prev-btn`, `#sim-next-btn`, `#sim-scrubber`, `#sim-speed`, `#sim-sheet-select`, `#sim-side-select` termasuk opsi `Gabung 3D (2 Sisi)`, `#sim-focus-part-select` untuk mode Fokus 1 Part, `#sim-op-select`, `#sim-collision-btn`, preset kamera `Iso / Atas / Bawah / Depan`, toggle layer `Stok / Spoilboard / Jalur / Pisau / Tabrakan`, dan HUD `X / Y / Z / Pisau / Waktu`).

- [ ] **Step 1: Write failing UI end-to-end tests in `tests/panel_smoke.py`**

Tambahkan skenario Playwright:
1. Di Tab 2: klik baris pisau `vbit_90_12` → `#tool-preview-label` berubah ke nama V-bit; klik `#tool-preview-3d-btn` → mode berubah ke `'3d'`; ubah `#tool-dia` ke `"10"` → preview re-render live tanpa error.
2. Di Tab 5: setelah `generate_cam`, klik `#mode-sim-btn` → kontrol simulasi 3D tampil, scrubber `0 → 50 → 10` mengupdate HUD, tombol `Putar/Jeda` toggle label, dropdown `#sim-focus-part-select` memuat daftar part, dan preset kamera `Bawah` bekerja tanpa error CSP/console.

- [ ] **Step 2: Run test to verify it fails**

Run: `python3 tests/panel_smoke.py`
Expected: FAIL (`#tool-preview-canvas` dan `#sim-play-btn` belum ada).

- [ ] **Step 3: Wire Tab 2, Tab 3/4, and Tab 5 in `index.html`, `style.css`, and `app.js`**

Muat `tool_preview.js`, `sim_kernel.js`, `sim_renderer_webgl.js`, `sim_player.js` sebelum `app.js`; hubungkan semua event listener tanpa `innerHTML` dan tanpa inline style/script.

- [ ] **Step 4: Run full verification gate (RBZ payload + Rust + Ruby + Playwright)**

Run:
```bash
python3 -c "import sys; sys.path.insert(0,'scripts'); import package_plugin; files=[str(p) for p in package_plugin.payload()]; req=['sim_kernel.js','sim_renderer_webgl.js','sim_player.js','tool_preview.js']; assert all(any(f.endswith(n) for f in files) for n in req), files; print('RBZ payload OK')"
cargo test --manifest-path native/backend/Cargo.toml
ruby tests/test_sket_cnc.rb
python3 tests/panel_smoke.py
```
Expected: `RBZ payload OK` dan seluruh test PASS (`0` failures, `0` console/CSP errors).

- [ ] **Step 5: Commit**

```bash
git add src/sket_cnc/ui/index.html src/sket_cnc/ui/style.css src/sket_cnc/ui/app.js tests/panel_smoke.py
git commit -m "feat(sket-cnc): wire 3D cutting simulation and live 2D/3D tool preview in UI"
```

---

## G. Lampiran lanjutan & status eksekusi (11 Desember 2026)

- **Rencana revisi 2 (menggantikan bagian F):** `2026_12_11_cnc_cutting_simulation_plan_2.md` — menambah Task 0 (17 pisau furnitur + preset `plywood_hpl` + field fisik `ToolSpec`) dan Task 7 (overhaul UI WCAG AA / CSP / keyboard-first), selain Task 1–6 dari bagian F.
- **Prototipe interaktif:** `sket_cnc_simulasi_3d_solid_pratinjau_pisau_3d.html` — satu file HTML mandiri berisi CSS (baris 7–279), markup (280–748), kernel pengikisan heightfield nyata, renderer WebGL1 solid, dan pratinjau pisau Canvas2D. Dipakai sebagai referensi visual/teknis, bukan disalin mentah-mentah ke plugin.
- **Status (selesai di sesi ini):** user memberi aba-aba implementasi. Task 0–7 dikerjakan: 17 pisau + `plywood_hpl`, `sim_engine.rs` + `sim_reports` IPC, `sim_kernel.js`, `sim_player.js`, `sim_renderer_webgl.js`, `tool_preview.js`, integrasi UI/CSP/WCAG. Verifikasi: `cargo test` 23/23, `ruby test_sket_cnc.rb` 7 runs/58 asersi, `panel_smoke.py` OK di 1040×720 & 420×520 + skenario modul/XSS/tema, RBZ 21 member SHA-256 `25c2cd85…dfafc5e`. Bug Pass-1/Pass-2 (bagian A–E) **masih terbuka**, kecuali yang tersentuh Task 7 (CSP/XSS/parsing angka).

---

## H. Audit handoff `ef8ba41` — 10 temuan baru (lampiran user, dicatat dulu)

Lampiran: `audit_handoff_full_ef8ba41_2026_12_11.md` (20.186 byte), baseline commit `ef8ba41` vs `20cacd3`, cakupan 29/29 file, Audit ID `AUD-SKET-CNC-EF8BA41-2026-12-11`. **Status: dicatat, perbaikan menyusul.**

- AUD-01 P0 — kontrak `createRenderer({canvas})` / `setKernel` vs `setData` → simulasi blank.
- AUD-02 P0 — toolpath 0 garis, mesh beku, dinding bolong, sisi bawah ter-discard, kamera mati.
- AUD-03 P0 — payload `tools`, `activeTool`, `currentSegIndex`, `cam.sim_reports` putus.
- AUD-04 P0 — false-positive `rapid_collision` pada retract vertikal pisau non-datar.
- AUD-05 P0 — `G0 X Y Z` gabungan, ganti pisau tanpa retract, GRBL tanpa `M0`. **Sedang dikerjakan di sesi ini di `post_processor.rs`.**
- AUD-06 P0 — arbitrary file write / extension bypass / symlink di exporter.
- AUD-07 P0 — `safety_checks` error tidak memblokir ekspor.
- AUD-08 P0 — `model_scanner.rb` pocket buntu/sisi bawah/dinding/transform + pin registrasi.
- AUD-09 P1 — skala `depthScale`, fokus part, rumus tool, preview lipat, duplikasi T4–T6.
- AUD-10 P1 — kebocoran WebGL/RAF, overlay blokir drag, MaxRects gap 0 mm, tab Edge 0, OOM input, worker tak di-reap. **Gap MaxRects sedang dikerjakan di sesi ini di `phase1_prep.rs`.**

Urutan perbaikan menurut lampiran: Batch 1 simulasi/preview → Batch 2 keamanan ekspor/host Ruby → Batch 3 fisika CAM/post-processor → Batch 4 code standards/packaging.

**Status lanjutan (selesai):** user meminta seluruh temuan diperbaiki lalu di-push ke `main`. Perbaikan dijalankan paralel: Rust (AUD-04/07/08-pin/10-tab), Ruby (AUD-06/07/08-scanner/09-10), modul JS (AUD-01/02/04/09/10), UI + smoke (AUD-03/07/09/10). Gate hijau: `cargo test` 36/36, `ruby tests/test_sket_cnc.rb` 17 runs/108 asersi, `panel_smoke.py` OK, harness JS 31/31. RBZ 21 member SHA-256 `c56c1eb1…b1c9`. AUD-09 rumus tool `drill` (59°), `tapered_ball` (5,26°), `roundover`, floor tebal, dan preview 2D/3D pisau sudah ikut diperbaiki. Yang masih belum: validasi di SketchUp Desktop aktif dan uji mesin fisik.
