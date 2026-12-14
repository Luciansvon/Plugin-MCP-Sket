use crate::sim_engine::SimReport;
use serde::{Deserialize, Serialize};

fn normalized_enum<'de, D: serde::Deserializer<'de>>(deserializer: D) -> Result<String, D::Error> {
    let raw = String::deserialize(deserializer)?;
    Ok(raw.trim().to_ascii_lowercase())
}

pub const SCHEMA_VERSION: u32 = 1;
pub const MAX_MESSAGE_BYTES: usize = 32 * 1024 * 1024;
pub const MAX_POINTS: usize = 100_000;
pub const MAX_CUT_FEED_MM_MIN: f64 = 10_000.0;
pub const MAX_PLUNGE_FEED_MM_MIN: f64 = 3_000.0;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Request {
    pub schema_version: u32,
    pub job_id: String,
    pub command: Command,
}

#[derive(Deserialize)]
#[serde(tag = "operation", rename_all = "snake_case", deny_unknown_fields)]
pub enum Command {
    MeasureBounds {
        points_mm: Vec<[f64; 3]>,
    },
    DefaultToolLibrary,
    NestAndDxf {
        parts: Vec<PartSpec>,
        #[serde(default)]
        sheet: SheetConfig,
        #[serde(default)]
        corner_relief: CornerReliefConfig,
    },
    GenerateCam {
        parts: Vec<PartSpec>,
        #[serde(default)]
        sheet: SheetConfig,
        #[serde(default)]
        corner_relief: CornerReliefConfig,
        #[serde(default)]
        tools: Vec<ToolSpec>,
        #[serde(default = "default_material", deserialize_with = "normalized_enum")]
        material: String,
        #[serde(default)]
        ops_25d: Ops25dConfig,
        #[serde(default)]
        v_carve: Option<VCarveConfig>,
        #[serde(default)]
        chamfer: Option<ChamferConfig>,
        #[serde(default)]
        double_sided: Option<DoubleSidedConfig>,
        #[serde(default)]
        surface_3d: Option<Surface3dConfig>,
        #[serde(default = "default_machine", deserialize_with = "normalized_enum")]
        machine: String,
        #[serde(default)]
        project_name: Option<String>,
    },
}

fn default_material() -> String {
    "softwood".to_string()
}

fn default_machine() -> String {
    "grbl".to_string()
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct PartSpec {
    pub id: String,
    pub name: String,
    #[serde(default = "default_qty")]
    pub qty: usize,
    pub thickness_mm: f64,
    #[allow(dead_code)]
    #[serde(default, skip_serializing)]
    pub width_mm: Option<f64>,
    #[allow(dead_code)]
    #[serde(default, skip_serializing)]
    pub height_mm: Option<f64>,
    #[serde(default = "default_grain", deserialize_with = "normalized_enum")]
    pub grain: String,
    #[serde(default = "default_side", deserialize_with = "normalized_enum")]
    pub side: String,
    pub outline: Vec<[f64; 2]>,
    #[serde(default)]
    pub through_holes: Vec<Vec<[f64; 2]>>,
    #[serde(default)]
    pub pockets: Vec<PocketFeature>,
    #[serde(default)]
    pub drills: Vec<DrillFeature>,
    #[serde(default)]
    pub v_carve_contours: Vec<Vec<[f64; 2]>>,
    #[serde(default)]
    pub surface_triangles: Vec<[[f64; 3]; 3]>,
    #[allow(dead_code)]
    #[serde(default, skip_serializing)]
    pub has_3d_surface: Option<bool>,
}

fn default_qty() -> usize {
    1
}

fn default_grain() -> String {
    "none".to_string()
}

fn default_side() -> String {
    "top".to_string()
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct PocketFeature {
    pub points: Vec<[f64; 2]>,
    pub depth_mm: f64,
    #[serde(default = "default_side", deserialize_with = "normalized_enum")]
    pub side: String,
    #[serde(default)]
    pub kind: String,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct DrillFeature {
    pub center: [f64; 2],
    pub diameter_mm: f64,
    pub depth_mm: f64,
    #[serde(default = "default_side", deserialize_with = "normalized_enum")]
    pub side: String,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct SheetConfig {
    #[serde(default = "default_sheet_w")]
    pub width_mm: f64,
    #[serde(default = "default_sheet_h")]
    pub length_mm: f64,
    #[serde(default = "default_gap")]
    pub gap_mm: f64,
    #[serde(default = "default_margin")]
    pub border_margin_mm: f64,
}

fn default_sheet_w() -> f64 {
    1220.0
}
fn default_sheet_h() -> f64 {
    2440.0
}
fn default_gap() -> f64 {
    8.0
}
fn default_margin() -> f64 {
    10.0
}

impl Default for SheetConfig {
    fn default() -> Self {
        Self {
            width_mm: default_sheet_w(),
            length_mm: default_sheet_h(),
            gap_mm: default_gap(),
            border_margin_mm: default_margin(),
        }
    }
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct CornerReliefConfig {
    #[serde(default = "default_relief_mode", deserialize_with = "normalized_enum")]
    pub mode: String,
    #[serde(default = "default_relief_dia")]
    pub tool_diameter_mm: f64,
}

fn default_relief_mode() -> String {
    "none".to_string()
}
fn default_relief_dia() -> f64 {
    6.0
}

impl Default for CornerReliefConfig {
    fn default() -> Self {
        Self {
            mode: default_relief_mode(),
            tool_diameter_mm: default_relief_dia(),
        }
    }
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(from = "ToolSpecWire")]
pub struct ToolSpec {
    pub id: String,
    pub number: u32,
    pub name: String,
    // end_mill | ball_nose | v_bit | drill | compression | down_cut | forstner | tapered_ball | roundover | keyhole | surfacing
    pub tool_type: String,
    pub diameter_mm: f64,
    #[serde(default = "default_flutes")]
    pub flutes: u32,
    pub v_angle_deg: f64,
    pub pass_depth_mm: f64,
    #[serde(default = "default_stepover")]
    pub stepover_pct: f64,
    pub feed_rate_mm_min: f64,
    pub plunge_rate_mm_min: f64,
    pub spindle_rpm: u32,
    // Generic `default` cannot see sibling fields; physical defaults are computed from diameter_mm in From<ToolSpecWire>.
    #[serde(default)]
    pub shank_diameter_mm: f64,
    #[serde(default)]
    pub flute_length_mm: f64,
    #[serde(default)]
    pub cut_direction: String,
    #[serde(default)]
    pub tip_radius_mm: f64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub upcut_length_mm: Option<f64>,
}

/// Legacy wire format: physical fields are optional so old saved tools still deserialize.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct ToolSpecWire {
    id: String,
    number: u32,
    name: String,
    tool_type: String,
    diameter_mm: f64,
    #[serde(default = "default_flutes")]
    flutes: u32,
    #[serde(default)]
    v_angle_deg: Option<f64>,
    pass_depth_mm: f64,
    #[serde(default = "default_stepover")]
    stepover_pct: f64,
    feed_rate_mm_min: f64,
    plunge_rate_mm_min: f64,
    spindle_rpm: u32,
    #[serde(default)]
    shank_diameter_mm: Option<f64>,
    #[serde(default)]
    flute_length_mm: Option<f64>,
    #[serde(default)]
    cut_direction: Option<String>,
    #[serde(default)]
    tip_radius_mm: Option<f64>,
    #[serde(default)]
    upcut_length_mm: Option<f64>,
}

impl From<ToolSpecWire> for ToolSpec {
    fn from(w: ToolSpecWire) -> Self {
        let d = w.diameter_mm;
        let tool_type = w.tool_type.trim().to_ascii_lowercase();
        let tip_radius_mm = w.tip_radius_mm.unwrap_or_else(|| match tool_type.as_str() {
            "ball_nose" => d * 0.5,
            "tapered_ball" => (d * 0.25).clamp(0.5, 1.5),
            "roundover" => (d * 0.25).min(d * 0.5),
            _ => 0.0,
        });
        let angle = w.v_angle_deg.unwrap_or(match tool_type.as_str() {
            "tapered_ball" => 5.26,
            "v_bit" => 90.0,
            _ => 0.0,
        });
        Self {
            id: w.id,
            number: w.number,
            name: w.name,
            tool_type,
            diameter_mm: d,
            flutes: w.flutes,
            v_angle_deg: angle,
            pass_depth_mm: w.pass_depth_mm,
            stepover_pct: w.stepover_pct,
            feed_rate_mm_min: w.feed_rate_mm_min,
            plunge_rate_mm_min: w.plunge_rate_mm_min,
            spindle_rpm: w.spindle_rpm,
            shank_diameter_mm: w
                .shank_diameter_mm
                .unwrap_or_else(|| default_shank_diameter(d)),
            flute_length_mm: w.flute_length_mm.unwrap_or_else(|| default_flute_length(d)),
            cut_direction: w
                .cut_direction
                .unwrap_or_else(default_cut_direction)
                .trim()
                .to_ascii_lowercase(),
            tip_radius_mm,
            upcut_length_mm: w.upcut_length_mm,
        }
    }
}

fn default_flutes() -> u32 {
    2
}
fn default_stepover() -> f64 {
    40.0
}
fn default_shank_diameter(diameter_mm: f64) -> f64 {
    diameter_mm.max(6.0)
}
fn default_flute_length(diameter_mm: f64) -> f64 {
    (diameter_mm * 3.5).clamp(12.0, 45.0)
}
fn default_cut_direction() -> String {
    "upcut".to_string()
}

#[derive(Clone, Debug, Serialize)]
pub struct MaterialPreset {
    pub id: String,
    pub name: String,
    pub feed_multiplier: f64,
    pub pass_depth_multiplier: f64,
    pub rpm_multiplier: f64,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Ops25dConfig {
    #[serde(default = "default_profile_tool")]
    pub profile_tool_id: String,
    #[serde(default = "default_cut_side", deserialize_with = "normalized_enum")]
    pub profile_cut_side: String, // outside | inside | on
    #[serde(
        default = "default_pocket_strategy",
        deserialize_with = "normalized_enum"
    )]
    pub pocket_strategy: String, // offset | raster
    #[serde(default = "default_drill_mode", deserialize_with = "normalized_enum")]
    pub drill_mode: String, // peck | helical
    #[serde(default = "default_peck_step")]
    pub peck_step_mm: f64,
    #[serde(default = "default_tab_count")]
    pub tab_count: usize,
    #[serde(default)]
    pub part_tab_counts: std::collections::BTreeMap<String, usize>,
    #[serde(default = "default_tab_w")]
    pub tab_width_mm: f64,
    #[serde(default = "default_tab_h")]
    pub tab_height_mm: f64,
    #[serde(default = "default_ramp")]
    pub ramp_length_mm: f64,
    #[serde(default = "default_safe_z")]
    pub safe_z_mm: f64,
    #[serde(default = "default_overcut")]
    pub overcut_mm: f64,
}

fn default_profile_tool() -> String {
    "endmill_6".to_string()
}
fn default_cut_side() -> String {
    "outside".to_string()
}
fn default_pocket_strategy() -> String {
    "offset".to_string()
}
fn default_drill_mode() -> String {
    "peck".to_string()
}
fn default_peck_step() -> f64 {
    3.0
}
fn default_tab_count() -> usize {
    4
}
fn default_tab_w() -> f64 {
    10.0
}
fn default_tab_h() -> f64 {
    2.5
}
fn default_ramp() -> f64 {
    12.0
}
fn default_safe_z() -> f64 {
    5.0
}
fn default_overcut() -> f64 {
    0.3
}

impl Default for Ops25dConfig {
    fn default() -> Self {
        Self {
            profile_tool_id: default_profile_tool(),
            profile_cut_side: default_cut_side(),
            pocket_strategy: default_pocket_strategy(),
            drill_mode: default_drill_mode(),
            peck_step_mm: default_peck_step(),
            tab_count: default_tab_count(),
            part_tab_counts: Default::default(),
            tab_width_mm: default_tab_w(),
            tab_height_mm: default_tab_h(),
            ramp_length_mm: default_ramp(),
            safe_z_mm: default_safe_z(),
            overcut_mm: default_overcut(),
        }
    }
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct VCarveConfig {
    #[serde(default)]
    pub enabled: bool,
    #[serde(default = "default_v_tool")]
    pub tool_id: String,
    #[serde(default = "default_flat_depth")]
    pub flat_depth_mm: f64,
}

fn default_v_tool() -> String {
    "vbit_90_12".to_string()
}
fn default_flat_depth() -> f64 {
    4.0
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct ChamferConfig {
    #[serde(default)]
    pub enabled: bool,
    #[serde(default = "default_v_tool")]
    pub tool_id: String,
    #[serde(default = "default_chamfer_w")]
    pub width_mm: f64,
}

fn default_chamfer_w() -> f64 {
    2.0
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct DoubleSidedConfig {
    #[serde(default)]
    pub enabled: bool,
    #[serde(default = "default_flip_axis", deserialize_with = "normalized_enum")]
    pub flip_axis: String, // x | y
    #[serde(default = "default_pin_dia")]
    pub pin_diameter_mm: f64,
    #[serde(default = "default_pin_depth")]
    pub pin_depth_mm: f64,
}

fn default_flip_axis() -> String {
    "x".to_string()
}
fn default_pin_dia() -> f64 {
    6.0
}
fn default_pin_depth() -> f64 {
    2.0
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Surface3dConfig {
    #[serde(default)]
    pub enabled: bool,
    #[serde(default = "default_profile_tool")]
    pub roughing_tool_id: String,
    #[serde(default = "default_ball_tool")]
    pub finishing_tool_id: String,
    #[serde(default = "default_stock_leave")]
    pub stock_to_leave_mm: f64,
    #[serde(default = "default_finishing_step")]
    pub finishing_stepover_pct: f64,
    #[serde(default)]
    pub raster_angle_deg: f64,
}

fn default_ball_tool() -> String {
    "ball_6".to_string()
}
fn default_stock_leave() -> f64 {
    0.8
}
fn default_finishing_step() -> f64 {
    15.0
}

#[derive(Debug, PartialEq, Serialize)]
pub struct Bounds {
    pub point_count: usize,
    pub min_mm: [f64; 3],
    pub max_mm: [f64; 3],
    pub size_mm: [f64; 3],
}

#[derive(Clone, Debug, Serialize)]
pub struct CircleFit {
    pub center: [f64; 2],
    pub radius_mm: f64,
}

#[derive(Clone, Debug, Serialize)]
pub struct PlacedPart {
    pub part_id: String,
    pub instance_index: usize,
    pub name: String,
    pub sheet_index: usize,
    pub x_mm: f64,
    pub y_mm: f64,
    pub width_mm: f64,
    pub height_mm: f64,
    pub rotated: bool,
    pub thickness_mm: f64,
    pub side: String,
    pub outline: Vec<[f64; 2]>,
    pub through_holes: Vec<Vec<[f64; 2]>>,
    pub pockets: Vec<PocketFeature>,
    pub drills: Vec<DrillFeature>,
    pub v_carve_contours: Vec<Vec<[f64; 2]>>,
    pub surface_triangles: Vec<[[f64; 3]; 3]>,
    pub circle_outlines: Vec<CircleFit>,
}

#[derive(Clone, Debug, Serialize)]
pub struct SheetPlacement {
    pub sheet_index: usize,
    pub width_mm: f64,
    pub length_mm: f64,
    pub efficiency_pct: f64,
    pub waste_pct: f64,
    pub pieces: Vec<PlacedPart>,
}

#[derive(Debug, Serialize)]
pub struct NestAndDxfResult {
    pub sheets: Vec<SheetPlacement>,
    pub unplaced: Vec<String>,
    pub efficiency_pct: f64,
    pub waste_pct: f64,
    pub relief_points_added: usize,
    pub dxf_content: String,
}

#[derive(Clone, Debug, Serialize)]
pub struct ToolpathSegment {
    pub from: [f64; 3],
    pub to: [f64; 3],
    pub move_kind: String, // rapid | plunge | cut | tab | ramp
    pub feed_mm_min: f64,
}

#[derive(Clone, Debug, Serialize)]
pub struct ToolpathPass {
    pub id: String,
    pub sheet_index: usize,
    pub side: String, // top | bottom
    pub operation: String,
    pub label: String,
    pub tool_id: String,
    pub tool_number: u32,
    pub tool_name: String,
    pub spindle_rpm: u32,
    pub segments: Vec<ToolpathSegment>,
}

#[derive(Clone, Debug, Serialize)]
pub struct SafetyCheck {
    pub level: String, // info | warning | error
    pub code: String,
    pub message: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub part_id: Option<String>,
}

#[derive(Clone, Debug, Serialize)]
pub struct CamSummary {
    pub total_sheets: usize,
    pub total_parts: usize,
    pub total_operations: usize,
    pub total_segments: usize,
    pub cut_length_mm: f64,
    pub rapid_length_mm: f64,
    pub estimated_minutes: f64,
    pub min_z_mm: f64,
}

#[derive(Clone, Debug, Serialize)]
pub struct SimulationGrid {
    pub sheet_index: usize,
    pub width_mm: f64,
    pub length_mm: f64,
    pub thickness_mm: f64,
    pub grid_w: usize,
    pub grid_h: usize,
    pub depths_mm: Vec<f64>,
    pub min_z_mm: f64,
    pub removed_volume_pct: f64,
    pub through_cut_detected: bool,
}

#[derive(Clone, Debug, Serialize)]
pub struct RegistrationPin {
    pub sheet_index: usize,
    pub index: usize,
    pub top_xy_mm: [f64; 2],
    pub bottom_xy_mm: [f64; 2],
    pub diameter_mm: f64,
    pub depth_mm: f64,
}

#[derive(Clone, Debug, Serialize)]
pub struct GcodeOutput {
    pub side: String,
    pub filename_hint: String,
    pub machine: String,
    pub line_count: usize,
    pub content: String,
}

/// Only suggestions. No parameter changes until a new, validated request.
#[derive(Debug, Default, Serialize)]
pub struct CamReview {
    pub tab_options: std::collections::BTreeMap<String, usize>,
    pub blocked_holes: std::collections::BTreeMap<String, std::collections::BTreeSet<usize>>,
    pub pin_drills: Vec<String>,
}

#[derive(Debug, Serialize)]
pub struct GenerateCamResult {
    pub review: CamReview,
    pub sheets: Vec<SheetPlacement>,
    pub unplaced: Vec<String>,
    pub toolpaths: Vec<ToolpathPass>,
    pub safety_checks: Vec<SafetyCheck>,
    pub summary: CamSummary,
    pub simulation: SimulationGrid,
    pub registration_pins: Vec<RegistrationPin>,
    pub effective_sheet: SheetConfig,
    pub gcode_files: Vec<GcodeOutput>,
    pub dxf_content: String,
    #[serde(default)]
    pub sim_reports: Vec<SimReport>,
}

#[derive(Debug, Serialize)]
pub struct ToolLibraryResult {
    pub tools: Vec<ToolSpec>,
    pub materials: Vec<MaterialPreset>,
}

#[derive(Serialize)]
#[serde(untagged)]
pub enum ResponsePayload {
    Bounds(Bounds),
    ToolLibrary(ToolLibraryResult),
    NestAndDxf(NestAndDxfResult),
    GenerateCam(GenerateCamResult),
}

#[derive(Serialize)]
pub struct Response<'a> {
    pub schema_version: u32,
    pub job_id: &'a str,
    #[serde(flatten)]
    pub outcome: Outcome,
}

#[derive(Serialize)]
#[serde(tag = "state", rename_all = "snake_case")]
pub enum Outcome {
    Succeeded { result: ResponsePayload },
    Failed { error: JobError },
}

#[derive(Debug, Serialize)]
pub struct JobError {
    pub code: &'static str,
    pub message: &'static str,
}
