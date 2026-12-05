# Feature Blueprint: pulgin-namer

Complete consolidated summary of all brainstormed features for the SketchUp Group Namer, Viewport Hover HUD, and Eye Visibility UI.

## 1. Core Concept

Combine three daily SketchUp workflows into one unified HUD and control panel:
1. Fast structured naming for groups and components.
2. Zero-click viewport hover inspection (name, overall dimensions, hierarchy, clearance).
3. Modern 3-stage visibility control (Eye UI) across nested hierarchies without relying on complex Tag setups.

## 2. Viewport Hover HUD (Smart Inspector)

- **Overall Dimensions and Material Preview:** Display W x D x H in active model units, primary material name, surface area, and volume on cursor hover.
- **Nested Hierarchy Path:** Show full parent chain (for example `Floor 1 / Kitchen / Lower Cabinet`) without opening Outliner.
- **Odd Dimension and Non-Uniform Scale Alert:** Highlight accidental decimal dimensions (such as `120.004 cm`) or unreset scaling.
- **X-Ray Peel (`Alt + Scroll`):** Temporarily turn outer nested groups into translucent ghost wireframes while hovering so inner boards can be inspected without double-clicking inside.
- **Floating and Collision Laser Check:** Cast downward and lateral rays on hover to report `Grounded`, `Floating 0.4 cm`, or `Intersecting wall 1.5 cm`.
- **Performance and Reversed-Face Radar:** Color-code object edges by polygon weight (green to red) and warn if reversed (blue back) faces exist inside the group.
- **Clearance Zone Projection:** Groups named with keywords (`Door`, `Drawer`, `Chair`, `Cabinet`) project dashed swing or pull zones on the floor, turning red if obstructed.
- **Ergonomic Check:** Compare group dimensions against furniture standards (for example flagging a `Desk` at `88 cm` height against the `72-75 cm` standard).
- **Live Material and Cost HUD:** Estimate sheet or linear material usage (such as plywood sheets) directly from group dimensions.

## 3. Rapid Naming and Cleanup Tools

- **Barcode Scanner Mode:** Set a prefix once (`Column_`) and click objects sequentially to auto-number (`Column_01`, `Column_02`) with floating 3D badges.
- **Template Batch Rename:** Auto-generate names using patterns like `[Category]_[WxDxH]_[Seq]`.
- **Unnamed Group Highlighter:** Highlight all entities still using default names (`Group`, `Component#1`) in translucent red.
- **Identical Geometry Finder:** Select one group to locate all matching groups across the scene and convert them into shared Component instances.
- **Cursor Quick-Actions:**
  - `R`: Inline rename input right beside the cursor.
  - `D`: Drop floating object straight onto the surface below.
  - `C`: Merge identical groups into one Component.
- **Quick Cutlist / BOM Export:** Export selected named groups to CSV with name, dimensions, quantity, and material.
- **Hover Sticky Notes:** Attach short revision notes to a group that appear only when hovered.

## 4. Eye UI (3-Stage Visibility Control)

- **3-Stage Eye Toggle:** Cycle any group or keyword match through **Solid** -> **Ghost Wireframe (click-through)** -> **Hidden**. Ghost mode keeps architectural boundaries visible while allowing edits to furniture behind walls or ceilings.
- **Deep Hidden Counter and Unhide All:** Badge showing total hidden objects across all nested levels, expandable into a named list with one-click deep unhide.
- **Hover-to-Ghost Preview:** Hovering an item in the hidden list renders a temporary blue silhouette in the viewport before unhiding.
- **Camera-Aware Auto-Peel:** Automatically switch `Wall` or `Ceiling` groups to Ghost/Hidden when they block the camera view, restoring them as the camera orbits away.
- **Zero-Tag Keyword and Dimension Search (`Alt + Space`):** Filter and toggle visibility by name (`Chair`) or dimension expression (`H > 200cm`, `W = 60cm`) without creating Tags.
- **Multi-Object Focus Mode with State Memory:** Isolate multiple unrelated objects at once and restore prior hidden states cleanly when exiting Focus Mode.
- **X-Ray Flashlight Hold (`Shift + H`):** Temporarily reveal all hidden entities while held; click any entity to unhide it permanently.
- **Camera-Independent Visibility Presets:** Save 4 to 5 visibility slots (`1: Structure`, `2: Furniture`, `3: No Ceiling`) without altering camera position or shadows.

## 5. Presentation, Hygiene, and Pro Navigation

- **A/B Design Option Switcher:** Groups ending in `_A` and `_B` (`Kitchen_A`, `Kitchen_B`) automatically generate a one-click `Option A / Option B` toggle in the Eye UI.
- **Instant Exploded View with Dimension Labels:** Temporarily explode sub-groups of an assembly outward with floating size callouts for joinery checks or workshop screenshots.
- **Construction Sequence Slider:** Numbered prefixes (`01_Foundation`, `02_Columns`) unlock a 0% to 100% timeline scrubber.
- **Thickness Heatmap Overlay:** Temporarily color panels by minimum thickness (for example `18 mm` blue, `12 mm` yellow, `6 mm` green) without altering real materials.
- **Loose Geometry Radar:** Hide all Groups and Components with one click to expose ungrouped edges and faces.
- **Outlier Compass (Anti-Clipping):** Detect objects far from model origin, show a 3D directional arrow, and offer one-click centering.
- **Smart Lock:** Prevent accidental selection or movement while preserving inference snapping.
- **Auto-Sync Name to LayOut Tags:** Optionally map prefixes (`FURN_Table`, `MEP_Light`) to native SketchUp Tags automatically.
- **Radial Pie Menu:** Hold hotkey on hover for cursor-centered actions (Up: Rename, Right: Eye Toggle, Down: Isolate, Left: Copy Dimensions).

## 6. Phased Delivery Roadmap

- **Phase 1 (MVP):** Hover HUD (name, WxDxH, hierarchy path), Inline Rename (`R`), Barcode Scanner Mode, and Eye UI (Solid/Hidden + Deep Hidden Counter + Keyword Filter).
- **Phase 2 (Interior & Woodwork):** Ghost Wireframe mode, Clearance Zone projection, Thickness Heatmap, Quick Cutlist CSV export, and Floating/Collision laser check.
- **Phase 3 (Presentation & Pro):** A/B Option Switcher, Exploded View, Construction Slider, Camera Auto-Peel, Smart Lock, and Radial Pie Menu.
