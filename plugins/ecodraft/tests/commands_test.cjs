
"use strict";

const assert = require("node:assert/strict");
global.window = global;
require("../src/ecodraft/ui/geometry.js");
require("../src/ecodraft/ui/document.js");
require("../src/ecodraft/ui/commands.js");
const G = window.EcoGeometry;
const D = window.EcoDocument;
const { Commands, ALIASES } = window.EcoCommands;

const sheet = { id:"fixture", title:"A3", width:420, height:297, views:[], marks:[] };
const doc = D.normalize({ schema_version:1, options:{}, project:"Fixture", sheets:[sheet] });
let selected = [];
let viewport = null;
let note = "";
let changes = 0;
const tool = new Commands({
  sheet:()=>sheet, doc:()=>doc, viewport:()=>viewport, selection:()=>selected, layer:()=>"02_VISIBLE",
  params:()=>({distance:2,note:"Fixture",symbol:"grain",block:"Uji"}), refresh:()=>{},
  commit:(_label, mutate)=>{ changes++;mutate(); }, note:value=>{note=value;}
});
const near=(value,target)=>assert.ok(Math.abs(value-target)<1e-6, [value,target]);
const execute=(id,points=[])=>{tool.run(id);for (const point of points)tool.pick(point);};

near(G.calculate("1200/3+2cm-(5+5)"),410);
assert.throws(()=>G.calculate("window.alert(99)"));
assert.deepEqual(G.coordinate("@(50+10),25",[20,5],0),[80,30]);
execute("REC",[[20,20],[60,50]]);
execute("POL 5",[[50,60],[60,60]]);
execute("A",[[20,70],[30,80],[40,70]]);
near(sheet.marks.at(-1).r,10);
execute("C 3P",[[10,5],[20,5],[15,10]]);
near(sheet.marks.at(-1).r,5);
execute("EL",[[40,40],[50,40],[40,46]]);
assert.equal(sheet.marks.at(-1).kind,"ellipse");
execute("SPL",[[0,0],[1,2],[8,9]]);
tool.finish();
assert.ok(sheet.marks.at(-1).points.length>12);
execute("PL ARC",[[1,2],[3,4],[4,2],[6,8]]);
tool.finish();
assert.equal(sheet.marks.at(-2).kind,"arc");
execute("XL",[[5,5],[8,9]]);
assert.equal(sheet.marks.at(-1).layer,"99_DEFPOINTS");
execute("MT Paragraf|dua",[[20,100]]);
assert.equal(sheet.marks.at(-1).text,"dua");
execute("TABLE 4 3",[[20,110],[80,155]]);
execute("REVCLOUD A",[[20,155],[60,170]]);
execute("SYMBOL edge",[[30,140]]);

D.addMarkup(sheet,[G.line([0,0],[20,0]),G.line([20,0],[20,15])]);
selected=sheet.marks.slice(-2);
const before=changes;
execute("F 3");
assert.equal(changes,before+1);
const curve=sheet.marks.at(-1);
near(curve.r,3);
selected=sheet.marks.slice(-3,-1);
execute("M",[[0,0],[10,10]]);
near(sheet.marks.at(-1).b[0],30);
selected=[sheet.marks.at(-1)];
execute("CO",[[0,0],[20,0]]);
assert.equal(sheet.marks.at(-1).a[0],sheet.marks.at(-2).a[0]+20);
selected=[sheet.marks.at(-1)];
execute("O 2",[[55,30]]);
assert.equal(sheet.marks.at(-1).kind,"line");

D.addMarkup(sheet,[G.line([0,0],[50,0])]);
selected=[sheet.marks.at(-1)];
tool.begin("TR");
tool.pick([20,1],{item:G.line([20,-10],[20,10])});
assert.ok([20,30].includes(G.dist(sheet.marks.at(-1).a,sheet.marks.at(-1).b)));
D.addMarkup(sheet,[G.line([0,0],[5,0])]);
selected=[sheet.marks.at(-1)];
tool.begin("EX");
tool.pick([10,0],{item:G.line([10,-2],[10,2])});
near(G.dist(sheet.marks.at(-1).a,sheet.marks.at(-1).b),10);
selected=[sheet.marks.at(-1)];
const arrays=sheet.marks.length;
execute("AR 3 2",[[0,0],[20,30]]);
assert.equal(sheet.marks.length,arrays+5);

D.addMarkup(sheet,[G.line([0,0],[4,0]),G.line([4,0],[4,5])]);
selected=sheet.marks.slice(-2);
execute("J");
assert.equal(sheet.marks.at(-1).points.length,3);
selected=[sheet.marks.at(-1)];
execute("X");
assert.equal(sheet.marks.at(-1).kind,"line");
selected=sheet.marks.slice(-2);
execute("BLOCK Uji");
execute("INSERT Uji",[[20,30]]);
assert.equal(sheet.marks.at(-1).block_name,"Uji");
execute("DI",[[0,0],[3,4]]);
assert.match(note,/5,0/);

viewport={id:"a",at:[0,0],scale:.5,locked:true,view:{kind:"top",title:"Atas",bounds:[0,0,600,300],marks:[]}};
sheet.views=[viewport];
execute("DETAIL C 0.5",[[50,45],[66,45]]);
assert.deepEqual(sheet.views[1].crop_circle,[100,90,32]);
execute("BREAK",[[70,45],[170,45]]);
assert.deepEqual(viewport.break_mm,[140,340]);
const item={...G.line([0,0],[60,0]),source:"3/5",viewport:"a",world:G.line([0,0],[600,0])};
const reference=D.anchor(item.b,{item,mode:"end"});
const updated={...item,b:[65,0]};
assert.deepEqual(D.resolve(reference,[updated]).point,[65,0]);
assert.equal(D.resolve(reference,[{...item,source:"7/9"}]).status,"ReboundViaFallback");
assert.equal(D.resolve(reference,[{...item,source:"7/9"},{...item,source:"8/10"}]).status,"Detached");
const tree=new G.RTree([G.line([0,0],[10,10]),G.line([0,10],[10,0])]);
assert.deepEqual(G.snap(tree,[5.1,5],.5,new Set(["intersection"])).point,[5,5]);
assert.deepEqual(G.snap(tree,[5.1,5],.5,new Set(["apparent"])).point,[5,5]);
console.log("ECODRAFT_COMMANDS_OK geometry, edits, reuse, cut details, anchors and snap");

const label = () => sheet.annotations.filter(mark=>mark.kind==="text").at(-1)?.text;
const snap = (mark, point, mode="end") => tool.pick(point, {point,mode,item:mark});
sheet.dimensions=[];
sheet.marks=[];
selected=[];
viewport = {
  id:"at-1-20",at:[180,160],scale:.05,locked:true,view:{
    kind:"top",title:"Atas",bounds:[0,0,600,300],spec:{kind:"top",render:"shaded"},marks:[],
    snap_marks:[{...G.line([0,0],[600,0],"02_VISIBLE"),source:"1/length"}]
  }
};
sheet.views=[viewport];

tool.run("L");
for (const point of [[25,30],[125,30],[25,45],[125,45]]) tool.pick(point);
assert.equal(tool.active.id,"L");
assert.equal(sheet.marks.length,2);
const paperLine={...sheet.marks[0],editId:sheet.marks[0].id};
tool.run("DIMLINEAR");
snap(paperLine,paperLine.a);
snap(paperLine,paperLine.b);
tool.pick([119,20]);
assert.equal(label(),"100,0");
assert.equal(tool.active.id,"DLI");

const edge=D.placedView(viewport)[0];
assert.equal(edge.snapOnly,true);
snap(edge,edge.a);
snap(edge,edge.b);
tool.pick([195,145]);
assert.equal(label(),"600,0");
assert.equal(sheet.dimensions.length,2);
tool.run("DIST");
snap(edge,edge.a);
snap(edge,edge.b);
assert.match(note,/Jarak 600,0 mm/);
tool.pick([0,0]);
tool.pick([3,4]);
assert.match(note,/Jarak 5,0 mm/);

selected=[paperLine];
tool.run("MOVE");
tool.pick([25,30]);
const ghost=tool.movePreview([32,39]).at(-1);
assert.deepEqual(ghost.a,[32,39]);
assert.deepEqual(sheet.marks[0].a,[25,30]);
tool.pick([32,39]);
assert.deepEqual(sheet.marks.find(mark=>mark.id===paperLine.id).a,[32,39]);
assert.deepEqual(sheet.dimensions[0].refs[0].point,[32,39]);
assert.equal(sheet.dimensions[0].refs[0].status,"Bound");
assert.equal(sheet.annotations.find(mark=>mark.kind==="text").text,"100,0");
assert.equal(tool.active.id,"M");

selected=[];
const newView=structuredClone(viewport);
newView.view.bounds[2]=700;
newView.view.snap_marks[0].b=[700,0];
const incoming={schema_version:1,options:{},project:"Fixture",sheets:[{...sheet,views:[newView]}]};
D.mergeSync(doc,incoming,0);
assert.equal(label(),"700,0");
assert.equal(sheet.dimensions[1].refs[1].status,"Bound");
const fromView=D.placedView(sheet.views[0])[0];
const fromOther={...fromView,viewport:"other"};
tool.run("DLI");
snap(fromView,fromView.a);
assert.throws(()=>snap(fromOther,fromOther.b),/viewport yang sama/);
assert.equal(tool.active.id,"DLI");
assert.equal(tool.active.items.length,1);

execute("DAL",[[10,20],[13,24],[9,26]]);
assert.equal(label(),"5,0");
execute("DCO",[[16,24],[14,29]]);
assert.equal(label(),"3,0");
execute("DBA",[[23,24],[18,31]]);
assert.equal(label(),"10,0");
execute("DOR",[[0,0],[12,8],[17,12]]);
assert.equal(label(),"X 12,0  Y 8,0");
execute("DAN",[[40,60],[65,60],[40,85],[50,70]]);
assert.match(label(),/^90[.,]0°$/);
D.addMarkup(sheet,[G.arc([60,95],20,0,Math.PI/2,"02_VISIBLE")]);
const arc={...sheet.marks.at(-1),editId:sheet.marks.at(-1).id};
for (const [command,expected] of [["DRA","R20,0"],["DDI","Ø40,0"],["DAR","⌒31,4"]]) {
  tool.run(command);
  snap(arc,[80,95]);
  tool.pick([82,100]);
  assert.equal(label(),expected);
}
execute("AA",[[0,0],[30,0],[30,10],[0,10]]);
tool.finish();
assert.match(note,/Luas 300\.00 mm² · Keliling 80\.00 mm/);
execute("PL",[[20,30],[40,30]]);
assert.throws(()=>tool.run("C"),/minimal tiga titik/);
assert.equal(tool.active.items.length,2);
tool.cancel();
assert.equal(tool.active,null);
console.log("ECODRAFT_MEASUREMENTS_OK 100 mm paper, 600 to 700 mm shaded viewport after Sync, Move with bound dimensions, 9 dimension modes, distance, area, repeat and Escape");

// LayOut Adaptation 1-3 regressions: Scenes/override, locked frame resize at 1:5, and dimension resilience/reconnect.
const layoutView1 = {
  id: "vp-1", at: [40, 120], scale: 0.2, locked: true, source_scene: "scene:1", camera_override: false,
  view: {
    kind: "scene", title: "Tampak Utama", bounds: [0, 0, 600, 350],
    spec: { kind: "scene", scene_id: "scene:1", render: "vector" },
    marks: [
      { ...G.line([0, 0], [600, 0], "02_VISIBLE"), source: "1/edge600", measure: { kind: "line", ends: [[0, 0, 0], [600, 0, 0]] } },
      { ...G.line([0, 0], [0, 350], "02_VISIBLE"), source: "1/edge350", measure: { kind: "line", ends: [[0, 0, 0], [0, 350, 0]] } },
      { ...G.arc([120, 100], 20, 0, G.TAU, "02_VISIBLE"), source: "1/bore", measure: { kind: "curve", center: [120, 100, 0], u: [20, 0, 0], v: [0, 20, 0], start: 0, sweep: G.TAU, radius: 20, full_sweep: G.TAU } }
    ]
  }
};
const layoutView2 = {
  id: "vp-2", at: [220, 120], scale: 0.2, locked: true, source_scene: "scene:2", camera_override: false,
  view: {
    kind: "scene", title: "Tampak Samping", bounds: [0, 0, 350, 18],
    spec: { kind: "scene", scene_id: "scene:2", render: "vector" },
    marks: [{ ...G.line([0, 0], [350, 0], "02_VISIBLE"), source: "1/side350", measure: { kind: "line", ends: [[0, 0, 0], [350, 0, 0]] } }]
  }
};
const layoutSheet = { id: "layout-s1", title: "LayOut Uji", width: 420, height: 297, views: [layoutView1, layoutView2], marks: [] };
const layoutDoc = D.normalize({
  schema_version: 1, model_key: "fixture:layout", project: "Uji LayOut",
  scenes: [
    { id: "scene:1", name: "Tampak Utama", camera: { direction: [0, -1, 0], up: [0, 0, 1], perspective: false } },
    { id: "scene:2", name: "Tampak Samping", camera: { direction: [1, 0, 0], up: [0, 0, 1], perspective: false } },
    { id: "scene:active", name: "Tampak terakhir", camera: { direction: [1, -1, 1], up: [0, 0, 1], perspective: false } }
  ],
  options: { paper: "A3", projection: "third", preset: "furniture", profile: "mono" },
  sheets: [layoutSheet]
});

// 1. Two viewports from one model: override vp-1 without touching vp-2, then reset vp-1.
layoutView1.camera_override = true;
layoutView1.view = { ...layoutView1.view, kind: "iso", title: "Isometri" };
assert.equal(layoutView2.camera_override, false);
assert.equal(layoutView2.source_scene, "scene:2");
layoutView1.camera_override = false;
layoutView1.view = { ...layoutView1.view, kind: "scene", title: "Tampak Utama" };

// 2. Locked 1:5 resize: 600 mm panel is 120 mm on paper; expanding frame to 150 mm keeps scale 0.2 and panel 120 mm!
assert.deepEqual(D.viewportFrame(layoutView1), [40, 120, 160, 190]);
const expanded = D.applyViewportResize(layoutSheet, layoutView1, "e", [190, 155]);
assert.equal(layoutView1.scale, 0.2);
near(expanded.frame[2] - expanded.frame[0], 150);
const placedEdge = D.placedView(layoutView1).find(m => m.source === "1/edge600");
near(G.dist(placedEdge.a, placedEdge.b), 120);
// Clipping narrower to 80 mm on paper keeps scale 0.2 and clips edge to 80 mm.
D.applyViewportResize(layoutSheet, layoutView1, "e", [120, 155]);
assert.equal(layoutView1.scale, 0.2);
const clippedEdge = D.placedView(layoutView1).find(m => m.source === "1/edge600");
near(G.dist(clippedEdge.a, clippedEdge.b), 80);
// Reset crop and verify save/reopen JSON round-trip preserves scale and frame.
layoutView1.crop = [0, 0, 750, 350];
D.shiftViewport(layoutSheet, layoutView1, [10, 5]);
const reopened = D.normalize(JSON.parse(JSON.stringify(layoutDoc)));
assert.equal(reopened.sheets[0].views[0].scale, 0.2);
near(D.viewportFrame(reopened.sheets[0].views[0])[2] - D.viewportFrame(reopened.sheets[0].views[0])[0], 150);
const movedEdge = D.placedView(reopened.sheets[0].views[0]).find(m => m.source === "1/edge600");
near(G.dist(movedEdge.a, movedEdge.b), 120);

// 3. Dimension resilience across Sync, Scene change (arc -> ellipse), render mode, delete -> Detached, reconnect -> Bound, paper + R20,0.
layoutView1.crop = null;
D.shiftViewport(layoutSheet, layoutView1, [-10, -5]);
const vpEdge = D.placedView(layoutView1).find(m => m.source === "1/edge600");
const vpCurve = D.placedView(layoutView1).find(m => m.source === "1/bore");
const dim600 = {
  id: "dim-600", kind: "DLI", axis: "x", style: structuredClone(layoutDoc.units),
  refs: [D.anchor(vpEdge.a, { item: vpEdge, mode: "end" }), D.anchor(vpEdge.b, { item: vpEdge, mode: "end" }), { point: [100, 110], manual: true }]
};
const dimR20 = {
  id: "dim-r20", kind: "DRA", style: structuredClone(layoutDoc.units),
  refs: [D.anchor(vpCurve.c, { item: vpCurve, mode: "center" }), D.anchor(G.curvePoint(vpCurve, 0.125), { item: vpCurve, mode: "nearest" }), { point: [80, 155], manual: true }]
};
layoutSheet.dimensions = [dim600, dimR20];
D.rebuildDimensions(layoutDoc, layoutSheet);
const texts = () => layoutSheet.annotations.filter(m => m.kind === "text").map(m => m.text);
assert.deepEqual(texts(), ["600,0", "R20,0"]);

// Switch render mode to shaded (edges move to snap_marks) and convert bore arc -> oblique ellipse: both stay Bound and keep 600,0 & R20,0.
layoutView1.view = {
  ...layoutView1.view,
  spec: { ...layoutView1.view.spec, render: "shaded" },
  marks: [],
  snap_marks: [
    ...layoutView1.view.marks.slice(0, 2),
    {
      kind: "ellipse", layer: "02_VISIBLE", source: "1/bore", c: [120, 100], u: [20, 0], v: [0, 12], start: 0, sweep: G.TAU,
      measure: { kind: "curve", center: [120, 100, 0], u: [20, 0, 0], v: [0, 20, 0], start: 0, sweep: G.TAU, radius: 20, full_sweep: G.TAU }
    }
  ]
};
D.rebuildDimensions(layoutDoc, layoutSheet);
assert.equal(layoutSheet.dimensions[0].refs[0].status, "Bound");
assert.equal(layoutSheet.dimensions[1].refs[1].status, "Bound");
assert.deepEqual(texts(), ["600,0", "R20,0"]);

// Delete edge600 -> Detached + warning triangle; reconnect to edge350 -> Bound again.
layoutView1.view = {
  ...layoutView1.view,
  snap_marks: layoutView1.view.snap_marks.filter(m => m.source !== "1/edge600")
};
D.rebuildDimensions(layoutDoc, layoutSheet);
assert.equal(layoutSheet.dimensions[0].refs[0].status, "Detached");
assert.ok(texts()[0].includes("△"));
const replacementEdge = D.placedView(layoutView1).find(m => m.source === "1/edge350");
D.reconnectDimensionRef(layoutDoc, layoutSheet, layoutSheet.dimensions[0], 0, replacementEdge.a, { item: replacementEdge, mode: "end" });
D.reconnectDimensionRef(layoutDoc, layoutSheet, layoutSheet.dimensions[0], 1, replacementEdge.b, { item: replacementEdge, mode: "end" });
layoutSheet.dimensions[0].axis = "y";
D.rebuildDimensions(layoutDoc, layoutSheet);
assert.equal(layoutSheet.dimensions[0].refs[0].status, "Bound");
assert.equal(texts()[0], "350,0");

// 4. EcoDraft 0.3.0 AutoCAD aliases, sheet templates ("blank"/"compact"), and structured BOM layout/bounds.
assert.equal(ALIASES.E, "DELETE");
assert.equal(ALIASES.CP, "CO");
assert.equal(ALIASES.TB, "TABLE");
assert.equal(ALIASES.MV, "PAN");

assert.equal(D.templateMarks({ ...layoutDoc, options: { ...layoutDoc.options, template: "blank" } }, { ...layoutSheet, master: true, template: "blank" }, 0).length, 0);
assert.ok(D.templateMarks({ ...layoutDoc, options: { ...layoutDoc.options, template: "compact" } }, { ...layoutSheet, master: true, template: "compact" }, 0).length > 0);

const bomDoc = D.normalize({
  ...structuredClone(layoutDoc),
  parts: [
    { id: "p1", label: "Top meja", material: "Oak", dimensions: [800, 500, 18], count: 1 },
    { id: "p2", label: "Kaki", material: "Oak", dimensions: [720, 40, 40], count: 4 }
  ]
});
const bomSheet = { ...bomDoc.sheets[0], bom: true };
const bomBox = D.bomBounds(bomDoc, bomSheet);
assert.ok(Array.isArray(bomBox) && bomBox[2] > bomBox[0] && bomBox[3] > bomBox[1]);
const bomRendered = D.bomMarks(bomDoc, bomSheet);
assert.ok(bomRendered.some(m => m.fill));
assert.ok(bomRendered.some(m => m.kind === "line" && Math.abs(m.a[0] - m.b[0]) < 1e-6 && Math.abs(m.a[1] - m.b[1]) > 5));

// 5. EcoDraft 0.3.1 viewport label/scale bar omitted by default, added via D.viewportLabelMarks.
const groupsDefault = D.layoutGroups(layoutDoc, { ...layoutSheet, views: [layoutView1] }, 0);
assert.ok(!groupsDefault[0].some(m => m.kind === "text" && m.text.includes("mm")));
const labelMarks = D.viewportLabelMarks(layoutView1);
assert.equal(labelMarks.length, 5);
assert.ok(labelMarks.some(m => m.kind === "text" && m.text.includes("mm")));

console.log("ECODRAFT_LAYOUT_ADAPTATIONS_OK scenes, locked 1:5 resize, curve arc->ellipse anchor and reconnect, v0.3.1 templates/BOM/aliases/labels");
