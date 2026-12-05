(function () {
  "use strict";

  const state = {
    items: [],
    filter: "",
    preset: "all",
    activeTab: "objects",
    loading: false,
    error: false,
    focusedPath: null,
    editingPath: null,
    editingDraft: null,
    editingRenameDef: false,
    editingPresetSlot: null,
    collapsedPaths: new Set(),
    selectedPaths: new Set(),
    isolationActive: false,
    looseRadarActive: false,
    highlightUnnamed: false,
    thicknessHeatmapActive: false,
    hoverCardEnabled: true,
    hiddenLayersCount: 0,
    presets: [],
    abOptions: [],
    mcpConnected: false,
    modelTitle: "",
    sequenceConfig: null
  };

  const els = {
    modelTitle: document.getElementById("model-title"),
    mcpBadge: document.getElementById("mcp-badge"),
    mcpBadgeText: document.getElementById("mcp-badge-text"),
    hudBtn: document.getElementById("hud-btn"),
    refreshBtn: document.getElementById("refresh-btn"),
    notice: document.getElementById("notice"),
    content: document.querySelector(".content"),
    tabs: [...document.querySelectorAll("[data-tab]")],
    tabPages: {
      objects: document.getElementById("tab-objects"),
      namer: document.getElementById("tab-namer"),
      health: document.getElementById("tab-health")
    },
    filterInput: document.getElementById("filter-input"),
    presetChips: [...document.querySelectorAll("[data-preset]")],
    hoverCardBtn: document.getElementById("hover-card-btn"),
    isolateBtn: document.getElementById("isolate-btn"),
    unnamedHlBtn: document.getElementById("unnamed-hl-btn"),
    heatmapBtn: document.getElementById("heatmap-btn"),
    heatmapLegend: document.getElementById("heatmap-legend"),
    unhideBtn: document.getElementById("unhide-deep-btn"),
    layersBanner: document.getElementById("layers-banner"),
    layersBannerText: document.getElementById("layers-banner-text"),
    unhideLayersBtn: document.getElementById("unhide-layers-btn"),
    bulkBar: document.getElementById("bulk-bar"),
    bulkLabel: document.getElementById("bulk-label"),
    bulkStateBtns: [...document.querySelectorAll("[data-bulk-state]")],
    bulkSelectBtn: document.getElementById("bulk-select-btn"),
    presetSlots: document.getElementById("preset-slots"),
    presetRenameForm: document.getElementById("preset-rename-form"),
    presetRenameInput: document.getElementById("preset-rename-input"),
    presetRenameCancel: document.getElementById("preset-rename-cancel"),
    abSection: document.getElementById("ab-section"),
    abList: document.getElementById("ab-list"),
    summaryCount: document.getElementById("summary-count"),
    clearFocusBtn: document.getElementById("clear-focus-btn"),
    loadingBox: document.getElementById("state-loading"),
    errorBox: document.getElementById("state-error"),
    emptyBox: document.getElementById("state-empty"),
    list: document.getElementById("entity-list"),
    seqBadge: document.getElementById("seq-badge"),
    seqPrefix: document.getElementById("seq-prefix"),
    seqIndex: document.getElementById("seq-index"),
    seqDigits: document.getElementById("seq-digits"),
    seqStartBtn: document.getElementById("seq-start-btn"),
    seqStopBtn: document.getElementById("seq-stop-btn"),
    batchCategory: document.getElementById("batch-category"),
    batchStart: document.getElementById("batch-start"),
    batchPattern: document.getElementById("batch-pattern"),
    batchPreviewBtn: document.getElementById("batch-preview-btn"),
    batchApplyBtn: document.getElementById("batch-apply-btn"),
    batchPreviewBox: document.getElementById("batch-preview-box"),
    batchPreviewList: document.getElementById("batch-preview-list"),
    syncTagsSelectionBtn: document.getElementById("sync-tags-selection-btn"),
    syncTagsAllBtn: document.getElementById("sync-tags-all-btn"),
    scanHealthBtn: document.getElementById("scan-health-btn"),
    findIdenticalBtn: document.getElementById("find-identical-btn"),
    mergeIdenticalBtn: document.getElementById("merge-identical-btn"),
    identicalStatus: document.getElementById("identical-status"),
    looseRadarBtn: document.getElementById("loose-radar-btn"),
    selectLooseBtn: document.getElementById("select-loose-btn"),
    groupLooseBtn: document.getElementById("group-loose-btn"),
    mLoose: document.getElementById("m-loose"),
    mReversed: document.getElementById("m-reversed"),
    mUnnamed: document.getElementById("m-unnamed"),
    mOutliers: document.getElementById("m-outliers"),
    mScale: document.getElementById("m-scale"),
    healthFindingsWrap: document.getElementById("health-findings-wrap"),
    healthStatusPill: document.getElementById("health-status-pill"),
    healthFindings: document.getElementById("health-findings")
  };

  const VIS_LABELS = {
    solid: "Utuh",
    ghost: "Tembus",
    hidden: "Sembunyi"
  };

  const rowElements = new Map();

  function callRuby(action, payload) {
    if (window.sketchup && typeof window.sketchup[action] === "function") {
      window.sketchup[action](payload === undefined ? "" : payload);
    }
  }

  function showNotice(message, tone) {
    if (!message) {
      els.notice.hidden = true;
      els.notice.textContent = "";
      return;
    }
    els.notice.dataset.tone = tone || "info";
    els.notice.textContent = message;
    els.notice.hidden = false;
  }

  function switchTab(tabName) {
    state.activeTab = tabName;
    els.tabs.forEach((btn) => {
      const active = btn.dataset.tab === tabName;
      btn.classList.toggle("is-active", active);
      btn.setAttribute("aria-selected", String(active));
    });
    Object.entries(els.tabPages).forEach(([key, page]) => {
      page.hidden = key !== tabName;
    });
  }

  function parseDimensionQuery(raw) {
    const match = raw.trim().match(/^([pltwdh])\s*(<=|>=|<|>|=)\s*([0-9]+(?:\.[0-9]+)?)\s*(mm|cm|m)?$/i);
    if (!match) return null;

    const axisMap = { p: "widthMm", w: "widthMm", l: "depthMm", d: "depthMm", t: "heightMm", h: "heightMm" };
    const multMap = { mm: 1, cm: 10, m: 1000 };
    const axisKey = axisMap[match[1].toLowerCase()];
    const op = match[2];
    const valueMm = parseFloat(match[3]) * (multMap[(match[4] || "mm").toLowerCase()] || 1);
    return { axisKey, op, valueMm };
  }

  function isFilterActive() {
    return state.filter.trim().length > 0 || state.preset !== "all";
  }

  function matchesFilter(item, query) {
    if (state.preset === "unnamed" && !item.unnamed) return false;
    if (state.preset === "ghost" && item.visState !== "ghost") return false;
    if (state.preset === "hidden" && item.visState !== "hidden") return false;

    const trimmed = query.trim();
    if (!trimmed) return true;

    const dimQuery = parseDimensionQuery(trimmed);
    if (dimQuery) {
      const actual = Number(item[dimQuery.axisKey] || 0);
      if (dimQuery.op === ">") return actual > dimQuery.valueMm;
      if (dimQuery.op === "<") return actual < dimQuery.valueMm;
      if (dimQuery.op === ">=") return actual >= dimQuery.valueMm;
      if (dimQuery.op === "<=") return actual <= dimQuery.valueMm;
      return Math.abs(actual - dimQuery.valueMm) <= 1.0;
    }

    const q = trimmed.toLowerCase();
    return (
      item.name.toLowerCase().includes(q) ||
      item.dims.toLowerCase().includes(q) ||
      (item.context && item.context.toLowerCase().includes(q)) ||
      (item.layerName && item.layerName.toLowerCase().includes(q))
    );
  }

  function isCollapsedAncestor(path) {
    if (!path || state.collapsedPaths.size === 0) return false;
    const parts = path.split(".");
    for (let i = 1; i < parts.length; i += 1) {
      const ancestor = parts.slice(0, i).join(".");
      if (state.collapsedPaths.has(ancestor)) return true;
    }
    return false;
  }

  function expandAncestors(path) {
    if (!path || state.collapsedPaths.size === 0) return false;
    const parts = String(path).split(".");
    let expanded = false;
    for (let i = 1; i < parts.length; i += 1) {
      const ancestor = parts.slice(0, i).join(".");
      if (state.collapsedPaths.delete(ancestor)) {
        expanded = true;
      }
    }
    return expanded;
  }

  function scrollRowIntoView(path) {
    const li = rowElements.get(path);
    if (li && typeof li.scrollIntoView === "function") {
      li.scrollIntoView({ block: "nearest" });
      return true;
    }
    return false;
  }

  function applySelectionClasses(nextSet) {
    state.selectedPaths.forEach((oldPath) => {
      if (!nextSet.has(oldPath)) {
        const li = rowElements.get(oldPath);
        if (li) li.classList.remove("is-selected");
      }
    });
    nextSet.forEach((newPath) => {
      if (!state.selectedPaths.has(newPath)) {
        const li = rowElements.get(newPath);
        if (li) li.classList.add("is-selected");
      }
    });
    state.selectedPaths = nextSet;
  }

  function getFilteredItems() {
    return state.items.filter((item) => matchesFilter(item, state.filter));
  }

  function renderHeader() {
    els.modelTitle.textContent = state.modelTitle || "Tidak ada model aktif";
    els.mcpBadge.dataset.connected = String(Boolean(state.mcpConnected));
    els.mcpBadgeText.textContent = state.mcpConnected ? "MCP Terhubung" : "Mandiri";
    els.isolateBtn.setAttribute("aria-pressed", String(state.isolationActive));
    els.isolateBtn.textContent = state.isolationActive ? "Kembalikan Isolasi" : "Isolasi Pilihan";
    els.unnamedHlBtn.setAttribute("aria-pressed", String(state.highlightUnnamed));
    els.unnamedHlBtn.textContent = state.highlightUnnamed ? "Matikan Sorot" : "Sorot Tanpa Nama";
    if (els.hoverCardBtn) {
      els.hoverCardBtn.setAttribute("aria-pressed", String(state.hoverCardEnabled));
      els.hoverCardBtn.textContent = state.hoverCardEnabled ? "Sembunyikan Kartu" : "Tampilkan Kartu";
    }
    if (els.heatmapBtn) {
      els.heatmapBtn.setAttribute("aria-pressed", String(state.thicknessHeatmapActive));
      els.heatmapBtn.textContent = state.thicknessHeatmapActive ? "Matikan Peta Tebal" : "Peta Tebal Papan";
    }
    if (els.heatmapLegend) {
      els.heatmapLegend.hidden = !state.thicknessHeatmapActive;
    }
    els.clearFocusBtn.hidden = !state.focusedPath;

    if (els.looseRadarBtn) {
      els.looseRadarBtn.setAttribute("aria-pressed", String(state.looseRadarActive));
      els.looseRadarBtn.textContent = state.looseRadarActive ? "Matikan Radar Lepas" : "Radar Geometri Lepas";
    }

    const hasHiddenOrGhost = state.items.some((i) => i.visState !== "solid");
    els.unhideBtn.disabled = state.loading || state.error || !hasHiddenOrGhost;

    if (state.hiddenLayersCount > 0) {
      els.layersBanner.hidden = false;
      els.layersBannerText.textContent = `${state.hiddenLayersCount} lapisan (Tag) sedang mati.`;
    } else {
      els.layersBanner.hidden = true;
    }
  }

  function renderPresetSlots() {
    els.presetSlots.innerHTML = "";
    const slots = state.presets.length ? state.presets : [
      { slot: 1, label: "Struktur", saved: false },
      { slot: 2, label: "Furnitur", saved: false },
      { slot: 3, label: "Tanpa Plafon", saved: false },
      { slot: 4, label: "Setelan 4", saved: false }
    ];

    slots.forEach((slotObj) => {
      const wrap = document.createElement("div");
      wrap.className = "slot-group";
      wrap.dataset.saved = String(Boolean(slotObj.saved));

      const applyBtn = document.createElement("button");
      applyBtn.type = "button";
      applyBtn.className = "slot-apply";
      applyBtn.textContent = slotObj.label;
      applyBtn.title = slotObj.saved ? `Terapkan setelan ${slotObj.label}` : `Setelan ${slotObj.label} (belum disimpan)`;
      applyBtn.disabled = !slotObj.saved;
      applyBtn.addEventListener("click", () => callRuby("apply_preset", String(slotObj.slot)));

      const saveBtn = document.createElement("button");
      saveBtn.type = "button";
      saveBtn.className = "slot-save";
      saveBtn.textContent = "+";
      saveBtn.title = `Simpan tampilan saat ini ke slot ${slotObj.label}`;
      saveBtn.setAttribute("aria-label", `Simpan ke slot ${slotObj.label}`);
      saveBtn.addEventListener("click", () => {
        callRuby("save_preset", JSON.stringify({ slot: slotObj.slot, label: slotObj.label }));
      });

      wrap.appendChild(applyBtn);
      wrap.appendChild(saveBtn);

      if (slotObj.saved) {
        const editBtn = document.createElement("button");
        editBtn.type = "button";
        editBtn.className = "slot-edit";
        editBtn.textContent = "U";
        editBtn.title = `Ubah nama setelan ${slotObj.label}`;
        editBtn.setAttribute("aria-label", `Ubah nama setelan ${slotObj.label}`);
        editBtn.addEventListener("click", () => {
          state.editingPresetSlot = slotObj.slot;
          els.presetRenameForm.hidden = false;
          els.presetRenameInput.value = slotObj.label;
          els.presetRenameInput.focus();
        });

        const delBtn = document.createElement("button");
        delBtn.type = "button";
        delBtn.className = "slot-del";
        delBtn.textContent = "x";
        delBtn.title = `Hapus setelan ${slotObj.label}`;
        delBtn.setAttribute("aria-label", `Hapus setelan ${slotObj.label}`);
        delBtn.addEventListener("click", () => {
          if (state.editingPresetSlot === slotObj.slot) {
            state.editingPresetSlot = null;
            els.presetRenameForm.hidden = true;
          }
          callRuby("delete_preset", String(slotObj.slot));
        });

        wrap.appendChild(editBtn);
        wrap.appendChild(delBtn);
      }

      els.presetSlots.appendChild(wrap);
    });
  }

  function renderAbOptions() {
    if (!state.abOptions || state.abOptions.length === 0) {
      els.abSection.hidden = true;
      els.abList.innerHTML = "";
      return;
    }

    els.abSection.hidden = false;
    els.abList.innerHTML = "";
    state.abOptions.forEach((opt) => {
      const row = document.createElement("div");
      row.className = "ab-row";

      const label = document.createElement("span");
      label.className = "ab-label";
      label.textContent = opt.context ? `${opt.context} / ${opt.label}` : opt.label;
      label.title = label.textContent;

      const btns = document.createElement("div");
      btns.className = "ab-btns";

      ["A", "B"].forEach((choice) => {
        const btn = document.createElement("button");
        btn.type = "button";
        btn.className = "ab-btn" + (opt.active === choice ? " is-active" : "");
        btn.textContent = `Opsi ${choice}`;
        btn.addEventListener("click", () => {
          callRuby("switch_ab_option", JSON.stringify({ key: opt.key, choice }));
        });
        btns.appendChild(btn);
      });

      row.appendChild(label);
      row.appendChild(btns);
      els.abList.appendChild(row);
    });
  }

  function renderBulkBar(filtered) {
    if (!isFilterActive() || filtered.length === 0 || state.loading || state.error) {
      els.bulkBar.hidden = true;
      return;
    }

    els.bulkBar.hidden = false;
    els.bulkLabel.textContent = `${filtered.length} hasil saringan:`;
  }

  function updateSummaryCount(filtered) {
    const hiddenCount = state.items.filter((i) => i.visState === "hidden").length;
    const ghostCount = state.items.filter((i) => i.visState === "ghost").length;
    els.summaryCount.textContent = `${filtered.length} objek (${ghostCount} tembus, ${hiddenCount} sembunyi)`;
  }

  function renderList() {
    const prevScroll = els.content ? els.content.scrollTop : 0;

    els.loadingBox.hidden = !state.loading;
    els.errorBox.hidden = !state.error;
    els.refreshBtn.disabled = state.loading;

    if (state.loading || state.error) {
      rowElements.clear();
      els.list.hidden = true;
      els.emptyBox.hidden = true;
      els.bulkBar.hidden = true;
      return;
    }

    const filtered = getFilteredItems();
    const filterActive = isFilterActive();
    const visibleItems = filterActive
      ? filtered
      : filtered.filter((item) => !isCollapsedAncestor(item.path));

    updateSummaryCount(filtered);
    renderBulkBar(filtered);

    if (visibleItems.length === 0) {
      rowElements.clear();
      els.list.hidden = true;
      els.emptyBox.hidden = false;
      return;
    }

    els.emptyBox.hidden = true;
    els.list.hidden = false;
    els.list.innerHTML = "";
    rowElements.clear();
    const frag = document.createDocumentFragment();

    visibleItems.forEach((item) => {
      const li = document.createElement("li");
      li.className = "entity-item" + (state.selectedPaths.has(item.path) ? " is-selected" : "");
      const depth = filterActive ? 0 : Math.min(Number(item.depth || 0), 5);
      li.style.setProperty("--depth", String(depth));
      rowElements.set(item.path, li);

      if (state.editingPath === item.path) {
        const form = document.createElement("form");
        form.className = "inline-rename-form";

        const row = document.createElement("div");
        row.className = "inline-rename-row";

        const input = document.createElement("input");
        input.type = "text";
        input.className = "inline-rename-input";
        input.value = state.editingDraft !== null ? state.editingDraft : (item.rawName || item.name);
        state.editingDraft = input.value;
        input.maxLength = 80;
        input.setAttribute("aria-label", `Nama baru untuk ${item.name}`);
        input.addEventListener("input", () => {
          state.editingDraft = input.value;
        });

        const saveBtn = document.createElement("button");
        saveBtn.type = "submit";
        saveBtn.className = "inline-save-btn";
        saveBtn.textContent = "Simpan";

        const cancelBtn = document.createElement("button");
        cancelBtn.type = "button";
        cancelBtn.className = "inline-cancel-btn";
        cancelBtn.textContent = "Batal";
        cancelBtn.addEventListener("click", () => {
          state.editingPath = null;
          state.editingDraft = null;
          state.editingRenameDef = false;
          renderList();
        });

        form.addEventListener("submit", (e) => {
          e.preventDefault();
          const newName = input.value.trim();
          if (!newName) return;
          const renameDef = Boolean(state.editingRenameDef);
          state.editingPath = null;
          state.editingDraft = null;
          state.editingRenameDef = false;
          callRuby("rename_entity", JSON.stringify({
            path: item.path,
            name: newName,
            rename_definition: renameDef
          }));
        });
        input.addEventListener("keydown", (e) => {
          if (e.key === "Escape") {
            state.editingPath = null;
            state.editingDraft = null;
            state.editingRenameDef = false;
            renderList();
          }
        });

        row.appendChild(input);
        row.appendChild(saveBtn);
        row.appendChild(cancelBtn);
        form.appendChild(row);

        if (item.sharedDef) {
          const defLabel = document.createElement("label");
          defLabel.className = "inline-def-label";
          const defCheck = document.createElement("input");
          defCheck.type = "checkbox";
          defCheck.className = "inline-def-check";
          defCheck.checked = Boolean(state.editingRenameDef);
          defCheck.addEventListener("change", () => {
            state.editingRenameDef = defCheck.checked;
          });
          defLabel.appendChild(defCheck);
          defLabel.appendChild(document.createTextNode("Ikut ubah nama definisi kembar"));
          form.appendChild(defLabel);
        }

        li.appendChild(form);
        frag.appendChild(li);
        setTimeout(() => input.focus(), 0);
        return;
      }

      if (!filterActive) {
        if (item.hasChildren) {
          const toggleBtn = document.createElement("button");
          toggleBtn.type = "button";
          toggleBtn.className = "tree-toggle";
          const collapsed = state.collapsedPaths.has(item.path);
          toggleBtn.textContent = collapsed ? ">" : "v";
          toggleBtn.title = collapsed ? "Buka isi grup" : "Lipat isi grup";
          toggleBtn.setAttribute("aria-expanded", String(!collapsed));
          toggleBtn.addEventListener("click", (e) => {
            e.stopPropagation();
            if (state.collapsedPaths.has(item.path)) state.collapsedPaths.delete(item.path);
            else state.collapsedPaths.add(item.path);
            renderList();
          });
          li.appendChild(toggleBtn);
        } else if (depth > 0) {
          const spacer = document.createElement("span");
          spacer.className = "tree-spacer";
          li.appendChild(spacer);
        }
      }

      const meta = document.createElement("button");
      meta.type = "button";
      meta.className = "entity-meta";
      meta.dataset.path = item.path;
      meta.setAttribute("aria-current", String(item.path === state.focusedPath));
      meta.title = item.context ? `${item.context} / ${item.name}` : item.name;
      meta.addEventListener("click", () => callRuby("focus_entity", item.path));

      const titleRow = document.createElement("div");
      titleRow.className = "entity-title-row";

      const nameEl = document.createElement("span");
      nameEl.className = "entity-name" + (item.unnamed ? " is-unnamed" : "");
      nameEl.textContent = item.name;
      titleRow.appendChild(nameEl);

      if (item.locked) {
        const tag = document.createElement("span");
        tag.className = "entity-tag";
        tag.textContent = "Kunci";
        titleRow.appendChild(tag);
      } else if (item.layerHidden) {
        const tag = document.createElement("span");
        tag.className = "entity-tag entity-tag-danger";
        tag.textContent = "Tag Mati";
        titleRow.appendChild(tag);
      } else if (item.sharedDef) {
        const tag = document.createElement("span");
        tag.className = "entity-tag";
        tag.textContent = "Kembar";
        titleRow.appendChild(tag);
      } else if (item.nonUniformScale) {
        const tag = document.createElement("span");
        tag.className = "entity-tag";
        tag.textContent = "Skala!";
        titleRow.appendChild(tag);
      }

      const dimsEl = document.createElement("span");
      dimsEl.className = "entity-dims";
      dimsEl.textContent = item.dims;

      meta.appendChild(titleRow);
      meta.appendChild(dimsEl);

      if (item.context) {
        const ctxEl = document.createElement("span");
        ctxEl.className = "entity-context";
        ctxEl.textContent = item.context;
        meta.appendChild(ctxEl);
      }

      const actions = document.createElement("div");
      actions.className = "entity-actions";

      const selectBtn = document.createElement("button");
      selectBtn.type = "button";
      selectBtn.className = "select-trigger";
      selectBtn.title = `Pilih ${item.name} di layar 3D`;
      selectBtn.setAttribute("aria-label", `Pilih ${item.name}`);
      selectBtn.innerHTML = '<svg width="12" height="12" viewBox="0 0 16 16" fill="none" aria-hidden="true"><path d="M3 2l10 5.5-4.4 1.3L7.2 13 3 2z" stroke="currentColor" stroke-width="1.5" stroke-linejoin="round"/></svg>';
      selectBtn.addEventListener("click", () => callRuby("select_entity", item.path));

      const renameBtn = document.createElement("button");
      renameBtn.type = "button";
      renameBtn.className = "rename-trigger";
      renameBtn.disabled = Boolean(item.locked);
      renameBtn.title = item.locked ? "Objek terkunci" : `Ubah nama ${item.name}`;
      renameBtn.setAttribute("aria-label", `Ubah nama ${item.name}`);
      renameBtn.innerHTML = '<svg width="13" height="13" viewBox="0 0 16 16" fill="none" aria-hidden="true"><path d="M11.5 2.5l2 2L5 13H3v-2l8.5-8.5z" stroke="currentColor" stroke-width="1.5" stroke-linejoin="round"/></svg>';
      renameBtn.addEventListener("click", () => {
        state.editingPath = item.path;
        state.editingDraft = item.rawName || item.name;
        state.editingRenameDef = false;
        renderList();
      });

      const eyeBtn = document.createElement("button");
      eyeBtn.type = "button";
      eyeBtn.className = "eye-btn";
      eyeBtn.dataset.state = item.visState;
      eyeBtn.disabled = Boolean(item.locked);
      eyeBtn.textContent = VIS_LABELS[item.visState] || "Utuh";
      eyeBtn.setAttribute("aria-label", `Tampilan ${item.name}: ${VIS_LABELS[item.visState] || "Utuh"}`);
      eyeBtn.addEventListener("click", () => callRuby("cycle_visibility", item.path));

      actions.appendChild(selectBtn);
      actions.appendChild(renameBtn);
      actions.appendChild(eyeBtn);

      li.appendChild(meta);
      li.appendChild(actions);
      frag.appendChild(li);
    });

    els.list.appendChild(frag);

    if (els.content) {
      els.content.scrollTop = prevScroll;
    }
  }

  function renderAll() {
    renderHeader();
    renderPresetSlots();
    renderAbOptions();
    renderList();
  }

  els.tabs.forEach((btn) => {
    btn.addEventListener("click", () => switchTab(btn.dataset.tab));
  });

  els.filterInput.addEventListener("input", (e) => {
    state.filter = e.target.value;
    renderList();
  });

  els.presetChips.forEach((chip) => {
    chip.addEventListener("click", () => {
      els.presetChips.forEach((c) => {
        const active = c === chip;
        c.classList.toggle("is-active", active);
        c.setAttribute("aria-pressed", String(active));
      });
      state.preset = chip.dataset.preset;
      renderList();
    });
  });

  els.hudBtn.addEventListener("click", () => callRuby("activate_hud_tool", ""));
  els.refreshBtn.addEventListener("click", () => {
    state.loading = true;
    state.error = false;
    renderList();
    callRuby("refresh_entities", "");
  });
  els.isolateBtn.addEventListener("click", () => {
    const filtered = getFilteredItems();
    const paths = isFilterActive() ? filtered.map((i) => i.path) : [];
    callRuby("toggle_isolate", JSON.stringify({ paths }));
  });
  els.unnamedHlBtn.addEventListener("click", () => callRuby("toggle_unnamed_highlight", ""));
  els.hoverCardBtn?.addEventListener("click", () => callRuby("toggle_hover_card", ""));
  els.heatmapBtn?.addEventListener("click", () => callRuby("toggle_thickness_heatmap", ""));
  els.unhideBtn.addEventListener("click", () => callRuby("unhide_all_deep", ""));
  els.unhideLayersBtn.addEventListener("click", () => callRuby("unhide_layers", ""));
  els.clearFocusBtn.addEventListener("click", () => callRuby("clear_focus", ""));

  els.bulkStateBtns.forEach((btn) => {
    btn.addEventListener("click", () => {
      const paths = getFilteredItems().map((i) => i.path);
      if (paths.length === 0) return;
      callRuby("bulk_visibility", JSON.stringify({ paths, state: btn.dataset.bulkState }));
    });
  });

  els.bulkSelectBtn.addEventListener("click", () => {
    const paths = getFilteredItems().map((i) => i.path);
    if (paths.length === 0) return;
    callRuby("bulk_select", JSON.stringify({ paths }));
  });

  els.presetRenameForm.addEventListener("submit", (e) => {
    e.preventDefault();
    const label = els.presetRenameInput.value.trim();
    if (!label || !state.editingPresetSlot) return;
    const slot = state.editingPresetSlot;
    state.editingPresetSlot = null;
    els.presetRenameForm.hidden = true;
    callRuby("rename_preset", JSON.stringify({ slot, label }));
  });

  els.presetRenameCancel.addEventListener("click", () => {
    state.editingPresetSlot = null;
    els.presetRenameForm.hidden = true;
  });

  els.seqStartBtn.addEventListener("click", () => {
    const prefix = els.seqPrefix.value.trim();
    if (!prefix) {
      showNotice("Isi awalan nama terlebih dahulu.", "error");
      return;
    }
    showNotice("");
    callRuby("start_sequence_mode", JSON.stringify({
      prefix: prefix,
      index: parseInt(els.seqIndex.value || "1", 10),
      digits: parseInt(els.seqDigits.value || "2", 10)
    }));
  });

  els.seqStopBtn.addEventListener("click", () => callRuby("stop_sequence_mode", ""));

  els.batchPreviewBtn.addEventListener("click", () => {
    callRuby("preview_batch_rename", JSON.stringify({
      category: els.batchCategory.value,
      pattern: els.batchPattern.value,
      start_index: parseInt(els.batchStart.value || "1", 10),
      digits: 2
    }));
  });

  els.batchApplyBtn.addEventListener("click", () => {
    callRuby("apply_batch_rename", JSON.stringify({
      category: els.batchCategory.value,
      pattern: els.batchPattern.value,
      start_index: parseInt(els.batchStart.value || "1", 10),
      digits: 2
    }));
  });

  els.scanHealthBtn.addEventListener("click", () => callRuby("run_health_scan", ""));
  els.syncTagsSelectionBtn?.addEventListener("click", () => callRuby("sync_names_to_tags", "selection"));
  els.syncTagsAllBtn?.addEventListener("click", () => callRuby("sync_names_to_tags", "all"));
  els.findIdenticalBtn?.addEventListener("click", () => callRuby("find_identical_groups", ""));
  els.mergeIdenticalBtn?.addEventListener("click", () => callRuby("merge_identical_groups", ""));
  els.looseRadarBtn.addEventListener("click", () => callRuby("toggle_loose_radar", ""));
  els.selectLooseBtn.addEventListener("click", () => callRuby("select_loose_geometry", ""));
  els.groupLooseBtn.addEventListener("click", () => callRuby("group_loose_geometry", ""));

  window.PulginNamerUI = {
    setState(payload) {
      state.loading = false;
      state.error = false;
      state.items = Array.isArray(payload.items) ? payload.items : [];
      state.isolationActive = Boolean(payload.isolationActive);
      state.looseRadarActive = Boolean(payload.looseRadarActive);
      state.highlightUnnamed = Boolean(payload.highlightUnnamed);
      state.thicknessHeatmapActive = Boolean(payload.thicknessHeatmapActive);
      state.hoverCardEnabled = payload.hoverCardEnabled === undefined ? true : Boolean(payload.hoverCardEnabled);
      state.hiddenLayersCount = Number(payload.hiddenLayersCount || 0);
      state.presets = Array.isArray(payload.presets) ? payload.presets : [];
      state.abOptions = Array.isArray(payload.abOptions) ? payload.abOptions : [];
      state.mcpConnected = Boolean(payload.mcpConnected);
      state.modelTitle = payload.modelTitle || "";

      if (payload.sequenceConfig !== undefined) {
        this.setSequenceStatus(payload.sequenceConfig);
      }

      if (!state.items.some((item) => item.path === state.focusedPath)) {
        state.focusedPath = null;
      }

      const nextSelected = Array.isArray(payload.selectedPaths)
        ? new Set(payload.selectedPaths.map((p) => String(p)))
        : state.selectedPaths;

      const editingStillExists = state.editingPath && state.items.some((item) => item.path === state.editingPath);
      if (editingStillExists) {
        if (Array.isArray(payload.selectedPaths)) {
          applySelectionClasses(nextSelected);
        }
        renderHeader();
        renderPresetSlots();
        renderAbOptions();
        const filtered = getFilteredItems();
        updateSummaryCount(filtered);
        renderBulkBar(filtered);
      } else {
        state.selectedPaths = nextSelected;
        state.editingPath = null;
        state.editingDraft = null;
        state.editingRenameDef = false;
        renderAll();
      }
    },
    setSelection(payload) {
      const rawPaths = payload && Array.isArray(payload.paths)
        ? payload.paths
        : (Array.isArray(payload) ? payload : []);
      const nextSelected = new Set(rawPaths.map((p) => String(p)));
      const shouldScroll = !(payload && payload.scroll === false);

      let expandedAny = false;
      nextSelected.forEach((path) => {
        if (expandAncestors(path)) expandedAny = true;
      });

      if (expandedAny && !state.editingPath) {
        state.selectedPaths = nextSelected;
        renderList();
      } else {
        applySelectionClasses(nextSelected);
      }

      if (shouldScroll && state.activeTab === "objects" && !state.editingPath) {
        for (const path of nextSelected) {
          if (scrollRowIntoView(path)) break;
        }
      }
    },
    setEntities(items) {
      state.loading = false;
      state.error = false;
      state.items = Array.isArray(items) ? items : [];
      renderAll();
    },
    setFocus(payload) {
      const path = payload && typeof payload === "object" ? payload.path : payload;
      const msg = payload && typeof payload === "object" ? payload.message : "";
      state.focusedPath = path || null;
      if (msg) showNotice(msg, "error");
      else showNotice("");
      renderHeader();
      els.list.querySelectorAll("[data-path]").forEach((btn) => {
        btn.setAttribute("aria-current", String(btn.dataset.path === state.focusedPath));
      });
    },
    setSequenceStatus(cfg) {
      state.sequenceConfig = cfg || null;
      const active = Boolean(cfg);
      els.seqBadge.dataset.active = String(active);
      els.seqBadge.textContent = active ? `Aktif: ${cfg.prefix}${String(cfg.index).padStart(cfg.digits || 2, "0")}` : "Siaga";
      els.seqStartBtn.hidden = active;
      els.seqStopBtn.hidden = !active;
      if (cfg && cfg.index) els.seqIndex.value = String(cfg.index);
    },
    setBatchPreview(rows) {
      const list = Array.isArray(rows) ? rows : [];
      els.batchPreviewList.innerHTML = "";
      if (list.length === 0) {
        els.batchPreviewBox.hidden = false;
        const empty = document.createElement("li");
        empty.className = "preview-row";
        empty.textContent = "Pilih minimal satu grup/komponen di layar SketchUp lalu klik Pratinjau.";
        els.batchPreviewList.appendChild(empty);
        return;
      }
      els.batchPreviewBox.hidden = false;
      list.forEach((row) => {
        const li = document.createElement("li");
        li.className = "preview-row";
        li.textContent = row.locked
          ? `${row.old_name} -> [Terkunci, dilewati]`
          : `${row.old_name} -> ${row.new_name}`;
        els.batchPreviewList.appendChild(li);
      });
    },
    setHealthReport(report) {
      if (!report || !report.ok) {
        showNotice((report && report.message) || "Gagal memindai model.", "error");
        return;
      }
      const s = report.summary || {};
      els.mLoose.textContent = String(s.loose_geometry || 0);
      els.mReversed.textContent = String(s.reversed_faces_groups || 0);
      els.mUnnamed.textContent = String(s.unnamed_objects || 0);
      els.mOutliers.textContent = String(s.far_outliers || 0);
      els.mScale.textContent = String(s.non_uniform_scaled || 0);

      const findings = [];
      (report.reversed_faces || []).forEach((f) => findings.push(f));
      (report.far_outliers || []).forEach((f) => findings.push(f));
      (report.non_uniform_scaled || []).forEach((f) => findings.push(f));
      (report.unnamed_objects || []).forEach((f) => findings.push(f));

      els.healthFindingsWrap.hidden = false;
      els.healthStatusPill.textContent = s.total_issues === 0 ? "Model Sehat" : `${s.total_issues} Temuan`;
      els.healthStatusPill.dataset.active = String(s.total_issues === 0);
      els.healthFindings.innerHTML = "";

      if (findings.length === 0) {
        const li = document.createElement("li");
        li.className = "finding-row";
        li.textContent = s.loose_geometry > 0
          ? `Terdapat ${s.loose_geometry} garis/bidang lepas di luar grup. Gunakan tombol Bungkus Jadi Grup di atas.`
          : "Semua grup dan komponen terlihat rapi dan sehat.";
        els.healthFindings.appendChild(li);
        return;
      }

      findings.forEach((item) => {
        const li = document.createElement("li");
        li.className = "finding-row";
        const btn = document.createElement("button");
        btn.type = "button";
        btn.className = "finding-btn";
        const strong = document.createElement("strong");
        strong.textContent = item.context ? `${item.context} / ${item.name}` : item.name;
        const span = document.createElement("span");
        span.textContent = item.issue;
        btn.appendChild(strong);
        btn.appendChild(span);
        btn.addEventListener("click", () => {
          switchTab("objects");
          callRuby("focus_entity", item.path);
          if (item.kind === "unnamed") {
            expandAncestors(item.path);
            state.editingPath = item.path;
            state.editingDraft = null;
            state.editingRenameDef = false;
            renderList();
            scrollRowIntoView(item.path);
          }
        });
        li.appendChild(btn);
        els.healthFindings.appendChild(li);
      });
    },
    setIdenticalResult(res) {
      if (!els.identicalStatus) return;
      if (!res) {
        els.identicalStatus.hidden = true;
        return;
      }
      els.identicalStatus.hidden = false;
      if (res.ok && res.merged_count) {
        els.identicalStatus.textContent = `${res.merged_count} grup kembar digabung menjadi komponen "${res.component_name}".` +
          (res.skipped_rotated_count ? ` (${res.skipped_rotated_count} grup berorientasi beda dilewati.)` : "");
      } else if (res.ok) {
        els.identicalStatus.textContent = `Acuan: ${res.reference_name} · ${res.match_count} grup cocok (${res.mergeable_count} siap digabung).`;
      } else {
        els.identicalStatus.textContent = res.message || "Gagal memproses grup kembar.";
      }
    },
    showNotice(payload) {
      if (payload && payload.message) showNotice(payload.message, payload.tone || "info");
      else showNotice("");
    },
    setLoading(flag) {
      state.loading = Boolean(flag);
      renderList();
    },
    setError(flag) {
      state.error = Boolean(flag);
      if (state.error) state.loading = false;
      renderList();
    }
  };

  renderAll();
  callRuby("refresh_entities", "");
})();
