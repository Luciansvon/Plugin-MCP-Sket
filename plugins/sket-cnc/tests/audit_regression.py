"""Check synthetic audit reproductions on the actual packaged worker."""

import argparse
import hashlib
import json
import math
import subprocess
import sys
import time
from itertools import pairwise
from pathlib import Path

from production_smoke import check_gcode, check_motion, panel


def rectangle(x, y, width, height):
    return [[x, y], [x + width, y], [x + width, y + height], [x, y + height]]


def relief(width, z=-1.433):
    part = panel("ridge", width, 20)
    middle = width / 2
    profile = [(0, z), (middle - 2, 0), (middle + 2, 0), (width, z)]
    triangles = []
    for (x, h), (u, k) in pairwise(profile):
        a, b, c, d = [x, 0, h], [u, 0, k], [u, 20, k], [x, 20, h]
        triangles.extend([[a, b, c], [c, d, a]])
    return {**part, "surface_triangles": triangles}


def measured_run(command):
    # PeakWorkingSetSize remains available until the Windows process handle closes.
    with subprocess.Popen(command) as process:
        try:
            status = process.wait(timeout=90)
        except subprocess.TimeoutExpired:
            process.kill()
            raise
        if status:
            raise subprocess.CalledProcessError(status, command)
        if sys.platform == "win32":
            import ctypes as ct

            class Counters(ct.Structure):
                _fields_ = [
                    ("size", ct.c_uint32),
                    ("faults", ct.c_uint32),
                    ("peak", ct.c_size_t),
                    ("other", ct.c_size_t * 9),
                ]

            counters = Counters()
            counters.size = ct.sizeof(counters)
            if not ct.windll.psapi.GetProcessMemoryInfo(
                ct.c_void_p(int(process._handle)),
                ct.byref(counters),
                ct.sizeof(counters),
            ):
                raise ct.WinError()
            return counters.peak
        return None


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--backend", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    worker = args.backend.resolve(strict=True)
    folder = args.output
    folder.mkdir(parents=True, exist_ok=True)
    evidence = {
        "worker_sha256": hashlib.sha256(worker.read_bytes()).hexdigest(),
        "synthetic": True,
        "runs": {},
    }

    def case(key, parts, reject=None, **settings):
        path = folder / key
        path.mkdir(exist_ok=True)
        request = path / "request.json"
        request.write_text(
            json.dumps(
                {
                    "schema_version": 1,
                    "job_id": "b" * 32,
                    "command": {
                        "operation": "generate_cam",
                        "parts": parts,
                        **settings,
                    },
                }
            ),
            encoding="utf8",
        )
        metrics = []
        for run in range(2):
            response = path / f"result-{run}.json"
            start = time.perf_counter()
            peak = measured_run([worker, request, response])
            raw = response.read_bytes()
            metrics.append(
                {
                    "seconds": round(time.perf_counter() - start, 3),
                    "bytes": len(raw),
                    "peak_working_set": peak,
                    "sha256": hashlib.sha256(raw).hexdigest(),
                }
            )
        assert metrics[0]["sha256"] == metrics[1]["sha256"], key
        data = json.loads(raw)
        result = data.get("result", {})
        errors = [
            c["code"] for c in result.get("safety_checks", []) if c["level"] == "error"
        ]
        if data.get("error"):
            errors.append(data["error"]["code"])
        programs = result.get("gcode_files", [])
        if reject:
            assert reject in errors and not programs, (key, errors)
        else:
            assert not errors and programs and not result["unplaced"], (key, errors)
        for program in programs:
            check_motion(program, result["toolpaths"])
        evidence["runs"][key] = {
            "metrics": metrics,
            "blocked": errors,
            "programs": len(programs),
            "segments": result.get("summary", {}).get("total_segments", 0),
        }
        print(key, errors or "generated", flush=True)
        return result

    part = panel("L", 100, 230)
    part["outline"] = [[0, 0], [100, 0], [100, 80], [2, 80], [2, 230], [0, 230]]
    case(
        "S200-01",
        [part],
        "invalid_geometry",
        corner_relief={"mode": "t_bone", "tool_diameter_mm": 6},
    )
    part = panel("C", 260, 260)
    part["pockets"] = [
        {
            "points": [
                [20, 20],
                [220, 20],
                [220, 50],
                [60, 50],
                [60, 190],
                [220, 190],
                [220, 220],
                [20, 220],
            ],
            "depth_mm": 6,
        }
    ]
    r = case("S200-02", [part])
    piece = r["sheets"][0]["pieces"][0]
    for s in cuts(r, "pocket"):
        for i in range(101):
            x, y = [
                s["from"][k] + (s["to"][k] - s["from"][k]) * i / 100 for k in (0, 1)
            ]
            x -= piece["x_mm"]
            y -= piece["y_mm"]
            assert min(x - 20, 220 - x, y - 20, 220 - y) >= 2.98
            assert math.hypot(max(0, 60 - x), max(0, 50 - y, y - 190)) >= 2.98
    r = case(
        "S200-03", [panel("a", 180, 150), dict(panel("b", 180, 150), thickness_mm=12)]
    )
    assert len(r["sheets"]) == len(r["gcode_files"]) == 2
    for width in [500, 1200]:
        r = case(f"S200-04-{width}", [relief(width)], surface_3d={"enabled": True})
        x = r["sheets"][0]["pieces"][0]["x_mm"] + width / 2
        heights = []
        for s in cuts(r, "surface_3d_finishing"):
            a, b = s["from"], s["to"]
            if min(a[0], b[0]) <= x <= max(a[0], b[0]) and a[0] != b[0]:
                heights.append(a[2] + (x - a[0]) * (b[2] - a[2]) / (b[0] - a[0]))
        assert heights and min(heights) >= -0.05, heights[:3]
        evidence["runs"][f"S200-04-{width}"]["min_ridge_z"] = min(heights)
    part = panel("O", 250, 250)
    part["v_carve_contours"] = [
        rectangle(25, 25, 200, 200),
        rectangle(75, 75, 100, 100),
    ]
    case(
        "S200-05",
        [part],
        "invalid_vbit_tool",
        v_carve={"enabled": True, "tool_id": "endmill_6"},
    )
    hole = dict(
        panel("hole", 80, 80),
        drills=[{"center": [40, 40], "diameter_mm": 120, "depth_mm": 8}],
    )
    case("S200-06", [hole], "drill_out_of_part_bounds", sheet={"border_margin_mm": 80})
    for kind in ["dogbone", "t_bone"]:
        square = dict(
            panel("square", 250, 250),
            pockets=[{"points": rectangle(25, 25, 200, 200), "depth_mm": 6}],
        )
        r = case(
            f"S500-27-{kind}",
            [square],
            corner_relief={"mode": kind, "tool_diameter_mm": 6},
        )
        piece = r["sheets"][0]["pieces"][0]
        lines = [s for s in cuts(r, "pocket") if s["to"][2] == s["from"][2] == -6]
        # Independent point-to-segment mask on a 2 mm lattice within the wall.
        for y in range(28, 223, 2):
            for x in range(28, 223, 2):
                assert any(
                    distance(x + piece["x_mm"], y + piece["y_mm"], s) <= 3.02
                    for s in lines
                ), (kind, x, y)
    r = case(
        "S500-28",
        [dict(relief(150), qty=2)],
        surface_3d={"enabled": True, "roughing_tool_id": "surfacing_25"},
    )
    assert r["effective_sheet"]["gap_mm"] >= 25
    broken = relief(150)
    broken["surface_triangles"][0][0][2] = 8
    case("S500-29", [broken], "invalid_parameter", surface_3d={"enabled": True})
    r = case(
        "S1000-76",
        [part],
        v_carve={"enabled": True, "tool_id": "vbit_90_12", "flat_depth_mm": 4},
    )
    piece = r["sheets"][0]["pieces"][0]
    paths = list(cuts(r, "v_carve"))
    assert paths
    for s in paths:
        a, b = s["from"], s["to"]
        x0, x1 = sorted([a[0] - piece["x_mm"], b[0] - piece["x_mm"]])
        y = a[1] - piece["y_mm"]
        assert (
            math.hypot(max(0, 75 - x1, x0 - 175), max(0, 75 - y, y - 175))
            >= -a[2] - 0.001
        )
    for axis in ["X", "Y"]:
        two = panel("two", 300, 200)
        two["pockets"] = [
            {"points": rectangle(35, 45, 50, 50), "depth_mm": depth, "side": side}
            for depth, side in [(12, "top"), (10, "bottom")]
        ]
        case(
            f"blind-{axis}",
            [two],
            "opposing_blind_cuts",
            double_sided={"enabled": True, "flip_axis": axis, "pin_diameter_mm": 5},
        )
    pins_part = panel("pins", 300, 200)
    pins_part["pockets"] = [
        {"points": rectangle(30, 30, 40, 40), "depth_mm": 5, "side": "bottom"}
    ]
    missing = case(
        "missing-pin-tool",
        [pins_part],
        "pin_tool_unavailable",
        double_sided={"enabled": True, "pin_diameter_mm": 6},
    )
    assert "drill_5" in missing["review"]["pin_drills"]
    assert "endmill_6" not in missing["review"]["pin_drills"]
    hook = dict(panel("hook",20,48),thickness_mm=9,
        outline=[[8,48],[20,35],[16,35],[16,0],[4,0],[4,35],[0,35],[0,48]])
    normal = panel("normal",200,100)
    blocked = case("review-tabs",[hook,normal],"profile_path_unavailable")
    options = blocked["review"]["tab_options"]
    assert options.keys() == {"hook"} and 2 <= options["hook"] < 4, options
    case("review-tabs-applied",[hook,normal],ops_25d={"part_tab_counts":options})
    for key,n in [("unknown",3),("hook",0),("hook",1),("hook",4)]:
        case(f"review-invalid-{key}-{n}",[hook],"invalid_parameter",ops_25d={"part_tab_counts":{key:n}})
    # Reconstructions only. These never use or overwrite production files.
    flip = {"enabled": True, "pin_diameter_mm": 5, "flip_axis": "x"}
    case("J1-HPL", [panel("cabinet", 500, 700, 6)], material="plywood_hpl")
    seat = panel("chair", 440, 440, 2)
    seat["drills"] = [
        {"center": [30, 40], "diameter_mm": 5, "depth_mm": 7, "side": "bottom"}
    ]
    chair = case("J2-chair", [seat], double_sided=flip)
    assert "S1_BOTTOM_DRILL" in chair["dxf_content"]
    case(
        "J3-acrylic",
        [dict(panel("sign", 250, 190, 3), thickness_mm=8)],
        material="acrylic",
    )
    case("J4-mdf", [panel("rack", 300, 900, 8)], material="mdf")
    jig = panel("jig", 250, 220)
    jig["pockets"] = [
        {"points": rectangle(k, k, 200 - 2 * k, 200 - 2 * k), "depth_mm": z}
        for k, z in [(12, 4), (32, 8), (52, 12)]
    ]
    case("J5-jig", [jig])
    case(
        "kitchen",
        [panel("tall", 600, 1900, 2), panel("short", 400, 600, 5)],
        material="plywood_hpl",
    )
    guitar = panel("body", 440, 600)
    guitar["pockets"] = [{"points": rectangle(120, 110, 90, 130), "depth_mm": 12}]
    case("guitar", [guitar], material="hardwood", double_sided=flip)
    frame = panel("frame", 560, 440)
    frame["through_holes"] = [rectangle(80, 80, 400, 280)]
    frame["v_carve_contours"] = [rectangle(25, 25, 510, 25)]
    case(
        "frame",
        [frame],
        v_carve={"enabled": True, "tool_id": "vbit_90_12", "flat_depth_mm": 2},
    )
    rib = panel("rib", 450, 100, 8)
    rib["outline"] = [
        [0, 0],
        [450, 0],
        [450, 100],
        [240, 100],
        [240, 55],
        [220, 55],
        [220, 100],
        [0, 100],
    ]
    case("waffle", [rib])
    case("200-parts", [panel("small", 100, 120, 200)])
    large = case(
        "mach3-100k",
        [panel("mach", 70, 75, 330)],
        machine="mach3",
        sheet={"width_mm": 2000, "length_mm": 3000},
    )
    program = large["gcode_files"][0]
    assert program["line_count"] > 100_000, program["line_count"]
    check_gcode(program["content"], 5)
    evidence["mach3_line_count"] = program["line_count"]
    (folder / "evidence.json").write_text(
        json.dumps(evidence, indent=2), encoding="utf8"
    )
    print("AUDIT_REGRESSION_OK", len(evidence["runs"]))


def cuts(result, op):
    return (
        s
        for p in result["toolpaths"]
        if p["operation"] == op
        for s in p["segments"]
        if s["move_kind"] == "cut"
    )


def distance(x, y, s):
    a, b = s["from"], s["to"]
    dx, dy = b[0] - a[0], b[1] - a[1]
    t = max(
        0, min(1, ((x - a[0]) * dx + (y - a[1]) * dy) / max(1e-12, dx * dx + dy * dy))
    )
    return math.hypot(x - a[0] - t * dx, y - a[1] - t * dy)


if __name__ == "__main__":
    main()
