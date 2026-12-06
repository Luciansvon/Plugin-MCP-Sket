use crate::JobError;
use crate::contract::{AnalyzeStressInput, ConstraintInput, JointInput, LoadInput, MaterialInput};
use crate::geometry::{
    PlaneMatcher, ValidatedSolid, add, cross, dot, norm, normalize, point_to_triangle_dist_sq,
    shift_solid_to_origin, sub, validate_solid,
};
use crate::mesher::TetMesh;
use std::collections::{BTreeSet, HashMap, HashSet, VecDeque};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum JointMode {
    Bonded,
    Knockdown,
    Bracket,
}

impl JointMode {
    pub fn parse(raw: &str) -> Result<Self, JobError> {
        match raw.trim().to_ascii_lowercase().as_str() {
            "bonded" | "lem" | "glue" | "rigid" => Ok(Self::Bonded),
            "knockdown" | "cam_lock" | "camlock" | "dowel" | "bolt" | "baut" => {
                Ok(Self::Knockdown)
            }
            "bracket" | "siku" | "corner_bracket" => Ok(Self::Bracket),
            _ => Err(JobError {
                code: "ERR_INVALID_SCHEMA",
                message: format!("Mode sambungan '{}' belum didukung.", raw),
            }),
        }
    }
}

#[derive(Debug, Clone)]
pub struct PreparedPart {
    pub id: String,
    pub name: String,
    pub material: MaterialInput,
    pub solid: ValidatedSolid,
}

#[derive(Debug, Clone)]
pub struct PreparedAssembly {
    pub assembly_origin_mm: [f64; 3],
    pub parts: Vec<PreparedPart>,
    pub part_index_by_id: HashMap<String, usize>,
    pub constrained_parts: Vec<bool>,
    pub loaded_parts: Vec<bool>,
    pub joint_warnings: Vec<String>,
}

#[derive(Debug, Clone)]
pub struct TiePair {
    pub name: String,
    pub slave_nodes: Vec<usize>,
    /// `(eid, face_id)` where `face_id` in `1..=4` maps to `S1..S4`.
    pub master_faces: Vec<(usize, u8)>,
    pub position_tolerance_mm: f64,
    pub part_a_idx: usize,
    pub part_b_idx: usize,
}

pub fn validate_material_spec(m: &MaterialInput, context_label: &str) -> Result<(), JobError> {
    if !m.elastic_modulus_mpa.is_finite() || m.elastic_modulus_mpa <= 0.0 {
        return Err(JobError {
            code: "ERR_INVALID_SCHEMA",
            message: format!(
                "Modulus elastis material ({}) harus lebih dari 0 MPa.",
                context_label
            ),
        });
    }
    if !m.poisson_ratio.is_finite() || m.poisson_ratio <= -1.0 || m.poisson_ratio >= 0.5 {
        return Err(JobError {
            code: "ERR_INVALID_SCHEMA",
            message: format!(
                "Rasio Poisson material ({}) harus berada di rentang (-1, 0.5).",
                context_label
            ),
        });
    }
    if !m.bending_strength_mpa.is_finite() || m.bending_strength_mpa <= 0.0 {
        return Err(JobError {
            code: "ERR_INVALID_SCHEMA",
            message: format!(
                "Batas kuat lentur material ({}) harus lebih dari 0 MPa.",
                context_label
            ),
        });
    }
    Ok(())
}

fn solid_touches_plane_matcher(solid: &ValidatedSolid, matcher: &PlaneMatcher) -> bool {
    if solid
        .shifted_vertices_mm
        .iter()
        .any(|&v| matcher.contains(v))
    {
        return true;
    }

    let m_norm = matcher.normal();
    for &[ia, ib, ic] in &solid.triangles {
        let pa = solid.shifted_vertices_mm[ia];
        let pb = solid.shifted_vertices_mm[ib];
        let pc = solid.shifted_vertices_mm[ic];
        let Some(tri_n) = normalize(cross(sub(pb, pa), sub(pc, pa))) else {
            continue;
        };
        if dot(tri_n, m_norm).abs() < 0.85 {
            continue;
        }
        let centroid = [
            (pa[0] + pb[0] + pc[0]) / 3.0,
            (pa[1] + pb[1] + pc[1]) / 3.0,
            (pa[2] + pb[2] + pc[2]) / 3.0,
        ];
        if matcher.contains(centroid) {
            return true;
        }
        if matcher.is_on_plane(pa) && matcher.is_on_plane(pb) && matcher.is_on_plane(pc) {
            return true;
        }
    }
    false
}

fn solid_touches_polygon_points(
    solid: &ValidatedSolid,
    poly_shifted: &[[f64; 3]],
    plane_normal: [f64; 3],
    tol_mm: f64,
) -> bool {
    if poly_shifted.is_empty() {
        return false;
    }
    let Some(m_norm) = normalize(plane_normal) else {
        return false;
    };
    let mut cent = [0.0; 3];
    for p in poly_shifted {
        cent[0] += p[0];
        cent[1] += p[1];
        cent[2] += p[2];
    }
    let n = poly_shifted.len() as f64;
    cent = [cent[0] / n, cent[1] / n, cent[2] / n];
    let tol_sq = tol_mm.max(0.5).powi(2);

    for &[ia, ib, ic] in &solid.triangles {
        let pa = solid.shifted_vertices_mm[ia];
        let pb = solid.shifted_vertices_mm[ib];
        let pc = solid.shifted_vertices_mm[ic];
        let Some(tri_n) = normalize(cross(sub(pb, pa), sub(pc, pa))) else {
            continue;
        };
        if dot(tri_n, m_norm).abs() < 0.85 {
            continue;
        }
        if point_to_triangle_dist_sq(cent, pa, pb, pc) <= tol_sq {
            return true;
        }
        for &pt in poly_shifted {
            if point_to_triangle_dist_sq(pt, pa, pb, pc) <= tol_sq {
                return true;
            }
        }
    }
    false
}

fn solid_touches_segment(solid: &ValidatedSolid, a: [f64; 3], b: [f64; 3], tol_mm: f64) -> bool {
    let mid = [
        0.5 * (a[0] + b[0]),
        0.5 * (a[1] + b[1]),
        0.5 * (a[2] + b[2]),
    ];
    let tol_sq = tol_mm.max(0.5).powi(2);
    for &[ia, ib, ic] in &solid.triangles {
        let pa = solid.shifted_vertices_mm[ia];
        let pb = solid.shifted_vertices_mm[ib];
        let pc = solid.shifted_vertices_mm[ic];
        if point_to_triangle_dist_sq(a, pa, pb, pc) <= tol_sq
            || point_to_triangle_dist_sq(b, pa, pb, pc) <= tol_sq
            || point_to_triangle_dist_sq(mid, pa, pb, pc) <= tol_sq
        {
            return true;
        }
    }
    false
}

fn constraint_matches_part(
    con: &ConstraintInput,
    part_id: &str,
    solid: &ValidatedSolid,
    origin: [f64; 3],
) -> Result<bool, JobError> {
    if let Some(pid) = con.part_id.as_deref() {
        return Ok(pid == part_id);
    }
    let shifted_poly: Vec<[f64; 3]> = con.polygon_mm.iter().map(|p| sub(*p, origin)).collect();
    let shifted_holes: Vec<Vec<[f64; 3]>> = con
        .holes_mm
        .iter()
        .map(|h| h.iter().map(|p| sub(*p, origin)).collect())
        .collect();
    let matcher = PlaneMatcher::new(
        &shifted_poly,
        &shifted_holes,
        con.plane_normal,
        con.selection_tolerance_mm,
    )?;
    Ok(solid_touches_plane_matcher(solid, &matcher)
        || solid_touches_polygon_points(
            solid,
            &shifted_poly,
            con.plane_normal,
            con.selection_tolerance_mm,
        ))
}

fn load_matches_part(
    load: &LoadInput,
    part_id: &str,
    solid: &ValidatedSolid,
    origin: [f64; 3],
) -> Result<bool, JobError> {
    if let Some(pid) = load.part_id.as_deref() {
        return Ok(pid == part_id);
    }
    if load.entity_type.eq_ignore_ascii_case("Edge") {
        let seg = load.segment_mm.ok_or_else(|| JobError {
            code: "ERR_INVALID_SCHEMA",
            message: "Beban tepi memerlukan koordinat segment_mm.".to_string(),
        })?;
        return Ok(solid_touches_segment(
            solid,
            sub(seg[0], origin),
            sub(seg[1], origin),
            load.selection_tolerance_mm,
        ));
    }
    let poly = load.polygon_mm.as_ref().ok_or_else(|| JobError {
        code: "ERR_INVALID_SCHEMA",
        message: "Beban bidang memerlukan polygon_mm.".to_string(),
    })?;
    let pnorm = load.plane_normal.ok_or_else(|| JobError {
        code: "ERR_INVALID_SCHEMA",
        message: "Beban bidang memerlukan plane_normal.".to_string(),
    })?;
    let shifted_poly: Vec<[f64; 3]> = poly.iter().map(|p| sub(*p, origin)).collect();
    let shifted_holes: Vec<Vec<[f64; 3]>> = load
        .holes_mm
        .iter()
        .map(|h| h.iter().map(|p| sub(*p, origin)).collect())
        .collect();
    let matcher =
        PlaneMatcher::new(&shifted_poly, &shifted_holes, pnorm, load.selection_tolerance_mm)?;
    Ok(solid_touches_plane_matcher(solid, &matcher)
        || solid_touches_polygon_points(solid, &shifted_poly, pnorm, load.selection_tolerance_mm))
}

pub fn prepare_assembly(input: &AnalyzeStressInput) -> Result<PreparedAssembly, JobError> {
    if input.parts.is_empty() {
        return Err(JobError {
            code: "ERR_INVALID_SCHEMA",
            message: "Daftar komponen perakitan kosong.".to_string(),
        });
    }

    let mut part_index_by_id = HashMap::with_capacity(input.parts.len());
    let mut raw_solids = Vec::with_capacity(input.parts.len());
    let mut assembly_origin_mm = [f64::INFINITY; 3];

    for (idx, part) in input.parts.iter().enumerate() {
        let trimmed_id = part.id.trim();
        if trimmed_id.is_empty() {
            return Err(JobError {
                code: "ERR_INVALID_SCHEMA",
                message: "Setiap komponen perakitan wajib memiliki ID yang valid.".to_string(),
            });
        }
        if part_index_by_id.insert(part.id.clone(), idx).is_some() {
            return Err(JobError {
                code: "ERR_INVALID_SCHEMA",
                message: format!("ID komponen '{}' terduplikasi dalam perakitan.", part.id),
            });
        }
        let label = if part.name.trim().is_empty() {
            part.id.as_str()
        } else {
            part.name.as_str()
        };
        validate_material_spec(&part.material, label)?;
        let solid = validate_solid(&part.geometry).map_err(|mut err| {
            err.message = format!("Komponen '{}': {}", label, err.message);
            err
        })?;
        for axis in 0..3 {
            assembly_origin_mm[axis] = assembly_origin_mm[axis].min(solid.origin_mm[axis]);
        }
        raw_solids.push(solid);
    }

    let mut parts = Vec::with_capacity(input.parts.len());
    for (part, solid) in input.parts.iter().zip(raw_solids.iter()) {
        parts.push(PreparedPart {
            id: part.id.clone(),
            name: if part.name.trim().is_empty() {
                part.id.clone()
            } else {
                part.name.clone()
            },
            material: part.material.clone(),
            solid: shift_solid_to_origin(solid, assembly_origin_mm),
        });
    }

    if input.constraints.is_empty() {
        return Err(JobError {
            code: "ERR_UNCONSTRAINED_RIGID_BODY",
            message: "Belum ada bidang tumpuan jepit pada model perakitan.".to_string(),
        });
    }
    if input.loads.is_empty() {
        return Err(JobError {
            code: "ERR_INVALID_SCHEMA",
            message: "Belum ada beban yang ditetapkan pada model perakitan.".to_string(),
        });
    }

    let mut constrained_parts = vec![false; parts.len()];
    for con in &input.constraints {
        if let Some(pid) = con.part_id.as_deref()
            && !part_index_by_id.contains_key(pid)
        {
            return Err(JobError {
                code: "ERR_INVALID_SCHEMA",
                message: format!("Tumpuan '{}' merujuk part_id '{}' yang tidak ditemukan.", con.id, pid),
            });
        }
        for (idx, p) in parts.iter().enumerate() {
            if constraint_matches_part(con, &p.id, &p.solid, assembly_origin_mm)? {
                constrained_parts[idx] = true;
            }
        }
    }

    if !constrained_parts.iter().any(|&c| c) {
        return Err(JobError {
            code: "ERR_UNCONSTRAINED_RIGID_BODY",
            message: "Bidang tumpuan jepit tidak menyentuh komponen mana pun dalam perakitan."
                .to_string(),
        });
    }

    let mut loaded_parts = vec![false; parts.len()];
    for load in &input.loads {
        if let Some(pid) = load.part_id.as_deref()
            && !part_index_by_id.contains_key(pid)
        {
            return Err(JobError {
                code: "ERR_INVALID_SCHEMA",
                message: format!("Beban '{}' merujuk part_id '{}' yang tidak ditemukan.", load.id, pid),
            });
        }
        for (idx, p) in parts.iter().enumerate() {
            if load_matches_part(load, &p.id, &p.solid, assembly_origin_mm)? {
                loaded_parts[idx] = true;
            }
        }
    }

    // Build undirected graph from joints and run BFS from constrained parts.
    let mut adj: Vec<Vec<usize>> = vec![Vec::new(); parts.len()];
    let mut joint_warnings = Vec::new();
    for joint in &input.joints {
        let _mode = JointMode::parse(&joint.mode)?;
        let a = part_index_by_id.get(&joint.part_a_id).copied();
        let b = part_index_by_id.get(&joint.part_b_id).copied();
        match (a, b) {
            (Some(ia), Some(ib)) if ia != ib => {
                adj[ia].push(ib);
                adj[ib].push(ia);
            }
            (Some(_), Some(_)) => {
                joint_warnings.push(format!(
                    "Sambungan '{}' menghubungkan komponen '{}' ke dirinya sendiri dan diabaikan.",
                    joint.id, joint.part_a_id
                ));
            }
            _ => {
                joint_warnings.push(format!(
                    "Sambungan '{}' merujuk komponen yang tidak ditemukan ({} <-> {}).",
                    joint.id, joint.part_a_id, joint.part_b_id
                ));
            }
        }
    }

    let mut visited = vec![false; parts.len()];
    let mut queue = VecDeque::new();
    for (idx, &is_fixed) in constrained_parts.iter().enumerate() {
        if is_fixed {
            visited[idx] = true;
            queue.push_back(idx);
        }
    }
    while let Some(cur) = queue.pop_front() {
        for &next in &adj[cur] {
            if !visited[next] {
                visited[next] = true;
                queue.push_back(next);
            }
        }
    }

    let disconnected_names: Vec<String> = parts
        .iter()
        .enumerate()
        .filter(|(idx, _)| !visited[*idx])
        .map(|(_, p)| p.name.clone())
        .collect();

    if !disconnected_names.is_empty() {
        return Err(JobError {
            code: "ERR_DISCONNECTED_ASSEMBLY",
            message: format!(
                "Komponen perakitan belum tersambung ke tumpuan melalui sambungan: {}. Tambahkan sambungan atau periksa posisi komponen.",
                disconnected_names.join(", ")
            ),
        });
    }

    if parts.len() > 1 && loaded_parts.iter().any(|&l| l) {
        let mut load_visited = vec![false; parts.len()];
        let mut load_queue = VecDeque::new();
        for (idx, &is_loaded) in loaded_parts.iter().enumerate() {
            if is_loaded {
                load_visited[idx] = true;
                load_queue.push_back(idx);
            }
        }
        while let Some(cur) = load_queue.pop_front() {
            for &next in &adj[cur] {
                if !load_visited[next] {
                    load_visited[next] = true;
                    load_queue.push_back(next);
                }
            }
        }
        let isolated_names: Vec<String> = parts
            .iter()
            .enumerate()
            .filter(|(idx, _)| !load_visited[*idx])
            .map(|(_, p)| p.name.clone())
            .collect();
        if !isolated_names.is_empty() {
            return Err(JobError {
                code: "ERR_DISCONNECTED_ASSEMBLY",
                message: format!(
                    "Komponen perakitan terpisah dari struktur utama berbeban: {}. Tambahkan sambungan manual atau perbesar toleransi celah.",
                    isolated_names.join(", ")
                ),
            });
        }
    }

    Ok(PreparedAssembly {
        assembly_origin_mm,
        parts,
        part_index_by_id,
        constrained_parts,
        loaded_parts,
        joint_warnings,
    })
}

#[derive(Clone)]
struct TriGeom {
    eid: usize,
    face_id: u8,
    corners: [usize; 3],
    mids: [usize; 3],
    pts: [[f64; 3]; 3],
    normal: [f64; 3],
    centroid: [f64; 3],
    area: f64,
    aabb_min: [f64; 3],
    aabb_max: [f64; 3],
}

fn aabb_overlap_with_pad(
    min_a: [f64; 3],
    max_a: [f64; 3],
    min_b: [f64; 3],
    max_b: [f64; 3],
    pad: f64,
) -> bool {
    min_a[0] - pad <= max_b[0]
        && max_a[0] + pad >= min_b[0]
        && min_a[1] - pad <= max_b[1]
        && max_a[1] + pad >= min_b[1]
        && min_a[2] - pad <= max_b[2]
        && max_a[2] + pad >= min_b[2]
}

fn part_surface_tris(mesh: &TetMesh, part_idx: usize) -> (Vec<TriGeom>, [f64; 3], [f64; 3]) {
    let mut tris = Vec::new();
    let mut bmin = [f64::INFINITY; 3];
    let mut bmax = [f64::NEG_INFINITY; 3];

    for tri in &mesh.surface_tris6 {
        if tri.part_index != part_idx {
            continue;
        }
        let (Some(&p0), Some(&p1), Some(&p2)) = (
            mesh.node_coords.get(&tri.corners[0]),
            mesh.node_coords.get(&tri.corners[1]),
            mesh.node_coords.get(&tri.corners[2]),
        ) else {
            continue;
        };
        let e1 = sub(p1, p0);
        let e2 = sub(p2, p0);
        let cr = cross(e1, e2);
        let area = 0.5 * norm(cr);
        let normal = normalize(cr).unwrap_or([0.0, 0.0, 1.0]);
        let centroid = [
            (p0[0] + p1[0] + p2[0]) / 3.0,
            (p0[1] + p1[1] + p2[1]) / 3.0,
            (p0[2] + p1[2] + p2[2]) / 3.0,
        ];
        let mut tmin = [f64::INFINITY; 3];
        let mut tmax = [f64::NEG_INFINITY; 3];
        for p in [p0, p1, p2] {
            for ax in 0..3 {
                tmin[ax] = tmin[ax].min(p[ax]);
                tmax[ax] = tmax[ax].max(p[ax]);
                bmin[ax] = bmin[ax].min(p[ax]);
                bmax[ax] = bmax[ax].max(p[ax]);
            }
        }
        tris.push(TriGeom {
            eid: tri.eid,
            face_id: tri.face_id,
            corners: tri.corners,
            mids: tri.mids,
            pts: [p0, p1, p2],
            normal,
            centroid,
            area,
            aabb_min: tmin,
            aabb_max: tmax,
        });
    }
    (tris, bmin, bmax)
}

#[derive(Clone, Copy)]
struct TriProximity {
    idx: usize,
    min_dist: f64,
    max_corner_dist: f64,
    best_dot: f64,
}

fn compute_proximity(
    src: &[TriGeom],
    dst: &[TriGeom],
    dst_bmin: [f64; 3],
    dst_bmax: [f64; 3],
    coarse_pad: f64,
) -> Vec<TriProximity> {
    let mut out = Vec::new();
    for (si, t) in src.iter().enumerate() {
        if !aabb_overlap_with_pad(t.aabb_min, t.aabb_max, dst_bmin, dst_bmax, coarse_pad) {
            continue;
        }
        let mut cand_dst: Vec<&TriGeom> = dst
            .iter()
            .filter(|d| aabb_overlap_with_pad(t.aabb_min, t.aabb_max, d.aabb_min, d.aabb_max, coarse_pad))
            .collect();
        if cand_dst.is_empty() {
            continue;
        }
        let mut corner_min = [f64::INFINITY; 3];
        let mut cent_min = f64::INFINITY;
        let mut best_dot = 0.0_f64;
        for d in cand_dst.drain(..) {
            for (ci, &p) in t.pts.iter().enumerate() {
                let dsq = point_to_triangle_dist_sq(p, d.pts[0], d.pts[1], d.pts[2]).sqrt();
                if dsq < corner_min[ci] {
                    corner_min[ci] = dsq;
                }
            }
            let dc = point_to_triangle_dist_sq(t.centroid, d.pts[0], d.pts[1], d.pts[2]).sqrt();
            if dc < cent_min {
                cent_min = dc;
                best_dot = dot(t.normal, d.normal);
            }
        }
        let min_dist = corner_min
            .iter()
            .copied()
            .fold(cent_min, f64::min);
        let max_corner_dist = corner_min.iter().copied().fold(0.0_f64, f64::max);
        out.push(TriProximity {
            idx: si,
            min_dist,
            max_corner_dist,
            best_dot,
        });
    }
    out
}

fn select_mating_indices(
    tris: &[TriGeom],
    prox: &[TriProximity],
    min_gap: f64,
    tol_mm: f64,
    mesh_max: f64,
    contact_normal: Option<[f64; 3]>,
) -> Vec<usize> {
    let face_band = min_gap + tol_mm.clamp(0.3, 2.5);
    let norm_hint = contact_normal.and_then(normalize);

    // Pass 1: clean mating faces (all corners within face_band and opposing normal).
    let mut selected: Vec<usize> = prox
        .iter()
        .filter(|p| {
            let align_ok = norm_hint
                .map(|cn| dot(tris[p.idx].normal, cn).abs() >= 0.45)
                .unwrap_or(true);
            p.max_corner_dist <= face_band && p.best_dot <= -0.25 && align_ok
        })
        .map(|p| p.idx)
        .collect();

    // Pass 2: allow edges/corners or slightly mismatched triangulation without requiring opposing normals.
    if selected.is_empty() {
        let relaxed = min_gap + tol_mm.max(1.0) + mesh_max * 0.35;
        selected = prox
            .iter()
            .filter(|p| p.min_dist <= relaxed)
            .map(|p| p.idx)
            .collect();
    }

    // Pass 3: nearest-element fallback.
    if selected.is_empty() && !prox.is_empty() {
        let mut sorted = prox.to_vec();
        sorted.sort_by(|a, b| a.min_dist.total_cmp(&b.min_dist));
        selected = sorted.into_iter().take(6).map(|p| p.idx).collect();
    }

    selected
}

fn expand_master_faces(
    all_tris: &[TriGeom],
    mating_indices: &[usize],
    mesh_max: f64,
) -> Vec<(usize, u8)> {
    let mut face_set = BTreeSet::new();
    let mut m_min = [f64::INFINITY; 3];
    let mut m_max = [f64::NEG_INFINITY; 3];
    let mut avg_n = [0.0_f64; 3];

    for &ti in mating_indices {
        let t = &all_tris[ti];
        face_set.insert((t.eid, t.face_id));
        avg_n = add(avg_n, t.normal);
        for p in t.pts {
            for ax in 0..3 {
                m_min[ax] = m_min[ax].min(p[ax]);
                m_max[ax] = m_max[ax].max(p[ax]);
            }
        }
    }

    let pad = (mesh_max * 1.35).max(15.0);
    let mean_n = normalize(avg_n);
    let ref_pt = mating_indices
        .first()
        .map(|&i| all_tris[i].centroid)
        .unwrap_or([0.0; 3]);

    for t in all_tris {
        if !aabb_overlap_with_pad(t.aabb_min, t.aabb_max, m_min, m_max, pad) {
            continue;
        }
        if let Some(mn) = mean_n
            && dot(t.normal, mn) >= 0.70
            && dot(sub(t.centroid, ref_pt), mn).abs() <= 2.0
        {
            face_set.insert((t.eid, t.face_id));
        }
    }

    face_set.into_iter().collect()
}

fn contact_patch_nodes(
    tris: &[TriGeom],
    mating_indices: &[usize],
    mesh: &TetMesh,
    fixed_set: &BTreeSet<usize>,
    used_slaves: &HashSet<usize>,
) -> (Vec<usize>, f64, [f64; 3], [f64; 3], [f64; 3]) {
    let mut nodes_set = BTreeSet::new();
    let mut total_area = 0.0_f64;
    let mut bmin = [f64::INFINITY; 3];
    let mut bmax = [f64::NEG_INFINITY; 3];
    let mut sum_pos = [0.0_f64; 3];
    let mut pos_count = 0usize;

    for &ti in mating_indices {
        let t = &tris[ti];
        total_area += t.area;
        for p in t.pts {
            for ax in 0..3 {
                bmin[ax] = bmin[ax].min(p[ax]);
                bmax[ax] = bmax[ax].max(p[ax]);
            }
        }
        for nid in t.corners.into_iter().chain(t.mids.into_iter()) {
            if !fixed_set.contains(&nid) && !used_slaves.contains(&nid) && nodes_set.insert(nid) {
                if let Some(&c) = mesh.node_coords.get(&nid) {
                    sum_pos = add(sum_pos, c);
                    pos_count += 1;
                }
            }
        }
    }

    let centroid = if pos_count > 0 {
        [
            sum_pos[0] / pos_count as f64,
            sum_pos[1] / pos_count as f64,
            sum_pos[2] / pos_count as f64,
        ]
    } else {
        [
            0.5 * (bmin[0] + bmax[0]),
            0.5 * (bmin[1] + bmax[1]),
            0.5 * (bmin[2] + bmax[2]),
        ]
    };

    (
        nodes_set.into_iter().collect(),
        total_area,
        centroid,
        bmin,
        bmax,
    )
}

fn filter_nodes_by_mode(
    eligible_nodes: &[usize],
    mesh: &TetMesh,
    mode: JointMode,
    contact_pts_shifted: &[[f64; 3]],
    centroid: [f64; 3],
    bmin: [f64; 3],
    bmax: [f64; 3],
    mesh_max: f64,
) -> Vec<usize> {
    if eligible_nodes.is_empty() || mode == JointMode::Bonded {
        return eligible_nodes.to_vec();
    }

    let mut nodes_with_dist: Vec<(usize, f64)> = Vec::with_capacity(eligible_nodes.len());
    let centers: Vec<[f64; 3]> = match mode {
        JointMode::Knockdown => {
            if contact_pts_shifted.is_empty() {
                vec![centroid]
            } else {
                contact_pts_shifted.to_vec()
            }
        }
        JointMode::Bracket => {
            if contact_pts_shifted.is_empty() {
                // Reinforce corners + centroid of contact box.
                vec![centroid, bmin, bmax]
            } else {
                contact_pts_shifted.to_vec()
            }
        }
        JointMode::Bonded => unreachable!(),
    };

    let radius = match mode {
        JointMode::Knockdown => (mesh_max * 1.15).max(12.0),
        JointMode::Bracket => (mesh_max * 1.6).max(22.0),
        JointMode::Bonded => f64::INFINITY,
    };

    for &nid in eligible_nodes {
        let Some(&p) = mesh.node_coords.get(&nid) else {
            continue;
        };
        let min_d = centers
            .iter()
            .map(|&c| norm(sub(p, c)))
            .fold(f64::INFINITY, f64::min);
        nodes_with_dist.push((nid, min_d));
    }
    nodes_with_dist.sort_by(|a, b| a.1.total_cmp(&b.1));

    let mut chosen: Vec<usize> = nodes_with_dist
        .iter()
        .filter(|&&(_, d)| d <= radius)
        .map(|&(nid, _)| nid)
        .collect();

    // Ensure knockdown never silently locks the entire face like bonded when the face is small.
    if mode == JointMode::Knockdown && contact_pts_shifted.is_empty() && eligible_nodes.len() >= 6
    {
        let cap = ((eligible_nodes.len() as f64) * 0.45).ceil() as usize;
        let cap = cap.max(3).min(eligible_nodes.len() - 1);
        if chosen.len() > cap {
            chosen.truncate(cap);
        }
    }

    if chosen.len() < 3.min(nodes_with_dist.len()) {
        chosen = nodes_with_dist
            .iter()
            .take(3.min(nodes_with_dist.len()))
            .map(|&(nid, _)| nid)
            .collect();
    }

    chosen
}

pub fn build_tie_pairs(
    assembly: &PreparedAssembly,
    mesh: &TetMesh,
    joints: &[JointInput],
    fixed_nodes: &[usize],
) -> Result<(Vec<TiePair>, Vec<String>), JobError> {
    let fixed_set: BTreeSet<usize> = fixed_nodes.iter().copied().collect();
    let mut used_slaves: HashSet<usize> = HashSet::new();
    let mut ties = Vec::new();
    let mut warnings = assembly.joint_warnings.clone();

    let part_tris: Vec<(Vec<TriGeom>, [f64; 3], [f64; 3])> = (0..assembly.parts.len())
        .map(|idx| part_surface_tris(mesh, idx))
        .collect();

    let mut active_adj: Vec<Vec<usize>> = vec![Vec::new(); assembly.parts.len()];

    for (j_idx, joint) in joints.iter().enumerate() {
        let mode = JointMode::parse(&joint.mode)?;
        let (Some(&pa_idx), Some(&pb_idx)) = (
            assembly.part_index_by_id.get(&joint.part_a_id),
            assembly.part_index_by_id.get(&joint.part_b_id),
        ) else {
            continue;
        };
        if pa_idx == pb_idx {
            continue;
        }

        let (tris_a, bmin_a, bmax_a) = &part_tris[pa_idx];
        let (tris_b, bmin_b, bmax_b) = &part_tris[pb_idx];
        if tris_a.is_empty() || tris_b.is_empty() {
            continue;
        }

        let nominal_tol = joint.gap_mm.unwrap_or(0.0).max(0.0)
            + joint.tolerance_mm.max(0.25)
            + mesh.mesh_size_max_mm * 0.45;
        let mut search_pad = (nominal_tol + 15.0).max(25.0);

        let mut prox_a = compute_proximity(tris_a, tris_b, *bmin_b, *bmax_b, search_pad);
        let mut prox_b = compute_proximity(tris_b, tris_a, *bmin_a, *bmax_a, search_pad);
        if prox_a.is_empty() || prox_b.is_empty() {
            search_pad = 60.0;
            prox_a = compute_proximity(tris_a, tris_b, *bmin_b, *bmax_b, search_pad);
            prox_b = compute_proximity(tris_b, tris_a, *bmin_a, *bmax_a, search_pad);
        }

        let min_gap_a = prox_a
            .iter()
            .map(|p| p.min_dist)
            .fold(f64::INFINITY, f64::min);
        let min_gap_b = prox_b
            .iter()
            .map(|p| p.min_dist)
            .fold(f64::INFINITY, f64::min);
        let min_observed_gap = min_gap_a.min(min_gap_b);

        if !min_observed_gap.is_finite() || min_observed_gap > (nominal_tol + 45.0).max(50.0) {
            warnings.push(format!(
                "Sambungan '{}' antara {} dan {} tidak bersentuhan (celah terlalu besar).",
                joint.id, assembly.parts[pa_idx].name, assembly.parts[pb_idx].name
            ));
            continue;
        }

        if min_observed_gap > nominal_tol {
            warnings.push(format!(
                "Sambungan '{}' antara {} dan {} memiliki celah {:.2} mm melebihi toleransi {:.2} mm; menerapkan pencocokan permukaan terdekat.",
                joint.id,
                assembly.parts[pa_idx].name,
                assembly.parts[pb_idx].name,
                min_observed_gap,
                nominal_tol
            ));
        }

        let gap_base = min_observed_gap.max(joint.gap_mm.unwrap_or(0.0).max(0.0));
        let mating_a = select_mating_indices(
            tris_a,
            &prox_a,
            gap_base,
            joint.tolerance_mm,
            mesh.mesh_size_max_mm,
            joint.contact_normal,
        );
        let mating_b = select_mating_indices(
            tris_b,
            &prox_b,
            gap_base,
            joint.tolerance_mm,
            mesh.mesh_size_max_mm,
            joint.contact_normal,
        );
        if mating_a.is_empty() || mating_b.is_empty() {
            continue;
        }

        let (elig_a, area_a, cent_a, mmin_a, mmax_a) =
            contact_patch_nodes(tris_a, &mating_a, mesh, &fixed_set, &used_slaves);
        let (elig_b, area_b, cent_b, mmin_b, mmax_b) =
            contact_patch_nodes(tris_b, &mating_b, mesh, &fixed_set, &used_slaves);

        if elig_a.is_empty() && elig_b.is_empty() {
            warnings.push(format!(
                "Sambungan '{}' dilewati karena seluruh simpul kontaknya sudah terkekang oleh tumpuan atau sambungan lain.",
                joint.id
            ));
            continue;
        }

        // Prefer smaller contact patch as SLAVE (TYPE=NODE) and larger surface as MASTER (TYPE=ELEMENT).
        // When areas are near equal, prefer non-constrained part as SLAVE.
        let prefer_a_slave = if (area_a - area_b).abs() <= area_a.max(area_b) * 0.05 {
            !assembly.constrained_parts[pa_idx] || assembly.constrained_parts[pb_idx]
        } else {
            area_a <= area_b
        };

        let a_is_slave = if prefer_a_slave {
            elig_a.len() >= 3 || elig_b.is_empty()
        } else {
            elig_b.len() < 3 && !elig_a.is_empty()
        };

        let contact_pts_shifted: Vec<[f64; 3]> = joint
            .contact_points_mm
            .iter()
            .map(|p| sub(*p, assembly.assembly_origin_mm))
            .collect();

        let (
            slave_candidates,
            slave_cent,
            slave_bmin,
            slave_bmax,
            master_all_tris,
            master_mating,
        ) = if a_is_slave {
            (elig_a, cent_a, mmin_a, mmax_a, tris_b, &mating_b)
        } else {
            (elig_b, cent_b, mmin_b, mmax_b, tris_a, &mating_a)
        };

        let mut slave_nodes = filter_nodes_by_mode(
            &slave_candidates,
            mesh,
            mode,
            &contact_pts_shifted,
            slave_cent,
            slave_bmin,
            slave_bmax,
            mesh.mesh_size_max_mm,
        );

        let mut master_faces =
            expand_master_faces(master_all_tris, master_mating, mesh.mesh_size_max_mm);
        let mut tie_tol = (gap_base + joint.tolerance_mm.max(0.25) + mesh.mesh_size_max_mm * 0.45)
            .max(1.5);

        // Verify every chosen slave node actually lies within tie_tol of selected master triangles.
        let master_tri_map: HashMap<(usize, u8), &TriGeom> = master_all_tris
            .iter()
            .map(|t| ((t.eid, t.face_id), t))
            .collect();
        let dist_to_master = |nid: usize, faces: &[(usize, u8)]| -> f64 {
            let Some(&p) = mesh.node_coords.get(&nid) else {
                return f64::INFINITY;
            };
            faces
                .iter()
                .filter_map(|key| master_tri_map.get(key))
                .map(|t| point_to_triangle_dist_sq(p, t.pts[0], t.pts[1], t.pts[2]).sqrt())
                .fold(f64::INFINITY, f64::min)
        };

        let mut matched_slaves: Vec<usize> = slave_nodes
            .iter()
            .copied()
            .filter(|&nid| dist_to_master(nid, &master_faces) <= tie_tol * 0.98)
            .collect();

        if matched_slaves.len() < 3.min(slave_nodes.len()) {
            // Nearest-element surface fallback: expand master faces around slave bbox and adjust tie tolerance.
            let pad = (mesh.mesh_size_max_mm * 1.8).max(20.0);
            let expanded_faces: Vec<(usize, u8)> = master_all_tris
                .iter()
                .filter(|t| aabb_overlap_with_pad(t.aabb_min, t.aabb_max, slave_bmin, slave_bmax, pad))
                .map(|t| (t.eid, t.face_id))
                .collect();
            if !expanded_faces.is_empty() {
                master_faces = expanded_faces;
            }
            let max_needed = slave_nodes
                .iter()
                .map(|&nid| dist_to_master(nid, &master_faces))
                .filter(|d| d.is_finite())
                .fold(0.0_f64, f64::max);
            if max_needed.is_finite() && max_needed > 0.0 {
                let new_tol = (max_needed + 1.0).max(tie_tol);
                if new_tol > tie_tol {
                    warnings.push(format!(
                        "Toleransi sambungan '{}' disesuaikan ke {:.2} mm agar simpul tepi terikat sempurna.",
                        joint.id, new_tol
                    ));
                    tie_tol = new_tol;
                }
            }
            matched_slaves = slave_nodes
                .drain(..)
                .filter(|&nid| dist_to_master(nid, &master_faces) <= tie_tol * 0.98)
                .collect();
        }

        if matched_slaves.is_empty() || master_faces.is_empty() {
            continue;
        }

        for &nid in &matched_slaves {
            used_slaves.insert(nid);
        }
        active_adj[pa_idx].push(pb_idx);
        active_adj[pb_idx].push(pa_idx);

        ties.push(TiePair {
            name: format!("TIE_{j_idx}"),
            slave_nodes: matched_slaves,
            master_faces,
            position_tolerance_mm: tie_tol,
            part_a_idx: pa_idx,
            part_b_idx: pb_idx,
        });
    }

    // Re-check effective connectivity using only ties that actually bound nodes.
    let mut visited = vec![false; assembly.parts.len()];
    let mut queue = VecDeque::new();
    for (idx, &is_fixed) in assembly.constrained_parts.iter().enumerate() {
        if is_fixed {
            visited[idx] = true;
            queue.push_back(idx);
        }
    }
    while let Some(cur) = queue.pop_front() {
        for &next in &active_adj[cur] {
            if !visited[next] {
                visited[next] = true;
                queue.push_back(next);
            }
        }
    }
    let missing_names: Vec<String> = assembly
        .parts
        .iter()
        .enumerate()
        .filter(|(idx, _)| !visited[*idx])
        .map(|(_, p)| p.name.clone())
        .collect();
    if !missing_names.is_empty() {
        return Err(JobError {
            code: "ERR_DISCONNECTED_ASSEMBLY",
            message: format!(
                "Komponen perakitan gagal terikat secara fisik ke tumpuan (celah terlalu jauh atau bidang kontak kosong): {}.",
                missing_names.join(", ")
            ),
        });
    }

    Ok((ties, warnings))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::contract::{
        AssemblyPartInput, GravityInput, MeshOptionsInput, SolverOptionsInput, SurfaceGeometryInput,
    };

    fn box_geom(lx: f64, ly: f64, lz: f64, off: [f64; 3]) -> SurfaceGeometryInput {
        let [ox, oy, oz] = off;
        SurfaceGeometryInput {
            vertices_mm: vec![
                [ox, oy, oz],
                [ox + lx, oy, oz],
                [ox + lx, oy + ly, oz],
                [ox, oy + ly, oz],
                [ox, oy, oz + lz],
                [ox + lx, oy, oz + lz],
                [ox + lx, oy + ly, oz + lz],
                [ox, oy + ly, oz + lz],
            ],
            triangles: vec![
                [0, 2, 1],
                [0, 3, 2],
                [4, 5, 6],
                [4, 6, 7],
                [0, 1, 5],
                [0, 5, 4],
                [2, 3, 7],
                [2, 7, 6],
                [0, 4, 7],
                [0, 7, 3],
                [1, 2, 6],
                [1, 6, 5],
            ],
            part_name: None,
        }
    }

    fn wood_mat() -> MaterialInput {
        MaterialInput {
            id: "multipleks_20".to_string(),
            name: "Multipleks 20 mm".to_string(),
            elastic_modulus_mpa: 9858.0,
            poisson_ratio: 0.35,
            bending_strength_mpa: 35.0,
            density_kg_m3: Some(680.0),
            ..Default::default()
        }
    }

    #[test]
    fn rejects_disconnected_part_with_part_name() {
        let input = AnalyzeStressInput {
            case_id: None,
            solver_dir: None,
            geometry: SurfaceGeometryInput::default(),
            material: MaterialInput::default(),
            constraints: vec![ConstraintInput {
                id: "c1".to_string(),
                constraint_type: "fixed".to_string(),
                label: None,
                part_id: Some("leg1".to_string()),
                polygon_mm: vec![
                    [0.0, 0.0, 0.0],
                    [40.0, 0.0, 0.0],
                    [40.0, 40.0, 0.0],
                    [0.0, 40.0, 0.0],
                ],
                holes_mm: vec![],
                plane_normal: [0.0, 0.0, -1.0],
                selection_tolerance_mm: 0.5,
            }],
            loads: vec![LoadInput {
                id: "l1".to_string(),
                entity_type: "Face".to_string(),
                label: None,
                part_id: Some("top".to_string()),
                force_n: 100.0,
                direction_vector: [0.0, 0.0, -1.0],
                segment_mm: None,
                polygon_mm: Some(vec![
                    [0.0, 0.0, 720.0],
                    [200.0, 0.0, 720.0],
                    [200.0, 200.0, 720.0],
                    [0.0, 200.0, 720.0],
                ]),
                holes_mm: vec![],
                plane_normal: Some([0.0, 0.0, 1.0]),
                selection_tolerance_mm: 0.5,
            }],
            gravity: GravityInput::default(),
            mesh_options: MeshOptionsInput::default(),
            solver_options: SolverOptionsInput::default(),
            parts: vec![
                AssemblyPartInput {
                    id: "top".to_string(),
                    name: "Daun Meja".to_string(),
                    geometry: box_geom(200.0, 200.0, 20.0, [0.0, 0.0, 700.0]),
                    material: wood_mat(),
                },
                AssemblyPartInput {
                    id: "leg1".to_string(),
                    name: "Kaki Kiri".to_string(),
                    geometry: box_geom(40.0, 40.0, 700.0, [0.0, 0.0, 0.0]),
                    material: wood_mat(),
                },
                AssemblyPartInput {
                    id: "leg2".to_string(),
                    name: "Kaki Kanan Terputus".to_string(),
                    geometry: box_geom(40.0, 40.0, 700.0, [160.0, 0.0, 0.0]),
                    material: wood_mat(),
                },
            ],
            joints: vec![JointInput {
                id: "j1".to_string(),
                part_a_id: "leg1".to_string(),
                part_b_id: "top".to_string(),
                mode: "bonded".to_string(),
                contact_points_mm: vec![],
                contact_normal: None,
                area_mm2: None,
                gap_mm: None,
                tolerance_mm: 1.5,
            }],
            lifetime_options: None,
        };

        let err = prepare_assembly(&input).unwrap_err();
        assert_eq!(err.code, "ERR_DISCONNECTED_ASSEMBLY");
        assert!(
            err.message.contains("Kaki Kanan Terputus"),
            "msg={}",
            err.message
        );
    }
}
