"""Exercise selection, live drafting previews, and manual model views."""

import argparse
import json
from pathlib import Path
from math import isclose

from playwright.sync_api import sync_playwright

from artifact_smoke import fixture, job
from panel_smoke import ROOT, fallback_document, browser_path


def projections(worker):
    scene = fixture()
    segments = list(scene["segments"])
    triangles = list(scene["triangles"])

    def upright(p):
        x, y, z = p
        return [x, 300 - z, 18 + y]

    for segment in segments:
        scene["segments"].append({
            **segment, "part": "2", "a": upright(segment["a"]), "b": upright(segment["b"])
        })
    for face in triangles:
        scene["triangles"].append({
            **face, "part": "2", "points": [upright(point) for point in face["points"]]
        })
    spec = [{"kind": kind, "render": "vector"} for kind in ("front", "left", "right", "top", "bottom", "back")]
    answer, _ = job(worker, {"operation": "draft", "scene": scene, "options": {"sheets": 1, "views": spec, "scale": .15}})
    return answer["document"]


def screen(page, point):
    return page.evaluate("""async point=>{
        await new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve)));
        const box=qaBoard.element.getBoundingClientRect(), p=qaBoard.screen(point);
        return [p[0]+box.left,p[1]+box.top];
    }""", point)


def count(page, expected):
    page.wait_for_function("(expected)=>document.getElementById('selection-count').textContent===expected", arg=f"{expected} dipilih")


def drag(page, start, end):
    page.mouse.move(*screen(page, start))
    page.mouse.down()
    page.mouse.move(*screen(page, end), steps=6)
    page.mouse.up()


def drafting_toolbar(page, output):
    def blank():
        page.keyboard.press("Escape")
        page.evaluate("""() => {
          const fixtureDoc=structuredClone(fixture);
          fixtureDoc.sheets[0].views=[];
          EcoDraft.receive({type:"document",document:fixtureDoc});
        }""")
        page.wait_for_function("qaBoard.sheet?.marks.length===0")

    def command(value):
        entry = page.locator("#command-input")
        entry.fill(value)
        entry.press("Enter")

    failures = []
    blank()
    for a, b in (("35,195", "160,195"), ("70,180", "70,215"), ("125,180", "125,215")):
        command("L")
        command(a)
        command(b)
    page.keyboard.press("Escape")
    page.locator('.tool[data-cmd="TR"]').click()
    page.mouse.move(*screen(page, [95, 195]))
    page.screenshot(path=output / "trim-preview.png")
    page.mouse.click(*screen(page, [95, 195]))
    spans = page.evaluate("""qaBoard.sheet.marks.filter(m=>m.kind==='line' && m.a[1]===195 && m.b[1]===195)
      .map(m=>[m.a[0],m.b[0]]).sort((a,b)=>a[0]-b[0])""")
    if spans != [[35, 70], [125, 160]]:
        failures.append({"trim": spans, "prompt": page.locator("#command-input").get_attribute("placeholder")})

    blank()
    for tool, a, b in (("REC", "60,160", "140,200"), ("L", "80,190", "80,210"), ("L", "110,190", "110,210")):
        command(tool)
        command(a)
        command(b)
    page.keyboard.press("Escape")
    page.locator('.tool[data-cmd="TR"]').click()
    page.mouse.click(*screen(page, [95, 200]))
    outline = page.evaluate("qaBoard.sheet.marks.find(m=>m.kind==='path')")
    if outline["closed"] or sorted([outline["points"][0], outline["points"][-1]]) != [[80, 200], [110, 200]]:
        failures.append({"trim_polyline": outline})

    blank()
    for a, b in (("40,195", "100,195"), ("130,180", "130,215")):
        command("L")
        command(a)
        command(b)
    page.keyboard.press("Escape")
    command("EX")
    proceed = page.locator("#command-continue")
    if proceed.count() and proceed.is_visible():
        page.mouse.click(*screen(page, [58, 195]))
        proceed.click()
        page.mouse.click(*screen(page, [130, 195]))
    extended = page.evaluate("qaBoard.sheet.marks.find(m=>m.a[1]===195).b[0]")
    if extended != 130:
        failures.append({"extend": extended, "status": page.locator("#state").inner_text()})

    blank()
    command("L")
    command("40,220")
    command("140,220")
    page.keyboard.press("Escape")
    page.locator('.tool[data-cmd="DI"]').click()
    page.mouse.click(*screen(page, [40, 220]))
    page.mouse.move(*screen(page, [140, 220]))
    preview = page.locator("#coordinate").inner_text()
    page.mouse.click(*screen(page, [140, 220]))
    readout = page.locator("#measurement-readout")
    if "100,0" not in preview or not readout.count() or not readout.is_visible() or "100,0 mm" not in readout.inner_text():
        failures.append({"ukur_preview": preview, "ukur_footer": page.locator("#state").inner_text()})
    page.screenshot(path=output / "measure-paper.png")

    blank()
    page.locator('.tool[data-cmd="T"]').click()
    page.mouse.click(*screen(page, [55, 180]))
    entry_focused = page.locator("#command-input").evaluate("el=>document.activeElement===el")
    if entry_focused:
        page.keyboard.type("600 Detail panel")
        page.keyboard.press("Enter")
    texts = page.evaluate("qaBoard.sheet.marks.filter(m=>m.kind==='text').map(m=>m.text)")
    if texts != ["600 Detail panel"]:
        failures.append({"teks": texts, "editor_fokus": entry_focused, "status": page.locator("#state").inner_text()})
    page.screenshot(path=output / "text-placement.png")
    page.keyboard.press("Escape")
    (output / "drafting-toolbar.json").write_text(json.dumps(failures, ensure_ascii=False, indent=2)+"\n", encoding="utf-8")
    assert not failures, failures
    print("ECODRAFT_DRAFTING_TOOLBAR_OK trim clicked segment, extend via Lanjut, live measurement, text click/type/Enter")


def draft_interaction(page, output):
    page.evaluate("""()=>{
      const doc=structuredClone(fixture), view=doc.sheets[0].views[0].view;
      view.spec.render="hybrid";
      view.marks.unshift({kind:"path",points:[[0,0],[600,0],[600,300],[0,300]],
                          closed:true,fill:true,layer:"02_VISIBLE",source:"1",color:[155,105,55]});
      EcoDraft.receive({type:"document",document:doc});
    }""")
    page.wait_for_function("qaBoard.sheet?.views.length===1")
    page.mouse.click(*screen(page, [100, 115]))
    count(page, 1)
    assert page.locator("#selection-label").inner_text() == "Panel samping"
    page.screenshot(path=output / "select-model-part.png")
    page.locator("#selection-edit").click()
    page.wait_for_function("qaBoard.sheet.marks.length > 2")
    assert page.evaluate("qaBoard.sheet.views.length===1 && qaBoard.selection.size===qaBoard.sheet.marks.length")
    assert page.locator("#selection-rotate").is_visible()
    page.locator("#sheet-add").click()
    entry = page.locator("#command-input")

    def command(value):
        entry.fill(value)
        entry.press("Enter")

    for name, typed, final, kind in (
        ("C", ["110,120"], [150, 120], "arc"),
        ("REC", ["180,100"], [210, 125], "path"),
        ("POL 6", ["180,130"], [200, 130], "path"),
        ("A", ["180,125", "198,146"], [214, 124], "arc"),
        ("EL", ["180,130", "215,130"], [180, 147], "ellipse"),
        ("SPL", ["180,115", "195,142"], [214, 122], "path"),
    ):
        command(name)
        for point in typed:
            command(point)
        page.mouse.move(*screen(page, final))
        page.wait_for_function("(kind)=>qaBoard.preview.some(m=>m.kind===kind&&!m.guide)", arg=kind)
        assert page.evaluate("qaBoard.sheet.marks.length") == (0 if name == "C" else 1)
        if name == "C":
            radius = page.evaluate("qaBoard.preview[0].r")
            assert isclose(radius, 40, abs_tol=.6), radius
            page.screenshot(path=output / "circle-live.png")
            page.mouse.click(*screen(page, final))
            page.wait_for_function("qaBoard.sheet.marks.length===1")
            assert isclose(page.evaluate("qaBoard.sheet.marks[0].r"), radius, abs_tol=1e-6)
            assert page.locator("[data-cmd=C]").get_attribute("aria-pressed") == "true"
        entry.press("Escape")

    page.mouse.click(*screen(page, [110,160]))
    count(page, 1)
    drag(page,[110,160],[130,172])
    page.wait_for_function("Math.abs(qaBoard.sheet.marks[0].c[0]-130)<.7")
    assert isclose(page.evaluate("qaBoard.sheet.marks[0].c[1]"),132,abs_tol=.7)
    drag(page,[170,132],[181,132])
    page.wait_for_function("Math.abs(qaBoard.sheet.marks[0].r-51)<.7")
    page.locator("#undo").click()
    page.wait_for_function("Math.abs(qaBoard.sheet.marks[0].r-40)<.7")
    page.mouse.click(*screen(page,[130,172]))
    page.keyboard.press("Delete")
    page.wait_for_function("qaBoard.sheet.marks.length===0")
    page.locator("#undo").click()
    page.wait_for_function("qaBoard.sheet.marks.length===1")

    for args in (("40,100","80,100"),("70,125","110,125")):
        for value in ("L",*args):
            command(value)
    entry.press("Escape")
    drag(page,[20,70],[87,142])
    count(page, 1)
    drag(page,[87,142],[20,70])
    count(page, 2)
    page.keyboard.down("Shift")
    page.mouse.click(*screen(page, [58,100]))
    page.keyboard.up("Shift")
    count(page, 1)
    drag(page,[110,125],[121,129])
    page.wait_for_function("qaBoard.sheet.marks.some(m=>m.kind==='line'&&Math.abs(m.b[0]-121)<.7&&Math.abs(m.b[1]-129)<.7)")
    print("ECODRAFT_EDIT_OK face pick, copied editable geometry, six live shape previews, persistent circle, drag, radius/end grips, Delete, Undo, Window, Crossing, Shift")


def manual_interaction(page, output):
    page.reload()
    page.wait_for_function("document.getElementById('state').textContent==='SketchUp terhubung'")
    page.locator("#manual-start").click()
    page.wait_for_function("document.getElementById('state').textContent==='Pratinjau tampak siap'")
    assert page.evaluate("qaBoard.sheet.views.length") == 0
    page.mouse.move(*screen(page,[165,122]))
    page.wait_for_function("qaBoard.previewViewport?.view.kind==='front'")
    page.mouse.click(*screen(page,[165,122]))
    page.wait_for_function("qaBoard.sheet.views.length===1")
    page.locator("#view-project").click()
    page.wait_for_function("document.getElementById('state').textContent==='Pratinjau tampak siap'")
    for spot, expected in (([310,86],"right"),([142,232],"top"),([55,132],"left")):
        page.mouse.move(*screen(page,spot))
        page.wait_for_function("(kind)=>qaBoard.previewViewport?.view.kind===kind",arg=expected)
        candidate=page.evaluate("""()=>{
          const {previewViewport:c}=qaBoard, p=qaBoard.sheet.views[0];
          const center=(item)=>{const b=EcoDocument.viewportFrame(item);return [(b[0]+b[2])/2,(b[1]+b[3])/2]};
          return {child:center(c),parent:center(p),scales:[c.scale,p.scale],marks:c.view.marks.length};
        }""")
        cross_axis = 0 if expected == "top" else 1
        assert isclose(candidate["child"][cross_axis],candidate["parent"][cross_axis],abs_tol=1e-6), candidate
        assert candidate["scales"][0] == candidate["scales"][1] and candidate["marks"] > 2, candidate
        if expected=="right":
            page.screenshot(path=output / "projection-right-live.png")
        if expected!="left":
            page.mouse.click(*screen(page,spot))
    page.keyboard.press("Escape")
    assert page.evaluate("qaBoard.sheet.views.map(v=>v.view.kind)") == ["front","right","top"]
    assert page.evaluate("qaBoard.previewViewport===null")
    page.locator("#projection").select_option("first")
    page.locator("#view-project").click()
    page.wait_for_function("document.getElementById('state').textContent==='Pratinjau tampak siap'")
    page.mouse.move(*screen(page,[309,120]))
    page.wait_for_function("qaBoard.previewViewport?.view.kind==='left'")
    page.keyboard.press("Escape")
    assert page.evaluate("qaBoard.sheet.views.length") == 3
    page.screenshot(path=output / "orthographic-placed.png")
    verify_linked_views(page, output)
    page.locator("#save").click()
    page.wait_for_function("window.saved?.sheets[0].views.length===3")
    saved=page.evaluate("window.saved")
    page.locator("#open").click()
    page.wait_for_function("document.getElementById('state').textContent.startsWith('Dibuka')")
    assert page.evaluate("qaBoard.sheet.views.map(v=>v.view.kind)") == ["front","right","top"]
    print("ECODRAFT_PROJECTION_OK base placement, real worker silhouettes, Right, Top, Left, matched axes and scale, first-angle preview, Escape, save/reopen")
    return saved


def verify_linked_views(page, output):
    def centers():
        return page.evaluate("""qaBoard.sheet.views.map(v=>{
          const [a,b,c,d]=EcoDocument.viewportFrame(v);
          return [(a+c)/2,(b+d)/2];
        })""")

    assert page.evaluate("""()=>{
      const [parent,right,top]=qaBoard.sheet.views;
      return right.link.parent===parent.id && right.link.axis==="horizontal" &&
        top.link.parent===parent.id && top.link.axis==="vertical";
    }""")
    page.locator("#viewport").select_option("1")
    assert page.locator("#scale").is_disabled()
    assert page.locator("#view-link-label").inner_text()=="Skala dari Depan"
    page.locator("#viewport").select_option("0")
    page.locator("#view-lock").uncheck()
    scale=page.locator("#scale")
    scale.fill("1:5")
    scale.press("Tab")
    page.wait_for_function("qaBoard.sheet.views.every(item=>item.scale===0.2)")
    before=centers()

    def move(index, offset):
        page.locator("#viewport").select_option(str(index))
        page.locator("#selection-move").click()
        x,y=centers()[index]
        entry=page.locator("#command-input")
        for point in (f"{x},{y}",f"{x+offset[0]},{y+offset[1]}"):
            entry.fill(point)
            entry.press("Enter")
        entry.press("Escape")

    move(0,[18,12])
    for start,end in zip(before,centers(),strict=True):
        assert isclose(end[0]-start[0],18,abs_tol=1e-6)
        assert isclose(end[1]-start[1],12,abs_tol=1e-6)
    before=centers()
    move(1,[18,12])
    after=centers()
    assert isclose(after[1][0]-before[1][0],18,abs_tol=1e-6)
    assert isclose(after[1][1],before[0][1],abs_tol=1e-6)
    assert after[0]==before[0] and after[2]==before[2]

    page.locator("#viewport").select_option("1")
    page.screenshot(path=output / "linked-viewport.png")
    page.locator("#view-unlink").click()
    assert page.locator("#scale").is_enabled()
    page.locator("#undo").click()
    assert page.locator("#scale").is_disabled()
    assert page.evaluate("qaBoard.sheet.views[1].link.parent===qaBoard.sheet.views[0].id")
    print("ECODRAFT_LINKS_OK inherited scale, parent moved both children, child constrained to its axis, detach and Undo")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output",type=Path,required=True)
    parser.add_argument("--worker",type=Path,required=True)
    parser.add_argument("--panel",type=Path,default=ROOT / "src/ecodraft/ui/index.html")
    parser.add_argument("--require-kernel",action="store_true")
    args=parser.parse_args()
    args.output.mkdir(parents=True,exist_ok=True)
    projected=projections(args.worker.resolve())
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=browser_path(),headless=True)
        page=browser.new_page(viewport={"width":1440,"height":900},reduced_motion="reduce")
        page.set_default_timeout(8000)
        errors=[]
        page.on("pageerror",lambda error: errors.append(str(error)))
        page.add_init_script("window.fixture="+json.dumps(fallback_document())+";window.projected="+json.dumps(projected))
        page.add_init_script("""
          window.sketchup={ecodraft_request(raw){
            const request=JSON.parse(raw);
            setTimeout(()=>{
              if (request.action==="ready") {
                EcoDraft.receive({type:"ready",backend:{available:true},model_key:fixture.model_key,model_title:fixture.project});
              } else if (request.action==="sync" && request.preview) {
                const doc=structuredClone(projected), sheet=doc.sheets[0];
                sheet.views=request.options.views.map(spec=>sheet.views.find(item=>item.view.kind===spec.kind));
                EcoDraft.receive({type:"document",document:doc});
              } else if (request.action==="save") {
                window.saved=request.document;
                EcoDraft.receive({type:"saved",path:"proyeksi-uji.ecodraft"});
              } else if (request.action==="open") {
                EcoDraft.receive({type:"document",path:"proyeksi-uji.ecodraft",document:structuredClone(window.saved)});
              }
            },0);
          }};
          addEventListener("DOMContentLoaded",()=>{
            const prototype=EcoCanvas.BoardCanvas.prototype, render=prototype.render;
            prototype.render=function(){window.qaBoard=this;return render.call(this)};
          });
        """)
        try:
            page.goto(args.panel.resolve().as_uri())
            page.wait_for_function("window.qaBoard && document.getElementById('state').textContent==='SketchUp terhubung'")
            if args.require_kernel:
                assert page.evaluate("EcoDraftKernel.abi_version() === 1")
                assert page.evaluate("EcoDraftKernel.distance_mm(3, 4, 12)") == 13
                print("ECODRAFT_WASM_OK packaged Rust exports active in the panel")
            drafting_toolbar(page,args.output)
            draft_interaction(page,args.output)
            saved=manual_interaction(page,args.output)
            assert not errors, errors
        except Exception:
            print("Panel status",page.locator("#state").inner_text(),flush=True)
            page.screenshot(path=args.output / "interaction-failure.png")
            raise
        finally:
            browser.close()
    result,pdf=job(args.worker.resolve(),{"operation":"export","document":saved,"options":{"format":"pdf","sheet":0}})
    assert result["format"]=="pdf" and pdf.startswith(b"%PDF-") and len(pdf)==result["bytes"]
    (args.output/"orthographic-manual.pdf").write_bytes(pdf)
    print("ECODRAFT_PROJECTION_PDF_OK manually placed views export through the packaged Rust worker")


if __name__=="__main__":
    main()
