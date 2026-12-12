use crate::geom2d::{
    bbox_2d, dist, ensure_ccw, fit_circle, offset_polygon, raster_x_intervals, signed_area,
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
            spindle_rpm: 4500,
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
            spindle_rpm: 3800,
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
            plunge_rate_mm_min: 400.0,
            spindle_rpm: 2400,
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
            plunge_rate_mm_min: 360.0,
            spindle_rpm: 1200,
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
    match tool.id.as_str() {
        "comp_6" => Some(6.0),
        "comp_8" => Some(8.0),
        _ => None,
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
    let min_rpm: u32 = match base.tool_type.as_str() {
        "forstner" => 800,
        "drill" => 1200,
        _ => 3000,
    };
    let mut pass_depth_mm = (base.pass_depth_mm * mat.pass_depth_multiplier).max(0.4);
    if let Some(entry) = compression_hpl_entry(&base, material_id) {
        pass_depth_mm = pass_depth_mm.max(entry);
    }
    // Existing SketchUp models can carry the old factory RPM values.
    let ceiling = match (base.tool_type.as_str(), base.id.as_str()) {
        ("drill", "drill_5") => 4500,
        ("drill", "drill_8") => 3800,
        ("forstner", "forstner_15") => 2400,
        ("forstner", "forstner_35") => 1200,
        _ => base.spindle_rpm,
    };
    ToolSpec {
        pass_depth_mm,
        feed_rate_mm_min: (base.feed_rate_mm_min * mat.feed_multiplier)
            .clamp(1.0, crate::model::MAX_CUT_FEED_MM_MIN),
        plunge_rate_mm_min: (base.plunge_rate_mm_min * mat.feed_multiplier)
            .clamp(1.0, crate::model::MAX_PLUNGE_FEED_MM_MIN),
        spindle_rpm: ((base.spindle_rpm.min(ceiling) as f64) * mat.rpm_multiplier)
            .round()
            .max(min_rpm as f64) as u32,
        ..base
    }
}

pub fn z_passes(total_depth: f64, pass_depth: f64) -> Vec<f64> {
    // Cap the pass count: an unbounded depth/step ratio used to allocate an
    // arbitrarily large segment list (OOM on malformed payloads).
    if !total_depth.is_finite() || total_depth <= 0.0 {
        return Vec::new();
    }
    let depth = total_depth.min(100_000.0);
    let step = pass_depth.max(0.25).min(100_000.0);
    let count = ((depth / step).ceil().max(1.0) as usize).clamp(1, 4096);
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
    if closed_poly.len() < 3 {
        return Vec::new();
    }
    let passes = z_passes(total_depth, tool.pass_depth_mm);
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
        let mut raw: Vec<(f64, f64)> = (0..count)
            .map(|k| {
                let c = (k as f64 + 0.5) * step;
                ((c - gap * 0.5).max(0.0), (c + gap * 0.5).min(perim))
            })
            .collect();
        raw.sort_by(|a, b| a.0.total_cmp(&b.0));
        let mut merged: Vec<(f64, f64)> = Vec::with_capacity(raw.len());
        for (ts, te) in raw {
            if let Some(last) = merged.last_mut() {
                if ts <= last.1 + 1e-6 {
                    last.1 = last.1.max(te);
                    continue;
                }
            }
            merged.push((ts, te));
        }
        merged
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

    let mut prev_z: f64 = 1.5;
    let mut end_xy = start;
    for (pass_index, &z_target) in passes.iter().enumerate() {
        // Any pass deeper than the tab height must keep the bridges standing;
        // cutting them on the penultimate pass leaves the part loose.
        let intervals: &[(f64, f64)] = if z_target < tab_z - 1e-6 {
            tab_intervals.as_slice()
        } else {
            &[]
        };

        // Lead-in. A ramp consumes the first part of edge 0, so start the
        // perimeter walk at the ramp exit instead of skipping that edge.
        let mut cur_pt = start;
        let mut s_cursor = 0.0;
        let e0_len = edge_lens[0].max(1e-3);
        let p1 = closed_poly[1];
        let dz = (prev_z - z_target).max(0.0);
        let needed = (dz / 9.9_f64.to_radians().tan()).max(ramp_len);
        let uninterrupted = intervals
            .first()
            .map_or(e0_len, |&(entry, _)| e0_len.min(entry));
        let ramp_exit = if ramp_len > 1.0 && needed <= uninterrupted {
            let ramp_frac = needed / e0_len;
            let rx = start[0] + (p1[0] - start[0]) * ramp_frac;
            let ry = start[1] + (p1[1] - start[1]) * ramp_frac;
            let dxy = (ramp_frac * e0_len).max(1e-3);
            let angle = dz.atan2(dxy);
            let feed_cap = tool.plunge_rate_mm_min / angle.sin().max(1e-3);
            let ramp_feed = tool.feed_rate_mm_min.min(feed_cap);
            segs.push(ToolpathSegment {
                from: [start[0], start[1], prev_z],
                to: [rx, ry, z_target],
                move_kind: "ramp".to_string(),
                feed_mm_min: ramp_feed,
            });
            cur_pt = [rx, ry];
            s_cursor = ramp_frac * e0_len;
            Some(cur_pt)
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
        if let Some(exit) = ramp_exit {
            // The ramp left a wedge on edge 0. Clean its tab-free run at
            // target depth, then lift before returning to the next pass.
            segs.push(ToolpathSegment {
                from: [start[0], start[1], z_target],
                to: [exit[0], exit[1], z_target],
                move_kind: "cut".to_string(),
                feed_mm_min: tool.feed_rate_mm_min,
            });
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
        let rows: Vec<_> = (0..10_000)
            .map(|i| b_min[1] + step * (i as f64 + 0.5))
            .take_while(|&y| y <= b_max[1] - step * 0.25)
            .collect();
        let intervals = raster_x_intervals(&wall_loop, &rows);
        for &z in &passes {
            let mut dir_right = true;
            for (&y, spans) in rows.iter().zip(&intervals) {
                for &(x0, x1) in spans {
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
            }
            // Final wall cleanup pass
            segs.extend(build_profile_segments(
                &wall_loop, -z, tool, safe_z, 0.0, 0, 0.0, 0.0, 0.0,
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
    let can_orbit = hole_dia > tool.diameter_mm + 0.05
        && matches!(
            tool.tool_type.as_str(),
            "end_mill" | "down_cut" | "compression"
        );
    let effective_mode = if mode == "helical" && can_orbit {
        "helical"
    } else {
        "peck"
    };

    if effective_mode == "helical" {
        let steps_per_turn = 32usize;
        // Polygon vertices must lie on the hole wall, not inside it.
        let orbit_r = ((hole_dia - tool.diameter_mm) * 0.5)
            / (std::f64::consts::PI / steps_per_turn as f64).cos();
        let chord = 2.0 * orbit_r * (std::f64::consts::PI / steps_per_turn as f64).sin();
        // A small orbit needs a shallower pitch to keep Z under control.
        let pitch_limit = chord * steps_per_turn as f64 * 9.0_f64.to_radians().tan();
        let turns = (depth_mm / tool.pass_depth_mm.min(pitch_limit))
            .ceil()
            .max(1.0) as usize;
        if turns > 1024 {
            return segs;
        }
        let total_steps = turns * steps_per_turn;
        let sx = center[0] + orbit_r;
        let sy = center[1];
        segs.push(ToolpathSegment {
            from: [sx, sy, safe_z],
            to: [sx, sy, 0.0],
            move_kind: "plunge".to_string(),
            feed_mm_min: tool.plunge_rate_mm_min,
        });
        let dz = depth_mm / total_steps as f64;
        let feed = tool
            .feed_rate_mm_min
            .min(tool.plunge_rate_mm_min * chord.hypot(dz) / dz);
        let mut prev = [sx, sy, 0.0];
        for i in 1..=total_steps {
            let ang = TAU * ((i % steps_per_turn) as f64) / (steps_per_turn as f64);
            let z = -depth_mm * (i as f64) / (total_steps as f64);
            let next = [
                center[0] + orbit_r * ang.cos(),
                center[1] + orbit_r * ang.sin(),
                z,
            ];
            segs.push(ToolpathSegment {
                from: prev,
                to: next,
                move_kind: "cut".to_string(),
                feed_mm_min: feed,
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
    cut_outside_profiles: bool,
    safety: &mut Vec<SafetyCheck>,
) -> Vec<ToolpathPass> {
    let tool = effective_tool(tools, &ops.profile_tool_id, material);
    let hpl_entry = compression_hpl_entry(&tool, material);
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
        });
        return Vec::new();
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
        let cut_depth = piece.thickness_mm + ops.overcut_mm.max(0.0);
        if ops.overcut_mm > 1.5 {
            let too_deep = ops.overcut_mm > 5.0;
            safety.push(SafetyCheck {
                level: if too_deep { "error" } else { "warning" }.to_string(),
                code: if too_deep { "sim_excess_overcut" } else { "excess_overcut" }.to_string(),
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
            let exact_drill = tools
                .iter()
                .find(|t| {
                    matches!(t.tool_type.as_str(), "drill" | "forstner")
                        && (t.diameter_mm - dr.diameter_mm).abs() <= 0.05
                })
                .map(|t| effective_tool(tools, &t.id, material));
            let (use_tool, drill_mode) = if let Some(exact) = &exact_drill {
                (exact, "peck")
            } else if (tool.diameter_mm - dr.diameter_mm).abs() <= 0.05 {
                (&tool, "peck")
            } else if tool.diameter_mm + 0.05 < dr.diameter_mm
                && matches!(
                    tool.tool_type.as_str(),
                    "end_mill" | "down_cut" | "compression"
                )
            {
                if ops.drill_mode != "helical" {
                    safety.push(SafetyCheck {
                        level: "warning".to_string(),
                        code: "drill_requires_helix".to_string(),
                        message: format!(
                            "Lubang Ø{:.1} mm pada {} memakai heliks agar sesuai diameter.",
                            dr.diameter_mm, piece.name
                        ),
                    });
                }
                (&tool, "helical")
            } else {
                safety.push(SafetyCheck {
                    level: "error".to_string(),
                    code: "drill_tool_unavailable".to_string(),
                    message: format!(
                        "Tidak ada mata bor yang cocok untuk lubang {:.1} mm pada {} dalam mode {}.",
                        dr.diameter_mm, piece.name, ops.drill_mode
                    ),
                });
                continue;
            };
            let segs = build_drill_segments(
                dr.center,
                dr.diameter_mm,
                dr.depth_mm.min(piece.thickness_mm + ops.overcut_mm),
                use_tool,
                drill_mode,
                ops.peck_step_mm,
                ops.safe_z_mm,
            );
            if segs.is_empty() {
                safety.push(SafetyCheck {
                    level: "error".to_string(),
                    code: "drill_path_unavailable".to_string(),
                    message: format!(
                        "Lintasan bor Ø{:.1} mm pada {} melewati batas lintasan.",
                        dr.diameter_mm, piece.name
                    ),
                });
            } else {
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
            let (b_min, b_max) = bbox_2d(&pk.points);
            if (b_max[0] - b_min[0]) < tool.diameter_mm || (b_max[1] - b_min[1]) < tool.diameter_mm
            {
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
                safety.push(SafetyCheck {
                    level: "error".to_string(),
                    code: "pocket_path_unavailable".to_string(),
                    message: format!(
                        "Mata pisau tidak dapat membuat lintasan kantong pada {}.",
                        piece.name
                    ),
                });
            }
        }

        // Drill through-holes once, before flipping the intact sheet.
        if side == "top" {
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
                        ramp_length,
                        0,
                        0.0,
                        0.0,
                        ops.overcut_mm,
                    );
                    if !segs.is_empty() {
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
                    }
                } else {
                    safety.push(SafetyCheck {
                        level: "error".to_string(),
                        code: "hole_path_unavailable".to_string(),
                        message: format!(
                            "Mata pisau tidak dapat membuat lintasan lubang tembus pada {}.",
                            piece.name
                        ),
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
                });
                continue;
            }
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
                    ramp_length,
                    ops.tab_count,
                    ops.tab_width_mm,
                    ops.tab_height_mm,
                    ops.overcut_mm,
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
            } else {
                safety.push(SafetyCheck {
                    level: "error".to_string(),
                    code: "profile_path_unavailable".to_string(),
                    message: format!(
                        "Mata pisau tidak dapat membuat lintasan keliling pada {}.",
                        piece.name
                    ),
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
    fn plywood_hpl_compression_pass_clears_upcut_zone() {
        let tools = default_tools();
        for (id, min) in [("comp_6", 6.0), ("comp_8", 8.0)] {
            let tool = super::effective_tool(&tools, id, "plywood_hpl");
            assert!(-super::z_passes(18.3, tool.pass_depth_mm)[0] >= min);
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
    fn tab_state_survives_a_polygon_vertex() {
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
            enters_corner && leaves_corner && !lowers_at_corner,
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
}
