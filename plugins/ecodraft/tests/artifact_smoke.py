
"""Run the packaged EcoDraft worker and inspect CAD files independently."""
import argparse
import json
from math import dist, isclose
from pathlib import Path
import struct
import subprocess
from tempfile import TemporaryDirectory
from uuid import uuid4
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
WORKER = ROOT / "native/backend/target/x86_64-pc-windows-msvc/release/sketchup_plugin_backend.exe"


def fixture():
    front = [[0, 0, 18], [600, 0, 18], [600, 300, 18], [0, 300, 18]]
    bottom = [[p[0], p[1], 0] for p in front]
    model = {
        "model_key": "fixture:panel",
        "name": "Panel meja kerja",
        "segments": [],
        "curves": [
            {"id": "bore", "part": "1", "center": [105, 82, 19], "u": [20, 0, 0], "v": [0, 20, 0], "start": 0, "sweep": 6.283185307179586},
            {"id": "r30", "part": "1", "center": [504, 204, 19], "u": [-30, 0, 0], "v": [0, 30, 0], "start": 0, "sweep": 1.5707963267948966},
        ],
        "triangles": [],
        "parts": [
            {"id": "1", "label": "Panel samping", "material": "Multipleks", "grain": "x", "dimensions": [600, 300, 18], "count": 2, "joints": ["bore"]},
            {"id": "2", "label": "Penopang", "material": "Kayu solid", "dimensions": [300, 55, 18], "count": 1},
        ],
        "joints": [{"id": "bore", "part": "1", "origin": [105, 82, 19], "diameter": 40}],
        "plane": [0, -1, 0, 150],
    }
    rectangles = [front, list(reversed(bottom))]
    for i in range(4):
        j = (i + 1) % 4
        rectangles.append([bottom[i], bottom[j], front[j], front[i]])
    for triangle in rectangles:
        for p, q, r in ((triangle[0], triangle[1], triangle[2]), (triangle[0], triangle[2], triangle[3])):
            model["triangles"].append({"part": "1", "points": [p, q, r], "color": [217, 198, 163]})
    edges = [(front[i], front[(i + 1) % 4]) for i in range(4)]
    edges += [(bottom[i], bottom[(i + 1) % 4]) for i in range(4)]
    edges += [(bottom[i], front[i]) for i in range(4)]
    model["segments"] += [{"id": str(i + 1), "part": "1", "a": a, "b": b} for i, (a, b) in enumerate(edges)]
    return model


def job(worker, command):
    with TemporaryDirectory(prefix="ecodraft-worker-") as directory:
        workspace = Path(directory)
        request = workspace / "request.json"
        response = workspace / "response.json"
        job_id = uuid4().hex
        request.write_text(
            json.dumps({"schema_version": 1, "job_id": job_id, "command": command}),
            encoding="utf-8",
        )
        subprocess.run([worker, request, response], check=True, timeout=70, capture_output=True)
        payload = json.loads(response.read_text(encoding="utf-8"))
        assert payload["job_id"] == job_id and payload["state"] == "succeeded", payload
        artifact = workspace / "artifact.bin"
        return payload["result"], artifact.read_bytes() if artifact.is_file() else None


def check_dxf(data):
    parts = data.decode("utf-8").splitlines()
    pairs = list(zip(parts[::2], parts[1::2], strict=True))
    assert ("9", "$INSUNITS") in pairs
    assert pairs[pairs.index(("9", "$INSUNITS")) + 1] == ("70", "4")
    assert ("0", "ARC") in pairs and ("0", "CIRCLE") in pairs
    assert ("40", "20.0000000") in pairs and ("40", "30.0000000") in pairs
    assert ("11", "600.0000000") in pairs or ("10", "600.0000000") in pairs
    assert ("0", "EOF") == pairs[-1]
    layer = pairs.index(("2", "99_DEFPOINTS"))
    assert ("290", "0") in pairs[layer:layer + 8]
    assert ("8", "99_DEFPOINTS") not in pairs


def check_pdf(path):
    from pypdf import PdfReader
    reader = PdfReader(path)
    assert len(reader.pages) == 3
    first = reader.pages[0]
    factor = 25.4 / 72
    assert abs(float(first.mediabox.width) * factor - 420) < 0.01
    assert abs(float(first.mediabox.height) * factor - 297) < 0.01
    assert "Panel meja kerja" in first.extract_text()
    assert "Daftar potong" in reader.pages[2].extract_text()
    lengths = []
    start = None
    for values, op in first.get_contents().operations:
        if op == b"m":
            start = list(map(float, values))
        elif op == b"l" and start:
            end = list(map(float, values))
            if abs(start[1] - end[1]) < 0.001:
                lengths.append(abs(start[0] - end[0]) * factor)
            start = end
    assert any(abs(mm - 30) <= .01 for mm in lengths), sorted(lengths)[-30:]


def check_png(data):
    assert data[:8] == bytes.fromhex("89504e470d0a1a0a")
    width, height = struct.unpack_from(">II", data, 16)
    assert (width, height) == (round(420 * 300 / 25.4), round(297 * 300 / 25.4))
    length = data.index(b"pHYs") + 4
    assert struct.unpack_from(">IIB", data, length) == (11811, 11811, 1)


def run(worker, output, dimension_document=None):
    output.mkdir(parents=True, exist_ok=True)
    model = fixture()
    views = [{"kind": "top"}, {"kind": "front"}, {"kind": "right"}, {"kind": "iso"}]
    result, _ = job(worker, {"operation": "draft", "scene": model, "options": {"scale": .05, "views": views, "sheets": 3}})
    document = result["document"]
    assert len(document["sheets"]) == 3 and document["sheets"][0]["views"][0]["scale"] == .05
    assert document["sheets"][0]["views"][0]["view"]["bounds"][2] == 600
    assert any(mark["layer"] == "01_CUT" for mark in document["sheets"][1]["views"][0]["view"]["marks"])
    (output / "document.json").write_text(json.dumps(document, ensure_ascii=False) + "\n", encoding="utf-8")
    (output / "snapshot.json").write_text(json.dumps(model, ensure_ascii=False) + "\n", encoding="utf-8")
    for fmt in ("pdf", "dxf", "svg", "png"):
        options = {"format": fmt}
        if fmt == "dxf":
            options["space"] = "model"
        if fmt == "pdf":
            options["range"] = [0, 2]
        status, artifact = job(worker, {"operation": "export", "document": document, "options": options})
        assert len(artifact) == status["bytes"] > 100, status
        (output / f"panel-meja.{fmt}").write_bytes(artifact)
        if fmt == "dxf":
            check_dxf(artifact)
        elif fmt == "svg":
            assert b'width="420mm"' in artifact and b"<path" in artifact and b"<text" in artifact
        elif fmt == "png":
            check_png(artifact)
    check_pdf(output / "panel-meja.pdf")
    verify_render_modes(worker, output, model)
    verify_measurement_geometry(worker, output, model)
    verify_locked_resize_pdf(worker, output, model)
    if dimension_document:
        verify_dimension_pdf(worker, output, dimension_document)
    for cut in ("full", "half", "stepped", "local"):
        view = {"kind": "section", "cut": cut, "offset": 25, "region": [160, -10, 400, 30]}
        result, _ = job(worker, {"operation": "draft", "scene": model, "options": {"views": [view]}})
        marks = result["document"]["sheets"][0]["views"][0]["view"]["marks"]
        assert any(mark["layer"] == "01_CUT" for mark in marks), cut
    for name in ("aux", "axo", "perspective", "exploded"):
        view = {"kind": name, "direction": [1, -1, .5], "separation": 40, "render": "hybrid"}
        result, _ = job(worker, {"operation": "draft", "scene": model, "options": {"views": [view]}})
        assert result["document"]["sheets"][0]["views"][0]["view"]["marks"], name
    print("ECODRAFT_EXPORT_OK 3 PDF pages, A3, 30.00 mm vector, embedded text, DXF 600 mm ARC/CIRCLE, PNG 300 DPI, SVG, 4 cuts and 4 advanced views")


def verify_render_modes(worker, output, model):
    front, back = [173, 91, 38], [46, 101, 153]
    model = {**model, "segments": model["segments"][:4], "triangles": [
        {**triangle, "color": front, "back_color": back} for triangle in model["triangles"][:2]
    ]}
    for mode in ("vector", "shaded", "hybrid"):
        result, _ = job(worker, {"operation": "draft", "scene": model, "options": {
            "scale": .05, "profile": "color",
            "views": [{"kind": "top", "render": mode}, {"kind": "bottom", "render": mode}],
        }})
        document = result["document"]
        for place, expected in zip(document["sheets"][0]["views"], (front, back), strict=True):
            view = place["view"]
            fills = [mark["color"] for mark in view["marks"] if mark.get("fill")]
            assert fills == ([] if mode == "vector" else [expected, expected]), (mode, fills)
            is_edge = lambda mark: mark["kind"] == "line" and mark.get("source") == "1/1"
            assert any(map(is_edge, view["marks"])) == (mode != "shaded"), mode
            assert any(map(is_edge, view.get("snap_marks", []))) == (mode == "shaded"), mode
        _, artifact = job(worker, {"operation": "export", "document": document, "options": {"format": "svg", "profile": "color"}})
        assert (b'fill="#ad5b26"' in artifact) == (mode != "vector"), mode
        assert (b'fill="#2e6599"' in artifact) == (mode != "vector"), mode
        (output / f"render-{mode}.svg").write_bytes(artifact)
    print("ECODRAFT_RENDER_OK vector edges, Shaded color + snap geometry, Hybrid edges + color; SVG matches front/back RGB")


def verify_measurement_geometry(worker, output, scene):
    for kind in ("iso", "axo", "perspective"):
        options = {"scale": .15, "views": [{"kind": kind, "render": "hybrid"}]}
        result, _ = job(worker, {"operation": "draft", "scene": scene, "options": options})
        document = result["document"]
        projected = document["sheets"][0]["views"][0]["view"]
        front = next(mark for mark in projected["marks"]
                     if mark.get("source") == "1/1" and mark["layer"] == "02_VISIBLE")
        measure = front["measure"]
        assert measure["kind"] == "line" and isclose(dist(*measure["ends"]), 600, abs_tol=.0001), front
        assert not isclose(dist(front["a"], front["b"]), 600, abs_tol=1), front
        if kind == "perspective":
            assert measure["depth"][0] > 0 and measure["depth"][1] > 0 and measure["depth"][0] != measure["depth"][1]
        if kind == "iso":
            curve = next(mark for mark in projected["marks"] if mark.get("source") == "1/bore")
            assert curve["kind"] == "ellipse" and isclose(curve["measure"]["radius"],20), curve
            (output / "isometric-document.json").write_text(json.dumps(document, ensure_ascii=False)+"\n", encoding="utf-8")

    options = {"scale": .25, "profile": "color", "views": [{"kind": "top", "render": "hybrid"}]}
    result, _ = job(worker, {"operation": "draft", "scene": scene, "options": options})
    document = result["document"]
    viewport = document["sheets"][0]["views"][0]
    viewport.update(crop=[63,40,147,124], crop_circle=[105,82,42])
    _, svg = job(worker, {"operation": "export", "document": document, "options": {"format": "svg", "profile": "color"}})
    assert b'fill="#d9c6a3"' in svg
    _, dxf = job(worker, {"operation": "export", "document": document, "options": {"format": "dxf", "space": "paper"}})
    pairs = dxf.decode("utf-8").splitlines()
    entities=list(zip(pairs[::2], pairs[1::2], strict=True))
    assert ("0","CIRCLE") in entities and ("40","5.0000000") in entities
    (output / "detail-hybrid.svg").write_bytes(svg)
    (output / "detail-paper.dxf").write_bytes(dxf)
    print("ECODRAFT_MODEL_MEASURE_OK original 600 mm in 3 angled views, R20 ellipse, shaded detail and analytic circle in paper DXF")


def verify_locked_resize_pdf(worker, output, scene):
    from pypdf import PdfReader

    options = {"scale": 0.2, "views": [{"kind": "top", "render": "vector"}]}
    result, _ = job(worker, {"operation": "draft", "scene": scene, "options": options})
    document = result["document"]
    document["sheets"][0]["views"][0]["crop"] = [0, 0, 750, 300]
    _, data = job(worker, {"operation": "export", "document": document, "options": {"format": "pdf"}})
    target = output / "locked-resize-1-to-5.pdf"
    target.write_bytes(data)
    reader = PdfReader(target)
    factor = 25.4 / 72
    lengths = []
    start = None
    for values, op in reader.pages[0].get_contents().operations:
        if op == b"m":
            start = list(map(float, values))
        elif op == b"l" and start:
            end = list(map(float, values))
            if abs(start[1] - end[1]) < 0.001:
                lengths.append(abs(start[0] - end[0]) * factor)
            start = end
    assert any(abs(mm - 120.0) <= 0.02 for mm in lengths), sorted(lengths)[-20:]
    assert not any(abs(mm - 150.0) <= 0.02 for mm in lengths), sorted(lengths)[-20:]
    print("ECODRAFT_LOCKED_RESIZE_PDF_OK 600 mm at 1:5 prints 120.00 mm despite 150 mm expanded crop")


def verify_dimension_pdf(worker, output, path):
    from pypdf import PdfReader

    document = json.loads(path.read_text(encoding="utf-8"))
    sheet = document["sheets"][0]
    radial = next(dim for dim in sheet["dimensions"] if dim["kind"] == "DRA")
    length = next(dim for dim in sheet["dimensions"] if dim["kind"] == "DLI")
    r_marks = [mark for mark in sheet["annotations"] if mark["dimensionId"] == radial["id"]]
    r_lines = [mark for mark in r_marks if mark["kind"] == "line"]
    l_lines = [mark for mark in sheet["annotations"] if mark["dimensionId"] == length["id"] and mark["kind"] == "line"]
    assert len(r_lines) == 2
    leader, landing = r_lines
    tip, elbow = leader["a"], leader["b"]
    curve = radial["refs"][1]["curve"]
    u, v = curve["u"], curve["v"]
    center = radial["refs"][0]["point"]

    def difference(a, b):
        return (a[0]-b[0],a[1]-b[1])

    def cross(a, b):
        return a[0]*b[1]-a[1]*b[0]

    def crosses(a, b, c, d):
        ab, cd = difference(b,a), difference(d,c)
        return (cross(ab,difference(c,a))*cross(ab,difference(d,a)) < -1e-7
                and cross(cd,difference(a,c))*cross(cd,difference(b,c)) < -1e-7)

    ray = difference(tip,center)
    det = cross(u,v)
    assert isclose((cross(ray,v)/det)**2 + (cross(u,ray)/det)**2, 1, abs_tol=1e-5), tip
    assert abs(cross(ray,difference(elbow,tip))) < 1e-5
    assert tip == next(mark for mark in r_marks if mark["kind"] == "path")["points"][1]
    assert elbow == landing["a"] and isclose(landing["a"][1],landing["b"][1],abs_tol=1e-6)
    assert not any(crosses(r["a"],r["b"],l["a"],l["b"]) for r in r_lines for l in l_lines)

    _, data = job(worker, {"operation": "export", "document": document, "options": {"format": "pdf", "profile": "color"}})
    target = output / "isometric-dimensions.pdf"
    target.write_bytes(data)
    text = PdfReader(target).pages[0].extract_text()
    assert "600,0" in text and "R20,0" in text, text
    print("ECODRAFT_DIMENSION_PDF_OK 600,0 and R20,0; radial arrow on ellipse, horizontal landing, no crossing with linear dimension")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--worker", default=WORKER, type=Path)
    parser.add_argument("--rbz", type=Path)
    parser.add_argument("--dimension-document", type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    if not args.rbz:
        run(args.worker.resolve(), args.output, args.dimension_document)
        return
    with TemporaryDirectory(prefix="ecodraft-packaged-") as directory:
        with ZipFile(args.rbz) as archive:
            assert archive.testzip() is None
            name = "ecodraft/bin/x86_64-pc-windows-msvc/ecodraft-backend.exe"
            worker = Path(directory) / "worker.exe"
            worker.write_bytes(archive.read(name))
        run(worker, args.output, args.dimension_document)


if __name__ == "__main__":
    main()
