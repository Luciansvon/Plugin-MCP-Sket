"""Exercise Sket CNC panel tabs, Phase 1-4 controls, and error recovery in Chromium."""

import argparse
import os
import shutil
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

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


def reply(page, **fields) -> None:
    page.evaluate("fields => window.sketCncHost.reply({id: cncRequests.at(-1).id, ...fields})", fields)


def exercise(browser, output: Path, width: int, height: int) -> None:
    page = browser.new_page(viewport={"width": width, "height": height}, reduced_motion="reduce")
    errors = []
    page.on("pageerror", lambda err: errors.append(str(err)))
    page.add_init_script(HOST_SCRIPT)
    page.goto(PANEL.as_uri())

    reply(page, result={"model_title": "Meja Sketsa", "selection_count": 1, "library": {"tools": FIXTURE_TOOLS, "materials": [], "material": "softwood"}})
    expect(page.locator("#model-label")).to_have_text("Meja Sketsa")
    expect(page.locator("#primary-action")).to_be_in_viewport()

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

    assert not errors, errors
    page.close()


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
                exercise(browser, args.output, w, h)
        finally:
            browser.close()
    print("SKET_CNC_PANEL_SMOKE_OK at 1040x720 and 420x520")


if __name__ == "__main__":
    main()
