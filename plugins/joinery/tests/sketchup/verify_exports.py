"""Read SketchUp QA exports with an independent DXF parser and BOM schema."""

import argparse
import json
import math
from pathlib import Path

import ezdxf
import jsonschema


def read_drawing(path):
    document = ezdxf.readfile(path)
    audit = document.audit()
    assert not audit.errors and not audit.fixes, f"{path.name}: DXF audit reported repairs or errors"
    assert document.units == ezdxf.units.MM, f"{path.name}: expected millimetres"
    model = document.modelspace()
    outlines = [item for item in model if item.dxf.layer.startswith("CUT_OUTSIDE_Z")]
    assert outlines and all(item.dxftype() == "LWPOLYLINE" and item.closed for item in outlines), path
    return model, len(outlines)


def pocket_dimensions(model, layer):
    matches = [item for item in model if item.dxf.layer == layer]
    assert len(matches) == 1 and matches[0].dxftype() == "LWPOLYLINE" and matches[0].closed, layer
    coordinates = matches[0].get_points("xy")
    return sorted(round(max(values) - min(values), 4) for values in zip(*coordinates))


def verify_reopen(directory, schema):
    drawing, outlines = read_drawing(directory / "reopened-joinery.dxf")
    pocket = pocket_dimensions(drawing, "POCKET_MORTISE_Z18")
    assert outlines == 2 and pocket == [10.0, 25.0], (outlines, pocket)
    report = json.loads((directory / "bom-report.json").read_text(encoding="utf-8"))
    jsonschema.validate(report, json.loads(schema.read_text(encoding="utf-8")))
    rail = next(part for part in report["joinery_parts"] if part["name"] == "Rel")
    net = round(rail["net_shoulder_length_mm"], 4)
    gross = round(rail["gross_length_mm"], 4)
    assert (net, gross) == (300.0, 318.0), rail
    return {"outlines": outlines, "mortise_mm": pocket, "mortise_depth_mm": 18, "bom_schema": "v1", "rail_mm": [net, gross]}


def verify_catalog(directory):
    dado, _ = read_drawing(directory / "through-dado.dxf")
    pocket = pocket_dimensions(dado, "POCKET_DADO_Z6")
    assert pocket == [18.0, 250.0], pocket
    drilled, _ = read_drawing(directory / "dowel-array.dxf")
    details = {}
    for depth in (14, 17):
        layer = f"DRILL_D8_Z{depth}"
        holes = [item for item in drilled if item.dxf.layer == layer]
        assert len(holes) == 2 and all(item.dxftype() == "CIRCLE" for item in holes), layer
        spacing = math.dist(*(tuple(hole.dxf.center) for hole in holes))
        assert all(math.isclose(hole.dxf.radius, 4.0, abs_tol=1e-6) for hole in holes), layer
        assert math.isclose(spacing, 24.0, abs_tol=1e-6), spacing
        details[layer] = {"count": len(holes), "diameter_mm": 8, "spacing_mm": round(spacing, 4)}
    return {"dado_mm": pocket, "dado_depth_mm": 6, "holes": details}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--reopen", required=True, type=Path)
    parser.add_argument("--catalog", type=Path)
    parser.add_argument("--bom-schema", required=True, type=Path)
    options = parser.parse_args()
    result = {"parser": f"ezdxf {ezdxf.__version__}", "unit": "mm", "status": "passed"}
    result["reopen"] = verify_reopen(options.reopen, options.bom_schema)
    if options.catalog:
        result["catalog"] = verify_catalog(options.catalog)
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
