"""Client for the local, single-request SketchUp extension protocol."""

import asyncio
import json
import os
import re
import time
from pathlib import Path
from uuid import uuid4

VERSION = 1
FRAME_LIMIT = 1_048_576
SESSION_LIMIT = 4096
CONNECT_TIMEOUT = 3.0
HOST = "127.0.0.1"
TOKEN = re.compile(r"[0-9a-f]{64}")


class BridgeError(RuntimeError):
    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code
        self.message = message


def state_directory() -> Path:
    override = os.environ.get("BIMA_SKETCHUP_MCP_DIR")
    base = os.environ.get("LOCALAPPDATA")
    if override:
        path = Path(override)
    elif base:
        path = Path(base) / "BimaSketchUpMCP"
    else:
        raise BridgeError(
            "invalid_state", "Set BIMA_SKETCHUP_MCP_DIR to an absolute local folder."
        )
    if not path.is_absolute():
        raise BridgeError(
            "invalid_state", "The SketchUp MCP state folder must be absolute."
        )
    return path


def reject_constant(value: str) -> None:
    raise ValueError(f"Invalid JSON number: {value}")


class BridgeClient:
    def __init__(self, state_dir: Path | None = None, timeout: float = 30.0) -> None:
        if not 0 < timeout <= 30:
            raise ValueError("Bridge timeout must be between 0 and 30 seconds.")
        self._state_dir = state_dir
        self._timeout = timeout

    def state_dir(self) -> Path:
        return self._state_dir if self._state_dir is not None else state_directory()

    def render_directory(self) -> Path:
        return self.state_dir() / "renders"

    def assets_directory(self) -> Path:
        return self.state_dir() / "assets"

    async def call(
        self, command: str, arguments: dict[str, object]
    ) -> dict[str, object]:
        expires_at = time.time_ns() // 1_000_000 + int(self._timeout * 1000)
        try:
            return await asyncio.wait_for(
                self._request(command, arguments, expires_at), self._timeout
            )
        except TimeoutError as error:
            raise BridgeError(
                "timeout",
                "SketchUp did not respond in time. Check the model before repeating a change.",
            ) from error

    def _session(self) -> tuple[int, str]:
        folder = self._state_dir if self._state_dir is not None else state_directory()
        try:
            with (folder / "bridge.json").open("rb") as file:
                raw = file.read(SESSION_LIMIT + 1)
            if len(raw) > SESSION_LIMIT:
                raise ValueError("Session file is too large")
            data = json.loads(raw)
        except FileNotFoundError as error:
            raise BridgeError(
                "bridge_unavailable",
                "In SketchUp, open Extensions > SketchUp MCP > Start Bridge.",
            ) from error
        except (OSError, ValueError, RecursionError) as error:
            raise BridgeError(
                "invalid_state", "Could not read the local SketchUp session file."
            ) from error

        if not isinstance(data, dict) or data.keys() != {"version", "port", "token"}:
            raise BridgeError("invalid_state", "Invalid local SketchUp session file.")
        if type(data["version"]) is not int or data["version"] != VERSION:
            raise BridgeError(
                "version_mismatch", "Update the server and SketchUp extension together."
            )
        port, token = data["port"], data["token"]
        if type(port) is not int or not 1 <= port <= 65_535:
            raise BridgeError("invalid_state", "Invalid SketchUp session port.")
        if not isinstance(token, str) or not TOKEN.fullmatch(token):
            raise BridgeError("invalid_state", "Invalid SketchUp session token.")
        return port, token

    async def _request(
        self, command: str, arguments: dict[str, object], expires_at: int
    ) -> dict[str, object]:
        port, token = self._session()
        request_id = uuid4().hex
        try:
            frame = (
                json.dumps(
                    {
                        "version": VERSION,
                        "id": request_id,
                        "token": token,
                        "command": command,
                        "arguments": arguments,
                        "expires_at_ms": expires_at,
                    },
                    allow_nan=False,
                    separators=(",", ":"),
                ).encode("utf-8")
                + b"\n"
            )
        except (TypeError, ValueError, RecursionError) as error:
            raise BridgeError(
                "invalid_arguments", "Command arguments must be valid JSON values."
            ) from error
        if len(frame) > FRAME_LIMIT:
            raise BridgeError(
                "frame_too_large", "Command arguments exceed the local request limit."
            )

        try:
            reader, writer = await asyncio.wait_for(
                asyncio.open_connection(HOST, port, limit=FRAME_LIMIT),
                timeout=min(CONNECT_TIMEOUT, self._timeout),
            )
        except (OSError, TimeoutError) as error:
            raise BridgeError(
                "bridge_unavailable",
                "SketchUp is unavailable. Open it and restart the bridge.",
            ) from error
        try:
            writer.write(frame)
            await writer.drain()
            reply = await reader.readuntil(b"\n")
        except asyncio.LimitOverrunError as error:
            raise BridgeError(
                "invalid_response", "The SketchUp response exceeded its size limit."
            ) from error
        except (OSError, asyncio.IncompleteReadError) as error:
            raise BridgeError(
                "connection_lost",
                "The bridge closed the connection. Check the model before repeating a change.",
            ) from error
        finally:
            writer.close()
            try:
                await writer.wait_closed()
            except OSError:
                pass
        return self._decode(reply, request_id)

    @staticmethod
    def _decode(reply: bytes, request_id: str) -> dict[str, object]:
        if len(reply) > FRAME_LIMIT:
            raise BridgeError(
                "invalid_response", "The SketchUp response exceeded its size limit."
            )
        try:
            data = json.loads(reply.decode("utf-8"), parse_constant=reject_constant)
        except (ValueError, RecursionError) as error:
            raise BridgeError(
                "invalid_response", "SketchUp returned malformed JSON."
            ) from error
        if (
            not isinstance(data, dict)
            or type(data.get("version")) is not int
            or data["version"] != VERSION
            or data.get("id") != request_id
        ):
            raise BridgeError(
                "invalid_response", "SketchUp returned an unrelated response."
            )
        if data.keys() == {"version", "id", "result"} and isinstance(
            data["result"], dict
        ):
            return data["result"]
        if data.keys() == {"version", "id", "error"} and isinstance(
            data["error"], dict
        ):
            error = data["error"]
            if isinstance(error.get("code"), str) and isinstance(
                error.get("message"), str
            ):
                raise BridgeError(error["code"], error["message"])
        raise BridgeError(
            "invalid_response", "SketchUp returned an invalid result object."
        )
