(function () {
  'use strict';

  const state = {
    activeView: 'parts',
    partTabs: {},
    geometry: {},
    reviewUndo: null,
    preflightBlocked: false,
    parts: [],
    fullSelection: null,
    tools: [],
    materials: [],
    material: 'softwood',
    nestResult: null,
    sheetPreview: null,
    pendingScan: null,
    camResult: null,
    camViewMode: 'paths',
    previewVisible: false,
    pending: new Map(),
    seq: 1,
    busy: false,
    lastFailed: null,
    selectedToolId: '',
    toolPreviewMode: '3d',
    toolPreview: null,
    begToolPreviewMode: '3d',
    begToolPreview: null,
    lastBegPreviewKey: '',
    miniPreviews: new Map(),
    simPlayer: null,
    simPlaying: false,
    simCollisions: [],
    revision: 0,
    modelKey: '',
    nestRevision: null,
    camRevision: null,
    nestJobId: null,
    camJobId: null,
    panelReady: false,
    boundOnce: false,
    reviewTrigger: null,
    catalog: [],
    nestModelKey: '',
    camModelKey: '',
    nestSource: '',
    camSource: '',
    uiMode: 'beginner',
    beginnerStep: 1,
    simFullscreen: false,
    simHudHidden: false,
    originalSelection: null,
    unsavedCatalogIds: [],
    hadCamBefore: false,
    dirtyAfterChange: false,
    reliefPrevBeforeSync: null
  };

  const reducedMotionQuery = window.matchMedia ? window.matchMedia('(prefers-reduced-motion: reduce)') : null;

  const TOOL_TYPES = {
    end_mill: 'Rata', compression: 'Compression', down_cut: 'Down-cut', drill: 'Bor',
    forstner: 'Forstner', ball_nose: 'Bulat 3D', tapered_ball: 'Taper Ball',
    v_bit: 'Huruf V', roundover: 'Roundover', keyhole: 'Keyhole', surfacing: 'Surfacing'
  };
  const CUT_DIRS = { upcut: 'Up-cut', downcut: 'Down-cut', compression: 'Compression', straight: 'Lurus' };
  const MINI_PREVIEWS = [
    ['ops-tool-id', 'ops-mini-canvas', 'ops-mini-info'],
    ['vcarve-tool-id', 'vcarve-mini-canvas', 'vcarve-mini-info'],
    ['s3d-rough-tool', 's3d-rough-mini-canvas', 's3d-rough-mini-info'],
    ['s3d-finish-tool', 's3d-finish-mini-canvas', 's3d-finish-mini-info']
  ];
  const CAMERA_BUTTONS = [
    ['cam-iso-btn', 'iso'], ['cam-top-btn', 'top'],
    ['cam-bottom-btn', 'bottom'], ['cam-front-btn', 'front'], ['cam-measure-btn', 'measure']
  ];
  const LAYER_TOGGLES = [
    ['layer-stock', 'stock'], ['layer-spoilboard', 'spoilboard'],
    ['layer-toolpath', 'toolpath'], ['layer-cutter', 'cutter'],
    ['layer-collisions', 'collisions']
  ];
  const BUSY_BUTTONS = [
    'primary-action', 'scan-selection-btn', 'scan-model-btn', 'nest-btn',
    'calc-25d-btn', 'calc-all-btn', 'save-tools-btn', 'save-gcode-btn',
    'export-dxf-btn', 'preview-su-btn', 'ui-mode-toggle-btn',
    'beg-scan-sel-btn', 'beg-scan-model-btn', 'beg-nest-btn',
    'beg-dxf-btn', 'beg-save-tools-btn', 'beg-calc-btn', 'beg-save-dxf-btn',
    'beg-save-gcode-btn', 'beg-split-thick-btn', 'beg-restore-parts-btn',
    'beg-step-btn-1', 'beg-step-btn-2', 'beg-step-btn-3',
    'beg-next-step2-btn', 'beg-next-step3-btn', 'beg-back-step1-btn',
    'beg-back-step2-btn', 'beg-copy-summary-btn'
  ];

  function el(id) {
    return document.getElementById(id);
  }

  function firstValue() {
    for (let i = 0; i < arguments.length; i++) {
      const v = arguments[i];
      if (v !== undefined && v !== null) return v;
    }
    return undefined;
  }

  function parseNum(id, fallback, min, max) {
    const raw = el(id).value;
    if (raw === '' || raw === null) return fallback;
    const n = Number(raw);
    if (!Number.isFinite(n)) return fallback;
    let out = n;
    if (typeof min === 'number') out = Math.max(min, out);
    if (typeof max === 'number') out = Math.min(max, out);
    return out;
  }

  function numeric(value, fallback) {
    const n = Number(value);
    return Number.isFinite(n) ? n : (fallback || 0);
  }

  function isSafetyError(item) {
    return !!(item && String(item.level).toLowerCase() === 'error');
  }

  function hasSafetyError(res) {
    return !!(res && Array.isArray(res.safety_checks) && res.safety_checks.some(isSafetyError));
  }

  function normalizeCollision(c) {
    if (!c || typeof c !== 'object') return null;
    const raw = firstValue(c.position_mm, c.position, c.pos, c.xyz, null);
    let pos = [];
    if (Array.isArray(raw)) pos = raw.map((v) => numeric(v, 0));
    else if (raw && typeof raw === 'object') {
      pos = [firstValue(raw.x, raw[0], 0), firstValue(raw.y, raw[1], 0), firstValue(raw.z, raw[2], 0)];
    }
    return {
      pos,
      segIndex: Math.max(0, Math.round(numeric(firstValue(c.seg_index, c.segIndex, c.segment_index, 0), 0))),
      kind: String(firstValue(c.code, c.kind, c.type, 'collision')),
      message: String(firstValue(c.message, '')),
      raw: c
    };
  }

  function collectCollisions(res, activeSheet) {
    const out = [];
    const cam = res || {};
    (Array.isArray(cam.sim_reports) ? cam.sim_reports : []).forEach((report) => {
      if (activeSheet !== undefined && report && report.sheet_index !== undefined && Number(report.sheet_index) !== Number(activeSheet)) return;
      (Array.isArray(report && report.collisions) ? report.collisions : []).forEach((c) => {
        const n = normalizeCollision(c);
        if (n) out.push(n);
      });
      if (report && firstValue(report.position_mm, report.position, report.pos, null) != null) {
        const n = normalizeCollision(report);
        if (n) out.push(n);
      }
    });
    (Array.isArray(cam.collisions) ? cam.collisions : []).forEach((c) => {
      const n = normalizeCollision(c);
      if (n) out.push(n);
    });
    (Array.isArray(cam.toolpaths) ? cam.toolpaths : []).forEach((tp) => {
      (Array.isArray(tp && tp.segments) ? tp.segments : []).forEach((seg) => {
        if (seg && (seg.move_kind === 'collision' || seg.kind === 'collision')) {
          const n = normalizeCollision({
            position_mm: firstValue(seg.to, seg.from, seg.position_mm, null),
            seg_index: firstValue(seg.seg_index, seg.segIndex, 0),
            code: 'collision'
          });
          if (n) out.push(n);
        }
      });
    });
    return out;
  }

  function syncCollisionButton(collisions) {
    const seen = new Set();
    const unique = [];
    (collisions || []).forEach((c) => {
      if (!c || !c.pos || c.pos.length < 3) return;
      const key = `${c.segIndex}|${c.pos.map((v) => Math.round(numeric(v, 0) * 10)).join(',')}|${c.kind}`;
      if (seen.has(key)) return;
      seen.add(key);
      unique.push(c);
    });
    state.simCollisions = unique;
    const btn = el('sim-collision-btn');
    if (btn) {
      btn.textContent = `Lompat Tabrakan (${unique.length})`;
      btn.disabled = unique.length === 0;
    }
    return unique;
  }

  function setNotice(text, isError) {
    const node = el('notice');
    node.textContent = text;
    node.className = isError ? 'notice error' : 'notice';
    node.setAttribute('role', isError ? 'alert' : 'status');
    const warn = el('scan-warning');
    if (isError && warn && !warn.hidden) warn.setAttribute('role', 'region');
    if (!isError) el('retry-btn').hidden = true;
  }

  function callHost(action, data) {
    return new Promise((resolve, reject) => {
      const id = 'req_' + (state.seq++);
      const requestData = Object.assign({ model_key: state.modelKey, revision: state.revision }, data || {});
      const timer = setTimeout(() => {
        state.pending.delete(id);
        reject(new Error('SketchUp tidak merespons dalam 15 detik. Coba lagi.'));
      }, 15000);
      state.pending.set(id, { resolve, reject, timer, action, revision: requestData.revision, modelKey: requestData.model_key });
      const payload = JSON.stringify({ id, action, data: requestData });
      if (window.sketchup && typeof window.sketchup.cnc_command === 'function') {
        window.sketchup.cnc_command(payload);
      } else {
        state.pending.delete(id);
        reject(new Error('Penghubung SketchUp tidak tersedia.'));
      }
    });
  }

  async function runBackend(action, data) {
    const revision = state.revision;
    const start = await callHost(action, data);
    if (!start.job_id) return start;
    const jobId = start.job_id;
    state.activeJobId = jobId;
    let status = start;
    const deadline = Date.now() + 120000;
    try {
      while (status.state === 'running' || status.state === 'cancelling') {
        if (revision !== state.revision || Date.now() >= deadline) {
          throw new Error(revision !== state.revision ? 'Setelan berubah saat hitungan berjalan. Hasil lama dibatalkan.' : 'Hitungan CNC melewati batas 120 detik. Coba lagi.');
        }
        await new Promise((resolve) => setTimeout(resolve, 150));
        status = await callHost('cnc_job_status', { job_id: jobId });
      }
      if (status.state !== 'succeeded') throw new Error(status.error?.message || 'Penghitungan CNC gagal.');
      if (revision !== state.revision) throw new Error('Setelan berubah saat hitungan selesai. Hasil lama tidak dipakai.');
      const chunks = [];
      for (let index = 0; index < status.chunk_count; index += 1) {
        const part = await callHost('cnc_job_chunk', { job_id: jobId, index });
        if (revision !== state.revision) throw new Error('Setelan berubah saat hasil diterima. Hasil lama tidak dipakai.');
        chunks.push(part.chunk);
      }
      const result = JSON.parse(chunks.join(''));
      result.__job_id = jobId;
      return result;
    } catch (error) {
      callHost('cnc_job_cancel', { job_id: jobId }).catch(() => {});
      throw error;
    } finally {
      if (state.activeJobId === jobId) state.activeJobId = null;
    }
  }

  function hasDxf(result) {
    return result?.has_dxf ?? Boolean(result?.dxf_content);
  }

  window.sketCncHost = {
    reply(msg) {
      const entry = state.pending.get(msg.id);
      if (!entry) return;
      state.pending.delete(msg.id);
      clearTimeout(entry.timer);
      if (entry.action !== 'panel_ready' && (entry.revision !== state.revision || entry.modelKey !== state.modelKey)) {
        const result = msg && msg.result;
        if (['generate_cam', 'nest_and_dxf'].includes(entry.action) && result && result.job_id) {
          callHost('cnc_job_cancel', { job_id: result.job_id }).catch(() => {});
        }
        entry.reject(new Error('Respons lama diabaikan karena model atau setelan berubah.'));
        return;
      }
      if (msg.error) {
        entry.reject(new Error(msg.error));
      } else {
        entry.resolve(msg.result || {});
      }
    },
    onSelectionChange(count) {
      if (state.pendingScan) clearScanWarning();
      if (!state.parts.length) {
        setNotice(count > 0 ? `${count} objek dipilih. Klik Pindai pilihan.` : 'Pilih komponen di SketchUp, lalu pindai papan.', false);
      }
      invalidateResults('Pilihan model berubah. Pindai ulang sebelum ekspor.');
    }
  };

  function setBusy(busy) {
    state.busy = busy;
    document.body.setAttribute('aria-busy', busy ? 'true' : 'false');
    BUSY_BUTTONS.forEach((id) => {
      const btn = el(id);
      if (btn) btn.disabled = busy || !state.panelReady;
    });
    document.querySelectorAll('#beg-tool-cards button').forEach((cardBtn) => {
      cardBtn.disabled = busy || !state.panelReady;
    });
    if (!busy) {
      const blocked = hasSafetyError(state.camResult);
      el('nest-btn').disabled = state.parts.length === 0;
      el('export-dxf-btn').disabled = !eligibleDxf();
      el('preview-su-btn').disabled = blocked || !eligibleCam();
      el('save-gcode-btn').disabled = blocked || !eligibleCam();
      if (el('review-safe-all') && !el('review-safe-all').hidden) {
        el('review-safe-all').disabled = !el('review-tabs');
      }
      renderBeginnerButtons();
    } else if (el('review-safe-all')) {
      el('review-safe-all').disabled = true;
    }
    updatePrimaryAction();
  }

  function eligibleNest() { return state.panelReady && state.nestResult && state.nestRevision === state.revision && state.nestModelKey === state.modelKey && state.nestSource === 'panel' && !!state.nestJobId; }
  function eligibleCam() { return state.panelReady && state.camResult && state.camRevision === state.revision && state.camModelKey === state.modelKey && state.camSource === 'panel' && !!state.camJobId; }
  function eligibleDxf() {
    if (eligibleCam()) return !hasSafetyError(state.camResult) && hasDxf(state.camResult);
    return eligibleNest() && hasDxf(state.nestResult);
  }

  function invalidateResults(message) {
    window.SketCamReview.clear();
    state.preflightBlocked = false;
    state.reviewUndo = null;
    el('review-history').hidden = true;
    if (state.camResult || state.hadCamBefore) state.dirtyAfterChange = true;
    state.revision += 1;
    state.nestRevision = null;
    state.camRevision = null;
    const clearPreview = state.previewVisible;
    if (state.camResult || state.nestResult) clearDerivedResults();
    state.previewVisible = false;
    el('export-dxf-btn').disabled = true;
    el('preview-su-btn').disabled = true;
    el('save-gcode-btn').disabled = true;
    if (state.activeJobId) callHost('cnc_job_cancel', { job_id: state.activeJobId }).catch(() => {});
    if (clearPreview && state.modelKey) callHost('toggle_preview', { visible: false }).catch(() => {});
    invalidateSimFullscreen();
    if (message) setNotice(message, false);
    renderBeginner();
    updatePrimaryAction();
  }

  function runGuarded(fn, busyText) {
    if (state.busy) return Promise.resolve();
    setBusy(true);
    if (busyText) setNotice(busyText, false);
    return Promise.resolve().then(fn).then((res) => {
      state.lastFailed = null;
      el('retry-btn').hidden = true;
      return res;
    }).catch((err) => {
      setNotice(err && err.message ? err.message : String(err), true);
      state.lastFailed = fn;
      el('retry-btn').hidden = false;
    }).finally(() => {
      setBusy(false);
    });
  }

  function applyTheme(theme) {
    document.documentElement.classList.add('theme-switching');
    document.documentElement.dataset.theme = theme;
    void document.documentElement.offsetHeight;
    requestAnimationFrame(() => document.documentElement.classList.remove('theme-switching'));
    const btn = el('theme-toggle-btn');
    btn.setAttribute('aria-pressed', theme === 'dark' ? 'true' : 'false');
    btn.textContent = theme === 'dark' ? 'Mode terang' : 'Mode gelap';
  }

  // Single visibility coordinator for Beginner Mode (3 steps) and Expert Mode (5 tabs).
  function syncUiMode() {
    const isBeginner = state.uiMode === 'beginner';
    document.body.classList.toggle('mode-beginner', isBeginner);
    document.body.classList.toggle('mode-expert', !isBeginner);
    const segments = document.querySelector('.segments');
    if (segments) segments.hidden = isBeginner;
    el('beginner-workspace').hidden = !isBeginner;

    const toggleBtn = el('ui-mode-toggle-btn');
    if (toggleBtn) {
      toggleBtn.textContent = isBeginner ? 'Mode Ahli' : 'Mode Pemula';
      toggleBtn.setAttribute('aria-pressed', isBeginner ? 'false' : 'true');
    }

    const step = Math.max(1, Math.min(3, Number(state.beginnerStep) || 1));
    state.beginnerStep = step;
    [1, 2, 3].forEach((n) => {
      const pane = el(`beg-step-${n}`);
      const btn = el(`beg-step-btn-${n}`);
      if (pane) pane.hidden = !isBeginner || n !== step;
      if (btn) {
        if (isBeginner && n === step) btn.setAttribute('aria-current', 'step');
        else btn.removeAttribute('aria-current');
      }
    });

    const showOutput = isBeginner ? step === 3 : state.activeView === 'output';
    if (!showOutput) {
      if (state.simFullscreen) exitSimFullscreen(false);
      if (state.simPlayer && state.simPlaying) {
        state.simPlayer.pause();
        updateSimHud(state.simPlayer.getState());
      }
    }

    document.querySelectorAll('[role="tabpanel"]').forEach((panel) => {
      panel.hidden = isBeginner
        ? !(showOutput && panel.id === 'view-output')
        : panel.id !== `view-${state.activeView}`;
    });

    if (showOutput) {
      drawCamPreview();
      if (state.camViewMode === 'sim') syncSimMode();
    }
    if (isBeginner) renderBeginner();
    else if (state.activeView === 'tools') updateToolPreview();
    else if (state.activeView === 'ops25d' || state.activeView === 'advanced') updateMiniPreviews();
    syncToolPreviewVisibility();
    updatePrimaryAction();
  }

  function switchView(viewName) {
    state.activeView = viewName;
    const tabs = Array.prototype.slice.call(document.querySelectorAll('[role="tab"]'));
    tabs.forEach((tab) => {
      const active = tab.dataset.view === viewName;
      tab.setAttribute('aria-selected', active ? 'true' : 'false');
      tab.tabIndex = active ? 0 : -1;
    });
    if (state.uiMode === 'beginner') {
      if (viewName === 'output') state.beginnerStep = 3;
      else if (viewName === 'parts') state.beginnerStep = 1;
      else state.beginnerStep = 2;
    }
    syncUiMode();
  }

  function bindTabs() {
    const tabs = Array.prototype.slice.call(document.querySelectorAll('[role="tab"]'));
    tabs.forEach((tab) => {
      tab.addEventListener('click', () => switchView(tab.dataset.view));
      tab.addEventListener('keydown', (e) => {
        const current = tabs.indexOf(tab);
        let next = current;
        if (e.key === 'ArrowRight') next = (current + 1) % tabs.length;
        else if (e.key === 'ArrowLeft') next = (current - 1 + tabs.length) % tabs.length;
        else if (e.key === 'Home') next = 0;
        else if (e.key === 'End') next = tabs.length - 1;
        else return;
        e.preventDefault();
        switchView(tabs[next].dataset.view);
        tabs[next].focus();
      });
    });
  }

  function updatePrimaryAction() {
    const btn = el('primary-action');
    if (!state.parts.length) {
      btn.textContent = 'Pindai pilihan';
      btn.dataset.step = 'scan';
    } else if (state.preflightBlocked || (eligibleCam() && hasSafetyError(state.camResult))) {
      btn.textContent = 'Periksa masalah';
      btn.dataset.step = 'review';
    } else if (!eligibleNest() && state.uiMode === 'expert' && state.activeView === 'parts') {
      btn.textContent = 'Tata papan';
      btn.dataset.step = 'nest';
    } else if (!eligibleCam()) {
      btn.textContent = state.uiMode === 'beginner' ? 'Hitung jalur potong' : 'Hitung semua jalur';
      btn.dataset.step = 'cam';
    } else {
      btn.textContent = 'Simpan kode mesin';
      btn.dataset.step = 'export_gcode';
    }
    const isBeginner = state.uiMode === 'beginner';
    btn.classList.toggle('primary', !isBeginner);
    btn.classList.toggle('secondary', isBeginner);
    btn.disabled = !state.panelReady || state.busy || (btn.dataset.step === 'export_gcode' && (!eligibleCam() || hasSafetyError(state.camResult)));
  }

  function isInactiveAdvancedInput(input) {
    if (input.id === 'vcarve-flat-depth') return !el('vcarve-enabled')?.checked;
    if (input.id === 'chamfer-width') return !el('chamfer-enabled')?.checked;
    if (input.id === 'ds-pin-dia' || input.id === 'ds-pin-depth') return !el('ds-enabled')?.checked;
    if (input.id === 's3d-stock-leave' || input.id === 's3d-stepover') return !el('s3d-enabled')?.checked;
    return false;
  }

  function requireParameters(selector) {
    for (const input of document.querySelectorAll(selector)) {
      if (input.disabled || input.type !== 'number' || isInactiveAdvancedInput(input)) continue;
      if (!input.value.trim() || !Number.isFinite(input.valueAsNumber) ||
          input.validity.rangeOverflow || input.validity.rangeUnderflow ||
          (input.id === 'ops-tab-count' && !Number.isInteger(input.valueAsNumber))) {
        const label = input.closest('label')?.firstChild?.textContent?.trim() || input.id;
        throw new Error('Periksa nilai ' + label + '.');
      }
    }
  }

  function sheetConfig() {
    requireParameters('#view-parts input.num');
    return {
      width_mm: parseNum('sheet-w', 1220, 1, 10000),
      length_mm: parseNum('sheet-h', 2440, 1, 10000),
      gap_mm: parseNum('sheet-gap', 8, 0, 100),
      border_margin_mm: parseNum('sheet-margin', 10, 0, 500)
    };
  }

  function cornerReliefConfig() {
    return {
      mode: el('relief-mode').value,
      tool_diameter_mm: parseNum('relief-dia', 6, 0.5, 100)
    };
  }

  function ops25dConfig() {
    requireParameters('#view-ops25d input.num, #view-advanced input.num');
    return {
      profile_tool_id: el('ops-tool-id').value || 'endmill_6',
      profile_cut_side: el('ops-cut-side').value,
      pocket_strategy: el('ops-pocket-strategy').value,
      drill_mode: el('ops-drill-mode').value,
      peck_step_mm: parseNum('ops-peck-step', 3, 0.5, 100),
      part_tab_counts: { ...state.partTabs },
      tab_count: Math.round(parseNum('ops-tab-count', 0, 0, 12)),
      tab_width_mm: parseNum('ops-tab-width', 10, 0.5, 200),
      tab_height_mm: parseNum('ops-tab-height', 2.5, 0, 100),
      ramp_length_mm: parseNum('ops-ramp-len', 0, 0, 500),
      safe_z_mm: parseNum('ops-safe-z', 5, 0, 200),
      overcut_mm: parseNum('ops-overcut', 0.3, 0, 1)
    };
  }

  function advancedConfigs() {
    return {
      v_carve: {
        enabled: el('vcarve-enabled').checked,
        tool_id: el('vcarve-tool-id').value || 'vbit_90_12',
        flat_depth_mm: parseNum('vcarve-flat-depth', 4, 0.5, 100)
      },
      chamfer: {
        enabled: el('chamfer-enabled').checked,
        tool_id: el('vcarve-tool-id').value || 'vbit_90_12',
        width_mm: parseNum('chamfer-width', 2, 0.5, 50)
      },
      double_sided: {
        enabled: el('ds-enabled').checked,
        flip_axis: el('ds-flip-axis').value,
        pin_diameter_mm: parseNum('ds-pin-dia', 6, 0.5, 50),
        pin_depth_mm: parseNum('ds-pin-depth', 2, 2, 100)
      },
      surface_3d: {
        enabled: el('s3d-enabled').checked,
        roughing_tool_id: el('s3d-rough-tool').value || 'endmill_6',
        finishing_tool_id: el('s3d-finish-tool').value || 'ball_6',
        stock_to_leave_mm: parseNum('s3d-stock-leave', 0.8, 0, 20),
        finishing_stepover_pct: parseNum('s3d-stepover', 15, 1, 50),
        raster_angle_deg: parseNum('s3d-angle', 0, 0, 180)
      }
    };
  }

  function makeCell(text) {
    const td = document.createElement('td');
    td.textContent = text;
    return td;
  }

  function renderParts() {
    const tbody = el('part-rows');
    tbody.replaceChildren();
    el('part-count-badge').textContent = `${state.parts.length} papan`;
    el('parts-empty').hidden = state.parts.length > 0;
    el('parts-table-wrap').hidden = state.parts.length === 0;
    el('nest-btn').disabled = state.parts.length === 0;

    state.parts.forEach((p, idx) => {
      const tr = document.createElement('tr');
      const feats = [];
      if (p.through_holes && p.through_holes.length) feats.push(`${p.through_holes.length} lubang`);
      if (window.SketCamReview.edgeSection(p)) feats.push('Lubang dari tepi');
      else if (p.pockets && p.pockets.length) feats.push(`${p.pockets.length} kantong`);
      if (p.drills && p.drills.length) feats.push(`${p.drills.length} bor`);
      if (p.has_3d_surface) feats.push('3D');

      tr.appendChild(makeCell(p.name));
      tr.appendChild(makeCell(`${Math.round(numeric(p.width_mm, 0))} x ${Math.round(numeric(p.height_mm, 0))}`));
      tr.appendChild(makeCell(Number(p.thickness_mm).toLocaleString('id-ID', {maximumFractionDigits: 3})));

      const grainTd = document.createElement('td');
      const grain = document.createElement('select');
      grain.dataset.partGrain = String(idx);
      grain.setAttribute('aria-label', `Arah serat ${p.name}`);
      [['none', 'Bebas'], ['x', 'X'], ['y', 'Y']].forEach(([value, label]) => {
        const opt = document.createElement('option');
        opt.value = value;
        opt.textContent = label;
        opt.selected = p.grain === value;
        grain.appendChild(opt);
      });
      grainTd.appendChild(grain);
      tr.appendChild(grainTd);
      tr.appendChild(makeCell(feats.length ? feats.join(', ') : 'Keliling'));

      const qtyTd = document.createElement('td');
      const qty = document.createElement('input');
      qty.type = 'number';
      qty.min = '1';
      qty.max = '500';
      qty.className = 'qty-input num';
      qty.value = String(p.qty ?? 1);
      qty.dataset.partQty = String(idx);
      qty.setAttribute('aria-label', `Jumlah ${p.name}`);
      qtyTd.appendChild(qty);
      tr.appendChild(qtyTd);
      tbody.appendChild(tr);
    });

    tbody.querySelectorAll('[data-part-grain]').forEach((sel) => {
      sel.addEventListener('change', (e) => {
        state.parts[Number(e.target.dataset.partGrain)].grain = e.target.value;
      });
    });
    tbody.querySelectorAll('[data-part-qty]').forEach((inp) => {
      inp.addEventListener('change', (e) => {
        const qty = Number(e.target.value);
        e.target.setCustomValidity(Number.isInteger(qty) && qty >= 1 && qty <= 500 ? '' : 'Jumlah harus bilangan bulat 1–500.');
        if (!e.target.reportValidity()) { state.parts[Number(e.target.dataset.partQty)].qty = null; return; }
        state.parts[Number(e.target.dataset.partQty)].qty = qty;
        invalidateResults('Jumlah papan berubah. Hitung ulang sebelum ekspor.');
      });
    });
    updatePrimaryAction();
    renderBeginner();
  }

  function markSelectedToolRow(tbody, id) {
    tbody.querySelectorAll('tr').forEach((row) => {
      row.classList.toggle('selected-row', row.dataset.toolId === id);
    });
  }

  function renderTools() {
    const tbody = el('tool-rows');
    tbody.replaceChildren();
    state.tools.forEach((t, idx) => {
      const tr = document.createElement('tr');
      tr.dataset.toolId = t.id;
      tr.classList.add('clickable-row');
      makeToolRow(t).forEach((td) => tr.appendChild(td));
      const actionTd = document.createElement('td');
      const edit = document.createElement('button');
      edit.type = 'button';
      edit.className = 'mini';
      edit.dataset.editTool = String(idx);
      edit.textContent = 'Ubah';
      actionTd.appendChild(edit);
      const remove = document.createElement('button');
      remove.type = 'button';
      remove.className = 'mini danger';
      remove.dataset.deleteTool = String(idx);
      remove.setAttribute('aria-label', `Hapus ${t.name} dari daftar aktif`);
      remove.textContent = 'Hapus';
      actionTd.appendChild(remove);
      tr.appendChild(actionTd);
      tr.addEventListener('click', () => {
        state.selectedToolId = t.id;
        fillToolForm(t);
        markSelectedToolRow(tbody, t.id);
        updateToolPreview();
      });
      tbody.appendChild(tr);
    });
    markSelectedToolRow(tbody, state.selectedToolId);
    tbody.querySelectorAll('[data-edit-tool]').forEach((btn) => {
      btn.addEventListener('click', () => fillToolForm(state.tools[Number(btn.dataset.editTool)]));
    });

    const fillSelect = (id, filterFn, fallbackId) => {
      const sel = el(id);
      const prev = sel.value;
      sel.replaceChildren();
      state.tools.filter(filterFn).forEach((t) => {
        const opt = document.createElement('option');
        opt.value = t.id;
        opt.textContent = `T${t.number} · ${t.name} (Ø${t.diameter_mm} mm)`;
        sel.appendChild(opt);
      });
      if (Array.prototype.some.call(sel.options, (o) => o.value === prev)) sel.value = prev;
      else if (Array.prototype.some.call(sel.options, (o) => o.value === fallbackId)) sel.value = fallbackId;
    };
    const PROFILE_TOOLS = ['end_mill', 'compression', 'down_cut', 'o_flute'];
    const ROUGH_3D_TOOLS = ['end_mill', 'surfacing', 'ball_nose', 'tapered_ball'];
    const FINISH_TOOLS = ['ball_nose', 'tapered_ball', 'end_mill'];
    fillSelect('ops-tool-id', (t) => PROFILE_TOOLS.indexOf(t.tool_type) >= 0, 'endmill_6');
    fillSelect('vcarve-tool-id', (t) => t.tool_type === 'v_bit', 'vbit_90_12');
    fillSelect('s3d-rough-tool', (t) => ROUGH_3D_TOOLS.indexOf(t.tool_type) >= 0, 'endmill_6');
    fillSelect('s3d-finish-tool', (t) => FINISH_TOOLS.indexOf(t.tool_type) >= 0, 'ball_6');
    updateMiniPreviews();
  }

  function renderToolCatalog() {
    const select = el('tool-catalog-select');
    select.replaceChildren();
    const placeholder = document.createElement('option');
    placeholder.value = '';
    placeholder.textContent = state.catalog.length ? 'Pilih pisau katalog' : 'Tidak ada pisau baru';
    select.appendChild(placeholder);
    state.catalog.forEach((tool) => {
      const option = document.createElement('option');
      option.value = tool.id;
      const blocked = tool.catalog_only || tool.cam_supported === false;
      option.textContent = `${tool.name} · ${tool.diameter_mm} mm${blocked ? ' (belum didukung CAM)' : ''}`;
      option.disabled = !!blocked;
      select.appendChild(option);
    });
    el('tool-catalog-import-btn').disabled = !state.catalog.some((tool) => !tool.catalog_only && tool.cam_supported !== false);
  }

  function makeToolRow(t) {
    return [
      makeCell(`T${t.number}`),
      makeCell(t.name),
      makeCell(TOOL_TYPES[t.tool_type] || t.tool_type),
      makeCell(numeric(t.diameter_mm, 0).toFixed(1)),
      makeCell(numeric(t.flute_length_mm, 0).toFixed(0)),
      makeCell(CUT_DIRS[t.cut_direction] || t.cut_direction || '-'),
      makeCell(`${numeric(t.pass_depth_mm, 0).toFixed(1)} mm`),
      makeCell(String(Math.round(numeric(t.feed_rate_mm_min, 0))))
    ];
  }

  function isBegStep2Visible() {
    return state.uiMode === 'beginner' && state.beginnerStep === 2;
  }

  function isExpertViewVisible(viewName) {
    return state.uiMode === 'expert' && state.activeView === viewName;
  }

  function syncPreviewSpinButtons() {
    const syncBtn = (btnId, preview) => {
      const btn = el(btnId);
      if (!btn) return;
      const st = preview && typeof preview.getState === 'function' ? preview.getState() : null;
      const spinning = !!(st && st.spinning);
      const is2d = !!(st && st.mode === '2d');
      const reduced = !!(st && st.reduced) || !!(reducedMotionQuery && reducedMotionQuery.matches);
      if (reduced) {
        btn.textContent = 'Putar dimatikan';
        btn.title = 'Putaran otomatis dinonaktifkan karena preferensi gerakan minimal sistem. Putar manual dengan seret atau tombol panah.';
      } else {
        btn.textContent = spinning ? 'Jeda' : 'Putar';
        btn.removeAttribute('title');
      }
      btn.setAttribute('aria-pressed', spinning && !reduced ? 'true' : 'false');
      btn.classList.toggle('active-toggle', spinning && !reduced);
      btn.disabled = is2d || reduced;
    };
    syncBtn('beg-preview-spin-btn', state.begToolPreview);
    syncBtn('tool-preview-spin-btn', state.toolPreview);
    if (el('beg-preview-reset-btn')) el('beg-preview-reset-btn').disabled = state.begToolPreviewMode === '2d';
    if (el('tool-preview-reset-btn')) el('tool-preview-reset-btn').disabled = state.toolPreviewMode === '2d';
  }

  function syncToolPreviewVisibility() {
    if (state.begToolPreview && typeof state.begToolPreview.setVisible === 'function') {
      state.begToolPreview.setVisible(isBegStep2Visible());
    }
    if (state.toolPreview && typeof state.toolPreview.setVisible === 'function') {
      state.toolPreview.setVisible(isExpertViewVisible('tools'));
    }
    state.miniPreviews.forEach((preview, canvasId) => {
      if (!preview || typeof preview.setVisible !== 'function') return;
      const show = canvasId === 'ops-mini-canvas'
        ? isExpertViewVisible('ops25d')
        : isExpertViewVisible('advanced');
      preview.setVisible(show);
    });
    syncPreviewSpinButtons();
  }

  function ensureBeginnerToolPreview() {
    if (state.begToolPreview) return state.begToolPreview;
    if (!isBegStep2Visible()) return null;
    const canvas = el('beg-tool-preview-canvas');
    if (!canvas || !window.SketToolPreview || typeof window.SketToolPreview.createToolPreview !== 'function') return null;
    try {
      state.begToolPreview = window.SketToolPreview.createToolPreview(canvas, {
        mode: state.begToolPreviewMode,
        visible: true,
        onStateChange: syncPreviewSpinButtons
      });
    } catch (err) {
      return null;
    }
    syncPreviewSpinButtons();
    return state.begToolPreview;
  }

  function ensureToolPreview() {
    if (state.toolPreview) return state.toolPreview;
    if (!isExpertViewVisible('tools')) return null;
    if (!window.SketToolPreview || typeof window.SketToolPreview.createToolPreview !== 'function') return null;
    try {
      state.toolPreview = window.SketToolPreview.createToolPreview(el('tool-preview-canvas'), {
        mode: state.toolPreviewMode,
        visible: true,
        onStateChange: syncPreviewSpinButtons
      });
    } catch (err) {
      return null;
    }
    syncPreviewSpinButtons();
    return state.toolPreview;
  }

  function ensureMiniPreview(canvasId) {
    if (state.miniPreviews.has(canvasId)) return state.miniPreviews.get(canvasId);
    const shouldShow = canvasId === 'ops-mini-canvas'
      ? isExpertViewVisible('ops25d')
      : isExpertViewVisible('advanced');
    if (!shouldShow) return null;
    if (!window.SketToolPreview || typeof window.SketToolPreview.createToolPreview !== 'function') return null;
    let preview = null;
    try {
      preview = window.SketToolPreview.createToolPreview(el(canvasId), { mode: '3d', visible: true });
    } catch (err) {
      preview = null;
    }
    state.miniPreviews.set(canvasId, preview);
    return preview;
  }

  function setBeginnerPreviewMode(mode) {
    state.begToolPreviewMode = mode;
    ['3d', '2d'].forEach((m) => {
      const btn = el(`beg-preview-${m}-btn`);
      if (!btn) return;
      const active = m === mode;
      btn.classList.toggle('active-toggle', active);
      btn.setAttribute('aria-pressed', active ? 'true' : 'false');
    });
    const preview = ensureBeginnerToolPreview();
    if (preview) {
      try { preview.setMode(mode); } catch (err) { /* ignore */ }
    }
    syncPreviewSpinButtons();
  }

  function setToolPreviewMode(mode) {
    state.toolPreviewMode = mode;
    ['3d', '2d'].forEach((m) => {
      const btn = el(`tool-preview-${m}-btn`);
      const active = m === mode;
      btn.classList.toggle('active-toggle', active);
      btn.setAttribute('aria-pressed', active ? 'true' : 'false');
    });
    const preview = ensureToolPreview();
    if (preview) {
      try { preview.setMode(mode); } catch (err) { /* module may not support mode yet */ }
    }
    syncPreviewSpinButtons();
  }

  function nextToolNumber(excludeId) {
    const used = new Set(state.tools.filter((t) => !excludeId || t.id !== excludeId).map((t) => Number(t.number)));
    for (let number = 1; number <= 99; number += 1) if (!used.has(number)) return number;
    return null;
  }

  function clampedToolNumber(excludeId) {
    return nextToolNumber(excludeId);
  }

  function uniqueToolId() {
    let id = '';
    do {
      id = `custom_${Date.now().toString(36)}_${state.seq++}`;
    } while (state.tools.some((t) => t.id === id));
    return id;
  }

  function toolFromForm() {
    const formId = el('tool-id').value || state.selectedToolId;
    const existing = state.tools.find((t) => t.id === formId);
    const tool = {
      id: formId || uniqueToolId(),
      number: parseNum('tool-number', 1, 1, 99),
      name: el('tool-name').value.trim(),
      tool_type: el('tool-type').value,
      diameter_mm: parseNum('tool-dia', 4, 0.5, 100),
      shank_diameter_mm: parseNum('tool-shank', 6, 0.5, 100),
      flute_length_mm: parseNum('tool-flute', 22, 1, 200),
      cut_direction: el('tool-cut-dir').value,
      v_angle_deg: parseNum('tool-vangle', 0, 0, 180),
      tip_radius_mm: parseNum('tool-tip-radius', 0, 0, 50),
      pass_depth_mm: parseNum('tool-pass', 2.5, 0.1, 100),
      stepover_pct: parseNum('tool-stepover', 40, 1, 100),
      feed_rate_mm_min: parseNum('tool-feed', 1100, 1, 10000),
      plunge_rate_mm_min: parseNum('tool-plunge', 350, 1, 3000),
      spindle_rpm: parseNum('tool-rpm', 15000, 1, 30000)
    };
    if (existing && existing.flutes !== undefined) tool.flutes = existing.flutes;
    if (existing && existing.upcut_length_mm !== undefined) tool.upcut_length_mm = existing.upcut_length_mm;
    return tool;
  }

  function updateToolPreview() {
    const tool = toolFromForm();
    el('tool-preview-label').textContent = `Pratinjau: T${tool.number} ${tool.name || 'tanpa nama'}`;
    const readout = el('tool-specs-readout');
    readout.replaceChildren();
    [
      ['Ø', `${tool.diameter_mm.toFixed(1)} mm`],
      ['Shank', `${tool.shank_diameter_mm.toFixed(1)} mm`],
      ['Flute', `${tool.flute_length_mm.toFixed(1)} mm`],
      ['Arah', CUT_DIRS[tool.cut_direction] || tool.cut_direction],
      ['Sudut V', `${tool.v_angle_deg.toFixed(0)}°`],
      ['Radius R', `${tool.tip_radius_mm.toFixed(1)} mm`]
    ].forEach(([k, v]) => {
      const item = document.createElement('div');
      item.className = 'spec-item';
      const key = document.createElement('span');
      key.className = 'spec-k';
      key.textContent = k;
      const value = document.createElement('span');
      value.className = 'spec-v';
      value.textContent = v;
      item.appendChild(key);
      item.appendChild(value);
      readout.appendChild(item);
    });
    const preview = ensureToolPreview();
    if (preview) {
      try { preview.setTool(tool); } catch (err) { /* degenerate geometry is handled by module */ }
    }
  }

  function updateMiniPreview(selectId, canvasId, infoId) {
    const tool = state.tools.find((t) => t.id === el(selectId).value);
    const info = el(infoId);
    if (!tool) {
      info.textContent = 'Pisau tidak tersedia.';
      return;
    }
    const preview = ensureMiniPreview(canvasId);
    if (preview) {
      try { preview.setTool(tool); } catch (err) { /* ignore degenerate geometry */ }
    }
    info.textContent = `T${tool.number} · Ø${numeric(tool.diameter_mm, 0).toFixed(1)} mm · ${tool.name}`;
  }

  function updateMiniPreviews() {
    MINI_PREVIEWS.forEach(([selectId, canvasId, infoId]) => updateMiniPreview(selectId, canvasId, infoId));
  }

  function updateBeginnerToolPreview(rec, activeToolId) {
    if (!el('beg-tool-preview-card') || !window.SketBeginner) return;
    const matchedOpt = rec.options.find((o) => o.id === activeToolId);
    const previewTool = (matchedOpt && matchedOpt.tool)
      || state.tools.find((t) => t.id === activeToolId)
      || (rec.options[0] && rec.options[0].tool)
      || state.tools[0]
      || null;
    const desc = window.SketBeginner.describeCutterEffect(previewTool);
    el('beg-preview-title').textContent = previewTool ? `Pratinjau: ${previewTool.name}` : 'Pratinjau 3D Mata Pisau';
    el('beg-preview-type-chip').textContent = desc.shortType;
    el('beg-preview-effect').textContent = desc.effectText;

    const gauge = el('beg-reach-gauge');
    const specs = el('beg-preview-specs');
    gauge.replaceChildren();
    specs.replaceChildren();

    if (!previewTool) {
      gauge.className = 'reach-gauge num';
      gauge.textContent = 'Belum ada mata pisau yang dipilih.';
      return;
    }

    const fmt = (v, d) => Number(v || 0).toLocaleString('id-ID', { maximumFractionDigits: d });
    const fluteMm = window.SketBeginner.effectiveFluteMm(previewTool);
    const reqMm = state.parts.length > 0 ? Number(rec.requiredDepthMm || 0) : 0;
    const marginMm = fluteMm - reqMm;
    const safe = marginMm >= -1e-6;

    const gTitle = document.createElement('strong');
    const gSub = document.createElement('span');
    if (reqMm > 0) {
      gauge.className = 'reach-gauge num ' + (safe ? 'safe' : 'warn');
      if (safe) {
        gTitle.textContent = `Jangkauan aman: bilah ${fmt(fluteMm, 0)} mm melampaui tebal potong ${fmt(reqMm, 1)} mm`;
        gSub.textContent = `Sisa ruang tajam ${fmt(Math.max(0, marginMm), 1)} mm di atas permukaan papan (garis hijau pada model 3D).`;
      } else {
        gTitle.textContent = `Bilah terlalu pendek: tajam ${fmt(fluteMm, 0)} mm kurang dari ${fmt(reqMm, 1)} mm`;
        gSub.textContent = `Kurang ${fmt(Math.abs(marginMm), 1)} mm untuk menembus papan ini (garis merah pada model 3D). Pilih pisau lebih panjang atau pisahkan papan tebal di Langkah 1.`;
      }
    } else {
      gauge.className = 'reach-gauge num';
      gTitle.textContent = `Panjang bagian tajam: ${fmt(fluteMm, 0)} mm`;
      gSub.textContent = 'Pindai papan di Langkah 1 agar tinggi papan pembanding tampil di samping mata pisau 3D.';
    }
    gauge.append(gTitle, gSub);

    const shankMm = Number(previewTool.shank_diameter_mm || previewTool.diameter_mm || 6);
    [
      ['Diameter potong', `Ø${fmt(previewTool.diameter_mm, 1)} mm`],
      ['Panjang tajam', `${fmt(fluteMm, 0)} mm`],
      ['Diameter gagang', `Ø${fmt(shankMm, 1)} mm`],
      ['Arah spiral', CUT_DIRS[previewTool.cut_direction] || desc.shortType],
      ['Kikis per lapis', `${fmt(previewTool.pass_depth_mm, 1)} mm`],
      ['Putaran mesin', `${fmt(previewTool.spindle_rpm, 0)} RPM`]
    ].forEach(([k, v]) => {
      const item = document.createElement('div');
      item.className = 'spec-item';
      const key = document.createElement('span');
      key.className = 'spec-k';
      key.textContent = k;
      const val = document.createElement('span');
      val.className = 'spec-v';
      val.textContent = v;
      item.append(key, val);
      specs.appendChild(item);
    });

    if (isBegStep2Visible()) {
      const preview = ensureBeginnerToolPreview();
      if (preview) {
        const key = [
          previewTool.id,
          previewTool.tool_type,
          previewTool.diameter_mm,
          fluteMm,
          shankMm,
          previewTool.cut_direction || '',
          reqMm.toFixed(2)
        ].join('|');
        if (state.lastBegPreviewKey !== key) {
          state.lastBegPreviewKey = key;
          try {
            if (typeof preview.setBoardDepth === 'function') preview.setBoardDepth(reqMm);
            preview.setTool(previewTool);
          } catch (err) { /* ignore degenerate preview geometry */ }
        }
      }
    }
  }

  function fillToolForm(t) {
    el('tool-form-title').textContent = `Ubah ${t.name}`;
    el('tool-id').value = t.id;
    el('tool-number').disabled = false;
    el('tool-number').value = t.number;
    el('tool-name').value = t.name;
    el('tool-type').value = t.tool_type;
    el('tool-dia').value = t.diameter_mm;
    el('tool-shank').value = t.shank_diameter_mm || t.diameter_mm || 6;
    el('tool-flute').value = t.flute_length_mm || 22;
    el('tool-cut-dir').value = t.cut_direction || 'upcut';
    el('tool-vangle').value = t.v_angle_deg || 0;
    el('tool-tip-radius').value = t.tip_radius_mm || 0;
    el('tool-pass').value = t.pass_depth_mm;
    el('tool-stepover').value = t.stepover_pct || 40;
    el('tool-feed').value = t.feed_rate_mm_min;
    el('tool-plunge').value = t.plunge_rate_mm_min || 350;
    el('tool-rpm').value = t.spindle_rpm;
    state.selectedToolId = t.id;
    updateToolPreview();
  }

  function resetToolForm() {
    el('tool-form-title').textContent = 'Tambah Mata Pisau Baru';
    el('tool-id').value = '';
    const available = clampedToolNumber();
    el('tool-number').value = available == null ? '' : String(available);
    el('tool-number').disabled = available == null;
    el('tool-name').value = '';
    el('tool-type').value = 'end_mill';
    el('tool-dia').value = 4;
    el('tool-shank').value = 6;
    el('tool-flute').value = 22;
    el('tool-cut-dir').value = 'upcut';
    el('tool-vangle').value = 0;
    el('tool-tip-radius').value = 0;
    el('tool-pass').value = 2.5;
    el('tool-stepover').value = 40;
    el('tool-feed').value = 1100;
    el('tool-plunge').value = 350;
    el('tool-rpm').value = 15000;
    state.selectedToolId = '';
    updateToolPreview();
  }

  function validQuantities() {
    const quantities = state.parts.map((part) => Number(part.qty === undefined ? 1 : part.qty));
    return quantities.length > 0 && quantities.every((n) => Number.isInteger(n) && n >= 1)
      && quantities.reduce((sum, n) => sum + n, 0) <= 500
      && Array.from(document.querySelectorAll('[data-part-qty]')).every((input) => input.value && input.validity.valid);
  }

  function sheetThicknessLabel(sheet) {
    const vals = [];
    const seen = new Set();
    (Array.isArray(sheet && sheet.pieces) ? sheet.pieces : []).forEach((p) => {
      const th = Number(p && p.thickness_mm);
      if (!Number.isFinite(th) || th <= 0) return;
      const formatted = Number(th).toLocaleString('id-ID', { maximumFractionDigits: 3 });
      if (!seen.has(formatted)) {
        seen.add(formatted);
        vals.push({ raw: th, text: formatted });
      }
    });
    if (!vals.length) return '';
    if (vals.length === 1) return `Tebal ${vals[0].text} mm`;
    vals.sort((a, b) => a.raw - b.raw);
    return `Tebal ${vals[0].text}–${vals[vals.length - 1].text} mm`;
  }

  function renderSheetCanvasTo(canvas, sheet) {
    if (!canvas) return;
    const ctx = canvas.getContext('2d');
    ctx.clearRect(0, 0, canvas.width, canvas.height);
    if (!sheet) return;

    const sheetW = Math.max(1, numeric(sheet.width_mm, 1220));
    const sheetL = Math.max(1, numeric(sheet.length_mm, 2440));
    const pad = 16;
    const scale = Math.min((canvas.width - pad * 2) / sheetW, (canvas.height - pad * 2) / sheetL);
    const ox = (canvas.width - sheetW * scale) / 2;
    const oy = (canvas.height - sheetL * scale) / 2;

    ctx.strokeStyle = '#64748b';
    ctx.lineWidth = 1.5;
    ctx.strokeRect(ox, oy, sheetW * scale, sheetL * scale);

    (Array.isArray(sheet.pieces) ? sheet.pieces : []).forEach((p) => {
      if (!p.outline || !p.outline.length) return;
      ctx.beginPath();
      p.outline.forEach((pt, idx) => {
        const sx = ox + pt[0] * scale;
        const sy = canvas.height - (oy + pt[1] * scale);
        if (idx === 0) ctx.moveTo(sx, sy);
        else ctx.lineTo(sx, sy);
      });
      ctx.closePath();
      ctx.fillStyle = 'rgba(56, 189, 248, 0.25)';
      ctx.fill();
      ctx.strokeStyle = '#38bdf8';
      ctx.lineWidth = 1.2;
      ctx.stroke();

      ctx.fillStyle = '#f8fafc';
      ctx.font = '11px sans-serif';
      ctx.fillText(p.name, ox + (p.x_mm + 4) * scale, canvas.height - (oy + (p.y_mm + p.height_mm * 0.5) * scale));
    });
  }

  function renderSheetCanvas(sheet) {
    renderSheetCanvasTo(el('sheet-canvas'), sheet);
  }

  function updateNestSheetInfoTo(infoEl, nest, index) {
    if (!infoEl) return;
    const sheets = Array.isArray(nest && nest.sheets) ? nest.sheets : [];
    const sheet = sheets[index] || {};
    const count = Array.isArray(sheet.pieces) ? sheet.pieces.length : 0;
    const totalPlaced = sheets.reduce((n, s) => n + (Array.isArray(s && s.pieces) ? s.pieces.length : 0), 0);
    const thicknesses = new Set();
    sheets.forEach((s) => {
      (Array.isArray(s && s.pieces) ? s.pieces : []).forEach((p) => {
        const th = Number(p && p.thickness_mm);
        if (Number.isFinite(th) && th > 0) thicknesses.add(Number(th).toLocaleString('id-ID', { maximumFractionDigits: 3 }));
      });
    });
    if (sheets.length > 1) {
      const reason = thicknesses.size > 1 ? `Dipisah ${thicknesses.size} ketebalan` : `${sheets.length} lembar`;
      infoEl.textContent = `Menampilkan ${count} dari ${totalPlaced} papan · ${reason}`;
    } else {
      infoEl.textContent = `${count} papan pada 1 lembar`;
    }
  }

  function updateNestSheetInfo(nest, index) {
    updateNestSheetInfoTo(el('nest-sheet-info'), nest, index);
  }

  function drawSheets(nest) {
    const select = el('nest-sheet-select');
    const bar = el('nest-sheet-bar');
    if (!nest || !Array.isArray(nest.sheets) || !nest.sheets.length) {
      state.sheetPreview = null;
      renderSheetCanvas(null);
      bar.hidden = true;
      select.replaceChildren();
      el('nest-sheet-info').textContent = '';
      renderBeginnerNest();
      return;
    }

    state.sheetPreview = nest;
    const total = nest.sheets.length;
    replaceOptions(select, nest.sheets.map((s, i) => {
      const thick = sheetThicknessLabel(s);
      const count = (s && Array.isArray(s.pieces)) ? s.pieces.length : 0;
      return [String(i), `Lembar ${i + 1}/${total}` + (thick ? ` · ${thick}` : '') + ` (${count} papan)`];
    }));
    select.value = '0';
    if (el('beg-sheet-select')) el('beg-sheet-select').value = '0';
    bar.hidden = false;
    updateNestSheetInfo(nest, 0);
    renderSheetCanvas(nest.sheets[0]);
    renderBeginnerNest();
  }

  function drawCamPreview() {
    const canvas = el('cam-canvas');
    const ctx = canvas.getContext('2d');
    ctx.clearRect(0, 0, canvas.width, canvas.height);
    const cam = state.camResult;
    const sheets = cam ? (cam.sheets || (cam.effective_sheet ? [cam.effective_sheet] : [])) : [];
    if (!sheets.length || state.camViewMode === 'sim') return;

    const sheetIndex = parseNum('sim-sheet-select', Number(sheets[0].sheet_index ?? 0), 0, 999);
    const sheet = sheets.find((s, i) => Number(s.sheet_index ?? i) === sheetIndex) || sheets[0];
    const resolvedIndex = Number(sheet.sheet_index ?? 0);
    const sheetW = Math.max(1, numeric(sheet.width_mm, 1220));
    const sheetL = Math.max(1, numeric(sheet.length_mm, 2440));
    const side = el('sim-side-select').value || 'top';
    const flipAxis = String(el('ds-flip-axis').value || 'x').toLowerCase();
    const focusIndex = el('sim-focus-part-select').selectedIndex - 1;

    let minX = 0;
    let minY = 0;
    let viewW = sheetW;
    let viewH = sheetL;
    let focusBox = null;
    if (focusIndex >= 0 && Array.isArray(sheet.pieces) && sheet.pieces[focusIndex]) {
      const piece = sheet.pieces[focusIndex];
      let fx = numeric(piece.x_mm, 0);
      let fy = numeric(piece.y_mm, 0);
      const fw = Math.max(1, numeric(piece.width_mm, 1));
      const fh = Math.max(1, numeric(piece.height_mm, 1));
      if (side === 'bottom') {
        if (flipAxis === 'y') fy = sheetL - fy - fh;
        else fx = sheetW - fx - fw;
      }
      focusBox = { x: fx, y: fy, w: fw, h: fh };
      const margin = Math.max(8, Math.min(fw, fh) * 0.08);
      minX = fx - margin;
      minY = fy - margin;
      viewW = fw + margin * 2;
      viewH = fh + margin * 2;
    }

    const pad = 16;
    const scale = Math.min((canvas.width - pad * 2) / viewW, (canvas.height - pad * 2) / viewH);
    const ox = (canvas.width - viewW * scale) / 2;
    const oy = (canvas.height - viewH * scale) / 2;
    const toCanvasX = (x) => ox + (x - minX) * scale;
    const toCanvasY = (y) => canvas.height - (oy + (y - minY) * scale);
    const alignPoint = (pt, tpSide) => {
      const x = numeric(pt[0], 0);
      const y = numeric(pt[1], 0);
      if (side === 'both' && tpSide === 'bottom') {
        return flipAxis === 'y' ? [x, sheetL - y] : [sheetW - x, y];
      }
      return [x, y];
    };

    ctx.strokeStyle = focusBox ? '#334155' : '#475569';
    ctx.lineWidth = 1;
    ctx.strokeRect(toCanvasX(0), toCanvasY(sheetL), sheetW * scale, sheetL * scale);
    if (focusBox) {
      ctx.strokeStyle = '#64748b';
      ctx.strokeRect(toCanvasX(focusBox.x), toCanvasY(focusBox.y + focusBox.h), focusBox.w * scale, focusBox.h * scale);
    }

    const buckets = {
      rapid: { color: 'rgba(148,163,184,0.4)', width: 0.7, lines: [] },
      plunge: { color: '#fb923c', width: 1.4, lines: [] },
      cut: { color: '#38bdf8', width: 1.4, lines: [] },
      tab: { color: '#4ade80', width: 1.4, lines: [] }
    };
    (cam.toolpaths || []).forEach((tp) => {
      if (!tp || Number(tp.sheet_index ?? 0) !== resolvedIndex) return;
      const tpSide = tp.side || 'top';
      if (side !== 'both' && tpSide !== side) return;
      (tp.segments || []).forEach((seg) => {
        if (!seg || !seg.from || !seg.to) return;
        const kind = seg.move_kind === 'ramp' ? 'plunge' : (buckets[seg.move_kind] ? seg.move_kind : 'cut');
        const a = alignPoint(seg.from, tpSide);
        const b = alignPoint(seg.to, tpSide);
        buckets[kind].lines.push(toCanvasX(a[0]), toCanvasY(a[1]), toCanvasX(b[0]), toCanvasY(b[1]));
      });
    });

    ['rapid', 'plunge', 'cut', 'tab'].forEach((kind) => {
      const bucket = buckets[kind];
      if (!bucket.lines.length) return;
      ctx.beginPath();
      for (let i = 0; i < bucket.lines.length; i += 4) {
        ctx.moveTo(bucket.lines[i], bucket.lines[i + 1]);
        ctx.lineTo(bucket.lines[i + 2], bucket.lines[i + 3]);
      }
      ctx.strokeStyle = bucket.color;
      ctx.lineWidth = bucket.width;
      ctx.stroke();
    });
  }

  function replaceOptions(select, items) {
    select.replaceChildren();
    items.forEach(([value, label]) => {
      const opt = document.createElement('option');
      opt.value = value;
      opt.textContent = label;
      select.appendChild(opt);
    });
  }

  function populateSimControls() {
    const cam = state.camResult || {};
    const sheets = cam.sheets || (cam.effective_sheet ? [cam.effective_sheet] : []);
    replaceOptions(el('sim-sheet-select'), sheets.map((s, i) => [String(s.sheet_index ?? i), `Lembar ${i + 1}`]));
    el('sim-filter-bar').hidden = sheets.length === 0;
    el('sim-state-box').hidden = sheets.length > 0;
    el('sim-state-box').textContent = sheets.length ? '' : 'Belum ada hasil simulasi untuk lembaran ini.';
    selectSimSheet();
  }

  function selectSimSheet() {
    const cam = state.camResult || {};
    const sheets = cam.sheets || (cam.effective_sheet ? [cam.effective_sheet] : []);
    const index = Number(el('sim-sheet-select').value);
    const sheet = sheets.find((s, i) => Number(s.sheet_index ?? i) === index) || sheets[0];
    const pieces = sheet?.pieces || [];
    const parts = pieces.map((p,i) => {
      const id = p.part_id || p.id || String(i);
      const name = p.name || state.parts.find((part) => part.id === id)?.name || id;
      return [id, `${i+1}. ${name}`];
    });
    replaceOptions(el('sim-focus-part-select'), [['sheet', 'Seluruh lembar'], ...parts]);
    const paths = (cam.toolpaths || []).filter((tp) => Number(tp.sheet_index ?? 0) === index);
    const top = paths.some((tp) => tp.side !== 'bottom');
    const bottom = paths.some((tp) => tp.side === 'bottom');
    const sides = [];
    if (top && bottom) sides.push(['both', 'Kedua sisi']);
    if (top || !bottom) sides.push(['top', 'Sisi atas']);
    if (bottom) sides.push(['bottom', 'Sisi bawah']);
    replaceOptions(el('sim-side-select'), sides);
    el('sim-final-btn').disabled = !paths.some((p) => p.segments?.length);
  }

  function simPasses(sheetIndex, side) {
    const cam = state.camResult;
    const all = (cam.toolpaths || []).filter((tp) => Number(tp.sheet_index ?? 0) === sheetIndex);
    const visible = all.filter((tp) => side === 'both' || (tp.side || 'top') === side);
    replaceOptions(el('sim-op-select'), [['', 'Lompat ke operasi…'], ...visible.map((tp,i) => [
      String(tp.id ?? `pass_${i}`), (tp.side === 'bottom' ? 'Bawah · ' : 'Atas · ') + (tp.label || tp.operation || `Operasi ${i+1}`)
    ])]);
    const outlines = all.filter((p) => p.operation?.startsWith('profile_outside'));
    const scope = [];
    if (hasSafetyError(cam)) scope.push('Simulasi belum lengkap. Ekspor ditahan.');
    if (!visible.length) scope.push('Tidak ada jalur pada sisi ini.');
    else if (outlines.length) {
      const face = outlines[0].side === 'bottom' ? 'bawah' : 'atas';
      scope.push(`${outlines.length} bentuk luar di sisi ${face}.`);
      if (side !== 'both' && side !== (outlines[0].side || 'top')) scope.push('Klik Hasil akhir untuk melihat kedua sisi.');
    } else scope.push('Tidak ada jalur keliling luar pada lembar ini.');
    el('sim-scope').classList.toggle('incomplete', hasSafetyError(cam));
    el('sim-scope').textContent = scope.join(' ');
    return visible;
  }

  function simPlayingLabel(playing) {
    state.simPlaying = playing;
    el('sim-play-btn').textContent = playing ? 'Jeda' : 'Putar';
  }

  function updateSimHud(hud) {
    if (!hud) return;
    const pos = Array.isArray(hud.pos) ? hud.pos
      : (hud.pos && typeof hud.pos === 'object' ? [hud.pos.x, hud.pos.y, hud.pos.z] : []);
    const x = firstValue(hud.x, pos[0], 0);
    const y = firstValue(hud.y, pos[1], 0);
    const z = firstValue(hud.z, pos[2], 0);
    const seg = hud.activeSegment || {};
    const measuring = hud.camera?.preset === 'measure' && hud.rendererMode === 'webgl' && hud.ready;
    el('sim-inspection').hidden = !measuring;
    el('cam-measure-btn').disabled = hud.rendererMode === 'canvas2d' || !hud.ready;
    const factor = hud.rendererMode === 'webgl' && !measuring ? (hud.depthScaleView || 1) : 1;
    const thickness = Number(hud.thicknessMm || 0).toLocaleString('id-ID', {maximumFractionDigits: 3});
    el('sim-stock-label').textContent = hud.ready ?
      `Tebal ${thickness} mm` + (factor > 1 ? ` · Tampilan ×${factor}` : '') : '';
    el('sim-stock-label').classList.toggle('enlarged', factor > 1);
    el('sim-depth-view').disabled = hud.rendererMode === 'canvas2d' || measuring;
    const op = seg.operation || '';
    const stage = op.startsWith('profile_outside') ? 'Keliling luar' :
      ({profile_inside:'Lubang', pocket:'Kantong', registration_pin:'Pasak', drill:'Bor'})[op] || seg.label || op;
    el('sim-stage').textContent = hud.ready && hud.totalSegments ?
      (seg.side === 'bottom' ? 'Sisi bawah' : 'Sisi atas') + (stage ? ' · ' + stage : '') : '';
    let tool = firstValue(hud.tool, hud.activeTool);
    if (tool === undefined && seg.tool) {
      const found = state.tools.find((t) => t.id === seg.tool.id);
      tool = found ? `T${found.number} ${found.name}` : `Ø${numeric(seg.tool.diameter_mm, 0).toFixed(1)} mm`;
    }
    if (tool === undefined) tool = '-';
    let toolName = tool && typeof tool === 'object' ? (tool.name || tool.label || '-') : String(tool);
    if (tool && typeof tool === 'object' && tool.number) toolName = `T${tool.number} ${toolName}`;
    const segIndex = firstValue(hud.currentSegIndex, hud.segmentIndex, hud.activeIndex, NaN);
    const totalSeg = numeric(firstValue(hud.totalSegments, state.camResult && state.camResult.summary && state.camResult.summary.total_segments, 0), 0);
    if (Number.isFinite(segIndex) && totalSeg > 0) toolName += ` · S${Math.round(segIndex) + 1}/${totalSeg}`;
    const hudCollisions = (Array.isArray(hud.collisions) ? hud.collisions : []).map(normalizeCollision).filter(Boolean);
    if (hudCollisions.length || state.simCollisions.length) {
      syncCollisionButton(state.simCollisions.concat(hudCollisions));
    }
    const pct = firstValue(hud.percent, hud.progress, hud.pct);
    if (typeof hud.playing === 'boolean') simPlayingLabel(hud.playing);
    const progress = pct !== undefined ? Math.max(0, Math.min(100, numeric(pct, 0))) / 100 : 0;
    const estimate = firstValue(
      hud.summary && hud.summary.estimated_minutes,
      state.camResult && state.camResult.summary && state.camResult.summary.estimated_minutes,
      0
    );
    const time = firstValue(hud.time, hud.timeSec, hud.elapsed, hud.elapsedSec, progress * numeric(estimate, 0) * 60);
    el('hud-x').textContent = numeric(x, 0).toFixed(1);
    el('hud-y').textContent = numeric(y, 0).toFixed(1);
    el('hud-z').textContent = numeric(z, 0).toFixed(1);
    el('hud-tool').textContent = String(toolName);
    el('hud-time').textContent = `${numeric(time, 0).toFixed(1)} s`;
    if (pct !== undefined) {
      const p = Math.round(progress * 100);
      el('sim-scrubber').value = String(p);
      el('sim-pct-label').textContent = `${p}%`;
      el('hud-progress').textContent = `${p}%`;
    }
    const scrap = hud.scrap || {};
    const canScrap = !!scrap.separable;
    const scrapPct = Math.round(numeric(scrap.progressPct, 0));
    el('sim-scrap-slider').disabled = !canScrap;
    el('sim-scrap-slider').value = String(scrapPct);
    el('sim-scrap-pct').textContent = `${scrapPct}%`;
    el('sim-scrap-hide-btn').disabled = !canScrap;
    el('sim-scrap-hide-btn').textContent = scrap.hidden ? 'Tampilkan sisa' : 'Sembunyikan sisa';
    el('sim-scrap-hide-btn').setAttribute('aria-pressed', scrap.hidden ? 'true' : 'false');
    el('sim-scrap-hide-btn').classList.toggle('active-toggle', !!scrap.hidden);
    el('sim-scrap-drag-btn').disabled = !canScrap;
    el('sim-scrap-drag-btn').setAttribute('aria-pressed', scrap.dragMode ? 'true' : 'false');
    el('sim-scrap-drag-btn').classList.toggle('active-toggle', !!scrap.dragMode);
    el('sim-scrap-reset-btn').hidden = !canScrap || (!scrap.moved && !scrap.hidden);
    el('sim-scrap-hint').textContent = scrap.reason || '';
    el('sim-canvas').classList.toggle('scrap-drag-active', canScrap && !!scrap.dragMode && !scrap.hidden);
    const activeCamPreset = hud.camera && hud.camera.preset;
    if (activeCamPreset) {
      CAMERA_BUTTONS.forEach(([id, preset]) => {
        const camBtn = el(id);
        if (!camBtn) return;
        const active = preset === activeCamPreset;
        camBtn.classList.toggle('active-toggle', active);
        camBtn.setAttribute('aria-pressed', active ? 'true' : 'false');
      });
    }
  }

  function setSimHudHidden(hidden) {
    const shell = el('sim-stage-shell');
    const toggleBtn = el('sim-hud-toggle-btn');
    state.simHudHidden = !!hidden && state.simFullscreen;
    if (shell) shell.classList.toggle('sim-hud-hidden', state.simHudHidden);
    if (toggleBtn) {
      toggleBtn.textContent = state.simHudHidden ? 'Tampilkan kendali' : 'Sembunyikan kendali';
      toggleBtn.setAttribute('aria-pressed', state.simHudHidden ? 'true' : 'false');
      toggleBtn.classList.toggle('active-toggle', state.simHudHidden);
    }
  }

  function enterSimFullscreen() {
    const shell = el('sim-stage-shell');
    const canvas = el('sim-canvas');
    if (!shell) return;
    state.simFullscreen = true;
    state.simNativeFullscreen = false;
    shell.classList.add('sim-fullscreen');
    document.body.classList.add('has-sim-fullscreen');
    if (canvas) canvas.dataset.fullscreen = '1';
    const hudBtn = el('sim-hud-toggle-btn');
    if (hudBtn) hudBtn.hidden = false;
    setSimHudHidden(false);
    const btn = el('sim-fullscreen-btn');
    if (btn) {
      btn.textContent = 'Keluar layar penuh';
      btn.setAttribute('aria-pressed', 'true');
      btn.classList.add('active-toggle');
    }
    if (typeof shell.requestFullscreen === 'function' && !document.fullscreenElement) {
      Promise.resolve(shell.requestFullscreen())
        .then(() => {
          if (state.simFullscreen && document.fullscreenElement === shell) {
            state.simNativeFullscreen = true;
          }
        })
        .catch(() => {});
    }
    requestAnimationFrame(() => { if (state.simPlayer && state.simPlayer.resize) state.simPlayer.resize(); });
  }

  function exitSimFullscreen(restoreFocus) {
    const shell = el('sim-stage-shell');
    const canvas = el('sim-canvas');
    if (!shell) return;
    const wasActive = state.simFullscreen || shell.classList.contains('sim-fullscreen');
    state.simFullscreen = false;
    state.simNativeFullscreen = false;
    setSimHudHidden(false);
    const hudBtn = el('sim-hud-toggle-btn');
    if (hudBtn) hudBtn.hidden = true;
    shell.classList.remove('sim-fullscreen');
    document.body.classList.remove('has-sim-fullscreen');
    if (canvas && canvas.dataset) delete canvas.dataset.fullscreen;
    const btn = el('sim-fullscreen-btn');
    if (btn) {
      btn.textContent = 'Layar penuh';
      btn.setAttribute('aria-pressed', 'false');
      btn.classList.remove('active-toggle');
    }
    if (document.fullscreenElement === shell && typeof document.exitFullscreen === 'function') {
      Promise.resolve(document.exitFullscreen()).catch(() => {});
    }
    if (wasActive && state.simPlayer && state.simPlayer.resize) {
      requestAnimationFrame(() => { if (state.simPlayer && state.simPlayer.resize) state.simPlayer.resize(); });
    }
    if (restoreFocus && wasActive && btn) btn.focus();
  }

  function invalidateSimFullscreen() {
    if (state.simFullscreen) exitSimFullscreen(false);
  }

  function loadSim() {
    if (!state.simPlayer || !state.camResult) return;
    state.simCollisions = [];
    resetProbe();
    const side = el('sim-side-select').value;
    const focusSelection = el('sim-focus-part-select').value;
    const sheetIndex = parseNum('sim-sheet-select', 0, 0, 999);
    const toolpaths = simPasses(sheetIndex, side);
    const sheetReports = (state.camResult.sim_reports || []).filter((report) =>
      (report.sheet_index === undefined || Number(report.sheet_index) === sheetIndex) &&
      (side === 'both' || !report.side || report.side === side));
    const simResult = Object.assign({}, state.camResult, {
      sheets: state.camResult.sheets || (state.camResult.effective_sheet ? [state.camResult.effective_sheet] : []),
      toolpaths, sim_reports: sheetReports
    });
    syncCollisionButton(collectCollisions(simResult, sheetIndex));
    const opts = {
      flipAxis: el('ds-flip-axis').value,
      focusPieceIndex: el('sim-focus-part-select').selectedIndex - 1,
      tools: state.tools,
      material: el('material-select').value,
      sheetIndex,
      side,
      focusPartId: focusSelection && focusSelection !== 'sheet' ? focusSelection : null,
      combinedDoubleSided: side === 'both',
      overcut_mm: numeric(firstValue(state.camResult.overcut_mm, state.camResult.ops_25d && state.camResult.ops_25d.overcut_mm, parseNum('ops-overcut', 0.3, 0, 1)), 0)
    };
    try {
      state.simPlayer.load(simResult, opts);
    } catch (err) {
      el('sim-state-box').hidden = false;
      el('sim-state-box').textContent = `Simulasi tidak dapat dimuat: ${err.message}`;
      syncCollisionButton([]);
      return;
    }
    el('sim-scrubber').value = '0';
    el('sim-pct-label').textContent = '0%';
    el('hud-progress').textContent = '0%';
    simPlayingLabel(false);
  }

  function syncCamMode() {
    const sim = state.camViewMode === 'sim';
    el('mode-path-btn').classList.toggle('active-chip', !sim);
    el('mode-sim-btn').classList.toggle('active-chip', sim);
    el('cam-view-wrap').hidden = sim;
    el('sim-viewport-wrap').hidden = !sim;
  }

  function syncSimMode() {
    const player = state.simPlayer;
    const hudBefore = player && typeof player.getState === 'function' ? player.getState() : null;
    if (state.camResult && (!hudBefore || !hudBefore.ready)) loadSim();
    const hud = player && typeof player.getState === 'function' ? player.getState() : hudBefore;

    const canvas = el('sim-canvas');
    const rect = canvas.getBoundingClientRect();
    const w = Math.max(1, Math.round(rect.width || canvas.clientWidth || canvas.width));
    const h = Math.max(1, Math.round(rect.height || canvas.clientHeight || canvas.height));
    if (canvas.width !== w || canvas.height !== h) {
      canvas.width = w;
      canvas.height = h;
    }

    let engine = firstValue(hud && hud.engine, hud && hud.rendererMode, hud && hud.mode);
    if (!engine && hud && hud.ready) {
      try {
        engine = canvas.getContext('webgl') || canvas.getContext('experimental-webgl') ? 'WebGL 3D Solid' : 'Canvas 2D';
      } catch (err) { engine = 'Canvas 2D'; }
    }
    el('hud-engine').textContent = engine === 'webgl' ? 'WebGL 3D' : engine ? 'Canvas 2D' : 'Simulasi belum dimuat';
    if (hud && numeric(hud.speed, 0) > 0) {
      const speed = numeric(hud.speed, 1);
      const options = Array.prototype.slice.call(el('sim-speed').options);
      const nearest = options.reduce((best, opt) => (
        Math.abs(Number(opt.value) - speed) < Math.abs(Number(best.value) - speed) ? opt : best
      ), options[0]);
      if (nearest) el('sim-speed').value = nearest.value;
    }
    if (player) {
      try { player.setCameraPreset(firstValue(hud && hud.camera && hud.camera.preset, 'iso')); } catch (err) { /* ignore */ }
    }
    updateSimHud(hud);
  }

  function renderCamResult(res) {
    state.camResult = res;
    if (res.effective_sheet && Array.isArray(res.sheets)) {
      drawSheets(res);
      const { gap_mm, border_margin_mm } = res.effective_sheet;
      el('nest-summary').hidden = false;
      el('nest-summary').textContent = 'Tata letak CAM aktif. Celah ' + gap_mm + ' mm, margin ' + border_margin_mm + ' mm.';
    }
    state.camRevision = state.revision;
    state.camJobId = res.__job_id || null;
    state.camModelKey = state.modelKey;
    state.camSource = 'panel';
    state.hadCamBefore = true;
    state.dirtyAfterChange = false;
    const blocked = hasSafetyError(res);
    el('preview-su-btn').disabled = blocked;
    el('save-gcode-btn').disabled = blocked;
    el('export-dxf-btn').disabled = !eligibleDxf();
    if (blocked) {
      const count = res.safety_checks.filter(isSafetyError).length;
      setNotice('Ekspor ditahan. Ada ' + count + ' masalah yang perlu diperiksa.', true);
    }

    const sum = res.summary || {};
    let summaryText = `${sum.total_sheets || 0} lembaran · ${sum.total_operations || 0} operasi · Estimasi ${sum.estimated_minutes || 0} menit · Terdalam ${sum.min_z_mm || 0} mm`;
    if (res.registration_pins && res.registration_pins.length) {
      summaryText += ` · ${res.registration_pins.length} pasak dua sisi`;
    }
    el('cam-summary').textContent = summaryText;

    const list = el('safety-list');
    list.replaceChildren();
    list.dataset.seen = '';
    if (!res.safety_checks || !res.safety_checks.length) {
      const li = document.createElement('li');
      li.className = 'ok';
      li.textContent = 'Semua pemeriksaan keamanan jalur potong lolos tanpa peringatan.';
      list.appendChild(li);
    } else {
      res.safety_checks.forEach((c) => {
        const key = `${c.level}|${c.code || ''}|${c.message || ''}`;
        if (list.dataset.seen && list.dataset.seen.split('\n').includes(key)) return;
        list.dataset.seen = `${list.dataset.seen || ''}${list.dataset.seen ? '\n' : ''}${key}`;
        const li = document.createElement('li');
        li.className = c.level === 'error' ? 'error' : 'warning';
        if (window.SketBeginner && typeof window.SketBeginner.translateSafetyCheck === 'function') {
          const info = window.SketBeginner.translateSafetyCheck(c);
          const body = document.createElement('div');
          body.className = 'safety-item-body';
          const title = document.createElement('strong');
          title.textContent = info.title;
          const desc = document.createElement('span');
          desc.textContent = info.actionHint ? `${info.explanation} Saran: ${info.actionHint}` : info.explanation;
          const details = document.createElement('details');
          details.className = 'review-tech';
          const summary = document.createElement('summary');
          summary.textContent = 'Detail teknis untuk operator PT';
          const rawP = document.createElement('p');
          rawP.textContent = info.rawMessage;
          details.append(summary, rawP);
          body.append(title, desc, details);
          li.appendChild(body);
        } else {
          li.textContent = c.message;
        }
        list.appendChild(li);
      });
    }
    list.dataset.seen = '';

    const firstCode = res.gcode_sample || res.gcode_files?.[0]?.content || '';
    el('gcode-sample').textContent = firstCode.split('\n').slice(0, 45).join('\n') || 'Belum ada keluaran.';
    populateSimControls();
    loadSim();
    drawCamPreview();
    renderBeginner();
    updatePrimaryAction();
  }

  function clearDerivedResults() {
    state.nestResult = null;
    state.camResult = null;
    state.previewVisible = false;
    state.nestModelKey = '';
    state.camModelKey = '';
    state.nestSource = '';
    state.camSource = '';
    drawSheets(null);
    el('nest-summary').hidden = true;
    el('nest-summary').textContent = '';
    el('cam-summary').textContent = 'Belum ada jalur potong yang dihitung.';
    el('safety-list').replaceChildren();
    el('gcode-sample').textContent = 'Belum ada keluaran.';
    el('preview-su-btn').textContent = 'Pratinjau di SketchUp';
    syncCollisionButton([]);
    el('sim-filter-bar').hidden = true;
    el('sim-state-box').hidden = false;
    el('sim-state-box').textContent = 'Pindai papan, lalu hitung jalur potong untuk memulai simulasi 3D.';
    el('sim-final-btn').disabled = true;
    el('sim-scope').classList.remove('incomplete');
    el('sim-scope').textContent = '';
    state.camViewMode = 'paths';
    syncCamMode();
    if (state.simPlayer) {
      try { state.simPlayer.clear(); } catch (err) { /* ignore cleanup errors */ }
    }
    simPlayingLabel(false);
    drawCamPreview();
  }

  function explainScanDiagnostic(item) {
    const msg = String((item && item.message) || '');
    const code = String((item && item.code) || '');
    if (/lebih dari satu kontur luar/i.test(msg)) {
      return 'Bentuk permukaannya terpecah menjadi lebih dari satu bagian (sering terjadi pada baut, ring, sekrup, engsel, atau dua bagian yang digabung dalam satu grup).';
    }
    if (/terputus atau bercabang/i.test(msg)) {
      return 'Garis tepi bentuknya tidak tertutup rapi atau bercabang (sering terjadi pada aksesoris 3D/baut atau bentuk bukan papan utuh).';
    }
    if (/bertumpuk/i.test(msg)) {
      return 'Ada garis atau bidang yang saling bertumpuk di dalam grup ini sehingga bentuk potong tidak jelas.';
    }
    if (code === 'no_board_geometry') {
      return 'Tidak memiliki bidang datar papan kayu (biasanya hanya garis bantu, teks, atau grup kosong).';
    }
    if (/singular|miring/i.test(msg)) {
      return 'Skala atau kemiringan grup tidak normal (terlalu tipis atau terjepit di dalam grup bertingkat).';
    }
    if (/melampaui batas/i.test(msg)) {
      return 'Bentuknya terlalu rumit/terlalu banyak bidang untuk dipindai sebagai papan (biasanya objek 3D aksesoris/baut detail).';
    }
    return msg || code || 'Tidak dapat dibaca sebagai papan.';
  }

  function formatSizeMm(size) {
    if (!Array.isArray(size) || size.length < 3) return '';
    return '±' + size.slice(0, 3).map((v) => Number(v).toLocaleString('id-ID', { maximumFractionDigits: 1 })).join(' × ') + ' mm';
  }

  function groupScanDiagnostics(items) {
    const map = new Map();
    items.forEach((item) => {
      const entity = String((item && item.entity) || 'Komponen tanpa nama');
      const code = String((item && item.code) || '');
      const message = String((item && item.message) || '');
      const size = Array.isArray(item && item.size_mm) ? item.size_mm : null;
      const sizeKey = formatSizeMm(size);
      const key = `${entity}|${code}|${message}|${sizeKey}`;
      if (!map.has(key)) {
        map.set(key, {
          entity,
          count: 0,
          reason: explainScanDiagnostic(item),
          size
        });
      }
      const entry = map.get(key);
      entry.count += 1;
    });
    return Array.from(map.values());
  }

  function clearScanWarning() {
    state.pendingScan = null;
    el('scan-warning').hidden = true;
    el('scan-warning-list').replaceChildren();
    el('scan-use-valid-btn').hidden = true;
    el('scan-skipped-banner').hidden = true;
    el('scan-skipped-text').textContent = '';
  }

  function showScanWarning(res, issues) {
    const groups = groupScanDiagnostics(issues);
    const validParts = Array.isArray(res && res.parts) ? res.parts : [];
    state.pendingScan = { res, issues, groups, modelKey: state.modelKey };

    el('scan-warning-title').textContent = validParts.length
      ? `${issues.length} objek tidak bisa dibaca sebagai papan (${validParts.length} papan lain berhasil terbaca)`
      : `${issues.length} objek tidak bisa dibaca sebagai papan`;

    const list = el('scan-warning-list');
    list.replaceChildren();
    groups.forEach((group) => {
      const li = document.createElement('li');
      const strong = document.createElement('strong');
      const sizeText = formatSizeMm(group.size);
      strong.textContent = group.entity + (group.count > 1 ? ` (${group.count} buah)` : '') + (sizeText ? ` · ${sizeText}` : '');
      li.appendChild(strong);
      li.appendChild(document.createTextNode(': ' + group.reason));
      list.appendChild(li);
    });

    el('scan-warning-hint').textContent = validParts.length > 0
      ? 'Jika objek di atas bukan papan kayu (misalnya baut, sekrup, ring, pin, atau aksesoris), sembunyikan/hapus di SketchUp lalu pindai ulang, atau klik tombol di bawah untuk langsung memakai papan lainnya.'
      : 'Pilih hanya komponen papan kayu utuh di SketchUp, atau sembunyikan baut/aksesoris terlebih dahulu lalu pindai ulang.';

    const useBtn = el('scan-use-valid-btn');
    useBtn.hidden = validParts.length === 0;
    useBtn.textContent = `Pakai ${validParts.length} papan lainnya (lewati ${issues.length} objek ini)`;
    const warn = el('scan-warning');
    warn.setAttribute('role', 'alert');
    warn.hidden = false;

    const names = [...new Set(groups.map((g) => g.entity))].slice(0, 3).join(', ');
    setNotice(`${issues.length} objek bukan papan/gagal dipindai (${names}). Lihat detail di Daftar Papan.`, false);
  }

  function acceptPendingScan() {
    if (state.busy || !state.pendingScan) return;
    if (state.pendingScan.modelKey !== state.modelKey) {
      clearScanWarning();
      setNotice('Model berubah. Pindai ulang terlebih dahulu.', true);
      return;
    }
    const { res, issues, groups } = state.pendingScan;
    state.pendingScan = null;
    el('scan-warning').hidden = true;
    state.parts = res.parts || [];
    clearDerivedResults();
    if (res.model_title) {
      el('model-label').textContent = res.model_title;
      el('model-label').hidden = false;
    }
    const summary = groups.map((g) => (g.count > 1 ? `${g.entity} (${g.count} buah)` : g.entity)).join(', ');
    el('scan-skipped-text').textContent = `Objek dilewati saat pemindaian: ${summary}. Pastikan objek tersebut memang bukan papan potong.`;
    el('scan-skipped-banner').hidden = false;
    renderParts();
    setNotice(`${state.parts.length} papan siap ditata (${issues.length} objek bukan papan dilewati).`, false);
  }

  async function scanParts(scope) {
    clearScanWarning();
    if (state.fullSelection || state.originalSelection) restoreParts();
    state.originalSelection = null;
    state.hadCamBefore = false;
    state.dirtyAfterChange = false;
    setGeometry({});
    state.partTabs = {};
    updateTabSummary();
    state.preflightBlocked = false;
    state.reviewUndo = null;
    el('review-history').hidden = true;
    window.SketCamReview.clear();
    if (state.camResult || state.nestResult) invalidateResults();
    const res = await callHost('scan_parts', { scope });
    const issues = (res.diagnostics || []).filter((item) => item && item.code !== 'hidden_entity_skipped');
    if (issues.length) {
      state.parts = [];
      clearDerivedResults();
      if (res.model_title) {
        el('model-label').textContent = res.model_title;
        el('model-label').hidden = false;
      }
      renderParts();
      showScanWarning(res, issues);
      return;
    }
    state.parts = res.parts || [];
    clearDerivedResults();
    if (res.model_title) {
      el('model-label').textContent = res.model_title;
      el('model-label').hidden = false;
    }
    renderParts();
    setNotice(state.parts.length ? `${state.parts.length} papan siap ditata.` : 'Tidak ditemukan grup atau komponen papan.', state.parts.length === 0);
  }

  function restoreParts() {
    const root = state.originalSelection || state.fullSelection;
    if (!root) return;
    state.parts = root;
    state.fullSelection = null;
    state.originalSelection = null;
    el('partial-history').hidden = true;
    invalidateResults('Semua papan kembali. Hitung ulang sebelum ekspor.');
    renderParts();
  }

  // Check before nesting as well as CAM. Otherwise a separate DXF request
  // could still represent both walls of an edge passage as face pockets.
  function reviewEdgeSlots(nesting) {
    const edges = state.parts.filter(window.SketCamReview.edgeSection);
    if (!edges.length) return false;
    const revision = state.revision;
    const remaining = state.parts.filter((p) => !edges.includes(p));
    state.preflightBlocked = true;
    setNotice('Periksa lubang dari tepi sebelum melanjutkan.', true);
    captureReviewTrigger();
    window.SketCamReview.reviewEdges(state.parts, edges, nesting, () => {
      if (state.busy || revision !== state.revision || !remaining.length) return;
      invalidateResults();
      if (!state.originalSelection) state.originalSelection = state.parts;
      state.fullSelection = state.parts;
      state.parts = remaining;
      const omitted = edges.reduce((n, p) => n + Number(p.qty ?? 1), 0);
      const names = [...new Set(edges.map((p) => p.name))].join(', ');
      el('partial-summary').textContent = 'CAM dan DXF sebagian · ' + omitted +
        ' papan belum dikerjakan (' + names + ').';
      el('partial-history').hidden = false;
      renderParts();
      runGuarded(nesting ? runNest : runGenerateCam, 'Menghitung papan lainnya…');
    });
    return true;
  }

  async function runNest() {
    if (!validQuantities()) throw new Error('Periksa jumlah setiap papan. Maksimal 500 papan per pekerjaan. Gunakan bilangan bulat 1–500.');
    const sheet = sheetConfig();
    const cornerRelief = cornerReliefConfig();
    window.SketCamReview.clear();
    state.preflightBlocked = false;
    state.camRevision = null;
    state.nestRevision = null;
    if (reviewEdgeSlots(true)) return;
    const revision = state.revision;
    const res = await runBackend('nest_and_dxf', {
      parts: jobParts(),
      sheet,
      corner_relief: cornerRelief,
      revision,
      model_key: state.modelKey
    });
    if (revision !== state.revision) return;
    state.nestResult = res;
    state.nestRevision = revision;
    state.nestJobId = res.__job_id || null;
    state.nestModelKey = state.modelKey;
    state.nestSource = 'panel';
    el('export-dxf-btn').disabled = !eligibleDxf();
    el('nest-summary').hidden = false;
    el('nest-summary').textContent = `${res.sheets.length} lembar · Efisiensi ${res.efficiency_pct}% · Sisa ${res.waste_pct}% · Coakan sudut ditambahkan: ${res.relief_points_added}`;
    drawSheets(res);
    updatePrimaryAction();
    setNotice(`Penataan selesai (${res.sheets.length} lembar, efisiensi ${res.efficiency_pct}%).`, false);
  }

  function setGeometry(geometry) {
    state.geometry = geometry;
    const edits = [];
    if (geometry.slots) edits.push(geometry.slots.length + ' slot persegi panjang');
    if (geometry.depths) edits.push('coakan ' + geometry.depths.top + ' mm atas dan ' +
      geometry.depths.bottom + ' mm bawah pada ' + geometry.depths.ids.length + ' papan');
    el('geometry-applied').textContent = 'CAM dan DXF berbeda dari model · ' + edits.join(' · ');
    el('geometry-history').hidden = !edits.length;
  }

  function jobParts() {
    const { slots = [], depths } = state.geometry;
    if (!slots.length && !depths) return state.parts;
    return state.parts.map((p) => {
      const part = { ...p };
      const edits = slots.filter((s) => s.id === p.id);
      if (edits.length) {
        part.through_holes = p.through_holes.slice();
        edits.forEach((s) => { part.through_holes[s.index] = s.hole.rect; });
      }
      if (depths?.ids.includes(p.id)) {
        part.pockets = p.pockets.map((pk) => ({ ...pk, depth_mm: depths[pk.side] }));
      }
      return part;
    });
  }

  function updateTabSummary() {
    const rows = state.parts.filter((p) => Object.prototype.hasOwnProperty.call(state.partTabs, p.id));
    el('part-tabs-summary').hidden = rows.length === 0;
    el('part-tabs-info').textContent = 'Tab khusus per papan · ' +
      rows.map((p) => p.name + ' (' + state.partTabs[p.id] + ')').join(', ');
  }

  function reviewNavigate(view, boards = [], holes = null) {
    el('cam-review').hidden = true;
    switchView(view);
    const rows = Array.from(el('part-rows').rows);
    rows.forEach((tr, idx) => {
      tr.classList.remove('review-affected');
      tr.querySelector('.review-feature')?.remove();
      const p = state.parts[idx];
      if (!boards.includes(p)) return;
      tr.classList.add('review-affected');
      const info = document.createElement('div');
      info.className = 'review-feature';
      info.textContent = holes ? 'Periksa lubang ' + holes[p.id].join(', ') :
        (p.pockets || []).map((pk) => (pk.side === 'bottom' ? 'Bawah ' : 'Atas ') +
          Number(pk.depth_mm).toLocaleString('id-ID') + ' mm').join(' · ');
      tr.cells[0].append(info);
    });
    const target = (state.uiMode === 'beginner' ? el('beg-step-1') : el('part-rows').querySelector('.review-affected')) || el('view-' + view);
    target.scrollIntoView({ block: 'center' });
  }

  function showReview(result) {
    const revision = state.revision;
    captureReviewTrigger();
    window.SketCamReview.render(result, state, reviewNavigate, (changes) => {
      if (revision !== state.revision || state.busy || (!eligibleCam() && !state.preflightBlocked)) return;
      const prior = {
        pin: el('ds-pin-dia').value, flip: el('ds-enabled').checked,
        skipSurface: !el('s3d-enabled').checked, tabs: { ...state.partTabs }, geometry: state.geometry
      };
      const notes = [];
      if (changes.flip) notes.push('dua sisi aktif');
      if (changes.pin) notes.push('pasak Ø' + changes.pin + ' mm');
      if (changes.tabs) notes.push('tab khusus pada ' + Object.keys(changes.tabs).length + ' papan');
      if (changes.skipSurface) notes.push('ukiran 3D dilewati');
      const next = { ...prior, ...changes, tabs: { ...prior.tabs, ...changes.tabs } };
      next.geometry = { ...prior.geometry };
      if (changes.slots) { next.geometry.slots = changes.slots; notes.push('bentuk slot'); }
      if (changes.depths) { next.geometry.depths = changes.depths; notes.push('kedalaman coakan'); }
      applyReview(next, prior, notes.join(' · '));
    });
  }

  function applyReview(next, prior, notes) {
    if (state.busy) return;
    invalidateResults();
    el('ds-enabled').checked = next.flip;
    el('ds-pin-dia').value = next.pin;
    el('s3d-enabled').checked = !next.skipSurface;
    setGeometry(next.geometry);
    state.partTabs = next.tabs;
    updateTabSummary();
    if (prior) {
      state.reviewUndo = prior;
      el('review-applied').textContent = 'Diterapkan untuk sesi ini · ' + notes;
      el('review-history').hidden = false;
    }
    runGuarded(runGenerateCam, 'Memeriksa ulang seluruh lintasan…');
  }

  async function runGenerateCam() {
    if (!state.parts.length) {
      window.SketCamReview.clear();
      state.preflightBlocked = false;
      setNotice('Pindai papan terlebih dahulu sebelum menghitung jalur potong.', true);
      return;
    }
    if (!validQuantities()) throw new Error('Periksa jumlah setiap papan. Maksimal 500 papan per pekerjaan. Gunakan bilangan bulat 1–500.');
    const sheet = sheetConfig();
    const cornerRelief = cornerReliefConfig();
    const ops25d = ops25dConfig();
    const adv = advancedConfigs();
    captureReviewTrigger();
    window.SketCamReview.clear();
    state.preflightBlocked = false;
    state.camRevision = null;
    state.nestRevision = null;
    if (reviewEdgeSlots(false)) return;
    const bottom = state.parts.some((p) => p.side === 'bottom' ||
      [...(p.pockets || []), ...(p.drills || [])].some((feature) => feature.side === 'bottom'));
    if (bottom && !adv.double_sided.enabled) {
      state.preflightBlocked = true;
      setNotice('Ada fitur di sisi bawah. Periksa mode dua sisi.', true);
      showReview({ safety_checks: [{ level: 'error', code: 'two_sided_required' }] });
      return;
    }
    const revision = state.revision;
    const res = await runBackend('generate_cam', {
      parts: jobParts(),
      sheet,
      corner_relief: cornerRelief,
      tools: state.tools,
      material: el('material-select').value,
      ops_25d: ops25d,
      v_carve: adv.v_carve,
      chamfer: adv.chamfer,
      double_sided: adv.double_sided,
      surface_3d: adv.surface_3d,
      machine: el('machine-select').value,
      revision,
      model_key: state.modelKey
    });
    if (revision !== state.revision) return;
    renderCamResult(res);
    switchView('output');
    if (hasSafetyError(res)) showReview(res);
    else {
      setNotice(`Jalur CNC siap (${res.summary.total_operations} operasi, estimasi ${res.summary.estimated_minutes} menit).`, false);
    }
  }

  async function saveTools() {
    if (!state.panelReady) throw new Error('Tunggu pustaka selesai dimuat sebelum menyimpan.');
    if (!state.tools.length) throw new Error('Pustaka harus memiliki minimal satu mata pisau.');
    const res = await callHost('save_tools', {
      tools: state.tools,
      material: el('material-select').value
    });
    invalidateResults();
    state.tools = res.tools || state.tools;
    state.material = res.material || state.material;
    el('material-select').value = state.material;
    state.unsavedCatalogIds = [];
    renderTools();
    renderBeginner();
    setNotice('Pustaka mata pisau disimpan ke model.', false);
  }

  function confirmPartialExport() {
    if (!state.fullSelection || window.confirm(el('partial-summary').textContent +
      '\nSimpan hanya papan yang disertakan?')) return true;
    setNotice('Ekspor dibatalkan. Tidak ada berkas yang disimpan.', false);
    return false;
  }

  async function exportDxf() {
    if (!eligibleDxf()) throw new Error('DXF lama tidak lagi cocok dengan setelan. Hitung ulang penataan atau CAM.');
    const useNest = !eligibleCam() && eligibleNest() && hasDxf(state.nestResult);
    if (!confirmPartialExport()) return;
    const res = await callHost('export_dxf', {
      result_source: useNest ? 'nest' : 'cam', source: 'panel',
      job_id: useNest ? state.nestJobId : state.camJobId
    });
    if (!res.cancelled) setNotice(`Berkas DXF tersimpan: ${res.path}`, false);
  }

  async function exportGcode() {
    if (!eligibleCam() || hasSafetyError(state.camResult)) {
      setNotice('Ekspor kode mesin ditahan karena pemeriksaan keamanan bermasalah.', true);
      return;
    }
    if (!confirmPartialExport()) return;
    const res = await callHost('export_gcode', { source: 'panel', job_id: state.camJobId });
    if (!res.cancelled && res.files) {
      setNotice(`${res.files.length} berkas kode mesin CNC berhasil disimpan.`, false);
    }
  }

  function resetProbe() {
    el('sim-probe').textContent = 'Arahkan kursor ke papan untuk melihat perkiraan sisa kayu.';
  }

  function readProbe(event) {
    if (el('sim-inspection').hidden) return;
    const rect = el('sim-canvas').getBoundingClientRect();
    const cell = state.simPlayer.inspectStock(event.clientX - rect.left, event.clientY - rect.top);
    if (!cell) return resetProbe();
    const mm = (v) => v.toLocaleString('id-ID',{maximumFractionDigits:3}) + ' mm';
    const side = el('sim-side-select').value;
    const values = ['Sisa ≈ ' + mm(cell.remaining)];
    if (side !== 'bottom') values.push('Atas ' + mm(cell.top));
    if (side !== 'top') values.push('Bawah ' + mm(cell.bottom));
    if (side !== 'both') values.push('Hanya sisi terpilih');
    el('sim-probe').textContent = values.join(' · ');
  }

  function bindSimEvents() {
    if (!window.SketSimPlayer || typeof window.SketSimPlayer.createPlayer !== 'function') return;
    try {
      state.simPlayer = window.SketSimPlayer.createPlayer({
        canvas: el('sim-canvas'),
        onHudUpdate: updateSimHud
      });
    } catch (err) {
      state.simPlayer = null;
      return;
    }
    const player = state.simPlayer;

    el('sim-play-btn').addEventListener('click', () => {
      try { player.togglePlay(); } catch (err) { /* HUD remains the source of truth */ }
      updateSimHud(player.getState());
    });
    el('sim-prev-btn').addEventListener('click', () => {
      try { player.stepPrev(); } catch (err) { /* ignore */ }
    });
    el('sim-next-btn').addEventListener('click', () => {
      try { player.stepNext(); } catch (err) { /* ignore */ }
    });
    el('sim-scrubber').addEventListener('input', (e) => {
      const pct = Number(e.target.value);
      el('sim-pct-label').textContent = `${pct}%`;
      el('hud-progress').textContent = `${pct}%`;
      try { player.seekPercent(pct); } catch (err) { /* ignore */ }
    });
    el('sim-speed').addEventListener('change', (e) => {
      try { player.setSpeed(Number(e.target.value)); } catch (err) { /* ignore */ }
    });
    el('sim-sheet-select').addEventListener('change', () => {
      selectSimSheet();
      loadSim();
      drawCamPreview();
    });
    ['sim-side-select', 'sim-focus-part-select'].forEach((id) => {
      el(id).addEventListener('change', () => {
        const percent = player.getState().percent;
        loadSim();
        drawCamPreview();
        if (percent > 0 && (percent === 100 || id === 'sim-focus-part-select')) player.seekPercent(percent);
      });
    });
    el('sim-depth-view').addEventListener('change', (e) => player.setDepthScaleView(e.target.value));
    el('sim-final-btn').addEventListener('click', () => {
      if (!state.camResult) return;
      if (state.camViewMode !== 'sim') {
        state.camViewMode = 'sim';
        syncCamMode();
        syncSimMode();
      }
      const sides = el('sim-side-select');
      if (sides.selectedIndex !== 0) {
        sides.selectedIndex = 0;
        loadSim();
      }
      if (!el('layer-stock').checked) el('layer-stock').click();
      if (el('layer-toolpath').checked) el('layer-toolpath').click();
      el('cam-iso-btn').click();
      player.seekPercent(100);
    });
    el('sim-op-select').addEventListener('change', (e) => {
      if (e.target.value) {
        try { player.jumpToOperation(e.target.value); } catch (err) { /* ignore */ }
      }
    });
    el('sim-collision-btn').addEventListener('click', () => {
      try { player.jumpToNextCollision(); } catch (err) { /* ignore */ }
    });

    el('sim-canvas').addEventListener('pointermove', readProbe);
    el('sim-canvas').addEventListener('pointerdown', readProbe);
    el('sim-canvas').addEventListener('pointerleave', resetProbe);
    el('sim-canvas').addEventListener('wheel', resetProbe);
    CAMERA_BUTTONS.forEach(([id, preset]) => {
      el(id).addEventListener('click', () => {
        if (preset === 'measure') {
          player.pause();
          resetProbe();
        }
        CAMERA_BUTTONS.forEach(([other]) => {
          const btn = el(other);
          const active = other === id;
          btn.classList.toggle('active-toggle', active);
          btn.setAttribute('aria-pressed', active ? 'true' : 'false');
        });
        try { player.setCameraPreset(preset); } catch (err) { /* ignore */ }
      });
    });
    LAYER_TOGGLES.forEach(([id, layer]) => {
      el(id).addEventListener('change', (e) => {
        try { player.setLayer(layer, e.target.checked); } catch (err) { /* ignore */ }
      });
    });

    el('sim-scrap-slider').addEventListener('input', (e) => {
      try { player.setScrapSeparation(Number(e.target.value)); } catch (err) { /* ignore */ }
    });
    el('sim-scrap-hide-btn').addEventListener('click', () => {
      try {
        const cur = player.getState().scrap || {};
        player.setScrapHidden(!cur.hidden);
      } catch (err) { /* ignore */ }
    });
    el('sim-scrap-drag-btn').addEventListener('click', () => {
      try {
        const cur = player.getState().scrap || {};
        player.setScrapDragMode(!cur.dragMode);
      } catch (err) { /* ignore */ }
    });
    el('sim-scrap-reset-btn').addEventListener('click', () => {
      try { player.resetScrap(); } catch (err) { /* ignore */ }
    });
    el('sim-hud-toggle-btn').addEventListener('click', () => {
      setSimHudHidden(!state.simHudHidden);
    });
    el('sim-fullscreen-btn').addEventListener('click', () => {
      if (state.simFullscreen) exitSimFullscreen(true);
      else enterSimFullscreen();
    });
    document.addEventListener('fullscreenchange', () => {
      const shell = el('sim-stage-shell');
      if (state.simFullscreen && state.simNativeFullscreen && document.fullscreenElement !== shell) {
        exitSimFullscreen(true);
      } else if (state.simPlayer && state.simPlayer.resize) {
        state.simPlayer.resize();
      }
    });
    function trapFocusInContainer(e, container) {
      if (!container) return;
      const focusables = Array.prototype.slice.call(
        container.querySelectorAll('button:not(:disabled), input:not(:disabled), select:not(:disabled), textarea:not(:disabled), summary, a[href], [tabindex]:not([tabindex="-1"])')
      ).filter((node) => node.offsetParent !== null && !node.closest('[hidden]'));
      if (!focusables.length) return;
      const first = focusables[0];
      const last = focusables[focusables.length - 1];
      if (!container.contains(document.activeElement) || !focusables.includes(document.activeElement)) {
        e.preventDefault();
        (e.shiftKey ? last : first).focus();
      } else if (e.shiftKey && document.activeElement === first) {
        e.preventDefault();
        last.focus();
      } else if (!e.shiftKey && document.activeElement === last) {
        e.preventDefault();
        first.focus();
      }
    }
    document.addEventListener('keydown', (e) => {
      if (!el('cam-review').hidden) {
        if (e.key === 'Escape') {
          e.preventDefault();
          closeCamReview();
          return;
        }
        if (e.key === 'Tab') {
          trapFocusInContainer(e, el('cam-review'));
          return;
        }
      }
      if (!state.simFullscreen) return;
      if (e.key === 'Escape') {
        e.preventDefault();
        exitSimFullscreen(true);
        return;
      }
      if (e.key === 'Tab') {
        trapFocusInContainer(e, el('sim-stage-shell'));
      }
    });
    window.addEventListener('resize', () => {
      if (state.camViewMode === 'sim' && state.simPlayer && state.simPlayer.resize) {
        state.simPlayer.resize();
      }
    });
  }

  function bindPreviewEvents() {
    if (reducedMotionQuery && reducedMotionQuery.addEventListener) {
      reducedMotionQuery.addEventListener('change', syncPreviewSpinButtons);
    }
    el('tool-preview-3d-btn').addEventListener('click', () => setToolPreviewMode('3d'));
    el('tool-preview-2d-btn').addEventListener('click', () => setToolPreviewMode('2d'));
    if (el('tool-preview-spin-btn')) {
      el('tool-preview-spin-btn').addEventListener('click', () => {
        const preview = ensureToolPreview();
        if (preview && typeof preview.togglePause === 'function') preview.togglePause();
        syncPreviewSpinButtons();
      });
    }
    if (el('tool-preview-reset-btn')) {
      el('tool-preview-reset-btn').addEventListener('click', () => {
        const preview = ensureToolPreview();
        if (preview && typeof preview.resetView === 'function') preview.resetView();
      });
    }
    if (el('beg-preview-3d-btn')) el('beg-preview-3d-btn').addEventListener('click', () => setBeginnerPreviewMode('3d'));
    if (el('beg-preview-2d-btn')) el('beg-preview-2d-btn').addEventListener('click', () => setBeginnerPreviewMode('2d'));
    if (el('beg-preview-spin-btn')) {
      el('beg-preview-spin-btn').addEventListener('click', () => {
        const preview = ensureBeginnerToolPreview();
        if (preview && typeof preview.togglePause === 'function') preview.togglePause();
        syncPreviewSpinButtons();
      });
    }
    if (el('beg-preview-reset-btn')) {
      el('beg-preview-reset-btn').addEventListener('click', () => {
        const preview = ensureBeginnerToolPreview();
        if (preview && typeof preview.resetView === 'function') preview.resetView();
      });
    }
    el('tool-form').addEventListener('input', updateToolPreview);
    el('tool-form').addEventListener('change', updateToolPreview);
    MINI_PREVIEWS.forEach(([selectId]) => {
      el(selectId).addEventListener('change', () => {
        const pair = MINI_PREVIEWS.find((entry) => entry[0] === selectId);
        updateMiniPreview(pair[0], pair[1], pair[2]);
      });
    });
  }

  function renderBeginnerButtons() {
    if (!el('beg-nest-btn')) return;
    const busy = state.busy || !state.panelReady;
    const blocked = hasSafetyError(state.camResult);
    const hasParts = state.parts.length > 0;
    const nestReady = eligibleNest();
    const camReady = eligibleCam() && !blocked;
    el('beg-nest-btn').disabled = busy || !hasParts;
    el('beg-dxf-btn').disabled = busy || !eligibleDxf();
    el('beg-save-dxf-btn').disabled = busy || !eligibleDxf();
    el('beg-save-gcode-btn').disabled = busy || blocked || !eligibleCam();
    el('beg-calc-btn').disabled = busy || !hasParts;
    el('beg-next-step2-btn').disabled = busy || !hasParts;
    el('beg-next-step3-btn').disabled = busy || !hasParts;
    ['beg-step-btn-1', 'beg-step-btn-2', 'beg-step-btn-3', 'beg-back-step1-btn', 'beg-back-step2-btn', 'beg-copy-summary-btn'].forEach((id) => {
      if (el(id)) el(id).disabled = busy;
    });

    // Keep one focal primary button per active Beginner step.
    const setPrimary = (id, isPrimary) => {
      const b = el(id);
      if (!b) return;
      b.classList.toggle('primary', isPrimary);
      b.classList.toggle('secondary', !isPrimary);
    };
    setPrimary('beg-scan-sel-btn', !hasParts);
    setPrimary('beg-nest-btn', hasParts && !nestReady);
    setPrimary('beg-next-step2-btn', hasParts && nestReady);
    setPrimary('beg-calc-btn', !camReady);
    setPrimary('beg-save-gcode-btn', camReady);
  }

  function renderBeginnerNest() {
    const nest = state.nestResult || (Array.isArray(state.sheetPreview && state.sheetPreview.sheets) ? state.sheetPreview : null);
    const summaryEl = el('beg-nest-summary');
    const bar = el('beg-sheet-bar');
    const select = el('beg-sheet-select');
    const infoEl = el('beg-sheet-info');
    if (!summaryEl || !bar || !select) return;
    if (!nest || !Array.isArray(nest.sheets) || !nest.sheets.length) {
      summaryEl.hidden = true;
      summaryEl.textContent = '';
      bar.hidden = true;
      select.replaceChildren();
      if (infoEl) infoEl.textContent = '';
      renderSheetCanvasTo(el('beg-sheet-canvas'), null);
      return;
    }
    const sheets = nest.sheets;
    const prevIdx = Math.max(0, Math.min(sheets.length - 1, Number(select.value || el('nest-sheet-select').value || 0)));
    if (nest.efficiency_pct !== undefined) {
      summaryEl.hidden = false;
      summaryEl.textContent = `${sheets.length} lembar · Efisiensi ${nest.efficiency_pct}% · Sisa ${nest.waste_pct}%`;
    } else if (el('nest-summary').textContent) {
      summaryEl.hidden = false;
      summaryEl.textContent = el('nest-summary').textContent;
    }
    const total = sheets.length;
    replaceOptions(select, sheets.map((s, i) => {
      const thick = sheetThicknessLabel(s);
      const count = Array.isArray(s && s.pieces) ? s.pieces.length : 0;
      return [String(i), `Lembar ${i + 1}/${total}` + (thick ? ` · ${thick}` : '') + ` (${count} papan)`];
    }));
    select.value = String(prevIdx);
    bar.hidden = false;
    updateNestSheetInfoTo(infoEl, nest, prevIdx);
    renderSheetCanvasTo(el('beg-sheet-canvas'), sheets[prevIdx]);
  }

  function resetReliefSync() {
    state.reliefPrevBeforeSync = null;
    if (el('beg-relief-sync')) el('beg-relief-sync').checked = false;
  }

  function selectBeginnerTool(option) {
    if (!option || !option.tool || state.busy || !state.panelReady) return;
    const candidate = option.tool;
    if (!state.tools.some((t) => t.id === candidate.id)) {
      if (candidate.catalog_only || candidate.cam_supported === false) {
        setNotice('Pisau ini hanya katalog dan belum didukung CAM.', true);
        return;
      }
      const number = clampedToolNumber();
      if (number == null) {
        setNotice('Pustaka penuh (maksimal 99 mata pisau). Hapus satu pisau di Mode Ahli terlebih dahulu.', true);
        return;
      }
      const imported = Object.assign({}, candidate, { number });
      delete imported.reference;
      delete imported.settings_status;
      delete imported.number_is_proposal;
      delete imported.catalog_only;
      delete imported.cam_supported;
      delete imported.specialty;
      state.tools.push(imported);
      state.catalog = state.catalog.filter((tool) => tool.id !== imported.id);
      if (!state.unsavedCatalogIds.includes(imported.id)) state.unsavedCatalogIds.push(imported.id);
      state.selectedToolId = imported.id;
      renderTools();
      renderToolCatalog();
    }
    if (Array.prototype.some.call(el('ops-tool-id').options, (o) => o.value === candidate.id)) {
      el('ops-tool-id').value = candidate.id;
    }
    updateMiniPreviews();
    resetReliefSync();
    invalidateResults(`Pisau utama dipilih: ${candidate.name}. Hitung jalur potong untuk memperbarui kode mesin.`);
  }

  function ensureEligibleLibraryToolForStep2() {
    if (!window.SketBeginner || !state.parts.length || !state.tools.length) return false;
    const rec = window.SketBeginner.recommendTools({
      parts: state.parts,
      material: el('material-select').value,
      tools: state.tools,
      catalog: state.catalog,
      overcutMm: parseNum('ops-overcut', 0.3, 0, 1),
      doubleSided: el('ds-enabled').checked,
      pinDiaMm: parseNum('ds-pin-dia', 6, 0.5, 50)
    });
    const prevId = el('ops-tool-id').value;
    const curTool = state.tools.find((t) => t.id === prevId);
    const inShownOptions = rec.options.some((o) => o.id === prevId);
    const curOk = curTool && window.SketBeginner.checkToolEligibility(curTool, {
      material: el('material-select').value,
      requiredDepthMm: rec.requiredDepthMm,
      minPocketDepthMm: rec.analysis.minPocketDepthMm,
      minThicknessMm: rec.analysis.minThicknessMm
    }).ok;
    if (curOk && inShownOptions) return false;
    const libOpt = rec.options.find((o) => o.source === 'library');
    if (libOpt && libOpt.id !== prevId && Array.prototype.some.call(el('ops-tool-id').options, (o) => o.value === libOpt.id)) {
      el('ops-tool-id').value = libOpt.id;
      resetReliefSync();
      updateMiniPreviews();
      return true;
    }
    return false;
  }

  function separateThickBoards() {
    if (!window.SketBeginner || state.busy) return;
    const analysis = window.SketBeginner.analyzeBoards(state.parts);
    if (!analysis.hasMixedThick || !analysis.standardParts.length) return;
    if (!state.originalSelection) state.originalSelection = state.parts;
    state.fullSelection = state.parts;
    const omitted = analysis.thickParts.reduce((n, p) => n + Number(p.qty ?? 1), 0);
    const names = [...new Set(analysis.thickParts.map((p) => p.name))].join(', ');
    state.parts = analysis.standardParts;
    el('partial-summary').textContent = `CAM dan DXF sebagian · ${omitted} papan tebal (>28 mm) dipisahkan (${names}).`;
    el('partial-history').hidden = false;
    invalidateResults('Papan tebal (>28 mm) dipisahkan. Pindai ulang atau kembalikan kapan saja.');
    renderParts();
  }

  function renderBeginner() {
    if (!window.SketBeginner || !el('beginner-workspace')) return;
    const matSel = el('beg-material-select');
    const machSel = el('beg-machine-select');
    if (matSel && matSel.value !== el('material-select').value) matSel.value = el('material-select').value;
    if (machSel && machSel.value !== el('machine-select').value) machSel.value = el('machine-select').value;
    if (el('beg-two-sided')) el('beg-two-sided').checked = el('ds-enabled').checked;
    if (el('beg-flip-axis')) el('beg-flip-axis').value = el('ds-flip-axis').value;
    if (el('beg-sheet-w') && el('beg-sheet-w').value !== el('sheet-w').value) el('beg-sheet-w').value = el('sheet-w').value;
    if (el('beg-sheet-h') && el('beg-sheet-h').value !== el('sheet-h').value) el('beg-sheet-h').value = el('sheet-h').value;

    const rec = window.SketBeginner.recommendTools({
      parts: state.parts,
      material: el('material-select').value,
      tools: state.tools,
      catalog: state.catalog,
      overcutMm: parseNum('ops-overcut', 0.3, 0, 1),
      doubleSided: el('ds-enabled').checked,
      pinDiaMm: parseNum('ds-pin-dia', 6, 0.5, 50)
    });
    const analysis = rec.analysis;

    const drillWarning = el('beg-drill-warning');
    if (drillWarning) {
      drillWarning.hidden = !rec.drillWarning;
      drillWarning.textContent = rec.drillWarning || '';
    }

    el('beg-parts-empty').hidden = state.parts.length > 0;
    el('beg-board-summary').hidden = state.parts.length === 0;

    const chips = el('beg-thickness-chips');
    chips.replaceChildren();
    analysis.buckets.forEach((b) => {
      const chip = document.createElement('span');
      chip.className = 'chip';
      chip.textContent = `${b.label} (${b.totalQty} keping)`;
      chips.appendChild(chip);
    });

    const smallBox = el('beg-small-warning');
    if (analysis.smallParts.length) {
      smallBox.hidden = false;
      const listTxt = analysis.smallParts.map((s) => `${s.name} (${s.sizeLabel})`).join(', ');
      smallBox.textContent = `Cek benda sangat kecil: ${listTxt}. Jika ini mur tanam, baut, atau aksesoris, sembunyikan di SketchUp lalu pindai ulang agar tidak ikut dipotong sebagai papan.`;
    } else {
      smallBox.hidden = true;
      smallBox.textContent = '';
    }

    const thickBox = el('beg-thick-helper');
    const hasSplit = Boolean(state.originalSelection || state.fullSelection);
    if (analysis.hasMixedThick || hasSplit) {
      thickBox.hidden = false;
      if (analysis.hasMixedThick) {
        const thickNames = analysis.thickParts.map((p) => p.name).join(', ');
        el('beg-thick-text').textContent = `Ada ${analysis.thickParts.length} papan lebih tebal dari 28 mm (${thickNames}). Mayoritas pisau bengkel (6–8 mm) maksimal menjangkau 28 mm; pisahkan papan tebal ini dulu agar sisanya lebih mudah dikerjakan.`;
        el('beg-split-thick-btn').hidden = false;
      } else {
        el('beg-thick-text').textContent = 'Sebagian papan sedang dipisahkan dari perhitungan sesi ini.';
        el('beg-split-thick-btn').hidden = true;
      }
      el('beg-restore-parts-btn').hidden = !hasSplit;
    } else {
      thickBox.hidden = true;
      el('beg-split-thick-btn').hidden = true;
      el('beg-restore-parts-btn').hidden = true;
    }

    const begRows = el('beg-part-rows');
    begRows.replaceChildren();
    state.parts.forEach((p) => {
      const tr = document.createElement('tr');
      tr.appendChild(makeCell(p.name));
      tr.appendChild(makeCell(`${Math.round(numeric(p.width_mm, 0))} × ${Math.round(numeric(p.height_mm, 0))}`));
      tr.appendChild(makeCell(Number(p.thickness_mm).toLocaleString('id-ID', { maximumFractionDigits: 3 })));
      tr.appendChild(makeCell(String(p.qty ?? 1)));
      begRows.appendChild(tr);
    });
    renderBeginnerNest();

    el('beg-req-depth').textContent = state.parts.length
      ? `Minimal jangkauan ${Number(rec.requiredDepthMm).toLocaleString('id-ID', { maximumFractionDigits: 1 })} mm`
      : '';
    el('beg-material-note').textContent = rec.materialNote;

    const twoSidedWrap = el('beg-two-sided-wrap');
    twoSidedWrap.hidden = !(analysis.hasBottomFeatures || el('ds-enabled').checked);
    if (!twoSidedWrap.hidden) {
      if (rec.pinDrills.length) {
        el('beg-pin-note').textContent = `Bor pasak yang memenuhi panjang papan: ${rec.pinDrills.map((d) => `${d.name} (Ø${d.diameterMm} mm)`).join(', ')}.`;
      } else {
        el('beg-pin-note').textContent = 'Belum ada mata bor pasak yang cukup panjang untuk tebal papan ini, matikan mode dua sisi jika tidak perlu, atau minta operator PT siapkan bor yang sesuai.';
      }
    }

    const activeToolId = el('ops-tool-id').value;
    const emptyEl = el('beg-tool-empty');
    const cardsEl = el('beg-tool-cards');
    const mismatchEl = el('beg-active-mismatch-note');
    cardsEl.replaceChildren();
    if (!rec.options.length) {
      emptyEl.hidden = false;
      emptyEl.textContent = analysis.maxThicknessMm > 28
        ? 'Tidak ada mata pisau yang cukup panjang untuk papan di atas 28 mm. Kembali ke Langkah 1 untuk memisahkan papan tebal terlebih dahulu, atau cek pisau khusus bersama operator PT.'
        : 'Belum ada pisau yang cocok untuk ketebalan papan dan bahan ini.';
      cardsEl.hidden = true;
      if (mismatchEl) mismatchEl.hidden = true;
    } else {
      emptyEl.hidden = true;
      cardsEl.hidden = false;
      const hasMatch = rec.options.some((opt) => opt.id === activeToolId);
      const curToolObj = state.tools.find((t) => t.id === activeToolId);
      if (mismatchEl) {
        if (!hasMatch && curToolObj) {
          mismatchEl.hidden = false;
          mismatchEl.textContent = `Pisau aktif saat ini (${curToolObj.name}) tidak ada di 3 rekomendasi utama di atas. Klik salah satu kartu di atas untuk menggantinya.`;
        } else {
          mismatchEl.hidden = true;
          mismatchEl.textContent = '';
        }
      }
      rec.options.forEach((opt, idx) => {
        const isSelected = opt.id === activeToolId;
        const card = document.createElement('button');
        card.type = 'button';
        card.className = 'beg-tool-card' + (idx === 0 ? ' is-primary-rec' : '') + (isSelected ? ' selected' : '');
        card.dataset.toolId = opt.id;
        card.dataset.source = opt.source;
        card.setAttribute('role', 'radio');
        card.setAttribute('aria-checked', isSelected ? 'true' : 'false');
        card.tabIndex = (isSelected || (!hasMatch && idx === 0)) ? 0 : -1;
        card.disabled = state.busy || !state.panelReady;

        const head = document.createElement('div');
        head.className = 'beg-card-head';
        const roleSpan = document.createElement('span');
        roleSpan.className = 'beg-role';
        roleSpan.textContent = opt.roleLabel;
        const badges = document.createElement('span');
        badges.className = 'beg-card-badges';
        if (isSelected) {
          const selTag = document.createElement('span');
          selTag.className = 'beg-selected-tag';
          selTag.textContent = 'Dipilih';
          badges.appendChild(selTag);
        }
        const badge = document.createElement('span');
        badge.className = 'beg-badge ' + opt.source;
        badge.textContent = opt.sourceBadge;
        badges.appendChild(badge);
        head.append(roleSpan, badges);

        const title = document.createElement('div');
        title.className = 'beg-tool-title';
        title.textContent = opt.tool.name;

        const specs = document.createElement('div');
        specs.className = 'beg-tool-specs num';
        specs.textContent = opt.summaryLine;

        const reason = document.createElement('div');
        reason.className = 'beg-note';
        reason.textContent = opt.reason;

        card.append(head, title, specs, reason);
        [opt.catalogNote, opt.shankNote, opt.holeNote].filter(Boolean).forEach((wText) => {
          const w = document.createElement('div');
          w.className = 'beg-tool-warn';
          w.textContent = wText;
          card.appendChild(w);
        });

        card.addEventListener('click', () => selectBeginnerTool(opt));
        card.addEventListener('keydown', (e) => {
          let nextIdx = -1;
          if (e.key === 'ArrowRight' || e.key === 'ArrowDown') nextIdx = (idx + 1) % rec.options.length;
          else if (e.key === 'ArrowLeft' || e.key === 'ArrowUp') nextIdx = (idx - 1 + rec.options.length) % rec.options.length;
          else if (e.key === 'Home') nextIdx = 0;
          else if (e.key === 'End') nextIdx = rec.options.length - 1;
          else return;
          e.preventDefault();
          const targetOpt = rec.options[nextIdx];
          if (!targetOpt) return;
          selectBeginnerTool(targetOpt);
          const nextCard = Array.from(cardsEl.children).find((node) => node.dataset && node.dataset.toolId === targetOpt.id);
          if (nextCard) nextCard.focus();
        });
        cardsEl.appendChild(card);
      });
    }

    updateBeginnerToolPreview(rec, activeToolId);

    const curTool = state.tools.find((t) => t.id === activeToolId);
    const reliefMode = el('relief-mode').value;
    const reliefDia = Number(el('relief-dia').value || 6);
    const differs = Boolean(curTool && reliefMode !== 'none' && Math.abs(Number(curTool.diameter_mm) - reliefDia) > 0.05);
    const syncChecked = Boolean(reliefMode !== 'none' && el('beg-relief-sync') && el('beg-relief-sync').checked && state.reliefPrevBeforeSync !== null);
    el('beg-relief-sync-box').hidden = !(differs || syncChecked);
    if (!el('beg-relief-sync-box').hidden && curTool) {
      const fromDia = syncChecked ? Number(state.reliefPrevBeforeSync) : reliefDia;
      el('beg-relief-sync-text').textContent = `Samakan diameter coakan sudut (${fromDia} mm → ${curTool.diameter_mm} mm) dengan pisau ini`;
    }

    el('beg-save-tools-bar').hidden = state.unsavedCatalogIds.length === 0;

    const blocked = hasSafetyError(state.camResult);
    const camOk = eligibleCam();
    const dxfOk = eligibleDxf();
    if (camOk && !blocked) {
      el('beg-cam-status').textContent = `Siap disimpan: ${el('cam-summary').textContent}`;
      el('beg-summary-badge').textContent = 'Siap simpan kode mesin';
    } else if (blocked) {
      el('beg-cam-status').textContent = 'Ekspor ditahan. Periksa kotak peringatan merah di atas terlebih dahulu.';
      el('beg-summary-badge').textContent = 'Perlu perbaikan';
    } else if (state.dirtyAfterChange || state.hadCamBefore) {
      el('beg-cam-status').textContent = 'Setelan, pisau, atau pengendali mesin berubah. Hitung ulang agar ringkasan dan berkas kode mesin kembali sinkron.';
      el('beg-summary-badge').textContent = 'Perlu hitung ulang';
    } else {
      el('beg-cam-status').textContent = 'Klik tombol biru di atas untuk memeriksa kesiapan potong dan membuat simulasi 3D.';
      el('beg-summary-badge').textContent = 'Tahap koordinasi awal';
    }

    const gcodeFiles = camOk && state.camResult && Array.isArray(state.camResult.gcode_files) ? state.camResult.gcode_files : [];
    const safetyErrors = camOk && state.camResult && Array.isArray(state.camResult.safety_checks)
      ? state.camResult.safety_checks.filter(isSafetyError)
      : [];
    const nestSheetCount = state.nestResult && Array.isArray(state.nestResult.sheets) ? state.nestResult.sheets.length : 0;
    const camSheetCount = camOk && state.camResult && Array.isArray(state.camResult.sheets) ? state.camResult.sheets.length : 0;

    el('beg-pt-summary').value = window.SketBeginner.buildOperatorSummary({
      modelTitle: el('model-label').textContent,
      material: el('material-select').value,
      machine: el('machine-select').value,
      parts: state.parts,
      analysis,
      sheetW: parseNum('sheet-w', 1220, 1, 10000),
      sheetH: parseNum('sheet-h', 2440, 1, 10000),
      sheetCount: camSheetCount || nestSheetCount,
      partialText: el('partial-history').hidden ? '' : el('partial-summary').textContent,
      selectedTool: curTool,
      options: rec.options,
      unsavedCatalogIds: state.unsavedCatalogIds,
      reliefMode,
      reliefDiaMm: reliefDia,
      doubleSided: el('ds-enabled').checked,
      flipAxis: el('ds-flip-axis').value,
      pinDiaMm: parseNum('ds-pin-dia', 6, 0.5, 50),
      pinDrills: rec.pinDrills,
      drillWarning: rec.drillWarning,
      camEligible: camOk,
      nestEligible: eligibleNest(),
      dxfEligible: dxfOk,
      blocked,
      hadCamBefore: state.hadCamBefore,
      dirtyAfterChange: state.dirtyAfterChange,
      gcodeFiles,
      safetyErrors
    });

    renderBeginnerButtons();
  }

  function copyOperatorSummary() {
    const area = el('beg-pt-summary');
    const status = el('beg-copy-status');
    if (!area || !status) return;
    const text = area.value || '';
    const done = (msg) => { status.textContent = msg; };
    if (navigator.clipboard && typeof navigator.clipboard.writeText === 'function') {
      navigator.clipboard.writeText(text).then(
        () => done('Ringkasan disalin. Tinggal tempel ke chat operator PT.'),
        () => {
          area.select();
          try { document.execCommand('copy'); } catch (err) { /* ignore fallback copy errors */ }
          done('Teks ringkasan sudah diblok, tekan Ctrl+C jika belum tersalin otomatis.');
        }
      );
    } else {
      area.select();
      let ok = false;
      try { ok = document.execCommand('copy'); } catch (err) { ok = false; }
      done(ok ? 'Ringkasan disalin. Tinggal tempel ke chat operator PT.' : 'Teks ringkasan sudah diblok, tekan Ctrl+C untuk menyalin.');
    }
  }

  function captureReviewTrigger() {
    const active = document.activeElement;
    const reviewEl = el('cam-review');
    if (active && active !== document.body && (!reviewEl || !reviewEl.contains(active))) {
      state.reviewTrigger = active;
    }
  }

  function openCamReview(trigger) {
    state.reviewTrigger = trigger || document.activeElement || null;
    if (window.SketCamReview && typeof window.SketCamReview.open === 'function') window.SketCamReview.open();
    else el('cam-review').hidden = false;
    const title = el('review-title');
    if (title) {
      try { title.focus({ preventScroll: true }); } catch (err) { title.focus(); }
    }
  }

  function closeCamReview() {
    el('cam-review').hidden = true;
    const trigger = state.reviewTrigger;
    state.reviewTrigger = null;
    if (trigger && trigger.isConnected && typeof trigger.focus === 'function' && !trigger.closest('[hidden]') && trigger.offsetParent !== null) {
      try { trigger.focus({ preventScroll: true }); } catch (err) { trigger.focus(); }
    } else if (trigger && el('primary-action') && el('primary-action').offsetParent !== null) {
      try { el('primary-action').focus({ preventScroll: true }); } catch (err) { el('primary-action').focus(); }
    }
  }

  function applyBeginnerSheetIndex(nest, idx) {
    const select = el('beg-sheet-select');
    if (!select || !nest || !Array.isArray(nest.sheets) || !nest.sheets[idx]) return;
    const value = String(idx);
    if (!Array.prototype.some.call(select.options, (option) => option.value === value)) return;
    select.value = value;
    updateNestSheetInfoTo(el('beg-sheet-info'), nest, idx);
    renderSheetCanvasTo(el('beg-sheet-canvas'), nest.sheets[idx]);
  }

  function bindEvents() {
    bindTabs();
    el('restore-parts').addEventListener('click', () => {
      if (!state.busy) restoreParts();
    });
    el('review-hide').addEventListener('click', closeCamReview);
    el('review-undo').addEventListener('click', () => {
      if (state.reviewUndo) applyReview(state.reviewUndo, null, '');
    });
    el('reset-geometry').addEventListener('click', () => {
      if (state.busy) return;
      setGeometry({});
      invalidateResults('Geometri model dipulihkan. Hitung ulang sebelum ekspor.');
    });
    const resetTabs = () => { state.partTabs = {}; updateTabSummary(); };
    el('ops-tab-count').addEventListener('input', resetTabs);
    el('reset-part-tabs').addEventListener('click', () => {
      resetTabs();
      invalidateResults('Jumlah tab umum berlaku untuk seluruh papan. Hitung ulang sebelum ekspor.');
    });
    el('theme-toggle-btn').addEventListener('click', () => {
      applyTheme(document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark');
    });
    el('retry-btn').addEventListener('click', () => {
      const fn = state.lastFailed;
      if (!fn) return;
      state.lastFailed = null;
      runGuarded(fn);
    });
    el('scan-selection-btn').addEventListener('click', () => runGuarded(() => scanParts('selection'), 'Memindai papan dari SketchUp…'));
    el('scan-model-btn').addEventListener('click', () => runGuarded(() => scanParts('model'), 'Memindai model dari SketchUp…'));
    el('primary-action').addEventListener('click', () => {
      const step = el('primary-action').dataset.step;
      if (step === 'review') openCamReview(el('primary-action'));
      else if (step === 'scan') runGuarded(() => scanParts('auto'), 'Memindai papan dari SketchUp…');
      else if (step === 'nest') runGuarded(runNest, 'Menata lembaran papan dan membuat DXF…');
      else if (step === 'cam') runGuarded(runGenerateCam, 'Menghitung jalur potong CNC dan kode mesin…');
      else if (step === 'export_gcode') runGuarded(exportGcode, 'Menyimpan kode mesin CNC…');
    });

    el('nest-btn').addEventListener('click', () => runGuarded(runNest, 'Menata lembaran papan dan membuat DXF…'));
    el('nest-sheet-select').addEventListener('change', () => {
      if (!state.sheetPreview || !state.sheetPreview.sheets.length) return;
      const idx = Math.max(0, Math.min(state.sheetPreview.sheets.length - 1, Number(el('nest-sheet-select').value) || 0));
      updateNestSheetInfo(state.sheetPreview, idx);
      renderSheetCanvas(state.sheetPreview.sheets[idx]);
      applyBeginnerSheetIndex(state.sheetPreview, idx);
    });
    el('scan-use-valid-btn').addEventListener('click', () => {
      if (!state.busy) acceptPendingScan();
    });
    el('scan-warning-close').addEventListener('click', () => { el('scan-warning').hidden = true; });
    el('export-dxf-btn').addEventListener('click', () => runGuarded(exportDxf, 'Menyimpan berkas DXF…'));
    el('save-tools-btn').addEventListener('click', () => runGuarded(saveTools, 'Menyimpan pustaka mata pisau ke model…'));
    el('reset-tool-form-btn').addEventListener('click', resetToolForm);
    el('calc-25d-btn').addEventListener('click', () => runGuarded(runGenerateCam, 'Menghitung jalur 2.5D…'));
    el('calc-all-btn').addEventListener('click', () => runGuarded(runGenerateCam, 'Menghitung semua operasi…'));
    el('save-gcode-btn').addEventListener('click', () => runGuarded(exportGcode, 'Menyimpan kode mesin CNC…'));
    el('machine-select').addEventListener('change', () => {
      invalidateResults('Pengendali berubah. Hitung ulang jalur sebelum ekspor.');
    });

    el('mode-path-btn').addEventListener('click', () => {
      invalidateSimFullscreen();
      state.camViewMode = 'paths';
      syncCamMode();
      drawCamPreview();
    });
    el('mode-sim-btn').addEventListener('click', () => {
      state.camViewMode = 'sim';
      syncCamMode();
      syncSimMode();
    });

    el('preview-su-btn').addEventListener('click', () => runGuarded(async () => {
      const nextVisible = !state.previewVisible;
      const revision = state.revision;
      await callHost('toggle_preview', {
        visible: nextVisible,
        source: 'panel',
        job_id: state.camJobId
      });
      if (revision !== state.revision) {
        if (nextVisible) callHost('toggle_preview', { visible: false }).catch(() => {});
        return;
      }
      state.previewVisible = nextVisible;
      el('preview-su-btn').textContent = nextVisible ? 'Hapus pratinjau SketchUp' : 'Pratinjau di SketchUp';
      setNotice(nextVisible ? 'Pratinjau jalur pisau ditampilkan di SketchUp.' : 'Pratinjau jalur pisau dibersihkan.', false);
    }, 'Mengubah pratinjau di SketchUp…'));

    el('tool-form').addEventListener('submit', (e) => {
      e.preventDefault();
      const tool = toolFromForm();
      if (tool.pass_depth_mm > Math.min(tool.diameter_mm * 1.5, tool.flute_length_mm)
          || tool.plunge_rate_mm_min > Math.min(tool.feed_rate_mm_min, 3000)
          || tool.feed_rate_mm_min > 10000 || tool.tip_radius_mm > tool.diameter_mm / 2) {
        setNotice('Periksa kedalaman per lapis, radius ujung dan laju mata pisau.', true);
        return;
      }
      if (tool.tool_type === 'v_bit' && (tool.v_angle_deg < 15 || tool.v_angle_deg > 150)) {
        setNotice('Sudut pisau Huruf V harus antara 15° dan 150°.', true);
        return;
      }
      if (tool.tool_type === 'tapered_ball' && (tool.tip_radius_mm <= 0 || tool.v_angle_deg <= 0 || tool.v_angle_deg >= 180)) {
        setNotice('Pisau Tapered Ball memerlukan radius ujung > 0 mm dan sudut 0°–180° (eksklusif).', true);
        return;
      }
      if (!tool.tool_type) {
        setNotice('Pilih jenis mata pisau sebelum menerapkan.', true);
        return;
      }
      if (!tool.name) {
        setNotice('Isi nama mata pisau sebelum menerapkan.', true);
        return;
      }
      const idx = state.tools.findIndex((t) => t.id === tool.id);
      const duplicateNumber = state.tools.find((t) => Number(t.number) === Number(tool.number) && t.id !== tool.id);
      if (duplicateNumber) {
        setNotice('Nomor T sudah dipakai oleh ' + duplicateNumber.name + '. Pilih nomor lain.', true);
        return;
      }
      if (idx >= 0) state.tools[idx] = tool;
      else {
        state.tools.push(tool);
      }
      invalidateResults('Pustaka pisau berubah. Hitung ulang sebelum ekspor.');
      state.selectedToolId = tool.id;
      renderTools();
      updateToolPreview();
      setNotice(`Mata pisau "${tool.name}" diperbarui. Klik Simpan pustaka agar ikut tersimpan di model.`, false);
    });

    el('tool-catalog-import-btn').addEventListener('click', () => {
      const id = el('tool-catalog-select').value;
      const candidate = state.catalog.find((tool) => tool.id === id);
      if (!candidate) return;
      if (candidate.catalog_only || candidate.cam_supported === false) {
        setNotice('Pisau ini hanya katalog dan belum dapat dipakai CAM.', true);
        return;
      }
      if (state.tools.some((tool) => tool.id === candidate.id)) {
        setNotice('Pisau tersebut sudah ada di pustaka aktif.', true);
        return;
      }
      const number = clampedToolNumber();
      if (number == null) {
        setNotice('Pustaka penuh. Hapus satu mata pisau sebelum mengimpor.', true);
        return;
      }
      const imported = Object.assign({}, candidate, { number });
      delete imported.reference;
      delete imported.settings_status;
      delete imported.number_is_proposal;
      delete imported.catalog_only;
      delete imported.cam_supported;
      delete imported.specialty;
      state.tools.push(imported);
      state.catalog = state.catalog.filter((tool) => tool.id !== imported.id);
      if (!state.unsavedCatalogIds.includes(imported.id)) state.unsavedCatalogIds.push(imported.id);
      state.selectedToolId = imported.id;
      invalidateResults('Pustaka pisau berubah. Hitung ulang sebelum ekspor.');
      renderTools();
      fillToolForm(imported);
      setNotice(`Pisau ${imported.name} ditambahkan sebagai T${number}. Parameter katalog belum diverifikasi. Cocokkan dengan alat fisik sebelum menyimpan.`, false);
      renderToolCatalog();
    });

    el('tool-rows').addEventListener('click', (event) => {
      const button = event.target.closest('[data-delete-tool]');
      if (!button) return;
      event.stopPropagation();
      if (state.tools.length <= 1) {
        setNotice('Pustaka harus memiliki minimal satu mata pisau.', true);
        return;
      }
      const index = Number(button.dataset.deleteTool);
      const removed = state.tools[index];
      if (!removed) return;
      state.tools.splice(index, 1);
      state.unsavedCatalogIds = state.unsavedCatalogIds.filter((id) => id !== removed.id);
      if (state.selectedToolId === removed.id) resetToolForm();
      invalidateResults('Pustaka pisau berubah. Hitung ulang sebelum ekspor.');
      renderTools();
      setNotice(`${removed.name} dihapus dari daftar aktif. Simpan pustaka untuk menyimpan perubahan ke model.`, false);
    });

    ['view-parts', 'view-ops25d', 'view-advanced'].forEach((viewId) => {
      const root = el(viewId);
      root.addEventListener('input', (event) => {
        if (event.target.id === 'nest-sheet-select') return;
        if (['ops-tool-id', 'relief-dia', 'relief-mode'].includes(event.target.id)) resetReliefSync();
        if (event.target.matches('input, select, textarea')) invalidateResults('Setelan berubah. Hitung ulang sebelum ekspor.');
      });
      root.addEventListener('change', (event) => {
        if (event.target.id === 'nest-sheet-select') return;
        if (['ops-tool-id', 'relief-dia', 'relief-mode'].includes(event.target.id)) resetReliefSync();
        if (event.target.matches('select')) invalidateResults('Setelan berubah. Hitung ulang sebelum ekspor.');
      });
    });
    el('material-select').addEventListener('change', () => {
      resetReliefSync();
      invalidateResults('Bahan berubah. Hitung ulang sebelum ekspor.');
    });
    el('ui-mode-toggle-btn').addEventListener('click', () => {
      if (state.busy) return;
      state.uiMode = state.uiMode === 'beginner' ? 'expert' : 'beginner';
      if (state.uiMode === 'beginner' && state.beginnerStep === 2 && ensureEligibleLibraryToolForStep2()) {
        invalidateResults('Pisau disesuaikan otomatis dengan ketebalan papan. Hitung ulang sebelum ekspor.');
      }
      syncUiMode();
    });
    document.querySelectorAll('[data-beg-step]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const nextStep = Number(btn.dataset.begStep) || 1;
        state.beginnerStep = nextStep;
        if (nextStep === 2 && ensureEligibleLibraryToolForStep2()) {
          invalidateResults('Pisau disesuaikan otomatis dengan ketebalan papan. Hitung ulang sebelum ekspor.');
        }
        syncUiMode();
      });
    });
    el('beg-next-step2-btn').addEventListener('click', () => {
      state.beginnerStep = 2;
      if (ensureEligibleLibraryToolForStep2()) {
        invalidateResults('Pisau disesuaikan otomatis dengan ketebalan papan. Hitung ulang sebelum ekspor.');
      }
      syncUiMode();
    });
    el('beg-next-step3-btn').addEventListener('click', () => {
      state.beginnerStep = 3;
      syncUiMode();
    });
    el('beg-back-step1-btn').addEventListener('click', () => {
      state.beginnerStep = 1;
      syncUiMode();
    });
    el('beg-back-step2-btn').addEventListener('click', () => {
      state.beginnerStep = 2;
      syncUiMode();
    });
    el('beg-scan-sel-btn').addEventListener('click', () => runGuarded(() => scanParts('selection'), 'Memindai papan dari SketchUp…'));
    el('beg-scan-model-btn').addEventListener('click', () => runGuarded(() => scanParts('model'), 'Memindai model dari SketchUp…'));
    el('beg-split-thick-btn').addEventListener('click', separateThickBoards);
    el('beg-restore-parts-btn').addEventListener('click', () => { if (!state.busy) restoreParts(); });
    el('beg-nest-btn').addEventListener('click', () => runGuarded(runNest, 'Menata lembaran papan dan membuat DXF…'));
    el('beg-dxf-btn').addEventListener('click', () => runGuarded(exportDxf, 'Menyimpan berkas DXF…'));
    el('beg-save-dxf-btn').addEventListener('click', () => runGuarded(exportDxf, 'Menyimpan berkas DXF…'));
    el('beg-save-gcode-btn').addEventListener('click', () => runGuarded(exportGcode, 'Menyimpan kode mesin CNC…'));
    el('beg-save-tools-btn').addEventListener('click', () => runGuarded(saveTools, 'Menyimpan pustaka mata pisau ke model…'));
    el('beg-calc-btn').addEventListener('click', () => runGuarded(runGenerateCam, 'Menghitung jalur potong CNC dan kode mesin…'));
    el('beg-sheet-select').addEventListener('change', () => {
      const nest = state.nestResult || (Array.isArray(state.sheetPreview && state.sheetPreview.sheets) ? state.sheetPreview : null);
      if (!nest || !Array.isArray(nest.sheets) || !nest.sheets.length) return;
      const idx = Math.max(0, Math.min(nest.sheets.length - 1, Number(el('beg-sheet-select').value) || 0));
      el('nest-sheet-select').value = String(idx);
      updateNestSheetInfoTo(el('beg-sheet-info'), nest, idx);
      updateNestSheetInfo(nest, idx);
      renderSheetCanvasTo(el('beg-sheet-canvas'), nest.sheets[idx]);
      renderSheetCanvas(nest.sheets[idx]);
    });
    el('beg-material-select').addEventListener('change', (e) => {
      el('material-select').value = e.target.value;
      resetReliefSync();
      ensureEligibleLibraryToolForStep2();
      invalidateResults('Bahan berubah. Hitung ulang sebelum ekspor.');
    });
    el('beg-machine-select').addEventListener('change', (e) => {
      el('machine-select').value = e.target.value;
      invalidateResults('Pengendali mesin berubah. Hitung ulang jalur sebelum ekspor.');
    });
    el('beg-two-sided').addEventListener('change', (e) => {
      el('ds-enabled').checked = e.target.checked;
      invalidateResults('Setelan dua sisi berubah. Hitung ulang sebelum ekspor.');
    });
    el('beg-flip-axis').addEventListener('change', (e) => {
      el('ds-flip-axis').value = e.target.value;
      invalidateResults('Arah membalik papan berubah. Hitung ulang sebelum ekspor.');
    });
    el('beg-relief-sync').addEventListener('change', (e) => {
      if (e.target.checked) {
        if (state.reliefPrevBeforeSync === null) state.reliefPrevBeforeSync = el('relief-dia').value;
        const curTool = state.tools.find((t) => t.id === el('ops-tool-id').value);
        if (curTool) el('relief-dia').value = String(curTool.diameter_mm);
        invalidateResults('Ukuran coakan sudut diubah. Hitung ulang sebelum ekspor.');
      } else {
        if (state.reliefPrevBeforeSync !== null) {
          el('relief-dia').value = state.reliefPrevBeforeSync;
          state.reliefPrevBeforeSync = null;
        }
        invalidateResults('Ukuran coakan sudut dikembalikan. Hitung ulang sebelum ekspor.');
      }
    });
    el('beg-sheet-w').addEventListener('input', (e) => {
      el('sheet-w').value = e.target.value;
      invalidateResults('Lebar lembaran berubah. Hitung ulang sebelum ekspor.');
    });
    el('beg-sheet-h').addEventListener('input', (e) => {
      el('sheet-h').value = e.target.value;
      invalidateResults('Panjang lembaran berubah. Hitung ulang sebelum ekspor.');
    });
    el('beg-copy-summary-btn').addEventListener('click', copyOperatorSummary);
    document.querySelectorAll('[role="tab"]').forEach((tab) => {
      tab.addEventListener('click', () => {
        if (tab.dataset.view !== 'output' && state.simPlayer && state.simPlaying) {
          state.simPlayer.pause();
          updateSimHud(state.simPlayer.getState());
        }
      });
    });
  }

  async function initializePanel() {
    if (!state.boundOnce) {
      applyTheme(window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light');
      bindEvents();
      bindPreviewEvents();
      bindSimEvents();
      state.boundOnce = true;
    }
    el('save-tools-btn').disabled = true;
    [
      'primary-action', 'scan-selection-btn', 'scan-model-btn', 'nest-btn', 'calc-25d-btn', 'calc-all-btn',
      'beg-scan-sel-btn', 'beg-scan-model-btn', 'beg-nest-btn', 'beg-dxf-btn', 'beg-save-tools-btn',
      'beg-calc-btn', 'beg-save-dxf-btn', 'beg-save-gcode-btn'
    ].forEach((id) => { el(id).disabled = true; });
    syncCamMode();
    syncUiMode();
    resetToolForm();
    el('sim-state-box').hidden = false;
    el('sim-state-box').textContent = 'Pindai papan, lalu hitung jalur potong untuk memulai simulasi 3D.';
    const ready = await callHost('panel_ready', {});
    const serverRev = Number(ready.panel_revision);
    if (Number.isInteger(serverRev) && serverRev >= 0) {
      state.revision = Math.max(state.revision, serverRev);
    }
    state.modelKey = ready.model_key || '';
    state.panelReady = true;
    el('save-tools-btn').disabled = false;
    if (ready.model_title) {
      el('model-label').textContent = ready.model_title;
      el('model-label').hidden = false;
    }
    if (ready.library) {
      state.tools = ready.library.tools || [];
      state.materials = ready.library.materials || [];
      state.material = ready.library.material || 'softwood';
      state.catalog = (ready.library.catalog || []).filter((tool) => tool && !state.tools.some((active) => active.id === tool.id));
      if (Array.prototype.some.call(el('material-select').options, (o) => o.value === state.material)) {
        el('material-select').value = state.material;
      }
      renderTools();
      renderToolCatalog();
      if (ready.library.tool_errors?.length) {
        setNotice(ready.library.tool_errors.map((entry) => entry.message).join(' '), true);
      }
      if (state.tools.length) fillToolForm(state.tools[0]);
    }
    ['scan-selection-btn', 'scan-model-btn', 'beg-scan-sel-btn', 'beg-scan-model-btn'].forEach((id) => { el(id).disabled = false; });
    syncUiMode();
    updatePrimaryAction();
  }

  async function init() {
    try {
      await initializePanel();
      state.lastFailed = null;
      el('retry-btn').hidden = true;
    } catch (err) {
      state.panelReady = false;
      state.lastFailed = initializePanel;
      setNotice(err && err.message ? err.message : String(err), true);
      el('retry-btn').hidden = false;
    }
  }

  document.addEventListener('DOMContentLoaded', init);
})();
