(function () {
  'use strict';

  var PALETTE = [
    [29 / 255, 78 / 255, 216 / 255],
    [6 / 255, 182 / 255, 212 / 255],
    [34 / 255, 197 / 255, 94 / 255],
    [234 / 255, 179 / 255, 8 / 255],
    [220 / 255, 38 / 255, 38 / 255]
  ];

  var SOLID_VS = [
    '#version 300 es',
    'precision highp float;',
    'layout(location=0) in vec3 aPos;',
    'layout(location=1) in vec3 aDisp;',
    'layout(location=2) in vec3 aNormal;',
    'layout(location=3) in vec3 aScalars;',
    'layout(location=4) in float aBreakSide;',
    'uniform mat4 uProj;',
    'uniform mat4 uView;',
    'uniform float uDefFactor;',
    'uniform int uMetricMode;',
    'uniform float uCreepMultiplier;',
    'uniform float uStrengthFactor;',
    'uniform float uScalarLoadFactor;',
    'uniform float uBreakProgress;',
    'uniform int uBreakStyle;',
    'uniform vec3 uBreakOrigin;',
    'uniform vec3 uBreakAxis;',
    'uniform float uBreakAngleMax;',
    'uniform vec3 uBreakDropVec;',
    'uniform vec3 uBreakGapVec;',
    'uniform vec3 uPivotNeg;',
    'uniform vec3 uPivotPos;',
    'uniform float uMaxDisp;',
    'uniform float uMinPartDisp;',
    'out vec3 vNormal;',
    'out vec3 vWorldPos;',
    'out float vScalar;',
    'vec3 rotAxis(vec3 v, vec3 axis, float ang) {',
    '  float c = cos(ang);',
    '  float s = sin(ang);',
    '  return v * c + cross(axis, v) * s + axis * dot(axis, v) * (1.0 - c);',
    '}',
    'void main() {',
    '  vec3 p = aPos + aDisp * uDefFactor;',
    '  vec3 n = aNormal;',
    '  if (aBreakSide > 0.5 && uBreakProgress > 0.001) {',
    '    vec3 k = length(uBreakAxis) > 0.001 ? normalize(uBreakAxis) : vec3(0.0, 1.0, 0.0);',
    '    if (uBreakStyle == 1) {',
    '      float relDisp = max(0.0, length(aDisp) - uMinPartDisp) / max(uMaxDisp - uMinPartDisp, 1e-4);',
    '      float clampAtten = smoothstep(0.0, 0.35, relDisp);',
    '      float ang = uBreakProgress * uBreakAngleMax * clampAtten;',
    '      if (aBreakSide > 1.5) {',
    '        vec3 r = p - uPivotNeg;',
    '        p = uPivotNeg + rotAxis(r, k, ang) + (uBreakDropVec * 0.35 - uBreakGapVec * 0.45) * (uBreakProgress * clampAtten);',
    '        n = rotAxis(n, k, ang);',
    '      } else {',
    '        vec3 r = p - uPivotPos;',
    '        p = uPivotPos + rotAxis(r, k, -ang) + (uBreakDropVec * 0.35 + uBreakGapVec * 0.45) * (uBreakProgress * clampAtten);',
    '        n = rotAxis(n, k, -ang);',
    '      }',
    '    } else if (uBreakStyle == 2) {',
    '      float jointScale = aBreakSide > 1.5 ? 1.0 : 0.5;',
    '      p = p + (uBreakGapVec + uBreakDropVec) * (uBreakProgress * jointScale);',
    '    } else {',
    '      float ang = uBreakProgress * uBreakAngleMax;',
    '      vec3 r = p - uBreakOrigin;',
    '      p = uBreakOrigin + rotAxis(r, k, ang) + (uBreakGapVec + uBreakDropVec) * uBreakProgress;',
    '      n = rotAxis(n, k, ang);',
    '    }',
    '  }',
    '  vWorldPos = p;',
    '  vNormal = n;',
    '  float lf = max(uScalarLoadFactor, 0.0);',
    '  if (uMetricMode == 1) {',
    '    vScalar = aScalars.y * lf * uCreepMultiplier;',
    '  } else if (uMetricMode == 2) {',
    '    vScalar = (aScalars.z / max(lf, 0.01)) * uStrengthFactor;',
    '  } else {',
    '    vScalar = aScalars.x * lf;',
    '  }',
    '  gl_Position = uProj * uView * vec4(p, 1.0);',
    '}'
  ].join('\n');

  var SOLID_FS = [
    '#version 300 es',
    'precision highp float;',
    'in vec3 vNormal;',
    'in vec3 vWorldPos;',
    'in float vScalar;',
    'uniform vec3 uCamPos;',
    'uniform int uShadeMode;',
    'uniform float uMinVal;',
    'uniform float uMaxVal;',
    'uniform int uInvert;',
    'uniform vec4 uSolidColor;',
    'uniform vec3 uStop0;',
    'uniform vec3 uStop1;',
    'uniform vec3 uStop2;',
    'uniform vec3 uStop3;',
    'uniform vec3 uStop4;',
    'out vec4 fragColor;',
    'vec3 spectrum(float tRaw) {',
    '  float t = clamp(tRaw, 0.0, 1.0);',
    '  if (uInvert == 1) { t = 1.0 - t; }',
    '  float s = t * 4.0;',
    '  if (s < 1.0) return mix(uStop0, uStop1, s);',
    '  if (s < 2.0) return mix(uStop1, uStop2, s - 1.0);',
    '  if (s < 3.0) return mix(uStop2, uStop3, s - 2.0);',
    '  return mix(uStop3, uStop4, s - 3.0);',
    '}',
    'void main() {',
    '  vec3 n = normalize(vNormal);',
    '  if (length(n) < 0.01) n = vec3(0.0, 0.0, 1.0);',
    '  vec3 viewDir = normalize(uCamPos - vWorldPos);',
    '  if (dot(n, viewDir) < 0.0) n = -n;',
    '  vec3 l1 = normalize(vec3(0.42, -0.62, 0.78));',
    '  vec3 l2 = normalize(vec3(-0.65, 0.45, 0.35));',
    '  float diff1 = max(dot(n, l1), 0.0);',
    '  float diff2 = max(dot(n, l2), 0.0);',
    '  if (uShadeMode == 1) {',
    '    float span = uMaxVal - uMinVal;',
    '    float r = abs(span) < 1e-9 ? 0.0 : (vScalar - uMinVal) / span;',
    '    vec3 baseCol = spectrum(r);',
    '    float shade = 0.78 + 0.22 * (0.45 + 0.42 * diff1 + 0.13 * diff2);',
    '    fragColor = vec4(baseCol * shade, 1.0);',
    '  } else {',
    '    float lit = 0.48 + 0.38 * diff1 + 0.16 * diff2;',
    '    fragColor = vec4(uSolidColor.rgb * lit, uSolidColor.a);',
    '  }',
    '}'
  ].join('\n');

  var LINE_VS = [
    '#version 300 es',
    'precision highp float;',
    'layout(location=0) in vec3 aPos;',
    'layout(location=1) in vec3 aDisp;',
    'layout(location=2) in float aBreakSide;',
    'uniform mat4 uProj;',
    'uniform mat4 uView;',
    'uniform float uDefFactor;',
    'uniform float uBreakProgress;',
    'uniform int uBreakStyle;',
    'uniform vec3 uBreakOrigin;',
    'uniform vec3 uBreakAxis;',
    'uniform float uBreakAngleMax;',
    'uniform vec3 uBreakDropVec;',
    'uniform vec3 uBreakGapVec;',
    'uniform vec3 uPivotNeg;',
    'uniform vec3 uPivotPos;',
    'uniform float uMaxDisp;',
    'uniform float uMinPartDisp;',
    'vec3 rotAxisLine(vec3 v, vec3 axis, float ang) {',
    '  float c = cos(ang);',
    '  float s = sin(ang);',
    '  return v * c + cross(axis, v) * s + axis * dot(axis, v) * (1.0 - c);',
    '}',
    'void main() {',
    '  vec3 p = aPos + aDisp * uDefFactor;',
    '  if (aBreakSide > 0.5 && uBreakProgress > 0.001) {',
    '    vec3 k = length(uBreakAxis) > 0.001 ? normalize(uBreakAxis) : vec3(0.0, 1.0, 0.0);',
    '    if (uBreakStyle == 1) {',
    '      float relDisp = max(0.0, length(aDisp) - uMinPartDisp) / max(uMaxDisp - uMinPartDisp, 1e-4);',
    '      float clampAtten = smoothstep(0.0, 0.35, relDisp);',
    '      float ang = uBreakProgress * uBreakAngleMax * clampAtten;',
    '      if (aBreakSide > 1.5) {',
    '        vec3 r = p - uPivotNeg;',
    '        p = uPivotNeg + rotAxisLine(r, k, ang) + (uBreakDropVec * 0.35 - uBreakGapVec * 0.45) * (uBreakProgress * clampAtten);',
    '      } else {',
    '        vec3 r = p - uPivotPos;',
    '        p = uPivotPos + rotAxisLine(r, k, -ang) + (uBreakDropVec * 0.35 + uBreakGapVec * 0.45) * (uBreakProgress * clampAtten);',
    '      }',
    '    } else if (uBreakStyle == 2) {',
    '      float jointScale = aBreakSide > 1.5 ? 1.0 : 0.5;',
    '      p = p + (uBreakGapVec + uBreakDropVec) * (uBreakProgress * jointScale);',
    '    } else {',
    '      float ang = uBreakProgress * uBreakAngleMax;',
    '      vec3 r = p - uBreakOrigin;',
    '      p = uBreakOrigin + rotAxisLine(r, k, ang) + (uBreakGapVec + uBreakDropVec) * uBreakProgress;',
    '    }',
    '  }',
    '  gl_Position = uProj * uView * vec4(p, 1.0);',
    '}'
  ].join('\n');

  var LINE_FS = [
    '#version 300 es',
    'precision highp float;',
    'uniform vec4 uColor;',
    'out vec4 fragColor;',
    'void main() {',
    '  fragColor = uColor;',
    '}'
  ].join('\n');

  function mat4Perspective(fovRad, aspect, near, far) {
    var f = 1.0 / Math.tan(fovRad * 0.5);
    var nf = 1.0 / (near - far);
    return new Float32Array([
      f / aspect, 0, 0, 0,
      0, f, 0, 0,
      0, 0, (far + near) * nf, -1,
      0, 0, (2 * far * near) * nf, 0
    ]);
  }

  function vecSub(a, b) {
    return [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
  }

  function vecAdd(a, b) {
    return [a[0] + b[0], a[1] + b[1], a[2] + b[2]];
  }

  function vecScale(a, s) {
    return [a[0] * s, a[1] * s, a[2] * s];
  }

  function vecDot(a, b) {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
  }

  function vecCross(a, b) {
    return [
      a[1] * b[2] - a[2] * b[1],
      a[2] * b[0] - a[0] * b[2],
      a[0] * b[1] - a[1] * b[0]
    ];
  }

  function vecNorm(a) {
    var len = Math.sqrt(vecDot(a, a));
    if (len < 1e-12) return [0, 0, 1];
    return [a[0] / len, a[1] / len, a[2] / len];
  }

  function mat4LookAt(eye, center, up) {
    var z = vecNorm(vecSub(eye, center));
    var xRaw = vecCross(up, z);
    if (vecDot(xRaw, xRaw) < 1e-10) {
      xRaw = vecCross([0, 1, 0], z);
    }
    var x = vecNorm(xRaw);
    var y = vecCross(z, x);
    return new Float32Array([
      x[0], y[0], z[0], 0,
      x[1], y[1], z[1], 0,
      x[2], y[2], z[2], 0,
      -vecDot(x, eye), -vecDot(y, eye), -vecDot(z, eye), 1
    ]);
  }

  function mat4Mul(a, b) {
    var out = new Float32Array(16);
    for (var col = 0; col < 4; col++) {
      for (var row = 0; row < 4; row++) {
        out[col * 4 + row] =
          a[0 * 4 + row] * b[col * 4 + 0] +
          a[1 * 4 + row] * b[col * 4 + 1] +
          a[2 * 4 + row] * b[col * 4 + 2] +
          a[3 * 4 + row] * b[col * 4 + 3];
      }
    }
    return out;
  }

  function mat4Invert(m) {
    var inv = new Float32Array(16);
    inv[0] = m[5] * m[10] * m[15] - m[5] * m[11] * m[14] - m[9] * m[6] * m[15] + m[9] * m[7] * m[14] + m[13] * m[6] * m[11] - m[13] * m[7] * m[10];
    inv[4] = -m[4] * m[10] * m[15] + m[4] * m[11] * m[14] + m[8] * m[6] * m[15] - m[8] * m[7] * m[14] - m[12] * m[6] * m[11] + m[12] * m[7] * m[10];
    inv[8] = m[4] * m[9] * m[15] - m[4] * m[11] * m[13] - m[8] * m[5] * m[15] + m[8] * m[7] * m[13] + m[12] * m[5] * m[11] - m[12] * m[7] * m[9];
    inv[12] = -m[4] * m[9] * m[14] + m[4] * m[10] * m[13] + m[8] * m[5] * m[14] - m[8] * m[6] * m[13] - m[12] * m[5] * m[10] + m[12] * m[6] * m[9];
    inv[1] = -m[1] * m[10] * m[15] + m[1] * m[11] * m[14] + m[9] * m[2] * m[15] - m[9] * m[3] * m[14] - m[13] * m[2] * m[11] + m[13] * m[3] * m[10];
    inv[5] = m[0] * m[10] * m[15] - m[0] * m[11] * m[14] - m[8] * m[2] * m[15] + m[8] * m[3] * m[14] + m[12] * m[2] * m[11] - m[12] * m[3] * m[10];
    inv[9] = -m[0] * m[9] * m[15] + m[0] * m[11] * m[13] + m[8] * m[1] * m[15] - m[8] * m[3] * m[13] - m[12] * m[1] * m[11] + m[12] * m[3] * m[9];
    inv[13] = m[0] * m[9] * m[14] - m[0] * m[10] * m[13] - m[8] * m[1] * m[14] + m[8] * m[2] * m[13] + m[12] * m[1] * m[10] - m[12] * m[2] * m[9];
    inv[2] = m[1] * m[6] * m[15] - m[1] * m[7] * m[14] - m[5] * m[2] * m[15] + m[5] * m[3] * m[14] + m[13] * m[2] * m[7] - m[13] * m[3] * m[6];
    inv[6] = -m[0] * m[6] * m[15] + m[0] * m[7] * m[14] + m[4] * m[2] * m[15] - m[4] * m[3] * m[14] - m[12] * m[2] * m[7] + m[12] * m[3] * m[6];
    inv[10] = m[0] * m[5] * m[15] - m[0] * m[7] * m[13] - m[4] * m[1] * m[15] + m[4] * m[3] * m[13] + m[12] * m[1] * m[7] - m[12] * m[3] * m[5];
    inv[14] = -m[0] * m[5] * m[14] + m[0] * m[6] * m[13] + m[4] * m[1] * m[14] - m[4] * m[2] * m[13] - m[12] * m[1] * m[6] + m[12] * m[2] * m[5];
    inv[3] = -m[1] * m[6] * m[11] + m[1] * m[7] * m[10] + m[5] * m[2] * m[11] - m[5] * m[3] * m[10] - m[9] * m[2] * m[7] + m[9] * m[3] * m[6];
    inv[7] = m[0] * m[6] * m[11] - m[0] * m[7] * m[10] - m[4] * m[2] * m[11] + m[4] * m[3] * m[10] + m[8] * m[2] * m[7] - m[8] * m[3] * m[6];
    inv[11] = -m[0] * m[5] * m[11] + m[0] * m[7] * m[9] + m[4] * m[1] * m[11] - m[4] * m[3] * m[9] - m[8] * m[1] * m[7] + m[8] * m[3] * m[5];
    inv[15] = m[0] * m[5] * m[10] - m[0] * m[6] * m[9] - m[4] * m[1] * m[10] + m[4] * m[2] * m[9] + m[8] * m[1] * m[6] - m[8] * m[2] * m[5];

    var det = m[0] * inv[0] + m[1] * inv[4] + m[2] * inv[8] + m[3] * inv[12];
    if (Math.abs(det) < 1e-12) return null;
    det = 1.0 / det;
    for (var i = 0; i < 16; i++) inv[i] *= det;
    return inv;
  }

  function transformVec4(m, v) {
    return [
      m[0] * v[0] + m[4] * v[1] + m[8] * v[2] + m[12] * v[3],
      m[1] * v[0] + m[5] * v[1] + m[9] * v[2] + m[13] * v[3],
      m[2] * v[0] + m[6] * v[1] + m[10] * v[2] + m[14] * v[3],
      m[3] * v[0] + m[7] * v[1] + m[11] * v[2] + m[15] * v[3]
    ];
  }

  function projectPoint(vp, p, width, height) {
    var clip = transformVec4(vp, [p[0], p[1], p[2], 1.0]);
    if (Math.abs(clip[3]) < 1e-9 || clip[3] <= 0) return null;
    var ndcX = clip[0] / clip[3];
    var ndcY = clip[1] / clip[3];
    return [(ndcX * 0.5 + 0.5) * width, (1.0 - (ndcY * 0.5 + 0.5)) * height, clip[2] / clip[3]];
  }

  function distPointToSeg2D(px, py, ax, ay, bx, by) {
    var vx = bx - ax;
    var vy = by - ay;
    var len2 = vx * vx + vy * vy;
    if (len2 < 1e-6) {
      return Math.hypot(px - ax, py - ay);
    }
    var t = Math.max(0, Math.min(1, ((px - ax) * vx + (py - ay) * vy) / len2));
    return Math.hypot(px - (ax + vx * t), py - (ay + vy * t));
  }

  function intersectRayTri(orig, dir, v0, v1, v2) {
    var e1 = vecSub(v1, v0);
    var e2 = vecSub(v2, v0);
    var h = vecCross(dir, e2);
    var a = vecDot(e1, h);
    if (Math.abs(a) < 1e-8) return null;
    var f = 1.0 / a;
    var s = vecSub(orig, v0);
    var u = f * vecDot(s, h);
    if (u < 0.0 || u > 1.0) return null;
    var q = vecCross(s, e1);
    var v = f * vecDot(dir, q);
    if (v < 0.0 || u + v > 1.0) return null;
    var t = f * vecDot(e2, q);
    return t > 1e-4 ? t : null;
  }

  function compileShader(gl, type, src) {
    var s = gl.createShader(type);
    gl.shaderSource(s, src);
    gl.compileShader(s);
    if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) {
      throw new Error('Shader compile failed: ' + gl.getShaderInfoLog(s));
    }
    return s;
  }

  function createProgram(gl, vsSrc, fsSrc) {
    var prog = gl.createProgram();
    gl.attachShader(prog, compileShader(gl, gl.VERTEX_SHADER, vsSrc));
    gl.attachShader(prog, compileShader(gl, gl.FRAGMENT_SHADER, fsSrc));
    gl.linkProgram(prog);
    if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) {
      throw new Error('Program link failed: ' + gl.getProgramInfoLog(prog));
    }
    return prog;
  }

  function normalizePickList(input) {
    if (Array.isArray(input)) {
      return input.filter(function (item) { return Boolean(item && typeof item === 'object'); });
    }
    if (input && typeof input === 'object') {
      return [input];
    }
    return [];
  }

  function partIdOf(part, fallbackIdx) {
    if (!part) return String(fallbackIdx != null ? fallbackIdx : '');
    if (part.part_id != null) return String(part.part_id);
    if (part.id != null) return String(part.id);
    if (part.pid != null) return String(part.pid);
    return String(fallbackIdx != null ? fallbackIdx : '');
  }

  function pointFromAny(raw) {
    if (!Array.isArray(raw) || raw.length < 3) return null;
    var x = Number(raw[0]);
    var y = Number(raw[1]);
    var z = Number(raw[2]);
    if (!Number.isFinite(x) || !Number.isFinite(y) || !Number.isFinite(z)) return null;
    return [x, y, z];
  }

  function nearestVertexDisp(pt, verts, disps) {
    if (!verts || !verts.length || !disps || !disps.length) return [0, 0, 0];
    var bestIdx = 0;
    var bestD2 = Infinity;
    for (var i = 0; i < verts.length; i++) {
      var v = verts[i];
      var dx = v[0] - pt[0];
      var dy = v[1] - pt[1];
      var dz = v[2] - pt[2];
      var d2 = dx * dx + dy * dy + dz * dz;
      if (d2 < bestD2) {
        bestD2 = d2;
        bestIdx = i;
      }
    }
    var d = disps[bestIdx];
    return d ? [Number(d[0] || 0), Number(d[1] || 0), Number(d[2] || 0)] : [0, 0, 0];
  }

  function createController(canvas, options) {
    options = options || {};
    var gl = canvas.getContext('webgl2', {
      antialias: true,
      alpha: true,
      preserveDrawingBuffer: true
    });
    if (!gl) {
      return {
        supported: false,
        setStudioModel: function () {},
        setAssemblyState: function () {},
        setSurfaceMesh: function () {},
        setPicks: function () {},
        setPickMode: function () {},
        setLoadDirection: function () {},
        setVisualization: function () {},
        setGhostVisible: function () {},
        setSimMode: function () {},
        setTimelinePoints: function () {},
        setTimeState: function () {},
        isCrackVisible: function () { return false; },
        isFractureSplitActive: function () { return false; },
        setTheme: function () {},
        setCameraPreset: function () {},
        setPlaying: function () {},
        setLoadFactor: function () {},
        getLoadFactor: function () { return 1.0; },
        getMetrics: function () { return { supported: false, fps: 0, triCount: 0, loadFactor: 1.0, fractureSplitActive: false, fractureStyle: null, recommendedScale: 1.0, scaleMode: 'auto' }; },
        renderNow: function () {},
        beginExportRender: function () {},
        endExportRender: function () {}
      };
    }

    var solidProg = createProgram(gl, SOLID_VS, SOLID_FS);
    var lineProg = createProgram(gl, LINE_VS, LINE_FS);

    var uSolid = {
      proj: gl.getUniformLocation(solidProg, 'uProj'),
      view: gl.getUniformLocation(solidProg, 'uView'),
      defFactor: gl.getUniformLocation(solidProg, 'uDefFactor'),
      metricMode: gl.getUniformLocation(solidProg, 'uMetricMode'),
      creepMultiplier: gl.getUniformLocation(solidProg, 'uCreepMultiplier'),
      strengthFactor: gl.getUniformLocation(solidProg, 'uStrengthFactor'),
      scalarLoadFactor: gl.getUniformLocation(solidProg, 'uScalarLoadFactor'),
      breakProgress: gl.getUniformLocation(solidProg, 'uBreakProgress'),
      breakStyle: gl.getUniformLocation(solidProg, 'uBreakStyle'),
      breakOrigin: gl.getUniformLocation(solidProg, 'uBreakOrigin'),
      breakAxis: gl.getUniformLocation(solidProg, 'uBreakAxis'),
      breakAngleMax: gl.getUniformLocation(solidProg, 'uBreakAngleMax'),
      breakDropVec: gl.getUniformLocation(solidProg, 'uBreakDropVec'),
      breakGapVec: gl.getUniformLocation(solidProg, 'uBreakGapVec'),
      pivotNeg: gl.getUniformLocation(solidProg, 'uPivotNeg'),
      pivotPos: gl.getUniformLocation(solidProg, 'uPivotPos'),
      maxDisp: gl.getUniformLocation(solidProg, 'uMaxDisp'),
      minPartDisp: gl.getUniformLocation(solidProg, 'uMinPartDisp'),
      camPos: gl.getUniformLocation(solidProg, 'uCamPos'),
      shadeMode: gl.getUniformLocation(solidProg, 'uShadeMode'),
      minVal: gl.getUniformLocation(solidProg, 'uMinVal'),
      maxVal: gl.getUniformLocation(solidProg, 'uMaxVal'),
      invert: gl.getUniformLocation(solidProg, 'uInvert'),
      solidColor: gl.getUniformLocation(solidProg, 'uSolidColor'),
      stops: [
        gl.getUniformLocation(solidProg, 'uStop0'),
        gl.getUniformLocation(solidProg, 'uStop1'),
        gl.getUniformLocation(solidProg, 'uStop2'),
        gl.getUniformLocation(solidProg, 'uStop3'),
        gl.getUniformLocation(solidProg, 'uStop4')
      ]
    };

    var uLine = {
      proj: gl.getUniformLocation(lineProg, 'uProj'),
      view: gl.getUniformLocation(lineProg, 'uView'),
      defFactor: gl.getUniformLocation(lineProg, 'uDefFactor'),
      breakProgress: gl.getUniformLocation(lineProg, 'uBreakProgress'),
      breakStyle: gl.getUniformLocation(lineProg, 'uBreakStyle'),
      breakOrigin: gl.getUniformLocation(lineProg, 'uBreakOrigin'),
      breakAxis: gl.getUniformLocation(lineProg, 'uBreakAxis'),
      breakAngleMax: gl.getUniformLocation(lineProg, 'uBreakAngleMax'),
      breakDropVec: gl.getUniformLocation(lineProg, 'uBreakDropVec'),
      breakGapVec: gl.getUniformLocation(lineProg, 'uBreakGapVec'),
      pivotNeg: gl.getUniformLocation(lineProg, 'uPivotNeg'),
      pivotPos: gl.getUniformLocation(lineProg, 'uPivotPos'),
      maxDisp: gl.getUniformLocation(lineProg, 'uMaxDisp'),
      minPartDisp: gl.getUniformLocation(lineProg, 'uMinPartDisp'),
      color: gl.getUniformLocation(lineProg, 'uColor')
    };

    var state = {
      dark: false,
      studioMesh: null,
      surfaceMesh: null,
      resultMeta: null,
      pickMode: null,
      pendingJointPart: null,
      supportPicks: [],
      loadPicks: [],
      hoverPick: null,
      hoverPart: null,
      parts: [],
      partById: {},
      joints: [],
      connectivity: null,
      triToPart: [],
      loadDirection: '-Z',
      metric: 'von_mises_mpa',
      scaleMode: 'auto',
      showGhost: false,
      recommendedScale: 1.0,
      fractureSplit: {
        active: false,
        style: null,
        criticalRatio: 1.0,
        origin: [0, 0, 0],
        normal: [1, 0, 0],
        axis: [0, 1, 0],
        dispDir: [0, 0, -1],
        gapVec: [0, 0, 0],
        dropVec: [0, 0, 0],
        pivotNeg: [0, 0, 0],
        pivotPos: [0, 0, 0],
        maxPartDisp: 1.0,
        minPartDisp: 0.0,
        criticalPartIndex: null,
        wallTriCount: 0
      },
      crackRibbons: [],
      lastRibbonSignature: '',
      ribbonHaloTriCount: 0,
      ribbonCoreTriCount: 0,
      loadFactor: 1.0,
      simMode: 'load_ramp',
      timelinePoints: [],
      timelineIndex: 0,
      timelinePoint: null,
      crackSegments: [],
      failedJointMarkers: [],
      jointMarkerHits: [],
      playing: false,
      playPhase: 0.0,
      lastFrameTs: 0,
      rafId: 0,
      dirty: true,
      yaw: -Math.PI * 0.65,
      pitch: 0.48,
      distance: 1800,
      target: [0, 0, 0],
      boundsRadius: 500,
      boundsMinZ: 0,
      triToFace: [],
      cadTriCount: 0,
      cadWireCount: 0,
      femTriCount: 0,
      femWireCount: 0,
      gridCount: 0,
      fps: 0,
      exportOverride: null
    };

    var cadVao = gl.createVertexArray();
    var cadPosBuf = gl.createBuffer();
    var cadNormBuf = gl.createBuffer();
    var cadZeroBuf = gl.createBuffer();

    var cadWireVao = gl.createVertexArray();
    var cadWireBuf = gl.createBuffer();
    var cadWireZeroBuf = gl.createBuffer();

    var femVao = gl.createVertexArray();
    var femPosBuf = gl.createBuffer();
    var femDispBuf = gl.createBuffer();
    var femNormBuf = gl.createBuffer();
    var femScalBuf = gl.createBuffer();
    var femBreakBuf = gl.createBuffer();

    var femWireVao = gl.createVertexArray();
    var femWireBuf = gl.createBuffer();
    var femWireDispBuf = gl.createBuffer();
    var femWireBreakBuf = gl.createBuffer();

    var splitWallVao = gl.createVertexArray();
    var splitWallPosBuf = gl.createBuffer();
    var splitWallDispBuf = gl.createBuffer();
    var splitWallNormBuf = gl.createBuffer();
    var splitWallBreakBuf = gl.createBuffer();

    var crackHaloVao = gl.createVertexArray();
    var crackHaloPosBuf = gl.createBuffer();
    var crackHaloDispBuf = gl.createBuffer();
    var crackHaloNormBuf = gl.createBuffer();
    var crackHaloBreakBuf = gl.createBuffer();

    var crackCoreVao = gl.createVertexArray();
    var crackCorePosBuf = gl.createBuffer();
    var crackCoreDispBuf = gl.createBuffer();
    var crackCoreNormBuf = gl.createBuffer();
    var crackCoreBreakBuf = gl.createBuffer();

    var gridVao = gl.createVertexArray();
    var gridBuf = gl.createBuffer();
    var gridZeroBuf = gl.createBuffer();

    var dynLineVao = gl.createVertexArray();
    var dynLineBuf = gl.createBuffer();
    var dynLineZeroBuf = gl.createBuffer();

    var dynFillVao = gl.createVertexArray();
    var dynFillPosBuf = gl.createBuffer();
    var dynFillNormBuf = gl.createBuffer();
    var dynFillZeroBuf = gl.createBuffer();

    var crackVao = gl.createVertexArray();
    var crackPosBuf = gl.createBuffer();
    var crackDispBuf = gl.createBuffer();

    function bindStaticAttribs(vao, posBuf, dispBuf, normBuf, scalBuf, breakBuf) {
      gl.bindVertexArray(vao);
      gl.bindBuffer(gl.ARRAY_BUFFER, posBuf);
      gl.enableVertexAttribArray(0);
      gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 0, 0);

      gl.bindBuffer(gl.ARRAY_BUFFER, dispBuf);
      gl.enableVertexAttribArray(1);
      gl.vertexAttribPointer(1, 3, gl.FLOAT, false, 0, 0);

      if (normBuf) {
        gl.bindBuffer(gl.ARRAY_BUFFER, normBuf);
        gl.enableVertexAttribArray(2);
        gl.vertexAttribPointer(2, 3, gl.FLOAT, false, 0, 0);
      } else {
        gl.disableVertexAttribArray(2);
        gl.vertexAttrib3f(2, 0.0, 0.0, 1.0);
      }
      if (scalBuf) {
        gl.bindBuffer(gl.ARRAY_BUFFER, scalBuf);
        gl.enableVertexAttribArray(3);
        gl.vertexAttribPointer(3, 3, gl.FLOAT, false, 0, 0);
      } else {
        gl.disableVertexAttribArray(3);
        gl.vertexAttrib3f(3, 0.0, 0.0, 15.0);
      }
      if (breakBuf) {
        gl.bindBuffer(gl.ARRAY_BUFFER, breakBuf);
        gl.enableVertexAttribArray(4);
        gl.vertexAttribPointer(4, 1, gl.FLOAT, false, 0, 0);
      } else {
        gl.disableVertexAttribArray(4);
        gl.vertexAttrib1f(4, 0.0);
      }
      gl.bindVertexArray(null);
    }

    function bindLineAttribs(vao, posBuf, dispBuf, breakBuf) {
      gl.bindVertexArray(vao);
      gl.bindBuffer(gl.ARRAY_BUFFER, posBuf);
      gl.enableVertexAttribArray(0);
      gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 0, 0);

      gl.bindBuffer(gl.ARRAY_BUFFER, dispBuf);
      gl.enableVertexAttribArray(1);
      gl.vertexAttribPointer(1, 3, gl.FLOAT, false, 0, 0);

      if (breakBuf) {
        gl.bindBuffer(gl.ARRAY_BUFFER, breakBuf);
        gl.enableVertexAttribArray(2);
        gl.vertexAttribPointer(2, 1, gl.FLOAT, false, 0, 0);
      } else {
        gl.disableVertexAttribArray(2);
        gl.vertexAttrib1f(2, 0.0);
      }
      gl.bindVertexArray(null);
    }

    function computeBounds(verts) {
      if (!verts || !verts.length) {
        state.target = [0, 0, 0];
        state.boundsRadius = 500;
        state.boundsMinZ = 0;
        return;
      }
      var minX = Infinity, minY = Infinity, minZ = Infinity;
      var maxX = -Infinity, maxY = -Infinity, maxZ = -Infinity;
      for (var i = 0; i < verts.length; i++) {
        var v = verts[i];
        if (v[0] < minX) minX = v[0];
        if (v[1] < minY) minY = v[1];
        if (v[2] < minZ) minZ = v[2];
        if (v[0] > maxX) maxX = v[0];
        if (v[1] > maxY) maxY = v[1];
        if (v[2] > maxZ) maxZ = v[2];
      }
      state.target = [(minX + maxX) * 0.5, (minY + maxY) * 0.5, (minZ + maxZ) * 0.5];
      state.boundsRadius = Math.max(10, Math.hypot(maxX - minX, maxY - minY, maxZ - minZ) * 0.5);
      state.boundsMinZ = minZ;
    }

    function rebuildGrid() {
      var r = Math.max(100, state.boundsRadius * 2.2);
      var step = Math.pow(10, Math.max(1, Math.floor(Math.log10(r / 4))));
      var span = Math.ceil(r / step) * step;
      var cx = Math.round(state.target[0] / step) * step;
      var cy = Math.round(state.target[1] / step) * step;
      var z = state.boundsMinZ - Math.max(0.5, state.boundsRadius * 0.01);

      var pts = [];
      for (var d = -span; d <= span + 0.001; d += step) {
        pts.push(cx + d, cy - span, z, cx + d, cy + span, z);
        pts.push(cx - span, cy + d, z, cx + span, cy + d, z);
      }
      var arr = new Float32Array(pts);
      var zero = new Float32Array(arr.length);
      state.gridCount = pts.length / 3;
      gl.bindBuffer(gl.ARRAY_BUFFER, gridBuf);
      gl.bufferData(gl.ARRAY_BUFFER, arr, gl.STATIC_DRAW);
      gl.bindBuffer(gl.ARRAY_BUFFER, gridZeroBuf);
      gl.bufferData(gl.ARRAY_BUFFER, zero, gl.STATIC_DRAW);
      bindLineAttribs(gridVao, gridBuf, gridZeroBuf);
    }

    function buildFlatTriArrays(verts, tris, disps, scalars) {
      var n = tris.length;
      var pos = new Float32Array(n * 9);
      var norm = new Float32Array(n * 9);
      var disp = new Float32Array(n * 9);
      var scal = scalars ? new Float32Array(n * 9) : null;

      for (var i = 0; i < n; i++) {
        var tri = tris[i];
        var a = verts[tri[0]] || [0, 0, 0];
        var b = verts[tri[1]] || [0, 0, 0];
        var c = verts[tri[2]] || [0, 0, 0];
        var u1x = b[0] - a[0], u1y = b[1] - a[1], u1z = b[2] - a[2];
        var u2x = c[0] - a[0], u2y = c[1] - a[1], u2z = c[2] - a[2];
        var nx = u1y * u2z - u1z * u2y;
        var ny = u1z * u2x - u1x * u2z;
        var nz = u1x * u2y - u1y * u2x;
        var nl = Math.hypot(nx, ny, nz);
        if (nl > 1e-9) {
          nx /= nl; ny /= nl; nz /= nl;
        } else {
          nx = 0; ny = 0; nz = 1;
        }
        var base = i * 9;
        pos[base] = a[0]; pos[base + 1] = a[1]; pos[base + 2] = a[2];
        pos[base + 3] = b[0]; pos[base + 4] = b[1]; pos[base + 5] = b[2];
        pos[base + 6] = c[0]; pos[base + 7] = c[1]; pos[base + 8] = c[2];

        for (var k = 0; k < 3; k++) {
          norm[base + k * 3] = nx;
          norm[base + k * 3 + 1] = ny;
          norm[base + k * 3 + 2] = nz;
        }

        if (disps) {
          var da = disps[tri[0]] || [0, 0, 0];
          var db = disps[tri[1]] || [0, 0, 0];
          var dc = disps[tri[2]] || [0, 0, 0];
          disp[base] = da[0]; disp[base + 1] = da[1]; disp[base + 2] = da[2];
          disp[base + 3] = db[0]; disp[base + 4] = db[1]; disp[base + 5] = db[2];
          disp[base + 6] = dc[0]; disp[base + 7] = dc[1]; disp[base + 8] = dc[2];
        }

        if (scal && scalars) {
          var vmArr = scalars.von_mises_mpa || [];
          var dArr = scalars.displacement_mm || [];
          var sfArr = scalars.safety_factor || [];
          for (var j = 0; j < 3; j++) {
            var vi = tri[j];
            scal[base + j * 3] = vmArr[vi] != null ? Number(vmArr[vi]) : 0.0;
            scal[base + j * 3 + 1] = dArr[vi] != null ? Number(dArr[vi]) : 0.0;
            scal[base + j * 3 + 2] = sfArr[vi] != null ? Number(sfArr[vi]) : 15.0;
          }
        }
      }
      return { pos: pos, norm: norm, disp: disp, scal: scal };
    }

    function normalizeStudioMeshInput(rawMesh, assemblyMeta) {
      if (!rawMesh || typeof rawMesh !== 'object') return null;
      if (Array.isArray(rawMesh.vertices_mm) && Array.isArray(rawMesh.triangles)) {
        return rawMesh;
      }
      var partList = Array.isArray(rawMesh.parts)
        ? rawMesh.parts
        : (assemblyMeta && Array.isArray(assemblyMeta.parts) ? assemblyMeta.parts : null);
      if (!partList || !partList.length) return rawMesh;

      var verts = [];
      var tris = [];
      var faces = [];
      var edges = [];
      var mergedParts = [];

      for (var pi = 0; pi < partList.length; pi++) {
        var part = partList[pi];
        var pm = (part && part.mesh && Array.isArray(part.mesh.vertices_mm)) ? part.mesh : part;
        if (!pm || !Array.isArray(pm.vertices_mm) || !Array.isArray(pm.triangles)) continue;
        var vOffset = verts.length;
        var tOffset = tris.length;
        var pid = partIdOf(part, pi);
        var pname = part.name || part.part_name || ('Bagian ' + (pi + 1));

        for (var vi = 0; vi < pm.vertices_mm.length; vi++) {
          verts.push(pm.vertices_mm[vi]);
        }
        for (var ti = 0; ti < pm.triangles.length; ti++) {
          var tr = pm.triangles[ti];
          tris.push([tr[0] + vOffset, tr[1] + vOffset, tr[2] + vOffset]);
        }
        var pFaces = pm.pickable_faces || [];
        for (var fi = 0; fi < pFaces.length; fi++) {
          var pf = Object.assign({}, pFaces[fi]);
          pf.part_id = pf.part_id != null ? String(pf.part_id) : pid;
          if (pf.tri_start != null) pf.tri_start = Number(pf.tri_start) + tOffset;
          faces.push(pf);
        }
        var pEdges = pm.pickable_edges || [];
        for (var ei = 0; ei < pEdges.length; ei++) {
          var pe = Object.assign({}, pEdges[ei]);
          pe.part_id = pe.part_id != null ? String(pe.part_id) : pid;
          edges.push(pe);
        }
        mergedParts.push(Object.assign({}, part, {
          part_id: pid,
          name: pname,
          tri_start: tOffset,
          tri_count: pm.triangles.length
        }));
      }

      if (!verts.length || !tris.length) return rawMesh;
      return Object.assign({}, rawMesh, {
        vertices_mm: verts,
        triangles: tris,
        pickable_faces: faces,
        pickable_edges: edges,
        parts: mergedParts
      });
    }

    function buildPartIndexFromMesh(mesh, assemblyMeta) {
      state.parts = [];
      state.partById = {};
      state.triToPart = [];
      if (!mesh || !Array.isArray(mesh.triangles)) return;

      var verts = mesh.vertices_mm || [];
      var tris = mesh.triangles;
      var triCount = tris.length;
      state.triToPart = new Array(triCount);

      var rawParts = [];
      if (Array.isArray(mesh.parts) && mesh.parts.length) {
        rawParts = mesh.parts;
      } else if (assemblyMeta && Array.isArray(assemblyMeta.parts) && assemblyMeta.parts.length) {
        rawParts = assemblyMeta.parts;
      }

      if (rawParts.length) {
        for (var pi = 0; pi < rawParts.length; pi++) {
          var rp = rawParts[pi];
          var pid = partIdOf(rp, pi);
          var entry = {
            part_id: pid,
            name: rp.name || rp.part_name || rp.label || ('Bagian ' + (pi + 1)),
            tri_start: rp.tri_start != null ? Number(rp.tri_start) : null,
            tri_count: rp.tri_count != null ? Number(rp.tri_count) : null,
            ignored: Boolean(rp.ignored),
            floating: Boolean(rp.floating || rp.disconnected || rp.connected === false),
            triIndices: [],
            contiguous: false,
            center: [0, 0, 0]
          };
          state.parts.push(entry);
          state.partById[pid] = entry;
          if (entry.tri_start != null && entry.tri_count > 0) {
            entry.contiguous = true;
            for (var t = entry.tri_start; t < entry.tri_start + entry.tri_count && t < triCount; t++) {
              state.triToPart[t] = pi;
              entry.triIndices.push(t);
            }
          }
        }
      }

      // Fill missing tri->part mappings from pickable_faces if faces carry part_id
      var faces = mesh.pickable_faces || [];
      for (var fi = 0; fi < faces.length; fi++) {
        var f = faces[fi];
        if (f.part_id == null || f.tri_start == null || !f.tri_count) continue;
        var fPid = String(f.part_id);
        var pObj = state.partById[fPid];
        if (!pObj) {
          pObj = {
            part_id: fPid,
            name: f.part_name || fPid,
            tri_start: null,
            tri_count: null,
            ignored: false,
            floating: false,
            triIndices: [],
            contiguous: false,
            center: [0, 0, 0]
          };
          state.parts.push(pObj);
          state.partById[fPid] = pObj;
        }
        var pIdx = state.parts.indexOf(pObj);
        for (var ft = Number(f.tri_start); ft < Number(f.tri_start) + Number(f.tri_count) && ft < triCount; ft++) {
          if (state.triToPart[ft] == null) {
            state.triToPart[ft] = pIdx;
            pObj.triIndices.push(ft);
          }
        }
      }

      // Compute centers per part from their triangles
      for (var i = 0; i < state.parts.length; i++) {
        var part = state.parts[i];
        if (!part.triIndices.length) continue;
        var minX = Infinity, minY = Infinity, minZ = Infinity;
        var maxX = -Infinity, maxY = -Infinity, maxZ = -Infinity;
        for (var ti = 0; ti < part.triIndices.length; ti++) {
          var tr = tris[part.triIndices[ti]];
          if (!tr) continue;
          for (var k = 0; k < 3; k++) {
            var v = verts[tr[k]];
            if (!v) continue;
            if (v[0] < minX) minX = v[0];
            if (v[1] < minY) minY = v[1];
            if (v[2] < minZ) minZ = v[2];
            if (v[0] > maxX) maxX = v[0];
            if (v[1] > maxY) maxY = v[1];
            if (v[2] > maxZ) maxZ = v[2];
          }
        }
        if (Number.isFinite(minX)) {
          part.center = [(minX + maxX) * 0.5, (minY + maxY) * 0.5, (minZ + maxZ) * 0.5];
        }
      }
    }

    function syncAssemblyMeta(assembly) {
      if (!assembly || typeof assembly !== 'object') return;
      state.joints = Array.isArray(assembly.joints) ? assembly.joints : [];
      state.connectivity = assembly.connectivity || null;

      var disconnectedSet = {};
      if (state.connectivity && state.connectivity.connected === false) {
        var dIds = state.connectivity.disconnected_part_ids || state.connectivity.floating_part_ids || [];
        if (Array.isArray(dIds)) {
          for (var di = 0; di < dIds.length; di++) {
            disconnectedSet[String(dIds[di])] = true;
          }
        }
      }

      var partsList = Array.isArray(assembly.parts) ? assembly.parts : [];
      for (var i = 0; i < partsList.length; i++) {
        var ap = partsList[i];
        var pid = partIdOf(ap, i);
        var target = state.partById[pid];
        if (!target) {
          target = {
            part_id: pid,
            name: ap.name || ap.part_name || ('Bagian ' + (i + 1)),
            tri_start: ap.tri_start != null ? Number(ap.tri_start) : null,
            tri_count: ap.tri_count != null ? Number(ap.tri_count) : null,
            ignored: false,
            floating: false,
            triIndices: [],
            contiguous: false,
            center: [0, 0, 0]
          };
          state.parts.push(target);
          state.partById[pid] = target;
        }
        if (ap.name || ap.part_name) {
          target.name = ap.name || ap.part_name;
        }
        target.ignored = Boolean(ap.ignored);
        target.floating = Boolean(
          disconnectedSet[pid] ||
          ap.floating ||
          ap.disconnected ||
          ap.connected === false ||
          ap.is_connected === false
        );
      }

      if (state.connectivity && state.connectivity.connected === false) {
        for (var j = 0; j < state.parts.length; j++) {
          var pt = state.parts[j];
          if (disconnectedSet[pt.part_id]) pt.floating = true;
        }
      }
    }

    function uploadStudioModel(rawMesh, assemblyMeta) {
      var mesh = normalizeStudioMeshInput(rawMesh, assemblyMeta);
      state.studioMesh = mesh;
      state.triToFace = [];
      state.hoverPick = null;
      state.hoverPart = null;
      if (!mesh || !Array.isArray(mesh.vertices_mm) || !Array.isArray(mesh.triangles)) {
        state.cadTriCount = 0;
        state.cadWireCount = 0;
        state.parts = [];
        state.partById = {};
        state.triToPart = [];
        state.dirty = true;
        return;
      }

      var verts = mesh.vertices_mm;
      var tris = mesh.triangles;
      state.triToFace = new Array(tris.length);
      var faces = mesh.pickable_faces || [];
      for (var fi = 0; fi < faces.length; fi++) {
        var f = faces[fi];
        var start = Number(f.tri_start || 0);
        var count = Number(f.tri_count || 0);
        for (var t = start; t < start + count && t < tris.length; t++) {
          state.triToFace[t] = fi;
        }
      }

      buildPartIndexFromMesh(mesh, assemblyMeta);
      if (assemblyMeta) syncAssemblyMeta(assemblyMeta);

      var built = buildFlatTriArrays(verts, tris, null, null);
      state.cadTriCount = tris.length * 3;
      gl.bindBuffer(gl.ARRAY_BUFFER, cadPosBuf);
      gl.bufferData(gl.ARRAY_BUFFER, built.pos, gl.STATIC_DRAW);
      gl.bindBuffer(gl.ARRAY_BUFFER, cadNormBuf);
      gl.bufferData(gl.ARRAY_BUFFER, built.norm, gl.STATIC_DRAW);
      gl.bindBuffer(gl.ARRAY_BUFFER, cadZeroBuf);
      gl.bufferData(gl.ARRAY_BUFFER, built.disp, gl.STATIC_DRAW);
      bindStaticAttribs(cadVao, cadPosBuf, cadZeroBuf, cadNormBuf, null);

      var edgePts = [];
      var edges = mesh.pickable_edges || [];
      for (var ei = 0; ei < edges.length; ei++) {
        var seg = edges[ei].segment_mm;
        if (seg && seg.length >= 2) {
          edgePts.push(seg[0][0], seg[0][1], seg[0][2], seg[1][0], seg[1][1], seg[1][2]);
        }
      }
      if (!edgePts.length) {
        for (var ti = 0; ti < tris.length; ti++) {
          var tr = tris[ti];
          var pa = verts[tr[0]], pb = verts[tr[1]], pc = verts[tr[2]];
          edgePts.push(pa[0], pa[1], pa[2], pb[0], pb[1], pb[2]);
          edgePts.push(pb[0], pb[1], pb[2], pc[0], pc[1], pc[2]);
          edgePts.push(pc[0], pc[1], pc[2], pa[0], pa[1], pa[2]);
        }
      }
      var edgeArr = new Float32Array(edgePts);
      var edgeZero = new Float32Array(edgeArr.length);
      state.cadWireCount = edgePts.length / 3;
      gl.bindBuffer(gl.ARRAY_BUFFER, cadWireBuf);
      gl.bufferData(gl.ARRAY_BUFFER, edgeArr, gl.STATIC_DRAW);
      gl.bindBuffer(gl.ARRAY_BUFFER, cadWireZeroBuf);
      gl.bufferData(gl.ARRAY_BUFFER, edgeZero, gl.STATIC_DRAW);
      bindLineAttribs(cadWireVao, cadWireBuf, cadWireZeroBuf);

      computeBounds(verts);
      rebuildGrid();
      setCameraPreset('iso');
      state.dirty = true;
    }

    function buildCrackSegmentsList(surfaceMesh, resultMeta) {
      state.crackSegments = [];
      var fracture = resultMeta && resultMeta.fracture;
      if (!fracture || !Array.isArray(fracture.crack_segments_mm)) return;

      var verts = (surfaceMesh && surfaceMesh.vertices_undeformed_mm) || [];
      var disps = (surfaceMesh && surfaceMesh.displacements_mm) || [];
      var rawSegs = fracture.crack_segments_mm;

      for (var i = 0; i < rawSegs.length; i++) {
        var seg = rawSegs[i];
        var a = null, b = null, da = null, db = null, threshold = 0.0;
        if (Array.isArray(seg) && seg.length >= 2) {
          a = pointFromAny(seg[0]);
          b = pointFromAny(seg[1]);
        } else if (seg && typeof seg === 'object') {
          if (seg.a_mm && seg.b_mm) {
            a = pointFromAny(seg.a_mm);
            b = pointFromAny(seg.b_mm);
            da = pointFromAny(seg.disp_a_mm);
            db = pointFromAny(seg.disp_b_mm);
          } else if (seg.start_mm && seg.end_mm) {
            a = pointFromAny(seg.start_mm);
            b = pointFromAny(seg.end_mm);
            da = pointFromAny(seg.start_disp_mm || seg.disp_a_mm);
            db = pointFromAny(seg.end_disp_mm || seg.disp_b_mm);
          } else if (Array.isArray(seg.points_mm) && seg.points_mm.length >= 2) {
            a = pointFromAny(seg.points_mm[0]);
            b = pointFromAny(seg.points_mm[1]);
            if (Array.isArray(seg.displacements_mm) && seg.displacements_mm.length >= 2) {
              da = pointFromAny(seg.displacements_mm[0]);
              db = pointFromAny(seg.displacements_mm[1]);
            }
          } else if (Array.isArray(seg.segment_mm) && seg.segment_mm.length >= 2) {
            a = pointFromAny(seg.segment_mm[0]);
            b = pointFromAny(seg.segment_mm[1]);
          } else if (seg.p0 && seg.p1) {
            a = pointFromAny(seg.p0);
            b = pointFromAny(seg.p1);
            da = pointFromAny(seg.d0);
            db = pointFromAny(seg.d1);
          }
          if (seg.threshold_load_ratio != null) {
            threshold = Number(seg.threshold_load_ratio);
          } else if (seg.threshold_percent != null) {
            threshold = Number(seg.threshold_percent) / 100.0;
          }
        }
        if (!a || !b) continue;
        if (!da) da = nearestVertexDisp(a, verts, disps);
        if (!db) db = nearestVertexDisp(b, verts, disps);
        state.crackSegments.push({
          a: a,
          b: b,
          da: da,
          db: db,
          partIndex: (seg && seg.part_index != null) ? Number(seg.part_index) : null,
          threshold: Number.isFinite(threshold) ? threshold : 0.0
        });
      }
    }

    function getActiveCrackSegments() {
      if (!state.surfaceMesh || !state.crackSegments.length) return [];
      if (state.simMode === 'timeline') {
        if (!state.timelinePoint || !state.timelinePoint.crack_active) {
          return [];
        }
        return state.crackSegments;
      }
      var active = [];
      for (var i = 0; i < state.crackSegments.length; i++) {
        if (state.loadFactor + 1e-6 >= state.crackSegments[i].threshold) {
          active.push(state.crackSegments[i]);
        }
      }
      return active;
    }

    function buildJaggedFractureAndRibbons(surfaceMesh, resultMeta, built) {
      var fracture = resultMeta && resultMeta.fracture;
      var summary = resultMeta && resultMeta.summary;
      var verts = (surfaceMesh && surfaceMesh.vertices_undeformed_mm) || [];
      var disps = (surfaceMesh && surfaceMesh.displacements_mm) || [];
      var tris = (surfaceMesh && surfaceMesh.triangles) || [];
      var triCount = tris.length;
      var breakArr = new Float32Array(triCount * 3);

      state.fractureSplit = {
        active: false,
        style: null,
        criticalRatio: 1.0,
        origin: [0, 0, 0],
        normal: [1, 0, 0],
        axis: [0, 1, 0],
        dispDir: [0, 0, -1],
        gapVec: [0, 0, 0],
        dropVec: [0, 0, 0],
        pivotNeg: [0, 0, 0],
        pivotPos: [0, 0, 0],
        maxPartDisp: 1.0,
        minPartDisp: 0.0,
        criticalPartIndex: null,
        wallTriCount: 0
      };
      state.crackRibbons = [];
      state.failedJointMarkers = [];
      state.lastRibbonSignature = '';
      state.ribbonHaloTriCount = 0;
      state.ribbonCoreTriCount = 0;

      if (!triCount || !verts.length) return { breakArr: breakArr, edgeBreakArr: null };

      var isJointFailure = Boolean(fracture && (
        fracture.failure_cause === 'joint_failure' ||
        fracture.mode === 'joint_separation' ||
        fracture.fracture_style === 'joint_separation'
      ));
      var isExplicitSolid = Boolean(
        fracture &&
        fracture.available !== false &&
        !isJointFailure &&
        (
          fracture.crack_origin_mm ||
          (Array.isArray(fracture.crack_segments_mm) && fracture.crack_segments_mm.length) ||
          (Array.isArray(fracture.failure_zone_triangle_indices) && fracture.failure_zone_triangle_indices.length)
        )
      );

      var isVFold = !!(fracture && fracture.fracture_style === 'center_vfold');
      var critPartIdx = (fracture && fracture.critical_part_index != null) ? Number(fracture.critical_part_index) : null;
      if (critPartIdx !== null && !Number.isFinite(critPartIdx)) critPartIdx = null;
      var vertParts = (surfaceMesh && Array.isArray(surfaceMesh.vertex_part_indices) && surfaceMesh.vertex_part_indices.length === verts.length)
        ? surfaceMesh.vertex_part_indices
        : null;

      if (isExplicitSolid && critPartIdx === null && vertParts !== null) {
        if (Array.isArray(fracture.crack_segments_mm) && fracture.crack_segments_mm.length > 0) {
          var firstSeg = fracture.crack_segments_mm[0];
          if (firstSeg && firstSeg.part_index != null && Number.isFinite(Number(firstSeg.part_index))) {
            critPartIdx = Number(firstSeg.part_index);
          }
        }
        if (critPartIdx === null && Array.isArray(fracture.failure_zone_triangle_indices) && fracture.failure_zone_triangle_indices.length > 0) {
          var fzIdx0 = Number(fracture.failure_zone_triangle_indices[0]);
          if (Number.isFinite(fzIdx0) && tris[fzIdx0]) {
            var vp0 = vertParts[tris[fzIdx0][0]];
            if (vp0 != null && Number.isFinite(Number(vp0))) critPartIdx = Number(vp0);
          }
        }
      }

      var filterByPart = (critPartIdx !== null && vertParts !== null);

      var minSf = summary && summary.min_safety_factor != null ? Number(summary.min_safety_factor) : 99.0;
      var critRatio = (fracture && fracture.critical_load_ratio != null)
        ? Number(fracture.critical_load_ratio)
        : Math.max(0.001, Math.min(0.999, minSf));

      var spanL = Math.max(40.0, state.boundsRadius * 2.0);
      var triSides = new Uint8Array(triCount);
      var splitActive = false;
      var negSide = isVFold ? 2 : 0;
      var posSide = 1;
      var detachedSet = new Set();
      var fullyDetachedSet = new Set();
      var origin = null;

      if (isJointFailure) {
        var jointFailures = (fracture && Array.isArray(fracture.joint_failures)) ? fracture.joint_failures : [];
        var primaryJoint = null;
        for (var jfi = 0; jfi < jointFailures.length; jfi++) {
          var jf = jointFailures[jfi];
          if (!jf || typeof jf !== 'object') continue;
          if (jf.detached_part_index != null && Number.isFinite(Number(jf.detached_part_index))) {
            var jfPartIdx = Number(jf.detached_part_index);
            detachedSet.add(jfPartIdx);
            if (jf.is_fully_detached === true) {
              fullyDetachedSet.add(jfPartIdx);
              if (!primaryJoint || primaryJoint.is_fully_detached !== true) primaryJoint = jf;
            }
          }

          var rawFasteners = Array.isArray(jf.fastener_points_mm) ? jf.fastener_points_mm : [];
          var fastenerPoints = [];
          var fastenerDisps = [];
          for (var fpi = 0; fpi < rawFasteners.length; fpi++) {
            var fp = pointFromAny(rawFasteners[fpi]);
            if (fp) {
              fastenerPoints.push(fp);
              fastenerDisps.push(nearestVertexDisp(fp, verts, disps));
            }
          }

          var rawOutlines = Array.isArray(jf.contact_outline_segments_mm) ? jf.contact_outline_segments_mm : [];
          var outlineSegments = [];
          var outlineDisps = [];
          for (var oli = 0; oli < rawOutlines.length; oli++) {
            var seg = rawOutlines[oli];
            if (!Array.isArray(seg) || seg.length < 2) continue;
            var p0 = pointFromAny(seg[0]);
            var p1 = pointFromAny(seg[1]);
            if (!p0 || !p1) continue;
            outlineSegments.push(p0[0], p0[1], p0[2], p1[0], p1[1], p1[2]);
            var d0 = nearestVertexDisp(p0, verts, disps);
            var d1 = nearestVertexDisp(p1, verts, disps);
            outlineDisps.push(d0[0], d0[1], d0[2], d1[0], d1[1], d1[2]);
          }

          var jfCenter = pointFromAny(jf.contact_center_mm);
          if (!jfCenter && fastenerPoints.length > 0) {
            jfCenter = fastenerPoints[0].slice();
          } else if (!jfCenter && outlineSegments.length >= 6) {
            jfCenter = [
              (outlineSegments[0] + outlineSegments[3]) * 0.5,
              (outlineSegments[1] + outlineSegments[4]) * 0.5,
              (outlineSegments[2] + outlineSegments[5]) * 0.5
            ];
          }
          if (!jfCenter) jfCenter = [0, 0, 0];

          var jfNormal = vecNorm(pointFromAny(jf.contact_normal) || [1, 0, 0]);
          var rawSf = jf.joint_sf != null ? Number(jf.joint_sf) : critRatio;
          var jfThreshold = Math.max(0.001, Math.min(0.999, Number.isFinite(rawSf) ? rawSf : critRatio));

          state.failedJointMarkers.push({
            jointId: jf.joint_id != null ? String(jf.joint_id) : ('joint_' + jfi),
            center: jfCenter,
            centerDisp: nearestVertexDisp(jfCenter, verts, disps),
            normal: jfNormal,
            fastenerPoints: fastenerPoints,
            fastenerDisps: fastenerDisps,
            outlineSegments: outlineSegments,
            outlineDisps: outlineDisps,
            threshold: jfThreshold
          });
        }

        if (!primaryJoint && jointFailures.length > 0) {
          primaryJoint = jointFailures[0];
        }

        if (state.failedJointMarkers.length === 0 && state.crackSegments.length > 0) {
          for (var lci = 0; lci < state.crackSegments.length; lci++) {
            var lcs = state.crackSegments[lci];
            var lCenter = [
              (lcs.a[0] + lcs.b[0]) * 0.5,
              (lcs.a[1] + lcs.b[1]) * 0.5,
              (lcs.a[2] + lcs.b[2]) * 0.5
            ];
            var lThreshRaw = (lcs.threshold != null && Number.isFinite(lcs.threshold) && lcs.threshold > 0)
              ? lcs.threshold
              : critRatio;
            var lThresh = Math.max(0.001, Math.min(0.999, lThreshRaw));
            state.failedJointMarkers.push({
              jointId: 'legacy_crack_' + lci,
              center: lCenter,
              centerDisp: [(lcs.da[0] + lcs.db[0]) * 0.5, (lcs.da[1] + lcs.db[1]) * 0.5, (lcs.da[2] + lcs.db[2]) * 0.5],
              normal: [1, 0, 0],
              fastenerPoints: [],
              fastenerDisps: [],
              outlineSegments: [lcs.a[0], lcs.a[1], lcs.a[2], lcs.b[0], lcs.b[1], lcs.b[2]],
              outlineDisps: [lcs.da[0], lcs.da[1], lcs.da[2], lcs.db[0], lcs.db[1], lcs.db[2]],
              threshold: lThresh
            });
          }
        }

        var jOrigin = (primaryJoint && pointFromAny(primaryJoint.contact_center_mm)) ||
          (state.failedJointMarkers.length > 0 ? state.failedJointMarkers[0].center : null) ||
          [0, 0, 0];
        origin = jOrigin;

        var jNormal = vecNorm((primaryJoint && pointFromAny(primaryJoint.contact_normal)) || [1, 0, 0]);
        var jDispDir = vecNorm((primaryJoint && pointFromAny(primaryJoint.separation_dir)) || [0, 0, -1]);
        var rawJAxis = vecCross(jNormal, jDispDir);
        var jAxisLen = Math.hypot(rawJAxis[0], rawJAxis[1], rawJAxis[2]);
        var jAxis = jAxisLen > 1e-6 ? vecNorm(rawJAxis) : [0, 1, 0];

        var detachedTriCount = 0;
        if (vertParts !== null && detachedSet.size > 0) {
          for (var tiJ = 0; tiJ < triCount; tiJ++) {
            var trJ = tris[tiJ];
            var dVotes = 0;
            for (var vi = 0; vi < 3; vi++) {
              var vpJ = vertParts[trJ[vi]];
              if (vpJ != null && detachedSet.has(Number(vpJ))) dVotes++;
            }
            if (dVotes >= 2) {
              var jointSideCode = (fullyDetachedSet.has(Number(vertParts[trJ[0]])) || fullyDetachedSet.has(Number(vertParts[trJ[1]])) || fullyDetachedSet.has(Number(vertParts[trJ[2]]))) ? 2.0 : 1.0;
              triSides[tiJ] = posSide;
              breakArr[tiJ * 3] = jointSideCode;
              breakArr[tiJ * 3 + 1] = jointSideCode;
              breakArr[tiJ * 3 + 2] = jointSideCode;
              detachedTriCount++;
            }
          }
        }

        state.fractureSplit.style = 'joint_separation';
        if (vertParts !== null && detachedSet.size > 0 && detachedTriCount > 0) {
          state.fractureSplit.active = true;
          state.fractureSplit.criticalRatio = critRatio;
          state.fractureSplit.origin = jOrigin;
          state.fractureSplit.normal = jNormal;
          state.fractureSplit.dispDir = jDispDir;
          state.fractureSplit.axis = jAxis;
          state.fractureSplit.gapVec = vecScale(jNormal, Math.max(4.0, spanL * 0.012));
          state.fractureSplit.dropVec = vecScale(jDispDir, Math.max(6.0, spanL * 0.018));
          state.fractureSplit.criticalPartIndex = Array.from(detachedSet)[0];
        } else {
          breakArr.fill(0.0);
          state.fractureSplit.active = false;
        }
      } else if (isExplicitSolid && minSf < 1.0) {
        origin = fracture && pointFromAny(fracture.crack_origin_mm);
        if (!origin && state.crackSegments.length > 0) {
          origin = [
            (state.crackSegments[0].a[0] + state.crackSegments[0].b[0]) * 0.5,
            (state.crackSegments[0].a[1] + state.crackSegments[0].b[1]) * 0.5,
            (state.crackSegments[0].a[2] + state.crackSegments[0].b[2]) * 0.5
          ];
        }
        if (!origin && fracture && Array.isArray(fracture.failure_zone_triangle_indices) && fracture.failure_zone_triangle_indices.length) {
          var fzTri = tris[fracture.failure_zone_triangle_indices[0]];
          if (fzTri) {
            var va = verts[fzTri[0]] || [0, 0, 0], vb = verts[fzTri[1]] || [0, 0, 0], vc = verts[fzTri[2]] || [0, 0, 0];
            origin = [(va[0] + vb[0] + vc[0]) / 3, (va[1] + vb[1] + vc[1]) / 3, (va[2] + vb[2] + vc[2]) / 3];
          }
        }
        if (!origin && summary && summary.markers && pointFromAny(summary.markers.max_stress_mm)) {
          origin = pointFromAny(summary.markers.max_stress_mm);
        }

        var planeNormal = (fracture && pointFromAny(fracture.crack_plane_normal)) || null;
        var dispDir = (fracture && pointFromAny(fracture.detached_side_displacement_dir)) || [0, 0, -1];
        if (!planeNormal && origin && summary && summary.markers && pointFromAny(summary.markers.max_displacement_mm)) {
          var dPos = pointFromAny(summary.markers.max_displacement_mm);
          var spanV = vecSub(dPos, origin);
          var orthoV = vecSub(spanV, vecScale(dispDir, vecDot(spanV, dispDir)));
          planeNormal = vecNorm(Math.hypot(orthoV[0], orthoV[1], orthoV[2]) > 1.0 ? orthoV : spanV);
        }
        if (!planeNormal) planeNormal = [1, 0, 0];

        var hingeAxis = (fracture && pointFromAny(fracture.hinge_axis)) || vecNorm(vecCross(planeNormal, dispDir));

        if (origin) {
          var n = vecNorm(planeNormal);
          var minProj = Infinity, maxProj = -Infinity;
          var partMinDisp = Infinity, partMaxDisp = 0.0;
          for (var pv = 0; pv < verts.length; pv++) {
            if (filterByPart && vertParts[pv] !== critPartIdx) continue;
            var pVal = vecDot(verts[pv] || [0, 0, 0], n);
            if (pVal < minProj) minProj = pVal;
            if (pVal > maxProj) maxProj = pVal;
            var dv = disps[pv] || [0, 0, 0];
            var dMag = Math.hypot(dv[0], dv[1], dv[2]);
            if (dMag < partMinDisp) partMinDisp = dMag;
            if (dMag > partMaxDisp) partMaxDisp = dMag;
          }
          var origProj = vecDot(origin, n);
          var projSpan = maxProj - minProj;
          var splitOrigin = origin;
          if (Number.isFinite(projSpan) && projSpan > 1e-3) {
            var targetProj = Math.max(minProj + projSpan * 0.08, Math.min(maxProj - projSpan * 0.08, origProj));
            splitOrigin = vecAdd(origin, vecScale(n, targetProj - origProj));
          }

          var upSeed = Math.abs(n[2]) < 0.9 ? [0, 0, 1] : [1, 0, 0];
          var t1 = vecNorm(vecCross(n, upSeed));
          var t2 = vecNorm(vecCross(n, t1));
          var f1 = (Math.PI * 5.0) / spanL;
          var f2 = (Math.PI * 13.0) / spanL;
          var f3 = (Math.PI * 23.0) / spanL;
          var amp = Math.max(4.0, spanL * 0.028);

          var sideNegCount = 0, sidePosCount = 0;
          for (var ti = 0; ti < triCount; ti++) {
            var tr = tris[ti];
            if (filterByPart && vertParts[tr[0]] !== critPartIdx) {
              triSides[ti] = 0;
              breakArr[ti * 3] = 0.0;
              breakArr[ti * 3 + 1] = 0.0;
              breakArr[ti * 3 + 2] = 0.0;
              continue;
            }
            var pa = verts[tr[0]] || [0, 0, 0];
            var pb = verts[tr[1]] || [0, 0, 0];
            var pc = verts[tr[2]] || [0, 0, 0];
            var cx = (pa[0] + pb[0] + pc[0]) / 3.0;
            var cy = (pa[1] + pb[1] + pc[1]) / 3.0;
            var cz = (pa[2] + pb[2] + pc[2]) / 3.0;
            var rel = [cx - splitOrigin[0], cy - splitOrigin[1], cz - splitOrigin[2]];
            var projN = vecDot(rel, n);
            var u = vecDot(rel, t1);
            var v = vecDot(rel, t2);
            var jag = amp * (0.52 * Math.sin(u * f1 + 0.4) + 0.30 * Math.cos(u * f2 + 1.7) + 0.18 * Math.sin(v * f3 + 0.9));
            var side = (projN + jag) >= 0.0 ? posSide : negSide;
            triSides[ti] = side;
            if (side === posSide) sidePosCount++;
            else sideNegCount++;
            breakArr[ti * 3] = side;
            breakArr[ti * 3 + 1] = side;
            breakArr[ti * 3 + 2] = side;
          }

          if (sideNegCount >= 2 && sidePosCount >= 2) {
            splitActive = true;
            var pNeg = (fracture && pointFromAny(fracture.pivot_neg_mm)) ||
              vecAdd(splitOrigin, vecScale(n, (Number.isFinite(minProj) ? minProj : origProj) - vecDot(splitOrigin, n)));
            var pPos = (fracture && pointFromAny(fracture.pivot_pos_mm)) ||
              vecAdd(splitOrigin, vecScale(n, (Number.isFinite(maxProj) ? maxProj : origProj) - vecDot(splitOrigin, n)));
            state.fractureSplit.active = true;
            state.fractureSplit.style = isVFold ? 'center_vfold' : 'cantilever_snap';
            state.fractureSplit.criticalRatio = critRatio;
            state.fractureSplit.origin = splitOrigin;
            state.fractureSplit.normal = n;
            state.fractureSplit.axis = vecNorm(hingeAxis);
            state.fractureSplit.dispDir = vecNorm(dispDir);
            state.fractureSplit.gapVec = vecScale(n, Math.max(6.0, spanL * 0.022));
            state.fractureSplit.dropVec = vecScale(vecNorm(dispDir), Math.max(8.0, spanL * 0.028));
            state.fractureSplit.pivotNeg = pNeg;
            state.fractureSplit.pivotPos = pPos;
            state.fractureSplit.maxPartDisp = Math.max(1e-4, partMaxDisp);
            state.fractureSplit.minPartDisp = Number.isFinite(partMinDisp) ? partMinDisp : 0.0;
            state.fractureSplit.criticalPartIndex = critPartIdx;
          } else {
            breakArr.fill(0.0);
          }
        }
      }

      // Build torn interior cross-section walls + seam crack ribbons where negSide meets posSide
      var wallPos = [];
      var wallDisp = [];
      var wallNorm = [];
      var wallBreak = [];
      var seamEdges = [];

      if (splitActive) {
        var edgeSideMap = new Map();
        for (var ti2 = 0; ti2 < triCount; ti2++) {
          var tr2 = tris[ti2];
          if (filterByPart && vertParts[tr2[0]] !== critPartIdx) continue;
          var s = triSides[ti2];
          var pairs = [[tr2[0], tr2[1]], [tr2[1], tr2[2]], [tr2[2], tr2[0]]];
          for (var ep = 0; ep < 3; ep++) {
            var uIdx = pairs[ep][0], vIdx = pairs[ep][1];
            var key = uIdx < vIdx ? (uIdx + ':' + vIdx) : (vIdx + ':' + uIdx);
            var rec = edgeSideMap.get(key);
            if (!rec) {
              edgeSideMap.set(key, {
                u: Math.min(uIdx, vIdx),
                v: Math.max(uIdx, vIdx),
                hasNeg: s === negSide,
                hasPos: s === posSide,
                tiNeg: s === negSide ? ti2 : -1,
                tiPos: s === posSide ? ti2 : -1
              });
            } else {
              if (s === negSide) { rec.hasNeg = true; if (rec.tiNeg < 0) rec.tiNeg = ti2; }
              else if (s === posSide) { rec.hasPos = true; if (rec.tiPos < 0) rec.tiPos = ti2; }
            }
          }
        }

        var seamVerts = [];
        edgeSideMap.forEach(function (rec) {
          if (!rec.hasNeg || !rec.hasPos) return;
          var p0 = verts[rec.u] || [0, 0, 0];
          var p1 = verts[rec.v] || [0, 0, 0];
          var d0 = disps[rec.u] || [0, 0, 0];
          var d1 = disps[rec.v] || [0, 0, 0];
          var nTri = [0, 0, 1];
          if (rec.tiNeg >= 0) {
            nTri = [built.norm[rec.tiNeg * 9], built.norm[rec.tiNeg * 9 + 1], built.norm[rec.tiNeg * 9 + 2]];
          }
          seamVerts.push({ p0: p0, p1: p1, d0: d0, d1: d1, nTri: nTri });
          seamEdges.push({ a: p0, b: p1, da: d0, db: d1, norm: nTri, threshold: critRatio, side: negSide, widthMult: 1.35 });
          seamEdges.push({ a: p0, b: p1, da: d0, db: d1, norm: nTri, threshold: critRatio, side: posSide, widthMult: 1.35 });
        });

        if (seamVerts.length > 0) {
          var dispUnit = state.fractureSplit.dispDir;
          var midAlongDisp = 0.0;
          for (var si = 0; si < seamVerts.length; si++) {
            midAlongDisp += vecDot(seamVerts[si].p0, dispUnit) + vecDot(seamVerts[si].p1, dispUnit);
          }
          midAlongDisp /= (seamVerts.length * 2.0);

          var nSplit = state.fractureSplit.normal;
          var pushWallStrip = function (p0, p1, d0, d1, sideVal, signDir) {
            var off0 = midAlongDisp - vecDot(p0, dispUnit);
            var off1 = midAlongDisp - vecDot(p1, dispUnit);
            var nudge = Math.max(0.4, spanL * 0.0008) * signDir;
            var q0 = [
              p0[0] + dispUnit[0] * off0 + nSplit[0] * nudge,
              p0[1] + dispUnit[1] * off0 + nSplit[1] * nudge,
              p0[2] + dispUnit[2] * off0 + nSplit[2] * nudge
            ];
            var q1 = [
              p1[0] + dispUnit[0] * off1 + nSplit[0] * nudge,
              p1[1] + dispUnit[1] * off1 + nSplit[1] * nudge,
              p1[2] + dispUnit[2] * off1 + nSplit[2] * nudge
            ];
            var wn = vecNorm(vecCross(vecSub(p1, p0), vecSub(q0, p0)));
            wallPos.push(p0[0], p0[1], p0[2], p1[0], p1[1], p1[2], q1[0], q1[1], q1[2]);
            wallDisp.push(d0[0], d0[1], d0[2], d1[0], d1[1], d1[2], d1[0], d1[1], d1[2]);
            wallPos.push(p0[0], p0[1], p0[2], q1[0], q1[1], q1[2], q0[0], q0[1], q0[2]);
            wallDisp.push(d0[0], d0[1], d0[2], d1[0], d1[1], d1[2], d0[0], d0[1], d0[2]);
            for (var k = 0; k < 6; k++) {
              wallNorm.push(wn[0], wn[1], wn[2]);
              wallBreak.push(sideVal);
            }
          };

          for (var wi = 0; wi < seamVerts.length; wi++) {
            var sv = seamVerts[wi];
            pushWallStrip(sv.p0, sv.p1, sv.d0, sv.d1, negSide, 1.0);
            pushWallStrip(sv.p0, sv.p1, sv.d0, sv.d1, posSide, -1.0);
          }
        }
      }

      state.fractureSplit.wallTriCount = wallPos.length / 3;
      gl.bindBuffer(gl.ARRAY_BUFFER, splitWallPosBuf);
      gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(wallPos), gl.STATIC_DRAW);
      gl.bindBuffer(gl.ARRAY_BUFFER, splitWallDispBuf);
      gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(wallDisp), gl.STATIC_DRAW);
      gl.bindBuffer(gl.ARRAY_BUFFER, splitWallNormBuf);
      gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(wallNorm), gl.STATIC_DRAW);
      gl.bindBuffer(gl.ARRAY_BUFFER, splitWallBreakBuf);
      gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(wallBreak), gl.STATIC_DRAW);
      bindStaticAttribs(splitWallVao, splitWallPosBuf, splitWallDispBuf, splitWallNormBuf, null, splitWallBreakBuf);

      // Build thick branching 3D crack ribbons (both jagged seam cracks + principal stress forks)
      var sideForPt = function (pt, partIdx) {
        if (isJointFailure) {
          if (!state.fractureSplit.active) return 0.0;
          return (partIdx !== null && detachedSet.has(Number(partIdx))) ? posSide : 0.0;
        }
        if (!splitActive || !origin) return 0.0;
        if (filterByPart && partIdx !== null && partIdx !== critPartIdx) return 0.0;
        var n = state.fractureSplit.normal;
        var refOrigin = state.fractureSplit.origin || origin;
        var rel = [pt[0] - refOrigin[0], pt[1] - refOrigin[1], pt[2] - refOrigin[2]];
        return vecDot(rel, n) >= 0.0 ? posSide : negSide;
      };

      var nearestNormForPt = function (pt) {
        if (!built.norm || !tris.length) return [0, 0, 1];
        var bestT = 0, bestD2 = Infinity;
        var step = Math.max(1, Math.floor(tris.length / 400));
        for (var i = 0; i < tris.length; i += step) {
          var v0 = verts[tris[i][0]];
          if (!v0) continue;
          var dx = v0[0] - pt[0], dy = v0[1] - pt[1], dz = v0[2] - pt[2];
          var d2 = dx * dx + dy * dy + dz * dz;
          if (d2 < bestD2) {
            bestD2 = d2;
            bestT = i;
          }
        }
        return [built.norm[bestT * 9], built.norm[bestT * 9 + 1], built.norm[bestT * 9 + 2]];
      };

      var ribbons = isJointFailure ? [] : seamEdges.slice();
      if (!isJointFailure) {
        for (var ci = 0; ci < state.crackSegments.length; ci++) {
          var cs = state.crackSegments[ci];
          var mid = [(cs.a[0] + cs.b[0]) * 0.5, (cs.a[1] + cs.b[1]) * 0.5, (cs.a[2] + cs.b[2]) * 0.5];
          var nSurf = nearestNormForPt(mid);
          var sSide = sideForPt(mid, cs.partIndex);
          var dMid = [(cs.da[0] + cs.db[0]) * 0.5, (cs.da[1] + cs.db[1]) * 0.5, (cs.da[2] + cs.db[2]) * 0.5];
          var segVec = vecSub(cs.b, cs.a);
          var segLen = Math.hypot(segVec[0], segVec[1], segVec[2]);
          var perp = vecNorm(vecCross(nSurf, segVec));
          var kinkSign = (ci % 2 === 0 ? 1.0 : -1.0);
          var kink = vecAdd(mid, vecScale(perp, segLen * 0.22 * kinkSign));
          ribbons.push({ a: cs.a, b: kink, da: cs.da, db: dMid, norm: nSurf, threshold: cs.threshold, side: sSide, widthMult: 1.0 });
          ribbons.push({ a: kink, b: cs.b, da: dMid, db: cs.db, norm: nSurf, threshold: cs.threshold, side: sSide, widthMult: 1.0 });

          if (ci < 64 && ci % 2 === 0 && segLen > 1e-3) {
            var forkTip = vecAdd(
              vecAdd(kink, vecScale(vecNorm(segVec), segLen * 0.65)),
              vecScale(perp, segLen * 0.45 * -kinkSign)
            );
            ribbons.push({ a: kink, b: forkTip, da: dMid, db: dMid, norm: nSurf, threshold: cs.threshold, side: sSide, widthMult: 0.72 });
          }
        }
      }
      state.crackRibbons = ribbons;

      return { breakArr: breakArr };
    }

    function uploadSurfaceMesh(surfaceMesh, resultMeta) {
      state.surfaceMesh = surfaceMesh;
      state.resultMeta = resultMeta || null;
      state.jointMarkerHits = [];
      if (!surfaceMesh || !Array.isArray(surfaceMesh.vertices_undeformed_mm) || !Array.isArray(surfaceMesh.triangles)) {
        state.femTriCount = 0;
        state.femWireCount = 0;
        state.crackSegments = [];
        state.crackRibbons = [];
        state.failedJointMarkers = [];
        state.jointMarkerHits = [];
        state.fractureSplit.active = false;
        state.fractureSplit.style = null;
        state.fractureSplit.wallTriCount = 0;
        state.dirty = true;
        return;
      }

      var verts = surfaceMesh.vertices_undeformed_mm;
      var disps = surfaceMesh.displacements_mm || [];
      var tris = surfaceMesh.triangles;
      var scalars = surfaceMesh.vertex_scalars || {};

      var built = buildFlatTriArrays(verts, tris, disps, scalars);
      buildCrackSegmentsList(surfaceMesh, resultMeta);
      var fractureBuilt = buildJaggedFractureAndRibbons(surfaceMesh, resultMeta, built);

      state.femTriCount = tris.length * 3;
      gl.bindBuffer(gl.ARRAY_BUFFER, femPosBuf);
      gl.bufferData(gl.ARRAY_BUFFER, built.pos, gl.STATIC_DRAW);
      gl.bindBuffer(gl.ARRAY_BUFFER, femDispBuf);
      gl.bufferData(gl.ARRAY_BUFFER, built.disp, gl.STATIC_DRAW);
      gl.bindBuffer(gl.ARRAY_BUFFER, femNormBuf);
      gl.bufferData(gl.ARRAY_BUFFER, built.norm, gl.STATIC_DRAW);
      gl.bindBuffer(gl.ARRAY_BUFFER, femScalBuf);
      gl.bufferData(gl.ARRAY_BUFFER, built.scal, gl.STATIC_DRAW);
      gl.bindBuffer(gl.ARRAY_BUFFER, femBreakBuf);
      gl.bufferData(gl.ARRAY_BUFFER, fractureBuilt.breakArr, gl.STATIC_DRAW);
      bindStaticAttribs(femVao, femPosBuf, femDispBuf, femNormBuf, femScalBuf, femBreakBuf);

      var edgeSeen = new Set();
      var wirePos = [];
      var wireDisp = [];
      var wireBreak = [];
      for (var i = 0; i < tris.length; i++) {
        var tr = tris[i];
        var tSide = fractureBuilt.breakArr[i * 3] || 0.0;
        var pairs = [[tr[0], tr[1]], [tr[1], tr[2]], [tr[2], tr[0]]];
        for (var p = 0; p < 3; p++) {
          var u = pairs[p][0], v = pairs[p][1];
          var key = u < v ? (u + ':' + v) : (v + ':' + u);
          if (edgeSeen.has(key)) continue;
          edgeSeen.add(key);
          var pu = verts[u] || [0, 0, 0], pv = verts[v] || [0, 0, 0];
          var du = disps[u] || [0, 0, 0], dv = disps[v] || [0, 0, 0];
          wirePos.push(pu[0], pu[1], pu[2], pv[0], pv[1], pv[2]);
          wireDisp.push(du[0], du[1], du[2], dv[0], dv[1], dv[2]);
          wireBreak.push(tSide, tSide);
        }
      }
      state.femWireCount = wirePos.length / 3;
      gl.bindBuffer(gl.ARRAY_BUFFER, femWireBuf);
      gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(wirePos), gl.STATIC_DRAW);
      gl.bindBuffer(gl.ARRAY_BUFFER, femWireDispBuf);
      gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(wireDisp), gl.STATIC_DRAW);
      gl.bindBuffer(gl.ARRAY_BUFFER, femWireBreakBuf);
      gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(wireBreak), gl.STATIC_DRAW);
      bindLineAttribs(femWireVao, femWireBuf, femWireDispBuf, femWireBreakBuf);

      var recScale = resultMeta && resultMeta.summary && resultMeta.summary.recommended_deformation_scale;
      state.recommendedScale = Number(recScale) > 0 ? Number(recScale) : 1.0;

      if (!state.studioMesh) {
        computeBounds(verts);
        rebuildGrid();
        setCameraPreset('iso');
      }
      state.dirty = true;
    }

    function effectiveDefFactor() {
      var baseScale = state.scaleMode === 'undeformed' ? 0.0 : (state.scaleMode === 'true' ? 1.0 : state.recommendedScale);
      if (baseScale <= 0.0) return 0.0;

      var summary = (state.resultMeta && state.resultMeta.summary) || {};
      var fracture = (state.resultMeta && state.resultMeta.fracture) || {};
      var minSf = summary.min_safety_factor != null ? Number(summary.min_safety_factor) : 99.0;
      var maxDisp = summary.max_displacement_mm != null ? Number(summary.max_displacement_mm) : 0.0;
      var critRatio = fracture.critical_load_ratio != null ? Number(fracture.critical_load_ratio) : Math.max(0.001, Math.min(1.0, minSf));

      var creep = (state.simMode === 'timeline' && state.timelinePoint && state.timelinePoint.creep_multiplier != null)
        ? Number(state.timelinePoint.creep_multiplier)
        : 1.0;
      creep = Number.isFinite(creep) ? creep : 1.0;

      var effectiveLoad = state.loadFactor;
      if (state.simMode === 'load_ramp' && minSf < 1.0 && critRatio > 0.0 && critRatio < 1.0) {
        effectiveLoad = Math.min(state.loadFactor, critRatio);
      }

      var rawDef = effectiveLoad * baseScale * creep;
      var maxAllowedDisp = Math.max(12.0, state.boundsRadius * 2.0 * 0.14);
      if (maxDisp > 1e-6 && rawDef * maxDisp > maxAllowedDisp) {
        return maxAllowedDisp / maxDisp;
      }
      return rawDef;
    }

    function effectiveBreakProgress() {
      if (!state.fractureSplit.active) return 0.0;
      var crit = state.fractureSplit.criticalRatio || 1.0;
      if (state.simMode === 'timeline') {
        if (!state.timelinePoint || !state.timelinePoint.crack_active) return 0.0;
        var dmg = Number(state.timelinePoint.damage_percent || 100.0);
        var extra = Math.max(0.0, Math.min(1.0, (dmg - 100.0) / 100.0));
        return 0.40 + 0.60 * extra;
      }
      if (state.loadFactor <= crit + 1e-5) return 0.0;
      var span = Math.max(0.18, 1.0 - crit);
      var t = Math.max(0.0, Math.min(1.0, (state.loadFactor - crit) / span));
      return 1.0 - (1.0 - t) * (1.0 - t);
    }

    function pushBreakUniforms(progUniforms, breakProg) {
      var style = state.fractureSplit.style;
      var styleCode = style === 'center_vfold' ? 1 : (style === 'joint_separation' ? 2 : 0);
      var angleMax = style === 'center_vfold' ? 0.20 : (style === 'joint_separation' ? 0.0 : 0.28);
      gl.uniform1f(progUniforms.breakProgress, breakProg);
      gl.uniform1i(progUniforms.breakStyle, styleCode);
      gl.uniform3fv(progUniforms.breakOrigin, state.fractureSplit.origin);
      gl.uniform3fv(progUniforms.breakAxis, state.fractureSplit.axis);
      gl.uniform1f(progUniforms.breakAngleMax, angleMax);
      gl.uniform3fv(progUniforms.breakDropVec, state.fractureSplit.dropVec);
      gl.uniform3fv(progUniforms.breakGapVec, state.fractureSplit.gapVec);
      gl.uniform3fv(progUniforms.pivotNeg, state.fractureSplit.pivotNeg || [0, 0, 0]);
      gl.uniform3fv(progUniforms.pivotPos, state.fractureSplit.pivotPos || [0, 0, 0]);
      gl.uniform1f(progUniforms.maxDisp, Math.max(1e-4, state.fractureSplit.maxPartDisp || 1.0));
      gl.uniform1f(progUniforms.minPartDisp, state.fractureSplit.minPartDisp || 0.0);
    }

    function getCameraMatrices(width, height) {
      var r = Math.max(20, state.boundsRadius);
      var near = Math.max(0.5, state.distance - r * 3.5);
      var far = Math.max(near + 200, state.distance + r * 8.0);
      var proj = mat4Perspective(38 * Math.PI / 180, Math.max(0.1, width / Math.max(1, height)), near, far);

      var cp = Math.cos(state.pitch);
      var sp = Math.sin(state.pitch);
      var cy = Math.cos(state.yaw);
      var sy = Math.sin(state.yaw);
      var eye = [
        state.target[0] + state.distance * cp * cy,
        state.target[1] + state.distance * cp * sy,
        state.target[2] + state.distance * sp
      ];
      var view = mat4LookAt(eye, state.target, [0, 0, 1]);
      return { proj: proj, view: view, eye: eye, vp: mat4Mul(proj, view) };
    }

    function resolveDirVector(dirStr, planeNormal) {
      var key = String(dirStr || '-Z').toUpperCase();
      switch (key) {
        case 'NORMAL':
        case 'INWARD':
          if (Array.isArray(planeNormal) && planeNormal.length >= 3) {
            return vecNorm([-Number(planeNormal[0]), -Number(planeNormal[1]), -Number(planeNormal[2])]);
          }
          return [0, 0, -1];
        case '+Z': return [0, 0, 1];
        case '-X': return [-1, 0, 0];
        case '+X': return [1, 0, 0];
        case '-Y': return [0, -1, 0];
        case '+Y': return [0, 1, 0];
        default: return [0, 0, -1];
      }
    }

    function buildArrowSegments(pick, dirVec) {
      var segs = [];
      if (!pick) return segs;
      var anchors = [];
      if (pick.segment_mm && pick.segment_mm.length >= 2) {
        var a = pick.segment_mm[0], b = pick.segment_mm[1];
        anchors.push(a, [(a[0] + b[0]) * 0.5, (a[1] + b[1]) * 0.5, (a[2] + b[2]) * 0.5], b);
      } else if (pick.centroid_mm) {
        anchors.push(pick.centroid_mm);
      } else if (pick.polygon_mm && pick.polygon_mm.length) {
        var c = [0, 0, 0];
        for (var i = 0; i < pick.polygon_mm.length; i++) {
          c[0] += pick.polygon_mm[i][0];
          c[1] += pick.polygon_mm[i][1];
          c[2] += pick.polygon_mm[i][2];
        }
        anchors.push([c[0] / pick.polygon_mm.length, c[1] / pick.polygon_mm.length, c[2] / pick.polygon_mm.length]);
      }
      if (!anchors.length) return segs;

      var len = Math.max(40, Math.min(180, state.boundsRadius * 0.22));
      var headLen = len * 0.24;
      var spread = len * 0.14;
      var perp1 = Math.abs(dirVec[2]) < 0.9 ? vecNorm(vecCross(dirVec, [0, 0, 1])) : [1, 0, 0];
      var perp2 = vecNorm(vecCross(dirVec, perp1));

      for (var ai = 0; ai < anchors.length; ai++) {
        var tip = anchors[ai];
        var tail = [tip[0] - dirVec[0] * len, tip[1] - dirVec[1] * len, tip[2] - dirVec[2] * len];
        segs.push(tail[0], tail[1], tail[2], tip[0], tip[1], tip[2]);
        var headBase = [tip[0] - dirVec[0] * headLen, tip[1] - dirVec[1] * headLen, tip[2] - dirVec[2] * headLen];
        var h1 = vecAdd(headBase, vecScale(perp1, spread));
        var h2 = vecAdd(headBase, vecScale(perp1, -spread));
        var h3 = vecAdd(headBase, vecScale(perp2, spread));
        var h4 = vecAdd(headBase, vecScale(perp2, -spread));
        segs.push(tip[0], tip[1], tip[2], h1[0], h1[1], h1[2]);
        segs.push(tip[0], tip[1], tip[2], h2[0], h2[1], h2[2]);
        segs.push(tip[0], tip[1], tip[2], h3[0], h3[1], h3[2]);
        segs.push(tip[0], tip[1], tip[2], h4[0], h4[1], h4[2]);
      }
      return segs;
    }

    function drawDynamicFill(pts, normVec, color, proj, view, eye, customNorms) {
      if (!pts || pts.length < 9) return;
      var count = pts.length / 3;
      var normArr = customNorms ? new Float32Array(customNorms) : new Float32Array(pts.length);
      var zeroArr = new Float32Array(pts.length);
      var bias = normVec ? Math.max(0.08, state.boundsRadius * 0.0004) : 0.0;
      var biased = new Float32Array(pts.length);
      for (var i = 0; i < count; i++) {
        if (normVec) {
          biased[i * 3] = pts[i * 3] + normVec[0] * bias;
          biased[i * 3 + 1] = pts[i * 3 + 1] + normVec[1] * bias;
          biased[i * 3 + 2] = pts[i * 3 + 2] + normVec[2] * bias;
          if (!customNorms) {
            normArr[i * 3] = normVec[0];
            normArr[i * 3 + 1] = normVec[1];
            normArr[i * 3 + 2] = normVec[2];
          }
        } else {
          biased[i * 3] = pts[i * 3];
          biased[i * 3 + 1] = pts[i * 3 + 1];
          biased[i * 3 + 2] = pts[i * 3 + 2];
        }
      }
      gl.useProgram(solidProg);
      gl.uniformMatrix4fv(uSolid.proj, false, proj);
      gl.uniformMatrix4fv(uSolid.view, false, view);
      gl.uniform1f(uSolid.defFactor, 0.0);
      gl.uniform1f(uSolid.creepMultiplier, 1.0);
      gl.uniform1f(uSolid.strengthFactor, 1.0);
      gl.uniform1f(uSolid.scalarLoadFactor, 1.0);
      gl.uniform1f(uSolid.breakProgress, 0.0);
      gl.uniform1i(uSolid.shadeMode, 0);
      gl.uniform3fv(uSolid.camPos, eye);
      gl.uniform4fv(uSolid.solidColor, color);

      gl.bindBuffer(gl.ARRAY_BUFFER, dynFillPosBuf);
      gl.bufferData(gl.ARRAY_BUFFER, biased, gl.DYNAMIC_DRAW);
      gl.bindBuffer(gl.ARRAY_BUFFER, dynFillNormBuf);
      gl.bufferData(gl.ARRAY_BUFFER, normArr, gl.DYNAMIC_DRAW);
      gl.bindBuffer(gl.ARRAY_BUFFER, dynFillZeroBuf);
      gl.bufferData(gl.ARRAY_BUFFER, zeroArr, gl.DYNAMIC_DRAW);
      bindStaticAttribs(dynFillVao, dynFillPosBuf, dynFillZeroBuf, dynFillNormBuf, null, null);

      gl.bindVertexArray(dynFillVao);
      gl.drawArrays(gl.TRIANGLES, 0, count);
      gl.bindVertexArray(null);
    }

    function drawDynamicLines(segs, color, proj, view, lineWidth) {
      if (!segs || segs.length < 6) return;
      var arr = new Float32Array(segs);
      var zero = new Float32Array(arr.length);
      gl.useProgram(lineProg);
      gl.uniformMatrix4fv(uLine.proj, false, proj);
      gl.uniformMatrix4fv(uLine.view, false, view);
      gl.uniform1f(uLine.defFactor, 0.0);
      gl.uniform1f(uLine.breakProgress, 0.0);
      gl.uniform4fv(uLine.color, color);
      gl.lineWidth(lineWidth || 1.0);

      gl.bindBuffer(gl.ARRAY_BUFFER, dynLineBuf);
      gl.bufferData(gl.ARRAY_BUFFER, arr, gl.DYNAMIC_DRAW);
      gl.bindBuffer(gl.ARRAY_BUFFER, dynLineZeroBuf);
      gl.bufferData(gl.ARRAY_BUFFER, zero, gl.DYNAMIC_DRAW);
      bindLineAttribs(dynLineVao, dynLineBuf, dynLineZeroBuf, null);
      gl.bindVertexArray(dynLineVao);
      gl.drawArrays(gl.LINES, 0, segs.length / 3);
      gl.bindVertexArray(null);
    }

    function drawPinMarker(pt, radius, color, cam) {
      var x = pt[0], y = pt[1], z = pt[2];
      var r = radius;
      var top = [x, y, z + r], bot = [x, y, z - r];
      var px = [x + r, y, z], nx = [x - r, y, z];
      var py = [x, y + r, z], ny = [x, y - r, z];
      var faces = [
        [top, px, py], [top, py, nx], [top, nx, ny], [top, ny, px],
        [bot, py, px], [bot, nx, py], [bot, ny, nx], [bot, px, ny]
      ];
      var pts = [];
      var norms = [];
      for (var i = 0; i < faces.length; i++) {
        var f = faces[i];
        var n = vecNorm(vecCross(vecSub(f[1], f[0]), vecSub(f[2], f[0])));
        for (var k = 0; k < 3; k++) {
          pts.push(f[k][0], f[k][1], f[k][2]);
          norms.push(n[0], n[1], n[2]);
        }
      }
      drawDynamicFill(pts, null, color, cam.proj, cam.view, cam.eye, norms);
      drawDynamicLines([
        x - r * 1.4, y, z, x + r * 1.4, y, z,
        x, y - r * 1.4, z, x, y + r * 1.4, z,
        x, y, z - r * 1.4, x, y, z + r * 1.4
      ], color, cam.proj, cam.view, 2.2);
    }

    function drawPartOverlay(part, fillColor, lineColor, cam) {
      if (!part || !part.triIndices || !part.triIndices.length || !state.studioMesh) return;
      var verts = state.studioMesh.vertices_mm;
      var tris = state.studioMesh.triangles;
      var pts = [];
      var norms = [];
      var wire = [];
      var offsetBias = Math.max(0.12, state.boundsRadius * 0.0005);

      for (var i = 0; i < part.triIndices.length; i++) {
        var tr = tris[part.triIndices[i]];
        if (!tr) continue;
        var a = verts[tr[0]], b = verts[tr[1]], c = verts[tr[2]];
        if (!a || !b || !c) continue;
        var n = vecNorm(vecCross(vecSub(b, a), vecSub(c, a)));
        pts.push(
          a[0] + n[0] * offsetBias, a[1] + n[1] * offsetBias, a[2] + n[2] * offsetBias,
          b[0] + n[0] * offsetBias, b[1] + n[1] * offsetBias, b[2] + n[2] * offsetBias,
          c[0] + n[0] * offsetBias, c[1] + n[1] * offsetBias, c[2] + n[2] * offsetBias
        );
        for (var k = 0; k < 3; k++) norms.push(n[0], n[1], n[2]);
        if (lineColor) {
          wire.push(
            a[0], a[1], a[2], b[0], b[1], b[2],
            b[0], b[1], b[2], c[0], c[1], c[2],
            c[0], c[1], c[2], a[0], a[1], a[2]
          );
        }
      }
      if (pts.length) {
        drawDynamicFill(pts, null, fillColor, cam.proj, cam.view, cam.eye, norms);
      }
      if (lineColor && wire.length) {
        drawDynamicLines(wire, lineColor, cam.proj, cam.view, 1.6);
      }
    }

    function extractJointGeometry(joint) {
      var pts = [];
      var segs = [];
      var brSegs = [];

      var rawPts = joint.contact_points_mm || joint.points_mm || [];
      if (Array.isArray(rawPts)) {
        for (var i = 0; i < rawPts.length; i++) {
          var p = pointFromAny(rawPts[i]);
          if (p) pts.push(p);
        }
      }

      var rawSegs = joint.contact_segments_mm || joint.segments_mm || joint.seam_segments_mm || [];
      if (Array.isArray(rawSegs)) {
        for (var si = 0; si < rawSegs.length; si++) {
          var s = rawSegs[si];
          if (Array.isArray(s) && s.length >= 2) {
            var p0 = pointFromAny(s[0]), p1 = pointFromAny(s[1]);
            if (p0 && p1) segs.push(p0[0], p0[1], p0[2], p1[0], p1[1], p1[2]);
          }
        }
      }

      var line = joint.line_mm || joint.seam_line_mm;
      if (Array.isArray(line) && line.length >= 2) {
        var l0 = pointFromAny(line[0]), l1 = pointFromAny(line[1]);
        if (l0 && l1) segs.push(l0[0], l0[1], l0[2], l1[0], l1[1], l1[2]);
      }

      var poly = joint.polyline_mm;
      if (Array.isArray(poly) && poly.length >= 2) {
        for (var pi = 0; pi < poly.length - 1; pi++) {
          var q0 = pointFromAny(poly[pi]), q1 = pointFromAny(poly[pi + 1]);
          if (q0 && q1) segs.push(q0[0], q0[1], q0[2], q1[0], q1[1], q1[2]);
        }
      }

      var rawBr = joint.bracket_segments_mm || joint.corner_segments_mm || [];
      if (Array.isArray(rawBr)) {
        for (var bi = 0; bi < rawBr.length; bi++) {
          var b = rawBr[bi];
          if (Array.isArray(b) && b.length >= 2) {
            var b0 = pointFromAny(b[0]), b1 = pointFromAny(b[1]);
            if (b0 && b1) brSegs.push(b0[0], b0[1], b0[2], b1[0], b1[1], b1[2]);
          }
        }
      }

      if (!pts.length && !segs.length && !brSegs.length) {
        var pa = state.partById[String(joint.part_a_id || '')];
        var pb = state.partById[String(joint.part_b_id || '')];
        if (pa && pb) {
          segs.push(
            pa.center[0], pa.center[1], pa.center[2],
            pb.center[0], pb.center[1], pb.center[2]
          );
          pts.push([
            (pa.center[0] + pb.center[0]) * 0.5,
            (pa.center[1] + pb.center[1]) * 0.5,
            (pa.center[2] + pb.center[2]) * 0.5
          ]);
        }
      }
      return { pts: pts, segs: segs, brSegs: brSegs };
    }

    function drawJointsPreview(cam) {
      if (!state.joints || !state.joints.length) return;
      var pinRadius = Math.max(4.0, Math.min(18.0, state.boundsRadius * 0.016));
      var armLen = Math.max(10.0, Math.min(42.0, state.boundsRadius * 0.04));
      var viewW = canvas.clientWidth || 640;
      var viewH = canvas.clientHeight || 480;
      var markerHits = [];
      var track = function (jid, pts) {
        for (var ki = 0; ki < pts.length; ki++) {
          var sp = projectPoint(cam.vp, pts[ki], viewW, viewH);
          if (sp) markerHits.push({ x: sp[0], y: sp[1], depth: sp[2], joint_id: jid });
        }
      };

      // Joint seams sit between touching faces, so draw without depth occlusion to remain visible in CAD preview.
      gl.disable(gl.DEPTH_TEST);
      for (var i = 0; i < state.joints.length; i++) {
        var joint = state.joints[i];
        var jid = joint.joint_id != null ? joint.joint_id : joint.id;
        var mode = String(joint.mode || 'bonded').toLowerCase();
        var geom = extractJointGeometry(joint);

        if (mode === 'knockdown') {
          var gold = [0.98, 0.76, 0.08, 1.0];
          if (geom.segs.length) {
            drawDynamicLines(geom.segs, [0.96, 0.72, 0.12, 0.75], cam.proj, cam.view, 2.0);
          }
          var pinPts = geom.pts.slice();
          if (!pinPts.length && geom.segs.length >= 6) {
            for (var si = 0; si < geom.segs.length; si += 6) {
              pinPts.push([
                (geom.segs[si] + geom.segs[si + 3]) * 0.5,
                (geom.segs[si + 1] + geom.segs[si + 4]) * 0.5,
                (geom.segs[si + 2] + geom.segs[si + 5]) * 0.5
              ]);
            }
          }
          for (var pi = 0; pi < pinPts.length; pi++) {
            drawPinMarker(pinPts[pi], pinRadius, gold, cam);
          }
          track(jid, pinPts);
        } else if (mode === 'bracket') {
          var orange = [0.98, 0.45, 0.09, 1.0];
          var purple = [0.66, 0.30, 0.96, 1.0];
          if (geom.brSegs.length) {
            drawDynamicLines(geom.brSegs, purple, cam.proj, cam.view, 3.0);
          }
          if (geom.segs.length) {
            drawDynamicLines(geom.segs, orange, cam.proj, cam.view, 2.5);
          }
          var brPts = geom.pts.slice();
          if (!brPts.length && !geom.brSegs.length && geom.segs.length >= 6) {
            brPts.push([
              (geom.segs[0] + geom.segs[3]) * 0.5,
              (geom.segs[1] + geom.segs[4]) * 0.5,
              (geom.segs[2] + geom.segs[5]) * 0.5
            ]);
          }
          if (!geom.brSegs.length && brPts.length) {
            var lSegs = [];
            for (var bi = 0; bi < brPts.length; bi++) {
              var p = brPts[bi];
              lSegs.push(
                p[0], p[1], p[2], p[0] + armLen, p[1], p[2],
                p[0], p[1], p[2], p[0], p[1], p[2] + armLen,
                p[0] + armLen * 0.5, p[1], p[2], p[0], p[1], p[2] + armLen * 0.5
              );
            }
            drawDynamicLines(lSegs, purple, cam.proj, cam.view, 3.0);
            drawDynamicLines(lSegs, orange, cam.proj, cam.view, 1.6);
          }
          track(jid, brPts);
        } else {
          // bonded (Lem / Sekrup Penuh): titik biru/tosca sepanjang garis temu
          var teal = [0.04, 0.76, 0.78, 1.0];
          if (geom.segs.length) {
            drawDynamicLines(geom.segs, teal, cam.proj, cam.view, 2.6);
          }
          var dotPts = geom.pts.slice();
          if (!dotPts.length && geom.segs.length >= 6) {
            for (var ti = 0; ti < geom.segs.length; ti += 6) {
              var ax = geom.segs[ti], ay = geom.segs[ti + 1], az = geom.segs[ti + 2];
              var bx = geom.segs[ti + 3], by = geom.segs[ti + 4], bz = geom.segs[ti + 5];
              dotPts.push(
                [ax + (bx - ax) * 0.2, ay + (by - ay) * 0.2, az + (bz - az) * 0.2],
                [ax + (bx - ax) * 0.5, ay + (by - ay) * 0.5, az + (bz - az) * 0.5],
                [ax + (bx - ax) * 0.8, ay + (by - ay) * 0.8, az + (bz - az) * 0.8]
              );
            }
          }
          for (var di = 0; di < dotPts.length; di++) {
            drawPinMarker(dotPts[di], pinRadius * 0.65, teal, cam);
          }
          track(jid, dotPts);
        }
      }
      state.jointMarkerHits = markerHits;
      gl.enable(gl.DEPTH_TEST);
      gl.depthFunc(gl.LESS);
    }

    function findMatchingPickable(list, pick) {
      if (!Array.isArray(list) || !pick) return null;
      var i, item;
      if (pick.id != null && String(pick.id) !== '') {
        for (i = 0; i < list.length; i++) {
          item = list[i];
          if (item && item.id != null && String(item.id) === String(pick.id)) return item;
        }
      }
      if (pick.part_id != null && String(pick.part_id) !== '' && pick.entity_pid != null) {
        for (i = 0; i < list.length; i++) {
          item = list[i];
          if (item && String(item.part_id || '') === String(pick.part_id) && String(item.entity_pid) === String(pick.entity_pid)) {
            return item;
          }
        }
      }
      if ((pick.id == null || String(pick.id) === '') && (pick.part_id == null || String(pick.part_id) === '') && pick.entity_pid != null) {
        for (i = 0; i < list.length; i++) {
          item = list[i];
          if (item && String(item.entity_pid) === String(pick.entity_pid)) return item;
        }
      }
      return null;
    }

    function extractFaceTriangles(facePick) {
      if (!facePick || !state.studioMesh) return { pts: null, norm: [0, 0, 1] };
      var faces = state.studioMesh.pickable_faces || [];
      var target = findMatchingPickable(faces, facePick) || facePick;
      if (target.tri_start != null && target.tri_count > 0 && state.studioMesh.triangles) {
        var verts = state.studioMesh.vertices_mm;
        var tris = state.studioMesh.triangles;
        var pts = [];
        for (var i = target.tri_start; i < target.tri_start + target.tri_count && i < tris.length; i++) {
          var tr = tris[i];
          var a = verts[tr[0]], b = verts[tr[1]], c = verts[tr[2]];
          pts.push(a[0], a[1], a[2], b[0], b[1], b[2], c[0], c[1], c[2]);
        }
        return { pts: pts, norm: target.plane_normal || [0, 0, 1] };
      }
      var poly = target.polygon_mm || target.world_points_mm;
      if (poly && poly.length >= 3) {
        var fan = [];
        for (var j = 1; j < poly.length - 1; j++) {
          fan.push(
            poly[0][0], poly[0][1], poly[0][2],
            poly[j][0], poly[j][1], poly[j][2],
            poly[j + 1][0], poly[j + 1][1], poly[j + 1][2]
          );
        }
        return { pts: fan, norm: target.plane_normal || [0, 0, 1] };
      }
      return { pts: null, norm: [0, 0, 1] };
    }

    function resolvePickGeometry(pick) {
      if (!pick) return null;
      if (!state.studioMesh) return pick;
      if (pick.entity_type === 'Edge') {
        if (pick.segment_mm && pick.segment_mm.length >= 2) return pick;
        var edges = state.studioMesh.pickable_edges || [];
        return findMatchingPickable(edges, pick) || pick;
      }
      if ((pick.polygon_mm && pick.polygon_mm.length >= 3) || pick.tri_count > 0) return pick;
      var faces = state.studioMesh.pickable_faces || [];
      return findMatchingPickable(faces, pick) || pick;
    }

    function drawPickHighlight(rawPick, fillCol, lineCol, proj, view, eye, withArrows) {
      var pick = resolvePickGeometry(rawPick);
      if (!pick) return;
      if (pick.entity_type === 'Edge' && pick.segment_mm && pick.segment_mm.length >= 2) {
        var a = pick.segment_mm[0], b = pick.segment_mm[1];
        drawDynamicLines([a[0], a[1], a[2], b[0], b[1], b[2]], lineCol, proj, view, 4.0);
      } else {
        var extracted = extractFaceTriangles(pick);
        if (extracted.pts) {
          gl.enable(gl.BLEND);
          drawDynamicFill(extracted.pts, extracted.norm, fillCol, proj, view, eye);
        }
        var poly = pick.polygon_mm || pick.world_points_mm;
        if (poly && poly.length >= 2) {
          var loop = [];
          for (var k = 0; k < poly.length; k++) {
            var p0 = poly[k], p1 = poly[(k + 1) % poly.length];
            loop.push(p0[0], p0[1], p0[2], p1[0], p1[1], p1[2]);
          }
          drawDynamicLines(loop, lineCol, proj, view, 2.5);
        }
      }
      if (withArrows) {
        var pickDir = (rawPick && (rawPick.load_direction || rawPick.direction)) ||
          (pick && (pick.load_direction || pick.direction)) ||
          state.loadDirection;
        var arrows = buildArrowSegments(pick, resolveDirVector(pickDir, pick.plane_normal));
        drawDynamicLines(arrows, lineCol, proj, view, 2.5);
      }
    }

    function pushRibbonSegment(posOut, dispOut, normOut, breakOut, seg, halfWidth, liftDist) {
      var a = seg.a, b = seg.b, da = seg.da, db = seg.db, n = seg.norm || [0, 0, 1], side = seg.side || 0.0;
      var dir = vecSub(b, a);
      var wDir = vecNorm(vecCross(n, dir));
      var aOff = [a[0] + n[0] * liftDist, a[1] + n[1] * liftDist, a[2] + n[2] * liftDist];
      var bOff = [b[0] + n[0] * liftDist, b[1] + n[1] * liftDist, b[2] + n[2] * liftDist];

      var p0 = vecAdd(aOff, vecScale(wDir, -halfWidth));
      var p1 = vecAdd(aOff, vecScale(wDir, halfWidth));
      var p2 = vecAdd(bOff, vecScale(wDir, halfWidth));
      var p3 = vecAdd(bOff, vecScale(wDir, -halfWidth));

      posOut.push(p0[0], p0[1], p0[2], p1[0], p1[1], p1[2], p2[0], p2[1], p2[2]);
      posOut.push(p0[0], p0[1], p0[2], p2[0], p2[1], p2[2], p3[0], p3[1], p3[2]);
      dispOut.push(da[0], da[1], da[2], da[0], da[1], da[2], db[0], db[1], db[2]);
      dispOut.push(da[0], da[1], da[2], db[0], db[1], db[2], db[0], db[1], db[2]);
      for (var k = 0; k < 6; k++) {
        normOut.push(n[0], n[1], n[2]);
        breakOut.push(side);
      }
    }

    function drawCrackOverlay(cam, defFactor, breakProg) {
      var activeRibbons = [];
      var isTimeline = state.simMode === 'timeline';
      if (isTimeline) {
        if (state.timelinePoint && state.timelinePoint.crack_active) {
          activeRibbons = state.crackRibbons;
        }
      } else {
        for (var i = 0; i < state.crackRibbons.length; i++) {
          if (state.loadFactor + 1e-6 >= state.crackRibbons[i].threshold) {
            activeRibbons.push(state.crackRibbons[i]);
          }
        }
      }
      if (!activeRibbons.length) return;

      var sig = (isTimeline ? 'T:' : 'L:') + activeRibbons.length + ':' + Math.round(state.boundsRadius);
      if (state.lastRibbonSignature !== sig) {
        state.lastRibbonSignature = sig;
        var haloPos = [], haloDisp = [], haloNorm = [], haloBreak = [];
        var corePos = [], coreDisp = [], coreNorm = [], coreBreak = [];
        var baseHalfHalo = Math.max(2.2, state.boundsRadius * 0.011);
        var baseHalfCore = Math.max(1.0, state.boundsRadius * 0.0046);
        var haloLift = Math.max(0.35, state.boundsRadius * 0.0012);
        var coreLift = Math.max(0.55, state.boundsRadius * 0.0018);

        for (var ri = 0; ri < activeRibbons.length; ri++) {
          var seg = activeRibbons[ri];
          var mult = seg.widthMult || 1.0;
          pushRibbonSegment(haloPos, haloDisp, haloNorm, haloBreak, seg, baseHalfHalo * mult, haloLift);
          pushRibbonSegment(corePos, coreDisp, coreNorm, coreBreak, seg, baseHalfCore * mult, coreLift);
        }

        state.ribbonHaloTriCount = haloPos.length / 3;
        state.ribbonCoreTriCount = corePos.length / 3;

        gl.bindBuffer(gl.ARRAY_BUFFER, crackHaloPosBuf);
        gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(haloPos), gl.DYNAMIC_DRAW);
        gl.bindBuffer(gl.ARRAY_BUFFER, crackHaloDispBuf);
        gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(haloDisp), gl.DYNAMIC_DRAW);
        gl.bindBuffer(gl.ARRAY_BUFFER, crackHaloNormBuf);
        gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(haloNorm), gl.DYNAMIC_DRAW);
        gl.bindBuffer(gl.ARRAY_BUFFER, crackHaloBreakBuf);
        gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(haloBreak), gl.DYNAMIC_DRAW);
        bindStaticAttribs(crackHaloVao, crackHaloPosBuf, crackHaloDispBuf, crackHaloNormBuf, null, crackHaloBreakBuf);

        gl.bindBuffer(gl.ARRAY_BUFFER, crackCorePosBuf);
        gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(corePos), gl.DYNAMIC_DRAW);
        gl.bindBuffer(gl.ARRAY_BUFFER, crackCoreDispBuf);
        gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(coreDisp), gl.DYNAMIC_DRAW);
        gl.bindBuffer(gl.ARRAY_BUFFER, crackCoreNormBuf);
        gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(coreNorm), gl.DYNAMIC_DRAW);
        gl.bindBuffer(gl.ARRAY_BUFFER, crackCoreBreakBuf);
        gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(coreBreak), gl.DYNAMIC_DRAW);
        bindStaticAttribs(crackCoreVao, crackCorePosBuf, crackCoreDispBuf, crackCoreNormBuf, null, crackCoreBreakBuf);
      }

      if (state.ribbonHaloTriCount <= 0 && state.ribbonCoreTriCount <= 0) return;

      gl.useProgram(solidProg);
      gl.uniformMatrix4fv(uSolid.proj, false, cam.proj);
      gl.uniformMatrix4fv(uSolid.view, false, cam.view);
      gl.uniform1f(uSolid.defFactor, defFactor);
      gl.uniform1f(uSolid.creepMultiplier, 1.0);
      gl.uniform1f(uSolid.strengthFactor, 1.0);
      gl.uniform1f(uSolid.scalarLoadFactor, 1.0);
      pushBreakUniforms(uSolid, breakProg);
      gl.uniform1i(uSolid.shadeMode, 0);
      gl.uniform3fv(uSolid.camPos, cam.eye);
      gl.depthFunc(gl.LEQUAL);

      if (state.ribbonHaloTriCount > 0) {
        gl.uniform4f(uSolid.solidColor, 1.0, 0.42, 0.08, 0.88);
        gl.bindVertexArray(crackHaloVao);
        gl.drawArrays(gl.TRIANGLES, 0, state.ribbonHaloTriCount);
      }
      if (state.ribbonCoreTriCount > 0) {
        gl.uniform4f(uSolid.solidColor, 0.45, 0.02, 0.02, 1.0);
        gl.bindVertexArray(crackCoreVao);
        gl.drawArrays(gl.TRIANGLES, 0, state.ribbonCoreTriCount);
      }

      gl.bindVertexArray(null);
      gl.depthFunc(gl.LESS);
    }

    function jointSeparationAnimated() {
      return Boolean(state.fractureSplit.active && state.fractureSplit.style === 'joint_separation');
    }

    function hasActiveFailedJointMarkers() {
      if (!state.surfaceMesh || !state.failedJointMarkers.length) return false;
      if (jointSeparationAnimated()) return false;
      if (state.simMode === 'timeline') {
        return Boolean(state.timelinePoint && state.timelinePoint.crack_active);
      }
      for (var i = 0; i < state.failedJointMarkers.length; i++) {
        if (state.loadFactor + 1e-6 >= state.failedJointMarkers[i].threshold) {
          return true;
        }
      }
      return false;
    }

    function drawFailedJointIndicators(cam, defFactor) {
      if (!state.failedJointMarkers || !state.failedJointMarkers.length) return;
      if (jointSeparationAnimated()) return;
      var isTimeline = state.simMode === 'timeline';
      var activeMarkers = [];
      for (var i = 0; i < state.failedJointMarkers.length; i++) {
        var m = state.failedJointMarkers[i];
        var isActive = isTimeline
          ? Boolean(state.timelinePoint && state.timelinePoint.crack_active)
          : (state.loadFactor + 1e-6 >= m.threshold);
        if (isActive) activeMarkers.push(m);
      }
      if (!activeMarkers.length) return;

      var pinRadius = Math.max(4.0, Math.min(18.0, state.boundsRadius * 0.016));
      var df = Number.isFinite(defFactor) ? defFactor : 0.0;
      var outlineColor = [1.0, 0.28, 0.14, 0.95];
      var pinColor = [0.96, 0.22, 0.18, 1.0];

      gl.disable(gl.DEPTH_TEST);
      for (var mi = 0; mi < activeMarkers.length; mi++) {
        var marker = activeMarkers[mi];
        if (marker.outlineSegments && marker.outlineSegments.length >= 6) {
          var segs = marker.outlineSegments;
          if (df > 0.0 && marker.outlineDisps && marker.outlineDisps.length === segs.length) {
            var deformedSegs = new Array(segs.length);
            for (var si = 0; si < segs.length; si++) {
              deformedSegs[si] = segs[si] + marker.outlineDisps[si] * df;
            }
            drawDynamicLines(deformedSegs, outlineColor, cam.proj, cam.view, 3.0);
          } else {
            drawDynamicLines(segs, outlineColor, cam.proj, cam.view, 3.0);
          }
        }

        if (marker.fastenerPoints && marker.fastenerPoints.length > 0) {
          for (var fi = 0; fi < marker.fastenerPoints.length; fi++) {
            var fpt = marker.fastenerPoints[fi];
            var fd = (df > 0.0 && marker.fastenerDisps && marker.fastenerDisps[fi]) ? marker.fastenerDisps[fi] : null;
            var drawPt = fd ? [fpt[0] + fd[0] * df, fpt[1] + fd[1] * df, fpt[2] + fd[2] * df] : fpt;
            drawPinMarker(drawPt, pinRadius, pinColor, cam);
          }
        } else if (marker.center) {
          var cpt = marker.center;
          var cd = (df > 0.0 && marker.centerDisp) ? marker.centerDisp : null;
          var drawCenter = cd ? [cpt[0] + cd[0] * df, cpt[1] + cd[1] * df, cpt[2] + cd[2] * df] : cpt;
          drawPinMarker(drawCenter, pinRadius, pinColor, cam);
        }
      }
      gl.enable(gl.DEPTH_TEST);
      gl.depthFunc(gl.LESS);
    }

    function renderScene() {
      var targetW, targetH;
      if (state.exportOverride && state.exportOverride.width > 0 && state.exportOverride.height > 0) {
        targetW = state.exportOverride.width;
        targetH = state.exportOverride.height;
      } else {
        var dpr = Math.min(window.devicePixelRatio || 1, 2);
        var rect = canvas.getBoundingClientRect();
        var cssW = Math.max(100, Math.round(rect.width || canvas.width || 640));
        var cssH = Math.max(100, Math.round(rect.height || canvas.height || 480));
        targetW = Math.round(cssW * dpr);
        targetH = Math.round(cssH * dpr);
      }
      if (canvas.width !== targetW || canvas.height !== targetH) {
        canvas.width = targetW;
        canvas.height = targetH;
      }

      gl.viewport(0, 0, canvas.width, canvas.height);
      gl.clearColor(0, 0, 0, 0);
      gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
      gl.enable(gl.DEPTH_TEST);
      gl.enable(gl.BLEND);
      gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);

      if (!state.studioMesh && !state.surfaceMesh) {
        return;
      }

      var cam = getCameraMatrices(canvas.width, canvas.height);

      // Ground drafting grid
      if (state.gridCount > 0) {
        gl.useProgram(lineProg);
        gl.uniformMatrix4fv(uLine.proj, false, cam.proj);
        gl.uniformMatrix4fv(uLine.view, false, cam.view);
        gl.uniform1f(uLine.defFactor, 0.0);
        gl.uniform1f(uLine.breakProgress, 0.0);
        gl.uniform4f(uLine.color, state.dark ? 0.45 : 0.25, state.dark ? 0.58 : 0.36, state.dark ? 0.78 : 0.50, 0.18);
        gl.lineWidth(1.0);
        gl.bindVertexArray(gridVao);
        gl.drawArrays(gl.LINES, 0, state.gridCount);
        gl.bindVertexArray(null);
      }

      var showFem = state.femTriCount > 0 && state.surfaceMesh;
      var defFactor = showFem ? effectiveDefFactor() : 0.0;
      var breakProg = showFem ? effectiveBreakProgress() : 0.0;

      if (showFem) {
        if (state.showGhost && (state.femWireCount > 0 || state.cadWireCount > 0)) {
          gl.depthMask(false);
          gl.useProgram(lineProg);
          gl.uniformMatrix4fv(uLine.proj, false, cam.proj);
          gl.uniformMatrix4fv(uLine.view, false, cam.view);
          gl.uniform1f(uLine.defFactor, 0.0);
          gl.uniform1f(uLine.breakProgress, 0.0);
          gl.uniform4f(uLine.color, state.dark ? 0.66 : 0.25, state.dark ? 0.76 : 0.34, state.dark ? 0.90 : 0.48, state.dark ? 0.32 : 0.26);
          gl.lineWidth(1.0);
          if (state.femWireCount > 0) {
            gl.bindVertexArray(femWireVao);
            gl.drawArrays(gl.LINES, 0, state.femWireCount);
          } else {
            gl.bindVertexArray(cadWireVao);
            gl.drawArrays(gl.LINES, 0, state.cadWireCount);
          }
          gl.bindVertexArray(null);
          gl.depthMask(true);
        }

        var metricIdx = state.metric === 'displacement_mm' ? 1 : (state.metric === 'safety_factor' ? 2 : 0);
        var metricsMap = (state.resultMeta && state.resultMeta.legend && state.resultMeta.legend.metrics) || {};
        var mRange = metricsMap[state.metric] || {};
        var minV = mRange.min != null ? Number(mRange.min) : 0.0;
        var maxV = mRange.max != null ? Number(mRange.max) : 1.0;
        var creepMult = (state.simMode === 'timeline' && state.timelinePoint && state.timelinePoint.creep_multiplier != null)
          ? Number(state.timelinePoint.creep_multiplier)
          : 1.0;
        var strFactor = (state.simMode === 'timeline' && state.timelinePoint && state.timelinePoint.strength_factor != null)
          ? Number(state.timelinePoint.strength_factor)
          : 1.0;
        var scalarLoad = state.simMode === 'timeline'
          ? (state.timelinePoint && state.timelinePoint.load_factor != null ? Number(state.timelinePoint.load_factor) : 1.0)
          : state.loadFactor;

        gl.useProgram(solidProg);
        gl.uniformMatrix4fv(uSolid.proj, false, cam.proj);
        gl.uniformMatrix4fv(uSolid.view, false, cam.view);
        gl.uniform1f(uSolid.defFactor, defFactor);
        gl.uniform1i(uSolid.metricMode, metricIdx);
        gl.uniform1f(uSolid.creepMultiplier, Number.isFinite(creepMult) ? creepMult : 1.0);
        gl.uniform1f(uSolid.strengthFactor, Number.isFinite(strFactor) ? strFactor : 1.0);
        gl.uniform1f(uSolid.scalarLoadFactor, Math.max(0.0, Math.min(1.0, Number(scalarLoad))));
        pushBreakUniforms(uSolid, breakProg);
        gl.uniform3fv(uSolid.camPos, cam.eye);
        gl.uniform1i(uSolid.shadeMode, 1);
        gl.uniform1f(uSolid.minVal, minV);
        gl.uniform1f(uSolid.maxVal, maxV);
        gl.uniform1i(uSolid.invert, metricIdx === 2 ? 1 : 0);
        for (var si = 0; si < 5; si++) {
          gl.uniform3fv(uSolid.stops[si], PALETTE[si]);
        }
        gl.enable(gl.POLYGON_OFFSET_FILL);
        gl.polygonOffset(1.0, 1.0);
        gl.bindVertexArray(femVao);
        gl.drawArrays(gl.TRIANGLES, 0, state.femTriCount);
        gl.bindVertexArray(null);

        if (breakProg > 0.005 && state.fractureSplit.wallTriCount > 0) {
          gl.uniform1i(uSolid.shadeMode, 0);
          gl.uniform4f(uSolid.solidColor, 0.36, 0.14, 0.08, 1.0);
          gl.bindVertexArray(splitWallVao);
          gl.drawArrays(gl.TRIANGLES, 0, state.fractureSplit.wallTriCount);
          gl.bindVertexArray(null);
        }
        gl.disable(gl.POLYGON_OFFSET_FILL);

        if (state.femWireCount > 0) {
          gl.useProgram(lineProg);
          gl.uniformMatrix4fv(uLine.proj, false, cam.proj);
          gl.uniformMatrix4fv(uLine.view, false, cam.view);
          gl.uniform1f(uLine.defFactor, defFactor);
          pushBreakUniforms(uLine, breakProg);
          gl.uniform4f(uLine.color, 0.05, 0.09, 0.16, 0.16);
          gl.lineWidth(1.0);
          gl.bindVertexArray(femWireVao);
          gl.drawArrays(gl.LINES, 0, state.femWireCount);
          gl.bindVertexArray(null);
        }

        drawCrackOverlay(cam, defFactor, breakProg);
        if (state.failedJointMarkers.length > 0) {
          drawFailedJointIndicators(cam, defFactor);
        }
      } else if (state.cadTriCount > 0) {
        gl.useProgram(solidProg);
        gl.uniformMatrix4fv(uSolid.proj, false, cam.proj);
        gl.uniformMatrix4fv(uSolid.view, false, cam.view);
        gl.uniform1f(uSolid.defFactor, 0.0);
        gl.uniform1f(uSolid.creepMultiplier, 1.0);
        gl.uniform1f(uSolid.strengthFactor, 1.0);
        gl.uniform1f(uSolid.scalarLoadFactor, 1.0);
        gl.uniform1f(uSolid.breakProgress, 0.0);
        gl.uniform1i(uSolid.shadeMode, 0);
        gl.uniform3fv(uSolid.camPos, cam.eye);

        var hasContiguousParts = state.parts.length > 0 && state.parts.every(function (p) { return p.contiguous && p.tri_count > 0; });
        gl.enable(gl.POLYGON_OFFSET_FILL);
        gl.polygonOffset(1.0, 1.0);
        gl.bindVertexArray(cadVao);

        if (hasContiguousParts) {
          // Solid parts first, then translucent ignored parts
          for (var pass = 0; pass < 2; pass++) {
            if (pass === 1) gl.depthMask(false);
            for (var pi = 0; pi < state.parts.length; pi++) {
              var part = state.parts[pi];
              if (Boolean(part.ignored) !== (pass === 1)) continue;
              if (part.ignored) {
                gl.uniform4f(uSolid.solidColor, state.dark ? 0.45 : 0.65, state.dark ? 0.50 : 0.70, state.dark ? 0.58 : 0.76, 0.32);
              } else if (part.floating) {
                gl.uniform4f(uSolid.solidColor, 0.96, 0.31, 0.14, 1.0);
              } else if (state.dark) {
                gl.uniform4f(uSolid.solidColor, 0.62, 0.70, 0.80, 1.0);
              } else {
                gl.uniform4f(uSolid.solidColor, 0.78, 0.84, 0.90, 1.0);
              }
              gl.drawArrays(gl.TRIANGLES, part.tri_start * 3, part.tri_count * 3);
            }
            if (pass === 1) gl.depthMask(true);
          }
        } else {
          if (state.dark) {
            gl.uniform4f(uSolid.solidColor, 0.62, 0.70, 0.80, 1.0);
          } else {
            gl.uniform4f(uSolid.solidColor, 0.78, 0.84, 0.90, 1.0);
          }
          gl.drawArrays(gl.TRIANGLES, 0, state.cadTriCount);
        }
        gl.bindVertexArray(null);
        gl.disable(gl.POLYGON_OFFSET_FILL);

        if (!hasContiguousParts && state.parts.length > 0) {
          for (var fi = 0; fi < state.parts.length; fi++) {
            var fp = state.parts[fi];
            if (fp.floating) {
              drawPartOverlay(fp, [0.96, 0.31, 0.14, 0.85], [1.0, 0.25, 0.08, 1.0], cam);
            } else if (fp.ignored) {
              drawPartOverlay(fp, [0.55, 0.60, 0.66, 0.45], null, cam);
            }
          }
        }

        if (state.cadWireCount > 0) {
          gl.useProgram(lineProg);
          gl.uniformMatrix4fv(uLine.proj, false, cam.proj);
          gl.uniformMatrix4fv(uLine.view, false, cam.view);
          gl.uniform1f(uLine.defFactor, 0.0);
          gl.uniform4f(uLine.color, state.dark ? 0.86 : 0.10, state.dark ? 0.91 : 0.18, state.dark ? 0.98 : 0.32, state.dark ? 0.42 : 0.65);
          gl.lineWidth(1.2);
          gl.bindVertexArray(cadWireVao);
          gl.drawArrays(gl.LINES, 0, state.cadWireCount);
          gl.bindVertexArray(null);
        }

        for (var oi = 0; oi < state.parts.length; oi++) {
          if (state.parts[oi].floating) {
            drawPartOverlay(state.parts[oi], [0.96, 0.31, 0.14, 0.35], [1.0, 0.25, 0.08, 1.0], cam);
          }
        }
      }

      if (!showFem || state.pickMode) {
        for (var spIdx = 0; spIdx < state.supportPicks.length; spIdx++) {
          drawPickHighlight(state.supportPicks[spIdx], [0.06, 0.73, 0.51, 0.48], [0.02, 0.59, 0.41, 1.0], cam.proj, cam.view, cam.eye, false);
        }
        for (var lpIdx = 0; lpIdx < state.loadPicks.length; lpIdx++) {
          drawPickHighlight(state.loadPicks[lpIdx], [0.98, 0.45, 0.09, 0.52], [0.92, 0.35, 0.05, 1.0], cam.proj, cam.view, cam.eye, true);
        }
        drawJointsPreview(cam);
      } else if (state.loadPicks.length) {
        for (var alIdx = 0; alIdx < state.loadPicks.length; alIdx++) {
          var rawLoad = state.loadPicks[alIdx];
          var resolvedLoad = resolvePickGeometry(rawLoad);
          var loadDir = (rawLoad && (rawLoad.load_direction || rawLoad.direction)) ||
            (resolvedLoad && (resolvedLoad.load_direction || resolvedLoad.direction)) ||
            state.loadDirection;
          var arrowsOnly = buildArrowSegments(resolvedLoad, resolveDirVector(loadDir, resolvedLoad && resolvedLoad.plane_normal));
          drawDynamicLines(arrowsOnly, [0.92, 0.35, 0.05, 0.92], cam.proj, cam.view, 2.2);
        }
      }

      if (state.pickMode === 'joint_b' && state.pendingJointPart) {
        var pend = state.partById[String(state.pendingJointPart.part_id)] || state.pendingJointPart;
        drawPartOverlay(pend, [0.15, 0.42, 0.94, 0.45], [0.11, 0.31, 0.85, 1.0], cam);
      }

      if ((state.pickMode === 'joint_a' || state.pickMode === 'joint_b') && state.hoverPart) {
        var hPart = state.partById[String(state.hoverPart.part_id)] || state.hoverPart;
        var isPartA = state.pickMode === 'joint_a';
        drawPartOverlay(
          hPart,
          isPartA ? [0.18, 0.52, 0.98, 0.50] : [0.05, 0.72, 0.65, 0.50],
          isPartA ? [0.11, 0.38, 0.92, 1.0] : [0.03, 0.58, 0.52, 1.0],
          cam
        );
      } else if (state.pickMode && state.hoverPick) {
        var isSup = state.pickMode === 'support';
        drawPickHighlight(
          state.hoverPick,
          isSup ? [0.15, 0.39, 0.92, 0.45] : [0.98, 0.57, 0.24, 0.45],
          isSup ? [0.11, 0.31, 0.85, 1.0] : [0.96, 0.45, 0.09, 1.0],
          cam.proj,
          cam.view,
          cam.eye,
          !isSup
        );
      }
    }

    function raycastTriangleAt(clientX, clientY) {
      if (!state.studioMesh || !state.studioMesh.vertices_mm || !state.studioMesh.triangles) return null;
      var rect = canvas.getBoundingClientRect();
      if (rect.width < 2 || rect.height < 2) return null;
      var sx = clientX - rect.left;
      var sy = clientY - rect.top;
      var cam = getCameraMatrices(rect.width, rect.height);
      var invVp = mat4Invert(cam.vp);
      if (!invVp) return null;

      var ndcX = (sx / rect.width) * 2.0 - 1.0;
      var ndcY = 1.0 - (sy / rect.height) * 2.0;
      var nearWorld = transformVec4(invVp, [ndcX, ndcY, -1.0, 1.0]);
      var farWorld = transformVec4(invVp, [ndcX, ndcY, 1.0, 1.0]);
      if (Math.abs(nearWorld[3]) < 1e-9 || Math.abs(farWorld[3]) < 1e-9) return null;
      var rayOrigin = [nearWorld[0] / nearWorld[3], nearWorld[1] / nearWorld[3], nearWorld[2] / nearWorld[3]];
      var rayEnd = [farWorld[0] / farWorld[3], farWorld[1] / farWorld[3], farWorld[2] / farWorld[3]];
      var rayDir = vecNorm(vecSub(rayEnd, rayOrigin));

      var verts = state.studioMesh.vertices_mm;
      var tris = state.studioMesh.triangles;
      var bestT = Infinity;
      var bestTri = -1;
      for (var ti = 0; ti < tris.length; ti++) {
        var tr = tris[ti];
        var t = intersectRayTri(rayOrigin, rayDir, verts[tr[0]], verts[tr[1]], verts[tr[2]]);
        if (t !== null && t < bestT) {
          bestT = t;
          bestTri = ti;
        }
      }
      if (bestTri < 0) return null;
      return { triIndex: bestTri, cam: cam, rect: rect, sx: sx, sy: sy };
    }

    function pickRegionAt(clientX, clientY, mode) {
      if (!state.studioMesh || !state.studioMesh.vertices_mm || !state.studioMesh.triangles) return null;
      var rect = canvas.getBoundingClientRect();
      if (rect.width < 2 || rect.height < 2) return null;
      var sx = clientX - rect.left;
      var sy = clientY - rect.top;
      var cam = getCameraMatrices(rect.width, rect.height);

      if (mode === 'load') {
        var edges = state.studioMesh.pickable_edges || [];
        var bestEdge = null;
        var bestDistPx = 15.0;
        var bestDepth = Infinity;
        for (var ei = 0; ei < edges.length; ei++) {
          var edge = edges[ei];
          var seg = edge.segment_mm;
          if (!seg || seg.length < 2) continue;
          var p0 = projectPoint(cam.vp, seg[0], rect.width, rect.height);
          var p1 = projectPoint(cam.vp, seg[1], rect.width, rect.height);
          if (!p0 || !p1) continue;
          var dPx = distPointToSeg2D(sx, sy, p0[0], p0[1], p1[0], p1[1]);
          var midDepth = (p0[2] + p1[2]) * 0.5;
          if (dPx < bestDistPx - 1.0 || (Math.abs(dPx - bestDistPx) <= 1.0 && midDepth < bestDepth)) {
            bestDistPx = dPx;
            bestDepth = midDepth;
            bestEdge = edge;
          }
        }
        if (bestEdge) return bestEdge;
      }

      var hit = raycastTriangleAt(clientX, clientY);
      if (!hit) return null;
      var faceIdx = state.triToFace[hit.triIndex];
      var faces = state.studioMesh.pickable_faces || [];
      return faceIdx != null ? faces[faceIdx] : null;
    }

    function pickPartAt(clientX, clientY) {
      var hit = raycastTriangleAt(clientX, clientY);
      if (!hit) return null;
      var partIdx = state.triToPart[hit.triIndex];
      if (partIdx != null && state.parts[partIdx]) {
        return state.parts[partIdx];
      }
      var faceIdx = state.triToFace[hit.triIndex];
      var faces = (state.studioMesh && state.studioMesh.pickable_faces) || [];
      var face = faceIdx != null ? faces[faceIdx] : null;
      if (face && face.part_id != null) {
        return state.partById[String(face.part_id)] || { part_id: String(face.part_id), name: face.part_name || String(face.part_id), triIndices: [] };
      }
      return state.parts.length === 1 ? state.parts[0] : null;
    }

    function setCameraPreset(name) {
      var fitDist = (state.boundsRadius / Math.sin(19 * Math.PI / 180)) * 1.45;
      state.distance = Math.max(40, fitDist);
      if (name === 'front') {
        state.yaw = -Math.PI * 0.5;
        state.pitch = 0.04;
      } else if (name === 'side') {
        state.yaw = 0.0;
        state.pitch = 0.04;
      } else if (name === 'top') {
        state.yaw = -Math.PI * 0.5;
        state.pitch = 1.54;
      } else {
        state.yaw = -Math.PI * 0.65;
        state.pitch = 0.48;
      }
      state.dirty = true;
      renderScene();
    }

    function frameLoop(ts) {
      if (state.playing) {
        if (!state.lastFrameTs) state.lastFrameTs = ts;
        var dt = Math.min(0.1, (ts - state.lastFrameTs) * 0.001);
        state.lastFrameTs = ts;
        if (dt > 0.001) {
          state.fps = Math.round(1.0 / dt);
        }
        if (state.simMode === 'timeline' && state.timelinePoints.length > 0) {
          state.playPhase = (state.playPhase + dt * 0.22) % 1.0;
          var idx = Math.min(state.timelinePoints.length - 1, Math.floor(state.playPhase * state.timelinePoints.length));
          state.timelineIndex = idx;
          state.timelinePoint = state.timelinePoints[idx];
          state.loadFactor = (state.timelinePoint && state.timelinePoint.load_factor != null)
            ? Number(state.timelinePoint.load_factor)
            : 1.0;
          state.dirty = true;
          if (typeof options.onTimelineFrame === 'function') {
            options.onTimelineFrame(idx, state.timelinePoint);
          }
        } else {
          state.playPhase = (state.playPhase + dt * 0.55) % 1.0;
          state.loadFactor = 0.5 - 0.5 * Math.cos(state.playPhase * Math.PI * 2.0);
          state.dirty = true;
          if (typeof options.onPlaybackFrame === 'function') {
            options.onPlaybackFrame(state.loadFactor);
          }
        }
      } else {
        state.lastFrameTs = 0;
      }

      if (state.dirty) {
        state.dirty = false;
        renderScene();
      }
      if (state.playing) {
        state.rafId = window.requestAnimationFrame(frameLoop);
      } else {
        state.rafId = 0;
      }
    }

    function requestRender() {
      state.dirty = true;
      if (!state.rafId) {
        state.rafId = window.requestAnimationFrame(frameLoop);
      }
    }

    // Pointer interaction: orbit, pan, zoom, and 3D picking (left-drag always orbits smoothly; short click picks)
    var drag = null;
    canvas.addEventListener('contextmenu', function (e) { e.preventDefault(); });
    canvas.addEventListener('pointerdown', function (e) {
      try { canvas.setPointerCapture(e.pointerId); } catch (_err) { /* synthetic pointer */ }
      canvas.classList.add('is-dragging');
      drag = {
        id: e.pointerId,
        mode: (e.button === 2 || e.button === 1 || e.shiftKey) ? 'pan' : 'orbit',
        x: e.clientX,
        y: e.clientY,
        startX: e.clientX,
        startY: e.clientY,
        moved: 0,
        button: e.button,
        pickAtDown: e.button === 0
      };
    });

    canvas.addEventListener('pointermove', function (e) {
      if (drag && drag.id === e.pointerId) {
        var dx = e.clientX - drag.x;
        var dy = e.clientY - drag.y;
        drag.x = e.clientX;
        drag.y = e.clientY;
        drag.moved = Math.max(drag.moved, Math.hypot(e.clientX - drag.startX, e.clientY - drag.startY));
        if (drag.pickAtDown && drag.moved <= 4) {
          return;
        }
        if (drag.mode === 'orbit') {
          state.yaw -= dx * 0.008;
          state.pitch = Math.max(-1.54, Math.min(1.54, state.pitch + dy * 0.008));
        } else {
          var cam = getCameraMatrices(canvas.clientWidth || 640, canvas.clientHeight || 480);
          var right = [cam.view[0], cam.view[4], cam.view[8]];
          var upVec = [cam.view[1], cam.view[5], cam.view[9]];
          var scale = state.distance * 0.0012;
          state.target = vecAdd(state.target, vecAdd(vecScale(right, -dx * scale), vecScale(upVec, dy * scale)));
        }
        requestRender();
        return;
      }
      if (state.pickMode === 'joint_a' || state.pickMode === 'joint_b') {
        var hoverP = pickPartAt(e.clientX, e.clientY);
        var prevId = state.hoverPart ? state.hoverPart.part_id : null;
        var nextId = hoverP ? hoverP.part_id : null;
        if (prevId !== nextId) {
          state.hoverPart = hoverP;
          if (typeof options.onPartHover === 'function') {
            options.onPartHover(hoverP);
          }
          requestRender();
        }
      } else if (state.pickMode) {
        var hover = pickRegionAt(e.clientX, e.clientY, state.pickMode);
        if (hover !== state.hoverPick) {
          state.hoverPick = hover;
          if (typeof options.onRegionHover === 'function') {
            options.onRegionHover(hover);
          }
          requestRender();
        }
      }
    });

    function pickJointMarkerAt(clientX, clientY) {
      var hits = state.jointMarkerHits || [];
      if (!hits.length) return null;
      var rect = canvas.getBoundingClientRect();
      if (rect.width < 2 || rect.height < 2) return null;
      var sx = clientX - rect.left;
      var sy = clientY - rect.top;
      var best = null;
      var bestDist = 16.0;
      for (var i = 0; i < hits.length; i++) {
        var h = hits[i];
        var d = Math.hypot(sx - h.x, sy - h.y);
        if (d < bestDist - 0.5 || (Math.abs(d - bestDist) <= 0.5 && best && h.depth < best.depth)) {
          bestDist = d;
          best = h;
        }
      }
      return best;
    }

    function endDrag(e) {
      if (drag && drag.id === e.pointerId) {
        var cur = drag;
        drag = null;
        canvas.classList.remove('is-dragging');
        if (e.type === 'pointerup' && cur.pickAtDown && cur.moved <= 5) {
          var marker = !state.pickMode ? pickJointMarkerAt(e.clientX, e.clientY) : null;
          if (marker && typeof options.onJointMarkerPicked === 'function') {
            options.onJointMarkerPicked(marker.joint_id, marker);
            return;
          }
        }
        if (e.type === 'pointerup' && cur.pickAtDown && cur.moved <= 5 && state.pickMode) {
          if (state.pickMode === 'joint_a' || state.pickMode === 'joint_b') {
            var pickedPart = pickPartAt(e.clientX, e.clientY);
            if (pickedPart && typeof options.onPartPicked === 'function') {
              options.onPartPicked(state.pickMode, pickedPart);
            }
          } else {
            var picked = pickRegionAt(e.clientX, e.clientY, state.pickMode);
            if (picked && typeof options.onRegionPicked === 'function') {
              options.onRegionPicked(state.pickMode, picked);
            }
          }
        }
      }
    }
    canvas.addEventListener('pointerup', endDrag);
    canvas.addEventListener('pointercancel', endDrag);

    canvas.addEventListener('wheel', function (e) {
      e.preventDefault();
      var zoom = Math.exp(e.deltaY * 0.0012);
      state.distance = Math.max(state.boundsRadius * 0.25, Math.min(state.boundsRadius * 14.0, state.distance * zoom));
      requestRender();
    }, { passive: false });

    if (typeof window.ResizeObserver === 'function') {
      new window.ResizeObserver(function () {
        requestRender();
      }).observe(canvas);
    }

    return {
      supported: true,
      setStudioModel: function (mesh, assemblyMeta) {
        uploadStudioModel(mesh, assemblyMeta);
      },
      setAssemblyState: function (assembly) {
        syncAssemblyMeta(assembly);
        requestRender();
      },
      setSurfaceMesh: function (surfaceMesh, resultMeta) {
        uploadSurfaceMesh(surfaceMesh, resultMeta);
        requestRender();
      },
      setPicks: function (supportPicks, loadPicks) {
        state.supportPicks = normalizePickList(supportPicks);
        state.loadPicks = normalizePickList(loadPicks);
        requestRender();
      },
      setPickMode: function (mode, pendingPart) {
        state.pickMode = mode || null;
        state.hoverPick = null;
        state.hoverPart = null;
        state.pendingJointPart = pendingPart || null;
        canvas.classList.toggle('is-pick-mode', Boolean(state.pickMode));
        requestRender();
      },
      setLoadDirection: function (dirStr) {
        state.loadDirection = dirStr || '-Z';
        requestRender();
      },
      setVisualization: function (metric, scaleMode) {
        if (metric) state.metric = metric;
        if (scaleMode) state.scaleMode = scaleMode;
        requestRender();
      },
      setGhostVisible: function (visible) {
        state.showGhost = Boolean(visible);
        requestRender();
      },
      setSimMode: function (mode) {
        state.simMode = mode === 'timeline' ? 'timeline' : 'load_ramp';
        if (state.simMode === 'load_ramp') {
          state.timelinePoint = null;
        }
        requestRender();
      },
      setTimelinePoints: function (points) {
        state.timelinePoints = Array.isArray(points) ? points : [];
        if (state.timelineIndex >= state.timelinePoints.length) {
          state.timelineIndex = 0;
        }
      },
      setTimeState: function (point) {
        state.timelinePoint = point || null;
        if (point && point.load_factor != null) {
          state.loadFactor = Math.max(0.0, Math.min(1.0, Number(point.load_factor)));
        } else if (state.simMode === 'timeline') {
          state.loadFactor = 1.0;
        }
        requestRender();
      },
      isCrackVisible: function () {
        if (jointSeparationAnimated()) return effectiveBreakProgress() > 0.005;
        if (state.simMode === 'timeline') {
          return Boolean(
            state.timelinePoint &&
            state.timelinePoint.crack_active &&
            (state.crackRibbons.length > 0 || state.crackSegments.length > 0 || (state.failedJointMarkers.length > 0 && !jointSeparationAnimated()) || effectiveBreakProgress() > 0.005)
          );
        }
        return getActiveCrackSegments().length > 0 || hasActiveFailedJointMarkers() || effectiveBreakProgress() > 0.005;
      },
      isFractureSplitActive: function () {
        return effectiveBreakProgress() > 0.005;
      },
      setTheme: function (isDark) {
        state.dark = Boolean(isDark);
        requestRender();
      },
      setCameraPreset: function (name) {
        setCameraPreset(name);
      },
      setPlaying: function (wantPlay) {
        state.playing = Boolean(wantPlay) && Boolean(state.surfaceMesh);
        if (state.playing) {
          if (state.simMode === 'timeline' && state.timelinePoints.length > 0) {
            state.playPhase = state.timelineIndex / Math.max(1, state.timelinePoints.length);
          } else {
            state.playPhase = Math.acos(Math.max(-1, Math.min(1, 1.0 - 2.0 * state.loadFactor))) / (Math.PI * 2.0);
          }
          requestRender();
        }
      },
      setLoadFactor: function (factor) {
        state.loadFactor = Math.max(0.0, Math.min(1.0, Number(factor)));
        requestRender();
      },
      getLoadFactor: function () {
        return state.loadFactor;
      },
      renderNow: function () {
        renderScene();
      },
      beginExportRender: function (width, height) {
        state.exportOverride = {
          width: Math.max(320, Math.round(Number(width || 1920))),
          height: Math.max(240, Math.round(Number(height || 1080)))
        };
        renderScene();
      },
      endExportRender: function () {
        state.exportOverride = null;
        renderScene();
      },
      pickAtClient: function (cx, cy, mode) {
        return pickRegionAt(cx, cy, mode || state.pickMode || 'support');
      },
      pickPartAtClient: function (cx, cy) {
        return pickPartAt(cx, cy);
      },
      getMetrics: function () {
        return {
          supported: true,
          fps: state.fps,
          cadTriCount: state.cadTriCount / 3,
          femTriCount: state.femTriCount / 3,
          loadFactor: state.loadFactor,
          fractureSplitActive: effectiveBreakProgress() > 0.005,
        jointIndicatorsVisible: hasActiveFailedJointMarkers(),
          fractureStyle: state.fractureSplit.style || null,
          recommendedScale: state.recommendedScale,
          scaleMode: state.scaleMode
        };
      }
    };
  }

  window.StressTestViewport3D = {
    create: createController
  };
})();
