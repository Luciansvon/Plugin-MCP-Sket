"""Headless Chromium regression checks for the CNC simulation modules.

Run with: uv run --with playwright python plugins/sket-cnc/tests/test_renderer.py
"""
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
          r.setCameraPreset('bottom');
          r.renderFrame(Object.assign({side:'bottom'},frame));
          const bottomPixel=new Uint8Array(4); gl.readPixels(320,210,1,1,gl.RGBA,gl.UNSIGNED_BYTE,bottomPixel);
          const err=gl.getError(); r.dispose();
          return {available:true,mode:r.mode,topPixel:Array.from(topPixel),bottomPixel:Array.from(bottomPixel),err};
        }""")
        self.assertTrue(webgl["available"], "headless Chromium did not expose WebGL")
        self.assertEqual(webgl["err"], 0)
        self.assertGreater(max(webgl["topPixel"][:3]), 20)
        self.assertGreater(max(webgl["bottomPixel"][:3]), 20)
        self.assertNotEqual(webgl["topPixel"][:3], webgl["bottomPixel"][:3])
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


if __name__ == "__main__":
    unittest.main(verbosity=2)
