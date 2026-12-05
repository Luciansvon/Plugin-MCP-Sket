# Joinery Studio

- Gunakan master plan Joinery Engine v2 dan `docs/ROADMAP.md` untuk menjaga scope tiap fase.
- Simpan loader dan sumber paket di `src/`. Logika geometri murni harus bisa diuji di luar SketchUp.
- Pembacaan viewport, status preview, dan alat baca MCP tidak membuka transaksi model. Perubahan geometri di fase berikutnya harus memiliki satu pemilik Undo yang jelas.
- Gunakan B.I.M.A-DEV-INFRA untuk audit bersama. Konfigurasi khusus repo ada di `.bima/audit.json`.
- Uji Joinery sebagai pengaya `Plugin-MCP-Sket`. Gunakan pipeline Hub untuk cek integrasi, installer bersama untuk sinkronisasi, dan `live_audit.py --reload` pada model kerja. Jalankan uji tulis hanya di model uji khusus dengan izin pengguna.
- Simpan hasil uji dan cakupan verifikasi di `docs/VERIFICATION.md`. Fixture host dan uji desktop SketchUp memiliki bukti masing-masing.
