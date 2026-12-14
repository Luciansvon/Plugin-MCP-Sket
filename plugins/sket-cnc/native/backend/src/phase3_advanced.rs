use crate::geom2d::{bbox_2d, ensure_ccw, fit_circle, offset_polygon, signed_area};
use crate::model::{
    ChamferConfig, DoubleSidedConfig, Ops25dConfig, RegistrationPin, SafetyCheck, SheetPlacement,
    Surface3dConfig, ToolSpec, ToolpathPass, ToolpathSegment, VCarveConfig,
};
use crate::phase2_cam25d::{build_drill_segments, drill_tip_height_mm, effective_tool, z_passes};
use std::f64::consts::PI;

const MAX_CHAMFER_SEGMENTS: usize = 250_000;

fn phase3_error(checks: &mut Vec<SafetyCheck>, code: &str, message: impl Into<String>) {
    checks.push(SafetyCheck {
        level: "error".into(),
        code: code.into(),
        message: message.into(),
        part_id: None,
    });
}

fn point_in_polygon(point: [f64; 2], polygon: &[[f64; 2]]) -> bool {
    let mut inside = false;
    for i in 0..polygon.len() {
        let a = polygon[i];
        let b = polygon[(i + 1) % polygon.len()];
        if (a[1] > point[1]) != (b[1] > point[1]) {
            let x = (b[0] - a[0]) * (point[1] - a[1]) / (b[1] - a[1]) + a[0];
            if point[0] < x {
                inside = !inside;
            }
        }
    }
    inside
}

fn contour_valid(poly: &[[f64; 2]]) -> bool {
    if poly.len() < 3
        || !poly.iter().flatten().all(|v| v.is_finite())
        || signed_area(poly).abs() <= 0.01
    {
        return false;
    }
    crate::geom2d::is_simple_polygon(poly)
}

fn orient(a: [f64; 2], b: [f64; 2], c: [f64; 2]) -> f64 {
    (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
}
fn segments_cross(a: [f64; 2], b: [f64; 2], c: [f64; 2], d: [f64; 2]) -> bool {
    let (o1, o2, o3, o4) = (
        orient(a, b, c),
        orient(a, b, d),
        orient(c, d, a),
        orient(c, d, b),
    );
    let on = |p: [f64; 2], q: [f64; 2], r: [f64; 2]| {
        r[0] >= p[0].min(q[0]) - 1e-9
            && r[0] <= p[0].max(q[0]) + 1e-9
            && r[1] >= p[1].min(q[1]) - 1e-9
            && r[1] <= p[1].max(q[1]) + 1e-9
    };
    ((o1 > 1e-9 && o2 < -1e-9 || o1 < -1e-9 && o2 > 1e-9)
        && (o3 > 1e-9 && o4 < -1e-9 || o3 < -1e-9 && o4 > 1e-9))
        || (o1.abs() <= 1e-9 && on(a, b, c))
        || (o2.abs() <= 1e-9 && on(a, b, d))
        || (o3.abs() <= 1e-9 && on(c, d, a))
        || (o4.abs() <= 1e-9 && on(c, d, b))
}

fn parity_contains(point: [f64; 2], contours: &[Vec<[f64; 2]>]) -> bool {
    contours
        .iter()
        .filter(|c| point_in_polygon(point, c))
        .count()
        % 2
        == 1
}

// Round down to the post-processor's 0.001 mm lattice so rounding two
// adjacent rows cannot enlarge their gap beyond the 0.08 mm cusp limit.
fn vcarve_spacing(tan_half: f64, depth: f64) -> f64 {
    let step = (0.16 * tan_half)
        .clamp(0.02, 0.5)
        .min((depth * tan_half).max(0.02));
    (step * 1000.0).floor() / 1000.0
}

fn vcarve_parity_passes(
    sheet: &SheetPlacement,
    side: &str,
    tool: &ToolSpec,
    cfg: &VCarveConfig,
    safe_z: f64,
) -> Result<Vec<ToolpathPass>, &'static str> {
    const LARGE: &str = "vcarve_geometry_too_large";
    const UNREACHABLE: &str = "vcarve_unreachable_geometry";
    let tan_half = (tool.v_angle_deg * PI / 360.0).tan();
    let cone_depth = (tool.diameter_mm * 0.5 / tan_half).min(tool.flute_length_mm);

    let mut result = Vec::new();
    let mut remaining = 250_000usize;
    for piece in sheet
        .pieces
        .iter()
        .filter(|p| p.side == side && !p.v_carve_contours.is_empty())
    {
        let contours = &piece.v_carve_contours;
        let (lo, hi) = contours.iter().fold(
            ([f64::INFINITY; 2], [f64::NEG_INFINITY; 2]),
            |(mut lo, mut hi), c| {
                for q in c {
                    lo[0] = lo[0].min(q[0]);
                    lo[1] = lo[1].min(q[1]);
                    hi[0] = hi[0].max(q[0]);
                    hi[1] = hi[1].max(q[1]);
                }
                (lo, hi)
            },
        );
        let mut segments = Vec::new();
        if cfg.flat_depth_mm > cone_depth + 1e-6 || cfg.flat_depth_mm >= piece.thickness_mm {
            return Err(UNREACHABLE);
        }
        let depth = cfg.flat_depth_mm;
        let radius = depth * tan_half + 0.002;
        // Keep the flat-bottom scallop (cusp height) at or below 0.08 mm.
        let spacing = vcarve_spacing(tan_half, depth);
        let span = hi[1] - lo[1] - 2.0 * radius;
        let rows = (span / spacing).ceil() as usize;
        let edges = contours.iter().map(Vec::len).sum::<usize>();
        if span < 0.0 {
            return Err(UNREACHABLE);
        }
        if rows > 100_000 || rows.saturating_mul(edges) > 10_000_000 {
            return Err(LARGE);
        }
        let levels = z_passes(depth, tool.pass_depth_mm);
        if levels.is_empty() {
            return Err(LARGE);
        }
        // Every even-depth contour owns a separate filled region. An
        // unreachable stroke must not vanish just because another one fits.
        let mut covered: Vec<bool> = contours
            .iter()
            .enumerate()
            .map(|(i, ring)| {
                contours
                    .iter()
                    .enumerate()
                    .filter(|(j, other)| *j != i && point_in_polygon(ring[0], other))
                    .count()
                    % 2
                    == 1
            })
            .collect();
        let areas: Vec<_> = contours.iter().map(|c| signed_area(c).abs()).collect();
        let mut coverage_work = 0usize;
        // Test a vertical link with the same disk clearance as a scanline.
        // If the span changes or an island intervenes, start a new run at safe Z.
        let transposed: Vec<Vec<_>> = contours
            .iter()
            .map(|ring| ring.iter().map(|p| [p[1], p[0]]).collect())
            .collect();
        let mut runs: Vec<Vec<[f64; 2]>> = Vec::new();
        let mut previous = Vec::<usize>::new();
        let mut link_work = 0usize;
        for row in 0..=rows {
            let mut active = Vec::new();
            let y = lo[1] + radius + span * row as f64 / rows.max(1) as f64;
            for (left, right) in
                crate::geom2d::inset_spans(contours.iter().map(Vec::as_slice), y, radius - 1e-8)
            {
                if right - left < 0.002 {
                    continue;
                }
                if covered.contains(&false) {
                    coverage_work += edges;
                    if coverage_work > 12_000_000 {
                        return Err(LARGE);
                    }
                    let mid = [(left + right) * 0.5, y];
                    let Some(owner) = (0..contours.len())
                        .filter(|&i| point_in_polygon(mid, &contours[i]))
                        .min_by(|&a, &b| areas[a].total_cmp(&areas[b]))
                    else {
                        return Err(UNREACHABLE);
                    };
                    covered[owner] = true;
                }
                let (start, end) = if row % 2 == 0 {
                    (left, right)
                } else {
                    (right, left)
                };
                let link = previous.get(active.len()).copied().filter(|&i| {
                    let last = runs[i].last().unwrap();
                    if last[0] != start || link_work.saturating_add(edges) > 12_000_000 {
                        return false;
                    }
                    link_work += edges;
                    crate::geom2d::inset_spans(
                        transposed.iter().map(Vec::as_slice),
                        start,
                        radius - 1e-6,
                    )
                    .iter()
                    .any(|&(a, b)| a <= last[1] && y <= b)
                });
                // Each continuation adds a connector and one raster per level.
                // A new run adds a plunge per level and a final retract.
                let cost = levels.len() * 2 + usize::from(link.is_none());
                remaining = remaining.checked_sub(cost).ok_or(LARGE)?;
                let i = link.unwrap_or_else(|| {
                    runs.push(Vec::new());
                    runs.len() - 1
                });
                runs[i].extend([[start, y], [end, y]]);
                active.push(i);
            }
            previous = active;
        }
        for mut points in runs {
            let mut cursor = [points[0][0], points[0][1], safe_z];
            for &z in &levels {
                for (i, &[x, y]) in points.iter().enumerate() {
                    let to = [x, y, z];
                    segments.push(ToolpathSegment {
                        from: cursor,
                        to,
                        move_kind: if i == 0 { "plunge" } else { "cut" }.into(),
                        feed_mm_min: if i == 0 {
                            tool.plunge_rate_mm_min
                        } else {
                            tool.feed_rate_mm_min
                        },
                    });
                    cursor = to;
                }
                points.reverse();
            }
            segments.push(ToolpathSegment {
                from: cursor,
                to: [cursor[0], cursor[1], safe_z],
                move_kind: "rapid".into(),
                feed_mm_min: 3000.,
            });
        }
        if segments.is_empty() || covered.contains(&false) {
            return Err(UNREACHABLE);
        } else {
            result.push(ToolpathPass {
                id: format!(
                    "vcarve_s{}_{}_{}_parity",
                    sheet.sheet_index, piece.part_id, piece.instance_index
                ),
                sheet_index: sheet.sheet_index,
                side: side.into(),
                operation: "v_carve".into(),
                label: format!("Ukir V {}", piece.name),
                tool_id: tool.id.clone(),
                tool_number: tool.number,
                tool_name: tool.name.clone(),
                spindle_rpm: tool.spindle_rpm,
                segments,
            });
        }
    }
    Ok(result)
}

fn checked_tool<'a>(
    tools: &'a [ToolSpec],
    id: &str,
    material: &str,
    check: &mut Vec<SafetyCheck>,
    expected: &[&str],
) -> Option<ToolSpec> {
    let Some(raw) = tools.iter().find(|t| t.id == id) else {
        phase3_error(
            check,
            "phase3_tool_unavailable",
            format!("Tool '{id}' tidak ditemukan."),
        );
        return None;
    };
    if !expected.iter().any(|kind| raw.tool_type == *kind) {
        phase3_error(
            check,
            "phase3_tool_type",
            format!("Tool '{}' harus bertipe {}.", raw.name, expected.join("/")),
        );
        return None;
    }
    if !raw.diameter_mm.is_finite()
        || raw.diameter_mm <= 0.0
        || !raw.flute_length_mm.is_finite()
        || raw.flute_length_mm <= 0.0
        || !raw.pass_depth_mm.is_finite()
        || raw.pass_depth_mm <= 0.0
    {
        phase3_error(
            check,
            "phase3_tool_dimensions",
            "Diameter, flute, dan kedalaman lintasan tool harus positif dan finite.",
        );
        return None;
    }
    let angle = raw.v_angle_deg;
    if !angle.is_finite() || !(15.0..=150.0).contains(&angle) {
        phase3_error(
            check,
            "phase3_tool_angle",
            "Sudut V-tool harus finite dan berada pada 15–150 derajat.",
        );
        return None;
    }
    Some(effective_tool(tools, id, material))
}

#[cfg(test)]
pub fn generate_vcarve_for_sheet(
    sheet: &SheetPlacement,
    side: &str,
    tools: &[ToolSpec],
    material: &str,
    cfg: &VCarveConfig,
    safe_z: f64,
) -> Vec<ToolpathPass> {
    generate_vcarve_checked(sheet, side, tools, material, cfg, safe_z, &mut Vec::new())
}

pub fn generate_vcarve_checked(
    sheet: &SheetPlacement,
    side: &str,
    tools: &[ToolSpec],
    material: &str,
    cfg: &VCarveConfig,
    safe_z: f64,
    safety: &mut Vec<SafetyCheck>,
) -> Vec<ToolpathPass> {
    if !cfg.enabled {
        return Vec::new();
    }
    if !cfg.flat_depth_mm.is_finite() || cfg.flat_depth_mm <= 0.0 || !safe_z.is_finite() {
        phase3_error(
            safety,
            "invalid_vcarve_config",
            "Kedalaman ukir dan safe Z harus finite; kedalaman harus positif.",
        );
        return Vec::new();
    }
    let Some(tool) = checked_tool(tools, &cfg.tool_id, material, safety, &["v_bit"]) else {
        return Vec::new();
    };

    for p in sheet.pieces.iter().filter(|p| p.side == side) {
        let contours = &p.v_carve_contours;
        if contours.is_empty() {
            continue;
        }

        if contours.iter().map(Vec::len).sum::<usize>() > 4096 {
            phase3_error(
                safety,
                "vcarve_geometry_too_large",
                "Terlalu banyak titik kontur ukiran.",
            );
            return Vec::new();
        }
        if !p.thickness_mm.is_finite()
            || p.thickness_mm <= 0.0
            || contours.iter().any(|c| !contour_valid(c))
        {
            phase3_error(
                safety,
                "ambiguous_vcarve_contour",
                format!(
                    "Kontur V-carve pada '{}' tidak valid atau stok tidak memiliki ketebalan.",
                    p.name
                ),
            );
            return Vec::new();
        }
        let min_y = contours
            .iter()
            .flatten()
            .map(|q| q[1])
            .fold(f64::INFINITY, f64::min);
        let max_y = contours
            .iter()
            .flatten()
            .map(|q| q[1])
            .fold(f64::NEG_INFINITY, f64::max);
        let tan_half = (tool.v_angle_deg * PI / 360.0).tan();
        let radius = cfg.flat_depth_mm * tan_half + 0.002;
        let row_step = vcarve_spacing(tan_half, cfg.flat_depth_mm);
        if (max_y - min_y - 2.0 * radius) / row_step > 100_000.0 {
            phase3_error(
                safety,
                "vcarve_geometry_too_large",
                format!(
                    "Area V-carve '{}' melewati batas resolusi lintasan; geometri tidak dipotong sebagian.",
                    p.name
                ),
            );
            return Vec::new();
        }
        for i in 0..contours.len() {
            for j in i + 1..contours.len() {
                for a in 0..contours[i].len() {
                    for b in 0..contours[j].len() {
                        if segments_cross(
                            contours[i][a],
                            contours[i][(a + 1) % contours[i].len()],
                            contours[j][b],
                            contours[j][(b + 1) % contours[j].len()],
                        ) {
                            phase3_error(
                                safety,
                                "ambiguous_vcarve_contours",
                                format!(
                                    "Batas kontur pada '{}' berpotongan atau bersentuhan; perlindungan pulau tidak dapat dibuktikan.",
                                    p.name
                                ),
                            );
                            return Vec::new();
                        }
                    }
                }
            }
        }
    }
    let passes = match vcarve_parity_passes(sheet, side, &tool, cfg, safe_z) {
        Ok(passes) => passes,
        Err(code) => {
            let message = if code == "vcarve_geometry_too_large" {
                "Lintasan V-carve melampaui batas kerja atau jumlah segmen. Bagi area ukir."
            } else {
                "Kontur V-carve valid tetapi tidak menghasilkan lintasan yang dapat dijangkau."
            };
            phase3_error(safety, code, message);
            return Vec::new();
        }
    };
    // Geometry guard: every emitted cut remains within requested stock depth and cutter cone.
    let cone = (tool.diameter_mm * 0.5) / ((tool.v_angle_deg * 0.5 * PI / 180.0).tan());
    if passes.iter().flat_map(|p| &p.segments).any(|s| {
        s.to[2]
            < -cfg
                .flat_depth_mm
                .min(pieces_thickness(sheet, side))
                .min(cone)
                .min(tool.flute_length_mm)
                - 1e-6
    }) {
        phase3_error(
            safety,
            "vcarve_depth_unreachable",
            "Kedalaman lintasan melampaui stok, flute, atau tinggi kerucut V-bit.",
        );
        return Vec::new();
    }
    passes
}

fn pieces_thickness(sheet: &SheetPlacement, side: &str) -> f64 {
    sheet
        .pieces
        .iter()
        .filter(|p| p.side == side)
        .map(|p| p.thickness_mm)
        .fold(f64::INFINITY, f64::min)
}

#[cfg(test)]
pub fn generate_chamfer_for_sheet(
    sheet: &SheetPlacement,
    side: &str,
    tools: &[ToolSpec],
    material: &str,
    cfg: &ChamferConfig,
    safe_z: f64,
) -> Vec<ToolpathPass> {
    generate_chamfer_for_sheet_unchecked(sheet, side, tools, material, cfg, safe_z)
}

fn generate_chamfer_for_sheet_unchecked(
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
    let mut total_segs = 0usize;
    for piece in &sheet.pieces {
        if piece.side != side {
            continue;
        }
        let Some(chamfer_loop) = offset_polygon(&piece.outline, lateral_offset) else {
            continue;
        };
        let z_steps = z_passes(depth, tool.pass_depth_mm);
        let needed = z_steps.len().checked_mul(chamfer_loop.len().saturating_add(2));
        if z_steps.is_empty()
            || needed.is_none_or(|n| {
                total_segs.checked_add(n).is_none_or(|sum| sum > MAX_CHAMFER_SEGMENTS)
            })
        {
            return Vec::new();
        }
        total_segs += needed.unwrap();
        let mut segs = Vec::with_capacity(needed.unwrap());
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

/// Checked chamfer generation. This implementation chamfers the outer perimeter only.
#[cfg(test)]
pub fn generate_chamfer_checked(
    sheet: &SheetPlacement,
    side: &str,
    tools: &[ToolSpec],
    material: &str,
    cfg: &ChamferConfig,
    safe_z: f64,
    safety: &mut Vec<SafetyCheck>,
) -> Vec<ToolpathPass> {
    let no_tabs = Ops25dConfig {
        tab_count: 0,
        safe_z_mm: safe_z,
        ..Default::default()
    };
    generate_chamfer_checked_with_ops(sheet, side, tools, material, cfg, &no_tabs, false, safety)
}

/// Checked chamfer generation that also prevents active holding tabs from being severed.
pub fn generate_chamfer_checked_with_ops(
    sheet: &SheetPlacement,
    side: &str,
    tools: &[ToolSpec],
    material: &str,
    cfg: &ChamferConfig,
    ops: &Ops25dConfig,
    cut_outside_profiles: bool,
    safety: &mut Vec<SafetyCheck>,
) -> Vec<ToolpathPass> {
    let safe_z = ops.safe_z_mm;
    if !cfg.enabled {
        return Vec::new();
    }
    if !cfg.width_mm.is_finite() || cfg.width_mm <= 0.05 || !safe_z.is_finite() {
        phase3_error(
            safety,
            "invalid_chamfer_config",
            "Lebar chamfer harus finite dan lebih dari 0,05 mm; safe Z harus finite.",
        );
        return Vec::new();
    }
    let Some(tool) = checked_tool(tools, &cfg.tool_id, material, safety, &["v_bit"]) else {
        return Vec::new();
    };
    let half = tool.v_angle_deg * PI / 360.0;
    let tangent = half.tan();
    let wanted_depth = (cfg.width_mm * 1.5) / tangent;
    let max_depth = (tool.diameter_mm * 0.5 / tangent).min(tool.flute_length_mm);
    if wanted_depth > max_depth + 1e-6 {
        phase3_error(
            safety,
            "chamfer_tool_reach",
            format!(
                "Chamfer {:.2} mm perlu kedalaman {:.2} mm; tool hanya mencapai {:.2} mm. Kurangi lebar atau pilih V-bit lebih besar.",
                cfg.width_mm, wanted_depth, max_depth
            ),
        );
        return Vec::new();
    }
    for p in sheet.pieces.iter().filter(|p| p.side == side) {
        if !p.thickness_mm.is_finite()
            || p.thickness_mm <= 0.0
            || !contour_valid(&p.outline)
            || wanted_depth > p.thickness_mm
        {
            phase3_error(
                safety,
                "chamfer_stock_geometry",
                format!(
                    "Outline atau ketebalan '{}' tidak valid untuk chamfer.",
                    p.name
                ),
            );
            return Vec::new();
        }
        let effective_tabs = ops
            .part_tab_counts
            .get(&p.part_id)
            .copied()
            .unwrap_or(ops.tab_count);
        // A bottom profile leaves the holding skin on the top surface.
        let reaches_tab = if cut_outside_profiles {
            matches!(ops.profile_cut_side.as_str(), "outside" | "on" | "inside")
                && wanted_depth > p.thickness_mm - ops.tab_height_mm + 1e-6
        } else {
            side == "top" && wanted_depth >= ops.tab_height_mm - 1e-6
        };
        if effective_tabs > 0 && ops.tab_height_mm > 0.05 && reaches_tab {
            phase3_error(
                safety,
                "chamfer_severs_tabs",
                format!(
                    "Chamfer {:.2} mm pada '{}' mencapai kedalaman {:.2} mm dan akan memutus holding tab setinggi {:.2} mm.",
                    cfg.width_mm, p.name, wanted_depth, ops.tab_height_mm
                ),
            );
            return Vec::new();
        }
        if offset_polygon(&p.outline, -cfg.width_mm)
            .is_none_or(|ring| signed_area(&ring).abs() <= 0.2)
        {
            safety.push(SafetyCheck {
                level: "warning".into(),
                code: "chamfer_exceeds_part_width".into(),
                message: format!(
                    "Chamfer {:.2} mm dapat menghabiskan permukaan sempit pada '{}'.",
                    cfg.width_mm, p.name
                ),
                part_id: Some(p.part_id.clone()),
            });
        }
    }
    let eff_tool = effective_tool(tools, &cfg.tool_id, material);
    let eff_half = (eff_tool.v_angle_deg.clamp(15.0, 150.0) * 0.5) * PI / 180.0;
    let eff_tan = eff_half.tan().max(0.1);
    let lateral_offset = cfg.width_mm * 0.5;
    let eff_depth = ((cfg.width_mm + lateral_offset) / eff_tan)
        .min((eff_tool.diameter_mm * 0.5) / eff_tan);
    let mut planned_segments = 0usize;
    for p in sheet.pieces.iter().filter(|p| p.side == side) {
        let Some(chamfer_loop) = offset_polygon(&p.outline, lateral_offset) else {
            phase3_error(
                safety,
                "chamfer_offset_unreachable",
                "Offset perimeter chamfer gagal; geometri ditolak agar tidak terlewat diam-diam.",
            );
            return Vec::new();
        };
        let raw_layers = (eff_depth / eff_tool.pass_depth_mm).ceil();
        let z_steps = z_passes(eff_depth, eff_tool.pass_depth_mm);
        let segs_per_piece = z_steps.len().checked_mul(chamfer_loop.len().saturating_add(2));
        if !raw_layers.is_finite()
            || z_steps.is_empty()
            || segs_per_piece.is_none_or(|n| {
                planned_segments
                    .checked_add(n)
                    .is_none_or(|sum| sum > MAX_CHAMFER_SEGMENTS)
            })
        {
            phase3_error(
                safety,
                "job_too_large",
                "Lintasan talang tepi melebihi batas segmen aman (250.000). Perbesar kikisan per lapis atau sederhanakan kontur.",
            );
            return Vec::new();
        }
        planned_segments += segs_per_piece.unwrap();
    }
    let passes = generate_chamfer_for_sheet_unchecked(sheet, side, tools, material, cfg, safe_z);
    if passes.len() != sheet.pieces.iter().filter(|p| p.side == side).count() {
        phase3_error(
            safety,
            "chamfer_offset_unreachable",
            "Offset perimeter chamfer gagal; geometri ditolak agar tidak terlewat diam-diam.",
        );
        return Vec::new();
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
#[cfg(test)]
pub fn build_registration_pins(
    sheet: &SheetPlacement,
    cfg: &DoubleSidedConfig,
    tools: &[ToolSpec],
    material: &str,
    safe_z: f64,
) -> Result<(Vec<RegistrationPin>, ToolpathPass), SafetyCheck> {
    build_registration_pins_checked(sheet, cfg, tools, material, safe_z, 2.0)
}

pub fn build_registration_pins_checked(
    sheet: &SheetPlacement,
    cfg: &DoubleSidedConfig,
    tools: &[ToolSpec],
    material: &str,
    safe_z: f64,
    margin_mm: f64,
) -> Result<(Vec<RegistrationPin>, ToolpathPass), SafetyCheck> {
    let dia = cfg.pin_diameter_mm;
    if !dia.is_finite()
        || dia <= 0.0
        || !cfg.pin_depth_mm.is_finite()
        || cfg.pin_depth_mm <= 0.0
        || !margin_mm.is_finite()
        || margin_mm < 0.0
        || !safe_z.is_finite()
    {
        return Err(SafetyCheck {
            level: "error".to_string(),
            code: "invalid_pin_dimensions".to_string(),
            message: "Diameter dan kedalaman pasak penentu posisi harus positif dan finite."
                .to_string(),
            part_id: None,
        });
    }
    let rad = dia * 0.5;
    let edge_clear = rad + margin_mm;
    let part_clear = rad + 3.0 + margin_mm;
    let width = sheet.width_mm;
    let length = sheet.length_mm;
    let axis_raw = cfg.flip_axis.to_ascii_lowercase();
    if axis_raw != "x" && axis_raw != "y" {
        return Err(SafetyCheck {
            level: "error".to_string(),
            code: "invalid_flip_axis".to_string(),
            message: "Sumbu balik harus x atau y.".to_string(),
            part_id: None,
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
            part_id: None,
        });
    }
    if cfg.pin_depth_mm > thickness + 2.0 {
        return Err(SafetyCheck {
            level: "error".into(),
            code: "pin_depth_exceeded".into(),
            message: "Kedalaman minimum pasak melampaui batas alas 2 mm.".into(),
            part_id: None,
        });
    }
    let depth_mm = thickness + 2.0;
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
            part_id: None,
        });
    }

    // Sample the free axis and reject positions that clash with a placed part
    // (expanded by the pin radius plus clearance) or the sheet edge.
    // One millimetre sampling bounds location error. Extremely long axes fail closed.
    if span.ceil() > 100_000.0 {
        return Err(SafetyCheck {
            level: "error".into(),
            code: "pin_sheet_span_invalid".into(),
            message: "Bentang sheet terlalu besar untuk pencarian pasak yang terjamin.".into(),
            part_id: None,
        });
    }
    let samples = (span.ceil() as usize).max(48);
    let boxes: Vec<_> = sheet.pieces.iter().map(|p| bbox_2d(&p.outline)).collect();
    let mut free = Vec::new();
    for i in 0..=samples {
        let v = edge_clear + (span - 2.0 * edge_clear) * (i as f64) / (samples as f64);
        let (x, y) = if axis_is_y { (v, fixed) } else { (fixed, v) };
        let blocked = boxes.iter().any(|(lo, hi)| {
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
            part_id: None,
        });
    }

    // Maximise span, keeping each location clear of every 180-degree reflection.
    let separation = dia + 4.0;
    let mut chosen: Vec<f64> = Vec::new();
    for target in [
        free[0],
        *free.last().unwrap(),
        free[0] + (free.last().unwrap() - free[0]) * 0.35,
    ] {
        if let Some(v) = free
            .iter()
            .copied()
            .filter(|v| {
                (2.0 * v - span).abs() >= separation
                    && chosen
                        .iter()
                        .all(|c| (c - v).abs() >= separation && (c + v - span).abs() >= separation)
            })
            .min_by(|a, b| (a - target).abs().total_cmp(&(b - target).abs()))
        {
            chosen.push(v);
        }
    }
    if chosen.len() < 3 {
        return Err(SafetyCheck {
            level: "error".to_string(),
            code: "no_room_for_pins".to_string(),
            message: "Posisi pasak terlalu rapat untuk diameter yang diminta.".to_string(),
            part_id: None,
        });
    }
    chosen.sort_by(|a, b| b.total_cmp(a));

    let pins: Vec<RegistrationPin> = chosen
        .iter()
        .enumerate()
        .map(|(idx, &v)| {
            let top = if axis_is_y { [v, fixed] } else { [fixed, v] };
            RegistrationPin {
                sheet_index: sheet.sheet_index,
                index: idx + 1,
                top_xy_mm: top,
                bottom_xy_mm: mirror_xy(top, width, length, &cfg.flip_axis),
                diameter_mm: dia,
                depth_mm,
            }
        })
        .collect();

    // Prefer an exact-size drill whose 118-degree cone exits at full pin
    // diameter within the 2 mm spoilboard allowance. Otherwise use helical milling.
    let exact = tools
        .iter()
        .filter(|t| {
            t.tool_type == "drill"
                && (t.diameter_mm - dia).abs() <= 0.05
                && t.flute_length_mm >= depth_mm
                && drill_tip_height_mm(t) <= 2.0 + 1e-6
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
                    "end_mill" | "compression" | "down_cut" | "o_flute"
                ) && t.diameter_mm.is_finite()
                    && t.diameter_mm <= dia - 0.6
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
                        "Tidak ada mata bor {} mm dengan diameter penuh di bawah papan dan tidak ada endmill yang lebih kecil untuk lubang pasak Ø{:.2} mm.",
                        cfg.pin_diameter_mm.round(),
                        dia
                    ),
                    part_id: None,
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

    if top_segs.is_empty() {
        return Err(SafetyCheck {
            level: "error".into(),
            code: "pin_tool_unavailable".into(),
            message: "Tidak ada lintasan pasak yang dapat dijangkau.".into(),
            part_id: None,
        });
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

/// Interpolate the highest 3D relief height at an XY sample. `None` means the
/// mesh does not cover the point, so no air-cut claim can be made there.
fn approx_surface_z(triangles: &[[[f64; 3]; 3]], point: [f64; 2]) -> Option<f64> {
    let mut highest = None;
    for tri in triangles {
        let (a, b, c) = (tri[0], tri[1], tri[2]);
        let denom = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1]);
        if denom.abs() <= 1e-12 {
            continue;
        }
        let l1 = ((b[1] - c[1]) * (point[0] - c[0]) + (c[0] - b[0]) * (point[1] - c[1])) / denom;
        let l2 = ((c[1] - a[1]) * (point[0] - c[0]) + (a[0] - c[0]) * (point[1] - c[1])) / denom;
        let l3 = 1.0 - l1 - l2;
        if l1 >= -1e-6 && l2 >= -1e-6 && l3 >= -1e-6 {
            let z = l1 * a[2] + l2 * b[2] + l3 * c[2];
            highest = Some(highest.map_or(z, |v: f64| v.max(z)));
        }
    }
    highest
}

/// Warn when a V-carve or chamfer cut would land above, or barely below, a 3D
/// relief that is machined on the same side first. The old checked entry points
/// keep their signatures; callers add this diagnostic explicitly.
pub fn check_surface_3d_cuts(
    sheet: &SheetPlacement,
    side: &str,
    surface: Option<&Surface3dConfig>,
    v_carve: Option<&VCarveConfig>,
    chamfer: Option<&ChamferConfig>,
    tools: &[ToolSpec],
    material: &str,
    checks: &mut Vec<SafetyCheck>,
) {
    if !surface.is_some_and(|c| c.enabled) {
        return;
    }
    let chamfer_depth = chamfer.filter(|c| c.enabled).map(|c| {
        let tool = effective_tool(tools, &c.tool_id, material);
        let tan = ((tool.v_angle_deg.clamp(15.0, 150.0) * 0.5) * PI / 180.0)
            .tan()
            .max(0.1);
        ((c.width_mm + c.width_mm * 0.5) / tan).min((tool.diameter_mm * 0.5) / tan)
    });
    let perimeter = |ring: &[[f64; 2]]| {
        let mut pts = Vec::with_capacity(ring.len() * 2);
        for (&a, &b) in ring.iter().zip(ring.iter().cycle().skip(1)) {
            pts.extend([a, [(a[0] + b[0]) * 0.5, (a[1] + b[1]) * 0.5]]);
        }
        pts
    };
    for piece in sheet.pieces.iter().filter(|p| p.side == side) {
        if piece.surface_triangles.is_empty() {
            continue;
        }
        let mut air = false;
        if let Some(cfg) = v_carve.filter(|c| c.enabled) {
            let cut_z = -cfg.flat_depth_mm;
            let contours = &piece.v_carve_contours;
            let above_mesh = |pt| {
                approx_surface_z(&piece.surface_triangles, pt).is_some_and(|z| cut_z > z - 0.05)
            };
            // Bound the grid work even for dense meshes and many letters.
            let cost = piece.surface_triangles.len() + contours.iter().map(Vec::len).sum::<usize>();
            let max_steps = ((12_000_000.0 / cost as f64 / contours.len().max(1) as f64).sqrt()
                as usize)
                .clamp(2, 128);
            air = contours.iter().any(|ring| {
                if ring.len() < 3 {
                    return false;
                }
                if perimeter(ring).into_iter().any(above_mesh) {
                    return true;
                }
                let (lo, hi) = bbox_2d(ring);
                let steps =
                    |axis: usize| ((hi[axis] - lo[axis]).ceil() as usize).clamp(2, max_steps);
                let (nx, ny) = (steps(0), steps(1));
                (1..ny).any(|j| {
                    (1..nx).any(|i| {
                        let pt = [
                            lo[0] + (hi[0] - lo[0]) * i as f64 / nx as f64,
                            lo[1] + (hi[1] - lo[1]) * j as f64 / ny as f64,
                        ];
                        parity_contains(pt, contours) && above_mesh(pt)
                    })
                })
            });
        }
        if !air {
            if let Some(depth) = chamfer_depth {
                air = perimeter(&piece.outline).into_iter().any(|pt| {
                    approx_surface_z(&piece.surface_triangles, pt)
                        .is_some_and(|z| -depth > z - 0.05)
                });
            }
        }
        if air {
            checks.push(SafetyCheck {
                level: "warning".into(),
                code: "air_cut_below_surface_3d".into(),
                message: format!(
                    "Ukiran V / chamfer pada '{}' berada di atas atau terlalu dangkal terhadap relief 3D yang sudah dipapas. Sesuaikan kedalaman agar pisau benar-benar memotong permukaan.",
                    piece.name
                ),
                part_id: Some(piece.part_id.clone()),
            });
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::PlacedPart;
    use crate::phase2_cam25d::default_tools;

    fn tools_with_drill_6() -> Vec<ToolSpec> {
        let mut tools = default_tools();
        let mut bit = tools.iter().find(|t| t.id == "drill_5").unwrap().clone();
        bit.id = "fixture_drill_6".into();
        bit.number = 88;
        bit.diameter_mm = 6.0;
        tools.push(bit);
        tools
    }

    #[test]
    fn pin_rejects_unverified_equal_diameter_endmill() {
        let sh = test_sheet(vec![part()]);
        assert!(
            build_registration_pins(&sh, &pin_cfg("x", 6.), &default_tools(), "mdf", 5.).is_err()
        );
    }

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
            build_registration_pins(&sh, &cfg, &tools_with_drill_6(), "mdf", 5.0).unwrap();
        assert!(pins.iter().all(|p| p.depth_mm >= 20.0));
        let tool = tools_with_drill_6()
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
        let passes =
            generate_chamfer_for_sheet(&sh, "top", &tools_with_drill_6(), "mdf", &cfg, 5.0);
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
        let passes = generate_vcarve_for_sheet(&sh, "top", &tools_with_drill_6(), "mdf", &cfg, 5.0);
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
    fn vcarve_flat_bottom_cusp_stays_below_008_mm() {
        let mut p = part();
        p.v_carve_contours.push(vec![
            [100.0, 100.0],
            [150.0, 100.0],
            [150.0, 150.0],
            [100.0, 150.0],
        ]);
        let sh = test_sheet(vec![p]);
        let cfg = VCarveConfig {
            enabled: true,
            tool_id: "vbit_90_12".into(),
            flat_depth_mm: 1.0,
        };
        let passes = generate_vcarve_for_sheet(&sh, "top", &tools_with_drill_6(), "mdf", &cfg, 5.0);
        assert!(!passes.is_empty(), "V-carve gagal menghasilkan lintasan");
        let mut rows: Vec<f64> = passes[0]
            .segments
            .iter()
            .filter(|s| s.move_kind == "cut")
            .map(|s| s.from[1])
            .collect();
        rows.sort_by(f64::total_cmp);
        rows.dedup_by(|a, b| (*a - *b).abs() <= 1e-9);
        let max_gap = rows.windows(2).map(|w| w[1] - w[0]).fold(0.0_f64, f64::max);
        // 90-degree bit: cusp = (spacing / 2) / tan(45) = spacing / 2.
        assert!(max_gap / 2.0 <= 0.08 + 1e-6, "cusp {}", max_gap / 2.0);
    }

    #[test]
    fn vcarve_above_a_machined_3d_surface_is_warned() {
        let mut p = part();
        p.v_carve_contours.push(vec![
            [100.0, 100.0],
            [200.0, 100.0],
            [200.0, 200.0],
            [100.0, 200.0],
        ]);
        p.surface_triangles = vec![
            [
                [100.0, 100.0, -4.0],
                [200.0, 100.0, -4.0],
                [200.0, 200.0, -4.0],
            ],
            [
                [100.0, 100.0, -4.0],
                [200.0, 200.0, -4.0],
                [100.0, 200.0, -4.0],
            ],
        ];
        let sh = test_sheet(vec![p]);
        let surface = Surface3dConfig {
            enabled: true,
            roughing_tool_id: "endmill_6".into(),
            finishing_tool_id: "ball_6".into(),
            stock_to_leave_mm: 0.5,
            finishing_stepover_pct: 15.0,
            raster_angle_deg: 0.0,
        };
        let shallow = VCarveConfig {
            enabled: true,
            tool_id: "vbit_90_12".into(),
            flat_depth_mm: 1.0,
        };
        let mut checks = Vec::new();
        check_surface_3d_cuts(
            &sh,
            "top",
            Some(&surface),
            Some(&shallow),
            None,
            &default_tools(),
            "mdf",
            &mut checks,
        );
        assert!(
            checks
                .iter()
                .any(|c| { c.code == "air_cut_below_surface_3d" && c.level == "warning" })
        );

        checks.clear();
        let deep = VCarveConfig {
            flat_depth_mm: 6.0,
            ..shallow
        };
        check_surface_3d_cuts(
            &sh,
            "top",
            Some(&surface),
            Some(&deep),
            None,
            &default_tools(),
            "mdf",
            &mut checks,
        );
        assert!(checks.is_empty(), "deep cut should engage the relief");
    }

    #[test]
    fn pins_are_flip_invariant_and_asymmetric_under_180_degrees() {
        for axis in ["x", "y"] {
            let sh = test_sheet(vec![part()]);
            let (pins, _) = build_registration_pins(
                &sh,
                &pin_cfg(axis, 6.0),
                &tools_with_drill_6(),
                "mdf",
                5.0,
            )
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
            build_registration_pins(&sh, &pin_cfg("x", 6.0), &tools_with_drill_6(), "mdf", 5.0)
                .unwrap();
        assert!(!pass.segments.is_empty());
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
        let tool = tools_with_drill_6()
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
            build_registration_pins(&sh, &pin_cfg("x", 5.0), &tools_with_drill_6(), "mdf", 5.0)
                .unwrap();
        assert_eq!(pass.tool_id, "drill_5");

        let only_big = vec![tools_with_drill_6()[7].clone()]; // drill_8
        let err =
            build_registration_pins(&sh, &pin_cfg("x", 6.0), &only_big, "mdf", 5.0).unwrap_err();
        assert_eq!(err.level, "error");
        assert_eq!(err.code, "pin_tool_unavailable");
    }

    #[test]
    fn vcarve_even_odd_fill_keeps_o_island_unmachined() {
        let mut p = part();
        p.v_carve_contours = vec![
            vec![[100., 100.], [300., 100.], [300., 300.], [100., 300.]],
            vec![[160., 160.], [240., 160.], [240., 240.], [160., 240.]],
        ];
        let sh = test_sheet(vec![p]);
        let cfg = VCarveConfig {
            enabled: true,
            tool_id: "vbit_60_12".into(),
            flat_depth_mm: 1.0,
        };
        let mut safety = Vec::new();
        let passes = generate_vcarve_checked(
            &sh,
            "top",
            &tools_with_drill_6(),
            "mdf",
            &cfg,
            5.0,
            &mut safety,
        );
        assert!(safety.is_empty(), "{safety:?}");
        assert!(!passes.is_empty());
        assert!(parity_contains(
            [130., 200.],
            &sh.pieces[0].v_carve_contours
        ));
        assert!(!parity_contains(
            [200., 200.],
            &sh.pieces[0].v_carve_contours
        ));
        assert!(
            passes
                .iter()
                .flat_map(|p| &p.segments)
                .filter(|s| s.move_kind == "cut")
                .all(|s| {
                    parity_contains(
                        [(s.from[0] + s.to[0]) * 0.5, s.from[1]],
                        &sh.pieces[0].v_carve_contours,
                    )
                })
        );
    }

    #[test]
    fn checked_vcarve_rejects_two_point_and_zero_depth_inputs() {
        let mut p = part();
        p.v_carve_contours.push(vec![[0., 0.], [1., 0.]]);
        let sh = test_sheet(vec![p]);
        let cfg = VCarveConfig {
            enabled: true,
            tool_id: "vbit_60_12".into(),
            flat_depth_mm: 1.0,
        };
        let mut safety = Vec::new();
        assert!(
            generate_vcarve_checked(
                &sh,
                "top",
                &tools_with_drill_6(),
                "mdf",
                &cfg,
                5.,
                &mut safety
            )
            .is_empty()
        );
        assert_eq!(safety[0].code, "ambiguous_vcarve_contour");
        safety.clear();
        let zero = VCarveConfig {
            flat_depth_mm: 0.0,
            ..cfg
        };
        assert!(
            generate_vcarve_checked(
                &sh,
                "top",
                &tools_with_drill_6(),
                "mdf",
                &zero,
                5.,
                &mut safety
            )
            .is_empty()
        );
        assert_eq!(safety[0].code, "invalid_vcarve_config");
    }

    #[test]
    fn checked_chamfer_rejects_width_beyond_tool_cone_and_flute() {
        let sh = test_sheet(vec![part()]);
        let cfg = ChamferConfig {
            enabled: true,
            tool_id: "vbit_60_12".into(),
            width_mm: 20.0,
        };
        let mut safety = Vec::new();
        assert!(
            generate_chamfer_checked(
                &sh,
                "top",
                &tools_with_drill_6(),
                "mdf",
                &cfg,
                5.,
                &mut safety
            )
            .is_empty()
        );
        assert_eq!(safety[0].code, "chamfer_tool_reach");
    }

    #[test]
    fn checked_pin_builder_applies_requested_edge_margin() {
        let sh = test_sheet(vec![part()]);
        let (pins, _) = build_registration_pins_checked(
            &sh,
            &pin_cfg("X", 6.),
            &tools_with_drill_6(),
            "mdf",
            5.,
            20.,
        )
        .unwrap();
        assert!(
            pins.iter()
                .all(|p| p.top_xy_mm[0] >= 23.0 && p.top_xy_mm[0] <= sh.width_mm - 23.0)
        );
        assert!(pins.iter().all(|p| p.depth_mm >= 20.0));
        assert!(
            build_registration_pins_checked(
                &sh,
                &pin_cfg("z", 6.),
                &tools_with_drill_6(),
                "mdf",
                5.,
                2.
            )
            .is_err()
        );
    }

    #[test]
    fn unreachable_second_letter_rejects_whole_operation() {
        let mut piece = part();
        piece.v_carve_contours = vec![
            vec![[20., 20.], [120., 20.], [120., 120.], [20., 120.]],
            vec![[150., 30.], [151., 30.], [151., 80.], [150., 80.]],
        ];
        let cfg = VCarveConfig {
            enabled: true,
            tool_id: "vbit_90_12".into(),
            flat_depth_mm: 4.,
        };
        let mut checks = Vec::new();
        assert!(
            generate_vcarve_checked(
                &test_sheet(vec![piece]),
                "top",
                &default_tools(),
                "mdf",
                &cfg,
                5.,
                &mut checks
            )
            .is_empty()
        );
        assert!(
            checks
                .iter()
                .any(|c| c.code == "vcarve_unreachable_geometry")
        );
    }

    #[test]
    fn chamfer_that_severs_tabs_on_thin_panel_is_blocked() {
        let mut thin = part();
        thin.thickness_mm = 6.0;
        let sh = test_sheet(vec![thin]);
        let mut tools = default_tools();
        tools
            .iter_mut()
            .find(|t| t.id == "vbit_90_12")
            .unwrap()
            .flute_length_mm = 12.0;
        let cfg = ChamferConfig {
            enabled: true,
            tool_id: "vbit_90_12".into(),
            width_mm: 3.5,
        };
        let mut ops = Ops25dConfig::default();
        ops.tab_count = 4;
        ops.tab_height_mm = 2.5;
        ops.profile_cut_side = "outside".into();
        let mut safety = Vec::new();
        let passes = generate_chamfer_checked_with_ops(
            &sh,
            "top",
            &tools,
            "mdf",
            &cfg,
            &ops,
            true,
            &mut safety,
        );
        assert!(passes.is_empty());
        assert!(
            safety
                .iter()
                .any(|c| c.code == "chamfer_severs_tabs" && c.level == "error"),
            "expected chamfer_severs_tabs, got: {safety:?}"
        );
    }

    #[test]
    fn chamfer_severs_tabs_for_on_and_inside_cut_sides() {
        let mut tools = default_tools();
        tools
            .iter_mut()
            .find(|t| t.id == "vbit_90_12")
            .unwrap()
            .flute_length_mm = 12.0;
        let cfg = ChamferConfig {
            enabled: true,
            tool_id: "vbit_90_12".into(),
            width_mm: 3.5,
        };
        for cut_side in ["on", "inside"] {
            let mut thin = part();
            thin.thickness_mm = 6.0;
            let sh = test_sheet(vec![thin]);
            let mut ops = Ops25dConfig::default();
            ops.tab_count = 4;
            ops.tab_height_mm = 2.5;
            ops.profile_cut_side = cut_side.into();
            let mut safety = Vec::new();
            let passes = generate_chamfer_checked_with_ops(
                &sh,
                "top",
                &tools,
                "mdf",
                &cfg,
                &ops,
                true,
                &mut safety,
            );
            assert!(passes.is_empty(), "cut_side={cut_side} exported a chamfer");
            assert!(
                safety.iter().any(|c| c.code == "chamfer_severs_tabs"),
                "cut_side={cut_side}: {safety:?}"
            );
        }
    }

    #[test]
    fn double_sided_top_chamfer_cannot_sever_opposite_bottom_tabs() {
        let mut tools = default_tools();
        tools
            .iter_mut()
            .find(|t| t.id == "vbit_90_12")
            .unwrap()
            .flute_length_mm = 12.0;
        let cfg = ChamferConfig {
            enabled: true,
            tool_id: "vbit_90_12".into(),
            width_mm: 3.5,
        };
        let mut top = part();
        top.thickness_mm = 6.0;
        let mut bottom = part();
        bottom.part_id = "p2".into();
        bottom.name = "p2".into();
        bottom.side = "bottom".into();
        bottom.thickness_mm = 6.0;
        let sh = test_sheet(vec![top, bottom]);
        let mut ops = Ops25dConfig::default();
        ops.tab_count = 4;
        ops.tab_height_mm = 2.5;
        ops.profile_cut_side = "outside".into();
        let mut safety = Vec::new();
        // Double-sided top face: no profile cuts on this face, but bottom tabs exist.
        let passes = generate_chamfer_checked_with_ops(
            &sh,
            "top",
            &tools,
            "mdf",
            &cfg,
            &ops,
            false,
            &mut safety,
        );
        assert!(
            passes.is_empty(),
            "top chamfer was exported over bottom tabs"
        );
        assert!(
            safety.iter().any(|c| c.code == "chamfer_severs_tabs"),
            "expected chamfer_severs_tabs, got: {safety:?}"
        );
    }

    #[test]
    fn surface_3d_center_pit_warns_for_shallower_vcarve_contour() {
        let mut p = part();
        p.width_mm = 100.0;
        p.height_mm = 100.0;
        p.outline = vec![[0.0, 0.0], [100.0, 0.0], [100.0, 100.0], [0.0, 100.0]];
        p.v_carve_contours = vec![vec![[20.0, 20.0], [80.0, 20.0], [80.0, 80.0], [20.0, 80.0]]];
        // Four corners are at Z=0, while the center (50, 50) drops to Z=-6 mm.
        p.surface_triangles = vec![
            [[40.0, 40.0, -6.0], [60.0, 40.0, -6.0], [60.0, 60.0, -6.0]],
            [[40.0, 40.0, -6.0], [60.0, 60.0, -6.0], [40.0, 60.0, -6.0]],
        ];
        let sh = test_sheet(vec![p]);
        let s3d = Surface3dConfig {
            enabled: true,
            roughing_tool_id: "endmill_6".into(),
            finishing_tool_id: "ball_6".into(),
            stock_to_leave_mm: 0.8,
            finishing_stepover_pct: 15.0,
            raster_angle_deg: 0.0,
        };
        let vc = VCarveConfig {
            enabled: true,
            tool_id: "vbit_90_12".into(),
            flat_depth_mm: 2.0,
        };
        let mut checks = Vec::new();
        check_surface_3d_cuts(
            &sh,
            "top",
            Some(&s3d),
            Some(&vc),
            None,
            &default_tools(),
            "mdf",
            &mut checks,
        );
        assert!(
            checks.iter().any(|c| c.code == "air_cut_below_surface_3d"),
            "center 3D pit under flat v-carve rectangle must warn: {checks:?}"
        );
    }

    #[test]
    fn double_sided_18mm_top_chamfer_checks_the_remaining_tab_skin() {
        let sh = test_sheet(vec![part()]);
        let cfg = ChamferConfig {
            enabled: true,
            tool_id: "vbit_90_12".into(),
            width_mm: 3.74,
        };
        let mut ops = Ops25dConfig {
            tab_count: 4,
            tab_height_mm: 2.5,
            ..Default::default()
        };
        for (same_face, tabs, blocked) in [(false, 4, true), (true, 4, false), (false, 0, false)] {
            ops.part_tab_counts.insert("p1".into(), tabs);
            let mut checks = Vec::new();
            let passes = generate_chamfer_checked_with_ops(
                &sh,
                "top",
                &default_tools(),
                "mdf",
                &cfg,
                &ops,
                same_face,
                &mut checks,
            );
            assert_eq!(
                checks.iter().any(|c| c.code == "chamfer_severs_tabs"),
                blocked,
                "{checks:?}"
            );
            assert_eq!(passes.is_empty(), blocked);
        }
    }

    #[test]
    fn narrow_chamfer_warns_on_collapsed_face() {
        let mut p = part();
        p.outline = vec![[10., 10.], [13., 10.], [13., 80.], [10., 80.]];
        let cfg = ChamferConfig {
            enabled: true,
            tool_id: "vbit_90_12".into(),
            width_mm: 2.,
        };
        let mut checks = Vec::new();
        generate_chamfer_checked(
            &test_sheet(vec![p]),
            "top",
            &default_tools(),
            "mdf",
            &cfg,
            5.,
            &mut checks,
        );
        assert!(
            checks
                .iter()
                .any(|c| c.code == "chamfer_exceeds_part_width" && c.level == "warning")
        );
    }

    #[test]
    fn acute_bit_signage_respects_cusp_and_segment_limits() {
        let mut p = part();
        for i in 0..10 {
            let x = 20. + 50. * i as f64;
            p.v_carve_contours
                .push(vec![[x, 20.], [x + 30., 20.], [x + 30., 160.], [x, 160.]]);
        }
        let cfg = VCarveConfig {
            enabled: true,
            tool_id: "vbit_90_12".into(),
            flat_depth_mm: 1.,
        };
        let mut tools = default_tools();
        for angle in [15_f64, 30.] {
            tools
                .iter_mut()
                .find(|t| t.id == cfg.tool_id)
                .unwrap()
                .v_angle_deg = angle;
            let mut checks = Vec::new();
            let mut passes = generate_vcarve_checked(
                &test_sheet(vec![p.clone()]),
                "top",
                &tools,
                "mdf",
                &cfg,
                5.,
                &mut checks,
            );
            assert_eq!(passes.len(), 1, "{checks:?}");
            assert!(
                crate::post_processor::prepare_toolpaths(&mut passes, &tools, "mdf", 5.).is_empty()
            );
            let segs = &passes[0].segments;
            assert!(segs.len() < 200_000, "{}", segs.len());
            let mut ys: Vec<_> = segs
                .iter()
                .filter(|s| s.move_kind == "cut" && s.from[1] == s.to[1])
                .map(|s| s.from[1])
                .collect();
            ys.sort_by(f64::total_cmp);
            assert!(ys.len() > 10000);
            assert!(
                ys.windows(2)
                    .all(|w| (w[1] - w[0]) * 0.5 / (angle.to_radians() * 0.5).tan() <= 0.080001)
            );
        }
    }

    #[test]
    fn vcarve_work_budget_is_not_unreachable_geometry() {
        let mut p = part();
        p.v_carve_contours
            .push(vec![[0., 0.], [10., 0.], [10., 20000.], [0., 20000.]]);
        let cfg = VCarveConfig {
            enabled: true,
            tool_id: "vbit_90_12".into(),
            flat_depth_mm: 1.,
        };
        let mut checks = Vec::new();
        assert!(
            generate_vcarve_checked(
                &test_sheet(vec![p]),
                "top",
                &default_tools(),
                "mdf",
                &cfg,
                5.,
                &mut checks
            )
            .is_empty()
        );
        assert_eq!(checks[0].code, "vcarve_geometry_too_large");
    }

    #[test]
    fn surface_probes_follow_perimeter_and_filled_letter_only() {
        let mut p = part();
        p.outline = vec![[0., 0.], [100., 0.], [100., 100.], [0., 100.]];
        p.v_carve_contours = vec![p.outline.clone()];
        p.surface_triangles = vec![
            [[18., 18., -6.], [26., 18., -6.], [18., 26., -6.]],
            [[40., 40., -6.], [70., 40., -6.], [40., 70., -6.]],
        ];
        let surface = Surface3dConfig {
            enabled: true,
            roughing_tool_id: "endmill_6".into(),
            finishing_tool_id: "ball_6".into(),
            stock_to_leave_mm: 0.8,
            finishing_stepover_pct: 15.,
            raster_angle_deg: 0.,
        };
        let vc = VCarveConfig {
            enabled: true,
            tool_id: "vbit_90_12".into(),
            flat_depth_mm: 1.,
        };
        let ch = ChamferConfig {
            enabled: true,
            tool_id: vc.tool_id.clone(),
            width_mm: 1.,
        };
        let mut checks = Vec::new();
        check_surface_3d_cuts(
            &test_sheet(vec![p.clone()]),
            "top",
            Some(&surface),
            None,
            Some(&ch),
            &default_tools(),
            "mdf",
            &mut checks,
        );
        assert!(checks.is_empty());
        p.surface_triangles.pop();
        check_surface_3d_cuts(
            &test_sheet(vec![p.clone()]),
            "top",
            Some(&surface),
            Some(&vc),
            None,
            &default_tools(),
            "mdf",
            &mut checks,
        );
        assert_eq!(checks[0].code, "air_cut_below_surface_3d");
        p.surface_triangles
            .push([[18., 18., 0.], [26., 18., 0.], [18., 26., 0.]]);
        assert_eq!(approx_surface_z(&p.surface_triangles, [20., 20.]), Some(0.));
    }

    #[test]
    fn o_flute_can_bore_a_wider_registration_pin_helically() {
        let mut cutter = default_tools()
            .into_iter()
            .find(|t| t.id == "endmill_6")
            .unwrap();
        cutter.tool_type = "o_flute".into();
        cutter.flute_length_mm = 25.;
        let (pins, pass) = build_registration_pins(
            &test_sheet(vec![part()]),
            &pin_cfg("x", 8.),
            &[cutter],
            "mdf",
            5.,
        )
        .unwrap();
        assert!(!pass.segments.is_empty());
        assert!(pins.iter().all(|pin| pin.depth_mm == 20.));
    }

    #[test]
    fn chamfer_rejects_excessive_segment_budget_before_allocating() {
        let mut tools = default_tools();
        tools
            .iter_mut()
            .find(|t| t.id == "vbit_90_12")
            .unwrap()
            .pass_depth_mm = 0.0001;
        let cfg = ChamferConfig {
            enabled: true,
            tool_id: "vbit_90_12".into(),
            width_mm: 1.5,
        };
        let mut checks = Vec::new();
        let passes = generate_chamfer_checked(
            &test_sheet(vec![part()]),
            "top",
            &tools,
            "mdf",
            &cfg,
            5.0,
            &mut checks,
        );
        assert!(passes.is_empty());
        assert!(checks.iter().any(|c| c.code == "job_too_large"));
    }

    #[test]
    fn pin_drill_8mm_cone_tip_cannot_peck_within_spoilboard_limit() {
        let d8 = vec![tools_with_drill_6()[7].clone()]; // drill_8 only (tip_h ~ 2.403 > 2.0)
        let err =
            build_registration_pins(&test_sheet(vec![part()]), &pin_cfg("x", 8.0), &d8, "mdf", 5.0)
                .unwrap_err();
        assert_eq!(err.code, "pin_tool_unavailable");
    }
}
