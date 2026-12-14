// Build proposed changes from the current CAM result. No model writes or exports.
(function () {
  'use strict';

  const el = (id) => document.getElementById(id);
  const mm = (n) => Number(n).toLocaleString('id-ID', { maximumFractionDigits: 3 });
  const unique = (values) => Array.from(new Set(values));
  const names = (parts) => unique(parts.map((p) => p.name)).join(', ');

  function node(tag, text, className) {
    const item = document.createElement(tag);
    if (className) item.className = className;
    if (text) item.textContent = text;
    return item;
  }

  function row(title, description, code) {
    const item = node('div', '', 'review-row');
    if (code) item.dataset.code = code;
    const copy = node('div', '', 'review-copy');
    copy.append(node('strong', title), node('p', description));
    item.append(copy);
    el('review-items').append(item);
    return item;
  }

  function choice(item, id, text) {
    const label = node('label', '', 'review-choice');
    const input = node('input');
    input.type = 'checkbox';
    input.id = id;
    label.append(input, document.createTextNode(text));
    item.append(label);
    return input;
  }

  function inspect(item, text, callback) {
    const button = node('button', text, 'mini');
    button.type = 'button';
    button.addEventListener('click', callback);
    item.append(button);
  }

  // Limit the optional rectangle edit to an axis-aligned slot with one
  // short corner step. Never simplify arbitrary contours or round holes.
  function slot(ring) {
    if (!Array.isArray(ring) || ring.length !== 6) return null;
    const xs = ring.map(([x]) => x), ys = ring.map(([, y]) => y);
    const x = Math.min(...xs), y = Math.min(...ys);
    const w = Math.max(...xs) - x, h = Math.max(...ys) - y;
    if (Math.min(w, h) < 5) return null;
    const rect = [[x, y], [x+w, y], [x+w, y+h], [x, y+h]];
    const missing = rect.filter(([u, v]) => !ring.some(([a, b]) => Math.hypot(u-a, v-b) < 0.00001));
    if (missing.length !== 1) return null;
    const [u,v] = missing[0];
    const step = ring.filter(([a,b]) => !rect.some(([cx,cy]) => Math.hypot(cx-a, cy-b) < 0.00001));
    if (step.length !== 3 || !step.every(([a,b]) => Math.hypot(u-a,v-b) < 1.5)) return null;
    const dx = Math.max(...step.map(([a]) => Math.abs(a-u)));
    const dy = Math.max(...step.map(([,b]) => Math.abs(b-v)));
    if (dx > 1.01 || dy > 1.01 || !step.some(([a]) => a === u) || !step.some(([,b]) => b === v)) return null;
    return { rect, label: mm(w) + ' × ' + mm(h) + ' mm', step: mm(dx) + ' × ' + mm(dy) + ' mm' };
  }

  function editor(item, title, description) {
    const details = node('details', '', 'review-editor');
    details.append(node('summary', title), node('p', description));
    item.append(details);
    return details;
  }

  function addSlots(item, boards, holes, actions) {
    const slots = boards.flatMap((p) => holes[p.id].map((n) => ({
      id: p.id, index: n - 1, hole: slot(p.through_holes?.[n - 1])
    })));
    if (!slots.length || !slots.every((s) => s.hole)) return;
    const sizes = unique(slots.map((s) => s.hole.label));
    if (sizes.length !== 1) return;
    const details = editor(item, 'Tinjau perubahan bentuk slot',
      'Ukuran dasar ' + sizes[0] + ' sebelum coakan sudut. Menghapus undakan ' +
      unique(slots.map((s) => s.hole.step)).join(' atau ') +
      ' akan memperbesar lubang di sudut. Cocokkan dahulu dengan gambar sambungan.');
    const input = choice(details, 'review-slots', 'Saya setuju mengubah ' + slots.length + ' lubang menjadi slot persegi panjang di CAM');
    actions.push(() => input.checked ? { slots } : null);
  }

  function pairedRebate(p) {
    if (p.pockets.length !== 2) return null;
    const top = p.pockets.find((pk) => pk.side === 'top');
    const bottom = p.pockets.find((pk) => pk.side === 'bottom');
    if (!top || !bottom || top.depth_mm + bottom.depth_mm < p.thickness_mm ||
        top.points?.length !== 4 || bottom.points?.length !== 4 ||
        !top.points.every(([x,y]) => bottom.points.some(([a,b]) => Math.hypot(x-a,y-b) <= 0.001))) return null;
    return { id: p.id, thickness: p.thickness_mm, top: top.depth_mm, bottom: bottom.depth_mm };
  }

  // Two internal floors projected onto the same footprint can be the walls
  // of a passage through the narrow edges. Never turn those into face cuts.
  function edgeSection(p) {
    if (!p.outline?.length || p.pockets?.length !== 2) return null;
    const pair = pairedRebate(p);
    if (!pair) return null;
    const { thickness, top, bottom } = pair;
    const layers = [thickness - top, top + bottom - thickness, thickness - bottom];
    if (!layers.every((n) => n > 0.001)) return null;
    const ring = p.pockets.find((pk) => pk.side === 'top').points;
    const onSegment = ([x,y], [a,b], [c,d]) => {
      const dx = c-a, dy = d-b, length = Math.hypot(dx,dy);
      if (length <= 0.001) return false;
      const t = Math.max(0, Math.min(1, ((x-a)*dx + (y-b)*dy) / (length*length)));
      return Math.hypot(x-a-t*dx, y-b-t*dy) <= 0.001;
    };
    const atEdge = ring.map((point, i) => p.outline.some((a, j) => {
      const b = p.outline[(j+1) % p.outline.length];
      return onSegment(point,a,b) && onSegment(ring[(i+1)%4],a,b);
    }));
    return (atEdge[0] && atEdge[2]) || (atEdge[1] && atEdge[3]) ? layers : null;
  }

  function reviewEdges(parts, edges, nesting, separate) {
    clear();
    const count = (list) => list.reduce((sum, part) => sum + Number(part.qty ?? 1), 0);
    const n = count(edges), other = count(parts) - n;
    el('review-title').textContent = 'Lubang dari tepi terdeteksi pada ' + n + ' papan';
    const item = row(names(edges),
      'Bentuk ini menyerupai lubang dari tepi sempit. Pemotongan dari atas atau bawah akan membuka dinding kayu.');
    const copy = item.querySelector('.review-copy');
    const groups = new Map();
    edges.forEach((p) => {
      const layers = edgeSection(p);
      if (!layers) return;
      const label = layers.map(mm).join('|');
      if (!groups.has(label)) groups.set(label, []);
      groups.get(label).push(p);
    });
    groups.forEach((boards, label) => {
      if (groups.size > 1) copy.append(node('strong', names(boards)));
      const section = node('div', '', 'edge-section');
      label.split('|').forEach((size, i) => {
        const cell = node('span', i === 1 ? 'Lubang' : 'Kayu');
        cell.append(node('b', size + ' mm'));
        section.append(cell);
      });
      copy.append(section);
    });
    el('review-hint').textContent = other ?
      'Papan yang dipisahkan tidak masuk CAM maupun DXF. Model tetap utuh.' :
      'Semua papan ini perlu ditangani terpisah. Pindai pilihan lain untuk melanjutkan.';
    const button = el('review-apply');
    button.hidden = !other;
    button.disabled = !other;
    button.textContent = 'Pisahkan ' + n + ' papan & ' + (nesting ? 'tata ' : 'hitung ') + other + ' lainnya';
    button.onclick = other ? separate : null;
    open();
  }

  function addDepths(item, boards, actions) {
    if (boards.some(edgeSection)) return;
    const pairs = boards.map(pairedRebate).filter(Boolean);
    if (!pairs.length || pairs.length !== boards.length) return;
    const { thickness, top, bottom } = pairs[0];
    if (!pairs.every((p) => p.thickness === thickness && p.top === top && p.bottom === bottom)) return;
    const details = editor(item, 'Masukkan kedalaman sesuai gambar kerja',
      'Tebal ' + mm(thickness) + ' mm. Saat ini atas ' + mm(top) + ' mm dan bawah ' + mm(bottom) +
      ' mm. Gunakan hanya untuk dua coakan buntu. Jika seharusnya tembus, perbaiki model dan pindai ulang.');
    const fields = node('div', '', 'review-depths');
    const depth = (side, name) => {
      const label = node('label', name + ' (mm)');
      const input = node('input');
      input.type = 'number';
      input.id = 'review-' + side;
      input.min = '0.001';
      input.max = String(thickness);
      input.step = '0.001';
      label.append(input);
      fields.append(label);
      return input;
    };
    const upper = depth('top', 'Atas'), lower = depth('bottom', 'Bawah');
    const left = node('strong', 'Isi kedua ukuran.');
    left.setAttribute('aria-live', 'polite');
    fields.append(left);
    details.append(fields);
    const confirm = choice(details, 'review-depths', 'Gunakan ukuran ini pada ' + pairs.length + ' papan di CAM');
    confirm.disabled = true;
    fields.oninput = () => {
      confirm.checked = false;
      const rest = thickness - upper.valueAsNumber - lower.valueAsNumber;
      confirm.disabled = !upper.validity.valid || !lower.validity.valid || !(rest > 0.05);
      left.textContent = !Number.isFinite(rest) ? 'Isi kedua ukuran.' :
        confirm.disabled ? 'Periksa ukuran dan sisa bahan.' : 'Sisa bahan ' + mm(rest) + ' mm';
    };
    actions.push(() => confirm.checked && !confirm.disabled ? {
      depths: { ids: pairs.map((p) => p.id), top: upper.valueAsNumber, bottom: lower.valueAsNumber }
    } : null);
  }

  function open() {
    el('cam-review').hidden = false;
    el('review-title').focus({ preventScroll: true });
    el('cam-review').scrollIntoView({ block: 'nearest' });
  }

  function clear() {
    el('cam-review').hidden = true;
    el('review-items').replaceChildren();
    el('review-apply').onclick = null;
    el('review-apply').textContent = 'Terapkan & hitung ulang';
    el('review-apply').hidden = false;
    el('review-apply').disabled = true;
    const safeBtn = el('review-safe-all');
    if (safeBtn) {
      safeBtn.hidden = true;
      safeBtn.disabled = true;
      safeBtn.onclick = null;
    }
    el('review-items').onchange = null;
    el('review-items').oninput = null;
    document.querySelectorAll('.review-feature').forEach((info) => info.remove());
    document.querySelectorAll('.review-affected').forEach((tr) => tr.classList.remove('review-affected'));
  }

  function render(result, state, navigate, apply) {
    if (state && typeof state === 'object') {
      const active = document.activeElement;
      const reviewEl = el('cam-review');
      if (active && active !== document.body && (!reviewEl || !reviewEl.contains(active))) {
        state.reviewTrigger = active;
      }
    }
    clear();
    const errors = result.safety_checks.filter((c) => c.level === 'error');
    const has = (code) => errors.some((e) => e.code === code);
    const review = result.review || {};
    const actions = [];
    const handled = new Set();
    el('review-title').textContent = 'Ekspor ditahan · ' + errors.length + ' masalah';
    if (has('two_sided_required')) {
      const item = row('Ada pengerjaan di sisi bawah', 'Periksa arah balik dan pasak posisi sebelum memakai hasil dua sisi.');
      const input = choice(item, 'review-flip', 'Aktifkan dua sisi');
      actions.push(() => input.checked ? { flip: true } : null);
      handled.add('two_sided_required');
    }
    if (has('pin_tool_unavailable')) {
      const options = (review.pin_drills || []).map((id) => state.tools.find((t) => t.id === id && t.tool_type === 'drill')).filter(Boolean);
      const item = row('Pasak Ø' + mm(el('ds-pin-dia').value) + ' mm tidak cocok dengan alat aktif',
        options.length ? 'Pilih hanya jika diameter pasak dan mata bor fisik sesuai. Semua lembar akan dihitung ulang.' :
          'Tambahkan bor dengan diameter dan jangkauan yang sesuai di pustaka pisau.');
      if (options.length) {
        const select = node('select');
        select.id = 'review-pin';
        select.setAttribute('aria-label', 'Pasak dan mata bor yang tersedia');
        select.add(new Option('Pertahankan ukuran', ''));
        options.forEach((t) => select.add(new Option('Pasak Ø' + mm(t.diameter_mm) + ' mm · Bor T' + t.number, t.id)));
        item.append(select);
        actions.push(() => {
          const tool = options.find((t) => t.id === select.value);
          return tool ? { pin: tool.diameter_mm } : null;
        });
      } else inspect(item, 'Buka pustaka', () => navigate('tools'));
      handled.add('pin_tool_unavailable');
    }
    const tabs = review.tab_options || {};
    const affected = state.parts.filter((p) => Object.prototype.hasOwnProperty.call(tabs, p.id));
    const unaffected = state.parts.filter((p) => !Object.prototype.hasOwnProperty.call(tabs, p.id));
    const suppressed = new Set();
    if (affected.length && has('profile_path_unavailable')) {
      const rows = unique(affected.map((p) => p.name + ' → ' + tabs[p.id] + ' tab'));
      const item = row('Jumlah tab tidak muat pada ' + affected.length + ' papan', rows.join(' · ') +
        '. Papan lain tetap. Periksa kekuatan penahan sebelum pemotongan.');
      const input = choice(item, 'review-tabs', 'Terapkan tab khusus');
      actions.push(() => input.checked ? { tabs } : null);
      const affectedIds = new Set(affected.map((p) => p.id));
      const boundaryMatch = (msg, token) => {
        const clean = String(token || '').trim();
        if (!clean) return false;
        const escaped = clean.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
        return new RegExp('(?:^|[^a-z0-9_])' + escaped + '(?=$|[^a-z0-9_])', 'i').test(String(msg || ''));
      };
      const matchesPartExact = (err, part) => boundaryMatch(err.message, part.name) || boundaryMatch(err.message, part.id);
      errors.filter((e) => e.code === 'profile_path_unavailable').forEach((e) => {
        if (e.part_id) {
          if (affectedIds.has(e.part_id)) suppressed.add(e);
        } else if (affected.some((p) => matchesPartExact(e, p)) && !unaffected.some((p) => matchesPartExact(e, p))) {
          suppressed.add(e);
        }
      });
    }
    const surfaces = state.parts.filter((p) => p.surface_triangles?.length);
    if (has('empty_operation') && el('s3d-enabled').checked && surfaces.length &&
        errors.filter((e) => e.code === 'empty_operation').every((e) => /3D/i.test(e.message))) {
      const item = row('Ukiran 3D tidak menghasilkan potongan',
        'Jika yang dibutuhkan hanya jalur 2,5D, lewati seluruh relief 3D pada ' + names(surfaces) + '. Bentuk relief tidak akan dibuat.');
      const input = choice(item, 'review-surface', 'Lewati ukiran 3D');
      actions.push(() => input.checked ? { skipSurface: true } : null);
      handled.add('empty_operation');
    }
    const holes = review.blocked_holes || {};
    const boards = state.parts.filter((p) => Object.prototype.hasOwnProperty.call(holes, p.id));
    if (boards.length) {
      const count = boards.reduce((total, p) => total + holes[p.id].length, 0);
      const item = row(count + ' lubang tembus belum bisa dipotong', names(boards) +
        '. Periksa bentuk lubang dan diameter pisau. Ukuran sambungan tidak diubah otomatis.');
      inspect(item, 'Lihat lubang', () => navigate('parts', boards, holes));
      addSlots(item, boards, holes, actions);
      handled.add('hole_path_unavailable');
      handled.add('hole_smaller_than_bit');
    }
    if (has('opposing_blind_cuts')) {
      const maxPocketDepth = (p, side) => Math.max(0, ...(p.pockets || [])
        .filter((pk) => pk && pk.side === side && Number.isFinite(Number(pk.depth_mm)))
        .map((pk) => Number(pk.depth_mm)));
      const both = state.parts.filter((p) => {
        const pockets = p.pockets || [];
        if (!pockets.some((pk) => pk && pk.side === 'top') || !pockets.some((pk) => pk && pk.side === 'bottom')) {
          return false;
        }
        const thickness = Number(p.thickness_mm);
        if (!Number.isFinite(thickness) || thickness <= 0) return true;
        return maxPocketDepth(p, 'top') + maxPocketDepth(p, 'bottom') >= thickness - 0.05;
      });
      const oppMessages = unique(errors.filter((e) => e.code === 'opposing_blind_cuts').map((e) => e.message).filter(Boolean));
      const item = row('Coakan atas dan bawah bertemu', (both.length ? 'Periksa ' + names(both) + '. ' : '') +
        oppMessages.join(' · '));
      inspect(item, 'Periksa papan', () => navigate('parts', both));
      addDepths(item, both, actions);
      handled.add('opposing_blind_cuts');
    }
    const seenDetails = new Set();
    errors.filter((e) => !handled.has(e.code) && !suppressed.has(e)).forEach((e) => {
      const dedupeKey = `${e.code || ''}|${e.message || ''}`;
      if (seenDetails.has(dedupeKey)) return;
      seenDetails.add(dedupeKey);
      if (window.SketBeginner && typeof window.SketBeginner.translateSafetyCheck === 'function') {
        const info = window.SketBeginner.translateSafetyCheck(e);
        const dupRaw = info.rawMessage && info.explanation === info.rawMessage;
        const desc = dupRaw
          ? (info.actionHint || 'Perlihatkan bagian Detail Teknis kepada operator PT.')
          : (info.actionHint ? `${info.explanation} Saran: ${info.actionHint}` : info.explanation);
        const item = row(info.title, desc, e.code);
        if (info.rawMessage) {
          const details = node('details', '', 'review-tech');
          details.append(node('summary', 'Detail teknis untuk operator PT'), node('p', info.rawMessage));
          item.querySelector('.review-copy').append(details);
        }
      } else {
        row('Perlu diperiksa', e.message || e.code, e.code);
      }
    });

    const selected = () => actions.map((fn) => fn()).filter(Boolean);
    const update = () => {
      el('review-apply').disabled = !selected().length || state.busy;
    };
    const safeBtn = el('review-safe-all');
    if (safeBtn) {
      // Strictly scope safe auto-tick to non-destructive tab reductions only.
      const hasSafeTab = Boolean(el('review-tabs'));
      safeBtn.hidden = !hasSafeTab;
      safeBtn.disabled = !hasSafeTab;
      safeBtn.onclick = hasSafeTab ? () => {
        if (state.busy) return;
        const tabBox = el('review-tabs');
        if (tabBox) {
          tabBox.checked = true;
          update();
        }
      } : null;
    }
    el('review-items').onchange = update;
    el('review-items').oninput = update;
    el('review-apply').hidden = !actions.length;
    el('review-hint').textContent = actions.length ?
      'Hanya pilihan yang ditandai akan diterapkan. Model SketchUp tetap utuh.' :
      'Periksa geometri di SketchUp, lalu pindai ulang. Ekspor tetap terkunci.';
    el('review-apply').onclick = () => {
      const changes = selected();
      if (!state.busy && changes.length) apply(Object.assign({}, ...changes));
    };
    open();
  }

  window.SketCamReview = { render, clear, open, edgeSection, reviewEdges };
})();
