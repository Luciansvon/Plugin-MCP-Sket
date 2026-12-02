"""Photorealistic Cycles studio rendering bridge using installed Blender + GPU."""

from __future__ import annotations

import json
import os
import re
import secrets
import shutil
import subprocess
import tempfile
import urllib.parse
from pathlib import Path

from .assets import POLYHAVEN_API, AssetManager, _write_atomic
from .credentials import AssetError, CredentialStore

PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
DEFAULT_HDRI_ID = "brown_photostudio_02"
BLENDER_SEARCH_PATHS = (
    Path(r"C:\Program Files\Blender Foundation\Blender 5.1\blender.exe"),
    Path(r"C:\Program Files\Blender Foundation\Blender 5.0\blender.exe"),
    Path(r"C:\Program Files\Blender Foundation\Blender 4.4\blender.exe"),
    Path(r"C:\Program Files\Blender Foundation\Blender 4.3\blender.exe"),
    Path(r"C:\Program Files\Blender Foundation\Blender 4.2\blender.exe"),
)

BLENDER_WORKER_SCRIPT = r'''
import json
import math
import os
import sys
import bpy
from mathutils import Vector

cfg_path = sys.argv[sys.argv.index("--") + 1]
with open(cfg_path, "r", encoding="utf-8") as f:
    cfg = json.load(f)

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene

ext = os.path.splitext(cfg["scene_path"])[1].lower()
if ext in (".usd", ".usda", ".usdc", ".usdz"):
    bpy.ops.wm.usd_import(filepath=cfg["scene_path"])
elif ext in (".glb", ".gltf"):
    bpy.ops.import_scene.gltf(filepath=cfg["scene_path"])
elif ext == ".obj":
    bpy.ops.wm.obj_import(filepath=cfg["scene_path"])
elif ext == ".fbx":
    bpy.ops.import_scene.fbx(filepath=cfg["scene_path"])
elif ext == ".dae":
    bpy.ops.wm.collada_import(filepath=cfg["scene_path"])
else:
    raise RuntimeError(f"Unsupported scene extension for Blender import: {ext}")

bpy.context.view_layer.update()
depsgraph = bpy.context.evaluated_depsgraph_get()
meshes = [
    obj for obj in bpy.context.scene.objects
    if obj.type == "MESH" and obj.visible_get()
]
if not meshes:
    meshes = [obj for obj in bpy.context.scene.objects if obj.type == "MESH"]
if not meshes:
    raise RuntimeError("No 3D mesh objects found after importing scene.")

# Compute overall bounding box strictly from visible scene meshes (excludes hidden USD prototypes)
mins = [float("inf")] * 3
maxs = [float("-inf")] * 3
for obj in meshes:
    eo = obj.evaluated_get(depsgraph)
    mat = eo.matrix_world
    for corner in eo.bound_box:
        world_pt = mat @ Vector(corner)
        for i in range(3):
            if world_pt[i] < mins[i]:
                mins[i] = world_pt[i]
            if world_pt[i] > maxs[i]:
                maxs[i] = world_pt[i]

size = Vector((maxs[0] - mins[0], maxs[1] - mins[1], maxs[2] - mins[2]))
center = Vector(((mins[0] + maxs[0]) * 0.5, (mins[1] + maxs[1]) * 0.5, (mins[2] + maxs[2]) * 0.5))
span = max(size.x, size.y, size.z, 1.0)

# Gently calibrate imported SketchUp/glTF materials for physically believable light bounce
for mat in bpy.data.materials:
    if not mat.use_nodes or not mat.node_tree:
        continue
    low_name = mat.name.lower()
    for node in mat.node_tree.nodes:
        if node.type != "BSDF_PRINCIPLED":
            continue
        rough_in = node.inputs.get("Roughness")
        trans_in = node.inputs.get("Transmission Weight") or node.inputs.get("Transmission")
        if "kaca" in low_name or "glass" in low_name:
            if rough_in:
                rough_in.default_value = 0.04
            if trans_in and not trans_in.is_linked:
                trans_in.default_value = 0.92
            if "Alpha" in node.inputs and not node.inputs["Alpha"].is_linked:
                node.inputs["Alpha"].default_value = 0.25
            continue
        if rough_in and not rough_in.is_linked:
            if any(k in low_name for k in ("dinding", "wall", "karpet", "carpet", "tanah", "kap")):
                rough_in.default_value = 0.82
            elif any(k in low_name for k in ("oak", "kayu", "wood", "lantai")):
                rough_in.default_value = 0.36
            elif any(k in low_name for k in ("navy", "cream", "plin")):
                rough_in.default_value = 0.42

# Configure Cycles + GPU (OptiX -> CUDA -> CPU)
scene.render.engine = "CYCLES"
prefs = bpy.context.preferences.addons["cycles"].preferences
chosen_backend = "CPU"
for backend in ("OPTIX", "CUDA"):
    try:
        prefs.compute_device_type = backend
        prefs.get_devices()
        gpu_devs = [d for d in prefs.devices if d.type == backend]
        if gpu_devs:
            for d in prefs.devices:
                d.use = (d.type == backend)
            scene.cycles.device = "GPU"
            chosen_backend = backend
            break
    except Exception:
        continue
if chosen_backend == "CPU":
    scene.cycles.device = "CPU"

scene.cycles.samples = int(cfg["samples"])
scene.cycles.use_adaptive_sampling = True
scene.cycles.adaptive_threshold = 0.02
scene.cycles.use_denoising = True
scene.cycles.max_bounces = 8
scene.cycles.diffuse_bounces = 4
scene.cycles.glossy_bounces = 4
scene.cycles.transmission_bounces = 6
scene.cycles.transparent_max_bounces = 6

# Safe color management setup across Blender 4.x / 5.x
view_settings = scene.view_settings
vt_items = {item.identifier for item in view_settings.bl_rna.properties["view_transform"].enum_items}
for preferred_vt in ("AgX", "Filmic", "Standard"):
    if preferred_vt in vt_items:
        view_settings.view_transform = preferred_vt
        break
look_items = {item.identifier for item in view_settings.bl_rna.properties["look"].enum_items}
for preferred_look in ("AgX - Medium High Contrast", "Medium High Contrast", "None"):
    if preferred_look in look_items:
        view_settings.look = preferred_look
        break
view_settings.exposure = -0.35

# Studio World HDRI for lighting/reflections, clean seamless ivory studio backdrop for camera rays
world = bpy.data.worlds.new("StudioWorld")
scene.world = world
world.use_nodes = True
wnodes = world.node_tree.nodes
wlinks = world.node_tree.links
wnodes.clear()
w_out = wnodes.new("ShaderNodeOutputWorld")
w_mix = wnodes.new("ShaderNodeMixShader")
w_lp = wnodes.new("ShaderNodeLightPath")
w_bg_light = wnodes.new("ShaderNodeBackground")
w_bg_cam = wnodes.new("ShaderNodeBackground")
w_bg_cam.inputs["Color"].default_value = (0.91, 0.90, 0.88, 1.0)
w_bg_cam.inputs["Strength"].default_value = 0.85

hdri_path = cfg.get("hdri_path")
if hdri_path and os.path.isfile(hdri_path):
    w_bg_light.inputs["Strength"].default_value = 0.45
    tex_coord = wnodes.new("ShaderNodeTexCoord")
    mapping = wnodes.new("ShaderNodeMapping")
    mapping.inputs["Rotation"].default_value = (0.0, 0.0, math.radians(35.0))
    env_tex = wnodes.new("ShaderNodeTexEnvironment")
    env_tex.image = bpy.data.images.load(hdri_path)
    wlinks.new(tex_coord.outputs["Generated"], mapping.inputs["Vector"])
    wlinks.new(mapping.outputs["Vector"], env_tex.inputs["Vector"])
    wlinks.new(env_tex.outputs["Color"], w_bg_light.inputs["Color"])
else:
    w_bg_light.inputs["Color"].default_value = (0.80, 0.82, 0.86, 1.0)
    w_bg_light.inputs["Strength"].default_value = 0.50

wlinks.new(w_lp.outputs["Is Camera Ray"], w_mix.inputs["Fac"])
wlinks.new(w_bg_light.outputs["Background"], w_mix.inputs[1])
wlinks.new(w_bg_cam.outputs["Background"], w_mix.inputs[2])
wlinks.new(w_mix.outputs["Shader"], w_out.inputs["Surface"])

# 3-part Architectural Studio Lighting calibrated for rich contrast without clipping:
# 1) Warm afternoon sun shining from upper-left (-X) through studio window
sun_data = bpy.data.lights.new(name="StudioDaylightSun", type="SUN")
sun_data.energy = 2.4
sun_data.angle = math.radians(3.5)
sun_data.color = (1.0, 0.945, 0.88)
sun_obj = bpy.data.objects.new(name="StudioDaylightSun", object_data=sun_data)
bpy.context.collection.objects.link(sun_obj)
sun_obj.rotation_euler = (math.radians(54.0), math.radians(14.0), math.radians(-58.0))

# 2) Large photographic Softbox key light from open front-right studio side
key_data = bpy.data.lights.new(name="StudioSoftbox", type="AREA")
key_data.shape = "RECTANGLE"
key_data.size = max(span * 0.45, 1.4)
key_data.size_y = max(span * 0.30, 1.0)
key_data.energy = max(span * span * 10.5, 30.0)
key_data.color = (1.0, 0.975, 0.945)
key_obj = bpy.data.objects.new(name="StudioSoftbox", object_data=key_data)
bpy.context.collection.objects.link(key_obj)
key_pos = Vector((
    center.x + span * 0.46,
    center.y - span * 0.65,
    mins[2] + max(size.z * 0.95, span * 0.46),
))
key_target = Vector((center.x - size.x * 0.05, center.y + size.y * 0.05, mins[2] + size.z * 0.32))
key_obj.location = key_pos
key_obj.rotation_euler = (key_target - key_pos).to_track_quat("-Z", "Y").to_euler()

# 3) Subtle cool ceiling bounce fill so shadowed corners stay clean
fill_data = bpy.data.lights.new(name="StudioCeilingFill", type="AREA")
fill_data.shape = "DISK"
fill_data.size = max(span * 0.65, 2.0)
fill_data.energy = max(span * span * 3.5, 12.0)
fill_data.color = (0.94, 0.96, 1.0)
fill_obj = bpy.data.objects.new(name="StudioCeilingFill", object_data=fill_data)
bpy.context.collection.objects.link(fill_obj)
fill_obj.location = (center.x - size.x * 0.1, center.y - span * 0.25, maxs[2] + span * 0.30)
fill_obj.rotation_euler = (0.0, 0.0, 0.0)

# Camera framing aligned cleanly with open (-Y / +X) studio front (architectural 42-45mm lens)
angle = cfg["angle"]
is_room = span >= 3.0
focus_target = Vector((
    center.x - size.x * 0.05,
    center.y + size.y * (0.12 if is_room else 0.02),
    mins[2] + (size.z * 0.42 if not is_room else min(size.z * 0.34, 1.15)),
))
if angle == "front":
    cam_pos = Vector((
        center.x - size.x * 0.03,
        mins[1] - span * (0.36 if is_room else 0.68),
        mins[2] + (1.42 if is_room else size.z * 0.65),
    ))
    lens = 34.0 if is_room else 42.0
elif angle == "isometric":
    cam_pos = Vector((
        center.x + span * (0.58 if is_room else 0.68),
        center.y - span * (0.68 if is_room else 0.84),
        mins[2] + span * 0.44,
    ))
    lens = 40.0
elif angle == "detail":
    cam_pos = Vector((
        center.x + span * 0.32,
        center.y - span * 0.46,
        mins[2] + (1.28 if is_room else size.z * 0.55),
    ))
    lens = 50.0
else:  # "hero" architectural editorial shot inside open side of studio
    cam_pos = Vector((
        center.x + span * (0.52 if is_room else 0.60),
        center.y - span * (0.56 if is_room else 0.82),
        mins[2] + (1.68 if is_room else span * 0.45),
    ))
    lens = 35.0 if is_room else 38.0

cam_data = bpy.data.cameras.new("StudioCamera")
cam_data.lens = lens
cam_data.clip_start = 0.05
cam_data.clip_end = max(span * 20.0, 200.0)
cam_obj = bpy.data.objects.new("StudioCamera", cam_data)
bpy.context.collection.objects.link(cam_obj)
cam_obj.location = cam_pos
cam_obj.rotation_euler = (focus_target - cam_pos).to_track_quat("-Z", "Y").to_euler()
scene.camera = cam_obj

scene.render.resolution_x = int(cfg["width_px"])
scene.render.resolution_y = int(cfg["height_px"])
scene.render.resolution_percentage = 100
scene.render.image_settings.file_format = "PNG"
scene.render.image_settings.color_mode = "RGB"
scene.render.filepath = cfg["output_png"]

bpy.ops.render.render(write_still=True)
print(json.dumps({
    "backend": chosen_backend,
    "meshes": len(meshes),
    "span_m": round(span, 3),
    "output_png": cfg["output_png"],
}))
'''


def find_blender_executable() -> Path:
    """Locate Blender 4.2+ / 5.x executable cleanly on the local machine."""
    override = os.environ.get("BLENDER_PATH")
    if override:
        candidate = Path(override)
        if candidate.is_file():
            return candidate
        raise AssetError("blender_not_found", f"BLENDER_PATH not found: {override}")
    for candidate in BLENDER_SEARCH_PATHS:
        if candidate.is_file():
            return candidate
    discovered = shutil.which("blender")
    if discovered:
        return Path(discovered)
    raise AssetError(
        "blender_not_found",
        "Blender 4.2+ or 5.x was not found on this machine. Install Blender or set BLENDER_PATH.",
    )


def ensure_studio_hdri(manager: AssetManager, hdri_id: str = DEFAULT_HDRI_ID) -> Path | None:
    """Download and cache a CC0 Poly Haven studio HDRI (non-fatal fallback if offline)."""
    cache_path = (
        manager.store.assets_root() / "polyhaven" / "hdris" / f"{hdri_id}_1k.hdr"
    )
    if cache_path.is_file() and cache_path.stat().st_size > 10_000:
        return cache_path
    try:
        files = manager._get_json(f"{POLYHAVEN_API}/files/{hdri_id}")
        hdri_obj = files.get("hdri")
        if not isinstance(hdri_obj, dict):
            return None
        res_entry = hdri_obj.get("1k") or hdri_obj.get("2k")
        if not isinstance(res_entry, dict):
            return None
        hdr_info = res_entry.get("hdr")
        if not isinstance(hdr_info, dict) or not isinstance(hdr_info.get("url"), str):
            return None
        raw = manager._get_bytes(hdr_info["url"])
        _write_atomic(cache_path, raw)
        return cache_path
    except AssetError:
        return None


def render_scene_cycles(
    *,
    scene_path: Path,
    renders_dir: Path,
    manager: AssetManager,
    width_px: int = 1920,
    height_px: int = 1080,
    samples: int = 96,
    angle: str = "hero",
    blender_path: Path | None = None,
) -> dict[str, object]:
    """Run headless Blender Cycles studio render with GPU acceleration and return PNG metadata."""
    resolved_scene = scene_path.resolve(strict=True)
    blender = blender_path or find_blender_executable()
    hdri = ensure_studio_hdri(manager)

    renders_dir.mkdir(parents=True, exist_ok=True)
    output_png = renders_dir.resolve() / f"studio-{secrets.token_hex(12)}.png"

    with tempfile.TemporaryDirectory(prefix="sket-cycles-") as tmp:
        tmp_dir = Path(tmp)
        script_file = tmp_dir / "render_studio.py"
        config_file = tmp_dir / "config.json"
        script_file.write_text(BLENDER_WORKER_SCRIPT, encoding="utf-8")
        config_file.write_text(
            json.dumps(
                {
                    "scene_path": str(resolved_scene),
                    "output_png": str(output_png),
                    "hdri_path": str(hdri.resolve()) if hdri else None,
                    "width_px": int(width_px),
                    "height_px": int(height_px),
                    "samples": int(samples),
                    "angle": angle,
                }
            ),
            encoding="utf-8",
        )
        proc = subprocess.run(
            [str(blender), "--background", "--python", str(script_file), "--", str(config_file)],
            capture_output=True,
            text=True,
            timeout=360,
            check=False,
        )
        if proc.returncode != 0:
            tail = (proc.stderr or proc.stdout or "").strip()[-400:]
            raise AssetError(
                "render_failed",
                f"Blender Cycles exited with code {proc.returncode}: {tail}",
            )

    if not output_png.is_file() or not output_png.read_bytes().startswith(PNG_SIGNATURE):
        raise AssetError("render_failed", "Blender completed without producing a valid PNG.")

    backend = "UNKNOWN"
    for line in reversed(proc.stdout.splitlines()):
        if line.strip().startswith("{") and '"backend"' in line:
            try:
                info = json.loads(line.strip())
                backend = str(info.get("backend", backend))
                break
            except ValueError:
                pass

    return {
        "path": str(output_png),
        "width_px": int(width_px),
        "height_px": int(height_px),
        "samples": int(samples),
        "angle": angle,
        "backend": backend,
        "engine": f"Blender Cycles ({backend})",
    }
