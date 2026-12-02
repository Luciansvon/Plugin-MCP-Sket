"""Persistent local credential and asset library store for SketchUp MCP."""

from __future__ import annotations

import json
import os
import tempfile
import time
from pathlib import Path

from .bridge import state_directory

CREDENTIAL_VERSION = 1
MAX_CREDENTIALS_BYTES = 131_072
ASSET_EXTENSIONS = (".skp", ".glb", ".gltf", ".dae", ".3ds", ".stl", ".usdz")


class AssetError(RuntimeError):
    """Structured error raised by asset provider, packing, or storage operations."""

    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code
        self.message = message


def _clean_secret(value: object) -> str | None:
    if isinstance(value, str) and value.strip():
        return value.strip()
    return None


class CredentialStore:
    """Persists provider tokens and local asset library folders outside the repo."""

    def __init__(self, state_dir: Path | None = None) -> None:
        self._state_dir = state_dir

    def root(self) -> Path:
        folder = self._state_dir if self._state_dir is not None else state_directory()
        folder.mkdir(parents=True, exist_ok=True)
        return folder

    def credentials_path(self) -> Path:
        return self.root() / "credentials.json"

    def assets_root(self) -> Path:
        assets = self.root() / "assets"
        assets.mkdir(parents=True, exist_ok=True)
        (assets / "local").mkdir(parents=True, exist_ok=True)
        return assets

    def load(self) -> dict[str, object]:
        path = self.credentials_path()
        default = self._empty_state()
        if not path.is_file():
            return default
        try:
            raw = path.read_bytes()
            if len(raw) > MAX_CREDENTIALS_BYTES:
                raise ValueError("Credentials file exceeds size limit.")
            loaded = json.loads(raw.decode("utf-8"))
        except (OSError, ValueError) as error:
            raise AssetError(
                "invalid_credentials_file",
                f"Could not read local credentials file at {path}: {error}",
            ) from error
        if not isinstance(loaded, dict):
            return default

        pizza = loaded.get("poly_pizza")
        sketchfab = loaded.get("sketchfab")
        dirs = loaded.get("local_asset_dirs")
        return {
            "version": CREDENTIAL_VERSION,
            "poly_pizza": {
                "api_key": _clean_secret(
                    pizza.get("api_key") if isinstance(pizza, dict) else None
                )
            },
            "sketchfab": {
                "client_id": _clean_secret(
                    sketchfab.get("client_id") if isinstance(sketchfab, dict) else None
                ),
                "client_secret": _clean_secret(
                    sketchfab.get("client_secret")
                    if isinstance(sketchfab, dict)
                    else None
                ),
                "access_token": _clean_secret(
                    sketchfab.get("access_token")
                    if isinstance(sketchfab, dict)
                    else None
                ),
                "refresh_token": _clean_secret(
                    sketchfab.get("refresh_token")
                    if isinstance(sketchfab, dict)
                    else None
                ),
                "expires_at": (
                    int(sketchfab["expires_at"])
                    if isinstance(sketchfab, dict)
                    and isinstance(sketchfab.get("expires_at"), int)
                    else None
                ),
            },
            "local_asset_dirs": self._normalize_dirs(dirs),
        }

    def save(self, data: dict[str, object]) -> None:
        path = self.credentials_path()
        payload = json.dumps(data, indent=2, ensure_ascii=False).encode("utf-8")
        with tempfile.NamedTemporaryFile(
            prefix=".credentials-", dir=path.parent, delete=False
        ) as handle:
            pending = Path(handle.name)
            handle.write(payload)
        try:
            os.replace(pending, path)
            try:
                os.chmod(path, 0o600)
            except OSError:
                pass
        finally:
            pending.unlink(missing_ok=True)

    def configure(
        self,
        *,
        poly_pizza_api_key: str | None = None,
        sketchfab_client_id: str | None = None,
        sketchfab_client_secret: str | None = None,
        sketchfab_access_token: str | None = None,
        sketchfab_refresh_token: str | None = None,
        add_local_dir: str | None = None,
        remove_local_dir: str | None = None,
        clear_sketchfab_tokens: bool = False,
    ) -> dict[str, object]:
        state = self.load()
        pizza = state["poly_pizza"]
        sketchfab = state["sketchfab"]
        dirs = list(state["local_asset_dirs"])

        if poly_pizza_api_key is not None:
            pizza["api_key"] = _clean_secret(poly_pizza_api_key)
        if sketchfab_client_id is not None:
            sketchfab["client_id"] = _clean_secret(sketchfab_client_id)
        if sketchfab_client_secret is not None:
            sketchfab["client_secret"] = _clean_secret(sketchfab_client_secret)
        if sketchfab_access_token is not None:
            sketchfab["access_token"] = _clean_secret(sketchfab_access_token)
        if sketchfab_refresh_token is not None:
            sketchfab["refresh_token"] = _clean_secret(sketchfab_refresh_token)
        if clear_sketchfab_tokens:
            sketchfab["access_token"] = None
            sketchfab["refresh_token"] = None
            sketchfab["expires_at"] = None

        if add_local_dir is not None:
            candidate = Path(add_local_dir)
            if not candidate.is_absolute() or not candidate.is_dir():
                raise AssetError(
                    "invalid_directory",
                    "Local asset folder must be an existing absolute directory.",
                )
            resolved = str(candidate.resolve())
            if resolved not in dirs:
                dirs.append(resolved)

        if remove_local_dir is not None:
            target = (
                str(Path(remove_local_dir).resolve())
                if Path(remove_local_dir).is_absolute()
                else remove_local_dir
            )
            dirs = [item for item in dirs if item != target and item != remove_local_dir]

        state["local_asset_dirs"] = dirs
        self.save(state)
        return self.status()

    def save_sketchfab_tokens(
        self,
        *,
        access_token: str,
        refresh_token: str | None,
        expires_in: int,
    ) -> dict[str, object]:
        state = self.load()
        sketchfab = state["sketchfab"]
        sketchfab["access_token"] = _clean_secret(access_token)
        if refresh_token:
            sketchfab["refresh_token"] = _clean_secret(refresh_token)
        sketchfab["expires_at"] = int(time.time()) + max(0, int(expires_in))
        self.save(state)
        return state

    def allowed_asset_roots(self) -> list[Path]:
        state = self.load()
        roots = [self.assets_root().resolve()]
        for raw_dir in state["local_asset_dirs"]:
            candidate = Path(str(raw_dir))
            if candidate.is_dir():
                resolved = candidate.resolve()
                if resolved not in roots:
                    roots.append(resolved)
        return roots

    def validate_allowed_path(self, file_path: str) -> Path:
        candidate = Path(file_path)
        if not candidate.is_absolute():
            raise AssetError("path_not_allowed", "Asset path must be absolute.")
        try:
            resolved = candidate.resolve(strict=True)
        except OSError as error:
            raise AssetError("file_not_found", f"Asset file does not exist: {file_path}") from error
        if not resolved.is_file():
            raise AssetError("file_not_found", f"Asset path is not a regular file: {file_path}")
        if resolved.suffix.lower() not in ASSET_EXTENSIONS:
            raise AssetError(
                "unsupported_format",
                f"Unsupported 3D asset extension: {resolved.suffix}",
            )
        if not any(resolved.is_relative_to(root) for root in self.allowed_asset_roots()):
            raise AssetError(
                "path_not_allowed",
                "Asset path must reside inside the MCP asset cache or a configured local library folder.",
            )
        return resolved

    def status(self) -> dict[str, object]:
        state = self.load()
        pizza = state["poly_pizza"]
        sketchfab = state["sketchfab"]
        local_default = str((self.assets_root() / "local").resolve())
        return {
            "credentials_path": str(self.credentials_path().resolve()),
            "polyhaven": {"ready": True, "requires_auth": False},
            "ambientcg": {"ready": True, "requires_auth": False},
            "polypizza": {
                "ready": bool(pizza["api_key"]),
                "requires_auth": True,
            },
            "sketchfab": {
                "search_ready": True,
                "download_ready": bool(
                    sketchfab["access_token"] or sketchfab["refresh_token"]
                ),
                "oauth_configured": bool(
                    sketchfab["client_id"] and sketchfab["client_secret"]
                ),
                "token_expires_at": sketchfab["expires_at"],
            },
            "local": {
                "ready": True,
                "default_dir": local_default,
                "extra_dirs": list(state["local_asset_dirs"]),
            },
        }

    @staticmethod
    def _empty_state() -> dict[str, object]:
        return {
            "version": CREDENTIAL_VERSION,
            "poly_pizza": {"api_key": None},
            "sketchfab": {
                "client_id": None,
                "client_secret": None,
                "access_token": None,
                "refresh_token": None,
                "expires_at": None,
            },
            "local_asset_dirs": [],
        }

    @staticmethod
    def _normalize_dirs(raw: object) -> list[str]:
        if not isinstance(raw, list):
            return []
        result: list[str] = []
        for entry in raw:
            if isinstance(entry, str) and entry.strip():
                path = Path(entry.strip())
                if path.is_absolute() and entry.strip() not in result:
                    result.append(entry.strip())
        return result
