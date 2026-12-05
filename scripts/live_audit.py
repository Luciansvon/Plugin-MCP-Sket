#!/usr/bin/env python3
"""Audit otomatis plugin ekosistem terhadap SketchUp Desktop yang sedang berjalan melalui MCP Bridge."""

from __future__ import annotations

import argparse
import asyncio
import base64
import json
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SERVER_SRC = ROOT / "server" / "src"
if str(SERVER_SRC) not in sys.path:
    sys.path.insert(0, str(SERVER_SRC))

from sketchup_mcp.bridge import BridgeClient, BridgeError  # noqa: E402


def sync_to_sketchup(version: str) -> None:
    installer = ROOT / "scripts" / "install_ecosystem.py"
    print(f"[SYNC] Menyinkronkan plugin ekosistem ke SketchUp {version}...")
    proc = subprocess.run([sys.executable, str(installer), "--version", version], cwd=str(ROOT.parent))
    if proc.returncode != 0:
        raise RuntimeError(f"Sinkronisasi install_ecosystem.py gagal dengan kode {proc.returncode}")


async def count_groups(client: BridgeClient, model_id: str) -> int:
    total = 0
    offset = 0
    while True:
        page = await client.call(
            "list_groups", {"model_id": model_id, "limit": 100, "offset": offset}
        )
        groups = page.get("groups") or []
        total += len(groups)
        next_offset = page.get("next_offset")
        if next_offset is None:
            return total
        offset = int(next_offset)


async def run_step(name: str, coro_fn) -> tuple[str, dict]:
    t0 = time.perf_counter()
    try:
        detail = await coro_fn()
        ms = int((time.perf_counter() - t0) * 1000)
        return "PASS", {"step": name, "ms": ms, "detail": detail}
    except Exception as exc:
        ms = int((time.perf_counter() - t0) * 1000)
        return "FAIL", {"step": name, "ms": ms, "error": str(exc)}


async def run_sandbox_tab_audit(
    client: BridgeClient, orig_info: dict, args: argparse.Namespace
) -> int:
    try:
        opened = await client.call(
            "new_model",
            {"model_id": orig_info["model_id"], "clear_template": not args.no_clear_template},
        )
    except BridgeError as exc:
        if exc.code == "unknown_command":
            print(
                "[BLOCKED] Bridge SketchUp Desktop yang sedang berjalan belum memiliki perintah tab mandiri "
                "(new_model/close_model). Simpan pekerjaan Anda lalu tutup dan buka ulang SketchUp Desktop 1 kali, "
                "kemudian nyalakan Start Bridge lagi."
            )
            return 3
        print(f"[FAIL] new_model gagal ({exc.code}): {exc.message}")
        return 1

    await asyncio.sleep(0.25)
    sandbox_info = await client.call("get_model_info", {})
    sandbox_id = sandbox_info["model_id"]
    print(
        f"[SANDBOX] Dibuka tab uji mandiri ID={sandbox_id} "
        f"(dibersihkan={opened.get('cleared_entities', 0)} entitas bawaan)"
    )

    tex_path: Path | None = None
    try:
        coffee_table_steps = [
            {
                "command": "create_box",
                "arguments": {
                    "name": "Coffee Table 960 - Top - dasar krem",
                    "width_mm": 960,
                    "depth_mm": 540,
                    "height_mm": 18,
                    "origin_mm": [0, 0, 446],
                },
            },
            {
                "command": "create_box",
                "arguments": {
                    "name": "Coffee Table 960 - Top - bidang navy",
                    "width_mm": 926,
                    "depth_mm": 506,
                    "height_mm": 6,
                    "origin_mm": [17, 17, 464],
                },
            },
            {
                "command": "create_box",
                "arguments": {
                    "name": "Coffee Table 960 - Top - tepian depan",
                    "width_mm": 960,
                    "depth_mm": 270,
                    "height_mm": 6,
                    "origin_mm": [0, 0, 464],
                },
            },
            {
                "command": "create_box",
                "arguments": {
                    "name": "Coffee Table 960 - Top - tepian belakang",
                    "width_mm": 960,
                    "depth_mm": 270,
                    "height_mm": 6,
                    "origin_mm": [0, 270, 464],
                },
            },
            {
                "command": "create_box",
                "arguments": {
                    "name": "Coffee Table 960 - Penopang lengkung kiri",
                    "width_mm": 32,
                    "depth_mm": 458,
                    "height_mm": 396,
                    "origin_mm": [106, 41, 50],
                },
            },
            {
                "command": "create_box",
                "arguments": {
                    "name": "Coffee Table 960 - Penopang lengkung kanan",
                    "width_mm": 32,
                    "depth_mm": 458,
                    "height_mm": 396,
                    "origin_mm": [822, 41, 50],
                },
            },
            {
                "command": "create_box",
                "arguments": {
                    "name": "Coffee Table 960 - Rak bawah navy",
                    "width_mm": 720,
                    "depth_mm": 338,
                    "height_mm": 18,
                    "origin_mm": [120, 101, 202],
                },
            },
            {
                "command": "create_box",
                "arguments": {
                    "name": "Coffee Table 960 - Ambang depan",
                    "width_mm": 712,
                    "depth_mm": 26,
                    "height_mm": 28,
                    "origin_mm": [124, 114, 418],
                },
            },
            {
                "command": "create_box",
                "arguments": {
                    "name": "Coffee Table 960 - Ambang belakang",
                    "width_mm": 712,
                    "depth_mm": 26,
                    "height_mm": 28,
                    "origin_mm": [124, 400, 418],
                },
            },
        ]
        batch = await client.call(
            "run_batch",
            {"model_id": sandbox_id, "name": "Sandbox Coffee Table 960", "steps": coffee_table_steps},
        )
        group_ids = [item["id"] for item in batch["results"]]
        selected = await client.call(
            "select_groups", {"model_id": sandbox_id, "group_ids": group_ids, "zoom": True}
        )
        if selected.get("total_selected") != 9:
            raise RuntimeError(f"select_groups gagal: {selected}")

        sel_desc = (
            await client.call(
                "call_plugin_tool",
                {
                    "model_id": sandbox_id,
                    "plugin_id": "palette_craft_su",
                    "tool_name": "get_selection",
                    "arguments": {},
                },
            )
        )["result"]
        rp = sel_desc.get("role_preview") or {}
        if sel_desc.get("target_count") != 9 or rp.get("backing") != 0 or rp.get("edging") != 0:
            raise RuntimeError(f"Klasifikasi peran Coffee Table salah: {sel_desc}")
        print(f"[PASS] sandbox_role_mapping -> {json.dumps(rp, ensure_ascii=False)}")

        tex = (
            await client.call(
                "call_plugin_tool",
                {
                    "model_id": sandbox_id,
                    "plugin_id": "palette_craft_su",
                    "tool_name": "generate_texture",
                    "arguments": {"pattern": "wood_grain", "color": "#B67C51"},
                },
            )
        )["result"]
        tex_path = Path(tex["path"])
        if not tex_path.is_file():
            raise RuntimeError(f"Texture PNG tidak ditemukan: {tex}")

        applied = (
            await client.call(
                "call_plugin_tool",
                {
                    "model_id": sandbox_id,
                    "plugin_id": "palette_craft_su",
                    "tool_name": "apply_palette",
                    "arguments": {
                        "slots": {
                            "primary": {
                                "hex": "#6F2E8F",
                                "texture_path": str(tex_path),
                                "texture_size_mm": tex.get("size_mm", 600),
                            },
                            "secondary": "#925CCD",
                            "accent": "#EB7130",
                            "detail": "#F39F3D",
                        }
                    },
                },
            )
        )["result"]
        if applied.get("applied_count") != 9:
            raise RuntimeError(f"apply_palette gagal di tab uji: {applied}")

        await client.call(
            "call_plugin_tool",
            {
                "model_id": sandbox_id,
                "plugin_id": "palette_craft_su",
                "tool_name": "save_snapshot",
                "arguments": {
                    "slot": 1,
                    "name": "Sandbox Palet",
                    "palette": ["#6F2E8F", "#925CCD", "#EB7130", "#F39F3D"],
                },
            },
        )
        await client.call(
            "call_plugin_tool",
            {
                "model_id": sandbox_id,
                "plugin_id": "palette_craft_su",
                "tool_name": "apply_solid",
                "arguments": {"color": "#2B4C7E"},
            },
        )
        restored = (
            await client.call(
                "call_plugin_tool",
                {
                    "model_id": sandbox_id,
                    "plugin_id": "palette_craft_su",
                    "tool_name": "restore_snapshot",
                    "arguments": {"slot": 1},
                },
            )
        )["result"]
        if restored.get("restored_count") != 9:
            raise RuntimeError(f"restore_snapshot gagal di tab uji: {restored}")
        print(f"[PASS] sandbox_palette_texture_snapshot -> applied=9, restored=9")

        namer_scan = (
            await client.call(
                "call_plugin_tool",
                {
                    "model_id": sandbox_id,
                    "plugin_id": "pulgin_namer",
                    "tool_name": "health_scan",
                    "arguments": {},
                },
            )
        )["result"]
        bom_scan = (
            await client.call(
                "call_plugin_tool",
                {
                    "model_id": sandbox_id,
                    "plugin_id": "bima_bom",
                    "tool_name": "scan_bom",
                    "arguments": {"scope": "selection", "summary_only": True},
                },
            )
        )["result"]
        print(
            f"[PASS] sandbox_namer_bom -> namer={namer_scan.get('status')}, "
            f"bom_parts={bom_scan.get('part_count')}, qty={bom_scan.get('total_qty')}"
        )

        await client.call(
            "set_camera", {"model_id": sandbox_id, "view": "isometric", "perspective": True}
        )
        shot = await client.call(
            "render_view",
            {"model_id": sandbox_id, "width_px": 1280, "height_px": 800, "transparent": False},
        )
        out_path = (
            Path(tempfile.gettempdir()) / "sket_sandbox_audit.png"
            if args.screenshot in (None, "__AUTO__")
            else Path(args.screenshot)
        )
        out_path.parent.mkdir(parents=True, exist_ok=True)
        if shot.get("path") and Path(shot["path"]).is_file():
            if Path(shot["path"]).resolve() != out_path.resolve():
                shutil.copyfile(shot["path"], out_path)
        print(f"[PASS] sandbox_screenshot -> {out_path} ({out_path.stat().st_size} bytes)")
        print(json.dumps({"sandbox_tab": "PASS", "failed": 0}, ensure_ascii=False))
        return 0
    finally:
        if tex_path is not None and tex_path.is_file():
            tex_path.unlink(missing_ok=True)
        if not args.keep_sandbox_tab:
            try:
                closed = await client.call(
                    "close_model", {"model_id": sandbox_id, "ignore_changes": True}
                )
                print(
                    f"[SANDBOX] Tab uji ditutup: closed={closed.get('closed')}, "
                    f"active_title={closed.get('active_title')}"
                )
            except Exception as exc:
                print(f"[WARN] Gagal menutup tab uji otomatis: {exc}")


async def run_audit(args: argparse.Namespace) -> int:
    if args.sync:
        sync_to_sketchup(args.version)

    client = BridgeClient()
    results: list[dict] = []

    try:
        info = await client.call("get_model_info", {})
    except BridgeError as exc:
        print(f"[BLOCKED] Tidak dapat terhubung ke SketchUp MCP Bridge ({exc.code}): {exc.message}")
        print("Pastikan SketchUp Desktop terbuka dan tombol Mulai Bridge di panel SketchUp MCP sudah aktif.")
        return 2

    model_id = info["model_id"]
    print(
        f"[MODEL] {info.get('title') or '(Tanpa Judul)'} | ID={model_id} | "
        f"units={info.get('units')} | sketchup={info.get('sketchup_version')} | "
        f"editing_group={info.get('editing_group')} | read_only={info.get('read_only')}"
    )
    results.append({"step": "get_model_info", "status": "PASS", "detail": info})

    if args.reload:
        try:
            reload_res = await client.call(
                "reload_ecosystem_plugins", {"model_id": model_id, "plugin_ids": None}
            )
            print(f"[RELOAD] {json.dumps(reload_res['results'], ensure_ascii=False)}")
            results.append({"step": "reload_ecosystem_plugins", "status": "PASS", "detail": reload_res["results"]})
        except BridgeError as exc:
            if exc.code == "unknown_command":
                msg = (
                    "Bridge SketchUp yang sedang berjalan belum memiliki perintah reload_ecosystem_plugins "
                    "(perlu restart SketchUp Desktop satu kali)."
                )
                print(f"[WARN] {msg}")
                results.append({"step": "reload_ecosystem_plugins", "status": "WARN", "detail": msg})
            else:
                print(f"[FAIL] reload_ecosystem_plugins gagal: {exc.code}: {exc.message}")
                results.append({"step": "reload_ecosystem_plugins", "status": "FAIL", "error": str(exc)})
                return 1

    if args.sandbox_tab:
        return await run_sandbox_tab_audit(client, info, args)

    discovered_plugins: dict[str, dict] = {}

    async def check_plugins():
        res = await client.call("list_ecosystem_plugins", {"model_id": model_id})
        plugins = {p["id"]: p for p in res.get("plugins", [])}
        discovered_plugins.clear()
        discovered_plugins.update(plugins)
        missing = [pid for pid in ("pulgin_namer", "bima_bom") if pid not in plugins]
        if missing:
            raise RuntimeError(f"Plugin tidak terdaftar: {missing}")
        return {
            pid: {"version": p["version"], "tools": len(p.get("tools", []))}
            for pid, p in plugins.items()
        }

    async def check_groups():
        res = await client.call("list_groups", {"model_id": model_id, "limit": 20, "offset": 0})
        groups = res.get("groups", [])
        return {"sample_count": len(groups), "next_offset": res.get("next_offset")}

    async def check_namer_inspect():
        root_res = await client.call(
            "call_plugin_tool",
            {"model_id": model_id, "plugin_id": "pulgin_namer", "tool_name": "inspect_object", "arguments": {}},
        )
        payload = root_res["result"]
        if payload.get("ok") is False or "items" not in payload:
            raise RuntimeError(f"inspect_object root gagal: {payload}")
        items = payload.get("items") or []
        nested_check = None
        if items:
            first_path = items[0].get("entity_path") or items[0].get("path")
            if first_path:
                detail = (
                    await client.call(
                        "call_plugin_tool",
                        {
                            "model_id": model_id,
                            "plugin_id": "pulgin_namer",
                            "tool_name": "inspect_object",
                            "arguments": {"entity_path": first_path},
                        },
                    )
                )["result"]
                if detail.get("ok") is False or not detail.get("name"):
                    raise RuntimeError(f"inspect_object path={first_path} gagal: {detail}")
                nested_check = {
                    "entity_path": first_path,
                    "name": detail.get("name"),
                    "width_mm": detail.get("width_mm"),
                    "depth_mm": detail.get("depth_mm"),
                    "height_mm": detail.get("height_mm"),
                }
        return {"root_items": len(items), "total": payload.get("total", len(items)), "sample": nested_check}

    async def check_namer_health():
        res = (
            await client.call(
                "call_plugin_tool",
                {"model_id": model_id, "plugin_id": "pulgin_namer", "tool_name": "health_scan", "arguments": {}},
            )
        )["result"]
        if res.get("ok") is False:
            raise RuntimeError(f"health_scan gagal: {res}")
        summary = res.get("summary", res)
        return {
            "status": res.get("status"),
            "unnamed_objects": summary.get("unnamed_objects"),
            "non_uniform_scaled": summary.get("non_uniform_scaled"),
            "total_issues": summary.get("total_issues"),
        }

    async def check_bom_scan():
        res = (
            await client.call(
                "call_plugin_tool",
                {
                    "model_id": model_id,
                    "plugin_id": "bima_bom",
                    "tool_name": "scan_bom",
                    "arguments": {"scope": "model", "summary_only": True},
                },
            )
        )["result"]
        if res.get("ok") is False or "part_count" not in res:
            raise RuntimeError(f"scan_bom gagal: {res}")
        costs = res.get("costs") or {}
        return {
            "part_count": res.get("part_count"),
            "total_qty": res.get("total_qty"),
            "hpp": costs.get("hpp"),
            "selling_price": costs.get("selling_price"),
            "layout_summary": res.get("layout_summary"),
        }

    async def check_palette_craft():
        palette_tools = {t.get("name") for t in discovered_plugins.get("palette_craft_su", {}).get("tools", [])}
        selection = (
            await client.call(
                "call_plugin_tool",
                {"model_id": model_id, "plugin_id": "palette_craft_su", "tool_name": "get_selection", "arguments": {}},
            )
        )["result"]
        if selection.get("ok") is False or "status" not in selection:
            raise RuntimeError(f"palette_craft_su.get_selection gagal: {selection}")
        out: dict = {
            "get_selection": {"status": selection.get("status"), "count": selection.get("count")}
        }
        if "list_presets" in palette_tools:
            presets_res = (
                await client.call(
                    "call_plugin_tool",
                    {"model_id": model_id, "plugin_id": "palette_craft_su", "tool_name": "list_presets", "arguments": {}},
                )
            )["result"]
            if presets_res.get("ok") is False:
                raise RuntimeError(f"palette_craft_su.list_presets gagal: {presets_res}")
            presets = presets_res.get("presets")
            out["list_presets"] = len(presets) if isinstance(presets, list) else presets_res
        else:
            out["list_presets"] = "skipped (tidak tersedia)"
        return out

    checks = [
        ("list_ecosystem_plugins", check_plugins),
        ("list_groups", check_groups),
        ("namer_inspect_object", check_namer_inspect),
        ("namer_health_scan", check_namer_health),
        ("bom_scan_model_summary", check_bom_scan),
    ]

    if args.screenshot is not None:
        async def check_screenshot():
            shot = await client.call(
                "render_view",
                {"model_id": model_id, "width_px": 1280, "height_px": 800, "transparent": False},
            )
            out_path = (
                Path(tempfile.gettempdir()) / "sket_live_audit_view.png"
                if args.screenshot == "__AUTO__"
                else Path(args.screenshot)
            )
            out_path.parent.mkdir(parents=True, exist_ok=True)
            src_path = shot.get("path")
            if src_path and Path(src_path).is_file():
                if Path(src_path).resolve() != out_path.resolve():
                    shutil.copyfile(src_path, out_path)
            elif shot.get("image_base64"):
                out_path.write_bytes(base64.b64decode(shot["image_base64"]))
            else:
                raise RuntimeError(f"render_view tidak mengembalikan path atau image_base64: {shot}")
            return {
                "path": str(out_path),
                "bytes": out_path.stat().st_size,
                "width_px": shot.get("width_px"),
                "height_px": shot.get("height_px"),
            }

        checks.append(("render_view_screenshot", check_screenshot))

    if args.write_smoke:
        async def check_write_smoke():
            before = await count_groups(client, model_id)
            created = await client.call(
                "create_box",
                {
                    "model_id": model_id,
                    "name": "__AuditTempBox__",
                    "width_mm": 120,
                    "depth_mm": 120,
                    "height_mm": 18,
                    "origin_mm": [0, 0, 0],
                },
            )
            try:
                inspected = (
                    await client.call(
                        "call_plugin_tool",
                        {
                            "model_id": model_id,
                            "plugin_id": "pulgin_namer",
                            "tool_name": "inspect_object",
                            "arguments": {"group_id": str(created["id"])},
                        },
                    )
                )["result"]
                if inspected.get("ok") is False or not (inspected.get("id") or inspected.get("path")):
                    raise RuntimeError(f"inspect temp box gagal: {inspected}")
            finally:
                await client.call("undo", {"model_id": model_id})
            after = await count_groups(client, model_id)
            if after != before:
                raise RuntimeError(f"Undo write-smoke tidak mengembalikan jumlah grup ({before} != {after})")
            return {"temp_group_id": created["id"], "restored_group_count": after}

        checks.append(("write_roundtrip_undo", check_write_smoke))

    failed = 0
    for name, coro_fn in checks:
        status, entry = await run_step(name, coro_fn)
        entry["status"] = status
        results.append(entry)
        if status == "PASS":
            print(f"[PASS] {name} ({entry['ms']} ms) -> {json.dumps(entry['detail'], ensure_ascii=False)}")
        else:
            failed += 1
            print(f"[FAIL] {name} ({entry['ms']} ms) -> {entry['error']}")

    if "palette_craft_su" in discovered_plugins:
        status, entry = await run_step("palette_craft_su_readonly", check_palette_craft)
        entry["status"] = status
        results.append(entry)
        if status == "PASS":
            print(f"[PASS] palette_craft_su_readonly ({entry['ms']} ms) -> {json.dumps(entry['detail'], ensure_ascii=False)}")
        else:
            failed += 1
            print(f"[FAIL] palette_craft_su_readonly ({entry['ms']} ms) -> {entry['error']}")

    print(json.dumps({"failed": failed, "total_checks": len(results)}, ensure_ascii=False))
    return 1 if failed else 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Audit otomatis SketchUp Desktop aktif via MCP Bridge")
    parser.add_argument("--sync", action="store_true", help="Sinkronkan source plugin ke SketchUp sebelum audit")
    parser.add_argument("--reload", action="store_true", help="Jalankan hot-reload plugin sebelum pengujian")
    parser.add_argument("--version", default="2027", help="Versi SketchUp target saat --sync (bawaan: 2027)")
    parser.add_argument(
        "--screenshot",
        nargs="?",
        const="__AUTO__",
        default=None,
        help="Ambil screenshot viewport SketchUp ke file PNG",
    )
    parser.add_argument(
        "--write-smoke",
        action="store_true",
        help="Uji tulis non-destruktif (buat box sementara, inspect, lalu undo)",
    )
    parser.add_argument(
        "--sandbox-tab",
        action="store_true",
        help="Buka tab model kosong mandiri via new_model, jalankan uji tulis 4 pengaya, lalu tutup tab uji",
    )
    parser.add_argument(
        "--keep-sandbox-tab",
        action="store_true",
        help="Pertahankan tab uji --sandbox-tab tetap terbuka setelah selesai",
    )
    parser.add_argument(
        "--no-clear-template",
        action="store_true",
        help="Jangan hapus entitas templat awal saat membuka --sandbox-tab",
    )
    args = parser.parse_args()
    return asyncio.run(run_audit(args))


if __name__ == "__main__":
    raise SystemExit(main())
