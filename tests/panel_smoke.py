"""Run the real panel assets in Chromium with simulated SketchUp callbacks."""

import argparse
from pathlib import Path

from playwright.sync_api import Page, expect, sync_playwright

ROOT = Path(__file__).resolve().parents[1]
PANEL = ROOT / "extension" / "luciansvon_sketchup_mcp" / "panel" / "index.html"
HOST = ROOT / "tests" / "fixtures" / "panel_host.js"


def exercise(page: Page, output: Path) -> None:
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.on(
        "console",
        lambda message: (
            errors.append(message.text) if message.type == "error" else None
        ),
    )
    page.add_init_script(path=HOST)
    page.goto(PANEL.as_uri())
    expect(page.locator("#model-label")).to_have_text("Model uji · mm")
    expect(page.locator("#ecosystem-box")).to_have_js_property("hidden", False)
    expect(page.locator("#ecosystem-list")).to_have_text("Sket Namer")
    page.screenshot(path=output / "opening-640x700.png", animations="disabled")

    connection = page.locator("#connection")
    expect(connection).to_have_attribute("aria-pressed", "false")
    connection.click()
    expect(connection).to_have_attribute("aria-pressed", "true")

    readonly = page.locator("#readonly-toggle")
    expect(readonly).to_have_attribute("aria-pressed", "false")
    readonly.click()
    expect(readonly).to_have_attribute("aria-pressed", "true")
    expect(page.locator("#readonly-text")).to_have_text("Hanya lihat")
    readonly.click()
    expect(readonly).to_have_attribute("aria-pressed", "false")

    command = page.get_by_role("textbox", name="Perintah")
    help_toggle = page.locator("#command-help summary")
    help_toggle.focus()
    help_toggle.press("Enter")
    expect(page.get_by_text("Format perintah")).to_be_visible()
    help_toggle.press("Escape")
    expect(page.get_by_text("Format perintah")).to_be_hidden()
    command.fill("contoh tidak didukung")
    command.press("Enter")
    expect(
        page.get_by_role("status").filter(has_text="Perintah belum dikenali")
    ).to_be_visible()

    page.get_by_role("button", name="Balok", exact=True).click()
    expect(command).to_be_focused()
    expect(command).to_have_value("Buat balok 600 x 350 x 25")
    command.press("Enter")
    expect(page.locator('#activity [data-state="pending"]')).to_contain_text(
        "Menjalankan"
    )
    expect(page.locator('#activity [data-state="done"]')).to_contain_text("ID 42")

    page.get_by_role("button", name="Material", exact=True).click()
    page.get_by_role("button", name="Jalankan").click()
    expect(page.locator('#activity [data-state="done"]').first).to_contain_text(
        "#A66C47"
    )

    # Simulate live external AI command notification pushed from Ruby.
    page.evaluate(
        """() => window.BimaSketPanel.pushActivity({
            command: "create_cylinder",
            arguments: { name: "Kaki" },
            result: { id: "44", name: "Kaki", material: null, bounds_mm: { min: [0,0,0], max: [60,60,420] } },
            error: null
        })"""
    )
    expect(page.locator("#activity .source-tag").first).to_have_text("AI")

    # Verify ecosystem commands in pushActivity do not throw TypeError and status preserves ecosystem list.
    page.evaluate(
        """() => {
            window.BimaSketPanel.pushActivity({
                command: "list_ecosystem_plugins",
                arguments: {},
                result: { plugins: [{ id: "pulgin_namer" }] },
                error: null
            });
            window.BimaSketPanel.pushActivity({
                command: "call_plugin_tool",
                arguments: {},
                result: { plugin_id: "pulgin_namer", tool_name: "health_scan", result: { ok: true } },
                error: null
            });
            window.BimaSketPanel.pushActivity({
                command: "reload_ecosystem_plugins",
                arguments: {},
                result: { results: [{ id: "pulgin_namer", status: "reloaded" }] },
                error: null
            });
        }"""
    )
    expect(page.locator('#activity [data-state="done"]').first).to_contain_text(
        "1 dari 1 pengaya dimuat ulang"
    )
    command.fill("status")
    command.press("Enter")
    expect(page.locator('#activity [data-state="done"]').first).to_contain_text("Model uji")
    expect(page.locator("#ecosystem-box")).to_have_js_property("hidden", False)
    expect(page.locator("#ecosystem-list")).to_have_text("Sket Namer")

    page.locator("h2").first.click()
    page.mouse.move(401, 635)
    assert page.locator("#composer").evaluate(
        "(composer) => composer.style.getPropertyValue('--glass-x').endsWith('%')"
    )
    assert page.locator("#composer").evaluate(
        "(composer) => getComputedStyle(composer).backdropFilter.includes('blur(22px)')"
    )
    page.screenshot(path=output / "panel-aksi.png", animations="disabled")

    command.fill("Pasang material Kayu ke 9000")
    command.press("Enter")
    expect(page.locator('#activity [data-state="error"]')).to_contain_text(
        "Grup atau material yang diminta tidak ditemukan"
    )
    page.get_by_role("button", name="Urungkan", exact=True).click()
    expect(page.locator('#activity [data-state="done"]').first).to_contain_text(
        "Langkah terakhir dibatalkan"
    )
    command.fill("")
    page.get_by_role("button", name="PNG", exact=True).click()
    expect(command).to_have_value("Render preview")
    command.fill("")

    page.get_by_role("button", name="Model", exact=True).click()
    expect(page.locator("#model")).to_be_visible()
    expect(page.locator("#ecosystem-box")).to_be_visible()
    expect(page.locator("#group-list li")).to_have_count(1)
    page.get_by_role("button", name="Sket Namer", exact=True).click()
    page.wait_for_function('window.lastOpenedPlugin === "pulgin_namer"')
    page.get_by_role("button", name="Muat berikutnya").click()
    expect(page.locator("#group-list li")).to_have_count(2)
    page.screenshot(path=output / "panel-model.png", animations="disabled")
    page.get_by_role("button", name="Sorot").first.click()
    expect(page.locator("#refresh-groups")).to_be_enabled()
    page.get_by_role("button", name="Muat ulang").click()
    expect(page.locator("#group-list li")).to_have_count(1)

    page.get_by_role("button", name="Pratinjau", exact=True).click()
    expect(page.get_by_text("Belum ada gambar.")).to_be_visible()
    page.get_by_role("button", name="Render PNG").click()
    expect(page.locator("#preview-image")).to_be_visible()
    expect(page.locator("#preview-path")).to_have_value(
        "C:/Example/renders/preview.png"
    )
    page.get_by_role("button", name="Salin jalur").click()
    expect(page.get_by_role("status")).to_be_visible()
    page.screenshot(path=output / "panel-preview.png", animations="disabled")
    assert page.locator("#preview-image").evaluate(
        "(image) => image.complete && image.naturalWidth > 0"
    )
    # Test live render progress streaming & multi-angle gallery switching in panel
    page.evaluate(
        """() => window.BimaSketPanel.pushPreview({
            stage: "rendering",
            progress: 45,
            label: "Sudut Kiri Jendela",
            path: "C:/Example/renders/draft.jpg",
            width_px: 896,
            height_px: 504,
            image_base64: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jR1sAAAAASUVORK5CYII=",
            mime_type: "image/png"
        })"""
    )
    expect(page.locator("#render-progress")).to_be_visible()
    expect(page.locator("#render-progress-pct")).to_have_text("45%")
    page.evaluate(
        """() => {
            const px = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jR1sAAAAASUVORK5CYII=";
            window.BimaSketPanel.pushPreview({ stage: "done", progress: 100, label: "Sudut Kiri", path: "C:/Example/renders/s1.png", width_px: 1600, height_px: 900, image_base64: px, mime_type: "image/png" });
            window.BimaSketPanel.pushPreview({ stage: "done", progress: 100, label: "Detail Kursi", path: "C:/Example/renders/s2.png", width_px: 1600, height_px: 900, image_base64: px, mime_type: "image/png" });
        }"""
    )
    expect(page.locator("#render-progress")).to_be_hidden()
    expect(page.locator("#preview-gallery button")).to_have_count(2)
    page.locator("#preview-gallery button").nth(1).click()
    expect(page.locator("#preview-path")).to_have_value("C:/Example/renders/s1.png")

    # Verify render_view pushActivity does not overwrite pushPreview image with placeholder.
    page.evaluate(
        """() => {
            const px = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jR1sAAAAASUVORK5CYII=";
            window.BimaSketPanel.pushPreview({ stage: "done", progress: 100, label: "Pratinjau SketchUp", path: "C:/Example/renders/s3.png", width_px: 1280, height_px: 960, image_base64: px, mime_type: "image/png" });
            window.BimaSketPanel.pushActivity({ command: "render_view", arguments: {}, result: { path: "C:/Example/renders/s3.png", width_px: 1280, height_px: 960 }, error: null });
        }"""
    )
    expect(page.locator("#preview-image")).to_be_visible()
    expect(page.locator("#preview-empty")).to_be_hidden()
    expect(page.locator("#preview-path")).to_have_value("C:/Example/renders/s3.png")
    assert not errors, errors
    print(
        "PASS panel actions, read-only toggle, AI stream, keyboard, connection toggle, group quick actions, copy path, and PNG."
    )


def check_layout(page: Page, output: Path) -> None:
    page.set_viewport_size({"width": 360, "height": 470})
    page.add_init_script(path=HOST)
    page.goto(PANEL.as_uri())
    expect(page.locator("#model-label")).to_have_text("Model uji · mm")
    expect(page.locator("#ecosystem-box")).to_have_js_property("hidden", False)
    expect(page.locator("#ecosystem-list")).to_have_text("Sket Namer")
    empty = page.locator("#activity-empty").bounding_box()
    dock = page.locator("#dock").bounding_box()
    assert empty["y"] + empty["height"] <= dock["y"], (empty, dock)
    expect(page.get_by_role("button", name="Jalankan")).to_be_in_viewport()
    page.screenshot(path=output / "opening-360x470.png", animations="disabled")
    assert page.locator(".rail-indicator").evaluate(
        "(marker) => getComputedStyle(marker).transitionDuration === '0s'"
    )
    for width in (360, 445, 640, 900):
        page.set_viewport_size({"width": width, "height": 560})
        for button in page.locator("[data-view]").all():
            button.click()
            assert page.evaluate(
                """() => [document.documentElement, ...document.querySelectorAll('.page:not([hidden])')]
                .every(element => element.scrollWidth <= element.clientWidth)"""
            ), (width, button.inner_text())
    print(
        "PASS opening hint and action at 360×470. All views fit 360, 445, 640 and 900 px. Reduced Motion removes the tab transition."
    )


def check_accessibility(page: Page, axe: Path) -> None:
    page.evaluate(axe.read_text(encoding="utf-8"))
    for route in ("actions", "model", "preview"):
        page.locator(f'button[data-view="{route}"]').click()
        report = page.evaluate(
            """async () => {
                const result = await axe.run({runOnly: ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa']});
                return {
                    violations: result.violations.map(item => [item.id, item.nodes.map(node => node.target)]),
                    review: result.incomplete.map(item => item.id),
                };
            }"""
        )
        assert not report["violations"], (route, report)
        print(
            f"PASS axe WCAG A/AA checks for {route}; manual checks: {report['review']}."
        )


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--browser", type=Path, required=True)
    parser.add_argument("--output", type=Path, default=ROOT / ".artifacts" / "panel")
    parser.add_argument(
        "--axe", type=Path, help="Optional local axe-core minified script"
    )
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(executable_path=args.browser)
        print("Chromium " + browser.version)
        desktop = browser.new_page(viewport={"width": 640, "height": 700})
        exercise(desktop, args.output)
        if args.axe:
            check_accessibility(desktop, args.axe)
        reduced = browser.new_page(reduced_motion="reduce")
        check_layout(reduced, args.output)
        browser.close()


if __name__ == "__main__":
    main()
