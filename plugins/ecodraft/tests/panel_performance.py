"""Profile EcoDraft with a dense Hybrid viewport using the real panel event handlers."""
import argparse
import json
from pathlib import Path

from playwright.sync_api import sync_playwright

from panel_smoke import ROOT, browser_path, fallback_document


WORKLOAD = """
async ({ fixture, rows, cols, mixedColors }) => {
  const G = window.EcoGeometry;
  const B = window.EcoCanvas.BoardCanvas.prototype;
  const originalRender = B.render, originalData = B.data;
  const root = document.getElementById("canvas-root");
  const doc = fixture;
  const view = doc.sheets[0].views[0];
  const scene = view.view;
  let renderTimes = [], dataTimes = [], baseClears = 0;
  let benchBoard;
  B.render = function (...args) {
    const t = performance.now();
    try { return originalRender.apply(this, args); }
    finally { renderTimes.push(performance.now()-t); }
  };
  B.data = function (...args) {
    benchBoard = this;
    const t = performance.now();
    try { return originalData.apply(this,args); }
    finally { dataTimes.push(performance.now()-t); }
  };
  const paper = document.getElementById("paper-canvas").getContext("2d");
  const clear = paper.clearRect.bind(paper);
  paper.clearRect = (...args) => { baseClears++; clear(...args); };

  doc.model_key = "dense-hybrid";
  doc.parts = Array.from({length:80},(_,i)=>({
    id:"part"+i, label:"Panel "+(i+1), dimensions:[600,380,18], count:1
  }));
  view.scale = .15;
  view.at = [38,40];
  scene.bounds = [0,0,cols*20,rows*16];
  scene.spec = { kind:"top", render:"hybrid" };
  const fills = [], lines = [], curves = [];
  for (let y=0;y<rows;y++) {
    for (let x=0;x<cols;x++) {
      const n=y*cols+x, part="part"+(n%80);
      const a=[x*20,y*16], b=[a[0]+18,a[1]], c=[b[0],b[1]+14], d=[a[0],a[1]+14];
      const material = mixedColors ? (x + y * 3) % 4 : Math.floor(y / 6) % 4;
      const color = [[201,174,128],[148,172,158],[191,160,135],[216,195,165]][material];
      fills.push({...G.path([a,b,c],true,"02_VISIBLE"),fill:true,color,source:part},
        {...G.path([a,c,d],true,"02_VISIBLE"),fill:true,color,source:part});
      for (const [i,[p,q]] of [[a,b],[b,c],[c,d],[d,a]].entries()) {
        lines.push({...G.line(p,q,"02_VISIBLE"),source:part+"/"+n+"-"+i});
      }
      if (n%21===0) curves.push({...G.arc([a[0]+9,a[1]+7],2,0,G.TAU,"02_VISIBLE"),source:part+"/hole"+n});
    }
  }
  scene.marks = fills.concat(lines,curves);
  const raf = () => new Promise(resolve=>requestAnimationFrame(resolve));
  const settle = async () => { await raf(); await raf(); };
  await settle();
  renderTimes=[];
  EcoDraft.receive({type:"document",document:doc});
  await settle();
  const load = dataTimes[0], firstDraw = Math.max(...renderTimes);
  const box = root.getBoundingClientRect();
  const percentile = (series,p) => {
    const ordered=[...series].sort((a,b)=>a-b);
    return +(ordered[Math.max(0,Math.ceil(ordered.length*p)-1)] || 0).toFixed(2);
  };
  const stats = (events, frames) => ({
    samples:events.length,p95_event_ms:percentile(events,.95),
    p95_frame_ms:percentile(frames,.95),p95_render_ms:percentile(renderTimes,.95),
    max_data_ms:percentile(dataTimes,1),scene_clears:baseClears
  });
  const action = async (count, run) => {
    await settle();
    renderTimes=[]; dataTimes=[]; baseClears=0;
    let prev=await raf();
    const events=[], frames=[];
    for (let i=0;i<count;i++) {
      const t=performance.now();
      run(i);
      events.push(performance.now()-t);
      const time=await raf();
      frames.push(time-prev); prev=time;
    }
    return stats(events,frames);
  };
  const pointer = (i)=>root.dispatchEvent(new PointerEvent("pointermove",{
    bubbles:true,clientX:box.left + box.width*(.33+(i%9)*.032),clientY:box.top + box.height*(.38+(i%8)*.041)
  }));
  const wheel = i=>root.dispatchEvent(new WheelEvent("wheel",{
    deltaY:i%2?30:-30,clientX:box.left + box.width/2,clientY:box.top + box.height/2,bubbles:true,cancelable:true
  }));
  const entry=document.getElementById("command-input");
  const command=value=>{
    entry.value=value;
    entry.dispatchEvent(new KeyboardEvent("keydown",{key:"Enter",bubbles:true,cancelable:true}));
  };
  const hover=await action(36,pointer);
  const zoom=await action(26,wheel);
  root.dispatchEvent(new PointerEvent("pointerdown",{
    bubbles:true,button:1,clientX:box.left+box.width/2,clientY:box.top+box.height/2,pointerId:1
  }));
  const pan=await action(24,i=>root.dispatchEvent(new PointerEvent("pointermove",{
    bubbles:true,button:1,clientX:box.left+box.width/2+((i%2)?8:-8),clientY:box.top+box.height/2+((i%4<2)?5:-5),pointerId:1
  })));
  root.dispatchEvent(new PointerEvent("pointerup",{
    bubbles:true,button:1,clientX:box.left+box.width/2,clientY:box.top+box.height/2,pointerId:1
  }));
  command("L");
  command("14,16");
  const linePreview=await action(36,pointer);
  command("24,16");
  const edit=await action(8,i=>{
    command("L");
    command("14,"+(20+i));
    command("24,"+(20+i));
  });
  const esc=await action(6,()=>{
    root.focus();
    root.dispatchEvent(new KeyboardEvent("keydown",{key:"Escape",bubbles:true,cancelable:true}));
  });
  const dimensions=await action(10,i=>{
    command("DLI");
    command("28,"+(210+i*4));
    command("128,"+(210+i*4));
    command("75,"+(213+i*4));
  });
  EcoDraft.receive({type:"context",model_key:doc.model_key,parts:doc.parts.map(part=>part.id)});
  const selectionHover=await action(36,pointer);
  const sceneSwitch=await action(6,i=>{
    const nextDoc=structuredClone(benchBoard.doc);
    const v=nextDoc.sheets[0].views[0];
    v.source_scene="scene:"+((i%2)+1);
    v.view={...v.view,kind:"scene",title:"Scene "+((i%2)+1),spec:{kind:"scene",scene_id:v.source_scene,render:"hybrid"}};
    EcoDraft.receive({type:"document",document:nextDoc});
  });
  return {
    lines:lines.length, faces:fills.length, curves:curves.length,
    load_data_ms:+(load||0).toFixed(2),
    first_draw_ms:+firstDraw.toFixed(2),
    gpu_canvas:document.getElementById("gpu-canvas")?.hidden === false,
    hover,zoom,pan,line_preview:linePreview,edit,esc,dimensions,selected_hover:selectionHover,scene_switch:sceneSwitch,
    final_marks:benchBoard.sheet.marks.length, measurements:benchBoard.sheet.annotations
      .filter(mark=>mark.kind==="text").map(mark=>mark.text)
  };
}
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--rows", type=int, default=60)
    parser.add_argument("--cols", type=int, default=85)
    parser.add_argument("--cpu", action="store_true")
    parser.add_argument("--mixed-colors", action="store_true", help="Change material color on adjacent parts")
    parser.add_argument("--panel", type=Path, default=ROOT / "src" / "ecodraft" / "ui" / "index.html")
    args = parser.parse_args()
    runtime = browser_path()
    with sync_playwright() as playwright:
        flags = ["--enable-unsafe-swiftshader"]
        if args.cpu:
            flags.append("--disable-webgl")
        browser = playwright.chromium.launch(executable_path=runtime, headless=True, args=flags)
        page = browser.new_page(viewport={"width":1280,"height":800}, device_scale_factor=1)
        errors = []
        page.on("pageerror", lambda error: errors.append(str(error)))
        page.goto(args.panel.resolve().as_uri())
        record = page.evaluate(WORKLOAD, {"fixture":fallback_document(),"rows":args.rows,"cols":args.cols,"mixedColors":args.mixed_colors})
        record["browser"] = browser.version
        record["mode"] = "no WebGL" if args.cpu else "headless WebGL allowed"
        record["material_pattern"] = "mixed" if args.mixed_colors else "bands"
        record["errors"] = errors
        browser.close()
    assert record["final_marks"] == 9 and record["measurements"] == ["100,0"] * 10 and not errors, record
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(record, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(record))


if __name__ == "__main__":
    main()
