"""Check the visual-first CadOps Studio v0.2.0 panel in Chromium/Edge."""

import argparse
import json
from pathlib import Path
from playwright.sync_api import expect, sync_playwright


ROOT = Path(__file__).resolve().parents[1]
PANEL = ROOT / "src" / "cadops_studio" / "ui" / "web" / "index.html"
ARTIFACTS = ROOT / ".artifacts" / "panel"

HOST_SCRIPT = """
window.cadopsCalls = [];
window.sketchup = {
  panel_ready() { window.cadopsCalls.push(['panel_ready']); },
  set_theme(t) { window.cadopsCalls.push(['set_theme', t]); },
  set_layout_mode(m) { window.cadopsCalls.push(['set_layout_mode', m]); },
  set_tab(tab) { window.cadopsCalls.push(['set_tab', tab]); },
  set_component_mode(mode) { window.cadopsCalls.push(['set_component_mode', mode]); },
  update_bevel(json) { window.cadopsCalls.push(['update_bevel', JSON.parse(json)]); },
  update_create(json) { window.cadopsCalls.push(['update_create', JSON.parse(json)]); },
  update_deform(json) { window.cadopsCalls.push(['update_deform', JSON.parse(json)]); },
  update_boolean(json) { window.cadopsCalls.push(['update_boolean', JSON.parse(json)]); },
  swap_boolean_targets() { window.cadopsCalls.push(['swap_boolean_targets']); },
  update_tools(json) { window.cadopsCalls.push(['update_tools', JSON.parse(json)]); },
  pick_viewport() { window.cadopsCalls.push(['pick_viewport']); },
  clear_selection() { window.cadopsCalls.push(['clear_selection']); },
  apply_active() { window.cadopsCalls.push(['apply_active']); }
};
"""

PROFILES = [
    {"id": "fillet", "name": "Fillet", "supports_segments": True},
    {"id": "chamfer", "name": "Chamfer", "supports_segments": False},
    {"id": "cove", "name": "Cove", "supports_segments": True},
    {"id": "ogee", "name": "Ogee", "supports_segments": True},
    {"id": "step", "name": "Step", "supports_segments": False},
    {"id": "double_step", "name": "2-Step", "supports_segments": False},
    {"id": "bead", "name": "Bead", "supports_segments": True},
]

SAMPLE_STATE = {
    "version": "0.3.0",
    "theme": "dark",
    "layout_mode": "panel",
    "active_tab": "bevel",
    "selection_mode": "loop",
    "component_mode": "reject",
    "tool_active": True,
    "bevel": {
        "profile_id": "fillet",
        "width_mm": 12.0,
        "height_mm": 12.0,
        "link_offsets": True,
        "segments": 6,
        "flip": False,
        "invert": False,
        "soften": True,
        "corner_mode": "round",
        "supports_segments": True,
        "edge_count": 4,
        "source_label": "Loop",
        "warnings": [],
    },
    "create": {
        "mode": "shell",
        "thickness_mm": 5.0,
        "open_face": "top",
        "thicken_mm": 18.0,
        "direction": "out",
        "loft_segments": 6,
        "closed_caps": True,
        "soften": True,
    },
    "profiles": PROFILES,
    "deform": {"mode": "taper", "axis": "Z", "amount": 8, "stretch_mm": 20, "segments": 12},
    "boolean": {
        "operation": "subtract",
        "keep_cutter": False,
        "target_name": "Panel_Utama",
        "cutter_name": "Lubang_Kunci",
        "ready": True,
    },
    "tools": {"action": "clean", "mirror_axis": "X", "mirror_copy": True},
    "selection_count": 1,
    "inspection": {
        "target": {
            "name": "Kaki_Meja",
            "shared_definition": True,
            "instance_count": 4,
        },
        "mesh": {"stray_edges": 1, "open_boundary_edges": 0, "solid_ready": False},
        "metadata": {"raw_stock_locked": True},
    },
    "preflight": {
        "operation": "bevel",
        "status": "critical",
        "issues": [
            {
                "level": "critical",
                "code": "bevel_exceeds_safe_limit",
                "message": "Exceeds limit",
                "suggestion": {"recommended_distance_mm": 8.1},
            }
        ],
    },
}


def run_check(browser, width: int, height: int, theme: str, shot_name: str) -> None:
    context = browser.new_context(viewport={"width": width, "height": height}, color_scheme=theme)
    page = context.new_page()
    errors: list[str] = []
    page.on("pageerror", lambda err: errors.append(str(err)))
    page.on("console", lambda msg: errors.append(msg.text) if msg.type == "error" else None)
    page.add_init_script(HOST_SCRIPT)
    page.goto(PANEL.as_uri())

    state = dict(SAMPLE_STATE)
    state["theme"] = theme
    page.evaluate(f"window.cadopsStudio.render({json.dumps(state)})")

    expect(page.locator("#selectionText")).to_contain_text("4 edges (Loop)")
    expect(page.locator("#sharedGuard")).to_be_visible()
    expect(page.locator("#fitSafeBtn")).to_be_visible()
    expect(page.locator('[data-profile-id]')).to_have_count(7)

    before_pts = page.locator("#svgProfileLine").get_attribute("points")
    page.locator('[data-profile-id="ogee"]').click()
    state_ogee = json.loads(json.dumps(state))
    state_ogee["bevel"]["profile_id"] = "ogee"
    page.evaluate(f"window.cadopsStudio.render({json.dumps(state_ogee)})")
    after_pts = page.locator("#svgProfileLine").get_attribute("points")
    assert before_pts != after_pts, "SVG preview polyline should update when profile changes"

    page.locator("#fitSafeBtn").click()
    page.locator("#themeToggle").click()
    page.locator("#applyBtn").click()

    for tab in ("create", "deform", "boolean", "tools", "bevel"):
        page.locator(f'.tab-btn[data-tab="{tab}"]').click()
        s_tab = json.loads(json.dumps(state))
        s_tab["active_tab"] = tab
        page.evaluate(f"window.cadopsStudio.render({json.dumps(s_tab)})")
        if tab == "create":
            page.locator('[data-create-mode="thicken"]').click()
        elif tab == "boolean":
            expect(page.locator("#boolTargetName")).to_have_text("Panel_Utama")
            expect(page.locator("#boolCutterName")).to_have_text("Lubang_Kunci")
            page.locator("#swapBooleanBtn").click()

    if width >= 900:
        expect(page.locator("#ribbonBar")).to_be_visible()
        expect(page.locator("#panelShell")).to_be_hidden()

    calls = [c[0] for c in page.evaluate("window.cadopsCalls")]
    for expected in ("panel_ready", "update_bevel", "update_create", "set_theme", "apply_active", "set_tab", "swap_boolean_targets"):
        assert expected in calls, f"Missing callback {expected} in {calls}"

    ARTIFACTS.mkdir(parents=True, exist_ok=True)
    page.screenshot(path=str(ARTIFACTS / shot_name))
    assert not errors, f"Browser console/page errors: {errors}"
    context.close()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--browser", help="Path to Chromium or Edge executable")
    args = parser.parse_args()

    launch_opts = {"headless": True}
    if args.browser:
        launch_opts["executable_path"] = args.browser

    with sync_playwright() as p:
        browser = p.chromium.launch(**launch_opts)
        try:
            run_check(browser, 364, 678, "dark", "panel-dark-364x678.png")
            run_check(browser, 364, 678, "light", "panel-light-364x678.png")
            # Ribbon horizontal layout check
            ctx = browser.new_context(viewport={"width": 980, "height": 86}, color_scheme="dark")
            page = ctx.new_page()
            page.add_init_script(HOST_SCRIPT)
            page.goto(PANEL.as_uri())
            s_rib = json.loads(json.dumps(SAMPLE_STATE))
            s_rib["layout_mode"] = "ribbon"
            s_rib["active_tab"] = "create"
            page.evaluate(f"window.cadopsStudio.render({json.dumps(s_rib)})")
            expect(page.locator("#ribbonBar")).to_be_visible()
            page.screenshot(path=str(ARTIFACTS / "ribbon-dark-980x86.png"))
            ctx.close()
        finally:
            browser.close()
    print("CADOPS_PANEL_SMOKE_OK")


if __name__ == "__main__":
    main()
