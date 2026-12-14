use crate::geom2d::{bbox_2d, dist, ensure_ccw, fit_circle, offset_polygon, signed_area};
use crate::model::{
    MaterialPreset, Ops25dConfig, PlacedPart, PocketFeature, SafetyCheck, SheetPlacement,
    ToolLibraryResult, ToolSpec, ToolpathPass, ToolpathSegment,
};
use std::f64::consts::TAU;

const DEFAULT_IDS: [&str; 17] = [
    "endmill_3",
    "endmill_6",
    "endmill_8",
    "comp_6",
    "comp_8",
    "downcut_6",
    "drill_5",
    "drill_8",
    "forstner_15",
    "forstner_35",
    "ball_6",
    "taper_ball_r1",
    "vbit_90_12",
    "vbit_60_12",
    "surfacing_25",
    "roundover_r3",
    "keyhole_10",
];

pub fn default_tools() -> Vec<ToolSpec> {
    static DEFAULTS: std::sync::LazyLock<Vec<ToolSpec>> = std::sync::LazyLock::new(|| {
        let rows: Vec<serde_json::Value> =
            serde_json::from_str(include_str!("../../../src/sket_cnc/tool_catalog.json"))
                .expect("embedded catalog must be valid JSON");
        DEFAULT_IDS
            .iter()
            .enumerate()
            .map(|(idx, &id)| {
                let mut row = rows
                    .iter()
                    .find(|row| row["id"] == id)
                    .expect("missing factory tool")
                    .clone();
                // Keep strict deserialization for job inputs, strip only catalog metadata.
                let fields = row.as_object_mut().expect("invalid factory tool");
                for key in [
                    "reference",
                    "cam_supported",
                    "number_is_proposal",
                    "settings_status",
                    "specialty",
                ] {
                    fields.remove(key);
                }
                // Preserve factory T1..=T17 slot numbers across G43 H offsets and Ruby defaults.
                fields.insert("number".to_string(), serde_json::json!((idx + 1) as u32));
                serde_json::from_value(row).expect("invalid factory tool fields")
            })
            .collect()
    });
    DEFAULTS.clone()
}

pub fn default_materials() -> Vec<MaterialPreset> {
    vec![
        MaterialPreset {
            id: "softwood".to_string(),
            name: "Kayu Lunak (Pinus / Sengon)".to_string(),
            feed_multiplier: 1.0,
            pass_depth_multiplier: 1.0,
            rpm_multiplier: 1.0,
        },
        MaterialPreset {
            id: "hardwood".to_string(),
            name: "Kayu Keras (Jati / Mahoni / Sungkai)".to_string(),
            feed_multiplier: 0.72,
            pass_depth_multiplier: 0.75,
            rpm_multiplier: 0.95,
        },
        MaterialPreset {
            id: "mdf".to_string(),
            name: "Papan MDF / Tripleks".to_string(),
            feed_multiplier: 1.1,
            pass_depth_multiplier: 1.0,
            rpm_multiplier: 1.0,
        },
        MaterialPreset {
            id: "acrylic".to_string(),
            name: "Akrilik".to_string(),
            feed_multiplier: 0.65,
            pass_depth_multiplier: 0.6,
            rpm_multiplier: 0.6,
        },
        MaterialPreset {
            id: "plywood_hpl".to_string(),
            name: "Plywood / Multiplex + HPL".to_string(),
            feed_multiplier: 0.85,
            pass_depth_multiplier: 0.8,
            // 16000 rpm target on compression/down_cut bits; base bit rpm already 16000.
            rpm_multiplier: 1.0,
        },
    ]
}

pub fn default_library_result() -> ToolLibraryResult {
    ToolLibraryResult {
        tools: default_tools(),
        materials: default_materials(),
    }
}

fn compression_hpl_entry(tool: &ToolSpec, material: &str) -> Option<f64> {
    if material != "plywood_hpl" || tool.tool_type != "compression" {
        return None;
    }
    if let Some(upcut) = tool.upcut_length_mm {
        if upcut.is_finite() && upcut > 0.0 {
            return Some(upcut);
        }
    }
    match tool.id.as_str() {
        "comp_4" => Some(4.0),
        "comp_6" | "comp_6_lr" => Some(5.5),
        "comp_8" => Some(7.0),
        "comp_10" => Some(8.0),
        "comp_12" => Some(9.0),
        _ => None,
    }
}

pub fn drill_tip_height_mm(tool: &ToolSpec) -> f64 {
    if tool.tool_type == "drill" && tool.diameter_mm.is_finite() && tool.diameter_mm > 0.0 {
        (tool.diameter_mm * 0.5) / 59.0_f64.to_radians().tan()
    } else {
        0.0
    }
}

pub fn max_drill_forstner_rpm(tool_type: &str, diameter_mm: f64) -> Option<u32> {
    if !diameter_mm.is_finite() || diameter_mm <= 0.0 {
        return None;
    }
    match tool_type {
        "drill" => {
            // Keep cutting edge surface speed within <= 1.68 m/s and safe small-bit ceiling.
            let vc_limit = (1.68 * 60_000.0) / (std::f64::consts::PI * diameter_mm);
            let dia_limit = if diameter_mm >= 7.5 {
                3800.0
            } else if diameter_mm >= 4.5 {
                4500.0
            } else {
                5500.0
            };
            Some(vc_limit.min(dia_limit).floor().clamp(0.0, 5500.0) as u32)
        }
        "forstner" => {
            // Forstner cutters burn or throw aggressively above Vc ~2.20 m/s.
            let vc_limit = (2.20 * 60_000.0) / (std::f64::consts::PI * diameter_mm);
            Some(vc_limit.floor().clamp(0.0, 2400.0) as u32)
        }
        _ => None,
    }
}

pub fn max_tool_rpm(tool: &ToolSpec) -> u32 {
    max_drill_forstner_rpm(&tool.tool_type, tool.diameter_mm).unwrap_or_else(|| {
        (40.0 * 60_000.0 / (std::f64::consts::PI * tool.diameter_mm))
            .floor()
            .clamp(0.0, 30_000.0) as u32
    })
}

fn chipload(tool: &ToolSpec) -> f64 {
    tool.feed_rate_mm_min / (tool.spindle_rpm as f64 * tool.flutes as f64)
}

pub fn excessive_chipload(tool: &ToolSpec) -> bool {
    chipload(tool) > (0.15 * tool.diameter_mm).clamp(0.35, 1.0)
}

pub fn check_chipload(tool: &ToolSpec, safety: &mut Vec<SafetyCheck>) {
    let load = chipload(tool);
    let (level, code) = if excessive_chipload(tool) {
        ("error", "unsafe_tool_cut_parameters")
    } else if load < 0.015 {
        ("warning", "low_chipload")
    } else {
        return;
    };
    safety.push(SafetyCheck {
        level: level.into(),
        code: code.into(),
        message: format!(
            "{}: beban efektif {load:.5} mm/gigi. Periksa laju makan dan RPM.",
            tool.name
        ),
        part_id: None,
    });
}

fn valid_cutting_tool(tool: &ToolSpec) -> bool {
    tool.diameter_mm.is_finite()
        && tool.diameter_mm > 0.0
        && tool.flute_length_mm.is_finite()
        && tool.flute_length_mm > 0.0
        && tool.pass_depth_mm.is_finite()
        && tool.pass_depth_mm > 0.0
        && tool.feed_rate_mm_min.is_finite()
        && tool.feed_rate_mm_min > 0.0
        && tool.plunge_rate_mm_min.is_finite()
        && tool.plunge_rate_mm_min > 0.0
        && tool.spindle_rpm > 0
}

fn point_in_polygon(point: [f64; 2], polygon: &[[f64; 2]]) -> bool {
    if polygon.len() < 3 || polygon.iter().flatten().any(|v| !v.is_finite()) {
        return false;
    }
    let mut inside = false;
    for i in 0..polygon.len() {
        let a = polygon[i];
        let b = polygon[(i + 1) % polygon.len()];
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

fn point_segment_distance(point: [f64; 2], a: [f64; 2], b: [f64; 2]) -> f64 {
    let dx = b[0] - a[0];
    let dy = b[1] - a[1];
    let len_sq = dx * dx + dy * dy;
    if len_sq <= 1e-12 {
        return dist(point, a);
    }
    let t = (((point[0] - a[0]) * dx + (point[1] - a[1]) * dy) / len_sq).clamp(0.0, 1.0);
    dist(point, [a[0] + t * dx, a[1] + t * dy])
}

fn cutter_fits_at(point: [f64; 2], diameter: f64, polygon: &[[f64; 2]]) -> bool {
    point_in_polygon(point, polygon)
        && (0..polygon.len()).all(|i| {
            point_segment_distance(point, polygon[i], polygon[(i + 1) % polygon.len()]) + 1e-6
                >= diameter * 0.5
        })
}

pub fn effective_tool(tools: &[ToolSpec], tool_id: &str, material_id: &str) -> ToolSpec {
    let base = tools
        .iter()
        .find(|t| t.id == tool_id)
        .or_else(|| tools.first())
        .cloned()
        .unwrap_or_else(|| default_tools().remove(1));
    let mats = default_materials();
    let mat = mats
        .iter()
        .find(|m| m.id == material_id)
        .unwrap_or(&mats[0]);
    let mut pass_depth_mm = base.pass_depth_mm * mat.pass_depth_multiplier;
    if let Some(entry) = compression_hpl_entry(&base, material_id) {
        // On HPL, keep the first pass deep enough to clear the up-cut zone,
        // without ever exceeding the user's configured pass_depth_mm limit.
        if base.pass_depth_mm + 1e-6 >= entry {
            pass_depth_mm = pass_depth_mm.max(entry).min(base.pass_depth_mm);
        }
    }
    // Enforce type + diameter RPM ceiling regardless of tool ID.
    let ceiling = max_tool_rpm(&base);
    let spindle_rpm = if base.spindle_rpm == 0 || ceiling < 1000 {
        base.spindle_rpm.min(ceiling)
    } else {
        ((base.spindle_rpm.min(ceiling) as f64) * mat.rpm_multiplier)
            .round()
            .clamp(1000.0, ceiling as f64) as u32
    };
    ToolSpec {
        pass_depth_mm,
        feed_rate_mm_min: (base.feed_rate_mm_min * mat.feed_multiplier)
            .clamp(1.0, crate::model::MAX_CUT_FEED_MM_MIN),
        plunge_rate_mm_min: (base.plunge_rate_mm_min * mat.feed_multiplier)
            .clamp(1.0, crate::model::MAX_PLUNGE_FEED_MM_MIN),
        spindle_rpm,
        ..base
    }
}

pub fn z_passes(total_depth: f64, pass_depth: f64) -> Vec<f64> {
    // Cap the pass count: an unbounded depth/step ratio used to allocate an
    // arbitrarily large segment list (OOM on malformed payloads).
    if !total_depth.is_finite()
        || total_depth <= 0.0
        || !pass_depth.is_finite()
        || pass_depth <= 0.0
    {
        return Vec::new();
    }
    let depth = total_depth;
    let step = pass_depth;
    let raw_count = (depth / step).ceil();
    if !raw_count.is_finite() || raw_count > 4096.0 {
        return Vec::new();
    }
    let count = (raw_count.max(1.0) as usize).clamp(1, 4096);
    (1..=count)
        .map(|i| {
            if i == count {
                -depth
            } else {
                -(step * i as f64).min(depth)
            }
        })
        .collect()
}

fn ray_hits_other_edge(
    origin: [f64; 2],
    dir: [f64; 2],
    poly: &[[f64; 2]],
    skip_edge: usize,
) -> bool {
    let n = poly.len();
    for j in 0..n {
        if j == skip_edge {
            continue;
        }
        let a = poly[j];
        let b = poly[(j + 1) % n];
        let ex = b[0] - a[0];
        let ey = b[1] - a[1];
        let det = dir[0] * (-ey) - dir[1] * (-ex);
        if det.abs() <= 1e-10 {
            continue;
        }
        let rx = a[0] - origin[0];
        let ry = a[1] - origin[1];
        let t = (rx * (-ey) - ry * (-ex)) / det;
        let u = (dir[0] * ry - dir[1] * rx) / det;
        if t > 1e-4 && (-1e-6..=1.000001).contains(&u) {
            return true;
        }
    }
    false
}

fn tab_pocket_penalty(
    l: [f64; 2],
    h: [f64; 2],
    tool_radius: f64,
    stock_thickness_mm: f64,
    tab_h: f64,
    pockets: &[PocketFeature],
    side: &str,
) -> Option<u8> {
    if pockets.is_empty() {
        return Some(0);
    }
    let margin = tool_radius + 0.5;
    let mut touches_any = false;
    for k in 0..=4 {
        let t = k as f64 / 4.0;
        let pt = [l[0] + t * (h[0] - l[0]), l[1] + t * (h[1] - l[1])];
        let mut top_removed = 0.0f64;
        let mut bot_removed = 0.0f64;
        for pk in pockets {
            if pk.points.len() < 3 {
                continue;
            }
            let near_pk = point_in_polygon(pt, &pk.points)
                || (0..pk.points.len()).any(|idx| {
                    point_segment_distance(
                        pt,
                        pk.points[idx],
                        pk.points[(idx + 1) % pk.points.len()],
                    ) <= margin
                });
            if near_pk {
                touches_any = true;
                if pk.side == "bottom" {
                    bot_removed = bot_removed.max(pk.depth_mm);
                } else {
                    top_removed = top_removed.max(pk.depth_mm);
                }
            }
        }
        // A bottom-side tab is severed by top-side pockets and needs stock
        // below it; swap the removal depths before applying the same checks.
        if side == "bottom" {
            std::mem::swap(&mut top_removed, &mut bot_removed);
        }
        if bot_removed > 0.05 {
            return None;
        }
        if stock_thickness_mm - top_removed < tab_h - 1e-6 {
            return None;
        }
    }
    Some(if touches_any { 1 } else { 0 })
}

pub fn build_profile_segments(
    closed_poly: &[[f64; 2]],
    total_depth: f64,
    tool: &ToolSpec,
    safe_z: f64,
    ramp_len: f64,
    tab_count: usize,
    tab_width: f64,
    tab_height: f64,
    overcut_mm: f64,
) -> Vec<ToolpathSegment> {
    build_profile_segments_with_pockets(
        closed_poly,
        total_depth,
        total_depth,
        tool,
        safe_z,
        ramp_len,
        tab_count,
        tab_width,
        tab_height,
        overcut_mm,
        &[],
        "top",
    )
}

#[allow(clippy::too_many_arguments)]
pub fn build_profile_segments_with_pockets(
    closed_poly: &[[f64; 2]],
    total_depth: f64,
    stock_thickness_mm: f64,
    tool: &ToolSpec,
    safe_z: f64,
    ramp_len: f64,
    tab_count: usize,
    tab_width: f64,
    tab_height: f64,
    overcut_mm: f64,
    pockets: &[PocketFeature],
    side: &str,
) -> Vec<ToolpathSegment> {
    if closed_poly.len() < 3
        || !valid_cutting_tool(tool)
        || !safe_z.is_finite()
        || !overcut_mm.is_finite()
        || (tab_count > 0
            && (!tab_width.is_finite()
                || tab_width <= 0.5
                || !tab_height.is_finite()
                || tab_height <= 0.0))
    {
        return Vec::new();
    }
    let passes = z_passes(total_depth, tool.pass_depth_mm);
    if passes.is_empty() {
        return Vec::new();
    }
    let mut segs = Vec::new();

    let n = closed_poly.len();
    let mut edge_lens = Vec::with_capacity(n);
    let mut edge_start_s = Vec::with_capacity(n);
    let mut perim = 0.0;
    for i in 0..n {
        let l = dist(closed_poly[i], closed_poly[(i + 1) % n]);
        if !l.is_finite() {
            return Vec::new();
        }
        edge_start_s.push(perim);
        edge_lens.push(l);
        perim += l;
    }
    if !perim.is_finite() || perim <= 1e-3 {
        return Vec::new();
    }
    let mut rotated = Vec::new();
    let closed_poly = if ramp_len > 1.0 {
        let longest = edge_lens.iter().enumerate().fold(0, |best, (i, &length)| {
            if length > edge_lens[best] + 1e-6 {
                i
            } else {
                best
            }
        });
        rotated.extend_from_slice(&closed_poly[longest..]);
        rotated.extend_from_slice(&closed_poly[..longest]);
        edge_lens.rotate_left(longest);
        let mut s = 0.0;
        for (start, length) in edge_start_s.iter_mut().zip(&edge_lens) {
            *start = s;
            s += length;
        }
        &rotated
    } else {
        closed_poly
    };

    // The cutter centre must skirt the tab by its radius on each side: the
    // material left standing is tab_width wide, not tab_width + tool diameter.
    let gap = if tab_width.is_finite() && tab_width > 0.5 {
        tab_width + tool.diameter_mm.max(0.0)
    } else {
        0.0
    };
    let depth = total_depth.max(0.0);
    let overcut = overcut_mm.max(0.0).min(depth);
    let stock_depth = (depth - overcut).max(0.0);
    let tab_h = tab_height.max(0.0).min(stock_depth);
    // Clamp against overcut: tab height is measured from the stock underside,
    // not from the deepest (overcut) toolpath Z.
    let tab_z = (-(stock_depth) + tab_h).min(0.0).max(-depth);
    let tabs_on = tab_count > 0 && gap > 0.0 && tab_h > 0.05 && perim > gap * 2.0;

    let tab_intervals: Vec<(f64, f64)> = if tabs_on {
        let count = tab_count
            .min(512)
            .min(((0.45 * perim / gap).floor().max(1.0)) as usize);
        let step = perim / (count as f64);
        // Prefer straight edges. If all are too short, accept continuous
        // gentle arcs with the same pocket and opposing-wall clearances.
        let guard = tool.diameter_mm * 0.5;
        let opposite_guard = tool.diameter_mm + 0.5;
        let area_sign = if signed_area(closed_poly) >= 0.0 {
            1.0
        } else {
            -1.0
        };
        let gentle = |i: usize| {
            let a = closed_poly[(i + n - 1) % n];
            let b = closed_poly[i];
            let c = closed_poly[(i + 1) % n];
            ((b[0] - a[0]) * (c[0] - b[0]) + (b[1] - a[1]) * (c[1] - b[1]))
                > 0.94 * edge_lens[(i + n - 1) % n] * edge_lens[i]
        };
        let mut raw: Vec<(f64, f64)> = Vec::new();
        if n.saturating_mul(count) > 1_000_000 {
            return Vec::new();
        }
        let needs_arc = edge_lens.iter().all(|&l| l < gap + 2.0 * guard);
        let mut arc_checks = 0usize;
        for k in 0..count {
            let target = (k as f64 + 0.5) * step;
            if needs_arc {
                // Use arc length along the original edges, never a chord through the part.
                let mut best = None;
                for shift in [0., -0.1, 0.1, -0.2, 0.2] {
                    let c = target + step * shift;
                    let (lo, hi) = (c - gap * 0.5, c + gap * 0.5);
                    if lo < guard
                        || hi > perim - guard
                        || raw.iter().any(|&(_, end)| end + guard > lo)
                        || edge_start_s
                            .iter()
                            .enumerate()
                            .any(|(j, &s)| s > lo - guard && s < hi + guard && !gentle(j))
                    {
                        continue;
                    }
                    let mut penalty = 0;
                    let mut safe = true;
                    for i in 0..n {
                        let start = edge_start_s[i];
                        let len = edge_lens[i];
                        if start >= hi || start + len <= lo || len <= 1e-9 {
                            continue;
                        }
                        let a = closed_poly[i];
                        let b = closed_poly[(i + 1) % n];
                        let at = |s: f64| {
                            let t = ((s - start) / len).clamp(0., 1.);
                            [a[0] + t * (b[0] - a[0]), a[1] + t * (b[1] - a[1])]
                        };
                        let (l, h) = (at(lo), at(hi));
                        let Some(pen) = tab_pocket_penalty(
                            l,
                            h,
                            guard,
                            stock_thickness_mm,
                            tab_h,
                            pockets,
                            side,
                        ) else {
                            safe = false;
                            break;
                        };
                        penalty = penalty.max(pen);
                        arc_checks = arc_checks.saturating_add(n);
                        if arc_checks > 12_000_000 {
                            return Vec::new();
                        }
                        for j in 0..n {
                            // Ignore only the contiguous, gently turning neighbourhood.
                            if edge_start_s[j] < hi + guard
                                && edge_start_s[j] + edge_lens[j] > lo - guard
                            {
                                continue;
                            }
                            let u = closed_poly[j];
                            let v = closed_poly[(j + 1) % n];
                            let ahead = |q: [f64; 2]| {
                                area_sign
                                    * ((q[0] - a[0]) * (b[1] - a[1])
                                        - (q[1] - a[1]) * (b[0] - a[0]))
                                    > 1e-4 * len
                            };
                            let req = if ahead(u) || ahead(v) {
                                opposite_guard
                            } else {
                                guard
                            };
                            if point_segment_distance(u, l, h)
                                .min(point_segment_distance(v, l, h))
                                .min(point_segment_distance(l, u, v))
                                .min(point_segment_distance(h, u, v))
                                < req - 1e-7
                            {
                                safe = false;
                                break;
                            }
                        }
                        if !safe {
                            break;
                        }
                    }
                    if safe && (best.is_none() || penalty == 0) {
                        best = Some((lo, hi));
                        if penalty == 0 {
                            break;
                        }
                    }
                }
                let Some(interval) = best else {
                    return Vec::new();
                };
                raw.push(interval);
                continue;
            }
            let mut candidates: Vec<(u8, usize, f64)> = Vec::new();
            for (i, &length) in edge_lens.iter().enumerate() {
                let lo = edge_start_s[i]
                    + (if length < gap + 2. * guard && gentle(i) {
                        0.01
                    } else {
                        guard
                    })
                    + gap * 0.5;
                let hi = edge_start_s[i] + length
                    - (if length < gap + 2. * guard && gentle((i + 1) % n) {
                        0.01
                    } else {
                        guard
                    })
                    - gap * 0.5;
                if hi < lo {
                    continue;
                }
                let a = closed_poly[i];
                let b = closed_poly[(i + 1) % n];
                let out_i = [
                    (b[1] - a[1]) / length * area_sign,
                    -(b[0] - a[0]) / length * area_sign,
                ];
                let along = |s: f64| {
                    let t = (s - edge_start_s[i]) / length;
                    [a[0] + t * (b[0] - a[0]), a[1] + t * (b[1] - a[1])]
                };
                for c in [target.clamp(lo, hi), (lo + hi) * 0.5, lo, hi] {
                    if !raw.iter().all(|(ra, rb)| {
                        c + gap * 0.5 + guard <= *ra || c - gap * 0.5 - guard >= *rb
                    }) {
                        continue;
                    }
                    let l = along(c - gap * 0.5);
                    let h = along(c + gap * 0.5);
                    let Some(pocket_pen) =
                        tab_pocket_penalty(l, h, guard, stock_thickness_mm, tab_h, pockets, side)
                    else {
                        continue;
                    };
                    let mid = [(l[0] + h[0]) * 0.5, (l[1] + h[1]) * 0.5];
                    let in_concavity = ray_hits_other_edge(mid, out_i, closed_poly, i)
                        || ray_hits_other_edge(l, out_i, closed_poly, i)
                        || ray_hits_other_edge(h, out_i, closed_poly, i);
                    let penalty = pocket_pen + if in_concavity { 2 } else { 0 };
                    candidates.push((penalty, i, c));
                }
            }
            candidates.sort_by(|a, b| {
                a.0.cmp(&b.0)
                    .then_with(|| (a.2 - target).abs().total_cmp(&(b.2 - target).abs()))
            });
            let Some((_, _, c)) = candidates.into_iter().take(64).find(|&(_, i, c)| {
                let a = closed_poly[i];
                let b = closed_poly[(i + 1) % n];
                let len_i = edge_lens[i];
                let out_i = [
                    (b[1] - a[1]) / len_i * area_sign,
                    -(b[0] - a[0]) / len_i * area_sign,
                ];
                let along = |s: f64| {
                    let t = (s - edge_start_s[i]) / len_i;
                    [a[0] + t * (b[0] - a[0]), a[1] + t * (b[1] - a[1])]
                };
                let l = along(c - gap * 0.5);
                let h = along(c + gap * 0.5);
                (0..n).all(|j| {
                    if j == i
                        || (j == (i + n - 1) % n && gentle(i))
                        || (j == (i + 1) % n && gentle(j))
                    {
                        return true;
                    }
                    // A fillet can span several tiny edges. Exclude only the
                    // continuous gentle neighbourhood of the same bridge.
                    for shift in [-perim, 0., perim] {
                        let start = edge_start_s[j] + shift;
                        let end = start + edge_lens[j];
                        if start >= c
                            && start - c - gap * 0.5 < guard * 1.2
                            && gentle((i + 1) % n)
                            && gentle(j)
                        {
                            return true;
                        }
                        if end <= c
                            && c - gap * 0.5 - end < guard * 1.2
                            && gentle(i)
                            && gentle((j + 1) % n)
                        {
                            return true;
                        }
                    }
                    let u = closed_poly[j];
                    let v = closed_poly[(j + 1) % n];
                    let in_front = (u[0] - l[0]) * out_i[0] + (u[1] - l[1]) * out_i[1] > 1e-4
                        || (v[0] - l[0]) * out_i[0] + (v[1] - l[1]) * out_i[1] > 1e-4;
                    let req = if in_front { opposite_guard } else { guard };
                    point_segment_distance(u, l, h)
                        .min(point_segment_distance(v, l, h))
                        .min(point_segment_distance(l, u, v))
                        .min(point_segment_distance(h, u, v))
                        >= req - 1e-7
                })
            }) else {
                return Vec::new();
            };
            raw.push((c - gap * 0.5, c + gap * 0.5));
        }
        raw.sort_by(|a, b| a.0.total_cmp(&b.0));
        raw
    } else {
        Vec::new()
    };
    if tab_count > 0 && (tab_intervals.len() < tab_count.min(512) || !tabs_on) {
        return Vec::new();
    }

    if (n + tab_count * 4 + 5).saturating_mul(passes.len()) > 250_000 {
        return Vec::new();
    }
    let start = closed_poly[0];
    segs.push(ToolpathSegment {
        from: [start[0], start[1], safe_z],
        to: [start[0], start[1], safe_z.min(1.5)],
        move_kind: "rapid".to_string(),
        feed_mm_min: 3000.0,
    });

    let mut prev_z: f64 = safe_z.min(1.5);
    let mut end_xy = start;
    for (pass_index, &z_target) in passes.iter().enumerate() {
        // Any pass deeper than the tab height must keep the bridges standing;
        // cutting them on the penultimate pass leaves the part loose.
        let intervals: &[(f64, f64)] = if z_target < tab_z - 1e-6 {
            tab_intervals.as_slice()
        } else {
            &[]
        };

        let mut cur_pt = start;
        let mut s_cursor = 0.0;
        let dz = (prev_z - z_target).max(0.0);
        let needed = (dz / 9.9_f64.to_radians().tan()).max(ramp_len);
        let uninterrupted = intervals.first().map_or(perim, |&(entry, _)| entry);
        let ramp_start = segs.len();
        let ramp_exit = if ramp_len > 1.0 && needed <= uninterrupted {
            let feed_cap = tool.plunge_rate_mm_min / dz.atan2(needed).sin().max(1e-3);
            let mut z = prev_z;
            for i in 0..n {
                if edge_start_s[i] >= needed {
                    break;
                }
                let len = edge_lens[i];
                if len <= 1e-9 {
                    continue;
                }
                let next = closed_poly[(i + 1) % n];
                s_cursor = (edge_start_s[i] + len).min(needed);
                let t = ((s_cursor - edge_start_s[i]) / len).clamp(0., 1.);
                let end = [
                    cur_pt[0] + t * (next[0] - cur_pt[0]),
                    cur_pt[1] + t * (next[1] - cur_pt[1]),
                ];
                let end_z = prev_z - dz * (s_cursor / needed);
                segs.push(ToolpathSegment {
                    from: [cur_pt[0], cur_pt[1], z],
                    to: [end[0], end[1], end_z],
                    move_kind: "ramp".into(),
                    feed_mm_min: tool.feed_rate_mm_min.min(feed_cap),
                });
                cur_pt = end;
                z = end_z;
            }
            Some((cur_pt, segs.len()))
        } else {
            segs.push(ToolpathSegment {
                from: [start[0], start[1], prev_z],
                to: [start[0], start[1], z_target],
                move_kind: "plunge".to_string(),
                feed_mm_min: tool.plunge_rate_mm_min,
            });
            None
        };

        // Walk every edge including edge 0. Tab state survives vertices so a
        // tab straddling a corner is not raised/lowered twice at the vertex.
        let mut iv = 0usize;
        let mut in_tab = false;
        for i in 0..n {
            let a = closed_poly[i];
            let b = closed_poly[(i + 1) % n];
            let elen = edge_lens[i];
            if elen <= 1e-5 {
                continue;
            }
            let s0 = edge_start_s[i];
            let s1 = s0 + elen;
            if s1 <= s_cursor {
                continue;
            }
            let walk_from = s0.max(s_cursor);
            let point_at = |s: f64| -> [f64; 2] {
                let f = ((s - s0) / elen).clamp(0.0, 1.0);
                [a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f]
            };

            let mut j = iv;
            while j < intervals.len() {
                let (ts, te) = intervals[j];
                if te <= walk_from + 1e-6 {
                    j += 1;
                    continue;
                }
                if ts >= s1 - 1e-6 {
                    break;
                }
                let enter = ts.max(walk_from);
                if !in_tab {
                    if enter > walk_from + 1e-6 {
                        let p = point_at(enter);
                        segs.push(ToolpathSegment {
                            from: [cur_pt[0], cur_pt[1], z_target],
                            to: [p[0], p[1], z_target],
                            move_kind: "cut".to_string(),
                            feed_mm_min: tool.feed_rate_mm_min,
                        });
                        cur_pt = p;
                    }
                    segs.push(ToolpathSegment {
                        from: [cur_pt[0], cur_pt[1], z_target],
                        to: [cur_pt[0], cur_pt[1], tab_z],
                        move_kind: "tab".to_string(),
                        feed_mm_min: tool.feed_rate_mm_min,
                    });
                    in_tab = true;
                }
                if te <= s1 + 1e-6 {
                    let leave = te.max(walk_from);
                    if leave > enter + 1e-6 {
                        let p = point_at(leave);
                        segs.push(ToolpathSegment {
                            from: [cur_pt[0], cur_pt[1], tab_z],
                            to: [p[0], p[1], tab_z],
                            move_kind: "tab".to_string(),
                            feed_mm_min: tool.feed_rate_mm_min,
                        });
                        cur_pt = p;
                    }
                    segs.push(ToolpathSegment {
                        from: [cur_pt[0], cur_pt[1], tab_z],
                        to: [cur_pt[0], cur_pt[1], z_target],
                        move_kind: "tab".to_string(),
                        feed_mm_min: tool.plunge_rate_mm_min,
                    });
                    in_tab = false;
                    iv = j + 1;
                    j += 1;
                } else {
                    // Tab continues past this vertex: traverse to it at tab Z.
                    if dist(cur_pt, b) > 1e-6 {
                        segs.push(ToolpathSegment {
                            from: [cur_pt[0], cur_pt[1], tab_z],
                            to: [b[0], b[1], tab_z],
                            move_kind: "tab".to_string(),
                            feed_mm_min: tool.feed_rate_mm_min,
                        });
                        cur_pt = b;
                    }
                    break;
                }
            }
            if dist(cur_pt, b) > 1e-6 {
                let z = if in_tab { tab_z } else { z_target };
                segs.push(ToolpathSegment {
                    from: [cur_pt[0], cur_pt[1], z],
                    to: [b[0], b[1], z],
                    move_kind: if in_tab { "tab" } else { "cut" }.to_string(),
                    feed_mm_min: tool.feed_rate_mm_min,
                });
            }
            cur_pt = b;
            s_cursor = s1;
        }
        if let Some((exit, ramp_end)) = ramp_exit {
            // Recut the entire ramp footprint at depth, following each edge.
            for j in ramp_start..ramp_end {
                let (a, b) = (segs[j].from, segs[j].to);
                segs.push(ToolpathSegment {
                    from: [a[0], a[1], z_target],
                    to: [b[0], b[1], z_target],
                    move_kind: "cut".into(),
                    feed_mm_min: tool.feed_rate_mm_min,
                });
            }
            if pass_index + 1 < passes.len() {
                segs.push(ToolpathSegment {
                    from: [exit[0], exit[1], z_target],
                    to: [exit[0], exit[1], safe_z],
                    move_kind: "rapid".to_string(),
                    feed_mm_min: 3000.0,
                });
                segs.push(ToolpathSegment {
                    from: [start[0], start[1], safe_z],
                    to: [start[0], start[1], z_target],
                    move_kind: "plunge".to_string(),
                    feed_mm_min: tool.plunge_rate_mm_min,
                });
            } else {
                end_xy = exit;
            }
        }
        if segs.len() > 250_000 {
            return Vec::new();
        }
        prev_z = z_target;
    }

    segs.push(ToolpathSegment {
        from: [end_xy[0], end_xy[1], prev_z],
        to: [end_xy[0], end_xy[1], safe_z],
        move_kind: "rapid".to_string(),
        feed_mm_min: 3000.0,
    });
    segs
}

pub fn build_pocket_segments(
    poly: &[[f64; 2]],
    depth_mm: f64,
    tool: &ToolSpec,
    strategy: &str,
    safe_z: f64,
) -> Vec<ToolpathSegment> {
    if poly.len() < 3
        || !valid_cutting_tool(tool)
        || !depth_mm.is_finite()
        || depth_mm <= 0.0
        || !safe_z.is_finite()
    {
        return Vec::new();
    }
    let ccw = ensure_ccw(poly);
    let r = tool.diameter_mm * 0.5;
    let step = tool.diameter_mm * (tool.stepover_pct / 100.0).min(0.9);
    if depth_mm > tool.flute_length_mm
        || !(step >= 0.001)
        || !crate::geom2d::is_simple_polygon(&ccw)
    {
        return Vec::new();
    }
    let passes = z_passes(depth_mm, tool.pass_depth_mm);
    if passes.is_empty() {
        return Vec::new();
    }
    let mut segs = Vec::new();
    let wall = offset_polygon(&ccw, -r);
    let raster = || pocket_raster_fallback(&ccw, depth_mm, tool, safe_z, r, step, wall.as_deref());
    // Do not iterate offsets of rounded corners: intermediate topology can
    // split, leaving part of a concave pocket unmachined.
    let convex = ccw.iter().enumerate().all(|(i, a)| {
        let b = ccw[(i + 1) % ccw.len()];
        let c = ccw[(i + 2) % ccw.len()];
        (b[0] - a[0]) * (c[1] - b[1]) >= (b[1] - a[1]) * (c[0] - b[0])
    });
    if strategy == "raster" || !convex {
        return raster();
    }
    let Some(mut current) = wall.clone() else {
        return raster();
    };
    let mut rings = vec![current.clone()];
    let mut total = current.len() + 2;
    loop {
        let (lo, hi) = bbox_2d(&current);
        if (hi[0] - lo[0]).min(hi[1] - lo[1]) <= 2.0 * r {
            break;
        }
        let Some(next) = offset_polygon(&current, -step.min(r)) else {
            return raster();
        };
        total += next.len() + 2;
        if total.saturating_mul(passes.len()) > 250_000
            || rings.len() > 4096
            || signed_area(&next) >= signed_area(&current) - 1e-8
        {
            return raster();
        }
        rings.push(next.clone());
        current = next;
    }
    rings.reverse();

    for &z in &passes {
        for ring in &rings {
            append_closed_loop(&mut segs, ring, z, safe_z, tool);
        }
    }
    segs
}

fn append_closed_loop(
    segs: &mut Vec<ToolpathSegment>,
    poly: &[[f64; 2]],
    z: f64,
    safe_z: f64,
    tool: &ToolSpec,
) {
    if poly.len() < 3 {
        return;
    }
    let start = poly[0];
    segs.push(ToolpathSegment {
        from: [start[0], start[1], safe_z],
        to: [start[0], start[1], z],
        move_kind: "plunge".to_string(),
        feed_mm_min: tool.plunge_rate_mm_min,
    });
    for i in 0..poly.len() {
        let a = poly[i];
        let b = poly[(i + 1) % poly.len()];
        segs.push(ToolpathSegment {
            from: [a[0], a[1], z],
            to: [b[0], b[1], z],
            move_kind: "cut".to_string(),
            feed_mm_min: tool.feed_rate_mm_min,
        });
    }
    segs.push(ToolpathSegment {
        from: [start[0], start[1], z],
        to: [start[0], start[1], safe_z],
        move_kind: "rapid".to_string(),
        feed_mm_min: 3000.0,
    });
}

fn pocket_raster_fallback(
    poly: &[[f64; 2]],
    depth_mm: f64,
    tool: &ToolSpec,
    safe_z: f64,
    radius: f64,
    step: f64,
    wall: Option<&[[f64; 2]]>,
) -> Vec<ToolpathSegment> {
    let (lo, hi) = bbox_2d(poly);
    let vertical = hi[0] - lo[0] < hi[1] - lo[1];
    let points: Vec<_> = poly
        .iter()
        .map(|&[x, y]| if vertical { [y, x] } else { [x, y] })
        .collect();
    let (lo, hi) = bbox_2d(&points);
    let span = hi[1] - lo[1] - 2.0 * radius;
    let rows = (span / step).ceil() as usize;
    if span < -1e-7 || rows > 100_000 || (rows + 1).saturating_mul(points.len()) > 10_000_000 {
        return Vec::new();
    }
    let passes = z_passes(depth_mm, tool.pass_depth_mm);
    let mut paths = Vec::new();
    for row in 0..=rows {
        let y = lo[1] + radius + span * row as f64 / rows.max(1) as f64;
        let point = |x| if vertical { [y, x] } else { [x, y] };
        for (a, b) in
            crate::geom2d::inset_spans(std::iter::once(points.as_slice()), y, radius - 1e-8)
        {
            if b - a > 0.001 {
                paths.push((point(a), point(b)));
            }
        }
        if paths
            .len()
            .saturating_mul(3)
            .saturating_add(wall.map_or(0, |w| w.len() + 2))
            .saturating_mul(passes.len())
            > 250_000
        {
            return Vec::new();
        }
    }
    if paths.is_empty() {
        return Vec::new();
    }
    let mut out = Vec::new();
    for &z in &passes {
        for (i, &(a, b)) in paths.iter().enumerate() {
            let (from, to) = if i % 2 == 0 { (a, b) } else { (b, a) };
            out.push(ToolpathSegment {
                from: [from[0], from[1], safe_z],
                to: [from[0], from[1], z],
                move_kind: "plunge".to_string(),
                feed_mm_min: tool.plunge_rate_mm_min,
            });
            out.push(ToolpathSegment {
                from: [from[0], from[1], z],
                to: [to[0], to[1], z],
                move_kind: "cut".to_string(),
                feed_mm_min: tool.feed_rate_mm_min,
            });
            out.push(ToolpathSegment {
                from: [to[0], to[1], z],
                to: [to[0], to[1], safe_z],
                move_kind: "rapid".to_string(),
                feed_mm_min: 3000.0,
            });
        }
        if let Some(wall) = wall {
            append_closed_loop(&mut out, wall, z, safe_z, tool);
        }
    }
    out
}

/// An open pocket shares one or more edges with the stock boundary. Move those
/// edges outwards so the cutter finishes the corner radius instead of leaving
/// a rounded sliver on the open side. Closed walls stay on the design contour.
#[cfg(test)]
fn extend_open_pocket_edges(poly: &[[f64; 2]], outline: &[[f64; 2]], margin: f64) -> Vec<[f64; 2]> {
    let ccw = ensure_ccw(poly);
    let n = ccw.len();
    if n < 3 || !margin.is_finite() || margin <= 0.0 {
        return ccw;
    }
    extend_open_pocket_edges_with_bounds(&ccw, outline, margin, None)
}

fn extend_open_pocket_edges_bounded(
    poly: &[[f64; 2]],
    outline: &[[f64; 2]],
    desired_margin: f64,
    tool_radius: f64,
    sheet: &SheetPlacement,
    piece_idx: usize,
) -> Vec<[f64; 2]> {
    let ccw = ensure_ccw(poly);
    let n = ccw.len();
    if n < 3 || !desired_margin.is_finite() || desired_margin <= 0.0 {
        return ccw;
    }
    extend_open_pocket_edges_with_bounds(
        &ccw,
        outline,
        desired_margin,
        Some((sheet, piece_idx, tool_radius)),
    )
}

fn extend_open_pocket_edges_with_bounds(
    ccw: &[[f64; 2]],
    outline: &[[f64; 2]],
    desired_margin: f64,
    bounds: Option<(&SheetPlacement, usize, f64)>,
) -> Vec<[f64; 2]> {
    let n = ccw.len();
    let mut shifts = vec![[0.0, 0.0]; n];
    for i in 0..n {
        let a = ccw[i];
        let b = ccw[(i + 1) % n];
        let shared = outline
            .iter()
            .zip(outline.iter().cycle().skip(1))
            .any(|(&u, &v)| {
                point_segment_distance(a, u, v) <= 1e-6 && point_segment_distance(b, u, v) <= 1e-6
            });
        if !shared {
            continue;
        }
        let dx = b[0] - a[0];
        let dy = b[1] - a[1];
        let len = dx.hypot(dy);
        if len <= 1e-9 {
            continue;
        }
        let out_n = [dy / len, -dx / len];
        let t_dir = [dx / len, dy / len];
        let mut edge_margin = desired_margin;
        if let Some((sheet, piece_idx, tool_radius)) = bounds {
            let mut sheet_clear = desired_margin;
            for p in [a, b] {
                if out_n[0] < -1e-6 {
                    sheet_clear = sheet_clear.min((p[0] / -out_n[0]).max(0.0));
                } else if out_n[0] > 1e-6 {
                    sheet_clear = sheet_clear.min(((sheet.width_mm - p[0]) / out_n[0]).max(0.0));
                }
                if out_n[1] < -1e-6 {
                    sheet_clear = sheet_clear.min((p[1] / -out_n[1]).max(0.0));
                } else if out_n[1] > 1e-6 {
                    sheet_clear = sheet_clear.min(((sheet.length_mm - p[1]) / out_n[1]).max(0.0));
                }
            }
            let mut neighbor_clear = desired_margin;
            for (oi, other) in sheet.pieces.iter().enumerate() {
                if oi == piece_idx {
                    // Clip other walls of this concave part to the strip swept
                    // by the shared edge. Adjacent walls meeting only at an
                    // endpoint do not bound the strip.
                    let project = |p: [f64; 2]| {
                        let (x, y) = (p[0] - a[0], p[1] - a[1]);
                        (x * t_dir[0] + y * t_dir[1], x * out_n[0] + y * out_n[1])
                    };
                    for (&u, &v) in outline.iter().zip(outline.iter().cycle().skip(1)) {
                        let (t0, n0) = project(u);
                        let (t1, n1) = project(v);
                        if t0.max(t1) <= 1e-6 || t0.min(t1) >= len - 1e-6 || n0.max(n1) <= 1e-6 {
                            continue;
                        }
                        let (start, end) = if (t1 - t0).abs() < 1e-9 {
                            (n0, n1)
                        } else {
                            let at = |t: f64| n0 + (n1 - n0) * ((t - t0) / (t1 - t0)).clamp(0., 1.);
                            (at(0.), at(len))
                        };
                        if start.max(end) > 1e-6 {
                            neighbor_clear = neighbor_clear.min((start.min(end) - 0.1).max(0.));
                        }
                    }
                    continue;
                }
                let ox0 = other.x_mm;
                let ox1 = other.x_mm + other.width_mm;
                let oy0 = other.y_mm;
                let oy1 = other.y_mm + other.height_mm;
                let mut t_min = f64::INFINITY;
                let mut t_max = f64::NEG_INFINITY;
                let mut n_min = f64::INFINITY;
                let mut n_max = f64::NEG_INFINITY;
                for c in [[ox0, oy0], [ox1, oy0], [ox1, oy1], [ox0, oy1]] {
                    let rx = c[0] - a[0];
                    let ry = c[1] - a[1];
                    let tp = rx * t_dir[0] + ry * t_dir[1];
                    let np = rx * out_n[0] + ry * out_n[1];
                    t_min = t_min.min(tp);
                    t_max = t_max.max(tp);
                    n_min = n_min.min(np);
                    n_max = n_max.max(np);
                }
                if t_max >= -(tool_radius + 0.1) && t_min <= len + tool_radius + 0.1 && n_max > 1e-6
                {
                    neighbor_clear = neighbor_clear.min((n_min - 0.1).max(0.0));
                }
            }
            edge_margin = edge_margin.min(sheet_clear).min(neighbor_clear).max(0.0);
        }
        if edge_margin <= 1e-6 {
            continue;
        }
        let out = [out_n[0] * edge_margin, out_n[1] * edge_margin];
        shifts[i][0] += out[0];
        shifts[i][1] += out[1];
        let j = (i + 1) % n;
        shifts[j][0] += out[0];
        shifts[j][1] += out[1];
    }
    ccw.iter()
        .zip(shifts)
        .map(|(&p, s)| {
            let mut end = [p[0] + s[0], p[1] + s[1]];
            let Some((sheet, piece_idx, _)) = bounds else {
                return end;
            };
            end[0] = end[0].clamp(0., sheet.width_mm);
            end[1] = end[1].clamp(0., sheet.length_mm);
            let len = dist(p, end);
            if len <= 1e-9 {
                return end;
            }
            // Two independently safe normal offsets can sum to a diagonal
            // that crosses another wall. Limit the actual vertex trajectory.
            let dir = [(end[0] - p[0]) / len, (end[1] - p[1]) / len];
            let mut limit = len;
            for (oi, piece) in sheet.pieces.iter().enumerate() {
                if oi != piece_idx {
                    let mut near = 0.0_f64;
                    let mut far = len;
                    for (i, lo, hi) in [
                        (0, piece.x_mm, piece.x_mm + piece.width_mm),
                        (1, piece.y_mm, piece.y_mm + piece.height_mm),
                    ] {
                        if dir[i].abs() < 1e-12 {
                            if p[i] <= lo || p[i] >= hi {
                                far = -1.;
                            }
                        } else {
                            let a = (lo - p[i]) / dir[i];
                            let b = (hi - p[i]) / dir[i];
                            near = near.max(a.min(b));
                            far = far.min(a.max(b));
                        }
                    }
                    if near <= far && far > 1e-8 {
                        limit = limit.min((near - 0.1).max(0.));
                    }
                    continue;
                }
                for (&u, &v) in outline.iter().zip(outline.iter().cycle().skip(1)) {
                    let (dx, dy) = (v[0] - u[0], v[1] - u[1]);
                    let det = dir[0] * dy - dir[1] * dx;
                    if det.abs() <= 1e-10 {
                        continue;
                    }
                    let t = ((u[0] - p[0]) * dy - (u[1] - p[1]) * dx) / det;
                    let k = ((u[0] - p[0]) * dir[1] - (u[1] - p[1]) * dir[0]) / det;
                    if t > 1e-6 && (0.0..=1.0).contains(&k) {
                        limit = limit.min((t - 0.1).max(0.));
                    }
                }
            }
            if limit >= len {
                end
            } else {
                [p[0] + limit * dir[0], p[1] + limit * dir[1]]
            }
        })
        .collect()
}

/// Sample cells that a cutter centre can actually occupy inside the pocket and
/// verify each is swept. A pocket can be geometrically valid yet leave an
/// unreachable island when the tool never traverses part of its interior.
fn pocket_has_unreachable_interior(
    poly: &[[f64; 2]],
    tool: &ToolSpec,
    segs: &[ToolpathSegment],
) -> bool {
    let radius = tool.diameter_mm * 0.5;
    let step = tool.diameter_mm * (tool.stepover_pct / 100.0).min(0.9);
    let reach = (step * 0.5).hypot(radius) + 0.1;
    let (lo, hi) = bbox_2d(poly);
    let width = hi[0] - lo[0];
    let height = hi[1] - lo[1];
    if !width.is_finite() || !height.is_finite() || width <= 0.0 || height <= 0.0 {
        return false;
    }
    let samples = |length: f64| ((length / radius).ceil() as usize).clamp(2, 127) + 1;
    let (nx, ny) = (samples(width), samples(height));
    let inset = radius + 0.1;
    let cut: Vec<[[f64; 2]; 2]> = segs
        .iter()
        .filter(|s| s.move_kind == "cut" && (s.from[2] - s.to[2]).abs() < 1e-9)
        .map(|s| [[s.from[0], s.from[1]], [s.to[0], s.to[1]]])
        .collect();
    if cut.is_empty() {
        return false;
    }
    let missed = |p| {
        cutter_fits_at(p, inset * 2.0, poly)
            && !cut
                .iter()
                .any(|[a, b]| point_segment_distance(p, *a, *b) <= reach)
    };
    // A near-diameter slot has a very thin feasible centre strip. Probe it
    // from the walls as well, irrespective of the grid origin.
    let winding = signed_area(poly).signum();
    for (&a, &b) in poly.iter().zip(poly.iter().cycle().skip(1)) {
        let len = dist(a, b);
        if len < tool.diameter_mm {
            continue;
        }
        let k = winding * inset / len;
        if missed([
            (a[0] + b[0]) * 0.5 - k * (b[1] - a[1]),
            (a[1] + b[1]) * 0.5 + k * (b[0] - a[0]),
        ]) {
            return true;
        }
    }
    for iy in 0..ny {
        let y = lo[1] + height * iy as f64 / (ny - 1) as f64;
        for ix in 0..nx {
            let x = lo[0] + width * ix as f64 / (nx - 1) as f64;
            if missed([x, y]) {
                return true;
            }
        }
    }
    false
}

pub fn build_drill_segments(
    center: [f64; 2],
    hole_dia: f64,
    depth_mm: f64,
    tool: &ToolSpec,
    mode: &str,
    peck_step: f64,
    safe_z: f64,
) -> Vec<ToolpathSegment> {
    if !valid_cutting_tool(tool)
        || !center[0].is_finite()
        || !center[1].is_finite()
        || !hole_dia.is_finite()
        || hole_dia <= 0.0
        || !depth_mm.is_finite()
        || depth_mm <= 0.0
        || !safe_z.is_finite()
    {
        return Vec::new();
    }
    let mut segs = Vec::new();
    let clearance = (hole_dia - tool.diameter_mm) * 0.5;
    if clearance < -0.025 {
        return segs;
    }
    let direct_bore = clearance <= 0.025 && matches!(tool.tool_type.as_str(), "drill" | "forstner");
    let approach = safe_z.min(1.5);
    if direct_bore {
        if depth_mm > tool.flute_length_mm + 1e-6 {
            return segs;
        }
        // Peck drilling
        let peck = peck_step.min(tool.pass_depth_mm).min(tool.flute_length_mm);
        let pecks = z_passes(depth_mm, peck);
        if pecks.is_empty() {
            return segs;
        }
        segs.push(ToolpathSegment {
            from: [center[0], center[1], safe_z],
            to: [center[0], center[1], approach],
            move_kind: "rapid".to_string(),
            feed_mm_min: 3000.0,
        });
        let mut prev_z = approach;
        for &z in &pecks {
            let entry = (prev_z + 0.5).min(approach);
            if entry < approach {
                segs.push(ToolpathSegment {
                    from: [center[0], center[1], approach],
                    to: [center[0], center[1], entry],
                    move_kind: "rapid".into(),
                    feed_mm_min: 3000.0,
                });
            }
            prev_z = z;
            segs.push(ToolpathSegment {
                from: [center[0], center[1], entry],
                to: [center[0], center[1], z],
                move_kind: "plunge".to_string(),
                feed_mm_min: tool.plunge_rate_mm_min,
            });
            segs.push(ToolpathSegment {
                from: [center[0], center[1], z],
                to: [center[0], center[1], approach],
                move_kind: "rapid".to_string(),
                feed_mm_min: 3000.0,
            });
        }
        segs.push(ToolpathSegment {
            from: [center[0], center[1], approach],
            to: [center[0], center[1], safe_z],
            move_kind: "rapid".to_string(),
            feed_mm_min: 3000.0,
        });
    } else if mode == "helical"
        && clearance >= 0.3 - 1e-6
        && matches!(
            tool.tool_type.as_str(),
            "end_mill" | "down_cut" | "compression" | "o_flute"
        )
    {
        if depth_mm > tool.flute_length_mm + 1e-6 {
            return segs;
        }
        // A fixed-radius entry followed by a level clearing spiral and one
        // complete wall lap. Never retract diagonally across the stock.
        let entry = clearance.min(tool.diameter_mm * 0.375);
        let step = tool.diameter_mm * (tool.stepover_pct / 100.0).min(0.75);
        if !step.is_finite() || step <= 0.0 {
            return Vec::new();
        }
        let min_steps = if clearance < 1.0 { 16 } else { 32 };
        let steps =
            ((std::f64::consts::PI / (1.0 - 0.009 / clearance).clamp(-1., 1.).acos()).ceil()
                as usize)
                .clamp(min_steps, 256);
        let turns = ((clearance - entry) / step).ceil() as usize;
        let pitch = (2.0
            * entry
            * (std::f64::consts::PI / steps as f64).sin()
            * steps as f64
            * 9.0_f64.to_radians().tan())
        .min(tool.pass_depth_mm);
        let levels = z_passes(depth_mm, pitch);
        if levels.is_empty()
            || turns
                .saturating_add(3)
                .saturating_mul(steps)
                .saturating_mul(levels.len())
                > 240_000
        {
            return Vec::new();
        }
        let mut prev = [center[0] + entry, center[1], safe_z];
        let mut push = |next: [f64; 3], kind: &str, feed: f64| {
            if prev != next {
                segs.push(ToolpathSegment {
                    from: prev,
                    to: next,
                    move_kind: kind.into(),
                    feed_mm_min: feed,
                });
                prev = next;
            }
        };
        push(
            [center[0] + entry, center[1], 0.],
            "plunge",
            tool.plunge_rate_mm_min,
        );
        let mut start_z = 0.;
        for &target in &levels {
            let length = 2.0 * entry * (std::f64::consts::PI / steps as f64).sin() * steps as f64;
            let dz = start_z - target;
            let ramp_feed = tool
                .feed_rate_mm_min
                .min(tool.plunge_rate_mm_min * length.hypot(dz) / dz);
            // Helical entry ramp first: descend a full turn at the entry
            // radius before any full-depth cut at the target plane.
            for i in 1..=steps {
                let angle = TAU * (i % steps) as f64 / steps as f64;
                let z = start_z - dz * i as f64 / steps as f64;
                push(
                    [
                        center[0] + entry * angle.cos(),
                        center[1] + entry * angle.sin(),
                        z,
                    ],
                    "cut",
                    ramp_feed,
                );
            }
            // A flat full turn at the entry radius leaves a level floor; the
            // expanding spiral alone would leave a cone in the centre.
            if turns >= 1 {
                for i in 1..=steps {
                    let angle = TAU * i as f64 / steps as f64;
                    push(
                        [
                            center[0] + entry * angle.cos(),
                            center[1] + entry * angle.sin(),
                            target,
                        ],
                        "cut",
                        tool.feed_rate_mm_min,
                    );
                }
            }
            for i in (steps + 1)..=(turns + 2) * steps {
                let fraction =
                    (i as f64 / steps as f64 - 1.).clamp(0., turns as f64) / turns.max(1) as f64;
                let radius = entry + (clearance - entry) * fraction;
                let angle = TAU * (i % steps) as f64 / steps as f64;
                push(
                    [
                        center[0] + radius * angle.cos(),
                        center[1] + radius * angle.sin(),
                        target,
                    ],
                    "cut",
                    tool.feed_rate_mm_min,
                );
            }
            push(
                [center[0] + entry, center[1], target],
                "cut",
                tool.feed_rate_mm_min,
            );
            start_z = target;
        }
        push([center[0] + entry, center[1], safe_z], "rapid", 3000.);
    } else {
        // Equal-size endmills cannot make an exact hole without a verified
        // center-cutting plunge capability. Unknown tool classes fail closed.
        return Vec::new();
    }
    segs
}

pub fn generate_25d_for_sheet(
    sheet: &SheetPlacement,
    side: &str,
    tools: &[ToolSpec],
    material: &str,
    ops: &Ops25dConfig,
    cut_outside_profiles: bool,
    safety: &mut Vec<SafetyCheck>,
    review: &mut crate::model::CamReview,
) -> Vec<ToolpathPass> {
    let tool = effective_tool(tools, &ops.profile_tool_id, material);
    let hpl_entry = compression_hpl_entry(&tool, material);
    if !tools.iter().any(|t| t.id == ops.profile_tool_id) {
        safety.push(SafetyCheck {
            level: "error".to_string(),
            code: "profile_tool_missing".to_string(),
            message: format!(
                "Pisau profil '{}' tidak ditemukan; pilih pisau yang tersedia.",
                ops.profile_tool_id
            ),
            part_id: None,
        });
        return Vec::new();
    }
    if !default_materials().iter().any(|m| m.id == material) {
        safety.push(SafetyCheck {
            level: "error".to_string(),
            code: "material_limits_unknown".to_string(),
            message: format!("Batas potong material '{}' belum tersedia; CAM dihentikan agar batas pisau tidak ditebak.", material),
            part_id: None,
        });
        return Vec::new();
    }
    if !valid_cutting_tool(&tool)
        || !matches!(
            tool.tool_type.as_str(),
            "end_mill" | "down_cut" | "compression" | "o_flute"
        )
    {
        safety.push(SafetyCheck {
            level: "error".to_string(),
            code: "profile_tool_unsupported".to_string(),
            message: format!(
                "Pisau {} tidak memiliki kemampuan profil CAM 2.5D yang terverifikasi.",
                tool.name
            ),
            part_id: None,
        });
        return Vec::new();
    }
    if material == "plywood_hpl" && tool.tool_type == "compression" && hpl_entry.is_none() {
        safety.push(SafetyCheck {
            level: "error".to_string(),
            code: "compression_entry_unknown".to_string(),
            message: format!("Kebutuhan masuk kompresi pisau custom '{}' belum diketahui; gunakan pisau compression terverifikasi atau data entry depth dari produsen.", tool.name),
            part_id: None,
        });
        return Vec::new();
    }
    if let Some(entry) = hpl_entry {
        if tool.pass_depth_mm + 1e-6 < entry {
            safety.push(SafetyCheck {
                level: "error".to_string(),
                code: "compression_entry_exceeds_user_limit".to_string(),
                message: format!("Pisau {} perlu entry depth {:.1} mm pada plywood HPL, tetapi batas pass pengguna {:.1} mm. Naikkan batas secara eksplisit atau pilih alat lain.", tool.name, entry, tool.pass_depth_mm),
                part_id: None,
            });
            return Vec::new();
        }
    }
    let ramp_length = if hpl_entry.is_some() {
        0.0
    } else {
        ops.ramp_length_mm
    };
    if tool.pass_depth_mm > (tool.diameter_mm * 1.5).min(tool.flute_length_mm) {
        safety.push(SafetyCheck {
            level: "error".to_string(),
            code: "deep_pass".to_string(),
            message: format!(
                "Kikisan per lapis ({:.1} mm) melebihi 1,5x diameter mata pisau ({:.1} mm).",
                tool.pass_depth_mm, tool.diameter_mm
            ),
            part_id: None,
        });
        return Vec::new();
    }
    check_chipload(&tool, safety);
    if ops.tab_count == 0 {
        safety.push(SafetyCheck {
            level: "warning".to_string(),
            code: "no_tabs".to_string(),
            message: "Potong keliling tanpa jembatan penahan berisiko membuat kepingan kayu terlempar saat putus.".to_string(),
            part_id: None,
        });
    }

    let mut remaining = 250_000usize;
    let mut drill_passes = Vec::new();
    let mut pocket_passes = Vec::new();
    let mut inside_passes = Vec::new();
    let mut outside_passes = Vec::new();

    for (piece_idx, piece) in sheet.pieces.iter().enumerate() {
        let cut_depth = piece.thickness_mm + ops.overcut_mm.max(0.0);
        if !piece.thickness_mm.is_finite()
            || piece.thickness_mm <= 0.0
            || cut_depth > tool.flute_length_mm + 1e-6
        {
            safety.push(SafetyCheck {
                level: "error".to_string(),
                code: "profile_flute_reach_insufficient".to_string(),
                message: format!("Potong {} sedalam {:.1} mm memerlukan flute minimal {:.1} mm; pisau {} hanya {:.1} mm. Pilih alat yang mencapai kedalaman tanpa mengubah limit otomatis.", piece.name, cut_depth, cut_depth, tool.name, tool.flute_length_mm),
                part_id: Some(piece.part_id.clone()),
            });
            continue;
        }
        // 1. Drills on this side
        for (d_idx, dr) in piece.drills.iter().enumerate() {
            if dr.side != side {
                continue;
            }
            // Do not double-count overcut if a legacy job already included it.
            let is_through = dr.depth_mm >= piece.thickness_mm - 1e-6;
            let depth = if is_through {
                cut_depth
            } else {
                dr.depth_mm
            };
            let overcut_allow = ops.overcut_mm.max(0.0);
            let exact_drill = tools
                .iter()
                .find(|t| {
                    matches!(t.tool_type.as_str(), "drill" | "forstner")
                        && (t.diameter_mm - dr.diameter_mm).abs() <= 0.05
                        && depth <= t.flute_length_mm
                        && (!is_through || drill_tip_height_mm(t) <= overcut_allow + 1e-6)
                        && valid_cutting_tool(t)
                })
                .map(|t| effective_tool(tools, &t.id, material));
            if !dr.center[0].is_finite()
                || !dr.center[1].is_finite()
                || !dr.diameter_mm.is_finite()
                || !dr.depth_mm.is_finite()
                || dr.depth_mm <= 0.0
                || !cutter_fits_at(dr.center, dr.diameter_mm, &piece.outline)
            {
                safety.push(SafetyCheck {
                    level: "error".to_string(),
                    code: "drill_outside_part".to_string(),
                    message: format!("Pusat bor Ø{:.1} mm pada {} berada di luar part atau terlalu dekat tepi untuk diameter penuh.", dr.diameter_mm, piece.name),
                    part_id: Some(piece.part_id.clone()),
                });
                continue;
            }
            let clearance_ok = dr.diameter_mm + 1e-6 >= tool.diameter_mm + 0.6;
            let shallow = hpl_entry.is_some_and(|entry| depth < entry);
            let prefer_helix = ops.drill_mode == "helical"
                && clearance_ok
                && !shallow
                && depth <= tool.flute_length_mm;
            let (mut use_tool, drill_mode) = if let Some(exact) =
                exact_drill.as_ref().filter(|_| !prefer_helix)
            {
                (exact, "peck")
            } else if clearance_ok {
                if shallow {
                    safety.push(SafetyCheck {
                        level: "error".into(),
                        code: "compression_entry_too_shallow".into(),
                        message: format!(
                            "Bor heliks pada {} terlalu dangkal untuk zona kompresi.",
                            piece.name
                        ),
                        part_id: Some(piece.part_id.clone()),
                    });
                    continue;
                }
                if ops.drill_mode != "helical" {
                    safety.push(SafetyCheck {
                        level: "warning".to_string(),
                        code: "drill_requires_helix".to_string(),
                        message: format!(
                            "Lubang Ø{:.1} mm pada {} memakai heliks agar sesuai diameter.",
                            dr.diameter_mm, piece.name
                        ),
                        part_id: Some(piece.part_id.clone()),
                    });
                }
                if depth > tool.flute_length_mm {
                    safety.push(SafetyCheck {
                        level: "error".to_string(),
                        code: "drill_flute_too_short".to_string(),
                        message: format!("Lubang Ø{:.1} mm sedalam {:.1} mm membutuhkan pisau heliks dengan flute minimal {:.1} mm; flute {} hanya {:.1} mm.", dr.diameter_mm, depth, depth, tool.name, tool.flute_length_mm),
                        part_id: Some(piece.part_id.clone()),
                    });
                    continue;
                }
                (&tool, "helical")
            } else {
                safety.push(SafetyCheck {
                    level: "error".to_string(),
                    code: "drill_tool_unavailable".to_string(),
                    message: format!(
                        "Tidak ada lintasan aman untuk lubang Ø{:.1} mm sedalam {:.1} mm pada {}. Perlu mata bor tepat Ø{:.1} mm yang keluar berdiameter penuh dalam batas overcut ({:.1} mm) dan flute ≥{:.1} mm, atau endmill heliks lebih kecil.",
                        dr.diameter_mm, depth, piece.name, dr.diameter_mm, overcut_allow, depth
                    ),
                    part_id: Some(piece.part_id.clone()),
                });
                continue;
            };
            let drill_path = |bit: &ToolSpec, mode: &str| {
                build_drill_segments(
                    dr.center,
                    dr.diameter_mm,
                    depth,
                    bit,
                    mode,
                    ops.peck_step_mm,
                    ops.safe_z_mm,
                )
            };
            let mut segs = drill_path(use_tool, drill_mode);
            // A feasible diameter may still exceed the helical segment budget.
            if segs.is_empty() && prefer_helix {
                if let Some(exact) = &exact_drill {
                    use_tool = exact;
                    segs = drill_path(exact, "peck");
                }
            }
            if segs.is_empty() {
                safety.push(SafetyCheck {
                    level: "error".to_string(),
                    code: "drill_path_unavailable".to_string(),
                    message: format!(
                        "Lintasan bor Ø{:.1} mm pada {} melewati batas lintasan.",
                        dr.diameter_mm, piece.name
                    ),
                    part_id: Some(piece.part_id.clone()),
                });
            } else {
                if segs.len() > remaining {
                    safety.push(SafetyCheck {
                        level: "error".into(),
                        code: "job_too_large".into(),
                        message: "Lintasan terlalu besar. Pisahkan menjadi beberapa pekerjaan."
                            .into(),
                        part_id: Some(piece.part_id.clone()),
                    });
                    return Vec::new();
                }
                remaining -= segs.len();
                drill_passes.push(ToolpathPass {
                    id: format!(
                        "drill_s{}_{side}_{}_{}_{}",
                        sheet.sheet_index, piece.part_id, piece.instance_index, d_idx
                    ),
                    sheet_index: sheet.sheet_index,
                    side: side.to_string(),
                    operation: "drill".to_string(),
                    label: format!("Bor {} Ø{:.1}mm", piece.name, dr.diameter_mm),
                    tool_id: use_tool.id.clone(),
                    tool_number: use_tool.number,
                    tool_name: use_tool.name.clone(),
                    spindle_rpm: use_tool.spindle_rpm,
                    segments: segs,
                });
            }
        }

        // 2. Pockets on this side
        for (p_idx, pk) in piece.pockets.iter().enumerate() {
            if pk.side != side {
                continue;
            }
            if !matches!(
                pk.kind.as_str(),
                "" | "pocket" | "open" | "closed" | "slot" | "dado" | "rabbet" | "groove"
            ) {
                safety.push(SafetyCheck {
                    level: "error".into(),
                    code: "unsupported_pocket".into(),
                    message: format!("Jenis kantong pada {} tidak didukung.", piece.name),
                    part_id: Some(piece.part_id.clone()),
                });
                continue;
            }
            let pk_depth = pk.depth_mm.min(piece.thickness_mm);
            if hpl_entry.is_some_and(|entry| pk_depth < entry) {
                safety.push(SafetyCheck {
                    level: "error".to_string(),
                    code: "compression_entry_too_shallow".to_string(),
                    message: format!(
                        "Pilih mata pisau lain untuk kantong {} pada {}: kedalaman {:.1} mm lebih dangkal dari zona kompresi.",
                        p_idx + 1,
                        piece.name,
                        pk_depth
                    ),
                    part_id: Some(piece.part_id.clone()),
                });
                continue;
            }
            let pk_points = if matches!(pk.kind.as_str(), "rabbet" | "open" | "slot") {
                extend_open_pocket_edges_bounded(
                    &pk.points,
                    &piece.outline,
                    tool.diameter_mm * 0.5 + 0.5,
                    tool.diameter_mm * 0.5,
                    sheet,
                    piece_idx,
                )
            } else {
                pk.points.clone()
            };
            let segs = build_pocket_segments(
                &pk_points,
                pk_depth,
                &tool,
                &ops.pocket_strategy,
                ops.safe_z_mm,
            );
            if !segs.is_empty() && pocket_has_unreachable_interior(&pk_points, &tool, &segs) {
                safety.push(SafetyCheck {
                    level: "error".into(),
                    code: "pocket_partial_unreachable".into(),
                    message: format!(
                        "Kantong {} pada {} memiliki area dalam yang tidak dapat dijangkau pisau Ø{:.1} mm. Pisau lebih kecil diperlukan.",
                        p_idx + 1,
                        piece.name,
                        tool.diameter_mm
                    ),
                    part_id: Some(piece.part_id.clone()),
                });
                continue;
            }
            if !segs.is_empty() {
                if segs.len() > remaining {
                    safety.push(SafetyCheck {
                        level: "error".into(),
                        code: "job_too_large".into(),
                        message: "Lintasan terlalu besar. Pisahkan menjadi beberapa pekerjaan."
                            .into(),
                        part_id: Some(piece.part_id.clone()),
                    });
                    return Vec::new();
                }
                remaining -= segs.len();
                pocket_passes.push(ToolpathPass {
                    id: format!(
                        "pocket_s{}_{side}_{}_{}_{}",
                        sheet.sheet_index, piece.part_id, piece.instance_index, p_idx
                    ),
                    sheet_index: sheet.sheet_index,
                    side: side.to_string(),
                    operation: "pocket".to_string(),
                    label: format!("Keruk Kantong {} ({:.1}mm)", piece.name, pk.depth_mm),
                    tool_id: tool.id.clone(),
                    tool_number: tool.number,
                    tool_name: tool.name.clone(),
                    spindle_rpm: tool.spindle_rpm,
                    segments: segs,
                });
            } else {
                // Verify actual paths for shortlisted tools. Never recommend
                // a short flute for a tool that must also release this panel.
                let mut options: Vec<_> = tools
                    .iter()
                    .filter(|t| {
                        t.diameter_mm < tool.diameter_mm
                            && t.flute_length_mm >= cut_depth
                            && matches!(t.tool_type.as_str(), "end_mill" | "down_cut" | "o_flute")
                    })
                    .collect();
                options.sort_by(|a, b| b.diameter_mm.total_cmp(&a.diameter_mm));
                let option = options.into_iter().take(5).find(|t| {
                    let test = effective_tool(tools, &t.id, material);
                    !build_pocket_segments(
                        &pk_points,
                        pk.depth_mm,
                        &test,
                        &ops.pocket_strategy,
                        ops.safe_z_mm,
                    )
                    .is_empty()
                        && (!cut_outside_profiles
                            || offset_polygon(
                                &piece.outline,
                                match ops.profile_cut_side.as_str() {
                                    "outside" => test.diameter_mm / 2.,
                                    "inside" => -test.diameter_mm / 2.,
                                    _ => 0.,
                                },
                            )
                            .is_some())
                });
                let hint=option.map_or_else(
                    ||format!("Periksa geometri dan pilih pisau yang muat dengan flute minimal {cut_depth:.2} mm."),
                    |t|format!("Kandidat untuk kantong ini T{} ({}). Hitung ulang untuk memeriksa seluruh papan.",t.number,t.name));
                safety.push(SafetyCheck {
                    level: "error".into(),
                    code: "pocket_path_unavailable".into(),
                    message: format!(
                        "Kantong {} pada {} tidak dapat dibuat. {}",
                        p_idx + 1,
                        piece.name,
                        hint
                    ),
                    part_id: Some(piece.part_id.clone()),
                });
            }
        }

        // Drill through-holes once, before flipping the intact sheet.
        if side == "top" {
            for (h_idx, hole) in piece.through_holes.iter().enumerate() {
                if hpl_entry.is_some_and(|entry| cut_depth < entry) {
                    safety.push(SafetyCheck {
                        level: "error".to_string(),
                        code: "compression_entry_too_shallow".to_string(),
                        message: format!(
                            "Pilih mata pisau lain untuk lubang tembus pada {}: papan terlalu tipis untuk zona kompresi.",
                            piece.name
                        ),
                        part_id: Some(piece.part_id.clone()),
                    });
                    continue;
                }
                if let Some(c) = fit_circle(hole) {
                    if c.radius_mm * 2.0 < tool.diameter_mm {
                        review
                            .blocked_holes
                            .entry(piece.part_id.clone())
                            .or_default()
                            .insert(h_idx + 1);
                        safety.push(SafetyCheck {
                            level: "error".to_string(),
                            code: "hole_smaller_than_bit".to_string(),
                            message: format!(
                                "Lubang tembus Ø{:.1} mm pada {} lebih kecil dari mata pisau {:.1} mm.",
                                c.radius_mm * 2.0,
                                piece.name,
                                tool.diameter_mm
                            ),
                            part_id: Some(piece.part_id.clone()),
                        });
                        continue;
                    }
                }
                let path_poly = offset_polygon(hole, -(tool.diameter_mm * 0.5));
                if let Some(p_poly) = path_poly {
                    let segs = build_profile_segments(
                        &p_poly,
                        cut_depth,
                        &tool,
                        ops.safe_z_mm,
                        ramp_length,
                        0,
                        0.0,
                        0.0,
                        ops.overcut_mm,
                    );
                    if !segs.is_empty() {
                        if segs.len() > remaining {
                            safety.push(SafetyCheck {
                                level: "error".into(),
                                code: "job_too_large".into(),
                                message:
                                    "Lintasan terlalu besar. Pisahkan menjadi beberapa pekerjaan."
                                        .into(),
                                part_id: Some(piece.part_id.clone()),
                            });
                            return Vec::new();
                        }
                        remaining -= segs.len();
                        inside_passes.push(ToolpathPass {
                            id: format!(
                                "inside_s{}_{}_{}_{}",
                                sheet.sheet_index, piece.part_id, piece.instance_index, h_idx
                            ),
                            sheet_index: sheet.sheet_index,
                            side: side.to_string(),
                            operation: "profile_inside".to_string(),
                            label: format!("Lubang Dalam {}", piece.name),
                            tool_id: tool.id.clone(),
                            tool_number: tool.number,
                            tool_name: tool.name.clone(),
                            spindle_rpm: tool.spindle_rpm,
                            segments: segs,
                        });
                    } else {
                        safety.push(SafetyCheck {
                            level: "error".into(),
                            code: "hole_path_unavailable".into(),
                            message: format!(
                                "Lintasan lubang tembus {} tidak dapat dibuat.",
                                piece.name
                            ),
                            part_id: Some(piece.part_id.clone()),
                        });
                    }
                } else {
                    review
                        .blocked_holes
                        .entry(piece.part_id.clone())
                        .or_default()
                        .insert(h_idx + 1);
                    safety.push(SafetyCheck {
                        level: "error".to_string(),
                        code: "hole_path_unavailable".to_string(),
                        message: format!(
                            "Mata pisau tidak dapat membuat lintasan lubang tembus pada {}.",
                            piece.name
                        ),
                        part_id: Some(piece.part_id.clone()),
                    });
                }
            }
        }
        // Release pieces only after the last side has been machined.
        if cut_outside_profiles {
            if hpl_entry.is_some_and(|entry| cut_depth < entry) {
                safety.push(SafetyCheck {
                    level: "error".to_string(),
                    code: "compression_entry_too_shallow".to_string(),
                    message: format!(
                        "Pilih mata pisau lain untuk {}: panel terlalu tipis untuk zona kompresi.",
                        piece.name
                    ),
                    part_id: Some(piece.part_id.clone()),
                });
                continue;
            }
            let offset_dist = match ops.profile_cut_side.as_str() {
                "outside" => tool.diameter_mm * 0.5,
                "inside" => -tool.diameter_mm * 0.5,
                _ => 0.0,
            };
            if let Some(prof_poly) = offset_polygon(&piece.outline, offset_dist) {
                let count = ops
                    .part_tab_counts
                    .get(&piece.part_id)
                    .copied()
                    .unwrap_or(ops.tab_count);
                let profile = |tabs| {
                    build_profile_segments_with_pockets(
                        &prof_poly,
                        cut_depth,
                        piece.thickness_mm,
                        &tool,
                        ops.safe_z_mm,
                        ramp_length,
                        tabs,
                        ops.tab_width_mm,
                        ops.tab_height_mm,
                        ops.overcut_mm,
                        &piece.pockets,
                        side,
                    )
                };
                let segs = profile(count);
                if !segs.is_empty() {
                    if segs.len() > remaining {
                        safety.push(SafetyCheck {
                            level: "error".into(),
                            code: "job_too_large".into(),
                            message: "Lintasan terlalu besar. Pisahkan menjadi beberapa pekerjaan."
                                .into(),
                            part_id: Some(piece.part_id.clone()),
                        });
                        return Vec::new();
                    }
                    remaining -= segs.len();
                    outside_passes.push(ToolpathPass {
                        id: format!(
                            "outside_s{}_{}_{}",
                            sheet.sheet_index, piece.part_id, piece.instance_index
                        ),
                        sheet_index: sheet.sheet_index,
                        side: side.to_string(),
                        operation: format!("profile_{}", ops.profile_cut_side),
                        label: format!("Potong Keliling {} #{}", piece.name, piece.instance_index),
                        tool_id: tool.id.clone(),
                        tool_number: tool.number,
                        tool_name: tool.name.clone(),
                        spindle_rpm: tool.spindle_rpm,
                        segments: segs,
                    });
                } else {
                    // A lower tab count is a separate proposal, never a
                    // fallback. Do not offer zero or one tab as a repair.
                    if count > 2 && !review.tab_options.contains_key(&piece.part_id) {
                        let (mut lo, mut hi) = (1, count);
                        while hi - lo > 1 {
                            let mid = lo + (hi - lo) / 2;
                            if profile(mid).is_empty() {
                                hi = mid;
                            } else {
                                lo = mid;
                            }
                        }
                        if lo >= 2 {
                            review.tab_options.insert(piece.part_id.clone(), lo);
                        }
                    }
                    safety.push(SafetyCheck {
                        level: "error".into(),
                        code: "profile_path_unavailable".into(),
                        message: format!(
                            "Profil {} tidak dapat dibuat dengan {} tab. Periksa panjang sisi, lebar dan tinggi tab.",
                            piece.name, count
                        ),
                        part_id: Some(piece.part_id.clone()),
                    });
                }
            } else {
                safety.push(SafetyCheck {
                    level: "error".to_string(),
                    code: "profile_path_unavailable".to_string(),
                    message: format!(
                        "Mata pisau tidak dapat membuat lintasan keliling pada {}.",
                        piece.name
                    ),
                    part_id: Some(piece.part_id.clone()),
                });
            }
        }
    }

    // Safe cutting order: Drill -> Pocket -> Inside holes -> Outside perimeter
    let mut ordered = Vec::new();
    ordered.extend(drill_passes);
    ordered.extend(pocket_passes);
    ordered.extend(inside_passes);
    ordered.extend(outside_passes);
    let _ = &PlacedPart::default_marker; // ensure PlacedPart type stays clean
    ordered
}

trait PlacedPartMarker {
    fn default_marker() {}
}
impl PlacedPartMarker for PlacedPart {}

#[cfg(test)]
mod tool_library_tests {
    use super::{default_materials, default_tools};
    use crate::model::ToolSpec;

    const EXPECTED_IDS: [&str; 17] = [
        "endmill_3",
        "endmill_6",
        "endmill_8",
        "comp_6",
        "comp_8",
        "downcut_6",
        "drill_5",
        "drill_8",
        "forstner_15",
        "forstner_35",
        "ball_6",
        "taper_ball_r1",
        "vbit_90_12",
        "vbit_60_12",
        "surfacing_25",
        "roundover_r3",
        "keyhole_10",
    ];

    #[test]
    fn default_tools_match_every_catalog_parameter() {
        let rows: Vec<serde_json::Value> =
            serde_json::from_str(include_str!("../../../src/sket_cnc/tool_catalog.json")).unwrap();
        for (idx, tool) in default_tools().into_iter().enumerate() {
            let row = rows.iter().find(|r| r["id"] == tool.id).unwrap();
            assert_eq!(tool.number, (idx + 1) as u32, "slot T{}", idx + 1);
            let actual = serde_json::to_value(&tool).unwrap();
            for (field, value) in actual.as_object().unwrap() {
                if field == "number" {
                    continue;
                }
                assert_eq!(value, &row[field], "{} {field}", tool.id);
            }
        }
    }

    #[test]
    fn default_tools_have_all_seventeen_stable_ids() {
        let tools = default_tools();
        assert_eq!(EXPECTED_IDS.len(), tools.len());
        for (tool, id) in tools.iter().zip(EXPECTED_IDS.iter()) {
            assert_eq!(*id, tool.id, "urutan atau ID pisau berubah");
            assert!(tool.shank_diameter_mm > 0.0);
            assert!(tool.flute_length_mm > 0.0);
        }
        assert_eq!(tools[0].shank_diameter_mm, 3.175);
        assert_eq!(tools[3].cut_direction, "compression");
        assert_eq!(tools[10].tip_radius_mm, 3.0);
        assert_eq!(tools[15].tip_radius_mm, 3.175);
    }

    #[test]
    fn plywood_hpl_keeps_user_pass_limit_unchanged() {
        let mut tools = default_tools();
        for (id, configured) in [("comp_6", 3.5), ("comp_8", 4.5)] {
            tools.iter_mut().find(|t| t.id == id).unwrap().pass_depth_mm = configured;
            let tool = super::effective_tool(&tools, id, "plywood_hpl");
            assert!((tool.pass_depth_mm - configured * 0.8).abs() < 1e-6);
        }
    }

    #[test]
    fn compression_defaults_and_catalog_succeed_on_plywood_hpl() {
        let defaults = default_tools();
        for (id, entry) in [("comp_6", 5.5), ("comp_8", 7.0)] {
            let eff = super::effective_tool(&defaults, id, "plywood_hpl");
            assert!(eff.pass_depth_mm + 1e-6 >= entry);
            assert!(
                eff.pass_depth_mm <= defaults.iter().find(|t| t.id == id).unwrap().pass_depth_mm
            );
        }
        let rows: Vec<serde_json::Value> =
            serde_json::from_str(include_str!("../../../src/sket_cnc/tool_catalog.json")).unwrap();
        let cat_tools: Vec<ToolSpec> = rows
            .into_iter()
            .filter(|r| r["tool_type"] == "compression")
            .map(|mut r| {
                if let Some(obj) = r.as_object_mut() {
                    for meta in [
                        "reference",
                        "cam_supported",
                        "number_is_proposal",
                        "settings_status",
                    ] {
                        obj.remove(meta);
                    }
                }
                serde_json::from_value(r).unwrap()
            })
            .collect();
        assert_eq!(cat_tools.len(), 6);
        for t in &cat_tools {
            let entry = super::compression_hpl_entry(t, "plywood_hpl").expect("entry known");
            let eff = super::effective_tool(&cat_tools, &t.id, "plywood_hpl");
            assert!(eff.pass_depth_mm + 1e-6 >= entry, "{} failed", t.id);
        }
    }

    #[test]
    fn forstner_and_drill_rpm_stay_within_safe_surface_speed() {
        let tools = default_tools();
        let f35 = tools.iter().find(|t| t.id == "forstner_35").unwrap();
        let f15 = tools.iter().find(|t| t.id == "forstner_15").unwrap();
        assert!(f35.spindle_rpm <= 1200, "forstner_35 {}", f35.spindle_rpm);
        assert!(f15.spindle_rpm <= 2400, "forstner_15 {}", f15.spindle_rpm);
        let e35 = super::effective_tool(&tools, "forstner_35", "softwood");
        let e15 = super::effective_tool(&tools, "forstner_15", "softwood");
        let drill = super::effective_tool(&tools, "drill_5", "softwood");
        assert!(e35.spindle_rpm <= 1200);
        assert!(e15.spindle_rpm <= 2400);
        assert!(drill.spindle_rpm >= 1200);
        let acrylic = super::effective_tool(&tools, "endmill_6", "acrylic");
        let soft = super::effective_tool(&tools, "endmill_6", "softwood");
        assert!(acrylic.spindle_rpm < soft.spindle_rpm);
    }

    #[test]
    fn legacy_factory_presets_are_limited_when_loaded_from_a_model() {
        let mut tools = default_tools();
        for (id, legacy, ceiling) in [
            ("drill_5", 10000, 4500),
            ("drill_8", 9000, 3800),
            ("forstner_15", 9000, 2400),
            ("forstner_35", 7000, 1200),
        ] {
            tools
                .iter_mut()
                .find(|tool| tool.id == id)
                .unwrap()
                .spindle_rpm = legacy;
            for material in super::default_materials() {
                let effective = super::effective_tool(&tools, id, &material.id);
                assert!(effective.spindle_rpm <= ceiling);
                let chipload = effective.plunge_rate_mm_min
                    / (effective.spindle_rpm * effective.flutes) as f64;
                assert!(chipload >= 0.02, "{id} {}: {chipload}", material.id);
            }
        }
    }

    #[test]
    fn legacy_toolspec_json_deserializes_with_physical_defaults() {
        let legacy = r#"{
            "id": "legacy", "number": 1, "name": "Legacy", "tool_type": "end_mill",
            "diameter_mm": 3.0, "pass_depth_mm": 2.0, "feed_rate_mm_min": 900.0,
            "plunge_rate_mm_min": 300.0, "spindle_rpm": 16000
        }"#;
        let tool: ToolSpec = serde_json::from_str(legacy).expect("payload lama harus tetap valid");
        assert_eq!(tool.shank_diameter_mm, 6.0);
        assert_eq!(tool.flute_length_mm, 12.0);
        assert_eq!(tool.cut_direction, "upcut");
        assert_eq!(tool.tip_radius_mm, 0.0);

        let wide = legacy.replace("\"diameter_mm\": 3.0", "\"diameter_mm\": 20.0");
        let tool: ToolSpec = serde_json::from_str(&wide).expect("diameter besar harus valid");
        assert_eq!(tool.shank_diameter_mm, 20.0);
        assert_eq!(tool.flute_length_mm, 45.0);

        let explicit = legacy.replace(
            "\"diameter_mm\": 3.0",
            "\"diameter_mm\": 3.0, \"shank_diameter_mm\": 3.175, \"flute_length_mm\": 15.0, \"cut_direction\": \"downcut\", \"tip_radius_mm\": 1.5",
        );
        let tool: ToolSpec = serde_json::from_str(&explicit).expect("field eksplisit harus menang");
        assert_eq!(tool.shank_diameter_mm, 3.175);
        assert_eq!(tool.flute_length_mm, 15.0);
        assert_eq!(tool.cut_direction, "downcut");
        assert_eq!(tool.tip_radius_mm, 1.5);
    }

    #[test]
    fn plywood_hpl_preset_is_available() {
        let mats = default_materials();
        let p = mats
            .iter()
            .find(|m| m.id == "plywood_hpl")
            .expect("plywood_hpl harus tersedia");
        assert_eq!(p.name, "Plywood / Multiplex + HPL");
        assert_eq!(p.feed_multiplier, 0.85);
        assert_eq!(p.pass_depth_multiplier, 0.8);
        assert_eq!(p.rpm_multiplier, 1.0);
    }

    #[test]
    fn custom_forstner_and_acrylic_rpm_floor_stay_safe() {
        let mut f26 = default_tools()
            .into_iter()
            .find(|t| t.id == "forstner_15")
            .unwrap();
        f26.id = "custom_forstner_26".into();
        f26.number = 51;
        f26.diameter_mm = 26.0;
        f26.spindle_rpm = 18000;
        assert!(crate::validation::validate_tools(&[f26.clone()]).is_err());

        let eff26 = super::effective_tool(&[f26], "custom_forstner_26", "softwood");
        assert!(
            eff26.spindle_rpm <= 1800,
            "custom forstner_26 RPM={}",
            eff26.spindle_rpm
        );

        let tools = default_tools();
        let eff35_acrylic = super::effective_tool(&tools, "forstner_35", "acrylic");
        assert!(
            eff35_acrylic.spindle_rpm >= 1000 && eff35_acrylic.spindle_rpm <= 1200,
            "acrylic RPM floor violated: {}",
            eff35_acrylic.spindle_rpm
        );
    }
}

#[cfg(test)]
mod tab_tests {
    use super::*;

    fn tool() -> ToolSpec {
        let mut t = default_tools()[1].clone(); // endmill_6
        t.pass_depth_mm = 2.0;
        t
    }

    fn rect() -> Vec<[f64; 2]> {
        vec![[0.0, 0.0], [600.0, 0.0], [600.0, 400.0], [0.0, 400.0]]
    }

    #[test]
    fn round_profiles_keep_bridges_and_follow_ramp_edges() {
        let ring: Vec<_> = (0..120)
            .map(|i| {
                let a = TAU * i as f64 / 120.;
                [50. * a.cos(), 50. * a.sin()]
            })
            .collect();
        let segs = build_profile_segments(&ring, 18.3, &tool(), 5., 12., 4, 10., 2.5, 0.3);
        // Several deep passes may cross the bridge plane. Count only final-depth lifts.
        assert_eq!(
            segs.iter()
                .filter(|s| s.move_kind == "tab" && s.from[2] < -18. && s.to[2] > s.from[2])
                .count(),
            4
        );
        let ramps: Vec<_> = segs
            .iter()
            .skip(1)
            .take_while(|s| s.move_kind == "ramp")
            .collect();
        assert!(ramps.len() > 1);
        for s in segs
            .iter()
            .filter(|s| s.move_kind == "ramp" || s.move_kind == "cut")
        {
            assert!((s.to[0] - s.from[0]).hypot(s.to[1] - s.from[1]) <= 2.62);
            assert!((s.to[0].hypot(s.to[1]) - 50.).abs() < 0.025);
        }
    }

    #[test]
    fn offset_discs_keep_all_four_tabs_and_respect_opposite_pockets() {
        for n in [24, 48, 96, 360] {
            let ring: Vec<_> = (0..n)
                .map(|i| {
                    let a = TAU * i as f64 / n as f64;
                    [50. * a.cos(), 50. * a.sin()]
                })
                .collect();
            let offset = offset_polygon(&ring, 3.).unwrap();
            let build = |pockets: &[PocketFeature]| {
                build_profile_segments_with_pockets(
                    &offset,
                    18.3,
                    18.,
                    &tool(),
                    5.,
                    12.,
                    4,
                    10.,
                    2.5,
                    0.3,
                    pockets,
                    "bottom",
                )
            };
            let path = build(&[]);
            assert_eq!(
                path.iter()
                    .filter(|s| s.move_kind == "tab" && s.from[2] < -18. && s.to[2] > s.from[2])
                    .count(),
                4,
                "{n} sides"
            );
            let full = PocketFeature {
                points: ring,
                kind: "open".into(),
                side: "top".into(),
                depth_mm: 3.,
            };
            assert!(build(&[full]).is_empty());
        }
    }

    #[test]
    fn peck_reenters_above_previous_depth() {
        let drill = &default_tools()[6];
        let segs = build_drill_segments([20., 20.], 5., 10., drill, "peck", 2., 5.);
        let plunges: Vec<_> = segs.iter().filter(|s| s.move_kind == "plunge").collect();
        assert!(plunges.len() > 1);
        assert!(plunges.windows(2).all(|p| p[1].from[2] == p[0].to[2] + 0.5));
        assert!(segs.windows(2).all(|s| s[0].to == s[1].from));
    }

    #[test]
    fn narrow_unswept_branch_is_detected_between_grid_rows() {
        let poly = [
            [0., 0.],
            [200., 0.],
            [200., 103.],
            [260., 103.],
            [260., 109.3],
            [200., 109.3],
            [200., 300.],
            [0., 300.],
        ];
        let t = tool();
        let main = [[0., 0.], [200., 0.], [200., 300.], [0., 300.]];
        let segs = build_pocket_segments(&main, 4., &t, "raster", 5.);
        assert!(!pocket_has_unreachable_interior(&main, &t, &segs));
        assert!(pocket_has_unreachable_interior(&poly, &t, &segs));
    }

    #[test]
    fn ramp_angle_and_plunge_speed_are_shop_safe() {
        let t = tool();
        let segs = build_profile_segments(&rect(), 11.3, &t, 5.0, 12.0, 0, 0.0, 0.0, 0.0);
        let ramp = segs
            .iter()
            .find(|s| s.move_kind == "ramp")
            .expect("ramp ada");
        let dz = (ramp.to[2] - ramp.from[2]).abs();
        let dxy =
            ((ramp.to[0] - ramp.from[0]).powi(2) + (ramp.to[1] - ramp.from[1]).powi(2)).sqrt();
        let angle = dz.atan2(dxy).to_degrees();
        assert!(angle <= 10.5, "sudut ramp {angle}");
        let len = (dz * dz + dxy * dxy).sqrt();
        let vz = ramp.feed_mm_min * dz / len;
        assert!(vz <= t.plunge_rate_mm_min + 1e-6, "Vz {vz}");
    }

    #[test]
    fn tabs_survive_deeper_intermediate_passes() {
        let t = tool();
        let segs = build_profile_segments(&rect(), 18.0, &t, 5.0, 0.0, 4, 10.0, 2.5, 0.3);
        let tabs = segs.iter().filter(|s| s.move_kind == "tab").count();
        let passes = z_passes(18.0, t.pass_depth_mm).len();
        assert!(
            tabs >= (passes - 1) * 2,
            "tab hanya {tabs} untuk {passes} pass"
        );
    }

    #[test]
    fn drill_tool_never_orbits_helically() {
        let t = default_tools()[6].clone();
        assert_eq!(t.tool_type, "drill");
        let segs = build_drill_segments([100.0, 100.0], 6.9, 12.0, &t, "helical", 3.0, 5.0);
        assert!(
            segs.iter()
                .all(|s| (s.from[0] - s.to[0]).abs() < 1e-6 && (s.from[1] - s.to[1]).abs() < 1e-6),
            "bor melakukan gerakan heliks"
        );
    }

    #[test]
    fn large_bore_helix_clears_the_center_and_respects_flute_reach() {
        let t = default_tools()[1].clone();
        let segs = build_drill_segments([40.0, 60.0], 120.0, 18.0, &t, "helical", 3.0, 5.0);
        assert!(!segs.is_empty());
        let min_radius = segs
            .iter()
            .filter(|s| s.move_kind == "cut")
            .flat_map(|s| [s.from, s.to])
            .map(|p| ((p[0] - 40.0).powi(2) + (p[1] - 60.0).powi(2)).sqrt())
            .fold(f64::INFINITY, f64::min);
        assert!(
            min_radius < t.diameter_mm * 0.5,
            "center left as a core: {min_radius}"
        );
        assert!(build_drill_segments([0.0, 0.0], 120.0, 23.0, &t, "helical", 3.0, 5.0).is_empty());
    }

    #[test]
    fn exact_drill_diameter_uses_direct_bore_and_smaller_bore_fails_closed() {
        let t = default_tools()[6].clone();
        let segs = build_drill_segments([0.0, 0.0], 5.0, 18.0, &t, "helical", 3.0, 5.0);
        assert!(!segs.is_empty());
        assert!(segs.iter().all(|s| s.from[0] == 0.0 && s.to[0] == 0.0));
        assert!(build_drill_segments([0.0, 0.0], 4.0, 18.0, &t, "peck", 3.0, 5.0).is_empty());
    }

    #[test]
    fn tabs_include_edge_zero_keep_height_and_compensate_tool_diameter() {
        // Regression AUD-10: 600x400 rectangle, 4 tabs, 4 mm tab height,
        // 2 mm depth per pass, 6 mm cutter and 6 mm overcut.
        let segs = build_profile_segments(&rect(), 24.0, &tool(), 5.0, 0.0, 4, 10.0, 4.0, 6.0);
        let tabs: Vec<&ToolpathSegment> = segs.iter().filter(|s| s.move_kind == "tab").collect();
        assert!(!tabs.is_empty(), "no tab segments emitted");

        // Edge 0 (Y = 0) tab around s = 250 mm: previously never generated.
        let on_edge0 = tabs.iter().any(|s| {
            s.from[1].abs() < 1e-6 && s.to[1].abs() < 1e-6 && s.to[0] > 230.0 && s.to[0] < 270.0
        });
        assert!(on_edge0, "edge 0 has no tab: {tabs:?}");

        // Overcut must not eat the tab: top is at -18 + 4 = -14 mm.
        let flat_z: Vec<f64> = tabs
            .iter()
            .filter(|s| (s.from[2] - s.to[2]).abs() < 1e-9)
            .map(|s| s.from[2])
            .collect();
        assert!(
            flat_z.iter().any(|&z| (z + 14.0).abs() < 1e-6),
            "tab Z {flat_z:?} lost to overcut"
        );

        // Tool centre gap = tab_width + tool_diameter = 16 mm.
        let traverse = tabs
            .iter()
            .find(|s| {
                s.from[1].abs() < 1e-6 && s.to[1].abs() < 1e-6 && (s.to[0] - s.from[0]).abs() > 1.0
            })
            .expect("horizontal tab traverse on edge 0");
        assert!(
            ((traverse.to[0] - traverse.from[0]).abs() - 16.0).abs() < 0.5,
            "tab width not compensated for 6 mm bit: {traverse:?}"
        );
    }

    #[test]
    fn tab_moves_away_from_a_polygon_vertex() {
        // One tab centred at s = 1000 spans the corner between edge 1 and 2.
        let segs = build_profile_segments(&rect(), 18.0, &tool(), 5.0, 0.0, 1, 10.0, 4.0, 0.3);
        let tabs: Vec<&ToolpathSegment> = segs.iter().filter(|s| s.move_kind == "tab").collect();
        let enters_corner = tabs.iter().any(|s| {
            (s.from[0] - 600.0).abs() < 1e-6
                && (s.to[0] - 600.0).abs() < 1e-6
                && (s.from[1] - 400.0).abs() > 1e-6
                && (s.to[1] - 400.0).abs() < 1e-6
        });
        let leaves_corner = tabs.iter().any(|s| {
            (s.from[1] - 400.0).abs() < 1e-6
                && (s.to[1] - 400.0).abs() < 1e-6
                && (s.from[0] - 600.0).abs() < 1e-6
                && (s.to[0] - 600.0).abs() > 1e-6
        });
        let lowers_at_corner = tabs.iter().any(|s| {
            (s.from[0] - 600.0).abs() < 1e-6
                && (s.from[1] - 400.0).abs() < 1e-6
                && (s.from[2] - s.to[2]).abs() > 1e-6
        });
        assert!(
            !enters_corner && !leaves_corner && !lowers_at_corner && !tabs.is_empty(),
            "tab broke at vertex"
        );
    }

    #[test]
    fn runaway_step_loops_are_capped() {
        assert!(z_passes(1e12, 0.25).len() <= 4096);
        let t = tool();
        let segs = build_drill_segments([100.0, 100.0], 6.0, 1e12, &t, "helical", 3.0, 5.0);
        assert!(segs.len() <= 16_384 + 3, "helical drill loop is unbounded");
    }

    #[test]
    fn large_pocket_keeps_generating_rings_beyond_the_old_49_ring_limit() {
        let t = tool();
        let poly = [[0.0, 0.0], [360.0, 0.0], [360.0, 360.0], [0.0, 360.0]];
        let segs = build_pocket_segments(&poly, 2.0, &t, "offset", 5.0);
        assert!(!segs.is_empty());
        let center = [180.0, 180.0];
        let cleared = segs
            .iter()
            .filter(|s| s.move_kind == "cut" && s.to[2] == -2.0)
            .any(|s| {
                point_segment_distance(center, [s.from[0], s.from[1]], [s.to[0], s.to[1]])
                    <= t.diameter_mm / 2.0
            });
        assert!(
            cleared,
            "the pocket center must be swept at the final depth"
        );
    }

    #[test]
    fn impossible_tab_request_is_not_silently_dropped() {
        let t = tool();
        let tiny = [[0.0, 0.0], [15.0, 0.0], [15.0, 15.0], [0.0, 15.0]];
        assert!(build_profile_segments(&tiny, 12.0, &t, 5.0, 100.0, 4, 10.0, 3.0, 0.0).is_empty());
        assert!(build_profile_segments(&rect(), 12.0, &t, 5.0, 0.0, 4, -1.0, 3.0, 0.0).is_empty());
    }

    #[test]
    fn open_pocket_edge_extends_past_stock_boundary() {
        let outline = [[0., 0.], [100., 0.], [100., 60.], [0., 60.]];
        let floor = [[20., 0.], [80., 0.], [80., 40.], [20., 40.]];
        let extended = extend_open_pocket_edges(&floor, &outline, 3.5);
        assert!(
            extended
                .iter()
                .filter(|p| (p[1] + 3.5).abs() < 1e-9)
                .count()
                == 2,
            "open edge was not extended: {extended:?}"
        );
        assert!(extended.iter().all(|p| p[1] <= 40.0 + 1e-9));
    }

    #[test]
    fn pocket_reachability_accepts_full_c_pocket_and_flags_partial_coverage() {
        let t = tool();
        let c_pocket = vec![
            [0., 0.],
            [200., 0.],
            [200., 30.],
            [35., 30.],
            [35., 170.],
            [200., 170.],
            [200., 200.],
            [0., 200.],
        ];
        let segs = build_pocket_segments(&c_pocket, 6., &t, "offset", 5.);
        assert!(!segs.is_empty());
        assert!(
            !pocket_has_unreachable_interior(&c_pocket, &t, &segs),
            "valid 30 mm C-pocket must not raise a false error"
        );

        let square = [[0., 0.], [40., 0.], [40., 40.], [0., 40.]];
        let full = build_pocket_segments(&square, 6., &t, "offset", 5.);
        assert!(!pocket_has_unreachable_interior(&square, &t, &full));
        let partial = vec![ToolpathSegment {
            from: [3., 3., -6.],
            to: [37., 3., -6.],
            move_kind: "cut".into(),
            feed_mm_min: t.feed_rate_mm_min,
        }];
        assert!(pocket_has_unreachable_interior(&square, &t, &partial));
    }

    #[test]
    fn exact_slot_and_c_pocket_keep_the_whole_cutter_inside() {
        let t = tool();
        for poly in [
            vec![[0., 0.], [6., 0.], [6., 80.], [0., 80.]],
            vec![
                [0., 0.],
                [200., 0.],
                [200., 30.],
                [35., 30.],
                [35., 170.],
                [200., 170.],
                [200., 200.],
                [0., 200.],
            ],
        ] {
            let segments = build_pocket_segments(&poly, 6., &t, "offset", 5.);
            assert!(!segments.is_empty());
            for seg in segments.iter().filter(|s| s.move_kind == "cut") {
                for i in 0..=100 {
                    let point = std::array::from_fn(|k| {
                        seg.from[k] + (seg.to[k] - seg.from[k]) * i as f64 / 100.
                    });
                    assert!(
                        cutter_fits_at(point, t.diameter_mm - 0.02, &poly),
                        "{point:?}"
                    );
                }
            }
        }
    }
    #[test]
    fn helical_bore_flattens_floor_before_the_spiral_expands() {
        let t = tool();
        let path = build_drill_segments([0., 0.], 120., 18., &t, "helical", 3., 5.);
        assert!(!path.is_empty());
        assert!(path.windows(2).all(|w| w[0].to == w[1].from));
        let entry = (120.0 - t.diameter_mm) * 0.5;
        let entry = entry.min(t.diameter_mm * 0.375);
        let flat = path
            .iter()
            .filter(|s| {
                s.move_kind == "cut"
                    && (s.from[2] + 18.0).abs() < 1e-9
                    && (s.to[2] + 18.0).abs() < 1e-9
                    && [s.from, s.to]
                        .into_iter()
                        .all(|p| (p[0].hypot(p[1]) - entry).abs() < 1e-6)
            })
            .count();
        assert!(flat >= 32, "entry radius has no flat floor lap: {flat}");
    }

    #[test]
    fn helical_entry_ramp_descends_before_the_floor_lap() {
        let t = tool();
        let path = build_drill_segments([0., 0.], 120., 18., &t, "helical", 3., 5.);
        assert!(!path.is_empty());
        let cuts: Vec<_> = path.iter().filter(|s| s.move_kind == "cut").collect();
        let first = cuts[0];
        let dz = first.from[2] - first.to[2];
        assert!(dz > 0.0 && dz < 0.5, "first ramp step dives {dz:.3} mm");
        assert!(
            cuts.iter().all(|s| s.to[2] <= s.from[2] + 1e-9),
            "helical path cuts upward in Z"
        );
        let floor = cuts
            .iter()
            .position(|s| (s.from[2] + 18.0).abs() < 1e-9 && (s.to[2] + 18.0).abs() < 1e-9)
            .expect("flat lap at target depth");
        assert!(
            cuts[..floor].iter().any(|s| s.to[2] < s.from[2] - 1e-9),
            "entry ramp must descend before the floor lap"
        );
    }

    #[test]
    fn near_size_bore_is_rejected_and_small_clearance_limits_steps() {
        let t = tool();
        // Ø6.06 with a Ø6 endmill leaves only 0.03 mm radial clearance:
        // it must fail closed, not explode into thousands of Z passes.
        assert!(build_drill_segments([0., 0.], 6.06, 18., &t, "helical", 3., 5.).is_empty());
        let sheet = SheetPlacement {
            sheet_index: 0,
            width_mm: 300.0,
            length_mm: 300.0,
            efficiency_pct: 1.0,
            waste_pct: 99.0,
            pieces: vec![PlacedPart {
                part_id: "bore".into(),
                instance_index: 0,
                name: "bore".into(),
                sheet_index: 0,
                x_mm: 0.0,
                y_mm: 0.0,
                width_mm: 100.0,
                height_mm: 100.0,
                rotated: false,
                thickness_mm: 18.0,
                side: "top".into(),
                outline: vec![[0., 0.], [100., 0.], [100., 100.], [0., 100.]],
                through_holes: vec![],
                pockets: vec![],
                drills: vec![drill_feature([50., 50.], 6.06, 18.)],
                v_carve_contours: vec![],
                surface_triangles: vec![],
                circle_outlines: vec![],
            }],
        };
        let mut safety = Vec::new();
        let mut review = crate::model::CamReview::default();
        let passes = generate_25d_for_sheet(
            &sheet,
            "top",
            &default_tools(),
            "softwood",
            &Ops25dConfig::default(),
            false,
            &mut safety,
            &mut review,
        );
        assert!(!passes.iter().any(|p| p.operation == "drill"));
        assert!(safety.iter().any(|c| c.code == "drill_tool_unavailable"));

        // Clearance below 1 mm uses the 16-step floor rather than 32.
        let path = build_drill_segments([0., 0.], 7.0, 18., &t, "helical", 3., 5.);
        assert!(!path.is_empty());
        assert!(
            path.len() < 10_000,
            "small clearance exploded: {}",
            path.len()
        );
    }

    fn drill_feature(
        center: [f64; 2],
        diameter_mm: f64,
        depth_mm: f64,
    ) -> crate::model::DrillFeature {
        crate::model::DrillFeature {
            center,
            diameter_mm,
            depth_mm,
            side: "top".into(),
        }
    }

    #[test]
    fn bore_is_continuous_and_sweeps_final_floor() {
        let t = tool();
        let path = build_drill_segments([0., 0.], 120., 18., &t, "helical", 3., 5.);
        assert!(path.windows(2).all(|w| w[0].to == w[1].from));
        for r in 0..=60 {
            assert!(
                path.iter()
                    .filter(|s| s.to[2] == -18. && s.from[2] == -18.)
                    .any(|s| point_segment_distance(
                        [r as f64, 0.],
                        [s.from[0], s.from[1]],
                        [s.to[0], s.to[1]]
                    ) <= 3.001)
            );
        }
    }

    #[test]
    fn tabs_fit_acute_triangle_and_segmented_ellipse() {
        let ellipse: Vec<_> = (0..32)
            .map(|i| {
                let a = TAU * i as f64 / 32.;
                [100. * a.cos(), 80. * a.sin()]
            })
            .collect();
        for p in [vec![[0., 0.], [300., 0.], [0., 173.205]], ellipse] {
            let poly = offset_polygon(&p, 3.).unwrap();
            let ops = Ops25dConfig::default();
            let segments = build_profile_segments(
                &poly,
                19.,
                &tool(),
                5.,
                ops.ramp_length_mm,
                4,
                ops.tab_width_mm,
                ops.tab_height_mm,
                1.,
            );
            assert!(
                segments.iter().any(|s| s.move_kind == "tab"),
                "{} edges",
                p.len()
            );
        }
    }

    #[test]
    fn shallow_pocket_and_through_hole_block_compression_bits_on_plywood_hpl() {
        let mut ops = Ops25dConfig::default();
        ops.profile_tool_id = "comp_6".into();
        let tools = default_tools();
        let mk_sheet =
            |thickness: f64, through_holes: Vec<Vec<[f64; 2]>>, pockets: Vec<PocketFeature>| {
                SheetPlacement {
                    sheet_index: 0,
                    width_mm: 1220.0,
                    length_mm: 2440.0,
                    efficiency_pct: 50.0,
                    waste_pct: 50.0,
                    pieces: vec![PlacedPart {
                        part_id: "p_hpl".into(),
                        instance_index: 0,
                        name: "Panel HPL".into(),
                        sheet_index: 0,
                        x_mm: 20.0,
                        y_mm: 20.0,
                        width_mm: 400.0,
                        height_mm: 300.0,
                        rotated: false,
                        thickness_mm: thickness,
                        side: "top".into(),
                        outline: vec![[20.0, 20.0], [420.0, 20.0], [420.0, 320.0], [20.0, 320.0]],
                        through_holes,
                        pockets,
                        drills: vec![],
                        v_carve_contours: vec![],
                        surface_triangles: vec![],
                        circle_outlines: vec![],
                    }],
                }
            };

        // 1) Shallow pocket (3.0 mm < comp_6 entry 5.5 mm) on 18 mm HPL must fail closed.
        let shallow_pk = PocketFeature {
            points: vec![[60.0, 60.0], [180.0, 60.0], [180.0, 140.0], [60.0, 140.0]],
            depth_mm: 3.0,
            kind: "pocket".into(),
            side: "top".into(),
        };
        let mut safety1 = Vec::new();
        let mut review1 = crate::model::CamReview::default();
        let passes1 = generate_25d_for_sheet(
            &mk_sheet(18.0, vec![], vec![shallow_pk]),
            "top",
            &tools,
            "plywood_hpl",
            &ops,
            false,
            &mut safety1,
            &mut review1,
        );
        assert!(
            safety1
                .iter()
                .any(|c| c.code == "compression_entry_too_shallow" && c.level == "error"),
            "shallow pocket must trigger compression_entry_too_shallow: {safety1:?}"
        );
        assert!(!passes1.iter().any(|p| p.operation == "pocket"));

        // 2) Thin 4.0 mm board through_hole (< comp_6 entry 5.5 mm) must fail closed.
        let th = vec![
            [100.0, 100.0],
            [180.0, 100.0],
            [180.0, 180.0],
            [100.0, 180.0],
        ];
        let mut safety2 = Vec::new();
        let mut review2 = crate::model::CamReview::default();
        let passes2 = generate_25d_for_sheet(
            &mk_sheet(4.0, vec![th], vec![]),
            "top",
            &tools,
            "plywood_hpl",
            &ops,
            false,
            &mut safety2,
            &mut review2,
        );
        assert!(
            safety2
                .iter()
                .any(|c| c.code == "compression_entry_too_shallow" && c.level == "error"),
            "thin through_hole must trigger compression_entry_too_shallow: {safety2:?}"
        );
        assert!(!passes2.iter().any(|p| p.operation == "profile_inside"));
    }

    #[test]
    fn narrow_slot_and_full_rabbet_reject_unsafe_tabs() {
        let t = tool();
        // 1) Narrow 9.5 mm U-slot between x=55.25 and x=64.75: offset edges are only 3.5 mm apart (< D + 0.5).
        let u_shape = vec![
            [0.0, 0.0],
            [120.0, 0.0],
            [120.0, 140.0],
            [64.75, 140.0],
            [64.75, 50.0],
            [55.25, 50.0],
            [55.25, 140.0],
            [0.0, 140.0],
        ];
        let poly = offset_polygon(&u_shape, t.diameter_mm * 0.5).unwrap();
        let segs = build_profile_segments(&poly, 18.0, &t, 5.0, 0.0, 4, 8.0, 2.5, 0.0);
        let tabs: Vec<_> = segs.iter().filter(|s| s.move_kind == "tab").collect();
        assert!(!tabs.is_empty(), "tabs should relocate to safe outer edges");
        assert!(
            !tabs.iter().any(|s| {
                let mid_x = 0.5 * (s.from[0] + s.to[0]);
                let mid_y = 0.5 * (s.from[1] + s.to[1]);
                mid_x > 56.0 && mid_x < 64.0 && mid_y >= 48.0
            }),
            "no tab may be placed inside narrow slot walls: {tabs:?}"
        );

        // 2) Full 18 mm deep rabbet along y = 0 edge of a 300x200 panel: reject tabs along y = 0.
        let panel = vec![[0.0, 0.0], [300.0, 0.0], [300.0, 200.0], [0.0, 200.0]];
        let prof_poly = offset_polygon(&panel, t.diameter_mm * 0.5).unwrap();
        let rabbet = PocketFeature {
            points: vec![[0.0, 0.0], [300.0, 0.0], [300.0, 18.0], [0.0, 18.0]],
            depth_mm: 18.0,
            kind: "rabbet".into(),
            side: "top".into(),
        };
        let r_segs = build_profile_segments_with_pockets(
            &prof_poly,
            18.0,
            18.0,
            &t,
            5.0,
            0.0,
            4,
            8.0,
            2.5,
            0.0,
            &[rabbet],
            "top",
        );
        let r_tabs: Vec<_> = r_segs.iter().filter(|s| s.move_kind == "tab").collect();
        assert!(
            !r_tabs.is_empty(),
            "tabs should move to the 3 non-rabbet edges"
        );
        assert!(
            !r_tabs
                .iter()
                .any(|s| (s.from[1] + 3.0).abs() < 1.0 && (s.to[1] + 3.0).abs() < 1.0),
            "no tab may be placed along full-depth rabbet edge y=0: {r_tabs:?}"
        );
    }

    #[test]
    fn bottom_side_tabs_reject_top_side_pockets() {
        let shallow_top_rabbet = PocketFeature {
            points: vec![[0.0, 0.0], [300.0, 0.0], [300.0, 18.0], [0.0, 18.0]],
            depth_mm: 4.0,
            kind: "rabbet".into(),
            side: "top".into(),
        };
        let l = [0.0, 0.0];
        let h = [300.0, 0.0];
        assert_eq!(
            tab_pocket_penalty(l, h, 3.0, 18.0, 2.5, &[shallow_top_rabbet.clone()], "top"),
            Some(1),
            "top tabs keep 14 mm of stock below them"
        );
        assert_eq!(
            tab_pocket_penalty(l, h, 3.0, 18.0, 2.5, &[shallow_top_rabbet], "bottom"),
            None,
            "bottom tabs in a top rabbet would hang in mid-air"
        );
    }

    #[test]
    fn open_pocket_extension_respects_sheet_edge_and_zero_gap_neighbors() {
        let tools = default_tools();
        let mut ops = Ops25dConfig::default();
        ops.tab_count = 0;

        // Left piece sits at x = 0..100 with an open rabbet at x = 0 (sheet edge)
        // and x = 80..100 facing a zero-gap neighbor at x = 100..200.
        let mk_piece =
            |id: &str, x0: f64, x1: f64, y0: f64, y1: f64, pk_x0: f64, pk_x1: f64| PlacedPart {
                part_id: id.into(),
                instance_index: 0,
                name: id.into(),
                sheet_index: 0,
                x_mm: x0,
                y_mm: y0,
                width_mm: x1 - x0,
                height_mm: y1 - y0,
                rotated: false,
                thickness_mm: 18.0,
                side: "top".into(),
                outline: vec![[x0, y0], [x1, y0], [x1, y1], [x0, y1]],
                through_holes: vec![],
                pockets: vec![PocketFeature {
                    points: vec![[pk_x0, y0], [pk_x1, y0], [pk_x1, y1], [pk_x0, y1]],
                    depth_mm: 6.0,
                    kind: "rabbet".into(),
                    side: "top".into(),
                }],
                drills: vec![],
                v_carve_contours: vec![],
                surface_triangles: vec![],
                circle_outlines: vec![],
            };

        let sheet = SheetPlacement {
            sheet_index: 0,
            width_mm: 500.0,
            length_mm: 500.0,
            efficiency_pct: 50.0,
            waste_pct: 50.0,
            pieces: vec![
                mk_piece("left", 0.0, 100.0, 50.0, 150.0, 80.0, 100.0),
                mk_piece("right", 100.0, 200.0, 50.0, 150.0, 100.0, 120.0),
                mk_piece("edge0", 0.0, 100.0, 220.0, 320.0, 0.0, 20.0),
            ],
        };
        let mut safety = Vec::new();
        let mut review = crate::model::CamReview::default();
        let passes = generate_25d_for_sheet(
            &sheet,
            "top",
            &tools,
            "softwood",
            &ops,
            false,
            &mut safety,
            &mut review,
        );
        assert!(
            !safety.iter().any(|c| c.level == "error"),
            "unexpected safety errors: {safety:?}"
        );
        let mut corner = sheet.clone();
        corner.pieces.truncate(1);
        let diamond = [[1., 50.], [21., 30.], [41., 50.], [21., 70.]];
        corner.pieces[0].outline = diamond.to_vec();
        let extended = extend_open_pocket_edges_bounded(&diamond, &diamond, 3.5, 3., &corner, 0);
        assert!(
            extended
                .iter()
                .all(|p| p[0] >= 0. && p[1] >= 0. && p[0] <= 500. && p[1] <= 500.)
        );
        let c = [
            [0., 0.],
            [80., 0.],
            [80., 20.],
            [20., 20.],
            [20., 23.],
            [80., 23.],
            [80., 50.],
            [0., 50.],
        ];
        corner.pieces[0].outline = c.to_vec();
        let rebate = [[30., 10.], [70., 10.], [70., 20.], [30., 20.]];
        let extended = extend_open_pocket_edges_bounded(&rebate, &c, 3.5, 3., &corner, 0);
        assert!(extended.iter().all(|p| p[1] < 23.));
        assert!(extended.iter().any(|p| p[1] > 22.));
        let r_tool = 3.0; // endmill_6 radius
        let left_pk = passes.iter().find(|p| p.id.contains("left")).unwrap();
        let right_pk = passes.iter().find(|p| p.id.contains("right")).unwrap();
        let edge0_pk = passes.iter().find(|p| p.id.contains("edge0")).unwrap();

        // Left piece pocket (x=80..100) must not invade right piece (x >= 100) with cutter envelope!
        assert!(
            left_pk
                .segments
                .iter()
                .flat_map(|s| [s.from[0], s.to[0]])
                .all(|cx| cx + r_tool <= 100.01),
            "left pocket invaded zero-gap right neighbor"
        );
        // Right piece pocket (x=100..120) must not invade left piece (x <= 100)!
        assert!(
            right_pk
                .segments
                .iter()
                .flat_map(|s| [s.from[0], s.to[0]])
                .all(|cx| cx - r_tool >= 99.99),
            "right pocket invaded zero-gap left neighbor"
        );
        // Edge0 piece pocket at x = 0 must not go negative out of sheet (cx - r_tool >= 0)!
        assert!(
            edge0_pk
                .segments
                .iter()
                .flat_map(|s| [s.from[0], s.to[0]])
                .all(|cx| cx - r_tool >= -1e-6),
            "sheet-edge open pocket crossed x < 0"
        );
    }

    #[test]
    fn forstner_50mm_ceiling_below_1000_is_not_clamped_upward_or_panicking() {
        assert_eq!(super::max_drill_forstner_rpm("forstner", 50.0), Some(840));
        let mut f50 = default_tools()
            .into_iter()
            .find(|t| t.id == "forstner_35")
            .unwrap();
        f50.id = "custom_forstner_50".into();
        f50.number = 52;
        f50.diameter_mm = 50.0;
        f50.spindle_rpm = 1000;
        assert!(crate::validation::validate_tools(&[f50.clone()]).is_err());
        let eff = super::effective_tool(&[f50], "custom_forstner_50", "softwood");
        assert!(eff.spindle_rpm <= 840);
    }

    #[test]
    fn through_drill_118_tip_longer_than_overcut_falls_back_or_blocks() {
        let mut sheet = SheetPlacement {
            sheet_index: 0,
            width_mm: 300.0,
            length_mm: 300.0,
            efficiency_pct: 1.0,
            waste_pct: 99.0,
            pieces: vec![PlacedPart {
                part_id: "thru_drill_part".into(),
                instance_index: 0,
                name: "Papan Bor Tembus".into(),
                sheet_index: 0,
                x_mm: 0.0,
                y_mm: 0.0,
                width_mm: 100.0,
                height_mm: 100.0,
                rotated: false,
                thickness_mm: 18.0,
                side: "top".into(),
                outline: vec![[0., 0.], [100., 0.], [100., 100.], [0., 100.]],
                through_holes: vec![],
                pockets: vec![],
                drills: vec![drill_feature([50., 50.], 5.0, 18.0)],
                v_carve_contours: vec![],
                surface_triangles: vec![],
                circle_outlines: vec![],
            }],
        };
        let mut ops = Ops25dConfig::default();
        ops.overcut_mm = 0.3;
        ops.profile_tool_id = "endmill_6".into();
        let mut safety = Vec::new();
        let mut review = crate::model::CamReview::default();
        let passes = generate_25d_for_sheet(
            &sheet,
            "top",
            &default_tools(),
            "softwood",
            &ops,
            false,
            &mut safety,
            &mut review,
        );
        assert!(!passes.iter().any(|p| p.operation == "drill"));
        assert!(safety.iter().any(|c| c.code == "drill_tool_unavailable"));

        // Switching to endmill_3 on 12 mm stock allows helical flat-bottom boring of Ø5 mm.
        sheet.pieces[0].thickness_mm = 12.0;
        sheet.pieces[0].drills[0].depth_mm = 12.0;
        ops.profile_tool_id = "endmill_3".into();
        let mut safety_helix = Vec::new();
        let mut review_helix = crate::model::CamReview::default();
        let passes_helix = generate_25d_for_sheet(
            &sheet,
            "top",
            &default_tools(),
            "softwood",
            &ops,
            false,
            &mut safety_helix,
            &mut review_helix,
        );
        let drill_pass = passes_helix.iter().find(|p| p.operation == "drill").unwrap();
        assert_eq!(drill_pass.tool_id, "endmill_3");
    }
}
