(function () {
  'use strict';

  const state = {
    activeView: 'parts',
    parts: [],
    tools: [],
    materials: [],
    material: 'softwood',
    nestResult: null,
    camResult: null,
    camViewMode: 'paths',
    previewVisible: false,
    pending: new Map(),
    seq: 1
  };

  function el(id) {
    return document.getElementById(id);
  }

  function setNotice(text, isError) {
    const node = el('notice');
    node.textContent = text;
    node.className = isError ? 'notice error' : 'notice';
    node.setAttribute('role', isError ? 'alert' : 'status');
  }

  function callHost(action, data) {
    return new Promise((resolve, reject) => {
      const id = 'req_' + (state.seq++);
      state.pending.set(id, { resolve, reject });
      const payload = JSON.stringify({ id, action, data: data || {} });
      if (window.sketchup && typeof window.sketchup.cnc_command === 'function') {
        window.sketchup.cnc_command(payload);
      } else {
        state.pending.delete(id);
        reject(new Error('Penghubung SketchUp tidak tersedia.'));
      }
    });
  }

  window.sketCncHost = {
    reply(msg) {
      const entry = state.pending.get(msg.id);
      if (!entry) return;
      state.pending.delete(msg.id);
      if (msg.error) {
        entry.reject(new Error(msg.error));
      } else {
        entry.resolve(msg.result || {});
      }
    },
    onSelectionChange(count) {
      if (!state.parts.length) {
        setNotice(count > 0 ? `${count} objek dipilih. Klik Pindai pilihan.` : 'Pilih komponen di SketchUp, lalu pindai papan.', false);
      }
    }
  };

  function switchView(viewName) {
    state.activeView = viewName;
    document.querySelectorAll('[role="tab"]').forEach((tab) => {
      const active = tab.dataset.view === viewName;
      tab.setAttribute('aria-selected', active ? 'true' : 'false');
    });
    document.querySelectorAll('[role="tabpanel"]').forEach((panel) => {
      panel.hidden = panel.id !== `view-${viewName}`;
    });
    updatePrimaryAction();
  }

  function updatePrimaryAction() {
    const btn = el('primary-action');
    if (!state.parts.length) {
      btn.textContent = 'Pindai pilihan';
      btn.dataset.step = 'scan';
    } else if (!state.nestResult && state.activeView === 'parts') {
      btn.textContent = 'Tata papan';
      btn.dataset.step = 'nest';
    } else if (!state.camResult) {
      btn.textContent = 'Hitung semua jalur';
      btn.dataset.step = 'cam';
    } else {
      btn.textContent = 'Simpan kode mesin';
      btn.dataset.step = 'export_gcode';
    }
  }

  function sheetConfig() {
    return {
      width_mm: Number(el('sheet-w').value) || 1220,
      length_mm: Number(el('sheet-h').value) || 2440,
      gap_mm: Number(el('sheet-gap').value) || 8,
      border_margin_mm: Number(el('sheet-margin').value) || 10
    };
  }

  function cornerReliefConfig() {
    return {
      mode: el('relief-mode').value,
      tool_diameter_mm: Number(el('relief-dia').value) || 6
    };
  }

  function ops25dConfig() {
    return {
      profile_tool_id: el('ops-tool-id').value || 'endmill_6',
      profile_cut_side: el('ops-cut-side').value,
      pocket_strategy: el('ops-pocket-strategy').value,
      drill_mode: el('ops-drill-mode').value,
      peck_step_mm: Number(el('ops-peck-step').value) || 3,
      tab_count: Math.max(0, parseInt(el('ops-tab-count').value || '0', 10)),
      tab_width_mm: Number(el('ops-tab-width').value) || 10,
      tab_height_mm: Number(el('ops-tab-height').value) || 2.5,
      ramp_length_mm: Number(el('ops-ramp-len').value) || 0,
      safe_z_mm: Number(el('ops-safe-z').value) || 5,
      overcut_mm: Number(el('ops-overcut').value) || 0.3
    };
  }

  function advancedConfigs() {
    return {
      v_carve: {
        enabled: el('vcarve-enabled').checked,
        tool_id: el('vcarve-tool-id').value || 'vbit_90_12',
        flat_depth_mm: Number(el('vcarve-flat-depth').value) || 4
      },
      chamfer: {
        enabled: el('chamfer-enabled').checked,
        tool_id: el('vcarve-tool-id').value || 'vbit_90_12',
        width_mm: Number(el('chamfer-width').value) || 2
      },
      double_sided: {
        enabled: el('ds-enabled').checked,
        flip_axis: el('ds-flip-axis').value,
        pin_diameter_mm: Number(el('ds-pin-dia').value) || 6,
        pin_depth_mm: Number(el('ds-pin-depth').value) || 10
      },
      surface_3d: {
        enabled: el('s3d-enabled').checked,
        roughing_tool_id: el('s3d-rough-tool').value || 'endmill_6',
        finishing_tool_id: el('s3d-finish-tool').value || 'ball_6',
        stock_to_leave_mm: Number(el('s3d-stock-leave').value) || 0.8,
        finishing_stepover_pct: Number(el('s3d-stepover').value) || 15,
        raster_angle_deg: Number(el('s3d-angle').value) || 0
      }
    };
  }

  function renderParts() {
    const tbody = el('part-rows');
    tbody.innerHTML = '';
    el('part-count-badge').textContent = `${state.parts.length} papan`;
    el('parts-empty').hidden = state.parts.length > 0;
    el('parts-table-wrap').hidden = state.parts.length === 0;
    el('nest-btn').disabled = state.parts.length === 0;

    state.parts.forEach((p, idx) => {
      const tr = document.createElement('tr');
      const feats = [];
      if (p.through_holes && p.through_holes.length) feats.push(`${p.through_holes.length} lubang`);
      if (p.pockets && p.pockets.length) feats.push(`${p.pockets.length} kantong`);
      if (p.drills && p.drills.length) feats.push(`${p.drills.length} bor`);
      if (p.has_3d_surface) feats.push('3D');

      tr.innerHTML = `
        <td></td>
        <td>${Math.round(p.width_mm || 0)} x ${Math.round(p.height_mm || 0)}</td>
        <td>${Number(p.thickness_mm || 0).toFixed(1)}</td>
        <td>
          <select data-part-grain="${idx}" aria-label="Arah serat ${p.name}">
            <option value="none" ${p.grain === 'none' ? 'selected' : ''}>Bebas</option>
            <option value="x" ${p.grain === 'x' ? 'selected' : ''}>Sumbu X</option>
            <option value="y" ${p.grain === 'y' ? 'selected' : ''}>Sumbu Y</option>
          </select>
        </td>
        <td>${feats.length ? feats.join(', ') : 'Keliling'}</td>
        <td><input type="number" min="1" max="200" value="${p.qty || 1}" data-part-qty="${idx}" style="width:60px" aria-label="Jumlah ${p.name}"></td>
      `;
      tr.children[0].textContent = p.name;
      tbody.appendChild(tr);
    });

    tbody.querySelectorAll('[data-part-grain]').forEach((sel) => {
      sel.addEventListener('change', (e) => {
        state.parts[Number(e.target.dataset.partGrain)].grain = e.target.value;
      });
    });
    tbody.querySelectorAll('[data-part-qty]').forEach((inp) => {
      inp.addEventListener('change', (e) => {
        state.parts[Number(e.target.dataset.partQty)].qty = Math.max(1, parseInt(e.target.value || '1', 10));
      });
    });
    updatePrimaryAction();
  }

  function renderTools() {
    const tbody = el('tool-rows');
    tbody.innerHTML = '';
    const typeLabels = { end_mill: 'Rata', ball_nose: 'Bulat', v_bit: 'Huruf V', drill: 'Bor' };
    state.tools.forEach((t, idx) => {
      const tr = document.createElement('tr');
      tr.innerHTML = `
        <td>T${t.number}</td>
        <td></td>
        <td>${typeLabels[t.tool_type] || t.tool_type}</td>
        <td>${Number(t.diameter_mm).toFixed(1)}</td>
        <td>${Number(t.pass_depth_mm).toFixed(1)} mm</td>
        <td>${Math.round(t.feed_rate_mm_min)}</td>
        <td><button type="button" class="mini" data-edit-tool="${idx}">Ubah</button></td>
      `;
      tr.children[1].textContent = t.name;
      tbody.appendChild(tr);
    });
    tbody.querySelectorAll('[data-edit-tool]').forEach((btn) => {
      btn.addEventListener('click', () => fillToolForm(state.tools[Number(btn.dataset.editTool)]));
    });

    const fillSelect = (id, filterFn, fallbackId) => {
      const sel = el(id);
      const prev = sel.value;
      sel.innerHTML = '';
      state.tools.filter(filterFn).forEach((t) => {
        const opt = document.createElement('option');
        opt.value = t.id;
        opt.textContent = `T${t.number} · ${t.name} (Ø${t.diameter_mm} mm)`;
        sel.appendChild(opt);
      });
      if ([...sel.options].some((o) => o.value === prev)) sel.value = prev;
      else if ([...sel.options].some((o) => o.value === fallbackId)) sel.value = fallbackId;
    };
    fillSelect('ops-tool-id', (t) => t.tool_type === 'end_mill', 'endmill_6');
    fillSelect('vcarve-tool-id', (t) => t.tool_type === 'v_bit', 'vbit_90_12');
    fillSelect('s3d-rough-tool', (t) => t.tool_type === 'end_mill', 'endmill_6');
    fillSelect('s3d-finish-tool', (t) => t.tool_type === 'ball_nose' || t.tool_type === 'end_mill', 'ball_6');
  }

  function fillToolForm(t) {
    el('tool-form-title').textContent = `Ubah ${t.name}`;
    el('tool-id').value = t.id;
    el('tool-number').value = t.number;
    el('tool-name').value = t.name;
    el('tool-type').value = t.tool_type;
    el('tool-dia').value = t.diameter_mm;
    el('tool-vangle').value = t.v_angle_deg || 90;
    el('tool-pass').value = t.pass_depth_mm;
    el('tool-stepover').value = t.stepover_pct || 40;
    el('tool-feed').value = t.feed_rate_mm_min;
    el('tool-plunge').value = t.plunge_rate_mm_min;
    el('tool-rpm').value = t.spindle_rpm;
  }

  function resetToolForm() {
    el('tool-form-title').textContent = 'Tambah Mata Pisau Baru';
    el('tool-id').value = '';
    el('tool-number').value = state.tools.length + 1;
    el('tool-name').value = '';
    el('tool-type').value = 'end_mill';
    el('tool-dia').value = 4;
    el('tool-vangle').value = 90;
    el('tool-pass').value = 2.5;
    el('tool-stepover').value = 40;
    el('tool-feed').value = 1100;
    el('tool-plunge').value = 350;
    el('tool-rpm').value = 15000;
  }

  function drawSheets(nest) {
    const canvas = el('sheet-canvas');
    const ctx = canvas.getContext('2d');
    ctx.clearRect(0, 0, canvas.width, canvas.height);
    if (!nest || !nest.sheets || !nest.sheets.length) return;

    const sheet = nest.sheets[0];
    const pad = 16;
    const scale = Math.min((canvas.width - pad * 2) / sheet.width_mm, (canvas.height - pad * 2) / sheet.length_mm);
    const ox = (canvas.width - sheet.width_mm * scale) / 2;
    const oy = (canvas.height - sheet.length_mm * scale) / 2;

    ctx.strokeStyle = '#64748b';
    ctx.lineWidth = 1.5;
    ctx.strokeRect(ox, oy, sheet.width_mm * scale, sheet.length_mm * scale);

    sheet.pieces.forEach((p) => {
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

  function drawCamPreview() {
    const canvas = el('cam-canvas');
    const ctx = canvas.getContext('2d');
    ctx.clearRect(0, 0, canvas.width, canvas.height);
    const cam = state.camResult;
    if (!cam || !cam.sheets || !cam.sheets.length) return;

    const sheet = cam.sheets[0];
    const pad = 16;
    const scale = Math.min((canvas.width - pad * 2) / sheet.width_mm, (canvas.height - pad * 2) / sheet.length_mm);
    const ox = (canvas.width - sheet.width_mm * scale) / 2;
    const oy = (canvas.height - sheet.length_mm * scale) / 2;

    if (state.camViewMode === 'sim' && cam.simulation && cam.simulation.depths_mm) {
      const sim = cam.simulation;
      const cw = (sim.width_mm * scale) / sim.grid_w;
      const ch = (sim.length_mm * scale) / sim.grid_h;
      for (let gy = 0; gy < sim.grid_h; gy++) {
        for (let gx = 0; gx < sim.grid_w; gx++) {
          const z = sim.depths_mm[gy * sim.grid_w + gx];
          const ratio = Math.min(1, Math.abs(z) / Math.max(1, sim.thickness_mm));
          const shade = Math.round(210 - ratio * 175);
          ctx.fillStyle = z < -sim.thickness_mm + 0.1 ? '#0f172a' : `rgb(${shade}, ${Math.round(shade * 0.82)}, ${Math.round(shade * 0.6)})`;
          ctx.fillRect(ox + gx * cw, canvas.height - (oy + (gy + 1) * ch), cw + 0.6, ch + 0.6);
        }
      }
      return;
    }

    ctx.strokeStyle = '#475569';
    ctx.strokeRect(ox, oy, sheet.width_mm * scale, sheet.length_mm * scale);

    const colors = { cut: '#38bdf8', tab: '#4ade80', plunge: '#fb923c', ramp: '#fb923c', rapid: 'rgba(148,163,184,0.4)' };
    cam.toolpaths.filter((tp) => tp.sheet_index === 0 && tp.side === 'top').forEach((tp) => {
      tp.segments.forEach((seg) => {
        ctx.beginPath();
        ctx.moveTo(ox + seg.from[0] * scale, canvas.height - (oy + seg.from[1] * scale));
        ctx.lineTo(ox + seg.to[0] * scale, canvas.height - (oy + seg.to[1] * scale));
        ctx.strokeStyle = colors[seg.move_kind] || '#38bdf8';
        ctx.lineWidth = seg.move_kind === 'rapid' ? 0.7 : 1.4;
        ctx.stroke();
      });
    });
  }

  function renderCamResult(res) {
    state.camResult = res;
    el('preview-su-btn').disabled = false;
    el('save-gcode-btn').disabled = false;
    el('export-dxf-btn').disabled = !res.dxf_content;

    const sum = res.summary || {};
    const sim = res.simulation || {};
    let summaryText = `${sum.total_sheets || 0} lembaran · ${sum.total_operations || 0} operasi · Estimasi ${sum.estimated_minutes || 0} menit · Terdalam ${sum.min_z_mm || 0} mm · Bahan terkikis ${sim.removed_volume_pct || 0}%`;
    if (res.registration_pins && res.registration_pins.length) {
      summaryText += ` · ${res.registration_pins.length} pasak dua sisi`;
    }
    el('cam-summary').textContent = summaryText;

    const list = el('safety-list');
    list.innerHTML = '';
    if (!res.safety_checks || !res.safety_checks.length) {
      const li = document.createElement('li');
      li.className = 'ok';
      li.textContent = 'Semua pemeriksaan keamanan jalur potong lolos tanpa peringatan.';
      list.appendChild(li);
    } else {
      res.safety_checks.forEach((c) => {
        const li = document.createElement('li');
        li.className = c.level === 'error' ? 'error' : 'warning';
        li.textContent = c.message;
        list.appendChild(li);
      });
    }

    const firstCode = res.gcode_files && res.gcode_files[0] ? res.gcode_files[0].content : '';
    el('gcode-sample').textContent = firstCode.split('\n').slice(0, 45).join('\n') || 'Belum ada keluaran.';
    drawCamPreview();
    updatePrimaryAction();
  }

  async function scanParts(scope) {
    setNotice('Memindai papan dari SketchUp…', false);
    try {
      const res = await callHost('scan_parts', { scope });
      state.parts = res.parts || [];
      state.nestResult = null;
      state.camResult = null;
      if (res.model_title) {
        el('model-label').textContent = res.model_title;
        el('model-label').hidden = false;
      }
      renderParts();
      setNotice(state.parts.length ? `${state.parts.length} papan siap ditata.` : 'Tidak ditemukan grup atau komponen papan.', state.parts.length === 0);
    } catch (err) {
      setNotice(err.message, true);
    }
  }

  async function runNest() {
    setNotice('Menata lembaran papan dan membuat DXF…', false);
    try {
      const res = await callHost('nest_and_dxf', {
        parts: state.parts,
        sheet: sheetConfig(),
        corner_relief: cornerReliefConfig()
      });
      state.nestResult = res;
      el('export-dxf-btn').disabled = !res.dxf_content;
      el('nest-summary').hidden = false;
      el('nest-summary').textContent = `${res.sheets.length} lembar · Efisiensi ${res.efficiency_pct}% · Sisa ${res.waste_pct}% · Coakan sudut ditambahkan: ${res.relief_points_added}`;
      drawSheets(res);
      updatePrimaryAction();
      setNotice(`Penataan selesai (${res.sheets.length} lembar, efisiensi ${res.efficiency_pct}%).`, false);
    } catch (err) {
      setNotice(err.message, true);
    }
  }

  async function runGenerateCam() {
    if (!state.parts.length) {
      setNotice('Pindai papan terlebih dahulu sebelum menghitung jalur potong.', true);
      return;
    }
    setNotice('Menghitung jalur potong CNC dan kode mesin…', false);
    try {
      const adv = advancedConfigs();
      const res = await callHost('generate_cam', {
        parts: state.parts,
        sheet: sheetConfig(),
        corner_relief: cornerReliefConfig(),
        tools: state.tools,
        material: el('material-select').value,
        ops_25d: ops25dConfig(),
        v_carve: adv.v_carve,
        chamfer: adv.chamfer,
        double_sided: adv.double_sided,
        surface_3d: adv.surface_3d,
        machine: el('machine-select').value
      });
      renderCamResult(res);
      switchView('output');
      setNotice(`Jalur CNC siap (${res.summary.total_operations} operasi, estimasi ${res.summary.estimated_minutes} menit).`, false);
    } catch (err) {
      setNotice(err.message, true);
    }
  }

  async function saveTools() {
    setNotice('Menyimpan pustaka mata pisau ke model…', false);
    try {
      const res = await callHost('save_tools', {
        tools: state.tools,
        material: el('material-select').value
      });
      state.tools = res.tools || state.tools;
      state.material = res.material || state.material;
      renderTools();
      setNotice('Pustaka mata pisau disimpan ke model.', false);
    } catch (err) {
      setNotice(err.message, true);
    }
  }

  async function exportDxf() {
    try {
      const content = (state.nestResult && state.nestResult.dxf_content) || (state.camResult && state.camResult.dxf_content);
      const res = await callHost('export_dxf', { dxf_content: content });
      if (!res.cancelled) setNotice(`Berkas DXF tersimpan: ${res.path}`, false);
    } catch (err) {
      setNotice(err.message, true);
    }
  }

  async function exportGcode() {
    try {
      const files = state.camResult ? state.camResult.gcode_files : [];
      const res = await callHost('export_gcode', { gcode_files: files });
      if (!res.cancelled && res.files) {
        setNotice(`${res.files.length} berkas kode mesin CNC berhasil disimpan.`, false);
      }
    } catch (err) {
      setNotice(err.message, true);
    }
  }

  function bindEvents() {
    document.querySelectorAll('[role="tab"]').forEach((tab) => {
      tab.addEventListener('click', () => switchView(tab.dataset.view));
    });
    el('scan-selection-btn').addEventListener('click', () => scanParts('selection'));
    el('scan-model-btn').addEventListener('click', () => scanParts('model'));
    el('primary-action').addEventListener('click', () => {
      const step = el('primary-action').dataset.step;
      if (step === 'scan') scanParts('auto');
      else if (step === 'nest') runNest();
      else if (step === 'cam') runGenerateCam();
      else if (step === 'export_gcode') exportGcode();
    });

    el('nest-btn').addEventListener('click', runNest);
    el('export-dxf-btn').addEventListener('click', exportDxf);
    el('save-tools-btn').addEventListener('click', saveTools);
    el('reset-tool-form-btn').addEventListener('click', resetToolForm);
    el('calc-25d-btn').addEventListener('click', runGenerateCam);
    el('calc-all-btn').addEventListener('click', runGenerateCam);
    el('save-gcode-btn').addEventListener('click', exportGcode);
    el('machine-select').addEventListener('change', () => {
      if (state.parts.length && state.camResult) runGenerateCam();
    });

    el('mode-path-btn').addEventListener('click', () => {
      state.camViewMode = 'paths';
      el('mode-path-btn').classList.add('active-chip');
      el('mode-sim-btn').classList.remove('active-chip');
      drawCamPreview();
    });
    el('mode-sim-btn').addEventListener('click', () => {
      state.camViewMode = 'sim';
      el('mode-sim-btn').classList.add('active-chip');
      el('mode-path-btn').classList.remove('active-chip');
      drawCamPreview();
    });

    el('preview-su-btn').addEventListener('click', async () => {
      try {
        const nextVisible = !state.previewVisible;
        await callHost('toggle_preview', {
          visible: nextVisible,
          toolpaths: state.camResult ? state.camResult.toolpaths : []
        });
        state.previewVisible = nextVisible;
        el('preview-su-btn').textContent = nextVisible ? 'Hapus pratinjau SketchUp' : 'Pratinjau di SketchUp';
        setNotice(nextVisible ? 'Pratinjau jalur pisau ditampilkan di SketchUp.' : 'Pratinjau jalur pisau dibersihkan.', false);
      } catch (err) {
        setNotice(err.message, true);
      }
    });

    el('tool-form').addEventListener('submit', (e) => {
      e.preventDefault();
      const id = el('tool-id').value || ('custom_' + Date.now());
      const item = {
        id,
        number: parseInt(el('tool-number').value, 10) || 1,
        name: el('tool-name').value.trim(),
        tool_type: el('tool-type').value,
        diameter_mm: Number(el('tool-dia').value),
        flutes: 2,
        v_angle_deg: Number(el('tool-vangle').value) || 0,
        pass_depth_mm: Number(el('tool-pass').value),
        stepover_pct: Number(el('tool-stepover').value) || 40,
        feed_rate_mm_min: Number(el('tool-feed').value),
        plunge_rate_mm_min: Number(el('tool-plunge').value),
        spindle_rpm: parseInt(el('tool-rpm').value, 10) || 15000
      };
      const idx = state.tools.findIndex((t) => t.id === id);
      if (idx >= 0) state.tools[idx] = item;
      else state.tools.push(item);
      renderTools();
      setNotice(`Mata pisau "${item.name}" diperbarui. Klik Simpan pustaka agar ikut tersimpan di model.`, false);
    });
  }

  async function init() {
    bindEvents();
    try {
      const ready = await callHost('panel_ready', {});
      if (ready.model_title) {
        el('model-label').textContent = ready.model_title;
        el('model-label').hidden = false;
      }
      if (ready.library) {
        state.tools = ready.library.tools || [];
        state.materials = ready.library.materials || [];
        state.material = ready.library.material || 'softwood';
        el('material-select').value = state.material;
        renderTools();
      }
      updatePrimaryAction();
    } catch (err) {
      setNotice(err.message, true);
    }
  }

  document.addEventListener('DOMContentLoaded', init);
})();
