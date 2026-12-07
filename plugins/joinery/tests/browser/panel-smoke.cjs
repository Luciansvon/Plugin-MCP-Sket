"use strict";

const assert = require("node:assert/strict");
const { mkdir, writeFile } = require("node:fs/promises");
const { resolve } = require("node:path");
const { pathToFileURL } = require("node:url");
const { chromium } = require(process.env.JOINERY_PLAYWRIGHT || "playwright");

const project = resolve(__dirname, "../..");
const panelUrl = pathToFileURL(resolve(project, "src/joinery_studio/ui/web/index.html")).href;
const evidence = resolve(project, ".artifacts/panel/0.2.1");
const checks = [];

function installViewportFixture() {
  const empty = {
    phase: "idle",
    status: "idle",
    host: null,
    guest: null,
    gap_mm: null,
    tolerance_mm: 1,
    detail: null,
    active: false,
    can_swap: false,
    can_reset: false
  };
  let state = { ...empty };
  let apparentGap = 0;
  const calls = [];

  function render(change) {
    state = { ...state, ...change };
    window.joineryStudio.render(state);
  }

  window.viewportFixture = {
    calls,
    pick(name) {
      if (state.phase === "pick_host") {
        render({ phase: "pick_guest", host: name, can_reset: true });
      } else if (state.phase === "pick_guest") {
        render({ phase: "review", guest: name, status: "contact", gap_mm: 0, can_swap: true });
      }
    },
    result(status, gap, detail = null) {
      apparentGap = gap;
      render({ status, gap_mm: gap, detail });
    }
  };

  window.sketchup = {
    panel_ready() {
      calls.push(["panel_ready"]);
      render(empty);
    },
    start_pick() {
      calls.push(["start_pick"]);
      apparentGap = 0;
      render({ ...empty, phase: "pick_host", active: true, tolerance_mm: state.tolerance_mm });
    },
    swap_roles() {
      calls.push(["swap_roles"]);
      render({ host: state.guest, guest: state.host });
    },
    reset_pick() {
      calls.push(["reset_pick"]);
      apparentGap = 0;
      render({ ...empty, phase: "pick_host", active: true, tolerance_mm: state.tolerance_mm });
    },
    set_gap_tolerance_mm(value) {
      calls.push(["set_gap_tolerance_mm", value]);
      const update = { tolerance_mm: value };
      if (apparentGap > 0) {
        update.status = apparentGap > value ? "separated" : "gap";
        update.gap_mm = update.status === "gap" ? apparentGap : null;
      }
      render(update);
    }
  };
}

async function visibleWithinPanel(page) {
  return page.evaluate(() => {
    const button = document.querySelector("#start-pick").getBoundingClientRect();
    return {
      scrollWidth: document.documentElement.scrollWidth,
      viewportWidth: innerWidth,
      buttonVisible: button.top >= 0 && button.bottom <= innerHeight + 1,
      height: document.documentElement.scrollHeight
    };
  });
}

async function verify() {
  await mkdir(evidence, { recursive: true });
  const browser = await chromium.launch({
    headless: true,
    executablePath: process.env.JOINERY_CHROMIUM || undefined,
    channel: process.env.JOINERY_CHROMIUM ? undefined : "chromium"
  });
  const errors = [];
  const remoteRequests = [];

  try {
    const page = await browser.newPage({
      viewport: { width: 330, height: 540 },
      deviceScaleFactor: 2,
      colorScheme: "light",
      offline: true
    });
    const get = (id) => page.locator("#" + id);
    const calls = () => page.evaluate(() => window.viewportFixture.calls);
    const focusedId = () => page.evaluate(() => document.activeElement.id);
    page.on("pageerror", (error) => errors.push(error.message));
    page.on("console", (message) => {
      if (message.type() === "error") errors.push(message.text());
    });
    page.on("request", (request) => {
      if (request.url().startsWith("http")) remoteRequests.push(request.url());
    });
    await page.addInitScript(installViewportFixture);
    await page.goto(panelUrl);
    assert.deepEqual(await calls(), [["panel_ready"]]);
    assert.equal(await get("pick-count").innerText(), "0 dari 2");
    assert.equal(await get("reset-pick").isDisabled(), true);
    assert.equal(await get("swap-roles").isDisabled(), true);
    await page.screenshot({ path: resolve(evidence, "panel-siap-330.png") });

    await page.keyboard.press("Tab");
    assert.equal(await page.evaluate(() => document.activeElement.parentElement.id), "contact-options");
    await page.keyboard.press("Tab");
    assert.equal(await focusedId(), "start-pick");
    assert.equal(await get("start-pick").evaluate((button) => getComputedStyle(button).outlineWidth), "2px");
    await page.keyboard.press("Enter");
    assert.equal(await get("host-row").getAttribute("aria-current"), "step");
    assert.equal(await get("start-pick").getAttribute("aria-disabled"), "true");
    assert.equal(await focusedId(), "start-pick");
    await page.keyboard.press("Enter");
    assert.deepEqual(await calls(), [["panel_ready"], ["start_pick"]]);
    checks.push("panel_ready sekali; Tab dan Enter memulai pemilihan, fokus terlihat, pemilihan aktif tidak memicu ulang.");

    const host = "Rangka samping";
    const guest = "Ambang depan";
    await page.evaluate((name) => window.viewportFixture.pick(name), host);
    assert.equal(await get("pick-count").innerText(), "1 dari 2");
    assert.equal(await get("host-name").innerText(), host);
    assert.equal(await get("guest-row").getAttribute("aria-current"), "step");
    await page.evaluate((name) => window.viewportFixture.pick(name), guest);
    assert.equal(await get("pick-count").innerText(), "2 dari 2");
    assert.equal(await get("result-heading").innerText(), "Kontak bidang");
    assert.equal(await get("gap-reading").innerText(), "0,00 mm");
    assert.equal(await get("pick-label").innerText(), "Pilih ulang");
    assert.equal(await get("start-pick").getAttribute("aria-disabled"), "false");
    await get("start-pick").blur();
    await page.screenshot({ path: resolve(evidence, "panel-kontak-330.png") });
    checks.push("Dua klik model simulasi memilih penerima dan pasangan, menghasilkan Kontak bidang serta 0,00 mm.");

    await get("swap-roles").focus();
    await page.keyboard.press("Space");
    assert.equal(await get("host-name").innerText(), guest);
    assert.equal(await get("guest-name").innerText(), host);
    assert.deepEqual((await calls()).at(-1), ["swap_roles"]);

    await page.evaluate(() => window.viewportFixture.result("gap", .24));
    assert.equal(await get("result-heading").innerText(), "Celah kecil");
    assert.equal(await get("gap-reading").innerText(), "0,24 mm");
    await get("contact-options").locator("summary").click();
    await get("gap-tolerance").focus();
    await page.keyboard.press("ArrowLeft");
    assert.equal(await get("tolerance-value").textContent(), "0,95 mm");
    assert.equal(await get("gap-tolerance").getAttribute("aria-valuetext"), "0,95 mm");
    assert.deepEqual((await calls()).at(-1), ["set_gap_tolerance_mm", .95]);
    await page.keyboard.press("Home");
    assert.deepEqual((await calls()).at(-1), ["set_gap_tolerance_mm", 0]);
    assert.equal(await get("result-heading").innerText(), "Terpisah");
    assert.equal(await get("gap-reading").isHidden(), true);
    await page.keyboard.press("End");
    assert.deepEqual((await calls()).at(-1), ["set_gap_tolerance_mm", 1]);
    assert.equal(await get("result-heading").innerText(), "Celah kecil");
    checks.push("Space menukar peran; keyboard mengirim toleransi bernilai angka 0,95, 0 dan 1, dengan status hasil diperbarui.");

    await get("gap-tolerance").blur();
    await page.emulateMedia({ colorScheme: "dark", reducedMotion: "reduce" });
    assert.equal(await get("start-pick").evaluate((button) => getComputedStyle(button).transitionProperty), "none");
    await page.screenshot({ path: resolve(evidence, "panel-celah-gelap-330.png"), animations: "disabled" });

    for (const [status, title, detail] of [
      ["edge_contact", "Kontak tepi", "Sejajarkan"],
      ["overlap", "Tumpang tindih", "Geser"],
      ["separated", "Terpisah", "Dekatkan"],
      ["unsupported", "Bidang belum didukung", "Pilih bidang luar yang datar."]
    ]) {
      await page.evaluate(([value, message]) => window.viewportFixture.result(value, null, message),
        [status, status === "unsupported" ? detail : null]);
      assert.equal(await get("result-heading").innerText(), title);
      assert.equal((await get("result-detail").innerText()).startsWith(detail), true);
      assert.equal(await get("gap-reading").isHidden(), true);
    }
    checks.push("Kontak tepi, tumpang tindih, terpisah dan bidang yang belum didukung memiliki petunjuk; pesan Ruby tampil.");

    await get("reset-pick").focus();
    await page.keyboard.press("Enter");
    assert.deepEqual((await calls()).at(-1), ["reset_pick"]);
    assert.equal(await get("pick-count").innerText(), "0 dari 2");
    assert.equal(await get("host-row").getAttribute("aria-current"), "step");
    assert.equal(await focusedId(), "start-pick");
    const literalName = "<b>Rangka & depan</b> " + "panjang ".repeat(20);
    await page.evaluate((name) => window.viewportFixture.pick(name), literalName);
    assert.equal(await get("host-name").textContent(), literalName);
    assert.equal(await get("host-name").getAttribute("title"), literalName);
    assert.equal(await get("host-name").locator("b").count(), 0);
    await page.evaluate(() => window.viewportFixture.result("unsupported", null,
      "Objek ini sudah dipilih. Klik grup atau komponen lain."));
    assert.equal(await get("result-heading").innerText(), "Klik pasangan di model");
    assert.equal((await get("result-detail").innerText()).startsWith("Objek ini sudah dipilih"), true);
    await page.evaluate(() => window.viewportFixture.result("idle", null));
    checks.push("Reset memulai dari penerima dan mempertahankan fokus; nama part tetap teks, salah pilih memberi petunjuk.");

    for (const [width, height] of [[300, 520], [330, 540], [375, 580], [330, 400]]) {
      await page.setViewportSize({ width, height });
      const dimensions = await visibleWithinPanel(page);
      assert.equal(dimensions.scrollWidth, dimensions.viewportWidth);
      assert.equal(dimensions.buttonVisible, true);
      if (height >= 520) assert.ok(dimensions.height <= height + 1, JSON.stringify(dimensions));
      checks.push(width + "×" + height + " px: tombol utama terlihat dan panel tidak bergulir horizontal.");
    }

    const standalone = await browser.newPage({ offline: true });
    standalone.on("pageerror", (error) => errors.push(error.message));
    await standalone.goto(panelUrl);
    assert.equal(await standalone.locator("#start-pick").getAttribute("aria-disabled"), "true");
    assert.equal(await standalone.locator("#result-detail").innerText(),
      "Buka Joinery Studio dari menu Ekstensi SketchUp.");

    assert.deepEqual(errors, []);
    assert.deepEqual(remoteRequests, []);
    checks.push("Tema terang dan gelap, kurangi gerakan, 0 galat JavaScript/console, 0 permintaan HTTP/HTTPS.");
    return { chromium: browser.version(), checks };
  } finally {
    await browser.close();
  }
}

verify().then(async (result) => {
  await writeFile(resolve(evidence, "browser-smoke.json"), JSON.stringify(result, null, 2) + "\n");
  console.log(JSON.stringify(result, null, 2));
}).catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
