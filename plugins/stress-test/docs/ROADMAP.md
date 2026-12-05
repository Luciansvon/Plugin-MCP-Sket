# Roadmap StressTest Plugin

**Status 30 November 2026.** Fondasi repo sudah di `main`. [Commit struktur awal](https://github.com/Luciansvon/StressTest-Plugin/commit/d289a73a089c5b6ec318de067bf581b5b6bffefb)

Target awalnya satu kasus yang bisa diuji ulang di SketchUp Desktop. Pengguna memilih tumpuan dan beban, melihat nilai tegangan serta lendutan, lalu memutar proses retak saat model kegagalan material tersedia.

## Tahap pengembangan

Estimasi awal untuk dua kontributor paruh waktu. Jadwal analisis bergantung pada ketersediaan data acuan dan mesin hitung.

| Tahap | Estimasi | Bukti selesai |
| --- | --- | --- |
| 0. Fondasi repo | Selesai | `src/`, `docs/`, dan `tests/` tersedia di `main`. |
| 1. Tentukan target dan kasus acuan | 2–4 hari kerja untuk brief dan acuan awal | Satu versi SketchUp Desktop, satu model balok, satu material, serta tumpuan dan beban yang dicatat dengan satuan. Nilai acuan dan toleransi ditentukan sebelum tes. |
| 2. Ekstensi terpasang dan analisis elastis | 2–4 minggu setelah pendekatan dipilih | Paket `.rbz` terpasang di versi target. Model menampilkan peta tegangan (MPa) dan lendutan ujung (mm). Tabel membandingkan hasil hitung dan nilai acuan pada beberapa beban. |
| 3. Putar hasil analisis | 1–2 minggu | Rekaman viewport memperlihatkan perubahan tegangan dan lendutan saat pemutaran mengikuti kenaikan beban. Jika fitur prototipe memakai retak yang digambar, tampilkan label **Ilustrasi retak**. |
| 4. Hitung pertumbuhan retak | Alokasikan 1 minggu awal untuk memeriksa data uji dan kelayakan | Satu kasus uji material dengan pembanding yang tersedia. Laporan mencocokkan beban ketika retak mulai dan jalur retaknya dengan data acuan. Paket uji internal memutar hasil terhitung. |

**Kasus pertama yang diusulkan.** Balok persegi panjang, satu ujung dijepit dan ujung bebas dibebani. Bandingkan lendutan ujung dengan rumus balok pada rentang elastis. Catat model, material, satuan, konfigurasi, dan hasil di [panduan pengujian](../tests/README.md).

**Keputusan integrasi.** Setelah kasus acuan ditentukan, teliti cara perhitungan dan integrasinya ke SketchUp. Jika ada beberapa pendekatan yang masuk akal atau kelayakan integrasinya belum jelas, kumpulkan minimal 50 sumber relevan sebelum memilih arsitektur. Bandingkan kompatibilitas, lisensi, kebutuhan instalasi, dan bukti kemampuan menghitung kasus acuan serta pertumbuhan retak. Simpan hasil keputusan di `docs/`.

## Usulan pembagian kerja

- **Desain dan validasi.** Siapkan model `.skp`, kasus beban, alur panel, dan bukti hasil yang terlihat di SketchUp.
- **Implementasi.** Siapkan paket ekstensi, hubungkan hitungan, dan hasilkan log serta tabel perbandingan.
- **Bersama.** Sepakati nilai acuan dan toleransi sebelum uji. Tinjau perubahan lewat pull request kecil dengan bukti yang bisa diperiksa rekan.

## Pemakaian B.I.M.A-DEV-INFRA

Struktur di bawah diperiksa pada commit `07ab308`. [Pohon repo DEV-INFRA](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/tree/07ab3086e79a8daff13f225fd587d4cd5fea75ba)

| Kebutuhan | Yang tersedia dan cara memakainya |
| --- | --- |
| Audit repo | `repository-audit` berstatus beta. Saat memasang CI, gunakan caller tipis dengan SHA DEV-INFRA yang ditinjau. Kirim daftar berkas wajib melalui `.bima/audit.json` dan simpan `result.json` serta `report.md` dari eksekusi. [Kontrak audit repo](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/docs/standards/REPOSITORY-AUDIT.md) |
| Struktur dan bukti | `templates/project/` memberi contoh konfigurasi. `automation/` dan `schemas/` menyediakan alat serta kontrak bukti. Kasus uji, data material, metrik lendutan, dan pembanding tetap milik plugin. [Template proyek](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/docs/standards/PROJECT-TEMPLATE.md) · [Kontrak benchmark](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/docs/standards/BENCHMARK-FRAMEWORK.md) |
| Keamanan workflow dan rilis | Katalog mencantumkan template keamanan dan publikasi rilis berstatus eksperimental. Build dan uji `.rbz` dijalankan dari proyek plugin. Rencanakan dry run publikasi setelah paket dan bukti siap. [Katalog workflow](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/catalog/workflows.json) · [Kontrak rilis](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/docs/standards/RELEASE.md) |

Catat kendala SketchUp, model, dan solver di repo plugin. Laporkan kegagalan yang berasal dari workflow atau runner bersama ke DEV-INFRA. Jika penyebab yang sama terverifikasi pada dua proyek atau lebih, tautkan kasusnya ke catatan global.
