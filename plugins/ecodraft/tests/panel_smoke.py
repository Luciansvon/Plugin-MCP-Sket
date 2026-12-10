
"""Exercise the packaged panel UI against the same callback envelope used by SketchUp."""
import argparse
import json
import os
from pathlib import Path
from tempfile import TemporaryDirectory

from playwright.sync_api import sync_playwright

from artifact_smoke import fixture

ROOT = Path(__file__).resolve().parents[1]


def fallback_document():
    model = fixture()
    view = {
        "kind": "top", "title": "Atas", "bounds": [0, 0, 600, 300], "spec": {"kind": "top"},
        "marks": [
            {"layer": "02_VISIBLE", "kind": "line", "a": segment["a"][:2], "b": segment["b"][:2], "source": "1/" + segment["id"], "measure": {"kind": "line", "ends": [segment["a"], segment["b"]]}}
            for segment in model["segments"][:4]
        ],
    }
    view["marks"].append({"layer": "02_VISIBLE", "kind": "arc", "c": [105, 82], "r": 20, "start": 0, "sweep": 6.283185307179586, "source": "1/bore"})
    view["marks"].append({"layer": "04_CENTER", "kind": "line", "a": [85, 82], "b": [125, 82], "source": "1/joint:bore"})
    return {
        "schema_version": 1, "model_key": model["model_key"], "project": model["name"],
        "options": {"paper": "A3", "projection": "third", "preset": "furniture", "profile": "mono", "revision": "A"},
        "parts": model["parts"], "warnings": [],
        "scenes": [
            {"id": "scene:1", "name": "Tampak Utama", "camera": {"direction": [0, 0, 1], "up": [0, 1, 0], "perspective": False}},
            {"id": "scene:active", "name": "Tampak terakhir", "camera": {"direction": [1, -1, 1], "up": [0, 0, 1], "perspective": False}},
        ],
        "sheets": [{
            "id": "sheet-1", "title": "Tampak furnitur", "width": 420, "height": 297, "master": True, "bom": False,
            "views": [{"id": "view-1", "at": [75, 100], "scale": 0.1, "locked": True, "view": view}],
        }],
    }


def command_value(value):
    """Old scripts pass bare codes; the patched command bar needs a / prefix."""
    if value.startswith(("/", "@", "+", ".", "-", "(")) or value[:1].isdigit():
        return value
    return "/" + value


def browser_path():
    for path in (
        Path(r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"),
        Path(r"C:\Program Files\Google\Chrome\Application\chrome.exe"),
        Path(r"C:\Program Files\Microsoft\Edge\Application\msedge.exe"),
    ):
        if path.is_file():
            return path
    return None


def exercise(page, scene, output, model_document=None, *, panel=ROOT / "src/ecodraft/ui/index.html"):
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.add_init_script("localStorage.setItem('ecodraft-lang', 'id');")
    page.add_init_script("window.fixture = " + json.dumps(scene))
    if model_document:
        page.add_init_script("window.modelDocument = " + json.dumps(model_document))
    page.add_init_script("""
      window.requests = [];
      window.sketchup = {ecodraft_request(raw) {
        const incoming = JSON.parse(raw);
        window.requests.push(incoming);
        const emit = payload => setTimeout(() => window.EcoDraft.receive(payload), 0);
        if (incoming.action === "ready") {
          emit({type:"ready", model_key:fixture.model_key, backend:{available:true}});
        }
        if (incoming.action === "sync") {
          if (window.failNextSync) {
            window.failNextSync = false;
            emit({type:"error",message:"Pilih komponen di SketchUp."});
            return;
          }
          const document = structuredClone(fixture);
          const projected = document.sheets[0].views[0].view;
          const requestedView = incoming.options.views?.[0];
          const mode = requestedView?.render;
          if (requestedView?.kind) {
            projected.kind = requestedView.kind;
            if (requestedView.scene_name) projected.title = requestedView.scene_name;
            projected.spec = requestedView;
          }
          if (requestedView?.scene_id) {
            document.sheets[0].views[0].source_scene = requestedView.scene_id;
          }
          if (mode) {
            projected.spec = incoming.options.views[0];
            if (mode === "shaded") projected.snap_marks = projected.marks.splice(0);
            if (mode !== "vector") projected.marks.unshift({
              layer:"02_VISIBLE",kind:"path",closed:true,fill:true,color:[173,91,38],source:"1",
              points:[[0,0],[600,0],[600,300],[0,300]]
            });
          }
          if (window.holdSync) window.syncResult = document;
          else emit({type:"document",document});
        }
        if (incoming.action === "save") {
          window.saved = incoming.document;
          emit({type:"saved",path:"fixture.ecodraft"});
        }
        if (incoming.action === "open") {
          emit({type:"document",document:structuredClone(window.saved || fixture),path:"fixture.ecodraft"});
        }
        if (incoming.action === "export") {
          emit({type:"exported",path:"fixture."+incoming.options.format});
        }
      }};
    """)
    page.goto(panel.resolve().as_uri())
    page.wait_for_function("document.getElementById('state').textContent === 'SketchUp terhubung'")
    for width, height in ((1220, 790), (670, 480)):
        page.set_viewport_size({"width": width, "height": height})
        assert page.locator("#empty #sync").is_visible()
        assert page.get_by_role("button", name="Sync 3D", exact=True).count() == 1
        assert not page.locator(".inspector").is_visible()
        page.screenshot(path=output / f"opening-{width}x{height}.png")
    page.locator("#scope").select_option("selection")
    page.evaluate("window.failNextSync = true")
    page.locator("#sync").click()
    page.wait_for_function("['Pilih komponen di SketchUp.','Select a component in SketchUp.'].includes(document.getElementById('empty-status').textContent)")
    assert page.locator("#sync").is_enabled()
    assert page.locator("#scope").input_value() == "selection"
    page.screenshot(path=output / "sync-error-670x480.png")
    page.set_viewport_size({"width": 1280, "height": 800})
    page.locator("#canvas-root").click(button="right", position={"x":35,"y":90})
    page.get_by_role("menuitem", name="Sync 3D").wait_for(timeout=2000)
    page.keyboard.press("Escape")
    page.get_by_role("button", name="Sync 3D", exact=True).click()
    page.wait_for_function("document.getElementById('empty').hidden")
    assert page.locator("#top-actions #sync").is_visible()
    assert page.locator("#scope").input_value() == "selection"
    assert page.locator(".inspector").is_visible()
    print("ECODRAFT_OPENING_OK one Sync 3D at 1220x790 and 670x480, retry preserves scope, then editor opens")
    assert page.locator("#project-name").text_content() == scene["project"]
    assert page.get_by_role("tab", name="01  Tampak furnitur").count() == 1
    geometry = page.locator("#canvas-root").bounding_box()
    assert geometry["width"] > 580 and geometry["height"] > 500, geometry
    exercise_inspector_scroll(page, output)
    page.screenshot(path=output / "panel-light.png")
    page.get_by_role("button", name="Ganti tema").click()
    assert page.locator("html").get_attribute("data-theme") == "dark"
    page.screenshot(path=output / "panel-dark.png")
    page.get_by_role("button", name="Ganti tema").click()

    entry = page.locator("#command-input")

    def command(value):
        entry.fill(command_value(value))
        entry.press("Enter")

    for value in ("L", "40,50", "@100,0", "C 3P", "44,65", "64,65", "54,75",
                  "A", "70,65", "80,75", "90,65", "DLI", "40,50", "140,50", "90,40",
                  "REVCLOUD A", "33,55", "71,82", "AUTO"):
        command(value)
    page.keyboard.press("Control+s")
    page.wait_for_function("window.saved?.sheets[0].dimensions.length > 1")
    current = page.evaluate("window.saved.sheets[0]")
    assert current["marks"][0]["a"] == [40, 50] and current["marks"][0]["b"] == [140, 50], current["marks"][:1]
    assert any(item["kind"] == "arc" and abs(item["r"]-10)<1e-6 for item in current["marks"]), current["marks"]
    assert len(current["annotations"]) > 8
    count = len(current["dimensions"])
    page.get_by_role("button", name="Undo", exact=True).click()
    page.keyboard.press("Control+s")
    assert len(page.evaluate("window.saved.sheets[0].dimensions")) < count
    page.get_by_role("button", name="Redo", exact=True).click()
    page.keyboard.press("Control+s")
    assert len(page.evaluate("window.saved.sheets[0].dimensions")) == count

    page.locator("#open").click()
    page.wait_for_function("document.getElementById('state').textContent.includes('Dibuka')")
    page.locator("#sheet-add").click()
    assert page.locator("#sheet-tabs .sheet-tab").count() == len(scene["sheets"]) + 1
    page.locator("#sheet-tabs .sheet-tab").first.click()
    page.get_by_role("tab", name="BOM", exact=True).click()
    page.locator("#bom-visible").check()
    assert "Panel samping" in page.locator("#parts").inner_text()
    page.locator("#bom-balloons").click()
    page.get_by_role("tab", name="Layer", exact=True).click()
    page.get_by_label("Tampilkan 02_VISIBLE", exact=True).uncheck()
    page.get_by_label("Tampilkan 02_VISIBLE", exact=True).check()
    page.locator("#export").click()
    page.get_by_label("Format", exact=True).select_option("dxf")
    page.get_by_role("button", name="Pilih lokasi ekspor").click()
    page.wait_for_function("window.requests.some(r => r.action==='export' && r.options.format==='dxf')")
    export = page.evaluate("window.requests.find(r=>r.action==='export')")
    assert export["options"]["space"] == "model" and export["document"]["sheets"][0]["bom"]

    page.set_viewport_size({"width": 690, "height": 688})
    assert page.evaluate("document.documentElement.scrollWidth === innerWidth")
    page.screenshot(path=output / "panel-compact.png")
    assert not errors, errors
    exercise_usability(page, output)
    exercise_sync_targets(page)
    latency = page.evaluate("""
      () => {
        const G = window.EcoGeometry;
        const data = Array.from({length:51000}, (_, i) => {
          const x=(i % 255)*4, y=Math.floor(i / 255)*4;
          return {...G.line([x,y],[x+2,y+1],'02_VISIBLE'),source:String(i)};
        });
        const t0=performance.now();
        const index=new G.RTree(data);
        const build=performance.now()-t0;
        const modes = new Set(["end","mid","center","intersection","node","nearest"]);
        const samples=[];
        let matches=0;
        for(let i=0;i<1800;i++){
          const indexToFind=(i*137)%data.length;
          const p=data[indexToFind].a;
          const start=performance.now(), match=G.snap(index,p,.3,modes);
          if(i>=200) samples.push(performance.now()-start);
          if(match?.item?.source===String(indexToFind))matches++;
        }
        samples.sort((a,b)=>a-b);
        return {segments:data.length, build_ms:build, p95_ms:samples[Math.floor(samples.length*.95)], matches};
      }
    """)
    assert latency["matches"] == 1800, latency
    page.set_viewport_size({"width": 1280, "height": 800})
    frames = page.evaluate("""
      async () => {
        const doc = structuredClone(fixture);
        doc.model_key = "benchmark:51000";
        doc.sheets.splice(1);
        const view = doc.sheets[0].views[0];
        view.scale=.2; view.at=[50,46]; view.view.bounds=[0,0,1022,798];
        view.view.marks=Array.from({length:51000},(_,i)=>{
          const x=(i%255)*4,y=Math.floor(i/255)*4;
          return {kind:"line",layer:"02_VISIBLE",a:[x,y],b:[x+2,y+1],source:"1/"+i};
        });
        window.EcoDraft.receive({type:"document",document:doc});
        const root=document.getElementById("canvas-root");
        const position=root.getBoundingClientRect();
        const frames=[];
        for(let i=0;i<105;i++){
          await new Promise(resolve=>requestAnimationFrame(t=>{frames.push(t);resolve();}));
          root.dispatchEvent(new WheelEvent("wheel",{
            deltaY:i%2?14:-14,clientX:position.x+position.width/2,clientY:position.y+position.height/2,
            bubbles:true,cancelable:true
          }));
        }
        const intervals=frames.slice(12).map((value,i)=>value-frames[i+11]).sort((a,b)=>a-b);
        const mean=intervals.reduce((sum,value)=>sum+value,0)/intervals.length;
        return {
          segments:51000, samples:intervals.length, mean_fps:1000/mean,p95_frame_ms:intervals[Math.floor(intervals.length*.95)],
          webgl:document.getElementById("gpu-canvas")?.hidden === false, frame_times_ms:intervals
        };
      }
    """)
    assert frames["samples"] == 93, frames
    exercise_dense_layer_style(page)
    assert not errors, errors
    print("ECODRAFT_PANEL_OK commands, dimension, undo/redo, reopen, sheets, BOM, layer, DXF, dark and compact")
    print(json.dumps({"osnap_synthetic": latency, "headless_canvas": {k:v for k,v in frames.items() if k != "frame_times_ms"}}))
    metrics = {"osnap_synthetic": latency, "headless_canvas": frames, "browser": page.context.browser.version, "sampling": "Chromium headless"}
    (output / "panel-benchmark.json").write_text(json.dumps(metrics,indent=2)+"\n",encoding="utf-8")


def exercise_dense_layer_style(page):
    style = page.evaluate("""
      async () => {
        const doc=structuredClone(fixture);
        doc.options.profile="color";
        doc.sheets.splice(1);
        const target=doc.sheets[0];
        target.layers={"02_VISIBLE":{color:"#c52011",weight:1.2,dash:[2,1]}};
        const view=target.views[0];
        view.scale=.2;
        view.view.marks=Array.from({length:13000},(_,i)=>{
          const x=(i%140)*5, y=Math.floor(i/140)*4;
          return {kind:"line",layer:"02_VISIBLE",a:[x,y],b:[x+5,y],source:"1/"+i};
        });
        const ctx=document.getElementById("paper-canvas").getContext("2d");
        const stroke=ctx.stroke;
        let dashed=0;
        ctx.stroke=function (...args) {
          if (this.strokeStyle==="#c52011" && Math.abs(this.lineWidth-1.2)<1e-5 && this.getLineDash().join(",")==="2,1") dashed++;
          return stroke.apply(this,args);
        };
        try {
          EcoDraft.receive({type:"document",document:doc});
          await new Promise(resolve=>requestAnimationFrame(resolve));
          return dashed;
        } finally {
          ctx.stroke=stroke;
        }
      }
    """)
    assert style > 0, style
    print("ECODRAFT_DENSE_STYLE_OK 13000 visible outlines use the configured dash, color and width")


def exercise_sync_targets(page):
    page.set_viewport_size({"width": 1280, "height": 800})
    result = page.evaluate("""
      async () => {
        const doc=structuredClone(fixture);
        const first=doc.sheets[0];
        const other=structuredClone(first);
        first.views.push({...first.views[0],id:"survivor",view:{...first.views[0].view,title:"Pertahankan"}});
        other.id="other";
        doc.sheets.push(other);
        EcoDraft.receive({type:"document",document:doc});
        const click=id=>document.getElementById(id).click();
        window.holdSync=true;
        try {
          click("view-update");
          click("view-remove");
          EcoDraft.receive({type:"document",document:window.syncResult});
          click("save");
          const afterRemove=saved.sheets[0].views.map(v=>[v.id,v.view.title]);
          click("view-add");
          click("sheet-next");
          click("save");
          await new Promise(resolve=>setTimeout(resolve,25));
          const pendingAfterSave=!document.getElementById("cancel").hidden;
          document.querySelector("#sheet-tabs .sheet-tab").click();
          EcoDraft.receive({type:"document",document:window.syncResult});
          click("save");
          return {afterRemove,pendingAfterSave,views:saved.sheets.map(s=>[s.id,s.views.length]),
                  active:document.querySelector("#sheet-tabs [aria-selected=true]").textContent};
        } finally {
          window.holdSync=false;
        }
      }
    """)
    assert result["afterRemove"] == [["survivor", "Pertahankan"]], result
    assert result["pendingAfterSave"] and result["views"] == [["other", 1], [page.evaluate("fixture.sheets[0].id"), 2]], result
    assert result["active"].startswith("01 "), result
    print("ECODRAFT_SYNC_TARGETS_OK removed view stays deleted, Save keeps pending job, append follows reordered sheet")


def exercise_inspector_scroll(page, output):
    size = page.viewport_size
    panel = page.locator(".inspector-scroll")
    for width, height in ((1535, 785), (690, 500)):
        page.set_viewport_size({"width": width, "height": height})
        page.evaluate("() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))")
        if width < 960:
            # Adaptive chrome hides the inspector here; reopen it via its button.
            page.evaluate("document.getElementById('btnExpandInspector').click()")
        page.locator('.insp-tab[data-tab="sheet"]').click()
        page.evaluate("document.querySelectorAll('#tab-sheet details').forEach(d => d.open = true)")
        dimensions = panel.evaluate("el => ({height:el.clientHeight, content:el.scrollHeight, bottom:el.getBoundingClientRect().bottom})")
        assert dimensions["content"] > dimensions["height"], dimensions
        assert dimensions["bottom"] < height, dimensions
        top = page.locator(".inspector-heading").bounding_box()["y"]
        box = panel.bounding_box()
        page.mouse.move(box["x"]+box["width"]/2, box["y"]+48)
        page.mouse.wheel(0, 1600)
        page.wait_for_function("document.querySelector('.inspector-scroll').scrollTop > 0", timeout=1800)
        assert page.locator(".inspector-heading").bounding_box()["y"] == top
        assert page.locator("#zoom-caption").text_content() == "100%"
        assert page.locator("#block-edit").evaluate("el => el.getBoundingClientRect().bottom <= document.querySelector('.inspector-scroll').getBoundingClientRect().bottom")
        page.screenshot(path=output / f"inspector-scroll-{width}.png")
        panel.focus()
        page.keyboard.press("Home")
        page.wait_for_function("document.querySelector('.inspector-scroll').scrollTop === 0", timeout=1800)
    page.evaluate("document.querySelectorAll('#tab-sheet details').forEach((d, i) => d.open = i < 2)")
    page.set_viewport_size(size)
    print("ECODRAFT_SCROLL_OK wheel and keyboard in Inspector at 1535x785 and 690x500")


def exercise_usability(page, output):
    page.set_viewport_size({"width": 1280, "height": 800})
    page.evaluate("EcoDraft.receive({type:'document',document:structuredClone(fixture)})")
    page.locator("#zoom-home").click()
    page.keyboard.press("/")
    page.keyboard.type("di")
    entry = page.locator("#command-input")
    suggestions = page.locator("#command-suggestions")
    suggestions.wait_for(state="visible")
    assert "DI" in suggestions.text_content()
    page.screenshot(path=output / "command-suggestions.png")
    entry.press("ArrowDown")
    assert entry.get_attribute("aria-activedescendant")
    entry.press("ArrowUp")
    entry.press("Tab")
    assert entry.input_value() == "/DI"
    entry.press("Escape")

    def command(value):
        entry.fill(command_value(value))
        entry.press("Enter")

    def saved_sheet():
        previous = page.evaluate("requests.filter(value=>value.action==='save').length")
        page.locator("#save").click()
        page.wait_for_function("n => requests.filter(value=>value.action==='save').length > n", arg=previous)
        return page.evaluate("window.saved.sheets[0]")

    def paper(point):
        box = page.locator("#canvas-root").bounding_box()
        zoom = min((box["width"] - 28) / 420, (box["height"] - 32) / 297)
        return (box["x"] + (box["width"] - 420 * zoom) / 2 + point[0] * zoom,
                box["y"] + (box["height"] + 297 * zoom) / 2 - point[1] * zoom)

    line_tool = page.locator("#rtab-beranda [data-cmd=L]")
    line_tool.click()
    for coordinate in ("40,180", "140,180", "40,200", "140,200"):
        command(coordinate)
    assert line_tool.get_attribute("aria-pressed") == "true"
    entry.press("Escape")
    assert page.locator("#select-tool").get_attribute("aria-pressed") == "true"
    reference_ids = [mark["id"] for mark in saved_sheet()["marks"]]
    assert len(reference_ids) == 2

    dim_tool = page.locator("#rtab-beranda [data-cmd=DLI]")
    dim_tool.click()
    for point in ((40,180),(140,180),(90,166),(40,200),(140,200),(90,215)):
        page.mouse.click(*paper(point))
    state = saved_sheet()
    assert [item["text"] for item in state["annotations"] if item["kind"]=="text"] == ["100,0", "100,0"], state["annotations"]
    assert dim_tool.get_attribute("aria-pressed") == "true"
    page.keyboard.press("Escape")

    entry.fill("/mo")
    suggestions.get_by_role("option", name="/M Move / Geser MOVE").click()
    assert page.locator("#rtab-beranda [data-cmd=M]").get_attribute("aria-pressed") == "true"
    page.mouse.move(*paper((40, 180)))
    page.mouse.down()
    page.mouse.move(*paper((62, 165)), steps=8)
    assert "ΔX" in page.locator("#coordinate").text_content()
    page.screenshot(path=output / "move-preview.png")
    page.mouse.up()
    moved = saved_sheet()
    first = next(mark for mark in moved["marks"] if mark["id"] == reference_ids[0])
    assert abs(first["a"][0] - 62) < .5 and abs(first["a"][1] - 165) < .5, first
    assert moved["dimensions"][0]["refs"][0]["point"] == first["a"]
    assert page.locator("#rtab-beranda [data-cmd=M]").get_attribute("aria-pressed") == "true"
    page.keyboard.press("Escape")
    page.locator("#undo").click()
    assert [mark["a"] for mark in saved_sheet()["marks"]] == [[40,180],[40,200]]

    picker = page.locator("#viewport-render")
    for mode in ("shaded", "hybrid", "vector"):
        picker.select_option(mode)
        page.wait_for_function("mode => requests.some(r=>r.options?.views?.[0]?.render===mode) && !document.getElementById('sync').disabled", arg=mode)
        active = saved_sheet()["views"][0]
        assert active["view"]["spec"]["render"] == mode and active["view"]["spec"]["kind"] == "top"
        assert active["at"] == [75,100] and active["scale"] == .1
        if mode == "vector":
            continue
        x, y = paper((106, 116))
        def color():
            return page.evaluate("""async ([x,y]) => {
              await new Promise(requestAnimationFrame);
              const canvas = document.getElementById("paper-canvas"), rect = canvas.getBoundingClientRect();
              return [...canvas.getContext("2d").getImageData((x-rect.x)*devicePixelRatio,(y-rect.y)*devicePixelRatio,1,1).data].slice(0,3);
            }""", [x,y])
        assert color() == [173,91,38]
        page.evaluate("EcoDraft.receive({type:'context',model_key:fixture.model_key,parts:['1']})")
        assert color() == [173,91,38]
        page.screenshot(path=output / f"render-{mode}.png")
        page.locator("#export").click()
        assert page.locator("#profile").input_value() == "color"
        page.keyboard.press("Escape")
    exercise_context_menu(page, output, paper, saved_sheet, command)
    exercise_dimension_tools(page, output, paper, saved_sheet, command)
    exercise_layout_adaptations(page, output, paper, saved_sheet, command)
    exercise_v030_fixes(page, output, paper, saved_sheet)
    exercise_v031_fixes(page, output, paper, saved_sheet)
    print("ECODRAFT_USABILITY_OK live suggestions, two lines and dimensions, Move preview/Undo/anchors, three viewport modes and preserved canvas RGB")


def exercise_layout_adaptations(page, output, paper, saved_sheet, command):
    doc_1_5 = json.loads(json.dumps(fallback_document()))
    vp = doc_1_5["sheets"][0]["views"][0]
    vp["at"] = [40, 90]
    vp["scale"] = 0.2
    vp["locked"] = True
    page.set_viewport_size({"width": 1220, "height": 790})
    page.keyboard.press("Escape")
    page.evaluate("doc => EcoDraft.receive({type:'document',document:doc})", doc_1_5)
    page.locator("#zoom-home").click()
    page.locator('[data-tab="sheet"]').click()

    # 1. Scene selection, camera override indicator, and Reset ke Scene.
    page.locator("#view-scene").select_option("scene:1")
    page.wait_for_function("() => !document.getElementById('sync').disabled && document.getElementById('view-scene').value === 'scene:1'")
    assert saved_sheet()["views"][0]["source_scene"] == "scene:1"
    assert not page.locator("#view-scene-override").is_visible()
    page.locator("#view-kind").select_option("iso")
    page.locator("#view-update").click()
    page.wait_for_function("() => !document.getElementById('sync').disabled && !document.getElementById('view-scene-override').hidden")
    assert saved_sheet()["views"][0]["camera_override"] is True
    page.screenshot(path=output / "layout-scene-override.png")
    page.locator("#view-scene-reset").click()
    page.wait_for_function("() => !document.getElementById('sync').disabled && document.getElementById('view-scene-override').hidden")
    assert saved_sheet()["views"][0]["camera_override"] is False

    # 2. Locked 1:5 viewport frame grip resize (120 mm -> 150 mm frame, scale stays 0.2 and panel stays 120 mm).
    page.mouse.click(*paper((100, 120)))
    page.mouse.move(*paper((160, 120)))
    page.mouse.down()
    page.mouse.move(*paper((190, 120)), steps=6)
    page.mouse.up()
    resized = saved_sheet()["views"][0]
    assert resized["scale"] == 0.2 and resized["crop"] is not None, resized
    frame_w = (resized["crop"][2] - resized["crop"][0]) * resized["scale"]
    assert abs(frame_w - 150) < 2.5, frame_w
    assert page.locator("#view-frame-reset").is_visible()
    page.screenshot(path=output / "layout-locked-resize.png")
    page.locator("#view-frame-reset").click()
    assert saved_sheet()["views"][0].get("crop") is None

    # 3. Detached dimension + Sambungkan ulang button.
    page.locator("#rtab-beranda [data-cmd=DLI]").click()
    for pt in ((40, 90), (160, 90), (100, 72)):
        page.mouse.click(*paper(pt))
    page.keyboard.press("Escape")
    assert [m["text"] for m in saved_sheet()["annotations"] if m["kind"] == "text"] == ["600,0"]
    page.evaluate("""
      () => {
        const next = structuredClone(saved);
        next.sheets[0].views[0].view.marks = next.sheets[0].views[0].view.marks.filter(
          m => !["1/1", "1/2", "1/4"].includes(m.source)
        );
        EcoDraft.receive({ type: "document", document: next });
      }
    """)
    page.locator('[data-tab="properti"]').click()
    page.evaluate("window.EcoDraft.selectDimension()")
    page.locator("#selection-reconnect").wait_for(state="visible", timeout=2000)
    assert "tautan lepas" in page.locator("#selection-label").text_content()
    page.screenshot(path=output / "layout-reconnect.png")
    page.locator("#selection-reconnect").click()
    for pt in ((40, 150), (160, 150)):
        page.mouse.click(*paper(pt))
    reconnected = saved_sheet()
    dims = reconnected["dimensions"][0]["refs"]
    assert all(ref["status"] == "Bound" for ref in dims[:-1]), dims
    assert [m["text"] for m in reconnected["annotations"] if m["kind"] == "text"] == ["600,0"], reconnected["annotations"]

    # Verify responsive layout at 670x480 with new controls.
    page.set_viewport_size({"width": 670, "height": 480})
    assert page.evaluate("document.documentElement.scrollWidth === innerWidth")
    page.screenshot(path=output / "layout-670x480.png")
    page.set_viewport_size({"width": 1220, "height": 790})
    page.screenshot(path=output / "layout-1220x790.png")
    print("ECODRAFT_LAYOUT_UI_OK scene override/reset, locked 1:5 frame grip resize, detached reconnect, 670x480 & 1220x790")


def exercise_v030_fixes(page, output, paper, saved_sheet):
    doc_v030 = json.loads(json.dumps(fallback_document()))
    doc_v030["parts"] = [
        {"id": "p1", "label": "Top meja", "material": "Sungkai", "dimensions": [600, 450, 18], "count": 1},
        {"id": "p2", "label": "Kaki meja", "material": "Sungkai", "dimensions": [720, 40, 40], "count": 4},
    ]
    doc_v030["sheets"][0]["views"][0]["locked"] = True
    page.set_viewport_size({"width": 1220, "height": 790})
    page.evaluate("d => EcoDraft.receive({type:'document', document: structuredClone(d)})", doc_v030)
    page.locator("#zoom-home").click()
    page.locator("[data-tab=sheet]").click()

    # 1. Drag-select window over viewport -> Delete -> Ctrl+Z -> Ctrl+Y -> Ctrl+Z.
    frame = page.evaluate("EcoDocument.viewportFrame(saved.sheets[0].views[0])")
    x0, y0 = paper((frame[0] - 8, frame[3] + 8))
    x1, y1 = paper((frame[2] + 8, frame[1] - 8))
    page.mouse.move(x0, y0)
    page.mouse.down()
    page.mouse.move(x1, y1, steps=8)
    page.mouse.up()
    page.locator('[data-tab=properti]').click()
    page.locator("#selection-actions").wait_for(state="visible", timeout=2000)
    assert page.locator("#selection-count").text_content().startswith("1 ")
    page.keyboard.press("Delete")
    assert len(saved_sheet()["views"]) == 0
    page.keyboard.press("Control+z")
    assert len(saved_sheet()["views"]) == 1
    page.keyboard.press("Control+y")
    assert len(saved_sheet()["views"]) == 0
    page.keyboard.press("Control+z")
    assert len(saved_sheet()["views"]) == 1
    page.locator("[data-tab=sheet]").click()

    # 2. Locked 1:10 viewport can change scale to 1:5 via scale-preset.
    cx, cy = paper(((frame[0] + frame[2]) / 2, (frame[1] + frame[3]) / 2))
    page.mouse.click(cx, cy)
    assert page.locator("#view-lock").is_checked()
    page.locator("#scale-preset").select_option("1:5")
    assert abs(saved_sheet()["views"][0]["scale"] - 0.2) < 1e-6
    assert page.locator("#scale").input_value() == "1:5"

    # 3. Editable sheet template + Convert kop to 2D.
    page.locator("#sheet-template").select_option("blank")
    assert saved_sheet()["template"] == "blank"
    page.locator("#sheet-template").select_option("compact")
    page.locator("details", has=page.locator("#template-to-2d")).locator("summary").click()
    page.locator("#template-to-2d").click()
    assert saved_sheet()["template"] == "blank"
    assert len(saved_sheet()["marks"]) > 0
    page.keyboard.press("Control+z")
    assert saved_sheet()["template"] == "compact"

    # 4. Add & delete sheet via active tab close button + Undo restore.
    tabs_before = page.locator("#sheet-tabs .sheet-tab").count()
    page.locator("#sheet-add").click()
    assert page.locator("#sheet-tabs .sheet-tab").count() == tabs_before + 1

    # 5. Structured BOM selection, Shift+Arrow nudge, and Delete on new sheet.
    page.locator("[data-tab=bom]").click()
    page.locator("#bom-visible").check()
    saved_sheet()
    bom_box = page.evaluate("EcoDocument.bomBounds(saved, saved.sheets[saved.sheets.length - 1])")
    assert bom_box and bom_box[2] > bom_box[0]
    bx, by = paper(((bom_box[0] + bom_box[2]) / 2, (bom_box[1] + bom_box[3]) / 2))
    page.mouse.click(bx, by)
    assert "Tabel BOM" in page.locator("#selection-label").text_content()
    page.screenshot(path=output / "v030-compact-1220x790.png")
    page.keyboard.press("Shift+ArrowRight")
    saved_sheet()
    bom_after = page.evaluate("EcoDocument.bomBounds(saved, saved.sheets[saved.sheets.length - 1])")
    assert abs(bom_after[0] - bom_box[0] - 10) < 0.2, (bom_box, bom_after)
    page.keyboard.press("Delete")
    saved_sheet()
    assert page.evaluate("saved.sheets[saved.sheets.length - 1].bom") is False

    # Delete added sheet via tab close button, then Ctrl+Z to verify restore.
    page.locator("#sheet-tabs .tab-close").click()
    assert page.locator("#sheet-tabs .sheet-tab").count() == tabs_before
    page.keyboard.press("Control+z")
    assert page.locator("#sheet-tabs .sheet-tab").count() == tabs_before + 1
    page.locator("#sheet-tabs .tab-close").click()
    assert page.locator("#sheet-tabs .sheet-tab").count() == tabs_before

    # 6. Compact 670x480 responsive verification without horizontal scroll.
    page.set_viewport_size({"width": 670, "height": 480})
    assert page.evaluate("document.documentElement.scrollWidth === innerWidth")
    page.screenshot(path=output / "v030-compact-670x480.png")
    page.set_viewport_size({"width": 1280, "height": 800})
    print("ECODRAFT_V030_FIXES_OK drag-select/Delete/Ctrl+Z/Y, locked 1:5 scale preset, sheet templates, tab delete, BOM nudge")


def exercise_v031_fixes(page, output, paper, saved_sheet):
    doc_v031 = json.loads(json.dumps(fallback_document()))
    doc_v031["options"]["profile"] = "mono"
    page.set_viewport_size({"width": 1220, "height": 790})
    page.evaluate("d => EcoDraft.receive({type:'document', document: structuredClone(d)})", doc_v031)
    page.locator("#zoom-home").click()
    page.locator("[data-tab=sheet]").click()
    saved_sheet()

    # 1. Default viewport has NO automatic label/scale bar; #view-add-label adds it manually as 2D marks.
    has_auto_label = page.evaluate("""
      () => EcoDocument.layoutGroups(saved, saved.sheets[0], 0)[0]
        .some(m => m.kind === "text" && m.text.includes("mm"))
    """)
    assert not has_auto_label
    frame = page.evaluate("EcoDocument.viewportFrame(saved.sheets[0].views[0])")
    cx, cy = paper(((frame[0] + frame[2]) / 2, (frame[1] + frame[3]) / 2))
    page.mouse.click(cx, cy)
    marks_before = len(saved_sheet()["marks"])
    page.locator("#view-add-label").click()
    after_add = saved_sheet()["marks"]
    assert len(after_add) == marks_before + 5
    assert any(m.get("kind") == "text" and "mm" in m.get("text", "") for m in after_add)
    page.keyboard.press("Delete")
    assert len(saved_sheet()["marks"]) == marks_before

    # 2. Flyout grouped palette (1-column Photoshop/AutoCAD style) & no web browser context menu anywhere.
    line_btn = page.locator("#rtab-beranda [data-group=line]")
    line_btn.click(button="right")
    menu = page.get_by_role("menu", name="Shortcut alat")
    menu.wait_for(state="visible", timeout=2000)
    page.screenshot(path=output / "v031-flyout-1220x790.png")
    menu.get_by_role("menuitem", name="∿  Polyline PL").click()
    assert line_btn.get_attribute("data-cmd") == "PL"
    assert line_btn.get_attribute("aria-pressed") == "true"
    page.keyboard.press("Escape")

    prevented = page.evaluate("""
      () => [".qat-header", "#tab-properti", ".cmd-dock", "#theme"].map(sel => {
        const el = document.querySelector(sel);
        const ev = new MouseEvent("contextmenu", { bubbles: true, cancelable: true, button: 2 });
        el.dispatchEvent(ev);
        return ev.defaultPrevented;
      })
    """)
    assert all(prevented), prevented

    # 3. Shaded Z-buffer raster PNG paints onto canvas EVEN when profile === "mono".
    shaded_doc = page.evaluate("""
      () => {
        const c = document.createElement("canvas");
        c.width = 64; c.height = 64;
        const ctx = c.getContext("2d");
        ctx.fillStyle = "rgb(14, 48, 112)";
        ctx.fillRect(0, 0, 64, 64);
        const png_base64 = c.toDataURL("image/png").split(",")[1];
        const d = structuredClone(saved);
        d.options.profile = "mono";
        const v = d.sheets[0].views[0];
        v.view.spec.render = "shaded";
        v.view.marks = [];
        v.view.raster = { bounds: v.view.bounds, width: 64, height: 64, png_base64 };
        return d;
      }
    """)
    page.evaluate("d => EcoDraft.receive({type:'document', document: d})", shaded_doc)
    page.locator("#zoom-home").click()
    frame = page.evaluate("EcoDocument.viewportFrame(saved.sheets[0].views[0])")
    sx, sy = paper(((frame[0] + frame[2]) / 2, (frame[1] + frame[3]) / 2))
    page.wait_for_function("""
      ([x, y]) => {
        const canvas = document.getElementById("paper-canvas");
        const rect = canvas.getBoundingClientRect();
        const scale = canvas.width / rect.width;
        const d = canvas.getContext("2d").getImageData(Math.round((x - rect.left) * scale), Math.round((y - rect.top) * scale), 1, 1).data;
        return d[2] > 90 && d[0] < 35;
      }
    """, arg=[sx, sy], timeout=4000)
    page.screenshot(path=output / "v031-shaded-raster-mono.png")

    # 4. Compact 670x480 check with new 1-column palette.
    page.set_viewport_size({"width": 670, "height": 480})
    assert page.evaluate("document.documentElement.scrollWidth === innerWidth")
    page.screenshot(path=output / "v031-compact-670x480.png")
    page.set_viewport_size({"width": 1280, "height": 800})
    print("ECODRAFT_V031_FIXES_OK manual viewport labels, flyout tool groups, zero web contextmenu, shaded Z-buffer under mono")


def exercise_context_menu(page, output, paper, saved_sheet, command):
    page.evaluate("EcoDraft.receive({type:'document',document:structuredClone(fixture)})")
    page.locator("#zoom-home").click()
    canvas = page.locator("#canvas-root")
    menu = page.get_by_role("menu", name="Shortcut alat")
    entry = page.locator("#command-input")

    def right_click(x, y):
        page.mouse.click(*paper((x,y)), button="right")

    right_click(220, 160)
    menu.get_by_role("menuitem", name="Garis L", exact=True).wait_for(timeout=1800)
    page.screenshot(path=output / "menu-kanvas.png")
    menu.get_by_role("menuitem", name="Garis L", exact=True).click()
    command("80,170")
    command("140,170")
    assert page.locator("#rtab-beranda [data-cmd=L]").get_attribute("aria-pressed") == "true"
    page.keyboard.press("Escape")

    right_click(80, 170)
    page.screenshot(path=output / "menu-objek.png")
    menu.get_by_role("menuitem", name="Move / Geser M", exact=True).click()
    page.mouse.click(*paper((80,170)))
    page.mouse.move(*paper((80,200)))
    page.keyboard.press("2")
    page.keyboard.press("0")
    assert entry.input_value() == "20"
    page.keyboard.press("Enter")
    moved = saved_sheet()["marks"][0]["a"]
    assert abs(moved[0] - 80) < .01 and abs(moved[1] - 190) < .01, moved
    page.keyboard.press("Escape")

    for value in ("PL", "40,190", "55,190"):
        command(value)
    right_click(220, 160)
    assert "2 titik" in entry.get_attribute("placeholder")
    page.keyboard.press("Escape")
    assert "2 titik" in entry.get_attribute("placeholder")
    right_click(220, 160)
    menu.get_by_role("menuitem", name="Selesaikan alat Enter").click()
    assert saved_sheet()["marks"][-1]["kind"] == "path"
    page.keyboard.press("Escape")

    canvas.focus()
    page.keyboard.press("Shift+F10")
    assert menu.is_visible()
    page.keyboard.press("End")
    assert menu.get_by_role("menuitem", name="Alat lain…").evaluate("el => el === document.activeElement")
    page.keyboard.press("ArrowDown")
    page.keyboard.press("Escape")
    assert canvas.evaluate("el => el === document.activeElement")
    assert not menu.is_visible()

    right_click(105,114)
    page.screenshot(path=output / "menu-viewport.png")
    menu.get_by_role("menuitem", name="Hybrid").click()
    page.wait_for_function("() => document.querySelector('#viewport-render').value === 'hybrid'")
    assert saved_sheet()["views"][0]["view"]["spec"]["render"] == "hybrid"

    page.set_viewport_size({"width":690,"height":500})
    page.evaluate("() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))")
    box = canvas.bounding_box()
    canvas.click(position={"x": box["width"] / 2, "y": box["height"] / 2}, button="right")
    bounds = menu.bounding_box(timeout=3000)
    assert bounds and bounds["x"] + bounds["width"] <= 690 and bounds["y"] + bounds["height"] <= 500, bounds
    menu.get_by_role("menuitem", name="Alat lain…").click()
    page.locator("#tool-filter").fill("DIMLINEAR")
    assert page.locator("#tool-list button").all_text_contents() == ["DLI Dimensi linier"]
    page.locator("#tool-filter").fill("zzzzz")
    assert page.locator("#tool-list").text_content() == "Perintah tidak ditemukan."
    page.keyboard.press("Escape")
    print("ECODRAFT_CONTEXT_OK drawing and selection shortcuts, typed Move, polyline, viewport render and keyboard focus")


def exercise_dimension_tools(page, output, paper, saved_sheet, command):
    page.set_viewport_size({"width":1280,"height":800})
    page.evaluate("EcoDraft.receive({type:'document',document:structuredClone(fixture)})")
    page.locator("#zoom-home").click()
    launched = page.evaluate("""
      () => {
        const commands = Object.keys(EcoCommands.COMMON);
        const results = [];
        for (const command of commands) {
          document.getElementById("tool-list-button").click();
          const button=[...document.querySelectorAll("#tool-list button")].find(
            item=>item.querySelector("strong").textContent===command);
          button?.click();
          results.push({
            command,
            launched: Boolean(button) && !document.getElementById("tool-dialog").open
              && document.getElementById("select-tool").getAttribute("aria-pressed")==="false"
          });
        }
        return results;
      }
    """)
    assert len(launched) == 53 and all(item["launched"] for item in launched), launched
    (output / "tool-entrypoints.json").write_text(json.dumps(launched, indent=2)+"\n", encoding="utf-8")
    page.evaluate("EcoDraft.receive({type:'document',document:structuredClone(fixture)})")
    page.keyboard.press("Escape")
    page.locator("#zoom-home").click()

    for value in ("REC","34,170","114,210"):
        command(value)
    page.locator("#rtab-beranda [data-cmd=DLI]").click()
    page.mouse.click(*paper((34,210)))
    page.mouse.click(*paper((114,210)))
    page.mouse.move(*paper((72,223)))
    assert "80,0" in page.locator("#coordinate").text_content()
    page.screenshot(path=output / "dimension-preview.png")
    page.mouse.click(*paper((72,223)))
    before = saved_sheet()
    assert [item["text"] for item in before["annotations"] if item["kind"]=="text"] == ["80,0"]
    assert before["dimensions"][0]["refs"][0]["point"] == [34,210]
    page.keyboard.press("Escape")

    def dim_menu(point, name):
        page.mouse.click(*paper(point),button="right")
        page.get_by_role("menuitem", name=name).click()

    dim_menu((72,223),"Geser dimensi M")
    command("72,223")
    command("72,235")
    current = saved_sheet()
    assert current["dimensions"][0]["refs"][:2] == before["dimensions"][0]["refs"][:2]
    moved=current["dimensions"][0]["refs"][-1]["point"]
    assert moved[0] == before["dimensions"][0]["refs"][-1]["point"][0] and abs(moved[1]-235)<.6, moved
    page.keyboard.press("Escape")
    dim_menu((72,235),"Hapus dimensi DELETE")
    assert saved_sheet()["dimensions"] == []
    assert len(page.evaluate("saved.sheets[0].marks")) == 1
    page.locator("#undo").click()
    assert len(saved_sheet()["dimensions"]) == 1
    page.keyboard.press("Escape")

    if page.evaluate("Boolean(window.modelDocument)"):
        page.evaluate("EcoDraft.receive({type:'document',document:structuredClone(modelDocument)})")
        page.locator("#zoom-home").click()
        geometry=page.evaluate("""
          () => {
            const marks=EcoDocument.placedView(modelDocument.sheets[0].views[0]);
            const edge=marks.find(item=>item.source==="1/1" && item.layer==="02_VISIBLE");
            const curve=marks.find(item=>item.source==="1/bore" && item.layer==="02_VISIBLE");
            const offset=EcoGeometry.mul(EcoGeometry.perp(EcoGeometry.unit(EcoGeometry.sub(edge.b,edge.a))),-13);
            return {a:edge.a,b:edge.b,label:EcoGeometry.add(EcoGeometry.mix(edge.a,edge.b,.5),offset),
              rim:EcoGeometry.curvePoint(curve,.2),center:curve.c};
          }
        """)
        page.locator("#rtab-beranda [data-cmd=DLI]").click()
        for point in (geometry["a"],geometry["b"],geometry["label"]):
            page.mouse.click(*paper(point))
        command("DRA")
        page.mouse.click(*paper(geometry["rim"]))
        page.mouse.click(*paper((geometry["center"][0]-24,geometry["center"][1]+12)))
        model_sheet = saved_sheet()
        labels = [item["text"] for item in model_sheet["annotations"] if item["kind"]=="text"]
        assert labels == ["600,0","R20,0"], labels
        assert all(ref.get("model") for dim in model_sheet["dimensions"] for ref in dim["refs"][:-1])
        page.screenshot(path=output / "dimension-isometric.png")
        (output / "isometric-measured.json").write_text(page.evaluate("JSON.stringify(saved,null,2)")+"\n", encoding="utf-8")
        print("ECODRAFT_MODEL_PANEL_OK point picks on RBZ-generated isometric viewport: 600,0 mm and R20,0 mm")
    print("ECODRAFT_TOOL_PANEL_OK 52 catalog entries, dimension placement preview, Move, Delete and Undo")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--browser", type=Path, default=browser_path())
    parser.add_argument("--panel", type=Path, default=ROOT / "src/ecodraft/ui/index.html")
    parser.add_argument("--document", type=Path)
    parser.add_argument("--model-document", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    document = json.loads(args.document.read_text(encoding="utf-8")) if args.document else fallback_document()
    model_document = json.loads(args.model_document.read_text(encoding="utf-8")) if args.model_document else None
    with TemporaryDirectory(prefix="ecodraft-panel-") as directory:
        output = args.output or Path(directory)
        output.mkdir(parents=True, exist_ok=True)
        with sync_playwright() as playwright:
            browser = playwright.chromium.launch(executable_path=args.browser, args=["--enable-unsafe-swiftshader"])
            page = browser.new_page(viewport={"width": 1280, "height": 800}, reduced_motion="reduce")
            try:
                exercise(page, document, output, model_document, panel=args.panel)
            except Exception:
                page.screenshot(path=output / "panel-failure.png")
                print("Panel failure status:", page.locator("#state").text_content(), flush=True)
                raise
            finally:
                browser.close()


if __name__ == "__main__":
    os.environ.setdefault("PYTHONUTF8", "1")
    main()
