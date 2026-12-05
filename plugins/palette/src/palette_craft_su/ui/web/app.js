'use strict';

const ROLES = [
  { key: 'primary', label: '60% Utama', short: '60% Utama' },
  { key: 'secondary', label: '30% Sekunder', short: '30% Sek.' },
  { key: 'accent', label: '10% Aksen', short: '10% Aksen' },
  { key: 'detail', label: '4 / Detail', short: '4 / Detail' }
];

const ROLE_BADGES = {
  primary: '60%',
  secondary: '30%',
  accent: '10%',
  detail: 'Detail',
  backing: 'Backing',
  edging: 'Edging'
};

const selectionDot = document.getElementById('selection-dot');
const targetName = document.getElementById('target-name');
const selectionMessage = document.getElementById('selection-message');
const rolePreview = document.getElementById('role-preview');
const mappingDetails = document.getElementById('mapping-details');
const familyCountEl = document.getElementById('family-count');
const mappingModeSelect = document.getElementById('mapping-mode');
const optDetectSpecial = document.getElementById('opt-detect-special');
const familyMappingList = document.getElementById('family-mapping-list');
const slotStrip = document.getElementById('slot-strip');
const btnRotateSlots = document.getElementById('btn-rotate-slots');
const activeSlotLabel = document.getElementById('active-slot-label');

const form = document.getElementById('color-form');
const modeButtons = form.querySelectorAll('[data-view]');
const editor = document.querySelector('.editor-scroll');
const panels = {
  catalog: document.getElementById('catalog-view'),
  generator: document.getElementById('generator-view'),
  production: document.getElementById('production-view'),
  preview: document.getElementById('preview-view')
};

const catalogHint = document.getElementById('catalog-hint');
const presetGrid = document.getElementById('preset-grid');
const customPresetName = document.getElementById('custom-preset-name');
const saveCustomBtn = document.getElementById('save-custom-btn');

const baseColorInput = document.getElementById('base-color');
const colorValue = document.getElementById('color-value');
const harmonyScheme = document.getElementById('harmony-scheme');
const btnHarmony = document.getElementById('btn-harmony');
const smartStyle = document.getElementById('smart-style');
const btnSmartRandom = document.getElementById('btn-smart-random');
const warmthSlider = document.getElementById('warmth-slider');
const warmthValue = document.getElementById('warmth-value');
const toneSlider = document.getElementById('tone-slider');
const toneValue = document.getElementById('tone-value');
const btnResetNuance = document.getElementById('btn-reset-nuance');
const moodboardInput = document.getElementById('moodboard-input');
const mbRescanBtn = document.getElementById('mb-rescan');
const mbIgnorePale = document.getElementById('mb-ignore-pale');
const mbModeSelect = document.getElementById('mb-mode');
const moodboardStage = document.getElementById('moodboard-stage');
const moodboardCanvas = document.getElementById('moodboard-canvas');
const mbRoiStatus = document.getElementById('mb-roi-status');
const moodboardCandidates = document.getElementById('moodboard-candidates');
const moodboardMatches = document.getElementById('moodboard-matches');
const snapshotList = document.getElementById('snapshot-list');

const optAutoGrain = document.getElementById('opt-auto-grain');
const optUvJitter = document.getElementById('opt-uv-jitter');
const optContinuousGrain = document.getElementById('opt-continuous-grain');
const genTexPattern = document.getElementById('gen-tex-pattern');
const btnGenTexture = document.getElementById('btn-gen-texture');
const prodFilterBar = document.getElementById('prod-filter-bar');
const productionList = document.getElementById('production-list');
const interiorHexInput = document.getElementById('interior-hex');
const edgingHexInput = document.getElementById('edging-hex');
const renderFinishSelect = document.getElementById('render-finish');
const btnExportPng = document.getElementById('btn-export-png');
const btnExportHtml = document.getElementById('btn-export-html');
const btnPurgeUnused = document.getElementById('btn-purge-unused');

const kelvinSelect = document.getElementById('kelvin-select');
const grayscaleToggle = document.getElementById('grayscale-toggle');
const wallColorInput = document.getElementById('wall-color');
const floorColorInput = document.getElementById('floor-color');
const previewStage = document.getElementById('preview-stage');

const applyPaletteBtn = document.getElementById('apply-palette');
const applyColorBtn = document.getElementById('apply-color');
const resultEl = document.getElementById('result');

const messages = {
  disconnected: 'Buka panel melalui menu Extensions di SketchUp.',
  no_model: 'Buka sebuah model di SketchUp.',
  selection_required: 'Pilih satu atau beberapa grup/komponen.',
  locked: 'Buka kunci objek untuk menerapkan warna.',
  edit_context: 'Keluar dari mode edit grup untuk menerapkan warna.',
  ready: 'Siap diberi warna'
};

let selection = { status: 'disconnected', target: null, targets: [] };
let pending = false;
let view = 'catalog';
let activeRole = 'primary';
let singleHex = null;
let nuanceAnchorColors = null;
let builtInPresets = [];
let customPresets = [];
let productionCatalog = { categories: [], templates: [] };
let activeProdCategory = 'Semua';
let currentSnapshots = [];
let moodboardState = null;
let moodboardDrag = null;
let mappingOptions = { mode: 'smart', detect_special: true, family_overrides: {} };

const slots = {
  primary: { hex: '#F8CFAF', locked: false, texturePath: '', filename: '', sizeMm: 0, autoTint: false, meta: {} },
  secondary: { hex: '#77B09F', locked: false, texturePath: '', filename: '', sizeMm: 0, autoTint: false, meta: {} },
  accent: { hex: '#709078', locked: false, texturePath: '', filename: '', sizeMm: 0, autoTint: false, meta: {} },
  detail: { hex: '#58784F', locked: false, texturePath: '', filename: '', sizeMm: 0, autoTint: false, meta: {} }
};

function callBridge(name, ...args) {
  if (window.sketchup && typeof window.sketchup[name] === 'function') {
    window.sketchup[name](...args);
    return true;
  }
  return false;
}

function showResult(ok, message) {
  resultEl.classList.toggle('is-error', !ok);
  resultEl.textContent = message;
  resultEl.hidden = false;
}

function updateButtons() {
  const ready = selection.status === 'ready';
  applyPaletteBtn.disabled = pending || !ready;
  applyColorBtn.disabled = pending || !ready || !draftSingleColor();
  applyPaletteBtn.textContent = pending ? 'Menerapkan…' : 'Terapkan 1 Palet';
  applyColorBtn.textContent = pending ? 'Menunggu…' : 'Terapkan 1 Warna';
}

function draftSingleColor() {
  if (singleHex) return singleHex;
  if (view === 'generator') return baseColorInput.value;
  return slots[activeRole].hex;
}

function syncBaseColor(hex) {
  baseColorInput.value = hex.toLowerCase();
  colorValue.value = hex.toUpperCase();
}

function changeView(next) {
  if (view === next) return;

  view = next;
  Object.keys(panels).forEach((key) => {
    panels[key].hidden = key !== view;
  });
  modeButtons.forEach((button) => {
    const active = button.dataset.view === view;
    button.setAttribute('aria-pressed', String(active));
    button.setAttribute('aria-selected', String(active));
  });
  editor.scrollTop = 0;
  resultEl.hidden = true;
  updateButtons();
}

function swatchInk(hex) {
  const channels = hex.slice(1).match(/../g).map((part) => {
    const value = parseInt(part, 16) / 255;
    return value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4);
  });
  const [red, green, blue] = channels;
  const luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue;
  return luminance > 0.179 ? '#000' : '#fff';
}

function currentSlotColorsArray() {
  return ROLES.map((r) => slots[r.key].hex.toUpperCase());
}

function currentLocksMap() {
  const locks = {};
  ROLES.forEach((r) => {
    locks[r.key] = slots[r.key].locked;
  });
  return locks;
}

function applyColorsToUnlockedSlots(colors) {
  if (!Array.isArray(colors) || colors.length !== 4) return;
  ROLES.forEach((r, idx) => {
    if (!slots[r.key].locked && /^#[0-9a-f]{6}$/i.test(colors[idx])) {
      slots[r.key].hex = colors[idx].toUpperCase();
    }
  });
  renderSlotStrip();
  updatePreview();
  renderMoodboardMatches();
}

function loadPresetIntoSlots(colors) {
  nuanceAnchorColors = null;
  warmthSlider.value = '0';
  toneSlider.value = '0';
  warmthValue.value = '0';
  toneValue.value = '0';
  applyColorsToUnlockedSlots(colors);
  singleHex = slots[activeRole].hex;
  syncBaseColor(singleHex);
  updateButtons();
}

function swapSlotWithNext(roleKey) {
  const idx = ROLES.findIndex((r) => r.key === roleKey);
  const nextIdx = (idx + 1) % ROLES.length;
  const nextKey = ROLES[nextIdx].key;
  const tmp = { ...slots[roleKey] };
  slots[roleKey] = { ...slots[nextKey] };
  slots[nextKey] = tmp;
  nuanceAnchorColors = null;
  renderSlotStrip();
  updatePreview();
  renderMoodboardMatches();
}

function renderSlotStrip() {
  slotStrip.textContent = '';
  const activeDef = ROLES.find((r) => r.key === activeRole) || ROLES[0];
  activeSlotLabel.textContent = activeDef.short;

  ROLES.forEach((role) => {
    const data = slots[role.key];
    const card = document.createElement('div');
    card.className = 'slot-card' + (activeRole === role.key ? ' is-active' : '');

    const roleBtn = document.createElement('button');
    roleBtn.type = 'button';
    roleBtn.className = 'slot-role-btn';
    roleBtn.textContent = role.short;
    roleBtn.title = 'Pilih slot ' + role.label;
    roleBtn.addEventListener('click', () => {
      activeRole = role.key;
      singleHex = data.hex;
      syncBaseColor(data.hex);
      renderSlotStrip();
      renderMoodboardMatches();
      updateButtons();
    });

    const colorInput = document.createElement('input');
    colorInput.type = 'color';
    colorInput.className = 'slot-color-input';
    colorInput.value = data.hex.toLowerCase();
    colorInput.setAttribute('aria-label', 'Warna ' + role.label);
    colorInput.addEventListener('input', () => {
      data.hex = colorInput.value.toUpperCase();
      activeRole = role.key;
      singleHex = data.hex;
      syncBaseColor(data.hex);
      hexEl.textContent = data.hex;
      nuanceAnchorColors = null;
      updatePreview();
      renderMoodboardMatches();
      updateButtons();
    });

    const hexEl = document.createElement('div');
    hexEl.className = 'slot-hex';
    hexEl.textContent = data.hex.toUpperCase();

    const actions = document.createElement('div');
    actions.className = 'slot-actions';

    const lockBtn = document.createElement('button');
    lockBtn.type = 'button';
    lockBtn.className = 'slot-mini-btn slot-lock-btn';
    lockBtn.setAttribute('aria-pressed', String(data.locked));
    lockBtn.textContent = 'Kunci';
    lockBtn.setAttribute('aria-label', (data.locked ? 'Buka kunci ' : 'Kunci ') + role.label);
    lockBtn.addEventListener('click', () => {
      data.locked = !data.locked;
      renderSlotStrip();
    });

    const swapBtn = document.createElement('button');
    swapBtn.type = 'button';
    swapBtn.className = 'slot-mini-btn slot-swap-btn';
    swapBtn.textContent = '⇄';
    swapBtn.title = 'Tukar dengan slot berikutnya';
    swapBtn.setAttribute('aria-label', 'Tukar ' + role.label);
    swapBtn.addEventListener('click', () => swapSlotWithNext(role.key));

    const texBtn = document.createElement('button');
    texBtn.type = 'button';
    texBtn.className = 'slot-mini-btn';
    texBtn.textContent = data.texturePath ? 'Ganti' : 'Tekstur';
    texBtn.title = 'Pilih file JPG/PNG/SKM';
    texBtn.addEventListener('click', () => {
      callBridge('pick_texture', role.key);
    });

    actions.append(lockBtn, swapBtn);
    card.append(roleBtn, colorInput, hexEl, actions, texBtn);

    if (data.texturePath) {
      const texRow = document.createElement('div');
      texRow.className = 'slot-tex-meta';
      const texName = document.createElement('span');
      texName.className = 'slot-tex-name';
      texName.textContent = data.filename || data.texturePath;
      texName.title = data.texturePath;

      const tintLabel = document.createElement('label');
      tintLabel.className = 'toggle-inline';
      const tintCb = document.createElement('input');
      tintCb.type = 'checkbox';
      tintCb.checked = data.autoTint;
      tintCb.addEventListener('change', () => {
        data.autoTint = tintCb.checked;
      });
      tintLabel.append(tintCb, document.createTextNode('Tint'));

      const clearTex = document.createElement('button');
      clearTex.type = 'button';
      clearTex.className = 'btn-link';
      clearTex.textContent = '×';
      clearTex.title = 'Hapus tekstur';
      clearTex.addEventListener('click', () => {
        data.texturePath = '';
        data.filename = '';
        data.autoTint = false;
        renderSlotStrip();
      });

      texRow.append(texName, tintLabel, clearTex);
      card.append(texRow);
    }

    slotStrip.append(card);
  });
}

function makeSwatch(presetName, hex) {
  const label = document.createElement('label');
  label.className = 'preset-swatch';

  const input = document.createElement('input');
  input.type = 'radio';
  input.name = 'preset-color';
  input.value = hex.toLowerCase();
  input.setAttribute('aria-label', presetName + ' ' + hex);

  const chip = document.createElement('span');
  chip.className = 'preset-chip';
  chip.textContent = hex;
  chip.style.backgroundColor = hex;
  chip.style.color = swatchInk(hex);
  label.append(input, chip);
  return label;
}

function makeCard(preset, custom) {
  const card = document.createElement('article');
  card.className = 'preset-card';

  const head = document.createElement('div');
  head.className = 'preset-card-head';

  const title = document.createElement('h2');
  title.textContent = preset.name;
  title.title = preset.name;

  const actions = document.createElement('div');
  actions.className = 'preset-card-actions';

  const loadBtn = document.createElement('button');
  loadBtn.type = 'button';
  loadBtn.className = 'preset-load-btn';
  loadBtn.textContent = 'Muat';
  loadBtn.setAttribute('aria-label', 'Muat palet ' + preset.name);
  loadBtn.addEventListener('click', () => {
    loadPresetIntoSlots(preset.colors);
    showResult(true, 'Palet "' + preset.name + '" dimuat ke 4 slot.');
  });
  actions.append(loadBtn);
  if (custom) {
    const delBtn = document.createElement('button');
    delBtn.type = 'button';
    delBtn.className = 'btn-link';
    delBtn.textContent = 'Hapus';
    delBtn.setAttribute('aria-label', 'Hapus palet ' + preset.name);
    delBtn.addEventListener('click', () => {
      callBridge('delete_custom_preset', preset.name);
    });
    actions.append(delBtn);
  }

  head.append(title, actions);
  card.append(head);
  preset.colors.forEach((hex) => card.append(makeSwatch(preset.name, hex)));
  return card;
}

function validPresets(presets) {
  return Array.isArray(presets) ? presets.filter((preset) => (
    preset && typeof preset.name === 'string' && preset.name.trim() &&
    Array.isArray(preset.colors) && preset.colors.length === 4 &&
    preset.colors.every((hex) => typeof hex === 'string' && /^#[0-9a-f]{6}$/i.test(hex))
  )) : [];
}

function renderPresetGrid() {
  presetGrid.textContent = '';
  customPresets.forEach((preset) => presetGrid.append(makeCard(preset, true)));
  builtInPresets.forEach((preset) => presetGrid.append(makeCard(preset, false)));
  const count = customPresets.length + builtInPresets.length;
  catalogHint.textContent = count
    ? 'Klik Muat untuk 4 slot, atau pilih 1 warna dari ' + count + ' palet.'
    : 'Katalog preset belum tersedia.';
}

function renderSnapshots(list) {
  snapshotList.textContent = '';
  const items = Array.isArray(list) && list.length === 5
    ? list
    : [1, 2, 3, 4, 5].map((s) => ({ slot: s, occupied: false, name: 'Slot ' + s, target_count: 0 }));

  items.forEach((snap) => {
    const row = document.createElement('div');
    row.className = 'snapshot-row';

    const meta = document.createElement('span');
    meta.className = 'snapshot-meta';
    meta.textContent = snap.occupied
      ? 'Slot ' + snap.slot + ' · ' + snap.target_count + ' target'
      : 'Slot ' + snap.slot + ' · Kosong';

    const saveBtn = document.createElement('button');
    saveBtn.type = 'button';
    saveBtn.className = 'btn-small';
    saveBtn.textContent = 'Simpan';
    saveBtn.disabled = selection.status !== 'ready' && selection.status !== 'locked';
    saveBtn.addEventListener('click', () => {
      callBridge('snapshot_action', 'save', snap.slot, {
        name: 'Snapshot ' + snap.slot,
        palette: currentSlotColorsArray()
      });
    });

    const restoreBtn = document.createElement('button');
    restoreBtn.type = 'button';
    restoreBtn.className = 'btn-small';
    restoreBtn.textContent = 'Terapkan';
    restoreBtn.disabled = !snap.occupied;
    restoreBtn.addEventListener('click', () => {
      callBridge('snapshot_action', 'restore', snap.slot, {});
    });

    const delBtn = document.createElement('button');
    delBtn.type = 'button';
    delBtn.className = 'btn-link';
    delBtn.textContent = 'Hapus';
    delBtn.disabled = !snap.occupied;
    delBtn.addEventListener('click', () => {
      callBridge('snapshot_action', 'delete', snap.slot, {});
    });

    row.append(meta, saveBtn, restoreBtn, delBtn);
    snapshotList.append(row);
  });
}

function applyTemplateToActiveSlot(item) {
  slots[activeRole].hex = item.hex.toUpperCase();
  slots[activeRole].meta = {
    bom_code: item.code,
    category: item.category,
    price_tier: item.price_tier,
    edging_code: item.edging_code,
    render_finish: item.render_finish || renderFinishSelect.value
  };
  if (item.backing_hex) interiorHexInput.value = item.backing_hex.toLowerCase();
  if (item.edging_hex) edgingHexInput.value = item.edging_hex.toLowerCase();
  if (item.render_finish) renderFinishSelect.value = item.render_finish;
  singleHex = slots[activeRole].hex;
  syncBaseColor(singleHex);
  renderSlotStrip();
  updatePreview();
  renderMoodboardMatches();
  updateButtons();
  showResult(true, item.name + ' dipasang ke slot ' + activeRole + '.');
}

function renderProductionCatalog() {
  const categories = ['Semua'].concat(Array.isArray(productionCatalog.categories) ? productionCatalog.categories : []);
  prodFilterBar.textContent = '';
  categories.forEach((cat) => {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'filter-chip';
    btn.textContent = cat;
    btn.setAttribute('aria-pressed', String(activeProdCategory === cat));
    btn.addEventListener('click', () => {
      activeProdCategory = cat;
      renderProductionCatalog();
    });
    prodFilterBar.append(btn);
  });

  productionList.textContent = '';
  const templates = Array.isArray(productionCatalog.templates) ? productionCatalog.templates : [];
  const filtered = activeProdCategory === 'Semua'
    ? templates
    : templates.filter((item) => item.category === activeProdCategory);

  filtered.forEach((item) => {
    const row = document.createElement('div');
    row.className = 'prod-item';

    const swatch = document.createElement('span');
    swatch.className = 'prod-swatch';
    swatch.style.backgroundColor = item.hex;

    const info = document.createElement('div');
    info.className = 'prod-info';
    const title = document.createElement('div');
    title.className = 'prod-title';
    title.textContent = item.name;
    const sub = document.createElement('div');
    sub.className = 'prod-sub';
    sub.textContent = item.code + ' · ' + item.price_tier + ' · Edging ' + item.edging_code;
    info.append(title, sub);

    const applyBtn = document.createElement('button');
    applyBtn.type = 'button';
    applyBtn.className = 'btn-small';
    applyBtn.textContent = 'Pakai';
    applyBtn.addEventListener('click', () => applyTemplateToActiveSlot(item));

    row.append(swatch, info, applyBtn);
    productionList.append(row);
  });
}

function updatePreview() {
  const setFill = (id, hex) => {
    const el = document.getElementById(id);
    if (el) el.setAttribute('fill', hex);
  };
  setFill('pv-wall', wallColorInput.value);
  setFill('pv-floor', floorColorInput.value);
  setFill('pv-primary', slots.primary.hex);
  setFill('pv-secondary-l', slots.secondary.hex);
  setFill('pv-secondary-r', slots.secondary.hex);
  setFill('pv-accent-l', slots.accent.hex);
  setFill('pv-accent-r', slots.accent.hex);
  setFill('pv-leg-l', slots.accent.hex);
  setFill('pv-leg-r', slots.accent.hex);
  setFill('pv-detail-shelf', slots.detail.hex);
  setFill('pv-backing', interiorHexInput.value);
  setFill('pv-edging-l', edgingHexInput.value);
  setFill('pv-edging-r', edgingHexInput.value);
  previewStage.dataset.kelvin = kelvinSelect.value;
  previewStage.classList.toggle('is-grayscale', grayscaleToggle.checked);
}

function applyHexToActiveSlot(hex, message) {
  if (slots[activeRole].locked) {
    showResult(false, 'Slot aktif terkunci. Buka kunci atau pilih slot lain.');
    return false;
  }
  const clean = hex.toUpperCase();
  slots[activeRole].hex = clean;
  slots[activeRole].meta = {};
  singleHex = clean;
  syncBaseColor(clean);
  nuanceAnchorColors = null;
  renderSlotStrip();
  updatePreview();
  renderMoodboardMatches();
  updateButtons();
  if (message) showResult(true, message);
  return true;
}

function renderMoodboardPreview(dragNormBox) {
  if (!moodboardState || !moodboardCanvas) return;
  const ctx = moodboardCanvas.getContext('2d');
  if (!ctx) return;

  const cw = moodboardCanvas.width;
  const ch = moodboardCanvas.height;
  ctx.clearRect(0, 0, cw, ch);
  ctx.drawImage(moodboardState.workCanvas, 0, 0, cw, ch);

  const box = dragNormBox || moodboardState.roiNormBox;
  if (box) {
    const rx = Math.round(box.x * cw);
    const ry = Math.round(box.y * ch);
    const rw = Math.max(8, Math.round(box.w * cw));
    const rh = Math.max(8, Math.round(box.h * ch));
    ctx.save();
    ctx.strokeStyle = '#ffffff';
    ctx.lineWidth = 3;
    ctx.strokeRect(rx, ry, rw, rh);
    ctx.strokeStyle = '#184ea5';
    ctx.lineWidth = 1.5;
    ctx.strokeRect(rx, ry, rw, rh);
    ctx.restore();
  }
}

function renderMoodboardCandidates(candidates) {
  if (!moodboardCandidates) return;
  moodboardCandidates.textContent = '';
  if (!Array.isArray(candidates) || candidates.length === 0) {
    moodboardCandidates.hidden = true;
    return;
  }

  candidates.forEach((item) => {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'mb-chip';
    btn.textContent = item.hex;
    btn.style.backgroundColor = item.hex;
    btn.style.color = swatchInk(item.hex);
    btn.title = 'Masukkan ' + item.hex + ' ke slot aktif';
    btn.addEventListener('click', () => {
      applyHexToActiveSlot(item.hex, 'Warna ' + item.hex + ' dipasang ke slot ' + activeRole + '.');
    });
    moodboardCandidates.append(btn);
  });
  moodboardCandidates.hidden = false;
}

function renderMoodboardMatches() {
  if (!moodboardMatches) return;
  if (!moodboardState || !window.PaletteColorScience || !Array.isArray(productionCatalog.templates) || productionCatalog.templates.length === 0) {
    moodboardMatches.hidden = true;
    moodboardMatches.textContent = '';
    return;
  }

  const activeDef = ROLES.find((r) => r.key === activeRole) || ROLES[0];
  const activeHex = slots[activeRole].hex;
  const matches = window.PaletteColorScience.matchNearestTemplates(activeHex, productionCatalog.templates, 3);
  if (matches.length === 0) {
    moodboardMatches.hidden = true;
    moodboardMatches.textContent = '';
    return;
  }

  moodboardMatches.textContent = '';
  const head = document.createElement('div');
  head.className = 'mb-match-head';
  head.textContent = 'Bahan Bengkel Mirip (' + activeDef.short + ' · ' + activeHex + ')';

  const list = document.createElement('div');
  list.className = 'mb-match-list';
  matches.forEach((entry) => {
    const tpl = entry.template;
    const row = document.createElement('div');
    row.className = 'mb-match-item';

    const swatch = document.createElement('span');
    swatch.className = 'mb-match-swatch';
    swatch.style.backgroundColor = tpl.hex;

    const info = document.createElement('div');
    info.className = 'mb-match-info';
    const title = document.createElement('div');
    title.className = 'mb-match-title';
    title.textContent = tpl.name;
    const sub = document.createElement('div');
    sub.className = 'mb-match-sub';
    sub.textContent = tpl.code + ' · ΔE00 ' + entry.deltaE.toFixed(1) + ' · ' + tpl.category;
    info.append(title, sub);

    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'btn-small';
    btn.textContent = 'Pakai';
    btn.addEventListener('click', () => applyTemplateToActiveSlot(tpl));

    row.append(swatch, info, btn);
    list.append(row);
  });

  moodboardMatches.append(head, list);
  moodboardMatches.hidden = false;
}

function runMoodboardExtraction() {
  if (!moodboardState || !window.PaletteColorScience) return;

  const result = window.PaletteColorScience.extractMoodboardPalette(moodboardState.workData, {
    ignorePale: mbIgnorePale ? mbIgnorePale.checked : true,
    mode: mbModeSelect ? mbModeSelect.value : 'vibrant',
    maxCandidates: 8
  });

  renderMoodboardCandidates(result.candidates);
  if (result.top4.length === 4) {
    nuanceAnchorColors = null;
    applyColorsToUnlockedSlots(result.top4);
    singleHex = slots[activeRole].hex;
    syncBaseColor(singleHex);
    updateButtons();
    mbRoiStatus.textContent = 'Terbaca ' + result.candidates.length + ' kandidat warna. Klik titik atau tarik kotak di foto untuk koreksi.';
    showResult(true, result.candidates.length + ' warna diekstrak ke palet & kandidat.');
  } else {
    renderMoodboardMatches();
    showResult(false, 'Gambar moodboard tidak memiliki cukup sampel warna.');
  }
}

function sampleMoodboardAt(normX, normY, normW, normH) {
  if (!moodboardState || !window.PaletteColorScience) return;
  const ww = moodboardState.workW;
  const wh = moodboardState.workH;
  const px = normX * ww;
  const py = normY * wh;
  const pw = normW * ww;
  const ph = normH * wh;

  const sampled = window.PaletteColorScience.sampleCleanRoiColor(moodboardState.workData.data, ww, wh, px, py, pw, ph);
  if (!sampled) return;

  const markerW = pw <= 1 && ph <= 1 ? 9 / ww : normW;
  const markerH = pw <= 1 && ph <= 1 ? 9 / wh : normH;
  const markerX = pw <= 1 && ph <= 1 ? Math.max(0, normX - markerW / 2) : normX;
  const markerY = pw <= 1 && ph <= 1 ? Math.max(0, normY - markerH / 2) : normY;
  moodboardState.roiNormBox = { x: markerX, y: markerY, w: markerW, h: markerH };
  renderMoodboardPreview();

  mbRoiStatus.textContent = 'Area foto terbaca: ' + sampled.hex + ' (' + sampled.pixelCount + ' piksel bersih).';
  applyHexToActiveSlot(sampled.hex, 'Warna area ' + sampled.hex + ' dipasang ke slot ' + activeRole + '.');
}

function extractDominantColorsFromImage(file) {
  const reader = new FileReader();
  reader.onload = () => {
    const img = new Image();
    img.onload = () => {
      const nw = img.naturalWidth || img.width;
      const nh = img.naturalHeight || img.height;
      if (nw <= 0 || nh <= 0) {
        showResult(false, 'Dimensi gambar tidak valid.');
        return;
      }

      const maxWork = 360;
      const workScale = Math.min(1, maxWork / nw, maxWork / nh);
      const workW = Math.max(1, Math.round(nw * workScale));
      const workH = Math.max(1, Math.round(nh * workScale));
      const workCanvas = document.createElement('canvas');
      workCanvas.width = workW;
      workCanvas.height = workH;
      const workCtx = workCanvas.getContext('2d', { willReadFrequently: true });
      workCtx.drawImage(img, 0, 0, workW, workH);
      const workData = workCtx.getImageData(0, 0, workW, workH);

      const dispScale = Math.min(1, 300 / nw, 170 / nh);
      moodboardCanvas.width = Math.max(40, Math.round(nw * dispScale));
      moodboardCanvas.height = Math.max(40, Math.round(nh * dispScale));

      moodboardState = {
        workCanvas: workCanvas,
        workW: workW,
        workH: workH,
        workData: workData,
        roiNormBox: null
      };

      moodboardStage.hidden = false;
      mbRescanBtn.hidden = false;
      renderMoodboardPreview();
      runMoodboardExtraction();
    };
    img.src = reader.result;
  };
  reader.readAsDataURL(file);
}

function buildPaletteSpecPayload() {
  const slotPayload = {};
  ROLES.forEach((r) => {
    const s = slots[r.key];
    slotPayload[r.key] = {
      hex: s.hex.toUpperCase(),
      locked: s.locked,
      texture_path: s.texturePath || '',
      texture_size_mm: s.sizeMm || 0,
      auto_tint: s.autoTint,
      bom_code: s.meta.bom_code || '',
      category: s.meta.category || '',
      price_tier: s.meta.price_tier || '',
      edging_code: s.meta.edging_code || '',
      render_finish: renderFinishSelect.value
    };
  });
  return {
    slots: slotPayload,
    render_finish: renderFinishSelect.value,
    interior_hex: interiorHexInput.value.toUpperCase(),
    edging_hex: edgingHexInput.value.toUpperCase(),
    mapping_mode: mappingOptions.mode,
    detect_special: mappingOptions.detect_special,
    family_overrides: mappingOptions.family_overrides,
    grain: {
      auto_grain: optAutoGrain.checked,
      uv_jitter: optUvJitter.checked,
      continuous_grain: optContinuousGrain.checked
    }
  };
}

function buildSpecReportPayload() {
  const spec = buildPaletteSpecPayload();
  spec.title = selection.target ? selection.target.name : 'Kartu Spesifikasi Material';
  spec.targets = Array.isArray(selection.targets) ? selection.targets : [];
  spec.slots.backing = { hex: interiorHexInput.value.toUpperCase(), category: 'Interior / Backing', render_finish: renderFinishSelect.value };
  spec.slots.edging = { hex: edgingHexInput.value.toUpperCase(), category: 'Edging', render_finish: renderFinishSelect.value };
  return spec;
}

function renderSpecCardPngDataUrl() {
  const canvas = document.createElement('canvas');
  canvas.width = 960;
  canvas.height = 540;
  const ctx = canvas.getContext('2d');

  ctx.fillStyle = '#F7F9FD';
  ctx.fillRect(0, 0, canvas.width, canvas.height);

  ctx.fillStyle = '#1A2433';
  ctx.font = 'bold 28px Segoe UI, sans-serif';
  ctx.fillText('Kartu Spesifikasi Material · plugin-palleteGen', 36, 54);

  ctx.fillStyle = '#48566B';
  ctx.font = '16px Segoe UI, sans-serif';
  const subtitle = (selection.target ? selection.target.name : 'Palet Furnitur') + ' · Render Finish: ' + renderFinishSelect.value;
  ctx.fillText(subtitle, 36, 84);

  const cardWidth = 205;
  const startX = 36;
  const gap = 22;
  ROLES.forEach((role, idx) => {
    const s = slots[role.key];
    const x = startX + idx * (cardWidth + gap);
    const y = 118;

    ctx.fillStyle = '#FFFFFF';
    ctx.strokeStyle = '#D2DAE7';
    ctx.lineWidth = 2;
    ctx.fillRect(x, y, cardWidth, 270);
    ctx.strokeRect(x, y, cardWidth, 270);

    ctx.fillStyle = s.hex;
    ctx.fillRect(x + 1, y + 1, cardWidth - 2, 130);

    ctx.fillStyle = '#184EA5';
    ctx.font = 'bold 13px Segoe UI, sans-serif';
    ctx.fillText(role.label.toUpperCase(), x + 14, y + 160);

    ctx.fillStyle = '#1A2433';
    ctx.font = 'bold 20px Consolas, monospace';
    ctx.fillText(s.hex.toUpperCase(), x + 14, y + 190);

    ctx.fillStyle = '#48566B';
    ctx.font = '13px Segoe UI, sans-serif';
    ctx.fillText('Kategori: ' + (s.meta.category || 'Solid'), x + 14, y + 220);
    ctx.fillText('Kode: ' + (s.meta.bom_code || '-'), x + 14, y + 242);
  });

  ctx.fillStyle = '#FFFFFF';
  ctx.strokeStyle = '#D2DAE7';
  ctx.fillRect(36, 412, 888, 92);
  ctx.strokeRect(36, 412, 888, 92);

  ctx.fillStyle = interiorHexInput.value;
  ctx.fillRect(54, 430, 56, 56);
  ctx.fillStyle = '#1A2433';
  ctx.font = 'bold 15px Segoe UI, sans-serif';
  ctx.fillText('Interior / Backing: ' + interiorHexInput.value.toUpperCase(), 126, 456);

  ctx.fillStyle = edgingHexInput.value;
  ctx.fillRect(496, 430, 56, 56);
  ctx.fillStyle = '#1A2433';
  ctx.fillText('Edging: ' + edgingHexInput.value.toUpperCase(), 568, 456);

  return canvas.toDataURL('image/png');
}

window.PaletteCraft = {
  receivePresets(presets) {
    builtInPresets = validPresets(presets);
    renderPresetGrid();
    updateButtons();
  },

  receiveCustomPresets(presets) {
    customPresets = validPresets(presets);
    renderPresetGrid();
  },

  receiveProductionCatalog(catalog) {
    productionCatalog = catalog && typeof catalog === 'object' ? catalog : { categories: [], templates: [] };
    renderProductionCatalog();
    renderMoodboardMatches();
  },

  receiveSnapshots(list) {
    currentSnapshots = Array.isArray(list) ? list : [];
    renderSnapshots(currentSnapshots);
  },

  receiveGeneratedPalette(payload) {
    if (payload && Array.isArray(payload.colors)) {
      applyColorsToUnlockedSlots(payload.colors);
      if (payload.source && payload.source !== 'Nuansa') {
        nuanceAnchorColors = currentSlotColorsArray();
      }
    }
  },

  receiveSlotTexture(payload) {
    if (!payload || !slots[payload.role]) return;
    slots[payload.role].texturePath = payload.path || '';
    slots[payload.role].filename = payload.filename || '';
    slots[payload.role].sizeMm = Number(payload.size_mm || 0);
    renderSlotStrip();
    showResult(true, 'Tekstur dipilih untuk slot ' + payload.role + '.');
  },

  receiveSelection(state) {
    if (!pending && selection.revision !== state.revision) {
      resultEl.hidden = true;
    }
    selection = state;
    if (state.mapping_options && typeof state.mapping_options === 'object') {
      mappingOptions = {
        mode: state.mapping_options.mode === 'area_only' ? 'area_only' : 'smart',
        detect_special: state.mapping_options.detect_special !== false,
        family_overrides: state.mapping_options.family_overrides || {}
      };
      mappingModeSelect.value = mappingOptions.mode;
      optDetectSpecial.checked = mappingOptions.detect_special;
    }
    const targets = Array.isArray(state.targets) ? state.targets : [];
    targetName.hidden = !state.target && targets.length === 0;
    if (targets.length > 1) {
      targetName.textContent = (state.target ? state.target.name + ' + ' + (targets.length - 1) + ' lainnya' : targets.length + ' objek terpilih');
    } else {
      targetName.textContent = state.target ? state.target.name : '';
    }

    rolePreview.textContent = '';
    const rp = state.role_preview || {};
    const badges = Object.keys(ROLE_BADGES).filter((k) => rp[k] > 0);
    rolePreview.hidden = badges.length === 0;
    badges.forEach((key) => {
      const span = document.createElement('span');
      span.className = 'role-badge';
      span.textContent = ROLE_BADGES[key] + ': ' + rp[key];
      rolePreview.append(span);
    });

    selectionDot.classList.toggle('active', state.status === 'ready');
    selectionMessage.textContent = state.summary || messages[state.status] || messages.selection_required;
    renderFamilyMapping(state);
    renderSnapshots(Array.isArray(state.snapshots) ? state.snapshots : currentSnapshots);
    updateButtons();
  },

  receiveResult(response) {
    pending = false;
    if (response.ok && response.saved_preset_name === customPresetName.value.trim()) {
      customPresetName.value = '';
    }
    showResult(!!response.ok, response.message);
    updateButtons();
  }
};

modeButtons.forEach((button) => {
  button.addEventListener('click', () => changeView(button.dataset.view));
});

presetGrid.addEventListener('change', (event) => {
  singleHex = event.target.value.toUpperCase();
  syncBaseColor(singleHex);
  if (!pending) resultEl.hidden = true;
  updateButtons();
});

baseColorInput.addEventListener('input', () => {
  singleHex = baseColorInput.value.toUpperCase();
  syncBaseColor(singleHex);
  if (!pending) resultEl.hidden = true;
  updateButtons();
});

saveCustomBtn.addEventListener('click', () => {
  const name = customPresetName.value.trim();
  if (!name) {
    showResult(false, 'Isi nama palet sebelum menyimpan.');
    customPresetName.focus();
    return;
  }
  if (!callBridge('save_custom_preset', name, currentSlotColorsArray())) {
    showResult(false, 'Katalog belum terhubung ke SketchUp.');
  }
});

btnHarmony.addEventListener('click', () => {
  nuanceAnchorColors = null;
  callBridge('generate_harmony', baseColorInput.value.toUpperCase(), harmonyScheme.value, currentSlotColorsArray(), currentLocksMap());
});

btnSmartRandom.addEventListener('click', () => {
  nuanceAnchorColors = null;
  callBridge('smart_random', smartStyle.value, currentSlotColorsArray(), currentLocksMap());
});

function triggerNuance() {
  if (!nuanceAnchorColors) nuanceAnchorColors = currentSlotColorsArray();
  warmthValue.value = warmthSlider.value;
  toneValue.value = toneSlider.value;
  callBridge('adjust_nuance', nuanceAnchorColors, Number(warmthSlider.value), Number(toneSlider.value), currentLocksMap());
}

warmthSlider.addEventListener('input', triggerNuance);
toneSlider.addEventListener('input', triggerNuance);

btnResetNuance.addEventListener('click', () => {
  warmthSlider.value = '0';
  toneSlider.value = '0';
  warmthValue.value = '0';
  toneValue.value = '0';
  if (nuanceAnchorColors) {
    applyColorsToUnlockedSlots(nuanceAnchorColors);
    nuanceAnchorColors = null;
  }
});

moodboardInput.addEventListener('change', (event) => {
  const file = event.target.files && event.target.files[0];
  if (file) extractDominantColorsFromImage(file);
  moodboardInput.value = '';
});

function canvasNormPoint(event) {
  const rect = moodboardCanvas.getBoundingClientRect();
  if (rect.width <= 0 || rect.height <= 0) return { x: 0.5, y: 0.5 };
  return {
    x: Math.max(0, Math.min(1, (event.clientX - rect.left) / rect.width)),
    y: Math.max(0, Math.min(1, (event.clientY - rect.top) / rect.height)),
    rect: rect
  };
}

moodboardCanvas.addEventListener('mousedown', (event) => {
  if (!moodboardState) return;
  const pt = canvasNormPoint(event);
  moodboardDrag = { startX: pt.x, startY: pt.y, startClientX: event.clientX, startClientY: event.clientY };
});

moodboardCanvas.addEventListener('mousemove', (event) => {
  if (!moodboardDrag || !moodboardState) return;
  const pt = canvasNormPoint(event);
  const box = {
    x: Math.min(moodboardDrag.startX, pt.x),
    y: Math.min(moodboardDrag.startY, pt.y),
    w: Math.abs(pt.x - moodboardDrag.startX),
    h: Math.abs(pt.y - moodboardDrag.startY)
  };
  renderMoodboardPreview(box);
});

window.addEventListener('mouseup', (event) => {
  if (!moodboardDrag || !moodboardState) return;
  const pt = canvasNormPoint(event);
  const distPx = Math.hypot(event.clientX - moodboardDrag.startClientX, event.clientY - moodboardDrag.startClientY);
  const startX = moodboardDrag.startX;
  const startY = moodboardDrag.startY;
  moodboardDrag = null;

  if (distPx < 4) {
    sampleMoodboardAt(pt.x, pt.y, 0, 0);
  } else {
    sampleMoodboardAt(
      Math.min(startX, pt.x),
      Math.min(startY, pt.y),
      Math.abs(pt.x - startX),
      Math.abs(pt.y - startY)
    );
  }
});

function sendMappingOptions() {
  callBridge('update_mapping_options', mappingOptions);
}

function renderFamilyMapping(state) {
  if (!mappingDetails || !familyMappingList) return;
  const families = Array.isArray(state.families) ? state.families : [];
  if (state.status !== 'ready' || families.length === 0) {
    mappingDetails.hidden = true;
    familyMappingList.textContent = '';
    return;
  }

  mappingDetails.hidden = false;
  familyCountEl.textContent = String(families.length);
  familyMappingList.textContent = '';

  const roleChoices = [
    ['primary', '60% Utama'],
    ['secondary', '30% Sekunder'],
    ['accent', '10% Aksen'],
    ['detail', '4 / Detail'],
    ['backing', 'Backing'],
    ['edging', 'Edging']
  ];

  families.forEach((fam) => {
    const row = document.createElement('div');
    row.className = 'family-row';

    const label = document.createElement('span');
    label.className = 'family-label';
    label.textContent = fam.label + ' (' + fam.count + ')';
    label.title = fam.label + ' · ' + fam.count + ' bagian · luas ' + fam.area_sq_m + ' m²';

    const select = document.createElement('select');
    select.setAttribute('aria-label', 'Peran untuk ' + fam.label);
    roleChoices.forEach(([val, text]) => {
      const opt = document.createElement('option');
      opt.value = val;
      opt.textContent = text;
      select.append(opt);
    });
    select.value = fam.role || 'primary';
    select.addEventListener('change', () => {
      mappingOptions.family_overrides[fam.family_id] = select.value;
      sendMappingOptions();
    });

    row.append(label, select);
    familyMappingList.append(row);
  });
}

function rotateUnlockedSlots() {
  const keys = ROLES.map((r) => r.key).filter((key) => !slots[key].locked);
  if (keys.length < 2) {
    showResult(false, 'Minimal 2 slot harus tidak dikunci untuk diputar.');
    return;
  }
  const snapshots = keys.map((key) => ({ ...slots[key], meta: { ...slots[key].meta } }));
  keys.forEach((key, idx) => {
    const src = snapshots[(idx - 1 + keys.length) % keys.length];
    slots[key] = { ...src, locked: false, meta: { ...src.meta } };
  });
  nuanceAnchorColors = null;
  singleHex = slots[activeRole].hex;
  syncBaseColor(singleHex);
  renderSlotStrip();
  updatePreview();
  renderMoodboardMatches();
  updateButtons();
  showResult(true, 'Kombinasi 4 slot diputar.');
}

mbIgnorePale.addEventListener('change', () => {
  if (moodboardState) runMoodboardExtraction();
});

mbModeSelect.addEventListener('change', () => {
  if (moodboardState) runMoodboardExtraction();
});

mbRescanBtn.addEventListener('click', () => {
  if (moodboardState) runMoodboardExtraction();
});

btnRotateSlots.addEventListener('click', rotateUnlockedSlots);

mappingModeSelect.addEventListener('change', () => {
  mappingOptions.mode = mappingModeSelect.value === 'area_only' ? 'area_only' : 'smart';
  sendMappingOptions();
});

optDetectSpecial.addEventListener('change', () => {
  mappingOptions.detect_special = optDetectSpecial.checked;
  sendMappingOptions();
});

btnGenTexture.addEventListener('click', () => {
  callBridge('generate_slot_texture', activeRole, genTexPattern.value, slots[activeRole].hex.toUpperCase());
});

document.querySelectorAll('[data-grain]').forEach((btn) => {
  btn.addEventListener('click', () => {
    if (selection.status !== 'ready') {
      showResult(false, 'Pilih objek siap edit terlebih dahulu.');
      return;
    }
    callBridge('grain_action', selection.revision, btn.dataset.grain);
  });
});

btnPurgeUnused.addEventListener('click', () => {
  callBridge('purge_unused_materials');
});

btnExportHtml.addEventListener('click', () => {
  callBridge('export_spec_html', buildSpecReportPayload());
});

btnExportPng.addEventListener('click', () => {
  const dataUrl = renderSpecCardPngDataUrl();
  callBridge('export_spec_png', dataUrl);
});

[kelvinSelect, grayscaleToggle, wallColorInput, floorColorInput, interiorHexInput, edgingHexInput].forEach((el) => {
  el.addEventListener('input', updatePreview);
  el.addEventListener('change', updatePreview);
});

applyColorBtn.addEventListener('click', () => {
  if (applyColorBtn.disabled) return;
  pending = true;
  resultEl.hidden = true;
  updateButtons();
  callBridge('apply_solid', selection.revision, draftSingleColor(), {
    render_finish: renderFinishSelect.value,
    role: activeRole
  });
});

form.addEventListener('submit', (event) => {
  event.preventDefault();
  if (applyPaletteBtn.disabled) return;

  pending = true;
  resultEl.hidden = true;
  updateButtons();
  callBridge('apply_palette', selection.revision, buildPaletteSpecPayload());
});

renderSlotStrip();
updatePreview();
renderSnapshots([]);
renderProductionCatalog();

if (!callBridge('panel_ready')) {
  window.PaletteCraft.receivePresets([]);
  window.PaletteCraft.receiveSelection(selection);
}
