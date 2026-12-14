/* sim_player.js - playback / scrubbing controller for the CNC 3D simulator.
   Uses window.SketSimKernel and, when present, window.SketSimRenderer. */
(function (global) {
  'use strict';

  var SPEEDS = [1, 5, 10, 25, 50];
  var PROGRESS_PER_SEC_1X = 0.045; // ~22 s for a full pass at 1x
  var HUD_INTERVAL_MS = 66;        // ~15 Hz
  var PRESETS = {
    iso: { yaw: -1.23, pitch: 0.78 },
    measure: { yaw: -Math.PI/2, pitch: 1.57079 },
    top: { yaw: 0, pitch: 1.52 },
    bottom: { yaw: 0, pitch: -1.52 },
    front: { yaw: 0, pitch: 0 }
  };

  function finite(v, fallback) {
    var n = typeof v === 'number' ? v : parseFloat(v);
    return isFinite(n) ? n : fallback;
  }
  function describe(err) { return err && err.message ? String(err.message) : String(err); }
  function clamp(v, lo, hi) { return v < lo ? lo : (v > hi ? hi : v); }
  function isBottom(v) { return String(v || 'top').toLowerCase().indexOf('bot') >= 0; }
  function nowMs() {
    return typeof performance !== 'undefined' && performance.now ? performance.now() : Date.now();
  }

  // Renderer APIs are still evolving; probe the common shapes and never throw.
  function callAny(obj, names, args) {
    if (!obj) return undefined;
    for (var i = 0; i < names.length; i++) {
      var fn = obj[names[i]];
      if (typeof fn === 'function') {
        try { return fn.apply(obj, args); } catch (e) { return undefined; }
      }
    }
    return undefined;
  }

  function createPlayer(config) {
    var cfg = config && typeof config === 'object' ? config : {};
    var canvas = cfg.canvas || null;
    var onHudUpdate = typeof cfg.onHudUpdate === 'function' ? cfg.onHudUpdate : null;
    var raf = typeof global.requestAnimationFrame === 'function'
      ? global.requestAnimationFrame.bind(global)
      : function (fn) { return setTimeout(function () { fn(nowMs()); }, 16); };
    var cancelRaf = typeof global.cancelAnimationFrame === 'function'
      ? global.cancelAnimationFrame.bind(global)
      : function (id) { clearTimeout(id); };

    var kernel = null, renderer = null, initError = '';
    var rafId = null, disposed = false, docListeners = [];
    var cam = null, sheetIndex = 0, side = 'top', focusPartId = null, combined = false;
    var sheet = {}, simulation = {}, tools = [], selectedToolpaths = [], material = 'plywood_hpl';
    var depthScaleView = 1;
    var widthMm = 1220, lengthMm = 2440, thicknessMm = 18, originX = 0, originY = 0;
    var total = 0, index = 0, frac = 0, progress = 0;
    var speed = 1, playing = false, lastResult = null;
    var layers = { stock: true, spoilboard: true, toolpath: false, cutter: true, collisions: true };
    var camera = { preset: 'iso', yaw: PRESETS.iso.yaw, pitch: PRESETS.iso.pitch, zoom: 1 };
    var scrap = { progressPct: 0, offsetX: 0, offsetY: 0, offsetZ: 0, hidden: false, dragMode: false };
    var lastTs = 0, lastHudAt = 0, needsRender = true, kernelToken = 0;
    var visibilityObserver = null;

    function resetScrapState(keepDrag) {
      scrap.progressPct = 0;
      scrap.offsetX = 0;
      scrap.offsetY = 0;
      scrap.offsetZ = 0;
      scrap.hidden = false;
      if (!keepDrag) scrap.dragMode = false;
    }

    function getScrapStatus() {
      var sep = kernel && typeof kernel.evaluateScrapSeparation === 'function'
        ? kernel.evaluateScrapSeparation()
        : { separable: false, hasTabs: false, reason: 'Simulasi belum siap.', mask: null };
      var available = !!kernel && total > 0;
      var atEnd = available && progress >= 0.999;
      var separable = atEnd && !!sep.separable;
      var reason = !available ? '' : (!atEnd ? 'Jalankan simulasi sampai 100% untuk menggeser bahan sisa.' : sep.reason);
      var moved = Math.abs(scrap.offsetX) > 0.5 || Math.abs(scrap.offsetY) > 0.5 || Math.abs(scrap.offsetZ) > 0.5;
      return {
        available: available,
        atEnd: atEnd,
        separable: separable,
        hasTabs: !!sep.hasTabs,
        reason: reason,
        progressPct: separable ? scrap.progressPct : 0,
        offsetX: separable ? scrap.offsetX : 0,
        offsetY: separable ? scrap.offsetY : 0,
        offsetZ: separable ? scrap.offsetZ : 0,
        hidden: separable ? scrap.hidden : false,
        dragMode: separable ? scrap.dragMode : false,
        moved: separable && moved,
        mask: sep.mask || null
      };
    }

    function syncScrapToRenderer(skipRender) {
      if (!renderer || typeof renderer.setScrapState !== 'function') return;
      var st = getScrapStatus();
      renderer.setScrapState({
        mask: st.separable ? st.mask : null,
        offsetX: st.offsetX,
        offsetY: st.offsetY,
        offsetZ: st.offsetZ,
        hidden: st.hidden,
        dragMode: st.dragMode
      }, skipRender);
    }

    // app.js normalizes collisions; expose both spellings so either key works.
    function normalizeCollisions(list) {
      return (Array.isArray(list) ? list : []).map(function (c) {
        var o = c && typeof c === 'object' ? c : {};
        var pos = o.position_mm !== undefined ? o.position_mm : (o.position !== undefined ? o.position : o.pos);
        var seg = o.seg_index !== undefined ? o.seg_index : o.segIndex;
        var copy = Object.assign({}, o);
        copy.position = pos; copy.position_mm = pos;
        copy.segIndex = seg; copy.seg_index = seg;
        return copy;
      });
    }

    function resolveActiveTool() {
      var seg = lastResult && lastResult.activeSegment;
      var segTool = seg && seg.tool && typeof seg.tool === 'object' ? seg.tool : null;
      var id = seg && (seg.tool_id || seg.toolId) || (segTool && segTool.id);
      var num = seg && (seg.tool_number || seg.toolNumber) || (segTool && segTool.number);
      for (var i = 0; i < tools.length; i++) {
        var t = tools[i];
        if (!t || typeof t !== 'object') continue;
        if (id != null && (String(t.id) === String(id) || String(t.tool_id) === String(id))) return t;
        if (num != null && String(t.number) === String(num)) return t;
      }
      if (segTool) return segTool;
      return tools.length ? tools[0] : null;
    }

    function canvasHidden() {
      if (disposed) return true;
      if (global.document && global.document.hidden) return true;
      if (!canvas) return false;
      if (canvas.hidden || (canvas.style && canvas.style.display === 'none')) return true;
      if (canvas.isConnected === false) return true;
      if (canvas.style && canvas.style.visibility === 'hidden') return true;
      if (global.getComputedStyle) {
        for (var node = canvas; node && node.nodeType === 1; node = node.parentElement) {
          var style;
          try { style = global.getComputedStyle(node); } catch (e) { style = null; }
          if (style && (style.display === 'none' || style.visibility === 'hidden' || style.contentVisibility === 'hidden')) return true;
        }
      }
      return false;
    }
    function cancelLoop() {
      if (rafId !== null) { try { cancelRaf(rafId); } catch (e) {} rafId = null; }
    }
    function schedule() {
      if (disposed || rafId !== null || canvasHidden()) return;
      rafId = raf(tick);
    }

    function buildHud() {
      return {
        ready: !!kernel, rendererMode: renderer && renderer.mode,
        depthScaleView: depthScaleView,
        playing: playing,
        speed: speed,
        percent: progress * 100,
        progress: progress,
        currentIndex: index,
        currentSegIndex: index,
        activeTool: resolveActiveTool(),
        totalSegments: total,
        elapsedSec: lastResult ? lastResult.elapsedSec : 0,
        pos: lastResult ? lastResult.machinePos : [0, 0, 0],
        activeSegment: lastResult ? lastResult.activeSegment : null,
        collisionsUpToNow: lastResult ? lastResult.collisionsUpToNow : 0,
        aborted: !!(lastResult && lastResult.aborted),
        collisions: normalizeCollisions(kernel ? kernel.collisions : []),
        simReports: cam ? cam.sim_reports : [],
        initError: initError,
        material: material,
        sheetIndex: sheetIndex,
        side: side,
        focusPartId: focusPartId,
        combinedDoubleSided: combined,
        widthMm: widthMm, lengthMm: lengthMm, thicknessMm: thicknessMm,
        gridW: kernel ? kernel.gridW : 0, gridH: kernel ? kernel.gridH : 0,
        cellW: kernel ? kernel.cellW : 0, cellH: kernel ? kernel.cellH : 0,
        layers: Object.assign({}, layers),
        camera: Object.assign({}, camera),
        scrap: getScrapStatus(),
        summary: cam ? cam.summary : null,
        safetyChecks: cam ? cam.safety_checks : []
      };
    }

    function emitHud(force) {
      if (!onHudUpdate) return;
      var t = nowMs();
      if (!force && t - lastHudAt < HUD_INTERVAL_MS) return;
      lastHudAt = t;
      onHudUpdate(buildHud());
    }

    function viewState() {
      return {
        canvas: canvas,
        kernel: kernel,
        camResult: cam,
        sheet: sheet,
        simulation: simulation,
        toolpaths: selectedToolpaths,
        tools: tools,
        sheetIndex: sheetIndex,
        side: side,
        focusPartId: focusPartId,
        combinedDoubleSided: combined,
        widthMm: widthMm, lengthMm: lengthMm, thicknessMm: thicknessMm,
        originX: originX, originY: originY,
        gridW: kernel ? kernel.gridW : 0, gridH: kernel ? kernel.gridH : 0,
        cellW: kernel ? kernel.cellW : 0, cellH: kernel ? kernel.cellH : 0,
        depthScaleView: depthScaleView,
        topDepths: kernel ? kernel.topDepths : null,
        bottomDepths: kernel ? kernel.bottomDepths : null,
        dirtyRect: kernel ? kernel.dirtyRect : null,
        isThrough: kernel ? kernel.isThrough : null,
        pos: lastResult ? lastResult.pos : [0, 0, 0],
        activeSegment: lastResult ? lastResult.activeSegment : null,
        activeIndex: index, currentSegIndex: index, segmentIndex: index, fraction: frac,
        activeTool: resolveActiveTool(),
        progress: progress, percent: progress * 100, speed: speed, playing: playing,
        totalSegments: total,
        collisions: normalizeCollisions(kernel ? kernel.collisions : []),
        collisionsUpToNow: lastResult ? lastResult.collisionsUpToNow : 0,
        simReports: cam ? cam.sim_reports : [],
        initError: initError,
        material: material,
        layers: Object.assign({}, layers),
        camera: Object.assign({}, camera),
        scrap: getScrapStatus(),
        presets: PRESETS
      };
    }

    function renderFrame() {
      var state = viewState();
      callAny(renderer, ['render', 'update', 'draw', 'renderFrame'], [state]);
      needsRender = false;
    }

    function applyCameraToRenderer() {
      if (!renderer) return;
      if (PRESETS[camera.preset]) callAny(renderer, ['setCameraPreset'], [camera.preset]);
      else callAny(renderer, ['setCameraPreset'], [{ preset: camera.preset, yaw: camera.yaw, pitch: camera.pitch, zoom: camera.zoom, panX: camera.panX, panY: camera.panY }]);
    }

    function initRenderer() {
      var R = global.SketSimRenderer;
      initError = '';
      if (renderer && typeof renderer.dispose === 'function') {
        try { renderer.dispose(); } catch (e) { initError = 'Renderer dispose failed: ' + describe(e); }
      }
      renderer = null;
      if (!R) { initError = initError || 'SketSimRenderer unavailable'; return; }
      try {
        if (typeof R.createRenderer === 'function') renderer = R.createRenderer(canvas);
        else if (typeof R.Renderer === 'function') renderer = new R.Renderer(canvas);
        else if (typeof R === 'function') renderer = new R(canvas);
        else if (typeof R.init === 'function') renderer = R.init(canvas) || R;
        else renderer = R;
      } catch (e) { initError = 'Renderer init failed: ' + describe(e); renderer = null; }
      if (!renderer) return;
      if (renderer.initError) initError = initError || String(renderer.initError);
      try {
        if (typeof renderer.setData === 'function') renderer.setData(kernel, kernel ? kernel.collisions : []);
        else callAny(renderer, ['setKernel'], [kernel]);
      } catch (e) { initError = 'Renderer setData failed: ' + describe(e); }
      callAny(renderer, ['setOnScrapChange'], [function (next) {
        if (!next || !getScrapStatus().separable) return;
        scrap.offsetX = finite(next.offsetX, 0);
        scrap.offsetY = finite(next.offsetY, 0);
        scrap.offsetZ = finite(next.offsetZ, 0);
        var maxSpan = Math.max(1, Math.hypot(widthMm * 0.28, lengthMm * 0.08));
        scrap.progressPct = clamp(Math.round(Math.hypot(scrap.offsetX, scrap.offsetY) / maxSpan * 100), 0, 100);
        emitHud(true);
      }]);
      syncScrapToRenderer(true);
      applyCameraToRenderer();
    }

    function setPositionFromProgress(p) {
      progress = clamp(finite(p, 0), 0, 1);
      if (total > 0 && progress < 1) {
        var si = progress * total;
        index = clamp(Math.floor(si), 0, total - 1);
        frac = clamp(si - index, 0, 1);
      } else if (total > 0) {
        index = total - 1;
        frac = 1;
      } else {
        index = 0;
        frac = 0;
      }
    }

    function rebuild() {
      if (!kernel) { syncScrapToRenderer(true); renderFrame(); return; }
      try { lastResult = kernel.seekToSegment(index, frac); }
      catch (e) { lastResult = { pos: [0, 0, 0], activeSegment: null, collisionsUpToNow: 0, dirtyRect: null, aborted: false }; }
      if (lastResult && lastResult.aborted) {
        playing = false;
        index = finite(lastResult.appliedIndex, index);
        frac = finite(lastResult.appliedFrac, frac);
        progress = total > 0 ? clamp((index + frac) / total, 0, 1) : 0;
      }
      syncScrapToRenderer(true);
      renderFrame();
    }

    function tick(ts) {
      rafId = null;
      if (canvasHidden()) return; // paused while hidden; visibilitychange resumes it
      var dt = lastTs ? Math.min(0.05, (ts - lastTs) / 1000) : 0.016;
      lastTs = ts;
      if (playing && kernel && total > 0) {
        var next = progress + dt * PROGRESS_PER_SEC_1X * speed;
        if (next >= 1) { next = 1; playing = false; }
        setPositionFromProgress(next);
        rebuild();
        if (!playing) emitHud(true);
      } else if (needsRender) {
        renderFrame();
      }
      emitHud(false);
      schedule();
    }

    function pause() { playing = false; emitHud(true); }
    function play() {
      if (!kernel || total <= 0) return;
      resetScrapState(false);
      if (progress >= 1) setPositionFromProgress(0);
      playing = true;
      lastTs = 0;
      schedule();
      emitHud(true);
    }
    function togglePlay() { if (playing) pause(); else play(); }

    function setSpeed(mult) {
      var v = finite(mult, speed);
      if (!(v > 0)) v = 1;
      var nearest = SPEEDS[0];
      SPEEDS.forEach(function (s) { if (Math.abs(s - v) < Math.abs(nearest - v)) nearest = s; });
      speed = nearest;
      emitHud(true);
    }

    function seekPercent(pct) {
      var p = clamp(finite(pct, 0), 0, 100);
      if (p >= 100) playing = false;
      else resetScrapState(false);
      setPositionFromProgress(p / 100);
      rebuild();
      emitHud(true);
    }

    function stepNext() {
      if (!total) return;
      pause();
      if (frac >= 1) index = clamp(index + 1, 0, total - 1);
      frac = 1;
      progress = total > 0 ? (index + frac) / total : 0;
      rebuild();
      emitHud(true);
    }
    function stepPrev() {
      if (!total) return;
      pause();
      resetScrapState(false);
      if (frac > 0) frac = 0;
      else if (index > 0) { index = index - 1; frac = 1; }
      progress = total > 0 ? (index + frac) / total : 0;
      rebuild();
      emitHud(true);
    }

    function jumpToOperation(passId) {
      if (!kernel) return false;
      var wanted = String(passId);
      var target = null;
      kernel.passes.some(function (p) {
        if (String(p.passId) === wanted || String(p.operation) === wanted || String(p.label) === wanted) {
          target = p; return true;
        }
        return false;
      });
      if (!target) return false;
      pause();
      resetScrapState(false);
      index = clamp(target.startIndex, 0, Math.max(0, total - 1));
      frac = 0;
      progress = total > 0 ? index / total : 0;
      rebuild();
      emitHud(true);
      return true;
    }

    function jumpToNextCollision() {
      if (!kernel || !kernel.collisions) return null;
      var found = null;
      var passes = Array.isArray(kernel.passes) ? kernel.passes : [];
      var all = [];
      var seen = Object.create(null);
      function pushMapped(rawObj, gIdx, pId) {
        if (!isFinite(gIdx) || gIdx < 0 || gIdx >= total) return;
        var kKey = String(rawObj.kind || '') + '|' + String(pId || '') + '|' + gIdx;
        if (seen[kKey]) return;
        seen[kKey] = true;
        var mapped = Object.assign({}, rawObj, { segIndex: gIdx, seg_index: gIdx });
        all.push({ raw: mapped, segIndex: gIdx });
      }
      normalizeCollisions(kernel.collisions).forEach(function (c) {
        var idx = finite(c.segIndex, finite(c.seg_index, finite(c.segment_index, NaN)));
        pushMapped(c, idx, c.passId || c.pass_id || '');
      });
      if (cam && Array.isArray(cam.sim_reports)) cam.sim_reports.forEach(function (report) {
        if (report && report.sheet_index != null && Number(report.sheet_index) !== sheetIndex) return;
        var reportSide = report && report.side ? (isBottom(report.side) ? 'bottom' : 'top') : null;
        if (!combined && reportSide && reportSide !== side) return;
        var reports = report && Array.isArray(report.collisions) ? report.collisions : [];
        reports.forEach(function (c) {
          if (!c || typeof c !== 'object') return;
          var passId = String(c.pass_id || c.passId || '');
          var cSide = String(c.side || (report && report.side) || 'top').toLowerCase().indexOf('bot') >= 0 ? 'bottom' : 'top';
          if (!combined && cSide !== side) return;
          var localIdx = finite(c.seg_index, finite(c.segIndex, finite(c.segment_index, NaN)));
          var globalIdx = NaN;
          if (passId && isFinite(localIdx) && localIdx >= 0) {
            for (var pi = 0; pi < passes.length; pi++) {
              var p = passes[pi];
              if (p && p.passId === passId && p.side === cSide &&
                  (p.sheetIndex == null || p.sheetIndex === sheetIndex)) {
                var cand = p.startIndex + localIdx;
                if (cand <= p.endIndex) { globalIdx = cand; break; }
              }
            }
          } else if (!passId && isFinite(localIdx) && localIdx >= 0) {
            var rem = localIdx;
            for (var si = 0; si < passes.length; si++) {
              var sp = passes[si];
              if (!sp || sp.side !== cSide || (sp.sheetIndex != null && sp.sheetIndex !== sheetIndex)) continue;
              var count = sp.endIndex - sp.startIndex + 1;
              if (count > 0) {
                if (rem < count) { globalIdx = sp.startIndex + rem; break; }
                rem -= count;
              }
            }
          }
          pushMapped(c, globalIdx, passId);
        });
      });
      all.sort(function (a, b) { return a.segIndex - b.segIndex; });
      all.some(function (c) {
        if (c.segIndex > index || (c.segIndex === index && frac < 1)) { found = c.raw; return true; }
        return false;
      });
      if (!found) return null;
      pause();
      resetScrapState(false);
      index = clamp(found.segIndex, 0, Math.max(0, total - 1));
      frac = 1;
      progress = total > 0 ? (index + frac) / total : 0;
      rebuild();
      emitHud(true);
      return found;
    }

    function setLayer(name, visible) {
      layers[String(name)] = !!visible;
      callAny(renderer, ['setLayer', 'setLayerVisible'], [String(name), layers[String(name)]]);
      callAny(renderer, ['setLayers'], [layers]);
      needsRender = true;
      renderFrame();
      emitHud(true);
    }

    function setCameraPreset(preset) {
      if (preset && typeof preset === 'object') {
        camera.yaw = finite(preset.yaw, camera.yaw);
        camera.pitch = finite(preset.pitch, camera.pitch);
        camera.zoom = finite(preset.zoom, camera.zoom);
        if (preset.panX !== undefined) camera.panX = finite(preset.panX, camera.panX);
        if (preset.panY !== undefined) camera.panY = finite(preset.panY, camera.panY);
        camera.preset = PRESETS[preset.preset] ? String(preset.preset) : 'custom';
      } else {
        var key = String(preset || 'iso');
        var p = PRESETS[key] || PRESETS.iso;
        camera.yaw = p.yaw;
        camera.pitch = p.pitch;
        camera.zoom = 1;
        camera.panX = 0;
        camera.panY = 0;
        camera.preset = PRESETS[key] ? key : 'iso';
      }
      if (camera.preset === 'measure') {
        resetScrapState(false);
        syncScrapToRenderer(true);
      }
      applyCameraToRenderer();
      needsRender = true;
      renderFrame();
      emitHud(true);
    }

    function clear() {
      pause();
      resetScrapState(false);
      initError = '';
      if (renderer && typeof renderer.dispose === 'function') {
        try { renderer.dispose(); } catch (e) { initError = 'Renderer dispose failed: ' + describe(e); }
      }
      cam = null; kernel = null; renderer = null; lastResult = null;
      selectedToolpaths = []; tools = [];
      total = 0; index = 0; frac = 0; progress = 0;
      kernelToken++;
      renderFrame();
      emitHud(true);
    }

    function load(result, options) {
      var opt = options && typeof options === 'object' ? options : {};
      cam = result && typeof result === 'object' ? result : null;
      sheetIndex = Math.max(0, Math.round(finite(opt.sheetIndex, 0)));
      side = isBottom(opt.side) ? 'bottom' : 'top';
      focusPartId = opt.focusPartId == null ? null : String(opt.focusPartId);
      combined = !!opt.combinedDoubleSided;

      var sheets = cam && Array.isArray(cam.sheets) ? cam.sheets : [];
      sheet = sheets.find(function (s, i) { return Number(s.sheet_index ?? i) === sheetIndex; }) || {};
      simulation = cam && cam.simulation && typeof cam.simulation === 'object' ? cam.simulation : {};
      widthMm = finite(sheet.width_mm, finite(simulation.width_mm, 1220));
      lengthMm = finite(sheet.length_mm, finite(simulation.length_mm, 2440));
      var pieceThickness = 0;
      (Array.isArray(sheet.pieces) ? sheet.pieces : []).forEach(function (p) {
        pieceThickness = Math.max(pieceThickness, finite(p && p.thickness_mm, 0));
      });
      // The legacy simulation summary represents sheet zero only.
      var report = (cam.sim_reports || []).find(function (r) { return r.grid && Number(r.sheet_index) === sheetIndex; });
      var grid = report ? report.grid : (Number(simulation.sheet_index || 0) === sheetIndex ? simulation : {});
      thicknessMm = pieceThickness || finite(grid.thickness_mm, 18);
      var flipAxis = String(opt.flipAxis || 'x').toLowerCase();
      originX = 0;
      originY = 0;

      var lib = global.SketToolLibrary && global.SketToolLibrary.tools;
      tools = (Array.isArray(opt.tools) && opt.tools.length) ? opt.tools
        : (cam && Array.isArray(cam.tools) && cam.tools.length) ? cam.tools
        : (Array.isArray(global.SKET_TOOLS) ? global.SKET_TOOLS
        : (Array.isArray(lib) ? lib : []));
      material = String(opt.material || (cam && cam.material) || 'plywood_hpl');

      selectedToolpaths = (cam && Array.isArray(cam.toolpaths) ? cam.toolpaths : []).filter(function (tp) {
        if (!tp || typeof tp !== 'object') return false;
        if (tp.sheet_index != null && Number(tp.sheet_index) !== sheetIndex) return false;
        return combined || (isBottom(tp.side) ? 'bottom' : 'top') === side;
      });

      var focusPiece = null;
      if (focusPartId && Array.isArray(sheet.pieces)) {
        for (var i = 0; i < sheet.pieces.length; i++) {
          var p = sheet.pieces[i];
          if (!p || (opt.focusPieceIndex >= 0 ? i !== opt.focusPieceIndex : String(p.part_id || p.id) !== focusPartId)) continue;
          focusPiece = {
            x_mm: finite(p.x_mm, 0), y_mm: finite(p.y_mm, 0),
            width_mm: finite(p.width_mm, 0),
            height_mm: finite(p.height_mm, 0)
          };
          if (!combined && side === 'bottom') {
            if (flipAxis === 'y') focusPiece.y_mm = lengthMm - focusPiece.y_mm - focusPiece.height_mm;
            else focusPiece.x_mm = widthMm - focusPiece.x_mm - focusPiece.width_mm;
          }
          originX = focusPiece.x_mm;
          originY = focusPiece.y_mm;
          break;
        }
      }

      var rawOvercut = opt.overcut_mm !== undefined ? opt.overcut_mm
        : (opt.overcutMm !== undefined ? opt.overcutMm
        : (cam && cam.overcut_mm !== undefined ? cam.overcut_mm
        : (cam && cam.overcutMm !== undefined ? cam.overcutMm : 0)));
      kernel = null;
      var K = global.SketSimKernel;
      if (K && typeof K.createKernel === 'function') {
        kernel = K.createKernel({
          widthMm: widthMm, lengthMm: lengthMm, thicknessMm: thicknessMm,
          originX: originX, originY: originY, material: material,
          sheetWidthMm: widthMm, sheetLengthMm: lengthMm,
          sheetIndex: sheetIndex,
          side: side,
          pieces: Array.isArray(sheet.pieces) ? sheet.pieces : [],
          toolpaths: selectedToolpaths, tools: tools,
          doubleSided: combined, focusPiece: focusPiece, flipAxis: flipAxis,
          overcutMm: rawOvercut,
          simReports: cam && Array.isArray(cam.sim_reports) ? cam.sim_reports : []
        });
      }
      if (kernel) { originX = kernel.originX; originY = kernel.originY; }
      kernelToken++;
      total = kernel ? kernel.totalSegments : 0;
      playing = false;
      resetScrapState(false);
      setPositionFromProgress(0);
      initRenderer();
      rebuild();
      emitHud(true);
      return player;
    }

    function dispose() {
      if (disposed) return;
      disposed = true;
      cancelLoop();
      docListeners.forEach(function (l) {
        try { if (global.document) global.document.removeEventListener(l[0], l[1]); } catch (e) {}
      });
      docListeners = [];
      if (visibilityObserver) { try { visibilityObserver.disconnect(); } catch (e) {} visibilityObserver = null; }
      if (renderer && typeof renderer.dispose === 'function') {
        try { renderer.dispose(); } catch (e) {}
      }
      renderer = null; kernel = null; cam = null;
    }

    var player = {
      load: load,
      play: play, pause: pause, togglePlay: togglePlay, setSpeed: setSpeed,
      seekPercent: seekPercent, stepNext: stepNext, stepPrev: stepPrev,
      jumpToOperation: jumpToOperation, jumpToNextCollision: jumpToNextCollision,
      setDepthScaleView: function (value) {
        depthScaleView = [1, 4, 8].includes(Number(value)) ? Number(value) : 1;
        renderFrame();
        emitHud(true);
      },
      setLayer: setLayer, setCameraPreset: setCameraPreset, clear: clear,
      setScrapSeparation: function (pct) {
        if (!getScrapStatus().separable) return false;
        var p = clamp(finite(pct, 0), 0, 100);
        scrap.progressPct = p;
        scrap.offsetX = Math.round(widthMm * 0.28 * (p / 100));
        scrap.offsetY = Math.round(lengthMm * 0.08 * (p / 100));
        scrap.offsetZ = Math.round(Math.max(12, thicknessMm * 1.1) * (p / 100));
        syncScrapToRenderer(false);
        emitHud(true);
        return true;
      },
      setScrapHidden: function (hidden) {
        if (!getScrapStatus().separable) return false;
        scrap.hidden = !!hidden;
        if (scrap.hidden) scrap.dragMode = false;
        syncScrapToRenderer(false);
        emitHud(true);
        return true;
      },
      setScrapDragMode: function (enabled) {
        if (!getScrapStatus().separable) return false;
        scrap.dragMode = !!enabled;
        if (scrap.dragMode) {
          scrap.hidden = false;
          if (camera.preset === 'measure') {
            camera.preset = 'iso';
            camera.yaw = PRESETS.iso.yaw;
            camera.pitch = PRESETS.iso.pitch;
            applyCameraToRenderer();
          }
        }
        syncScrapToRenderer(false);
        emitHud(true);
        return true;
      },
      resetScrap: function () {
        resetScrapState(false);
        syncScrapToRenderer(false);
        emitHud(true);
      },
      resize: function () { callAny(renderer, ['resize'], []); },
      flushDetailNow: function () {
        if (renderer) callAny(renderer, ['renderFrame'], [Object.assign(viewState(), { forceDetail: true })]);
      },
      getRendererStats: function () {
        return renderer && typeof renderer.getStats === 'function' ? renderer.getStats() : null;
      },
      dispose: dispose,
      inspectStock: function (x,y) { return renderer?.inspectStock?.(x,y) || null; },
      getKernel: function () { return kernel; },
      getState: buildHud
    };

    if (global.document && typeof global.document.addEventListener === 'function') {
      var onVisibility = function () {
        if (global.document.hidden) cancelLoop(); else { lastTs = 0; schedule(); }
      };
      global.document.addEventListener('visibilitychange', onVisibility);
      docListeners.push(['visibilitychange', onVisibility]);
      if (typeof global.MutationObserver === 'function' && global.document.documentElement) {
        visibilityObserver = new global.MutationObserver(function () {
          if (canvasHidden()) cancelLoop();
          else { lastTs = 0; if (needsRender) renderFrame(); schedule(); }
        });
        visibilityObserver.observe(global.document.documentElement, { attributes: true, childList: true, subtree: true, attributeFilter: ['class', 'style', 'hidden'] });
      }
    }

    needsRender = true;
    schedule();
    return player;
  }

  global.SketSimPlayer = { createPlayer: createPlayer, SPEEDS: SPEEDS, PRESETS: PRESETS };
})(typeof window !== 'undefined' ? window : (typeof globalThis !== 'undefined' ? globalThis : this));
