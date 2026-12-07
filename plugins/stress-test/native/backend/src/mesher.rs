use crate::JobError;
use crate::contract::MeshOptionsInput;
use crate::geometry::{ValidatedSolid, cross, dot, norm, normalize, sub, write_ascii_stl};
use crate::process_util::run_with_timeout;
use std::collections::HashMap;
use std::fs;
use std::path::Path;
use std::time::{Duration, Instant};

#[derive(Debug, Clone)]
pub struct SurfaceTri6 {
    pub corners: [usize; 3],
    pub mids: [usize; 3], // m01, m12, m20
    pub eid: usize,
    pub face_id: u8, // CalculiX C3D10 S1..S4 -> 1..=4
    pub part_index: usize,
}

#[derive(Debug, Clone)]
pub struct TetMesh {
    /// Node coordinates in shifted mm.
    pub node_coords: HashMap<usize, [f64; 3]>,
    pub node_ids_sorted: Vec<usize>,
    pub node_part_indices: HashMap<usize, usize>,
    /// CalculiX C3D10 element connectivity `(eid, [n0..n9])`.
    pub tets: Vec<(usize, [usize; 10])>,
    pub elem_part_indices: Vec<usize>,
    pub part_count: usize,
    pub surface_tris6: Vec<SurfaceTri6>,
    pub mesh_size_min_mm: f64,
    pub mesh_size_max_mm: f64,
}

fn analyze_solid_features(solid: &ValidatedSolid) -> (f64, bool) {
    let mut edge_norms: HashMap<(usize, usize), Vec<[f64; 3]>> =
        HashMap::with_capacity(solid.triangles.len() * 3);
    for &[a, b, c] in &solid.triangles {
        let pa = solid.shifted_vertices_mm[a];
        let pb = solid.shifted_vertices_mm[b];
        let pc = solid.shifted_vertices_mm[c];
        let Some(n) = normalize(cross(sub(pb, pa), sub(pc, pa))) else {
            continue;
        };
        for (u, v) in [(a, b), (b, c), (c, a)] {
            let key = if u < v { (u, v) } else { (v, u) };
            edge_norms.entry(key).or_default().push(n);
        }
    }

    let mut min_feature_edge = f64::INFINITY;
    let mut has_curvature = false;
    for (&(u, v), norms) in &edge_norms {
        if norms.len() < 2 {
            continue;
        }
        let d = dot(norms[0], norms[1]).clamp(-1.0, 1.0);
        let theta_deg = d.acos().to_degrees();
        if theta_deg > 15.0 {
            let edge_len = norm(sub(
                solid.shifted_vertices_mm[v],
                solid.shifted_vertices_mm[u],
            ));
            if edge_len > 1e-3 {
                min_feature_edge = min_feature_edge.min(edge_len);
            }
        }
        if theta_deg > 2.0 && theta_deg < 38.0 {
            has_curvature = true;
        }
    }
    (min_feature_edge, has_curvature)
}

pub fn choose_mesh_sizes(
    solid: &ValidatedSolid,
    opts: &MeshOptionsInput,
    part_count: usize,
) -> (f64, f64, bool) {
    let mut dims = solid.size_mm;
    dims.sort_by(|a, b| a.total_cmp(b));
    let thickness = dims[0];
    let longest = dims[2];
    let aspect = longest / thickness.max(0.1);
    let surf_area = 2.0 * (dims[0] * dims[1] + dims[1] * dims[2] + dims[0] * dims[2]);
    let diag = (dims[0].powi(2) + dims[1].powi(2) + dims[2].powi(2)).sqrt();

    let base_min = (thickness * 0.75).clamp(3.0, (diag * 0.03).max(4.0));
    let (mut min_sz, adaptive) = if let Some(explicit) = opts
        .min_element_size_mm
        .filter(|v| v.is_finite() && *v > 0.2)
    {
        (explicit, false)
    } else {
        let (min_feat, has_curv) = analyze_solid_features(solid);
        let adaptive_floor = (thickness * 0.35).max(diag * 0.008).max(3.0);
        let assembly_floor = if part_count >= 4 {
            (diag * 0.011).max(adaptive_floor)
        } else {
            adaptive_floor
        };
        let safe_floor = assembly_floor.min(base_min);
        if min_feat.is_finite() && min_feat < base_min * 0.85 {
            ((min_feat * 1.1).clamp(safe_floor, base_min), true)
        } else if has_curv {
            ((base_min * 0.65).clamp(safe_floor, base_min), true)
        } else {
            (base_min, false)
        }
    };

    let h_budget = if part_count >= 2 {
        let tri_cap = (5_500.0 / (part_count as f64).sqrt()).clamp(900.0, 2200.0);
        (surf_area / (0.433 * tri_cap)).sqrt()
    } else if aspect > 80.0 {
        (surf_area / (0.433 * 14_000.0)).sqrt()
    } else {
        0.0
    };

    let max_default = (diag * 0.015).clamp(base_min * 1.4, (thickness * 1.35).max(base_min * 1.4));
    let max_sz = opts
        .max_element_size_mm
        .filter(|v| v.is_finite() && *v > 0.2)
        .unwrap_or_else(|| max_default.max(h_budget))
        .max(min_sz)
        .min(80.0);

    if opts.min_element_size_mm.is_none() && part_count >= 2 && h_budget > max_default {
        min_sz = min_sz.max((max_sz * 0.65).min(max_sz));
    }

    let min_layers = opts.min_thickness_layers.max(1) as f64;
    if opts.min_element_size_mm.is_none()
        && min_layers >= 2.0
        && part_count <= 4
        && (4.0..=15.0).contains(&thickness)
    {
        let layer_target = (thickness / min_layers.min(2.0)).max(diag * 0.0045).max(3.5);
        min_sz = min_sz.min(layer_target);
    }

    (min_sz, max_sz, adaptive)
}

fn is_noise_gmsh_line(trimmed: &str) -> bool {
    let lower = trimmed.to_ascii_lowercase();
    if lower.contains("mesh generation error summary")
        || lower.contains("check the full log for details")
    {
        return true;
    }
    if lower.ends_with("warnings")
        || lower.ends_with("warning")
        || lower.ends_with("errors")
        || lower.ends_with("error")
        || lower.contains(" 0 errors")
    {
        let stripped = lower
            .trim_start_matches("error")
            .trim_start_matches("warning")
            .trim_start_matches(':')
            .trim();
        let first_word = stripped.split_whitespace().next().unwrap_or("");
        if first_word.parse::<usize>().is_ok() {
            return true;
        }
    }
    let body = trimmed
        .strip_prefix("Error")
        .or_else(|| trimmed.strip_prefix("Fatal"))
        .unwrap_or(trimmed)
        .trim_start_matches(':')
        .trim();
    body.is_empty() || body.chars().all(|c| c == '-' || c == '=' || c == '*')
}

pub fn extract_gmsh_error(stdout: &str, stderr: &str) -> String {
    let lines = stderr.lines().chain(stdout.lines());
    let mut first_meaningful: Option<String> = None;
    for raw in lines {
        let trimmed = raw.trim();
        if trimmed.is_empty() {
            continue;
        }
        let lower = trimmed.to_ascii_lowercase();
        if !(lower.contains("error") || lower.contains("fatal")) {
            continue;
        }
        if is_noise_gmsh_line(trimmed) {
            continue;
        }
        first_meaningful = Some(trimmed.to_string());
        break;
    }
    if let Some(msg) = first_meaningful {
        return msg;
    }
    stderr
        .lines()
        .chain(stdout.lines())
        .map(str::trim)
        .rfind(|l| !l.is_empty() && !is_noise_gmsh_line(l))
        .unwrap_or("Proses pembentukan jaring volumetrik tidak menghasilkan elemen yang valid.")
        .to_string()
}

fn run_gmsh_script(
    gmsh_exe: &Path,
    workdir: &Path,
    geo_name: &str,
    msh_name: &str,
    geo_content: &str,
    cli_args: &[&str],
    timeout: Duration,
) -> Result<(std::path::PathBuf, String), JobError> {
    let geo_path = workdir.join(geo_name);
    let msh_path = workdir.join(msh_name);
    let _ = fs::remove_file(&msh_path);
    fs::write(&geo_path, geo_content).map_err(|e| JobError {
        code: "ERR_SOLVER_IO",
        message: format!("Gagal menulis skrip meshing Gmsh: {e}"),
    })?;

    match run_with_timeout(gmsh_exe, cli_args, workdir, &[], timeout) {
        Ok(out) => {
            if out.success && msh_path.is_file() {
                Ok((msh_path, String::new()))
            } else {
                Ok((msh_path, extract_gmsh_error(&out.stdout, &out.stderr)))
            }
        }
        Err(err) => Ok((msh_path, err.message)),
    }
}

#[allow(clippy::too_many_arguments)]
fn mesh_part_with_fallbacks(
    gmsh_exe: &Path,
    workdir: &Path,
    solid: &ValidatedSolid,
    stl_name: &str,
    geo_stem: &str,
    mesh_min: f64,
    mesh_max: f64,
    adaptive: bool,
    is_assembly_part: bool,
    part_index: usize,
    part_label: Option<&str>,
    node_offset: usize,
    elem_offset: usize,
    remaining_timeout: Duration,
) -> Result<ParsedPartMesh, JobError> {
    let geo_name = format!("{geo_stem}.geo");
    let msh_name = format!("{geo_stem}.msh");
    let mut last_err = String::new();
    let raw_tris = solid.triangles.len();

    if raw_tris <= 12_000 {
        // Tingkat 1: Remesh standar (kotak polos memakai sudut klasik; adaptif memakai ClassifySurfaces{30,1,1,60} tanpa MeshSizeFromCurvature)
        let tier1_geo = if adaptive {
            format!(
                r#"Merge "{stl_name}";
ClassifySurfaces{{30 * Pi / 180, 1, 1, 60 * Pi / 180}};
CreateGeometry;
Surface Loop(1) = Surface{{:}};
Volume(1) = {{1}};
Physical Volume("solid") = {{1}};
Mesh.MeshSizeMin = {mesh_min:.6};
Mesh.MeshSizeMax = {mesh_max:.6};
Mesh.ElementOrder = 2;
Mesh.SecondOrderIncomplete = 1;
Mesh.SecondOrderLinear = 1;
Mesh.Optimize = 1;
"#
            )
        } else {
            format!(
                r#"Merge "{stl_name}";
ClassifySurfaces{{40 * Pi / 180, 1, 1, 180 * Pi / 180}};
CreateGeometry;
Surface Loop(1) = Surface{{:}};
Volume(1) = {{1}};
Physical Volume("solid") = {{1}};
Mesh.MeshSizeMin = {mesh_min:.6};
Mesh.MeshSizeMax = {mesh_max:.6};
Mesh.ElementOrder = 2;
Mesh.SecondOrderIncomplete = 1;
Mesh.SecondOrderLinear = 1;
"#
            )
        };
        let tier1_timeout = if is_assembly_part && adaptive {
            remaining_timeout.min(Duration::from_secs(18)).max(Duration::from_secs(3))
        } else {
            remaining_timeout
        };
        let (msh1, err1) = run_gmsh_script(
            gmsh_exe,
            workdir,
            &geo_name,
            &msh_name,
            &tier1_geo,
            &[&geo_name, "-3", "-format", "msh2", "-o", &msh_name],
            tier1_timeout,
        )?;
        if err1.is_empty() && msh1.is_file() {
            match parse_msh2_part(&msh1, part_index, node_offset, elem_offset) {
                Ok(parsed) => return Ok(parsed),
                Err(e) => last_err = e.message,
            }
        } else if !err1.is_empty() {
            last_err = err1;
        }

        // Tingkat 2: Remesh pemecahan sudut kecil 30 deg + Frontal-Delaunay 2D
        let min_t2 = (mesh_min * 1.35).min(mesh_max);
        let tier2_geo = format!(
            r#"Merge "{stl_name}";
ClassifySurfaces{{40 * Pi / 180, 1, 1, 30 * Pi / 180}};
CreateGeometry;
Surface Loop(1) = Surface{{:}};
Volume(1) = {{1}};
Physical Volume("solid") = {{1}};
Mesh.Algorithm = 6;
Mesh.MeshSizeMin = {min_t2:.6};
Mesh.MeshSizeMax = {mesh_max:.6};
Mesh.ElementOrder = 2;
Mesh.SecondOrderIncomplete = 1;
Mesh.SecondOrderLinear = 1;
"#
        );
        let tier2_timeout = remaining_timeout.min(Duration::from_secs(15)).max(Duration::from_secs(3));
        let (msh2, err2) = run_gmsh_script(
            gmsh_exe,
            workdir,
            &geo_name,
            &msh_name,
            &tier2_geo,
            &[&geo_name, "-3", "-format", "msh2", "-o", &msh_name],
            tier2_timeout,
        )?;
        if err2.is_empty() && msh2.is_file() {
            match parse_msh2_part(&msh2, part_index, node_offset, elem_offset) {
                Ok(parsed) => return Ok(parsed),
                Err(e) => last_err = e.message,
            }
        } else if !err2.is_empty() {
            last_err = err2;
        }
    }

    // Tingkat 3: Subdivisi sisi panjang (melindungi segitiga pipih/pinggulan) + Delaunay 3D
    let max_raw_edge = solid
        .triangles
        .iter()
        .flat_map(|&[a, b, c]| {
            let va = solid.shifted_vertices_mm[a];
            let vb = solid.shifted_vertices_mm[b];
            let vc = solid.shifted_vertices_mm[c];
            [norm(sub(vb, va)), norm(sub(vc, vb)), norm(sub(va, vc))]
        })
        .fold(0.0_f64, f64::max);
    let edge_limit = (mesh_max * 1.4).max(20.0);
    if max_raw_edge > edge_limit && raw_tris < 6_000 {
        let subdiv = crate::geometry::subdivide_long_edges(
            solid,
            (mesh_max * 1.25).max(mesh_min * 1.5),
            6_000,
        );
        if subdiv.triangles.len() > raw_tris {
            let subdiv_name = format!("{geo_stem}_subdiv.stl");
            write_ascii_stl(&subdiv, &workdir.join(&subdiv_name))?;
            let tier3_geo = format!(
                r#"Merge "{subdiv_name}";
Surface Loop(1) = {{1}};
Volume(1) = {{1}};
Physical Volume("solid") = {{1}};
Mesh.MeshSizeMin = {mesh_min:.6};
Mesh.MeshSizeMax = {mesh_max:.6};
Mesh.ElementOrder = 2;
Mesh.SecondOrderIncomplete = 1;
Mesh.SecondOrderLinear = 1;
"#
            );
            let tier3_timeout = remaining_timeout.min(Duration::from_secs(12)).max(Duration::from_secs(3));
            let (msh3, err3) = run_gmsh_script(
                gmsh_exe,
                workdir,
                &geo_name,
                &msh_name,
                &tier3_geo,
                &[&geo_name, "-3", "-format", "msh2", "-o", &msh_name],
                tier3_timeout,
            )?;
            if err3.is_empty() && msh3.is_file() {
                match parse_msh2_part(&msh3, part_index, node_offset, elem_offset) {
                    Ok(parsed) => return Ok(parsed),
                    Err(e) => last_err = e.message,
                }
            } else if !err3.is_empty() {
                last_err = err3;
            }
        }
    }

    // Tingkat 4: Meshing volume langsung dari STL asli apa adanya (Delaunay 3D)
    let extend_opt = if raw_tris >= 1_500 {
        "Mesh.MeshSizeExtendFromBoundary = 0;\n"
    } else {
        ""
    };
    let tier4_refine = raw_tris < 400;
    let tier4_geo = if tier4_refine {
        format!(
            r#"Merge "{stl_name}";
Surface Loop(1) = {{1}};
Volume(1) = {{1}};
Physical Volume("solid") = {{1}};
Mesh.MeshSizeMin = {mesh_min:.6};
Mesh.MeshSizeMax = {mesh_max:.6};
Mesh.SecondOrderIncomplete = 1;
Mesh.SecondOrderLinear = 1;
Mesh 3;
RefineMesh;
SetOrder 2;
"#
        )
    } else {
        format!(
            r#"Merge "{stl_name}";
Surface Loop(1) = {{1}};
Volume(1) = {{1}};
Physical Volume("solid") = {{1}};
{extend_opt}Mesh.MeshSizeMin = {mesh_min:.6};
Mesh.MeshSizeMax = {mesh_max:.6};
Mesh.ElementOrder = 2;
Mesh.SecondOrderIncomplete = 1;
Mesh.SecondOrderLinear = 1;
"#
        )
    };
    let tier4_timeout = remaining_timeout.min(Duration::from_secs(25)).max(Duration::from_secs(3));
    let (msh4, err4) = if tier4_refine {
        run_gmsh_script(
            gmsh_exe,
            workdir,
            &geo_name,
            &msh_name,
            &tier4_geo,
            &[&geo_name, "-format", "msh2", "-save", "-o", &msh_name],
            tier4_timeout,
        )?
    } else {
        run_gmsh_script(
            gmsh_exe,
            workdir,
            &geo_name,
            &msh_name,
            &tier4_geo,
            &[&geo_name, "-3", "-format", "msh2", "-o", &msh_name],
            tier4_timeout,
        )?
    };
    if err4.is_empty() && msh4.is_file() {
        match parse_msh2_part(&msh4, part_index, node_offset, elem_offset) {
            Ok(parsed) => return Ok(parsed),
            Err(e) => last_err = e.message,
        }
    } else if !err4.is_empty() {
        last_err = err4;
    }

    // Tingkat 5: Meshing volume langsung dari STL asli dengan algoritma HXT 3D multi-thread
    let tier5_geo = format!(
        r#"Merge "{stl_name}";
Surface Loop(1) = {{1}};
Volume(1) = {{1}};
Physical Volume("solid") = {{1}};
Mesh.Algorithm3D = 10;
Mesh.MaxNumThreads3D = 4;
{extend_opt}Mesh.MeshSizeMin = {mesh_min:.6};
Mesh.MeshSizeMax = {mesh_max:.6};
Mesh.ElementOrder = 2;
Mesh.SecondOrderIncomplete = 1;
Mesh.SecondOrderLinear = 1;
"#
    );
    let tier5_timeout = remaining_timeout.min(Duration::from_secs(25)).max(Duration::from_secs(3));
    let (msh5, err5) = run_gmsh_script(
        gmsh_exe,
        workdir,
        &geo_name,
        &msh_name,
        &tier5_geo,
        &[&geo_name, "-3", "-format", "msh2", "-o", &msh_name],
        tier5_timeout,
    )?;
    if err5.is_empty() && msh5.is_file() {
        match parse_msh2_part(&msh5, part_index, node_offset, elem_offset) {
            Ok(parsed) => return Ok(parsed),
            Err(e) => last_err = e.message,
        }
    } else if !err5.is_empty() {
        last_err = err5;
    }

    let part_tag = if is_assembly_part {
        match part_label.map(str::trim).filter(|s| !s.is_empty()) {
            Some(label) => format!(" pada bagian #{} ({label})", part_index + 1),
            None => format!(" pada bagian #{}", part_index + 1),
        }
    } else {
        String::new()
    };
    Err(JobError {
        code: "ERR_MESH_FAILED",
        message: format!("Gmsh gagal membentuk jaring volumetrik C3D10{part_tag}. {last_err}")
            .trim()
            .to_string(),
    })
}

pub fn generate_c3d10_mesh(
    gmsh_exe: &Path,
    workdir: &Path,
    stl_name: &str,
    solid: &ValidatedSolid,
    opts: &MeshOptionsInput,
    timeout: Duration,
) -> Result<TetMesh, JobError> {
    let (mesh_min, mesh_max, adaptive) = choose_mesh_sizes(solid, opts, 1);
    let part = mesh_part_with_fallbacks(
        gmsh_exe,
        workdir,
        solid,
        stl_name,
        "model",
        mesh_min,
        mesh_max,
        adaptive,
        false,
        0,
        None,
        0,
        0,
        timeout,
    )?;

    let mut node_ids_sorted: Vec<usize> = part.node_coords.keys().copied().collect();
    node_ids_sorted.sort_unstable();
    let elem_part_indices = vec![0usize; part.tets.len()];

    Ok(TetMesh {
        node_coords: part.node_coords,
        node_ids_sorted,
        node_part_indices: part.node_part_indices,
        tets: part.tets,
        elem_part_indices,
        part_count: 1,
        surface_tris6: part.surface_tris6,
        mesh_size_min_mm: mesh_min,
        mesh_size_max_mm: mesh_max,
    })
}

pub fn generate_assembly_c3d10_mesh(
    gmsh_exe: &Path,
    workdir: &Path,
    solids: &[ValidatedSolid],
    part_names: &[String],
    opts: &MeshOptionsInput,
    started: Instant,
    total_timeout: Duration,
) -> Result<TetMesh, JobError> {
    if solids.is_empty() {
        return Err(JobError {
            code: "ERR_INVALID_SCHEMA",
            message: "Daftar komponen perakitan kosong.".to_string(),
        });
    }

    let mut node_coords = HashMap::new();
    let mut node_part_indices = HashMap::new();
    let mut tets = Vec::new();
    let mut elem_part_indices = Vec::new();
    let mut surface_tris6 = Vec::new();

    let mut next_node_offset = 0usize;
    let mut next_elem_offset = 0usize;
    let mut mesh_min_global = f64::INFINITY;
    let mut mesh_max_global = 0.0_f64;

    for (part_idx, solid) in solids.iter().enumerate() {
        let stl_name = format!("part_{part_idx}.stl");
        let geo_stem = format!("part_{part_idx}");
        write_ascii_stl(solid, &workdir.join(&stl_name))?;

        let (mesh_min, mesh_max, adaptive) = choose_mesh_sizes(solid, opts, solids.len());
        mesh_min_global = mesh_min_global.min(mesh_min);
        mesh_max_global = mesh_max_global.max(mesh_max);

        let remaining = total_timeout
            .saturating_sub(started.elapsed())
            .max(Duration::from_secs(5));
        let part_label = part_names.get(part_idx).map(String::as_str);
        let part = mesh_part_with_fallbacks(
            gmsh_exe,
            workdir,
            solid,
            &stl_name,
            &geo_stem,
            mesh_min,
            mesh_max,
            adaptive,
            true,
            part_idx,
            part_label,
            next_node_offset,
            next_elem_offset,
            remaining,
        )?;

        next_node_offset = part.max_node_id;
        next_elem_offset = part.max_elem_id;

        node_coords.extend(part.node_coords);
        node_part_indices.extend(part.node_part_indices);
        elem_part_indices.extend(std::iter::repeat_n(part_idx, part.tets.len()));
        tets.extend(part.tets);
        surface_tris6.extend(part.surface_tris6);
    }

    let mut node_ids_sorted: Vec<usize> = node_coords.keys().copied().collect();
    node_ids_sorted.sort_unstable();

    Ok(TetMesh {
        node_coords,
        node_ids_sorted,
        node_part_indices,
        tets,
        elem_part_indices,
        part_count: solids.len(),
        surface_tris6,
        mesh_size_min_mm: mesh_min_global,
        mesh_size_max_mm: mesh_max_global,
    })
}

struct ParsedPartMesh {
    node_coords: HashMap<usize, [f64; 3]>,
    node_part_indices: HashMap<usize, usize>,
    tets: Vec<(usize, [usize; 10])>,
    surface_tris6: Vec<SurfaceTri6>,
    max_node_id: usize,
    max_elem_id: usize,
}

fn parse_msh2_part(
    path: &Path,
    part_index: usize,
    node_offset: usize,
    elem_offset: usize,
) -> Result<ParsedPartMesh, JobError> {
    let content = fs::read_to_string(path).map_err(|e| JobError {
        code: "ERR_MESH_FAILED",
        message: format!("Gagal membaca keluaran jaring Gmsh: {e}"),
    })?;

    let mut lines = content.lines();
    let mut node_coords = HashMap::new();
    let mut node_part_indices = HashMap::new();
    let mut tets = Vec::new();
    let mut max_node_id = node_offset;
    let mut max_elem_id = elem_offset;

    while let Some(line) = lines.next() {
        let trimmed = line.trim();
        if trimmed == "$Nodes" {
            let count_line = lines.next().ok_or_else(|| JobError {
                code: "ERR_MESH_FAILED",
                message: "Format $Nodes Gmsh tidak lengkap.".to_string(),
            })?;
            let count: usize = count_line.trim().parse().map_err(|_| JobError {
                code: "ERR_MESH_FAILED",
                message: "Jumlah simpul Gmsh tidak valid.".to_string(),
            })?;
            node_coords.reserve(count);
            node_part_indices.reserve(count);
            for _ in 0..count {
                let nline = lines.next().ok_or_else(|| JobError {
                    code: "ERR_MESH_FAILED",
                    message: "Data simpul Gmsh terpotong.".to_string(),
                })?;
                let mut parts = nline.split_whitespace();
                let raw_id: usize = parts
                    .next()
                    .and_then(|s| s.parse().ok())
                    .ok_or_else(|| JobError {
                        code: "ERR_MESH_FAILED",
                        message: "ID simpul Gmsh tidak valid.".to_string(),
                    })?;
                let x: f64 = parts
                    .next()
                    .and_then(|s| s.parse().ok())
                    .ok_or_else(|| JobError {
                        code: "ERR_MESH_FAILED",
                        message: "Koordinat X simpul Gmsh tidak valid.".to_string(),
                    })?;
                let y: f64 = parts
                    .next()
                    .and_then(|s| s.parse().ok())
                    .ok_or_else(|| JobError {
                        code: "ERR_MESH_FAILED",
                        message: "Koordinat Y simpul Gmsh tidak valid.".to_string(),
                    })?;
                let z: f64 = parts
                    .next()
                    .and_then(|s| s.parse().ok())
                    .ok_or_else(|| JobError {
                        code: "ERR_MESH_FAILED",
                        message: "Koordinat Z simpul Gmsh tidak valid.".to_string(),
                    })?;
                let id = raw_id + node_offset;
                max_node_id = max_node_id.max(id);
                node_coords.insert(id, [x, y, z]);
                node_part_indices.insert(id, part_index);
            }
        } else if trimmed == "$Elements" {
            let count_line = lines.next().ok_or_else(|| JobError {
                code: "ERR_MESH_FAILED",
                message: "Format $Elements Gmsh tidak lengkap.".to_string(),
            })?;
            let count: usize = count_line.trim().parse().map_err(|_| JobError {
                code: "ERR_MESH_FAILED",
                message: "Jumlah elemen Gmsh tidak valid.".to_string(),
            })?;
            for _ in 0..count {
                let eline = lines.next().ok_or_else(|| JobError {
                    code: "ERR_MESH_FAILED",
                    message: "Data elemen Gmsh terpotong.".to_string(),
                })?;
                let vals: Vec<usize> = eline
                    .split_whitespace()
                    .filter_map(|s| s.parse().ok())
                    .collect();
                if vals.len() < 4 {
                    continue;
                }
                let raw_eid = vals[0];
                let etype = vals[1];
                let ntags = vals[2];
                if etype == 11 && vals.len() == 3 + ntags + 10 {
                    let raw = &vals[3 + ntags..];
                    // Gmsh msh2 tet10 -> CalculiX C3D10 swaps the last two mid-side nodes (indices 8 and 9).
                    let conn = [
                        raw[0] + node_offset,
                        raw[1] + node_offset,
                        raw[2] + node_offset,
                        raw[3] + node_offset,
                        raw[4] + node_offset,
                        raw[5] + node_offset,
                        raw[6] + node_offset,
                        raw[7] + node_offset,
                        raw[9] + node_offset,
                        raw[8] + node_offset,
                    ];
                    let eid = raw_eid + elem_offset;
                    max_elem_id = max_elem_id.max(eid);
                    tets.push((eid, conn));
                }
            }
        }
    }

    if node_coords.is_empty() || tets.is_empty() {
        return Err(JobError {
            code: "ERR_MESH_FAILED",
            message: "Gmsh tidak menghasilkan elemen tetrahedral kuadratik C3D10.".to_string(),
        });
    }

    let mut bad_vol_count = 0usize;
    for &(_, c) in &tets {
        let (Some(&p0), Some(&p1), Some(&p2), Some(&p3)) = (
            node_coords.get(&c[0]),
            node_coords.get(&c[1]),
            node_coords.get(&c[2]),
            node_coords.get(&c[3]),
        ) else {
            bad_vol_count += 1;
            continue;
        };
        let vol6 = dot(sub(p1, p0), cross(sub(p2, p0), sub(p3, p0)));
        if !vol6.is_finite() || vol6 <= 1e-12 {
            bad_vol_count += 1;
        }
    }
    if bad_vol_count > 0 {
        return Err(JobError {
            code: "ERR_MESH_FAILED",
            message: format!("Jaring memiliki {bad_vol_count} elemen terbalik/kempes."),
        });
    }

    // CalculiX C3D10 edge mid-side mapping:
    // 4=(0,1), 5=(1,2), 6=(2,0), 7=(0,3), 8=(1,3), 9=(2,3)
    // CalculiX C3D10 face labels:
    // S1=(0,1,2), S2=(0,1,3), S3=(1,2,3), S4=(2,0,3)
    const TET_FACES: [(u8, usize, usize, usize, usize, usize, usize); 4] = [
        (1, 0, 2, 1, 6, 5, 4),
        (2, 0, 1, 3, 4, 8, 7),
        (3, 1, 2, 3, 5, 9, 8),
        (4, 2, 0, 3, 6, 7, 9),
    ];

    let mut face_counts: HashMap<[usize; 3], (u32, SurfaceTri6)> =
        HashMap::with_capacity(tets.len() * 2);
    for &(eid, c) in &tets {
        for &(face_id, i0, i1, i2, m01, m12, m20) in &TET_FACES {
            let mut key = [c[i0], c[i1], c[i2]];
            key.sort_unstable();
            let tri = SurfaceTri6 {
                corners: [c[i0], c[i1], c[i2]],
                mids: [c[m01], c[m12], c[m20]],
                eid,
                face_id,
                part_index,
            };
            face_counts
                .entry(key)
                .and_modify(|e| e.0 += 1)
                .or_insert((1, tri));
        }
    }

    let surface_tris6: Vec<SurfaceTri6> = face_counts
        .into_values()
        .filter_map(|(cnt, tri)| if cnt == 1 { Some(tri) } else { None })
        .collect();

    if surface_tris6.is_empty() {
        return Err(JobError {
            code: "ERR_MESH_FAILED",
            message: "Gagal mengekstrak permukaan batas luar dari jaring volume.".to_string(),
        });
    }

    Ok(ParsedPartMesh {
        node_coords,
        node_part_indices,
        tets,
        surface_tris6,
        max_node_id,
        max_elem_id,
    })
}

#[cfg(test)]
mod tests {
    use super::extract_gmsh_error;

    #[test]
    fn skips_decorative_gmsh_summary_lines_and_keeps_root_error() {
        let stderr = "\
Error   : Surface mesh is self-intersecting
Error   : ------------------------------
Error   : Mesh generation error summary
Error   :     0 warnings
Error   :     1 error
Error   : Check the full log for details
Error   : ------------------------------
";
        assert_eq!(
            extract_gmsh_error("", stderr),
            "Error   : Surface mesh is self-intersecting"
        );
    }

    #[test]
    fn choose_mesh_sizes_caps_thin_assembly_panels_while_preserving_single_part() {
        use super::choose_mesh_sizes;
        use crate::contract::{MeshOptionsInput, SurfaceGeometryInput};
        use crate::geometry::validate_solid;

        let make_box = |lx: f64, ly: f64, lz: f64| {
            validate_solid(&SurfaceGeometryInput {
                vertices_mm: vec![
                    [0.0, 0.0, 0.0],
                    [lx, 0.0, 0.0],
                    [lx, ly, 0.0],
                    [0.0, ly, 0.0],
                    [0.0, 0.0, lz],
                    [lx, 0.0, lz],
                    [lx, ly, lz],
                    [0.0, ly, lz],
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
            })
            .unwrap()
        };

        let opts = MeshOptionsInput::default();
        let thin_sheet = make_box(926.0, 506.0, 6.0);
        let (min_sheet, max_sheet, _) = choose_mesh_sizes(&thin_sheet, &opts, 9);
        assert!(max_sheet >= 18.0, "max_sheet={max_sheet}");
        assert!(min_sheet >= 7.0, "min_sheet={min_sheet}");

        let kasus_01 = make_box(1381.0, 994.0, 20.0);
        let (min_single, max_single, _) = choose_mesh_sizes(&kasus_01, &opts, 1);
        assert!(
            (24.0..=27.0).contains(&max_single),
            "single-part KASUS-01 max_single={max_single}, min_single={min_single}"
        );
    }
}
