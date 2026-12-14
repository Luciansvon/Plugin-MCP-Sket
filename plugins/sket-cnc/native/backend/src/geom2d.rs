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
    // Linear stack cleanup avoids quadratic behavior on dense jittered edges.
    let mut compact: Vec<[f64; 2]> = Vec::with_capacity(out.len());
    for p in out {
        compact.push(p);
        while compact.len() >= 3 {
            let n = compact.len();
            if nearly_collinear(compact[n - 3], compact[n - 2], compact[n - 1]) {
                compact.remove(n - 2);
            } else {
                break;
            }
        }
    }
    while compact.len() >= 3 {
        let n = compact.len();
        if nearly_collinear(compact[n - 2], compact[n - 1], compact[0]) {
            compact.pop();
        } else if nearly_collinear(compact[n - 1], compact[0], compact[1]) {
            compact.remove(0);
        } else {
            break;
        }
    }
    compact
}

fn nearly_collinear(a: [f64; 2], b: [f64; 2], c: [f64; 2]) -> bool {
    let ab = [b[0] - a[0], b[1] - a[1]];
    let bc = [c[0] - b[0], c[1] - b[1]];
    let scale = ab[0].hypot(ab[1]).max(bc[0].hypot(bc[1]));
    let cross = ab[0] * bc[1] - ab[1] * bc[0];
    let dot = ab[0] * bc[0] + ab[1] * bc[1];
    scale > EPS && cross.abs() <= 1e-9 * scale * scale && dot >= -EPS * scale
}

/// Return false for malformed, degenerate, self-crossing, or over-budget rings.
/// The x-sorted sweep prunes most segment pairs; a hard candidate budget keeps
/// adversarial dense input bounded and fails closed.
pub fn is_simple_polygon(pts: &[[f64; 2]]) -> bool {
    const MAX_CANDIDATES: usize = 1_000_000;
    let p = clean_polygon(pts);
    let n = p.len();
    if n < 3 || signed_area(&p).abs() <= EPS || p.iter().flatten().any(|v| !v.is_finite()) {
        return false;
    }
    let mut edges: Vec<(usize, [f64; 2], [f64; 2], f64, f64, f64, f64)> = (0..n)
        .map(|i| {
            let a = p[i];
            let b = p[(i + 1) % n];
            (
                i,
                a,
                b,
                a[0].min(b[0]),
                a[0].max(b[0]),
                a[1].min(b[1]),
                a[1].max(b[1]),
            )
        })
        .collect();
    edges.sort_by(|a, b| a.3.total_cmp(&b.3));
    let mut active: Vec<(usize, [f64; 2], [f64; 2], f64, f64, f64, f64)> = Vec::new();
    let mut checks = 0usize;
    for edge in edges {
        active.retain(|e| e.4 + EPS >= edge.3);
        for other in &active {
            if other.6 + EPS < edge.5 || edge.6 + EPS < other.5 {
                continue;
            }
            let adjacent = other.0 + 1 == edge.0
                || edge.0 + 1 == other.0
                || (other.0 == 0 && edge.0 == n - 1)
                || (edge.0 == 0 && other.0 == n - 1);
            if adjacent {
                // Adjacent edges may share only their common endpoint; a
                // reversal/overlap is not a simple boundary.
                let endpoints = [
                    (other.1, edge.1),
                    (other.1, edge.2),
                    (other.2, edge.1),
                    (other.2, edge.2),
                ];
                let Some((shared_a, shared_b)) =
                    endpoints.into_iter().find(|(a, b)| dist(*a, *b) <= EPS)
                else {
                    return false;
                };
                let a = if dist(other.1, shared_a) <= EPS {
                    other.2
                } else {
                    other.1
                };
                let b = if dist(edge.1, shared_b) <= EPS {
                    edge.2
                } else {
                    edge.1
                };
                let va = [a[0] - shared_a[0], a[1] - shared_a[1]];
                let vb = [b[0] - shared_b[0], b[1] - shared_b[1]];
                let cross = va[0] * vb[1] - va[1] * vb[0];
                let dot = va[0] * vb[0] + va[1] * vb[1];
                if cross.abs() <= EPS * va[0].hypot(va[1]).max(vb[0].hypot(vb[1])) && dot > 0.0 {
                    return false;
                }
                continue;
            }
            checks += 1;
            if checks > MAX_CANDIDATES || segments_intersect(other.1, other.2, edge.1, edge.2) {
                return false;
            }
        }
        active.push(edge);
    }
    true
}

pub(crate) fn segments_intersect(a: [f64; 2], b: [f64; 2], c: [f64; 2], d: [f64; 2]) -> bool {
    let orient = |p: [f64; 2], q: [f64; 2], r: [f64; 2]| {
        (q[0] - p[0]) * (r[1] - p[1]) - (q[1] - p[1]) * (r[0] - p[0])
    };
    let on = |p: [f64; 2], q: [f64; 2], r: [f64; 2]| {
        r[0] >= p[0].min(q[0]) - EPS
            && r[0] <= p[0].max(q[0]) + EPS
            && r[1] >= p[1].min(q[1]) - EPS
            && r[1] <= p[1].max(q[1]) + EPS
    };
    let o1 = orient(a, b, c);
    let o2 = orient(a, b, d);
    let o3 = orient(c, d, a);
    let o4 = orient(c, d, b);
    let t1 = EPS * dist(a, b).max(1.0);
    let t2 = EPS * dist(c, d).max(1.0);
    (o1 > t1 && o2 < -t1 || o1 < -t1 && o2 > t1) && (o3 > t2 && o4 < -t2 || o3 < -t2 && o4 > t2)
        || o1.abs() <= t1 && on(a, b, c)
        || o2.abs() <= t1 && on(a, b, d)
        || o3.abs() <= t2 && on(c, d, a)
        || o4.abs() <= t2 && on(c, d, b)
}

pub fn dist(a: [f64; 2], b: [f64; 2]) -> f64 {
    ((a[0] - b[0]).powi(2) + (a[1] - b[1]).powi(2)).sqrt()
}

pub fn dist3(a: [f64; 3], b: [f64; 3]) -> f64 {
    ((a[0] - b[0]).powi(2) + (a[1] - b[1]).powi(2) + (a[2] - b[2]).powi(2)).sqrt()
}

fn point_in_ring(point: [f64; 2], ring: &[[f64; 2]]) -> bool {
    let mut inside = false;
    for i in 0..ring.len() {
        let a = ring[i];
        let b = ring[(i + 1) % ring.len()];
        let ab = [b[0] - a[0], b[1] - a[1]];
        let ap = [point[0] - a[0], point[1] - a[1]];
        let cross = ab[0] * ap[1] - ab[1] * ap[0];
        let dot = ap[0] * ab[0] + ap[1] * ab[1];
        if cross.abs() <= 1e-7 && dot >= -1e-7 && dot <= ab[0] * ab[0] + ab[1] * ab[1] + 1e-7 {
            return true;
        }
        if (a[1] > point[1]) != (b[1] > point[1]) {
            let x = (b[0] - a[0]) * (point[1] - a[1]) / (b[1] - a[1]) + a[0];
            if point[0] < x {
                inside = !inside;
            }
        }
    }
    inside
}

fn point_segment_distance_2d(p: [f64; 2], a: [f64; 2], b: [f64; 2]) -> f64 {
    let vx = b[0] - a[0];
    let vy = b[1] - a[1];
    let len_sq = vx * vx + vy * vy;
    if len_sq <= 1e-12 {
        return dist(p, a);
    }
    let t = (((p[0] - a[0]) * vx + (p[1] - a[1]) * vy) / len_sq).clamp(0.0, 1.0);
    dist(p, [a[0] + vx * t, a[1] + vy * t])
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
    let cleaned = ensure_ccw(pts);
    if cleaned.len() < 12 || !is_simple_polygon(&cleaned) {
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
    if !cleaned.iter().enumerate().all(|(i, &p)| {
        (dist([cx, cy], local(p)) - radius).abs() <= tol
            && dist(p, cleaned[(i + 1) % n]) <= max_chord + tol
    }) {
        return None;
    }
    // Vertices must wrap the centre in small, evenly spaced angular steps.
    // A flat closing edge leaves one huge gap and fails this test.
    let angles: Vec<f64> = cleaned
        .iter()
        .map(|&p| {
            let q = local(p);
            (q[1] - cy).atan2(q[0] - cx)
        })
        .collect();
    let mut gaps = Vec::with_capacity(n);
    for i in 0..n {
        let mut gap = angles[(i + 1) % n] - angles[i];
        while gap <= 0.0 {
            gap += std::f64::consts::TAU;
        }
        gaps.push(gap);
    }
    let angle_sum: f64 = gaps.iter().sum();
    gaps.sort_unstable_by(f64::total_cmp);
    let median_gap = (gaps[(n - 1) / 2] + gaps[n / 2]) * 0.5;
    let max_gap = gaps[n - 1];
    if (angle_sum - std::f64::consts::TAU).abs() > 1e-3
        || max_gap > std::f64::consts::FRAC_PI_4 + 0.05
        || max_gap > 1.5 * median_gap
    {
        return None;
    }
    Some(CircleFit {
        center: [cx + origin[0], cy + origin[1]],
        radius_mm: radius,
    })
}

/// Offset a closed CCW polygon by `delta_mm` (>0 outward, <0 inward).
/// Round the exposed corners and intersect the overlapping offset edges.
pub fn offset_polygon(pts: &[[f64; 2]], delta_mm: f64) -> Option<Vec<[f64; 2]>> {
    if !delta_mm.is_finite() || pts.iter().any(|p| !p[0].is_finite() || !p[1].is_finite()) {
        return None;
    }
    // Collapse sub-5 micron bevels only when generating an offset.
    let mut ccw = ensure_ccw(pts);
    if delta_mm.abs() > EPS {
        ccw.dedup_by(|a, b| dist(*a, *b) < 0.005);
        while ccw.len() > 1 && dist(ccw[0], ccw[ccw.len() - 1]) < 0.005 {
            ccw.pop();
        }
    }
    let n = ccw.len();
    if n < 3 || !is_simple_polygon(&ccw) {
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
        if cross * delta_mm.signum() > 1e-9 {
            let angle = (delta_mm * n1[1]).atan2(delta_mm * n1[0]);
            let turn = cross.atan2(dot);
            let steps = (turn.abs() / arc_step).ceil().max(1.0) as usize;
            if out.len().saturating_add(steps + 1) > 100_000 {
                return None;
            }
            for step in 0..=steps {
                let a = angle + turn * step as f64 / steps as f64;
                out.push([curr[0] + radius * a.cos(), curr[1] + radius * a.sin()]);
            }
        } else {
            let normal_sum = (n1[0] + n2[0]).hypot(n1[1] + n2[1]);
            if 1.0 + dot <= 1e-6 || normal_sum <= EPS {
                return None;
            }
            // Inward acute miters must stay exact: clamping toward 4R pulls the
            // vertex outward toward the boundary and overcuts the wall.
            let miter = if delta_mm < 0.0 {
                delta_mm / (1.0 + dot)
            } else {
                delta_mm * (1.0 / (1.0 + dot)).min(4.0 / normal_sum)
            };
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
    if out.len() < 3 || signed_area(&out) <= 0.0 || !is_simple_polygon(&out) {
        return None;
    }
    if delta_mm < 0.0 {
        // Inward offset collapsed if sign flipped or area shrank to tiny sliver
        let area = signed_area(&out);
        if area <= 0.2 || area >= signed_area(&ccw) - EPS {
            return None;
        }
        // Verify bounding box didn't invert wildly
        let (b_min, b_max) = bbox_2d(&out);
        if (b_max[0] - b_min[0]) <= 0.2 || (b_max[1] - b_min[1]) <= 0.2 {
            return None;
        }
        // Reject any inward vertex or edge midpoint that lies outside the source
        // boundary or closer than the requested inset radius (e.g. clamped acute corners).
        let min_clearance = delta_mm.abs() - 1e-3;
        for i in 0..out.len() {
            let a = out[i];
            let b = out[(i + 1) % out.len()];
            let mid = [(a[0] + b[0]) * 0.5, (a[1] + b[1]) * 0.5];
            for sample in [a, mid] {
                if !point_in_ring(sample, &ccw) {
                    return None;
                }
                for j in 0..ccw.len() {
                    if point_segment_distance_2d(sample, ccw[j], ccw[(j + 1) % ccw.len()])
                        < min_clearance
                    {
                        return None;
                    }
                }
            }
        }
    }
    Some(out)
}

/// Intersect a horizontal scanline y = scan_y with polygon edges, returning sorted X pairs.
#[cfg(test)]
mod audit_tests {
    use super::*;

    #[test]
    fn mirrored_discs_fit_but_missing_arc_and_micro_edges_are_distinguished() {
        let disc: Vec<_> = (0..32)
            .map(|i| {
                let a = -std::f64::consts::TAU * i as f64 / 32.;
                [50. * a.cos(), 50. * a.sin()]
            })
            .collect();
        assert!(fit_circle(&disc).is_some());
        assert!(fit_circle(&disc[1..]).is_none());
        let panel = [
            [0., 0.],
            [199.9999, 0.],
            [200., 0.0001],
            [200., 200.],
            [0., 200.],
        ];
        assert_eq!(clean_polygon(&panel).len(), 5);
        assert!(offset_polygon(&panel, -3.).is_some());
    }

    #[test]
    fn tiny_offset_on_an_acute_tip_does_not_switch_to_a_spike() {
        let triangle = [[0., 0.], [100., 0.], [0., 0.15]];
        for radius in [0.005, 0.05, 3.] {
            let (_, hi) = bbox_2d(&offset_polygon(&triangle, radius).unwrap());
            assert!(hi[0] <= 100. + radius + 1e-9);
        }
    }

    #[test]
    fn miter_offset_never_protrudes_beyond_tool_radius() {
        let poly = [[0.0, 0.0], [100.0, 0.0], [0.0, 5.0]];
        let out = offset_polygon(&poly, 3.0).expect("offset harus valid");
        let (lo, hi) = bbox_2d(&out);
        assert!(hi[0] <= 103.001, "miter tembus ke X={}", hi[0]);
        assert!(lo[0] >= -3.001, "miter tembus ke X={}", lo[0]);
    }

    #[test]
    fn inward_acute_offset_never_overcuts_boundary() {
        let acute = [[20.0, 30.0], [120.0, 20.0], [120.0, 40.0]];
        let inset = offset_polygon(&acute, -3.0).expect("segitiga masih cukup lebar untuk R=3");
        for i in 0..inset.len() {
            let a = inset[i];
            let b = inset[(i + 1) % inset.len()];
            let mid = [(a[0] + b[0]) * 0.5, (a[1] + b[1]) * 0.5];
            for sample in [a, mid] {
                assert!(point_in_ring(sample, &acute));
                for j in 0..acute.len() {
                    let d = point_segment_distance_2d(sample, acute[j], acute[(j + 1) % acute.len()]);
                    assert!(d >= 2.999, "inward offset overcut edge by {} mm", 3.0 - d);
                }
            }
        }
        let too_narrow = [[20.0, 30.0], [40.0, 28.0], [40.0, 32.0]];
        assert!(offset_polygon(&too_narrow, -3.0).is_none());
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

    #[test]
    fn simplicity_accepts_concave_and_rejects_bow_tie_and_hourglass() {
        let concave = [[0.0, 0.0], [8.0, 0.0], [8.0, 8.0], [4.0, 4.0], [0.0, 8.0]];
        let bow_tie = [[0.0, 0.0], [8.0, 8.0], [0.0, 8.0], [8.0, 0.0]];
        let hourglass = [
            [0.0, 0.0],
            [8.0, 0.0],
            [3.0, 4.0],
            [8.0, 8.0],
            [0.0, 8.0],
            [5.0, 4.0],
        ];
        assert!(is_simple_polygon(&concave));
        assert!(!is_simple_polygon(&bow_tie));
        assert!(!is_simple_polygon(&hourglass));
    }

    #[test]
    fn fit_circle_rejects_flat_chord_but_accepts_dense_ring() {
        let dense: Vec<[f64; 2]> = (0..32)
            .map(|i| {
                let a = std::f64::consts::TAU * i as f64 / 32.0;
                [10.0 * a.cos(), 10.0 * a.sin()]
            })
            .collect();
        assert!(
            fit_circle(&dense).is_some(),
            "32-segmen lingkaran harus terdeteksi"
        );

        // Half circle closed by one long flat chord: vertices lie on a circle
        // but neither the chord midpoint nor the angular gap test accepts it.
        let d_shape: Vec<[f64; 2]> = (0..17)
            .map(|i| {
                let a = std::f64::consts::PI * i as f64 / 16.0;
                [10.0 * a.cos(), 10.0 * a.sin()]
            })
            .collect();
        assert!(
            fit_circle(&d_shape).is_none(),
            "D / setengah lingkaran tidak boleh jadi CIRCLE"
        );

        // Large 24-segment circle Ø100 mm (sagitta ~0.43 mm > 0.35 mm) must still fit,
        // while a Ø100 mm D-shape must still be rejected.
        let large_24: Vec<[f64; 2]> = (0..24)
            .map(|i| {
                let a = std::f64::consts::TAU * i as f64 / 24.0;
                [50.0 * a.cos(), 50.0 * a.sin()]
            })
            .collect();
        let fit = fit_circle(&large_24).expect("lingkaran 24-segmen Ø100 mm harus terdeteksi");
        assert!((fit.radius_mm - 50.0).abs() < 0.05);

        let large_d: Vec<[f64; 2]> = (0..13)
            .map(|i| {
                let a = std::f64::consts::PI * i as f64 / 12.0;
                [50.0 * a.cos(), 50.0 * a.sin()]
            })
            .collect();
        assert!(
            fit_circle(&large_d).is_none(),
            "bentuk D Ø100 mm tetap harus ditolak"
        );
    }

    #[test]
    fn inward_offset_fails_closed_when_channel_collapses() {
        let c_channel = [
            [0.0, 0.0],
            [30.0, 0.0],
            [30.0, 30.0],
            [0.0, 30.0],
            [0.0, 20.0],
            [20.0, 20.0],
            [20.0, 10.0],
            [0.0, 10.0],
        ];
        assert!(offset_polygon(&c_channel, -6.0).is_none());
    }

    #[test]
    fn dense_simple_ring_stays_within_candidate_budget() {
        let points: Vec<[f64; 2]> = (0..12_000)
            .map(|i| {
                let a = std::f64::consts::TAU * i as f64 / 12_000.0;
                [100.0 * a.cos(), 100.0 * a.sin()]
            })
            .collect();
        assert!(is_simple_polygon(&points));
    }
}

/// Intersect an ascending sequence of rows with the polygon's active edges.
#[cfg(test)]
pub fn raster_x_intervals(poly: &[[f64; 2]], rows: &[f64]) -> Vec<Vec<(f64, f64)>> {
    const EDGE_EPS: f64 = 1e-9;
    if poly.len() < 3 || poly.iter().flatten().any(|v| !v.is_finite()) || !is_simple_polygon(poly) {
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

/// Slice an even-odd fill after removing the open radius-neighbourhood of
/// every edge. Each capsule is a rectangle plus its two circular end caps.
pub fn inset_spans<'a>(
    rings: impl Iterator<Item = &'a [[f64; 2]]>,
    y: f64,
    r: f64,
) -> Vec<(f64, f64)> {
    let mut hits = Vec::new();
    let mut blocked = Vec::new();
    for ring in rings {
        for (&a, &b) in ring.iter().zip(ring.iter().cycle().skip(1)) {
            let dx = b[0] - a[0];
            let dy = b[1] - a[1];
            if (a[1] > y) != (b[1] > y) {
                hits.push(a[0] + dx * (y - a[1]) / dy);
            }
            if y <= a[1].min(b[1]) - r || y >= a[1].max(b[1]) + r {
                continue;
            }
            let len = dx.hypot(dy);
            if len < 1e-10 {
                continue;
            }
            let mut left = f64::INFINITY;
            let mut right = f64::NEG_INFINITY;
            for q in [a, b] {
                let d2 = r * r - (y - q[1]).powi(2);
                if d2 >= 0.0 {
                    left = left.min(q[0] - d2.sqrt());
                    right = right.max(q[0] + d2.sqrt());
                }
            }
            for shift in [-r / len, r / len] {
                let t = (y - a[1] - dx * shift) / dy;
                if (0.0..=1.0).contains(&t) {
                    let x = a[0] + t * dx - dy * shift;
                    left = left.min(x);
                    right = right.max(x);
                }
            }
            if left < right {
                blocked.push((left, right));
            }
        }
    }
    hits.sort_by(f64::total_cmp);
    blocked.sort_by(|a, b| a.0.total_cmp(&b.0));
    let mut spans = Vec::new();
    let mut k = 0;
    for pair in hits.chunks_exact(2) {
        let mut x = pair[0];
        while k < blocked.len() && blocked[k].0 < pair[1] {
            let (a, b) = blocked[k];
            if a > x {
                spans.push((x, a));
            }
            x = x.max(b);
            if b >= pair[1] {
                break;
            }
            k += 1;
        }
        if x < pair[1] {
            spans.push((x, pair[1]));
        }
    }
    spans
}
