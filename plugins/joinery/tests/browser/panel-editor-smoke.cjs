"use strict";

const assert = require("node:assert/strict");
const { execFileSync } = require("node:child_process");
const { mkdir, writeFile } = require("node:fs/promises");
const { resolve } = require("node:path");
const { pathToFileURL } = require("node:url");
const { chromium } = require(process.env.JOINERY_PLAYWRIGHT || "playwright");

const project = resolve(__dirname, "../..");
const panelUrl = pathToFileURL(resolve(project, "src/joinery_studio/ui/web/index.html")).href;
const evidence = resolve(project, ".artifacts/panel/0.2.1");
const checks = [];

function readControllerContract() {
  const script = `
    module Sketchup
      class ModelObserver; end
    end
    require 'joinery_studio/ui/dialog_controller'
    class CallbackRecorder
      attr_reader :names
      def initialize; @names = []; end
      def add_action_callback(name); @names << name; end
      def set_on_closed; end
    end
    joinery = Bima::JoineryStudio
    recorder = CallbackRecorder.new
    joinery::DialogController.new.send(:bind_callbacks, recorder)
    session = joinery::JointSession.new
    initial = session.state(nil, nil)
    draft = joinery::JointSession.new
    selected = { id: 'mitred', label: 'Pakai mitre', kind: 'mortise_tenon',
                 variant: 'mitred', params: { 'depth_mm' => 12.0 } }
    draft.instance_variable_set(:@spec, { suggestions: [selected] })
    draft.use_suggestion('mitred')
    unless draft.preset == { 'kind' => 'mortise_tenon', 'variant' => 'mitred', 'params' => { 'depth_mm' => 12.0 } }
      raise 'Suggestion did not replace the Ruby draft'
    end
    begin
      draft.use_suggestion('mitred')
      raise 'Stale suggestion was accepted'
    rescue ArgumentError
      # The selected suggestion is consumed before the draft is previewed again.
    end
    variants = initial.fetch(:types).to_h do |kind, ids|
      [kind, ids.to_h do |variant|
        session.choose(kind, variant)
        variant_state = session.state(nil, nil)
        names = variant_state.fetch(:parameter_names)
        choices = variant_state.fetch(:parameter_choices)
        names.each { |name| session.parameter(name, choices.fetch(name, [1]).first) }
        [variant, { parameter_names: names, parameter_choices: choices, diagram: variant_state.fetch(:diagram) }]
      end]
    end
    puts JSON.generate(initial: initial, variants: variants, callbacks: recorder.names)
  `;
  return JSON.parse(execFileSync(process.env.JOINERY_RUBY || "ruby", ["-I", "src", "-e", script], {
    cwd: project, encoding: "utf8"
  }));
}

function installEditorFixture(contract) {
  const idle = {
    phase: "idle", status: "idle", host: null, guest: null, gap_mm: null,
    tolerance_mm: 1, active: false, can_reset: false, can_swap: false
  };
  const pair = {
    phase: "review", status: "contact", host: "Tiang kiri", guest: "Rel depan", gap_mm: 0,
    active: true, can_reset: true, can_swap: true
  };
  const defaults = {
    width_mm: 10, height_mm: 25, depth_mm: 20, offset_mm: 0, alignment: "centered",
    cheek_clearance_mm: .15, edge_clearance_mm: .2, end_clearance_mm: 2, chamfer_mm: 1.5,
    corner_profile: "square", tool_diameter_mm: 8
  };
  const repairs = {
    mitred: { id: "mitred", label: "Pakai mitre 45°", variant: "mitred", params: { depth_mm: 18, mitre_side: "back" } },
    shorten: { id: "shorten", label: "Pendekkan kedalaman ke 12 mm", variant: "blind", params: { depth_mm: 12 } }
  };
  const calls = [];
  let handled = 0;
  let state = { ...idle, joint: {
    ...contract.initial, params: { ...defaults }, presets: [{ id: "hardwood", label: "Kayu keras" }]
  } };

  function render(change = {}, jointChange = {}) {
    state = { ...state, ...change, joint: { ...state.joint, ...jointChange } };
    const packet = { ...state.joint.diagram, source: state.phase === "review" ? "model" : "example" };
    window.joineryStudio.render({ ...state, joint: { ...state.joint, diagram: packet } });
  }

  function respond(name, action) {
    return (...args) => {
      calls.push([name, ...args]);
      setTimeout(() => {
        action(...args);
        handled++;
      }, 0);
    };
  }

  function checked(params, instancing = state.joint.instancing) {
    const warnings = [];
    if (params.depth_mm > 30) {
      warnings.push({ severity: "critical", code: "back_wall", text: "Dinding belakang habis. Kurangi kedalaman." });
    }
    if (instancing.host_count > 1 && instancing.choice === "reject") {
      warnings.push({ severity: "critical", code: "shared_definition", text: "Pilih perlakuan untuk definisi bersama." });
    }
    return { params, instancing, warnings, suggestions: [], can_apply: warnings.length === 0 && state.phase === "review" };
  }

  function recordStatus(id, status) {
    return state.joint.records.map((record) => record.id === id ? { ...record, status } : record);
  }

  window.editorFixture = {
    calls,
    get handled() { return handled; },
    pick(name) {
      if (state.phase === "pick_host") {
        render({ phase: "pick_guest", host: name, can_reset: true });
      } else if (state.phase === "pick_guest") {
        render({ ...pair, host: state.host, guest: name }, {
          can_apply: true, instancing: { host_count: 1, guest_count: 1, choice: "reject" }
        });
      }
    },
    unit(display_unit) { render({}, { display_unit }); },
    shared() {
      render({}, checked(state.joint.params, { host_count: 4, guest_count: 1, choice: "reject" }));
    },
    addRecords() {
      render({}, { records: [
        ...state.joint.records,
        { id: "joint-02", label: "Tiang kanan / Rel depan", status: "stale" },
        { id: "joint-03", label: "Bagian terhapus", status: "missing" }
      ] });
    },
    stale(id) { render({}, { records: recordStatus(id, "stale") }); },
    advisory() {
      render({}, { warnings: [{ severity: "warning", code: "thin_cheek", text: "Pipi mortise tipis." }] });
    },
    geometryError() {
      render({}, { params: { depth_mm: -1 }, can_apply: false,
        warnings: [{ severity: "critical", code: "geometry", text: "Kedalaman harus positif." }] });
    },
    collision(ids) {
      render({}, { can_apply: false,
        warnings: [{ severity: "critical", code: "mortise_collision", text: "Potongan bertabrakan dengan sambungan tersimpan." }],
        suggestions: ids.map((id) => ({ id, label: repairs[id].label })) });
    },
    scaled(can_normalize) {
      render({}, { scale: { scaled: true, can_normalize }, message: null });
    }
  };

  window.sketchup = {
    panel_ready: respond("panel_ready", () => render()),
    start_pick: respond("start_pick", () => render({ ...idle, phase: "pick_host", active: true }, {
      editing: false, record_id: null, can_apply: false, message: null
    })),
    swap_roles: respond("swap_roles", () => render({ host: state.guest, guest: state.host })),
    reset_pick: respond("reset_pick", () => render({ ...idle, phase: "pick_host", active: true }, {
      editing: false, record_id: null, can_apply: false, message: null
    })),
    set_gap_tolerance_mm: respond("set_gap_tolerance_mm", (tolerance_mm) => render({ tolerance_mm })),
    set_joint_type: respond("set_joint_type", (kind, variant) => {
      const spec = contract.variants[kind][variant];
      const params = { ...defaults, alignment: spec.parameter_choices.alignment?.[0] };
      const overlap = ["half_lap", "bridle_joint", "finger_joint", "dovetail"].includes(kind) || variant === "angled";
      const contact = state.phase === "review" ? { status: overlap ? "overlap" : "contact", gap_mm: overlap ? null : 0 } : {};
      render(contact, {
        kind, variant, ...spec, ...checked(params)
      });
    }),
    set_joint_parameter: respond("set_joint_parameter", (name, value) => {
      render({}, checked({ ...defaults, ...state.joint.params, [name]: value }));
    }),
    use_joint_suggestion: respond("use_joint_suggestion", (id) => {
      if (!state.joint.suggestions.some((item) => item.id === id)) throw new Error("Stale correction callback");
      const { variant, params } = repairs[id];
      const kind = "mortise_tenon";
      render({}, { kind, variant, ...contract.variants[kind][variant], ...checked({ ...defaults, ...params }) });
    }),
    normalize_part_scale: respond("normalize_part_scale", () => {
      if (!state.joint.scale.can_normalize || state.joint.editing) throw new Error("Ineligible normalization callback");
      render({}, { scale: { scaled: false, can_normalize: false }, message: "Skala part sudah dinormalkan." });
    }),
    toggle_xray: respond("toggle_xray", () => render({}, { xray: !state.joint.xray })),
    toggle_exploded: respond("toggle_exploded", () => render({}, { exploded: !state.joint.exploded })),
    set_instancing: respond("set_instancing", (choice) => {
      render({}, checked(state.joint.params, { ...state.joint.instancing, choice }));
    }),
    apply_joint: respond("apply_joint", () => {
      if (!state.joint.can_apply) throw new Error("Apply reached a blocked fixture state");
      const record_id = state.joint.record_id || "joint-01";
      const updated = { id: record_id, label: "Tiang kiri / Rel depan", status: "synced" };
      const records = [...state.joint.records.filter(({ id }) => id !== record_id), updated];
      render({ ...idle, phase: "pick_host", active: true }, {
        editing: false, record_id: null, can_apply: false, records, can_export_dxf: true,
        message: "Sambungan tersimpan."
      });
    }),
    edit_joint: respond("edit_joint", (record_id) => render(pair, {
      editing: true, record_id, can_apply: true, warnings: [], message: null
    })),
    sync_joint: respond("sync_joint", (id) => render({}, { records: recordStatus(id, "synced") })),
    sync_all_joints: respond("sync_all_joints", () => render({}, { records: state.joint.records.map((record) =>
      record.status === "stale" ? { ...record, status: "synced" } : record) })),
    load_preset: respond("load_preset", () => render({}, { message: "Preset dimuat." })),
    save_preset: respond("save_preset", (label) => render({}, {
      presets: [...state.joint.presets, { id: "custom-preset", label }], message: "Preset tersimpan."
    })),
    import_presets: respond("import_presets", () => render({}, { message: "Preset diimpor." })),
    export_presets: respond("export_presets", () => render({}, { message: "Preset diekspor." })),
    export_dxf: respond("export_dxf", () => render({}, { message: "DXF diekspor." }))
  };
}

async function verify() {
  await mkdir(evidence, { recursive: true });
  const contract = readControllerContract();
  const browser = await chromium.launch({
    headless: true, executablePath: process.env.JOINERY_CHROMIUM || undefined,
    channel: process.env.JOINERY_CHROMIUM ? undefined : "chromium"
  });
  const errors = [];
  const requests = [];

  try {
    const page = await browser.newPage({
      viewport: { width: 330, height: 540 }, colorScheme: "light", deviceScaleFactor: 2, offline: true
    });
    page.on("pageerror", (error) => errors.push(error.message));
    page.on("console", (message) => { if (message.type() === "error") errors.push(message.text()); });
    page.on("request", (request) => { if (request.url().startsWith("http")) requests.push(request.url()); });
    await page.addInitScript(installEditorFixture, contract);
    await page.goto(panelUrl);

    const get = (id) => page.locator("#" + id);
    const family = get("joint-kind");
    const familyCurrent = () => family.inputValue();
    const drawn = (id) => page.waitForFunction((expected) => document.getElementById("contact-diagram").dataset.joint === expected, id);
    const field = (name) => page.locator(`[data-number="${name}"]`);
    const option = (name) => page.locator(`[data-option="${name}"]`);
    const number = async (name, value) => {
      await field(name).fill(value);
      await field(name).press("Enter");
    };
    const lastCall = async (...expected) => {
      await page.waitForFunction((args) => {
        const { calls, handled } = window.editorFixture;
        return handled === calls.length && JSON.stringify(calls.at(-1)) === JSON.stringify(args);
      }, expected);
    };
    const text = async (id, expected) => {
      await page.waitForFunction(([key, value]) => document.getElementById(key).textContent === value, [id, expected]);
    };
    const screenshot = (name) => page.screenshot({ path: resolve(evidence, name), animations: "disabled" });
    const apply = get("apply-joint");
    const focusId = () => page.evaluate(() => document.activeElement.id);

    await lastCall("panel_ready");
    assert.deepEqual(await page.evaluate(() => Object.keys(window.sketchup).sort()), contract.callbacks.sort());
    assert.equal(await get("joint-editor").isHidden(), true);
    await drawn("mortise_tenon/blind");
    assert.equal(await get("contact-diagram").getAttribute("data-source"), "example");
    assert.deepEqual(await family.locator("option").evaluateAll((options) => options.map(({ value }) => value)),
      Object.keys(contract.initial.types));
    assert.equal(await get("parts-section").isHidden(), true);
    assert.equal(await get("contact-status").isHidden(), true);
    assert.equal(await get("pick-label").textContent(), "Pilih 2 komponen");
    await page.setViewportSize({ width: 344, height: 568 });
    await screenshot("opening-344x568.png");
    await page.setViewportSize({ width: 304, height: 350 });
    await screenshot("opening-304x350.png");
    await page.setViewportSize({ width: 330, height: 540 });
    await family.press("ArrowDown");
    await lastCall("set_joint_type", "half_lap", "corner");
    await drawn("half_lap/corner");
    assert.equal(await get("result-detail").isHidden(), true);

    const illustrations = new Set();
    await get("joint-guide").locator("summary").click();
    for (const [id, variants] of Object.entries(contract.initial.types)) {
      if (await familyCurrent() !== id) await family.selectOption(id);
      await drawn(`${id}/${variants[0]}`);
      for (const subtype of variants) {
        if (await get("joint-variant").inputValue() !== subtype) await get("joint-variant").selectOption(subtype);
        await drawn(`${id}/${subtype}`);
        const graphic = await get("contact-diagram").evaluate((element) => {
          const pixels = element.getContext("2d").getImageData(0, 0, element.width, element.height).data;
          let visible = 0;
          for (let index = 3; index < pixels.length; index += 4) if (pixels[index]) visible++;
          return { visible, image: element.toDataURL() };
        });
        assert.ok(graphic.visible > 800, `${id}/${subtype} is blank`);
        assert.notEqual((await get("guide-host").innerText()).trim(), "");
        assert.notEqual((await get("guide-guest").innerText()).trim(), "");
        assert.notEqual((await get("guide-note").innerText()).trim(), "");
        illustrations.add(graphic.image);
        if (subtype === variants[0]) await screenshot(`contoh-${id}.png`);
      }
    }
    assert.equal(illustrations.size, 24);
    assert.equal(await get("pick-count").innerText(), "0 dari 2");
    assert.equal(await apply.isHidden(), true);
    await family.selectOption("mortise_tenon");
    await drawn("mortise_tenon/blind");
    await get("joint-guide").locator("summary").click();
    checks.push("Semua 24 skema berbeda dan panduan per varian bisa dibuka sebelum memilih part. Pemilih jenis bernama mendukung keyboard.");

    await get("start-pick").press("Enter");
    await get("host-row").waitFor({ state: "visible" });
    await text("result-heading", "Klik penerima di model");
    await page.evaluate(() => {
      window.editorFixture.pick("Tiang kiri");
      window.editorFixture.pick("Rel depan");
    });
    await text("result-heading", "Kontak bidang");
    assert.equal(await familyCurrent(), "mortise_tenon");
    assert.equal(await get("contact-diagram").getAttribute("data-source"), "model");
    assert.equal(await get("joint-variant").inputValue(), "blind");
    assert.equal(await field("depth_mm").inputValue(), "20");
    assert.equal(await apply.getAttribute("aria-disabled"), "false");
    assert.equal(await focusId(), "apply-joint");
    await apply.blur();
    await screenshot("editor-review-330x540.png");
    checks.push("Dua pemilihan menampilkan editor Blind, dimensi awal, kontak, dan aksi Terapkan.");

    await family.press("Tab");
    assert.equal(await focusId(), "joint-variant");
    await get("joint-variant").press("ArrowDown");
    await lastCall("set_joint_type", "mortise_tenon", "through");
    await family.selectOption("half_lap");
    await lastCall("set_joint_type", "half_lap", "corner");
    await text("result-heading", "Bidang bertumpang tindih");
    assert.equal(await get("joint-variant").inputValue(), "corner");
    assert.deepEqual(await get("joint-variant").locator("option").evaluateAll((options) => options.map(({ value }) => value)),
      contract.initial.types.half_lap);
    assert.equal(await field("width_mm").isHidden(), true);
    await family.selectOption("dado_rabbet");
    await lastCall("set_joint_type", "dado_rabbet", "through");
    await get("joint-variant").selectOption("stopped");
    await lastCall("set_joint_type", "dado_rabbet", "stopped");
    const settings = page.locator(".editor-settings summary");
    await settings.click();
    await number("stop_mm", "12");
    await lastCall("set_joint_parameter", "stop_mm", 12);
    await option("stop_side").selectOption("both");
    await lastCall("set_joint_parameter", "stop_side", "both");
    await get("joint-variant").selectOption("rabbet");
    await lastCall("set_joint_type", "dado_rabbet", "rabbet");
    assert.equal(await option("alignment").locator("option[value='custom']").isDisabled(), true);
    await family.selectOption("dowel_domino");
    await lastCall("set_joint_type", "dowel_domino", "dowel");
    await number("guest_depth_mm", "15");
    await lastCall("set_joint_parameter", "guest_depth_mm", 15);
    assert.equal(await field("offset_mm").isVisible(), true);
    await family.selectOption("dovetail");
    await lastCall("set_joint_type", "dovetail", "through");
    await page.evaluate(() => window.editorFixture.unit("in"));
    await number("angle_deg", "9,5");
    await lastCall("set_joint_parameter", "angle_deg", 9.5);
    assert.equal(await page.locator('[data-field="angle_deg"] .unit').innerText(), "°");
    await page.evaluate(() => window.editorFixture.unit("mm"));
    await settings.click();
    await family.selectOption("mortise_tenon");
    await lastCall("set_joint_type", "mortise_tenon", "blind");
    checks.push("Callback, jenis, nama parameter, dan pilihan dicek terhadap controller dan katalog Ruby. Tab serta ArrowDown mengubah varian. Kontrol Half-Lap, Stopped Dado, Rabbet, Dowel, dan Dovetail mengikuti pilihan masing-masing.");

    await page.evaluate(() => window.editorFixture.geometryError());
    assert.equal(await field("width_mm").isVisible(), true);
    assert.equal(await field("width_mm").inputValue(), "");
    assert.equal(await field("depth_mm").inputValue(), "-1");

    await number("depth_mm", "24,5");
    await lastCall("set_joint_parameter", "depth_mm", 24.5);
    assert.equal(await field("depth_mm").inputValue(), "24,5");
    await field("depth_mm").fill("abc");
    await field("depth_mm").press("Tab");
    assert.equal(await field("depth_mm").getAttribute("aria-invalid"), "true");
    await text("action-message", "Periksa isian kedalaman.");
    assert.equal(await apply.getAttribute("aria-disabled"), "true");
    await field("depth_mm").press("Escape");
    assert.equal(await field("depth_mm").inputValue(), "24,5");
    assert.equal(await field("depth_mm").getAttribute("aria-invalid"), null);
    await lastCall("set_joint_parameter", "depth_mm", 24.5);

    await page.evaluate(() => window.editorFixture.unit("cm"));
    assert.equal(await field("width_mm").inputValue(), "1");
    await number("width_mm", "1,25");
    await lastCall("set_joint_parameter", "width_mm", 12.5);
    await page.evaluate(() => window.editorFixture.unit("in"));
    const depthReadout = page.locator('[data-field="depth_mm"] .measure-readout');
    assert.equal(await depthReadout.innerText(), "0,96457");
    assert.equal(await depthReadout.isVisible(), true);
    await field("depth_mm").focus();
    assert.equal(await depthReadout.isHidden(), true);
    assert.equal(await field("depth_mm").inputValue(), "0,9645669291");
    await field("depth_mm").blur();
    assert.equal(await depthReadout.isVisible(), true);
    await lastCall("set_joint_parameter", "width_mm", 12.5);
    await number("width_mm", "0.5");
    await lastCall("set_joint_parameter", "width_mm", 12.7);
    await page.evaluate(() => window.editorFixture.unit("mm"));
    assert.equal(await field("width_mm").inputValue(), "12,7");
    checks.push("Koma dan titik diterima; isian rusak memblokir Apply dan Esc mengembalikan nilai. Cm dan inci dikonversi ke mm; angka pasif dibulatkan dan fokus input membuka ketelitian lebih tinggi.");

    await settings.click();
    await option("alignment").selectOption("custom");
    await lastCall("set_joint_parameter", "alignment", "custom");
    await number("offset_mm", "-2,5");
    await lastCall("set_joint_parameter", "offset_mm", -2.5);
    await option("corner_profile").selectOption("dogbone");
    await lastCall("set_joint_parameter", "corner_profile", "dogbone");
    await settings.click();
    await page.evaluate(() => window.editorFixture.advisory());
    assert.equal(await get("joint-validation").getAttribute("data-level"), "warning");
    assert.equal(await apply.getAttribute("aria-disabled"), "false");
    await number("depth_mm", "50");
    await text("joint-status", "Perbaiki sambungan");
    assert.equal(await get("joint-validation").getAttribute("data-level"), "critical");
    assert.equal(await get("joint-warnings").innerText(), "Dinding belakang habis. Kurangi kedalaman.");
    assert.equal(await apply.getAttribute("aria-disabled"), "true");
    await apply.dispatchEvent("click");
    await lastCall("set_joint_parameter", "depth_mm", 50);
    checks.push("Offset negatif dan Dogbone terkirim; peringatan terukur tampil, tingkat kritis menahan callback Apply.");

    await page.setViewportSize({ width: 330, height: 330 });
    await page.emulateMedia({ colorScheme: "dark", reducedMotion: "reduce" });
    await page.evaluate(() => document.getElementById("joint-editor").scrollIntoView({ block: "start" }));
    await field("depth_mm").blur();
    await screenshot("editor-kritis-gelap-330x330.png");

    const corrections = get("joint-suggestions");
    await page.evaluate(() => window.editorFixture.collision([]));
    assert.equal(await corrections.isHidden(), true);
    assert.equal(await apply.getAttribute("aria-disabled"), "true");
    await page.evaluate(() => window.editorFixture.collision(["mitred", "shorten"]));
    assert.deepEqual(await corrections.getByRole("button").allTextContents(), ["Pakai mitre 45°", "Pendekkan kedalaman ke 12 mm"]);
    await corrections.scrollIntoViewIfNeeded();
    await screenshot("editor-koreksi-tabrakan-330x330.png");
    await corrections.getByRole("button", { name: "Pendekkan kedalaman ke 12 mm" }).click();
    await lastCall("use_joint_suggestion", "shorten");
    await text("joint-status", "Siap diterapkan");
    assert.equal(await field("depth_mm").inputValue(), "12");
    assert.equal(await corrections.isHidden(), true);
    await page.evaluate(() => window.editorFixture.collision(["mitred"]));
    assert.equal(await corrections.getByRole("button").count(), 1);
    await corrections.getByRole("button", { name: "Pakai mitre 45°" }).press("Enter");
    await lastCall("use_joint_suggestion", "mitred");
    await text("joint-status", "Siap diterapkan");
    assert.equal(await get("joint-variant").inputValue(), "mitred");
    assert.equal(await field("depth_mm").inputValue(), "18");
    assert.equal(await focusId(), "joint-kind");
    assert.equal(await familyCurrent(), "mortise_tenon");
    assert.equal(await page.evaluate(() => window.editorFixture.calls.some(([name]) => name === "apply_joint")), false);
    await get("joint-variant").selectOption("blind");
    await lastCall("set_joint_type", "mortise_tenon", "blind");
    checks.push("Tabrakan kritis menampilkan hanya koreksi tervalidasi. Klik pemendekan atau Enter pada mitre memperbarui draft tanpa callback Apply.");

    await page.evaluate(() => window.editorFixture.scaled(false));
    assert.equal(await get("joint-scale").isVisible(), true);
    assert.equal(await get("normalize-part-scale").isHidden(), true);
    await page.evaluate(() => window.editorFixture.scaled(true));
    await get("normalize-part-scale").click();
    await lastCall("normalize_part_scale");
    await text("action-message", "Skala part sudah dinormalkan.");
    assert.equal(await get("joint-scale").isHidden(), true);
    assert.equal(await apply.getAttribute("aria-disabled"), "false");
    assert.equal(await page.evaluate(() => window.editorFixture.calls.some(([name]) => name === "apply_joint")), false);

    const diagramImage = () => get("contact-diagram").evaluate((canvas) => canvas.toDataURL());
    const originalDiagram = await diagramImage();
    await get("toggle-xray").click();
    await lastCall("toggle_xray");
    await page.waitForFunction((initial) => document.querySelector("#toggle-xray").getAttribute("aria-pressed") !== initial,
      String(contract.initial.xray));
    assert.notEqual(await diagramImage(), originalDiagram);
    await get("toggle-xray").press("e");
    await lastCall("toggle_exploded");
    await page.waitForFunction(() => document.querySelector("#toggle-exploded").getAttribute("aria-pressed") === "true");
    await number("depth_mm", "20");
    await text("joint-status", "Siap diterapkan");
    await page.evaluate(() => window.editorFixture.shared());
    assert.equal(await get("instancing-count").innerText(), "4 penerima · 1 pasangan");
    assert.equal(await apply.getAttribute("aria-disabled"), "true");
    await get("instancing").selectOption("make_unique");
    await lastCall("set_instancing", "make_unique");
    await text("joint-status", "Siap diterapkan");
    checks.push("Klik X-Ray dan pintasan E mengubah tombol serta skema; pilihan unik membuka Apply pada definisi bersama.");

    for (const [width, height] of [[304, 330], [330, 330], [330, 540], [375, 580]]) {
      await page.setViewportSize({ width, height });
      const dimensions = await page.evaluate(() => {
        const button = document.querySelector("#apply-joint").getBoundingClientRect();
        const main = document.querySelector("main");
        return {
          buttonVisible: button.top >= 0 && button.bottom <= innerHeight,
          mainScrolls: main.scrollHeight > main.clientHeight,
          horizontalOverflow: main.scrollWidth > main.clientWidth || document.documentElement.scrollWidth > innerWidth
        };
      });
      assert.equal(dimensions.horizontalOverflow, false);
      assert.equal(dimensions.buttonVisible, true);
      if (height === 330) assert.equal(dimensions.mainScrolls, true);
    }
    checks.push("Terapkan terlihat di empat ukuran hingga 304 × 330 px; konten dapat digulir tanpa overflow horizontal.");

    await apply.click();
    await lastCall("apply_joint");
    await text("action-message", "Sambungan tersimpan.");
    assert.equal(await apply.isHidden(), true);
    await page.evaluate(() => window.editorFixture.addRecords());
    assert.equal(await get("record-select").inputValue(), "joint-01");
    await get("export-dxf").click();
    await lastCall("export_dxf");
    await text("action-message", "DXF diekspor.");
    await get("record-select").selectOption("joint-02");
    assert.equal(await get("record-status").innerText(), "Perlu disinkronkan");
    await get("sync-joint").click();
    await lastCall("sync_joint", "joint-02");
    await text("record-status", "Sinkron");
    await get("record-select").selectOption("joint-03");
    assert.equal(await get("edit-joint").isDisabled(), true);
    assert.equal(await get("sync-joint").isDisabled(), true);
    await page.evaluate(() => window.editorFixture.stale("joint-02"));
    await get("sync-all-joints").click();
    await lastCall("sync_all_joints");

    await get("record-select").selectOption("joint-01");
    await get("edit-joint").click();
    await lastCall("edit_joint", "joint-01");
    await text("joint-heading", "Ukuran sambungan tersimpan");
    await text("apply-joint", "Simpan perubahan");
    await page.evaluate(() => window.editorFixture.scaled(true));
    assert.equal(await get("joint-scale").isVisible(), true);
    assert.equal(await get("normalize-part-scale").isHidden(), true);
    checks.push("Pemberitahuan skala tampil. Aksi normalisasi tersedia hanya pada preview sambungan baru yang layak.");
    await number("depth_mm", "22");
    await lastCall("set_joint_parameter", "depth_mm", 22);
    await apply.press("Enter");
    await lastCall("apply_joint");
    await text("action-message", "Sambungan tersimpan.");
    checks.push("Klik Terapkan, Edit melalui ID, Enter menyimpan revisi, status rekam yang hilang, Sync Selected/All, dan ekspor DXF melewati bridge.");

    await get("joint-presets").locator("summary").click();
    await get("load-preset").click();
    await lastCall("load_preset", "hardwood");
    await get("import-presets").click();
    await lastCall("import_presets");
    await get("export-presets").click();
    await lastCall("export_presets");
    await text("result-heading", "Klik penerima di model");
    await page.evaluate(() => {
      window.editorFixture.pick("Tiang kiri");
      window.editorFixture.pick("Rel depan");
    });
    await get("preset-name").fill("Jati CNC");
    await get("preset-name").press("Enter");
    await lastCall("save_preset", "Jati CNC");
    await text("action-message", "Preset tersimpan.");
    assert.equal(await get("preset-select").locator("option[value='custom-preset']").innerText(), "Jati CNC");
    await apply.focus();
    await page.keyboard.press("Escape");
    await lastCall("reset_pick");
    await text("result-heading", "Klik penerima di model");
    assert.equal(await apply.isHidden(), true);
    checks.push("Muat, simpan, impor, dan ekspor preset mengirim callback. Esc membatalkan preview dari aksi utama.");

    assert.deepEqual(errors, []);
    assert.deepEqual(requests, []);
    checks.push("Tema terang dan gelap. Nol galat browser dan permintaan HTTP.");
    return { chromium: browser.version(), scope: "Fixture callback asinkron HtmlDialog", catalog: contract.initial.types, checks };
  } finally {
    await browser.close();
  }
}

verify().then(async (result) => {
  await writeFile(resolve(evidence, "browser-editor-smoke.json"), JSON.stringify(result, null, 2) + "\n");
  console.log(JSON.stringify(result, null, 2));
}).catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
