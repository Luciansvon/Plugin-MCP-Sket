"""Check the shipped panel in Chromium using a stand-in for the SketchUp bridge."""

import argparse
import json
from pathlib import Path
import re
import struct
import tempfile
import zlib

from playwright.sync_api import expect, sync_playwright


ROOT = Path(__file__).resolve().parents[1]
PANEL = ROOT / "src" / "palette_craft_su" / "ui" / "web" / "index.html"
CATALOG = ROOT / "src" / "palette_craft_su" / "data" / "presets.json"
PROD_CATALOG = ROOT / "src" / "palette_craft_su" / "data" / "production_catalog.json"

HOST = """
window.paletteCalls = [];
window.sketchup = {
  panel_ready() { window.paletteCalls.push(['ready']); },
  apply_solid(revision, hex, opts) { window.paletteCalls.push(['apply_solid', revision, hex, opts]); },
  apply_palette(revision, spec) { window.paletteCalls.push(['apply_palette', revision, spec]); },
  pick_texture(role) { window.paletteCalls.push(['pick_texture', role]); },
  generate_slot_texture(role, patternId, hex) { window.paletteCalls.push(['generate_slot_texture', role, patternId, hex]); },
  update_mapping_options(opts) { window.paletteCalls.push(['update_mapping_options', opts]); },
  save_custom_preset(name, colors) { window.paletteCalls.push(['save_custom_preset', name, colors]); },
  delete_custom_preset(name) { window.paletteCalls.push(['delete_custom_preset', name]); },
  generate_harmony(baseHex, scheme, current, locks) { window.paletteCalls.push(['generate_harmony', baseHex, scheme, current, locks]); },
  smart_random(style, current, locks) { window.paletteCalls.push(['smart_random', style, current, locks]); },
  adjust_nuance(colors, warmth, tone, locks) { window.paletteCalls.push(['adjust_nuance', colors, warmth, tone, locks]); },
  grain_action(revision, action) { window.paletteCalls.push(['grain_action', revision, action]); },
  purge_unused_materials() { window.paletteCalls.push(['purge_unused_materials']); },
  snapshot_action(action, slot, payload) { window.paletteCalls.push(['snapshot_action', action, slot, payload]); },
  export_spec_html(spec) { window.paletteCalls.push(['export_spec_html', spec]); },
  export_spec_png(dataUrl) { window.paletteCalls.push(['export_spec_png', dataUrl.slice(0, 22)]); }
};
"""


def luminance(css_color):
    rgb = [int(channel) / 255 for channel in re.findall(r"\d+", css_color)]
    linear = [channel / 12.92 if channel <= 0.04045 else ((channel + 0.055) / 1.055) ** 2.4 for channel in rgb]
    return sum(channel * weight for channel, weight in zip(linear, (0.2126, 0.7152, 0.0722)))


def write_test_moodboard_png(path: Path) -> None:
    """Create a 40x40 PNG with white background and 4 distinct colored quadrants."""
    width = 40
    height = 40
    rows = []
    for y in range(height):
        row = bytearray([0])
        for x in range(width):
            if 4 <= x < 36 and 4 <= y < 36:
                if x < 20 and y < 20:
                    rgb = (247, 151, 30)   # orange
                elif x >= 20 and y < 20:
                    rgb = (255, 210, 0)    # yellow
                elif x < 20 and y >= 20:
                    rgb = (29, 118, 127)   # teal
                else:
                    rgb = (128, 72, 44)    # warm walnut
            else:
                rgb = (255, 255, 255)      # white border
            row.extend(rgb)
        rows.append(bytes(row))
    raw = b"".join(rows)

    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")
    path.write_bytes(png)


def smoke(browser, width, height, scheme, output):
    context = browser.new_context(
        viewport={"width": width, "height": height},
        color_scheme=scheme,
        reduced_motion="reduce" if scheme == "dark" else "no-preference",
    )
    page = context.new_page()
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.on("console", lambda message: errors.append(message.text) if message.type == "error" else None)
    page.add_init_script(HOST)
    page.goto(PANEL.as_uri())

    assert page.title() == "plugin-palleteGen"
    assert page.evaluate("window.paletteCalls") == [["ready"]]
    assert page.locator(".brand-mark img").evaluate("(image) => image.complete && image.naturalWidth === 24")

    apply_palette_btn = page.get_by_role("button", name="Terapkan 1 Palet")
    apply_color_btn = page.get_by_role("button", name="Terapkan 1 Warna")
    expect(apply_palette_btn).to_be_disabled()
    expect(apply_color_btn).to_be_disabled()

    page.evaluate("window.PaletteCraft.receiveSelection({ status: 'selection_required', target: null, targets: [], revision: 1 })")
    expect(page.get_by_text("Pilih satu atau beberapa grup/komponen.")).to_be_visible()

    hostile_name = '<img src="x"> — ' + "Kabinet" * 8
    page.evaluate(
        "name => window.PaletteCraft.receiveSelection({ status: 'locked', target: { name }, targets: [{ id: '1', name, role: 'primary' }], revision: 2 })",
        hostile_name,
    )
    expect(page.locator("#target-name")).to_have_text(hostile_name)
    assert page.locator("#target-name img").count() == 0
    expect(apply_palette_btn).to_be_disabled()
    assert page.evaluate("document.documentElement.scrollWidth === window.innerWidth")

    page.evaluate(
        """window.PaletteCraft.receiveSelection({
            status: 'ready',
            count: 3,
            paintable_count: 3,
            summary: '3 pilihan (3 target) · 3 siap',
            role_preview: { primary: 1, secondary: 1, accent: 1, detail: 0, backing: 0, edging: 0 },
            families: [
              { family_id: 'family_1', label: 'Body', count: 1, role: 'primary', area_sq_m: 2.1 },
              { family_id: 'family_2', label: 'Kaki', count: 4, role: 'accent', area_sq_m: 1.2 }
            ],
            target: { id: '1', name: 'Kabinet Utama', kind: 'group' },
            targets: [
              { id: '1', name: 'Body', role: 'primary', area_sq_m: 2.1, thickness_mm: 18 },
              { id: '2', name: 'Pintu', role: 'secondary', area_sq_m: 1.0, thickness_mm: 18 },
              { id: '3', name: 'Handle', role: 'accent', area_sq_m: 0.1, thickness_mm: 15 }
            ],
            revision: 3
        })"""
    )
    expect(page.locator(".role-badge")).to_have_count(3)
    expect(apply_palette_btn).to_be_enabled()
    expect(apply_color_btn).to_be_enabled()

    presets = json.loads(CATALOG.read_text(encoding="utf-8"))
    prod = json.loads(PROD_CATALOG.read_text(encoding="utf-8"))
    page.evaluate("presets => window.PaletteCraft.receivePresets(presets)", presets)
    page.evaluate("prod => window.PaletteCraft.receiveProductionCatalog(prod)", prod)

    expect(page.locator(".preset-card")).to_have_count(len(presets))
    expect(page.get_by_role("radio")).to_have_count(len(presets) * 4)
    expect(page.locator(".preset-load-btn").first).to_be_in_viewport(ratio=1)
    if output:
        page.screenshot(path=output.with_stem(f"{output.stem}-opening-{width}x{height}"))

    chip_styles = page.locator(".preset-chip").evaluate_all(
        "chips => chips.map(chip => { const s = getComputedStyle(chip); return [s.color, s.backgroundColor]; })"
    )
    contrast = []
    for foreground, background in chip_styles:
        lower, upper = sorted((luminance(foreground), luminance(background)))
        contrast.append((upper + 0.05) / (lower + 0.05))
    assert min(contrast) >= 4.5, contrast

    # Load a preset into the 4-slot strip
    page.get_by_role("button", name="Muat palet Laguna").click()
    assert page.locator(".slot-hex").first.inner_text() == "#1E6261"

    # Lock slot 1 and swap slot 2
    page.locator(".slot-card").first.locator(".slot-lock-btn").click()
    expect(page.locator(".slot-card").first.locator(".slot-lock-btn")).to_have_attribute("aria-pressed", "true")
    page.locator(".slot-card").nth(1).locator(".slot-swap-btn").click()

    # Save generated colors, then wait for the persisted catalog from the host.
    page.get_by_role("tab", name="Generator").click()
    page.get_by_role("button", name="Acak Pintar", exact=True).click()
    generated = ["#FD4FB1", "#FEB0E8", "#00EF9F", "#01FEE1"]
    expected_colors = ["#1E6261", *generated[1:]]  # slot 1 remains locked
    page.evaluate("colors => window.PaletteCraft.receiveGeneratedPalette({ colors, source: 'Acak Pintar' })", generated)
    expect(page.locator(".slot-hex")).to_have_text(expected_colors)
    page.get_by_role("tab", name="Katalog").click()
    page.locator("#palette-options > summary").press("Enter")
    page.locator("#custom-preset-name").fill("Palet Uji")
    page.get_by_role("button", name="Simpan Palet").click()
    assert ["save_custom_preset", "Palet Uji", expected_colors] in page.evaluate("window.paletteCalls")
    custom = [{"name": "Palet Uji", "colors": expected_colors, "custom": True}]
    page.evaluate("custom => window.PaletteCraft.receiveCustomPresets(custom)", custom)

    first_card = page.locator("#preset-grid .preset-card").first
    expect(first_card.get_by_role("heading", name="Palet Uji")).to_be_visible()
    expect(first_card.locator(".preset-chip")).to_have_text(expected_colors)
    expect(page.locator("#preset-grid .preset-card")).to_have_count(len(presets) + 1)
    expect(page.get_by_role("radio")).to_have_count((len(presets) + 1) * 4)

    page.evaluate("window.PaletteCraft.receiveResult({ ok: true, message: 'Palet tersimpan', saved_preset_name: 'Palet Uji' })")
    expect(page.locator("#custom-preset-name")).to_have_value("")

    first_card.locator(".preset-chip").last.click()
    apply_color_btn.click()
    assert any(c[:3] == ["apply_solid", 3, expected_colors[-1]] for c in page.evaluate("window.paletteCalls"))
    page.evaluate("window.PaletteCraft.receiveResult({ ok: true, message: 'Warna diterapkan.' })")
    page.get_by_role("button", name="Muat palet Laguna").click()
    first_card.get_by_role("button", name="Muat palet Palet Uji").click()
    expect(page.locator(".slot-hex")).to_have_text(expected_colors)

    if width == 390 and scheme in ("light", "dark"):
        page.screenshot(path=str(output))

    # Apply full 4-slot palette
    apply_palette_btn.click()
    assert any(call[0] == "apply_palette" and call[1] == 3 for call in page.evaluate("window.paletteCalls"))
    page.evaluate("window.PaletteCraft.receiveResult({ ok: true, message: 'Palet diterapkan ke 3 target.' })")
    expect(page.get_by_role("status").filter(has_text="Palet diterapkan ke 3 target.")).to_be_visible()
    apply_palette_btn.click()
    page.evaluate("window.PaletteCraft.receiveResult({ ok: false, message: 'Buka kunci slot palet, lalu terapkan lagi.' })")
    expect(page.get_by_role("status").filter(has_text="Buka kunci slot palet")).to_be_visible()

    # Tab 2: Generator, Moodboard ROI/CIEDE2000 & Snapshots
    page.get_by_role("tab", name="Generator").click()
    page.get_by_role("button", name="Buat", exact=True).click()
    page.get_by_role("button", name="Acak Pintar", exact=True).click()
    page.locator(".snapshot-row").first.get_by_role("button", name="Simpan").click()
    assert any(call[0] == "generate_harmony" for call in page.evaluate("window.paletteCalls"))
    assert any(call[0] == "smart_random" for call in page.evaluate("window.paletteCalls"))
    assert any(call[0] == "snapshot_action" and call[1] == "save" for call in page.evaluate("window.paletteCalls"))

    with tempfile.TemporaryDirectory() as tmpdir:
        mb_file = Path(tmpdir) / "moodboard.png"
        write_test_moodboard_png(mb_file)
        page.locator(".slot-card").first.locator(".slot-lock-btn").click()  # unlock slot 1
        page.locator("#moodboard-input").set_input_files(str(mb_file))
        expect(page.locator("#moodboard-stage")).to_be_visible()
        expect(page.locator("#moodboard-candidates .mb-chip")).to_have_count(4)
        cand_hexes = page.locator("#moodboard-candidates .mb-chip").all_inner_texts()
        assert "#FFFFFF" not in cand_hexes, cand_hexes
        expect(page.locator("#moodboard-matches .mb-match-item")).to_have_count(3)
        expect(page.locator("#moodboard-matches")).to_contain_text("ΔE00")

        # Click candidate chip and verify slot 1 updates
        page.locator("#moodboard-candidates .mb-chip").first.click()
        assert page.locator(".slot-hex").first.inner_text() == cand_hexes[0]

        # Click on moodboard canvas (top-left orange quadrant ~30% x 30%) to sample ROI
        canvas_el = page.locator("#moodboard-canvas")
        canvas_el.scroll_into_view_if_needed()
        box = canvas_el.bounding_box()
        assert box is not None
        canvas_el.click(position={"x": box["width"] * 0.30, "y": box["height"] * 0.30})
        expect(page.locator("#mb-roi-status")).to_contain_text("#F7971E")
        assert page.locator(".slot-hex").first.inner_text() == "#F7971E"

        # Apply nearest workshop match
        page.locator("#moodboard-matches .mb-match-item").first.get_by_role("button", name="Pakai").click()

    # Tab 3: Serat & Produksi
    page.get_by_role("tab", name="Serat & Produksi").click()
    page.locator("#gen-tex-pattern").select_option("wood_grain")
    page.locator("#btn-gen-texture").click()
    page.get_by_role("button", name="Putar Serat 90°").click()
    page.locator("#prod-filter-bar").get_by_role("button", name="HPL").click()
    expect(page.locator(".prod-item")).to_have_count(3)
    page.locator(".prod-item").first.get_by_role("button", name="Pakai").click()
    page.get_by_role("button", name="Ekspor PNG").click()
    page.get_by_role("button", name="Ekspor HTML").click()
    page.get_by_role("button", name="Bersihkan Material Tak Terpakai").click()
    calls = page.evaluate("window.paletteCalls")
    assert any(c[0] == "generate_slot_texture" and c[2] == "wood_grain" for c in calls)
    assert any(c[0] == "grain_action" and c[2] == "flip_grain_90" for c in calls)
    assert any(c[0] == "export_spec_png" and c[1] == "data:image/png;base64," for c in calls)
    assert any(c[0] == "export_spec_html" for c in calls)
    assert any(c[0] == "purge_unused_materials" for c in calls)

    # Test mapping options drawer & rotate slots button
    page.get_by_role("tab", name="Katalog").click()
    if not page.locator("#palette-options").evaluate("details => details.open"):
        page.locator("#palette-options > summary").press("Enter")
    mapping_summary = page.locator("#mapping-details summary")
    mapping_summary.scroll_into_view_if_needed()
    mapping_summary.click()
    expect(page.locator("#family-mapping-list .family-row")).to_have_count(2)
    page.locator("#mapping-mode").select_option("area_only")
    page.locator("#opt-detect-special").uncheck()
    page.locator("#btn-rotate-slots").click()
    calls_after_map = page.evaluate("window.paletteCalls")
    assert any(c[0] == "update_mapping_options" and c[1].get("mode") == "area_only" for c in calls_after_map)

    # Tab 4: Pratinjau
    page.get_by_role("tab", name="Pratinjau").click()
    page.locator("#kelvin-select").select_option("3000")
    assert page.locator("#preview-stage").get_attribute("data-kelvin") == "3000"
    page.locator("#grayscale-toggle").check()
    expect(page.locator("#preview-stage")).to_have_class(re.compile(r"is-grayscale"))

    assert apply_palette_btn.evaluate("(element) => element.getBoundingClientRect().bottom <= window.innerHeight")
    assert page.evaluate("document.documentElement.scrollWidth === window.innerWidth")
    assert page.evaluate("document.documentElement.scrollHeight === window.innerHeight")

    # Reopening the panel restores the saved card even if it arrives before the built-ins.
    page.reload()
    page.evaluate("custom => window.PaletteCraft.receiveCustomPresets(custom)", custom)
    page.evaluate("presets => window.PaletteCraft.receivePresets(presets)", presets)
    expect(first_card.get_by_role("heading", name="Palet Uji")).to_be_visible()
    expect(first_card.locator(".preset-chip")).to_have_text(expected_colors)
    first_card.get_by_role("button", name="Hapus palet Palet Uji").click()
    assert ["delete_custom_preset", "Palet Uji"] in page.evaluate("window.paletteCalls")
    page.evaluate("window.PaletteCraft.receiveCustomPresets([])")
    expect(page.get_by_role("heading", name="Palet Uji")).to_have_count(0)
    expect(page.locator("#preset-grid .preset-card")).to_have_count(len(presets))
    expect(page.get_by_role("button", name=re.compile("^Hapus palet "))).to_have_count(0)
    page.locator("#palette-options > summary").press("Enter")
    page.locator("#custom-preset-name").fill("Uji Simpan Gagal")
    page.get_by_role("button", name="Simpan Palet").click()
    page.evaluate("window.PaletteCraft.receiveResult({ ok: false, message: 'Penyimpanan gagal' })")
    expect(page.locator("#custom-preset-name")).to_have_value("Uji Simpan Gagal")

    assert not errors, errors
    context.close()
    print(f"PANEL_VERIFIED {width}x{height} {scheme} · {len(presets)} presets, 4 tabs, contrast {min(contrast):.2f}:1, slots, generator, grain, export, preview")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--browser", required=True, type=Path)
    parser.add_argument("--screenshot", type=Path, default=ROOT / ".artifacts" / "palleteGen-katalog.png")
    args = parser.parse_args()
    args.screenshot.parent.mkdir(parents=True, exist_ok=True)

    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(executable_path=str(args.browser))
        try:
            print(f"Chromium {browser.version}")
            for scheme in ("light", "dark"):
                output = args.screenshot
                if scheme == "dark":
                    output = output.with_stem(f"{output.stem}-dark")
                for width, height in ((340, 460), (390, 640)):
                    smoke(browser, width, height, scheme, output)
        finally:
            browser.close()


if __name__ == "__main__":
    main()
