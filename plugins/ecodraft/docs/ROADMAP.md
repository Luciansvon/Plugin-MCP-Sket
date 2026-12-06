# Peta Jalan Pengembangan EcoDraft

Rencana bertahap ini memprioritaskan manfaat tercepat pengganti SketchUp LayOut sebelum membangun alat gambar/edit interaktif penuh. Seluruh rincian fitur mengacu ke [Cetak Biru EcoDraft](BLUEPRINT.md).

[Rencana implementasi M0–M4](superpowers/plans/2026-12-05-ecodraft-implementation.md) menetapkan urutan kerja, pemilik modul, acuan kode CADCraft, dan bukti untuk setiap tahap.

[Bukti verifikasi 0.2.0](VERIFICATION.md) mencatat fitur yang dijalankan, batas pengukuran, dan area penyempurnaan.

## Ringkasan Milestone

| Tahap | Status | Fokus & Hasil Utama | Kriteria Lulus (Definition of Done) |
| --- | --- | --- | --- |
| **M0 — Rancangan & Fondasi** | Fondasi 0.2.0 diuji di Desktop. | Cetak biru revisi lengkap, struktur resmi `plugins/ecodraft/`, pekerja Rust dasar, dan konektor Hub MCP. | `cargo test --locked`, `scripts/build_rbz.py`, `scripts/dev_check.py --offline`, audit DEV-INFRA, dan pemanggilan job melalui Hub di SketchUp Desktop. |
| **M1 — Proyeksi, Skala ISO, Potongan, HLR, & Ekspor PDF/DXF** | Implementasi awal 0.2.0 | `metadata_reader.rb` (4 kamus), `extractor.rb` (mesh, `ArcCurve`, `SectionPlane`, koreksi cermin), modul Rust `scene3d`, `hlr`, `export_pdf`, `export_dxf`, proyeksi **Sudut Ke-1 & Ke-3**, skala ISO `1:1` s.d. `1:500` + pembesaran `2:1`–`10:1` + skala anotatif, 10 lapisan (termasuk `99_DEFPOINTS`), pustaka 12+ arsiran material (opsi kecualikan *hardware*), kop gambar dinamis + batang skala, profil cetak (Monokrom/Abu-Abu/Warna), ekspor **Vector PDF / Clean DXF / SVG / PNG**, serta pratinjau `UI::HtmlDialog` **Apple kaca cair**. | Satu klik dari SketchUp menghasilkan **Vector PDF** dan **Clean DXF** (`ARC`/`CIRCLE` asli, 10 lapisan, skala `1:1` atau kertas) yang presisi `≤ 0,01 mm` pada fixture grup bersarang & komponen cermin, dengan tinggi teks cetak konsisten antar skala viewport. |
| **M2 — Kanvas GPU, OSNAP, Dimensi Lengkap, & Jangkar Anti-Putus** | Implementasi awal 0.2.0 | Kanvas 2D berakselerasi GPU `60+ FPS` berpenggaris mm & sakelar `LWT`, simpan/muat proyek `.ecodraft`, **OSNAP R-Tree** (`F3`, 11 mode tangkap), `Ortho`/`Polar`/`Grid` (`F8`/`F10`/`F7`), kalkulator rumus langsung, **dimensi lengkap** (`DLI`, `DAL`, `DCO`, `DBA`, `DOR` koordinat bor, `DAN`, `DRA`, `DDI`, `DAR`, toleransi, awalan/akhiran), dimensi otomatis 3-lapis, jangkar `AnchorRef` (`Bound`/`ReboundViaFallback`/`Detached`), serta sorot dua arah 2D↔3D. | Pan/zoom stabil `60 FPS` pada `50.000+` segmen; pencarian OSNAP `< 1 ms`; saat model 3D diubah ukurannya lalu di-*Sync*, seluruh dimensi otomatis terhitung ulang dan tetap `Bound` (atau `ReboundViaFallback` bila sempat *Explode*). |
| **M3 — Alat Edit 2D, Ragam Potongan Lanjut, & Simbol Produksi** | Implementasi awal 0.2.0 | Alat gambar (`L`, `PL`, `XL`, `REC`, `POL`, `C`, `A`, `EL`, `SPL`, `REVCLOUD`) & alat ubah (`M`, `CO`, `RO`, `SC`, `MI`, `TR`, `EX`, `O`, `F`, `CHA`, `AR`, `S`, `X`, `J`, `DI`, `AA`, Blok 2D), pandangan pembantu (*Auxiliary View*), potongan setengah/bertingkat/lokal, **garis putus pemendek (`Break View`)**, **kotak detail**, simbol arah serat/pelapis tepi/engsel/elevasi/grid, serta pustaka simbol *Scrapbook* & satu-klik detail sambungan `Joinery`. | Mampu menyelesaikan 1 set gambar kerja furnitur lengkap (tampak 4 arah, potongan bertingkat berarsir material, detail sambungan `1:2`, simbol produksi, dimensi koordinat/3-lapis, awan revisi) tanpa membuka LayOut atau AutoCAD. |
| **M4 — Multi-Lembar Master, Tabel BOM Hidup, & Orkestrasi MCP** | Implementasi awal 0.2.0 | Lembar induk (*Master Sheet*) berbagi kop & zona tepi, preset lembar siap pakai, penomoran otomatis, tabel daftar potong hidup dari `BOM Workshop` + balon bermagnet, serta perintah tata letak lembar otomatis via Hub MCP (`draft_*` tools). | Perubahan jumlah/ukuran komponen di 3D langsung memperbarui tabel BOM & balon di lembar kerja; asisten AI lewat Hub MCP dapat menyusun draf 3 lembar kerja A3 otomatis dengan tetap menghormati mode **Hanya lihat**. |

---

## Skenario Pengujian Wajib per Tahap

1. **Uji Skala ISO & Skala Anotatif (M1–M2):** Taruh dua viewport berskala berbeda (`1:20` dan detail `1:2`) di satu lembar A3, lalu ukur tinggi teks & panjang panah pada hasil ekspor PDF untuk memastikan ukuran cetaknya identik dalam milimeter kertas.
2. **Uji Proyeksi Sudut Ke-1 vs Ke-3 & Potongan Lanjut (M1 & M3):** Uji susunan tampak Depan/Atas/Samping pada kedua standar proyeksi, plus potongan bertingkat, `Break View` berdimensi asli, dan pengecualian arsiran pada sekrup/engsel.
3. **Uji Ketahanan Parametrik `AnchorRef` (M2+):** Ubah panjang/tebal komponen memakai `CadOps` serta pecah/gabung ulang grup, tekan **Sync 3D**, dan pastikan dimensi serta koordinat titik bor `DOR` terhitung ulang tepat (`Bound` / `ReboundViaFallback` / `Detached`).
4. **Uji Komponen Bersarang & Cermin (M1+):** Uji model dengan 5 lapis grup bersarang yang memakai komponen hasil *flip/mirror* untuk memastikan arah normal potongan, busur `ArcCurve`, dan arsiran tetap benar.
5. **Uji Kepadatan Tinggi Kanvas & OSNAP (M2+):** Muat gambar berisi `> 50.000` segmen dan verifikasi pan/zoom `60+ FPS` serta waktu tangkap OSNAP `< 1 ms`.
6. **Uji Lintas CAD, Profil Cetak, & Simpan `.ecodraft` (M1–M2):** Verifikasi hasil DXF skala `1:1` (`ARC`/`CIRCLE` asli, 10 lapisan tanpa `99_DEFPOINTS` saat cetak), PDF profil monokrom vs berwarna, dan simpan/buka ulang berkas `.ecodraft`.

Rincian daftar uji tiap tahap tercatat di [Panduan Pengujian](../tests/README.md).
