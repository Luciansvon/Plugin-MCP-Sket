# Sket CNC

Pengaya SketchUp berotak hitung cepat terpisah untuk menyiapkan papan, menata lembaran, mengatur pustaka mata pisau, menghitung jalur potong 2,5D, ukir huruf V, potong bolak-balik dua sisi, ukir permukaan 3D, serta mengekspor DXF 2,5D dan kode mesin CNC (**GRBL**, **Mach3**, dan **LinuxCNC**).

## Fitur Utama (Fase 1–4)

1. **Penyiapan & Penataan Papan + DXF**: Memindai komponen papan SketchUp, memisahkan kontur luar, lubang tembus, pengerukan kantong, titik bor, dan lingkaran sejati; menata kepingan ke lembaran standar dengan arah serat, celah pisau, margin pinggir, serta coakan sudut dalam (`dogbone` / `t_bone`).
2. **Pustaka Mata Pisau & Jalur 2,5D + Kode Mesin**: Daftar mata pisau + setelan 4 bahan (`softwood`, `hardwood`, `mdf`, `acrylic`), potong keliling dengan jalur masuk landai (`ramp`) dan jembatan penahan (`tabs`), pengerukan kantong, bor bertahap & melingkar, pemeriksaan keamanan, serta keluaran **GRBL**, **Mach3**, dan **LinuxCNC**.
3. **Ukir Huruf V, Talang Tepi, & Potong Dua Sisi**: Pembuatan lintasan pisau V bervariasi kedalaman, talang tepi, serta pencerminan sisi bawah lengkap dengan 3 lubang pasak penentu posisi asimetris.
4. **Ukiran Permukaan 3D & Simulasi Kikis**: Raster peta ketinggian dari jaring segitiga 3D dengan kompensasi jari-jari pisau, lintasan kikis kasar + perapian akhir, serta simulasi peta kedalaman pengikisan balok.

## Bangun & Uji

```powershell
cargo test --locked --manifest-path native/backend/Cargo.toml
ruby tests/test_sket_cnc.rb
python scripts/build_rbz.py
```

Lihat [VERIFICATION.md](docs/VERIFICATION.md) untuk bukti uji terukur.
