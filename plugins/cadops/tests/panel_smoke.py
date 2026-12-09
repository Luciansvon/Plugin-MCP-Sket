"""Check the CadOps Studio panel and Ribbon in Chromium/Edge."""

import argparse
import json
from copy import deepcopy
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
  set_ribbon_height(h) { window.cadopsCalls.push(['set_ribbon_height', h]); },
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

RIBBON_CHOICES = {
    "bevel": ("Bevel profile", [profile["name"] for profile in PROFILES], "update_bevel", "profile_id", "bead"),
    "create": ("Create operation", ["Shell", "Thicken", "Loft"], "update_create", "mode", "loft"),
    "deform": ("Deform operation", ["Taper", "Bend", "Twist", "Shear", "Stretch"], "update_deform", "mode", "stretch"),
    "boolean": ("Boolean operation", ["Subtract", "Union", "Intersect", "Split", "Slice"], "update_boolean", "operation", "slice"),
    "tools": ("Tool", ["Close Hole", "Clean", "Mirror", "Lock BOM"], "update_tools", "action", "lock_bom"),
}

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


def ribbon_heights(page):
    return page.evaluate("window.cadopsCalls.filter(([name]) => name === 'set_ribbon_height').map(([, value]) => value)")


def parse_points(value):
    return [tuple(float(n) for n in pair.split(",")) for pair in value.split()]


def run_ribbon_check(browser, width: int) -> None:
    context = browser.new_context(viewport={"width": width, "height": 86}, color_scheme="light")
    page = context.new_page()
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.add_init_script(HOST_SCRIPT)
    page.goto(PANEL.as_uri())

    state = deepcopy(SAMPLE_STATE)
    state.update(theme="light", layout_mode="ribbon", tool_active=False, preflight=None)
    state["bevel"].update(width_mm=3, height_mm=3)
    state["inspection"]["target"].update(shared_definition=False, instance_count=1)
    page.evaluate("state => window.cadopsStudio.render(state)", state)
    [normal_height] = ribbon_heights(page)
    assert 46 <= normal_height <= 52, (width, normal_height)
    page.set_viewport_size({"width": width, "height": normal_height})
    expect(page.locator("#ribbonContext")).to_be_hidden()
    expect(page.locator("#ribbonStatusText")).to_have_text("4 edges selected")
    assert page.locator("#ribbonStatusText").evaluate("node => node.scrollWidth - node.clientWidth") <= 1
    controls = page.locator("#ribbonMode, #ribBevelW, #ribBevelSeg, #ribbonPickBtn, #ribbonStatusText, #ribbonApplyBtn, #ribbonToPanelBtn")
    for control in controls.all():
        expect(control).to_be_in_viewport(ratio=1)
    row_centers = controls.evaluate_all("nodes => nodes.map(node => { const box = node.getBoundingClientRect(); return box.y + box.height / 2; })")
    assert max(row_centers) - min(row_centers) <= 2, row_centers
    expected_points = parse_points("18.0,2.0 13.9,2.5 10.0,4.1 6.7,6.7 4.1,10.0 2.5,13.9 2.0,18.0")
    actual_points = parse_points(page.locator("#ribbonProfileGlyph").get_attribute("points"))
    assert len(actual_points) == len(expected_points)
    assert all(abs(a - e) <= 0.2 for got, exp in zip(actual_points, expected_points) for a, e in zip(got, exp)), actual_points
    expect(page.locator(".ribbon-value .ribbon-unit")).to_have_text("mm")
    width_input = page.locator("#ribBevelW")
    width_input.fill("7")
    page.evaluate("state => window.cadopsStudio.render(state)", state)
    assert width_input.input_value() == "7"
    assert page.evaluate("document.activeElement && document.activeElement.id") == "ribBevelW"
    page.evaluate("state => { window.cadopsStudio.render(state); window.dispatchEvent(new Event('resize')); }", state)
    assert ribbon_heights(page) == [normal_height]
    page.screenshot(path=ARTIFACTS / f"ribbon-light-{width}x{normal_height}.png")
    page.locator("#ribbonPickBtn").click()
    page.locator("#ribbonApplyBtn").click()
    page.locator("#ribbonToPanelBtn").click()
    assert page.evaluate("window.cadopsCalls.slice(-3)") == [["pick_viewport"], ["apply_active"], ["set_layout_mode", "panel"]]

    guarded = deepcopy(SAMPLE_STATE)
    guarded.update(theme="light", layout_mode="ribbon")
    page.evaluate("state => window.cadopsStudio.render(state)", guarded)
    [_, guard_height] = ribbon_heights(page)
    assert normal_height < guard_height <= 86, (width, guard_height)
    page.set_viewport_size({"width": width, "height": guard_height})
    expect(page.locator("#ribbonSharedLabel")).to_have_text("Shared (4x)")
    expect(page.locator("#ribbonWarningText")).to_have_text("Max safe: 8.1 mm")
    expect(page.locator("#ribbonFitSafeBtn")).to_be_in_viewport(ratio=1)
    page.screenshot(path=ARTIFACTS / f"ribbon-guard-light-{width}x{guard_height}.png")
    page.locator("#ribbonSharedGuard [data-cmode=unique]").click()
    page.locator("#ribbonFitSafeBtn").click()
    assert page.evaluate("window.cadopsCalls.slice(-2)") == [
        ["set_component_mode", "unique"], ["update_bevel", {"width_mm": 8.1, "height_mm": 8.1}]
    ]
    page.evaluate("state => window.cadopsStudio.render(state)", state)
    assert ribbon_heights(page) == [normal_height, guard_height, normal_height]

    page.set_viewport_size({"width": width, "height": 86})
    guarded["theme"] = "dark"
    for tab, (name, labels, callback, param, last_choice) in RIBBON_CHOICES.items():
        guarded["active_tab"] = tab
        page.evaluate("state => window.cadopsStudio.render(state)", guarded)
        picker = page.get_by_role("combobox", name=name, exact=True)
        expect(picker).to_be_in_viewport(ratio=1)
        expect(page.locator("#ribbonApplyBtn")).to_be_in_viewport(ratio=1)
        expect(page.locator("#ribbonToPanelBtn")).to_be_in_viewport(ratio=1)
        assert page.evaluate("document.documentElement.scrollWidth === innerWidth"), (tab, width)
        actual = picker.locator("option").all_text_contents()
        assert actual == labels, f"Ribbon {tab} at {width}px: expected {labels!r}, got {actual!r}"
        if tab == "create":
            page.screenshot(path=ARTIFACTS / f"ribbon-create-dark-{width}x86.png")
        if tab == "bevel":
            page.screenshot(path=ARTIFACTS / f"ribbon-dark-{width}x86.png")
        picker.press("End")
        expect(picker).to_have_value(last_choice)
        assert page.evaluate("window.cadopsCalls.at(-1)") == [callback, {param: last_choice}]

    for tab, settings, control in (
        ("create", {"mode": "thicken"}, "#ribThickDir"),
        ("deform", {"mode": "stretch"}, "#ribDefAmt"),
        ("boolean", {"operation": "slice"}, "#ribSlPos"),
        ("tools", {"action": "mirror"}, "#ribMirAx"),
    ):
        guarded["active_tab"] = tab
        guarded[tab].update(settings)
        page.evaluate("state => window.cadopsStudio.render(state)", guarded)
        expect(page.locator(control)).to_be_in_viewport(ratio=1)
        expect(page.locator("#ribbonApplyBtn")).to_be_in_viewport(ratio=1)
        expect(page.locator("#ribbonToPanelBtn")).to_be_in_viewport(ratio=1)
        assert page.evaluate("document.documentElement.scrollWidth === innerWidth"), (tab, width)
    assert not errors, errors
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
            for width in (980, 760):
                run_ribbon_check(browser, width)
        finally:
            browser.close()
    print("CADOPS_PANEL_SMOKE_OK single-row light Ribbon, dynamic guard height, and all 5 tabs at 760 and 980 px")


if __name__ == "__main__":
    main()
