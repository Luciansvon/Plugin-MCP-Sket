"""Unit tests for credentials persistence, glTF->GLB packing, asset APIs, and MCP integration."""

from __future__ import annotations

import io
import json
import struct
import time
import urllib.parse
import zipfile
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import IsolatedAsyncioTestCase, TestCase

from mcp import Client
from sketchup_mcp.assets import AssetManager
from sketchup_mcp.credentials import AssetError, CredentialStore
from sketchup_mcp.gltf_packer import (
    CHUNK_BIN,
    CHUNK_JSON,
    GLB_MAGIC,
    GLB_VERSION,
    is_valid_glb,
    pack_gltf_to_glb,
)
from sketchup_mcp.server import create_server

MODEL_ID = "0123456789abcdef0123456789abcdef"


def make_tiny_png() -> bytes:
    return b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x02\x00\x00\x00\x90wS\xde\x00\x00\x00\x00IEND\xaeB`\x82"


def make_zip(entries: dict[str, bytes]) -> bytes:
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as archive:
        for name, data in entries.items():
            archive.writestr(name, data)
    return buf.getvalue()


class FakeBridge:
    def __init__(self) -> None:
        self.calls: list[tuple[str, dict[str, object]]] = []

    async def call(self, command: str, arguments: dict[str, object]) -> dict[str, object]:
        self.calls.append((command, arguments))
        if command == "import_asset":
            return {
                "id": "99",
                "name": str(arguments["name"]),
                "material": None,
                "bounds_mm": {"min": [0, 0, 0], "max": [400, 400, 800]},
            }
        if command == "create_textured_material":
            return {
                "name": str(arguments["name"]),
                "color_hex": "#FFFFFF",
                "opacity": 1.0,
                "textured": True,
                "pbr": bool(arguments.get("roughness_path") or arguments.get("normal_path")),
                "width_mm": float(arguments["width_mm"]),  # type: ignore[arg-type]
                "height_mm": float(arguments["height_mm"]),  # type: ignore[arg-type]
            }
        if command == "apply_material":
            return {
                "id": str(arguments["group_id"]),
                "name": "Floor",
                "material": str(arguments["material_name"]),
                "bounds_mm": {"min": [0, 0, 0], "max": [3000, 3000, 50]},
            }
        raise AssertionError(f"Unexpected command {command}")


class CredentialAndPackerTests(TestCase):
    def test_credentials_persist_and_mask_secrets_in_status(self) -> None:
        with TemporaryDirectory(prefix="sket-cred-") as tmp:
            root = Path(tmp)
            extra = root / "custom_skp"
            extra.mkdir()

            store = CredentialStore(root)
            status = store.configure(
                poly_pizza_api_key="pizza-secret-123",
                sketchfab_client_id="sf-id",
                sketchfab_client_secret="sf-secret",
                add_local_dir=str(extra),
            )
            self.assertTrue(status["polypizza"]["ready"])
            self.assertTrue(status["sketchfab"]["oauth_configured"])
            self.assertFalse(status["sketchfab"]["download_ready"])
            self.assertIn(str(extra.resolve()), status["local"]["extra_dirs"])
            self.assertNotIn("pizza-secret-123", json.dumps(status))
            self.assertNotIn("sf-secret", json.dumps(status))

            reloaded = CredentialStore(root)
            loaded = reloaded.load()
            self.assertEqual(loaded["poly_pizza"]["api_key"], "pizza-secret-123")
            self.assertEqual(loaded["sketchfab"]["client_secret"], "sf-secret")

            outside = Path(tmp).parent / "outside.glb"
            with self.assertRaises(AssetError) as ctx:
                reloaded.validate_allowed_path(str(outside))
            self.assertIn(ctx.exception.code, ("path_not_allowed", "file_not_found"))

    def test_pack_gltf_to_glb_embeds_buffers_and_textures_cleanly(self) -> None:
        with TemporaryDirectory(prefix="sket-pack-") as tmp:
            src = Path(tmp) / "src"
            (src / "textures").mkdir(parents=True)
            bin_bytes = b"\x01\x02\x03\x04\x05"  # intentionally non-4-byte length
            png_bytes = make_tiny_png()
            (src / "mesh.bin").write_bytes(bin_bytes)
            (src / "textures" / "leaf.png").write_bytes(png_bytes)

            gltf_doc = {
                "asset": {"version": "2.0"},
                "buffers": [{"uri": "mesh.bin", "byteLength": len(bin_bytes)}],
                "bufferViews": [{"buffer": 0, "byteOffset": 0, "byteLength": len(bin_bytes)}],
                "images": [{"uri": "textures/leaf.png"}],
            }
            gltf_path = src / "plant.gltf"
            gltf_path.write_text(json.dumps(gltf_doc), encoding="utf-8")

            glb_path = Path(tmp) / "out" / "plant.glb"
            pack_gltf_to_glb(gltf_path, glb_path)
            self.assertTrue(is_valid_glb(glb_path))

            raw = glb_path.read_bytes()
            magic, version, total_len = struct.unpack_from("<III", raw, 0)
            self.assertEqual((magic, version, total_len), (GLB_MAGIC, GLB_VERSION, len(raw)))
            json_len, json_type = struct.unpack_from("<II", raw, 12)
            self.assertEqual(json_type, CHUNK_JSON)
            self.assertEqual(json_len % 4, 0)
            embedded = json.loads(raw[20 : 20 + json_len].decode("utf-8"))
            self.assertEqual(len(embedded["bufferViews"]), 2)
            self.assertNotIn("uri", embedded["images"][0])
            self.assertEqual(embedded["images"][0]["bufferView"], 1)
            self.assertEqual(embedded["images"][0]["mimeType"], "image/png")

            bin_header = 20 + json_len
            bin_len, bin_type = struct.unpack_from("<II", raw, bin_header)
            self.assertEqual(bin_type, CHUNK_BIN)
            self.assertEqual(bin_len % 4, 0)
            bin_chunk = raw[bin_header + 8 :]
            self.assertEqual(bin_chunk[:5], bin_bytes)
            img_view = embedded["bufferViews"][1]
            self.assertEqual(img_view["byteOffset"] % 4, 0)
            self.assertEqual(
                bin_chunk[img_view["byteOffset"] : img_view["byteOffset"] + img_view["byteLength"]],
                png_bytes,
            )


class AssetProvidersAndServerTests(IsolatedAsyncioTestCase):
    def setUp(self) -> None:
        self.temp = TemporaryDirectory(prefix="sket-assets-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.store = CredentialStore(self.root)
        self.requests: list[str] = []
        self.sketchfab_calls = 0

        self.gltf_bytes = json.dumps(
            {
                "asset": {"version": "2.0"},
                "buffers": [{"uri": "model.bin", "byteLength": 4}],
                "bufferViews": [{"buffer": 0, "byteOffset": 0, "byteLength": 4}],
                "images": [{"uri": "textures/diff.png"}],
            }
        ).encode("utf-8")
        self.bin_bytes = b"\x00\x01\x02\x03"
        self.png_bytes = make_tiny_png()
        self.acg_zip = make_zip(
            {
                "Wood049_1K-JPG_Color.jpg": b"\xff\xd8\xff\xe0color",
                "Wood049_1K-JPG_NormalGL.jpg": b"\xff\xd8\xff\xe0normal",
                "Wood049_1K-JPG_Roughness.jpg": b"\xff\xd8\xff\xe0rough",
            }
        )
        self.sf_zip = make_zip(
            {
                "scene.gltf": self.gltf_bytes,
                "model.bin": self.bin_bytes,
                "textures/diff.png": self.png_bytes,
            }
        )

    def _mock_get(self, url: str, headers: dict[str, str]) -> tuple[int, bytes]:
        self.requests.append(url)
        if url == "https://api.polyhaven.com/assets?t=models":
            return 200, json.dumps(
                {
                    "monstera_pot": {
                        "name": "Monstera Pot",
                        "tags": ["plant", "indoor"],
                        "categories": ["plants"],
                        "dimensions": [450.0, 450.0, 820.0],
                        "polycount": 2100,
                        "download_count": 500,
                        "thumbnail_url": "https://cdn.polyhaven.com/thumb.png",
                    }
                }
            ).encode()
        if url == "https://api.polyhaven.com/files/monstera_pot":
            return 200, json.dumps(
                {
                    "gltf": {
                        "1k": {
                            "gltf": {
                                "url": "https://dl.polyhaven.org/monstera_pot.gltf",
                                "include": {
                                    "model.bin": {"url": "https://dl.polyhaven.org/model.bin"},
                                    "textures/diff.png": {"url": "https://dl.polyhaven.org/diff.png"},
                                },
                            }
                        }
                    }
                }
            ).encode()
        if url == "https://dl.polyhaven.org/monstera_pot.gltf":
            return 200, self.gltf_bytes
        if url == "https://dl.polyhaven.org/model.bin":
            return 200, self.bin_bytes
        if url == "https://dl.polyhaven.org/diff.png":
            return 200, self.png_bytes
        if url.startswith("https://ambientcg.com/api/v2/full_json"):
            return 200, json.dumps(
                {
                    "foundAssets": [
                        {
                            "assetId": "Wood049",
                            "displayName": "Wood 049",
                            "dimensionX": 80,
                            "dimensionY": 80,
                            "tags": ["oak", "wood"],
                            "previewImage": {"256-PNG": "https://ambientcg.com/p.png"},
                            "downloadFolders": {
                                "default": {
                                    "downloadFiletypeCategories": {
                                        "zip": {
                                            "downloads": [
                                                {
                                                    "attribute": "1K-JPG",
                                                    "downloadLink": "https://ambientcg.com/get?file=Wood049_1K-JPG.zip",
                                                }
                                            ]
                                        }
                                    }
                                }
                            },
                        }
                    ]
                }
            ).encode()
        if url == "https://ambientcg.com/get?file=Wood049_1K-JPG.zip":
            return 200, self.acg_zip
        if url.startswith("https://api.poly.pizza/v1.1/search/"):
            if headers.get("x-auth-token") != "pizza-key":
                return 401, b"unauthorized"
            return 200, json.dumps(
                {"results": [{"ID": "pp123", "Title": "Cute Mug", "Category": "Props", "Tris": 420}]}
            ).encode()
        if url == "https://api.poly.pizza/v1.1/model/pp123":
            return 200, json.dumps({"ID": "pp123", "Download": "https://cdn.poly.pizza/pp123.glb"}).encode()
        if url == "https://cdn.poly.pizza/pp123.glb":
            return 200, struct.pack("<IIIIII", GLB_MAGIC, 2, 24, 4, CHUNK_JSON, 0x20207D7B)
        if url.startswith("https://api.sketchfab.com/v3/models?"):
            return 200, json.dumps(
                {"results": [{"uid": "sf999", "name": "Nordic Lamp", "faceCount": 900, "tags": [{"name": "lamp"}]}]}
            ).encode()
        if url == "https://api.sketchfab.com/v3/models/sf999/download":
            self.sketchfab_calls += 1
            if headers.get("Authorization") == "Bearer expired-token":
                return 401, b"expired"
            if headers.get("Authorization") == "Bearer fresh-token":
                return 200, json.dumps({"gltf": {"url": "https://dl.sketchfab.com/sf999.zip"}}).encode()
            return 401, b"bad auth"
        if url == "https://dl.sketchfab.com/sf999.zip":
            return 200, self.sf_zip
        return 404, b"not found"

    def _mock_post(self, url: str, data: bytes, headers: dict[str, str]) -> tuple[int, bytes]:
        if url == "https://sketchfab.com/oauth2/token/":
            params = urllib.parse.parse_qs(data.decode("utf-8"))
            if params.get("grant_type") == ["refresh_token"]:
                return 200, json.dumps(
                    {"access_token": "fresh-token", "refresh_token": "refresh-2", "expires_in": 3600}
                ).encode()
        return 400, b"bad request"

    def test_zip_slip_archive_is_blocked(self) -> None:
        bad_zip = self.root / "evil.zip"
        bad_zip.write_bytes(make_zip({"../../evil.txt": b"oops"}))
        manager = AssetManager(self.store, http_get=self._mock_get, http_post=self._mock_post)
        self._mock_post  # referenced
        from sketchup_mcp.assets import _safe_extract_zip

        with self.assertRaises(AssetError) as ctx:
            _safe_extract_zip(bad_zip, self.root / "out")
        self.assertEqual(ctx.exception.code, "unsafe_archive")
        _ = manager

    async def test_unified_search_import_and_pbr_texture_tools(self) -> None:
        local_skp = self.store.assets_root() / "local" / "Nordic Chair.skp"
        local_skp.write_bytes(b"SKP-MOCK")

        bridge = FakeBridge()
        manager = AssetManager(self.store, http_get=self._mock_get, http_post=self._mock_post)
        server = create_server(bridge, manager)

        async with Client(server, raise_exceptions=True) as client:
            # 1. Search before Poly Pizza key -> returns local, polyhaven, sketchfab + non-fatal warning
            found = await client.call_tool("search_3d_assets", {"query": "", "provider": "all", "limit": 6})
            self.assertFalse(found.is_error, found.content)
            providers = {item["provider"] for item in found.structured_content["results"]}
            self.assertTrue({"local", "polyhaven", "sketchfab"}.issubset(providers))
            self.assertEqual(len(found.structured_content["warnings"]), 1)

            # 2. Configure Poly Pizza key & import Poly Haven plant (glTF -> GLB)
            cfg = await client.call_tool(
                "configure_asset_providers",
                {
                    "poly_pizza_api_key": "pizza-key",
                    "sketchfab_client_id": "cid",
                    "sketchfab_client_secret": "csec",
                    "sketchfab_access_token": "expired-token",
                    "sketchfab_refresh_token": "refresh-1",
                },
            )
            self.assertFalse(cfg.is_error, cfg.content)
            self.assertTrue(cfg.structured_content["polypizza"]["ready"])

            imported_ph = await client.call_tool(
                "import_3d_asset",
                {
                    "model_id": MODEL_ID,
                    "provider": "polyhaven",
                    "asset_id": "monstera_pot",
                    "name": "Tanaman Pot",
                    "origin_mm": [1000, 0, 50],
                    "target_height_mm": 850,
                },
            )
            self.assertFalse(imported_ph.is_error, imported_ph.content)
            self.assertTrue(is_valid_glb(Path(imported_ph.structured_content["cached_path"])))
            self.assertEqual(bridge.calls[-1][0], "import_asset")

            # 3. Import Sketchfab with expired token -> triggers 401 refresh -> fresh token -> packs GLB
            self.store.save(
                {
                    **self.store.load(),
                    "sketchfab": {
                        **self.store.load()["sketchfab"],  # type: ignore[arg-type]
                        "expires_at": int(time.time()) + 3600,
                    },
                }
            )
            imported_sf = await client.call_tool(
                "import_3d_asset",
                {
                    "model_id": MODEL_ID,
                    "provider": "sketchfab",
                    "asset_id": "sf999",
                    "name": "Lampu Nordic",
                },
            )
            self.assertFalse(imported_sf.is_error, imported_sf.content)
            self.assertEqual(self.sketchfab_calls, 2)
            self.assertEqual(self.store.load()["sketchfab"]["access_token"], "fresh-token")  # type: ignore[index]
            self.assertTrue(is_valid_glb(Path(imported_sf.structured_content["cached_path"])))

            # 4. Import Poly Pizza GLB
            imported_pp = await client.call_tool(
                "import_3d_asset",
                {
                    "model_id": MODEL_ID,
                    "provider": "polypizza",
                    "asset_id": "pp123",
                    "name": "Mug",
                },
            )
            self.assertFalse(imported_pp.is_error, imported_pp.content)

            # 5. Search & apply ambientCG texture (cm -> mm conversion: 80cm -> 800mm)
            tex = await client.call_tool(
                "search_textures", {"query": "oak", "provider": "ambientcg", "limit": 5}
            )
            self.assertFalse(tex.is_error, tex.content)
            self.assertEqual(tex.structured_content["results"][0]["width_mm"], 800.0)

            applied = await client.call_tool(
                "apply_external_texture",
                {
                    "model_id": MODEL_ID,
                    "provider": "ambientcg",
                    "asset_id": "Wood049",
                    "group_id": "10",
                },
            )
            self.assertFalse(applied.is_error, applied.content)
            self.assertTrue(applied.structured_content["material"]["pbr"])
            self.assertEqual(applied.structured_content["material"]["width_mm"], 800.0)
            self.assertEqual(applied.structured_content["group"]["id"], "10")

    def test_studio_render_discovers_blender_or_respects_override(self) -> None:
        from sketchup_mcp.studio_render import BLENDER_WORKER_SCRIPT, find_blender_executable

        self.assertIn("OPTIX", BLENDER_WORKER_SCRIPT)
        self.assertIn("bpy.ops.wm.usd_import", BLENDER_WORKER_SCRIPT)
        self.assertIn("GoldenWindowSun", BLENDER_WORKER_SCRIPT)
        self.assertIn("draft_ready", BLENDER_WORKER_SCRIPT)
        self.assertIn("adaptive_min_samples", BLENDER_WORKER_SCRIPT)
        self.assertIn("filter_width", BLENDER_WORKER_SCRIPT)
        self.assertIn("OPENIMAGEDENOISE", BLENDER_WORKER_SCRIPT)
        fake_exe = self.root / "blender.exe"
        fake_exe.write_bytes(b"MZ")
        import os

        old = os.environ.get("BLENDER_PATH")
        os.environ["BLENDER_PATH"] = str(fake_exe)
        try:
            self.assertEqual(find_blender_executable(), fake_exe)
        finally:
            if old is None:
                os.environ.pop("BLENDER_PATH", None)
            else:
                os.environ["BLENDER_PATH"] = old
