use crate::geom2d::{ensure_ccw, offset_polygon, signed_area};
use crate::model::{
    ChamferConfig, DoubleSidedConfig, RegistrationPin, SheetPlacement, ToolSpec, ToolpathPass,
    ToolpathSegment, VCarveConfig,
};
use crate::phase2_cam25d::{build_drill_segments, effective_tool, z_passes};
use std::f64::consts::PI;

pub fn generate_vcarve_for_sheet(
    sheet: &SheetPlacement,
    side: &str,
    tools: &[ToolSpec],
    material: &str,
    cfg: &VCarveConfig,
    safe_z: f64,
) -> Vec<ToolpathPass> {
    if !cfg.enabled {
        return Vec::new();
    }
    let tool = effective_tool(tools, &cfg.tool_id, material);
    let half_angle_rad = (tool.v_angle_deg.clamp(15.0, 150.0) * 0.5) * PI / 180.0;
    let tan_half = half_angle_rad.tan().max(0.1);
    let flat_depth = cfg.flat_depth_mm.max(0.5);
    let max_offset = flat_depth * tan_half;
    let step = (tool.diameter_mm * 0.12).clamp(0.35, 1.5);

    let mut passes = Vec::new();
    for piece in &sheet.pieces {
        if piece.side != side {
            continue;
        }
        for (c_idx, contour) in piece.v_carve_contours.iter().enumerate() {
            let ccw = ensure_ccw(contour);
            if ccw.len() < 3 || signed_area(&ccw) <= 1.0 {
                continue;
            }
            let mut segs = Vec::new();
            let mut offset = step * 0.5;
            while offset <= max_offset + 1e-4 {
                let Some(ring) = offset_polygon(&ccw, -offset) else {
                    break;
                };
                if signed_area(&ring) <= 0.25 {
                    break;
                }
                let depth = (offset / tan_half).min(flat_depth);
                let z = -depth;
                let s = ring[0];
                segs.push(ToolpathSegment {
                    from: [s[0], s[1], safe_z],
                    to: [s[0], s[1], z],
                    move_kind: "plunge".to_string(),
                    feed_mm_min: tool.plunge_rate_mm_min,
                });
                for i in 0..ring.len() {
                    let a = ring[i];
                    let b = ring[(i + 1) % ring.len()];
                    segs.push(ToolpathSegment {
                        from: [a[0], a[1], z],
                        to: [b[0], b[1], z],
                        move_kind: "cut".to_string(),
                        feed_mm_min: tool.feed_rate_mm_min,
                    });
                }
                segs.push(ToolpathSegment {
                    from: [s[0], s[1], z],
                    to: [s[0], s[1], safe_z],
                    move_kind: "rapid".to_string(),
                    feed_mm_min: 3000.0,
                });
                offset += step;
            }

            if !segs.is_empty() {
                passes.push(ToolpathPass {
                    id: format!("vcarve_s{}_{}_{}", sheet.sheet_index, piece.part_id, c_idx),
                    sheet_index: sheet.sheet_index,
                    side: side.to_string(),
                    operation: "v_carve".to_string(),
                    label: format!("Ukir V {}", piece.name),
                    tool_id: tool.id.clone(),
                    tool_number: tool.number,
                    tool_name: tool.name.clone(),
                    spindle_rpm: tool.spindle_rpm,
                    segments: segs,
                });
            }
        }
    }
    passes
}

pub fn generate_chamfer_for_sheet(
    sheet: &SheetPlacement,
    side: &str,
    tools: &[ToolSpec],
    material: &str,
    cfg: &ChamferConfig,
    safe_z: f64,
) -> Vec<ToolpathPass> {
    if !cfg.enabled || cfg.width_mm <= 0.05 {
        return Vec::new();
    }
    let tool = effective_tool(tools, &cfg.tool_id, material);
    let half_angle_rad = (tool.v_angle_deg.clamp(15.0, 150.0) * 0.5) * PI / 180.0;
    let tan_half = half_angle_rad.tan().max(0.1);
    let depth = (cfg.width_mm / tan_half).min(tool.diameter_mm * 0.5);
    let lateral_offset = cfg.width_mm * 0.5;

    let mut passes = Vec::new();
    for piece in &sheet.pieces {
        if piece.side != side {
            continue;
        }
        let Some(chamfer_loop) = offset_polygon(&piece.outline, lateral_offset) else {
            continue;
        };
        let z_steps = z_passes(depth, tool.pass_depth_mm);
        let mut segs = Vec::new();
        for &z in &z_steps {
            let s = chamfer_loop[0];
            segs.push(ToolpathSegment {
                from: [s[0], s[1], safe_z],
                to: [s[0], s[1], z],
                move_kind: "plunge".to_string(),
                feed_mm_min: tool.plunge_rate_mm_min,
            });
            for i in 0..chamfer_loop.len() {
                let a = chamfer_loop[i];
                let b = chamfer_loop[(i + 1) % chamfer_loop.len()];
                segs.push(ToolpathSegment {
                    from: [a[0], a[1], z],
                    to: [b[0], b[1], z],
                    move_kind: "cut".to_string(),
                    feed_mm_min: tool.feed_rate_mm_min,
                });
            }
            segs.push(ToolpathSegment {
                from: [s[0], s[1], z],
                to: [s[0], s[1], safe_z],
                move_kind: "rapid".to_string(),
                feed_mm_min: 3000.0,
            });
        }
        if !segs.is_empty() {
            passes.push(ToolpathPass {
                id: format!("chamfer_s{}_{}_{}", sheet.sheet_index, piece.part_id, piece.instance_index),
                sheet_index: sheet.sheet_index,
                side: side.to_string(),
                operation: "chamfer".to_string(),
                label: format!("Talang Tepi {}", piece.name),
                tool_id: tool.id.clone(),
                tool_number: tool.number,
                tool_name: tool.name.clone(),
                spindle_rpm: tool.spindle_rpm,
                segments: segs,
            });
        }
    }
    passes
}

pub fn mirror_xy(pt: [f64; 2], sheet_w: f64, sheet_h: f64, flip_axis: &str) -> [f64; 2] {
    if flip_axis == "y" {
        // Flip across horizontal midline (Y mirrored, X stays)
        [pt[0], sheet_h - pt[1]]
    } else {
        // Default: flip across vertical midline (X mirrored, Y stays)
        [sheet_w - pt[0], pt[1]]
    }
}

/// Mirror all bottom-side coordinates on a sheet for double-sided machining after flipping the stock.
pub fn mirror_sheet_for_bottom(sheet: &SheetPlacement, flip_axis: &str) -> SheetPlacement {
    let mut mirrored = sheet.clone();
    for piece in &mut mirrored.pieces {
        let m = |p: [f64; 2]| mirror_xy(p, sheet.width_mm, sheet.length_mm, flip_axis);
        piece.outline = piece.outline.iter().map(|&p| m(p)).collect();
        piece.through_holes = piece
            .through_holes
            .iter()
            .map(|h| h.iter().map(|&p| m(p)).collect())
            .collect();
        for pk in &mut piece.pockets {
            pk.points = pk.points.iter().map(|&p| m(p)).collect();
        }
        for dr in &mut piece.drills {
            dr.center = m(dr.center);
        }
        piece.v_carve_contours = piece
            .v_carve_contours
            .iter()
            .map(|c| c.iter().map(|&p| m(p)).collect())
            .collect();
    }
    mirrored
}

/// Create 3 asymmetric registration pin holes near sheet margins so the workpiece cannot be flipped wrong.
pub fn build_registration_pins(
    sheet: &SheetPlacement,
    cfg: &DoubleSidedConfig,
    tools: &[ToolSpec],
    material: &str,
    safe_z: f64,
) -> (Vec<RegistrationPin>, ToolpathPass, ToolpathPass) {
    let m = 5.0;
    let raw_top = [
        [m, m],
        [sheet.width_mm - m, m * 2.5], // asymmetric Y offset on right side
        [m * 2.0, sheet.length_mm - m],
    ];
    let pins: Vec<RegistrationPin> = raw_top
        .iter()
        .enumerate()
        .map(|(idx, &top_xy)| RegistrationPin {
            index: idx + 1,
            top_xy_mm: top_xy,
            bottom_xy_mm: mirror_xy(top_xy, sheet.width_mm, sheet.length_mm, &cfg.flip_axis),
            diameter_mm: cfg.pin_diameter_mm,
            depth_mm: cfg.pin_depth_mm,
        })
        .collect();

    let tool = tools
        .iter()
        .find(|t| t.tool_type == "drill")
        .map(|t| effective_tool(tools, &t.id, material))
        .unwrap_or_else(|| effective_tool(tools, "endmill_6", material));

    let mut top_segs = Vec::new();
    let mut bot_segs = Vec::new();
    for pin in &pins {
        top_segs.extend(build_drill_segments(
            pin.top_xy_mm,
            pin.diameter_mm,
            pin.depth_mm,
            &tool,
            "peck",
            3.0,
            safe_z,
        ));
        bot_segs.extend(build_drill_segments(
            pin.bottom_xy_mm,
            pin.diameter_mm,
            pin.depth_mm,
            &tool,
            "peck",
            3.0,
            safe_z,
        ));
    }

    let top_pass = ToolpathPass {
        id: format!("pins_top_s{}", sheet.sheet_index),
        sheet_index: sheet.sheet_index,
        side: "top".to_string(),
        operation: "registration_pin".to_string(),
        label: "Pasak Penentu Posisi (Sisi Atas)".to_string(),
        tool_id: tool.id.clone(),
        tool_number: tool.number,
        tool_name: tool.name.clone(),
        spindle_rpm: tool.spindle_rpm,
        segments: top_segs,
    };
    let bot_pass = ToolpathPass {
        id: format!("pins_bot_s{}", sheet.sheet_index),
        sheet_index: sheet.sheet_index,
        side: "bottom".to_string(),
        operation: "registration_pin".to_string(),
        label: "Pasak Penentu Posisi (Sisi Bawah)".to_string(),
        tool_id: tool.id.clone(),
        tool_number: tool.number,
        tool_name: tool.name.clone(),
        spindle_rpm: tool.spindle_rpm,
        segments: bot_segs,
    };

    (pins, top_pass, bot_pass)
}
