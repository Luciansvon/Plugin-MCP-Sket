# Integrasi Sidecar `wrong-nebula/forma` di CadOps Studio

Dokumen ini menjelaskan integrasi **`wrong-nebula/forma`** (`v0.4.5`) sebagai *sidecar* CAD **out-of-process** untuk **CadOps Studio (`Bima::CadOps`)**.

---

## 1. Kepatuhan Lisensi GPL-3.0-or-later

`wrong-nebula/forma` dirilis di bawah lisensi **`GNU General Public License v3.0 or later` (`GPL-3.0-or-later`)**.

Agar `plugin-CadOps` dan ekosistem `Plugin-MCP-Sket` tetap patuh secara hukum terhadap GPL-3.0:
1. **Tidak ada linking atau embedding biner/source GPL ke repo**: tidak ada crate, `.dll`, atau `.exe` `forma` yang dikompilasi ke dalam proses Ruby SketchUp maupun disimpan di repositori Git `Plugin-MCP-Sket`.
2. **Eksekusi ketat out-of-process (agregat / program terpisah)**: `Bima::CadOps::Core::FormaBridge` hanya memanggil biner mandiri `forma.exe` melalui subproses OS (`Process.spawn`) dengan pertukaran berkas sementara (`.forma`, `.stl`, `.png`, JSON stdout) di direktori temp terisolasi dan batas waktu (*timeout*) serta batas ukuran berkas.
3. **Distribusi terpisah di `%LOCALAPPDATA%`**: biner terpasang di `%LOCALAPPDATA%\Luciansvon\forma\bin\` lengkap bersama `LICENSE` (`GPL-3.0-or-later`), `README-LICENSE.txt`, dan `manifest.json`.

---

## 2. Lokasi Instalasi & Pemasangan Reproduksibel

Biner native Windows x64 (`x86_64-pc-windows-msvc`) berada di luar repositori Git:

```text
%LOCALAPPDATA%\Luciansvon\forma\
├── repo\                         # Clone lokal wrong-nebula/forma (opsional)
└── bin\
    ├── forma.exe                 # CLI & modeling engine Forma
    ├── forma-mcp.exe             # Stdio JSON-RPC 2.0 MCP server Forma
    ├── LICENSE                   # Teks lengkap GPL-3.0
    ├── README-LICENSE.txt        # Keterangan lisensi & upstream
    └── manifest.json             # Versi, commit, target, dan SHA-256 biner
```

Gunakan skrip stdlib Python [`scripts/setup_forma.py`](../scripts/setup_forma.py) untuk memverifikasi atau membangun ulang biner secara reproduksibel:

```powershell
# Verifikasi biner, lisensi, dan kecocokan SHA-256 manifest
python scripts/setup_forma.py --check

# Bangun dan pasang dari clone upstream otomatis ke %LOCALAPPDATA%\Luciansvon\forma\
python scripts/setup_forma.py

# Bangun dari direktori sumber lokal tertentu ke target instalasi khusus
python scripts/setup_forma.py --source C:\path\to\forma --install-dir C:\path\to\install
```

Variabel lingkungan opsional yang didukung oleh `FormaBridge`:
- `BIMA_FORMA_BIN`: path eksplisit ke `forma.exe` (jika tidak diset, mengecek `%LOCALAPPDATA%\Luciansvon\forma\bin\forma.exe` lalu `PATH`).
- `BIMA_FORMA_MCP_BIN`: path eksplisit ke `forma-mcp.exe` (jika tidak diset, mengecek file `forma-mcp.exe` di direktori `forma.exe`).

---

## 3. Arsitektur Jembatan (`FormaBridge`, `API`, dan `EcosystemBridge`)

- [`src/cadops_studio/core/forma_bridge.rb`](../src/cadops_studio/core/forma_bridge.rb) (`Bima::CadOps::Core::FormaBridge`):
  - `capabilities(forma_path: nil)`: memvalidasi keberadaan executable `forma.exe`, header `MZ`, ukuran, `manifest.json` SHA-256, serta status `forma-mcp.exe`.
  - `eval_pipe_to_mesh(script, unit: 'mm', timeout_s: 15.0)`: menjalankan `forma.exe eval --strict --unit <unit> --json --out out.stl` di temp dir terisolasi, mengurai STL biner/ASCII menjadi array segitiga dalam mm, serta mengembalikan `invariants`, `warnings`, dan `runtime_ms`.
  - `inspect_mesh_triangles(triangles_mm, timeout_s: 15.0)`: mengekspor segitiga dari grup/komponen SketchUp ke STL sementara lalu menjalankan `forma.exe inspect --unit mm --json` dan `forma.exe lint --unit mm --no-strict --json` untuk mengembalikan `watertight`, `non_manifold_edges`, `boundary_edges`, `volume`, `surface_area`, `wall_thickness`, dan temuan `lint`.
  - `render_preview_png(script, out_png_path, view: 'quad', unit: 'mm', size: 512)`: menghasilkan pratinjau PNG software rasterizer tanpa GPU.
- [`src/cadops_studio/api.rb`](../src/cadops_studio/api.rb) & [`src/cadops_studio/ecosystem_bridge.rb`](../src/cadops_studio/ecosystem_bridge.rb):
  - `API.capabilities`: menyertakan blok `'forma'` selain `'rust_kernel'`.
  - `forma_status` (`writes_model: false`): status ketersediaan, versi, dan SHA-256 `forma.exe` & `forma-mcp.exe`.
  - `forma_inspect_selection` (`writes_model: false`): mengekstrak segitiga target terpilih dalam mm (mendukung nested group/component dan koreksi orientasi cermin) lalu menganalisisnya via `FormaBridge`.
  - `forma_generate_group` (`writes_model: true, auto_undo: true`): mengevaluasi skrip `Forma-Pipe`, membangun `Sketchup::Group` baru di `model.active_entities`, menerapkan `origin_mm`, melunakkan seam kurva `<= 35°`, serta mengunci `EcoCAD_Meta` (`manage_operation: false` saat dipanggil melalui Hub MCP agar Undo tetap tunggal; `manage_operation: true` saat dipanggil langsung).

---

## 4. Konfigurasi Server MCP `forma` (Opsional untuk Klien AI)

Untuk menghubungkan `forma-mcp.exe` langsung ke klien MCP berbasis JSON-RPC stdio (mis. Antigravity, Claude Code, Cursor, atau Codex):

```json
{
  "mcpServers": {
    "forma": {
      "command": "C:\\Users\\<USER>\\AppData\\Local\\Luciansvon\\forma\\bin\\forma-mcp.exe",
      "args": []
    }
  }
}
```

`forma-mcp.exe` menyediakan 4 alat ringkas: `eval`, `inspect`, `tx`, dan `export`.

---

## 5. Cara Menjalankan Pengujian

```powershell
# Cek instalasi biner sidecar
python scripts/setup_forma.py --check

# Uji integrasi Ruby & kontrak EcosystemBridge
ruby tests/test_forma_bridge.rb

# Uji seluruh suite CadOps
ruby tests/test_core.rb
ruby tests/test_engines.rb
ruby tests/test_extension.rb
ruby tests/test_boolean_kernel.rb
python -m unittest discover -s tests -v
node --check src/cadops_studio/ui/web/app.js
cargo test --locked --manifest-path native/cadops_kernel/Cargo.toml
python scripts/build_rbz.py
```
