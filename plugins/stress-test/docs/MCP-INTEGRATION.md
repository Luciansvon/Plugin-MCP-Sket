# StressTest di SketchUp MCP

StressTest mendaftar sebagai `luciansvon_stress_test`. Muat ekstensi dari RBZ atau sinkronkan dengan installer ekosistem. Panel **StressTest** tersedia melalui tombol pengaya di Hub dan melalui menu ekstensi SketchUp.

## Coba pengukuran

1. Bangun paket Windows x64 dengan `python scripts/build_rbz.py`. Pasang berkas di `dist/` lewat Extension Manager.
2. Pilih satu Group atau Component pada SketchUp.
3. Panggil `inspect_selection` untuk dimensi part dan `material_catalog` untuk opsi material dan tumpuan.
4. Panggil `measure_selection_start` lalu teruskan `job_id` ke `backend_job_status`. Hasil Rust berisi `min_mm`, `max_mm`, `size_mm`, dan jumlah titik.
5. Gunakan `backend_job_cancel` untuk menghentikan job aktif dan `backend_status` untuk mengecek ketersediaan backend.

`inspect_selection` mengukur part mengikuti sumbu lokalnya. `measure_selection_start` membaca delapan sudut kotak batas definisi, menerapkan transform instance dan konteks edit, lalu mengukur kotak pembatas sejajar sumbu dunia. Angka ini dipakai untuk memeriksa frame geometri sebelum analisis. Validasi lendutan dan tegangan mengikuti roadmap dan kasus uji acuan repo. [Roadmap](ROADMAP.md) · [Pengujian StressTest](../tests/README.md)

Backend dibangun melalui Cargo dengan lockfile. Ruby memulai worker satu kali per pengukuran serta memeriksa ID job dan checksum executable. Hub menjadi jalur pendaftaran dan panggilan alat. Semua alat pada pengaya ini membaca model. Untuk uji instalasi, jalankan `python scripts/install_local.py --target <folder-Plugins-uji>`. Installer Hub menerima flag yang sama.
