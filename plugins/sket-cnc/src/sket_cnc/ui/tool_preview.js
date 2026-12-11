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
    '  vec3 N=normalize(vNorm), L=normalize(vec3(0.4,-0.5,0.85));',
    '  vec3 V=vec3(0.0,0.0,1.0);',
    '  float d=max(dot(N,L),0.0);',
    '  float s=pow(max(dot(N,normalize(L+V)),0.0),24.0)*0.35;',
    '  gl_FragColor=vec4(vCol*(0.38+d*0.68)+vec3(s),1.0);',
    '}'
  ].join('\n');

  function finite(v, dflt) { var n = Number(v); return isFinite(n) ? n : dflt; }
  function clamp(v, lo, hi) { return Math.max(lo, Math.min(hi, v)); }
  function sanitize(t) {
    t = t || {};
    var dia = clamp(finite(t.diameter_mm, 6), 0.2, 500);
    var shank = clamp(finite(t.shank_diameter_mm, dia * 0.85), 0.2, 500);
    var va = finite(t.v_angle_deg, 90);
    if (!isFinite(va) || va <= 0 || va >= 180) va = 90;
    var s = {
      type: String(t.tool_type || 'end_mill'),
      name: String(t.name || ''),
      dia: dia,
      shank: shank,
      flute: clamp(finite(t.flute_length_mm, 20), 1, 400),
      tipR: clamp(finite(t.tip_radius_mm, dia * 0.25), 0, dia),
      vAngle: clamp(va, 10, 170),
      cut: String(t.cut_direction || 'upcut'),
      flutes: clamp(finite(t.flutes, 2) | 0, 1, 8)
    };
    return s;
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

  // Right half of the cutting profile, from the top of the flute down to the tip: [radius, y].
  function cuttingOutline(s, rCut, y0, y1) {
    var len = Math.max(1, y1 - y0), tip = clamp(s.tipR / Math.max(s.dia / 2, 0.01) * rCut, 0, rCut), out = [], i, a;
    if (s.type === 'v_bit') {
      var coneH = clamp(rCut / Math.tan(s.vAngle * Math.PI / 360), 0.5, len);
      out = [[rCut, y0], [rCut * 0.65, y0 + coneH * 0.65], [0.15, y0 + coneH], [0.15, y1]];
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
    } else {
      out = [[rCut, y0], [rCut, y1 - Math.min(2, len * 0.1)], [rCut * 0.94, y1]];
    }
    return out.filter(function (pt) { return isFinite(pt[0]) && isFinite(pt[1]); })
      .map(function (pt) { return [clamp(pt[0], 0, 1e5), clamp(pt[1], y0, y1)]; })
      .sort(function (a, b) { return a[1] - b[1]; }); // keep the 2D profile monotonic from shank to tip
  }

  function ringsFor3D(s) {
    var r = clamp(s.dia / 2, 0.1, 60), fl = s.flute, tip = clamp(s.tipR / Math.max(s.dia / 2, 0.01) * r, 0, r), rings = [], i, a;
    if (s.type === 'v_bit') {
      var h = clamp(r / Math.tan(s.vAngle * Math.PI / 360), 0.3, fl);
      rings = [{ z: 0, r: 0.05 }, { z: h, r: r }, { z: fl, r: r }];
    } else if (s.type === 'ball_nose') {
      var br = Math.min(r, fl * 0.5);
      for (i = 0; i <= 6; i++) { a = Math.PI / 2 * i / 6; rings.push({ z: br - Math.cos(a) * br, r: Math.max(0.05, Math.sin(a) * br) }); }
      rings.push({ z: fl, r: r });
    } else if (s.type === 'tapered_ball') {
      var tr = Math.max(0.1, tip), coneZ = Math.max(0.3, fl - tr);
      for (i = 0; i <= 6; i++) { a = Math.PI / 2 * i / 6; rings.push({ z: tr - Math.cos(a) * tr, r: Math.max(0.05, Math.sin(a) * tr) }); }
      rings.push({ z: tr + coneZ, r: r }, { z: fl, r: r });
    } else if (s.type === 'drill') {
      var ch = Math.min(fl * 0.6, r * 1.1);
      rings = [{ z: 0, r: 0.05 }, { z: ch, r: r }, { z: fl, r: r }];
    } else if (s.type === 'roundover') {
      var rr = Math.max(0.1, r * 0.42), rh = Math.min(fl, rr * 2);
      for (i = 0; i <= 6; i++) { a = Math.PI / 2 * i / 6; rings.push({ z: rh - Math.cos(a) * rh, r: rr + (r - rr) * Math.sin(a) }); }
      rings.push({ z: fl, r: r });
    } else if (s.type === 'keyhole') {
      var neck = Math.max(0.1, r * 0.42), head = Math.min(fl * 0.4, r);
      rings = [{ z: 0, r: r * 0.9 }, { z: head, r: r }, { z: head + 0.2, r: neck }, { z: fl, r: neck }];
    } else if (s.type === 'forstner' || s.type === 'surfacing') {
      rings = [{ z: 0, r: r * 0.94 }, { z: 0.3, r: r }, { z: fl, r: r }];
    } else {
      rings = [{ z: 0, r: r * 0.96 }, { z: 0.3, r: r }, { z: fl, r: r }];
    }
    return rings.filter(function (o) { return isFinite(o.z) && isFinite(o.r) && o.r >= 0; });
  }

  function revolve(part, zOffset, segs, stripes, outP, outN, outC) {
    var rings = part.rings, col = part.color, k, i;
    segs = clamp(segs | 0, 8, 32);
    for (k = 0; k < rings.length - 1; k++) {
      var lo = rings[k], hi = rings[k + 1], dr = hi.r - lo.r, dz = hi.z - lo.z;
      var slope = clamp(dr / (Math.abs(dz) + 0.001), -3, 3);
      for (i = 0; i < segs; i++) {
        var a0 = i / segs * Math.PI * 2, a1 = (i + 1) / segs * Math.PI * 2;
        var c0 = Math.cos(a0), s0 = Math.sin(a0), c1 = Math.cos(a1), s1 = Math.sin(a1);
        var shade = stripes && i % 6 < 2 ? 0.45 : 1;
        var cc = [col[0] * shade, col[1] * shade, col[2] * shade];
        var n0 = [c0, s0, clamp(-slope, -0.8, 0.8)], n1 = [c1, s1, clamp(-slope, -0.8, 0.8)];
        var nrm = function (n) { var l = Math.hypot(n[0], n[1], n[2]) || 1; return [n[0] / l, n[1] / l, n[2] / l]; };
        n0 = nrm(n0); n1 = nrm(n1);
        var v00 = [c0 * lo.r, s0 * lo.r, zOffset + lo.z], v10 = [c1 * lo.r, s1 * lo.r, zOffset + lo.z];
        var v11 = [c1 * hi.r, s1 * hi.r, zOffset + hi.z], v01 = [c0 * hi.r, s0 * hi.r, zOffset + hi.z];
        [[v00, n0], [v10, n1], [v11, n1], [v00, n0], [v11, n1], [v01, n0]].forEach(function (pair) {
          outP.push(pair[0][0], pair[0][1], pair[0][2]);
          outN.push(pair[1][0], pair[1][1], pair[1][2]);
          outC.push(cc[0], cc[1], cc[2]);
        });
      }
    }
    var last = rings[rings.length - 1];
    for (i = 0; i < segs; i++) {
      var b0 = i / segs * Math.PI * 2, b1 = (i + 1) / segs * Math.PI * 2;
      [[0, 0, zOffset + last.z], [Math.cos(b0) * last.r, Math.sin(b0) * last.r, zOffset + last.z],
        [Math.cos(b1) * last.r, Math.sin(b1) * last.r, zOffset + last.z]].forEach(function (pt) {
        outP.push(pt[0], pt[1], pt[2]); outN.push(0, 0, 1); outC.push(col[0], col[1], col[2]);
      });
    }
  }

  function buildToolMesh(s) {
    var r = clamp(s.dia / 2, 0.1, 60), shank = clamp(s.shank / 2, 0.1, 60);
    var zShank = s.flute, zCollet = zShank + Math.max(6, s.flute * 0.55);
    var scale = 72 / Math.max(20, zCollet + 18);
    var parts = [
      { rings: ringsFor3D(s), color: [0.78, 0.88, 0.96], segs: 24, stripes: true, z: 0 },
      { rings: [{ z: 0, r: shank }, { z: zCollet - zShank, r: shank }], color: [0.60, 0.66, 0.74], segs: 18, stripes: false, z: zShank },
      { rings: [{ z: 0, r: Math.max(shank * 1.5, r * 1.1) }, { z: 18, r: Math.max(shank * 1.35, r) }], color: [0.26, 0.30, 0.38], segs: 16, stripes: false, z: zCollet }
    ];
    var p = [], n = [], c = [], i;
    parts.forEach(function (part) { revolve(part, part.z, part.segs, part.stripes, p, n, c); });
    for (i = 0; i < p.length; i++) { p[i] *= scale; }
    return { p: p, n: n, c: c };
  }

  function createToolPreview(canvas, options) {
    var mode = options && options.mode === '2d' ? '2d' : '3d';
    var tool = sanitize(null), yaw = 0.55, pitch = 0.22, spin = 0, dragging = false, lastX = 0, lastY = 0;
    var raf = 0, disposed = false, mesh = null, gl = null, prog = null, glTried = false, ctxTried = false;
    var primaryCtx = null, overlays = {}, listeners = [];
    var mq = global.matchMedia && global.matchMedia('(prefers-reduced-motion: reduce)');
    var reduced = !!(mq && mq.matches);

    function listen(target, name, fn) { target.addEventListener(name, fn); listeners.push([target, name, fn]); }
    function size() { return { w: Math.max(1, finite(canvas.width, 320) | 0), h: Math.max(1, finite(canvas.height, 240) | 0) }; }
    function ensureOverlay(kind) {
      if (overlays[kind]) return overlays[kind];
      var el = global.document.createElement('canvas'), dim = size();
      el.width = dim.w; el.height = dim.h;
      el.style.position = 'absolute';
      el.style.left = (canvas.offsetLeft || 0) + 'px';
      el.style.top = (canvas.offsetTop || 0) + 'px';
      el.style.zIndex = '6';
      var parent = canvas.parentNode;
      if (parent) {
        if (parent.nodeType === 1 && global.getComputedStyle && getComputedStyle(parent).position === 'static') parent.style.position = 'relative';
        parent.appendChild(el);
      }
      overlays[kind] = el;
      return el;
    }
    function hideOverlays(except) {
      Object.keys(overlays).forEach(function (k) { overlays[k].style.display = k === except ? 'block' : 'none'; });
    }
    function get2DSurface() {
      if (!ctxTried) { ctxTried = true; try { primaryCtx = canvas.getContext('2d'); } catch (e) { primaryCtx = null; } }
      if (primaryCtx) { hideOverlays(null); return { el: canvas, ctx: primaryCtx }; }
      var el = ensureOverlay('2d'), ctx = el.getContext('2d');
      if (!ctx) return null;
      hideOverlays('2d');
      return { el: el, ctx: ctx };
    }
    function getGLSurface() {
      if (!glTried) {
        glTried = true;
        try { gl = canvas.getContext('webgl', { antialias: true, preserveDrawingBuffer: true }) || null; } catch (e) { gl = null; }
        if (gl) prog = makeProgram(gl);
        if (!prog) gl = null;
      }
      if (!gl) {
        var el = overlays.gl || ensureOverlay('gl');
        if (!el.__glTried) {
          el.__glTried = true;
          try { gl = el.getContext('webgl', { antialias: true, preserveDrawingBuffer: true }) || null; } catch (e) { gl = null; }
          if (gl) prog = makeProgram(gl);
          if (!prog) gl = null;
        } else {
          gl = el.__gl || null; prog = el.__prog || null;
        }
        if (gl) { el.__gl = gl; el.__prog = prog; hideOverlays('gl'); return { el: el, gl: gl }; }
      } else {
        hideOverlays(null);
        return { el: canvas, gl: gl };
      }
      return null;
    }

    function drawBackground(ctx, w, h, flat) {
      var bg = ctx.createRadialGradient(w * 0.5, h * 0.42, 6, w * 0.5, h * 0.5, Math.max(w, h) * 0.8);
      bg.addColorStop(0, flat ? '#111927' : '#1a2333');
      bg.addColorStop(1, '#0b0f17');
      ctx.fillStyle = bg; ctx.fillRect(0, 0, w, h);
    }

    function drawProfile() {
      var s = get2DSurface();
      if (!s) return;
      var ctx = s.ctx, dim = size(), w = dim.w, h = dim.h;
      if (s.el.width !== w) s.el.width = w;
      if (s.el.height !== h) s.el.height = h;
      drawBackground(ctx, w, h, true);
      var cx = w * 0.5;
      var maxD = Math.max(tool.dia, tool.shank, 4);
      var scale = Math.min((w * 0.34) / maxD, (h * 0.44) / (tool.flute + 26));
      if (!isFinite(scale) || scale <= 0) scale = 1;
      var rCut = clamp(tool.dia * 0.5 * scale, 1.5, w * 0.45);
      var rShank = clamp(tool.shank * 0.5 * scale, 1.5, w * 0.45);
      var colletH = Math.max(10, h * 0.13), shankH = Math.max(10, h * 0.17);
      var fluteH = clamp(tool.flute * scale, 10, h * 0.46);
      var yCollet = 12, yShank = yCollet + colletH, yFlute = yShank + shankH, yTip = yFlute + fluteH;
      var outline = cuttingOutline(tool, rCut, yFlute, yTip);

      ctx.save();
      ctx.strokeStyle = 'rgba(148,163,184,0.35)'; ctx.setLineDash([4, 4]); ctx.lineWidth = 1;
      ctx.beginPath(); ctx.moveTo(cx, 6); ctx.lineTo(cx, h - 6); ctx.stroke();
      ctx.setLineDash([]);
      var colletW = Math.max(rShank * 1.8, 12);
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
      grad.addColorStop(0, '#0c2440'); grad.addColorStop(0.3, '#7dd3fc'); grad.addColorStop(0.55, '#e0f2fe'); grad.addColorStop(1, '#0369a1');
      ctx.fillStyle = grad; ctx.fill();
      ctx.strokeStyle = 'rgba(186,230,253,0.65)'; ctx.lineWidth = 1.1;
      var down = tool.cut === 'downcut', comp = tool.cut === 'compression';
      for (var f = 0; f < 5; f++) {
        var yy = yFlute + 6 + f * (fluteH - 10) / 5;
        var dir = comp ? (f >= 3 ? -1 : 1) : (down ? -1 : 1);
        ctx.beginPath();
        ctx.moveTo(cx - rCut, yy + (dir > 0 ? 8 : 0));
        ctx.lineTo(cx + rCut, yy + (dir > 0 ? 0 : 8));
        ctx.stroke();
      }
      ctx.restore();
      ctx.strokeStyle = '#38bdf8'; ctx.lineWidth = 1.6; ctx.stroke();
      ctx.restore();

      if (w >= 150 && h >= 120) {
        ctx.fillStyle = '#e2e8f0'; ctx.font = '10px "Segoe UI", sans-serif'; ctx.textAlign = 'left';
        ctx.fillText('Ø ' + tool.dia.toFixed(1) + ' mm', 6, yFlute - 6);
        ctx.fillStyle = '#94a3b8';
        ctx.fillText('Shank ' + tool.shank.toFixed(1), 6, yShank + shankH * 0.7);
        var dx = cx + Math.max(rCut, rShank) + 12;
        ctx.strokeStyle = '#64748b'; ctx.lineWidth = 1;
        ctx.beginPath(); ctx.moveTo(dx, yFlute); ctx.lineTo(dx, yTip);
        ctx.moveTo(dx - 3, yFlute); ctx.lineTo(dx + 3, yFlute);
        ctx.moveTo(dx - 3, yTip); ctx.lineTo(dx + 3, yTip); ctx.stroke();
        ctx.fillStyle = '#94a3b8';
        ctx.fillText('Flute ' + tool.flute.toFixed(0), Math.min(dx + 4, w - 62), yFlute + fluteH * 0.5);
        var tipText = tool.type === 'v_bit' ? tool.vAngle.toFixed(0) + '°' :
          (tool.type === 'ball_nose' || tool.type === 'tapered_ball' || tool.type === 'roundover' ? 'R' + tool.tipR.toFixed(1) : '');
        if (tipText) { ctx.textAlign = 'right'; ctx.fillText(tipText, w - 6, yTip - 4); }
        ctx.textAlign = 'center';
        ctx.fillText('cut: ' + (comp ? 'compression' : (down ? 'down' : 'up')), cx, Math.min(h - 5, yTip + 14));
      }
    }

    function draw3DWebGL() {
      var surf = getGLSurface();
      if (!surf) return false;
      var glc = surf.gl, el = surf.el, dim = size();
      if (el.width !== dim.w) el.width = dim.w;
      if (el.height !== dim.h) el.height = dim.h;
      if (!mesh) mesh = buildToolMesh(tool);
      glc.viewport(0, 0, el.width, el.height);
      glc.clearColor(0.05, 0.07, 0.11, 1);
      glc.clear(glc.COLOR_BUFFER_BIT | glc.DEPTH_BUFFER_BIT);
      glc.enable(glc.DEPTH_TEST); glc.depthFunc(glc.LEQUAL);
      var a = yaw + spin, cp = Math.cos(pitch), d = 135;
      var eye = [d * cp * Math.sin(a), -d * cp * Math.cos(a), 50 + d * Math.sin(pitch)];
      var mvp = mat4Mul(mat4Perspective(0.7, el.width / Math.max(1, el.height), 1, 600), mat4LookAt(eye, [0, 0, 44], [0, 0, 1]));
      var pb = glc.createBuffer(), nb = glc.createBuffer(), cb = glc.createBuffer();
      glc.bindBuffer(glc.ARRAY_BUFFER, pb); glc.bufferData(glc.ARRAY_BUFFER, new Float32Array(mesh.p), glc.DYNAMIC_DRAW);
      glc.bindBuffer(glc.ARRAY_BUFFER, nb); glc.bufferData(glc.ARRAY_BUFFER, new Float32Array(mesh.n), glc.DYNAMIC_DRAW);
      glc.bindBuffer(glc.ARRAY_BUFFER, cb); glc.bufferData(glc.ARRAY_BUFFER, new Float32Array(mesh.c), glc.DYNAMIC_DRAW);
      glc.useProgram(prog);
      glc.uniformMatrix4fv(glc.getUniformLocation(prog, 'uMVP'), false, mvp);
      var aP = glc.getAttribLocation(prog, 'aPos'), aN = glc.getAttribLocation(prog, 'aNorm'), aC = glc.getAttribLocation(prog, 'aCol');
      [[aP, pb], [aN, nb], [aC, cb]].forEach(function (pair) {
        if (pair[0] < 0) return;
        glc.enableVertexAttribArray(pair[0]); glc.bindBuffer(glc.ARRAY_BUFFER, pair[1]); glc.vertexAttribPointer(pair[0], 3, glc.FLOAT, false, 0, 0);
      });
      glc.drawArrays(glc.TRIANGLES, 0, mesh.p.length / 3);
      glc.deleteBuffer(pb); glc.deleteBuffer(nb); glc.deleteBuffer(cb);
      return true;
    }

    function draw3DFallback() {
      var s = get2DSurface();
      if (!s) return;
      var ctx = s.ctx, dim = size(), w = dim.w, h = dim.h;
      if (s.el.width !== w) s.el.width = w;
      if (s.el.height !== h) s.el.height = h;
      drawBackground(ctx, w, h, false);
      var cx = w * 0.5, r = clamp(tool.dia * 0.5 * Math.min(w / 90, 2.2), 3, w * 0.4);
      var shankR = clamp(tool.shank * 0.5 * Math.min(w / 90, 2.2), 3, w * 0.4);
      var yCollet = h * 0.08, colletH = h * 0.15, yShank = yCollet + colletH, shankH = h * 0.2;
      var yFlute = yShank + shankH, fluteH = Math.min(h * 0.44, Math.max(24, tool.flute * (h / 120)));
      var yTip = Math.min(h - 22, yFlute + fluteH), perspY = Math.max(2.5, r * 0.26);
      var colletW = Math.max(shankR * 1.8, 12);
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
      if (['v_bit', 'ball_nose', 'tapered_ball', 'drill'].indexOf(tool.type) < 0) {
        ctx.fillStyle = '#0369a1'; ctx.beginPath(); ctx.ellipse(cx, yTip, r, perspY, 0, 0, Math.PI * 2); ctx.fill();
      }
      ctx.strokeStyle = 'rgba(11,22,41,0.6)'; ctx.lineWidth = 2;
      var phase = ((spin * 0.12) % 1 + 1) % 1;
      for (var f = 0; f < 4; f++) {
        var t = (f + phase) / 4, yy = yFlute + t * Math.max(4, fluteH - 12);
        ctx.beginPath(); ctx.moveTo(cx - r * 0.9, yy + 8); ctx.quadraticCurveTo(cx, yy + 3, cx + r * 0.9, yy); ctx.stroke();
      }
      if (w >= 140) {
        ctx.fillStyle = '#e2e8f0'; ctx.font = '11px "Segoe UI", sans-serif'; ctx.textAlign = 'center';
        ctx.fillText('Ø ' + tool.dia.toFixed(1) + ' mm', cx, Math.min(h - 8, yTip + 18));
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
    function stop() { if (raf) { if (global.cancelAnimationFrame) global.cancelAnimationFrame(raf); raf = 0; } }
    function tick() {
      if (disposed || mode !== '3d' || reduced) { raf = 0; return; }
      spin += 0.006;
      draw();
      raf = global.requestAnimationFrame ? global.requestAnimationFrame(tick) : 0;
    }
    function start() {
      if (disposed || mode !== '3d' || reduced || raf) return;
      raf = global.requestAnimationFrame ? global.requestAnimationFrame(tick) : 0;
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
    if (mq && mq.addEventListener) {
      mq.addEventListener('change', function (e) { reduced = !!e.matches; if (reduced) stop(); else start(); });
    }

    function setTool(spec) {
      if (disposed) return;
      tool = sanitize(spec);
      mesh = null;
      draw();
    }
    function setMode(next) {
      if (disposed || (next !== '2d' && next !== '3d')) return;
      if (mode === next) return;
      mode = next;
      if (mode === '2d') stop();
      draw();
      start();
    }
    function dispose() {
      if (disposed) return;
      disposed = true; stop();
      listeners.forEach(function (l) { try { l[0].removeEventListener(l[1], l[2]); } catch (e) {} });
      listeners = [];
      if (prog && gl) { try { gl.deleteProgram(prog); } catch (e) {} }
      Object.keys(overlays).forEach(function (k) {
        var el = overlays[k], og = el.__gl, op = el.__prog;
        if (og && op) { try { og.deleteProgram(op); } catch (e) {} }
        if (el.parentNode) el.parentNode.removeChild(el);
      });
      overlays = {}; gl = null; prog = null;
    }

    setTool(options && options.tool);
    start();
    return { setTool: setTool, setMode: setMode, dispose: dispose };
  }

  global.SketToolPreview = { createToolPreview: createToolPreview };
})(typeof window !== 'undefined' ? window : this);
