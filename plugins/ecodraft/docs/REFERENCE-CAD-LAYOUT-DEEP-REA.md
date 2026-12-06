# Referensi Mendalam AutoCAD 2026 & SketchUp LayOut 2027 (REA 7.0.0)

Audit 6 Desember 2026 menggunakan `REA 7.0.0` terhadap modul **SketchUp LayOut 2027** (`LayOutAPI.dll`, templat kertas & kop bawaan) dan **AutoCAD 2026** (`acad.CUIX`, `acad.pgp`, `AcTableRes.dll`, `acDcLayoutsRes.dll`) untuk menyelesaikan delapan kendala pemakaian di EcoDraft `0.2.8`.

## Temuan REA dan Terjemahan ke EcoDraft `0.3.0`

| Aspek | Bukti LayOut 2027 & AutoCAD 2026 | Perbaikan di EcoDraft `0.3.0` |
| --- | --- | --- |
| Render `Shaded`, `Hybrid`, `Vector` | LayOut `LOSketchUpModelSetRenderMode` + `pageInfo` (`editDrawingQuality`, `targetDPI`) memisahkan raster 3D berurut kedalaman (*Z-buffer*) dari garis vektor tajam di atasnya (`Hybrid`). | Tambah modul `raster.rs` ber-Z-buffer 2× supersampled di Rust dengan pencahayaan 3D bergaya SketchUp. `Vector` murni garis; `Shaded` raster Z-buffer + tepi terlihat; `Hybrid` raster Z-buffer halus + garis vektor HLR tajam di atasnya. |
| Seleksi seret (*Window* / *Crossing*) | AutoCAD `PopMenuRoot.cui` memuat `OBJECT_VIEWPORT` dan `OBJECTS_VIEWPORT`; LayOut memakai `LODocumentGetSelectionSet`. | `selectWindow` memilih objek 2D, dimensi, banyak viewport sekaligus, dan tabel BOM. Drag dari area kosong atau luar viewport aktif selalu menggambar kotak seleksi. |
| Pintas keyboard standar | AutoCAD `acad.CUIX` (43 akselerator) dan `acad.pgp` (`E`/`DELETE`, `CP`, `TB`, `MV`). | `Delete`/`Backspace` menghapus objek, dimensi, viewport, maupun tabel BOM terpilih. Tambah `Ctrl+A`, `Ctrl+C/V/D`, `Ctrl+Z`, `Ctrl+Y`, `Ctrl+S`, `Space`, dan panah geser (`+Shift`). |
| Skala vs kunci saat resize | LayOut memisahkan `LOSketchUpModelSetScale` dari `LOSketchUpModelSetPreserveScaleOnResize` (`constantSize="1"`). | Daftar skala lengkap (`10:1` s.d. `1:500` + input bebas) selalu aktif untuk mengganti skala langsung; centang **Kunci saat ubah bingkai** hanya menjaga skala saat tepi bingkai ditarik. |
| Plot / templat kop kertas | Templat `Plain Paper` LayOut memiliki `showMargins="0"` tanpa garis tepi paksa; templat `Titleblock` menaruh objek biasa pada layer `shared="1"`. | Tambah pilihan templat per lembar/dokumen: **Polos (tanpa kop)**, **Bingkai tipis**, **Kop ringkas**, dan **Kop standar ISO**, plus tombol **Ubah kop jadi objek 2D**. |
| Hapus & kelola halaman | LayOut menyediakan `LODocumentAddPage`, `LODocumentRemovePage`, `LODocumentReorderPage`; AutoCAD menyediakan `ID_MnLayout`. | Tambah tombol `×` di tab lembar aktif, tombol **Hapus** di Inspektor, serta menu klik kanan pada tab lembar (ganti nama, duplikat, geser, hapus) dengan 1 langkah Undo. |
| Kepadatan alat & UI | Palet alat ringkas dan bilah atas/bawah ramping memperbesar area kertas di layar laptop. | Bilah atas/tab/perintah dirampingkan, palet alat kiri dibuat 2 kolom ringkas (20 tombol langsung terlihat), dan Inspektor dipadatkan tanpa overflow di `1220×790` dan `670×480`. |
| Tabel BOM terstruktur | LayOut `LOTable` (28 API ekspor) & AutoCAD `AcTableRes.dll` mendukung batas sel, isi baris header, lebar kolom, dan posisi bebas. | Tabel BOM dibangun ulang dengan kop judul, baris header berwarna, garis pemisah kolom/baris lengkap, zebra-fill, lebar/baris dapat diatur, serta bisa diklik, digeser, dan dihapus di kanvas maupun ekspor. |

## Bukti REA

- `ev_748e3156a00ec31f89210dfb5a0b6654f384fa438c452b9313104c227a2edcc0` — inspeksi paket templat `TB-Simple Serif.layout`.
- `ev_55afc6f9bc6d14e5f6b76bb142723329067280a90a3351d00942ed1d9296fd0a` — inspeksi `acad.CUIX` AutoCAD 2026.
- `ev_8a10f13ffbb2e4ea7ae6671f707f62ee63e33efd200552f064d2716b80e64447` — inspeksi `AcTableRes.dll` AutoCAD 2026.
- `ev_3dfbbbd3ef076454bda5933703cde587da0166b83335d58df31eba25de5d75ed` — inspeksi `acDcLayoutsRes.dll` AutoCAD 2026.
- Ringkasan terstruktur disimpan di `.artifacts/ecodraft-v030/rea-deep-summary.json`.
