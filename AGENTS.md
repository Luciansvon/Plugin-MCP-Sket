# AGENTS.md

Baca [arsitektur](ARCHITECTURE.md) untuk scope dan kontrak antarproses. Keputusan dan insiden terkait extension ini dicatat di repo ini. Gunakan B.I.M.A-DEV-INFRA untuk audit dan proses lintas project.

- Bagi kepemilikan pekerjaan per modul. Gunakan model sub-agent yang tersedia di runtime saat sesi berjalan. Koordinator memegang kontrak bersama, integrasi, dan verifikasi akhir.
- Panggilan SketchUp Ruby API wajib berjalan di main thread. Validasi input Ruby dan bungkus tiap perubahan geometri atau material dalam satu operasi Undo.
- Bridge hanya mengikat `127.0.0.1`, dimulai dari menu pengguna, dan memeriksa token sesi. Keluaran render ditulis ke folder yang dipilih extension.
- Sertakan bukti dari log uji, hasil audit, atau paket build. Bedakan uji di luar aplikasi dan uji SketchUp Desktop.
