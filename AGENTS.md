# AGENTS.md

Gunakan [peta monorepo](docs/Project_Folders_Structure_Blueprint.md) untuk memilih folder Hub, pengaya, dan template Rust.

Baca [arsitektur](ARCHITECTURE.md) untuk scope dan kontrak antarproses. Keputusan dan insiden terkait extension ini dicatat di repo ini. Gunakan B.I.M.A-DEV-INFRA untuk audit dan proses lintas project.

- Bagi kepemilikan pekerjaan per modul. Gunakan model sub-agent yang tersedia di runtime saat sesi berjalan. Koordinator memegang kontrak bersama, integrasi, dan verifikasi akhir.
- Panggilan SketchUp Ruby API wajib berjalan di main thread. Validasi input Ruby dan bungkus tiap perubahan geometri atau material dalam satu operasi Undo.
- Bridge hanya mengikat `127.0.0.1`, menyala otomatis secara bawaan saat SketchUp dibuka (tetap dapat dimatikan atau dinyalakan manual lewat menu/panel), dan memeriksa token sesi. Keluaran render ditulis ke folder yang dipilih extension.
- Sertakan bukti dari log uji, hasil audit, atau paket build. Bedakan uji di luar aplikasi dan uji SketchUp Desktop.
- Terapkan [Standar UI Ekosistem](docs/UI-STANDARD.md) saat menambah atau mengubah antarmuka Hub, pengaya, dan template. Setiap teks baru harus membantu tindakan, keputusan, status, atau pemulihan. Sertakan bukti tampilan pada ukuran awal dan minimum dialog.

## Audit dan Pengujian Standar

Ikuti kontrak dan alur terpadu di [Kontrak Pengaya Ekosistem](docs/ECOSYSTEM-PLUGIN-CONTRACT.md):
- **Pipeline build dan instalasi di folder uji**: `python scripts/dev_check.py --offline`
- **Uji Ruby inti**: `ruby tests/ruby/commands_test.rb` dan `ruby tests/ruby/registry_test.rb`
- **Uji panel Chromium**: `uv run --with playwright python tests/panel_smoke.py`
- **Sinkronisasi pengaya ke SketchUp 2027**: `python scripts/install_ecosystem.py --version 2027`. Gunakan `--list` untuk melihat nama folder dan `--plugin <nama-folder>` untuk memilih satu.
- **Audit langsung aman (tanpa ubah model aktif)**: `uv run --project .\server python scripts/live_audit.py --reload` (jangan pakai `--write-smoke` saat pengguna sedang membuka model kerja kecuali diminta).
