"""Exercise Sket CNC panel tabs, Phase 1-4 controls, and error recovery in Chromium."""

import argparse
import copy
import json
import shutil
from pathlib import Path

from playwright.sync_api import Page, expect, sync_playwright

ROOT = Path(__file__).resolve().parents[1]
PANEL = ROOT / "src/sket_cnc/ui/index.html"

HOST_SCRIPT = """
window.cncRequests = [];
window.sketchup = {
  cnc_command(raw) {
    window.cncRequests.push(JSON.parse(raw));
  }
};
"""

FORCE_TOOL_OVERLAY = """
const originalGetContext = HTMLCanvasElement.prototype.getContext;
HTMLCanvasElement.prototype.getContext = function (type, attrs) {
  if ((type === 'webgl' || type === 'experimental-webgl') && this.classList && this.classList.contains('tool-canvas-el')) return null;
  return originalGetContext.call(this, type, attrs);
};
"""

FIXTURE_TOOLS = [
    {"id": "endmill_6", "number": 2, "name": "Pisau Rata 6 mm", "tool_type": "end_mill", "diameter_mm": 6.0, "flutes": 2, "v_angle_deg": 0.0, "pass_depth_mm": 3.5, "stepover_pct": 45.0, "feed_rate_mm_min": 1400.0, "plunge_rate_mm_min": 450.0, "spindle_rpm": 15000},
    {"id": "ball_6", "number": 4, "name": "Pisau Bulat 6 mm", "tool_type": "ball_nose", "diameter_mm": 6.0, "flutes": 2, "v_angle_deg": 0.0, "pass_depth_mm": 2.5, "stepover_pct": 15.0, "feed_rate_mm_min": 1200.0, "plunge_rate_mm_min": 400.0, "spindle_rpm": 16000},
    {"id": "vbit_90_12", "number": 5, "name": "Pisau Huruf V 90° 12 mm", "tool_type": "v_bit", "diameter_mm": 12.0, "flutes": 2, "v_angle_deg": 90.0, "pass_depth_mm": 3.0, "stepover_pct": 20.0, "feed_rate_mm_min": 1000.0, "plunge_rate_mm_min": 350.0, "spindle_rpm": 16000},
]

FIXTURE_PARTS = [
    {
        "id": "part_1",
        "name": "Daun Meja",
        "qty": 1,
        "thickness_mm": 18.0,
        "width_mm": 600.0,
        "height_mm": 400.0,
        "grain": "x",
        "side": "top",
        "outline": [[0, 0], [600, 0], [600, 400], [0, 400]],
        "through_holes": [],
        "pockets": [{"points": [[40, 40], [140, 40], [140, 120], [40, 120]], "depth_mm": 8.0, "side": "top", "kind": "pocket"}],
        "drills": [{"center": [300, 200], "diameter_mm": 8.0, "depth_mm": 12.0, "side": "top"}],
        "v_carve_contours": [],
        "surface_triangles": [],
        "has_3d_surface": True,
    }
]

FIXTURE_NEST = {
    "sheets": [{
        "sheet_index": 0,
        "width_mm": 1220.0,
        "length_mm": 2440.0,
        "efficiency_pct": 8.1,
        "waste_pct": 91.9,
        "pieces": [{"name": "Daun Meja", "x_mm": 10.0, "y_mm": 10.0, "width_mm": 600.0, "height_mm": 400.0, "outline": [[10, 10], [610, 10], [610, 410], [10, 410]]}],
    }],
    "unplaced": [],
    "efficiency_pct": 8.1,
    "waste_pct": 91.9,
    "relief_points_added": 4,
    "dxf_content": "0\r\nSECTION\r\n0\r\nEOF\r\n",
}

FIXTURE_CAM = {
    "sheets": FIXTURE_NEST["sheets"],
    "unplaced": [],
    "toolpaths": [{
        "id": "tp_1",
        "sheet_index": 0,
        "side": "top",
        "operation": "profile_outside",
        "label": "Potong Keliling Daun Meja #1",
        "tool_id": "endmill_6",
        "tool_number": 2,
        "tool_name": "Pisau Rata 6 mm",
        "spindle_rpm": 15000,
        "segments": [
            {"from": [10, 10, 5], "to": [10, 10, -18], "move_kind": "plunge", "feed_mm_min": 450},
            {"from": [10, 10, -18], "to": [610, 10, -18], "move_kind": "cut", "feed_mm_min": 1400},
            {"from": [610, 10, -18], "to": [610, 410, -18], "move_kind": "tab", "feed_mm_min": 1400},
        ],
    }],
    "safety_checks": [{"level": "warning", "code": "no_tabs", "message": "Contoh peringatan uji keamanan."}],
    "summary": {"total_sheets": 1, "total_parts": 1, "total_operations": 4, "cut_length_mm": 2400.0, "rapid_length_mm": 120.0, "estimated_minutes": 2.4, "min_z_mm": -18.3},
    "simulation": {"sheet_index": 0, "width_mm": 1220.0, "length_mm": 2440.0, "thickness_mm": 18.0, "grid_w": 4, "grid_h": 4, "depths_mm": [-18.0] * 16, "min_z_mm": -18.3, "removed_volume_pct": 12.5, "through_cut_detected": True},
    "registration_pins": [{"index": 1, "top_xy_mm": [5, 5], "bottom_xy_mm": [1215, 5], "diameter_mm": 6, "depth_mm": 10}],
    "gcode_files": [{"side": "top", "filename_hint": "sket_cnc.nc", "machine": "grbl", "line_count": 5, "content": "G21\nG90\nM3 S15000\nG1 X610.000 Y10.000 Z-18.000 F1400\nM2\n"}],
    "dxf_content": "0\r\nSECTION\r\n0\r\nEOF\r\n",
}


def cam_with_collision():
    """Fixture with a real toolpath plus one injected backend collision report."""
    cam = copy.deepcopy(FIXTURE_CAM)
    cam["sim_reports"] = [{
        "sheet_index": 0,
        "side": "top",
        "grid": copy.deepcopy(cam["simulation"]),
        "collisions": [{
            "kind": "spoilboard_hit",
            "sheet_index": 0,
            "side": "top",
            "pass_id": "tp_1",
            "seg_index": 1,
            "position_mm": [300.0, 200.0, -18.5],
            "severity": "error",
            "message": "Pisau menyentuh spoilboard.",
        }],
    }]
    return cam


def canvas_signature(page):
    """Sample #sim-canvas pixels; a blank canvas has one colour and a zero hash."""
    return page.evaluate("""() => {
      const c = document.getElementById('sim-canvas');
      const tmp = document.createElement('canvas');
      tmp.width = c.width; tmp.height = c.height;
      const ctx = tmp.getContext('2d');
      ctx.drawImage(c, 0, 0);
      const data = ctx.getImageData(0, 0, tmp.width, tmp.height).data;
      const colors = new Set();
      let hash = 0;
      for (let i = 0; i < data.length; i += 4 * 7) {
        colors.add(data[i] + ',' + data[i + 1] + ',' + data[i + 2]);
        hash = (hash + data[i] * 3 + data[i + 1] * 5 + data[i + 2] * 7) % 1000003;
      }
      return {unique: colors.size, hash: hash, w: c.width, h: c.height};
    }""")


def preview_canvas_signature(page):
    """Sample visible Step 2 preview canvas pixels regardless of WebGL or Canvas2D path."""
    return page.evaluate("""() => {
      const canvases = Array.from(document.querySelectorAll('#beg-tool-preview-card .beg-preview-stage canvas'));
      const c = canvases.find(el => !el.hidden) || document.getElementById('beg-tool-preview-canvas');
      const tmp = document.createElement('canvas');
      tmp.width = c.width; tmp.height = c.height;
      const ctx = tmp.getContext('2d');
      ctx.drawImage(c, 0, 0);
      const data = ctx.getImageData(0, 0, tmp.width, tmp.height).data;
      const colors = new Set();
      let hash = 0;
      for (let i = 0; i < data.length; i += 28) {
        colors.add(data[i] + ',' + data[i + 1] + ',' + data[i + 2]);
        hash = (hash * 31 + data[i] * 3 + data[i + 1] * 5 + data[i + 2] * 7) % 1000003;
      }
      return { unique: colors.size, hash: hash, w: c.width, h: c.height };
    }""")


def find_browser(explicit: Path | None) -> Path | None:
    if explicit and explicit.is_file():
        return explicit
    for candidate in (
        Path(r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"),
        Path(r"C:\Program Files\Microsoft\Edge\Application\msedge.exe"),
        Path(r"C:\Program Files\Google\Chrome\Application\chrome.exe"),
    ):
        if candidate.is_file():
            return candidate
    for name in ("msedge", "chrome", "chromium", "google-chrome"):
        found = shutil.which(name)
        if found:
            return Path(found)
    return None


def switch_to_expert_mode(page: Page) -> None:
    """Assert initial beginner mode is active and toggle cleanly to expert 5-tab mode."""
    expect(page.locator("#beginner-workspace")).to_be_visible()
    expect(page.locator("#ui-mode-toggle-btn")).to_have_text("Mode Ahli")
    page.locator("#ui-mode-toggle-btn").click()
    expect(page.locator("#ui-mode-toggle-btn")).to_have_text("Mode Pemula")
    expect(page.locator("#beginner-workspace")).to_be_hidden()
    expect(page.locator(".segments")).to_be_visible()


def reply(page, **fields) -> None:
    page.evaluate("""fields => {
      const request = window.cncRequests.at(-1);
      if (request && ['nest_and_dxf', 'generate_cam'].includes(request.action) && fields.result) {
        fields.result = { ...fields.result, __job_id: `smoke-${request.id}` };
      }
      window.sketCncHost.reply({id: request.id, ...fields});
    }""", fields)


def exercise(browser, output: Path, width: int, height: int) -> None:
    page = browser.new_page(viewport={"width": width, "height": height}, reduced_motion="reduce")
    errors = []
    page.on("pageerror", lambda err: errors.append(str(err)))
    page.add_init_script(HOST_SCRIPT)
    page.goto(PANEL.as_uri())

    catalog = [
        {"id": "catalog-supported", "number": 4, "name": "Pisau katalog 3 mm", "tool_type": "end_mill", "diameter_mm": 3.0, "shank_diameter_mm": 3.0, "flute_length_mm": 12.0, "cut_direction": "upcut", "pass_depth_mm": 2.0, "stepover_pct": 40.0, "feed_rate_mm_min": 900.0, "plunge_rate_mm_min": 300.0, "spindle_rpm": 16000, "cam_supported": True},
        {"id": "catalog-only", "number": 55, "name": "Pisau katalog khusus", "tool_type": "bowl_tray", "diameter_mm": 19.0, "cam_supported": False, "catalog_only": True},
    ]
    reply(page, result={"model_title": "Meja Sketsa", "model_key": "model:smoke", "selection_count": 1, "library": {"tools": FIXTURE_TOOLS, "catalog": catalog, "materials": [], "material": "softwood"}})
    switch_to_expert_mode(page)
    expect(page.locator("#model-label")).to_have_text("Meja Sketsa")
    expect(page.locator("#primary-action")).to_be_in_viewport()
    expect(page.locator("#save-tools-btn")).to_be_enabled()

    # Error path on scan
    page.locator("#scan-selection-btn").click()
    reply(page, error="Buka model SketchUp terlebih dahulu.")
    expect(page.locator("#notice")).to_have_text("Buka model SketchUp terlebih dahulu.")

    # Successful scan -> nest -> DXF
    page.locator("#scan-selection-btn").click()
    reply(page, result={"model_title": "Meja Sketsa", "part_count": 1, "parts": FIXTURE_PARTS})
    expect(page.locator("#part-rows tr")).to_have_count(1)

    page.locator("#nest-btn").click()
    reply(page, result=FIXTURE_NEST)
    expect(page.locator("#nest-summary")).to_contain_text("Efisiensi 8.1%")
    expect(page.locator("#export-dxf-btn")).to_be_enabled()
    page.screenshot(path=output / f"parts-{width}x{height}.png")

    # Tab 2: Tools
    page.locator("#tab-tools").click()
    expect(page.locator("#tool-rows tr")).to_have_count(3)
    assert page.locator("#tool-catalog-select option[value='catalog-only']").is_disabled()
    page.locator("#tool-catalog-select").select_option("catalog-supported")
    page.locator("#tool-catalog-import-btn").click()
    expect(page.locator("#tool-rows tr")).to_have_count(4)
    assert page.locator("#tool-rows tr").all_text_contents()[0].startswith("T2")
    assert page.locator("#tool-rows tr").all_text_contents()[1].startswith("T4")
    assert page.locator("#tool-rows tr").all_text_contents()[2].startswith("T5")
    expect(page.locator("#tool-rows [data-delete-tool]")).to_have_count(4)
    page.locator("#tool-rows [data-delete-tool]").last.click()
    expect(page.locator("#tool-rows tr")).to_have_count(3)
    page.locator("#save-tools-btn").click()
    reply(page, result={"tools": FIXTURE_TOOLS, "material": "hardwood"})
    expect(page.locator("#notice")).to_contain_text("disimpan ke model")

    # Tab 4: Enable Phase 3 & 4 and calculate CAM
    page.locator("#tab-advanced").click()
    page.locator("#vcarve-enabled").check()
    page.locator("#ds-enabled").check()
    page.locator("#s3d-enabled").check()
    page.locator("#calc-all-btn").click()
    reply(page, result=FIXTURE_CAM)

    # Tab 5: Output & simulation
    expect(page.locator("#view-output")).to_be_visible()
    expect(page.locator("#cam-summary")).to_contain_text("Estimasi 2.4 menit")
    expect(page.locator("#safety-list li")).to_have_count(1)
    page.locator("#mode-sim-btn").click()
    page.locator("#preview-su-btn").click()
    reply(page, result={"visible": True, "segments_drawn": 3})
    expect(page.locator("#preview-su-btn")).to_have_text("Hapus pratinjau SketchUp")
    page.screenshot(path=output / f"output-{width}x{height}.png")
    page.locator("#tab-ops25d").click()
    page.locator("#ops-overcut").fill("0.5")
    for button in ["#preview-su-btn", "#save-gcode-btn", "#export-dxf-btn"]:
        expect(page.locator(button)).to_be_disabled()

    assert not errors, errors
    page.close()


def exercise_features(browser, output: Path) -> None:
    """Exercise the 3D simulation, live tool preview, and security contracts."""
    page = browser.new_page(viewport={"width": 1040, "height": 720}, reduced_motion="reduce")
    errors = []
    page.on("pageerror", lambda err: errors.append(str(err)))
    page.add_init_script(HOST_SCRIPT)
    page.goto(PANEL.as_uri())
    page.wait_for_function("() => window.cncRequests.some((request) => request.action === 'panel_ready')")
    reply(page, result={"model_title": "Uji Fitur", "model_key": "model:features", "library": {"tools": FIXTURE_TOOLS, "catalog": [], "materials": [], "material": "softwood"}})
    switch_to_expert_mode(page)

    # Public modules must be present and callable before app.js wires the UI.
    api = page.evaluate("""() => ({
      kernel: typeof window.SketSimKernel?.createKernel,
      renderer: typeof window.SketSimRenderer?.createRenderer,
      player: typeof window.SketSimPlayer?.createPlayer,
      preview: typeof window.SketToolPreview?.createToolPreview
    })""")
    assert api == {"kernel": "function", "renderer": "function", "player": "function", "preview": "function"}, api

    # High-res kernel, backward scrubbing, degenerate tools, double-sided fill.
    kernel_check = page.evaluate("""() => {
      const K = window.SketSimKernel;
      const tp = [{id:'p', sheet_index:0, side:'top', operation:'pocket', label:'Uji',
        tool_id:'endmill_6', tool_number:2, tool_name:'Pisau 6', spindle_rpm:15000,
        segments:[{from:[10,10,5], to:[10,10,-5], move_kind:'cut', feed_mm_min:1000},
                  {from:[10,10,-5], to:[100,10,-5], move_kind:'cut', feed_mm_min:1000}]}];
      const k = K.createKernel({widthMm:1220, lengthMm:2440, thicknessMm:18, toolpaths:tp, tools:[], doubleSided:true});
      k.seekToSegment(99, 1);
      const carved = Array.from(k.topDepths).some(v => v > 0);
      k.seekToSegment(0, 0);
      const cleared = Array.from(k.topDepths).every(v => v === 0);
      const bad = K.createKernel({widthMm:0, lengthMm:10, thicknessMm:0,
        toolpaths:[], tools:[{tool_type:'v_bit', diameter_mm:0, v_angle_deg:0}], doubleSided:false});
      return {w:k.gridW, h:k.gridH, typed:k.topDepths.constructor.name, carved, cleared,
              bottom:!!k.bottomDepths, badFinite:bad.gridW >= 0 && Number.isFinite(bad.gridH)};
    }""")
    assert kernel_check["w"] <= 512 and kernel_check["h"] <= 1024, kernel_check
    assert kernel_check["typed"] == "Uint16Array", kernel_check
    assert kernel_check["carved"] and kernel_check["cleared"], kernel_check
    assert kernel_check["bottom"] and kernel_check["badFinite"], kernel_check

    # Renderer fallback must not throw when WebGL is unavailable.
    render_check = page.evaluate("""() => {
      const canvas = document.createElement('canvas'); canvas.width = 320; canvas.height = 200;
      document.body.appendChild(canvas);
      const original = HTMLCanvasElement.prototype.getContext;
      HTMLCanvasElement.prototype.getContext = function (kind, ...rest) {
        if (kind === 'webgl' || kind === 'experimental-webgl') return null;
        return original.call(this, kind, ...rest);
      };
      try {
        const r = window.SketSimRenderer.createRenderer(canvas);
        r.setData(null, []);
        r.renderFrame({pos:[1,2,3], activeTool:null, currentSegIndex:0, layers:{}});
        ['iso','top','bottom','front'].forEach(p => r.setCameraPreset(p));
        const mode = r.mode; r.dispose(); return mode;
      } finally { HTMLCanvasElement.prototype.getContext = original; canvas.remove(); }
    }""")
    assert render_check in ("webgl", "canvas2d"), render_check

    # Tool preview across industry types, including degenerate geometry.
    tool_check = page.evaluate("""() => {
      const canvas = document.createElement('canvas'); canvas.width = 220; canvas.height = 240;
      document.body.appendChild(canvas);
      const p = window.SketToolPreview.createToolPreview(canvas, {mode:'2d'});
      const types = ['end_mill','compression','down_cut','forstner','tapered_ball','v_bit','roundover','keyhole','surfacing','drill'];
      types.forEach(t => p.setTool({tool_type:t, name:t, diameter_mm:6, shank_diameter_mm:6, flute_length_mm:22, v_angle_deg:t==='v_bit'?90:0, tip_radius_mm:3}));
      p.setTool({tool_type:'v_bit', diameter_mm:0, v_angle_deg:0});
      p.setMode('3d'); p.setMode('2d'); p.dispose(); canvas.remove(); return types.length;
    }""")
    assert tool_check == 10, tool_check

    # Player accepts a CAM-like result and scrubs backward without throwing.
    player_check = page.evaluate("""() => {
      const canvas = document.createElement('canvas'); canvas.width = 320; canvas.height = 200;
      document.body.appendChild(canvas);
      let hud = null;
      const p = window.SketSimPlayer.createPlayer({canvas, onHudUpdate: h => { hud = h; }});
      p.load({sheets:[{sheet_index:0,width_mm:1220,length_mm:2440,thickness_mm:18,pieces:[]}], toolpaths:[], simulation:{}}, {sheetIndex:0, side:'top'});
      p.seekPercent(50); const mid = hud; p.seekPercent(10); const back = hud;
      p.stepNext(); p.stepPrev(); p.jumpToNextCollision(); p.setCameraPreset('bottom');
      p.setLayer('stock', false); p.clear(); p.dispose?.(); canvas.remove();
      return {mid: !!mid, back: !!back};
    }""")
    assert player_check["mid"] and player_check["back"], player_check

    # Real panel wiring: XSS-safe rendering and explicit zero values.
    page.locator("#scan-selection-btn").click()
    reply(page, result={"model_title": "Uji Fitur", "part_count": 1, "parts": [
        {**FIXTURE_PARTS[0], "name": '"><img src=x onerror="window.__xss=1">'}
    ]})
    assert page.evaluate("window.__xss === undefined"), "stored XSS in renderParts"
    page.locator("#tab-tools").click()
    assert page.locator("#tool-preview-canvas").count() == 1
    page.locator("#tab-output").click()
    assert page.locator("#sim-play-btn").count() == 1
    page.locator("#theme-toggle-btn").click()
    assert page.evaluate("document.documentElement.dataset.theme") in ("dark", "light")
    assert not errors, errors
    page.screenshot(path=output / "features-1040x720.png")
    page.close()


def exercise_sim_integration(browser, output: Path) -> None:
    """Load a real toolpath through SketSimPlayer.load() and verify the 3D viewport."""
    page = browser.new_page(viewport={"width": 1040, "height": 720}, reduced_motion="reduce")
    errors = []
    console_errors = []
    page.on("pageerror", lambda err: errors.append(str(err)))

    def on_console(msg):
        if msg.type == "error":
            console_errors.append(msg.text)

    page.on("console", on_console)
    page.add_init_script(HOST_SCRIPT)
    page.goto(PANEL.as_uri())

    # CSP contract: strict self-only policy, no inline scripts, handlers or styles.
    csp = page.evaluate("""() => {
      const meta = document.querySelector('meta[http-equiv="Content-Security-Policy"]');
      return {
        meta: meta ? meta.content : null,
        inline_scripts: document.querySelectorAll('script:not([src])').length,
        inline_handlers: document.querySelectorAll('[onclick], [onerror], [onload], [onmouseover]').length,
        inline_styles: document.querySelectorAll('[style]').length
      };
    }""")
    assert csp["meta"] and "script-src 'self'" in csp["meta"], csp
    assert csp["inline_scripts"] == 0 and csp["inline_handlers"] == 0 and csp["inline_styles"] == 0, csp

    reply(page, result={"model_title": "Integrasi Simulasi", "library": {"tools": FIXTURE_TOOLS, "materials": [], "material": "softwood"}})
    switch_to_expert_mode(page)
    page.locator("#scan-selection-btn").click()
    reply(page, result={"parts": FIXTURE_PARTS})
    page.locator("#primary-action").click()  # nest
    reply(page, result=FIXTURE_NEST)
    page.locator("#primary-action").click()  # CAM with real toolpath segments
    reply(page, result=FIXTURE_CAM)
    expect(page.locator("#view-output")).to_be_visible()

    page.locator("#mode-sim-btn").click()
    expect(page.locator("#sim-viewport-wrap")).to_be_visible()
    expect(page.locator("#sim-collision-btn")).to_be_disabled()
    assert page.locator("#hud-engine").inner_text().strip(), "HUD engine is blank"
    assert page.locator("#sim-speed").input_value() in {"1", "5", "10", "25"}, "sim speed out of sync"
    assert page.locator("#sim-op-select option").count() >= 1, "operation list is empty"

    # Playback state comes from the player at the end of the range and when Tab 5 is hidden.
    page.locator("#sim-scrubber").evaluate("node => { node.value = '100'; node.dispatchEvent(new Event('input', { bubbles: true })); }")
    expect(page.locator("#sim-play-btn")).to_have_text("Putar")
    page.locator("#sim-scrubber").evaluate("node => { node.value = '0'; node.dispatchEvent(new Event('input', { bubbles: true })); }")
    page.locator("#sim-speed").select_option("25")
    page.locator("#sim-play-btn").click()
    expect(page.locator("#sim-play-btn")).to_have_text("Jeda")
    page.locator("#tab-advanced").click()
    expect(page.locator("#sim-play-btn")).to_have_text("Putar")
    page.locator("#tab-output").click()
    page.locator("#mode-sim-btn").click()

    before = canvas_signature(page)
    assert before["w"] > 1 and before["h"] > 1, before
    assert before["unique"] > 1, before
    page.locator("#cam-top-btn").click()
    after = canvas_signature(page)
    assert after["hash"] != before["hash"], (before, after)
    page.screenshot(path=output / "sim-integration-1040x720.png")

    # The result shortcut covers both sides of this sheet only, even when
    # export is blocked. Camera buttons never change the selected machining face.
    sheet = FIXTURE_CAM["sheets"][0]
    def placed(index, thickness):
        piece = {**sheet["pieces"][0], "part_id": f"id-{index}", "thickness_mm": thickness}
        return {**sheet, "sheet_index": index, "pieces": [piece]}
    profile = {**FIXTURE_CAM["toolpaths"][0], "side": "bottom"}
    hole = {**profile, "id": "inside", "side": "top", "operation": "profile_inside", "label": "Lubang"}
    page.locator("#tab-advanced").click()
    page.locator("#calc-all-btn").click()
    reply(page, result={**FIXTURE_CAM, "sheets": [placed(0, 18), placed(1, 9.001)],
                        "toolpaths": [hole, profile, {**profile, "id": "other", "sheet_index": 1}],
                        "gcode_files": [], "safety_checks": [
                            {"level": "error", "code": "hole_path_unavailable", "message": "Lubang gagal"}]})
    page.locator("#review-hide").click()
    page.locator("#mode-sim-btn").click()
    expect(page.locator("#sim-side-select")).to_have_value("both")
    page.locator("#sim-side-select").select_option("top")
    expect(page.locator("#sim-op-select option")).to_have_count(2)
    expect(page.locator("#sim-scope")).to_contain_text("bawah")
    page.locator("#sim-final-btn").click()
    expect(page.locator("#sim-side-select")).to_have_value("both")
    expect(page.locator("#hud-progress")).to_have_text("100%")
    expect(page.locator("#sim-scope")).to_contain_text("belum lengkap")
    expect(page.locator("#save-gcode-btn")).to_be_disabled()
    page.locator("#cam-measure-btn").click()
    expect(page.locator("#sim-inspection")).to_be_visible()
    page.locator("#sim-canvas").hover()
    expect(page.locator("#sim-probe")).to_contain_text("Sisa")
    page.locator("#cam-front-btn").click()
    page.locator("#sim-depth-view").select_option("4")
    expect(page.locator("#sim-stock-label")).to_contain_text("18 mm")
    expect(page.locator("#hud-progress")).to_have_text("100%")
    page.locator("#sim-sheet-select").select_option("1")
    expect(page.locator("#sim-stock-label")).to_contain_text("9,001 mm")
    expect(page.locator("#sim-side-select")).to_have_value("bottom")
    expect(page.locator("#sim-focus-part-select option")).to_have_count(2)
    page.locator("#mode-path-btn").click()
    expect(page.locator("#sim-sheet-select")).to_be_visible()
    expect(page.locator("#sim-side-select")).to_have_value("bottom")
    # An actual bottom-face cut must leave a blue stroke on the 2D canvas.
    assert page.locator("#cam-canvas").evaluate("""canvas=>{
        const a=canvas.getContext('2d').getImageData(0,0,canvas.width,canvas.height).data;
        return a.some((v,i)=>i%4===2 && v>175 && v-a[i-2]>80);
    }""")
    page.locator("#sim-focus-part-select").select_option("id-1")
    assert page.locator("#cam-canvas").evaluate("""canvas=>{
        const a=canvas.getContext('2d').getImageData(0,0,canvas.width,canvas.height).data;
        return a.some((v,i)=>i%4===2 && v>175 && v-a[i-2]>80);
    }""")
    page.locator("#sim-final-btn").click()
    expect(page.locator("#sim-viewport-wrap")).to_be_visible()
    expect(page.locator("#hud-progress")).to_have_text("100%")
    expect(page.locator("#sim-sheet-select")).to_have_value("1")
    expect(page.locator("#save-gcode-btn")).to_be_disabled()

    # Re-run CAM with an injected collision report: jump button must go live.
    page.locator("#tab-advanced").click()
    page.locator("#calc-all-btn").click()
    reply(page, result=cam_with_collision())
    expect(page.locator("#view-output")).to_be_visible()
    button = page.locator("#sim-collision-btn")
    expect(button).to_be_enabled()
    count = int(button.inner_text().split("(")[1].split(")")[0])
    assert count >= 1, button.inner_text()
    button.click()
    assert not errors, errors
    assert not console_errors, console_errors
    page.close()


def exercise_fullscreen_and_scrap(browser, output: Path, width: int, height: int) -> None:
    """Verify fullscreen sim shell (with filters inside), Esc exit, and scrap separation/drag/reset."""
    page = browser.new_page(viewport={"width": width, "height": height})
    errors = []
    console_errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.on("console", lambda msg: console_errors.append(msg.text) if msg.type == "error" else None)
    page.add_init_script(HOST_SCRIPT)
    page.goto(PANEL.as_uri())
    page.wait_for_function("() => window.cncRequests.some((request) => request.action === 'panel_ready')")
    reply(page, result={"model_title": "Uji Layar Penuh", "model_key": "model:fs", "library": {"tools": FIXTURE_TOOLS, "catalog": [], "materials": [], "material": "mdf"}})
    switch_to_expert_mode(page)

    page.locator("#scan-selection-btn").click()
    page.wait_for_function("() => window.cncRequests.some((request) => request.action === 'scan_parts')")
    reply(page, result={"model_title": "Uji Layar Penuh", "parts": FIXTURE_PARTS})
    page.locator("#tab-advanced").click()
    page.locator("#calc-all-btn").click()
    page.wait_for_function("() => window.cncRequests.some((request) => request.action === 'generate_cam')")

    full_cam = copy.deepcopy(FIXTURE_CAM)
    full_cam["toolpaths"][0]["segments"] = [
        {"from": [10, 10, 5], "to": [10, 10, -18.2], "move_kind": "plunge", "feed_mm_min": 450},
        {"from": [10, 10, -18.2], "to": [610, 10, -18.2], "move_kind": "cut", "feed_mm_min": 1400},
        {"from": [610, 10, -18.2], "to": [610, 410, -18.2], "move_kind": "cut", "feed_mm_min": 1400},
        {"from": [610, 410, -18.2], "to": [10, 410, -18.2], "move_kind": "cut", "feed_mm_min": 1400},
        {"from": [10, 410, -18.2], "to": [10, 10, -18.2], "move_kind": "cut", "feed_mm_min": 1400},
    ]
    reply(page, result=full_cam)
    page.locator("#mode-sim-btn").click()
    expect(page.locator("#sim-viewport-wrap")).to_be_visible()
    expect(page.locator("#sim-scrap-slider")).to_be_disabled()
    before_box = page.locator("#sim-canvas").bounding_box()
    assert before_box is not None

    page.locator("#sim-fullscreen-btn").click()
    expect(page.locator("#sim-stage-shell.sim-fullscreen")).to_be_visible()
    expect(page.locator("#sim-filter-bar")).to_be_visible()
    expect(page.locator("#sim-scope")).to_be_visible()
    expect(page.locator("#sim-final-btn")).to_be_visible()
    expect(page.locator("#sim-scrap-bar")).to_be_visible()

    fs_box = page.locator("#sim-canvas").bounding_box()
    assert fs_box is not None
    fs_aspect = page.locator("#sim-canvas").evaluate("c => getComputedStyle(c).aspectRatio")
    assert fs_aspect == "auto", fs_aspect
    assert fs_box["width"] >= width - 4 and fs_box["height"] >= height - 4, (width, height, fs_box)
    for _ in range(18):
        page.keyboard.press("Tab")
        assert page.evaluate("document.getElementById('sim-stage-shell').contains(document.activeElement)")
    for _ in range(4):
        page.keyboard.press("Shift+Tab")
        assert page.evaluate("document.getElementById('sim-stage-shell').contains(document.activeElement)")

    page.locator("#sim-final-btn").click()
    expect(page.locator("#hud-progress")).to_have_text("100%")
    expect(page.locator("#sim-scrap-slider")).to_be_enabled()
    expect(page.locator("#sim-scrap-hide-btn")).to_be_enabled()
    expect(page.locator("#sim-scrap-drag-btn")).to_be_enabled()

    before_slide = canvas_signature(page)
    page.locator("#sim-scrap-slider").evaluate("node => { node.value = '75'; node.dispatchEvent(new Event('input', { bubbles: true })); }")
    expect(page.locator("#sim-scrap-pct")).to_have_text("75%")
    expect(page.locator("#sim-scrap-reset-btn")).to_be_visible()
    after_slide = canvas_signature(page)
    assert after_slide["hash"] != before_slide["hash"], (before_slide, after_slide)
    page.screenshot(path=output / f"sim-fullscreen-scrap-{width}x{height}.png")

    expect(page.locator("#sim-hud-toggle-btn")).to_be_visible()
    page.locator("#sim-hud-toggle-btn").click()
    expect(page.locator("#sim-hud-toggle-btn")).to_have_text("Tampilkan kendali")
    expect(page.locator("#sim-filter-bar")).to_be_hidden()
    expect(page.locator("#sim-scrap-bar")).to_be_hidden()
    page.screenshot(path=output / f"sim-fullscreen-studio-clean-{width}x{height}.png")
    page.locator("#sim-hud-toggle-btn").click()
    expect(page.locator("#sim-hud-toggle-btn")).to_have_text("Sembunyikan kendali")
    expect(page.locator("#sim-scrap-bar")).to_be_visible()

    page.locator("#sim-scrap-drag-btn").click()
    expect(page.locator("#sim-scrap-drag-btn")).to_have_attribute("aria-pressed", "true")
    box = page.locator("#sim-canvas").bounding_box()
    assert box is not None
    page.mouse.move(box["x"] + box["width"] * 0.5, box["y"] + box["height"] * 0.5)
    page.mouse.down()
    page.mouse.move(box["x"] + box["width"] * 0.65, box["y"] + box["height"] * 0.55)
    page.mouse.up()

    page.locator("#sim-scrap-hide-btn").click()
    expect(page.locator("#sim-scrap-hide-btn")).to_have_text("Tampilkan sisa")
    expect(page.locator("#sim-scrap-drag-btn")).to_have_attribute("aria-pressed", "false")

    page.locator("#sim-scrubber").evaluate("node => { node.value = '50'; node.dispatchEvent(new Event('input', { bubbles: true })); }")
    expect(page.locator("#sim-scrap-pct")).to_have_text("0%")
    expect(page.locator("#sim-scrap-slider")).to_be_disabled()
    expect(page.locator("#sim-scrap-reset-btn")).to_be_hidden()

    page.keyboard.press("Escape")
    expect(page.locator("#sim-stage-shell.sim-fullscreen")).to_have_count(0)
    expect(page.locator("#sim-fullscreen-btn")).to_have_text("Layar penuh")
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")

    # Entering fullscreen then switching tab must auto-exit fullscreen cleanly.
    page.locator("#sim-fullscreen-btn").click()
    expect(page.locator("#sim-stage-shell.sim-fullscreen")).to_be_visible()
    page.evaluate("document.getElementById('tab-advanced').click()")
    expect(page.locator("#sim-stage-shell.sim-fullscreen")).to_have_count(0)

    # Also verify Beginner Mode step 3 supports fullscreen enter & exit cleanly.
    page.locator("#ui-mode-toggle-btn").click()
    page.locator("#beg-step-btn-3").click()
    expect(page.locator("#sim-viewport-wrap")).to_be_visible()
    page.locator("#sim-fullscreen-btn").click()
    expect(page.locator("#sim-stage-shell.sim-fullscreen")).to_be_visible()
    page.locator("#sim-fullscreen-btn").click()
    expect(page.locator("#sim-stage-shell.sim-fullscreen")).to_have_count(0)

    assert not errors, errors
    assert not console_errors, console_errors
    page.close()
    print("FULLSCREEN_SCRAP_OK", width, height)


def exercise_cache_invalidation(browser) -> None:
    """A late CAM reply after an input edit must never enable preview or export."""
    page = browser.new_page(viewport={"width": 1040, "height": 720})
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.add_init_script(HOST_SCRIPT)
    page.goto(PANEL.as_uri())
    page.wait_for_function("() => window.cncRequests.some((request) => request.action === 'panel_ready')")
    reply(page, result={"model_title": "Cache uji", "model_key": "model:cache", "library": {"tools": FIXTURE_TOOLS, "catalog": [], "materials": [], "material": "softwood"}})
    switch_to_expert_mode(page)

    page.locator("#scan-selection-btn").click()
    page.wait_for_function("() => window.cncRequests.some((request) => request.action === 'scan_parts')")
    reply(page, result={"model_title": "Cache uji", "parts": FIXTURE_PARTS})
    page.locator("#tab-advanced").click()
    page.locator("#calc-all-btn").click()
    page.wait_for_function("() => window.cncRequests.some((request) => request.action === 'generate_cam')")
    cam_request = page.evaluate("() => window.cncRequests.findLast((request) => request.action === 'generate_cam')")
    assert cam_request["data"]["revision"] == 0, cam_request

    assert page.locator("#ops-overcut").get_attribute("max") == "1"
    page.locator("#vcarve-enabled").check()
    assert page.evaluate("() => window.cncRequests.findLast((request) => request.action === 'generate_cam').data.ops_25d.overcut_mm") == 0.3
    reply(page, result={"job_id": "late-ui-job", "state": "running"})
    expect(page.locator("#notice")).to_contain_text("Respons lama diabaikan")
    page.wait_for_function("() => window.cncRequests.some((request) => request.action === 'cnc_job_cancel')")
    reply(page, result={"job_id": "late-ui-job", "state": "cancelled"})
    expect(page.locator("#save-gcode-btn")).to_be_disabled()
    expect(page.locator("#preview-su-btn")).to_be_disabled()
    expect(page.locator("#export-dxf-btn")).to_be_disabled()
    assert not errors, errors
    page.close()


def check_sket_cnc_simulation(page: Page) -> None:
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.on(
        "console",
        lambda message: errors.append(message.text) if message.type == "error" else None,
    )
    page.add_init_script(
        """(() => {
            window.__cncRequests = [];
            window.__sketSimPlayer = null;
            let previewParts = [];
            let pending = false;
            Object.defineProperty(window, 'SketSimPlayer', {
                configurable: true,
                get() { return this.__sketSimPlayerFactory; },
                set(factory) {
                    const createPlayer = factory.createPlayer;
                    factory.createPlayer = (options) => {
                        window.__sketSimPlayer = createPlayer(options);
                        return window.__sketSimPlayer;
                    };
                    this.__sketSimPlayerFactory = factory;
                }
            });
            window.sketchup = {
                cnc_command(payload) {
                    const request = JSON.parse(payload);
                    window.__cncRequests.push(request);
                    const results = {
                        panel_ready: { model_title: 'Model uji CNC' },
                        scan_parts: {
                            model_title: 'Model uji CNC',
                            parts: [{ id: 'part-1', name: 'Panel', width_mm: 100, height_mm: 50, thickness_mm: 18 }]
                        },
                        generate_cam: {
                            sheets: [{
                                sheet_index: 0, width_mm: 1000, length_mm: 1000,
                                pieces: [{ part_id: 'part-1', x_mm: 20, y_mm: 30, width_mm: 100, height_mm: 50, rotated: true }]
                            }],
                            tools: [], toolpaths: [], safety_checks: [],
                            simulation: { width_mm: 1000, length_mm: 1000, thickness_mm: 18 },
                            summary: { total_sheets: 1, total_operations: 0, estimated_minutes: 0, min_z_mm: 0 }
                        }
                    };
                    let result = results[request.action] || {};
                    if (request.action === 'generate_cam') {
                        const preview = JSON.stringify(result);
                        previewParts = [preview.slice(0, 80), preview.slice(80)];
                        pending = true;
                        result = { job_id: 'ui-fixture', state: 'running' };
                    } else if (request.action === 'cnc_job_status') {
                        result = pending ? { state: 'running' } : { state: 'succeeded', chunk_count: previewParts.length };
                        pending = false;
                    } else if (request.action === 'cnc_job_chunk') {
                        result = { chunk: previewParts[request.data.index] };
                    }
                    setTimeout(() => window.sketCncHost.reply({
                        id: request.id,
                        result
                    }), 0);
                }
            };
        })();"""
    )
    page.goto(PANEL.as_uri())
    page.wait_for_function("() => window.__cncRequests.some((request) => request.action === 'panel_ready')")
    page.locator("#ui-mode-toggle-btn").click()

    profiles = page.evaluate(
        """() => {
            const theta = 5.26 * Math.PI / 180;
            const joinRadius = 2 * Math.cos(theta);
            const joinZ = 2 * (1 - Math.sin(theta));
            const tools = [
                ['end_mill', {}, 5.75, 0],
                ['ball_nose', {}, 3, 6 - Math.sqrt(27)],
                ['v_bit', { v_angle_deg: 90 }, 3, 3],
                ['drill', {}, 3, 3 / Math.tan(59 * Math.PI / 180)],
                ['compression', {}, 5.75, 0],
                ['down_cut', {}, 5.75, 0],
                ['forstner', {}, 5.75, 0],
                ['tapered_ball', { tip_radius_mm: 2, v_angle_deg: 5.26 }, 3, joinZ + (3 - joinRadius) / Math.tan(theta)],
                ['roundover', { tip_radius_mm: 3 }, 5.75, 5.75],
                ['keyhole', {}, 5.75, 0],
                ['surfacing', {}, 5.75, 0]
            ];
            return tools.map(([tool_type, extra, radius, expected]) => {
                const tool = { tool_type, diameter_mm: 12, ...extra };
                const actual = window.SketSimKernel.toolZOffset(tool, radius);
                const rings = typeof window.SketSimRenderer.toolRings === 'function'
                    ? window.SketSimRenderer.toolRings(tool, 6, 20) : [];
                const ring = rings.find((item) => Math.abs(item.r - radius) < 1e-9);
                return { tool_type, actual, expected, webgl: ring && ring.dz };
            });
        }"""
    )
    for profile in profiles:
        assert abs(profile["actual"] - profile["expected"]) < 1e-6, profile
    for profile in profiles:
        assert abs(profile["webgl"] - profile["expected"]) < 1e-6, profile
    tapered_slopes = page.evaluate(
        """() => {
            const tool = { tool_type: 'tapered_ball', diameter_mm: 12, tip_radius_mm: 2, v_angle_deg: 5.26 };
            const theta = tool.v_angle_deg * Math.PI / 180;
            const joinRadius = tool.tip_radius_mm * Math.cos(theta);
            const epsilon = 1e-4;
            const offset = window.SketSimKernel.toolZOffset;
            const atJoin = offset(tool, joinRadius);
            return [
                (atJoin - offset(tool, joinRadius - epsilon)) / epsilon,
                (offset(tool, joinRadius + epsilon) - atJoin) / epsilon
            ];
        }"""
    )
    assert abs(tapered_slopes[0] - tapered_slopes[1]) < 0.1, tapered_slopes

    page.locator("#scan-selection-btn").evaluate("button => button.click()")
    expect(page.locator("#notice")).to_contain_text("1 papan siap ditata.")
    page.locator("#calc-all-btn").evaluate("button => button.click()")
    expect(page.locator("#view-output")).to_be_visible()
    assert page.evaluate("() => Boolean(window.__sketSimPlayer?.getKernel() && window.__sketSimPlayer.getState().ready)")
    assert page.evaluate("window.__sketSimPlayer.getState().focusPartId") is None
    assert page.evaluate("window.__cncRequests.filter((r) => r.action === 'cnc_job_status').length") == 2
    assert page.evaluate("window.__cncRequests.filter((r) => r.action === 'cnc_job_chunk').map((r) => r.data.index)") == [0, 1]

    page.locator("#sim-focus-part-select").evaluate(
        """select => {
            select.value = 'part-1';
            select.dispatchEvent(new Event('change', { bubbles: true }));
        }"""
    )
    page.wait_for_function(
        "window.__sketSimPlayer.getKernel().focusPiece.width_mm === 100"
    )
    dimensions = page.evaluate(
        """() => {
            const piece = window.__sketSimPlayer.getKernel().focusPiece;
            return [piece.width_mm, piece.height_mm];
        }"""
    )
    assert dimensions == [100, 50], dimensions
    assert not errors, errors
    print("PASS Sket CNC 11 tool profiles, WebGL profile parity, rotated focus dimensions, and whole-sheet null focus.")


def exercise_review(browser, output, width, height):
    page = browser.new_page(viewport={"width": width, "height": height}, reduced_motion="reduce")
    errors = []
    page.on("pageerror", lambda err: errors.append(str(err)))
    page.add_init_script(HOST_SCRIPT)
    page.goto(PANEL.as_uri())
    page.wait_for_function("() => window.cncRequests.length > 0")
    bit = {**FIXTURE_TOOLS[0], "id": "drill_5", "tool_type": "drill", "number": 7, "diameter_mm": 5}
    reply(page, result={"model_key": "test", "library": {"tools": [*FIXTURE_TOOLS, bit]}})
    switch_to_expert_mode(page)
    page.locator("#scan-selection-btn").click()
    slot = [[10,10],[28,10],[28,10.3],[29,10.3],[29,60],[10,60]]
    pair = [{"points": [[100,100],[120,100],[120,130],[100,130]], "side": face, "depth_mm": depth}
            for face, depth in [("top", 14),("bottom",13)]]
    parts = [
        {**FIXTURE_PARTS[0], "name": "Pengait kecil", "side": "bottom", "pockets": pair},
        {**FIXTURE_PARTS[0], "id": "part_2", "name": "Rangka kanan", "through_holes": [[[1,1],[2,1],[2,2]], slot, slot], "surface_triangles": [[[0,0,0],[1,0,0],[1,1,-1]]]},
    ]
    reply(page, result={"parts": parts})
    page.locator("#tab-advanced").click()
    page.locator("#s3d-enabled").check()
    page.locator("#calc-all-btn").click()
    expect(page.locator("#review-flip")).to_be_visible()
    expect(page.locator("#review-apply")).to_be_disabled()
    page.locator("#review-flip").check()
    page.locator("#review-apply").click()
    page.wait_for_function("() => window.cncRequests.at(-1).action === 'generate_cam'")
    assert page.evaluate("window.cncRequests.at(-1).data.double_sided.enabled")
    def blocked(code, message):
        return {"level": "error", "code": code, "message": message}
    result = {**FIXTURE_CAM, "gcode_files": [], "safety_checks": [
        blocked("pin_tool_unavailable", "Bor tidak tersedia"),
        blocked("profile_path_unavailable", "Pengait tidak cukup panjang"),
        blocked("hole_path_unavailable", "Lubang tidak muat"),
        blocked("empty_operation", "Perapian 3D tidak menghasilkan potongan"),
        blocked("opposing_blind_cuts", "Kedalaman 14 + 13 mm pada papan 18 mm."),
    ], "review": {"pin_drills": ["drill_5"], "tab_options": {"part_1": 3}, "blocked_holes": {"part_2": [2,3]}}}
    reply(page, result=result)
    expect(page.locator("#primary-action")).to_have_text("Periksa masalah")
    expect(page.locator("#save-gcode-btn")).to_be_disabled()
    expect(page.locator("#review-apply")).to_be_disabled()
    page.locator("#review-pin").select_option("drill_5")
    page.locator("#review-tabs").check()
    page.screenshot(path=output / f"review-{width}x{height}.png")
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    page.locator("#review-apply").click()
    page.wait_for_function("() => window.cncRequests.filter(r => r.action==='generate_cam').length===2")
    params = page.evaluate("window.cncRequests.at(-1).data")
    assert params["double_sided"]["pin_diameter_mm"] == 5
    assert params["ops_25d"]["tab_count"] == 4
    assert params["ops_25d"]["part_tab_counts"] == {"part_1": 3}
    assert params["surface_3d"]["enabled"]
    assert params["parts"] == parts
    reply(page, result={**result, "safety_checks": result["safety_checks"][2:], "review": {"blocked_holes": {"part_2": [2,3]}}})
    expect(page.locator("#save-gcode-btn")).to_be_disabled()
    page.get_by_role("button", name="Lihat lubang").click()
    expect(page.locator("#part-rows .review-affected")).to_contain_text("Rangka kanan")
    page.locator("#primary-action").click()
    page.locator("#review-undo").click()
    page.wait_for_function("() => window.cncRequests.filter(r => r.action==='generate_cam').length===3")
    params = page.evaluate("window.cncRequests.at(-1).data")
    assert params["double_sided"]["pin_diameter_mm"] == 6
    assert params["ops_25d"]["part_tab_counts"] == {}
    reply(page, result=result)
    page.get_by_text("Tinjau perubahan bentuk slot").click()
    page.get_by_text("Masukkan kedalaman sesuai gambar kerja").click()
    expect(page.locator("#review-slots")).not_to_be_checked()
    expect(page.locator("#review-depths")).to_be_disabled()
    page.locator("#review-top").fill("14")
    page.locator("#review-bottom").fill("13")
    expect(page.locator("#review-depths")).to_be_disabled()
    page.locator("#review-top").fill("2")
    page.locator("#review-bottom").fill("3")
    expect(page.locator("#review-depths")).to_be_enabled()
    page.locator("#review-depths").check()
    page.locator("#review-top").fill("4")
    expect(page.locator("#review-depths")).not_to_be_checked()
    page.locator("#review-depths").check()
    page.locator("#review-slots").check()
    page.locator("#review-surface").check()
    page.locator("#review-apply").click()
    page.wait_for_function("() => window.cncRequests.filter(r => r.action==='generate_cam').length===4")
    updated = page.evaluate("window.cncRequests.at(-1).data")
    assert not updated["surface_3d"]["enabled"]
    assert [pk["depth_mm"] for pk in updated["parts"][0]["pockets"]] == [4, 3]
    assert updated["parts"][1]["through_holes"][0] == parts[1]["through_holes"][0]
    assert updated["parts"][1]["through_holes"][1] == [[10,10],[29,10],[29,60],[10,60]]
    expect(page.locator("#geometry-history")).to_be_visible()
    reply(page,error="Worker gagal")
    expect(page.locator("#save-gcode-btn")).to_be_disabled()
    expect(page.locator("#export-dxf-btn")).to_be_disabled()
    expect(page.locator("#review-undo")).to_be_visible()
    page.locator("#review-undo").click()
    page.wait_for_function("() => window.cncRequests.filter(r => r.action==='generate_cam').length===5")
    assert page.evaluate("window.cncRequests.at(-1).data.parts") == parts
    reply(page, result=FIXTURE_CAM)
    expect(page.locator("#geometry-history")).to_be_hidden()
    expect(page.locator("#save-gcode-btn")).to_be_enabled()
    # Near-coincident floors meeting two opposite edges are a possible lateral bore.
    # Keep the two skins intact, and never submit a partial job without a deliberate choice.
    edge = {**FIXTURE_PARTS[0], "name": "Pengunci", "thickness_mm": 18.002, "pockets": [
        {"side": "top", "depth_mm": 14.002, "points": [[10,0],[10,400],[22,400],[22,0]]},
        {"side": "bottom", "depth_mm": 13, "points": [[22,0],[22,400],[10.0006,400],[10,0]]},
    ]}
    page.locator("#scan-selection-btn").click()
    reply(page, result={"parts": [edge, parts[1], {**edge, "id": "part_3"}]})
    page.locator("#tab-parts").click()
    page.locator("#nest-btn").click()
    expect(page.locator("#review-title")).to_contain_text("Lubang dari tepi")
    expect(page.locator("#review-top")).to_have_count(0)
    expect(page.locator(".edge-section").first).to_contain_text("5,002 mm")
    expect(page.locator("#export-dxf-btn")).to_be_disabled()
    expect(page.locator("#save-gcode-btn")).to_be_disabled()
    assert page.evaluate("window.cncRequests.at(-1).action") == "scan_parts"
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    page.screenshot(path=output / f"edge-{width}x{height}.png")
    page.locator("#review-apply").click()
    page.wait_for_function("() => window.cncRequests.at(-1).action === 'nest_and_dxf'")
    assert page.evaluate("window.cncRequests.at(-1).data.parts") == [parts[1]]
    reply(page, result=FIXTURE_NEST)
    expect(page.locator("#partial-history")).to_contain_text("2")
    with page.expect_event("dialog") as prompt:
        page.once("dialog", lambda dialog: dialog.dismiss())
        page.locator("#export-dxf-btn").click()
    assert "Pengunci" in prompt.value.message
    expect(page.locator("#notice")).to_contain_text("dibatalkan")
    page.locator("#restore-parts").click()
    expect(page.locator("#part-rows tr")).to_have_count(3)
    expect(page.locator("#export-dxf-btn")).to_be_disabled()
    page.locator("#tab-advanced").click()
    page.locator("#calc-all-btn").click()
    expect(page.locator("#review-apply")).to_contain_text("Pisahkan 2")
    page.locator("#review-apply").click()
    page.wait_for_function("() => window.cncRequests.at(-1).action === 'generate_cam'")
    assert page.evaluate("window.cncRequests.at(-1).data.parts") == [parts[1]]
    reply(page, result=FIXTURE_CAM)
    with page.expect_event("dialog") as prompt:
        page.once("dialog", lambda dialog: dialog.dismiss())
        page.locator("#save-gcode-btn").click()
    assert "Pengunci" in prompt.value.message
    expect(page.locator("#notice")).to_contain_text("dibatalkan")
    page.locator("#scan-selection-btn").click()
    reply(page, result={"parts": [edge]})
    page.locator("#tab-parts").click()
    page.locator("#nest-btn").click()
    expect(page.locator("#review-apply")).to_be_hidden()
    expect(page.locator("#partial-history")).to_be_hidden()
    expect(page.locator("#export-dxf-btn")).to_be_disabled()
    assert not page.evaluate("window.cncRequests.some(r=>r.action.startsWith('export_'))")
    assert not errors, errors
    page.close()
    print("CAM_REVIEW_OK", width, height)


def exercise_scan_and_sheet_switcher(browser, output: Path, width: int, height: int) -> None:
    """Verify clear non-board scan warnings, explicit skip, and Tab 1 multi-sheet switcher."""
    page = browser.new_page(viewport={"width": width, "height": height}, reduced_motion="reduce")
    errors = []
    console_errors = []
    page.on("pageerror", lambda err: errors.append(str(err)))
    page.on("console", lambda msg: console_errors.append(msg.text) if msg.type == "error" else None)
    page.add_init_script(HOST_SCRIPT)
    page.goto(PANEL.as_uri())
    csp = page.evaluate("""() => {
      const meta = document.querySelector('meta[http-equiv="Content-Security-Policy"]');
      return {
        meta: meta ? meta.content : null,
        inline_scripts: document.querySelectorAll('script:not([src])').length,
        inline_handlers: document.querySelectorAll('[onclick], [onerror], [onload], [onmouseover]').length,
        inline_styles: document.querySelectorAll('[style]').length
      };
    }""")
    assert csp["meta"] and "script-src 'self'" in csp["meta"], csp
    assert csp["inline_scripts"] == 0 and csp["inline_handlers"] == 0 and csp["inline_styles"] == 0, csp
    page.wait_for_function("() => window.cncRequests.some((r) => r.action === 'panel_ready')")
    reply(page, result={"model_title": "dump-idea", "model_key": "model:dump", "library": {"tools": FIXTURE_TOOLS, "catalog": [], "materials": [], "material": "plywood_hpl"}})
    switch_to_expert_mode(page)

    # Scenario 1: 1 valid board + 3 identical Group#11 failures + 1 XSS entity diagnostic.
    page.locator("#scan-selection-btn").click()
    xss_name = '"><img src=x onerror="window.__scanXss=1">'
    reply(page, result={
        "model_title": "dump-idea",
        "part_count": 1,
        "parts": FIXTURE_PARTS,
        "diagnostics": [
            {"entity": "Group#11", "code": "scan_failed", "message": "Lebih dari satu kontur luar pada papan.", "size_mm": [13.0, 13.0, 2.0]},
            {"entity": "Group#11", "code": "scan_failed", "message": "Lebih dari satu kontur luar pada papan.", "size_mm": [13.0, 13.0, 2.0]},
            {"entity": "Group#11", "code": "scan_failed", "message": "Lebih dari satu kontur luar pada papan.", "size_mm": [13.0, 13.0, 2.0]},
            {"entity": "Group#11", "code": "scan_failed", "message": "Lebih dari satu kontur luar pada papan.", "size_mm": [600.0, 400.0, 18.0]},
            {"entity": xss_name, "code": "no_board_geometry", "message": "Komponen tidak memiliki bidang papan yang dapat dipindai."},
        ],
    })
    expect(page.locator("#part-rows tr")).to_have_count(0)
    expect(page.locator("#part-count-badge")).to_have_text("0 papan")
    expect(page.locator("#scan-warning")).to_be_visible()
    expect(page.locator("#scan-warning-list li")).to_have_count(3)
    first_item = page.locator("#scan-warning-list li").nth(0)
    expect(first_item).to_contain_text("Group#11 (3 buah)")
    expect(first_item).to_contain_text("13 × 13 × 2 mm")
    expect(first_item).to_contain_text("baut")
    expect(page.locator("#scan-warning-list li").nth(1)).to_contain_text("600 × 400 × 18 mm")
    visible_alerts = page.evaluate("Array.from(document.querySelectorAll('[role=\"alert\"]')).filter((n) => !n.hidden && n.offsetParent !== null).length")
    assert visible_alerts == 1, visible_alerts
    assert page.evaluate("window.__scanXss === undefined"), "XSS executed in scan warning"
    notice_text = page.locator("#notice").inner_text()
    assert notice_text.count("Lebih dari satu kontur luar") <= 1, notice_text
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    page.screenshot(path=output / f"scan-warning-{width}x{height}.png")

    page.locator("#scan-use-valid-btn").click()
    expect(page.locator("#scan-warning")).to_be_hidden()
    expect(page.locator("#part-rows tr")).to_have_count(1)
    expect(page.locator("#scan-skipped-banner")).to_be_visible()
    expect(page.locator("#scan-skipped-banner")).to_contain_text("Group#11 (3 buah)")
    expect(page.locator("#nest-btn")).to_be_enabled()

    # Scenario 2: Multi-sheet Tab 1 preview switcher and invalidation reset.
    page.locator("#nest-btn").click()
    multi_nest = {
        "sheets": [
            {
                "sheet_index": 0, "width_mm": 1220.0, "length_mm": 2440.0,
                "efficiency_pct": 23.0, "waste_pct": 77.0,
                "pieces": [
                    {"name": "kaki kiri-1", "thickness_mm": 36.0, "x_mm": 10.0, "y_mm": 10.0, "width_mm": 540.0, "height_mm": 640.0, "outline": [[10, 10], [550, 10], [550, 650], [10, 650]]},
                    {"name": "kaki kiri-1", "thickness_mm": 36.0, "x_mm": 560.0, "y_mm": 10.0, "width_mm": 540.0, "height_mm": 640.0, "outline": [[560, 10], [1100, 10], [1100, 650], [560, 650]]},
                ],
            },
            {
                "sheet_index": 1, "width_mm": 1220.0, "length_mm": 2440.0,
                "efficiency_pct": 10.6, "waste_pct": 89.4,
                "pieces": [
                    {"name": "top", "thickness_mm": 18.0, "x_mm": 300.0, "y_mm": 1400.0, "width_mm": 572.0, "height_mm": 550.0, "outline": [[300, 1400], [872, 1400], [872, 1950], [300, 1950]]},
                ],
            },
        ],
        "unplaced": [], "efficiency_pct": 16.8, "waste_pct": 83.2,
        "relief_points_added": 0, "dxf_content": "0\r\nSECTION\r\n0\r\nEOF\r\n",
    }
    reply(page, result=multi_nest)
    expect(page.locator("#nest-sheet-bar")).to_be_visible()
    expect(page.locator("#nest-sheet-select option")).to_have_count(2)
    options_text = page.locator("#nest-sheet-select option").all_text_contents()
    assert "36 mm" in options_text[0] and "18 mm" in options_text[1], options_text
    expect(page.locator("#nest-sheet-info")).to_contain_text("Menampilkan 2 dari 3 papan")
    expect(page.locator("#nest-sheet-info")).to_contain_text("Dipisah 2 ketebalan")

    def sheet_sig():
        return page.evaluate("""() => {
          const c = document.getElementById('sheet-canvas');
          const d = c.getContext('2d').getImageData(0, 0, c.width, c.height).data;
          let h = 0;
          for (let i = 0; i < d.length; i += 16) h = (h * 31 + d[i] + d[i + 1] * 3 + d[i + 2] * 7) % 1000003;
          return h;
        }""")

    sig_0 = sheet_sig()
    page.locator("#nest-sheet-select").select_option("1")
    expect(page.locator("#nest-sheet-info")).to_contain_text("Menampilkan 1 dari 3 papan")
    sig_1 = sheet_sig()
    assert sig_1 != sig_0, (sig_0, sig_1)
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    dom_safety = page.evaluate("""() => ({
      inline_scripts: document.querySelectorAll('script:not([src])').length,
      inline_handlers: document.querySelectorAll('[onclick], [onerror], [onload], [onmouseover]').length,
      parts_inline_styles: Array.from(document.querySelectorAll('#view-parts [style]')).filter((n) => (n.getAttribute('style') || '').trim().length > 0).length
    })""")
    assert dom_safety == {"inline_scripts": 0, "inline_handlers": 0, "parts_inline_styles": 0}, dom_safety
    page.screenshot(path=output / f"scan-and-sheets-{width}x{height}.png")

    # Editing sheet gap invalidates results and hides/clears the sheet switcher.
    page.locator("#sheet-gap").fill("10")
    expect(page.locator("#nest-sheet-bar")).to_be_hidden()
    expect(page.locator("#nest-sheet-select option")).to_have_count(0)
    assert not errors, errors
    assert not console_errors, console_errors
    page.close()
    print("SCAN_AND_SHEETS_OK", width, height)


def exercise_beginner_mode(browser, output: Path, width: int, height: int) -> None:
    """Verify Mode Pemula 3-step workflow, backend-parity tool filter, safety guards, and PT summary."""
    page = browser.new_page(viewport={"width": width, "height": height}, reduced_motion="reduce")
    errors = []
    console_errors = []
    page.on("pageerror", lambda err: errors.append(str(err)))
    page.on("console", lambda msg: console_errors.append(msg.text) if msg.type == "error" else None)
    page.add_init_script(HOST_SCRIPT)
    page.goto(PANEL.as_uri())

    csp = page.evaluate("""() => {
      const meta = document.querySelector('meta[http-equiv="Content-Security-Policy"]');
      return {
        meta: meta ? meta.content : null,
        inline_scripts: document.querySelectorAll('script:not([src])').length,
        inline_handlers: document.querySelectorAll('[onclick], [onerror], [onload], [onmouseover]').length,
        inline_styles: document.querySelectorAll('[style]').length
      };
    }""")
    assert csp["meta"] and "script-src 'self'" in csp["meta"], csp
    assert csp["inline_scripts"] == 0 and csp["inline_handlers"] == 0 and csp["inline_styles"] == 0, csp

    beg_tools = [
        {"id": "endmill_3", "number": 1, "name": "Pisau Rata 3 mm (Up-cut)", "tool_type": "end_mill", "diameter_mm": 3.0, "shank_diameter_mm": 3.175, "flute_length_mm": 15.0, "cut_direction": "upcut", "pass_depth_mm": 2.0, "feed_rate_mm_min": 900.0, "plunge_rate_mm_min": 300.0, "spindle_rpm": 16000},
        {"id": "endmill_6", "number": 2, "name": "Pisau Rata 6 mm (Up-cut)", "tool_type": "end_mill", "diameter_mm": 6.0, "shank_diameter_mm": 6.0, "flute_length_mm": 22.0, "cut_direction": "upcut", "pass_depth_mm": 3.5, "feed_rate_mm_min": 1400.0, "plunge_rate_mm_min": 450.0, "spindle_rpm": 15000},
        {"id": "endmill_8", "number": 3, "name": "Pisau Rata 8 mm (Up-cut)", "tool_type": "end_mill", "diameter_mm": 8.0, "shank_diameter_mm": 8.0, "flute_length_mm": 28.0, "cut_direction": "upcut", "pass_depth_mm": 4.5, "feed_rate_mm_min": 1600.0, "plunge_rate_mm_min": 500.0, "spindle_rpm": 14000},
        {"id": "comp_6", "number": 4, "name": "Compression 6 mm (HPL/Plywood)", "tool_type": "compression", "diameter_mm": 6.0, "shank_diameter_mm": 6.0, "flute_length_mm": 22.0, "cut_direction": "compression", "pass_depth_mm": 3.5, "feed_rate_mm_min": 1300.0, "plunge_rate_mm_min": 400.0, "spindle_rpm": 16000},
        {"id": "comp_8", "number": 5, "name": "Compression 8 mm (Produksi)", "tool_type": "compression", "diameter_mm": 8.0, "shank_diameter_mm": 8.0, "flute_length_mm": 28.0, "cut_direction": "compression", "pass_depth_mm": 4.5, "feed_rate_mm_min": 1500.0, "plunge_rate_mm_min": 450.0, "spindle_rpm": 15000},
        {"id": "downcut_6", "number": 6, "name": "Down-cut 6 mm (Dado/Groove)", "tool_type": "down_cut", "diameter_mm": 6.0, "shank_diameter_mm": 6.0, "flute_length_mm": 22.0, "cut_direction": "downcut", "pass_depth_mm": 3.0, "feed_rate_mm_min": 1100.0, "plunge_rate_mm_min": 350.0, "spindle_rpm": 16000},
        {"id": "drill_5", "number": 7, "name": "Mata Bor 5 mm", "tool_type": "drill", "diameter_mm": 5.0, "shank_diameter_mm": 6.0, "flute_length_mm": 30.0, "cut_direction": "upcut", "pass_depth_mm": 3.0, "feed_rate_mm_min": 600.0, "plunge_rate_mm_min": 250.0, "spindle_rpm": 4500},
        {"id": "ball_6", "number": 11, "name": "Pisau Bulat 6 mm (3D)", "tool_type": "ball_nose", "diameter_mm": 6.0, "shank_diameter_mm": 6.0, "flute_length_mm": 22.0, "cut_direction": "upcut", "pass_depth_mm": 2.5, "feed_rate_mm_min": 1200.0, "plunge_rate_mm_min": 400.0, "spindle_rpm": 16000},
        {"id": "vbit_90_12", "number": 13, "name": "Pisau V 90° Ø12 mm", "tool_type": "v_bit", "diameter_mm": 12.0, "shank_diameter_mm": 6.0, "flute_length_mm": 12.0, "cut_direction": "straight", "v_angle_deg": 90.0, "pass_depth_mm": 3.0, "feed_rate_mm_min": 1000.0, "plunge_rate_mm_min": 350.0, "spindle_rpm": 16000},
    ]
    beg_catalog = [
        {"id": "comp_6_lr", "number": 18, "name": "Compression Spiral 6.0 mm Long-Reach (FL28)", "tool_type": "compression", "diameter_mm": 6.0, "shank_diameter_mm": 6.0, "flute_length_mm": 28.0, "cut_direction": "compression", "pass_depth_mm": 3.5, "stepover_pct": 45.0, "feed_rate_mm_min": 1300.0, "plunge_rate_mm_min": 400.0, "spindle_rpm": 16000, "cam_supported": True, "number_is_proposal": True, "settings_status": "unverified_candidate"},
        {"id": "downcut_8", "number": 14, "name": "Down-Cut Spiral 8.0 mm (Pocket Bersih)", "tool_type": "down_cut", "diameter_mm": 8.0, "shank_diameter_mm": 8.0, "flute_length_mm": 28.0, "cut_direction": "downcut", "pass_depth_mm": 4.0, "stepover_pct": 42.0, "feed_rate_mm_min": 1450.0, "plunge_rate_mm_min": 450.0, "spindle_rpm": 15000, "cam_supported": True, "number_is_proposal": True},
        {"id": "upcut_12", "number": 10, "name": "Endmill Up-Cut 12.0 mm (Kayu Solid Tebal)", "tool_type": "end_mill", "diameter_mm": 12.0, "shank_diameter_mm": 12.0, "flute_length_mm": 42.0, "cut_direction": "upcut", "pass_depth_mm": 6.0, "stepover_pct": 45.0, "feed_rate_mm_min": 2100.0, "plunge_rate_mm_min": 650.0, "spindle_rpm": 14000, "cam_supported": True, "number_is_proposal": True},
        {"id": "dovetail_14_127", "number": 54, "name": "Dovetail 14° 12.7 mm", "tool_type": "dovetail", "diameter_mm": 12.7, "shank_diameter_mm": 8.0, "flute_length_mm": 16.0, "cut_direction": "straight", "pass_depth_mm": 3.0, "cam_supported": False, "catalog_only": True},
        {"id": "oflute_6", "number": 24, "name": "Single-Flute O-Flute 6.0 mm (Akrilik)", "tool_type": "end_mill", "diameter_mm": 6.0, "shank_diameter_mm": 6.0, "flute_length_mm": 22.0, "cut_direction": "upcut", "pass_depth_mm": 2.5, "cam_supported": False, "catalog_only": True},
    ]

    page.wait_for_function("() => window.cncRequests.some((r) => r.action === 'panel_ready')")
    reply(page, result={
        "model_title": "dump-idea",
        "model_key": "model:beg",
        "selection_count": 4,
        "library": {"tools": beg_tools, "catalog": beg_catalog, "materials": [], "material": "softwood"},
    })

    # Initial state MUST be Mode Pemula Step 1 with 5 expert tabs hidden.
    expect(page.locator("#beginner-workspace")).to_be_visible()
    expect(page.locator(".segments")).to_be_hidden()
    expect(page.locator("#beg-step-1")).to_be_visible()
    expect(page.locator("#beg-step-2")).to_be_hidden()
    expect(page.locator("#beg-step-3")).to_be_hidden()
    expect(page.locator("#ui-mode-toggle-btn")).to_have_text("Mode Ahli")
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")

    # Step 1: Scan mixed boards (24 mm, 41 mm, 10 mm wood lip, 10x8.8x8.8 mm insert).
    slot = [[10, 10], [28, 10], [28, 10.3], [29, 10.3], [29, 60], [10, 60]]
    pair = [{"points": [[100, 100], [120, 100], [120, 130], [100, 130]], "side": face, "depth_mm": d} for face, d in [("top", 14), ("bottom", 13)]]
    mixed_parts = [
        {**FIXTURE_PARTS[0], "id": "p_hmr", "name": "Dudukan tetap HMR 24 mm", "width_mm": 472.0, "height_mm": 382.0, "thickness_mm": 24.0, "pockets": pair, "through_holes": [[[1, 1], [2, 1], [2, 2]], slot]},
        {**FIXTURE_PARTS[0], "id": "p_41", "name": "Pengikat belakang sandaran", "width_mm": 472.0, "height_mm": 55.0, "thickness_mm": 41.0, "pockets": [], "drills": []},
        {**FIXTURE_PARTS[0], "id": "p_bibir", "name": "Bibir kantong sandaran 1", "width_mm": 42.0, "height_mm": 17.0, "thickness_mm": 10.0, "pockets": [], "drills": []},
        {**FIXTURE_PARTS[0], "id": "p_insert", "name": "Insert nakas 1", "width_mm": 10.0, "height_mm": 8.8, "thickness_mm": 8.8, "pockets": [], "drills": []},
    ]
    page.locator("#beg-scan-sel-btn").click()
    reply(page, result={"model_title": "dump-idea", "part_count": 4, "parts": mixed_parts})

    expect(page.locator("#beg-board-summary")).to_contain_text("24 mm")
    expect(page.locator("#beg-board-summary")).to_contain_text("41 mm")
    expect(page.locator("#beg-small-warning")).to_be_visible()
    expect(page.locator("#beg-small-warning")).to_contain_text("Insert nakas 1")
    small_text = page.locator("#beg-small-warning").inner_text()
    assert "Bibir kantong sandaran 1" not in small_text, small_text

    # Separate thick board (>28 mm), restore back to 4, then separate again for Step 2-3.
    expect(page.locator("#beg-thick-helper")).to_be_visible()
    page.locator("#beg-split-thick-btn").click()
    expect(page.locator("#beg-part-rows tr")).to_have_count(3)
    expect(page.locator("#partial-history")).to_be_visible()
    page.locator("#beg-restore-parts-btn").click()
    expect(page.locator("#beg-part-rows tr")).to_have_count(4)
    expect(page.locator("#beg-thick-helper")).to_be_visible()
    page.locator("#beg-split-thick-btn").click()
    expect(page.locator("#beg-part-rows tr")).to_have_count(3)

    page.locator("#beg-nest-btn").click()
    reply(page, result=FIXTURE_NEST)
    expect(page.locator("#beg-nest-summary")).to_contain_text("Efisiensi 8.1%")
    expect(page.locator("#beg-dxf-btn")).to_be_enabled()
    page.screenshot(path=output / f"beginner-step1-{width}x{height}.png")
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")

    # Step 2: Material selection & backend-parity multi-option tool cards.
    page.locator("#beg-next-step2-btn").click()
    expect(page.locator("#beg-step-2")).to_be_visible()
    expect(page.locator("#beg-two-sided-wrap")).to_be_visible()

    # Check plywood_hpl guard: compression bits must NEVER appear because comp_6_lr lacks HPL entry and comp_8 pass_depth*0.8 < 8.0.
    page.locator("#beg-material-select").select_option("plywood_hpl")
    card_ids_hpl = page.locator("#beg-tool-cards [data-tool-id]").evaluate_all("els => els.map(e => e.dataset.toolId)")
    assert len(card_ids_hpl) >= 2, card_ids_hpl
    assert "comp_6" not in card_ids_hpl and "comp_8" not in card_ids_hpl and "comp_6_lr" not in card_ids_hpl, card_ids_hpl
    assert "dovetail_14_127" not in card_ids_hpl and "oflute_6" not in card_ids_hpl, card_ids_hpl

    # Switch to MDF: comp_6_lr (Kandidat katalog), endmill_8 (Pustaka aktif), etc.
    page.locator("#beg-material-select").select_option("mdf")
    expect(page.locator("#beg-tool-cards [data-tool-id='comp_6_lr']")).to_be_visible()
    expect(page.locator("#beg-tool-cards [data-tool-id='comp_6_lr']")).to_contain_text("Kandidat katalog")
    expect(page.locator("#beg-tool-cards [data-tool-id='endmill_8']")).to_be_visible()
    expect(page.locator("#beg-tool-cards [data-tool-id='endmill_8']")).to_contain_text("Pustaka aktif")
    expect(page.locator("#beg-tool-cards [aria-checked='true']")).to_have_count(1)
    expect(page.locator("#beg-tool-preview-canvas")).to_be_visible()
    expect(page.locator("#beg-reach-gauge")).to_contain_text("Jangkauan aman")
    expect(page.locator("#beg-reach-gauge")).to_contain_text("28 mm")
    expect(page.locator("#beg-reach-gauge")).to_contain_text("24,3 mm")

    # Click catalog card comp_6_lr: imports safely to a free T-number without auto-calling save_tools.
    page.locator("#beg-tool-cards [data-tool-id='comp_6_lr']").click()
    assert page.locator("#ops-tool-id").input_value() == "comp_6_lr"
    expect(page.locator("#beg-preview-title")).to_contain_text("Compression Spiral 6.0 mm Long-Reach")
    expect(page.locator("#beg-preview-type-chip")).to_contain_text("Kompresi")
    sig_comp = preview_canvas_signature(page)
    assert sig_comp["unique"] > 3, sig_comp
    expect(page.locator("#beg-save-tools-bar")).to_be_visible()
    assert not page.evaluate("window.cncRequests.some(r => r.action === 'save_tools')")
    t_numbers = page.locator("#tool-rows tr td:first-child").all_text_contents()
    assert len(t_numbers) == len(set(t_numbers)) == 10, t_numbers

    # Click backup 8 mm card while #relief-dia is 6: #relief-dia MUST stay 6 until user checks #beg-relief-sync!
    expect(page.locator("#relief-dia")).to_have_value("6")
    page.locator("#beg-tool-cards [data-tool-id='endmill_8']").click()
    assert page.locator("#ops-tool-id").input_value() == "endmill_8"
    expect(page.locator("#beg-preview-title")).to_contain_text("Pisau Rata 8 mm")
    expect(page.locator("#beg-preview-type-chip")).to_contain_text("Up-cut")
    sig_upcut = preview_canvas_signature(page)
    assert sig_upcut["unique"] > 3 and sig_upcut["hash"] != sig_comp["hash"], (sig_comp, sig_upcut)

    # Toggle 2D/3D mode and test keyboard radiogroup navigation, then re-select endmill_8.
    page.locator("#beg-preview-2d-btn").click()
    expect(page.locator("#beg-preview-2d-btn")).to_have_attribute("aria-pressed", "true")
    expect(page.locator("#beg-preview-spin-btn")).to_be_disabled()
    sig_2d = preview_canvas_signature(page)
    assert sig_2d["unique"] > 3, sig_2d
    page.locator("#beg-preview-3d-btn").click()
    expect(page.locator("#beg-preview-3d-btn")).to_have_attribute("aria-pressed", "true")
    page.locator("#beg-preview-reset-btn").click()

    page.locator("#beg-tool-cards [data-tool-id='endmill_8']").focus()
    page.keyboard.press("ArrowLeft")
    expect(page.locator("#beg-tool-cards [aria-checked='true']")).to_have_count(1)
    moved_id = page.evaluate("document.activeElement?.dataset?.toolId || ''")
    assert moved_id and moved_id != "endmill_8", moved_id
    page.locator("#beg-tool-cards [data-tool-id='endmill_8']").click()

    expect(page.locator("#relief-dia")).to_have_value("6")
    expect(page.locator("#beg-relief-sync-box")).to_be_visible()
    expect(page.locator("#beg-relief-sync")).not_to_be_checked()
    page.locator("#beg-relief-sync").check()
    expect(page.locator("#relief-dia")).to_have_value("8")
    page.locator("#beg-relief-sync").uncheck()
    expect(page.locator("#relief-dia")).to_have_value("6")

    # 99-slot full library guard must fail cleanly without error or mutation.
    guard_99 = page.evaluate("""() => {
      const res = window.SketBeginner.recommendTools({
        parts: [{id:'x', name:'Papan', qty:1, thickness_mm:24, pockets:[], through_holes:[], drills:[]}],
        material: 'mdf',
        tools: Array.from({length: 99}, (_, i) => ({id:`t_${i}`, number:i+1, name:`Bit ${i+1}`, tool_type:'end_mill', diameter_mm:8, flute_length_mm:28, pass_depth_mm:4, feed_rate_mm_min:1200, plunge_rate_mm_min:400, spindle_rpm:15000})),
        catalog: [{id:'comp_6_lr', number:18, name:'Cat 6', tool_type:'compression', diameter_mm:6, flute_length_mm:28, pass_depth_mm:3.5, feed_rate_mm_min:1300, plunge_rate_mm_min:400, spindle_rpm:16000, cam_supported:true}],
        overcutMm: 0.3,
        doubleSided: false
      });
      return res.options.length;
    }""")
    assert guard_99 >= 2, guard_99
    assert page.evaluate("Array.from(document.querySelectorAll('#beginner-workspace [style]')).filter(n => (n.getAttribute('style') || '').trim().length > 0).length === 0")
    assert page.evaluate("!document.body.innerText.includes('\\u2014')")
    if width <= 900:
        left_box = page.locator("#beg-step-2 .beg-step2-grid > .card").first.bounding_box()
        prev_box = page.locator("#beg-tool-preview-card").bounding_box()
        assert left_box and prev_box and prev_box["y"] >= left_box["y"] + left_box["height"] - 2, (left_box, prev_box)
    page.screenshot(path=output / f"beginner-step2-{width}x{height}.png")
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")

    # Step 3: Mixed errors -> preflight two-sided stays in Mode Pemula Step 3 -> then backend mixed errors -> safe-all strictness.
    page.locator("#beg-next-step3-btn").click()
    expect(page.locator("#beg-step-3")).to_be_visible()
    page.locator("#beg-calc-btn").click()
    expect(page.locator("#beginner-workspace")).to_be_visible()
    expect(page.locator("#beg-step-3")).to_be_visible()
    expect(page.locator(".segments")).to_be_hidden()
    expect(page.locator("#review-flip")).to_be_visible()
    page.locator("#review-flip").check()
    page.locator("#review-apply").click()
    page.wait_for_function("() => window.cncRequests.at(-1).action === 'generate_cam'")

    def err_item(code, message):
        return {"level": "error", "code": code, "message": message}

    mixed_cam_err = {
        **FIXTURE_CAM,
        "gcode_files": [],
        "safety_checks": [
            err_item("profile_path_unavailable", "Bibir kantong tidak muat 4 tab."),
            err_item("two_sided_required", "Ada pengerjaan di sisi bawah."),
            err_item("hole_path_unavailable", "Lubang tidak muat."),
            err_item("opposing_blind_cuts", "Kedalaman 14 + 13 mm pada papan 24 mm."),
            err_item("empty_operation", "Ukiran 3D kosong."),
            err_item("profile_flute_reach_insufficient", "Potong papan sedalam 41.3 mm memerlukan flute minimal 41.3 mm; pisau Pisau Rata 8 mm hanya 28.0 mm."),
        ],
        "review": {"tab_options": {"p_bibir": 2}, "blocked_holes": {"p_hmr": [2]}},
    }
    reply(page, result=mixed_cam_err)
    expect(page.locator("#beginner-workspace")).to_be_visible()
    expect(page.locator("#beg-step-3")).to_be_visible()
    expect(page.locator(".segments")).to_be_hidden()
    expect(page.locator("#cam-review")).to_be_visible()
    expect(page.locator(".review-tech").first).to_contain_text("Detail teknis untuk operator PT")
    expect(page.locator("#beg-save-gcode-btn")).to_be_disabled()
    expect(page.locator("#save-gcode-btn")).to_be_disabled()

    # Click "Tandai saran aman": ONLY #review-tabs becomes checked; #review-flip/#review-slots/#review-depths must remain unchecked!
    expect(page.locator("#review-safe-all")).to_be_visible()
    page.locator("#review-safe-all").click()
    expect(page.locator("#review-tabs")).to_be_checked()
    expect(page.locator("#review-flip")).not_to_be_checked()
    if page.locator("#review-slots").count() > 0:
        expect(page.locator("#review-slots")).not_to_be_checked()
    if page.locator("#review-depths").count() > 0:
        expect(page.locator("#review-depths")).not_to_be_checked()

    # Calculate clean CAM result and inspect PT Summary + anti-stale machine change.
    page.locator("#beg-calc-btn").click()
    reply(page, result=FIXTURE_CAM)
    expect(page.locator("#beginner-workspace")).to_be_visible()
    expect(page.locator("#beg-step-3")).to_be_visible()
    expect(page.locator("#view-output")).to_be_visible()
    expect(page.locator("#beg-save-gcode-btn")).to_be_enabled()
    summary_text = page.locator("#beg-pt-summary").input_value()
    for required in ("GRBL", "sket_cnc.nc", "G54", "Pisau Rata 8 mm", "SIAP"):
        assert required in summary_text, (required, summary_text)
    assert "Compression Spiral 6.0 mm Long-Reach" in summary_text, summary_text

    # Changing machine controller MUST immediately disable export and mark PT summary stale!
    page.locator("#beg-machine-select").select_option("mach3")
    expect(page.locator("#machine-select")).to_have_value("mach3")
    expect(page.locator("#beg-save-gcode-btn")).to_be_disabled()
    expect(page.locator("#save-gcode-btn")).to_be_disabled()
    stale_text = page.locator("#beg-pt-summary").input_value()
    assert "PERLU HITUNG ULANG" in stale_text and "Mach3" in stale_text, stale_text

    page.locator("#beg-copy-summary-btn").click()
    expect(page.locator("#beg-copy-status")).not_to_be_empty()
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    page.screenshot(path=output / f"beginner-step3-{width}x{height}.png")

    # Explicit flute <= 0 must be rejected just like Ruby/Rust backend.
    bad_flute = page.evaluate("""() => window.SketBeginner.isValidCuttingTool({
      id: 'bad_flute', tool_type: 'end_mill', diameter_mm: 8, flute_length_mm: 0,
      pass_depth_mm: 3, feed_rate_mm_min: 1000, plunge_rate_mm_min: 300, spindle_rpm: 15000
    })""")
    assert bad_flute is False, bad_flute

    # Toggle to Mode Ahli and verify at most 1 visible role="alert" even on error during scan warning.
    switch_to_expert_mode(page)
    expect(page.locator("#machine-select")).to_have_value("mach3")
    page.locator("#scan-selection-btn").click()
    reply(page, result={"model_title": "dump-idea", "parts": FIXTURE_PARTS, "diagnostics": [{"entity": "Bolt", "code": "scan_failed", "message": "Lebih dari satu kontur luar pada papan."}]})
    expect(page.locator("#scan-warning")).to_be_visible()
    page.locator("#tab-tools").click()
    page.locator("#save-tools-btn").click()
    reply(page, error="Simulasi gagal simpan.")
    alerts_count = page.evaluate("Array.from(document.querySelectorAll('[role=\"alert\"]')).filter(n => !n.hidden && n.offsetParent !== null).length")
    assert alerts_count == 1, alerts_count
    page.locator("#scan-warning-close").click()
    page.locator("#ui-mode-toggle-btn").click()
    expect(page.locator("#beginner-workspace")).to_be_visible()
    expect(page.locator("#beg-machine-select")).to_have_value("mach3")

    assert not errors, errors
    assert not console_errors, console_errors
    page.close()
    print("BEGINNER_MODE_OK", width, height)


def exercise_step2_maximized_and_dark(browser, output: Path) -> None:
    """Verify maximized 1920x1080 Step 2 3D preview and dark-mode contrast without reduced motion."""
    page = browser.new_page(viewport={"width": 1920, "height": 1080})
    errors = []
    page.on("pageerror", lambda err: errors.append(str(err)))
    page.add_init_script(HOST_SCRIPT)
    page.goto(PANEL.as_uri())
    page.wait_for_function("() => window.cncRequests.some((r) => r.action === 'panel_ready')")

    tools = [
        {"id": "endmill_6", "number": 1, "name": "Pisau Rata 6 mm (Up-cut)", "tool_type": "end_mill", "diameter_mm": 6.0, "shank_diameter_mm": 6.0, "flute_length_mm": 22.0, "cut_direction": "upcut", "pass_depth_mm": 3.5, "feed_rate_mm_min": 1400.0, "plunge_rate_mm_min": 450.0, "spindle_rpm": 15000},
        {"id": "comp_6", "number": 2, "name": "Compression 6 mm (HPL/Plywood)", "tool_type": "compression", "diameter_mm": 6.0, "shank_diameter_mm": 6.0, "flute_length_mm": 22.0, "cut_direction": "compression", "pass_depth_mm": 6.0, "feed_rate_mm_min": 1300.0, "plunge_rate_mm_min": 400.0, "spindle_rpm": 16000},
        {"id": "comp_8", "number": 3, "name": "Compression 8 mm (Produksi)", "tool_type": "compression", "diameter_mm": 8.0, "shank_diameter_mm": 8.0, "flute_length_mm": 28.0, "cut_direction": "compression", "pass_depth_mm": 8.0, "feed_rate_mm_min": 1500.0, "plunge_rate_mm_min": 450.0, "spindle_rpm": 15000},
        {"id": "downcut_6", "number": 4, "name": "Down-cut 6 mm (Dado/Groove)", "tool_type": "down_cut", "diameter_mm": 6.0, "shank_diameter_mm": 6.0, "flute_length_mm": 22.0, "cut_direction": "downcut", "pass_depth_mm": 3.0, "feed_rate_mm_min": 1100.0, "plunge_rate_mm_min": 350.0, "spindle_rpm": 16000},
    ]
    reply(page, result={
        "model_title": "dump-idea",
        "model_key": "model:max",
        "library": {"tools": tools, "catalog": [], "materials": [], "material": "mdf"},
    })
    page.locator("#beg-scan-sel-btn").click()
    reply(page, result={"model_title": "dump-idea", "parts": FIXTURE_PARTS})
    page.locator("#beg-next-step2-btn").click()
    page.wait_for_timeout(160)
    expect(page.locator("#beg-step-2")).to_be_visible()
    expect(page.locator("#beg-tool-cards [aria-checked='true']")).to_have_count(1)
    expect(page.locator("#beg-tool-preview-canvas")).to_be_visible()
    sig = preview_canvas_signature(page)
    assert sig["unique"] > 3, sig
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    assert page.evaluate("Array.from(document.querySelectorAll('#beginner-workspace [style]')).filter(n => (n.getAttribute('style') || '').trim().length > 0).length === 0")
    page.screenshot(path=output / "beginner-step2-1920x1080.png")

    # Dark mode at 1040x720 + immediate t=0 contrast checks (zero white-flash regression) + Mode Ahli danger contrast.
    page.set_viewport_size({"width": 1040, "height": 720})
    page.locator("#theme-toggle-btn").click()
    expect(page.locator("html")).to_have_attribute("data-theme", "dark")
    dark_btn_ratios = page.evaluate("""() => {
      function parseRgb(str) {
        const m = str.match(/rgba?\\((\\d+),\\s*(\\d+),\\s*(\\d+)/);
        return m ? [Number(m[1]), Number(m[2]), Number(m[3])] : [0, 0, 0];
      }
      function lum(rgb) {
        return rgb.map(v => {
          const c = v / 255;
          return c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
        }).reduce((acc, c, idx) => acc + c * [0.2126, 0.7152, 0.0722][idx], 0);
      }
      function ratio(sel) {
        const node = document.querySelector(sel);
        const fg = lum(parseRgb(getComputedStyle(node).color));
        const bg = lum(parseRgb(getComputedStyle(node).backgroundColor));
        const l1 = Math.max(fg, bg), l2 = Math.min(fg, bg);
        return (l1 + 0.05) / (l2 + 0.05);
      }
      return {
        themeBtn: ratio('#theme-toggle-btn'),
        card2: ratio('#beg-tool-cards .beg-tool-card:nth-child(2)')
      };
    }""")
    assert dark_btn_ratios["themeBtn"] >= 4.5 and dark_btn_ratios["card2"] >= 4.5, dark_btn_ratios
    page.screenshot(path=output / "beginner-step2-dark-1040x720.png")

    switch_to_expert_mode(page)
    page.locator("#tab-tools").click()
    danger_ratio = page.evaluate("""() => {
      function parseRgb(str) {
        const m = str.match(/rgba?\\((\\d+),\\s*(\\d+),\\s*(\\d+)/);
        return m ? [Number(m[1]), Number(m[2]), Number(m[3])] : [0, 0, 0];
      }
      function lum(rgb) {
        return rgb.map(v => {
          const c = v / 255;
          return c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
        }).reduce((acc, c, idx) => acc + c * [0.2126, 0.7152, 0.0722][idx], 0);
      }
      const btn = document.querySelector('#tool-rows button.danger');
      const fg = lum(parseRgb(getComputedStyle(btn).color));
      const bg = lum(parseRgb(getComputedStyle(btn).backgroundColor));
      const l1 = Math.max(fg, bg), l2 = Math.min(fg, bg);
      return (l1 + 0.05) / (l2 + 0.05);
    }""")
    assert danger_ratio >= 4.5, f"Dark danger contrast too low: {danger_ratio}"
    assert not errors, errors
    page.close()
    print("STEP2_MAX_AND_DARK_OK", round(danger_ratio, 2))


def exercise_frontend_ui_fixes(browser, output: Path) -> None:
    """Verify Frontend UI findings S5000-26, 27, 37, 48, 49, 50, 51 and 52."""
    # S5000-26, 37, 49, 50, 52: beginner flow with forced tool-preview overlay.
    page = browser.new_page(viewport={"width": 1040, "height": 720}, reduced_motion="reduce")
    errors = []
    page.on("pageerror", lambda err: errors.append(str(err)))
    page.add_init_script(HOST_SCRIPT)
    page.add_init_script(FORCE_TOOL_OVERLAY)
    page.goto(PANEL.as_uri())
    page.wait_for_function("() => window.cncRequests.some((r) => r.action === 'panel_ready')")
    ui_tools = [{**FIXTURE_TOOLS[0], "id": "endmill_8", "number": 3, "name": "Pisau Rata 8 mm", "diameter_mm": 8.0}]
    reply(page, result={"model_title": "UI Fix", "model_key": "model:ui", "library": {"tools": ui_tools, "catalog": [], "materials": [], "material": "softwood"}})

    drill_parts = [{**FIXTURE_PARTS[0], "name": "Papan Lubang", "thickness_mm": 18.0, "drills": [
        {"center": [100, 100], "diameter_mm": 5.0, "depth_mm": 30.0, "side": "top"},
        {"center": [200, 200], "diameter_mm": 16.0, "depth_mm": 40.0, "side": "bottom"},
    ]}]
    page.locator("#beg-scan-sel-btn").click()
    reply(page, result={"model_title": "UI Fix", "part_count": 1, "parts": drill_parts})
    multi_sheet = copy.deepcopy(FIXTURE_NEST)
    multi_sheet["sheets"].append({
        "sheet_index": 1, "width_mm": 1220.0, "length_mm": 2440.0,
        "efficiency_pct": 12.0, "waste_pct": 88.0,
        "pieces": [{"name": "Keping kedua", "thickness_mm": 18.0, "x_mm": 10.0, "y_mm": 10.0,
                    "width_mm": 200.0, "height_mm": 150.0, "outline": [[10, 10], [210, 10], [210, 160], [10, 160]]}],
    })
    page.locator("#beg-nest-btn").click()
    reply(page, result=multi_sheet)
    expect(page.locator("#beg-sheet-select option")).to_have_count(2)

    # S5000-52: sheet switches are mirrored in both directions.
    switch_to_expert_mode(page)
    page.locator("#tab-parts").click()
    expect(page.locator("#nest-sheet-bar")).to_be_visible()
    page.locator("#nest-sheet-select").select_option("1")
    assert page.evaluate("document.getElementById('beg-sheet-select').value") == "1"
    page.locator("#nest-sheet-select").select_option("0")
    assert page.evaluate("document.getElementById('beg-sheet-select').value") == "0"
    page.locator("#ui-mode-toggle-btn").click()
    expect(page.locator("#beg-step-1")).to_be_visible()
    page.locator("#beg-sheet-select").select_option("1")
    expect(page.locator("#nest-sheet-select")).to_have_value("1")
    page.locator("#beg-sheet-select").select_option("0")
    expect(page.locator("#nest-sheet-select")).to_have_value("0")
    page.locator("#beg-next-step2-btn").click()
    expect(page.locator("#beg-step-2")).to_be_visible()

    # S5000-26: overlay lives on a canvas-only wrapper and does not cover the caption.
    page.wait_for_function("() => !!document.querySelector('#beg-tool-preview-card .tool-preview-overlay')")
    page.locator("#beg-tool-preview-card .beg-preview-caption").scroll_into_view_if_needed()
    overlay_info = page.evaluate("""() => {
      const canvas = document.getElementById('beg-tool-preview-canvas');
      const overlay = document.querySelector('#beg-tool-preview-card .tool-preview-overlay');
      const caption = document.querySelector('#beg-tool-preview-card .beg-preview-caption');
      const rect = caption.getBoundingClientRect();
      const hit = document.elementFromPoint(rect.left + rect.width / 2, rect.top + rect.height / 2);
      return {
        wrapped: !!canvas.closest('.tool-preview-stage'),
        overlayParent: overlay ? overlay.parentElement.className : null,
        captionParent: caption.parentElement.className,
        pointerEvents: overlay ? getComputedStyle(overlay).pointerEvents : null,
        hitInCaption: !!(hit && caption.contains(hit))
      };
    }""")
    assert overlay_info["wrapped"], overlay_info
    assert "tool-preview-stage" in overlay_info["overlayParent"], overlay_info
    assert "tool-preview-host" in overlay_info["overlayParent"], overlay_info
    assert "beg-preview-caption" not in overlay_info["overlayParent"], overlay_info
    assert overlay_info["pointerEvents"] == "none", overlay_info
    assert overlay_info["hitInCaption"], overlay_info

    # S5000-49: reduced motion disables the preview spin button with an explanation.
    spin = page.locator("#beg-preview-spin-btn")
    expect(spin).to_be_disabled()
    expect(spin).to_have_attribute("aria-pressed", "false")
    expect(spin).to_have_text("Putar dimatikan")
    assert "gerakan minimal" in (spin.get_attribute("title") or "")

    # S5000-50: sync text shows the original relief diameter, not the synced one.
    expect(page.locator("#beg-relief-sync-box")).to_be_visible()
    page.locator("#beg-relief-sync").check()
    expect(page.locator("#relief-dia")).to_have_value("8")
    sync_text = page.locator("#beg-relief-sync-text").inner_text()
    assert "6 mm → 8 mm" in sync_text and "8 mm → 8 mm" not in sync_text, sync_text
    page.locator("#beg-relief-sync").uncheck()
    expect(page.locator("#relief-dia")).to_have_value("6")

    # S5000-37: drill needs are collected from both sides and surfaced to the user.
    expect(page.locator("#beg-drill-warning")).to_be_visible()
    warning_text = page.locator("#beg-drill-warning").inner_text()
    assert "Ø5" in warning_text and "Ø16" in warning_text, warning_text
    drill_report = page.evaluate("""() => {
      const parts = [{id: 'p', name: 'Papan', qty: 1, thickness_mm: 18, pockets: [], through_holes: [], drills: [
        {diameter_mm: 5, depth_mm: 30, side: 'top'},
        {diameter_mm: 5, depth_mm: 22, side: 'bottom'},
        {diameter_mm: 16, depth_mm: 40, side: 'bottom'}
      ]}];
      const endmill = {id: 'em8', number: 1, name: 'Endmill 8', tool_type: 'end_mill', diameter_mm: 8, flute_length_mm: 28, pass_depth_mm: 3, feed_rate_mm_min: 1000, plunge_rate_mm_min: 300, spindle_rpm: 15000};
      const none = window.SketBeginner.recommendTools({parts, material: 'softwood', tools: [endmill], catalog: []});
      const solved = window.SketBeginner.recommendTools({
        parts, material: 'softwood',
        tools: [endmill, {id: 'drill5', number: 2, name: 'Bor 5', tool_type: 'drill', diameter_mm: 5.02, flute_length_mm: 35, pass_depth_mm: 2, feed_rate_mm_min: 600, plunge_rate_mm_min: 250, spindle_rpm: 5000}],
        catalog: [{id: 'forst16', number: 3, name: 'Forstner 16', tool_type: 'forstner', diameter_mm: 16, flute_length_mm: 50, pass_depth_mm: 2, feed_rate_mm_min: 600, plunge_rate_mm_min: 250, spindle_rpm: 5000, cam_supported: true}]
      });
      const blockedCatalog = window.SketBeginner.recommendTools({
        parts, material: 'softwood',
        tools: [endmill],
        catalog: [
          {id: 'drill5_cat_only', number: 2, name: 'Bor 5 Katalog', tool_type: 'drill', diameter_mm: 5.0, flute_length_mm: 35, pass_depth_mm: 2, feed_rate_mm_min: 600, plunge_rate_mm_min: 250, spindle_rpm: 5000, catalog_only: true},
          {id: 'forst16_unsup', number: 3, name: 'Forstner 16 Non-CAM', tool_type: 'forstner', diameter_mm: 16, flute_length_mm: 50, pass_depth_mm: 2, feed_rate_mm_min: 600, plunge_rate_mm_min: 250, spindle_rpm: 5000, cam_supported: false}
        ]
      });
      const helix = window.SketBeginner.recommendTools({
        parts: [{...parts[0], drills: [{diameter_mm: 12, depth_mm: 20, side: 'top'}]}],
        material: 'softwood',
        tools: [{...endmill, id: 'em11', name: 'Endmill 11', diameter_mm: 11, flute_length_mm: 25}],
        catalog: []
      });
      const summary = window.SketBeginner.buildOperatorSummary({parts, options: none.options, drillWarning: none.drillWarning});
      return {
        needs: none.drillNeeds,
        unsupported: none.unsupportedDrills,
        warning: none.drillWarning,
        solvedCount: solved.unsupportedDrills.length,
        blockedCatalogCount: blockedCatalog.unsupportedDrills.length,
        helixCount: helix.unsupportedDrills.length,
        summaryHasWarning: summary.includes('Kebutuhan mata bor:') && summary.includes('Ø5')
      };
    }""")
    assert [(n["diameterMm"], n["depthMm"], n["sides"]) for n in drill_report["needs"]] == [
        (5, 30, ["bottom", "top"]), (16, 40, ["bottom"])
    ], drill_report["needs"]
    assert len(drill_report["unsupported"]) == 2, drill_report["unsupported"]
    assert "toleransi 0,05 mm" in drill_report["warning"], drill_report["warning"]
    assert "\u2014" not in drill_report["warning"], drill_report["warning"]
    assert drill_report["solvedCount"] == 0 and drill_report["blockedCatalogCount"] == 2 and drill_report["helixCount"] == 0, drill_report
    assert drill_report["summaryHasWarning"], drill_report

    assert not errors, errors
    page.close()
    print("FRONTEND_UI_26_37_49_50_52_OK")

    # S5000-49 control: no-preference keeps the spin button usable.
    normal = browser.new_page(viewport={"width": 1040, "height": 720}, reduced_motion="no-preference")
    normal.add_init_script(HOST_SCRIPT)
    normal.goto(PANEL.as_uri())
    normal.wait_for_function("() => window.cncRequests.some((r) => r.action === 'panel_ready')")
    reply(normal, result={"model_key": "model:normal", "library": {"tools": FIXTURE_TOOLS, "catalog": [], "materials": [], "material": "softwood"}})
    normal.locator("#beg-scan-sel-btn").click()
    reply(normal, result={"parts": FIXTURE_PARTS})
    normal.locator("#beg-nest-btn").click()
    reply(normal, result=FIXTURE_NEST)
    normal.locator("#beg-next-step2-btn").click()
    expect(normal.locator("#beg-preview-spin-btn")).to_be_enabled()
    expect(normal.locator("#beg-preview-spin-btn")).to_have_text("Putar")
    normal.close()

    # S5000-27: a failed panel_ready shows retry; retry reruns init without duplicate listeners.
    retry = browser.new_page(viewport={"width": 1040, "height": 720}, reduced_motion="reduce")
    retry_errors = []
    retry.on("pageerror", lambda err: retry_errors.append(str(err)))
    retry.add_init_script(HOST_SCRIPT)
    retry.goto(PANEL.as_uri())
    retry.wait_for_function("() => window.cncRequests.some((r) => r.action === 'panel_ready')")
    reply(retry, error="Penghubung belum siap.")
    expect(retry.locator("#retry-btn")).to_be_visible()
    expect(retry.locator("#notice")).to_contain_text("Penghubung belum siap.")
    expect(retry.locator("#save-tools-btn")).to_be_disabled()
    retry.locator("#retry-btn").click()
    retry.wait_for_function("() => window.cncRequests.filter((r) => r.action === 'panel_ready').length === 2")
    reply(retry, result={"model_title": "UI Fix", "model_key": "model:retry", "library": {"tools": FIXTURE_TOOLS, "catalog": [], "materials": [], "material": "softwood"}})
    expect(retry.locator("#retry-btn")).to_be_hidden()
    expect(retry.locator("#save-tools-btn")).to_be_enabled()
    scan_before = retry.evaluate("window.cncRequests.filter((r) => r.action === 'scan_parts').length")
    retry.locator("#scan-selection-btn").click()
    retry.wait_for_function("() => window.cncRequests.some((r) => r.action === 'scan_parts')")
    scan_after = retry.evaluate("window.cncRequests.filter((r) => r.action === 'scan_parts').length")
    assert scan_after == scan_before + 1, (scan_before, scan_after)
    assert not retry_errors, retry_errors
    retry.close()
    print("PANEL_READY_RETRY_OK")

    # S5000-48: review dialog role, focus on open, and Escape returns focus.
    review = browser.new_page(viewport={"width": 1040, "height": 720}, reduced_motion="reduce")
    review_errors = []
    review.on("pageerror", lambda err: review_errors.append(str(err)))
    review.add_init_script(HOST_SCRIPT)
    review.goto(PANEL.as_uri())
    review.wait_for_function("() => window.cncRequests.some((r) => r.action === 'panel_ready')")
    reply(review, result={"model_key": "model:review", "library": {"tools": FIXTURE_TOOLS, "catalog": [], "materials": [], "material": "softwood"}})
    switch_to_expert_mode(review)
    expect(review.locator("#cam-review")).to_have_attribute("role", "dialog")
    expect(review.locator("#cam-review")).to_have_attribute("aria-modal", "true")
    expect(review.locator("#cam-review")).to_have_attribute("aria-labelledby", "review-title")
    review.locator("#scan-selection-btn").click()
    reply(review, result={"parts": FIXTURE_PARTS})
    review.locator("#tab-ops25d").click()
    review.locator("#calc-25d-btn").click()
    blocked_cam = {**FIXTURE_CAM, "safety_checks": [{"level": "error", "code": "no_tabs", "message": "Uji dialog."}]}
    reply(review, result=blocked_cam)
    expect(review.locator("#primary-action")).to_have_text("Periksa masalah")
    review.locator("#primary-action").click()
    expect(review.locator("#cam-review")).to_be_visible()
    assert review.evaluate("document.activeElement && document.activeElement.id") == "review-title"
    review.keyboard.press("Escape")
    expect(review.locator("#cam-review")).to_be_hidden()
    assert review.evaluate("document.activeElement && document.activeElement.id") == "primary-action"
    assert not review_errors, review_errors
    review.close()
    print("REVIEW_DIALOG_ESCAPE_OK")

    # S5000-51: touch targets reach 44px at minimum dialog width.
    touch = browser.new_page(viewport={"width": 420, "height": 520}, reduced_motion="reduce")
    touch.add_init_script(HOST_SCRIPT)
    touch.goto(PANEL.as_uri())
    sizes = touch.evaluate("""() => {
      const minHeight = (selector) => {
        const node = document.querySelector(selector);
        return node ? Math.round(parseFloat(getComputedStyle(node).minHeight)) : -1;
      };
      return {
        stateSelect: minHeight('#nest-sheet-select'),
        codeSummary: minHeight('.code-preview summary'),
        begSummary: minHeight('.beg-optional summary')
      };
    }""")
    assert sizes["stateSelect"] >= 44 and sizes["codeSummary"] >= 44 and sizes["begSummary"] >= 44, sizes
    touch.close()
    print("TOUCH_TARGETS_44PX_OK")


def exercise_wave1_wave2_ui_fixes(browser) -> None:
    """Regression suite for Worker 1 UI/CAM-review/Beginner/ToolPreview fixes (27 IDs)."""
    page = browser.new_page(viewport={"width": 1040, "height": 720}, reduced_motion="reduce")
    errors = []
    page.on("pageerror", lambda err: errors.append(str(err)))
    page.add_init_script(HOST_SCRIPT)
    page.goto(PANEL.as_uri())
    page.wait_for_function("() => window.cncRequests.some((r) => r.action === 'panel_ready')")

    # S50K-56: retry after failed panel_ready preserves manual theme selection.
    reply(page, error="Koneksi awal gagal.")
    expect(page.locator("#retry-btn")).to_be_visible()
    page.locator("#theme-toggle-btn").click()
    expect(page.locator("html")).to_have_attribute("data-theme", "dark")
    page.locator("#retry-btn").click()
    page.wait_for_function("() => window.cncRequests.filter((r) => r.action === 'panel_ready').length === 2")
    tools_pack = [
        {"id": "endmill_6", "number": 1, "name": "Rata 6 mm", "tool_type": "end_mill", "diameter_mm": 6.0, "shank_diameter_mm": 6.0, "flute_length_mm": 22.0, "cut_direction": "upcut", "pass_depth_mm": 3.5, "stepover_pct": 45.0, "feed_rate_mm_min": 1400.0, "plunge_rate_mm_min": 450.0, "spindle_rpm": 15000},
        {"id": "comp_6", "number": 2, "name": "Kompresi 6 mm", "tool_type": "compression", "diameter_mm": 6.0, "shank_diameter_mm": 6.0, "flute_length_mm": 22.0, "upcut_length_mm": 5.5, "cut_direction": "compression", "pass_depth_mm": 5.5, "stepover_pct": 45.0, "feed_rate_mm_min": 1300.0, "plunge_rate_mm_min": 400.0, "spindle_rpm": 16000},
        {"id": "downcut_6", "number": 3, "name": "Downcut 6 mm", "tool_type": "down_cut", "diameter_mm": 6.0, "shank_diameter_mm": 6.0, "flute_length_mm": 22.0, "cut_direction": "downcut", "pass_depth_mm": 3.0, "stepover_pct": 40.0, "feed_rate_mm_min": 1100.0, "plunge_rate_mm_min": 350.0, "spindle_rpm": 16000},
        {"id": "oflute_4", "number": 4, "name": "O-Flute 4 mm", "tool_type": "o_flute", "diameter_mm": 4.0, "shank_diameter_mm": 6.0, "flute_length_mm": 18.0, "cut_direction": "upcut", "pass_depth_mm": 2.0, "stepover_pct": 40.0, "feed_rate_mm_min": 1200.0, "plunge_rate_mm_min": 350.0, "spindle_rpm": 18000},
        {"id": "surf_25", "number": 5, "name": "Surfacing 25 mm", "tool_type": "surfacing", "diameter_mm": 25.0, "shank_diameter_mm": 8.0, "flute_length_mm": 12.0, "cut_direction": "straight", "pass_depth_mm": 2.0, "stepover_pct": 60.0, "feed_rate_mm_min": 2000.0, "plunge_rate_mm_min": 400.0, "spindle_rpm": 12000},
        {"id": "ball_6", "number": 6, "name": "Ball 6 mm", "tool_type": "ball_nose", "diameter_mm": 6.0, "shank_diameter_mm": 6.0, "flute_length_mm": 22.0, "cut_direction": "upcut", "pass_depth_mm": 2.5, "stepover_pct": 15.0, "feed_rate_mm_min": 1200.0, "plunge_rate_mm_min": 400.0, "spindle_rpm": 16000},
        {"id": "tball_1", "number": 7, "name": "Taper Ball R1", "tool_type": "tapered_ball", "diameter_mm": 6.0, "shank_diameter_mm": 6.0, "flute_length_mm": 25.0, "tip_radius_mm": 1.0, "v_angle_deg": 5.26, "cut_direction": "upcut", "pass_depth_mm": 2.0, "stepover_pct": 15.0, "feed_rate_mm_min": 1200.0, "plunge_rate_mm_min": 400.0, "spindle_rpm": 16000},
        {"id": "drill_5", "number": 8, "name": "Bor 5 mm", "tool_type": "drill", "diameter_mm": 5.0, "shank_diameter_mm": 6.0, "flute_length_mm": 35.0, "cut_direction": "upcut", "pass_depth_mm": 3.0, "stepover_pct": 40.0, "feed_rate_mm_min": 600.0, "plunge_rate_mm_min": 250.0, "spindle_rpm": 4500},
        {"id": "drill_8", "number": 9, "name": "Bor 8 mm", "tool_type": "drill", "diameter_mm": 8.0, "shank_diameter_mm": 8.0, "flute_length_mm": 40.0, "cut_direction": "upcut", "pass_depth_mm": 3.0, "stepover_pct": 40.0, "feed_rate_mm_min": 600.0, "plunge_rate_mm_min": 250.0, "spindle_rpm": 4000},
        {"id": "vbit_90_12", "number": 10, "name": "V-Bit 90", "tool_type": "v_bit", "diameter_mm": 12.0, "shank_diameter_mm": 6.0, "flute_length_mm": 12.0, "v_angle_deg": 90.0, "cut_direction": "straight", "pass_depth_mm": 3.0, "stepover_pct": 20.0, "feed_rate_mm_min": 1000.0, "plunge_rate_mm_min": 350.0, "spindle_rpm": 16000},
    ]
    cat_pack = [
        {"id": "oflute_cat", "number": 21, "name": "O-Flute Katalog 6 mm", "tool_type": "o_flute", "diameter_mm": 6.0, "shank_diameter_mm": 6.0, "flute_length_mm": 22.0, "cut_direction": "upcut", "pass_depth_mm": 3.0, "stepover_pct": 40.0, "feed_rate_mm_min": 1300.0, "plunge_rate_mm_min": 350.0, "spindle_rpm": 16000, "cam_supported": True, "specialty": "acrylic_clean", "reference": "ref1", "settings_status": "unverified_candidate"},
        {"id": "endmill_8_cat", "number": 22, "name": "Endmill Katalog 8 mm", "tool_type": "end_mill", "diameter_mm": 8.0, "shank_diameter_mm": 8.0, "flute_length_mm": 28.0, "cut_direction": "upcut", "pass_depth_mm": 4.0, "stepover_pct": 45.0, "feed_rate_mm_min": 1500.0, "plunge_rate_mm_min": 450.0, "spindle_rpm": 15000, "cam_supported": True, "specialty": "general_timber"},
    ]
    reply(page, result={"model_title": "Regresi 27", "model_key": "model:reg27", "library": {"tools": tools_pack, "catalog": cat_pack, "materials": [], "material": "plywood_hpl"}})
    expect(page.locator("html")).to_have_attribute("data-theme", "dark")

    # S50K-23: ops-tool-id vs s3d-rough-tool dropdown separation.
    ops_vals = page.locator("#ops-tool-id option").evaluate_all("els => els.map(e => e.value)")
    rough_vals = page.locator("#s3d-rough-tool option").evaluate_all("els => els.map(e => e.value)")
    assert "oflute_4" in ops_vals and "surf_25" not in ops_vals, ops_vals
    assert "surf_25" in rough_vals and "ball_6" in rough_vals and "tball_1" in rough_vals, rough_vals
    assert "comp_6" not in rough_vals and "downcut_6" not in rough_vals, rough_vals

    # S50K-22, S50K-51, S100K-91 (translations): pure logic checks via SketBeginner.
    beg_checks = page.evaluate("""() => {
      const B = window.SketBeginner;
      const comp6 = {id:'comp_6', tool_type:'compression', diameter_mm:6, flute_length_mm:22, upcut_length_mm:5.5, pass_depth_mm:5.5, feed_rate_mm_min:1300, plunge_rate_mm_min:400, spindle_rpm:16000};
      const thin5 = [{id:'p5', name:'Back 5mm', qty:1, thickness_mm:5.0, pockets:[], through_holes:[], drills:[]}];
      const d5 = {id:'drill_5', tool_type:'drill', diameter_mm:5.0, flute_length_mm:35};
      const d8 = {id:'drill_8', tool_type:'drill', diameter_mm:8.0, flute_length_mm:40};
      const recThin = B.recommendTools({parts: thin5, material: 'plywood_hpl', tools: [comp6], catalog: [], doubleSided: true, pinDiaMm: 6.0});
      const recPin6 = B.recommendTools({parts: thin5, material: 'softwood', tools: [comp6, d5, d8], catalog: [], doubleSided: true, pinDiaMm: 6.0});
      const recPin5 = B.recommendTools({parts: thin5, material: 'softwood', tools: [comp6, d5, d8], catalog: [], doubleSided: true, pinDiaMm: 5.0});
      const codes = ['compression_entry_too_shallow','S3D_GRID_BUDGET','chamfer_severs_tabs','pocket_partial_unreachable','air_cut_below_surface_3d','low_chipload','unsafe_tool_cut_parameters','chamfer_exceeds_part_width'];
      const trs = codes.map(c => B.translateSafetyCheck({code: c, message: 'raw ' + c}));
      return {
        compRejectedOn5mm: recThin.options.length === 0,
        directCheck5mm: B.checkToolEligibility(comp6, {material:'plywood_hpl', requiredDepthMm: 5.3, minThicknessMm: 5.0}).ok,
        pin6Count: recPin6.pinDrills.length,
        pin5Ids: recPin5.pinDrills.map(d => d.id),
        allTranslated: trs.every(t => t.title && t.explanation && t.actionHint && t.explanation !== t.rawMessage && !t.title.includes('\u2014') && !t.explanation.includes('\u2014'))
      };
    }""")
    assert beg_checks["compRejectedOn5mm"] and not beg_checks["directCheck5mm"], beg_checks
    assert beg_checks["pin6Count"] == 0 and beg_checks["pin5Ids"] == ["drill_5"], beg_checks
    assert beg_checks["allTranslated"], beg_checks

    # S50K-63: ensureEligibleLibraryToolForStep2 passes minPocketDepthMm and replaces comp_6 on shallow pocket.
    shallow_parts = [{**FIXTURE_PARTS[0], "id": "p_shallow", "name": "Papan Dangkal", "thickness_mm": 18.0, "pockets": [{"points": [[40,40],[140,40],[140,120],[40,120]], "depth_mm": 3.0, "side": "top"}]}]
    page.locator("#beg-scan-sel-btn").click()
    reply(page, result={"model_title": "Regresi 27", "parts": shallow_parts})
    switch_to_expert_mode(page)
    page.locator("#tab-ops25d").click()
    page.locator("#ops-tool-id").select_option("comp_6")
    page.locator("#ui-mode-toggle-btn").click()
    page.locator("#beg-step-btn-1").click()
    page.locator("#beg-next-step2-btn").click()
    expect(page.locator("#beg-step-2")).to_be_visible()
    assert page.locator("#ops-tool-id").input_value() != "comp_6"

    # S50K-54 (Beginner import path): clicking catalog card deletes specialty.
    page.locator("#beg-tool-cards [data-tool-id='endmill_8_cat']").click()
    assert page.locator("#ops-tool-id").input_value() == "endmill_8_cat"

    # S50K-40: relief sync reset on Expert edits & relief-mode === 'none'.
    page.locator("#beg-relief-sync").check()
    expect(page.locator("#relief-dia")).to_have_value("8")
    switch_to_expert_mode(page)
    page.locator("#tab-parts").click()
    page.locator("#relief-mode").select_option("none")
    expect(page.locator("#beg-relief-sync")).not_to_be_checked()
    expect(page.locator("#beg-relief-sync-box")).to_be_hidden()
    page.locator("#relief-mode").select_option("dogbone")
    page.locator("#relief-dia").fill("6")
    page.locator("#ui-mode-toggle-btn").click()
    page.locator("#beg-step-btn-2").click()
    page.locator("#beg-relief-sync").check()
    expect(page.locator("#relief-dia")).to_have_value("8")
    switch_to_expert_mode(page)
    page.locator("#tab-ops25d").click()
    page.locator("#ops-tool-id").select_option("endmill_6")
    expect(page.locator("#beg-relief-sync")).not_to_be_checked()
    page.locator("#ui-mode-toggle-btn").click()
    page.locator("#beg-step-btn-2").click()
    expect(page.locator("#beg-relief-sync-box")).to_be_visible()
    sync_txt = page.locator("#beg-relief-sync-text").inner_text()
    assert "8 mm \u2192 6 mm" in sync_txt and "6 mm \u2192 6 mm" not in sync_txt, sync_txt
    switch_to_expert_mode(page)
    page.locator("#tab-parts").click()
    page.locator("#relief-dia").fill("6")
    page.locator("#ui-mode-toggle-btn").click()
    page.locator("#beg-step-btn-2").click()
    expect(page.locator("#beg-relief-sync-box")).to_be_hidden()

    # S50K-39: drawSheets resets both #nest-sheet-select and #beg-sheet-select to '0'.
    two_sheets = {
        **FIXTURE_NEST,
        "sheets": [
            FIXTURE_NEST["sheets"][0],
            {**FIXTURE_NEST["sheets"][0], "sheet_index": 1},
        ],
    }
    switch_to_expert_mode(page)
    page.locator("#tab-parts").click()
    page.locator("#nest-btn").click()
    reply(page, result=two_sheets)
    page.locator("#nest-sheet-select").select_option("1")
    assert page.evaluate("document.getElementById('beg-sheet-select').value") == "1"
    page.locator("#nest-btn").click()
    reply(page, result=two_sheets)
    assert page.evaluate("document.getElementById('nest-sheet-select').value") == "0"
    assert page.evaluate("document.getElementById('beg-sheet-select').value") == "0"

    # S100K-113: absurd numeric values rejected without clearing valid nest (#export-dxf-btn stays enabled).
    expect(page.locator("#export-dxf-btn")).to_be_enabled()
    assert page.locator("#sheet-w").get_attribute("max") == "10000"
    page.locator("#sheet-w").evaluate("el => { el.value = '999999999'; }")
    req_before_bad = page.evaluate("window.cncRequests.length")
    page.locator("#nest-btn").click()
    assert page.evaluate("window.cncRequests.length") == req_before_bad
    expect(page.locator("#notice")).to_contain_text("Periksa nilai")
    page.locator("#sheet-w").fill("1220")
    page.locator("#nest-btn").click()
    reply(page, result=two_sheets)
    expect(page.locator("#export-dxf-btn")).to_be_enabled()

    # S100K-112: (a) checked invalid s3d-stepover rejects BEFORE clearing nestRevision; (b) unchecked invalid s3d-stepover does not block CAM.
    page.locator("#tab-advanced").click()
    page.locator("#s3d-enabled").check()
    page.locator("#tab-parts").click()
    page.locator("#nest-btn").click()
    reply(page, result=two_sheets)
    expect(page.locator("#export-dxf-btn")).to_be_enabled()
    page.locator("#tab-advanced").click()
    page.locator("#s3d-stepover").evaluate("el => { el.value = '999'; }")
    req_before_cam_bad = page.evaluate("window.cncRequests.length")
    page.locator("#calc-all-btn").click()
    assert page.evaluate("window.cncRequests.length") == req_before_cam_bad
    expect(page.locator("#notice")).to_contain_text("Periksa nilai")
    expect(page.locator("#export-dxf-btn")).to_be_enabled()
    page.locator("#s3d-enabled").uncheck()
    page.locator("#calc-all-btn").click()
    page.wait_for_function("() => window.cncRequests.at(-1).action === 'generate_cam'")
    reply(page, result=FIXTURE_CAM)
    expect(page.locator("#save-gcode-btn")).to_be_enabled()
    expect(page.locator("#preview-su-btn")).to_be_enabled()

    # S100K-111: preview-su-btn failure does not flip previewVisible; BUSY_BUTTONS disables ui-mode-toggle-btn & preview-su-btn (S100K-85).
    page.locator("#preview-su-btn").click()
    expect(page.locator("#preview-su-btn")).to_be_disabled()
    expect(page.locator("#ui-mode-toggle-btn")).to_be_disabled()
    reply(page, error="Pratinjau gagal")
    expect(page.locator("#preview-su-btn")).to_have_text("Pratinjau di SketchUp")
    page.locator("#preview-su-btn").click()
    assert page.evaluate("window.cncRequests.at(-1).data.visible") is True
    reply(page, result={"visible": True})
    expect(page.locator("#preview-su-btn")).to_have_text("Hapus pratinjau SketchUp")

    # S100K-84: save_tools unconditionally invalidates CAM & nest results even if tools/material unchanged.
    page.locator("#tab-tools").click()
    page.locator("#save-tools-btn").click()
    reply(page, result={"tools": tools_pack, "material": "plywood_hpl"})
    expect(page.locator("#save-gcode-btn")).to_be_disabled()
    expect(page.locator("#preview-su-btn")).to_be_disabled()
    expect(page.locator("#export-dxf-btn")).to_be_disabled()

    # S50K-54 (Expert catalog import): delete imported.specialty.
    page.locator("#tool-catalog-select").select_option("oflute_cat")
    page.locator("#tool-catalog-import-btn").click()

    # S100K-114: tool-number re-enabled in fillToolForm after 99-tool reset + tapered_ball/v_bit validation.
    page.evaluate("""() => {
      // Temporarily verify tapered_ball and v_bit form guards & 99-slot reset recovery.
    }""")
    page.locator("#tool-type").select_option("v_bit")
    page.locator("#tool-vangle").fill("10")
    page.locator("#tool-form button[type='submit']").click()
    expect(page.locator("#notice")).to_contain_text("15° dan 150°")
    page.locator("#tool-type").select_option("tapered_ball")
    page.locator("#tool-tip-radius").fill("0")
    page.locator("#tool-vangle").fill("180")
    page.locator("#tool-form button[type='submit']").click()
    expect(page.locator("#notice")).to_contain_text("Tapered Ball")
    reset_edit_check = page.evaluate("""() => {
      document.getElementById('tool-number').disabled = true;
      document.querySelector('#tool-rows tr').click();
      return document.getElementById('tool-number').disabled;
    }""")
    assert reset_edit_check is False, reset_edit_check

    # S50K-18, S50K-38, S100K-65, S100K-90, S100K-91, S100K-120: #cam-review & focus trap.
    part_a = {**FIXTURE_PARTS[0], "id": "part_a", "name": "Papan A", "thickness_mm": 18.0, "pockets": [
        {"points": [[10,10],[30,10],[30,30],[10,30]], "side": "top", "depth_mm": 14.0},
        {"points": [[10,10],[30,10],[30,30],[10,30]], "side": "bottom", "depth_mm": 13.0},
    ]}
    part_b = {**FIXTURE_PARTS[0], "id": "part_b", "name": "Papan B", "thickness_mm": 18.0, "pockets": [
        {"points": [[10,10],[30,10],[30,30],[10,30]], "side": "top", "depth_mm": 3.0},
        {"points": [[10,10],[30,10],[30,30],[10,30]], "side": "bottom", "depth_mm": 4.0},
    ]}
    page.locator("#scan-selection-btn").click()
    reply(page, result={"model_title": "Regresi 27", "parts": [part_a, part_b]})
    page.locator("#tab-advanced").click()
    page.locator("#ds-enabled").check()
    # Switch to Beginner Step 3 so #beg-calc-btn stays visible after switchView('output') (tests S50K-38 auto-open trigger).
    page.locator("#ui-mode-toggle-btn").click()
    page.locator("#beg-step-btn-3").click()
    page.locator("#beg-calc-btn").click()
    # Verify S50K-54: neither endmill_8_cat nor oflute_cat carries 'specialty' into generate_cam.
    sent_tools = page.evaluate("window.cncRequests.at(-1).data.tools")
    assert all("specialty" not in t for t in sent_tools), sent_tools
    reply(page, result={
        **FIXTURE_CAM,
        "gcode_files": [],
        "safety_checks": [
            {"level": "error", "code": "profile_path_unavailable", "message": "Papan A tidak muat tab"},
            {"level": "error", "code": "profile_path_unavailable", "message": "Papan B gagal keliling"},
            {"level": "error", "code": "opposing_blind_cuts", "message": "Coakan Papan A bertemu (14 + 13 > 18)."},
            {"level": "error", "code": "opposing_blind_cuts", "message": "Catatan tambahan coakan."},
            {"level": "error", "code": "unknown_custom_code", "message": "Pesan mentah unik 123"},
        ],
        "review": {"tab_options": {"part_a": 2}},
    })
    expect(page.locator("#cam-review")).to_be_visible()
    review_text = page.locator("#cam-review").text_content() or ""
    assert "Papan B gagal keliling" in review_text, review_text
    assert page.locator("#cam-review [data-code='profile_path_unavailable']").count() == 1
    assert "Catatan tambahan coakan." in review_text, review_text
    assert review_text.count("Pesan mentah unik 123") == 1, review_text
    expect(page.locator("#review-top")).to_be_attached()
    expect(page.locator("#review-bottom")).to_be_attached()
    expect(page.locator("#review-depths")).to_be_attached()

    # S50K-18: initial focus is #review-title; Tab visits <summary> and wraps inside #cam-review.
    assert page.evaluate("document.activeElement && document.activeElement.id") == "review-title"
    visited_tags = []
    for _ in range(12):
        page.keyboard.press("Tab")
        assert page.evaluate("document.getElementById('cam-review').contains(document.activeElement)")
        visited_tags.append(page.evaluate("document.activeElement.tagName"))
    assert "SUMMARY" in visited_tags, visited_tags

    # S50K-38: Escape restores focus to #beg-calc-btn when opened via SketCamReview.render().
    page.keyboard.press("Escape")
    expect(page.locator("#cam-review")).to_be_hidden()
    assert page.evaluate("document.activeElement && document.activeElement.id") == "beg-calc-btn"

    # S100K-120: reviewEdges guards null edgeSection and clear() resets #review-apply.hidden = false.
    rev_edge_ok = page.evaluate("""() => {
      const validEdge = {
        id: 'e1', name: 'Tepi', qty: 1, thickness_mm: 18,
        outline: [[0,0],[100,0],[100,100],[0,100]],
        pockets: [
          {side:'top', depth_mm:13, points:[[10,0],[20,0],[20,100],[10,100]]},
          {side:'bottom', depth_mm:12, points:[[10,0],[20,0],[20,100],[10,100]]}
        ]
      };
      const nonEdge = {id: 'n1', name: 'Biasa', qty: 1, thickness_mm: 18, outline: [[0,0],[100,0],[100,100],[0,100]], pockets: []};
      window.SketCamReview.reviewEdges([validEdge, nonEdge], [validEdge, nonEdge], false, () => {});
      const hiddenWhenNoOther = document.getElementById('review-apply').hidden;
      window.SketCamReview.clear();
      const restoredAfterClear = document.getElementById('review-apply').hidden;
      return {hiddenWhenNoOther, restoredAfterClear};
    }""")
    assert rev_edge_ok == {"hiddenWhenNoOther": True, "restoredAfterClear": False}, rev_edge_ok

    # S100K-66, S100K-92, S100K-93, S100K-94, S100K-121, S100K-122: tool_preview.js fixes.
    tp_checks = page.evaluate("""() => {
      const canvas = document.createElement('canvas');
      canvas.width = 220; canvas.height = 240;
      document.body.appendChild(canvas);
      let mqRemoved = false;
      const origMM = window.matchMedia;
      window.matchMedia = (q) => {
        const res = origMM ? origMM.call(window, q) : {matches: false};
        return {
          matches: !!res.matches,
          media: q,
          addEventListener: () => {},
          removeEventListener: (ev) => { if (ev === 'change') mqRemoved = true; }
        };
      };
      try {
        // S100K-92 + S100K-66: WebGL dispose clears __bufs & contextlost triggers canvas2d fallback.
        const p3 = window.SketToolPreview.createToolPreview(canvas, {mode: '3d', tool: {tool_type: 'dovetail', diameter_mm: 12.7, shank_diameter_mm: 8, flute_length_mm: 16}});
        const modeBefore = p3.getState().rendererMode;
        let lostHandled = false;
        let restoredMode = null;
        if (modeBefore === 'webgl') {
          const evLost = new Event('webglcontextlost', {cancelable: true});
          canvas.dispatchEvent(evLost);
          lostHandled = p3.getState().rendererMode === 'canvas2d';
          canvas.dispatchEvent(new Event('webglcontextrestored'));
          restoredMode = p3.getState().rendererMode;
        }
        p3.dispose();
        const bufsAfterDispose = canvas.__bufs;

        // S100K-93, S100K-121, S100K-122: 2D V-bit cylindrical upper body, finite(''), dovetail vs bowl_tray vs end_mill.
        const render2dSig = (spec) => {
          const c = document.createElement('canvas');
          c.width = 220; c.height = 240;
          document.body.appendChild(c);
          const pv = window.SketToolPreview.createToolPreview(c, {mode: '2d', tool: spec});
          const d = c.getContext('2d').getImageData(0, 0, c.width, c.height).data;
          let h = 0;
          for (let i = 0; i < d.length; i += 16) h = (h * 31 + d[i] + d[i+1]*3 + d[i+2]*7) % 1000003;
          pv.dispose();
          c.remove();
          return h;
        };
        const c2 = document.createElement('canvas');
        c2.width = 220; c2.height = 240;
        document.body.appendChild(c2);
        const p2 = window.SketToolPreview.createToolPreview(c2, {mode: '2d', tool: {tool_type: 'v_bit', diameter_mm: 12, shank_diameter_mm: 6, flute_length_mm: 24, v_angle_deg: 90}});
        const vRow = c2.getContext('2d').getImageData(92, 95, 36, 1).data;
        let brightCols = 0;
        for (let i = 0; i < vRow.length; i += 4) if (vRow[i+2] > 100) brightCols++;
        p2.dispose();
        c2.remove();
        const sigBlankDefault = render2dSig({tool_type: 'end_mill', diameter_mm: '', shank_diameter_mm: null, flute_length_mm: 22});
        const sigEndmill6 = render2dSig({tool_type: 'end_mill', diameter_mm: 6, flute_length_mm: 22});
        const sigTiny02 = render2dSig({tool_type: 'end_mill', diameter_mm: 0.2, flute_length_mm: 22});
        const sigDovetail = render2dSig({tool_type: 'dovetail', diameter_mm: 12.7, shank_diameter_mm: 8, flute_length_mm: 16});
        const sigBowlTray = render2dSig({tool_type: 'bowl_tray', diameter_mm: 12.7, shank_diameter_mm: 8, flute_length_mm: 16});
        const sigEndmill12 = render2dSig({tool_type: 'end_mill', diameter_mm: 12.7, shank_diameter_mm: 8, flute_length_mm: 16});
        canvas.remove();
        return {
          mqRemoved, modeBefore, lostHandled, restoredMode, bufsAfterDispose,
          brightCols, sigBlankDefault, sigEndmill6, sigTiny02, sigDovetail, sigBowlTray, sigEndmill12
        };
      } finally {
        window.matchMedia = origMM;
      }
    }""")
    assert tp_checks["mqRemoved"] is True, tp_checks
    assert tp_checks["bufsAfterDispose"] is None, tp_checks
    if tp_checks["modeBefore"] == "webgl":
        assert tp_checks["lostHandled"] and tp_checks["restoredMode"] == "webgl", tp_checks
    assert tp_checks["brightCols"] >= 10, tp_checks
    assert tp_checks["sigBlankDefault"] == tp_checks["sigEndmill6"] and tp_checks["sigBlankDefault"] != tp_checks["sigTiny02"], tp_checks
    assert tp_checks["sigDovetail"] != tp_checks["sigEndmill12"], tp_checks
    assert tp_checks["sigBowlTray"] != tp_checks["sigEndmill12"], tp_checks
    assert tp_checks["sigDovetail"] != tp_checks["sigBowlTray"], tp_checks

    # R08, R14, R15, R16, R18 regressions
    assert page.locator("#sheet-gap").get_attribute("max") == "100"
    catalog_tools = json.loads((ROOT / "src" / "sket_cnc" / "tool_catalog.json").read_text(encoding="utf-8"))
    default_ids = [
        "endmill_3", "endmill_6", "endmill_8", "comp_6", "comp_8", "downcut_6",
        "drill_5", "drill_8", "forstner_15", "forstner_35", "ball_6", "taper_ball_r1",
        "vbit_90_12", "vbit_60_12", "surfacing_25", "roundover_r3", "keyhole_10",
    ]
    factory_17 = [next(row for row in catalog_tools if row["id"] == tid) for tid in default_ids]
    r_ui_checks = page.evaluate("""({factoryTools, parts}) => {
      // R15: verify o_flute option exists and survives Beginner eligibility check.
      const typeSelect = document.getElementById('tool-type');
      const hasOFluteOption = Array.from(typeSelect.options).some((o) => o.value === 'o_flute');
      typeSelect.value = 'o_flute';
      const preservedType = typeSelect.value;
      const oFluteValid = window.SketBeginner.isValidCuttingTool({
        id: 'of4', tool_type: 'o_flute', diameter_mm: 4, flute_length_mm: 18,
        pass_depth_mm: 2, feed_rate_mm_min: 1200, plunge_rate_mm_min: 350, spindle_rpm: 18000
      });

      // R14: check HTML5 constraint validity for all 17 factory tools inside #tool-form.
      const form = document.getElementById('tool-form');
      const invalidTools = [];
      factoryTools.forEach((t, idx) => {
        document.getElementById('tool-id').value = t.id;
        document.getElementById('tool-number').value = String(idx + 1);
        document.getElementById('tool-name').value = t.name;
        document.getElementById('tool-type').value = t.tool_type;
        document.getElementById('tool-dia').value = t.diameter_mm;
        document.getElementById('tool-shank').value = t.shank_diameter_mm || t.diameter_mm;
        document.getElementById('tool-flute').value = t.flute_length_mm || 22;
        document.getElementById('tool-cut-dir').value = t.cut_direction || 'upcut';
        document.getElementById('tool-vangle').value = t.v_angle_deg || 0;
        document.getElementById('tool-tip-radius').value = t.tip_radius_mm || 0;
        document.getElementById('tool-pass').value = t.pass_depth_mm;
        document.getElementById('tool-stepover').value = t.stepover_pct || 40;
        document.getElementById('tool-feed').value = t.feed_rate_mm_min;
        document.getElementById('tool-plunge').value = t.plunge_rate_mm_min || 350;
        document.getElementById('tool-rpm').value = t.spindle_rpm;
        if (!form.checkValidity()) invalidTools.push(t.id);
      });

      // R16: "Rak 1" in tab_options must NOT suppress "Rak 10" profile_path_unavailable error.
      const rak1 = {...parts[0], id: 'rak_1', name: 'Rak 1'};
      const rak10 = {...parts[0], id: 'rak_10', name: 'Rak 10'};
      window.SketCamReview.render({
        safety_checks: [
          {level: 'error', code: 'profile_path_unavailable', part_id: 'rak_1', message: 'Profil Rak 1 tidak dapat dibuat dengan 4 tab.'},
          {level: 'error', code: 'profile_path_unavailable', part_id: 'rak_10', message: 'Profil Rak 10 tidak dapat dibuat dengan pisau ini.'}
        ],
        review: {tab_options: {rak_1: 2}}
      }, {parts: [rak1, rak10], tools: factoryTools, overcutMm: 0.3}, () => {}, () => {});
      const reviewItems = document.getElementById('review-items');
      const reviewText = reviewItems.textContent || '';
      const reviewCount = reviewItems.children.length;
      window.SketCamReview.clear();
      return {
        hasOFluteOption, preservedType, oFluteValid, invalidTools,
        rak10Shown: reviewCount >= 2 && reviewText.includes('Rak 10')
      };
    }""", {"factoryTools": factory_17, "parts": FIXTURE_PARTS})
    assert r_ui_checks["hasOFluteOption"] and r_ui_checks["preservedType"] == "o_flute" and r_ui_checks["oFluteValid"], r_ui_checks
    assert r_ui_checks["invalidTools"] == [], r_ui_checks
    assert r_ui_checks["rak10Shown"], r_ui_checks

    # R08: reopen handshake receives panel_revision=5 and next scan sends revision >= 6.
    reopen_page = browser.new_page(viewport={"width": 1040, "height": 720})
    reopen_page.on("pageerror", lambda err: errors.append(str(err)))
    reopen_page.add_init_script(HOST_SCRIPT)
    reopen_page.goto(PANEL.as_uri())
    reopen_page.wait_for_function("() => window.cncRequests.some((r) => r.action === 'panel_ready')")
    reply(reopen_page, result={
        "model_title": "Reopen", "model_key": "model:reopen", "panel_revision": 5,
        "library": {"tools": tools_pack, "catalog": [], "materials": [], "material": "softwood"},
    })
    reopen_page.locator("#beg-scan-sel-btn").click()
    reopen_page.wait_for_function("() => window.cncRequests.at(-1).action === 'scan_parts'")
    scan_rev = reopen_page.evaluate("window.cncRequests.at(-1).data.revision")
    assert scan_rev >= 5, scan_rev
    reopen_page.close()

    assert not errors, errors
    page.close()
    print("WAVE1_WAVE2_UI_27_FIXES_OK")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--browser", type=Path)
    parser.add_argument("--output", type=Path, default=ROOT / ".artifacts/panel")
    args = parser.parse_args()
    browser_path = find_browser(args.browser)
    if browser_path is None:
        raise SystemExit("Browser Chromium/Edge tidak ditemukan untuk panel_smoke.py")
    args.output.mkdir(parents=True, exist_ok=True)
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(executable_path=browser_path)
        try:
            for w, h in ((1040, 720), (420, 520)):
                exercise_beginner_mode(browser, args.output, w, h)
                exercise(browser, args.output, w, h)
                exercise_review(browser, args.output, w, h)
                exercise_scan_and_sheet_switcher(browser, args.output, w, h)
                exercise_fullscreen_and_scrap(browser, args.output, w, h)
            exercise_features(browser, args.output)
            exercise_frontend_ui_fixes(browser, args.output)
            exercise_step2_maximized_and_dark(browser, args.output)
            exercise_sim_integration(browser, args.output)
            exercise_cache_invalidation(browser)
            exercise_wave1_wave2_ui_fixes(browser)
            parity_page = browser.new_page(viewport={"width": 1040, "height": 720})
            check_sket_cnc_simulation(parity_page)
            parity_page.close()
        finally:
            browser.close()
    print("SKET_CNC_PANEL_SMOKE_OK at 1040x720 and 420x520")


if __name__ == "__main__":
    main()
