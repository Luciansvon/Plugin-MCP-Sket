# Project Architecture

## Project identity

- Name: `pulgin-namer` (Display name: **Sket Namer**, v0.6.0)
- Source: `Plugin-MCP-Sket/plugins/namer`
- Type: SketchUp Desktop Ruby Extension (`.rbz`) with `HtmlDialog` UI and MCP Ecosystem Hub registration
- Platforms: Windows 10/11, macOS (SketchUp Pro 2022-2027)
- Primary runtime/toolchain: SketchUp Embedded Ruby 2.7 / 3.2 / 3.4, HTML5/CSS3/Vanilla JS (`UI::HtmlDialog`)

## System overview

```text
SketchUp Viewport (Mouse Hover / Hotkeys / Context Menu / Selection)
  |
  +---> [Viewport HUD Tool] (Sketchup::Tool + view.draw2d HiDPI-aware cards)
  |       |
  |       +---> [Inspector Engine] (O(N) world WxDxH, ghost state tracking, drop raytest)
  |       +---> [Namer Engine] (Inline, F2/Enter/Menu rename, sequential, batch, drop-to-surface)
  |       +---> [Health Scanner] (Winding-checked reversed faces, loose geometry quick-fix)
  |
  +---> [Sket Namer Panel] (UI::HtmlDialog <-> Ruby JSON bridge + Observers)
  |       |
  |       +---> [Visibility Manager] (Solid/Ghost/Hidden, nested isolation, presets, A/B switcher, loose radar)
  |       +---> [Geometry Tools] (Identical group finder/merger, prefix-to-Tag sync)
  |       +---> [EcosystemOverlay] (Sketchup::Overlay for Ghost Wireframe, Unnamed, Thickness Heatmap, Focus)
  |
  +---> [Auto Hover Tracker] (Win32 cursor + PickHelper passive hover, toggleable on toolbar/panel)
  |
  +---> [Ecosystem Bridge] ($BIMA_SKETCHUP_MCP_REGISTRY_QUEUE <-> Plugin-MCP-Sket Hub, 15 tools + open_panel)
```

## Major components

| Component | Responsibility | Technology | Notes |
|---|---|---|---|
| `src/pulgin_namer.rb` | Extension registration entry point | SketchUp Ruby API | Registers `Sket Namer` (`pulgin_namer` v0.6.0) |
| `src/pulgin_namer/main.rb` | Commands, observers, `HtmlDialog` bridge | SketchUp Ruby API | Refreshes overlay independently of dialog state |
| `src/pulgin_namer/viewport/hud_tool.rb` | Cursor HUD card, `F2`/`Enter`/`D`, context menu | `Sketchup::Tool` + `view.draw2d` | Syncs sequence exit on deactivate, active-context select |
| `src/pulgin_namer/viewport/object_focus.rb` | Camera framing + unified 3D overlay | `Sketchup::Overlay` | Renders Ghost wireframes, Unnamed, Thickness Heatmap, Focus |
| `src/pulgin_namer/core/inspector.rb` | O(N) world WxDxH, hierarchy, drop raytest | Ruby (`Geom::BoundingBox`, transform) | Tracks explicit ghost vs native SketchUp unhide |
| `src/pulgin_namer/core/namer.rb` | Safe rename, sequential, batch, drop-to-surface | Ruby + Undo transactions | Supports nested paths and component definition rename |
| `src/pulgin_namer/core/visibility_manager.rb` | 3-stage visibility, nested isolation, presets, A/B, radar | Ruby + attribute dictionaries | Bulk actions, layer-hidden awareness, preset rename/delete |
| `src/pulgin_namer/core/health_scanner.rb` | Model hygiene diagnostics + quick fixes | Ruby entity traversal | Winding seam reversed-face check, select/group loose geometry |
| `src/pulgin_namer/core/geometry_tools.rb` | Identical group merger + prefix-to-Tag sync | Ruby + Undo transactions | Orientation-safe component conversion and auto Tag creation |
| `src/pulgin_namer/viewport/auto_hover.rb` | Passive cursor hover detection on SketchUp viewport | Ruby `Fiddle` + `PickHelper` | Drives floating callout without switching tools; DPI-aware |
| `src/pulgin_namer/core/ecosystem_bridge.rb` | Plug-and-play registration to MCP Hub | `$BIMA_SKETCHUP_MCP_REGISTRY_QUEUE` | Exposes 15 tools + `open_panel` regardless of load order |
| `src/pulgin_namer/ui/eye_panel.*` | 3-tab Indonesian glass-blue panel | HTML5, CSS3, Vanilla JS | Collapsible tree, bulk search bar, preserves rename drafts |

## Build / test / release interface

- Scaffold & LF audit: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/verify_scaffold.ps1`
- Unit test command: `ruby -Isrc tests/test_core.rb`
- Panel UI smoke test: `python tests/panel_smoke.py`
- Build RBZ: `python scripts/build_rbz.py` (outputs `.artifacts/pulgin_namer-0.6.0.rbz` and `.artifacts/pulgin_namer.rbz`)
- Local SketchUp install: `python scripts/install_local.py --version 2027`

## B.I.M.A-DEV-INFRA integration

Shared workflows used:

- `Luciansvon/B.I.M.A-DEV-INFRA/.github/workflows/repository-audit.yml@07ab3086e79a8daff13f225fd587d4cd5fea75ba`
