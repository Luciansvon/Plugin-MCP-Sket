"""MCP tool parameters and responses shared with the SketchUp extension."""

from typing import Annotated, Literal

from pydantic import BaseModel, ConfigDict, Field, StrictBool

ModelId = Annotated[
    str, Field(pattern=r"^[0-9a-f]{32}$", description="Session ID from get_model_info.")
]
GroupId = Annotated[str, Field(pattern=r"^[0-9]+$", description="Persistent group ID.")]
GroupIds = Annotated[
    list[GroupId],
    Field(max_length=100, description="List of top-level persistent group IDs (empty clears selection)."),
]
GroupRef = Annotated[
    str,
    Field(
        pattern=r"^(?:[0-9]+|\$step_[0-9]+)$",
        description="Persistent group ID or $step_N reference inside run_batch.",
    ),
]
Name = Annotated[str, Field(min_length=1, max_length=80, pattern=r"^[^\x00]+$")]
Length = Annotated[float, Field(strict=True, ge=1, le=100_000, allow_inf_nan=False)]
Coordinate = Annotated[
    float, Field(strict=True, ge=-1_000_000, le=1_000_000, allow_inf_nan=False)
]
Point2D = tuple[Coordinate, Coordinate]
PolygonPoints = Annotated[
    list[Point2D],
    Field(min_length=3, max_length=64, description="2D [X, Y] perimeter points in mm."),
]
Vector = tuple[Coordinate, Coordinate, Coordinate]
Origin = Annotated[Vector, Field(description="World [X, Y, Z] origin in millimeters.")]
Delta = Annotated[
    Vector, Field(description="World [X, Y, Z] displacement in millimeters.")
]
Pivot = Annotated[
    Vector, Field(description="World [X, Y, Z] pivot point in millimeters.")
]
ORIGIN_MM = (0.0, 0.0, 0.0)
Segments = Annotated[int, Field(strict=True, ge=8, le=64)]
Axis = Literal["x", "y", "z"]
AngleDeg = Annotated[float, Field(strict=True, ge=-360, le=360, allow_inf_nan=False)]
ScaleFactor = Annotated[
    float, Field(strict=True, ge=0.01, le=100, allow_inf_nan=False)
]
ScaleFactors = tuple[ScaleFactor, ScaleFactor, ScaleFactor]
CopyCount = Annotated[int, Field(strict=True, ge=1, le=20)]
Limit = Annotated[int, Field(strict=True, ge=1, le=100)]
Offset = Annotated[
    int, Field(strict=True, ge=0, description="Offset from the previous page.")
]
Color = Annotated[str, Field(pattern=r"^#[0-9A-Fa-f]{6}$")]
Opacity = Annotated[float, Field(strict=True, ge=0, le=1, allow_inf_nan=False)]
Pixels = Annotated[int, Field(strict=True, ge=128, le=2048)]
StudioPixels = Annotated[int, Field(strict=True, ge=256, le=4096)]
Transparency = StrictBool
View = Literal["isometric", "front", "right", "top"]
Point = Annotated[list[float], Field(min_length=3, max_length=3)]
FilePath = Annotated[str, Field(min_length=1, max_length=512, pattern=r"^[^\x00]+$")]
AssetId = Annotated[str, Field(min_length=1, max_length=512, pattern=r"^[^\x00]+$")]
SearchQuery = Annotated[str, Field(max_length=120, pattern=r"^[^\x00]*$")]
SearchLimit = Annotated[int, Field(strict=True, ge=1, le=50)]
OAuthTimeout = Annotated[int, Field(strict=True, ge=15, le=300)]
AssetProvider = Literal["all", "local", "polyhaven", "polypizza", "sketchfab"]
AssetSource = Literal["local", "polyhaven", "polypizza", "sketchfab"]
TextureProvider = Literal["all", "polyhaven", "ambientcg"]
TextureSource = Literal["polyhaven", "ambientcg"]
Resolution = Literal["1k", "2k", "4k"]
ExportFormat = Literal["usdz", "obj", "fbx", "dae"]
StudioAngle = Literal["hero", "left", "front", "detail_chair", "detail_desk", "isometric"]
StudioSamples = Annotated[int, Field(strict=True, ge=16, le=512)]
RenderStage = Literal["rendering", "done", "error"]
PreviewProgress = Annotated[int, Field(strict=True, ge=0, le=100)]
PreviewLabel = Annotated[str, Field(min_length=1, max_length=120, pattern=r"^[^\x00]+$")]
PluginId = Annotated[
    str, Field(pattern=r"^[a-z][a-z0-9_]{1,40}$", description="Ecosystem plugin identifier.")
]
PluginToolName = Annotated[
    str, Field(pattern=r"^[a-z][a-z0-9_]{1,60}$", description="Tool name registered by the plugin.")
]
EntityPath = Annotated[
    str,
    Field(
        pattern=r"^[0-9]+(?:\.[0-9]+)*$",
        description="Dot-separated persistent_id path (e.g. '12.45').",
    ),
]
VisibilityState = Literal["solid", "ghost", "hidden"]
SequenceIndex = Annotated[int, Field(strict=True, ge=1, le=100_000)]
SequenceDigits = Annotated[int, Field(strict=True, ge=1, le=6)]
BomScope = Literal["selection", "model"]
BomExportView = Literal["cutlist", "finishes", "shopping", "costs", "quotation"]
BomSheetLength = Annotated[float, Field(strict=True, ge=50, le=20_000, allow_inf_nan=False)]
BomKerf = Annotated[float, Field(strict=True, ge=0, le=25, allow_inf_nan=False)]
BomPercent = Annotated[float, Field(strict=True, ge=0, le=100, allow_inf_nan=False)]
BomMarginPercent = Annotated[float, Field(strict=True, ge=0, le=500, allow_inf_nan=False)]
BomGlueRate = Annotated[float, Field(strict=True, ge=0, le=20, allow_inf_nan=False)]
BomMoney = Annotated[float, Field(strict=True, ge=0, le=1_000_000_000, allow_inf_nan=False)]
BatchCommand = Literal[
    "create_box",
    "create_cylinder",
    "create_polygon",
    "move_group",
    "rotate_group",
    "scale_group",
    "duplicate_group",
    "rename_group",
    "delete_group",
    "create_material",
    "apply_material",
]


class BridgeResult(BaseModel):
    model_config = ConfigDict(strict=True, allow_inf_nan=False, extra="forbid")


class ModelInfo(BridgeResult):
    model_id: ModelId
    title: str
    sketchup_version: str
    editing_group: bool
    units: Literal["mm"]
    read_only: bool = False


class Bounds(BridgeResult):
    min: Point
    max: Point


class Group(BridgeResult):
    id: GroupId
    name: str
    material: str | None
    bounds_mm: Bounds


class GroupPage(BridgeResult):
    model_id: ModelId
    groups: list[Group]
    next_offset: Offset | None


class GroupBatch(BridgeResult):
    model_id: ModelId
    groups: list[Group]


class DeletedGroup(BridgeResult):
    id: GroupId
    deleted: Literal[True]


class Material(BridgeResult):
    name: Name
    color_hex: Color
    opacity: Opacity


class MaterialPage(BridgeResult):
    model_id: ModelId
    materials: list[Material]
    next_offset: Offset | None


class SelectionInfo(BridgeResult):
    model_id: ModelId
    groups: list[Group]
    total_selected: Offset


class Camera(BridgeResult):
    view: View
    perspective: bool = False


class Preview(BridgeResult):
    path: Annotated[str, Field(description="Absolute local path to the PNG preview.")]
    width_px: Pixels
    height_px: Pixels


class UndoResult(BridgeResult):
    model_id: ModelId
    undone: Literal[True]


class BatchStep(BridgeResult):
    command: BatchCommand
    arguments: dict[str, object]


class BatchResult(BridgeResult):
    model_id: ModelId
    name: Name
    results: list[dict[str, object]]


class TexturedMaterial(BridgeResult):
    name: Name
    color_hex: Color
    opacity: Opacity
    textured: StrictBool
    pbr: StrictBool
    width_mm: float
    height_mm: float


class AssetCandidate(BridgeResult):
    provider: AssetSource
    asset_id: str
    name: str
    format: str
    tags: list[str]
    dimensions_mm: list[float] | None = None
    polycount: int | None = None
    thumbnail_url: str | None = None
    license: str | None = None


class AssetSearchResult(BridgeResult):
    query: str
    provider: AssetProvider
    results: list[AssetCandidate]
    warnings: list[str]


class TextureCandidate(BridgeResult):
    provider: TextureSource
    asset_id: str
    name: str
    tags: list[str]
    width_mm: float
    height_mm: float
    resolutions: list[str]
    thumbnail_url: str | None = None
    license: str | None = None


class TextureSearchResult(BridgeResult):
    query: str
    provider: TextureProvider
    results: list[TextureCandidate]
    warnings: list[str]


class ProviderStatus(BridgeResult):
    credentials_path: str
    polyhaven: dict[str, object]
    ambientcg: dict[str, object]
    polypizza: dict[str, object]
    sketchfab: dict[str, object]
    local: dict[str, object]


class SketchfabConnectResult(BridgeResult):
    connected: StrictBool
    redirect_uri: str
    expires_at: int | None = None


class ImportedAssetResult(BridgeResult):
    provider: AssetSource
    asset_id: str
    cached_path: str
    group: Group


class AppliedTextureResult(BridgeResult):
    provider: TextureSource
    asset_id: str
    material: TexturedMaterial
    group: Group | None = None
    maps: dict[str, str | None]


class ExportResult(BridgeResult):
    path: str
    format: ExportFormat
    bytes: int


class StudioRenderResult(BridgeResult):
    path: str
    width_px: StudioPixels
    height_px: StudioPixels
    samples: StudioSamples
    angle: StudioAngle
    backend: str
    engine: str


class RenderPreviewAck(BridgeResult):
    shown: StrictBool
    stage: RenderStage
    progress: PreviewProgress
    label: PreviewLabel
    path: str | None = None
    width_px: int | None = None
    height_px: int | None = None


class StudioGalleryResult(BridgeResult):
    export_path: str
    shots: list[StudioRenderResult]


class PluginToolSpec(BridgeResult):
    name: str
    description: str
    writes_model: StrictBool
    parameters: dict[str, str]


class EcosystemPlugin(BridgeResult):
    id: str
    name: str
    version: str
    description: str
    tools: list[PluginToolSpec]


class EcosystemPluginList(BridgeResult):
    model_id: ModelId
    plugins: list[EcosystemPlugin]


class PluginToolCallResult(BridgeResult):
    model_id: ModelId
    plugin_id: str
    tool_name: str
    result: dict[str, object]


class ReloadedPlugin(BridgeResult):
    id: str
    name: str
    status: str
    files_loaded: int
    version: str | None = None
    reason: str | None = None


class ReloadPluginsResult(BridgeResult):
    model_id: ModelId
    results: list[ReloadedPlugin]


class NewModelResult(BridgeResult):
    model_id: ModelId
    title: str
    sketchup_version: str
    editing_group: bool
    units: Literal["mm"]
    read_only: bool = False
    created: Literal[True]
    cleared_entities: Offset


class CloseModelResult(BridgeResult):
    closed: Literal[True]
    active_model_id: ModelId | None
    active_title: str | None


class OpenPluginPanelResult(BridgeResult):
    model_id: ModelId
    plugin_id: PluginId
    opened: Literal[True]
