"""Exercise the release executable and inspect G-code from synthetic audit fixtures."""

import argparse
import json
import math
import re
import subprocess
import time
from pathlib import Path


def panel(name, width, height, qty=1):
    return {
        "id": name,
        "name": name,
        "qty": qty,
        "thickness_mm": 18,
        "grain": "x",
        "outline": [[0, 0], [width, 0], [width, height], [0, height]],
    }


def run(backend, directory, name, parts, **settings):
    directory = directory / name
    directory.mkdir(parents=True, exist_ok=True)
    request = directory / "request.json"
    response = directory / "response.json"
    request.write_text(json.dumps({
        "schema_version": 1,
        "job_id": "a" * 32,
        "command": {"operation": "generate_cam", "parts": parts, **settings},
    }), encoding="utf-8")
    start = time.perf_counter()
    subprocess.run([str(backend), str(request), str(response)], check=True, timeout=90)
    elapsed = time.perf_counter() - start
    output = json.loads(response.read_bytes())
    result = output.get("result")
    if output["state"] == "failed":
        return output
    assert not result["unplaced"], (name, result["unplaced"])
    errors = [item for item in result["safety_checks"] if item["level"] == "error"]
    assert not errors, (name, errors)
    files = result["gcode_files"]
    assert files and len({entry["filename_hint"] for entry in files}) == len(files), name
    assert len({op["id"] for op in result["toolpaths"]}) == len(result["toolpaths"]), name
    assert result["summary"]["total_segments"] == sum(
        len(item["segments"]) for item in result["toolpaths"]
    )
    for entry in files:
        assert entry["line_count"] == len(entry["content"].splitlines())
        check_gcode(entry["content"], settings.get("ops_25d", {}).get("safe_z_mm", 5))
        check_motion(entry, result["toolpaths"])
        (directory / entry["filename_hint"]).write_bytes(entry["content"].encode("ascii"))
    print(f"{name}: {len(result['sheets'])} sheets, {len(files)} programs, "
          f"{result['summary']['total_segments']} segments, {elapsed:.3f} s, "
          f"response {response.stat().st_size:,} bytes")
    return result


def check_motion(entry, toolpaths):
    """Compare every coordinate-changing move after initial XY positioning."""
    index = int(re.search(r"\(Sheet (\d+) ", entry["content"])[1])-1
    expected = iter(s for p in toolpaths if p["sheet_index"]==index and p["side"]==entry["side"]
                    for s in p["segments"])
    position = {}
    for raw in entry["content"].splitlines():
        words = re.sub(r"^N\d+ ", "", raw).split()
        if "M6" in words or words[0] == "M0":
            position.clear()
            continue
        if words[0] not in ("G0","G1"):
            continue
        motion = {w[0]:float(w[1:]) for w in words[1:]}
        target = {**position,**{k:v for k,v in motion.items() if k in "XYZ"}}
        if len(position)==3 and position!=target:
            seg = next(expected,None)
            assert seg is not None,raw
            assert seg["from"]==[position[k] for k in "XYZ"], (raw,seg,position)
            assert seg["to"]==[target[k] for k in "XYZ"], (raw,seg,target)
            assert (seg["move_kind"]=="rapid")== (words[0]=="G0"), (raw,seg)
            if words[0]=="G1":
                assert abs(motion["F"]-seg["feed_mm_min"])<=0.00051, (raw,seg)
        position=target
    assert next(expected,None) is None,entry["filename_hint"]


def check_gcode(program, safe_z):
    pos = {}
    spindle = False
    exact_path = False
    work_offset_reset = False
    for index, raw in enumerate(program.splitlines(), 1):
        assert raw.isascii() and len(raw) <= 78
        assert not any(char in raw for char in "?!~")
        marker = re.match(r"N(\d+) ", raw)
        assert not marker or int(marker[1]) == index <= 99_999
        line = re.sub(r"^N\d+ ", "", raw)
        if line.startswith("("):
            assert line.count("(") == line.count(")") == 1
            restart = re.match(r"\(RESTART NAVIGATION ONLY [NL](\d+) ", line)
            assert not restart or int(restart[1]) == index + 1
            continue
        words = line.split()
        if "G61" in words:
            exact_path = True
        if "G64" in words:
            exact_path = False
        if words[0] == "G92.1":
            work_offset_reset = True
        if words[0] == "M3":
            assert pos.get("Z", -math.inf) >= safe_z
            assert float(words[1][1:]) > 0
            spindle = True
        elif words[0] in {"M5", "M30"}:
            spindle = False
        elif "M6" in words or words[0] == "M0":
            assert pos.get("Z", -math.inf) >= safe_z
            pos.clear()
        elif words[0] in {"G0", "G1"}:
            destination = {word[0]: float(word[1:]) for word in words[1:]}
            assert all(math.isfinite(value) for value in destination.values())
            if words[0] == "G0":
                assert exact_path and work_offset_reset
                if "Z" in destination:
                    assert len(destination) == 1
                    assert "Z" not in pos or destination["Z"] > pos["Z"]
                else:
                    assert pos.get("Z", -math.inf) >= safe_z
                    assert any(pos.get(axis) != value for axis, value in destination.items())
            else:
                assert spindle and destination["F"] > 0
            pos.update(destination)


def profile_points(result, piece_id):
    return [
        point
        for operation in result["toolpaths"]
        if operation["operation"] == "profile_outside" and piece_id in operation["id"]
        for segment in operation["segments"]
        for point in (segment["from"], segment["to"])
        if point[2] < 0
    ]


def bounds_gap(first, second, axis):
    a = [point[axis] for point in first]
    b = [point[axis] for point in second]
    return max(min(a) - max(b), min(b) - max(a))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--backend", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    backend = args.backend.resolve(strict=True)
    output = args.output
    a, b = panel("Triangle-A", 300, 174), panel("Triangle-B", 300, 174)
    a["outline"] = b["outline"] = [[0, 0], [300, 0], [0, 173.205]]
    result = run(backend, output, "T1-acute", [a, b], sheet={
        "width_mm": 1220, "length_mm": 2440, "gap_mm": 8, "border_margin_mm": 10,
    })
    assert len(result["sheets"]) == 1
    first, second = (profile_points(result, name) for name in (a["id"], b["id"]))
    assert max(bounds_gap(first, second, axis) for axis in (0, 1)) >= 6.5
    assert all(3 <= x <= 1217 and 3 <= y <= 2437 for x, y, _ in first + second)

    rectangular = panel("Panel", 300, 200)
    offset_panel = {**rectangular, "outline": [[100, 200], [400, 200], [400, 400], [100, 400]],
                    "pockets": [{"points": [[140, 240], [230, 240], [230, 300], [140, 300]],
                                 "depth_mm": 6, "side": "top", "kind": "pocket"}]}
    result = run(backend, output, "T2-relief-origin", [offset_panel],
                 corner_relief={"mode": "dogbone", "tool_diameter_mm": 6})
    piece = result["sheets"][0]["pieces"][0]
    pocket = piece["pockets"][0]["points"]
    assert len(pocket) > 4
    assert abs(min(p[0] for p in pocket) - (piece["x_mm"] + 40)) < 2
    assert result["toolpaths"][0]["operation"] == "pocket"

    result = run(backend, output, "T3-ramp-cleanup", [rectangular])
    profile, = result["toolpaths"]
    last_ramp = [seg for seg in profile["segments"] if seg["move_kind"] == "ramp"][-1]
    x, y, _ = last_ramp["from"]
    end = last_ramp["to"]
    assert any(seg["from"] == [x, y, end[2]] and seg["to"] == end
               and seg["move_kind"] == "cut" for seg in profile["segments"])

    large = panel("Large", 1000, 1000, 4)
    large["drills"] = [{"center": [500, 500], "diameter_mm": 8, "depth_mm": 10, "side": "top"}]
    four = run(backend, output, "T4-multisheet", [large])
    assert len(four["sheets"]) == len(four["gcode_files"]) == 2
    assert all(f"_lembar{i}" in item["filename_hint"]
               for i, item in enumerate(four["gcode_files"], 1))
    assert sum(op["operation"] == "drill" for op in four["toolpaths"]) == 4

    two_sided = {**rectangular, "through_holes": [[[50, 50], [75, 50], [75, 75], [50, 75]]]}
    result = run(backend, output, "T5-flip-and-release", [two_sided], double_sided={
        "enabled": True, "flip_axis": "Y", "pin_diameter_mm": 5.0,
    })
    assert [entry["side"] for entry in result["gcode_files"]] == ["top", "bottom"]
    assert all(abs(pin["top_xy_mm"][1] - 1220) < 1e-6 for pin in result["registration_pins"])
    assert [op["side"] for op in result["toolpaths"] if op["operation"] == "profile_inside"] == ["top"]
    assert result["toolpaths"][-1]["side"] == "bottom"
    assert result["toolpaths"][-1]["operation"] == "profile_outside"

    thin = {**two_sided, "thickness_mm": 12}
    result = run(backend, output, "T5-thin-stock", [thin], double_sided={
        "enabled": True, "flip_axis": "Y", "pin_diameter_mm": 5.0,
    })
    assert len(result["gcode_files"]) == 2
    assert all(pin["depth_mm"] == 14.0 for pin in result["registration_pins"])

    curved = panel("Curved", 200, 160)
    curved["outline"] = [[100 + 100 * math.cos(angle), 80 + 80 * math.sin(angle)]
                         for angle in (i * math.tau / 32 for i in range(32))]
    result = run(backend, output, "T6-overcut", [curved], ops_25d={"overcut_mm": 1.0})
    assert result["summary"]["min_z_mm"] == -19.0

    for name, extension in [("Mach3", ".tap"), ("LinuxCNC", ".ngc")]:
        result = run(backend, output, f"T7-{name}", [rectangular], machine=name)
        gcode, = result["gcode_files"]
        assert gcode["filename_hint"].endswith(extension)
        assert "G43 H" in gcode["content"] and "G54" in gcode["content"]

    result = run(backend, output, "T8-invalid-quantity", [panel("Invalid", 300, 200, 0)])
    assert result["error"]["code"] == "invalid_parameter"
    print("T8-invalid-quantity: rejected before generating any G-code")

    tool = {
        "id": "endmill_6", "number": 2, "name": "Endmill 6", "tool_type": "end_mill",
        "diameter_mm": 6, "pass_depth_mm": 3, "feed_rate_mm_min": 1400,
        "plunge_rate_mm_min": 450, "spindle_rpm": 15000,
    }
    for field, value in [("pass_depth_mm", 1000), ("feed_rate_mm_min", 10_000_000),
                         ("plunge_rate_mm_min", 8000)]:
        attempt = run(backend, output, f"T8-{field}", [rectangular], tools=[{**tool, field: value}])
        assert attempt["error"]["code"] == "unsafe_tool_cut_parameters"
    print("T8-tool-parameters: excessive cut depth, feed and plunge rejected")

    result = run(backend, output, "T9-100-parts", [panel("Cabinet", 400, 470, 100)])
    assert len(result["sheets"]) == len(result["gcode_files"]) == 10
    assert result["summary"]["total_parts"] == 100

    surface = panel("Relief", 280, 280)
    grid = [[[x * 4, y * 4, -4 * math.sin(math.pi * x / 70) * math.sin(math.pi * y / 70)]
             for x in range(71)] for y in range(71)]
    surface["surface_triangles"] = [
        triangle
        for y in range(70)
        for x in range(70)
        for triangle in (
            [grid[y][x], grid[y][x + 1], grid[y + 1][x]],
            [grid[y][x + 1], grid[y + 1][x + 1], grid[y + 1][x]],
        )
    ]
    result = run(backend, output, "T10-9800-triangles", [surface], surface_3d={"enabled": True})
    ops = [op["operation"] for op in result["toolpaths"]]
    assert ops == ["surface_3d_roughing", "surface_3d_finishing", "profile_outside"]


if __name__ == "__main__":
    main()
