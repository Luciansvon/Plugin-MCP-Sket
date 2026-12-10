
(() => {
  "use strict";
  const G = window.EcoGeometry, D = window.EcoDocument;

  const hex = value => value.toString(16).padStart(2,"0");
  const padded = ([a,b,c,d], margin) => [a-margin,b-margin,c+margin,d+margin];

  function trace(path, item, unifyWinding = false) {
    if (item.kind === "line") {
      path.moveTo(...item.a);
      path.lineTo(...item.b);
    } else if (item.kind === "path") {
      const points = item.points;
      if (!points.length) return;
      let reverse = false;
      if (unifyWinding) {
        const area = points.reduce((sum, [x, y], i) => {
          const [u, v] = points[(i + 1) % points.length];
          return sum + x * v - y * u;
        }, 0);
        reverse = area < 0;
      }
      path.moveTo(...points[reverse ? points.length - 1 : 0]);
      for (let i = 1; i < points.length; i++) path.lineTo(...points[reverse ? points.length - 1 - i : i]);
      if (item.closed) path.closePath();
    } else if (item.kind === "arc" && item.r > 0) {
      path.moveTo(...G.atAngle(item.c, item.r, item.start));
      path.arc(...item.c, item.r, item.start, item.start + item.sweep, item.sweep < 0);
    } else if (item.kind === "ellipse") {
      if (Math.abs(item.u[0] * item.v[1] - item.u[1] * item.v[0]) <= 1e-6) {
        const pts = G.shapePoints(item, 48);
        if (pts.length) {
          path.moveTo(...pts[0]);
          for (let i = 1; i < pts.length; i++) path.lineTo(...pts[i]);
        }
      } else {
        const unitArc = new Path2D();
        unitArc.arc(0, 0, 1, item.start, item.start + item.sweep, item.sweep < 0);
        path.addPath(unitArc, new DOMMatrix([...item.u, ...item.v, ...item.c]));
      }
    }
  }

  function paintText(ctx, item, color) {
    ctx.save();
    ctx.fillStyle = color;
    ctx.translate(...item.at);
    ctx.rotate(item.angle || 0);
    ctx.scale(1, -1);
    ctx.font = item.height + "px Noto Sans, Segoe UI, sans-serif";
    ctx.textBaseline = "alphabetic";
    ctx.fillText(item.text, 0, 0);
    ctx.restore();
  }

  function drawMark(ctx, item, color, weight, dash = []) {
    if (item.kind === "text") { paintText(ctx, item, color); return; }
    const path = new Path2D();
    trace(path, item);
    if (item.fill) {
      ctx.fillStyle = color;
      ctx.fill(path);
    } else {
      ctx.strokeStyle = color;
      ctx.lineWidth = weight;
      ctx.setLineDash(dash);
      ctx.stroke(path);
    }
  }

  function groupPaths(marks, styleFor) {
    const batches = [];
    let batch = null;
    for (const item of marks) {
      const style = styleFor(item);
      if (item.kind === "text" || (item.fill && (!item.viewport || item.kind !== "path"))) {
        batches.push({ ...style, item });
        batch = null;
        continue;
      }
      if (!batch || batch.count >= 512 || batch.color !== style.color || batch.weight !== style.weight
          || batch.dash !== style.dash || batch.fill !== Boolean(item.fill)) {
        batch = { ...style, fill: Boolean(item.fill), path: new Path2D(), count: 0 };
        batches.push(batch);
      }
      trace(batch.path, item, batch.fill);
      batch.count++;
    }
    return batches;
  }

  function drawPaths(ctx, batches, zoom, lwt) {
    for (const { item, path, color, weight, dash, fill } of batches) {
      // Lineweight is a physical paper millimetre value. Because ctx is already
      // in paper mm (scaled by zoom), use desired mm directly when LWT is ON
      // (clamped only to a 0.6px hairline floor so thin lines stay visible),
      // so lines never bloat when zooming out.
      const desired = weight ?? .18;
      const width = lwt ? Math.max(desired, .6 / zoom) : (1 / zoom);
      if (item) drawMark(ctx, item, color, width, dash);
      else if (fill) {
        ctx.fillStyle = color;
        ctx.fill(path);
      } else {
        ctx.strokeStyle = color;
        ctx.lineWidth = width;
        ctx.setLineDash(dash);
        ctx.stroke(path);
      }
    }
  }

  const rasterCache = new Map();
  function resolveRaster(base64, onLoad) {
    if (!base64) return null;
    let entry = rasterCache.get(base64);
    if (!entry) {
      if (rasterCache.size >= 40) rasterCache.delete(rasterCache.keys().next().value);
      const img = new Image();
      entry = { img, ready: false };
      img.onload = () => { entry.ready = true; onLoad(); };
      img.src = "data:image/png;base64," + base64;
      rasterCache.set(base64, entry);
    }
    return entry.ready ? entry.img : null;
  }

  function preparePaths(marks, doc, sheet, skipModelFills = false) {
    const layerStyles = new Map();
    const profile = doc.options.profile;
    return groupPaths(marks.filter(item => !item.snapOnly && !(skipModelFills && item.fill && item.viewport && item.layer === "02_VISIBLE")), item => {
      let style = layerStyles.get(item.layer);
      if (!style) {
        const config = sheet.layers[item.layer] || {};
        const layer = D.LAYER[item.layer] || D.LAYER["02_VISIBLE"];
        style = { color:config.color || layer[1], weight:config.weight || layer[2], dash:config.dash || layer[3],
          override:config.color, colors:new Map() };
        layerStyles.set(item.layer, style);
      }
      const ownWeight = item.weight, ownDash = item.dash;
      const material = Array.isArray(item.color) && (item.fill || !style.override) ? item.color : null;
      const keep = item.fill && material;
      if (!keep && profile === "mono" && item.layer !== "99_DEFPOINTS") {
        if (ownWeight != null || ownDash != null) return { color:"#182334", weight:ownWeight ?? style.weight, dash:ownDash ?? style.dash };
        return style.mono ||= { color:"#182334", weight:style.weight, dash:style.dash };
      }
      const key = material ? (material[0] * 65536 + material[1] * 256 + material[2]) : -1;
      const cacheKey = profile === "gray" && keep ? key + 16777216 : key;
      if (style.colors.has(cacheKey)) return style.colors.get(cacheKey);
      let color = material ? "#" + material.map(hex).join("") : style.color;
      if (profile === "gray" && !keep) {
        const [r,g,b] = material || color.slice(1).match(/../g).map(c => parseInt(c,16));
        color = "#" + hex(Math.round(r*.2126+g*.7152+b*.0722)).repeat(3);
      }
      const resolved = { color, weight:ownWeight ?? style.weight, dash:ownDash ?? style.dash };
      style.colors.set(cacheKey, resolved);
      return resolved;
    });
  }

  function prepareGroup(items, doc, sheet, skipModelFills = false) {
    const marks = items.filter(item => D.layerVisible(doc, sheet, item));
    const selectable = new Map();
    for (const item of marks) {
      if (item.fill || sheet.layers[item.layer]?.locked) continue;
      const id = item.editId || item.dimensionId || item.source?.split("/", 1)[0];
      if (!id) continue;
      if (!selectable.has(id)) selectable.set(id, []);
      selectable.get(id).push(item);
    }
    return {
      marks, selectable, paths:preparePaths(marks,doc,sheet,skipModelFills),
      index: new G.RTree(marks.filter(item => !item.fill && !sheet.layers[item.layer]?.locked))
    };
  }

  class BoardCanvas {
    constructor(element, canvas, interaction) {
      this.element = element;
      this.canvas = canvas;
      this.interaction = interaction;
      this.ctx = canvas.getContext("2d");
      this.overlay = interaction.getContext("2d");
      this.sheet = null;
      this.fit = 1;
      this.magnification = 1;
      this.pan = [0,0];
      this.selection = new Set();
      this.grips = [];
      this.parts = [];
      this.groups = [];
      this.viewGroups = new WeakMap();
      this.snap = null;
      this.preview = [];
      this.lwt = true;
      this.grid = false;
      this.index = new G.RTree([]);
      this.resizeObserver = new ResizeObserver(() => this.resize());
      this.resizeObserver.observe(element);
      this.resize();
    }
    resize() {
      const box = this.element.getBoundingClientRect();
      const w = Math.max(1,box.width), h = Math.max(1,box.height);
      const ratio = Math.min(2,window.devicePixelRatio || 1);
      if (w === this.w && h === this.h && ratio === this.ratio) return;
      Object.assign(this, { w, h, ratio });
      for (const canvas of [this.canvas,this.interaction]) {
        canvas.width = Math.round(w*ratio);
        canvas.height = Math.round(h*ratio);
      }
      this.sceneState = null;
      this.hasDrawnInteraction = false;
      this.recalculateFit();
      this.repaint();
    }
    recalculateFit() {
      if (!this.sheet) return;
      this.fit = Math.max(.06,Math.min((this.w-28)/this.sheet.width,(this.h-32)/this.sheet.height));
    }
    data(doc, index, reset = false) {
      this.doc = doc;
      this.sheet = doc?.sheets[index] || null;
      this.groups = [];
      this.modelGroups = new Map();
      this.previewPaths = new WeakMap();
      if (this.sheet) {
        const hasRasters = this.sheet.views.some(v => Boolean(v.view.raster?.png_base64));
        const signature = JSON.stringify([doc.options.profile, doc.options.hidden, this.sheet.layers, hasRasters]);
        const groups = D.layoutGroups(doc, this.sheet, index);
        this.groups = groups.map((marks, i) => {
          if (i === 0 || i === groups.length - 1) return prepareGroup(marks, doc, this.sheet);
          const viewRaster = Boolean(this.sheet.views[i - 1]?.view?.raster?.png_base64);
          const cached = this.viewGroups.get(marks);
          if (cached?.signature === signature && cached?.viewRaster === viewRaster) return cached.group;
          const group = prepareGroup(marks, doc, this.sheet, viewRaster);
          this.viewGroups.set(marks, { signature, viewRaster, group });
          return group;
        });
        this.modelGroups = new Map(this.sheet.views.map((view,i)=>[view.id,this.groups[i+1]]));
      }
      this.index = new G.RTree([], this.groups.map(group => group.index));
      this.sceneState = null;
      if (reset) this.home();
      else { this.recalculateFit(); this.repaint(); }
    }
    get marks() { return this.groups.flatMap(group => group.marks); }
    get editableMarks() {
      return (this.groups.at(-1)?.marks || []).filter(item=>!this.sheet.layers[item.layer]?.locked);
    }
    surfaceAt(point) {
      for (const group of this.groups.slice().reverse()) {
        if (!group.surfaces) {
          const faces=group.marks.filter(mark=>mark.kind==="path" && mark.fill
            && !mark.snapOnly && !this.sheet.layers[mark.layer]?.locked);
          group.surfaces={tree:new G.RTree(faces),order:new Map(faces.map((mark,i)=>[mark,i]))};
        }
        const {tree,order}=group.surfaces;
        let best=null;
        for (const face of tree.near(point,0)) {
          if ((!best || order.get(face)>order.get(best)) && G.inPolygon(point,face.points)) best=face;
        }
        if (best) return best;
      }
      return null;
    }
    get zoom() { return this.fit*this.magnification; }
    get origin() {
      if (!this.sheet) return [0,0];
      return [(this.w-this.sheet.width*this.zoom)/2+this.pan[0],(this.h+this.sheet.height*this.zoom)/2+this.pan[1]];
    }
    paper(x,y) {
      const [a,b] = this.origin;
      return [(x-a)/this.zoom,(b-y)/this.zoom];
    }
    screen(p) {
      const [a,b]=this.origin;
      return [a+p[0]*this.zoom,b-p[1]*this.zoom];
    }
    home() {
      this.pan = [0,0];
      this.magnification = 1;
      this.recalculateFit();
      this.repaint();
    }
    translate(dx, dy) {
      this.pan[0]+=dx;
      this.pan[1]+=dy;
      this.repaint();
    }
    zoomAt(x,y,factor) {
      const point=this.paper(x,y);
      this.magnification=G.clamp(this.magnification*factor,.18,30);
      const next=this.screen(point);
      this.translate(x-next[0],y-next[1]);
    }
    repaint() {
      if (!this.frame) this.frame=requestAnimationFrame(()=>{
        this.frame=0;
        this.beforeRender?.();
        this.render();
      });
    }
    render() {
      const [x,y] = this.origin, zoom = this.zoom;
      const ids = [...this.selection, ...this.parts];
      const rulersVisible = !document.body.classList.contains("rulers-hidden");
      const state = JSON.stringify([x, y, zoom, this.grid, this.lwt, rulersVisible, document.documentElement.dataset.theme, ids, this.focusPart]);
      if (this.sceneState !== state) {
        this.drawSheet(x, y, zoom, ids);
        this.sceneState = state;
      }
      const grips=this.showGrips ? this.grips : [];
      const frames=this.focusFrames?.length ? this.focusFrames : (this.focusFrame ? [this.focusFrame] : []);
      const showInteraction = Boolean(this.sheet && (this.preview.length || this.snap?.point || this.window || frames.length || this.previewViewport || grips.length));
      if (!showInteraction && !this.hasDrawnInteraction) return;
      this.hasDrawnInteraction = showInteraction;
      const ctx = this.overlay;
      ctx.setTransform(this.ratio,0,0,this.ratio,0,0);
      ctx.clearRect(0,0,this.w,this.h);
      if (!showInteraction) return;
      if (this.preview.length || frames.length || this.previewViewport) {
        ctx.save();
        ctx.beginPath();
        const pad = rulersVisible ? 22 : 0;
        ctx.rect(pad, pad, this.w - pad, this.h - pad);
        ctx.clip();
        this.clipPaper(ctx,x,y,zoom);
        for (const frame of frames) drawMark(ctx,D.rectangle(padded(frame,4/zoom)),"#087cff",1.6/zoom);
        if (this.previewViewport) this.paintViewportPreview(ctx,zoom);
        for (const preview of this.preview) {
          drawMark(ctx,preview,"#087cff",1.6/zoom,preview.guide ? [4/zoom,3/zoom] : []);
        }
        ctx.restore();
      }
      if (this.window) {
        const {start,end,crossing}=this.window;
        ctx.save();
        ctx.beginPath();
        ctx.rect(22,22,this.w-22,this.h-22);
        ctx.clip();
        ctx.fillStyle=crossing?"rgba(28,161,102,.16)":"rgba(8,124,255,.16)";
        ctx.strokeStyle=crossing?"#168853":"#087cff";
        ctx.lineWidth=1;
        ctx.setLineDash(crossing?[4,3]:[]);
        ctx.fillRect(...start,end[0]-start[0],end[1]-start[1]);
        ctx.strokeRect(...start,end[0]-start[0],end[1]-start[1]);
        ctx.restore();
      }
      if (grips.length) {
        ctx.fillStyle="#f8fbfe";
        ctx.strokeStyle="#087cff";
        ctx.lineWidth=1.5;
        ctx.setLineDash([]);
        for (const {point} of grips) {
          const [a,b]=this.screen(point);
          if (a<26 || b<26 || a>this.w-4 || b>this.h-4) continue;
          ctx.fillRect(a-3.5,b-3.5,7,7);
          ctx.strokeRect(a-3.5,b-3.5,7,7);
        }
      }
      if (this.snap?.point) {
        const [a,b]=this.screen(this.snap.point);
        ctx.strokeStyle="#0674d8";
        ctx.lineWidth=1.3;
        ctx.setLineDash([]);
        ctx.strokeRect(a-4,b-4,8,8);
        ctx.font="11px Segoe UI, sans-serif";
        if (this.snap.mode) ctx.fillStyle="#0673ce",ctx.fillText(this.snap.mode,a+8,b-8);
      }
    }
    paintViewportPreview(ctx,zoom) {
      const viewport=this.previewViewport, source=viewport.view;
      let paths=this.previewPaths.get(source);
      if (!paths) {
        const marks=source.marks.filter(item=>D.layerVisible(this.doc,this.sheet,item)).map(item=>({...item,viewport:true}));
        paths=preparePaths(marks,this.doc,this.sheet);
        this.previewPaths.set(source,paths);
      }
      ctx.save();
      ctx.globalAlpha=.72;
      ctx.translate(...viewport.at);
      ctx.scale(viewport.scale,viewport.scale);
      drawPaths(ctx,paths,zoom*viewport.scale,false);
      ctx.restore();
      const frame=padded(D.viewportFrame(viewport),4/zoom), [left,bottom]=frame;
      drawMark(ctx,D.rectangle(frame),"#087cff",1.2/zoom,[4/zoom,3/zoom]);
      drawMark(ctx,G.text([left,bottom-13/zoom],source.title,11/zoom),"#087cff",1);
    }
    clipPaper(ctx, x, y, zoom) {
      ctx.translate(x,y);
      ctx.scale(zoom,-zoom);
      ctx.beginPath();
      ctx.rect(0,0,this.sheet.width,this.sheet.height);
      ctx.clip();
    }
    paintViewportRaster(ctx, view) {
      const raster = view?.view?.raster;
      if (!raster?.png_base64) return;
      if (!D.layerVisible(this.doc, this.sheet, { layer: "02_VISIBLE" })) return;
      const img = resolveRaster(raster.png_base64, () => { this.sceneState = null; this.repaint(); });
      if (!img) return;
      const [bx0, by0, bx1, by1] = raster.bounds;
      const crop = view.crop || [-1e10, -1e10, 1e10, 1e10];
      const partitions = view.break_mm ? (() => {
        const [l, r] = view.break_mm, shift = Math.max(0, r - l - 7 / view.scale);
        return [[[crop[0], crop[1], Math.min(crop[2], l), crop[3]], 0], [[Math.max(crop[0], r), crop[1], crop[2], crop[3]], shift]];
      })() : [[crop, 0]];
      for (const [region, shift] of partitions) {
        const [rx0, ry0, rx1, ry1] = region;
        if (rx1 < rx0 || ry1 < ry0) continue;
        const at = [view.at[0] - shift * view.scale, view.at[1]];
        ctx.save();
        if (view.crop || view.crop_circle || view.break_mm) {
          ctx.beginPath();
          if (view.crop_circle) {
            ctx.arc(at[0] + view.crop_circle[0] * view.scale, at[1] + view.crop_circle[1] * view.scale, view.crop_circle[2] * view.scale, 0, G.TAU);
          } else {
            const cx0 = at[0] + rx0 * view.scale, cy0 = at[1] + ry0 * view.scale;
            ctx.rect(cx0, cy0, (rx1 - rx0) * view.scale, (ry1 - ry0) * view.scale);
          }
          ctx.clip();
        }
        if (this.doc.options.profile === "gray") ctx.filter = "grayscale(1)";
        const px0 = at[0] + bx0 * view.scale;
        const py1 = at[1] + by1 * view.scale;
        ctx.translate(px0, py1);
        ctx.scale(1, -1);
        ctx.drawImage(img, 0, 0, (bx1 - bx0) * view.scale, (by1 - by0) * view.scale);
        ctx.restore();
      }
    }
    drawSheet(x, y, zoom, ids) {
      const ctx = this.ctx;
      ctx.setTransform(this.ratio,0,0,this.ratio,0,0);
      ctx.clearRect(0,0,this.w,this.h);
      if (!this.sheet) return;
      const sheet = this.sheet;
      ctx.save();
      ctx.shadowColor="rgba(8,24,47,.26)";
      ctx.shadowBlur=26;
      ctx.shadowOffsetY=9;
      ctx.fillStyle="#fcfdff";
      ctx.fillRect(x,y-sheet.height*zoom,sheet.width*zoom,sheet.height*zoom);
      ctx.restore();
      ctx.save();
      this.clipPaper(ctx,x,y,zoom);
      if (this.grid) this.drawGrid(ctx,sheet,zoom);
      for (const [i, group] of this.groups.entries()) {
        if (i >= 1 && i <= sheet.views.length) this.paintViewportRaster(ctx, sheet.views[i - 1]);
        drawPaths(ctx,group.paths,zoom,this.lwt);
      }
      if (ids.length || this.focusPart) {
        const items = this.groups.flatMap(group => ids.flatMap(id => group.selectable.get(id) || []));
        const focus=this.focusPart;
        const component=focus && this.modelGroups.get(focus.viewport)?.selectable.get(focus.part);
        if (component) for (const mark of component) items.push(mark);
        const style = { color:"#087cff", weight:2.2/zoom, dash:[] };
        drawPaths(ctx,groupPaths(items, () => style),zoom,true);
      }
      ctx.restore();
      if (!document.body.classList.contains("rulers-hidden")) this.rulers(ctx);
    }
    drawGrid(ctx,sheet,zoom) {
      const grid=zoom<.8?20:zoom<2?10:5;
      ctx.strokeStyle="#e4edf5";
      ctx.lineWidth=.65/zoom;
      ctx.setLineDash([]);
      ctx.beginPath();
      for (let x=0;x<sheet.width;x+=grid) {ctx.moveTo(x,0);ctx.lineTo(x,sheet.height);}
      for (let y=0;y<sheet.height;y+=grid) {ctx.moveTo(0,y);ctx.lineTo(sheet.width,y);}
      ctx.stroke();
    }
    rulers(ctx) {
      const theme=document.documentElement.dataset.theme;
      ctx.fillStyle=theme==="dark"?"#1b2b40":"#e0ebf7";
      ctx.fillRect(0,0,this.w,22);
      ctx.fillRect(0,0,22,this.h);
      ctx.fillStyle=theme==="dark"?"#adc1d9":"#49657f";
      ctx.strokeStyle=theme==="dark"?"#56708a":"#8ea7c0";
      ctx.font="10px Segoe UI, sans-serif";
      ctx.lineWidth=1;
      ctx.setLineDash([]);
      const steps=[1,2,5,10,20,50,100,200,500,1000];
      const step=steps.find(value=>value*this.zoom>=42) || 2000;
      for (let value=Math.floor(this.paper(22,22)[0]/step)*step, i=0;i<100;i++,value+=step) {
        const x=this.screen([value,0])[0];
        if (x>this.w) break;
        if (x<24) continue;
        ctx.beginPath();ctx.moveTo(x,16);ctx.lineTo(x,21);ctx.stroke();
        ctx.fillText(String(value),x+3,12);
      }
      for (let value=Math.floor(this.paper(22,this.h)[1]/step)*step,i=0;i<100;i++,value+=step) {
        const y=this.screen([0,value])[1];
        if (y<24) break;
        if (y>this.h) continue;
        ctx.beginPath();ctx.moveTo(16,y);ctx.lineTo(21,y);ctx.stroke();
        ctx.save();ctx.translate(5,y-2);ctx.rotate(-Math.PI/2);ctx.fillText(String(value),0,7);ctx.restore();
      }
      ctx.fillText("mm",3,13);
    }
  }
  window.EcoCanvas = { BoardCanvas, drawMark };
})();
