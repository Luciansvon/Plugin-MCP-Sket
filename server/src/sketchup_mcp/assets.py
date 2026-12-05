"""Unified 3D asset & PBR texture discovery, caching, OAuth, and packing engine."""

from __future__ import annotations

import http.server
import json
import os
import re
import secrets
import shutil
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import webbrowser
import zipfile
from collections.abc import Callable
from pathlib import Path

from .credentials import ASSET_EXTENSIONS, AssetError, CredentialStore
from .gltf_packer import is_valid_glb, pack_gltf_to_glb

USER_AGENT = "BimaSketchUpMCP/0.3.0"
POLYHAVEN_API = "https://api.polyhaven.com"
AMBIENTCG_API = "https://ambientcg.com/api/v2/full_json"
POLYPIZZA_API = "https://api.poly.pizza/v1.1"
SKETCHFAB_API = "https://api.sketchfab.com/v3"
SKETCHFAB_AUTH_URL = "https://sketchfab.com/oauth2/authorize/"
SKETCHFAB_TOKEN_URL = "https://sketchfab.com/oauth2/token/"

SAFE_ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$")
CATALOG_TTL_SEC = 600
MAX_DOWNLOAD_BYTES = 200 * 1024 * 1024
MAX_ZIP_FILES = 250
LOCAL_SCAN_DEPTH = 5

HttpGet = Callable[[str, dict[str, str]], tuple[int, bytes]]
HttpPost = Callable[[str, bytes, dict[str, str]], tuple[int, bytes]]


def _ensure_https(url: str) -> str:
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme != "https" or not parsed.netloc:
        raise AssetError("unsafe_url", f"Only HTTPS URLs are permitted: {url}")
    return url


def _default_http_get(url: str, headers: dict[str, str]) -> tuple[int, bytes]:
    _ensure_https(url)
    merged = {"User-Agent": USER_AGENT, **headers}
    request = urllib.request.Request(url, headers=merged, method="GET")
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            status = getattr(response, "status", 200)
            return int(status), _read_bounded(response, MAX_DOWNLOAD_BYTES)
    except urllib.error.HTTPError as error:
        body = error.read(4096) if hasattr(error, "read") else b""
        return int(error.code), body
    except (urllib.error.URLError, TimeoutError, OSError) as error:
        raise AssetError("network_error", f"Network request failed: {error}") from error


def _default_http_post(url: str, data: bytes, headers: dict[str, str]) -> tuple[int, bytes]:
    _ensure_https(url)
    merged = {"User-Agent": USER_AGENT, **headers}
    request = urllib.request.Request(url, data=data, headers=merged, method="POST")
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            status = getattr(response, "status", 200)
            return int(status), _read_bounded(response, 2 * 1024 * 1024)
    except urllib.error.HTTPError as error:
        body = error.read(4096) if hasattr(error, "read") else b""
        return int(error.code), body
    except (urllib.error.URLError, TimeoutError, OSError) as error:
        raise AssetError("network_error", f"Network POST request failed: {error}") from error


def _read_bounded(response: object, limit: int) -> bytes:
    chunks: list[bytes] = []
    total = 0
    while True:
        chunk = response.read(65_536)  # type: ignore[attr-defined]
        if not chunk:
            break
        total += len(chunk)
        if total > limit:
            raise AssetError("download_too_large", "Downloaded file exceeds allowed size limit.")
        chunks.append(chunk)
    return b"".join(chunks)


def _validate_asset_id(asset_id: str) -> str:
    if not SAFE_ID_RE.fullmatch(asset_id) or ".." in asset_id:
        raise AssetError("invalid_asset_id", f"Invalid asset ID: {asset_id}")
    return asset_id


def _safe_rel_path(base_dir: Path, rel_path: str) -> Path:
    normalized = rel_path.replace("\\", "/")
    candidate = (base_dir / normalized).resolve()
    base_resolved = base_dir.resolve()
    if not candidate.is_relative_to(base_resolved) or candidate == base_resolved:
        raise AssetError("unsafe_path", f"Unsafe relative file path: {rel_path}")
    return candidate


def _safe_extract_zip(
    zip_path: Path,
    dest_dir: Path,
    *,
    max_bytes: int = MAX_DOWNLOAD_BYTES,
    max_files: int = MAX_ZIP_FILES,
) -> list[Path]:
    dest_resolved = dest_dir.resolve()
    dest_resolved.mkdir(parents=True, exist_ok=True)
    extracted: list[Path] = []
    total_size = 0
    try:
        with zipfile.ZipFile(zip_path, "r") as archive:
            members = archive.infolist()
            if len(members) > max_files:
                raise AssetError("unsafe_archive", "ZIP archive contains too many files.")
            for info in members:
                if info.is_dir():
                    continue
                is_symlink = (info.external_attr >> 16) & 0o170000 == 0o120000
                if is_symlink:
                    raise AssetError("unsafe_archive", "ZIP archive contains a symlink.")
                name = info.filename.replace("\\", "/")
                if name.startswith("/") or ":" in name.split("/")[0]:
                    raise AssetError("unsafe_archive", f"Absolute path in ZIP: {info.filename}")
                target = (dest_resolved / name).resolve()
                if not target.is_relative_to(dest_resolved):
                    raise AssetError("unsafe_archive", f"ZIP Slip attempt blocked: {info.filename}")
                total_size += info.file_size
                if total_size > max_bytes:
                    raise AssetError("download_too_large", "ZIP content exceeds size limit.")
                target.parent.mkdir(parents=True, exist_ok=True)
                with archive.open(info, "r") as src, target.open("wb") as dst:
                    shutil.copyfileobj(src, dst)
                extracted.append(target)
    except zipfile.BadZipFile as error:
        raise AssetError("invalid_archive", "Downloaded file is not a valid ZIP archive.") from error
    return extracted


def _write_atomic(path: Path, data: bytes) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(prefix=".tmp-", dir=path.parent, delete=False) as handle:
        pending = Path(handle.name)
        handle.write(data)
    try:
        os.replace(pending, path)
    finally:
        pending.unlink(missing_ok=True)
    return path


def _score_text(query: str, *fields: object) -> int:
    tokens = [tok for tok in re.split(r"\s+", query.strip().lower()) if tok]
    if not tokens:
        return 1
    haystack_parts: list[str] = []
    for field in fields:
        if isinstance(field, str):
            haystack_parts.append(field.lower())
        elif isinstance(field, list):
            haystack_parts.extend(str(item).lower() for item in field)
    haystack = " ".join(haystack_parts)
    if not all(tok in haystack for tok in tokens):
        return 0
    score = 0
    primary = str(fields[0]).lower() if fields else ""
    for tok in tokens:
        if tok == primary:
            score += 10
        elif tok in primary:
            score += 5
        else:
            score += 2
    return score


class AssetManager:
    """Searches, caches, packs, and authorizes 3D assets and textures."""

    def __init__(
        self,
        store: CredentialStore | None = None,
        http_get: HttpGet | None = None,
        http_post: HttpPost | None = None,
    ) -> None:
        self.store = store or CredentialStore()
        self._http_get = http_get or _default_http_get
        self._http_post = http_post or _default_http_post
        self._ph_cache: dict[str, tuple[float, dict[str, dict[str, object]]]] = {}

    def _get_json(self, url: str, headers: dict[str, str] | None = None) -> dict[str, object]:
        status, body = self._http_get(url, headers or {})
        self._raise_for_status(status, body, url)
        try:
            parsed = json.loads(body.decode("utf-8"))
        except ValueError as error:
            raise AssetError("invalid_upstream_json", f"Invalid JSON from {url}.") from error
        if not isinstance(parsed, dict):
            raise AssetError("invalid_upstream_json", f"Unexpected JSON root from {url}.")
        return parsed

    def _get_bytes(self, url: str, headers: dict[str, str] | None = None) -> bytes:
        status, body = self._http_get(url, headers or {})
        self._raise_for_status(status, body, url)
        return body

    @staticmethod
    def _raise_for_status(status: int, body: bytes, context: str) -> None:
        if 200 <= status < 300:
            return
        if status in (401, 403):
            raise AssetError("auth_failed", f"Authentication failed ({status}) for {context}.")
        if status == 404:
            raise AssetError("not_found", f"Requested asset was not found ({context}).")
        if status == 429:
            raise AssetError("rate_limited", f"Provider rate limit reached ({context}).")
        preview = body.decode("utf-8", errors="ignore")[:160].strip()
        raise AssetError("upstream_error", f"HTTP {status} from {context}: {preview}".strip())

    # ── Poly Haven ───────────────────────────────────────────────────────────

    def _polyhaven_catalog(self, kind: str) -> dict[str, dict[str, object]]:
        now = time.time()
        cached = self._ph_cache.get(kind)
        if cached and now - cached[0] < CATALOG_TTL_SEC:
            return cached[1]
        data = self._get_json(f"{POLYHAVEN_API}/assets?t={kind}")
        catalog = {k: v for k, v in data.items() if isinstance(v, dict)}
        self._ph_cache[kind] = (now, catalog)
        return catalog

    def search_polyhaven_models(self, query: str, limit: int = 10) -> list[dict[str, object]]:
        catalog = self._polyhaven_catalog("models")
        scored: list[tuple[int, int, str, dict[str, object]]] = []
        for asset_id, meta in catalog.items():
            score = _score_text(
                query,
                asset_id,
                meta.get("name"),
                meta.get("tags"),
                meta.get("categories"),
                meta.get("description"),
            )
            if score > 0:
                downloads = int(meta.get("download_count") or 0)
                scored.append((score, downloads, asset_id, meta))
        scored.sort(key=lambda item: (-item[0], -item[1], item[2]))
        results: list[dict[str, object]] = []
        for _, _, asset_id, meta in scored[:limit]:
            dims = meta.get("dimensions")
            dims_mm = (
                [round(float(x), 2) for x in dims[:3]]
                if isinstance(dims, list) and len(dims) >= 3
                else None
            )
            results.append(
                {
                    "provider": "polyhaven",
                    "asset_id": asset_id,
                    "name": str(meta.get("name") or asset_id),
                    "format": "glb",
                    "tags": [str(t) for t in (meta.get("tags") or [])[:8]],
                    "dimensions_mm": dims_mm,
                    "polycount": int(meta["polycount"]) if isinstance(meta.get("polycount"), int) else None,
                    "thumbnail_url": meta.get("thumbnail_url") if isinstance(meta.get("thumbnail_url"), str) else None,
                    "license": "CC0",
                }
            )
        return results

    def search_polyhaven_textures(self, query: str, limit: int = 10) -> list[dict[str, object]]:
        catalog = self._polyhaven_catalog("textures")
        scored: list[tuple[int, int, str, dict[str, object]]] = []
        for asset_id, meta in catalog.items():
            score = _score_text(
                query,
                asset_id,
                meta.get("name"),
                meta.get("tags"),
                meta.get("categories"),
                meta.get("description"),
            )
            if score > 0:
                downloads = int(meta.get("download_count") or 0)
                scored.append((score, downloads, asset_id, meta))
        scored.sort(key=lambda item: (-item[0], -item[1], item[2]))
        results: list[dict[str, object]] = []
        for _, _, asset_id, meta in scored[:limit]:
            dims = meta.get("dimensions")
            w_mm = float(dims[0]) if isinstance(dims, list) and len(dims) >= 2 and dims[0] else 1000.0
            h_mm = float(dims[1]) if isinstance(dims, list) and len(dims) >= 2 and dims[1] else 1000.0
            results.append(
                {
                    "provider": "polyhaven",
                    "asset_id": asset_id,
                    "name": str(meta.get("name") or asset_id),
                    "tags": [str(t) for t in (meta.get("tags") or [])[:8]],
                    "width_mm": round(w_mm, 2),
                    "height_mm": round(h_mm, 2),
                    "resolutions": ["1k", "2k", "4k"],
                    "thumbnail_url": meta.get("thumbnail_url") if isinstance(meta.get("thumbnail_url"), str) else None,
                    "license": "CC0",
                }
            )
        return results

    def download_polyhaven_model(self, asset_id: str, resolution: str = "1k") -> Path:
        safe_id = _validate_asset_id(asset_id)
        res = resolution if resolution in ("1k", "2k", "4k") else "1k"
        cache_dir = self.store.assets_root() / "polyhaven" / "models" / safe_id / res
        glb_path = cache_dir / f"{safe_id}_{res}.glb"
        if is_valid_glb(glb_path):
            return glb_path

        files = self._get_json(f"{POLYHAVEN_API}/files/{safe_id}")
        gltf_tree = files.get("gltf")
        if not isinstance(gltf_tree, dict) or not gltf_tree:
            raise AssetError("unsupported_format", f"Poly Haven asset {safe_id} has no glTF files.")
        chosen_res = res if res in gltf_tree else next(iter(gltf_tree))
        entry = gltf_tree.get(chosen_res, {}).get("gltf") if isinstance(gltf_tree.get(chosen_res), dict) else None
        if not isinstance(entry, dict) or not isinstance(entry.get("url"), str):
            raise AssetError("not_found", f"Poly Haven glTF manifest missing for {safe_id}.")

        work_dir = cache_dir / "source"
        work_dir.mkdir(parents=True, exist_ok=True)
        gltf_name = Path(urllib.parse.urlsplit(entry["url"]).path).name or f"{safe_id}.gltf"
        gltf_local = _safe_rel_path(work_dir, gltf_name)
        _write_atomic(gltf_local, self._get_bytes(entry["url"]))

        includes = entry.get("include")
        if isinstance(includes, dict):
            for rel_path, meta in includes.items():
                if not isinstance(meta, dict) or not isinstance(meta.get("url"), str):
                    continue
                target = _safe_rel_path(work_dir, str(rel_path))
                if not target.is_file():
                    _write_atomic(target, self._get_bytes(meta["url"]))

        return pack_gltf_to_glb(gltf_local, glb_path)

    def download_polyhaven_texture(self, asset_id: str, resolution: str = "1k") -> dict[str, object]:
        safe_id = _validate_asset_id(asset_id)
        res = resolution if resolution in ("1k", "2k", "4k") else "1k"
        cache_dir = self.store.assets_root() / "polyhaven" / "textures" / safe_id / res

        catalog = self._polyhaven_catalog("textures")
        meta = catalog.get(safe_id, {})
        dims = meta.get("dimensions")
        w_mm = float(dims[0]) if isinstance(dims, list) and len(dims) >= 2 and dims[0] else 1000.0
        h_mm = float(dims[1]) if isinstance(dims, list) and len(dims) >= 2 and dims[1] else 1000.0

        files = self._get_json(f"{POLYHAVEN_API}/files/{safe_id}")
        slot_keys = {
            "diffuse_path": ("Diffuse", "diff"),
            "normal_path": ("nor_gl", "nor_gl"),
            "roughness_path": ("Rough", "rough"),
            "ao_path": ("AO", "ao"),
            "metallic_path": ("Metal", "metal"),
        }
        maps: dict[str, str | None] = {key: None for key in slot_keys}
        for target_field, (api_slot, suffix) in slot_keys.items():
            slot_obj = files.get(api_slot)
            if not isinstance(slot_obj, dict) or not slot_obj:
                continue
            res_key = res if res in slot_obj else next(iter(slot_obj))
            formats = slot_obj.get(res_key)
            if not isinstance(formats, dict):
                continue
            fmt = "jpg" if "jpg" in formats else ("png" if "png" in formats else None)
            if not fmt or not isinstance(formats[fmt], dict) or not isinstance(formats[fmt].get("url"), str):
                continue
            out_file = cache_dir / f"{safe_id}_{suffix}_{res}.{fmt}"
            if not out_file.is_file():
                _write_atomic(out_file, self._get_bytes(formats[fmt]["url"]))
            maps[target_field] = str(out_file.resolve())

        if not maps["diffuse_path"]:
            raise AssetError("unsupported_format", f"Poly Haven texture {safe_id} has no Diffuse jpg/png map.")
        return {
            "name": str(meta.get("name") or safe_id),
            "width_mm": round(w_mm, 2),
            "height_mm": round(h_mm, 2),
            **maps,
        }

    # ── ambientCG ────────────────────────────────────────────────────────────

    def search_ambientcg_textures(self, query: str, limit: int = 10) -> list[dict[str, object]]:
        params = urllib.parse.urlencode(
            {
                "q": query,
                "type": "Material",
                "limit": limit,
                "include": "downloadData,previewImage",
            }
        )
        data = self._get_json(f"{AMBIENTCG_API}?{params}")
        assets = data.get("foundAssets")
        if not isinstance(assets, list):
            return []
        results: list[dict[str, object]] = []
        for item in assets[:limit]:
            if not isinstance(item, dict) or not item.get("assetId"):
                continue
            dim_x = float(item.get("dimensionX") or 0) * 10.0
            dim_y = float(item.get("dimensionY") or 0) * 10.0
            w_mm = dim_x if dim_x > 0 else 1000.0
            h_mm = dim_y if dim_y > 0 else w_mm
            zips = self._ambientcg_zips(item)
            thumb = None
            previews = item.get("previewImage")
            if isinstance(previews, dict):
                thumb = next((v for v in previews.values() if isinstance(v, str)), None)
            results.append(
                {
                    "provider": "ambientcg",
                    "asset_id": str(item["assetId"]),
                    "name": str(item.get("displayName") or item["assetId"]),
                    "tags": [str(t) for t in (item.get("tags") or [])[:8]],
                    "width_mm": round(w_mm, 2),
                    "height_mm": round(h_mm, 2),
                    "resolutions": [str(z.get("attribute")) for z in zips if z.get("attribute")],
                    "thumbnail_url": thumb,
                    "license": "CC0",
                }
            )
        return results

    def download_ambientcg_texture(self, asset_id: str, resolution: str = "1k") -> dict[str, object]:
        safe_id = _validate_asset_id(asset_id)
        desired = {"4k": "4K-JPG", "2k": "2K-JPG"}.get(resolution, "1K-JPG")
        cache_dir = self.store.assets_root() / "ambientcg" / safe_id / desired

        params = urllib.parse.urlencode(
            {"id": safe_id, "type": "Material", "include": "downloadData"}
        )
        data = self._get_json(f"{AMBIENTCG_API}?{params}")
        found = data.get("foundAssets")
        if not isinstance(found, list) or not found or not isinstance(found[0], dict):
            raise AssetError("not_found", f"ambientCG material {safe_id} was not found.")
        asset = found[0]
        dim_x = float(asset.get("dimensionX") or 0) * 10.0
        dim_y = float(asset.get("dimensionY") or 0) * 10.0
        w_mm = dim_x if dim_x > 0 else 1000.0
        h_mm = dim_y if dim_y > 0 else w_mm

        existing_maps = self._collect_ambientcg_maps(cache_dir)
        if existing_maps["diffuse_path"]:
            return {
                "name": str(asset.get("displayName") or safe_id),
                "width_mm": round(w_mm, 2),
                "height_mm": round(h_mm, 2),
                **existing_maps,
            }

        zips = self._ambientcg_zips(asset)
        chosen = next(
            (z for z in zips if z.get("attribute") == desired),
            None,
        ) or next(
            (z for z in zips if "JPG" in str(z.get("attribute", ""))),
            None,
        ) or next(
            (z for z in zips if "PNG" in str(z.get("attribute", ""))),
            None,
        )
        if not chosen or not isinstance(chosen.get("downloadLink"), str):
            raise AssetError("unsupported_format", f"No JPG/PNG ZIP download available for ambientCG {safe_id}.")

        cache_dir.mkdir(parents=True, exist_ok=True)
        zip_path = cache_dir / f"{safe_id}.zip"
        _write_atomic(zip_path, self._get_bytes(chosen["downloadLink"]))
        _safe_extract_zip(zip_path, cache_dir)
        zip_path.unlink(missing_ok=True)

        maps = self._collect_ambientcg_maps(cache_dir)
        if not maps["diffuse_path"]:
            raise AssetError("unsupported_format", f"ambientCG archive for {safe_id} lacked a Color texture.")
        return {
            "name": str(asset.get("displayName") or safe_id),
            "width_mm": round(w_mm, 2),
            "height_mm": round(h_mm, 2),
            **maps,
        }

    @staticmethod
    def _ambientcg_zips(asset: dict[str, object]) -> list[dict[str, object]]:
        downloads = (
            asset.get("downloadFolders", {})
            .get("default", {})  # type: ignore[union-attr]
            .get("downloadFiletypeCategories", {})
            .get("zip", {})
            .get("downloads", [])
        )
        return [d for d in downloads if isinstance(d, dict)] if isinstance(downloads, list) else []

    @staticmethod
    def _collect_ambientcg_maps(folder: Path) -> dict[str, str | None]:
        maps: dict[str, str | None] = {
            "diffuse_path": None,
            "normal_path": None,
            "roughness_path": None,
            "ao_path": None,
            "metallic_path": None,
        }
        if not folder.is_dir():
            return maps
        suffix_rules = (
            ("diffuse_path", "_color."),
            ("normal_path", "_normalgl."),
            ("roughness_path", "_roughness."),
            ("ao_path", "_ambientocclusion."),
            ("metallic_path", "_metalness."),
        )
        for path in sorted(folder.rglob("*")):
            if not path.is_file() or path.suffix.lower() not in (".jpg", ".jpeg", ".png"):
                continue
            low = path.name.lower()
            for field, marker in suffix_rules:
                if marker in low and maps[field] is None:
                    maps[field] = str(path.resolve())
        return maps

    # ── Poly Pizza ───────────────────────────────────────────────────────────

    def search_polypizza_models(self, query: str, limit: int = 10) -> list[dict[str, object]]:
        api_key = self.store.load()["poly_pizza"]["api_key"]  # type: ignore[index]
        if not api_key:
            raise AssetError(
                "auth_required",
                "Poly Pizza API key not configured. Call configure_asset_providers with poly_pizza_api_key.",
            )
        encoded = urllib.parse.quote(query.strip() or "chair")
        data = self._get_json(
            f"{POLYPIZZA_API}/search/{encoded}",
            headers={"x-auth-token": str(api_key)},
        )
        raw_results = data.get("results") or []
        if not isinstance(raw_results, list):
            return []
        results: list[dict[str, object]] = []
        for item in raw_results[:limit]:
            if not isinstance(item, dict) or not item.get("ID"):
                continue
            results.append(
                {
                    "provider": "polypizza",
                    "asset_id": str(item["ID"]),
                    "name": str(item.get("Title") or item["ID"]),
                    "format": "glb",
                    "tags": [str(item["Category"])] if item.get("Category") else [],
                    "dimensions_mm": None,
                    "polycount": int(item["Tris"]) if isinstance(item.get("Tris"), int) else None,
                    "thumbnail_url": item.get("Thumbnail") if isinstance(item.get("Thumbnail"), str) else None,
                    "license": str(item.get("Licence") or "CC-BY"),
                }
            )
        return results

    def download_polypizza_model(self, asset_id: str) -> Path:
        safe_id = _validate_asset_id(asset_id)
        cache_dir = self.store.assets_root() / "polypizza" / safe_id
        glb_path = cache_dir / f"{safe_id}.glb"
        if is_valid_glb(glb_path):
            return glb_path

        api_key = self.store.load()["poly_pizza"]["api_key"]  # type: ignore[index]
        if not api_key:
            raise AssetError(
                "auth_required",
                "Poly Pizza API key not configured. Call configure_asset_providers with poly_pizza_api_key.",
            )
        meta = self._get_json(
            f"{POLYPIZZA_API}/model/{safe_id}",
            headers={"x-auth-token": str(api_key)},
        )
        download_url = meta.get("Download")
        if not isinstance(download_url, str) or not download_url:
            raise AssetError("not_found", f"Poly Pizza model {safe_id} has no downloadable GLB URL.")
        raw = self._get_bytes(download_url)
        _write_atomic(glb_path, raw)
        if not is_valid_glb(glb_path):
            glb_path.unlink(missing_ok=True)
            raise AssetError("invalid_asset", "Downloaded Poly Pizza file is not a valid GLB binary.")
        return glb_path

    # ── Sketchfab (Search + Official OAuth 2.0) ──────────────────────────────

    def search_sketchfab_models(self, query: str, limit: int = 10) -> list[dict[str, object]]:
        params = urllib.parse.urlencode(
            {"q": query, "downloadable": "true", "count": limit, "type": "models"}
        )
        headers: dict[str, str] = {}
        token = self.store.load()["sketchfab"]["access_token"]  # type: ignore[index]
        if token:
            headers["Authorization"] = f"Bearer {token}"
        data = self._get_json(f"{SKETCHFAB_API}/models?{params}", headers=headers)
        raw_results = data.get("results") or []
        if not isinstance(raw_results, list):
            return []
        results: list[dict[str, object]] = []
        for item in raw_results[:limit]:
            if not isinstance(item, dict) or not item.get("uid"):
                continue
            thumb = None
            images = item.get("thumbnails", {}).get("images") if isinstance(item.get("thumbnails"), dict) else None
            if isinstance(images, list) and images and isinstance(images[0], dict):
                thumb = images[0].get("url")
            tags = [
                str(tag["name"])
                for tag in (item.get("tags") or [])
                if isinstance(tag, dict) and tag.get("name")
            ][:8]
            lic = item.get("license")
            lic_label = str(lic.get("label")) if isinstance(lic, dict) and lic.get("label") else None
            results.append(
                {
                    "provider": "sketchfab",
                    "asset_id": str(item["uid"]),
                    "name": str(item.get("name") or item["uid"]),
                    "format": "glb",
                    "tags": tags,
                    "dimensions_mm": None,
                    "polycount": int(item["faceCount"]) if isinstance(item.get("faceCount"), int) else None,
                    "thumbnail_url": thumb if isinstance(thumb, str) else None,
                    "license": lic_label,
                }
            )
        return results

    def connect_sketchfab_oauth(
        self, *, timeout_sec: int = 180, open_browser: bool = True
    ) -> dict[str, object]:
        sketchfab = self.store.load()["sketchfab"]  # type: ignore[index]
        client_id = sketchfab["client_id"]
        client_secret = sketchfab["client_secret"]
        if not client_id or not client_secret:
            raise AssetError(
                "oauth_not_configured",
                "Set sketchfab_client_id and sketchfab_client_secret via configure_asset_providers first.",
            )

        state_token = secrets.token_hex(16)
        result_box: dict[str, str | None] = {"code": None, "error": None}
        done = threading.Event()

        class CallbackHandler(http.server.BaseHTTPRequestHandler):
            def do_GET(self) -> None:  # noqa: N802
                parsed = urllib.parse.urlsplit(self.path)
                if parsed.path != "/callback":
                    self.send_response(404)
                    self.end_headers()
                    return
                query = urllib.parse.parse_qs(parsed.query)
                if query.get("state", [None])[0] != state_token:
                    result_box["error"] = "State mismatch on Sketchfab callback."
                    self._reply_html("Login gagal: verifikasi sesi tidak cocok.")
                    done.set()
                    return
                if "error" in query:
                    result_box["error"] = str(query["error"][0])
                    self._reply_html("Login Sketchfab dibatalkan.")
                    done.set()
                    return
                result_box["code"] = query.get("code", [None])[0]
                self._reply_html("Login Sketchfab berhasil! Anda boleh menutup tab ini.")
                done.set()

            def _reply_html(self, message: str) -> None:
                body = (
                    "<!doctype html><meta charset='utf-8'>"
                    "<body style='font-family:sans-serif;padding:24px'>"
                    f"<h2>{message}</h2></body>"
                ).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, format: str, *args: object) -> None:
                return

        server = http.server.HTTPServer(("127.0.0.1", 0), CallbackHandler)
        port = server.server_address[1]
        redirect_uri = f"http://127.0.0.1:{port}/callback"
        thread = threading.Thread(target=self._serve_oauth, args=(server, done, timeout_sec), daemon=True)
        thread.start()
        try:
            auth_query = urllib.parse.urlencode(
                {
                    "response_type": "code",
                    "client_id": client_id,
                    "redirect_uri": redirect_uri,
                    "state": state_token,
                }
            )
            auth_url = f"{SKETCHFAB_AUTH_URL}?{auth_query}"
            if open_browser:
                webbrowser.open(auth_url)
            if not done.wait(timeout_sec):
                raise AssetError("oauth_timeout", "Timed out waiting for Sketchfab OAuth login.")
        finally:
            server.server_close()

        if result_box["error"] or not result_box["code"]:
            raise AssetError(
                "oauth_failed",
                result_box["error"] or "Sketchfab did not return an authorization code.",
            )

        form = urllib.parse.urlencode(
            {
                "grant_type": "authorization_code",
                "code": result_box["code"],
                "client_id": client_id,
                "client_secret": client_secret,
                "redirect_uri": redirect_uri,
            }
        ).encode("utf-8")
        tokens = self._post_token(form)
        updated = self.store.save_sketchfab_tokens(
            access_token=str(tokens["access_token"]),
            refresh_token=str(tokens.get("refresh_token")) if tokens.get("refresh_token") else None,
            expires_in=int(tokens.get("expires_in") or 3600),
        )
        return {
            "connected": True,
            "redirect_uri": redirect_uri,
            "expires_at": updated["sketchfab"]["expires_at"],  # type: ignore[index]
        }

    @staticmethod
    def _serve_oauth(
        server: http.server.HTTPServer, done: threading.Event, timeout_sec: int
    ) -> None:
        server.timeout = 0.5
        deadline = time.time() + timeout_sec
        while not done.is_set() and time.time() < deadline:
            server.handle_request()

    def _post_token(self, form_body: bytes) -> dict[str, object]:
        status, body = self._http_post(
            SKETCHFAB_TOKEN_URL,
            form_body,
            {"Content-Type": "application/x-www-form-urlencoded"},
        )
        self._raise_for_status(status, body, SKETCHFAB_TOKEN_URL)
        try:
            data = json.loads(body.decode("utf-8"))
        except ValueError as error:
            raise AssetError("oauth_failed", "Sketchfab token endpoint returned malformed JSON.") from error
        if not isinstance(data, dict) or not data.get("access_token"):
            raise AssetError("oauth_failed", "Sketchfab token response missing access_token.")
        return data

    def _ensure_sketchfab_token(self, *, force_refresh: bool = False) -> str:
        sketchfab = self.store.load()["sketchfab"]  # type: ignore[index]
        access = sketchfab["access_token"]
        refresh = sketchfab["refresh_token"]
        expires_at = sketchfab["expires_at"]
        now = time.time()
        still_fresh = access and (expires_at is None or int(expires_at) > now + 120)
        if still_fresh and not force_refresh:
            return str(access)

        client_id = sketchfab["client_id"]
        client_secret = sketchfab["client_secret"]
        if refresh and client_id and client_secret:
            form = urllib.parse.urlencode(
                {
                    "grant_type": "refresh_token",
                    "refresh_token": refresh,
                    "client_id": client_id,
                    "client_secret": client_secret,
                }
            ).encode("utf-8")
            tokens = self._post_token(form)
            self.store.save_sketchfab_tokens(
                access_token=str(tokens["access_token"]),
                refresh_token=str(tokens.get("refresh_token") or refresh),
                expires_in=int(tokens.get("expires_in") or 3600),
            )
            return str(tokens["access_token"])

        if access and not force_refresh:
            return str(access)
        raise AssetError(
            "auth_required",
            "Sketchfab login required for download. Configure OAuth client and run connect_sketchfab once.",
        )

    def download_sketchfab_model(self, asset_id: str) -> Path:
        safe_id = _validate_asset_id(asset_id)
        cache_dir = self.store.assets_root() / "sketchfab" / safe_id
        glb_path = cache_dir / f"{safe_id}.glb"
        if is_valid_glb(glb_path):
            return glb_path

        token = self._ensure_sketchfab_token(force_refresh=False)
        dl_url = f"{SKETCHFAB_API}/models/{safe_id}/download"
        try:
            manifest = self._get_json(dl_url, headers={"Authorization": f"Bearer {token}"})
        except AssetError as error:
            if error.code != "auth_failed":
                raise
            token = self._ensure_sketchfab_token(force_refresh=True)
            manifest = self._get_json(dl_url, headers={"Authorization": f"Bearer {token}"})

        gltf_info = manifest.get("gltf")
        if not isinstance(gltf_info, dict) or not isinstance(gltf_info.get("url"), str):
            raise AssetError("unsupported_format", f"Sketchfab model {safe_id} does not offer a glTF archive.")

        work_dir = cache_dir / "source"
        zip_path = cache_dir / f"{safe_id}.zip"
        _write_atomic(zip_path, self._get_bytes(gltf_info["url"]))
        extracted = _safe_extract_zip(zip_path, work_dir)
        zip_path.unlink(missing_ok=True)

        gltf_file = next((p for p in extracted if p.suffix.lower() == ".gltf"), None)
        if gltf_file is None:
            direct_glb = next((p for p in extracted if p.suffix.lower() == ".glb"), None)
            if direct_glb is not None and is_valid_glb(direct_glb):
                shutil.copyfile(direct_glb, glb_path)
                return glb_path
            raise AssetError("unsupported_format", "Sketchfab ZIP archive did not contain a .gltf file.")
        return pack_gltf_to_glb(gltf_file, glb_path)

    # ── Local Library ────────────────────────────────────────────────────────

    def search_local_assets(self, query: str, limit: int = 10) -> list[dict[str, object]]:
        matches: list[tuple[int, Path]] = []
        seen: set[Path] = set()
        for root in self.store.allowed_asset_roots():
            for path in self._walk_local(root, 0):
                resolved = path.resolve()
                if resolved in seen:
                    continue
                seen.add(resolved)
                score = _score_text(query, resolved.stem, resolved.parent.name, str(resolved))
                if score > 0:
                    matches.append((score, resolved))
        matches.sort(key=lambda item: (-item[0], item[1].name.lower()))
        results: list[dict[str, object]] = []
        for _, path in matches[:limit]:
            results.append(
                {
                    "provider": "local",
                    "asset_id": str(path),
                    "name": path.stem,
                    "format": path.suffix.lower().lstrip("."),
                    "tags": [path.parent.name],
                    "dimensions_mm": None,
                    "polycount": None,
                    "thumbnail_url": None,
                    "license": "local",
                }
            )
        return results

    def _walk_local(self, folder: Path, depth: int) -> list[Path]:
        if depth > LOCAL_SCAN_DEPTH or not folder.is_dir():
            return []
        found: list[Path] = []
        try:
            entries = list(folder.iterdir())
        except OSError:
            return []
        for entry in entries:
            if entry.name.startswith("."):
                continue
            if entry.is_dir():
                if depth == 0 and entry.name in ("polyhaven", "ambientcg", "polypizza", "sketchfab"):
                    continue
                found.extend(self._walk_local(entry, depth + 1))
            elif entry.is_file() and entry.suffix.lower() in ASSET_EXTENSIONS:
                found.append(entry)
        return found

    def resolve_local_asset(self, asset_id_or_path: str) -> Path:
        return self.store.validate_allowed_path(asset_id_or_path)

    # ── Unified Search & Preparation ─────────────────────────────────────────

    def search_3d_assets(
        self, query: str, provider: str = "all", limit: int = 10
    ) -> dict[str, object]:
        results: list[dict[str, object]] = []
        warnings: list[str] = []
        providers = (
            ("local", "polyhaven", "polypizza", "sketchfab")
            if provider == "all"
            else (provider,)
        )
        per_provider = max(2, (limit + len(providers) - 1) // len(providers)) if provider == "all" else limit

        dispatch = {
            "local": lambda: self.search_local_assets(query, per_provider),
            "polyhaven": lambda: self.search_polyhaven_models(query, per_provider),
            "polypizza": lambda: self.search_polypizza_models(query, per_provider),
            "sketchfab": lambda: self.search_sketchfab_models(query, per_provider),
        }
        buckets: list[list[dict[str, object]]] = []
        for name in providers:
            fn = dispatch.get(name)
            if fn is None:
                raise AssetError("invalid_provider", f"Unknown 3D asset provider: {name}")
            try:
                buckets.append(fn())
            except AssetError as error:
                if provider != "all":
                    raise
                warnings.append(f"{name}: {error.message}")

        if provider == "all":
            idx = 0
            while len(results) < limit and any(idx < len(b) for b in buckets):
                for bucket in buckets:
                    if idx < len(bucket) and len(results) < limit:
                        results.append(bucket[idx])
                idx += 1
        elif buckets:
            results = buckets[0][:limit]

        return {
            "query": query,
            "provider": provider,
            "results": results,
            "warnings": warnings,
        }

    def prepare_3d_asset(
        self, provider: str, asset_id: str, resolution: str = "1k"
    ) -> Path:
        if provider == "polyhaven":
            return self.download_polyhaven_model(asset_id, resolution)
        if provider == "polypizza":
            return self.download_polypizza_model(asset_id)
        if provider == "sketchfab":
            return self.download_sketchfab_model(asset_id)
        if provider == "local":
            return self.resolve_local_asset(asset_id)
        raise AssetError("invalid_provider", f"Unknown 3D asset provider: {provider}")

    def search_textures(
        self, query: str, provider: str = "all", limit: int = 10
    ) -> dict[str, object]:
        results: list[dict[str, object]] = []
        warnings: list[str] = []
        providers = ("polyhaven", "ambientcg") if provider == "all" else (provider,)
        per_provider = max(2, (limit + len(providers) - 1) // len(providers)) if provider == "all" else limit

        dispatch = {
            "polyhaven": lambda: self.search_polyhaven_textures(query, per_provider),
            "ambientcg": lambda: self.search_ambientcg_textures(query, per_provider),
        }
        buckets: list[list[dict[str, object]]] = []
        for name in providers:
            fn = dispatch.get(name)
            if fn is None:
                raise AssetError("invalid_provider", f"Unknown texture provider: {name}")
            try:
                buckets.append(fn())
            except AssetError as error:
                if provider != "all":
                    raise
                warnings.append(f"{name}: {error.message}")

        if provider == "all":
            idx = 0
            while len(results) < limit and any(idx < len(b) for b in buckets):
                for bucket in buckets:
                    if idx < len(bucket) and len(results) < limit:
                        results.append(bucket[idx])
                idx += 1
        elif buckets:
            results = buckets[0][:limit]

        return {
            "query": query,
            "provider": provider,
            "results": results,
            "warnings": warnings,
        }

    def prepare_texture(
        self, provider: str, asset_id: str, resolution: str = "1k"
    ) -> dict[str, object]:
        if provider == "polyhaven":
            return self.download_polyhaven_texture(asset_id, resolution)
        if provider == "ambientcg":
            return self.download_ambientcg_texture(asset_id, resolution)
        raise AssetError("invalid_provider", f"Unknown texture provider: {provider}")
