"use strict";

(() => {
  const families = {
    mortise_tenon: ["balok yang menerima lubang", "rel yang membentuk lidah", "Tempelkan ujung rel ke sisi balok penerima."],
    half_lap: ["balok utama", "balok yang menyilang", "Tumpangkan balok 90° dengan tebal dan elevasi sama."],
    dado_rabbet: ["papan yang diberi alur", "panel yang masuk alur", "Tempelkan tepi panel ke muka papan penerima."],
    bridle_joint: ["balok yang dibelah menjadi garpu", "balok yang membentuk lidah", "Tumpangkan ujung balok penerima pada pasangannya 90°."],
    dowel_domino: ["part di salah satu sisi bidang temu", "part di sisi seberangnya", "Rapatkan kedua bidang agar lubang atau slot sejajar."],
    finger_joint: ["papan pertama di sudut kotak", "papan tegak lurus di sudut yang sama", "Tumpangkan ujung papan 90° sepanjang garis sudut."],
    dovetail: ["papan penerima ekor", "papan pembentuk ekor", "Tumpangkan ujung kedua papan 90° sepanjang garis sudut."],
    cam_lock: ["panel samping yang menerima baut", "rak yang menerima cam", "Tempelkan ujung rak ke muka panel samping, dengan muka rak mendatar."]
  };

  const variants = {
    mortise_tenon: {
      blind: "Lubang berhenti di dalam balok. Gunakan untuk menyembunyikan ujung lidah.",
      through: "Lidah keluar di sisi belakang penerima. Atur panjang yang ingin ditampakkan.",
      haunched: "Bahu kecil di samping lidah utama masuk ke takikan yang lebih dangkal.",
      offset: "Pilih rata depan, rata belakang, atau offset untuk menggeser lidah dari tengah.",
      mitred: "Ujung lidah dipotong 45°. Pilih sisi mitre untuk memberi ruang bagi sambungan di sudut.",
      drawbore: "Lubang pasak melintasi lidah. Lihat posisi dan offset bor sebelum menerapkan.",
      twin: "Dua lidah sejajar. Atur jarak antar pusat agar tersisa kayu di tengah.",
      wedged: "Lidah menembus penerima dan ujungnya memiliki belahan untuk baji.",
      angled: "Biarkan stok rel miring sedikit menembus satu muka penerima. Gunakan kemiringan pada satu sumbu."
    },
    half_lap: {
      corner: "Pertemukan ujung kedua balok seperti huruf L. Kedua ujung akan ditakik.",
      t_lap: "Tumpangkan ujung satu balok ke tengah balok lainnya seperti huruf T.",
      cross_lap: "Silangkan bagian tengah kedua balok. Sisakan bahu di kedua arah tiap balok."
    },
    dado_rabbet: {
      through: "Alur lurus mencapai kedua ujung papan. Cocok untuk menerima tepi sekat.",
      stopped: "Atur ujung dan jarak henti alur untuk menyisakan penutup pada papan.",
      rabbet: "Letakkan panel tepat di tepi luar papan untuk membentuk takikan terbuka di sisi."
    },
    bridle_joint: {
      corner: "Pertemukan kedua ujung seperti huruf L. Garpu terbuka menerima lidah di tengah.",
      t_bridle: "Tempatkan ujung balok bergarpu di tengah balok pasangan seperti huruf T."
    },
    dowel_domino: {
      dowel: "Plugin membuat lubang bulat pada kedua part. Pasak dipasang saat perakitan.",
      loose_tenon: "Plugin membuat slot lonjong pada kedua part untuk lidah kayu lepas."
    },
    finger_joint: {
      box: "Potongan persegi berselang-seling pada kedua papan. Sesuaikan jumlah jari dengan lebar sambungan."
    },
    dovetail: {
      through: "Ekor trapesium terlihat di muka luar. Atur jumlah, lebar, dan sudut ekor.",
      half_blind: "Atur ketebalan dinding yang tersisa di muka luar agar ujung ekor tersembunyi."
    },
    cam_lock: {
      cam_lock: "Pola Minifix S100 membuat lubang baut pada panel samping dan rumah cam pada rak.",
      shelf_pin: "Atur jumlah dan jarak lubang pin di panel samping. Rak menjadi acuan posisi."
    }
  };

  function get(kind, variant) {
    const family = families[kind];
    if (!family) return null;
    let [host, guest, placement] = family;
    const overlap = ["half_lap", "bridle_joint", "finger_joint", "dovetail"].includes(kind) || variant === "angled";
    if (variant === "angled") placement = "Miringkan rel hingga menembus satu muka balok penerima.";
    if (variant === "shelf_pin") {
      host = "panel vertikal yang dibor";
      guest = "rak yang menjadi acuan";
      placement = "Tempelkan ujung rak pada sisi panel tempat lubang pin akan dibuat.";
    }
    return { host, guest, placement, overlap, note: variants[kind][variant] || "" };
  }

  window.joineryGuide = { get };
})();
