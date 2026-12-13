/* sim_kernel.js - dual heightfield carving kernel for the CNC 3D simulator.
   Self-contained (no dependencies). Depths are 0.01 mm units; 0 means uncut. */
(function (global) {
  'use strict';

  var DEPTH_SCALE = 100;      // 0.01 mm per stored unit
  var MAX_DEPTH_UNITS = 60000; // 600 mm ceiling, keeps Uint16 math finite
  var MAX_W = 512;
  var MAX_H = 1024;
  var MAX_SEGMENTS = 200000;
  var MAX_SEEK_STEPS = 4000000;
  var FULL_CELL_MM = 2.0;
  var FOCUS_CELL_MM = 0.5;

  // Accept numbers and numeric strings; never let NaN/Infinity escape.
  function finite(v, fallback) {
    var n = typeof v === 'number' ? v : parseFloat(v);
    return isFinite(n) ? n : fallback;
  }
  function clamp(v, lo, hi) { return v < lo ? lo : (v > hi ? hi : v); }

  // Mirrors Rust sim_engine::tool_z_offset for every supported tool profile.
  function toolZOffset(tool, radialDistMm) {
    var t = tool && typeof tool === 'object' ? tool : {};
    var dia = finite(t.diameter_mm, finite(t.diameter, finite(t.dia, 0)));
    if (!(dia > 0) || !isFinite(dia)) return 0;
    var radius = dia * 0.5;
    var r = clamp(finite(radialDistMm, 0), 0, radius);
    var type = String(t.tool_type || t.type || t.kind || 'end_mill').toLowerCase();
    if (type === 'vbit' || type === 'v' || type === 'vcarve' || type === 'v-carve') type = 'v_bit';
    else if (type === 'ball' || type === 'ballnose') type = 'ball_nose';
    else if (type === 'taperedball') type = 'tapered_ball';
    else if (type === 'downcut') type = 'down_cut';
    var out = 0;
    if (type === 'v_bit') {
      var vAngle = finite(t.v_angle_deg, finite(t.v_angle, 90));
      if (!(vAngle > 0)) vAngle = 90;
      var coneTan = Math.tan(clamp(vAngle, 15, 150) * 0.5 * Math.PI / 180);
      out = isFinite(coneTan) && coneTan > 0 ? r / coneTan : 0;
    } else if (type === 'drill') {
      var dtan = Math.tan(59 * Math.PI / 180);
      out = isFinite(dtan) && dtan > 0 ? r / dtan : 0;
    } else if (type === 'ball_nose') {
      out = r >= radius ? radius : radius - Math.sqrt(Math.max(0, radius * radius - r * r));
    } else if (type === 'tapered_ball') {
      var sideAngle = finite(t.v_angle_deg, finite(t.v_angle, 5.26));
      if (!(sideAngle > 0)) sideAngle = 5.26;
      var theta = clamp(sideAngle, 0.5, 45) * Math.PI / 180;
      var sideTan = Math.tan(theta);
      var tipR = finite(t.tip_radius_mm, finite(t.tip_radius, 0));
      if (tipR > 0 && isFinite(tipR) && sideTan > 0 && isFinite(sideTan)) {
        tipR = Math.min(tipR, radius);
        var joinR = tipR * Math.cos(theta);
        var joinZ = tipR * (1 - Math.sin(theta));
        out = r <= joinR
          ? tipR - Math.sqrt(Math.max(0, tipR * tipR - r * r))
          : joinZ + (r - joinR) / sideTan;
      } else {
        out = sideTan > 0 && isFinite(sideTan) ? r / sideTan : 0;
      }
    } else if (type === 'roundover') {
      var roundTip = finite(t.tip_radius_mm, finite(t.tip_radius, 0));
      if (roundTip > 0 && isFinite(roundTip)) {
        roundTip = Math.min(roundTip, radius);
        out = r <= roundTip
          ? roundTip - Math.sqrt(Math.max(0, roundTip * roundTip - r * r))
          : roundTip + (r - roundTip);
      }
    } else if (type === 'end_mill' || type === 'compression' || type === 'down_cut' ||
      type === 'forstner' || type === 'surfacing' || type === 'keyhole') {
      out = 0;
    }
    return isFinite(out) ? Math.max(0, out) : 0;
  }

  function point3(v) {
    if (Array.isArray(v)) return [finite(v[0], 0), finite(v[1], 0), finite(v[2], 0)];
    var o = v && typeof v === 'object' ? v : {};
    return [finite(o.x, finite(o[0], 0)), finite(o.y, finite(o[1], 0)), finite(o.z, finite(o[2], 0))];
  }

  function normalizeTool(raw) {
    var o = raw && typeof raw === 'object' ? raw : {};
    var type = String(o.tool_type || o.type || o.kind || '').toLowerCase();
    if (type === 'flat' || type === 'endmill' || type === 'end') type = 'end_mill';
    else if (type === 'vbit' || type === 'v' || type === 'vcarve' || type === 'v-carve') type = 'v_bit';
    else if (type === 'ball' || type === 'ballnose') type = 'ball_nose';
    else if (type === 'taperedball') type = 'tapered_ball';
    else if (type === 'downcut') type = 'down_cut';
    if (!type) type = 'end_mill';
    var dia = finite(o.diameter_mm, finite(o.diameter, finite(o.dia, 6)));
    if (!(dia > 0)) dia = 6; // degenerate tool: safe substitute, no NaN
    return {
      id: o.id == null ? '' : String(o.id),
      tool_type: type,
      diameter_mm: Math.min(200, dia),
      v_angle_deg: finite(o.v_angle_deg, finite(o.v_angle, 90)),
      tip_radius_mm: Math.max(0, finite(o.tip_radius_mm, finite(o.tip_radius, 0))),
      flute_length_mm: Math.max(0, finite(o.flute_length_mm, 20)),
      shank_diameter_mm: Math.max(0, finite(o.shank_diameter_mm, dia))
    };
  }

  function lookupTool(tools, id, number) {
    var list = Array.isArray(tools) ? tools : [];
    for (var i = 0; i < list.length; i++) {
      var t = list[i];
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

  function vec3(v) { return point3(v); }

  // A flat toolpath is an array of {from, to, moveKind} records, not an array of passes.
  function isFlatSegmentList(arr) {
    for (var i = 0; i < arr.length; i++) {
      var x = arr[i];
      if (x && typeof x === 'object' && !Array.isArray(x) &&
          (x.from !== undefined || x.to !== undefined || x.moveKind !== undefined || x.move_kind !== undefined)) return true;
    }
    return false;
  }

  function flatten(toolpaths, tools, flatSegments) {
    var segments = [], passes = [], passList = [];
    if (Array.isArray(toolpaths)) {
      if (isFlatSegmentList(toolpaths)) passList.push({ id: 'pass_0', segments: toolpaths });
      else passList = toolpaths;
    }
    if (Array.isArray(flatSegments) && flatSegments.length) {
      passList = passList.concat([{ id: 'pass_segments', segments: flatSegments }]);
    }
    passList.forEach(function (pass, pi) {
      if (!pass || typeof pass !== 'object') return;
      var segs = Array.isArray(pass.segments) ? pass.segments : [];
      var passId = pass.id == null ? 'pass_' + pi : String(pass.id);
      var side = String(pass.side || segs[0] && segs[0].side || 'top').toLowerCase().indexOf('bot') >= 0 ? 'bottom' : 'top';
      var start = segments.length;
      segs.forEach(function (seg, si) {
        if (!seg || typeof seg !== 'object') return;
        var kind = String(seg.move_kind || seg.moveKind || seg.kind || 'cut').toLowerCase();
        var segSide = String(seg.side || side).toLowerCase().indexOf('bot') >= 0 ? 'bottom' : 'top';
        segments.push({
          index: segments.length,
          passIndex: pi,
          passId: passId,
          localIndex: si,
          sheetIndex: finite(pass.sheet_index, 0),
          side: segSide,
          operation: String(pass.operation || ''),
          label: String(pass.label || ''),
          moveKind: kind,
          feed: kind === 'rapid' ? 3000 : finite(seg.feed_mm_min, 0),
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
    var configuredOvercut = finite(o.overcut_mm, finite(o.overcutMm, 0));
    var overcutInvalid = configuredOvercut < 0 || configuredOvercut > 1;
    var overcutMm = clamp(configuredOvercut, 0, 1);
    var sheetWidthMm = finite(o.sheetWidthMm, finite(o.widthMm, widthMm));
    var sheetLengthMm = finite(o.sheetLengthMm, finite(o.lengthMm, lengthMm));
    var topDepths = new Uint16Array(gridW * gridH);
    var bottomDepths = doubleSided ? new Uint16Array(gridW * gridH) : null;
    var maxUnits = Math.min(MAX_DEPTH_UNITS, Math.round((thickness + 2) * DEPTH_SCALE));

    var built = flatten(o.toolpaths, o.tools, o.segments);
    var segments = built.segments;
    var segmentBudgetExceeded = segments.length > MAX_SEGMENTS;
    if (segmentBudgetExceeded) segments.length = MAX_SEGMENTS;
    // Bottom coordinates are relative to flipped stock. Use a single, fixed
    // sheet frame for the combined preview, including paths and collisions.
    // flatten() copied the coordinates, so CAM and machine files stay unchanged.
    var flipAxis = doubleSided && o.flipAxis ? String(o.flipAxis).toLowerCase() : '';
    function align(point, side) {
      if (flipAxis && side === 'bottom') {
        if (flipAxis === 'y') point[1] = sheetLengthMm - point[1];
        else point[0] = sheetWidthMm - point[0];
      }
      return point;
    }
    if (flipAxis) segments.forEach(function (seg) {
      align(seg.from, seg.side);
      align(seg.to, seg.side);
    });
    // Use the selected passes and the same distance/rate convention as
    // the worker. The global summary also includes every other sheet.
    var time = new Float64Array(segments.length + 1);
    segments.forEach(function (seg,i) {
      var a=seg.from, b=seg.to;
      time[i+1] = time[i] + (seg.feed > 0 ? 60*Math.hypot(b[0]-a[0],b[1]-a[1],b[2]-a[2])/seg.feed : 0);
    });
    var total = segments.length;
    var version = 0, lastTarget = -1, lastFrac = -1, gridChanged = false, lastSeekResult = null;
    var interval = Math.max(60, Math.ceil(total / (doubleSided ? 10 : 20)));
    var keyframes = [];
    var collisions = [];
    var collisionCount = 0;
    var baseCollisions = [];
    var initializing = true;
    var dirty = { minX: gridW, minY: gridH, maxX: -1, maxY: -1 };
    var pos = total ? segments[0].from.slice() : [0, 0, 0];
    var activeSegment = total ? segments[0] : null;
    var workUsed = 0;
    var budgetCollisionAdded = false;

    function addCollision(collision) {
      var duplicate = collisions.some(function (old) {
        return old.kind === collision.kind && old.passId === collision.passId && old.segIndex === collision.segIndex;
      });
      if (!duplicate) {
        collisions.push(collision); collisionCount++;
        if (initializing) baseCollisions.push(collision);
      }
    }
    function budgetCollision(seg) {
      if (budgetCollisionAdded) return;
      budgetCollisionAdded = true;
      addCollision({ kind: 'simulation_budget_exceeded', severity: 'error',
        segIndex: seg ? seg.index : -1, seg_index: seg ? seg.index : -1,
        passId: seg ? seg.passId : '', side: seg ? seg.side : 'top',
        position: seg ? seg.from.slice() : [0, 0, 0],
        message: 'Simulation sampling budget exceeded; remaining segments were not evaluated' });
    }
    if (overcutInvalid) addCollision({ kind: 'overcut_exceeded', severity: 'error',
      segIndex: -1, seg_index: -1, passId: '', side: 'top', position: [0, 0, 0],
      message: 'overcut_mm must be between 0 and 1 mm' });
    if (segmentBudgetExceeded) budgetCollision(null);
    initializing = false;

    var externalByIndex = Object.create(null);
    (Array.isArray(o.sim_reports) ? o.sim_reports : Array.isArray(o.simReports) ? o.simReports : []).forEach(function (report) {
      (Array.isArray(report && report.collisions) ? report.collisions : []).forEach(function (collision) {
        var side = String(collision.side || report.side || 'top').toLowerCase().indexOf('bot') >= 0 ? 'bottom' : 'top';
        var passId = String(collision.pass_id || collision.passId || '');
        var localIndex = finite(collision.seg_index, finite(collision.segIndex, -1));
        var match = segments.find(function (seg) {
          return seg.passId === passId && seg.side === side && seg.localIndex === localIndex &&
            (report.sheet_index == null || seg.sheetIndex === finite(report.sheet_index, 0));
        });
        if (!match) return;
        (externalByIndex[match.index] || (externalByIndex[match.index] = [])).push({
          kind: String(collision.kind || 'backend_collision'),
          severity: String(collision.severity || 'error'),
          segIndex: match.index, seg_index: match.index, passId: passId, side: side,
          position: collision.position_mm || collision.position
            ? align(point3(collision.position_mm || collision.position), side) : match.from.slice(),
          message: String(collision.message || 'Backend simulation collision')
        });
      });
    });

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

    function stamp(px, py, pz, tool, side, operation) {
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
          var allowance = operation === 'registration_pin' ? 2 : overcutMm;
          var units = Math.round(Math.min(-effZ, thickness + allowance) * DEPTH_SCALE);
          if (!(units > 0)) continue;
          if (units > maxUnits) units = maxUnits;
          var idx = gy * gridW + gx;
          if (units > arr[idx]) { arr[idx] = units; markDirty(gx, gy); gridChanged = true; }
        }
      }
    }

    function detectCollision(seg, tStart, tEnd) {
      var a = seg.from, b = seg.to;
      var range = Math.max(0, tEnd - tStart);
      var sx = a[0] + (b[0] - a[0]) * tStart;
      var sy = a[1] + (b[1] - a[1]) * tStart;
      var sz = a[2] + (b[2] - a[2]) * tStart;
      var dx = (b[0] - a[0]) * range, dy = (b[1] - a[1]) * range, dz = (b[2] - a[2]) * range;
      var len = Math.sqrt(dx * dx + dy * dy);
      var steps = clamp(Math.ceil(len / Math.max(0.25, Math.min(cellW, cellH) * 0.5)), 1, 8192);
      if (workUsed + steps > MAX_SEEK_STEPS) { budgetCollision(seg); return; }
      workUsed += steps;
      var arr = seg.side === 'bottom' && bottomDepths ? bottomDepths : topDepths;
      var kind = null, severity = 'error', message = '', hit = null;
      var spoilLimit = thickness + (seg.operation === 'registration_pin' ? 2 : overcutMm) + 0.5;
      // A pure vertical retract is not a rapid through stock (AUD-04).
      var fullXY = Math.sqrt((b[0] - a[0]) * (b[0] - a[0]) + (b[1] - a[1]) * (b[1] - a[1]));
      var verticalRetract = b[2] > a[2] && fullXY < 1e-4;
      for (var s = 0; s <= steps; s++) {
        var u = s / steps;
        var px = sx + dx * u, py = sy + dy * u, pz = sz + dz * u;
        if (pz < -spoilLimit) {
          kind = 'spoilboard_hit'; message = 'Spindle cut below spoilboard at Z' + pz.toFixed(2); hit = [px, py, pz]; break;
        }
        var cutting = seg.moveKind !== 'rapid' && seg.moveKind !== 'g0';
        var depth = Math.max(0, -pz);
        var footprint = seg.tool.diameter_mm * 0.5;
        if (cutting && depth > 0 && (px - footprint < 0 || py - footprint < 0 ||
            px + footprint > sheetWidthMm || py + footprint > sheetLengthMm)) {
          kind = 'sheet_oob'; message = 'Cutter footprint leaves the sheet'; hit = [px, py, pz]; break;
        }
        if ((seg.moveKind === 'rapid' || seg.moveKind === 'g0') && !verticalRetract) {
          var gx = Math.floor((px - originX) / cellW), gy = Math.floor((py - originY) / cellH);
          if (gx >= 0 && gy >= 0 && gx < gridW && gy < gridH) {
            var surfaceZ = -arr[gy * gridW + gx] / DEPTH_SCALE;
            // Compare the tool flank at this cell, not just its centre tip.
            var cx = originX + (gx + 0.5) * cellW, cy = originY + (gy + 0.5) * cellH;
            var dist = Math.sqrt((px - cx) * (px - cx) + (py - cy) * (py - cy));
            var off = dist <= seg.tool.diameter_mm * 0.5 ? toolZOffset(seg.tool, dist) : 0;
            if (pz + off < surfaceZ - 0.05) {
              kind = 'rapid_collision'; message = 'Rapid moved through carved material at Z' + pz.toFixed(2);
              hit = [px, py, pz]; break;
            }
          }
        }
        if (!kind && cutting && seg.tool.flute_length_mm > 0 && pz < -seg.tool.flute_length_mm) {
          var shankR = Math.max(seg.tool.shank_diameter_mm * 0.5, Math.min(footprint, 0.5));
          var gx0 = Math.max(0, Math.floor((px - shankR - originX) / cellW));
          var gx1 = Math.min(gridW - 1, Math.ceil((px + shankR - originX) / cellW));
          var gy0 = Math.max(0, Math.floor((py - shankR - originY) / cellH));
          var gy1 = Math.min(gridH - 1, Math.ceil((py + shankR - originY) / cellH));
          for (var gy2 = gy0; gy2 <= gy1 && !kind; gy2++) for (var gx2 = gx0; gx2 <= gx1; gx2++) {
            var cx2 = originX + (gx2 + 0.5) * cellW, cy2 = originY + (gy2 + 0.5) * cellH;
            var radial2 = Math.sqrt((px - cx2) * (px - cx2) + (py - cy2) * (py - cy2));
            var stockZ = -(arr[gy2 * gridW + gx2] / DEPTH_SCALE);
            if (radial2 <= shankR && stockZ > pz + seg.tool.flute_length_mm + 0.05) {
              kind = 'shank_gouge'; message = 'Shank intersects stock beyond flute length'; hit = [px, py, pz]; break;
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
        addCollision({
          kind: kind, severity: severity,
          segIndex: seg.index, seg_index: seg.index,
          passId: seg.passId, side: seg.side,
          position: hit, position_mm: hit,
          message: message, fraction: tEnd
        });
      }
    }

    // Replays the requested range from a keyframe, so seeking backwards always
    // clears cuts that belong to the discarded future.
    function applySegment(i, tStart, tEnd) {
      var seg = segments[i];
      if (!seg) return;
      var a = seg.from, b = seg.to;
      var range = Math.max(0, tEnd - tStart);
      var sx = a[0] + (b[0] - a[0]) * tStart;
      var sy = a[1] + (b[1] - a[1]) * tStart;
      var sz = a[2] + (b[2] - a[2]) * tStart;
      var px = a[0] + (b[0] - a[0]) * tEnd;
      var py = a[1] + (b[1] - a[1]) * tEnd;
      var pz = a[2] + (b[2] - a[2]) * tEnd;
      pos = [px, py, pz];
      activeSegment = seg;
      detectCollision(seg, tStart, tEnd);
      (externalByIndex[i] || []).forEach(addCollision);
      if (!(range > 0)) return;
      if (seg.moveKind === 'rapid' || seg.moveKind === 'g0') return;
      var len = Math.sqrt((b[0] - a[0]) * (b[0] - a[0]) + (b[1] - a[1]) * (b[1] - a[1])) * range;
      var steps = clamp(Math.ceil(len / Math.max(0.25, Math.min(cellW, cellH) * 0.5)), 1, 8192);
      if (workUsed + steps * 2 > MAX_SEEK_STEPS) { budgetCollision(seg); return; }
      workUsed += steps * 2;
      var vx = (b[0] - a[0]) * range, vy = (b[1] - a[1]) * range, vz = (b[2] - a[2]) * range;
      for (var s = 0; s <= steps; s++) {
        var u = s / steps;
        stamp(sx + vx * u, sy + vy * u, sz + vz * u, seg.tool, seg.side, seg.operation);
      }
    }

    function seekToSegment(targetIndex, frac) {
      var target = clamp(Math.round(finite(targetIndex, 0)), 0, Math.max(0, total - 1));
      var f = clamp(finite(frac, 1), 0, 1);
      if (target === lastTarget && f === lastFrac && lastSeekResult) return lastSeekResult;
      gridChanged = false;
      // The work cap applies to one seek/replay, not the lifetime of the kernel.
      workUsed = 0;
      var start = 0, kf = null, k;
      for (k = keyframes.length - 1; k >= 0; k--) {
        if (keyframes[k].nextIndex <= target) { kf = keyframes[k]; break; }
      }
      if (kf) {
        topDepths.set(kf.top);
        if (bottomDepths) bottomDepths.set(kf.bottom);
        collisionCount = kf.collisionCount;
        collisions.length = 0;
        kf.collisions.forEach(function (hit) { collisions.push(hit); });
        start = kf.nextIndex;
        pos = kf.pos.slice();
      } else {
        topDepths.fill(0);
        if (bottomDepths) bottomDepths.fill(0);
        collisions.length = 0;
        baseCollisions.forEach(function (collision) { collisions.push(collision); });
        collisionCount = baseCollisions.length;
        start = 0;
        pos = total ? segments[0].from.slice() : [0, 0, 0];
      }
      resetDirty();
      activeSegment = start > 0 ? segments[start - 1] : (total ? segments[0] : null);
      for (var i = start; i <= target; i++) {
        var isLast = i === target;
        applySegment(i, 0, isLast ? f : 1);
        if (!isLast && (i + 1) % interval === 0 &&
            (!keyframes.length || keyframes[keyframes.length - 1].nextIndex < i + 1)) {
          keyframes.push({
            nextIndex: i + 1,
            top: topDepths.slice(),
            bottom: bottomDepths ? bottomDepths.slice() : null,
            collisionCount: collisionCount,
            collisions: collisions.slice(),
            pos: pos.slice()
          });
          if (keyframes.length > 20) keyframes.shift();
        }
      }
      // Any stamping, clearing or move to a different seek point invalidates the mesh.
      if (gridChanged || target !== lastTarget || f !== lastFrac) version++;
      lastTarget = target; lastFrac = f;
      lastSeekResult = {
        elapsedSec: total ? time[target] + (time[target+1]-time[target])*f : 0,
        machinePos: align(pos.slice(),activeSegment && activeSegment.side),
        pos: pos.slice(),
        activeSegment: activeSegment,
        collisionsUpToNow: collisionCount,
        dirtyRect: dirtyCopy()
      };
      return lastSeekResult;
    }

    function isThrough(gx, gy) {
      if (gx < 0 || gy < 0 || gx >= gridW || gy >= gridH) return false;
      var idx = gy * gridW + gx;
      var top = topDepths[idx] / DEPTH_SCALE;
      var bottom = bottomDepths ? bottomDepths[idx] / DEPTH_SCALE : 0;
      return top + bottom >= thickness - 0.05;
    }

    var api = {
      version: 0,
      depthScale: DEPTH_SCALE,
      widthMm: widthMm, lengthMm: lengthMm, thicknessMm: thickness,
      gridW: gridW, gridH: gridH, cellW: cellW, cellH: cellH,
      originX: originX, originY: originY,
      topDepths: topDepths, bottomDepths: bottomDepths,
      dirtyRect: dirty, segments: segments, passes: built.passes,
      collisions: collisions, totalSegments: total,
      doubleSided: doubleSided, flipAxis: flipAxis, focusPiece: focus, material: String(o.material || 'plywood_hpl'),
      seekToSegment: seekToSegment, toolZOffset: toolZOffset, isThrough: isThrough
    };
    Object.defineProperty(api, 'version', { get: function () { return version; } });
    return api;
  }

  global.SketSimKernel = { createKernel: createKernel, toolZOffset: toolZOffset };
})(typeof window !== 'undefined' ? window : (typeof globalThis !== 'undefined' ? globalThis : this));
