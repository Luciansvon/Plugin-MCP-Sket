"""Photorealistic Cycles studio rendering bridge using installed Blender + GPU."""

from __future__ import annotations

import json
import os
import re
import secrets
import shutil
import subprocess
import tempfile
from collections.abc import Callable
from pathlib import Path

from .assets import POLYHAVEN_API, AssetManager, _write_atomic
from .credentials import AssetError

PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
DEFAULT_HDRI_ID = "brown_photostudio_02"
SAMPLE_RE = re.compile(r"Sample\s+(\d+)\s*/\s*(\d+)")
BLENDER_SEARCH_PATHS = (
    Path(r"C:\Program Files\Blender Foundation\Blender 5.1\blender.exe"),
    Path(r"C:\Program Files\Blender Foundation\Blender 5.0\blender.exe"),
    Path(r"C:\Program Files\Blender Foundation\Blender 4.4\blender.exe"),
    Path(r"C:\Program Files\Blender Foundation\Blender 4.3\blender.exe"),
    Path(r"C:\Program Files\Blender Foundation\Blender 4.2\blender.exe"),
)

ProgressCallback = Callable[[str, int, str, str | None, int | None, int | None], None]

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
visible_meshes = [
    obj for obj in bpy.context.scene.objects
    if obj.type == "MESH" and obj.visible_get()
]
if not visible_meshes:
    visible_meshes = [obj for obj in bpy.context.scene.objects if obj.type == "MESH"]
if not visible_meshes:
    raise RuntimeError("No 3D mesh objects found after importing scene.")

def hierarchy_name(obj):
    parts = []
    cur = obj
    while cur:
        parts.append(cur.name.lower())
        cur = cur.parent
    return "/".join(parts)

def update_bounds(bmin, bmax, pts):
    for pt in pts:
        for i in range(3):
            if pt[i] < bmin[i]:
                bmin[i] = pt[i]
            if pt[i] > bmax[i]:
                bmax[i] = pt[i]

rmin = [float("inf")] * 3
rmax = [float("-inf")] * 3
hmin = [float("inf")] * 3
hmax = [float("-inf")] * 3
lmin = [float("inf")] * 3
lmax = [float("-inf")] * 3
has_hero = False
has_lamp = False

for obj in visible_meshes:
    eo = obj.evaluated_get(depsgraph)
    mw = eo.matrix_world
    pts = [mw @ Vector(c) for c in eo.bound_box]
    update_bounds(rmin, rmax, pts)
    full = hierarchy_name(obj)
    if "studio_lampu_kap" in full:
        has_lamp = True
        update_bounds(lmin, lmax, pts)
    if "studio_" not in full:
        has_hero = True
        update_bounds(hmin, hmax, pts)

if not has_hero:
    hmin, hmax = list(rmin), list(rmax)

rsize = Vector((rmax[0] - rmin[0], rmax[1] - rmin[1], rmax[2] - rmin[2]))
rcenter = Vector(((rmin[0] + rmax[0]) * 0.5, (rmin[1] + rmax[1]) * 0.5, (rmin[2] + rmax[2]) * 0.5))
rspan = max(rsize.x, rsize.y, rsize.z, 1.0)
hsize = Vector((hmax[0] - hmin[0], hmax[1] - hmin[1], hmax[2] - hmin[2]))
hcenter = Vector(((hmin[0] + hmax[0]) * 0.5, (hmin[1] + hmax[1]) * 0.5, (hmin[2] + hmax[2]) * 0.5))
hspan = max(hsize.x, hsize.y, hsize.z, 0.8)
is_room = rspan >= 3.0

# ── Fast, physically rich Cycles shader calibration ──────────────────────────
def set_sock(node, names, value):
    for name in names:
        sock = node.inputs.get(name)
        if sock is not None:
            if not sock.is_linked:
                sock.default_value = value
            return sock
    return None

def add_birch_grain(nt, bsdf, base_rgb):
    tc = nt.nodes.new("ShaderNodeTexCoord")
    mp = nt.nodes.new("ShaderNodeMapping")
    mp.inputs["Scale"].default_value = (1.5, 16.0, 4.0)
    noise = nt.nodes.new("ShaderNodeTexNoise")
    noise.inputs["Scale"].default_value = 14.0
    noise.inputs["Detail"].default_value = 5.0
    noise.inputs["Roughness"].default_value = 0.6
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.elements[0].position = 0.25
    ramp.color_ramp.elements[0].color = (base_rgb[0] * 0.90, base_rgb[1] * 0.88, base_rgb[2] * 0.83, 1.0)
    ramp.color_ramp.elements[1].position = 0.78
    ramp.color_ramp.elements[1].color = (min(1.0, base_rgb[0] * 1.03), min(1.0, base_rgb[1] * 1.02), base_rgb[2], 1.0)
    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = 0.03
    bump.inputs["Distance"].default_value = 0.002
    nt.links.new(tc.outputs["Object"], mp.inputs["Vector"])
    nt.links.new(mp.outputs["Vector"], noise.inputs["Vector"])
    nt.links.new(noise.outputs["Fac"], ramp.inputs["Fac"])
    nt.links.new(ramp.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(noise.outputs["Fac"], bump.inputs["Height"])
    if bsdf.inputs.get("Normal"):
        nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])

def upgrade_materials():
    for mat in bpy.data.materials:
        if not mat.use_nodes or not mat.node_tree:
            continue
        nt = mat.node_tree
        low = mat.name.lower()
        bsdf = next((n for n in nt.nodes if n.type == "BSDF_PRINCIPLED"), None)
        out_node = next((n for n in nt.nodes if n.type == "OUTPUT_MATERIAL"), None)
        if bsdf is None:
            continue

        # 1. Architectural window glass: crisp specular + 100% sunbeam shadow transparency
        if "studio_kaca" in low or "glass" in low:
            if out_node is not None:
                nt.nodes.clear()
                out_node = nt.nodes.new("ShaderNodeOutputMaterial")
                lp = nt.nodes.new("ShaderNodeLightPath")
                mix = nt.nodes.new("ShaderNodeMixShader")
                trans = nt.nodes.new("ShaderNodeBsdfTransparent")
                glass = nt.nodes.new("ShaderNodeBsdfPrincipled")
                set_sock(glass, ("Base Color",), (0.94, 0.97, 0.99, 1.0))
                set_sock(glass, ("Roughness",), 0.025)
                set_sock(glass, ("IOR",), 1.52)
                set_sock(glass, ("Transmission Weight", "Transmission"), 0.95)
                set_sock(glass, ("Alpha",), 0.28)
                nt.links.new(lp.outputs["Is Shadow Ray"], mix.inputs["Fac"])
                nt.links.new(glass.outputs["BSDF"], mix.inputs[1])
                nt.links.new(trans.outputs["BSDF"], mix.inputs[2])
                nt.links.new(mix.outputs["Shader"], out_node.inputs["Surface"])
            continue

        # 2. Glowing warm studio floor lamp shade (lightweight emission + sheen, no SSS stall)
        if "studio_kap_lampu" in low:
            set_sock(bsdf, ("Base Color",), (0.99, 0.95, 0.88, 1.0))
            set_sock(bsdf, ("Roughness",), 0.84)
            set_sock(bsdf, ("Sheen Weight", "Sheen"), 0.45)
            set_sock(bsdf, ("Emission Color", "Emission"), (1.0, 0.78, 0.46, 1.0))
            set_sock(bsdf, ("Emission Strength",), 1.5)
            continue

        # 3. Birch plywood hero frames (procedural grain + satin lacquer)
        if "c01_vanilla_cream" in low or "vanilla_cream" in low:
            base = tuple(bsdf.inputs["Base Color"].default_value[:3]) if not bsdf.inputs["Base Color"].is_linked else (0.87, 0.80, 0.70)
            if not bsdf.inputs["Base Color"].is_linked:
                add_birch_grain(nt, bsdf, base)
            set_sock(bsdf, ("Roughness",), 0.34)
            set_sock(bsdf, ("Coat Weight", "Clearcoat"), 0.24)
            set_sock(bsdf, ("Coat Roughness", "Clearcoat Roughness"), 0.20)
            continue

        # 4. Satin navy laminate panels
        if "9440_navy" in low or "440_navy" in low or "navy" in low:
            set_sock(bsdf, ("Roughness",), 0.25)
            set_sock(bsdf, ("Coat Weight", "Clearcoat"), 0.30)
            set_sock(bsdf, ("Coat Roughness", "Clearcoat Roughness"), 0.16)
            continue

        # 5. Woven chair linen fabric (bump from texture + plush sheen)
        if "grey_linen" in low or "linen" in low or "fabric" in low:
            set_sock(bsdf, ("Roughness",), 0.86)
            set_sock(bsdf, ("Sheen Weight", "Sheen"), 0.65)
            set_sock(bsdf, ("Sheen Roughness",), 0.45)
            base_sock = bsdf.inputs.get("Base Color")
            if base_sock and base_sock.is_linked:
                tex_out = base_sock.links[0].from_socket
                bump = nt.nodes.new("ShaderNodeBump")
                bump.inputs["Strength"].default_value = 0.14
                bump.inputs["Distance"].default_value = 0.002
                nt.links.new(tex_out, bump.inputs["Height"])
                if bsdf.inputs.get("Normal") and not bsdf.inputs["Normal"].is_linked:
                    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])
            continue

        # 6. Oak wood floor & slats (boost normal strength + satin varnish)
        if "studio_lantai" in low or "studio_kayu" in low:
            for n in nt.nodes:
                if n.type == "NORMAL_MAP":
                    n.inputs["Strength"].default_value = 1.25
            set_sock(bsdf, ("Coat Weight", "Clearcoat"), 0.24)
            set_sock(bsdf, ("Coat Roughness", "Clearcoat Roughness"), 0.22)
            continue

        # 7. Woven carpet (normal boost + plush sheen)
        if "studio_karpet" in low or "carpet" in low:
            for n in nt.nodes:
                if n.type == "NORMAL_MAP":
                    n.inputs["Strength"].default_value = 1.35
            set_sock(bsdf, ("Sheen Weight", "Sheen"), 0.48)
            set_sock(bsdf, ("Sheen Roughness",), 0.56)
            continue

        # 8. Matte plaster walls & baseboards
        if "studio_dinding" in low or "studio_plin" in low or "studio_kanvas" in low:
            tc = nt.nodes.new("ShaderNodeTexCoord")
            noise = nt.nodes.new("ShaderNodeTexNoise")
            noise.inputs["Scale"].default_value = 75.0
            noise.inputs["Detail"].default_value = 4.0
            bump = nt.nodes.new("ShaderNodeBump")
            bump.inputs["Strength"].default_value = 0.018
            bump.inputs["Distance"].default_value = 0.002
            nt.links.new(tc.outputs["Object"], noise.inputs["Vector"])
            nt.links.new(noise.outputs["Fac"], bump.inputs["Height"])
            if bsdf.inputs.get("Normal") and not bsdf.inputs["Normal"].is_linked:
                nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])
            set_sock(bsdf, ("Roughness",), 0.88)
            set_sock(bsdf, ("Specular IOR Level", "Specular"), 0.22)
            continue

        # 9. Charcoal aluminum window frames & hardware bolts
        if "bingkai" in low or "color_001" in low:
            set_sock(bsdf, ("Base Color",), (0.09, 0.10, 0.11, 1.0))
            set_sock(bsdf, ("Metallic",), 0.85)
            set_sock(bsdf, ("Roughness",), 0.28)

upgrade_materials()

# ── Architectural light enclosure for true interior bounce & contrast ──────────
def add_enclosure_plane(name, location, scale, rot_deg, color=(0.86, 0.85, 0.83, 1.0)):
    bpy.ops.mesh.primitive_plane_add(size=1.0, location=location)
    plane = bpy.context.active_object
    plane.name = name
    plane.scale = scale
    plane.rotation_euler = tuple(math.radians(a) for a in rot_deg)
    plane.visible_camera = False
    mat = bpy.data.materials.new(name + "_Mat")
    mat.use_nodes = True
    bsdf = next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    set_sock(bsdf, ("Base Color",), color)
    set_sock(bsdf, ("Roughness",), 0.90)
    plane.data.materials.append(mat)
    return plane

if is_room:
    add_enclosure_plane(
        "StudioCeilingBounce",
        (rcenter.x, rcenter.y, rmax[2]),
        (rsize.x + 1.5, rsize.y + 1.5, 1.0),
        (0.0, 180.0, 0.0),
        color=(0.90, 0.89, 0.87, 1.0),
    )
    add_enclosure_plane(
        "StudioNegFillFront",
        (rcenter.x, rmin[1] - 2.4, rcenter.z),
        (rsize.x + 3.0, rsize.z + 2.0, 1.0),
        (90.0, 0.0, 0.0),
        color=(0.45, 0.44, 0.43, 1.0),
    )
    add_enclosure_plane(
        "StudioNegFillRight",
        (rmax[0] + 2.2, rcenter.y, rcenter.z),
        (rsize.y + 3.0, rsize.z + 2.0, 1.0),
        (90.0, 0.0, 90.0),
        color=(0.55, 0.54, 0.52, 1.0),
    )

# ── Cycles GPU + Denoise + Real AgX Color Management ─────────────────────────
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

scene.cycles.use_adaptive_sampling = True
scene.cycles.adaptive_threshold = 0.01
scene.cycles.adaptive_min_samples = 32
scene.cycles.pixel_filter_type = "BLACKMAN_HARRIS"
scene.cycles.filter_width = 1.05
scene.cycles.use_denoising = True
for attr, value in (
    ("denoiser", "OPENIMAGEDENOISE"),
    ("denoising_input_passes", "RGB_ALBEDO_NORMAL"),
    ("denoising_prefilter", "ACCURATE"),
):
    try:
        setattr(scene.cycles, attr, value)
    except Exception:
        pass
scene.cycles.max_bounces = 6
scene.cycles.diffuse_bounces = 3
scene.cycles.glossy_bounces = 3
scene.cycles.transmission_bounces = 4
scene.cycles.transparent_max_bounces = 6

view_settings = scene.view_settings
for vt in ("AgX", "Filmic", "Standard"):
    try:
        view_settings.view_transform = vt
        break
    except Exception:
        continue
for lk in ("AgX - Medium High Contrast", "AgX - Punchy", "Medium High Contrast", "None"):
    try:
        view_settings.look = lk
        break
    except Exception:
        continue
view_settings.exposure = 0.05

# World: subtle HDRI reflections + crisp bright daylight through window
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
w_bg_cam.inputs["Color"].default_value = (0.93, 0.95, 0.98, 1.0)
w_bg_cam.inputs["Strength"].default_value = 1.15

hdri_path = cfg.get("hdri_path")
if hdri_path and os.path.isfile(hdri_path):
    w_bg_light.inputs["Strength"].default_value = 0.28 if is_room else 0.55
    tex_coord = wnodes.new("ShaderNodeTexCoord")
    mapping = wnodes.new("ShaderNodeMapping")
    mapping.inputs["Rotation"].default_value = (0.0, 0.0, math.radians(35.0))
    env_tex = wnodes.new("ShaderNodeTexEnvironment")
    env_tex.image = bpy.data.images.load(hdri_path)
    wlinks.new(tex_coord.outputs["Generated"], mapping.inputs["Vector"])
    wlinks.new(mapping.outputs["Vector"], env_tex.inputs["Vector"])
    wlinks.new(env_tex.outputs["Color"], w_bg_light.inputs["Color"])
else:
    w_bg_light.inputs["Color"].default_value = (0.85, 0.89, 0.95, 1.0)
    w_bg_light.inputs["Strength"].default_value = 0.35

wlinks.new(w_lp.outputs["Is Camera Ray"], w_mix.inputs["Fac"])
wlinks.new(w_bg_light.outputs["Background"], w_mix.inputs[1])
wlinks.new(w_bg_cam.outputs["Background"], w_mix.inputs[2])
wlinks.new(w_mix.outputs["Shader"], w_out.inputs["Surface"])

# ── Dramatic Studio Daylight + Practical Lamp Lighting ───────────────────────
sun_data = bpy.data.lights.new(name="GoldenWindowSun", type="SUN")
sun_data.energy = 5.4 if is_room else 2.2
sun_data.angle = math.radians(1.6)
sun_data.color = (1.0, 0.915, 0.79)
sun_obj = bpy.data.objects.new(name="GoldenWindowSun", object_data=sun_data)
bpy.context.collection.objects.link(sun_obj)
if is_room:
    win_center = Vector((rmin[0], rmin[1] + rsize.y * 0.56, rmin[2] + rsize.z * 0.52))
    sun_dir = (Vector((hcenter.x - 0.1, hcenter.y + 0.1, hmin[2] + 0.25)) - win_center).normalized()
    sun_obj.rotation_euler = sun_dir.to_track_quat("-Z", "Y").to_euler()
else:
    sun_obj.rotation_euler = (math.radians(52.0), math.radians(14.0), math.radians(-58.0))

if is_room:
    win_data = bpy.data.lights.new(name="WindowSkyDaylight", type="AREA")
    win_data.shape = "RECTANGLE"
    win_data.size = 2.0
    win_data.size_y = 1.7
    win_data.energy = 240.0
    win_data.color = (0.86, 0.93, 1.0)
    win_obj = bpy.data.objects.new(name="WindowSkyDaylight", object_data=win_data)
    bpy.context.collection.objects.link(win_obj)
    win_pos = Vector((rmin[0] - 0.32, rmin[1] + rsize.y * 0.57, rmin[2] + 1.70))
    win_obj.location = win_pos
    win_obj.rotation_euler = (Vector((hcenter.x, hcenter.y, hmin[2] + 0.45)) - win_pos).to_track_quat("-Z", "Y").to_euler()

    key_data = bpy.data.lights.new(name="StudioSoftRimFill", type="AREA")
    key_data.shape = "RECTANGLE"
    key_data.size = 2.6
    key_data.size_y = 1.8
    key_data.energy = 85.0
    key_data.color = (1.0, 0.975, 0.94)
    key_obj = bpy.data.objects.new(name="StudioSoftRimFill", object_data=key_data)
    bpy.context.collection.objects.link(key_obj)
    key_pos = Vector((hmax[0] + 1.8, hmin[1] - 2.0, rmax[2] - 0.45))
    key_obj.location = key_pos
    key_obj.rotation_euler = (hcenter - key_pos).to_track_quat("-Z", "Y").to_euler()

    if has_lamp:
        lamp_center = Vector(((lmin[0] + lmax[0]) * 0.5, (lmin[1] + lmax[1]) * 0.5, (lmin[2] + lmax[2]) * 0.5))
        pt_data = bpy.data.lights.new(name="FloorLampWarmGlow", type="POINT")
        pt_data.energy = 65.0
        pt_data.shadow_soft_size = 0.14
        pt_data.color = (1.0, 0.78, 0.48)
        pt_obj = bpy.data.objects.new(name="FloorLampWarmGlow", object_data=pt_data)
        bpy.context.collection.objects.link(pt_obj)
        pt_obj.location = lamp_center
else:
    key_data = bpy.data.lights.new(name="ProductSoftbox", type="AREA")
    key_data.shape = "RECTANGLE"
    key_data.size = max(rspan * 0.6, 1.4)
    key_data.size_y = max(rspan * 0.4, 1.0)
    key_data.energy = max(rspan * rspan * 14.0, 35.0)
    key_data.color = (1.0, 0.975, 0.945)
    key_obj = bpy.data.objects.new(name="ProductSoftbox", object_data=key_data)
    bpy.context.collection.objects.link(key_obj)
    key_pos = Vector((rcenter.x + rspan * 0.55, rcenter.y - rspan * 0.72, rmin[2] + rspan * 0.52))
    key_obj.location = key_pos
    key_obj.rotation_euler = (rcenter - key_pos).to_track_quat("-Z", "Y").to_euler()

# ── Camera Rig + Multi-Job Execution (imports scene ONCE for all angles!) ────
cam_data = bpy.data.cameras.new("StudioCamera")
cam_data.sensor_width = 36.0
cam_data.clip_start = 0.05
cam_data.clip_end = max(rspan * 20.0, 200.0)
cam_data.dof.use_dof = False
cam_data.dof.aperture_blades = 7
cam_obj = bpy.data.objects.new("StudioCamera", cam_data)
bpy.context.collection.objects.link(cam_obj)
scene.camera = cam_obj

def camera_pose_for(angle_name):
    if not is_room:
        return (
            Vector((rcenter.x + rspan * 0.62, rcenter.y - rspan * 0.84, rmin[2] + rspan * 0.46)),
            rcenter,
            44.0,
            3.5,
        )
    if angle_name == "left":
        return (
            Vector((hmin[0] - 0.92, hmin[1] - 1.78, hmin[2] + 1.06)),
            Vector((hcenter.x + 0.12, hcenter.y + 0.15, hmin[2] + 0.42)),
            46.0,
            4.0,
        )
    if angle_name == "front":
        return (
            Vector((hcenter.x, hmin[1] - 2.38, hmin[2] + 1.02)),
            Vector((hcenter.x, hcenter.y + 0.05, hmin[2] + 0.52)),
            48.0,
            4.5,
        )
    if angle_name == "detail_chair":
        return (
            Vector((hmin[0] + 1.08, hmin[1] - 1.38, hmin[2] + 0.86)),
            Vector((hmin[0] + 0.46, hcenter.y + 0.02, hmin[2] + 0.42)),
            65.0,
            2.8,
        )
    if angle_name == "detail_desk":
        return (
            Vector((hmax[0] + 0.92, hmin[1] - 1.48, hmin[2] + 0.94)),
            Vector((hmax[0] - 0.58, hcenter.y + 0.20, hmin[2] + 0.52)),
            65.0,
            2.8,
        )
    if angle_name == "isometric":
        return (
            Vector((rcenter.x + rspan * 0.44, rcenter.y - rspan * 0.56, rmin[2] + rspan * 0.36)),
            Vector((hcenter.x, hcenter.y + 0.25, hmin[2] + 0.48)),
            42.0,
            5.6,
        )
    # "hero" editorial 3/4 focused on the modular furniture product set
    return (
        Vector((hmax[0] + 1.02, hmin[1] - 1.88, hmin[2] + 1.08)),
        Vector((hcenter.x - 0.08, hcenter.y + 0.16, hmin[2] + 0.44)),
        48.0,
        4.0,
    )

jobs = cfg["jobs"]
for idx, job in enumerate(jobs):
    angle_name = job["angle"]
    cam_pos, focus_pt, lens, fstop = camera_pose_for(angle_name)
    cam_data.lens = lens
    cam_data.dof.use_dof = bool(job.get("depth_of_field", False))
    cam_data.dof.focus_distance = (focus_pt - cam_pos).length
    cam_data.dof.aperture_fstop = fstop
    cam_obj.location = cam_pos
    cam_obj.rotation_euler = (focus_pt - cam_pos).to_track_quat("-Z", "Y").to_euler()

    draft_jpg = job.get("draft_jpg")
    if job.get("draft_preview") and draft_jpg:
        dw = int(job.get("draft_width_px", 800))
        dh = int(job.get("draft_height_px", 450))
        scene.render.resolution_x = dw
        scene.render.resolution_y = dh
        scene.render.resolution_percentage = 100
        scene.cycles.samples = 10
        scene.render.image_settings.file_format = "JPEG"
        scene.render.image_settings.quality = 82
        scene.render.filepath = draft_jpg
        bpy.ops.render.render(write_still=True)
        print(json.dumps({
            "event": "draft_ready",
            "index": idx,
            "angle": angle_name,
            "path": draft_jpg,
            "width_px": dw,
            "height_px": dh,
            "backend": chosen_backend,
        }), flush=True)

    scene.render.resolution_x = int(job["width_px"])
    scene.render.resolution_y = int(job["height_px"])
    scene.render.resolution_percentage = 100
    scene.cycles.samples = int(job["samples"])
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGB"
    scene.render.filepath = job["output_png"]
    bpy.ops.render.render(write_still=True)
    print(json.dumps({
        "event": "job_done",
        "index": idx,
        "angle": angle_name,
        "path": job["output_png"],
        "width_px": int(job["width_px"]),
        "height_px": int(job["height_px"]),
        "samples": int(job["samples"]),
        "backend": chosen_backend,
    }), flush=True)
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


def _emit_progress(
    cb: ProgressCallback | None,
    stage: str,
    progress: int,
    label: str,
    path: str | None = None,
    width_px: int | None = None,
    height_px: int | None = None,
) -> None:
    if cb is None:
        return
    try:
        cb(stage, progress, label, path, width_px, height_px)
    except Exception:
        pass


def render_gallery_cycles(
    *,
    scene_path: Path,
    renders_dir: Path,
    manager: AssetManager,
    angles: list[str],
    labels: list[str] | None = None,
    width_px: int = 2560,
    height_px: int = 1440,
    samples: int = 128,
    depth_of_field: bool = False,
    draft_preview: bool = True,
    on_progress: ProgressCallback | None = None,
    blender_path: Path | None = None,
) -> list[dict[str, object]]:
    """Import scene ONCE into Blender Cycles GPU and render one or more studio angles."""
    resolved_scene = scene_path.resolve(strict=True)
    blender = blender_path or find_blender_executable()
    hdri = ensure_studio_hdri(manager)

    renders_dir.mkdir(parents=True, exist_ok=True)
    renders_resolved = renders_dir.resolve()
    draft_w = 800
    draft_h = max(256, int(round(draft_w * height_px / max(width_px, 1))))

    jobs: list[dict[str, object]] = []
    job_labels: list[str] = []
    draft_paths: list[Path] = []
    for idx, angle in enumerate(angles):
        tok = secrets.token_hex(12)
        out_png = renders_resolved / f"studio-{tok}.png"
        draft_jpg = renders_resolved / f"draft-{tok}.jpg" if draft_preview else None
        if draft_jpg is not None:
            draft_paths.append(draft_jpg)
        lbl = (labels[idx] if labels and idx < len(labels) else f"Studio · {angle}")
        job_labels.append(lbl)
        jobs.append(
            {
                "angle": angle,
                "output_png": str(out_png),
                "draft_jpg": str(draft_jpg) if draft_jpg else None,
                "draft_preview": bool(draft_preview),
                "draft_width_px": draft_w,
                "draft_height_px": draft_h,
                "width_px": int(width_px),
                "height_px": int(height_px),
                "samples": int(samples),
                "depth_of_field": bool(depth_of_field),
            }
        )

    _emit_progress(on_progress, "rendering", 5, f"Menyiapkan {job_labels[0]}…")

    tail_lines: list[str] = []
    completed_shots: list[dict[str, object]] = []

    with tempfile.TemporaryDirectory(prefix="sket-cycles-") as tmp:
        tmp_dir = Path(tmp)
        script_file = tmp_dir / "render_studio.py"
        config_file = tmp_dir / "config.json"
        script_file.write_text(BLENDER_WORKER_SCRIPT, encoding="utf-8")
        config_file.write_text(
            json.dumps(
                {
                    "scene_path": str(resolved_scene),
                    "hdri_path": str(hdri.resolve()) if hdri else None,
                    "jobs": jobs,
                }
            ),
            encoding="utf-8",
        )

        proc = subprocess.Popen(
            [str(blender), "--background", "--python", str(script_file), "--", str(config_file)],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            encoding="utf-8",
            errors="replace",
            bufsize=1,
        )
        current_idx = 0
        draft_pushed = False
        last_pct = 8
        try:
            assert proc.stdout is not None
            for raw_line in proc.stdout:
                line = raw_line.strip()
                if not line:
                    continue
                tail_lines.append(line)
                if len(tail_lines) > 30:
                    tail_lines.pop(0)
                if line.startswith("{"):
                    try:
                        event = json.loads(line)
                        ev_type = event.get("event")
                        if ev_type == "draft_ready":
                            current_idx = int(event.get("index", current_idx))
                            draft_pushed = True
                            last_pct = 24
                            dp = Path(str(event["path"]))
                            if dp.is_file():
                                _emit_progress(
                                    on_progress,
                                    "rendering",
                                    24,
                                    f"Pratinjau awal {job_labels[current_idx]} · merender penuh…",
                                    str(dp),
                                    int(event["width_px"]),
                                    int(event["height_px"]),
                                )
                        elif ev_type == "job_done":
                            idx = int(event["index"])
                            out_p = Path(str(event["path"]))
                            backend = str(event.get("backend", "UNKNOWN"))
                            if out_p.is_file() and out_p.read_bytes().startswith(PNG_SIGNATURE):
                                _emit_progress(
                                    on_progress,
                                    "done",
                                    100,
                                    job_labels[idx],
                                    str(out_p),
                                    int(event["width_px"]),
                                    int(event["height_px"]),
                                )
                                completed_shots.append(
                                    {
                                        "path": str(out_p),
                                        "width_px": int(event["width_px"]),
                                        "height_px": int(event["height_px"]),
                                        "samples": int(event["samples"]),
                                        "angle": str(event["angle"]),
                                        "backend": backend,
                                        "engine": f"Blender Cycles ({backend})",
                                    }
                                )
                            draft_pushed = False
                            last_pct = 8
                        continue
                    except ValueError:
                        pass
                match = SAMPLE_RE.search(line)
                if match and (draft_pushed or not draft_preview):
                    done_s, total_s = int(match.group(1)), max(int(match.group(2)), 1)
                    pct = min(96, 25 + int((done_s / total_s) * 70))
                    if pct - last_pct >= 14:
                        last_pct = pct
                        lbl = job_labels[min(current_idx, len(job_labels) - 1)]
                        _emit_progress(
                            on_progress,
                            "rendering",
                            pct,
                            f"{lbl} · sampel {done_s}/{total_s}",
                        )
            timeout_sec = 240 + 180 * len(jobs)
            returncode = proc.wait(timeout=timeout_sec)
        except subprocess.TimeoutExpired as error:
            proc.kill()
            _emit_progress(on_progress, "error", 0, "Render studio melewati batas waktu.")
            raise AssetError(
                "render_failed", f"Blender Cycles timed out after {timeout_sec}s."
            ) from error
        finally:
            for dp in draft_paths:
                dp.unlink(missing_ok=True)

        if returncode != 0:
            _emit_progress(on_progress, "error", 0, "Render studio gagal.")
            raise AssetError(
                "render_failed",
                f"Blender Cycles exited with code {returncode}: {' '.join(tail_lines[-6:])}",
            )

    if len(completed_shots) != len(jobs):
        raise AssetError("render_failed", "Blender completed without producing all expected PNGs.")

    return completed_shots


def render_scene_cycles(
    *,
    scene_path: Path,
    renders_dir: Path,
    manager: AssetManager,
    width_px: int = 2560,
    height_px: int = 1440,
    samples: int = 128,
    angle: str = "hero",
    depth_of_field: bool = False,
    draft_preview: bool = True,
    on_progress: ProgressCallback | None = None,
    shot_label: str | None = None,
    blender_path: Path | None = None,
) -> dict[str, object]:
    """Run headless Blender Cycles render for one angle with live draft/progress streaming."""
    shots = render_gallery_cycles(
        scene_path=scene_path,
        renders_dir=renders_dir,
        manager=manager,
        angles=[angle],
        labels=[shot_label] if shot_label else None,
        width_px=width_px,
        height_px=height_px,
        samples=samples,
        depth_of_field=depth_of_field,
        draft_preview=draft_preview,
        on_progress=on_progress,
        blender_path=blender_path,
    )
    return shots[0]
