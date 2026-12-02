# Panel SketchUp MCP

**Pembacaan desain:** Panel alat kerja dalam jendela kecil untuk desainer furnitur dan pengguna SketchUp, bergaya **kaca cair biru gradasi**, dengan setelan **ENERGY 2 / RHYTHM 2 / MOTION 2**.

- **Rail kiri** mempertahankan posisi **Aksi**, **Model**, dan **Preview** agar pengguna dapat berpindah antar tugas tanpa kehilangan konteks model aktif.
- **Palet biru gradasi berlapis** memadukan bilah atas biru laut dalam (`#081d3b` ke `#185094`), latar kerja biru es ke biru langit dengan pendaran cahaya lembut (`#f2f8ff` ke `#c6dff9`), teks utama biru tinta gelap (`#0b1f3a`) agar keterbacaan tetap tinggi, dan satu aksen biru kobalt (`#0f4c9c`) khusus pada tombol utama **Jalankan**.
- **Kaca cair dibatasi tepat pada dua elemen (`.rail` dan `.composer`)** agar hierarki tetap tegas: keduanya memakai lapisan bening buram dengan kilau tepi lensa, pembiasan batas terang, bayangan biru bening, serta pantulan cahaya yang mengikuti arah kursor. Konten riwayat aktivitas mengalir tepat di belakang `.composer` saat digulir sehingga efek tembus pandangnya tampak nyata.
- **Tipografi** memakai Segoe UI agar selaras dengan antarmuka Windows, dengan angka tabular (`tabular-nums`) supaya dimensi mm dan ID grup rata sejajar.
- **Gerak terukur** hadir pada indikator tab yang memantul halus, animasi masuk singkat pada baris aktivitas baru, dan kilau optik kursor pada `.composer`. Preferensi **Reduced Motion** mematikan seluruh transisi, animasi, dan pantulan kursor.
- **Motif identitas** berupa tiga garis miring sejajar di rail mengacu pada sumbu pengukuran dan daftar grup. Status **MCP** dan **Hanya lihat** memakai penanda titik dan label teks nyata yang selalu sinkron dengan keadaan bridge dan kunci tulis di Ruby.

Referensi filter visual dan pemeriksaan interaksi: [Anti-Slop UI](https://github.com/miqdadbadjuber/anti-slop/blob/6437589dbe16b664f2f4e09ec93d66ab3452b3b5/skills/antislop-ui/SKILL.md).
