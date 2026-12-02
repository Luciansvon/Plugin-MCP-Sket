# Bukti riset arsitektur

Ditinjau pada 2 Desember 2026. Referensi API dan kode sumber digunakan untuk memilih batas runtime. Uji dari maintainer dan komunitas memperlihatkan perangkat yang bisa dipakai ulang dan kasus koneksi yang perlu ditangani.

## SketchUp Desktop

1. Ruby API hidup di dalam SketchUp dan terikat main thread. [Ruby API](https://ruby.sketchup.com/)
2. Registrasi extension memakai satu loader dan folder dukungan senama. [Extension requirements](https://ruby.sketchup.com/file.extension_requirements.html)
3. Loader mendaftarkan metadata dan path entrypoint. [SketchupExtension](https://ruby.sketchup.com/SketchupExtension.html)
4. Timer UI menjadwalkan polling tanpa thread yang memanggil model. [UI](https://ruby.sketchup.com/UI.html)
5. HtmlDialog memuat panel lokal dan menyediakan callback Ruby. [HtmlDialog](https://ruby.sketchup.com/UI/HtmlDialog.html)
6. Model aktif dibaca ketika perintah masuk. [Sketchup](https://ruby.sketchup.com/Sketchup.html)
7. Mutasi dikelompokkan memakai start, commit, dan abort operation. [Model](https://ruby.sketchup.com/Sketchup/Model.html)
8. Pembuatan face perlu menangani hasil nil dan orientasi ground plane. [Entities](https://ruby.sketchup.com/Sketchup/Entities.html)
9. Normal dan push-pull menentukan arah ekstrusi. [Face](https://ruby.sketchup.com/Sketchup/Face.html)
10. Grup baru menjaga geometri tetap terpisah dan grup duplikat dapat berbagi definisi. [Group](https://ruby.sketchup.com/Sketchup/Group.html)
11. Material dikelola di koleksi milik model. [Materials](https://ruby.sketchup.com/Sketchup/Materials.html)
12. Properti warna dan opacity tersedia untuk material MVP. [Material](https://ruby.sketchup.com/Sketchup/Material.html)
13. Kamera memakai eye, target, dan up untuk sudut baku. [Camera](https://ruby.sketchup.com/Sketchup/Camera.html)
14. Viewport menyediakan ekspor PNG dan framing kamera. [View](https://ruby.sketchup.com/Sketchup/View.html)
15. Vektor dan titik menerima koordinat dari argumen tool. [Point3d](https://ruby.sketchup.com/Geom/Point3d.html)
16. Vektor up membedakan kamera depan dan atas. [Vector3d](https://ruby.sketchup.com/Geom/Vector3d.html)
17. Geometri sederhana cocok dibuat dengan panggilan add dan push-pull. [Generating Geometry](https://ruby.sketchup.com/file.generating_geometry.html)
18. Builder ditujukan untuk volume geometri yang lebih besar dan memerlukan validasi tambahan. [EntitiesBuilder](https://ruby.sketchup.com/Sketchup/EntitiesBuilder.html)
19. Persistent ID menyediakan pegangan grup dalam satu model. [Entity](https://ruby.sketchup.com/Sketchup/Entity.html)
20. Event open dan activate memungkinkan rotasi ID model. [AppObserver](https://ruby.sketchup.com/Sketchup/AppObserver.html)
21. Event transaksi membantu membedakan sebelum dan sesudah commit. [ModelObserver](https://ruby.sketchup.com/Sketchup/ModelObserver.html)
22. Ruby 3.2 masuk di SketchUp 2024 dan API PBR berkembang sejak 2025. [Ruby API release notes](https://ruby.sketchup.com/file.ReleaseNotes.html)
23. Panduan SDK menyebut akses C API langsung ke active model sebagai baca saja. [Live C API](https://developer.sketchup.com/nvidiacuda)
24. Output raster dari state kamera aktif adalah fitur bawaan SketchUp. [Ekspor gambar](https://help.sketchup.com/en/sketchup/importing-and-exporting-image-files)
25. V-Ray punya integrasi dan ketergantungan lisensi renderer tersendiri. [V-Ray untuk SketchUp](https://help.sketchup.com/en/vray-sketchup)
26. TestUp menjalankan uji API di host SketchUp. [TestUp](https://github.com/SketchUp/testup-2)
27. ImageRep menyediakan cara memvalidasi hasil decode PNG dan dimensinya. [ImageRep](https://ruby.sketchup.com/Sketchup/ImageRep.html)

## Server MCP

1. Stdio cocok untuk host dan server di satu komputer. Stdout dipakai untuk pesan JSON-RPC. [Transport](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports)
2. Tools menyediakan daftar, panggilan, dan skema. [Tools](https://modelcontextprotocol.io/specification/2025-11-25/server/tools)
3. Server dan klien memakai JSON-RPC 2.0. [Base protocol](https://modelcontextprotocol.io/specification/2025-11-25/basic)
4. Hasil tool bisa menandai error yang bisa ditindaklanjuti klien. [Schema](https://modelcontextprotocol.io/specification/2025-11-25/schema)
5. Streamable HTTP tersedia jika kebutuhan berubah ke beberapa klien jarak jauh. [Transport 2025-06-18](https://modelcontextprotocol.io/specification/2025-06-18/basic/transports)
6. Semantik transport dan proses host mendukung batas lokal v0.1. [Architecture](https://modelcontextprotocol.io/docs/2026-07-28/learn/architecture)
7. Aksi yang mengubah geometry masuk ke tools. [Server concepts](https://modelcontextprotocol.io/docs/2026-07-28/learn/server-concepts)
8. Perubahan lifecycle modern mendukung pengiriman model ID secara eksplisit. [Changelog](https://modelcontextprotocol.io/specification/draft/changelog)
9. Tool annotations menyatakan maksud tool bagi klien. [Catatan maintainer](https://blog.modelcontextprotocol.io/posts/2026-03-16-tool-annotations/)
10. SDK resmi Python menangani protokol dan registrasi tool. [Python SDK](https://github.com/modelcontextprotocol/python-sdk)
11. API v2 menyediakan MCPServer. [Perubahan v2](https://github.com/modelcontextprotocol/python-sdk/blob/main/docs/whats-new.md)
12. GitHub mempublikasikan v2.3.0 sebagai rilis stabil. [Rilis v2.3.0](https://github.com/modelcontextprotocol/python-sdk/releases/tag/v2.3.0)
13. Wheel v2.3.0 tersedia dengan provenance PyPI. [PyPI](https://pypi.org/project/mcp/2.3.0/)
14. Persyaratan Python dan pola dependency tersedia untuk penguncian lingkungan. [SDK index](https://github.com/modelcontextprotocol/python-sdk/blob/main/docs/index.md)
15. MCPServer menjalankan stdio dari entrypoint proyek. [Running](https://py.sdk.modelcontextprotocol.io/run/)
16. Type hints membentuk JSON Schema input dan output. [Tool definitions](https://py.sdk.modelcontextprotocol.io/servers/tools/)
17. Client menyediakan list_tools dan call_tool untuk uji. [Client](https://py.sdk.modelcontextprotocol.io/client/)
18. In-memory client cocok untuk uji cepat skema. [Testing](https://py.sdk.modelcontextprotocol.io/get-started/testing/)
19. Client legacy dan modern punya lifecycle yang berbeda. [Troubleshooting](https://py.sdk.modelcontextprotocol.io/troubleshooting/)
20. SDK TypeScript juga menyediakan paket server modular. [TypeScript server](https://github.com/modelcontextprotocol/typescript-sdk/blob/main/packages/server/README.md)
21. Contoh TypeScript memisahkan pengujian per transport. [TypeScript examples](https://github.com/modelcontextprotocol/typescript-sdk/blob/main/examples/README.md)
22. Host menemukan skema tool saat registrasi koneksi. [TypeScript client](https://github.com/modelcontextprotocol/typescript-sdk/blob/main/docs/get-started/first-client.md)
23. Inspector menyediakan cara menguji discovery dan panggilan MCP. [Inspector](https://github.com/modelcontextprotocol/inspector)

## Koneksi, kemasan, dan host

1. TCPServer menawarkan accept yang tidak menunggu klien. [Ruby TCPServer](https://docs.ruby-lang.org/en/3.2/TCPServer.html)
2. IO nonblocking perlu menangani pembacaan dan penulisan parsial. [Ruby IO](https://docs.ruby-lang.org/en/3.2/IO.html)
3. Token sesi acak dapat dibuat dengan standard library. [Ruby SecureRandom](https://docs.ruby-lang.org/en/3.2/SecureRandom.html)
4. JSON Ruby memungkinkan pembatasan tingkat nesting. [Ruby JSON](https://docs.ruby-lang.org/en/3.2/JSON.html)
5. Clock monotonic cocok untuk batas waktu koneksi. [Ruby Process](https://docs.ruby-lang.org/en/3.2/Process.html)
6. File terkunci menjaga hanya satu sesi aktif per folder. [Ruby File](https://docs.ruby-lang.org/en/3.2/File.html)
7. Asyncio streams menyediakan klien TCP asinkron dan ukuran buffer. [Python streams](https://docs.python.org/3/library/asyncio-stream.html)
8. ZIP Python dapat memeriksa struktur dan CRC paket RBZ. [Python zipfile](https://docs.python.org/3/library/zipfile.html)
9. Local AppData adalah lokasi data aplikasi per pengguna. [Windows Known Folders](https://learn.microsoft.com/en-us/windows/win32/shell/knownfolderid)
10. Pengembang extension melaporkan kondisi read-would-block yang perlu ditangani. [SketchUp Community](https://forums.sketchup.com/t/success-comunicating-with-external-app-using-tcpsocket/33552)
11. Maintainer SketchUp MCP memperlihatkan desain stdio dan TCP dengan framing biner. [Son-The-SUN](https://github.com/Son-The-SUN/sketchup-mcp)
12. Bridge Ruby dengan callback UI nonblocking juga digunakan pada pengembangan komunitas. [PMajesty](https://github.com/PMajesty/sk_ruby_mcp)
13. Token lokal yang disimpan per pengguna dipakai oleh implementasi komunitas lain. [zinin](https://github.com/zinin/sketchup-mcp2)
14. Maintainer bridge eksperimental membedakan smoke dengan simulasi dan uji native. [Ambrose67](https://github.com/Ambrose67/sketchup-ai-bridge)
15. Pengguna komunitas membutuhkan artefak RBZ yang siap dipasang. [Diskusi komunitas](https://www.reddit.com/r/mcp/comments/1jc21gr/sketchupmcp_connects_sketchup_to_claude_ai/)
16. Penelitian integrasi SketchUp menunjukkan pentingnya batas blocking pada koneksi yang terputus. [Rhodes University](https://www.cs.ru.ac.za/research/g08H4123/Downloads/FinalThesis.pdf#page=65)
17. Demo pengembang memperlihatkan model yang digerakkan lewat stdio dan bridge lokal. [Demo integrasi](https://www.youtube.com/watch?v=M7at1-LWLHQ)
18. RubyInstaller menyediakan distribusi Ruby standalone untuk uji di Windows. [Unduhan dan checksum](https://rubyinstaller.org/downloads/)
19. DEV-INFRA menyediakan audit repositori yang bisa dipanggil dengan pin dan kebijakan project. [Kontrak audit](https://github.com/Luciansvon/B.I.M.A-DEV-INFRA/blob/07ab3086e79a8daff13f225fd587d4cd5fea75ba/docs/standards/REPOSITORY-AUDIT.md)

## Keputusan

- Ruby di host untuk operasi live. SDK C cocok untuk kerja dengan file atau inspeksi, sementara kendali UI dan perubahan model menggunakan Ruby API.
- SDK Python resmi melalui stdio. Bridge TCP nonblocking lokal membawa JSON dengan token sesi, batas frame, dan deadline. Panggilan tool terdaftar divalidasi lagi di Ruby.
- PNG viewport native untuk v0.1. Integrasi fotorealistis membutuhkan pemilihan renderer yang sesuai dan tes terpisah.
- Release Desktop membutuhkan smoke di host resmi. Pengujian dengan Ruby standalone dan browser memverifikasi jalur proses, format, dan interaksi yang bisa diuji secara independen.
