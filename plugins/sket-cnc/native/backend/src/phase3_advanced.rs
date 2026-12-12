use crate::geom2d::{bbox_2d, ensure_ccw, fit_circle, offset_polygon, signed_area};
use crate::model::{
    ChamferConfig, DoubleSidedConfig, RegistrationPin, SafetyCheck, SheetPlacement, ToolSpec,
    ToolpathPass, ToolpathSegment, VCarveConfig,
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
    let cone_h = (tool.diameter_mm * 0.5) / tan_half;
    let flat_depth = cfg.flat_depth_mm.min(cone_h).min(tool.flute_length_mm);
    if flat_depth <= 0.0 {
        return Vec::new();
    }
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
            let max_offset = max_offset.min(piece.thickness_mm * tan_half);
            let mut offset = (step * 0.5).min(max_offset);
            let mut rings = 0usize;
            while offset <= max_offset + 1e-4 && rings < 4096 {
                rings += 1;
                let Some(ring) = offset_polygon(&ccw, -offset) else {
                    break;
                };
                if signed_area(&ring) <= 0.25 {
                    break;
                }
                let depth = (offset / tan_half).min(flat_depth);
                let z = -depth;
                let s = ring[0];
                let mut z_cursor = safe_z;
                for cutting_z in z_passes(depth, tool.pass_depth_mm) {
                    segs.push(ToolpathSegment {
                        from: [s[0], s[1], z_cursor],
                        to: [s[0], s[1], cutting_z],
                        move_kind: "plunge".to_string(),
                        feed_mm_min: tool.plunge_rate_mm_min,
                    });
                    z_cursor = cutting_z;
                    for i in 0..ring.len() {
                        let a = ring[i];
                        let b = ring[(i + 1) % ring.len()];
                        segs.push(ToolpathSegment {
                            from: [a[0], a[1], cutting_z],
                            to: [b[0], b[1], cutting_z],
                            move_kind: "cut".to_string(),
                            feed_mm_min: tool.feed_rate_mm_min,
                        });
                    }
                }
                segs.push(ToolpathSegment {
                    from: [s[0], s[1], z],
                    to: [s[0], s[1], safe_z],
                    move_kind: "rapid".to_string(),
                    feed_mm_min: 3000.0,
                });
                if offset >= max_offset {
                    break;
                }
                offset = (offset + step).min(max_offset);
            }

            if !segs.is_empty() {
                passes.push(ToolpathPass {
                    id: format!(
                        "vcarve_s{}_{side}_{}_{}_{}",
                        sheet.sheet_index, piece.part_id, piece.instance_index, c_idx
                    ),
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
    let lateral_offset = cfg.width_mm * 0.5;
    let depth =
        ((cfg.width_mm + lateral_offset) / tan_half).min((tool.diameter_mm * 0.5) / tan_half);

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
                id: format!(
                    "chamfer_s{}_{}_{}",
                    sheet.sheet_index, piece.part_id, piece.instance_index
                ),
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
    if flip_axis.eq_ignore_ascii_case("y") {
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
        for tri in &mut piece.surface_triangles {
            for v in tri.iter_mut() {
                let q = m([v[0], v[1]]);
                v[0] = q[0];
                v[1] = q[1];
            }
            tri.swap(1, 2);
        }
        piece.v_carve_contours = piece
            .v_carve_contours
            .iter()
            .map(|c| c.iter().map(|&p| m(p)).collect())
            .collect();
        // A reflection reverses winding; restore CCW for the CAM offsetters.
        piece.outline = ensure_ccw(&piece.outline);
        for h in &mut piece.through_holes {
            *h = ensure_ccw(h);
        }
        for pk in &mut piece.pockets {
            pk.points = ensure_ccw(&pk.points);
        }
        let (lo, _) = bbox_2d(&piece.outline);
        piece.x_mm = lo[0];
        piece.y_mm = lo[1];
        let rings: Vec<&[[f64; 2]]> = std::iter::once(piece.outline.as_slice())
            .chain(piece.through_holes.iter().map(|h| h.as_slice()))
            .collect();
        piece.circle_outlines = rings.into_iter().filter_map(|r| fit_circle(r)).collect();
    }
    mirrored
}

/// Place 3 registration pins ON the configured mirror axis so flipping the stock
/// maps every pin onto itself. They are deliberately asymmetric under a 180°
/// rotation, so the board cannot be registered the wrong way round. The pins are
/// drilled once, on the top side only — no duplicate bottom pin G-code.
pub fn build_registration_pins(
    sheet: &SheetPlacement,
    cfg: &DoubleSidedConfig,
    tools: &[ToolSpec],
    material: &str,
    safe_z: f64,
) -> Result<(Vec<RegistrationPin>, ToolpathPass), SafetyCheck> {
    let dia = cfg.pin_diameter_mm;
    if !dia.is_finite() || dia <= 0.0 || !cfg.pin_depth_mm.is_finite() || cfg.pin_depth_mm <= 0.0 {
        return Err(SafetyCheck {
            level: "error".to_string(),
            code: "invalid_pin_dimensions".to_string(),
            message: "Diameter dan kedalaman pasak penentu posisi harus positif dan finite."
                .to_string(),
        });
    }
    let rad = dia * 0.5;
    let edge_clear = rad + 2.0;
    let part_clear = rad + 3.0;
    let width = sheet.width_mm;
    let length = sheet.length_mm;
    let axis_raw = cfg.flip_axis.to_ascii_lowercase();
    if axis_raw != "x" && axis_raw != "y" {
        return Err(SafetyCheck {
            level: "error".to_string(),
            code: "invalid_flip_axis".to_string(),
            message: "Sumbu balik harus x atau y.".to_string(),
        });
    }
    let axis_is_y = axis_raw == "y";
    // The pin must pass through the stock and engage the spoilboard.
    let thickness = sheet
        .pieces
        .iter()
        .map(|p| p.thickness_mm)
        .fold(0.0f64, f64::max);
    if thickness <= 0.0 {
        return Err(SafetyCheck {
            level: "error".to_string(),
            code: "pin_stock_thickness_unknown".to_string(),
            message: "Ketebalan lembar tidak tersedia untuk menghitung lubang pasak.".to_string(),
        });
    }
    let depth_mm = cfg.pin_depth_mm.max(thickness + 2.0);
    let fixed = if axis_is_y { length * 0.5 } else { width * 0.5 };
    let span = if axis_is_y { width } else { length };
    let fixed_limit = if axis_is_y { length } else { width };
    if !span.is_finite()
        || !fixed.is_finite()
        || span <= 2.0 * edge_clear
        || fixed < edge_clear
        || fixed > fixed_limit - edge_clear
    {
        return Err(SafetyCheck {
            level: "error".to_string(),
            code: "pin_outside_sheet".to_string(),
            message: "Tidak ada ruang aman di sumbu balik untuk pasak penentu posisi.".to_string(),
        });
    }

    // Sample the free axis and reject positions that clash with a placed part
    // (expanded by the pin radius plus clearance) or the sheet edge.
    let samples = 48usize;
    let mut free = Vec::new();
    for i in 0..=samples {
        let v = edge_clear + (span - 2.0 * edge_clear) * (i as f64) / (samples as f64);
        let (x, y) = if axis_is_y { (v, fixed) } else { (fixed, v) };
        let blocked = sheet.pieces.iter().any(|piece| {
            let (lo, hi) = bbox_2d(&piece.outline);
            x >= lo[0] - part_clear
                && x <= hi[0] + part_clear
                && y >= lo[1] - part_clear
                && y <= hi[1] + part_clear
        });
        if !blocked {
            free.push(v);
        }
    }
    if free.len() < 3 {
        return Err(SafetyCheck {
            level: "error".to_string(),
            code: "no_room_for_pins".to_string(),
            message: "Tidak ditemukan tiga posisi pasak yang bebas dari papan dan tepi lembaran."
                .to_string(),
        });
    }

    // Pick positions beyond the centre so their 180° mirrors cannot coincide
    // with another pin. Fall back to any free positions if the upper half is full.
    let upper: Vec<f64> = free.iter().copied().filter(|&v| v > span * 0.52).collect();
    let pool = if upper.len() >= 3 {
        upper
    } else {
        free.clone()
    };
    let separation = dia + 4.0;
    let mut chosen: Vec<f64> = Vec::new();
    for &v in pool.iter().rev() {
        if chosen.iter().all(|&c| (c - v).abs() >= separation) {
            chosen.push(v);
        }
        if chosen.len() == 3 {
            break;
        }
    }
    if chosen.len() < 3 {
        return Err(SafetyCheck {
            level: "error".to_string(),
            code: "no_room_for_pins".to_string(),
            message: "Posisi pasak terlalu rapat untuk diameter yang diminta.".to_string(),
        });
    }
    let symmetric = chosen
        .iter()
        .all(|&v| chosen.iter().any(|&c| (c - (span - v)).abs() < 1e-3));
    if symmetric {
        let alt = free.iter().copied().find(|&v| {
            chosen.iter().all(|&c| (c - v).abs() >= separation)
                && chosen.iter().all(|&c| (c - (span - v)).abs() > 1e-3)
        });
        match alt {
            Some(v) => chosen[2] = v,
            None => {
                return Err(SafetyCheck {
                    level: "error".to_string(),
                    code: "pins_not_flip_invariant".to_string(),
                    message: "Pola pasak tidak dapat dibedakan arah baliknya.".to_string(),
                });
            }
        }
    }
    chosen.sort_by(|a, b| b.total_cmp(a));

    let pins: Vec<RegistrationPin> = chosen
        .iter()
        .enumerate()
        .map(|(idx, &v)| {
            let top = if axis_is_y { [v, fixed] } else { [fixed, v] };
            RegistrationPin {
                index: idx + 1,
                top_xy_mm: top,
                bottom_xy_mm: mirror_xy(top, width, length, &cfg.flip_axis),
                diameter_mm: dia,
                depth_mm,
            }
        })
        .collect();

    // Prefer an exact-size drill. Otherwise use the largest endmill that is at
    // least 0.6 mm smaller and cut the hole helically — never silently drill a
    // 5 mm hole for a 6 mm pin.
    let exact = tools
        .iter()
        .filter(|t| {
            t.tool_type == "drill"
                && (t.diameter_mm - dia).abs() <= 0.05
                && t.flute_length_mm >= depth_mm
        })
        .min_by(|a, b| a.diameter_mm.total_cmp(&b.diameter_mm));
    let (tool, mode) = if let Some(t) = exact {
        (effective_tool(tools, &t.id, material), "peck")
    } else {
        let smaller = tools
            .iter()
            .filter(|t| {
                matches!(
                    t.tool_type.as_str(),
                    "end_mill" | "compression" | "down_cut"
                ) && t.diameter_mm.is_finite()
                    && t.diameter_mm <= dia + 0.05
                    && t.flute_length_mm >= depth_mm
            })
            .max_by(|a, b| a.diameter_mm.total_cmp(&b.diameter_mm));
        match smaller {
            Some(t) => (effective_tool(tools, &t.id, material), "helical"),
            None => {
                return Err(SafetyCheck {
                    level: "error".to_string(),
                    code: "pin_tool_unavailable".to_string(),
                    message: format!(
                        "Tidak ada mata bor {} mm dan tidak ada endmill yang lebih kecil untuk lubang pasak Ø{:.2} mm.",
                        cfg.pin_diameter_mm.round(),
                        dia
                    ),
                });
            }
        }
    };

    let mut top_segs = Vec::new();
    for pin in &pins {
        top_segs.extend(build_drill_segments(
            pin.top_xy_mm,
            dia,
            pin.depth_mm,
            &tool,
            mode,
            3.0,
            safe_z,
        ));
    }

    Ok((
        pins,
        ToolpathPass {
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
        },
    ))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::PlacedPart;
    use crate::phase2_cam25d::default_tools;

    fn test_sheet(pieces: Vec<PlacedPart>) -> SheetPlacement {
        SheetPlacement {
            sheet_index: 0,
            width_mm: 1220.0,
            length_mm: 2440.0,
            efficiency_pct: 0.0,
            waste_pct: 0.0,
            pieces,
        }
    }

    fn pin_cfg(axis: &str, dia: f64) -> DoubleSidedConfig {
        DoubleSidedConfig {
            enabled: true,
            flip_axis: axis.to_string(),
            pin_diameter_mm: dia,
            pin_depth_mm: 10.0,
        }
    }

    fn part() -> PlacedPart {
        PlacedPart {
            part_id: "p1".to_string(),
            instance_index: 0,
            name: "p1".to_string(),
            sheet_index: 0,
            x_mm: 10.0,
            y_mm: 10.0,
            width_mm: 600.0,
            height_mm: 400.0,
            rotated: false,
            thickness_mm: 18.0,
            side: "top".to_string(),
            outline: vec![[10.0, 10.0], [610.0, 10.0], [610.0, 410.0], [10.0, 410.0]],
            through_holes: vec![],
            pockets: vec![],
            drills: vec![],
            v_carve_contours: vec![],
            surface_triangles: vec![],
            circle_outlines: vec![],
        }
    }

    #[test]
    fn uppercase_flip_axis_y_mirrors_y_not_x() {
        let sh = test_sheet(vec![part()]);
        let mirrored = mirror_sheet_for_bottom(&sh, "Y");
        let p = &mirrored.pieces[0];
        let (lo, _) = bbox_2d(&p.outline);
        assert!((lo[0] - 10.0).abs() < 1e-6, "X ikut tercermin: {}", lo[0]);
        assert!(
            (lo[1] - 2030.0).abs() < 1e-6,
            "Y tidak tercermin: {}",
            lo[1]
        );
        assert!(signed_area(&p.outline) > 0.0, "winding sisi bawah CW");
    }

    #[test]
    fn pin_depth_reaches_spoilboard_and_flute_is_long_enough() {
        let sh = test_sheet(vec![part()]);
        let cfg = pin_cfg("y", 6.0);
        let (pins, pass) =
            build_registration_pins(&sh, &cfg, &default_tools(), "mdf", 5.0).unwrap();
        assert!(pins.iter().all(|p| p.depth_mm >= 20.0));
        let tool = default_tools()
            .into_iter()
            .find(|t| t.id == pass.tool_id)
            .unwrap();
        assert!(tool.flute_length_mm >= pins[0].depth_mm);
    }

    #[test]
    fn chamfer_cuts_the_requested_width() {
        let sh = test_sheet(vec![part()]);
        let cfg = ChamferConfig {
            enabled: true,
            tool_id: "vbit_90_12".to_string(),
            width_mm: 2.0,
        };
        let passes = generate_chamfer_for_sheet(&sh, "top", &default_tools(), "mdf", &cfg, 5.0);
        let p = &passes[0];
        let depth = p
            .segments
            .iter()
            .map(|s| s.to[2].min(s.from[2]))
            .fold(0.0f64, f64::min)
            .abs();
        let actual_w = depth - 1.0; // depth * tan(45) - offset 0.5 * w
        assert!((actual_w - 2.0).abs() < 0.05, "lebar chamfer {actual_w}");
    }

    #[test]
    fn shallow_vcarve_still_emits_segments_within_cone_height() {
        let mut p = part();
        p.v_carve_contours.push(vec![
            [100.0, 100.0],
            [300.0, 100.0],
            [300.0, 200.0],
            [100.0, 200.0],
        ]);
        let sh = test_sheet(vec![p]);
        let cfg = VCarveConfig {
            enabled: true,
            tool_id: "vbit_60_12".to_string(),
            flat_depth_mm: 1.0,
        };
        let passes = generate_vcarve_for_sheet(&sh, "top", &default_tools(), "mdf", &cfg, 5.0);
        assert!(!passes.is_empty(), "V-carve menghasilkan 0 segmen");
        let min_z = passes[0]
            .segments
            .iter()
            .map(|s| s.to[2].min(s.from[2]))
            .fold(0.0f64, f64::min);
        let cone_h = 6.0 / (30.0_f64.to_radians().tan());
        assert!(min_z >= -cone_h - 1e-6, "V-bit menembus bodi");
    }

    #[test]
    fn pins_are_flip_invariant_and_asymmetric_under_180_degrees() {
        for axis in ["x", "y"] {
            let sh = test_sheet(vec![part()]);
            let (pins, _) =
                build_registration_pins(&sh, &pin_cfg(axis, 6.0), &default_tools(), "mdf", 5.0)
                    .unwrap();
            assert_eq!(pins.len(), 3);
            for pin in &pins {
                let m = mirror_xy(pin.top_xy_mm, sh.width_mm, sh.length_mm, axis);
                assert!(
                    (m[0] - pin.top_xy_mm[0]).abs() < 1e-6
                        && (m[1] - pin.top_xy_mm[1]).abs() < 1e-6,
                    "{axis}: pin {} is not on the mirror axis: {m:?} vs {:?}",
                    pin.index,
                    pin.top_xy_mm
                );
                assert!(
                    (pin.bottom_xy_mm[0] - pin.top_xy_mm[0]).abs() < 1e-6
                        && (pin.bottom_xy_mm[1] - pin.top_xy_mm[1]).abs() < 1e-6,
                    "{axis}: bottom pin must coincide with top pin"
                );
                let rot = [
                    sh.width_mm - pin.top_xy_mm[0],
                    sh.length_mm - pin.top_xy_mm[1],
                ];
                assert!(
                    pins.iter().all(|q| (q.top_xy_mm[0] - rot[0]).abs() > 1e-6
                        || (q.top_xy_mm[1] - rot[1]).abs() > 1e-6),
                    "{axis}: 180-degree flip must not reproduce the pin pattern"
                );
            }
        }
    }

    #[test]
    fn pins_keep_margin_from_edges_and_parts_and_use_a_6mm_capable_tool() {
        let sh = test_sheet(vec![part()]);
        let (pins, pass) =
            build_registration_pins(&sh, &pin_cfg("x", 6.0), &default_tools(), "mdf", 5.0).unwrap();
        let clear = 3.0 + 3.0; // pin radius + 3 mm part clearance
        for pin in &pins {
            let (x, y) = (pin.top_xy_mm[0], pin.top_xy_mm[1]);
            assert!(x >= 3.0 + 2.0 && x <= sh.width_mm - 3.0 - 2.0);
            assert!(y >= 3.0 + 2.0 && y <= sh.length_mm - 3.0 - 2.0);
            assert!(
                x < 10.0 - clear || x > 610.0 + clear || y < 10.0 - clear || y > 410.0 + clear,
                "pin {:?} intrudes into the part",
                pin.top_xy_mm
            );
        }
        let tool = default_tools()
            .into_iter()
            .find(|t| t.id == pass.tool_id)
            .expect("tool ditemukan");
        assert!(
            tool.diameter_mm >= 6.0 - 0.05,
            "pisau lebih kecil dari lubang pasak"
        );
        assert!(
            tool.flute_length_mm >= pins[0].depth_mm,
            "flute tidak cukup dalam"
        );
    }

    #[test]
    fn exact_drill_is_used_and_missing_tool_is_an_error() {
        let sh = test_sheet(vec![part()]);
        let (_, pass) =
            build_registration_pins(&sh, &pin_cfg("x", 5.0), &default_tools(), "mdf", 5.0).unwrap();
        assert_eq!(pass.tool_id, "drill_5");

        let only_big = vec![default_tools()[7].clone()]; // drill_8
        let err =
            build_registration_pins(&sh, &pin_cfg("x", 6.0), &only_big, "mdf", 5.0).unwrap_err();
        assert_eq!(err.level, "error");
        assert_eq!(err.code, "pin_tool_unavailable");
    }
}
