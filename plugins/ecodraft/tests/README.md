
# Uji EcoDraft

Jalankan dari folder EcoDraft.

| Pemeriksaan | Perintah |
| --- | --- |
| Worker dan HLR | cargo test --locked --manifest-path native/backend/Cargo.toml |
| Semua 52 perintah, 11 mode OSNAP, dan regresi | node tests/tool_audit.cjs .artifacts/tool-audit.json |
| Aritmetika, perintah, detail, dan jangkar | node tests/commands_test.cjs |
| Simpan/buka, validasi, dan pembatalan worker | ruby tests/test_store.rb |
| Browser dengan callback yang meniru SketchUp | uv run --with playwright python tests/panel_smoke.py --output .artifacts/panel |
| Bangun paket | python scripts/build_rbz.py |
| Ukur isi PDF, DXF, SVG, dan PNG melalui worker dalam RBZ | python tests/artifact_smoke.py --rbz dist/ecodraft-0.3.2-windows-x64.rbz --output .artifacts/artifacts |
| Uji seleksi, pratinjau, dan penempatan manual memakai geometri worker | uv run --with playwright python tests/panel_interaction.py --worker PATH_KE_WORKER_RBZ.exe --output .artifacts/interaction |
| Benchmark viewport Hybrid, zoom, edit, dimensi, dan sorotan | uv run --with playwright python tests/panel_performance.py --cpu --output .artifacts/performance.json |

Uji artefak memakai pypdf untuk membaca operator vektor dan teks PDF. Pemeriksaan SVG membandingkan warna muka dan balik pada tiga mode viewport. Uji Chromium/Edge memeriksa menu klik kanan pada kanvas, objek, dan viewport, ukuran panel kecil, Shift+F10, serta rekomendasi, dua pemakaian alat berturut-turut, Move dengan pratinjau dan Undo, dimensi, dan warna piksel. Pakai `--model-document .artifacts/artifacts/isometric-document.json` pada uji panel untuk klik garis 600 mm dan kurva R20 dari worker dalam RBZ. Panel menyimpan `isometric-measured.json`. Teruskan berkas itu ke `artifact_smoke.py --dimension-document` untuk memeriksa teks ukuran pada PDF, posisi kepala panah pada kurva, arah leader, dan persilangan dengan dimensi linier pada fixture.

Setelah menambahkan target `wasm32-unknown-unknown` dan membuat RBZ, ekstrak paket ke folder uji. `panel_smoke.py` dan `panel_interaction.py` menerima `--panel` menunjuk ke `ecodraft/ui/index.html` dari paket. Untuk `panel_interaction.py`, gunakan juga `--worker` menunjuk ke `.exe` dalam `ecodraft/bin` dan `--require-kernel`. Uji memeriksa bahwa panel memanggil fungsi Rust, skala dan posisi tampak turunan mengikuti tampak induk, serta tautan bertahan saat proyek dibuka ulang.

## SketchUp Desktop

`tests/sketchup/drafting_probe.rb` menguji Trim, Ukur, Dimensi, dan Teks di HtmlDialog pada model uji yang dibuat melalui Hub. Skrip membutuhkan satu viewport Atas pada 1:5 dari panel berukuran 600 × 350 × 18 mm. Buat fixture melalui MCP `new_model`, `create_box` bernama `EcoDraft Uji 600`, `draft_start`, lalu tunggu `draft_job_status`. Panggil `EcoDraftDraftingProbe.run` dengan direktori bukti dan persistent ID grup fixture dari SketchUp. Laporan JSON menyimpan versi CEF, ukuran pada layar, dan geometri hasil. Tutup tab uji melalui MCP `close_model` setelah bukti tersimpan.

```powershell
.\tests\sketchup\run_native.ps1 -Evidence .artifacts/native-2027
```

Perintah ini memasang paket ke folder uji dan membuka salinan fixture pada proses SketchUp baru. Laporan `native-result.json` memuat versi, geometri cermin, warna material, potongan, Hub dengan Hanya lihat, ekspor, dan pengujian perintah di HtmlDialog.

Untuk sesi yang sudah terbuka, pasang EcoDraft dengan installer ekosistem, lalu jalankan `tests/live_smoke.py` dengan `--expect-model`, `--rbz`, dan `--output`. Opsi nama memastikan pengujian memakai model yang dimaksud. Skrip membaca model dan menulis hasil ke folder ekspor EcoDraft, lalu menyalin berkas ke bukti proyek.

Dari root monorepo, `python scripts/dev_check.py --offline` memeriksa ekosistem dan pemasangan sementara. Simpan bukti serta hasil audit di direktori artefak.
