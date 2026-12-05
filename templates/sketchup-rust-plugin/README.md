# Template plugin SketchUp dengan backend Rust

Buat proyek baru dari root repo `Plugin-MCP-Sket`.

```powershell
python templates/sketchup-rust-plugin/create_plugin.py ukur_mesh --name "Ukur Mesh"
cd plugins/ukur-mesh
python scripts/build_rbz.py
```

Hasil build ada di `dist/ukur_mesh-0.1.0-windows-x64.rbz`. Siapkan Python 3.10+ serta Rust dan linker untuk target `x86_64-pc-windows-msvc`. Versi produksi terkunci di `native/backend/Cargo.lock` hasil generator.

## Cara kerja

```mermaid
flowchart LR
  A["SketchUp dan MCP Hub"] --> B["Ruby / ambil data model"]
  B --> C["Rust / hitung di proses lokal"]
  C --> D["Ruby / baca status dan kembalikan hasil"]
```

1. `src/<id>/` berisi loader, penghubung SketchUp dan alat MCP. Semua interaksi SketchUp berlangsung di main thread.
2. `native/backend/` menerima job JSON berisi data numerik dan mengembalikan hasil yang terikat ke `job_id`. Contoh awal menghitung minimum, maksimum dan panjang pada setiap sumbu.
3. `scripts/` membangun worker, menyusun RBZ, dan memverifikasi checksum serta isi paket. Installer Hub menemukan proyek baru dari `scripts/install_local.py` di `plugins/`.
4. Setelah memasang paket, temukan plugin dengan `list_ecosystem_plugins`. Jalankan `measure_bounds_start` melalui `call_plugin_tool`. Gunakan `backend_job_status` dengan ID yang dikembalikan.

Implementasi contoh produk ada di [StressTest](../../plugins/stress-test/README.md). Jalur `measure_selection_start` menyalin delapan sudut kotak batas part dari SketchUp lalu meminta Rust menghitung ukurannya pada sumbu dunia.

## Pengembangan berikutnya

Gunakan template ini untuk plugin baru. Untuk plugin yang sudah dipakai, pindahkan perhitungan murni per fitur setelah hasil dan waktu operasi nyata dibandingkan. Pengukuran besar seperti pencarian muka mesh CadOps mendapat benchmark sendiri. SketchUp tetap mengelola model, UI dan Undo. [SketchUp Ruby API](https://ruby.sketchup.com/) · [Cargo release profiles](https://doc.rust-lang.org/cargo/reference/profiles.html)

Jalankan `cargo test --locked --manifest-path native/backend/Cargo.toml` pada proyek hasil generator, lalu buktikan panggilan melalui Hub dan simpan hash RBZ. Proyek mengirim kebijakan `.bima/audit.json` ke audit B.I.M.A-DEV-INFRA. Untuk pekerjaan CPU berat, uji ukuran input dan batas waktu pada fixture proyek sebelum mengubahnya. [Kontrak benchmark DEV-INFRA](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/docs/standards/BENCHMARK-FRAMEWORK.md)

## Bukti uji awal

Hub memuat kedua paket pada dua urutan pendaftaran. Rust mengembalikan dimensi yang sama dengan acuan buatannya. Pada probe 100.000 titik, proses Rust beserta pembacaan dan penulisan JSON memakan 46,4 ms median. Perhitungan Ruby pada array yang sudah dimuat memakan 26,4 ms median. Ukur pekerjaan yang lebih berat melalui waktu operasi lengkap. [Bukti benchmark](../../docs/benchmarks/stress-test-bounds.json)
