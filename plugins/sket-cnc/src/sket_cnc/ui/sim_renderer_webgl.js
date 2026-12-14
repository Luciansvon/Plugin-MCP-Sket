/* Simulated CNC solid renderer: WebGL1 strip-cached mesh with smooth wall normals,
 * cavity AO, realistic workshop materials, GPU scrap translation, and Canvas2D fallback.
 * Self-contained ES6 (Chromium CEF), no external scripts, no innerHTML. */
(function (global) {
  'use strict';

  var MATERIALS = {
    plywood_hpl: { kind: 0, top: [0.92, 0.90, 0.86], cut: [0.76, 0.58, 0.37], wall: [0.68, 0.50, 0.31], grain: 0.06 },
    hardwood:    { kind: 1, top: [0.64, 0.42, 0.24], cut: [0.54, 0.34, 0.18], wall: [0.46, 0.28, 0.14], grain: 0.14 },
    softwood:    { kind: 2, top: [0.87, 0.72, 0.48], cut: [0.78, 0.62, 0.38], wall: [0.69, 0.53, 0.31], grain: 0.12 },
    mdf:         { kind: 3, top: [0.73, 0.61, 0.46], cut: [0.61, 0.49, 0.36], wall: [0.52, 0.40, 0.29], grain: 0.045 },
    acrylic:     { kind: 4, top: [0.22, 0.56, 0.82], cut: [0.48, 0.78, 0.96], wall: [0.28, 0.64, 0.88], grain: 0.05 }
  };
  var PRESETS = {
    measure: [ -Math.PI / 2, 1.57079 ], iso: [ -1.23, 0.78 ], top: [ 0, 1.57079 ], bottom: [ 0, -1.57079 ], front: [ 0, 0 ]
  };
  var MAP = { stock: [.87, .86, .81], top: [.12, .66, .68], bottom: [.99, .65, .23], both: [.68, .51, .93] };
  function mapColor(top, bottom) {
    return top ? (bottom ? MAP.both : MAP.top) : (bottom ? MAP.bottom : MAP.stock);
  }

  var STRIP_ROWS = 32;
  var MAX_QUADS_PER_BATCH = 16000; // 64,000 vertices <= 65,535 UNSIGNED_SHORT limit
  var VERTEX_FLOATS = 10;          // pos(3) + norm(3) + col(3) + ao(1)
  var VERTEX_STRIDE = VERTEX_FLOATS * 4;
  var SDF_MAX = 32000;
  var UNIT_CELL_POLY = [[0, 0], [1, 0], [1, 1], [0, 1]];
  var UNIT_CELL_LIST = [UNIT_CELL_POLY];
  var DETAIL_ZOOM_THRESHOLD = 2.2;
  var DETAIL_DEBOUNCE_MS = 160;
  var DETAIL_MAX_GRID = 800;

  function evalBilerp(f, u, v) {
    var a = f[0] + (f[1] - f[0]) * u;
    var b = f[3] + (f[2] - f[3]) * u;
    return a + (b - a) * v;
  }

  function gradBilerp(f, u, v, dx, dy) {
    return [
      ((f[1] - f[0]) * (1 - v) + (f[2] - f[3]) * v) / dx,
      ((f[3] - f[0]) * (1 - u) + (f[2] - f[1]) * u) / dy
    ];
  }

  function clipPolyByLine(poly, a, b, c) {
    var n = poly.length;
    if (n < 3) return { pos: [], neg: [] };
    var pos = [], neg = [];
    function pushUnique(arr, pt) {
      var last = arr.length ? arr[arr.length - 1] : null;
      if (!last || Math.abs(pt[0] - last[0]) > 1e-6 || Math.abs(pt[1] - last[1]) > 1e-6) arr.push(pt);
    }
    function finalize(arr) {
      if (arr.length > 1 && Math.abs(arr[0][0] - arr[arr.length - 1][0]) < 1e-6 &&
          Math.abs(arr[0][1] - arr[arr.length - 1][1]) < 1e-6) arr.pop();
      return arr.length >= 3 ? arr : [];
    }
    for (var i = 0; i < n; i++) {
      var p = poly[i], q = poly[(i + 1) % n];
      var fp = a * p[0] + b * p[1] + c, fq = a * q[0] + b * q[1] + c;
      var inP = fp >= 0, inQ = fq >= 0;
      if (inP) pushUnique(pos, p); else pushUnique(neg, p);
      if (inP !== inQ && Math.abs(fp - fq) > 1e-12) {
        var t = fp / (fp - fq);
        var mid = [p[0] + (q[0] - p[0]) * t, p[1] + (q[1] - p[1]) * t];
        pushUnique(pos, mid);
        pushUnique(neg, mid);
      }
    }
    return { pos: finalize(pos), neg: finalize(neg) };
  }

  function clipSinglePoly(poly, f) {
    var n = poly.length;
    if (n < 3) return { pos: [], neg: [], walls: [] };
    var vals = new Array(n);
    var posCount = 0;
    for (var i = 0; i < n; i++) {
      var val = evalBilerp(f, poly[i][0], poly[i][1]);
      vals[i] = val;
      if (val > 0) posCount++;
    }
    if (posCount === n) return { pos: [poly], neg: [], walls: [] };
    if (posCount === 0) return { pos: [], neg: [poly], walls: [] };

    var crossings = 0;
    for (i = 0; i < n; i++) {
      if ((vals[i] > 0) !== (vals[(i + 1) % n] > 0)) crossings++;
    }
    if (crossings > 2 && n > 3) {
      var cx = 0, cy = 0;
      for (i = 0; i < n; i++) { cx += poly[i][0]; cy += poly[i][1]; }
      var center = [cx / n, cy / n];
      var fPos = [], fNeg = [], fWalls = [];
      for (i = 0; i < n; i++) {
        var triRes = clipSinglePoly([center, poly[i], poly[(i + 1) % n]], f);
        if (triRes.pos.length) fPos.push.apply(fPos, triRes.pos);
        if (triRes.neg.length) fNeg.push.apply(fNeg, triRes.neg);
        if (triRes.walls.length) fWalls.push.apply(fWalls, triRes.walls);
      }
      return { pos: fPos, neg: fNeg, walls: fWalls };
    }

    var pos = [], neg = [], cutExit = null, cutEnter = null;
    function pushUnique(arr, pt) {
      var last = arr.length ? arr[arr.length - 1] : null;
      if (!last || Math.abs(pt[0] - last[0]) > 1e-6 || Math.abs(pt[1] - last[1]) > 1e-6) {
        arr.push(pt);
      }
    }
    for (i = 0; i < n; i++) {
      var j = (i + 1) % n;
      var a = poly[i], b = poly[j], fa = vals[i], fb = vals[j];
      var inA = fa > 0, inB = fb > 0;
      if (inA) pushUnique(pos, a); else pushUnique(neg, a);
      if (inA !== inB) {
        var t = fa / (fa - fb);
        var mid = [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t];
        pushUnique(pos, mid);
        pushUnique(neg, mid);
        if (inA) cutExit = mid;
        else cutEnter = mid;
      }
    }
    if (pos.length > 1 && Math.abs(pos[0][0] - pos[pos.length - 1][0]) < 1e-6 &&
        Math.abs(pos[0][1] - pos[pos.length - 1][1]) < 1e-6) pos.pop();
    if (neg.length > 1 && Math.abs(neg[0][0] - neg[neg.length - 1][0]) < 1e-6 &&
        Math.abs(neg[0][1] - neg[neg.length - 1][1]) < 1e-6) neg.pop();

    var walls = [];
    if (cutExit && cutEnter && Math.hypot(cutEnter[0] - cutExit[0], cutEnter[1] - cutExit[1]) > 1e-5) {
      walls.push([cutExit, cutEnter]);
    }
    return {
      pos: pos.length >= 3 ? [pos] : [],
      neg: neg.length >= 3 ? [neg] : [],
      walls: walls
    };
  }

  function splitPolys(polys, f) {
    if (!polys || !polys.length) return { pos: [], neg: [], walls: [] };
    var p0 = f[0] > 0, p1 = f[1] > 0, p2 = f[2] > 0, p3 = f[3] > 0;
    if (p0 && p1 && p2 && p3) return { pos: polys, neg: [], walls: [] };
    if (!p0 && !p1 && !p2 && !p3) return { pos: [], neg: polys, walls: [] };

    var input = polys;
    if (p0 === p2 && p1 === p3 && p0 !== p1) {
      var fc = 0.25 * (f[0] + f[1] + f[2] + f[3]);
      var useDiag02 = (fc > 0) === p0;
      input = [];
      for (var pi = 0; pi < polys.length; pi++) {
        var sp = useDiag02 ? clipPolyByLine(polys[pi], -1, 1, 0) : clipPolyByLine(polys[pi], 1, 1, -1);
        if (sp.pos.length) input.push(sp.pos);
        if (sp.neg.length) input.push(sp.neg);
      }
    }
    var outPos = [], outNeg = [], outWalls = [];
    for (var i = 0; i < input.length; i++) {
      var res = clipSinglePoly(input[i], f);
      if (res.pos.length) outPos.push.apply(outPos, res.pos);
      if (res.neg.length) outNeg.push.apply(outNeg, res.neg);
      if (res.walls.length) outWalls.push.apply(outWalls, res.walls);
    }
    return { pos: outPos, neg: outNeg, walls: outWalls };
  }

  function clipSegToField(pA, pB, f, keepPositive) {
    var fa = evalBilerp(f, pA[0], pA[1]);
    var fb = evalBilerp(f, pB[0], pB[1]);
    var inA = keepPositive ? fa > 0 : fa <= 0;
    var inB = keepPositive ? fb > 0 : fb <= 0;
    if (inA && inB) return [pA, pB];
    if (!inA && !inB) return null;
    var t = fa / (fa - fb);
    var mid = [pA[0] + (pB[0] - pA[0]) * t, pA[1] + (pB[1] - pA[1]) * t];
    var out = inA ? [pA, mid] : [mid, pB];
    return Math.hypot(out[1][0] - out[0][0], out[1][1] - out[0][1]) > 1e-5 ? out : null;
  }

  function splitSegByField(pA, pB, f) {
    var pos = clipSegToField(pA, pB, f, true);
    var neg = clipSegToField(pA, pB, f, false);
    return { pos: pos, neg: neg };
  }

  var VS_SOLID = [
    'attribute vec3 aPos; attribute vec3 aNorm; attribute vec3 aCol; attribute float aAo;',
    'uniform mat4 uMVP; uniform vec3 uOffset;',
    'varying vec3 vNorm; varying vec3 vCol; varying vec3 vPos; varying float vAo;',
    'void main(){ vNorm=aNorm; vCol=aCol; vPos=aPos; vAo=aAo; gl_Position=uMVP*vec4(aPos+uOffset,1.0); }'
  ].join('\n');

  var FS_SOLID = `
    precision highp float;
    varying vec3 vNorm, vCol, vPos;
    varying float vAo;
    uniform float uGrain, uDiscardZ, uThickness, uPly, uPixels, uDim, uMatKind;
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
      float ao=clamp(vAo, 0.55, 1.0);
      float light=(.54+.36*max(0.,dot(n,key))+.27*max(0.,dot(n,fill)))*ao;
      if (uGrain>0.0) {
        vec2 uv=vPos.xy;
        float depth=max(0.,min(-vPos.z,uThickness+vPos.z));
        if (abs(n.z)>.5) {
          if (uMatKind > 2.5 && uMatKind < 3.5) {
            float speck=(noise(uv*vec2(.95,.95))-.5)*0.075 + (noise(uv*vec2(.14,.14))-.5)*0.04;
            base+=vec3(speck, speck*0.92, speck*0.84);
            light*=1.-.10*smoothstep(0.,10.,depth);
            spec=.035*pow(max(dot(n,normalize(key+uView)),0.),12.);
          } else if (uMatKind >= 3.5) {
            float fres=pow(clamp(1.-abs(dot(n,uView)),0.,1.),2.4);
            float tint=0.03*sin(uv.x*.015+uv.y*.015);
            base+=vec3(tint*.4, tint*.7, tint);
            spec=.34*pow(max(dot(n,normalize(key+uView)),0.),36.) + .14*fres;
          } else {
            uv.x+=7.0*noise(uv*vec2(.012,.004))+1.7*sin(uv.y*.012+uv.x*.04);
            float vein=noise(uv*vec2(.16,.006))-.5;
            float fibre=noise(uv*vec2(1.8,.034))-.5;
            float shade=(vein*.85+fibre*.42+noise(uv*vec2(.032,.002))-.5)*uGrain;
            base+=shade*vec3(.78,.94,1.);
            light*=1.-.10*smoothstep(0.,10.,depth);
            spec=.06*pow(max(dot(n,normalize(key+uView)),0.),18.);
          }
          if (n.z<0.0) light+=.30;
        } else {
          if (uMatKind >= 3.5) {
            float band=noise(vec2((uv.x+uv.y)*.28, vPos.z*2.6))-.5;
            base+=vec3(0.06,0.09,0.12)*band;
            float rim=pow(clamp(1.-abs(dot(n,uView)),0.,1.),2.0);
            spec=.28*pow(max(dot(n,normalize(key+uView)),0.),28.) + .10*rim;
          } else if (uMatKind > 2.5) {
            float mdfEdge=(noise(vec2((uv.x+uv.y)*.55, vPos.z*1.7))-.5)*0.09;
            base*=0.90 + 0.08*smoothstep(0., 3.5, depth);
            base+=vec3(mdfEdge);
          } else {
            // Veneer layers remain in physical millimetres at every display scale.
            float band=cos(vPos.z*3.14159/1.4);
            float ply=smoothstep(.3,1.35,uPixels)*uPly;
            base*=1.+ply*(.14*band-.28*pow(abs(band),16.));
            base+=.07*(noise(vec2((uv.x+uv.y)*.058,vPos.z*1.9))-.5);
            spec=.035*pow(max(dot(n,normalize(key+uView)),0.),14.);
          }
          light*=.88+.12*exp(-depth*.4);
        }
        float rimLight=pow(clamp(1.-abs(dot(n,uView)),0.,1.),3.0)*0.07*ao;
        light+=rimLight;
      } else if(uGrain<0.0) {
        float rim=pow(1.-abs(dot(n,uView)),3.);
        float glint=pow(max(dot(n,normalize(key+uView)),0.),24.);
        spec=.42*glint+.14*rim;
        light+=.14*sin(n.x*9.+n.y*6.)+.10;
      }
      gl_FragColor=vec4((base*light+spec)*uDim,1.);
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
    gl.uniform3f(gl.getUniformLocation(prog, 'uOffset'), 0, 0, 0);
    gl.uniform1f(gl.getUniformLocation(prog, 'uDim'), 1);
    gl.uniform1f(gl.getUniformLocation(prog, 'uGrain'), grain);
    gl.uniform1f(gl.getUniformLocation(prog, 'uDiscardZ'), discardZ);
    bindAttribute(gl, prog, 'aPos', pb, 3); bindAttribute(gl, prog, 'aNorm', nb, 3); bindAttribute(gl, prog, 'aCol', cb, 3);
    var aoLoc = gl.getAttribLocation(prog, 'aAo');
    if (aoLoc >= 0) {
      gl.disableVertexAttribArray(aoLoc);
      gl.vertexAttrib1f(aoLoc, 1.0);
    }
    gl.drawArrays(mode || gl.TRIANGLES, 0, p.length / 3);
  }
  function drawLines(gl, cache, prog, mvp, p, c, mode) {
    if (!p.length) return;
    var pb = streamBuffer(gl, p, cache, 'linePosition'), cb = streamBuffer(gl, c, cache, 'lineColor');
    gl.useProgram(prog);
    var posLoc = gl.getAttribLocation(prog, 'aPos'), colLoc = gl.getAttribLocation(prog, 'aCol');
    var maxAttribs = (cache && cache.maxVertexAttribs) || 8;
    for (var ai = 0; ai < maxAttribs; ai++) {
      if (ai !== posLoc && ai !== colLoc) gl.disableVertexAttribArray(ai);
    }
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
    var canvas = input && input.canvas ? input.canvas : input;
    var state = {
      kernel: null, collisions: [], segments: [], frame: {}, mode: 'webgl',
      yaw: PRESETS.iso[0], pitch: PRESETS.iso[1], zoom: 1, panX: 0, panY: 0,
      dragging: false, panning: false, draggingScrap: false, lastX: 0, lastY: 0, disposed: false,
      stripBuilds: 0,
      scrap: { offsetX: 0, offsetY: 0, offsetZ: 0, hidden: false, dragMode: false, mask: null }
    };
    var onScrapChange = null;
    var gl = null, solidProg = null, lineProg = null, glUsed = false, buffers = Object.create(null);
    var ctx2 = null, overlay = null, initError = '';
    var listeners = [];
    var stripCache = {
      kernel: null, geomVer: -1, flip: '', measuring: false, maskRef: null,
      gw: 0, gh: 0, strips: []
    };
    var detailCache = {
      kernel: null, geomVer: -1, flip: '', measuring: false, maskRef: null,
      gw: 0, gh: 0, strips: []
    };
    var detail = {
      timer: null, kernel: null, sourceKernel: null, sourceGeomVer: -1,
      active: false, key: '', cellMm: 0,
      minX: 0, minY: 0, maxX: 0, maxY: 0, flip: ''
    };
    var lastWorldMvp = null;

    function listen(target, name, fn, opts) {
      target.addEventListener(name, fn, opts);
      listeners.push([target, name, fn, opts]);
    }
    function syncOverlayRect() {
      if (!overlay || !canvas) return;
      overlay.style.left = (canvas.offsetLeft || 0) + 'px';
      overlay.style.top = (canvas.offsetTop || 0) + 'px';
      overlay.style.width = (canvas.clientWidth || canvas.width || 640) + 'px';
      overlay.style.height = (canvas.clientHeight || canvas.height || 360) + 'px';
    }
    function sizeCanvas(target) {
      if (!target) return;
      var w = Math.max(1, Math.round(finite(canvas.clientWidth, 0)) || Math.round(finite(canvas.width, 640)) || 640);
      var h = Math.max(1, Math.round(finite(canvas.clientHeight, 0)) || Math.round(finite(canvas.height, 360)) || 360);
      if ((canvas.classList && canvas.classList.contains('sim-canvas-el') || canvas.dataset && canvas.dataset.fullscreen === '1') &&
          canvas.clientWidth && canvas.clientHeight) {
        var ratio = Math.min(state.frame.playing ? 1.25 : 2, Math.sqrt(2400000 / (w * h)));
        w = Math.max(1, Math.round(w * ratio));
        h = Math.max(1, Math.round(h * ratio));
      }
      if (target.width !== w || target.height !== h) { target.width = w; target.height = h; }
    }
    function ensureOverlay() {
      if (overlay || !canvas) return overlay;
      overlay = document.createElement('canvas');
      overlay.style.position = 'absolute';
      overlay.style.zIndex = '5';
      overlay.style.pointerEvents = 'none';
      var parent = canvas.parentNode;
      if (parent) {
        if (parent.nodeType === 1 && global.getComputedStyle && getComputedStyle(parent).position === 'static') {
          parent.style.position = 'relative';
        }
        parent.appendChild(overlay);
      }
      syncOverlayRect();
      return overlay;
    }
    function useFallback() {
      clearDetail();
      if (state.mode === 'canvas2d') return;
      state.mode = 'canvas2d';
      if (glUsed) ensureOverlay();
    }
    function targetCanvas() {
      if (state.mode === 'canvas2d' && glUsed && overlay) { syncOverlayRect(); return overlay; }
      return canvas;
    }

    function destroyCacheBuffers(cache) {
      if (gl && cache && cache.strips) {
        cache.strips.forEach(function (st) {
          st.partBatches.forEach(function (b) { try { gl.deleteBuffer(b.vbo); } catch (e) {} });
          st.scrapBatches.forEach(function (b) { try { gl.deleteBuffer(b.vbo); } catch (e) {} });
        });
      }
      if (cache) {
        cache.strips = [];
        cache.kernel = null;
        cache.geomVer = -1;
      }
    }
    function cancelDetailTimer() {
      if (detail.timer !== null) {
        clearTimeout(detail.timer);
        detail.timer = null;
      }
    }
    function clearDetail() {
      cancelDetailTimer();
      destroyCacheBuffers(detailCache);
      detail.active = false;
      detail.kernel = null;
      detail.sourceKernel = null;
      detail.sourceGeomVer = -1;
      detail.key = '';
      detail.cellMm = 0;
    }
    function clearStripGpuBuffers() {
      destroyCacheBuffers(stripCache);
      clearDetail();
    }

    function initGL() {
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
          initError = '';
          state.mode = 'webgl';
          buffers.maxVertexAttribs = Math.min(8, gl.getParameter(gl.MAX_VERTEX_ATTRIBS) || 8);
          if (overlay && overlay.parentNode) {
            overlay.parentNode.removeChild(overlay);
            overlay = null;
          }
        }
      } else {
        initError = 'WebGL context unavailable; using Canvas2D fallback';
        useFallback();
      }
    }

    try {
      initGL();
      if (canvas) {
        listen(canvas, 'webglcontextlost', function (e) {
          if (e && e.preventDefault) e.preventDefault();
          gl = null; solidProg = null; lineProg = null;
          buffers = Object.create(null);
          stripCache.strips = [];
          stripCache.kernel = null;
          stripCache.geomVer = -1;
          detailCache.strips = [];
          detailCache.kernel = null;
          detailCache.geomVer = -1;
          detail.active = false;
          detail.kernel = null;
          cancelDetailTimer();
          initError = 'WebGL context lost';
          useFallback();
        });
        listen(canvas, 'webglcontextrestored', function () {
          buffers = Object.create(null);
          stripCache.strips = [];
          stripCache.kernel = null;
          stripCache.geomVer = -1;
          detailCache.strips = [];
          detailCache.kernel = null;
          detailCache.geomVer = -1;
          detail.active = false;
          detail.kernel = null;
          try { initGL(); } catch (err) { gl = null; useFallback(); }
          renderFrame(state.frame);
        });
      }
    } catch (err) {
      gl = null;
      initError = 'Renderer init failed: ' + (err && err.message ? err.message : String(err));
      useFallback();
    }

    // Fit all eight stock corners with an orthographic camera.
    function camera(zScale) {
      var k = state.kernel || {};
      var bw = k.widthMm || 450, bl = k.lengthMm || 320, th = (k.thicknessMm || 18) * zScale;
      var cp = Math.cos(state.pitch), sp = Math.sin(state.pitch);
      var cy = Math.cos(state.yaw), sy = Math.sin(state.yaw);
      var spanX = Math.abs(bw * cy) + Math.abs(bl * sy);
      var spanY = Math.abs(sp) * (Math.abs(bw * sy) + Math.abs(bl * cy)) + Math.abs(cp) * th;
      var aspect = canvas.width / Math.max(1, canvas.height);
      var halfH = Math.max(spanX / aspect, spanY, 1) * .56 / state.zoom;
      var radius = Math.hypot(bw, bl, th) + 1500;
      var target = [bw / 2 + state.panX, bl / 2 + state.panY, -th * .5];
      var dir = [cp * sy, -cp * cy, sp];
      var eye = target.map(function (v, i) { return v + radius * dir[i]; });
      var projection = new Float32Array([
        1 / (aspect * halfH), 0, 0, 0,  0, 1 / halfH, 0, 0,
        0, 0, -1 / (radius * 2), 0,     0, 0, -.5, 1
      ]);
      state.unitsPerPixel = 2 * halfH / canvas.height;
      var mat = MATERIALS[String(k.material || 'plywood_hpl')] || MATERIALS.plywood_hpl;
      gl.useProgram(solidProg);
      gl.uniform3fv(gl.getUniformLocation(solidProg, 'uView'), dir);
      gl.uniform1f(gl.getUniformLocation(solidProg, 'uThickness'), th / zScale);
      gl.uniform1f(gl.getUniformLocation(solidProg, 'uPixels'), zScale / state.unitsPerPixel);
      gl.uniform1f(gl.getUniformLocation(solidProg, 'uPly'), k.material === 'plywood_hpl' ? 1 : 0);
      gl.uniform1f(gl.getUniformLocation(solidProg, 'uMatKind'), mat.kind);
      var matrix = mat4Mul(projection, mat4LookAt(eye, target, [0, 0, 1]));
      for (var i = 8; i < 12; i++) matrix[i] *= zScale;
      return matrix;
    }

    function ensureSharedIndices() {
      if (buffers.stockIndex) return;
      var indices = new Uint16Array(MAX_QUADS_PER_BATCH * 6);
      for (var q = 0; q < MAX_QUADS_PER_BATCH; q++) {
        var a = q * 4, i = q * 6;
        indices[i] = a; indices[i + 1] = a + 1; indices[i + 2] = a + 2;
        indices[i + 3] = a; indices[i + 4] = a + 2; indices[i + 5] = a + 3;
      }
      var b = gl.createBuffer();
      buffers.stockIndex = b;
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, b);
      gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, indices, gl.STATIC_DRAW);
    }

    function buildBatchCollector(targetBatches) {
      var used = 0;
      var maxUsed = MAX_QUADS_PER_BATCH * 4 * VERTEX_FLOATS;
      var local = new Float32Array(Math.min(maxUsed, 4096 * 4 * VERTEX_FLOATS));
      function ensureCap() {
        if (used + 4 * VERTEX_FLOATS <= local.length) return;
        var nextLen = Math.min(maxUsed, local.length * 2);
        var grown = new Float32Array(nextLen);
        grown.set(local.subarray(0, used));
        local = grown;
      }
      function flush() {
        if (!used) return;
        var vbo = gl.createBuffer();
        gl.bindBuffer(gl.ARRAY_BUFFER, vbo);
        gl.bufferData(gl.ARRAY_BUFFER, local.subarray(0, used), gl.STATIC_DRAW);
        targetBatches.push({ vbo: vbo, quadCount: used / (4 * VERTEX_FLOATS) });
        used = 0;
      }
      function vertex(x, y, z, nx, ny, nz, col, ao, flip) {
        local[used++] = x; local[used++] = y; local[used++] = z;
        local[used++] = flip === 'x' ? -nx : nx;
        local[used++] = flip === 'y' ? -ny : ny;
        local[used++] = nz;
        local[used++] = col[0]; local[used++] = col[1]; local[used++] = col[2];
        local[used++] = ao;
      }
      function quad(x0, y0, z0, x1, y1, z1, x2, y2, z2, x3, y3, z3, nx, ny, nz, col, ao0, ao1, flip) {
        ensureCap();
        vertex(x0, y0, z0, nx, ny, nz, col, ao0, flip);
        vertex(x1, y1, z1, nx, ny, nz, col, ao0, flip);
        vertex(x2, y2, z2, nx, ny, nz, col, ao1, flip);
        vertex(x3, y3, z3, nx, ny, nz, col, ao1, flip);
        if (used >= maxUsed) flush();
      }
      function quadEx(p0, p1, p2, p3, n0, n1, n2, n3, col, ao0, ao1, flip) {
        ensureCap();
        vertex(p0[0], p0[1], p0[2], n0[0], n0[1], n0[2], col, ao0, flip);
        vertex(p1[0], p1[1], p1[2], n1[0], n1[1], n1[2], col, ao0, flip);
        vertex(p2[0], p2[1], p2[2], n2[0], n2[1], n2[2], col, ao1, flip);
        vertex(p3[0], p3[1], p3[2], n3[0], n3[1], n3[2], col, ao1, flip);
        if (used >= maxUsed) flush();
      }
      return { quad: quad, quadEx: quadEx, flush: flush };
    }

    function syncStockStrips(k, mat, flip, targetCache, isDetail) {
      var cache = targetCache || stripCache;
      var w = k.gridW, h = k.gridH;
      var baseOx = isDetail && state.kernel ? finite(state.kernel.originX, 0) : 0;
      var baseOy = isDetail && state.kernel ? finite(state.kernel.originY, 0) : 0;
      var ox = isDetail ? finite(k.originX, 0) - baseOx : 0;
      var oy = isDetail ? finite(k.originY, 0) - baseOy : 0;
      var sheetBw = isDetail && state.kernel ? state.kernel.widthMm : (isDetail ? finite(k.sheetWidthMm, k.widthMm) : k.widthMm);
      var sheetBl = isDetail && state.kernel ? state.kernel.lengthMm : (isDetail ? finite(k.sheetLengthMm, k.lengthMm) : k.lengthMm);
      var mask = !state.measuring && state.scrap.mask ? k.partMask : null;
      var geomVer = k.geometryVersion !== undefined ? k.geometryVersion : k.version;
      var numStrips = Math.ceil((h + 1) / STRIP_ROWS);
      var resetAll = cache.kernel !== k || cache.flip !== (flip || '') ||
        cache.measuring !== !!state.measuring || cache.maskRef !== mask ||
        cache.gw !== w || cache.gh !== h || cache.strips.length !== numStrips;

      if (resetAll) {
        if (cache.strips.length !== numStrips || cache.kernel !== k) {
          if (cache === stripCache) clearStripGpuBuffers();
          else destroyCacheBuffers(cache);
          for (var s = 0; s < numStrips; s++) {
            cache.strips.push({ partBatches: [], scrapBatches: [], dirty: true });
          }
        } else {
          cache.strips.forEach(function (st) { st.dirty = true; });
        }
        cache.kernel = k;
        cache.flip = flip || '';
        cache.measuring = !!state.measuring;
        cache.maskRef = mask;
        cache.gw = w;
        cache.gh = h;
        cache.geomVer = -1;
      }

      if (cache.geomVer !== geomVer) {
        var dirtyConsumed = !isDetail && typeof k.consumeDirty === 'function' ? k.consumeDirty() : null;
        var dirtyRect = dirtyConsumed || k.dirtyRect;
        var forceDirtyAll = dirtyConsumed ? dirtyConsumed.all : !!k.dirtyAll;
        if (!resetAll && !forceDirtyAll && dirtyRect && dirtyRect.maxY >= dirtyRect.minY) {
          var dy0 = Math.max(0, dirtyRect.minY - 1);
          var dy1 = Math.min(h, dirtyRect.maxY + 1);
          var s0 = Math.floor(dy0 / STRIP_ROWS);
          var s1 = Math.floor(dy1 / STRIP_ROWS);
          for (var si = s0; si <= s1; si++) cache.strips[si].dirty = true;
        } else {
          cache.strips.forEach(function (st) { st.dirty = true; });
        }
        cache.geomVer = geomVer;
      }

      var top = flip ? k.bottomDepths : k.topDepths;
      var bottom = flip ? k.topDepths : k.bottomDepths;
      var unit = depthUnit(k, top, bottom);
      var dx = k.cellW, dy = k.cellH, th = k.thicknessMm;
      var splitting = !!mask;
      var hasSdf = !!(k.topSdf && k.throughSdf);
      var tSdf = hasSdf ? (flip ? k.bottomSdf : k.topSdf) : null;
      var bSdf = hasSdf ? (flip ? k.topSdf : k.bottomSdf) : null;
      var thrSdf = hasSdf ? k.throughSdf : null;
      var tVDep = hasSdf ? (flip ? k.bottomVDepth : k.topVDepth) : null;
      var bVDep = hasSdf ? (flip ? k.topVDepth : k.bottomVDepth) : null;
      var tSlp = hasSdf ? (flip ? k.bottomSloped : k.topSloped) : null;
      var bSlp = hasSdf ? (flip ? k.topSloped : k.bottomSloped) : null;
      var pSdf = (hasSdf && splitting) ? k.partSdf : null;
      var sdfScaleInv = 1 / (k.sdfScale || 100);
      var vw = k.vw || (w + 1);
      var isDouble = !!(k.doubleSided && bSdf);
      var thUnits = Math.round((th - 0.05) * (k.depthScale || 100));

      function cellTop(cx, cy) {
        if (cx < 0 || cx >= w || cy < 0 || cy >= h) return -th;
        return -top[cy * w + cx] * unit;
      }
      function surfaceAo(cx, cy, hi) {
        if (state.measuring || !(hi < -0.05)) return 1.0;
        var n0 = cx > 0 ? cellTop(cx - 1, cy) : hi;
        var n1 = cx + 1 < w ? cellTop(cx + 1, cy) : hi;
        var n2 = cy > 0 ? cellTop(cx, cy - 1) : hi;
        var n3 = cy + 1 < h ? cellTop(cx, cy + 1) : hi;
        var stepUp = Math.max(0, n0 - hi, n1 - hi, n2 - hi, n3 - hi);
        return clamp(1.0 - 0.025 * Math.min(stepUp, 12), 0.72, 1.0);
      }
      function wallNormalLegacy(gx, gy, axNx, axNy) {
        if (state.measuring || gx <= 0 || gx >= w || gy <= 0 || gy >= h) return [axNx, axNy];
        var tl = cellTop(gx - 1, gy - 1), tc = cellTop(gx, gy - 1), tr = cellTop(gx + 1, gy - 1);
        var ml = cellTop(gx - 1, gy),                              mr = cellTop(gx + 1, gy);
        var bl = cellTop(gx - 1, gy + 1), bc = cellTop(gx, gy + 1), br = cellTop(gx + 1, gy + 1);
        var gradX = (tr + 2 * mr + br) - (tl + 2 * ml + bl);
        var gradY = (bl + 2 * bc + br) - (tl + 2 * tc + tr);
        var gLen = Math.hypot(gradX, gradY);
        if (gLen < 0.15) return [axNx, axNy];
        var gxN = gradX / gLen, gyN = gradY / gLen;
        if (gxN * axNx + gyN * axNy < 0) { gxN = -gxN; gyN = -gyN; }
        var bx = 0.35 * axNx + 0.65 * gxN;
        var by = 0.35 * axNy + 0.65 * gyN;
        var bLen = Math.hypot(bx, by) || 1;
        return [bx / bLen, by / bLen];
      }

      for (var stIdx = 0; stIdx < numStrips; stIdx++) {
        var strip = cache.strips[stIdx];
        if (!strip.dirty) continue;
        strip.partBatches.forEach(function (b) { try { gl.deleteBuffer(b.vbo); } catch (e) {} });
        strip.scrapBatches.forEach(function (b) { try { gl.deleteBuffer(b.vbo); } catch (e) {} });
        strip.partBatches = [];
        strip.scrapBatches = [];
        if (!isDetail) state.stripBuilds++;

        var partCol = buildBatchCollector(strip.partBatches);
        var scrapCol = splitting ? buildBatchCollector(strip.scrapBatches) : partCol;
        function colFor(group) { return (!splitting || group !== 0) ? partCol : scrapCol; }

        function emitSurface(group, x0, x1, y0, y1, z, nz, color, ao) {
          var pad = Math.min(state.unitsPerPixel * .02, dy * .01);
          var sx0 = ox + x0, sx1 = ox + x1, sy0 = oy + y0, sy1 = oy + y1;
          if (sy0 > 0) sy0 -= pad;
          if (sy1 < sheetBl) sy1 += pad;
          colFor(group).quad(sx0, sy0, z, sx1, sy0, z, sx1, sy1, z, sx0, sy1, z, 0, 0, nz, color, ao, ao, flip);
        }
        function emitWall(group, x0, y0, x1, y1, lo, hi, nx, ny) {
          if (hi <= lo) return;
          var gxSample = Math.floor(((x0 + x1) * 0.5) / dx);
          var gySample = Math.floor(((y0 + y1) * 0.5) / dy);
          var wn = wallNormalLegacy(gxSample, gySample, nx, ny);
          var aoBot = state.measuring ? 1.0 : (lo > -th + 0.05 ? 0.80 : 0.90);
          var aoTop = state.measuring ? 1.0 : 0.98;
          colFor(group).quad(ox + x0, oy + y0, lo, ox + x1, oy + y1, lo, ox + x1, oy + y1, hi, ox + x0, oy + y0, hi, wn[0], wn[1], 0, mat.wall, aoBot, aoTop, flip);
        }
        function emitBoundary(groupCur, groupOther, x0, y0, x1, y1, lo, hi, prevLo, prevHi, nx, ny) {
          if (splitting && groupCur >= 0 && groupOther >= 0 && groupCur !== groupOther) {
            emitWall(groupOther, x0, y0, x1, y1, prevLo, prevHi, nx, ny);
            emitWall(groupCur, x0, y0, x1, y1, lo, hi, -nx, -ny);
            return;
          }
          var targetGroup = groupCur >= 0 ? groupCur : groupOther;
          if (prevHi <= lo || hi <= prevLo) {
            emitWall(targetGroup, x0, y0, x1, y1, prevLo, prevHi, nx, ny);
            emitWall(targetGroup, x0, y0, x1, y1, lo, hi, -nx, -ny);
          } else {
            emitWall(targetGroup, x0, y0, x1, y1, hi, prevHi, nx, ny);
            emitWall(targetGroup, x0, y0, x1, y1, prevLo, lo, nx, ny);
            emitWall(targetGroup, x0, y0, x1, y1, prevHi, hi, -nx, -ny);
            emitWall(targetGroup, x0, y0, x1, y1, lo, prevLo, -nx, -ny);
          }
        }

        var yStart = stIdx * STRIP_ROWS;

        if (!hasSdf) {
          var yEndLegacy = Math.min(h, yStart + STRIP_ROWS - 1);
          for (var y = yStart; y <= yEndLegacy; y++) {
            var leftLo = 0, leftHi = 0, leftGroup = -1, y0 = y * dy, y1 = y0 + dy;
            for (var x = 0; x < w;) {
              var id = y * w + x, prev = id - w;
              var t = y < h ? top[id] : 0, b = bottom && y < h ? bottom[id] : 0;
              var pt = y ? top[prev] : 0, pb = bottom && y ? bottom[prev] : 0;
              var curG = (y < h && splitting) ? (mask[id] ? 1 : 0) : 1;
              var prevG = (y > 0 && splitting) ? (mask[prev] ? 1 : 0) : 1;
              var end = x + 1;
              while (end < w) {
                var off = end - x;
                if (y < h && (top[id + off] !== t || (bottom && bottom[id + off] !== b))) break;
                if (y && (top[prev + off] !== pt || (bottom && bottom[prev + off] !== pb))) break;
                if (splitting) {
                  var nextCurG = y < h ? (mask[id + off] ? 1 : 0) : 1;
                  var nextPrevG = y ? (mask[prev + off] ? 1 : 0) : 1;
                  if (nextCurG !== curG || nextPrevG !== prevG) break;
                }
                end++;
              }
              var x0 = x * dx, x1 = end * dx;
              var lo = b * unit - th, hi = -t * unit, prevLo = pb * unit - th, prevHi = -pt * unit;
              if (y === h || hi - lo <= 0.05) { lo = hi = 0; curG = -1; }
              if (!y || prevHi - prevLo <= 0.05) { prevLo = prevHi = 0; prevG = -1; }
              if (hi > lo) {
                var color = t ? mat.cut : mat.top;
                if (state.measuring) color = (flip || state.frame.side === 'bottom') ? mapColor(b, t) : mapColor(t, b);
                var midX = Math.floor((x + end - 1) * 0.5);
                var sAo = surfaceAo(midX, y, hi);
                emitSurface(curG, x0, x1, y0, y1, hi, 1, color, sAo);
                if (!state.measuring) emitSurface(curG, x0, x1, y0, y1, lo, -1, b ? mat.cut : mat.top, 1.0);
              }
              if (lo !== leftLo || hi !== leftHi || (splitting && curG !== leftGroup)) {
                emitBoundary(curG, leftGroup, x0, y0, x0, y1, lo, hi, leftLo, leftHi, 1, 0);
              }
              if (lo !== prevLo || hi !== prevHi || (splitting && curG !== prevG)) {
                emitBoundary(curG, prevG, x0, y0, x1, y0, lo, hi, prevLo, prevHi, 0, 1);
              }
              leftLo = lo; leftHi = hi; leftGroup = curG;
              x = end;
            }
            if (leftHi > leftLo) emitWall(leftGroup, w * dx, y0, w * dx, y1, leftLo, leftHi, 1, 0);
          }
          partCol.flush();
          if (splitting) scrapCol.flush();
          strip.dirty = false;
          continue;
        }

        // Sub-cell Marching Squares path using signed distance fields.
        function cellCorners(cx, cy) {
          var i00 = cy * vw + cx;
          return [i00, i00 + 1, i00 + vw + 1, i00 + vw];
        }
        function effectiveThrough(c, tF, bF) {
          var eF = [thrSdf[c[0]], thrSdf[c[1]], thrSdf[c[2]], thrSdf[c[3]]];
          if (isDouble && tVDep && bVDep) {
            var anyComb = (tVDep[c[0]] + bVDep[c[0]] >= thUnits) || (tVDep[c[1]] + bVDep[c[1]] >= thUnits) ||
                          (tVDep[c[2]] + bVDep[c[2]] >= thUnits) || (tVDep[c[3]] + bVDep[c[3]] >= thUnits);
            if (anyComb) {
              for (var ci = 0; ci < 4; ci++) {
                var vi = c[ci];
                var comb = Math.max(tF[ci], bF[ci]);
                if (comb < eF[ci] && (tVDep[vi] + bVDep[vi] >= thUnits || comb > 0)) {
                  eF[ci] = comb;
                }
              }
            }
          }
          return eF;
        }
        function cellHasSloped(c, f, slpArr) {
          if (!slpArr) return false;
          return (f[0] <= 0 && slpArr[c[0]]) || (f[1] <= 0 && slpArr[c[1]]) ||
                 (f[2] <= 0 && slpArr[c[2]]) || (f[3] <= 0 && slpArr[c[3]]);
        }
        function cellFlatCutDepth(cx, cy, c, f, eF, vDepArr, slpArr, fallbackArr) {
          var id = cy * w + cx;
          var fd = fallbackArr ? fallbackArr[id] * unit : 0;
          if (fd > 0 && fd < th - 0.05) return fd;
          var bestSolid = 0, bestAny = 0;
          for (var ci = 0; ci < 4; ci++) {
            if (f[ci] > 0 || (slpArr && slpArr[c[ci]])) continue;
            var vd = vDepArr[c[ci]] * unit;
            if (eF[ci] > 0 && vd > bestSolid) bestSolid = vd;
            if (vd > bestAny) bestAny = vd;
          }
          var d = bestSolid > 0 ? bestSolid : bestAny;
          if (d >= th - 0.05 && fd > 0 && fd < th - 0.05) d = fd;
          return clamp(d || fd || 0.2, 0.05, th);
        }
        function slopedParams(c, f, vDepArr, slpArr) {
          var maxNeg = 0, maxDep = 0;
          for (var ci = 0; ci < 4; ci++) {
            if (f[ci] <= 0 && slpArr && slpArr[c[ci]]) {
              var negMm = -f[ci] * sdfScaleInv;
              var depMm = vDepArr[c[ci]] * unit;
              if (negMm > maxNeg) maxNeg = negMm;
              if (depMm > maxDep) maxDep = depMm;
            }
          }
          return maxNeg > 1e-4 ? (maxDep / maxNeg) : 0;
        }
        function smoothWallNormal(u, v, f, segNx, segNy) {
          if (state.measuring) return [segNx, segNy];
          var g = gradBilerp(f, u, v, dx, dy);
          var glen = Math.hypot(g[0], g[1]);
          if (glen < 1e-3) return [segNx, segNy];
          var nx = -g[0] / glen, ny = -g[1] / glen;
          var dot = nx * segNx + ny * segNy;
          if (dot <= 0.72) return [segNx, segNy];
          var bx = 0.22 * segNx + 0.78 * nx;
          var by = 0.22 * segNy + 0.78 * ny;
          var blen = Math.hypot(bx, by) || 1;
          return [bx / blen, by / blen];
        }
        function emitSubCellFlatPolys(group, polys, x0, y0, z, nz, color, ao) {
          var targetCol = colFor(group);
          for (var pi = 0; pi < polys.length; pi++) {
            var poly = polys[pi], n = poly.length;
            if (n < 3) continue;
            var p0x = ox + x0 + poly[0][0] * dx, p0y = oy + y0 + poly[0][1] * dy;
            for (var kIdx = 1; kIdx + 1 < n; kIdx += 2) {
              var i1 = kIdx, i2 = kIdx + 1, i3 = Math.min(kIdx + 2, n - 1);
              targetCol.quad(
                p0x, p0y, z,
                ox + x0 + poly[i1][0] * dx, oy + y0 + poly[i1][1] * dy, z,
                ox + x0 + poly[i2][0] * dx, oy + y0 + poly[i2][1] * dy, z,
                ox + x0 + poly[i3][0] * dx, oy + y0 + poly[i3][1] * dy, z,
                0, 0, nz, color, ao, ao, flip
              );
            }
          }
        }
        function emitSubCellSlopedPolys(group, polys, x0, y0, f, slopeK, isBot, color, ao) {
          var targetCol = colFor(group);
          var zSign = isBot ? 1 : -1;
          var zBase = isBot ? -th : 0;
          var nzDir = isBot ? -1 : 1;
          function ptData(uv) {
            var val = evalBilerp(f, uv[0], uv[1]);
            var d = clamp((-Math.min(0, val) * sdfScaleInv) * slopeK, 0, th);
            var zVal = zBase + zSign * d;
            var nrm = [0, 0, nzDir];
            if (slopeK > 0) {
              var g = gradBilerp(f, uv[0], uv[1], dx, dy);
              var dzx = -zSign * g[0] * sdfScaleInv * slopeK;
              var dzy = -zSign * g[1] * sdfScaleInv * slopeK;
              var nl = Math.hypot(dzx, dzy, nzDir) || 1;
              nrm = [-dzx / nl, -dzy / nl, nzDir / nl];
            }
            return { p: [ox + x0 + uv[0] * dx, oy + y0 + uv[1] * dy, zVal], n: nrm };
          }
          for (var pi = 0; pi < polys.length; pi++) {
            var poly = polys[pi], n = poly.length;
            if (n < 3) continue;
            var d0 = ptData(poly[0]);
            for (var kIdx = 1; kIdx + 1 < n; kIdx += 2) {
              var d1 = ptData(poly[kIdx]), d2 = ptData(poly[kIdx + 1]), d3 = ptData(poly[Math.min(kIdx + 2, n - 1)]);
              targetCol.quadEx(d0.p, d1.p, d2.p, d3.p, d0.n, d1.n, d2.n, d3.n, color, ao, ao, flip);
            }
          }
        }
        function emitSmoothWallSeg(group, pA, pB, x0, y0, zLo, zHi, fGrad, outwardSign, fixedNx, fixedNy) {
          if (zHi <= zLo + 1e-4) return;
          var wx0 = pA[0] * dx, wy0 = pA[1] * dy;
          var wx1 = pB[0] * dx, wy1 = pB[1] * dy;
          var wdx = wx1 - wx0, wdy = wy1 - wy0;
          var wlen = Math.hypot(wdx, wdy);
          if (wlen < 1e-5) return;
          var segNx = fixedNx !== undefined ? fixedNx : (outwardSign * wdy / wlen);
          var segNy = fixedNy !== undefined ? fixedNy : (-outwardSign * wdx / wlen);
          var nA = fGrad ? smoothWallNormal(pA[0], pA[1], fGrad, segNx, segNy) : [segNx, segNy];
          var nB = fGrad ? smoothWallNormal(pB[0], pB[1], fGrad, segNx, segNy) : [segNx, segNy];
          if (fixedNx === undefined && outwardSign < 0 && fGrad) {
            var gA = gradBilerp(fGrad, pA[0], pA[1], dx, dy), lenA = Math.hypot(gA[0], gA[1]);
            if (lenA > 1e-3 && ((gA[0] / lenA) * segNx + (gA[1] / lenA) * segNy) > 0.72) {
              var rxA = 0.22 * segNx + 0.78 * (gA[0] / lenA), ryA = 0.22 * segNy + 0.78 * (gA[1] / lenA), lA = Math.hypot(rxA, ryA) || 1;
              nA = [rxA / lA, ryA / lA];
            } else nA = [segNx, segNy];
            var gB = gradBilerp(fGrad, pB[0], pB[1], dx, dy), lenB = Math.hypot(gB[0], gB[1]);
            if (lenB > 1e-3 && ((gB[0] / lenB) * segNx + (gB[1] / lenB) * segNy) > 0.72) {
              var rxB = 0.22 * segNx + 0.78 * (gB[0] / lenB), ryB = 0.22 * segNy + 0.78 * (gB[1] / lenB), lB = Math.hypot(rxB, ryB) || 1;
              nB = [rxB / lB, ryB / lB];
            } else nB = [segNx, segNy];
          }
          var aoBot = state.measuring ? 1.0 : (zLo > -th + 0.05 ? 0.78 : 0.90);
          var aoTop = state.measuring ? 1.0 : 0.98;
          colFor(group).quadEx(
            [ox + x0 + wx0, oy + y0 + wy0, zLo],
            [ox + x0 + wx1, oy + y0 + wy1, zLo],
            [ox + x0 + wx1, oy + y0 + wy1, zHi],
            [ox + x0 + wx0, oy + y0 + wy0, zHi],
            [nA[0], nA[1], 0], [nB[0], nB[1], 0], [nB[0], nB[1], 0], [nA[0], nA[1], 0],
            mat.wall, aoBot, aoTop, flip
          );
        }
        function emitBoundaryWallSegment(group, edge, x0, y0, tF, bF, topCutZ, topSlpK, botCutZ, botSlpK, fGrad, outSign, fixNx, fixNy) {
          var hasPartialTop = topSlpK > 0 || (-topCutZ < th - 0.08);
          var hasPartialBot = isDouble && (botSlpK > 0 || (botCutZ > -th + 0.08));
          function evalTopZ(uv) {
            if (topSlpK > 0) return -clamp((-Math.min(0, evalBilerp(tF, uv[0], uv[1])) * sdfScaleInv) * topSlpK, 0, th);
            return topCutZ;
          }
          function evalBotZ(uv) {
            if (!hasPartialBot) return -th;
            if (botSlpK > 0) return -th + clamp((-Math.min(0, evalBilerp(bF, uv[0], uv[1])) * sdfScaleInv) * botSlpK, 0, th);
            return evalBilerp(bF, uv[0], uv[1]) < -2 ? botCutZ : -th;
          }
          if (!hasPartialTop) {
            var midFull = [(edge[0][0] + edge[1][0]) * 0.5, (edge[0][1] + edge[1][1]) * 0.5];
            emitSmoothWallSeg(group, edge[0], edge[1], x0, y0, evalBotZ(midFull), 0, fGrad, outSign, fixNx, fixNy);
            return;
          }
          var tFShift = [tF[0] + 2, tF[1] + 2, tF[2] + 2, tF[3] + 2];
          var topPieces = splitSegByField(edge[0], edge[1], tFShift);
          var parts = [];
          if (topPieces.pos) parts.push({ seg: topPieces.pos, uncutTop: true });
          if (topPieces.neg) parts.push({ seg: topPieces.neg, uncutTop: false });
          for (var i = 0; i < parts.length; i++) {
            var seg = parts[i].seg, mid = [(seg[0][0] + seg[1][0]) * 0.5, (seg[0][1] + seg[1][1]) * 0.5];
            var zHi = parts[i].uncutTop ? 0 : evalTopZ(mid);
            var zLo = evalBotZ(mid);
            emitSmoothWallSeg(group, seg[0], seg[1], x0, y0, zLo, zHi, fGrad, outSign, fixNx, fixNy);
          }
        }
        function isCellUniformFlat(cx, cy, c, tF, bF, eF) {
          if (tSlp && (tSlp[c[0]] || tSlp[c[1]] || tSlp[c[2]] || tSlp[c[3]])) return -1;
          if (bSlp && (bSlp[c[0]] || bSlp[c[1]] || bSlp[c[2]] || bSlp[c[3]])) return -1;
          if (pSdf) {
            var ps = pSdf[c[0]] > 0;
            if ((pSdf[c[1]] > 0) !== ps || (pSdf[c[2]] > 0) !== ps || (pSdf[c[3]] > 0) !== ps) return -1;
          }
          if (eF[0] <= 0 && eF[1] <= 0 && eF[2] <= 0 && eF[3] <= 0) return 0; // pure void
          if (eF[0] > 0 && eF[1] > 0 && eF[2] > 0 && eF[3] > 0) {
            var topUncut = tF[0] > 0 && tF[1] > 0 && tF[2] > 0 && tF[3] > 0;
            var botUncut = !bSdf || (bF[0] > 0 && bF[1] > 0 && bF[2] > 0 && bF[3] > 0);
            if (topUncut && botUncut) return 1; // pure uncut solid
          }
          return -1;
        }
        function emitTransitionCell(cx, cy) {
          var x0 = cx * dx, y0 = cy * dy, id = cy * w + cx;
          var c = cellCorners(cx, cy);
          var tF = [tSdf[c[0]], tSdf[c[1]], tSdf[c[2]], tSdf[c[3]]];
          var bF = bSdf ? [bSdf[c[0]], bSdf[c[1]], bSdf[c[2]], bSdf[c[3]]] : [SDF_MAX, SDF_MAX, SDF_MAX, SDF_MAX];
          var eF = effectiveThrough(c, tF, bF);
          var isTopSlp = cellHasSloped(c, tF, tSlp);
          var isBotSlp = isDouble && cellHasSloped(c, bF, bSlp);
          var topD = cellFlatCutDepth(cx, cy, c, tF, eF, tVDep, tSlp, top);
          var botD = isDouble ? cellFlatCutDepth(cx, cy, c, bF, eF, bVDep, bSlp, bottom) : 0;
          var topSlpK = isTopSlp ? slopedParams(c, tF, tVDep, tSlp) : 0;
          var botSlpK = isBotSlp ? slopedParams(c, bF, bVDep, bSlp) : 0;
          var hasBottomMark = !!(bottom && bottom[id]);

          var pF = null;
          var groups, sepWalls = [];
          if (pSdf) {
            pF = [pSdf[c[0]], pSdf[c[1]], pSdf[c[2]], pSdf[c[3]]];
            var pCross = (pF[0] > 0) !== (pF[1] > 0) || (pF[0] > 0) !== (pF[2] > 0) || (pF[0] > 0) !== (pF[3] > 0);
            if (pCross) {
              var gSplit = splitPolys(UNIT_CELL_LIST, pF);
              groups = [];
              if (gSplit.pos.length) groups.push({ group: 1, polys: gSplit.pos });
              if (gSplit.neg.length) groups.push({ group: 0, polys: gSplit.neg });
              sepWalls = gSplit.walls;
            } else {
              groups = [{ group: pF[0] > 0 ? 1 : 0, polys: UNIT_CELL_LIST }];
            }
          } else {
            groups = [{ group: 1, polys: UNIT_CELL_LIST }];
          }

          for (var gi = 0; gi < groups.length; gi++) {
            var grp = groups[gi];
            var thrRes = splitPolys(grp.polys, eF);
            var solidPolys = thrRes.pos;
            if (!solidPolys.length && !thrRes.walls.length) continue;

            for (var wi = 0; wi < thrRes.walls.length; wi++) {
              emitBoundaryWallSegment(grp.group, thrRes.walls[wi], x0, y0, tF, bF, -topD, topSlpK, -th + botD, botSlpK, eF, 1);
            }
            if (!solidPolys.length) continue;

            var topRes = splitPolys(solidPolys, tF);
            if (topRes.pos.length) {
              var uncCol = state.measuring ? ((flip || state.frame.side === 'bottom') ? mapColor(hasBottomMark, 0) : mapColor(0, hasBottomMark)) : mat.top;
              emitSubCellFlatPolys(grp.group, topRes.pos, x0, y0, 0, 1, uncCol, 1.0);
            }
            if (topRes.neg.length) {
              var cutCol = state.measuring ? ((flip || state.frame.side === 'bottom') ? mapColor(hasBottomMark, 1) : mapColor(1, hasBottomMark)) : mat.cut;
              var cAo = surfaceAo(cx, cy, -topD);
              if (isTopSlp && topSlpK > 0) {
                emitSubCellSlopedPolys(grp.group, topRes.neg, x0, y0, tF, topSlpK, false, cutCol, cAo);
              } else {
                emitSubCellFlatPolys(grp.group, topRes.neg, x0, y0, -topD, 1, cutCol, cAo);
                for (var tw = 0; tw < topRes.walls.length; tw++) {
                  emitSmoothWallSeg(grp.group, topRes.walls[tw][0], topRes.walls[tw][1], x0, y0, -topD, 0, tF, 1);
                }
              }
            }

            if (!state.measuring) {
              if (!isDouble) {
                emitSubCellFlatPolys(grp.group, solidPolys, x0, y0, -th, -1, mat.top, 1.0);
              } else {
                var botRes = splitPolys(solidPolys, bF);
                if (botRes.pos.length) emitSubCellFlatPolys(grp.group, botRes.pos, x0, y0, -th, -1, mat.top, 1.0);
                if (botRes.neg.length) {
                  if (isBotSlp && botSlpK > 0) {
                    emitSubCellSlopedPolys(grp.group, botRes.neg, x0, y0, bF, botSlpK, true, mat.cut, 1.0);
                  } else {
                    emitSubCellFlatPolys(grp.group, botRes.neg, x0, y0, -th + botD, -1, mat.cut, 1.0);
                    for (var bwIdx = 0; bwIdx < botRes.walls.length; bwIdx++) {
                      emitSmoothWallSeg(grp.group, botRes.walls[bwIdx][0], botRes.walls[bwIdx][1], x0, y0, -th, -th + botD, bF, 1);
                    }
                  }
                }
              }
            }

            // Outer sheet perimeter walls on boundary cells (clipped to active group when split).
            var clipGrp = function (seg) {
              return seg && pF ? clipSegToField(seg[0], seg[1], pF, grp.group === 1) : seg;
            };
            if (cx === 0) {
              var lSolid = clipGrp(clipSegToField([0, 1], [0, 0], eF, true));
              if (lSolid) emitBoundaryWallSegment(grp.group, lSolid, x0, y0, tF, bF, -topD, topSlpK, -th + botD, botSlpK, null, 1, -1, 0);
            }
            if (cx === w - 1) {
              var rSolid = clipGrp(clipSegToField([1, 0], [1, 1], eF, true));
              if (rSolid) emitBoundaryWallSegment(grp.group, rSolid, x0, y0, tF, bF, -topD, topSlpK, -th + botD, botSlpK, null, 1, 1, 0);
            }
            if (cy === 0) {
              var bSolid = clipGrp(clipSegToField([0, 0], [1, 0], eF, true));
              if (bSolid) emitBoundaryWallSegment(grp.group, bSolid, x0, y0, tF, bF, -topD, topSlpK, -th + botD, botSlpK, null, 1, 0, -1);
            }
            if (cy === h - 1) {
              var tSolid = clipGrp(clipSegToField([1, 1], [0, 1], eF, true));
              if (tSolid) emitBoundaryWallSegment(grp.group, tSolid, x0, y0, tF, bF, -topD, topSlpK, -th + botD, botSlpK, null, 1, 0, 1);
            }

            // Multi-depth pocket step walls between adjacent flat-cut cells.
            if (!isTopSlp && topRes.neg.length) {
              if (cx > 0) {
                var lc = cellCorners(cx - 1, cy);
                var ltF = [tSdf[lc[0]], tSdf[lc[1]], tSdf[lc[2]], tSdf[lc[3]]];
                var lbF = bSdf ? [bSdf[lc[0]], bSdf[lc[1]], bSdf[lc[2]], bSdf[lc[3]]] : [SDF_MAX, SDF_MAX, SDF_MAX, SDF_MAX];
                var leF = effectiveThrough(lc, ltF, lbF);
                if (!cellHasSloped(lc, ltF, tSlp)) {
                  var lDep = cellFlatCutDepth(cx - 1, cy, lc, ltF, leF, tVDep, tSlp, top);
                  if (Math.abs(lDep - topD) > 0.08 && (tF[0] <= 0 || tF[3] <= 0)) {
                    var stepL = clipSegToField([0, 0], [0, 1], eF, true);
                    if (stepL) stepL = clipSegToField(stepL[0], stepL[1], tF, false);
                    stepL = clipGrp(stepL);
                    if (stepL) {
                      var nxStepL = lDep < topD ? 1 : -1;
                      emitSmoothWallSeg(grp.group, stepL[0], stepL[1], x0, y0, -Math.max(lDep, topD), -Math.min(lDep, topD), null, 1, nxStepL, 0);
                    }
                  }
                }
              }
              if (cy > 0) {
                var dc = cellCorners(cx, cy - 1);
                var dtF = [tSdf[dc[0]], tSdf[dc[1]], tSdf[dc[2]], tSdf[dc[3]]];
                var dbF = bSdf ? [bSdf[dc[0]], bSdf[dc[1]], bSdf[dc[2]], bSdf[dc[3]]] : [SDF_MAX, SDF_MAX, SDF_MAX, SDF_MAX];
                var deF = effectiveThrough(dc, dtF, dbF);
                if (!cellHasSloped(dc, dtF, tSlp)) {
                  var dDep = cellFlatCutDepth(cx, cy - 1, dc, dtF, deF, tVDep, tSlp, top);
                  if (Math.abs(dDep - topD) > 0.08 && (tF[0] <= 0 || tF[1] <= 0)) {
                    var stepB = clipSegToField([0, 0], [1, 0], eF, true);
                    if (stepB) stepB = clipSegToField(stepB[0], stepB[1], tF, false);
                    stepB = clipGrp(stepB);
                    if (stepB) {
                      var nyStepB = dDep < topD ? 1 : -1;
                      emitSmoothWallSeg(grp.group, stepB[0], stepB[1], x0, y0, -Math.max(dDep, topD), -Math.min(dDep, topD), null, 1, 0, nyStepB);
                    }
                  }
                }
              }
            }
          }

          // Part vs Scrap separation walls along partSdf = 0 inside remaining solid material.
          for (var sw = 0; sw < sepWalls.length; sw++) {
            var segClip = clipSegToField(sepWalls[sw][0], sepWalls[sw][1], eF, true);
            if (!segClip) continue;
            emitBoundaryWallSegment(1, segClip, x0, y0, tF, bF, -topD, topSlpK, -th + botD, botSlpK, pF, 1);
            emitBoundaryWallSegment(0, segClip, x0, y0, tF, bF, -topD, topSlpK, -th + botD, botSlpK, pF, -1);
          }
        }

        var yEndSdf = Math.min(h - 1, yStart + STRIP_ROWS - 1);
        for (var sy = yStart; sy <= yEndSdf; sy++) {
          var sy0 = sy * dy, sy1 = sy0 + dy;
          for (var sx = 0; sx < w;) {
            var sc = cellCorners(sx, sy);
            var stF = [tSdf[sc[0]], tSdf[sc[1]], tSdf[sc[2]], tSdf[sc[3]]];
            var sbF = bSdf ? [bSdf[sc[0]], bSdf[sc[1]], bSdf[sc[2]], bSdf[sc[3]]] : [SDF_MAX, SDF_MAX, SDF_MAX, SDF_MAX];
            var seF = effectiveThrough(sc, stF, sbF);
            var uKind = isCellUniformFlat(sx, sy, sc, stF, sbF, seF);
            if (uKind < 0) {
              emitTransitionCell(sx, sy);
              sx++;
              continue;
            }
            var curGroup = (splitting && pSdf) ? (pSdf[sc[0]] > 0 ? 1 : 0) : 1;
            var sEnd = sx + 1;
            while (sEnd < w) {
              var nc = cellCorners(sEnd, sy);
              var ntF = [tSdf[nc[0]], tSdf[nc[1]], tSdf[nc[2]], tSdf[nc[3]]];
              var nbF = bSdf ? [bSdf[nc[0]], bSdf[nc[1]], bSdf[nc[2]], bSdf[nc[3]]] : [SDF_MAX, SDF_MAX, SDF_MAX, SDF_MAX];
              var neF = effectiveThrough(nc, ntF, nbF);
              var nKind = isCellUniformFlat(sEnd, sy, nc, ntF, nbF, neF);
              if (nKind !== uKind) break;
              if (splitting && pSdf && ((pSdf[nc[0]] > 0 ? 1 : 0) !== curGroup)) break;
              sEnd++;
            }
            if (uKind === 1) {
              var rx0 = sx * dx, rx1 = sEnd * dx;
              var uTopCol = state.measuring ? ((flip || state.frame.side === 'bottom') ? mapColor(0, 0) : mapColor(0, 0)) : mat.top;
              emitSurface(curGroup, rx0, rx1, sy0, sy1, 0, 1, uTopCol, 1.0);
              if (!state.measuring) emitSurface(curGroup, rx0, rx1, sy0, sy1, -th, -1, mat.top, 1.0);
              if (sy === 0) emitWall(curGroup, rx0, sy0, rx1, sy0, -th, 0, 0, -1);
              if (sy === h - 1) emitWall(curGroup, rx1, sy1, rx0, sy1, -th, 0, 0, 1);
              if (sx === 0) emitWall(curGroup, rx0, sy1, rx0, sy0, -th, 0, -1, 0);
              if (sEnd === w) emitWall(curGroup, rx1, sy0, rx1, sy1, -th, 0, 1, 0);
            }
            sx = sEnd;
          }
        }

        partCol.flush();
        if (splitting) scrapCol.flush();
        strip.dirty = false;
      }
    }

    function worldBoundsForView(worldMvp, k) {
      if (!worldMvp || !k || !canvas) return null;
      var det = worldMvp[0] * worldMvp[5] - worldMvp[1] * worldMvp[4];
      if (Math.abs(det) < 1e-8) return null;
      var bw = k.widthMm || 1220, bl = k.lengthMm || 2440, th = k.thicknessMm || 18;
      var minX = Infinity, maxX = -Infinity, minY = Infinity, maxY = -Infinity;
      var zs = [0, -th];
      var corners = [[-1, -1], [1, -1], [1, 1], [-1, 1]];
      for (var zi = 0; zi < 2; zi++) {
        var z = zs[zi];
        for (var ci = 0; ci < 4; ci++) {
          var ru = corners[ci][0] - worldMvp[12] - worldMvp[8] * z;
          var rv = corners[ci][1] - worldMvp[13] - worldMvp[9] * z;
          var wx = (worldMvp[5] * ru - worldMvp[4] * rv) / det;
          var wy = (worldMvp[0] * rv - worldMvp[1] * ru) / det;
          if (wx < minX) minX = wx;
          if (wx > maxX) maxX = wx;
          if (wy < minY) minY = wy;
          if (wy > maxY) maxY = wy;
        }
      }
      var padX = (maxX - minX) * 0.06 + 6;
      var padY = (maxY - minY) * 0.06 + 6;
      return {
        visMinX: clamp(minX, 0, bw), visMaxX: clamp(maxX, 0, bw),
        visMinY: clamp(minY, 0, bl), visMaxY: clamp(maxY, 0, bl),
        padMinX: clamp(minX - padX, 0, bw), padMaxX: clamp(maxX + padX, 0, bw),
        padMinY: clamp(minY - padY, 0, bl), padMaxY: clamp(maxY + padY, 0, bl)
      };
    }

    function rebuildDetail(frame, bounds, flip) {
      var k = state.kernel;
      if (!k || !gl || !bounds || typeof global.SketSimKernel?.createKernel !== 'function') return;
      var visW = bounds.padMaxX - bounds.padMinX;
      var visH = bounds.padMaxY - bounds.padMinY;
      if (visW < 5 || visH < 5) return;
      var achievableCell = Math.max(0.25, visW / DETAIL_MAX_GRID, visH / DETAIL_MAX_GRID);
      if (achievableCell >= Math.max(k.cellW, k.cellH) * 0.72) return;

      var seek = typeof k.getSeekState === 'function' ? k.getSeekState() : { index: k.totalSegments - 1, frac: 1 };
      var rawIdx = frame.currentSegIndex !== undefined
        ? (finite(frame.currentSegIndex, seek.index) | 0)
        : seek.index;
      var activeIdx = rawIdx < 0 ? -1 : Math.min(rawIdx, k.totalSegments - 1);
      var frac = frame.fraction !== undefined
        ? clamp(finite(frame.fraction, 1), 0, 1)
        : (activeIdx === seek.index && seek.index >= 0 ? seek.frac : 1);

      var baseOx = finite(k.originX, 0), baseOy = finite(k.originY, 0);
      var sheetPadMinX = baseOx + bounds.padMinX, sheetPadMaxX = baseOx + bounds.padMaxX;
      var sheetPadMinY = baseOy + bounds.padMinY, sheetPadMaxY = baseOy + bounds.padMaxY;

      var segsIn = [];
      if (k.totalSegments > 0 && activeIdx >= 0) {
        var allSegs = k.segments;
        for (var i = 0; i <= activeIdx && i < allSegs.length; i++) {
          var s = allSegs[i];
          if (!s || s.moveKind === 'rapid' || s.moveKind === 'g0') continue;
          var x0 = s.from[0], y0 = s.from[1], z0 = s.from[2];
          var x1 = s.to[0], y1 = s.to[1], z1 = s.to[2];
          if (i === activeIdx && frac < 1) {
            if (!(frac > 0)) continue;
            x1 = x0 + (x1 - x0) * frac;
            y1 = y0 + (y1 - y0) * frac;
            z1 = z0 + (z1 - z0) * frac;
          }
          var toolDiaPad = 4;
          if (s.tool) {
            var ttPad = String(s.tool.tool_type || s.tool.type || s.tool.kind || '').toLowerCase().replace(/[\s-]+/g, '_');
            if (ttPad === 'tapered_ball' || ttPad === 'taperedball') {
              toolDiaPad = Math.max(s.tool.diameter_mm || 0, s.tool.shank_diameter_mm || 0) * 0.6 || 4;
            } else if (s.tool.diameter_mm) {
              toolDiaPad = s.tool.diameter_mm * 0.6;
            }
          }
          var rPad = toolDiaPad + achievableCell * 3;
          if (Math.max(x0, x1) + rPad < sheetPadMinX || Math.min(x0, x1) - rPad > sheetPadMaxX ||
              Math.max(y0, y1) + rPad < sheetPadMinY || Math.min(y0, y1) - rPad > sheetPadMaxY) {
            continue;
          }
          segsIn.push({
            from: [x0, y0, z0],
            to: [x1, y1, z1],
            move_kind: s.moveKind,
            side: s.side,
            tool: s.tool
          });
        }
      }

      var dk = global.SketSimKernel.createKernel({
        widthMm: visW,
        lengthMm: visH,
        thicknessMm: k.thicknessMm,
        originX: sheetPadMinX,
        originY: sheetPadMinY,
        sheetWidthMm: k.sheetWidthMm || k.widthMm,
        sheetLengthMm: k.sheetLengthMm || k.lengthMm,
        cellMm: achievableCell,
        maxW: DETAIL_MAX_GRID,
        maxH: DETAIL_MAX_GRID,
        disableKeyframes: true,
        skipCollisions: true,
        preAligned: true,
        doubleSided: k.doubleSided,
        flipAxis: k.flipAxis,
        pieceFlipAxis: k.pieceFlipAxis,
        side: k.activeSide || frame.side,
        material: k.material,
        overcutMm: k.overcutMm,
        pieces: k.rawPieces || [],
        toolpaths: [{ id: 'detail', side: frame.side || k.activeSide || 'top', segments: segsIn }]
      });
      if (dk.totalSegments > 0) dk.seekToSegment(dk.totalSegments - 1, 1);

      var mat = MATERIALS[String(k.material || 'plywood_hpl')] || MATERIALS.plywood_hpl;
      syncStockStrips(dk, mat, flip, detailCache, true);
      detail.kernel = dk;
      detail.sourceKernel = k;
      detail.sourceGeomVer = k.geometryVersion !== undefined ? k.geometryVersion : k.version;
      detail.active = true;
      detail.cellMm = Math.max(dk.cellW, dk.cellH);
      detail.minX = bounds.padMinX;
      detail.minY = bounds.padMinY;
      detail.maxX = bounds.padMaxX;
      detail.maxY = bounds.padMaxY;
      detail.flip = flip || '';
    }

    function scheduleDetailRefresh(frame, worldMvp, flip, forceOnce) {
      var k = state.kernel;
      var geomVer = k ? (k.geometryVersion !== undefined ? k.geometryVersion : k.version) : -1;
      var releaseDetailBuffers = function () {
        if (detail.kernel || detailCache.strips.length) clearDetail();
        else { cancelDetailTimer(); detail.active = false; }
      };
      if (state.mode !== 'webgl' || !gl || state.measuring || frame.playing || state.zoom < DETAIL_ZOOM_THRESHOLD ||
          !k || Math.max(k.cellW, k.cellH) <= 0.65 || typeof global.SketSimKernel?.createKernel !== 'function') {
        releaseDetailBuffers();
        return;
      }
      var bounds = worldBoundsForView(worldMvp, k);
      if (!bounds) {
        releaseDetailBuffers();
        return;
      }
      var visW = bounds.padMaxX - bounds.padMinX;
      var visH = bounds.padMaxY - bounds.padMinY;
      var achievableCell = Math.max(0.25, visW / DETAIL_MAX_GRID, visH / DETAIL_MAX_GRID);
      if (achievableCell >= Math.max(k.cellW, k.cellH) * 0.72) {
        releaseDetailBuffers();
        return;
      }
      var alreadyCovered = detail.active && detail.kernel && detail.sourceKernel === k &&
        detail.sourceGeomVer === geomVer && detail.flip === (flip || '') &&
        bounds.visMinX >= detail.minX - 0.5 && bounds.visMaxX <= detail.maxX + 0.5 &&
        bounds.visMinY >= detail.minY - 0.5 && bounds.visMaxY <= detail.maxY + 0.5 &&
        achievableCell >= detail.cellMm * 0.65;
      if (alreadyCovered) return;

      detail.active = false;
      cancelDetailTimer();
      if (forceOnce) {
        rebuildDetail(frame, bounds, flip);
        return;
      }
      var snapFrame = Object.assign({}, frame);
      detail.timer = setTimeout(function () {
        detail.timer = null;
        if (state.disposed || state.dragging || state.panning || state.mode !== 'webgl' ||
            state.measuring || (state.frame && state.frame.layers && state.frame.layers.stock === false)) return;
        rebuildDetail(snapFrame, worldBoundsForView(lastWorldMvp, state.kernel), flip);
        if (detail.active) renderFrame(state.frame);
      }, DETAIL_DEBOUNCE_MS);
    }

    function drawBatches(batches, offsetX, offsetY, offsetZ, dimFactor) {
      var hasAny = false;
      for (var i = 0; i < batches.length; i++) {
        if (batches[i].quadCount > 0) { hasAny = true; break; }
      }
      if (!hasAny) return;
      gl.uniform3f(gl.getUniformLocation(solidProg, 'uOffset'), offsetX, offsetY, offsetZ);
      gl.uniform1f(gl.getUniformLocation(solidProg, 'uDim'), dimFactor);
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, buffers.stockIndex);
      var posLoc = gl.getAttribLocation(solidProg, 'aPos');
      var normLoc = gl.getAttribLocation(solidProg, 'aNorm');
      var colLoc = gl.getAttribLocation(solidProg, 'aCol');
      var aoLoc = gl.getAttribLocation(solidProg, 'aAo');
      for (var bIdx = 0; bIdx < batches.length; bIdx++) {
        var batch = batches[bIdx];
        if (!batch.quadCount) continue;
        gl.bindBuffer(gl.ARRAY_BUFFER, batch.vbo);
        if (posLoc >= 0) { gl.enableVertexAttribArray(posLoc); gl.vertexAttribPointer(posLoc, 3, gl.FLOAT, false, VERTEX_STRIDE, 0); }
        if (normLoc >= 0) { gl.enableVertexAttribArray(normLoc); gl.vertexAttribPointer(normLoc, 3, gl.FLOAT, false, VERTEX_STRIDE, 12); }
        if (colLoc >= 0) { gl.enableVertexAttribArray(colLoc); gl.vertexAttribPointer(colLoc, 3, gl.FLOAT, false, VERTEX_STRIDE, 24); }
        if (aoLoc >= 0) { gl.enableVertexAttribArray(aoLoc); gl.vertexAttribPointer(aoLoc, 1, gl.FLOAT, false, VERTEX_STRIDE, 36); }
        gl.drawElements(gl.TRIANGLES, batch.quadCount * 6, gl.UNSIGNED_SHORT, 0);
      }
    }

    function drawStock(k, mat, mvp, flip, worldMvp, frame, forceOnce) {
      if (!k || !k.topDepths) return;
      ensureSharedIndices();
      syncStockStrips(k, mat, flip, stripCache, false);
      scheduleDetailRefresh(frame || state.frame, worldMvp || mvp, flip, forceOnce);

      var expectedDetailMask = (!state.measuring && state.scrap.mask && detail.kernel) ? detail.kernel.partMask : null;
      var activeStrips = stripCache.strips;
      if (detail.active && detail.kernel && detail.sourceKernel === k &&
          detail.flip === (flip || '') && detailCache.strips.length &&
          (!state.scrap.mask || detail.kernel.partMask)) {
        if (state.scrap.mask || detailCache.maskRef !== expectedDetailMask) {
          syncStockStrips(detail.kernel, mat, flip, detailCache, true);
        }
        activeStrips = detailCache.strips;
      }

      gl.useProgram(solidProg);
      gl.uniformMatrix4fv(gl.getUniformLocation(solidProg, 'uMVP'), false, mvp);
      gl.uniform1f(gl.getUniformLocation(solidProg, 'uGrain'), state.measuring ? 0 : mat.grain);
      gl.uniform1f(gl.getUniformLocation(solidProg, 'uDiscardZ'), 1);

      var effOffX = state.measuring ? 0 : state.scrap.offsetX;
      var effOffY = state.measuring ? 0 : state.scrap.offsetY;
      var effOffZ = state.measuring ? 0 : state.scrap.offsetZ;
      var hideScrap = !state.measuring && state.scrap.hidden;
      var scrapMoved = Math.abs(effOffX) > 0.5 || Math.abs(effOffY) > 0.5 || Math.abs(effOffZ) > 0.5;
      var scrapDim = scrapMoved ? 0.80 : 1.0;

      for (var s = 0; s < activeStrips.length; s++) {
        var st = activeStrips[s];
        drawBatches(st.partBatches, 0, 0, 0, 1.0);
        if (!hideScrap && st.scrapBatches.length) {
          drawBatches(st.scrapBatches, effOffX, effOffY, effOffZ, scrapDim);
        }
      }
    }

    function drawSpoilboard(bw, bl, th, zScale, mvp) {
      var spP = [], spN = [], spC = [], m = Math.min(46, Math.min(bw, bl) * .045);
      var top = -th - 0.25 / zScale, bot = top - 7 / zScale;
      pushQuad(spP, spN, spC, [-m, -m, top], [bw + m, -m, top], [bw + m, bl + m, top], [-m, bl + m, top], [0, 0, 1], [0.15, 0.19, 0.25]);
      pushQuad(spP, spN, spC, [-m, -m, top], [bw + m, -m, top], [bw + m, -m, bot], [-m, -m, bot], [0, -1, 0], [0.15, 0.17, 0.21]);
      pushQuad(spP, spN, spC, [bw + m, -m, top], [bw + m, bl + m, top], [bw + m, bl + m, bot], [bw + m, -m, bot], [1, 0, 0], [0.13, 0.15, 0.19]);
      pushQuad(spP, spN, spC, [bw + m, bl + m, top], [-m, bl + m, top], [-m, bl + m, bot], [bw + m, bl + m, bot], [0, 1, 0], [0.15, 0.17, 0.21]);
      pushQuad(spP, spN, spC, [-m, bl + m, top], [-m, -m, top], [-m, -m, bot], [-m, bl + m, bot], [-1, 0, 0], [0.13, 0.15, 0.19]);

      // Aluminium T-slot rails & subtle stock contact bed under workpiece.
      var tStep = Math.max(120, Math.round(bw / 6 / 50) * 50 || 150);
      for (var tx = tStep; tx < bw - 20; tx += tStep) {
        pushQuad(spP, spN, spC,
          [tx - 5, -m, top + 0.04 / zScale], [tx + 5, -m, top + 0.04 / zScale],
          [tx + 5, bl + m, top + 0.04 / zScale], [tx - 5, bl + m, top + 0.04 / zScale],
          [0, 0, 1], [0.27, 0.31, 0.37]);
        pushQuad(spP, spN, spC,
          [tx - 2.2, -m, top + 0.06 / zScale], [tx + 2.2, -m, top + 0.06 / zScale],
          [tx + 2.2, bl + m, top + 0.06 / zScale], [tx - 2.2, bl + m, top + 0.06 / zScale],
          [0, 0, 1], [0.09, 0.11, 0.15]);
      }
      if (state.pitch > 0.15) {
        pushQuad(spP, spN, spC,
          [2, 2, top + 0.08 / zScale], [bw - 2, 2, top + 0.08 / zScale],
          [bw - 2, bl - 2, top + 0.08 / zScale], [2, bl - 2, top + 0.08 / zScale],
          [0, 0, 1], [0.10, 0.13, 0.18]);
      }
      drawArrays(gl, buffers, solidProg, mvp, spP, spN, spC, 0, 1, gl.TRIANGLES);
      var gp = [], gc = [], g;
      for (g = 0; g <= bw; g += 100) gp.push(g, -m, top + 0.10 / zScale, g, bl + m, top + 0.10 / zScale), gc.push(0.22, 0.27, 0.34, 0.22, 0.27, 0.34);
      for (g = 0; g <= bl; g += 100) gp.push(-m, g, top + 0.10 / zScale, bw + m, g, top + 0.10 / zScale), gc.push(0.22, 0.27, 0.34, 0.22, 0.27, 0.34);
      drawLines(gl, buffers, lineProg, mvp, gp, gc, gl.LINES);
    }

    function drawWebGL(frame, forceOnce) {
      var k = state.kernel, mat = MATERIALS[String(k && k.material || 'plywood_hpl')] || MATERIALS.plywood_hpl;
      var th = clamp(finite(k && k.thicknessMm, 18), 0.1, 10000);
      var bw = clamp(finite(k && k.widthMm, 450), 0.1, 100000), bl = clamp(finite(k && k.lengthMm, 320), 0.1, 100000);
      var ox = finite(k && k.originX, 0), oy = finite(k && k.originY, 0);
      var layers = frame.layers || {};
      var zScale = state.measuring ? 1 : clamp(finite(frame.depthScaleView, 1), 1, 8);
      var mvp = camera(zScale);
      gl.viewport(0, 0, canvas.width, canvas.height);
      gl.clearColor(0.055, 0.075, 0.11, 1);
      gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
      gl.enable(gl.DEPTH_TEST);
      gl.depthFunc(gl.LEQUAL);

      if (!state.measuring && layers.spoilboard !== false && state.pitch >= 0) {
        drawSpoilboard(bw, bl, th, zScale, mvp);
      }
      var flip = k && k.doubleSided && frame.activeSegment?.side === 'bottom' && k.flipAxis;
      if (flip) {
        var offset = flip === 'y' ? 4 : 0;
        for (var axis = 0; axis < 4; axis++) {
          mvp[12 + axis] += mvp[offset + axis] * (flip === 'y' ? bl : bw);
          mvp[offset + axis] *= -1;
        }
      }
      var stockMvp = new Float32Array(mvp);
      lastWorldMvp = stockMvp;
      state.projection = mvp;
      if (state.measuring || layers.stock !== false) drawStock(k, mat, mvp, flip, stockMvp, frame, forceOnce);
      else cancelDetailTimer();
      if (state.measuring) return;
      var segs = state.segments;
      if (segs.length) {
        var lp = [], lc = [], cp = [], cc = [], active = finite(frame.currentSegIndex, -1) | 0;
        for (var i = 0; i < segs.length; i++) {
          var s = segs[i], rapid = s.kind === 'rapid';
          if (k.doubleSided && (s.side === 'bottom') !== !!flip) continue;
          if (rapid && (layers.rapids === false || layers.toolpath === false)) continue;
          if (!rapid && layers.toolpath === false) continue;
          var col = rapid ? [0.58, 0.64, 0.72] : s.index === active ? [0.98, 0.80, 0.24] :
            s.kind === 'tab' ? [.29, .87, .5] : (s.kind === 'plunge' || s.kind === 'ramp') ? [.98, .57, .24] : [.22, .74, .97];
          lp.push(s.from[0], s.from[1], Math.max(0, s.from[2]) + 0.2, s.to[0], s.to[1], Math.max(0, s.to[2]) + 0.2);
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
            return {
              r: ring.r,
              dz: Math.min(ring.dz, Math.max(0, -z)) + Math.max(0, ring.dz - Math.max(0, -z)) / zScale
            };
          }), x, y, z, 32, color, tp, tn, tc);
        }
        metal(toolRings(tool, rCut, flute), [.73, .78, .84]);
        metal([{ dz: flute, r: shankR }, { dz: flute + 20, r: shankR }], [.54, .62, .71]);
        var holder = Math.max(11, shankR + 4), h = flute + 20;
        metal([{ dz: h, r: holder - 2 }, { dz: h + 3, r: holder }, { dz: h + 14, r: holder },
          { dz: h + 15, r: holder - 1 }, { dz: h + 19, r: holder - 1 }], [.18, .23, .31]);
        metal([{ dz: h + 19, r: holder }, { dz: h + 24, r: holder + 6 }, { dz: h + 27, r: holder + 6 }], [.55, .61, .68]);
        metal([{ dz: h + 27, r: 21 }, { dz: h + 29, r: 23 }, { dz: h + 55, r: 23 }, { dz: h + 57, r: 21 }], [.32, .39, .47]);
        metal([{ dz: h + 31, r: 23.1 }, { dz: h + 34, r: 23.1 }], [.10, .48, .81]);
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
      var unit = depthUnit(k, top, bot);
      function dep(arr, fx, fy) {
        if (!arr || !arr.length) return 0;
        return Math.max(0, finite(arr[clamp(Math.round(fy), 0, gh - 1) * gw + clamp(Math.round(fx), 0, gw - 1)], 0) * unit);
      }
      var rw = gw, rh = gh;
      var mask = !state.measuring ? state.scrap.mask : null;
      var hideScrap = !state.measuring && state.scrap.hidden;
      var mat = MATERIALS[String(k.material || 'plywood_hpl')] || MATERIALS.plywood_hpl;
      var flipX = isBottom && k.flipAxis === 'x', flipY = isBottom && k.flipAxis === 'y';
      var scale = Math.min(w / bw, h / bl) * .96;

      function renderGroupLayer(filterVal) {
        var off = global.document.createElement('canvas');
        off.width = rw; off.height = rh;
        var octx = off.getContext('2d');
        if (!octx) return null;
        var img = octx.createImageData(rw, rh), px = img.data;
        for (var gy = 0; gy < rh; gy++) for (var gx = 0; gx < rw; gx++) {
          var fx = gx * (gw - 1) / Math.max(1, rw - 1), fy = gy * (gh - 1) / Math.max(1, rh - 1);
          var gIdx = clamp(Math.round(fy), 0, gh - 1) * gw + clamp(Math.round(fx), 0, gw - 1);
          var td = clamp(dep(top, fx, fy), 0, th), bd = bot ? clamp(dep(bot, fx, fy), 0, th) : 0;
          var hole = td + bd >= th - 0.05;
          var idx = (gy * rw + gx) * 4;
          if (filterVal !== null) {
            if (hole) { px[idx + 3] = 0; continue; }
            var cellGroup = mask[gIdx] ? 1 : 0;
            if (cellGroup !== filterVal) { px[idx + 3] = 0; continue; }
          }
          var base, shade;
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
        return off;
      }

      function drawLayerCanvas(layerCanvas, dxMm, dyMm, alpha) {
        if (!layerCanvas) return;
        ctx.save();
        ctx.globalAlpha = alpha;
        ctx.translate(w / 2 + dxMm * scale * (flipX ? -1 : 1), h / 2 + dyMm * scale * (flipY ? 1 : -1));
        ctx.scale(flipX ? -1 : 1, flipY ? 1 : -1);
        ctx.drawImage(layerCanvas, -bw * scale / 2, -bl * scale / 2, bw * scale, bl * scale);
        ctx.restore();
      }

      if (mask) {
        ctx.fillStyle = '#232833';
        ctx.fillRect(w / 2 - bw * scale / 2, h / 2 - bl * scale / 2, bw * scale, bl * scale);
        if (!hideScrap) {
          drawLayerCanvas(renderGroupLayer(0), state.scrap.offsetX, state.scrap.offsetY, 0.82);
        }
        drawLayerCanvas(renderGroupLayer(1), 0, 0, 1.0);
      } else {
        drawLayerCanvas(renderGroupLayer(null), 0, 0, 1.0);
      }

      var layers = frame.layers || {};
      function project(pt) {
        return [w / 2 + (finite(pt[0], 0) - ox - bw / 2) * scale * (flipX ? -1 : 1),
          h / 2 + (finite(pt[1], 0) - oy - bl / 2) * scale * (flipY ? 1 : -1)];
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
        var r = clamp(dia * scale * 0.5, 3, w);
        ctx.strokeStyle = '#e0f2fe'; ctx.lineWidth = 1.5;
        ctx.beginPath(); ctx.arc(cx2[0], cx2[1], r, 0, Math.PI * 2); ctx.stroke();
        ctx.fillStyle = 'rgba(56,189,248,0.35)'; ctx.fill();
        ctx.fillStyle = '#94a3b8'; ctx.fillRect(cx2[0] - r * 0.7, cx2[1] - 26, r * 1.4, 18);
      }
    }

    function renderFrame(frame) {
      if (state.disposed) return;
      var forceOnce = !!(frame && frame.forceDetail);
      var cleanFrame = frame ? Object.assign({}, frame) : {};
      if ('forceDetail' in cleanFrame) delete cleanFrame.forceDetail;
      state.frame = cleanFrame;
      try {
        if (state.mode === 'webgl' && gl) { sizeCanvas(canvas); drawWebGL(state.frame, forceOnce); }
        else drawCanvas(state.frame);
      } catch (err) {
        useFallback();
        try { drawCanvas(state.frame); } catch (err2) { /* never throw from a frame callback */ }
      }
    }

    function setData(kernel, collisions) {
      clearDetail();
      state.scrap = { offsetX: 0, offsetY: 0, offsetZ: 0, hidden: false, dragMode: false, mask: null };
      state.kernel = kernel || null;
      state.collisions = Array.isArray(collisions) ? collisions : [];
      state.segments = collectSegments(kernel);
      renderFrame(state.frame);
    }
    function setScrapState(next, skipRender) {
      if (!next || typeof next !== 'object') return;
      if (next.offsetX !== undefined) state.scrap.offsetX = finite(next.offsetX, state.scrap.offsetX);
      if (next.offsetY !== undefined) state.scrap.offsetY = finite(next.offsetY, state.scrap.offsetY);
      if (next.offsetZ !== undefined) state.scrap.offsetZ = finite(next.offsetZ, state.scrap.offsetZ);
      if (next.hidden !== undefined) state.scrap.hidden = !!next.hidden;
      if (next.dragMode !== undefined) state.scrap.dragMode = !!next.dragMode;
      if (next.mask !== undefined) state.scrap.mask = next.mask || null;
      if (!skipRender) renderFrame(state.frame);
    }
    function getScrapState() {
      return {
        offsetX: state.scrap.offsetX,
        offsetY: state.scrap.offsetY,
        offsetZ: state.scrap.offsetZ,
        hidden: state.scrap.hidden,
        dragMode: state.scrap.dragMode
      };
    }
    function setCameraPreset(input) {
      var name = typeof input === 'string' ? input : (input && typeof input === 'object' ? input.preset : '');
      state.measuring = name === 'measure';
      var p = PRESETS[name];
      if (p) { state.yaw = p[0]; state.pitch = p[1]; state.zoom = 1; state.panX = state.panY = 0; }
      if (input && typeof input === 'object') {
        state.yaw = finite(input.yaw, state.yaw);
        state.pitch = finite(input.pitch, state.pitch);
        state.zoom = finite(input.zoom, state.zoom);
        if (input.panX !== undefined) state.panX = finite(input.panX, state.panX);
        if (input.panY !== undefined) state.panY = finite(input.panY, state.panY);
      }
      if (!isFinite(state.yaw)) state.yaw = PRESETS.iso[0];
      state.pitch = clamp(isFinite(state.pitch) ? state.pitch : PRESETS.iso[1], -Math.PI / 2, Math.PI / 2);
      state.zoom = clamp(isFinite(state.zoom) ? state.zoom : 1, 0.1, 80.0);
      if (!isFinite(state.panX)) state.panX = 0;
      if (!isFinite(state.panY)) state.panY = 0;
      renderFrame(state.frame);
    }
    function inspectStock(x, y) {
      var m = state.projection, k = state.kernel;
      if (!state.measuring || !m || !k || state.mode !== 'webgl') return null;
      if (typeof x !== 'number' || typeof y !== 'number' || !isFinite(x) || !isFinite(y) ||
          !canvas || !(canvas.clientWidth > 0) || !(canvas.clientHeight > 0)) return null;
      var u = 2 * x / canvas.clientWidth - 1 - m[12], v = 1 - 2 * y / canvas.clientHeight - m[13];
      var det = m[0] * m[5] - m[1] * m[4];
      if (Math.abs(det) < 1e-14) return null;
      var gx = Math.floor((m[5] * u - m[4] * v) / det / k.cellW);
      var gy = Math.floor((m[0] * v - m[1] * u) / det / k.cellH);
      if (gx < 0 || gy < 0 || gx >= k.gridW || gy >= k.gridH) return null;
      var i = gy * k.gridW + gx, th = k.thicknessMm;
      var top = Math.min(th, k.topDepths[i] / k.depthScale);
      var bottom = k.bottomDepths ? Math.min(th, k.bottomDepths[i] / k.depthScale) : 0;
      if (!k.doubleSided && state.frame.side === 'bottom') { bottom = top; top = 0; }
      return { top: top, bottom: bottom, remaining: k.isThrough(gx, gy) ? 0 : th - top - bottom };
    }
    function resetView() {
      clearDetail();
      state.measuring = false;
      state.yaw = PRESETS.iso[0]; state.pitch = PRESETS.iso[1];
      state.zoom = 1; state.panX = 0; state.panY = 0;
      renderFrame(state.frame);
    }
    function dispose() {
      if (state.disposed) return;
      state.disposed = true;
      listeners.forEach(function (l) { try { l[0].removeEventListener(l[1], l[2], l[3]); } catch (e) {} });
      listeners = [];
      clearStripGpuBuffers();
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
        state.draggingScrap = false;
        state.dragging = false;
        state.panning = false;
        if (!state.measuring && state.scrap.dragMode && !state.scrap.hidden && !e.shiftKey && e.button !== 2) {
          state.draggingScrap = true;
        } else {
          state.dragging = !state.measuring && !(e.shiftKey || e.button === 2);
          state.panning = !state.dragging;
        }
        state.lastX = finite(e.clientX, 0); state.lastY = finite(e.clientY, 0);
        try { canvas.setPointerCapture(e.pointerId); } catch (err) {}
      });
      listen(canvas, 'pointermove', function (e) {
        if (state.disposed || (!state.dragging && !state.panning && !state.draggingScrap)) return;
        var dx = finite(e.clientX, 0) - state.lastX, dy = finite(e.clientY, 0) - state.lastY;
        state.lastX = finite(e.clientX, 0); state.lastY = finite(e.clientY, 0);
        if (state.draggingScrap) {
          var scaleDrag = (state.unitsPerPixel || 1) * canvas.width / Math.max(1, canvas.clientWidth);
          var dWorldX = (dx * Math.cos(state.yaw) + dy * Math.sin(state.yaw) * Math.sin(state.pitch)) * scaleDrag;
          var dWorldY = -(dy * Math.cos(state.yaw) * Math.sin(state.pitch) - dx * Math.sin(state.yaw)) * scaleDrag;
          var k = state.kernel || {};
          var bw = k.widthMm || 1220, bl = k.lengthMm || 2440;
          state.scrap.offsetX = clamp(state.scrap.offsetX + dWorldX, -bw * 1.3, bw * 1.3);
          state.scrap.offsetY = clamp(state.scrap.offsetY + dWorldY, -bl * 1.3, bl * 1.3);
          state.scrap.offsetZ = Math.min(28, Math.hypot(state.scrap.offsetX, state.scrap.offsetY) * 0.08);
          if (typeof onScrapChange === 'function') onScrapChange(getScrapState());
        } else if (state.dragging) {
          state.yaw += dx * 0.008;
          state.pitch = clamp(state.pitch + dy * 0.008, -1.55, 1.55);
        } else {
          var scale = (state.unitsPerPixel || 1) * canvas.width / Math.max(1, canvas.clientWidth);
          state.panX -= (dx * Math.cos(state.yaw) + dy * Math.sin(state.yaw) * Math.sin(state.pitch)) * scale;
          state.panY += (dy * Math.cos(state.yaw) * Math.sin(state.pitch) - dx * Math.sin(state.yaw)) * scale;
        }
        renderFrame(state.frame);
      });
      ['pointerup', 'pointercancel', 'pointerleave'].forEach(function (name) {
        listen(canvas, name, function () {
          var wasNav = state.dragging || state.panning;
          state.dragging = false; state.panning = false; state.draggingScrap = false;
          if (wasNav && state.zoom >= DETAIL_ZOOM_THRESHOLD && !state.disposed) renderFrame(state.frame);
        });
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
      setScrapState: setScrapState,
      getScrapState: getScrapState,
      setOnScrapChange: function (fn) { onScrapChange = typeof fn === 'function' ? fn : null; },
      renderFrame: renderFrame,
      resize: function () { renderFrame(state.frame); },
      setCameraPreset: setCameraPreset,
      resetView: resetView,
      flushDetailNow: function () {
        if (!state.disposed) renderFrame(Object.assign({}, state.frame, { forceDetail: true }));
      },
      getStats: function () {
        return {
          mode: state.mode,
          stripBuilds: state.stripBuilds,
          stripCount: stripCache.strips.length,
          detailActive: !!detail.active,
          detailCellMm: detail.active ? detail.cellMm : 0
        };
      },
      dispose: dispose
    };
    Object.defineProperty(api, 'mode', { get: function () { return state.mode; } });
    Object.defineProperty(api, 'initError', { get: function () { return initError; } });
    return api;
  }

  global.SketSimRenderer = { createRenderer: createRenderer, toolRings: toolRings };
})(typeof window !== 'undefined' ? window : this);
