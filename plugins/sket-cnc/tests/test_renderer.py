"""Headless Chromium regression checks for the CNC simulation modules.

Run with: uv run --with playwright python plugins/sket-cnc/tests/test_renderer.py
"""
import time
import unittest
from pathlib import Path

# The repository runs unittest discovery outside the Playwright environment.
# Direct invocation must still fail when Playwright is unavailable.
if __name__ != "__main__":
    import importlib.util
    if importlib.util.find_spec("playwright") is None:
        raise unittest.SkipTest("Run separately with uv run --with playwright python tests/test_renderer.py")

from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parents[1]
UI = ROOT / "src" / "sket_cnc" / "ui"
SCRIPTS = ("sim_kernel.js", "sim_renderer_webgl.js", "sim_player.js", "tool_preview.js")


class SimulationBrowserTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.playwright = sync_playwright().start()
        cls.browser = cls.playwright.chromium.launch(
            headless=True,
            args=["--enable-webgl", "--use-gl=swiftshader", "--enable-unsafe-swiftshader"],
        )

    @classmethod
    def tearDownClass(cls):
        cls.browser.close()
        cls.playwright.stop()

    def setUp(self):
        self.page = self.browser.new_page(viewport={"width": 800, "height": 600})
        self.page.set_content('<canvas id="sim" width="640" height="420"></canvas>')
        for script in SCRIPTS:
            self.page.add_script_tag(content=(UI / script).read_text(encoding="utf-8"))

    def tearDown(self):
        self.page.close()

    def test_seek_partial_rewind_overcut_and_collision(self):
        result = self.page.evaluate("""() => {
          const k = SketSimKernel.createKernel({widthMm:20,lengthMm:20,thicknessMm:4,
            overcutMm:0, toolpaths:[{id:'p', segments:[
              {from:[5,10,-2],to:[15,10,-2],kind:'cut'},
              {from:[15,10,-2],to:[15,10,-5],kind:'cut'}]}]});
          k.seekToSegment(0,0.5);
          const partial = Math.max(...k.topDepths);
          const partialCells = k.topDepths.reduce((n,d)=>n+(d>0?1:0),0);
          const partialPos = k.seekToSegment(0,0.5).pos;
          k.seekToSegment(1,1);
          const full = Math.max(...k.topDepths)/k.depthScale;
          const fullCells = k.topDepths.reduce((n,d)=>n+(d>0?1:0),0);
          const spoilboard = k.collisions.some(c => c.kind === 'spoilboard_hit');
          k.seekToSegment(0,0);
          const rewound = Math.max(...k.topDepths);
          const overcut=SketSimKernel.createKernel({widthMm:20,lengthMm:20,thicknessMm:4,overcutMm:1,
            toolpaths:[{segments:[{from:[10,10,-5],to:[10,10,-5]}]}]});
          overcut.seekToSegment(0,1);
          const overcutDepth=Math.max(...overcut.topDepths)/overcut.depthScale;
          const invalid=SketSimKernel.createKernel({widthMm:20,lengthMm:20,overcutMm:2,toolpaths:[]});
          invalid.seekToSegment(0,0); const invalidPersists=invalid.collisions.some(c=>c.kind==='overcut_exceeded');
          const edge=SketSimKernel.createKernel({widthMm:20,lengthMm:20,toolpaths:[{segments:[
            {from:[1,10,-1],to:[2,10,-1]}]}]});
          edge.seekToSegment(0,1);
          const sheetOob=edge.collisions.some(c=>c.kind==='sheet_oob');
          return {partial,partialCells,partialPos,full,fullCells,spoilboard,rewound,overcutDepth,invalidPersists,sheetOob,depthScale:k.depthScale};
        }""")
        self.assertAlmostEqual(result["partialPos"][0], 10, delta=0.02)
        self.assertLess(result["partialCells"], result["fullCells"])
        self.assertAlmostEqual(result["overcutDepth"], 5, delta=0.02)
        self.assertTrue(result["spoilboard"])
        self.assertEqual(result["rewound"], 0)
        self.assertTrue(result["invalidPersists"])
        self.assertTrue(result["sheetOob"])

    def test_player_boundaries_and_hidden_canvas_pause(self):
        result = self.page.evaluate("""() => {
          const c=document.querySelector('#sim'), seen=[];
          const p=SketSimPlayer.createPlayer({canvas:c,onHudUpdate:s=>seen.push(s)});
          p.load({sheets:[{width_mm:20,length_mm:20}],simulation:{thickness_mm:4},toolpaths:[
            {id:'p',segments:[{from:[5,10,-1],to:[15,10,-1]},{from:[15,10,-1],to:[15,15,-1]}]}]});
          p.seekPercent(100); const end=p.getState(); p.stepNext(); const next=p.getState();
          c.style.display='none'; p.play(); const hidden=p.getState().playing;
          c.style.display=''; p.dispose();
          return {end:end.percent,next:next.percent,hidden,ready:end.ready};
        }""")
        self.assertTrue(result["ready"])
        self.assertEqual(result["end"], 100)
        self.assertEqual(result["next"], 100)
        self.assertTrue(result["hidden"])

    def test_hidden_canvas_freezes_playback_clock(self):
        result = self.page.evaluate("""async () => {
          const c=document.querySelector('#sim');
          const segments=[];
          for(let i=0;i<80;i++) segments.push({from:[5+i%10,5+Math.floor(i/10),-1],to:[5+(i+1)%10,5+Math.floor(i/10),-1]});
          const p=SketSimPlayer.createPlayer({canvas:c});
          p.load({sheets:[{width_mm:20,length_mm:20}],simulation:{thickness_mm:4},toolpaths:[{segments}]});
          p.setSpeed(50); p.play();
          await new Promise(r=>setTimeout(r,150));
          c.style.display='none'; await new Promise(r=>setTimeout(r,80));
          const before=p.getState().progress;
          await new Promise(r=>setTimeout(r,180));
          const hidden=p.getState().progress;
          c.style.display=''; await new Promise(r=>setTimeout(r,80));
          const resumed=p.getState().progress;
          p.dispose();
          return {before,hidden,resumed};
        }""")
        self.assertGreater(result["before"], 0)
        self.assertAlmostEqual(result["hidden"], result["before"], delta=0.001)
        self.assertGreater(result["resumed"], result["hidden"])

    def test_webgl_render_camera_bottom_and_fallback(self):
        webgl = self.page.evaluate("""() => {
          const c=document.querySelector('#sim'), gl=c.getContext('webgl');
          if (!gl) return {available:false};
          const r=SketSimRenderer.createRenderer(c);
          const k=SketSimKernel.createKernel({widthMm:20,lengthMm:20,thicknessMm:4,doubleSided:true,
            toolpaths:[{id:'top',side:'top',segments:[{from:[8,8,-2],to:[12,8,-2]}]},
                       {id:'bottom',side:'bottom',segments:[{from:[8,8,-2],to:[12,8,-2]}]}]});
          k.seekToSegment(0,1); k.seekToSegment(1,1);
          r.setData(k,[]);
          const frame={pos:[10,10,0],currentSegIndex:1,layers:{stock:true,spoilboard:false,cutter:false}};
          r.renderFrame(Object.assign({side:'top'},frame));
          const topPixel=new Uint8Array(4); gl.readPixels(320,210,1,1,gl.RGBA,gl.UNSIGNED_BYTE,topPixel);
          // The centre of a through hole must show the same background
          // from either side. Check actual lighting on an intact area.
          r.setCameraPreset('top');
          const upper=new Uint8Array(4); gl.readPixels(320,85,1,1,gl.RGBA,gl.UNSIGNED_BYTE,upper);
          r.setCameraPreset('bottom');
          r.renderFrame(Object.assign({side:'bottom'},frame));
          const bottomPixel=new Uint8Array(4); gl.readPixels(320,210,1,1,gl.RGBA,gl.UNSIGNED_BYTE,bottomPixel);
          const lower=new Uint8Array(4); gl.readPixels(320,85,1,1,gl.RGBA,gl.UNSIGNED_BYTE,lower);
          const err=gl.getError(); r.dispose();
          return {available:true,mode:r.mode,upper:[...upper],lower:[...lower],topPixel:Array.from(topPixel),bottomPixel:Array.from(bottomPixel),err};
        }""")
        self.assertTrue(webgl["available"], "headless Chromium did not expose WebGL")
        self.assertEqual(webgl["err"], 0)
        self.assertGreater(max(webgl["topPixel"][:3]), 20)
        self.assertGreater(max(webgl["bottomPixel"][:3]), 20)
        self.assertEqual(webgl["topPixel"][:3], webgl["bottomPixel"][:3])
        self.assertGreater(webgl["upper"][0], webgl["topPixel"][0] + 50)
        self.assertGreater(webgl["lower"][0], webgl["bottomPixel"][0] + 50)
        self.assertNotEqual(webgl["upper"][:3], webgl["lower"][:3])
        fallback = self.page.evaluate("""() => {
          const old=HTMLCanvasElement.prototype.getContext;
          HTMLCanvasElement.prototype.getContext=function(type,...args){
            if(type==='webgl'||type==='experimental-webgl') return null;
            return old.call(this,type,...args);
          };
          const c=document.createElement('canvas'); c.width=320;c.height=200;document.body.appendChild(c);
          const r=SketSimRenderer.createRenderer(c);
          r.setData(SketSimKernel.createKernel({widthMm:10,lengthMm:10,toolpaths:[]}),[]);
          r.renderFrame({side:'top',layers:{stock:true}});
          const mode=r.mode, alpha=c.getContext('2d').getImageData(100,100,1,1).data[3];
          r.dispose(); HTMLCanvasElement.prototype.getContext=old;
          return {mode,alpha};
        }""")
        self.assertEqual(fallback["mode"], "canvas2d")
        self.assertEqual(fallback["alpha"], 255)

    def test_stock_thickness_follows_selected_sheet(self):
        result = self.page.evaluate("""() => {
          const player=SketSimPlayer.createPlayer({canvas:document.querySelector('#sim')});
          const sheets=[18,9.001].map((thickness_mm,sheet_index)=>({
            sheet_index,width_mm:120,length_mm:220,pieces:[{thickness_mm}]}));
          const cam={sheets,simulation:{sheet_index:0,thickness_mm:18},toolpaths:[
            {side:'bottom',sheet_index:1,segments:[{from:[61,111,-9.1],to:[61,111,-9.1]}]}]};
          player.load(cam,{sheetIndex:1,side:'bottom',overcut_mm:0.3});
          player.seekPercent(100);
          const k=player.getKernel(), res=[k.thicknessMm,k.isThrough(30,55)];
          player.dispose();return res;
        }""")
        self.assertEqual(result, [9.001, True])

    def test_combined_mirrors_lower_face_once(self):
        result = self.page.evaluate("""() => {
          const player=SketSimPlayer.createPlayer({canvas:document.querySelector('#sim')});
          const marks=[];
          for (const [axis,x,y] of [['x',99,51],['y',21,169]]) {
            const pass=(side,point)=>({side,segments:[{from:point,to:point}]});
            const cam={sheets:[{width_mm:120,length_mm:220,pieces:[{thickness_mm:18}]}],
              toolpaths:[pass('top',[21,51,-10]),pass('bottom',[x,y,-8])]};
            const original=JSON.stringify(cam);
            player.load(cam,{combinedDoubleSided:true,flipAxis:axis});player.seekPercent(100);
            const k=player.getKernel();
            marks.push(k.isThrough(10,25), k.bottomDepths[(y-1)/2*k.gridW+(x-1)/2]===0);
            player.load(cam,{side:'bottom',flipAxis:axis});player.seekPercent(100);
            const b=player.getKernel();
            marks.push(b.topDepths[(y-1)/2*b.gridW+(x-1)/2]===800,original===JSON.stringify(cam));
          }
          player.dispose();return marks;
        }""")
        self.assertEqual(result, [True]*8)

    def test_narrow_full_sheet_cut_visible_without_overlay(self):
        # This 6 mm slot is entirely between the old 13.6 mm mesh samples.
        result = self.page.evaluate("""() => {
          const c=document.querySelector('#sim'),gl=c.getContext('webgl',{preserveDrawingBuffer:true});
          const r=SketSimRenderer.createRenderer(c);
          const k=SketSimKernel.createKernel({widthMm:1220,lengthMm:2440,thicknessMm:18,
            toolpaths:[{segments:[{from:[100,1220,-18],to:[1120,1220,-18],move_kind:'cut'}]}]});
          const frame={layers:{stock:true,toolpath:false,rapids:false,cutter:false,spoilboard:false}};
          r.setData(k,[]);r.setCameraPreset('top');
          function sample(t) {
            k.seekToSegment(0,t);r.renderFrame(frame);
            const buf=new Uint8Array(c.width*c.height*4);
            gl.readPixels(0,0,c.width,c.height,gl.RGBA,gl.UNSIGNED_BYTE,buf);
            return buf;
          }
          const a=sample(0),b=sample(1),c0=sample(0);
          let changed=0,restored=true,wood=0;
          for (let i=0;i<b.length;i+=4) {
            if(a[i]>120) wood++;
            if(a[i]-b[i]>30) changed++;
            if(a[i]!==c0[i]) restored=false;
          }
          const err=gl.getError();r.dispose();
          return {wood,changed,restored,err};
        }""")
        self.assertEqual(result["err"], 0, result)
        self.assertGreater(result["wood"], 10000, result)
        self.assertGreater(result["changed"], 35, result)
        self.assertTrue(result["restored"], result)

    def test_front_depth_scale_is_visual_only(self):
        result = self.page.evaluate("""() => {
          const c=document.querySelector('#sim'),gl=c.getContext('webgl',{preserveDrawingBuffer:true});
          const p=SketSimPlayer.createPlayer({canvas:c});
          const cam={sheets:[{width_mm:1220,length_mm:2440,pieces:[{thickness_mm:18}]}],
            toolpaths:[{side:'bottom',segments:[{from:[200,501,-1],to:[300,501,-1],feed_mm_min:600}]}]};
          p.load(cam,{combinedDoubleSided:true,flipAxis:'x'});
          p.setLayer('spoilboard',false);p.setLayer('cutter',false);
          p.setCameraPreset('front');p.seekPercent(100);
          const k=p.getKernel(),version=k.version;
          function rows(factor) {
            p.setDepthScaleView(factor);
            const a=new Uint8Array(c.height*4);
            gl.readPixels(c.width/2,0,1,c.height,gl.RGBA,gl.UNSIGNED_BYTE,a);
            return a.filter((x,i)=>i%4===0 && x>60).length;
          }
          const counts=[1,4,8,1].map(rows);
          const hud=p.getState(); p.dispose();
          return [counts,k.version===version,hud.thicknessMm,hud.percent,hud.pos,hud.elapsedSec,gl.getError()];
        }""")
        # Orthographic front, with the 1220 mm edge fitted in 640 px at 89%.
        self.assertTrue(7 <= result[0][0] <= 10, result)
        for index, factor in enumerate((1, 4, 8, 1)):
            self.assertAlmostEqual(result[0][index], 640/1.12*18/1220*factor, delta=2)
        self.assertEqual(result[1:], [True, 18, 100, [300,501,-1], 10, 0])

    def test_inspect_stock_distinguishes_opposite_rebates_and_through_slots(self):
        result = self.page.evaluate("""() => {
          const c=document.querySelector('#sim'), gl=c.getContext('webgl',{preserveDrawingBuffer:true});
          const p=SketSimPlayer.createPlayer({canvas:c});
          const seg=(x,z)=>({from:[x,21,z],to:[x,79,z]});
          p.load({sheets:[{width_mm:100,length_mm:100,pieces:[{thickness_mm:18}]}],toolpaths:[
            {side:'top',segments:[seg(25,-9),seg(50,-18)]},
            {side:'bottom',segments:[seg(25,-9)]}]},{combinedDoubleSided:true,flipAxis:'x'});
          p.seekPercent(100);p.setCameraPreset('measure');
          // Landscape inspection looks down on the active face. The two
          // rebates straddle the centre slot and exchange places on flipping.
          const pt=f=>p.inspectStock(320,210+420/1.12*f);
          const out=[pt(-.25),pt(0),pt(.25),pt(.42),pt(.70)];
          p.setCameraPreset('iso'); out.push(pt(0)); p.dispose(); return out;
        }""")
        self.assertEqual([v["remaining"] for v in result[:4]], [9, 0, 9, 18])
        self.assertEqual(sorted((v["top"],v["bottom"]) for v in result[::2][:2]), [(0,9),(9,0)])
        self.assertEqual(result[4:], [None,None])

    def test_tool_preview_2d_mode_renders_and_disposes(self):
        result = self.page.evaluate("""() => {
          const c=document.createElement('canvas'); c.width=360;c.height=240;document.body.appendChild(c);
          const p=SketToolPreview.createToolPreview(c,{mode:'2d',tool:{diameter_mm:8,flute_length_mm:24,shank_diameter_mm:10}});
          const pixel=c.getContext('2d').getImageData(180,100,1,1).data;
          p.setMode('3d'); p.setMode('2d'); p.dispose();
          return {alpha:pixel[3], overlays:c.parentElement.querySelectorAll('canvas').length};
        }""")
        self.assertEqual(result["alpha"], 255)
        self.assertEqual(result["overlays"], 2)  # original simulation canvas + preview canvas

    def test_strip_cache_zero_orbit_rebuilds_and_rewind(self):
        result = self.page.evaluate("""() => {
          const c=document.querySelector('#sim'), gl=c.getContext('webgl',{preserveDrawingBuffer:true});
          const p=SketSimPlayer.createPlayer({canvas:c});
          const segs=[];
          for(let i=0;i<60;i++){
            const y=100+i*10;
            segs.push({from:[100,y,-18.2],to:[1100,y,-18.2],move_kind:'cut'});
          }
          p.load({sheets:[{sheet_index:0,width_mm:1220,length_mm:2440,pieces:[{thickness_mm:18}]}],
            toolpaths:[{sheet_index:0,side:'top',segments:segs}]});
          p.setLayer('spoilboard',false); p.setLayer('cutter',false);
          const snap0=new Uint8Array(c.width*c.height*4);
          gl.readPixels(0,0,c.width,c.height,gl.RGBA,gl.UNSIGNED_BYTE,snap0);

          p.seekPercent(50);
          const s50=p.getRendererStats();
          p.setCameraPreset({yaw:-0.9,pitch:0.6});
          p.setDepthScaleView(4);
          const sOrbit=p.getRendererStats();

          p.seekPercent(90);
          const s90=p.getRendererStats();
          p.seekPercent(20);
          const s20=p.getRendererStats();
          p.setCameraPreset({yaw:-0.7,pitch:0.5});
          p.setDepthScaleView(4);
          const s20Orbit=p.getRendererStats();
          p.setCameraPreset('iso'); p.setDepthScaleView(1);
          p.seekPercent(0);
          const s0=p.getRendererStats();
          const snapBack=new Uint8Array(c.width*c.height*4);
          gl.readPixels(0,0,c.width,c.height,gl.RGBA,gl.UNSIGNED_BYTE,snapBack);
          let diff=0;
          for(let i=0;i<snap0.length;i++) if(snap0[i]!==snapBack[i]) diff++;
          let maxDepth=0;
          const td=p.getKernel().topDepths;
          for(let i=0;i<td.length;i++) if(td[i]>maxDepth) maxDepth=td[i];
          p.dispose();
          return {s50,sOrbit,s90,s20,s20Orbit,s0,diff,maxDepth};
        }""")
        self.assertGreater(result["s50"]["stripCount"], 1, result)
        self.assertEqual(result["sOrbit"]["stripBuilds"], result["s50"]["stripBuilds"], result)
        self.assertLess(result["s90"]["stripBuilds"] - result["s50"]["stripBuilds"], result["s50"]["stripCount"], result)
        self.assertGreater(result["s20"]["stripBuilds"], result["s90"]["stripBuilds"], result)
        self.assertEqual(result["s20Orbit"]["stripBuilds"], result["s20"]["stripBuilds"], result)
        self.assertGreater(result["s0"]["stripBuilds"], result["s20Orbit"]["stripBuilds"], result)
        self.assertEqual(result["maxDepth"], 0, result)
        self.assertEqual(result["diff"], 0, result)

    def test_bottom_only_and_focus_scrap_classification_alignment(self):
        result = self.page.evaluate("""() => {
          const c=document.querySelector('#sim');
          const p=SketSimPlayer.createPlayer({canvas:c});
          // Asymmetric triangle in lower half (y in [20, 80]) on 120x220 sheet.
          const piece={part_id:'tri',name:'Segitiga',width_mm:60,height_mm:60,x_mm:30,y_mm:20,thickness_mm:18,
            outline:[[30,20],[90,20],[30,80]]};
          // Toolpath mirrored on flipAxis:'y' (y becomes 220 - y, so y in [140, 200]).
          const tp=[{sheet_index:0,side:'bottom',operation:'profile_outside',segments:[
            {from:[30,200,-18.2],to:[90,200,-18.2]},
            {from:[90,200,-18.2],to:[30,140,-18.2]},
            {from:[30,140,-18.2],to:[30,200,-18.2]}
          ]}];
          const cam={sheets:[{sheet_index:0,width_mm:120,length_mm:220,pieces:[piece]}],toolpaths:tp};
          p.load(cam,{sheetIndex:0,side:'bottom',flipAxis:'y',overcut_mm:0.3});
          p.seekPercent(100);
          const stSheet=p.getState().scrap;
          const k=p.getKernel();
          // Centroid (50, 180) is inside mirrored triangle (bottom half mirrored to y=140..200), (50, 40) is NOT!
          const gxIn=Math.floor(50/k.cellW), gyMirrored=Math.floor(180/k.cellH), gyOrig=Math.floor(40/k.cellH);
          const inMirrored=k.partMask[gyMirrored*k.gridW+gxIn], inOrig=k.partMask[gyOrig*k.gridW+gxIn];

          // Now verify focus mode on the same bottom-only piece.
          p.load(cam,{sheetIndex:0,side:'bottom',flipAxis:'y',focusPartId:'tri',focusPieceIndex:0,overcut_mm:0.3});
          p.seekPercent(100);
          const stFocus=p.getState().scrap;
          const kf=p.getKernel();
          const fgx=Math.floor((50-kf.originX)/kf.cellW), fgy=Math.floor((180-kf.originY)/kf.cellH);
          const focusIn=kf.partMask[fgy*kf.gridW+fgx];
          p.dispose();
          return {sheetSep:stSheet.separable,inMirrored,inOrig,focusSep:stFocus.separable,focusIn};
        }""")
        self.assertTrue(result["sheetSep"], result)
        self.assertEqual(result["inMirrored"], 1, result)
        self.assertEqual(result["inOrig"], 0, result)
        self.assertTrue(result["focusSep"], result)
        self.assertEqual(result["focusIn"], 1, result)

    def test_scrap_cut_through_gate_tabs_and_measure_reset(self):
        result = self.page.evaluate("""() => {
          const c=document.querySelector('#sim');
          const p=SketSimPlayer.createPlayer({canvas:c});
          const sq={part_id:'sq',width_mm:60,height_mm:60,x_mm:30,y_mm:30,thickness_mm:18,
            outline:[[30,30],[90,30],[90,90],[30,90]]};
          // Case 1: shallow pocket only (Z=-9 on 18 mm) -> MUST NOT separate.
          p.load({sheets:[{width_mm:120,length_mm:120,pieces:[sq]}],toolpaths:[
            {side:'top',operation:'pocket',segments:[{from:[45,60,-9],to:[75,60,-9]}]}]});
          p.seekPercent(100);
          const shallowSep=p.getState().scrap.separable;
          const trySlideShallow=p.setScrapSeparation(50);

          // Case 2: through-cut with tabs -> MUST separate with hasTabs=true.
          p.load({sheets:[{width_mm:120,length_mm:120,pieces:[sq]}],toolpaths:[
            {side:'top',operation:'profile_outside',segments:[
              {from:[27,27,-18.2],to:[93,27,-18.2],move_kind:'cut'},
              {from:[93,27,-18.2],to:[93,57,-18.2],move_kind:'cut'},
              {from:[93,57,-15.0],to:[93,63,-15.0],move_kind:'tab'},
              {from:[93,63,-18.2],to:[93,93,-18.2],move_kind:'cut'},
              {from:[93,93,-18.2],to:[27,93,-18.2],move_kind:'cut'},
              {from:[27,93,-18.2],to:[27,27,-18.2],move_kind:'cut'}
            ]}]},{overcut_mm:0.3});
          p.seekPercent(100);
          const tabSt=p.getState().scrap;
          const slid=p.setScrapSeparation(60);
          const offAfterSlide=p.getState().scrap.offsetX;
          p.setCameraPreset('measure');
          const offAtMeasure=p.getState().scrap.offsetX;
          p.setCameraPreset('iso');
          p.setScrapSeparation(80);
          p.seekPercent(50);
          const offAfterRewind=p.getState().scrap.offsetX;
          p.dispose();
          return {shallowSep,trySlideShallow,tabSep:tabSt.separable,hasTabs:tabSt.hasTabs,
            slid,offAfterSlide,offAtMeasure,offAfterRewind};
        }""")
        self.assertFalse(result["shallowSep"], result)
        self.assertFalse(result["trySlideShallow"], result)
        self.assertTrue(result["tabSep"], result)
        self.assertTrue(result["hasTabs"], result)
        self.assertTrue(result["slid"], result)
        self.assertGreater(result["offAfterSlide"], 0, result)
        self.assertEqual(result["offAtMeasure"], 0, result)
        self.assertEqual(result["offAfterRewind"], 0, result)

    def test_webgl_scrap_drag_and_canvas2d_scrap_fallback(self):
        webgl = self.page.evaluate("""() => {
          const c=document.querySelector('#sim');
          const p=SketSimPlayer.createPlayer({canvas:c});
          const sq={part_id:'sq',width_mm:60,height_mm:60,x_mm:30,y_mm:30,thickness_mm:18,
            outline:[[30,30],[90,30],[90,90],[30,90]]};
          p.load({sheets:[{width_mm:120,length_mm:120,pieces:[sq]}],toolpaths:[
            {side:'top',operation:'profile_outside',segments:[
              {from:[27,27,-18.2],to:[93,27,-18.2]},{from:[93,27,-18.2],to:[93,93,-18.2]},
              {from:[93,93,-18.2],to:[27,93,-18.2]},{from:[27,93,-18.2],to:[27,27,-18.2]}
            ]}]},{overcut_mm:0.3});
          p.seekPercent(100);
          const buildsBefore=p.getRendererStats().stripBuilds;
          const yawBefore=p.getState().camera.yaw;
          p.setScrapDragMode(true);
          c.dispatchEvent(new PointerEvent('pointerdown',{clientX:200,clientY:200,button:0,pointerId:1}));
          c.dispatchEvent(new PointerEvent('pointermove',{clientX:280,clientY:240,button:0,pointerId:1}));
          c.dispatchEvent(new PointerEvent('pointerup',{clientX:280,clientY:240,button:0,pointerId:1}));
          const after=p.getState(), statsAfter=p.getRendererStats();
          p.dispose();
          return {offX:after.scrap.offsetX,offY:after.scrap.offsetY,yawSame:after.camera.yaw===yawBefore,
            rebuilds:statsAfter.stripBuilds-buildsBefore};
        }""")
        self.assertTrue(abs(webgl["offX"]) > 1 or abs(webgl["offY"]) > 1, webgl)
        self.assertTrue(webgl["yawSame"], webgl)
        self.assertEqual(webgl["rebuilds"], 0, webgl)

        fallback = self.page.evaluate("""() => {
          const old=HTMLCanvasElement.prototype.getContext;
          HTMLCanvasElement.prototype.getContext=function(type,...args){
            if(type==='webgl'||type==='experimental-webgl') return null;
            return old.call(this,type,...args);
          };
          const c=document.createElement('canvas'); c.width=320;c.height=240;document.body.appendChild(c);
          const p=SketSimPlayer.createPlayer({canvas:c});
          const sq={part_id:'sq',width_mm:60,height_mm:60,x_mm:30,y_mm:30,thickness_mm:18,
            outline:[[30,30],[90,30],[90,90],[30,90]]};
          p.load({sheets:[{width_mm:120,length_mm:120,pieces:[sq]}],toolpaths:[
            {side:'top',operation:'profile_outside',segments:[
              {from:[27,27,-18.2],to:[93,27,-18.2]},{from:[93,27,-18.2],to:[93,93,-18.2]},
              {from:[93,93,-18.2],to:[27,93,-18.2]},{from:[27,93,-18.2],to:[27,27,-18.2]}
            ]}]},{overcut_mm:0.3});
          p.seekPercent(100);
          const pxShown=Array.from(c.getContext('2d').getImageData(160,18,1,1).data);
          p.setScrapHidden(true);
          const pxHidden=Array.from(c.getContext('2d').getImageData(160,18,1,1).data);
          p.dispose(); HTMLCanvasElement.prototype.getContext=old;
          return {pxShown,pxHidden};
        }""")
        self.assertNotEqual(fallback["pxShown"][:3], fallback["pxHidden"][:3], fallback)

    def test_tool_preview_3d_flute_distinction_cache_and_pause(self):
        result = self.page.evaluate("""() => {
          const c = document.createElement('canvas');
          c.width = 320;
          c.height = 240;
          document.body.appendChild(c);

          function sig() {
            const tmp = document.createElement('canvas');
            tmp.width = c.width;
            tmp.height = c.height;
            const ctx = tmp.getContext('2d');
            ctx.drawImage(c, 0, 0);
            const data = ctx.getImageData(0, 0, tmp.width, tmp.height).data;
            let hash = 0;
            const colors = new Set();
            for (let i = 0; i < data.length; i += 28) {
              colors.add(data[i] + ',' + data[i + 1] + ',' + data[i + 2]);
              hash = (hash * 31 + data[i] * 3 + data[i + 1] * 5 + data[i + 2] * 7) % 1000003;
            }
            return { hash, unique: colors.size };
          }

          const p = SketToolPreview.createToolPreview(c, {
            mode: '3d',
            boardDepthMm: 18.3,
            tool: {
              id: 'comp_6',
              name: 'Compression 6 mm',
              tool_type: 'compression',
              diameter_mm: 6,
              shank_diameter_mm: 6,
              flute_length_mm: 22,
              cut_direction: 'compression',
              flutes: 2
            }
          });
          const sComp = sig();
          const uploadsAfterInit = p.getState().bufferUploads;
          p.nudgeView(0.4, 0.1);
          p.resetView();
          const uploadsAfterOrbit = p.getState().bufferUploads;

          p.setTool({
            id: 'downcut_6',
            name: 'Down-cut 6 mm',
            tool_type: 'down_cut',
            diameter_mm: 6,
            shank_diameter_mm: 6,
            flute_length_mm: 22,
            cut_direction: 'downcut',
            flutes: 2
          });
          const sDown = sig();
          const uploadsAfterTool = p.getState().bufferUploads;

          p.setTool({
            id: 'endmill_6',
            name: 'Up-cut 6 mm',
            tool_type: 'end_mill',
            diameter_mm: 6,
            shank_diameter_mm: 6,
            flute_length_mm: 22,
            cut_direction: 'upcut',
            flutes: 2
          });
          const sUp = sig();

          p.setBoardDepth(0);
          const sNoBoard = sig();

          p.setPaused(true);
          const pausedState = p.getState();
          p.setPaused(false);
          const resumedState = p.getState();
          p.setVisible(false);
          const hiddenState = p.getState();
          const inlineStyles = document.querySelectorAll('[style]').length;
          p.dispose();
          c.remove();
          return {
            renderer: resumedState.rendererMode,
            sComp,
            sDown,
            sUp,
            sNoBoard,
            uploadsAfterInit,
            uploadsAfterOrbit,
            uploadsAfterTool,
            pausedSpinning: pausedState.spinning,
            resumedSpinning: resumedState.spinning,
            hiddenSpinning: hiddenState.spinning,
            inlineStyles
          };
        }""")
        self.assertEqual(result["renderer"], "webgl")
        self.assertEqual(result["uploadsAfterInit"], 1)
        self.assertEqual(result["uploadsAfterOrbit"], 1)
        self.assertGreater(result["uploadsAfterTool"], 1)
        self.assertGreater(result["sComp"]["unique"], 3)
        self.assertNotEqual(result["sComp"]["hash"], result["sDown"]["hash"])
        self.assertNotEqual(result["sComp"]["hash"], result["sUp"]["hash"])
        self.assertNotEqual(result["sDown"]["hash"], result["sUp"]["hash"])
        self.assertNotEqual(result["sUp"]["hash"], result["sNoBoard"]["hash"])
        self.assertFalse(result["pausedSpinning"])
        self.assertTrue(result["resumedSpinning"])
        self.assertFalse(result["hiddenSpinning"])
        self.assertEqual(result["inlineStyles"], 0)

    def test_diagonal_cut_straightness_and_uniform_kerf(self):
        artifacts = ROOT / ".artifacts" / "panel"
        artifacts.mkdir(parents=True, exist_ok=True)
        result = self.page.evaluate("""() => {
          const c = document.querySelector('#sim');
          const gl = c.getContext('webgl', { preserveDrawingBuffer: true });
          const p = SketSimPlayer.createPlayer({ canvas: c });
          const cam = {
            material: 'plywood_hpl',
            sheets: [{ sheet_index: 0, width_mm: 1220, length_mm: 2440, pieces: [{ thickness_mm: 18 }] }],
            tools: [{ id: 'comp6', tool_type: 'compression', diameter_mm: 6, flute_length_mm: 22, shank_diameter_mm: 6 }],
            toolpaths: [{
              sheet_index: 0, side: 'top', operation: 'profile_outside', tool_id: 'comp6',
              segments: [
                { from: [120, 700, -18.2], to: [120, 1900, -18.2], move_kind: 'cut' },
                { from: [250, 700, -18.2], to: [950, 1190, -18.2], move_kind: 'cut' },
                { from: [250, 1300, -18.2], to: [850, 1900, -18.2], move_kind: 'cut' }
              ]
            }]
          };
          p.load(cam, { sheetIndex: 0, overcut_mm: 0.3 });
          p.seekPercent(100);
          p.setLayer('spoilboard', false);
          p.setLayer('cutter', false);
          p.setLayer('toolpath', false);
          p.setCameraPreset({ preset: 'custom', yaw: 0, pitch: 1.57079, zoom: 10, panX: -10, panY: -275 });
          p.flushDetailNow();

          const buf = new Uint8Array(c.width * c.height * 4);
          gl.readPixels(0, 0, c.width, c.height, gl.RGBA, gl.UNSIGNED_BYTE, buf);

          const leftPts = [], rightPts = [], widths = [];
          for (let y = 70; y < 350; y++) {
            let firstDark = -1, lastDark = -1;
            for (let x = 80; x < 560; x++) {
              const r = buf[(y * c.width + x) * 4];
              if (r < 95) {
                if (firstDark < 0) firstDark = x;
                lastDark = x;
              }
            }
            if (firstDark > 100 && lastDark < 540 && lastDark > firstDark) {
              leftPts.push([y, firstDark]);
              rightPts.push([y, lastDark]);
              widths.push(lastDark - firstDark + 1);
            }
          }

          function maxLineDeviation(pts) {
            const n = pts.length;
            let sy = 0, sx = 0, syy = 0, syx = 0;
            for (const [y, x] of pts) { sy += y; sx += x; syy += y * y; syx += y * x; }
            const denom = n * syy - sy * sy || 1;
            const m = (n * syx - sy * sx) / denom;
            const b = (sx - m * sy) / n;
            let maxDev = 0;
            for (const [y, x] of pts) {
              const dev = Math.abs(x - (m * y + b));
              if (dev > maxDev) maxDev = dev;
            }
            return { n, slope: m, maxDev };
          }

          const leftFit = maxLineDeviation(leftPts);
          const rightFit = maxLineDeviation(rightPts);
          const minW = Math.min(...widths), maxW = Math.max(...widths);

          // Render Iso 3D closeup with spoilboard for visual inspection screenshot.
          p.setLayer('spoilboard', true);
          p.setCameraPreset({ preset: 'custom', yaw: -1.18, pitch: 0.72, zoom: 7.5, panX: -10, panY: -275 });
          p.flushDetailNow();
          const err = gl.getError();
          const stats = p.getRendererStats();
          window.__diagPlayer = p;
          return { err, stats, leftFit, rightFit, minW, maxW, rowCount: widths.length };
        }""")
        self.page.locator("#sim").screenshot(path=str(artifacts / "sim-diagonal-closeup-verified.png"))
        self.page.evaluate("() => { if (window.__diagPlayer) { window.__diagPlayer.dispose(); window.__diagPlayer = null; } }")
        self.assertEqual(result["err"], 0, result)
        self.assertTrue(result["stats"]["detailActive"], result)
        self.assertGreater(result["rowCount"], 120, result)
        self.assertLess(result["leftFit"]["maxDev"], 1.4, result)
        self.assertLess(result["rightFit"]["maxDev"], 1.4, result)
        self.assertLessEqual(result["maxW"] - result["minW"], 2, result)

    def test_curved_hole_and_vbit_sloped_profile(self):
        result = self.page.evaluate("""() => {
          const c = document.querySelector('#sim');
          const gl = c.getContext('webgl', { preserveDrawingBuffer: true });
          const p = SketSimPlayer.createPlayer({ canvas: c });
          const circleSegs = [];
          const cx = 60, cy = 100, rad = 22, steps = 48;
          for (let i = 0; i < steps; i++) {
            const a0 = (i / steps) * Math.PI * 2;
            const a1 = ((i + 1) / steps) * Math.PI * 2;
            circleSegs.push({
              from: [cx + Math.cos(a0) * rad, cy + Math.sin(a0) * rad, -18.2],
              to: [cx + Math.cos(a1) * rad, cy + Math.sin(a1) * rad, -18.2],
              move_kind: 'cut'
            });
          }
          const cam = {
            sheets: [{ sheet_index: 0, width_mm: 200, length_mm: 200, pieces: [{ thickness_mm: 18 }] }],
            tools: [
              { id: 'end6', tool_type: 'end_mill', diameter_mm: 6, flute_length_mm: 22 },
              { id: 'v90', tool_type: 'v_bit', diameter_mm: 12, v_angle_deg: 90, flute_length_mm: 10 }
            ],
            toolpaths: [
              { sheet_index: 0, side: 'top', tool_id: 'end6', segments: circleSegs },
              { sheet_index: 0, side: 'top', tool_id: 'v90', segments: [{ from: [140, 40, -3], to: [140, 160, -3], move_kind: 'cut' }] }
            ]
          };
          p.load(cam, { sheetIndex: 0, overcut_mm: 0.3 });
          p.seekPercent(100);
          p.setLayer('spoilboard', false);
          p.setLayer('cutter', false);
          p.setLayer('toolpath', false);
          p.setCameraPreset('top');

          const k = p.getKernel();
          const gxCenter = Math.round(140 / k.cellW);
          const gyMid = Math.round(100 / k.cellH);
          const idxCenter = gyMid * k.vw + gxCenter;
          const vSdfCenter = k.topSdf[idxCenter] / k.sdfScale;
          const vDepthCenter = k.topVDepth[idxCenter] / k.depthScale;
          const vSlopedCenter = k.topSloped[idxCenter];
          // 4 mm away from V-groove center (3 mm groove half-width): must be OUTSIDE cut (SDF > 0).
          const gxOutside4 = Math.round(144 / k.cellW);
          const vSdfOutside4 = k.topSdf[gyMid * k.vw + gxOutside4] / k.sdfScale;

          const err = gl.getError();
          p.dispose();
          return { err, vSdfCenter, vDepthCenter, vSlopedCenter, vSdfOutside4 };
        }""")
        self.assertEqual(result["err"], 0, result)
        self.assertAlmostEqual(result["vSdfCenter"], -3.0, delta=0.15, msg=result)
        self.assertAlmostEqual(result["vDepthCenter"], 3.0, delta=0.15, msg=result)
        self.assertEqual(result["vSlopedCenter"], 1, result)
        self.assertGreater(result["vSdfOutside4"], 0.5, result)

    def test_diagonal_part_scrap_separation_crisp_edge(self):
        artifacts = ROOT / ".artifacts" / "panel"
        artifacts.mkdir(parents=True, exist_ok=True)
        result = self.page.evaluate("""() => {
          const c = document.querySelector('#sim');
          const gl = c.getContext('webgl', { preserveDrawingBuffer: true });
          const p = SketSimPlayer.createPlayer({ canvas: c });
          const outline = [[300, 500], [920, 820], [820, 1480], [220, 1120]];
          const polySegs = [];
          for (let i = 0; i < outline.length; i++) {
            const a = outline[i], b = outline[(i + 1) % outline.length];
            const mx = (a[0] + b[0]) * 0.5, my = (a[1] + b[1]) * 0.5;
            const dx = b[0] - a[0], dy = b[1] - a[1], len = Math.hypot(dx, dy);
            const ux = dx / len * 6, uy = dy / len * 6;
            polySegs.push({ from: [a[0], a[1], -18.2], to: [mx - ux, my - uy, -18.2], move_kind: 'cut' });
            polySegs.push({ from: [mx - ux, my - uy, -15.0], to: [mx + ux, my + uy, -15.0], move_kind: 'tab' });
            polySegs.push({ from: [mx + ux, my + uy, -18.2], to: [b[0], b[1], -18.2], move_kind: 'cut' });
          }
          const cam = {
            material: 'plywood_hpl',
            sheets: [{ sheet_index: 0, width_mm: 1220, length_mm: 2440, pieces: [{ part_id: 'diag_trap', thickness_mm: 18, outline }] }],
            tools: [{ id: 'comp6', tool_type: 'compression', diameter_mm: 6, flute_length_mm: 22 }],
            toolpaths: [{ sheet_index: 0, side: 'top', operation: 'profile_outside', tool_id: 'comp6', segments: polySegs }]
          };
          p.load(cam, { sheetIndex: 0, overcut_mm: 0.3 });
          p.seekPercent(100);
          p.setLayer('toolpath', false);
          p.setLayer('cutter', false);
          const scrapSt = p.getState().scrap;
          const buildsBefore = p.getRendererStats().stripBuilds;
          p.setScrapSeparation(75);
          const buildsAfterSlide = p.getRendererStats().stripBuilds;
          p.setCameraPreset({ preset: 'custom', yaw: -1.16, pitch: 0.74, zoom: 3.4, panX: -40, panY: -220 });
          p.flushDetailNow();
          const errSlide = gl.getError();
          window.__scrapPlayer = p;
          return {
            separable: scrapSt.separable,
            hasTabs: scrapSt.hasTabs,
            rebuildsDuringSlide: buildsAfterSlide - buildsBefore,
            errSlide
          };
        }""")
        self.page.locator("#sim").screenshot(path=str(artifacts / "sim-diagonal-scrap-verified.png"))
        self.page.evaluate("() => { if (window.__scrapPlayer) { window.__scrapPlayer.dispose(); window.__scrapPlayer = null; } }")
        self.assertTrue(result["separable"], result)
        self.assertTrue(result["hasTabs"], result)
        self.assertEqual(result["rebuildsDuringSlide"], 0, result)
        self.assertEqual(result["errSlide"], 0, result)

    def test_zoom_adaptive_detail_activation_and_restore(self):
        artifacts = ROOT / ".artifacts" / "panel"
        artifacts.mkdir(parents=True, exist_ok=True)
        result = self.page.evaluate("""() => {
          const c = document.querySelector('#sim');
          const gl = c.getContext('webgl', { preserveDrawingBuffer: true });
          const p = SketSimPlayer.createPlayer({ canvas: c });
          const cam = {
            material: 'mdf',
            sheets: [{ sheet_index: 0, width_mm: 1220, length_mm: 2440, pieces: [{ thickness_mm: 18 }] }],
            tools: [{ id: 'end4', tool_type: 'end_mill', diameter_mm: 4, flute_length_mm: 18 }],
            toolpaths: [{
              sheet_index: 0, side: 'top', tool_id: 'end4',
              segments: [
                { from: [320, 620, -18.2], to: [880, 1080, -18.2], move_kind: 'cut' },
                { from: [550, 850, -18.2], to: [550, 850, -18.2], move_kind: 'cut' },
                { from: [480, 740, -6.0], to: [640, 870, -6.0], move_kind: 'cut' }
              ]
            }]
          };
          p.load(cam, { sheetIndex: 0, overcut_mm: 0.3 });
          p.seekPercent(100);
          p.setLayer('toolpath', false);
          p.setLayer('cutter', false);
          const before = p.getRendererStats();

          p.setCameraPreset({ preset: 'custom', yaw: -1.18, pitch: 0.76, zoom: 11.0, panX: -40, panY: -370 });
          p.flushDetailNow();
          const zoomed = p.getRendererStats();
          const errZoom = gl.getError();
          window.__zoomTestPlayer = p;
          return { before, zoomed, errZoom };
        }""")
        self.page.locator("#sim").screenshot(path=str(artifacts / "sim-diagonal-zoom-detail-verified.png"))
        reset_result = self.page.evaluate("""() => {
          if (window.__zoomTestPlayer) {
            window.__zoomTestPlayer.dispose();
            window.__zoomTestPlayer = null;
          }
          const c = document.querySelector('#sim');
          const r = SketSimRenderer.createRenderer(c);
          const k = SketSimKernel.createKernel({
            widthMm: 1220, lengthMm: 2440, thicknessMm: 18,
            toolpaths: [{ segments: [{ from: [320, 620, -18.2], to: [880, 1080, -18.2] }] }]
          });
          k.seekToSegment(0, 1);
          r.setData(k, []);
          r.setCameraPreset({ preset: 'custom', yaw: -1.18, pitch: 0.76, zoom: 11.0, panX: -40, panY: -370 });
          r.flushDetailNow();
          const activeStats = r.getStats();
          r.resetView();
          const resetStats = r.getStats();
          r.dispose();
          return { activeStats, resetStats };
        }""")
        self.assertEqual(result["errZoom"], 0, result)
        self.assertFalse(result["before"]["detailActive"], result)
        self.assertTrue(result["zoomed"]["detailActive"], result)
        self.assertLessEqual(result["zoomed"]["detailCellMm"], 0.56, result)
        self.assertEqual(result["zoomed"]["stripBuilds"], result["before"]["stripBuilds"], result)
        self.assertTrue(reset_result["activeStats"]["detailActive"], reset_result)
        self.assertFalse(reset_result["resetStats"]["detailActive"], reset_result)

    def test_large_sheet_17k_segments_performance(self):
        t0 = time.perf_counter()
        result = self.page.evaluate("""() => {
          const c = document.querySelector('#sim');
          const gl = c.getContext('webgl', { preserveDrawingBuffer: true });
          const p = SketSimPlayer.createPlayer({ canvas: c });
          const segs = [];
          const passZ = [-6, -12, -18.2];
          for (let i = 0; i < 17200; i++) {
            const z = passZ[i % 3];
            const row = Math.floor(i / 40);
            const col = i % 40;
            const x0 = 40 + (col * 28) % 1120;
            const y0 = 40 + (row * 5) % 2320;
            segs.push({ from: [x0, y0, z], to: [x0 + 18, y0 + 12, z], move_kind: 'cut' });
          }
          const tLoad = performance.now();
          p.load({
            sheets: [{ sheet_index: 0, width_mm: 1220, length_mm: 2440, pieces: [{ thickness_mm: 18 }] }],
            tools: [{ id: 'end6', tool_type: 'end_mill', diameter_mm: 6, flute_length_mm: 22 }],
            toolpaths: [{ sheet_index: 0, side: 'top', tool_id: 'end6', segments: segs }]
          }, { sheetIndex: 0, overcut_mm: 0.3 });
          p.seekPercent(100);
          const elapsedMs = performance.now() - tLoad;
          const hud = p.getState();
          const k = p.getKernel();
          const budgetExceeded = k.collisions.some(col => col && col.kind === 'simulation_budget_exceeded');
          const err = gl.getError();
          p.dispose();
          return { totalSegments: hud.totalSegments, elapsedMs, budgetExceeded, err };
        }""")
        wall_ms = (time.perf_counter() - t0) * 1000
        self.assertEqual(result["err"], 0, result)
        self.assertEqual(result["totalSegments"], 17200, result)
        self.assertFalse(result["budgetExceeded"], result)
        self.assertLess(result["elapsedMs"], 2500, result)
        self.assertLess(wall_ms, 5000, result)

    def test_audit_webgl_lod_focus_flip_multiseek_scrap_and_gl_state(self):
        result = self.page.evaluate("""() => {
          const c = document.querySelector('#sim');
          const gl = c.getContext('webgl', { preserveDrawingBuffer: true });
          const countDarkCenter = () => {
            const w = c.width, h = c.height;
            const buf = new Uint8Array(w * h * 4);
            gl.readPixels(0, 0, w, h, gl.RGBA, gl.UNSIGNED_BYTE, buf);
            let dark = 0;
            const x0 = Math.floor(w * 0.35), x1 = Math.floor(w * 0.65);
            const y0 = Math.floor(h * 0.35), y1 = Math.floor(h * 0.65);
            for (let y = y0; y < y1; y++) {
              for (let x = x0; x < x1; x++) {
                const i = (y * w + x) * 4;
                if (buf[i] < 95 && buf[i + 1] < 95) dark++;
              }
            }
            return dark;
          };

          // 1) S5000-17 Focus Mode LOD alignment (large 900x900 focus panel so base cellW > 0.65 and LOD triggers)
          const pf = SketSimPlayer.createPlayer({ canvas: c });
          pf.load({
            material: 'mdf',
            sheets: [{
              sheet_index: 0, width_mm: 1220, length_mm: 2440,
              pieces: [{ part_id: 'p_foc', x_mm: 200, y_mm: 1000, width_mm: 900, height_mm: 900, thickness_mm: 18 }]
            }],
            tools: [{ id: 'end12', tool_type: 'end_mill', diameter_mm: 12, flute_length_mm: 22 }],
            toolpaths: [{
              sheet_index: 0, side: 'top', tool_id: 'end12',
              segments: [{ from: [350, 1450, -18.2], to: [950, 1450, -18.2], move_kind: 'cut' }]
            }]
          }, { sheetIndex: 0, focusPartId: 'p_foc', overcut_mm: 0.3 });
          pf.seekPercent(100);
          pf.setLayer('spoilboard', false); pf.setLayer('cutter', false); pf.setLayer('toolpath', false);
          pf.setCameraPreset({ preset: 'top' });
          pf.setCameraPreset({ preset: 'custom', yaw: 0, pitch: 1.57079, zoom: 6.0, panX: 0, panY: 0 });
          const focusCoarseDark = countDarkCenter();
          pf.flushDetailNow();
          const focusStats = pf.getRendererStats();
          const focusDetailDark = countDarkCenter();
          const focusErr = gl.getError();
          pf.dispose();

          // 2) S5000-16 Bottom Flip LOD parity + S5000-20 mixed lines/points GL error
          // Cut on bottom side at sheet X=[180..380], Y=1220; flipAxis='x' moves it to X=[840..1040].
          const pb = SketSimPlayer.createPlayer({ canvas: c });
          pb.load({
            material: 'mdf',
            sheets: [{ sheet_index: 0, width_mm: 1220, length_mm: 2440, pieces: [{ thickness_mm: 18 }] }],
            tools: [{ id: 'end16', tool_type: 'end_mill', diameter_mm: 16, flute_length_mm: 22 }],
            toolpaths: [
              { sheet_index: 0, side: 'top', tool_id: 'end16', segments: [{ from: [100, 100, -4], to: [200, 100, -4], move_kind: 'cut' }] },
              { sheet_index: 0, side: 'bottom', tool_id: 'end16', segments: [{ from: [180, 1220, -18.2], to: [380, 1220, -18.2], move_kind: 'cut' }] }
            ],
            sim_reports: [{ sheet_index: 0, side: 'bottom', collisions: [{ pass_id: 'pass_1', side: 'bottom', seg_index: 0, position_mm: [280, 1220, 0] }] }]
          }, { sheetIndex: 0, combinedDoubleSided: true, flipAxis: 'x', overcut_mm: 0.3 });
          pb.seekPercent(100);
          pb.setLayer('spoilboard', false); pb.setLayer('cutter', false); pb.setLayer('toolpath', false);
          // After sim_kernel flip + WebGL flip, bottom cut [180..380] appears at panX = -330 (x = 280), while +330 stays solid.
          pb.setCameraPreset({ preset: 'custom', yaw: 0, pitch: 1.57079, zoom: 6.0, panX: -330, panY: 0 });
          const bottomCoarseDark = countDarkCenter();
          pb.flushDetailNow();
          const bottomStats = pb.getRendererStats();
          const bottomDetailDark = countDarkCenter();
          // Also draw with lines/points active to check S5000-20 mixed shader attributes
          pb.setLayer('toolpath', true); pb.setLayer('collisions', true);
          pb.renderFrame && pb.renderFrame();
          const bottomErr = gl.getError();
          pb.dispose();

          // 3) S5000-18 Multi-seek before render + S5000-41 non-sticky forceDetail + S5000-42 scrap mask clear + S5000-61 zoom-out release
          const k = SketSimKernel.createKernel({
            widthMm: 1000, lengthMm: 2000, thicknessMm: 18,
            toolpaths: [{
              side: 'top',
              tool: { id: 'e12', tool_type: 'end_mill', diameter_mm: 12 },
              segments: [
                { from: [400, 200, -18.2], to: [600, 200, -18.2], move_kind: 'cut' },
                { from: [400, 1750, -18.2], to: [600, 1750, -18.2], move_kind: 'cut' }
              ]
            }]
          });
          const r = SketSimRenderer.createRenderer(c);
          r.setCameraPreset({ preset: 'top' });
          r.setData(k, []);
          k.seekToSegment(0, 1);
          k.seekToSegment(1, 1); // 2 forward seeks before renderFrame!
          r.renderFrame({ progress: 1, layers: { spoilboard: false, toolpath: false, cutter: false } });
          const w = c.width, h = c.height;
          const mbuf = new Uint8Array(w * h * 4);
          gl.readPixels(0, 0, w, h, gl.RGBA, gl.UNSIGNED_BYTE, mbuf);
          let lowDark = 0, highDark = 0;
          for (let x = Math.floor(w * 0.4); x < Math.floor(w * 0.6); x++) {
            for (let y = Math.floor(h * 0.05); y < Math.floor(h * 0.3); y++) {
              const i = (y * w + x) * 4;
              if (mbuf[i] < 95 && mbuf[i + 1] < 95) lowDark++;
            }
            for (let y = Math.floor(h * 0.7); y < Math.floor(h * 0.95); y++) {
              const i = (y * w + x) * 4;
              if (mbuf[i] < 95 && mbuf[i + 1] < 95) highDark++;
            }
          }

          // S5000-41: flushDetailNow() once, then pan away -> must NOT stay synchronous detailActive
          r.setCameraPreset({ preset: 'custom', yaw: 0, pitch: 1.57079, zoom: 5.0, panX: 0, panY: 0 });
          r.flushDetailNow();
          const detailAfterFlush = r.getStats().detailActive;
          r.setCameraPreset({ preset: 'custom', yaw: 0, pitch: 1.57079, zoom: 5.0, panX: 450, panY: 700 });
          const detailAfterPan = r.getStats().detailActive;

          // S5000-42: set scrap mask then clear it while detailActive
          r.setCameraPreset({ preset: 'custom', yaw: 0, pitch: 1.57079, zoom: 5.0, panX: 0, panY: 0 });
          r.flushDetailNow();
          r.setScrapState({ mask: k.partMask, hidden: true });
          r.setScrapState({ mask: null, hidden: false });
          const maskClearedActive = r.getStats().detailActive;

          // S5000-61: zoom out drops detail
          r.setCameraPreset({ zoom: 1.0 });
          const detailAfterZoomOut = r.getStats().detailActive;
          const finalErr = gl.getError();
          r.dispose();

          return {
            focusStats, focusCoarseDark, focusDetailDark, focusErr,
            bottomStats, bottomCoarseDark, bottomDetailDark, bottomErr,
            lowDark, highDark,
            detailAfterFlush, detailAfterPan,
            maskClearedActive, detailAfterZoomOut, finalErr
          };
        }""")
        self.assertEqual(result["focusErr"], 0, result)
        self.assertEqual(result["bottomErr"], 0, result)
        self.assertEqual(result["finalErr"], 0, result)
        self.assertTrue(result["focusStats"]["detailActive"], result)
        self.assertGreater(result["focusCoarseDark"], 5, result)
        self.assertGreater(result["focusDetailDark"], 5, result)
        self.assertTrue(result["bottomStats"]["detailActive"], result)
        self.assertGreater(result["bottomCoarseDark"], 5, result)
        self.assertGreater(result["bottomDetailDark"], 5, result)
        self.assertGreater(result["lowDark"], 2, result)
        self.assertGreater(result["highDark"], 2, result)
        self.assertTrue(result["detailAfterFlush"], result)
        self.assertFalse(result["detailAfterPan"], result)
        self.assertTrue(result["maskClearedActive"], result)
        self.assertFalse(result["detailAfterZoomOut"], result)

    def test_webgl_preseek_scrap_reset_camera_clamp_inspect_and_lod_guards(self):
        result = self.page.evaluate("""async () => {
          const c = document.querySelector('#sim');
          const gl = c.getContext('webgl', { preserveDrawingBuffer: true });
          let maxAttribQueriesDuringInit = 0;
          let maxAttribQueriesDuringDraw = 0;
          let inDraw = false;
          const origGetParam = gl.getParameter.bind(gl);
          gl.getParameter = function (pname) {
            if (pname === gl.MAX_VERTEX_ATTRIBS) {
              if (inDraw) maxAttribQueriesDuringDraw++;
              else maxAttribQueriesDuringInit++;
            }
            return origGetParam(pname);
          };

          const r = SketSimRenderer.createRenderer(c);

          // S50K-13: pre-seek currentSegIndex=-1 must NOT carve Segment 0 in detail mesh.
          const kPre = SketSimKernel.createKernel({
            widthMm: 1220, lengthMm: 2440, thicknessMm: 18,
            toolpaths: [{
              side: 'top',
              tool: { id: 'e12', tool_type: 'end_mill', diameter_mm: 12 },
              segments: [{ from: [450, 1220, -18.2], to: [770, 1220, -18.2], move_kind: 'cut' }]
            }]
          });
          r.setData(kPre, []);
          r.setCameraPreset({ preset: 'custom', yaw: 0, pitch: 1.57079, zoom: 6.0, panX: 0, panY: 0 });
          r.renderFrame({
            currentSegIndex: -1,
            layers: { stock: true, spoilboard: false, toolpath: false, cutter: false },
            forceDetail: true
          });
          const preDetailActive = r.getStats().detailActive;
          const bufPre = new Uint8Array(c.width * c.height * 4);
          gl.readPixels(0, 0, c.width, c.height, gl.RGBA, gl.UNSIGNED_BYTE, bufPre);
          let preDarkCutPixels = 0;
          const cx0 = Math.floor(c.width * 0.4), cx1 = Math.floor(c.width * 0.6);
          const cy0 = Math.floor(c.height * 0.4), cy1 = Math.floor(c.height * 0.6);
          for (let y = cy0; y < cy1; y++) {
            for (let x = cx0; x < cx1; x++) {
              const idx = (y * c.width + x) * 4;
              if (bufPre[idx] < 95 && bufPre[idx + 1] < 95) preDarkCutPixels++;
            }
          }

          // S50K-14: setData resets state.scrap across sheets.
          r.setScrapState({ hidden: true, offsetX: 120, offsetY: 50, offsetZ: 20, dragMode: true, mask: new Uint8Array(4) });
          const kNext = SketSimKernel.createKernel({
            widthMm: 600, lengthMm: 600, thicknessMm: 18,
            toolpaths: [{ side: 'top', segments: [{ from: [100, 100, -5], to: [500, 100, -5], move_kind: 'cut' }] }]
          });
          kNext.seekToSegment(0, 1);
          r.setData(kNext, []);
          const scrapAfterSetData = r.getScrapState();

          // S50K-32: setCameraPreset clamps zoom & pitch (zoom=0 must not produce blank canvas/Infinity).
          r.setCameraPreset({ preset: 'custom', yaw: -1.1, pitch: -99, zoom: 0, panX: 0, panY: 0 });
          const clampNegErr = gl.getError();
          r.setCameraPreset({ preset: 'custom', yaw: -1.1, pitch: 99, zoom: 0, panX: 0, panY: 0 });
          const bufClamp = new Uint8Array(c.width * c.height * 4);
          gl.readPixels(0, 0, c.width, c.height, gl.RGBA, gl.UNSIGNED_BYTE, bufClamp);
          let nonBgPixels = 0;
          for (let i = 0; i < bufClamp.length; i += 4) {
            if (bufClamp[i] > 35 || bufClamp[i + 1] > 35 || bufClamp[i + 2] > 45) nonBgPixels++;
          }
          const clampErr = gl.getError() || clampNegErr;

          // S50K-33: inspectStock returns null on NaN/Inf coords or 0-size canvas.
          r.setCameraPreset('measure');
          const inspectNaN = r.inspectStock(NaN, 100);
          const inspectInf = r.inspectStock(100, Infinity);
          const origDisplay = c.style.display;
          c.style.display = 'none';
          const inspectZeroCanvas = r.inspectStock(100, 100);
          c.style.display = origDisplay;

          // S50K-62: drawLines must NOT call gl.getParameter(MAX_VERTEX_ATTRIBS) inside renderFrame.
          r.setCameraPreset('iso');
          inDraw = true;
          r.renderFrame({
            currentSegIndex: 0,
            layers: { stock: true, spoilboard: true, toolpath: true, rapids: true, collisions: true, cutter: false },
            collisions: [{ position_mm: [200, 200, 0] }]
          });
          inDraw = false;

          // S50K-34: LOD timer must bail when stock layer hidden or fallback activated.
          const kLod = SketSimKernel.createKernel({
            widthMm: 1220, lengthMm: 2440, thicknessMm: 18,
            toolpaths: [{ side: 'top', segments: [{ from: [200, 200, -10], to: [800, 200, -10], move_kind: 'cut' }] }]
          });
          kLod.seekToSegment(0, 1);
          r.setData(kLod, []);
          r.setCameraPreset({ preset: 'custom', yaw: 0, pitch: 1.57079, zoom: 5.0, panX: 0, panY: 0 });
          r.renderFrame({ layers: { stock: false, spoilboard: false, toolpath: false, cutter: false } });
          await new Promise(res => setTimeout(res, 220));
          const detailAfterStockHidden = r.getStats().detailActive;

          r.setCameraPreset({ preset: 'custom', yaw: 0, pitch: 1.57079, zoom: 5.0, panX: 0, panY: 0 });
          r.renderFrame({ layers: { stock: true, spoilboard: false, toolpath: false, cutter: false } });
          c.dispatchEvent(new Event('webglcontextlost'));
          await new Promise(res => setTimeout(res, 220));
          const statsAfterLost = r.getStats();

          const finalErr = gl.getError();
          gl.getParameter = origGetParam;
          r.dispose();
          return {
            preDetailActive, preDarkCutPixels,
            scrapAfterSetData,
            nonBgPixels, clampErr,
            inspectNaN, inspectInf, inspectZeroCanvas,
            maxAttribQueriesDuringInit, maxAttribQueriesDuringDraw,
            detailAfterStockHidden, statsAfterLost, finalErr
          };
        }""")
        self.assertTrue(result["preDetailActive"], result)
        self.assertEqual(result["preDarkCutPixels"], 0, result)
        self.assertEqual(
            result["scrapAfterSetData"],
            {"offsetX": 0, "offsetY": 0, "offsetZ": 0, "hidden": False, "dragMode": False},
            result,
        )
        self.assertGreater(result["nonBgPixels"], 400, result)
        self.assertEqual(result["clampErr"], 0, result)
        self.assertIsNone(result["inspectNaN"], result)
        self.assertIsNone(result["inspectInf"], result)
        self.assertIsNone(result["inspectZeroCanvas"], result)
        self.assertEqual(result["maxAttribQueriesDuringInit"], 1, result)
        self.assertEqual(result["maxAttribQueriesDuringDraw"], 0, result)
        self.assertFalse(result["detailAfterStockHidden"], result)
        self.assertEqual(result["statsAfterLost"]["mode"], "canvas2d", result)
        self.assertFalse(result["statsAfterLost"]["detailActive"], result)
        self.assertEqual(result["finalErr"], 0, result)

    def test_sim_kernel_parity_collisions_sloped_ramps_and_sheet_reports(self):
        result = self.page.evaluate("""() => {
          const K = SketSimKernel;
          const P = SketSimPlayer;
          const c = document.querySelector('#sim');

          // S50K-15: sub-cell 1.5mm rapid crash & cut on 1220x2440 + ball_nose retract parity
          const kSubRapid = K.createKernel({
            widthMm: 1220, lengthMm: 2440, thicknessMm: 18,
            tools: [{ id: 't15', tool_type: 'end_mill', diameter_mm: 1.5, flute_length_mm: 12 }],
            toolpaths: [{ id: 'p1', tool_id: 't15', segments: [{ from: [100, 100, -10], to: [100, 200, -10], move_kind: 'rapid' }] }]
          });
          kSubRapid.seekToSegment(0, 1);
          const subRapidHit = kSubRapid.collisions.some(col => col.kind === 'rapid_collision');

          const kSubCut = K.createKernel({
            widthMm: 1220, lengthMm: 2440, thicknessMm: 18,
            tools: [{ id: 't15', tool_type: 'end_mill', diameter_mm: 1.5, flute_length_mm: 12 }],
            toolpaths: [{ id: 'p1', tool_id: 't15', segments: [{ from: [100, 100, -10], to: [100, 200, -10], move_kind: 'cut' }] }]
          });
          kSubCut.seekToSegment(0, 1);
          let subCutMax = 0;
          for (let i = 0; i < kSubCut.topDepths.length; i++) if (kSubCut.topDepths[i] > subCutMax) subCutMax = kSubCut.topDepths[i];

          const kBallRet = K.createKernel({
            widthMm: 100, lengthMm: 100, thicknessMm: 18,
            tools: [{ id: 'b12', tool_type: 'ball_nose', diameter_mm: 12, flute_length_mm: 20 }],
            toolpaths: [{
              id: 'p1', tool_id: 'b12',
              segments: [
                { from: [50, 50, -6], to: [50, 50, -6], move_kind: 'cut' },
                { from: [50, 50, -6], to: [50.02, 50, 5], move_kind: 'rapid' }
              ]
            }]
          });
          kBallRet.seekToSegment(1, 1);
          const ballRetractFalseHit = kBallRet.collisions.some(col => col.kind === 'rapid_collision');

          // S100K-126: narrow sheet 0.5x2440 directional stepping
          const narrowSegs = [];
          for (let i = 0; i < 1500; i++) narrowSegs.push({ from: [0.25, 0, -2], to: [0.25, 2440, -2], move_kind: 'cut' });
          const kNarrow = K.createKernel({ widthMm: 0.5, lengthMm: 2440, thicknessMm: 18, toolpaths: [{ id: 'pn', segments: narrowSegs }] });
          kNarrow.seekToSegment(narrowSegs.length - 1, 1);
          const narrowBudgetHit = kNarrow.collisions.some(col => col.kind === 'simulation_budget_exceeded');

          // S50K-16: Z-ramp flank search for sloped tools
          const kRampDown = K.createKernel({
            widthMm: 100, lengthMm: 100, thicknessMm: 18,
            tools: [{ id: 'b12', tool_type: 'ball_nose', diameter_mm: 12, flute_length_mm: 20 }],
            toolpaths: [{ id: 'p1', tool_id: 'b12', segments: [{ from: [20, 50, 0], to: [24, 50, -10], move_kind: 'cut' }] }]
          });
          kRampDown.seekToSegment(0, 1);
          const gxR = Math.floor(20 / kRampDown.cellW), gyR = Math.floor(50 / kRampDown.cellH);
          const rampDownDepth = kRampDown.topDepths[gyR * kRampDown.gridW + gxR] / kRampDown.depthScale;

          const kVRamp = K.createKernel({
            widthMm: 100, lengthMm: 100, thicknessMm: 18,
            tools: [{ id: 'v12', tool_type: 'v_bit', diameter_mm: 12, v_angle_deg: 90, flute_length_mm: 20 }],
            toolpaths: [{
              id: 'pv', tool_id: 'v12',
              segments: [
                { from: [20, 50, 0], to: [23, 50, -10], move_kind: 'cut' },
                { from: [20, 50, -6.5], to: [20, 50, 5], move_kind: 'rapid' }
              ]
            }]
          });
          kVRamp.seekToSegment(1, 1);
          const vRampFalseRapid = kVRamp.collisions.some(col => col.kind === 'rapid_collision');

          // S50K-17: sheetIndex >= 1 with omitted sheet_index + empty pass_id side isolation
          const p = P.createPlayer({ canvas: c });
          p.load({
            sheets: [
              { sheet_index: 0, width_mm: 100, length_mm: 100, pieces: [{ thickness_mm: 18 }] },
              { sheet_index: 1, width_mm: 100, length_mm: 100, pieces: [{ thickness_mm: 18 }] }
            ],
            toolpaths: [
              { id: 'tp_top', side: 'top', segments: [{ from: [10, 10, -2], to: [20, 10, -2] }, { from: [20, 10, -2], to: [30, 10, -2] }] },
              { id: 'tp_bot', side: 'bottom', segments: [{ from: [10, 10, -2], to: [20, 10, -2] }] }
            ],
            sim_reports: [
              { sheet_index: 1, side: 'bottom', collisions: [{ kind: 'simulation_budget_exceeded', pass_id: '', side: 'bottom', seg_index: 0 }] },
              { sheet_index: 1, side: 'top', collisions: [{ kind: 'rapid_collision', pass_id: 'tp_top', side: 'top', seg_index: 1, position_mm: [20, 10, -2] }] }
            ]
          }, { sheetIndex: 1, side: 'top' });
          const omittedSheetIdx = p.getKernel().passes[0].sheetIndex;
          const jump1 = p.jumpToNextCollision();
          const jump2 = p.jumpToNextCollision();
          p.dispose();

          // S50K-35: V-bit upward ramp shank_gouge + rapid retract guard
          const kVUp = K.createKernel({
            widthMm: 100, lengthMm: 100, thicknessMm: 18,
            tools: [{ id: 'v12', tool_type: 'v_bit', diameter_mm: 12, v_angle_deg: 90, flute_length_mm: 20 }],
            toolpaths: [{ id: 'p1', tool_id: 'v12', segments: [{ from: [50, 50, -8], to: [60, 50, -2], move_kind: 'cut' }] }]
          });
          kVUp.seekToSegment(0, 1);
          const vUpShank = kVUp.collisions.some(col => col.kind === 'shank_gouge');

          const kVRet = K.createKernel({
            widthMm: 100, lengthMm: 100, thicknessMm: 18,
            tools: [{ id: 'v12', tool_type: 'v_bit', diameter_mm: 12, v_angle_deg: 90, flute_length_mm: 20 }],
            toolpaths: [{ id: 'p1', tool_id: 'v12', segments: [{ from: [50, 50, -8], to: [50, 50, 5], move_kind: 'rapid' }] }]
          });
          kVRet.seekToSegment(0, 0.1);
          const vRetractShank = kVRet.collisions.some(col => col.kind === 'shank_gouge');

          // S50K-36: unified budget + break before unmonitored carve
          const budSegs = [];
          for (let i = 0; i < 4100; i++) budSegs.push({ from: [10, 500, -5], to: [990, 500, -5], move_kind: 'cut' });
          budSegs.push({ from: [10, 100, -25], to: [990, 100, -25], move_kind: 'cut' });
          const kBud = K.createKernel({ widthMm: 1000, lengthMm: 1000, thicknessMm: 18, toolpaths: [{ id: 'pb', segments: budSegs }] });
          kBud.seekToSegment(budSegs.length - 1, 1);
          const budTriggered = kBud.collisions.some(col => col.kind === 'simulation_budget_exceeded');
          const budSpoilMissed = kBud.collisions.some(col => col.kind === 'spoilboard_hit');
          const budCarvedHalted = kBud.topDepths[Math.floor(100 / kBud.cellH) * kBud.gridW + Math.floor(500 / kBud.cellW)];

          // S50K-37: rapid sheet_oob + per-pass dedup
          const kOob = K.createKernel({
            widthMm: 100, lengthMm: 100, thicknessMm: 18,
            toolpaths: [{
              id: 'poob',
              segments: [
                { from: [-5, 50, -2], to: [20, 50, -2], move_kind: 'rapid' },
                { from: [-5, 60, -2], to: [20, 60, -2], move_kind: 'cut' }
              ]
            }]
          });
          kOob.seekToSegment(1, 1);
          const oobs = kOob.collisions.filter(col => col.kind === 'sheet_oob');

          // S50K-55: g0 feed 3000, v_bit v_angle_deg<=0 -> 0, tapered_ball default 5.26, NaN coords -> budget error
          const kG0 = K.createKernel({
            widthMm: 100, lengthMm: 100, thicknessMm: 18,
            toolpaths: [{ id: 'pg0', segments: [{ from: [10, 10, 5], to: [60, 10, 5], move_kind: 'g0' }] }]
          });
          const g0Elapsed = kG0.seekToSegment(0, 1).elapsedSec;
          const vZeroOff = K.toolZOffset({ tool_type: 'v_bit', diameter_mm: 12, v_angle_deg: 0 }, 3);
          const taperZeroOff = K.toolZOffset({ tool_type: 'tapered_ball', diameter_mm: 12, v_angle_deg: 0 }, 3);
          const kNaN = K.createKernel({
            widthMm: 100, lengthMm: 100, thicknessMm: 18,
            toolpaths: [{ id: 'pnan', segments: [{ from: [NaN, 10, 5], to: [20, 10, 5], move_kind: 'cut' }] }]
          });
          const nanRes = kNaN.seekToSegment(0, 1);
          const nanBudgetHit = kNaN.collisions.some(col => col.kind === 'simulation_budget_exceeded');

          return {
            subRapidHit, subCutMax, ballRetractFalseHit, narrowBudgetHit,
            rampDownDepth, vRampFalseRapid,
            omittedSheetIdx, jump1Pass: jump1 && jump1.pass_id, jump1Seg: jump1 && jump1.segIndex, jump2,
            vUpShank, vRetractShank,
            budTriggered, budSpoilMissed, budCarvedHalted,
            oobCount: oobs.length, oobSeg: oobs[0] && oobs[0].segIndex,
            g0Elapsed, vZeroOff, taperZeroOff, nanBudgetHit, nanElapsedFinite: isFinite(nanRes.elapsedSec)
          };
        }""")
        self.assertTrue(result["subRapidHit"], result)
        self.assertEqual(result["subCutMax"], 1000, result)
        self.assertFalse(result["ballRetractFalseHit"], result)
        self.assertFalse(result["narrowBudgetHit"], result)
        self.assertGreater(result["rampDownDepth"], 7.5, result)
        self.assertFalse(result["vRampFalseRapid"], result)
        self.assertIsNone(result["omittedSheetIdx"], result)
        self.assertEqual(result["jump1Pass"], "tp_top", result)
        self.assertEqual(result["jump1Seg"], 1, result)
        self.assertIsNone(result["jump2"], result)
        self.assertTrue(result["vUpShank"], result)
        self.assertFalse(result["vRetractShank"], result)
        self.assertTrue(result["budTriggered"], result)
        self.assertFalse(result["budSpoilMissed"], result)
        self.assertEqual(result["budCarvedHalted"], 0, result)
        self.assertEqual(result["oobCount"], 1, result)
        self.assertEqual(result["oobSeg"], 0, result)
        self.assertAlmostEqual(result["g0Elapsed"], 1.0, delta=1e-5, msg=result)
        self.assertEqual(result["vZeroOff"], 0, result)
        self.assertGreater(result["taperZeroOff"], 5.0, result)
        self.assertTrue(result["nanBudgetHit"], result)
        self.assertTrue(result["nanElapsedFinite"], result)

    def test_r10_r11_r12_r13_kernel_and_player_contracts(self):
        result = self.page.evaluate("""() => {
          const K = SketSimKernel;
          const P = SketSimPlayer;
          const c = document.querySelector('#sim');

          // R10: (a) forstner_35 vertical plunge clears head first -> NO shank_gouge;
          // (b) Ø10 shank rapid plunge into pre-drilled Ø5 hole triggers shank_gouge.
          const kForstner = K.createKernel({
            widthMm: 120, lengthMm: 120, thicknessMm: 24,
            tools: [{ id: 'f35', tool_type: 'forstner', diameter_mm: 35, shank_diameter_mm: 10, flute_length_mm: 12 }],
            toolpaths: [{
              id: 'pf', sheet_index: 0, side: 'top', tool_id: 'f35',
              segments: [{ from: [60, 60, 5], to: [60, 60, -18], move_kind: 'plunge', feed_mm_min: 300 }]
            }]
          });
          kForstner.seekToSegment(0, 1);
          const forstnerShankHits = kForstner.collisions.filter(col => col.kind === 'shank_gouge').length;

          const kRapidShank = K.createKernel({
            widthMm: 120, lengthMm: 120, thicknessMm: 24,
            tools: [
              { id: 'd5clean', tool_type: 'drill', diameter_mm: 5, shank_diameter_mm: 5, flute_length_mm: 20 },
              { id: 'd5wide', tool_type: 'drill', diameter_mm: 5, shank_diameter_mm: 10, flute_length_mm: 10 }
            ],
            toolpaths: [
              {
                id: 'pr_cut', sheet_index: 0, side: 'top', tool_id: 'd5clean',
                segments: [
                  { from: [60, 60, 5], to: [60, 60, -16], move_kind: 'cut', feed_mm_min: 300 },
                  { from: [60, 60, -16], to: [60, 60, 5], move_kind: 'rapid' }
                ]
              },
              {
                id: 'pr_rapid', sheet_index: 0, side: 'top', tool_id: 'd5wide',
                segments: [
                  { from: [60, 60, 5], to: [60, 60, -16], move_kind: 'rapid' }
                ]
              }
            ]
          });
          kRapidShank.seekToSegment(2, 1);
          const rapidShankList = kRapidShank.collisions.filter(col => col.kind === 'shank_gouge');
          const rapidShankHits = rapidShankList.filter(col => col.passId === 'pr_rapid').length;
          const cleanCutShankHits = rapidShankList.filter(col => col.passId === 'pr_cut').length;

          // R11: tapered_ball uses max(diameter_mm, shank_diameter_mm)*0.5 envelope cleanly.
          const tbTool = { id: 'tb', tool_type: 'tapered_ball', diameter_mm: 2, shank_diameter_mm: 6, tip_radius_mm: 1, v_angle_deg: 5.26, flute_length_mm: 25 };
          const tbOff2 = K.toolZOffset(tbTool, 2.0);
          const kTb = K.createKernel({
            widthMm: 100, lengthMm: 100, thicknessMm: 20,
            tools: [tbTool],
            toolpaths: [{ id: 'ptb', sheet_index: 0, side: 'top', tool_id: 'tb', segments: [{ from: [20, 50, -15], to: [80, 50, -15], move_kind: 'cut', feed_mm_min: 1000 }] }]
          });
          kTb.seekToSegment(0, 1);
          const tbOffCenterDepth = kTb.topDepths[Math.round(52.2 / kTb.cellH) * kTb.gridW + Math.round(50 / kTb.cellW)] / kTb.depthScale;

          // R12: player reflects aborted state & clamps progress/index below 100%.
          const manySegs = [];
          for (let i = 0; i < 4100; i++) {
            const y = 10 + (i % 80);
            manySegs.push({ from: [10, y, -5], to: [990, y, -5], move_kind: 'cut', feed_mm_min: 1200 });
          }
          const player = P.createPlayer({ canvas: c });
          player.load({
            sheets: [{ sheet_index: 0, width_mm: 1000, length_mm: 1000, pieces: [{ thickness_mm: 18 }] }],
            tools: [{ id: 'end6', tool_type: 'end_mill', diameter_mm: 6, flute_length_mm: 22 }],
            toolpaths: [{ sheet_index: 0, side: 'top', tool_id: 'end6', segments: manySegs }]
          }, { sheetIndex: 0 });
          player.seekPercent(100);
          const st12 = player.getState();
          const kSt12 = player.getKernel().getSeekState();
          player.dispose();

          // R13: extreme finite coordinates [-1e308, 1e308] never produce NaN/Infinity elapsedSec.
          const kExtreme = K.createKernel({
            widthMm: 100, lengthMm: 100, thicknessMm: 18,
            toolpaths: [{ id: 'pext', segments: [{ from: [-1e308, 10, -2], to: [1e308, 10, -2], move_kind: 'cut', feed_mm_min: 1000 }] }]
          });
          const extRes = kExtreme.seekToSegment(0, 1);

          return {
            forstnerShankHits, rapidShankHits, cleanCutShankHits,
            tbOff2, tbOffCenterDepth,
            aborted12: st12.aborted, playing12: st12.playing, idx12: st12.currentSegIndex, pct12: st12.percent, kAborted12: kSt12.aborted,
            extFinite: isFinite(extRes.elapsedSec), extAborted: extRes.aborted,
            extBud: kExtreme.collisions.some(col => col.kind === 'simulation_budget_exceeded')
          };
        }""")
        self.assertEqual(result["forstnerShankHits"], 0, result)
        self.assertEqual(result["cleanCutShankHits"], 0, result)
        self.assertGreaterEqual(result["rapidShankHits"], 1, result)
        self.assertGreater(result["tbOff2"], 5.0, result)
        self.assertGreater(result["tbOffCenterDepth"], 0.0, result)
        self.assertTrue(result["aborted12"], result)
        self.assertTrue(result["kAborted12"], result)
        self.assertFalse(result["playing12"], result)
        self.assertLess(result["idx12"], 4099, result)
        self.assertLess(result["pct12"], 100.0, result)
        self.assertTrue(result["extFinite"], result)
        self.assertTrue(result["extAborted"], result)
        self.assertTrue(result["extBud"], result)


if __name__ == "__main__":
    unittest.main(verbosity=2)
