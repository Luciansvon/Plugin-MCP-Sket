# Arsitektur Joinery Studio

`joinery_studio.rb` mendaftarkan ekstensi. `main.rb` menyiapkan menu, toolbar, dan registrasi opsional ke Hub SketchUp MCP.

```text
Klik dua part ─┐                           ┌→ overlay viewport dan panel
               ├→ InstancePath → OBB ──────┤
Seleksi MCP  ──┘                           └→ hasil analisis melalui Hub
```

`tools/occurrence.rb` mengambil identitas instance dan transformasi dunia. Mesin di `core/math/` bekerja dengan matriks dan koordinat inci, sesuai unit internal SketchUp. Panel dan respons Hub menampilkan nilai mm. Transformasi ortogonal yang diputar, diskalakan, atau dicerminkan dapat dipakai. Pemeriksaan sumbu memakai toleransi numerik `1e-8` supaya perhitungan OBB memakai basis ortogonal. Shear dan bentuk degenerat memunculkan pesan untuk memilih komponen lain.

Kontak dihitung dari oriented bounding boxes (OBB). Preview cocok untuk balok dengan bidang datar. Pada profil berlubang, berlekuk, atau berbentuk kompleks, hasilnya adalah bidang kandidat berdasarkan kotak batas. Irisan volume, sentuhan tepi, dan pertemuan bidang memiliki status terpisah. Peran penerima dan pasangan bisa ditukar sebelum pengguna melanjutkan pekerjaan desain.

Panel membuka `UI::HtmlDialog` dengan berkas lokal. Pemilihan dan penyuntingan parameter menghasilkan spesifikasi profil dalam Ruby murni dan menggambarnya pada viewport. **Terapkan** memvalidasi ulang part lalu membuka satu operasi Undo untuk geometri dan metadata. Edit dan Sync membalikkan volume sambungan lama di posisi part saat ini sebelum menerapkan profil terbaru.

`JointDiagram` memakai solver yang sama untuk contoh katalog dan profil potong model. Contoh mengambil ukuran stok dari `config/joint_examples.json`. Panel menampilkan batas stok di sekitar area sambungan dan proyeksi volume potong atau tambah pada kanvas.

Preview membandingkan profil potong dengan sambungan tersimpan dalam koordinat lokal part. Panel menawarkan perbaikan mitre atau kedalaman ketika profil penggantinya bebas irisan dan lolos validasi. Mesin mengerjakan potongan pada solid sementara dan memilih skala 100× untuk tepi kecil. Pemeriksaan volume dan batas permukaan menjaga geometri sebelum hasil ditransfer. Normalisasi skala menyimpan faktor skala ke definisi part yang unik dan memverifikasi ulang posisi vertex di dunia pada operasi Undo terpisah.

Hub menerima `analyze_selection`, `preview_joint`, `list_joints`, dan `get_joinery_dimensions` sebagai alat baca. `apply_joint` dan `sync_joint` memakai transaksi Hub. Paket juga bisa dimuat sebagai ekstensi desktop mandiri.

`JoineryStudio_Registry` menyimpan jenis sambungan, jalur persisten, parameter, serta operasi volume dalam koordinat lokal part. BOM dapat membaca panjang bruto dan panjang antar-bahu dari `JoineryStudio_Meta`. Ekspor DXF memproyeksikan kontur luar dan profil potong ke bidang milling dalam mm.

Audit repository dijalankan lewat workflow B.I.M.A-DEV-INFRA yang dipin ke commit yang sama dengan repo pengaya lain. Manifest paket dan konfigurasi audit khusus Joinery berada di repo ini.
