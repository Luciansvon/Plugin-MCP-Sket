/* Simulated CNC solid renderer: WebGL1 with automatic Canvas2D shaded-relief fallback.
 * Self-contained ES6 (Chromium CEF), no external scripts, no innerHTML. */
(function (global) {
  'use strict';

  var MATERIALS = {
    plywood_hpl: { top: [0.92, 0.90, 0.86], cut: [0.76, 0.58, 0.37], wall: [0.68, 0.50, 0.31], grain: 0.06 },
    hardwood: { top: [0.64, 0.42, 0.24], cut: [0.54, 0.34, 0.18], wall: [0.46, 0.28, 0.14], grain: 0.14 },
    softwood: { top: [0.87, 0.72, 0.48], cut: [0.78, 0.62, 0.38], wall: [0.69, 0.53, 0.31], grain: 0.12 },
    mdf: { top: [0.73, 0.61, 0.46], cut: [0.61, 0.49, 0.36], wall: [0.55, 0.43, 0.31], grain: 0.03 },
    acrylic: { top: [0.22, 0.56, 0.82], cut: [0.48, 0.78, 0.96], wall: [0.16, 0.45, 0.72], grain: 0.02 }
  };
  var PRESETS = {
    iso: [ -0.56, 0.66 ], top: [ 0, 1.52 ], bottom: [ 0, -1.52 ], front: [ 0, 0.14 ]
  };
  var VS_SOLID = [
    'attribute vec3 aPos; attribute vec3 aNorm; attribute vec3 aCol;',
    'uniform mat4 uMVP; varying vec3 vNorm; varying vec3 vCol; varying vec3 vPos;',
    'void main(){ vNorm=aNorm; vCol=aCol; vPos=aPos; gl_Position=uMVP*vec4(aPos,1.0); }'
  ].join('\n');
  var FS_SOLID = [
    'precision mediump float;',
    'varying vec3 vNorm; varying vec3 vCol; varying vec3 vPos;',
    'uniform float uGrain; uniform float uDiscardZ;',
    'void main(){',
    '  if (uDiscardZ < 1.0 && vPos.z <= uDiscardZ) discard;',
    '  vec3 N=normalize(vNorm);',
    '  vec3 L1=normalize(vec3(0.45,-0.55,0.85));',
    '  vec3 L2=normalize(vec3(-0.6,0.4,0.55));',
    '  vec3 V=normalize(vec3(0.0,-0.6,0.8));',
    '  float d1=max(dot(N,L1),0.0), d2=max(dot(N,L2),0.0)*0.35;',
    '  float spec=pow(max(dot(N,normalize(L1+V)),0.0),28.0)*0.16;',
    '  float rings=sin(vPos.y*0.18+sin(vPos.x*0.025)*3.0)*0.5+0.5;',
    '  float g=(rings-0.5)*uGrain;',
    '  vec3 base=clamp(vCol+vec3(g,g*0.85,g*0.65),0.0,1.0);',
    '  gl_FragColor=vec4(base*(0.36+d1*0.68+d2)+vec3(spec),1.0);',
    '}'
  ].join('\n');
  var VS_LINE = [
    'attribute vec3 aPos; attribute vec3 aCol; uniform mat4 uMVP; varying vec3 vCol;',
    'void main(){ vCol=aCol; gl_Position=uMVP*vec4(aPos,1.0); gl_PointSize=10.0; }'
  ].join('\n');
  var FS_LINE = 'precision mediump float; varying vec3 vCol; void main(){ gl_FragColor=vec4(vCol,1.0); }';

  function finite(v, dflt) {
    var n = Number(v);
    return isFinite(n) ? n : dflt;
  }
  function clamp(v, lo, hi) { return Math.max(lo, Math.min(hi, v)); }

  function mat4Perspective(fovRad, aspect, near, far) {
    var f = 1 / Math.tan(fovRad / 2), nf = 1 / (near - far);
    return new Float32Array([
      f / aspect, 0, 0, 0,
      0, f, 0, 0,
      0, 0, (far + near) * nf, -1,
      0, 0, 2 * far * near * nf, 0
    ]);
  }
  function mat4LookAt(eye, target, up) {
    function sub(a, b) { return [a[0] - b[0], a[1] - b[1], a[2] - b[2]]; }
    function norm(v) { var l = Math.hypot(v[0], v[1], v[2]) || 1; return [v[0] / l, v[1] / l, v[2] / l]; }
    function cross(a, b) { return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]; }
    function dot(a, b) { return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]; }
    var z = norm(sub(eye, target)), x = norm(cross(up, z)), y = cross(z, x);
    return new Float32Array([
      x[0], y[0], z[0], 0,
      x[1], y[1], z[1], 0,
      x[2], y[2], z[2], 0,
      -dot(x, eye), -dot(y, eye), -dot(z, eye), 1
    ]);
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
  function makeProgram(gl, vs, fs) {
    var v = compile(gl, gl.VERTEX_SHADER, vs), f = compile(gl, gl.FRAGMENT_SHADER, fs);
    if (!v || !f) { if (v) gl.deleteShader(v); if (f) gl.deleteShader(f); return null; }
    var p = gl.createProgram();
    if (!p) { gl.deleteShader(v); gl.deleteShader(f); return null; }
    gl.attachShader(p, v); gl.attachShader(p, f); gl.linkProgram(p);
    gl.deleteShader(v); gl.deleteShader(f);
    if (!gl.getProgramParameter(p, gl.LINK_STATUS)) { gl.deleteProgram(p); return null; }
    return p;
  }
  function streamBuffer(gl, arr) {
    var b = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, b);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(arr), gl.DYNAMIC_DRAW);
    return b;
  }
  function drawArrays(gl, prog, mvp, p, n, c, grain, discardZ, mode) {
    if (!p.length) return;
    var pb = streamBuffer(gl, p), nb = streamBuffer(gl, n), cb = streamBuffer(gl, c);
    gl.useProgram(prog);
    gl.uniformMatrix4fv(gl.getUniformLocation(prog, 'uMVP'), false, mvp);
    gl.uniform1f(gl.getUniformLocation(prog, 'uGrain'), grain);
    gl.uniform1f(gl.getUniformLocation(prog, 'uDiscardZ'), discardZ);
    var aP = gl.getAttribLocation(prog, 'aPos'), aN = gl.getAttribLocation(prog, 'aNorm'), aC = gl.getAttribLocation(prog, 'aCol');
    if (aP >= 0) { gl.enableVertexAttribArray(aP); gl.bindBuffer(gl.ARRAY_BUFFER, pb); gl.vertexAttribPointer(aP, 3, gl.FLOAT, false, 0, 0); }
    if (aN >= 0) { gl.enableVertexAttribArray(aN); gl.bindBuffer(gl.ARRAY_BUFFER, nb); gl.vertexAttribPointer(aN, 3, gl.FLOAT, false, 0, 0); }
    if (aC >= 0) { gl.enableVertexAttribArray(aC); gl.bindBuffer(gl.ARRAY_BUFFER, cb); gl.vertexAttribPointer(aC, 3, gl.FLOAT, false, 0, 0); }
    gl.drawArrays(mode || gl.TRIANGLES, 0, p.length / 3);
    gl.deleteBuffer(pb); gl.deleteBuffer(nb); gl.deleteBuffer(cb);
  }
  function drawIndexed(gl, prog, mvp, mesh, grain, discardZ) {
    if (!mesh || !mesh.idx.length) return;
    var pb = streamBuffer(gl, mesh.p), nb = streamBuffer(gl, mesh.n), cb = streamBuffer(gl, mesh.c);
    var ib = gl.createBuffer();
    gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, ib);
    gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint16Array(mesh.idx), gl.DYNAMIC_DRAW);
    gl.useProgram(prog);
    gl.uniformMatrix4fv(gl.getUniformLocation(prog, 'uMVP'), false, mvp);
    gl.uniform1f(gl.getUniformLocation(prog, 'uGrain'), grain);
    gl.uniform1f(gl.getUniformLocation(prog, 'uDiscardZ'), discardZ);
    var aP = gl.getAttribLocation(prog, 'aPos'), aN = gl.getAttribLocation(prog, 'aNorm'), aC = gl.getAttribLocation(prog, 'aCol');
    if (aP >= 0) { gl.enableVertexAttribArray(aP); gl.bindBuffer(gl.ARRAY_BUFFER, pb); gl.vertexAttribPointer(aP, 3, gl.FLOAT, false, 0, 0); }
    if (aN >= 0) { gl.enableVertexAttribArray(aN); gl.bindBuffer(gl.ARRAY_BUFFER, nb); gl.vertexAttribPointer(aN, 3, gl.FLOAT, false, 0, 0); }
    if (aC >= 0) { gl.enableVertexAttribArray(aC); gl.bindBuffer(gl.ARRAY_BUFFER, cb); gl.vertexAttribPointer(aC, 3, gl.FLOAT, false, 0, 0); }
    gl.drawElements(gl.TRIANGLES, mesh.idx.length, gl.UNSIGNED_SHORT, 0);
    gl.deleteBuffer(pb); gl.deleteBuffer(nb); gl.deleteBuffer(cb); gl.deleteBuffer(ib);
  }
  function drawLines(gl, prog, mvp, p, c, mode) {
    if (!p.length) return;
    var pb = streamBuffer(gl, p), cb = streamBuffer(gl, c);
    gl.useProgram(prog);
    gl.uniformMatrix4fv(gl.getUniformLocation(prog, 'uMVP'), false, mvp);
    var aP = gl.getAttribLocation(prog, 'aPos'), aC = gl.getAttribLocation(prog, 'aCol');
    if (aP >= 0) { gl.enableVertexAttribArray(aP); gl.bindBuffer(gl.ARRAY_BUFFER, pb); gl.vertexAttribPointer(aP, 3, gl.FLOAT, false, 0, 0); }
    if (aC >= 0) { gl.enableVertexAttribArray(aC); gl.bindBuffer(gl.ARRAY_BUFFER, cb); gl.vertexAttribPointer(aC, 3, gl.FLOAT, false, 0, 0); }
    gl.drawArrays(mode, 0, p.length / 3);
    gl.deleteBuffer(pb); gl.deleteBuffer(cb);
  }
  function pushTri(p, n, c, a, b, d, na, nb2, nd, col) {
    [a, b, d].forEach(function (pt, i) {
      var nn = [na, nb2, nd][i];
      p.push(pt[0], pt[1], pt[2]); n.push(nn[0], nn[1], nn[2]); c.push(col[0], col[1], col[2]);
    });
  }
  function pushQuad(p, n, c, a, b, d, e, norm, col) {
    pushTri(p, n, c, a, b, d, norm, norm, norm, col);
    pushTri(p, n, c, a, d, e, norm, norm, norm, col);
  }
  function buildRevolve(rings, x, y, z0, segs, col, p, n, c) {
    var k, i;
    segs = clamp(segs | 0, 6, 32);
    for (k = 0; k < rings.length - 1; k++) {
      var r0 = rings[k], r1 = rings[k + 1];
      var dr = r1.r - r0.r, dz = r1.dz - r0.dz;
      for (i = 0; i < segs; i++) {
        var a0 = i / segs * Math.PI * 2, a1 = (i + 1) / segs * Math.PI * 2;
        var c0 = Math.cos(a0), s0 = Math.sin(a0), c1 = Math.cos(a1), s1 = Math.sin(a1);
        var slope = clamp(dr / (Math.abs(dz) + 0.001), -3, 3);
        var n0 = [c0 / (1 + Math.abs(slope)), s0 / (1 + Math.abs(slope)), clamp(-slope, -0.85, 0.85)];
        var n1 = [c1 / (1 + Math.abs(slope)), s1 / (1 + Math.abs(slope)), clamp(-slope, -0.85, 0.85)];
        var p00 = [x + c0 * r0.r, y + s0 * r0.r, z0 + r0.dz], p10 = [x + c1 * r0.r, y + s1 * r0.r, z0 + r0.dz];
        var p11 = [x + c1 * r1.r, y + s1 * r1.r, z0 + r1.dz], p01 = [x + c0 * r1.r, y + s0 * r1.r, z0 + r1.dz];
        pushTri(p, n, c, p00, p10, p11, n0, n1, n1, col);
        pushTri(p, n, c, p00, p11, p01, n0, n1, n0, col);
      }
    }
    var last = rings[rings.length - 1];
    for (i = 0; i < segs; i++) {
      var b0 = i / segs * Math.PI * 2, b1 = (i + 1) / segs * Math.PI * 2;
      pushTri(p, n, c,
        [x, y, z0 + last.dz],
        [x + Math.cos(b0) * last.r, y + Math.sin(b0) * last.r, z0 + last.dz],
        [x + Math.cos(b1) * last.r, y + Math.sin(b1) * last.r, z0 + last.dz],
        [0, 0, 1], [0, 0, 1], [0, 0, 1], col);
    }
  }

  function toolRings(tool, rCut, fluteLen) {
    var t = tool && typeof tool === 'object' ? tool : {};
    var type = String(t.tool_type || 'end_mill');
    rCut = clamp(finite(rCut, 3), 0.05, 200);
    fluteLen = clamp(finite(fluteLen, 20), 0.5, 200);
    var tip = clamp(finite(t.tip_radius_mm, rCut * 0.28), 0, rCut);
    var vAngle = finite(t.v_angle_deg, 90);
    if (!isFinite(vAngle) || vAngle <= 0 || vAngle >= 180) vAngle = 90;
    var rings = [], i, a, th;
    if (type === 'v_bit') {
      var h = clamp(rCut / Math.tan(vAngle * Math.PI / 360), 0.05, fluteLen);
      rings = [{ dz: 0, r: 0.12 }, { dz: h, r: rCut }, { dz: fluteLen, r: rCut }];
    } else if (type === 'ball_nose') {
      var br = Math.min(rCut, fluteLen * 0.5);
      for (i = 0; i <= 5; i++) {
        a = Math.PI / 2 * (i / 5); // 0 at tip -> pi/2 at full radius: dz increases
        rings.push({ dz: br - Math.cos(a) * br, r: Math.max(0.1, Math.sin(a) * br) });
      }
      rings.push({ dz: fluteLen, r: rCut });
    } else if (type === 'tapered_ball') {
      var tr = clamp(tip, 0.05, Math.min(rCut * 0.95, fluteLen * 0.6));
      for (i = 0; i <= 4; i++) {
        a = Math.PI / 2 * (i / 4);
        rings.push({ dz: tr - Math.cos(a) * tr, r: Math.max(0.1, Math.sin(a) * tr) });
      }
      rings.push({ dz: tr + (fluteLen - tr), r: rCut }, { dz: fluteLen, r: rCut });
    } else if (type === 'drill') {
      var ch = Math.min(fluteLen * 0.6, rCut * 1.1);
      rings = [{ dz: 0, r: 0.1 }, { dz: ch, r: rCut }, { dz: fluteLen, r: rCut }];
    } else if (type === 'roundover') {
      var rr = Math.max(0.3, rCut * 0.45), rh = Math.min(fluteLen, rr);
      for (i = 0; i <= 5; i++) {
        th = Math.PI / 2 * (i / 5);
        rings.push({ dz: rh - Math.cos(th) * rh, r: rr + (rCut - rr) * Math.sin(th) });
      }
      rings.push({ dz: fluteLen, r: rCut });
    } else if (type === 'keyhole') {
      var neck = Math.max(0.3, rCut * 0.45), headH = Math.min(fluteLen * 0.4, rCut * 0.9);
      rings = [{ dz: 0, r: rCut * 0.9 }, { dz: headH, r: rCut },
        { dz: Math.min(fluteLen, headH + 0.2), r: neck }, { dz: fluteLen, r: neck }];
    } else if (type === 'forstner' || type === 'surfacing' || type === 'compression' || type === 'down_cut' || type === 'downcut') {
      rings = [{ dz: 0, r: rCut * 0.96 }, { dz: Math.min(0.25, fluteLen), r: rCut }, { dz: fluteLen, r: rCut }];
    } else {
      rings = [{ dz: 0, r: rCut * 0.98 }, { dz: Math.min(0.2, fluteLen), r: rCut }, { dz: fluteLen, r: rCut }];
    }
    rings = rings.filter(function (r) { return isFinite(r.dz) && isFinite(r.r) && r.r >= 0; });
    rings.forEach(function (r) { r.dz = clamp(r.dz, 0, fluteLen); });
    rings.sort(function (a, b) { return a.dz - b.dz; }); // dz never decreases for any profile
    return rings;
  }

  function gridDims(kernel) {
    var top = kernel && kernel.topDepths;
    var gw = clamp(finite(kernel && kernel.gridW, 0) | 0, 0, 512);
    var gh = clamp(finite(kernel && kernel.gridH, 0) | 0, 0, 1024);
    var n = top && top.length || 0;
    if ((!gw || !gh) && n) {
      var bw = clamp(finite(kernel && kernel.widthMm, 450), 1, 100000);
      var bl = clamp(finite(kernel && kernel.lengthMm, 320), 1, 100000);
      gw = clamp(Math.round(Math.sqrt(n * bw / bl)), 2, 512);
      gh = clamp(Math.floor(n / gw), 2, 1024);
    }
    if (!gw || !gh) { gw = 2; gh = 2; }
    return { gw: gw, gh: gh };
  }

  // Depths are quantized Uint16 0.01 mm units when the kernel says so; never guess from maxD.
  function depthUnit(k, top, bottom) {
    var ds = finite(k && k.depthScale, 0);
    if (ds > 0 && isFinite(ds)) return 1 / ds;
    return (top instanceof Uint16Array) || (bottom instanceof Uint16Array) ? 0.01 : 1;
  }

  function collectSegments(kernel) {
    var out = [], i, j;
    if (!kernel) return out;
    // Focus mode: kernel cells start at (0,0), toolpath data stays in sheet coordinates.
    var ox = finite(kernel.originX, 0), oy = finite(kernel.originY, 0);
    function pt(v) {
      if (Array.isArray(v)) return [finite(v[0], 0), finite(v[1], 0), finite(v[2], 0)];
      var o = v && typeof v === 'object' ? v : {};
      return [finite(o.x, finite(o[0], 0)), finite(o.y, finite(o[1], 0)), finite(o.z, finite(o[2], 0))];
    }
    function kindOf(s, hint) {
      return String(s && (s.moveKind || s.move_kind || s.kind || s.type) || hint || 'cut').toLowerCase();
    }
    function add(from, to, kind) {
      if (out.length >= 6000) return;
      var a = pt(from), b = pt(to);
      if (!isFinite(a[0]) || !isFinite(a[1]) || !isFinite(b[0]) || !isFinite(b[1])) return;
      out.push({
        from: [a[0] - ox, a[1] - oy, a[2]],
        to: [b[0] - ox, b[1] - oy, b[2]],
        kind: kind
      });
    }
    function addList(list, hint) {
      if (!Array.isArray(list)) return;
      var flat = false;
      for (i = 0; i < list.length; i++) {
        var x = list[i];
        if (x && typeof x === 'object' && !Array.isArray(x) && (x.from !== undefined || x.to !== undefined)) { flat = true; break; }
      }
      if (flat) {
        for (i = 0; i < list.length && out.length < 6000; i++) {
          var s = list[i];
          if (s && typeof s === 'object') add(s.from, s.to, kindOf(s, hint));
        }
      } else {
        for (j = 0; j < list.length - 1 && out.length < 6000; j++) {
          add(list[j], list[j + 1], kindOf(list[j], hint));
        }
      }
    }
    if (Array.isArray(kernel.segments) && kernel.segments.length) addList(kernel.segments, 'cut');
    else if (Array.isArray(kernel.toolpaths)) {
      kernel.toolpaths.forEach(function (p) {
        addList(p && (p.segments || p.points), String(p && (p.kind || p.operation) || 'cut'));
      });
    } else if (Array.isArray(kernel.paths)) {
      kernel.paths.forEach(function (p) { addList(p && (p.segments || p.points || p), ''); });
    }
    return out;
  }

  function createRenderer(input) {
    // Accept either a bare canvas or { canvas } without throwing on init failure.
    var canvas = input && input.canvas ? input.canvas : input;
    var state = {
      kernel: null, collisions: [], segments: [], frame: {}, mode: 'webgl',
      yaw: PRESETS.iso[0], pitch: PRESETS.iso[1], zoom: 1, panX: 0, panY: 0,
      dragging: false, panning: false, lastX: 0, lastY: 0, disposed: false
    };
    var gl = null, solidProg = null, lineProg = null, glUsed = false;
    var ctx2 = null, overlay = null, signature = '', initError = '';
    var listeners = [];

    function listen(target, name, fn, opts) {
      target.addEventListener(name, fn, opts);
      listeners.push([target, name, fn, opts]);
    }
    function sizeCanvas(target) {
      if (!target) return;
      var w = Math.max(1, Math.round(finite(canvas.clientWidth, 0)) || Math.round(finite(canvas.width, 640)) || 640);
      var h = Math.max(1, Math.round(finite(canvas.clientHeight, 0)) || Math.round(finite(canvas.height, 360)) || 360);
      if (target.width !== w || target.height !== h) { target.width = w; target.height = h; }
    }
    function ensureOverlay() {
      if (overlay || !canvas) return overlay;
      overlay = document.createElement('canvas');
      overlay.style.position = 'absolute';
      overlay.style.left = (canvas.offsetLeft || 0) + 'px';
      overlay.style.top = (canvas.offsetTop || 0) + 'px';
      overlay.style.zIndex = '5';
      overlay.style.pointerEvents = 'none'; // never block pointer drags on the canvas
      var parent = canvas.parentNode;
      if (parent) {
        if (parent.nodeType === 1 && global.getComputedStyle && getComputedStyle(parent).position === 'static') parent.style.position = 'relative';
        parent.appendChild(overlay);
      }
      return overlay;
    }
    function useFallback() {
      if (state.mode === 'canvas2d') return;
      state.mode = 'canvas2d';
      // A canvas that already owns a WebGL context cannot return a 2D context; draw on an overlay.
      if (glUsed) ensureOverlay();
    }
    function targetCanvas() {
      return state.mode === 'canvas2d' && glUsed && overlay ? overlay : canvas;
    }

    try {
      var opts = { antialias: true, preserveDrawingBuffer: true };
      if (!canvas || typeof canvas.getContext !== 'function') throw new Error('No canvas supplied to renderer');
      gl = canvas.getContext('webgl', opts) || canvas.getContext('experimental-webgl', opts) || null;
      if (gl) {
        glUsed = true;
        solidProg = makeProgram(gl, VS_SOLID, FS_SOLID);
        lineProg = makeProgram(gl, VS_LINE, FS_LINE);
        if (!solidProg || !lineProg) {
          initError = 'WebGL shader compilation failed';
          gl = null; useFallback();
        } else {
          listen(canvas, 'webglcontextlost', function (e) { if (e && e.preventDefault) e.preventDefault(); gl = null; initError = 'WebGL context lost'; useFallback(); });
        }
      } else {
        initError = 'WebGL context unavailable; using Canvas2D fallback';
        useFallback();
      }
    } catch (err) {
      gl = null;
      initError = 'Renderer init failed: ' + (err && err.message ? err.message : String(err));
      useFallback();
    }

    function camera() {
      var k = state.kernel || {};
      var bw = clamp(finite(k.widthMm, 450), 0.1, 100000), bl = clamp(finite(k.lengthMm, 320), 0.1, 100000);
      var th = clamp(finite(k.thicknessMm, 18), 0.1, 10000);
      var target = [bw / 2 + state.panX, bl / 2 + state.panY, -th * 0.4];
      var dist = clamp((Math.max(bw, bl) * 1.3 + 140) / state.zoom, 10, 100000);
      var eye = [
        target[0] + dist * Math.cos(state.pitch) * Math.sin(state.yaw),
        target[1] - dist * Math.cos(state.pitch) * Math.cos(state.yaw),
        target[2] + dist * Math.sin(state.pitch)
      ];
      var w = Math.max(1, canvas.width), h = Math.max(1, canvas.height);
      return mat4Mul(mat4Perspective(0.68, w / h, 1, dist * 5 + 5000), mat4LookAt(eye, target, [0, 0, 1]));
    }

    function meshSignature(k) {
      var top = k && k.topDepths, bottom = k && k.bottomDepths, s = String(top && top.length || 0) + ':' + String(k && k.version || 0);
      if (top) for (var i = 0; i < top.length; i += Math.max(1, Math.floor(top.length / 64))) s += ',' + top[i];
      if (bottom) for (var j = 0; j < bottom.length; j += Math.max(1, Math.floor(bottom.length / 32))) s += '|' + bottom[j];
      return s;
    }

    function buildStock(k, mat) {
      var d = gridDims(k), gw = d.gw, gh = d.gh;
      var rw = clamp(gw, 2, 180), rh = clamp(gh, 2, 180); // 2×180² + walls < 65536 Uint16 indices
      var bw = clamp(finite(k && k.widthMm, 450), 0.1, 100000);
      var bl = clamp(finite(k && k.lengthMm, 320), 0.1, 100000);
      var th = clamp(finite(k && k.thicknessMm, 18), 0.1, 10000);
      var top = k && k.topDepths, bottom = k && k.bottomDepths;
      var unit = depthUnit(k, top, bottom); // Uint16 / depthScale, never a maxD guess
      function dep(arr, gx, gy) {
        if (!arr || !arr.length) return 0;
        var x = clamp(Math.round(gx), 0, gw - 1), y = clamp(Math.round(gy), 0, gh - 1);
        return Math.max(0, finite(arr[y * gw + x], 0) * unit);
      }
      var dx = bw / (rw - 1), dy = bl / (rh - 1);
      var zTop = [], zBot = [], through = [];
      for (var gy = 0; gy < rh; gy++) for (var gx = 0; gx < rw; gx++) {
        var sx = gx * (gw - 1) / (rw - 1), sy = gy * (gh - 1) / (rh - 1);
        var td = clamp(dep(top, sx, sy), 0, th), bd = bottom ? clamp(dep(bottom, sx, sy), 0, th) : 0;
        var idx = gy * rw + gx;
        zTop[idx] = -td; zBot[idx] = bottom ? -th + bd : -th;
        through[idx] = td + bd >= th - 0.05;
      }
      var p = [], n = [], c = [], idx = [], nv = 0;
      function at(arr, x, y) { return arr[clamp(y, 0, rh - 1) * rw + clamp(x, 0, rw - 1)]; }
      function vertex(pt, nn, col) {
        p.push(pt[0], pt[1], pt[2]); n.push(nn[0], nn[1], nn[2]); c.push(col[0], col[1], col[2]);
        return nv++;
      }
      function normalAt(gx, gy) {
        var zl = at(zTop, gx - 1, gy), zr = at(zTop, gx + 1, gy);
        var zd = at(zTop, gx, gy - 1), zu = at(zTop, gx, gy + 1);
        var nx = (zl - zr) / (2 * dx), ny = (zd - zu) / (2 * dy), l = Math.hypot(nx, ny, 1) || 1;
        return [nx / l, ny / l, 1 / l];
      }
      var topBase = nv, topNorm = [], topCol = [];
      for (gy = 0; gy < rh; gy++) for (gx = 0; gx < rw; gx++) {
        var id = gy * rw + gx, zt = zTop[id];
        var nrm = normalAt(gx, gy), steep = Math.abs(nrm[2]) < 0.78;
        topNorm[id] = nrm;
        topCol[id] = zt < -0.05 ? (steep ? mat.wall : mat.cut) : mat.top;
        vertex([gx * dx, gy * dy, zt], nrm, topCol[id]);
      }
      var botBase = nv;
      for (gy = 0; gy < rh; gy++) for (gx = 0; gx < rw; gx++) {
        vertex([gx * dx, gy * dy, zBot[gy * rw + gx]], [0, 0, -1], mat.cut);
      }
      for (gy = 0; gy < rh - 1; gy++) for (gx = 0; gx < rw - 1; gx++) {
        var k0 = gy * rw + gx, k1 = k0 + 1, k2 = k0 + rw, k3 = k2 + 1;
        if (!through[k0]) {
          idx.push(topBase + k0, topBase + k1, topBase + k3, topBase + k0, topBase + k3, topBase + k2);
          idx.push(botBase + k0, botBase + k2, botBase + k3, botBase + k0, botBase + k3, botBase + k1);
        }
      }
      function wall(a, b, d, e, nn) {
        var s = nv;
        [a, b, d, e].forEach(function (pt) { vertex(pt, nn, mat.wall); });
        idx.push(s, s + 1, s + 2, s, s + 2, s + 3); // (a,b,d) and (a,d,e), both non-degenerate
      }
      wall([0, 0, 0], [bw, 0, 0], [bw, 0, -th], [0, 0, -th], [0, -1, 0]);
      wall([bw, 0, 0], [bw, bl, 0], [bw, bl, -th], [bw, 0, -th], [1, 0, 0]);
      wall([bw, bl, 0], [0, bl, 0], [0, bl, -th], [bw, bl, -th], [0, 1, 0]);
      wall([0, bl, 0], [0, 0, 0], [0, 0, -th], [0, bl, -th], [-1, 0, 0]);
      return { p: p, n: n, c: c, idx: idx };
    }

    function drawWebGL(frame) {
      var k = state.kernel, mat = MATERIALS[String(k && k.material || 'plywood_hpl')] || MATERIALS.plywood_hpl;
      var th = clamp(finite(k && k.thicknessMm, 18), 0.1, 10000);
      var bw = clamp(finite(k && k.widthMm, 450), 0.1, 100000), bl = clamp(finite(k && k.lengthMm, 320), 0.1, 100000);
      var ox = finite(k && k.originX, 0), oy = finite(k && k.originY, 0);
      var layers = frame.layers || {};
      var mvp = camera();
      gl.viewport(0, 0, canvas.width, canvas.height);
      gl.clearColor(0.055, 0.075, 0.11, 1);
      gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
      gl.enable(gl.DEPTH_TEST);
      gl.depthFunc(gl.LEQUAL);

      var sig = meshSignature(k);
      if (sig !== signature) {
        state.mesh = buildStock(k, mat);
        signature = sig;
      }
      if (layers.spoilboard !== false) {
        var spP = [], spN = [], spC = [], m = 60, top = -th - 0.2, bot = -th - 8;
        pushQuad(spP, spN, spC, [-m, -m, top], [bw + m, -m, top], [bw + m, bl + m, top], [-m, bl + m, top], [0, 0, 1], [0.23, 0.25, 0.29]);
        pushQuad(spP, spN, spC, [-m, -m, top], [bw + m, -m, top], [bw + m, -m, bot], [-m, -m, bot], [0, -1, 0], [0.16, 0.18, 0.22]);
        pushQuad(spP, spN, spC, [bw + m, -m, top], [bw + m, bl + m, top], [bw + m, bl + m, bot], [bw + m, -m, bot], [1, 0, 0], [0.14, 0.16, 0.20]);
        pushQuad(spP, spN, spC, [bw + m, bl + m, top], [-m, bl + m, top], [-m, bl + m, bot], [bw + m, bl + m, bot], [0, 1, 0], [0.16, 0.18, 0.22]);
        pushQuad(spP, spN, spC, [-m, bl + m, top], [-m, -m, top], [-m, -m, bot], [-m, bl + m, bot], [-1, 0, 0], [0.14, 0.16, 0.20]);
        drawArrays(gl, solidProg, mvp, spP, spN, spC, 0.02, 1, gl.TRIANGLES);
        var gp = [], gc = [], g;
        for (g = -100; g <= bw + 100; g += 100) gp.push(g, -100, top + 0.05, g, bl + 100, top + 0.05), gc.push(0.33, 0.38, 0.46, 0.33, 0.38, 0.46);
        for (g = -100; g <= bl + 100; g += 100) gp.push(-100, g, top + 0.05, bw + 100, g, top + 0.05), gc.push(0.33, 0.38, 0.46, 0.33, 0.38, 0.46);
        drawLines(gl, lineProg, mvp, gp, gc, gl.LINES);
      }
      if (layers.stock !== false && state.mesh) {
        drawIndexed(gl, solidProg, mvp, state.mesh, mat.grain, 1); // keep bottom + side walls (uDiscardZ disabled)
      }
      var segs = state.segments;
      if ((layers.toolpath !== false || layers.rapids !== false) && segs.length) {
        var lp = [], lc = [], cp = [], cc = [], active = finite(frame.currentSegIndex, -1) | 0;
        for (var i = 0; i < segs.length; i++) {
          var s = segs[i], rapid = s.kind === 'rapid';
          if (rapid && layers.rapids === false) continue;
          if (!rapid && layers.toolpath === false) continue;
          var col = rapid ? [0.58, 0.64, 0.72] : (i === active ? [0.98, 0.80, 0.24] : [0.22, 0.74, 0.97]);
          lp.push(s.from[0], s.from[1], s.from[2] + 0.7, s.to[0], s.to[1], s.to[2] + 0.7);
          lc.push(col[0], col[1], col[2], col[0], col[1], col[2]);
          if (s.kind === 'collision') { cp.push(s.to[0], s.to[1], s.to[2] + 2); cc.push(0.96, 0.24, 0.24); }
        }
        drawLines(gl, lineProg, mvp, lp, lc, gl.LINES);
        var cols = state.collisions.concat(frame.collisions || []);
        for (var j = 0; j < cols.length; j++) {
          var o = cols[j], at = o && (o.pos || o.position || o.position_mm || o);
          var cx = finite(at && (at.x !== undefined ? at.x : at[0]), NaN), cy = finite(at && (at.y !== undefined ? at.y : at[1]), NaN), cz = finite(at && (at.z !== undefined ? at.z : at[2]), NaN);
          if (isFinite(cx) && isFinite(cy) && isFinite(cz)) { cp.push(cx - ox, cy - oy, cz + 2); cc.push(0.96, 0.20, 0.20); }
        }
        if (layers.collisions !== false && cp.length) drawLines(gl, lineProg, mvp, cp, cc, gl.POINTS);
      }
      if (layers.cutter !== false) {
        var pos = frame.pos || [bw / 2, bl / 2, 0];
        var x = clamp(finite(pos[0], bw / 2) - ox, -1e5, 1e5), y = clamp(finite(pos[1], bl / 2) - oy, -1e5, 1e5), z = clamp(finite(pos[2], 0), -1e5, 1e5);
        var tool = frame.activeTool || {}, rCut = clamp(finite(tool.diameter_mm, 6) / 2, 0.3, 40);
        var flute = clamp(finite(tool.flute_length_mm, 20), 1, 200), shankR = clamp(finite(tool.shank_diameter_mm, rCut * 1.4) / 2, 0.3, 40);
        var tp = [], tn = [], tc = [];
        buildRevolve(toolRings(tool, rCut, flute), x, y, z, 18, [0.76, 0.84, 0.92], tp, tn, tc);
        buildRevolve([{ dz: flute, r: shankR }, { dz: flute + 22, r: shankR }], x, y, z, 16, [0.55, 0.60, 0.68], tp, tn, tc);
        buildRevolve([{ dz: flute + 22, r: Math.max(shankR + 2, 10) }, { dz: flute + 42, r: Math.max(shankR + 1, 9) }], x, y, z, 12, [0.22, 0.26, 0.34], tp, tn, tc);
        buildRevolve([{ dz: flute + 42, r: 22 }, { dz: flute + 78, r: 22 }], x, y, z, 18, [0.36, 0.42, 0.50], tp, tn, tc);
        drawArrays(gl, solidProg, mvp, tp, tn, tc, 0, 1, gl.TRIANGLES);
      }
    }

    function drawCanvas(frame) {
      var target = targetCanvas();
      if (!target) return;
      sizeCanvas(target);
      var ctx = target.getContext && target.getContext('2d');
      if (!ctx) return;
      var w = target.width, h = target.height;
      ctx.fillStyle = '#0b0f17'; ctx.fillRect(0, 0, w, h);
      var k = state.kernel || {}, th = clamp(finite(k.thicknessMm, 18), 0.1, 10000);
      var bw = clamp(finite(k.widthMm, 450), 0.1, 1e5), bl = clamp(finite(k.lengthMm, 320), 0.1, 1e5);
      var ox = finite(k.originX, 0), oy = finite(k.originY, 0);
      var d = gridDims(k), gw = d.gw, gh = d.gh, top = k.topDepths, bot = k.bottomDepths;
      var unit = depthUnit(k, top, bot); // Uint16 / depthScale, never a maxD guess
      function dep(arr, fx, fy) {
        if (!arr || !arr.length) return 0;
        return Math.max(0, finite(arr[clamp(Math.round(fy), 0, gh - 1) * gw + clamp(Math.round(fx), 0, gw - 1)], 0) * unit);
      }
      var rw = Math.min(280, w), rh = Math.min(200, h);
      var off = global.document.createElement('canvas');
      off.width = rw; off.height = rh;
      var octx = off.getContext('2d');
      if (!octx) return;
      var img = octx.createImageData(rw, rh), px = img.data;
      var mat = MATERIALS[String(k.material || 'plywood_hpl')] || MATERIALS.plywood_hpl;
      for (var gy = 0; gy < rh; gy++) for (var gx = 0; gx < rw; gx++) {
        var fx = gx * (gw - 1) / Math.max(1, rw - 1), fy = gy * (gh - 1) / Math.max(1, rh - 1);
        var td = clamp(dep(top, fx, fy), 0, th), bd = bot ? clamp(dep(bot, fx, fy), 0, th) : 0;
        var hole = td + bd >= th - 0.05;
        var idx = (gy * rw + gx) * 4, base, shade;
        if (hole) {
          var grid = (gx % 40 < 2 || gy % 40 < 2) ? 0.05 : 0;
          base = [0.23 + grid, 0.25 + grid, 0.29 + grid]; shade = 1;
        } else {
          var zl = dep(top, fx - 1, fy), zr = dep(top, fx + 1, fy), zd = dep(top, fx, fy - 1), zu = dep(top, fx, fy + 1);
          var nx = (zl - zr) / 2, ny = (zd - zu) / 2, nl = Math.hypot(nx, ny, 1) || 1;
          var light = clamp((0.36 + 0.68 * Math.max(0, (-nx * 0.45 - ny * 0.55 + 0.85) / nl)), 0.25, 1.35);
          base = td > 0.05 ? mat.cut : mat.top; shade = light;
        }
        px[idx] = clamp(base[0] * shade * 255, 0, 255);
        px[idx + 1] = clamp(base[1] * shade * 255, 0, 255);
        px[idx + 2] = clamp(base[2] * shade * 255, 0, 255);
        px[idx + 3] = 255;
      }
      octx.putImageData(img, 0, 0);
      ctx.drawImage(off, 0, 0, w, h);
      var layers = frame.layers || {};
      function project(pt) { return [(finite(pt[0], 0) - ox) / bw * w, (finite(pt[1], 0) - oy) / bl * h]; }
      if ((layers.toolpath !== false || layers.rapids !== false) && state.segments.length) {
        for (var s = 0; s < state.segments.length; s++) {
          var seg = state.segments[s], rapid = seg.kind === 'rapid';
          if (rapid && layers.rapids === false) continue;
          if (!rapid && layers.toolpath === false) continue;
          var a = project(seg.from), b = project(seg.to);
          ctx.strokeStyle = rapid ? 'rgba(170,185,205,0.55)' : (s === (frame.currentSegIndex | 0) ? '#facc15' : '#38bdf8');
          ctx.lineWidth = rapid ? 1 : 1.5;
          ctx.beginPath(); ctx.moveTo(a[0], a[1]); ctx.lineTo(b[0], b[1]); ctx.stroke();
        }
      }
      var cols = (layers.collisions !== false) ? state.collisions.concat(frame.collisions || []) : [];
      for (var c = 0; c < cols.length; c++) {
        var obj = cols[c], p = obj && (obj.pos || obj.position || obj.position_mm || obj);
        var cx = finite(p && (p.x !== undefined ? p.x : p[0]), NaN), cy = finite(p && (p.y !== undefined ? p.y : p[1]), NaN);
        if (!isFinite(cx) || !isFinite(cy)) continue;
        ctx.fillStyle = '#f87171'; ctx.beginPath(); ctx.arc((cx - ox) / bw * w, (cy - oy) / bl * h, 5, 0, Math.PI * 2); ctx.fill();
      }
      if (layers.cutter !== false) {
        var pos = frame.pos || [bw / 2, bl / 2, 0], cx2 = project(pos);
        var tool = frame.activeTool || {}, dia = clamp(finite(tool.diameter_mm, 6), 0.2, 500);
        var r = clamp(dia / bw * w * 0.5, 3, w);
        ctx.strokeStyle = '#e0f2fe'; ctx.lineWidth = 1.5;
        ctx.beginPath(); ctx.arc(cx2[0], cx2[1], r, 0, Math.PI * 2); ctx.stroke();
        ctx.fillStyle = 'rgba(56,189,248,0.35)'; ctx.fill();
        ctx.fillStyle = '#94a3b8'; ctx.fillRect(cx2[0] - r * 0.7, cx2[1] - 26, r * 1.4, 18);
      }
    }

    function renderFrame(frame) {
      if (state.disposed) return;
      state.frame = frame || {};
      try {
        if (state.mode === 'webgl' && gl) { sizeCanvas(canvas); drawWebGL(state.frame); }
        else drawCanvas(state.frame);
      } catch (err) {
        useFallback();
        try { drawCanvas(state.frame); } catch (err2) { /* never throw from a frame callback */ }
      }
    }

    function setData(kernel, collisions) {
      state.kernel = kernel || null;
      state.collisions = Array.isArray(collisions) ? collisions : [];
      state.segments = collectSegments(kernel);
      signature = '';
      state.mesh = null;
      renderFrame(state.frame);
    }
    function setCameraPreset(input) {
      // Accept a preset name or { preset, yaw, pitch, zoom }.
      var name = typeof input === 'string' ? input : (input && typeof input === 'object' ? input.preset : '');
      var p = PRESETS[name];
      if (p) { state.yaw = p[0]; state.pitch = p[1]; }
      if (input && typeof input === 'object') {
        state.yaw = finite(input.yaw, state.yaw);
        state.pitch = finite(input.pitch, state.pitch);
        state.zoom = finite(input.zoom, state.zoom);
      }
      renderFrame(state.frame); // presets must actually redraw the viewport
    }
    function resetView() {
      state.yaw = PRESETS.iso[0]; state.pitch = PRESETS.iso[1];
      state.zoom = 1; state.panX = 0; state.panY = 0;
      renderFrame(state.frame);
    }
    function dispose() {
      if (state.disposed) return;
      state.disposed = true;
      listeners.forEach(function (l) { try { l[0].removeEventListener(l[1], l[2], l[3]); } catch (e) {} });
      listeners = [];
      if (gl && solidProg) { try { gl.deleteProgram(solidProg); gl.deleteProgram(lineProg); } catch (e) {} }
      if (overlay && overlay.parentNode) overlay.parentNode.removeChild(overlay);
      gl = null; solidProg = null; lineProg = null; overlay = null;
    }

    if (canvas) {
      listen(canvas, 'pointerdown', function (e) {
        if (state.disposed) return;
        state.dragging = !(e.shiftKey || e.button === 2);
        state.panning = !state.dragging;
        state.lastX = finite(e.clientX, 0); state.lastY = finite(e.clientY, 0);
        try { canvas.setPointerCapture(e.pointerId); } catch (err) {}
      });
      listen(canvas, 'pointermove', function (e) {
        if (state.disposed || (!state.dragging && !state.panning)) return;
        var dx = finite(e.clientX, 0) - state.lastX, dy = finite(e.clientY, 0) - state.lastY;
        state.lastX = finite(e.clientX, 0); state.lastY = finite(e.clientY, 0);
        if (state.dragging) {
          state.yaw += dx * 0.008;
          state.pitch = clamp(state.pitch + dy * 0.008, -1.55, 1.55);
        } else {
          var scale = Math.max(finite(state.kernel && state.kernel.widthMm, 450), 1) / Math.max(1, canvas.width) * 1.5;
          state.panX -= dx * scale; state.panY += dy * scale;
        }
        renderFrame(state.frame);
      });
      ['pointerup', 'pointercancel', 'pointerleave'].forEach(function (name) {
        listen(canvas, name, function () { state.dragging = false; state.panning = false; });
      });
      listen(canvas, 'contextmenu', function (e) { if (e && e.preventDefault) e.preventDefault(); });
      listen(canvas, 'wheel', function (e) {
        if (state.disposed) return;
        if (e && e.preventDefault) e.preventDefault();
        state.zoom = clamp(state.zoom * (finite(e.deltaY, 0) > 0 ? 0.92 : 1.08), 0.35, 4);
        renderFrame(state.frame);
      }, { passive: false });
    }

    var api = {
      setData: setData,
      setKernel: function (k) { setData(k, k && k.collisions || []); },
      renderFrame: renderFrame,
      setCameraPreset: setCameraPreset,
      resetView: resetView,
      dispose: dispose
    };
    Object.defineProperty(api, 'mode', { get: function () { return state.mode; } });
    Object.defineProperty(api, 'initError', { get: function () { return initError; } });
    return api;
  }

  global.SketSimRenderer = { createRenderer: createRenderer };
})(typeof window !== 'undefined' ? window : this);
