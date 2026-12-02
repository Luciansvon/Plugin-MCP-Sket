"""Pure-Python glTF 2.0 to self-contained binary GLB packer."""

from __future__ import annotations

import base64
import copy
import json
import os
import struct
import tempfile
import urllib.parse
from pathlib import Path

from .credentials import AssetError

GLB_MAGIC = 0x46546C67  # "glTF"
GLB_VERSION = 2
CHUNK_JSON = 0x4E4F534A  # "JSON"
CHUNK_BIN = 0x004E4942   # "BIN\0"
MAX_GLTF_JSON_BYTES = 16 * 1024 * 1024
MAX_BIN_BYTES = 200 * 1024 * 1024

MIME_BY_SUFFIX = {
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".png": "image/png",
    ".webp": "image/webp",
}


def _pad4(buf: bytearray, pad_byte: bytes = b"\x00") -> None:
    remainder = len(buf) % 4
    if remainder:
        buf.extend(pad_byte * (4 - remainder))


def _resolve_resource(uri: str, base_dir: Path) -> tuple[bytes, str | None]:
    if uri.startswith("data:"):
        header, _, payload = uri.partition(",")
        if ";base64" not in header.lower():
            raise AssetError("gltf_pack_failed", "Only base64 data URIs are supported.")
        mime = header[5:].split(";", 1)[0].strip() or None
        try:
            return base64.b64decode(payload, validate=True), mime
        except ValueError as error:
            raise AssetError("gltf_pack_failed", "Invalid base64 data URI in glTF.") from error

    parsed = urllib.parse.urlsplit(uri)
    if parsed.scheme or parsed.netloc:
        raise AssetError("gltf_pack_failed", f"Remote glTF URI is not allowed: {uri}")

    rel_text = urllib.parse.unquote(parsed.path)
    candidate = base_dir / rel_text
    try:
        resolved = candidate.resolve(strict=True)
    except OSError as error:
        raise AssetError(
            "gltf_pack_failed", f"Missing glTF resource referenced by asset: {uri}"
        ) from error

    if not resolved.is_relative_to(base_dir) or not resolved.is_file():
        raise AssetError(
            "gltf_pack_failed", f"Invalid glTF resource path: {uri}"
        )

    mime = MIME_BY_SUFFIX.get(resolved.suffix.lower())
    return resolved.read_bytes(), mime


def pack_gltf_to_glb(gltf_path: Path, output_glb_path: Path) -> Path:
    """Pack a .gltf file and its local .bin/texture dependencies into one .glb."""
    source = gltf_path.resolve(strict=True)
    base_dir = source.parent
    raw_json = source.read_bytes()
    if len(raw_json) > MAX_GLTF_JSON_BYTES:
        raise AssetError("gltf_pack_failed", "glTF JSON exceeds size limit.")
    try:
        doc = json.loads(raw_json.decode("utf-8"))
    except ValueError as error:
        raise AssetError("gltf_pack_failed", "Malformed glTF JSON file.") from error
    if not isinstance(doc, dict):
        raise AssetError("gltf_pack_failed", "glTF root must be a JSON object.")

    out = copy.deepcopy(doc)
    merged = bytearray()
    buffer_offsets: list[int] = []

    raw_buffers = out.get("buffers") or []
    for index, buf in enumerate(raw_buffers):
        if not isinstance(buf, dict):
            raise AssetError("gltf_pack_failed", f"Invalid glTF buffer at index {index}.")
        _pad4(merged, b"\x00")
        offset = len(merged)
        buffer_offsets.append(offset)
        uri = buf.get("uri")
        if uri is not None:
            chunk, _ = _resolve_resource(str(uri), base_dir)
            merged.extend(chunk)
        else:
            raise AssetError(
                "gltf_pack_failed", f"glTF buffer {index} has no URI to pack."
            )
        if len(merged) > MAX_BIN_BYTES:
            raise AssetError("gltf_pack_failed", "Packed GLB exceeds 200 MB limit.")

    buffer_views = list(out.get("bufferViews") or [])
    for view in buffer_views:
        if not isinstance(view, dict):
            continue
        buf_idx = int(view.get("buffer", 0))
        if buf_idx < 0 or buf_idx >= len(buffer_offsets):
            raise AssetError("gltf_pack_failed", "Invalid bufferView buffer index.")
        view["buffer"] = 0
        view["byteOffset"] = int(view.get("byteOffset", 0)) + buffer_offsets[buf_idx]

    images = out.get("images") or []
    for image in images:
        if not isinstance(image, dict):
            continue
        uri = image.get("uri")
        if uri is None:
            continue
        img_bytes, detected_mime = _resolve_resource(str(uri), base_dir)
        _pad4(merged, b"\x00")
        img_offset = len(merged)
        merged.extend(img_bytes)
        if len(merged) > MAX_BIN_BYTES:
            raise AssetError("gltf_pack_failed", "Packed GLB textures exceed 200 MB limit.")
        new_view_index = len(buffer_views)
        buffer_views.append(
            {
                "buffer": 0,
                "byteOffset": img_offset,
                "byteLength": len(img_bytes),
            }
        )
        image.pop("uri", None)
        image["bufferView"] = new_view_index
        if "mimeType" not in image and detected_mime:
            image["mimeType"] = detected_mime

    if buffer_views:
        out["bufferViews"] = buffer_views
    if merged:
        _pad4(merged, b"\x00")
        out["buffers"] = [{"byteLength": len(merged)}]
    elif "buffers" in out:
        out.pop("buffers", None)

    json_bytes = bytearray(
        json.dumps(out, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    )
    _pad4(json_bytes, b" ")

    total_length = 12 + 8 + len(json_bytes) + (8 + len(merged) if merged else 0)
    output_glb_path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(
        prefix=".pack-", dir=output_glb_path.parent, delete=False
    ) as handle:
        pending = Path(handle.name)
        handle.write(struct.pack("<III", GLB_MAGIC, GLB_VERSION, total_length))
        handle.write(struct.pack("<II", len(json_bytes), CHUNK_JSON))
        handle.write(json_bytes)
        if merged:
            handle.write(struct.pack("<II", len(merged), CHUNK_BIN))
            handle.write(merged)
    try:
        os.replace(pending, output_glb_path)
    finally:
        pending.unlink(missing_ok=True)
    return output_glb_path


def is_valid_glb(path: Path) -> bool:
    """Verify binary GLB v2 header and first JSON chunk."""
    try:
        data = path.read_bytes()
    except OSError:
        return False
    if len(data) < 20:
        return False
    magic, version, total_length = struct.unpack_from("<III", data, 0)
    if magic != GLB_MAGIC or version != GLB_VERSION or total_length != len(data):
        return False
    json_len, json_type = struct.unpack_from("<II", data, 12)
    return json_type == CHUNK_JSON and 20 + json_len <= len(data)
