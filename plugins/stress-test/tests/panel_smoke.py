"""Playwright smoke test for the StressTest Studio WebGL2 HTML dialog & video exporter (v0.6.0)."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
from playwright.sync_api import expect, sync_playwright


ROOT = Path(__file__).resolve().parents[1]
PANEL = ROOT / "src" / "luciansvon_stress_test" / "ui" / "panel.html"
ARTIFACTS = ROOT / ".artifacts" / "panel"

HOST_SCRIPT = """
window.stressCalls = [];
window.videoChunksReceived = 0;
window.videoFramesReceived = 0;
window.mockFfmpegFrames = false;
window.sketchup = {
  ready() { window.stressCalls.push(['ready']); },
  refresh() { window.stressCalls.push(['refresh']); },
  dismiss_studio_error() { window.stressCalls.push(['dismiss_studio_error']); },
  install_solver() { window.stressCalls.push(['install_solver']); },
  import_from_sketchup() { window.stressCalls.push(['import_from_sketchup']); },
  cancel_import() { window.stressCalls.push(['cancel_import']); },
  import_stl_file() { window.stressCalls.push(['import_stl_file']); },
  select_studio_region(v) { window.stressCalls.push(['select_studio_region', v]); },
  set_studio_pick_mode(v) { window.stressCalls.push(['set_studio_pick_mode', v]); },
  set_material(v) { window.stressCalls.push(['set_material', v]); },
  set_grain_direction(v) { window.stressCalls.push(['set_grain_direction', v]); },
  set_part_material(v) { window.stressCalls.push(['set_part_material', v]); },
  set_all_parts_material(v) { window.stressCalls.push(['set_all_parts_material', v]); },
  set_part_ignored(v) { window.stressCalls.push(['set_part_ignored', v]); },
  set_joint_tolerance(v) { window.stressCalls.push(['set_joint_tolerance', v]); },
  set_joint_mode(v) { window.stressCalls.push(['set_joint_mode', v]); },
  set_all_joints_mode(v) { window.stressCalls.push(['set_all_joints_mode', v]); },
  add_manual_joint(v) { window.stressCalls.push(['add_manual_joint', v]); },
  remove_manual_joint(v) { window.stressCalls.push(['remove_manual_joint', v]); },
  remove_joint(v) { window.stressCalls.push(['remove_joint', v]); },
  set_support_type(v) { window.stressCalls.push(['set_support_type', v]); },
  set_force(v) { window.stressCalls.push(['set_force', v]); },
  set_force_unit(v) { window.stressCalls.push(['set_force_unit', v]); },
  set_load_direction(v) { window.stressCalls.push(['set_load_direction', v]); },
  start_pick_support() { window.stressCalls.push(['start_pick_support']); },
  start_pick_load() { window.stressCalls.push(['start_pick_load']); },
  remove_support_pick(v) { window.stressCalls.push(['remove_support_pick', v]); },
  remove_load_pick(v) { window.stressCalls.push(['remove_load_pick', v]); },
  set_load_pick_direction(v) { window.stressCalls.push(['set_load_pick_direction', v]); },
  set_load_pick_force(v) { window.stressCalls.push(['set_load_pick_force', v]); },
  apply_force_to_all_load_picks(v) { window.stressCalls.push(['apply_force_to_all_load_picks', v]); },
  clear_picks() { window.stressCalls.push(['clear_picks']); },
  run_analysis() { window.stressCalls.push(['run_analysis']); },
  cancel_analysis() { window.stressCalls.push(['cancel_analysis']); },
  set_overlay_visible(v) { window.stressCalls.push(['set_overlay_visible', v]); },
  set_overlay_metric(v) { window.stressCalls.push(['set_overlay_metric', v]); },
  set_overlay_scale_mode(v) { window.stressCalls.push(['set_overlay_scale_mode', v]); },
  set_sim_load_factor(v) { window.stressCalls.push(['set_sim_load_factor', v]); },
  toggle_sim_play(v) { window.stressCalls.push(['toggle_sim_play', v]); },
  reset_sim() { window.stressCalls.push(['reset_sim']); },
  clear_overlay() { window.stressCalls.push(['clear_overlay']); },
  set_lifetime_options(v) { window.stressCalls.push(['set_lifetime_options', v]); },
  save_custom_material(jsonStr) {
    window.stressCalls.push(['save_custom_material', jsonStr]);
    const parsed = JSON.parse(jsonStr);
    const savedMat = Object.assign({}, parsed, {
      id: parsed.id || 'custom_uji_smoke',
      builtin: false,
      locked: false,
      group_key: 'pustaka_pribadi',
      group_label: 'Pustaka Pribadi',
      model_type: 'isotropic',
      shear_modulus_mpa: Number((parsed.elastic_modulus_mpa / (2 * (1 + parsed.poisson_ratio))).toFixed(2))
    });
    setTimeout(() => window.StressTestPanel.onMaterialSaved({
      ok: true,
      material: savedMat,
      message: 'Bahan "' + savedMat.name + '" tersimpan ke Pustaka Pribadi.'
    }), 10);
  },
  delete_custom_material(v) {
    window.stressCalls.push(['delete_custom_material', v]);
    setTimeout(() => window.StressTestPanel.onMaterialDeleted({
      ok: true,
      deleted_id: v,
      message: 'Bahan dihapus.'
    }), 10);
  },
  export_material_library() {
    window.stressCalls.push(['export_material_library']);
    setTimeout(() => window.StressTestPanel.onMaterialLibraryIO({
      ok: true,
      count: 1,
      message: 'Pustaka bahan berhasil diekspor.'
    }), 10);
  },
  import_material_library() {
    window.stressCalls.push(['import_material_library']);
    setTimeout(() => window.StressTestPanel.onMaterialLibraryIO({
      ok: true,
      imported_count: 1,
      message: 'Berhasil mengimpor 1 bahan pribadi.'
    }), 10);
  },
  validate_and_prepare() { window.stressCalls.push(['validate_and_prepare']); },
  rename_selected(v) { window.stressCalls.push(['rename_selected', v]); },
  set_rename_scope(v) { window.stressCalls.push(['set_rename_scope', v]); },
  organize_duplicates() { window.stressCalls.push(['organize_duplicates']); },
  auto_name_all() { window.stressCalls.push(['auto_name_all']); },
  select_part(v) { window.stressCalls.push(['select_part', v]); },
  toggle_part_selection(v) { window.stressCalls.push(['toggle_part_selection', v]); },
  select_all_parts() { window.stressCalls.push(['select_all_parts']); },
  clear_part_selection() { window.stressCalls.push(['clear_part_selection']); },
  video_export_start(jsonStr) {
    const parsed = JSON.parse(jsonStr || '{}');
    const useFrames = parsed.mode === 'frames' && Boolean(window.mockFfmpegFrames);
    window.stressCalls.push(['video_export_start', jsonStr]);
    setTimeout(() => window.StressTestPanel.onVideoExportSession({
      ok: true,
      cancelled: false,
      session_id: 'smoke-vid-1',
      mode: useFrames ? 'frames' : 'blob',
      path: 'C:\\\\temp\\\\simulasi.mp4',
      ffmpeg_available: Boolean(window.mockFfmpegFrames)
    }), 10);
  },
  video_export_frame(jsonStr) {
    const parsed = JSON.parse(jsonStr);
    window.videoFramesReceived += 1;
    window.stressCalls.push(['video_export_frame', parsed.index, parsed.data_b64.length]);
    setTimeout(() => window.StressTestPanel.onVideoFrameAck({
      ok: true, session_id: parsed.session_id, index: parsed.index, bytes_written: parsed.data_b64.length
    }), 1);
  },
  video_export_chunk(jsonStr) {
    const parsed = JSON.parse(jsonStr);
    window.videoChunksReceived += 1;
    window.stressCalls.push(['video_export_chunk', parsed.index, parsed.data_b64.length]);
    setTimeout(() => window.StressTestPanel.onVideoChunkAck({
      ok: true, session_id: parsed.session_id, index: parsed.index, bytes_written: parsed.data_b64.length
    }), 5);
  },
  video_export_finish(jsonStr) {
    window.stressCalls.push(['video_export_finish', jsonStr]);
    const isFrames = Boolean(window.mockFfmpegFrames);
    setTimeout(() => window.StressTestPanel.onVideoExportDone({
      ok: true,
      path: 'C:\\\\temp\\\\simulasi.mp4',
      bytes: isFrames ? 262144 : 16384,
      format: 'mp4',
      mode: isFrames ? 'frames' : 'blob',
      message: isFrames ? 'Video simulasi jernih (MP4, 256.0 KB) berhasil disimpan.' : 'Video berhasil disimpan.'
    }), 10);
  },
  video_export_cancel(jsonStr) { window.stressCalls.push(['video_export_cancel', jsonStr]); },
  export_report(jsonStr) {
    const parsed = JSON.parse(jsonStr);
    window.stressCalls.push(['export_report', parsed.format, (parsed.image_jpeg_b64 || '').length]);
    setTimeout(() => window.StressTestPanel.onReportExportDone({
      ok: true, path: 'C:\\\\temp\\\\laporan.pdf', bytes: 24576, format: parsed.format, message: 'Laporan PDF (24.0 KB) berhasil disimpan.'
    }), 10);
  }
};
"""


def _mat_entry(
    mid: str,
    name: str,
    group_key: str,
    group_label: str,
    category: str,
    e_mpa: float,
    nu: float,
    bend_mpa: float,
    rho: float,
    source: str,
    criterion: str = "bending_strength",
    yield_mpa: float | None = None,
    ult_mpa: float | None = None,
    k1: float = 0.8,
    k2: float = 1.0,
) -> dict:
    y = yield_mpa if yield_mpa is not None else bend_mpa
    u = ult_mpa if ult_mpa is not None else max(bend_mpa, y)
    return {
        "id": mid,
        "name": name,
        "model_type": "isotropic",
        "group_key": group_key,
        "group_label": group_label,
        "category": category,
        "category_label": group_label,
        "safety_criterion": criterion,
        "elastic_modulus_mpa": e_mpa,
        "poisson_ratio": nu,
        "shear_modulus_mpa": round(e_mpa / (2.0 * (1.0 + nu)), 2),
        "bending_strength_mpa": bend_mpa,
        "yield_strength_mpa": y,
        "ultimate_strength_mpa": u,
        "density_kg_m3": rho,
        "k_def_sc1": k1,
        "k_def_sc2": k2,
        "source": source,
        "builtin": True,
        "locked": True,
    }


def build_18_materials_catalog() -> list[dict]:
    return [
        # Papan Olahan (6)
        _mat_entry("multipleks_20", "Multipleks Meranti / Standar", "papan_olahan", "Papan Olahan", "engineered_wood", 9858, 0.35, 35, 680, "EN 636 Plywood"),
        _mat_entry("multipleks_birch", "Multipleks Birch (Baltic Birch)", "papan_olahan", "Papan Olahan", "engineered_wood", 12500, 0.35, 52, 700, "EN 636 Birch"),
        _mat_entry("blockboard_18", "Blockboard / Teakblock", "papan_olahan", "Papan Olahan", "engineered_wood", 7200, 0.34, 28, 560, "SNI 01-4449"),
        _mat_entry("mdf_18", "MDF Standar Interior", "papan_olahan", "Papan Olahan", "fibreboard", 2500, 0.30, 22, 750, "EN 622-5", k1=2.25, k2=3.0),
        _mat_entry("hdf_hmr", "HDF / HMR Tahan Lembap", "papan_olahan", "Papan Olahan", "fibreboard", 3800, 0.30, 32, 820, "EN 622-5 HDF", k1=1.80, k2=2.40),
        _mat_entry("particle_board", "Particle Board / Chipboard", "papan_olahan", "Papan Olahan", "fibreboard", 1800, 0.30, 12, 650, "EN 312", k1=2.25, k2=3.0),
        # Kayu Utuh (6)
        _mat_entry("kayu_jati", "Kayu Jati (Teak)", "kayu_utuh", "Kayu Utuh", "solid_wood", 12000, 0.35, 90, 650, "SNI 7973 Jati", k1=0.60, k2=0.80),
        _mat_entry("kayu_merbau", "Kayu Merbau / Ulin Kelas I", "kayu_utuh", "Kayu Utuh", "solid_wood", 15000, 0.35, 110, 800, "SNI 7973 Merbau", k1=0.60, k2=0.80),
        _mat_entry("kayu_kamper", "Kayu Kamper / Bangkirai", "kayu_utuh", "Kayu Utuh", "solid_wood", 13200, 0.35, 85, 760, "SNI 7973 Bangkirai", k1=0.60, k2=0.80),
        _mat_entry("kayu_mahoni", "Kayu Mahoni / Sungkai", "kayu_utuh", "Kayu Utuh", "solid_wood", 9200, 0.35, 65, 560, "Pustaka Kayu Tropis", k1=0.60, k2=0.80),
        _mat_entry("kayu_oak", "Kayu White Oak (Ek Putih)", "kayu_utuh", "Kayu Utuh", "solid_wood", 12200, 0.35, 96, 740, "USDA Wood Handbook", k1=0.60, k2=0.80),
        _mat_entry("kayu_pinus", "Kayu Pinus / Jati Belanda", "kayu_utuh", "Kayu Utuh", "solid_wood", 8500, 0.35, 48, 480, "EN 338 C24", k1=0.60, k2=0.80),
        # Logam Rangka (3)
        _mat_entry("besi_hollow_ss400", "Besi Hollow / Pipa Baja Ringan", "logam_rangka", "Logam Rangka", "steel", 200000, 0.30, 245, 7850, "JIS G 3101 SS400", criterion="yield_strength", yield_mpa=245, ult_mpa=400, k1=0.0, k2=0.0),
        _mat_entry("stainless_304", "Stainless Steel 304", "logam_rangka", "Logam Rangka", "steel", 193000, 0.29, 215, 7900, "ASTM A240 304", criterion="yield_strength", yield_mpa=215, ult_mpa=505, k1=0.0, k2=0.0),
        _mat_entry("aluminium_6063", "Aluminium Ekstrusi 6063-T5", "logam_rangka", "Logam Rangka", "aluminium", 68900, 0.33, 145, 2700, "ASTM B221 6063-T5", criterion="yield_strength", yield_mpa=145, ult_mpa=185, k1=0.0, k2=0.0),
        # Kaca, Batu & Akrilik (3)
        _mat_entry("kaca_tempered", "Kaca Tempered Bangunan", "kaca_batu_akrilik", "Kaca, Batu & Akrilik", "brittle_glass_stone", 70000, 0.22, 120, 2500, "EN 12150", k1=0.0, k2=0.0),
        _mat_entry("marmer_granit", "Batu Granit / Marmer Top Meja", "kaca_batu_akrilik", "Kaca, Batu & Akrilik", "brittle_glass_stone", 50000, 0.25, 14, 2700, "ASTM C880", k1=0.0, k2=0.0),
        _mat_entry("akrilik_pmma", "Akrilik Tebal (PMMA Cast)", "kaca_batu_akrilik", "Kaca, Batu & Akrilik", "polymer_acrylic", 3000, 0.37, 60, 1190, "ISO 7823-1", criterion="yield_strength", yield_mpa=60, ult_mpa=72, k1=1.20, k2=1.40),
    ]


def _make_box(x0: float, y0: float, z0: float, x1: float, y1: float, z1: float, v_off: int) -> tuple[list, list]:
    verts = [
        [x0, y0, z0], [x1, y0, z0], [x1, y1, z0], [x0, y1, z0],
        [x0, y0, z1], [x1, y0, z1], [x1, y1, z1], [x0, y1, z1],
    ]
    tris = [
        [0, 3, 2], [0, 2, 1],
        [4, 5, 6], [4, 6, 7],
        [0, 1, 5], [0, 5, 4],
        [1, 2, 6], [1, 6, 5],
        [2, 3, 7], [2, 7, 6],
        [3, 0, 4], [3, 4, 7],
    ]
    tris = [[a + v_off, b + v_off, c + v_off] for a, b, c in tris]
    return verts, tris


def build_box_mesh_fixture() -> dict:
    verts, tris = _make_box(0.0, 0.0, 0.0, 1381.0, 994.0, 20.0, 0)
    faces = [
        {
            "id": "f1", "entity_type": "Face", "entity_pid": "205", "label": "Bidang X = 0",
            "tri_start": 10, "tri_count": 2,
            "polygon_mm": [verts[0], verts[3], verts[7], verts[4]],
            "normal": [-1.0, 0.0, 0.0], "center_mm": [0.0, 497.0, 10.0], "area_mm2": 19880.0,
        },
        {
            "id": "f2", "entity_type": "Face", "entity_pid": "206", "label": "Bidang Atas",
            "tri_start": 2, "tri_count": 2,
            "polygon_mm": [verts[4], verts[5], verts[6], verts[7]],
            "normal": [0.0, 0.0, 1.0], "center_mm": [690.5, 497.0, 20.0], "area_mm2": 1372714.0,
        },
    ]
    edges = [
        {
            "id": "e1", "entity_type": "Edge", "entity_pid": "301", "label": "Tepi Ujung 994 mm",
            "segment_mm": [verts[5], verts[6]],
            "midpoint_mm": [1381.0, 497.0, 20.0], "length_mm": 994.0,
        }
    ]
    return {
        "source": "sketchup",
        "part_name": "papan-test",
        "target_pid": 101,
        "dimensions_mm": {"panjang": 1381.0, "lebar": 994.0, "tebal": 20.0},
        "vertices_mm": verts,
        "triangles": tris,
        "pickable_faces": faces,
        "pickable_edges": edges,
    }


def build_assembly_mesh_fixture() -> dict:
    v0, t0 = _make_box(0.0, 0.0, 0.0, 420.0, 500.0, 700.0, 0)
    v1, t1 = _make_box(420.0, 0.0, 660.0, 1200.0, 500.0, 720.0, len(v0))
    v2, t2 = _make_box(1210.0, 200.0, 520.0, 1340.0, 300.0, 700.0, len(v0) + len(v1))
    verts = v0 + v1 + v2
    tris = t0 + t1 + t2
    parts = [
        {"part_id": "part_kaki", "name": "Kaki Kiri", "material_id": "kayu_jati", "ignored": False, "color": "#4f8df5", "tri_start": 0, "tri_count": len(t0)},
        {"part_id": "part_daun", "name": "Daun Meja", "material_id": "multipleks_20", "ignored": False, "color": "#38bdf8", "tri_start": len(t0), "tri_count": len(t1)},
        {"part_id": "part_rak", "name": "Hiasan Samping", "material_id": "mdf_18", "ignored": False, "color": "#94a3b8", "tri_start": len(t0) + len(t1), "tri_count": len(t2)},
    ]
    faces = [
        {
            "id": "af1", "part_id": "part_kaki", "entity_type": "Face", "entity_pid": "501",
            "tri_start": 0, "tri_count": 2,
            "label": "Alas Kaki Kiri", "polygon_mm": [verts[0], verts[1], verts[2], verts[3]],
            "normal": [0.0, 0.0, -1.0], "center_mm": [210.0, 250.0, 0.0], "area_mm2": 210000.0,
        },
        {
            "id": "af2", "part_id": "part_daun", "entity_type": "Face", "entity_pid": "502",
            "tri_start": 14, "tri_count": 2,
            "label": "Permukaan Atas Daun", "polygon_mm": [verts[12], verts[13], verts[14], verts[15]],
            "normal": [0.0, 0.0, 1.0], "center_mm": [810.0, 250.0, 720.0], "area_mm2": 390000.0,
        },
        {
            "id": "af3", "part_id": "part_rak", "entity_type": "Face", "entity_pid": "503",
            "tri_start": 28, "tri_count": 2,
            "label": "Sisi Hiasan", "polygon_mm": [verts[16], verts[17], verts[21], verts[20]],
            "normal": [0.0, -1.0, 0.0], "center_mm": [1275.0, 200.0, 610.0], "area_mm2": 23400.0,
        },
    ]
    edges = [
        {
            "id": "ae1", "part_id": "part_daun", "entity_type": "Edge", "entity_pid": "601",
            "label": "Tepi Ujung Daun Meja", "segment_mm": [verts[13], verts[14]],
            "midpoint_mm": [1200.0, 250.0, 720.0], "length_mm": 500.0,
        },
    ]
    return {
        "source": "sketchup",
        "part_name": "Meja Kerja",
        "target_pid": 900,
        "dimensions_mm": {"panjang": 1340.0, "lebar": 500.0, "tebal": 720.0},
        "vertices_mm": verts,
        "triangles": tris,
        "pickable_faces": faces,
        "pickable_edges": edges,
        "parts": parts,
    }


def build_surface_mesh_fixture(max_disp_z: float = -18.8143, max_vm: float = 3.123, min_sf: float = 1.85) -> dict:
    box = build_box_mesh_fixture()
    disps = [[0.0, 0.0, 0.0] if v[0] < 1.0 else [0.0, 0.0, max_disp_z] for v in box["vertices_mm"]]
    vm = [max_vm if v[0] < 1.0 else 0.15 for v in box["vertices_mm"]]
    dmag = [0.0 if v[0] < 1.0 else abs(max_disp_z) for v in box["vertices_mm"]]
    sf = [min_sf if v[0] < 1.0 else 15.0 for v in box["vertices_mm"]]
    return {
        "vertex_count": len(box["vertices_mm"]),
        "triangle_count": len(box["triangles"]),
        "vertices_undeformed_mm": box["vertices_mm"],
        "displacements_mm": disps,
        "triangles": box["triangles"],
        "vertex_scalars": {"von_mises_mpa": vm, "displacement_mm": dmag, "safety_factor": sf},
    }


def build_subdivided_plate_surface_mesh(
    nx: int = 16,
    ny: int = 10,
    lx: float = 1381.0,
    ly: float = 994.0,
    lz: float = 20.0,
    max_disp_z: float = -6275.8,
    max_vm: float = 1108.41,
    min_sf: float = 0.032,
) -> dict:
    verts: list[list[float]] = []
    disps: list[list[float]] = []
    vm: list[float] = []
    dmag: list[float] = []
    sf: list[float] = []

    def vid(ix: int, iy: int, iz: int) -> int:
        return iz * ((ny + 1) * (nx + 1)) + iy * (nx + 1) + ix

    for iz in (0, 1):
        z = lz * iz
        for iy in range(ny + 1):
            y = ly * (iy / ny)
            for ix in range(nx + 1):
                t = ix / nx
                x = lx * t
                dz = max_disp_z * (t * t)
                stress = max(1.2, max_vm * ((1.0 - t) ** 2))
                s_factor = min(15.0, min_sf / max(0.02, (1.0 - t) ** 2))
                verts.append([x, y, z])
                disps.append([0.0, 0.0, dz])
                vm.append(stress)
                dmag.append(abs(dz))
                sf.append(s_factor)

    tris: list[list[int]] = []
    for iy in range(ny):
        for ix in range(nx):
            b00 = vid(ix, iy, 0)
            b10 = vid(ix + 1, iy, 0)
            b01 = vid(ix, iy + 1, 0)
            b11 = vid(ix + 1, iy + 1, 0)
            tris.extend([[b00, b01, b11], [b00, b11, b10]])
            t00 = vid(ix, iy, 1)
            t10 = vid(ix + 1, iy, 1)
            t01 = vid(ix, iy + 1, 1)
            t11 = vid(ix + 1, iy + 1, 1)
            tris.extend([[t00, t10, t11], [t00, t11, t01]])

    for ix in range(nx):
        bf0 = vid(ix, 0, 0)
        bf1 = vid(ix + 1, 0, 0)
        tf0 = vid(ix, 0, 1)
        tf1 = vid(ix + 1, 0, 1)
        tris.extend([[bf0, bf1, tf1], [bf0, tf1, tf0]])
        bb0 = vid(ix, ny, 0)
        bb1 = vid(ix + 1, ny, 0)
        tb0 = vid(ix, ny, 1)
        tb1 = vid(ix + 1, ny, 1)
        tris.extend([[bb0, tb1, bb1], [bb0, tb0, tb1]])

    for iy in range(ny):
        bl0 = vid(0, iy, 0)
        bl1 = vid(0, iy + 1, 0)
        tl0 = vid(0, iy, 1)
        tl1 = vid(0, iy + 1, 1)
        tris.extend([[bl0, tl1, bl1], [bl0, tl0, tl1]])
        br0 = vid(nx, iy, 0)
        br1 = vid(nx, iy + 1, 0)
        tr0 = vid(nx, iy, 1)
        tr1 = vid(nx, iy + 1, 1)
        tris.extend([[br0, br1, tr1], [br0, tr1, tr0]])

    return {
        "vertex_count": len(verts),
        "triangle_count": len(tris),
        "vertices_undeformed_mm": verts,
        "displacements_mm": disps,
        "triangles": tris,
        "vertex_scalars": {"von_mises_mpa": vm, "displacement_mm": dmag, "safety_factor": sf},
    }


def build_three_sided_plate_surface_mesh(
    nx: int = 16,
    ny: int = 12,
    lx: float = 1381.0,
    ly: float = 994.0,
    lz: float = 20.0,
    max_disp_z: float = -1742.0,
    max_vm: float = 432.0,
    min_sf: float = 0.081,
) -> dict:
    import math
    verts: list[list[float]] = []
    disps: list[list[float]] = []
    vm: list[float] = []
    dmag: list[float] = []
    sf: list[float] = []
    part_indices: list[int] = []

    def vid(ix: int, iy: int, iz: int) -> int:
        return iz * ((ny + 1) * (nx + 1)) + iy * (nx + 1) + ix

    for iz in (0, 1):
        z = lz * iz
        for iy in range(ny + 1):
            v = iy / ny
            y = ly * v
            sin_y = math.sin(math.pi * v)
            for ix in range(nx + 1):
                u = ix / nx
                x = lx * u
                dz = max_disp_z * sin_y * (u ** 0.75)
                center_peak = (1.0 - abs(2.0 * v - 1.0)) * min(1.0, u * 1.4)
                stress = max(12.0, max_vm * (0.25 + 0.75 * center_peak))
                s_factor = min(15.0, min_sf / max(0.05, 0.25 + 0.75 * center_peak))
                verts.append([x, y, z])
                disps.append([0.0, 0.0, dz])
                vm.append(stress)
                dmag.append(abs(dz))
                sf.append(s_factor)
                part_indices.append(0)

    tris: list[list[int]] = []
    for iy in range(ny):
        for ix in range(nx):
            b00, b10 = vid(ix, iy, 0), vid(ix + 1, iy, 0)
            b01, b11 = vid(ix, iy + 1, 0), vid(ix + 1, iy + 1, 0)
            tris.extend([[b00, b01, b11], [b00, b11, b10]])
            t00, t10 = vid(ix, iy, 1), vid(ix + 1, iy, 1)
            t01, t11 = vid(ix, iy + 1, 1), vid(ix + 1, iy + 1, 1)
            tris.extend([[t00, t10, t11], [t00, t11, t01]])

    for ix in range(nx):
        tris.extend([[vid(ix, 0, 0), vid(ix + 1, 0, 0), vid(ix + 1, 0, 1)], [vid(ix, 0, 0), vid(ix + 1, 0, 1), vid(ix, 0, 1)]])
        tris.extend([[vid(ix, ny, 0), vid(ix + 1, ny, 1), vid(ix + 1, ny, 0)], [vid(ix, ny, 0), vid(ix, ny, 1), vid(ix + 1, ny, 1)]])

    for iy in range(ny):
        tris.extend([[vid(0, iy, 0), vid(0, iy + 1, 1), vid(0, iy + 1, 0)], [vid(0, iy, 0), vid(0, iy, 1), vid(0, iy + 1, 1)]])
        tris.extend([[vid(nx, iy, 0), vid(nx, iy + 1, 0), vid(nx, iy + 1, 1)], [vid(nx, iy, 0), vid(nx, iy + 1, 1), vid(nx, iy, 1)]])

    return {
        "vertex_count": len(verts),
        "triangle_count": len(tris),
        "vertices_undeformed_mm": verts,
        "displacements_mm": disps,
        "triangles": tris,
        "vertex_part_indices": part_indices,
        "vertex_scalars": {"von_mises_mpa": vm, "displacement_mm": dmag, "safety_factor": sf},
    }


def build_two_part_joint_failure_surface_mesh() -> dict:
    v0, t0 = _make_box(0.0, 0.0, 0.0, 60.0, 200.0, 200.0, 0)
    v1, t1 = _make_box(60.0, 0.0, 60.0, 180.0, 200.0, 140.0, len(v0))
    verts = v0 + v1
    tris = t0 + t1
    disps = [[0.0, 0.0, 0.0] if v[0] <= 60.0 else [0.35, 0.0, -0.10] for v in verts]
    vm = [1.05 if i < len(v0) else 1.65 for i in range(len(verts))]
    dmag = [0.0 if v[0] <= 60.0 else 0.36 for v in verts]
    sf = [85.0 if i < len(v0) else 54.0 for i in range(len(verts))]
    part_indices = [0] * len(v0) + [1] * len(v1)
    return {
        "vertex_count": len(verts),
        "triangle_count": len(tris),
        "vertices_undeformed_mm": verts,
        "displacements_mm": disps,
        "triangles": tris,
        "vertex_part_indices": part_indices,
        "vertex_scalars": {"von_mises_mpa": vm, "displacement_mm": dmag, "safety_factor": sf},
    }


BASE_PAYLOAD = {
    "ok": True,
    "badge_text": "papan-test · 1381×994×20 mm",
    "has_name": True,
    "display_name": "papan-test",
    "panjang_text": "1381",
    "lebar_text": "994",
    "tebal_text": "20",
    "catalog": {
        "materials": build_18_materials_catalog(),
        "support_types": [{"id": "fixed_end", "name": "Jepit Satu Ujung"}],
    },
    "naming": {
        "selected_pids": [101],
        "selected_valid_count": 1,
        "selected_primary_name": "papan-test",
        "selected_same_size_count": 1,
        "total_count": 1,
        "unnamed_count": 0,
        "parts": [{"pid": 101, "name": "papan-test", "has_name": True, "is_selected": True, "same_size_total": 1, "dimensions_label": "1381×994×20 mm"}],
        "rename_scope": "all_same_size",
        "feedback": None,
    },
    "setup": {
        "material_id": "multipleks_20",
        "support_type_id": "fixed_end",
        "force_unit": "kg",
        "force_display_text": "20",
        "force_text": "196.13",
        "force_n": 196.13,
        "force_kg": 20.0,
        "load_direction": "-Z",
        "active_pick_mode": None,
        "has_picks": True,
        "support_pick": {"entity_type": "Face", "entity_pid": "205", "label": "Bidang X = 0"},
        "load_pick": {"entity_type": "Edge", "entity_pid": "301", "label": "Tepi Ujung 994 mm"},
        "overlap_warning": None,
        "validation": None,
    },
}


def find_browser(explicit: str | None) -> str | None:
    if explicit:
        return explicit
    for candidate in (
        r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
        r"C:\Program Files\Microsoft\Edge\Application\msedge.exe",
        r"C:\Program Files\Google\Chrome\Application\chrome.exe",
    ):
        if Path(candidate).is_file():
            return candidate
    return None


def assert_no_horizontal_overflow(page, label: str) -> None:
    overflow = page.evaluate("document.documentElement.scrollWidth > document.documentElement.clientWidth + 1")
    assert not overflow, f"Detected horizontal overflow at {label}"


def count_non_blank_canvas_pixels(page) -> int:
    return page.evaluate(
        """() => {
          const src = document.getElementById('studio-canvas');
          if (!src || src.width < 10 || src.height < 10) return 0;
          const tmp = document.createElement('canvas');
          tmp.width = 64;
          tmp.height = 64;
          const ctx = tmp.getContext('2d');
          ctx.drawImage(src, 0, 0, 64, 64);
          const data = ctx.getImageData(0, 0, 64, 64).data;
          let count = 0;
          for (let i = 3; i < data.length; i += 4) {
            if (data[i] > 10) count += 1;
          }
          return count;
        }"""
    )


def run_studio_cad_matlib_and_load_flow(browser) -> None:
    ctx = browser.new_context(viewport={"width": 1220, "height": 780}, color_scheme="light")
    page = ctx.new_page()
    errors: list[str] = []
    page.on("pageerror", lambda err: errors.append(str(err)))
    page.on("console", lambda msg: errors.append(msg.text) if msg.type == "error" else None)
    page.add_init_script(HOST_SCRIPT)
    page.goto(PANEL.as_uri())

    # 1. Empty state with missing solver
    payload = json.loads(json.dumps(BASE_PAYLOAD))
    payload["ok"] = False
    payload["studio"] = {"has_model": False, "source": None, "model_version": 0, "error": None, "mesh": None}
    payload["solver"] = {
        "available": False,
        "installing": False,
        "message": "Mesin hitung belum lengkap (gmsh.exe, ccx.exe).",
        "install_state": {"state": "idle", "detail": ""},
    }
    payload["analysis"] = {
        "state": "idle",
        "status_text": None,
        "error": None,
        "result_id": None,
        "result": None,
        "surface_mesh": None,
        "overlay": {"has_result": False, "visible": False, "metric": "von_mises_mpa", "scale_mode": "auto", "load_factor": 1.0, "playing": False},
    }
    page.evaluate(f"window.StressTestPanel.render({json.dumps(payload)})")

    expect(page.locator("#solver-banner")).to_be_visible()
    expect(page.locator("#viewport-empty")).to_be_visible()
    expect(page.locator("#btn-import-sketchup")).to_be_hidden()
    expect(page.locator("#btn-import-stl")).to_be_hidden()
    page.locator("#tab-step-3").click()
    expect(page.locator("#sim-row")).to_be_hidden()
    expect(page.locator("#export-drawer")).to_be_hidden()
    page.locator("#tab-step-1").click()

    page.locator("#btn-install-solver").click()
    page.locator("#btn-empty-import-su").click()
    expect(page.locator("#viewport-import-overlay")).to_be_visible()
    page.evaluate('window.StressTestPanel.onImportProgress({ active: true, percent: 45, phase: "Membaca bagian 2 dari 4...", detail: "Kaki Meja" })')
    expect(page.locator("#import-progress-percent")).to_have_text("45%")
    expect(page.locator("#import-progress-title")).to_contain_text("Membaca bagian 2")
    page.locator("#btn-cancel-import").click()
    expect(page.locator("#viewport-import-overlay")).to_be_hidden()
    expect(page.locator("#btn-empty-import-stl")).to_be_enabled()
    page.locator("#btn-empty-import-stl").click()
    assert_no_horizontal_overflow(page, "1220x780 empty")

    ARTIFACTS.mkdir(parents=True, exist_ok=True)
    page.screenshot(path=str(ARTIFACTS / "studio-light-empty.png"))

    # 2. Load Studio 3D mesh & test Inventor Material Library modal
    payload_cad = json.loads(json.dumps(BASE_PAYLOAD))
    payload_cad["studio"] = {
        "has_model": True,
        "source": "sketchup",
        "model_version": 1,
        "part_name": "papan-test",
        "target_pid": 101,
        "panjang_mm": 1381.0,
        "lebar_mm": 994.0,
        "tebal_mm": 20.0,
        "mesh": build_box_mesh_fixture(),
    }
    payload_cad["solver"] = {"available": True, "gmsh_version": "4.15.2", "ccx_version": "2.24", "installing": False}
    payload_cad["analysis"] = payload["analysis"]
    page.evaluate(f"window.StressTestPanel.render({json.dumps(payload_cad)})")
    page.wait_for_timeout(150)

    expect(page.locator("#viewport-empty")).to_be_hidden()
    expect(page.locator("#studio-source-pill")).to_contain_text("papan-test")
    expect(page.locator("#val-panjang")).to_have_text("1381")
    non_blank = count_non_blank_canvas_pixels(page)
    assert non_blank > 50, f"Expected WebGL2 studio canvas to draw board, got {non_blank} non-blank pixels"

    # Open Material Library Modal
    page.locator("#btn-open-material-lib").click()
    expect(page.locator("#material-library-modal")).to_be_visible()
    expect(page.locator("#matlib-list .matlib-item")).to_have_count(18)
    page.locator("#matlib-search").fill("Kaca")
    expect(page.locator("#matlib-list .matlib-item")).to_have_count(3)
    page.locator("#matlib-search").fill("Kaca Tempered")
    expect(page.locator("#matlib-list .matlib-item")).to_have_count(1)
    page.locator("#matlib-search").fill("")
    expect(page.locator("#matlib-list .matlib-item")).to_have_count(18)

    # Built-in is locked
    expect(page.locator("#matlib-lock-banner")).to_be_visible()
    expect(page.locator("#matlib-btn-save")).to_be_hidden()

    # Duplicate -> edit -> test GPa unit conversion + invalid 0 MPa check + AI JSON auto-fill
    page.locator("#matlib-btn-duplicate").click()
    expect(page.locator("#matlib-lock-banner")).to_be_hidden()
    expect(page.locator("#matlib-btn-save")).to_be_visible()

    page.locator("#mat-u-e").select_option("GPa")
    page.locator("#mat-f-e").fill("10")
    expect(page.locator("#mat-c-e")).to_contain_text("= 10000 MPa")
    expect(page.locator("#mat-f-g")).not_to_have_value("Tidak valid")

    page.locator("#mat-f-bend").fill("0")
    expect(page.locator("#matlib-errors")).to_be_visible()
    expect(page.locator("#matlib-btn-save")).to_be_disabled()

    ai_json = json.dumps({
        "name": "Multipleks 18mm Toko Jaya",
        "category": "engineered_wood",
        "elastic_modulus_mpa": 9400,
        "poisson_ratio": 0.34,
        "density_kg_m3": 665,
        "bending_strength_mpa": 36,
        "yield_strength_mpa": 36,
        "ultimate_strength_mpa": 44,
        "source": "Brosur Toko Jaya 2026"
    })
    page.locator("#matlib-ai-box summary").click()
    page.locator("#matlib-ai-paste").fill(ai_json)
    page.locator("#matlib-btn-parse-ai").click()
    expect(page.locator("#mat-f-name")).to_have_value("Multipleks 18mm Toko Jaya")
    expect(page.locator("#matlib-btn-save")).to_be_enabled()
    page.screenshot(path=str(ARTIFACTS / "studio-v060-1220-matlib.png"))

    page.locator("#matlib-btn-save").click()
    page.wait_for_timeout(50)
    expect(page.locator("#material-library-modal")).to_be_hidden()

    # Verify solid_wood orthotropic grain selector visibility & callback
    expect(page.locator("#wood-grain-wrap")).to_be_hidden()
    payload_wood = json.loads(json.dumps(payload_cad))
    payload_wood["setup"]["material_id"] = "kayu_jati"
    payload_wood["setup"]["grain_direction"] = "auto"
    page.evaluate(f"window.StressTestPanel.render({json.dumps(payload_wood)})")
    page.wait_for_timeout(80)
    expect(page.locator("#wood-grain-wrap")).to_be_visible()
    page.locator("#sel-grain-direction").select_option("y")
    call_names = page.evaluate("window.stressCalls.map((c) => c[0])")
    assert "set_grain_direction" in call_names, f"Expected set_grain_direction call, got {call_names}"
    page.screenshot(path=str(ARTIFACTS / "studio-v060-1220-wood-grain.png"))
    page.evaluate(f"window.StressTestPanel.render({json.dumps(payload_cad)})")
    page.wait_for_timeout(50)

    # 3. Proceed to Step 2 -> verify kg|N switcher, quick presets, and 3D picking
    page.locator("#btn-next-step-2").click()
    expect(page.locator("#pane-step-2")).to_be_visible()
    expect(page.locator("#btn-unit-kg")).to_have_class("unit-btn is-active")
    expect(page.locator(".preset-chip-btn")).to_have_count(4)

    page.locator('.preset-chip-btn[data-force-kg="80"]').click()
    expect(page.locator("#inp-force")).to_have_value("80")
    expect(page.locator("#force-equiv-note")).to_contain_text("784")
    page.locator("#btn-unit-n").click()

    page.locator("#btn-pick-support").click()
    expect(page.locator("#viewport-pick-banner")).to_be_visible()
    expect(page.locator("#btn-pick-cancel")).to_have_text("Selesai")
    box = page.locator("#studio-canvas").bounding_box()
    assert box and box["width"] > 400

    # Left-drag during pick mode orbits camera without firing select_studio_region
    cx = box["x"] + box["width"] * 0.5
    cy = box["y"] + box["height"] * 0.5
    before_drag_picks = len([c for c in page.evaluate("window.stressCalls") if c[0] == "select_studio_region"])
    page.mouse.move(cx, cy)
    page.mouse.down()
    page.mouse.move(cx + 32, cy + 14, steps=5)
    page.mouse.up()
    after_drag_picks = len([c for c in page.evaluate("window.stressCalls") if c[0] == "select_studio_region"])
    assert after_drag_picks == before_drag_picks, "Left-drag orbit must not trigger a region pick"

    # Short click adds pick AND keeps multi-pick mode open until user clicks Selesai
    page.mouse.click(cx, cy)
    expect(page.locator("#viewport-pick-banner")).to_be_visible()
    page.locator("#btn-pick-cancel").click()
    expect(page.locator("#viewport-pick-banner")).to_be_hidden()

    # Render twin-leg component scenario (4 supports sharing entity_pid '501' with unique id & part_id) -> '+ Tambah di 3D'
    expect(page.locator("#btn-pick-support")).to_have_text("+ Tambah di 3D")
    twin_legs = json.loads(json.dumps(payload_cad))
    twin_legs["setup"]["support_picks"] = [
        {"id": f"leg-{i}-f501", "part_id": f"leg-{i}", "part_name": f"Kaki {i}", "entity_type": "Face", "entity_pid": "501", "label": "Alas Kaki"}
        for i in range(1, 5)
    ]
    page.evaluate(f"window.StressTestPanel.render({json.dumps(twin_legs)})")
    expect(page.locator("#support-status")).to_contain_text("4 titik ditandai")
    expect(page.locator("#btn-pick-support")).to_have_text("+ Tambah di 3D")
    expect(page.locator("#support-picks-list .pick-chip")).to_have_count(4)

    calls = page.evaluate("window.stressCalls")
    call_names = [c[0] for c in calls]
    for expected in (
        "install_solver",
        "import_from_sketchup",
        "import_stl_file",
        "save_custom_material",
        "set_force",
        "set_force_unit",
        "set_studio_pick_mode",
        "select_studio_region",
    ):
        assert expected in call_names, f"Missing expected Studio callback {expected}: {call_names}"

    page.screenshot(path=str(ARTIFACTS / "studio-light-3d-cad.png"))
    assert not errors, f"Console/page errors in light Studio/MatLib flow: {errors}"
    ctx.close()


def run_solved_contour_and_video_export_flow(browser) -> None:
    # Minimal studio target size (720x540) in dark mode + INC-0001 banner check + WebGL2 contour + real video export
    ctx = browser.new_context(viewport={"width": 720, "height": 540}, color_scheme="dark")
    page = ctx.new_page()
    errors: list[str] = []
    page.on("pageerror", lambda err: errors.append(str(err)))
    page.on("console", lambda msg: errors.append(msg.text) if msg.type == "error" else None)
    page.add_init_script(HOST_SCRIPT)
    page.goto(PANEL.as_uri())

    payload = json.loads(json.dumps(BASE_PAYLOAD))
    payload["studio"] = {
        "has_model": True,
        "source": "stl",
        "model_version": 2,
        "part_name": "papan-test",
        "target_pid": "stl:papan-test",
        "panjang_mm": 1381.0,
        "lebar_mm": 994.0,
        "tebal_mm": 20.0,
        "error": "Pilih tepat satu Grup atau Komponen solid tertutup di SketchUp terlebih dahulu sebelum klik Impor.",
        "mesh": build_box_mesh_fixture(),
    }
    payload["solver"] = {"available": True, "gmsh_version": "4.15.2", "ccx_version": "2.24", "installing": False}
    payload["setup"]["validation"] = {"valid": True, "summary": "Paket siap dihitung.", "errors": []}
    payload["analysis"] = {
        "state": "succeeded",
        "status_text": None,
        "error": None,
        "result_id": 1,
        "overlay": {"has_result": True, "visible": False, "metric": "von_mises_mpa", "scale_mode": "auto", "load_factor": 1.0, "playing": False},
        "surface_mesh": build_surface_mesh_fixture(),
        "result": {
            "summary": {
                "max_von_mises_mpa": 3.12362,
                "max_displacement_mm": 18.8143,
                "min_displacement_z_mm": -18.8134,
                "min_safety_factor": 11.205,
                "safety_factor_limit_mpa": 35.0,
                "status_aman": "AMAN",
                "recommended_deformation_scale": 2.0,
            },
            "solver_info": {"element_type": "C3D10", "runtime_ms": 5900},
            "equilibrium_check": {"force_error_percent": 0.0001, "valid": True},
            "fracture": {"available": False, "label_required": "Ilustrasi retak", "failure_zone_triangle_indices": []},
            "legend": {
                "metrics": {
                    "von_mises_mpa": {"title": "Tegangan Von Mises", "unit": "MPa", "min": 0.01, "max": 3.12},
                    "displacement_mm": {"title": "Lendutan Total", "unit": "mm", "min": 0.0, "max": 18.81},
                    "safety_factor": {"title": "Faktor Keamanan", "unit": "×", "min": 11.21, "max": 15.0},
                }
            },
        },
    }
    page.evaluate(f"window.StressTestPanel.render({json.dumps(payload)})")
    page.wait_for_timeout(150)

    # Verify simulation loading overlay appears during running analysis and clears on completion
    running_payload = json.loads(json.dumps(payload))
    running_payload["analysis"] = {
        "state": "running",
        "status_text": "Menghitung kekuatan struktur...",
        "error": None,
        "result_id": None,
        "result": None,
        "surface_mesh": None,
        "overlay": {"has_result": False, "visible": False, "metric": "von_mises_mpa", "scale_mode": "auto", "load_factor": 1.0, "playing": False},
    }
    page.evaluate(f"window.StressTestPanel.render({json.dumps(running_payload)})")
    expect(page.locator("#viewport-import-overlay")).to_be_visible()
    page.evaluate('window.StressTestPanel.onAnalysisProgress({ active: true, elapsed_sec: 2.0, phase: "Menghitung kekuatan struktur..." })')
    expect(page.locator("#import-progress-percent")).to_contain_text("2 dtk")
    page.evaluate(f"window.StressTestPanel.render({json.dumps(payload)})")
    page.wait_for_timeout(120)
    expect(page.locator("#viewport-import-overlay")).to_be_hidden()

    # Verify auto-switch to Tab 3 on fresh result
    expect(page.locator("#pane-step-3")).to_be_visible()

    # Verify INC-0001 fix: error banner sits at top of viewport (well above legend card) and can be dismissed
    expect(page.locator("#viewport-error-banner")).to_be_visible()
    expect(page.locator("#viewport-error-text")).to_contain_text("Pilih tepat satu")
    err_box = page.locator("#viewport-error-banner").bounding_box()
    leg_box = page.locator("#viewport-legend-card").bounding_box()
    assert err_box and leg_box, "Missing bounding box for error banner or legend card"
    assert err_box["y"] + err_box["height"] < leg_box["y"], (
        f"INC-0001 regression: error banner ({err_box}) overlaps or is not above legend card ({leg_box})"
    )
    page.locator("#btn-dismiss-error").click()
    expect(page.locator("#viewport-error-banner")).to_be_hidden()

    expect(page.locator("#solver-banner")).to_be_hidden()
    expect(page.locator("#analyze-notice")).to_be_hidden()
    expect(page.locator("#result-verdict-card")).to_contain_text("AMAN")
    expect(page.locator("#res-max-disp")).to_have_text("18.81")
    page.locator("#tech-details-drawer summary").click()
    expect(page.locator("#res-max-vm")).to_contain_text("3.12")
    expect(page.locator("#hud-status-pill")).to_contain_text("AMAN")
    expect(page.locator("#viz-card")).to_be_visible()
    expect(page.locator("#chk-overlay-visible")).not_to_be_checked()
    expect(page.locator("#sim-slider")).to_be_enabled()

    page.locator("#export-drawer summary").click()
    expect(page.locator("#btn-export-video")).to_be_enabled()

    non_blank = count_non_blank_canvas_pixels(page)
    assert non_blank > 50, f"Expected WebGL2 contour render pixels > 50, got {non_blank}"

    page.locator("#btn-metric-disp").click()
    page.locator("#btn-scale-true").click()
    page.locator("#btn-sim-play").click()
    expect(page.locator("#btn-sim-play")).to_have_class("sim-icon-btn is-playing")
    page.wait_for_timeout(120)
    page.locator("#btn-sim-play").click()

    # Export real video clip through MediaRecorder -> Base64 chunk callbacks
    export_res = page.evaluate("window.StressTestPanel.exportVideo({ durationSec: 1.0, res: '720p', format: 'mp4' })")
    assert export_res and not export_res.get("error"), f"Video export failed: {export_res}"
    assert export_res["blobBytes"] > 2048, f"Video blob unexpectedly small: {export_res}"

    # Switch to Report tab & verify PDF export captures JPEG snapshot cleanly
    page.locator("#tab-export-report").click()
    expect(page.locator("#pane-export-report")).to_be_visible()
    page.locator("#btn-export-report").click()
    page.wait_for_timeout(80)
    expect(page.locator("#video-notice")).to_contain_text("Laporan PDF")

    calls = page.evaluate("window.stressCalls")
    call_names = [c[0] for c in calls]
    for expected in ("dismiss_studio_error", "set_overlay_metric", "set_overlay_scale_mode", "video_export_start", "video_export_chunk", "video_export_finish", "export_report"):
        assert expected in call_names, f"Missing callback {expected} in {call_names}"
    rep_call = [c for c in calls if c[0] == "export_report"][0]
    assert rep_call[1] == "pdf" and rep_call[2] > 500, f"Expected valid JPEG snapshot for PDF report: {rep_call}"

    assert_no_horizontal_overflow(page, "720x540 dark result")
    ARTIFACTS.mkdir(parents=True, exist_ok=True)
    page.screenshot(path=str(ARTIFACTS / "studio-v060-720-compact.png"))
    page.screenshot(path=str(ARTIFACTS / "studio-dark-720p-contour.png"))
    assert not errors, f"Console/page errors in Studio result/video flow: {errors}"
    ctx.close()


def run_assembly_overload_fracture_and_timeline_flow(browser) -> None:
    ctx = browser.new_context(viewport={"width": 1220, "height": 780}, color_scheme="light")
    page = ctx.new_page()
    errors: list[str] = []
    page.on("pageerror", lambda err: errors.append(str(err)))
    page.on("console", lambda msg: errors.append(msg.text) if msg.type == "error" else None)
    page.add_init_script(HOST_SCRIPT)
    page.goto(PANEL.as_uri())

    assembly_mesh = build_assembly_mesh_fixture()
    payload = json.loads(json.dumps(BASE_PAYLOAD))
    payload["studio"] = {
        "has_model": True,
        "is_assembly": True,
        "source": "sketchup",
        "model_version": 10,
        "part_name": "Meja Kerja",
        "target_pid": 900,
        "panjang_mm": 1340.0,
        "lebar_mm": 500.0,
        "tebal_mm": 720.0,
        "joint_tolerance_mm": 1.5,
        "parts": assembly_mesh["parts"],
        "joints": [
            {
                "joint_id": "j_auto_1",
                "part_a_id": "part_kaki",
                "part_b_id": "part_daun",
                "part_a_name": "Kaki Kiri",
                "part_b_name": "Daun Meja",
                "gap_mm": 0.0,
                "mode": "knockdown",
                "is_manual": False,
                "contact_points_mm": [[420.0, 120.0, 700.0], [420.0, 380.0, 700.0]],
                "contact_segments_mm": [[[420.0, 0.0, 700.0], [420.0, 500.0, 700.0]]],
            },
            {
                "joint_id": "j_man_1",
                "part_a_id": "part_daun",
                "part_b_id": "part_rak",
                "part_a_name": "Daun Meja",
                "part_b_name": "Hiasan Samping",
                "gap_mm": 2.0,
                "mode": "bracket",
                "is_manual": True,
                "contact_points_mm": [[1210.0, 250.0, 620.0]],
            },
        ],
        "connectivity": {
            "connected": False,
            "disconnected_part_ids": ["part_rak"],
            "disconnected_part_names": ["Hiasan Samping"],
        },
        "mesh": assembly_mesh,
    }
    payload["solver"] = {"available": True, "gmsh_version": "4.15.2", "ccx_version": "2.24", "installing": False}
    payload["setup"]["support_picks"] = [
        {"id": "sp_1", "entity_type": "Face", "entity_pid": "501", "part_name": "Kaki Kiri", "label": "Alas Kaki Kiri", "polygon_mm": assembly_mesh["pickable_faces"][0]["polygon_mm"], "plane_normal": [0, 0, -1]},
        {"id": "sp_2", "entity_type": "Face", "entity_pid": "502", "part_name": "Daun Meja", "label": "Tumpuan Bantu", "polygon_mm": assembly_mesh["pickable_faces"][1]["polygon_mm"], "plane_normal": [0, 0, 1]},
    ]
    payload["setup"]["load_picks"] = [
        {"id": "lp_1", "entity_type": "Edge", "entity_pid": "601", "part_name": "Daun Meja", "label": "Tepi Ujung Daun Meja", "segment_mm": assembly_mesh["pickable_edges"][0]["segment_mm"], "load_direction": "-Z"},
        {"id": "lp_2", "entity_type": "Edge", "entity_pid": "602", "part_name": "Kaki Kiri", "label": "Tepi Samping Kaki", "segment_mm": assembly_mesh["pickable_edges"][1]["segment_mm"] if len(assembly_mesh["pickable_edges"]) > 1 else assembly_mesh["pickable_edges"][0]["segment_mm"], "load_direction": "+X"},
    ]
    payload["analysis"] = {
        "state": "idle",
        "status_text": None,
        "error": None,
        "result_id": None,
        "result": None,
        "surface_mesh": None,
        "overlay": {"has_result": False, "visible": False, "metric": "von_mises_mpa", "scale_mode": "auto", "load_factor": 1.0, "playing": False},
    }
    page.evaluate(f"window.StressTestPanel.render({json.dumps(payload)})")
    page.wait_for_timeout(150)

    # Verify simulation loading overlay appears during running analysis and clears on completion
    running_payload = json.loads(json.dumps(payload))
    running_payload["analysis"] = {
        "state": "running",
        "status_text": "Menghitung kekuatan struktur...",
        "error": None,
        "result_id": None,
        "result": None,
        "surface_mesh": None,
        "overlay": {"has_result": False, "visible": False, "metric": "von_mises_mpa", "scale_mode": "auto", "load_factor": 1.0, "playing": False},
    }
    page.evaluate(f"window.StressTestPanel.render({json.dumps(running_payload)})")
    expect(page.locator("#viewport-import-overlay")).to_be_visible()
    page.evaluate('window.StressTestPanel.onAnalysisProgress({ active: true, elapsed_sec: 2.0, phase: "Menghitung kekuatan struktur..." })')
    expect(page.locator("#import-progress-percent")).to_contain_text("2 dtk")
    page.evaluate(f"window.StressTestPanel.render({json.dumps(payload)})")
    page.wait_for_timeout(120)
    expect(page.locator("#viewport-import-overlay")).to_be_hidden()

    # Verify Assembly UI on Tab 1
    expect(page.locator("#assembly-parts-card")).to_be_visible()
    expect(page.locator("#assembly-parts-card")).to_contain_text("Bahan Tiap Bagian")
    expect(page.locator("#joints-drawer")).to_be_visible()
    expect(page.locator("#joints-drawer")).to_contain_text("Sambungan Perakitan")
    expect(page.locator("#connectivity-warning")).to_be_visible()
    expect(page.locator("#connectivity-pill")).to_contain_text("Ada Bagian Melayang")

    non_blank_asm = count_non_blank_canvas_pixels(page)
    assert non_blank_asm > 50, f"Expected WebGL2 assembly canvas pixels > 50, got {non_blank_asm}"

    # Interact with Tab 1 assembly controls, bulk apply buttons & 2-click manual joint
    page.locator("#sel-all-part-materials").select_option("kayu_mahoni")
    page.locator("#btn-apply-all-materials").click()
    expect(page.locator("#viewport-busy-pill")).to_be_visible()
    page.locator("#sel-all-joint-modes").select_option("knockdown")
    page.locator("#btn-apply-all-joints").click()
    expect(page.locator("#viewport-busy-pill")).to_be_visible()
    page.evaluate(f"window.StressTestPanel.render({json.dumps(payload)})")
    expect(page.locator("#viewport-busy-pill")).to_be_hidden()
    bulk_calls = [c[0] for c in page.evaluate("window.stressCalls")]
    assert "set_all_parts_material" in bulk_calls, f"Expected set_all_parts_material call, got {bulk_calls}"
    assert "set_all_joints_mode" in bulk_calls, f"Expected set_all_joints_mode call, got {bulk_calls}"
    page.screenshot(path=str(ARTIFACTS / "studio-v060-1220-bulk-apply.png"))

    page.locator("#assembly-parts-list .assembly-part-select").first.select_option("mdf_18")
    page.locator("#assembly-parts-list .assembly-part-ignore input").nth(2).click()
    page.locator("#inp-joint-tolerance").fill("2.4")
    page.locator("#inp-joint-tolerance").dispatch_event("change")
    page.locator("#joints-list .joint-mode-select").first.select_option("bonded")
    page.locator("#joints-list .joint-del-btn").first.click()

    # Check Tab 2 multi-picks & friendly independent per-pick direction labels
    page.locator("#tab-step-2").click()
    expect(page.locator("#sel-load-direction")).to_contain_text("Dorong ke Kanan")
    expect(page.locator("#support-picks-list .pick-chip")).to_have_count(2)
    expect(page.locator("#load-picks-list .pick-chip")).to_have_count(2)
    dir_selects = page.locator("#load-picks-list .pick-chip-dir")
    expect(dir_selects).to_have_count(2)
    expect(dir_selects.nth(0)).to_have_value("-Z")
    expect(dir_selects.nth(1)).to_have_value("+X")
    # Changing #sel-load-direction must NOT overwrite already placed load picks
    page.locator("#sel-load-direction").select_option("+Z")
    expect(dir_selects.nth(0)).to_have_value("-Z")
    expect(dir_selects.nth(1)).to_have_value("+X")
    # Changing per-chip direction on pick 1 sends set_load_pick_direction without altering pick 2
    dir_selects.nth(0).select_option("+Y")
    expect(dir_selects.nth(0)).to_have_value("+Y")
    expect(dir_selects.nth(1)).to_have_value("+X")
    # Per-pick load forces: distinct values (100 kg and 30 kg) + live total + Samakan semua
    force_inputs = page.locator("#load-picks-list .pick-chip-force")
    expect(force_inputs).to_have_count(2)
    force_inputs.nth(0).fill("100")
    force_inputs.nth(0).dispatch_event("input")
    force_inputs.nth(1).fill("30")
    force_inputs.nth(1).dispatch_event("input")
    expect(page.locator("#load-total-bar")).to_be_visible()
    expect(page.locator("#load-total-text")).to_contain_text("130 kg")
    page.locator("#btn-apply-all-load-force").click()
    expect(page.locator("#viewport-busy-pill")).to_be_visible()
    page.evaluate(f"window.StressTestPanel.render({json.dumps(payload)})")
    expect(page.locator("#viewport-busy-pill")).to_be_hidden()
    per_pick_calls = [c for c in page.evaluate("window.stressCalls") if c[0] == "set_load_pick_direction"]
    per_force_calls = [c for c in page.evaluate("window.stressCalls") if c[0] == "set_load_pick_force"]
    equalize_calls = [c for c in page.evaluate("window.stressCalls") if c[0] == "apply_force_to_all_load_picks"]
    assert per_pick_calls, "Expected set_load_pick_direction call when changing per-chip direction"
    assert len(per_force_calls) >= 2, f"Expected per-pick force calls, got {per_force_calls}"
    assert equalize_calls, "Expected apply_force_to_all_load_picks call"
    page.screenshot(path=str(ARTIFACTS / "studio-v060-1220-per-pick-dir.png"))

    # Regression: with 1 load_pick (250 kg) and stale force_display_text="40",
    # chip force must remain "250" and typing/preset changes on #inp-force must not overwrite it.
    isolation_payload = json.loads(json.dumps(payload))
    isolation_payload["setup"]["force_unit"] = "kg"
    isolation_payload["setup"]["force_display_text"] = "40"
    isolation_payload["setup"]["force_n"] = 40.0 * 9.80665
    isolation_payload["setup"]["force_kg"] = 40.0
    isolation_payload["setup"]["load_picks"] = [
        dict(payload["setup"]["load_picks"][0], force_n=250.0 * 9.80665)
    ]
    page.evaluate(f"window.StressTestPanel.render({json.dumps(isolation_payload)})")
    expect(page.locator("#lbl-force-label")).to_have_text("Berat Beban Baru")
    expect(page.locator("#load-new-force-hint")).to_be_visible()
    assert "is-hidden" not in (page.locator("#load-new-force-hint").get_attribute("class") or "")
    expect(page.locator("#load-picks-list .pick-chip")).to_have_count(1)
    expect(page.locator("#load-picks-list .pick-chip-force")).to_have_value("250")
    page.locator("#inp-force").fill("30")
    page.locator("#inp-force").dispatch_event("input")
    page.locator('.preset-chip-btn[data-force-kg="60"]').click()
    expect(page.locator("#load-picks-list .pick-chip-force")).to_have_value("250")

    page.locator("#support-picks-list .pick-chip-remove").nth(1).click()
    page.locator("#load-picks-list .pick-chip-remove").first.click()
    page.locator("#tab-step-1").click()

    # 2-click manual joint workflow on 3D canvas
    page.locator("#btn-manual-joint").click()
    expect(page.locator("#viewport-pick-banner")).to_be_visible()
    clicked_pts = page.evaluate(
        """() => {
          const el = document.getElementById('studio-canvas');
          const r = el.getBoundingClientRect();
          const seen = new Map();
          for (let fx = 0.15; fx <= 0.85; fx += 0.05) {
            for (let fy = 0.15; fy <= 0.85; fy += 0.05) {
              const cx = r.left + r.width * fx;
              const cy = r.top + r.height * fy;
              const evt = new PointerEvent('pointermove', { clientX: cx, clientY: cy, bubbles: true });
              el.dispatchEvent(evt);
              const txt = document.getElementById('viewport-pick-text').textContent || '';
              if (txt.includes('Kaki Kiri') && !seen.has('part_kaki')) seen.set('part_kaki', [cx, cy]);
              if (txt.includes('Daun Meja') && !seen.has('part_daun')) seen.set('part_daun', [cx, cy]);
              if (seen.size >= 2) break;
            }
            if (seen.size >= 2) break;
          }
          return Array.from(seen.values());
        }"""
    )
    assert len(clicked_pts) == 2, f"Expected to locate 2 distinct parts in 3D viewport for 2-click joint, found {clicked_pts}"
    page.mouse.click(clicked_pts[0][0], clicked_pts[0][1])
    expect(page.locator("#viewport-pick-text")).to_contain_text("Bagian 1")
    page.mouse.click(clicked_pts[1][0], clicked_pts[1][1])

    page.screenshot(path=str(ARTIFACTS / "studio-light-assembly-joints.png"))
    assert_no_horizontal_overflow(page, "1220x780 assembly")

    # 3. Render EXTREME OVERLOAD fracture & anti-rubber cap at 1220x780
    surf_mesh = build_subdivided_plate_surface_mesh(max_disp_z=-6275.8, max_vm=1108.41, min_sf=0.032)
    payload_overload = json.loads(json.dumps(BASE_PAYLOAD))
    payload_overload["setup"]["force_kg"] = 5000.0
    payload_overload["setup"]["force_display_text"] = "5000"
    payload_overload["setup"]["force_n"] = 49033.25
    payload_overload["studio"] = {
        "has_model": True,
        "source": "sketchup",
        "model_version": 11,
        "part_name": "papan-test",
        "target_pid": 101,
        "panjang_mm": 1381.0,
        "lebar_mm": 994.0,
        "tebal_mm": 20.0,
        "mesh": build_box_mesh_fixture(),
    }
    payload_overload["solver"] = {"available": True, "gmsh_version": "4.15.2", "ccx_version": "2.24", "installing": False}
    payload_overload["analysis"] = {
        "state": "succeeded",
        "status_text": None,
        "error": None,
        "result_id": 2,
        "overlay": {"has_result": True, "visible": False, "metric": "von_mises_mpa", "scale_mode": "auto", "load_factor": 1.0, "playing": False},
        "surface_mesh": surf_mesh,
        "result": {
            "summary": {
                "max_von_mises_mpa": 1108.41,
                "max_displacement_mm": 6275.8,
                "min_displacement_z_mm": -6275.8,
                "min_safety_factor": 0.032,
                "safety_factor_limit_mpa": 35.0,
                "status_aman": "KRITIS",
                "recommended_deformation_scale": 0.03,
            },
            "parts_summary": [
                {"id": "part_daun", "name": "Daun Meja", "material_name": "Multipleks Meranti", "max_von_mises_mpa": 24.0, "max_displacement_mm": 4.2, "min_safety_factor": 1.45, "safety_factor_limit_mpa": 35.0, "status_aman": "AMAN"},
                {"id": "part_kaki", "name": "Kaki Kiri", "material_name": "MDF Standar", "max_von_mises_mpa": 1108.41, "max_displacement_mm": 6275.8, "min_safety_factor": 0.032, "safety_factor_limit_mpa": 35.0, "status_aman": "KRITIS"},
            ],
            "solver_info": {"element_type": "C3D10", "runtime_ms": 4800},
            "equilibrium_check": {"force_error_percent": 0.01, "valid": True},
            "fracture": {
                "available": True,
                "mode": "illustrative_crack",
                "is_illustrative": True,
                "label_required": "Ilustrasi retak",
                "critical_load_percent": 3.2,
                "critical_load_ratio": 0.032,
                "is_large_deflection_capped": True,
                "recommended_visual_cap_scale": 0.025,
                "crack_origin_mm": [20.0, 497.0, 10.0],
                "crack_plane_normal": [1.0, 0.0, 0.0],
                "hinge_axis": [0.0, 1.0, 0.0],
                "detached_side_displacement_dir": [0.0, 0.0, -1.0],
                "failure_zone_triangle_indices": [0, 1],
                "crack_segments_mm": [
                    {
                        "start_mm": [20.0, 150.0, 20.0],
                        "end_mm": [20.0, 500.0, 20.0],
                        "threshold_load_ratio": 0.032,
                    },
                    {
                        "start_mm": [20.0, 500.0, 20.0],
                        "end_mm": [32.0, 820.0, 20.0],
                        "threshold_load_ratio": 0.032,
                    },
                ],
            },
            "lifetime": {
                "label_required": "Estimasi umur pakai",
                "estimated_safe_years_min": 5,
                "estimated_safe_years_max": 8,
                "estimated_safe_cycles": 48000,
                "usage_mode": "cyclic",
                "cycles_per_day": 25,
                "environment": "dry_ac",
                "timeline_points": [
                    {"years": 0.0, "label": "Hari ke-1", "creep_multiplier": 1.0, "strength_factor": 1.0, "effective_safety_factor": 1.54, "damage_percent": 0, "crack_active": False, "estimated_disp_mm": 12.0},
                    {"years": 1.0, "label": "1 Tahun", "creep_multiplier": 1.15, "strength_factor": 0.90, "effective_safety_factor": 1.25, "damage_percent": 10, "crack_active": False, "estimated_disp_mm": 14.0},
                    {"years": 5.0, "label": "5 Tahun", "creep_multiplier": 1.30, "strength_factor": 0.80, "effective_safety_factor": 1.05, "damage_percent": 20, "crack_active": False, "estimated_disp_mm": 16.0},
                    {"years": 10.0, "label": "10 Tahun", "creep_multiplier": 1.50, "strength_factor": 0.68, "effective_safety_factor": 0.72, "damage_percent": 32, "crack_active": True, "estimated_disp_mm": 18.0},
                ],
            },
            "legend": {
                "metrics": {
                    "von_mises_mpa": {"title": "Tegangan Von Mises", "unit": "MPa", "min": 0.1, "max": 1108.41},
                    "displacement_mm": {"title": "Lendutan Total", "unit": "mm", "min": 0.0, "max": 6275.8},
                    "safety_factor": {"title": "Faktor Keamanan", "unit": "×", "min": 0.032, "max": 15.0},
                }
            },
        },
    }
    page.evaluate(f"window.StressTestPanel.render({json.dumps(payload_overload)})")
    page.wait_for_timeout(150)

    expect(page.locator("#pane-step-3")).to_be_visible()
    expect(page.locator("#result-verdict-card")).to_contain_text("TIDAK KUAT")
    expect(page.locator("#res-critical-banner")).to_contain_text("3.2%")
    expect(page.locator("#parts-result-card")).to_be_visible()
    expect(page.locator("#parts-result-list .part-res-row").first).to_contain_text("Kaki Kiri")

    # Scrub slider to 0% -> safe cool HUD & split off; then to 100% -> split active & jagged fracture HUD
    page.locator("#sim-slider").fill("0")
    page.locator("#sim-slider").dispatch_event("input")
    expect(page.locator("#hud-status-pill")).to_contain_text("✓ AMAN")
    assert page.evaluate("window.StressTestPanel.getViewportMetrics().fractureSplitActive") is False

    page.locator("#sim-slider").fill("100")
    page.locator("#sim-slider").dispatch_event("input")
    page.wait_for_timeout(80)
    expect(page.locator("#hud-crack-pill")).to_be_hidden()
    assert page.evaluate("window.StressTestPanel.getViewportMetrics().fractureSplitActive") is True
    assert page.evaluate("window.StressTestPanel.getViewportMetrics().fractureStyle") == "cantilever_snap"
    expect(page.locator("#result-metrics-grid")).to_contain_text("Perpindahan maksimum")
    page.screenshot(path=str(ARTIFACTS / "studio-v060-1220-overload-fracture.png"))

    # Toggle Ghost + switch to 720x540 dark mode for Timeline + instant lifetime recompute check
    page.locator("#btn-toggle-ghost").click()
    expect(page.locator("#btn-toggle-ghost")).to_have_attribute("aria-pressed", "true")

    page.set_viewport_size({"width": 720, "height": 540})
    page.locator("#theme-toggle").click()
    page.locator("#btn-mode-timeline").click()
    expect(page.locator("#lifetime-controls")).to_be_visible()
    expect(page.locator("#lifetime-summary-card")).to_be_visible()
    expect(page.locator("#lifetime-summary-card")).to_contain_text("Estimasi umur pakai")
    expect(page.locator("#lifetime-years")).to_have_text("5–8 tahun")
    expect(page.locator("#lifetime-cycles")).to_have_text("~48.000×")
    expect(page.locator("#sim-percent")).to_have_text("Hari ke-1")
    expect(page.locator("#hud-crack-pill")).to_be_hidden()

    # Change lifetime env & verify instant onLifetimeUpdated updates UI without FEA re-run
    page.locator("#sel-lifetime-env").select_option("humid_normal")
    updated_lt = {
        "label_required": "Estimasi umur pakai",
        "estimated_safe_years_min": 2,
        "estimated_safe_years_max": 4,
        "estimated_safe_cycles": 18000,
        "usage_mode": "cyclic",
        "cycles_per_day": 25,
        "environment": "humid_normal",
        "timeline_points": [
            {"years": 0.0, "label": "Hari ke-1", "creep_multiplier": 1.0, "strength_factor": 1.0, "effective_safety_factor": 1.40, "damage_percent": 0, "crack_active": False, "estimated_disp_mm": 12.0},
            {"years": 10.0, "label": "10 Tahun", "creep_multiplier": 1.85, "strength_factor": 0.55, "effective_safety_factor": 0.52, "damage_percent": 45, "crack_active": True, "estimated_disp_mm": 22.0},
        ],
    }
    page.evaluate(f"window.StressTestPanel.onLifetimeUpdated({json.dumps(updated_lt)})")
    expect(page.locator("#lifetime-years")).to_have_text("2–4 tahun")
    expect(page.locator("#lifetime-cycles")).to_have_text("~18.000×")

    # Scrub timeline to final point where crack_active === true
    page.locator("#sim-slider").fill("1")
    page.locator("#sim-slider").dispatch_event("input")
    expect(page.locator("#sim-percent")).to_have_text("10 Tahun")
    expect(page.locator("#lifetime-wear")).to_have_text("45%")
    expect(page.locator("#hud-crack-pill")).to_be_hidden()
    assert page.evaluate("window.StressTestPanel.getViewportMetrics().fractureSplitActive") is True

    # Open export drawer & test native 1080p FFmpeg frame-sequence export + report in timeline mode
    page.locator("#export-drawer summary").click()
    expect(page.locator("#sel-video-res")).to_have_value("1080p")
    page.evaluate("window.mockFfmpegFrames = true; window.videoFramesReceived = 0;")
    vid_tl = page.evaluate("window.StressTestPanel.exportVideo({ durationSec: 0.5, res: '1080p', format: 'mp4' })")
    assert vid_tl and not vid_tl.get("error"), f"1080p frames video export failed: {vid_tl}"
    assert vid_tl.get("mode") == "frames" and vid_tl.get("width") == 1920 and vid_tl.get("height") == 1080, f"Unexpected frames export payload: {vid_tl}"
    assert vid_tl.get("frameCount", 0) >= 15, f"Expected >= 15 frames in 1080p sequence export: {vid_tl}"
    assert page.evaluate("window.videoFramesReceived") == vid_tl["frameCount"]
    canvas_w_after = page.evaluate("document.getElementById('studio-canvas').width")
    assert canvas_w_after < 1200, f"Expected studio canvas size restored after 1080p export, got width={canvas_w_after}"
    page.locator("#tab-export-report").click()
    page.locator("#btn-export-report").click()
    page.wait_for_timeout(80)

    calls = page.evaluate("window.stressCalls")
    call_names = [c[0] for c in calls]
    for expected in (
        "set_part_material",
        "set_part_ignored",
        "set_joint_tolerance",
        "set_joint_mode",
        "remove_joint",
        "remove_support_pick",
        "remove_load_pick",
        "add_manual_joint",
        "set_lifetime_options",
        "video_export_frame",
    ):
        assert expected in call_names, f"Missing assembly/phase5 callback {expected}: {call_names}"

    assert_no_horizontal_overflow(page, "720x540 dark phase5 timeline")
    page.screenshot(path=str(ARTIFACTS / "studio-dark-phase5-timeline.png"))
    assert not errors, f"Console/page errors in assembly/overload flow: {errors}"
    ctx.close()


def run_center_vfold_plate_flow(browser) -> None:
    ctx = browser.new_context(viewport={"width": 1220, "height": 780}, color_scheme="dark")
    page = ctx.new_page()
    errors: list[str] = []
    page.on("pageerror", lambda err: errors.append(str(err)))
    page.on("console", lambda msg: errors.append(msg.text) if msg.type == "error" else None)
    page.add_init_script(HOST_SCRIPT)
    page.goto(PANEL.as_uri())

    surf_mesh = build_three_sided_plate_surface_mesh()
    payload = json.loads(json.dumps(BASE_PAYLOAD))
    payload["setup"]["force_kg"] = 50000.0
    payload["setup"]["force_display_text"] = "50000"
    payload["setup"]["force_n"] = 490332.5
    payload["studio"] = {
        "has_model": True,
        "source": "sketchup",
        "model_version": 20,
        "part_name": "papan-3-tumpuan",
        "target_pid": 101,
        "panjang_mm": 1381.0,
        "lebar_mm": 994.0,
        "tebal_mm": 20.0,
        "mesh": build_box_mesh_fixture(),
    }
    payload["solver"] = {"available": True, "gmsh_version": "4.15.2", "ccx_version": "2.24", "installing": False}
    payload["analysis"] = {
        "state": "succeeded",
        "status_text": None,
        "error": None,
        "result_id": 20,
        "overlay": {"has_result": True, "visible": False, "metric": "von_mises_mpa", "scale_mode": "auto", "load_factor": 1.0, "playing": False},
        "surface_mesh": surf_mesh,
        "result": {
            "summary": {
                "max_von_mises_mpa": 432.01,
                "nominal_p98_von_mises_mpa": 185.0,
                "nominal_safety_factor": 0.19,
                "sharp_corner_concentration": True,
                "max_displacement_mm": 1742.0,
                "min_displacement_z_mm": -1742.0,
                "min_safety_factor": 0.081,
                "safety_factor_limit_mpa": 35.0,
                "status_aman": "KRITIS",
                "recommended_deformation_scale": 0.09,
            },
            "solver_info": {"element_type": "C3D10", "runtime_ms": 4200},
            "equilibrium_check": {"force_error_percent": 0.0001, "valid": True},
            "fracture": {
                "available": True,
                "mode": "illustrative_principal_stress",
                "is_illustrative": True,
                "label_required": "Ilustrasi retak",
                "critical_load_percent": 8.1,
                "critical_load_ratio": 0.081,
                "is_large_deflection_capped": True,
                "recommended_visual_cap_scale": 0.09,
                "fracture_style": "center_vfold",
                "crack_origin_mm": [1381.0, 497.0, 10.0],
                "crack_plane_normal": [0.0, 1.0, 0.0],
                "hinge_axis": [-1.0, 0.0, 0.0],
                "detached_side_displacement_dir": [0.0, 0.0, -1.0],
                "pivot_neg_mm": [1381.0, 0.0, 10.0],
                "pivot_pos_mm": [1381.0, 994.0, 10.0],
                "critical_part_index": 0,
                "failure_zone_triangle_indices": [10, 11],
                "crack_segments_mm": [
                    {"start_mm": [320.0, 492.0, 20.0], "end_mm": [540.0, 502.0, 20.0], "threshold_load_ratio": 0.081, "part_index": 0},
                    {"start_mm": [540.0, 502.0, 20.0], "end_mm": [820.0, 488.0, 20.0], "threshold_load_ratio": 0.081, "part_index": 0},
                    {"start_mm": [820.0, 488.0, 20.0], "end_mm": [1120.0, 506.0, 20.0], "threshold_load_ratio": 0.081, "part_index": 0},
                    {"start_mm": [1120.0, 506.0, 20.0], "end_mm": [1370.0, 497.0, 20.0], "threshold_load_ratio": 0.081, "part_index": 0},
                ],
            },
            "legend": {
                "metrics": {
                    "von_mises_mpa": {"title": "Tegangan Von Mises", "unit": "MPa", "min": 1.0, "max": 432.01},
                    "displacement_mm": {"title": "Lendutan Total", "unit": "mm", "min": 0.0, "max": 1742.0},
                    "safety_factor": {"title": "Faktor Keamanan", "unit": "×", "min": 0.08, "max": 15.0},
                }
            },
        },
    }
    page.evaluate(f"window.StressTestPanel.render({json.dumps(payload)})")
    page.wait_for_timeout(150)

    # Verify simulation loading overlay appears during running analysis and clears on completion
    running_payload = json.loads(json.dumps(payload))
    running_payload["analysis"] = {
        "state": "running",
        "status_text": "Menghitung kekuatan struktur...",
        "error": None,
        "result_id": None,
        "result": None,
        "surface_mesh": None,
        "overlay": {"has_result": False, "visible": False, "metric": "von_mises_mpa", "scale_mode": "auto", "load_factor": 1.0, "playing": False},
    }
    page.evaluate(f"window.StressTestPanel.render({json.dumps(running_payload)})")
    expect(page.locator("#viewport-import-overlay")).to_be_visible()
    page.evaluate('window.StressTestPanel.onAnalysisProgress({ active: true, elapsed_sec: 2.0, phase: "Menghitung kekuatan struktur..." })')
    expect(page.locator("#import-progress-percent")).to_contain_text("2 dtk")
    page.evaluate(f"window.StressTestPanel.render({json.dumps(payload)})")
    page.wait_for_timeout(120)
    expect(page.locator("#viewport-import-overlay")).to_be_hidden()

    expect(page.locator("#result-metrics-grid")).to_contain_text("Perpindahan maksimum")
    expect(page.locator("#res-sharp-corner-note")).to_be_visible()
    page.locator("#tech-details-drawer summary").click()
    expect(page.locator("#row-p98-vm")).to_be_visible()
    expect(page.locator("#res-p98-vm")).to_contain_text("185.00 MPa")
    page.locator("#sim-slider").fill("100")
    page.locator("#sim-slider").dispatch_event("input")
    page.wait_for_timeout(100)
    expect(page.locator("#hud-crack-pill")).to_be_hidden()
    assert page.evaluate("window.StressTestPanel.getViewportMetrics().fractureSplitActive") is True
    assert page.evaluate("window.StressTestPanel.getViewportMetrics().fractureStyle") == "center_vfold"
    page.screenshot(path=str(ARTIFACTS / "studio-v060-1220-center-vfold.png"))
    assert not errors, f"Console/page errors in center-vfold flow: {errors}"
    ctx.close()


def run_stale_invalidation_unit_hint_and_exports_flow(browser) -> None:
    """Verify P0-P3 UI guards: stale banner & export lock, HUD snapshot freeze, matlib badge, STL unit warning, video total force, and PDF 1.0 load factor."""
    ctx = browser.new_context(viewport={"width": 1220, "height": 780})
    page = ctx.new_page()
    errors: list[str] = []
    page.on("pageerror", lambda err: errors.append(str(err)))
    page.on("console", lambda msg: errors.append(msg.text) if msg.type == "error" else None)

    page.add_init_script(HOST_SCRIPT)
    page.goto(PANEL.as_uri())
    page.wait_for_function("() => Boolean(window.StressTestPanel && window.StressTestPanel.render)")

    payload = json.loads(json.dumps(BASE_PAYLOAD))
    payload["solver"] = {"available": True, "gmsh_version": "4.15.2", "ccx_version": "2.24", "installing": False}
    payload["studio"] = {
        "has_model": True,
        "source": "stl",
        "model_version": 21,
        "part_name": "meja-uji",
        "target_pid": "stl:meja",
        "panjang_mm": 1200.0,
        "lebar_mm": 600.0,
        "tebal_mm": 20.0,
        "unit_hint": "Ukuran model STL sangat kecil (bentang maks 2.0 mm).",
        "mesh": build_box_mesh_fixture(),
    }
    payload["setup"]["total_force_n"] = 2941.995
    payload["setup"]["total_force_kg"] = 300.0
    payload["setup"]["load_picks"] = [
        {"id": "ld-a", "entity_type": "Face", "label": "Sisi A", "force_n": 1961.33, "load_direction": "-Z"},
        {"id": "ld-b", "entity_type": "Face", "label": "Sisi B", "force_n": 980.665, "load_direction": "-Z"},
    ]
    payload["analysis"] = {
        "state": "succeeded",
        "status_text": None,
        "error": None,
        "stale": False,
        "stale_reason": None,
        "setup_snapshot": {"total_force_n": 2941.995, "total_force_kg": 300.0, "load_direction": "-Z", "material_name": "Kayu Jati"},
        "result_id": 10,
        "overlay": {"has_result": True, "visible": False, "metric": "von_mises_mpa", "scale_mode": "auto", "load_factor": 1.0, "playing": False},
        "surface_mesh": build_subdivided_plate_surface_mesh(max_disp_z=-6.5, max_vm=24.0, min_sf=1.22),
        "result": {
            "summary": {
                "max_von_mises_mpa": 24.0,
                "max_displacement_mm": 6.5,
                "min_displacement_z_mm": -6.5,
                "min_safety_factor": 1.22,
                "safety_factor_limit_mpa": 90.0,
                "status_aman": "AMAN",
                "buckling_factor": 3.15,
                "min_joint_safety_factor": 1.48,
            },
            "parts_summary": [
                {"id": "part-1", "name": "Daun", "material_name": "Kayu Jati", "max_von_mises_mpa": 24.0, "max_displacement_mm": 6.5, "min_safety_factor": 1.22, "status_aman": "AMAN"},
                {"id": "part-2", "name": "Kaki", "material_name": "Besi Hollow", "max_von_mises_mpa": 12.0, "max_displacement_mm": 0.5, "min_safety_factor": 15.0, "status_aman": "AMAN"},
            ],
            "solver_info": {"element_type": "C3D10", "runtime_ms": 1200},
            "equilibrium_check": {"force_error_percent": 0.01, "valid": True},
            "legend": {"metrics": {"von_mises_mpa": {"title": "Tegangan", "unit": "MPa", "min": 0.5, "max": 24.0}}},
        },
    }
    page.evaluate(f"window.StressTestPanel.render({json.dumps(payload)})")
    page.wait_for_timeout(120)

    # 1. Dynamic #matlib-model-badge updates with category
    page.locator("#tab-step-1").click()
    expect(page.locator("#studio-unit-banner")).to_be_visible()
    expect(page.locator("#studio-unit-banner")).to_contain_text("2.0 mm")
    page.locator("#btn-open-material-lib").click()
    page.locator("#matlib-btn-new").click()
    expect(page.locator("#matlib-model-badge")).to_contain_text("Ortotropik Serat Kayu")
    page.locator("#mat-f-category").select_option("brittle_glass_stone")
    expect(page.locator("#matlib-model-badge")).to_contain_text("Rankine")
    page.locator("#matlib-close").click()

    # 2. Tech details rows & HUD snapshot freeze at 300 kg + slider lowered then exportReport restores 1.0 capture
    page.locator("#tab-step-3").click()
    expect(page.locator("#result-stale-banner")).to_be_hidden()
    expect(page.locator("#btn-export-video")).to_be_enabled()
    expect(page.locator("#btn-export-report")).to_be_enabled()
    expect(page.locator("#hud-metrics-pill")).to_contain_text("300 kg")
    page.locator("#tech-details-drawer summary").click()
    expect(page.locator("#row-buckling-sf")).to_be_visible()
    expect(page.locator("#row-joint-sf")).to_be_visible()

    # Check startReportExport captures at 1.0 factor even if slider was moved to 20%
    page.locator("#sim-slider").fill("20")
    page.locator("#sim-slider").dispatch_event("input")
    captured_factor = page.evaluate("""() => {
        let seenFactor = null;
        const origCap = window.StressTestReportExporter.captureJpegSnapshot;
        window.StressTestReportExporter.captureJpegSnapshot = function (opts) {
            if (opts && opts.syncViewport) opts.syncViewport();
            seenFactor = window.StressTestPanel.getViewportMetrics().loadFactor;
            return "";
        };
        window.StressTestPanel.exportReport('pdf');
        window.StressTestReportExporter.captureJpegSnapshot = origCap;
        return seenFactor;
    }""")
    assert captured_factor == 1.0, f"Expected report capture at 1.0 loadFactor, got {captured_factor}"

    # 3. Stale invalidation disables export + lifetime controls and displays banner
    stale_payload = json.loads(json.dumps(payload))
    stale_payload["analysis"]["stale"] = True
    stale_payload["analysis"]["stale_reason"] = "Beban diubah setelah simulasi. Hitung ulang."
    page.evaluate(f"window.StressTestPanel.render({json.dumps(stale_payload)})")
    expect(page.locator("#result-stale-banner")).to_be_visible()
    expect(page.locator("#result-stale-banner")).to_contain_text("Hitung ulang")
    expect(page.locator("#btn-export-video")).to_be_disabled()
    expect(page.locator("#btn-export-report")).to_be_disabled()
    expect(page.locator("#sel-lifetime-usage")).to_be_disabled()

    assert not errors, f"Console/page errors in stale/export flow: {errors}"
    ctx.close()


def run_joint_failure_separation_flow(browser) -> None:
    """Verify joint_failure (safe boards + failed joint) renders joint separation HUD, metrics, and fresh HUD pill reset."""
    ctx = browser.new_context(viewport={"width": 1220, "height": 780}, color_scheme="light")
    page = ctx.new_page()
    errors: list[str] = []
    page.on("pageerror", lambda err: errors.append(str(err)))
    page.on("console", lambda msg: errors.append(msg.text) if msg.type == "error" else None)

    page.add_init_script(HOST_SCRIPT)
    page.goto(PANEL.as_uri())
    page.wait_for_function("() => Boolean(window.StressTestPanel && window.StressTestPanel.render)")

    surf_mesh = build_two_part_joint_failure_surface_mesh()
    v0, t0 = _make_box(0.0, 0.0, 0.0, 60.0, 200.0, 200.0, 0)
    v1, t1 = _make_box(60.0, 0.0, 60.0, 180.0, 200.0, 140.0, len(v0))
    cad_mesh = {
        "source": "sketchup",
        "part_name": "Rak Dinding",
        "target_pid": 950,
        "dimensions_mm": {"panjang": 180.0, "lebar": 200.0, "tebal": 200.0},
        "vertices_mm": v0 + v1,
        "triangles": t0 + t1,
        "pickable_faces": [],
        "pickable_edges": [],
        "parts": [
            {"part_id": "wall_board", "name": "Papan Samping", "material_id": "kayu_jati", "ignored": False, "color": "#4f8df5", "tri_start": 0, "tri_count": len(t0)},
            {"part_id": "shelf_board", "name": "Papan Rak Tebal", "material_id": "kayu_jati", "ignored": False, "color": "#38bdf8", "tri_start": len(t0), "tri_count": len(t1)},
        ],
    }

    base = json.loads(json.dumps(BASE_PAYLOAD))
    base["solver"] = {"available": True, "gmsh_version": "4.15.2", "ccx_version": "2.24", "installing": False}
    base["studio"] = {
        "has_model": True,
        "is_assembly": True,
        "source": "sketchup",
        "model_version": 31,
        "part_name": "Rak Dinding",
        "target_pid": 950,
        "panjang_mm": 180.0,
        "lebar_mm": 200.0,
        "tebal_mm": 200.0,
        "parts": cad_mesh["parts"],
        "joints": [
            {
                "joint_id": "joint_kd_single",
                "part_a_id": "shelf_board",
                "part_b_id": "wall_board",
                "part_a_name": "Papan Rak Tebal",
                "part_b_name": "Papan Samping",
                "gap_mm": 0.0,
                "mode": "knockdown",
                "is_manual": False,
                "contact_points_mm": [[60.0, 100.0, 100.0]],
            }
        ],
        "mesh": cad_mesh,
    }
    base["setup"]["force_kg"] = 150.0
    base["setup"]["force_display_text"] = "150"
    base["setup"]["force_n"] = 1470.9975
    base["setup"]["total_force_kg"] = 150.0
    base["setup"]["total_force_n"] = 1470.9975

    # Seed previous safe result scrubbed to 0% so hudStatusPill shows AMAN / 0 kg before fresh run
    prev_safe = json.loads(json.dumps(base))
    prev_safe["analysis"] = {
        "state": "succeeded",
        "result_id": 30,
        "setup_snapshot": {"total_force_n": 98.0665, "total_force_kg": 10.0, "load_direction": "+X", "material_name": "Kayu Jati"},
        "overlay": {"has_result": True, "visible": False, "metric": "von_mises_mpa", "scale_mode": "auto", "load_factor": 1.0, "playing": False},
        "surface_mesh": surf_mesh,
        "result": {
            "summary": {
                "max_von_mises_mpa": 0.2,
                "max_displacement_mm": 0.05,
                "min_displacement_z_mm": -0.01,
                "min_safety_factor": 15.0,
                "safety_factor_limit_mpa": 90.0,
                "status_aman": "AMAN",
                "min_joint_safety_factor": 4.0,
            },
            "parts_summary": [
                {"id": "wall_board", "name": "Papan Samping", "material_name": "Kayu Jati", "max_von_mises_mpa": 0.15, "max_displacement_mm": 0.01, "min_safety_factor": 15.0, "status_aman": "AMAN"},
                {"id": "shelf_board", "name": "Papan Rak Tebal", "material_name": "Kayu Jati", "max_von_mises_mpa": 0.20, "max_displacement_mm": 0.05, "min_safety_factor": 15.0, "status_aman": "AMAN"},
            ],
            "solver_info": {"element_type": "C3D10", "runtime_ms": 500},
            "equilibrium_check": {"force_error_percent": 0.001, "valid": True},
            "fracture": {"available": False, "mode": "none", "failure_cause": "none", "label_required": "Ilustrasi retak", "failure_zone_triangle_indices": []},
            "legend": {"metrics": {"von_mises_mpa": {"title": "Tegangan Von Mises", "unit": "MPa", "min": 0.0, "max": 0.2}}},
        },
    }
    page.evaluate(f"window.StressTestPanel.render({json.dumps(prev_safe)})")
    page.wait_for_timeout(120)
    page.locator("#sim-slider").fill("0")
    page.locator("#sim-slider").dispatch_event("input")
    expect(page.locator("#hud-status-pill")).to_contain_text("AMAN")
    expect(page.locator("#hud-metrics-pill")).to_contain_text("0 kg")

    # Simulate analysis running -> fresh joint_failure result arriving
    running_payload = json.loads(json.dumps(base))
    running_payload["analysis"] = {
        "state": "running",
        "status_text": "Menghitung kekuatan struktur...",
        "error": None,
        "result_id": None,
        "result": None,
        "surface_mesh": None,
        "overlay": {"has_result": False, "visible": False, "metric": "von_mises_mpa", "scale_mode": "auto", "load_factor": 1.0, "playing": False},
    }
    page.evaluate(f"window.StressTestPanel.render({json.dumps(running_payload)})")
    expect(page.locator("#viewport-import-overlay")).to_be_visible()

    jf_payload = json.loads(json.dumps(base))
    jf_payload["analysis"] = {
        "state": "succeeded",
        "status_text": None,
        "error": None,
        "stale": False,
        "setup_snapshot": {"total_force_n": 1470.9975, "total_force_kg": 150.0, "load_direction": "+X", "material_name": "Kayu Jati"},
        "result_id": 31,
        "overlay": {"has_result": True, "visible": False, "metric": "von_mises_mpa", "scale_mode": "auto", "load_factor": 1.0, "playing": False},
        "surface_mesh": surf_mesh,
        "result": {
            "summary": {
                "max_von_mises_mpa": 1.65,
                "max_displacement_mm": 0.36,
                "min_displacement_z_mm": -0.10,
                "min_safety_factor": 0.42,
                "safety_factor_limit_mpa": 90.0,
                "status_aman": "KRITIS",
                "min_joint_safety_factor": 0.42,
                "recommended_deformation_scale": 10.0,
            },
            "parts_summary": [
                {"id": "wall_board", "name": "Papan Samping", "material_name": "Kayu Jati", "max_von_mises_mpa": 1.05, "max_displacement_mm": 0.02, "min_safety_factor": 85.0, "safety_factor_limit_mpa": 90.0, "status_aman": "AMAN"},
                {"id": "shelf_board", "name": "Papan Rak Tebal", "material_name": "Kayu Jati", "max_von_mises_mpa": 1.65, "max_displacement_mm": 0.36, "min_safety_factor": 54.0, "safety_factor_limit_mpa": 90.0, "status_aman": "AMAN"},
            ],
            "solver_info": {"element_type": "C3D10", "runtime_ms": 1100},
            "equilibrium_check": {"force_error_percent": 0.002, "valid": True},
            "joint_warnings": ["Sambungan 'joint_kd_single' berisiko tercabut/lepas pada pengikat (SF sambungan 0.42x < 1.0)."],
            "fracture": {
                "available": True,
                "mode": "joint_separation",
                "failure_cause": "joint_failure",
                "is_illustrative": True,
                "label_required": "Ilustrasi sambungan lepas",
                "critical_load_percent": 42.0,
                "critical_load_ratio": 0.42,
                "is_large_deflection_capped": False,
                "recommended_visual_cap_scale": 10.0,
                "crack_origin_mm": None,
                "crack_plane_normal": None,
                "hinge_axis": None,
                "detached_side_displacement_dir": [1.0, 0.0, 0.0],
                "fracture_style": "joint_separation",
                "critical_part_index": 1,
                "failure_zone_triangle_indices": [],
                "crack_segments_mm": [],
                "joint_failures": [
                    {
                        "joint_id": "joint_kd_single",
                        "part_a_index": 1,
                        "part_b_index": 0,
                        "detached_part_index": 1,
                        "joint_sf": 0.42,
                        "pull_force_n": 1200.0,
                        "shear_force_n": 40.0,
                        "contact_center_mm": [60.0, 100.0, 100.0],
                        "contact_normal": [1.0, 0.0, 0.0],
                        "separation_dir": [1.0, 0.0, 0.0],
                        "is_fully_detached": False,
                        "fastener_points_mm": [[60.0, 100.0, 100.0]],
                        "contact_outline_segments_mm": [
                            [[60.0, 0.0, 60.0], [60.0, 200.0, 60.0]],
                            [[60.0, 200.0, 60.0], [60.0, 200.0, 140.0]],
                            [[60.0, 200.0, 140.0], [60.0, 0.0, 140.0]],
                            [[60.0, 0.0, 140.0], [60.0, 0.0, 60.0]],
                        ],
                    }
                ],
            },
            "legend": {
                "metrics": {
                    "von_mises_mpa": {"title": "Tegangan Von Mises", "unit": "MPa", "min": 0.1, "max": 1.65},
                    "displacement_mm": {"title": "Lendutan Total", "unit": "mm", "min": 0.0, "max": 0.36},
                    "safety_factor": {"title": "Faktor Keamanan", "unit": "×", "min": 0.42, "max": 15.0},
                }
            },
        },
    }
    page.evaluate(f"window.StressTestPanel.render({json.dumps(jf_payload)})")
    page.wait_for_timeout(150)

    expect(page.locator("#viewport-import-overlay")).to_be_hidden()
    expect(page.locator("#pane-step-3")).to_be_visible()
    expect(page.locator("#result-verdict-badge")).to_have_text("⚠ TIDAK KUAT — SAMBUNGAN BERISIKO LEPAS")
    expect(page.locator("#hud-crack-pill")).to_be_hidden()
    expect(page.locator("#hud-status-pill")).to_be_visible()
    expect(page.locator("#hud-status-pill")).to_contain_text("TIDAK KUAT")
    status_pill_text = page.locator("#hud-status-pill").inner_text()
    assert "AMAN" not in status_pill_text, f"Stale AMAN left in hudStatusPill: {status_pill_text}"
    metrics_pill_text = page.locator("#hud-metrics-pill").inner_text()
    assert not metrics_pill_text.startswith("0 kg") and "150 kg" in metrics_pill_text, (
        f"Stale 0 kg or missing 150 kg in hudMetricsPill: {metrics_pill_text}"
    )
    assert "Visual ×" in metrics_pill_text, f"Expected 'Visual ×' in hudMetricsPill when recommendedScale > 1.25: {metrics_pill_text}"

    vp_metrics = page.evaluate("window.StressTestPanel.getViewportMetrics()")
    assert vp_metrics.get("fractureStyle") == "joint_separation", f"Expected fractureStyle=='joint_separation', got {vp_metrics}"
    # Gagal sebagian: bagian tetap menempel di sambungan lain, jadi sambungan membuka kecil (animasi), tanpa pin atau pil.
    assert vp_metrics.get("fractureSplitActive") is True, f"Expected partial joint opening animation, got {vp_metrics}"
    assert vp_metrics.get("jointIndicatorsVisible") is False, f"Expected no joint pins while animation runs: {vp_metrics}"

    page.locator("#sim-slider").fill("0")
    page.locator("#sim-slider").dispatch_event("input")
    expect(page.locator("#hud-crack-pill")).to_be_hidden()
    assert page.evaluate("window.StressTestPanel.getViewportMetrics().fractureSplitActive") is False

    page.locator("#sim-slider").fill("100")
    page.locator("#sim-slider").dispatch_event("input")
    page.wait_for_timeout(80)
    expect(page.locator("#hud-crack-pill")).to_be_hidden()
    assert page.evaluate("window.StressTestPanel.getViewportMetrics().fractureSplitActive") is True

    # Cadangan: tanpa pemetaan titik-ke-bagian animasi tidak bisa dibuat, penanda sambungan dipakai.
    jf_fallback_payload = json.loads(json.dumps(jf_payload))
    jf_fallback_payload["analysis"]["result_id"] = 33
    jf_fallback_payload["analysis"]["surface_mesh"].pop("vertex_part_indices", None)
    page.evaluate(f"window.StressTestPanel.render({json.dumps(jf_fallback_payload)})")
    page.wait_for_timeout(150)
    fb_metrics = page.evaluate("window.StressTestPanel.getViewportMetrics()")
    assert fb_metrics.get("fractureSplitActive") is False, f"Fallback should not animate: {fb_metrics}"
    assert fb_metrics.get("jointIndicatorsVisible") is True, f"Fallback should show joint pins: {fb_metrics}"
    expect(page.locator("#hud-crack-pill")).to_be_visible()

    # Case 2: is_fully_detached == True -> isFractureSplitActive() == True with joint_separation style
    jf_detached_payload = json.loads(json.dumps(jf_payload))
    jf_detached_payload["analysis"]["result_id"] = 32
    jf_detached_payload["analysis"]["result"]["fracture"]["joint_failures"][0]["is_fully_detached"] = True
    page.evaluate(f"window.StressTestPanel.render({json.dumps(jf_detached_payload)})")
    page.wait_for_timeout(150)

    expect(page.locator("#result-verdict-badge")).to_have_text("⚠ TIDAK KUAT — SAMBUNGAN BERISIKO LEPAS")
    # Sambungan lepas penuh: langsung animasi, tanpa pil teks maupun pin merah.
    expect(page.locator("#hud-crack-pill")).to_be_hidden()
    vp_metrics_detached = page.evaluate("window.StressTestPanel.getViewportMetrics()")
    assert vp_metrics_detached.get("fractureStyle") == "joint_separation", f"Expected fractureStyle=='joint_separation', got {vp_metrics_detached}"
    assert vp_metrics_detached.get("fractureSplitActive") is True, f"Expected fractureSplitActive==True when is_fully_detached==True, got {vp_metrics_detached}"
    assert vp_metrics_detached.get("jointIndicatorsVisible") is False, f"Expected no joint pins while detach animation runs: {vp_metrics_detached}"

    page.screenshot(path=str(ARTIFACTS / "studio-v060-1220-joint-separation.png"))
    assert not errors, f"Console/page errors in joint_failure flow: {errors}"
    ctx.close()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--browser", help="Path to Chromium or Edge executable")
    args = parser.parse_args()

    launch_opts: dict[str, object] = {"headless": True}
    browser_bin = find_browser(args.browser)
    if browser_bin:
        launch_opts["executable_path"] = browser_bin

    with sync_playwright() as p:
        browser = p.chromium.launch(**launch_opts)
        try:
            run_studio_cad_matlib_and_load_flow(browser)
            run_solved_contour_and_video_export_flow(browser)
            run_assembly_overload_fracture_and_timeline_flow(browser)
            run_center_vfold_plate_flow(browser)
            run_stale_invalidation_unit_hint_and_exports_flow(browser)
            run_joint_failure_separation_flow(browser)
        finally:
            browser.close()
    print("STRESSTEST_PANEL_SMOKE_OK")


if __name__ == "__main__":
    main()
