use crate::model::{SheetPlacement, SimulationGrid, ToolSpec, ToolpathPass};
use serde::Serialize;

#[derive(Clone, Debug, Serialize)]
pub struct SimCollision {
    pub kind: String,
    pub sheet_index: usize,
    pub side: String,
    pub pass_id: String,
    pub seg_index: usize,
    pub position_mm: [f64; 3],
    pub severity: String,
    pub message: String,
}

#[derive(Clone, Debug, Serialize)]
pub struct SimReport {
    pub sheet_index: usize,
    pub side: String,
    pub grid: SimulationGrid,
    pub collisions: Vec<SimCollision>,
}

/// Half-angle tangent used by conical tools. Invalid angles are rejected, not guessed.
fn cone_half_tan(tool: &ToolSpec) -> Option<f64> {
    let angle = tool.v_angle_deg;
    if !angle.is_finite() || angle <= 0.0 {
        return None;
    }
    let t = (angle.clamp(15.0, 150.0).to_radians() * 0.5).tan();
    if t.is_finite() && t > 0.0 {
        Some(t)
    } else {
        None
    }
}

/// Positive, finite tip radius constrained by the cutter radius.
fn tip_radius(tool: &ToolSpec, radius: f64) -> Option<f64> {
    let tip = tool.tip_radius_mm;
    if !tip.is_finite() || tip <= 0.0 {
        return None;
    }
    Some(tip.min(radius))
}

/// Height of the cutting surface above the tool tip at a given radial distance.
/// `None` means the tool geometry is unusable for simulation.
pub fn tool_z_offset(tool: &ToolSpec, radial_dist_mm: f64) -> Option<f64> {
    let diameter = tool.diameter_mm;
    if !diameter.is_finite() || diameter <= 0.0 {
        return None;
    }
    if !radial_dist_mm.is_finite() || radial_dist_mm < 0.0 {
        return None;
    }
    let radius = diameter * 0.5;
    let r = radial_dist_mm.min(radius);

    match tool.tool_type.as_str() {
        "end_mill" | "compression" | "down_cut" | "forstner" | "surfacing" | "keyhole" => Some(0.0),
        "ball_nose" => Some(radius - (radius * radius - r * r).max(0.0).sqrt()),
        "tapered_ball" => {
            let t = cone_half_tan(tool)?;
            match tip_radius(tool, radius) {
                None => Some(r / t),
                Some(tip) if r <= tip => {
                    Some(tip - (tip * tip - r * r).max(0.0).sqrt())
                }
                Some(tip) => Some(tip + (r - tip) / t),
            }
        }
        "v_bit" => {
            let t = cone_half_tan(tool)?;
            Some(r / t)
        }
        "drill" => {
            let t = (59.0_f64.to_radians() * 0.5).tan();
            Some(r / t)
        }
        "roundover" => {
            let tip = tip_radius(tool, radius)?;
            let r = r.min(tip);
            Some(tip - (tip * tip - r * r).max(0.0).sqrt())
        }
        _ => Some(0.0),
    }
}

/// Cell radius covered by a cutter, bounded by the grid so no loop can run away.
fn cell_radius(tool_rad: f64, cell: f64, grid: usize) -> isize {
    if !tool_rad.is_finite() || !cell.is_finite() || cell <= 0.0 {
        return 0;
    }
    ((tool_rad / cell).ceil() as isize).clamp(1, grid.max(1) as isize)
}

fn build_grid(
    sheet: &SheetPlacement,
    thickness_mm: f64,
    grid_w: usize,
    grid_h: usize,
    depths: &[f64],
) -> SimulationGrid {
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
        depths_mm: depths.iter().map(|z| (z * 100.0).round() / 100.0).collect(),
        min_z_mm: (min_z * 100.0).round() / 100.0,
        removed_volume_pct: pct,
        through_cut_detected: min_z <= -thickness_mm + 0.05,
    }
}

fn push_collision(
    collisions: &mut Vec<SimCollision>,
    kind: &str,
    sheet: &SheetPlacement,
    side: &str,
    pass: &ToolpathPass,
    seg_index: usize,
    position: [f64; 3],
    severity: &str,
    message: String,
) {
    collisions.push(SimCollision {
        kind: kind.to_string(),
        sheet_index: sheet.sheet_index,
        side: side.to_string(),
        pass_id: pass.id.clone(),
        seg_index,
        position_mm: position,
        severity: severity.to_string(),
        message,
    });
}

/// Simulate a single sheet side, producing the depth map and any collisions found.
pub fn simulate_sheet(
    sheet: &SheetPlacement,
    side: &str,
    toolpaths: &[ToolpathPass],
    tools: &[ToolSpec],
) -> SimReport {
    let width = sheet.width_mm;
    let length = sheet.length_mm;
    let dims_ok = width.is_finite() && length.is_finite() && width > 0.0 && length > 0.0;
    let grid_w: usize = if dims_ok { 64 } else { 1 };
    let grid_h: usize = if dims_ok {
        ((64.0 * (length / width)).round() as usize).clamp(32, 96)
    } else {
        1
    };

    let thickness_mm = sheet
        .pieces
        .iter()
        .map(|p| p.thickness_mm)
        .fold(18.0f64, |acc, t| {
            if t.is_finite() && t > 0.0 { acc.max(t) } else { acc }
        });
    let mut depths = vec![0.0f64; grid_w * grid_h];
    let mut collisions = Vec::new();

    if !dims_ok {
        return SimReport {
            sheet_index: sheet.sheet_index,
            side: side.to_string(),
            grid: build_grid(sheet, thickness_mm, grid_w, grid_h, &depths),
            collisions,
        };
    }

    let cell_w = width / grid_w as f64;
    let cell_h = length / grid_h as f64;
    let spoil_z = -thickness_mm - 0.5;
    let floor_z = -thickness_mm - 1.0;
    let min_cell = cell_w.min(cell_h);

    for pass in toolpaths {
        if pass.sheet_index != sheet.sheet_index || pass.side != side {
            continue;
        }
        let tool = tools.iter().find(|t| t.id == pass.tool_id);
        let tool_rad = tool
            .map(|t| {
                if t.diameter_mm.is_finite() && t.diameter_mm > 0.0 {
                    t.diameter_mm * 0.5
                } else {
                    3.0
                }
            })
            .unwrap_or(3.0);
        let rx = cell_radius(tool_rad, cell_w, grid_w);
        let ry = cell_radius(tool_rad, cell_h, grid_h);

        let flute_len = tool
            .and_then(|t| {
                if t.flute_length_mm.is_finite() && t.flute_length_mm > 0.0 {
                    Some(t.flute_length_mm)
                } else {
                    None
                }
            });
        let cone_limit = tool.and_then(|t| tool_z_offset(t, t.diameter_mm * 0.5));
        let is_conical = tool
            .map(|t| matches!(t.tool_type.as_str(), "v_bit" | "tapered_ball"))
            .unwrap_or(false);

        for (seg_index, seg) in pass.segments.iter().enumerate() {
            let is_rapid = matches!(seg.move_kind.as_str(), "rapid" | "g0" | "G0");
            let len_xy = ((seg.to[0] - seg.from[0]).powi(2) + (seg.to[1] - seg.from[1]).powi(2)).sqrt();
            let steps = if len_xy.is_finite() && min_cell > 0.0 {
                ((len_xy / (min_cell * 0.5)).ceil() as usize).clamp(1, 200)
            } else {
                1
            };

            let mut rapid_hit = false;
            let mut shank_hit = false;
            let mut spoil_hit = false;
            let mut rapid_pos = seg.from;
            let mut shank_pos = seg.from;
            let mut spoil_pos = seg.from;
            let reach = tool_rad.max(cell_w * 0.6);

            for s in 0..=steps {
                let t = (s as f64) / (steps as f64);
                let px = seg.from[0] + (seg.to[0] - seg.from[0]) * t;
                let py = seg.from[1] + (seg.to[1] - seg.from[1]) * t;
                let pz = seg.from[2] + (seg.to[2] - seg.from[2]) * t;
                if !px.is_finite() || !py.is_finite() || !pz.is_finite() {
                    continue;
                }

                if pz < spoil_z {
                    spoil_hit = true;
                    spoil_pos = [px, py, pz];
                }
                if !is_rapid {
                    if flute_len.is_some_and(|f| pz < -f)
                        || (is_conical && cone_limit.is_some_and(|h| pz < -h))
                    {
                        shank_hit = true;
                        shank_pos = [px, py, pz];
                    }
                }

                let cx = (px / cell_w).floor() as isize;
                let cy = (py / cell_h).floor() as isize;
                let x0 = (cx - rx).max(0);
                let x1 = (cx + rx).min(grid_w as isize - 1);
                let y0 = (cy - ry).max(0);
                let y1 = (cy + ry).min(grid_h as isize - 1);

                for gy in y0..=y1 {
                    for gx in x0..=x1 {
                        let cell_cx = (gx as f64 + 0.5) * cell_w;
                        let cell_cy = (gy as f64 + 0.5) * cell_h;
                        let d = ((px - cell_cx).powi(2) + (py - cell_cy).powi(2)).sqrt();
                        if d > reach {
                            continue;
                        }
                        let idx = (gy as usize) * grid_w + (gx as usize);
                        if is_rapid {
                            if pz < depths[idx] - 0.05 {
                                rapid_hit = true;
                                rapid_pos = [px, py, pz];
                            }
                        } else if pz < 0.0 {
                            let off = tool
                                .and_then(|tl| tool_z_offset(tl, d))
                                .unwrap_or(0.0);
                            let target_z = (pz + off).max(floor_z);
                            depths[idx] = depths[idx].min(target_z);
                        }
                    }
                }
            }

            if rapid_hit {
                push_collision(
                    &mut collisions, "rapid_collision", sheet, side, pass, seg_index,
                    rapid_pos, "error",
                    format!("G0 rapid menembus material pada Z {:.2} mm", rapid_pos[2]),
                );
            }
            if shank_hit {
                push_collision(
                    &mut collisions, "shank_gouge", sheet, side, pass, seg_index,
                    shank_pos, "warning",
                    format!("Pemotongan {:.2} mm melebihi panjang flute/kerucut mata pisau", shank_pos[2]),
                );
            }
            if spoil_hit {
                push_collision(
                    &mut collisions, "spoilboard_hit", sheet, side, pass, seg_index,
                    spoil_pos, "error",
                    format!("Z {:.2} mm menembus spoilboard (batas {:.2} mm)", spoil_pos[2], spoil_z),
                );
            }
        }
    }

    SimReport {
        sheet_index: sheet.sheet_index,
        side: side.to_string(),
        grid: build_grid(sheet, thickness_mm, grid_w, grid_h, &depths),
        collisions,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::{PlacedPart, ToolpathSegment};

    fn tool(id: &str, tool_type: &str, diameter: f64, v_angle: f64, extra: &str) -> ToolSpec {
        let json = format!(
            r#"{{"id":"{id}","number":1,"name":"{id}","tool_type":"{tool_type}",
                "diameter_mm":{diameter},"v_angle_deg":{v_angle},"pass_depth_mm":3.0,
                "feed_rate_mm_min":1000.0,"plunge_rate_mm_min":300.0,"spindle_rpm":12000{extra}}}"#
        );
        serde_json::from_str(&json).expect("valid tool spec")
    }

    fn sheet(width: f64, length: f64, thickness: f64) -> SheetPlacement {
        SheetPlacement {
            sheet_index: 0,
            width_mm: width,
            length_mm: length,
            efficiency_pct: 0.0,
            waste_pct: 0.0,
            pieces: vec![PlacedPart {
                part_id: "p1".to_string(),
                instance_index: 0,
                name: "p1".to_string(),
                sheet_index: 0,
                x_mm: 0.0,
                y_mm: 0.0,
                width_mm: 40.0,
                height_mm: 40.0,
                rotated: false,
                thickness_mm: thickness,
                side: "top".to_string(),
                outline: vec![],
                through_holes: vec![],
                pockets: vec![],
                drills: vec![],
                v_carve_contours: vec![],
                circle_outlines: vec![],
            }],
        }
    }

    fn pass(segments: Vec<ToolpathSegment>) -> ToolpathPass {
        ToolpathPass {
            id: "p1".to_string(),
            sheet_index: 0,
            side: "top".to_string(),
            operation: "pocket".to_string(),
            label: String::new(),
            tool_id: "t1".to_string(),
            tool_number: 1,
            tool_name: "t1".to_string(),
            spindle_rpm: 12000,
            segments,
        }
    }

    fn seg(from: [f64; 3], to: [f64; 3], kind: &str) -> ToolpathSegment {
        ToolpathSegment {
            from,
            to,
            move_kind: kind.to_string(),
            feed_mm_min: 1000.0,
        }
    }

    #[test]
    fn test_sim_tool_z_offset_profiles() {
        let flat = tool("t1", "end_mill", 6.0, 90.0, "");
        let ball = tool("t1", "ball_nose", 12.0, 90.0, "");
        let vbit = tool("t1", "v_bit", 12.0, 90.0, "");
        let drill = tool("t1", "drill", 12.0, 90.0, "");
        let round = tool("t1", "roundover", 12.0, 90.0, r#","tip_radius_mm":3.0"#);
        let taper = tool("t1", "tapered_ball", 12.0, 90.0, r#","tip_radius_mm":2.0"#);

        assert_eq!(tool_z_offset(&flat, 2.0), Some(0.0));
        assert_eq!(tool_z_offset(&ball, 0.0), Some(0.0));
        let ball_mid = tool_z_offset(&ball, 3.0).unwrap();
        assert!((ball_mid - (6.0 - 27.0_f64.sqrt())).abs() < 1e-9);
        assert_eq!(tool_z_offset(&ball, 6.0), Some(6.0));
        assert!((tool_z_offset(&vbit, 6.0).unwrap() - 6.0).abs() < 1e-9);
        let drill_tip = tool_z_offset(&drill, 6.0).unwrap();
        assert!((drill_tip - 6.0 / 29.5_f64.to_radians().tan()).abs() < 1e-9);
        assert!((tool_z_offset(&round, 3.0).unwrap() - 3.0).abs() < 1e-9);
        assert!((tool_z_offset(&taper, 2.0).unwrap() - 2.0).abs() < 1e-9);
        assert!((tool_z_offset(&taper, 4.0).unwrap() - 4.0).abs() < 1e-9);

        let bad_diameter = tool("t1", "end_mill", 0.0, 90.0, "");
        let mut bad_angle = tool("t1", "v_bit", 12.0, 90.0, "");
        bad_angle.v_angle_deg = f64::NAN;
        assert_eq!(tool_z_offset(&bad_diameter, 1.0), None);
        assert_eq!(tool_z_offset(&bad_angle, 1.0), None);
    }

    #[test]
    fn test_sim_detects_rapid_collision() {
        let sh = sheet(200.0, 200.0, 18.0);
        let tl = tool("t1", "end_mill", 6.0, 90.0, "");
        let p = pass(vec![
            seg([100.0, 100.0, -6.0], [110.0, 100.0, -6.0], "cut"),
            seg([100.0, 100.0, -6.2], [110.0, 100.0, -6.2], "rapid"),
        ]);
        let report = simulate_sheet(&sh, "top", &[p], &[tl]);
        let hit = report
            .collisions
            .iter()
            .find(|c| c.kind == "rapid_collision")
            .expect("rapid through machined material must be reported");
        assert_eq!(hit.severity, "error");
        assert_eq!(hit.seg_index, 1);
    }

    #[test]
    fn test_sim_detects_shank_gouge_and_spoilboard_hit() {
        let sh = sheet(200.0, 200.0, 18.0);
        let tl = tool("t1", "end_mill", 6.0, 90.0, r#","flute_length_mm":4.0"#);
        let p = pass(vec![
            seg([100.0, 100.0, -6.0], [110.0, 100.0, -6.0], "cut"),
            seg([120.0, 100.0, -19.0], [130.0, 100.0, -19.0], "cut"),
        ]);
        let report = simulate_sheet(&sh, "top", &[p], &[tl]);
        assert!(report.collisions.iter().any(|c| c.kind == "shank_gouge"));
        let spoil = report
            .collisions
            .iter()
            .find(|c| c.kind == "spoilboard_hit")
            .expect("cut below spoilboard must be reported");
        assert_eq!(spoil.severity, "error");
    }

    #[test]
    fn test_sim_zero_width_sheet_no_hang() {
        let sh = sheet(0.0, 100.0, 18.0);
        let tl = tool("t1", "end_mill", 6.0, 90.0, "");
        let p = pass(vec![seg([10.0, 10.0, -3.0], [20.0, 10.0, -3.0], "cut")]);
        let report = simulate_sheet(&sh, "top", &[p], &[tl]);
        assert_eq!(report.grid.grid_w, 1);
        assert_eq!(report.grid.grid_h, 1);
        assert_eq!(report.grid.depths_mm.len(), 1);
        assert!(report.collisions.is_empty());
    }
}
