use crate::geom2d::{
    bbox_2d, clean_polygon, ensure_ccw, fit_circle, rotate_poly_90_cw_shifted, signed_area,
    translate_poly,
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

        if !target_corner {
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
        let shift = if mode == "dogbone" {
            let bis = [n1[0] + n2[0], n1[1] + n2[1]];
            let scale = 0.98 * r / bis[0].hypot(bis[1]);
            [bis[0] * scale, bis[1] * scale]
        } else {
            let n = if l1 >= l2 { n2 } else { n1 };
            [n[0] * 0.8 * r, n[1] * 0.8 * r]
        };
        let center = [curr[0] + shift[0], curr[1] + shift[1]];
        let radius = r + 0.05;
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
    if signed_area(&ccw_raw).abs() <= 1e-3 {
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

    let through_holes = part
        .through_holes
        .iter()
        .map(|h| {
            let shifted = translate_poly(&ensure_ccw(h), dx, dy);
            let (rel, add) =
                apply_corner_reliefs(&shifted, &relief.mode, relief.tool_diameter_mm, true);
            reliefs_added += add;
            rel
        })
        .collect();

    let pockets = part
        .pockets
        .iter()
        .map(|pk| {
            let shifted = translate_poly(&ensure_ccw(&pk.points), dx, dy);
            let (rel, add) =
                apply_corner_reliefs(&shifted, &relief.mode, relief.tool_diameter_mm, true);
            reliefs_added += add;
            PocketFeature {
                points: rel,
                depth_mm: pk.depth_mm,
                side: pk.side.clone(),
                kind: pk.kind.clone(),
            }
        })
        .collect();

    let drills = part
        .drills
        .iter()
        .map(|d| DrillFeature {
            center: [d.center[0] + dx, d.center[1] + dy],
            diameter_mm: d.diameter_mm,
            depth_mm: d.depth_mm,
            side: d.side.clone(),
        })
        .collect();

    let v_carve_contours = part
        .v_carve_contours
        .iter()
        .map(|c| translate_poly(&ensure_ccw(c), dx, dy))
        .collect();
    let surface_triangles = part
        .surface_triangles
        .iter()
        .map(|tri| {
            let mut out = *tri;
            for v in &mut out {
                v[0] += dx;
                v[1] += dy;
            }
            out
        })
        .collect();

    let (o_min, o_max) = bbox_2d(&outline_relieved);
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
        outline: translate_poly(&outline_relieved, -o_min[0], -o_min[1]),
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
    // Reserve the gap on all four sides. Padding only +X/+Y let a part placed
    // in a left/bottom split touch the previous part (d = 0 mm in produk-TA.nc).
    let used = FreeRect {
        x: used.x - gap_mm,
        y: used.y - gap_mm,
        w: used.w + 2.0 * gap_mm,
        h: used.h + 2.0 * gap_mm,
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
        let fits_raw = inst.w <= usable_w + 1e-4 && inst.h <= usable_h + 1e-4;
        let fits_rot = rotated_inst
            .as_ref()
            .is_some_and(|r| r.w <= usable_w + 1e-4 && r.h <= usable_h + 1e-4);
        if !fits_raw && !fits_rot {
            unplaced.push(format!("{} #{}", inst.name, inst.instance_index));
            continue;
        }

        let mut placed_done = false;
        for (sheet_idx, bin) in bins.iter_mut().enumerate() {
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
            if req_w <= avail_w + 1e-4 && req_h <= avail_h + 1e-4 {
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
    if parts.len() > 200
        || parts
            .iter()
            .try_fold(0usize, |sum, p| sum.checked_add(p.qty))
            > Some(500)
    {
        return Err(JobError {
            code: "invalid_parameter",
            message: "Jumlah part atau total instans terlalu banyak.",
        });
    }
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
    if !v.is_finite() || v == 0.0 {
        return "0".to_string();
    }
    let s = format!("{v:.4}");
    s.trim_end_matches('0').trim_end_matches('.').to_string()
}

pub fn build_dxf(sheets: &[SheetPlacement]) -> String {
    let mut layers = BTreeSet::new();
    layers.insert("0".to_string());
    layers.insert("SHEET_BORDER".to_string());
    layers.insert("PART_LABEL".to_string());

    for sheet in sheets {
        for piece in &sheet.pieces {
            layers.insert(format!("CUT_OUTSIDE_Z{}", fmt_num(piece.thickness_mm)));
            if !piece.through_holes.is_empty() {
                layers.insert(format!("CUT_INSIDE_Z{}", fmt_num(piece.thickness_mm)));
            }
            for pk in &piece.pockets {
                layers.insert(format!("POCKET_Z{}", fmt_num(pk.depth_mm)));
            }
            for dr in &piece.drills {
                layers.insert(format!(
                    "DRILL_D{}_Z{}",
                    fmt_num(dr.diameter_mm),
                    fmt_num(dr.depth_mm)
                ));
            }
            if !piece.v_carve_contours.is_empty() {
                layers.insert("V_CARVE".to_string());
            }
        }
    }

    let mut out = String::with_capacity(8192);
    let _ = write!(
        out,
        "0\r\nSECTION\r\n2\r\nHEADER\r\n9\r\n$ACADVER\r\n1\r\nAC1015\r\n9\r\n$INSUNITS\r\n70\r\n4\r\n0\r\nENDSEC\r\n"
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
    let mut handle = 16usize;
    for (idx, layer) in layers.iter().enumerate() {
        let color = if layer.starts_with("CUT_OUTSIDE") {
            1
        } else if layer.starts_with("POCKET") {
            3
        } else if layer.starts_with("DRILL") {
            4
        } else if layer.starts_with("V_CARVE") {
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
    handle += layers.len() + 1;
    let _ = write!(
        out,
        "0\r\nENDTAB\r\n0\r\nENDSEC\r\n0\r\nSECTION\r\n2\r\nENTITIES\r\n"
    );

    let mut sheet_offset_x = 0.0;
    for sheet in sheets {
        // Sheet boundary
        let border = [
            [sheet_offset_x, 0.0],
            [sheet_offset_x + sheet.width_mm, 0.0],
            [sheet_offset_x + sheet.width_mm, sheet.length_mm],
            [sheet_offset_x, sheet.length_mm],
        ];
        write_lwpolyline(&mut out, "SHEET_BORDER", &border, handle);
        handle += 1;

        for piece in &sheet.pieces {
            let out_layer = format!("CUT_OUTSIDE_Z{}", fmt_num(piece.thickness_mm));
            if let Some(c) = fit_circle(&piece.outline) {
                write_circle(
                    &mut out,
                    &out_layer,
                    [c.center[0] + sheet_offset_x, c.center[1]],
                    c.radius_mm,
                    handle,
                );
                handle += 1;
            } else {
                let pts = translate_poly(&piece.outline, sheet_offset_x, 0.0);
                write_lwpolyline(&mut out, &out_layer, &pts, handle);
                handle += 1;
            }

            let in_layer = format!("CUT_INSIDE_Z{}", fmt_num(piece.thickness_mm));
            for hole in &piece.through_holes {
                if let Some(c) = fit_circle(hole) {
                    write_circle(
                        &mut out,
                        &in_layer,
                        [c.center[0] + sheet_offset_x, c.center[1]],
                        c.radius_mm,
                        handle,
                    );
                } else {
                    let pts = translate_poly(hole, sheet_offset_x, 0.0);
                    write_lwpolyline(&mut out, &in_layer, &pts, handle);
                }
                handle += 1;
            }

            for pk in &piece.pockets {
                let p_layer = format!("POCKET_Z{}", fmt_num(pk.depth_mm));
                let pts = translate_poly(&pk.points, sheet_offset_x, 0.0);
                write_lwpolyline(&mut out, &p_layer, &pts, handle);
                handle += 1;
            }

            for dr in &piece.drills {
                let d_layer = format!(
                    "DRILL_D{}_Z{}",
                    fmt_num(dr.diameter_mm),
                    fmt_num(dr.depth_mm)
                );
                write_circle(
                    &mut out,
                    &d_layer,
                    [dr.center[0] + sheet_offset_x, dr.center[1]],
                    dr.diameter_mm * 0.5,
                    handle,
                );
                handle += 1;
            }

            for vc in &piece.v_carve_contours {
                let pts = translate_poly(vc, sheet_offset_x, 0.0);
                write_lwpolyline(&mut out, "V_CARVE", &pts, handle);
                handle += 1;
            }
        }
        sheet_offset_x += sheet.width_mm + 120.0;
    }

    let _ = write!(out, "0\r\nENDSEC\r\n0\r\nEOF\r\n");
    out
}

fn write_lwpolyline(out: &mut String, layer: &str, pts: &[[f64; 2]], handle: usize) {
    if pts.len() < 2 || pts.iter().any(|p| !p[0].is_finite() || !p[1].is_finite()) {
        return;
    }
    let _ = write!(
        out,
        "0\r\nLWPOLYLINE\r\n5\r\n{:X}\r\n100\r\nAcDbEntity\r\n8\r\n{}\r\n100\r\nAcDbPolyline\r\n90\r\n{}\r\n70\r\n1\r\n",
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
        "0\r\nCIRCLE\r\n5\r\n{:X}\r\n100\r\nAcDbEntity\r\n8\r\n{}\r\n100\r\nAcDbCircle\r\n10\r\n{}\r\n20\r\n{}\r\n30\r\n0\r\n40\r\n{}\r\n",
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
    fn dxf_writer_skips_degenerate_entities() {
        let mut out = String::new();
        write_lwpolyline(&mut out, "X", &[[0.0, 0.0]], 1);
        write_circle(&mut out, "X", [0.0, 0.0], -1.0, 2);
        write_circle(&mut out, "X", [0.0, 0.0], f64::NAN, 3);
        assert!(!out.contains("LWPOLYLINE"));
        assert!(!out.contains("CIRCLE"));
    }
}
