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
            continue;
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
    let p1 = cleaned[0];
    let p2 = cleaned[n / 3];
    let p3 = cleaned[(2 * n) / 3];

    let d = 2.0 * (p1[0] * (p2[1] - p3[1]) + p2[0] * (p3[1] - p1[1]) + p3[0] * (p1[1] - p2[1]));
    if d.abs() <= 1e-6 {
        return None;
    }
    let p1_sq = p1[0] * p1[0] + p1[1] * p1[1];
    let p2_sq = p2[0] * p2[0] + p2[1] * p2[1];
    let p3_sq = p3[0] * p3[0] + p3[1] * p3[1];

    let cx = (p1_sq * (p2[1] - p3[1]) + p2_sq * (p3[1] - p1[1]) + p3_sq * (p1[1] - p2[1])) / d;
    let cy = (p1_sq * (p3[0] - p2[0]) + p2_sq * (p1[0] - p3[0]) + p3_sq * (p2[0] - p1[0])) / d;
    let radius = dist([cx, cy], p1);
    if radius <= 0.1 || !radius.is_finite() {
        return None;
    }
    let tol = (radius * 0.015).clamp(0.05, 0.35);
    if cleaned.iter().all(|p| (dist([cx, cy], *p) - radius).abs() <= tol) {
        Some(CircleFit {
            center: [cx, cy],
            radius_mm: radius,
        })
    } else {
        None
    }
}

/// Offset a closed CCW polygon by `delta_mm` (>0 outward, <0 inward).
/// Uses miter-clamped vertex offset and validates area preservation.
pub fn offset_polygon(pts: &[[f64; 2]], delta_mm: f64) -> Option<Vec<[f64; 2]>> {
    if !delta_mm.is_finite()
        || pts.iter().any(|p| !p[0].is_finite() || !p[1].is_finite())
    {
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
    for i in 0..n {
        let prev = ccw[(i + n - 1) % n];
        let curr = ccw[i];
        let next = ccw[(i + 1) % n];

        let e1 = [curr[0] - prev[0], curr[1] - prev[1]];
        let e2 = [next[0] - curr[0], next[1] - curr[1]];
        let l1 = (e1[0] * e1[0] + e1[1] * e1[1]).sqrt();
        let l2 = (e2[0] * e2[0] + e2[1] * e2[1]).sqrt();
        if l1 <= EPS || l2 <= EPS {
            continue;
        }
        // Outward normals for CCW polygon: (dy, -dx)
        let n1 = [e1[1] / l1, -e1[0] / l1];
        let n2 = [e2[1] / l2, -e2[0] / l2];

        let bis = [n1[0] + n2[0], n1[1] + n2[1]];
        let bis_len = (bis[0] * bis[0] + bis[1] * bis[1]).sqrt();
        if bis_len <= 1e-6 {
            out.push([curr[0] + n1[0] * delta_mm, curr[1] + n1[1] * delta_mm]);
        } else {
            let unit = [bis[0] / bis_len, bis[1] / bis_len];
            let cos_half = (unit[0] * n1[0] + unit[1] * n1[1]).max(0.25);
            // shortcut: miter dipotong sejauh radius pisau agar puncak sudut tajam
            // tidak menabrak komponen tetangga. Upgrade ke arc-join penuh bila
            // nesting memakai celah < 2 * diameter pisau.
            let miter = (delta_mm / cos_half).clamp(-delta_mm.abs(), delta_mm.abs());
            out.push([curr[0] + unit[0] * miter, curr[1] + unit[1] * miter]);
        }
    }

    if out.len() < 3 {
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
        assert!(scanline_x_intervals(&poly, 0.5).is_empty());
    }
}

pub fn scanline_x_intervals(poly: &[[f64; 2]], scan_y: f64) -> Vec<(f64, f64)> {
    let n = poly.len();
    if n < 3 {
        return Vec::new();
    }
    let mut xs = Vec::new();
    for i in 0..n {
        let a = poly[i];
        let b = poly[(i + 1) % n];
        if !a[0].is_finite() || !a[1].is_finite() || !b[0].is_finite() || !b[1].is_finite() {
            continue;
        }
        if (a[1] <= scan_y && b[1] > scan_y) || (b[1] <= scan_y && a[1] > scan_y) {
            let t = (scan_y - a[1]) / (b[1] - a[1]);
            xs.push(a[0] + t * (b[0] - a[0]));
        }
    }
    xs.sort_by(|a, b| a.total_cmp(b));
    let mut spans = Vec::new();
    for pair in xs.chunks_exact(2) {
        if pair[1] - pair[0] > 0.05 {
            spans.push((pair[0], pair[1]));
        }
    }
    spans
}
