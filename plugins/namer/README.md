# pulgin-namer (Sket Namer)

SketchUp Ruby extension with structured group naming, real-time viewport hover HUD for dimensions and drop clearance, 3-stage visibility control (Solid, Ghost Wireframe, Hidden), A/B design option switcher, model health diagnostics with quick fixes, and plug-and-play MCP Ecosystem Hub integration.

## Target users and scope

- **Target users:** SketchUp interior designers, woodworkers, and architectural modelers working with nested groups and components.
- **Covered (Wave 1 + Wave 2 + Wave 3, v0.6.0):**
  - Inline panel rename (with draft preservation across auto-refresh and optional shared component definition rename), `F2`/`Enter`/`R` quick rename and context menu at cursor, sequential click naming mode, pattern batch rename (`[Kategori]_[PxLxT]_[Urut]`, including inside active edited groups), unnamed object 3D highlight, and one-click **Auto-Sync Name Prefix to SketchUp Tags**.
  - Accurate world-scaled W x D x H viewport hover HUD with parent path, material, non-uniform scale alert, refined decimal warning, grounded/floating check, and `D` drop-to-surface action.
  - True 3-stage visibility control (Solid, click-through non-destructive Ghost Wireframe with full nested sub-group rendering), non-destructive **Thickness Heatmap Overlay** (`<=6mm` to `>=21mm` color bands with 2D legend), nested isolation, deep unhide with hidden-layer/Tag awareness, flexible 4-slot presets (save, rename, delete), collapsible hierarchy tree, search bulk actions, and automatic `_A`/`_B` design option switcher.
  - Model health scanner (loose geometry, winding-verified reversed faces, unnamed objects, >50m outliers, non-uniform scale), **Identical Geometry Finder & Merger** (merge identical groups into a shared Component safely), plus Loose Geometry Radar and one-click grouping.
  - Plug-and-play connection to `Plugin-MCP-Sket` via `$BIMA_SKETCHUP_MCP_REGISTRY_QUEUE` (including `open_panel` from the Hub).
- **Not covered:** Cloud model hosting, photorealistic rendering engines, or external ERP backends.

## Build, test, and local sync

```powershell
# Verify project structure, LF line endings, and audit compliance
powershell -NoProfile -ExecutionPolicy Bypass -File tests/verify_scaffold.ps1

# Package SketchUp extension (.rbz) into .artifacts/
python scripts/build_rbz.py

# Sync directly into local SketchUp Desktop Plugins (or use install_ecosystem.py in Plugin-MCP-Sket)
python scripts/install_local.py --version 2027
```

## Open Sket Namer in SketchUp

Install via `scripts/install_local.py` or `.artifacts/pulgin_namer-0.6.0.rbz` in Extension Manager and restart SketchUp. The **Sket Namer** toolbar appears on first launch (Windows: **View -> Toolbars -> Sket Namer**, or **Extensions -> Sket Namer**).

- **Buka Panel Sket Namer**: Opens the 3-tab panel (**Objek & Mata**, **Penama**, **Kerapian**) with live SketchUp model sync.
- **Aktifkan Sorot 3D & Penama**: Activates the viewport hover HUD (`F2`/`Enter` or right-click to rename, `D` to drop floating objects, click to select or apply sequential names).

## SketchUp MCP Ecosystem integration

Sket Namer automatically registers 15 tools into the SketchUp MCP Hub (`Plugin-MCP-Sket` v0.6.0+):

| MCP Tool / Plugin Tool | Action |
|---|---|
| `namer_inspect_object` (`inspect_object`) | Inspect world dimensions, hierarchy path, material, visibility, layer state, and scale warnings. |
| `namer_rename` (`rename_sequence` / `batch_rename`) | Single rename (optional definition rename), sequential rename, or pattern-based batch rename. |
| `namer_set_visibility` (`set_visibility` / `unhide_all_deep`) | Set `solid`, `ghost`, or `hidden`, or unhide all nested objects (and optionally hidden layers). |
| `namer_focus_object` (`focus_object`) | Frame the camera and show a viewport callout, or clear focus. |
| `namer_health_scan` (`health_scan`) | Scan model hygiene and return clickable/structured findings. |
| `isolate_objects` | Isolate single or nested objects with state memory, or restore previous visibility. |
| `drop_to_surface` | Drop a floating object (or lift a below-ground one) to rest flush on the surface below. |
| `switch_ab_option` | List or toggle `_A` / `_B` design option pairs. |
| `group_loose_geometry` | Wrap ungrouped top-level edges/faces into a named group. |
| `toggle_thickness_heatmap` | Toggle non-destructive board thickness color overlay (`<=6mm`..`>=21mm`). |
| `merge_identical_groups` | Find identical groups and merge them into a shared Component definition. |
| `sync_names_to_tags` | Automatically assign objects to SketchUp Tags by name prefix. |
| `toggle_hover_card` | Show or hide the automatic cursor-hover floating callout card. |

## Documentation

- [Architecture](ARCHITECTURE.md)
- [Feature Blueprint](docs/FEATURE-BLUEPRINT.md)
- [Wave 1 Ecosystem Design](docs/superpowers/specs/2026-12-03-sket-namer-ecosystem-design.md)
- [Incidents](INCIDENTS.md)
