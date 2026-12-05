# Kontrak Pengaya Ekosistem Plug-and-Play SketchUp MCP

Dokumen ini menjelaskan cara menyambungkan pengaya SketchUp baru (pengaya ke-3, ke-4, dan seterusnya) ke **SketchUp MCP Hub** tanpa perlu mengubah kode inti `Plugin-MCP-Sket`.

## Cara Kerja ("Stopkontak Ekosistem")

1. Source pengaya berada di `plugins/<nama-folder>/` dalam repo ini. Setiap pengaya menghasilkan paket `.rbz` sendiri.
2. Saat dimuat oleh SketchUp, pengaya menaruh spesifikasinya ke antrean global `$BIMA_SKETCHUP_MCP_REGISTRY_QUEUE`, lalu memanggil `Luciansvon::SketchUpMcp::Registry.flush_queue` bila sudah tersedia.
3. Dengan pola antrean ini, **urutan muat alfabetis file `.rb` di SketchUp tidak pernah menjadi masalah** — pengaya yang dimuat sebelum maupun sesudah `luciansvon_sketchup_mcp.rb` akan otomatis terdaftar.
4. Begitu terdaftar:
   - Panel **SketchUp MCP** menampilkan pengaya tersebut di tab **Model -> Pengaya Ekosistem**.
   - Asisten AI dapat langsung menemukan pengaya dan daftar alatnya melalui `list_ecosystem_plugins`, lalu memanggil alat mana pun melalui `call_plugin_tool`.
   - `Plugin-MCP-Sket` otomatis menangani validasi `model_id`, kunci **Hanya lihat**, cek mode edit grup, pembungkusan Undo, dan siaran `on_model_changed` setiap kali model berubah.

### Aturan Kontrak Alat & Hot-Reload Tanpa Tutup SketchUp

- **Format balasan alat (`handler`)**: wajib mengembalikan Hash yang menyertakan `'ok' => true` pada kondisi berhasil (agar seragam dengan panel, `server.py`, dan `live_audit.py`). Untuk kesalahan input/target, lempar `Luciansvon::SketchUpMcp::CommandError`.
- **Kepemilikan Undo**: alat yang mengubah model dengan `writes_model: true, auto_undo: true` harus memanggil helper internalnya dengan `manage_operation: false` agar Hub menjadi pemilik tunggal transaksi Undo.
- **Konstanta reload-aman**: di loader root `<slug>.rb`, tempatkan `VERSION` / `NAME` di luar blok `unless file_loaded?(__FILE__)` (atau lindungi dengan `remove_const` / `const_defined?`), sedangkan `Sketchup.register_extension` tetap berada di dalam `unless file_loaded?(__FILE__)`.
- **Penemuan otomatis & urutan `reload_ecosystem_plugins`**:
  - `Registry.reload_plugins` memindai subdirektori tingkat pertama `Plugins/<slug>/` (selain `luciansvon_sketchup_mcp`) yang belum terdaftar dan hanya memuat secara opt-in jika `<slug>.rb` berupa file reguler serta ada `.rb` di `<slug>/` yang mereferensikan `$BIMA_SKETCHUP_MCP_REGISTRY_QUEUE` (pengaya pihak ketiga tidak pernah disentuh).
  - Saat memuat ulang pengaya terdaftar, Hub memuat loader root `<slug>.rb` terlebih dahulu, lalu file `.rb` non-`main.rb` secara urut, lalu `main.rb` paling akhir, kemudian `flush_queue`, lalu memanggil `on_reload`.
- **Menyegarkan `UI::HtmlDialog` yang sedang terbuka**: di callback `on_reload`, pasang ulang observer model/seleksi (`SelectionObserver`, `ModelObserver`) dan muat ulang HTML/JS/CSS panel yang masih terlihat melalui `@dialog.set_file(...)` (pastikan callback `panel_ready` aman dijalankan ulang setelah `set_file`).

## Templat Siap Tempel (Ruby)

Simpan modul ini di pengaya baru Anda dan panggil `register!` saat pengaya dimuat:

```ruby
# frozen_string_literal: true

module PengayaBaru
  module EcosystemBridge
    module_function

    def register!
      spec = {
        id: 'pengaya_baru', # huruf kecil, angka, garis bawah (2-41 karakter)
        name: 'Nama Pengaya Baru',
        version: '0.1.0',
        description: 'Deskripsi singkat kegunaan pengaya.',
        source_dir: __dir__, # Opsional: folder sumber di dalam Plugins SketchUp untuk hot-reload via reload_ecosystem_plugins
        open_panel: lambda do
          # Opsional: buka jendela panel pengaya saat diklik dari tab Model -> Pengaya Ekosistem
        end,
        on_model_changed: lambda do |_model, _command|
          # Opsional: segarkan panel pengaya Anda saat model diubah oleh MCP
        end,
        on_reload: lambda do
          # Opsional: jalankan ulang hook/timer/registrasi setelah hot-reload
        end,
        tools: [
          {
            name: 'contoh_alat',
            description: 'Penjelasan alat untuk asisten AI.',
            writes_model: false, # true jika mengubah model (otomatis hormati Hanya lihat & Undo)
            auto_undo: true,
            parameters: {
              target_id: 'Keterangan parameter.'
            },
            handler: lambda do |model, args|
              { 'ok' => true, 'title' => model.title, 'args' => args }
            end
          }
        ]
      }

      queue = ($BIMA_SKETCHUP_MCP_REGISTRY_QUEUE ||= [])
      queue << spec
      if defined?(Luciansvon::SketchUpMcp::Registry) &&
         Luciansvon::SketchUpMcp::Registry.respond_to?(:flush_queue)
        Luciansvon::SketchUpMcp::Registry.flush_queue
      end
    end
  end
end
```

## Sinkronisasi dan pengujian

Simpan `scripts/install_local.py` di modul dalam `plugins/`. Installer bersama mendeteksi folder itu dan meneruskan `--version` atau `--target`. [Peta folder dan template](Project_Folders_Structure_Blueprint.md)

1. Lihat komponen dengan `python scripts/install_ecosystem.py --list`.
2. Bangun dan uji instalasi pada folder sementara dengan `python scripts/dev_check.py --offline`.
3. Untuk pemasangan desktop, jalankan `python scripts/install_ecosystem.py --version 2027`. Tambahkan `--plugin <nama-folder>` untuk memilih satu pengaya.
4. Setelah sesi desktop siap diuji, gunakan `uv run --project .\server --locked python scripts/live_audit.py --reload`. Jalankan uji tulis hanya pada model uji khusus.
