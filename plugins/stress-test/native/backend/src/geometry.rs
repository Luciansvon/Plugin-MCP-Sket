use crate::JobError;
use crate::contract::SurfaceGeometryInput;
use std::collections::{HashMap, HashSet};
use std::fs::File;
use std::io::{BufWriter, Write};
use std::path::Path;

#[derive(Debug, Clone)]
pub struct ValidatedSolid {
    pub origin_mm: [f64; 3],
    pub shifted_vertices_mm: Vec<[f64; 3]>,
    pub triangles: Vec<[usize; 3]>,
    pub size_mm: [f64; 3],
    pub volume_mm3: f64,
}

#[inline]
pub fn sub(a: [f64; 3], b: [f64; 3]) -> [f64; 3] {
    [a[0] - b[0], a[1] - b[1], a[2] - b[2]]
}

#[inline]
pub fn add(a: [f64; 3], b: [f64; 3]) -> [f64; 3] {
    [a[0] + b[0], a[1] + b[1], a[2] + b[2]]
}

#[inline]
pub fn scale(v: [f64; 3], s: f64) -> [f64; 3] {
    [v[0] * s, v[1] * s, v[2] * s]
}

#[inline]
pub fn dot(a: [f64; 3], b: [f64; 3]) -> f64 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

#[inline]
pub fn cross(a: [f64; 3], b: [f64; 3]) -> [f64; 3] {
    [
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    ]
}

#[inline]
pub fn norm(v: [f64; 3]) -> f64 {
    dot(v, v).sqrt()
}

#[inline]
pub fn normalize(v: [f64; 3]) -> Option<[f64; 3]> {
    let len = norm(v);
    if !len.is_finite() || len <= 1e-12 {
        None
    } else {
        Some([v[0] / len, v[1] / len, v[2] / len])
    }
}

pub fn shift_solid_to_origin(solid: &ValidatedSolid, target_origin_mm: [f64; 3]) -> ValidatedSolid {
    let delta = sub(solid.origin_mm, target_origin_mm);
    let shifted_vertices_mm = solid
        .shifted_vertices_mm
        .iter()
        .map(|&v| add(v, delta))
        .collect();
    ValidatedSolid {
        origin_mm: target_origin_mm,
        shifted_vertices_mm,
        triangles: solid.triangles.clone(),
        size_mm: solid.size_mm,
        volume_mm3: solid.volume_mm3,
    }
}

fn heal_collinear_slivers(verts: &[[f64; 3]], tris: &mut Vec<[usize; 3]>) {
    if tris.is_empty() {
        return;
    }
    let mut alive = vec![true; tris.len()];
    let mut any_edit = false;

    for _ in 0..16 {
        let mut edge_to_tri: HashMap<(usize, usize), usize> = HashMap::with_capacity(tris.len() * 3);
        let mut multi_edges: HashMap<(usize, usize), bool> = HashMap::new();
        for (ti, &[a, b, c]) in tris.iter().enumerate() {
            if !alive[ti] {
                continue;
            }
            for e in [(a, b), (b, c), (c, a)] {
                if edge_to_tri.contains_key(&e) {
                    multi_edges.insert(e, true);
                } else {
                    edge_to_tri.insert(e, ti);
                }
            }
        }

        let mut changed = false;
        let len_now = tris.len();
        for ti in 0..len_now {
            if !alive[ti] {
                continue;
            }
            let [a, b, c] = tris[ti];
            let pa = verts[a];
            let pb = verts[b];
            let pc = verts[c];
            let l01 = norm(sub(pb, pa));
            let l12 = norm(sub(pc, pb));
            let l20 = norm(sub(pa, pc));
            let longest = l01.max(l12).max(l20);
            if longest <= 1e-12 {
                continue;
            }
            let area2 = norm(cross(sub(pb, pa), sub(pc, pa)));
            if area2 > 1e-4 && (area2 / longest) >= 1e-3 {
                continue;
            }

            let (u, w, v) = if l01 >= l12 && l01 >= l20 {
                (b, c, a)
            } else if l12 >= l20 {
                (c, a, b)
            } else {
                (a, b, c)
            };

            let duv = sub(verts[v], verts[u]);
            let duw = sub(verts[w], verts[u]);
            let t = dot(duw, duv) / (longest * longest);
            if !(t > 1e-6 && t < 1.0 - 1e-6) {
                continue;
            }
            if multi_edges.contains_key(&(u, v)) {
                continue;
            }
            let Some(&tj) = edge_to_tri.get(&(u, v)) else {
                continue;
            };
            if tj == ti || !alive[tj] {
                continue;
            }

            let [ta, tb, tc] = tris[tj];
            let d = if ta == u && tb == v {
                tc
            } else if tb == u && tc == v {
                ta
            } else if tc == u && ta == v {
                tb
            } else {
                continue;
            };
            if d == w || d == u || d == v {
                continue;
            }

            alive[ti] = false;
            tris[tj] = [u, w, d];
            tris.push([w, v, d]);
            alive.push(true);
            changed = true;
            any_edit = true;
            break;
        }
        if !changed {
            break;
        }
    }

    for _ in 0..8 {
        let mut undirected: HashMap<(usize, usize), usize> = HashMap::new();
        for (ti, &[a, b, c]) in tris.iter().enumerate() {
            if !alive[ti] {
                continue;
            }
            for (u, v) in [(a, b), (b, c), (c, a)] {
                let key = if u < v { (u, v) } else { (v, u) };
                *undirected.entry(key).or_insert(0) += 1;
            }
        }
        let mut open_verts: Vec<usize> = undirected
            .iter()
            .filter(|(_, cnt)| **cnt == 1)
            .flat_map(|(&(u, v), _)| [u, v])
            .collect();
        open_verts.sort_unstable();
        open_verts.dedup();
        if open_verts.is_empty() {
            break;
        }

        let mut changed = false;
        let len_now = tris.len();
        'outer: for tj in 0..len_now {
            if !alive[tj] {
                continue;
            }
            let [ta, tb, tc] = tris[tj];
            for (u, v, d) in [(ta, tb, tc), (tb, tc, ta), (tc, ta, tb)] {
                let key = if u < v { (u, v) } else { (v, u) };
                if undirected.get(&key).copied().unwrap_or(0) != 1 {
                    continue;
                }
                let pu = verts[u];
                let pv = verts[v];
                let e = sub(pv, pu);
                let len_sq = dot(e, e);
                if len_sq <= 1e-12 {
                    continue;
                }
                let mut best_w = None;
                let mut best_t = f64::INFINITY;
                for &w in &open_verts {
                    if w == u || w == v || w == d {
                        continue;
                    }
                    let t = dot(sub(verts[w], pu), e) / len_sq;
                    if !(t > 1e-4 && t < 1.0 - 1e-4) {
                        continue;
                    }
                    let proj = add(pu, scale(e, t));
                    let diff = sub(proj, verts[w]);
                    if dot(diff, diff) < 4e-6 && t < best_t {
                        best_w = Some(w);
                        best_t = t;
                    }
                }
                if let Some(bw) = best_w {
                    tris[tj] = [u, bw, d];
                    tris.push([bw, v, d]);
                    alive.push(true);
                    changed = true;
                    any_edit = true;
                    break 'outer;
                }
            }
        }
        if !changed {
            break;
        }
    }

    if any_edit {
        let mut idx = 0usize;
        tris.retain(|_| {
            let keep = alive[idx];
            idx += 1;
            keep
        });
    }
}

pub fn validate_solid(input: &SurfaceGeometryInput) -> Result<ValidatedSolid, JobError> {
    if input.vertices_mm.len() < 4 || input.triangles.len() < 4 {
        return Err(JobError {
            code: "ERR_NON_WATERTIGHT_MESH",
            message: "Geometri belum membentuk solid 3D tertutup (jumlah simpul atau segitiga terlalu sedikit).".to_string(),
        });
    }

    let mut min_mm = [f64::INFINITY; 3];
    let mut max_mm = [f64::NEG_INFINITY; 3];
    for v in &input.vertices_mm {
        for axis in 0..3 {
            let c = v[axis];
            if !c.is_finite() {
                return Err(JobError {
                    code: "ERR_INVALID_SCHEMA",
                    message: "Koordinat geometri harus berupa angka finite dalam milimeter."
                        .to_string(),
                });
            }
            min_mm[axis] = min_mm[axis].min(c);
            max_mm[axis] = max_mm[axis].max(c);
        }
    }

    let size_mm = [
        max_mm[0] - min_mm[0],
        max_mm[1] - min_mm[1],
        max_mm[2] - min_mm[2],
    ];
    if size_mm.iter().any(|&s| !s.is_finite() || s <= 1e-3) {
        return Err(JobError {
            code: "ERR_NON_WATERTIGHT_MESH",
            message: "Komponen memiliki ketebalan atau dimensi nol sehingga tidak bisa dianalisis."
                .to_string(),
        });
    }

    let origin_mm = min_mm;
    let shifted_vertices_mm: Vec<[f64; 3]> = input
        .vertices_mm
        .iter()
        .map(|v| sub(*v, origin_mm))
        .collect();

    let v_count = shifted_vertices_mm.len();
    let mut triangles = Vec::with_capacity(input.triangles.len());

    for &[a, b, c] in &input.triangles {
        if a >= v_count || b >= v_count || c >= v_count || a == b || b == c || c == a {
            return Err(JobError {
                code: "ERR_NON_WATERTIGHT_MESH",
                message: "Indeks segitiga geometri tidak valid atau memiliki sisi degenerat."
                    .to_string(),
            });
        }
        triangles.push([a, b, c]);
    }

    heal_collinear_slivers(&shifted_vertices_mm, &mut triangles);

    let mut directed_edges: HashMap<(usize, usize), usize> =
        HashMap::with_capacity(triangles.len() * 3);
    let mut signed_vol_6 = 0.0_f64;

    for &[a, b, c] in &triangles {
        let pa = shifted_vertices_mm[a];
        let pb = shifted_vertices_mm[b];
        let pc = shifted_vertices_mm[c];
        let area2 = norm(cross(sub(pb, pa), sub(pc, pa)));
        if !area2.is_finite() || area2 <= 1e-8 {
            return Err(JobError {
                code: "ERR_NON_WATERTIGHT_MESH",
                message: "Geometri mengandung segitiga berluas nol yang tidak dapat di-mesh."
                    .to_string(),
            });
        }
        signed_vol_6 += dot(pa, cross(pb, pc));

        for (u, v) in [(a, b), (b, c), (c, a)] {
            *directed_edges.entry((u, v)).or_insert(0) += 1;
        }
    }

    for (&(u, v), &count) in &directed_edges {
        if count != 1 || directed_edges.get(&(v, u)).copied().unwrap_or(0) != 1 {
            return Err(JobError {
                code: "ERR_NON_WATERTIGHT_MESH",
                message: "Geometri papan belum tertutup rapat (solid/manifold). Periksa sisi terbuka atau rapikan komponen terlebih dahulu.".to_string(),
            });
        }
    }

    let volume_mm3 = (signed_vol_6 / 6.0).abs();
    if !volume_mm3.is_finite() || volume_mm3 <= 1e-3 {
        return Err(JobError {
            code: "ERR_NON_WATERTIGHT_MESH",
            message: "Volume komponen terlalu kecil atau hampir nol.".to_string(),
        });
    }

    if signed_vol_6 < 0.0 {
        for tri in &mut triangles {
            tri.swap(1, 2);
        }
    }

    Ok(ValidatedSolid {
        origin_mm,
        shifted_vertices_mm,
        triangles,
        size_mm,
        volume_mm3,
    })
}

/// Watertightly subdivides triangles whose longest edge exceeds `max_edge_mm`
/// while protecting ultra-thin sliver/bevel triangles from fragmentation.
pub fn subdivide_long_edges(
    solid: &ValidatedSolid,
    max_edge_mm: f64,
    max_triangles: usize,
) -> ValidatedSolid {
    if !max_edge_mm.is_finite() || max_edge_mm <= 1e-3 || solid.triangles.len() >= max_triangles {
        return solid.clone();
    }

    let mut verts = solid.shifted_vertices_mm.clone();
    let mut tris = solid.triangles.clone();
    let min_tri_height = 1.5_f64.min(max_edge_mm * 0.08).max(0.25);
    let edge_key = |u: usize, v: usize| if u < v { (u, v) } else { (v, u) };

    for _pass in 0..6 {
        if tris.len() >= max_triangles {
            break;
        }
        let mut protected_edges: HashSet<(usize, usize)> = HashSet::new();
        for &[a, b, c] in &tris {
            let va = verts[a];
            let vb = verts[b];
            let vc = verts[c];
            let longest = norm(sub(vb, va))
                .max(norm(sub(vc, vb)))
                .max(norm(sub(va, vc)));
            let area2 = norm(cross(sub(vb, va), sub(vc, va)));
            let height = area2 / longest.max(1e-12);
            if height < min_tri_height {
                protected_edges.insert(edge_key(a, b));
                protected_edges.insert(edge_key(b, c));
                protected_edges.insert(edge_key(c, a));
            }
        }

        let mut edge_mid: HashMap<(usize, usize), usize> = HashMap::new();
        'collect_edges: for &[a, b, c] in &tris {
            for (u, v) in [(a, b), (b, c), (c, a)] {
                let key = edge_key(u, v);
                if protected_edges.contains(&key) || edge_mid.contains_key(&key) {
                    continue;
                }
                if norm(sub(verts[v], verts[u])) > max_edge_mm {
                    let mid = scale(add(verts[u], verts[v]), 0.5);
                    let mid_idx = verts.len();
                    verts.push(mid);
                    edge_mid.insert(key, mid_idx);
                    if tris.len() + edge_mid.len() * 2 >= max_triangles {
                        break 'collect_edges;
                    }
                }
            }
        }
        if edge_mid.is_empty() {
            break;
        }

        let mut next_tris = Vec::with_capacity(tris.len() + edge_mid.len() * 2);

        for &[a, b, c] in &tris {
            let mab = edge_mid.get(&edge_key(a, b)).copied();
            let mbc = edge_mid.get(&edge_key(b, c)).copied();
            let mca = edge_mid.get(&edge_key(c, a)).copied();

            match (mab, mbc, mca) {
                (None, None, None) => next_tris.push([a, b, c]),
                (Some(m01), Some(m12), Some(m20)) => {
                    next_tris.push([a, m01, m20]);
                    next_tris.push([m01, b, m12]);
                    next_tris.push([m20, m12, c]);
                    next_tris.push([m01, m12, m20]);
                }
                (Some(m), None, None) => {
                    next_tris.push([a, m, c]);
                    next_tris.push([m, b, c]);
                }
                (None, Some(m), None) => {
                    next_tris.push([a, b, m]);
                    next_tris.push([a, m, c]);
                }
                (None, None, Some(m)) => {
                    next_tris.push([a, b, m]);
                    next_tris.push([m, b, c]);
                }
                _ => {
                    // Rotate so v1 sits between the two split edges (v0, v1) and (v1, v2).
                    let (v0, v1, v2, m01, m12) = match (mab, mbc, mca) {
                        (Some(m01), Some(m12), None) => (a, b, c, m01, m12),
                        (None, Some(m01), Some(m12)) => (b, c, a, m01, m12),
                        (Some(m12), None, Some(m01)) => (c, a, b, m01, m12),
                        _ => unreachable!(),
                    };
                    next_tris.push([m01, v1, m12]);
                    let d0 = sub(verts[m12], verts[v0]);
                    let d2 = sub(verts[m01], verts[v2]);
                    if dot(d0, d0) <= dot(d2, d2) {
                        next_tris.push([v0, m01, m12]);
                        next_tris.push([v0, m12, v2]);
                    } else {
                        next_tris.push([v0, m01, v2]);
                        next_tris.push([m01, m12, v2]);
                    }
                }
            }
        }
        tris = next_tris;
    }

    ValidatedSolid {
        origin_mm: solid.origin_mm,
        shifted_vertices_mm: verts,
        triangles: tris,
        size_mm: solid.size_mm,
        volume_mm3: solid.volume_mm3,
    }
}

pub fn write_ascii_stl(solid: &ValidatedSolid, path: &Path) -> Result<(), JobError> {
    let file = File::create(path).map_err(|e| JobError {
        code: "ERR_SOLVER_IO",
        message: format!("Gagal menulis berkas STL sementara: {e}"),
    })?;
    let mut writer = BufWriter::new(file);
    writeln!(writer, "solid stresstest_part").map_err(|e| JobError {
        code: "ERR_SOLVER_IO",
        message: format!("Gagal menulis header STL: {e}"),
    })?;
    for &[a, b, c] in &solid.triangles {
        let p0 = solid.shifted_vertices_mm[a];
        let p1 = solid.shifted_vertices_mm[b];
        let p2 = solid.shifted_vertices_mm[c];
        let n = normalize(cross(sub(p1, p0), sub(p2, p0))).unwrap_or([0.0, 0.0, 1.0]);
        writeln!(
            writer,
            "  facet normal {:.8} {:.8} {:.8}\n    outer loop\n      vertex {:.8} {:.8} {:.8}\n      vertex {:.8} {:.8} {:.8}\n      vertex {:.8} {:.8} {:.8}\n    endloop\n  endfacet",
            n[0], n[1], n[2], p0[0], p0[1], p0[2], p1[0], p1[1], p1[2], p2[0], p2[1], p2[2]
        )
        .map_err(|e| JobError {
            code: "ERR_SOLVER_IO",
            message: format!("Gagal menulis faset STL: {e}"),
        })?;
    }
    writeln!(writer, "endsolid stresstest_part").map_err(|e| JobError {
        code: "ERR_SOLVER_IO",
        message: format!("Gagal menutup berkas STL: {e}"),
    })?;
    writer.flush().map_err(|e| JobError {
        code: "ERR_SOLVER_IO",
        message: format!("Gagal menyimpan berkas STL: {e}"),
    })
}

pub fn point_to_segment_dist_sq(p: [f64; 3], a: [f64; 3], b: [f64; 3]) -> f64 {
    let ab = sub(b, a);
    let len_sq = dot(ab, ab);
    if len_sq <= 1e-12 {
        let d = sub(p, a);
        return dot(d, d);
    }
    let t = (dot(sub(p, a), ab) / len_sq).clamp(0.0, 1.0);
    let proj = [a[0] + t * ab[0], a[1] + t * ab[1], a[2] + t * ab[2]];
    let d = sub(p, proj);
    dot(d, d)
}

/// Closest squared Euclidean distance from point `p` to triangle `(a, b, c)` in 3D (Ericson).
pub fn point_to_triangle_dist_sq(p: [f64; 3], a: [f64; 3], b: [f64; 3], c: [f64; 3]) -> f64 {
    let ab = sub(b, a);
    let ac = sub(c, a);
    let ap = sub(p, a);

    let d1 = dot(ab, ap);
    let d2 = dot(ac, ap);
    if d1 <= 0.0 && d2 <= 0.0 {
        return dot(ap, ap);
    }

    let bp = sub(p, b);
    let d3 = dot(ab, bp);
    let d4 = dot(ac, bp);
    if d3 >= 0.0 && d4 <= d3 {
        return dot(bp, bp);
    }

    let vc = d1 * d4 - d3 * d2;
    if vc <= 0.0 && d1 >= 0.0 && d3 <= 0.0 {
        let v = d1 / (d1 - d3);
        let proj = add(a, scale(ab, v));
        let diff = sub(p, proj);
        return dot(diff, diff);
    }

    let cp = sub(p, c);
    let d5 = dot(ab, cp);
    let d6 = dot(ac, cp);
    if d6 >= 0.0 && d5 <= d6 {
        return dot(cp, cp);
    }

    let vb = d5 * d2 - d1 * d6;
    if vb <= 0.0 && d2 >= 0.0 && d6 <= 0.0 {
        let w = d2 / (d2 - d6);
        let proj = add(a, scale(ac, w));
        let diff = sub(p, proj);
        return dot(diff, diff);
    }

    let va = d3 * d6 - d5 * d4;
    if va <= 0.0 && (d4 - d3) >= 0.0 && (d5 - d6) >= 0.0 {
        let w = (d4 - d3) / ((d4 - d3) + (d5 - d6));
        let proj = add(b, scale(sub(c, b), w));
        let diff = sub(p, proj);
        return dot(diff, diff);
    }

    let denom = 1.0 / (va + vb + vc);
    let v = vb * denom;
    let w = vc * denom;
    let proj = add(a, add(scale(ab, v), scale(ac, w)));
    let diff = sub(p, proj);
    dot(diff, diff)
}

/// Computes barycentric weights `(wa, wb, wc)` of point `p` projected onto triangle `(a, b, c)`.
pub fn barycentric_coords_3d(p: [f64; 3], a: [f64; 3], b: [f64; 3], c: [f64; 3]) -> [f64; 3] {
    let v0 = sub(b, a);
    let v1 = sub(c, a);
    let v2 = sub(p, a);
    let d00 = dot(v0, v0);
    let d01 = dot(v0, v1);
    let d11 = dot(v1, v1);
    let d20 = dot(v2, v0);
    let d21 = dot(v2, v1);
    let denom = d00 * d11 - d01 * d01;
    if denom.abs() <= 1e-18 {
        return [1.0 / 3.0, 1.0 / 3.0, 1.0 / 3.0];
    }
    let v = (d11 * d20 - d01 * d21) / denom;
    let w = (d00 * d21 - d01 * d20) / denom;
    let u = 1.0 - v - w;
    [u, v, w]
}

/// Symmetric 3x3 Jacobi eigenvalue solver returning all 3 `(eigenvalue, unit_eigenvector)`
/// pairs sorted in descending eigenvalue order `(sigma_1 >= sigma_2 >= sigma_3)`.
pub fn principal_stresses_and_dirs(
    sxx: f64,
    syy: f64,
    szz: f64,
    sxy: f64,
    syz: f64,
    szx: f64,
) -> [(f64, [f64; 3]); 3] {
    let scale_val = [sxx, syy, szz, sxy, syz, szx]
        .into_iter()
        .map(f64::abs)
        .fold(0.0_f64, f64::max);
    if !scale_val.is_finite() || scale_val <= 1e-15 {
        return [
            (0.0, [1.0, 0.0, 0.0]),
            (0.0, [0.0, 1.0, 0.0]),
            (0.0, [0.0, 0.0, 1.0]),
        ];
    }

    let inv = 1.0 / scale_val;
    let mut a = [
        [sxx * inv, sxy * inv, szx * inv],
        [sxy * inv, syy * inv, syz * inv],
        [szx * inv, syz * inv, szz * inv],
    ];
    let mut v = [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]];

    for _ in 0..20 {
        let mut max_off = 0.0_f64;
        for &(p, q) in &[(0usize, 1usize), (0, 2), (1, 2)] {
            let apq = a[p][q];
            max_off = max_off.max(apq.abs());
            if apq.abs() <= 1e-13 {
                continue;
            }
            let tau = (a[q][q] - a[p][p]) / (2.0 * apq);
            let t = if tau >= 0.0 {
                1.0 / (tau + (1.0 + tau * tau).sqrt())
            } else {
                -1.0 / (-tau + (1.0 + tau * tau).sqrt())
            };
            let c = 1.0 / (1.0 + t * t).sqrt();
            let s = t * c;

            let app = a[p][p];
            let aqq = a[q][q];
            a[p][p] = app - t * apq;
            a[q][q] = aqq + t * apq;
            a[p][q] = 0.0;
            a[q][p] = 0.0;

            let r = 3 - p - q;
            let arp = a[r][p];
            let arq = a[r][q];
            a[r][p] = c * arp - s * arq;
            a[p][r] = a[r][p];
            a[r][q] = s * arp + c * arq;
            a[q][r] = a[r][q];

            for row in &mut v {
                let vip = row[p];
                let viq = row[q];
                row[p] = c * vip - s * viq;
                row[q] = s * vip + c * viq;
            }
        }
        if max_off <= 1e-13 {
            break;
        }
    }

    let mut pairs = [
        (
            a[0][0] * scale_val,
            normalize([v[0][0], v[1][0], v[2][0]]).unwrap_or([1.0, 0.0, 0.0]),
        ),
        (
            a[1][1] * scale_val,
            normalize([v[0][1], v[1][1], v[2][1]]).unwrap_or([0.0, 1.0, 0.0]),
        ),
        (
            a[2][2] * scale_val,
            normalize([v[0][2], v[1][2], v[2][2]]).unwrap_or([0.0, 0.0, 1.0]),
        ),
    ];
    pairs.sort_by(|x, y| y.0.total_cmp(&x.0));
    pairs
}

/// Computes an interior crack chord `[start_mm, end_mm]` passing through the centroid of
/// triangle `(pa, pb, pc)` along `crack_dir_unit` (already orthogonal to `tri_normal`).
pub fn compute_triangle_crack_chord(
    pa: [f64; 3],
    pb: [f64; 3],
    pc: [f64; 3],
    tri_normal: [f64; 3],
    crack_dir_unit: [f64; 3],
) -> Option<([f64; 3], [f64; 3])> {
    let center = [
        (pa[0] + pb[0] + pc[0]) / 3.0,
        (pa[1] + pb[1] + pc[1]) / 3.0,
        (pa[2] + pb[2] + pc[2]) / 3.0,
    ];
    let u = normalize(crack_dir_unit)?;
    let v = normalize(cross(tri_normal, u))?;

    let project = |p: [f64; 3]| -> [f64; 2] {
        let rel = sub(p, center);
        [dot(rel, u), dot(rel, v)]
    };
    let qa = project(pa);
    let qb = project(pb);
    let qc = project(pc);

    let mut t_hits = Vec::with_capacity(4);
    for (q0, q1) in [(qa, qb), (qb, qc), (qc, qa)] {
        if (q0[1] <= 0.0 && q1[1] >= 0.0) || (q0[1] >= 0.0 && q1[1] <= 0.0) {
            let dy = q1[1] - q0[1];
            if dy.abs() > 1e-12 {
                let alpha = (-q0[1] / dy).clamp(0.0, 1.0);
                t_hits.push(q0[0] + alpha * (q1[0] - q0[0]));
            }
        }
    }

    let (t_min, t_max) = if t_hits.len() >= 2 {
        let mn = t_hits.iter().copied().fold(f64::INFINITY, f64::min);
        let mx = t_hits.iter().copied().fold(f64::NEG_INFINITY, f64::max);
        (mn * 0.85, mx * 0.85)
    } else {
        let avg_edge = (norm(sub(pb, pa)) + norm(sub(pc, pb)) + norm(sub(pa, pc))) / 3.0;
        let half = (avg_edge * 0.25).max(1e-3);
        (-half, half)
    };

    if (t_max - t_min).abs() <= 1e-6 {
        return None;
    }

    let start_mm = add(center, scale(u, t_min));
    let end_mm = add(center, scale(u, t_max));
    Some((start_mm, end_mm))
}

fn point_to_segment_dist_sq_2d(p: [f64; 2], a: [f64; 2], b: [f64; 2]) -> f64 {
    let dx = b[0] - a[0];
    let dy = b[1] - a[1];
    let len_sq = dx * dx + dy * dy;
    if len_sq <= 1e-12 {
        return (p[0] - a[0]).powi(2) + (p[1] - a[1]).powi(2);
    }
    let t = (((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / len_sq).clamp(0.0, 1.0);
    let px = a[0] + t * dx;
    let py = a[1] + t * dy;
    (p[0] - px).powi(2) + (p[1] - py).powi(2)
}

fn point_in_ring_2d(p: [f64; 2], ring: &[[f64; 2]], tol_sq: f64) -> bool {
    if ring.len() < 3 {
        return false;
    }
    for i in 0..ring.len() {
        let a = ring[i];
        let b = ring[(i + 1) % ring.len()];
        if point_to_segment_dist_sq_2d(p, a, b) <= tol_sq {
            return true;
        }
    }
    let mut inside = false;
    let mut j = ring.len() - 1;
    for i in 0..ring.len() {
        let xi = ring[i][0];
        let yi = ring[i][1];
        let xj = ring[j][0];
        let yj = ring[j][1];
        let intersects = ((yi > p[1]) != (yj > p[1]))
            && (p[0] < (xj - xi) * (p[1] - yi) / (yj - yi) + xi);
        if intersects {
            inside = !inside;
        }
        j = i;
    }
    inside
}

pub struct PlaneMatcher {
    origin: [f64; 3],
    normal: [f64; 3],
    u_axis: [f64; 3],
    v_axis: [f64; 3],
    outer_2d: Vec<[f64; 2]>,
    holes_2d: Vec<Vec<[f64; 2]>>,
    tol_mm: f64,
}

impl PlaneMatcher {
    pub fn new(
        polygon_shifted: &[[f64; 3]],
        holes_shifted: &[Vec<[f64; 3]>],
        plane_normal: [f64; 3],
        tol_mm: f64,
    ) -> Result<Self, JobError> {
        if polygon_shifted.len() < 3 {
            return Err(JobError {
                code: "ERR_INVALID_SCHEMA",
                message: "Poligon bidang harus memiliki minimal 3 titik sudut.".to_string(),
            });
        }
        let n = normalize(plane_normal).ok_or_else(|| JobError {
            code: "ERR_INVALID_SCHEMA",
            message: "Vektor normal bidang tumpuan/beban tidak boleh nol.".to_string(),
        })?;
        let origin = polygon_shifted[0];
        let trial = if n[0].abs() < 0.9 {
            [1.0, 0.0, 0.0]
        } else {
            [0.0, 1.0, 0.0]
        };
        let u_axis = normalize(cross(n, trial)).ok_or_else(|| JobError {
            code: "ERR_INVALID_SCHEMA",
            message: "Gagal menyusun sumbu lokal bidang.".to_string(),
        })?;
        let v_axis = cross(n, u_axis);
        let project = |pt: [f64; 3]| -> [f64; 2] {
            let rel = sub(pt, origin);
            [dot(rel, u_axis), dot(rel, v_axis)]
        };
        let outer_2d = polygon_shifted.iter().copied().map(project).collect();
        let holes_2d = holes_shifted
            .iter()
            .map(|h| h.iter().copied().map(project).collect())
            .collect();
        Ok(Self {
            origin,
            normal: n,
            u_axis,
            v_axis,
            outer_2d,
            holes_2d,
            tol_mm: tol_mm.max(0.05),
        })
    }

    pub fn normal(&self) -> [f64; 3] {
        self.normal
    }

    pub fn is_on_plane(&self, p: [f64; 3]) -> bool {
        let rel = sub(p, self.origin);
        dot(rel, self.normal).abs() <= self.tol_mm
    }

    pub fn contains(&self, p: [f64; 3]) -> bool {
        let rel = sub(p, self.origin);
        if dot(rel, self.normal).abs() > self.tol_mm {
            return false;
        }
        let uv = [dot(rel, self.u_axis), dot(rel, self.v_axis)];
        let tol_sq = self.tol_mm * self.tol_mm;
        if !point_in_ring_2d(uv, &self.outer_2d, tol_sq) {
            return false;
        }
        for hole in &self.holes_2d {
            if hole.len() >= 3 && point_in_ring_2d(uv, hole, 1e-8) {
                return false;
            }
        }
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn jacobi_principal_stresses_match_analytical() {
        let p1 = principal_stresses_and_dirs(10.0, -5.0, 2.0, 0.0, 0.0, 0.0);
        assert!((p1[0].0 - 10.0).abs() < 1e-9);
        assert!(p1[0].1[0].abs() > 0.999999);
        assert!((p1[2].0 + 5.0).abs() < 1e-9);

        let p2 = principal_stresses_and_dirs(0.0, 0.0, 0.0, 12.0, 0.0, 0.0);
        assert!((p2[0].0 - 12.0).abs() < 1e-9);
        assert!((p2[0].1[0].abs() - std::f64::consts::FRAC_1_SQRT_2).abs() < 1e-9);
        assert!((p2[0].1[1].abs() - std::f64::consts::FRAC_1_SQRT_2).abs() < 1e-9);
        assert!((p2[2].0 + 12.0).abs() < 1e-9);
    }

    #[test]
    fn triangle_crack_chord_lies_inside_triangle() {
        let pa = [0.0, 0.0, 0.0];
        let pb = [10.0, 0.0, 0.0];
        let pc = [0.0, 10.0, 0.0];
        let n = [0.0, 0.0, 1.0];
        let (s, e) = compute_triangle_crack_chord(pa, pb, pc, n, [0.0, 1.0, 0.0]).unwrap();
        for pt in [s, e] {
            let w = barycentric_coords_3d(pt, pa, pb, pc);
            assert!(w.iter().all(|&wi| wi >= -1e-6 && wi <= 1.0 + 1e-6));
            assert!((w[0] + w[1] + w[2] - 1.0).abs() < 1e-9);
        }
    }

    #[test]
    fn subdivide_long_edges_preserves_watertight_manifold_and_volume() {
        let verts = vec![
            [0.0, 0.0, 0.0],
            [36.0, 0.0, 0.0],
            [36.0, 540.0, 0.0],
            [0.0, 540.0, 0.0],
            [0.0, 0.0, 640.0],
            [36.0, 0.0, 640.0],
            [36.0, 540.0, 640.0],
            [0.0, 540.0, 640.0],
        ];
        let tris = vec![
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
        ];
        let solid = validate_solid(&SurfaceGeometryInput {
            vertices_mm: verts,
            triangles: tris,
            part_name: None,
        })
        .unwrap();

        let sub_solid = subdivide_long_edges(&solid, 40.0, 12_000);
        assert!(sub_solid.triangles.len() > solid.triangles.len());

        let mut directed: HashMap<(usize, usize), usize> = HashMap::new();
        let mut signed_vol6 = 0.0;
        let mut max_edge = 0.0_f64;
        for &[a, b, c] in &sub_solid.triangles {
            let pa = sub_solid.shifted_vertices_mm[a];
            let pb = sub_solid.shifted_vertices_mm[b];
            let pc = sub_solid.shifted_vertices_mm[c];
            signed_vol6 += dot(pa, cross(pb, pc));
            for (u, v) in [(a, b), (b, c), (c, a)] {
                *directed.entry((u, v)).or_insert(0) += 1;
                max_edge = max_edge.max(norm(sub(
                    sub_solid.shifted_vertices_mm[v],
                    sub_solid.shifted_vertices_mm[u],
                )));
            }
        }
        assert!(max_edge <= 40.0 + 1e-6, "max_edge={max_edge}");
        for (&(u, v), &cnt) in &directed {
            assert_eq!(cnt, 1, "edge ({u},{v}) count={cnt}");
            assert_eq!(directed.get(&(v, u)).copied(), Some(1));
        }
        let vol = (signed_vol6 / 6.0).abs();
        assert!((vol - solid.volume_mm3).abs() < 1e-3);
    }

    #[test]
    fn subdivide_long_edges_protects_slivers_and_keeps_manifold() {
        // Box [0..24] x [0..100] x [0..450] with a 0.05 mm sliver vertex on x=0, y=0.05, z=225.
        let verts = vec![
            [0.0, 0.0, 0.0],     // 0
            [24.0, 0.0, 0.0],    // 1
            [24.0, 100.0, 0.0],  // 2
            [0.0, 100.0, 0.0],   // 3
            [0.0, 0.0, 450.0],   // 4
            [24.0, 0.0, 450.0],  // 5
            [24.0, 100.0, 450.0],// 6
            [0.0, 100.0, 450.0], // 7
            [0.0, 0.05, 225.0],  // 8 sliver vertex (height = 0.05 mm across 450 mm span)
        ];
        let tris = vec![
            [0, 3, 2], [0, 2, 1],             // z=0
            [4, 5, 6], [4, 6, 7],             // z=450
            [2, 3, 7], [2, 7, 6],             // y=100
            [1, 2, 6], [1, 6, 5],             // x=24
            [0, 1, 5], [0, 5, 8], [8, 5, 4],  // y=0 split at v8
            [4, 7, 3], [4, 3, 0], [0, 8, 4],  // x=0 + sliver [0, 8, 4]
        ];
        let solid = validate_solid(&SurfaceGeometryInput {
            vertices_mm: verts,
            triangles: tris,
            part_name: None,
        })
        .unwrap();

        let sub_solid = subdivide_long_edges(&solid, 40.0, 6_000);
        assert!(sub_solid.triangles.len() <= 6_000);
        assert!(sub_solid.triangles.len() > solid.triangles.len());
        // Sliver triangle [0, 8, 4] itself must remain unsplit/protected while normal walls subdivide.
        assert!(
            sub_solid.triangles.contains(&[0, 8, 4]),
            "Expected sliver triangle [0, 8, 4] to remain protected without fragmentation"
        );

        let mut directed: HashMap<(usize, usize), usize> = HashMap::new();
        for &[a, b, c] in &sub_solid.triangles {
            for (u, v) in [(a, b), (b, c), (c, a)] {
                *directed.entry((u, v)).or_insert(0) += 1;
            }
        }
        for (&(u, v), &cnt) in &directed {
            assert_eq!(cnt, 1, "edge ({u},{v}) count={cnt}");
            assert_eq!(directed.get(&(v, u)).copied(), Some(1));
        }
    }
}
