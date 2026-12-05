"use strict";

const byId = (id) => document.getElementById(id);
const navigation = [...document.querySelectorAll("[data-view]")];
const shortcuts = [...document.querySelectorAll("[data-command]")];
const prompt = byId("prompt");
const composer = byId("composer");
const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
const pending = new Map();
const viewNames = {
  isometrik: "isometric",
  isometric: "isometric",
  depan: "front",
  front: "front",
  kanan: "right",
  right: "right",
  atas: "top",
  top: "top",
};
const commandLabels = {
  get_model_info: "Baca model",
  create_box: "Buat balok",
  create_cylinder: "Buat silinder",
  create_polygon: "Buat poligon",
  move_group: "Geser grup",
  rotate_group: "Putar grup",
  scale_group: "Skala grup",
  duplicate_group: "Gandakan grup",
  rename_group: "Ganti nama grup",
  delete_group: "Hapus grup",
  create_material: "Buat material",
  create_textured_material: "Buat material tekstur",
  apply_material: "Pasang material",
  list_materials: "Daftar material",
  import_asset: "Impor aset 3D",
  export_model: "Ekspor model 3D",
  push_render_preview: "Pratinjau render studio",
  get_selection: "Baca pilihan layar",
  select_group: "Sorot grup",
  set_camera: "Atur kamera",
  render_view: "Render preview",
  undo: "Batalkan langkah",
  run_batch: "Jalankan paket",
  list_ecosystem_plugins: "Daftar pengaya ekosistem",
  call_plugin_tool: "Alat pengaya ekosistem",
  reload_ecosystem_plugins: "Muat ulang pengaya ekosistem",
};
const errors = {
  no_active_model: "Buka dokumen SketchUp untuk menjalankan aksi.",
  model_changed: "Model aktif berubah. Periksa namanya lalu ulangi aksi.",
  editing_group: "Keluar dari mode edit grup, lalu coba lagi.",
  already_exists: "Nama tersebut sudah dipakai. Gunakan nama lain.",
  panel_timeout: "SketchUp belum merespons. Cek model sebelum mengulang aksi.",
  invalid_arguments: "Format atau rentang nilai perintah tidak valid.",
  not_found: "Grup atau material yang diminta tidak ditemukan.",
  group_locked: "Grup terkunci di SketchUp. Buka kunci sebelum mengubahnya.",
  command_busy: "SketchUp sedang memproses perintah lain. Tunggu sebentar.",
  operation_failed: "SketchUp gagal menyelesaikan operasi ini.",
  read_only_mode: "Mode hanya lihat aktif. Matikan kunci untuk mengubah model.",
  bridge_already_active: "Bridge MCP sudah aktif di jendela SketchUp lain.",
  unknown_command: "Perintah tidak dikenali oleh extension SketchUp.",
  file_not_found: "Berkas aset atau tekstur tidak ditemukan di komputer.",
  unsupported_format: "Format berkas 3D ini belum didukung versi SketchUp Anda.",
  plugin_not_installed: "Pengaya ekosistem yang diminta belum terpasang di SketchUp.",
  unknown_plugin_tool: "Alat pada pengaya ekosistem tersebut tidak ditemukan.",
};

let requestId = 0;
let bridgeRunning = false;
let readOnlyMode = false;
let model = null;
let ecosystemPlugins = [];
let running = false;
let groupsLoading = false;
let nextOffset = null;
const galleryShots = [];
let activeShotIndex = -1;

window.BimaSketPanel = Object.freeze({
  receive(response) {
    const request = pending.get(response.id);
    if (!request) return;
    pending.delete(response.id);
    clearTimeout(request.timeout);
    if (response.error) request.reject(response.error);
    else request.resolve(response.result);
  },
  syncStatus(status) {
    updateStatus(status);
    byId("connection").disabled = false;
    byId("readonly-toggle").disabled = false;
  },
  pushActivity(entry) {
    const command = entry.command;
    const label = commandLabels[command] || command;
    const complete = beginActivity(label, "AI");
    if (entry.error) {
      complete("error", errorMessage(entry.error));
      return;
    }
    if (command === "render_view" && entry.result && !entry.result.preview_pushed) {
      const hasImage = !!(entry.result.image_base64 || entry.result.png_base64);
      const currentPath = byId("preview-path")?.value || "";
      const imageVisible = !byId("preview-image")?.hidden;
      if (hasImage || !(imageVisible && entry.result.path && currentPath === entry.result.path)) {
        showPreview(entry.result);
      }
    }
    complete("done", resultText(command, entry.result || {}));
  },
  pushPreview(payload) {
    if (!payload) return;
    showPage("preview", false);
    const stage = payload.stage || "done";
    const progress = Math.max(0, Math.min(100, Number(payload.progress || 0)));
    const label = payload.label || "Render studio";
    const box = byId("render-progress");
    const track = box?.querySelector(".progress-track");

    if (box && stage === "rendering") {
      box.hidden = false;
      byId("render-progress-label").textContent = label;
      byId("render-progress-pct").textContent = progress + "%";
      byId("render-progress-bar").style.width = progress + "%";
      if (track) track.setAttribute("aria-valuenow", String(progress));
    } else if (box) {
      box.hidden = true;
    }

    if (payload.path || payload.image_base64 || payload.png_base64) {
      showPreview(payload);
      if (stage === "done" && (payload.image_base64 || payload.png_base64)) {
        addGalleryShot({
          label,
          path: payload.path || "",
          width_px: payload.width_px || 1280,
          height_px: payload.height_px || 960,
          image_base64: payload.image_base64 || payload.png_base64,
          mime_type: payload.mime_type || "image/png",
        });
      }
    }
  },
});

function host(action, args = {}) {
  return new Promise((resolve, reject) => {
    if (typeof window.sketchup?.panel_request !== "function") {
      reject({ message: "Buka panel dari menu Extensions di SketchUp." });
      return;
    }
    const id = String(++requestId);
    const timeout = setTimeout(() => {
      pending.delete(id);
      reject({ code: "panel_timeout" });
    }, 35000);
    pending.set(id, { resolve, reject, timeout });
    try {
      window.sketchup.panel_request(JSON.stringify({ id, action, arguments: args }));
    } catch (error) {
      clearTimeout(timeout);
      pending.delete(id);
      reject(error);
    }
  });
}

function showNotice(message = "", tone = "error") {
  const notice = byId("notice");
  notice.textContent = message;
  notice.dataset.tone = tone;
  notice.hidden = !message;
}

function errorMessage(error) {
  return errors[error.code] || error.message || "Aksi gagal. Periksa Ruby Console.";
}

function updateStatus(status) {
  bridgeRunning = !!status.bridge_running;
  readOnlyMode = !!status.read_only;
  model = status.model;

  const button = byId("connection");
  button.setAttribute("aria-pressed", String(bridgeRunning));
  button.title = bridgeRunning ? "Matikan bridge MCP" : "Aktifkan bridge MCP";
  byId("connection-text").textContent = bridgeRunning ? "MCP aktif" : "MCP nonaktif";

  const lockButton = byId("readonly-toggle");
  lockButton.setAttribute("aria-pressed", String(readOnlyMode));
  lockButton.title = readOnlyMode ? "Matikan kunci hanya lihat" : "Aktifkan mode hanya lihat";
  byId("readonly-text").textContent = readOnlyMode ? "Hanya lihat" : "Mode ubah";

  byId("model-label").textContent = model
    ? (model.title || "Model tanpa judul") + (model.editing_group ? " · Edit grup" : " · mm")
    : "Belum ada model aktif";

  if (Array.isArray(status.ecosystem_plugins)) {
    ecosystemPlugins = status.ecosystem_plugins;
  }
  renderEcosystemPlugins(ecosystemPlugins);
}

function renderEcosystemPlugins(plugins) {
  const box = byId("ecosystem-box");
  const list = byId("ecosystem-list");
  if (!box || !list) return;
  list.replaceChildren();
  if (!Array.isArray(plugins) || plugins.length === 0) {
    box.hidden = true;
    return;
  }
  box.hidden = false;
  plugins.forEach((plugin) => {
    const label = `${plugin.name} v${plugin.version} · ${plugin.tool_count} alat`;
    if (plugin.can_open_panel) {
      const btn = document.createElement("button");
      btn.type = "button";
      btn.className = "ecosystem-chip ecosystem-chip-btn";
      btn.textContent = label;
      btn.title = `Buka panel ${plugin.name}`;
      btn.addEventListener("click", async () => {
        showNotice();
        try {
          await host("open_plugin_panel", { plugin_id: plugin.id });
        } catch (error) {
          showNotice(errorMessage(error));
        }
      });
      list.append(btn);
      return;
    }
    const chip = document.createElement("span");
    chip.className = "ecosystem-chip";
    chip.textContent = label;
    list.append(chip);
  });
}

async function refreshStatus() {
  try {
    updateStatus(await host("status"));
    byId("connection").disabled = false;
    byId("readonly-toggle").disabled = false;
  } catch (error) {
    byId("model-label").textContent = "SketchUp belum terhubung";
    showNotice(errorMessage(error));
  }
}

function showPage(name, load = true) {
  const index = navigation.findIndex((button) => button.dataset.view === name);
  navigation.forEach((button) => {
    const selected = button.dataset.view === name;
    if (selected) button.setAttribute("aria-current", "page");
    else button.removeAttribute("aria-current");
    byId(button.dataset.view).hidden = !selected;
  });
  byId("dock").hidden = name !== "actions";
  const step = parseFloat(getComputedStyle(document.documentElement).getPropertyValue("--rail-step"));
  byId("rail-indicator").style.transform = "translateY(" + index * step + "px)";
  showNotice();
  if (name === "model" && load && !running) loadGroups();
}

function beginActivity(title, source = "") {
  const item = document.createElement("li");
  const header = document.createElement("div");
  const heading = document.createElement("strong");
  const text = document.createElement("span");
  item.dataset.state = "pending";
  item.classList.add("entering");
  item.addEventListener("animationend", () => item.classList.remove("entering"), { once: true });
  header.className = "activity-head";
  heading.textContent = title;
  header.append(heading);
  if (source) {
    const badge = document.createElement("span");
    badge.className = "source-tag";
    badge.textContent = source;
    header.append(badge);
  }
  text.textContent = "Menjalankan…";
  item.append(header, text);
  const list = byId("activity");
  list.prepend(item);
  byId("activity-empty").hidden = true;
  // Keep the session history bounded in long-running SketchUp windows.
  if (list.children.length > 40) list.lastElementChild.remove();
  return (state, message) => {
    item.dataset.state = state;
    text.textContent = message;
  };
}

const number = "[+-]?(?:\\d+(?:[.,]\\d+)?|[.,]\\d+)";
const separator = "\\s*[x×]\\s*";
const dimension = "(" + number + ")";
const triple = dimension + separator + dimension + separator + dimension;
const originSuffix = "(?:\\s+di\\s+" + triple + "(?:\\s*mm)?)?";
const sizeName = "(?:\\s*mm)?" + originSuffix + "(?:\\s+nama\\s+(.+))?$";
const boxPattern = new RegExp("^buat\\s+balok\\s+" + triple + sizeName, "i");
const cylinderPattern = new RegExp("^buat\\s+silinder\\s+" + dimension + separator + dimension + sizeName, "i");
const movePattern = new RegExp("^geser\\s+([1-9]\\d*)\\s+" + triple + "(?:\\s*mm)?$", "i");
const rotatePattern = new RegExp("^putar\\s+([1-9]\\d*)\\s+([xyz])\\s+" + dimension + "(?:\\s*deg|°)?$", "i");
const scaleTriplePattern = new RegExp("^skala\\s+([1-9]\\d*)\\s+" + triple + "$", "i");
const scaleUniformPattern = new RegExp("^skala\\s+([1-9]\\d*)\\s+" + dimension + "$", "i");
const duplicatePattern = new RegExp("^gandakan\\s+([1-9]\\d*)(?:\\s+" + triple + "(?:\\s*mm)?)?(?:\\s*[x×]\\s*(\\d+))?$", "i");
const materialPattern = new RegExp("^buat\\s+material\\s+(.+?)\\s+(#[0-9a-f]{6})(?:\\s+opasitas\\s+" + dimension + ")?$", "i");
const toNumber = (value) => Number(value.replace(",", "."));

function parseOrigin(values) {
  return values[0] !== undefined ? values.map(toNumber) : [0, 0, 0];
}

function parseCommand(value) {
  let match = value.match(boxPattern);
  if (match) {
    const [width_mm, depth_mm, height_mm] = match.slice(1, 4).map(toNumber);
    const origin_mm = parseOrigin(match.slice(4, 7));
    return ["create_box", { width_mm, depth_mm, height_mm, origin_mm, name: match[7] || "Balok" }];
  }
  match = value.match(cylinderPattern);
  if (match) {
    const [radius_mm, height_mm] = match.slice(1, 3).map(toNumber);
    const origin_mm = parseOrigin(match.slice(3, 6));
    return ["create_cylinder", { radius_mm, height_mm, origin_mm, name: match[6] || "Silinder" }];
  }
  match = value.match(movePattern);
  if (match) return ["move_group", { group_id: match[1], delta_mm: match.slice(2, 5).map(toNumber) }];
  match = value.match(rotatePattern);
  if (match) return ["rotate_group", { group_id: match[1], axis: match[2].toLowerCase(), angle_deg: toNumber(match[3]) }];
  match = value.match(scaleTriplePattern);
  if (match) return ["scale_group", { group_id: match[1], factors: match.slice(2, 5).map(toNumber) }];
  match = value.match(scaleUniformPattern);
  if (match) {
    const factor = toNumber(match[2]);
    return ["scale_group", { group_id: match[1], factors: [factor, factor, factor] }];
  }
  match = value.match(duplicatePattern);
  if (match) {
    const delta_mm = match[2] !== undefined ? match.slice(2, 5).map(toNumber) : [0, 0, 0];
    const count = match[5] !== undefined ? Number(match[5]) : 1;
    return ["duplicate_group", { group_id: match[1], delta_mm, count }];
  }
  match = value.match(/^ganti\s+nama\s+([1-9]\d*)\s+(.+)$/i);
  if (match) return ["rename_group", { group_id: match[1], name: match[2].trim() }];
  match = value.match(/^hapus\s+([1-9]\d*)$/i);
  if (match) return ["delete_group", { group_id: match[1] }];
  match = value.match(materialPattern);
  if (match) {
    const opacity = match[3] !== undefined ? toNumber(match[3]) : 1.0;
    return ["create_material", { name: match[1], color_hex: match[2], opacity }];
  }
  match = value.match(/^pasang\s+material\s+(.+?)\s+ke\s+([1-9]\d*)$/i);
  if (match) return ["apply_material", { material_name: match[1], group_id: match[2] }];
  match = value.match(/^kamera\s+(isometrik|isometric|depan|front|kanan|right|atas|top)(?:\s+(perspektif|sejajar))?$/i);
  if (match) {
    const perspective = (match[2] || "").toLowerCase() === "perspektif";
    return ["set_camera", { view: viewNames[match[1].toLowerCase()], perspective }];
  }
  if (/^(render\s+preview|preview|pratinjau)$/i.test(value)) return ["render_view", {}];
  if (/^(batal|undo)$/i.test(value)) return ["undo", {}];
  if (/^status$/i.test(value)) return ["get_model_info", {}];
  return null;
}

function resultText(command, result) {
  if (command === "get_model_info") return (result.title || "Model tanpa judul") + " · SketchUp " + result.sketchup_version;
  if (command === "set_camera") return "Kamera " + result.view + (result.perspective ? " · Perspektif" : " · Sejajar");
  if (command === "create_material") return result.name + " · " + result.color_hex;
  if (command === "create_textured_material") return result.name + (result.pbr ? " · PBR" : " · Tekstur");
  if (command === "export_model") return (result.format || "3D").toUpperCase() + " · tersimpan";
  if (command === "push_render_preview") return (result.label || "Render studio") + " · " + (result.progress || 0) + "%";
  if (command === "render_view") return result.width_px + " × " + result.height_px + " px · PNG tersimpan";
  if (command === "delete_group") return "Grup ID " + result.id + " dihapus";
  if (command === "duplicate_group") return (result.groups?.length || 0) + " salinan dibuat";
  if (command === "undo") return "Langkah terakhir dibatalkan";
  if (command === "list_materials") return (result.materials?.length || 0) + " material";
  if (command === "get_selection") return (result.groups?.length || 0) + " grup dipilih";
  if (command === "run_batch") return (result.name || "Paket") + " · " + (result.results?.length || 0) + " langkah";
  if (command === "list_ecosystem_plugins") return (result.plugins?.length || 0) + " pengaya terdaftar";
  if (command === "call_plugin_tool") return (result.plugin_id || "Pengaya") + "." + (result.tool_name || "alat");
  if (command === "reload_ecosystem_plugins") {
    const items = result.results || [];
    const okCount = items.filter((item) => item.status === "reloaded").length;
    return okCount + " dari " + items.length + " pengaya dimuat ulang";
  }
  if (!result.bounds_mm) return "Selesai";
  const material = result.material ? " · " + result.material : "";
  return groupSize(result) + " · ID " + result.id + material;
}

async function runCommand(command, args, title) {
  if (running) return false;
  running = true;
  byId("run").disabled = true;
  byId("render-preview").disabled = true;
  byId("undo-quick").disabled = true;
  byId("refresh-groups").disabled = true;
  const complete = beginActivity(title);
  showNotice();
  try {
    if (!model && command !== "get_model_info") await refreshStatus();
    if (!model && command !== "get_model_info") throw { code: "no_active_model" };
    const argumentsForModel = command === "get_model_info" ? args : { ...args, model_id: model.model_id };
    const result = await host("command", { command, arguments: argumentsForModel });
    if (command === "get_model_info") {
      updateStatus({
        bridge_running: bridgeRunning,
        read_only: readOnlyMode,
        model: result,
        ecosystem_plugins: ecosystemPlugins,
      });
    }
    if (command === "render_view") {
      showPreview(result);
      showPage("preview");
    }
    complete("done", resultText(command, result));
    return true;
  } catch (error) {
    const message = errorMessage(error);
    complete("error", message);
    showNotice(message);
    if (error.code === "model_changed") await refreshStatus();
    return false;
  } finally {
    running = false;
    byId("run").disabled = false;
    byId("render-preview").disabled = false;
    byId("undo-quick").disabled = false;
    byId("refresh-groups").disabled = false;
  }
}

function showPreview(result) {
  const image = byId("preview-image");
  const placeholder = byId("preview-empty");
  const encoded = result.image_base64 || result.png_base64;
  const mime = result.mime_type || "image/png";
  const widthPx = result.width_px || 1280;
  const heightPx = result.height_px || 960;
  image.width = widthPx;
  image.height = heightPx;
  image.hidden = !encoded;
  placeholder.hidden = !!encoded;
  if (encoded) image.src = "data:" + mime + ";base64," + encoded;
  else placeholder.lastElementChild.textContent = "Gambar tersimpan. Buka file dari lokasi di bawah.";
  byId("preview-path").value = result.path || "";
  const fmt = mime === "image/jpeg" ? "JPEG" : "PNG";
  byId("preview-size").textContent = fmt + " · " + widthPx + " × " + heightPx + " px";
  byId("preview-file").hidden = !result.path;
}

function addGalleryShot(shot) {
  const existing = galleryShots.findIndex((item) => item.path && item.path === shot.path);
  if (existing >= 0) {
    galleryShots[existing] = shot;
    activeShotIndex = existing;
  } else {
    galleryShots.unshift(shot);
    if (galleryShots.length > 8) galleryShots.pop();
    activeShotIndex = 0;
  }
  renderGallery();
}

function renderGallery() {
  const strip = byId("preview-gallery");
  if (!strip) return;
  strip.replaceChildren();
  strip.hidden = galleryShots.length < 2;
  if (strip.hidden) return;
  galleryShots.forEach((shot, index) => {
    const button = document.createElement("button");
    button.type = "button";
    button.className = "gallery-chip";
    button.setAttribute("aria-pressed", String(index === activeShotIndex));
    button.textContent = shot.label || ("Sudut " + (index + 1));
    button.addEventListener("click", () => {
      activeShotIndex = index;
      showPreview(shot);
      renderGallery();
    });
    strip.append(button);
  });
}

function prefillComposer(text) {
  showPage("actions", false);
  prompt.value = text;
  prompt.setCustomValidity("");
  prompt.focus();
}

function showGroup(group) {
  const row = document.createElement("li");
  const title = document.createElement("strong");
  const metadata = document.createElement("span");
  const actionsRow = document.createElement("div");
  title.textContent = group.name || "Grup tanpa nama";
  metadata.textContent = groupSize(group) + " · ID " + group.id + (group.material ? " · " + group.material : "");

  actionsRow.className = "group-actions";
  const specs = [
    { action: "select", label: "Sorot" },
    { action: "move", label: "Geser" },
    { action: "material", label: "Warna" },
    { action: "delete", label: "Hapus" },
  ];
  specs.forEach(({ action, label }) => {
    const button = document.createElement("button");
    button.type = "button";
    button.dataset.action = action;
    button.textContent = label;
    button.addEventListener("click", async () => {
      if (action === "select") {
        await runCommand("select_group", { group_id: group.id, zoom: true }, "Sorot " + (group.name || "ID " + group.id));
      } else if (action === "move") {
        prefillComposer("Geser " + group.id + " 100 x 0 x 0");
      } else if (action === "material") {
        prefillComposer("Pasang material Kayu ke " + group.id);
      } else if (action === "delete") {
        prefillComposer("Hapus " + group.id);
      }
    });
    actionsRow.append(button);
  });

  row.append(title, metadata, actionsRow);
  byId("group-list").append(row);
}

function groupSize(group) {
  const size = group.bounds_mm.max.map((max, index) => +(max - group.bounds_mm.min[index]).toFixed(2));
  return size.join(" × ") + " mm";
}

async function loadGroups(offset = 0) {
  if (groupsLoading || running) return;
  groupsLoading = true;
  const list = byId("group-list");
  const meta = byId("groups-meta");
  const more = byId("more-groups");
  byId("refresh-groups").disabled = true;
  more.disabled = true;
  list.setAttribute("aria-busy", "true");
  if (offset === 0) list.replaceChildren();
  meta.textContent = "Membaca grup…";
  try {
    if (!model) await refreshStatus();
    if (!model) throw { code: "no_active_model" };
    const result = await host("command", {
      command: "list_groups",
      arguments: { model_id: model.model_id, offset },
    });
    result.groups.forEach(showGroup);
    nextOffset = result.next_offset;
    more.hidden = nextOffset === null;
    meta.textContent = list.children.length ? list.children.length + " grup ditampilkan" : "Model ini belum punya grup.";
  } catch (error) {
    meta.textContent = errorMessage(error);
    if (error.code === "model_changed") {
      list.replaceChildren();
      more.hidden = true;
      await refreshStatus();
    }
  } finally {
    list.setAttribute("aria-busy", "false");
    byId("refresh-groups").disabled = false;
    more.disabled = false;
    groupsLoading = false;
  }
}

navigation.forEach((button) => button.addEventListener("click", () => showPage(button.dataset.view)));

shortcuts.forEach((button) => button.addEventListener("click", () => {
  prompt.value = button.dataset.command;
  prompt.setCustomValidity("");
  prompt.focus();
}));

byId("undo-quick").addEventListener("click", () => runCommand("undo", {}, "Batalkan langkah"));

composer.addEventListener("pointermove", (event) => {
  if (reduceMotion.matches || event.pointerType !== "mouse") return;
  const bounds = composer.getBoundingClientRect();
  composer.style.setProperty("--glass-x", ((event.clientX - bounds.left) / bounds.width) * 100 + "%");
  composer.style.setProperty("--glass-y", ((event.clientY - bounds.top) / bounds.height) * 100 + "%");
});

composer.addEventListener("pointerleave", () => {
  composer.style.removeProperty("--glass-x");
  composer.style.removeProperty("--glass-y");
});

composer.addEventListener("submit", async (event) => {
  event.preventDefault();
  const value = prompt.value.trim();
  const parsed = parseCommand(value);
  if (!parsed) {
    showNotice("Perintah belum dikenali. Buka Contoh untuk melihat format yang tersedia.");
    byId("command-help").open = true;
    prompt.focus();
    return;
  }
  byId("command-help").open = false;
  const [command, args] = parsed;
  const succeeded = await runCommand(command, args, value);
  if (succeeded && prompt.value.trim() === value) prompt.value = "";
});

byId("connection").addEventListener("click", async () => {
  const button = byId("connection");
  button.disabled = true;
  showNotice();
  try {
    updateStatus(await host(bridgeRunning ? "stop_bridge" : "start_bridge"));
  } catch (error) {
    showNotice(errorMessage(error));
  } finally {
    button.disabled = false;
  }
});

byId("readonly-toggle").addEventListener("click", async () => {
  const button = byId("readonly-toggle");
  button.disabled = true;
  showNotice();
  try {
    updateStatus(await host("set_read_only", { enabled: !readOnlyMode }));
  } catch (error) {
    showNotice(errorMessage(error));
  } finally {
    button.disabled = false;
  }
});

byId("copy-path").addEventListener("click", async () => {
  const field = byId("preview-path");
  if (!field.value) return;
  try {
    if (navigator.clipboard?.writeText) {
      await navigator.clipboard.writeText(field.value);
    } else {
      field.select();
      document.execCommand("copy");
    }
    showNotice("Jalur file PNG disalin.", "info");
  } catch (_error) {
    field.select();
    showNotice("Pilih jalur lalu tekan Ctrl+C untuk menyalin.");
  }
});

byId("refresh-groups").addEventListener("click", () => loadGroups());
byId("more-groups").addEventListener("click", () => loadGroups(nextOffset));
byId("render-preview").addEventListener("click", () => runCommand("render_view", {}, "Render preview"));
composer.addEventListener("keydown", (event) => {
  const help = byId("command-help");
  if (event.key !== "Escape" || !help.open) return;
  help.open = false;
  if (help.contains(event.target)) help.querySelector("summary").focus();
});

refreshStatus();
