"""Exercise BOM Workshop scan, missing prices, and the CSV chooser in Chromium."""

import argparse
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from playwright.sync_api import expect, sync_playwright


ROOT = Path(__file__).resolve().parents[1]
PANEL = ROOT / "src/bima_furniture_bom/panel/index.html"
HOST = """
window.bomRequests = [];
window.sketchup = {bom_command(raw) { window.bomRequests.push(JSON.parse(raw)); }};
"""


def load_reports(output: Path) -> dict:
    fixture = output / "bom-fixtures.json"
    subprocess.run(
        [os.environ.get("BIMA_TEST_RUBY", "ruby"), str(ROOT / "tests/test_integration.rb")],
        cwd=ROOT,
        env={**os.environ, "BIMA_BOM_UI_FIXTURE_PATH": str(fixture)},
        check=True,
    )
    return json.loads(fixture.read_text(encoding="utf-8"))


def reply(page, **fields) -> None:
    page.evaluate("fields => window.bomHost.reply({id: bomRequests.at(-1).id, ...fields})", fields)


def exercise(browser, reports: dict, output: Path, width: int, height: int) -> None:
    page = browser.new_page(viewport={"width": width, "height": height}, reduced_motion="reduce")
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.add_init_script(HOST)
    page.goto(PANEL.as_uri())

    scan = page.get_by_role("button", name="Pindai pilihan")
    notice = page.locator("#notice")
    expect(notice).to_have_text("Memindai pilihan…")
    expect(page.locator("#model-label")).to_be_hidden()
    reply(page, error="Buka model SketchUp terlebih dahulu.")
    expect(notice).to_have_text("Buka model SketchUp terlebih dahulu.")
    expect(page.locator("#model-label")).to_be_hidden()
    expect(scan).to_be_in_viewport(ratio=1)
    expect(scan).to_be_enabled()
    page.screenshot(path=output / f"scan-error-{width}x{height}.png")

    scan.press("Enter")
    reply(page, result={"report": reports["initial"], "dirty": False})
    expect(page.locator("#part-rows tr")).to_have_count(1)
    expect(page.locator("#model-label")).to_contain_text("Kabinet uji")
    page.locator("[data-view=costs]").click()
    expect(page.locator("#cost-status-text")).to_have_text("3 harga atau tarif belum diisi.")
    export = page.get_by_role("button", name="Ekspor CSV")
    expect(export).to_be_disabled()
    page.screenshot(path=output / f"costs-{width}x{height}.png")

    page.locator("#fill-prices").press("Enter")
    expect(page.locator("[data-price]").first).to_be_focused()
    page.locator("[data-view=costs]").click()
    page.locator("#fill-rates").press("Enter")
    expect(page.locator("#rates-form [name=cut]")).to_be_focused()

    # A subsequent failed scan keeps the previous report's model context.
    scan.click()
    expect(notice).to_have_text("Memindai pilihan…")
    reply(page, error="Buka model SketchUp terlebih dahulu.")
    expect(page.locator("#model-label")).to_contain_text("Kabinet uji")
    expect(notice).to_have_text("Buka model SketchUp terlebih dahulu.")

    scan.click()
    reply(page, result={"report": reports["costed"], "dirty": False})
    expect(page.locator("#hpp")).to_contain_text("298.500")
    expect(page.locator("#cost-status")).to_be_hidden()
    export.press("Enter")
    expect(page.get_by_role("button", name="CSV biaya")).to_be_visible()
    quotation = page.get_by_role("button", name="CSV penawaran")
    expect(quotation).to_be_visible()
    quotation.press("Escape")
    expect(export).to_be_focused()
    export.press("Enter")
    page.get_by_role("button", name="CSV biaya").click()
    assert page.evaluate("bomRequests.at(-1).data.view") == "costs"
    reply(page, result={})
    export.press("Enter")
    quotation.click()
    assert page.evaluate("bomRequests.at(-1).data.view") == "quotation"
    assert not errors, errors
    page.close()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--browser", type=Path)
    parser.add_argument("--output", type=Path, default=ROOT / ".artifacts/panel")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix="bom-panel-") as temporary:
        reports = load_reports(Path(temporary))
        with sync_playwright() as playwright:
            browser = playwright.chromium.launch(executable_path=args.browser)
            try:
                for width, height in ((1040, 720), (390, 480)):
                    exercise(browser, reports, args.output, width, height)
            finally:
                browser.close()
    print("BOM_PANEL_SMOKE_OK scan error, HPP recovery, and both CSV callbacks at 1040x720 and 390x480")


if __name__ == "__main__":
    main()
