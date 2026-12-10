
(() => {
  "use strict";
  const G = window.EcoGeometry;
  const D = window.EcoDocument;
  const { add, sub, mul, len, dist, dot, unit, perp, rotate, angle, clamp, arc, path, line, text, TAU, EPS } = G;
  const COMMON = {
    L: ["Garis",2], PL: ["Polyline",Infinity], XL: ["Garis bantu",2], REC: ["Persegi panjang",2],
    POL: ["Poligon",2], C: ["Lingkaran",2], A: ["Busur",3], EL: ["Elips",3],
    SPL: ["Spline",Infinity], REVCLOUD: ["Awan revisi",2], T: ["Teks",1], MT: ["Paragraf",1], TABLE: ["Tabel",2],
    M: ["Move / Geser",2], CO: ["Salin",2], RO: ["Rotasi",2], SC: ["Skala",2], MI: ["Cermin",2],
    TR: ["Trim",1], EX: ["Extend",1], O: ["Offset",1], F: ["Fillet",0], CHA: ["Chamfer",0],
    AR: ["Array",2], S: ["Stretch",2], X: ["Explode",0], J: ["Join",0], DI: ["Ukur jarak",2], AA: ["Luas & keliling",0],
    DLI: ["Dimensi linier",3], DAL: ["Dimensi sejajar",3], DCO: ["Dimensi berantai",3],
    DBA: ["Dimensi dari patokan",3], DOR: ["Koordinat bor",3], DAN: ["Dimensi sudut",4],
    DRA: ["Radius",2], DDI: ["Diameter",2], DAR: ["Panjang busur",2], AUTO: ["Dimensi otomatis 3-lapis",0],
    ML: ["Multileader",2], BALLOON: ["Balon BOM",2], SYMBOL: ["Simbol",1], H: ["Arsir batas",0],
    BLOCK: ["Simpan blok",0], INSERT: ["Pasang blok",1], DELETE: ["Hapus",0], COPYEDGE: ["Ambil garis viewport",1],
    DETAIL: ["Kotak detail",2], BREAK: ["Pemendek",2], SECTION: ["Garis potongan",2], PAN: ["Pindah viewport",2],
    GUIDE: ["Garis penggaris",2], REV: ["Catat revisi",0]
  };
  const ALIASES = {
    LINE:"L", POLYLINE:"PL", XLINE:"XL", RECTANGLE:"REC", POLYGON:"POL", CIRCLE:"C", ARC:"A", ELLIPSE:"EL", SPLINE:"SPL",
    MOVE:"M", COPY:"CO", CP:"CO", ROTATE:"RO", SCALE:"SC", MIRROR:"MI", TRIM:"TR", EXTEND:"EX", OFFSET:"O",
    FILLET:"F", CHAMFER:"CHA", ARRAY:"AR", STRETCH:"S", EXPLODE:"X", JOIN:"J", DIST:"DI", AREA:"AA", D:"DLI",
    DIMLINEAR:"DLI", DIMALIGNED:"DAL", DIMRADIUS:"DRA", DIMDIAMETER:"DDI", DIMANGULAR:"DAN",
    TEXT:"T", MTEXT:"MT", TABLE:"TABLE", TB:"TABLE", MVIEW:"PAN", MV:"PAN", ERASE:"DELETE", DEL:"DELETE", E:"DELETE", BAL:"BALLOON"
  };
  const DIMENSIONS = new Set(["DLI","DAL","DCO","DBA","DOR","DAN","DRA","DDI","DAR"]);
  const RADIAL = new Set(["DRA","DDI","DAR"]);
  const LINEAR = new Set(["DLI","DAL","DCO","DBA"]);
  const EDIT_TOOLS = new Set(["CO","RO","SC","MI","EX","O","F","CHA","AR","S","X","J","H","BLOCK","DELETE"]);
  const MIN_TWO = new Set(["F","CHA","J"]);
  const TEXT_TOOLS = new Set(["T","MT"]);
  const TRIM_TARGETS = new Set(["line","path"]);

  function argument(value, fallback) {
    return value === undefined || value === "" ? fallback : G.calculate(value);
  }

  function boundedCount(value, fallback, maximum) {
    return Math.round(clamp(argument(value, fallback), 1, maximum));
  }

  function detailBoundary(a,b,circular) {
    return circular ? arc(a,dist(a,b),0,TAU,"08_DETAIL") : D.rectangle([...a,...b],"08_DETAIL");
  }

  class Commands {
    constructor(context) {
      this.context = context;
      this.active = null;
      this.last = null;
      this.heading = 0;
    }
    prompt() {
      if (!this.active) return "Ketik L, DLI, atau perintah lain";
      const { id, items, count, selecting } = this.active;
      const label=COMMON[id][0];
      if (selecting) return label+" · pilih "+(MIN_TWO.has(id)?"≥2 objek":"objek 2D")+" · Lanjut atau Enter";
      if (this.waitsForText()) return id==="MT" ? "Tulis paragraf · pisahkan baris dengan | · Enter" : "Tulis teks · Enter untuk menaruh";
      if (TEXT_TOOLS.has(id)) return label+" · klik posisi teks";
      if (id==="TR" || id==="EX") return label+(this.context.selection().length
        ? " · klik garis batas" : " · klik bagian garis atau polyline yang dibuang");
      if (this.isDimensionPlacement()) return label+" · klik posisi dimensi";
      if (RADIAL.has(id)) return label+" · klik tepi lingkaran atau busur";
      if (id==="DAN") return label+" · "+["pilih titik sudut","pilih lengan pertama","pilih lengan kedua"][items.length];
      if (id==="DCO" || id==="DBA") return label+" · "+(count===2 || items.length ? "pilih titik berikutnya" : "pilih titik awal");
      if (id==="DLI" || id==="DAL" || id==="DI" || id==="DOR") return label+" · "+(items.length ? "pilih titik akhir" : "pilih titik awal");
      if (id==="SC" && count===3) return label+" · "+["klik titik pangkal","ketik faktor atau klik titik referensi","klik titik tujuan"][items.length];
      if (count === 0) return COMMON[id][0] + " · pilih objek jika perlu, lalu Enter untuk ulang";
      if (id === "M") {
        if (items.length) return "Move · klik titik tujuan atau ketik jarak";
        if (!this.context.selection().length && !this.context.dimensions?.().length && !this.context.moveViewport?.()) {
          return "Move · klik objek, dimensi, atau viewport";
        }
        return "Move · klik titik pangkal";
      }
      if (id === "AA" && count === Infinity) return "Luas · klik batas area, lalu Enter";
      if (id==="C" && count===2) {
        const mode=(this.active.args[0] || "R").toUpperCase();
        if (mode==="2P") return label+" · pilih ujung diameter "+(items.length+1);
        return label+" · "+(!items.length ? "klik pusat" : mode==="D" ? "klik atau ketik diameter" : "klik atau ketik radius");
      }
      if (count === Infinity) return COMMON[id][0] + " · " + items.length + " titik · Enter untuk selesai";
      return COMMON[id][0] + " · pilih titik " + (items.length + 1) + " dari " + count;
    }
    isDimensionPlacement() {
      const active = this.active;
      return Boolean(active && DIMENSIONS.has(active.id) && active.items.length === active.count - 1);
    }

    waitsForText() {
      const command=this.active;
      return Boolean(command && TEXT_TOOLS.has(command.id) && command.items.length===1
        && !command.argumentText && !(this.context.params().note || "").trim());
    }

    distanceReading(items) {
      const refs=items.map(item=>D.anchor(item.point,item.hit));
      const {space,points:[start,end]}=D.measurement(refs,this.context.sheet());
      const units=this.context.doc().units;
      const value=D.dimValue(D.lengthBetween(start,end),units)+(units.unit==="in" ? "" : " "+units.unit);
      const source=space==="model" ? "Model 3D" : space==="projected" ? "Proyeksi model" : "Kertas";
      const axes=["ΔX","ΔY","ΔZ"];
      const delta=end.map((n,i)=>axes[i]+" "+D.dimValue(n-start[i],units)).join(" · ");
      return {value,source,delta};
    }

    dimensionPreview(point) {
      if (!this.isDimensionPlacement()) return [];
      const doc=this.context.doc(), sheet=this.context.sheet();
      try {
        const dim=this.dimension(this.active,[...this.active.items,{point}],sheet);
        return D.dimensionMarks(dim,doc.units,sheet);
      } catch {
        return [];
      }
    }

    preview(point, hit) {
      const command=this.active;
      if (!command || command.selecting || command.count===0 || this.waitsForText()) return [];
      if (command.id==="M") return this.movePreview(point);
      if (this.isDimensionPlacement()) return this.dimensionPreview(point);
      const previous=command.items.at(-1)?.point;
      const items=[...command.items,{point,hit}];
      try {
        if (command.id==="TR" && !this.context.selection().length) {
          const cut=this.quickTrim(command,point);
          return cut ? [{...line(cut.start,cut.end,"06_DIM"),guide:true}] : [];
        }
        if (command.id==="DI" && previous) {
          const {value}=this.distanceReading(items);
          return [{...line(previous,point,"06_DIM"),guide:true},text(add(G.mix(previous,point,.5),[1,2]),value,2.8,"06_DIM")];
        }
        if (items.length>=command.count || (command.count===Infinity && items.length>=2)) {
          const marks=this.drawingGeometry(command,items) || this.transformed(command,this.context.selection().slice(0,250),items.map(item=>item.point));
          if (marks) return marks;
        }
        if (command.id==="DETAIL" && previous && dist(previous,point)>EPS) {
          return [detailBoundary(previous,point,command.args[0]?.toUpperCase()==="C")];
        }
      } catch {
        // Use the construction guide until the cursor defines valid geometry.
      }
      return previous ? [{...line(previous,point,"06_DIM"),guide:true}] : [];
    }

    drawingGeometry(command, items, closed = false) {
      const {id,args,argumentText}=command;
      const points=items.map(item=>item.point), [a,b,c]=points;
      const layer=this.context.layer(), sheet=this.context.sheet();
      const param=this.context.params();
      switch (id) {
        case "L": {
          if (dist(a,b)<EPS) throw Error("Pilih titik akhir yang berbeda.");
          return [line(a,b,layer)];
        }
        case "XL":
        case "GUIDE": {
          if (dist(a,b) < EPS) throw Error("Titik harus berbeda.");
          const v = mul(unit(sub(b,a)), 3 * Math.hypot(sheet.width,sheet.height));
          return [line(sub(a,v),add(a,v),"99_DEFPOINTS")];
        }
        case "SECTION": {
          if (dist(a,b) < EPS) throw Error("Pick two different points.");
          const dir = unit(sub(b,a)), normal = perp(dir);
          const start = sub(a,mul(dir,7)), end = add(b,mul(dir,7));
          const arrow = (tip, toward) => {
            const base = sub(tip,mul(toward,3));
            return [line(base,add(base,mul(normal,1.6)),"08_DETAIL"), line(base,sub(base,mul(normal,1.6)),"08_DETAIL")];
          };
          const label = argumentText || param.note || "A";
          const mid = mul(add(a,b),.5);
          return [line(start,end,"08_DETAIL"),
            line(sub(a,mul(normal,3)),add(a,mul(normal,3)),"08_DETAIL"),
            line(sub(b,mul(normal,3)),add(b,mul(normal,3)),"08_DETAIL"),
            ...arrow(a,dir), ...arrow(b,mul(dir,-1)),
            text(add(mid,mul(normal,4)), label+"-"+label, 3, "08_DETAIL")];
        }
        case "PL": {
          if (args[0]?.toUpperCase() === "ARC" && points.length >= 3) {
            const marks = [G.arcThrough(points[0],points[1],points[2],layer)];
            if (points.length > 3) marks.push(path(points.slice(2),closed,layer));
            return marks;
          }
          return [path(points,closed,layer)];
        }
        case "REC": {
          if (Math.abs((b[0]-a[0])*(b[1]-a[1]))<EPS) throw Error("Kotak harus memiliki luas.");
          return [D.rectangle([a[0],a[1],b[0],b[1]],layer)];
        }
        case "POL": return [path(G.regularPolygon(a,b,Math.max(3,boundedCount(args[0],5,100))),true,layer)];
        case "C": {
          const mode = (args[0] || "R").toUpperCase();
          if (mode === "3P") {
            const { center,radius } = G.circleThrough(a,b,c);
            return [arc(center,radius,0,TAU,layer)];
          }
          const center = mode === "2P" ? G.mix(a,b,.5) : a;
          const diameter=mode === "D" || mode === "2P";
          const radius=D.lengthBetween(a,b)/(diameter ? 2 : 1);
          if (radius < EPS) throw Error("Radius harus positif.");
          return [arc(center,radius,0,TAU,layer)];
        }
        case "A": {
          if (args[0]?.toUpperCase() === "CSE") {
            const start = angle(a,b), end = angle(a,c), radius = dist(a,b);
            if (radius <= EPS) throw Error("Radius harus positif.");
            return [arc(a,radius,start,G.norm(end-start),layer)];
          }
          return [G.arcThrough(a,b,c,layer)];
        }
        case "EL": {
          const u=sub(b,a), normal=perp(unit(u)), v=mul(normal,dot(sub(c,a),normal));
          if (len(u) <= EPS || len(v) <= EPS) throw Error("Kedua sumbu elips harus positif.");
          return [G.mark("ellipse",{c:a,u,v,start:0,sweep:TAU},layer)];
        }
        case "SPL": return [path(G.spline(points),false,layer)];
        case "REVCLOUD": return this.cloud(a,b,args[0]);
        case "MT":
        case "T": {
          const value = argumentText || command.enteredText || param.note;
          if (!value) throw Error("Isi teks setelah perintah atau di kolom Catatan.");
          return value.split(id === "MT" ? "|" : "\n").map((part,i)=>text([a[0],a[1]-i*3.6],part.trim(),2.8,"07_ANNO"));
        }
        case "TABLE": return this.table(a,b,boundedCount(args[0],4,40),boundedCount(args[1],3,16),param.note);
        case "SYMBOL": return this.symbol(a,argumentText || param.symbol || "Grain",param.note);
        case "INSERT": {
          const name=argumentText || param.block, library=this.context.doc().library;
          const source=Object.hasOwn(library,name) && library[name];
          if (!source?.length) throw Error("Nama blok tidak ditemukan.");
          return source.map(item=>G.transform(item,p=>add(p,a)));
        }
        default: return null;
      }
    }

    transformed(command, selected, [a,b,c]) {
      const {id,args}=command;
      let apply;
      switch (id) {
        case "CO": apply=p=>add(p,sub(b,a));break;
        case "RO": {
          const turn=args.length ? argument(args[0],0)*Math.PI/180 : angle(a,b);
          apply=p=>add(a,rotate(sub(p,a),turn));break;
        }
        case "SC": {
          if (!args.length && dist(a,b)<EPS) throw Error("Titik referensi skala harus berbeda dari pangkal.");
          const factor=args.length ? argument(args[0],1) : dist(a,c)/dist(a,b);
          if (factor<=0 || factor>1000) throw Error("Faktor skala harus positif hingga 1.000.");
          apply=p=>add(a,mul(sub(p,a),factor));break;
        }
        case "MI":
          if (dist(a,b)<EPS) throw Error("Masukkan dua titik sumbu.");
          apply=p=>sub(mul(G.projection(p,a,b,false).point,2),p);break;
        default: return null;
      }
      return selected.map(item=>G.transform(item,apply));
    }

    selectionPreview(offset) {
      const selected=this.context.selection(), dimensions=this.context.dimensions?.() || [];
      const view=this.context.moveViewport?.();
      if (!selected.length && !dimensions.length && view) {
        return D.viewportChanges(this.context.sheet(),view,add(view.at,offset))
          .map(({next})=>D.rectangle(D.viewportFrame(next),"08_DETAIL"));
      }
      const sheet=this.context.sheet(), units=this.context.doc().units;
      const labels=dimensions.slice(0,60).flatMap(dim=>D.dimensionMarks(D.moveDimension(dim,offset),dim.style || units,sheet));
      return [...selected.slice(0,250).map(item=>G.transform(item,p=>add(p,offset))),...labels];
    }

    movePreview(point) {
      const start=this.active?.id==="M" && this.active.items[0]?.point;
      if (!start) return [];
      return [{...line(start,point,"06_DIM"),guide:true},...this.selectionPreview(sub(point,start))];
    }

    moveSelection(offset) {
      if (len(offset)<EPS) return this.context.note("Titik tujuan sama dengan titik pangkal.");
      const doc=this.context.doc(), sheet=this.context.sheet();
      const selected=this.context.selection(), dimensions=this.context.dimensions?.() || [];
      const view=this.context.moveViewport?.();
      const write=this.context.commit;
      if (dimensions.length) {
        const dimIds=new Set(dimensions.map(dim=>dim.id)), markIds=new Set(selected.map(mark=>mark.id));
        return write("Geser dimensi",()=>{
          sheet.marks=sheet.marks.map(mark=>markIds.has(mark.id) ? G.transform(mark,p=>add(p,offset)) : mark);
          sheet.dimensions=sheet.dimensions.map(dim=>dimIds.has(dim.id) ? D.moveDimension(dim,offset) : dim);
          D.rebuildDimensions(doc,sheet);
        });
      }
      if (!selected.length && view) {
        return write("Geser viewport",()=>{
          D.shiftViewport(sheet,view,offset);
          D.rebuildDimensions(doc,sheet);
        });
      }
      return this.edit(selected,sheet,marks=>marks.map(mark=>G.transform(mark,p=>add(p,offset))),"M",write);
    }

    cancel() {
      this.active = null;
      this.context.refresh();
    }

    resetPoints() {
      if (this.active) this.active=this.prepare(this.active.id,this.active.argumentText);
      this.context.refresh();
    }
    run(raw) {
      const value = raw.trim();
      if (this.waitsForText()) {
        if (!value) throw Error("Tulis teks, lalu tekan Enter.");
        return this.finish(false,{...this.active,enteredText:value});
      }
      if (!value) return this.active ? this.finish() : this.repeat();
      if (this.active && value.toUpperCase() === "C" && this.active.id === "PL") return this.finish(true);
      if (this.active && (/^[\d@.+\-(]/.test(value))) {
        if (this.active.selecting) throw Error("Pilih objek dan tekan Enter.");
        if (this.active.id==="SC" && this.active.count===3 && this.active.items.length===1 && !/[@,<;]/.test(value)) {
          const factor=G.calculate(value);
          if (!Number.isFinite(factor) || factor<=0 || factor>1000) throw Error("Faktor skala harus positif hingga 1.000.");
          return this.finish(false,{...this.active,count:1,args:[value]});
        }
        const previous = this.active.items.at(-1)?.point;
        const heading = this.context.pointerHeading?.(previous) ?? this.heading;
        return this.pick(G.coordinate(value, previous, heading));
      }
      const space = value.indexOf(" ");
      const name = (space < 0 ? value : value.slice(0,space)).toUpperCase();
      return this.begin(name, space < 0 ? "" : value.slice(space+1).trim());
    }
    prepare(id, argumentText) {
      const args=argumentText ? argumentText.split(/\s+/) : [];
      const minimum=MIN_TWO.has(id) ? 2 : 1;
      const selected=this.context.selection().length+(id==="DELETE" ? this.context.dimensions?.().length || 0 : 0);
      let count=COMMON[id][1];
      let reference;
      if (id==="AA" && !selected) count=Infinity;
      if (id==="C" && args[0]?.toUpperCase()==="3P") count=3;
      if (id==="RO" && args.length) count=1;
      if (id==="SC") count=args.length ? 1 : 3;
      if (id==="DCO" || id==="DBA") {
        const previous=this.context.sheet()?.dimensions.findLast(dim=>LINEAR.has(dim.kind) && !dim.autoViewport
          && dim.refs.slice(0,2).every(ref=>ref.manual || ref.status!=="Detached"));
        if (previous) {
          reference=previous.refs[id==="DCO" ? 1 : 0];
          count=2;
        }
      }
      return {id,args,argumentText,count,reference,items:[],selecting:EDIT_TOOLS.has(id) && selected<minimum};
    }

    begin(name, argumentText = "") {
      const id=ALIASES[name] || name;
      if (!Object.hasOwn(COMMON,id)) throw Error("Perintah " + name + " belum tersedia.");
      const next=this.prepare(id,argumentText);
      this.active=next;
      if (!next.selecting && next.count===0) return this.finish();
      this.context.refresh();
    }
    repeat() {
      if (this.last) return this.begin(this.last.id, this.last.argumentText);
      return undefined;
    }
    pick(point, hit) {
      const command = this.active;
      if (!command || command.selecting || command.count===0 || this.waitsForText()) return;
      if (!point.every(Number.isFinite)) throw Error("Titik harus berupa koordinat yang valid.");
      const previous = command.items.at(-1);
      if (previous && dist(previous.point,point) > EPS) this.heading = angle(previous.point,point);
      if (command.items.length >= 1000) throw Error("Batas 1.000 titik per perintah.");
      const next={point,hit};
      this.validateDimensionPoint(command,next);
      command.items.push(next);
      if (command.items.length>=command.count && !this.waitsForText()) return this.finish();
      this.context.refresh();
    }
    canFinishPath() {
      if (this.active?.count !== Infinity) return false;
      return this.active.items.length >= (["SPL","AA"].includes(this.active.id) ? 3 : 2);
    }
    finish(closed = false, command = this.active) {
      if (!command) return;
      if (this.waitsForText() && !command.enteredText) throw Error("Tulis teks, lalu tekan Enter.");
      const {id,items,count}=command;
      if (command.selecting) {
        const selection=this.context.selection();
        const dimensions=id==="DELETE" ? this.context.dimensions?.() || [] : [];
        this.requireSelection([...selection,...dimensions],MIN_TWO.has(id) ? 2 : 1);
        command.selecting=false;
        if (count) { this.context.refresh(); return; }
      }
      if (closed && items.length < 3) throw Error("Polyline tertutup memerlukan minimal tiga titik.");
      if (count === Infinity && !this.canFinishPath()) throw Error("Titik gambar belum cukup.");
      if (count !== Infinity && items.length < count) throw Error("Titik gambar belum cukup.");
      try {
        this.apply(command,closed);
        this.last={id,argumentText:command.argumentText};
        this.active=this.prepare(id,command.argumentText);
      } catch (error) {
        if (count && count!==Infinity && items.length>=count) items.pop();
        throw error;
      } finally {
        this.context.refresh();
      }
    }
    apply(command, closed) {
      const { id, args, argumentText, items } = command;
      const points = items.map(item => item.point), [a,b,c] = points;
      const doc = this.context.doc(), sheet = this.context.sheet();
      if (!sheet) throw Error("Buat atau buka lembar lebih dulu.");
      const layer = this.context.layer();
      const selected = this.context.selection();
      const selectedDimensions=this.context.dimensions?.() || [];
      const viewport = this.context.viewport();
      const param = this.context.params();
      const write = (label, action) => this.context.commit(label, action);
      const addItems=(shapes,label=COMMON[id][0])=>{
        if (shapes.some(mark=>sheet.layers[mark.layer]?.locked)) throw Error("Layer tujuan terkunci.");
        return write(label,()=>D.addMarkup(sheet,shapes));
      };
      if ((DIMENSIONS.has(id) || id==="AUTO") && sheet.layers["06_DIM"]?.locked) throw Error("Layer dimensi terkunci.");
      if (DIMENSIONS.has(id)) {
        const entry={...this.dimension(command,items,sheet),id:D.uid(),style:structuredClone(doc.units)};
        return write(COMMON[id][0], () => { sheet.dimensions.push(entry); D.rebuildDimensions(doc,sheet); });
      }

      const geometry=this.drawingGeometry(command,items,closed);
      if (geometry) {
        if (id!=="INSERT") return addItems(geometry);
        const instance=D.uid(), name=argumentText || param.block;
        return addItems(geometry.map(item=>({...item,block_id:instance,block_name:name})));
      }
      const edited=this.transformed(command,selected,points);
      if (edited) return this.edit(selected,sheet,()=>edited,id,write,id==="CO" || id==="MI");
      switch (id) {
        case "M": return this.moveSelection(sub(b,a));
        case "TR":
          if (!selected.length) return this.applyQuickTrim(command,sheet,a,write);
          return this.trim(selected,sheet,items[0],id,write,this.context.pick);
        case "EX": return this.trim(selected,sheet,items[0],id,write,this.context.pick);
        case "O": return this.offset(selected,sheet,a,argument(args[0],param.distance || 5),write);
        case "F":
        case "CHA": return this.corner(selected,sheet,argument(args[0],param.distance || 5),id,write);
        case "AR": return this.array(selected,a,b,args,addItems);
        case "S": {
          const delta = sub(b,a);
          return this.edit(selected,sheet,values=>values.map(item=>{
            const points = G.shapePoints(item);
            if (points.length<2) return G.transform(item,p=>add(p,delta));
            const nearest = points.reduce((x,y)=>dist(x,a)<=dist(y,a)?x:y);
            if (item.kind==="line") return {...item,a:item.a===nearest?add(item.a,delta):item.a,b:item.b===nearest?add(item.b,delta):item.b};
            if (item.kind==="path") return {...item,points:item.points.map(p=>p===nearest?add(p,delta):p)};
            return G.transform(item,p=>add(p,delta));
          }),id,write);
        }
        case "X": return this.explode(selected,sheet,write);
        case "J": return this.join(selected,sheet,write);
        case "DI": {
          const {value,source,delta}=this.distanceReading(items);
          const headline="Jarak "+value+" · "+source;
          this.context.note(headline+" · "+delta);
          this.context.reportDistance?.(headline);
          return;
        }
        case "AA": {
          const sum=selected.length ? G.area(selected)
            : D.measuredArea(D.measurement(items.map(item=>D.anchor(item.point,item.hit)),sheet).points);
          return this.context.note("Luas "+sum.enclosed.toFixed(2)+" mm² · Keliling "+sum.perimeter.toFixed(2)+" mm");
        }
        case "AUTO": return this.autoDim(doc,sheet,viewport,write);
        case "ML": {
          const id=items[0].hit?.item?.source?.split("/")[0];
          const part=doc.parts.find(part=>part.id===id);
          const description=part?[part.label,part.material,part.dimensions[2]?String(part.dimensions[2])+" mm":""].filter(Boolean).join(" · "):"Keterangan";
          return addItems([line(a,b,"07_ANNO"),text(add(b,[1,1]),argumentText||param.note||description,2.5)]);
        }
        case "BALLOON": {
          const source = items[0].hit?.item?.source?.split("/")[0];
          const i = doc.parts.findIndex(part=>part.id===source);
          return addItems([line(a,b,"07_ANNO"),arc(b,2.6,0,TAU,"07_ANNO"),text(add(b,[-.65,-.7]),argumentText || String(i<0 ? "?" : i+1),2)]);
        }
        case "H": return this.hatch(selected,argument(args[0],param.distance || 2),addItems);
        case "BLOCK": {
          this.requireSelection(selected);
          const name = (argumentText || param.block).trim();
          if (!name) throw Error("Isi nama blok.");
          const bounds=selected.map(G.bounds);
          const origin=[Math.min(...bounds.map(b=>b[0])),Math.min(...bounds.map(b=>b[1]))];
          return write("Simpan blok " + name, () => {
            const value=selected.map(item=>G.transform(item,p=>sub(p,origin)));
            Object.defineProperty(doc.library,name,{value,writable:true,enumerable:true,configurable:true});
          });
        }
        case "DELETE": {
          this.requireSelection([...selected,...selectedDimensions]);
          const markIds=new Set(selected.map(mark=>mark.id));
          const dimIds=new Set(selectedDimensions.map(dim=>dim.id));
          return write("Hapus",()=>{
            sheet.marks=sheet.marks.filter(mark=>!markIds.has(mark.id));
            sheet.dimensions=sheet.dimensions.filter(dim=>!dimIds.has(dim.id));
            D.rebuildDimensions(doc,sheet);
          });
        }
        case "COPYEDGE": {
          const item = items[0].hit?.item || this.context.pick(a)?.item;
          if (!item?.world || item.fill || item.kind==="text") throw Error("Pilih garis dari viewport.");
          if (sheet.layers[layer]?.locked) throw Error("Layer tujuan terkunci.");
          return write(COMMON[id][0],()=>{
            const added=D.addMarkup(sheet,[{...item,source:undefined,layer}]);
            this.context.selectMarkup?.(added);
          });
        }
        case "DETAIL":
          if (!viewport) throw Error("Pilih viewport sumber.");
          return this.detail(sheet,viewport,a,b,argument(args[1] ?? (args[0]?.toUpperCase()==="C" ? undefined : args[0]),.5),write,args[0]?.toUpperCase()==="C");
        case "BREAK":
          if (!viewport) throw Error("Pilih viewport.");
          return this.breakView(doc,sheet,viewport,a,b,write);
        case "PAN":
          if (!viewport) throw Error("Pilih viewport.");
          return write("Geser viewport",()=>{
            const delta=sub(b,a);
            D.shiftViewport(sheet,viewport,delta);
            // Earlier automatic layouts aligned their locked views implicitly.
            if (viewport.locked && !sheet.views.some(item=>Object.hasOwn(item,"link"))) {
              const horiz=["front","top","bottom"], vert=["front","right","left","back"];
              for (const other of sheet.views) {
                if (other===viewport || !other.locked || D.isDetailViewport(other)) continue;
                const dx=horiz.includes(viewport.view.kind) && horiz.includes(other.view.kind) ? delta[0] : 0;
                const dy=vert.includes(viewport.view.kind) && vert.includes(other.view.kind) ? delta[1] : 0;
                if (dx || dy) D.shiftViewport(sheet,other,[dx,dy]);
              }
            }
            D.rebuildDimensions(doc,sheet);
          });
        case "REV":
          return write("Catat revisi",()=>sheet.revisions.push([doc.options.revision || "A",new Date().toISOString().slice(0,10),argumentText || param.note || "Pembaruan lembar"]));
        default: throw Error("Perintah tidak dikenal.");
      }
    }

    requireSelection(selected, minimum = 1) {
      if (selected.length < minimum) throw Error(minimum === 1 ? "Pilih objek gambar 2D." : "Pilih minimal " + minimum + " objek 2D.");
    }
    edit(selected,sheet,apply,id,write,copy=false) {
      this.requireSelection(selected);
      const ids = new Set(selected.map(item=>item.id));
      const result = apply(selected);
      return write(COMMON[id][0],()=>{
        if (copy) {
          D.addMarkup(sheet,result);
          return;
        }
        sheet.marks = sheet.marks.filter(item=>!ids.has(item.id)).concat(result);
        const sources = new Set([...ids].map(id=>"draft:"+id));
        if (sheet.dimensions.some(dim=>dim.refs.some(ref=>sources.has(ref.source)))) {
          D.rebuildDimensions(this.context.doc(),sheet);
        }
      });
    }
    cloud(a,b,revision) {
      const corners = [[a[0],a[1]],[b[0],a[1]],[b[0],b[1]],[a[0],b[1]],[a[0],a[1]]];
      if (Math.abs((b[0]-a[0])*(b[1]-a[1])) < EPS) throw Error("Batas awan harus mempunyai luas.");
      const marks = [];
      for (let i=0;i<4;i++) {
        const start=corners[i],end=corners[i+1],n=clamp(Math.ceil(dist(start,end)/5),1,100),normal=perp(unit(sub(end,start)));
        for (let k=0;k<n;k++) {
          const a=G.mix(start,end,k/n),b=G.mix(start,end,(k+1)/n),m=sub(G.mix(a,b,.5),mul(normal,dist(a,b)*.27));
          marks.push(G.arcThrough(a,m,b,"08_DETAIL"));
        }
      }
      if (revision) marks.push(text(add(corners[2],[2,2]),"Rev " + revision,2.5));
      return marks;
    }
    table(a,b,rows,cols,heading) {
      const [x0,x1] = [a[0],b[0]].sort((a,b)=>a-b), [y0,y1] = [a[1],b[1]].sort((a,b)=>a-b);
      const marks=[];
      for (let i=0;i<=rows;i++) {const y=y0+(y1-y0)*i/rows;marks.push(line([x0,y],[x1,y],"07_ANNO"));}
      for (let i=0;i<=cols;i++) {const x=x0+(x1-x0)*i/cols;marks.push(line([x,y0],[x,y1],"07_ANNO"));}
      heading.split("|").slice(0,cols).forEach((word,i)=>marks.push(text([x0+(x1-x0)*i/cols+1,y1-3],word.trim(),2.1)));
      return marks;
    }
    quickTrim(command, point) {
      const sheet=this.context.sheet();
      const hit=this.context.pick?.(point,item=>item.editId && !item.fill && TRIM_TARGETS.has(item.kind)
        && !sheet.layers[item.layer]?.locked);
      const target=hit && sheet.marks.find(mark=>mark.id===hit.item.editId);
      if (!target) return null;
      const points=G.shapePoints(target);
      const location=G.pathLocation(points,point);
      if (!location) return null;
      const {segment,t}=location, [a,b]=points.slice(segment,segment+2);
      const index=this.context.drawingIndex?.();
      if (command.cut?.target!==target || command.cut.segment!==segment || command.cut.index!==index) {
        const bounds=G.bounds(line(a,b,target.layer));
        const edges=index?.search(bounds) ?? sheet.marks;
        const cuts=[0,1];
        for (const edge of edges) {
          if (edge===target || edge.editId===target.id || edge.fill || edge.dimensionId || !TRIM_TARGETS.has(edge.kind)) continue;
          const edgePoints=G.shapePoints(edge);
          for (let i=1;i<edgePoints.length;i++) {
            const intersection=G.intersection(a,b,edgePoints[i-1],edgePoints[i]);
            if (intersection && intersection.t>EPS && intersection.t<1-EPS) cuts.push(intersection.t);
          }
        }
        cuts.sort((x,y)=>x-y);
        command.cut={target,segment,index,cuts};
      }
      const {cuts}=command.cut;
      if (cuts.length===2) return null;
      const endIndex=cuts.findIndex((cut,i)=>i>0 && cut>=t);
      const high=cuts[endIndex<0 ? cuts.length-1 : endIndex];
      const low=cuts[endIndex<0 ? cuts.length-2 : endIndex-1];
      return {target,points,segment,low,high,start:G.mix(a,b,low),end:G.mix(a,b,high)};
    }

    applyQuickTrim(command,sheet,point,write) {
      const cut=this.quickTrim(command,point);
      if (!cut) throw Error("Klik bagian garis atau polyline 2D yang dipotong garis lain.");
      const {target,points,segment,low,high,start,end}=cut;
      const before=points.slice(0,segment+1), after=points.slice(segment+1);
      if (low>EPS) before.push(start);
      if (high<1-EPS) after.unshift(end);
      const pieces=target.closed ? [after.concat(before.slice(1))] : [before,after];
      const result=pieces.filter(piece=>piece.length>1).map((piece,i)=>{
        const shape=target.kind==="line" ? {a:piece[0],b:piece[1]} : {points:piece,closed:false};
        return {...target,...shape,id:i===0 ? target.id : D.uid()};
      });
      return this.edit([target],sheet,()=>result,"TR",write);
    }

    trim(selected,sheet,pick,id,write,pickAt) {
      this.requireSelection(selected);
      const target = selected[0];
      const allowed=item=>item?.kind==="line" && (item.editId || item.id)!==target.id;
      const boundary=allowed(pick.hit?.item) ? pick.hit.item : pickAt(pick.point,allowed)?.item;
      if (target.kind!=="line" || !boundary) throw Error("Pilih garis 2D lalu klik garis batas.");
      const hit=G.intersection(target.a,target.b,boundary.a,boundary.b,false);
      if (!hit || hit.u<-EPS || hit.u>1+EPS) throw Error("Garis dan batas tidak berpotongan.");
      if (id==="TR" && !(hit.t>EPS && hit.t<1-EPS)) throw Error("Perpotongan berada di luar garis yang dipotong.");
      if (id==="EX" && hit.t>=0 && hit.t<=1) throw Error("Garis sudah mencapai batas.");
      const replaceA=id==="EX" ? hit.t<0 : dist(pick.point,target.a)<dist(pick.point,target.b);
      return this.edit([target],sheet,()=>[{...target,[replaceA?"a":"b"]:hit.point}],id,write);
    }
    offset(selected,sheet,point,amount,write) {
      if (amount===0) throw Error("Offset harus berbeda dari nol.");
      return this.edit(selected,sheet,items=>items.map(item=>{
        if (item.kind==="arc") {
          const r=item.r+(Math.sign(dist(item.c,point)-item.r)||1)*amount;
          if (r<=EPS) throw Error("Offset membuat radius nol.");
          return {...item,r};
        }
        if (item.kind!=="path" && item.kind!=="line") throw Error("Pilih garis, polyline, atau lingkaran.");
        const pts=item.kind==="line"?[item.a,item.b]:item.points;
        const outline=G.shapePoints(item);
        const closest=G.pathLocation(outline,point);
        if (!closest) throw Error("Garis offset tidak memiliki panjang.");
        const i=closest.segment, a=outline[i], b=outline[i+1];
        const side=Math.sign(G.cross(sub(b,a),sub(point,a))) || 1;
        const moved=G.lineOffset(pts,amount*side,Boolean(item.closed));
        return item.kind==="line"?{...item,a:moved[0],b:moved[1]}:{...item,points:moved};
      }),"O",write,true);
    }
    corner(selected,sheet,radius,id,write) {
      this.requireSelection(selected,2);
      const [first,second]=selected;
      if (first.kind!=="line" || second.kind!=="line" || radius<0) throw Error("Pilih dua garis dan ukuran positif.");
      const contact=G.intersection(first.a,first.b,second.a,second.b,false)?.point;
      if (!contact) throw Error("Dua garis harus berpotongan.");
      const arm=item=>dist(item.a,contact)>dist(item.b,contact)?item.a:item.b;
      const end1=arm(first),end2=arm(second),u=unit(sub(end1,contact)),v=unit(sub(end2,contact));
      const theta=Math.acos(clamp(dot(u,v),-1,1));
      if (theta<1e-4 || theta>Math.PI-1e-4) throw Error("Sudut garis tidak bisa dibulatkan.");
      const offset=id==="CHA"?radius:radius/Math.tan(theta/2);
      if (offset>Math.min(dist(end1,contact),dist(end2,contact))) throw Error("Ukuran melebihi panjang sisi.");
      const a=add(contact,mul(u,offset)),b=add(contact,mul(v,offset));
      const replacement=[{...first,a:end1,b:a},{...second,a:b,b:end2}];
      if (radius>EPS && id==="CHA") replacement.push({...line(a,b,first.layer),id:D.uid()});
      if (radius>EPS && id==="F") {
        const center=add(contact,mul(unit(add(u,v)),radius/Math.sin(theta/2)));
        const start=angle(center,a),sweep=G.norm(angle(center,b)-start);
        replacement.push({...arc(center,radius,start,sweep>Math.PI?sweep-TAU:sweep,first.layer),id:D.uid()});
      }
      return this.edit([first,second],sheet,()=>replacement,id,write);
    }
    array(selected,a,b,args,addItems) {
      this.requireSelection(selected);
      if (args[0]?.toUpperCase()==="P") {
        const number=boundedCount(args[1],6,60),turn=argument(args[2],360)*Math.PI/180;
        const step=turn/(Math.abs(turn)>=TAU-EPS?number:Math.max(1,number-1));
        return addItems(Array.from({length:number-1},(_,i)=>selected.map(item=>G.transform(item,p=>add(a,rotate(sub(p,a),step*(i+1)))))).flat());
      }
      const cols=boundedCount(args[0],3,30),rows=boundedCount(args[1],2,30),delta=sub(b,a),result=[];
      if (cols*rows*selected.length>5000) throw Error("Array melebihi 5.000 objek.");
      for (let i=0;i<cols;i++) for (let j=0;j<rows;j++) if (i||j) result.push(...selected.map(item=>G.transform(item,p=>add(p,[i*delta[0],j*delta[1]]))));
      return addItems(result);
    }
    explode(selected,sheet,write) {
      return this.edit(selected,sheet,items=>items.flatMap(item=>{
        if (item.block_id) return [{...item,block_id:undefined,block_name:undefined}];
        if (item.kind!=="path") return [item];
        const points=G.shapePoints(item);
        return points.slice(1).map((point,i)=>({...line(points[i],point,item.layer),id:D.uid()}));
      }),"X",write);
    }
    join(selected,sheet,write) {
      this.requireSelection(selected,2);
      const available=selected.filter(item=>item.kind==="line").map(item=>[item.a,item.b]);
      if (available.length!==selected.length) throw Error("Pilih garis yang saling bertemu.");
      const points=available.shift().slice();
      while (available.length) {
        const i=available.findIndex(ends=>ends.some(point=>dist(points.at(-1),point)<.01 || dist(points[0],point)<.01));
        if (i<0) throw Error("Rangkaian garis memiliki celah.");
        const [[a,b]]=available.splice(i,1);
        if (dist(points.at(-1),a)<.01) points.push(b);
        else if (dist(points.at(-1),b)<.01) points.push(a);
        else if (dist(points[0],a)<.01) points.unshift(b);
        else points.unshift(a);
      }
      const closed=dist(points[0],points.at(-1))<.01;
      if (closed) points.pop();
      return this.edit(selected,sheet,()=>[{...path(points,closed,selected[0].layer),id:D.uid()}],"J",write);
    }
    hatch(selected,step,addItems) {
      const outlines=selected.filter(item=>item.closed || (item.kind==="arc" && Math.abs(item.sweep)>=TAU-EPS));
      if (!outlines.length) throw Error("Pilih satu atau lebih batas tertutup.");
      const region=outlines.map(item=>G.shapePoints(item,100).map(p=>rotate(p,-Math.PI/4)));
      const ordinates=region.flat().map(point=>point[1]);
      const low=Math.min(...ordinates),high=Math.max(...ordinates);
      const spacing=Math.max(.25,Math.abs(step),(high-low)/3000),result=[];
      for (let y=low+spacing/2;y<high;y+=spacing) {
        const crosses=[];
        for (const pts of region) for (let i=1;i<pts.length;i++) {
          const [a,b]=[pts[i-1],pts[i]];
          if ((a[1]<=y)!==(b[1]<=y)) crosses.push(G.mix(a,b,(y-a[1])/(b[1]-a[1]))[0]);
        }
        crosses.sort((a,b)=>a-b);
        for (let i=1;i<crosses.length;i+=2) result.push(line(rotate([crosses[i-1],y],Math.PI/4),rotate([crosses[i],y],Math.PI/4),"05_HATCH"));
      }
      return addItems(result);
    }
    radialCandidate(entry) {
      const eligible=item=>{
        const shape=item && D.sourceShape(item);
        return shape?.kind==="arc" || (shape?.kind==="ellipse" && shape.measure?.radius);
      };
      const hit=eligible(entry.hit?.item) ? entry.hit : this.context.pick?.(entry.point,eligible);
      if (!hit?.item) throw Error("Klik tepi lingkaran atau busur. Untuk kurva perspektif, gunakan tampak ortografis atau isometri.");
      const shape=D.sourceShape(hit.item);
      if (shape.measure?.kind==="curve" && !shape.measure.radius) throw Error("Kurva model ini bukan lingkaran dengan radius tetap.");
      return hit.item;
    }

    validateDimensionPoint(command,entry) {
      const {id,items,count,reference}=command;
      if (RADIAL.has(id)) {
        if (!items.length) this.radialCandidate(entry);
        return;
      }
      if (id!=="DI" && !DIMENSIONS.has(id)) return;
      if (id!=="DI" && items.length===count-1) return;
      const refs=[...items,entry].map(item=>D.anchor(item.point,item.hit));
      if (reference) refs.unshift(reference);
      if (refs.length<2) return;
      const measured=D.measurement(refs,this.context.sheet());
      const origin=measured.points[0], end=measured.points.at(-1);
      if (D.lengthBetween(origin,end)<=EPS) throw Error("Pilih titik ukur yang berbeda.");
    }

    dimension(command,items,sheet) {
      const {id,reference}=command;
      const placement=items.at(-1).point;
      let refs=items.slice(0,-1).map(({point,hit})=>D.anchor(point,hit));
      if (RADIAL.has(id)) {
        const candidate=this.radialCandidate(items[0]), shape=D.sourceShape(candidate);
        const curve=candidate.frame ? G.place(shape,candidate.frame.scale,candidate.frame.at) : shape;
        const rim=G.nearest(curve,items[0].point);
        refs=[D.anchor(curve.c,{item:candidate,mode:"center"}),D.anchor(rim,{item:candidate,mode:"nearest"})];
      }
      if (reference) refs.unshift(reference);
      const measured=D.measurement(refs,sheet);
      const [a,b]=refs.map(ref=>ref.point);
      const [first,last]=measured.points;
      if (dist(a,b)<=EPS || D.lengthBetween(first,last)<=EPS) throw Error("Titik dimensi berimpit.");
      if (id==="DAN" && dist(a,placement)<=EPS) throw Error("Letakkan busur sudut di luar titik sudut.");
      const axis=LINEAR.has(id) && id!=="DAL" && measured.space!=="model" ? D.linearAxis(a,b,placement) : undefined;
      return {kind:id,refs:[...refs,D.anchor(placement)],axis};
    }
    autoDim(doc,sheet,view,write) {
      if (!view) throw Error("Pilih viewport.");
      if (["iso","axo","aux","exploded","perspective"].includes(view.view.kind)) {
        throw Error("Dimensi 3-lapis memerlukan tampak Atas, Depan, Samping, atau Potongan.");
      }
      const placed=D.placedView(view);
      const marks=placed.filter(item=>item.source && item.kind==="line" && item.layer==="02_VISIBLE");
      if (!marks.length) throw Error("Viewport tidak memiliki garis dimensi.");
      const lo=marks.slice().sort((a,b)=>G.bounds(a)[0]-G.bounds(b)[0])[0],hi=marks.slice().sort((a,b)=>G.bounds(b)[2]-G.bounds(a)[2])[0];
      const keep=(item,min)=>[item.a,item.b].sort((a,b)=>min?a[0]-b[0]:b[0]-a[0])[0];
      const anchor=(item,point)=>D.anchor(point,{item,mode:"end"});
      const overall=[anchor(lo,keep(lo,true)),anchor(hi,keep(hi,false))];
      const groups=new Map();
      for (const item of marks) {
        const id=item.source.split("/")[0];
        if (!groups.has(id)) groups.set(id,[]);
        groups.get(id).push(item);
      }
      const refs=groups.values();
      const dims=[];
      const baseY=Math.min(...overall.map(ref=>ref.point[1]));
      const make=(a,b,y)=>({id:D.uid(),kind:"DLI",autoViewport:view.id,axis:"x",
        refs:[a,b,{point:[(a.point[0]+b.point[0])/2,y],manual:true}],scale:view.scale,style:structuredClone(doc.units)});
      dims.push(make(...overall,baseY-19));
      let count=0;
      for (const items of refs) {
        if (count>=40) break;
        const points=items.flatMap(item=>[[item,item.a],[item,item.b]]).sort((a,b)=>a[1][0]-b[1][0]);
        if (dist(points[0][1],points.at(-1)[1])<EPS) continue;
        dims.push(make(anchor(...points[0]),anchor(...points.at(-1)),baseY-12-(count++%2)*3));
      }
      const joints=placed.filter(item=>item.source?.includes("/joint:") || (item.kind==="arc" && Math.abs(item.sweep)>=TAU-EPS));
      const known=new Set();
      for (const item of joints.slice(0,70)) {
        if (known.has(item.source)) continue;
        known.add(item.source);
        const p=item.c || G.mix(item.a,item.b,.5);
        dims.push(make(overall[0],D.anchor(p,{item,mode:item.c?"center":"node"}),baseY-5));
      }
      return write("Dimensi 3-lapis",()=>{
        sheet.dimensions=sheet.dimensions.filter(dim=>dim.autoViewport!==view.id).concat(dims);
        D.rebuildDimensions(doc,sheet);
      });
    }
    symbol(p,name,note) {
      const key=name.toLowerCase();
      const q=(x,y)=>add(p,[x,y]);
      const label = note || { grain:"Serat", edge:"PVC 1 mm", hinge:"Engsel", section:"A-A", elevation:"+0.00", grid:"A", north:"U", finish:"Ra 3.2" }[key] || name;
      const marks = (() => {
        switch (key) {
          case "grain": return [line(q(-7,0),q(7,0),"07_ANNO"),path([q(4,1.5),q(7,0),q(4,-1.5)],false,"07_ANNO"),text(q(-4,1.3),label,2)];
          case "edge": return [line(q(-6,0),q(6,0),"07_ANNO"),line(q(-6,.8),q(6,.8),"07_ANNO"),text(q(-5,1.3),label,2)];
          case "hinge": return [arc(p,1.4,0,TAU,"07_ANNO"),path([q(0,0),q(8,6),q(8,-6)],false,"04_CENTER"),text(q(1,1.5),label,2)];
          case "section":return [line(q(-8,0),q(8,0),"08_DETAIL"),path([q(7,-2),q(7,0),q(5,-2)],false,"08_DETAIL"),text(q(7,1.1),label,2.4)];
          case "elevation":return [path([q(-3,0),q(0,-2),q(3,0),q(8,0)],false,"07_ANNO"),text(q(2,1.1),label,2.4)];
          case "grid":return [arc(p,2.5,0,TAU,"07_ANNO"),text(q(-.6,-.8),label,2.2),line(q(0,-2.5),q(0,-8),"04_CENTER")];
          case "north":return [path([q(-2,-5),q(0,2),q(2,-5),q(0,-3)],true,"07_ANNO"),text(q(-.7,3),label,2.4)];
          default:return [path([q(-4,2),q(-1,0),q(3,4)],false,"07_ANNO"),text(q(1,2),label,2)];
        }
      })();
      return marks.map(item=>({...item, symbol_name:key}));
    }
    detail(sheet,view,a,b,scale,write,circular=false) {
      if (scale<=0 || scale>100) throw Error("Skala detail di luar batas.");
      const first=mul(sub(a,view.at),1/view.scale),last=mul(sub(b,view.at),1/view.scale);
      const radius=dist(first,last);
      const crop=circular?[first[0]-radius,first[1]-radius,first[0]+radius,first[1]+radius]
        :[Math.min(first[0],last[0]),Math.min(first[1],last[1]),Math.max(first[0],last[0]),Math.max(first[1],last[1])];
      if ((crop[2]-crop[0])*(crop[3]-crop[1])<EPS) throw Error("Batas detail terlalu kecil.");
      return write("Tambah detail",()=>{
        const title="Detail " + String.fromCharCode(65 + sheet.views.filter(D.isDetailViewport).length);
        const x=sheet.width*.75-(crop[0]+crop[2])*scale/2,y=sheet.height*.45-(crop[1]+crop[3])*scale/2;
        sheet.views.push({...view,id:D.uid(),at:[x,y],scale,crop,crop_circle:circular?[...first,radius]:null,break_mm:null,detail:true,view:{...view.view,title}});
        const boundary=detailBoundary(a,b,circular);
        D.addMarkup(sheet,[boundary,text(add(b,[1,1]),title,2.5)]);
      });
    }
    breakView(doc,sheet,view,a,b,write) {
      const [minX,,maxX]=view.crop || view.view.bounds;
      const edges=[a,b].map(p=>{
        const x=(p[0]-view.at[0])/view.scale;
        if (!view.break_mm) return x;
        const [left,right]=view.break_mm, shift=Math.max(0,right-left-7/view.scale);
        return x>=right-shift ? x+shift : x;
      }).sort((a,b)=>a-b);
      if (edges[0]<=minX || edges[1]>=maxX || edges[1]-edges[0]<8/view.scale) {
        throw Error("Pilih dua titik di dalam viewport dengan bentang lebih dari 8 mm kertas.");
      }
      return write("Pemendek viewport",()=>{
        view.break_mm=edges;
        D.reflowProjections(sheet);
        D.rebuildDimensions(doc,sheet);
      });
    }
  }
  window.EcoCommands = { Commands, COMMON, ALIASES, makeSymbol:(point,name,note)=>new Commands({}).symbol(point,name,note) };
})();
