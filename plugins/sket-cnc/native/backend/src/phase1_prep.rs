use crate::geom2d::{
    bbox_2d, clean_polygon, dist, ensure_ccw, fit_circle, is_simple_polygon,
    rotate_poly_90_cw_shifted, signed_area, translate_poly,
};
use crate::model::{
    CircleFit, CornerReliefConfig, DrillFeature, JobError, NestAndDxfResult, PartSpec, PlacedPart,
    PocketFeature, SheetConfig, SheetPlacement,
};
use std::collections::BTreeSet;
use std::fmt::Write as _;

#[derive(Clone, Copy)]
struct FreeRect {
    x: f64,
    y: f64,
    w: f64,
    h: f64,
}

struct SheetBin {
    free_rects: Vec<FreeRect>,
    placed: Vec<PlacedPart>,
    used_area: f64,
    stock_thickness_mm: f64,
}

/// Apply dogbone or t_bone relief loops to ~90 degree concave corners of a closed CCW polygon.
/// For internal pockets/holes (clockwise or treated as inside cutouts), concave corners are internal corners
/// where interior angle < 180 deg for pocket boundary vs > 180 deg for outer contour.
/// Here `is_internal_cutout` = true adds outward corner lobes so a square tenon fits inside a pocket/hole;
/// `is_internal_cutout` = false adds inward corner lobes at concave notches of an outer contour.
pub fn apply_corner_reliefs(
    poly: &[[f64; 2]],
    mode: &str,
    tool_diameter_mm: f64,
    is_internal_cutout: bool,
) -> (Vec<[f64; 2]>, usize) {
    relieve_corners(poly, mode, tool_diameter_mm, is_internal_cutout, &[])
}

fn on_boundary(p: [f64; 2], outline: &[[f64; 2]]) -> bool {
    outline
        .iter()
        .zip(outline.iter().cycle().skip(1))
        .any(|(a, b)| {
            let dx = b[0] - a[0];
            let dy = b[1] - a[1];
            let length = dx * dx + dy * dy;
            if length <= 1e-16 {
                return false;
            }
            let t = (((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / length).clamp(0., 1.);
            (p[0] - a[0] - t * dx).hypot(p[1] - a[1] - t * dy) <= 1e-7
        })
}

fn point_in_or_on(point: [f64; 2], poly: &[[f64; 2]]) -> bool {
    let mut inside = false;
    let mut on = false;
    for (a, b) in poly.iter().zip(poly.iter().cycle().skip(1)) {
        if on_boundary(point, &[*a, *b]) {
            on = true;
        }
        if (a[1] > point[1]) != (b[1] > point[1])
            && point[0] < a[0] + (point[1] - a[1]) * (b[0] - a[0]) / (b[1] - a[1])
        {
            inside = !inside;
        }
    }
    inside || on
}

fn param_on_segment(p: [f64; 2], a: [f64; 2], b: [f64; 2]) -> f64 {
    let dx = b[0] - a[0];
    let dy = b[1] - a[1];
    let len2 = dx * dx + dy * dy;
    if len2 <= 1e-18 {
        return 0.0;
    }
    (((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / len2).clamp(0.0, 1.0)
}

// An end rebate can share several edges with the perimeter. An exterior relief
// removes part of its floor. Intersect the relieved outline with the relieved
// floor using even-odd clipping so an L-shaped (concave) floor is handled as
// well as a rectangle. Never add material outside that floor.
fn clip_open_floor(outline: &[[f64; 2]], floor: &[[f64; 2]]) -> Result<Vec<[f64; 2]>, JobError> {
    let invalid = || JobError {
        code: "invalid_geometry",
        message: "Relief membelah atau meruntuhkan lantai kantong terbuka.",
    };
    let a = ensure_ccw(outline);
    let b = ensure_ccw(floor);
    if a.len() < 3 || b.len() < 3 {
        return Err(invalid());
    }
    let mut cuts_a: Vec<Vec<f64>> = vec![Vec::new(); a.len()];
    let mut cuts_b: Vec<Vec<f64>> = vec![Vec::new(); b.len()];
    for i in 0..a.len() {
        let (p, q) = (a[i], a[(i + 1) % a.len()]);
        let r = [q[0] - p[0], q[1] - p[1]];
        for j in 0..b.len() {
            let (u, v) = (b[j], b[(j + 1) % b.len()]);
            let s = [v[0] - u[0], v[1] - u[1]];
            let det = r[0] * s[1] - r[1] * s[0];
            if det.abs() > 1e-12 {
                let t = ((u[0] - p[0]) * s[1] - (u[1] - p[1]) * s[0]) / det;
                let k = ((u[0] - p[0]) * r[1] - (u[1] - p[1]) * r[0]) / det;
                if (-1e-9..=1.0 + 1e-9).contains(&t) && (-1e-9..=1.0 + 1e-9).contains(&k) {
                    cuts_a[i].push(t.clamp(0.0, 1.0));
                    cuts_b[j].push(k.clamp(0.0, 1.0));
                }
            } else {
                // Collinear overlap: split both edges at the other's endpoints.
                for &x in &[p, q] {
                    if on_boundary(x, &[u, v]) {
                        cuts_b[j].push(param_on_segment(x, u, v));
                    }
                }
                for &x in &[u, v] {
                    if on_boundary(x, &[p, q]) {
                        cuts_a[i].push(param_on_segment(x, p, q));
                    }
                }
            }
        }
    }
    let mut pieces: Vec<[[f64; 2]; 2]> = Vec::new();
    let collect = |poly: &[[f64; 2]],
                   cuts: &[Vec<f64>],
                   other: &[[f64; 2]],
                   pieces: &mut Vec<[[f64; 2]; 2]>| {
        for i in 0..poly.len() {
            let (p, q) = (poly[i], poly[(i + 1) % poly.len()]);
            let mut ts = vec![0.0, 1.0];
            ts.extend(cuts[i].iter().copied());
            ts.sort_by(f64::total_cmp);
            ts.dedup_by(|x, y| (*x - *y).abs() <= 1e-9);
            for w in ts.windows(2) {
                let (t0, t1) = (w[0], w[1]);
                if t1 - t0 <= 1e-9 {
                    continue;
                }
                let a0 = [p[0] + (q[0] - p[0]) * t0, p[1] + (q[1] - p[1]) * t0];
                let a1 = [p[0] + (q[0] - p[0]) * t1, p[1] + (q[1] - p[1]) * t1];
                let mid = [(a0[0] + a1[0]) * 0.5, (a0[1] + a1[1]) * 0.5];
                if !point_in_or_on(mid, other) {
                    continue;
                }
                if pieces.iter().any(|&[s, e]| {
                    (dist(s, a0) <= 1e-7 && dist(e, a1) <= 1e-7)
                        || (dist(s, a1) <= 1e-7 && dist(e, a0) <= 1e-7)
                }) {
                    continue;
                }
                pieces.push([a0, a1]);
            }
        }
    };
    collect(&a, &cuts_a, &b, &mut pieces);
    collect(&b, &cuts_b, &a, &mut pieces);

    let mut rings = Vec::new();
    while let Some(first) = pieces.pop() {
        let mut ring = vec![first[0], first[1]];
        for _ in 0..=pieces.len() {
            let last = *ring.last().unwrap();
            if dist(last, ring[0]) <= 1e-6 {
                break;
            }
            let Some(idx) = pieces.iter().position(|&[s, _]| dist(s, last) <= 1e-6) else {
                break;
            };
            ring.push(pieces.remove(idx)[1]);
        }
        if ring.len() >= 4 && dist(*ring.last().unwrap(), ring[0]) <= 1e-6 {
            ring.pop();
            let cleaned = clean_polygon(&ring);
            if cleaned.len() >= 3
                && is_simple_polygon(&cleaned)
                && signed_area(&cleaned).abs() > 1e-6
            {
                rings.push(cleaned);
            } else {
                return Err(invalid());
            }
        } else {
            return Err(invalid());
        }
    }
    if rings.len() != 1 {
        return Err(invalid());
    }
    rings.pop().ok_or_else(invalid)
}

fn relieve_corners(
    poly: &[[f64; 2]],
    mode: &str,
    tool_diameter_mm: f64,
    is_internal_cutout: bool,
    stock: &[[f64; 2]],
) -> (Vec<[f64; 2]>, usize) {
    let ccw = ensure_ccw(poly);
    let n = ccw.len();
    if n < 4 || mode == "none" || tool_diameter_mm <= 0.0 {
        return (ccw, 0);
    }

    let r = tool_diameter_mm * 0.5;
    let mut out = Vec::with_capacity(n * 2);
    let mut added = 0usize;

    for i in 0..n {
        let prev = ccw[(i + n - 1) % n];
        let curr = ccw[i];
        let next = ccw[(i + 1) % n];

        let v1 = [curr[0] - prev[0], curr[1] - prev[1]];
        let v2 = [next[0] - curr[0], next[1] - curr[1]];
        let l1 = (v1[0] * v1[0] + v1[1] * v1[1]).sqrt();
        let l2 = (v2[0] * v2[0] + v2[1] * v2[1]).sqrt();
        if l1 < tool_diameter_mm * 0.8 || l2 < tool_diameter_mm * 0.8 {
            out.push(curr);
            continue;
        }
        let u1 = [v1[0] / l1, v1[1] / l1];
        let u2 = [v2[0] / l2, v2[1] / l2];
        let cross = u1[0] * u2[1] - u1[1] * u2[0];
        let dot = u1[0] * u2[0] + u1[1] * u2[1];

        // In CCW polygon: cross > 0 is convex corner (interior 90 deg), cross < 0 is concave notch (interior 270 deg)
        let target_corner = if is_internal_cutout {
            cross > 0.85 && dot.abs() < 0.35
        } else {
            cross < -0.85 && dot.abs() < 0.35
        };

        // No enclosed corner exists where a pocket opens onto the stock
        // edge. Only relieve closed corners. Validate the final sweep below.
        if !target_corner || (!stock.is_empty() && on_boundary(curr, stock)) {
            out.push(curr);
            continue;
        }

        if mode != "dogbone" && mode != "t_bone" {
            out.push(curr);
            continue;
        }
        let sign = if is_internal_cutout { 1.0 } else { -1.0 };
        let n1 = [-u1[1] * sign, u1[0] * sign];
        let n2 = [-u2[1] * sign, u2[0] * sign];
        let radius = r + 0.05;
        let shift = if mode == "dogbone" {
            let bis = [n1[0] + n2[0], n1[1] + n2[1]];
            let scale = 0.98 * r / bis[0].hypot(bis[1]);
            [bis[0] * scale, bis[1] * scale]
        } else {
            let n = if l1 >= l2 { n2 } else { n1 };
            // Tangency to the outer wall gives a semicircle at a square notch.
            let offset = if is_internal_cutout { 0.8 * r } else { radius };
            [n[0] * offset, n[1] * offset]
        };
        let center = [curr[0] + shift[0], curr[1] + shift[1]];
        // Select the farther intersection on each adjacent edge, then follow
        // the exposed part of the circle between them in boundary order.
        let intersect_edge = |dir: [f64; 2]| {
            let projection = shift[0] * dir[0] + shift[1] * dir[1];
            let distance = (shift[0] * dir[1] - shift[1] * dir[0]).abs();
            projection + (radius * radius - distance * distance).max(0.0).sqrt()
        };
        let enter = intersect_edge([-u1[0], -u1[1]]);
        let leave = intersect_edge(u2);
        if enter >= l1 * 0.5 || leave >= l2 * 0.5 {
            out.push(curr);
            continue;
        }
        let a1 = (-u1[1] * enter - shift[1]).atan2(-u1[0] * enter - shift[0]);
        let a2 = (u2[1] * leave - shift[1]).atan2(u2[0] * leave - shift[0]);
        let sweep = sign * ((a2 - a1) * sign).rem_euclid(std::f64::consts::TAU);
        let step = (2.0 * (1.0 - 0.008 / radius).clamp(-1.0, 1.0).acos()).max(0.005);
        let samples = (sweep.abs() / step).ceil().max(1.0) as usize;
        for k in 0..=samples {
            let a = a1 + sweep * k as f64 / samples as f64;
            out.push([center[0] + radius * a.cos(), center[1] + radius * a.sin()]);
        }
        added += 1;
    }

    (clean_polygon(&out), added)
}

#[derive(Clone)]
struct NormalizedInstance {
    part_id: String,
    instance_index: usize,
    name: String,
    thickness_mm: f64,
    grain: String,
    side: String,
    w: f64,
    h: f64,
    outline: Vec<[f64; 2]>,
    through_holes: Vec<Vec<[f64; 2]>>,
    pockets: Vec<PocketFeature>,
    drills: Vec<DrillFeature>,
    v_carve_contours: Vec<Vec<[f64; 2]>>,
    surface_triangles: Vec<[[f64; 3]; 3]>,
    reliefs_added: usize,
}

fn features_overlap(
    holes: &[Vec<[f64; 2]>],
    pockets: &[PocketFeature],
    drills: &[DrillFeature],
    thickness: f64,
) -> bool {
    let features: Vec<_> = holes
        .iter()
        .map(|ring| (ring, "", thickness))
        .chain(
            pockets
                .iter()
                .map(|pk| (&pk.points, pk.side.as_str(), pk.depth_mm)),
        )
        .collect();
    for (i, &(ring, side, depth)) in features.iter().enumerate() {
        if ring.len() < 3 {
            return true;
        }
        let shares_depth = |other_side: &str, other_depth: f64| {
            side == other_side || depth + other_depth >= thickness - 1e-6
        };
        let edges = || ring.iter().zip(ring.iter().cycle().skip(1));
        for d in drills.iter().filter(|d| shares_depth(&d.side, d.depth_mm)) {
            if point_in_or_on(d.center, ring)
                || edges().any(|(&a, &b)| {
                    let t = param_on_segment(d.center, a, b);
                    dist(
                        d.center,
                        [a[0] + t * (b[0] - a[0]), a[1] + t * (b[1] - a[1])],
                    ) <= d.diameter_mm * 0.5
                })
            {
                return true;
            }
        }
        for &(other, other_side, other_depth) in &features[..i] {
            if !shares_depth(other_side, other_depth) {
                continue;
            }
            if point_in_or_on(ring[0], other)
                || point_in_or_on(other[0], ring)
                || edges().any(|(&a, &b)| {
                    other
                        .iter()
                        .zip(other.iter().cycle().skip(1))
                        .any(|(&u, &v)| crate::geom2d::segments_intersect(a, b, u, v))
                })
            {
                return true;
            }
        }
    }
    false
}

fn shift_instance_to_origin(
    part: &PartSpec,
    relief: &CornerReliefConfig,
    instance_index: usize,
) -> Result<NormalizedInstance, JobError> {
    if part.outline.len() < 3 || !part.thickness_mm.is_finite() || part.thickness_mm <= 0.0 {
        return Err(JobError {
            code: "invalid_part",
            message: "Setiap papan harus memiliki kontur minimal 3 titik dan ketebalan positif.",
        });
    }
    for p in &part.outline {
        if !p[0].is_finite() || !p[1].is_finite() {
            return Err(JobError {
                code: "invalid_coordinate",
                message: "Koordinat kontur papan tidak valid.",
            });
        }
    }

    let ccw_raw = ensure_ccw(&part.outline);
    if signed_area(&ccw_raw).abs() <= 1e-3 || !is_simple_polygon(&ccw_raw) {
        return Err(JobError {
            code: "degenerate_part",
            message: "Luas kontur papan terlalu kecil atau garis bertumpuk.",
        });
    }

    let (b_min, b_max) = bbox_2d(&ccw_raw);
    let dx = -b_min[0];
    let dy = -b_min[1];
    let shifted_outline = translate_poly(&ccw_raw, dx, dy);
    let (outline_relieved, mut reliefs_added) = apply_corner_reliefs(
        &shifted_outline,
        &relief.mode,
        relief.tool_diameter_mm,
        false,
    );
    if !is_simple_polygon(&outline_relieved) {
        return Err(JobError {
            code: "invalid_geometry",
            message: "Relief kontur luar saling memotong atau runtuh; kurangi diameter alat atau ubah geometri.",
        });
    }
    let (o_min, o_max) = bbox_2d(&outline_relieved);
    // The final origin includes relief lobes. Apply this same final translation
    // to every feature so their design coordinates do not drift.
    let final_dx = dx - o_min[0];
    let final_dy = dy - o_min[1];

    let through_holes: Vec<Vec<[f64; 2]>> = part
        .through_holes
        .iter()
        .map(|h| {
            let shifted = translate_poly(&ensure_ccw(h), final_dx, final_dy);
            let (rel, add) =
                apply_corner_reliefs(&shifted, &relief.mode, relief.tool_diameter_mm, true);
            reliefs_added += add;
            rel
        })
        .collect();

    let final_outline = translate_poly(&outline_relieved, -o_min[0], -o_min[1]);
    let pockets: Vec<PocketFeature> = part
        .pockets
        .iter()
        .map(|pk| {
            let (raw, add) = relieve_corners(
                &pk.points,
                &relief.mode,
                relief.tool_diameter_mm,
                true,
                &part.outline,
            );
            let mut rel = translate_poly(&raw, final_dx, final_dy);
            if relief.mode != "none"
                && ((matches!(pk.kind.as_str(), "open" | "rabbet" | "slot")
                    && pk.points.iter().any(|&v| on_boundary(v, &part.outline)))
                    || (add == 0 && pk.points.iter().all(|&v| on_boundary(v, &part.outline))))
                && crate::validation::ring_inside(&part.outline, &pk.points)
                && !crate::validation::ring_inside(&final_outline, &rel)
            {
                rel = clip_open_floor(&final_outline, &rel)?;
            }
            reliefs_added += add;
            Ok(PocketFeature {
                points: rel,
                depth_mm: pk.depth_mm,
                side: pk.side.clone(),
                kind: pk.kind.clone(),
            })
        })
        .collect::<Result<_, JobError>>()?;

    let drills: Vec<DrillFeature> = part
        .drills
        .iter()
        .map(|d| DrillFeature {
            center: [d.center[0] + final_dx, d.center[1] + final_dy],
            diameter_mm: d.diameter_mm,
            depth_mm: d.depth_mm,
            side: d.side.clone(),
        })
        .collect();

    let v_carve_contours: Vec<Vec<[f64; 2]>> = part
        .v_carve_contours
        .iter()
        .map(|c| translate_poly(&ensure_ccw(c), final_dx, final_dy))
        .collect();
    let surface_triangles = part
        .surface_triangles
        .iter()
        .map(|tri| {
            let mut out = *tri;
            for v in &mut out {
                v[0] += final_dx;
                v[1] += final_dy;
            }
            out
        })
        .collect();

    if relief.mode != "none"
        && (features_overlap(&through_holes, &pockets, &drills, part.thickness_mm)
            || through_holes.iter().any(|ring| {
                !is_simple_polygon(ring)
                    || !crate::validation::ring_strictly_inside(&final_outline, ring)
            })
            || pockets.iter().map(|p| &p.points).any(|ring| {
                !is_simple_polygon(ring) || !crate::validation::ring_inside(&final_outline, ring)
            })
            || v_carve_contours.iter().any(|ring| {
                !is_simple_polygon(ring) || !crate::validation::ring_inside(&final_outline, ring)
            })
            || drills.iter().any(|d| {
                !crate::validation::contains_bore(&final_outline, d.center, d.diameter_mm * 0.5)
            }))
    {
        return Err(JobError {
            code: "invalid_geometry",
            message: "Relief fitur melewati tepi papan atau bersinggungan. Periksa diameter dan geometri.",
        });
    }
    let _ = b_max;

    Ok(NormalizedInstance {
        part_id: part.id.clone(),
        instance_index,
        name: part.name.clone(),
        thickness_mm: part.thickness_mm,
        grain: part.grain.clone(),
        side: part.side.clone(),
        w: (o_max[0] - o_min[0]).max(0.1),
        h: (o_max[1] - o_min[1]).max(0.1),
        outline: final_outline,
        through_holes,
        pockets,
        drills,
        v_carve_contours,
        surface_triangles,
        reliefs_added,
    })
}

fn rotate_instance_90(inst: &NormalizedInstance) -> NormalizedInstance {
    let rot_outline = rotate_poly_90_cw_shifted(&inst.outline);
    // Rotate internal features using the same shift as outline
    let raw_rot: Vec<[f64; 2]> = inst.outline.iter().map(|p| [-p[1], p[0]]).collect();
    let (r_min, _) = bbox_2d(&raw_rot);
    let tx = -r_min[0];
    let ty = -r_min[1];
    let xform = |p: [f64; 2]| [-p[1] + tx, p[0] + ty];

    let through_holes = inst
        .through_holes
        .iter()
        .map(|h| h.iter().map(|&p| xform(p)).collect())
        .collect();
    let pockets = inst
        .pockets
        .iter()
        .map(|pk| PocketFeature {
            points: pk.points.iter().map(|&p| xform(p)).collect(),
            depth_mm: pk.depth_mm,
            side: pk.side.clone(),
            kind: pk.kind.clone(),
        })
        .collect();
    let drills = inst
        .drills
        .iter()
        .map(|d| DrillFeature {
            center: xform(d.center),
            diameter_mm: d.diameter_mm,
            depth_mm: d.depth_mm,
            side: d.side.clone(),
        })
        .collect();
    let v_carve_contours = inst
        .v_carve_contours
        .iter()
        .map(|c| c.iter().map(|&p| xform(p)).collect())
        .collect();
    let surface_triangles = inst
        .surface_triangles
        .iter()
        .map(|tri| {
            let mut out = *tri;
            for v in &mut out {
                let p = xform([v[0], v[1]]);
                v[0] = p[0];
                v[1] = p[1];
            }
            out
        })
        .collect();

    let (b_min, b_max) = bbox_2d(&rot_outline);
    NormalizedInstance {
        part_id: inst.part_id.clone(),
        instance_index: inst.instance_index,
        name: inst.name.clone(),
        thickness_mm: inst.thickness_mm,
        grain: inst.grain.clone(),
        side: inst.side.clone(),
        w: b_max[0] - b_min[0],
        h: b_max[1] - b_min[1],
        outline: rot_outline,
        through_holes,
        pockets,
        drills,
        v_carve_contours,
        surface_triangles,
        reliefs_added: inst.reliefs_added,
    }
}

fn translate_instance(
    inst: &NormalizedInstance,
    sheet_index: usize,
    x: f64,
    y: f64,
    rotated: bool,
) -> PlacedPart {
    let outline = translate_poly(&inst.outline, x, y);
    let through_holes: Vec<Vec<[f64; 2]>> = inst
        .through_holes
        .iter()
        .map(|h| translate_poly(h, x, y))
        .collect();
    let pockets = inst
        .pockets
        .iter()
        .map(|pk| PocketFeature {
            points: translate_poly(&pk.points, x, y),
            depth_mm: pk.depth_mm,
            side: pk.side.clone(),
            kind: pk.kind.clone(),
        })
        .collect();
    let drills = inst
        .drills
        .iter()
        .map(|d| DrillFeature {
            center: [d.center[0] + x, d.center[1] + y],
            diameter_mm: d.diameter_mm,
            depth_mm: d.depth_mm,
            side: d.side.clone(),
        })
        .collect();
    let v_carve_contours = inst
        .v_carve_contours
        .iter()
        .map(|c| translate_poly(c, x, y))
        .collect();
    let surface_triangles = inst
        .surface_triangles
        .iter()
        .map(|tri| {
            let mut out = *tri;
            for v in &mut out {
                v[0] += x;
                v[1] += y;
            }
            out
        })
        .collect();

    let mut circle_outlines: Vec<CircleFit> = Vec::new();
    if let Some(c) = fit_circle(&outline) {
        circle_outlines.push(c);
    }
    for hole in &through_holes {
        if let Some(c) = fit_circle(hole) {
            circle_outlines.push(c);
        }
    }

    PlacedPart {
        part_id: inst.part_id.clone(),
        instance_index: inst.instance_index,
        name: inst.name.clone(),
        sheet_index,
        x_mm: x,
        y_mm: y,
        width_mm: inst.w,
        height_mm: inst.h,
        rotated,
        thickness_mm: inst.thickness_mm,
        side: inst.side.clone(),
        outline,
        through_holes,
        pockets,
        drills,
        v_carve_contours,
        surface_triangles,
        circle_outlines,
    }
}

fn split_free_rect(free_rects: &mut Vec<FreeRect>, used: FreeRect, gap_mm: f64) {
    // The next piece starts directly on a free rectangle's edge.
    // Reserve the entire gap when subtracting the occupied rectangle.
    let pad = gap_mm;
    let used = FreeRect {
        x: used.x - pad,
        y: used.y - pad,
        w: used.w + 2.0 * pad,
        h: used.h + 2.0 * pad,
    };
    let mut next_rects = Vec::with_capacity(free_rects.len() + 4);
    for r in free_rects.drain(..) {
        if used.x >= r.x + r.w
            || used.x + used.w <= r.x
            || used.y >= r.y + r.h
            || used.y + used.h <= r.y
        {
            next_rects.push(r);
            continue;
        }
        if used.x > r.x {
            next_rects.push(FreeRect {
                x: r.x,
                y: r.y,
                w: used.x - r.x,
                h: r.h,
            });
        }
        if used.x + used.w < r.x + r.w {
            next_rects.push(FreeRect {
                x: used.x + used.w,
                y: r.y,
                w: (r.x + r.w) - (used.x + used.w),
                h: r.h,
            });
        }
        if used.y > r.y {
            next_rects.push(FreeRect {
                x: r.x,
                y: r.y,
                w: r.w,
                h: used.y - r.y,
            });
        }
        if used.y + used.h < r.y + r.h {
            next_rects.push(FreeRect {
                x: r.x,
                y: used.y + used.h,
                w: r.w,
                h: (r.y + r.h) - (used.y + used.h),
            });
        }
    }
    // Prune contained free rects
    let len = next_rects.len();
    let mut keep = vec![true; len];
    for i in 0..len {
        if !keep[i] {
            continue;
        }
        for j in 0..len {
            if i == j || !keep[j] {
                continue;
            }
            let a = next_rects[i];
            let b = next_rects[j];
            if a.x >= b.x && a.y >= b.y && a.x + a.w <= b.x + b.w && a.y + a.h <= b.y + b.h {
                keep[i] = false;
                break;
            }
        }
    }
    for (idx, r) in next_rects.into_iter().enumerate() {
        if keep[idx] && r.w > 0.5 && r.h > 0.5 {
            free_rects.push(r);
        }
    }
}

// Only reorient an unlocked part when neither axial orientation can fit.
// Work in a single rigid frame for all features, including relief meshes.
fn align_to_fit(part: &PartSpec, w: f64, h: f64) -> Option<PartSpec> {
    let fits = |x: f64, y: f64| (x <= w && y <= h) || (x <= h && y <= w);
    let (lo, hi) = bbox_2d(&part.outline);
    if part.grain != "none" || part.outline.len() > 2048 || fits(hi[0] - lo[0], hi[1] - lo[1]) {
        return None;
    }
    let mut best = None;
    let mut area = f64::INFINITY;
    // Monotone chain includes supporting edges across concavities.
    let mut points = part.outline.clone();
    points.sort_unstable_by(|a, b| a[0].total_cmp(&b[0]).then(a[1].total_cmp(&b[1])));
    points.dedup();
    let mut hull: Vec<[f64; 2]> = Vec::new();
    for _ in 0..2 {
        let base = hull.len();
        for &p in &points {
            while hull.len() >= base + 2 {
                let a = hull[hull.len() - 2];
                let b = hull[hull.len() - 1];
                if (b[0] - a[0]) * (p[1] - a[1]) > (b[1] - a[1]) * (p[0] - a[0]) {
                    break;
                }
                hull.pop();
            }
            hull.push(p);
        }
        hull.pop();
        points.reverse();
    }
    for (a, b) in hull.iter().zip(hull.iter().cycle().skip(1)) {
        let angle = (b[1] - a[1]).atan2(b[0] - a[0]);
        let (s, c) = angle.sin_cos();
        let mut low = [f64::INFINITY; 2];
        let mut high = [f64::NEG_INFINITY; 2];
        for &[x, y] in &hull {
            for (i, val) in [c * x + s * y, c * y - s * x].iter().enumerate() {
                low[i] = low[i].min(*val);
                high[i] = high[i].max(*val);
            }
        }
        let dx = high[0] - low[0];
        let dy = high[1] - low[1];
        if fits(dx, dy) && dx * dy < area {
            best = Some((s, c));
            area = dx * dy;
        }
    }
    let (s, c) = best?;
    let rotate = |[x, y]: [f64; 2]| [c * x + s * y, c * y - s * x];
    let mut out = part.clone();
    for point in out
        .outline
        .iter_mut()
        .chain(out.through_holes.iter_mut().flatten())
        .chain(out.v_carve_contours.iter_mut().flatten())
        .chain(out.pockets.iter_mut().flat_map(|p| &mut p.points))
        .chain(out.drills.iter_mut().map(|d| &mut d.center))
    {
        *point = rotate(*point);
    }
    for p in out.surface_triangles.iter_mut().flatten() {
        let q = rotate([p[0], p[1]]);
        p[0] = q[0];
        p[1] = q[1];
    }
    Some(out)
}

pub fn nest_parts(
    parts: &[PartSpec],
    sheet: &SheetConfig,
    relief: &CornerReliefConfig,
) -> Result<(Vec<SheetPlacement>, Vec<String>, usize), JobError> {
    if parts.is_empty() {
        return Err(JobError {
            code: "empty_parts",
            message: "Minimal 1 papan harus dipilih untuk ditata.",
        });
    }
    if !sheet.width_mm.is_finite()
        || !sheet.length_mm.is_finite()
        || sheet.width_mm <= 20.0
        || sheet.length_mm <= 20.0
        || !sheet.gap_mm.is_finite()
        || sheet.gap_mm < 0.0
        || !sheet.border_margin_mm.is_finite()
        || sheet.border_margin_mm < 0.0
    {
        return Err(JobError {
            code: "invalid_sheet",
            message: "Ukuran lembaran papan, margin, dan celah pisau harus valid.",
        });
    }

    let usable_w = sheet.width_mm - 2.0 * sheet.border_margin_mm;
    let usable_h = sheet.length_mm - 2.0 * sheet.border_margin_mm;
    if usable_w <= 10.0 || usable_h <= 10.0 {
        return Err(JobError {
            code: "invalid_sheet_margin",
            message: "Margin pinggir papan terlalu besar dibanding ukuran lembaran.",
        });
    }

    let mut instances = Vec::new();
    let mut total_reliefs = 0usize;
    for part in parts {
        let aligned = align_to_fit(part, usable_w, usable_h);
        let part = aligned.as_ref().unwrap_or(part);
        let qty = part.qty.min(500);
        for idx in 1..=qty {
            let inst = shift_instance_to_origin(part, relief, idx)?;
            total_reliefs += inst.reliefs_added;
            instances.push(inst);
        }
    }

    // Sort largest area first for effective MaxRects packing
    instances.sort_by(|a, b| (b.w * b.h).total_cmp(&(a.w * a.h)));

    let mut bins: Vec<SheetBin> = Vec::new();
    let mut unplaced: Vec<String> = Vec::new();

    for inst in instances {
        let allow_rotate = inst.grain == "none";
        let rotated_inst = if allow_rotate {
            Some(rotate_instance_90(&inst))
        } else {
            None
        };

        // Check if it fits an empty usable sheet at all
        let fits_raw = inst.w <= usable_w + 1e-8 && inst.h <= usable_h + 1e-8;
        let fits_rot = rotated_inst
            .as_ref()
            .is_some_and(|r| r.w <= usable_w + 1e-8 && r.h <= usable_h + 1e-8);
        if !fits_raw && !fits_rot {
            unplaced.push(format!("{} #{}", inst.name, inst.instance_index));
            continue;
        }

        let mut placed_done = false;
        for (sheet_idx, bin) in bins.iter_mut().enumerate() {
            // A sheet can only contain one normalized stock thickness. Keep
            // close values at 0.001 mm resolution, matching input precision.
            if (bin.stock_thickness_mm * 1000.0).round() != (inst.thickness_mm * 1000.0).round() {
                continue;
            }
            if let Some((best_rect, use_rot, short_side, long_side)) =
                find_best_rect(&bin.free_rects, &inst, rotated_inst.as_ref(), sheet.gap_mm)
            {
                let _ = (short_side, long_side);
                let chosen = if use_rot {
                    rotated_inst.as_ref().unwrap()
                } else {
                    &inst
                };
                let placed =
                    translate_instance(chosen, sheet_idx, best_rect.x, best_rect.y, use_rot);
                bin.used_area += signed_area(&placed.outline).abs();
                bin.placed.push(placed);
                let used = FreeRect {
                    x: best_rect.x,
                    y: best_rect.y,
                    w: chosen.w,
                    h: chosen.h,
                };
                split_free_rect(&mut bin.free_rects, used, sheet.gap_mm);
                placed_done = true;
                break;
            }
        }

        if !placed_done {
            let sheet_idx = bins.len();
            let mut free_rects = vec![FreeRect {
                x: sheet.border_margin_mm,
                y: sheet.border_margin_mm,
                w: usable_w,
                h: usable_h,
            }];
            let (best_rect, use_rot, _, _) =
                find_best_rect(&free_rects, &inst, rotated_inst.as_ref(), sheet.gap_mm).ok_or(
                    JobError {
                        code: "packing_error",
                        message: "Gagal menempatkan papan pada lembaran baru.",
                    },
                )?;
            let chosen = if use_rot {
                rotated_inst.as_ref().unwrap()
            } else {
                &inst
            };
            let placed = translate_instance(chosen, sheet_idx, best_rect.x, best_rect.y, use_rot);
            let used_area = signed_area(&placed.outline).abs();
            let used = FreeRect {
                x: best_rect.x,
                y: best_rect.y,
                w: chosen.w,
                h: chosen.h,
            };
            split_free_rect(&mut free_rects, used, sheet.gap_mm);
            bins.push(SheetBin {
                free_rects,
                placed: vec![placed],
                used_area,
                stock_thickness_mm: inst.thickness_mm,
            });
        }
    }

    let sheet_area = sheet.width_mm * sheet.length_mm;
    let placements: Vec<SheetPlacement> = bins
        .into_iter()
        .enumerate()
        .map(|(idx, bin)| {
            let eff = ((bin.used_area / sheet_area) * 100.0).clamp(0.0, 100.0);
            let eff_round = (eff * 10.0).round() / 10.0;
            SheetPlacement {
                sheet_index: idx,
                width_mm: sheet.width_mm,
                length_mm: sheet.length_mm,
                efficiency_pct: eff_round,
                waste_pct: ((100.0 - eff_round) * 10.0).round() / 10.0,
                pieces: bin.placed,
            }
        })
        .collect();

    // Post-check actual placed envelopes after rounding/rotation. These checks
    // are conservative for concave parts and fail closed on any overflow.
    for placement in &placements {
        for (i, piece) in placement.pieces.iter().enumerate() {
            let (lo, hi) = bbox_2d(&piece.outline);
            if lo[0] < sheet.border_margin_mm - 1e-6
                || lo[1] < sheet.border_margin_mm - 1e-6
                || hi[0] > sheet.width_mm - sheet.border_margin_mm + 1e-6
                || hi[1] > sheet.length_mm - sheet.border_margin_mm + 1e-6
            {
                return Err(JobError {
                    code: "nest_overflow",
                    message: "Kontur part keluar dari area lembar setelah transformasi.",
                });
            }
            for other in placement.pieces.iter().skip(i + 1) {
                let (a0, a1) = bbox_2d(&piece.outline);
                let (b0, b1) = bbox_2d(&other.outline);
                let separated_x =
                    a1[0] + sheet.gap_mm - 1e-8 <= b0[0] || b1[0] + sheet.gap_mm - 1e-8 <= a0[0];
                let separated_y =
                    a1[1] + sheet.gap_mm - 1e-8 <= b0[1] || b1[1] + sheet.gap_mm - 1e-8 <= a0[1];
                if !separated_x && !separated_y {
                    return Err(JobError {
                        code: "nest_clearance",
                        message: "Jarak minimum antarpart tidak terpenuhi setelah transformasi.",
                    });
                }
            }
        }
    }

    Ok((placements, unplaced, total_reliefs))
}

fn find_best_rect(
    free_rects: &[FreeRect],
    normal: &NormalizedInstance,
    rotated: Option<&NormalizedInstance>,
    gap_mm: f64,
) -> Option<(FreeRect, bool, f64, f64)> {
    let mut best: Option<(FreeRect, bool, f64, f64)> = None;

    let mut try_candidate = |inst: &NormalizedInstance, is_rot: bool| {
        let req_w = inst.w;
        let req_h = inst.h;
        for &r in free_rects {
            // Allow last part at right/top boundary without needing trailing gap
            let avail_w = r.w;
            let avail_h = r.h;
            if req_w <= avail_w + 1e-8 && req_h <= avail_h + 1e-8 {
                let left_w = (avail_w - req_w - gap_mm).max(0.0);
                let left_h = (avail_h - req_h - gap_mm).max(0.0);
                let short_side = left_w.min(left_h);
                let long_side = left_w.max(left_h);
                let better = match best {
                    None => true,
                    Some((_, _, bs, bl)) => {
                        short_side < bs - 1e-6
                            || ((short_side - bs).abs() <= 1e-6 && long_side < bl)
                    }
                };
                if better {
                    best = Some((r, is_rot, short_side, long_side));
                }
            }
        }
    };

    try_candidate(normal, false);
    if let Some(rot) = rotated {
        try_candidate(rot, true);
    }
    best
}

pub fn run_nest_and_dxf(
    parts: &[PartSpec],
    sheet: &SheetConfig,
    relief: &CornerReliefConfig,
) -> Result<NestAndDxfResult, JobError> {
    crate::validate_parts_and_sheet(parts, sheet)?;
    let (sheets, unplaced, relief_points_added) = nest_parts(parts, sheet, relief)?;
    let avg_eff = if sheets.is_empty() {
        0.0
    } else {
        let s: f64 = sheets.iter().map(|sh| sh.efficiency_pct).sum();
        ((s / sheets.len() as f64) * 10.0).round() / 10.0
    };
    let dxf_content = build_dxf(&sheets);
    Ok(NestAndDxfResult {
        sheets,
        unplaced,
        efficiency_pct: avg_eff,
        waste_pct: ((100.0 - avg_eff) * 10.0).round() / 10.0,
        relief_points_added,
        dxf_content,
    })
}

fn fmt_num(v: f64) -> String {
    if !v.is_finite() || v.abs() < 0.00005 {
        return "0".to_string();
    }
    let s = format!("{v:.4}");
    s.trim_end_matches('0').trim_end_matches('.').to_string()
}

pub fn build_dxf(sheets: &[SheetPlacement]) -> String {
    build_dxf_with_flip(sheets, None)
}

/// Export design-space DXF. Bottom-side geometry is mirrored only when the
/// caller explicitly supplies `x` or `y`; invalid axes deliberately do not
/// transform the geometry and remain visible in the layer naming as bottom.
pub fn build_dxf_with_flip(sheets: &[SheetPlacement], flip_axis: Option<&str>) -> String {
    let requested_axis = flip_axis.and_then(|s| match s.to_ascii_lowercase().as_str() {
        "x" => Some('x'),
        "y" => Some('y'),
        _ => None,
    });
    let mut layers = BTreeSet::new();
    layers.insert("0".to_string());
    for sheet in sheets {
        layers.insert(format!("SHEET_{}_BORDER", sheet.sheet_index + 1));
    }
    layers.insert("PART_LABEL".to_string());

    let any_bottom_sheet = sheets.iter().any(crate::sheet_needs_flip);
    for sheet in sheets {
        let axis = requested_axis.filter(|_| crate::sheet_should_flip(sheet, any_bottom_sheet));
        for piece in &sheet.pieces {
            let prefix_for =
                |side: &str| format!("S{}_{}_", sheet.sheet_index + 1, side.to_ascii_uppercase());
            let prefix = prefix_for(if axis.is_some() {
                "bottom"
            } else {
                &piece.side
            });
            layers.insert(format!(
                "{}CUT_OUTSIDE_Z{}",
                prefix,
                fmt_num(piece.thickness_mm)
            ));
            let hole_side = if axis.is_some() { "top" } else { &piece.side };
            if !piece.through_holes.is_empty() {
                layers.insert(format!(
                    "{}CUT_INSIDE_Z{}",
                    prefix_for(hole_side),
                    fmt_num(piece.thickness_mm)
                ));
            }
            for pk in &piece.pockets {
                layers.insert(format!(
                    "{}POCKET_Z{}",
                    prefix_for(&pk.side),
                    fmt_num(pk.depth_mm)
                ));
            }
            for dr in &piece.drills {
                layers.insert(format!(
                    "{}DRILL_D{}_Z{}",
                    prefix_for(&dr.side),
                    fmt_num(dr.diameter_mm),
                    fmt_num(dr.depth_mm)
                ));
            }
            if !piece.v_carve_contours.is_empty() {
                layers.insert(format!("{}V_CARVE", prefix_for(&piece.side)));
            }
        }
    }

    let mut out = String::with_capacity(8192);
    let _ = write!(
        out,
        "0\r\nSECTION\r\n2\r\nHEADER\r\n9\r\n$ACADVER\r\n1\r\nAC1015\r\n9\r\n$INSUNITS\r\n70\r\n4\r\n9\r\n$HANDSEED\r\n5\r\n@NEXT@\r\n0\r\nENDSEC\r\n"
    );
    let _ = write!(
        out,
        "0\r\nSECTION\r\n2\r\nTABLES\r\n0\r\nTABLE\r\n2\r\nLTYPE\r\n5\r\n1\r\n330\r\n0\r\n100\r\nAcDbSymbolTable\r\n70\r\n1\r\n0\r\nLTYPE\r\n5\r\n2\r\n330\r\n1\r\n100\r\nAcDbSymbolTableRecord\r\n100\r\nAcDbLinetypeTableRecord\r\n2\r\nCONTINUOUS\r\n70\r\n0\r\n3\r\nSolid\r\n72\r\n65\r\n73\r\n0\r\n40\r\n0\r\n0\r\nENDTAB\r\n"
    );
    let _ = write!(
        out,
        "0\r\nTABLE\r\n2\r\nLAYER\r\n5\r\n3\r\n330\r\n0\r\n100\r\nAcDbSymbolTable\r\n70\r\n{}\r\n",
        layers.len()
    );
    // Fixed table/block/dictionary handles are below 0x20.
    let mut handle = 0x20usize;
    for (idx, layer) in layers.iter().enumerate() {
        let color = if layer.contains("CUT_OUTSIDE") {
            1
        } else if layer.contains("POCKET") {
            3
        } else if layer.contains("DRILL") {
            4
        } else if layer.contains("V_CARVE") {
            6
        } else {
            7
        };
        let _ = write!(
            out,
            "0\r\nLAYER\r\n5\r\n{:X}\r\n330\r\n3\r\n100\r\nAcDbSymbolTableRecord\r\n100\r\nAcDbLayerTableRecord\r\n2\r\n{}\r\n70\r\n0\r\n62\r\n{}\r\n6\r\nCONTINUOUS\r\n",
            handle + idx,
            layer,
            color
        );
    }
    handle += layers.len();
    out.push_str("0\r\nENDTAB\r\n");
    for (name, owner, rows) in [
        ("VPORT", "4", 1),
        ("STYLE", "5", 1),
        ("VIEW", "6", 0),
        ("UCS", "7", 0),
        ("APPID", "8", 1),
        ("DIMSTYLE", "9", 1),
        ("BLOCK_RECORD", "A", 2),
    ] {
        let _ = write!(
            out,
            "0\r\nTABLE\r\n2\r\n{name}\r\n5\r\n{owner}\r\n330\r\n0\r\n100\r\nAcDbSymbolTable\r\n70\r\n{rows}\r\n"
        );
        let record = |out: &mut String, id: &str, class: &str, key: &str| {
            let code = if name == "DIMSTYLE" { 105 } else { 5 };
            let _ = write!(
                out,
                "0\r\n{name}\r\n{code}\r\n{id}\r\n330\r\n{owner}\r\n100\r\nAcDbSymbolTableRecord\r\n100\r\nAcDb{class}TableRecord\r\n2\r\n{key}\r\n"
            );
        };
        match name {
            "VPORT" => {
                record(&mut out, "B", "Viewport", "*Active");
                out.push_str("70\r\n0\r\n10\r\n0\r\n20\r\n0\r\n11\r\n1\r\n21\r\n1\r\n16\r\n0\r\n26\r\n0\r\n36\r\n1\r\n40\r\n1000\r\n41\r\n1\r\n");
            }
            "STYLE" => {
                record(&mut out, "C", "TextStyle", "STANDARD");
                out.push_str("70\r\n0\r\n40\r\n0\r\n41\r\n1\r\n50\r\n0\r\n71\r\n0\r\n42\r\n2.5\r\n3\r\ntxt\r\n4\r\n\r\n");
            }
            "APPID" => {
                record(&mut out, "D", "RegApp", "ACAD");
                out.push_str("70\r\n0\r\n");
            }
            "DIMSTYLE" => {
                out.push_str("100\r\nAcDbDimStyleTable\r\n71\r\n1\r\n");
                record(&mut out, "E", "DimStyle", "STANDARD");
                out.push_str("70\r\n0\r\n340\r\nC\r\n");
            }
            "BLOCK_RECORD" => {
                record(&mut out, "F", "Block", "*Model_Space");
                record(&mut out, "10", "Block", "*Paper_Space");
            }
            _ => {}
        }
        out.push_str("0\r\nENDTAB\r\n");
    }
    out.push_str("0\r\nENDSEC\r\n0\r\nSECTION\r\n2\r\nBLOCKS\r\n");
    for (name, owner, begin, end) in [
        ("*Model_Space", "F", "11", "12"),
        ("*Paper_Space", "10", "13", "14"),
    ] {
        let _ = write!(
            out,
            "0\r\nBLOCK\r\n5\r\n{begin}\r\n330\r\n{owner}\r\n100\r\nAcDbEntity\r\n8\r\n0\r\n100\r\nAcDbBlockBegin\r\n2\r\n{name}\r\n70\r\n0\r\n10\r\n0\r\n20\r\n0\r\n30\r\n0\r\n3\r\n{name}\r\n1\r\n\r\n"
        );
        let _ = write!(
            out,
            "0\r\nENDBLK\r\n5\r\n{end}\r\n330\r\n{owner}\r\n100\r\nAcDbEntity\r\n8\r\n0\r\n100\r\nAcDbBlockEnd\r\n"
        );
    }
    out.push_str("0\r\nENDSEC\r\n0\r\nSECTION\r\n2\r\nENTITIES\r\n");

    let any_bottom_sheet = sheets.iter().any(crate::sheet_needs_flip);
    for sheet in sheets {
        let axis = requested_axis.filter(|_| crate::sheet_should_flip(sheet, any_bottom_sheet));
        let sheet_offset_x = sheet.sheet_index as f64 * (sheet.width_mm + 120.0);
        // Sheet boundary
        let border = [
            [sheet_offset_x, 0.0],
            [sheet_offset_x + sheet.width_mm, 0.0],
            [sheet_offset_x + sheet.width_mm, sheet.length_mm],
            [sheet_offset_x, sheet.length_mm],
        ];
        write_lwpolyline(
            &mut out,
            &format!("SHEET_{}_BORDER", sheet.sheet_index + 1),
            &border,
            handle,
        );
        handle += 1;

        for piece in &sheet.pieces {
            let prefix_for =
                |side: &str| format!("S{}_{}_", sheet.sheet_index + 1, side.to_ascii_uppercase());
            let transform = |p: [f64; 2], side: &str| match (side, axis) {
                ("bottom", Some('x')) => [sheet.width_mm - p[0], p[1]],
                ("bottom", Some('y')) => [p[0], sheet.length_mm - p[1]],
                _ => p,
            };
            let map_poly = |pts: &[[f64; 2]], side: &str| {
                pts.iter().map(|&p| transform(p, side)).collect::<Vec<_>>()
            };
            let outside = if axis.is_some() {
                "bottom"
            } else {
                &piece.side
            };
            let prefix = prefix_for(outside);
            let outline = map_poly(&piece.outline, outside);
            let out_layer = format!("{}CUT_OUTSIDE_Z{}", prefix, fmt_num(piece.thickness_mm));
            if let Some(c) = fit_circle(&outline) {
                write_circle(
                    &mut out,
                    &out_layer,
                    [c.center[0] + sheet_offset_x, c.center[1]],
                    c.radius_mm,
                    handle,
                );
                handle += 1;
            } else {
                let pts = translate_poly(&outline, sheet_offset_x, 0.0);
                write_lwpolyline(&mut out, &out_layer, &pts, handle);
                handle += 1;
            }

            let hole_side = if axis.is_some() { "top" } else { &piece.side };
            let in_layer = format!(
                "{}CUT_INSIDE_Z{}",
                prefix_for(hole_side),
                fmt_num(piece.thickness_mm)
            );
            for hole in &piece.through_holes {
                let hole = map_poly(hole, hole_side);
                if let Some(c) = fit_circle(&hole) {
                    write_circle(
                        &mut out,
                        &in_layer,
                        [c.center[0] + sheet_offset_x, c.center[1]],
                        c.radius_mm,
                        handle,
                    );
                } else {
                    let pts = translate_poly(&hole, sheet_offset_x, 0.0);
                    write_lwpolyline(&mut out, &in_layer, &pts, handle);
                }
                handle += 1;
            }

            for pk in &piece.pockets {
                let p_layer = format!("{}POCKET_Z{}", prefix_for(&pk.side), fmt_num(pk.depth_mm));
                let pts = translate_poly(&map_poly(&pk.points, &pk.side), sheet_offset_x, 0.0);
                write_lwpolyline(&mut out, &p_layer, &pts, handle);
                handle += 1;
            }

            for dr in &piece.drills {
                let d_layer = format!(
                    "{}DRILL_D{}_Z{}",
                    prefix_for(&dr.side),
                    fmt_num(dr.diameter_mm),
                    fmt_num(dr.depth_mm)
                );
                write_circle(
                    &mut out,
                    &d_layer,
                    {
                        let p = transform(dr.center, &dr.side);
                        [p[0] + sheet_offset_x, p[1]]
                    },
                    dr.diameter_mm * 0.5,
                    handle,
                );
                handle += 1;
            }

            for vc in &piece.v_carve_contours {
                let pts = translate_poly(&map_poly(vc, &piece.side), sheet_offset_x, 0.0);
                write_lwpolyline(
                    &mut out,
                    &format!("{}V_CARVE", prefix_for(&piece.side)),
                    &pts,
                    handle,
                );
                handle += 1;
            }
        }
    }

    out.push_str("0\r\nENDSEC\r\n0\r\nSECTION\r\n2\r\nOBJECTS\r\n");
    out.push_str("0\r\nDICTIONARY\r\n5\r\n15\r\n330\r\n0\r\n100\r\nAcDbDictionary\r\n281\r\n1\r\n3\r\nACAD_GROUP\r\n350\r\n16\r\n");
    out.push_str("0\r\nDICTIONARY\r\n5\r\n16\r\n330\r\n15\r\n100\r\nAcDbDictionary\r\n281\r\n1\r\n0\r\nENDSEC\r\n0\r\nEOF\r\n");
    out.replacen("@NEXT@", &format!("{handle:X}"), 1)
}

fn write_lwpolyline(out: &mut String, layer: &str, pts: &[[f64; 2]], handle: usize) {
    if pts.len() < 3 || pts.iter().any(|p| !p[0].is_finite() || !p[1].is_finite()) {
        return;
    }
    let _ = write!(
        out,
        "0\r\nLWPOLYLINE\r\n5\r\n{:X}\r\n330\r\nF\r\n100\r\nAcDbEntity\r\n8\r\n{}\r\n100\r\nAcDbPolyline\r\n90\r\n{}\r\n70\r\n1\r\n",
        handle,
        layer,
        pts.len()
    );
    for p in pts {
        let _ = write!(
            out,
            "10\r\n{}\r\n20\r\n{}\r\n",
            fmt_num(p[0]),
            fmt_num(p[1])
        );
    }
}

fn write_circle(out: &mut String, layer: &str, center: [f64; 2], radius: f64, handle: usize) {
    if !center[0].is_finite() || !center[1].is_finite() || !radius.is_finite() || radius <= 0.0 {
        return;
    }
    let _ = write!(
        out,
        "0\r\nCIRCLE\r\n5\r\n{:X}\r\n330\r\nF\r\n100\r\nAcDbEntity\r\n8\r\n{}\r\n100\r\nAcDbCircle\r\n10\r\n{}\r\n20\r\n{}\r\n30\r\n0\r\n40\r\n{}\r\n",
        handle,
        layer,
        fmt_num(center[0]),
        fmt_num(center[1]),
        fmt_num(radius)
    );
}

#[cfg(test)]
mod audit_tests {
    use super::*;
    use crate::geom2d::dist;
    use crate::model::{CornerReliefConfig, DrillFeature, PartSpec, SheetConfig, SheetPlacement};

    #[test]
    fn disconnected_rebate_returns_geometry_error() {
        let u = [
            [0., 0.],
            [100., 0.],
            [100., 100.],
            [70., 100.],
            [70., 30.],
            [30., 30.],
            [30., 100.],
            [0., 100.],
        ];
        let floor = [[0., 60.], [100., 60.], [100., 80.], [0., 80.]];
        assert_eq!(
            clip_open_floor(&u, &floor).unwrap_err().code,
            "invalid_geometry"
        );
    }

    #[test]
    fn outer_t_bone_slot_retains_a_valid_cutter_path() {
        let panel = [
            [0., 0.],
            [120., 0.],
            [120., 80.],
            [75., 80.],
            [75., 45.],
            [45., 45.],
            [45., 80.],
            [0., 80.],
        ];
        let (relieved, added) = apply_corner_reliefs(&panel, "t_bone", 6., false);
        assert_eq!(added, 2);
        assert!(is_simple_polygon(&relieved));
        assert!(crate::geom2d::offset_polygon(&relieved, 3.).is_some());
    }

    #[test]
    fn hull_edge_aligns_concave_bracket() {
        let part: PartSpec = serde_json::from_str(
            r#"{"id":"L","name":"L","thickness_mm":18,"grain":"none",
            "outline":[[0,0],[100,0],[100,10],[10,10],[10,100],[0,100]]}"#,
        )
        .unwrap();
        let rotated = align_to_fit(&part, 142., 78.).unwrap();
        let (lo, hi) = bbox_2d(&rotated.outline);
        assert!((hi[0] - lo[0]).min(hi[1] - lo[1]) < 78.);
    }

    #[test]
    fn relief_rejects_thin_dividers_and_drill_breakthrough() {
        let mut p: PartSpec = serde_json::from_str(
            r#"{"id":"p","name":"p","thickness_mm":18,
            "outline":[[0,0],[100,0],[100,100],[0,100]],
            "pockets":[{"points":[[20,20],[40,20],[40,40],[20,40]],"depth_mm":5},
            {"points":[[41,20],[61,20],[61,40],[41,40]],"depth_mm":5}]}"#,
        )
        .unwrap();
        let cfg = CornerReliefConfig {
            mode: "dogbone".into(),
            tool_diameter_mm: 6.,
        };
        let rejected = |p: &PartSpec| {
            assert!(matches!(
                shift_instance_to_origin(p, &cfg, 1),
                Err(JobError {
                    code: "invalid_geometry",
                    ..
                })
            ))
        };
        rejected(&p);
        p.pockets[1].side = "bottom".into();
        assert!(shift_instance_to_origin(&p, &cfg, 1).is_ok());
        let other = p.pockets.pop().unwrap();
        p.through_holes.push(other.points);
        rejected(&p);
        p.through_holes.clear();
        p.drills.push(DrillFeature {
            center: [41.5, 22.],
            diameter_mm: 2.,
            depth_mm: 5.,
            side: "top".into(),
        });
        rejected(&p);
    }

    #[test]
    fn dogbone_relief_uses_full_tool_radius_arc() {
        let poly = [
            [0.0, 0.0],
            [20.0, 0.0],
            [20.0, 20.0],
            [10.0, 20.0],
            [10.0, 10.0],
            [0.0, 10.0],
        ];
        let (out, added) = apply_corner_reliefs(&poly, "dogbone", 6.0, false);
        assert_eq!(added, 1);
        let shift = (3.0 * 0.98) / 2.0_f64.sqrt();
        let center = [10.0 - shift, 10.0 + shift];
        assert!(
            out.iter()
                .filter(|p| (dist(**p, center) - 3.05).abs() < 1e-6)
                .count()
                > 5
        );
        assert!(out.iter().all(|p| p[0].is_finite() && p[1].is_finite()));
    }

    #[test]
    fn obtuse_concave_corners_still_receive_dogbone_relief() {
        // Notch openings of 100 and 110 degrees (turn -80 / -70 degrees).
        for depth in [8.0, 7.27] {
            let poly = vec![
                [0.0, 0.0],
                [100.0, 0.0],
                [100.0, 100.0],
                [60.0, 100.0],
                [50.0, 100.0 - depth],
                [40.0, 100.0],
                [0.0, 100.0],
            ];
            let (out, added) = apply_corner_reliefs(&poly, "dogbone", 6.0, false);
            assert_eq!(added, 1, "relief pada takik {depth} hilang");
            assert!(is_simple_polygon(&out), "relief merusak kontur {depth}");
            assert!(out.len() > poly.len());
        }
    }

    #[test]
    fn relief_revalidates_drills_and_carve_contours_against_new_outline() {
        let mut p: PartSpec = serde_json::from_str(
            r#"{"id":"notch","name":"n","thickness_mm":18,
            "outline":[[0,0],[60,0],[60,60],[10,60],[10,10],[0,10]],
            "drills":[{"center":[13,13],"diameter_mm":6,"depth_mm":8}]}"#,
        )
        .unwrap();
        let cfg = CornerReliefConfig {
            mode: "dogbone".into(),
            tool_diameter_mm: 6.0,
        };
        // The dogbone at the concave corner eats into the Ø6 drill disc.
        assert!(matches!(
            shift_instance_to_origin(&p, &cfg, 1),
            Err(JobError {
                code: "invalid_geometry",
                ..
            })
        ));
        p.drills.clear();
        p.v_carve_contours = vec![vec![[10., 13.], [25., 13.], [25., 25.], [10., 25.]]];
        assert!(matches!(
            shift_instance_to_origin(&p, &cfg, 1),
            Err(JobError {
                code: "invalid_geometry",
                ..
            })
        ));
    }

    #[test]
    fn grazing_through_relief_needs_strict_perimeter_clearance() {
        let mut p: PartSpec = serde_json::from_str(
            r#"{"id":"p","name":"p","thickness_mm":18,
            "outline":[[0,0],[100,0],[100,100],[0,100]],
            "through_holes":[[[10,20],[40,20],[40,50],[10,50]]]}"#,
        )
        .unwrap();
        let cfg = CornerReliefConfig {
            mode: "dogbone".into(),
            tool_diameter_mm: 6.,
        };
        let (relieved, _) = apply_corner_reliefs(&p.through_holes[0], "dogbone", 6., true);
        let (lo, _) = bbox_2d(&relieved);
        let dx = 0.00001 - lo[0];
        p.through_holes[0] = translate_poly(&p.through_holes[0], dx, 0.);
        assert!(crate::validation::ring_strictly_inside(
            &p.outline,
            &p.through_holes[0]
        ));
        assert!(crate::validation::ring_inside(
            &p.outline,
            &translate_poly(&relieved, dx, 0.)
        ));
        assert!(matches!(
            shift_instance_to_origin(&p, &cfg, 1),
            Err(JobError {
                code: "invalid_geometry",
                ..
            })
        ));
    }

    #[test]
    fn clip_rebate_with_interior_vertices_and_relief() {
        let p: PartSpec = serde_json::from_str(r#"{"id":"rebate","name":"p","thickness_mm":18,
            "outline":[[0,0],[100,0],[100,100],[60,100],[60,40],[40,40],[40,100],[0,100]],
            "pockets":[{"points":[[0,0],[90,0],[90,40],[40,40],[40,95],[0,95]],"depth_mm":9,"kind":"rabbet"}]}"#).unwrap();
        let cfg = CornerReliefConfig {
            mode: "dogbone".into(),
            tool_diameter_mm: 6.,
        };
        let inst = shift_instance_to_origin(&p, &cfg, 1).unwrap();
        assert!(inst.reliefs_added > 2);
        assert!(crate::validation::ring_inside(
            &inst.outline,
            &inst.pockets[0].points
        ));
    }

    #[test]
    fn open_l_shaped_rebate_floor_is_clipped_without_collapse() {
        let p: PartSpec = serde_json::from_str(
            r#"{"id":"lrebate","name":"l","thickness_mm":18,
            "outline":[[0,0],[100,0],[100,100],[60,100],[60,40],[40,40],[40,100],[0,100]],
            "pockets":[{"points":[[0,0],[100,0],[100,40],[40,40],[40,100],[0,100]],"depth_mm":9,"kind":"open"}]}"#,
        )
        .unwrap();
        let cfg = CornerReliefConfig {
            mode: "dogbone".into(),
            tool_diameter_mm: 6.0,
        };
        let inst = shift_instance_to_origin(&p, &cfg, 1).expect("L rebate harus tetap valid");
        assert!(inst.pockets[0].points.len() >= 3);
        assert!(crate::validation::ring_inside(
            &inst.outline,
            &inst.pockets[0].points
        ));
    }

    #[test]
    fn dxf_writer_skips_degenerate_entities() {
        let mut out = String::new();
        write_lwpolyline(&mut out, "X", &[[0.0, 0.0]], 1);
        write_circle(&mut out, "X", [0.0, 0.0], -1.0, 2);
        write_circle(&mut out, "X", [0.0, 0.0], f64::NAN, 3);
        assert!(!out.contains("LWPOLYLINE"));
        assert!(!out.contains("CIRCLE"));
    }

    #[test]
    fn relief_keeps_design_anchor_after_final_origin_shift() {
        let part = PartSpec {
            id: "L2".into(),
            name: "L 2mm".into(),
            qty: 1,
            thickness_mm: 18.0,
            width_mm: None,
            height_mm: None,
            grain: "x".into(),
            side: "top".into(),
            outline: vec![
                [0.0, 0.0],
                [100.0, 0.0],
                [100.0, 80.0],
                [2.0, 80.0],
                [2.0, 230.0],
                [0.0, 230.0],
            ],
            drills: vec![DrillFeature {
                center: [40.0, 30.0],
                diameter_mm: 6.0,
                depth_mm: 4.0,
                side: "top".into(),
            }],
            pockets: vec![],
            through_holes: vec![],
            v_carve_contours: vec![],
            surface_triangles: vec![[[75.0, 10.0, 0.0], [90.0, 10.0, -1.0], [75.0, 25.0, -2.0]]],
            has_3d_surface: None,
        };
        let relief = CornerReliefConfig {
            mode: "t_bone".into(),
            tool_diameter_mm: 6.0,
        };
        // The relief cuts through a 2 mm arm. Reject this topology instead of
        // treating the remaining intersecting outline as a usable workpiece.
        assert!(matches!(
            shift_instance_to_origin(&part, &relief, 1),
            Err(JobError {
                code: "invalid_geometry",
                ..
            })
        ));
        let mut wide = part;
        wide.outline[3][0] = 8.0;
        wide.outline[4][0] = 8.0;
        let inst = shift_instance_to_origin(&wide, &relief, 1).unwrap();
        let anchor = inst.outline[0];
        assert!((inst.drills[0].center[0] - anchor[0] - 40.0).abs() < 1e-9);
        assert!((inst.drills[0].center[1] - anchor[1] - 30.0).abs() < 1e-9);
        assert!((inst.surface_triangles[0][0][0] - anchor[0] - 75.0).abs() < 1e-9);
        assert_eq!(inst.surface_triangles[0][0][2], 0.0);
    }

    #[test]
    fn nesting_uses_separate_stock_thickness_sheets() {
        let part = |id: &str, thickness_mm: f64, grain: &str| PartSpec {
            id: id.into(),
            name: id.into(),
            qty: 1,
            thickness_mm,
            width_mm: None,
            height_mm: None,
            grain: grain.into(),
            side: "top".into(),
            outline: vec![[0.0, 0.0], [50.0, 0.0], [50.0, 30.0], [0.0, 30.0]],
            drills: vec![],
            pockets: vec![],
            through_holes: vec![],
            v_carve_contours: vec![],
            surface_triangles: vec![],
            has_3d_surface: None,
        };
        let sheet = SheetConfig {
            width_mm: 300.0,
            length_mm: 300.0,
            gap_mm: 5.0,
            border_margin_mm: 10.0,
        };
        let (placed, unplaced, _) = nest_parts(
            &[part("A", 12.0, "x"), part("B", 18.0, "none")],
            &sheet,
            &CornerReliefConfig::default(),
        )
        .unwrap();
        assert!(unplaced.is_empty());
        assert_eq!(placed.len(), 2);
        assert_eq!(
            placed.iter().map(|s| s.sheet_index).collect::<Vec<_>>(),
            [0, 1]
        );
        assert!(!placed[0].pieces[0].rotated);
    }

    #[test]
    fn dxf_uses_sheet_side_layers_and_explicit_flip_only() {
        let make_piece = |outline: Vec<[f64; 2]>| PlacedPart {
            part_id: "p".into(),
            instance_index: 1,
            name: "p".into(),
            sheet_index: 0,
            x_mm: 0.0,
            y_mm: 0.0,
            width_mm: 20.0,
            height_mm: 10.0,
            rotated: false,
            thickness_mm: 18.0,
            side: "bottom".into(),
            outline,
            through_holes: vec![],
            pockets: vec![],
            drills: vec![],
            v_carve_contours: vec![],
            surface_triangles: vec![],
            circle_outlines: vec![],
        };
        let sheet = SheetPlacement {
            sheet_index: 0,
            width_mm: 100.0,
            length_mm: 80.0,
            efficiency_pct: 10.0,
            waste_pct: 90.0,
            pieces: vec![make_piece(vec![
                [10.0, 10.0],
                [30.0, 10.0],
                [30.0, 20.0],
                [10.0, 20.0],
            ])],
        };
        let mut sheet = sheet;
        sheet.pieces[0]
            .through_holes
            .push(vec![[12., 12.], [16., 12.], [16., 16.], [12., 16.]]);
        let plain = build_dxf(&[sheet.clone()]);
        let flipped = build_dxf_with_flip(&[sheet], Some("X"));
        assert!(plain.contains("S1_BOTTOM_CUT_OUTSIDE_Z18"));
        assert_eq!(plain.matches("S1_BOTTOM_CUT_INSIDE_Z18").count(), 2);
        assert_eq!(flipped.matches("S1_TOP_CUT_INSIDE_Z18").count(), 2);
        for table in [
            "VPORT",
            "LTYPE",
            "LAYER",
            "STYLE",
            "VIEW",
            "UCS",
            "APPID",
            "DIMSTYLE",
            "BLOCK_RECORD",
        ] {
            assert!(plain.contains(&format!("0\r\nTABLE\r\n2\r\n{table}\r\n")));
        }
        for tag in [
            "AC1015",
            "$HANDSEED",
            "BLOCKS",
            "*Model_Space",
            "*Paper_Space",
            "OBJECTS",
            "ACAD_GROUP",
        ] {
            assert!(plain.lines().any(|line| line == tag));
        }
        let entities = plain
            .split("2\r\nENTITIES\r\n")
            .nth(1)
            .unwrap()
            .split("0\r\nENDSEC")
            .next()
            .unwrap();
        assert_eq!(
            entities.matches("AcDbEntity").count(),
            entities.matches("330\r\nF\r\n").count()
        );
        let seed = plain
            .split("$HANDSEED\r\n5\r\n")
            .nth(1)
            .unwrap()
            .lines()
            .next()
            .unwrap();
        let seed = usize::from_str_radix(seed, 16).unwrap();
        let mut ids = BTreeSet::new();
        let lines: Vec<_> = plain.lines().collect();
        for pair in lines.chunks_exact(2) {
            if matches!(pair[0], "5" | "105") {
                let id = usize::from_str_radix(pair[1], 16).unwrap();
                assert!(id <= seed && ids.insert(id));
            }
        }
        assert!(plain.contains("10\r\n10\r\n20\r\n10\r\n"));
        assert!(flipped.contains("10\r\n70\r\n20\r\n10\r\n"));
    }

    #[test]
    fn diagonal_board_fits_only_when_grain_is_unlocked() {
        let mut p: PartSpec = serde_json::from_str(
            r#"{"id":"angled","name":"angled","thickness_mm":18,
            "grain":"x","outline":[[0,0],[80,80],[60,100],[-20,20]],
            "drills":[{"center":[20,40],"diameter_mm":5,"depth_mm":8}]}"#,
        )
        .unwrap();
        assert!(align_to_fit(&p, 120., 35.).is_none());
        p.grain = "none".into();
        let q = align_to_fit(&p, 120., 35.).unwrap();
        assert!(
            (crate::geom2d::dist(q.outline[0], q.drills[0].center) - 20.0f64.hypot(40.)).abs()
                < 1e-8
        );
        let (lo, hi) = bbox_2d(&q.outline);
        assert!((hi[0] - lo[0]).min(hi[1] - lo[1]) < 35.);
    }

    #[test]
    fn dogbone_does_not_expand_a_pocket_through_an_open_edge() {
        let p: PartSpec = serde_json::from_str(
            r#"{"id":"edge","name":"rail","thickness_mm":18,
            "outline":[[0,0],[100,0],[100,60],[0,60]],
            "pockets":[{"points":[[20,0],[80,0],[80,40],[20,40]],"depth_mm":9}]}"#,
        )
        .unwrap();
        let cfg = CornerReliefConfig {
            mode: "dogbone".into(),
            tool_diameter_mm: 6.,
        };
        let inst = shift_instance_to_origin(&p, &cfg, 1).unwrap();
        assert_eq!(inst.reliefs_added, 2);
        assert!(crate::validation::ring_inside(
            &inst.outline,
            &inst.pockets[0].points
        ));
    }

    #[test]
    fn open_rebate_keeps_exterior_relief_and_stock_limits() {
        let mut p: PartSpec = serde_json::from_str(
            r#"{"id":"rail","name":"rail","thickness_mm":18,
            "outline":[[0,10],[61,10],[61,0],[180,0],[180,60],[61,60],[61,50],[0,50]],
            "pockets":[{"points":[[61,10],[0,10],[0,50],[61,50]],"depth_mm":9}]}"#,
        )
        .unwrap();
        let cfg = CornerReliefConfig {
            mode: "dogbone".into(),
            tool_diameter_mm: 6.,
        };
        let inst = shift_instance_to_origin(&p, &cfg, 1).unwrap();
        assert_eq!(inst.reliefs_added, 2);
        let floor = &inst.pockets[0].points;
        assert!(signed_area(floor) > 2400. && signed_area(floor) < 2440.);
        assert!(crate::validation::ring_inside(&inst.outline, floor));
        assert!(crate::validation::ring_inside(&p.pockets[0].points, floor));
        p.pockets[0].points[1][0] = -1.;
        assert!(shift_instance_to_origin(&p, &cfg, 1).is_err());
    }

    #[test]
    fn rebates_work_at_both_ends_in_either_winding() {
        let mut p: PartSpec = serde_json::from_str(r#"{"id":"test","name":"test","thickness_mm":18,
        "outline":[[61,0],[61,10],[0,10],[0,50],[61,50],[61,60],[511,60],[511,50],[572,50],[572,10],[511,10],[511,0]],
        "pockets":[{"points":[[61,10],[61,50],[0,50],[0,10]],"depth_mm":9,"side":"bottom","kind":"pocket"},
        {"points":[[511,50],[511,10],[572,10],[572,50]],"depth_mm":9,"side":"bottom","kind":"pocket"}]}"#).unwrap();
        let cfg = CornerReliefConfig {
            mode: "dogbone".into(),
            tool_diameter_mm: 6.,
        };
        for _ in 0..2 {
            let inst = shift_instance_to_origin(&p, &cfg, 1).unwrap();
            assert_eq!(inst.reliefs_added, 4);
            assert_eq!(inst.pockets.len(), 2);
            for pk in &inst.pockets {
                assert!(signed_area(&pk.points) > 2400. && signed_area(&pk.points) < 2440.);
                assert!(crate::validation::ring_inside(&inst.outline, &pk.points));
            }
            p.outline.reverse();
            for pk in &mut p.pockets {
                pk.points.reverse();
            }
        }
    }
}
