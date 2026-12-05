# Roadmap CadOps Studio (`plugin-CadOps`)

| Versi | Status | Hasil Utama |
| --- | --- | --- |
| `0.1.0` | Selesai | Fondasi repo, `InstanceResolver`, `SemanticSelector`, `MetadataManager` (`EcoCAD_Meta`), `TransactionGuard`, `PreflightValidator`, `MeshSanitizer`, dan konektor MCP Hub. |
| `0.2.0` | Selesai | Rombak total UI visual-pertama (*Apple Liquid-Glass*, Dark/Light, SVG live preview, istilah CAD asli) + **4 mesin CAD nyata** (`Bevel` + viewport `BevelTool`, `Deform` 5 mode, `Boolean` 4 mode + `Mesh CSG Fallback` & auto-heal, `Mirror` + `Clean` + `Lock BOM`) + 10 alat MCP. |
| `0.3.0` | Rilis aktif | **Layout Opsi C** (Toolbar permanen atas SketchUp 11 ikon SVG + jendela dual-mode `Ribbon ⇄ Panel`) + **5 fitur Gelombang 1**: `Close Hole`, `Slice`, `Shell`, `Thicken`, dan `Loft` (**15 alat MCP** terverifikasi live di SketchUp 2027). |
| `0.4.0` | Rencana | **Gelombang 2**: `Revolve`, `Sweep` (jalur 3D anti-pelintir), dan `Smooth` + `Crease`, serta akselerasi kernel Rust opsional (`native/cadops_kernel/`). |
| `1.0.0` | Rencana | `cad_batch_execute` atomik dan sinkronisasi penuh lintas 6 plugin ekosistem. |

Rujukan hasil audit teknis tersedia di [Master Plan v2](MASTER-PLAN.md).
