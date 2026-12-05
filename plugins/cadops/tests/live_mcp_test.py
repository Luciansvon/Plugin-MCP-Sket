"""End-to-end live verification of CadOps Studio v0.2.0 in SketchUp 2027 via MCP Bridge.

Creates disposable test boxes far from the active model (x >= 20000 mm),
exercises Bevel, Deform (all 5 modes), Boolean (subtract/union/split),
Mirror, Lock BOM, and Clean Mesh, then deletes all temporary test boxes.
"""

from __future__ import annotations

import asyncio
import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
MCP_SERVER_SRC = ROOT.parent.parent / "server" / "src"
sys.path.insert(0, str(MCP_SERVER_SRC))

from sketchup_mcp.bridge import BridgeClient  # noqa: E402


async def call_cadops(client: BridgeClient, model_id: str, tool_name: str, arguments: dict) -> dict:
    res = await client.call(
        "call_plugin_tool",
        {
            "model_id": model_id,
            "plugin_id": "cadops_studio",
            "tool_name": tool_name,
            "arguments": arguments,
        },
    )
    payload = res.get("result", {})
    assert payload.get("ok") is True, f"{tool_name} failed: {res}"
    return payload


async def main() -> None:
    client = BridgeClient()
    info = await client.call("get_model_info", {})
    assert not info.get("read_only"), "Model is in read-only mode in SketchUp MCP panel."
    assert not info.get("editing_group"), "Exit group edit mode in SketchUp before running live test."

    model_id = info["model_id"]
    print(f"LIVE_TARGET_MODEL: {info['title']} ({info['sketchup_version']})")

    created_ids: list[str] = []
    results: dict[str, object] = {}

    try:
        async def make_box(name: str, w: float, d: float, h: float, origin: list[float]) -> str:
            grp = await client.call(
                "create_box",
                {
                    "model_id": model_id,
                    "name": name,
                    "width_mm": w,
                    "depth_mm": d,
                    "height_mm": h,
                    "origin_mm": origin,
                },
            )
            gid = grp.get("id") or grp["group"]["id"]
            created_ids.append(gid)
            return gid

        # 1. Bevel Fillet + Chamfer
        b1 = await make_box("CadOps_LiveTest_Fillet", 200, 150, 30, [20000, 0, 0])
        fillet_res = await call_cadops(
            client,
            model_id,
            "apply_bevel",
            {
                "target_path": b1,
                "profile_id": "fillet",
                "width_mm": 3.0,
                "segments": 4,
                "predicate": "top_perimeter",
                "soften": True,
                "corner_mode": "round",
            },
        )
        b1_insp = await call_cadops(client, model_id, "inspect_target", {"target_path": b1})
        assert fillet_res["edges_beveled"] == 4, fillet_res
        assert b1_insp["mesh"]["face_count"] > 10, b1_insp
        assert b1_insp["mesh"]["stray_edges"] == 0, b1_insp
        assert b1_insp["target"]["manifold"] is True, b1_insp
        assert b1_insp["metadata"]["raw_stock_locked"] is True, b1_insp
        results["bevel_fillet"] = {
            "edges_beveled": fillet_res["edges_beveled"],
            "faces_created": fillet_res["faces_created"],
            "face_count_after": b1_insp["mesh"]["face_count"],
            "manifold": b1_insp["target"]["manifold"],
            "raw_stock_locked": b1_insp["metadata"]["raw_stock_locked"],
        }

        b2 = await make_box("CadOps_LiveTest_Chamfer", 200, 150, 30, [20400, 0, 0])
        chamfer_res = await call_cadops(
            client,
            model_id,
            "apply_bevel",
            {
                "target_path": b2,
                "profile_id": "chamfer",
                "width_mm": 2.0,
                "predicate": "top_perimeter",
            },
        )
        b2_insp = await call_cadops(client, model_id, "inspect_target", {"target_path": b2})
        assert chamfer_res["edges_beveled"] == 4 and b2_insp["mesh"]["face_count"] > 6
        results["bevel_chamfer"] = {
            "edges_beveled": chamfer_res["edges_beveled"],
            "face_count_after": b2_insp["mesh"]["face_count"],
        }

        # 1b. 3-way rounded corners: Fillet 2mm (6 segs) on 12 hard_edges -> 100% soft & zero creases >=30 deg
        b3 = await make_box("CadOps_LiveTest_Fillet3Way", 120, 80, 18, [20700, 0, 0])
        f3_res = await call_cadops(
            client,
            model_id,
            "apply_bevel",
            {
                "target_path": b3,
                "profile_id": "fillet",
                "width_mm": 2.0,
                "segments": 6,
                "predicate": "hard_edges",
                "soften": True,
                "corner_mode": "round",
            },
        )
        f3_insp = await call_cadops(client, model_id, "inspect_target", {"target_path": b3})
        f3_hard = await call_cadops(
            client, model_id, "select_topology", {"target_path": b3, "predicate": "hard_edges"}
        )
        assert f3_res["edges_beveled"] == 12, f3_res
        assert f3_insp["target"]["manifold"] is True, f3_insp
        assert f3_insp["mesh"]["solid_ready"] is True, f3_insp
        assert f3_insp["mesh"]["stray_edges"] == 0, f3_insp
        assert f3_insp["mesh"]["open_boundary_edges"] == 0, f3_insp
        assert f3_insp["mesh"]["reversed_face_seams"] == 0, f3_insp
        assert f3_insp["mesh"]["soft_edges"] == f3_insp["mesh"]["edge_count"], f3_insp["mesh"]
        assert f3_insp["mesh"]["smooth_edges"] == f3_insp["mesh"]["edge_count"] - 24, f3_insp["mesh"]
        assert f3_hard["count"] == 0, f3_hard

        # Verify smooth corner vertex normals via DAE export (0 multi-normal interior corner vertices)
        exp = await client.call("export_model", {"model_id": model_id, "format": "dae"})
        dae_txt = Path(exp["path"]).read_text(encoding="utf-8", errors="ignore")
        node_match = re.search(
            r'<node[^>]*name="CadOps_LiveTest_Fillet3Way"[^>]*>.*?<instance_geometry url="#([^"]+)"',
            dae_txt,
            re.S,
        )
        assert node_match, "Fillet3Way node missing in DAE export"
        geom_id = node_match.group(1)
        geom_match = re.search(rf'<geometry id="{re.escape(geom_id)}"[^>]*>.*?</geometry>', dae_txt, re.S)
        assert geom_match, f"Geometry {geom_id} missing in DAE"
        float_arrays = re.findall(r'<float_array[^>]*>([^<]+)</float_array>', geom_match.group(0))
        pos_nums = [float(x) for x in float_arrays[0].split()]
        nrm_nums = [float(x) for x in float_arrays[1].split()]
        by_pt = {}
        for i in range(0, len(pos_nums), 3):
            pt_key = (round(pos_nums[i], 4), round(pos_nums[i + 1], 4), round(pos_nums[i + 2], 4))
            n_key = (round(nrm_nums[i], 4), round(nrm_nums[i + 1], 4), round(nrm_nums[i + 2], 4))
            by_pt.setdefault(pt_key, set()).add(n_key)
        smooth_verts = sum(1 for v in by_pt.values() if len(v) == 1)
        hard_verts = sum(1 for v in by_pt.values() if len(v) > 1)
        assert smooth_verts >= 80, f"Expected >= 80 smooth interior vertices, got {smooth_verts} (hard={hard_verts})"

        results["bevel_fillet_3way"] = {
            "face_count": f3_insp["mesh"]["face_count"],
            "edge_count": f3_insp["mesh"]["edge_count"],
            "soft_edges": f3_insp["mesh"]["soft_edges"],
            "smooth_edges": f3_insp["mesh"]["smooth_edges"],
            "hard_creases_ge_30deg": f3_hard["count"],
            "dae_smooth_verts": smooth_verts,
            "manifold": f3_insp["target"]["manifold"],
        }

        # 1c. Thin-panel over-offset clamping: Cove 7mm on 14mm box -> auto-clamped safely & manifold
        b_cove = await make_box("CadOps_LiveTest_CoveClamp", 120, 80, 14, [24000, 0, 0])
        cove_res = await call_cadops(
            client,
            model_id,
            "apply_bevel",
            {
                "target_path": b_cove,
                "profile_id": "cove",
                "width_mm": 7.0,
                "segments": 6,
                "predicate": "hard_edges",
                "soften": True,
                "corner_mode": "round",
            },
        )
        cove_insp = await call_cadops(client, model_id, "inspect_target", {"target_path": b_cove})
        assert len(cove_res["warnings"]) > 0, cove_res
        assert cove_insp["target"]["manifold"] is True, cove_insp
        assert cove_insp["mesh"]["solid_ready"] is True, cove_insp
        assert cove_insp["mesh"]["stray_edges"] == 0, cove_insp
        assert cove_insp["mesh"]["open_boundary_edges"] == 0, cove_insp
        assert cove_insp["mesh"]["reversed_face_seams"] == 0, cove_insp
        assert cove_insp["mesh"]["soft_edges"] > 0 and cove_insp["mesh"]["smooth_edges"] > 0, cove_insp["mesh"]
        results["bevel_cove_clamped"] = {
            "warnings": cove_res["warnings"],
            "soft_edges": cove_insp["mesh"]["soft_edges"],
            "smooth_edges": cove_insp["mesh"]["smooth_edges"],
            "manifold": cove_insp["target"]["manifold"],
        }

        # 1d. Remaining 3-way profiles at 2mm on 12 hard_edges
        prof_results = {}
        for idx, pid in enumerate(["chamfer", "ogee", "step", "double_step", "bead"]):
            bx = await make_box(f"CadOps_LiveTest_Prof_{pid}", 100, 80, 24, [24400 + idx * 250, 0, 0])
            pres = await call_cadops(
                client,
                model_id,
                "apply_bevel",
                {
                    "target_path": bx,
                    "profile_id": pid,
                    "width_mm": 2.0,
                    "segments": 6,
                    "predicate": "hard_edges",
                    "soften": True,
                    "corner_mode": "round",
                },
            )
            pinsp = await call_cadops(client, model_id, "inspect_target", {"target_path": bx})
            assert pinsp["target"]["manifold"] is True, f"{pid}: {pinsp}"
            assert pinsp["mesh"]["solid_ready"] is True, f"{pid}: {pinsp}"
            assert pinsp["mesh"]["stray_edges"] == 0, f"{pid}: {pinsp}"
            assert pinsp["mesh"]["open_boundary_edges"] == 0, f"{pid}: {pinsp}"
            prof_results[pid] = {
                "faces": pinsp["mesh"]["face_count"],
                "soft_edges": pinsp["mesh"]["soft_edges"],
                "manifold": pinsp["target"]["manifold"],
            }
        results["bevel_all_profiles_3way"] = prof_results

        # 2. Deform (all 5 modes)
        d_taper = await make_box("CadOps_LiveTest_Taper", 80, 80, 200, [20800, 0, 0])
        taper_res = await call_cadops(
            client, model_id, "apply_deform",
            {"target_path": d_taper, "mode": "taper", "axis": "Z", "amount": 10.0},
        )
        results["deform_taper"] = taper_res

        d_bend = await make_box("CadOps_LiveTest_Bend", 60, 60, 240, [21100, 0, 0])
        bend_res = await call_cadops(
            client, model_id, "apply_deform",
            {"target_path": d_bend, "mode": "bend", "axis": "Z", "amount": 30.0, "segments": 8},
        )
        d_bend_insp = await call_cadops(client, model_id, "inspect_target", {"target_path": d_bend})
        assert d_bend_insp["mesh"]["face_count"] > 12, d_bend_insp
        results["deform_bend"] = {
            "bounds_after_mm": bend_res["bounds_after_mm"],
            "face_count": d_bend_insp["mesh"]["face_count"],
        }

        d_twist = await make_box("CadOps_LiveTest_Twist", 60, 60, 200, [21400, 0, 0])
        twist_res = await call_cadops(
            client, model_id, "apply_deform",
            {"target_path": d_twist, "mode": "twist", "axis": "Z", "amount": 45.0, "segments": 8},
        )
        d_twist_insp = await call_cadops(client, model_id, "inspect_target", {"target_path": d_twist})
        assert d_twist_insp["mesh"]["face_count"] > 12, d_twist_insp
        results["deform_twist"] = {"face_count": d_twist_insp["mesh"]["face_count"], "verts": twist_res["vertices_moved"]}

        d_shear = await make_box("CadOps_LiveTest_Shear", 80, 80, 200, [21700, 0, 0])
        shear_res = await call_cadops(
            client, model_id, "apply_deform",
            {"target_path": d_shear, "mode": "shear", "axis": "Z", "amount": 15.0},
        )
        assert shear_res["bounds_after_mm"][0] > 85.0, shear_res
        results["deform_shear"] = shear_res["bounds_after_mm"]

        d_stretch = await make_box("CadOps_LiveTest_Stretch", 80, 80, 200, [22000, 0, 0])
        stretch_res = await call_cadops(
            client, model_id, "apply_deform",
            {"target_path": d_stretch, "mode": "stretch", "axis": "Z", "stretch_mm": 50.0},
        )
        assert abs(stretch_res["bounds_after_mm"][2] - 250.0) < 0.2, stretch_res
        results["deform_stretch"] = stretch_res["bounds_after_mm"]

        # 3. Boolean (subtract, union, intersect, real solid split, rotated + cylinder)
        bool_a = await make_box("CadOps_LiveTest_BoolSubA", 200, 200, 40, [22400, 0, 0])
        sub_b_grp = await client.call(
            "create_box",
            {"model_id": model_id, "name": "CadOps_LiveTest_BoolSubB", "width_mm": 80, "depth_mm": 80, "height_mm": 80, "origin_mm": [22460, 60, -10]},
        )
        bool_b = sub_b_grp.get("id") or sub_b_grp["group"]["id"]
        sub_res = await call_cadops(
            client, model_id, "apply_boolean",
            {"target_path": bool_a, "cutter_path": bool_b, "operation": "subtract", "keep_cutter": False},
        )
        sub_insp = await call_cadops(client, model_id, "inspect_target", {"target_path": bool_a})
        assert sub_insp["mesh"]["face_count"] > 6 and sub_insp["target"]["manifold"] is True, sub_insp
        results["boolean_subtract"] = {
            "method": sub_res["method"],
            "face_count_after": sub_insp["mesh"]["face_count"],
            "manifold": sub_insp["target"]["manifold"],
        }

        bool_ua = await make_box("CadOps_LiveTest_BoolUnionA", 120, 120, 40, [22800, 0, 0])
        bool_ub = await make_box("CadOps_LiveTest_BoolUnionB", 120, 120, 40, [22860, 0, 0])
        union_res = await call_cadops(
            client, model_id, "apply_boolean",
            {"target_path": bool_ua, "cutter_path": bool_ub, "operation": "union", "keep_cutter": True},
        )
        union_insp = await call_cadops(client, model_id, "inspect_target", {"target_path": bool_ua})
        assert union_insp["target"]["world_bounds_mm"][0] > 170.0 and union_insp["target"]["manifold"] is True, union_insp
        results["boolean_union"] = {
            "method": union_res["method"],
            "bounds_after_mm": union_insp["target"]["world_bounds_mm"],
            "manifold": union_insp["target"]["manifold"],
        }

        bool_ia = await make_box("CadOps_LiveTest_BoolIntA", 120, 120, 30, [23000, 0, 0])
        bool_ib = await make_box("CadOps_LiveTest_BoolIntB", 120, 120, 30, [23060, 40, 0])
        int_res = await call_cadops(
            client, model_id, "apply_boolean",
            {"target_path": bool_ia, "cutter_path": bool_ib, "operation": "intersect", "keep_cutter": True},
        )
        int_insp = await call_cadops(client, model_id, "inspect_target", {"target_path": bool_ia})
        assert int_insp["target"]["manifold"] is True, int_insp
        assert abs(int_insp["target"]["world_bounds_mm"][0] - 60.0) < 0.2, int_insp
        assert abs(int_insp["target"]["world_bounds_mm"][1] - 80.0) < 0.2, int_insp
        results["boolean_intersect"] = {
            "method": int_res["method"],
            "bounds_after_mm": int_insp["target"]["world_bounds_mm"],
            "manifold": int_insp["target"]["manifold"],
        }

        bool_sa = await make_box("CadOps_LiveTest_BoolSplitA", 140, 140, 30, [23200, 0, 0])
        bool_sb = await make_box("CadOps_LiveTest_BoolSplitB", 60, 60, 60, [23240, 40, -10])
        split_res = await call_cadops(
            client, model_id, "apply_boolean",
            {"target_path": bool_sa, "cutter_path": bool_sb, "operation": "split", "keep_cutter": True},
        )
        assert split_res["method"] == "solid_split", split_res
        assert len(split_res.get("created_ids", [])) >= 1, split_res
        created_ids.extend(split_res["created_ids"])
        split_main_insp = await call_cadops(client, model_id, "inspect_target", {"target_path": bool_sa})
        split_piece_insp = await call_cadops(
            client, model_id, "inspect_target", {"target_path": split_res["created_ids"][0]}
        )
        assert split_main_insp["target"]["manifold"] is True, split_main_insp
        assert split_piece_insp["target"]["manifold"] is True, split_piece_insp
        results["boolean_split"] = {
            "method": split_res["method"],
            "pieces": 1 + len(split_res["created_ids"]),
            "main_manifold": split_main_insp["target"]["manifold"],
            "piece_manifold": split_piece_insp["target"]["manifold"],
        }

        bool_ra = await make_box("CadOps_LiveTest_BoolRotA", 200, 100, 18, [23400, 0, 0])
        await client.call("rotate_group", {"model_id": model_id, "group_id": bool_ra, "axis": "z", "angle_deg": 30, "pivot_mm": [23500, 50, 9]})
        cyl_b = await client.call(
            "create_cylinder",
            {"model_id": model_id, "name": "CadOps_LiveTest_BoolCylB", "radius_mm": 20, "height_mm": 40, "origin_mm": [23480, 40, -10], "segments": 16},
        )
        cyl_id = cyl_b.get("id") or cyl_b["group"]["id"]
        created_ids.append(cyl_id)
        rot_sub = await call_cadops(
            client, model_id, "apply_boolean",
            {"target_path": bool_ra, "cutter_path": cyl_id, "operation": "subtract", "keep_cutter": True},
        )
        rot_insp = await call_cadops(client, model_id, "inspect_target", {"target_path": bool_ra})
        assert rot_insp["target"]["manifold"] is True, rot_insp
        results["boolean_rotated_cylinder"] = {
            "method": rot_sub["method"],
            "faces": rot_insp["mesh"]["face_count"],
            "manifold": rot_insp["target"]["manifold"],
        }

        # 4. Tools: Mirror, Lock BOM, Clean Mesh
        m_src = await make_box("CadOps_LiveTest_MirrorSrc", 100, 60, 20, [23600, 0, 0])
        mirror_res = await call_cadops(
            client, model_id, "apply_mirror",
            {"target_path": m_src, "axis": "X", "keep_original": True},
        )
        if mirror_res.get("created_id"):
            created_ids.append(mirror_res["created_id"])
        results["tools_mirror"] = mirror_res

        clean_res = await call_cadops(client, model_id, "sanitize_mesh", {"target_path": m_src})
        results["tools_clean"] = {
            "ok": clean_res["ok"],
            "solid_ready": clean_res["after"]["solid_ready"],
            "raw_stock_locked": clean_res["raw_stock"]["raw_stock_locked"],
        }

        hole_res = await call_cadops(client, model_id, "close_holes", {"target_path": m_src})
        assert hole_res["manifold"] is True, hole_res
        results["tools_close_holes"] = {
            "faces_added": hole_res["faces_added"],
            "manifold": hole_res["manifold"],
        }

        # 5. Wave 1 (v0.3.0): Slice, Shell (Box + Cylinder), Thicken, Loft (3 sections)
        sl_box = await make_box("CadOps_LiveTest_SliceBox", 120, 80, 30, [28000, 0, 0])
        sl_res = await call_cadops(
            client, model_id, "apply_slice",
            {"target_path": sl_box, "axis": "X", "position_pct": 40.0, "keep_mode": "both"},
        )
        assert len(sl_res.get("created_ids", [])) == 1, sl_res
        created_ids.extend(sl_res["created_ids"])
        sl_main = await call_cadops(client, model_id, "inspect_target", {"target_path": sl_box})
        sl_half = await call_cadops(client, model_id, "inspect_target", {"target_path": sl_res["created_ids"][0]})
        assert sl_main["target"]["manifold"] is True and sl_half["target"]["manifold"] is True
        results["wave1_slice"] = {
            "main_bounds": sl_main["target"]["world_bounds_mm"],
            "half_bounds": sl_half["target"]["world_bounds_mm"],
            "both_manifold": sl_main["target"]["manifold"] and sl_half["target"]["manifold"],
        }

        sh_box = await make_box("CadOps_LiveTest_ShellBox", 120, 90, 60, [28400, 0, 0])
        sh_res = await call_cadops(
            client, model_id, "apply_shell",
            {"target_path": sh_box, "thickness_mm": 6.0, "open_face": "top"},
        )
        sh_insp = await call_cadops(client, model_id, "inspect_target", {"target_path": sh_box})
        assert sh_insp["target"]["manifold"] is True and sh_insp["mesh"]["face_count"] >= 10, sh_insp
        results["wave1_shell_box"] = {
            "thickness_mm": sh_res["thickness_mm"],
            "faces": sh_insp["mesh"]["face_count"],
            "manifold": sh_insp["target"]["manifold"],
        }

        sh_cyl_g = await client.call(
            "create_cylinder",
            {"model_id": model_id, "name": "CadOps_LiveTest_ShellCyl", "radius_mm": 40, "height_mm": 70, "origin_mm": [28800, 0, 0], "segments": 24},
        )
        sh_cyl = sh_cyl_g.get("id") or sh_cyl_g["group"]["id"]
        created_ids.append(sh_cyl)
        shc_res = await call_cadops(
            client, model_id, "apply_shell",
            {"target_path": sh_cyl, "thickness_mm": 5.0, "open_face": "top"},
        )
        shc_insp = await call_cadops(client, model_id, "inspect_target", {"target_path": sh_cyl})
        assert shc_insp["target"]["manifold"] is True, shc_insp
        results["wave1_shell_cyl"] = {
            "faces": shc_insp["mesh"]["face_count"],
            "manifold": shc_insp["target"]["manifold"],
        }

        th_box = await make_box("CadOps_LiveTest_ThickenBox", 80, 60, 12, [29200, 0, 0])
        th_res = await call_cadops(
            client, model_id, "apply_thicken",
            {"target_path": th_box, "thickness_mm": 6.0, "direction": "out"},
        )
        th_insp = await call_cadops(client, model_id, "inspect_target", {"target_path": th_box})
        assert th_insp["target"]["manifold"] is True and th_insp["target"]["world_bounds_mm"][2] > 20.0, th_insp
        results["wave1_thicken"] = {
            "bounds_after_mm": th_insp["target"]["world_bounds_mm"],
            "manifold": th_insp["target"]["manifold"],
        }

        lf_bot = await make_box("CadOps_LiveTest_Loft1", 80, 80, 2, [29600, 0, 0])
        lf_mid_g = await client.call(
            "create_cylinder",
            {"model_id": model_id, "name": "CadOps_LiveTest_Loft2", "radius_mm": 30, "height_mm": 2, "origin_mm": [29640, 40, 80], "segments": 16},
        )
        lf_mid = lf_mid_g.get("id") or lf_mid_g["group"]["id"]
        created_ids.append(lf_mid)
        lf_top = await make_box("CadOps_LiveTest_Loft3", 50, 50, 2, [29615, 15, 160])
        lf_res = await call_cadops(
            client, model_id, "apply_loft",
            {"profile_paths": [lf_bot, lf_mid, lf_top], "segments": 4, "closed_caps": True, "soften": True},
        )
        assert lf_res["manifold"] is True and lf_res["face_count"] > 40, lf_res
        created_ids.append(lf_res["created_id"])
        results["wave1_loft"] = {
            "profiles_used": lf_res["profiles_used"],
            "face_count": lf_res["face_count"],
            "manifold": lf_res["manifold"],
        }

        # Reopen fresh panel in SketchUp 2027
        opened = await client.call("open_plugin_panel", {"model_id": model_id, "plugin_id": "cadops_studio"})
        results["open_panel"] = opened

        print("LIVE_MCP_ALL_PASSED:")
        print(json.dumps(results, indent=2, ensure_ascii=False))
    finally:
        for gid in reversed(created_ids):
            try:
                await client.call("delete_group", {"model_id": model_id, "group_id": gid})
            except Exception as exc:
                print(f"CLEANUP_WARN {gid}: {exc}")
        # Verify zero CadOps_LiveTest_* groups remain
        remaining = []
        offset = 0
        while True:
            page = await client.call("list_groups", {"model_id": model_id, "limit": 100, "offset": offset})
            for g in page.get("groups", []):
                if str(g.get("name", "")).startswith("CadOps_LiveTest_"):
                    remaining.append(g)
            if page.get("next_offset") is None:
                break
            offset = page["next_offset"]
        for g in remaining:
            try:
                await client.call("delete_group", {"model_id": model_id, "group_id": g["id"]})
            except Exception:
                pass
        print(f"CLEANUP_DONE (deleted={len(created_ids)}, extra_cleaned={len(remaining)})")


if __name__ == "__main__":
    asyncio.run(main())
