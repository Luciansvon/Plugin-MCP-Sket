
(() => {
  "use strict";
  const G = window.EcoGeometry;
  const K = window.EcoDraftKernel;
  const { add, sub, mul, dist, unit, perp, mix, arc, path, line, text, angle, clamp } = G;
  const marginMm = doc => clamp(Number(doc.options.margin_mm) || 10, 5, 25);
  const arrowSizeMm = style => clamp(Number(style.arrow_mm) || 2.5, .5, 10);
  const LAYERS = [
    ["00_BORDER", "#232c38", 0.35, []], ["01_CUT", "#182132", 0.35, []],
    ["02_VISIBLE", "#243648", 0.18, []], ["03_HIDDEN", "#576a7e", 0.10, [3, 1.5]],
    ["04_CENTER", "#265c97", 0.10, [5, 1, 1, 1]], ["05_HATCH", "#7b6049", 0.08, []],
    ["06_DIM", "#204978", 0.13, []], ["07_ANNO", "#283a50", 0.18, []],
    ["08_DETAIL", "#535591", 0.25, [4, 1, 1, 1]], ["99_DEFPOINTS", "#4982a2", 0.10, [1, 1]]
  ];
  const LAYER = Object.fromEntries(LAYERS.map(values => [values[0], values]));
  const DRAFT_SCALES = [10, 5, 2, 1, 1/2, 1/5, 1/10, 1/15, 1/20, 1/25, 1/50, 1/75, 1/100, 1/200, 1/500];
  // Left, right, up, and down in the orthographic camera frame.
  const PROJECTIONS = {
    front:["left","right","top","bottom"], back:["right","left","top","bottom"],
    right:["front","back","top","bottom"], left:["back","front","top","bottom"],
    top:["left","right","back","front"], bottom:["left","right","front","back"]
  };
  const CAMERA_KINDS = ["front","back","left","right","top","bottom"];
  const SIZES = { A0: [1189,841], A1: [841,594], A2: [594,420], A3: [420,297], A4: [297,210] };
  const uid = () => globalThis.crypto?.randomUUID?.() || Date.now().toString(36) + Math.random().toString(36).slice(2, 8);
  const rectangle = ([x0, y0, x1, y1], layer) => path([[x0,y0], [x1,y0], [x1,y1], [x0,y1]], true, layer);
  const scaleText = value => value >= 1 ? String(+value.toFixed(4)) + ":1" : "1:" + String(+(1/value).toFixed(4));

  function normalize(doc) {
    if (!doc || doc.schema_version !== 1 || !Array.isArray(doc.sheets) || !doc.sheets.length) throw Error("Berkas proyek tidak didukung.");
    doc.options ||= {};
    doc.options.template ||= "compact";
    doc.master ||= [];
    doc.parts ||= [];
    doc.scenes ||= [];
    doc.library ||= {};
    doc.units ||= { unit: "mm", decimals: 1, comma: true, dual: false, height: 2.5, arrow: "closed", prefix: "", suffix: "", tolerance: "" };
    for (const sheet of doc.sheets) {
      sheet.marks ||= [];
      sheet.annotations ||= [];
      sheet.dimensions ||= [];
      sheet.revisions ||= [];
      sheet.layers ||= {};
    }
    return doc;
  }

  function historyCopy(doc) {
    if (!doc) return doc;
    const { sheets, parts, ...settings } = doc;
    return {
      ...structuredClone(settings), parts,
      sheets: sheets.map(sheet => {
        const { views, ...edits } = sheet;
        return {
          ...structuredClone(edits),
          views: views.map(view => ({
            ...view,
            at: [...view.at],
            crop: view.crop ? [...view.crop] : view.crop,
            crop_circle: view.crop_circle ? [...view.crop_circle] : view.crop_circle,
            break_mm: view.break_mm ? [...view.break_mm] : view.break_mm,
            link: view.link ? { ...view.link } : view.link
          }))
        };
      })
    };
  }

  const layerVisible = (doc, sheet, item) => sheet.layers[item.layer]?.visible !== false
    && (item.layer !== "03_HIDDEN" || doc.options.hidden || sheet.layers[item.layer]?.visible === true);

  function clipping(a, b, r) {
    let l = 0, h = 1;
    for (const [p, q] of [[a[0]-r[0], b[0]-r[0]], [a[1]-r[1], b[1]-r[1]], [r[2]-a[0], r[2]-b[0]], [r[3]-a[1], r[3]-b[1]]]) {
      if (p < 0 && q < 0) return null;
      if (p < 0) l = Math.max(l, p / (p - q));
      if (q < 0) h = Math.min(h, p / (p - q));
    }
    return h > l ? [mix(a, b, l), mix(a, b, h)] : null;
  }

  function circleClip(a,b,[x,y,radius]) {
    const d=sub(b,a),o=sub(a,[x,y]);
    const alpha=G.dot(d,d),beta=G.dot(o,d),gamma=G.dot(o,o)-radius*radius;
    const disc=beta*beta-alpha*gamma;
    if(alpha<1e-14||disc<=0)return null;
    const lo=Math.max(0,(-beta-Math.sqrt(disc))/alpha),hi=Math.min(1,(-beta+Math.sqrt(disc))/alpha);
    return lo<hi?[mix(a,b,lo),mix(a,b,hi)]:null;
  }

  function clipFill(points, planes) {
    for (const plane of planes) {
      if (!points.length) break;
      const clipped = [];
      let a=points.at(-1), before=plane(a);
      for (const b of points) {
        const after=plane(b);
        if ((before>=0)!==(after>=0)) clipped.push(mix(a,b,before/(before-after)));
        if (after>=0) clipped.push(b);
        a=b; before=after;
      }
      points=clipped;
    }
    return points;
  }

  const placements = new WeakMap();
  function placedView(view) {
    const position = JSON.stringify([view.id, view.at, view.scale, view.crop, view.crop_circle, view.break_mm]);
    const cached = placements.get(view);
    if (cached?.source === view.view && cached.position === position) return cached.marks;
    const result = [];
    const geometry = view.view.marks.concat(view.view.snap_marks || []);
    const cutoff = view.view.marks.length;
    const crop = view.crop || [-1e10,-1e10,1e10,1e10];
    const partitions = [[crop,0]];
    if (view.break_mm) {
      const [left,right] = view.break_mm;
      const shift = Math.max(0,right-left-7/view.scale);
      partitions.splice(0,1,[[crop[0],crop[1],Math.min(crop[2],left),crop[3]],0],
        [[Math.max(crop[0],right),crop[1],crop[2],crop[3]],shift]);
    }
    const circle = view.crop_circle;
    const circlePlanes = circle ? Array.from({length:64},(_,i)=>{
      const theta=(i+.5)*G.TAU/64, u=[Math.cos(theta),Math.sin(theta)];
      const radius=circle[2]*Math.cos(Math.PI/64), center=circle.slice(0,2);
      return p=>radius-G.dot(u,sub(p,center));
    }) : [];
    for (const [region,shift] of partitions) {
      const [x0,y0,x1,y1]=region;
      if (x1<x0 || y1<y0) continue;
      const frame={at:[view.at[0]-shift*view.scale,view.at[1]],scale:view.scale};
      const planes=[p=>p[0]-x0,p=>x1-p[0],p=>p[1]-y0,p=>y1-p[1],...circlePlanes];
      for (const [i,mark] of geometry.entries()) {
        const put=shape=>result.push({...G.place(shape,frame.scale,frame.at),viewport:view.id,world:mark,frame,snapOnly:i>=cutoff});
        if (!view.crop && !circle && !view.break_mm) { put(mark); continue; }
        const [a,b,c,d] = G.bounds(mark);
        if (c<x0 || a>x1 || d<y0 || b>y1) continue;
        const corners=[[a,b],[c,b],[c,d],[a,d]];
        if (corners.every(p=>planes.every(plane=>plane(p)>=-G.EPS))) { put(mark); continue; }
        if (mark.fill) {
          const points=clipFill(mark.points,planes);
          if (points.length>=3) put({...mark,points});
          continue;
        }
        if (mark.kind==="text") continue;
        const points=G.shapePoints(mark,90);
        for (let n=1;n<points.length;n++) {
          let segment=clipping(points[n-1],points[n],region);
          if (segment && circle) segment=circleClip(...segment,circle);
          if (segment) put({...line(...segment,mark.layer),source:mark.source,color:mark.color});
        }
      }
    }
    placements.set(view, { source: view.view, position, marks: result });
    return result;
  }

  function templateMarks(doc, sheet, index) {
    const mode = sheet.template || doc.options.template || "compact";
    if (!sheet.master || mode === "blank") return [];
    const margin = marginMm(doc);
    const left = mode === "iso" ? Math.max(margin, 20) : margin;
    const right = sheet.width - margin, top = sheet.height - margin;
    if (mode === "frame") return [rectangle([left, margin, right, top], "00_BORDER")];
    if (mode === "compact") {
      const boxW = Math.min(96, Math.max(40, right - left)), bx = right - boxW, headY = margin + 15;
      const scale = sheet.views[0] ? scaleText(sheet.views[0].scale) : "";
      return [
        rectangle([left, margin, right, top], "00_BORDER"),
        rectangle([bx, margin, right, headY], "00_BORDER"),
        line([bx, margin + 7.5], [right, margin + 7.5], "00_BORDER"),
        line([right - 34, margin], [right - 34, margin + 7.5], "00_BORDER"),
        text([bx + 2.5, margin + 10], doc.project, 2.8),
        text([bx + 2.5, margin + 3], sheet.title, 2.1),
        text([right - 31.5, margin + 3], String(index + 1).padStart(2, "0") + "/" + String(doc.sheets.length).padStart(2, "0") + (scale ? " " + scale : ""), 2.0)
      ];
    }
    const items = [
      rectangle([left, margin, right, top], "00_BORDER"),
      line([left, margin + 19], [right, margin + 19], "00_BORDER"),
      text([left + 4, margin + 12], doc.project, 3.5),
      text([left + 4, margin + 6], sheet.title + (doc.options.client ? " · " + doc.options.client : ""), 2.5),
      text([left + 4, margin + 2], "Gambar " + (doc.options.drawn_by || "") + "    Periksa " + (doc.options.checked_by || ""), 1.8),
      text([right - 49, margin + 12], String(index + 1).padStart(2, "0") + "/" + String(doc.sheets.length).padStart(2, "0") + " · Rev " + (doc.options.revision || "A"), 3),
      text([right - 49, margin + 6], doc.options.date || "", 2.2)
    ];
    const projection = doc.options.projection === "first", x = right - 70, fx = x + (projection ? 0 : 2);
    items.push(arc([x + (projection ? 9 : -2), margin + 7], 2.2, 0, G.TAU, "07_ANNO"));
    items.push(path([[fx, margin + 4], [fx, margin + 10], [fx + 5, margin + 9], [fx + 5, margin + 5]], true, "07_ANNO"));
    if (sheet.views[0]) items.push(text([right - 94, margin + 12], scaleText(sheet.views[0].scale), 2.5));
    if (doc.options.zones !== false) {
      for (let i = 0; i < 8; i++) items.push(text([left + (right - left) * (i + 0.5) / 8, top + 2], String(i + 1), 2));
      for (let i = 0; i < 6; i++) items.push(text([left - 5, margin + (top - margin) * (i + 0.5) / 6], "FEDCBA"[i], 2));
    }
    if (["A0", "A1", "A2"].includes(doc.options.paper)) {
      for (let mx = right - 190; mx > left; mx -= 190) items.push(line([mx, margin - 3], [mx, margin], "00_BORDER"));
    }
    return items;
  }

  function defaultBomLayout(doc, sheet) {
    const margin = marginMm(doc);
    const leftMargin = Math.max(margin, 20);
    return {
      x: leftMargin + 4,
      y: sheet.height - margin - 6,
      width: clamp(sheet.width - leftMargin - margin - 8, 110, 178),
      font_mm: 2.1,
      max_rows: sheet.bom_offset ? clamp(Math.floor((sheet.height - 58) / 4.6), 8, 200) : 12
    };
  }

  const clipChars = (s, maxChars) => s.length <= maxChars || maxChars < 2 ? s.slice(0, maxChars) : s.slice(0, maxChars - 1) + "…";
  const fillRect = ([x0, y0, x1, y1], color) => ({ ...rectangle([x0, y0, x1, y1], "00_BORDER"), fill: true, color });

  function bomGeometry(doc, sheet) {
    const cfg = sheet.bom_layout || defaultBomLayout(doc, sheet);
    const x = Number(cfg.x) || 24, y = Number(cfg.y) || (sheet.height - 16);
    const width = clamp(Number(cfg.width) || 160, 80, sheet.width);
    const font = clamp(Number(cfg.font_mm) || 2.1, 1.4, 4.5);
    const capacity = clamp(Math.round(Number(cfg.max_rows) || 12), 1, 200);
    const offset = sheet.bom_offset || 0;
    const rows = doc.parts.slice(offset, offset + capacity);
    const titleH = 6.0, headH = 5.2, rowH = Math.max(font * 2.2, 4.4);
    const totalH = titleH + headH + rows.length * rowH;
    const bottomY = y - totalH, headerY = y - titleH, bodyY = headerY - headH;
    const ratios = [0.075, 0.315, 0.24, 0.275, 0.095];
    const colX = [x];
    for (const r of ratios) colX.push(colX.at(-1) + width * r);
    return { x, y, width, font, offset, rows, titleH, headH, rowH, bottomY, headerY, bodyY, colX };
  }

  function bomBounds(doc, sheet) {
    if (!sheet?.bom) return null;
    const { x, y, width, bottomY } = bomGeometry(doc, sheet);
    return [x, bottomY, x + width, y];
  }

  function bomMarks(doc, sheet) {
    const { x, y, width, font, offset, rows, rowH, bottomY, headerY, bodyY, colX } = bomGeometry(doc, sheet);
    const items = [
      fillRect([x, headerY, x + width, y], [230, 238, 248]),
      fillRect([x, bodyY, x + width, headerY], [242, 246, 251]),
      text([x + 2.2, y - 4.2], "Daftar potong", Math.min(font * 1.25, 3.2))
    ];
    ["No.", "Bagian", "Material", "P × L × T (mm)", "Qty"].forEach((name, i) => {
      items.push(text([colX[i] + 1.5, headerY - 3.6], name, font));
    });
    rows.forEach((part, rowIdx) => {
      const rowTop = bodyY - rowIdx * rowH, rowBot = rowTop - rowH;
      if (rowIdx % 2 === 1) items.push(fillRect([x, rowBot, x + width, rowTop], [247, 250, 253]));
      const values = [
        String(offset + rowIdx + 1),
        part.label || "",
        part.material || "",
        (part.dimensions || [0, 0, 0]).map(n => Number(n).toFixed(1)).join(" × "),
        String(part.count || 1)
      ];
      values.forEach((val, colIdx) => {
        const colW = colX[colIdx + 1] - colX[colIdx];
        const maxChars = Math.max(2, Math.floor((colW - 3.0) / (font * 0.52)));
        const clipped = clipChars(val, maxChars);
        const tx = colIdx === 4
          ? Math.max(colX[colIdx] + 1.2, colX[colIdx + 1] - 1.5 - clipped.length * font * 0.52)
          : colX[colIdx] + 1.5;
        items.push(text([tx, rowBot + (rowH - font) * 0.55], clipped, font));
      });
      items.push({ ...line([x, rowBot], [x + width, rowBot], "00_BORDER"), weight: 0.12 });
    });
    items.push({ ...line([x, headerY], [x + width, headerY], "00_BORDER"), weight: 0.24 });
    items.push({ ...line([x, bodyY], [x + width, bodyY], "00_BORDER"), weight: 0.24 });
    for (let i = 1; i < 5; i++) items.push({ ...line([colX[i], bottomY], [colX[i], headerY], "00_BORDER"), weight: 0.13 });
    items.push({ ...rectangle([x, bottomY, x + width, y], "00_BORDER"), weight: 0.35 });
    const shownEnd = offset + rows.length;
    if (offset === 0 && doc.parts.length > shownEnd) {
      items.push(text([x + 1.5, bottomY - 3.5], (doc.parts.length - shownEnd) + " baris lanjutan tersedia di panel", Math.max(1.6, font * 0.9)));
    }
    return items;
  }

  function viewportLabelMarks(view) {
    if (!view) return [];
    const b = view.crop || view.view.bounds;
    const origin = [view.at[0] + b[0] * view.scale, view.at[1] + b[1] * view.scale - 5];
    const magnitude = Math.max(20 / view.scale, 1);
    const major = 10 ** Math.floor(Math.log10(magnitude));
    let length = major;
    if (magnitude >= major * 5) length = major * 5;
    else if (magnitude >= major * 2) length = major * 2;
    const [x, y] = sub(origin, [0, 3.2]), end = x + length * view.scale;
    return [
      text(origin, view.view.title + "  " + scaleText(view.scale), 2.5),
      line([x, y], [end, y], "07_ANNO"),
      line([x, y - .7], [x, y + .7], "07_ANNO"),
      line([end, y - .7], [end, y + .7], "07_ANNO"),
      text([end + .9, y - .35], String(length) + " mm", 1.7)
    ];
  }

  function layoutGroups(doc, sheet, index) {
    const border = [];
    if (sheet.master) border.push(...doc.master, ...templateMarks(doc, sheet, index));
    const views = sheet.views.map(placedView);
    for (const view of sheet.views) {
      const b = view.crop || view.view.bounds;
      if (view.show_label) border.push(...viewportLabelMarks(view));
      if (view.break_mm) {
        const [a, z] = view.break_mm, gap = Math.max(0, z - a - 7 / view.scale);
        for (const v of [a, z - gap]) {
          const x = view.at[0] + v * view.scale, low = view.at[1] + b[1]*view.scale, high = view.at[1] + b[3]*view.scale;
          const middle = (high + low) / 2;
          border.push(path([[x,low],[x,middle-1.5],[x-1.3,middle],[x+1.3,middle+1.5],[x,high]], false, "08_DETAIL"));
        }
      }
    }
    if (sheet.bom) border.push(...bomMarks(doc, sheet));
    if (sheet.balloons && sheet.views.length) {
      const first=sheet.views[0], heads=new Map();
      for(const item of views[0]) {
        if(item.viewport!==first.id || !item.source || !["line","arc"].includes(item.kind)) continue;
        const part=item.source.split("/")[0];
        if(!heads.has(part))heads.set(part,item.kind==="arc"?item.c:mix(item.a,item.b,.5));
      }
      doc.parts.slice(0,40).forEach((part,i)=>{
        const from=heads.get(part.id);
        if(!from)return;
        const rows=Math.max(1,Math.floor((sheet.height-22-86)/5.8));
        const at=[sheet.width-20-9*Math.floor(i/rows),sheet.height-22-(i%rows)*5.8];
        border.push(line(from,sub(at,[2.5,0]),"07_ANNO"),arc(at,2.5,0,G.TAU,"07_ANNO"),text(sub(at,[1,.75]),String(sheet.balloon_numbers?.[part.id] ?? i+1),2));
      });
    }
    if(sheet.bom && sheet.views.length) {
      const first=sheet.views[0],byPart=new Map();
      for(const mark of views[0]) {
        if(mark.viewport!==first.id || mark.layer!=="02_VISIBLE" || !mark.source)continue;
        const id=mark.source.split("/")[0];
        const bounds=G.bounds(mark);
        const saved=byPart.get(id);
        byPart.set(id,saved?[Math.min(saved[0],bounds[0]),Math.min(saved[1],bounds[1]),Math.max(saved[2],bounds[2]),Math.max(saved[3],bounds[3])]:bounds);
      }
      for(const part of doc.parts.slice(0,30)) {
        const bounds=byPart.get(part.id);
        if(!bounds || (!part.grain && !part.edging?.length))continue;
        const center=[(bounds[0]+bounds[2])/2,(bounds[1]+bounds[3])/2];
        if(["x","y"].includes(part.grain)) {
          const vectors=part.grain==="x"?[[-5,0],[5,0],[3,1.2],[3,-1.2]]:[[0,-5],[0,5],[1.2,3],[-1.2,3]];
          const [a,b,c,d]=vectors.map(vector=>add(center,vector));
          border.push(line(a,b,"07_ANNO"),line(b,c,"07_ANNO"),line(b,d,"07_ANNO"));
        }
        if(part.edging?.length)border.push(text(sub(center,[5,4]),part.edging.join(", "),2));
      }
    }
    sheet.revisions.slice(-5).reverse().forEach((row, i) => border.push(text([sheet.width-100,34+i*3.2],row.join("   "),2.2)));
    const user = sheet.marks.map(item => ({ ...item, editId: item.id }));
    return [border, ...views, [...user, ...sheet.annotations]];
  }

  const sourceShape = item => item.frame ? item.world : item;
  const sourcePoint = (item,p) => item.frame ? mul(sub(p,item.frame.at),1/item.frame.scale) : p;
  const paperPoint = (item,p) => item.frame ? add(mul(p,item.frame.scale),item.frame.at) : p;
  const isCurve = item => item?.kind==="arc" || item?.kind==="ellipse";
  const deltaOf = (a,b) => b.map((value,i)=>value-a[i]);
  function lengthBetween(a,b) {
    const delta=deltaOf(a,b);
    return K ? K.distance_mm(delta[0],delta[1],delta[2] ?? 0) : Math.hypot(...delta);
  }

  function modelPoint(item, position, ref) {
    const shape=sourceShape(item), data=shape.measure;
    if (!data) return undefined;
    if (data.kind==="point") return ref.role==="center" || ref.role==="mid" ? data.point : undefined;
    if (data.kind==="line") {
      const t=G.projection(position,shape.a,shape.b).t;
      let fraction=clamp(t,0,1);
      if (data.depth) {
        const [a,b]=data.depth;
        fraction=fraction*a/((1-fraction)*b+fraction*a);
      }
      return data.ends[0].map((v,i)=>v+(data.ends[1][i]-v)*fraction);
    }
    if (data.kind==="curve") {
      if (ref.role==="center") return data.center;
      const t=data.start + data.sweep*G.curveFraction(shape,position);
      return data.center.map((v,i)=>v+data.u[i]*Math.cos(t)+data.v[i]*Math.sin(t));
    }
    return undefined;
  }

  function positionAt(item, ref) {
    const shape=sourceShape(item);
    const points=G.shapePoints(shape);
    if (!points.length) return sourcePoint(item,ref.point);
    if (ref.role==="center" && shape.c) return shape.c;
    if (ref.role==="start") return points[0];
    if (ref.role==="end") return points.at(-1);
    if (ref.role==="mid") return isCurve(shape) ? G.curvePoint(shape,.5) : mix(points[0],points.at(-1),.5);
    if (isCurve(shape) && Number.isFinite(ref.relative)) return G.curvePoint(shape,ref.relative);
    if (shape.kind==="line" || (shape.kind==="path" && ref.segment!==undefined)) {
      const i=clamp(ref.segment || 0,0,points.length-2);
      return mix(points[i],points[i+1],clamp(ref.relative || 0,0,1));
    }
    return G.nearest(shape,sourcePoint(item,ref.point)) || points[0];
  }

  function anchored(item, ref, position) {
    const shape=sourceShape(item), measure=shape.measure;
    const {kind,c,r,u,v,start,sweep}=item;
    const curve=isCurve(item) && ref.role!=="center" ? {kind,c,r,u,v,start,sweep} : undefined;
    return { ...ref, point:paperPoint(item,position), projected:item.frame ? position : undefined,
      model:modelPoint(item,position,ref), radius:measure?.radius, curve,
      sweep:measure?.full_sweep ?? (isCurve(shape) ? shape.sweep : undefined) };
  }

  function anchor(point, hit) {
    const item=hit?.item;
    const source=item?.editId ? "draft:"+item.editId : item?.source;
    if (!source || !hit.mode) return {point:[...point],status:"Detached",manual:true};
    const shape=sourceShape(item), p=sourcePoint(item,point);
    const center=hit.mode==="center" && shape.c;
    const middle=hit.mode==="node" || (hit.mode==="mid" && shape.kind==="line" && !item.frame);
    const location=(shape.kind==="line" || shape.kind==="path") ? G.pathLocation(G.shapePoints(shape),p) : undefined;
    let relative=location ? clamp(location.t,0,1) : undefined;
    if (isCurve(shape)) relative=G.curveFraction(shape,p);
    const ref={point:[...point],status:"Bound",source,viewport:item.editId ? undefined : item.viewport,kind:shape.kind,
      role:center ? "center" : middle ? "mid" : "nearest",relative,segment:location?.segment,signature:G.bounds(item.world || shape)};
    return anchored(item,ref,positionAt(item,ref));
  }

  const canonicalKind = kind => (kind === "arc" || kind === "ellipse") ? "curve" : kind;
  function resolve(ref, objects) {
    if (ref.manual || !ref.source) return ref;
    const group=objects.filter(item=>item.source && canonicalKind(sourceShape(item).kind)===canonicalKind(ref.kind) && item.viewport===ref.viewport);
    const hits=group.filter(item=>item.source===ref.source);
    const visibility = (item, position) => {
      const point=paperPoint(item,position), near=G.nearest(item,point);
      return ref.role==="center" || ref.role==="mid" || !near ? 0 : dist(near,point);
    };
    if (hits.length) {
      const candidates=hits.map(item=>{
        const position=positionAt(item,ref);
        return {item,position,miss:visibility(item,position),move:dist(paperPoint(item,position),ref.point)};
      });
      candidates.sort((a,b)=>Math.abs(a.miss-b.miss)>G.EPS ? a.miss-b.miss : a.move-b.move);
      const best=candidates[0];
      if (best.miss<=Math.max(.05,(best.item.frame?.scale || 1)*.01)) {
        return anchored(best.item,{...ref,status:"Bound"},best.position);
      }
      return {...ref,status:"Detached"};
    }
    if (ref.source.startsWith("draft:")) return {...ref,status:"Detached"};
    const sourcePart=ref.source.split("/")[0];
    const similar=group.filter(item=>{
      if (!ref.signature) return false;
      const bounds=G.bounds(item.world || item);
      const tolerance=Math.max(.1,Math.hypot(ref.signature[2]-ref.signature[0],ref.signature[3]-ref.signature[1])*.01);
      return bounds.every((n,i)=>Math.abs(n-ref.signature[i])<=tolerance);
    });
    const samePart=similar.filter(item=>item.source.split("/")[0]===sourcePart);
    const candidates=samePart.length ? samePart : similar;
    if (candidates.length===1) {
      const item=candidates[0];
      const position=positionAt(item,ref);
      if (visibility(item,position)<=.05) return anchored(item,{...ref,source:item.source,status:"ReboundViaFallback"},position);
    }
    return {...ref,status:"Detached"};
  }

  function dimValue(value, style) {
    const factors = { mm: 1, cm: 10, m: 1000, in: 25.4 };
    const suffix = style.unit === "in" ? "″" : "";
    const digits = clamp(Number(style.decimals) || 0, 0, 3);
    const result = (value/(factors[style.unit] || 1)).toFixed(digits);
    const trimmed = style.trim ? result.replace(/(\.\d*?[1-9])0+$|\.0+$/,"$1") : result;
    const display = style.comma ? trimmed.replace(".", ",") : trimmed;
    return display + suffix + (style.dual && style.unit !== "in" ? " [" + (value / 25.4).toFixed(3) + "″]" : "");
  }

  function arrow(base, vector, style) {
    const size = arrowSizeMm(style);
    const tip = add(base, mul(vector, size));
    const normal = mul(perp(vector), size*.22);
    if (style.arrow === "dot") return [arc(base,size*.17,0,G.TAU,"06_DIM")];
    if (style.arrow === "tick") return [line(add(base,mul(add(vector,perp(vector)),size*.4)),sub(base,mul(add(vector,perp(vector)),size*.4)),"06_DIM")];
    return [path([add(tip,normal),base,sub(tip,normal)], style.arrow !== "open", "06_DIM")];
  }

  function radialLeader(center, rim, target, caption, style) {
    const layer="06_DIM";
    const curve=rim.status==="Detached" ? undefined : rim.curve;
    const direction=dist(center,target)>G.EPS ? target : rim.point;
    const tip=curve ? G.curvePoint(curve,G.curveFraction(curve,direction)) : rim.point;
    const radial=unit(sub(tip,center));
    const arrowSize=arrowSizeMm(style);
    const elbow=add(tip,mul(radial,Math.max(arrowSize+1,G.dot(sub(target,tip),radial))));
    const left=radial[0]<-G.EPS || (Math.abs(radial[0])<=G.EPS && target[0]<center[0]);
    const [labelLeft,,labelRight]=G.bounds(caption);
    const clearance=Math.max(.8,caption.height*.35);
    const landing=add(elbow,[(left?-1:1)*(labelRight-labelLeft+2*clearance),0]);
    const at=[Math.min(landing[0],elbow[0])+clearance,elbow[1]+clearance];
    return [line(tip,elbow,layer),line(elbow,landing,layer),...arrow(tip,radial,style),{...caption,at}];
  }

  const angledViews = new Set(["iso","axo","aux","exploded","perspective","scene"]);
  function measurement(refs, sheet, fallback=1) {
    const ids=new Set(refs.map(ref=>ref.viewport).filter(Boolean));
    if (ids.size>1) throw Error("Pilih titik ukur dari viewport yang sama.");
    if (!ids.size || refs.some(ref=>!ref.viewport)) return {space:"paper",points:refs.map(ref=>ref.point)};
    const view=sheet.views.find(item=>item.id===ids.values().next().value);
    if (angledViews.has(view?.view.kind)) {
      if (refs.some(ref=>!ref.model)) throw Error("Gunakan snap pada geometri model. Jalankan Sync 3D untuk viewport lama.");
      return {space:"model",points:refs.map(ref=>ref.model)};
    }
    const scale=view?.scale || fallback;
    return {space:"projected",points:refs.map(ref=>ref.projected || mul(ref.point,1/scale))};
  }

  function linearAxis(a,b,target) {
    if (Math.abs(b[1]-a[1])<=G.EPS) return "x";
    if (Math.abs(b[0]-a[0])<=G.EPS) return "y";
    const outsideX=Math.max(0,Math.min(a[0],b[0])-target[0],target[0]-Math.max(a[0],b[0]));
    const outsideY=Math.max(0,Math.min(a[1],b[1])-target[1],target[1]-Math.max(a[1],b[1]));
    if (outsideX || outsideY) return outsideY>=outsideX ? "x" : "y";
    const [dx,dy]=sub(target,mix(a,b,.5));
    return Math.abs(dy)>=Math.abs(dx) ? "x" : "y";
  }

  function measuredAngle(a,b,c) {
    const u=deltaOf(a,b), v=deltaOf(a,c);
    const product=Math.hypot(...u)*Math.hypot(...v);
    if (product<=G.EPS*G.EPS) return 0;
    return Math.acos(clamp(u.reduce((total,value,i)=>total+value*v[i],0)/product,-1,1));
  }

  function measuredArea(points) {
    if (points[0].length===2) return G.area([path(points,true)]);
    const vectors=points.map(p=>deltaOf(points[0],p));
    const normal=[0,0,0];
    let perimeter=0;
    for (const [i,a] of vectors.entries()) {
      const b=vectors[(i+1)%vectors.length];
      perimeter+=lengthBetween(a,b);
      normal[0]+=a[1]*b[2]-a[2]*b[1];
      normal[1]+=a[2]*b[0]-a[0]*b[2];
      normal[2]+=a[0]*b[1]-a[1]*b[0];
    }
    const size=Math.hypot(...normal);
    if (size>G.EPS && vectors.some(p=>Math.abs(p.reduce((sum,n,i)=>sum+n*normal[i],0))/size>.05)) {
      throw Error("Pilih titik luas pada satu bidang model.");
    }
    return {enclosed:size/2,perimeter};
  }

  function dimensionMarks(dimension, style, sheet) {
    const refs = dimension.refs;
    const points = refs.map(ref => ref.point);
    const [a, b, c, d] = points;
    const detached = refs.some(ref => ref.status === "Detached" && !ref.manual);
    const layer = "06_DIM", kind = dimension.kind;
    if (!a || !b) return [];
    let measured;
    try {
      measured=measurement(refs.slice(0,kind==="DAN" ? 3 : 2),sheet,dimension.scale);
    } catch (error) {
      const invalid = text(c || a, error.message, 2.5, layer);
      invalid.color = [183,106,14];
      return [invalid];
    }
    const height = clamp(Number(style.height) || 2.5, 1, 30);
    const label = (at, value, rotation = 0) => {
      const shown = dimension.textOverride === undefined ? value : dimension.textOverride;
      let content = (style.prefix || "") + shown + (style.suffix || "") + (style.tolerance ? " " + style.tolerance : "");
      if (detached) content += " △";
      const result = text(at, content, height, layer, rotation);
      if (detached) result.color = [183,106,14];
      return result;
    };
    const [first,last,corner]=measured.points;
    if (kind === "DOR") {
      const delta=deltaOf(first,last);
      const target = c || add(b,[6,6]);
      return [line(b,target,layer), ...arrow(b,unit(sub(target,b)),style), label(add(target,[1,1]), "X " + dimValue(delta[0],style) + "  Y " + dimValue(delta[1],style))];
    }
    if (kind === "DAN" && c) {
      const t = angle(a,b), sweep = G.norm(angle(a,c)-t);
      const desired = Math.abs(sweep) <= Math.PI ? sweep : sweep - G.TAU;
      const radius = d ? dist(a,d) : Math.min(dist(a,b),dist(a,c))*.65;
      const mid = G.atAngle(a,radius+height,t+desired/2);
      return [line(a,b,layer),line(a,c,layer),arc(a,radius,t,desired,layer),label(mid,(measuredAngle(first,last,corner)*180/Math.PI).toFixed(1).replace(".",style.comma ? "," : ".")+"°")];
    }
    if (["DRA","DDI","DAR"].includes(kind)) {
      const radius=refs[0].radius ?? lengthBetween(first,last);
      let length = radius, prefix = "R";
      if (kind === "DDI") { length = radius * 2; prefix = "Ø"; }
      else if (kind === "DAR") { length = radius * Math.abs(refs[0].sweep ?? dimension.sweep ?? G.TAU); prefix = "⌒"; }
      const target=c || add(b,[7,5]);
      const value=prefix+dimValue(length,style);
      if (kind!=="DAR") return radialLeader(a,refs[1],target,label([0,0],value),style);
      return [line(a,b,layer),line(b,target,layer),...arrow(b,unit(sub(a,b)),style),label(add(target,[.8,.8]),value)];
    }
    const target = c || add(mix(a,b,.5),[0,6]);
    const aligned=kind==="DAL" || measured.space==="model";
    const component=aligned ? null : (dimension.axis || linearAxis(a,b,target));
    let axis=component==="x" ? [1,0] : component==="y" ? [0,1] : unit(sub(b,a));
    if (G.dot(sub(b,a),axis) < 0) axis = mul(axis,-1);
    const normal = perp(axis);
    const shift = G.dot(sub(target,a),normal);
    const base1 = add(a,mul(normal,shift));
    const base2 = add(base1,mul(axis,G.dot(sub(b,a),axis)));
    const delta=deltaOf(first,last);
    const saved=refs[0].projected && refs[1].projected ? undefined : dimension.actual;
    const distance=saved ?? (aligned ? Math.hypot(...delta) : Math.abs(delta[component==="x" ? 0 : 1]));
    const outside = height*3 > dist(base1,base2);
    const rotation = axis[0] < -0.0001 ? angle([0,0],mul(axis,-1)) : angle([0,0],axis);
    const direction = Math.sign(shift || 1);
    const extension = mul(normal, direction * 1.8);
    const textPoint = outside ? add(base2, add(mul(axis,1.5),mul(normal,height*.4))) : add(mix(base1,base2,.5),mul(normal,height*.48));
    return [line(a,add(base1,extension),layer), line(b,add(base2,extension),layer),
      line(base1,base2,layer), ...arrow(base1,axis,style), ...arrow(base2,mul(axis,-1),style), label(textPoint,dimValue(distance,style),rotation)];
  }

  const anchorSources = new WeakMap();
  const anchorKey = (source,kind) => source + "\u0000" + canonicalKind(kind);
  function modelAnchorSources(view) {
    const marks=placedView(view);
    const cached=anchorSources.get(marks);
    if (cached) return cached;
    const shapes=marks.filter(mark=>mark.source && mark.layer!=="05_HATCH");
    const indexed=new Map();
    for (const item of shapes) {
      const id=anchorKey(item.source,sourceShape(item).kind);
      if (!indexed.has(id)) indexed.set(id,[]);
      indexed.get(id).push(item);
    }
    const catalogue={shapes,indexed};
    anchorSources.set(marks,catalogue);
    return catalogue;
  }

  function rebuildDimensions(doc, sheet) {
    if (!sheet.dimensions.length) {sheet.annotations=[];return;}
    const viewports=new Map(sheet.views.map(view=>[view.id,view]));
    const editable=new Map(sheet.marks.filter(mark=>mark.id).map(mark=>["draft:"+mark.id,mark]));
    const rebuild=ref=>{
      if (ref.manual || !ref.source) return ref;
      if (!ref.viewport) {
        const mark=editable.get(ref.source);
        return resolve(ref,mark ? [{...mark,source:ref.source}] : []);
      }
      const view=viewports.get(ref.viewport);
      if (!view) return resolve(ref,[]);
      const {shapes,indexed}=modelAnchorSources(view);
      return resolve(ref,indexed.get(anchorKey(ref.source,ref.kind)) || shapes);
    };
    sheet.dimensions = sheet.dimensions.map(dimension => {
      const refs=dimension.refs.map(rebuild);
      return { ...dimension, refs };
    });
    sheet.annotations=sheet.dimensions.flatMap(dim=>
      dimensionMarks(dim,dim.style || doc.units,sheet).map(mark=>({...mark,dimensionId:dim.id})));
  }

  function reconnectDimensionRef(doc, sheet, dimension, refIndex, point, hit) {
    const fresh = anchor(point, hit);
    if (fresh.manual || fresh.status === "Detached") {
      throw Error("Pilih titik snap pada geometri atau objek 2D yang aktif.");
    }
    if (["DRA", "DDI", "DAR"].includes(dimension.kind) && hit?.item && isCurve(sourceShape(hit.item))) {
      const shape = sourceShape(hit.item);
      const curve = hit.item.frame ? G.place(shape, hit.item.frame.scale, hit.item.frame.at) : shape;
      const rim = G.nearest(curve, point);
      dimension.refs[0] = anchor(curve.c, { item: hit.item, mode: "center" });
      dimension.refs[1] = anchor(rim, { item: hit.item, mode: "nearest" });
    } else {
      if (refIndex < 0 || refIndex >= dimension.refs.length - 1) throw Error("Indeks tautan dimensi tidak valid.");
      dimension.refs[refIndex] = fresh;
    }
    delete dimension.actual;
    rebuildDimensions(doc, sheet);
    return dimension;
  }

  function moveDimension(dim, offset) {
    const placement=dim.refs.at(-1);
    return {...dim,refs:[...dim.refs.slice(0,-1),{...placement,point:add(placement.point,offset)}]};
  }

  function shortenedX(view, x, scale) {
    if (!view.break_mm || x<view.break_mm[1]) return x;
    const [left,right]=view.break_mm;
    return x-Math.max(0,right-left-7/scale);
  }

  function viewportBounds(view, scale=view.scale) {
    const [a,b,c,d]=view.crop || view.view.bounds;
    return [a,b,shortenedX(view,c,scale),d];
  }

  function viewportFrame(view) {
    const [a,b,c,d]=viewportBounds(view);
    return [...add(view.at,mul([a,b],view.scale)),...add(view.at,mul([c,d],view.scale))];
  }

  function viewportCenter(view) {
    const [a,b,c,d]=viewportFrame(view);
    return [(a+c)/2,(b+d)/2];
  }

  function projectionTarget(parent,point,firstAngle) {
    const center=viewportCenter(parent), [dx,dy]=sub(point,center);
    const code=K?.projected_view(CAMERA_KINDS.indexOf(parent.view.kind),Number(firstAngle),dx,dy);
    if (code!==undefined && code<0) return {kind:null,center:point};
    const horizontal=code===undefined ? Math.abs(dx)>=Math.abs(dy) : code%2===0;
    const sign=firstAngle ? -1 : 1;
    let direction = 3;
    if (horizontal) {
      direction = 0;
      if (dx * sign > 0) direction = 1;
    } else if (dy * sign > 0) direction = 2;
    const kind=code===undefined ? PROJECTIONS[parent.view.kind]?.[direction] : CAMERA_KINDS[Math.floor(code/2)];
    return {kind, axis:horizontal ? "horizontal" : "vertical",
      center:horizontal ? [point[0],center[1]] : [center[0],point[1]]};
  }

  const isDetailViewport = view => Boolean(view?.detail || view?.crop_circle);
  function resizeViewportFrame(view, handle, point) {
    const frame = viewportFrame(view);
    const next = [...frame];
    const clampEdge = (proposed, opposite, isHigh, minSpan) => K?.clamp_frame_edge
      ? K.clamp_frame_edge(proposed, opposite, isHigh ? 1 : 0, minSpan)
      : (isHigh ? Math.max(proposed, opposite + minSpan) : Math.min(proposed, opposite - minSpan));
    const toCrop = (paper, origin, scale) => K?.crop_bound
      ? K.crop_bound(paper, origin, scale)
      : (paper - origin) / Math.max(scale, 1e-6);
    if (handle.includes("w")) next[0] = clampEdge(point[0], frame[2], false, 5);
    if (handle.includes("e")) next[2] = clampEdge(point[0], frame[0], true, 5);
    if (handle.includes("s")) next[1] = clampEdge(point[1], frame[3], false, 5);
    if (handle.includes("n")) next[3] = clampEdge(point[1], frame[1], true, 5);
    if (view.locked) {
      return {
        frame: next,
        scale: view.scale,
        at: [...view.at],
        crop: [
          toCrop(next[0], view.at[0], view.scale),
          toCrop(next[1], view.at[1], view.scale),
          toCrop(next[2], view.at[0], view.scale),
          toCrop(next[3], view.at[1], view.scale)
        ]
      };
    }
    const oldW = frame[2] - frame[0], oldH = frame[3] - frame[1];
    const newW = next[2] - next[0], newH = next[3] - next[1];
    const useX = (handle.includes("e") || handle.includes("w")) && (!handle.includes("n") && !handle.includes("s") || Math.abs(newW / oldW - 1) >= Math.abs(newH / oldH - 1));
    const oldSpan = useX ? oldW : oldH, newSpan = useX ? newW : newH;
    const nextScale = K?.unlocked_scale
      ? K.unlocked_scale(view.scale, oldSpan, newSpan)
      : clamp(view.scale * (newSpan / Math.max(oldSpan, G.EPS)), 1e-5, 100);
    const [bx0, by0, bx1, by1] = viewportBounds(view, nextScale);
    const at = [
      handle.includes("w") ? frame[2] - bx1 * nextScale : frame[0] - bx0 * nextScale,
      handle.includes("s") ? frame[3] - by1 * nextScale : frame[1] - by0 * nextScale
    ];
    return {
      frame: [at[0] + bx0 * nextScale, at[1] + by0 * nextScale, at[0] + bx1 * nextScale, at[1] + by1 * nextScale],
      scale: nextScale,
      at,
      crop: view.crop ? [...view.crop] : null
    };
  }
  function applyViewportResize(sheet, view, handle, point) {
    const next = resizeViewportFrame(view, handle, point);
    if (view.locked) {
      view.crop = next.crop;
      if (sheet) reframeViewport(sheet, view, view.at, view.scale);
    } else {
      reframeViewport(sheet, view, next.at, next.scale);
    }
    return next;
  }

  function viewportAtCenter(view,center,scale=view.scale) {
    const [a,b,c,d]=viewportBounds(view,scale);
    const at=K ? [K.paper_origin(center[0],a,c,scale),K.paper_origin(center[1],b,d,scale)]
      : sub(center,mul([(a+c)/2,(b+d)/2],scale));
    return {...view,scale,at};
  }

  function projectionParent(sheet,view) {
    const {parent,axis,offset}=view.link || {};
    if (!parent || parent===view.id || !["horizontal","vertical"].includes(axis) || !Number.isFinite(offset)) return null;
    return sheet.views.find(item=>item.id===parent) || null;
  }

  function projectionLink(parent,view,axis) {
    const i=axis==="horizontal" ? 0 : 1;
    return {parent:parent.id,axis,offset:viewportCenter(view)[i]-viewportCenter(parent)[i]};
  }

  function linkedPosition(view,parent) {
    const axis=view.link.axis==="horizontal" ? 0 : 1;
    const center=viewportCenter(parent).map((value,i)=>K ? K.linked_coordinate(i,axis,value,view.link.offset)
      : value+(i===axis ? view.link.offset : 0));
    return viewportAtCenter(view,center,parent.scale);
  }

  function viewportChanges(sheet,view,at,scale=view.scale) {
    let next={...view,at,scale};
    const parent=projectionParent(sheet,view);
    if (parent) {
      next.link=projectionLink(parent,next,view.link.axis);
      next=linkedPosition(next,parent);
    }
    const updates=[{view,next}], updated=new Set([view.id]);
    for (const {next:source} of updates) {
      for (const child of sheet.views) {
        if (updated.has(child.id) || projectionParent(sheet,child)?.id!==source.id) continue;
        updated.add(child.id);
        updates.push({view:child,next:linkedPosition(child,source)});
      }
    }
    return updates;
  }

  function applyViewportFrame(sheet,view,at,scale) {
    if (view.scale===scale && view.at.every((value,i)=>value===at[i])) return;
    sheet.dimensions=sheet.dimensions.map(dim=>{
      const measurements=dim.refs.slice(0,-1);
      if (!measurements.length || measurements.some(ref=>ref.viewport!==view.id || ref.status==="Detached")) return dim;
      let sum=[0,0];
      for (const ref of measurements) {
        const local=ref.projected ? [shortenedX(view,ref.projected[0],scale),ref.projected[1]]
          : mul(sub(ref.point,view.at),1/view.scale);
        sum=add(sum,sub(add(at,mul(local,scale)),ref.point));
      }
      return moveDimension(dim,mul(sum,1/measurements.length));
    });
    view.at=at;
    view.scale=scale;
  }

  function reframeViewport(sheet,view,at,scale=view.scale) {
    for (const {view:current,next} of viewportChanges(sheet,view,at,scale)) {
      if (next.link) current.link=next.link;
      applyViewportFrame(sheet,current,next.at,next.scale);
    }
  }

  function reflowProjections(sheet) {
    for (const view of sheet.views) {
      if (view.link && !projectionParent(sheet,view)) view.link=null;
      if (!view.link && sheet.views.some(child=>child.link?.parent===view.id)) reframeViewport(sheet,view,view.at);
    }
  }

  function releaseProjectionLinks(sheet,viewId) {
    for (const view of sheet.views) {
      if (view.link && (view.id===viewId || view.link.parent===viewId)) view.link=null;
    }
  }

  function shiftViewport(sheet,view,offset) {
    reframeViewport(sheet,view,add(view.at,offset));
  }

  function fitViewport(view,sheet) {
    const [a,b,c,d]=viewportBounds(view);
    const fit=Math.min((sheet.width-45)/Math.max(1,c-a),(sheet.height-60)/Math.max(1,d-b));
    const scale=K ? K.fitted_scale(sheet.width,sheet.height,c-a,d-b) : DRAFT_SCALES.find(ratio=>ratio<=fit) || fit;
    const next=viewportAtCenter(view,[sheet.width/2,(sheet.height+20)/2],scale);
    reframeViewport(sheet,view,next.at,scale);
  }

  function addMarkup(sheet, items) {
    const added=items.map(item=>{
      const { world, editId, viewport, frame, measure, snapOnly, ...shape } = item;
      return { ...shape, id: uid() };
    });
    for (const mark of added) sheet.marks.push(mark);
    return added;
  }

  function matchSyncSheets(current, incoming, targets) {
    const updates=[];
    for (const [index, source] of incoming.sheets.entries()) {
      const saved=targets[index];
      if (!saved) continue;
      const target=current.sheets.find(sheet=>sheet.id===saved.id);
      if (target && target.views.length===saved.views.length && target.views.every((view,i)=>view.id===saved.views[i])) {
        updates.push([target,source]);
      }
    }
    return updates;
  }

  function mergeSync(current, incoming, index, targets) {
    normalize(incoming);
    if (!current || current.model_key !== incoming.model_key) return incoming;
    if (!current.sheets[index] || !incoming.sheets.length) return incoming;
    current.parts = incoming.parts;
    current.scenes = incoming.scenes || current.scenes || [];
    current.warnings = incoming.warnings;
    current.options.hidden = incoming.options.hidden;
    current.options.projection = incoming.options.projection;
    let updates;
    if (targets) updates = matchSyncSheets(current, incoming, targets);
    else if (incoming.sheets.length === current.sheets.length) updates = current.sheets.map((target, i) => [target, incoming.sheets[i]]);
    else updates = [[current.sheets[index], incoming.sheets[0]]];
    for (const [target,updated] of updates) {
      target.views=updated.views.map((next,i)=>{
        const previous=target.views[i];
        if(!previous || (previous.view.kind!==next.view.kind && !previous.source_scene))return { ...next,id:uid() };
        const title=isDetailViewport(previous) ? previous.view.title : next.view.title;
        return { ...previous,view:{...next.view,title} };
      });
      reflowProjections(target);
      rebuildDimensions(current,target);
    }
    return current;
  }

  window.EcoDocument = {
    uid, LAYERS, LAYER, DRAFT_SCALES, PROJECTIONS, SIZES, scaleText, rectangle, normalize, historyCopy, layerVisible,
    templateMarks, defaultBomLayout, bomBounds, bomMarks, viewportLabelMarks,
    placedView, layoutGroups, anchor, resolve, dimValue, measurement, linearAxis, measuredArea, lengthBetween, dimensionMarks, rebuildDimensions, reconnectDimensionRef,
    fitViewport, isDetailViewport, viewportBounds, viewportFrame, resizeViewportFrame, applyViewportResize, projectionTarget, projectionLink, projectionParent, viewportAtCenter,
    viewportChanges, reflowProjections, releaseProjectionLinks, addMarkup, matchSyncSheets, mergeSync, sourceShape, moveDimension, reframeViewport, shiftViewport
  };
})();
