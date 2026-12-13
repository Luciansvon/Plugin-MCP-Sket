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
    measure: [ -Math.PI/2, 1.57079 ], iso: [ -1.23, 0.78 ], top: [ 0, 1.57079 ], bottom: [ 0, -1.57079 ], front: [ 0, 0 ]
  };
  var MAP = { stock: [.87,.86,.81], top: [.12,.66,.68], bottom: [.99,.65,.23], both: [.68,.51,.93] };
  function mapColor(top,bottom) {
    return top ? (bottom ? MAP.both : MAP.top) : (bottom ? MAP.bottom : MAP.stock);
  }

  var VS_SOLID = [
    'attribute vec3 aPos; attribute vec3 aNorm; attribute vec3 aCol;',
    'uniform mat4 uMVP; varying vec3 vNorm; varying vec3 vCol; varying vec3 vPos;',
    'void main(){ vNorm=aNorm; vCol=aCol; vPos=aPos; gl_Position=uMVP*vec4(aPos,1.0); }'
  ].join('\n');
  var FS_SOLID = `
    precision highp float;
    varying vec3 vNorm, vCol, vPos;
    uniform float uGrain, uDiscardZ, uThickness, uPly, uPixels;
    uniform vec3 uView;
    float hash(vec2 p) {
      vec3 h = fract(vec3(p.xyx) * vec3(.1031,.1030,.0973));
      h += dot(h, h.yzx + 33.33);
      return fract((h.x + h.y) * h.z);
    }
    float noise(vec2 p) {
      vec2 i=floor(p), f=fract(p);
      f=f*f*(3.0-2.0*f);
      return mix(mix(hash(i),hash(i+vec2(1,0)),f.x),
                 mix(hash(i+vec2(0,1)),hash(i+1.0),f.x), f.y);
    }
    void main() {
      if (uDiscardZ < 1.0 && vPos.z <= uDiscardZ) discard;
      vec3 n=normalize(vNorm);
      vec3 key=normalize(vec3(-0.48,-0.64,0.85));
      vec3 fill=normalize(vec3(0.58,0.52,0.36));
      vec3 base=vCol;
      float spec=0.0;
      float light=.54+.36*max(0.,dot(n,key))+.27*max(0.,dot(n,fill));
      if (uGrain>0.0) {
        vec2 uv=vPos.xy;
        float depth=max(0.,min(-vPos.z,uThickness+vPos.z));
        if (abs(n.z)>.5) {
          uv.x+=7.0*noise(uv*vec2(.012,.004))+1.7*sin(uv.y*.012+uv.x*.04);
          float vein=noise(uv*vec2(.16,.006))-.5;
          float fibre=noise(uv*vec2(1.8,.034))-.5;
          float shade=(vein*.85+fibre*.42+noise(uv*vec2(.032,.002))-.5)*uGrain;
          base+=shade*vec3(.78,.94,1.);
          light*=1.-.10*smoothstep(0.,10.,depth);
          if(n.z<0.0) light+=.32;
          spec=.055*pow(max(dot(n,normalize(key+uView)),0.),18.);
        } else {
          // Veneer layers remain in physical millimetres at every display scale.
          float band=cos(vPos.z*3.14159/1.4);
          float ply=smoothstep(.3,1.35,uPixels)*uPly;
          base*=1.+ply*(.13*band-.27*pow(abs(band),16.));
          base+=.07*(noise(vec2((uv.x+uv.y)*.058,vPos.z*1.9))-.5);
          light*=.88+.12*exp(-depth*.4);
        }
      } else if(uGrain<0.0) {
        float rim=pow(1.-abs(dot(n,uView)),3.);
        float glint=pow(max(0.,dot(n,normalize(key+uView))),24.);
        spec=.42*glint+.14*rim;
        light+=.14*sin(n.x*9.+n.y*6.)+.10;
      }
      gl_FragColor=vec4(base*light+spec,1.);
    }
  `;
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
  function streamBuffer(gl, arr, cache, key, target) {
    target = target || gl.ARRAY_BUFFER;
    var b = cache[key];
    if (!b) { b = gl.createBuffer(); cache[key] = b; }
    gl.bindBuffer(target, b);
    gl.bufferData(target, target === gl.ELEMENT_ARRAY_BUFFER ? new Uint16Array(arr) : new Float32Array(arr), gl.DYNAMIC_DRAW);
    return b;
  }
  function bindAttribute(gl, prog, name, buffer, size) {
    var loc = gl.getAttribLocation(prog, name);
    if (loc < 0 || !buffer) return -1;
    gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
    gl.enableVertexAttribArray(loc);
    gl.vertexAttribPointer(loc, size, gl.FLOAT, false, 0, 0);
    return loc;
  }
  function drawArrays(gl, cache, prog, mvp, p, n, c, grain, discardZ, mode) {
    if (!p.length) return;
    var pb = streamBuffer(gl, p, cache, 'position'), nb = streamBuffer(gl, n, cache, 'normal'), cb = streamBuffer(gl, c, cache, 'color');
    gl.useProgram(prog);
    gl.uniformMatrix4fv(gl.getUniformLocation(prog, 'uMVP'), false, mvp);
    gl.uniform1f(gl.getUniformLocation(prog, 'uGrain'), grain);
    gl.uniform1f(gl.getUniformLocation(prog, 'uDiscardZ'), discardZ);
    bindAttribute(gl, prog, 'aPos', pb, 3); bindAttribute(gl, prog, 'aNorm', nb, 3); bindAttribute(gl, prog, 'aCol', cb, 3);
    gl.drawArrays(mode || gl.TRIANGLES, 0, p.length / 3);
  }
  function drawLines(gl, cache, prog, mvp, p, c, mode) {
    if (!p.length) return;
    var pb = streamBuffer(gl, p, cache, 'linePosition'), cb = streamBuffer(gl, c, cache, 'lineColor');
    gl.useProgram(prog);
    gl.uniformMatrix4fv(gl.getUniformLocation(prog, 'uMVP'), false, mvp);
    bindAttribute(gl, prog, 'aPos', pb, 3); bindAttribute(gl, prog, 'aCol', cb, 3);
    gl.drawArrays(mode, 0, p.length / 3);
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
    rCut = clamp(finite(rCut, 3), 0.05, 200);
    fluteLen = clamp(finite(fluteLen, 20), 0.5, 200);
    var profile = global.SketSimKernel && global.SketSimKernel.toolZOffset;
    var profileTool = Object.assign({}, t);
    if (!(finite(profileTool.diameter_mm, finite(profileTool.diameter, finite(profileTool.dia, 0))) > 0)) {
      profileTool.diameter_mm = rCut * 2;
    }
    var rings = [], i;
    for (i = 0; i <= 24; i++) {
      var r = rCut * i / 24;
      var dz = typeof profile === 'function' ? profile(profileTool, r) : 0;
      rings.push({ dz: clamp(finite(dz, 0), 0, fluteLen), r: r });
    }
    if (rings[rings.length - 1].dz < fluteLen) {
      rings.push({ dz: fluteLen, r: rCut });
    }
    rings = rings.filter(function (r) { return isFinite(r.dz) && isFinite(r.r) && r.r >= 0; });
    rings.forEach(function (r) { r.dz = clamp(r.dz, 0, fluteLen); });
    rings.sort(function (a, b) { return a.dz - b.dz || a.r - b.r; });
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
    function add(from, to, kind, side, index) {
      var a = pt(from), b = pt(to);
      if (!isFinite(a[0]) || !isFinite(a[1]) || !isFinite(b[0]) || !isFinite(b[1])) return;
      out.push({
        from: [a[0] - ox, a[1] - oy, a[2]],
        to: [b[0] - ox, b[1] - oy, b[2]],
        kind: kind, side: side || 'top', index: index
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
        for (i = 0; i < list.length; i++) {
          var s = list[i];
          if (s && typeof s === 'object') add(s.from, s.to, kindOf(s, hint), s.side, s.index);
        }
      } else {
        for (j = 0; j < list.length - 1; j++) {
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
    if (out.length <= 6000) return out;
    var sampled = [], last = out.length - 1;
    for (i = 0; i < 6000; i++) sampled.push(out[Math.round(i * last / 5999)]);
    return sampled;
  }

  function createRenderer(input) {
    // Accept either a bare canvas or { canvas } without throwing on init failure.
    var canvas = input && input.canvas ? input.canvas : input;
    var state = {
      kernel: null, collisions: [], segments: [], frame: {}, mode: 'webgl',
      yaw: PRESETS.iso[0], pitch: PRESETS.iso[1], zoom: 1, panX: 0, panY: 0,
      dragging: false, panning: false, lastX: 0, lastY: 0, disposed: false
    };
    var gl = null, solidProg = null, lineProg = null, glUsed = false, buffers = Object.create(null);
    var ctx2 = null, overlay = null, initError = '';
    var listeners = [];

    function listen(target, name, fn, opts) {
      target.addEventListener(name, fn, opts);
      listeners.push([target, name, fn, opts]);
    }
    function sizeCanvas(target) {
      if (!target) return;
      var w = Math.max(1, Math.round(finite(canvas.clientWidth, 0)) || Math.round(finite(canvas.width, 640)) || 640);
      var h = Math.max(1, Math.round(finite(canvas.clientHeight, 0)) || Math.round(finite(canvas.height, 360)) || 360);
      // CSS controls the panel canvas size. Cap supersampling on large displays
      // and leave intrinsic-size canvases alone to prevent a resize feedback loop.
      if (canvas.classList.contains('sim-canvas-el') && canvas.clientWidth && canvas.clientHeight) {
        var ratio = Math.min(state.frame.playing ? 1.25 : 2, Math.sqrt(2400000/(w*h)));
        w = Math.round(w*ratio); h = Math.round(h*ratio);
      }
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
          if (solidProg) gl.deleteProgram(solidProg);
          if (lineProg) gl.deleteProgram(lineProg);
          solidProg = null; lineProg = null; gl = null; useFallback();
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

    // Fit all eight stock corners. An orthographic camera keeps the front and
    // back edges the same size and the thickness measurable at any zoom.
    function camera(zScale) {
      var k = state.kernel || {};
      var bw = k.widthMm || 450, bl = k.lengthMm || 320, th = (k.thicknessMm || 18)*zScale;
      var cp = Math.cos(state.pitch), sp = Math.sin(state.pitch);
      var cy = Math.cos(state.yaw), sy = Math.sin(state.yaw);
      var spanX = Math.abs(bw*cy) + Math.abs(bl*sy);
      var spanY = Math.abs(sp)*(Math.abs(bw*sy)+Math.abs(bl*cy)) + Math.abs(cp)*th;
      var aspect = canvas.width / Math.max(1,canvas.height);
      var halfH = Math.max(spanX/aspect, spanY, 1)*.56/state.zoom;
      var radius = Math.hypot(bw,bl,th)+1500;
      var target = [bw/2+state.panX, bl/2+state.panY, -th*.5];
      var dir = [cp*sy, -cp*cy, sp];
      var eye = target.map(function (v,i) { return v+radius*dir[i]; });
      var projection = new Float32Array([
        1/(aspect*halfH),0,0,0, 0,1/halfH,0,0,
        0,0,-1/(radius*2),0, 0,0,-.5,1
      ]);
      state.unitsPerPixel = 2*halfH/canvas.height;
      gl.useProgram(solidProg);
      gl.uniform3fv(gl.getUniformLocation(solidProg,'uView'), dir);
      gl.uniform1f(gl.getUniformLocation(solidProg,'uThickness'),th/zScale);
      gl.uniform1f(gl.getUniformLocation(solidProg,'uPixels'),zScale/state.unitsPerPixel);
      gl.uniform1f(gl.getUniformLocation(solidProg,'uPly'),k.material==='plywood_hpl'?1:0);
      var matrix = mat4Mul(projection, mat4LookAt(eye,target,[0,0,1]));
      for (var i=8; i<12; i++) matrix[i]*=zScale;
      return matrix;
    }

    // Stream equal-height runs, not a decimated lattice. Each cell has a
    // solid interval [lo,hi]. At neighbouring runs draw only exposed walls.
    // Fixed batches fit WebGL 1 UNSIGNED_SHORT even with dense 3D relief.
    var batchSize = 16384, batch, indices;
    function drawStock(k, mat, mvp, flip) {
      if (!k || !k.topDepths) return;
      if (!batch) {
        batch = new Float32Array(batchSize*4*9);
        indices = new Uint16Array(batchSize*6);
        for (var q=0; q<batchSize; q++) {
          var a=q*4, i=q*6;
          indices[i]=a; indices[i+1]=a+1; indices[i+2]=a+2;
          indices[i+3]=a; indices[i+4]=a+2; indices[i+5]=a+3;
        }
        streamBuffer(gl,indices,buffers,'stockIndex',gl.ELEMENT_ARRAY_BUFFER);
        buffers.stock=gl.createBuffer();
      }
      gl.useProgram(solidProg);
      gl.uniformMatrix4fv(gl.getUniformLocation(solidProg,'uMVP'),false,mvp);
      gl.uniform1f(gl.getUniformLocation(solidProg,'uGrain'),state.measuring ? 0 : mat.grain);
      gl.uniform1f(gl.getUniformLocation(solidProg,'uDiscardZ'),1);
      gl.bindBuffer(gl.ARRAY_BUFFER,buffers.stock);
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER,buffers.stockIndex);
      ['aPos','aNorm','aCol'].forEach(function (name,j) {
        var loc=gl.getAttribLocation(solidProg,name);
        gl.enableVertexAttribArray(loc);
        gl.vertexAttribPointer(loc,3,gl.FLOAT,false,36,j*12);
      });
      var used=0;
      function flush() {
        if (!used) return;
        gl.bufferData(gl.ARRAY_BUFFER,batch.subarray(0,used),gl.DYNAMIC_DRAW);
        gl.drawElements(gl.TRIANGLES,used/6,gl.UNSIGNED_SHORT,0);
        used=0;
      }
      function vertex(x,y,z,nx,ny,nz,col) {
        batch[used++]=x; batch[used++]=y; batch[used++]=z;
        batch[used++]=flip==='x' ? -nx : nx;
        batch[used++]=flip==='y' ? -ny : ny;
        batch[used++]=nz;
        batch[used++]=col[0]; batch[used++]=col[1]; batch[used++]=col[2];
      }
      function surface(x0,x1,y0,y1,z,nz,col) {
        // Cover subpixel cracks between coplanar runs of different lengths.
        var pad = Math.min(state.unitsPerPixel*.02, dy*.01);
        if (y0>0) y0-=pad;
        if (y1<k.lengthMm) y1+=pad;
        vertex(x0,y0,z,0,0,nz,col); vertex(x1,y0,z,0,0,nz,col);
        vertex(x1,y1,z,0,0,nz,col); vertex(x0,y1,z,0,0,nz,col);
        if (used===batch.length) flush();
      }
      function wall(x0,y0,x1,y1,lo,hi,nx,ny) {
        if (hi<=lo) return;
        vertex(x0,y0,lo,nx,ny,0,mat.wall); vertex(x1,y1,lo,nx,ny,0,mat.wall);
        vertex(x1,y1,hi,nx,ny,0,mat.wall); vertex(x0,y0,hi,nx,ny,0,mat.wall);
        if (used===batch.length) flush();
      }
      function boundary(x0,y0,x1,y1,lo,hi,prevLo,prevHi,nx,ny) {
        if (prevHi<=lo || hi<=prevLo) {
          wall(x0,y0,x1,y1,prevLo,prevHi,nx,ny);
          wall(x0,y0,x1,y1,lo,hi,-nx,-ny);
        } else {
          wall(x0,y0,x1,y1,hi,prevHi,nx,ny);
          wall(x0,y0,x1,y1,prevLo,lo,nx,ny);
          wall(x0,y0,x1,y1,prevHi,hi,-nx,-ny);
          wall(x0,y0,x1,y1,lo,prevLo,-nx,-ny);
        }
      }
      var top=flip ? k.bottomDepths : k.topDepths;
      var bottom=flip ? k.topDepths : k.bottomDepths;
      var unit=depthUnit(k,top,bottom);
      var w=k.gridW, h=k.gridH, dx=k.cellW, dy=k.cellH, th=k.thicknessMm;
      // Split runs where either row changes. This includes an empty final
      // row for the back wall and works for a single row or column too.
      for (var y=0; y<=h; y++) {
        var leftLo=0, leftHi=0, y0=y*dy, y1=y0+dy;
        for (var x=0; x<w;) {
          var id=y*w+x, prev=id-w;
          var t=y<h?top[id]:0, b=bottom && y<h?bottom[id]:0;
          var pt=y?top[prev]:0, pb=bottom && y?bottom[prev]:0;
          var end=x+1;
          while (end<w) {
            var off=end-x;
            if (y<h && (top[id+off]!==t || (bottom && bottom[id+off]!==b))) break;
            if (y && (top[prev+off]!==pt || (bottom && bottom[prev+off]!==pb))) break;
            end++;
          }
          var x0=x*dx, x1=end*dx;
          var lo=b*unit-th, hi=-t*unit, prevLo=pb*unit-th, prevHi=-pt*unit;
          if (y===h || hi-lo<=.05) lo=hi=0;
          if (!y || prevHi-prevLo<=.05) prevLo=prevHi=0;
          if (hi>lo) {
            var color = t ? mat.cut : mat.top;
            if (state.measuring) color = (flip || state.frame.side === 'bottom') ? mapColor(b,t) : mapColor(t,b);
            surface(x0,x1,y0,y1,hi,1,color);
            if (!state.measuring) surface(x0,x1,y0,y1,lo,-1,b ? mat.cut : mat.top);
          }
          if (lo!==leftLo || hi!==leftHi) boundary(x0,y0,x0,y1,lo,hi,leftLo,leftHi,1,0);
          if (lo!==prevLo || hi!==prevHi) boundary(x0,y0,x1,y0,lo,hi,prevLo,prevHi,0,1);
          leftLo=lo; leftHi=hi;
          x=end;
        }
        wall(w*dx,y0,w*dx,y1,leftLo,leftHi,1,0);
      }
      flush();
    }

    function drawWebGL(frame) {
      var k = state.kernel, mat = MATERIALS[String(k && k.material || 'plywood_hpl')] || MATERIALS.plywood_hpl;
      var th = clamp(finite(k && k.thicknessMm, 18), 0.1, 10000);
      var bw = clamp(finite(k && k.widthMm, 450), 0.1, 100000), bl = clamp(finite(k && k.lengthMm, 320), 0.1, 100000);
      var ox = finite(k && k.originX, 0), oy = finite(k && k.originY, 0);
      var layers = frame.layers || {};
      var zScale = state.measuring ? 1 : clamp(finite(frame.depthScaleView,1),1,8);
      var mvp = camera(zScale);
      gl.viewport(0, 0, canvas.width, canvas.height);
      gl.clearColor(0.055, 0.075, 0.11, 1);
      gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
      gl.enable(gl.DEPTH_TEST);
      gl.depthFunc(gl.LEQUAL);

      if (!state.measuring && layers.spoilboard !== false && state.pitch >= 0) {
        var spP = [], spN = [], spC = [], m = Math.min(46,Math.min(bw,bl)*.045);
        var top = -th - 0.25/zScale, bot = top - 7/zScale;
        pushQuad(spP, spN, spC, [-m, -m, top], [bw + m, -m, top], [bw + m, bl + m, top], [-m, bl + m, top], [0, 0, 1], [0.16, 0.205, 0.265]);
        pushQuad(spP, spN, spC, [-m, -m, top], [bw + m, -m, top], [bw + m, -m, bot], [-m, -m, bot], [0, -1, 0], [0.16, 0.18, 0.22]);
        pushQuad(spP, spN, spC, [bw + m, -m, top], [bw + m, bl + m, top], [bw + m, bl + m, bot], [bw + m, -m, bot], [1, 0, 0], [0.14, 0.16, 0.20]);
        pushQuad(spP, spN, spC, [bw + m, bl + m, top], [-m, bl + m, top], [-m, bl + m, bot], [bw + m, bl + m, bot], [0, 1, 0], [0.16, 0.18, 0.22]);
        pushQuad(spP, spN, spC, [-m, bl + m, top], [-m, -m, top], [-m, -m, bot], [-m, bl + m, bot], [-1, 0, 0], [0.14, 0.16, 0.20]);
        drawArrays(gl, buffers, solidProg, mvp, spP, spN, spC, 0, 1, gl.TRIANGLES);
        var gp = [], gc = [], g;
        for (g = 0; g <= bw; g += 100) gp.push(g, -m, top + 0.05, g, bl + m, top + 0.05), gc.push(0.22, 0.27, 0.34, 0.22, 0.27, 0.34);
        for (g = 0; g <= bl; g += 100) gp.push(-m, g, top + 0.05, bw + m, g, top + 0.05), gc.push(0.22, 0.27, 0.34, 0.22, 0.27, 0.34);
        drawLines(gl, buffers, lineProg, mvp, gp, gc, gl.LINES);
      }
      // Both depth maps use the unflipped sheet. When the lower passes
      // start, turn the stock, overlay and tool together into machine view.
      var flip = k && k.doubleSided && frame.activeSegment?.side === 'bottom' && k.flipAxis;
      if (flip) {
        var offset = flip === 'y' ? 4 : 0;
        for (var axis=0;axis<4;axis++) {
          mvp[12+axis] += mvp[offset+axis]*(flip === 'y' ? bl : bw);
          mvp[offset+axis] *= -1;
        }
      }
      state.projection = mvp;
      if (state.measuring || layers.stock !== false) drawStock(k,mat,mvp,flip);
      if (state.measuring) return;
      var segs = state.segments;
      if (segs.length) {
        var lp = [], lc = [], cp = [], cc = [], active = finite(frame.currentSegIndex, -1) | 0;
        for (var i = 0; i < segs.length; i++) {
          var s = segs[i], rapid = s.kind === 'rapid';
          if (k.doubleSided && (s.side === 'bottom') !== !!flip) continue;
          if (rapid && (layers.rapids === false || layers.toolpath === false)) continue;
          if (!rapid && layers.toolpath === false) continue;
          var col = rapid ? [0.58, 0.64, 0.72] : s.index === active ? [0.98,0.80,0.24] :
            s.kind === 'tab' ? [.29,.87,.5] : (s.kind === 'plunge' || s.kind === 'ramp') ? [.98,.57,.24] : [.22,.74,.97];
          lp.push(s.from[0], s.from[1], Math.max(0,s.from[2]) + 0.2, s.to[0], s.to[1], Math.max(0,s.to[2]) + 0.2);
          lc.push(col[0], col[1], col[2], col[0], col[1], col[2]);
          if (s.kind === 'collision') { cp.push(s.to[0], s.to[1], s.to[2] + 2); cc.push(0.96, 0.24, 0.24); }
        }
        drawLines(gl, buffers, lineProg, mvp, lp, lc, gl.LINES);
        var cols = state.collisions.concat(frame.collisions || []);
        for (var j = 0; j < cols.length; j++) {
          var o = cols[j], at = o && (o.pos || o.position || o.position_mm || o);
          var cx = finite(at && (at.x !== undefined ? at.x : at[0]), NaN), cy = finite(at && (at.y !== undefined ? at.y : at[1]), NaN), cz = finite(at && (at.z !== undefined ? at.z : at[2]), NaN);
          if (isFinite(cx) && isFinite(cy) && isFinite(cz)) { cp.push(cx - ox, cy - oy, cz + 2); cc.push(0.96, 0.20, 0.20); }
        }
        if (layers.collisions !== false && cp.length) drawLines(gl, buffers, lineProg, mvp, cp, cc, gl.POINTS);
      }
      if (layers.cutter !== false && frame.progress !== 1) {
        var pos = frame.pos || [bw / 2, bl / 2, 0];
        var x = clamp(finite(pos[0], bw / 2) - ox, -1e5, 1e5), y = clamp(finite(pos[1], bl / 2) - oy, -1e5, 1e5), z = clamp(finite(pos[2], 0), -1e5, 1e5);
        var tool = frame.activeTool || {}, rCut = clamp(finite(tool.diameter_mm, 6) / 2, 0.3, 40);
        var flute = clamp(finite(tool.flute_length_mm, 20), 1, 200), shankR = clamp(finite(tool.shank_diameter_mm, rCut * 1.4) / 2, 0.3, 40);
        var tp = [], tn = [], tc = [];
        function metal(rings, color) {
          buildRevolve(rings.map(function (ring) {
            // Keep the holder in proportion when inspecting exaggerated depth.
            return {r:ring.r, dz:Math.min(ring.dz,Math.max(0,-z)) +
              Math.max(0,ring.dz-Math.max(0,-z))/zScale};
          }), x,y,z,32,color,tp,tn,tc);
        }
        metal(toolRings(tool,rCut,flute),[.73,.78,.84]);
        metal([{dz:flute,r:shankR},{dz:flute+20,r:shankR}],[.54,.62,.71]);
        var holder = Math.max(11,shankR+4), h=flute+20;
        metal([{dz:h,r:holder-2},{dz:h+3,r:holder},{dz:h+14,r:holder},
          {dz:h+15,r:holder-1},{dz:h+19,r:holder-1}],[.18,.23,.31]);
        metal([{dz:h+19,r:holder},{dz:h+24,r:holder+6},{dz:h+27,r:holder+6}],[.55,.61,.68]);
        metal([{dz:h+27,r:21},{dz:h+29,r:23},{dz:h+55,r:23},{dz:h+57,r:21}],[.32,.39,.47]);
        metal([{dz:h+31,r:23.1},{dz:h+34,r:23.1}],[.10,.48,.81]);
        drawArrays(gl, buffers, solidProg, mvp, tp, tn, tc, -1, 1, gl.TRIANGLES);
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
      var d = gridDims(k), gw = d.gw, gh = d.gh;
      var isBottom = frame.activeSegment?.side === 'bottom' && !!k.bottomDepths;
      var top = isBottom ? k.bottomDepths : k.topDepths, bot = isBottom ? k.topDepths : k.bottomDepths;
      var unit = depthUnit(k, top, bot); // Uint16 / depthScale, never a maxD guess
      function dep(arr, fx, fy) {
        if (!arr || !arr.length) return 0;
        return Math.max(0, finite(arr[clamp(Math.round(fy), 0, gh - 1) * gw + clamp(Math.round(fx), 0, gw - 1)], 0) * unit);
      }
      var rw = gw, rh = gh;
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
          var face = isBottom ? -1 : 1;
          var light = clamp((0.36 + 0.68 * Math.max(0, (face * nx * -0.45 - face * ny * 0.55 + 0.85) / nl)), 0.25, 1.35);
          base = td > 0.05 ? mat.cut : mat.top; shade = light;
        }
        px[idx] = clamp(base[0] * shade * 255, 0, 255);
        px[idx + 1] = clamp(base[1] * shade * 255, 0, 255);
        px[idx + 2] = clamp(base[2] * shade * 255, 0, 255);
        px[idx + 3] = 255;
      }
      octx.putImageData(img, 0, 0);
      var flipX = isBottom && k.flipAxis === 'x', flipY = isBottom && k.flipAxis === 'y';
      var scale=Math.min(w/bw,h/bl)*.96;
      ctx.save();
      ctx.translate(w/2,h/2);
      ctx.scale(flipX?-1:1,flipY?1:-1);
      ctx.drawImage(off,-bw*scale/2,-bl*scale/2,bw*scale,bl*scale);
      ctx.restore();
      var layers = frame.layers || {};
      function project(pt) {
        return [w/2+(finite(pt[0],0)-ox-bw/2)*scale*(flipX?-1:1),
          h/2+(finite(pt[1],0)-oy-bl/2)*scale*(flipY?1:-1)];
      }
      if ((layers.toolpath !== false || layers.rapids !== false) && state.segments.length) {
        for (var s = 0; s < state.segments.length; s++) {
          var seg = state.segments[s], rapid = seg.kind === 'rapid';
          if (k.doubleSided && (seg.side === 'bottom') !== !!isBottom) continue;
          if (rapid && (layers.rapids === false || layers.toolpath === false)) continue;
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
        var cp2 = project([cx, cy]);
        ctx.fillStyle = '#f87171'; ctx.beginPath(); ctx.arc(cp2[0], cp2[1], 5, 0, Math.PI * 2); ctx.fill();
      }
      if (layers.cutter !== false && frame.progress !== 1) {
        var pos = frame.pos || [bw / 2, bl / 2, 0], cx2 = project(pos);
        var tool = frame.activeTool || {}, dia = clamp(finite(tool.diameter_mm, 6), 0.2, 500);
        var r = clamp(dia*scale*0.5, 3, w);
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
      renderFrame(state.frame);
    }
    function setCameraPreset(input) {
      // Accept a preset name or { preset, yaw, pitch, zoom }.
      var name = typeof input === 'string' ? input : (input && typeof input === 'object' ? input.preset : '');
      state.measuring = name === 'measure';
      var p = PRESETS[name];
      if (p) { state.yaw = p[0]; state.pitch = p[1]; state.zoom=1; state.panX=state.panY=0; }
      if (input && typeof input === 'object') {
        state.yaw = finite(input.yaw, state.yaw);
        state.pitch = finite(input.pitch, state.pitch);
        state.zoom = finite(input.zoom, state.zoom);
      }
      renderFrame(state.frame); // presets must actually redraw the viewport
    }
    // Invert the XY portion of the orthographic view, including pan,
    // zoom, device resolution and the current stock flip.
    function inspectStock(x,y) {
      var m=state.projection, k=state.kernel;
      if (!state.measuring || !m || !k || state.mode!=='webgl') return null;
      var u=2*x/canvas.clientWidth-1-m[12], v=1-2*y/canvas.clientHeight-m[13];
      var det=m[0]*m[5]-m[1]*m[4];
      if (Math.abs(det)<1e-14) return null;
      var gx=Math.floor((m[5]*u-m[4]*v)/det/k.cellW);
      var gy=Math.floor((m[0]*v-m[1]*u)/det/k.cellH);
      if (gx<0 || gy<0 || gx>=k.gridW || gy>=k.gridH) return null;
      var i=gy*k.gridW+gx, th=k.thicknessMm;
      var top=Math.min(th,k.topDepths[i]/k.depthScale);
      var bottom=k.bottomDepths ? Math.min(th,k.bottomDepths[i]/k.depthScale) : 0;
      if (!k.doubleSided && state.frame.side==='bottom') { bottom=top; top=0; }
      return {top:top, bottom:bottom, remaining:k.isThrough(gx,gy)?0:th-top-bottom};
    }
    function resetView() {
      state.measuring=false;
      state.yaw = PRESETS.iso[0]; state.pitch = PRESETS.iso[1];
      state.zoom = 1; state.panX = 0; state.panY = 0;
      renderFrame(state.frame);
    }
    function dispose() {
      if (state.disposed) return;
      state.disposed = true;
      listeners.forEach(function (l) { try { l[0].removeEventListener(l[1], l[2], l[3]); } catch (e) {} });
      listeners = [];
      if (gl && solidProg) {
        try { gl.deleteProgram(solidProg); if (lineProg) gl.deleteProgram(lineProg); } catch (e) {}
      }
      if (gl) Object.keys(buffers).forEach(function (key) { try { gl.deleteBuffer(buffers[key]); } catch (e) {} });
      buffers = Object.create(null);
      if (overlay && overlay.parentNode) overlay.parentNode.removeChild(overlay);
      gl = null; solidProg = null; lineProg = null; overlay = null;
    }

    if (canvas) {
      listen(canvas, 'pointerdown', function (e) {
        if (state.disposed) return;
        state.dragging = !state.measuring && !(e.shiftKey || e.button === 2);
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
          var scale = (state.unitsPerPixel || 1)*canvas.width / Math.max(1,canvas.clientWidth);
          state.panX -= (dx*Math.cos(state.yaw) + dy*Math.sin(state.yaw)*Math.sin(state.pitch))*scale;
          state.panY += (dy*Math.cos(state.yaw)*Math.sin(state.pitch) - dx*Math.sin(state.yaw))*scale;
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
        state.zoom = clamp(state.zoom * (finite(e.deltaY, 0) > 0 ? 0.92 : 1.08), 0.35, 24);
        renderFrame(state.frame);
      }, { passive: false });
    }

    var api = {
      inspectStock: inspectStock,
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

  global.SketSimRenderer = { createRenderer: createRenderer, toolRings: toolRings };
})(typeof window !== 'undefined' ? window : this);
