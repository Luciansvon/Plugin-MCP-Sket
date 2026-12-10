(() => {
  "use strict";

  // English is the default. The toggle keeps Indonesian available without
  // touching the drawing logic, which keeps writing status text in Indonesian.
  const PHRASES = [
    ["Siap. Shortcut: L, R, C, M, O, D, E, H, Z · Perintah: tekan / lalu ketik /L, /DLI, /REC.", "Ready. Shortcuts: L, R, C, M, O, D, E, H, Z · Commands: press / then type /L, /DLI, /REC."],
    ["Tekan / lalu ketik perintah (mis. /L, /DLI, /REC)", "Press / then type a command (e.g. /L, /DLI, /REC)"],
    ["Gunakan awalan / untuk perintah, mis. /L atau /DLI", "Prefix commands with /, e.g. /L or /DLI"],
    ["Siap. Ketik L, REC, C, DLI, M, TR, O atau ESC lalu Enter.", "Ready. Type L, REC, C, DLI, M, TR, O or ESC then Enter."],
    ["EcoDraft 0.3.2 siap. Ketik L, REC, C, DLI, M, TR, O atau ESC lalu Enter.", "EcoDraft 0.3.2 ready. Type L, REC, C, DLI, M, TR, O or ESC then Enter."],
    ["Pilih objek pada lembar untuk mengubah pandangan, skala, dan bingkai viewport.", "Select an object on the sheet to change the view, scale, and viewport frame."],
    ["Hubungkan EcoDraft ke model SketchUp untuk menaruh tampak.", "Connect EcoDraft to a SketchUp model to place views."],
    ["Menjaga skala tetap saat tepi bingkai ditarik", "Keep scale locked while resizing frame"],
    ["Tambahkan judul tampak dan batang skala sebagai objek 2D", "Add view title and scale bar as 2D objects"],
    ["Klik titik akhir pengukuran (Esc batal)", "Click end point to measure (Esc cancels)"],
    ["Pilih satu atau lebih batas tertutup.", "Select one or more closed boundaries."],
    ["Model · 1:1 mm · viewport aktif", "Model · 1:1 mm · active viewport"],
    ["Skala kertas · lembar aktif", "Paper scale · active sheet"],
    ["Penghapus: klik objek untuk menghapus", "Eraser: click objects to delete"],
    ["Model berubah · jalankan Sync 3D", "Model changed · run Sync 3D"],
    ["Join · pilih 2 objek · Lanjut atau Enter", "Join · pick 2 objects · Continue or Enter"],
    ["Simbol · pilih titik 1 dari 1", "Symbol · pick point 1 of 1"],
    ["Ketik L, DLI, atau perintah lain", "Type L, DLI, or another command"],
    ["Jalankan panel dari SketchUp Desktop.", "Run the panel from SketchUp Desktop."],
    ["Klik kanan untuk alat sejenis", "Right-click for similar tools"],
    ["Klik kanan: alat lain", "Right-click: more tools"],
    ["Skala kustom, mis. 1:7.5", "Custom scale, e.g. 1:7.5"],
    ["Layer aktif untuk gambar baru", "Active layer for new geometry"],
    ["Ada perubahan belum disimpan", "Unsaved changes"],
    ["Nama blok tidak ditemukan.", "Block name not found."],
    ["Pilih komponen di SketchUp.", "Select a component in SketchUp."],
    ["Proses gagal. Coba lagi.", "Process failed. Try again."],
    ["Tampilkan kop / bingkai", "Show title block / frame"],
    ["Ubah kop jadi objek 2D", "Convert title block to 2D"],
    ["Wilayah lokal X0,Y0,X1,Y1", "Local region X0,Y0,X1,Y1"],
    ["Nama bagian atau keterangan", "Part name or description"],
    ["Buka / tutup palet simbol", "Toggle symbol palette"],
    ["Kunci saat ubah bingkai", "Lock when resizing"],
    ["Semua perintah gambar", "All drawing commands"],
    ["Palet simbol furnitur", "Furniture symbol palette"],
    ["Antarmuka & navigasi", "Interface & navigation"],
    ["Properti & inspektor", "Properties & Inspector"],
    ["Gaya garis & layer", "Line style & layer"],
    ["Terapkan ke pilihan", "Apply to selection"],
    ["Salin garis ke 2D", "Copy lines to 2D"],
    ["Buka panel properti", "Open properties panel"],
    ["Tambah label & skala", "Add label & scale"],
    ["Pilih lokasi ekspor", "Choose export location"],
    ["Polos (tanpa kop)", "Blank (no title block)"],
    ["Simbol shop drawing", "Shop drawing symbols"],
    ["Papan gambar SketchUp", "SketchUp drawing board"],
    ["Drafting & Anotasi", "Drafting & Annotation"],
    ["Edit simbol & teks", "Edit symbol & text"],
    ["Otomatis di tengah", "Auto centered"],
    ["Geser lembar ke kiri", "Move sheet left"],
    ["Geser lembar ke kanan", "Move sheet right"],
    ["Jarak ledakan (mm)", "Explode distance (mm)"],
    ["Menyinkronkan model…", "Syncing model…"],
    ["Menyiapkan ekspor…", "Preparing export…"],
    ["Pratinjau tampak siap", "View preview ready"],
    ["SketchUp terhubung", "SketchUp connected"],
    ["Menunggu SketchUp", "Waiting for SketchUp"],
    ["Produksi furnitur", "Furniture production"],
    ["Pengaturan lembar", "Sheet settings"],
    ["Pengaturan kop", "Title block settings"],
    ["Kop standar ISO", "Full ISO title block"],
    ["Kop dan revisi", "Title block & revision"],
    ["Dimensi & simbol", "Dimensions & symbols"],
    ["Catatan / judul sel", "Note / cell title"],
    ["Rekomendasi perintah", "Command suggestions"],
    ["Mode render viewport", "Viewport render mode"],
    ["Layer aktif tampilan", "Active layer view"],
    ["Pilih skala standar", "Choose standard scale"],
    ["Tabel pada lembar", "Table on sheet"],
    ["Tabel di lembar", "Table on sheet"],
    ["Tabel / cutlist", "Table / cutlist"],
    ["Leader & catatan", "Leader & notes"],
    ["Simbol furnitur", "Furniture symbols"],
    ["Simbol teknis", "Technical symbols"],
    ["Fitting & tepi", "Fittings & edges"],
    ["Sambungkan ulang", "Reconnect"],
    ["Pilihan SketchUp", "SketchUp selection"],
    ["Seluruh model", "Entire model"],
    ["Seluruh lembar", "All sheets"],
    ["Belum ada lembar", "No sheet yet"],
    ["Hapus lembar aktif", "Delete active sheet"],
    ["Hapus pilihan", "Selection deleted"],
    ["Hapus lembar", "Delete sheet"],
    ["Tambah lembar", "Add sheet"],
    ["Mode pandang baru", "New view mode"],
    ["Tampak proyeksi", "Projected view"],
    ["Tampak furnitur", "Furniture views"],
    ["Letakkan manual", "Place manually"],
    ["Tambah otomatis", "Add automatically"],
    ["Reset ke Scene", "Reset to scene"],
    ["Reset bingkai", "Reset frame"],
    ["Reset posisi", "Reset position"],
    ["Pas ke bingkai", "Fit to frame"],
    ["Paskan lembar", "Fit sheet"],
    ["Paskan (ZE)", "Zoom extents"],
    ["Skala & render", "Scale & render"],
    ["Ketik tebal garis kustom dalam mm (0.01 – 5.00)", "Type custom line weight in mm (0.01 – 5.00)"],
    ["Tebal garis kustom (mm)", "Custom line weight (mm)"],
    ["Pratinjau ketebalan garis", "Line weight preview"],
    ["Preset tebal garis", "Line weight preset"],
    ["Kustom…", "Custom…"],
    ["Skala kustom", "Custom scale"],
    ["Salin ke induk", "Copy to master"],
    ["Salin ke 2D", "Copy to 2D"],
    ["Potong hardware", "Cut hardware"],
    ["Detail sambungan", "Joint detail"],
    ["Penanda potongan", "Section mark"],
    ["Tanda potongan", "Section mark"],
    ["Simbol pelapis tepi", "Edge band symbol"],
    ["Simbol finishing", "Finish symbol"],
    ["Simbol elevasi", "Elevation symbol"],
    ["Simbol engsel", "Hinge symbol"],
    ["Arah serat kayu", "Wood grain direction"],
    ["Arah utara", "North arrow"],
    ["Arah serat", "Grain direction"],
    ["Arah X,Y,Z", "X,Y,Z direction"],
    ["Pelapis tepi", "Edge band"],
    ["Awan revisi", "Revision cloud"],
    ["Catat revisi", "Log revision"],
    ["Panel properti", "Properties panel"],
    ["Palet simbol", "Symbol palette"],
    ["Manajer layer", "Layer manager"],
    ["Default layer", "Set layer default"],
    ["Perintah gambar", "Drawing command"],
    ["Sumber geometri", "Geometry source"],
    ["Jangkar geometri", "Geometry anchors"],
    ["Koordinat kursor", "Cursor coordinates"],
    ["Navigasi kanvas", "Canvas navigation"],
    ["Kanvas gambar 2D", "2D drawing canvas"],
    ["Papan gambar 2D", "2D drawing board"],
    ["Pilihan kanvas", "Canvas selection"],
    ["Bagian inspektor", "Inspector sections"],
    ["Isi inspektor", "Inspector content"],
    ["Ekspor gambar", "Export drawing"],
    ["Gambar siap", "Drawing ready"],
    ["Ekspor siap", "Export ready"],
    ["Kamera diubah", "Camera changed"],
    ["Lepas tautan", "Unlink"],
    ["Lepas viewport", "Remove viewport"],
    ["Kop ringkas", "Compact title block"],
    ["Bingkai tipis", "Thin frame"],
    ["Templat kertas", "Paper template"],
    ["Judul lembar", "Sheet title"],
    ["Lembar aktif", "Active sheet"],
    ["Lembar PDF", "PDF sheets"],
    ["Lebar tabel (mm)", "Table width (mm)"],
    ["Kedalaman (mm)", "Depth (mm)"],
    ["Lebar (mm)", "Width (mm)"],
    ["Tinggi (mm)", "Height (mm)"],
    ["Maks baris", "Max rows"],
    ["Profil cetak", "Print profile"],
    ["PDF vektor", "Vector PDF"],
    ["Ruang DXF", "DXF space"],
    ["Grid kertas", "Paper grid"],
    ["Balon BOM", "BOM balloons"],
    ["Mode OSNAP", "OSNAP mode"],
    ["Cari perintah", "Search commands"],
    ["Tebal garis", "Line weight"],
    ["Jenis garis", "Line type"],
    ["Teks simbol", "Symbol text"],
    ["Jenis simbol", "Symbol type"],
    ["Perbarui teks", "Update text"],
    ["Ganti jenis", "Replace type"],
    ["Lipat panel", "Collapse panel"],
    ["Tutup palet", "Close palette"],
    ["Scene SketchUp", "SketchUp scene"],
    ["Pilih Scene", "Choose scene"],
    ["Pandangan aktif", "Active view"],
    ["Pandang baru", "New view"],
    ["Objek aktif", "Active object"],
    ["Layer aktif", "Active layer"],
    ["Mulai manual", "Start manually"],
    ["Simpan blok", "Save block"],
    ["Edit blok", "Edit block"],
    ["Garis bantu", "Construction line"],
    ["Garis penggaris", "Guide line"],
    ["Gabung garis", "Join lines"],
    ["Garis 45°", "45° tick"],
    ["Geser tampilan", "Pan view"],
    ["Geser kanvas", "Pan canvas"],
    ["Alat cepat", "Quick tools"],
    ["Shortcut alat", "Tool shortcuts"],
    ["Hasil ukur", "Measurement"],
    ["Ukur jarak", "Measure distance"],
    ["Dimensi linear", "Linear dimension"],
    ["Rantai (DCO)", "Continue (DCO)"],
    ["Patokan (DBA)", "Baseline (DBA)"],
    ["Sudut (DAN)", "Angular (DAN)"],
    ["Nilai skala", "Scale value"],
    ["Zona tepi", "Border zones"],
    ["Inci ganda", "Dual inches"],
    ["Rapikan nol", "Trim zeros"],
    ["Putus-putus", "Dashed"],
    ["Sudut 1", "First angle"],
    ["Sudut 3", "Third angle"],
    ["Membatalkan…", "Cancelling…"],
    ["Penghapus", "Eraser"],
    ["Tersimpan", "Saved"],
    ["Dibuka", "Opened"],
    ["Perbesar", "Zoom in"],
    ["Perkecil", "Zoom out"],
    ["Digambar", "Drawn by"],
    ["Diperiksa", "Checked by"],
    ["Tanggal", "Date"],
    ["Duplikat", "Duplicate"],
    ["Paragraf", "Multiline"],
    ["Rotasi", "Rotate"],
    ["Pilihan", "Selection"],
    ["dipilih", "selected"],
    ["tautan", "links"],
    ["lepas", "unlinked"],
    ["lembar", "sheets"],
    ["Jarak", "Distance"],
    ["Sudut", "Angle"],
    ["Pelapis", "Edge band"],
    ["Rentang", "Range"],
    ["Proyek", "Project"],
    ["Klien", "Client"],
    ["Ganti", "Replace"],
    ["Tutup", "Close"]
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
    ["Desimal", "Decimals"], ["Koma", "Comma"], ["Resolusi", "Resolution"],
    ["Awalan", "Prefix"], ["Akhiran", "Suffix"], ["Toleransi", "Tolerance"],
    ["Blok", "Block"], ["Bertingkat", "Stepped"], ["Setengah", "Half"],
    ["Penuh", "Full"], ["Lokal", "Local"], ["Depan", "Front"],
    ["Belakang", "Back"], ["Kanan", "Right"], ["Kiri", "Left"],
    ["Atas", "Top"], ["Bawah", "Bottom"], ["Isometri", "Isometric"],
    ["Potongan", "Section"], ["Pembantu", "Auxiliary"],
    ["Aksonometri", "Axonometric"], ["Perspektif", "Perspective"],
    ["Ledakan", "Exploded"], ["Furnitur", "Furniture"],
    ["Produksi", "Production"], ["Lanskap", "Landscape"],
    ["Potret", "Portrait"], ["Kustom", "Custom"], ["Dari", "From"],
    ["Sampai", "To"], ["Garis", "Line"], ["Kotak", "Rectangle"],
    ["Lingkaran", "Circle"], ["Lingkar", "Circle"], ["Busur", "Arc"],
    ["Poligon", "Polygon"], ["Elips", "Ellipse"], ["Arsir", "Hatch"],
    ["Pindah", "Move"], ["Cermin", "Mirror"], ["Pecah", "Explode"],
    ["Ukur", "Measure"], ["Luas", "Area"], ["Utara", "North"],
    ["Elevasi", "Elevation"], ["Engsel", "Hinge"], ["Sumbu", "Axis"],
    ["Penggaris", "Ruler"], ["Properti", "Properties"],
    ["Inspektor", "Inspector"], ["Objek", "Object"], ["inci", "in"]
  ];

  const escape = value => value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const matchCase = (source, target) => {
    if (source.length > 1 && source === source.toUpperCase() && /[A-Z]/.test(source)) {
      return target.toUpperCase();
    }
    if (source[0] && source[0] === source[0].toUpperCase()) {
      return target[0].toUpperCase() + target.slice(1);
    }
    return target;
  };

  function convert(text, contextEl = null) {
    let out = String(text);
    // Line-type "Penuh" should be "Solid" in CAD English (while cut-kind "Penuh" is "Full")
    if (contextEl?.closest?.("#prop-line-type") && /^\s*Penuh\s*$/i.test(out)) {
      return out.replace(/Penuh/i, "Solid");
    }
    for (const [from, to] of PHRASES) {
      out = out.replace(new RegExp(escape(from), "gi"), match => matchCase(match, to));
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

  const SKIP_SELECTOR = "script, style, #project-name, .parts, .sheet-tabs button span";

  function applyText(node) {
    if (!node.nodeValue?.trim()) return;
    const parent = node.parentElement;
    if (!parent || parent.closest(SKIP_SELECTOR)) return;
    if (!original.has(node)) original.set(node, node.nodeValue);
    const source = original.get(node);
    const next = english ? convert(source, parent) : source;
    if (next !== node.nodeValue) {
      guarded.add(node);
      node.nodeValue = next;
    }
  }

  function applyAttributes(root) {
    const els = root.querySelectorAll ? root.querySelectorAll("[title],[aria-label],[placeholder]") : [];
    for (const element of els) {
      if (element.closest(SKIP_SELECTOR) || element.id === "lang") continue;
      for (const name of ["title", "aria-label", "placeholder"]) {
        if (!element.hasAttribute(name)) continue;
        if (!element.dataset.i18nKey) element.dataset.i18nKey = String(Math.random());
        const mapKey = name + ":" + element.dataset.i18nKey;
        if (!original.has(element)) original.set(element, {});
        const values = original.get(element);
        if (values[mapKey] === undefined) values[mapKey] = element.getAttribute(name);
        const next = english ? convert(values[mapKey], element) : values[mapKey];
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
      if (!english) return;
      for (const record of records) {
        if (record.type === "characterData") {
          const node = record.target;
          if (guarded.has(node)) { guarded.delete(node); continue; }
          original.delete(node);
          applyText(node);
        } else {
          for (const node of record.addedNodes) {
            if (node.nodeType === Node.TEXT_NODE) {
              if (guarded.has(node)) { guarded.delete(node); continue; }
              original.delete(node);
              applyText(node);
            } else if (node.nodeType === Node.ELEMENT_NODE) {
              apply(node);
            }
          }
        }
      }
    }).observe(document.body, { childList: true, characterData: true, subtree: true });
  }

  apply();
})();
