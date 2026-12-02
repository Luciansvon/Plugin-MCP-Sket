# Ringkasan Rilis SketchUp MCP v0.4.0

**Mulai dari [Verifikasi](docs/VERIFICATION.md) dan [Arsitektur](ARCHITECTURE.md).** Versi `0.4.0` sudah teruji langsung pada **SketchUp Desktop 27.0.277 (Windows)** bersama server MCP Python `0.4.0` dan **Blender 5.1 Cycles (NVIDIA RTX 3050 OPTIX)**.

## Berkas utama

| Berkas atau direktori | Fungsinya |
| --- | --- |
| [README.md](README.md) | Cara pasang paket `.rbz`, membuka panel, dan menjalankan server MCP stdio. |
| [ARCHITECTURE.md](ARCHITECTURE.md) | Kontrak 30 tool, jalur jembatan Ruby-Python, satuan mm, serta aturan Undo. |
| [DESIGN.md](DESIGN.md) | Panduan desain kaca cair biru gradasi dan dukungan Reduced Motion. |
| [docs/UI-REVIEW.md](docs/UI-REVIEW.md) | Hasil audit anti-slop, kontras piksel WCAG, dan aksesibilitas panel. |
| [docs/VERIFICATION.md](docs/VERIFICATION.md) | Bukti hasil uji otomatis, uji nyata SketchUp 2027, Blender Cycles, serta SHA-256 `.rbz`. |
| [scripts/build_rbz.py](scripts/build_rbz.py) | Pembuat paket `.rbz` deterministik beserta pemeriksaan CRC dan tata letak ZIP. |

## Ringkasan kemampuan v0.4.0

- **30 tool MCP terverifikasi**: pemodelan solid (`create_box`, `create_cylinder`, `create_polygon`), transformasi grup (`move_group`, `rotate_group`, `scale_group`, `duplicate_group`, `rename_group`, `delete_group`), material warna dan PBR (`create_material`, `create_textured_material`, `apply_material`), ekspor/impor (`.skp`, `.glb`, `.usdz`, `.obj`, `.fbx`, `.dae`), kontrol kamera dan pratinjau PNG, batch 1 langkah Undo (`run_batch`), serta render foto studio fotorealistis (`render_studio_cycles`).
- **Otomasi aset 3D & tekstur PBR**: integrasi langsung **Poly Haven**, **ambientCG**, **Poly Pizza**, **Sketchfab** (OAuth 2.0 resmi), dan pustaka lokal dengan penyimpanan kredensial di `%LOCALAPPDATA%\BimaSketchUpMCP\credentials.json` serta pengemas `.gltf` ke `.glb` murni Python.
- **Panel SketchUp kaca cair biru gradasi**: mode **Hanya lihat**, tombol koneksi **MCP aktif/nonaktif**, aliran aktivitas AI langsung, daftar grup cepat, serta pratinjau PNG.
