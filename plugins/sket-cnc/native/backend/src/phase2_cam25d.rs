use crate::geom2d::{
    bbox_2d, dist, ensure_ccw, fit_circle, offset_polygon, scanline_x_intervals, signed_area,
};
use crate::model::{
    MaterialPreset, Ops25dConfig, PlacedPart, SafetyCheck, SheetPlacement, ToolLibraryResult,
    ToolSpec, ToolpathPass, ToolpathSegment,
};
use std::f64::consts::TAU;

pub fn default_tools() -> Vec<ToolSpec> {
    vec![
        ToolSpec {
            id: "endmill_3".to_string(),
            number: 1,
            name: "Pisau Rata 3 mm (Up-cut)".to_string(),
            tool_type: "end_mill".to_string(),
            diameter_mm: 3.0,
            flutes: 2,
            v_angle_deg: 0.0,
            pass_depth_mm: 2.0,
            stepover_pct: 40.0,
            feed_rate_mm_min: 900.0,
            plunge_rate_mm_min: 300.0,
            spindle_rpm: 16000,
            shank_diameter_mm: 3.175,
            flute_length_mm: 15.0,
            cut_direction: "upcut".to_string(),
            tip_radius_mm: 0.0,
        },
        ToolSpec {
            id: "endmill_6".to_string(),
            number: 2,
            name: "Pisau Rata 6 mm (Up-cut)".to_string(),
            tool_type: "end_mill".to_string(),
            diameter_mm: 6.0,
            flutes: 2,
            v_angle_deg: 0.0,
            pass_depth_mm: 3.5,
            stepover_pct: 45.0,
            feed_rate_mm_min: 1400.0,
            plunge_rate_mm_min: 450.0,
            spindle_rpm: 15000,
            shank_diameter_mm: 6.0,
            flute_length_mm: 22.0,
            cut_direction: "upcut".to_string(),
            tip_radius_mm: 0.0,
        },
        ToolSpec {
            id: "endmill_8".to_string(),
            number: 3,
            name: "Pisau Rata 8 mm (Up-cut)".to_string(),
            tool_type: "end_mill".to_string(),
            diameter_mm: 8.0,
            flutes: 2,
            v_angle_deg: 0.0,
            pass_depth_mm: 4.5,
            stepover_pct: 45.0,
            feed_rate_mm_min: 1600.0,
            plunge_rate_mm_min: 500.0,
            spindle_rpm: 14000,
            shank_diameter_mm: 8.0,
            flute_length_mm: 28.0,
            cut_direction: "upcut".to_string(),
            tip_radius_mm: 0.0,
        },
        ToolSpec {
            id: "comp_6".to_string(),
            number: 4,
            name: "Compression 6 mm (HPL/Plywood)".to_string(),
            tool_type: "compression".to_string(),
            diameter_mm: 6.0,
            flutes: 2,
            v_angle_deg: 0.0,
            pass_depth_mm: 3.5,
            stepover_pct: 45.0,
            feed_rate_mm_min: 1300.0,
            plunge_rate_mm_min: 400.0,
            spindle_rpm: 16000,
            shank_diameter_mm: 6.0,
            flute_length_mm: 22.0,
            cut_direction: "compression".to_string(),
            tip_radius_mm: 0.0,
        },
        ToolSpec {
            id: "comp_8".to_string(),
            number: 5,
            name: "Compression 8 mm (Produksi)".to_string(),
            tool_type: "compression".to_string(),
            diameter_mm: 8.0,
            flutes: 2,
            v_angle_deg: 0.0,
            pass_depth_mm: 4.5,
            stepover_pct: 45.0,
            feed_rate_mm_min: 1500.0,
            plunge_rate_mm_min: 450.0,
            spindle_rpm: 15000,
            shank_diameter_mm: 8.0,
            flute_length_mm: 28.0,
            cut_direction: "compression".to_string(),
            tip_radius_mm: 0.0,
        },
        ToolSpec {
            id: "downcut_6".to_string(),
            number: 6,
            name: "Down-cut 6 mm (Dado/Groove)".to_string(),
            tool_type: "down_cut".to_string(),
            diameter_mm: 6.0,
            flutes: 2,
            v_angle_deg: 0.0,
            pass_depth_mm: 3.0,
            stepover_pct: 40.0,
            feed_rate_mm_min: 1100.0,
            plunge_rate_mm_min: 350.0,
            spindle_rpm: 16000,
            shank_diameter_mm: 6.0,
            flute_length_mm: 22.0,
            cut_direction: "downcut".to_string(),
            tip_radius_mm: 0.0,
        },
        ToolSpec {
            id: "drill_5".to_string(),
            number: 7,
            name: "Mata Bor 5 mm (Shelf Pin)".to_string(),
            tool_type: "drill".to_string(),
            diameter_mm: 5.0,
            flutes: 2,
            v_angle_deg: 118.0,
            pass_depth_mm: 3.0,
            stepover_pct: 100.0,
            feed_rate_mm_min: 600.0,
            plunge_rate_mm_min: 250.0,
            spindle_rpm: 10000,
            shank_diameter_mm: 6.0,
            flute_length_mm: 30.0,
            cut_direction: "upcut".to_string(),
            tip_radius_mm: 0.0,
        },
        ToolSpec {
            id: "drill_8".to_string(),
            number: 8,
            name: "Mata Bor 8 mm (Dowel)".to_string(),
            tool_type: "drill".to_string(),
            diameter_mm: 8.0,
            flutes: 2,
            v_angle_deg: 118.0,
            pass_depth_mm: 3.5,
            stepover_pct: 100.0,
            feed_rate_mm_min: 550.0,
            plunge_rate_mm_min: 220.0,
            spindle_rpm: 9000,
            shank_diameter_mm: 8.0,
            flute_length_mm: 35.0,
            cut_direction: "upcut".to_string(),
            tip_radius_mm: 0.0,
        },
        ToolSpec {
            id: "forstner_15".to_string(),
            number: 9,
            name: "Bor Forstner 15 mm (Minifix)".to_string(),
            tool_type: "forstner".to_string(),
            diameter_mm: 15.0,
            flutes: 2,
            v_angle_deg: 180.0,
            pass_depth_mm: 2.0,
            stepover_pct: 60.0,
            feed_rate_mm_min: 500.0,
            plunge_rate_mm_min: 200.0,
            spindle_rpm: 9000,
            shank_diameter_mm: 8.0,
            flute_length_mm: 18.0,
            cut_direction: "straight".to_string(),
            tip_radius_mm: 0.0,
        },
        ToolSpec {
            id: "forstner_35".to_string(),
            number: 10,
            name: "Bor Forstner 35 mm (Engsel)".to_string(),
            tool_type: "forstner".to_string(),
            diameter_mm: 35.0,
            flutes: 2,
            v_angle_deg: 180.0,
            pass_depth_mm: 1.5,
            stepover_pct: 60.0,
            feed_rate_mm_min: 400.0,
            plunge_rate_mm_min: 180.0,
            spindle_rpm: 7000,
            shank_diameter_mm: 10.0,
            flute_length_mm: 16.0,
            cut_direction: "straight".to_string(),
            tip_radius_mm: 0.0,
        },
        ToolSpec {
            id: "ball_6".to_string(),
            number: 11,
            name: "Pisau Bulat 6 mm (3D)".to_string(),
            tool_type: "ball_nose".to_string(),
            diameter_mm: 6.0,
            flutes: 2,
            v_angle_deg: 0.0,
            pass_depth_mm: 2.5,
            stepover_pct: 15.0,
            feed_rate_mm_min: 1200.0,
            plunge_rate_mm_min: 400.0,
            spindle_rpm: 16000,
            shank_diameter_mm: 6.0,
            flute_length_mm: 22.0,
            cut_direction: "upcut".to_string(),
            tip_radius_mm: 3.0,
        },
        ToolSpec {
            id: "taper_ball_r1".to_string(),
            number: 12,
            name: "Tapered Ball Nose R1.0 (Ukiran)".to_string(),
            tool_type: "tapered_ball".to_string(),
            diameter_mm: 6.0,
            flutes: 2,
            v_angle_deg: 5.26,
            pass_depth_mm: 1.0,
            stepover_pct: 12.0,
            feed_rate_mm_min: 700.0,
            plunge_rate_mm_min: 250.0,
            spindle_rpm: 18000,
            shank_diameter_mm: 6.0,
            flute_length_mm: 30.0,
            cut_direction: "upcut".to_string(),
            tip_radius_mm: 1.0,
        },
        ToolSpec {
            id: "vbit_90_12".to_string(),
            number: 13,
            name: "Pisau V 90° Ø12 mm (Chamfer/Lipat)".to_string(),
            tool_type: "v_bit".to_string(),
            diameter_mm: 12.0,
            flutes: 2,
            v_angle_deg: 90.0,
            pass_depth_mm: 3.0,
            stepover_pct: 20.0,
            feed_rate_mm_min: 1000.0,
            plunge_rate_mm_min: 350.0,
            spindle_rpm: 16000,
            shank_diameter_mm: 6.0,
            flute_length_mm: 12.0,
            cut_direction: "straight".to_string(),
            tip_radius_mm: 0.0,
        },
        ToolSpec {
            id: "vbit_60_12".to_string(),
            number: 14,
            name: "Pisau V 60° Ø12 mm (Detail/Huruf)".to_string(),
            tool_type: "v_bit".to_string(),
            diameter_mm: 12.0,
            flutes: 2,
            v_angle_deg: 60.0,
            pass_depth_mm: 2.5,
            stepover_pct: 15.0,
            feed_rate_mm_min: 800.0,
            plunge_rate_mm_min: 300.0,
            spindle_rpm: 16000,
            shank_diameter_mm: 6.0,
            flute_length_mm: 14.0,
            cut_direction: "straight".to_string(),
            tip_radius_mm: 0.0,
        },
        ToolSpec {
            id: "surfacing_25".to_string(),
            number: 15,
            name: "Pisau Rata Meja Ø25 mm".to_string(),
            tool_type: "surfacing".to_string(),
            diameter_mm: 25.0,
            flutes: 2,
            v_angle_deg: 0.0,
            pass_depth_mm: 1.5,
            stepover_pct: 50.0,
            feed_rate_mm_min: 2500.0,
            plunge_rate_mm_min: 500.0,
            spindle_rpm: 12000,
            shank_diameter_mm: 8.0,
            flute_length_mm: 10.0,
            cut_direction: "straight".to_string(),
            tip_radius_mm: 0.0,
        },
        ToolSpec {
            id: "roundover_r3".to_string(),
            number: 16,
            name: "Pisau Profil Roundover R3 mm".to_string(),
            tool_type: "roundover".to_string(),
            diameter_mm: 12.0,
            flutes: 2,
            v_angle_deg: 0.0,
            pass_depth_mm: 1.5,
            stepover_pct: 20.0,
            feed_rate_mm_min: 900.0,
            plunge_rate_mm_min: 300.0,
            spindle_rpm: 16000,
            shank_diameter_mm: 6.0,
            flute_length_mm: 12.0,
            cut_direction: "straight".to_string(),
            tip_radius_mm: 3.0,
        },
        ToolSpec {
            id: "keyhole_10".to_string(),
            number: 17,
            name: "Pisau Keyhole / T-Slot Ø10 mm".to_string(),
            tool_type: "keyhole".to_string(),
            diameter_mm: 10.0,
            flutes: 2,
            v_angle_deg: 0.0,
            pass_depth_mm: 2.0,
            stepover_pct: 30.0,
            feed_rate_mm_min: 800.0,
            plunge_rate_mm_min: 250.0,
            spindle_rpm: 14000,
            shank_diameter_mm: 6.0,
            flute_length_mm: 14.0,
            cut_direction: "straight".to_string(),
            tip_radius_mm: 0.0,
        },
    ]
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
            rpm_multiplier: 0.8,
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
    ToolSpec {
        pass_depth_mm: (base.pass_depth_mm * mat.pass_depth_multiplier).max(0.4),
        feed_rate_mm_min: (base.feed_rate_mm_min * mat.feed_multiplier).max(150.0),
        plunge_rate_mm_min: (base.plunge_rate_mm_min * mat.feed_multiplier).max(80.0),
        spindle_rpm: ((base.spindle_rpm as f64) * mat.rpm_multiplier).round().max(3000.0) as u32,
        ..base
    }
}

pub fn z_passes(total_depth: f64, pass_depth: f64) -> Vec<f64> {
    let depth = total_depth.max(0.1);
    let step = pass_depth.max(0.25);
    let count = (depth / step).ceil().max(1.0) as usize;
    (1..=count)
        .map(|i| -((depth * (i as f64) / (count as f64)).min(depth)))
        .collect()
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
) -> Vec<ToolpathSegment> {
    if closed_poly.len() < 3 {
        return Vec::new();
    }
    let passes = z_passes(total_depth, tool.pass_depth_mm);
    let mut segs = Vec::new();

    // Compute perimeter & tab intervals along perimeter for the final pass
    let n = closed_poly.len();
    let mut edge_lens = Vec::with_capacity(n);
    let mut perim = 0.0;
    for i in 0..n {
        let l = dist(closed_poly[i], closed_poly[(i + 1) % n]);
        edge_lens.push(l);
        perim += l;
    }

    let tab_intervals: Vec<(f64, f64)> = if tab_count > 0 && tab_width > 0.5 && perim > tab_width * 2.0 {
        let step = perim / (tab_count as f64);
        (0..tab_count)
            .map(|k| {
                let c = (k as f64 + 0.5) * step;
                ((c - tab_width * 0.5).max(0.0), (c + tab_width * 0.5).min(perim))
            })
            .collect()
    } else {
        Vec::new()
    };

    let start = closed_poly[0];
    segs.push(ToolpathSegment {
        from: [start[0], start[1], safe_z],
        to: [start[0], start[1], 1.5],
        move_kind: "rapid".to_string(),
        feed_mm_min: 3000.0,
    });

    let mut prev_z: f64 = 0.5;
    for (p_idx, &z_target) in passes.iter().enumerate() {
        let is_final = p_idx + 1 == passes.len();
        let tab_z = (-total_depth + tab_height).min(0.0);

        // Ramp entry on first edge if ramp_len > 1
        let e0_len = edge_lens[0].max(1e-3);
        let p1 = closed_poly[1];
        if ramp_len > 1.0 && e0_len > 2.0 {
            let ramp_frac = (ramp_len / e0_len).clamp(0.15, 0.85);
            let rx = start[0] + (p1[0] - start[0]) * ramp_frac;
            let ry = start[1] + (p1[1] - start[1]) * ramp_frac;
            segs.push(ToolpathSegment {
                from: [start[0], start[1], prev_z.min(1.5)],
                to: [rx, ry, z_target],
                move_kind: "ramp".to_string(),
                feed_mm_min: tool.plunge_rate_mm_min.max(tool.feed_rate_mm_min * 0.6),
            });
            segs.push(ToolpathSegment {
                from: [rx, ry, z_target],
                to: [p1[0], p1[1], z_target],
                move_kind: "cut".to_string(),
                feed_mm_min: tool.feed_rate_mm_min,
            });
        } else {
            segs.push(ToolpathSegment {
                from: [start[0], start[1], prev_z.min(1.5)],
                to: [start[0], start[1], z_target],
                move_kind: "plunge".to_string(),
                feed_mm_min: tool.plunge_rate_mm_min,
            });
            segs.push(ToolpathSegment {
                from: [start[0], start[1], z_target],
                to: [p1[0], p1[1], z_target],
                move_kind: "cut".to_string(),
                feed_mm_min: tool.feed_rate_mm_min,
            });
        }

        let mut acc_s = e0_len;
        for i in 1..n {
            let a = closed_poly[i];
            let b = closed_poly[(i + 1) % n];
            let elen = edge_lens[i];
            if elen <= 1e-5 {
                continue;
            }
            if is_final && !tab_intervals.is_empty() {
                let s0 = acc_s;
                let s1 = acc_s + elen;
                let mut cur_s = s0;
                let mut cur_pt = a;
                for &(ts, te) in &tab_intervals {
                    if te <= s0 || ts >= s1 {
                        continue;
                    }
                    let cut_start = ts.max(s0);
                    let cut_end = te.min(s1);
                    if cut_start > cur_s + 1e-3 {
                        let f = (cut_start - s0) / elen;
                        let mid = [a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f];
                        segs.push(ToolpathSegment {
                            from: [cur_pt[0], cur_pt[1], z_target],
                            to: [mid[0], mid[1], z_target],
                            move_kind: "cut".to_string(),
                            feed_mm_min: tool.feed_rate_mm_min,
                        });
                        cur_pt = mid;
                    }
                    // Raise over tab
                    let f_end = (cut_end - s0) / elen;
                    let tab_end_pt = [a[0] + (b[0] - a[0]) * f_end, a[1] + (b[1] - a[1]) * f_end];
                    segs.push(ToolpathSegment {
                        from: [cur_pt[0], cur_pt[1], z_target],
                        to: [cur_pt[0], cur_pt[1], tab_z],
                        move_kind: "tab".to_string(),
                        feed_mm_min: tool.feed_rate_mm_min,
                    });
                    segs.push(ToolpathSegment {
                        from: [cur_pt[0], cur_pt[1], tab_z],
                        to: [tab_end_pt[0], tab_end_pt[1], tab_z],
                        move_kind: "tab".to_string(),
                        feed_mm_min: tool.feed_rate_mm_min,
                    });
                    segs.push(ToolpathSegment {
                        from: [tab_end_pt[0], tab_end_pt[1], tab_z],
                        to: [tab_end_pt[0], tab_end_pt[1], z_target],
                        move_kind: "tab".to_string(),
                        feed_mm_min: tool.plunge_rate_mm_min,
                    });
                    cur_pt = tab_end_pt;
                    cur_s = cut_end;
                }
                if cur_s < s1 - 1e-3 {
                    segs.push(ToolpathSegment {
                        from: [cur_pt[0], cur_pt[1], z_target],
                        to: [b[0], b[1], z_target],
                        move_kind: "cut".to_string(),
                        feed_mm_min: tool.feed_rate_mm_min,
                    });
                }
            } else {
                segs.push(ToolpathSegment {
                    from: [a[0], a[1], z_target],
                    to: [b[0], b[1], z_target],
                    move_kind: "cut".to_string(),
                    feed_mm_min: tool.feed_rate_mm_min,
                });
            }
            acc_s += elen;
        }
        prev_z = z_target;
    }

    segs.push(ToolpathSegment {
        from: [start[0], start[1], prev_z],
        to: [start[0], start[1], safe_z],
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
    let ccw = ensure_ccw(poly);
    let r = tool.diameter_mm * 0.5;
    let step = (tool.diameter_mm * (tool.stepover_pct / 100.0)).max(0.4);
    let Some(wall_loop) = offset_polygon(&ccw, -r) else {
        return Vec::new();
    };
    let passes = z_passes(depth_mm, tool.pass_depth_mm);
    let mut segs = Vec::new();

    if strategy == "raster" {
        let (b_min, b_max) = bbox_2d(&wall_loop);
        for &z in &passes {
            let mut y = b_min[1] + step * 0.5;
            let mut dir_right = true;
            while y <= b_max[1] - step * 0.25 {
                let spans = scanline_x_intervals(&wall_loop, y);
                for (x0, x1) in spans {
                    let (sx, ex) = if dir_right { (x0, x1) } else { (x1, x0) };
                    segs.push(ToolpathSegment {
                        from: [sx, y, safe_z],
                        to: [sx, y, z],
                        move_kind: "plunge".to_string(),
                        feed_mm_min: tool.plunge_rate_mm_min,
                    });
                    segs.push(ToolpathSegment {
                        from: [sx, y, z],
                        to: [ex, y, z],
                        move_kind: "cut".to_string(),
                        feed_mm_min: tool.feed_rate_mm_min,
                    });
                    segs.push(ToolpathSegment {
                        from: [ex, y, z],
                        to: [ex, y, safe_z],
                        move_kind: "rapid".to_string(),
                        feed_mm_min: 3000.0,
                    });
                }
                dir_right = !dir_right;
                y += step;
            }
            // Final wall cleanup pass
            segs.extend(build_profile_segments(
                &wall_loop,
                -z,
                tool,
                safe_z,
                0.0,
                0,
                0.0,
                0.0,
            ));
        }
        return segs;
    }

    // Offset concentric rings (inside-out)
    let mut rings = vec![wall_loop.clone()];
    let mut current = wall_loop;
    for _ in 0..48 {
        if let Some(next_ring) = offset_polygon(&current, -step) {
            if signed_area(&next_ring) < 0.5 {
                break;
            }
            rings.push(next_ring.clone());
            current = next_ring;
        } else {
            break;
        }
    }
    rings.reverse();

    for &z in &passes {
        for ring in &rings {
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
        }
    }
    segs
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
    let mut segs = Vec::new();
    let effective_mode = if hole_dia > tool.diameter_mm + 0.6 && mode == "helical" {
        "helical"
    } else if hole_dia > tool.diameter_mm + 0.6 && tool.tool_type != "drill" {
        "helical"
    } else {
        "peck"
    };

    if effective_mode == "helical" {
        let orbit_r = ((hole_dia - tool.diameter_mm) * 0.5).max(0.2);
        let turns = (depth_mm / tool.pass_depth_mm.max(0.5)).ceil().max(1.0) as usize;
        let steps_per_turn = 16usize;
        let total_steps = turns * steps_per_turn;
        let sx = center[0] + orbit_r;
        let sy = center[1];
        segs.push(ToolpathSegment {
            from: [sx, sy, safe_z],
            to: [sx, sy, 0.5],
            move_kind: "rapid".to_string(),
            feed_mm_min: 3000.0,
        });
        let mut prev = [sx, sy, 0.5];
        for i in 1..=total_steps {
            let ang = TAU * ((i % steps_per_turn) as f64) / (steps_per_turn as f64);
            let z = -depth_mm * (i as f64) / (total_steps as f64);
            let next = [center[0] + orbit_r * ang.cos(), center[1] + orbit_r * ang.sin(), z];
            segs.push(ToolpathSegment {
                from: prev,
                to: next,
                move_kind: "cut".to_string(),
                feed_mm_min: tool.feed_rate_mm_min,
            });
            prev = next;
        }
        // Flat bottom cleanup circle
        for i in 1..=steps_per_turn {
            let ang = TAU * (i as f64) / (steps_per_turn as f64);
            let next = [
                center[0] + orbit_r * ang.cos(),
                center[1] + orbit_r * ang.sin(),
                -depth_mm,
            ];
            segs.push(ToolpathSegment {
                from: prev,
                to: next,
                move_kind: "cut".to_string(),
                feed_mm_min: tool.feed_rate_mm_min,
            });
            prev = next;
        }
        segs.push(ToolpathSegment {
            from: prev,
            to: [center[0], center[1], safe_z],
            move_kind: "rapid".to_string(),
            feed_mm_min: 3000.0,
        });
    } else {
        // Peck drilling
        let pecks = z_passes(depth_mm, peck_step.max(0.5));
        segs.push(ToolpathSegment {
            from: [center[0], center[1], safe_z],
            to: [center[0], center[1], 1.5],
            move_kind: "rapid".to_string(),
            feed_mm_min: 3000.0,
        });
        for &z in &pecks {
            segs.push(ToolpathSegment {
                from: [center[0], center[1], 1.5],
                to: [center[0], center[1], z],
                move_kind: "plunge".to_string(),
                feed_mm_min: tool.plunge_rate_mm_min,
            });
            segs.push(ToolpathSegment {
                from: [center[0], center[1], z],
                to: [center[0], center[1], 1.5],
                move_kind: "rapid".to_string(),
                feed_mm_min: 3000.0,
            });
        }
        segs.push(ToolpathSegment {
            from: [center[0], center[1], 1.5],
            to: [center[0], center[1], safe_z],
            move_kind: "rapid".to_string(),
            feed_mm_min: 3000.0,
        });
    }
    segs
}

pub fn generate_25d_for_sheet(
    sheet: &SheetPlacement,
    side: &str,
    tools: &[ToolSpec],
    material: &str,
    ops: &Ops25dConfig,
    safety: &mut Vec<SafetyCheck>,
) -> Vec<ToolpathPass> {
    let tool = effective_tool(tools, &ops.profile_tool_id, material);
    let drill_tool = tools
        .iter()
        .find(|t| t.tool_type == "drill")
        .map(|t| effective_tool(tools, &t.id, material))
        .unwrap_or_else(|| tool.clone());

    if tool.pass_depth_mm > tool.diameter_mm * 1.5 {
        safety.push(SafetyCheck {
            level: "warning".to_string(),
            code: "deep_pass".to_string(),
            message: format!(
                "Kikisan per lapis ({:.1} mm) melebihi 1,5x diameter mata pisau ({:.1} mm).",
                tool.pass_depth_mm, tool.diameter_mm
            ),
        });
    }
    if ops.tab_count == 0 && ops.profile_cut_side == "outside" {
        safety.push(SafetyCheck {
            level: "warning".to_string(),
            code: "no_tabs".to_string(),
            message: "Potong keliling luar tanpa jembatan penahan berisiko membuat kepingan kayu terlempar saat putus.".to_string(),
        });
    }

    let mut drill_passes = Vec::new();
    let mut pocket_passes = Vec::new();
    let mut inside_passes = Vec::new();
    let mut outside_passes = Vec::new();

    for piece in &sheet.pieces {
        let piece_is_side = piece.side == side;
        let cut_depth = piece.thickness_mm + ops.overcut_mm.max(0.0);
        if ops.overcut_mm > 1.5 {
            safety.push(SafetyCheck {
                level: "warning".to_string(),
                code: "excess_overcut".to_string(),
                message: format!(
                    "Kelebihan potong tembus ({:.1} mm) pada {} cukup dalam, pastikan alas korban meja CNC cukup tebal.",
                    ops.overcut_mm, piece.name
                ),
            });
        }

        // 1. Drills on this side
        for (d_idx, dr) in piece.drills.iter().enumerate() {
            if dr.side != side {
                continue;
            }
            if dr.diameter_mm + 0.05 < drill_tool.diameter_mm && dr.diameter_mm + 0.05 < tool.diameter_mm {
                safety.push(SafetyCheck {
                    level: "warning".to_string(),
                    code: "drill_too_small".to_string(),
                    message: format!(
                        "Lubang bor {:.1} mm pada {} lebih kecil dari diameter mata pisau/bor.",
                        dr.diameter_mm, piece.name
                    ),
                });
            }
            let use_tool = if dr.diameter_mm > drill_tool.diameter_mm + 0.6 {
                &tool
            } else {
                &drill_tool
            };
            let segs = build_drill_segments(
                dr.center,
                dr.diameter_mm,
                dr.depth_mm.min(piece.thickness_mm + ops.overcut_mm),
                use_tool,
                &ops.drill_mode,
                ops.peck_step_mm,
                ops.safe_z_mm,
            );
            if !segs.is_empty() {
                drill_passes.push(ToolpathPass {
                    id: format!("drill_s{}_{}_{}", sheet.sheet_index, piece.part_id, d_idx),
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
            let (b_min, b_max) = bbox_2d(&pk.points);
            if (b_max[0] - b_min[0]) < tool.diameter_mm || (b_max[1] - b_min[1]) < tool.diameter_mm {
                safety.push(SafetyCheck {
                    level: "warning".to_string(),
                    code: "pocket_too_narrow".to_string(),
                    message: format!(
                        "Kantong pada {} lebih sempit dari diameter pisau ({:.1} mm).",
                        piece.name, tool.diameter_mm
                    ),
                });
            }
            let segs = build_pocket_segments(
                &pk.points,
                pk.depth_mm.min(piece.thickness_mm),
                &tool,
                &ops.pocket_strategy,
                ops.safe_z_mm,
            );
            if !segs.is_empty() {
                pocket_passes.push(ToolpathPass {
                    id: format!("pocket_s{}_{}_{}", sheet.sheet_index, piece.part_id, p_idx),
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
            }
        }

        // 3. Through holes & 4. Outer profile only once (on piece primary side or top)
        if piece_is_side || side == "top" {
            for (h_idx, hole) in piece.through_holes.iter().enumerate() {
                if let Some(c) = fit_circle(hole) {
                    if c.radius_mm * 2.0 < tool.diameter_mm {
                        safety.push(SafetyCheck {
                            level: "error".to_string(),
                            code: "hole_smaller_than_bit".to_string(),
                            message: format!(
                                "Lubang tembus Ø{:.1} mm pada {} lebih kecil dari mata pisau {:.1} mm.",
                                c.radius_mm * 2.0,
                                piece.name,
                                tool.diameter_mm
                            ),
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
                        ops.ramp_length_mm,
                        0,
                        0.0,
                        0.0,
                    );
                    if !segs.is_empty() {
                        inside_passes.push(ToolpathPass {
                            id: format!("inside_s{}_{}_{}", sheet.sheet_index, piece.part_id, h_idx),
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
                    }
                }
            }

            if side == "top" {
                let offset_dist = match ops.profile_cut_side.as_str() {
                    "outside" => tool.diameter_mm * 0.5,
                    "inside" => -tool.diameter_mm * 0.5,
                    _ => 0.0,
                };
                if let Some(prof_poly) = offset_polygon(&piece.outline, offset_dist) {
                    let segs = build_profile_segments(
                        &prof_poly,
                        cut_depth,
                        &tool,
                        ops.safe_z_mm,
                        ops.ramp_length_mm,
                        ops.tab_count,
                        ops.tab_width_mm,
                        ops.tab_height_mm,
                    );
                    if !segs.is_empty() {
                        outside_passes.push(ToolpathPass {
                            id: format!(
                                "outside_s{}_{}_{}",
                                sheet.sheet_index, piece.part_id, piece.instance_index
                            ),
                            sheet_index: sheet.sheet_index,
                            side: side.to_string(),
                            operation: "profile_outside".to_string(),
                            label: format!("Potong Keliling {} #{}", piece.name, piece.instance_index),
                            tool_id: tool.id.clone(),
                            tool_number: tool.number,
                            tool_name: tool.name.clone(),
                            spindle_rpm: tool.spindle_rpm,
                            segments: segs,
                        });
                    }
                }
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
    fn default_tools_have_all_seventeen_stable_ids() {
        let tools = default_tools();
        assert_eq!(EXPECTED_IDS.len(), tools.len());
        for (tool, id) in tools.iter().zip(EXPECTED_IDS.iter()) {
            assert_eq!(*id, tool.id, "urutan atau ID pisau berubah");
            assert_eq!(
                tool.number as usize,
                tools.iter().position(|t| t.id == tool.id).unwrap() + 1
            );
            assert!(tool.shank_diameter_mm > 0.0);
            assert!(tool.flute_length_mm > 0.0);
        }
        assert_eq!(tools[0].shank_diameter_mm, 3.175);
        assert_eq!(tools[3].cut_direction, "compression");
        assert_eq!(tools[10].tip_radius_mm, 3.0);
        assert_eq!(tools[15].tip_radius_mm, 3.0);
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
}
