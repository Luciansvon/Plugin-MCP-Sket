# Verifikasi v0.5.0

Tanggal pengujian: 2 Desember 2026, WIB. Pengujian di luar SketchUp dijalankan penuh setelah pembaruan v0.5.0, kecuali uji yang memerlukan interpreter `ruby.exe` mandiri (tidak terpasang di jalur sistem saat pengujian berlangsung).

| Pemeriksaan | Hasil dan bukti aktual |
| --- | --- |
| MCP Python, Aset & Studio Render (`server/tests/test_server.py`, `server/tests/test_assets.py`) | **LULUS**: 11 pengujian (32 tool MCP, validasi ketat schema/anotasi, pengemas biner `.gltf` ke `.glb`, penyimpanan & penyamaran kredensial lokal, blokir ZIP Slip, pembaruan token Sketchfab 401/refresh, konversi ukuran cm ke mm ambientCG, pemetaan material PBR, serta penemuan eksekutabel & skrip Cycles `AgX` multi-sudut). |
| Uji Blender 5.1 Cycles RTX 3050 OptiX Galeri 4 Sudut | **LULUS**: Merender model penuh dari SketchUp (`.usdz`, 34,6 MB) untuk 4 sudut fokus produk (`hero`, `left`, `detail_chair`, `detail_desk`) beresolusi `1600 x 900` (`64` sampel, `AgX`, kaca tembus cahaya matahari, lampu lantai menyala, Depth of Field optik) beserta 4 pratinjau awal cepat dalam 1 proses Blender berdurasi total `138,1` detik. |
| Panel UI + axe WCAG (`tests/panel_smoke.py`) | **LULUS**: Chromium 158.0.4370.45, 0 error console, 0 pelanggaran axe WCAG A/AA di seluruh 3 tab pada lebar 360, 445, 640, 900 px serta `Reduced Motion`, termasuk simulasi bilah progres render dan galeri pemilih sudut `pushPreview`. |
| Pemindaian em dash (`\u2014`) | **LULUS**: 0 temuan di `index.html`, `panel.js`, `style.css`. |
| Uji Ruby mandiri & integrasi lintas proses (`tests/ruby/commands_test.rb`, `tests/test_integration.py`) | **BELUM DIJALANKAN**: interpreter `ruby.exe` mandiri tidak tersedia di sistem saat sesi verifikasi ini (SketchUp Desktop hanya menyertakan DLL Ruby tertanam). |
| Paket RBZ (`scripts/build_rbz.py`) | **LULUS**: Dua proses pembuatan beruntun untuk `dist/SketchUp-MCP-0.5.0.rbz` memverifikasi tata letak ZIP, CRC untuk 8 anggota, dan menghasilkan SHA-256 identik (`5aed0b5903ae92a0e939dc13398c7dae2b352d10525cdf603f5ece3530b66fba`). |

## Gerbang rilis Desktop

1. Pasang `dist/SketchUp-MCP-0.5.0.rbz` di SketchUp Desktop (Extension Manager → Install Extension).
2. Buka **Extensions → SketchUp MCP → Open Panel**, nyalakan **MCP aktif**.
3. Panggil `render_studio_cycles` atau `render_studio_gallery` untuk memotret fokus produk utama sekaligus menyaksikan pratinjau bertahap, bilah progres, dan galeri sudut langsung di tab **Preview** panel SketchUp.
