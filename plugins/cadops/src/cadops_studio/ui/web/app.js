(function () {
  'use strict';

  var currentState = null;
  var toastTimer = null;
  var lastRibbonHeight = 0;

  var CREATE_MODES = [
    { id: 'shell', label: 'Shell' },
    { id: 'thicken', label: 'Thicken' },
    { id: 'loft', label: 'Loft' }
  ];

  var DEFORM_MODES = [
    { id: 'taper', label: 'Taper' },
    { id: 'bend', label: 'Bend' },
    { id: 'twist', label: 'Twist' },
    { id: 'shear', label: 'Shear' },
    { id: 'stretch', label: 'Stretch' }
  ];

  var BOOLEAN_OPS = [
    { id: 'subtract', label: 'Subtract' },
    { id: 'union', label: 'Union' },
    { id: 'intersect', label: 'Intersect' },
    { id: 'split', label: 'Split' },
    { id: 'slice', label: 'Slice' }
  ];

  var TOOLS_ITEMS = [
    { id: 'close_hole', label: 'Close Hole' },
    { id: 'clean', label: 'Clean' },
    { id: 'mirror', label: 'Mirror' },
    { id: 'lock_bom', label: 'Lock BOM' }
  ];

  function byId(id) {
    return document.getElementById(id);
  }

  function callRuby(action, payload) {
    if (!window.sketchup || typeof window.sketchup[action] !== 'function') return;
    if (payload === undefined) {
      window.sketchup[action]();
    } else if (typeof payload === 'object') {
      window.sketchup[action](JSON.stringify(payload));
    } else {
      window.sketchup[action](payload);
    }
  }

  function buildGrid(svgGroupId) {
    var g = byId(svgGroupId);
    if (!g) return;
    var lines = [];
    for (var x = 20; x <= 200; x += 20) {
      lines.push('<line x1="' + x + '" y1="0" x2="' + x + '" y2="124" />');
    }
    for (var y = 16; y <= 116; y += 20) {
      lines.push('<line x1="0" y1="' + y + '" x2="220" y2="' + y + '" />');
    }
    g.innerHTML = lines.join('');
  }

  function computeProfilePts(profileId, segments, flip, invert) {
    var segs = Math.max(1, Math.min(24, Number(segments) || 6));
    var pts = [];
    var i, t, ang;

    if (profileId === 'chamfer') {
      pts = [[1, 0], [0, 1]];
    } else if (profileId === 'fillet') {
      for (i = 0; i <= segs; i++) {
        t = (Math.PI * 0.5 * i) / segs;
        pts.push([1 - Math.sin(t), 1 - Math.cos(t)]);
      }
    } else if (profileId === 'cove') {
      for (i = 0; i <= segs; i++) {
        t = (Math.PI * 0.5 * i) / segs;
        pts.push([Math.cos(t), Math.sin(t)]);
      }
    } else if (profileId === 'ogee') {
      var s = Math.max(segs, 4);
      var ha = Math.max(Math.floor(s / 2), 2);
      var hb = Math.max(s - ha, 2);
      for (i = 0; i <= ha; i++) {
        ang = -Math.PI * 0.5 - (Math.PI * 0.5 * i) / ha;
        pts.push([1 + 0.5 * Math.cos(ang), 0.5 + 0.5 * Math.sin(ang)]);
      }
      for (i = 1; i <= hb; i++) {
        ang = (Math.PI * 0.5 * i) / hb;
        pts.push([0.5 * Math.cos(ang), 0.5 + 0.5 * Math.sin(ang)]);
      }
    } else if (profileId === 'step') {
      pts = [[1, 0], [1, 1], [0, 1]];
    } else if (profileId === 'double_step') {
      pts = [[1, 0], [1, 0.5], [0.5, 0.5], [0.5, 1], [0, 1]];
    } else {
      var q = 0.18;
      var c = 0.65;
      var r = Math.hypot(1 - c, q - c);
      var angStart = Math.atan2(q - c, 1 - c);
      var angEnd = Math.atan2(1 - c, q - c) - 2 * Math.PI;
      var bs = Math.max(segs, 4);
      pts = [[1, 0]];
      for (i = 0; i <= bs; i++) {
        ang = angStart + ((angEnd - angStart) * i) / bs;
        pts.push([c + r * Math.cos(ang), c + r * Math.sin(ang)]);
      }
      pts.push([0, 1]);
    }

    if (invert) {
      if (profileId === 'step' || profileId === 'double_step') {
        pts = pts.map(function (p) { return [1 - p[1], 1 - p[0]]; }).reverse();
      } else {
        pts = pts.map(function (p) { return [1 - p[0], 1 - p[1]]; }).reverse();
      }
    }
    if (flip) {
      pts = pts.slice().reverse().map(function (p) { return [p[1], p[0]]; });
    }
    return pts;
  }

  function renderBevelPreview(bevel) {
    var wMm = Number(bevel.width_mm || 3);
    var hMm = bevel.link_offsets ? wMm : Number(bevel.height_mm || 3);
    var maxDim = Math.max(wMm, hMm, 0.1);
    var scaleW = (wMm / maxDim) * 84;
    var scaleH = (hMm / maxDim) * 76;
    var ox = 48;
    var oy = 24;

    var pts = computeProfilePts(bevel.profile_id, bevel.segments, bevel.flip, bevel.invert);
    var mapped = pts.map(function (p) {
      return [ox + p[0] * scaleW, oy + p[1] * scaleH];
    });

    var polyStr = mapped.map(function (p) { return p[0].toFixed(1) + ',' + p[1].toFixed(1); }).join(' ');
    byId('svgProfileLine').setAttribute('points', polyStr);

    var cutPts = mapped.slice();
    cutPts.push([ox, oy + scaleH], [ox, oy]);
    byId('svgCutPolygon').setAttribute('points', cutPts.map(function (p) { return p[0].toFixed(1) + ',' + p[1].toFixed(1); }).join(' '));

    byId('svgProfileDots').innerHTML = mapped.map(function (p) {
      return '<circle class="dot-pt" cx="' + p[0].toFixed(1) + '" cy="' + p[1].toFixed(1) + '" r="2.2" />';
    }).join('');

    byId('dimWLine').setAttribute('x2', (ox + scaleW).toFixed(1));
    byId('dimWLabel').setAttribute('x', (ox + scaleW * 0.5).toFixed(1));
    byId('dimWLabel').textContent = 'W: ' + wMm + 'mm';

    byId('dimHLine').setAttribute('y2', (oy + scaleH).toFixed(1));
    byId('dimHLabel').setAttribute('y', (oy + scaleH * 0.5 + 3).toFixed(1));
    byId('dimHLabel').textContent = 'H: ' + hMm + 'mm';
  }

  function renderProfileCards(profiles, activeId) {
    var grid = byId('profileGrid');
    if (!grid) return;
    grid.innerHTML = '';

    (profiles || []).forEach(function (prof) {
      var btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'visual-card' + (prof.id === activeId ? ' active' : '');
      btn.setAttribute('data-profile-id', prof.id);

      var pts = computeProfilePts(prof.id, 6, false, false).map(function (p) {
        return (6 + p[0] * 24).toFixed(1) + ',' + (4 + p[1] * 16).toFixed(1);
      }).join(' ');

      btn.innerHTML =
        '<svg viewBox="0 0 36 24" fill="none">' +
        '<path d="M6 20V4H30" stroke="currentColor" stroke-opacity="0.35" stroke-width="1.4" stroke-dasharray="2 2"/>' +
        '<polyline points="' + pts + '" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>' +
        '</svg><span>' + prof.name + '</span>';

      btn.addEventListener('click', function () {
        callRuby('update_bevel', { profile_id: prof.id });
      });
      grid.appendChild(btn);
    });
  }

  function renderCreatePreview(create) {
    var mode = create.mode || 'shell';
    var art = byId('createPreviewArt');
    var readout = byId('createReadout');
    if (!art) return;

    if (mode === 'shell') {
      var openFace = create.open_face || 'top';
      var tMm = Number(create.thickness_mm || 5);
      art.innerHTML =
        '<rect x="66" y="22" width="88" height="74" rx="4" fill="url(#cutFill)" class="profile-stroke" />' +
        '<rect x="80" y="' + (openFace === 'top' ? '22' : '36') + '" width="60" height="' + (openFace === 'top' ? '48' : '46') + '" fill="var(--bg)" stroke="var(--cutter)" stroke-width="1.6" stroke-dasharray="3 2" />';
      readout.textContent = tMm + ' mm · ' + (openFace === 'none' ? 'Closed' : openFace.toUpperCase() + ' Open');
    } else if (mode === 'thicken') {
      var thMm = Number(create.thicken_mm || 18);
      var dir = create.direction || 'out';
      art.innerHTML =
        '<path d="M 52 72 Q 110 38 168 72" fill="none" stroke="var(--ghost)" stroke-width="2" stroke-dasharray="3 3" />' +
        '<path d="M 52 54 Q 110 20 168 54 L 168 74 Q 110 40 52 74 Z" fill="url(#cutFill)" class="profile-stroke" />';
      readout.textContent = thMm + ' mm · ' + dir.toUpperCase();
    } else {
      var segs = Number(create.loft_segments || 6);
      art.innerHTML =
        '<ellipse cx="110" cy="30" rx="34" ry="11" fill="url(#cutFill)" class="profile-stroke" />' +
        '<polygon points="62,92 158,92 146,102 74,102" fill="url(#cutFill)" class="profile-stroke" />' +
        '<line x1="76" y1="30" x2="62" y2="92" stroke="var(--accent-bright)" stroke-width="1.6" />' +
        '<line x1="144" y1="30" x2="158" y2="92" stroke="var(--accent-bright)" stroke-width="1.6" />';
      readout.textContent = segs + ' segments' + (create.closed_caps ? ' · Solid Cap' : '');
    }
    byId('activeCreateBadge').textContent = mode.charAt(0).toUpperCase() + mode.slice(1);
  }

  function renderCreateCards(activeMode) {
    var wrap = byId('createGridCards');
    if (!wrap) return;
    wrap.innerHTML = '';

    var icons = {
      shell: '<rect x="7" y="5" width="22" height="18" rx="2"/><rect x="12" y="9" width="12" height="10" stroke-dasharray="2 2"/>',
      thicken: '<path d="M7 18c5-6 17-6 22 0"/><path d="M7 11c5-6 17-6 22 0"/><line x1="7" y1="11" x2="7" y2="18"/><line x1="29" y1="11" x2="29" y2="18"/>',
      loft: '<ellipse cx="18" cy="7" rx="8" ry="3"/><polygon points="8,21 28,21 25,24 11,24"/><line x1="10" y1="7" x2="8" y2="21"/><line x1="26" y1="7" x2="28" y2="21"/>'
    };

    CREATE_MODES.forEach(function (item) {
      var btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'visual-card' + (item.id === activeMode ? ' active' : '');
      btn.setAttribute('data-create-mode', item.id);
      btn.innerHTML = '<svg viewBox="0 0 36 28" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round">' + icons[item.id] + '</svg><span>' + item.label + '</span>';
      btn.addEventListener('click', function () {
        callRuby('update_create', { mode: item.id });
      });
      wrap.appendChild(btn);
    });
  }

  function renderDeformPreview(deform) {
    var mode = deform.mode || 'taper';
    var amount = Number(deform.amount || 0);
    var stretch = Number(deform.stretch_mm || 0);
    var cx = 110;
    var topY = 20;
    var botY = 104;
    var hw = 34;
    var poly = [];
    var guide = [];

    if (mode === 'taper') {
      var factor = Math.max(0.2, 1 - (amount / 45) * 0.65);
      var tw = hw * factor;
      poly = [[cx - tw, topY], [cx + tw, topY], [cx + hw, botY], [cx - hw, botY]];
    } else if (mode === 'shear') {
      var sh = (amount / 45) * 28;
      poly = [[cx - hw + sh, topY], [cx + hw + sh, topY], [cx + hw, botY], [cx - hw, botY]];
    } else if (mode === 'bend') {
      var bShift = (amount / 90) * 32;
      poly = [
        [cx - hw + bShift, topY], [cx + hw + bShift, topY],
        [cx + hw + bShift * 0.35, 62], [cx + hw, botY],
        [cx - hw, botY], [cx - hw + bShift * 0.35, 62]
      ];
    } else if (mode === 'twist') {
      var twShift = Math.sin((amount * Math.PI) / 180) * 18;
      poly = [
        [cx - hw * 0.65, topY], [cx + hw * 0.65, topY],
        [cx + hw * 0.4 + twShift, 62], [cx + hw, botY],
        [cx - hw, botY], [cx - hw * 0.4 - twShift, 62]
      ];
    } else {
      var d = Math.max(-14, Math.min(18, stretch / 10));
      poly = [
        [cx - hw, topY - d * 0.5], [cx + hw, topY - d * 0.5],
        [cx + hw, botY + d * 0.5], [cx - hw, botY + d * 0.5]
      ];
      guide.push('<line x1="64" y1="62" x2="156" y2="62" />');
    }

    byId('deformShapePoly').setAttribute('points', poly.map(function (p) { return p[0].toFixed(1) + ',' + p[1].toFixed(1); }).join(' '));
    byId('deformMeshLines').innerHTML = guide.join('');
    byId('activeDeformBadge').textContent = mode.charAt(0).toUpperCase() + mode.slice(1);
    byId('deformReadout').textContent = mode === 'stretch'
      ? (deform.axis + ' · ' + stretch + ' mm')
      : (deform.axis + ' · ' + amount + '°');
  }

  function renderDeformCards(activeMode) {
    var wrap = byId('deformGridCards');
    if (!wrap) return;
    wrap.innerHTML = '';

    var icons = {
      taper: '<polygon points="12,5 24,5 28,23 8,23" />',
      bend: '<path d="M12 23 C12 13, 18 7, 26 5" /><path d="M20 23 C20 16, 23 12, 29 10" />',
      twist: '<path d="M10 5 L26 23 M26 5 L10 23" />',
      shear: '<polygon points="14,5 29,5 22,23 7,23" />',
      stretch: '<rect x="8" y="6" width="20" height="16" rx="2" /><line x1="18" y1="4" x2="18" y2="24" stroke-dasharray="2 2"/>'
    };

    DEFORM_MODES.forEach(function (item) {
      var btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'visual-card' + (item.id === activeMode ? ' active' : '');
      btn.setAttribute('data-deform-mode', item.id);
      btn.innerHTML = '<svg viewBox="0 0 36 28" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round">' + icons[item.id] + '</svg><span>' + item.label + '</span>';
      btn.addEventListener('click', function () {
        callRuby('update_deform', { mode: item.id });
      });
      wrap.appendChild(btn);
    });
  }

  function renderBooleanPreview(boolState) {
    var op = boolState.operation || 'subtract';
    var path = byId('boolResultPath');
    var ghost = byId('boolCutterGhost');
    var sliceLine = byId('sliceGuideLine');
    var isSlice = op === 'slice';

    ghost.classList.toggle('hidden', isSlice);
    sliceLine.classList.toggle('hidden', !isSlice);
    byId('boolLabelB').classList.toggle('hidden', isSlice);

    if (op === 'subtract') {
      path.setAttribute('d', 'M 52 30 H 124 A 32 32 0 0 0 124 94 H 52 Z');
      ghost.setAttribute('opacity', '0.85');
    } else if (op === 'union') {
      path.setAttribute('d', 'M 52 30 H 120 A 32 32 0 1 1 120 94 H 52 Z');
      ghost.setAttribute('opacity', '0.3');
    } else if (op === 'intersect') {
      path.setAttribute('d', 'M 100 38 A 32 32 0 0 1 100 86 A 32 32 0 0 1 100 38 Z');
      ghost.setAttribute('opacity', '0.7');
    } else if (op === 'split') {
      path.setAttribute('d', 'M 52 30 H 124 V 94 H 52 Z M 110 26 V 98');
      ghost.setAttribute('opacity', '0.85');
    } else {
      var sx = 54 + ((Number(boolState.slice_pos || 50) / 100) * 112);
      path.setAttribute('d', 'M 54 32 H 166 V 92 H 54 Z');
      sliceLine.setAttribute('x1', sx.toFixed(1));
      sliceLine.setAttribute('x2', sx.toFixed(1));
    }
    byId('activeBooleanBadge').textContent = op.charAt(0).toUpperCase() + op.slice(1);
  }

  function renderBooleanCards(activeOp) {
    var wrap = byId('booleanGridCards');
    if (!wrap) return;
    wrap.innerHTML = '';

    var icons = {
      subtract: '<rect x="6" y="7" width="14" height="14" /><circle cx="22" cy="14" r="7" stroke-dasharray="2.5 2"/>',
      union: '<rect x="6" y="7" width="14" height="14" fill="currentColor" fill-opacity="0.2" /><circle cx="22" cy="14" r="7" fill="currentColor" fill-opacity="0.2"/>',
      intersect: '<circle cx="14" cy="14" r="7" /><circle cx="22" cy="14" r="7" />',
      split: '<rect x="7" y="7" width="22" height="14" /><line x1="18" y1="4" x2="18" y2="24" />',
      slice: '<rect x="7" y="7" width="22" height="14" /><line x1="18" y1="3" x2="18" y2="25" stroke-dasharray="2 2"/>'
    };

    BOOLEAN_OPS.forEach(function (item) {
      var btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'visual-card' + (item.id === activeOp ? ' active' : '');
      btn.setAttribute('data-bool-op', item.id);
      btn.innerHTML = '<svg viewBox="0 0 36 28" fill="none" stroke="currentColor" stroke-width="1.7">' + icons[item.id] + '</svg><span>' + item.label + '</span>';
      btn.addEventListener('click', function () {
        callRuby('update_boolean', { operation: item.id });
      });
      wrap.appendChild(btn);
    });
  }

  function renderRibbonPicker(items, activeId, name, action, key) {
    var picker = byId('ribbonMode');
    if (picker.options.length !== items.length || items.some(function (item, index) {
      return picker.options[index].value !== item.id || picker.options[index].text !== (item.label ?? item.name);
    })) {
      picker.replaceChildren.apply(picker, items.map(function (item) {
        return new Option(item.label ?? item.name, item.id);
      }));
    }
    picker.setAttribute('aria-label', name);
    picker.disabled = !items.length;
    picker.value = activeId;
    if (picker.selectedIndex === -1 && items.length) picker.selectedIndex = 0;
    picker.onchange = function (event) {
      callRuby(action, { [key]: event.target.value });
    };
  }

  function renderRibbon(state) {
    var activeTab = state.active_tab || 'bevel';
    document.querySelectorAll('.rtab-btn').forEach(function (btn) {
      var active = btn.getAttribute('data-tab') === activeTab;
      btn.classList.toggle('active', active);
      btn.setAttribute('aria-pressed', String(active));
    });
    var pick = byId('ribbonPickBtn');
    pick.classList.toggle('active', !!state.tool_active);
    pick.classList.toggle('hidden', !['bevel', 'boolean'].includes(activeTab));
    pick.setAttribute('aria-pressed', String(!!state.tool_active));

    var params = byId('ribbonParamsGroup');
    var focusId = params.contains(document.activeElement) ? document.activeElement.id : '';
    var focusValue = null;
    var focusSelection = null;
    if (focusId) {
      var focused = document.activeElement;
      if ('value' in focused) focusValue = focused.value;
      if ('selectionStart' in focused) focusSelection = [focused.selectionStart, focused.selectionEnd];
    }
    params.innerHTML = '';

    var bevel = state.bevel || {};
    var create = state.create || {};
    var deform = state.deform || {};
    var boolState = state.boolean || {};
    var tools = state.tools || {};
    var showProfileGlyph = activeTab === 'bevel' && Boolean(state.profiles && state.profiles.length);
    byId('ribbonPicker').classList.toggle('has-profile', showProfileGlyph);

    if (activeTab === 'bevel') {
      renderRibbonPicker(state.profiles || [], bevel.profile_id, 'Bevel profile', 'update_bevel', 'profile_id');
      if (showProfileGlyph) {
        var glyph = computeProfilePts(byId('ribbonMode').value, 6, false, false).map(function (point) {
          return (2 + point[0] * 16).toFixed(1) + ',' + (2 + point[1] * 16).toFixed(1);
        }).join(' ');
        byId('ribbonProfileGlyph').setAttribute('points', glyph);
      }

      params.innerHTML =
        '<label for="ribBevelW" class="ribbon-param-lbl">Width</label>' +
        '<div class="ribbon-value">' +
        '<input id="ribBevelW" class="ribbon-num" type="number" aria-label="Width (mm)" min="0.1" step="0.5" value="' + (bevel.width_mm || 3) + '" />' +
        '<span class="ribbon-unit" aria-hidden="true">mm</span></div>' +
        '<label for="ribBevelSeg" class="ribbon-param-lbl">Segments</label>' +
        '<input id="ribBevelSeg" class="ribbon-num" type="number" min="1" max="24" step="1" value="' + (bevel.segments || 6) + '" />';
      byId('ribBevelSeg').disabled = bevel.supports_segments === false;
      byId('ribBevelW').addEventListener('change', function (e) { callRuby('update_bevel', { width_mm: Number(e.target.value) }); });
      byId('ribBevelSeg').addEventListener('change', function (e) { callRuby('update_bevel', { segments: Number(e.target.value) }); });
    } else if (activeTab === 'create') {
      var createMode = create.mode || 'shell';
      renderRibbonPicker(CREATE_MODES, createMode, 'Create operation', 'update_create', 'mode');

      if (createMode === 'shell') {
        params.innerHTML =
          '<label for="ribShellT" class="ribbon-param-lbl">Wall (mm)</label>' +
          '<input id="ribShellT" class="ribbon-num" type="number" min="0.5" step="0.5" value="' + (create.thickness_mm || 5) + '" />' +
          '<select id="ribShellOpen" class="ribbon-select" aria-label="Open face"><option value="top">Top Open</option><option value="front">Front Open</option><option value="bottom">Bot Open</option><option value="none">Closed</option></select>';
        byId('ribShellOpen').value = create.open_face || 'top';
        byId('ribShellT').addEventListener('change', function (e) { callRuby('update_create', { thickness_mm: Number(e.target.value) }); });
        byId('ribShellOpen').addEventListener('change', function (e) { callRuby('update_create', { open_face: e.target.value }); });
      } else if (createMode === 'thicken') {
        params.innerHTML =
          '<label for="ribThickV" class="ribbon-param-lbl">Thickness (mm)</label>' +
          '<input id="ribThickV" class="ribbon-num" type="number" min="0.5" step="0.5" value="' + (create.thicken_mm || 18) + '" />' +
          '<select id="ribThickDir" class="ribbon-select" aria-label="Thickness direction"><option value="out">Out</option><option value="center">Center</option><option value="in">In</option></select>';
        byId('ribThickDir').value = create.direction || 'out';
        byId('ribThickV').addEventListener('change', function (e) { callRuby('update_create', { thicken_mm: Number(e.target.value) }); });
        byId('ribThickDir').addEventListener('change', function (e) { callRuby('update_create', { direction: e.target.value }); });
      } else {
        params.innerHTML =
          '<label for="ribLoftSeg" class="ribbon-param-lbl">Segments</label>' +
          '<input id="ribLoftSeg" class="ribbon-num" type="number" min="1" max="24" step="1" value="' + (create.loft_segments || 6) + '" />';
        byId('ribLoftSeg').addEventListener('change', function (e) { callRuby('update_create', { loft_segments: Number(e.target.value) }); });
      }
    } else if (activeTab === 'deform') {
      renderRibbonPicker(DEFORM_MODES, deform.mode, 'Deform operation', 'update_deform', 'mode');
      var isSt = deform.mode === 'stretch';
      var amount = isSt ? (deform.stretch_mm ?? 20) : (deform.amount ?? 8);
      params.innerHTML =
        '<select id="ribDefAx" class="ribbon-select" aria-label="Deform axis"><option value="X">X</option><option value="Y">Y</option><option value="Z">Z</option></select>' +
        '<label for="ribDefAmt" class="ribbon-param-lbl">' + (isSt ? 'Stretch (mm)' : 'Angle (°)') + '</label>' +
        '<input id="ribDefAmt" class="ribbon-num" type="number" step="' + (isSt ? '5' : '1') + '" value="' + amount + '" />';
      byId('ribDefAx').value = deform.axis || 'Z';
      byId('ribDefAx').addEventListener('change', function (e) { callRuby('update_deform', { axis: e.target.value }); });
      byId('ribDefAmt').addEventListener('change', function (e) {
        callRuby('update_deform', isSt ? { stretch_mm: Number(e.target.value) } : { amount: Number(e.target.value) });
      });
    } else if (activeTab === 'boolean') {
      renderRibbonPicker(BOOLEAN_OPS, boolState.operation, 'Boolean operation', 'update_boolean', 'operation');
      if (boolState.operation === 'slice') {
        params.innerHTML =
          '<select id="ribSlAx" class="ribbon-select" aria-label="Slice axis"><option value="X">X</option><option value="Y">Y</option><option value="Z">Z</option></select>' +
          '<label for="ribSlPos" class="ribbon-param-lbl">Position (%)</label>' +
          '<input id="ribSlPos" class="ribbon-num" type="number" min="5" max="95" step="5" value="' + (boolState.slice_pos || 50) + '" />';
        byId('ribSlAx').value = boolState.slice_axis || 'X';
        byId('ribSlAx').addEventListener('change', function (e) { callRuby('update_boolean', { slice_axis: e.target.value }); });
        byId('ribSlPos').addEventListener('change', function (e) { callRuby('update_boolean', { slice_pos: Number(e.target.value) }); });
      } else {
        params.innerHTML =
          '<button id="ribSwapBtn" class="mini-btn" type="button" aria-label="Swap Target A and Cutter B">' +
          (boolState.target_name ? 'A' : '?') + ' &#8644; ' + (boolState.cutter_name ? 'B' : '?') + '</button>';
        byId('ribSwapBtn').addEventListener('click', function () { callRuby('swap_boolean_targets'); });
      }
    } else {
      renderRibbonPicker(TOOLS_ITEMS, tools.action, 'Tool', 'update_tools', 'action');
      if (tools.action === 'mirror') {
        params.innerHTML = '<select id="ribMirAx" class="ribbon-select" aria-label="Mirror axis"><option value="X">X</option><option value="Y">Y</option><option value="Z">Z</option></select>';
        byId('ribMirAx').value = tools.mirror_axis || 'X';
        byId('ribMirAx').addEventListener('change', function (e) { callRuby('update_tools', { mirror_axis: e.target.value }); });
      } else {
        var mesh = state.inspection && state.inspection.mesh;
        params.innerHTML = '<span class="ribbon-param-lbl">' + (mesh ? (mesh.solid_ready ? 'Solid OK' : 'Open: ' + mesh.open_boundary_edges) : 'Select 1') + '</span>';
      }
    }

    if (focusId && byId(focusId)) {
      var restored = byId(focusId);
      if (focusValue !== null && 'value' in restored) restored.value = focusValue;
      restored.focus({ preventScroll: true });
      if (focusSelection && typeof restored.setSelectionRange === 'function') {
        try { restored.setSelectionRange(focusSelection[0], focusSelection[1]); } catch (error) { /* non-text control */ }
      }
    }
  }

  function renderStatusAndGuard(state) {
    var dot = byId('selectionDot');
    var txt = byId('selectionText');
    var clearBtn = byId('clearSelectionBtn');
    var bevel = state.bevel || {};
    var create = state.create || {};
    var boolState = state.boolean || {};
    var tab = state.active_tab || 'bevel';

    var count = Number(state.selection_count || 0);
    var faceCount = Number(state.face_selection_count || 0);
    var edgeCount = Number(bevel.edge_count || 0);

    if (tab === 'bevel' && edgeCount > 0) {
      dot.className = 'status-dot ready';
      txt.textContent = edgeCount + ' edges (' + (bevel.source_label || 'Selected') + ')';
      clearBtn.disabled = false;
    } else if (tab === 'create' && create.mode === 'loft') {
      var profCount = faceCount >= 2 ? faceCount : count;
      dot.className = profCount >= 2 ? 'status-dot ready' : 'status-dot warn';
      txt.textContent = profCount >= 2 ? profCount + ' profiles ready' : 'Select 2+ profiles';
      clearBtn.disabled = profCount === 0;
    } else if (tab === 'create' && create.mode === 'thicken' && faceCount > 0 && count === 0) {
      dot.className = 'status-dot ready';
      txt.textContent = faceCount + ' face(s) ready';
      clearBtn.disabled = false;
    } else if (tab === 'boolean' && boolState.operation !== 'slice') {
      if (boolState.ready) {
        dot.className = 'status-dot ready';
        txt.textContent = 'A + B ready';
        clearBtn.disabled = false;
      } else if (boolState.target_name || count === 1) {
        dot.className = 'status-dot warn';
        txt.textContent = 'Target A set — pick Cutter B';
        clearBtn.disabled = false;
      } else {
        dot.className = 'status-dot empty';
        txt.textContent = 'Pick Target (A) + Cutter (B)';
        clearBtn.disabled = true;
      }
    } else if (state.inspection && state.inspection.target) {
      dot.className = 'status-dot ready';
      txt.textContent = state.inspection.target.name;
      clearBtn.disabled = false;
    } else {
      dot.className = 'status-dot empty';
      txt.textContent = 'Select object or edges';
      clearBtn.disabled = true;
    }

    byId('ribbonStatusDot').className = dot.className;
    byId('ribbonStatusText').textContent = tab === 'bevel' && edgeCount > 0 ?
      edgeCount + (edgeCount === 1 ? ' edge selected' : ' edges selected') : txt.textContent;
    byId('ribbonStatusText').title = txt.textContent;

    var target = state.inspection && state.inspection.target;
    var isShared = Boolean(target && target.shared_definition && target.instance_count > 1);
    byId('sharedGuard').classList.toggle('hidden', !isShared);
    byId('ribbonSharedGuard').classList.toggle('hidden', !isShared);
    if (isShared) {
      var label = 'Shared (' + target.instance_count + 'x)';
      byId('sharedLabel').textContent = label;
      byId('ribbonSharedLabel').textContent = label;
    }
    document.querySelectorAll('[data-cmode]').forEach(function (button) {
      var active = button.getAttribute('data-cmode') === state.component_mode;
      button.classList.toggle('active', active);
      button.setAttribute('aria-pressed', String(active));
    });

    var warnMsg = '';
    var safeVal = null;
    if (tab === 'bevel' && Array.isArray(bevel.warnings) && bevel.warnings.length > 0) {
      warnMsg = bevel.warnings[0];
    }
    if (state.preflight && Array.isArray(state.preflight.issues)) {
      var exceed = state.preflight.issues.find(function (i) { return i.code === 'bevel_exceeds_safe_limit'; });
      if (exceed) {
        warnMsg = 'Max safe: ' + exceed.suggestion.recommended_distance_mm + ' mm';
        safeVal = exceed.suggestion.recommended_distance_mm;
      }
    }

    byId('warningBanner').classList.toggle('hidden', !warnMsg);
    byId('ribbonWarning').classList.toggle('hidden', !warnMsg);
    byId('ribbonContext').classList.toggle('hidden', !isShared && !warnMsg);
    byId('warningText').textContent = warnMsg;
    byId('ribbonWarningText').textContent = warnMsg;
    byId('ribbonWarningText').title = warnMsg;
    for (var id of ['fitSafeBtn', 'ribbonFitSafeBtn']) {
      var fitBtn = byId(id);
      fitBtn.classList.toggle('hidden', !safeVal);
      if (safeVal) fitBtn.dataset.safe = String(safeVal);
    }
  }

  function resizeRibbon() {
    if (document.documentElement.getAttribute('data-layout') !== 'ribbon') {
      lastRibbonHeight = 0;
      return;
    }
    var height = byId('ribbonBar').offsetHeight;
    if (height > 0 && height !== lastRibbonHeight) {
      lastRibbonHeight = height;
      callRuby('set_ribbon_height', height);
    }
  }

  function render(state) {
    if (!state || typeof state !== 'object') return;
    currentState = state;
    document.documentElement.setAttribute('data-theme', state.theme === 'light' ? 'light' : 'dark');
    document.documentElement.setAttribute('data-layout', state.layout_mode === 'ribbon' ? 'ribbon' : 'panel');

    var activeTab = state.active_tab || 'bevel';
    document.querySelectorAll('.tab-btn').forEach(function (btn) {
      var active = btn.getAttribute('data-tab') === activeTab;
      btn.classList.toggle('active', active);
      btn.setAttribute('aria-selected', active ? 'true' : 'false');
    });
    document.querySelectorAll('.tab-panel').forEach(function (panel) {
      panel.classList.toggle('hidden', panel.getAttribute('data-panel') !== activeTab);
    });

    var bevel = state.bevel || {};
    document.querySelectorAll('#selectionModeGroup .seg-btn').forEach(function (b) {
      b.classList.toggle('active', b.getAttribute('data-mode') === state.selection_mode);
    });
    byId('pickViewportBtn').classList.toggle('active', !!state.tool_active);
    byId('bevelWInput').value = bevel.width_mm || 3;
    byId('bevelWSlider').value = Math.min(30, bevel.width_mm || 3);
    byId('bevelHInput').value = bevel.link_offsets ? (bevel.width_mm || 3) : (bevel.height_mm || 3);
    byId('bevelHInput').disabled = !!bevel.link_offsets;
    byId('bevelHSlider').value = Math.min(30, bevel.height_mm || 3);
    byId('bevelHSliderRow').classList.toggle('hidden', !!bevel.link_offsets);
    byId('linkOffsetsBtn').classList.toggle('active', !!bevel.link_offsets);
    byId('bevelSegmentsSlider').value = bevel.segments || 6;
    byId('bevelSegmentsVal').textContent = String(bevel.segments || 6);
    byId('bevelSegmentsRow').classList.toggle('disabled', !bevel.supports_segments);
    byId('flipToggle').classList.toggle('active', !!bevel.flip);
    byId('invertToggle').classList.toggle('active', !!bevel.invert);
    byId('softenToggle').classList.toggle('active', bevel.soften !== false);
    document.querySelectorAll('#cornerModeGroup .seg-btn').forEach(function (b) {
      b.classList.toggle('active', b.getAttribute('data-corner') === (bevel.corner_mode || 'round'));
    });

    renderProfileCards(state.profiles, bevel.profile_id);
    renderBevelPreview(bevel);

    var create = state.create || {};
    var cMode = create.mode || 'shell';
    renderCreateCards(cMode);
    renderCreatePreview(create);
    byId('shellControls').classList.toggle('hidden', cMode !== 'shell');
    byId('thickenControls').classList.toggle('hidden', cMode !== 'thicken');
    byId('loftControls').classList.toggle('hidden', cMode !== 'loft');
    byId('shellThickInput').value = create.thickness_mm || 5;
    byId('shellThickSlider').value = Math.min(50, create.thickness_mm || 5);
    document.querySelectorAll('#shellOpenFaceGroup .seg-btn').forEach(function (b) {
      b.classList.toggle('active', b.getAttribute('data-openface') === (create.open_face || 'top'));
    });
    byId('thickenValInput').value = create.thicken_mm || 18;
    byId('thickenValSlider').value = Math.min(60, create.thicken_mm || 18);
    document.querySelectorAll('#thickenDirGroup .seg-btn').forEach(function (b) {
      b.classList.toggle('active', b.getAttribute('data-tdir') === (create.direction || 'out'));
    });
    byId('loftSegSlider').value = create.loft_segments || 6;
    byId('loftSegVal').textContent = String(create.loft_segments || 6);
    byId('loftCapsToggle').classList.toggle('active', create.closed_caps !== false);
    byId('loftSoftenToggle').classList.toggle('active', create.soften !== false);

    var deform = state.deform || {};
    renderDeformCards(deform.mode || 'taper');
    renderDeformPreview(deform);
    document.querySelectorAll('#deformAxisGroup .seg-btn').forEach(function (b) {
      b.classList.toggle('active', b.getAttribute('data-axis') === (deform.axis || 'Z'));
    });
    var isStretch = deform.mode === 'stretch';
    byId('deformAngleBlock').classList.toggle('hidden', isStretch);
    byId('deformStretchBlock').classList.toggle('hidden', !isStretch);
    byId('deformAmountInput').value = deform.amount != null ? deform.amount : 8;
    byId('deformAmountSlider').value = Math.max(-45, Math.min(45, deform.amount || 8));
    byId('deformStretchInput').value = deform.stretch_mm != null ? deform.stretch_mm : 20;
    byId('deformStretchSlider').value = Math.max(-200, Math.min(200, deform.stretch_mm || 20));
    byId('deformSegmentsSlider').value = deform.segments || 12;
    byId('deformSegmentsVal').textContent = String(deform.segments || 12);
    byId('deformSegmentsRow').classList.toggle('disabled', !['bend', 'twist'].includes(deform.mode));

    var boolState = state.boolean || {};
    var isSlice = boolState.operation === 'slice';
    renderBooleanCards(boolState.operation || 'subtract');
    renderBooleanPreview(boolState);
    byId('boolPairControls').classList.toggle('hidden', isSlice);
    byId('sliceControls').classList.toggle('hidden', !isSlice);
    byId('keepCutterToggle').classList.toggle('active', boolState.keep_cutter === true);
    byId('boolTargetName').textContent = boolState.target_name || 'Pick Target';
    byId('boolCutterName').textContent = boolState.cutter_name || 'Pick Cutter';
    byId('boolTargetChip').classList.toggle('ready', !!boolState.target_name);
    byId('boolCutterChip').classList.toggle('ready', !!boolState.cutter_name);
    document.querySelectorAll('#sliceAxisGroup .seg-btn').forEach(function (b) {
      b.classList.toggle('active', b.getAttribute('data-saxis') === (boolState.slice_axis || 'X'));
    });
    byId('slicePosSlider').value = boolState.slice_pos || 50;
    byId('slicePosVal').textContent = (boolState.slice_pos || 50) + '%';
    document.querySelectorAll('#sliceKeepGroup .seg-btn').forEach(function (b) {
      b.classList.toggle('active', b.getAttribute('data-skeep') === (boolState.slice_keep || 'both'));
    });

    var tools = state.tools || {};
    document.querySelectorAll('[data-tool]').forEach(function (b) {
      b.classList.toggle('active', b.getAttribute('data-tool') === (tools.action || 'close_hole'));
    });
    byId('mirrorControls').classList.toggle('hidden', (tools.action || 'close_hole') !== 'mirror');
    document.querySelectorAll('#mirrorAxisGroup .seg-btn').forEach(function (b) {
      b.classList.toggle('active', b.getAttribute('data-maxis') === (tools.mirror_axis || 'X'));
    });
    byId('mirrorCopyToggle').classList.toggle('active', tools.mirror_copy !== false);

    var mesh = state.inspection && state.inspection.mesh;
    var meta = state.inspection && state.inspection.metadata;
    byId('tStray').textContent = mesh ? String(mesh.stray_edges || 0) : '0';
    byId('tOpen').textContent = mesh ? String(mesh.open_boundary_edges || 0) : '0';
    byId('tBom').textContent = meta && meta.raw_stock_locked ? 'Locked' : 'Unlocked';
    byId('healthBadge').textContent = mesh && mesh.solid_ready ? 'Solid OK' : (mesh ? 'Non-Solid' : 'Ready');

    renderStatusAndGuard(state);
    renderRibbon(state);
    resizeRibbon();
  }

  function showToast(msg, kind) {
    var el = byId('toastBanner');
    if (!el) return;
    el.textContent = msg;
    el.className = 'toast ' + (kind || 'info');
    if (toastTimer) clearTimeout(toastTimer);
    toastTimer = setTimeout(function () {
      el.classList.add('hidden');
    }, 2800);
  }

  function bindEvents() {
    function toggleTheme() {
      var cur = document.documentElement.getAttribute('data-theme') || 'dark';
      callRuby('set_theme', cur === 'dark' ? 'light' : 'dark');
    }
    byId('themeToggle').addEventListener('click', toggleTheme);
    window.addEventListener('resize', resizeRibbon);

    byId('layoutToggle').addEventListener('click', function () {
      callRuby('set_layout_mode', 'ribbon');
    });
    byId('ribbonToPanelBtn').addEventListener('click', function () {
      callRuby('set_layout_mode', 'panel');
    });

    document.querySelectorAll('.tab-btn, .rtab-btn').forEach(function (btn) {
      btn.addEventListener('click', function () {
        callRuby('set_tab', btn.getAttribute('data-tab'));
      });
    });

    byId('pickViewportBtn').addEventListener('click', function () { callRuby('pick_viewport'); });
    byId('ribbonPickBtn').addEventListener('click', function () { callRuby('pick_viewport'); });
    byId('clearSelectionBtn').addEventListener('click', function () { callRuby('clear_selection'); });

    document.querySelectorAll('[data-cmode]').forEach(function (btn) {
      btn.addEventListener('click', function () { callRuby('set_component_mode', btn.getAttribute('data-cmode')); });
    });

    document.querySelectorAll('#selectionModeGroup .seg-btn').forEach(function (btn) {
      btn.addEventListener('click', function () { callRuby('update_bevel', { selection_mode: btn.getAttribute('data-mode') }); });
    });

    byId('linkOffsetsBtn').addEventListener('click', function () {
      var linked = currentState && currentState.bevel ? !currentState.bevel.link_offsets : false;
      callRuby('update_bevel', { link_offsets: linked });
    });

    byId('bevelWSlider').addEventListener('input', function (e) { callRuby('update_bevel', { width_mm: Number(e.target.value) }); });
    byId('bevelWInput').addEventListener('change', function (e) { callRuby('update_bevel', { width_mm: Number(e.target.value) }); });
    byId('bevelHSlider').addEventListener('input', function (e) { callRuby('update_bevel', { height_mm: Number(e.target.value) }); });
    byId('bevelHInput').addEventListener('change', function (e) { callRuby('update_bevel', { height_mm: Number(e.target.value) }); });
    byId('bevelSegmentsSlider').addEventListener('input', function (e) { callRuby('update_bevel', { segments: Number(e.target.value) }); });
    byId('segMinusBtn').addEventListener('click', function () {
      var cur = currentState && currentState.bevel ? currentState.bevel.segments : 6;
      callRuby('update_bevel', { segments: Math.max(1, cur - 1) });
    });
    byId('segPlusBtn').addEventListener('click', function () {
      var cur = currentState && currentState.bevel ? currentState.bevel.segments : 6;
      callRuby('update_bevel', { segments: Math.min(24, cur + 1) });
    });

    byId('flipToggle').addEventListener('click', function () { callRuby('update_bevel', { flip: !(currentState && currentState.bevel && currentState.bevel.flip) }); });
    byId('invertToggle').addEventListener('click', function () { callRuby('update_bevel', { invert: !(currentState && currentState.bevel && currentState.bevel.invert) }); });
    byId('softenToggle').addEventListener('click', function () {
      var cur = currentState && currentState.bevel ? currentState.bevel.soften : true;
      callRuby('update_bevel', { soften: !cur });
    });
    document.querySelectorAll('#cornerModeGroup .seg-btn').forEach(function (btn) {
      btn.addEventListener('click', function () { callRuby('update_bevel', { corner_mode: btn.getAttribute('data-corner') }); });
    });
    ['fitSafeBtn', 'ribbonFitSafeBtn'].forEach(function (id) {
      byId(id).addEventListener('click', function (event) {
        var safe = Number(event.currentTarget.dataset.safe);
        if (safe > 0) callRuby('update_bevel', { width_mm: safe, height_mm: safe });
      });
    });

    // Create tab events
    byId('shellThickSlider').addEventListener('input', function (e) { callRuby('update_create', { thickness_mm: Number(e.target.value) }); });
    byId('shellThickInput').addEventListener('change', function (e) { callRuby('update_create', { thickness_mm: Number(e.target.value) }); });
    document.querySelectorAll('#shellOpenFaceGroup .seg-btn').forEach(function (btn) {
      btn.addEventListener('click', function () { callRuby('update_create', { open_face: btn.getAttribute('data-openface') }); });
    });
    byId('thickenValSlider').addEventListener('input', function (e) { callRuby('update_create', { thicken_mm: Number(e.target.value) }); });
    byId('thickenValInput').addEventListener('change', function (e) { callRuby('update_create', { thicken_mm: Number(e.target.value) }); });
    document.querySelectorAll('#thickenDirGroup .seg-btn').forEach(function (btn) {
      btn.addEventListener('click', function () { callRuby('update_create', { direction: btn.getAttribute('data-tdir') }); });
    });
    byId('loftSegSlider').addEventListener('input', function (e) { callRuby('update_create', { loft_segments: Number(e.target.value) }); });
    byId('loftCapsToggle').addEventListener('click', function () {
      var cur = currentState && currentState.create ? currentState.create.closed_caps !== false : true;
      callRuby('update_create', { closed_caps: !cur });
    });
    byId('loftSoftenToggle').addEventListener('click', function () {
      var cur = currentState && currentState.create ? currentState.create.soften !== false : true;
      callRuby('update_create', { soften: !cur });
    });

    // Deform events
    document.querySelectorAll('#deformAxisGroup .seg-btn').forEach(function (btn) {
      btn.addEventListener('click', function () { callRuby('update_deform', { axis: btn.getAttribute('data-axis') }); });
    });
    byId('deformAmountSlider').addEventListener('input', function (e) { callRuby('update_deform', { amount: Number(e.target.value) }); });
    byId('deformAmountInput').addEventListener('change', function (e) { callRuby('update_deform', { amount: Number(e.target.value) }); });
    byId('deformStretchSlider').addEventListener('input', function (e) { callRuby('update_deform', { stretch_mm: Number(e.target.value) }); });
    byId('deformStretchInput').addEventListener('change', function (e) { callRuby('update_deform', { stretch_mm: Number(e.target.value) }); });
    byId('deformSegmentsSlider').addEventListener('input', function (e) { callRuby('update_deform', { segments: Number(e.target.value) }); });

    // Boolean & Slice events
    byId('keepCutterToggle').addEventListener('click', function () {
      var cur = currentState && currentState.boolean ? currentState.boolean.keep_cutter === true : false;
      callRuby('update_boolean', { keep_cutter: !cur });
    });
    byId('swapBooleanBtn').addEventListener('click', function () { callRuby('swap_boolean_targets'); });
    document.querySelectorAll('#sliceAxisGroup .seg-btn').forEach(function (btn) {
      btn.addEventListener('click', function () { callRuby('update_boolean', { slice_axis: btn.getAttribute('data-saxis') }); });
    });
    byId('slicePosSlider').addEventListener('input', function (e) { callRuby('update_boolean', { slice_pos: Number(e.target.value) }); });
    document.querySelectorAll('#sliceKeepGroup .seg-btn').forEach(function (btn) {
      btn.addEventListener('click', function () { callRuby('update_boolean', { slice_keep: btn.getAttribute('data-skeep') }); });
    });

    // Tools events
    document.querySelectorAll('[data-tool]').forEach(function (btn) {
      btn.addEventListener('click', function () { callRuby('update_tools', { action: btn.getAttribute('data-tool') }); });
    });
    document.querySelectorAll('#mirrorAxisGroup .seg-btn').forEach(function (btn) {
      btn.addEventListener('click', function () { callRuby('update_tools', { mirror_axis: btn.getAttribute('data-maxis') }); });
    });
    byId('mirrorCopyToggle').addEventListener('click', function () {
      var cur = currentState && currentState.tools ? currentState.tools.mirror_copy : true;
      callRuby('update_tools', { mirror_copy: !cur });
    });

    byId('applyBtn').addEventListener('click', function () { callRuby('apply_active'); });
    byId('ribbonApplyBtn').addEventListener('click', function () { callRuby('apply_active'); });
  }

  window.cadopsStudio = {
    render: render,
    showToast: showToast,
    getState: function () { return currentState; }
  };

  document.addEventListener('DOMContentLoaded', function () {
    buildGrid('bevelGrid');
    buildGrid('createGrid');
    buildGrid('deformGrid');
    buildGrid('booleanGrid');
    bindEvents();
    callRuby('panel_ready');
  });
}());
