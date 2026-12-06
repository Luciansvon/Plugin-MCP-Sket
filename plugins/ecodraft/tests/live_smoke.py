
"""Run the EcoDraft package on an explicitly named, open SketchUp model."""
import argparse
import asyncio
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import sys
from time import monotonic
from uuid import uuid4
from xml.etree import ElementTree
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "server" / "src"))
from sketchup_mcp.bridge import BridgeClient  # noqa: E402


def verify_installed(package):
    plugins = Path(os.environ["APPDATA"]) / "SketchUp/SketchUp 2027/SketchUp/Plugins"
    with ZipFile(package) as archive:
        assert not archive.testzip()
        version = re.search(rb"VERSION\s*=\s*'(\d+\.\d+\.\d+)'", archive.read("ecodraft.rb"))
        assert version
        for name in archive.namelist():
            path = plugins / name
            assert path.read_bytes() == archive.read(name), name
        return len(archive.namelist()), version.group(1).decode("ascii")


async def main(args):
    bridge = BridgeClient(timeout=10.0)
    model = await bridge.call("get_model_info", {})
    title = model["title"]
    assert title.casefold() == args.expect_model.casefold(), f"Model aktif {title!r} berbeda dari target {args.expect_model!r}."
    mid = model["model_id"]
    assert not model.get("editing_group"), "Tutup grup yang sedang diedit atau uji melalui Pilihan."
    args.output.mkdir(parents=True, exist_ok=True)
    package_count, version = verify_installed(args.rbz)
    reload = await bridge.call("reload_ecosystem_plugins", {"model_id": mid, "plugin_ids": ["ecodraft"]})
    assert reload["results"][0]["status"] == "reloaded", reload
    roster = await bridge.call("list_ecosystem_plugins", {"model_id": mid})
    eco = [plugin for plugin in roster["plugins"] if plugin["id"] == "ecodraft"]
    assert len(eco) == 1 and eco[0]["version"] == version, eco

    async def tool(name, inputs):
        response = await bridge.call("call_plugin_tool", {
            "model_id": mid, "plugin_id": "ecodraft", "tool_name": name, "arguments": inputs,
        })
        assert response["result"]["ok"], response
        return response["result"]

    async def poll(job_id):
        deadline = monotonic() + 95
        while monotonic() < deadline:
            info = await tool("draft_job_status", {"job_id": job_id})
            if info["state"] not in ("running", "cancelling"):
                assert info["state"] == "succeeded", info
                return info["result"]
            await asyncio.sleep(0.2)
        raise RuntimeError("Job EcoDraft melewati batas 95 detik.")

    caps = await tool("backend_status", {})
    assert caps["available"] is True and caps["schema_version"] == 1, caps
    job = await tool("measure_bounds_start", {"points_mm": [[10, -2, 4], [30, 10, 24]]})
    bounds = await poll(job["job_id"])
    assert bounds["size_mm"] == [20, 12, 20], bounds
    job = await tool("draft_start", {"scope": "model", "options": {"paper": "A3", "sheets": 3}})
    document = await poll(job["job_id"])
    assert len(document["sheets"]) >= 3, document
    assert all(sheet["width"] == 420 and sheet["height"] == 297 for sheet in document["sheets"][:3])
    async def export(fmt, **options):
        opts = {"format": fmt, "sheet": 0, **options}
        job = await tool("draft_export_start", {"file_name": f"{title}-{uuid4().hex[:7]}", "options": opts})
        result = await poll(job["job_id"])
        source = Path(result["path"]).resolve()
        expected = (Path(os.environ["LOCALAPPDATA"]) / "EcoDraft/Exports").resolve()
        assert source.parent == expected and source.suffix == "." + fmt and source.stat().st_size == result["bytes"], result
        return source

    artifacts = []
    for fmt in ("pdf", "dxf", "svg", "png"):
        source = await export(fmt, **({"space": "model"} if fmt == "dxf" else {}))
        data = source.read_bytes()
        if fmt == "pdf":
            assert data.startswith(b"%PDF-"), source
        elif fmt == "dxf":
            assert b"$INSUNITS" in data and b"ENTITIES" in data and b"EOF" in data, source
        elif fmt == "svg":
            assert b'width="420mm"' in data and b"<path" in data, source
        elif fmt == "png":
            assert data.startswith(bytes.fromhex("89504e470d0a1a0a")), source
        dest = args.output / ("papan-live." + fmt)
        shutil.copy2(source, dest)
        artifacts.append({"format": fmt, "bytes": len(data), "name": dest.name, "sha256": hashlib.sha256(data).hexdigest()})
    render_checks = {}
    for mode in ("vector", "shaded", "hybrid"):
        job = await tool("draft_start", {"scope": "model", "options": {
            "paper": "A3", "sheets": 1, "profile": "color",
            "views": [{"kind": "iso", "render": mode}],
        }})
        rendered = await poll(job["job_id"])
        assert rendered["sheets"][0]["width"] == 420, rendered
        source = await export("svg", profile="color")
        paths = ElementTree.parse(source).findall(".//{http://www.w3.org/2000/svg}path")
        fills = [path.attrib["fill"] for path in paths if path.get("fill") not in (None, "none")]
        assert bool(fills) == (mode != "vector"), (mode, fills)
        render_checks[mode] = {
            "filled_paths": len(fills), "stroked_paths": sum(path.get("stroke") is not None for path in paths),
            "colors": sorted(set(fills)),
        }
        shutil.copy2(source, args.output / f"live-{mode}.svg")
    assert render_checks["hybrid"]["stroked_paths"] > render_checks["shaded"]["stroked_paths"], render_checks
    assert render_checks["hybrid"]["colors"] == render_checks["shaded"]["colors"], render_checks

    panel = await bridge.call("open_plugin_panel", {"model_id": mid, "plugin_id": "ecodraft"})
    assert panel["opened"], panel
    after = await bridge.call("get_model_info", {})
    assert after["model_id"] == mid and after["read_only"] == model["read_only"], after
    result = {
        "status": "pass", "model": title, "sketchup": model["sketchup_version"],
        "package_sha256": hashlib.sha256(args.rbz.read_bytes()).hexdigest(), "installed_members": package_count,
        "plugin": eco[0]["version"], "worker": caps, "bounds_mm": bounds["size_mm"],
        "sheets": document["sheets"], "warnings": document["warnings"], "files": artifacts,
        "render_modes": render_checks, "panel_opened": panel["opened"],
    }
    (args.output / "live-result.json").write_text(json.dumps(result, indent=2, ensure_ascii=False)+"\n", encoding="utf-8")
    print(json.dumps({key: value for key, value in result.items() if key != "sheets"} | {"sheet_count": len(result["sheets"])}, ensure_ascii=False))


if __name__ == "__main__":
    cli = argparse.ArgumentParser()
    cli.add_argument("--expect-model", required=True)
    cli.add_argument("--rbz", type=Path, required=True)
    cli.add_argument("--output", type=Path, required=True)
    asyncio.run(main(cli.parse_args()))
