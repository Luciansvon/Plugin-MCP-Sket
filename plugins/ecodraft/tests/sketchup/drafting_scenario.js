(() => {
  if (window.ecodraftDraftingProbe || !window.EcoDraft || !window.sketchup?.ecodraft_drafting_probe) return;
  const root = document.getElementById("canvas-root");
  if (document.getElementById("empty").hidden === false) return;
  window.ecodraftDraftingProbe = true;
  const render = EcoCanvas.BoardCanvas.prototype.render;
  let board;
  EcoCanvas.BoardCanvas.prototype.render = function () {
    board = this;
    return render.call(this);
  };
  const frame = () => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
  const byId = id => document.getElementById(id);
  const button = command => document.querySelector(`.tool[data-cmd="${command}"]`);
  const entry = byId("command-input");
  const key = name => entry.dispatchEvent(new KeyboardEvent("keydown", {key:name,bubbles:true,cancelable:true}));
  const submit = value => { entry.value = value; key("Enter"); };
  const pointer = (kind, point) => {
    const [x,y] = board.screen(point);
    const box = root.getBoundingClientRect();
    root.dispatchEvent(new PointerEvent(kind, {clientX:x+box.left,clientY:y+box.top,button:0,pointerId:1,bubbles:true,cancelable:true}));
  };
  const click = point => { pointer("pointerdown",point); pointer("pointerup",point); };
  const check = (condition, message) => { if (!condition) throw Error(message); };
  const results = {ok:false, engine:navigator.userAgent};

  async function test() {
    byId("zoom-home").click();
    await frame();
    check(board?.sheet?.views?.length===1,"Expected one real SketchUp viewport.");
    const projected = EcoDocument.placedView(board.sheet.views[0]);
    const width = projected.find(mark => mark.kind==="line" && Math.abs(EcoGeometry.dist(mark.a,mark.b)-120)<1e-4);
    check(width, "Expected 600 mm edge at 1:5.");
    button("DI").click();
    click(width.a);
    pointer("pointermove",width.b);
    await frame();
    results.measure_preview = byId("coordinate").textContent;
    check(results.measure_preview.includes("600,0 mm"), results.measure_preview);
    click(width.b);
    results.measure_model = byId("measurement-readout").textContent;
    check(results.measure_model.includes("600,0 mm") && !byId("measurement-readout").hidden, results.measure_model);
    key("Escape");

    button("DLI").click();
    click(width.a);
    click(width.b);
    click(EcoGeometry.add(EcoGeometry.mix(width.a,width.b,.5),[0,10]));
    results.dimension = board.sheet.annotations.filter(mark=>mark.kind==="text").map(mark=>mark.text);
    check(results.dimension.includes("600,0"), results.dimension.join(", "));
    key("Escape");

    for (const [a,b] of [["35,230","160,230"],["70,220","70,245"],["125,220","125,245"]]) {
      submit("L"); submit(a); submit(b); key("Escape");
    }
    button("TR").click();
    pointer("pointermove",[95,230]);
    await frame();
    check(board.preview.some(mark=>mark.kind==="line"), "Trim preview missing.");
    click([95,230]);
    results.trim = board.sheet.marks.filter(mark=>mark.kind==="line" && mark.a[1]===230 && mark.b[1]===230)
      .map(mark=>[mark.a[0],mark.b[0]]).sort((a,b)=>a[0]-b[0]);
    check(JSON.stringify(results.trim)==="[[35,70],[125,160]]", JSON.stringify(results.trim));
    key("Escape");

    button("T").click();
    click([30,270]);
    check(document.activeElement===entry, "Text entry did not receive focus.");
    submit("Panel uji 600");
    results.text = board.sheet.marks.filter(mark=>mark.kind==="text").map(mark=>mark.text);
    check(results.text.includes("Panel uji 600"), "Text was not placed.");
    check(button("T").getAttribute("aria-pressed")==="true", "Text tool did not repeat.");
    key("Escape");
    results.ok = true;
    results.document = board.doc;
  }

  test().catch(error => { results.error = error.message; }).finally(() => {
    EcoCanvas.BoardCanvas.prototype.render = render;
    sketchup.ecodraft_drafting_probe(JSON.stringify(results));
  });
})();
