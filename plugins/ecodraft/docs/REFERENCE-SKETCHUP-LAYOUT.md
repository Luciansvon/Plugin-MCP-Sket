# Referensi SketchUp LayOut untuk EcoDraft

Audit 6 Desember 2026 memakai LayOut 2027 build 27.0.277 dan REA 7.0.0. REA memeriksa resource `LayOut.exe`, resource `LayOutAPI.dll`, dan paket `.layout` yang dibuat khusus untuk pengujian. Alur runtime diuji melalui API resmi pada salinan SKP berukuran 600 × 350 mm. Cakupan runtime adalah operasi SDK. Gestur GUI dirujuk dari bantuan SketchUp. [API viewport](https://extensions.sketchup.com/developers/layout_c_api/layout/sketchupmodel_8h.html) · [Viewport di LayOut](https://help.sketchup.com/en/layout/sketchup-models-layout)

## Temuan dan penerapan di EcoDraft

| Bagian | Hasil uji LayOut 2027 | Penerapan di EcoDraft |
| --- | --- | --- |
| Referensi dan Scene | Dua Scene tersimpan menghasilkan tiga pilihan viewport, termasuk tampak terakhir yang disimpan. Mengubah kamera menandai override. Reset memulihkan kamera Scene. | Tambahkan pilihan Scene pada penempatan manual. Simpan identitas model, Scene, dan pengaturan viewport secara terpisah. Sync memperbarui isi tampak yang terhubung. |
| Bingkai dan skala | Sisi 600 mm menjadi 120 mm pada 1:5. API pengubah batas umum mengubahnya menjadi 150 mm meski flag Preserve Scale aktif. Mengatur kembali skala 1:5 mengembalikannya ke 120 mm. | Pisahkan ukuran bingkai, posisi isi, dan skala dalam dokumen. Saat skala terkunci, perubahan pegangan bingkai hanya mengubah area klip. Rust mempertahankan transformasi dan skala induk-turunan. |
| Jangkar dimensi | Dua titik model 3D ditautkan melalui ConnectionPoint. Auto-Scale memakai rasio 0,2. PDF mencetak `23.62"`, pembulatan panjang 600 mm dalam inci. | Lanjutkan penggunaan jangkar EcoDraft dengan identitas viewport dan geometri. Saat Sync atau ubah skala, proyeksikan ulang titik sumber dan pertahankan angka dalam mm. Tampilkan status tautan yang putus dan sediakan penyambungan ulang. |
| Render viewport | Raster, Hybrid, dan Vector masing-masing menandai viewport perlu dirender setelah mode berubah. Ketiganya menyelesaikan render dan membersihkan status tersebut. | Gunakan hasil render yang tersimpan saat penunjuk bergerak, saat Move, dan selama zoom. Jadwalkan render ulang saat model, kamera, atau gaya berubah. Pisahkan resolusi pratinjau dari keluaran cetak. |

Perilaku **Preserve Scale on Resize** pada antarmuka LayOut dirujuk dari dokumentasi. Angka 120 dan 150 mm berasal dari pemanggilan setter batas umum SDK. Ini menjadi kasus regresi untuk memastikan resize bingkai EcoDraft mempertahankan skala secara eksplisit. [API viewport](https://extensions.sketchup.com/developers/layout_c_api/layout/sketchupmodel_8h.html) · [Panduan dimensi](https://help.sketchup.com/en/layout/marking-dimensions) · [Panduan render](https://help.sketchup.com/en/layout/rendering-models)

## Urutan implementasi

1. Perluas snapshot Ruby dengan sumber model dan Scene. Uji dua viewport dari satu model, lalu ubah kamera hanya di satu viewport dan reset ke Scene.
2. Tambahkan batas klip dan ukuran bingkai pada dokumen EcoDraft. Gunakan kembali transformasi Rust dan fungsi `viewportFrame` serta `placedView` di panel. Uji panjang di kertas tetap 120 mm pada 1:5 saat bingkai di-resize, dipindah, dan disimpan ulang.
3. Uji dimensi satu viewport sesudah Sync, penggantian Scene, dan perubahan render. Pastikan ukuran sumber 600 mm tetap 600 mm sampai geometrinya berubah. Uji juga titik yang dihapus, garis kertas, radius, dan PDF.
4. Ukur render ulang per perubahan Scene, serta per frame saat pengguna menggeser dan memperbesar. Gunakan fixture Hybrid 20.400 garis dari uji EcoDraft sebagai pembanding.

## Bukti

Artefak ada di `.artifacts/ecodraft-layout-rea` dari root monorepo.

- `rea-mcp-verified.json` merekam handshake REA 7.0.0 dari konfigurasi Codex. `rea-config-activation.json` mencatat lokasi cadangan launcher, konfigurasi, dan skill.
- `layout-exe-resources.json` menyimpan bukti REA `ev_917c511e2c0214e27a16686b32e1c51fe868d32aae34d8d79bcb433ba83627ac`.
- `layout-sdk-resources.json` menyimpan bukti REA `ev_d5a80d856ac9753be183d5eda74023d3878595dd5dd67adf97d7ba7e0091b675`.
- `probe_layout.py` membuat `panel-fixture.skp`, `panel-fixture.layout`, dan `panel-fixture.pdf`. `layout-sdk.json` menyimpan hasil pengujian SDK.
- `layout-document-rea.json` menyimpan inspeksi kontainer ZIP `.layout` dengan bukti REA `ev_3219679d1db05783a7129a4b627122b73c195aeb1fa3965976e0ae97a811146f`.
