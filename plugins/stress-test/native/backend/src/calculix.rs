use crate::JobError;
use crate::assembly::{JointMode, PreparedAssembly, TiePair, build_tie_pairs};
use crate::contract::{
    AnalysisResult, AnalyzeStressInput, CrackSegment, EquilibriumCheck, FractureStatus,
    JointFailureDetail, LegendMetricRange, LegendSpec, MarkerPositions, MaterialInput,
    PartResultSummary, ScalarSeries, SolverInfo, SummaryMetrics, SurfaceMeshResult, UnitsSpec,
};
use crate::geometry::{
    PlaneMatcher, ValidatedSolid, add, barycentric_coords_3d, compute_triangle_crack_chord,
    cross, dot, norm, normalize, point_to_segment_dist_sq, point_to_triangle_dist_sq,
    principal_stresses_and_dirs, scale, sub,
};
use crate::lifetime::compute_lifetime_summary;
use crate::mesher::TetMesh;
use crate::process_util::run_with_timeout;
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet, VecDeque};
use std::fmt::Write as FmtWrite;
use std::fs;
use std::path::Path;
use std::time::Duration;

const PALETTE: [&str; 5] = ["#1d4ed8", "#06b6d4", "#22c55e", "#eab308", "#dc2626"];
const MAX_CRACK_SEGMENTS: usize = 240;

pub struct PartContext {
    pub id: String,
    pub name: String,
    pub material: MaterialInput,
}

struct BoundarySets {
    fixed_nodes: Vec<usize>,
    fixed_set: BTreeSet<usize>,
    nodal_loads: BTreeMap<usize, [f64; 3]>,
    applied_force: [f64; 3],
    direct_fixed_load: [f64; 3],
    free_nodal_load_mag: f64,
    direct_fixed_load_mag: f64,
}

struct FrdFields {
    displacements: HashMap<usize, [f64; 3]>,
    von_mises: HashMap<usize, f64>,
    principals: HashMap<usize, [(f64, [f64; 3]); 3]>,
    stress_tensors: HashMap<usize, [f64; 6]>,
}

#[derive(Debug, Clone, Copy)]
struct PartOrthotropic {
    g1: [f64; 3],
    g2: [f64; 3],
    g3: [f64; 3],
    axis_label: &'static str,
}

fn resolve_basis_from_local_axes(raw: [[f64; 3]; 3]) -> Option<([f64; 3], [f64; 3], [f64; 3])> {
    let lx = normalize(raw[0])?;
    let ly_proj = sub(raw[1], scale(lx, dot(raw[1], lx)));
    let ly = normalize(ly_proj)?;
    let lz_raw = normalize(cross(lx, ly))?;
    let lz = if dot(lz_raw, raw[2]) < 0.0 {
        scale(lz_raw, -1.0)
    } else {
        lz_raw
    };
    Some((lx, ly, lz))
}

fn is_world_aligned_basis(lx: [f64; 3], ly: [f64; 3], lz: [f64; 3]) -> bool {
    lx[0].abs() > 0.99 && ly[1].abs() > 0.99 && lz[2].abs() > 0.99
}

fn part_projected_extents(
    part: &PartContext,
    part_idx: usize,
    mesh: &TetMesh,
) -> ([f64; 3], [f64; 3], [f64; 3], [f64; 3]) {
    let custom_basis = part
        .material
        .local_axes
        .and_then(resolve_basis_from_local_axes);
    let (ax0, ax1, ax2) =
        custom_basis.unwrap_or(([1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]));
    let axes = [ax0, ax1, ax2];
    let mut bmin = [f64::INFINITY; 3];
    let mut bmax = [f64::NEG_INFINITY; 3];
    for (&nid, &p) in &mesh.node_part_indices {
        if p == part_idx
            && let Some(&c) = mesh.node_coords.get(&nid)
        {
            for ax in 0..3 {
                let d = dot(c, axes[ax]);
                bmin[ax] = bmin[ax].min(d);
                bmax[ax] = bmax[ax].max(d);
            }
        }
    }
    let spans = [
        (bmax[0] - bmin[0]).max(0.0),
        (bmax[1] - bmin[1]).max(0.0),
        (bmax[2] - bmin[2]).max(0.0),
    ];
    (ax0, ax1, ax2, spans)
}

fn resolve_part_orthotropic(
    part: &PartContext,
    part_idx: usize,
    mesh: &TetMesh,
) -> Option<PartOrthotropic> {
    let is_solid_wood = part
        .material
        .category
        .as_deref()
        .map(|c| matches!(c.trim().to_ascii_lowercase().as_str(), "solid_wood" | "kayu_solid"))
        .unwrap_or(false);
    if !is_solid_wood {
        return None;
    }
    let raw_grain = part
        .material
        .grain_direction
        .as_deref()
        .map(|s| s.trim().to_ascii_lowercase())?;
    let (lx, ly, lz, spans) = part_projected_extents(part, part_idx, mesh);
    let aligned = is_world_aligned_basis(lx, ly, lz);
    let axis = match raw_grain.as_str() {
        "x" => "x",
        "y" => "y",
        "z" => "z",
        "auto" => {
            if spans[0] >= spans[1] && spans[0] >= spans[2] {
                "x"
            } else if spans[1] >= spans[2] {
                "y"
            } else {
                "z"
            }
        }
        _ => return None,
    };

    Some(match axis {
        "x" => PartOrthotropic {
            g1: lx,
            g2: ly,
            g3: lz,
            axis_label: if aligned { "Sumbu X" } else { "Sumbu Lokal X" },
        },
        "y" => PartOrthotropic {
            g1: ly,
            g2: lz,
            g3: lx,
            axis_label: if aligned { "Sumbu Y" } else { "Sumbu Lokal Y" },
        },
        _ => PartOrthotropic {
            g1: lz,
            g2: lx,
            g3: ly,
            axis_label: if aligned { "Sumbu Z" } else { "Sumbu Lokal Z" },
        },
    })
}

fn orthotropic_wood_sf(tensor: [f64; 6], ortho: PartOrthotropic, f_l: f64) -> f64 {
    let s = [
        [tensor[0], tensor[3], tensor[5]],
        [tensor[3], tensor[1], tensor[4]],
        [tensor[5], tensor[4], tensor[2]],
    ];
    let quad = |u: [f64; 3], v: [f64; 3]| -> f64 {
        let mut su = [0.0_f64; 3];
        for i in 0..3 {
            su[i] = s[i][0] * u[0] + s[i][1] * u[1] + s[i][2] * u[2];
        }
        dot(su, v)
    };
    let sig_l = quad(ortho.g1, ortho.g1);
    let sig_t2 = quad(ortho.g2, ortho.g2);
    let sig_t3 = quad(ortho.g3, ortho.g3);
    let tau_12 = quad(ortho.g1, ortho.g2);
    let tau_13 = quad(ortho.g1, ortho.g3);
    let tau_23 = quad(ortho.g2, ortho.g3);

    // EN 338 / Wood Handbook ratios relative to bending/tensile parallel strength f_l.
    let f_l_eff = if sig_l >= 0.0 { f_l } else { f_l * 0.72 };
    let f_t2 = if sig_t2 >= 0.0 { f_l * 0.04 } else { f_l * 0.12 };
    let f_t3 = if sig_t3 >= 0.0 { f_l * 0.04 } else { f_l * 0.12 };
    let f_v = f_l * 0.12;
    let f_r = f_l * 0.04;

    let fi = ((sig_l / f_l_eff).powi(2)
        + (sig_t2 / f_t2).powi(2)
        + (sig_t3 / f_t3).powi(2)
        + (tau_12 / f_v).powi(2)
        + (tau_13 / f_v).powi(2)
        + (tau_23 / f_r).powi(2))
    .sqrt();
    if !fi.is_finite() || fi <= 1e-9 {
        999.0
    } else {
        (1.0 / fi).min(999.0)
    }
}

fn material_point_sf(
    material: &MaterialInput,
    ortho: Option<PartOrthotropic>,
    vm: f64,
    tensor: Option<[f64; 6]>,
    principals: Option<&[(f64, [f64; 3]); 3]>,
) -> f64 {
    let strength = material.bending_strength_mpa.max(1e-6);
    if let (Some(o), Some(t)) = (ortho, tensor) {
        return orthotropic_wood_sf(t, o, strength);
    }
    let cat = material
        .category
        .as_deref()
        .map(|s| s.trim().to_ascii_lowercase())
        .unwrap_or_default();
    let sigma_max = principals
        .map(|p| p[0].0)
        .or_else(|| tensor.map(|t| principal_stresses_and_dirs(t[0], t[1], t[2], t[3], t[4], t[5])[0].0));
    let sigma_min = principals
        .map(|p| p[2].0)
        .or_else(|| tensor.map(|t| principal_stresses_and_dirs(t[0], t[1], t[2], t[3], t[4], t[5])[2].0));
    match cat.as_str() {
        "brittle_glass_stone" | "brittle" | "glass_stone" => {
            let s1_pos = sigma_max.unwrap_or(vm).max(0.0);
            let comp_mag = (-sigma_min.unwrap_or(0.0)).max(0.0);
            let fi = (s1_pos / strength)
                .max(comp_mag / (strength * 5.0))
                .max(vm / (strength * 5.0));
            if !fi.is_finite() || fi <= 1e-9 {
                999.0
            } else {
                (1.0 / fi).min(999.0)
            }
        }
        "fibreboard" | "fiberboard" | "mdf_pb" | "particleboard" | "engineered_wood" | "plywood" => {
            let eff = vm.max(sigma_max.unwrap_or(0.0).max(0.0));
            (strength / eff.max(1e-4)).min(999.0)
        }
        _ => (strength / vm.max(1e-4)).min(999.0),
    }
}

pub struct CalculixRunConfig<'a> {
    pub ccx_exe: &'a Path,
    pub workdir: &'a Path,
    pub gmsh_version: String,
    pub ccx_version: String,
    pub timeout: Duration,
    pub started: std::time::Instant,
}

fn resolve_target_part(
    part_id: Option<&str>,
    part_index_by_id: &HashMap<String, usize>,
    role: &str,
    entry_id: &str,
) -> Result<Option<usize>, JobError> {
    let Some(pid) = part_id.map(str::trim).filter(|s| !s.is_empty()) else {
        return Ok(None);
    };
    if part_index_by_id.is_empty() {
        return Ok(None);
    }
    part_index_by_id
        .get(pid)
        .copied()
        .map(Some)
        .ok_or_else(|| JobError {
            code: "ERR_INVALID_SCHEMA",
            message: format!(
                "{role} '{entry_id}' merujuk part_id '{pid}' yang tidak ada di daftar komponen."
            ),
        })
}

fn build_boundary_sets(
    input: &AnalyzeStressInput,
    origin_mm: [f64; 3],
    part_index_by_id: &HashMap<String, usize>,
    mesh: &TetMesh,
) -> Result<BoundarySets, JobError> {
    if input.constraints.is_empty() {
        return Err(JobError {
            code: "ERR_UNCONSTRAINED_RIGID_BODY",
            message: "Belum ada bidang tumpuan jepit pada model.".to_string(),
        });
    }

    let mut fixed_set = BTreeSet::new();
    let mut unique_surface_nodes_all = BTreeSet::new();
    let mut surface_nodes_by_part: Vec<BTreeSet<usize>> = vec![BTreeSet::new(); mesh.part_count.max(1)];
    for tri in &mesh.surface_tris6 {
        let p_idx = tri.part_index.min(surface_nodes_by_part.len() - 1);
        for &n in tri.corners.iter().chain(tri.mids.iter()) {
            unique_surface_nodes_all.insert(n);
            surface_nodes_by_part[p_idx].insert(n);
        }
    }

    for con in &input.constraints {
        if con.constraint_type != "fixed" && con.constraint_type != "fixed_end" {
            return Err(JobError {
                code: "ERR_INVALID_SCHEMA",
                message: format!("Jenis tumpuan '{}' belum didukung.", con.constraint_type),
            });
        }
        let target_part =
            resolve_target_part(con.part_id.as_deref(), part_index_by_id, "Tumpuan", &con.id)?;
        let shifted_poly: Vec<[f64; 3]> = con.polygon_mm.iter().map(|p| sub(*p, origin_mm)).collect();
        let shifted_holes: Vec<Vec<[f64; 3]>> = con
            .holes_mm
            .iter()
            .map(|h| h.iter().map(|p| sub(*p, origin_mm)).collect())
            .collect();
        let matcher = PlaneMatcher::new(
            &shifted_poly,
            &shifted_holes,
            con.plane_normal,
            con.selection_tolerance_mm,
        )?;
        let candidate_nodes = match target_part {
            Some(idx) => &surface_nodes_by_part[idx],
            None => &unique_surface_nodes_all,
        };
        for &nid in candidate_nodes {
            if let Some(&coord) = mesh.node_coords.get(&nid)
                && matcher.contains(coord)
            {
                fixed_set.insert(nid);
            }
        }
    }

    if fixed_set.len() < 3 {
        return Err(JobError {
            code: "ERR_UNCONSTRAINED_RIGID_BODY",
            message: "Bidang tumpuan jepit belum menempel tepat ke simpul benda. Pilih ulang bidang tumpuan pada permukaan solid.".to_string(),
        });
    }

    let mut nodal_loads: BTreeMap<usize, [f64; 3]> = BTreeMap::new();
    let mut total_applied = [0.0_f64; 3];

    if input.loads.is_empty() {
        return Err(JobError {
            code: "ERR_INVALID_SCHEMA",
            message: "Belum ada beban yang ditetapkan pada model.".to_string(),
        });
    }

    for load in &input.loads {
        if !load.force_n.is_finite() || load.force_n <= 0.0 {
            return Err(JobError {
                code: "ERR_INVALID_SCHEMA",
                message: "Besar gaya beban harus lebih dari 0 N.".to_string(),
            });
        }
        let dir = normalize(load.direction_vector).ok_or_else(|| JobError {
            code: "ERR_INVALID_SCHEMA",
            message: "Arah vektor beban tidak boleh nol.".to_string(),
        })?;
        let target_part =
            resolve_target_part(load.part_id.as_deref(), part_index_by_id, "Beban", &load.id)?;
        let force_vec = [
            dir[0] * load.force_n,
            dir[1] * load.force_n,
            dir[2] * load.force_n,
        ];
        total_applied[0] += force_vec[0];
        total_applied[1] += force_vec[1];
        total_applied[2] += force_vec[2];

        let tol_sq = load.selection_tolerance_mm.max(0.05).powi(2);

        if load.entity_type.eq_ignore_ascii_case("Edge") {
            let seg = load.segment_mm.ok_or_else(|| JobError {
                code: "ERR_INVALID_SCHEMA",
                message: "Beban tepi memerlukan koordinat segment_mm.".to_string(),
            })?;
            let a_seg = sub(seg[0], origin_mm);
            let b_seg = sub(seg[1], origin_mm);

            let mut edge_map: HashMap<(usize, usize), (usize, usize, usize, f64)> = HashMap::new();
            for tri in &mesh.surface_tris6 {
                if let Some(tp) = target_part
                    && tri.part_index != tp
                {
                    continue;
                }
                let edges = [
                    (tri.corners[0], tri.corners[1], tri.mids[0]),
                    (tri.corners[1], tri.corners[2], tri.mids[1]),
                    (tri.corners[2], tri.corners[0], tri.mids[2]),
                ];
                for (u, v, m) in edges {
                    let (Some(&pu), Some(&pv)) =
                        (mesh.node_coords.get(&u), mesh.node_coords.get(&v))
                    else {
                        continue;
                    };
                    if point_to_segment_dist_sq(pu, a_seg, b_seg) <= tol_sq
                        && point_to_segment_dist_sq(pv, a_seg, b_seg) <= tol_sq
                    {
                        let key = if u < v { (u, v) } else { (v, u) };
                        let len = norm(sub(pv, pu));
                        edge_map.entry(key).or_insert((u, v, m, len));
                    }
                }
            }

            let total_len: f64 = edge_map.values().map(|e| e.3).sum();
            if total_len <= 1e-9 {
                return Err(JobError {
                    code: "ERR_EMPTY_LOAD_REGION",
                    message: "Tepi lokasi gaya beban tidak cocok dengan jaring permukaan model. Pilih ulang tepi atau bidang beban.".to_string(),
                });
            }

            for (u, v, m, len) in edge_map.into_values() {
                let frac = len / total_len;
                for (nid, w) in [(u, 1.0 / 6.0), (v, 1.0 / 6.0), (m, 2.0 / 3.0)] {
                    let entry = nodal_loads.entry(nid).or_insert([0.0; 3]);
                    entry[0] += force_vec[0] * frac * w;
                    entry[1] += force_vec[1] * frac * w;
                    entry[2] += force_vec[2] * frac * w;
                }
            }
        } else {
            let poly = load.polygon_mm.as_ref().ok_or_else(|| JobError {
                code: "ERR_INVALID_SCHEMA",
                message: "Beban bidang memerlukan polygon_mm.".to_string(),
            })?;
            let pnorm = load.plane_normal.ok_or_else(|| JobError {
                code: "ERR_INVALID_SCHEMA",
                message: "Beban bidang memerlukan plane_normal.".to_string(),
            })?;
            let shifted_poly: Vec<[f64; 3]> = poly.iter().map(|p| sub(*p, origin_mm)).collect();
            let shifted_holes: Vec<Vec<[f64; 3]>> = load
                .holes_mm
                .iter()
                .map(|h| h.iter().map(|p| sub(*p, origin_mm)).collect())
                .collect();
            let matcher = PlaneMatcher::new(
                &shifted_poly,
                &shifted_holes,
                pnorm,
                load.selection_tolerance_mm,
            )?;

            let mut matched_tris = Vec::new();
            let mut total_area = 0.0_f64;
            for tri in &mesh.surface_tris6 {
                if let Some(tp) = target_part
                    && tri.part_index != tp
                {
                    continue;
                }
                let [c0, c1, c2] = tri.corners;
                let (Some(&p0), Some(&p1), Some(&p2)) = (
                    mesh.node_coords.get(&c0),
                    mesh.node_coords.get(&c1),
                    mesh.node_coords.get(&c2),
                ) else {
                    continue;
                };
                if matcher.contains(p0) && matcher.contains(p1) && matcher.contains(p2) {
                    let area = 0.5 * norm(cross(sub(p1, p0), sub(p2, p0)));
                    if area > 1e-10 {
                        total_area += area;
                        matched_tris.push((tri.mids, area));
                    }
                }
            }

            // Fallback for small patch polygons inside coarse mesh triangles on the same plane.
            if total_area <= 1e-9 {
                let mut poly_cent = [0.0; 3];
                for p in &shifted_poly {
                    poly_cent = add(poly_cent, *p);
                }
                let n = shifted_poly.len().max(1) as f64;
                poly_cent = [poly_cent[0] / n, poly_cent[1] / n, poly_cent[2] / n];
                let tol_plane = load.selection_tolerance_mm.max(0.2);

                for tri in &mesh.surface_tris6 {
                    if let Some(tp) = target_part
                        && tri.part_index != tp
                    {
                        continue;
                    }
                    let [c0, c1, c2] = tri.corners;
                    let (Some(&p0), Some(&p1), Some(&p2)) = (
                        mesh.node_coords.get(&c0),
                        mesh.node_coords.get(&c1),
                        mesh.node_coords.get(&c2),
                    ) else {
                        continue;
                    };
                    if !(matcher.is_on_plane(p0)
                        && matcher.is_on_plane(p1)
                        && matcher.is_on_plane(p2))
                    {
                        continue;
                    }
                    let cent = [
                        (p0[0] + p1[0] + p2[0]) / 3.0,
                        (p0[1] + p1[1] + p2[1]) / 3.0,
                        (p0[2] + p1[2] + p2[2]) / 3.0,
                    ];
                    let hits = matcher.contains(cent)
                        || matcher.contains(p0)
                        || matcher.contains(p1)
                        || matcher.contains(p2)
                        || point_to_triangle_dist_sq(poly_cent, p0, p1, p2) <= tol_plane * tol_plane;
                    if hits {
                        let area = 0.5 * norm(cross(sub(p1, p0), sub(p2, p0)));
                        if area > 1e-10 {
                            total_area += area;
                            matched_tris.push((tri.mids, area));
                        }
                    }
                }
            }

            if total_area <= 1e-9 {
                return Err(JobError {
                    code: "ERR_EMPTY_LOAD_REGION",
                    message: "Bidang lokasi gaya beban tidak cocok dengan jaring permukaan model. Pilih ulang bidang beban.".to_string(),
                });
            }

            for (mids, area) in matched_tris {
                let frac = area / total_area;
                for nid in mids {
                    let entry = nodal_loads.entry(nid).or_insert([0.0; 3]);
                    entry[0] += force_vec[0] * frac / 3.0;
                    entry[1] += force_vec[1] * frac / 3.0;
                    entry[2] += force_vec[2] * frac / 3.0;
                }
            }
        }
    }

    if nodal_loads.is_empty() {
        return Err(JobError {
            code: "ERR_EMPTY_LOAD_REGION",
            message: "Tidak ada simpul jaring yang menerima gaya beban.".to_string(),
        });
    }

    let mut direct_fixed_load = [0.0_f64; 3];
    let mut free_nodal_load_mag = 0.0_f64;
    let mut direct_fixed_load_mag = 0.0_f64;
    for (&nid, &f) in &nodal_loads {
        let fmag = norm(f);
        if fixed_set.contains(&nid) {
            direct_fixed_load = add(direct_fixed_load, f);
            direct_fixed_load_mag += fmag;
        } else {
            free_nodal_load_mag += fmag;
        }
    }

    let sum_nodal_mag = free_nodal_load_mag + direct_fixed_load_mag;
    if sum_nodal_mag <= 1e-12 || free_nodal_load_mag <= 0.05 * sum_nodal_mag {
        return Err(JobError {
            code: "ERR_LOAD_ON_FIXED_SUPPORT",
            message: "Beban menempel langsung pada bidang tumpuan yang terkunci sehingga benda tidak bisa melentur. Pilih bidang atau tepi bebas lain untuk lokasi beban.".to_string(),
        });
    }

    Ok(BoundarySets {
        fixed_nodes: fixed_set.iter().copied().collect(),
        fixed_set,
        nodal_loads,
        applied_force: total_applied,
        direct_fixed_load,
        free_nodal_load_mag,
        direct_fixed_load_mag,
    })
}

#[allow(clippy::too_many_arguments)]
fn write_inp(
    input: &AnalyzeStressInput,
    parts: &[PartContext],
    part_orthos: &[Option<PartOrthotropic>],
    mesh: &TetMesh,
    fixed_nodes: &[usize],
    nodal_loads: &BTreeMap<usize, [f64; 3]>,
    ties: &[TiePair],
    is_assembly: bool,
    solver_override: Option<&str>,
    buckle_scale: Option<f64>,
    inp_path: &Path,
) -> Result<(), JobError> {
    let mut s = String::with_capacity(mesh.tets.len() * 64 + mesh.node_ids_sorted.len() * 48);
    let _ = writeln!(s, "*NODE, NSET=NALL");
    for &nid in &mesh.node_ids_sorted {
        if let Some(&[x, y, z]) = mesh.node_coords.get(&nid) {
            let _ = writeln!(s, "{nid}, {x:.8}, {y:.8}, {z:.8}");
        }
    }

    if !is_assembly {
        let _ = writeln!(s, "*ELEMENT, TYPE=C3D10, ELSET=EALL");
        for (eid, c) in &mesh.tets {
            let _ = writeln!(
                s,
                "{eid}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {}",
                c[0], c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8], c[9]
            );
        }
    } else {
        for part_idx in 0..parts.len() {
            let _ = writeln!(s, "*ELEMENT, TYPE=C3D10, ELSET=EPART_{part_idx}");
            for ((eid, c), &ep) in mesh.tets.iter().zip(mesh.elem_part_indices.iter()) {
                if ep == part_idx {
                    let _ = writeln!(
                        s,
                        "{eid}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {}",
                        c[0], c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8], c[9]
                    );
                }
            }
        }
        let _ = writeln!(s, "*ELSET, ELSET=EALL");
        let part_elsets: Vec<String> = (0..parts.len()).map(|i| format!("EPART_{i}")).collect();
        for chunk in part_elsets.chunks(16) {
            let _ = writeln!(s, "{}", chunk.join(", "));
        }
    }

    let _ = writeln!(s, "*NSET, NSET=NFIX");
    for chunk in fixed_nodes.chunks(16) {
        for (idx, nid) in chunk.iter().enumerate() {
            if idx > 0 {
                s.push_str(", ");
            }
            let _ = write!(s, "{nid}");
        }
        s.push('\n');
    }

    for (idx, tie) in ties.iter().enumerate() {
        let _ = writeln!(s, "*SURFACE, NAME=SLAVE_{idx}, TYPE=NODE");
        for nid in &tie.slave_nodes {
            let _ = writeln!(s, "{nid}");
        }
        let _ = writeln!(s, "*SURFACE, NAME=MASTER_{idx}, TYPE=ELEMENT");
        for &(eid, face_id) in &tie.master_faces {
            let _ = writeln!(s, "{eid}, S{face_id}");
        }
        let _ = writeln!(
            s,
            "*TIE, NAME={}, POSITION TOLERANCE={:.4}, ADJUST=NO",
            tie.name, tie.position_tolerance_mm
        );
        let _ = writeln!(s, "SLAVE_{idx}, MASTER_{idx}");
    }

    if !is_assembly {
        let mat = &parts[0].material;
        let _ = writeln!(s, "*MATERIAL, NAME=MAT1");
        if let Some(ortho) = part_orthos.first().copied().flatten() {
            let e1 = mat.elastic_modulus_mpa;
            let e2 = e1 * 0.08;
            let e3 = e1 * 0.08;
            let nu12 = mat.poisson_ratio.clamp(0.15, 0.42);
            let nu13 = nu12;
            let nu23 = 0.38;
            let g12 = e1 * 0.065;
            let g13 = e1 * 0.065;
            let g23 = e1 * 0.018;
            let _ = writeln!(s, "*ELASTIC, TYPE=ENGINEERING CONSTANTS");
            let _ = writeln!(
                s,
                "{e1:.6}, {e2:.6}, {e3:.6}, {nu12:.6}, {nu13:.6}, {nu23:.6}, {g12:.6}, {g13:.6}"
            );
            let _ = writeln!(s, "{g23:.6}");
            if input.gravity.enabled
                && let Some(rho) = mat.density_kg_m3
                && rho > 0.0
            {
                let _ = writeln!(s, "*DENSITY\n{:.12e}", rho * 1e-12);
            }
            let _ = writeln!(s, "*ORIENTATION, NAME=ORI1");
            let _ = writeln!(
                s,
                "{:.6}, {:.6}, {:.6}, {:.6}, {:.6}, {:.6}",
                ortho.g1[0], ortho.g1[1], ortho.g1[2], ortho.g2[0], ortho.g2[1], ortho.g2[2]
            );
            let _ = writeln!(s, "*SOLID SECTION, ELSET=EALL, MATERIAL=MAT1, ORIENTATION=ORI1");
        } else {
            let _ = writeln!(s, "*ELASTIC");
            let _ = writeln!(s, "{:.6}, {:.6}", mat.elastic_modulus_mpa, mat.poisson_ratio);
            if input.gravity.enabled
                && let Some(rho) = mat.density_kg_m3
                && rho > 0.0
            {
                let _ = writeln!(s, "*DENSITY\n{:.12e}", rho * 1e-12);
            }
            let _ = writeln!(s, "*SOLID SECTION, ELSET=EALL, MATERIAL=MAT1");
        }
    } else {
        for (part_idx, part) in parts.iter().enumerate() {
            let mat = &part.material;
            let _ = writeln!(s, "*MATERIAL, NAME=MAT_{part_idx}");
            if let Some(ortho) = part_orthos.get(part_idx).copied().flatten() {
                let e1 = mat.elastic_modulus_mpa;
                let e2 = e1 * 0.08;
                let e3 = e1 * 0.08;
                let nu12 = mat.poisson_ratio.clamp(0.15, 0.42);
                let nu13 = nu12;
                let nu23 = 0.38;
                let g12 = e1 * 0.065;
                let g13 = e1 * 0.065;
                let g23 = e1 * 0.018;
                let _ = writeln!(s, "*ELASTIC, TYPE=ENGINEERING CONSTANTS");
                let _ = writeln!(
                    s,
                    "{e1:.6}, {e2:.6}, {e3:.6}, {nu12:.6}, {nu13:.6}, {nu23:.6}, {g12:.6}, {g13:.6}"
                );
                let _ = writeln!(s, "{g23:.6}");
                if input.gravity.enabled
                    && let Some(rho) = mat.density_kg_m3
                    && rho > 0.0
                {
                    let _ = writeln!(s, "*DENSITY\n{:.12e}", rho * 1e-12);
                }
                let _ = writeln!(s, "*ORIENTATION, NAME=ORI_{part_idx}");
                let _ = writeln!(
                    s,
                    "{:.6}, {:.6}, {:.6}, {:.6}, {:.6}, {:.6}",
                    ortho.g1[0], ortho.g1[1], ortho.g1[2], ortho.g2[0], ortho.g2[1], ortho.g2[2]
                );
                let _ = writeln!(
                    s,
                    "*SOLID SECTION, ELSET=EPART_{part_idx}, MATERIAL=MAT_{part_idx}, ORIENTATION=ORI_{part_idx}"
                );
            } else {
                let _ = writeln!(s, "*ELASTIC");
                let _ = writeln!(s, "{:.6}, {:.6}", mat.elastic_modulus_mpa, mat.poisson_ratio);
                if input.gravity.enabled
                    && let Some(rho) = mat.density_kg_m3
                    && rho > 0.0
                {
                    let _ = writeln!(s, "*DENSITY\n{:.12e}", rho * 1e-12);
                }
                let _ = writeln!(
                    s,
                    "*SOLID SECTION, ELSET=EPART_{part_idx}, MATERIAL=MAT_{part_idx}"
                );
            }
        }
    }

    let load_scale = buckle_scale.unwrap_or(1.0);
    let _ = writeln!(s, "*BOUNDARY");
    let _ = writeln!(s, "NFIX, 1, 3, 0.0");
    let _ = writeln!(s, "*STEP");
    if buckle_scale.is_some() {
        let _ = writeln!(s, "*BUCKLE");
        let _ = writeln!(s, "2");
    } else if let Some(sv) = solver_override {
        let _ = writeln!(s, "*STATIC, SOLVER={sv}");
    } else {
        let _ = writeln!(s, "*STATIC");
    }
    let _ = writeln!(s, "*CLOAD");
    for (&nid, &[fx, fy, fz]) in nodal_loads {
        let sfx = fx * load_scale;
        let sfy = fy * load_scale;
        let sfz = fz * load_scale;
        if sfx.abs() > 1e-12 {
            let _ = writeln!(s, "{nid}, 1, {sfx:.10}");
        }
        if sfy.abs() > 1e-12 {
            let _ = writeln!(s, "{nid}, 2, {sfy:.10}");
        }
        if sfz.abs() > 1e-12 {
            let _ = writeln!(s, "{nid}, 3, {sfz:.10}");
        }
    }

    if input.gravity.enabled {
        let g = normalize(input.gravity.direction_vector).unwrap_or([0.0, 0.0, -1.0]);
        let g_mag = input.gravity.magnitude_mm_s2 * load_scale;
        if !is_assembly {
            if let Some(rho) = parts[0].material.density_kg_m3
                && rho > 0.0
            {
                let _ = writeln!(
                    s,
                    "*DLOAD\nEALL, GRAV, {:.9}, {:.6}, {:.6}, {:.6}",
                    g_mag, g[0], g[1], g[2]
                );
            }
        } else {
            let mut emitted_dload = false;
            for (part_idx, part) in parts.iter().enumerate() {
                if let Some(rho) = part.material.density_kg_m3
                    && rho > 0.0
                {
                    if !emitted_dload {
                        let _ = writeln!(s, "*DLOAD");
                        emitted_dload = true;
                    }
                    let _ = writeln!(
                        s,
                        "EPART_{part_idx}, GRAV, {:.9}, {:.6}, {:.6}, {:.6}",
                        g_mag, g[0], g[1], g[2]
                    );
                }
            }
        }
    }

    if buckle_scale.is_none() {
        let _ = writeln!(s, "*NODE FILE");
        let _ = writeln!(s, "U");
        let _ = writeln!(s, "*EL FILE");
        let _ = writeln!(s, "S");
        let _ = writeln!(s, "*NODE PRINT, NSET=NFIX");
        let _ = writeln!(s, "RF");
    }
    let _ = writeln!(s, "*END STEP");

    fs::write(inp_path, s).map_err(|e| JobError {
        code: "ERR_SOLVER_IO",
        message: format!("Gagal menulis berkas masukan CalculiX: {e}"),
    })
}

fn parse_frd_float(line: &str, start: usize, end: usize) -> Option<f64> {
    let slice = line.get(start..end)?;
    slice.trim().parse::<f64>().ok()
}

fn parse_frd(frd_path: &Path) -> Result<FrdFields, JobError> {
    let content = fs::read_to_string(frd_path).map_err(|e| JobError {
        code: "ERR_SOLVER_FAILED",
        message: format!("Gagal membaca hasil .frd dari CalculiX: {e}"),
    })?;

    let mut displacements = HashMap::new();
    let mut von_mises = HashMap::new();
    let mut principals = HashMap::new();
    let mut stress_tensors = HashMap::new();
    let mut mode = 0u8; // 0 none, 1 DISP, 2 STRESS

    for line in content.lines() {
        if line.starts_with(" -4  DISP") {
            mode = 1;
            continue;
        }
        if line.starts_with(" -4  STRESS") {
            mode = 2;
            continue;
        }
        if line.starts_with(" -3") {
            mode = 0;
            continue;
        }
        if mode != 0 && line.starts_with(" -1") {
            let Some(nid) = line.get(3..13).and_then(|s| s.trim().parse::<usize>().ok()) else {
                continue;
            };
            if mode == 1 {
                if let (Some(ux), Some(uy), Some(uz)) = (
                    parse_frd_float(line, 13, 25),
                    parse_frd_float(line, 25, 37),
                    parse_frd_float(line, 37, 49),
                ) {
                    displacements.insert(nid, [ux, uy, uz]);
                }
            } else if mode == 2
                && let (Some(sxx), Some(syy), Some(szz), Some(sxy), Some(syz), Some(szx)) = (
                    parse_frd_float(line, 13, 25),
                    parse_frd_float(line, 25, 37),
                    parse_frd_float(line, 37, 49),
                    parse_frd_float(line, 49, 61),
                    parse_frd_float(line, 61, 73),
                    parse_frd_float(line, 73, 85),
                )
            {
                let vm = (0.5
                    * ((sxx - syy).powi(2)
                        + (syy - szz).powi(2)
                        + (szz - sxx).powi(2)
                        + 6.0 * (sxy.powi(2) + syz.powi(2) + szx.powi(2))))
                .sqrt();
                von_mises.insert(nid, vm);
                principals.insert(nid, principal_stresses_and_dirs(sxx, syy, szz, sxy, syz, szx));
                stress_tensors.insert(nid, [sxx, syy, szz, sxy, syz, szx]);
            }
        }
    }

    if displacements.is_empty() || von_mises.is_empty() {
        return Err(JobError {
            code: "ERR_SOLVER_FAILED",
            message: "Keluaran .frd CalculiX tidak memuat data perpindahan atau tegangan.".to_string(),
        });
    }

    Ok(FrdFields {
        displacements,
        von_mises,
        principals,
        stress_tensors,
    })
}

fn parse_dat_reactions(
    dat_path: &Path,
    mesh: &TetMesh,
    fixed_nodes: &[usize],
) -> Result<([f64; 3], [f64; 3], [f64; 3]), JobError> {
    let content = fs::read_to_string(dat_path).map_err(|e| JobError {
        code: "ERR_SOLVER_FAILED",
        message: format!("Gagal membaca reaksi .dat dari CalculiX: {e}"),
    })?;

    let mut fixed_centroid = [0.0_f64; 3];
    let mut fixed_count = 0usize;
    for &nid in fixed_nodes {
        if let Some(&c) = mesh.node_coords.get(&nid) {
            fixed_centroid[0] += c[0];
            fixed_centroid[1] += c[1];
            fixed_centroid[2] += c[2];
            fixed_count += 1;
        }
    }
    if fixed_count > 0 {
        fixed_centroid[0] /= fixed_count as f64;
        fixed_centroid[1] /= fixed_count as f64;
        fixed_centroid[2] /= fixed_count as f64;
    }

    let mut rf_sum = [0.0_f64; 3];
    let mut rm_nmm = [0.0_f64; 3];
    let mut seen_rows = 0usize;

    for line in content.lines() {
        let parts: Vec<&str> = line.split_whitespace().collect();
        if parts.len() == 4
            && let (Ok(nid), Ok(fx), Ok(fy), Ok(fz)) = (
                parts[0].parse::<usize>(),
                parts[1].parse::<f64>(),
                parts[2].parse::<f64>(),
                parts[3].parse::<f64>(),
            )
            && let Some(&pos) = mesh.node_coords.get(&nid)
        {
            rf_sum[0] += fx;
            rf_sum[1] += fy;
            rf_sum[2] += fz;
            let r = sub(pos, fixed_centroid);
            let m = cross(r, [fx, fy, fz]);
            rm_nmm[0] += m[0];
            rm_nmm[1] += m[1];
            rm_nmm[2] += m[2];
            seen_rows += 1;
        }
    }

    if seen_rows == 0 {
        return Err(JobError {
            code: "ERR_SOLVER_FAILED",
            message: "CalculiX tidak menghasilkan gaya reaksi pada tumpuan.".to_string(),
        });
    }

    let rm_nm = [
        rm_nmm[0] / 1000.0,
        rm_nmm[1] / 1000.0,
        rm_nmm[2] / 1000.0,
    ];
    Ok((rf_sum, rm_nm, fixed_centroid))
}

fn parse_dat_buckling_factor(dat_path: &Path, load_scale: f64) -> Option<f64> {
    let content = fs::read_to_string(dat_path).ok()?;
    let mut in_buckle_table = false;
    let mut min_pos_lambda = f64::INFINITY;
    for line in content.lines() {
        let upper = line.to_ascii_uppercase();
        if upper.contains("B U C K L I N G") || upper.contains("BUCKLING FACTOR OUTPUT") {
            in_buckle_table = true;
            continue;
        }
        if !in_buckle_table {
            continue;
        }
        let toks: Vec<&str> = line.split_whitespace().collect();
        if toks.len() == 2
            && let (Ok(mode_no), Ok(lambda)) = (toks[0].parse::<usize>(), toks[1].parse::<f64>())
            && mode_no >= 1
            && lambda.is_finite()
        {
            if lambda > 0.0 {
                min_pos_lambda = min_pos_lambda.min(lambda);
            }
        } else if min_pos_lambda.is_finite()
            && !toks.is_empty()
            && !upper.contains("MODE")
            && !upper.contains("FACTOR")
        {
            break;
        }
    }
    if min_pos_lambda.is_finite() && min_pos_lambda > 0.0 {
        Some((min_pos_lambda * load_scale).clamp(0.001, 999.0))
    } else {
        None
    }
}

struct JointEvalResult {
    min_joint_sf: Option<f64>,
    warnings: Vec<String>,
    failed_joints: Vec<JointFailureDetail>,
}

/// Computes which parts remain connected to any fixed part through strong (`joint_sf >= 1.0`) ties.
fn compute_reachable_from_fixed(
    part_count: usize,
    fixed_parts: &[bool],
    strong_edges: &[(usize, usize)],
    ties: &[TiePair],
    part_max_disp: &[f64],
) -> Vec<bool> {
    let mut adj: Vec<Vec<usize>> = vec![Vec::new(); part_count];
    for &(a, b) in strong_edges {
        if a < part_count && b < part_count {
            adj[a].push(b);
            adj[b].push(a);
        }
    }

    let mut reachable = vec![false; part_count];
    let mut queue = VecDeque::new();
    for (p_idx, &is_fixed) in fixed_parts.iter().enumerate() {
        if is_fixed && p_idx < part_count {
            reachable[p_idx] = true;
            queue.push_back(p_idx);
        }
    }

    if queue.is_empty()
        && let Some(seed_tie) = ties.iter().min_by(|a, b| {
            let da = part_max_disp
                .get(a.part_a_idx)
                .copied()
                .unwrap_or(f64::INFINITY);
            let db = part_max_disp
                .get(b.part_a_idx)
                .copied()
                .unwrap_or(f64::INFINITY);
            da.total_cmp(&db)
        })
        && seed_tie.part_a_idx < part_count
    {
        reachable[seed_tie.part_a_idx] = true;
        queue.push_back(seed_tie.part_a_idx);
    }

    while let Some(curr) = queue.pop_front() {
        for &nbr in &adj[curr] {
            if !reachable[nbr] {
                reachable[nbr] = true;
                queue.push_back(nbr);
            }
        }
    }

    reachable
}

/// Selects evenly distributed fastener positions on the joint contact patch via farthest-point sampling.
fn sample_fastener_points(
    slave_pts: &[[f64; 3]],
    contact_center_mm: [f64; 3],
    mode: JointMode,
    fastener_count: usize,
) -> Vec<[f64; 3]> {
    if slave_pts.is_empty() {
        return Vec::new();
    }
    let target_k = if mode == JointMode::Bonded {
        4
    } else {
        fastener_count.clamp(1, 12)
    };

    let first_idx = slave_pts
        .iter()
        .enumerate()
        .max_by(|(_, a), (_, b)| {
            let da = sub(**a, contact_center_mm);
            let db = sub(**b, contact_center_mm);
            dot(da, da).total_cmp(&dot(db, db))
        })
        .map(|(i, _)| i)
        .unwrap_or(0);

    let mut selected = Vec::with_capacity(target_k.min(slave_pts.len()));
    selected.push(slave_pts[first_idx]);
    let mut min_dist_sq: Vec<f64> = slave_pts
        .iter()
        .map(|&p| {
            let d = sub(p, slave_pts[first_idx]);
            dot(d, d)
        })
        .collect();

    while selected.len() < target_k {
        let Some((next_idx, &best_dsq)) = min_dist_sq
            .iter()
            .enumerate()
            .max_by(|(_, a), (_, b)| a.total_cmp(b))
        else {
            break;
        };
        if best_dsq <= 1e-4 {
            break;
        }
        let chosen = slave_pts[next_idx];
        selected.push(chosen);
        for (i, &p) in slave_pts.iter().enumerate() {
            let d = sub(p, chosen);
            let dsq = dot(d, d);
            if dsq < min_dist_sq[i] {
                min_dist_sq[i] = dsq;
            }
        }
    }

    selected
        .into_iter()
        .map(|p| [round_to(p[0], 2), round_to(p[1], 2), round_to(p[2], 2)])
        .collect()
}

/// Builds a clean contact outline (4-edge rectangle, 1D line, or small cross) on the joint plane.
fn build_contact_outline_segments(
    slave_pts: &[[f64; 3]],
    contact_normal: [f64; 3],
    contact_center_mm: [f64; 3],
) -> Vec<[[f64; 3]; 2]> {
    let n = normalize(contact_normal).unwrap_or([0.0, 0.0, 1.0]);
    let ref_ax = if n[0].abs() < 0.8 {
        [1.0, 0.0, 0.0]
    } else {
        [0.0, 1.0, 0.0]
    };
    let u = normalize(cross(n, ref_ax)).unwrap_or([1.0, 0.0, 0.0]);
    let v = normalize(cross(n, u)).unwrap_or([0.0, 1.0, 0.0]);

    let round2 = |p: [f64; 3]| [round_to(p[0], 2), round_to(p[1], 2), round_to(p[2], 2)];
    let pt_uvn = |su: f64, sv: f64, sn: f64| add(add(scale(u, su), scale(v, sv)), scale(n, sn));

    if slave_pts.is_empty() {
        return vec![
            [
                round2(sub(contact_center_mm, scale(u, 6.0))),
                round2(add(contact_center_mm, scale(u, 6.0))),
            ],
            [
                round2(sub(contact_center_mm, scale(v, 6.0))),
                round2(add(contact_center_mm, scale(v, 6.0))),
            ],
        ];
    }

    let mut min_u = f64::INFINITY;
    let mut max_u = f64::NEG_INFINITY;
    let mut min_v = f64::INFINITY;
    let mut max_v = f64::NEG_INFINITY;
    let mut sum_n = 0.0_f64;

    for &pt in slave_pts {
        let pu = dot(pt, u);
        let pv = dot(pt, v);
        let pn = dot(pt, n);
        min_u = min_u.min(pu);
        max_u = max_u.max(pu);
        min_v = min_v.min(pv);
        max_v = max_v.max(pv);
        sum_n += pn;
    }

    let mean_n = sum_n / (slave_pts.len() as f64);
    let span_u = max_u - min_u;
    let span_v = max_v - min_v;

    if span_u >= 2.0 && span_v >= 2.0 {
        let c00 = round2(pt_uvn(min_u, min_v, mean_n));
        let c10 = round2(pt_uvn(max_u, min_v, mean_n));
        let c11 = round2(pt_uvn(max_u, max_v, mean_n));
        let c01 = round2(pt_uvn(min_u, max_v, mean_n));
        vec![[c00, c10], [c10, c11], [c11, c01], [c01, c00]]
    } else if span_u >= 2.0 {
        let mid_v = 0.5 * (min_v + max_v);
        vec![[
            round2(pt_uvn(min_u, mid_v, mean_n)),
            round2(pt_uvn(max_u, mid_v, mean_n)),
        ]]
    } else if span_v >= 2.0 {
        let mid_u = 0.5 * (min_u + max_u);
        vec![[
            round2(pt_uvn(mid_u, min_v, mean_n)),
            round2(pt_uvn(mid_u, max_v, mean_n)),
        ]]
    } else {
        vec![
            [
                round2(sub(contact_center_mm, scale(u, 6.0))),
                round2(add(contact_center_mm, scale(u, 6.0))),
            ],
            [
                round2(sub(contact_center_mm, scale(v, 6.0))),
                round2(add(contact_center_mm, scale(v, 6.0))),
            ],
        ]
    }
}

#[allow(clippy::too_many_arguments)]
fn evaluate_joints_from_stress(
    ties: &[TiePair],
    parts: &[PartContext],
    stress_tensors: &HashMap<usize, [f64; 6]>,
    mesh: &TetMesh,
    origin_mm: [f64; 3],
    fixed_nodes: &[usize],
    part_max_disp: &[f64],
    part_max_disp_vec: &[[f64; 3]],
    max_disp: f64,
    max_disp_vec: [f64; 3],
    part_bbox_min: &[[f64; 3]],
    part_bbox_max: &[[f64; 3]],
) -> JointEvalResult {
    let mut min_joint_sf = f64::INFINITY;
    let mut warnings = Vec::new();
    let mut evaluated_any = false;
    let mut failed_entries: Vec<(usize, f64, JointFailureDetail)> = Vec::new();
    let mut strong_edges: Vec<(usize, usize)> = Vec::new();

    let mut fixed_parts = vec![false; parts.len()];
    for &nid in fixed_nodes {
        if let Some(&p_idx) = mesh.node_part_indices.get(&nid)
            && p_idx < fixed_parts.len()
        {
            fixed_parts[p_idx] = true;
        }
    }

    for (tie_idx, tie) in ties.iter().enumerate() {
        let n = normalize(tie.contact_normal).unwrap_or([0.0, 0.0, 1.0]);
        let mut sig_n_pos_sum = 0.0_f64;
        let mut tau_sum = 0.0_f64;
        let mut valid_count = 0usize;

        for &nid in &tie.slave_nodes {
            let Some(&st) = stress_tensors.get(&nid) else {
                continue;
            };
            let t = [
                st[0] * n[0] + st[3] * n[1] + st[5] * n[2],
                st[3] * n[0] + st[1] * n[1] + st[4] * n[2],
                st[5] * n[0] + st[4] * n[1] + st[2] * n[2],
            ];
            let sig_n = dot(t, n);
            let tau = norm(sub(t, scale(n, sig_n)));
            if sig_n > 0.0 {
                sig_n_pos_sum += sig_n;
            }
            tau_sum += tau;
            valid_count += 1;
        }
        if valid_count == 0 {
            continue;
        }
        evaluated_any = true;
        let eff_area = tie.area_mm2.max(10.0);
        let da = eff_area / (valid_count as f64);
        let f_pull_n = sig_n_pos_sum * da;
        let f_shear_n = tau_sum * da;

        let pa = &parts[tie.part_a_idx];
        let pb = &parts[tie.part_b_idx];
        let k_pts = tie.fastener_count.max(1) as f64;

        let utilization = match tie.mode {
            JointMode::Knockdown => {
                let pull_cap = 500.0 * k_pts;
                let shear_cap = 850.0 * k_pts;
                ((f_pull_n / pull_cap).powi(2) + (f_shear_n / shear_cap).powi(2)).sqrt()
            }
            JointMode::Bracket => {
                let pull_cap = 1200.0 * k_pts;
                let shear_cap = 2000.0 * k_pts;
                ((f_pull_n / pull_cap).powi(2) + (f_shear_n / shear_cap).powi(2)).sqrt()
            }
            JointMode::Bonded => {
                let min_strength = pa
                    .material
                    .bending_strength_mpa
                    .min(pb.material.bending_strength_mpa)
                    .max(1.0);
                let sig_cap = (min_strength * 0.60).clamp(4.0, 40.0);
                let tau_cap = sig_cap * 0.75;
                let mean_pull = f_pull_n / (eff_area * 0.5).max(10.0);
                let mean_shear = f_shear_n / eff_area;
                ((mean_pull / sig_cap).powi(2) + (mean_shear / tau_cap).powi(2)).sqrt()
            }
        };

        let joint_sf = (1.0 / utilization.max(1e-9)).min(999.0);
        min_joint_sf = min_joint_sf.min(joint_sf);

        if joint_sf < 1.0 {
            warnings.push(format!(
                "Sambungan '{}' ({} <-> {}) berisiko tercabut/lepas pada pengikat (SF sambungan {:.2}x < 1.0; tarik {:.0} N, geser {:.0} N). Tambah pengikat atau gunakan siku penyangga.",
                tie.joint_id, pa.name, pb.name, joint_sf, f_pull_n, f_shear_n
            ));

            let mut slave_pts: Vec<[f64; 3]> = tie
                .slave_nodes
                .iter()
                .filter_map(|nid| mesh.node_coords.get(nid).map(|&c| add(c, origin_mm)))
                .collect();
            let contact_center_mm = if !slave_pts.is_empty() {
                let c_sum = slave_pts.iter().copied().fold([0.0_f64; 3], add);
                scale(c_sum, 1.0 / slave_pts.len() as f64)
            } else {
                let mut mid = [0.0_f64; 3];
                for (ax, mid_ax) in mid.iter_mut().enumerate() {
                    let lo_a = part_bbox_min
                        .get(tie.part_a_idx)
                        .map_or(f64::INFINITY, |b| b[ax]);
                    let hi_a = part_bbox_max
                        .get(tie.part_a_idx)
                        .map_or(f64::NEG_INFINITY, |b| b[ax]);
                    let lo_b = part_bbox_min
                        .get(tie.part_b_idx)
                        .map_or(f64::INFINITY, |b| b[ax]);
                    let hi_b = part_bbox_max
                        .get(tie.part_b_idx)
                        .map_or(f64::NEG_INFINITY, |b| b[ax]);
                    let ov_lo = lo_a.max(lo_b);
                    let ov_hi = hi_a.min(hi_b);
                    if ov_lo.is_finite() && ov_hi.is_finite() {
                        *mid_ax = 0.5 * (ov_lo + ov_hi);
                    }
                }
                slave_pts.push(mid);
                mid
            };

            let a_fixed = fixed_parts.get(tie.part_a_idx).copied().unwrap_or(false);
            let b_fixed = fixed_parts.get(tie.part_b_idx).copied().unwrap_or(false);
            let (detached_part_index, retaining_part_index) = if a_fixed && !b_fixed {
                (tie.part_b_idx, tie.part_a_idx)
            } else if !a_fixed && b_fixed {
                (tie.part_a_idx, tie.part_b_idx)
            } else {
                let disp_a = part_max_disp.get(tie.part_a_idx).copied().unwrap_or(0.0);
                let disp_b = part_max_disp.get(tie.part_b_idx).copied().unwrap_or(0.0);
                if disp_a > disp_b + 1e-9 {
                    (tie.part_a_idx, tie.part_b_idx)
                } else {
                    (tie.part_b_idx, tie.part_a_idx)
                }
            };

            let det_disp = part_max_disp.get(detached_part_index).copied().unwrap_or(0.0);
            let det_vec = part_max_disp_vec
                .get(detached_part_index)
                .copied()
                .unwrap_or([0.0, 0.0, 0.0]);
            let separation_dir = if det_disp > 1e-9 {
                normalize(det_vec)
            } else {
                None
            }
            .or_else(|| {
                if max_disp > 1e-9 {
                    normalize(max_disp_vec)
                } else {
                    None
                }
            })
            .unwrap_or([0.0, 0.0, -1.0]);

            let mut oriented_normal = n;
            let mut oriented = false;
            if let (Some(rmin), Some(rmax), Some(dmin), Some(dmax)) = (
                part_bbox_min.get(retaining_part_index).copied(),
                part_bbox_max.get(retaining_part_index).copied(),
                part_bbox_min.get(detached_part_index).copied(),
                part_bbox_max.get(detached_part_index).copied(),
            ) && rmin.iter().all(|v| v.is_finite())
                && rmax.iter().all(|v| v.is_finite())
                && dmin.iter().all(|v| v.is_finite())
                && dmax.iter().all(|v| v.is_finite())
            {
                let c_ret = scale(add(rmin, rmax), 0.5);
                let c_det = scale(add(dmin, dmax), 0.5);
                let delta = sub(c_det, c_ret);
                let dlen = norm(delta);
                if dlen > 1e-6 {
                    let proj = dot(oriented_normal, delta);
                    if proj.abs() > 1e-3 * dlen {
                        if proj < 0.0 {
                            oriented_normal = scale(oriented_normal, -1.0);
                        }
                        oriented = true;
                    }
                }
            }
            if !oriented && dot(oriented_normal, separation_dir) < -1e-6 {
                oriented_normal = scale(oriented_normal, -1.0);
            }

            let fastener_points_mm =
                sample_fastener_points(&slave_pts, contact_center_mm, tie.mode, tie.fastener_count);
            let contact_outline_segments_mm =
                build_contact_outline_segments(&slave_pts, oriented_normal, contact_center_mm);

            let detail = JointFailureDetail {
                joint_id: tie.joint_id.clone(),
                part_a_index: tie.part_a_idx,
                part_b_index: tie.part_b_idx,
                detached_part_index,
                joint_sf: round_to(joint_sf, 3),
                pull_force_n: round_to(f_pull_n, 2),
                shear_force_n: round_to(f_shear_n, 2),
                contact_center_mm: [
                    round_to(contact_center_mm[0], 3),
                    round_to(contact_center_mm[1], 3),
                    round_to(contact_center_mm[2], 3),
                ],
                contact_normal: [
                    round_to(oriented_normal[0], 4),
                    round_to(oriented_normal[1], 4),
                    round_to(oriented_normal[2], 4),
                ],
                separation_dir: [
                    round_to(separation_dir[0], 4),
                    round_to(separation_dir[1], 4),
                    round_to(separation_dir[2], 4),
                ],
                is_fully_detached: false,
                fastener_points_mm,
                contact_outline_segments_mm,
            };
            failed_entries.push((tie_idx, joint_sf, detail));
        } else {
            strong_edges.push((tie.part_a_idx, tie.part_b_idx));
            if joint_sf < 1.5 {
                warnings.push(format!(
                    "Cadangan kekuatan sambungan '{}' ({} <-> {}) tipis (SF sambungan {:.2}x; tarik {:.0} N, geser {:.0} N).",
                    tie.joint_id, pa.name, pb.name, joint_sf, f_pull_n, f_shear_n
                ));
            }
        }
    }

    if !failed_entries.is_empty() {
        let reachable = compute_reachable_from_fixed(
            parts.len(),
            &fixed_parts,
            &strong_edges,
            ties,
            part_max_disp,
        );
        for (_, _, detail) in &mut failed_entries {
            detail.is_fully_detached = !reachable
                .get(detail.detached_part_index)
                .copied()
                .unwrap_or(false);
        }
    }

    failed_entries.sort_by(|a, b| a.1.total_cmp(&b.1).then_with(|| a.0.cmp(&b.0)));
    let failed_joints = failed_entries.into_iter().map(|(_, _, d)| d).collect();

    JointEvalResult {
        min_joint_sf: if evaluated_any && min_joint_sf.is_finite() {
            Some(min_joint_sf)
        } else {
            None
        },
        warnings,
        failed_joints,
    }
}

fn round_to(v: f64, decimals: i32) -> f64 {
    let factor = 10_f64.powi(decimals);
    (v * factor).round() / factor
}

fn pick_crack_direction_for_triangle(
    pa: [f64; 3],
    pb: [f64; 3],
    pc: [f64; 3],
    tri_normal: [f64; 3],
    corner_nids: [usize; 3],
    corner_vm: [f64; 3],
    principals: &HashMap<usize, [(f64, [f64; 3]); 3]>,
) -> Option<[f64; 3]> {
    let mut best_corner = 0usize;
    if corner_vm[1] > corner_vm[best_corner] {
        best_corner = 1;
    }
    if corner_vm[2] > corner_vm[best_corner] {
        best_corner = 2;
    }

    let mut e1_weighted = [0.0_f64; 3];
    let mut ref_dir: Option<[f64; 3]> = None;
    let mut max_sigma1 = f64::NEG_INFINITY;

    for (k, &nid) in corner_nids.iter().enumerate() {
        if let Some(p_list) = principals.get(&nid) {
            let (sig1, dir1) = p_list[0];
            max_sigma1 = max_sigma1.max(sig1);
            let w = corner_vm[k].max(1e-6);
            let aligned = if let Some(rd) = ref_dir {
                if dot(dir1, rd) < 0.0 {
                    scale(dir1, -w)
                } else {
                    scale(dir1, w)
                }
            } else {
                ref_dir = Some(dir1);
                scale(dir1, w)
            };
            e1_weighted = add(e1_weighted, aligned);
        }
    }

    let proj_e1 = sub(
        e1_weighted,
        scale(tri_normal, dot(e1_weighted, tri_normal)),
    );
    let in_plane_principal = if max_sigma1 > 0.0
        && let Some(p_dir) = normalize(proj_e1)
        && norm(proj_e1) >= 1e-3 * norm(e1_weighted).max(1e-6)
    {
        Some(p_dir)
    } else if let Some(p_list) = principals.get(&corner_nids[best_corner]) {
        // Fallback when sigma_1 is compressive or purely normal to the face:
        // choose the principal axis with strongest in-plane magnitude.
        let mut best_dir = None;
        let mut best_score = 0.0_f64;
        for &(sig, dir) in p_list {
            let proj = sub(dir, scale(tri_normal, dot(dir, tri_normal)));
            let plen = norm(proj);
            let score = sig.abs() * plen;
            if plen > 1e-3 && score >= best_score {
                best_score = score;
                best_dir = normalize(proj);
            }
        }
        best_dir
    } else {
        None
    };

    if let Some(p_dir) = in_plane_principal
        && let Some(crack_dir) = normalize(cross(tri_normal, p_dir))
    {
        return Some(crack_dir);
    }

    normalize(sub(pb, pa)).or_else(|| normalize(sub(pc, pa)))
}

struct FractureGeometry {
    style: &'static str,
    origin: [f64; 3],
    plane_normal: [f64; 3],
    hinge_axis: [f64; 3],
    disp_dir: [f64; 3],
    pivot_neg: Option<[f64; 3]>,
    pivot_pos: Option<[f64; 3]>,
}

fn canonical_unit(v: [f64; 3]) -> [f64; 3] {
    let mut best_ax = 0usize;
    if v[1].abs() > v[best_ax].abs() {
        best_ax = 1;
    }
    if v[2].abs() > v[best_ax].abs() {
        best_ax = 2;
    }
    if v[best_ax] < 0.0 {
        [-v[0], -v[1], -v[2]]
    } else {
        v
    }
}

#[allow(clippy::too_many_arguments)]
fn compute_fracture_geometry(
    critical_part_idx: usize,
    min_sf: f64,
    part_max_disp_pos: [f64; 3],
    part_max_disp_vec: [f64; 3],
    part_max_stress_pos: [f64; 3],
    part_bbox_min: [f64; 3],
    part_bbox_max: [f64; 3],
    vertices_undeformed_mm: &[[f64; 3]],
    vertex_part_indices: &[usize],
    surf_vertex_nids: &[usize],
    triangles: &[[usize; 3]],
    tri_part_indices: &[usize],
    principals: &HashMap<usize, [(f64, [f64; 3]); 3]>,
    failure_candidates: &[(usize, f64)],
    mesh: &TetMesh,
    origin_mm: [f64; 3],
    fixed_nodes: &[usize],
    ties: &[TiePair],
) -> FractureGeometry {
    let disp_dir = normalize(part_max_disp_vec).unwrap_or([0.0, 0.0, -1.0]);
    let part_span = (0..3)
        .map(|ax| (part_bbox_max[ax] - part_bbox_min[ax]).max(0.0))
        .fold(1.0_f64, f64::max);

    let mut part_vert_indices: Vec<usize> = vertex_part_indices
        .iter()
        .enumerate()
        .filter_map(|(vi, &pi)| if pi == critical_part_idx { Some(vi) } else { None })
        .collect();
    if part_vert_indices.is_empty() {
        part_vert_indices = (0..vertices_undeformed_mm.len()).collect();
    }

    let mut min_d = f64::INFINITY;
    let mut max_d = f64::NEG_INFINITY;
    for &vi in &part_vert_indices {
        let d_val = dot(vertices_undeformed_mm[vi], disp_dir);
        min_d = min_d.min(d_val);
        max_d = max_d.max(d_val);
    }
    let part_mid_d = if min_d.is_finite() && max_d.is_finite() {
        0.5 * (min_d + max_d)
    } else {
        dot(part_max_disp_pos, disp_dir)
    };

    // Gather structural anchors supporting the critical part: fixed nodes first, then assembly tie contacts.
    let mut anchor_pts = Vec::new();
    for &nid in fixed_nodes {
        let n_part = mesh.node_part_indices.get(&nid).copied().unwrap_or(0);
        if n_part == critical_part_idx
            && let Some(&c) = mesh.node_coords.get(&nid)
        {
            anchor_pts.push(add(c, origin_mm));
        }
    }
    if anchor_pts.is_empty() {
        for tie in ties {
            if tie.part_a_idx == critical_part_idx || tie.part_b_idx == critical_part_idx {
                for &nid in &tie.slave_nodes {
                    if let Some(&c) = mesh.node_coords.get(&nid) {
                        anchor_pts.push(add(c, origin_mm));
                    }
                }
            }
        }
    }
    if anchor_pts.is_empty() {
        for &nid in fixed_nodes {
            if let Some(&c) = mesh.node_coords.get(&nid) {
                anchor_pts.push(add(c, origin_mm));
            }
        }
    }

    // Dominant principal tensile stress axis near maximum deflection on the critical part.
    let r_search = (part_span * 0.18).max(40.0);
    let r_sq = r_search * r_search;
    let mut tensile_samples: Vec<(f64, [f64; 3])> = Vec::new();
    for &vi in &part_vert_indices {
        let pos = vertices_undeformed_mm[vi];
        let diff = sub(pos, part_max_disp_pos);
        if dot(diff, diff) <= r_sq
            && let Some(p_list) = principals.get(&surf_vertex_nids[vi])
        {
            let (sig1, dir1) = p_list[0];
            if sig1 > 0.0 {
                let proj = sub(dir1, scale(disp_dir, dot(dir1, disp_dir)));
                let plen = norm(proj);
                if plen > 0.25
                    && let Some(proj_u) = normalize(proj)
                {
                    tensile_samples.push((sig1 * plen, proj_u));
                }
            }
        }
    }
    tensile_samples.sort_by(|a, b| b.0.total_cmp(&a.0));

    let mut e_sum = [0.0_f64; 3];
    let mut e_ref: Option<[f64; 3]> = None;
    for &(score, dir_u) in tensile_samples.iter().take(12) {
        let w = score * score;
        let aligned = if let Some(rd) = e_ref {
            if dot(dir_u, rd) < 0.0 {
                scale(dir_u, -w)
            } else {
                scale(dir_u, w)
            }
        } else {
            e_ref = Some(dir_u);
            scale(dir_u, w)
        };
        e_sum = add(e_sum, aligned);
    }

    let n_principal = normalize(e_sum).unwrap_or_else(|| {
        let mut best_axis = [1.0, 0.0, 0.0];
        let mut best_span = f64::INFINITY;
        for cand in [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]] {
            let proj = sub(cand, scale(disp_dir, dot(cand, disp_dir)));
            if let Some(u) = normalize(proj) {
                let mut mn = f64::INFINITY;
                let mut mx = f64::NEG_INFINITY;
                for &vi in &part_vert_indices {
                    let p = dot(vertices_undeformed_mm[vi], u);
                    mn = mn.min(p);
                    mx = mx.max(p);
                }
                let sp = mx - mn;
                if sp > 1e-3 && sp < best_span {
                    best_span = sp;
                    best_axis = u;
                }
            }
        }
        best_axis
    });

    let check_straddle = |u_raw: [f64; 3]| -> Option<([f64; 3], f64, f64)> {
        if anchor_pts.len() < 2 {
            return None;
        }
        let u = canonical_unit(normalize(sub(u_raw, scale(disp_dir, dot(u_raw, disp_dir))))?);
        let v = normalize(cross(disp_dir, u))?;

        let mut p_min_u = f64::INFINITY;
        let mut p_max_u = f64::NEG_INFINITY;
        let mut p_min_v = f64::INFINITY;
        let mut p_max_v = f64::NEG_INFINITY;
        for &vi in &part_vert_indices {
            let pt = vertices_undeformed_mm[vi];
            let pu = dot(pt, u);
            let pv = dot(pt, v);
            p_min_u = p_min_u.min(pu);
            p_max_u = p_max_u.max(pu);
            p_min_v = p_min_v.min(pv);
            p_max_v = p_max_v.max(pv);
        }
        let span_u = p_max_u - p_min_u;
        let span_v = p_max_v - p_min_v;
        if span_u <= 1e-3 || span_v <= 1e-3 {
            return None;
        }

        let mut a_min_u = f64::INFINITY;
        let mut a_max_u = f64::NEG_INFINITY;
        let mut a_min_v = f64::INFINITY;
        let mut a_max_v = f64::NEG_INFINITY;
        for &pt in &anchor_pts {
            let au = dot(pt, u);
            let av = dot(pt, v);
            a_min_u = a_min_u.min(au);
            a_max_u = a_max_u.max(au);
            a_min_v = a_min_v.min(av);
            a_max_v = a_max_v.max(av);
        }

        let disp_u = dot(part_max_disp_pos, u);
        let disp_v = dot(part_max_disp_pos, v);
        let straddles_u = a_min_u < disp_u - 0.08 * span_u && a_max_u > disp_u + 0.08 * span_u;
        let within_v = disp_v >= a_min_v - 0.15 * span_v && disp_v <= a_max_v + 0.15 * span_v;
        if straddles_u && within_v {
            Some((u, a_min_u, a_max_u))
        } else {
            None
        }
    };

    let ortho_fallback = cross(disp_dir, n_principal);
    if let Some((u, a_min_u, a_max_u)) =
        check_straddle(n_principal).or_else(|| check_straddle(ortho_fallback))
    {
        let origin = add(
            part_max_disp_pos,
            scale(disp_dir, part_mid_d - dot(part_max_disp_pos, disp_dir)),
        );
        let origin_u = dot(origin, u);
        let pivot_neg = add(origin, scale(u, a_min_u - origin_u));
        let pivot_pos = add(origin, scale(u, a_max_u - origin_u));
        let hinge_axis = normalize(cross(u, disp_dir))
            .or_else(|| normalize(cross(u, [0.0, 0.0, 1.0])))
            .unwrap_or([0.0, 1.0, 0.0]);
        return FractureGeometry {
            style: "center_vfold",
            origin,
            plane_normal: u,
            hinge_axis,
            disp_dir,
            pivot_neg: Some(pivot_neg),
            pivot_pos: Some(pivot_pos),
        };
    }

    // Cantilever / unstraddled overhang snap: fracture across the stress peak toward free tip.
    let mut ranked: Vec<(usize, f64)> = failure_candidates
        .iter()
        .copied()
        .filter(|&(ti, _)| tri_part_indices[ti] == critical_part_idx)
        .collect();
    if ranked.is_empty() {
        ranked = failure_candidates.to_vec();
    }
    ranked.sort_by(|a, b| a.1.total_cmp(&b.1).then_with(|| a.0.cmp(&b.0)));

    let sf_cutoff = (min_sf * 1.25 + 0.05).max(0.05);
    let mut sum_pos = [0.0_f64; 3];
    let mut sum_w = 0.0_f64;
    for &(ti, local_sf) in ranked.iter().take(24) {
        if local_sf > sf_cutoff && sum_w > 0.0 {
            break;
        }
        let [a, b, c] = triangles[ti];
        let pa = vertices_undeformed_mm[a];
        let pb = vertices_undeformed_mm[b];
        let pc = vertices_undeformed_mm[c];
        let cent = [
            (pa[0] + pb[0] + pc[0]) / 3.0,
            (pa[1] + pb[1] + pc[1]) / 3.0,
            (pa[2] + pb[2] + pc[2]) / 3.0,
        ];
        let w = (1.0 / local_sf.max(0.001)).powi(2);
        sum_pos[0] += cent[0] * w;
        sum_pos[1] += cent[1] * w;
        sum_pos[2] += cent[2] * w;
        sum_w += w;
    }
    let origin = if sum_w > 0.0 {
        [sum_pos[0] / sum_w, sum_pos[1] / sum_w, sum_pos[2] / sum_w]
    } else {
        part_max_stress_pos
    };

    let anchor_centroid = if !anchor_pts.is_empty() {
        let mut ac = [0.0_f64; 3];
        for pt in &anchor_pts {
            ac = add(ac, *pt);
        }
        scale(ac, 1.0 / anchor_pts.len() as f64)
    } else {
        origin
    };

    let span_vec = {
        let sv = sub(part_max_disp_pos, anchor_centroid);
        if norm(sv) > 1.0 {
            sv
        } else {
            sub(part_max_disp_pos, origin)
        }
    };
    let ortho_span = sub(span_vec, scale(disp_dir, dot(span_vec, disp_dir)));
    let plane_normal = normalize(ortho_span)
        .or_else(|| normalize(span_vec))
        .unwrap_or([1.0, 0.0, 0.0]);
    let hinge_axis = normalize(cross(plane_normal, disp_dir))
        .or_else(|| normalize(cross(plane_normal, [0.0, 0.0, 1.0])))
        .unwrap_or([0.0, 1.0, 0.0]);

    FractureGeometry {
        style: "cantilever_snap",
        origin,
        plane_normal,
        hinge_axis,
        disp_dir,
        pivot_neg: None,
        pivot_pos: None,
    }
}

#[allow(clippy::too_many_arguments)]
fn build_crack_segments(
    failure_candidates: &[(usize, f64)],
    triangles: &[[usize; 3]],
    tri_part_indices: &[usize],
    tri_corner_nids: &[[usize; 3]],
    vertices_undeformed_mm: &[[f64; 3]],
    surf_displacements: &[[f64; 3]],
    v_vm: &[f64],
    principals: &HashMap<usize, [(f64, [f64; 3]); 3]>,
    fracture_geom: Option<&FractureGeometry>,
    critical_part_idx: usize,
    fixed_set: &BTreeSet<usize>,
    part_span: f64,
) -> Vec<CrackSegment> {
    if failure_candidates.is_empty() {
        return Vec::new();
    }

    let mut ordered = failure_candidates.to_vec();
    ordered.sort_by(|a, b| a.1.total_cmp(&b.1).then_with(|| a.0.cmp(&b.0)));

    let mut selected: Vec<(usize, f64)> = Vec::with_capacity(ordered.len().min(MAX_CRACK_SEGMENTS));
    let mut used_tris = HashSet::new();

    if let Some(fg) = fracture_geom
        && fg.style == "center_vfold"
    {
        let band = (part_span * 0.12).max(25.0);
        let mut valley_candidates: Vec<(f64, usize, f64)> = Vec::new();
        for &(ti, local_sf) in &ordered {
            if tri_part_indices[ti] != critical_part_idx {
                continue;
            }
            let nids = tri_corner_nids[ti];
            if nids.iter().any(|nid| fixed_set.contains(nid)) {
                continue;
            }
            let [a, b, c] = triangles[ti];
            let pa = vertices_undeformed_mm[a];
            let pb = vertices_undeformed_mm[b];
            let pc = vertices_undeformed_mm[c];
            let cent = [
                (pa[0] + pb[0] + pc[0]) / 3.0,
                (pa[1] + pb[1] + pc[1]) / 3.0,
                (pa[2] + pb[2] + pc[2]) / 3.0,
            ];
            let d_plane = dot(sub(cent, fg.origin), fg.plane_normal).abs();
            let score = (d_plane / band) + local_sf * 0.5;
            valley_candidates.push((score, ti, local_sf));
        }
        valley_candidates.sort_by(|a, b| a.0.total_cmp(&b.0).then_with(|| a.1.cmp(&b.1)));
        for &(_, ti, local_sf) in valley_candidates.iter().take(MAX_CRACK_SEGMENTS / 2) {
            if used_tris.insert(ti) {
                selected.push((ti, local_sf));
            }
        }
    }

    for &(ti, local_sf) in &ordered {
        if selected.len() >= MAX_CRACK_SEGMENTS {
            break;
        }
        if used_tris.insert(ti) {
            selected.push((ti, local_sf));
        }
    }

    let mut segments = Vec::with_capacity(selected.len());
    for &(ti, local_sf) in &selected {
        let [a, b, c] = triangles[ti];
        let pa = vertices_undeformed_mm[a];
        let pb = vertices_undeformed_mm[b];
        let pc = vertices_undeformed_mm[c];
        let Some(tri_normal) = normalize(cross(sub(pb, pa), sub(pc, pa))) else {
            continue;
        };
        let corner_vm = [v_vm[a], v_vm[b], v_vm[c]];
        let Some(crack_dir) = pick_crack_direction_for_triangle(
            pa,
            pb,
            pc,
            tri_normal,
            tri_corner_nids[ti],
            corner_vm,
            principals,
        ) else {
            continue;
        };
        let Some((start_mm, end_mm)) =
            compute_triangle_crack_chord(pa, pb, pc, tri_normal, crack_dir)
        else {
            continue;
        };

        let wa = barycentric_coords_3d(start_mm, pa, pb, pc);
        let wb = barycentric_coords_3d(end_mm, pa, pb, pc);
        let ua = surf_displacements[a];
        let ub = surf_displacements[b];
        let uc = surf_displacements[c];

        let interp_disp = |w: [f64; 3]| -> [f64; 3] {
            [
                round_to(w[0] * ua[0] + w[1] * ub[0] + w[2] * uc[0], 5),
                round_to(w[0] * ua[1] + w[1] * ub[1] + w[2] * uc[1], 5),
                round_to(w[0] * ua[2] + w[1] * ub[2] + w[2] * uc[2], 5),
            ]
        };

        segments.push(CrackSegment {
            start_mm: [
                round_to(start_mm[0], 3),
                round_to(start_mm[1], 3),
                round_to(start_mm[2], 3),
            ],
            end_mm: [
                round_to(end_mm[0], 3),
                round_to(end_mm[1], 3),
                round_to(end_mm[2], 3),
            ],
            start_disp_mm: interp_disp(wa),
            end_disp_mm: interp_disp(wb),
            threshold_load_ratio: round_to(local_sf.clamp(0.001, 0.999), 4),
            part_index: tri_part_indices[ti],
        });
    }

    segments
}

pub fn run_calculix(
    config: &CalculixRunConfig<'_>,
    input: &AnalyzeStressInput,
    solid: &ValidatedSolid,
    mesh: &TetMesh,
) -> Result<AnalysisResult, JobError> {
    let part_name = input
        .geometry
        .part_name
        .clone()
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| "Komponen Utama".to_string());
    let parts = vec![PartContext {
        id: "part_0".to_string(),
        name: part_name,
        material: input.material.clone(),
    }];
    let empty_map = HashMap::new();
    run_calculix_core(
        config,
        input,
        solid.origin_mm,
        solid.size_mm,
        &parts,
        &empty_map,
        None,
        mesh,
    )
}

pub fn run_calculix_assembly(
    config: &CalculixRunConfig<'_>,
    input: &AnalyzeStressInput,
    assembly: &PreparedAssembly,
    mesh: &TetMesh,
) -> Result<AnalysisResult, JobError> {
    let mut bmin = [f64::INFINITY; 3];
    let mut bmax = [f64::NEG_INFINITY; 3];
    for part in &assembly.parts {
        for &v in &part.solid.shifted_vertices_mm {
            for ax in 0..3 {
                bmin[ax] = bmin[ax].min(v[ax]);
                bmax[ax] = bmax[ax].max(v[ax]);
            }
        }
    }
    let global_size = [bmax[0] - bmin[0], bmax[1] - bmin[1], bmax[2] - bmin[2]];
    let parts: Vec<PartContext> = assembly
        .parts
        .iter()
        .map(|p| PartContext {
            id: p.id.clone(),
            name: p.name.clone(),
            material: p.material.clone(),
        })
        .collect();

    run_calculix_core(
        config,
        input,
        assembly.assembly_origin_mm,
        global_size,
        &parts,
        &assembly.part_index_by_id,
        Some(assembly),
        mesh,
    )
}

#[allow(clippy::too_many_arguments)]
fn run_calculix_core(
    config: &CalculixRunConfig<'_>,
    input: &AnalyzeStressInput,
    origin_mm: [f64; 3],
    global_size_mm: [f64; 3],
    parts: &[PartContext],
    part_index_by_id: &HashMap<String, usize>,
    assembly: Option<&PreparedAssembly>,
    mesh: &TetMesh,
) -> Result<AnalysisResult, JobError> {
    let BoundarySets {
        fixed_nodes,
        fixed_set,
        nodal_loads,
        applied_force,
        direct_fixed_load,
        free_nodal_load_mag,
        direct_fixed_load_mag,
    } = build_boundary_sets(input, origin_mm, part_index_by_id, mesh)?;

    let (ties, mut joint_warnings) = if let Some(asm) = assembly {
        build_tie_pairs(asm, mesh, &input.joints, &fixed_nodes)?
    } else {
        (Vec::new(), Vec::new())
    };

    let part_orthos: Vec<Option<PartOrthotropic>> = parts
        .iter()
        .enumerate()
        .map(|(idx, part)| resolve_part_orthotropic(part, idx, mesh))
        .collect();

    let gravity_force = if input.gravity.enabled {
        let mut part_vol_mm3 = vec![0.0_f64; parts.len()];
        for ((_, c), &ep) in mesh.tets.iter().zip(mesh.elem_part_indices.iter()) {
            let p_idx = ep.min(parts.len() - 1);
            if let (Some(&p0), Some(&p1), Some(&p2), Some(&p3)) = (
                mesh.node_coords.get(&c[0]),
                mesh.node_coords.get(&c[1]),
                mesh.node_coords.get(&c[2]),
                mesh.node_coords.get(&c[3]),
            ) {
                let vol = dot(sub(p1, p0), cross(sub(p2, p0), sub(p3, p0))).abs() / 6.0;
                part_vol_mm3[p_idx] += vol;
            }
        }
        let mut total_weight_n = 0.0_f64;
        for (p_idx, part) in parts.iter().enumerate() {
            if let Some(rho) = part.material.density_kg_m3
                && rho > 0.0
            {
                total_weight_n += part_vol_mm3[p_idx] * (rho * 1e-12) * input.gravity.magnitude_mm_s2;
            }
        }
        let g_unit = normalize(input.gravity.direction_vector).unwrap_or([0.0, 0.0, -1.0]);
        scale(g_unit, total_weight_n)
    } else {
        [0.0_f64; 3]
    };

    let total_applied_force = add(applied_force, gravity_force);
    let applied_mag = norm(total_applied_force);
    let denom = if applied_mag > 1e-6 {
        applied_mag
    } else {
        (free_nodal_load_mag + direct_fixed_load_mag).max(1e-9)
    };

    let threads = std::env::var("BIMA_CCX_THREADS")
        .ok()
        .and_then(|s| s.trim().parse::<usize>().ok())
        .filter(|&n| (1..=8).contains(&n))
        .unwrap_or(1)
        .to_string();

    let run_ccx_attempt = |job_stem: &str,
                           solver_override: Option<&str>,
                           omp_threads: &str|
     -> Result<(FrdFields, [f64; 3], [f64; 3], f64, bool), JobError> {
        let inp_path = config.workdir.join(format!("{job_stem}.inp"));
        write_inp(
            input,
            parts,
            &part_orthos,
            mesh,
            &fixed_nodes,
            &nodal_loads,
            &ties,
            assembly.is_some(),
            solver_override,
            None,
            &inp_path,
        )?;

        let out = run_with_timeout(
            config.ccx_exe,
            &["-i", job_stem],
            config.workdir,
            &[
                ("OMP_NUM_THREADS", omp_threads),
                ("OPENBLAS_NUM_THREADS", "1"),
                ("PASTIX_MIXED_PRECISION", "0"),
            ],
            config.timeout,
        )?;

        let frd_path = config.workdir.join(format!("{job_stem}.frd"));
        let dat_path = config.workdir.join(format!("{job_stem}.dat"));
        if !out.success || !frd_path.is_file() || !dat_path.is_file() {
            return Err(JobError {
                code: "ERR_SOLVER_FAILED",
                message: format!(
                    "CalculiX gagal menyelesaikan hitungan statis. {}",
                    out.stderr
                        .lines()
                        .chain(out.stdout.lines())
                        .rfind(|l| !l.trim().is_empty())
                        .unwrap_or("")
                )
                .trim()
                .to_string(),
            });
        }

        let frd = parse_frd(&frd_path)?;
        let (reaction_force, reaction_moment_nm, fixed_centroid) =
            parse_dat_reactions(&dat_path, mesh, &fixed_nodes)?;

        let mut direct_rm_nmm = [0.0_f64; 3];
        for (&nid, &f) in &nodal_loads {
            if fixed_set.contains(&nid)
                && let Some(&pos) = mesh.node_coords.get(&nid)
            {
                let r = sub(pos, fixed_centroid);
                let m = cross(r, scale(f, -1.0));
                direct_rm_nmm = add(direct_rm_nmm, m);
            }
        }
        let total_reaction_force = sub(reaction_force, direct_fixed_load);
        let total_reaction_moment_nm = [
            reaction_moment_nm[0] + direct_rm_nmm[0] / 1000.0,
            reaction_moment_nm[1] + direct_rm_nmm[1] / 1000.0,
            reaction_moment_nm[2] + direct_rm_nmm[2] / 1000.0,
        ];

        let imbalance = norm(add(total_applied_force, total_reaction_force));
        let force_err_pct = (imbalance / denom) * 100.0;
        let eq_valid = if input.gravity.enabled {
            force_err_pct < 5.0
        } else {
            force_err_pct < 1.0
        };
        Ok((
            frd,
            total_reaction_force,
            total_reaction_moment_nm,
            force_err_pct,
            eq_valid,
        ))
    };

    let (
        FrdFields {
            displacements,
            von_mises,
            principals,
            stress_tensors,
        },
        total_reaction_force,
        total_reaction_moment_nm,
        force_err_pct,
        eq_valid,
        used_solver_override,
    ) = match run_ccx_attempt("job", None, threads.as_str()) {
        Ok(res) if res.4 => (res.0, res.1, res.2, res.3, res.4, None),
        first_res => match run_ccx_attempt("job_spooles", Some("SPOOLES"), "1") {
            Ok(res2) if res2.4 => (res2.0, res2.1, res2.2, res2.3, res2.4, Some("SPOOLES")),
            Ok(res2) => (res2.0, res2.1, res2.2, res2.3, res2.4, Some("SPOOLES")),
            Err(err2) => match first_res {
                Ok(res1) => (res1.0, res1.1, res1.2, res1.3, res1.4, None),
                Err(err1) => {
                    let _ = err2;
                    return Err(err1);
                }
            },
        },
    };

    if !eq_valid {
        return Err(JobError {
            code: "ERR_EQUILIBRIUM_MISMATCH",
            message: format!(
                "Hasil hitung tidak setimbang (selisih reaksi {:.2}%). Periksa tumpuan dan beban.",
                force_err_pct
            ),
        });
    }

    let mut node_to_surf_idx: HashMap<usize, usize> = HashMap::new();
    let mut vertices_undeformed_mm = Vec::new();
    let mut surf_displacements = Vec::new();
    let mut vertex_part_indices = Vec::new();
    let mut surf_vertex_nids = Vec::new();
    let mut v_vm = Vec::new();
    let mut v_disp = Vec::new();
    let mut v_sf = Vec::new();
    let mut triangles = Vec::with_capacity(mesh.surface_tris6.len());
    let mut tri_part_indices = Vec::with_capacity(mesh.surface_tris6.len());
    let mut tri_corner_nids = Vec::with_capacity(mesh.surface_tris6.len());

    let mut part_max_vm = vec![0.0_f64; parts.len()];
    let mut part_min_sf = vec![f64::INFINITY; parts.len()];
    let mut part_max_disp = vec![0.0_f64; parts.len()];
    let mut part_max_disp_pos = vec![[0.0_f64; 3]; parts.len()];
    let mut part_max_disp_vec = vec![[0.0_f64, 0.0, -1.0]; parts.len()];
    let mut part_max_stress_pos = vec![[0.0_f64; 3]; parts.len()];
    let mut part_bbox_min = vec![[f64::INFINITY; 3]; parts.len()];
    let mut part_bbox_max = vec![[f64::NEG_INFINITY; 3]; parts.len()];

    let mut max_vm = 0.0_f64;
    let mut min_vm = f64::INFINITY;
    let mut max_disp = 0.0_f64;
    let mut min_uz = 0.0_f64;
    let mut max_stress_pos = [0.0_f64; 3];
    let mut min_stress_pos = [0.0_f64; 3];
    let mut max_disp_pos = [0.0_f64; 3];
    let mut max_disp_vec = [0.0_f64, 0.0, -1.0];

    for tri in &mesh.surface_tris6 {
        let p_idx = tri.part_index.min(parts.len() - 1);
        let mut idx_tri = [0usize; 3];
        for (k, &nid) in tri.corners.iter().enumerate() {
            let sidx = match node_to_surf_idx.get(&nid) {
                Some(&existing) => existing,
                None => {
                    let pos_shifted = mesh.node_coords.get(&nid).copied().unwrap_or([0.0; 3]);
                    let pos_world = add(pos_shifted, origin_mm);
                    let u = displacements.get(&nid).copied().unwrap_or([0.0; 3]);
                    let vm = von_mises.get(&nid).copied().unwrap_or(0.0);
                    let umag = norm(u);
                    let sf = material_point_sf(
                        &parts[p_idx].material,
                        part_orthos[p_idx],
                        vm,
                        stress_tensors.get(&nid).copied(),
                        principals.get(&nid),
                    );
                    part_min_sf[p_idx] = part_min_sf[p_idx].min(sf);

                    if vm >= max_vm {
                        max_vm = vm;
                        max_stress_pos = pos_world;
                    }
                    if vm <= min_vm {
                        min_vm = vm;
                        min_stress_pos = pos_world;
                    }
                    if umag >= max_disp {
                        max_disp = umag;
                        max_disp_pos = pos_world;
                        if umag > 1e-9 {
                            max_disp_vec = u;
                        }
                    }
                    if u[2] < min_uz {
                        min_uz = u[2];
                    }

                    if vm >= part_max_vm[p_idx] {
                        part_max_vm[p_idx] = vm;
                        part_max_stress_pos[p_idx] = pos_world;
                    }
                    if umag >= part_max_disp[p_idx] {
                        part_max_disp[p_idx] = umag;
                        part_max_disp_pos[p_idx] = pos_world;
                        if umag > 1e-9 {
                            part_max_disp_vec[p_idx] = u;
                        }
                    }
                    for ax in 0..3 {
                        part_bbox_min[p_idx][ax] = part_bbox_min[p_idx][ax].min(pos_world[ax]);
                        part_bbox_max[p_idx][ax] = part_bbox_max[p_idx][ax].max(pos_world[ax]);
                    }

                    let new_idx = vertices_undeformed_mm.len();
                    node_to_surf_idx.insert(nid, new_idx);
                    vertices_undeformed_mm.push(pos_world);
                    surf_displacements.push(u);
                    vertex_part_indices.push(p_idx);
                    surf_vertex_nids.push(nid);
                    v_vm.push(round_to(vm, 5));
                    v_disp.push(round_to(umag, 5));
                    v_sf.push(round_to(sf, 4));
                    new_idx
                }
            };
            idx_tri[k] = sidx;
        }
        triangles.push(idx_tri);
        tri_part_indices.push(p_idx);
        tri_corner_nids.push(tri.corners);
    }

    if min_vm.is_infinite() {
        min_vm = 0.0;
    }

    let mut parts_summary = Vec::with_capacity(parts.len());
    let mut critical_part_idx = 0usize;
    let mut min_sf = f64::INFINITY;
    for (p_idx, part) in parts.iter().enumerate() {
        let strength_p = part.material.bending_strength_mpa.max(1e-6);
        let vm_p = part_max_vm[p_idx];
        let disp_p = part_max_disp[p_idx];
        let sf_p = if part_min_sf[p_idx].is_finite() {
            part_min_sf[p_idx]
        } else {
            (strength_p / vm_p.max(1e-4)).min(999.0)
        };
        if sf_p < min_sf {
            min_sf = sf_p;
            critical_part_idx = p_idx;
        }
        parts_summary.push(PartResultSummary {
            id: part.id.clone(),
            name: part.name.clone(),
            material_name: part.material.name.clone(),
            max_von_mises_mpa: round_to(vm_p, 5),
            max_displacement_mm: round_to(disp_p, 4),
            min_safety_factor: round_to(sf_p, 3),
            safety_factor_limit_mpa: round_to(strength_p, 3),
            status_aman: if sf_p >= 1.0 { "AMAN" } else { "KRITIS" },
            grain_axis_used: part_orthos[p_idx].map(|o| o.axis_label.to_string()),
        });
    }
    if min_sf.is_infinite() {
        min_sf = 999.0;
    }
    let solid_min_sf = min_sf;

    let joint_eval = evaluate_joints_from_stress(
        &ties,
        parts,
        &stress_tensors,
        mesh,
        origin_mm,
        &fixed_nodes,
        &part_max_disp,
        &part_max_disp_vec,
        max_disp,
        max_disp_vec,
        &part_bbox_min,
        &part_bbox_max,
    );
    let min_joint_sf_opt = joint_eval.min_joint_sf;
    let stress_joint_warnings = joint_eval.warnings;
    joint_warnings.extend(stress_joint_warnings.iter().cloned());
    if let Some(j_sf) = min_joint_sf_opt {
        min_sf = min_sf.min(j_sf);
    }

    let mut buckling_factor_opt: Option<f64> = None;
    let any_slender = (0..parts.len()).any(|p_idx| {
        let (_, _, _, mut spans) = part_projected_extents(&parts[p_idx], p_idx, mesh);
        spans.sort_by(|a, b| a.total_cmp(b));
        spans[2] / spans[0].max(0.5) >= 12.0
    });
    let buckle_tet_limit = if parts.len() <= 4 { 45_000 } else { 16_000 };
    let remaining_for_buckle = config.timeout.saturating_sub(config.started.elapsed());
    if solid_min_sf >= 0.85
        && any_slender
        && mesh.tets.len() <= buckle_tet_limit
        && remaining_for_buckle >= Duration::from_secs(12)
    {
        const BUCKLE_SCALE: f64 = 1e-3;
        let buckle_stem = "job_buckle";
        let buckle_inp = config.workdir.join(format!("{buckle_stem}.inp"));
        let buckle_threads = if used_solver_override.is_some() {
            "1"
        } else {
            threads.as_str()
        };
        if write_inp(
            input,
            parts,
            &part_orthos,
            mesh,
            &fixed_nodes,
            &nodal_loads,
            &ties,
            assembly.is_some(),
            used_solver_override,
            Some(BUCKLE_SCALE),
            &buckle_inp,
        )
        .is_ok()
        {
            let buckle_timeout = remaining_for_buckle
                .saturating_sub(Duration::from_secs(2))
                .min(Duration::from_secs(25));
            if let Ok(out) = run_with_timeout(
                config.ccx_exe,
                &["-i", buckle_stem],
                config.workdir,
                &[
                    ("OMP_NUM_THREADS", buckle_threads),
                    ("OPENBLAS_NUM_THREADS", "1"),
                    ("PASTIX_MIXED_PRECISION", "0"),
                ],
                buckle_timeout,
            ) && out.success
            {
                let dat_path = config.workdir.join(format!("{buckle_stem}.dat"));
                if let Some(b_sf) = parse_dat_buckling_factor(&dat_path, BUCKLE_SCALE) {
                    buckling_factor_opt = Some(round_to(b_sf, 3));
                    if b_sf < min_sf {
                        min_sf = b_sf;
                    }
                }
            }
        }
    }

    let mut t_vm = Vec::with_capacity(triangles.len());
    let mut t_disp = Vec::with_capacity(triangles.len());
    let mut t_sf = Vec::with_capacity(triangles.len());
    let mut failure_zone = Vec::new();
    let mut failure_candidates: Vec<(usize, f64)> = Vec::new();

    for (ti, &[a, b, c]) in triangles.iter().enumerate() {
        let mean_vm = (v_vm[a] + v_vm[b] + v_vm[c]) / 3.0;
        let mean_d = (v_disp[a] + v_disp[b] + v_disp[c]) / 3.0;
        let mean_sf = (v_sf[a] + v_sf[b] + v_sf[c]) / 3.0;
        if mean_sf < 1.0 {
            failure_zone.push(ti);
            failure_candidates.push((ti, mean_sf));
        }
        t_vm.push(round_to(mean_vm, 5));
        t_disp.push(round_to(mean_d, 5));
        t_sf.push(round_to(mean_sf, 4));
    }

    if solid_min_sf < 1.0 && failure_zone.is_empty() {
        for (ti, &[a, b, c]) in triangles.iter().enumerate() {
            let corner_min_sf = v_sf[a].min(v_sf[b]).min(v_sf[c]);
            if corner_min_sf < 1.0 {
                failure_zone.push(ti);
                failure_candidates.push((ti, corner_min_sf));
            }
        }
    }

    let critical_part_span = (0..3)
        .map(|ax| (part_bbox_max[critical_part_idx][ax] - part_bbox_min[critical_part_idx][ax]).max(0.0))
        .fold(1.0_f64, f64::max);

    let has_solid_failure = !failure_candidates.is_empty() || solid_min_sf < 1.0;
    let has_joint_failure = !has_solid_failure && !joint_eval.failed_joints.is_empty();
    let has_buckling_failure =
        !has_solid_failure && !has_joint_failure && buckling_factor_opt.is_some_and(|b| b < 1.0);

    let fracture_geom = if has_solid_failure {
        let disp_vec = if norm(part_max_disp_vec[critical_part_idx]) > 1e-9 {
            part_max_disp_vec[critical_part_idx]
        } else {
            max_disp_vec
        };
        Some(compute_fracture_geometry(
            critical_part_idx,
            solid_min_sf,
            part_max_disp_pos[critical_part_idx],
            disp_vec,
            part_max_stress_pos[critical_part_idx],
            part_bbox_min[critical_part_idx],
            part_bbox_max[critical_part_idx],
            &vertices_undeformed_mm,
            &vertex_part_indices,
            &surf_vertex_nids,
            &triangles,
            &tri_part_indices,
            &principals,
            &failure_candidates,
            mesh,
            origin_mm,
            &fixed_nodes,
            &ties,
        ))
    } else {
        None
    };

    let crack_segments_mm = if has_solid_failure {
        build_crack_segments(
            &failure_candidates,
            &triangles,
            &tri_part_indices,
            &tri_corner_nids,
            &vertices_undeformed_mm,
            &surf_displacements,
            &v_vm,
            &principals,
            fracture_geom.as_ref(),
            critical_part_idx,
            &fixed_set,
            critical_part_span,
        )
    } else {
        Vec::new()
    };

    let critical_strength = parts[critical_part_idx]
        .material
        .bending_strength_mpa
        .max(1e-6);

    let mut tri_area_vms: Vec<(f64, f64)> = Vec::new();
    let mut tri_area_sfs: Vec<(f64, f64)> = Vec::new();
    let mut total_crit_area = 0.0_f64;
    for (ti, &[a, b, c]) in triangles.iter().enumerate() {
        if tri_part_indices[ti] != critical_part_idx {
            continue;
        }
        let area = 0.5
            * norm(cross(
                sub(vertices_undeformed_mm[b], vertices_undeformed_mm[a]),
                sub(vertices_undeformed_mm[c], vertices_undeformed_mm[a]),
            ));
        if area > 1e-10 {
            total_crit_area += area;
            tri_area_vms.push((area, t_vm[ti]));
            tri_area_sfs.push((area, t_sf[ti]));
        }
    }
    tri_area_vms.sort_by(|x, y| x.1.total_cmp(&y.1));
    tri_area_sfs.sort_by(|x, y| x.1.total_cmp(&y.1));
    let mut p98_vm = part_max_vm[critical_part_idx];
    if total_crit_area > 1e-10 && !tri_area_vms.is_empty() {
        let target_area = 0.98 * total_crit_area;
        let mut acc_area = 0.0_f64;
        for &(area, vm_val) in &tri_area_vms {
            acc_area += area;
            p98_vm = vm_val;
            if acc_area >= target_area {
                break;
            }
        }
    }
    let mut p02_sf = solid_min_sf;
    if total_crit_area > 1e-10 && !tri_area_sfs.is_empty() {
        let target_area = 0.02 * total_crit_area;
        let mut acc_area = 0.0_f64;
        for &(area, sf_val) in &tri_area_sfs {
            acc_area += area;
            p02_sf = sf_val;
            if acc_area >= target_area {
                break;
            }
        }
    }
    let crit_peak_vm = part_max_vm[critical_part_idx];
    let nominal_sf = p02_sf.min(999.0);
    let sharp_corner_concentration = crit_peak_vm > 1.0
        && p98_vm > 1e-4
        && (crit_peak_vm / p98_vm) >= 1.85
        && nominal_sf > solid_min_sf * 1.6;
    let status_aman = if min_sf >= 1.0 { "AMAN" } else { "KRITIS" };
    let max_dim = global_size_mm.iter().copied().fold(1.0_f64, f64::max);
    let cap_vis_disp = (max_dim * 0.15).max(5.0);
    let recommended_visual_cap_scale = if max_disp > cap_vis_disp {
        round_to((cap_vis_disp / max_disp).clamp(0.0005, 1.0), 5)
    } else {
        1.0
    };
    let is_large_deflection_capped =
        max_disp > cap_vis_disp || (min_sf < 1.0 && max_disp > max_dim * 0.10);

    let recommended_scale = if max_disp > cap_vis_disp {
        recommended_visual_cap_scale
    } else if max_disp > 1e-6 {
        let ratio = (max_dim * 0.03) / max_disp;
        if ratio <= 1.2 {
            1.0
        } else {
            round_to(ratio.clamp(1.0, 200.0), 1)
        }
    } else {
        1.0
    };

    let sf_legend_max = (min_sf * 1.5).clamp(2.0, 15.0);
    let mut metrics = BTreeMap::new();
    metrics.insert(
        "von_mises_mpa",
        LegendMetricRange {
            title: "Tegangan Von Mises",
            unit: "MPa",
            min: round_to(min_vm, 4),
            max: round_to(max_vm, 4),
        },
    );
    metrics.insert(
        "displacement_mm",
        LegendMetricRange {
            title: "Lendutan Total",
            unit: "mm",
            min: 0.0,
            max: round_to(max_disp, 4),
        },
    );
    metrics.insert(
        "safety_factor",
        LegendMetricRange {
            title: "Faktor Keamanan",
            unit: "×",
            min: round_to(min_sf.min(sf_legend_max), 2),
            max: round_to(sf_legend_max, 2),
        },
    );

    let color_bins = input.solver_options.color_bins.clamp(8, 64);

    let mut warnings = Vec::new();
    if !failure_zone.is_empty() {
        warnings.push(
            "Sebagian zona mengalami tegangan melebihi batas lentur acuan (SF < 1).".to_string(),
        );
    }
    if let Some(b_sf) = buckling_factor_opt {
        if b_sf < 1.0 {
            warnings.push(format!(
                "Risiko tekuk elastis (buckling): struktur ramping berpotensi tertekuk mendadak sebelum mencapai batas patah material (faktor tekuk {:.2}x < 1.0).",
                b_sf
            ));
        } else if b_sf < 2.0 {
            warnings.push(format!(
                "Cadangan terhadap tekuk elastis (buckling) cukup tipis ({:.2}x). Pertimbangkan pengaku/bracing pada bentang ramping.",
                b_sf
            ));
        }
    }
    if let Some(j_sf) = min_joint_sf_opt
        && j_sf < 1.0
    {
        for w in &stress_joint_warnings {
            if w.contains("< 1.0") {
                warnings.push(w.clone());
            }
        }
    }
    if sharp_corner_concentration {
        warnings.push(format!(
            "Lonjakan lokal di pojok tajam: tegangan puncak {:.2} MPa hanya menumpuk di area sangat kecil, sedangkan 98% penampang utama berada pada {:.2} MPa (cadangan ~{:.2}x).",
            crit_peak_vm, p98_vm, nominal_sf
        ));
    }

    let critical_load_percent = round_to((min_sf * 100.0).clamp(0.1, 9999.0), 1);
    let critical_load_ratio = round_to(min_sf.clamp(0.001, 99.99), 4);

    let fracture = build_fracture_status(
        has_solid_failure,
        has_joint_failure,
        has_buckling_failure,
        critical_load_percent,
        critical_load_ratio,
        is_large_deflection_capped,
        recommended_visual_cap_scale,
        fracture_geom.as_ref(),
        critical_part_idx,
        failure_zone,
        crack_segments_mm,
        joint_eval.failed_joints,
    );
    let lifetime = compute_lifetime_summary(
        &parts[critical_part_idx].material,
        min_sf,
        max_disp,
        &input.joints,
        input.lifetime_options.as_ref(),
    );

    Ok(AnalysisResult {
        schema_version: 1,
        case_id: input.case_id.clone(),
        units: UnitsSpec {
            length: "mm",
            force: "N",
            stress: "MPa",
        },
        solver_info: SolverInfo {
            engine: "calculix",
            engine_version: config.ccx_version.clone(),
            mesher: "gmsh",
            mesher_version: config.gmsh_version.clone(),
            element_type: "C3D10",
            volume_nodes: mesh.node_ids_sorted.len(),
            volume_elements: mesh.tets.len(),
            fixed_node_count: fixed_nodes.len(),
            loaded_node_count: nodal_loads.len(),
            mesh_size_min_mm: round_to(mesh.mesh_size_min_mm, 2),
            mesh_size_max_mm: round_to(mesh.mesh_size_max_mm, 2),
            runtime_ms: config.started.elapsed().as_millis() as u64,
        },
        equilibrium_check: EquilibriumCheck {
            applied_force_n: [
                round_to(total_applied_force[0], 5),
                round_to(total_applied_force[1], 5),
                round_to(total_applied_force[2], 5),
            ],
            reaction_force_n: [
                round_to(total_reaction_force[0], 5),
                round_to(total_reaction_force[1], 5),
                round_to(total_reaction_force[2], 5),
            ],
            reaction_moment_nm: [
                round_to(total_reaction_moment_nm[0], 4),
                round_to(total_reaction_moment_nm[1], 4),
                round_to(total_reaction_moment_nm[2], 4),
            ],
            force_error_percent: round_to(force_err_pct, 4),
            valid: eq_valid,
        },
        summary: SummaryMetrics {
            max_von_mises_mpa: round_to(max_vm, 5),
            min_von_mises_mpa: round_to(min_vm, 5),
            max_displacement_mm: round_to(max_disp, 4),
            min_displacement_z_mm: round_to(min_uz, 4),
            min_safety_factor: round_to(min_sf, 3),
            safety_factor_limit_mpa: round_to(critical_strength, 3),
            status_aman,
            recommended_deformation_scale: recommended_scale,
            nominal_p98_von_mises_mpa: Some(round_to(p98_vm, 4)),
            nominal_safety_factor: Some(round_to(nominal_sf, 3)),
            sharp_corner_concentration,
            buckling_factor: buckling_factor_opt,
            min_joint_safety_factor: min_joint_sf_opt.map(|v| round_to(v, 3)),
            markers: MarkerPositions {
                max_stress_mm: [
                    round_to(max_stress_pos[0], 2),
                    round_to(max_stress_pos[1], 2),
                    round_to(max_stress_pos[2], 2),
                ],
                min_stress_mm: [
                    round_to(min_stress_pos[0], 2),
                    round_to(min_stress_pos[1], 2),
                    round_to(min_stress_pos[2], 2),
                ],
                max_displacement_mm: [
                    round_to(max_disp_pos[0], 2),
                    round_to(max_disp_pos[1], 2),
                    round_to(max_disp_pos[2], 2),
                ],
            },
        },
        legend: LegendSpec {
            color_bins,
            palette: PALETTE.to_vec(),
            invert_for_safety_factor: true,
            metrics,
        },
        surface_mesh: SurfaceMeshResult {
            vertex_count: vertices_undeformed_mm.len(),
            triangle_count: triangles.len(),
            vertices_undeformed_mm,
            displacements_mm: surf_displacements,
            triangles,
            vertex_part_indices,
            vertex_scalars: ScalarSeries {
                von_mises_mpa: v_vm,
                displacement_mm: v_disp,
                safety_factor: v_sf,
            },
            triangle_scalars: ScalarSeries {
                von_mises_mpa: t_vm,
                displacement_mm: t_disp,
                safety_factor: t_sf,
            },
        },
        fracture,
        parts_summary,
        lifetime,
        joint_warnings,
        warnings,
    })
}

#[allow(clippy::too_many_arguments)]
fn build_fracture_status(
    has_solid_failure: bool,
    has_joint_failure: bool,
    has_buckling_failure: bool,
    critical_load_percent: f64,
    critical_load_ratio: f64,
    is_large_deflection_capped: bool,
    recommended_visual_cap_scale: f64,
    fracture_geom: Option<&FractureGeometry>,
    critical_part_idx: usize,
    failure_zone: Vec<usize>,
    crack_segments_mm: Vec<CrackSegment>,
    joint_failures: Vec<JointFailureDetail>,
) -> FractureStatus {
    let round_pt = |p: [f64; 3], dec: i32| {
        [
            round_to(p[0], dec),
            round_to(p[1], dec),
            round_to(p[2], dec),
        ]
    };

    if has_solid_failure {
        let (
            crack_origin_mm,
            crack_plane_normal,
            hinge_axis,
            detached_side_displacement_dir,
            fracture_style,
            pivot_neg_mm,
            pivot_pos_mm,
            critical_part_index,
        ) = if let Some(fg) = fracture_geom {
            (
                Some(round_pt(fg.origin, 2)),
                Some(round_pt(fg.plane_normal, 4)),
                Some(round_pt(fg.hinge_axis, 4)),
                Some(round_pt(fg.disp_dir, 4)),
                Some(fg.style),
                fg.pivot_neg.map(|p| round_pt(p, 2)),
                fg.pivot_pos.map(|p| round_pt(p, 2)),
                Some(critical_part_idx),
            )
        } else {
            (None, None, None, None, None, None, None, Some(critical_part_idx))
        };

        FractureStatus {
            available: true,
            mode: "illustrative_principal_stress",
            failure_cause: "solid_fracture",
            is_illustrative: true,
            label_required: "Ilustrasi retak",
            critical_load_percent,
            critical_load_ratio,
            is_large_deflection_capped,
            recommended_visual_cap_scale,
            crack_origin_mm,
            crack_plane_normal,
            hinge_axis,
            detached_side_displacement_dir,
            fracture_style,
            pivot_neg_mm,
            pivot_pos_mm,
            critical_part_index,
            failure_zone_triangle_indices: failure_zone,
            crack_segments_mm,
            joint_failures,
        }
    } else if has_joint_failure {
        let primary = &joint_failures[0];
        FractureStatus {
            available: true,
            mode: "joint_separation",
            failure_cause: "joint_failure",
            is_illustrative: true,
            label_required: "Ilustrasi sambungan lepas",
            critical_load_percent,
            critical_load_ratio,
            is_large_deflection_capped,
            recommended_visual_cap_scale,
            crack_origin_mm: None,
            crack_plane_normal: None,
            hinge_axis: None,
            detached_side_displacement_dir: Some(primary.separation_dir),
            fracture_style: Some("joint_separation"),
            pivot_neg_mm: None,
            pivot_pos_mm: None,
            critical_part_index: Some(primary.detached_part_index),
            failure_zone_triangle_indices: Vec::new(),
            crack_segments_mm: Vec::new(),
            joint_failures,
        }
    } else {
        FractureStatus {
            available: false,
            mode: "none",
            failure_cause: if has_buckling_failure {
                "buckling"
            } else {
                "none"
            },
            is_illustrative: false,
            label_required: "Ilustrasi retak",
            critical_load_percent,
            critical_load_ratio,
            is_large_deflection_capped,
            recommended_visual_cap_scale,
            crack_origin_mm: None,
            crack_plane_normal: None,
            hinge_axis: None,
            detached_side_displacement_dir: None,
            fracture_style: None,
            pivot_neg_mm: None,
            pivot_pos_mm: None,
            critical_part_index: None,
            failure_zone_triangle_indices: Vec::new(),
            crack_segments_mm: Vec::new(),
            joint_failures: Vec::new(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn dummy_part(id: &str, name: &str) -> PartContext {
        PartContext {
            id: id.to_string(),
            name: name.to_string(),
            material: MaterialInput {
                id: "wood".to_string(),
                name: "Multipleks".to_string(),
                elastic_modulus_mpa: 9000.0,
                poisson_ratio: 0.3,
                bending_strength_mpa: 30.0,
                ..Default::default()
            },
        }
    }

    fn dummy_mesh(node_coords: Vec<(usize, [f64; 3], usize)>, mesh_max: f64) -> TetMesh {
        let mut coords = HashMap::new();
        let mut part_idx = HashMap::new();
        let mut sorted = Vec::new();
        for (nid, pos, p) in node_coords {
            coords.insert(nid, pos);
            part_idx.insert(nid, p);
            sorted.push(nid);
        }
        sorted.sort_unstable();
        TetMesh {
            node_coords: coords,
            node_ids_sorted: sorted,
            node_part_indices: part_idx,
            tets: Vec::new(),
            elem_part_indices: Vec::new(),
            part_count: 3,
            surface_tris6: Vec::new(),
            mesh_size_min_mm: mesh_max * 0.5,
            mesh_size_max_mm: mesh_max,
        }
    }

    #[test]
    fn evaluate_joints_collects_and_sorts_failed_joints_with_detached_part() {
        let parts = vec![
            dummy_part("p0", "Tiang Tumpuan"),
            dummy_part("p1", "Ambalan Kritis"),
            dummy_part("p2", "Ambalan Sedang"),
        ];
        let mesh = dummy_mesh(
            vec![
                (1, [0.0, 0.0, 0.0], 0),
                (2, [10.0, 20.0, 300.0], 1),
                (3, [10.0, 40.0, 300.0], 1),
                (4, [10.0, 20.0, 600.0], 2),
                (5, [10.0, 40.0, 600.0], 2),
            ],
            10.0,
        );
        let origin_mm = [100.0, 200.0, 0.0];
        let fixed_nodes = vec![1];

        let ties = vec![
            TiePair {
                name: "TIE_0".to_string(),
                joint_id: "j_mild_fail".to_string(),
                slave_nodes: vec![4, 5],
                master_faces: vec![(1, 1)],
                position_tolerance_mm: 1.5,
                part_a_idx: 0,
                part_b_idx: 2,
                mode: JointMode::Knockdown,
                area_mm2: 200.0,
                contact_normal: [-1.0, 0.0, 0.0], // flipped intentionally; p2 bbox is to +X of p0
                fastener_count: 1,
            },
            TiePair {
                name: "TIE_1".to_string(),
                joint_id: "j_worst_fail".to_string(),
                slave_nodes: vec![2, 3],
                master_faces: vec![(2, 1)],
                position_tolerance_mm: 1.5,
                part_a_idx: 0,
                part_b_idx: 1,
                mode: JointMode::Knockdown,
                area_mm2: 200.0,
                contact_normal: [1.0, 0.0, 0.0],
                fastener_count: 1,
            },
        ];

        let mut stress_tensors = HashMap::new();
        // Moderate pull on j_mild_fail -> ~600 N > 500 N cap -> SF < 1.0
        stress_tensors.insert(4, [3.0, 0.0, 0.0, 0.0, 0.0, 0.0]);
        stress_tensors.insert(5, [3.0, 0.0, 0.0, 0.0, 0.0, 0.0]);
        // Higher pull on j_worst_fail -> ~1000 N -> SF ~0.5
        stress_tensors.insert(2, [5.0, 0.0, 0.0, 0.0, 0.0, 0.0]);
        stress_tensors.insert(3, [5.0, 0.0, 0.0, 0.0, 0.0, 0.0]);

        let part_max_disp = vec![0.1, 2.5, 1.0];
        let part_max_disp_vec = vec![[0.0, 0.0, -0.1], [0.0, 0.0, -2.5], [0.0, 0.0, -1.0]];
        let part_bbox_min = vec![
            [100.0, 200.0, 0.0],
            [110.0, 200.0, 290.0],
            [110.0, 200.0, 590.0],
        ];
        let part_bbox_max = vec![
            [110.0, 250.0, 700.0],
            [310.0, 250.0, 310.0],
            [310.0, 250.0, 610.0],
        ];

        let eval = evaluate_joints_from_stress(
            &ties,
            &parts,
            &stress_tensors,
            &mesh,
            origin_mm,
            &fixed_nodes,
            &part_max_disp,
            &part_max_disp_vec,
            2.5,
            [0.0, 0.0, -2.5],
            &part_bbox_min,
            &part_bbox_max,
        );

        assert_eq!(eval.failed_joints.len(), 2);
        assert_eq!(eval.failed_joints[0].joint_id, "j_worst_fail");
        assert_eq!(eval.failed_joints[1].joint_id, "j_mild_fail");
        assert!(eval.failed_joints[0].joint_sf < eval.failed_joints[1].joint_sf);
        assert_eq!(eval.failed_joints[0].detached_part_index, 1);
        assert_eq!(eval.failed_joints[1].detached_part_index, 2);
        // contact_center_mm includes origin_mm
        assert!((eval.failed_joints[0].contact_center_mm[0] - 110.0).abs() < 1e-6);
        assert!((eval.failed_joints[0].contact_center_mm[1] - 230.0).abs() < 1e-6);
        assert!((eval.failed_joints[0].contact_center_mm[2] - 300.0).abs() < 1e-6);
        // contact_normal oriented from retaining p0 (+X) toward detached p2
        assert!(eval.failed_joints[1].contact_normal[0] > 0.99);
        assert!((eval.failed_joints[0].separation_dir[2] + 1.0).abs() < 1e-6);
        assert!(eval.min_joint_sf.is_some_and(|sf| sf < 1.0));
        // Both p1 and p2 lose their only tie to fixed p0 -> both are fully detached
        assert!(eval.failed_joints[0].is_fully_detached);
        assert!(eval.failed_joints[1].is_fully_detached);
        assert_eq!(eval.failed_joints[0].fastener_points_mm.len(), 1);
        // Slave nodes span 20 mm along Y only -> 1D contact outline segment
        assert_eq!(eval.failed_joints[0].contact_outline_segments_mm.len(), 1);
        let seg = eval.failed_joints[0].contact_outline_segments_mm[0];
        let y_lo = seg[0][1].min(seg[1][1]);
        let y_hi = seg[0][1].max(seg[1][1]);
        assert!((y_lo - 220.0).abs() < 1e-6 && (y_hi - 240.0).abs() < 1e-6);
    }

    #[test]
    fn evaluate_joints_picks_higher_disp_part_when_neither_fixed_and_falls_back_bbox() {
        let parts = vec![dummy_part("a", "Part A"), dummy_part("b", "Part B")];
        let mesh = dummy_mesh(vec![], 10.0); // empty coords forces bbox midpoint fallback
        let ties = vec![TiePair {
            name: "TIE_0".to_string(),
            joint_id: "j_unfixed".to_string(),
            slave_nodes: vec![99],
            master_faces: vec![(1, 1)],
            position_tolerance_mm: 1.5,
            part_a_idx: 0,
            part_b_idx: 1,
            mode: JointMode::Knockdown,
            area_mm2: 100.0,
            contact_normal: [0.0, 0.0, 1.0],
            fastener_count: 1,
        }];
        let mut stress_tensors = HashMap::new();
        stress_tensors.insert(99, [0.0, 0.0, 10.0, 0.0, 0.0, 0.0]);

        let eval = evaluate_joints_from_stress(
            &ties,
            &parts,
            &stress_tensors,
            &mesh,
            [0.0; 3],
            &[],
            &[3.2, 0.8],
            &[[0.0, 0.0, -3.2], [0.0, 0.0, -0.8]],
            3.2,
            [0.0, 0.0, -3.2],
            &[[0.0, 0.0, 0.0], [0.0, 0.0, 100.0]],
            &[[100.0, 100.0, 100.0], [100.0, 100.0, 120.0]],
        );

        assert_eq!(eval.failed_joints.len(), 1);
        assert_eq!(eval.failed_joints[0].detached_part_index, 0);
        assert!((eval.failed_joints[0].contact_center_mm[0] - 50.0).abs() < 1e-6);
        assert!((eval.failed_joints[0].contact_center_mm[1] - 50.0).abs() < 1e-6);
        assert!((eval.failed_joints[0].contact_center_mm[2] - 100.0).abs() < 1e-6);
        // Retaining part is 1 (z=100..120), detached is 0 (z=0..100) -> normal points -Z
        assert!(eval.failed_joints[0].contact_normal[2] < -0.99);
        assert_eq!(
            eval.failed_joints[0].fastener_points_mm,
            vec![[50.0, 50.0, 100.0]]
        );
        // Single fallback point (< 2mm span) -> 2 cross segments of +-6 mm
        assert_eq!(eval.failed_joints[0].contact_outline_segments_mm.len(), 2);
    }

    #[test]
    fn evaluate_joints_connectivity_and_fastener_sampling_and_outline() {
        let parts = vec![
            dummy_part("p0", "Tiang Kiri"),
            dummy_part("p1", "Tiang Kanan"),
            dummy_part("p2", "Ambalan"),
        ];
        // Grid of 9 slave nodes on X=0, Y in [0, 100], Z in [0, 40] for joint p0 <-> p2
        let mut nodes = vec![(1, [0.0, 0.0, 0.0], 0), (2, [500.0, 0.0, 0.0], 1)];
        let mut j_fail_nodes = Vec::new();
        let mut next_nid = 10usize;
        for &y in &[0.0, 50.0, 100.0] {
            for &z in &[0.0, 20.0, 40.0] {
                nodes.push((next_nid, [0.0, y, z], 2));
                j_fail_nodes.push(next_nid);
                next_nid += 1;
            }
        }
        nodes.push((100, [500.0, 50.0, 20.0], 2));

        let mesh = dummy_mesh(nodes, 10.0);
        let ties = vec![
            TiePair {
                name: "TIE_FAIL".to_string(),
                joint_id: "j_bonded_fail".to_string(),
                slave_nodes: j_fail_nodes.clone(),
                master_faces: vec![(1, 1)],
                position_tolerance_mm: 1.5,
                part_a_idx: 0,
                part_b_idx: 2,
                mode: JointMode::Bonded,
                area_mm2: 100.0,
                contact_normal: [1.0, 0.0, 0.0],
                fastener_count: 1,
            },
            TiePair {
                name: "TIE_STRONG".to_string(),
                joint_id: "j_strong".to_string(),
                slave_nodes: vec![100],
                master_faces: vec![(2, 1)],
                position_tolerance_mm: 1.5,
                part_a_idx: 1,
                part_b_idx: 2,
                mode: JointMode::Bracket,
                area_mm2: 400.0,
                contact_normal: [-1.0, 0.0, 0.0],
                fastener_count: 4,
            },
        ];

        let mut stress_tensors = HashMap::new();
        for nid in j_fail_nodes {
            stress_tensors.insert(nid, [40.0, 0.0, 0.0, 0.0, 0.0, 0.0]);
        }
        stress_tensors.insert(100, [0.1, 0.0, 0.0, 0.0, 0.0, 0.0]);

        // Both p0 and p1 are fixed -> p2 stays connected via strong tie to p1
        let eval_connected = evaluate_joints_from_stress(
            &ties,
            &parts,
            &stress_tensors,
            &mesh,
            [0.0; 3],
            &[1, 2],
            &[0.0, 0.0, 1.5],
            &[[0.0; 3], [0.0; 3], [0.0, 0.0, -1.5]],
            1.5,
            [0.0, 0.0, -1.5],
            &[[-10.0, 0.0, 0.0], [500.0, 0.0, 0.0], [0.0, 0.0, 0.0]],
            &[[0.0, 100.0, 40.0], [510.0, 100.0, 40.0], [500.0, 100.0, 40.0]],
        );
        assert_eq!(eval_connected.failed_joints.len(), 1);
        let jf = &eval_connected.failed_joints[0];
        assert!(!jf.is_fully_detached);
        // Bonded mode samples up to 4 corner points
        assert_eq!(jf.fastener_points_mm.len(), 4);
        assert!(jf.fastener_points_mm.iter().all(|p| (p[0] - 0.0).abs() < 1e-6));
        assert!(jf.fastener_points_mm.contains(&[0.0, 0.0, 0.0]));
        assert!(jf.fastener_points_mm.contains(&[0.0, 100.0, 40.0]));
        // 2D contact rectangle -> 4 outline segments
        assert_eq!(jf.contact_outline_segments_mm.len(), 4);

        // If only p0 is fixed (p1 not fixed and not connected to p0), p2 is no longer reachable from fixed
        let eval_detached = evaluate_joints_from_stress(
            &ties,
            &parts,
            &stress_tensors,
            &mesh,
            [0.0; 3],
            &[1],
            &[0.0, 1.5, 1.5],
            &[[0.0; 3], [0.0, 0.0, -1.5], [0.0, 0.0, -1.5]],
            1.5,
            [0.0, 0.0, -1.5],
            &[[-10.0, 0.0, 0.0], [500.0, 0.0, 0.0], [0.0, 0.0, 0.0]],
            &[[0.0, 100.0, 40.0], [510.0, 100.0, 40.0], [500.0, 100.0, 40.0]],
        );
        assert_eq!(eval_detached.failed_joints.len(), 1);
        assert!(eval_detached.failed_joints[0].is_fully_detached);
    }

    #[test]
    fn build_fracture_status_distinguishes_all_four_failure_causes() {
        let jf = JointFailureDetail {
            joint_id: "j1".to_string(),
            part_a_index: 0,
            part_b_index: 1,
            detached_part_index: 1,
            joint_sf: 0.6,
            pull_force_n: 700.0,
            shear_force_n: 150.0,
            contact_center_mm: [10.0, 20.0, 30.0],
            contact_normal: [1.0, 0.0, 0.0],
            separation_dir: [0.0, 0.0, -1.0],
            is_fully_detached: true,
            fastener_points_mm: vec![[10.0, 20.0, 30.0]],
            contact_outline_segments_mm: vec![[[10.0, 10.0, 30.0], [10.0, 30.0, 30.0]]],
        };

        let stale_seg = CrackSegment {
            start_mm: [0.0, 0.0, 0.0],
            end_mm: [1.0, 0.0, 0.0],
            start_disp_mm: [0.0; 3],
            end_disp_mm: [0.0; 3],
            threshold_load_ratio: 0.6,
            part_index: 1,
        };
        let joint_case = build_fracture_status(
            false,
            true,
            false,
            60.0,
            0.6,
            false,
            1.0,
            None,
            0,
            Vec::new(),
            vec![stale_seg],
            vec![jf.clone()],
        );
        assert!(joint_case.available);
        assert_eq!(joint_case.mode, "joint_separation");
        assert_eq!(joint_case.failure_cause, "joint_failure");
        assert_eq!(joint_case.label_required, "Ilustrasi sambungan lepas");
        assert_eq!(joint_case.fracture_style, Some("joint_separation"));
        assert_eq!(joint_case.critical_part_index, Some(1));
        assert_eq!(
            joint_case.detached_side_displacement_dir,
            Some([0.0, 0.0, -1.0])
        );
        assert!(joint_case.crack_origin_mm.is_none());
        assert!(joint_case.crack_segments_mm.is_empty());
        assert_eq!(joint_case.joint_failures.len(), 1);
        assert!(joint_case.joint_failures[0].is_fully_detached);
        assert_eq!(joint_case.joint_failures[0].fastener_points_mm.len(), 1);
        assert_eq!(
            joint_case.joint_failures[0].contact_outline_segments_mm.len(),
            1
        );

        let buckling_case = build_fracture_status(
            false,
            false,
            true,
            75.0,
            0.75,
            false,
            1.0,
            None,
            0,
            Vec::new(),
            Vec::new(),
            Vec::new(),
        );
        assert!(!buckling_case.available);
        assert_eq!(buckling_case.mode, "none");
        assert_eq!(buckling_case.failure_cause, "buckling");
        assert_eq!(buckling_case.label_required, "Ilustrasi retak");
        assert!(buckling_case.crack_segments_mm.is_empty());

        let safe_case = build_fracture_status(
            false,
            false,
            false,
            150.0,
            1.5,
            false,
            1.0,
            None,
            0,
            Vec::new(),
            Vec::new(),
            Vec::new(),
        );
        assert!(!safe_case.available);
        assert_eq!(safe_case.mode, "none");
        assert_eq!(safe_case.failure_cause, "none");
        assert_eq!(safe_case.label_required, "Ilustrasi retak");

        let fg = FractureGeometry {
            style: "cantilever_snap",
            origin: [1.0, 2.0, 3.0],
            plane_normal: [1.0, 0.0, 0.0],
            hinge_axis: [0.0, 1.0, 0.0],
            disp_dir: [0.0, 0.0, -1.0],
            pivot_neg: None,
            pivot_pos: None,
        };
        let solid_case = build_fracture_status(
            true,
            false,
            false,
            50.0,
            0.5,
            false,
            1.0,
            Some(&fg),
            0,
            vec![0],
            Vec::new(),
            vec![jf],
        );
        assert!(solid_case.available);
        assert_eq!(solid_case.mode, "illustrative_principal_stress");
        assert_eq!(solid_case.failure_cause, "solid_fracture");
        assert_eq!(solid_case.label_required, "Ilustrasi retak");
        assert_eq!(solid_case.joint_failures.len(), 1);
    }
}
