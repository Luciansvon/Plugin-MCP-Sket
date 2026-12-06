"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
global.window = global;
require("../src/ecodraft/ui/geometry.js");
require("../src/ecodraft/ui/document.js");
require("../src/ecodraft/ui/commands.js");
const G = window.EcoGeometry, D = window.EcoDocument;
const { Commands, COMMON } = window.EcoCommands;
const TAU = 2*Math.PI;
const near = (value, expected, tolerance = 1e-6) => assert.ok(Math.abs(value-expected)<=tolerance, [value,expected]);
const drawing = points => G.path(points,true,"02_VISIBLE");
const edge = (a,b) => G.line(a,b,"02_VISIBLE");
const rectangle = () => drawing([[0,0],[50,0],[50,20],[0,20]]);
const round = (r=20,sweep=TAU) => G.arc([50,50],r,0,sweep,"02_VISIBLE");

function fixture() {
  const viewport = {
    id:"front", at:[100,100], scale:.05, locked:true,
    view:{kind:"top",title:"Atas",bounds:[0,0,600,300],spec:{kind:"top",render:"hybrid"},marks:[
      {...edge([0,0],[600,0]),source:"1/edge"},
      {...edge([600,0],[600,300]),source:"1/right"},
      {...edge([600,300],[0,300]),source:"1/far"},
      {...edge([0,300],[0,0]),source:"1/left"},
      {...G.arc([200,100],20,0,TAU,"02_VISIBLE"),source:"1/bore"},
      {...edge([195,100],[205,100]),layer:"04_CENTER",source:"1/joint:bore"},
      {...drawing([[0,0],[600,0],[600,300],[0,300]]),fill:true,color:[173,91,38],source:"1"}
    ]}
  };
  const sheet = {id:"main",title:"A3",width:420,height:297,views:[viewport],marks:[]};
  const doc = D.normalize({schema_version:1,project:"Panel uji",options:{revision:"B"},sheets:[sheet],
    parts:[{id:"1",label:"Panel",material:"Multipleks",dimensions:[600,300,18],count:1}]
  });
  let picked = [], pickedDims = [], msg = "", edits = 0, currentViewport = viewport, noteText = "";
  const added = (...shapes) => {D.addMarkup(sheet,shapes); return sheet.marks.slice(-shapes.length);};
  const commands = new Commands({
    sheet:()=>sheet, doc:()=>doc, viewport:()=>currentViewport, moveViewport:()=>currentViewport,
    selection:()=>sheet.marks.filter(mark=>picked.includes(mark.id)),
    dimensions:()=>sheet.dimensions.filter(dim=>pickedDims.includes(dim.id)), layer:()=>"02_VISIBLE",
    params:()=>({distance:2,note:noteText,symbol:"grain",block:"fixture"}),
    refresh:()=>{}, commit:(_label,action)=>{action();edits++;}, note:value=>{msg=value;},
    pick:(p,allowed)=>new G.RTree(D.placedView(currentViewport).filter(mark=>!mark.fill)
      .concat(sheet.marks.map(mark=>({...mark,editId:mark.id})))).pick(p,3,allowed)
  });
  function run(name, ...points) {
    commands.run(name);
    for (const entry of points) {
      if (entry.point) commands.pick(entry.point,entry);
      else commands.pick(entry);
    }
    return sheet.marks.at(-1);
  }
  return {
    viewport,sheet,doc,commands,added,run,
    selected:(...shapes)=>{const next=added(...shapes);picked=next.map(mark=>mark.id);return next;},
    select:(...marks)=>{picked=marks.map(mark=>mark.id);},
    selectDims:(...dims)=>{pickedDims=dims.map(dim=>dim.id);},
    setNote:value=>{noteText=value;}, changeViewport:next=>{currentViewport=next;},
    text:()=>sheet.annotations.filter(mark=>mark.kind==="text").at(-1)?.text,
    note:()=>msg, edits:()=>edits
  };
}

const hit = (item, point, mode="end") => ({item,point,mode});
const paper = mark => ({...mark,editId:mark.id});
const entries = {
  L: f=>near(G.dist(f.run("L",[10,12],[40,12]).b,[10,12]),30),
  PL: f=>{
    f.run("PL",[0,0],[25,0],[25,10]); f.commands.run("C");
    assert.equal(f.sheet.marks[0].closed,true);
    assert.equal(f.sheet.marks[0].points.length,3);
  },
  XL: f=>assert.equal(f.run("XL",[4,4],[5,4]).layer,"99_DEFPOINTS"),
  REC: f=>near(G.area([f.run("REC",[2,3],[22,13])]).enclosed,200),
  POL: f=>assert.equal(f.run("POL 6",[0,0],[15,0]).points.length,6),
  C: f=>near(f.run("C D",[5,5],[25,5]).r,10),
  A: f=>near(f.run("A CSE",[0,0],[20,0],[0,20]).sweep,Math.PI/2),
  EL: f=>{const result=f.run("EL",[10,10],[30,10],[24,15]);near(result.v[0],0);near(result.v[1],5);},
  SPL: f=>{f.run("SPL",[1,1],[10,12],[21,8]);f.commands.finish();assert.ok(f.sheet.marks[0].points.length>10);},
  REVCLOUD: f=>{f.run("REVCLOUD B",[20,20],[60,40]);assert.ok(f.sheet.marks.some(mark=>mark.kind==="arc"));assert.equal(f.sheet.marks.at(-1).text,"Rev B");},
  T: f=>assert.equal(f.run("TEXT Detail papan",[40,20]).text,"Detail papan"),
  MT: f=>{f.run("MT A|B",[40,20]);assert.deepEqual(f.sheet.marks.map(mark=>mark.text),["A","B"]);},
  TABLE: f=>{f.setNote("Item|Jumlah"); f.run("TABLE 2 2",[40,20],[100,40]);assert.equal(f.sheet.marks.length,8);},
  M: f=>{f.selected(edge([20,20],[35,20]));assert.deepEqual(f.run("MOVE",[0,0],[4,5]).b,[39,25]);},
  CO: f=>{f.selected(edge([0,0],[5,0])); assert.deepEqual(f.run("COPY",[0,0],[20,30]).a,[20,30]);assert.equal(f.sheet.marks.length,2);},
  RO: f=>{f.selected(edge([0,0],[20,0]));const mark=f.run("ROTATE 90",[0,0]);near(mark.b[0],0);near(mark.b[1],20);},
  SC: f=>{f.selected(edge([1,1],[11,1]));assert.deepEqual(f.run("SCALE 2",[1,1]).b,[21,1]);},
  MI: f=>{f.selected(edge([0,2],[5,2]));assert.deepEqual(f.run("MIRROR",[0,0],[5,0]).b,[5,-2]);},
  TR: f=>{f.selected(edge([0,0],[30,0]));const boundary=edge([10,-8],[10,8]);near(G.dist(f.run("TRIM",hit(boundary,[10,0],"nearest")).a,f.sheet.marks[0].b),20);},
  EX: f=>{f.selected(edge([0,0],[10,0]));const boundary=edge([15,-10],[15,10]);assert.deepEqual(f.run("EXTEND",hit(boundary,[15,0],"nearest")).b,[15,0]);},
  O: f=>{f.selected(edge([0,0],[10,0]));assert.deepEqual(f.run("OFFSET 2",[5,5]).a,[0,2]);assert.equal(f.sheet.marks.length,2);},
  F: f=>{f.selected(edge([0,0],[20,0]),edge([20,0],[20,20])); near(f.run("FILLET 3").r,3);},
  CHA: f=>{f.selected(edge([0,0],[20,0]),edge([20,0],[20,20])); const corner=f.run("CHAMFER 3");assert.deepEqual(corner.a,[17,0]);assert.deepEqual(corner.b,[20,3]);},
  AR: f=>{f.selected(edge([0,0],[10,0]));f.run("ARRAY 3 2",[0,0],[10,20]);assert.equal(f.sheet.marks.length,6);assert.deepEqual(f.sheet.marks.at(-1).a,[20,20]);},
  S: f=>{f.selected(edge([0,0],[10,0]));const stretched=f.run("STRETCH",[10,0],[15,5]);assert.deepEqual(stretched.a,[0,0]);assert.deepEqual(stretched.b,[15,5]);},
  X: f=>{f.selected(rectangle());f.run("EXPLODE");assert.equal(f.sheet.marks.length,4);assert.ok(f.sheet.marks.every(mark=>mark.kind==="line"));},
  J: f=>{f.selected(edge([0,0],[10,0]),edge([20,5],[10,0]));assert.deepEqual(f.run("JOIN").points,[[0,0],[10,0],[20,5]]);},
  DI: f=>{f.run("DIST",[0,0],[3,4]);assert.match(f.note(),/5,0 mm/);},
  AA: f=>{f.selected(rectangle());f.run("AREA");assert.match(f.note(),/1000\.00 mm².*140\.00 mm/);},
  DLI: f=>{f.run("DLI",[30,20],[130,20],[87,25]);assert.equal(f.text(),"100,0");},
  DAL: f=>{f.run("DAL",[0,0],[3,4],[1,15]);assert.equal(f.text(),"5,0");},
  DCO: f=>{f.run("DCO",[10,20],[25,20],[14,17]);assert.equal(f.text(),"15,0");},
  DBA: f=>{f.run("DBA",[10,20],[45,20],[14,17]);assert.equal(f.text(),"35,0");},
  DOR: f=>{f.run("DOR",[10,10],[30,25],[35,30]);assert.equal(f.text(),"X 20,0  Y 15,0");},
  DAN: f=>{f.run("DAN",[10,10],[20,10],[10,20],[17,17]);assert.match(f.text(),/^90[.,]0°$/);},
  DRA: f=>{const [circle]=f.added(round());f.run("DRA",hit(paper(circle),[70,50],"nearest"),[75,56]);assert.equal(f.text(),"R20,0");},
  DDI: f=>{const [circle]=f.added(round());f.run("DDI",hit(paper(circle),[70,50],"nearest"),[75,56]);assert.equal(f.text(),"Ø40,0");},
  DAR: f=>{const [arc]=f.added(round(20,Math.PI/2));f.run("DAR",hit(paper(arc),[70,50],"nearest"),[75,56]);assert.equal(f.text(),"⌒31,4");},
  AUTO: f=>{f.run("AUTO");assert.ok(f.sheet.dimensions.length>=3);assert.equal(f.sheet.annotations.find(mark=>mark.kind==="text").text,"600,0");},
  ML: f=>{const first=D.placedView(f.viewport)[0];f.run("ML",hit(first,[100,100]),[150,150]);assert.match(f.sheet.marks.at(-1).text,/Panel · Multipleks · 18 mm/);},
  BALLOON: f=>{const first=D.placedView(f.viewport)[0];assert.equal(f.run("BALLOON",hit(first,[100,100]),[145,145]).text,"1");},
  SYMBOL: f=>assert.equal(f.run("SYMBOL hinge",[30,30]).text,"Engsel"),
  H: f=>{f.selected(rectangle());f.run("H 2");const hatches=f.sheet.marks.slice(1);assert.ok(hatches.length>5);assert.ok(hatches.every(mark=>mark.layer==="05_HATCH"));},
  BLOCK: f=>{f.selected(rectangle());f.run("BLOCK fixture");assert.equal(f.doc.library.fixture.length,1);},
  INSERT: f=>{f.doc.library.fixture=[rectangle()];const result=f.run("INSERT fixture",[70,80]);assert.equal(result.block_name,"fixture");assert.deepEqual(result.points[0],[70,80]);},
  DELETE: f=>{f.selected(rectangle());f.run("DELETE");assert.equal(f.sheet.marks.length,0);},
  COPYEDGE: f=>{const first=D.placedView(f.viewport)[0];const copied=f.run("COPYEDGE",hit(first,first.a));assert.deepEqual(copied.b,[130,100]);assert.equal(copied.viewport,undefined);},
  DETAIL: f=>{f.run("DETAIL C .25",[110,105],[114,105]);assert.equal(f.sheet.views[1].scale,.25);assert.deepEqual(f.sheet.views[1].crop_circle,[200,100,80]);},
  BREAK: f=>{f.run("BREAK",[107,101],[124,101]);assert.deepEqual(f.viewport.break_mm,[140,480]);},
  PAN: f=>{const right={...f.viewport,id:"right",at:[190,150],view:{...f.viewport.view,kind:"front"}};f.sheet.views.push(right);f.run("PAN",[0,0],[9,5]);assert.deepEqual(right.at,[199,150]);},
  GUIDE: f=>assert.equal(f.run("GUIDE",[10,10],[15,10]).layer,"99_DEFPOINTS"),
  REV: f=>{f.run("REV Revisi produksi");assert.equal(f.sheet.revisions[0][2],"Revisi produksi");},
};

const regressions = {
  "DLI on closed polyline vertices remains associated": f=>{
    const [rect]=f.added(rectangle());
    const item=paper(rect);
    f.run("DLI",hit(item,[0,20]),hit(item,[50,20]),[24,34]);
    assert.equal(f.text(),"50,0");
    f.select(rect); f.run("M",[0,0],[5,7]);
    assert.deepEqual(f.sheet.dimensions[0].refs[1].point,[55,27]);
    assert.equal(f.text(),"50,0");
  },
  "Model and drafting anchors measure in paper space": f=>{
    const first=D.placedView(f.viewport)[0];
    const [line]=f.added(edge([110,100],[150,100]));
    f.run("DLI",hit(first,[100,100]),hit(paper(line),[150,100]),[125,88]);
    assert.equal(f.text(),"50,0");
  },
  "Isometric dimensions recover model length": f=>{
    const {view}=f.viewport;
    view.kind="iso";
    view.spec.kind="iso";
    const next={...edge([0,0],[424.26406871,244.94897428]),source:"1/iso",measure:{
      kind:"line",ends:[[0,0,0],[600,0,0]]
    }};
    view.marks=[next];
    const border=D.placedView(f.viewport)[0];
    f.run("DLI",hit(border,border.a),hit(border,border.b),[108,118]);
    assert.equal(f.text(),"600,0");
    f.run("DI",hit(border,border.a),hit(border,border.b));
    assert.match(f.note(),/600,0 mm/);
  },
  "Radius survives ellipse projection with model radius": f=>{
    const {view}=f.viewport;
    view.kind="iso";
    const next={...G.mark("ellipse",{c:[225,100],u:[20,0],v:[0,10],start:0,sweep:TAU},"02_VISIBLE"),
      source:"1/round",measure:{kind:"curve",center:[225,100,0],u:[20,0,0],v:[0,20,0],start:0,sweep:TAU,radius:20,full_sweep:TAU}};
    view.marks=[next];
    const ellipse=D.placedView(f.viewport)[0];
    f.run("DRA",hit(ellipse,[111.25,105.5],"nearest"),[119,112]);
    assert.equal(f.text(),"R20,0");
  },
  "Radius arrow and outside leader follow annotation placement": f=>{
    const [circle]=f.added(round());
    f.run("DRA",hit(paper(circle),[70,50],"nearest"),[22,76]);
    const marks=f.sheet.annotations;
    const leader=marks.find(mark=>mark.kind==="line");
    const tip=leader.a;
    const fromCenter=G.sub(tip,circle.c);
    const leg=G.sub(leader.b,tip);
    const arrow=marks.find(mark=>mark.kind==="path");
    near(G.dist(tip,circle.c),20);
    assert.ok(tip[0]<circle.c[0] && tip[1]>circle.c[1],tip);
    near(G.cross(fromCenter,leg),0);
    assert.ok(G.dot(fromCenter,leg)>0);
    assert.deepEqual(arrow.points[1],tip);
    assert.ok(arrow.points.every(p=>G.dist(p,circle.c)>=20-G.EPS));
    assert.equal(f.text(),"R20,0");
  },
  "Outside callout for a partial arc keeps the arrow on the visible arc": f=>{
    const [arc]=f.added(round(20,Math.PI/2));
    f.run("DRA",hit(paper(arc),G.curvePoint(arc,.35),"nearest"),[20,20]);
    const tip=f.sheet.annotations[0].a;
    near(G.dist(arc.c,tip),20);
    assert.ok(tip[0]>=arc.c[0]-G.EPS && tip[1]>=arc.c[1]-G.EPS);
    assert.equal(f.text(),"R20,0");
  },
  "New dimensions across a break keep original length": f=>{
    f.run("BREAK",[106,104],[125,104]);
    const edges=D.placedView(f.viewport).filter(mark=>mark.source==="1/edge");
    f.run("DLI",hit(edges[0],edges[0].a),hit(edges.at(-1),edges.at(-1).b),[118,93]);
    assert.equal(f.text(),"600,0");
  },
  "Detail keeps analytic circle and colored face": f=>{
    f.run("DETAIL C .5",[110,105],[114,105]);
    const marks=D.placedView(f.sheet.views[1]);
    assert.ok(marks.some(mark=>mark.kind==="arc" && mark.source==="1/bore"));
    assert.ok(marks.some(mark=>mark.fill && mark.color.join()==="173,91,38"));
  },
  "TRIM finds boundary at a snap on the selected line": f=>{
    const [target]=f.selected(edge([0,0],[30,0]));
    f.added(edge([10,-10],[10,10]));
    f.run("TR",hit(paper(target),[10,0],"intersection"));
    assert.equal(f.sheet.marks.find(mark=>mark.id===target.id).a[0],10);
  },
  "AUTO repeats without overlapping its own dimension set": f=>{
    f.run("AUTO");
    const first=f.sheet.dimensions.length;
    f.run("AUTO");
    assert.equal(f.sheet.dimensions.length,first);
  },
  "Scale by reference points": f=>{
    f.selected(edge([1,1],[11,1]));
    const result=f.run("SC",[1,1],[6,1],[16,1]);
    assert.deepEqual(result.b,[31,1]);
  },
  "Closed circle perimeter is analytical": f=>{
    f.selected(round(1000)); f.run("AA");
    assert.match(f.note(),/6283\.19 mm/);
  },
  "Non-snapped points stay in paper coordinates": f=>{
    const first=D.placedView(f.viewport)[0];
    f.run("DLI",hit(first,[100,100],""),hit(first,[130,100],""),[115,92]);
    assert.equal(f.text(),"30,0");
    assert.ok(f.sheet.dimensions[0].refs.every(ref=>ref.manual));
  },
  "Move preserves measurement anchors, Delete removes the dimension": f=>{
    const first=D.placedView(f.viewport)[0];
    f.run("DLI",hit(first,first.a),hit(first,first.b),[114,88]);
    const [dim]=f.sheet.dimensions;
    f.selectDims(dim);
    f.run("M",[114,88],[114,90]);
    assert.deepEqual(f.sheet.dimensions[0].refs.slice(0,2),dim.refs.slice(0,2));
    assert.deepEqual(f.sheet.dimensions[0].refs.at(-1).point,[114,90]);
    assert.equal(f.text(),"600,0");
    f.run("DELETE");
    assert.equal(f.sheet.dimensions.length,0);
    assert.equal(f.sheet.annotations.length,0);
  },
  "Chain uses the last dimension on the current document": f=>{
    f.run("DLI",[0,0],[20,0],[8,6]);
    f.run("DCO",[32,0],[27,6]);
    assert.equal(f.text(),"12,0");
    f.sheet.dimensions.pop();
    f.commands.resetPoints();
    f.run("DBA",[44,0],[27,8]);
    assert.equal(f.text(),"44,0");
  },
  "Viewport move carries witness lines and label placement": f=>{
    const first=D.placedView(f.viewport)[0];
    f.run("DLI",hit(first,first.a),hit(first,first.b),[115,88]);
    f.run("M",[103,104],[108,116]);
    assert.equal(f.text(),"600,0");
    assert.deepEqual(f.sheet.dimensions[0].refs[0].point,[105,112]);
    assert.deepEqual(f.sheet.dimensions[0].refs.at(-1).point,[120,100]);
  },
  "Rescaling a viewport retains model distance and paper annotation gap": f=>{
    const first=D.placedView(f.viewport)[0];
    f.run("DLI",hit(first,first.a),hit(first,first.b),[115,88]);
    D.reframeViewport(f.sheet,f.viewport,[100,120],.1);
    D.rebuildDimensions(f.doc,f.sheet);
    assert.equal(f.text(),"600,0");
    assert.deepEqual(f.sheet.dimensions[0].refs.at(-1).point,[130,108]);
  },
  "Legacy isometric geometry requests Sync for trustworthy values": f=>{
    f.viewport.view.kind="iso";
    const line=D.placedView(f.viewport)[0];
    assert.throws(()=>f.run("DLI",hit(line,line.a),hit(line,line.b),[113,95]),/Sync 3D/);
    assert.equal(f.sheet.dimensions.length,0);
  },
  "3D planar area and angle": f=>{
    const a=[0,0,0], b=[600,0,0], c=[600,300,0], d=[0,300,0];
    const map=p=>[(p[0]+p[1])/Math.sqrt(2),(p[1]-p[0])/Math.sqrt(6)];
    f.viewport.view.kind="iso";
    f.viewport.view.marks=[[a,b],[b,c],[c,d]].map(([p,q],i)=>({...edge(map(p),map(q)),
      source:"1/test"+i,measure:{kind:"line",ends:[p,q]}}));
    const [first,second,third]=D.placedView(f.viewport);
    f.run("AA",hit(first,first.a),hit(first,first.b),hit(second,second.b),hit(third,third.b));
    f.commands.finish();
    assert.match(f.note(),/180000\.00 mm² · Keliling 1800\.00 mm/);
    f.run("DAN",hit(first,first.b),hit(first,first.a),hit(second,second.b),[125,115]);
    assert.match(f.text(),/^90[.,]0°$/);
  },
  "Edit tools started before selecting wait for a target": f=>{
    const [line]=f.added(edge([0,0],[5,0]));
    f.commands.begin("CO");
    assert.equal(f.commands.active.selecting,true);
    f.commands.pick([50,50]);
    assert.equal(f.commands.active.items.length,0);
    f.select(line);
    f.commands.run("");
    f.commands.pick([0,0]);
    f.commands.pick([10,0]);
    assert.deepEqual(f.sheet.marks[1].a,[10,0]);
  },
  "Active layer lock only blocks writing to the locked layer": f=>{
    f.selected(G.line([1,2],[5,7],"07_ANNO"));
    f.sheet.layers["02_VISIBLE"]={locked:true};
    assert.deepEqual(f.run("M",[1,2],[2,3]).a,[2,3]);
    assert.throws(()=>f.run("L",[1,1],[3,3]),/Layer tujuan terkunci/);
  },
};

const snapLine=edge([0,0],[20,0]);
const snapArc=G.arc([0,0],10,0,TAU,"02_VISIBLE");
const crossing=[edge([0,0],[20,20]),edge([0,20],[20,0])];
const snapCases={
  end:[[snapLine],[.2,.1],1,[0,0]],
  mid:[[snapLine],[9.9,.1],1,[10,0]],
  center:[[snapArc],[.1,.1],1,[0,0]],
  intersection:[crossing,[10.1,10.1],1,[10,10]],
  apparent:[crossing,[10.1,10.1],1,[10,10]],
  perp:[[snapLine],[8.1,.1],1,[8,0],[8,5]],
  tangent:[[snapArc],[5.1,8.7],1,[5,Math.sqrt(75)],[20,0]],
  quadrant:[[snapArc],[.1,10.1],1,[0,10]],
  node:[[{...snapLine,source:"1/joint:bore"}],[9.9,.1],1,[10,0]],
  nearest:[[snapLine],[7,1],2,[7,0]],
  extension:[[snapLine],[21,.1],2,[21,0]],
};
const snaps=Object.fromEntries(Object.entries(snapCases).map(([id,[items,cursor,radius,expected,previous]])=>[id,()=>{
  const picked=G.snap(new G.RTree(items),cursor,radius,new Set([id]),previous);
  assert.equal(picked?.mode,id);
  near(picked.point[0],expected[0]);
  near(picked.point[1],expected[1]);
}]));
assert.deepEqual(Object.keys(snaps).sort(),G.SNAP_MODES.map(([id])=>id).sort());

assert.deepEqual(Object.keys(entries).sort(),Object.keys(COMMON).sort(),"Every advertised tool must have a test");
const results = [];
for (const [group, cases] of [["command",entries],["regression",regressions],["snap",snaps]]) {
  for (const [name, check] of Object.entries(cases)) {
    try {
      check(fixture());
      results.push({group,name,passed:true});
    } catch(error) {
      results.push({group,name,passed:false,error:error.message});
      console.error(`FAIL ${group} ${name}: ${error.message}`);
    }
  }
}
if (process.argv[2]) {
  fs.mkdirSync(path.dirname(process.argv[2]),{recursive:true});
  fs.writeFileSync(process.argv[2],JSON.stringify(results,null,2)+"\n");
}
const failed=results.filter(result=>!result.passed);
console.log(`ECODRAFT_AUDIT ${Object.keys(entries).length} commands, ${Object.keys(regressions).length} regressions, ${Object.keys(snaps).length} OSNAP modes, ${results.length-failed.length}/${results.length} pass`);
process.exitCode=failed.length?1:0;
