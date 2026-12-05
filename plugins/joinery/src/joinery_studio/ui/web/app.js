"use strict";

(() => {
  const get = (id) => document.getElementById(id);
  const panel = document.querySelector(".panel");
  const main = panel.querySelector("main");
  const start = get("start-pick");
  const apply = get("apply-joint");
  const swap = get("swap-roles");
  const reset = get("reset-pick");
  const range = get("gap-tolerance");
  const editor = get("joint-editor");
  const catalog = get("joint-catalog");
  const corrections = get("joint-suggestions");
  const normalizeScale = get("normalize-part-scale");
  const kind = get("joint-kind");
  const variant = get("joint-variant");
  const xray = get("toggle-xray");
  const exploded = get("toggle-exploded");
  const recordSelect = get("record-select");
  const presetSelect = get("preset-select");
  const variantFields = get("variant-fields");
  const commonFields = new Set([...editor.querySelectorAll("[data-field]")].map((field) => field.dataset.field));
  const inspection = get("inspection");
  const canvas = get("contact-diagram");
  const diagram = window.joineryDiagram;
  const guideCatalog = window.joineryGuide;
  const colorScheme = window.matchMedia("(prefers-color-scheme: dark)");
  const millimeters = new Intl.NumberFormat("id-ID", {
    minimumFractionDigits: 2,
    maximumFractionDigits: 2
  });
  const parameterFormats = Object.fromEntries([3, 5, 6, 10].map((digits) => [digits,
    new Intl.NumberFormat("id-ID", { useGrouping: false, maximumFractionDigits: digits })
  ]));
  const mmPerUnit = { mm: 1, cm: 10, in: 25.4, ft: 304.8, m: 1000, yd: 914.4 };
  const unitDigits = { mm: 3, cm: 5, in: 5, ft: 5, m: 6, yd: 5 };

  const kindLabels = {
    mortise_tenon: "Mortise & Tenon", half_lap: "Half-Lap", dado_rabbet: "Dado & Rabbet",
    bridle: "Bridle", bridle_joint: "Bridle", dowel_domino: "Dowel & Loose Tenon",
    finger_joint: "Finger / Box Joint", dovetail: "Dovetail", cam_lock: "Cam-Lock & Shelf Pin"
  };
  const variantLabels = {
    blind: "Blind", through: "Through", offset_flush: "Offset / Flush", mitred_corner: "Mitred Corner",
    offset: "Offset / Flush", mitred: "Mitred Corner", drawbore: "Drawbore",
    wedged: "Wedged Through", wedged_through: "Wedged Through", twin: "Twin Tenon", twin_tenon: "Twin Tenon",
    angled_rail: "Angled Rail", stopped_dado: "Stopped Dado", through_dado: "Through Dado",
    stopped: "Stopped Dado", t: "T", t_bridle: "T-Bridle", t_lap: "T-Lap", cross_lap: "Cross-Lap",
    cam_lock: "Minifix", half_blind: "Half-Blind", angled: "Rel Miring", corner: "Sudut (L)",
    box: "Finger / Box", loose_tenon: "Loose Tenon", shelf_pin: "Shelf Pin"
  };
  const dadoLabels = { through: "Alur tembus", stopped: "Alur buntu", rabbet: "Takik tepi" };
  const variantFieldLabels = {
    haunch_height: "Tinggi haunch", haunch_depth: "Kedalaman haunch", mitre_side: "Sisi miter",
    drawbore_offset: "Offset drawbore", drawbore_depth: "Kedalaman bor", kerf: "Lebar belahan",
    wedge_depth: "Kedalaman baji", wedge_flare: "Bukaan baji", stop: "Jarak henti", stop_side: "Ujung alur",
    guest_depth: "Kedalaman pasangan", angle: "Sudut ekor", blind_back: "Ketebalan dinding"
  };
  const sideLabels = { front: "Depan", back: "Belakang", both: "Kedua sisi" };
  const recordStatuses = {
    synced: "Sinkron", stale: "Perlu disinkronkan", missing: "Bagian sambungan hilang",
    unsupported: "Catatan sambungan belum didukung"
  };

  const phases = {
    idle: ["Belum diperiksa", "Pilih dua grup atau komponen di viewport."],
    pick_host: ["Pilih penerima", "Klik bagian penerima di viewport."],
    pick_guest: ["Pilih pasangan", "Klik bagian pasangan di viewport."],
    review: ["Pemeriksaan belum selesai", "Pilih ulang kedua bagian di model SketchUp."]
  };

  const results = {
    contact: ["Kontak bidang", "Batas kedua bagian bertemu."],
    gap: ["Celah kecil", "Dekatkan bidang jika sambungan perlu menempel."],
    overlap: ["Tumpang tindih", "Geser bagian hingga bidang bertemu tanpa saling menembus."],
    separated: ["Terpisah", "Dekatkan kedua bidang, lalu periksa kembali."],
    edge_contact: ["Kontak tepi", "Sejajarkan kedua bagian agar bertemu pada bidang."],
    unsupported: ["Bidang belum didukung", "Pilih bagian dengan bidang datar yang saling menghadap."]
  };

  let joint = {};
  let currentPhase = "idle";
  let unit = "mm";
  let applying = false;
  let warningSignature = "";
  let correctionSignature = "";
  let variantFieldSignature = "";
  const dirtyFields = new Set();

  function hasHost(method) {
    return Boolean(window.sketchup && typeof window.sketchup[method] === "function");
  }

  function callHost(method, ...args) {
    if (hasHost(method)) window.sketchup[method](...args);
  }

  function write(element, value) {
    if (element.textContent !== value) element.textContent = value;
  }

  function updatePart(role, name, current) {
    const row = get(role + "-row");
    const label = get(role + "-name");
    const isPicked = typeof name === "string" && name.length > 0;

    row.dataset.picked = String(isPicked);
    if (current) {
      row.setAttribute("aria-current", "step");
    } else {
      row.removeAttribute("aria-current");
    }
    label.title = isPicked ? name : "";
    write(label, isPicked ? name : "Belum dipilih");
    return Number(isPicked);
  }

  function formatMm(value) {
    return millimeters.format(value) + " mm";
  }

  function updateRange() {
    const value = range.valueAsNumber;
    const label = formatMm(value);
    get("range-control").style.setProperty("--fill", value * 100 + "%");
    write(get("tolerance-value"), label);
    range.setAttribute("aria-valuetext", label);
  }

  function labelFor(value, labels) {
    return Object.prototype.hasOwnProperty.call(labels, value) ? labels[value] :
      value.split("_").map((part) => part.charAt(0).toUpperCase() + part.slice(1)).join(" ");
  }

  function updateChoices(select, options, selected) {
    const sameOptions = select.options.length === options.length && options.every(([value, label], index) =>
      select.options[index].value === value && select.options[index].textContent === label);
    if (!sameOptions) select.replaceChildren(...options.map(([value, label]) => new Option(label, value)));
    if (options.some(([value]) => value === selected)) select.value = selected;
  }

  function selectedFamily() {
    return kind.querySelector('[aria-pressed="true"]');
  }

  function paintFamilyButtons() {
    for (const button of kind.children) diagram.paintSymbol(button.firstElementChild, button.dataset.kind);
  }

  function renderCatalog(types) {
    const keys = Object.keys(types);
    catalog.hidden = !keys.length;
    if (catalog.hidden) return;

    const current = Array.from(kind.children, (button) => button.dataset.kind);
    if (keys.join(" ") !== current.join(" ")) {
      kind.replaceChildren(...keys.map((id) => {
        const button = document.createElement("button");
        const label = labelFor(id, kindLabels);
        button.className = "family-button";
        button.type = "button";
        button.title = label;
        button.setAttribute("aria-label", label);
        button.dataset.kind = id;
        const icon = document.createElement("canvas");
        icon.setAttribute("aria-hidden", "true");
        button.append(icon);
        return button;
      }));
    }
    const available = hasHost("set_joint_type");
    const focused = kind.contains(document.activeElement);
    for (const button of kind.children) {
      const active = button.dataset.kind === joint.kind;
      button.setAttribute("aria-pressed", String(active));
      button.tabIndex = (focused ? button === document.activeElement : active) ? 0 : -1;
      button.disabled = !available;
    }
    paintFamilyButtons();

    const familyName = labelFor(joint.kind, kindLabels);
    write(get("family-heading"), familyName);
    const labels = joint.kind === "dado_rabbet" ? dadoLabels : variantLabels;
    const options = (types[joint.kind] || []).map((value) => [value, labelFor(value, labels)]);
    updateChoices(variant, options, joint.variant);
    variant.disabled = !available || options.length < 2;
  }

  function renderGuide(guide) {
    const instructions = get("joint-guide");
    instructions.hidden = !guide;
    if (guide) {
      write(get("guide-host"), guide.host);
      write(get("guide-guest"), guide.guest);
      write(get("guide-placement"), guide.placement);
      write(get("guide-note"), guide.note);
    }

    const packet = joint.diagram;
    get("joint-schematic").hidden = !packet?.operations?.length;
    canvas.dataset.source = packet?.source || "";
    canvas.dataset.joint = packet ? `${joint.kind}/${joint.variant}` : "";
    write(get("diagram-label"), packet?.source === "model" ? "Profil potong model" : "Contoh penempatan");
    const operations = new Set((packet?.operations || []).map(({ action }) => action));
    for (const item of get("diagram-key").children) item.hidden = !operations.has(item.dataset.operation);
  }

  function clearNumericDraft(field) {
    dirtyFields.delete(field);
    field.removeAttribute("aria-invalid");
    field.removeAttribute("aria-describedby");
  }

  function isDimension(field) {
    return field.dataset.number.endsWith("_mm");
  }

  function showNumber(field, value) {
    const fieldUnit = isDimension(field) ? unit : "mm";
    const reading = Number.isFinite(value) ? value / mmPerUnit[fieldUnit] : NaN;
    const precise = Number.isFinite(reading) ? parameterFormats[10].format(reading) : "";
    if (field.value !== precise) field.value = precise;
    if (!field.parentElement.matches(".measure")) return;

    let readout = field.parentElement.querySelector(".measure-readout");
    if (!readout) {
      readout = document.createElement("span");
      readout.className = "measure-readout";
      readout.setAttribute("aria-hidden", "true");
      field.parentElement.append(readout);
    }
    const compact = precise === "" ? "" : parameterFormats[unitDigits[fieldUnit]].format(reading);
    readout.hidden = compact === precise;
    write(readout, compact);
    field.classList.toggle("has-compact-readout", !readout.hidden);
  }

  function renderVariantFields() {
    const choices = joint.parameter_choices || {};
    const fields = (joint.parameter_names || [])
      .filter((name) => !commonFields.has(name) && (/(?:_mm|_deg)$/.test(name) || Array.isArray(choices[name])))
      .map((name) => [name, choices[name]]);
    const signature = JSON.stringify(fields);
    if (signature === variantFieldSignature) return;

    for (const field of variantFields.querySelectorAll("[data-number]")) clearNumericDraft(field);
    variantFields.replaceChildren(...fields.map(([name, values]) => {
      const label = document.createElement("label");
      label.className = "field";
      label.dataset.field = name;
      label.textContent = labelFor(name.replace(/(?:_mm|_deg)$/, ""), variantFieldLabels);
      if (Array.isArray(values)) {
        const select = document.createElement("select");
        select.dataset.option = name;
        updateChoices(select, values.map((value) => [value, labelFor(value, sideLabels)]));
        label.append(select);
      } else {
        const measure = document.createElement("span");
        measure.className = "measure";
        const input = document.createElement("input");
        input.type = "text";
        input.inputMode = "decimal";
        input.autocomplete = "off";
        input.dataset.number = name;
        const unitLabel = document.createElement("span");
        unitLabel.className = "unit";
        measure.append(input, unitLabel);
        label.append(measure);
      }
      return label;
    }));
    variantFields.hidden = fields.length === 0;
    variantFieldSignature = signature;
  }

  function renderParameters() {
    const params = joint.params || {};
    const enabled = hasHost("set_joint_parameter");
    const available = (name) => Array.isArray(joint.parameter_names) ? joint.parameter_names.includes(name) :
      Object.prototype.hasOwnProperty.call(params, name);
    const alignment = params.alignment === "custom_offset" ? "custom" : params.alignment;

    renderVariantFields();
    for (const field of editor.querySelectorAll("[data-number]")) {
      const name = field.dataset.number;
      const label = field.closest(".field");
      field.disabled = !enabled;
      field.placeholder = "Otomatis";
      label.hidden = !available(name) || (name === "offset_mm" && available("alignment") && alignment !== "custom");
      if (label.hidden) clearNumericDraft(field);
      if (!dirtyFields.has(field)) showNumber(field, params[name]);

      const unitLabel = field.parentElement.querySelector(".unit");
      if (unitLabel) write(unitLabel, name.endsWith("_deg") ? "°" : unit);
    }

    for (const field of editor.querySelectorAll("[data-option]")) {
      const name = field.dataset.option;
      const value = name === "alignment" ? alignment : params[name];
      const supported = joint.parameter_choices?.[name];
      field.closest(".field").hidden = !available(name);
      field.disabled = !enabled;
      if (value == null && !field.querySelector('option[value=""]')) {
        field.prepend(new Option("Otomatis", ""));
      }
      for (const option of field.options) {
        option.disabled = option.value === "" || (Array.isArray(supported) && !supported.includes(option.value));
        option.hidden = option.value === "" && value != null;
      }
      field.value = value ?? "";
    }
  }

  function warningLevel(severity) {
    if (["critical", "error", "blocking"].includes(severity)) return "critical";
    if (["warning", "warn"].includes(severity)) return "warning";
    return "info";
  }

  function renderValidation() {
    const warnings = (joint.warnings || []).map((issue) => ({
      level: warningLevel(issue.severity),
      text: issue.text
    }));
    const critical = warnings.some(({ level }) => level === "critical");
    const caution = warnings.some(({ level }) => level === "warning");
    const validation = get("joint-validation");
    validation.dataset.level = critical ? "critical" : caution ? "warning" : joint.can_apply ? "ok" : "idle";
    const label = critical ? "Perbaiki sambungan" : caution ? "Perlu diperiksa" :
      joint.can_apply ? "Siap diterapkan" : "Belum bisa diterapkan";
    write(get("joint-status"), label);
    const list = get("joint-warnings");
    const signature = JSON.stringify(warnings);
    if (signature !== warningSignature) {
      list.replaceChildren(...warnings.map(({ level, text }) => {
        const item = document.createElement("li");
        item.dataset.severity = level;
        item.textContent = text;
        return item;
      }));
      warningSignature = signature;
    }
    list.hidden = warnings.length === 0;
  }

  function renderCorrections() {
    const choices = hasHost("use_joint_suggestion") ? joint.suggestions || [] : [];
    const signature = JSON.stringify(choices);
    if (signature !== correctionSignature) {
      const hadFocus = corrections.contains(document.activeElement);
      const buttons = choices.map(({ id, label }) => {
        const button = document.createElement("button");
        button.className = "secondary-button";
        button.type = "button";
        button.dataset.suggestion = id;
        button.textContent = label;
        return button;
      });
      corrections.replaceChildren(...buttons);
      correctionSignature = signature;
      if (hadFocus) selectedFamily()?.focus();
    }
    corrections.hidden = choices.length === 0;
    for (const button of corrections.children) button.removeAttribute("aria-disabled");
  }

  function renderScale() {
    const scale = joint.scale;
    const scaled = Boolean(scale?.scaled);
    get("joint-scale").hidden = !scaled;
    const hideNormalize = !scaled || !scale.can_normalize || joint.editing || !hasHost("normalize_part_scale");
    if (hideNormalize && document.activeElement === normalizeScale) selectedFamily()?.focus();
    normalizeScale.hidden = hideNormalize;
    normalizeScale.removeAttribute("aria-disabled");
  }

  function renderInstancing() {
    const data = joint.instancing;
    const shared = Boolean(data && (data.host_count > 1 || data.guest_count > 1));
    const count = get("instancing-count");
    count.hidden = !shared;
    write(count, shared ? `${data.host_count} penerima · ${data.guest_count} pasangan` : "");
    get("instancing-choice").hidden = !shared || !hasHost("set_instancing");
    get("instancing").value = data?.choice ?? "reject";
  }

  function renderRecordActions(records) {
    const selected = records.find(({ id }) => id === recordSelect.value);
    const status = get("record-status");
    status.dataset.status = selected?.status ?? "";
    write(status, recordStatuses[selected?.status] || "Status belum tersedia");
    get("edit-joint").disabled = selected?.status !== "synced" || !hasHost("edit_joint") ||
      (joint.editing && selected.id === joint.record_id);
    get("sync-joint").disabled = selected?.status !== "stale" || !hasHost("sync_joint");
    get("sync-all-joints").disabled = !records.some(({ status }) => status === "stale") || !hasHost("sync_all_joints");
  }

  function renderRecords(previous) {
    const records = joint.records || [];
    const details = get("joint-records");
    if (details.hidden && records.length && editor.hidden) details.open = true;
    details.hidden = records.length === 0;
    write(get("record-count"), String(records.length));

    const preferred = joint.record_id !== previous.record_id ? joint.record_id : recordSelect.value;
    updateChoices(recordSelect, records.map(({ id, label }) => [id, label]), preferred);
    renderRecordActions(records);

    const exportDxf = get("export-dxf");
    exportDxf.hidden = !hasHost("export_dxf") || typeof joint.can_export_dxf !== "boolean";
    exportDxf.disabled = !joint.can_export_dxf;
    write(exportDxf, joint.editing ? "Ekspor DXF bagian ini" : "Ekspor DXF model");
  }

  function renderPresets() {
    const presets = joint.presets;
    const load = Array.isArray(presets) && presets.length > 0 && hasHost("load_preset");
    const save = !editor.hidden && hasHost("save_preset");
    const importFile = hasHost("import_presets");
    const exportFile = Array.isArray(presets) && presets.length > 0 && hasHost("export_presets");
    get("joint-presets").hidden = !Array.isArray(presets) || !(load || save || importFile || exportFile);
    if (!Array.isArray(presets)) return;

    get("load-preset-row").hidden = !load;
    get("save-preset-form").hidden = !save;
    get("preset-file-actions").hidden = !importFile && !exportFile;
    get("import-presets").hidden = !importFile;
    get("export-presets").hidden = !exportFile;
    updateChoices(presetSelect, presets.map(({ id, label }) => [id, label]), presetSelect.value);
  }

  function refreshApply() {
    const invalidField = editor.querySelector('[data-number][aria-invalid="true"]');
    const status = get("action-message");
    const localMessage = invalidField ? `Periksa isian ${invalidField.closest(".field").firstChild.textContent.trim().toLowerCase()}.` : "";
    const message = localMessage || joint.message || "";
    status.hidden = message === "";
    status.dataset.error = String(Boolean(localMessage));
    write(status, message);
    const critical = get("joint-validation").dataset.level === "critical";
    const allowed = Boolean(joint.can_apply) && !critical && !invalidField && !applying && !apply.hidden;
    apply.setAttribute("aria-disabled", String(!allowed));
  }

  function renderJoint(state, phase, pickedBoth) {
    const previous = joint;
    const previousUnit = unit;
    joint = state.joint || {};
    applying = false;
    unit = Object.prototype.hasOwnProperty.call(mmPerUnit, joint.display_unit) ? joint.display_unit : "mm";

    const types = joint.types || {};
    const hasPair = (phase === "review" && pickedBoth) || Boolean(joint.editing);
    editor.hidden = !hasPair || !Object.keys(types).length;
    panel.dataset.editing = String(!editor.hidden);
    apply.hidden = editor.hidden || !hasHost("apply_joint");
    get("action-buttons").classList.toggle("has-editor", !apply.hidden);
    write(get("app-mode"), joint.editing ? "Edit sambungan" : editor.hidden ? "Pilih tipe sambungan" : "Pratinjau sambungan");
    write(get("joint-heading"), joint.editing ? "Ukuran sambungan tersimpan" : "Ukuran & validasi");
    write(apply, joint.editing ? "Simpan perubahan" : "Terapkan");

    if (editor.hidden || unit !== previousUnit || joint.kind !== previous.kind ||
        joint.variant !== previous.variant || joint.record_id !== previous.record_id) {
      for (const field of dirtyFields) clearNumericDraft(field);
    }

    xray.hidden = !hasHost("toggle_xray");
    exploded.hidden = !hasHost("toggle_exploded");
    get("preview-actions").hidden = joint.diagram?.source !== "model" || (xray.hidden && exploded.hidden);
    xray.setAttribute("aria-pressed", String(Boolean(joint.xray)));
    exploded.setAttribute("aria-pressed", String(Boolean(joint.exploded)));

    renderCatalog(types);
    renderGuide(guideCatalog.get(joint.kind, joint.variant));
    if (!editor.hidden) {
      renderParameters();
      renderValidation();
      renderCorrections();
      renderScale();
      renderInstancing();
    }
    renderRecords(previous);
    renderPresets();
    refreshApply();
  }

  function render(state) {
    const phase = Object.prototype.hasOwnProperty.call(phases, state.phase) ? state.phase : "idle";
    const status = Object.prototype.hasOwnProperty.call(results, state.status) ? state.status : "idle";
    const picking = state.active && (phase === "pick_host" || phase === "pick_guest");
    const details = typeof state.detail === "string" && state.detail.trim();
    const connected = hasHost("panel_ready");
    const readableGap = state.gap_mm;
    const showGap = ["contact", "gap", "separated"].includes(status) &&
      Number.isFinite(readableGap) && readableGap >= 0;
    const gap = get("gap-reading");
    const pickError = status === "unsupported" && phase !== "review" && details;
    const guide = guideCatalog.get(state.joint?.kind, state.joint?.variant);
    const expectedOverlap = status === "overlap" && (guide?.overlap || state.joint?.can_apply);
    const [title, help] = pickError ? phases[phase] : expectedOverlap ?
      ["Bidang bertumpang tindih", "Batas kedua bagian bertemu pada area sambungan."] : results[status] || phases[phase];

    const hostCount = updatePart("host", state.host, picking && phase === "pick_host");
    const guestCount = updatePart("guest", state.guest, picking && phase === "pick_guest");
    write(get("pick-count"), hostCount + guestCount + " dari 2");

    inspection.dataset.status = status;
    inspection.dataset.usable = String(Boolean(expectedOverlap && state.joint?.can_apply));
    write(get("result-heading"), pickError && phase === "idle" ? "Pilihan belum tersedia" : title);
    const pickHelp = guide && status === "idle" && {
      idle: guide.placement,
      pick_host: `Klik ${guide.host}.`,
      pick_guest: `Klik ${guide.guest}.`
    }[phase];
    write(get("result-detail"), details || pickHelp || help);
    gap.hidden = !showGap;
    write(gap, showGap ? (readableGap > 0 && readableGap < 0.01 ? "<0,01 mm" : formatMm(readableGap)) : "");

    const focused = document.activeElement;
    swap.disabled = !connected || !state.can_swap;
    reset.disabled = !connected || !state.can_reset;
    range.disabled = !connected;
    start.setAttribute("aria-disabled", String(!connected || Boolean(picking)));
    const pickLabel = picking ? "Pemilihan aktif" : phase === "review" ? "Pilih ulang" : "Pilih di model";
    write(get("pick-label"), pickLabel);
    if ((focused === swap && swap.disabled) || (focused === reset && reset.disabled)) {
      start.focus({ preventScroll: true });
    }

    range.valueAsNumber = Number.isFinite(state.tolerance_mm) ? state.tolerance_mm : 1;
    updateRange();
    const wasEditing = !editor.hidden;
    renderJoint(state, phase, hostCount + guestCount === 2);
    if (!editor.hidden && !wasEditing && focused === start && !apply.hidden) {
      apply.focus({ preventScroll: true });
    } else if (editor.hidden && (focused === apply || editor.contains(focused))) {
      start.focus({ preventScroll: true });
    }
    if (!editor.hidden && !wasEditing && innerHeight <= 420) {
      editor.scrollIntoView({ block: "start" });
    } else if (phase === "pick_host" && currentPhase !== phase) {
      main.scrollTop = 0;
    }
    currentPhase = phase;
    drawDiagram();
  }

  function drawDiagram() {
    diagram.draw(canvas, joint.diagram, { kind: joint.kind, xray: joint.xray, exploded: joint.exploded });
  }

  function commitNumber(field) {
    if (!dirtyFields.has(field)) return;
    const name = field.dataset.number;
    const input = field.value.trim();
    const decimal = /^[+-]?(?:\d+(?:[.,]\d*)?|[.,]\d+)$/;
    const numeral = decimal.test(input) ? Number(input.replace(",", ".")) : NaN;
    const scale = isDimension(field) ? mmPerUnit[unit] : 1;
    const value = Number((numeral * scale).toPrecision(12));
    if (!Number.isFinite(value) || (name === "count" && !Number.isSafeInteger(value))) {
      field.setAttribute("aria-invalid", "true");
      field.setAttribute("aria-describedby", "action-message");
      refreshApply();
      return;
    }

    clearNumericDraft(field);
    showNumber(field, value);
    refreshApply();
    if (value !== joint.params?.[name]) callHost("set_joint_parameter", name, value);
  }

  function applyJoint() {
    for (const field of dirtyFields) commitNumber(field);
    if (apply.getAttribute("aria-disabled") !== "false") return;
    applying = true;
    refreshApply();
    callHost("apply_joint");
  }

  start.addEventListener("click", () => {
    if (start.getAttribute("aria-disabled") === "false") callHost("start_pick");
  });
  swap.addEventListener("click", () => callHost("swap_roles"));
  reset.addEventListener("click", () => callHost("reset_pick"));
  range.addEventListener("input", updateRange);
  range.addEventListener("change", () => callHost("set_gap_tolerance_mm", range.valueAsNumber));

  kind.addEventListener("click", (event) => {
    const button = event.target.closest("button[data-kind]");
    const id = button?.dataset.kind;
    const first = joint.types?.[id]?.[0];
    if (first && id !== joint.kind) callHost("set_joint_type", id, first);
  });
  kind.addEventListener("keydown", (event) => {
    const buttons = [...kind.children];
    const index = buttons.indexOf(event.target);
    if (index < 0 || !["ArrowLeft", "ArrowRight", "Home", "End"].includes(event.key)) return;

    event.preventDefault();
    const destination = event.key === "Home" ? 0 : event.key === "End" ? buttons.length - 1 :
      (index + (event.key === "ArrowLeft" ? -1 : 1) + buttons.length) % buttons.length;
    buttons[index].tabIndex = -1;
    buttons[destination].tabIndex = 0;
    buttons[destination].focus();
  });
  variant.addEventListener("change", () => callHost("set_joint_type", joint.kind, variant.value));
  editor.addEventListener("input", ({ target }) => {
    if (target.matches("[data-number]")) dirtyFields.add(target);
  });
  editor.addEventListener("change", ({ target }) => {
    if (target.matches("[data-number]")) commitNumber(target);
    else if (target.matches("[data-option]")) callHost("set_joint_parameter", target.dataset.option, target.value);
  });
  editor.addEventListener("keydown", (event) => {
    const field = event.target;
    if (!field.matches("[data-number]")) return;
    if (event.key === "Enter") {
      event.preventDefault();
      commitNumber(field);
    } else if (event.key === "Escape" && dirtyFields.has(field)) {
      event.stopPropagation();
      clearNumericDraft(field);
      showNumber(field, joint.params?.[field.dataset.number]);
      refreshApply();
    }
  });

  xray.addEventListener("click", () => callHost("toggle_xray"));
  exploded.addEventListener("click", () => callHost("toggle_exploded"));
  corrections.addEventListener("click", (event) => {
    const button = event.target.closest("button[data-suggestion]");
    if (!button || editor.hidden || corrections.hidden || button.getAttribute("aria-disabled") === "true") return;
    for (const choice of corrections.children) choice.setAttribute("aria-disabled", "true");
    callHost("use_joint_suggestion", button.dataset.suggestion);
  });
  normalizeScale.addEventListener("click", () => {
    if (editor.hidden || normalizeScale.hidden || normalizeScale.getAttribute("aria-disabled") === "true") return;
    normalizeScale.setAttribute("aria-disabled", "true");
    applying = true;
    refreshApply();
    callHost("normalize_part_scale");
  });
  apply.addEventListener("click", applyJoint);
  get("instancing").addEventListener("change", (event) => callHost("set_instancing", event.target.value));
  recordSelect.addEventListener("change", () => renderRecordActions(joint.records || []));
  get("edit-joint").addEventListener("click", () => callHost("edit_joint", recordSelect.value));
  get("sync-joint").addEventListener("click", () => callHost("sync_joint", recordSelect.value));
  get("sync-all-joints").addEventListener("click", () => callHost("sync_all_joints"));
  get("export-dxf").addEventListener("click", () => callHost("export_dxf"));
  get("load-preset").addEventListener("click", () => callHost("load_preset", presetSelect.value));
  get("save-preset-form").addEventListener("submit", (event) => {
    event.preventDefault();
    const input = get("preset-name");
    const name = input.value.trim();
    if (name) callHost("save_preset", name);
  });
  get("import-presets").addEventListener("click", () => callHost("import_presets"));
  get("export-presets").addEventListener("click", () => callHost("export_presets"));

  document.addEventListener("keydown", (event) => {
    if (event.defaultPrevented || event.repeat || event.ctrlKey || event.altKey || event.metaKey ||
        event.target.closest("input, select, textarea, [contenteditable]")) return;

    const key = event.key.toLowerCase();
    if (key === "escape" && !reset.disabled) {
      event.preventDefault();
      callHost("reset_pick");
    } else if (!get("preview-actions").hidden && key === "x" && !xray.hidden) {
      event.preventDefault();
      callHost("toggle_xray");
    } else if (!get("preview-actions").hidden && key === "e" && !exploded.hidden) {
      event.preventDefault();
      callHost("toggle_exploded");
    } else if (!apply.hidden && key === "enter" && !event.target.closest("button, summary, a[href]")) {
      event.preventDefault();
      applyJoint();
    }
  });

  if (typeof ResizeObserver === "function") {
    new ResizeObserver(drawDiagram).observe(canvas);
  } else {
    window.addEventListener("resize", drawDiagram);
  }
  colorScheme.addEventListener("change", () => {
    paintFamilyButtons();
    drawDiagram();
  });
  window.joineryStudio = { render };

  render({
    phase: "idle",
    status: "idle",
    tolerance_mm: 1,
    detail: window.sketchup ? null : "Buka Joinery Studio dari menu Ekstensi SketchUp."
  });
  callHost("panel_ready");
})();
