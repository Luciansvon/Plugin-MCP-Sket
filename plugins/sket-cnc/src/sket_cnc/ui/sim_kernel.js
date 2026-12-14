/* sim_kernel.js - dual heightfield carving kernel for the CNC 3D simulator.
   Self-contained (no dependencies). Depths are 0.01 mm units; 0 means uncut. */
(function (global) {
  'use strict';

  var DEPTH_SCALE = 100;      // 0.01 mm per stored unit
  var SDF_SCALE = 100;        // 0.01 mm per signed distance unit
  var SDF_MAX = 32000;        // +320 mm sentinel for uncut surface
  var MAX_DEPTH_UNITS = 60000; // 600 mm ceiling, keeps Uint16 math finite
  var MAX_W = 512;
  var MAX_H = 1024;
  var MAX_SEGMENTS = 200000;
  var MAX_SEEK_STEPS = 4000000;
  var MAX_KEYFRAMES = 8;
  var FULL_CELL_MM = 2.0;
  var FOCUS_CELL_MM = 0.5;

  // Accept numbers and numeric strings; never let NaN/Infinity escape.
  function finite(v, fallback) {
    var n = typeof v === 'number' ? v : parseFloat(v);
    return isFinite(n) ? n : fallback;
  }
  function clamp(v, lo, hi) { return v < lo ? lo : (v > hi ? hi : v); }

  function normalizeToolType(rawType) {
    var type = String(rawType || 'end_mill').toLowerCase();
    if (type === 'flat' || type === 'endmill' || type === 'end') return 'end_mill';
    if (type === 'vbit' || type === 'v' || type === 'vcarve' || type === 'v-carve') return 'v_bit';
    if (type === 'ball' || type === 'ballnose') return 'ball_nose';
    if (type === 'taperedball') return 'tapered_ball';
    if (type === 'downcut') return 'down_cut';
    return type || 'end_mill';
  }

  function isSlopedTool(tool) {
    var t = tool && typeof tool === 'object' ? tool : {};
    var type = normalizeToolType(t.tool_type || t.type || t.kind || 'end_mill');
    if (type === 'roundover') {
      return finite(t.tip_radius_mm, finite(t.tip_radius, 0)) > 0;
    }
    if (type === 'v_bit') {
      var va = t.v_angle_deg !== undefined ? t.v_angle_deg : t.v_angle;
      if (va !== undefined && va !== null && !(finite(va, 0) > 0)) return false;
      return true;
    }
    return type === 'drill' || type === 'ball_nose' || type === 'tapered_ball';
  }

  // Mirrors Rust sim_engine::cutter_radius so tapered_ball uses full taper body radius.
  function cutterRadius(tool) {
    var t = tool && typeof tool === 'object' ? tool : {};
    var dia = finite(t.diameter_mm, finite(t.diameter, finite(t.dia, 0)));
    if (!(dia > 0) || !isFinite(dia)) return 0;
    var type = normalizeToolType(t.tool_type || t.type || t.kind || 'end_mill');
    if (type === 'tapered_ball') {
      var shank = finite(t.shank_diameter_mm, finite(t.shank_diameter, 0));
      return Math.max(dia, shank > 0 ? shank : dia) * 0.5;
    }
    return dia * 0.5;
  }

  // Mirrors Rust sim_engine::tool_z_offset for every supported tool profile.
  function toolZOffset(tool, radialDistMm) {
    var t = tool && typeof tool === 'object' ? tool : {};
    var radius = cutterRadius(t);
    if (!(radius > 0) || !isFinite(radius)) return 0;
    var r = clamp(finite(radialDistMm, 0), 0, radius);
    var type = normalizeToolType(t.tool_type || t.type || t.kind || 'end_mill');
    var out = 0;
    if (type === 'v_bit') {
      var hasExplicitV = (t.v_angle_deg !== undefined && t.v_angle_deg !== null) ||
        (t.v_angle !== undefined && t.v_angle !== null);
      var vAngle = hasExplicitV ? finite(t.v_angle_deg, finite(t.v_angle, 0)) : 90;
      if (!(vAngle > 0)) {
        out = 0;
      } else {
        var coneTan = Math.tan(clamp(vAngle, 15, 150) * 0.5 * Math.PI / 180);
        out = isFinite(coneTan) && coneTan > 0 ? r / coneTan : 0;
      }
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

  // Exact inverse of toolZOffset: horizontal cut radius at depth d > 0 below workpiece surface.
  function toolCutRadiusAtDepth(tool, cutDepthMm) {
    if (!(cutDepthMm > 0) || !isFinite(cutDepthMm)) return 0;
    var t = tool && typeof tool === 'object' ? tool : {};
    var radius = cutterRadius(t);
    if (!(radius > 0) || !isFinite(radius)) return 0;
    var type = normalizeToolType(t.tool_type || t.type || t.kind || 'end_mill');
    if (type === 'v_bit') {
      var hasExplicitV = (t.v_angle_deg !== undefined && t.v_angle_deg !== null) ||
        (t.v_angle !== undefined && t.v_angle !== null);
      var vAngle = hasExplicitV ? finite(t.v_angle_deg, finite(t.v_angle, 0)) : 90;
      if (!(vAngle > 0)) return radius;
      var coneTan = Math.tan(clamp(vAngle, 15, 150) * 0.5 * Math.PI / 180);
      return isFinite(coneTan) && coneTan > 0 ? Math.min(radius, cutDepthMm * coneTan) : radius;
    }
    if (type === 'drill') {
      var dtan = Math.tan(59 * Math.PI / 180);
      return isFinite(dtan) && dtan > 0 ? Math.min(radius, cutDepthMm * dtan) : radius;
    }
    if (type === 'ball_nose') {
      if (cutDepthMm >= radius) return radius;
      var dr = radius - cutDepthMm;
      return Math.sqrt(Math.max(0, radius * radius - dr * dr));
    }
    if (type === 'tapered_ball') {
      var sideAngle = finite(t.v_angle_deg, finite(t.v_angle, 5.26));
      if (!(sideAngle > 0)) sideAngle = 5.26;
      var theta = clamp(sideAngle, 0.5, 45) * Math.PI / 180;
      var sideTan = Math.tan(theta);
      var tipR = finite(t.tip_radius_mm, finite(t.tip_radius, 0));
      if (tipR > 0 && isFinite(tipR) && sideTan > 0 && isFinite(sideTan)) {
        tipR = Math.min(tipR, radius);
        var joinR = tipR * Math.cos(theta);
        var joinZ = tipR * (1 - Math.sin(theta));
        if (cutDepthMm <= joinZ) {
          var td = tipR - cutDepthMm;
          return Math.sqrt(Math.max(0, tipR * tipR - td * td));
        }
        return Math.min(radius, joinR + (cutDepthMm - joinZ) * sideTan);
      }
      return isFinite(sideTan) && sideTan > 0 ? Math.min(radius, cutDepthMm * sideTan) : radius;
    }
    if (type === 'roundover') {
      var roundTip = finite(t.tip_radius_mm, finite(t.tip_radius, 0));
      if (roundTip > 0 && isFinite(roundTip)) {
        roundTip = Math.min(roundTip, radius);
        if (cutDepthMm <= roundTip) {
          var rd = roundTip - cutDepthMm;
          return Math.sqrt(Math.max(0, roundTip * roundTip - rd * rd));
        }
        return Math.min(radius, cutDepthMm);
      }
    }
    return radius;
  }

  function toolThroughRadiusAtDepth(tool, cutDepthMm, thrDepthMm) {
    if (!(cutDepthMm >= thrDepthMm)) return -1;
    if (!isSlopedTool(tool)) {
      var rFlat = cutterRadius(tool);
      return rFlat > 0 && isFinite(rFlat) ? rFlat : -1;
    }
    var excess = cutDepthMm - thrDepthMm;
    if (!(excess > 0)) return -1;
    var rThr = toolCutRadiusAtDepth(tool, excess);
    return rThr > 0 ? rThr : -1;
  }

  function rawCoord(v) {
    if (v === undefined || v === null || typeof v === 'boolean') return NaN;
    if (typeof v === 'string' && v.trim() === '') return NaN;
    var n = typeof v === 'number' ? v : Number(v);
    return isFinite(n) ? n : NaN;
  }

  function point3(v) {
    if (Array.isArray(v)) return [rawCoord(v[0]), rawCoord(v[1]), rawCoord(v[2])];
    if (v && typeof v === 'object') {
      return [
        rawCoord(v.x !== undefined ? v.x : v[0]),
        rawCoord(v.y !== undefined ? v.y : v[1]),
        rawCoord(v.z !== undefined ? v.z : v[2])
      ];
    }
    return [NaN, NaN, NaN];
  }

  function point3Safe(v) {
    var p = point3(v);
    return [isFinite(p[0]) ? p[0] : 0, isFinite(p[1]) ? p[1] : 0, isFinite(p[2]) ? p[2] : 0];
  }

  function normalizeTool(raw) {
    var o = raw && typeof raw === 'object' ? raw : {};
    var type = normalizeToolType(o.tool_type || o.type || o.kind || '');
    var dia = finite(o.diameter_mm, finite(o.diameter, finite(o.dia, 6)));
    if (!(dia > 0)) dia = 6; // degenerate tool: safe substitute, no NaN
    var explicitV = o.v_angle_deg !== undefined ? o.v_angle_deg : o.v_angle;
    var defaultV = type === 'tapered_ball' ? 5.26 : (type === 'v_bit' ? 90 : 0);
    var resolvedV = explicitV !== undefined && explicitV !== null
      ? finite(explicitV, type === 'v_bit' ? 0 : defaultV)
      : defaultV;
    return {
      id: o.id == null ? '' : String(o.id),
      tool_type: type,
      diameter_mm: Math.min(200, dia),
      v_angle_deg: resolvedV,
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
      var passSheetIdx = pass.sheet_index != null ? finite(pass.sheet_index, null) : null;
      var side = String(pass.side || segs[0] && segs[0].side || 'top').toLowerCase().indexOf('bot') >= 0 ? 'bottom' : 'top';
      var start = segments.length;
      segs.forEach(function (seg, si) {
        if (!seg || typeof seg !== 'object') return;
        var kind = String(seg.move_kind || seg.moveKind || seg.kind || 'cut').toLowerCase();
        var segSide = String(seg.side || side).toLowerCase().indexOf('bot') >= 0 ? 'bottom' : 'top';
        var pFrom = vec3(seg.from), pTo = vec3(seg.to);
        var invalidCoords = !isFinite(pFrom[0]) || !isFinite(pFrom[1]) || !isFinite(pFrom[2]) ||
          !isFinite(pTo[0]) || !isFinite(pTo[1]) || !isFinite(pTo[2]);
        var fromSafe = [isFinite(pFrom[0]) ? pFrom[0] : 0, isFinite(pFrom[1]) ? pFrom[1] : 0, isFinite(pFrom[2]) ? pFrom[2] : 0];
        var toSafe = [isFinite(pTo[0]) ? pTo[0] : 0, isFinite(pTo[1]) ? pTo[1] : 0, isFinite(pTo[2]) ? pTo[2] : 0];
        segments.push({
          index: segments.length,
          passIndex: pi,
          passId: passId,
          localIndex: si,
          sheetIndex: passSheetIdx,
          side: segSide,
          operation: String(pass.operation || ''),
          label: String(pass.label || ''),
          moveKind: kind,
          feed: (kind === 'rapid' || kind === 'g0') ? 3000 : finite(seg.feed_mm_min, 0),
          from: fromSafe,
          to: toSafe,
          invalidCoords: invalidCoords,
          tool: resolveTool(pass, seg, tools)
        });
      });
      passes.push({
        passId: passId,
        sheetIndex: passSheetIdx,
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
    var maxW = clamp(Math.round(finite(o.maxW, MAX_W)), 1, 800);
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
    } else if (finite(o.cellMm, 0) > 0) {
      cellTarget = clamp(finite(o.cellMm, FULL_CELL_MM), 0.15, 10);
    }
    if (!(widthMm > 0)) widthMm = 1;
    if (!(lengthMm > 0)) lengthMm = 1;

    var gridW = clamp(Math.ceil(widthMm / cellTarget), 1, maxW);
    var gridH = clamp(Math.ceil(lengthMm / cellTarget), 1, maxH);
    var cellW = widthMm / gridW;
    var cellH = lengthMm / gridH;
    var vw = gridW + 1;
    var vh = gridH + 1;
    var vLen = vw * vh;
    var doubleSided = !!o.doubleSided;
    var disableKeyframes = !!o.disableKeyframes;
    var skipCollisions = !!o.skipCollisions;
    var rawOvercut = o.overcut_mm !== undefined ? o.overcut_mm : o.overcutMm;
    var configuredOvercut = finite(rawOvercut, 0);
    var overcutInvalid = (rawOvercut !== undefined && rawOvercut !== null && !isFinite(Number(rawOvercut))) ||
      configuredOvercut < 0 || configuredOvercut > 1;
    var overcutMm = clamp(configuredOvercut, 0, 1);
    var sheetWidthMm = finite(o.sheetWidthMm, finite(o.widthMm, widthMm));
    var sheetLengthMm = finite(o.sheetLengthMm, finite(o.lengthMm, lengthMm));
    var topDepths = new Uint16Array(gridW * gridH);
    var bottomDepths = doubleSided ? new Uint16Array(gridW * gridH) : null;
    var topSdf = new Int16Array(vLen);
    topSdf.fill(SDF_MAX);
    var topVDepth = new Uint16Array(vLen);
    var topSloped = new Uint8Array(vLen);
    var throughSdf = new Int16Array(vLen);
    throughSdf.fill(SDF_MAX);
    var bottomSdf = doubleSided ? new Int16Array(vLen) : null;
    if (bottomSdf) bottomSdf.fill(SDF_MAX);
    var bottomVDepth = doubleSided ? new Uint16Array(vLen) : null;
    var bottomSloped = doubleSided ? new Uint8Array(vLen) : null;
    var maxUnits = Math.min(MAX_DEPTH_UNITS, Math.round((thickness + 2) * DEPTH_SCALE));

    var built = flatten(o.toolpaths, o.tools, o.segments);
    var segments = built.segments;
    var segmentBudgetExceeded = segments.length > MAX_SEGMENTS;
    if (segmentBudgetExceeded) segments.length = MAX_SEGMENTS;
    var activeSide = String(o.side || 'top').toLowerCase().indexOf('bot') >= 0 ? 'bottom' : 'top';
    // Bottom coordinates are relative to flipped stock. Use a single, fixed
    // sheet frame for the combined preview, including paths and collisions.
    // flatten() copied the coordinates, so CAM and machine files stay unchanged.
    var rawFlipAxis = o.flipAxis ? String(o.flipAxis).toLowerCase() : '';
    var flipAxis = doubleSided && rawFlipAxis ? rawFlipAxis : '';
    var explicitPieceFlip = o.pieceFlipAxis ? String(o.pieceFlipAxis).toLowerCase() : '';
    var mirrorPieces = explicitPieceFlip ? true : (!doubleSided && activeSide === 'bottom');
    var pieceFlipAxis = explicitPieceFlip || (mirrorPieces ? (rawFlipAxis || 'x') : '');
    function align(point, side) {
      if (flipAxis && side === 'bottom') {
        if (flipAxis === 'y') point[1] = sheetLengthMm - point[1];
        else point[0] = sheetWidthMm - point[0];
      }
      return point;
    }
    if (flipAxis && !o.preAligned) segments.forEach(function (seg) {
      align(seg.from, seg.side);
      align(seg.to, seg.side);
    });

    // Rasterize piece outline polygons (minus through holes) once in the sheet frame.
    var partMask = null;
    var partSdf = null;
    var hasPiecePolygons = false;
    var boundarySamples = [];
    var hasTabSegments = false;
    var maxToolDia = 0;
    segments.forEach(function (seg) {
      if (seg.moveKind === 'tab') hasTabSegments = true;
      var cDia = seg.tool ? cutterRadius(seg.tool) * 2 : 0;
      if (cDia > maxToolDia) maxToolDia = cDia;
    });
    if (!(maxToolDia > 0)) maxToolDia = 6;

    function transformPolyPt(pt) {
      var px = finite(Array.isArray(pt) ? pt[0] : (pt && pt.x), 0);
      var py = finite(Array.isArray(pt) ? pt[1] : (pt && pt.y), 0);
      if (mirrorPieces) {
        if (pieceFlipAxis === 'y') py = sheetLengthMm - py;
        else px = sheetWidthMm - px;
      }
      return [px, py];
    }

    function scanlineFillPoly(target, w, h, centerOff, poly, val) {
      var n = poly ? poly.length : 0;
      if (n < 3) return;
      var minY = Infinity, maxY = -Infinity, i, j;
      for (i = 0; i < n; i++) {
        if (poly[i][1] < minY) minY = poly[i][1];
        if (poly[i][1] > maxY) maxY = poly[i][1];
      }
      var gy0 = clamp(Math.floor((minY - originY) / cellH - centerOff), 0, h - 1);
      var gy1 = clamp(Math.ceil((maxY - originY) / cellH - centerOff), 0, h - 1);
      var xs = [];
      for (var gy = gy0; gy <= gy1; gy++) {
        var y = originY + (gy + centerOff) * cellH;
        xs.length = 0;
        for (i = 0, j = n - 1; i < n; j = i++) {
          var y0 = poly[j][1], y1 = poly[i][1];
          if ((y0 > y) !== (y1 > y)) {
            xs.push(poly[j][0] + (y - y0) * (poly[i][0] - poly[j][0]) / (y1 - y0));
          }
        }
        if (xs.length < 2) continue;
        xs.sort(function (a, b) { return a - b; });
        var rowBase = gy * w;
        for (i = 0; i + 1 < xs.length; i += 2) {
          var c0 = Math.max(0, Math.ceil((xs[i] - originX) / cellW - centerOff));
          var c1 = Math.min(w - 1, Math.floor((xs[i + 1] - originX) / cellW - centerOff));
          for (var gx = c0; gx <= c1; gx++) target[rowBase + gx] = val;
        }
      }
    }

    function updatePolyEdgeDistSq(minDistSq, poly, pad) {
      var n = poly ? poly.length : 0;
      if (n < 2) return;
      var e, sx, sy, ex, ey, vx, vy, len2, vy0, vy1, vyIdx, y, tA, tB, xA, xB, xMin, xMax, vx0, vx1, vxIdx, x, u, dx, dy, dSq, vIdx;
      for (e = 0; e < n; e++) {
        sx = poly[e][0]; sy = poly[e][1];
        ex = poly[(e + 1) % n][0]; ey = poly[(e + 1) % n][1];
        vx = ex - sx; vy = ey - sy; len2 = vx * vx + vy * vy;
        vy0 = clamp(Math.floor((Math.min(sy, ey) - pad - originY) / cellH), 0, gridH);
        vy1 = clamp(Math.ceil((Math.max(sy, ey) + pad - originY) / cellH), 0, gridH);
        for (vyIdx = vy0; vyIdx <= vy1; vyIdx++) {
          y = originY + vyIdx * cellH;
          if (Math.abs(vy) < 1e-6) {
            xMin = Math.min(sx, ex) - pad;
            xMax = Math.max(sx, ex) + pad;
          } else {
            tA = clamp((y - pad - sy) / vy, 0, 1);
            tB = clamp((y + pad - sy) / vy, 0, 1);
            xA = sx + vx * tA; xB = sx + vx * tB;
            xMin = Math.min(xA, xB) - pad;
            xMax = Math.max(xA, xB) + pad;
          }
          vx0 = clamp(Math.floor((xMin - originX) / cellW), 0, gridW);
          vx1 = clamp(Math.ceil((xMax - originX) / cellW), 0, gridW);
          for (vxIdx = vx0; vxIdx <= vx1; vxIdx++) {
            x = originX + vxIdx * cellW;
            if (len2 < 1e-12) { dx = x - sx; dy = y - sy; }
            else {
              u = clamp(((x - sx) * vx + (y - sy) * vy) / len2, 0, 1);
              dx = x - (sx + vx * u); dy = y - (sy + vy * u);
            }
            dSq = dx * dx + dy * dy;
            vIdx = vyIdx * vw + vxIdx;
            if (dSq < minDistSq[vIdx]) minDistSq[vIdx] = dSq;
          }
        }
      }
    }

    var rawPieces = Array.isArray(o.pieces) ? o.pieces : [];
    var sampleStepMm = Math.max(4, Math.min(cellW, cellH) * 2);
    var partVertexSign = null;
    var partMinDistSq = null;
    var polySdfPad = Math.max(cellW, cellH) * 2.2;
    rawPieces.forEach(function (piece) {
      if (!piece || !Array.isArray(piece.outline) || piece.outline.length < 3) return;
      if (!partMask) {
        partMask = new Uint8Array(gridW * gridH);
        partSdf = new Int16Array(vLen);
        partVertexSign = new Int8Array(vLen);
        partVertexSign.fill(-1);
        partMinDistSq = new Float32Array(vLen);
        partMinDistSq.fill(polySdfPad * polySdfPad);
      }
      hasPiecePolygons = true;
      var outline = piece.outline.map(transformPolyPt);
      scanlineFillPoly(partMask, gridW, gridH, 0.5, outline, 1);
      scanlineFillPoly(partVertexSign, vw, vh, 0.0, outline, 1);
      updatePolyEdgeDistSq(partMinDistSq, outline, polySdfPad);
      if (Array.isArray(piece.through_holes)) {
        piece.through_holes.forEach(function (hole) {
          if (Array.isArray(hole) && hole.length >= 3) {
            var hPoly = hole.map(transformPolyPt);
            scanlineFillPoly(partMask, gridW, gridH, 0.5, hPoly, 0);
            scanlineFillPoly(partVertexSign, vw, vh, 0.0, hPoly, -1);
            updatePolyEdgeDistSq(partMinDistSq, hPoly, polySdfPad);
          }
        });
      }
      for (var e = 0; e < outline.length; e++) {
        var pa = outline[e], pb = outline[(e + 1) % outline.length];
        var elen = Math.hypot(pb[0] - pa[0], pb[1] - pa[1]);
        var steps = Math.max(1, Math.ceil(elen / sampleStepMm));
        for (var st = 0; st < steps; st++) {
          var u = st / steps;
          var sx = pa[0] + (pb[0] - pa[0]) * u;
          var sy = pa[1] + (pb[1] - pa[1]) * u;
          var sgx = Math.floor((sx - originX) / cellW);
          var sgy = Math.floor((sy - originY) / cellH);
          if (sgx >= 0 && sgx < gridW && sgy >= 0 && sgy < gridH) {
            boundarySamples.push([sgx, sgy]);
          }
        }
      }
    });
    if (partSdf && partVertexSign && partMinDistSq) {
      for (var pvi = 0; pvi < vLen; pvi++) {
        var pd = Math.sqrt(partMinDistSq[pvi]);
        partSdf[pvi] = pd < 1e-4 ? 0 : partVertexSign[pvi] * clamp(Math.round(pd * SDF_SCALE), 1, SDF_MAX);
      }
      partVertexSign = null;
      partMinDistSq = null;
    }

    // Use the selected passes and the same distance/rate convention as
    // the worker. The global summary also includes every other sheet.
    var time = new Float64Array(segments.length + 1);
    segments.forEach(function (seg, i) {
      var a = seg.from, b = seg.to;
      var dtx = b[0] - a[0], dty = b[1] - a[1], dtz = b[2] - a[2];
      var segLen = Math.hypot(dtx, dty, dtz);
      var dt = (!seg.invalidCoords && seg.feed > 0) ? (60 * segLen / seg.feed) : 0;
      if (!seg.invalidCoords && (!isFinite(dtx) || !isFinite(dty) || !isFinite(dtz) || !isFinite(segLen) || (seg.feed > 0 && !isFinite(dt)))) {
        seg.invalidCoords = true;
        dt = 0;
      }
      var nextT = time[i] + dt;
      time[i + 1] = isFinite(nextT) ? nextT : time[i];
    });
    var total = segments.length;
    var version = 0, geometryVersion = 0, dirtyAll = true;
    var lastTarget = -1, lastFrac = -1, lastAborted = false, gridChanged = false, lastSeekResult = null;
    var cachedSepVer = -1, cachedSepResult = null;
    var interval = Math.max(60, Math.ceil(total / MAX_KEYFRAMES));
    var keyframes = [];
    var collisions = [];
    var collisionCount = 0;
    var baseCollisions = [];
    var initializing = true;
    var dirty = { minX: gridW, minY: gridH, maxX: -1, maxY: -1 };
    var pendingDirty = { minX: gridW, minY: gridH, maxX: -1, maxY: -1 };
    var pendingDirtyAll = true;
    var pos = total ? segments[0].from.slice() : [0, 0, 0];
    var activeSegment = total ? segments[0] : null;
    var workUsed = 0;
    var budgetCollisionAdded = false;

    function addCollision(collision) {
      var duplicate = collisions.some(function (old) {
        if (old.kind !== collision.kind) return false;
        if (collision.kind === 'sheet_oob') {
          return old.passId === collision.passId && old.side === collision.side;
        }
        return old.passId === collision.passId && old.segIndex === collision.segIndex;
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

    var kernelSheetIdx = o.sheetIndex != null ? finite(o.sheetIndex, null) : null;
    var externalByIndex = Object.create(null);
    (Array.isArray(o.sim_reports) ? o.sim_reports : Array.isArray(o.simReports) ? o.simReports : []).forEach(function (report) {
      if (kernelSheetIdx !== null && report && report.sheet_index != null && finite(report.sheet_index, 0) !== kernelSheetIdx) return;
      (Array.isArray(report && report.collisions) ? report.collisions : []).forEach(function (collision) {
        var side = String(collision.side || report.side || 'top').toLowerCase().indexOf('bot') >= 0 ? 'bottom' : 'top';
        var passId = String(collision.pass_id || collision.passId || '');
        var localIndex = finite(collision.seg_index, finite(collision.segIndex, -1));
        var match = segments.find(function (seg) {
          return seg.passId === passId && seg.side === side && seg.localIndex === localIndex &&
            (report.sheet_index == null || seg.sheetIndex == null || seg.sheetIndex === finite(report.sheet_index, 0));
        });
        if (!match) return;
        (externalByIndex[match.index] || (externalByIndex[match.index] = [])).push({
          kind: String(collision.kind || 'backend_collision'),
          severity: String(collision.severity || 'error'),
          segIndex: match.index, seg_index: match.index, passId: passId, side: side,
          position: collision.position_mm || collision.position
            ? align(point3Safe(collision.position_mm || collision.position), side) : match.from.slice(),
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
      if (gx < pendingDirty.minX) pendingDirty.minX = gx;
      if (gx > pendingDirty.maxX) pendingDirty.maxX = gx;
      if (gy < pendingDirty.minY) pendingDirty.minY = gy;
      if (gy > pendingDirty.maxY) pendingDirty.maxY = gy;
    }
    function dirtyCopy() {
      return { minX: dirty.minX, minY: dirty.minY, maxX: dirty.maxX, maxY: dirty.maxY };
    }
    function consumeDirty() {
      var out = {
        minX: pendingDirty.minX,
        minY: pendingDirty.minY,
        maxX: pendingDirty.maxX,
        maxY: pendingDirty.maxY,
        all: pendingDirtyAll
      };
      pendingDirty.minX = gridW; pendingDirty.minY = gridH;
      pendingDirty.maxX = -1; pendingDirty.maxY = -1;
      pendingDirtyAll = false;
      return out;
    }

    function markDirtyVertex(vxIdx, vyIdx) {
      if (vxIdx > 0 && vyIdx > 0) markDirty(vxIdx - 1, vyIdx - 1);
      if (vxIdx < gridW && vyIdx > 0) markDirty(vxIdx, vyIdx - 1);
      if (vxIdx > 0 && vyIdx < gridH) markDirty(vxIdx - 1, vyIdx);
      if (vxIdx < gridW && vyIdx < gridH) markDirty(vxIdx, vyIdx);
    }

    function carveSegment(sx, sy, sz, ex, ey, ez, tool, side, operation) {
      if (sz >= 0 && ez >= 0) return;
      var radius = cutterRadius(tool);
      if (!(radius > 0)) return;
      var vx = ex - sx, vy = ey - sy, vz = ez - sz;
      var len2 = vx * vx + vy * vy;
      var len = Math.sqrt(len2);
      var isPoint = len2 < 1e-12;
      var hasSlopeZ = !isPoint && Math.abs(vz) > 1e-5;
      var sloped = isSlopedTool(tool);
      var allowance = operation === 'registration_pin' ? 2 : overcutMm;
      var maxAllowed = thickness + allowance;
      var thrDepth = thickness - 0.05;
      var isBot = side === 'bottom' && !!bottomDepths;
      var arr = isBot ? bottomDepths : topDepths;
      var sdfArr = isBot ? bottomSdf : topSdf;
      var vDepthArr = isBot ? bottomVDepth : topVDepth;
      var slopedArr = isBot ? bottomSloped : topSloped;
      var rSq = radius * radius;
      var minSegY = Math.min(sy, ey), maxSegY = Math.max(sy, ey);
      var minSegX = Math.min(sx, ex), maxSegX = Math.max(sx, ex);

      function scanXRange(y, pad) {
        if (Math.abs(vy) < 1e-6) return [minSegX - pad, maxSegX + pad];
        var tA = clamp((y - pad - sy) / vy, 0, 1);
        var tB = clamp((y + pad - sy) / vy, 0, 1);
        var xA = sx + vx * tA, xB = sx + vx * tB;
        return [Math.min(xA, xB) - pad, Math.max(xA, xB) + pad];
      }

      var hasInvX = Math.abs(vx) >= 1e-12;
      var invVx = hasInvX ? 1 / vx : 0;
      var hasInvY = Math.abs(vy) >= 1e-12;
      var invVy = hasInvY ? 1 / vy : 0;

      // Pass 1: cell AABBs for collision queries, inspectStock, and legacy grid reads.
      var padCell = radius + Math.max(cellW, cellH) * 0.75;
      var gy0 = clamp(Math.floor((minSegY - padCell - originY) / cellH), 0, gridH - 1);
      var gy1 = clamp(Math.ceil((maxSegY + padCell - originY) / cellH), 0, gridH - 1);
      var gy, gx, gx0, gx1, cy, cx, dx, dy, dSq, dist, u, cutZ, du, uDeep, effZ, units, idx, rangeC;
      var bx0, bx1, by0, by1, tLo, tHi, tx0, tx1, ty0, ty1, tmpS, tMid, mx, my, dxB, dyB, dMidSq;
      var c0, c1, c2, c3, dCandSq, minDistSq, minDist, tMin, innerHit, iLo, iHi;
      var tEnd, loB, hiB, midB, aT, bT, gPhi = 0.6180339887498949, gX1, gX2, gF1, gF2, bestCellZ;

      for (gy = gy0; gy <= gy1; gy++) {
        by0 = originY + gy * cellH;
        by1 = by0 + cellH;
        cy = by0 + cellH * 0.5;
        rangeC = scanXRange(cy, padCell);
        gx0 = clamp(Math.floor((rangeC[0] - originX) / cellW), 0, gridW - 1);
        gx1 = clamp(Math.ceil((rangeC[1] - originX) / cellW), 0, gridW - 1);
        for (gx = gx0; gx <= gx1; gx++) {
          bx0 = originX + gx * cellW;
          bx1 = bx0 + cellW;
          if (isPoint) {
            dxB = sx < bx0 ? bx0 - sx : (sx > bx1 ? sx - bx1 : 0);
            dyB = sy < by0 ? by0 - sy : (sy > by1 ? sy - by1 : 0);
            dSq = dxB * dxB + dyB * dyB;
            if (dSq > rSq) continue;
            effZ = Math.min(sz, ez) + (sloped ? toolZOffset(tool, Math.sqrt(dSq)) : 0);
          } else {
            tLo = 0; tHi = 1;
            if (!hasInvX) {
              if (sx < bx0 - radius || sx > bx1 + radius) continue;
            } else {
              tx0 = (bx0 - radius - sx) * invVx; tx1 = (bx1 + radius - sx) * invVx;
              if (tx0 > tx1) { tmpS = tx0; tx0 = tx1; tx1 = tmpS; }
              if (tx0 > tLo) tLo = tx0;
              if (tx1 < tHi) tHi = tx1;
              if (tLo > tHi) continue;
            }
            if (!hasInvY) {
              if (sy < by0 - radius || sy > by1 + radius) continue;
            } else {
              ty0 = (by0 - radius - sy) * invVy; ty1 = (by1 + radius - sy) * invVy;
              if (ty0 > ty1) { tmpS = ty0; ty0 = ty1; ty1 = tmpS; }
              if (ty0 > tLo) tLo = ty0;
              if (ty1 < tHi) tHi = ty1;
              if (tLo > tHi) continue;
            }
            if (!hasSlopeZ && !sloped) {
              tMid = 0.5 * (tLo + tHi);
              mx = sx + vx * tMid; my = sy + vy * tMid;
              dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
              dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
              if (dxB * dxB + dyB * dyB > rSq) {
                mx = sx + vx * tLo; my = sy + vy * tLo;
                dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
                dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
                if (dxB * dxB + dyB * dyB > rSq) {
                  mx = sx + vx * tHi; my = sy + vy * tHi;
                  dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
                  dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
                  if (dxB * dxB + dyB * dyB > rSq) {
                    c0 = clamp(((bx0 - sx) * vx + (by0 - sy) * vy) / len2, tLo, tHi);
                    mx = sx + vx * c0; my = sy + vy * c0;
                    dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
                    dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
                    dMidSq = dxB * dxB + dyB * dyB;
                    if (dMidSq > rSq) {
                      c1 = clamp(((bx1 - sx) * vx + (by0 - sy) * vy) / len2, tLo, tHi);
                      mx = sx + vx * c1; my = sy + vy * c1;
                      dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
                      dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
                      dMidSq = dxB * dxB + dyB * dyB;
                      if (dMidSq > rSq) {
                        c2 = clamp(((bx0 - sx) * vx + (by1 - sy) * vy) / len2, tLo, tHi);
                        mx = sx + vx * c2; my = sy + vy * c2;
                        dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
                        dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
                        dMidSq = dxB * dxB + dyB * dyB;
                        if (dMidSq > rSq) {
                          c3 = clamp(((bx1 - sx) * vx + (by1 - sy) * vy) / len2, tLo, tHi);
                          mx = sx + vx * c3; my = sy + vy * c3;
                          dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
                          dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
                          if (dxB * dxB + dyB * dyB > rSq) continue;
                        }
                      }
                    }
                  }
                }
              }
              effZ = Math.min(sz, ez);
            } else {
              // Check inner cell box intersection without allocation
              iLo = tLo; iHi = tHi; innerHit = true;
              if (!hasInvX) {
                if (sx < bx0 || sx > bx1) innerHit = false;
              } else {
                tx0 = (bx0 - sx) * invVx; tx1 = (bx1 - sx) * invVx;
                if (tx0 > tx1) { tmpS = tx0; tx0 = tx1; tx1 = tmpS; }
                if (tx0 > iLo) iLo = tx0;
                if (tx1 < iHi) iHi = tx1;
                if (iLo > iHi) innerHit = false;
              }
              if (innerHit) {
                if (!hasInvY) {
                  if (sy < by0 || sy > by1) innerHit = false;
                } else {
                  ty0 = (by0 - sy) * invVy; ty1 = (by1 - sy) * invVy;
                  if (ty0 > ty1) { tmpS = ty0; ty0 = ty1; ty1 = tmpS; }
                  if (ty0 > iLo) iLo = ty0;
                  if (ty1 < iHi) iHi = ty1;
                  if (iLo > iHi) innerHit = false;
                }
              }
              if (innerHit) {
                minDistSq = 0;
                tMin = vz < 0 ? iHi : iLo;
              } else {
                mx = sx + vx * tLo; my = sy + vy * tLo;
                dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
                dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
                minDistSq = dxB * dxB + dyB * dyB; tMin = tLo;

                mx = sx + vx * tHi; my = sy + vy * tHi;
                dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
                dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
                dCandSq = dxB * dxB + dyB * dyB;
                if (dCandSq < minDistSq) { minDistSq = dCandSq; tMin = tHi; }

                c0 = clamp(((bx0 - sx) * vx + (by0 - sy) * vy) / len2, tLo, tHi);
                mx = sx + vx * c0; my = sy + vy * c0;
                dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
                dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
                dCandSq = dxB * dxB + dyB * dyB;
                if (dCandSq < minDistSq) { minDistSq = dCandSq; tMin = c0; }

                c1 = clamp(((bx1 - sx) * vx + (by0 - sy) * vy) / len2, tLo, tHi);
                mx = sx + vx * c1; my = sy + vy * c1;
                dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
                dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
                dCandSq = dxB * dxB + dyB * dyB;
                if (dCandSq < minDistSq) { minDistSq = dCandSq; tMin = c1; }

                c2 = clamp(((bx0 - sx) * vx + (by1 - sy) * vy) / len2, tLo, tHi);
                mx = sx + vx * c2; my = sy + vy * c2;
                dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
                dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
                dCandSq = dxB * dxB + dyB * dyB;
                if (dCandSq < minDistSq) { minDistSq = dCandSq; tMin = c2; }

                c3 = clamp(((bx1 - sx) * vx + (by1 - sy) * vy) / len2, tLo, tHi);
                mx = sx + vx * c3; my = sy + vy * c3;
                dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
                dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
                dCandSq = dxB * dxB + dyB * dyB;
                if (dCandSq < minDistSq) { minDistSq = dCandSq; tMin = c3; }

                if (minDistSq > rSq) continue;
              }
              if (!hasSlopeZ) {
                effZ = Math.min(sz, ez) + toolZOffset(tool, Math.sqrt(minDistSq));
              } else if (!sloped) {
                tEnd = vz < 0 ? tHi : tLo;
                uDeep = tEnd;
                mx = sx + vx * tEnd; my = sy + vy * tEnd;
                dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
                dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
                if (dxB * dxB + dyB * dyB > rSq) {
                  loB = tMin; hiB = tEnd;
                  for (var bi = 0; bi < 12; bi++) {
                    midB = 0.5 * (loB + hiB);
                    mx = sx + vx * midB; my = sy + vy * midB;
                    dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
                    dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
                    if (dxB * dxB + dyB * dyB <= rSq) loB = midB;
                    else hiB = midB;
                  }
                  uDeep = loB;
                }
                effZ = sz + vz * uDeep;
              } else {
                tEnd = vz < 0 ? tHi : tLo;
                aT = tMin; bT = tEnd;
                mx = sx + vx * bT; my = sy + vy * bT;
                dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
                dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
                if (dxB * dxB + dyB * dyB > rSq) {
                  loB = aT; hiB = bT;
                  for (var bi2 = 0; bi2 < 10; bi2++) {
                    midB = 0.5 * (loB + hiB);
                    mx = sx + vx * midB; my = sy + vy * midB;
                    dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
                    dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
                    if (dxB * dxB + dyB * dyB <= rSq) loB = midB;
                    else hiB = midB;
                  }
                  bT = loB;
                }
                if (aT > bT) { tmpS = aT; aT = bT; bT = tmpS; }
                mx = sx + vx * aT; my = sy + vy * aT;
                dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
                dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
                bestCellZ = sz + vz * aT + toolZOffset(tool, Math.hypot(dxB, dyB));
                mx = sx + vx * bT; my = sy + vy * bT;
                dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
                dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
                dCandSq = sz + vz * bT + toolZOffset(tool, Math.hypot(dxB, dyB));
                if (dCandSq < bestCellZ) bestCellZ = dCandSq;
                gX1 = bT - gPhi * (bT - aT);
                gX2 = aT + gPhi * (bT - aT);
                mx = sx + vx * gX1; my = sy + vy * gX1;
                dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
                dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
                gF1 = sz + vz * gX1 + toolZOffset(tool, Math.hypot(dxB, dyB));
                mx = sx + vx * gX2; my = sy + vy * gX2;
                dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
                dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
                gF2 = sz + vz * gX2 + toolZOffset(tool, Math.hypot(dxB, dyB));
                for (var gi = 0; gi < 12; gi++) {
                  if (gF1 <= gF2) {
                    bT = gX2; gX2 = gX1; gF2 = gF1;
                    gX1 = bT - gPhi * (bT - aT);
                    mx = sx + vx * gX1; my = sy + vy * gX1;
                    dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
                    dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
                    gF1 = sz + vz * gX1 + toolZOffset(tool, Math.hypot(dxB, dyB));
                  } else {
                    aT = gX1; gX1 = gX2; gF1 = gF2;
                    gX2 = aT + gPhi * (bT - aT);
                    mx = sx + vx * gX2; my = sy + vy * gX2;
                    dxB = mx < bx0 ? bx0 - mx : (mx > bx1 ? mx - bx1 : 0);
                    dyB = my < by0 ? by0 - my : (my > by1 ? my - by1 : 0);
                    gF2 = sz + vz * gX2 + toolZOffset(tool, Math.hypot(dxB, dyB));
                  }
                }
                effZ = Math.min(bestCellZ, gF1, gF2);
              }
            }
          }
          if (!(effZ < 0)) continue;
          units = Math.round(Math.min(-effZ, maxAllowed) * DEPTH_SCALE);
          if (!(units > 0)) continue;
          if (units > maxUnits) units = maxUnits;
          idx = gy * gridW + gx;
          if (units > arr[idx]) { arr[idx] = units; markDirty(gx, gy); gridChanged = true; }
        }
      }

      // Pass 2: grid corner vertices for sub-cell signed distance fields.
      var padVert = radius + Math.max(cellW, cellH) * 2.0;
      var padVertSq = padVert * padVert;
      var vy0 = clamp(Math.floor((minSegY - padVert - originY) / cellH), 0, gridH);
      var vy1 = clamp(Math.ceil((maxSegY + padVert - originY) / cellH), 0, gridH);
      var vyIdx, vxIdx, vx0, vx1, py, px, rangeV, vIdx, cutDepth, rEff, sdfVal, vUnits, rThr, tSdf;
      var uRaw, perpX, perpY, dPerpSq, duLine, tLoV, tHiV, vaT, vbT, vx1G, vx2G, vf1G, vf2G, tBestV, distBestV, cutZBestV;
      var cDep, re, sv, rt, ts, fA, fB, swV, tEndDeep, dEndDeep;
      for (vyIdx = vy0; vyIdx <= vy1; vyIdx++) {
        py = originY + vyIdx * cellH;
        rangeV = scanXRange(py, padVert);
        vx0 = clamp(Math.floor((rangeV[0] - originX) / cellW), 0, gridW);
        vx1 = clamp(Math.ceil((rangeV[1] - originX) / cellW), 0, gridW);
        for (vxIdx = vx0; vxIdx <= vx1; vxIdx++) {
          px = originX + vxIdx * cellW;
          vIdx = vyIdx * vw + vxIdx;
          if (isPoint) {
            dx = px - sx; dy = py - sy;
            dSq = dx * dx + dy * dy;
            if (dSq > padVertSq) continue;
            dist = Math.sqrt(dSq);
            cutZ = Math.min(sz, ez);
            cutDepth = -cutZ;
            if (cutDepth > 0) {
              rEff = toolCutRadiusAtDepth(tool, cutDepth);
              if (rEff > 0) {
                sdfVal = clamp(Math.round((dist - rEff) * SDF_SCALE), -SDF_MAX, SDF_MAX);
                if (sdfVal < sdfArr[vIdx]) { sdfArr[vIdx] = sdfVal; gridChanged = true; markDirtyVertex(vxIdx, vyIdx); }
              }
              rThr = toolThroughRadiusAtDepth(tool, cutDepth, thrDepth);
              if (rThr > 0) {
                tSdf = clamp(Math.round((dist - rThr) * SDF_SCALE), -SDF_MAX, SDF_MAX);
                if (tSdf < throughSdf[vIdx]) { throughSdf[vIdx] = tSdf; gridChanged = true; markDirtyVertex(vxIdx, vyIdx); }
              }
            }
            if (dSq <= rSq) {
              effZ = cutZ + (sloped ? toolZOffset(tool, dist) : 0);
              if (effZ < 0) {
                vUnits = Math.round(Math.min(-effZ, maxAllowed) * DEPTH_SCALE);
                if (vUnits > maxUnits) vUnits = maxUnits;
                if (vUnits > vDepthArr[vIdx]) {
                  vDepthArr[vIdx] = vUnits;
                  slopedArr[vIdx] = sloped ? 1 : 0;
                  gridChanged = true;
                  markDirtyVertex(vxIdx, vyIdx);
                }
              }
            }
          } else {
            uRaw = ((px - sx) * vx + (py - sy) * vy) / len2;
            u = clamp(uRaw, 0, 1);
            dx = px - (sx + vx * u); dy = py - (sy + vy * u);
            dSq = dx * dx + dy * dy;
            if (dSq > padVertSq) continue;
            dist = Math.sqrt(dSq);
            cutZ = sz + vz * u;
            if (!hasSlopeZ) {
              cutDepth = -cutZ;
              if (!(cutDepth > 0)) continue;
              rEff = toolCutRadiusAtDepth(tool, cutDepth);
              if (rEff > 0) {
                sdfVal = clamp(Math.round((dist - rEff) * SDF_SCALE), -SDF_MAX, SDF_MAX);
                if (sdfVal < sdfArr[vIdx]) { sdfArr[vIdx] = sdfVal; gridChanged = true; markDirtyVertex(vxIdx, vyIdx); }
              }
              if (dSq <= rSq) {
                effZ = cutZ + (sloped ? toolZOffset(tool, dist) : 0);
                if (effZ < 0) {
                  vUnits = Math.round(Math.min(-effZ, maxAllowed) * DEPTH_SCALE);
                  if (vUnits > maxUnits) vUnits = maxUnits;
                  if (vUnits > vDepthArr[vIdx]) {
                    vDepthArr[vIdx] = vUnits;
                    slopedArr[vIdx] = sloped ? 1 : 0;
                    gridChanged = true;
                    markDirtyVertex(vxIdx, vyIdx);
                  }
                }
              }
              rThr = toolThroughRadiusAtDepth(tool, cutDepth, thrDepth);
              if (rThr > 0) {
                tSdf = clamp(Math.round((dist - rThr) * SDF_SCALE), -SDF_MAX, SDF_MAX);
                if (tSdf < throughSdf[vIdx]) { throughSdf[vIdx] = tSdf; gridChanged = true; markDirtyVertex(vxIdx, vyIdx); }
              }
            } else {
              effZ = cutZ + (sloped ? toolZOffset(tool, dist) : 0);
              tBestV = u;
              distBestV = dist;
              cutZBestV = cutZ;
              perpX = (px - sx) - vx * uRaw; perpY = (py - sy) - vy * uRaw;
              dPerpSq = perpX * perpX + perpY * perpY;
              if (dSq < rSq) {
                duLine = Math.sqrt(Math.max(0, rSq - dPerpSq)) / len;
                tLoV = Math.max(0, uRaw - duLine);
                tHiV = Math.min(1, uRaw + duLine);
                if (!sloped) {
                  uDeep = vz < 0 ? tHiV : tLoV;
                  cutZ = sz + vz * uDeep;
                  effZ = cutZ;
                  tBestV = uDeep;
                  distBestV = Math.sqrt(Math.max(0, dPerpSq + len2 * (uDeep - uRaw) * (uDeep - uRaw)));
                  cutZBestV = cutZ;
                } else {
                  vaT = vz < 0 ? u : tLoV;
                  vbT = vz < 0 ? tHiV : u;
                  if (vaT > vbT) { swV = vaT; vaT = vbT; vbT = swV; }
                  fA = sz + vz * vaT + toolZOffset(tool, Math.sqrt(Math.max(0, dPerpSq + len2 * (vaT - uRaw) * (vaT - uRaw))));
                  fB = sz + vz * vbT + toolZOffset(tool, Math.sqrt(Math.max(0, dPerpSq + len2 * (vbT - uRaw) * (vbT - uRaw))));
                  if (fA < effZ) { effZ = fA; tBestV = vaT; }
                  if (fB < effZ) { effZ = fB; tBestV = vbT; }
                  vx1G = vbT - gPhi * (vbT - vaT);
                  vx2G = vaT + gPhi * (vbT - vaT);
                  vf1G = sz + vz * vx1G + toolZOffset(tool, Math.sqrt(Math.max(0, dPerpSq + len2 * (vx1G - uRaw) * (vx1G - uRaw))));
                  vf2G = sz + vz * vx2G + toolZOffset(tool, Math.sqrt(Math.max(0, dPerpSq + len2 * (vx2G - uRaw) * (vx2G - uRaw))));
                  for (var gvi = 0; gvi < 12; gvi++) {
                    if (vf1G <= vf2G) {
                      vbT = vx2G; vx2G = vx1G; vf2G = vf1G;
                      vx1G = vbT - gPhi * (vbT - vaT);
                      vf1G = sz + vz * vx1G + toolZOffset(tool, Math.sqrt(Math.max(0, dPerpSq + len2 * (vx1G - uRaw) * (vx1G - uRaw))));
                    } else {
                      vaT = vx1G; vx1G = vx2G; vf1G = vf2G;
                      vx2G = vaT + gPhi * (vbT - vaT);
                      vf2G = sz + vz * vx2G + toolZOffset(tool, Math.sqrt(Math.max(0, dPerpSq + len2 * (vx2G - uRaw) * (vx2G - uRaw))));
                    }
                  }
                  if (vf1G < effZ) { effZ = vf1G; tBestV = vx1G; }
                  if (vf2G < effZ) { effZ = vf2G; tBestV = vx2G; }
                  distBestV = Math.sqrt(Math.max(0, dPerpSq + len2 * (tBestV - uRaw) * (tBestV - uRaw)));
                  cutZBestV = sz + vz * tBestV;
                }
              }
              cDep = -(sz + vz * u);
              if (cDep > 0) {
                re = toolCutRadiusAtDepth(tool, cDep);
                if (re > 0) {
                  sv = clamp(Math.round((dist - re) * SDF_SCALE), -SDF_MAX, SDF_MAX);
                  if (sv < sdfArr[vIdx]) { sdfArr[vIdx] = sv; gridChanged = true; markDirtyVertex(vxIdx, vyIdx); }
                }
                rt = toolThroughRadiusAtDepth(tool, cDep, thrDepth);
                if (rt > 0) {
                  ts = clamp(Math.round((dist - rt) * SDF_SCALE), -SDF_MAX, SDF_MAX);
                  if (ts < throughSdf[vIdx]) { throughSdf[vIdx] = ts; gridChanged = true; markDirtyVertex(vxIdx, vyIdx); }
                }
              }
              if (tBestV !== u) {
                cDep = -cutZBestV;
                if (cDep > 0) {
                  re = toolCutRadiusAtDepth(tool, cDep);
                  if (re > 0) {
                    sv = clamp(Math.round((distBestV - re) * SDF_SCALE), -SDF_MAX, SDF_MAX);
                    if (sv < sdfArr[vIdx]) { sdfArr[vIdx] = sv; gridChanged = true; markDirtyVertex(vxIdx, vyIdx); }
                  }
                  rt = toolThroughRadiusAtDepth(tool, cDep, thrDepth);
                  if (rt > 0) {
                    ts = clamp(Math.round((distBestV - rt) * SDF_SCALE), -SDF_MAX, SDF_MAX);
                    if (ts < throughSdf[vIdx]) { throughSdf[vIdx] = ts; gridChanged = true; markDirtyVertex(vxIdx, vyIdx); }
                  }
                }
              }
              tEndDeep = vz < 0 ? 1 : 0;
              dEndDeep = Math.hypot(px - (sx + vx * tEndDeep), py - (sy + vy * tEndDeep));
              if (dEndDeep <= padVert) {
                cDep = -(sz + vz * tEndDeep);
                if (cDep > 0) {
                  re = toolCutRadiusAtDepth(tool, cDep);
                  if (re > 0) {
                    sv = clamp(Math.round((dEndDeep - re) * SDF_SCALE), -SDF_MAX, SDF_MAX);
                    if (sv < sdfArr[vIdx]) { sdfArr[vIdx] = sv; gridChanged = true; markDirtyVertex(vxIdx, vyIdx); }
                  }
                  rt = toolThroughRadiusAtDepth(tool, cDep, thrDepth);
                  if (rt > 0) {
                    ts = clamp(Math.round((dEndDeep - rt) * SDF_SCALE), -SDF_MAX, SDF_MAX);
                    if (ts < throughSdf[vIdx]) { throughSdf[vIdx] = ts; gridChanged = true; markDirtyVertex(vxIdx, vyIdx); }
                  }
                }
              }
              if (dSq <= rSq && effZ < 0) {
                vUnits = Math.round(Math.min(-effZ, maxAllowed) * DEPTH_SCALE);
                if (vUnits > maxUnits) vUnits = maxUnits;
                if (vUnits > vDepthArr[vIdx]) {
                  vDepthArr[vIdx] = vUnits;
                  slopedArr[vIdx] = sloped ? 1 : 0;
                  gridChanged = true;
                  markDirtyVertex(vxIdx, vyIdx);
                }
              }
            }
          }
        }
      }
    }

    function scanShankHit(arr, px, py, pz, fluteLen, shankR, halfW, halfH) {
      var gx0 = Math.max(0, Math.floor((px - shankR - originX) / cellW));
      var gx1 = Math.min(gridW - 1, Math.ceil((px + shankR - originX) / cellW));
      var gy0 = Math.max(0, Math.floor((py - shankR - originY) / cellH));
      var gy1 = Math.min(gridH - 1, Math.ceil((py + shankR - originY) / cellH));
      var shankSq = shankR * shankR;
      for (var gy2 = gy0; gy2 <= gy1; gy2++) {
        var cy2 = originY + (gy2 + 0.5) * cellH;
        var dy2 = Math.max(0, Math.abs(py - cy2) - halfH);
        for (var gx2 = gx0; gx2 <= gx1; gx2++) {
          var cx2 = originX + (gx2 + 0.5) * cellW;
          var dx2 = Math.max(0, Math.abs(px - cx2) - halfW);
          if (dx2 * dx2 + dy2 * dy2 > shankSq) continue;
          var stockZ = -(arr[gy2 * gridW + gx2] / DEPTH_SCALE);
          if (stockZ > pz + fluteLen + 0.05) {
            return { kind: 'shank_gouge', message: 'Shank intersects stock beyond flute length', hit: [px, py, pz] };
          }
        }
      }
      return null;
    }

    function emitSegmentCollisions(seg, tEnd, list) {
      list.forEach(function (entry) {
        if (!entry) return;
        addCollision({
          kind: entry.kind, severity: 'error',
          segIndex: seg.index, seg_index: seg.index,
          passId: seg.passId, side: seg.side,
          position: entry.hit, position_mm: entry.hit,
          message: entry.message, fraction: tEnd
        });
      });
    }

    function detectCollision(seg, tStart, tEnd, steps, postCarve) {
      var a = seg.from, b = seg.to;
      var range = Math.max(0, tEnd - tStart);
      var sx = a[0] + (b[0] - a[0]) * tStart;
      var sy = a[1] + (b[1] - a[1]) * tStart;
      var sz = a[2] + (b[2] - a[2]) * tStart;
      var dx = (b[0] - a[0]) * range, dy = (b[1] - a[1]) * range, dz = (b[2] - a[2]) * range;
      var arr = seg.side === 'bottom' && bottomDepths ? bottomDepths : topDepths;
      var spoilLimit = thickness + (seg.operation === 'registration_pin' ? 2 : overcutMm) + 0.5;
      // A pure vertical retract is not a rapid through stock (AUD-04).
      var fullXY = Math.sqrt((b[0] - a[0]) * (b[0] - a[0]) + (b[1] - a[1]) * (b[1] - a[1]));
      var verticalRetract = b[2] > a[2] && fullXY < 1e-4;
      var isRapid = seg.moveKind === 'rapid' || seg.moveKind === 'g0';
      var cutting = !isRapid;
      var toolRad = cutterRadius(seg.tool);
      var toolRadSq = toolRad * toolRad;
      var shankR = seg.tool.shank_diameter_mm > 0 ? seg.tool.shank_diameter_mm * 0.5 : Math.min(toolRad, 0.5);
      var checkShankBefore = !cutting || (shankR >= toolRad && fullXY > 1e-6);
      var halfW = cellW * 0.5, halfH = cellH * 0.5;
      var sloped = isSlopedTool(seg.tool);
      var spoilHit = null, oobHit = null, rapidHit = null, shankHit = null;

      if (postCarve) {
        if (!cutting || checkShankBefore || verticalRetract || !(seg.tool.flute_length_mm > 0)) return;
        for (var ps = 0; ps <= steps && !shankHit; ps++) {
          var pu = ps / steps;
          var ppx = sx + dx * pu, ppy = sy + dy * pu, ppz = sz + dz * pu;
          if (ppz < -seg.tool.flute_length_mm) {
            shankHit = scanShankHit(arr, ppx, ppy, ppz, seg.tool.flute_length_mm, shankR, halfW, halfH);
          }
        }
        emitSegmentCollisions(seg, tEnd, [shankHit]);
        return;
      }

      for (var s = 0; s <= steps; s++) {
        var u = s / steps;
        var px = sx + dx * u, py = sy + dy * u, pz = sz + dz * u;
        if (!spoilHit && pz < -spoilLimit) {
          spoilHit = { kind: 'spoilboard_hit', message: 'Spindle cut below spoilboard at Z' + pz.toFixed(2), hit: [px, py, pz] };
        }
        var depth = Math.max(0, -pz);
        if (depth > 0 && !oobHit && (px - toolRad < -0.001 || py - toolRad < -0.001 ||
            px + toolRad > sheetWidthMm + 0.001 || py + toolRad > sheetLengthMm + 0.001)) {
          var footprint = sloped ? toolCutRadiusAtDepth(seg.tool, depth) : toolRad;
          if (px - footprint < -0.001 || py - footprint < -0.001 ||
              px + footprint > sheetWidthMm + 0.001 || py + footprint > sheetLengthMm + 0.001) {
            oobHit = { kind: 'sheet_oob', message: 'Cutter footprint leaves the sheet', hit: [px, py, pz] };
          }
        }
        if (isRapid && !verticalRetract && !rapidHit && pz < 0) {
          var rx0 = Math.max(0, Math.floor((px - toolRad - originX) / cellW));
          var rx1 = Math.min(gridW - 1, Math.ceil((px + toolRad - originX) / cellW));
          var ry0 = Math.max(0, Math.floor((py - toolRad - originY) / cellH));
          var ry1 = Math.min(gridH - 1, Math.ceil((py + toolRad - originY) / cellH));
          for (var gy = ry0; gy <= ry1 && !rapidHit; gy++) {
            var cy = originY + (gy + 0.5) * cellH;
            var dyBox = Math.max(0, Math.abs(py - cy) - halfH);
            for (var gx = rx0; gx <= rx1; gx++) {
              var cx = originX + (gx + 0.5) * cellW;
              var dxBox = Math.max(0, Math.abs(px - cx) - halfW);
              var dBoxSq = dxBox * dxBox + dyBox * dyBox;
              if (dBoxSq > toolRadSq) continue;
              var surfaceZ = -arr[gy * gridW + gx] / DEPTH_SCALE;
              var off = toolZOffset(seg.tool, Math.sqrt(dBoxSq));
              if (pz + off < surfaceZ - 0.05) {
                rapidHit = { kind: 'rapid_collision', message: 'Rapid moved through carved material at Z' + pz.toFixed(2), hit: [px, py, pz] };
                break;
              }
            }
          }
        }
        if (!shankHit && checkShankBefore && !verticalRetract && seg.tool.flute_length_mm > 0 && pz < -seg.tool.flute_length_mm) {
          shankHit = scanShankHit(arr, px, py, pz, seg.tool.flute_length_mm, shankR, halfW, halfH);
        }
      }
      if (!shankHit && cutting && seg.tool.tool_type === 'v_bit') {
        var rawVAngle = finite(seg.tool.v_angle_deg, 90);
        if (rawVAngle > 0) {
          var angle = clamp(rawVAngle, 15, 150);
          var tan = Math.max(0.1, Math.tan(angle * 0.5 * Math.PI / 180));
          var cone = seg.tool.diameter_mm * 0.5 / tan;
          var endZ = sz + dz;
          var deepZ = sz <= endZ ? sz : endZ;
          var deepX = sz <= endZ ? sx : sx + dx;
          var deepY = sz <= endZ ? sy : sy + dy;
          if (-deepZ > cone + 0.05) {
            shankHit = {
              kind: 'shank_gouge',
              message: 'V-bit shank passed cone depth',
              hit: [deepX, deepY, deepZ]
            };
          }
        }
      }
      emitSegmentCollisions(seg, tEnd, [spoilHit, oobHit, rapidHit, shankHit]);
    }

    // Replays the requested range from a keyframe, so seeking backwards always
    // clears cuts that belong to the discarded future.
    function applySegment(i, tStart, tEnd) {
      var seg = segments[i];
      if (!seg) return true;
      if (seg.invalidCoords) {
        budgetCollision(seg);
        return false;
      }
      var a = seg.from, b = seg.to;
      var range = Math.max(0, tEnd - tStart);
      var sx = a[0] + (b[0] - a[0]) * tStart;
      var sy = a[1] + (b[1] - a[1]) * tStart;
      var sz = a[2] + (b[2] - a[2]) * tStart;
      var px = a[0] + (b[0] - a[0]) * tEnd;
      var py = a[1] + (b[1] - a[1]) * tEnd;
      var pz = a[2] + (b[2] - a[2]) * tEnd;
      var dx = px - sx, dy = py - sy;
      if (!isFinite(dx) || !isFinite(dy) || !isFinite(sz) || !isFinite(pz)) {
        budgetCollision(seg);
        return false;
      }
      var stepX = cellW > 0 ? dx / (cellW * 0.5) : 0;
      var stepY = cellH > 0 ? dy / (cellH * 0.5) : 0;
      var stepMag = Math.hypot(stepX, stepY);
      if (!isFinite(stepMag)) {
        budgetCollision(seg);
        return false;
      }
      var steps = clamp(Math.ceil(stepMag), 1, 8192);
      if (workUsed + steps > MAX_SEEK_STEPS) { budgetCollision(seg); return false; }
      workUsed += steps;
      pos = [px, py, pz];
      activeSegment = seg;
      if (!skipCollisions) {
        detectCollision(seg, tStart, tEnd, steps, false);
        (externalByIndex[i] || []).forEach(addCollision);
      }
      if (range > 0 && seg.moveKind !== 'rapid' && seg.moveKind !== 'g0') {
        carveSegment(sx, sy, sz, px, py, pz, seg.tool, seg.side, seg.operation);
      }
      if (!skipCollisions) {
        detectCollision(seg, tStart, tEnd, steps, true);
      }
      return true;
    }

    function pushKeyframeIfDue(segIndex) {
      if (disableKeyframes) return;
      if ((segIndex + 1) % interval === 0 &&
          (!keyframes.length || keyframes[keyframes.length - 1].nextIndex < segIndex + 1)) {
        keyframes.push({
          nextIndex: segIndex + 1,
          top: topDepths.slice(),
          bottom: bottomDepths ? bottomDepths.slice() : null,
          topSdf: topSdf.slice(),
          topVDepth: topVDepth.slice(),
          topSloped: topSloped.slice(),
          throughSdf: throughSdf.slice(),
          bottomSdf: bottomSdf ? bottomSdf.slice() : null,
          bottomVDepth: bottomVDepth ? bottomVDepth.slice() : null,
          bottomSloped: bottomSloped ? bottomSloped.slice() : null,
          collisionCount: collisionCount,
          collisions: collisions.slice(),
          budgetCollisionAdded: budgetCollisionAdded,
          pos: pos.slice()
        });
        if (keyframes.length > MAX_KEYFRAMES) keyframes.shift();
      }
    }

    function seekToSegment(targetIndex, frac) {
      var target = clamp(Math.round(finite(targetIndex, 0)), 0, Math.max(0, total - 1));
      var f = clamp(finite(frac, 1), 0, 1);
      if (!lastAborted && target === lastTarget && f === lastFrac && lastSeekResult) return lastSeekResult;
      gridChanged = false;
      // The work cap applies to one seek/replay, not the lifetime of the kernel.
      workUsed = 0;
      resetDirty();
      var aborted = false;
      var appliedIndex = 0;
      var appliedFrac = 0;
      var isForward = !lastAborted && lastTarget >= 0 && (target > lastTarget || (target === lastTarget && f > lastFrac));
      if (isForward) {
        dirtyAll = false;
        appliedIndex = lastTarget;
        appliedFrac = lastFrac;
        if (total > 0) {
          if (lastTarget === target) {
            if (f > lastFrac) {
              if (!applySegment(target, lastFrac, f)) aborted = true;
              else { appliedIndex = target; appliedFrac = f; }
            }
          } else {
            if (lastFrac < 1) {
              if (!applySegment(lastTarget, lastFrac, 1)) aborted = true;
              else { appliedIndex = lastTarget; appliedFrac = 1; }
            }
            if (!aborted) {
              pushKeyframeIfDue(lastTarget);
              for (var fi = lastTarget + 1; fi <= target; fi++) {
                var fiLast = fi === target;
                var fiFrac = fiLast ? f : 1;
                if (!applySegment(fi, 0, fiFrac)) { aborted = true; break; }
                appliedIndex = fi; appliedFrac = fiFrac;
                if (!fiLast) pushKeyframeIfDue(fi);
              }
            }
          }
        }
        if (gridChanged) geometryVersion++;
      } else {
        dirtyAll = true;
        pendingDirtyAll = true;
        var start = 0, kf = null, k;
        for (k = keyframes.length - 1; k >= 0; k--) {
          if (keyframes[k].nextIndex <= target) { kf = keyframes[k]; break; }
        }
        if (kf) {
          topDepths.set(kf.top);
          if (bottomDepths) bottomDepths.set(kf.bottom);
          topSdf.set(kf.topSdf);
          topVDepth.set(kf.topVDepth);
          topSloped.set(kf.topSloped);
          throughSdf.set(kf.throughSdf);
          if (bottomSdf && kf.bottomSdf) bottomSdf.set(kf.bottomSdf);
          if (bottomVDepth && kf.bottomVDepth) bottomVDepth.set(kf.bottomVDepth);
          if (bottomSloped && kf.bottomSloped) bottomSloped.set(kf.bottomSloped);
          collisionCount = kf.collisionCount;
          collisions.length = 0;
          kf.collisions.forEach(function (hit) { collisions.push(hit); });
          budgetCollisionAdded = !!kf.budgetCollisionAdded;
          start = kf.nextIndex;
          pos = kf.pos.slice();
          appliedIndex = Math.max(0, start - 1);
          appliedFrac = 1;
        } else {
          topDepths.fill(0);
          if (bottomDepths) bottomDepths.fill(0);
          topSdf.fill(SDF_MAX);
          topVDepth.fill(0);
          topSloped.fill(0);
          throughSdf.fill(SDF_MAX);
          if (bottomSdf) bottomSdf.fill(SDF_MAX);
          if (bottomVDepth) bottomVDepth.fill(0);
          if (bottomSloped) bottomSloped.fill(0);
          collisions.length = 0;
          baseCollisions.forEach(function (collision) { collisions.push(collision); });
          collisionCount = baseCollisions.length;
          budgetCollisionAdded = !!segmentBudgetExceeded;
          start = 0;
          pos = total ? segments[0].from.slice() : [0, 0, 0];
          appliedIndex = 0;
          appliedFrac = 0;
        }
        activeSegment = start > 0 ? segments[start - 1] : (total ? segments[0] : null);
        for (var i = start; i <= target; i++) {
          var isLast = i === target;
          var stepFrac = isLast ? f : 1;
          if (!applySegment(i, 0, stepFrac)) { aborted = true; break; }
          appliedIndex = i; appliedFrac = stepFrac;
          if (!isLast) pushKeyframeIfDue(i);
        }
        geometryVersion++;
      }
      var finalIndex = aborted ? appliedIndex : target;
      var finalFrac = aborted ? appliedFrac : f;
      // Any stamping, clearing or move to a different seek point invalidates the legacy epoch.
      if (gridChanged || finalIndex !== lastTarget || finalFrac !== lastFrac || aborted !== lastAborted) version++;
      lastTarget = finalIndex; lastFrac = finalFrac; lastAborted = aborted;
      var rawElapsed = total ? time[finalIndex] + (time[finalIndex + 1] - time[finalIndex]) * finalFrac : 0;
      lastSeekResult = {
        elapsedSec: isFinite(rawElapsed) ? rawElapsed : 0,
        machinePos: align(pos.slice(), activeSegment && activeSegment.side),
        pos: pos.slice(),
        activeSegment: activeSegment,
        collisionsUpToNow: collisionCount,
        dirtyRect: dirtyCopy(),
        dirtyAll: dirtyAll,
        geometryVersion: geometryVersion,
        aborted: aborted,
        appliedIndex: finalIndex,
        appliedFrac: finalFrac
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

    function evaluateScrapSeparation() {
      if (cachedSepVer === geometryVersion && cachedSepResult) return cachedSepResult;
      var result;
      var budgetHit = collisions.some(function (c) { return c && c.kind === 'simulation_budget_exceeded'; });
      if (budgetHit) {
        result = {
          separable: false, hasTabs: false, mask: partMask,
          reason: 'Simulasi berhenti karena batas langkah; hasil potong belum lengkap.'
        };
      } else if (hasPiecePolygons && partMask) {
        var totalSamples = boundarySamples.length;
        var hits = 0;
        var searchRad = clamp(Math.ceil(Math.max(4.5, maxToolDia * 0.65) / Math.min(cellW, cellH)), 2, 8);
        for (var si = 0; si < totalSamples; si++) {
          var bx = boundarySamples[si][0], by = boundarySamples[si][1];
          var found = false;
          var x0 = Math.max(0, bx - searchRad), x1 = Math.min(gridW - 1, bx + searchRad);
          var y0 = Math.max(0, by - searchRad), y1 = Math.min(gridH - 1, by + searchRad);
          for (var ny = y0; ny <= y1 && !found; ny++) {
            for (var nx = x0; nx <= x1; nx++) {
              if (isThrough(nx, ny)) { found = true; break; }
            }
          }
          if (found) hits++;
        }
        var ratio = totalSamples > 0 ? hits / totalSamples : 0;
        if (totalSamples === 0 || ratio < 0.55) {
          result = {
            separable: false, hasTabs: false, mask: partMask,
            reason: 'Belum ada potongan tembus penuh di keliling papan, bahan sisa masih menyatu.'
          };
        } else {
          var tabsPresent = hasTabSegments || ratio < 0.96;
          result = {
            separable: true, hasTabs: tabsPresent, mask: partMask,
            reason: tabsPresent
              ? 'Jembatan penahan dilepas secara visual untuk melihat hasil potongan.'
              : 'Potongan keliling tembus, bahan sisa siap digeser.'
          };
        }
      } else {
        // Fallback flood-fill when piece polygons are absent: non-through cells
        // unreachable from sheet borders are treated as cut-free parts.
        var totalCells = gridW * gridH;
        var visited = new Uint8Array(totalCells);
        var queue = new Int32Array(totalCells);
        var head = 0, tail = 0;
        var x, y, idx;
        for (x = 0; x < gridW; x++) {
          idx = x;
          if (!isThrough(x, 0)) { visited[idx] = 1; queue[tail++] = idx; }
          idx = (gridH - 1) * gridW + x;
          if (!visited[idx] && !isThrough(x, gridH - 1)) { visited[idx] = 1; queue[tail++] = idx; }
        }
        for (y = 1; y < gridH - 1; y++) {
          idx = y * gridW;
          if (!visited[idx] && !isThrough(0, y)) { visited[idx] = 1; queue[tail++] = idx; }
          idx = y * gridW + (gridW - 1);
          if (!visited[idx] && !isThrough(gridW - 1, y)) { visited[idx] = 1; queue[tail++] = idx; }
        }
        while (head < tail) {
          var cur = queue[head++];
          var cx = cur % gridW, cy = (cur / gridW) | 0;
          var nIdx;
          if (cx > 0) {
            nIdx = cur - 1;
            if (!visited[nIdx] && !isThrough(cx - 1, cy)) { visited[nIdx] = 1; queue[tail++] = nIdx; }
          }
          if (cx + 1 < gridW) {
            nIdx = cur + 1;
            if (!visited[nIdx] && !isThrough(cx + 1, cy)) { visited[nIdx] = 1; queue[tail++] = nIdx; }
          }
          if (cy > 0) {
            nIdx = cur - gridW;
            if (!visited[nIdx] && !isThrough(cx, cy - 1)) { visited[nIdx] = 1; queue[tail++] = nIdx; }
          }
          if (cy + 1 < gridH) {
            nIdx = cur + gridW;
            if (!visited[nIdx] && !isThrough(cx, cy + 1)) { visited[nIdx] = 1; queue[tail++] = nIdx; }
          }
        }
        var fbMask = new Uint8Array(totalCells);
        var partCells = 0;
        for (idx = 0; idx < totalCells; idx++) {
          if (!visited[idx] && !isThrough(idx % gridW, (idx / gridW) | 0)) {
            fbMask[idx] = 1;
            partCells++;
          }
        }
        if (partCells === 0) {
          result = {
            separable: false, hasTabs: false, mask: fbMask,
            reason: 'Belum ada potongan tembus yang memisahkan kepingan papan.'
          };
        } else {
          result = {
            separable: true, hasTabs: false, mask: fbMask,
            reason: 'Bahan sisa terpisah dari kepingan hasil potongan.'
          };
        }
      }
      cachedSepVer = geometryVersion;
      cachedSepResult = result;
      return result;
    }

    var api = {
      version: 0,
      geometryVersion: 0,
      dirtyAll: true,
      depthScale: DEPTH_SCALE,
      sdfScale: SDF_SCALE,
      widthMm: widthMm, lengthMm: lengthMm, thicknessMm: thickness,
      gridW: gridW, gridH: gridH, vw: vw, vh: vh, cellW: cellW, cellH: cellH,
      originX: originX, originY: originY,
      sheetWidthMm: sheetWidthMm, sheetLengthMm: sheetLengthMm,
      topDepths: topDepths, bottomDepths: bottomDepths,
      topSdf: topSdf, topVDepth: topVDepth, topSloped: topSloped,
      bottomSdf: bottomSdf, bottomVDepth: bottomVDepth, bottomSloped: bottomSloped,
      throughSdf: throughSdf, partMask: partMask, partSdf: partSdf,
      hasPiecePolygons: hasPiecePolygons, rawPieces: rawPieces,
      dirtyRect: dirty, consumeDirty: consumeDirty, segments: segments, passes: built.passes,
      collisions: collisions, totalSegments: total,
      doubleSided: doubleSided, flipAxis: flipAxis, pieceFlipAxis: pieceFlipAxis,
      activeSide: activeSide, overcutMm: overcutMm,
      focusPiece: focus, material: String(o.material || 'plywood_hpl'),
      seekToSegment: seekToSegment,
      getSeekState: function () { return { index: lastTarget, frac: lastFrac, aborted: lastAborted }; },
      toolZOffset: toolZOffset, isThrough: isThrough,
      evaluateScrapSeparation: evaluateScrapSeparation
    };
    Object.defineProperty(api, 'version', { get: function () { return version; } });
    Object.defineProperty(api, 'geometryVersion', { get: function () { return geometryVersion; } });
    Object.defineProperty(api, 'dirtyAll', { get: function () { return dirtyAll; } });
    return api;
  }

  global.SketSimKernel = { createKernel: createKernel, toolZOffset: toolZOffset };
})(typeof window !== 'undefined' ? window : (typeof globalThis !== 'undefined' ? globalThis : this));
