
(() => {
  "use strict";

  const K = window.EcoDraftKernel;
  const TAU = Math.PI * 2;
  const EPS = 0.0001;
  const add = (a, b) => [a[0] + b[0], a[1] + b[1]];
  const sub = (a, b) => [a[0] - b[0], a[1] - b[1]];
  const mul = (a, n) => [a[0] * n, a[1] * n];
  const dot = (a, b) => a[0] * b[0] + a[1] * b[1];
  const cross = (a, b) => a[0] * b[1] - a[1] * b[0];
  const len = a => Math.hypot(...a);
  const dist = (a, b) => len(sub(a, b));
  const unit = a => mul(a, 1 / Math.max(len(a), Number.EPSILON));
  const perp = a => [-a[1], a[0]];
  const mix = (a, b, t) => add(a, mul(sub(b, a), t));
  const angle = (a, b) => Math.atan2(b[1] - a[1], b[0] - a[0]);
  const norm = value => ((value % TAU) + TAU) % TAU;
  const clamp = (value, a, b) => Math.min(b, Math.max(a, value));
  const atAngle = (c, r, t) => add(c, [r * Math.cos(t), r * Math.sin(t)]);
  const rotate = (p, t) => [p[0] * Math.cos(t) - p[1] * Math.sin(t), p[0] * Math.sin(t) + p[1] * Math.cos(t)];
  const mark = (kind, payload, layer = "02_VISIBLE") => ({ kind, layer, ...payload });
  const line = (a, b, layer) => mark("line", { a, b }, layer);
  const path = (points, closed = false, layer) => mark("path", { points, closed }, layer);
  const arc = (c, r, start = 0, sweep = TAU, layer) => mark("arc", { c, r, start, sweep }, layer);
  const text = (at, value, height = 2.5, layer = "07_ANNO", turn = 0) => mark("text", { at, text: value, height, angle: turn }, layer);
  const unitScale = token => {
    if (token.endsWith("cm")) return 10;
    if (token.endsWith("in")) return 25.4;
    if (token.endsWith("mm")) return 1;
    if (token.endsWith("m")) return 1000;
    return 1;
  };

  function calculate(input) {
    const source = input.replace(/\s+/g, "").replace(/,/g, ".");
    const tokens = source.match(/(?:\d+(?:\.\d*)?|\.\d+)(?:mm|cm|in|m)?|[()+\-*/]/g) || [];
    if (!source || tokens.join("") !== source || tokens.length > 80) throw Error("Masukkan angka atau rumus yang valid.");
    let offset = 0;
    function primary() {
      const token = tokens[offset++];
      if (token === "(") {
        const value = sum();
        if (tokens[offset++] !== ")") throw Error("Tutup tanda kurung.");
        return value;
      }
      if (token === "+" || token === "-") return (token === "-" ? -1 : 1) * primary();
      if (!token || !/^(?:\d|\.)/.test(token)) throw Error("Angka belum lengkap.");
      return Number.parseFloat(token) * unitScale(token);
    }
    function product() {
      let value = primary();
      while (["*", "/"].includes(tokens[offset])) {
        const op = tokens[offset++], next = primary();
        value = op === "*" ? value * next : value / next;
      }
      return value;
    }
    function sum() {
      let value = product();
      while (["+", "-"].includes(tokens[offset])) {
        const op = tokens[offset++], next = product();
        value = op === "+" ? value + next : value - next;
      }
      return value;
    }
    const result = sum();
    if (offset !== tokens.length || !Number.isFinite(result) || Math.abs(result) > 1e8) throw Error("Hasil rumus di luar batas.");
    return result;
  }

  function coordinate(raw, previous, heading) {
    let input = raw.trim();
    const relative = input.startsWith("@");
    if (relative) input = input.slice(1);
    const origin = previous || [0, 0];
    if (input.includes("<")) {
      const values = input.split("<");
      if (values.length !== 2) throw Error("Pakai format @jarak<sudut.");
      return atAngle(relative ? origin : [0, 0], calculate(values[0]), calculate(values[1]) * Math.PI / 180);
    }
    const delimiter = input.includes(";") ? ";" : ",";
    if (input.includes(delimiter)) {
      const values = input.split(delimiter);
      if (values.length !== 2) throw Error("Pakai format X,Y atau @X,Y.");
      const p = values.map(calculate);
      return relative ? add(origin, p) : p;
    }
    if (previous) return atAngle(previous, calculate(input), heading);
    throw Error("Masukkan titik X,Y.");
  }

  function circleThrough(a, b, c) {
    if (K) {
      const x=K.circle_component(...a,...b,...c,0);
      if (!Number.isFinite(x)) throw Error("Tiga titik harus membentuk lengkung.");
      return {center:[x,K.circle_component(...a,...b,...c,1)],radius:K.circle_component(...a,...b,...c,2)};
    }
    const p = sub(b, a), q = sub(c, a);
    const d = 2 * cross(p, q);
    if (Math.abs(d) < EPS) throw Error("Tiga titik harus membentuk lengkung.");
    const u = dot(p, p), v = dot(q, q);
    const center = add(a, [(q[1] * u - p[1] * v) / d, (p[0] * v - q[0] * u) / d]);
    return { center, radius: dist(center, a) };
  }

  function arcThrough(a, b, c, layer) {
    const { center, radius } = circleThrough(a, b, c);
    const first = angle(center, a), between = angle(center, b), last = angle(center, c);
    const positive = norm(last - first);
    const sweep = norm(between - first) <= positive + EPS ? positive : positive - TAU;
    return arc(center, radius, first, sweep, layer);
  }

  function regularPolygon(c, end, sides) {
    const r = dist(c, end), start = angle(c, end);
    return Array.from({ length: sides }, (_, index) => atAngle(c, r, start + index * TAU / sides));
  }

  function spline(control) {
    const result = [];
    for (let i = 0; i < control.length - 1; i++) {
      const a = control[Math.max(0, i - 1)], b = control[i], c = control[i + 1], d = control[Math.min(control.length - 1, i + 2)];
      const steps = clamp(Math.ceil(dist(b, c) / 1.5), 8, 64);
      for (let n = 0; n < steps; n++) {
        const t = n / steps;
        result.push([0, 1].map(j => 0.5 * ((2 * b[j]) + (c[j] - a[j]) * t
          + (2 * a[j] - 5 * b[j] + 4 * c[j] - d[j]) * t * t
          + (3 * b[j] - a[j] - 3 * c[j] + d[j]) * t * t * t)));
      }
    }
    result.push(control.at(-1));
    return result;
  }

  function curvePoint(item, fraction) {
    const t = item.start + fraction*item.sweep;
    const u = item.u || [item.r, 0], v = item.v || [0, item.r];
    return add(item.c, add(mul(u, Math.cos(t)), mul(v, Math.sin(t))));
  }

  function curveFraction(item, p) {
    const u = item.u || [item.r, 0], v = item.v || [0, item.r], vector = sub(p,item.c);
    const det = cross(u,v);
    if (Math.abs(det) <= EPS*EPS || Math.abs(item.sweep) <= EPS) return 0;
    const t = Math.atan2(cross(u,vector)/det, cross(vector,v)/det);
    const turn = norm(Math.sign(item.sweep)*(t-item.start));
    if (turn <= Math.abs(item.sweep)+EPS) return clamp(turn/Math.abs(item.sweep),0,1);
    return dist(curvePoint(item,0),p) <= dist(curvePoint(item,1),p) ? 0 : 1;
  }

  function pathLocation(points, p) {
    let best;
    for (let i = 1; i < points.length; i++) {
      const a=points[i-1], b=points[i];
      if (dist(a,b)<=EPS) continue;
      const hit=projection(p,a,b), distance=dist(hit.point,p);
      if (!best || distance<best.distance) best={...hit,distance,segment:i-1};
    }
    return best;
  }

  function shapePoints(item, steps = 30) {
    if (item.kind === "line") return [item.a, item.b];
    if (item.kind === "path") return item.closed ? [...item.points, item.points[0]] : item.points;
    if (item.kind === "text") return [item.at];
    if (item.kind === "arc" || item.kind === "ellipse") {
      const n = Math.max(2, Math.ceil(steps * Math.abs(item.sweep) / TAU));
      return Array.from({ length: n + 1 }, (_, i) => curvePoint(item,i/n));
    }
    return [];
  }

  function bounds(item) {
    if (item.kind === "arc" || item.kind === "ellipse") {
      const r = item.kind === "arc" ? [item.r, item.r] : [Math.hypot(item.u[0], item.v[0]), Math.hypot(item.u[1], item.v[1])];
      return [item.c[0] - r[0], item.c[1] - r[1], item.c[0] + r[0], item.c[1] + r[1]];
    }
    const points = shapePoints(item);
    const span = points.reduce((b, p) => [Math.min(b[0], p[0]), Math.min(b[1], p[1]), Math.max(b[2], p[0]), Math.max(b[3], p[1])], [Infinity, Infinity, -Infinity, -Infinity]);
    if (item.kind === "text") {
      span[2] += item.height * Math.max(item.text.length, 1) * 0.55;
      span[3] += item.height;
    }
    return span;
  }

  function place(item, scale, location) {
    const result = transform(item, point => add(location, mul(point, scale)));
    return { ...result, source: item.source };
  }

  function transform(item, apply) {
    const output = { ...item };
    if (item.kind === "line") return { ...output, a: apply(item.a), b: apply(item.b) };
    if (item.kind === "path") return { ...output, points: item.points.map(apply) };
    if (item.kind === "arc" || item.kind === "ellipse") {
      const center = apply(item.c);
      if (item.kind === "ellipse") return { ...output, c: center, u: sub(apply(add(item.c, item.u)), center), v: sub(apply(add(item.c, item.v)), center) };
      const x = sub(apply(add(item.c, [item.r, 0])), center);
      const y = sub(apply(add(item.c, [0, item.r])), center);
      const p = apply(atAngle(item.c, item.r, item.start));
      return { ...output, c: center, r: len(x), start: angle(center, p), sweep: cross(x, y) < 0 ? -item.sweep : item.sweep };
    }
    if (item.kind === "text") {
      const at = apply(item.at), target = apply(atAngle(item.at, item.height, item.angle || 0));
      return { ...output, at, height: dist(at, target), angle: angle(at, target) };
    }
    return output;
  }

  function projection(p, a, b, bounded = true) {
    const axis = sub(b, a);
    const t = dot(sub(p, a), axis) / Math.max(dot(axis, axis), EPS * EPS);
    return { point: mix(a, b, bounded ? clamp(t, 0, 1) : t), t };
  }

  function intersection(a, b, c, d, bounded = true) {
    const x = sub(b, a), y = sub(d, c), v = sub(c, a);
    const det = cross(x, y);
    if (Math.abs(det) < EPS) return undefined;
    const t = cross(v, y) / det, u = cross(v, x) / det;
    if (bounded && (t < -EPS || t > 1 + EPS || u < -EPS || u > 1 + EPS)) return undefined;
    return { point: mix(a, b, t), t, u };
  }

  function nearest(item, p) {
    if (item.kind === "text") {
      const box = bounds(item);
      return [clamp(p[0],box[0],box[2]),clamp(p[1],box[1],box[3])];
    }
    if (item.kind === "arc") return curvePoint(item,curveFraction(item,p));
    const points = shapePoints(item);
    const nearest = pathLocation(points,p)?.point || points[0];
    if (nearest && item.kind==="ellipse") return curvePoint(item,curveFraction(item,nearest));
    return nearest;
  }

  function inPolygon([x,y], points) {
    let inside=false;
    for (let i=0,j=points.length-1;i<points.length;j=i++) {
      const [a,b]=points[j], [c,d]=points[i];
      if ((b>y)!==(d>y) && x<(c-a)*(y-b)/(d-b)+a) inside=!inside;
    }
    return inside;
  }

  function withinWindow(item, rect, crossing) {
    const [left,bottom,right,top]=rect;
    const inside=([x,y])=>K ? Boolean(K.point_in_window(x,y,left,bottom,right,top))
      : x>=left-EPS && x<=right+EPS && y>=bottom-EPS && y<=top+EPS;
    if (!overlaps(bounds(item),rect)) return false;
    if (item.kind==="text") {
      const [a,b,c,d]=bounds(item);
      return crossing || (inside([a,b]) && inside([c,d]));
    }
    const points=shapePoints(item,64);
    if (!crossing) return points.every(inside);
    if (points.some(inside)) return true;
    const corners=[[left,bottom],[right,bottom],[right,top],[left,top]];
    if (item.fill && item.kind==="path" && inPolygon(corners[0],item.points)) return true;
    if (K) return points.slice(1).some((point,i)=>K.segment_crosses_window(...points[i],...point,...rect));
    return points.slice(1).some((point,i)=>corners.some((corner,j)=>intersection(points[i],point,corner,corners[(j+1)%4])));
  }

  const combine = (a, b) => [Math.min(a[0], b[0]), Math.min(a[1], b[1]), Math.max(a[2], b[2]), Math.max(a[3], b[3])];
  const overlaps = (a, b) => a[0] <= b[2] && a[2] >= b[0] && a[1] <= b[3] && a[3] >= b[1];

  class RTree {
    constructor(entities, branches = []) {
      const nodes = entities.map(item => ({ box: bounds(item), item })).filter(node => Number.isFinite(node.box[0]));
      this.root = this.pack(nodes.concat(branches.map(tree => tree.root).filter(node => Number.isFinite(node.box[0]))));
    }

    pack(entries) {
      if (entries.length < 16) return { children: entries, box: entries.reduce((a, b) => combine(a, b.box), [Infinity, Infinity, -Infinity, -Infinity]) };
      entries.sort((a, b) => a.box[0] + a.box[2] - b.box[0] - b.box[2]);
      const n = Math.ceil(Math.sqrt(entries.length / 12)) * 12;
      const children = [];
      for (let i = 0; i < entries.length; i += n) {
        const stripe = entries.slice(i, i + n).sort((a, b) => a.box[1] + a.box[3] - b.box[1] - b.box[3]);
        for (let j = 0; j < stripe.length; j += 12) children.push(this.pack(stripe.slice(j, j + 12)));
      }
      return this.pack(children);
    }

    near(p, radius) {
      return this.search([p[0] - radius, p[1] - radius, p[0] + radius, p[1] + radius]);
    }

    search(query) {
      const items = [];
      const stack = [this.root];
      while (stack.length) {
        const item = stack.pop();
        if (!overlaps(query, item.box)) continue;
        if (item.item) items.push(item.item);
        else stack.push(...item.children);
      }
      return items;
    }

    pick(p, radius, allowed = () => true) {
      let result, limit = radius;
      for (const item of this.near(p, radius)) {
        if (!allowed(item)) continue;
        const point = nearest(item, p);
        if (!point) continue;
        const d = dist(p, point);
        if (d <= limit) { result = { item, point }; limit = d; }
      }
      return result;
    }
  }

  const SNAP_MODES = [
    ["end", "Endpoint"], ["mid", "Midpoint"], ["center", "Center"],
    ["intersection", "Intersection"], ["apparent", "Apparent"], ["perp", "Perpendicular"],
    ["tangent", "Tangent"], ["quadrant", "Quadrant"], ["node", "Node"],
    ["nearest", "Nearest"], ["extension", "Extension"]
  ];

  function snap(tree, p, radius, modes, previous, allowed = () => true) {
    const list = tree.near(p, radius);
    const segments = [];
    let result, best = Infinity;
    const addCandidate = (mode, point, item, penalty = 0) => {
      if (!modes.has(mode) || !point) return;
      const distance = dist(p, point);
      if (distance > radius) return;
      const score = distance + penalty * radius;
      if (score < best) { best = score; result = { mode, point, item }; }
    };
    for (const item of list) {
      if (item.kind === "text" || !allowed(item)) continue;
      const curve = item.kind === "arc" || item.kind === "ellipse";
      const points = shapePoints(item, 18);
      if (!points.length) continue;
      if (modes.has("end")) {
        if (!curve && item.kind === "path") {
          for (const point of item.points) addCandidate("end", point, item);
        } else if (!curve || Math.abs(item.sweep) < TAU - EPS) {
          addCandidate("end", points[0], item);
          addCandidate("end", points.at(-1), item);
        }
      }
      if (curve) {
        addCandidate("center", item.c, item);
        if (modes.has("quadrant")) {
          const u = item.u || [item.r, 0], v = item.v || [0, item.r];
          [u, v, mul(u, -1), mul(v, -1)].forEach(vector => {
            const point = add(item.c, vector);
            if (item.kind === "ellipse" || dist(nearest(item, point), point) < EPS) addCandidate("quadrant", point, item);
          });
        }
        if (previous && item.kind === "arc" && modes.has("tangent")) {
          const d = dist(previous, item.c);
          if (d > item.r) {
            const base = angle(item.c, previous), delta = Math.acos(item.r / d);
            for (const t of [base + delta, base - delta]) {
              const candidate = atAngle(item.c, item.r, t);
              if (dist(nearest(item, candidate), candidate) < EPS) addCandidate("tangent", candidate, item);
            }
          }
        }
        if (modes.has("mid")) addCandidate("mid", points[Math.floor(points.length / 2)], item, 0.15);
      }
      if (item.source?.includes("/joint:")) addCandidate("node", mix(points[0], points.at(-1), 0.5), item);
      for (let i = 1; i < points.length; i++) {
        const a = points[i - 1], b = points[i];
        if (!curve) addCandidate("mid", mix(a, b, 0.5), item, 0.1);
        if (previous && modes.has("perp")) {
          const hit = projection(previous, a, b, false);
          if (hit.t >= 0 && hit.t <= 1) addCandidate("perp", hit.point, item);
        }
        if (!curve && modes.has("extension")) {
          const hit = projection(p, a, b, false);
          if (hit.t < 0 || hit.t > 1) addCandidate("extension", hit.point, item, 0.4);
        }
        if (segments.length < 48 && (modes.has("intersection") || modes.has("apparent"))) {
          segments.push({ a, b, item });
        }
      }
      if (modes.has("nearest")) addCandidate("nearest", nearest(item, p), item, 0.45);
    }
    for (let i = 0; i < segments.length; i++) {
      for (let j = i + 1; j < segments.length; j++) {
        const first = segments[i], next = segments[j];
        if (first.item === next.item) continue;
        const hit = intersection(first.a, first.b, next.a, next.b, false);
        if (!hit) continue;
        const inSegments = hit.t >= -EPS && hit.t <= 1 + EPS && hit.u >= -EPS && hit.u <= 1 + EPS;
        if (inSegments) addCandidate("intersection",hit.point,first.item);
        addCandidate("apparent",hit.point,first.item,inSegments ? .08 : .2);
      }
    }
    return result;
  }

  function lineOffset(points, distance, closed) {
    if (points.length < 2) throw Error("Pilih garis atau polyline.");
    const lines = [];
    for (let i = 0; i < points.length - (closed ? 0 : 1); i++) {
      const a = points[i], b = points[(i + 1) % points.length];
      const offset = mul(perp(unit(sub(b, a))), distance);
      lines.push([add(a, offset), add(b, offset)]);
    }
    return points.map((point, i) => {
      if (!closed && i === 0) return lines[0][0];
      if (!closed && i === points.length - 1) return lines.at(-1)[1];
      const before = lines[(i + lines.length - 1) % lines.length], after = lines[i];
      const hit = intersection(...before, ...after, false);
      return hit && dist(hit.point, point) <= Math.abs(distance) * 15 ? hit.point : after[0];
    });
  }

  function area(items) {
    let enclosed = 0, perimeter = 0;
    for (const item of items) {
      if (item.kind === "arc") {
        perimeter += item.r * Math.abs(item.sweep);
        if (Math.abs(item.sweep) >= TAU - EPS) enclosed += Math.PI * item.r ** 2;
        continue;
      }
      const points = shapePoints(item, 200);
      for (let i = 1; i < points.length; i++) perimeter += dist(points[i - 1], points[i]);
      if (item.kind === "ellipse" && Math.abs(item.sweep) >= TAU - EPS) {
        enclosed += Math.PI*Math.abs(cross(item.u,item.v));
      } else if (item.closed) {
        enclosed += Math.abs(points.reduce((sum, p, i) => sum + cross(p, points[(i + 1) % points.length]), 0)) * 0.5;
      }
    }
    return { enclosed, perimeter };
  }

  window.EcoGeometry = {
    TAU, EPS, add, sub, mul, dot, cross, len, dist, unit, perp, mix, angle, norm, clamp, atAngle, rotate,
    mark, line, path, arc, text, calculate, coordinate, circleThrough, arcThrough, regularPolygon, spline,
    shapePoints, curvePoint, curveFraction, pathLocation, bounds, place, transform, projection, intersection, nearest, inPolygon, withinWindow, RTree, SNAP_MODES, snap, lineOffset, area
  };
})();
