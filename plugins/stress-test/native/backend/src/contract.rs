use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct AnalyzeStressInput {
    #[serde(default)]
    pub case_id: Option<String>,
    #[serde(default)]
    pub solver_dir: Option<String>,
    #[serde(default)]
    pub geometry: SurfaceGeometryInput,
    #[serde(default)]
    pub material: MaterialInput,
    pub constraints: Vec<ConstraintInput>,
    pub loads: Vec<LoadInput>,
    #[serde(default)]
    pub gravity: GravityInput,
    #[serde(default)]
    pub mesh_options: MeshOptionsInput,
    #[serde(default)]
    pub solver_options: SolverOptionsInput,
    #[serde(default)]
    pub parts: Vec<AssemblyPartInput>,
    #[serde(default)]
    pub joints: Vec<JointInput>,
    #[serde(default)]
    pub lifetime_options: Option<LifetimeOptionsInput>,
}

#[derive(Debug, Clone, Default, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SurfaceGeometryInput {
    pub vertices_mm: Vec<[f64; 3]>,
    pub triangles: Vec<[usize; 3]>,
    #[serde(default)]
    pub part_name: Option<String>,
}

#[derive(Debug, Clone, Default, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct MaterialInput {
    pub id: String,
    pub name: String,
    pub elastic_modulus_mpa: f64,
    pub poisson_ratio: f64,
    pub bending_strength_mpa: f64,
    #[serde(default)]
    pub density_kg_m3: Option<f64>,
    #[serde(default)]
    pub category: Option<String>,
    #[serde(default)]
    pub k_def_sc1: Option<f64>,
    #[serde(default)]
    pub k_def_sc2: Option<f64>,
    #[serde(default)]
    pub ultimate_strength_mpa: Option<f64>,
    #[serde(default)]
    pub grain_direction: Option<String>,
    #[serde(default)]
    pub local_axes: Option<[[f64; 3]; 3]>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RecomputeLifetimeInput {
    pub material: MaterialInput,
    pub min_safety_factor: f64,
    pub max_displacement_mm: f64,
    #[serde(default)]
    pub joints: Vec<JointInput>,
    #[serde(default)]
    pub lifetime_options: Option<LifetimeOptionsInput>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct AssemblyPartInput {
    pub id: String,
    pub name: String,
    pub geometry: SurfaceGeometryInput,
    pub material: MaterialInput,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct JointInput {
    pub id: String,
    pub part_a_id: String,
    pub part_b_id: String,
    pub mode: String,
    #[serde(default)]
    pub contact_points_mm: Vec<[f64; 3]>,
    #[serde(default)]
    pub contact_normal: Option<[f64; 3]>,
    #[serde(default)]
    pub area_mm2: Option<f64>,
    #[serde(default)]
    pub gap_mm: Option<f64>,
    #[serde(default = "default_joint_tol_mm")]
    pub tolerance_mm: f64,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct LifetimeOptionsInput {
    #[serde(default = "default_usage_mode")]
    pub usage_mode: String,
    #[serde(default = "default_cycles_per_day")]
    pub cycles_per_day: f64,
    #[serde(default = "default_env")]
    pub environment: String,
    #[serde(default = "default_horizon_years")]
    pub horizon_years: f64,
}

impl Default for LifetimeOptionsInput {
    fn default() -> Self {
        Self {
            usage_mode: default_usage_mode(),
            cycles_per_day: default_cycles_per_day(),
            environment: default_env(),
            horizon_years: default_horizon_years(),
        }
    }
}

#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ConstraintInput {
    pub id: String,
    pub constraint_type: String,
    #[serde(default)]
    pub label: Option<String>,
    #[serde(default)]
    pub part_id: Option<String>,
    pub polygon_mm: Vec<[f64; 3]>,
    #[serde(default)]
    pub holes_mm: Vec<Vec<[f64; 3]>>,
    pub plane_normal: [f64; 3],
    #[serde(default = "default_selection_tolerance_mm")]
    pub selection_tolerance_mm: f64,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct LoadInput {
    pub id: String,
    pub entity_type: String,
    #[serde(default)]
    pub label: Option<String>,
    #[serde(default)]
    pub part_id: Option<String>,
    pub force_n: f64,
    pub direction_vector: [f64; 3],
    #[serde(default)]
    pub segment_mm: Option<[[f64; 3]; 2]>,
    #[serde(default)]
    pub polygon_mm: Option<Vec<[f64; 3]>>,
    #[serde(default)]
    pub holes_mm: Vec<Vec<[f64; 3]>>,
    #[serde(default)]
    pub plane_normal: Option<[f64; 3]>,
    #[serde(default = "default_selection_tolerance_mm")]
    pub selection_tolerance_mm: f64,
}

#[derive(Debug, Clone, Deserialize, Default)]
#[serde(deny_unknown_fields)]
pub struct GravityInput {
    #[serde(default)]
    pub enabled: bool,
    #[serde(default = "default_gravity_dir")]
    pub direction_vector: [f64; 3],
    #[serde(default = "default_gravity_mag")]
    pub magnitude_mm_s2: f64,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct MeshOptionsInput {
    #[serde(default)]
    pub min_element_size_mm: Option<f64>,
    #[serde(default)]
    pub max_element_size_mm: Option<f64>,
    #[serde(default = "default_min_layers")]
    pub min_thickness_layers: u32,
}

impl Default for MeshOptionsInput {
    fn default() -> Self {
        Self {
            min_element_size_mm: None,
            max_element_size_mm: None,
            min_thickness_layers: default_min_layers(),
        }
    }
}

#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SolverOptionsInput {
    #[serde(default = "default_timeout_seconds")]
    pub timeout_seconds: u64,
    #[serde(default = "default_color_bins")]
    pub color_bins: usize,
}

impl Default for SolverOptionsInput {
    fn default() -> Self {
        Self {
            timeout_seconds: default_timeout_seconds(),
            color_bins: default_color_bins(),
        }
    }
}

fn default_selection_tolerance_mm() -> f64 {
    0.5
}

fn default_joint_tol_mm() -> f64 {
    1.5
}

fn default_usage_mode() -> String {
    "cyclic".to_string()
}

fn default_cycles_per_day() -> f64 {
    25.0
}

fn default_env() -> String {
    "dry_ac".to_string()
}

fn default_horizon_years() -> f64 {
    10.0
}

fn default_gravity_dir() -> [f64; 3] {
    [0.0, 0.0, -1.0]
}

fn default_gravity_mag() -> f64 {
    9806.65
}

fn default_min_layers() -> u32 {
    2
}

fn default_timeout_seconds() -> u64 {
    120
}

fn default_color_bins() -> usize {
    24
}

#[derive(Debug, Serialize)]
pub struct SolverCapabilities {
    pub available: bool,
    pub solver_dir: Option<String>,
    pub gmsh_path: Option<String>,
    pub gmsh_version: Option<String>,
    pub ccx_path: Option<String>,
    pub ccx_version: Option<String>,
    pub missing: Vec<String>,
}

#[derive(Debug, Serialize)]
pub struct AnalysisResult {
    pub schema_version: u32,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub case_id: Option<String>,
    pub units: UnitsSpec,
    pub solver_info: SolverInfo,
    pub equilibrium_check: EquilibriumCheck,
    pub summary: SummaryMetrics,
    pub legend: LegendSpec,
    pub surface_mesh: SurfaceMeshResult,
    pub fracture: FractureStatus,
    pub parts_summary: Vec<PartResultSummary>,
    pub lifetime: LifetimeSummary,
    pub joint_warnings: Vec<String>,
    pub warnings: Vec<String>,
}

#[derive(Debug, Serialize)]
pub struct UnitsSpec {
    pub length: &'static str,
    pub force: &'static str,
    pub stress: &'static str,
}

#[derive(Debug, Serialize)]
pub struct SolverInfo {
    pub engine: &'static str,
    pub engine_version: String,
    pub mesher: &'static str,
    pub mesher_version: String,
    pub element_type: &'static str,
    pub volume_nodes: usize,
    pub volume_elements: usize,
    pub fixed_node_count: usize,
    pub loaded_node_count: usize,
    pub mesh_size_min_mm: f64,
    pub mesh_size_max_mm: f64,
    pub runtime_ms: u64,
}

#[derive(Debug, Serialize)]
pub struct EquilibriumCheck {
    pub applied_force_n: [f64; 3],
    pub reaction_force_n: [f64; 3],
    pub reaction_moment_nm: [f64; 3],
    pub force_error_percent: f64,
    pub valid: bool,
}

#[derive(Debug, Serialize)]
pub struct SummaryMetrics {
    pub max_von_mises_mpa: f64,
    pub min_von_mises_mpa: f64,
    pub max_displacement_mm: f64,
    pub min_displacement_z_mm: f64,
    pub min_safety_factor: f64,
    pub safety_factor_limit_mpa: f64,
    pub status_aman: &'static str,
    pub recommended_deformation_scale: f64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub nominal_p98_von_mises_mpa: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub nominal_safety_factor: Option<f64>,
    #[serde(default)]
    pub sharp_corner_concentration: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub buckling_factor: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub min_joint_safety_factor: Option<f64>,
    pub markers: MarkerPositions,
}

#[derive(Debug, Serialize)]
pub struct MarkerPositions {
    pub max_stress_mm: [f64; 3],
    pub min_stress_mm: [f64; 3],
    pub max_displacement_mm: [f64; 3],
}

#[derive(Debug, Serialize)]
pub struct LegendSpec {
    pub color_bins: usize,
    pub palette: Vec<&'static str>,
    pub invert_for_safety_factor: bool,
    pub metrics: BTreeMap<&'static str, LegendMetricRange>,
}

#[derive(Debug, Serialize)]
pub struct LegendMetricRange {
    pub title: &'static str,
    pub unit: &'static str,
    pub min: f64,
    pub max: f64,
}

#[derive(Debug, Serialize)]
pub struct SurfaceMeshResult {
    pub vertex_count: usize,
    pub triangle_count: usize,
    pub vertices_undeformed_mm: Vec<[f64; 3]>,
    pub displacements_mm: Vec<[f64; 3]>,
    pub triangles: Vec<[usize; 3]>,
    pub vertex_part_indices: Vec<usize>,
    pub vertex_scalars: ScalarSeries,
    pub triangle_scalars: ScalarSeries,
}

#[derive(Debug, Serialize)]
pub struct ScalarSeries {
    pub von_mises_mpa: Vec<f64>,
    pub displacement_mm: Vec<f64>,
    pub safety_factor: Vec<f64>,
}

#[derive(Debug, Clone, Serialize)]
pub struct CrackSegment {
    pub start_mm: [f64; 3],
    pub end_mm: [f64; 3],
    pub start_disp_mm: [f64; 3],
    pub end_disp_mm: [f64; 3],
    pub threshold_load_ratio: f64,
    pub part_index: usize,
}

#[derive(Debug, Clone, Serialize)]
pub struct JointFailureDetail {
    pub joint_id: String,
    pub part_a_index: usize,
    pub part_b_index: usize,
    pub detached_part_index: usize,
    pub joint_sf: f64,
    pub pull_force_n: f64,
    pub shear_force_n: f64,
    pub contact_center_mm: [f64; 3],
    pub contact_normal: [f64; 3],
    pub separation_dir: [f64; 3],
    pub is_fully_detached: bool,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub fastener_points_mm: Vec<[f64; 3]>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub contact_outline_segments_mm: Vec<[[f64; 3]; 2]>,
}

#[derive(Debug, Serialize)]
pub struct FractureStatus {
    pub available: bool,
    pub mode: &'static str,
    pub failure_cause: &'static str,
    pub is_illustrative: bool,
    pub label_required: &'static str,
    pub critical_load_percent: f64,
    pub critical_load_ratio: f64,
    pub is_large_deflection_capped: bool,
    pub recommended_visual_cap_scale: f64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub crack_origin_mm: Option<[f64; 3]>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub crack_plane_normal: Option<[f64; 3]>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub hinge_axis: Option<[f64; 3]>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub detached_side_displacement_dir: Option<[f64; 3]>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub fracture_style: Option<&'static str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub pivot_neg_mm: Option<[f64; 3]>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub pivot_pos_mm: Option<[f64; 3]>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub critical_part_index: Option<usize>,
    pub failure_zone_triangle_indices: Vec<usize>,
    pub crack_segments_mm: Vec<CrackSegment>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub joint_failures: Vec<JointFailureDetail>,
}

#[derive(Debug, Serialize)]
pub struct PartResultSummary {
    pub id: String,
    pub name: String,
    pub material_name: String,
    pub max_von_mises_mpa: f64,
    pub max_displacement_mm: f64,
    pub min_safety_factor: f64,
    pub safety_factor_limit_mpa: f64,
    pub status_aman: &'static str,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub grain_axis_used: Option<String>,
}

#[derive(Debug, Serialize)]
pub struct LifetimeSummary {
    pub label_required: &'static str,
    pub usage_mode: String,
    pub environment: String,
    pub cycles_per_day: f64,
    pub horizon_years: f64,
    pub estimated_safe_years_min: f64,
    pub estimated_safe_years_max: f64,
    pub estimated_safe_cycles: u64,
    pub damage_at_horizon_percent: f64,
    pub creep_deflection_factor_at_horizon: f64,
    pub has_knockdown_penalty: bool,
    pub summary_text: String,
    pub timeline_points: Vec<LifetimePoint>,
}

#[derive(Debug, Serialize)]
pub struct LifetimePoint {
    pub years: f64,
    pub label: String,
    pub creep_multiplier: f64,
    pub strength_factor: f64,
    pub effective_safety_factor: f64,
    pub damage_percent: f64,
    pub crack_active: bool,
    pub estimated_disp_mm: f64,
}
