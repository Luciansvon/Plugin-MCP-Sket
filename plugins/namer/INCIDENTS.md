# Project Incidents

Project-specific incidents stay in this repository unless promoted to `B.I.M.A-DEV-INFRA/docs/incidents/GLOBAL-KNOWN-ISSUES.md` under global criteria.

## Incident format

```md
## INC-0001 - Short title

Status: Open | Investigating | Mitigated | Resolved
First observed: YYYY-MM-DD
Affected version/commit:
Environment:
Related issue/PR:

### Symptom
What happened.

### Reproduction
Minimal reproducible steps.

### Evidence
Logs, screenshots, workflow runs, metrics, artifacts.

### Root cause
Confirmed cause. Do not guess.

### Fix
Corrective change.

### Validation
How the fix was proven.

### Recurrence risk
What could make it happen again.

### Global promotion check
- [ ] Same root cause seen in another project
- [ ] Root cause belongs to shared infrastructure
- [ ] Shared prevention/change required
```

---

## INC-0001 - Pulgin Namer available only through Extensions

Status: Resolved
First observed: 2026-12-03
Affected version/commit: v0.1.0
Environment: SketchUp Desktop

### Symptom

Opening the Eye panel or activating the Hover HUD required navigating the Extensions submenu.

### Root cause

The extension registered menu items without registering a SketchUp toolbar. The Eye dialog also lacked an initial callback to list model entities and reused the closed dialog.

### Fix

Register a Sket Namer toolbar with shared menu commands. Request model data from the dialog on load and create a fresh dialog when reopened.

### Validation

Verified toolbar command registration, dialog lifecycle, and panel smoke test in Chromium.

---

## INC-0002 - BoundingBox axis swap, non-existent find_entity_by_id, and broken Ghost mode

Status: Mitigated
First observed: 2026-12-03
Affected version/commit: v0.3.0
Environment: SketchUp Desktop 2027

### Symptom

1. Hover HUD and panel dimensions swapped Y/Z axes and misreported rotated or nested-scaled objects.
2. Cycling visibility via `cycle_state` failed because `Sketchup::Model#find_entity_by_id` does not exist in the SketchUp Ruby API.
3. Ghost mode had no visual rendering, `HudTool` lacked rename actions and status cleanup, and `panel` did not sync with model changes.

### Root cause

1. `Inspector` read `bb.width`, `bb.height`, `bb.depth` directly (in SketchUp API, `height` is Y and `depth` is Z) instead of computing local bounds with world transformation scale factors.
2. `VisibilityManager.cycle_state` called non-existent `model.find_entity_by_id` instead of resolving `persistent_id` paths.
3. Ghost rendering, entity observers, and core Namer/HealthScanner implementations were unbuilt stubs.

### Fix

Rewrote `Inspector`, `Namer`, `VisibilityManager`, `HealthScanner`, `HudTool`, `EcosystemOverlay`, and `main.rb` observers in v0.4.0, plus added `EcosystemBridge` for plug-and-play MCP integration.

### Validation

Verified via `tests/verify_scaffold.ps1`, `tests/panel_smoke.py` in Chromium, `scripts/build_rbz.py`, and byte-verified local installation to SketchUp 2027; pending final live click-through by the user in SketchUp Desktop 2027.

---

## INC-0003 - v0.4.0 audit defects across batch rename, HudTool, Ghost overlay, isolation, and health scanner

Status: Mitigated
First observed: 2026-12-03
Affected version/commit: v0.4.0
Environment: SketchUp Desktop 2027 (Windows)

### Symptom

1. Batch rename failed when editing inside an active group (`active_path`).
2. `HudTool` hotkey `R` conflicted with SketchUp's Rectangle shortcut, nested clicks failed to select safely, post-rename HUD info lost world scale, and switching tools left the panel's sequential mode badge stuck active.
3. Ghost wireframes dropped nested sub-group edges, could not be camera-focused, drifted on move/undo when the panel was closed, and resurrected as ghost after native SketchUp unhide + native hide.
4. Nested isolation only operated on top-level containers; `HealthScanner` reported false-positive reversed faces on open architectural geometry; `Inspector.collect_hierarchy` performed O(N^2) path lookups; and `eye_panel.js` wiped inline rename input drafts on auto-refresh.

### Root cause

1. `selection_targets` wrapped `model.selection` without prepending `model.active_path`.
2. `HudTool` lacked `F2`/`Enter`/`getMenu`, ignored `model.active_entities`, omitted `@hovered_instance_path` on refresh, and did not notify `@on_sequence_changed` on `deactivate`.
3. `EcosystemOverlay` only grepped direct definition edges, `focus_model_path` blocked `visible? == false` ghosts, overlay refresh was gated on `@dialog.visible?`, and `read_vis_state` trusted stale `vis_state` attributes after native unhide.
4. `VisibilityManager.isolate_targets` only snapshotted `model.entities`; `count_suspected_reversed_faces` used bounding-box dot products instead of edge winding seams; `traverse_entities` called `instance_path_from_pid_path` per node; and `setState` unconditionally re-rendered `#entity-list`.

### Fix

Resolved all 10 defects and added Wave 2 workflows (collapsible tree, search bulk actions, layer-hidden alert, flexible presets, A/B switcher, drop-to-surface `D`, loose geometry radar + grouping) in v0.5.0.

### Validation

Verified via `tests/verify_scaffold.ps1`, JS syntax & UI execution checks, `scripts/build_rbz.py`, and byte-verified local installation to SketchUp 2027; awaiting live user verification in SketchUp Desktop 2027.

---

## INC-0004 - Live SketchUp 2027 depth key overwrite, container InstancePath rejection, and passive hover card

Status: Mitigated
First observed: 2026-12-04
Affected version/commit: v0.6.0
Environment: SketchUp Desktop 2027 (Windows)

### Symptom

1. `Inspector.collect_hierarchy` displayed `0` for object depth (`info[:depth]`) on real SketchUp models.
2. `Inspector.resolve_path` and `ObjectFocus` rejected valid top-level and nested container paths in SketchUp 2027, causing `focus_object`, `inspect_object(entity_path: ...)`, and overlay callouts to fail with `not_found`.
3. Users expected the floating callout card with leader line to appear automatically on passive cursor hover without switching tools, plus a toolbar/panel toggle to hide it.

### Root cause

1. `Inspector.traverse_entities` overwrote `info[:depth]` (dimensional depth string) with `parents.length` (hierarchy nesting depth).
2. `Sketchup::Model#instance_path_from_pid_path` and `Sketchup::InstancePath#valid?` in SketchUp 2027 behave inconsistently when the leaf entity is a container (`Group`/`ComponentInstance`) rather than geometry.
3. Hover callouts only rendered when `HudTool` was explicitly activated.

### Fix

1. Moved hierarchy nesting depth to `info[:tree_depth]` in `Inspector` and `main.rb`.
2. Replaced `instance_path_from_pid_path` / direct `InstancePath#valid?` checks with deterministic PID traversal and `Inspector.path_valid?`, `path_leaf`, `path_transformation` helpers across `pulgin-namer` and `plugin-BOM`.
3. Added `Viewport::AutoHoverTracker` (passive Win32 cursor-to-viewport `PickHelper` polling with DPI scaling and active-window guards) driving `EcosystemOverlay#hover_path`, plus a persistent `toggle_hover_card` toolbar/panel/MCP control.

### Validation

Verified via `tests/verify_scaffold.ps1`, Chromium Playwright UI smoke test, deterministic RBZ build, and byte-verified local installation to SketchUp 2027; awaiting live user reopen verification in SketchUp Desktop 2027.
