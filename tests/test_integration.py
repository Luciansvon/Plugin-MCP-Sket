"""Wire smoke through MCP stdio, the Python TCP client, and the Ruby bridge."""

import asyncio
import base64
import json
import os
import shutil
import struct
import time
from contextlib import asynccontextmanager
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import IsolatedAsyncioTestCase, skipUnless
from uuid import uuid4

from mcp import Client, StdioServerParameters

ROOT = Path(__file__).resolve().parents[1]
FIXTURE = ROOT / "tests" / "fixtures" / "ruby_bridge.rb"
RUBY = os.environ.get("BIMA_TEST_RUBY") or shutil.which("ruby")
UV = shutil.which("uv")


@skipUnless(RUBY and UV, "Install uv and Ruby, or set BIMA_TEST_RUBY to ruby.exe.")
class IntegrationTests(IsolatedAsyncioTestCase):
    def setUp(self):
        self.state = Path(
            self.enterContext(TemporaryDirectory(prefix="sketchup-mcp-test-"))
        )
        self.session = self.state / "bridge.json"
        self.env = {**os.environ, "BIMA_SKETCHUP_MCP_DIR": str(self.state)}

    async def spawn_bridge(self):
        return await asyncio.create_subprocess_exec(
            RUBY,
            str(FIXTURE),
            cwd=ROOT,
            env=self.env,
            stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
        )

    @asynccontextmanager
    async def running_bridge(self):
        process = await self.spawn_bridge()
        try:
            async with asyncio.timeout(10):
                ready = await process.stdout.readline()
                if not ready:
                    self.fail((await process.stderr.read()).decode(errors="replace"))
                self.assertRegex(ready, rb"^READY [0-9]+\r?\n$")
                session = json.loads(self.session.read_text(encoding="utf-8"))
                self.assertEqual(session["port"], int(ready.split()[1]))
            yield session
        finally:
            process.stdin.close()
            try:
                async with asyncio.timeout(5):
                    await process.wait()
            except TimeoutError:
                process.kill()
                await process.wait()
                self.fail("Ruby bridge stayed up after its stdin closed.")
            if process.returncode:
                self.fail((await process.stderr.read()).decode(errors="replace"))
            self.assertFalse(
                self.session.exists(), "Ruby bridge left an active session file."
            )

    async def test_typed_mcp_tools_over_stdio_and_ruby_tcp(self):
        server = StdioServerParameters(
            command=UV,
            args=["run", "--project", str(ROOT / "server"), "--locked", "sketchup-mcp"],
            env={"BIMA_SKETCHUP_MCP_DIR": str(self.state)},
        )
        async with (
            asyncio.timeout(20),
            self.running_bridge(),
            Client(server, mode="legacy") as client,
        ):
            listing = await client.list_tools()
            self.assertGreaterEqual(len(listing.tools), 42)
            info = await client.call_tool("get_model_info", {})
            self.assertFalse(info.is_error, info.content)
            self.assertEqual(info.structured_content["title"], "Smoke desk")
            self.assertEqual(info.structured_content["units"], "mm")
            self.assertFalse(info.structured_content["read_only"])
            model_id = info.structured_content["model_id"]

            stale = await client.call_tool("render_view", {"model_id": "a" * 32})
            self.assertTrue(stale.is_error)
            self.assertIn(
                "model_changed: Call get_model_info again.", stale.content[0].text
            )
            material = await client.call_tool(
                "create_material",
                {"model_id": model_id, "name": "Slate", "color_hex": "#354868"},
            )
            self.assertFalse(material.is_error, material.content)
            self.assertEqual(
                material.structured_content,
                {"name": "Slate", "color_hex": "#354868", "opacity": 1.0},
            )

            preview = await client.call_tool(
                "render_view",
                {
                    "model_id": model_id,
                    "width_px": 192,
                    "height_px": 128,
                    "transparent": True,
                },
            )
            self.assertFalse(preview.is_error, preview.content)
            png = Path(preview.structured_content["path"])
            self.assertEqual(png.parent, self.state / "renders")
            self.assertEqual(png.suffix, ".png")
            self.assertEqual(preview.structured_content["width_px"], 192)
            self.assertEqual(preview.structured_content["height_px"], 128)
            header = await asyncio.to_thread(png.read_bytes)
            self.assertEqual(header[:8], b"\x89PNG\r\n\x1a\n")
            self.assertEqual(struct.unpack("!II", header[16:24]), (192, 128))
            self.assertEqual([item.type for item in preview.content], ["text", "image"])
            self.assertEqual(base64.b64decode(preview.content[1].data), header)

    async def bridge_request(self, session, **overrides):
        request_id = uuid4().hex
        request = {
            "version": 1,
            "id": request_id,
            "token": session["token"],
            "command": "get_model_info",
            "arguments": {},
            "expires_at_ms": time.time_ns() // 1_000_000 + 10_000,
            **overrides,
        }
        async with asyncio.timeout(3):
            reader, writer = await asyncio.open_connection("127.0.0.1", session["port"])
            try:
                writer.write(json.dumps(request).encode("utf-8") + b"\n")
                await writer.drain()
                response = json.loads(await reader.readuntil(b"\n"))
            finally:
                writer.close()
                await writer.wait_closed()
        self.assertEqual(response["id"], request_id)
        self.assertEqual(response["version"], 1)
        return response

    async def test_ruby_bridge_rejects_bad_tokens_expired_frames_and_second_sessions(
        self,
    ):
        async with self.running_bridge() as session:
            primary_session = self.session.read_bytes()
            duplicate = await self.spawn_bridge()
            try:
                async with asyncio.timeout(5):
                    stdout, stderr = await duplicate.communicate(b"")
            finally:
                if duplicate.returncode is None:
                    duplicate.kill()
                    await duplicate.wait()
            self.assertNotEqual(duplicate.returncode, 0)
            self.assertEqual(stdout, b"")
            self.assertIn(b"Another SketchUp MCP bridge is active", stderr)
            self.assertTrue(
                self.session.read_bytes() == primary_session,
                "Active bridge session changed.",
            )

            token = session["token"]
            different_token = ("1" if token[0] == "0" else "0") + token[1:]
            unauthorized = await self.bridge_request(session, token=different_token)
            self.assertEqual(unauthorized["error"]["code"], "unauthorized")
            expired = await self.bridge_request(
                session, expires_at_ms=time.time_ns() // 1_000_000 - 1_000
            )
            self.assertEqual(expired["error"]["code"], "request_expired")
            future = await self.bridge_request(
                session, expires_at_ms=time.time_ns() // 1_000_000 + 60_000
            )
            self.assertEqual(future["error"]["code"], "invalid_request")
            healthy = await self.bridge_request(session)
            self.assertEqual(healthy["result"]["title"], "Smoke desk")
