/* sim_kernel.js - dual heightfield carving kernel for the CNC 3D simulator.
   Self-contained (no dependencies). Depths are 0.01 mm units; 0 means uncut. */
(function (global) {
  'use strict';

  var DEPTH_SCALE = 100;      // 0.01 mm per stored unit
  var MAX_DEPTH_UNITS = 60000; // 600 mm ceiling, keeps Uint16 math finite
  var MAX_W = 512;
  var MAX_H = 1024;
  var FULL_CELL_MM = 2.0;
  var FOCUS_CELL_MM = 0.5;

  // Accept numbers and numeric strings; never let NaN/Infinity escape.
  function finite(v, fallback) {
    var n = typeof v === 'number' ? v : parseFloat(v);
    return isFinite(n) ? n : fallback;
  }
  function clamp(v, lo, hi) { return v < lo ? lo : (v > hi ? hi : v); }

  // Mirrors Rust sim_engine::tool_z_offset: end_mill 0, ball_nose R-sqrt(R^2-r^2),
  // v_bit r/tan(angle/2), drill r/tan(59deg). Degenerate input returns 0, never NaN.
  function toolZOffset(tool, radialDistMm) {
    var t = tool && typeof tool === 'object' ? tool : {};
    var r = Math.max(0, finite(radialDistMm, 0));
    var dia = finite(t.diameter_mm, finite(t.diameter, finite(t.dia, 0)));
    if (!(dia > 0)) return 0;
    var radius = dia * 0.5;
    var type = String(t.tool_type || t.type || t.kind || 'end_mill').toLowerCase();
    var out = 0;
    if (type === 'v_bit' || type === 'vbit' || type === 'v' || type === 'vcarve' || type === 'v-carve') {
      var angle = clamp(finite(t.v_angle_deg, finite(t.v_angle, 90)), 15, 150);
      var tan = Math.tan(angle * 0.5 * Math.PI / 180);
      tan = isFinite(tan) && tan > 0 ? Math.max(0.1, tan) : 0.1;
      out = r / tan;
    } else if (type === 'drill') {
      out = r / Math.tan(59 * Math.PI / 180);
    } else if (type === 'ball_nose' || type === 'ball' || type === 'ballnose') {
      out = r >= radius ? radius : radius - Math.sqrt(Math.max(0, radius * radius - r * r));
    }
    return isFinite(out) ? out : 0;
  }

  function normalizeTool(raw) {
    var o = raw && typeof raw === 'object' ? raw : {};
    var type = String(o.tool_type || o.type || o.kind || '').toLowerCase();
    if (type === 'flat' || type === 'endmill' || type === 'end' || type === 'surfacing') type = 'end_mill';
    else if (type === 'vbit' || type === 'v' || type === 'vcarve' || type === 'v-carve') type = 'v_bit';
    else if (type === 'ball' || type === 'ballnose') type = 'ball_nose';
    if (!type) type = 'end_mill';
    var dia = finite(o.diameter_mm, finite(o.diameter, finite(o.dia, 6)));
    if (!(dia > 0)) dia = 6; // degenerate tool: safe substitute, no NaN
    return {
      id: o.id == null ? '' : String(o.id),
      tool_type: type,
      diameter_mm: Math.min(200, dia),
      v_angle_deg: finite(o.v_angle_deg, finite(o.v_angle, 90)),
      flute_length_mm: Math.max(0, finite(o.flute_length_mm, 20))
    };
  }

  function lookupTool(tools, id, number) {
    for (var i = 0; i < tools.length; i++) {
      var t = tools[i];
      if (!t || typeof t !== 'object') continue;
      if (id != null && (String(t.id) === String(id) || String(t.tool_id) === String(id))) return t;
      if (number != null && String(t.number) === String(number)) return t;
    }
    return null;
  }

  // Resolve a tool from the library, pass fields or segment overrides (prototype data
  // carries dia/type directly; backend data carries tool_id only).
  function resolveTool(pass, seg, tools) {
    var p = pass || {}, s = seg || {};
    var found = lookupTool(tools, p.tool_id || s.tool_id, p.tool_number || s.tool_number);
    var raw = {};
    if (found) Object.assign(raw, found);
    if (p.tool && typeof p.tool === 'object') Object.assign(raw, p.tool);
    if (s.tool && typeof s.tool === 'object') Object.assign(raw, s.tool);
    if (s.diameter_mm != null) raw.diameter_mm = s.diameter_mm;
    else if (s.dia != null) raw.diameter_mm = s.dia;
    else if (p.diameter_mm != null && raw.diameter_mm == null) raw.diameter_mm = p.diameter_mm;
    if (s.tool_type != null) raw.tool_type = s.tool_type;
    else if (s.type != null) raw.tool_type = s.type;
    if (s.v_angle_deg != null) raw.v_angle_deg = s.v_angle_deg;
    else if (s.v_angle != null) raw.v_angle_deg = s.v_angle;
    if (p.v_angle_deg != null && raw.v_angle_deg == null) raw.v_angle_deg = p.v_angle_deg;
    return normalizeTool(raw);
  }

  function vec3(v) {
    var a = Array.isArray(v) ? v : [];
    return [finite(a[0], 0), finite(a[1], 0), finite(a[2], 0)];
  }

  function flatten(toolpaths, tools) {
    var segments = [], passes = [];
    (Array.isArray(toolpaths) ? toolpaths : []).forEach(function (pass, pi) {
      if (!pass || typeof pass !== 'object') return;
      var segs = Array.isArray(pass.segments) ? pass.segments : [];
      var passId = pass.id == null ? 'pass_' + pi : String(pass.id);
      var side = String(pass.side || segs[0] && segs[0].side || 'top').toLowerCase().indexOf('bot') >= 0 ? 'bottom' : 'top';
      var start = segments.length;
      segs.forEach(function (seg, si) {
        if (!seg || typeof seg !== 'object') return;
        var kind = String(seg.move_kind || seg.kind || 'cut').toLowerCase();
        var segSide = String(seg.side || side).toLowerCase().indexOf('bot') >= 0 ? 'bottom' : 'top';
        segments.push({
          index: segments.length,
          passIndex: pi,
          passId: passId,
          side: segSide,
          operation: String(pass.operation || ''),
          label: String(pass.label || ''),
          moveKind: kind,
          from: vec3(seg.from),
          to: vec3(seg.to),
          tool: resolveTool(pass, seg, tools)
        });
      });
      passes.push({
        passId: passId,
        startIndex: start,
        endIndex: segments.length - 1,
        side: side,
        operation: String(pass.operation || ''),
        label: String(pass.label || '')
      });
    });
    return { segments: segments, passes: passes };
  }

  function validFocus(f) {
    if (!f || typeof f !== 'object') return null;
    var w = finite(f.width_mm, finite(f.width, 0));
    var h = finite(f.height_mm, finite(f.height, 0));
    if (!(w > 0) || !(h > 0)) return null;
    return {
      x_mm: finite(f.x_mm, finite(f.x, 0)),
      y_mm: finite(f.y_mm, finite(f.y, 0)),
      width_mm: w,
      height_mm: h
    };
  }

  function createKernel(opts) {
    var o = opts && typeof opts === 'object' ? opts : {};
    var focus = validFocus(o.focusPiece);
    var thickness = clamp(finite(o.thicknessMm, 18), 0.1, 200);
    var maxW = clamp(Math.round(finite(o.maxW, MAX_W)), 1, MAX_W);
    var maxH = clamp(Math.round(finite(o.maxH, MAX_H)), 1, MAX_H);
    var widthMm = finite(o.widthMm, 0);
    var lengthMm = finite(o.lengthMm, 0);
    var originX = finite(o.originX, 0);
    var originY = finite(o.originY, 0);
    var cellTarget = FULL_CELL_MM;

    if (focus) {
      // Shrink the margin when necessary so focus mode still reaches <= 0.5 mm/cell.
      var roomX = Math.max(0, (maxW * FOCUS_CELL_MM - focus.width_mm) * 0.5);
      var roomY = Math.max(0, (maxH * FOCUS_CELL_MM - focus.height_mm) * 0.5);
      var margin = Math.min(3, roomX, roomY);
      widthMm = focus.width_mm + 2 * margin;
      lengthMm = focus.height_mm + 2 * margin;
      originX = focus.x_mm - margin;
      originY = focus.y_mm - margin;
      cellTarget = FOCUS_CELL_MM;
    }
    if (!(widthMm > 0)) widthMm = 1;
    if (!(lengthMm > 0)) lengthMm = 1;

    var gridW = clamp(Math.ceil(widthMm / cellTarget), 1, maxW);
    var gridH = clamp(Math.ceil(lengthMm / cellTarget), 1, maxH);
    var cellW = widthMm / gridW;
    var cellH = lengthMm / gridH;
    var doubleSided = !!o.doubleSided;
    var topDepths = new Uint16Array(gridW * gridH);
    var bottomDepths = doubleSided ? new Uint16Array(gridW * gridH) : null;
    var maxUnits = Math.min(MAX_DEPTH_UNITS, Math.round((thickness + 2) * DEPTH_SCALE));

    var built = flatten(o.toolpaths, o.tools);
    var segments = built.segments;
    var total = segments.length;
    var interval = Math.max(60, Math.floor(total / 20));
    var keyframes = [];
    var collisions = [];
    var collisionCount = 0;
    var dirty = { minX: gridW, minY: gridH, maxX: -1, maxY: -1 };
    var pos = total ? segments[0].from.slice() : [0, 0, 0];
    var activeSegment = total ? segments[0] : null;

    function resetDirty() {
      dirty.minX = gridW; dirty.minY = gridH; dirty.maxX = -1; dirty.maxY = -1;
    }
    function markDirty(gx, gy) {
      if (gx < dirty.minX) dirty.minX = gx;
      if (gx > dirty.maxX) dirty.maxX = gx;
      if (gy < dirty.minY) dirty.minY = gy;
      if (gy > dirty.maxY) dirty.maxY = gy;
    }
    function dirtyCopy() {
      return { minX: dirty.minX, minY: dirty.minY, maxX: dirty.maxX, maxY: dirty.maxY };
    }

    function stamp(px, py, pz, tool, side) {
      if (!(pz < 0)) return;
      var r = tool.diameter_mm * 0.5;
      var minGX = Math.max(0, Math.floor((px - r - originX) / cellW));
      var maxGX = Math.min(gridW - 1, Math.ceil((px + r - originX) / cellW));
      var minGY = Math.max(0, Math.floor((py - r - originY) / cellH));
      var maxGY = Math.min(gridH - 1, Math.ceil((py + r - originY) / cellH));
      var arr = side === 'bottom' && bottomDepths ? bottomDepths : topDepths;
      for (var gy = minGY; gy <= maxGY; gy++) {
        var dy = originY + (gy + 0.5) * cellH - py;
        for (var gx = minGX; gx <= maxGX; gx++) {
          var dx = originX + (gx + 0.5) * cellW - px;
          var dist = Math.sqrt(dx * dx + dy * dy);
          if (dist > r) continue;
          var effZ = pz + toolZOffset(tool, dist);
          if (!(effZ < 0)) continue;
          var units = Math.round(-effZ * DEPTH_SCALE);
          if (!(units > 0)) continue;
          if (units > maxUnits) units = maxUnits;
          var idx = gy * gridW + gx;
          if (units > arr[idx]) { arr[idx] = units; markDirty(gx, gy); }
        }
      }
    }

    function detectCollision(seg, tEnd) {
      var a = seg.from, b = seg.to;
      var dx = (b[0] - a[0]) * tEnd, dy = (b[1] - a[1]) * tEnd, dz = (b[2] - a[2]) * tEnd;
      var len = Math.sqrt(dx * dx + dy * dy);
      var steps = clamp(Math.ceil(len / Math.max(cellW, cellH)), 1, 32);
      var arr = seg.side === 'bottom' && bottomDepths ? bottomDepths : topDepths;
      var kind = null, severity = 'error', message = '', hit = null;
      for (var s = 0; s <= steps; s++) {
        var u = s / steps;
        var px = a[0] + dx * u, py = a[1] + dy * u, pz = a[2] + dz * u;
        if (pz < -(thickness + 0.5)) {
          kind = 'spoilboard_hit'; message = 'Spindle cut below spoilboard at Z' + pz.toFixed(2); hit = [px, py, pz]; break;
        }
        if (seg.moveKind === 'rapid' || seg.moveKind === 'g0') {
          var gx = Math.floor((px - originX) / cellW), gy = Math.floor((py - originY) / cellH);
          if (gx >= 0 && gy >= 0 && gx < gridW && gy < gridH) {
            var surfaceZ = -arr[gy * gridW + gx] / DEPTH_SCALE;
            if (pz < surfaceZ - 0.05) {
              kind = 'rapid_collision'; message = 'Rapid moved through carved material at Z' + pz.toFixed(2);
              hit = [px, py, pz]; break;
            }
          }
        }
      }
      if (!kind && seg.tool.tool_type === 'v_bit') {
        var angle = clamp(finite(seg.tool.v_angle_deg, 90), 15, 150);
        var tan = Math.max(0.1, Math.tan(angle * 0.5 * Math.PI / 180));
        var cone = seg.tool.diameter_mm * 0.5 / tan;
        var endZ = a[2] + dz;
        if (-endZ > cone + 0.05) {
          kind = 'shank_gouge'; message = 'V-bit shank passed cone depth'; hit = [a[0] + dx, a[1] + dy, endZ];
        }
      }
      if (kind) {
        collisions.push({
          kind: kind, severity: severity, segIndex: seg.index, passId: seg.passId,
          side: seg.side, position: hit, message: message, fraction: tEnd
        });
        collisionCount++;
      }
    }

    // Replays the requested range from a keyframe, so seeking backwards always
    // clears cuts that belong to the discarded future.
    function applySegment(i, tEnd) {
      var seg = segments[i];
      if (!seg) return;
      var a = seg.from, b = seg.to;
      var px = a[0] + (b[0] - a[0]) * tEnd;
      var py = a[1] + (b[1] - a[1]) * tEnd;
      var pz = a[2] + (b[2] - a[2]) * tEnd;
      pos = [px, py, pz];
      activeSegment = seg;
      detectCollision(seg, tEnd);
      if (seg.moveKind === 'rapid' || seg.moveKind === 'g0') return;
      var len = Math.sqrt((b[0] - a[0]) * (b[0] - a[0]) + (b[1] - a[1]) * (b[1] - a[1])) * tEnd;
      var steps = clamp(Math.ceil(len / Math.max(0.25, Math.min(cellW, cellH) * 0.5)), 1, 256);
      var vx = (b[0] - a[0]) * tEnd, vy = (b[1] - a[1]) * tEnd, vz = (b[2] - a[2]) * tEnd;
      for (var s = 0; s <= steps; s++) {
        var u = s / steps;
        stamp(a[0] + vx * u, a[1] + vy * u, a[2] + vz * u, seg.tool, seg.side);
      }
    }

    function seekToSegment(targetIndex, frac) {
      var target = clamp(Math.round(finite(targetIndex, 0)), 0, Math.max(0, total - 1));
      var f = clamp(finite(frac, 1), 0, 1);
      var start = 0, kf = null, k;
      for (k = keyframes.length - 1; k >= 0; k--) {
        if (keyframes[k].nextIndex <= target) { kf = keyframes[k]; break; }
      }
      if (kf) {
        topDepths.set(kf.top);
        if (bottomDepths) bottomDepths.set(kf.bottom);
        collisionCount = kf.collisionCount;
        collisions.length = kf.collisionLen;
        start = kf.nextIndex;
        pos = kf.pos.slice();
      } else {
        topDepths.fill(0);
        if (bottomDepths) bottomDepths.fill(0);
        collisionCount = 0;
        collisions.length = 0;
        start = 0;
        pos = total ? segments[0].from.slice() : [0, 0, 0];
      }
      resetDirty();
      activeSegment = start > 0 ? segments[start - 1] : (total ? segments[0] : null);
      for (var i = start; i <= target; i++) {
        var isLast = i === target;
        applySegment(i, isLast ? f : 1);
        if (!isLast && (i + 1) % interval === 0 &&
            (!keyframes.length || keyframes[keyframes.length - 1].nextIndex < i + 1)) {
          keyframes.push({
            nextIndex: i + 1,
            top: topDepths.slice(),
            bottom: bottomDepths ? bottomDepths.slice() : null,
            collisionCount: collisionCount,
            collisionLen: collisions.length,
            pos: pos.slice()
          });
          if (keyframes.length > 32) keyframes.shift();
        }
      }
      return {
        pos: pos.slice(),
        activeSegment: activeSegment,
        collisionsUpToNow: collisionCount,
        dirtyRect: dirtyCopy()
      };
    }

    function isThrough(gx, gy) {
      if (gx < 0 || gy < 0 || gx >= gridW || gy >= gridH) return false;
      var idx = gy * gridW + gx;
      var top = topDepths[idx] / DEPTH_SCALE;
      var bottom = bottomDepths ? bottomDepths[idx] / DEPTH_SCALE : 0;
      return top + bottom >= thickness - 0.05;
    }

    return {
      widthMm: widthMm, lengthMm: lengthMm, thicknessMm: thickness,
      gridW: gridW, gridH: gridH, cellW: cellW, cellH: cellH,
      originX: originX, originY: originY,
      topDepths: topDepths, bottomDepths: bottomDepths,
      dirtyRect: dirty, segments: segments, passes: built.passes,
      collisions: collisions, totalSegments: total,
      doubleSided: doubleSided, focusPiece: focus,
      seekToSegment: seekToSegment, toolZOffset: toolZOffset, isThrough: isThrough
    };
  }

  global.SketSimKernel = { createKernel: createKernel, toolZOffset: toolZOffset };
})(typeof window !== 'undefined' ? window : (typeof globalThis !== 'undefined' ? globalThis : this));
