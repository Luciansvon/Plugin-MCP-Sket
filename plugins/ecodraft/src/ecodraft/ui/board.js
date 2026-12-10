
(() => {
  "use strict";
  const G = window.EcoGeometry, D = window.EcoDocument;
  const { COMMON, ALIASES, Commands } = window.EcoCommands;
  const $ = id => document.getElementById(id);
  const input = id => $(id).value;
  const setValue = (id, value) => { $(id).value = value; };
  const flags = { osnap:true, ortho:false, polar:false, grid:false, gridsnap:false, lwt:true };
  const modes = new Set(["end","mid","center","intersection","node","nearest"]);
  const board = new window.EcoCanvas.BoardCanvas($("canvas-root"),$("paper-canvas"),$("interaction-canvas"));
  board.beforeRender=()=>{
    try { updateCursor(); } catch (error) { note(error.message || String(error)); }
  };
  let draft = null, page = 0, viewIndex = 0, pending = null, hostReady = false, sourceRevision = null;
  let selected = new Set(), selectedViews = new Set(), selectedBom = false, clipboard = null, lastPart = [], past = [], future = [], drag = null, moveDrag = null, focusedViewport = null, lastPointer = null, guide = null, editBlock = null, activeLayer = "02_VISIBLE";
  let pointerEvent = null, shownParts = null, eraser = false, eraserDragging = false;
  const erasedDuringDrag = new Set();
  function stopEraser() {
    if (!eraser) return;
    eraser=false; eraserDragging=false; erasedDuringDrag.clear();
    const button=$("eraser-tool");
    button?.classList.remove("chosen");
    button?.setAttribute("aria-pressed","false");
    note("Eraser off");
    refreshPrompt();
  }
  let modelPart = null, selectionGesture = null, placement = null, reconnect = null, liveTitle = "", liveScenes = [];
  const sheet = () => draft?.sheets[page];
  const view = () => sheet()?.views[viewIndex];
  const moveViewport = () => {
    if (focusedViewport) return sheet()?.views.find(item=>item.id===focusedViewport) || null;
    if (selectedViews.size === 1) {
      const [id] = selectedViews;
      return sheet()?.views.find(item => item.id === id) || null;
    }
    return null;
  };
  const selectedViewList = () => sheet()?.views.filter(item => selectedViews.has(item.id) || item.id === focusedViewport) ?? [];
  const editable = mark => sheet() && D.layerVisible(draft,sheet(),mark) && !sheet().layers[mark.layer]?.locked;
  const choose = () => sheet()?.marks.filter(mark=>selected.has(mark.id) && editable(mark)) ?? [];
  const chooseDimensions = () => !editable({layer:"06_DIM"}) ? []
    : sheet()?.dimensions.filter(dim=>selected.has(dim.id)) ?? [];
  const state = message => { $("state").textContent = message; $("state").title = message; };
  const note = message => sheet() ? state(message) : title("empty-status", message);
  const title = (label, value) => { $(label).textContent = String(value); };
  const option = (label, value) => new Option(label,value);
  const params = () => ({ distance:Number(input("distance")), note:input("note"), symbol:input("symbol"), block:input("block") });

  function requireSheet() {
    if (!sheet()) throw Error("Gunakan Sync 3D atau buka proyek EcoDraft.");
    return sheet();
  }
  function bool(id, checked) { $(id).checked = Boolean(checked); }
  function on(id, event, action) {
    $(id).addEventListener(event, data => {
      try { action(data); } catch (error) { note(error.message || String(error)); }
    });
  }
  function render(reset = false) {
    const hasSheet = Boolean(sheet());
    if (reconnect && (reconnect.sheetId!==sheet()?.id || !sheet()?.dimensions.some(item=>item.id===reconnect.dimId))) {
      endReconnect();
    }
    if (placement && (placement.sheetId!==sheet()?.id || (placement.parentId && !sheet()?.views.some(item=>item.id===placement.parentId)))) {
      endPlacement();
    }
    const controls = $("sync-controls");
    const destination = hasSheet ? $("top-actions") : $("empty");
    if (controls.parentElement !== destination) {
      destination.insertBefore(controls, hasSheet ? $("export") : $("empty-status"));
    }
    $("app-shell")?.classList.toggle("is-empty", !hasSheet);
    $("workspace").classList.toggle("is-empty", !hasSheet);
    $("empty").hidden=hasSheet;
    if (hasSheet) title("empty-status", "");
    for (const id of ["save","export"]) $(id).hidden=!hasSheet;
    selected=new Set([...choose(),...chooseDimensions()].map(item=>item.id));
    const validViewIds = new Set((sheet()?.views || []).map(item => item.id));
    selectedViews = new Set([...selectedViews].filter(id => validViewIds.has(id)));
    if (focusedViewport && !validViewIds.has(focusedViewport)) focusedViewport = null;
    if (!sheet()?.bom || !D.bomBounds(draft, sheet())) selectedBom = false;
    board.grid=flags.grid;
    board.lwt=flags.lwt;
    board.data(draft,page,reset);
    renderSelection();
    title("project-name",draft?.project || "Papan gambar SketchUp");
    title("sheet-caption",sheet() ? (draft.options.paper || "A3") + " · " + sheet().width + " × " + sheet().height + " mm" : "A3 · mm");
    title("zoom-caption",Math.round(board.magnification*100) + "%");
    const refs = sheet()?.dimensions.flatMap(dim=>dim.refs) || [];
    const bound = refs.filter(ref=>ref.source && ref.status!=="Detached").length;
    const detached = refs.filter(ref=>ref.source && ref.status==="Detached").length;
    title("anchor-count",bound + " tautan" + (detached ? " · " + detached + " lepas" : ""));
    $("sheet-add").disabled=!hasSheet;
    $("sheet-delete").disabled=!hasSheet || (draft?.sheets.length || 0) <= 1;
    $("undo").disabled=!past.length;
    $("redo").disabled=!future.length;
    if ($("qat-undo")) $("qat-undo").disabled=!past.length;
    if ($("qat-redo")) $("qat-redo").disabled=!future.length;
    if ($("unsaved-dot")) $("unsaved-dot").hidden=!hasSheet || !past.length;
    renderTabs();
    renderViewport();
    renderInspector();
    refreshPrompt();
  }
  const TOOL_GROUPS = {
    line: [["L","╱","Garis"],["PL","∿","Poly"],["SPL","〰","Spline"],["XL","┼","Bantu"],["GUIDE","┆","Pgaris"]],
    shape: [["REC","□","Kotak"],["POL","⬡","Poligon"],["REVCLOUD","☁","Awan"]],
    curve: [["C","○","Lingkar"],["A","⌒","Busur"],["EL","⬭","Elips"]],
    transform: [["M","✥","Geser"],["CO","❐","Salin"],["RO","↻","Rotasi"],["SC","⤢","Skala"],["MI","⇆","Cermin"],["AR","⊞","Array"],["S","↔","Stretch"]],
    modify: [["TR","✂","Trim"],["EX","⇥","Extend"],["O","∥","Offset"],["F","╭","Fillet"],["CHA","⌐","Chamfer"],["J","⋈","Join"],["X","✳","Pecah"]],
    dim: [["DLI","↔","Dimensi"],["DAL","⤢","Sejajar"],["DCO","⇥","Rantai"],["DBA","⊥","Patokan"],["DOR","⊕","Koord"],["DAN","∠","Sudut"],["DRA","⌖","Radius"],["DDI","⌀","Diamtr"],["DAR","⌒","Busur"],["AUTO","▤","Otomatis"]],
    measure: [["DI","⌖","Ukur"],["AA","▣","Luas"]],
    text: [["T","T","Teks"],["MT","¶","Paragraf"],["ML","↱","Leader"],["TABLE","▦","Tabel"],["REV","✎","Revisi"]],
    view: [["DETAIL","⊞","Detail"],["BREAK","⚡","Potong"],["PAN","✋","Pindah"],["COPYEDGE","⤵","Ambil"]],
    annot: [["SYMBOL","◇","Simbol"],["BALLOON","◉","Balon"],["H","▤","Arsir"],["BLOCK","▣","Blok"],["INSERT","◈","Pasang"]]
  };
  function syncGroupButton(button, cmdId) {
    const items = TOOL_GROUPS[button.dataset.group];
    const match = items?.find(([id]) => id === cmdId);
    if (!match) return false;
    button.dataset.cmd = match[0];
    button.querySelector("span").textContent = match[1];
    button.querySelector("small").textContent = match[2];
    button.title = COMMON[match[0]][0] + " (" + match[0] + ") · Klik kanan untuk alat sejenis";
    return true;
  }
  function refreshPrompt() {
    const entry=$("command-input"), textEntry=commands.waitsForText();
    const focusText=textEntry && entry.dataset.literal!=="true";
    entry.dataset.literal=String(textEntry);
    entry.placeholder=reconnect ? "Klik titik snap untuk sambung ulang · Esc batal"
      : placement ? "Letakkan tampak di lembar · Esc selesai" : commands.prompt();
    $("command-continue").hidden=!commands.active?.selecting;
    if (commands.active?.id!=="DI" || commands.active.items.length) $("measurement-readout").hidden=true;
    if (focusText) {
      entry.value="";
      suggestions.hide();
      entry.focus({preventScroll:true});
    }
    $("canvas-root").dataset.tool=!placement && !reconnect && (!commands.active || commands.active.selecting) ? "select" : "draw";
    board.showGrips=!placement && !reconnect && !commands.active;
    const tools = [$("select-tool"), ...document.querySelectorAll("button[data-cmd]")];
    const activeId = commands.active?.id;
    const activeName = eraser ? "Eraser" : !commands.active ? "Select" : (COMMON[activeId]?.[0] || activeId);
    const badge=$("active-tool");
    if (badge) badge.textContent=activeName;
    for (const tool of tools) {
      const inGroup = Boolean(activeId && tool.dataset.group && TOOL_GROUPS[tool.dataset.group]?.some(([id]) => id === activeId));
      const active = tool.id==="select-tool" ? !placement && !commands.active : (tool.dataset.cmd===activeId || inGroup);
      tool.classList.toggle("chosen",active);
      tool.setAttribute("aria-pressed",String(active));
    }
    if (!commands.active?.items.length) board.preview=[];
    board.repaint();
  }
  const selectionSnapshot = () => ({ ids:[...selected], views:[...selectedViews], bom:selectedBom, focus:focusedViewport });
  function applySelectionSnapshot(saved) {
    clearPicked();
    if (!saved) return;
    for (const id of saved.ids || []) if (sheet()?.marks.some(mark=>mark.id===id)) selected.add(id);
    for (const id of saved.views || []) if (sheet()?.views.some(item=>item.id===id)) selectedViews.add(id);
    selectedBom = Boolean(saved.bom);
    focusedViewport = saved.focus || null;
  }
  function commit(label, action, reset = false) {
    const current={ doc:D.historyCopy(draft), page, viewIndex, selection:selectionSnapshot() };
    try { action(); } catch (error) { draft=current.doc; page=current.page; viewIndex=current.viewIndex; applySelectionSnapshot(current.selection); render(); throw error; }
    past.push(current);
    if (past.length>42) past.shift();
    future=[];
    note(label);
    render(reset);
  }
  function restore(from,to,label) {
    if (!from.length) return;
    const previous=from.pop();
    to.push({doc:D.historyCopy(draft),page,viewIndex,selection:selectionSnapshot()});
    draft=previous.doc;
    page=G.clamp(previous.page,0,(draft?.sheets.length || 1)-1);
    viewIndex=previous.viewIndex;
    applySelectionSnapshot(previous.selection);
    commands.resetPoints();
    note(label);
    render();
  }
  function deleteSheet(targetIndex = page) {
    requireSheet();
    if (draft.sheets.length <= 1) throw Error("Minimal harus tersisa satu lembar.");
    const removedTitle = draft.sheets[targetIndex]?.title || "Lembar";
    commit("Hapus lembar " + removedTitle, () => {
      draft.sheets.splice(targetIndex, 1);
      if (page >= draft.sheets.length) page = draft.sheets.length - 1;
      else if (targetIndex < page) page = Math.max(0, page - 1);
      viewIndex = 0;
      clearPicked();
      commands.resetPoints();
    }, true);
  }
  function renderTabs() {
    $("sheet-tabs").replaceChildren();
    const canDelete = (draft?.sheets.length || 0) > 1;
    for (const [i,s] of (draft?.sheets||[]).entries()) {
      const wrap=document.createElement("div");
      wrap.className="sheet-tab-wrap";
      const tab=document.createElement("button");
      tab.className="sheet-tab";
      tab.type="button";
      tab.role="tab";
      tab.setAttribute("aria-selected",String(i===page));
      tab.textContent=String(i+1).padStart(2,"0")+"  "+s.title;
      tab.addEventListener("click",()=>{
        page=i;viewIndex=0;clearPicked();commands.cancel();render(true);
      });
      tab.addEventListener("contextmenu",event=>{
        event.preventDefault();
        page=i;viewIndex=0;clearPicked();commands.cancel();render(true);
        const items=[[
          {label:"Ganti nama",run:()=>{$("sheet-title").focus();$("sheet-title").select();}},
          {label:"Duplikat lembar",run:()=>$("sheet-copy").click()},
          ...(i>0?[{label:"Geser kiri",run:()=>$("sheet-prev").click()}]:[]),
          ...(i<draft.sheets.length-1?[{label:"Geser kanan",run:()=>$("sheet-next").click()}]:[]),
          ...(canDelete?[{label:"Hapus lembar",run:()=>deleteSheet(i),shortcut:"Del"}]:[])
        ]];
        drawingMenu.open(items,event.clientX,event.clientY);
      });
      wrap.append(tab);
      if (canDelete && i===page) {
        const close=document.createElement("button");
        close.className="tab-close";
        close.type="button";
        close.title="Hapus lembar ini";
        close.setAttribute("aria-label","Hapus lembar "+s.title);
        close.textContent="×";
        close.addEventListener("click",event=>{
          event.stopPropagation();
          try { deleteSheet(i); } catch (error) { note(error.message); }
        });
        wrap.append(close);
      }
      $("sheet-tabs").append(wrap);
    }
  }
  const availableScenes = () => (draft?.scenes?.length ? draft.scenes : liveScenes) || [];
  function renderSceneOptions(active) {
    const scenes = availableScenes();
    $("new-view-scene").replaceChildren(...(scenes.length
      ? scenes.map(item => option(item.name, item.id))
      : [option("Belum ada Scene", "")]));
    $("new-view-scene").disabled = !scenes.length;
    if (!active) return;
    const hasSceneRow = Boolean(scenes.length || active.source_scene);
    $("view-scene-row").hidden = !hasSceneRow;
    if (!hasSceneRow) return;
    const choices = [option("Pilih Scene…", ""), ...scenes.map(item => option(item.name, item.id))];
    if (active.source_scene && !scenes.some(item => item.id === active.source_scene)) {
      choices.push(option(active.view.spec?.scene_name || active.source_scene, active.source_scene));
    }
    $("view-scene").replaceChildren(...choices);
    setValue("view-scene", active.source_scene || "");
    $("view-scene-override").hidden = !(active.source_scene && active.camera_override);
  }
  function renderViewport() {
    $("viewport").replaceChildren();
    const current=sheet();
    const views=current?.views || [];
    viewIndex=G.clamp(viewIndex,0,Math.max(0,views.length-1));
    const active=views[viewIndex];
    $("active-view-settings").hidden=!active;
    $("view-update").hidden=!active;
    $("viewport-render").disabled=!active;
    renderSceneOptions(active);
    if (!active) return;
    $("view-project").disabled=!D.PROJECTIONS[active.view.kind] || D.isDetailViewport(active) || Boolean(active.break_mm);
    $("view-frame-reset").hidden=!active.crop || D.isDetailViewport(active);
    const parent=D.projectionParent(current,active);
    $("view-link").hidden=!parent;
    if (parent) title("view-link-label","Skala dari "+parent.view.title);
    for (const id of ["scale","scale-preset","view-lock","view-fit"]) $(id).disabled=Boolean(parent);
    views.forEach((item,index)=>$("viewport").append(option(item.view.title,index)));
    setValue("viewport",viewIndex);
    const scaleLabel=D.scaleText(active.scale);
    setValue("scale",scaleLabel);
    setValue("scale-preset",D.DRAFT_SCALES.some(s=>D.scaleText(s)===scaleLabel)?scaleLabel:"custom");
    bool("view-lock",active.locked);
    setValue("viewport-render",active.view.spec?.render || "vector");
  }
  function renderInspector() {
    if (!sheet()) return;
    const options=draft.options, s=sheet(), u=draft.units;
    setValue("sheet-title",s.title);
    setValue("sheet-template",s.template || options.template || "compact");
    bool("master",s.master);
    bool("bom-visible",s.bom);
    const bomCfg=D.defaultBomLayout(draft,s);
    setValue("bom-width",Math.round(bomCfg.width));
    setValue("bom-rows",bomCfg.max_rows ?? 0);
    $("bom-reset").disabled=!s.bom;
    setValue("paper",s.paper || options.paper || "A3");
    setValue("orientation",s.width>=s.height?"landscape":"portrait");
    setValue("projection",options.projection || "third");
    setValue("doc-project",draft.project);
    for (const [id,key] of [["doc-client","client"],["doc-drawn","drawn_by"],["doc-checked","checked_by"],["doc-rev","revision"],["doc-date","date"]]) {
      setValue(id,options[key] ?? (key==="revision"?"A":""));
    }
    setValue("doc-margin",options.margin_mm || 10);
    bool("doc-zones",options.zones!==false);
    setValue("unit",u.unit);
    setValue("decimal",u.decimals);
    setValue("arrow",u.arrow);
    setValue("dim-height",u.height);
    setValue("tolerance",u.tolerance);
    setValue("dim-prefix",u.prefix);
    setValue("dim-suffix",u.suffix);
    bool("commas",u.comma);
    bool("dual",u.dual);
    bool("trim-zero",u.trim);
    $("custom-paper").hidden=input("paper")!=="custom";
    $("blocks-list").replaceChildren(...Object.keys(draft.library).map(name=>option(name,name)));
    renderLayers();
    renderParts();
  }
  function renderLayers() {
    const current=sheet();
    $("layers").replaceChildren();
    for (const [id,color,weight] of D.LAYERS) {
      const values=current.layers[id] || {};
      const row=document.createElement("div");
      row.className="layer-row";
      const shown=document.createElement("input");
      shown.type="checkbox";
      shown.checked=values.visible ?? (id!=="03_HIDDEN" || draft.options.hidden);
      shown.setAttribute("aria-label","Tampilkan "+id);
      const label=document.createElement("span");
      label.className="layer-name";label.textContent=id;label.title=id;
      const width=document.createElement("input");
      width.type="number";width.step=".01";width.min=".01";width.max="4";width.value=values.weight||weight;
      width.setAttribute("aria-label","Tebal "+id);
      const tone=document.createElement("input");
      tone.type="color";tone.value=values.color || color;
      tone.setAttribute("aria-label","Warna "+id);
      const lock=document.createElement("button");
      lock.type="button";lock.textContent=values.locked?"Buka":"Kunci";lock.setAttribute("aria-label",lock.textContent+" "+id);
      const update=(key,value)=>commit("Layer "+id,()=>{ current.layers[id]={...values,[key]:value}; });
      shown.addEventListener("change",()=>update("visible",shown.checked));
      width.addEventListener("change",()=>update("weight",G.clamp(Number(width.value)||weight,.01,4)));
      tone.addEventListener("change",()=>update("color",tone.value));
      lock.addEventListener("click",()=>update("locked",!values.locked));
      const pattern=document.createElement("select");
      pattern.setAttribute("aria-label","Pola garis "+id);
      pattern.append(option("Asli","original"),option("Utuh","solid"),option("Putus","dash"),option("Sumbu","axis"));
      const presets={original:null,solid:[],dash:[3,1.5],axis:[6,1,1,1]};
      pattern.value=Object.keys(presets).find(key=>JSON.stringify(presets[key])===JSON.stringify(values.dash ?? null))||"original";
      pattern.addEventListener("change",()=>update("dash",presets[pattern.value]));
      row.append(shown,label,width,tone,lock,pattern);
      $("layers").append(row);
    }
  }
  function renderParts() {
    if (shownParts === draft.parts) return;
    shownParts = draft.parts;
    $("parts").replaceChildren();
    for (const [index,part] of draft.parts.slice(0,350).entries()) {
      const row=document.createElement("div");
      row.className="part-row";
      const button=document.createElement("button");
      button.type="button";button.textContent=String(index+1)+" "+part.label;
      const number=document.createElement("input");
      number.type="text";number.className="part-number";
      number.value=sheet()?.balloon_numbers?.[part.id] ?? String(index+1);
      number.setAttribute("aria-label","Balloon number "+part.label);
      number.addEventListener("change",()=>commit("Balloon number",()=>{
        const current=sheet();
        current.balloon_numbers={...(current.balloon_numbers||{}),[part.id]:number.value.trim()||String(index+1)};
      }));
      row.append(number);
      const quantity=document.createElement("span");
      quantity.textContent="×"+(part.count || 1);
      button.append(quantity);
      const spec=document.createElement("small");
      spec.textContent=(part.dimensions||[0,0,0]).map(n=>D.dimValue(n,{unit:"mm",decimals:1,comma:true})).join(" × ")+" mm · "+(part.material || "Material belum ditentukan");
      const meta=document.createElement("small");
      meta.textContent=[part.grain && ("Serat "+part.grain),part.edging?.join(", "),part.joints?.length && (part.joints.length+" sambungan")].filter(Boolean).join(" · ");
      row.append(button,spec);
      if (meta.textContent) row.append(meta);
      button.addEventListener("click",()=>{
        clearPicked();lastPart=[part.id];renderSelection();
        if (hostReady && liveModel===draft.model_key) request("select",{source:part.id});
      });
      $("parts").append(row);
    }
  }

  const commands=new Commands({
    doc:()=>draft,sheet,viewport:view,layer:()=>activeLayer,selection:choose,dimensions:chooseDimensions,params,
    commit,refresh:refreshPrompt,note,pick:(point,allowed)=>board.index.pick(point,8/board.zoom,allowed),
    drawingIndex:()=>board.index,
    reportDistance:message=>{title("measurement-readout",message);$("measurement-readout").hidden=false;},
    selectMarkup:marks=>{ clearPicked();selected=new Set(marks.map(mark=>mark.id)); },
    moveViewport, pointerHeading:origin=>origin && lastPointer && G.dist(origin,lastPointer.point)>G.EPS
      ? G.angle(origin,lastPointer.point) : undefined
  });
  const suggestions=new window.EcoCommandSuggestions(
    $("command-input"),$("command-suggestions"),COMMON,ALIASES
  );
  function request(action, payload = {}) {
    if (!window.sketchup?.ecodraft_request) throw Error("Jalankan panel dari SketchUp Desktop.");
    window.sketchup.ecodraft_request(JSON.stringify({ action, ...payload }));
  }
  function collectScale(value) {
    const parts=value.trim().split(":");
    if (parts.length>2) throw Error("Pakai rasio seperti 1:20 atau 2:1.");
    const scale=parts.length===2?G.calculate(parts[0])/G.calculate(parts[1]):G.calculate(parts[0]);
    if (!Number.isFinite(scale) || scale<1e-5 || scale>100) throw Error("Skala di luar batas.");
    return scale;
  }
  function options() {
    const data = {
      paper:input("paper"),landscape:input("orientation")==="landscape",
      custom_mm:[Number(input("paper-w")),Number(input("paper-h"))],
      preset:input("preset"),projection:input("projection"),template:input("sheet-template")||draft?.options.template||"compact",profile:draft?.options.profile||"mono",
      project:draft?.project||"",hidden:draft?.options.hidden||false,client:input("doc-client"),
      drawn_by:input("doc-drawn"),checked_by:input("doc-checked"),revision:input("doc-rev")||"A",
      zones:$("doc-zones").checked,margin_mm:Number(input("doc-margin"))||10
    };
    if (input("doc-date")) data.date=input("doc-date");
    return data;
  }
  function viewSpec() {
    const kind=input("view-kind");
    const data={ kind, render:input("render-mode") };
    if (kind==="aux") {
      data.direction=input("aux-direction").split(",").map(G.calculate);
      if (data.direction.length!==3) throw Error("Arah pembantu memakai X,Y,Z.");
    }
    if (kind==="section") {
      data.cut=input("cut-kind");
      data.hardware=$("cut-hardware").checked;
      data.offset=argumentNumber("cut-offset",0);
      data.depth=input("cut-depth") === "" ? null : argumentNumber("cut-depth",0);
      if (input("cut-region").trim()) {
        data.region=input("cut-region").split(",").map(G.calculate);
        if (data.region.length!==4) throw Error("Wilayah potongan diisi X0,Y0,X1,Y1.");
      }
    }
    if (kind==="exploded") data.separation=argumentNumber("explode-distance",80);
    if (kind==="scene") {
      const sceneId=input("new-view-scene");
      const matched=availableScenes().find(item=>item.id===sceneId);
      if (!matched?.camera) throw Error("Pilih Scene SketchUp yang memiliki kamera.");
      data.scene_id=matched.id;
      data.scene_name=matched.name;
      data.direction=matched.camera.direction;
      data.camera_up=matched.camera.up;
      data.perspective=Boolean(matched.camera.perspective);
    }
    return data;
  }
  function argumentNumber(id,fallback) { return input(id).trim() ? G.calculate(input(id)) : fallback; }
  function start(kind, payload) {
    if (pending) throw Error("Tunggu sinkronisasi selesai atau batalkan.");
    pending = kind;
    $("cancel").hidden=false;
    $("sync").disabled=true;
    $("scope").disabled=true;
    $("open").disabled=true;
    try { request("sync",payload); note("Menyinkronkan model…"); }
    catch(error) { finishJob(); throw error; }
  }
  function finishJob() {
    const result=pending;
    pending=null;
    $("cancel").hidden=true;
    $("sync").disabled=false;
    $("scope").disabled=false;
    $("open").disabled=false;
    return result;
  }
  const syncTargets = () => draft.sheets.map(({id,views})=>({id,views:views.map(item=>item.id)}));
  function sync() {
    endPlacement();
    const current=sheet();
    const settings=options();
    if (current?.views.length && draft.model_key===liveModel && settings.projection===draft.options.projection && settings.preset===draft.options.preset) {
      settings.sheet_views=draft.sheets.map(sheet=>sheet.views.map(view=>view.view.spec));
      settings.sheet_scales=draft.sheets.map(sheet=>sheet.views.map(view=>view.scale));
      settings.sheets=draft.sheets.length;
    } else if (current && draft.model_key===liveModel) {
      settings.sheets=draft.sheets.length;
      return start({ type:"reset-views", targets:syncTargets() }, { options:settings, scope:input("scope") });
    } else {
      settings.sheets=1;
    }
    const targets = settings.sheet_views ? syncTargets() : undefined;
    start({ type:"sync", targets }, { options:settings, scope:input("scope") });
  }
  function jobView(replace) {
    requireSheet();
    endPlacement();
    if (liveModel && draft.model_key !== liveModel) throw Error("Sync 3D diperlukan untuk mengambil pandang model aktif.");
    if (replace && !view()) throw Error("Pilih viewport yang akan diganti.");
    const settings=options();
    settings.views=[viewSpec()];
    settings.sheets=1;
    settings.scale=null;
    start({type:replace?"replace-view":"append-view",sheetId:sheet().id,viewId:view()?.id},{options:settings,scope:input("scope")});
  }

  function changeRender(mode, all = false) {
    const targets = all ? (sheet()?.views || []) : (view() ? [view()] : []);
    if (!targets.length) return;
    const pendingViews = targets.filter(item => (item.view.spec?.render || "vector") !== mode);
    if (!pendingViews.length) return;
    if (liveModel && draft.model_key !== liveModel) {
      renderViewport();
      throw Error("Sync 3D diperlukan untuk merender model aktif.");
    }
    const settings = { ...options(), views: pendingViews.map(item => ({ ...item.view.spec, kind:item.view.kind, render:mode })), sheets: 1, scale: view()?.scale || 1 };
    endPlacement();
    start({ type:"replace-render", sheetId:sheet().id, viewId: all ? null : pendingViews[0].id }, { scope:input("scope"), options:settings });
  }
  function applySceneToViewport(sceneId, isReset = false) {
    const current = view();
    if (!current || !sceneId) return;
    const matched = availableScenes().find(item => item.id === sceneId);
    if (!matched?.camera) {
      renderViewport();
      throw Error("Scene tidak ditemukan atau tidak mempunyai kamera.");
    }
    if (liveModel && draft.model_key !== liveModel) {
      renderViewport();
      throw Error("Sync 3D diperlukan untuk mengambil Scene model aktif.");
    }
    const spec = {
      kind: "scene",
      scene_id: matched.id,
      scene_name: matched.name,
      direction: matched.camera.direction,
      camera_up: matched.camera.up,
      perspective: Boolean(matched.camera.perspective),
      camera_override: false,
      render: current.view.spec?.render || "vector"
    };
    const settings = { ...options(), views: [spec], sheets: 1, scale: current.scale };
    endPlacement();
    start({ type: isReset ? "reset-scene" : "replace-scene", sheetId: sheet().id, viewId: current.id }, { scope: input("scope"), options: settings });
  }

  function emptySheet(title,width,height) {
    return {id:D.uid(),title,width,height,views:[],marks:[],annotations:[],dimensions:[],revisions:[],layers:{},master:true,bom:false};
  }
  function startManual() {
    if (!hostReady || !liveModel) throw Error("Hubungkan EcoDraft ke model SketchUp untuk menaruh tampak.");
    const opts=options(), size=D.SIZES[opts.paper] || D.SIZES.A3;
    const [w,h]=opts.landscape ? size : [size[1],size[0]];
    draft=D.normalize({schema_version:1,model_key:liveModel,project:liveTitle || "Model tanpa nama",options:opts,
      sheets:[emptySheet("Tampak furnitur",w,h)]});
    page=0;viewIndex=0;clearPicked();render(true);
    beginPlacement(false,{kind:"front",render:input("render-mode")});
  }
  function placementHint(message) {
    const hint=$("placement-hint");
    hint.hidden=!message;
    hint.textContent=message;
  }
  function endReconnect() {
    if (!reconnect) return;
    reconnect=null;
    board.snap=null;
    placementHint("");
    refreshPrompt();
  }
  function beginReconnect(dim) {
    requireSheet();
    const pendingIndices=dim.refs.slice(0,-1).map((ref,i)=>ref.status==="Detached" && !ref.manual ? i : -1).filter(i=>i>=0);
    if (!pendingIndices.length) throw Error("Dimensi ini sudah tersambung.");
    endPlacement(true);
    commands.cancel();
    reconnect={sheetId:sheet().id,dimId:dim.id,pendingIndices,cursor:0,updates:[]};
    placementHint("Klik titik snap baru untuk menyambungkan dimensi (1/"+pendingIndices.length+") · Esc batal");
    refreshPrompt();
    $("canvas-root").focus({preventScroll:true});
  }
  function endPlacement(cancelPending = false) {
    if (!placement) return;
    const previous=placement;
    placement=null;
    board.previewViewport=null;
    placementHint("");
    refreshPrompt();
    if (cancelPending && pending?.placement===previous && hostReady) request("cancel");
  }
  function beginPlacement(projected, baseSpec) {
    requireSheet();
    if (pending) throw Error("Tunggu sinkronisasi selesai atau batalkan.");
    if (liveModel && draft.model_key!==liveModel) throw Error("Sync 3D diperlukan untuk mengambil tampak model aktif.");
    const parent=projected ? view() : null;
    const directions=parent && D.PROJECTIONS[parent.view.kind];
    if (projected && (!directions || D.isDetailViewport(parent) || parent.break_mm)) throw Error("Pilih tampak ortografis utuh sebagai sumber proyeksi.");
    endPlacement();
    commands.cancel();
    clearPicked();
    if (parent) activateViewport(parent,true);
    renderSelection();
    const settings=options();
    settings.views=parent
      ? directions.map(kind=>({kind,render:parent.view.spec?.render || "vector"}))
      : [baseSpec || viewSpec()];
    settings.sheets=1;
    settings.scale=parent?.scale || null;
    placement={sheetId:sheet().id,parentId:parent?.id,baseKind:settings.views[0].kind,firstAngle:settings.projection==="first"};
    placementHint("Menyiapkan tampak dari SketchUp…");
    refreshPrompt();
    $("canvas-root").focus({preventScroll:true});
    try {
      start({type:"prepare-placement",placement},{options:settings,scope:input("scope"),preview:true});
    } catch (error) { endPlacement();throw error; }
  }
  function previewPlacement(point) {
    if (!placement) return null;
    placement.pointer=point;
    const {candidates,parentId,baseKind,firstAngle}=placement;
    if (!candidates) return null;
    const parent=sheet().views.find(item=>item.id===parentId);
    const target=parent ? D.projectionTarget(parent,point,firstAngle) : {kind:baseKind,center:point};
    const candidate=candidates.get(target.kind);
    const [a,b,c,d]=parent ? D.viewportFrame(parent) : [0,0,0,0];
    const overParent=Boolean(parent && point[0]>=a && point[0]<=c && point[1]>=b && point[1]<=d);
    board.previewViewport=candidate && !overParent ? D.viewportAtCenter(candidate,target.center,parent?.scale) : null;
    if (board.previewViewport && parent) board.previewViewport.link=D.projectionLink(parent,board.previewViewport,target.axis);
    placementHint(board.previewViewport
      ? board.previewViewport.view.title+" · "+D.scaleText(board.previewViewport.scale)+" · klik untuk menaruh"
      : parent ? "Arahkan kursor keluar dari tampak sumber" : "Arahkan kursor pada lembar");
    return board.previewViewport;
  }
  function placeViewport(point) {
    if (!placement?.candidates) { note("Tunggu pratinjau tampak siap.");return; }
    if (point[0]<0 || point[1]<0 || point[0]>sheet().width || point[1]>sheet().height) {
      note("Klik posisi tampak di dalam lembar.");return;
    }
    const viewport=previewPlacement(point);
    if (!viewport) return;
    const {parentId,parts,firstAngle}=placement;
    commit("Letakkan tampak "+viewport.view.title,()=>{
      const added={...viewport,id:D.uid()};
      added.link=viewport.link || null;
      const parent=sheet().views.find(item=>item.id===parentId);
      sheet().views.push(added);
      draft.options.projection=firstAngle ? "first" : "third";
      if (parts?.length) draft.parts=parts;
      activateViewport(parent || added,true);
      if (!parent) endPlacement();
    });
    if (parentId) {
      board.previewViewport=null;
      placementHint("Arahkan kursor untuk tampak berikutnya · Esc selesai");
      board.repaint();
    }
  }

  let liveModel=null;
  function receive(event) {
    try {
      if (event.type==="ready") {
        hostReady=true;liveModel=event.model_key;liveTitle=event.model_title || "";
        if (Array.isArray(event.scenes)) liveScenes=event.scenes;
        $("connection-dot").classList.toggle("ready",Boolean(event.backend?.available));
        state("SketchUp terhubung");
        if (!event.backend?.available) note("Mesin gambar belum siap. Buka Status EcoDraft dari menu.");
        return;
      }
      if (event.type==="context") {
        if (liveModel && liveModel!==event.model_key) endPlacement();
        liveModel=event.model_key;lastPart=event.parts || [];
        if (Array.isArray(event.scenes)) { liveScenes=event.scenes; if (sheet()) renderViewport(); }
        renderSelection();
        if (sourceRevision!==null && event.revision!==sourceRevision && draft) note("Model berubah · jalankan Sync 3D");
        sourceRevision=event.revision;
        return;
      }
      if (event.type==="job") { note(event.state==="cancelling"?"Membatalkan…":pending?"Menyinkronkan model…":"Menyiapkan ekspor…");return; }
      if (event.type==="error") {
        if (!event.request || ["sync","cancel"].includes(event.request)) {
          const failed=finishJob();
          if (failed?.placement===placement) endPlacement();
          renderViewport();
        }
        note(event.message || "Proses gagal. Coba lagi.");return;
      }
      if (event.type==="saved" || event.type==="exported") {
        note((event.type==="saved"?"Tersimpan · ":"Ekspor siap · ")+(event.path || ""));return;
      }
      if (event.type!=="document") return;
      const result=D.normalize(event.document);
      if (result.scenes?.length) liveScenes=result.scenes;
      const action=finishJob();
      if (action?.type==="prepare-placement") {
        if (placement!==action.placement || placement.sheetId!==sheet()?.id) return;
        if (result.model_key!==draft.model_key) { endPlacement();note("Model berubah saat menyiapkan tampak.");return; }
        placement.parts=result.parts;
        placement.candidates=new Map(result.sheets[0].views.map(item=>[item.view.kind,item]));
        if (!placement.candidates.size) { endPlacement();note("Tampak belum tersedia dari model.");return; }
        placementHint(placement.parentId ? "Gerakkan kursor dari tampak sumber · Esc selesai" : "Klik lokasi tampak di lembar · Esc selesai");
        if (placement.pointer) previewPlacement(placement.pointer);
        note("Pratinjau tampak siap");
        board.repaint();
        return;
      }
      if (!action) for (const page of result.sheets) if (page.dimensions.length) D.rebuildDimensions(result,page);
      if (action?.sheetId) {
        const target=draft?.sheets.find(item=>item.id===action.sheetId);
        const index=target?.views.findIndex(item=>item.id===action.viewId) ?? -1;
        const append=action.type==="append-view";
        if (!target || (!append && index===-1) || draft.model_key!==result.model_key) {
          renderViewport();note("Sumber atau viewport berubah selama Sync 3D. Hasil dibuang.");return;
        }
        const next=result.sheets[0].views[0];
        if (!next) throw Error("Worker belum mengirim pandang baru.");
        commit("Sync 3D",()=>{
          if (append) {
            target.views.push({...next,id:D.uid()});
            if (target===sheet()) viewIndex=target.views.length-1;
          } else {
            const old=target.views[index];
            if (old.view.kind!==next.view.kind) D.releaseProjectionLinks(target,old.id);
            if (action.type==="replace-render") {
              target.views[index]={...old,view:{...next.view,title:old.view.title}};
            } else if (action.type==="replace-scene" || action.type==="reset-scene") {
              target.views[index]={
                ...old,view:next.view,
                source_scene:next.source_scene ?? next.view.spec?.scene_id ?? null,
                camera_override:false,
                crop:null,crop_circle:null,break_mm:null
              };
            } else {
              const nextScene=next.source_scene ?? next.view.spec?.scene_id ?? null;
              const overridden=Boolean(old.source_scene && nextScene!==old.source_scene);
              target.views[index]={
                ...old,view:next.view,
                source_scene:overridden ? old.source_scene : nextScene,
                camera_override:overridden,
                crop:null,crop_circle:null,break_mm:null
              };
            }
          }
          D.reflowProjections(target);
          D.rebuildDimensions(draft,target);
        });
      } else if (!action || !draft || draft.model_key!==result.model_key) {
        if (draft) {
          past.push({ doc:D.historyCopy(draft),page,viewIndex });
          if (draft.model_key!==result.model_key) lastPart=[];
        }
        clearPicked();
        draft=result;page=0;viewIndex=0;future=[];commands.resetPoints();render(true);
      } else {
        commit("Sync 3D",()=>{
          if (action.type==="reset-views") {
            for (const [target,source] of D.matchSyncSheets(draft,result,action.targets)) {
              target.views=source.views;D.rebuildDimensions(draft,target);
            }
            draft.options.projection=result.options.projection;
            draft.options.preset=result.options.preset;
            draft.parts=result.parts;draft.warnings=result.warnings;
          } else {
            draft=D.mergeSync(draft,result,page,action.targets);
          }
        });
      }
      if (event.path) note("Dibuka · "+event.path);
      else if (draft.warnings?.length) note(draft.warnings[0]);
      else note("Gambar siap · "+draft.sheets.length+" lembar");
    } catch (error) { finishJob();note(error.message || String(error)); }
  }
  window.EcoDraft = { receive, repaint:()=>{ board.sceneState = null; board.repaint(); }, setRenderAll:mode=>changeRender(mode,true), stats:()=>({marks:sheet()?.marks.length||0, selection:selected.size, views:sheet()?.views.length||0}), selectSymbol:()=>{ const mark=sheet()?.marks.find(item=>item.symbol_name); if(mark){selected=new Set([mark.id]);renderSelection();return mark.id;} return null;}, texts:()=>sheet()?.marks.filter(item=>item.kind==="text").map(item=>item.text)||[], styles:()=>sheet()?.marks.map(item=>({kind:item.kind,weight:item.weight,dash:item.dash}))||[], selectDimension:()=>{ const dim=sheet()?.dimensions[0]; if(dim){selected=new Set([dim.id]);renderSelection();return dim.id;} return null;} };
  function eventPoint(event) {
    const rect=$("canvas-root").getBoundingClientRect();
    return board.paper(event.clientX-rect.left,event.clientY-rect.top);
  }
  function pickPoint(p, hitFallback = true, ignoreEditId = null) {
    const a=commands.active?.items.at(-1)?.point;
    const movedView=commands.active?.id==="M" && a && !selected.size ? moveViewport()?.id : null;
    if (commands.isDimensionPlacement() || (commands.active?.id==="TR" && !selected.size)) return {point:p,mode:""};
    const allowed=item=>!item.dimensionId && (!ignoreEditId || item.editId!==ignoreEditId) && (commands.active?.id!=="M" || !a
      || !(selected.has(item.editId) || (movedView && item.viewport===movedView)));
    const detected=flags.osnap
      ? G.snap(board.index,p,10/board.zoom,modes,a,allowed) : undefined;
    if (detected) return detected;
    let q=p;
    if (flags.gridsnap) q=q.map(value=>Math.round(value/5)*5);
    if (a && flags.ortho) {
      const d=G.sub(q,a);
      q=Math.abs(d[0])>Math.abs(d[1])?[q[0],a[1]]:[a[0],q[1]];
    } else if (a && flags.polar) {
      const turn=Number(input("polar-angle"))*Math.PI/180;
      q=G.atAngle(a,G.dist(a,q),Math.round(G.angle(a,q)/turn)*turn);
    }
    const hit=hitFallback ? board.index.pick(p,7/board.zoom,allowed) : null;
    return {point:q,item:hit?.item,mode:""};
  }
  function pickEntity(event) {
    return pickAt(eventPoint(event));
  }
  function pickAt(point, preferEdge = false) {
    const radius=7/board.zoom;
    const ink=board.index.pick(point,radius,item=>item.editId || item.dimensionId);
    if (ink) return ink;
    const surface=board.surfaceAt(point);
    if (surface?.editId || surface?.dimensionId) return {point,item:surface};
    const edge=board.index.pick(point,radius,item=>item.viewport && (!surface || item.viewport===surface.viewport));
    if (surface && !preferEdge) return {point,item:surface};
    return edge || {point,item:surface};
  }
  function viewportAt(point) {
    return sheet()?.views.slice().reverse().find(item => {
      const [a,b,c,d]=D.viewportBounds(item);
      const [x,y]=G.mul(G.sub(point,item.at),1/item.scale);
      if (x<a || y<b || x>c || y>d) return false;
      if (!item.crop_circle || item.break_mm) return true;
      const [u,v,r]=item.crop_circle;
      return G.dist([x,y],[u,v])<=r;
    });
  }

  function clearPicked() {
    selected.clear();
    selectedViews.clear();
    selectedBom = false;
    modelPart=null;
    focusedViewport=null;
    lastPart=[];
  }
  function bomHit(point) {
    const box=sheet()?.bom ? D.bomBounds(draft,sheet()) : null;
    return Boolean(box && point[0]>=box[0] && point[0]<=box[2] && point[1]>=box[1] && point[1]<=box[3]);
  }
  let lastPropKey = "";
  function renderSelection() {
    const views=selectedViewList();
    const viewport=moveViewport();
    const partView=modelPart && sheet()?.views.find(item=>item.id===modelPart.viewport);
    if (!partView) modelPart=null;
    board.selection=selected;
    board.parts=selected.size || views.length || selectedBom || modelPart ? [] : lastPart;
    const bomBox=selectedBom && sheet()?.bom ? D.bomBounds(draft,sheet()) : null;
    const frames=views.map(item=>D.viewportFrame(item));
    if (bomBox) frames.push(bomBox);
    board.focusFrames=frames;
    board.focusFrame=views.length===1 && !bomBox ? frames[0] : (viewport && !bomBox ? D.viewportFrame(viewport) : null);
    board.focusPart=modelPart;
    const hasSelection=Boolean(selected.size || views.length || selectedBom || modelPart);
    const marks=choose(), dimensions=chooseDimensions();
    const propKey=[...selected].sort().join(",")+"|"+activeLayer;
    if (propKey !== lastPropKey) {
      lastPropKey=propKey;
      if (marks.length) {
        const textMark=marks.find(mark=>mark.kind==="text");
        $("prop-symbol-text").value=textMark?.text || "";
        if (textMark?.symbol_name) $("prop-symbol-kind").value=textMark.symbol_name;
        // Weight and line type stay where the user put them. They are a
        // working preference until explicitly applied or saved to the layer.
      }
    }
    board.grips=marks.length===1 && !dimensions.length && !views.length && !selectedBom ? gripsFor(marks[0])
      : views.length===1 && !marks.length && !dimensions.length && !selectedBom && !modelPart ? viewportGrips(views[0]) : [];
    const totalCount=selected.size+views.length+Number(selectedBom) || Number(Boolean(modelPart));
    title("selection-count",totalCount+" dipilih");
    $("selection-count")?.classList.toggle("has-selection", totalCount > 0);
    const symSec = $("prop-symbol-section");
    if (symSec) symSec.open = marks.some(m => m.kind === "text" || m.symbol_name);
    if (marks.length && typeof syncLineWeightUI === "function") syncLineWeightUI(marks[0].weight);
    $("selection-actions").hidden=!hasSelection;
    const part=modelPart && draft.parts.find(item=>item.id===modelPart.part);
    const detachedDim=dimensions.length===1 && !marks.length && !views.length && !selectedBom && dimensions[0].refs.slice(0,-1).some(ref=>ref.status==="Detached" && !ref.manual)
      ? dimensions[0] : null;
    const onlyBom=selectedBom && !marks.length && !dimensions.length && !views.length;
    title("selection-label",modelPart ? part?.label || "Bagian model"
      : onlyBom ? "Tabel BOM"
      : views.length===1 && !marks.length && !dimensions.length && !selectedBom ? "Viewport "+views[0].view.title
      : totalCount>1 ? totalCount+" objek dipilih"
      : marks.length && dimensions.length ? "Objek 2D dan dimensi"
      : detachedDim ? "Dimensi · tautan lepas"
      : dimensions.length ? "Dimensi" : "Objek 2D");
    for (const id of ["copy","rotate","scale"]) $("selection-"+id).hidden=!marks.length || Boolean(dimensions.length || views.length || selectedBom);
    $("selection-move").hidden=Boolean(modelPart);
    $("selection-delete").hidden=Boolean(modelPart);
    $("selection-edit").hidden=!modelPart && views.length!==1;
    $("selection-reconnect").hidden=!detachedDim;
    board.repaint();
  }
  function activateViewport(target, selectedView = false) {
    viewIndex=sheet().views.indexOf(target);
    focusedViewport=selectedView ? target.id : null;
    if (selectedView && target) selectedViews.add(target.id);
    renderViewport();
  }
  function viewportGrips(viewport) {
    if (!viewport || viewport.crop_circle || viewport.break_mm) return [];
    const [a,b,c,d]=D.viewportFrame(viewport), mx=(a+c)/2, my=(b+d)/2;
    return [
      ["nw",[a,d]],["n",[mx,d]],["ne",[c,d]],["e",[c,my]],
      ["se",[c,b]],["s",[mx,b]],["sw",[a,b]],["w",[a,my]]
    ].map(([handle,point])=>({viewport,handle,point}));
  }
  function gripsFor(mark) {
    if (mark.kind==="line") return ["a","b"].map(key=>({mark,key,point:mark[key]}));
    if (mark.kind==="arc" && Math.abs(Math.abs(mark.sweep)-G.TAU)<G.EPS) {
      return [{mark,key:"r",point:G.add(mark.c,[mark.r,0])}];
    }
    return [];
  }
  function gripShape({mark,key},point) {
    if (key==="r") {
      const r=G.dist(mark.c,point);
      return r>G.EPS ? {...mark,r} : null;
    }
    const opposite=mark[key==="a" ? "b" : "a"];
    return G.dist(opposite,point)>G.EPS ? {...mark,[key]:point} : null;
  }
  function copyProjection(target, part = null) {
    if (!target) throw Error("Pilih tampak atau bagian model.");
    if (sheet().layers[activeLayer]?.locked) throw Error("Layer tujuan terkunci.");
    const shaded=target.view.spec?.render==="shaded";
    const shapes=D.placedView(target).filter(mark=>!mark.fill && mark.kind!=="text" && editable(mark)
      && Boolean(mark.snapOnly)===shaded && (!part || mark.source?.split("/")[0]===part));
    if (!shapes.length) throw Error("Tampak ini belum mempunyai garis yang bisa disalin.");
    commands.cancel();
    commit("Salin geometri ke 2D",()=>{
      clearPicked();
      const added=D.addMarkup(sheet(),shapes.map(item=>({...item,source:undefined,layer:activeLayer})));
      selected=new Set(added.map(item=>item.id));
    });
  }

  function highlight(hit,event,reportToSketchUp=true) {
    const mark=hit.item;
    const onBom=!mark?.editId && !mark?.dimensionId && bomHit(hit.point);
    if (onBom) {
      if (!event.shiftKey) clearPicked();
      else { focusedViewport=null;modelPart=null; }
      selectedBom=event.shiftKey ? !selectedBom : true;
    } else if (mark?.dimensionId) {
      if (!event.shiftKey) clearPicked();
      else { focusedViewport=null;modelPart=null; }
      const id=mark.dimensionId;
      if (event.shiftKey && selected.has(id)) selected.delete(id);
      else selected.add(id);
    } else if (mark?.editId && mark.kind) {
      if (!event.shiftKey) clearPicked();
      else { focusedViewport=null;modelPart=null; }
      const picked=sheet().marks.find(item=>item.id===mark.editId);
      const group=picked?.block_id && editBlock!==picked.block_id ? sheet().marks.filter(item=>item.block_id===picked.block_id).map(item=>item.id) : [mark.editId];
      for (const id of group) { if (event.shiftKey && selected.has(id)) selected.delete(id); else selected.add(id); }
    } else {
      const target=mark?.viewport ? sheet().views.find(item=>item.id===mark.viewport) : viewportAt(hit.point);
      if (target) {
        if (event.shiftKey) {
          modelPart=null;
          if (selectedViews.has(target.id)) selectedViews.delete(target.id);
          else selectedViews.add(target.id);
          focusedViewport=selectedViews.size===1 ? [...selectedViews][0] : null;
          if (selectedViews.has(target.id)) { viewIndex=sheet().views.indexOf(target);renderViewport(); }
        } else {
          clearPicked();
          selectedViews.add(target.id);
          activateViewport(target,true);
        }
      } else if (!event.shiftKey) {
        clearPicked();
      }
    }
    renderSelection();
  }

  function selectWindow(start,end,additive) {
    const region=[Math.min(start[0],end[0]),Math.min(start[1],end[1]),Math.max(start[0],end[0]),Math.max(start[1],end[1])];
    const crossing=end[0]<start[0], groups=new Map();
    const blockIds=new Map(sheet().marks.filter(item=>item.block_id && item.block_id!==editBlock).map(item=>[item.id,item.block_id]));
    for (const mark of board.editableMarks) {
      const id=mark.editId || mark.dimensionId;
      if (!id) continue;
      const key=blockIds.get(id) || id;
      if (!groups.has(key)) groups.set(key,[]);
      groups.get(key).push(mark);
    }
    if (!additive) clearPicked();
    for (const marks of groups.values()) {
      const match=mark=>G.withinWindow(mark,region,crossing);
      if (crossing ? marks.some(match) : marks.every(match)) {
        for (const mark of marks) selected.add(mark.editId || mark.dimensionId);
      }
    }
    const boxMatch=([a,b,c,d])=>crossing
      ? !(c<region[0] || a>region[2] || d<region[1] || b>region[3])
      : (a>=region[0] && b>=region[1] && c<=region[2] && d<=region[3]);
    for (const item of sheet().views) {
      if (boxMatch(D.viewportFrame(item))) selectedViews.add(item.id);
    }
    if (selectedViews.size===1 && !selected.size && !selectedBom) {
      const only=sheet().views.find(item=>selectedViews.has(item.id));
      if (only) activateViewport(only,true);
    } else if (selectedViews.size>1) {
      focusedViewport=null;
    }
    const bomBox=sheet()?.bom ? D.bomBounds(draft,sheet()) : null;
    if (bomBox && boxMatch(bomBox)) selectedBom=true;
    renderSelection();
  }

  function previewMoveDelta(offset) {
    const views=selectedViewList();
    if (!selectedBom && views.length<=1 && !(views.length && selected.size)) {
      return commands.selectionPreview(offset);
    }
    const preview=selected.size ? commands.selectionPreview(offset) : [];
    for (const item of views) {
      for (const {next} of D.viewportChanges(sheet(),item,G.add(item.at,offset))) {
        preview.push(D.rectangle(D.viewportFrame(next),"08_DETAIL"));
      }
    }
    if (selectedBom && sheet()?.bom) {
      const box=D.bomBounds(draft,sheet());
      if (box) preview.push(D.rectangle([box[0]+offset[0],box[1]+offset[1],box[2]+offset[0],box[3]+offset[1]],"08_DETAIL"));
    }
    return preview;
  }

  function commitMoveDelta(offset) {
    const views=selectedViewList();
    if (!selectedBom && views.length<=1 && !(views.length && selected.size)) {
      return commands.moveSelection(offset);
    }
    if (G.len(offset)<G.EPS) return note("Titik tujuan sama dengan titik pangkal.");
    commit("Geser pilihan",()=>{
      const markIds=new Set(choose().map(item=>item.id));
      const dimIds=new Set(chooseDimensions().map(item=>item.id));
      if (markIds.size) sheet().marks=sheet().marks.map(item=>markIds.has(item.id) ? G.transform(item,p=>G.add(p,offset)) : item);
      if (dimIds.size) sheet().dimensions=sheet().dimensions.map(item=>dimIds.has(item.id) ? D.moveDimension(item,offset) : item);
      const viewIdSet=new Set(views.map(item=>item.id));
      for (const item of views) {
        if (!item.link?.parent || !viewIdSet.has(item.link.parent)) D.shiftViewport(sheet(),item,offset);
      }
      if (selectedBom && sheet()?.bom) {
        const cfg=D.defaultBomLayout(draft,sheet());
        sheet().bom_layout={
          ...cfg,
          x:G.clamp(+(cfg.x+offset[0]).toFixed(2),-50,sheet().width-20),
          y:G.clamp(+(cfg.y+offset[1]).toFixed(2),10,sheet().height+50)
        };
      }
      D.rebuildDimensions(draft,sheet());
    });
  }

  function deleteSelection() {
    requireSheet();
    const views=selectedViewList(), marks=choose(), dims=chooseDimensions();
    if (!views.length && !selectedBom) {
      commands.begin("DELETE");
      return;
    }
    commit("Hapus pilihan",()=>{
      if (marks.length) {
        const markIds=new Set(marks.map(item=>item.id));
        sheet().marks=sheet().marks.filter(item=>!markIds.has(item.id));
      }
      if (dims.length) {
        const dimIds=new Set(dims.map(item=>item.id));
        sheet().dimensions=sheet().dimensions.filter(item=>!dimIds.has(item.id));
      }
      if (views.length) {
        const viewIds=new Set(views.map(item=>item.id));
        for (const id of viewIds) D.releaseProjectionLinks(sheet(),id);
        sheet().views=sheet().views.filter(item=>!viewIds.has(item.id));
        viewIndex=G.clamp(viewIndex,0,Math.max(0,sheet().views.length-1));
      }
      if (selectedBom) sheet().bom=false;
      D.rebuildDimensions(draft,sheet());
      clearPicked();
    });
  }

  const drawingMenu = new window.EcoContextMenu($("drawing-menu"),$("canvas-root"),note);
  function openDrawingMenu(x,y) {
    const action = (label,run,shortcut) => ({ label,run,shortcut });
    const button = (label,id,shortcut) => action(label,()=>$(id).click(),shortcut);
    const tool = (id, prepare, label=COMMON[id][0]) => action(label,()=>{
      endPlacement(true);
      prepare?.();
      commands.begin(id);
    },id);
    if (!sheet()) {
      drawingMenu.open([[button("Sync 3D","sync"),button("Buka proyek…","open")]],x,y);
      return;
    }

    const box = $("canvas-root").getBoundingClientRect();
    const point = board.paper(x-box.left,y-box.top);
    const picked = pickAt(point,true);
    const item = picked?.item;
    const target = item?.viewport ? sheet().views.find(current=>current.id===item.viewport) : viewportAt(point);
    const dimension=item?.dimensionId || (!target && !item?.editId && chooseDimensions().length);
    const editable = item?.editId || (!target && choose().length);
    const selectItem = () => {
      const id=item?.editId || item?.dimensionId;
      if (id && !selected.has(id)) highlight({point,item},{shiftKey:false},false);
    };
    const selectView = () => { clearPicked();activateViewport(target,true);renderSelection(); };
    const pending = [];
    if (placement) pending.push(action("Selesai menaruh tampak",()=>endPlacement(true),"Esc"));
    if (commands.active?.selecting) pending.push(action("Gunakan pilihan",()=>commands.finish(),"Enter"));
    if (commands.canFinishPath()) pending.push(action("Selesaikan alat",()=>commands.finish(),"Enter"));
    if (commands.active?.id==="PL" && commands.active.items.length>=3) {
      pending.push(action("Tutup polyline",()=>commands.finish(true),"C"));
    }
    if (commands.active) pending.push(action("Matikan alat",()=>commands.cancel(),"Esc"));
    else if (commands.last) pending.push(action("Ulang "+COMMON[commands.last.id][0],()=>commands.repeat(),"Enter"));

    let subject;
    let modes = [];
    const onBomMenu=!item?.editId && !item?.dimensionId && bomHit(point);
    const selectBomMenu=()=>{ clearPicked();selectedBom=true;renderSelection(); };
    if (dimension) {
      subject=[tool("M",selectItem,"Geser dimensi"),tool("DELETE",selectItem,"Hapus dimensi")];
      const targetDim=sheet().dimensions.find(d=>d.id===(item?.dimensionId || chooseDimensions()[0]?.id));
      if (targetDim?.refs.slice(0,-1).some(ref=>ref.status==="Detached" && !ref.manual)) {
        subject.unshift(action("Sambungkan ulang dimensi",()=>{selectItem();beginReconnect(targetDim);}));
      }
    } else if (editable) {
      subject = [tool("M",selectItem),tool("CO",selectItem),tool("RO",selectItem),tool("O",selectItem),tool("DELETE",selectItem)];
    } else if (onBomMenu) {
      subject = [
        action("Pilih tabel BOM (seret / panah)",()=>{selectBomMenu();note("Seret tabel BOM di lembar atau gunakan tombol panah (Shift+Panah 10 mm).");}),
        action("Reset posisi BOM",()=>{commit("Reset posisi BOM",()=>{sheet().bom_layout=null;});}),
        action("Hapus tabel BOM",()=>{commit("Hapus tabel BOM",()=>{sheet().bom=false;selectedBom=false;});},"Del")
      ];
    } else if (target) {
      subject = [tool("M",selectView,"Geser viewport"),tool("DLI"),tool("DI")];
      subject.push(action("Salin ke 2D",()=>copyProjection(target,item?.source?.split("/")[0] || null)));
      if (D.PROJECTIONS[target.view.kind] && !D.isDetailViewport(target) && !target.break_mm) {
        subject.push(action("Tampak proyeksi",()=>{selectView();beginPlacement(true);}));
      }
      if (item?.world && !item.fill && ["line","arc","ellipse","path"].includes(item.kind)) {
        subject.push(action("Ambil garis viewport",()=>{
          commands.begin("COPYEDGE");
          commands.pick(picked.point,picked);
        },"COPYEDGE"));
      }
      modes = [["vector","Vektor"],["shaded","Shaded"],["hybrid","Hybrid"]].map(([mode,label])=>
        action(label,()=>{selectView();changeRender(mode);}));
    } else {
      subject = ["L","REC","C","DLI","DI"].map(id=>tool(id));
    }

    const other = [];
    if (past.length) other.push(button("Undo","undo","Ctrl+Z"));
    if (future.length) other.push(button("Redo","redo","Ctrl+Shift+Z"));
    other.push(button("Paskan lembar","zoom-home"),button("Alat lain…","tool-list-button"));
    drawingMenu.open([pending,subject,modes,other],x,y);
  }
  on("canvas-root","contextmenu",event=>{
    event.preventDefault();
    openDrawingMenu(event.clientX,event.clientY);
  });
  on("canvas-root","wheel",event=>{
    if (!sheet()) return;
    event.preventDefault();
    const rect=$("canvas-root").getBoundingClientRect();
    board.zoomAt(event.clientX-rect.left,event.clientY-rect.top,Math.exp(-event.deltaY*.0012));
    title("zoom-caption",Math.round(board.magnification*100)+"%");
  });
  on("canvas-root","pointerdown",event=>{
    if (!sheet() || event.button===2) return;
    pointerEvent=null;
    if (event.button===0 && !event.target.closest("button,input,select,textarea")) {
      event.preventDefault();
      $("canvas-root").focus({preventScroll:true});
    }
    if (event.button===1 || event.altKey) {
      event.preventDefault();
      drag=[event.clientX,event.clientY];
      $("canvas-root").setPointerCapture(event.pointerId);
      return;
    }
    if (placement) { placeViewport(eventPoint(event));return; }
    if (reconnect) {
      const hit=pickPoint(eventPoint(event),true);
      if (!hit.item || !hit.mode) { note("Aktifkan OSNAP lalu klik titik snap pada garis, sudut, atau kurva."); return; }
      const targetDim=sheet()?.dimensions.find(d=>d.id===reconnect.dimId);
      if (!targetDim) { endReconnect(); return; }
      const refIdx=reconnect.pendingIndices[reconnect.cursor];
      reconnect.updates.push({refIdx,point:hit.point,hit});
      reconnect.cursor+=1;
      if (reconnect.cursor<reconnect.pendingIndices.length && !["DRA","DDI","DAR"].includes(targetDim.kind)) {
        placementHint("Klik titik snap berikutnya ("+(reconnect.cursor+1)+"/"+reconnect.pendingIndices.length+") · Esc batal");
        board.repaint();
        return;
      }
      const dimId=targetDim.id;
      const updates=reconnect.updates;
      endReconnect();
      commit("Sambungkan ulang dimensi",()=>{
        for (const u of updates) {
          const liveDim=sheet().dimensions.find(d=>d.id===dimId);
          if (liveDim) D.reconnectDimensionRef(draft,sheet(),liveDim,u.refIdx,u.point,u.hit);
        }
      });
      return;
    }
    const paper=eventPoint(event);
    if (eraser) {
      eraserDragging=true;
      erasedDuringDrag.clear();
      $("canvas-root").setPointerCapture(event.pointerId);
      eraseAt(event);
      return;
    }
    const hit=$("canvas-root").getBoundingClientRect();
    if(!commands.active && (event.clientX-hit.left<22 || event.clientY-hit.top<22)){
      guide={vertical:event.clientX-hit.left<22};
      $("canvas-root").setPointerCapture(event.pointerId);
      return;
    }
    if (!commands.active || commands.active.selecting || commands.active.count===0) {
      const grip=board.showGrips && !event.shiftKey && board.grips.find(item=>G.dist(item.point,paper)*board.zoom<=7);
      const picked=pickEntity(event), item=picked.item;
      const id=item?.editId || item?.dimensionId;
      const onBom=!id && bomHit(picked.point);
      const target=!item && !onBom && viewportAt(picked.point);
      const viewHitId=item?.viewport || target?.id;
      const alreadyPickedView=Boolean(viewHitId && (viewHitId===focusedViewport || selectedViews.has(viewHitId)));
      const alreadyPickedBom=onBom && selectedBom;
      const movable=!commands.active && !event.shiftKey && Boolean(id || alreadyPickedView || alreadyPickedBom);
      if (movable && id && !selected.has(id)) highlight(picked,event);
      selectionGesture={sheetId:sheet().id,start:[event.clientX,event.clientY],point:paper,picked,additive:event.shiftKey,movable,grip};
      $("canvas-root").setPointerCapture(event.pointerId);
      return;
    }
    const moveStart=commands.active?.id==="M" && commands.active.items.length===0;
    if (moveStart && !choose().length && !chooseDimensions().length && !moveViewport()) {
      highlight(pickEntity(event),event);
      if (!choose().length && !chooseDimensions().length && !moveViewport()) {
        note("Klik objek, dimensi, atau viewport yang akan digeser.");
        return;
      }
    }
    const pick=pickPoint(paper);
    lastPointer=pick;
    commands.pick(pick.point,pick.item ? pick : undefined);
    if (moveStart) {
      moveDrag={x:event.clientX,y:event.clientY,pointer:event.pointerId};
      $("canvas-root").setPointerCapture(event.pointerId);
    }
  });
  function guideLine([x,y]) {
    return guide.vertical ? G.line([x,0],[x,sheet().height],"99_DEFPOINTS") : G.line([0,y],[sheet().width,y],"99_DEFPOINTS");
  }
  on("canvas-root","pointermove",event=>{
    if (!sheet()) return;
    if (eraserDragging) { eraseAt(event); return; }
    if (drag) {
      board.translate(event.clientX-drag[0],event.clientY-drag[1]);
      drag=[event.clientX,event.clientY];return;
    }
    pointerEvent=event;
    if (guide) guide.moved=true;
    board.repaint();
  });
  function updateCursor() {
    const event=pointerEvent;
    pointerEvent=null;
    if (!event || !sheet() || drag) return;
    const paper=eventPoint(event);
    if (placement) { previewPlacement(paper);return; }
    if (reconnect) {
      const hit=pickPoint(paper,false);
      lastPointer=hit;
      board.snap=flags.osnap && hit.mode ? hit : null;
      const [x,y]=hit.point;
      title("coordinate","X "+x.toFixed(1).replace(".",",")+" · Y "+y.toFixed(1).replace(".",",")+" mm");
      return;
    }
    if (selectionGesture) {
      const {start,point,movable,grip}=selectionGesture;
      const cursor=[event.clientX,event.clientY];
      if (G.dist(start,cursor)>=5) {
        if (grip) {
          if (grip.viewport) {
            const resized=D.resizeViewportFrame(grip.viewport,grip.handle,paper);
            const w=(resized.frame[2]-resized.frame[0]).toFixed(1).replace(".",",");
            const h=(resized.frame[3]-resized.frame[1]).toFixed(1).replace(".",",");
            title("coordinate","Bingkai "+w+" × "+h+" mm · Skala "+D.scaleText(resized.scale));
            board.preview=[D.rectangle(resized.frame,"08_DETAIL")];
            board.snap=null;
          } else {
            const hit=pickPoint(paper,false,grip.mark.id);
            const shape=gripShape(grip,hit.point);
            board.preview=shape ? [shape] : [];
            board.snap=hit.mode ? hit : null;
          }
        } else if (movable) board.preview=previewMoveDelta(G.sub(paper,point));
        else {
          const box=$("canvas-root").getBoundingClientRect(), origin=[box.left,box.top];
          board.window={start:G.sub(start,origin),end:G.sub(cursor,origin),crossing:cursor[0]<start[0]};
        }
      } else { board.preview=[];board.window=null;board.snap=null; }
      return;
    }
    if (guide) { board.preview=[guideLine(paper)]; return; }
    const drawing=commands.active && !commands.active.selecting && commands.active.count!==0;
    lastPointer=drawing ? pickPoint(paper,false) : {point:paper};
    const [x,y]=lastPointer.point;
    title("coordinate","X "+x.toFixed(1).replace(".",",")+" · Y "+y.toFixed(1).replace(".",",")+" mm");
    board.snap=flags.osnap&&lastPointer.mode?lastPointer:null;
    const previous=commands.active?.items.at(-1)?.point;
    board.preview=commands.preview(lastPointer.point,lastPointer);
    if (commands.active?.id==="M" && previous) {
      const [dx,dy]=G.sub(lastPointer.point,previous);
      title("coordinate","ΔX "+dx.toFixed(1)+" · ΔY "+dy.toFixed(1)+" mm kertas");
    }
    if (commands.isDimensionPlacement()) {
      const label=board.preview.find(mark=>mark.kind==="text");
      if (label) title("coordinate","Dimensi · "+label.text);
    }
    if (commands.active?.id==="DI" && previous) {
      const label=board.preview.find(mark=>mark.kind==="text");
      if (label) title("coordinate","Jarak · "+label.text);
    }
    if (commands.active?.id==="C" && board.preview[0]?.kind==="arc") {
      title("coordinate","R "+board.preview[0].r.toFixed(1).replace(".",",")+" mm");
    }
  }
  on("canvas-root","pointerup",event=>{
    if (eraserDragging) { eraserDragging=false; erasedDuringDrag.clear(); board.repaint(); return; }
    drag=null;
    pointerEvent=null;
    if (selectionGesture) {
      const {sheetId,start,point,picked,additive,movable,grip}=selectionGesture;
      const destination=eventPoint(event);
      selectionGesture=null;
      board.preview=[];board.window=null;board.snap=null;
      if (sheetId!==sheet()?.id) { board.repaint();return; }
      if (G.dist(start,[event.clientX,event.clientY])<5) highlight(picked,event);
      else if (grip) {
        if (grip.viewport) {
          if (sheet().views.includes(grip.viewport)) {
            commit("Ubah bingkai viewport",()=>{
              D.applyViewportResize(sheet(),grip.viewport,grip.handle,destination);
              D.rebuildDimensions(draft,sheet());
            });
          }
        } else if (choose().includes(grip.mark)) {
          const hit=pickPoint(destination,false,grip.mark.id);
          const shape=gripShape(grip,hit.point);
          if (shape) commands.edit([grip.mark],sheet(),()=>[shape],"S",commit);
        }
      }
      else if (movable) commitMoveDelta(G.sub(destination,point));
      else selectWindow(point,destination,additive);
      board.repaint();
      return;
    }
    const started=moveDrag;
    moveDrag=null;
    if (started && commands.active?.id==="M" && Math.hypot(event.clientX-started.x,event.clientY-started.y)>=6) {
      const hit=pickPoint(eventPoint(event));
      commands.pick(hit.point,hit.item ? hit : undefined);
      return;
    }
    if(guide){
      const stamp=guide.moved ? guideLine(eventPoint(event)) : null;
      guide=null;
      board.preview=[];
      if(stamp) commit("Garis bantu penggaris",()=>D.addMarkup(sheet(),[stamp]));
    }
  });
  on("canvas-root","lostpointercapture",()=>{
    drag=null;guide=null;moveDrag=null;pointerEvent=null;
    if (selectionGesture) {
      selectionGesture=null;board.window=null;board.preview=[];board.repaint();
    }
  });
  on("canvas-root","pointerleave",()=>{ if(!drag){
    pointerEvent=null;board.snap=null;board.preview=[];board.previewViewport=null;
    if (placement) placement.pointer=null;
    board.repaint();
  } });
  function cancelTool(clearSelection=false) {
    endPlacement(true);
    endReconnect();
    drag=null;guide=null;moveDrag=null;pointerEvent=null;selectionGesture=null;
    board.snap=null;board.preview=[];board.window=null;
    commands.cancel();
    if (clearSelection) {
      clearPicked();
      renderSelection();
    }
  }

  on("command-input","keydown",event=>{
    if (event.key==="Escape") {
      stopEraser();
      suggestions.hide();
      cancelTool(true);
      event.target.value="";
      return;
    }
    const textEntry=commands.waitsForText();
    if (!textEntry && suggestions.choose(event)) return;
    if (event.key!=="Enter") return;
    event.preventDefault();
    const rawText=event.target.value;
    const trimmed=rawText.trim();
    requireSheet();
    if (!trimmed) {
      commands.run("");
      event.target.value="";
      suggestions.hide();
      return;
    }
    const isCoordOrNum = Boolean(commands.active && !textEntry && /^[@0-9.+\-(]/.test(trimmed));
    let payload = rawText;
    if (!textEntry && !isCoordOrNum) {
      if (!trimmed.startsWith("/")) {
        note("Gunakan awalan / untuk perintah, mis. /L atau /DLI");
        return;
      }
      payload = trimmed.slice(1).trim();
      if (!payload) {
        event.target.value="";
        suggestions.hide();
        return;
      }
    }
    endPlacement(true);
    updateCursor();
    const cmdName=payload.trim().split(/\s+/)[0].toUpperCase();
    if (!textEntry && (ALIASES[cmdName]||cmdName)==="DELETE" && (selectedViewList().length || selectedBom)) deleteSelection();
    else commands.run(payload);
    event.target.value="";
    suggestions.hide();
    if (!commands.waitsForText()) $("canvas-root")?.focus({preventScroll:true});
  });
  on("command-continue","click",()=>{
    commands.finish();
    $("canvas-root").focus({preventScroll:true});
  });
  function openToolGroupMenu(button) {
    const items = TOOL_GROUPS[button.dataset.group];
    if (!items) return;
    const rect = button.getBoundingClientRect();
    const entries = items.map(([id, icon]) => ({
      label: icon + "  " + COMMON[id][0],
      shortcut: id,
      run: () => {
        requireSheet();
        endPlacement(true);
        syncGroupButton(button, id);
        commands.begin(id);
      }
    }));
    drawingMenu.open([entries], rect.right + 4, rect.top);
  }
  for (const button of document.querySelectorAll("[data-cmd]")) {
    let pressTimer = 0;
    let suppressClick = false;
    if (button.dataset.group) {
      button.addEventListener("contextmenu", event => {
        event.preventDefault();
        event.stopPropagation();
        openToolGroupMenu(button);
      });
      button.addEventListener("pointerdown", event => {
        if (event.button !== 0) return;
        clearTimeout(pressTimer);
        pressTimer = setTimeout(() => {
          pressTimer = 0;
          suppressClick = true;
          openToolGroupMenu(button);
        }, 380);
      });
      const clearPress = () => { if (pressTimer) { clearTimeout(pressTimer); pressTimer = 0; } };
      button.addEventListener("pointerup", clearPress);
      button.addEventListener("pointerleave", clearPress);
      button.addEventListener("pointercancel", clearPress);
    }
    button.addEventListener("click",()=>{
      if (suppressClick) { suppressClick = false; return; }
      try {
        requireSheet();
        endPlacement(true);
        if (button.dataset.cmd==="DELETE" && (selectedViewList().length || selectedBom || selected.size)) {
          deleteSelection();
        } else if (commands.active?.id===button.dataset.cmd) commands.cancel();
        else {
          if (button.dataset.cmd==="H" && !selected.size && sheet()) {
            for (const mark of sheet().marks) {
              if (mark.closed || (mark.kind==="arc" && Math.abs(mark.sweep)>=Math.PI*2-0.0001)) selected.add(mark.id);
            }
            if (!selected.size) throw Error("Draw a closed rectangle or polygon first.");
            renderSelection();
          }
          commands.begin(button.dataset.cmd);
        }
      }
      catch(error){note(error.message);}
    });
  }
  document.addEventListener("contextmenu", event => {
    if (event.target.closest("#canvas-root, .sheet-tab-wrap, [data-group], #drawing-menu")) return;
    event.preventDefault();
    const field = event.target.closest("input:not([type]), input[type='text'], input[type='search'], textarea");
    if (field && !field.readOnly && !field.disabled) {
      const start = field.selectionStart ?? 0, end = field.selectionEnd ?? 0;
      const selectedText = field.value.slice(start, end);
      const actions = [];
      if (selectedText) {
        actions.push({ label: "Salin", shortcut: "Ctrl+C", run: () => { field.focus(); navigator.clipboard?.writeText(selectedText).catch(()=>{}); } });
      }
      if (navigator.clipboard?.readText) {
        actions.push({ label: "Tempel", shortcut: "Ctrl+V", run: () => {
          navigator.clipboard.readText().then(text => {
            field.focus();
            field.setRangeText(text, field.selectionStart ?? start, field.selectionEnd ?? end, "end");
            field.dispatchEvent(new Event("input", { bubbles: true }));
          }).catch(()=>{});
        } });
      }
      actions.push({ label: "Pilih semua", shortcut: "Ctrl+A", run: () => { field.focus(); field.select(); } });
      if (field.value) {
        actions.push({ label: "Kosongkan", run: () => { field.focus(); field.value = ""; field.dispatchEvent(new Event("input", { bubbles: true })); } });
      }
      drawingMenu.open([actions], event.clientX, event.clientY);
      return;
    }
    drawingMenu.close(false);
  });
  for (const tab of document.querySelectorAll("[data-tab]")) {
    tab.addEventListener("click",()=>{
      for (const other of document.querySelectorAll("[data-tab]")) {
        other.setAttribute("aria-selected",String(other===tab));
        $("tab-"+other.dataset.tab).hidden=other!==tab;
      }
    });
  }
  for (const button of document.querySelectorAll("[data-close]")) button.addEventListener("click",() => $(button.dataset.close).close());

  on("sync","click",sync);
  on("manual-start","click",startManual);
  on("cancel","click",()=>request("cancel"));
  on("select-tool","click",()=>{eraser=false;commands.cancel();cancelTool(true);});
  on("eraser-tool","click",()=>{
    if (eraser) { stopEraser(); return; }
    eraser=true;
    commands.cancel();
    $("eraser-tool").classList.add("chosen");
    $("eraser-tool").setAttribute("aria-pressed","true");
    note("Eraser: click or drag over a 2D object to delete");
    refreshPrompt();
  });
  for (const [id,command] of [["move","M"],["copy","CO"],["rotate","RO"],["scale","SC"]]) {
    on("selection-"+id,"click",()=>{
      endPlacement(true);
      if (id==="move" && selectedBom && !selected.size && !selectedViewList().length) {
        note("Seret langsung tabel BOM di lembar atau gunakan tombol panah (Shift+Panah 10 mm).");
        return;
      }
      commands.begin(command);
    });
  }
  on("selection-edit","click",()=>copyProjection(moveViewport() || view(),modelPart?.part));
  on("selection-reconnect","click",()=>{const dim=chooseDimensions()[0];if(dim)beginReconnect(dim);});
  on("selection-delete","click",()=>deleteSelection());
  const dashPreset = value => value==="dash" ? [3,1.5] : value==="axis" ? [6,1,1,1] : [];
  const parseCustomWeight = raw => {
    const num = Number(String(raw ?? "").replace(",", ".").trim());
    if (!Number.isFinite(num) || num <= 0) return null;
    return Math.min(5, Math.max(0.01, Math.round(num * 100) / 100));
  };
  const currentLineWeight = (allowByLayer = true) => {
    const preset = input("prop-line-weight");
    if (preset === "bylayer") {
      if (allowByLayer) return undefined;
      return sheet()?.layers?.[activeLayer]?.weight || 0.18;
    }
    if (preset === "custom") {
      return parseCustomWeight(input("prop-line-weight-custom")) ?? 0.18;
    }
    return parseCustomWeight(preset) ?? 0.18;
  };
  const updateLineWeightPreview = () => {
    const bar = $("prop-line-weight-preview");
    const customInput = $("prop-line-weight-custom");
    const preset = input("prop-line-weight");
    const effective = currentLineWeight(false);
    if (customInput) {
      if (preset === "bylayer") {
        customInput.disabled = true;
        customInput.value = Number(effective).toFixed(2);
      } else {
        customInput.disabled = false;
        if (preset !== "custom") customInput.value = Number(effective).toFixed(2);
      }
    }
    if (bar) {
      // Scale visual preview bar proportionally (0.05mm -> 0.8px, 2.00mm -> 8px)
      const px = Math.min(10, Math.max(0.8, effective * 4.5));
      bar.style.height = px.toFixed(1) + "px";
      bar.style.opacity = preset === "bylayer" ? "0.55" : "1";
    }
  };
  function syncLineWeightUI(weight) {
    const sel = $("prop-line-weight");
    const customInput = $("prop-line-weight-custom");
    if (!sel) return;
    if (weight === null || weight === undefined) {
      sel.value = "bylayer";
    } else {
      const formatted = Number(weight).toFixed(2);
      const hasPreset = Array.from(sel.options).some(opt => opt.value === formatted);
      sel.value = hasPreset ? formatted : "custom";
      if (customInput) customInput.value = formatted;
    }
    updateLineWeightPreview();
  }
  const applyLineStyle = (notify = false) => {
    updateLineWeightPreview();
    const ids=new Set(choose().map(mark=>mark.id));
    if (!ids.size || !sheet()) return false;
    const weight=currentLineWeight(true), dash=dashPreset(input("prop-line-type"));
    commit("Line style",()=>{
      const current=sheet();
      current.marks=current.marks.map(mark=>{
        if (!ids.has(mark.id)) return mark;
        const next = {...mark, dash};
        if (weight === undefined) delete next.weight;
        else next.weight = weight;
        return next;
      });
    });
    if (notify) note(weight === undefined ? "Tebal garis: ByLayer" : "Tebal garis: " + weight.toFixed(2) + " mm");
    return true;
  };
  on("prop-line-weight","change",()=>{
    if (input("prop-line-weight") === "custom") {
      updateLineWeightPreview();
      $("prop-line-weight-custom")?.focus();
      $("prop-line-weight-custom")?.select();
    }
    applyLineStyle(false);
  });
  on("prop-line-weight-custom","input",()=>{
    const parsed = parseCustomWeight(input("prop-line-weight-custom"));
    if (parsed === null) return;
    const sel = $("prop-line-weight");
    if (sel) {
      const formatted = parsed.toFixed(2);
      const hasPreset = Array.from(sel.options).some(opt => opt.value === formatted);
      sel.value = hasPreset ? formatted : "custom";
    }
    updateLineWeightPreview();
  });
  on("prop-line-weight-custom","change",()=>{
    const parsed = parseCustomWeight(input("prop-line-weight-custom"));
    if (parsed !== null && $("prop-line-weight-custom")) {
      $("prop-line-weight-custom").value = parsed.toFixed(2);
    }
    applyLineStyle(false);
  });
  on("prop-line-type","change",applyLineStyle);
  updateLineWeightPreview();
  on("prop-symbol-apply","click",()=>{
    requireSheet();
    const ids=new Set(choose().map(mark=>mark.id));
    if (!ids.size) throw Error("Select a placed symbol first.");
    const value=input("prop-symbol-text");
    commit("Symbol text",()=>{
      sheet().marks=sheet().marks.map(mark=>ids.has(mark.id) && mark.kind==="text" ? {...mark,text:value} : mark);
    });
  });
  on("prop-symbol-replace","click",()=>{
    requireSheet();
    const marks=choose(), anchor=marks.find(mark=>mark.kind==="text")?.at;
    if (!anchor) throw Error("Select a placed symbol first.");
    const kind=input("prop-symbol-kind").toLowerCase(), note=input("prop-symbol-text") || undefined;
    const fresh=window.EcoCommands.makeSymbol(anchor,kind,note).map(mark=>({...mark,id:D.uid(),symbol_name:kind}));
    commit("Replace symbol",()=>{
      const ids=new Set(marks.map(mark=>mark.id));
      const current=sheet();
      current.marks=current.marks.filter(mark=>!ids.has(mark.id)).concat(fresh);
      selected=new Set(fresh.map(mark=>mark.id));
    });
  });
  on("prop-style-apply","click",()=>{
    requireSheet();
    if (!applyLineStyle(true)) throw Error("Select a 2D object first.");
  });
  on("prop-style-default","click",()=>{
    requireSheet();
    const weight=currentLineWeight(false), dash=dashPreset(input("prop-line-type"));
    commit("Layer style "+activeLayer,()=>{
      const current=sheet();
      current.layers[activeLayer]={...current.layers[activeLayer],weight,dash};
    });
    note("Default layer " + activeLayer + ": " + weight.toFixed(2) + " mm");
  });
  function eraseAt(event) {
    const current=sheet();
    if (!current) return;
    const id=pickEntity(event).item?.editId;
    if (!id || erasedDuringDrag.has(id) || !current.marks.some(mark=>mark.id===id)) return;
    erasedDuringDrag.add(id);
    commit("Eraser",()=>{
      const source=sheet();
      source.marks=source.marks.filter(mark=>mark.id!==id);
      selected.delete(id);
      D.rebuildDimensions(draft,source);
    });
  }
  function beginTextEdit(event) {
    const current=sheet();
    if (!current) return false;
    const picked=pickEntity(event);
    const mark=picked.item?.editId ? current.marks.find(item=>item.id===picked.item.editId) : null;
    const dimension=picked.item?.dimensionId ? current.dimensions.find(item=>item.id===picked.item.dimensionId) : null;
    const source=mark || dimension;
    if (!source || !editable(mark || {layer:"06_DIM"}) || typeof source.text!=="string" && !dimension) return false;
    const box=$("canvas-root").getBoundingClientRect();
    const field=document.createElement("input");
    field.type="text";
    field.className="inline-text-edit";
    field.value=dimension ? (dimension.textOverride ?? "") : mark.text;
    field.placeholder="Enter new text";
    field.style.left=(event.clientX-box.left)+"px";
    field.style.top=(event.clientY-box.top)+"px";
    $("canvas-root").append(field);
    field.focus();field.select();
    let closed=false;
    const finish=save=>{
      if (closed) return;
      closed=true;
      const value=field.value;
      field.remove();
      if (!save) return;
      if (dimension) {
        commit("Edit dimension text",()=>{
          if (value.trim()) dimension.textOverride=value.trim();
          else delete dimension.textOverride;
          D.rebuildDimensions(draft,current);
        });
      } else if (value!==mark.text) {
        commit("Edit text",()=>{
          current.marks=current.marks.map(item=>item.id===mark.id ? {...item,text:value} : item);
        });
      }
    };
    field.addEventListener("keydown",key=>{
      if (key.key==="Enter") {key.preventDefault();finish(true);}
      else if (key.key==="Escape") {key.preventDefault();finish(false);}
    });
    field.addEventListener("blur",()=>finish(true));
    return true;
  }
  $("canvas-root").addEventListener("dblclick",event=>{
    if (beginTextEdit(event)) event.preventDefault();
  });
  on("open","click",()=>request("open"));
  on("save","click",()=>{requireSheet();request("save",{document:draft});});
  on("undo","click",()=>restore(past,future,"Undo"));
  on("redo","click",()=>restore(future,past,"Redo"));
  on("zoom-home","click",()=>{board.home();title("zoom-caption","100%");});
  on("theme","click",()=>{
    const theme=document.documentElement.dataset.theme==="dark"?"light":"dark";
    document.documentElement.dataset.theme=theme;
    try {localStorage.setItem("ecodraft-theme",theme);} catch {}
    board.repaint();
  });
  on("sheet-add","click",()=>{
    requireSheet();
    if(draft.sheets.length>=12) throw Error("Maksimal 12 lembar.");
    commit("Tambah lembar",()=>{
      draft.sheets.push({id:D.uid(),title:"Lembar "+(draft.sheets.length+1),width:sheet().width,height:sheet().height,views:[],marks:[],annotations:[],dimensions:[],revisions:[],layers:{},master:true,bom:false});
      page=draft.sheets.length-1;viewIndex=0;clearPicked();commands.resetPoints();
    },true);
  });
  on("sheet-copy","click",()=>{
    requireSheet();
    if(draft.sheets.length>=12) throw Error("Maksimal 12 lembar.");
    commit("Duplikat lembar",()=>{
      const copy=D.historyCopy(draft).sheets[page];
      copy.id=D.uid();copy.title+=" · Salinan";
      draft.sheets.splice(++page,0,copy);clearPicked();commands.resetPoints();
    });
  });
  for(const [id,offset] of [["sheet-prev",-1],["sheet-next",1]]) on(id,"click",()=>{
    const next=page+offset;
    if(!sheet()||next<0||next>=draft.sheets.length)return;
    commit("Ubah urutan lembar",()=>{ [draft.sheets[page],draft.sheets[next]]=[draft.sheets[next],draft.sheets[page]];page=next; });
  });
  on("block-edit","click",()=>{
    requireSheet();
    if(editBlock){
      editBlock=null;
      $("block-edit").setAttribute("aria-pressed","false");
      note("Edit blok selesai");
      return;
    }
    const block=choose().find(mark=>mark.block_id);
    if(!block)throw Error("Pilih satu blok yang sudah dipasang.");
    editBlock=block.block_id;
    clearPicked();renderSelection();
    $("block-edit").setAttribute("aria-pressed","true");
    note("Edit isi blok "+block.block_name);
  });
  on("sheet-delete","click",()=>deleteSheet(page));
  on("sheet-template","change",()=>{
    if(!sheet())return;
    const template=input("sheet-template");
    commit("Gaya kop",()=>{
      sheet().template=template;
      draft.options.template=template;
    });
  });
  on("template-to-2d","click",()=>{
    requireSheet();
    const marks=D.templateMarks(draft,sheet(),page).map(item=>({...item,id:D.uid(),layer:activeLayer}));
    if (!marks.length) throw Error("Template kop saat ini sudah polos.");
    commit("Ubah kop jadi objek 2D",()=>{
      clearPicked();
      const added=D.addMarkup(sheet(),marks);
      sheet().template="blank";
      selected=new Set(added.map(item=>item.id));
    });
  });
  on("sheet-title","change",()=>{if(sheet()&&input("sheet-title").trim()) commit("Judul lembar",()=>{sheet().title=input("sheet-title").trim();});});
  on("master","change",()=>{if(sheet())commit("Lembar induk",()=>{sheet().master=$("master").checked;});});
  on("master-copy","click",()=>{
    const marks=choose();
    if (!marks.length) throw Error("Pilih objek 2D yang ingin dibagikan.");
    commit("Salin ke lembar induk",()=>{
      draft.master.push(...structuredClone(marks));
      const ids=new Set(marks.map(mark=>mark.id));
      sheet().marks=sheet().marks.filter(mark=>!ids.has(mark.id));
      D.rebuildDimensions(draft,sheet());
      selected.clear();
    });
  });
  const changePaper=()=>{
    $("custom-paper").hidden=input("paper")!=="custom";
    if (!sheet()) return;
    const paper=input("paper");
    const values=D.SIZES[paper]||[Number(input("paper-w")),Number(input("paper-h"))].sort((a,b)=>b-a);
    if(values.some(n=>!Number.isFinite(n)||n<80||n>2000))throw Error("Ukuran kertas 80–2.000 mm.");
    commit("Ukuran kertas",()=>{
      const [w,h]=input("orientation")==="landscape"?values:[values[1],values[0]];
      const delta=[(w-sheet().width)/2,(h-sheet().height)/2];
      sheet().width=w;sheet().height=h;sheet().paper=paper;draft.options.paper=paper;
      for(const v of sheet().views) if (!D.projectionParent(sheet(),v)) D.shiftViewport(sheet(),v,delta);
      D.rebuildDimensions(draft,sheet());
    },true);
  };
  for(const id of ["paper","orientation","paper-w","paper-h"])on(id,"change",changePaper);
  on("viewport","change",()=>{viewIndex=Number(input("viewport"));const target=view();if(target) {clearPicked();activateViewport(target,true);renderSelection();}});
  on("viewport-render","change",()=>changeRender(input("viewport-render")));
  on("view-scene","change",()=>applySceneToViewport(input("view-scene"),false));
  on("view-scene-reset","click",()=>applySceneToViewport(view()?.source_scene,true));
   on("scale","change",()=>{
    if(!view())return;
    if (D.projectionParent(sheet(),view())) { renderViewport(); throw Error("Skala mengikuti tampak induk."); }
    const scale=collectScale(input("scale"));
    commit("Skala viewport",()=>{
      const v=view(), [a,b,c,d]=D.viewportBounds(v), center=[(a+c)/2,(b+d)/2];
      const right=D.viewportBounds(v,scale)[2], nextCenter=[(a+right)/2,center[1]];
      const at=G.add(v.at,G.sub(G.mul(center,v.scale),G.mul(nextCenter,scale)));
      D.reframeViewport(sheet(),v,at,scale);
      D.rebuildDimensions(draft,sheet());
    });
  });
  on("view-lock","change",()=>{if(view())commit("Kunci skala viewport",()=>{view().locked=$("view-lock").checked;});});
  on("view-fit","click",()=>{
    if(!view())return;
    if (D.projectionParent(sheet(),view())) throw Error("Skala mengikuti tampak induk.");
    commit("Pas ke bingkai",()=>{D.fitViewport(view(),sheet());D.rebuildDimensions(draft,sheet());});
  });
  on("view-frame-reset","click",()=>{
    if (!view() || !view().crop) return;
    commit("Reset bingkai viewport",()=>{
      view().crop=null;
      D.reframeViewport(sheet(),view(),view().at,view().scale);
      D.rebuildDimensions(draft,sheet());
    });
  });
  on("view-unlink","click",()=>{
    if (view()?.link) commit("Lepas tautan tampak",()=>{view().link=null;});
  });
  on("view-remove","click",()=>{
    if (!view()) return;
    commit("Lepas viewport",()=>{
      D.releaseProjectionLinks(sheet(),view().id);
      sheet().views.splice(viewIndex,1);
      D.rebuildDimensions(draft,sheet());
    });
  });
  on("view-add","click",()=>jobView(false));
  on("view-place","click",()=>beginPlacement(false));
  on("view-project","click",()=>beginPlacement(true));
  on("view-add-label","click",()=>{
    if (!view()) return;
    const marks=D.viewportLabelMarks(view()).map(item=>({...item,id:D.uid(),layer:"07_ANNO"}));
    if (!marks.length) return;
    commit("Tambah label & skala",()=>{
      clearPicked();
      const added=D.addMarkup(sheet(),marks);
      selected=new Set(added.map(item=>item.id));
    });
  });
  on("view-update","click",()=>jobView(true));
  on("view-kind","change",()=>{
    $("cut-settings").hidden=input("view-kind")!=="section";
    $("aux-settings").hidden=input("view-kind")!=="aux";
    $("explode-settings").hidden=input("view-kind")!=="exploded";
    $("scene-settings").hidden=input("view-kind")!=="scene";
  });
  for(const [id,key] of [["doc-client","client"],["doc-drawn","drawn_by"],["doc-checked","checked_by"],["doc-rev","revision"],["doc-date","date"]]) {
    on(id,"change",()=>{if(draft)commit("Perbarui kop",()=>{draft.options[key]=input(id);});});
  }
  on("doc-margin","change",()=>{if(draft)commit("Margin kertas",()=>{draft.options.margin_mm=Number(input("doc-margin"));});});
  on("doc-zones","change",()=>{if(draft)commit("Zona tepi",()=>{draft.options.zones=$("doc-zones").checked;});});
  on("doc-project","change",()=>{if(draft)commit("Nama proyek",()=>{draft.project=input("doc-project").trim()||"Gambar kerja";});});
  for(const [id,key,read] of [
    ["unit","unit",input],["decimal","decimals",id=>Number(input(id))],["arrow","arrow",input],
    ["dim-height","height",id=>G.clamp(Number(input(id))||2.5,1,30)],["dim-prefix","prefix",input],["dim-suffix","suffix",input],
    ["tolerance","tolerance",input],["commas","comma",id=>$(id).checked],["dual","dual",id=>$(id).checked],["trim-zero","trim",id=>$(id).checked]
  ]) {
    on(id,"change",()=>{
      if(!draft)return;
      commit("Gaya dimensi",()=>{
        draft.units[key]=read(id);
        const dimensions=chooseDimensions();
        for (const dim of dimensions.length ? dimensions : sheet().dimensions) {
          (dim.style ||= {...draft.units})[key]=draft.units[key];
        }
        D.rebuildDimensions(draft,sheet());
      });
    });
  }
  $("active-layer").replaceChildren(...D.LAYERS.map(([id])=>option(id,id)));
  setValue("active-layer",activeLayer);
  on("active-layer","change",()=>{activeLayer=input("active-layer");});
  for(const [id,label] of G.SNAP_MODES) {
    const row=document.createElement("label");row.className="check";
    const check=document.createElement("input");check.type="checkbox";check.checked=modes.has(id);
    check.addEventListener("change",()=>{if(check.checked)modes.add(id);else modes.delete(id);});
    row.append(check,document.createTextNode(label));$("snap-modes").append(row);
  }
  const toggle=id=>{flags[id]=!flags[id];$(id).setAttribute("aria-pressed",String(flags[id]));board.grid=flags.grid;board.lwt=flags.lwt;board.repaint();};
  Object.keys(flags).forEach(id=>on(id,"click",()=>toggle(id)));
  document.addEventListener("keydown",event=>{
    const shortcuts={F3:"osnap",F7:"grid",F8:"ortho",F9:"gridsnap",F10:"polar"};
    const key=event.key.toLowerCase();
    try {
      if (event.target===$("canvas-root") && (event.key==="ContextMenu" || (event.shiftKey && event.key==="F10"))) {
        event.preventDefault();
        const box=$("canvas-root").getBoundingClientRect();
        openDrawingMenu(box.left+box.width/2,box.top+box.height/2);
        return;
      }
      if(event.key in shortcuts){event.preventDefault();toggle(shortcuts[event.key]);return;}
      if ((event.ctrlKey||event.metaKey) && key==="s") {
        event.preventDefault();
        if (sheet()) request("save",{document:draft});
        return;
      }
      if(event.target.matches("input,select,textarea"))return;
      if (event.key==="Escape"){if (eraser) { stopEraser(); return; } cancelTool(true);return;}
      if((event.ctrlKey||event.metaKey) && key==="z"){
        event.preventDefault();if(event.shiftKey)restore(future,past,"Redo");else restore(past,future,"Undo");
        return;
      }
      if((event.ctrlKey||event.metaKey) && key==="y"){
        event.preventDefault();restore(future,past,"Redo");
        return;
      }
      if((event.ctrlKey||event.metaKey) && key==="a" && sheet()){
        event.preventDefault();
        clearPicked();
        selected=new Set([...sheet().marks.filter(editable).map(item=>item.id),...sheet().dimensions.map(item=>item.id)]);
        selectedViews=new Set(sheet().views.map(item=>item.id));
        selectedBom=Boolean(sheet().bom && D.bomBounds(draft,sheet()));
        renderSelection();
        return;
      }
      if((event.ctrlKey||event.metaKey) && key==="c" && sheet()){
        const marks=choose();
        if (marks.length){ event.preventDefault(); clipboard=structuredClone(marks); note(marks.length+" objek disalin"); }
        return;
      }
      if((event.ctrlKey||event.metaKey) && key==="v" && sheet() && clipboard?.length){
        event.preventDefault();
        commit("Tempel objek 2D",()=>{
          clearPicked();
          const clones=clipboard.map(item=>({...G.transform(item,p=>G.add(p,[10,-10])),id:undefined,layer:activeLayer}));
          const added=D.addMarkup(sheet(),clones);
          selected=new Set(added.map(item=>item.id));
          clipboard=structuredClone(added);
        });
        return;
      }
      if((event.ctrlKey||event.metaKey) && key==="d" && sheet()){
        const marks=choose();
        if (marks.length){
          event.preventDefault();
          commit("Duplikat objek 2D",()=>{
            clearPicked();
            const clones=marks.map(item=>({...G.transform(item,p=>G.add(p,[10,-10])),id:undefined}));
            const added=D.addMarkup(sheet(),clones);
            selected=new Set(added.map(item=>item.id));
          });
        }
        return;
      }
      if ((event.key==="Delete" || event.key==="Backspace") && !commands.active && (selected.size || selectedViewList().length || selectedBom)) {
        event.preventDefault();
        deleteSelection();
        return;
      }
      if (event.target.closest(".inspector-scroll")) return;
      const arrows={ArrowLeft:[-1,0],ArrowRight:[1,0],ArrowUp:[0,1],ArrowDown:[0,-1]};
      if (event.key in arrows && !commands.active && (selected.size || selectedViewList().length || selectedBom)) {
        event.preventDefault();
        const step=event.shiftKey ? 10 : 1;
        const [ax,ay]=arrows[event.key];
        commitMoveDelta([ax*step,ay*step]);
        return;
      }
      if (event.key===" " && !event.target.closest("button")) {
        event.preventDefault();
        if (commands.active) commands.finish();
        else commands.repeat();
        return;
      }
      if (event.key === "/" && !event.ctrlKey && !event.metaKey && !event.altKey) {
        event.preventDefault();
        const command=$("command-input");
        command.value="/";
        command.focus();
        suggestions.update();
        return;
      }
      const pointKey = commands.active && commands.active.count!==0 && /^[0-9@.+\-(]$/.test(event.key);
      if (pointKey && !event.ctrlKey && !event.metaKey && !event.altKey && !event.repeat) {
        event.preventDefault();
        const command=$("command-input");
        command.value=event.key;
        command.focus();
        return;
      }
      if (/^[a-z]$/i.test(event.key) && !event.ctrlKey && !event.metaKey && !event.altKey && !event.repeat && sheet()) {
        const singleKeyMap = {
          l: "L", p: "PL", c: "C", r: "REC", a: "A",
          m: "M", o: "O", t: "T", d: "DLI", h: "PAN", s: "SC"
        };
        if (key === "e") {
          event.preventDefault();
          $("eraser-tool")?.click();
          return;
        }
        if (key === "z") {
          event.preventDefault();
          $("zoom-home")?.click();
          return;
        }
        if (key in singleKeyMap) {
          event.preventDefault();
          endPlacement(true);
          commands.begin(singleKeyMap[key]);
          return;
        }
      }
      if (event.key==="Enter" && !event.target.closest("button")) {
        if (commands.active) commands.finish();
        else commands.repeat();
        return;
      }
    } catch(error) { note(error.message); }
  });
  on("bom-visible","change",()=>{if(sheet())commit("Tabel BOM",()=>{sheet().bom=$("bom-visible").checked;});});
  on("bom-width","change",()=>{
    if(!sheet())return;
    const width=G.clamp(Number(input("bom-width"))||180,120,Math.max(140,sheet().width-10));
    commit("Lebar tabel BOM",()=>{
      const cfg=D.defaultBomLayout(draft,sheet());
      sheet().bom_layout={...cfg,width};
      sheet().bom=true;
    });
  });
  on("bom-rows","change",()=>{
    if(!sheet())return;
    const max_rows=Math.max(0,Math.round(Number(input("bom-rows"))||0));
    commit("Batas baris BOM",()=>{
      const cfg=D.defaultBomLayout(draft,sheet());
      sheet().bom_layout={...cfg,max_rows};
    });
  });
  on("bom-reset","click",()=>{
    if(!sheet())return;
    commit("Reset posisi BOM",()=>{sheet().bom_layout=null;});
  });
  on("bom-balloons","click",()=>{
    requireSheet();
    if(!draft.parts.length)throw Error("Belum ada part BOM.");
    commit("Balon BOM",()=>{sheet().balloons=true;});
  });
  on("joinery-detail","click",()=>{
    requireSheet();
    const item=board.marks.find(mark=>mark.viewport&&mark.source?.includes("/joint:")
      &&(!lastPart.length||lastPart.includes(mark.source.split("/")[0])));
    if(!item)throw Error("Pilih bagian dengan sambungan Joinery.");
    viewIndex=sheet().views.findIndex(v=>v.id===item.viewport);
    const p=G.mix(item.a,item.b,.5);
    commands.begin("DETAIL","0.5");
    commands.pick(G.sub(p,[4,4]));commands.pick(G.add(p,[4,4]));
  });
  function listTools() {
    const query=input("tool-filter").toLowerCase();
    $("tool-list").replaceChildren();
    for(const [id,[label]] of Object.entries(COMMON)) {
      const aliases = Object.keys(ALIASES).filter(name=>ALIASES[name]===id);
      if (![id,label,...aliases].some(text=>text.toLowerCase().includes(query))) continue;
      const button=document.createElement("button");button.type="button";
      const short=document.createElement("strong");short.textContent=id;
      button.setAttribute("aria-pressed",String(id===commands.active?.id));
      button.append(short,document.createTextNode(" "+label));
      button.addEventListener("click",()=>{
        $("tool-dialog").close();
        try {
          requireSheet();
          if (commands.active?.id===id) commands.cancel();
          else commands.begin(id);
        } catch(error) { note(error.message); }
      });
      $("tool-list").append(button);
    }
    if (!$("tool-list").childElementCount) {
      const empty = document.createElement("p");
      empty.textContent = "Perintah tidak ditemukan.";
      $("tool-list").append(empty);
    }
  }
  on("tool-filter","input",listTools);
  on("tool-list-button","click",()=>{setValue("tool-filter","");listTools();$("tool-dialog").showModal();});
  $("scale-preset").replaceChildren(
    ...D.DRAFT_SCALES.map(scale=>option(D.scaleText(scale),D.scaleText(scale))),
    option("Kustom…","custom")
  );
  on("scale-preset","change",()=>{
    const value=input("scale-preset");
    if (value==="custom") { $("scale").focus();$("scale").select();return; }
    setValue("scale",value);
    $("scale").dispatchEvent(new Event("change"));
  });
  function toggleExport() {
    const format=input("export-format");
    $("pdf-page").hidden=format!=="pdf";
    $("page-range").hidden=format!=="pdf"||input("range")!=="range";
    $("dxf-space").hidden=format!=="dxf";
    $("png-dpi").hidden=format!=="png";
  }
  on("export","click",()=>{
    requireSheet();
    const colorViews=sheet().views.some(view=>["shaded","hybrid"].includes(view.view.spec?.render));
    setValue("profile",colorViews ? "color" : draft.options.profile || "mono");
    setValue("range-first",1);setValue("range-last",draft.sheets.length);
    toggleExport();$("export-dialog").showModal();
  });
  on("export-format","change",toggleExport);on("range","change",toggleExport);
  on("export-form","submit",event=>{
    event.preventDefault();requireSheet();
    if(pending)throw Error("Tunggu job berjalan.");
    const format=input("export-format");
    const data={format,sheet:page,viewport:viewIndex,space:input("export-space"),dpi:Number(input("dpi"))};
    if(format==="pdf"&&input("range")==="all")data.range=[0,draft.sheets.length-1];
    if(format==="pdf"&&input("range")==="range") {
      data.range=[Number(input("range-first"))-1,Number(input("range-last"))-1];
      if(data.range[0]<0||data.range[0]>data.range[1]||data.range[1]>=draft.sheets.length)throw Error("Rentang lembar tidak valid.");
    }
    const document={...draft,options:{...draft.options,profile:input("profile")}};
    request("export",{options:data,document});
    $("export-dialog").close();
  });
  try { const theme=localStorage.getItem("ecodraft-theme");if(theme)document.documentElement.dataset.theme=theme; } catch {}
  render();
  if(window.sketchup?.ecodraft_request)request("ready");
  else note("Pratinjau panel · hubungkan dari SketchUp");
})();
