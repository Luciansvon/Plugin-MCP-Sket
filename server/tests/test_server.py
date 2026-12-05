import base64
import struct
import zlib
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import IsolatedAsyncioTestCase

from mcp import Client
from sketchup_mcp.assets import AssetManager
from sketchup_mcp.bridge import BridgeError
from sketchup_mcp.credentials import CredentialStore
from sketchup_mcp.gltf_packer import GLB_MAGIC, GLB_VERSION
from sketchup_mcp.server import create_server

MODEL_ID = "0123456789abcdef0123456789abcdef"
GROUP = {
    "id": "42",
    "name": "Leg",
    "material": None,
    "bounds_mm": {"min": [0, 0, 0], "max": [20, 20, 30]},
}
MATERIAL = {"name": "Red", "color_hex": "#FF0000", "opacity": 1.0}
TEXTURED_MATERIAL = {
    "name": "OakTex",
    "color_hex": "#FFFFFF",
    "opacity": 1.0,
    "textured": True,
    "pbr": True,
    "width_mm": 1000.0,
    "height_mm": 1000.0,
}
RESULTS = {
    "get_model_info": {
        "model_id": MODEL_ID,
        "title": "",
        "sketchup_version": "25.0.0",
        "editing_group": False,
        "units": "mm",
        "read_only": False,
    },
    "list_groups": {"model_id": MODEL_ID, "groups": [GROUP], "next_offset": None},
    "create_box": GROUP,
    "create_cylinder": GROUP,
    "create_polygon": GROUP,
    "move_group": GROUP,
    "rotate_group": GROUP,
    "scale_group": GROUP,
    "duplicate_group": {"model_id": MODEL_ID, "groups": [GROUP]},
    "rename_group": {**GROUP, "name": "Foot"},
    "delete_group": {"id": "42", "deleted": True},
    "create_material": MATERIAL,
    "create_textured_material": TEXTURED_MATERIAL,
    "apply_material": {**GROUP, "material": "Red"},
    "list_materials": {"model_id": MODEL_ID, "materials": [MATERIAL], "next_offset": None},
    "import_asset": GROUP,
    "export_model": {"path": r"C:\renders\scene.usdz", "format": "usdz", "bytes": 4096},
    "get_selection": {"model_id": MODEL_ID, "groups": [GROUP], "total_selected": 1},
    "select_group": GROUP,
    "select_groups": {"model_id": MODEL_ID, "groups": [GROUP], "total_selected": 1},
    "new_model": {
        "model_id": MODEL_ID,
        "title": "Untitled",
        "sketchup_version": "27.0.277",
        "editing_group": False,
        "units": "mm",
        "read_only": False,
        "created": True,
        "cleared_entities": 0,
    },
    "close_model": {
        "closed": True,
        "active_model_id": MODEL_ID,
        "active_title": "produk-TA",
    },
    "set_camera": {"view": "isometric", "perspective": False},
    "render_view": {
        "path": r"C:\renders\test.png",
        "width_px": 1280,
        "height_px": 960,
    },
    "push_render_preview": {
        "shown": True,
        "stage": "rendering",
        "progress": 0,
        "label": "Render studio",
        "path": None,
        "width_px": None,
        "height_px": None,
    },
    "undo": {"model_id": MODEL_ID, "undone": True},
    "run_batch": {"model_id": MODEL_ID, "name": "Table", "results": [GROUP]},
    "list_ecosystem_plugins": {
        "model_id": MODEL_ID,
        "plugins": [
            {
                "id": "pulgin_namer",
                "name": "Sket Namer",
                "version": "0.4.0",
                "description": "Namer & HUD",
                "tools": [
                    {
                        "name": "health_scan",
                        "description": "Scan model",
                        "writes_model": False,
                        "parameters": {},
                    }
                ],
            }
        ],
    },
    "call_plugin_tool": {
        "model_id": MODEL_ID,
        "plugin_id": "pulgin_namer",
        "tool_name": "health_scan",
        "result": {"ok": True, "status": "sehat"},
    },
    "reload_ecosystem_plugins": {
        "model_id": MODEL_ID,
        "results": [
            {
                "id": "pulgin_namer",
                "name": "Sket Namer",
                "status": "reloaded",
                "files_loaded": 12,
                "version": "0.6.0",
                "reason": None,
            }
        ],
    },
    "open_plugin_panel": {
        "model_id": MODEL_ID,
        "plugin_id": "palette_craft_su",
        "opened": True,
    },
}
BOX = {"name": "Leg", "width_mm": 20, "depth_mm": 20, "height_mm": 30}
BATCH_STEP = {
    "command": "create_box",
    "arguments": {"name": "Leg", "width_mm": 20, "depth_mm": 20, "height_mm": 30},
}
CALLS = {
    "get_model_info": ({}, {}),
    "list_groups": ({}, {"limit": 50, "offset": 0}),
    "create_box": (BOX, {"origin_mm": [0, 0, 0]}),
    "create_cylinder": (
        {"name": "Leg", "radius_mm": 10, "height_mm": 30},
        {"origin_mm": [0, 0, 0], "segments": 32},
    ),
    "create_polygon": (
        {"name": "LTop", "points_mm": [[0, 0], [100, 0], [100, 50], [0, 50]], "height_mm": 20},
        {"origin_mm": [0, 0, 0]},
    ),
    "move_group": ({"group_id": "42", "delta_mm": [-7, 2, 3]}, {}),
    "rotate_group": ({"group_id": "42", "axis": "z", "angle_deg": 45}, {}),
    "scale_group": ({"group_id": "42", "factors": [1.5, 1.0, 2.0]}, {}),
    "duplicate_group": ({"group_id": "42"}, {"delta_mm": [0, 0, 0], "count": 1}),
    "rename_group": ({"group_id": "42", "name": "Foot"}, {}),
    "delete_group": ({"group_id": "42"}, {}),
    "create_material": ({"name": "Red", "color_hex": "#FF0000"}, {"opacity": 1.0}),
    "apply_material": ({"group_id": "42", "material_name": "Red"}, {}),
    "list_materials": ({}, {"limit": 50, "offset": 0}),
    "get_selection": ({}, {}),
    "select_group": ({"group_id": "42"}, {"zoom": False}),
    "select_groups": ({"group_ids": ["42"]}, {"zoom": False}),
    "new_model": ({}, {"clear_template": True}),
    "close_model": ({}, {"ignore_changes": True}),
    "set_camera": ({}, {"view": "isometric", "perspective": False}),
    "render_view": ({}, {"width_px": 1280, "height_px": 960, "transparent": False}),
    "undo": ({}, {}),
    "run_batch": ({"steps": [BATCH_STEP]}, {"name": "MCP Batch"}),
    "list_ecosystem_plugins": ({}, {}),
    "reload_ecosystem_plugins": ({}, {"plugin_ids": None}),
    "open_plugin_panel": ({"plugin_id": "palette_craft_su"}, {}),
}


def make_png(width: int = 128, height: int = 128) -> bytes:
    def chunk(name: bytes, data: bytes) -> bytes:
        return struct.pack("!I", len(data)) + name + data + struct.pack("!I", zlib.crc32(name + data))

    ihdr = struct.pack("!IIBBBBB", width, height, 8, 2, 0, 0, 0)
    raw = b"\x00" + b"\x10\x40\x80" * width
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw * height)) + chunk(b"IEND", b"")


class FakeBridge:
    def __init__(self):
        self.calls = []
        self.results = {key: value.copy() if isinstance(value, dict) else value for key, value in RESULTS.items()}
        self.error = None

    async def call(self, command, arguments):
        self.calls.append((command, arguments))
        if self.error is not None:
            raise self.error
        return self.results[command]


class ToolTests(IsolatedAsyncioTestCase):
    def setUp(self):
        self.temp_dir = TemporaryDirectory(prefix="sketchup-mcp-state-")
        self.addCleanup(self.temp_dir.cleanup)
        self.store = CredentialStore(Path(self.temp_dir.name))
        self.asset_file = self.store.assets_root() / "local" / "chair.glb"
        self.asset_file.write_bytes(struct.pack("<III", GLB_MAGIC, GLB_VERSION, 12))
        self.texture_file = self.store.assets_root() / "local" / "oak.png"
        self.texture_file.write_bytes(make_png(16, 16))
        self.bridge = FakeBridge()
        self.manager = AssetManager(self.store)
        self.server = create_server(self.bridge, self.manager)

    def bridge_calls_spec(self):
        return {
            **CALLS,
            "import_asset": (
                {"file_path": str(self.asset_file.resolve()), "name": "Chair"},
                {"origin_mm": [0, 0, 0], "rotation_z_deg": 0.0},
            ),
            "create_textured_material": (
                {"name": "OakTex", "diffuse_path": str(self.texture_file.resolve())},
                {"width_mm": 1000.0, "height_mm": 1000.0, "opacity": 1.0, "overwrite": False},
            ),
            "export_model": ({}, {"format": "usdz"}),
            "push_render_preview": (
                {},
                {"stage": "rendering", "progress": 0, "label": "Render studio"},
            ),
        }

    async def test_tool_schemas_and_annotations(self):
        async with Client(self.server, raise_exceptions=True) as client:
            listing = await client.list_tools()
        tools = {tool.name: tool for tool in listing.tools}
        calls_spec = self.bridge_calls_spec()
        asset_tools = {
            "configure_asset_providers",
            "connect_sketchfab",
            "search_3d_assets",
            "import_3d_asset",
            "search_textures",
            "apply_external_texture",
            "render_studio_cycles",
            "render_studio_gallery",
            "call_plugin_tool",
            "namer_inspect_object",
            "namer_rename",
            "namer_set_visibility",
            "namer_focus_object",
            "namer_health_scan",
            "bom_scan",
            "bom_update_settings",
            "bom_export_csv",
        }
        self.assertEqual(tools.keys(), calls_spec.keys() | asset_tools)
        read_only_tools = {
            "get_model_info",
            "list_groups",
            "list_materials",
            "get_selection",
            "export_model",
            "search_3d_assets",
            "search_textures",
            "list_ecosystem_plugins",
            "namer_inspect_object",
            "namer_health_scan",
            "bom_scan",
        }
        open_world_tools = {
            "connect_sketchfab",
            "search_3d_assets",
            "import_3d_asset",
            "search_textures",
            "apply_external_texture",
        }
        for name, tool in tools.items():
            with self.subTest(tool=name):
                self.assertTrue(tool.description)
                self.assertEqual(bool(tool.annotations.open_world_hint), name in open_world_tools)
                self.assertEqual(tool.annotations.read_only_hint, name in read_only_tools)
        for name, (required, optional) in calls_spec.items():
            with self.subTest(bridge_tool=name):
                tool = tools[name]
                fields = required.keys() | ({"model_id"} if name != "get_model_info" else set())
                self.assertEqual(set(tool.input_schema.get("required", [])), fields)
                extra_inputs = {
                    "render_view": {"include_image"},
                    "rotate_group": {"pivot_mm"},
                    "scale_group": {"pivot_mm"},
                    "duplicate_group": {"name_prefix"},
                    "import_asset": {"target_height_mm"},
                    "push_render_preview": {"path", "width_px", "height_px"},
                    "create_textured_material": {
                        "normal_path",
                        "roughness_path",
                        "ao_path",
                        "metallic_path",
                    },
                }.get(name, set())
                self.assertEqual(
                    tool.input_schema["properties"].keys(),
                    fields | optional.keys() | extra_inputs,
                )
                for field, default in optional.items():
                    self.assertEqual(tool.input_schema["properties"][field]["default"], default)
                if name != "render_view":
                    self.assertEqual(tool.output_schema["properties"].keys(), RESULTS[name].keys())
        self.assertTrue(tools["move_group"].annotations.destructive_hint)
        self.assertFalse(tools["move_group"].annotations.idempotent_hint)
        self.assertFalse(tools["render_view"].annotations.destructive_hint)

    async def test_all_tools_return_structured_results_and_forward_arguments(self):
        calls_spec = self.bridge_calls_spec()
        async with Client(self.server, raise_exceptions=True) as client:
            for name, (required, optional) in calls_spec.items():
                with self.subTest(tool=name):
                    args = {**required}
                    if name != "get_model_info":
                        args["model_id"] = MODEL_ID
                    result = await client.call_tool(name, args)
                    self.assertFalse(result.is_error, result.content)
                    self.assertEqual(result.structured_content, RESULTS[name])
                    self.assertEqual(self.bridge.calls[-1], (name, {**args, **optional}))

    async def test_render_view_attaches_image_content_when_png_exists(self):
        with TemporaryDirectory(prefix="sketchup-mcp-img-") as folder:
            png_path = Path(folder) / "preview.png"
            png_bytes = make_png(128, 128)
            png_path.write_bytes(png_bytes)
            self.bridge.results["render_view"] = {
                "path": str(png_path),
                "width_px": 128,
                "height_px": 128,
            }
            async with Client(self.server, raise_exceptions=True) as client:
                with_image = await client.call_tool("render_view", {"model_id": MODEL_ID})
                without_image = await client.call_tool(
                    "render_view", {"model_id": MODEL_ID, "include_image": False}
                )
            self.assertFalse(with_image.is_error)
            self.assertEqual([item.type for item in with_image.content], ["text", "image"])
            self.assertEqual(with_image.content[1].mime_type, "image/png")
            self.assertEqual(base64.b64decode(with_image.content[1].data), png_bytes)
            self.assertEqual([item.type for item in without_image.content], ["text"])

    async def test_invalid_argument_does_not_reach_bridge(self):
        invalid = [
            ("list_groups", {"limit": 101}),
            ("list_groups", {"offset": -1}),
            ("create_box", {**BOX, "width_mm": True}),
            ("create_box", {**BOX, "width_mm": "20"}),
            ("create_box", {**BOX, "height_mm": 100_001}),
            ("create_box", {**BOX, "origin_mm": [1, 2]}),
            ("create_box", {**BOX, "origin_mm": [1, 2, 1_000_001]}),
            ("create_box", {**BOX, "name": "bad\x00name"}),
            ("create_cylinder", {"name": "Leg", "radius_mm": 1, "height_mm": 10, "segments": 7}),
            ("create_polygon", {"name": "Tri", "points_mm": [[0, 0], [10, 0]], "height_mm": 10}),
            ("move_group", {"group_id": "group_42", "delta_mm": [0, 0, 0]}),
            ("rotate_group", {"group_id": "42", "axis": "w", "angle_deg": 45}),
            ("rotate_group", {"group_id": "42", "axis": "z", "angle_deg": 400}),
            ("scale_group", {"group_id": "42", "factors": [0.001, 1, 1]}),
            ("duplicate_group", {"group_id": "42", "count": 21}),
            ("rename_group", {"group_id": "42", "name": ""}),
            ("create_material", {"name": "Red", "color_hex": "#F0A"}),
            ("create_material", {"name": "Red", "color_hex": "#FF0000", "opacity": 1.1}),
            ("set_camera", {"view": "bottom"}),
            ("set_camera", {"model_id": "other"}),
            ("render_view", {"width_px": 127}),
            ("render_view", {"transparent": "false"}),
            ("run_batch", {"steps": []}),
            ("select_groups", {"group_ids": ["bad"]}),
            ("open_plugin_panel", {"plugin_id": "BAD!"}),
        ]
        async with Client(self.server, raise_exceptions=True) as client:
            for name, args in invalid:
                with self.subTest(tool=name, arguments=args):
                    result = await client.call_tool(name, {"model_id": MODEL_ID, **args})
                    self.assertTrue(result.is_error, result.content)
        self.assertEqual(self.bridge.calls, [])

    async def test_bridge_error_keeps_code_and_recovery_message(self):
        self.bridge.error = BridgeError("model_changed", "Call get_model_info again.")
        async with Client(self.server, raise_exceptions=True) as client:
            result = await client.call_tool("set_camera", {"model_id": MODEL_ID})
        self.assertTrue(result.is_error)
        self.assertIsNone(result.structured_content)
        self.assertIn("model_changed: Call get_model_info again.", result.content[0].text)

    async def test_invalid_bridge_result_is_reported_without_coercing_it(self):
        self.bridge.results["render_view"] = {**RESULTS["render_view"], "width_px": "1280"}
        async with Client(self.server, raise_exceptions=True) as client:
            result = await client.call_tool("render_view", {"model_id": MODEL_ID})
        self.assertTrue(result.is_error)
        self.assertIsNone(result.structured_content)
        self.assertIn("invalid_bridge_result", result.content[0].text)

    async def test_ecosystem_and_namer_tools_forward_to_plugin_registry(self):
        async with Client(self.server, raise_exceptions=True) as client:
            res_call = await client.call_tool(
                "call_plugin_tool",
                {
                    "model_id": MODEL_ID,
                    "plugin_id": "pulgin_namer",
                    "tool_name": "health_scan",
                },
            )
            self.assertFalse(res_call.is_error, res_call.content)
            self.assertEqual(
                self.bridge.calls[-1],
                (
                    "call_plugin_tool",
                    {
                        "model_id": MODEL_ID,
                        "plugin_id": "pulgin_namer",
                        "tool_name": "health_scan",
                        "arguments": {},
                    },
                ),
            )

            await client.call_tool(
                "namer_inspect_object",
                {"model_id": MODEL_ID, "entity_path": "12.45"},
            )
            self.assertEqual(
                self.bridge.calls[-1],
                (
                    "call_plugin_tool",
                    {
                        "model_id": MODEL_ID,
                        "plugin_id": "pulgin_namer",
                        "tool_name": "inspect_object",
                        "arguments": {"entity_path": "12.45"},
                    },
                ),
            )

            await client.call_tool(
                "namer_rename",
                {
                    "model_id": MODEL_ID,
                    "group_id": "42",
                    "prefix": "Kaki_",
                    "index": 3,
                    "digits": 2,
                },
            )
            self.assertEqual(
                self.bridge.calls[-1][1]["tool_name"],
                "rename_sequence",
            )
            self.assertEqual(
                self.bridge.calls[-1][1]["arguments"],
                {"index": 3, "digits": 2, "group_id": "42", "prefix": "Kaki_"},
            )

            await client.call_tool(
                "namer_rename",
                {
                    "model_id": MODEL_ID,
                    "entity_paths": ["12.45", "12.46"],
                    "pattern": "[Kategori]_[Urut]",
                    "category": "Laci",
                },
            )
            self.assertEqual(self.bridge.calls[-1][1]["tool_name"], "batch_rename")

            await client.call_tool(
                "namer_rename",
                {
                    "model_id": MODEL_ID,
                    "entity_path": "12.45",
                    "pattern": "[Kategori]_[Urut]",
                    "category": "Pintu",
                },
            )
            self.assertEqual(self.bridge.calls[-1][1]["tool_name"], "batch_rename")
            self.assertEqual(
                self.bridge.calls[-1][1]["arguments"],
                {
                    "start_index": 1,
                    "digits": 2,
                    "entity_paths": ["12.45"],
                    "pattern": "[Kategori]_[Urut]",
                    "category": "Pintu",
                },
            )

            await client.call_tool(
                "namer_rename",
                {
                    "model_id": MODEL_ID,
                    "group_id": "42",
                    "pattern": "[Kategori]_[Urut]",
                },
            )
            self.assertEqual(self.bridge.calls[-1][1]["tool_name"], "batch_rename")
            self.assertEqual(
                self.bridge.calls[-1][1]["arguments"],
                {
                    "start_index": 1,
                    "digits": 2,
                    "group_ids": ["42"],
                    "pattern": "[Kategori]_[Urut]",
                },
            )

            await client.call_tool(
                "namer_set_visibility",
                {"model_id": MODEL_ID, "entity_path": "12.45", "state": "ghost"},
            )
            self.assertEqual(
                self.bridge.calls[-1][1]["arguments"],
                {"entity_path": "12.45", "state": "ghost"},
            )

            await client.call_tool(
                "namer_set_visibility",
                {"model_id": MODEL_ID, "unhide_all": True},
            )
            self.assertEqual(
                self.bridge.calls[-1][1]["tool_name"],
                "unhide_all_deep",
            )

            await client.call_tool(
                "namer_focus_object",
                {"model_id": MODEL_ID, "entity_path": "12.45"},
            )
            self.assertEqual(
                self.bridge.calls[-1][1]["tool_name"],
                "focus_object",
            )

            await client.call_tool("namer_health_scan", {"model_id": MODEL_ID})
            self.assertEqual(
                self.bridge.calls[-1][1]["tool_name"],
                "health_scan",
            )

            bad = await client.call_tool(
                "call_plugin_tool",
                {
                    "model_id": MODEL_ID,
                    "plugin_id": "Invalid-ID!",
                    "tool_name": "health_scan",
                },
            )
            self.assertTrue(bad.is_error)

            await client.call_tool(
                "bom_scan",
                {"model_id": MODEL_ID, "scope": "model", "summary_only": True},
            )
            self.assertEqual(
                self.bridge.calls[-1],
                (
                    "call_plugin_tool",
                    {
                        "model_id": MODEL_ID,
                        "plugin_id": "bima_bom",
                        "tool_name": "scan_bom",
                        "arguments": {"scope": "model", "summary_only": True},
                    },
                ),
            )

            await client.call_tool(
                "bom_update_settings",
                {
                    "model_id": MODEL_ID,
                    "margin_pct": 25.0,
                    "extra_cost": 150000,
                    "prices": {"panel:Multipleks:18": 290000},
                    "scope": "model",
                },
            )
            self.assertEqual(self.bridge.calls[-1][1]["plugin_id"], "bima_bom")
            self.assertEqual(self.bridge.calls[-1][1]["tool_name"], "update_settings")
            self.assertEqual(
                self.bridge.calls[-1][1]["arguments"],
                {
                    "save_to_model": True,
                    "margin_pct": 25.0,
                    "extra_cost": 150000,
                    "prices": {"panel:Multipleks:18": 290000},
                    "scope": "model",
                },
            )

            await client.call_tool(
                "bom_export_csv",
                {"model_id": MODEL_ID, "view": "quotation", "scope": "model"},
            )
            self.assertEqual(
                self.bridge.calls[-1][1]["tool_name"],
                "export_csv",
            )
            self.assertEqual(
                self.bridge.calls[-1][1]["arguments"],
                {"view": "quotation", "scope": "model"},
            )

            bad_bom = await client.call_tool(
                "bom_export_csv",
                {"model_id": MODEL_ID, "view": "unknown_view"},
            )
            self.assertTrue(bad_bom.is_error)

            await client.call_tool(
                "reload_ecosystem_plugins",
                {"model_id": MODEL_ID, "plugin_ids": ["pulgin_namer"]},
            )
            self.assertEqual(
                self.bridge.calls[-1],
                (
                    "reload_ecosystem_plugins",
                    {"model_id": MODEL_ID, "plugin_ids": ["pulgin_namer"]},
                ),
            )
