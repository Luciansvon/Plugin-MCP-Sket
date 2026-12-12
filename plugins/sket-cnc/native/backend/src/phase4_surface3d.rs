use crate::model::{SheetPlacement, Surface3dConfig, ToolSpec, ToolpathPass, ToolpathSegment};
use crate::phase2_cam25d::effective_tool;
use crate::sim_engine::tool_z_offset;

fn append_finish_row(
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

/// Generate 3D roughing (Z-level clearing) and finishing (ball-nose raster) passes for parts with surface triangles.
pub fn generate_3d_surface_passes(
    sheet: &SheetPlacement,
    side: &str,
    tools: &[ToolSpec],
    material: &str,
    cfg: &Surface3dConfig,
    safe_z: f64,
) -> Vec<ToolpathPass> {
    if !cfg.enabled {
        return Vec::new();
    }
    let rough_tool = effective_tool(tools, &cfg.roughing_tool_id, material);
    let finish_tool = effective_tool(tools, &cfg.finishing_tool_id, material);
    let mut result = Vec::new();

    for piece in &sheet.pieces {
        // `PlacedPart.surface_triangles` already follows nesting rotation,
        // translation and bottom-side mirroring; only Z needs re-basing.
        if piece.surface_triangles.is_empty() || piece.side != side {
            continue;
        }
        let mut max_z = f64::NEG_INFINITY;
        for tri in &piece.surface_triangles {
            for v in tri {
                max_z = max_z.max(v[2]);
            }
        }
        if !max_z.is_finite() {
            continue;
        }
        let tris: Vec<[[f64; 3]; 3]> = piece
            .surface_triangles
            .iter()
            .map(|tri| {
                let mut out = *tri;
                for v in &mut out {
                    v[2] = (v[2] - max_z).clamp(-piece.thickness_mm, 0.0);
                }
                out
            })
            .collect();

        let res_mm =
            (finish_tool.diameter_mm * (cfg.finishing_stepover_pct / 100.0)).clamp(0.25, 6.0);
        let count = |size: f64| {
            ((size / res_mm).ceil() as usize)
                .saturating_add(1)
                .clamp(8, 384)
        };
        let nx = count(piece.width_mm);
        let ny = count(piece.height_mm);
        let mut raw_z = vec![f64::NEG_INFINITY; nx * ny];
        let dx = piece.width_mm / (nx.saturating_sub(1).max(1) as f64);
        let dy = piece.height_mm / (ny.saturating_sub(1).max(1) as f64);

        // Rasterize only the samples inside each triangle's bounding box.
        for tri in &tris {
            let sample_bounds = |axis: usize, origin: f64, spacing: f64, count: usize| {
                let lo = tri
                    .iter()
                    .map(|p: &[f64; 3]| p[axis])
                    .fold(f64::INFINITY, f64::min);
                let hi = tri
                    .iter()
                    .map(|p: &[f64; 3]| p[axis])
                    .fold(f64::NEG_INFINITY, f64::max);
                let start = (((lo - origin) / spacing - 1e-8_f64).ceil() as usize).min(count);
                let end = (((hi - origin) / spacing + 1e-8_f64).floor() as usize).min(count - 1);
                start..=end
            };
            let xs = sample_bounds(0, piece.x_mm, dx, nx);
            for iy in sample_bounds(1, piece.y_mm, dy, ny) {
                for ix in xs.clone() {
                    let xy = [piece.x_mm + ix as f64 * dx, piece.y_mm + iy as f64 * dy];
                    if let Some(z) = barycentric_z(xy, tri) {
                        let sampled = &mut raw_z[iy * nx + ix];
                        *sampled = sampled.max(z);
                    }
                }
            }
        }
        raw_z
            .iter_mut()
            .filter(|z| !z.is_finite())
            .for_each(|z| *z = 0.0);
        let min_surf_z = raw_z.iter().copied().fold(0.0f64, f64::min);

        // Apply tool tip radius compensation (ball-nose or end-mill gouge avoidance)
        let compensate = |tool: &ToolSpec| -> Vec<f64> {
            let rad = tool.diameter_mm * 0.5;
            let cell_r_x = ((rad / dx).floor() as isize).min(nx as isize - 1);
            let cell_r_y = ((rad / dy).floor() as isize).min(ny as isize - 1);
            let mut kernel = Vec::new();
            for oy in -cell_r_y..=cell_r_y {
                for ox in -cell_r_x..=cell_r_x {
                    let distance = (ox as f64 * dx).hypot(oy as f64 * dy);
                    if distance <= rad {
                        kernel.push((ox, oy, tool_z_offset(tool, distance).unwrap_or(0.0)));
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
            let rough_grid = compensate(&rough_tool);
            let mut rough_segs = Vec::new();
            let step_z = rough_tool.pass_depth_mm.max(0.5);
            let min_rough_z = rough_grid.iter().copied().fold(0.0f64, f64::min);
            // Keep one tolerance above the deepest point so roughing does
            // not degenerate to a plunge at an isolated mesh sample.
            let max_depth = (-min_rough_z - cfg.stock_to_leave_mm - 0.05).max(0.0);
            let levels = (max_depth / step_z).ceil() as usize;
            let stride = ((rough_tool.diameter_mm * 0.45 / dy.max(0.1)).round() as usize).max(1);

            for lvl in 1..=levels {
                let z_lvl = -((max_depth * (lvl as f64) / (levels as f64)).min(max_depth));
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
                        if target_z <= z_lvl + 1e-6 {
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
                            if (x1 - x0).abs() > 0.2 {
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
                        if (x1 - x0).abs() > 0.2 {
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
        let fin_grid = compensate(&finish_tool);
        let mut fin_segs = Vec::new();
        let along_y = (cfg.raster_angle_deg - 90.0).abs() < 25.0;
        if along_y {
            for ix in 0..nx {
                let px = piece.x_mm + (ix as f64) * dx;
                let ys: Vec<usize> = if ix % 2 == 0 {
                    (0..ny).collect()
                } else {
                    (0..ny).rev().collect()
                };
                let points: Vec<_> = ys
                    .iter()
                    .map(|&iy| [px, piece.y_mm + iy as f64 * dy, fin_grid[iy * nx + ix]])
                    .collect();
                append_finish_row(&mut fin_segs, &points, &finish_tool, safe_z);
            }
        } else {
            for iy in 0..ny {
                let py = piece.y_mm + (iy as f64) * dy;
                let xs: Vec<usize> = if iy % 2 == 0 {
                    (0..nx).collect()
                } else {
                    (0..nx).rev().collect()
                };
                let points: Vec<_> = xs
                    .iter()
                    .map(|&ix| [piece.x_mm + ix as f64 * dx, py, fin_grid[iy * nx + ix]])
                    .collect();
                append_finish_row(&mut fin_segs, &points, &finish_tool, safe_z);
            }
        }

        if !fin_segs.is_empty() {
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
        }
    }
    result
}
