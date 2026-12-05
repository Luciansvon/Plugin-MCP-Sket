# Target uji SketchUp Desktop

**Uji awal** memakai SketchUp Desktop 2027 di Windows 11 karena mesin Bima sudah tersedia untuk memeriksa pemasangan dan pemuatan ekstensi. **Versi minimum** tetap SketchUp Desktop 2025 sesuai [keputusan di Issue #2](https://github.com/Luciansvon/StressTest-Plugin/issues/2#issuecomment-7267455004).

| Uji | SketchUp Desktop | Sistem operasi | Status lingkungan |
| --- | --- | --- | --- |
| Uji awal di komputer Bima | 2027, build `27.0.277` | Windows 11 Home Single Language 64-bit, build `26200` | Aplikasi berjalan dan build diperiksa pada 30 November 2026. |
| Uji kompatibilitas di komputer rekan | 2025 | Belum dicatat | Versi 2025 dilaporkan. Nomor build dan sistem operasi dicatat saat uji. |

Gunakan Ruby API yang sudah tersedia di SketchUp 2025. Pasang berkas `.rbz` yang sama pada kedua versi, periksa entri StressTest Plugin di Extension Manager, lalu catat hasil pemuatan dan nomor build di [Issue #5](https://github.com/Luciansvon/StressTest-Plugin/issues/5).
