# Rujukan keputusan struktur repo MCP

Diperiksa 5 Desember 2026. Dokumen ini memakai **57 rujukan primer** untuk menilai pemindahan source pengaya ke `plugins/`, kelanjutan build per pengaya, dan verifikasi dari root repo. [Kontrak pengaya MCP](ECOSYSTEM-PLUGIN-CONTRACT.md)

## Satu repo untuk source pengaya

- Masukkan source setiap pengaya sebagai direktori biasa. Periksa indeks berdasarkan path agar file pengaya menjadi bagian dari checkout utama. [Git repository layout](https://git-scm.com/docs/gitrepository-layout) · [git add](https://git-scm.com/docs/git-add) · [git ls-files](https://git-scm.com/docs/git-ls-files)
- Submodule membutuhkan entri komit repo lain dan petunjuk checkout. Subtree memungkinkan impor atau sinkronisasi histori pada sebuah prefix. Untuk pekerjaan ini, salin source kerja yang sudah divalidasi dan gunakan checkout asal sebagai rujukan historis. [git submodule](https://git-scm.com/docs/git-submodule) · [gitmodules](https://git-scm.com/docs/gitmodules) · [git subtree](https://github.com/git/git/blob/master/contrib/subtree/git-subtree.adoc)
- Gunakan status Git untuk melihat file berubah dan file baru sebelum impor. Arsip dari tree Git cocok sebagai bukti source yang sudah tercatat pada sebuah revisi. [git status](https://git-scm.com/docs/git-status) · [git archive](https://git-scm.com/docs/git-archive)

## Preservasi perubahan dan riwayat

- Periksa lokasi root dan metadata Git sebelum memindahkan direktori. Gunakan mekanisme pemindahan linked worktree yang dikenal Git jika checkout terhubung ke repo induk. [git worktree](https://git-scm.com/docs/git-worktree) · [git rev-parse](https://git-scm.com/docs/git-rev-parse) · [git mv](https://git-scm.com/docs/git-mv)
- Pisahkan bukti histori dan perubahan kerja saat membuat cadangan. Bundle mengemas objek dan referensi Git, sedangkan diff mencatat perubahan yang dibandingkan dengan indeks atau revisi. [git bundle](https://git-scm.com/docs/git-bundle) · [git diff](https://git-scm.com/docs/git-diff)
- Periksa aturan ignore sebelum impor dan pertahankan aturan newline sesuai jenis file. Verifikasi indeks untuk source, fixture, dan hasil build yang memang disiapkan sebagai artefak. [git check-ignore](https://git-scm.com/docs/git-check-ignore) · [gitignore](https://git-scm.com/docs/gitignore) · [gitattributes](https://git-scm.com/docs/gitattributes)

## Pemeriksaan perubahan dan artefak

- Pakai satu workflow audit reusable dari root. Jika uji per pengaya kelak memakai filter path, periksa perilaku check wajib ketika workflow terlewati. [Sintaks GitHub Actions](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax) · [Workflow reusable](https://docs.github.com/en/actions/how-tos/reuse-automations/reuse-workflows) · [Check wajib](https://docs.github.com/en/pull-requests/how-tos/merge-and-close-pull-requests/troubleshooting-required-status-checks)
- Path modul bisa dipakai untuk memetakan tanggung jawab review. Checkout mono menyediakan source semua pengaya untuk verifikasi. [CODEOWNERS](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/about-code-owners) · [actions/checkout](https://github.com/actions/checkout)
- Simpan paket, sampel dan log build dalam jalur artefak. Pertimbangkan batas ukuran Git ketika memilih fixture yang perlu masuk repo. [Batas file GitHub](https://docs.github.com/en/repositories/working-with-files/managing-large-files/about-large-files-on-github) · [Penyimpanan artefak](https://docs.github.com/en/actions/tutorials/store-and-share-data) · [actions/upload-artifact](https://github.com/actions/upload-artifact)

## Paket dan kontrak SketchUp

- Nama folder pengembangan menunjukkan modul yang diedit. RBZ dibentuk dari pasangan file loader dan folder pendukungnya, dengan namespace Ruby per pengaya. [Pembuatan ekstensi](https://developer.sketchup.com/article-creating-a-sketchup-extension) · [Lingkungan pengembangan ekstensi](https://developer.sketchup.com/article-basic-development-article)
- Uji registrasi, load order dan pemasangan setiap paket melalui kontrak Hub dan Extension Manager. [SketchupExtension](https://ruby.sketchup.com/SketchupExtension.html) · [Sketchup.register_extension](https://ruby.sketchup.com/Sketchup.html) · [Pemasangan ekstensi](https://help.sketchup.com/en/extension-warehouse/adding-extensions-sketchup)
- Jalankan akses model pada main thread, uji Undo untuk perubahan model, dan periksa aset panel dari lokasi pemasangannya. Gunakan dokumentasi versi host untuk menilai kelayakan uji native. [SketchUp Ruby API](https://ruby.sketchup.com/) · [Operasi model](https://ruby.sketchup.com/Sketchup/Model.html) · [UI::HtmlDialog](https://ruby.sketchup.com/UI/HtmlDialog.html) · [Catatan rilis Ruby API](https://ruby.sketchup.com/file.ReleaseNotes.html)

## Installer dan pengujian Python

- Turunkan path dari root repo atau lokasi modul. Installer dan pemeriksaan dapat menerima sasaran eksplisit melalui argumen CLI. Panggil build pengaya dengan daftar argumen dan direktori kerja yang ditentukan. [pathlib](https://docs.python.org/3/library/pathlib.html) · [argparse](https://docs.python.org/3/library/argparse.html) · [subprocess](https://docs.python.org/3/library/subprocess.html)
- Kemas RBZ sebagai ZIP dan bandingkan anggota serta checksum. Target sementara membantu menguji pemasangan penuh dan build dengan lokasi tujuan yang berbeda. [zipfile](https://docs.python.org/3/library/zipfile.html) · [hashlib](https://docs.python.org/3/library/hashlib.html) · [tempfile](https://docs.python.org/3/library/tempfile.html)
- Jalankan rangkaian uji Python sesuai entry point proyek. `uv` mengatur lingkungan dan lock proyek server. Workspace `uv` relevan saat beberapa paket Python memang perlu menyelesaikan dependensi bersama. [unittest](https://docs.python.org/3/library/unittest.html) · [Praktik pengujian pytest](https://docs.pytest.org/en/stable/explanation/goodpractices.html) · [Sinkronisasi uv](https://docs.astral.sh/uv/concepts/projects/sync/) · [Workspace uv](https://docs.astral.sh/uv/concepts/projects/workspaces/)

## Build worker Rust

- Simpan manifest dan lock per plugin Rust sesuai kontrak paketnya. Cargo workspace berbagi lockfile dan direktori build untuk crate yang perlu dikelola bersama. [Cargo workspace](https://doc.rust-lang.org/cargo/reference/workspaces.html) · [Manifest dan lockfile Cargo](https://doc.rust-lang.org/cargo/guide/cargo-toml-vs-cargo-lock.html) · [Versi minimum Rust](https://doc.rust-lang.org/cargo/reference/rust-version.html)
- Gunakan build terkunci, uji manifest crate, dan pilih target Windows x64 sesuai paket yang diverifikasi. Profil release menyatakan opsi kompilasi produksi. [cargo build](https://doc.rust-lang.org/cargo/commands/cargo-build.html) · [cargo test](https://doc.rust-lang.org/cargo/commands/cargo-test.html) · [Profil Cargo](https://doc.rust-lang.org/cargo/reference/profiles.html) · [Target Windows MSVC](https://doc.rust-lang.org/rustc/platform-support/windows-msvc.html)
- Dari Ruby, mulai worker dengan argumen eksplisit, periksa status proses, dan batasi jumlah byte yang dibaca untuk hasil job. [Ruby Process](https://docs.ruby-lang.org/en/3.4/Process.html) · [Ruby IO](https://docs.ruby-lang.org/en/3.4/IO.html)

## Audit dan bukti dari DEV-INFRA

- Root MCP memasok `.bima/audit.json` ke workflow audit bernama `Repository audit`. Pin yang diperiksa adalah `07ab3086e79a8daff13f225fd587d4cd5fea75ba`, seperti di pemanggil workflow MCP. [Kontrak audit repo](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/docs/standards/REPOSITORY-AUDIT.md) · [Workflow audit reusable](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/.github/workflows/repository-audit.yml) · [Katalog workflow](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/catalog/workflows.json)
- Simpan input dan catatan uji spesifik plugin di repo. Gunakan format dan hasil benchmark DEV-INFRA untuk mencatat bukti performa dengan input yang dapat diulang. [Kontrak template proyek](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/docs/standards/PROJECT-TEMPLATE.md) · [Kerangka benchmark](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/docs/standards/BENCHMARK-FRAMEWORK.md)
