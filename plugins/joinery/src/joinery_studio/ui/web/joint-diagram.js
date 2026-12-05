"use strict";

(() => {
  const roles = ["host", "guest"];
  const small = 1e-9;
  const add = (a, b) => [a[0] + b[0], a[1] + b[1], a[2] + b[2]];
  const subtract = (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
  const multiply = (a, size) => a.map((item) => item * size);
  const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
  const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
  const normalize = (a) => multiply(a, 1 / Math.max(Math.hypot(...a), small));
  const bounds = (values) => values.reduce(([min, max], value) => [Math.min(min, value), Math.max(max, value)], [Infinity, -Infinity]);

  const faces = [
    { indexes: [0, 2, 6, 4], axis: 0, sign: -1, shade: "side" },
    { indexes: [1, 3, 7, 5], axis: 0, sign: 1, shade: "side" },
    { indexes: [0, 1, 5, 4], axis: 1, sign: -1, shade: "front" },
    { indexes: [2, 3, 7, 6], axis: 1, sign: 1, shade: "front" },
    { indexes: [0, 1, 3, 2], axis: 2, sign: -1, shade: "side" },
    { indexes: [4, 5, 7, 6], axis: 2, sign: 1, shade: "top" }
  ];

  const symbols = {
    mortise_tenon: "M2 3h8v18H2z M10 9h4v2h8v4h-8v2h-4",
    half_lap: "M3 4h5v7h12v6H8v3H3z M8 11v6 M13 11V7h7v4",
    dado_rabbet: "M2 15l5-4h15l-5 8H2z M7 11v-7h10v8l-3 3H4 M16 10v4",
    bridle_joint: "M2 4h5v10h5V4h5v16H2z M12 8h10v4H12",
    dowel_domino: "M3 8a2.4 2.4 0 1 0 4.8 0 2.4 2.4 0 1 0-4.8 0 M3 16a2.4 2.4 0 1 0 4.8 0 2.4 2.4 0 1 0-4.8 0 M13 7a3 3 0 0 1 3-3h2a3 3 0 0 1 3 3v10a3 3 0 0 1-3 3h-2a3 3 0 0 1-3-3z",
    finger_joint: "M3 3h8v3h4v3h-4v3h4v3h-4v3h4v3H3z M17 6h4v15h-4",
    dovetail: "M3 3h7v3l5-2v8l-5-2v4l5-2v8l-5-2v3H3z M18 4h3v16h-3",
    cam_lock: "M7 12a6 6 0 1 0 12 0 6 6 0 1 0-12 0 M10 12h6 M13 9v6 M2 19h6 M3 17v4"
  };

  function paintSymbol(canvas, family) {
    const size = 24;
    const ratio = window.devicePixelRatio || 1;
    canvas.width = Math.round(size * ratio);
    canvas.height = Math.round(size * ratio);
    const context = canvas.getContext("2d");
    if (!context || !symbols[family]) return;
    context.scale(ratio, ratio);
    context.lineWidth = 1.38;
    context.lineCap = "round";
    context.lineJoin = "round";
    context.strokeStyle = getComputedStyle(canvas).color;
    context.stroke(new Path2D(symbols[family]));
  }

  function clippedStock(part, focus, padding) {
    const limits = part.axes.map((axis, index) => {
      const [min, max] = bounds(focus.map((point) => dot(subtract(point, part.center), axis)));
      const radius = part.half_sizes[index];
      const lower = Math.max(-radius, min - padding);
      const upper = Math.min(radius, max + padding);
      return lower < upper - small ? [lower, upper] : [-radius, radius];
    });
    const corners = Array.from({ length: 8 }, (_, corner) => part.axes.reduce((point, axis, index) =>
      add(point, multiply(axis, limits[index][(corner >> index) & 1])), part.center));
    return { corners, center: multiply(add(corners[0], corners[7]), .5), axes: part.axes };
  }

  function scene(packet, kind, separated) {
    const focus = packet.operations.flatMap(({ profile, extrusion }) => [...profile, ...profile.map((point) => add(point, extrusion))]);
    const span = Math.max(...[0, 1, 2].map((axis) => {
      const [low, high] = bounds(focus.map((point) => point[axis]));
      return high - low;
    }), small);
    const host = clippedStock(packet.parts.host, focus, span * .42);
    const guest = clippedStock(packet.parts.guest, focus, span * .42);
    const zero = [0, 0, 0];
    let shift = zero;
    if (separated) {
      const direction = ["half_lap", "bridle_joint"].includes(kind) ? [0, 0, 1] : normalize(subtract(guest.center, host.center));
      const [, outer] = bounds(host.corners.map((point) => dot(point, direction)));
      const [inner] = bounds(guest.corners.map((point) => dot(point, direction)));
      shift = multiply(direction, Math.min(span * .95, Math.max(span * .18, outer - inner + span * .1)));
    }
    const offsets = { host: zero, guest: shift };
    const stocks = { host, guest };
    const mouth = packet.operations.find(({ target, action }) => target === "host" && action === "cut");
    const nudge = mouth ? multiply(normalize(mouth.extrusion), -.28) : zero;
    const eye = normalize(add([.88, -1, .95], nudge));
    const right = normalize(cross([0, 0, 1], eye));
    const up = cross(eye, right);
    const project = (point) => [dot(point, right), -dot(point, up)];
    return { stocks, offsets, eye, project };
  }

  function trace(context, points, closed) {
    context.beginPath();
    context.moveTo(...points[0]);
    for (const point of points.slice(1)) context.lineTo(...point);
    if (closed) context.closePath();
  }

  function polygon(context, points, outline, fill, dashed = false) {
    trace(context, points, true);
    if (fill) {
      context.fillStyle = fill;
      context.fill();
    }
    line(context, outline, dashed);
  }

  function line(context, color, dashed = false) {
    context.strokeStyle = color;
    context.setLineDash(dashed ? [3, 2.5] : []);
    context.stroke();
    context.setLineDash([]);
  }

  function draw(canvas, packet, { kind, xray, exploded }) {
    const width = canvas.clientWidth;
    const height = canvas.clientHeight;
    const context = canvas.getContext("2d");
    if (!context || !width || !height) return;
    const ratio = window.devicePixelRatio || 1;
    canvas.width = Math.round(width * ratio);
    canvas.height = Math.round(height * ratio);
    context.scale(ratio, ratio);
    if (!packet || !packet.operations.length) return;

    const reference = packet.source === "example";
    const view = scene(packet, kind, exploded || reference);
    const stockFaces = roles.flatMap((role) => {
      const stock = view.stocks[role];
      const points = stock.corners.map((point) => add(point, view.offsets[role]));
      return faces.filter((face) => dot(stock.axes[face.axis], view.eye) * face.sign > small).map((face) => ({
        role, shade: face.shade, points: face.indexes.map((index) => points[index])
      }));
    });
    const operations = packet.operations.map(({ profile, extrusion, target, action }) => {
      const front = profile.map((point) => add(point, view.offsets[target]));
      return { action, front, back: front.map((point) => add(point, extrusion)) };
    });
    const samples = [...stockFaces.flatMap(({ points }) => points), ...operations.flatMap(({ front, back }) => [...front, ...back])]
      .map(view.project);
    const [left, right] = bounds(samples.map(([x]) => x));
    const [top, bottom] = bounds(samples.map(([, y]) => y));
    const scale = Math.min((width - 30) / Math.max(right - left, small), (height - 18) / Math.max(bottom - top, small));
    const screen = (point) => {
      const [x, y] = view.project(point);
      return [width / 2 + (x - (left + right) / 2) * scale, height / 2 + (y - (top + bottom) / 2) * scale];
    };
    const style = getComputedStyle(canvas);
    const color = (name) => style.getPropertyValue("--" + name).trim();
    const faceDepth = ({ points }) => points.reduce((total, point) => total + dot(point, view.eye), 0) / points.length;
    context.lineWidth = 1;
    context.lineJoin = "round";
    context.lineCap = "round";
    context.globalAlpha = xray || reference ? .72 : 1;
    stockFaces.sort((a, b) => faceDepth(a) - faceDepth(b)).forEach(({ points, role, shade }) => {
      polygon(context, points.map(screen), color(role + "-stroke"), color(role + "-" + shade));
    });
    context.globalAlpha = 1;
    for (const { action, front, back } of operations) {
      const outline = color(action === "cut" ? "operation-cut" : "operation-add");
      const surface = color(action === "cut" ? "operation-cut-fill" : "operation-add-fill");
      const entrance = front.map(screen);
      const end = back.map(screen);
      context.lineWidth = 1.45;
      if (xray || reference || action === "add") {
        context.globalAlpha = action === "cut" ? .65 : .9;
        polygon(context, end, outline, action === "add" ? surface : null, action === "cut");
        const interval = Math.max(1, Math.ceil(front.length / 4));
        for (let index = 0; index < front.length; index += interval) {
          trace(context, [entrance[index], end[index]], false);
          line(context, outline, action === "cut");
        }
      }
      context.globalAlpha = 1;
      polygon(context, entrance, outline, surface);
    }
  }

  window.joineryDiagram = { draw, paintSymbol };
})();
