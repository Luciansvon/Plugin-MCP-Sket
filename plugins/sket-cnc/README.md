# Sket CNC

Pengaya SketchUp berotak hitung cepat terpisah untuk menyiapkan papan, menata lembaran, mengatur pustaka mata pisau, menghitung jalur potong 2,5D, ukir huruf V, potong bolak-balik dua sisi, ukir permukaan 3D, serta mengekspor DXF 2,5D dan kode mesin CNC (**GRBL**, **Mach3**, dan **LinuxCNC**).

## Kandidat uji lokal

**Tahan produksi.** Bukti regresi dan batas pengujian ada di [catatan verifikasi](docs/VERIFICATION.md). Uji dengan salinan model. Perubahan input membatalkan hasil yang bisa diekspor. Hitung ulang dan periksa penataan CAM karena jarak antarpart dapat berubah mengikuti pisau yang digunakan.

- 17 alat bawaan dan 55 usulan katalog. Enam usulan hanya untuk referensi. Nomor T usulan, data merek dan parameter pemotongan belum divalidasi terhadap alat fisik.
- Pasak memerlukan alat yang cocok dengan diameter dan kedalaman aktual. Misalnya, profil bawaan tidak menyediakan bor 6 mm untuk pasak 6 mm pada stok 18 mm. Job itu diblokir. Diameter pasak tidak diubah otomatis.
- Talang terbatas pada tepi luar. Ukiran V memakai isian genap-ganjil dan dapat menolak fitur yang terlalu kecil. Relief memakai koordinat atas stok Z=0, raster 0/90/180 derajat dan anggaran komputasi terbatas.
- GRBL, Mach3 dan LinuxCNC diuji lewat pembacaan program sintetis. Penanda restart hanya navigasi. Dukungan perangkat fisik serta prosedur penggantian alat memerlukan verifikasi pada pengendali yang dipakai.

### Saat ekspor ditahan

Buka **Periksa masalah**, pilih hanya perubahan yang cocok dengan gambar kerja dan perlengkapan bengkel, lalu klik **Terapkan & hitung ulang**. **Urungkan & hitung ulang** mengembalikan setelan sebelumnya. Perubahan bentuk slot dan kedalaman berlaku pada salinan CAM dan DXF. **Kembali ke geometri model** membatalkan kedua perubahan tersebut. Pindai ulang setelah mengedit model di SketchUp. Ekspor tetap terkunci selama ada kesalahan.

## Fitur Utama (Fase 1–4)

1. **Penyiapan & Penataan Papan + DXF**: Memindai komponen papan SketchUp, memisahkan kontur luar, lubang tembus, pengerukan kantong, titik bor, dan lingkaran sejati; menata kepingan ke lembaran standar dengan arah serat, celah pisau, margin pinggir, serta coakan sudut dalam (`dogbone` / `t_bone`).
2. **Pustaka Mata Pisau & Jalur 2,5D + Kode Mesin**: Daftar mata pisau + setelan 5 bahan (`softwood`, `hardwood`, `mdf`, `acrylic`, `plywood_hpl`), potong keliling dengan jalur masuk landai (`ramp`) dan jembatan penahan (`tabs`), pengerukan kantong, bor bertahap & melingkar, pemeriksaan keamanan, serta keluaran **GRBL**, **Mach3**, dan **LinuxCNC**.
3. **Ukir Huruf V, Talang Tepi, & Potong Dua Sisi**: Pembuatan lintasan pisau V bervariasi kedalaman, talang tepi, serta pencerminan sisi bawah lengkap dengan 3 lubang pasak penentu posisi asimetris.
4. **Ukiran Permukaan 3D & Simulasi Kikis**: Raster peta ketinggian dari jaring segitiga 3D dengan kompensasi jari-jari pisau, lintasan kikis kasar + perapian akhir, serta simulasi peta kedalaman pengikisan balok.

## Bangun & Uji

```powershell
cargo test --locked --manifest-path native/backend/Cargo.toml
ruby tests/test_sket_cnc.rb
python scripts/build_rbz.py
```

Lihat [VERIFICATION.md](docs/VERIFICATION.md) untuk bukti uji terukur.
