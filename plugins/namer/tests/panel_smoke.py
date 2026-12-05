"""Smoke test for Sket Namer HtmlDialog panel in Chromium."""

from __future__ import annotations

from pathlib import Path
from playwright.sync_api import expect, sync_playwright

ROOT = Path(__file__).resolve().parents[1]
PANEL = ROOT / "src" / "pulgin_namer" / "ui" / "eye_panel.html"
HOST = ROOT / "tests" / "fixtures" / "panel_host.js"


def launch_browser(pw):
    try:
        return pw.chromium.launch()
    except Exception:
        for candidate in (
            r"C:\Program Files\Google\Chrome\Application\chrome.exe",
            r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
            r"C:\Program Files\Microsoft\Edge\Application\msedge.exe",
        ):
            if Path(candidate).is_file():
                return pw.chromium.launch(executable_path=candidate)
        raise


def main() -> None:
    errors: list[str] = []
    with sync_playwright() as pw:
        browser = launch_browser(pw)
        page = browser.new_page(viewport={"width": 400, "height": 640})
        page.on("pageerror", lambda err: errors.append(str(err)))
        page.on("console", lambda msg: errors.append(msg.text) if msg.type == "error" else None)
        page.add_init_script(path=HOST)
        page.goto(PANEL.as_uri())

        expect(page.locator("#mcp-badge-text")).to_have_text("MCP Terhubung")
        expect(page.locator("#entity-list li")).to_have_count(3)

        # Tree collapse & expand
        page.locator(".tree-toggle").first.click()
        expect(page.locator("#entity-list li")).to_have_count(1)
        page.locator(".tree-toggle").first.click()
        expect(page.locator("#entity-list li")).to_have_count(3)

        # Dimension expression search T > 200cm + bulk action bar
        page.locator("#filter-input").fill("T > 200cm")
        expect(page.locator("#entity-list li")).to_have_count(2)
        expect(page.locator("#bulk-bar")).to_be_visible()
        page.locator("[data-bulk-state='ghost']").click()
        expect(page.locator(".eye-btn").first).to_have_text("Tembus")
        page.locator("#filter-input").fill("")
        expect(page.locator("#entity-list li")).to_have_count(3)

        # Inline rename draft preservation across auto-refresh
        page.locator(".rename-trigger").nth(2).click()
        rename_input = page.locator(".inline-rename-input")
        rename_input.fill("TiangDraft")
        page.evaluate("window.sketchup.refresh_entities()")
        page.wait_for_timeout(60)
        expect(page.locator(".inline-rename-input")).to_have_value("TiangDraft")
        page.locator(".inline-rename-input").fill("TiangUtama")
        page.locator(".inline-rename-input").press("Enter")
        expect(page.locator("#entity-list")).to_contain_text("TiangUtama")

        # Preset save, rename, delete + A/B switcher
        page.locator(".slot-save").first.click()
        expect(page.locator(".slot-edit").first).to_be_visible()
        page.locator(".ab-btn").nth(1).click()
        expect(page.locator(".ab-btn").nth(1)).to_have_class("ab-btn is-active")

        # Auto hover card toggle + thickness heatmap toggle
        expect(page.locator("#hover-card-btn")).to_have_attribute("aria-pressed", "true")
        page.locator("#hover-card-btn").click()
        expect(page.locator("#hover-card-btn")).to_have_attribute("aria-pressed", "false")
        expect(page.locator("#hover-card-btn")).to_have_text("Tampilkan Kartu")

        page.locator("#heatmap-btn").click()
        expect(page.locator("#heatmap-btn")).to_have_attribute("aria-pressed", "true")
        expect(page.locator("#heatmap-legend")).to_be_visible()

        # Penama tab
        page.get_by_role("tab", name="Penama").click()
        page.locator("#seq-start-btn").click()
        expect(page.locator("#seq-badge")).to_contain_text("Aktif: KakiMeja_01")
        page.locator("#seq-stop-btn").click()
        expect(page.locator("#seq-badge")).to_have_text("Siaga")
        page.locator("#batch-preview-btn").click()
        expect(page.locator("#batch-preview-list")).to_contain_text("Kabinet_1600x800x30_01")
        page.locator("#sync-tags-all-btn").click()

        # Kerapian tab
        page.get_by_role("tab", name="Kerapian").click()
        page.locator("#scan-health-btn").click()
        expect(page.locator("#m-loose")).to_have_text("2")
        expect(page.locator("#health-findings li")).to_have_count(2)
        page.locator("#find-identical-btn").click()
        expect(page.locator("#identical-status")).to_contain_text("2 grup cocok")

        browser.close()

    assert not errors, f"Browser errors: {errors}"
    print("PASS_SKET_NAMER_PANEL_SMOKE")


if __name__ == "__main__":
    main()
