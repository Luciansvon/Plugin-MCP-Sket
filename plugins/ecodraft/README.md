# EcoDraft (`plugins/ecodraft`)

Papan gambar kerja 2D berstandar CAD lengkap pendamping SketchUp Desktop (pengganti SketchUp LayOut) di dalam ekosistem `Plugin-MCP-Sket`, dengan mesin proyeksi & ekspor **Rust** serta antarmuka **Apple kaca cair**.

## Cakupan Rancangan Utama

- **Skala & Standar Kertas Lengkap:** Skala ISO 5455 (`2:1`–`10:1`, `1:1`, `1:2`–`1:500`, kustom), skala anotatif otomatis dalam mm kertas, batang skala grafis, ukuran kertas `A4`–`A0`, *Master Sheet*, kop gambar dinamis, awan & tabel revisi.
- **Proyeksi & Potongan Standar CAD:** Proyeksi **Sudut Ketiga** & **Sudut Pertama**, pandangan sejajar terkunci, pandangan pembantu (*Auxiliary View*), Isometri/Ledakan, potongan penuh/setengah/bertingkat/lokal, garis putus pemendek (`Break View`), kotak detail, dan pengecualian arsiran *hardware*.
- **Dimensi, Simbol, & Alat Gambar 2D:** Dimensi linier/sejajar/berantai/bertingkat/koordinat bor (`DOR`)/sudut/radius/diameter/3-lapis otomatis bertoleransi dengan jangkar anti-putus `AnchorRef`, simbol arah serat kayu/pelapis tepi/engsel/elevasi, 11 mode OSNAP `< 1 ms`, alat gambar & ubah 2D lengkap, serta berkas proyek `.ecodraft`.
- **Ekspor & Integrasi Ekosistem:** 10 lapisan standar (termasuk `99_DEFPOINTS` non-cetak), 12+ arsiran material otomatis, profil cetak (Monokrom, Abu-Abu, Berwarna), ekspor **Vector PDF**, **Clean DXF** (`ARC`/`CIRCLE` asli), **SVG**, dan **PNG**, serta pembaca gabungan 4 kamus metadata (`Namer`, `BOM`, `CadOps`, `Joinery`) + orkestrasi Hub MCP.

## EcoDraft 0.3.2

EcoDraft mencakup M0–M4 dan tersedia sebagai RBZ Windows x64 dengan tombol toolbar khusus di SketchUp, palet alat 1 kolom berkelompok gaya AutoCAD/Photoshop (klik kanan atau tahan klik untuk menu alat sejenis), dan antarmuka bebas menu klik kanan web. Buka melalui ikon toolbar **EcoDraft** atau **Extensions → EcoDraft → Buka papan gambar**, lalu ikuti urutan berikut.

1. Pilih **Seluruh model** atau **Pilihan**, lalu tekan **Sync 3D**.
2. Pilih **Vektor** (dengan garis siluet & lengkung penuh tanpa celah), **Shaded** (rasterizer Z-buffer `1440 px` lengkap dengan garis lurus + lengkung + pencahayaan 3D), atau **Hybrid** (garis vektor di atas hasil Z-buffer bersih) pada layar, PNG, dan PDF.
3. Viewport tampil polos tanpa label otomatis; gunakan tombol **Tambah label & skala** pada panel Viewport jika ingin menaruh judul & batang skala sebagai objek 2D yang dapat digeser atau dihapus.
4. Atur skala viewport bebas melalui dropdown preset (`1:5`, `1:10`, dst.) maupun ketik skala kustom; centang **Kunci saat ubah bingkai** menjaga skala tetap saat tepi bingkai ditarik. Pilih gaya kop (**Polos**, **Bingkai tipis**, **Kop ringkas**, atau **Kop ISO**), ubah kop ke 2D, atau hapus halaman lewat tombol `×` di tab aktif.
5. Gunakan drag-select (`Window`/`Crossing`) pada objek 2D, dimensi, viewport, maupun tabel BOM **Daftar potong**, serta shortcut lengkap (`Delete`/`Backspace`, `Ctrl+A/C/V/D/Z/Y/S`, `Space`, tombol panah `±1 mm`/`Shift+Panah ±10 mm`, dan alias AutoCAD `E`, `CP`, `TB`, `MV`).
6. Simpan proyek `.ecodraft` dan pilih **Ekspor** (`PDF`, `DXF Model 1:1 mm` / `DXF Skala kertas`, `SVG`, atau `PNG 300/600 DPI`).

**Penempatan manual.** Dari papan kosong tekan **Mulai manual**, lalu klik tempat untuk tampak Depan. Pada lembar yang sudah dibuka, gunakan **Letakkan manual** dengan pilihan tampak di Inspektor. Gunakan **Tampak proyeksi** pada tampak ortografis sumber. Gerakkan kursor ke samping atau ke atas untuk meninjau tampak sesuai sudut proyeksi lembar, lalu klik untuk menaruh. Tampak turunan mengikuti skala dan pergeseran tampak sumber. Geser tampak turunan pada sumbunya untuk mengatur jarak. Pilih **Lepas tautan** di Inspektor untuk mengeditnya secara bebas. Tekan **Esc** saat selesai menempatkan tampak.

**Seleksi.** Klik objek 2D untuk menampilkan aksi di Inspektor. Seret badan objek untuk menggeser. Kotak biru pada ujung garis atau sisi lingkaran mengubah ujung atau radius. Klik viewport untuk menampilkan 8 pegangan bingkai; saat **Kunci skala** aktif, menarik bingkai memotong area tampil tanpa mengubah skala gambar, dan **Reset bingkai** memulihkan batas penuh. Seret pada area kosong dari kiri ke kanan untuk memilih objek yang seluruhnya masuk kotak. Tarik sebaliknya untuk memilih objek yang tersentuh. Klik komponen pada viewport dan gunakan **Salin garis ke 2D** untuk mendapatkan garis yang bisa diedit di lembar.

**Move** menerima pilihan objek 2D atau viewport. Klik titik pangkal, arahkan ke tujuan, lalu klik lagi. Kamu juga bisa menyeret dari titik pangkal. **DI** mengukur jarak dan **DLI** memasang dimensi. Aktifkan **OSNAP**, klik dua snap model dari viewport yang sama, lalu letakkan dimensi setelah melihat angka pratinjau. Tampak standar menampilkan ukuran proyeksi. Pandangan miring, perspektif, dan Scene memakai posisi 3D pada titik snap. Jika titik sumber dimensi terhapus setelah **Sync 3D**, pilih dimensi bertanda `△` lalu tekan **Sambungkan ulang** untuk menautkannya ke titik baru.

**Trim, Ukur, dan Teks.** Aktifkan **Trim** lalu arahkan kursor ke ruas garis atau polyline 2D di antara garis batas. Klik ruas yang disorot untuk membuangnya. Alat yang meminta seleksi lebih dulu menyediakan tombol **Lanjut**. **Ukur** menampilkan jarak saat kursor digerakkan dari titik pertama dan menyimpan hasil terakhir di kanvas selama alat aktif. Untuk **Teks**, klik posisi, ketik isi, lalu tekan **Enter**. Tekan **Esc** untuk keluar dari alat yang aktif.

Untuk radius atau diameter, klik tepi kurva lalu arahkan label ke luar. Pratinjau menunjukkan garis yang segaris dengan radius, satu panah pada kurva, dan garis pendek di bawah label. Klik kanan pada dimensi untuk menggeser letak angka atau menghapusnya. Roda mouse di Inspektor menggulir pengaturan. Roda di kanvas tetap mengatur zoom.

Contoh perintah `L` dilanjutkan `40,50` dan `@100,0` membuat garis 100 mm pada papan. `C 3P`, `DETAIL C 0.5`, dan `F 2` mengaktifkan lingkaran tiga titik, detail lingkaran 1:2, dan fillet radius 2 mm. Alat model di Hub tersedia melalui `draft_start`, `draft_job_status`, dan `draft_export_start`.

## Dokumen Utama

- [Cetak Biru Arsitektur Revisi](docs/BLUEPRINT.md) — spesifikasi lengkap sistem skala, kertas, proyeksi, potongan, dimensi, simbol, alat 2D, profil cetak, tata letak UI Apple kaca cair, dan integrasi 4 kamus metadata.
- [Peta Jalan Pengembangan](docs/ROADMAP.md) — pembagian tugas Milestone M0 sampai M4 beserta syarat kelulusannya.
- [Arsitektur Modul](ARCHITECTURE.md) — pembagian peran Ruby, worker Rust, antarmuka `UI::HtmlDialog`, dan Hub MCP.
- [Panduan Agen](AGENTS.md) — aturan pengembangan dan kebersihan kode khusus EcoDraft.
- [Bukti verifikasi rilis](docs/VERIFICATION.md) — keluaran uji SketchUp, CAD, dan panel.
- [Referensi Deep REA CAD & LayOut](docs/REFERENCE-CAD-LAYOUT-DEEP-REA.md) — hasil REA SketchUp LayOut 2027 dan AutoCAD 2026 sebagai acuan fitur 0.3.0.
- [Referensi SketchUp LayOut](docs/REFERENCE-SKETCHUP-LAYOUT.md) — hasil REA dan uji SDK untuk Scene, viewport, dimensi, dan render.
- [Rencana Pengujian](tests/README.md) — perintah dan fixture pemeriksaan.

## Perintah Bangun, Uji, dan Pasang

Jalankan dari folder `plugins/ecodraft/`:

1. Siapkan target kompilasi panel dengan `rustup target add wasm32-unknown-unknown`.
2. Uji unit Rust dengan `cargo test --locked --manifest-path native/backend/Cargo.toml`.
3. Kemas `.rbz` Windows x64 dengan `python scripts/build_rbz.py`. Keluaran ada di `dist/`.
4. Pasang ke SketchUp 2027 dengan `python scripts/install_local.py --version 2027`.

Atau jalankan dari root `Plugin-MCP-Sket`:

- Cek seluruh ekosistem (offline): `python scripts/dev_check.py --offline`
- Daftar komponen ekosistem: `python scripts/install_ecosystem.py --list`
