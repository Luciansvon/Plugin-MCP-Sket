/* Live 2D/3D cutter preview. Self-contained ES6 (Chromium CEF), WebGL1 + Canvas2D fallback. */
(function (global) {
  'use strict';

  var VS = [
    'attribute vec3 aPos; attribute vec3 aNorm; attribute vec3 aCol;',
    'uniform mat4 uMVP; varying vec3 vNorm; varying vec3 vCol;',
    'void main(){ vNorm=aNorm; vCol=aCol; gl_Position=uMVP*vec4(aPos,1.0); }'
  ].join('\n');

  var FS = [
    'precision mediump float; varying vec3 vNorm; varying vec3 vCol;',
    'void main(){',
    '  vec3 N=normalize(vNorm);',
    '  vec3 L1=normalize(vec3(0.45,-0.55,0.78));',
    '  vec3 L2=normalize(vec3(-0.65,0.45,0.35));',
    '  vec3 V=normalize(vec3(0.12,-0.65,0.75));',
    '  float d1=max(dot(N,L1),0.0);',
    '  float d2=max(dot(N,L2),0.0);',
    '  float s=pow(max(dot(N,normalize(L1+V)),0.0),32.0)*0.42;',
    '  vec3 lit=vCol*(0.30+d1*0.64+d2*0.20)+vec3(s);',
    '  gl_FragColor=vec4(clamp(lit,0.0,1.0),1.0);',
    '}'
  ].join('\n');

  function finite(v, dflt) {
    if (v === null || v === undefined || (typeof v === 'string' && v.trim() === '')) return dflt;
    var n = Number(v);
    return isFinite(n) ? n : dflt;
  }
  function clamp(v, lo, hi) { return Math.max(lo, Math.min(hi, v)); }

  function defaultFluteMm(t, dia) {
    if (t && t.flute_length_mm !== undefined && t.flute_length_mm !== null && t.flute_length_mm !== '') {
      return clamp(finite(t.flute_length_mm, 20), 1, 400);
    }
    return clamp(dia * 3.5, 12, 45);
  }

  function defaultCutDir(type, rawDir) {
    if (rawDir) return String(rawDir);
    if (type === 'compression') return 'compression';
    if (type === 'down_cut') return 'downcut';
    if (type === 'v_bit' || type === 'forstner' || type === 'surfacing' || type === 'keyhole' || type === 'roundover' || type === 'dovetail' || type === 'bowl_tray') {
      return 'straight';
    }
    return 'upcut';
  }

  function sanitize(t) {
    t = t || {};
    var type = String(t.tool_type || 'end_mill');
    var dia = clamp(finite(t.diameter_mm, 6), 0.2, 500);
    var shank = clamp(finite(t.shank_diameter_mm, dia * 0.85), 0.2, 500);
    var va = finite(t.v_angle_deg, 90);
    if (!isFinite(va) || va <= 0 || va >= 180) va = 90;
    return {
      type: type,
      name: String(t.name || ''),
      dia: dia,
      shank: shank,
      flute: defaultFluteMm(t, dia),
      tipR: clamp(finite(t.tip_radius_mm, dia * 0.25), 0, dia),
      vAngle: clamp(va, 10, 170),
      cut: defaultCutDir(type, t.cut_direction),
      flutes: clamp(finite(t.flutes, 2) | 0, 1, 8)
    };
  }

  function mat4Perspective(fov, aspect, near, far) {
    var f = 1 / Math.tan(fov / 2), nf = 1 / (near - far);
    return new Float32Array([f / aspect, 0, 0, 0, 0, f, 0, 0, 0, 0, (far + near) * nf, -1, 0, 0, 2 * far * near * nf, 0]);
  }

  function mat4LookAt(eye, target, up) {
    function sub(a, b) { return [a[0] - b[0], a[1] - b[1], a[2] - b[2]]; }
    function norm(v) { var l = Math.hypot(v[0], v[1], v[2]) || 1; return [v[0] / l, v[1] / l, v[2] / l]; }
    function cross(a, b) { return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]; }
    function dot(a, b) { return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]; }
    var z = norm(sub(eye, target)), x = norm(cross(up, z)), y = cross(z, x);
    return new Float32Array([x[0], y[0], z[0], 0, x[1], y[1], z[1], 0, x[2], y[2], z[2], 0,
      -dot(x, eye), -dot(y, eye), -dot(z, eye), 1]);
  }

  function mat4Mul(a, b) {
    var o = new Float32Array(16), c, r;
    for (c = 0; c < 4; c++) for (r = 0; r < 4; r++) {
      o[c * 4 + r] = a[r] * b[c * 4] + a[4 + r] * b[c * 4 + 1] + a[8 + r] * b[c * 4 + 2] + a[12 + r] * b[c * 4 + 3];
    }
    return o;
  }

  function compile(gl, type, src) {
    var sh = gl.createShader(type);
    if (!sh) return null;
    gl.shaderSource(sh, src); gl.compileShader(sh);
    if (!gl.getShaderParameter(sh, gl.COMPILE_STATUS)) { gl.deleteShader(sh); return null; }
    return sh;
  }

  function makeProgram(gl) {
    var v = compile(gl, gl.VERTEX_SHADER, VS), f = compile(gl, gl.FRAGMENT_SHADER, FS);
    if (!v || !f) { if (v) gl.deleteShader(v); if (f) gl.deleteShader(f); return null; }
    var p = gl.createProgram();
    if (!p) { gl.deleteShader(v); gl.deleteShader(f); return null; }
    gl.attachShader(p, v); gl.attachShader(p, f); gl.linkProgram(p);
    gl.deleteShader(v); gl.deleteShader(f);
    if (!gl.getProgramParameter(p, gl.LINK_STATUS)) { gl.deleteProgram(p); return null; }
    return p;
  }

  function pushTri(outP, outN, outC, a, b, c, col, fallbackN) {
    var ux = b[0] - a[0], uy = b[1] - a[1], uz = b[2] - a[2];
    var vx = c[0] - a[0], vy = c[1] - a[1], vz = c[2] - a[2];
    var nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx;
    var len = Math.hypot(nx, ny, nz);
    if (len < 1e-6) {
      nx = fallbackN[0]; ny = fallbackN[1]; nz = fallbackN[2];
    } else {
      nx /= len; ny /= len; nz /= len;
    }
    outP.push(a[0], a[1], a[2], b[0], b[1], b[2], c[0], c[1], c[2]);
    outN.push(nx, ny, nz, nx, ny, nz, nx, ny, nz);
    outC.push(col[0], col[1], col[2], col[0], col[1], col[2], col[0], col[1], col[2]);
  }

  function pushQuad(outP, outN, outC, p0, p1, p2, p3, col, nrm) {
    outP.push(p0[0], p0[1], p0[2], p1[0], p1[1], p1[2], p2[0], p2[1], p2[2]);
    outP.push(p0[0], p0[1], p0[2], p2[0], p2[1], p2[2], p3[0], p3[1], p3[2]);
    for (var i = 0; i < 6; i++) {
      outN.push(nrm[0], nrm[1], nrm[2]);
      outC.push(col[0], col[1], col[2]);
    }
  }

  function pushBox(outP, outN, outC, x0, x1, y0, y1, z0, z1, colSide, colTop) {
    var topCol = colTop || colSide;
    pushQuad(outP, outN, outC, [x0, y0, z1], [x1, y0, z1], [x1, y1, z1], [x0, y1, z1], topCol, [0, 0, 1]);
    pushQuad(outP, outN, outC, [x0, y1, z0], [x1, y1, z0], [x1, y0, z0], [x0, y0, z0], colSide, [0, 0, -1]);
    pushQuad(outP, outN, outC, [x0, y0, z0], [x1, y0, z0], [x1, y0, z1], [x0, y0, z1], colSide, [0, -1, 0]);
    pushQuad(outP, outN, outC, [x1, y1, z0], [x0, y1, z0], [x0, y1, z1], [x1, y1, z1], colSide, [0, 1, 0]);
    pushQuad(outP, outN, outC, [x0, y1, z0], [x0, y0, z0], [x0, y0, z1], [x0, y1, z1], colSide, [-1, 0, 0]);
    pushQuad(outP, outN, outC, [x1, y0, z0], [x1, y1, z0], [x1, y1, z1], [x1, y0, z1], colSide, [1, 0, 0]);
  }

  // Right half of the cutting profile, from the top of the flute down to the tip: [radius, y].
  function cuttingOutline(s, rCut, y0, y1) {
    var len = Math.max(1, y1 - y0), tip = clamp(s.tipR / Math.max(s.dia / 2, 0.01) * rCut, 0, rCut), out = [], i, a;
    if (s.type === 'v_bit') {
      var coneH = clamp(rCut / Math.tan(s.vAngle * Math.PI / 360), 0.5, len);
      out = [[rCut, y0], [rCut, y1 - coneH], [0.15, y1]];
    } else if (s.type === 'ball_nose') {
      var br = Math.min(rCut, len * 0.5);
      for (i = 0; i <= 8; i++) { a = Math.PI / 2 * i / 8; out.push([Math.max(0.1, Math.sin(a) * br), y1 - br + Math.cos(a) * br]); }
      out.splice(0, 0, [rCut, y0]);
    } else if (s.type === 'tapered_ball') {
      var tr = Math.max(0.2, Math.min(tip, len * 0.45));
      out.push([rCut, y0], [tr, y1 - tr]);
      for (i = 1; i <= 8; i++) { a = Math.PI / 2 * i / 8; out.push([Math.max(0.05, Math.cos(a) * tr), y1 - tr + Math.sin(a) * tr]); }
    } else if (s.type === 'drill') {
      var ch = Math.min(len * 0.6, rCut * 1.1);
      out = [[rCut, y0], [rCut, y1 - ch], [rCut * 0.35, y1 - ch * 0.25], [0.15, y1]];
    } else if (s.type === 'forstner' || s.type === 'surfacing') {
      out = [[rCut, y0], [rCut, y1 - Math.min(len * 0.4, rCut * 0.5)], [rCut * 0.86, y1]];
    } else if (s.type === 'keyhole') {
      var neck = Math.max(0.2, rCut * 0.42), head = Math.min(len * 0.4, rCut);
      out = [[neck, y0], [neck, y1 - head], [rCut, y1 - head], [rCut, y1]];
    } else if (s.type === 'roundover') {
      var rr = Math.max(0.2, rCut * 0.42), rh = Math.min(len, rr * 2);
      for (i = 0; i <= 8; i++) { a = Math.PI / 2 * i / 8; out.push([rr + (rCut - rr) * Math.sin(a), y1 - rh + Math.cos(a) * rh]); }
      out.splice(0, 0, [rCut, y0]);
    } else if (s.type === 'dovetail') {
      var dtNeck = Math.max(0.2, rCut * 0.55);
      out = [[dtNeck, y0], [dtNeck, y0 + len * 0.12], [rCut, y1 - 0.5], [rCut * 0.96, y1]];
    } else if (s.type === 'bowl_tray') {
      var btCorner = clamp(tip > 0.2 ? tip : rCut * 0.35, 0.2, Math.min(rCut * 0.6, len * 0.45));
      var btFlat = Math.max(0.15, rCut - btCorner);
      out.push([rCut, y0]);
      for (i = 0; i <= 6; i++) {
        a = Math.PI / 2 * i / 6;
        out.push([btFlat + Math.cos(a) * btCorner, y1 - btCorner + Math.sin(a) * btCorner]);
      }
    } else {
      out = [[rCut, y0], [rCut, y1 - Math.min(2, len * 0.1)], [rCut * 0.94, y1]];
    }
    return out.filter(function (pt) { return isFinite(pt[0]) && isFinite(pt[1]); })
      .map(function (pt) { return [clamp(pt[0], 0, 1e5), clamp(pt[1], y0, y1)]; })
      .sort(function (a, b) { return a[1] - b[1]; });
  }

  function cutterRadiusAt(s, r, fl, z) {
    var t = clamp(z / Math.max(fl, 0.1), 0, 1);
    if (s.type === 'v_bit') {
      var coneH = clamp(r / Math.tan(s.vAngle * Math.PI / 360), 0.3, fl);
      return z <= coneH ? Math.max(0.12, r * (z / coneH)) : r;
    }
    if (s.type === 'ball_nose') {
      var br = Math.min(r, fl * 0.5);
      if (z < br) {
        var u = 1 - z / Math.max(br, 0.01);
        return Math.max(0.12, Math.sqrt(Math.max(0, 1 - u * u)) * br);
      }
      return r;
    }
    if (s.type === 'tapered_ball') {
      var tr = clamp(s.tipR / Math.max(s.dia / 2, 0.01) * r, 0.12, Math.min(r, fl * 0.45));
      if (z < tr) {
        var tu = 1 - z / Math.max(tr, 0.01);
        return Math.max(0.12, Math.sqrt(Math.max(0, 1 - tu * tu)) * tr);
      }
      return tr + (r - tr) * ((z - tr) / Math.max(0.2, fl - tr));
    }
    if (s.type === 'drill') {
      var ch = Math.min(fl * 0.6, r * 1.1);
      return z <= ch ? Math.max(0.12, r * (z / Math.max(ch, 0.01))) : r;
    }
    if (s.type === 'roundover') {
      var rr = Math.max(0.15, r * 0.42), rh = Math.min(fl, rr * 2);
      if (z < rh) return rr + (r - rr) * Math.sin((z / Math.max(rh, 0.01)) * Math.PI * 0.5);
      return r;
    }
    if (s.type === 'keyhole') {
      var neck = Math.max(0.15, r * 0.42), head = Math.min(fl * 0.4, r);
      if (z < 0.25) return r * 0.92;
      if (z <= head) return r;
      if (z <= head + 0.4) return r + (neck - r) * ((z - head) / 0.4);
      return neck;
    }
    if (s.type === 'dovetail') {
      var dtNeck = Math.max(0.15, r * 0.55);
      if (z < 0.35) return r * (0.94 + 0.06 * (z / 0.35));
      var bevelEnd = Math.max(0.6, fl * 0.88);
      if (z <= bevelEnd) {
        return r - (r - dtNeck) * ((z - 0.35) / Math.max(0.2, bevelEnd - 0.35));
      }
      return dtNeck;
    }
    if (s.type === 'bowl_tray') {
      var tipScaled = s.tipR / Math.max(s.dia / 2, 0.01) * r;
      var btCorner = clamp(tipScaled > 0.12 ? tipScaled : r * 0.35, 0.12, Math.min(r * 0.6, fl * 0.45));
      var btFlat = Math.max(0.12, r - btCorner);
      if (z < btCorner) {
        var bu = 1 - z / Math.max(btCorner, 0.01);
        return btFlat + Math.sqrt(Math.max(0, 1 - bu * bu)) * btCorner;
      }
      return r;
    }
    if (z < 0.35) return r * (0.94 + 0.06 * (z / 0.35));
    if (t > 0.96) return r * 0.98;
    return r;
  }

  function ringsFor3D(s) {
    var r = clamp(s.dia / 2, 0.1, 60), fl = s.flute;
    var rings = [], i, steps = 10;
    for (i = 0; i <= steps; i++) {
      var z = fl * (i / steps);
      rings.push({ z: z, r: cutterRadiusAt(s, r, fl, z) });
    }
    return rings;
  }

  function revolve(part, zOffset, segs, outP, outN, outC) {
    var rings = part.rings, col = part.color, k, i;
    segs = clamp(segs | 0, 6, 36);
    for (k = 0; k < rings.length - 1; k++) {
      var lo = rings[k], hi = rings[k + 1];
      for (i = 0; i < segs; i++) {
        var a0 = i / segs * Math.PI * 2, a1 = (i + 1) / segs * Math.PI * 2;
        var c0 = Math.cos(a0), s0 = Math.sin(a0), c1 = Math.cos(a1), s1 = Math.sin(a1);
        var v00 = [c0 * lo.r, s0 * lo.r, zOffset + lo.z], v10 = [c1 * lo.r, s1 * lo.r, zOffset + lo.z];
        var v11 = [c1 * hi.r, s1 * hi.r, zOffset + hi.z], v01 = [c0 * hi.r, s0 * hi.r, zOffset + hi.z];
        var fb = [(c0 + c1) * 0.5, (s0 + s1) * 0.5, 0];
        pushTri(outP, outN, outC, v00, v10, v11, col, fb);
        pushTri(outP, outN, outC, v00, v11, v01, col, fb);
      }
    }
    var first = rings[0], last = rings[rings.length - 1];
    for (i = 0; i < segs; i++) {
      var b0 = i / segs * Math.PI * 2, b1 = (i + 1) / segs * Math.PI * 2;
      pushTri(outP, outN, outC,
        [0, 0, zOffset + first.z],
        [Math.cos(b1) * first.r, Math.sin(b1) * first.r, zOffset + first.z],
        [Math.cos(b0) * first.r, Math.sin(b0) * first.r, zOffset + first.z],
        col, [0, 0, -1]);
      pushTri(outP, outN, outC,
        [0, 0, zOffset + last.z],
        [Math.cos(b0) * last.r, Math.sin(b0) * last.r, zOffset + last.z],
        [Math.cos(b1) * last.r, Math.sin(b1) * last.r, zOffset + last.z],
        col, [0, 0, 1]);
    }
  }

  function buildHelicalFlutes(s, outP, outN, outC) {
    var rMax = clamp(s.dia / 2, 0.2, 60), fl = s.flute;
    var rows = 36, segs = 40;
    var flutes = s.type === 'keyhole' ? 2 : clamp(s.flutes, 1, 6);
    var turns = clamp(fl / Math.max(s.dia * 2.1, 6), 0.75, 2.2);
    var isComp = s.cut === 'compression' || s.type === 'compression';
    var isDown = !isComp && (s.cut === 'downcut' || s.type === 'down_cut');
    var isStraight = s.cut === 'straight' && !isComp && !isDown && s.type !== 'end_mill' && s.type !== 'ball_nose' && s.type !== 'tapered_ball' && s.type !== 'drill';
    var zSplit = clamp(Math.min(s.dia * 0.95, fl * 0.34), 2.2, fl * 0.42);
    var tSplit = zSplit / Math.max(fl, 0.1);
    var hasFlutes = s.type !== 'keyhole';

    function sample(row, seg) {
      var t = row / rows;
      var z = t * fl;
      var theta = seg / segs * Math.PI * 2;
      var rBase = cutterRadiusAt(s, rMax, fl, z);
      var edgeFade = clamp(t / 0.06, 0, 1) * clamp((1 - t) / 0.08, 0, 1);
      var gullet = 0;
      if (hasFlutes) {
        var twist = 0;
        if (isComp) {
          twist = t <= tSplit
            ? -t * turns * Math.PI * 2
            : (t - 2 * tSplit) * turns * Math.PI * 2;
        } else if (isDown) {
          twist = t * turns * Math.PI * 2;
        } else if (!isStraight) {
          twist = -t * turns * Math.PI * 2;
        }
        var phase = flutes * (theta + twist);
        gullet = Math.pow(0.5 - 0.5 * Math.cos(phase), 1.45);
      }
      var depthScale = s.type === 'v_bit' || s.type === 'forstner' || s.type === 'surfacing' ? 0.18 : 0.29;
      var rad = Math.max(0.1, rBase * (1 - depthScale * edgeFade * gullet));
      var landCol = isDown ? [0.74, 0.84, 0.96] : (isComp ? [0.88, 0.92, 0.97] : [0.85, 0.90, 0.95]);
      var valleyCol = isDown ? [0.16, 0.24, 0.36] : (isComp ? [0.22, 0.30, 0.42] : [0.20, 0.26, 0.35]);
      var k = clamp(gullet * edgeFade, 0, 1);
      var col = [
        landCol[0] * (1 - k) + valleyCol[0] * k,
        landCol[1] * (1 - k) + valleyCol[1] * k,
        landCol[2] * (1 - k) + valleyCol[2] * k
      ];
      if (isComp && Math.abs(t - tSplit) < 0.036) {
        col = [0.95, 0.78, 0.32];
      }
      return {
        pt: [Math.cos(theta) * rad, Math.sin(theta) * rad, z],
        col: col,
        nrm: [Math.cos(theta), Math.sin(theta), 0]
      };
    }

    var r, i;
    for (r = 0; r < rows; r++) {
      for (i = 0; i < segs; i++) {
        var a = sample(r, i), b = sample(r, i + 1), c = sample(r + 1, i + 1), d = sample(r + 1, i);
        var avgCol = [
          (a.col[0] + b.col[0] + c.col[0] + d.col[0]) * 0.25,
          (a.col[1] + b.col[1] + c.col[1] + d.col[1]) * 0.25,
          (a.col[2] + b.col[2] + c.col[2] + d.col[2]) * 0.25
        ];
        pushTri(outP, outN, outC, a.pt, b.pt, c.pt, avgCol, a.nrm);
        pushTri(outP, outN, outC, a.pt, c.pt, d.pt, avgCol, a.nrm);
      }
    }
    var rTip = cutterRadiusAt(s, rMax, fl, 0);
    for (i = 0; i < segs; i++) {
      var a0 = i / segs * Math.PI * 2, a1 = (i + 1) / segs * Math.PI * 2;
      pushTri(outP, outN, outC,
        [0, 0, 0],
        [Math.cos(a1) * rTip, Math.sin(a1) * rTip, 0],
        [Math.cos(a0) * rTip, Math.sin(a0) * rTip, 0],
        [0.72, 0.79, 0.88], [0, 0, -1]);
    }
  }

  function buildToolMesh(s, boardDepthMm) {
    var r = clamp(s.dia / 2, 0.2, 60), shank = clamp(s.shank / 2, 0.2, 60);
    var zShank = s.flute;
    var shankLen = Math.max(7, s.flute * 0.52);
    var zCollet = zShank + shankLen;
    var colletH = 16;
    var depth = clamp(finite(boardDepthMm, 0), 0, 120);
    var totalH = Math.max(zCollet + colletH, depth + 10);
    var scale = 68 / Math.max(22, totalH);

    var p = [], n = [], c = [], i;
    buildHelicalFlutes(s, p, n, c);

    // Tapered transition + satin steel shank + bronze collar + 8-sided ER collet nut.
    var parts = [
      { rings: [{ z: 0, r: r * 0.96 }, { z: 1.4, r: shank }, { z: shankLen, r: shank }], color: [0.64, 0.69, 0.76], segs: 24, z: zShank },
      { rings: [{ z: 0, r: Math.max(shank * 1.25, r * 1.05) }, { z: 2.2, r: Math.max(shank * 1.45, r * 1.12) }], color: [0.76, 0.60, 0.34], segs: 16, z: zCollet },
      { rings: [{ z: 0, r: Math.max(shank * 1.55, r * 1.18) }, { z: colletH, r: Math.max(shank * 1.42, r * 1.08) }], color: [0.22, 0.27, 0.35], segs: 8, z: zCollet + 2.2 }
    ];
    parts.forEach(function (part) { revolve(part, part.z, part.segs, p, n, c); });

    // Cutaway wood board reference block when board thickness / reach target is supplied.
    if (depth > 0.2) {
      var rRef = Math.max(r, shank);
      var bx0 = rRef + Math.max(3.0, rRef * 0.65);
      var bx1 = bx0 + Math.max(10.0, rRef * 2.5);
      var by0 = -Math.max(5.0, rRef * 1.15);
      var by1 = Math.max(5.0, rRef * 1.15);
      var safe = s.flute >= depth - 1e-6;
      var slabSide = [0.68, 0.50, 0.32];
      var slabTop = [0.85, 0.72, 0.52];
      pushBox(p, n, c, bx0, bx1, by0, by1, 0, depth, slabSide, slabTop);
      var markerCol = safe ? [0.16, 0.78, 0.48] : [0.95, 0.30, 0.26];
      pushBox(p, n, c, bx0 - 0.8, bx1 + 0.4, by0 - 0.3, by1 + 0.3, depth - 0.55, depth + 0.55, markerCol, markerCol);
    }

    for (i = 0; i < p.length; i++) { p[i] *= scale; }
    return { p: p, n: n, c: c, centerZ: (totalH * 0.48) * scale, hasBoard: depth > 0.2, scale: scale };
  }

  function createToolPreview(canvas, options) {
    var mode = options && options.mode === '2d' ? '2d' : '3d';
    var tool = sanitize(options && options.tool);
    var boardDepthMm = clamp(finite(options && options.boardDepthMm, 0), 0, 120);
    var visible = !options || options.visible !== false;
    var onStateChange = options && typeof options.onStateChange === 'function' ? options.onStateChange : null;

    var yaw = 0.55, pitch = 0.22, spin = 0, dragging = false, lastX = 0, lastY = 0;
    var raf = 0, disposed = false, mesh = null, meshDirty = true, gl = null, prog = null, glTried = false, ctxTried = false;
    var eventLost = false;
    var primaryCtx = null, overlays = {}, listeners = [];
    var mq = global.matchMedia && global.matchMedia('(prefers-reduced-motion: reduce)');
    var reduced = !!(mq && mq.matches);
    var userPaused = false;
    var showcaseUntil = 0;
    var bufferUploads = 0;

    function listen(target, name, fn) { target.addEventListener(name, fn); listeners.push([target, name, fn]); }
    function size() { return { w: Math.max(1, finite(canvas.width, 320) | 0), h: Math.max(1, finite(canvas.height, 240) | 0) }; }
    function isEffectivelyVisible() {
      if (disposed || !visible) return false;
      if (global.document && global.document.hidden) return false;
      if (canvas.closest && canvas.closest('[hidden]')) return false;
      return true;
    }
    function notifyState() {
      if (!onStateChange) return;
      try { onStateChange(getState()); } catch (e) { /* never throw from state callback */ }
    }

    function ensureOverlay(kind) {
      if (overlays[kind]) return overlays[kind];
      var el = global.document.createElement('canvas'), dim = size();
      el.width = dim.w; el.height = dim.h;
      el.className = 'tool-preview-overlay';
      el.setAttribute('aria-hidden', 'true');
      var parent = canvas.parentNode;
      if (parent) {
        if (parent.classList) parent.classList.add('tool-preview-host');
        parent.appendChild(el);
      }
      overlays[kind] = el;
      return el;
    }

    function hideOverlays(except) {
      Object.keys(overlays).forEach(function (k) {
        overlays[k].hidden = (k !== except);
      });
    }

    function get2DSurface() {
      if (!ctxTried) { ctxTried = true; try { primaryCtx = canvas.getContext('2d'); } catch (e) { primaryCtx = null; } }
      if (primaryCtx) { hideOverlays(null); return { el: canvas, ctx: primaryCtx }; }
      var el = ensureOverlay('2d'), ctx = el.getContext('2d');
      if (!ctx) return null;
      hideOverlays('2d');
      return { el: el, ctx: ctx };
    }

    function isLost(ctx) {
      return !!(ctx && typeof ctx.isContextLost === 'function' && ctx.isContextLost());
    }

    function bindGLContextEvents(target, isOverlay) {
      if (target.__glCtxBound) return;
      target.__glCtxBound = true;
      listen(target, 'webglcontextlost', function (e) {
        if (e && e.preventDefault) e.preventDefault();
        eventLost = true;
        stop();
        draw();
        notifyState();
      });
      listen(target, 'webglcontextrestored', function () {
        eventLost = false;
        if (isOverlay) {
          target.__prog = target.__gl ? makeProgram(target.__gl) : null;
          target.__bufs = null;
          if (target.__prog) { gl = target.__gl; prog = target.__prog; }
          else { gl = null; prog = null; }
        } else {
          prog = gl ? makeProgram(gl) : null;
          canvas.__bufs = null;
          if (!prog) gl = null;
        }
        meshDirty = true;
        draw();
        if (!userPaused && isEffectivelyVisible()) start(4500);
        notifyState();
      });
    }

    function getGLSurface() {
      if (eventLost) return null;
      if (!glTried) {
        glTried = true;
        try { gl = canvas.getContext('webgl', { antialias: true, preserveDrawingBuffer: true }) || null; } catch (e) { gl = null; }
        if (gl) {
          bindGLContextEvents(canvas, false);
          if (isLost(gl)) return null;
          prog = makeProgram(gl);
        }
        if (!prog) gl = null;
      }
      if (gl) {
        if (isLost(gl)) return null;
        hideOverlays(null);
        return { el: canvas, gl: gl };
      }
      var el = overlays.gl || ensureOverlay('gl');
      if (!el.__glTried) {
        el.__glTried = true;
        try { gl = el.getContext('webgl', { antialias: true, preserveDrawingBuffer: true }) || null; } catch (e) { gl = null; }
        if (gl) {
          bindGLContextEvents(el, true);
          if (isLost(gl)) return null;
          prog = makeProgram(gl);
        }
        if (!prog) gl = null;
      } else {
        gl = el.__gl || null; prog = el.__prog || null;
      }
      if (gl) {
        if (isLost(gl)) return null;
        el.__gl = gl; el.__prog = prog; hideOverlays('gl'); return { el: el, gl: gl };
      }
      return null;
    }

    function drawBackground(ctx, w, h, flat) {
      var bg = ctx.createRadialGradient(w * 0.5, h * 0.42, 6, w * 0.5, h * 0.5, Math.max(w, h) * 0.8);
      bg.addColorStop(0, flat ? '#111927' : '#1a2333');
      bg.addColorStop(1, '#0b0f17');
      ctx.fillStyle = bg; ctx.fillRect(0, 0, w, h);
    }

    function drawArrow(ctx, x1, y1, x2, y2, dir) {
      ctx.beginPath(); ctx.moveTo(x1, y1); ctx.lineTo(x2, y2); ctx.stroke();
      if (!dir) return;
      var ang = Math.atan2(y2 - y1, x2 - x1);
      var tipX = dir > 0 ? x2 : x1, tipY = dir > 0 ? y2 : y1;
      var back = dir > 0 ? ang : ang + Math.PI;
      ctx.beginPath();
      ctx.moveTo(tipX, tipY);
      ctx.lineTo(tipX - 4 * Math.cos(back - 0.5), tipY - 4 * Math.sin(back - 0.5));
      ctx.moveTo(tipX, tipY);
      ctx.lineTo(tipX - 4 * Math.cos(back + 0.5), tipY - 4 * Math.sin(back + 0.5));
      ctx.stroke();
    }

    function drawProfile() {
      var s = get2DSurface();
      if (!s) return;
      var ctx = s.ctx, dim = size(), w = dim.w, h = dim.h;
      if (s.el.width !== w) s.el.width = w;
      if (s.el.height !== h) s.el.height = h;
      drawBackground(ctx, w, h, true);

      var hasBoard = boardDepthMm > 0.2;
      var cx = hasBoard ? w * 0.36 : w * 0.5;
      var maxD = Math.max(tool.dia, tool.shank, 4);
      var maxSpanY = Math.max(tool.flute + 26, boardDepthMm + 24);
      var scale = Math.min((w * (hasBoard ? 0.25 : 0.34)) / maxD, (h * 0.44) / maxSpanY);
      if (!isFinite(scale) || scale <= 0) scale = 1;
      var rCut = clamp(tool.dia * 0.5 * scale, 2, w * 0.38);
      var rShank = clamp(tool.shank * 0.5 * scale, 2, w * 0.38);
      var colletH = Math.max(10, h * 0.12), shankH = Math.max(10, h * 0.16);
      var fluteH = clamp(tool.flute * scale, 14, h * 0.46);
      var yCollet = 14, yShank = yCollet + colletH, yFlute = yShank + shankH, yTip = yFlute + fluteH;
      var outline = cuttingOutline(tool, rCut, yFlute, yTip);

      ctx.save();
      ctx.strokeStyle = 'rgba(148,163,184,0.35)'; ctx.setLineDash([4, 4]); ctx.lineWidth = 1;
      ctx.beginPath(); ctx.moveTo(cx, 6); ctx.lineTo(cx, h - 6); ctx.stroke();
      ctx.setLineDash([]);
      var colletW = Math.max(rShank * 1.75, 12);
      ctx.fillStyle = '#334155'; ctx.strokeStyle = '#94a3b8';
      ctx.fillRect(cx - colletW, yCollet, colletW * 2, colletH); ctx.strokeRect(cx - colletW, yCollet, colletW * 2, colletH);
      ctx.fillStyle = '#64748b';
      ctx.fillRect(cx - rShank, yShank, rShank * 2, shankH); ctx.strokeRect(cx - rShank, yShank, rShank * 2, shankH);

      ctx.beginPath();
      ctx.moveTo(cx + outline[0][0], outline[0][1]);
      outline.forEach(function (pt) { ctx.lineTo(cx + pt[0], pt[1]); });
      for (var i = outline.length - 1; i >= 0; i--) ctx.lineTo(cx - outline[i][0], outline[i][1]);
      ctx.closePath();
      ctx.save(); ctx.clip();
      var grad = ctx.createLinearGradient(cx - rCut, 0, cx + rCut, 0);
      grad.addColorStop(0, '#0c2440'); grad.addColorStop(0.32, '#7dd3fc'); grad.addColorStop(0.55, '#e0f2fe'); grad.addColorStop(1, '#0369a1');
      ctx.fillStyle = grad; ctx.fill();

      var down = tool.cut === 'downcut', comp = tool.cut === 'compression';
      ctx.strokeStyle = 'rgba(224,242,254,0.85)'; ctx.lineWidth = 1.2;
      var splitY = yTip - fluteH * 0.36;
      for (var f = 0; f < 5; f++) {
        var yy = yFlute + 5 + f * (fluteH - 12) / 5;
        var dir = comp ? (yy > splitY ? -1 : 1) : (down ? -1 : 1);
        var xA = cx - rCut * 0.85, xB = cx + rCut * 0.85;
        var yA = yy + (dir > 0 ? 7 : 0), yB = yy + (dir > 0 ? 0 : 7);
        drawArrow(ctx, xA, yA, xB, yB, dir > 0 ? 1 : -1);
      }
      if (comp) {
        ctx.strokeStyle = '#fbbf24'; ctx.lineWidth = 1.6;
        ctx.beginPath(); ctx.moveTo(cx - rCut, splitY); ctx.lineTo(cx + rCut, splitY); ctx.stroke();
      }
      ctx.restore();
      ctx.strokeStyle = '#38bdf8'; ctx.lineWidth = 1.6; ctx.stroke();

      if (hasBoard && w >= 160) {
        var boardH = clamp(boardDepthMm * scale, 6, h * 0.56);
        var bx = cx + Math.max(rCut, rShank) + 16;
        var bw = Math.min(72, Math.max(32, w - bx - 16));
        var byTop = yTip - boardH;
        var safe = tool.flute >= boardDepthMm - 1e-6;
        ctx.fillStyle = 'rgba(180, 130, 82, 0.35)';
        ctx.strokeStyle = safe ? '#4ade80' : '#f87171';
        ctx.lineWidth = 1.5;
        ctx.fillRect(bx, byTop, bw, boardH);
        ctx.strokeRect(bx, byTop, bw, boardH);
        ctx.fillStyle = safe ? '#86efac' : '#fca5a5';
        ctx.font = '10px "Segoe UI", sans-serif'; ctx.textAlign = 'left';
        ctx.fillText('Potong ' + boardDepthMm.toFixed(1) + ' mm', bx, Math.max(12, byTop - 5));
      }
      ctx.restore();

      if (w >= 150 && h >= 120) {
        ctx.fillStyle = '#e2e8f0'; ctx.font = '10.5px "Segoe UI", sans-serif'; ctx.textAlign = 'left';
        ctx.fillText('Ø ' + tool.dia.toFixed(1) + ' mm', 8, yFlute - 5);
        ctx.fillStyle = '#cbd5e1';
        ctx.fillText('Gagang ' + tool.shank.toFixed(1) + ' mm', 8, yShank + shankH * 0.65);
        var dx = cx - Math.max(rCut, rShank) - 10;
        if (dx > 52) {
          ctx.strokeStyle = '#94a3b8'; ctx.lineWidth = 1;
          ctx.beginPath(); ctx.moveTo(dx, yFlute); ctx.lineTo(dx, yTip);
          ctx.moveTo(dx - 3, yFlute); ctx.lineTo(dx + 3, yFlute);
          ctx.moveTo(dx - 3, yTip); ctx.lineTo(dx + 3, yTip); ctx.stroke();
          ctx.textAlign = 'right';
          ctx.fillText('Tajam ' + tool.flute.toFixed(0) + ' mm', dx - 5, yFlute + fluteH * 0.55);
        } else {
          ctx.fillText('Tajam ' + tool.flute.toFixed(0) + ' mm', 8, yFlute + fluteH * 0.55);
        }
        var cutLabel = comp ? 'Kompresi (naik + turun)' : (down ? 'Down-cut (tekan bawah)' : (tool.cut === 'straight' ? 'Lurus' : 'Up-cut (tarik atas)'));
        ctx.textAlign = 'center'; ctx.fillStyle = '#e2e8f0';
        ctx.fillText('Arah: ' + cutLabel, w * 0.5, Math.min(h - 6, yTip + 16));
      }
    }

    function ensureSurfaceBuffers(glc, surf) {
      var needCreate = !surf.el.__bufs;
      if (needCreate) {
        surf.el.__bufs = {
          p: glc.createBuffer(),
          n: glc.createBuffer(),
          c: glc.createBuffer()
        };
      }
      if (needCreate || meshDirty || !mesh) {
        if (meshDirty || !mesh) {
          mesh = buildToolMesh(tool, boardDepthMm);
          meshDirty = false;
        }
        var bufs = surf.el.__bufs;
        glc.bindBuffer(glc.ARRAY_BUFFER, bufs.p);
        glc.bufferData(glc.ARRAY_BUFFER, new Float32Array(mesh.p), glc.STATIC_DRAW);
        glc.bindBuffer(glc.ARRAY_BUFFER, bufs.n);
        glc.bufferData(glc.ARRAY_BUFFER, new Float32Array(mesh.n), glc.STATIC_DRAW);
        glc.bindBuffer(glc.ARRAY_BUFFER, bufs.c);
        glc.bufferData(glc.ARRAY_BUFFER, new Float32Array(mesh.c), glc.STATIC_DRAW);
        bufferUploads += 1;
      }
      return surf.el.__bufs;
    }

    function draw3DWebGL() {
      var surf = getGLSurface();
      if (!surf || isLost(surf.gl)) return false;
      var glc = surf.gl, el = surf.el, dim = size();
      if (el.width !== dim.w) el.width = dim.w;
      if (el.height !== dim.h) el.height = dim.h;
      var bufs = ensureSurfaceBuffers(glc, surf);
      glc.viewport(0, 0, el.width, el.height);
      glc.clearColor(0.055, 0.075, 0.115, 1);
      glc.clear(glc.COLOR_BUFFER_BIT | glc.DEPTH_BUFFER_BIT);
      glc.enable(glc.DEPTH_TEST); glc.depthFunc(glc.LEQUAL);

      var a = yaw + spin, cp = Math.cos(pitch);
      var d = mesh.hasBoard ? 124 : 108;
      var target = mesh.hasBoard ? [8.5, 0, mesh.centerZ] : [0, 0, mesh.centerZ];
      var eye = [
        target[0] + d * cp * Math.sin(a),
        target[1] - d * cp * Math.cos(a),
        target[2] + d * Math.sin(pitch)
      ];
      var mvp = mat4Mul(
        mat4Perspective(0.66, el.width / Math.max(1, el.height), 1, 600),
        mat4LookAt(eye, target, [0, 0, 1])
      );

      glc.useProgram(prog);
      glc.uniformMatrix4fv(glc.getUniformLocation(prog, 'uMVP'), false, mvp);
      var aP = glc.getAttribLocation(prog, 'aPos'), aN = glc.getAttribLocation(prog, 'aNorm'), aC = glc.getAttribLocation(prog, 'aCol');
      [[aP, bufs.p], [aN, bufs.n], [aC, bufs.c]].forEach(function (pair) {
        if (pair[0] < 0) return;
        glc.enableVertexAttribArray(pair[0]); glc.bindBuffer(glc.ARRAY_BUFFER, pair[1]); glc.vertexAttribPointer(pair[0], 3, glc.FLOAT, false, 0, 0);
      });
      glc.drawArrays(glc.TRIANGLES, 0, mesh.p.length / 3);
      return true;
    }

    function draw3DFallback() {
      var s = get2DSurface();
      if (!s) return;
      var ctx = s.ctx, dim = size(), w = dim.w, h = dim.h;
      if (s.el.width !== w) s.el.width = w;
      if (s.el.height !== h) s.el.height = h;
      drawBackground(ctx, w, h, false);
      var hasBoard = boardDepthMm > 0.2;
      var cx = hasBoard ? w * 0.38 : w * 0.5;
      var r = clamp(tool.dia * 0.5 * Math.min(w / 90, 2.2), 3, w * 0.36);
      var shankR = clamp(tool.shank * 0.5 * Math.min(w / 90, 2.2), 3, w * 0.36);
      var yCollet = h * 0.08, colletH = h * 0.14, yShank = yCollet + colletH, shankH = h * 0.18;
      var yFlute = yShank + shankH, fluteH = Math.min(h * 0.44, Math.max(24, tool.flute * (h / 120)));
      var yTip = Math.min(h - 24, yFlute + fluteH), perspY = Math.max(2.5, r * 0.26);
      var colletW = Math.max(shankR * 1.75, 12);

      var cg = ctx.createLinearGradient(cx - colletW, 0, cx + colletW, 0);
      cg.addColorStop(0, '#0f172a'); cg.addColorStop(0.3, '#475569'); cg.addColorStop(0.7, '#1e293b'); cg.addColorStop(1, '#090d16');
      ctx.fillStyle = cg; ctx.fillRect(cx - colletW, yCollet, colletW * 2, colletH);
      ctx.fillStyle = '#334155';
      ctx.beginPath(); ctx.ellipse(cx, yCollet, colletW, Math.max(3, colletW * 0.22), 0, 0, Math.PI * 2); ctx.fill();

      var sg = ctx.createLinearGradient(cx - shankR, 0, cx + shankR, 0);
      sg.addColorStop(0, '#334155'); sg.addColorStop(0.35, '#f1f5f9'); sg.addColorStop(0.7, '#64748b'); sg.addColorStop(1, '#1e293b');
      ctx.fillStyle = sg; ctx.fillRect(cx - shankR, yShank, shankR * 2, shankH);

      var outline = cuttingOutline(tool, r, yFlute, yTip);
      ctx.beginPath(); ctx.moveTo(cx + outline[0][0], outline[0][1]);
      outline.forEach(function (pt) { ctx.lineTo(cx + pt[0], pt[1]); });
      for (var i = outline.length - 1; i >= 0; i--) ctx.lineTo(cx - outline[i][0], outline[i][1]);
      ctx.closePath();
      var cut = ctx.createLinearGradient(cx - r, 0, cx + r, 0);
      cut.addColorStop(0, '#1e3a5f'); cut.addColorStop(0.3, '#e0f2fe'); cut.addColorStop(0.6, '#7dd3fc'); cut.addColorStop(1, '#0369a1');
      ctx.fillStyle = cut; ctx.fill(); ctx.strokeStyle = 'rgba(224,242,254,0.5)'; ctx.lineWidth = 1; ctx.stroke();

      if (['v_bit', 'ball_nose', 'tapered_ball', 'drill', 'bowl_tray'].indexOf(tool.type) < 0) {
        ctx.fillStyle = '#0369a1'; ctx.beginPath(); ctx.ellipse(cx, yTip, r, perspY, 0, 0, Math.PI * 2); ctx.fill();
      }

      var down = tool.cut === 'downcut', comp = tool.cut === 'compression';
      var phase = ((spin * 0.12) % 1 + 1) % 1;
      var splitY = yTip - fluteH * 0.36;
      ctx.strokeStyle = 'rgba(11,22,41,0.72)'; ctx.lineWidth = 2;
      for (var f = 0; f < 4; f++) {
        var t = (f + phase) / 4, yy = yFlute + t * Math.max(4, fluteH - 10);
        var dir = comp ? (yy > splitY ? -1 : 1) : (down ? -1 : 1);
        ctx.beginPath();
        ctx.moveTo(cx - r * 0.9, yy + (dir > 0 ? 8 : 0));
        ctx.quadraticCurveTo(cx, yy + 3, cx + r * 0.9, yy + (dir > 0 ? 0 : 8));
        ctx.stroke();
      }
      if (comp) {
        ctx.strokeStyle = '#fbbf24'; ctx.lineWidth = 2;
        ctx.beginPath(); ctx.moveTo(cx - r, splitY); ctx.lineTo(cx + r, splitY); ctx.stroke();
      }

      if (hasBoard && w >= 160) {
        var boardH = Math.min(h * 0.56, Math.max(12, boardDepthMm * (h / 120)));
        var bx = cx + Math.max(r, shankR) + 16;
        var bw = Math.min(72, Math.max(28, w - bx - 16));
        var byTop = yTip - boardH;
        var safe = tool.flute >= boardDepthMm - 1e-6;
        ctx.fillStyle = 'rgba(180, 130, 82, 0.45)';
        ctx.fillRect(bx, byTop, bw, boardH);
        ctx.strokeStyle = safe ? '#4ade80' : '#f87171'; ctx.lineWidth = 1.5;
        ctx.strokeRect(bx, byTop, bw, boardH);
      }

      if (w >= 140) {
        ctx.fillStyle = '#e2e8f0'; ctx.font = '11px "Segoe UI", sans-serif'; ctx.textAlign = 'center';
        ctx.fillText('Ø ' + tool.dia.toFixed(1) + ' mm · Tajam ' + tool.flute.toFixed(0) + ' mm', w * 0.5, Math.min(h - 8, yTip + 18));
      }
    }

    function draw() {
      if (disposed) return;
      try {
        if (mode === '2d') drawProfile();
        else if (!draw3DWebGL()) draw3DFallback();
      } catch (e) {
        try { if (mode === '3d') draw3DFallback(); else drawProfile(); } catch (e2) { /* never throw from a paint callback */ }
      }
    }

    function stop() {
      if (raf) {
        if (global.cancelAnimationFrame) global.cancelAnimationFrame(raf);
        raf = 0;
        notifyState();
      }
    }

    function tick() {
      if (!isEffectivelyVisible() || mode !== '3d' || reduced || userPaused || eventLost || isLost(gl)) {
        raf = 0;
        notifyState();
        return;
      }
      if (showcaseUntil > 0 && Date.now() >= showcaseUntil) {
        showcaseUntil = 0;
        userPaused = true;
        raf = 0;
        notifyState();
        return;
      }
      spin += 0.011;
      draw();
      raf = global.requestAnimationFrame ? global.requestAnimationFrame(tick) : 0;
    }

    function start(autoTimeoutMs) {
      if (!isEffectivelyVisible() || mode !== '3d' || reduced || userPaused || eventLost || isLost(gl)) return;
      if (typeof autoTimeoutMs === 'number' && autoTimeoutMs > 0) {
        showcaseUntil = Date.now() + autoTimeoutMs;
      }
      if (raf) return;
      raf = global.requestAnimationFrame ? global.requestAnimationFrame(tick) : 0;
      notifyState();
    }

    listen(canvas, 'pointerdown', function (e) {
      if (mode !== '3d') return;
      dragging = true; lastX = finite(e.clientX, 0); lastY = finite(e.clientY, 0);
      try { canvas.setPointerCapture(e.pointerId); } catch (err) {}
    });
    listen(canvas, 'pointermove', function (e) {
      if (!dragging || mode !== '3d') return;
      yaw += (finite(e.clientX, 0) - lastX) * 0.008;
      pitch = clamp(pitch + (finite(e.clientY, 0) - lastY) * 0.008, -1.3, 1.3);
      lastX = finite(e.clientX, 0); lastY = finite(e.clientY, 0);
      draw();
    });
    ['pointerup', 'pointercancel', 'pointerleave'].forEach(function (name) {
      listen(canvas, name, function () { dragging = false; });
    });

    listen(canvas, 'keydown', function (e) {
      if (mode !== '3d') return;
      if (e.key === 'ArrowLeft') { e.preventDefault(); nudgeView(-0.22, 0); }
      else if (e.key === 'ArrowRight') { e.preventDefault(); nudgeView(0.22, 0); }
      else if (e.key === 'ArrowUp') { e.preventDefault(); nudgeView(0, 0.16); }
      else if (e.key === 'ArrowDown') { e.preventDefault(); nudgeView(0, -0.16); }
      else if (e.key === 'Home' || e.key === '0') { e.preventDefault(); resetView(); }
      else if (e.key === ' ' || e.key === 'Enter') { e.preventDefault(); togglePause(); }
    });

    if (global.document && global.document.addEventListener) {
      listen(global.document, 'visibilitychange', function () {
        if (global.document.hidden) stop();
        else if (isEffectivelyVisible()) {
          draw();
          if (!userPaused && (showcaseUntil === 0 || Date.now() < showcaseUntil)) start();
        }
      });
    }

    if (mq) {
      var onReducedChange = function (e) {
        reduced = !!e.matches;
        if (reduced) stop();
        else start(4500);
      };
      if (mq.addEventListener) listen(mq, 'change', onReducedChange);
    }

    function setTool(spec) {
      if (disposed) return;
      tool = sanitize(spec);
      meshDirty = true;
      draw();
      if (!userPaused && isEffectivelyVisible()) start(4500);
    }

    function setBoardDepth(mm) {
      if (disposed) return;
      var next = clamp(finite(mm, 0), 0, 120);
      if (Math.abs(next - boardDepthMm) < 1e-6) return;
      boardDepthMm = next;
      meshDirty = true;
      draw();
    }

    function setMode(next) {
      if (disposed || (next !== '2d' && next !== '3d')) return;
      if (mode === next) return;
      mode = next;
      if (mode === '2d') stop();
      draw();
      if (mode === '3d' && !userPaused) start(4500);
      notifyState();
    }

    function setPaused(paused) {
      if (disposed) return;
      userPaused = !!paused;
      if (userPaused) {
        showcaseUntil = 0;
        stop();
      } else {
        showcaseUntil = 0;
        start(0);
      }
      notifyState();
    }

    function togglePause() {
      setPaused(!userPaused && !!raf);
      return !userPaused;
    }

    function setVisible(nextVisible) {
      if (disposed) return;
      var flag = !!nextVisible;
      if (visible === flag) return;
      visible = flag;
      if (!visible) stop();
      else {
        draw();
        if (!userPaused) start(4500);
      }
    }

    function resetView() {
      if (disposed) return;
      yaw = 0.55;
      pitch = 0.22;
      spin = 0;
      draw();
      notifyState();
    }

    function nudgeView(dYaw, dPitch) {
      if (disposed) return;
      yaw += finite(dYaw, 0);
      pitch = clamp(pitch + finite(dPitch, 0), -1.3, 1.3);
      draw();
    }

    function getState() {
      return {
        mode: mode,
        paused: userPaused,
        spinning: !!raf,
        reduced: reduced,
        yaw: yaw,
        pitch: pitch,
        boardDepthMm: boardDepthMm,
        rendererMode: mode === '2d' ? 'canvas2d' : ((gl && !eventLost && !isLost(gl)) ? 'webgl' : 'canvas2d'),
        bufferUploads: bufferUploads
      };
    }

    function dispose() {
      if (disposed) return;
      disposed = true; stop();
      listeners.forEach(function (l) { try { l[0].removeEventListener(l[1], l[2]); } catch (e) {} });
      listeners = [];
      canvas.__glCtxBound = false;
      if (gl && canvas.__bufs) {
        try { gl.deleteBuffer(canvas.__bufs.p); gl.deleteBuffer(canvas.__bufs.n); gl.deleteBuffer(canvas.__bufs.c); } catch (e) {}
      }
      canvas.__bufs = null;
      if (gl && prog) { try { gl.deleteProgram(prog); } catch (e) {} }
      Object.keys(overlays).forEach(function (k) {
        var el = overlays[k], og = el.__gl, op = el.__prog;
        el.__glCtxBound = false;
        if (og && el.__bufs) {
          try { og.deleteBuffer(el.__bufs.p); og.deleteBuffer(el.__bufs.n); og.deleteBuffer(el.__bufs.c); } catch (e) {}
        }
        el.__bufs = null;
        if (og && op) { try { og.deleteProgram(op); } catch (e) {} }
        if (el.parentNode) el.parentNode.removeChild(el);
      });
      overlays = {}; gl = null; prog = null;
    }

    draw();
    if (visible) start(4500);
    return {
      setTool: setTool,
      setBoardDepth: setBoardDepth,
      setMode: setMode,
      setPaused: setPaused,
      togglePause: togglePause,
      setVisible: setVisible,
      resetView: resetView,
      nudgeView: nudgeView,
      getState: getState,
      dispose: dispose
    };
  }

  global.SketToolPreview = { createToolPreview: createToolPreview };
})(typeof window !== 'undefined' ? window : this);
