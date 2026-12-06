use crate::geom2d::dist;
use crate::model::{
    PartSpec, SheetPlacement, SimulationGrid, Surface3dConfig, ToolSpec, ToolpathPass,
    ToolpathSegment,
};
use crate::phase2_cam25d::effective_tool;

fn barycentric_z(p: [f64; 2], tri: &[[f64; 3]; 3]) -> Option<f64> {
    let a = [tri[0][0], tri[0][1]];
    let b = [tri[1][0], tri[1][1]];
    let c = [tri[2][0], tri[2][1]];

    let v0 = [c[0] - a[0], c[1] - a[1]];
    let v1 = [b[0] - a[0], b[1] - a[1]];
    let v2 = [p[0] - a[0], p[1] - a[1]];

    let dot00 = v0[0] * v0[0] + v0[1] * v0[1];
    let dot01 = v0[0] * v1[0] + v0[1] * v1[1];
    let dot02 = v0[0] * v2[0] + v0[1] * v2[1];
    let dot11 = v1[0] * v1[0] + v1[1] * v1[1];
    let dot12 = v1[0] * v2[0] + v1[1] * v2[1];

    let denom = dot00 * dot11 - dot01 * dot01;
    if denom.abs() <= 1e-9 {
        return None;
    }
    let inv = 1.0 / denom;
    let u = (dot11 * dot02 - dot01 * dot12) * inv;
    let v = (dot00 * dot12 - dot01 * dot02) * inv;
    if u >= -1e-4 && v >= -1e-4 && (u + v) <= 1.0002 {
        let w = 1.0 - u - v;
        Some(w * tri[0][2] + v * tri[1][2] + u * tri[2][2])
    } else {
        None
    }
}

/// Generate 3D roughing (Z-level clearing) and finishing (ball-nose raster) passes for parts with surface triangles.
pub fn generate_3d_surface_passes(
    parts: &[PartSpec],
    sheet: &SheetPlacement,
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
        let Some(src_part) = parts.iter().find(|p| p.id == piece.part_id) else {
            continue;
        };
        if src_part.surface_triangles.is_empty() {
            continue;
        }

        // Normalize triangle XY into placed piece coordinate frame and Z relative to stock top (Z=0)
        let mut min_x = f64::INFINITY;
        let mut min_y = f64::INFINITY;
        let mut max_z = f64::NEG_INFINITY;
        for tri in &src_part.surface_triangles {
            for v in tri {
                min_x = min_x.min(v[0]);
                min_y = min_y.min(v[1]);
                max_z = max_z.max(v[2]);
            }
        }
        let tris: Vec<[[f64; 3]; 3]> = src_part
            .surface_triangles
            .iter()
            .map(|tri| {
                let mut out = *tri;
                for v in &mut out {
                    v[0] = v[0] - min_x + piece.x_mm;
                    v[1] = v[1] - min_y + piece.y_mm;
                    // Map highest Z point to 0.0 (top of stock), deeper points negative
                    v[2] = (v[2] - max_z).clamp(-piece.thickness_mm, 0.0);
                }
                out
            })
            .collect();

        // Build heightmap grid over piece footprint (capped at 96x96 per piece for speed)
        let res_mm = (finish_tool.diameter_mm * (cfg.finishing_stepover_pct / 100.0)).clamp(0.8, 6.0);
        let nx = ((piece.width_mm / res_mm).ceil() as usize).clamp(8, 96);
        let ny = ((piece.height_mm / res_mm).ceil() as usize).clamp(8, 96);
        let mut raw_z = vec![0.0f64; nx * ny];
        let dx = piece.width_mm / (nx.saturating_sub(1).max(1) as f64);
        let dy = piece.height_mm / (ny.saturating_sub(1).max(1) as f64);

        let mut min_surf_z = 0.0f64;
        for iy in 0..ny {
            let py = piece.y_mm + (iy as f64) * dy;
            for ix in 0..nx {
                let px = piece.x_mm + (ix as f64) * dx;
                let mut best_z = f64::NEG_INFINITY;
                for tri in &tris {
                    if let Some(z) = barycentric_z([px, py], tri) {
                        best_z = best_z.max(z);
                    }
                }
                let final_z = if best_z.is_finite() { best_z } else { 0.0 };
                raw_z[iy * nx + ix] = final_z;
                min_surf_z = min_surf_z.min(final_z);
            }
        }

        // Apply tool tip radius compensation (ball-nose or end-mill gouge avoidance)
        let compensate = |tool: &ToolSpec| -> Vec<f64> {
            let rad = tool.diameter_mm * 0.5;
            let cell_r_x = (rad / dx.max(0.1)).ceil() as isize;
            let cell_r_y = (rad / dy.max(0.1)).ceil() as isize;
            let mut out = vec![0.0f64; nx * ny];
            for iy in 0..ny {
                for ix in 0..nx {
                    let mut z_safe = raw_z[iy * nx + ix];
                    for oy in -cell_r_y..=cell_r_y {
                        for ox in -cell_r_x..=cell_r_x {
                            let sx = ix as isize + ox;
                            let sy = iy as isize + oy;
                            if sx < 0 || sy < 0 || sx >= nx as isize || sy >= ny as isize {
                                continue;
                            }
                            let d = ((ox as f64 * dx).powi(2) + (oy as f64 * dy).powi(2)).sqrt();
                            if d > rad {
                                continue;
                            }
                            let sample_z = raw_z[(sy as usize) * nx + (sx as usize)];
                            let req_z = if tool.tool_type == "ball_nose" {
                                let sphere_drop = rad - (rad * rad - d * d).max(0.0).sqrt();
                                sample_z - sphere_drop
                            } else {
                                sample_z
                            };
                            z_safe = z_safe.max(req_z);
                        }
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
            let max_depth = (-min_surf_z - cfg.stock_to_leave_mm).max(0.2);
            let levels = (max_depth / step_z).ceil().max(1.0) as usize;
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
                        if target_z < z_lvl - 0.05 {
                            if span_start.is_none() {
                                span_start = Some(ix);
                            }
                        } else if let Some(sx) = span_start.take() {
                            let x0 = piece.x_mm + (sx as f64) * dx;
                            let x1 = piece.x_mm + (ix as f64) * dx;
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
                    id: format!("3d_rough_s{}_{}", sheet.sheet_index, piece.part_id),
                    sheet_index: sheet.sheet_index,
                    side: "top".to_string(),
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
                let first_y = piece.y_mm + (ys[0] as f64) * dy;
                let first_z = fin_grid[ys[0] * nx + ix];
                fin_segs.push(ToolpathSegment {
                    from: [px, first_y, safe_z],
                    to: [px, first_y, first_z],
                    move_kind: "plunge".to_string(),
                    feed_mm_min: finish_tool.plunge_rate_mm_min,
                });
                let mut prev = [px, first_y, first_z];
                for &iy in &ys[1..] {
                    let py = piece.y_mm + (iy as f64) * dy;
                    let pz = fin_grid[iy * nx + ix];
                    let next = [px, py, pz];
                    fin_segs.push(ToolpathSegment {
                        from: prev,
                        to: next,
                        move_kind: "cut".to_string(),
                        feed_mm_min: finish_tool.feed_rate_mm_min,
                    });
                    prev = next;
                }
                fin_segs.push(ToolpathSegment {
                    from: prev,
                    to: [prev[0], prev[1], safe_z],
                    move_kind: "rapid".to_string(),
                    feed_mm_min: 3000.0,
                });
            }
        } else {
            for iy in 0..ny {
                let py = piece.y_mm + (iy as f64) * dy;
                let xs: Vec<usize> = if iy % 2 == 0 {
                    (0..nx).collect()
                } else {
                    (0..nx).rev().collect()
                };
                let first_x = piece.x_mm + (xs[0] as f64) * dx;
                let first_z = fin_grid[iy * nx + xs[0]];
                fin_segs.push(ToolpathSegment {
                    from: [first_x, py, safe_z],
                    to: [first_x, py, first_z],
                    move_kind: "plunge".to_string(),
                    feed_mm_min: finish_tool.plunge_rate_mm_min,
                });
                let mut prev = [first_x, py, first_z];
                for &ix in &xs[1..] {
                    let px = piece.x_mm + (ix as f64) * dx;
                    let pz = fin_grid[iy * nx + ix];
                    let next = [px, py, pz];
                    fin_segs.push(ToolpathSegment {
                        from: prev,
                        to: next,
                        move_kind: "cut".to_string(),
                        feed_mm_min: finish_tool.feed_rate_mm_min,
                    });
                    prev = next;
                }
                fin_segs.push(ToolpathSegment {
                    from: prev,
                    to: [prev[0], prev[1], safe_z],
                    move_kind: "rapid".to_string(),
                    feed_mm_min: 3000.0,
                });
            }
        }

        if !fin_segs.is_empty() {
            result.push(ToolpathPass {
                id: format!("3d_finish_s{}_{}", sheet.sheet_index, piece.part_id),
                sheet_index: sheet.sheet_index,
                side: "top".to_string(),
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

/// Simulate material removal across sheet 0 for visual depth-map preview.
pub fn simulate_stock(
    sheet: &SheetPlacement,
    toolpaths: &[ToolpathPass],
    tools: &[ToolSpec],
) -> SimulationGrid {
    let grid_w = 64usize;
    let grid_h = ((64.0 * (sheet.length_mm / sheet.width_mm.max(1.0))).round() as usize).clamp(32, 96);
    let thickness_mm = sheet
        .pieces
        .iter()
        .map(|p| p.thickness_mm)
        .fold(18.0f64, f64::max);

    let mut depths = vec![0.0f64; grid_w * grid_h];
    let cell_w = sheet.width_mm / (grid_w as f64);
    let cell_h = sheet.length_mm / (grid_h as f64);

    for pass in toolpaths {
        if pass.sheet_index != sheet.sheet_index || pass.side != "top" {
            continue;
        }
        let tool_rad = tools
            .iter()
            .find(|t| t.id == pass.tool_id)
            .map(|t| t.diameter_mm * 0.5)
            .unwrap_or(3.0);
        let r_cells_x = ((tool_rad / cell_w).ceil() as isize).max(1);
        let r_cells_y = ((tool_rad / cell_h).ceil() as isize).max(1);

        for seg in &pass.segments {
            if seg.move_kind == "rapid" {
                continue;
            }
            let len_xy = dist([seg.from[0], seg.from[1]], [seg.to[0], seg.to[1]]);
            let steps = ((len_xy / (cell_w.min(cell_h) * 0.5)).ceil() as usize).clamp(1, 200);
            for s in 0..=steps {
                let t = (s as f64) / (steps as f64);
                let px = seg.from[0] + (seg.to[0] - seg.from[0]) * t;
                let py = seg.from[1] + (seg.to[1] - seg.from[1]) * t;
                let pz = seg.from[2] + (seg.to[2] - seg.from[2]) * t;
                if pz >= 0.0 {
                    continue;
                }
                let cx = (px / cell_w).floor() as isize;
                let cy = (py / cell_h).floor() as isize;
                for oy in -r_cells_y..=r_cells_y {
                    for ox in -r_cells_x..=r_cells_x {
                        let gx = cx + ox;
                        let gy = cy + oy;
                        if gx < 0 || gy < 0 || gx >= grid_w as isize || gy >= grid_h as isize {
                            continue;
                        }
                        let cell_cx = (gx as f64 + 0.5) * cell_w;
                        let cell_cy = (gy as f64 + 0.5) * cell_h;
                        if dist([px, py], [cell_cx, cell_cy]) <= tool_rad.max(cell_w * 0.6) {
                            let idx = (gy as usize) * grid_w + (gx as usize);
                            depths[idx] = depths[idx].min(pz.max(-thickness_mm - 1.0));
                        }
                    }
                }
            }
        }
    }

    let min_z = depths.iter().copied().fold(0.0f64, f64::min);
    let total_removed: f64 = depths.iter().map(|&z| (-z).clamp(0.0, thickness_mm)).sum();
    let total_vol = (depths.len() as f64) * thickness_mm;
    let pct = if total_vol > 0.0 {
        ((total_removed / total_vol) * 1000.0).round() / 10.0
    } else {
        0.0
    };

    SimulationGrid {
        sheet_index: sheet.sheet_index,
        width_mm: sheet.width_mm,
        length_mm: sheet.length_mm,
        thickness_mm,
        grid_w,
        grid_h,
        depths_mm: depths.into_iter().map(|z| (z * 100.0).round() / 100.0).collect(),
        min_z_mm: (min_z * 100.0).round() / 100.0,
        removed_volume_pct: pct,
        through_cut_detected: min_z <= -thickness_mm + 0.05,
    }
}
