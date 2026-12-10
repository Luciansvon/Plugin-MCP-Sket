(() => {
  "use strict";

  // English is the default. The toggle keeps Indonesian available without
  // touching the drawing logic, which keeps writing status text in Indonesian.
  const PHRASES = [
    ["EcoDraft 0.3.2 siap. Ketik L, REC, C, DLI, M, TR, O atau ESC lalu Enter.", "EcoDraft 0.3.2 ready. Type L, REC, C, DLI, M, TR, O or ESC then Enter."],
    ["Pilih objek pada lembar untuk mengubah pandangan, skala, dan bingkai viewport.", "Select an object on the sheet to change the view, scale, and viewport frame."],
    ["Model · 1:1 mm · viewport aktif", "Model · 1:1 mm · active viewport"],
    ["Skala kertas · lembar aktif", "Paper scale · active sheet"],
    ["Drafting & Anotasi", "Drafting & Annotation"],
    ["Papan gambar SketchUp", "SketchUp drawing board"],
    ["Belum ada lembar", "No sheet yet"],
    ["Menunggu SketchUp", "Waiting for SketchUp"],
    ["Properti & inspektor", "Properties & Inspector"],
    ["0 dipilih", "0 selected"],
    ["0 tautan", "0 links"],
    ["Layer aktif untuk gambar baru", "Active layer for new geometry"],
    ["Pilih Scene", "Choose scene"],
    ["Scene SketchUp", "SketchUp scene"],
    ["Pandangan aktif", "Active view"],
    ["Mode pandang baru", "New view mode"],
    ["Pandang baru", "New view"],
    ["Pas ke bingkai", "Fit to frame"],
    ["Tampak proyeksi", "Projected view"],
    ["Tambah label & skala", "Add label & scale"],
    ["Kunci saat ubah bingkai", "Lock when resizing"],
    ["Kamera diubah", "Camera changed"],
    ["Reset ke Scene", "Reset to scene"],
    ["Lepas tautan", "Unlink"],
    ["Letakkan manual", "Place manually"],
    ["Tambah otomatis", "Add automatically"],
    ["Tampilkan kop / bingkai", "Show title block / frame"],
    ["Salin ke induk", "Copy to master"],
    ["Ubah kop jadi objek 2D", "Convert title block to 2D"],
    ["Wilayah lokal X0,Y0,X1,Y1", "Local region X0,Y0,X1,Y1"],
    ["Potong hardware", "Cut hardware"],
    ["Jarak ledakan (mm)", "Explode distance (mm)"],
    ["Arah X,Y,Z", "X,Y,Z direction"],
    ["Kedalaman (mm)", "Depth (mm)"],
    ["Pengaturan lembar", "Sheet settings"],
    ["Pengaturan kop", "Title block settings"],
    ["Templat kertas", "Paper template"],
    ["Kop standar ISO", "Full ISO title block"],
    ["Kop ringkas", "Compact title block"],
    ["Polos (tanpa kop)", "Blank (no title block)"],
    ["Bingkai tipis", "Thin frame"],
    ["Judul lembar", "Sheet title"],
    ["Lebar tabel (mm)", "Table width (mm)"],
    ["Lebar (mm)", "Width (mm)"],
    ["Tinggi (mm)", "Height (mm)"],
    ["Maks baris", "Max rows"],
    ["Lembar PDF", "PDF sheets"],
    ["Lembar aktif", "Active sheet"],
    ["Seluruh lembar", "All sheets"],
    ["Pilih lokasi ekspor", "Choose export location"],
    ["Profil cetak", "Print profile"],
    ["PDF vektor", "Vector PDF"],
    ["Ruang DXF", "DXF space"],
    ["Resolusi", "Resolution"],
    ["Cari perintah", "Search commands"],
    ["Perintah gambar", "Drawing command"],
    ["Semua perintah gambar", "All drawing commands"],
    ["Mode OSNAP", "OSNAP mode"],
    ["Balon BOM", "BOM balloons"],
    ["Detail sambungan", "Joint detail"],
    ["Reset posisi", "Reset position"],
    ["Tabel di lembar", "Table on sheet"],
    ["Tabel pada lembar", "Table on sheet"],
    ["Manajer layer", "Layer manager"],
    ["Simbol furnitur", "Furniture symbols"],
    ["Simbol teknis", "Technical symbols"],
    ["Simbol shop drawing", "Shop drawing symbols"],
    ["Fitting & tepi", "Fittings & edges"],
    ["Palet simbol furnitur", "Furniture symbol palette"],
    ["Palet simbol", "Symbol palette"],
    ["Antarmuka & navigasi", "Interface & navigation"],
    ["Grid kertas", "Paper grid"],
    ["Panel properti", "Properties panel"],
    ["Paskan (ZE)", "Zoom extents"],
    ["Skala & render", "Scale & render"],
    ["Produksi furnitur", "Furniture production"],
    ["Kop & tabel", "Title block & table"],
    ["Leader & catatan", "Leader & notes"],
    ["Awan revisi", "Revision cloud"],
    ["Tanda potongan", "Section mark"],
    ["Arah serat", "Grain direction"],
    ["Pelapis tepi", "Edge band"],
    ["Ketik L, DLI, atau perintah lain", "Type L, DLI, or another command"],
    ["Jalankan panel dari SketchUp Desktop.", "Run the panel from SketchUp Desktop."],
    ["Hubungkan EcoDraft ke model SketchUp untuk menaruh tampak.", "Connect EcoDraft to a SketchUp model to place views."],
    ["Nama blok tidak ditemukan.", "Block name not found."],
    ["Pilih komponen di SketchUp.", "Select a component in SketchUp."],
    ["Pilih satu atau lebih batas tertutup.", "Select one or more closed boundaries."],
    ["Model berubah · jalankan Sync 3D", "Model changed · run Sync 3D"],
    ["Membatalkan…", "Cancelling…"],
    ["Menyinkronkan model…", "Syncing model…"],
    ["Menyiapkan ekspor…", "Preparing export…"],
    ["Proses gagal. Coba lagi.", "Process failed. Try again."],
    ["Klik kanan untuk alat sejenis", "Right-click for similar tools"],
    ["Simbol · pilih titik 1 dari 1", "Symbol · pick point 1 of 1"],
    ["Join · pilih 2 objek · Lanjut atau Enter", "Join · pick 2 objects · Continue or Enter"]
  ];
  const WORDS = [
    ["Beranda", "Home"], ["Sisipkan", "Insert"], ["Anotasi", "Annotation"],
    ["Tampilan", "View"], ["Tampak", "View"], ["Gambar", "Draw"],
    ["Ubah", "Modify"], ["Utilitas", "Utilities"], ["Lembar", "Sheet"],
    ["Kertas", "Paper"], ["Orientasi", "Orientation"], ["Proyeksi", "Projection"],
    ["Skala", "Scale"], ["Pandangan", "View"], ["Revisi", "Revision"],
    ["Teks", "Text"], ["Dimensi", "Dimension"], ["Simbol", "Symbol"],
    ["Pengaturan", "Settings"], ["Pilih", "Select"], ["Hapus", "Delete"],
    ["Salin", "Copy"], ["Geser", "Move"], ["Putar", "Rotate"],
    ["Pasang", "Insert"], ["Cari", "Search"], ["Perintah", "Command"],
    ["Simpan", "Save"], ["Buka", "Open"], ["Ekspor", "Export"],
    ["Batal", "Cancel"], ["Lanjut", "Continue"], ["Paskan", "Fit"],
    ["Vektor", "Vector"], ["Abu-abu", "Gray"], ["Monokrom", "Monochrome"],
    ["Warna", "Color"], ["Terbuka", "Open"], ["Tertutup", "Closed"],
    ["Titik", "Dot"], ["Panah", "Arrow"], ["Satuan", "Units"],
    ["Desimal", "Decimals"], ["Koma", "Comma"], ["Inci ganda", "Dual inches"],
    ["Rapikan nol", "Trim zeros"], ["Awalan", "Prefix"], ["Akhiran", "Suffix"],
    ["Toleransi", "Tolerance"], ["Blok", "Block"], ["Polar", "Polar"],
    ["Bertingkat", "Stepped"], ["Setengah", "Half"], ["Penuh", "Full"],
    ["Lokal", "Local"], ["Depan", "Front"], ["Belakang", "Back"],
    ["Kanan", "Right"], ["Kiri", "Left"], ["Atas", "Top"], ["Bawah", "Bottom"],
    ["Isometri", "Isometric"], ["Potongan", "Section"], ["Pembantu", "Auxiliary"],
    ["Aksonometri", "Axonometric"], ["Perspektif", "Perspective"],
    ["Ledakan", "Exploded"], ["Sudut 1", "First angle"], ["Sudut 3", "Third angle"],
    ["Furnitur", "Furniture"], ["Produksi", "Production"], ["Lanskap", "Landscape"],
    ["Potret", "Portrait"], ["Kustom", "Custom"], ["Dari", "From"], ["Sampai", "To"],
    ["Garis", "Line"], ["Kotak", "Rectangle"], ["Lingkar", "Circle"],
    ["Busur", "Arc"], ["Poligon", "Polygon"], ["Elips", "Ellipse"],
    ["Arsir", "Hatch"], ["Pindah", "Move"], ["Cermin", "Mirror"],
    ["Pecah", "Explode"], ["Ukur", "Measure"], ["Luas", "Area"],
    ["Utara", "North"], ["Elevasi", "Elevation"], ["Engsel", "Hinge"],
    ["Sumbu", "Axis"], ["Penggaris", "Ruler"], ["Mulai manual", "Start manually"],
    ["Mode", "Mode"], ["Objek aktif", "Active object"], ["Properti", "Properties"],
    ["Inspektor", "Inspector"], ["Layer aktif", "Active layer"],
    ["Pandang baru", "New view"], ["Titik", "Point"], ["Lingkar", "Circle"],
    ["Finishing", "Finishing"], ["Tra", "Trace"], ["Ubah", "Edit"]
  ];
  const escape = value => value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const matchCase = (source, target) => source[0] === source[0]?.toUpperCase()
    ? target[0].toUpperCase() + target.slice(1) : target;

  function convert(text) {
    let out = String(text);
    for (const [from, to] of PHRASES) {
      out = out.replace(new RegExp(escape(from), "g"), match => matchCase(match, to));
    }
    for (const [from, to] of WORDS) {
      out = out.replace(new RegExp("\\b" + escape(from) + "\\b", "gi"), match => matchCase(match, to));
    }
    return out;
  }

  let english = localStorage.getItem("ecodraft-lang") !== "id";
  const original = new WeakMap();
  const guarded = new WeakSet();
  const button = document.getElementById("lang");
  const setButton = () => {
    if (!button) return;
    button.textContent = english ? "EN" : "ID";
    button.title = english ? "Switch to Indonesian" : "Switch to English";
    button.setAttribute("aria-label", button.title);
  };

  function applyText(node) {
    if (!node.nodeValue?.trim()) return;
    if (node.parentElement?.closest("script,style")) return;
    if (!original.has(node)) original.set(node, node.nodeValue);
    const source = original.get(node);
    const next = english ? convert(source) : source;
    if (next !== node.nodeValue) {
      guarded.add(node);
      node.nodeValue = next;
    }
  }

  function applyAttributes(root) {
    for (const element of root.querySelectorAll("[title],[aria-label],[placeholder]")) {
      for (const name of ["title", "aria-label", "placeholder"]) {
        const key = name + ":" + element.dataset.i18nKey;
        if (!element.dataset.i18nKey) element.dataset.i18nKey = String(Math.random());
        const mapKey = name + ":" + element.dataset.i18nKey;
        if (!original.has(element)) original.set(element, {});
        const values = original.get(element);
        if (values[mapKey] === undefined) values[mapKey] = element.getAttribute(name);
        const next = english ? convert(values[mapKey]) : values[mapKey];
        if (element.getAttribute(name) !== next) element.setAttribute(name, next);
      }
    }
  }

  function apply(root = document.body) {
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    let node;
    while ((node = walker.nextNode())) applyText(node);
    applyAttributes(root);
    setButton();
  }

  button?.addEventListener("click", () => {
    english = !english;
    localStorage.setItem("ecodraft-lang", english ? "en" : "id");
    apply();
  });

  if (window.MutationObserver) {
    new MutationObserver(records => {
      for (const record of records) {
        const nodes = record.type === "characterData"
          ? [record.target]
          : Array.from(record.addedNodes).filter(node => node.nodeType === Node.TEXT_NODE);
        for (const node of nodes) {
          if (guarded.has(node)) { guarded.delete(node); continue; }
          if (english) applyText(node);
        }
      }
    }).observe(document.body, { childList: true, characterData: true, subtree: true });
  }

  apply();
})();
