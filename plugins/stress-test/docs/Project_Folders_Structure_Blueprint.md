# Struktur proyek StressTest Plugin

## Struktur di dalam monorepo

Source berada di `plugins/stress-test/` pada repositori `Plugin-MCP-Sket`. [Peta repo MCP](../../../docs/Project_Folders_Structure_Blueprint.md)

```text
plugins/stress-test/
|-- .gitignore
|-- README.md
|-- docs/
|   |-- Project_Folders_Structure_Blueprint.md
|   |-- ROADMAP.md
|   |-- MCP-INTEGRATION.md
|   |-- alur-kerja-tim.md
|   |-- keputusan-mesin-hitung.md
|   |-- target-sketchup.md
|   |-- ui-direction.md
|   `-- rea-inventor/
|       `-- README.md
|-- native/
|   `-- backend/
|-- scripts/
|   |-- build_rbz.py
|   |-- install_local.py
|   `-- package_plugin.py
|-- src/
|   |-- .gitkeep
|   |-- luciansvon_stress_test.rb
|   `-- luciansvon_stress_test/
|       `-- main.rb
`-- tests/
    |-- README.md
    |-- mcp_smoke.rb
    `-- balok-acuan/
        |-- papan-test.skp
        |-- kasus-uji.md
        |-- nilai-acuan.md
        `-- pembanding-inventor.md
```

`src/` mengikuti susunan folder ekstensi yang direkomendasikan SketchUp. [Panduan lingkungan pengembangan SketchUp](https://developer.sketchup.com/article-basic-development-article)

## Susunan paket saat dikemas ke `.rbz`

```text
src/
|-- luciansvon_stress_test.rb
`-- luciansvon_stress_test/
    |-- main.rb
    |-- ... (modul Ruby, ikon, UI HTML)
    `-- bin/x86_64-pc-windows-msvc/ (dihasilkan saat build_rbz.py)
```

`luciansvon_stress_test.rb` berisi metadata dan pendaftaran ekstensi. `main.rb` menjadi titik masuk kode ekstensi. Awalan nama berasal dari pemilik repo, dengan modul Ruby `Luciansvon::StressTest` untuk menghindari benturan nama dengan ekstensi lain.

Saat `.rbz` dibuat, periksa isi arsipnya. Tingkat teratas berisi berkas `.rb` pendaftaran dan folder pendamping yang namanya sama. [Persyaratan ekstensi SketchUp](https://ruby.sketchup.com/file.extension_requirements.html)

## Tempat menyimpan perubahan

- Letakkan kode Ruby, aset UI, dan ikon di folder pendamping dalam `src/`.
- Letakkan worker Rust beserta `Cargo.lock` di `native/backend/`.
- Catat arsitektur, keputusan mesin hitung, batasan SketchUp, konfigurasi khusus, dan panduan kerja tim di `docs/`.
- Simpan catatan pembedahan (**REA**) fitur analisis tegangan Autodesk Inventor di `docs/rea-inventor/`.
- Simpan model `.skp` acuan, skrip uji otomatis, input kasus, serta tabel pembanding Inventor di `tests/` sesuai [panduan pengujian](../tests/README.md).

Keluaran paket lokal masuk `dist/`. Bukti mentah dari pengujian lokal bisa disimpan di `artifacts/`. Biner solver portabel eksternal (`Gmsh` / `CalculiX`) dipasang di `%LOCALAPPDATA%\Luciansvon\StressTest\solver\` dan tidak dilacak oleh Git.

Audit repositori dikelola melalui konfigurasi root `Plugin-MCP-Sket/.bima/audit.json` dan pemanggil workflow `B.I.M.A-DEV-INFRA`. Simpan input serta konfigurasi khusus di repo plugin dan tautkan bukti dari proses yang dijalankan. Laporkan kendala yang berasal dari workflow atau runner bersama ke DEV-INFRA.

Diperbarui 6 Desember 2026. Perbarui panduan ini saat struktur repo berubah.
