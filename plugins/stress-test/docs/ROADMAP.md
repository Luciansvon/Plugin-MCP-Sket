# Roadmap StressTest Plugin

**Status 6 Desember 2026.**
- Fondasi repositori (`#0`), penetapan target SketchUp Desktop (`#2`, minimal **SketchUp 2025**, uji awal **SketchUp 2027**), pendaftaran ekstensi (`#5`), tombol **Cek Dimensi** (`#8`), panel samping modern (`#10`), penamaan grup & duplikat berbasis ukuran (`#33`), menu Bahan/Tumpuan/Beban & pemilih sisi 3D (`#17`), serta jembatan pekerja Rust (`v0.3.2`) sudah berjalan di `plugins/stress-test/`. [Target SketchUp](target-sketchup.md) · [Integrasi SketchUp MCP](MCP-INTEGRATION.md)
- Jalur REA Autodesk Inventor (`#12`–`#15`), skenario papan acuan `1381 × 994 × 20 mm` (`#1`, `#3`), dan nilai acuan beserta batas toleransi resmi (`#4`, `#45`) sudah selesai. [Indeks REA Inventor](rea-inventor/README.md) · [Nilai Acuan](../tests/balok-acuan/nilai-acuan.md)
- Keputusan mesin hitung & kontrak data (`#16`, PR `#44`: **Gmsh + CalculiX `C3D10`** *out-of-process*) sudah disinkronkan dan sedang dilanjutkan implementasinya ke Tahap 3 (`#18`, `#19`, `#20`) serta Tahap 4 (`#21`). [Keputusan Mesin Hitung](keputusan-mesin-hitung.md)

Target awalnya satu kasus papan acuan yang bisa diuji ulang di SketchUp Desktop dan dicocokkan hasilnya dengan rumus tangan maupun kunci jawaban dari Autodesk Inventor. Pengguna memilih tumpuan dan beban, melihat nilai tegangan serta lendutan, lalu memutar simulasi perubahan bentuk dan proses retak saat model kegagalan material tersedia.

## Tahap pengembangan

Alur dibagi ke **6 Tonggak Tahap** agar jalur pengaya SketchUp dan jalur REA Autodesk Inventor berjalan bersamaan tanpa saling menunggu.

| Tahap | Jalur & Nomor Isu | Bukti selesai |
| --- | --- | --- |
| **Tahap 0: Persiapan & Penyambutan Rekan** | `#2` (selesai), `#5` (PR `#7`), `#8` (PR `#9`), `#11` | Paket `.rbz` terpasang dan tombol **Cek Dimensi** lolos uji pada SketchUp 2025 serta 2027; panduan kerja berdua dan peta jalan REA tersedia. |
| **Tahap 1: Panel Awal, Papan Acuan & REA Inventor** *(Paralel)* | Jalur SketchUp: `#10`, `#1`, `#3` · Jalur REA Inventor: `#12`, `#13`, `#14`, `#15` · Titik temu: `#4` | Panel samping menampilkan **Objek & Ukuran** nyata; papan acuan `1381 × 994 × 20 mm` dan skenario bebannya ditetapkan; laporan REA Inventor Tahap 1–4 selesai; rumus tangan dan hasil pembanding Inventor dicocokkan dengan toleransi resmi. |
| **Tahap 2: Keputusan Mesin Hitung & Kontrak Data** | Bersama: `#16` (PR `#44`) | Hasil riset kandidat mesin hitung (74 sumber terverifikasi) terdokumentasi di [keputusan-mesin-hitung.md](keputusan-mesin-hitung.md), lengkap dengan arsitektur pilihan **Gmsh + CalculiX** dan kontrak data panel ↔ mesin hitung ↔ layar 3D. |
| **Tahap 3: Analisis Elastis Nyata & Peta Warna 3D** *(Paralel)* | `#17` (selesai), `#33` (selesai), `#18`, `#19`, `#20` | Menu bahan, tumpuan, dan beban aktif; penamaan grup dan duplikat berbasis ukuran (`#33`) rapi di panel; geometri SketchUp tersambung ke mesin hitung (`#18`); peta warna tegangan (MPa) dan lendutan (mm) tampil di layar 3D (`#19`); hasil uji 3 arah (SketchUp vs rumus tangan vs Inventor) masuk batas toleransi di SketchUp 2025 dan 2027 (`#20`). |
| **Tahap 4: Pemutaran Simulasi Kenaikan Beban** | `#21`, `#26` | Rekaman layar 3D menunjukkan perubahan peta warna tegangan dan lendutan secara mulus saat pemutaran mengikuti kenaikan beban (`#21`), serta pengguna dapat mengatur sudut kamera dan mengekspor animasi simulasi ke video **MP4** (`#26`). Jika prototipe awal memakai gambaran retak sebelum hitungan retak siap, wajib tampilkan label **Ilustrasi retak**. Visualisasi kegagalan mengutamakan animasi lepas/patah; anotasi pin hanya cadangan saat animasi tidak dapat dibuat. |
| **Tahap 5: Pertumbuhan Retak & Kesiapan Rilis** | `#22`, `#23`, `#39` | Studi kelayakan dan data pembanding pertumbuhan retak/patah selesai; pemeriksaan repositori dan dry run kemas rilis `.rbz` berjalan melalui `B.I.M.A-DEV-INFRA`; serta fitur cek pembaruan otomatis pengaya (`#39`) tersedia. |

**Kasus pertama yang disepakati.** Model papan acuan memakai berkas papan uji yang sudah ada (`papan-test.skp`) berukuran **1381 × 994 × 20 mm** sebagai satu `Group` utuh, satu ujung dijepit penuh dan sisi bebas diberi gaya beban terukur (`#1`, `#3`). Hasilnya diuji tiga arah: rumus tangan (`#4`), kunci jawaban Autodesk Inventor (`#15`), dan StressTest Plugin (`#20`). Catat model, material, satuan, konfigurasi, dan hasil di [panduan pengujian](../tests/README.md).

**Keputusan integrasi.** Berdasarkan REA Inventor (`#12`–`#14`), nilai acuan (`#4`), dan keputusan mesin hitung (`#16`), pendekatan terpilih adalah eksekusi sidecar *out-of-process* **Gmsh (`C3D10`) → CalculiX (`ccx`)** yang dikoordinasikan oleh worker Rust melalui kontrak JSON v1. Simpan pembaruan dan hasil uji lanjutan di `docs/` dan `tests/`.

## Pembagian kerja berdua

- **Jalur SketchUp & Tampilan (`@Luciansvon`):** Menyiapkan panel samping (`#10`), alat pilih bidang/sisi di ruang 3D (`#17`), fitur penamaan grup & duplikat (`#33`), jembatan data dan peta warna 3D (`#18`, `#19`), serta pemutaran simulasi, pengaturan sudut kamera, dan ekspor video MP4 (`#21`, `#26`).
- **Jalur REA Autodesk Inventor & Validasi 2025 (`@akmalyaafi2006-web`):** Menguji paket `.rbz` PR `#7` & `#9` di SketchUp 2025, membedah alur kerja, masukan, jaring hitung, dan visual Autodesk Inventor (`#12`–`#14`), menjalankan uji papan acuan di Inventor sebagai kunci jawaban pembanding (`#15`), serta merangkum keputusan mesin hitung (`#16`).
- **Bersama:** Menyepakati model dan skenario beban (`#1`, `#3`), batas toleransi (`#4`), validasi 3 arah (`#20`), dan saling memeriksa lewat pull request kecil dengan bukti yang jelas. Lihat aturan lengkap di [panduan alur kerja tim](alur-kerja-tim.md) dan [indeks REA Inventor](rea-inventor/README.md).

## Pemakaian B.I.M.A-DEV-INFRA

Struktur di bawah diperiksa pada commit `07ab308`. [Pohon repo DEV-INFRA](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/tree/07ab3086e79a8daff13f225fd587d4cd5fea75ba)

| Kebutuhan | Yang tersedia dan cara memakainya |
| --- | --- |
| Audit repo | `repository-audit` berjalan terpusat dari root `Plugin-MCP-Sket` melalui `.bima/audit.json` dan workflow caller reusable. [Kontrak audit repo](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/docs/standards/REPOSITORY-AUDIT.md) |
| Struktur dan bukti | `templates/project/` memberi contoh konfigurasi. `automation/` dan `schemas/` menyediakan alat serta kontrak bukti. Kasus uji, data material, metrik lendutan, dan pembanding tetap milik plugin. [Template proyek](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/docs/standards/PROJECT-TEMPLATE.md) · [Kontrak benchmark](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/docs/standards/BENCHMARK-FRAMEWORK.md) |
| Keamanan workflow dan rilis | Katalog mencantumkan template keamanan dan publikasi rilis berstatus eksperimental. Build dan uji `.rbz` dijalankan dari proyek plugin dan pipeline ekosistem `scripts/dev_check.py`. [Katalog workflow](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/catalog/workflows.json) · [Kontrak rilis](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/docs/standards/RELEASE.md) |

Catat kendala SketchUp, model, dan solver di repo plugin. Laporkan kegagalan yang berasal dari workflow atau runner bersama ke DEV-INFRA. Jika penyebab yang sama terverifikasi pada dua proyek atau lebih, tautkan kasusnya ke catatan global.
