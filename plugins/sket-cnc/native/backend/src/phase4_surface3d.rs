use crate::model::{
    SafetyCheck, SheetPlacement, Surface3dConfig, ToolSpec, ToolpathPass, ToolpathSegment,
};
use crate::phase2_cam25d::effective_tool;
use crate::sim_engine::tool_z_offset;

fn append_finish_row(
    segments: &mut Vec<ToolpathSegment>,
    points: &[[f64; 3]],
    tool: &ToolSpec,
    safe_z: f64,
) {
    // Do not assume roughing reached a narrow valley. Keep each incremental
    // finishing cut within the selected tool's depth even on an untouched row.
    if segments.len() > 250_000 {
        return;
    }
    let deepest = points.iter().map(|p| -p[2]).fold(0.0_f64, f64::max);
    let layers = (deepest / tool.pass_depth_mm).ceil().max(1.0) as usize;
    for level in 1..=layers {
        let floor = -(level as f64) * tool.pass_depth_mm;
        let limited: Vec<_> = points
            .iter()
            .map(|p| [p[0], p[1], p[2].max(floor)])
            .collect();
        append_finish_layer(segments, &limited, tool, safe_z);
        if segments.len() > 250_000 {
            return;
        }
    }
}

fn append_finish_layer(
    segments: &mut Vec<ToolpathSegment>,
    points: &[[f64; 3]],
    tool: &ToolSpec,
    safe_z: f64,
) {
    let start = points[0];
    segments.push(ToolpathSegment {
        from: [start[0], start[1], safe_z],
        to: start,
        move_kind: "plunge".to_string(),
        feed_mm_min: tool.plunge_rate_mm_min,
    });

    let mut anchor = 0;
    let mut min_slope = f64::NEG_INFINITY;
    let mut max_slope = f64::INFINITY;
    let length = |a: [f64; 3], b: [f64; 3]| (a[0] - b[0]).hypot(a[1] - b[1]);
    let mut push_cut = |a: [f64; 3], b: [f64; 3]| {
        let dz = (b[2] - a[2]).abs();
        let feed_limit = tool.plunge_rate_mm_min * length(a, b).hypot(dz) / dz.max(1e-9);
        segments.push(ToolpathSegment {
            from: a,
            to: b,
            move_kind: "cut".to_string(),
            feed_mm_min: tool.feed_rate_mm_min.min(feed_limit),
        });
    };
    for (i, &p) in points.iter().enumerate().skip(1) {
        let dz = p[2] - points[anchor][2];
        let slope = dz / length(points[anchor], p);
        if slope < min_slope || slope > max_slope {
            push_cut(points[anchor], points[i - 1]);
            anchor = i - 1;
            min_slope = f64::NEG_INFINITY;
            max_slope = f64::INFINITY;
        }
        let d = length(points[anchor], p);
        let dz = p[2] - points[anchor][2];
        // Merge only if the chord stays at or above every sampled height
        // and leaves at most 0.006 mm of extra stock.
        min_slope = min_slope.max(dz / d);
        max_slope = max_slope.min((dz + 0.006) / d);
    }
    let end = points[points.len() - 1];
    push_cut(points[anchor], end);
    segments.push(ToolpathSegment {
        from: end,
        to: [end[0], end[1], safe_z],
        move_kind: "rapid".to_string(),
        feed_mm_min: 3000.0,
    });
}

fn barycentric_z(p: [f64; 2], tri: &[[f64; 3]; 3]) -> Option<f64> {
    let a = [tri[0][0], tri[0][1]];
    let b = [tri[1][0], tri[1][1]];
    let c = [tri[2][0], tri[2][1]];

    let v0 = [c[0] - a[0], c[1] - a[1]];
    let v1 = [b[0] - a[0], b[1] - a[1]];
    let v2 = [p[0] - a[0], p[1] - a[1]];

    // Work in a scale-free frame: large sheet coordinates otherwise cancel
    // the Gram determinant and turn a valid point into a phantom pillar.
    let scale = v0[0]
        .abs()
        .max(v0[1].abs())
        .max(v1[0].abs())
        .max(v1[1].abs())
        .max(v2[0].abs())
        .max(v2[1].abs())
        .max(1e-9);
    let v0 = [v0[0] / scale, v0[1] / scale];
    let v1 = [v1[0] / scale, v1[1] / scale];
    let v2 = [v2[0] / scale, v2[1] / scale];
    let cross = |a: [f64; 2], b: [f64; 2]| a[0].mul_add(b[1], -a[1] * b[0]);
    let denom = cross(v0, v1);
    if denom.abs() <= 8.0 * f64::EPSILON {
        return None;
    }
    let u = cross(v2, v1) / denom;
    let v = cross(v0, v2) / denom;
    if u >= -1e-8 && v >= -1e-8 && (u + v) <= 1.000_000_02 {
        let w = 1.0 - u - v;
        Some(w * tri[0][2] + v * tri[1][2] + u * tri[2][2])
    } else {
        None
    }
}

fn point_segment_distance(p: [f64; 2], a: [f64; 2], b: [f64; 2]) -> f64 {
    let dx = b[0] - a[0];
    let dy = b[1] - a[1];
    let len2 = dx * dx + dy * dy;
    if len2 <= f64::EPSILON {
        return (p[0] - a[0]).hypot(p[1] - a[1]);
    }
    let t = (((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / len2).clamp(0.0, 1.0);
    (p[0] - (a[0] + t * dx)).hypot(p[1] - (a[1] + t * dy))
}

fn inside_polygon(p: [f64; 2], polygon: &[[f64; 2]]) -> bool {
    if polygon.len() < 3 {
        return false;
    }
    let mut inside = false;
    let mut j = polygon.len() - 1;
    for i in 0..polygon.len() {
        let a = polygon[i];
        let b = polygon[j];
        if (a[1] > p[1]) != (b[1] > p[1])
            && p[0] < (b[0] - a[0]) * (p[1] - a[1]) / (b[1] - a[1]) + a[0]
        {
            inside = !inside;
        }
        j = i;
    }
    inside
}

fn footprint_inside(
    point: [f64; 2],
    polygon: &[[f64; 2]],
    holes: &[Vec<[f64; 2]>],
    radius: f64,
) -> bool {
    if !inside_polygon(point, polygon) {
        return false;
    }
    let boundary_clearance = |poly: &[[f64; 2]]| {
        (0..poly.len())
            .map(|i| point_segment_distance(point, poly[i], poly[(i + 1) % poly.len()]))
            .fold(f64::INFINITY, f64::min)
    };
    for hole in holes {
        if inside_polygon(point, hole) || boundary_clearance(hole) <= radius + 1e-8 {
            return false;
        }
    }
    true
}

fn footprint_segment_inside(
    a: [f64; 2],
    b: [f64; 2],
    polygon: &[[f64; 2]],
    holes: &[Vec<[f64; 2]>],
    radius: f64,
) -> bool {
    let steps = ((b[0] - a[0]).hypot(b[1] - a[1]) / 0.25).ceil().max(1.0) as usize;
    (0..=steps).all(|i| {
        let t = i as f64 / steps as f64;
        footprint_inside(
            [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t],
            polygon,
            holes,
            radius,
        )
    })
}

/// A tapered ball only cuts with its tip radius at the surface, so stepover must
/// follow that radius instead of the full shank diameter (which leaves ridges).
fn rough_stepover_mm(tool: &ToolSpec) -> f64 {
    if tool.tool_type == "tapered_ball" && tool.tip_radius_mm > 0.0 {
        (2.0 * tool.tip_radius_mm * (tool.stepover_pct / 100.0))
            .clamp(0.1, 2.0 * tool.tip_radius_mm)
    } else {
        (tool.diameter_mm * (tool.stepover_pct / 100.0).clamp(0.01, 1.0)).min(tool.diameter_mm)
    }
}

/// Generate 3D roughing (Z-level clearing) and finishing (ball-nose raster) passes for parts with surface triangles.
#[cfg(test)]
pub fn generate_3d_surface_passes(
    sheet: &SheetPlacement,
    side: &str,
    tools: &[ToolSpec],
    material: &str,
    cfg: &Surface3dConfig,
    safe_z: f64,
) -> Vec<ToolpathPass> {
    let mut ignored_checks = Vec::new();
    generate_3d_checked(
        sheet,
        side,
        tools,
        material,
        cfg,
        safe_z,
        &mut ignored_checks,
    )
}

/// Checked entry point for callers that can return diagnostics with the generated paths.
/// Invalid or over-budget geometry fails closed: no 3D passes are emitted.
pub fn generate_3d_checked(
    sheet: &SheetPlacement,
    side: &str,
    tools: &[ToolSpec],
    material: &str,
    cfg: &Surface3dConfig,
    safe_z: f64,
    safety: &mut Vec<SafetyCheck>,
) -> Vec<ToolpathPass> {
    if !cfg.enabled {
        return Vec::new();
    }
    let fail = |safety: &mut Vec<SafetyCheck>, code: &str, message: String| {
        safety.push(SafetyCheck {
            level: "error".to_string(),
            code: code.to_string(),
            message,
        });
    };
    if !safe_z.is_finite() || !cfg.stock_to_leave_mm.is_finite() || cfg.stock_to_leave_mm < 0.0 {
        fail(
            safety,
            "S3D_INVALID_CONFIG",
            "safe Z and stock-to-leave must be finite; stock-to-leave cannot be negative"
                .to_string(),
        );
        return Vec::new();
    }
    if !cfg.finishing_stepover_pct.is_finite()
        || cfg.finishing_stepover_pct <= 0.0
        || cfg.finishing_stepover_pct > 100.0
        || !cfg.raster_angle_deg.is_finite()
    {
        fail(
            safety,
            "S3D_INVALID_CONFIG",
            "finishing stepover must be in (0, 100] percent and raster angle must be finite"
                .to_string(),
        );
        return Vec::new();
    }
    let rough_tool = effective_tool(tools, &cfg.roughing_tool_id, material);
    let finish_tool = effective_tool(tools, &cfg.finishing_tool_id, material);
    for (name, tool) in [("roughing", &rough_tool), ("finishing", &finish_tool)] {
        if !tool.diameter_mm.is_finite()
            || tool.diameter_mm <= 0.0
            || !tool.flute_length_mm.is_finite()
            || tool.flute_length_mm <= 0.0
            || !tool.pass_depth_mm.is_finite()
            || tool.pass_depth_mm <= 0.0
            || !tool.feed_rate_mm_min.is_finite()
            || tool.feed_rate_mm_min <= 0.0
            || !tool.plunge_rate_mm_min.is_finite()
            || tool.plunge_rate_mm_min <= 0.0
            || tool_z_offset(tool, 0.0).is_none()
        {
            fail(
                safety,
                "S3D_INVALID_TOOL",
                format!(
                    "{name} tool has unusable diameter, flute length, pass depth, feed, plunge rate, or tip geometry"
                ),
            );
            return Vec::new();
        }
    }
    let mut result = Vec::new();

    for piece in &sheet.pieces {
        // `PlacedPart.surface_triangles` already follows nesting rotation,
        // translation and bottom-side mirroring; only Z needs re-basing.
        if piece.surface_triangles.is_empty() || piece.side != side {
            continue;
        }
        if !piece.width_mm.is_finite()
            || piece.width_mm <= 0.0
            || !piece.height_mm.is_finite()
            || piece.height_mm <= 0.0
            || !piece.thickness_mm.is_finite()
            || piece.thickness_mm <= 0.0
            || !piece.x_mm.is_finite()
            || !piece.y_mm.is_finite()
        {
            fail(
                safety,
                "S3D_INVALID_DIMENSIONS",
                format!("part {} has invalid dimensions or placement", piece.part_id),
            );
            return Vec::new();
        }
        let mut tris = Vec::with_capacity(piece.surface_triangles.len());
        for tri in &piece.surface_triangles {
            if tri.iter().flatten().any(|v| !v.is_finite()) {
                fail(
                    safety,
                    "S3D_INVALID_SURFACE",
                    format!(
                        "part {} contains non-finite triangle coordinates",
                        piece.part_id
                    ),
                );
                return Vec::new();
            }
            // Scanner coordinates are already relative to stock-top Z=0. Keep that datum;
            // re-basing by max_z would lift wholly-negative relief into the stock surface.
            if tri
                .iter()
                .any(|v| v[2] > 1e-6 || v[2] < -piece.thickness_mm - 1e-6)
            {
                safety.push(SafetyCheck {
                    level: "warning".to_string(),
                    code: "S3D_Z_CLAMPED".to_string(),
                    message: format!(
                        "part {} has surface Z outside stock [-{:.3}, 0] mm; values were clamped",
                        piece.part_id, piece.thickness_mm
                    ),
                });
            }
            let mut out = *tri;
            for v in &mut out {
                v[2] = v[2].clamp(-piece.thickness_mm, 0.0);
            }
            tris.push(out);
        }

        // Limit both requested stepover and spacing along each raster. Do not cap a
        // coarse grid silently: if the bounded work budget cannot honor this spacing,
        // report an error and return no partial surface job.
        let tip_diameter = if finish_tool.tool_type == "tapered_ball" {
            2.0 * finish_tool.tip_radius_mm
        } else {
            finish_tool.diameter_mm
        };
        let res_mm = (tip_diameter * cfg.finishing_stepover_pct / 100.0).min(1.0);
        let count = |size: f64| ((size / res_mm).ceil() as usize).saturating_add(1).max(2);
        let nx = count(piece.width_mm);
        let ny = count(piece.height_mm);
        const MAX_GRID_CELLS: usize = 8_000_000;
        let Some(cells) = nx.checked_mul(ny) else {
            fail(
                safety,
                "S3D_GRID_BUDGET",
                format!("part {} surface grid size overflowed", piece.part_id),
            );
            return Vec::new();
        };
        if cells > MAX_GRID_CELLS {
            fail(
                safety,
                "S3D_GRID_BUDGET",
                format!(
                    "part {} needs {cells} grid cells, exceeding the {MAX_GRID_CELLS} cell safety budget at {:.3} mm spacing",
                    piece.part_id, res_mm
                ),
            );
            return Vec::new();
        }
        let mut raw_z = vec![f64::NEG_INFINITY; nx * ny];
        let dx = piece.width_mm / (nx.saturating_sub(1).max(1) as f64);
        let dy = piece.height_mm / (ny.saturating_sub(1).max(1) as f64);

        let mut raster_work = 0usize;
        // The maximum of a plane clipped to a cell is attained at a
        // triangle vertex, a cell corner or an edge/grid intersection.
        // Sampling just the centre can erase a narrow ridge completely.
        for tri in &tris {
            let origin = [piece.x_mm, piece.y_mm];
            let spacing = [dx, dy];
            let last = [nx - 1, ny - 1];
            let cell = |p: [f64; 3], axis: usize| {
                (((p[axis] - origin[axis]) / spacing[axis]).round() as usize).min(last[axis])
            };
            let range = |axis| {
                let ids = tri.map(|p| cell(p, axis));
                *ids.iter().min().unwrap()..=*ids.iter().max().unwrap()
            };
            let xs = range(0);
            let ys = range(1);
            raster_work =
                raster_work.saturating_add(xs.clone().count().saturating_mul(ys.clone().count()));
            if raster_work > 40_000_000 {
                fail(
                    safety,
                    "S3D_GRID_BUDGET",
                    "Terlalu banyak segitiga bertumpuk.".into(),
                );
                return Vec::new();
            }
            for iy in ys {
                for ix in xs.clone() {
                    let sample = &mut raw_z[iy * nx + ix];
                    for x in [ix as f64 - 0.5, ix as f64 + 0.5] {
                        for y in [iy as f64 - 0.5, iy as f64 + 0.5] {
                            let xy = [origin[0] + dx * x, origin[1] + dy * y];
                            if let Some(z) = barycentric_z(xy, tri) {
                                *sample = sample.max(z);
                            }
                        }
                    }
                }
            }
            for (&a, &b) in tri.iter().zip(tri.iter().cycle().skip(1)) {
                let idx = cell(a, 1) * nx + cell(a, 0);
                raw_z[idx] = raw_z[idx].max(a[2]);
                for axis in 0..2 {
                    let start = cell(a, axis);
                    let end = cell(b, axis);
                    for i in start.min(end)..start.max(end) {
                        let bound = origin[axis] + (i as f64 + 0.5) * spacing[axis];
                        let t = ((bound - a[axis]) / (b[axis] - a[axis])).clamp(0., 1.);
                        let p = std::array::from_fn(|k| a[k] + t * (b[k] - a[k]));
                        let other = cell(p, 1 - axis);
                        for j in [i, i + 1] {
                            let idx = if axis == 0 {
                                other * nx + j
                            } else {
                                j * nx + other
                            };
                            raw_z[idx] = raw_z[idx].max(p[2]);
                        }
                    }
                }
            }
        }
        raw_z
            .iter_mut()
            .filter(|z| !z.is_finite())
            .for_each(|z| *z = 0.0);
        let min_surf_z = raw_z.iter().copied().fold(0.0f64, f64::min);

        let fallback_outline = [
            [piece.x_mm, piece.y_mm],
            [piece.x_mm + piece.width_mm, piece.y_mm],
            [piece.x_mm + piece.width_mm, piece.y_mm + piece.height_mm],
            [piece.x_mm, piece.y_mm + piece.height_mm],
        ];
        let outline = if piece.outline.len() >= 3 {
            &piece.outline[..]
        } else {
            &fallback_outline[..]
        };
        if outline.iter().flatten().any(|v| !v.is_finite()) {
            fail(
                safety,
                "S3D_INVALID_OUTLINE",
                format!(
                    "part {} outline contains non-finite coordinates",
                    piece.part_id
                ),
            );
            return Vec::new();
        }

        let extra = 0.5 * dx.hypot(dy) + dx.max(dy) * 0.5;
        let largest = rough_tool.diameter_mm.max(finish_tool.diameter_mm) * 0.5
            + extra
            + cfg.stock_to_leave_mm;
        let work =
            cells as f64 * (2.0 * (largest / dx).ceil() + 1.) * (2.0 * (largest / dy).ceil() + 1.);
        let layers = (-min_surf_z / finish_tool.pass_depth_mm.min(rough_tool.pass_depth_mm))
            .ceil()
            .max(1.);
        if work > 500_000_000. || layers > 4096. || cells as f64 * layers > 40_000_000. {
            fail(
                safety,
                "S3D_GRID_BUDGET",
                "Beban kompensasi atau jumlah lapisan relief terlalu besar.".into(),
            );
            return Vec::new();
        }
        // Apply tool tip radius compensation (ball-nose or end-mill gouge avoidance)
        let compensate = |tool: &ToolSpec, stock: f64| -> Vec<f64> {
            let rad = tool.diameter_mm * 0.5;
            let cell_r_x = (((rad + extra + stock) / dx).ceil() as isize).min(nx as isize - 1);
            let cell_r_y = (((rad + extra + stock) / dy).ceil() as isize).min(ny as isize - 1);
            let mut kernel = Vec::new();
            for oy in -cell_r_y..=cell_r_y {
                for ox in -cell_r_x..=cell_r_x {
                    // A grid sample stands for its whole cell. Include its cell half-diagonal
                    // in the footprint test, then use the nearest possible radius for a
                    // conservative tool-height offset.
                    let center_distance = (ox as f64 * dx).hypot(oy as f64 * dy);
                    let nearest = (center_distance - extra - stock).max(0.0);
                    if nearest <= rad {
                        if let Some(offset) = tool_z_offset(tool, nearest) {
                            kernel.push((ox, oy, offset));
                        }
                    }
                }
            }
            let mut out = vec![0.0f64; nx * ny];
            for iy in 0..ny {
                for ix in 0..nx {
                    let mut z_safe = raw_z[iy * nx + ix];
                    for &(ox, oy, offset) in &kernel {
                        let sx = ix as isize + ox;
                        let sy = iy as isize + oy;
                        if sx < 0 || sy < 0 || sx >= nx as isize || sy >= ny as isize {
                            continue;
                        }
                        let sample_z = raw_z[(sy as usize) * nx + (sx as usize)];
                        z_safe = z_safe.max(sample_z - offset);
                    }
                    out[iy * nx + ix] = z_safe.clamp(-piece.thickness_mm, 0.0);
                }
            }
            out
        };

        // 1. 3D Roughing Pass
        if min_surf_z < -0.2 {
            let rough_grid = compensate(&rough_tool, cfg.stock_to_leave_mm);
            let mut rough_segs = Vec::new();
            let step_z = rough_tool.pass_depth_mm;
            let min_rough_z = rough_grid.iter().copied().fold(0.0f64, f64::min);
            // Keep one tolerance above the deepest point so roughing does
            // not degenerate to a plunge at an isolated mesh sample.
            let max_depth = (-min_rough_z - cfg.stock_to_leave_mm - 0.05).max(0.0);
            let levels = (max_depth / step_z).ceil() as usize;
            let rough_stepover = rough_stepover_mm(&rough_tool);
            let stride = ((rough_stepover / dy.max(1e-9)).floor() as usize).max(1);

            for lvl in 1..=levels {
                if rough_segs.len() > 250_000 {
                    fail(
                        safety,
                        "S3D_GRID_BUDGET",
                        "Lintasan kasar terlalu besar.".into(),
                    );
                    return Vec::new();
                }
                let z_lvl = -((step_z * lvl as f64).min(max_depth));
                for (row_idx, iy) in (0..ny).step_by(stride).enumerate() {
                    let py = piece.y_mm + (iy as f64) * dy;
                    let mut span_start: Option<usize> = None;
                    let xs: Vec<usize> = if row_idx % 2 == 0 {
                        (0..nx).collect()
                    } else {
                        (0..nx).rev().collect()
                    };
                    for ix in xs {
                        let target_z = (rough_grid[iy * nx + ix] + cfg.stock_to_leave_mm).min(0.0);
                        let px = piece.x_mm + ix as f64 * dx;
                        let inside = footprint_inside(
                            [px, py],
                            outline,
                            &piece.through_holes,
                            rough_tool.diameter_mm * 0.5,
                        );
                        if inside && target_z <= z_lvl + 1e-6 {
                            if span_start.is_none() {
                                span_start = Some(ix);
                            }
                        } else if let Some(sx) = span_start.take() {
                            let x0 = piece.x_mm + (sx as f64) * dx;
                            // Stop before the first solid cell, never inside it.
                            let ex = if row_idx % 2 == 0 {
                                ix.saturating_sub(1)
                            } else {
                                (ix + 1).min(nx - 1)
                            };
                            let x1 = piece.x_mm + (ex as f64) * dx;
                            let segments_inside = footprint_segment_inside(
                                [x0, py],
                                [x1, py],
                                outline,
                                &piece.through_holes,
                                rough_tool.diameter_mm * 0.5,
                            );
                            if segments_inside && (x1 - x0).abs() > 0.2 {
                                rough_segs.push(ToolpathSegment {
                                    from: [x0, py, safe_z],
                                    to: [x0, py, z_lvl],
                                    move_kind: "plunge".to_string(),
                                    feed_mm_min: rough_tool.plunge_rate_mm_min,
                                });
                                rough_segs.push(ToolpathSegment {
                                    from: [x0, py, z_lvl],
                                    to: [x1, py, z_lvl],
                                    move_kind: "cut".to_string(),
                                    feed_mm_min: rough_tool.feed_rate_mm_min,
                                });
                                rough_segs.push(ToolpathSegment {
                                    from: [x1, py, z_lvl],
                                    to: [x1, py, safe_z],
                                    move_kind: "rapid".to_string(),
                                    feed_mm_min: 3000.0,
                                });
                            }
                        }
                    }
                    if let Some(sx) = span_start {
                        let ex = if row_idx % 2 == 0 { nx - 1 } else { 0 };
                        let x0 = piece.x_mm + (sx as f64) * dx;
                        let x1 = piece.x_mm + (ex as f64) * dx;
                        let segments_inside = footprint_segment_inside(
                            [x0, py],
                            [x1, py],
                            outline,
                            &piece.through_holes,
                            rough_tool.diameter_mm * 0.5,
                        );
                        if segments_inside && (x1 - x0).abs() > 0.2 {
                            rough_segs.push(ToolpathSegment {
                                from: [x0, py, safe_z],
                                to: [x0, py, z_lvl],
                                move_kind: "plunge".to_string(),
                                feed_mm_min: rough_tool.plunge_rate_mm_min,
                            });
                            rough_segs.push(ToolpathSegment {
                                from: [x0, py, z_lvl],
                                to: [x1, py, z_lvl],
                                move_kind: "cut".to_string(),
                                feed_mm_min: rough_tool.feed_rate_mm_min,
                            });
                            rough_segs.push(ToolpathSegment {
                                from: [x1, py, z_lvl],
                                to: [x1, py, safe_z],
                                move_kind: "rapid".to_string(),
                                feed_mm_min: 3000.0,
                            });
                        }
                    }
                }
            }
            if !rough_segs.is_empty() {
                let min_cut_z = rough_segs
                    .iter()
                    .filter(|s| s.move_kind != "rapid")
                    .map(|s| s.from[2].min(s.to[2]))
                    .fold(0.0f64, f64::min);
                if -min_cut_z > rough_tool.flute_length_mm + 1e-6 {
                    fail(
                        safety,
                        "S3D_FLUTE_REACH_INSUFFICIENT",
                        format!(
                            "Kikis kasar 3D {} sedalam {:.2} mm melebihi panjang flute pisau {} ({:.2} mm).",
                            piece.name, -min_cut_z, rough_tool.name, rough_tool.flute_length_mm
                        ),
                    );
                    return Vec::new();
                }
                result.push(ToolpathPass {
                    id: format!(
                        "3d_rough_s{}_{side}_{}_{}",
                        sheet.sheet_index, piece.part_id, piece.instance_index
                    ),
                    sheet_index: sheet.sheet_index,
                    side: side.to_string(),
                    operation: "surface_3d_roughing".to_string(),
                    label: format!("Kikis Kasar 3D {}", piece.name),
                    tool_id: rough_tool.id.clone(),
                    tool_number: rough_tool.number,
                    tool_name: rough_tool.name.clone(),
                    spindle_rpm: rough_tool.spindle_rpm,
                    segments: rough_segs,
                });
            }
        }

        // 2. 3D Finishing Pass (raster along X or Y depending on raster_angle_deg)
        let fin_grid = compensate(&finish_tool, 0.);
        let mut fin_segs = Vec::new();
        let along_y = (cfg.raster_angle_deg - 90.0).abs() < 25.0;
        // Only axis-aligned rasters are currently implemented. A non-cardinal angle
        // is not silently interpreted as horizontal: make the chosen axis explicit.
        let angle = cfg.raster_angle_deg.rem_euclid(180.0);
        if angle > 25.0 && (angle - 90.0).abs() > 25.0 {
            fail(
                safety,
                "S3D_RASTER_ANGLE_UNSUPPORTED",
                format!(
                    "part {} requests {:.2} degree raster; only 0 or 90 degree rasters are supported",
                    piece.part_id, angle
                ),
            );
            return Vec::new();
        }
        if along_y {
            for ix in 0..nx {
                let px = piece.x_mm + (ix as f64) * dx;
                let ys: Vec<usize> = if ix % 2 == 0 {
                    (0..ny).collect()
                } else {
                    (0..ny).rev().collect()
                };
                let mut run = Vec::new();
                for &iy in &ys {
                    let point = [px, piece.y_mm + iy as f64 * dy, fin_grid[iy * nx + ix]];
                    if footprint_inside(
                        [point[0], point[1]],
                        outline,
                        &piece.through_holes,
                        finish_tool.diameter_mm * 0.5,
                    ) {
                        if run.last().is_none_or(|last: &[f64; 3]| {
                            footprint_segment_inside(
                                [last[0], last[1]],
                                [point[0], point[1]],
                                outline,
                                &piece.through_holes,
                                finish_tool.diameter_mm * 0.5,
                            )
                        }) {
                            run.push(point);
                        } else {
                            if run.len() >= 2 {
                                append_finish_row(&mut fin_segs, &run, &finish_tool, safe_z);
                            }
                            run.clear();
                            run.push(point);
                        }
                    } else if run.len() >= 2 {
                        append_finish_row(&mut fin_segs, &run, &finish_tool, safe_z);
                        run.clear();
                    } else {
                        run.clear();
                    }
                }
                if run.len() >= 2 {
                    append_finish_row(&mut fin_segs, &run, &finish_tool, safe_z);
                }
            }
        } else {
            for iy in 0..ny {
                let py = piece.y_mm + (iy as f64) * dy;
                let xs: Vec<usize> = if iy % 2 == 0 {
                    (0..nx).collect()
                } else {
                    (0..nx).rev().collect()
                };
                let mut run = Vec::new();
                for &ix in &xs {
                    let point = [piece.x_mm + ix as f64 * dx, py, fin_grid[iy * nx + ix]];
                    if footprint_inside(
                        [point[0], point[1]],
                        outline,
                        &piece.through_holes,
                        finish_tool.diameter_mm * 0.5,
                    ) {
                        if run.last().is_none_or(|last: &[f64; 3]| {
                            footprint_segment_inside(
                                [last[0], last[1]],
                                [point[0], point[1]],
                                outline,
                                &piece.through_holes,
                                finish_tool.diameter_mm * 0.5,
                            )
                        }) {
                            run.push(point);
                        } else {
                            if run.len() >= 2 {
                                append_finish_row(&mut fin_segs, &run, &finish_tool, safe_z);
                            }
                            run.clear();
                            run.push(point);
                        }
                    } else if run.len() >= 2 {
                        append_finish_row(&mut fin_segs, &run, &finish_tool, safe_z);
                        run.clear();
                    } else {
                        run.clear();
                    }
                }
                if run.len() >= 2 {
                    append_finish_row(&mut fin_segs, &run, &finish_tool, safe_z);
                }
            }
        }

        if fin_segs.len() > 250_000 {
            fail(
                safety,
                "S3D_GRID_BUDGET",
                "Hasil relief melampaui batas segmen.".into(),
            );
            return Vec::new();
        }
        if !fin_segs.is_empty() {
            let min_cut_z = fin_segs
                .iter()
                .filter(|s| s.move_kind != "rapid")
                .map(|s| s.from[2].min(s.to[2]))
                .fold(0.0f64, f64::min);
            if -min_cut_z > finish_tool.flute_length_mm + 1e-6 {
                fail(
                    safety,
                    "S3D_FLUTE_REACH_INSUFFICIENT",
                    format!(
                        "Perapian akhir 3D {} sedalam {:.2} mm melebihi panjang flute pisau {} ({:.2} mm).",
                        piece.name, -min_cut_z, finish_tool.name, finish_tool.flute_length_mm
                    ),
                );
                return Vec::new();
            }
            result.push(ToolpathPass {
                id: format!(
                    "3d_finish_s{}_{side}_{}_{}",
                    sheet.sheet_index, piece.part_id, piece.instance_index
                ),
                sheet_index: sheet.sheet_index,
                side: side.to_string(),
                operation: "surface_3d_finishing".to_string(),
                label: format!("Perapian Akhir 3D {}", piece.name),
                tool_id: finish_tool.id.clone(),
                tool_number: finish_tool.number,
                tool_name: finish_tool.name.clone(),
                spindle_rpm: finish_tool.spindle_rpm,
                segments: fin_segs,
            });
        } else {
            fail(
                safety,
                "S3D_NO_FINISH_PATH",
                format!(
                    "part {} has no safe finishing raster inside its outline and tool-accessible area",
                    piece.part_id
                ),
            );
            return Vec::new();
        }
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::{PlacedPart, SheetPlacement};
    use crate::phase2_cam25d::default_tools;

    fn fixture(width: f64, height: f64, triangles: Vec<[[f64; 3]; 3]>) -> SheetPlacement {
        SheetPlacement {
            sheet_index: 0,
            width_mm: width,
            length_mm: height,
            efficiency_pct: 100.0,
            waste_pct: 0.0,
            pieces: vec![PlacedPart {
                part_id: "surface-test".into(),
                instance_index: 0,
                name: "surface test".into(),
                sheet_index: 0,
                x_mm: 0.0,
                y_mm: 0.0,
                width_mm: width,
                height_mm: height,
                rotated: false,
                thickness_mm: 18.0,
                side: "top".into(),
                outline: vec![[0.0, 0.0], [width, 0.0], [width, height], [0.0, height]],
                through_holes: vec![],
                pockets: vec![],
                drills: vec![],
                v_carve_contours: vec![],
                surface_triangles: triangles,
                circle_outlines: vec![],
            }],
        }
    }

    fn config() -> Surface3dConfig {
        Surface3dConfig {
            enabled: true,
            roughing_tool_id: "endmill_6".into(),
            finishing_tool_id: "ball_6".into(),
            stock_to_leave_mm: 0.8,
            finishing_stepover_pct: 15.0,
            raster_angle_deg: 0.0,
        }
    }

    #[test]
    fn tapered_ball_rough_stepover_follows_tip_radius_not_shank() {
        let tools = default_tools();
        let taper = tools.iter().find(|t| t.id == "taper_ball_r1").unwrap();
        let step = rough_stepover_mm(taper);
        assert!(
            (step - 2.0 * taper.tip_radius_mm * taper.stepover_pct / 100.0).abs() < 1e-9,
            "stepover {step} tidak memakai tip radius"
        );
        assert!(step <= 2.0 * taper.tip_radius_mm);
        let endmill = tools.iter().find(|t| t.id == "endmill_6").unwrap();
        assert!((rough_stepover_mm(endmill) - endmill.diameter_mm * 0.45).abs() < 1e-9);
    }

    #[test]
    fn all_negative_surface_keeps_stock_top_datum() {
        let sheet = fixture(
            40.0,
            30.0,
            vec![
                [[0.0, 0.0, -3.0], [40.0, 0.0, -3.0], [40.0, 30.0, -3.0]],
                [[0.0, 0.0, -3.0], [40.0, 30.0, -3.0], [0.0, 30.0, -3.0]],
            ],
        );
        let passes =
            generate_3d_surface_passes(&sheet, "top", &default_tools(), "softwood", &config(), 5.0);
        let finish = passes
            .iter()
            .find(|p| p.operation == "surface_3d_finishing")
            .unwrap();
        assert!(
            finish
                .segments
                .iter()
                .filter(|s| s.move_kind == "cut")
                .all(|s| s.from[2] < -1.0 && s.to[2] < -1.0)
        );
    }

    #[test]
    fn invalid_raster_angle_fails_closed_with_diagnostic() {
        let sheet = fixture(
            40.0,
            30.0,
            vec![[[0.0, 0.0, -3.0], [40.0, 0.0, -3.0], [40.0, 30.0, -3.0]]],
        );
        let mut cfg = config();
        cfg.raster_angle_deg = 45.0;
        let mut checks = Vec::new();
        let passes = generate_3d_checked(
            &sheet,
            "top",
            &default_tools(),
            "softwood",
            &cfg,
            5.0,
            &mut checks,
        );
        assert!(passes.is_empty());
        assert!(
            checks
                .iter()
                .any(|c| c.code == "S3D_RASTER_ANGLE_UNSUPPORTED" && c.level == "error")
        );
    }

    #[test]
    fn degenerate_triangles_do_not_create_non_finite_paths() {
        let sheet = fixture(
            40.0,
            30.0,
            vec![[[5.0, 5.0, -2.0], [5.0, 5.0, -4.0], [5.0, 5.0, -1.0]]],
        );
        let passes =
            generate_3d_surface_passes(&sheet, "top", &default_tools(), "softwood", &config(), 5.0);
        assert!(
            passes.iter().flat_map(|p| &p.segments).all(|s| s
                .from
                .iter()
                .chain(&s.to)
                .all(|v| v.is_finite()))
        );
    }

    #[test]
    fn grid_budget_returns_error_without_partial_passes() {
        let sheet = fixture(
            1200.0,
            2000.0,
            vec![[
                [0.0, 0.0, -2.0],
                [1200.0, 0.0, -2.0],
                [1200.0, 2000.0, -2.0],
            ]],
        );
        let mut cfg = config();
        cfg.finishing_stepover_pct = 1.0;
        let mut checks = Vec::new();
        let passes = generate_3d_checked(
            &sheet,
            "top",
            &default_tools(),
            "softwood",
            &cfg,
            5.0,
            &mut checks,
        );
        assert!(passes.is_empty());
        assert!(checks.iter().any(|c| c.code == "S3D_GRID_BUDGET"));
    }

    #[test]
    fn wide_four_mm_ridge_is_represented_by_the_ball_tool_footprint() {
        let mut triangles = Vec::new();
        let profile = [
            (0.0, -1.433),
            (608.0, -1.433),
            (612.0, 0.0),
            (1200.0, -1.433),
        ];
        for pair in profile.windows(2) {
            let (x0, z0) = pair[0];
            let (x1, z1) = pair[1];
            triangles.push([[x0, 0.0, z0], [x1, 0.0, z1], [x1, 50.0, z1]]);
            triangles.push([[x0, 0.0, z0], [x1, 50.0, z1], [x0, 50.0, z0]]);
        }
        let sheet = fixture(1200.0, 50.0, triangles);
        let passes =
            generate_3d_surface_passes(&sheet, "top", &default_tools(), "softwood", &config(), 5.0);
        let finish = passes
            .iter()
            .find(|p| p.operation == "surface_3d_finishing")
            .unwrap();
        let ridge_contact = finish
            .segments
            .iter()
            .filter(|s| s.move_kind == "cut")
            .filter(|s| {
                (s.from[1] - 25.0).abs() < 0.6
                    && (s.to[1] - 25.0).abs() < 0.6
                    && (s.from[0] - 610.0) * (s.to[0] - 610.0) <= 0.0
            })
            .map(|s| {
                let t = (610.0 - s.from[0]) / (s.to[0] - s.from[0]);
                let tip_z = s.from[2] + t * (s.to[2] - s.from[2]);
                tip_z
                    + tool_z_offset(
                        &default_tools()
                            .into_iter()
                            .find(|tool| tool.id == "ball_6")
                            .unwrap(),
                        2.0,
                    )
                    .unwrap()
            })
            .fold(f64::NEG_INFINITY, f64::max);
        assert!(
            ridge_contact >= -0.05,
            "ridge cutter envelope fell below ridge by {:.3} mm",
            -ridge_contact
        );
    }

    #[test]
    fn deep_relief_exceeding_flute_length_fails_closed() {
        let sheet = fixture(
            40.0,
            30.0,
            vec![
                [[0.0, 0.0, -25.0], [40.0, 0.0, -25.0], [40.0, 30.0, -25.0]],
                [[0.0, 0.0, -25.0], [40.0, 30.0, -25.0], [0.0, 30.0, -25.0]],
            ],
        );
        let mut tools = default_tools();
        for id in ["endmill_6", "ball_6"] {
            let t = tools.iter_mut().find(|t| t.id == id).unwrap();
            t.flute_length_mm = 12.0;
        }
        let mut checks = Vec::new();
        let passes = generate_3d_checked(
            &sheet,
            "top",
            &tools,
            "softwood",
            &config(),
            5.0,
            &mut checks,
        );
        assert!(passes.is_empty());
        assert!(
            checks
                .iter()
                .any(|c| c.code == "S3D_FLUTE_REACH_INSUFFICIENT" && c.level == "error"),
            "expected S3D_FLUTE_REACH_INSUFFICIENT, got: {checks:?}"
        );
    }
}
