import asyncio
import base64
from pathlib import Path
from typing import Annotated, Protocol, TypeVar

from mcp.server import MCPServer
from mcp.server.mcpserver.exceptions import ToolError
from mcp.types import CallToolResult, ImageContent, TextContent, ToolAnnotations
from pydantic import Field, ValidationError

from .assets import AssetManager
from .bridge import BridgeClient, BridgeError
from .credentials import AssetError, CredentialStore
from .studio_render import render_gallery_cycles, render_scene_cycles
from .schemas import (
    ORIGIN_MM,
    AngleDeg,
    AppliedTextureResult,
    AssetId,
    AssetProvider,
    AssetSearchResult,
    AssetSource,
    Axis,
    BatchResult,
    BatchStep,
    BomExportView,
    BomGlueRate,
    BomKerf,
    BomMarginPercent,
    BomMoney,
    BomPercent,
    BomScope,
    BomSheetLength,
    BridgeResult,
    Camera,
    CloseModelResult,
    Color,
    CopyCount,
    DeletedGroup,
    Delta,
    EcosystemPluginList,
    EntityPath,
    ExportFormat,
    ExportResult,
    FilePath,
    Group,
    GroupBatch,
    GroupId,
    GroupIds,
    GroupPage,
    ImportedAssetResult,
    Length,
    Limit,
    Material,
    MaterialPage,
    ModelId,
    ModelInfo,
    Name,
    NewModelResult,
    OAuthTimeout,
    Offset,
    Opacity,
    OpenPluginPanelResult,
    Origin,
    Pivot,
    Pixels,
    PluginId,
    PluginToolCallResult,
    PluginToolName,
    PolygonPoints,
    Preview,
    PreviewLabel,
    PreviewProgress,
    ProviderStatus,
    ReloadPluginsResult,
    RenderPreviewAck,
    RenderStage,
    Resolution,
    ScaleFactors,
    SearchLimit,
    SearchQuery,
    Segments,
    SelectionInfo,
    SequenceDigits,
    SequenceIndex,
    SketchfabConnectResult,
    StudioAngle,
    StudioGalleryResult,
    StudioPixels,
    StudioRenderResult,
    StudioSamples,
    TextureProvider,
    TextureSearchResult,
    TextureSource,
    TexturedMaterial,
    Transparency,
    UndoResult,
    View,
    VisibilityState,
)

Result = TypeVar("Result", bound=BridgeResult)
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
MAX_IMAGE_BYTES = 4 * 1024 * 1024

READ = ToolAnnotations(read_only_hint=True, open_world_hint=False)
ADD = ToolAnnotations(
    read_only_hint=False,
    destructive_hint=False,
    idempotent_hint=False,
    open_world_hint=False,
)
CHANGE = ToolAnnotations(
    read_only_hint=False,
    destructive_hint=True,
    idempotent_hint=False,
    open_world_hint=False,
)
CAMERA = ToolAnnotations(
    read_only_hint=False,
    destructive_hint=True,
    idempotent_hint=True,
    open_world_hint=False,
)
EXTERNAL_READ = ToolAnnotations(read_only_hint=True, open_world_hint=True)
EXTERNAL_ADD = ToolAnnotations(
    read_only_hint=False,
    destructive_hint=False,
    idempotent_hint=False,
    open_world_hint=True,
)


class Bridge(Protocol):
    async def call(
        self, command: str, arguments: dict[str, object]
    ) -> dict[str, object]: ...


def _read_preview_image(preview_path: str, bridge: Bridge) -> bytes | None:
    candidate = Path(preview_path)
    try:
        resolved = candidate.resolve(strict=True)
        if isinstance(bridge, BridgeClient):
            render_dir = bridge.render_directory().resolve()
            if resolved.parent != render_dir:
                return None
        if not resolved.is_file() or resolved.suffix.lower() != ".png":
            return None
        if resolved.stat().st_size > MAX_IMAGE_BYTES:
            return None
        raw = resolved.read_bytes()
    except OSError:
        return None
    if len(raw) > MAX_IMAGE_BYTES or not raw.startswith(PNG_SIGNATURE):
        return None
    return raw


def create_server(
    bridge: Bridge | None = None, asset_manager: AssetManager | None = None
) -> MCPServer:
    active_bridge = BridgeClient() if bridge is None else bridge
    if asset_manager is not None:
        manager = asset_manager
    else:
        store = (
            CredentialStore(active_bridge.state_dir())
            if isinstance(active_bridge, BridgeClient)
            else CredentialStore()
        )
        manager = AssetManager(store)

    server = MCPServer(
        "sketchup-mcp",
        title="SketchUp Desktop",
        version="0.6.0",
        instructions=(
            "SketchUp MCP Bridge auto-starts when SketchUp Desktop opens (or manually via Extensions > SketchUp MCP > Start Bridge). "
            "Call get_model_info first and use its model_id for subsequent calls. "
            "If the active model changes, call get_model_info again. All geometry values use millimeters."
        ),
    )

    async def invoke(
        command: str, result_type: type[Result], **arguments: object
    ) -> Result:
        try:
            response = await active_bridge.call(command, arguments)
        except BridgeError as error:
            raise ToolError(f"{error.code}: {error.message}") from error
        try:
            return result_type.model_validate(response)
        except ValidationError as error:
            raise ToolError(
                f"invalid_bridge_result: SketchUp returned unexpected data for {command}. "
                "Check the model before retrying."
            ) from error

    def validate_model(result_type: type[Result], data: object) -> Result:
        try:
            return result_type.model_validate(data)
        except ValidationError as error:
            raise ToolError(
                f"invalid_asset_result: Unexpected asset engine response: {error}"
            ) from error

    async def run_asset_task(fn, *args: object, **kwargs: object):
        try:
            return await asyncio.to_thread(fn, *args, **kwargs)
        except AssetError as error:
            raise ToolError(f"{error.code}: {error.message}") from error

    @server.tool(annotations=READ)
    async def get_model_info() -> ModelInfo:
        """Get the active model's session ID, title, SketchUp version, units, read-only lock, and group edit status."""
        return await invoke("get_model_info", ModelInfo)

    @server.tool(annotations=READ)
    async def list_groups(
        model_id: ModelId, limit: Limit = 50, offset: Offset = 0
    ) -> GroupPage:
        """List top-level groups with persistent IDs, materials and world bounds in millimeters."""
        return await invoke(
            "list_groups", GroupPage, model_id=model_id, limit=limit, offset=offset
        )

    @server.tool(annotations=ADD)
    async def create_box(
        model_id: ModelId,
        name: Name,
        width_mm: Length,
        depth_mm: Length,
        height_mm: Length,
        origin_mm: Origin = ORIGIN_MM,
    ) -> Group:
        """Add a top-level box extending from its origin in +X (width), +Y (depth), and +Z (height)."""
        return await invoke(
            "create_box",
            Group,
            model_id=model_id,
            name=name,
            width_mm=width_mm,
            depth_mm=depth_mm,
            height_mm=height_mm,
            origin_mm=list(origin_mm),
        )

    @server.tool(annotations=ADD)
    async def create_cylinder(
        model_id: ModelId,
        name: Name,
        radius_mm: Length,
        height_mm: Length,
        origin_mm: Origin = ORIGIN_MM,
        segments: Segments = 32,
    ) -> Group:
        """Add a top-level cylinder centered on its base origin and rising along +Z."""
        return await invoke(
            "create_cylinder",
            Group,
            model_id=model_id,
            name=name,
            radius_mm=radius_mm,
            height_mm=height_mm,
            origin_mm=list(origin_mm),
            segments=segments,
        )

    @server.tool(annotations=ADD)
    async def create_polygon(
        model_id: ModelId,
        name: Name,
        points_mm: PolygonPoints,
        height_mm: Length,
        origin_mm: Origin = ORIGIN_MM,
    ) -> Group:
        """Extrude a closed 2D [X, Y] polygon profile along +Z as a top-level solid group."""
        return await invoke(
            "create_polygon",
            Group,
            model_id=model_id,
            name=name,
            points_mm=[list(point) for point in points_mm],
            height_mm=height_mm,
            origin_mm=list(origin_mm),
        )

    @server.tool(annotations=CHANGE)
    async def move_group(
        model_id: ModelId, group_id: GroupId, delta_mm: Delta
    ) -> Group:
        """Move a top-level group by a relative displacement and return its updated bounds."""
        return await invoke(
            "move_group",
            Group,
            model_id=model_id,
            group_id=group_id,
            delta_mm=list(delta_mm),
        )

    @server.tool(annotations=CHANGE)
    async def rotate_group(
        model_id: ModelId,
        group_id: GroupId,
        axis: Axis,
        angle_deg: AngleDeg,
        pivot_mm: Pivot | None = None,
    ) -> Group:
        """Rotate a top-level group around x, y, or z axis in degrees (defaults to group bounds center)."""
        payload: dict[str, object] = {
            "model_id": model_id,
            "group_id": group_id,
            "axis": axis,
            "angle_deg": angle_deg,
        }
        if pivot_mm is not None:
            payload["pivot_mm"] = list(pivot_mm)
        return await invoke("rotate_group", Group, **payload)

    @server.tool(annotations=CHANGE)
    async def scale_group(
        model_id: ModelId,
        group_id: GroupId,
        factors: ScaleFactors,
        pivot_mm: Pivot | None = None,
    ) -> Group:
        """Scale a top-level group along [X, Y, Z] around its center or a custom pivot in mm."""
        payload: dict[str, object] = {
            "model_id": model_id,
            "group_id": group_id,
            "factors": list(factors),
        }
        if pivot_mm is not None:
            payload["pivot_mm"] = list(pivot_mm)
        return await invoke("scale_group", Group, **payload)

    @server.tool(annotations=ADD)
    async def duplicate_group(
        model_id: ModelId,
        group_id: GroupId,
        delta_mm: Delta = ORIGIN_MM,
        count: CopyCount = 1,
        name_prefix: Name | None = None,
    ) -> GroupBatch:
        """Duplicate a top-level group 1-20 times, stepping each copy by delta_mm."""
        payload: dict[str, object] = {
            "model_id": model_id,
            "group_id": group_id,
            "delta_mm": list(delta_mm),
            "count": count,
        }
        if name_prefix is not None:
            payload["name_prefix"] = name_prefix
        return await invoke("duplicate_group", GroupBatch, **payload)

    @server.tool(annotations=CHANGE)
    async def rename_group(
        model_id: ModelId, group_id: GroupId, name: Name
    ) -> Group:
        """Rename an existing top-level group."""
        return await invoke(
            "rename_group", Group, model_id=model_id, group_id=group_id, name=name
        )

    @server.tool(annotations=CHANGE)
    async def delete_group(
        model_id: ModelId, group_id: GroupId
    ) -> DeletedGroup:
        """Delete an unlocked top-level group from the active model."""
        return await invoke(
            "delete_group", DeletedGroup, model_id=model_id, group_id=group_id
        )

    @server.tool(annotations=ADD)
    async def create_material(
        model_id: ModelId, name: Name, color_hex: Color, opacity: Opacity = 1.0
    ) -> Material:
        """Create a named material with #RRGGBB color and opacity from 0 (clear) to 1 (opaque)."""
        return await invoke(
            "create_material",
            Material,
            model_id=model_id,
            name=name,
            color_hex=color_hex,
            opacity=opacity,
        )

    @server.tool(annotations=CHANGE)
    async def apply_material(
        model_id: ModelId, group_id: GroupId, material_name: Name
    ) -> Group:
        """Assign an existing named material to a top-level group."""
        return await invoke(
            "apply_material",
            Group,
            model_id=model_id,
            group_id=group_id,
            material_name=material_name,
        )

    @server.tool(annotations=READ)
    async def list_materials(
        model_id: ModelId, limit: Limit = 50, offset: Offset = 0
    ) -> MaterialPage:
        """List materials defined in the active SketchUp model."""
        return await invoke(
            "list_materials",
            MaterialPage,
            model_id=model_id,
            limit=limit,
            offset=offset,
        )

    @server.tool(annotations=READ)
    async def get_selection(model_id: ModelId) -> SelectionInfo:
        """Return top-level groups currently selected by the user in the SketchUp viewport."""
        return await invoke("get_selection", SelectionInfo, model_id=model_id)

    @server.tool(annotations=CAMERA)
    async def select_group(
        model_id: ModelId, group_id: GroupId, zoom: Transparency = False
    ) -> Group:
        """Select a top-level group in the viewport and optionally zoom to frame it."""
        return await invoke(
            "select_group", Group, model_id=model_id, group_id=group_id, zoom=zoom
        )

    @server.tool(annotations=CAMERA)
    async def select_groups(
        model_id: ModelId, group_ids: GroupIds, zoom: Transparency = False
    ) -> SelectionInfo:
        """Select zero or more top-level groups in the viewport and optionally frame them."""
        return await invoke(
            "select_groups",
            SelectionInfo,
            model_id=model_id,
            group_ids=list(group_ids),
            zoom=zoom,
        )

    @server.tool(annotations=ADD)
    async def new_model(
        model_id: ModelId, clear_template: Transparency = True
    ) -> NewModelResult:
        """Open a new unsaved scratch SketchUp model tab and optionally clear template starter entities."""
        return await invoke(
            "new_model",
            NewModelResult,
            model_id=model_id,
            clear_template=clear_template,
        )

    @server.tool(annotations=CHANGE)
    async def close_model(
        model_id: ModelId, ignore_changes: Transparency = True
    ) -> CloseModelResult:
        """Close an unsaved scratch SketchUp tab created via new_model without touching saved files."""
        return await invoke(
            "close_model",
            CloseModelResult,
            model_id=model_id,
            ignore_changes=ignore_changes,
        )

    @server.tool(annotations=CAMERA)
    async def set_camera(
        model_id: ModelId,
        view: View = "isometric",
        perspective: Transparency = False,
    ) -> Camera:
        """Frame the active model from an isometric, front, right or top preset in parallel or perspective mode."""
        return await invoke(
            "set_camera",
            Camera,
            model_id=model_id,
            view=view,
            perspective=perspective,
        )

    @server.tool(annotations=ADD)
    async def render_view(
        model_id: ModelId,
        width_px: Pixels = 1280,
        height_px: Pixels = 960,
        transparent: Transparency = False,
        include_image: Transparency = True,
    ) -> CallToolResult:
        """Export the current SketchUp viewport to a new local PNG and optionally attach the image for inspection."""
        preview = await invoke(
            "render_view",
            Preview,
            model_id=model_id,
            width_px=width_px,
            height_px=height_px,
            transparent=transparent,
        )
        content: list[TextContent | ImageContent] = [
            TextContent(type="text", text=preview.model_dump_json())
        ]
        if include_image:
            raw = _read_preview_image(preview.path, active_bridge)
            if raw is not None:
                content.append(
                    ImageContent(
                        type="image",
                        data=base64.b64encode(raw).decode("ascii"),
                        mimeType="image/png",
                    )
                )
        return CallToolResult(
            content=content,
            structuredContent=preview.model_dump(),
        )

    @server.tool(annotations=CHANGE)
    async def undo(model_id: ModelId) -> UndoResult:
        """Undo the most recent operation in the active SketchUp model."""
        return await invoke("undo", UndoResult, model_id=model_id)

    @server.tool(annotations=CHANGE)
    async def run_batch(
        model_id: ModelId,
        steps: Annotated[list[BatchStep], Field(min_length=1, max_length=25)],
        name: Name = "MCP Batch",
    ) -> BatchResult:
        """Execute 1-25 modeling commands inside one SketchUp Undo operation. Supports $step_N as group_id."""
        return await invoke(
            "run_batch",
            BatchResult,
            model_id=model_id,
            name=name,
            steps=[step.model_dump() for step in steps],
        )

    @server.tool(annotations=ADD)
    async def import_asset(
        model_id: ModelId,
        file_path: FilePath,
        name: Name,
        origin_mm: Origin = ORIGIN_MM,
        target_height_mm: Length | None = None,
        rotation_z_deg: AngleDeg = 0.0,
    ) -> Group:
        """Import a local .skp, .glb, .gltf, .dae, .3ds, .stl, or .usdz file as an auto-grounded top-level group."""
        try:
            resolved = manager.store.validate_allowed_path(file_path)
        except AssetError as error:
            raise ToolError(f"{error.code}: {error.message}") from error
        payload: dict[str, object] = {
            "model_id": model_id,
            "file_path": str(resolved),
            "name": name,
            "origin_mm": list(origin_mm),
            "rotation_z_deg": rotation_z_deg,
        }
        if target_height_mm is not None:
            payload["target_height_mm"] = target_height_mm
        return await invoke("import_asset", Group, **payload)

    @server.tool(annotations=ADD)
    async def create_textured_material(
        model_id: ModelId,
        name: Name,
        diffuse_path: FilePath,
        width_mm: Length = 1000.0,
        height_mm: Length = 1000.0,
        normal_path: FilePath | None = None,
        roughness_path: FilePath | None = None,
        ao_path: FilePath | None = None,
        metallic_path: FilePath | None = None,
        opacity: Opacity = 1.0,
        overwrite: Transparency = False,
    ) -> TexturedMaterial:
        """Create a textured material (and native PBR maps on SketchUp 2025+) from local JPG/PNG images."""
        payload: dict[str, object] = {
            "model_id": model_id,
            "name": name,
            "diffuse_path": diffuse_path,
            "width_mm": width_mm,
            "height_mm": height_mm,
            "opacity": opacity,
            "overwrite": overwrite,
        }
        for key, value in (
            ("normal_path", normal_path),
            ("roughness_path", roughness_path),
            ("ao_path", ao_path),
            ("metallic_path", metallic_path),
        ):
            if value is not None:
                payload[key] = value
        return await invoke("create_textured_material", TexturedMaterial, **payload)

    @server.tool(annotations=CHANGE)
    async def configure_asset_providers(
        poly_pizza_api_key: str | None = None,
        sketchfab_client_id: str | None = None,
        sketchfab_client_secret: str | None = None,
        sketchfab_access_token: str | None = None,
        sketchfab_refresh_token: str | None = None,
        add_local_dir: str | None = None,
        remove_local_dir: str | None = None,
        clear_sketchfab_tokens: Transparency = False,
    ) -> ProviderStatus:
        """Save or inspect persistent credentials and local asset library folders in %LOCALAPPDATA%\\BimaSketchUpMCP."""
        status = await run_asset_task(
            manager.store.configure,
            poly_pizza_api_key=poly_pizza_api_key,
            sketchfab_client_id=sketchfab_client_id,
            sketchfab_client_secret=sketchfab_client_secret,
            sketchfab_access_token=sketchfab_access_token,
            sketchfab_refresh_token=sketchfab_refresh_token,
            add_local_dir=add_local_dir,
            remove_local_dir=remove_local_dir,
            clear_sketchfab_tokens=clear_sketchfab_tokens,
        )
        return validate_model(ProviderStatus, status)

    @server.tool(annotations=EXTERNAL_ADD)
    async def connect_sketchfab(
        timeout_sec: OAuthTimeout = 180,
    ) -> SketchfabConnectResult:
        """Open Sketchfab OAuth 2.0 login once in the browser and persist auto-refreshing tokens locally."""
        connected = await run_asset_task(
            manager.connect_sketchfab_oauth, timeout_sec=timeout_sec
        )
        return validate_model(SketchfabConnectResult, connected)

    @server.tool(annotations=EXTERNAL_READ)
    async def search_3d_assets(
        query: SearchQuery,
        provider: AssetProvider = "all",
        limit: SearchLimit = 10,
    ) -> AssetSearchResult:
        """Search 3D models across local folders, Poly Haven (CC0), Poly Pizza, and Sketchfab."""
        result = await run_asset_task(manager.search_3d_assets, query, provider, limit)
        return validate_model(AssetSearchResult, result)

    @server.tool(annotations=EXTERNAL_ADD)
    async def import_3d_asset(
        model_id: ModelId,
        provider: AssetSource,
        asset_id: AssetId,
        name: Name,
        origin_mm: Origin = ORIGIN_MM,
        target_height_mm: Length | None = None,
        rotation_z_deg: AngleDeg = 0.0,
        resolution: Resolution = "1k",
    ) -> ImportedAssetResult:
        """Download, pack (.gltf -> .glb), cache, and import a 3D asset into the active SketchUp model."""
        cached_path = await run_asset_task(
            manager.prepare_3d_asset, provider, asset_id, resolution
        )
        payload: dict[str, object] = {
            "model_id": model_id,
            "file_path": str(cached_path),
            "name": name,
            "origin_mm": list(origin_mm),
            "rotation_z_deg": rotation_z_deg,
        }
        if target_height_mm is not None:
            payload["target_height_mm"] = target_height_mm
        group = await invoke("import_asset", Group, **payload)
        return validate_model(
            ImportedAssetResult,
            {
                "provider": provider,
                "asset_id": asset_id,
                "cached_path": str(cached_path),
                "group": group.model_dump(),
            },
        )

    @server.tool(annotations=EXTERNAL_READ)
    async def search_textures(
        query: SearchQuery,
        provider: TextureProvider = "all",
        limit: SearchLimit = 10,
    ) -> TextureSearchResult:
        """Search CC0 PBR surface textures across Poly Haven and ambientCG."""
        result = await run_asset_task(manager.search_textures, query, provider, limit)
        return validate_model(TextureSearchResult, result)

    @server.tool(annotations=EXTERNAL_ADD)
    async def apply_external_texture(
        model_id: ModelId,
        provider: TextureSource,
        asset_id: AssetId,
        group_id: GroupId | None = None,
        material_name: Name | None = None,
        width_mm: Length | None = None,
        height_mm: Length | None = None,
        resolution: Resolution = "2k",
    ) -> AppliedTextureResult:
        """Download CC0 PBR texture maps, create the material in SketchUp, and optionally apply it to a group."""
        prepared = await run_asset_task(
            manager.prepare_texture, provider, asset_id, resolution
        )
        resolved_name = (material_name or f"{provider}_{asset_id}")[:80]
        resolved_w = float(width_mm if width_mm is not None else prepared["width_mm"])
        resolved_h = float(height_mm if height_mm is not None else prepared["height_mm"])

        mat_payload: dict[str, object] = {
            "model_id": model_id,
            "name": resolved_name,
            "diffuse_path": str(prepared["diffuse_path"]),
            "width_mm": resolved_w,
            "height_mm": resolved_h,
            "opacity": 1.0,
            "overwrite": True,
        }
        for key in ("normal_path", "roughness_path", "ao_path", "metallic_path"):
            val = prepared.get(key)
            if isinstance(val, str) and val:
                mat_payload[key] = val

        material = await invoke("create_textured_material", TexturedMaterial, **mat_payload)
        applied_group = None
        if group_id is not None:
            applied_group = await invoke(
                "apply_material",
                Group,
                model_id=model_id,
                group_id=group_id,
                material_name=material.name,
            )

        return validate_model(
            AppliedTextureResult,
            {
                "provider": provider,
                "asset_id": asset_id,
                "material": material.model_dump(),
                "group": applied_group.model_dump() if applied_group is not None else None,
                "maps": {
                    key: prepared.get(key)  # type: ignore[misc]
                    for key in (
                        "diffuse_path",
                        "normal_path",
                        "roughness_path",
                        "ao_path",
                        "metallic_path",
                    )
                },
            },
        )

    ANGLE_LABELS = {
        "hero": "Sudut Utama Kanan",
        "left": "Sudut Kiri Jendela",
        "front": "Tampak Depan Produk",
        "detail_chair": "Detail Kursi & Meja Kopi",
        "detail_desk": "Detail Meja & Rak",
        "isometric": "Tampak Sudut Atas",
    }

    def make_panel_streamer(loop: asyncio.AbstractEventLoop, model_id: str):
        def callback(
            stage: str,
            progress: int,
            label: str,
            path: str | None = None,
            width_px: int | None = None,
            height_px: int | None = None,
        ) -> None:
            payload: dict[str, object] = {
                "model_id": model_id,
                "stage": stage,
                "progress": progress,
                "label": label,
            }
            if path is not None:
                payload["path"] = path
            if width_px is not None:
                payload["width_px"] = width_px
            if height_px is not None:
                payload["height_px"] = height_px
            fut = asyncio.run_coroutine_threadsafe(
                active_bridge.call("push_render_preview", payload), loop
            )
            fut.result(timeout=4.0)

        return callback

    @server.tool(annotations=READ)
    async def export_model(
        model_id: ModelId, format: ExportFormat = "usdz"
    ) -> ExportResult:
        """Export the active SketchUp model silently to .usdz, .obj, .fbx, or .dae inside the local MCP folder."""
        return await invoke("export_model", ExportResult, model_id=model_id, format=format)

    @server.tool(annotations=ADD)
    async def push_render_preview(
        model_id: ModelId,
        stage: RenderStage = "rendering",
        progress: PreviewProgress = 0,
        label: PreviewLabel = "Render studio",
        path: FilePath | None = None,
        width_px: StudioPixels | None = None,
        height_px: StudioPixels | None = None,
    ) -> RenderPreviewAck:
        """Push a live render progress update or preview image straight to the SketchUp MCP panel."""
        payload: dict[str, object] = {
            "model_id": model_id,
            "stage": stage,
            "progress": progress,
            "label": label,
        }
        if path is not None:
            payload["path"] = path
        if width_px is not None:
            payload["width_px"] = width_px
        if height_px is not None:
            payload["height_px"] = height_px
        return await invoke("push_render_preview", RenderPreviewAck, **payload)

    @server.tool(annotations=ADD)
    async def render_studio_cycles(
        model_id: ModelId,
        width_px: StudioPixels = 2560,
        height_px: StudioPixels = 1440,
        samples: StudioSamples = 128,
        angle: StudioAngle = "hero",
        depth_of_field: Transparency = False,
        format: ExportFormat = "usdz",
        include_image: Transparency = True,
        live_panel_preview: Transparency = True,
    ) -> CallToolResult:
        """Export the active SketchUp model, stream live draft preview to the SketchUp panel, and render sharp 2K/4K Cycles studio output."""
        exported = await invoke("export_model", ExportResult, model_id=model_id, format=format)
        renders_dir = (
            active_bridge.render_directory()
            if isinstance(active_bridge, BridgeClient)
            else manager.store.root() / "renders"
        )
        loop = asyncio.get_running_loop()
        on_progress = make_panel_streamer(loop, model_id) if live_panel_preview else None
        render_data = await run_asset_task(
            render_scene_cycles,
            scene_path=Path(exported.path),
            renders_dir=renders_dir,
            manager=manager,
            width_px=width_px,
            height_px=height_px,
            samples=samples,
            angle=angle,
            depth_of_field=bool(depth_of_field),
            draft_preview=bool(live_panel_preview),
            on_progress=on_progress,
            shot_label=ANGLE_LABELS.get(angle, angle),
        )
        studio = validate_model(StudioRenderResult, render_data)
        content: list[TextContent | ImageContent] = [
            TextContent(type="text", text=studio.model_dump_json())
        ]
        if include_image:
            raw = _read_preview_image(studio.path, active_bridge)
            if raw is not None:
                content.append(
                    ImageContent(
                        type="image",
                        data=base64.b64encode(raw).decode("ascii"),
                        mimeType="image/png",
                    )
                )
        return CallToolResult(content=content, structuredContent=studio.model_dump())

    @server.tool(annotations=ADD)
    async def render_studio_gallery(
        model_id: ModelId,
        angles: Annotated[list[StudioAngle], Field(min_length=1, max_length=6)] = [
            "hero",
            "left",
            "detail_chair",
            "detail_desk",
        ],
        width_px: StudioPixels = 2560,
        height_px: StudioPixels = 1440,
        samples: StudioSamples = 128,
        depth_of_field: Transparency = False,
        format: ExportFormat = "usdz",
        live_panel_preview: Transparency = True,
    ) -> StudioGalleryResult:
        """Export the SketchUp model once and render multiple sharp hero-focused studio angles in one Blender run with live panel preview."""
        exported = await invoke("export_model", ExportResult, model_id=model_id, format=format)
        renders_dir = (
            active_bridge.render_directory()
            if isinstance(active_bridge, BridgeClient)
            else manager.store.root() / "renders"
        )
        loop = asyncio.get_running_loop()
        on_progress = make_panel_streamer(loop, model_id) if live_panel_preview else None
        total = len(angles)
        labels = [
            f"{idx}/{total} · {ANGLE_LABELS.get(chosen_angle, chosen_angle)}"
            for idx, chosen_angle in enumerate(angles, start=1)
        ]
        raw_shots = await run_asset_task(
            render_gallery_cycles,
            scene_path=Path(exported.path),
            renders_dir=renders_dir,
            manager=manager,
            angles=list(angles),
            labels=labels,
            width_px=width_px,
            height_px=height_px,
            samples=samples,
            depth_of_field=bool(depth_of_field),
            draft_preview=bool(live_panel_preview),
            on_progress=on_progress,
        )
        shots = [validate_model(StudioRenderResult, item).model_dump() for item in raw_shots]
        return validate_model(
            StudioGalleryResult,
            {"export_path": exported.path, "shots": shots},
        )

    @server.tool(annotations=READ)
    async def list_ecosystem_plugins(model_id: ModelId) -> EcosystemPluginList:
        """List all plug-and-play SketchUp ecosystem plugins currently connected to the MCP Hub and their tools."""
        return await invoke("list_ecosystem_plugins", EcosystemPluginList, model_id=model_id)

    @server.tool(annotations=CHANGE)
    async def reload_ecosystem_plugins(
        model_id: ModelId,
        plugin_ids: Annotated[list[PluginId], Field(min_length=1, max_length=20)] | None = None,
    ) -> ReloadPluginsResult:
        """Hot-reload Ruby files for connected SketchUp ecosystem plugins without restarting SketchUp Desktop."""
        return await invoke(
            "reload_ecosystem_plugins",
            ReloadPluginsResult,
            model_id=model_id,
            plugin_ids=plugin_ids,
        )

    @server.tool(annotations=ADD)
    async def open_plugin_panel(
        model_id: ModelId, plugin_id: PluginId
    ) -> OpenPluginPanelResult:
        """Open an installed SketchUp ecosystem plugin's UI dialog inside SketchUp Desktop."""
        return await invoke(
            "open_plugin_panel",
            OpenPluginPanelResult,
            model_id=model_id,
            plugin_id=plugin_id,
        )

    @server.tool(annotations=CHANGE)
    async def call_plugin_tool(
        model_id: ModelId,
        plugin_id: PluginId,
        tool_name: PluginToolName,
        arguments: dict[str, object] | None = None,
    ) -> PluginToolCallResult:
        """Invoke any tool registered by an ecosystem SketchUp plugin (e.g. pulgin_namer) via the shared MCP Hub."""
        return await invoke(
            "call_plugin_tool",
            PluginToolCallResult,
            model_id=model_id,
            plugin_id=plugin_id,
            tool_name=tool_name,
            arguments={} if arguments is None else arguments,
        )

    @server.tool(annotations=READ)
    async def namer_inspect_object(
        model_id: ModelId,
        entity_path: EntityPath | None = None,
        group_id: GroupId | None = None,
    ) -> PluginToolCallResult:
        """Inspect object dimensions, hierarchy path, material, visibility, and scale health via Sket Namer."""
        tool_args: dict[str, object] = {}
        if entity_path is not None:
            tool_args["entity_path"] = entity_path
        if group_id is not None:
            tool_args["group_id"] = group_id
        return await invoke(
            "call_plugin_tool",
            PluginToolCallResult,
            model_id=model_id,
            plugin_id="pulgin_namer",
            tool_name="inspect_object",
            arguments=tool_args,
        )

    @server.tool(annotations=CHANGE)
    async def namer_rename(
        model_id: ModelId,
        entity_path: EntityPath | None = None,
        group_id: GroupId | None = None,
        name: Name | None = None,
        prefix: SearchQuery | None = None,
        index: SequenceIndex = 1,
        digits: SequenceDigits = 2,
        entity_paths: Annotated[list[EntityPath], Field(min_length=1, max_length=50)] | None = None,
        group_ids: Annotated[list[GroupId], Field(min_length=1, max_length=50)] | None = None,
        pattern: Name | None = None,
        category: Name | None = None,
    ) -> PluginToolCallResult:
        """Rename a single object, run sequential naming, or batch-rename multiple objects with a pattern via Sket Namer."""
        if entity_paths is not None or group_ids is not None or pattern is not None:
            batch_args: dict[str, object] = {"start_index": index, "digits": digits}
            if entity_paths is not None:
                batch_args["entity_paths"] = entity_paths
            elif entity_path is not None:
                batch_args["entity_paths"] = [entity_path]
            if group_ids is not None:
                batch_args["group_ids"] = group_ids
            elif group_id is not None:
                batch_args["group_ids"] = [group_id]
            if pattern is not None:
                batch_args["pattern"] = pattern
            if category is not None:
                batch_args["category"] = category
            return await invoke(
                "call_plugin_tool",
                PluginToolCallResult,
                model_id=model_id,
                plugin_id="pulgin_namer",
                tool_name="batch_rename",
                arguments=batch_args,
            )

        seq_args: dict[str, object] = {"index": index, "digits": digits}
        if entity_path is not None:
            seq_args["entity_path"] = entity_path
        if group_id is not None:
            seq_args["group_id"] = group_id
        if name is not None:
            seq_args["name"] = name
        if prefix is not None:
            seq_args["prefix"] = prefix
        return await invoke(
            "call_plugin_tool",
            PluginToolCallResult,
            model_id=model_id,
            plugin_id="pulgin_namer",
            tool_name="rename_sequence",
            arguments=seq_args,
        )

    @server.tool(annotations=CHANGE)
    async def namer_set_visibility(
        model_id: ModelId,
        entity_path: EntityPath | None = None,
        group_id: GroupId | None = None,
        state: VisibilityState | None = None,
        unhide_all: Transparency = False,
    ) -> PluginToolCallResult:
        """Set object visibility to solid, ghost (non-destructive wireframe), or hidden, or unhide all nested objects."""
        if unhide_all:
            return await invoke(
                "call_plugin_tool",
                PluginToolCallResult,
                model_id=model_id,
                plugin_id="pulgin_namer",
                tool_name="unhide_all_deep",
                arguments={},
            )

        vis_args: dict[str, object] = {}
        if entity_path is not None:
            vis_args["entity_path"] = entity_path
        if group_id is not None:
            vis_args["group_id"] = group_id
        if state is not None:
            vis_args["state"] = state
        return await invoke(
            "call_plugin_tool",
            PluginToolCallResult,
            model_id=model_id,
            plugin_id="pulgin_namer",
            tool_name="set_visibility",
            arguments=vis_args,
        )

    @server.tool(annotations=CAMERA)
    async def namer_focus_object(
        model_id: ModelId,
        entity_path: EntityPath | None = None,
        group_id: GroupId | None = None,
        clear: Transparency = False,
    ) -> PluginToolCallResult:
        """Frame the camera on a specific nested or top-level object with a viewport callout, or clear focus."""
        focus_args: dict[str, object] = {"clear": bool(clear)}
        if entity_path is not None:
            focus_args["entity_path"] = entity_path
        if group_id is not None:
            focus_args["group_id"] = group_id
        return await invoke(
            "call_plugin_tool",
            PluginToolCallResult,
            model_id=model_id,
            plugin_id="pulgin_namer",
            tool_name="focus_object",
            arguments=focus_args,
        )

    @server.tool(annotations=READ)
    async def namer_health_scan(model_id: ModelId) -> PluginToolCallResult:
        """Scan the active SketchUp model for loose geometry, reversed faces, unnamed groups, outliers, and non-uniform scale."""
        return await invoke(
            "call_plugin_tool",
            PluginToolCallResult,
            model_id=model_id,
            plugin_id="pulgin_namer",
            tool_name="health_scan",
            arguments={},
        )

    @server.tool(annotations=READ)
    async def bom_scan(
        model_id: ModelId,
        scope: BomScope = "selection",
        summary_only: Transparency = False,
    ) -> PluginToolCallResult:
        """Scan SketchUp selection or active model with BOM Workshop for cutlist, finishes, shopping, sheet efficiency, and HPP/quotation."""
        return await invoke(
            "call_plugin_tool",
            PluginToolCallResult,
            model_id=model_id,
            plugin_id="bima_bom",
            tool_name="scan_bom",
            arguments={"scope": scope, "summary_only": bool(summary_only)},
        )

    @server.tool(annotations=CHANGE)
    async def bom_update_settings(
        model_id: ModelId,
        sheet_width: BomSheetLength | None = None,
        sheet_length: BomSheetLength | None = None,
        kerf: BomKerf | None = None,
        edge_waste: BomPercent | None = None,
        glue_rate: BomGlueRate | None = None,
        auto_hardware: Transparency | None = None,
        margin_pct: BomMarginPercent | None = None,
        extra_cost: BomMoney | None = None,
        prices: dict[str, BomMoney | None] | None = None,
        rates: dict[str, BomMoney | None] | None = None,
        scope: BomScope | None = None,
        save_to_model: Transparency = True,
    ) -> PluginToolCallResult:
        """Update BOM Workshop sheet dimensions, material prices, labor rates, margin, and extra cost on the active model."""
        tool_args: dict[str, object] = {"save_to_model": bool(save_to_model)}
        for key, value in (
            ("sheet_width", sheet_width),
            ("sheet_length", sheet_length),
            ("kerf", kerf),
            ("edge_waste", edge_waste),
            ("glue_rate", glue_rate),
            ("auto_hardware", auto_hardware),
            ("margin_pct", margin_pct),
            ("extra_cost", extra_cost),
            ("prices", prices),
            ("rates", rates),
            ("scope", scope),
        ):
            if value is not None:
                tool_args[key] = value
        return await invoke(
            "call_plugin_tool",
            PluginToolCallResult,
            model_id=model_id,
            plugin_id="bima_bom",
            tool_name="update_settings",
            arguments=tool_args,
        )

    @server.tool(annotations=ADD)
    async def bom_export_csv(
        model_id: ModelId,
        view: BomExportView = "cutlist",
        scope: BomScope = "selection",
        output_path: FilePath | None = None,
    ) -> PluginToolCallResult:
        """Export a BOM Workshop CSV report (cutlist, finishes, shopping, costs, or quotation) to disk."""
        tool_args: dict[str, object] = {"view": view, "scope": scope}
        if output_path is not None:
            tool_args["output_path"] = output_path
        return await invoke(
            "call_plugin_tool",
            PluginToolCallResult,
            model_id=model_id,
            plugin_id="bima_bom",
            tool_name="export_csv",
            arguments=tool_args,
        )

    return server


def main() -> None:
    create_server().run(transport="stdio")
