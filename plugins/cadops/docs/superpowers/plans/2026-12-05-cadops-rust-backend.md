# Rencana backend Rust untuk CadOps Studio

**Keputusan** — Uji Rust pada **fallback Boolean Subtract** di `plugin-CadOps`. Pilih jalur ini karena perhitungan Ruby mengulang pemeriksaan segitiga untuk setiap bidang yang dinilai. Kebutuhan migrasi diputuskan dari waktu klik **Apply** sampai hasil tampil di model nyata.

**Ruang lingkup** — Pilot untuk SketchUp 2027 Windows x64, mengikuti [roadmap 0.4.0](../../ROADMAP.md) dan [rancangan kernel terpisah](../../MASTER-PLAN.md). Sumber yang diaudit adalah CadOps `0.3.0` dari [loader](../../../src/cadops_studio.rb). Angka di bawah berasal dari uji Ruby dan pembacaan source per 5 Desember 2026. Estimasi profil awal ½–1 hari kerja. Seluruh pilot 5–8 hari kerja jika hasil profil membenarkan kelanjutannya.

## Pilihan plugin

| Plugin | Beban yang ditemukan | Keputusan |
| --- | --- | --- |
| **CadOps Studio** | `classify_face_against_mesh` memeriksa bidang sebidang lalu menembakkan tiga sinar melalui setiap segitiga lawan. Jika ada `F` muka hasil potong dan `T` segitiga lawan, bagian ini mendekati `F × T`. | **Prioritas 1.** Ukur fallback `Subtract` setelah auto-heal. Jalur solid menggunakan mesin bawaan SketchUp. [BooleanEngine](../../../src/cadops_studio/engines/boolean_engine.rb) |
| **Joinery Studio** | Menghitung profil dari dua part. `OutlineUnion.loops` pada ekspor DXF menunjukkan 31 ms untuk 32 persegi tumpang-tindih dan 557 ms untuk 128 persegi. | Kandidat berikutnya jika satu kontur produksi rutin memuat banyak profil. Ukur ekspor DXF di model produksi dan coba indeks segmen pada Ruby. |
| **BOM Workshop** | Traversal model lewat API SketchUp dan pengemasan potongan per rak. Probe packing 100 dan 1.000 part menghasilkan 1,3 dan 116,5 ms. | Prioritaskan ukur waktu scan dan cache ukuran definisi pada model berulang. Buka lagi kandidat ini jika pekerjaan berubah menjadi nesting produksi skala besar. |
| **plugin-palleteGen** | Tekstur 96–128 px dengan cache per pola dan warna. Generasi PNG Terrazzo 128 px di memori 141 ms median. | Prioritaskan cache dan penggunaan ulang tekstur. Ukur kembali bila ada pekerjaan tekstur resolusi tinggi secara massal. |
| **pulgin-namer** | Penamaan, pemilihan, inspeksi dan pemindaian kesehatan banyak memanggil API model dan viewport. | Profil pemindaian pada model besar dan kurangi traversal/refresh jika terbukti dominan. |
| **Plugin-MCP-Sket** | Penghubung pesan, akses model dan aset. Jalur GLB dapat memuat dan menggabungkan buffer besar. | Ukur ekspor dari SketchUp, pemuatan berkas, dan packing GLB masing-masing jika muncul keterlambatan pada aset besar. |

Model di luar workspace ini memakai keputusan backend di proyek masing-masing.

## Bukti seleksi awal

Probe `BooleanEngine.point_in_triangles?` memakai silinder tertutup sintetik, 32 titik di dalam kotak batas, satu pemanasan, dan tujuh sampel per ukuran pada Ryzen 7 7435HS dan Ruby 3.4.9 standalone. Setiap sampel menghasilkan 16 titik di dalam dan 16 di luar sesuai geometri fixture.

| Segitiga | Pemeriksaan sinar terhadap segitiga | Median |
| ---: | ---: | ---: |
| 100 | 9.600 | 5,9 ms |
| 1.000 | 96.000 | 54,0 ms |
| 10.000 | 960.000 | 828,4 ms |
| 40.000 | 3.840.000 | 2.893,8 ms |

Angka ini mencakup klasifikasi titik dengan sinar. Pengambilan data dari SketchUp, pemeriksaan bidang sebidang, `intersect_with`, IPC, dan penulisan hasil memerlukan benchmark tersendiri. Probe Joinery, BOM dan Palette memakai input sintetik dengan satuan berbeda. Sampel dan hash source ada di [bukti scout Ruby](../../../../../docs/benchmarks/cadops-ruby-scout.json). Program reproduksi tersedia bersama bukti mentah di arsip migrasi. Baseline unit suite CadOps menghasilkan **18 runs, 159 assertions, 0 failures, 0 errors** pada `ruby-tests.log`. Uji SketchUp native yang tercatat untuk rilis saat ini memakai build `27.0.277` dan mencakup jalur solid pada model kecil. [Verifikasi 0.3.0](../../VERIFICATION.md)

## Arsitektur pilot

```mermaid
flowchart LR
  A["Apply Subtract"] --> B["Ruby / siapkan data bentuk"]
  B --> C["Rust / klasifikasikan bidang"]
  C --> D["Ruby / cek model dan hasil"]
  D --> E["SketchUp / terapkan dalam satu Undo"]
  B --> F["Jalur Ruby bawaan untuk kasus lain"]
```

Proses Rust berjalan lokal, satu kali per Apply, melalui sepasang berkas JSON di direktori temporer milik job. Uji ini mengikuti rancangan proses terpisah di master plan dan memakai `Process.spawn` dengan argumen eksplisit. Timer SketchUp mengecek status proses tanpa menunggu. Input hanya koordinat, indeks, normal, dan ID job. Ruby memanggil SketchUp API dari main thread serta menerapkan aturan Subtract, material, metadata BOM, skala kerja dan satu Undo. Pilot masuk dari panel melalui `handle_boolean_apply`, termasuk Apply dari alat viewport. Hub menjalankan regresi `cad_apply_boolean` dengan `auto_undo` sebagai pemilik transaksi. [SketchUp Ruby API](https://ruby.sketchup.com/) · [Operasi model](https://ruby.sketchup.com/Sketchup/Model.html#start_operation-instance_method) · [Ruby Process](https://docs.ruby-lang.org/en/3.4/Process.html)

Jalur masuk Rust dibuka jika perhitungan murni masih mahal setelah perbaikan algoritme Ruby dan biaya proses serta perpindahan data terbayar. Ekstensi native yang dimuat dalam proses SketchUp memiliki matriks ABI Ruby tersendiri. SketchUp 2027 beralih dari Ruby 3.2.2 ke 3.4.9. Pertahankan opsi satu proses per Apply sampai pengukuran memperlihatkan biaya start-up menentukan hasil. [Catatan rilis SketchUp](https://ruby.sketchup.com/file.ReleaseNotes.html) · [Contoh ekstensi native Trimble](https://github.com/SketchUp/ruby-c-extension-examples)

### Kontrak data yang diusulkan

| Bagian | Nilai |
| --- | --- |
| Permintaan | `schema_version: 1`, `job_id`, `work_space: "cadops_working_inches"`, `work_scale: 1 atau 100`, `a_mesh` dan `b_mesh`. Tiap mesh berisi `vertices` berupa triplet `f64`, `triangles` berupa triplet indeks nol-basis, `tri_normals` sesuai urutan segitiga, dan `bounds` berisi minimum dan maksimum dari sandbox. |
| Sampel bidang | `a_queries` dan `b_queries`. Tiap elemen berisi `face_id` lokal, `point` dan `normal`. Sampel A diperiksa terhadap mesh B dan sebaliknya. Ruby menyimpan resep bidang beserta loop lubang, token material, dan transform balik di sesi Apply. |
| Balasan | `schema_version`, `job_id`, `a_classes`, `b_classes`. Tiap pasangan berisi `face_id` dan satu dari `inside`, `outside`, `coplanar_same`, `coplanar_opp` atau `ambiguous`. Urutan dan himpunan ID harus sama dengan permintaan. |
| Batas awal uji | 32 MiB per berkas, 100.000 segitiga dan 100.000 sampel bidang gabungan per job, satu proses aktif per instance SketchUp, tenggat 10 detik untuk worker. Cek ukuran, nilai numerik finite, indeks, ID unik, status keluar dan job ID sebelum menerima hasil. |
| Kesetaraan | Perlakukan koordinat dalam satuan dan ruang kerja yang sama dengan fallback lama, setelah shift dan micro-scale. Pakai `COPLANAR_TOL = 1e-3`, ambang dot `0.995`, urutan segitiga dan arah sinar legacy sebagai referensi. Potensi ambiguitas diperiksa Ruby; bila biaya pemeriksaan ini besar, batch tetap dihitung dalam waktu total. |

## Langkah implementasi

### 1. Ukur jalur Boolean asli — ½–1 hari

- [ ] Tambahkan pengukuran bersyarat di `src/cadops_studio/engines/boolean_engine.rb` dengan `Process.clock_gettime(Process::CLOCK_MONOTONIC)`. Catat durasi bake/heal, `intersect_with`, triangulasi dan snapshot, klasifikasi, serta build/commit tanpa hitung ganda. Catat metode aktual, `faces_after_intersect`, `triangle_count`, `pair_count` dan ukuran payload.
- [ ] Tambah `tests/sketchup/boolean_backend_smoke.rb` dan pakai `tests/sketchup/run_native.ps1` dengan opsi `-StartupScript` untuk memilih skrip itu. Gunakan salinan fixture dan laporkan versi Ruby, versi/build SketchUp, CPU, hash fixture, status, serta daftar durasi. Jalankan kontrol solid kecil dan fixture fallback sekitar 1k, 10k, dan 40k segitiga. Pakai minimal satu model produksi representatif dengan fallback yang benar-benar tercapai setelah auto-heal.
- [ ] Sebelum A/B, kunci dataset, versi runtime, ambang, dan semantik hasil. Ukur 30 percobaan tiap kasus berat untuk cold start dan pengulangan, bergantian antar backend pada mesin yang sama. Catat median, p95, puncak memori, timeout, dan fase terlama. Timeout ditandai dalam hasil. Tanpa fixture representatif, keputusan pindah berstatus `BLOCKED`.
- [ ] Lanjut ke pembanding jika pada fixture representatif p95 Apply setidaknya 500 ms dan rasio klasifikasi terhadap total mencapai 50% median. Bila waktu dominan ada di panggilan API atau penulisan model, uji perbaikan tahap itu dulu.

### 2. Bandingkan Ruby dengan Rust offline — 1–2 hari

- [ ] Buat `src/cadops_studio/core/boolean_classifier.rb` dengan `classify_batch(request, indexed:)`. Catat hasil fixture dari BooleanEngine lama di `tests/fixtures/boolean/`. Uji empat label, urutan, muka hampir sebidang, titik dekat tepi, dan toleransi pada skala 1× dan 100×. Gunakan indeks kotak batas konservatif untuk memangkas kandidat, dengan urutan kandidat yang setara pada pemeriksaan sebidang.
- [ ] Buat `native/cadops_kernel/{Cargo.toml,Cargo.lock,src/lib.rs,src/main.rs}`. Implementasikan `classify_batch(request: &Request) -> Result<Response, KernelError>`. Mulai dari klasifikasi yang setara pada `f64`; uji varian indeks yang sama dengan Ruby. Jalankan `cargo test --locked --manifest-path native/cadops_kernel/Cargo.toml`. Seluruh fixture memiliki label yang sama atau kasus ambiguitas yang bisa diselesaikan oleh Ruby.
- [ ] Buat `tests/benchmarks/boolean_backend.rb` untuk membandingkan Ruby lama, Ruby terindeks, dan kompilasi Rust `--release` pada snapshot yang sama. Ukur serialisasi, start-up, compute, deserialisasi dan pemeriksaan ambiguitas.
- [ ] Sambungkan Ruby terindeks ke `select_csg_face_specs` lewat opsi benchmark. Ulangi fixture native dan pilih baseline Ruby tercepat yang lolos uji geometri. Rust lanjut bila paket lengkap klasifikasi `≤ 0,5×` p95 klasifikasi Ruby terbaik, rasio klasifikasi tetap `≥ 50%` median, dan p95 Apply Ruby terbaik pada fixture representatif masih `≥ 500 ms`.
- [ ] Simpan sampel mentah, digest dan keputusan di `.artifacts/benchmarks/boolean-backend-v1/`. Jika Ruby terindeks sudah memenuhi anggaran Apply, pilih perbaikan Ruby. Jika tahap API dominan, tutup pilot dengan angka per fase dan fokus ke tahap API.

### 3. Hubungkan hasil ke Apply dan Undo — 2–3 hari

- [ ] Pisahkan `BooleanSnapshot.prepare(model, target_ctx, cutter_ctx)` dan `BooleanSnapshot.commit!(model, pending, result)` di `src/cadops_studio/core/boolean_snapshot.rb`. Reuse bake/heal, `intersect_pair!`, dan resep bidang lama. Jika `intersect_with` membutuhkan grup kerja di model, buat dalam transaksi staging biasa yang dibatalkan secara sinkron. Salin resep bidang dan token material sebelum membatalkan. Buktikan abort mempertahankan entitas, status simpan dan urutan Undo/Redo pada native fixture. Jadikan kelulusan poin ini syarat jalur async.
- [ ] Tambahkan `BooleanWorker.start(request, timeout_s:)`, `poll` dan `cancel` di `src/cadops_studio/core/boolean_worker.rb`. Jalankan satu executable dengan path absolut dari salinan temporer terverifikasi. Poll dengan `Process.waitpid2` dan `WNOHANG`. Reap proses saat selesai atau dibatalkan. Klasifikasi selesai sebelum pembukaan transaksi final.
- [ ] Hubungkan ke `src/cadops_studio/{api.rb,engines/boolean_engine.rb,ui/dialog_controller.rb}`. Aktifkan dengan opsi pilot untuk `Subtract` fallback pada rentang yang lolos benchmark. Verifikasi model aktif, path target/cutter, revisi dan token job tepat sebelum menulis. Lakukan `make_unique`, kunci ukuran stok, penulisan geometri dan keputusan atas cutter dalam transaksi final yang sama. Uji edit, Undo/Redo, ganti model, tutup panel, hot-reload, proses mati, JSON rusak dan timeout. Hasil kedaluwarsa ditolak sebelum komit. Untuk kegagalan worker setelah job berjalan, tampilkan opsi coba ulang memakai jalur Ruby dengan pengesahan konteks baru.
- [ ] Di native fixture, buktikan Apply berhasil lewat panel dan viewport. Untuk model tertutup yang diharapkan solid, periksa batas, winding, jumlah bagian, manifold, material dan volume terhadap geometri acuan. Toleransi pilot `≤ 0,01 mm` untuk dimensi dan `≤ 0,1%` untuk volume acuan. Tambahkan pengujian cutter dipertahankan/dihapus, mirror/nested, skala mikro, komponen shared/unique, metadata `EcoCAD_Meta`, dan satu Undo lalu satu Redo. Uji tool MCP melalui kontrak Hub serta regresi kasus sebelum fitur tersedia.

### 4. Kemas, verifikasi dan putuskan aktivasi — 1–2 hari

- [ ] Bangun artefak Windows x64 dengan `cargo build --locked --release --target x86_64-pc-windows-msvc --manifest-path native/cadops_kernel/Cargo.toml`. Toolchain lokal yang terlihat `rustc 1.97.0`. Verifikasi build, versi dependency yang terkunci, lisensi, checksum dan runtime Windows pada host bersih. Sumber Rust tinggal di `native/cadops_kernel/`, sesuai batas 1 MiB untuk setiap berkas terlacak.
- [ ] Tambahkan input biner opsional pada `scripts/build_rbz.py` dan `scripts/install_local.py`. Daftar eksplisit berkas paket, platform, versi dan SHA-256 worker. Buktikan byte biner, manifest, CRC, install dan rollback di folder Plugins uji. Uji paket Ruby, paket berisi worker serta worker hilang/rusak. Biner dirakit dari artefak build. Untuk distribusi, validasi izin eksekusi dan aturan penandatanganan di kanal yang dipakai.
- [ ] Ulangi benchmark di Windows x64 pada SketchUp 2027 yang dipakai produksi, dengan build aktual tercatat. **Aktifkan pilot** bila p95 Apply turun minimal 30% dari Ruby terbaik pada fixture representatif, p95 jalur kecil naik maksimal 10% atau 20 ms (ambil batas yang lebih longgar), hasil geometri sesuai dan uji Undo lulus. Selama worker bekerja, p95 jarak tick UI target `≤100 ms`. Catat stall pengambilan data dan penulisan hasil sebagai fase tersendiri. Jalankan regresi paket Ruby untuk versi platform/SketchUp lain yang masih didukung.
- [ ] Gunakan audit repo yang sudah dipanggil `.github/workflows/bima-shared-audit.yml` dengan `.bima/audit.json`. Gunakan `automation/benchmark_contract.py` DEV-INFRA untuk batas input, digest dan kontrak laporan. Pekerjaan domain menjalankan fixture dan menghitung metrik di proyek. Katalog pin `07ab3086e79a8daff13f225fd587d4cd5fea75ba` menyediakan audit beta dan template security/release eksperimental. Simpan laporan, sampel, log, build dan hash paket di bukti rilis. Catat kegagalan runner bersama pada DEV-INFRA dan promosikan penyebab yang terverifikasi pada minimal dua proyek. [Kontrak benchmark](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/docs/standards/BENCHMARK-FRAMEWORK.md) · [Audit repo](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/docs/standards/REPOSITORY-AUDIT.md) · [Katalog workflow](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/catalog/workflows.json)

## Titik risiko untuk review

| Risiko | Bukti penerimaan |
| --- | --- |
| Geometri hanya terlihat benar | Pada model fixture, keluaran memiliki dimensi, volume, winding dan topologi yang diharapkan. Uji beda hasil gagal meski preview tampak sama. |
| Slot Undo habis untuk persiapan | Abort tahap staging mempertahankan Undo/Redo awal dan status simpan. Apply menambah tepat satu entri Undo. |
| Model berubah selagi menghitung | Pemutaran ulang edit, Undo/Redo dan model switch membuat job ditolak sebelum tulis. Proses dan direktori job dibersihkan. |
| Komponen kembar atau material berubah | Shared/unique, orientasi cermin, loop lubang, material, cutter, dan BOM diperiksa pada fixture desktop. |
| Percepatan hanya muncul di program Rust | Perbandingan klik sampai Apply mencakup prep, start-up, IPC dan commit. Jalur Ruby dipilih bila syarat kecepatan atau kesetaraan gagal. |

## Rujukan keputusan

### SketchUp dan integrasi host

- Thread model, kompatibilitas Ruby dan biaya ABI. [Ruby API](https://ruby.sketchup.com/) · [Release notes](https://ruby.sketchup.com/file.ReleaseNotes.html) · [Contoh native Trimble](https://github.com/SketchUp/ruby-c-extension-examples)
- Transaksi, perubahan model, dan validasi ulang jalur instance. [Model](https://ruby.sketchup.com/Sketchup/Model.html) · [ModelObserver](https://ruby.sketchup.com/Sketchup/ModelObserver.html) · [InstancePath](https://ruby.sketchup.com/Sketchup/InstancePath.html)
- Persiapan model, irisan dan penulisan geometri secara batch. [Entities](https://ruby.sketchup.com/Sketchup/Entities.html) · [EntitiesBuilder](https://ruby.sketchup.com/Sketchup/EntitiesBuilder.html) · [Group](https://ruby.sketchup.com/Sketchup/Group.html) · [ComponentInstance](https://ruby.sketchup.com/Sketchup/ComponentInstance.html)
- Snapshot triangulasi, lubang dan koordinat. [Face](https://ruby.sketchup.com/Sketchup/Face.html) · [PolygonMesh](https://ruby.sketchup.com/Geom/PolygonMesh.html) · [Transformation](https://ruby.sketchup.com/Geom/Transformation.html)
- Polling UI, pengaitan callback dan pengalaman langsung pengembang. [UI](https://ruby.sketchup.com/UI.html) · [HtmlDialog](https://ruby.sketchup.com/UI/HtmlDialog.html) · [Contoh HtmlDialog](https://github.com/SketchUp/htmldialog-examples) · [Diskusi async pengembang SketchUp](https://forums.sketchup.com/t/asynchronous-calls-between-ruby-and-c-extension/63060)

### Ruby dan komunikasi antarproses

- Spawn, poll, reap dan kompatibilitas sintaks. [Process 3.4](https://docs.ruby-lang.org/en/3.4/Process.html) · [Process 2.7](https://docs.ruby-lang.org/en/2.7.0/Process.html)
- Biaya pengelolaan pipe dan thread saat mempertimbangkan alternatif IPC. [Open3](https://docs.ruby-lang.org/en/3.4/Open3.html) · [IO](https://docs.ruby-lang.org/en/3.4/IO.html) · [Thread](https://docs.ruby-lang.org/en/3.4/Thread.html) · [Queue](https://docs.ruby-lang.org/en/3.4/Thread/Queue.html)
- Profil waktu, dampak GC, data terstruktur dan identitas input. [Benchmark](https://docs.ruby-lang.org/en/3.4/Benchmark.html) · [GC](https://docs.ruby-lang.org/en/3.4/GC.html) · [JSON](https://docs.ruby-lang.org/en/3.4/JSON.html) · [Digest](https://docs.ruby-lang.org/en/3.4/Digest.html)

### Rust dan kompilasi

- Status proses, pembacaan berkas dan angka finite. [std::process](https://doc.rust-lang.org/stable/std/process/index.html) · [Child](https://doc.rust-lang.org/stable/std/process/struct.Child.html) · [BufRead](https://doc.rust-lang.org/stable/std/io/trait.BufRead.html) · [f64](https://doc.rust-lang.org/stable/std/primitive.f64.html)
- Pengujian dengan lockfile, kompilasi rilis dan pemilihan toolchain. [cargo build](https://doc.rust-lang.org/cargo/commands/cargo-build.html) · [cargo test](https://doc.rust-lang.org/cargo/commands/cargo-test.html) · [Profile Cargo](https://doc.rust-lang.org/cargo/reference/profiles.html) · [Cargo.lock](https://doc.rust-lang.org/cargo/guide/cargo-toml-vs-cargo-lock.html) · [Versi Rust di Cargo](https://doc.rust-lang.org/cargo/reference/rust-version.html)
- Target distribusi dan parsing input yang dibatasi. [Target Windows MSVC](https://doc.rust-lang.org/rustc/platform-support/windows-msvc.html) · [Target Apple Darwin](https://doc.rust-lang.org/rustc/platform-support/apple-darwin.html) · [serde_json](https://docs.rs/serde_json/latest/serde_json/de/fn.from_reader.html)

### Geometri dan pembanding algoritme

- Pengujian sinar, pemangkasan kandidat, dan uji dekat tepi. [Möller–Trumbore](https://perso.univ-lyon1.fr/jean-claude.iehl/Public/educ/M1IMAGE/moller_triangle.pdf) · [Implementasi BVH PBRT](https://www.pbr-book.org/4ed/Primitives_and_Intersection_Acceleration/Bounding_Volume_Hierarchies) · [Paper watertight Embree](https://www.embree.org/papers.html) · [Predikat Shewchuk](https://www.cs.cmu.edu/~quake/robust.html)
- Alternatif untuk tahap berikutnya bila masalahnya juga kesetaraan mesh atau kontur. [Fast Winding Numbers](https://www.dgp.toronto.edu/projects/fast-winding-numbers/) · [Mesh Arrangements](https://www.cs.columbia.edu/cg/mesh-arrangements/) · [Manifold](https://github.com/elalish/manifold) · [Clipper2](https://www.angusj.com/clipper2/Docs/Overview.htm)
- Kandidat crate untuk query spasial dan predikat. Evaluasi akurasi dan lisensi jika eksperimen memakainya. [Parry](https://github.com/dimforge/parry) · [GeoRust robust](https://github.com/georust/robust)

### Distribusi dan infrastruktur

- Siklus hidup proses, retensi handle dan prasyarat runtime Windows. [CreateProcessW](https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-createprocessw) · [Job Objects](https://learn.microsoft.com/en-us/windows/win32/procthread/job-objects) · [CreateFileW](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-createfilew) · [Visual C++ Redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist?view=msvc-170)
- Pemasangan, signing, dan platform uji. [Membuat ekstensi SketchUp](https://developer.sketchup.com/article-creating-a-sketchup-extension) · [Pemasangan RBZ](https://help.sketchup.com/en/extension-warehouse/adding-extensions-sketchup) · [FAQ penandatanganan Trimble](https://developer.sketchup.com/frequentquestions?appDefId=14c92d28-031e-7910-c9a8-a670011e062d&categoryId=bc2bd53d-6bc7-4b3e-a254-270804a30118) · [SignTool](https://learn.microsoft.com/en-us/windows/win32/seccrypto/signtool) · [Notarisasi Apple](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
- Kontrak alat bersama dan status alur kerja. [Benchmark Framework](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/docs/standards/BENCHMARK-FRAMEWORK.md) · [Repository Audit](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/docs/standards/REPOSITORY-AUDIT.md) · [Katalog DEV-INFRA](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/catalog/workflows.json)
