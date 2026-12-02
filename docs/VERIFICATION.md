# Verifikasi v0.4.0

Tanggal pengujian: 2 Desember 2026, WIB. Pengujian di luar SketchUp dijalankan penuh setelah pembaruan v0.4.0, kecuali uji yang memerlukan interpreter `ruby.exe` mandiri (tidak terpasang di jalur sistem saat pengujian berlangsung).

| Pemeriksaan | Hasil dan bukti aktual |
| --- | --- |
| MCP Python, Aset & Studio Render (`server/tests/test_server.py`, `server/tests/test_assets.py`) | **LULUS**: 11 pengujian (30 tool MCP, validasi ketat schema/anotasi, pengemas biner `.gltf` ke `.glb`, penyimpanan & penyamaran kredensial lokal, blokir ZIP Slip, pembaruan token Sketchfab 401/refresh, konversi ukuran cm ke mm ambientCG, pemetaan material PBR, serta penemuan eksekutabel & skrip Cycles Blender). |
| Uji Unduh & Kemas API Nyata (Poly Haven & ambientCG) + Uji Langsung di SketchUp 27.0.277 | **LULUS**: Impor nyata `potted_plant_02`, `potted_plant_04`, `book_encyclopedia_set_01` ke model uji SketchUp 27.0.277 serta penerapan material PBR `WoodFloor051`, `Carpet016`, dan `Wood049` di ruangan studio. |
| Uji Blender 5.1 Cycles RTX 3050 OptiX | **LULUS**: Merender model uji penuh dari SketchUp (`.usdz`, 34,6 MB) menjadi foto studio Full HD (`1920 x 1080`, `128` sampel, `Blender Cycles (OPTIX)`) maupun aset `.glb` (`960 x 540`, `32` sampel) dengan HDRI studio Poly Haven (`brown_photostudio_02`). |
| Panel UI + axe WCAG (`tests/panel_smoke.py`) | **LULUS**: Chromium 158, 0 error console, 0 pelanggaran axe WCAG A/AA di seluruh 3 tab pada lebar 360, 445, 640, 900 px serta `Reduced Motion`. |
| Pemindaian em dash (`\u2014`) | **LULUS**: 0 temuan di `index.html`, `panel.js`, `style.css`. |
| Uji Ruby mandiri & integrasi lintas proses (`tests/ruby/commands_test.rb`, `tests/test_integration.py`) | **BELUM DIJALANKAN**: interpreter `ruby.exe` mandiri tidak tersedia di sistem saat sesi verifikasi ini (SketchUp Desktop hanya menyertakan DLL Ruby tertanam). |
| Paket RBZ (`scripts/build_rbz.py`) | **LULUS**: Dua proses pembuatan beruntun untuk `dist/SketchUp-MCP-0.4.0.rbz` memverifikasi tata letak ZIP, CRC untuk 8 anggota, dan menghasilkan SHA-256 identik (`450ca6dcf055bc49a5133684b8ec3031da4e437cf8b48cc5842fa984f587041e`). |

## Gerbang rilis Desktop

1. Pasang `dist/SketchUp-MCP-0.4.0.rbz` di SketchUp Desktop (Extension Manager → Install Extension).
2. Buka **Extensions → SketchUp MCP → Open Panel**, nyalakan **MCP aktif**.
3. Panggil `render_studio_cycles` untuk mengekspor model aktif dan merender foto studio realistis memakai Blender Cycles GPU.
