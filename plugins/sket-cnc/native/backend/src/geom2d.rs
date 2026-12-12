use crate::model::CircleFit;

pub const EPS: f64 = 1e-5;

pub fn signed_area(pts: &[[f64; 2]]) -> f64 {
    if pts.len() < 3 {
        return 0.0;
    }
    let mut area = 0.0;
    for i in 0..pts.len() {
        let a = pts[i];
        let b = pts[(i + 1) % pts.len()];
        area += a[0] * b[1] - b[0] * a[1];
    }
    0.5 * area
}

pub fn ensure_ccw(pts: &[[f64; 2]]) -> Vec<[f64; 2]> {
    let mut out = clean_polygon(pts);
    if signed_area(&out) < 0.0 {
        out.reverse();
    }
    out
}

pub fn clean_polygon(pts: &[[f64; 2]]) -> Vec<[f64; 2]> {
    let mut out: Vec<[f64; 2]> = Vec::with_capacity(pts.len());
    for &p in pts {
        if !p[0].is_finite() || !p[1].is_finite() {
            return Vec::new();
        }
        if let Some(last) = out.last() {
            if dist(p, *last) <= EPS {
                continue;
            }
        }
        out.push(p);
    }
    if out.len() > 1 && dist(out[0], *out.last().unwrap()) <= EPS {
        out.pop();
    }
    out
}

pub fn dist(a: [f64; 2], b: [f64; 2]) -> f64 {
    ((a[0] - b[0]).powi(2) + (a[1] - b[1]).powi(2)).sqrt()
}

pub fn dist3(a: [f64; 3], b: [f64; 3]) -> f64 {
    ((a[0] - b[0]).powi(2) + (a[1] - b[1]).powi(2) + (a[2] - b[2]).powi(2)).sqrt()
}

pub fn bbox_2d(pts: &[[f64; 2]]) -> ([f64; 2], [f64; 2]) {
    let mut min_p = [f64::INFINITY, f64::INFINITY];
    let mut max_p = [f64::NEG_INFINITY, f64::NEG_INFINITY];
    for p in pts {
        min_p[0] = min_p[0].min(p[0]);
        min_p[1] = min_p[1].min(p[1]);
        max_p[0] = max_p[0].max(p[0]);
        max_p[1] = max_p[1].max(p[1]);
    }
    (min_p, max_p)
}

pub fn translate_poly(pts: &[[f64; 2]], dx: f64, dy: f64) -> Vec<[f64; 2]> {
    pts.iter().map(|p| [p[0] + dx, p[1] + dy]).collect()
}

pub fn rotate_poly_90_cw_shifted(pts: &[[f64; 2]]) -> Vec<[f64; 2]> {
    // Rotate 90 deg CCW around origin then shift so min_x=0, min_y=0
    let rot: Vec<[f64; 2]> = pts.iter().map(|p| [-p[1], p[0]]).collect();
    let (min_p, _) = bbox_2d(&rot);
    translate_poly(&rot, -min_p[0], -min_p[1])
}

/// Fit a circle to a closed polygon (>= 12 vertices) like OpenCutList::CircleFinder.
pub fn fit_circle(pts: &[[f64; 2]]) -> Option<CircleFit> {
    let cleaned = clean_polygon(pts);
    if cleaned.len() < 12 {
        return None;
    }
    let n = cleaned.len();
    let origin = cleaned[0];
    let local = |p: [f64; 2]| [p[0] - origin[0], p[1] - origin[1]];
    let p2 = local(cleaned[n / 3]);
    let p3 = local(cleaned[(2 * n) / 3]);

    let d = 2.0 * (p2[0] * p3[1] - p3[0] * p2[1]);
    if d.abs() <= 1e-6 {
        return None;
    }
    let p2_sq = p2[0] * p2[0] + p2[1] * p2[1];
    let p3_sq = p3[0] * p3[0] + p3[1] * p3[1];

    let cx = (p2_sq * p3[1] - p3_sq * p2[1]) / d;
    let cy = (p3_sq * p2[0] - p2_sq * p3[0]) / d;
    let radius = cx.hypot(cy);
    if radius <= 0.1 || !radius.is_finite() {
        return None;
    }
    let tol = (radius * 0.015).clamp(0.05, 0.35);
    let max_chord = 2.0 * radius * (2.5 * std::f64::consts::PI / n as f64).sin();
    if cleaned.iter().enumerate().all(|(i, &p)| {
        (dist([cx, cy], local(p)) - radius).abs() <= tol
            && dist(p, cleaned[(i + 1) % n]) <= max_chord + tol
    }) {
        Some(CircleFit {
            center: [cx + origin[0], cy + origin[1]],
            radius_mm: radius,
        })
    } else {
        None
    }
}

/// Offset a closed CCW polygon by `delta_mm` (>0 outward, <0 inward).
/// Round the exposed corners and intersect the overlapping offset edges.
pub fn offset_polygon(pts: &[[f64; 2]], delta_mm: f64) -> Option<Vec<[f64; 2]>> {
    if !delta_mm.is_finite() || pts.iter().any(|p| !p[0].is_finite() || !p[1].is_finite()) {
        return None;
    }
    let ccw = ensure_ccw(pts);
    let n = ccw.len();
    if n < 3 {
        return None;
    }
    if delta_mm.abs() <= EPS {
        return Some(ccw);
    }

    let mut out = Vec::with_capacity(n);
    let mut starts = Vec::with_capacity(n);
    let radius = delta_mm.abs();
    // Round to a radial chord error below 0.01 mm.
    let arc_step = (2.0 * (1.0 - 0.009 / radius).clamp(-1.0, 1.0).acos())
        .clamp(0.005, std::f64::consts::FRAC_PI_2);
    for i in 0..n {
        let prev = ccw[(i + n - 1) % n];
        let curr = ccw[i];
        let next = ccw[(i + 1) % n];

        let e1 = [curr[0] - prev[0], curr[1] - prev[1]];
        let e2 = [next[0] - curr[0], next[1] - curr[1]];
        let l1 = (e1[0] * e1[0] + e1[1] * e1[1]).sqrt();
        let l2 = (e2[0] * e2[0] + e2[1] * e2[1]).sqrt();
        if l1 <= EPS || l2 <= EPS {
            return None;
        }
        starts.push(out.len());
        // Outward normals for CCW polygon: (dy, -dx)
        let n1 = [e1[1] / l1, -e1[0] / l1];
        let n2 = [e2[1] / l2, -e2[0] / l2];

        let cross = n1[0] * n2[1] - n1[1] * n2[0];
        let dot = n1[0] * n2[0] + n1[1] * n2[1];
        if dot < -0.999_999 {
            return None;
        }
        if cross * delta_mm > EPS {
            let angle = (delta_mm * n1[1]).atan2(delta_mm * n1[0]);
            let turn = cross.atan2(dot);
            let steps = (turn.abs() / arc_step).ceil().max(1.0) as usize;
            for step in 0..=steps {
                let a = angle + turn * step as f64 / steps as f64;
                out.push([curr[0] + radius * a.cos(), curr[1] + radius * a.sin()]);
            }
        } else {
            let miter = delta_mm / (1.0 + dot);
            let point = [
                curr[0] + (n1[0] + n2[0]) * miter,
                curr[1] + (n1[1] + n2[1]) * miter,
            ];
            // A local intersection beyond an adjacent edge requires polygon
            // clipping. A single-ring result there would silently create a loop.
            if dist(
                point,
                [curr[0] + n1[0] * delta_mm, curr[1] + n1[1] * delta_mm],
            ) >= l1.min(l2)
            {
                return None;
            }
            out.push(point);
        }
    }

    for i in 0..n {
        let next = (i + 1) % n;
        let a = out[if next == 0 {
            out.len() - 1
        } else {
            starts[next] - 1
        }];
        let b = out[starts[next]];
        let edge = [ccw[next][0] - ccw[i][0], ccw[next][1] - ccw[i][1]];
        if (b[0] - a[0]) * edge[0] + (b[1] - a[1]) * edge[1] < -EPS {
            return None;
        }
    }
    let out = clean_polygon(&out);
    if out.len() < 3 || signed_area(&out) <= 0.0 {
        return None;
    }
    if delta_mm < 0.0 {
        // Inward offset collapsed if sign flipped or area shrank to tiny sliver
        let area = signed_area(&out);
        if area <= 0.2 {
            return None;
        }
        // Verify bounding box didn't invert wildly
        let (b_min, b_max) = bbox_2d(&out);
        if (b_max[0] - b_min[0]) <= 0.2 || (b_max[1] - b_min[1]) <= 0.2 {
            return None;
        }
    }
    Some(out)
}

/// Intersect a horizontal scanline y = scan_y with polygon edges, returning sorted X pairs.
#[cfg(test)]
mod audit_tests {
    use super::*;

    #[test]
    fn miter_offset_never_protrudes_beyond_tool_radius() {
        let poly = [[0.0, 0.0], [100.0, 0.0], [0.0, 5.0]];
        let out = offset_polygon(&poly, 3.0).expect("offset harus valid");
        let (lo, hi) = bbox_2d(&out);
        assert!(hi[0] <= 103.001, "miter tembus ke X={}", hi[0]);
        assert!(lo[0] >= -3.001, "miter tembus ke X={}", lo[0]);
    }

    #[test]
    fn offset_rejects_non_finite_vertices() {
        let poly = [[0.0, 0.0], [f64::NAN, 1.0], [1.0, 0.0]];
        assert!(offset_polygon(&poly, 3.0).is_none());
    }

    #[test]
    fn scanline_skips_non_finite_polygon() {
        let poly = [[0.0, 0.0], [f64::INFINITY, 1.0], [1.0, 0.0]];
        assert!(raster_x_intervals(&poly, &[0.5])[0].is_empty());
    }

    #[test]
    fn raster_boundary_rounding_uses_the_same_half_open_rule() {
        let poly = [[0.0, 0.0], [10.0, 0.0], [10.0, 10.0], [0.0, 10.0]];
        let spans = raster_x_intervals(&poly, &[-1e-14, 0.0, 5.0, 10.0 - 1e-14, 10.0]);
        assert_eq!(
            spans,
            [
                vec![(0.0, 10.0)],
                vec![(0.0, 10.0)],
                vec![(0.0, 10.0)],
                vec![],
                vec![]
            ]
        );
    }
}

/// Intersect an ascending sequence of rows with the polygon's active edges.
pub fn raster_x_intervals(poly: &[[f64; 2]], rows: &[f64]) -> Vec<Vec<(f64, f64)>> {
    const EDGE_EPS: f64 = 1e-9;
    if poly.len() < 3 || poly.iter().flatten().any(|v| !v.is_finite()) {
        return vec![Vec::new(); rows.len()];
    }
    let mut edges: Vec<_> = poly
        .iter()
        .zip(poly.iter().cycle().skip(1))
        .filter_map(|(&a, &b)| {
            let (low, high) = if a[1] < b[1] { (a, b) } else { (b, a) };
            (high[1] - low[1] > EDGE_EPS).then_some((low, high))
        })
        .collect();
    edges.sort_by(|a, b| a.0[1].total_cmp(&b.0[1]));
    let mut pending = edges.into_iter().peekable();
    let mut active: Vec<([f64; 2], [f64; 2])> = Vec::new();
    let mut xs = Vec::new();
    rows.iter()
        .map(|&y| {
            if !y.is_finite() {
                return Vec::new();
            }
            let limit = y + EDGE_EPS;
            while pending.peek().is_some_and(|(lo, _)| lo[1] <= limit) {
                active.extend(pending.next());
            }
            active.retain(|(_, hi)| hi[1] > limit);
            xs.clear();
            xs.extend(active.iter().map(|(a, b)| {
                let t = (y - a[1]).max(0.0) / (b[1] - a[1]);
                a[0] + t * (b[0] - a[0])
            }));
            xs.sort_by(f64::total_cmp);
            xs.chunks_exact(2)
                .filter_map(|pair| (pair[1] - pair[0] > 0.05).then_some((pair[0], pair[1])))
                .collect()
        })
        .collect()
}
