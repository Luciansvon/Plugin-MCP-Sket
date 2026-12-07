"use strict";

const byId = (id) => document.getElementById(id);
const sizeFormat = new Intl.NumberFormat("id-ID", { maximumFractionDigits: 3 });
const qtyFormat = new Intl.NumberFormat("id-ID", { maximumFractionDigits: 2 });
const rupiah = new Intl.NumberFormat("id-ID", { style: "currency", currency: "IDR", maximumFractionDigits: 0 });
const tabs = Array.from(document.querySelectorAll("[data-view]"));
const partForm = byId("part-form");
const shoppingForm = byId("shopping-form");
const ratesForm = byId("rates-form");
const canvas = byId("panel-image");
const segments = document.querySelector(".segments");
const main = document.querySelector("main");
const exportButton = byId("export");
const exportChoices = byId("export-choices");
const exportLabels = {
  cutlist: "CSV daftar potong", finishes: "CSV finishing", shopping: "CSV belanja", costs: "CSV biaya"
};
const edgeNames = ["left", "right", "top", "bottom"];
const formatSize = (x, y) => sizeFormat.format(x) + " × " + sizeFormat.format(y);
const formatPrice = (value) => value == null ? "—" : rupiah.format(value);

let report;
let selectedId;
let selectedView = "cutlist";
let sheetOptions = [];
let sequence = 0;
let pending = null;
let pendingForm = null;
let dirty = false;
let stale = false;

function setNotice(message = "", error = false) {
  const notice = byId("notice");
  notice.textContent = message;
  notice.hidden = !message;
  notice.dataset.tone = error ? "error" : "info";
}

function hasHost() {
  return typeof window.sketchup?.bom_command === "function";
}

function setExportOpen(open) {
  exportChoices.hidden = !open;
  exportButton.setAttribute("aria-expanded", String(open));
}

function setActions() {
  const busy = pending !== null;
  const hasReport = Boolean(report);
  const editable = !busy && !stale && hasReport;
  byId("report-toolbar").hidden = !hasReport;
  main.hidden = !hasReport;
  main.setAttribute("aria-busy", String(busy));
  byId("scan-selection").disabled = busy || !hasHost();
  byId("scan-model").disabled = busy || !hasHost();
  byId("save").disabled = !editable || !dirty;
  const exportable = report && {
    cutlist: report.parts.length, finishes: report.finishes.length,
    shopping: report.shopping.length, costs: report.costs.hpp != null
  }[selectedView];
  exportButton.disabled = !editable || !exportable;
  if (exportButton.disabled) setExportOpen(false);
  byId("export-current").textContent = exportLabels[selectedView];
  byId("export-quotation").hidden = selectedView !== "costs";
  const focusBtn = byId("focus-part");
  if (focusBtn) focusBtn.disabled = !editable || !selectedPart();
  for (const form of [partForm, shoppingForm, ratesForm]) {
    form.querySelector("button[type='submit']").disabled = !editable;
  }
}

function captureUnsavedDrafts(submittedForm) {
  if (!report?.settings) return null;

  const drafts = {};
  if (submittedForm !== "shopping") {
    const prices = {};
    for (const input of shoppingForm.querySelectorAll("[data-price]")) {
      const saved = report.settings.prices?.[input.dataset.price];
      const savedText = saved == null ? "" : String(saved);
      if (input.value !== savedText) prices[input.dataset.price] = input.value;
    }
    const stock = {};
    for (const key of ["sheet_width", "sheet_length", "kerf", "edge_waste", "glue_rate"]) {
      const savedText = String(report.settings[key] ?? "");
      if (shoppingForm.elements[key].value !== savedText) {
        stock[key] = shoppingForm.elements[key].value;
      }
    }
    const autoHw = shoppingForm.elements.auto_hardware;
    const autoHwDirty = autoHw.checked !== Boolean(report.settings.auto_hardware);
    if (Object.keys(prices).length > 0 || Object.keys(stock).length > 0 || autoHwDirty) {
      drafts.shopping = {
        prices,
        stock,
        auto_hardware: autoHwDirty ? autoHw.checked : null
      };
    }
  }

  if (submittedForm !== "rates") {
    const rates = {};
    for (const key of ["cut", "finish", "install"]) {
      const saved = report.settings.rates?.[key];
      const savedText = saved == null ? "" : String(saved);
      if (ratesForm.elements[key].value !== savedText) {
        rates[key] = ratesForm.elements[key].value;
      }
    }
    const extras = {};
    for (const key of ["margin_pct", "extra_cost"]) {
      const input = ratesForm.elements[key];
      if (!input) continue;
      const savedText = String(report.settings[key] ?? 0);
      if (input.value !== savedText) extras[key] = input.value;
    }
    if (Object.keys(rates).length > 0 || Object.keys(extras).length > 0) {
      drafts.rates = { rates, extras };
    }
  }
  return drafts;
}

function restoreUnsavedDrafts(drafts) {
  if (!drafts) return;

  if (drafts.shopping) {
    for (const input of shoppingForm.querySelectorAll("[data-price]")) {
      if (Object.prototype.hasOwnProperty.call(drafts.shopping.prices, input.dataset.price)) {
        input.value = drafts.shopping.prices[input.dataset.price];
      }
    }
    for (const [key, value] of Object.entries(drafts.shopping.stock)) {
      if (shoppingForm.elements[key]) shoppingForm.elements[key].value = value;
    }
    if (drafts.shopping.auto_hardware !== null) {
      shoppingForm.elements.auto_hardware.checked = drafts.shopping.auto_hardware;
    }
  }

  if (drafts.rates) {
    for (const [key, value] of Object.entries(drafts.rates.rates)) {
      if (ratesForm.elements[key]) ratesForm.elements[key].value = value;
    }
    for (const [key, value] of Object.entries(drafts.rates.extras)) {
      if (ratesForm.elements[key]) ratesForm.elements[key].value = value;
    }
  }
}

function request(action, data = {}, formKey = null) {
  if (!hasHost() || pending !== null) return;

  const id = ++sequence;
  pending = id;
  pendingForm = formKey;
  if (action === "scan") setNotice(data.scope === "model" ? "Memindai model terlihat…" : "Memindai pilihan…");
  setActions();
  try {
    window.sketchup.bom_command(JSON.stringify({ id, action, data }));
  } catch {
    pending = null;
    pendingForm = null;
    setNotice("Buka ulang BOM Workshop untuk menghubungkan panel.", true);
    setActions();
  }
}

window.bomHost = {
  reply(message) {
    if (message.id !== pending && message.id !== null) return;

    const submittedForm = pendingForm;
    pending = null;
    pendingForm = null;
    if (message.error) {
      setNotice(message.error, true);
    } else {
      const result = message.result;
      if (result.report) {
        const sameModel = report?.model === result.report.model;
        const drafts = sameModel && submittedForm ? captureUnsavedDrafts(submittedForm) : null;
        if (!sameModel) selectedId = undefined;
        report = result.report;
        stale = false;
        renderReport();
        restoreUnsavedDrafts(drafts);
      }
      if (typeof result.dirty === "boolean") dirty = result.dirty;
      setNotice(result.message);
    }
    setActions();
  },
  stale() {
    stale = true;
    setNotice("Model berubah. Pindai ulang sebelum mengedit atau ekspor.");
    setActions();
  },
  setSelection(payload) {
    if (!report || !Array.isArray(report.parts)) return;

    const ids = Array.isArray(payload) ? payload : payload?.ids;
    if (!Array.isArray(ids) || ids.length === 0) return;

    const idSet = new Set(ids);
    const matched = report.parts.find((part) => part.ids.some((id) => idSet.has(id)));
    if (!matched) return;

    selectedId = matched.ids.find((id) => idSet.has(id)) || matched.ids[0];
    renderInspector();
    const activeButton = byId("part-rows").querySelector("button[aria-pressed='true']");
    activeButton?.closest("tr")?.scrollIntoView({ block: "nearest" });
    setActions();
  }
};

function selectedPart() {
  return report?.parts.find((part) => part.ids.includes(selectedId));
}

function visibleTable(table, empty, count) {
  byId(table).hidden = count === 0;
  byId(empty).hidden = count !== 0;
}

function addCell(row, value, numeric = false) {
  const cell = row.insertCell();
  cell.textContent = value;
  if (numeric) cell.className = "numeric";
  return cell;
}

function rows(target, values, makeRow) {
  const body = byId(target);
  body.replaceChildren();
  for (const value of values) makeRow(body.insertRow(), value);
}

function renderParts() {
  const parts = report.parts;
  visibleTable("parts-table", "cutlist-empty", parts.length);
  byId("cutlist-empty").textContent = report.scope === "selection"
    ? "Pilih grup atau komponen panel di SketchUp, lalu pindai pilihan."
    : "Tampilkan panel di SketchUp, lalu pindai model lagi.";
  byId("part-count").textContent = parts.length ? qtyFormat.format(parts.reduce((sum, part) => sum + part.qty, 0)) + " panel" : "";
  if (!selectedPart()) selectedId = parts[0]?.ids[0];

  rows("part-rows", parts, (row, part) => {
    const button = document.createElement("button");
    button.type = "button";
    button.className = "part-button";
    button.dataset.partId = part.ids[0];
    button.setAttribute("aria-controls", "inspector");
    button.textContent = part.name;
    const detail = document.createElement("small");
    detail.textContent = [part.code, part.tag].filter(Boolean).join(" · ");
    button.append(detail);
    button.addEventListener("click", () => {
      selectedId = part.ids[0];
      renderInspector();
    });
    row.insertCell().append(button);
    addCell(row, part.cut_x == null ? "Cek edging" : formatSize(part.cut_x, part.cut_y), true);
    addCell(row, qtyFormat.format(part.qty), true);
  });
  renderInspector();
}

function renderInspector() {
  const part = selectedPart();
  byId("inspector").hidden = !part;
  if (!part) return;

  for (const button of byId("part-rows").querySelectorAll("button")) {
    const active = part.ids.includes(button.dataset.partId);
    button.setAttribute("aria-pressed", String(active));
    button.closest("tr").toggleAttribute("data-current", active);
  }
  byId("part-title").textContent = part.name;
  byId("part-caption").textContent = part.code + " · " + part.material + " · " + sizeFormat.format(part.thickness) + " mm";
  byId("selected-qty").textContent = qtyFormat.format(part.qty) + " pcs";
  byId("size-finished").textContent = formatSize(part.x, part.y) + " mm";
  byId("size-cut").textContent = part.cut_x == null ? "Cek edging" : formatSize(part.cut_x, part.cut_y) + " mm";
  canvas.closest("figure").hidden = part.cut_x == null;
  byId("grain-caption").textContent = part.grain === "none" ? "Serat bebas" : "Serat ∥ sumbu " + part.grain.toUpperCase();
  edgeNames.forEach((key, index) => { partForm.elements[key].value = part.edges[index]; });
  partForm.elements.material.value = part.material;
  partForm.elements.grain.value = part.grain;
  partForm.elements.front.value = part.faces[0];
  partForm.elements.back.value = part.faces[1];
  partForm.elements.door.checked = part.door;
  partForm.elements.note.value = part.note;
  if (partForm.elements.drawer) partForm.elements.drawer.checked = Boolean(part.drawer);
  drawPart(part);
}

function drawPart(part) {
  const width = canvas.clientWidth;
  const height = canvas.clientHeight;
  if (width < 100 || height === 0 || part.cut_x == null) return;

  canvas.setAttribute("aria-label", part.name + ", ukuran potong " + formatSize(part.cut_x, part.cut_y) + " mm");
  const dpr = window.devicePixelRatio || 1;
  canvas.width = Math.round(width * dpr);
  canvas.height = Math.round(height * dpr);
  const ctx = canvas.getContext("2d");
  ctx.scale(dpr, dpr);
  const scale = Math.min((width - 74) / (part.cut_x + part.cut_y * .46), (height - 55) / (part.cut_x * .15 + part.cut_y * .52));
  const w = part.cut_x * scale;
  const h = part.cut_y * scale;
  const x = (width - w - h * .46) / 2 + 5;
  const y = (height - w * .15 - h * .52) / 2 - 5;
  const a = [x + h * .46, y];
  const b = [a[0] + w, y + w * .15];
  const d = [x, y + h * .52];
  const c = [d[0] + w, d[1] + w * .15];
  const thickness = Math.min(17, Math.max(5, part.thickness * .58));
  const lower = ([px, py], offset = thickness) => [px, py + offset];

  function face(color, points) {
    ctx.fillStyle = color;
    ctx.beginPath();
    ctx.moveTo(...points[0]);
    for (const coordinate of points.slice(1)) ctx.lineTo(...coordinate);
    ctx.closePath();
    ctx.fill();
  }

  function stroke(start, end, color, lineWidth = 1) {
    ctx.strokeStyle = color;
    ctx.lineWidth = lineWidth;
    ctx.beginPath();
    ctx.moveTo(...start);
    ctx.lineTo(...end);
    ctx.stroke();
  }

  ctx.save();
  ctx.shadowColor = "#2c201b55";
  ctx.shadowBlur = 13;
  ctx.shadowOffsetY = 6;
  face("#9b704d", [lower(a), lower(b), lower(c), lower(d)]);
  ctx.restore();
  face("#b28860", [d, c, lower(c), lower(d)]);
  face("#9a704a", [c, b, lower(b), lower(c)]);
  for (let depth = 2; depth < thickness; depth += 2) {
    stroke(lower(d, depth), lower(c, depth), depth % 4 === 0 ? "#775638" : "#e5bd90");
    stroke(lower(b, depth), lower(c, depth), depth % 4 === 0 ? "#755638" : "#d1a477");
  }
  const veneer = ctx.createLinearGradient(...a, ...c);
  veneer.addColorStop(0, "#f0d4af");
  veneer.addColorStop(1, "#cfa379");
  face(veneer, [a, b, c, d]);
  ctx.save();
  ctx.clip();
  ctx.transform(b[0] - a[0], b[1] - a[1], d[0] - a[0], d[1] - a[1], ...a);
  if (part.grain === "x") ctx.transform(0, 1, 1, 0, 0, 0);
  for (let stripe = 0; stripe < 68; stripe += 1) {
    const offset = stripe / 67;
    const wave = Math.sin(stripe * 2.31) * .012;
    ctx.beginPath();
    ctx.moveTo(offset, 0);
    ctx.bezierCurveTo(offset + wave, .35, offset - wave, .66, offset, 1);
    ctx.lineWidth = .0015;
    ctx.strokeStyle = stripe % 3 === 0 ? "#ffe7cb80" : "#70482732";
    ctx.stroke();
  }
  ctx.restore();
  [[a, d], [b, c], [a, b], [d, c]].forEach(([first, second], index) => {
    if (part.edges[index] > 0) {
      stroke(first, second, "#eff5ffb0", 4);
      stroke(first, second, "#2862b3", 2);
    }
  });

  const ink = getComputedStyle(canvas).color;
  ctx.font = "600 11px Segoe UI, sans-serif";
  ctx.textAlign = "center";
  [[a, b, 0, -13, part.cut_x], [a, d, -14, -5, part.cut_y]].forEach(([p, q, ox, oy, value]) => {
    const start = [p[0] + ox, p[1] + oy];
    const end = [q[0] + ox, q[1] + oy];
    stroke(p, start, ink);
    stroke(start, end, ink);
    stroke(q, end, ink);
    ctx.fillStyle = ink;
    ctx.fillText(sizeFormat.format(value), (start[0] + end[0]) / 2 + (ox ? -14 : 0), (start[1] + end[1]) / 2 - 6);
  });
}

function renderFinishes() {
  visibleTable("finishes-table", "finishes-empty", report.finishes.length);
  rows("finish-rows", report.finishes, (row, finish) => {
    addCell(row, finish.code + " · " + finish.name);
    addCell(row, finish.side);
    addCell(row, finish.material);
    addCell(row, qtyFormat.format(finish.area), true);
  });
}

function renderShopping() {
  visibleTable("shopping-form", "shopping-empty", report.shopping.length);
  rows("shopping-rows", report.shopping, (row, item) => {
    const name = addCell(row, item.name);
    const need = document.createElement("small");
    need.textContent = qtyFormat.format(item.need) + " " + item.need_unit;
    name.append(need);
    addCell(row, qtyFormat.format(item.buy) + " " + item.unit, true);
    const price = document.createElement("input");
    price.type = "number";
    price.min = "0";
    price.max = "1000000000";
    price.step = "1";
    price.dataset.price = item.id;
    price.setAttribute("aria-label", "Harga " + item.name + " per " + item.unit);
    price.value = item.price ?? "";
    row.insertCell().append(price);
  });
  for (const key of ["sheet_width", "sheet_length", "kerf", "edge_waste", "glue_rate"]) {
    shoppingForm.elements[key].value = report.settings[key];
  }
  shoppingForm.elements.auto_hardware.checked = report.settings.auto_hardware;

  const layoutSelect = byId("layout-select");
  const previousSelection = sheetOptions[Number(layoutSelect.value)];
  const previousIndex = layoutSelect.value;
  sheetOptions = report.layouts.flatMap((layout) => layout.sheets.map((sheet, index) => ({ layout, sheet, index })));
  byId("layout-inspector").hidden = sheetOptions.length === 0;
  layoutSelect.replaceChildren(...sheetOptions.map(({ layout, index }, value) =>
    new Option(layout.name + " · Lembar " + (index + 1), String(value))
  ));
  if (sheetOptions.length > 0) {
    let nextIndex = -1;
    if (previousSelection) {
      nextIndex = sheetOptions.findIndex(
        ({ layout, index }) => layout.id === previousSelection.layout.id && index === previousSelection.index
      );
    }
    if (nextIndex < 0 && previousIndex !== "" && Number(previousIndex) >= 0 && Number(previousIndex) < sheetOptions.length) {
      nextIndex = Number(previousIndex);
    }
    layoutSelect.value = String(nextIndex >= 0 ? nextIndex : 0);
  }
  renderSheet();
}

function renderSheet() {
  const option = sheetOptions[Number(byId("layout-select").value)];
  if (!option) return;

  const { layout, sheet, index } = option;
  const image = byId("sheet-image");
  image.style.width = "min(80%, " + Math.round(265 * layout.width / layout.length) + "px)";
  image.style.aspectRatio = layout.width + "/" + layout.length;
  const pieces = sheet.pieces.map((piece) => {
    const element = document.createElement("span");
    element.className = "piece";
    element.textContent = piece.code;
    element.style.left = (piece.x / layout.width * 100) + "%";
    element.style.top = (piece.y / layout.length * 100) + "%";
    element.style.width = (piece.w / layout.width * 100) + "%";
    element.style.height = (piece.h / layout.length * 100) + "%";
    return element;
  });
  image.replaceChildren(...pieces);
  image.setAttribute("aria-label", "Pola potong " + sheet.pieces.map((piece) => piece.code).join(", "));
  byId("stock-caption").textContent = formatSize(layout.width, layout.length) + " mm · Kerf " + sizeFormat.format(report.settings.kerf) + " mm";
  const eff = sheet.efficiency_pct != null ? sizeFormat.format(sheet.efficiency_pct) + "%" : "-";
  const waste = sheet.waste_pct != null ? sizeFormat.format(sheet.waste_pct) + "%" : "-";
  byId("sheet-caption").textContent =
    sheet.pieces.length + " part · Lembar " + (index + 1) + "/" + layout.sheets.length +
    " · Terpakai " + eff + " · Sisa " + waste;
  const effFill = byId("sheet-eff-fill");
  if (effFill) effFill.style.width = Math.max(0, Math.min(100, Number(sheet.efficiency_pct || 0))) + "%";
}

function missingPrice() {
  return report.shopping.find(({ price, buy }) => price == null && buy > 0);
}

function missingRate() {
  return report.costs.labor_lines.find(({ rate }) => rate == null);
}

function renderCosts() {
  const costs = report.costs;
  byId("hpp").textContent = formatPrice(costs.hpp);
  byId("purchase-total").textContent = formatPrice(costs.materials);
  byId("labor-total").textContent = formatPrice(costs.labor);
  byId("selling-price").textContent = formatPrice(costs.selling_price);
  byId("margin-amount").textContent = costs.margin_amount == null ? "—" : rupiah.format(costs.margin_amount) + " (" + sizeFormat.format(costs.margin_pct || 0) + "%)";
  byId("extra-amount").textContent = rupiah.format(costs.extra_cost || 0);
  const incomplete = costs.missing.length;
  const warnings = report.warnings.length;
  const status = incomplete ? `${incomplete} harga atau tarif belum diisi.` :
    warnings ? "Perbaiki peringatan sebelum menghitung HPP." :
      report.shopping.length ? "" : "Pindai komponen untuk menghitung HPP.";
  byId("cost-status").hidden = !status;
  byId("cost-status-text").textContent = status;
  byId("fill-prices").hidden = !missingPrice();
  byId("fill-rates").hidden = !missingRate();
  byId("review-warnings").hidden = !warnings || Boolean(incomplete);
  for (const key of ["cut", "finish", "install"]) ratesForm.elements[key].value = report.settings.rates[key] ?? "";
  if (ratesForm.elements.margin_pct) ratesForm.elements.margin_pct.value = report.settings.margin_pct ?? 0;
  if (ratesForm.elements.extra_cost) ratesForm.elements.extra_cost.value = report.settings.extra_cost ?? 0;
}

function renderReport() {
  const modelLabel = byId("model-label");
  modelLabel.textContent = report.model + " · " + (report.scope === "selection" ? "Pilihan SketchUp" : "Model terlihat");
  modelLabel.hidden = false;
  byId("warnings").hidden = report.warnings.length === 0;
  byId("warning-label").textContent = report.warnings.length + " peringatan hasil pindai";
  byId("warning-list").replaceChildren(...report.warnings.map((warning) => {
    const item = document.createElement("li");
    item.textContent = warning;
    return item;
  }));
  renderParts();
  renderFinishes();
  renderShopping();
  renderCosts();
}

function moveLens() {
  const current = tabs.find((tab) => tab.dataset.view === selectedView);
  for (const [key, value] of Object.entries({
    top: current.offsetTop, left: current.offsetLeft, width: current.offsetWidth, height: current.offsetHeight
  })) segments.style.setProperty("--lens-" + key, value + "px");
  segments.dataset.lens = "";
}

function showView(view) {
  selectedView = view;
  setExportOpen(false);
  for (const tab of tabs) {
    const current = tab.dataset.view === view;
    tab.setAttribute("aria-pressed", String(current));
    byId(tab.dataset.view).hidden = !current;
  }
  if (view === "cutlist" && selectedPart()) drawPart(selectedPart());
  moveLens();
  setActions();
}

for (const tab of tabs) tab.addEventListener("click", () => showView(tab.dataset.view));

partForm.addEventListener("submit", (event) => {
  event.preventDefault();
  const part = selectedPart();
  if (!part) return;

  const field = partForm.elements;
  request("part", { code: part.code, values: {
    edges: edgeNames.map((key) => field[key].valueAsNumber), material: field.material.value,
    grain: field.grain.value, faces: [field.front.value, field.back.value],
    note: field.note.value, door: field.door.checked, drawer: Boolean(field.drawer?.checked)
  } }, "part");
});

shoppingForm.addEventListener("submit", (event) => {
  event.preventDefault();
  const settings = { ...report.settings, prices: { ...report.settings.prices } };
  for (const input of shoppingForm.querySelectorAll("[data-price]")) {
    settings.prices[input.dataset.price] = input.value === "" ? null : input.valueAsNumber;
  }
  for (const key of ["sheet_width", "sheet_length", "kerf", "edge_waste", "glue_rate"]) {
    settings[key] = shoppingForm.elements[key].valueAsNumber;
  }
  settings.auto_hardware = shoppingForm.elements.auto_hardware.checked;
  request("settings", settings, "shopping");
});

ratesForm.addEventListener("submit", (event) => {
  event.preventDefault();
  const rates = {};
  for (const key of ["cut", "finish", "install"]) {
    const input = ratesForm.elements[key];
    rates[key] = input.value === "" ? null : input.valueAsNumber;
  }
  const margin_pct = ratesForm.elements.margin_pct?.valueAsNumber;
  const extra_cost = ratesForm.elements.extra_cost?.valueAsNumber;
  request("settings", {
    ...report.settings,
    rates,
    margin_pct: Number.isFinite(margin_pct) ? margin_pct : 0,
    extra_cost: Number.isFinite(extra_cost) ? extra_cost : 0
  }, "rates");
});

byId("layout-select").addEventListener("change", renderSheet);
byId("scan-selection").addEventListener("click", () => request("scan", { scope: "selection" }));
byId("scan-model").addEventListener("click", () => request("scan", { scope: "model" }));
byId("save").addEventListener("click", () => request("save"));
exportButton.addEventListener("click", () => setExportOpen(exportChoices.hidden));
byId("export-current").addEventListener("click", () => request("export", { view: selectedView }));
byId("export-quotation").addEventListener("click", () => request("export", { view: "quotation" }));
byId("export-picker").addEventListener("keydown", (event) => {
  if (event.key !== "Escape" || exportChoices.hidden) return;
  setExportOpen(false);
  exportButton.focus();
});
byId("export-picker").addEventListener("focusout", (event) => {
  if (!event.currentTarget.contains(event.relatedTarget)) setExportOpen(false);
});
byId("fill-prices").addEventListener("click", () => {
  const item = missingPrice();
  if (!item) return;
  showView("shopping");
  shoppingForm.querySelector(`[data-price="${CSS.escape(item.id)}"]`)?.focus();
});
byId("fill-rates").addEventListener("click", () => {
  const line = missingRate();
  if (line) ratesForm.elements.namedItem(line.id)?.focus();
});
byId("review-warnings").addEventListener("click", () => {
  byId("warnings").open = true;
  byId("warning-label").focus();
});
byId("focus-part")?.addEventListener("click", () => {
  const part = selectedPart();
  if (part) request("focus", { ids: part.ids });
});
new ResizeObserver(moveLens).observe(segments);
new ResizeObserver(() => { if (selectedPart()) drawPart(selectedPart()); }).observe(canvas);
window.matchMedia("(prefers-color-scheme: dark)").addEventListener("change", () => {
  if (selectedPart()) drawPart(selectedPart());
});
moveLens();
setActions();
if (hasHost()) request("scan", { scope: "selection" });
else setNotice("Buka Extensions → BOM Workshop di SketchUp untuk memindai model.");
