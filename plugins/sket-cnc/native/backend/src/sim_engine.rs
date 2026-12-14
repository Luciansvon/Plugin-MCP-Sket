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
    // Same physical lattice on both faces. Include horizontal tab bridges, not through profiles.
    #[serde(skip)]
    blind: BlindGrid,
}

#[derive(Clone, Debug, Default)]
struct BlindGrid {
    grid_w: usize,
    grid_h: usize,
    depths_mm: Vec<f64>,
}

impl SimReport {
    pub fn release_blind_grid(&mut self) {
        self.blind = BlindGrid::default();
    }
}

const MAX_GRID_CELLS: usize = 1_048_576;
const MAX_GRID_DIM: usize = 2048;
const MAX_SIM_STEPS: usize = 4_000_000;
const MAX_OVER_CUT_MM: f64 = 1.0;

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

/// Some catalogs describe the tapered cutter by its tip diameter.
pub(crate) fn cutter_radius(tool: &ToolSpec) -> f64 {
    if tool.tool_type == "tapered_ball" {
        tool.shank_diameter_mm.max(tool.diameter_mm) * 0.5
    } else {
        tool.diameter_mm * 0.5
    }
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
    let radius = cutter_radius(tool);
    let r = radial_dist_mm.min(radius);

    match tool.tool_type.as_str() {
        "end_mill" | "o_flute" | "compression" | "down_cut" | "forstner" | "surfacing"
        | "keyhole" => Some(0.0),
        "ball_nose" => Some(radius - (radius * radius - r * r).max(0.0).sqrt()),
        "tapered_ball" => {
            // Tapered ball noses use a shallow side angle (about 5.26 deg on
            // the furniture T12), not the V-bit angle clamp of 15..150 deg.
            let angle = if tool.v_angle_deg.is_finite() && tool.v_angle_deg > 0.0 {
                tool.v_angle_deg
            } else {
                5.26
            };
            let angle = angle.clamp(0.5, 45.0).to_radians();
            let t = angle.tan();
            match tip_radius(tool, radius) {
                None => None,
                Some(tip) => {
                    let join_radius = tip * angle.cos();
                    if r <= join_radius {
                        Some(tip - (tip * tip - r * r).max(0.0).sqrt())
                    } else {
                        Some(tip * (1.0 - angle.sin()) + (r - join_radius) / t)
                    }
                }
            }
        }
        "v_bit" => {
            let t = cone_half_tan(tool)?;
            Some(r / t)
        }
        "drill" => {
            // 118 deg included angle => 59 deg half angle (not 59/2).
            let t = 59.0_f64.to_radians().tan();
            Some(r / t)
        }
        "roundover" => {
            let tip = tip_radius(tool, radius)?;
            if r <= tip {
                Some(tip - (tip * tip - r * r).max(0.0).sqrt())
            } else {
                Some(tip + (r - tip))
            }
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

fn footprint_radius(tool: Option<&ToolSpec>, max_radius: f64, depth: f64) -> f64 {
    let Some(tool) = tool else { return max_radius };
    if tool_z_offset(tool, max_radius).is_none_or(|z| z <= depth) {
        return max_radius;
    }
    let mut lo = 0.0;
    let mut hi = max_radius;
    for _ in 0..14 {
        let r = (lo + hi) * 0.5;
        if tool_z_offset(tool, r).is_some_and(|z| z <= depth) {
            lo = r;
        } else {
            hi = r;
        }
    }
    hi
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

/// Finds opposing blind cuts that meet through the stock. Cells cut through by
/// an intentional profile operation are excluded, so a normal part outline is
/// not reported as an accidental through-cut.
pub fn check_opposing_cuts(
    top: &SimReport,
    bottom: &SimReport,
    flip_axis: &str,
) -> Vec<crate::model::SafetyCheck> {
    use crate::model::SafetyCheck;

    let a = &top.blind;
    let b = &bottom.blind;
    if top.sheet_index != bottom.sheet_index
        || a.grid_w == 0
        || a.grid_h == 0
        || a.grid_w != b.grid_w
        || a.grid_h != b.grid_h
        || a.depths_mm.len() != a.grid_w.saturating_mul(a.grid_h)
        || b.depths_mm.len() != b.grid_w.saturating_mul(b.grid_h)
    {
        return Vec::new();
    }
    let flip_y = flip_axis.trim().eq_ignore_ascii_case("y");
    let thickness = top.grid.thickness_mm.min(bottom.grid.thickness_mm);
    if !thickness.is_finite() || thickness <= 0.0 {
        return Vec::new();
    }
    let mut hits = 0usize;
    let mut first = None;
    for y in 0..a.grid_h {
        for x in 0..a.grid_w {
            let bottom_x = if flip_y { x } else { a.grid_w - 1 - x };
            let bottom_y = if flip_y { a.grid_h - 1 - y } else { y };
            let ti = y * a.grid_w + x;
            let bi = bottom_y * b.grid_w + bottom_x;
            let top_depth = (-a.depths_mm[ti]).max(0.0);
            let bottom_depth = (-b.depths_mm[bi]).max(0.0);
            if top_depth <= 0.05
                || bottom_depth <= 0.05
                || top_depth + bottom_depth < thickness - 0.05
            {
                continue;
            }
            hits += 1;
            if first.is_none() {
                first = Some((x, y, top_depth, bottom_depth));
            }
        }
    }
    let Some((x, y, td, bd)) = first else {
        return Vec::new();
    };
    vec![SafetyCheck {
        level: "error".to_string(),
        code: "opposing_blind_cuts".to_string(),
        message: format!(
            "Lembar {}: kantong buta sisi atas dan bawah bertemu di sekitar X{:.1} Y{:.1} mm (kedalaman {:.2}+{:.2} mm; {} sel)",
            top.sheet_index + 1,
            (x as f64 + 0.5) * top.grid.width_mm / a.grid_w as f64,
            (y as f64 + 0.5) * top.grid.length_mm / a.grid_h as f64,
            td,
            bd,
            hits
        ),
        part_id: None,
    }]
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
    overcut_mm: f64,
) -> SimReport {
    let width = sheet.width_mm;
    let length = sheet.length_mm;
    let dims_ok = width.is_finite() && length.is_finite() && width > 0.0 && length > 0.0;
    let (view_w, view_h) = if dims_ok {
        let span = width.max(length);
        (
            ((width / span * 256.0).ceil() as usize).max(1),
            ((length / span * 256.0).ceil() as usize).max(1),
        )
    } else {
        (1, 1)
    };

    let thickness_from_parts = sheet
        .pieces
        .iter()
        .map(|p| p.thickness_mm)
        .filter(|t| t.is_finite() && *t > 0.0)
        .fold(None::<f64>, |acc, t| Some(acc.map_or(t, |v| v.max(t))));
    let thickness_mm = thickness_from_parts.unwrap_or_else(|| {
        // No pieces on this sheet: derive stock depth from the cut path itself
        // instead of assuming 18 mm.
        toolpaths
            .iter()
            .filter(|p| p.sheet_index == sheet.sheet_index)
            .flat_map(|p| p.segments.iter())
            .flat_map(|s| [-s.from[2], -s.to[2]])
            .filter(|z| z.is_finite())
            .fold(1.0f64, f64::max)
    });
    let mut collisions = Vec::new();
    let mut blind = BlindGrid::default();
    let sheet_passes: Vec<_> = toolpaths
        .iter()
        .filter(|p| p.sheet_index == sheet.sheet_index && p.side == side)
        .collect();
    if !dims_ok || sheet_passes.is_empty() {
        return SimReport {
            sheet_index: sheet.sheet_index,
            side: side.to_string(),
            grid: build_grid(
                sheet,
                thickness_mm,
                view_w,
                view_h,
                &vec![0.0; view_w * view_h],
            ),
            collisions,
            blind,
        };
    }

    let min_diameter = toolpaths
        .iter()
        .filter(|p| p.sheet_index == sheet.sheet_index)
        .filter_map(|p| tools.iter().find(|t| t.id == p.tool_id))
        .map(|t| t.diameter_mm)
        .fold(6.0f64, f64::min);
    let area_cell = (width * length / MAX_GRID_CELLS as f64).sqrt();
    let cell = (min_diameter / 4.0)
        .clamp(0.5, 1.5)
        .max(width.max(length) / MAX_GRID_DIM as f64)
        .max(if area_cell.is_finite() {
            area_cell
        } else {
            f64::INFINITY
        });
    if !cell.is_finite() || cell <= 0.0 {
        collisions.push(SimCollision {
            kind: "simulation_budget_exceeded".to_string(),
            sheet_index: sheet.sheet_index,
            side: side.to_string(),
            pass_id: String::new(),
            seg_index: 0,
            position_mm: [0.0; 3],
            severity: "error".to_string(),
            message: "Ukuran lembar melampaui batas simulasi yang aman".to_string(),
        });
        return SimReport {
            sheet_index: sheet.sheet_index,
            side: side.to_string(),
            grid: build_grid(
                sheet,
                thickness_mm,
                view_w,
                view_h,
                &vec![0.0; view_w * view_h],
            ),
            collisions,
            blind,
        };
    }
    let grid_w = ((width / cell).floor() as usize).clamp(1, MAX_GRID_DIM);
    let grid_h = ((length / cell).floor() as usize).clamp(1, MAX_GRID_DIM);
    if grid_w.saturating_mul(grid_h) > MAX_GRID_CELLS {
        collisions.push(SimCollision {
            kind: "simulation_budget_exceeded".to_string(),
            sheet_index: sheet.sheet_index,
            side: side.to_string(),
            pass_id: String::new(),
            seg_index: 0,
            position_mm: [0.0; 3],
            severity: "error".to_string(),
            message: "Grid simulasi melampaui batas memori".to_string(),
        });
        return SimReport {
            sheet_index: sheet.sheet_index,
            side: side.to_string(),
            grid: build_grid(
                sheet,
                thickness_mm,
                view_w,
                view_h,
                &vec![0.0; view_w * view_h],
            ),
            collisions,
            blind,
        };
    }
    let mut depths = vec![0.0f64; grid_w * grid_h];
    if toolpaths
        .iter()
        .any(|p| p.sheet_index == sheet.sheet_index && p.side != side)
    {
        blind = BlindGrid {
            grid_w,
            grid_h,
            depths_mm: depths.clone(),
        };
    }
    let cell_w = width / grid_w as f64;
    let cell_h = length / grid_h as f64;

    let mut steps_used = 0usize;
    let mut visits = 0usize;
    let mut budget_exceeded = false;
    for pass in sheet_passes {
        if budget_exceeded {
            break;
        }
        let overcut_invalid =
            !overcut_mm.is_finite() || overcut_mm < 0.0 || overcut_mm > MAX_OVER_CUT_MM;
        if overcut_invalid {
            push_collision(
                &mut collisions,
                "overcut_exceeded",
                sheet,
                side,
                pass,
                0,
                [0.0; 3],
                "error",
                format!("Overcut {:.2} mm di luar rentang 0..=1 mm", overcut_mm),
            );
        }
        let allowance = if pass.operation == "registration_pin" {
            2.0
        } else {
            if overcut_mm.is_finite() {
                overcut_mm.clamp(0.0, MAX_OVER_CUT_MM)
            } else {
                0.0
            }
        };
        let spoil_z = -thickness_mm - allowance - 0.5;
        let floor_z = -thickness_mm - allowance - 1.0;
        let tool = tools.iter().find(|t| t.id == pass.tool_id);
        let Some(cutter) = tool.filter(|tl| tool_z_offset(tl, 0.0).is_some()) else {
            push_collision(
                &mut collisions,
                "invalid_tool_geometry",
                sheet,
                side,
                pass,
                0,
                [0.; 3],
                "error",
                format!(
                    "Geometri pisau '{}' tidak valid untuk simulasi.",
                    pass.tool_id
                ),
            );
            continue;
        };
        let tool_rad = cutter_radius(cutter);
        let flute_len = tool.and_then(|t| {
            if t.flute_length_mm.is_finite() && t.flute_length_mm > 0.0 {
                Some(t.flute_length_mm)
            } else {
                None
            }
        });
        let shank_radius = tool
            .and_then(|t| {
                if t.shank_diameter_mm.is_finite() && t.shank_diameter_mm > 0.0 {
                    Some(t.shank_diameter_mm * 0.5)
                } else {
                    None
                }
            })
            .unwrap_or(tool_rad)
            .max(tool_rad.min(0.5));
        let intentional_profile = matches!(
            pass.operation.as_str(),
            "profile_outside" | "profile_on" | "profile_inside"
        );
        let mut spoil_reported = false;
        let mut oob_reported = false;
        let mut shank_reported = false;
        for (seg_index, seg) in pass.segments.iter().enumerate() {
            let is_rapid = matches!(seg.move_kind.as_str(), "rapid" | "g0" | "G0");
            let dx = seg.to[0] - seg.from[0];
            let dy = seg.to[1] - seg.from[1];
            let len_xy = dx.hypot(dy);
            if !seg.from.iter().chain(&seg.to).all(|v| v.is_finite())
                || !len_xy.is_finite()
                || !(seg.to[2] - seg.from[2]).is_finite()
            {
                push_collision(
                    &mut collisions,
                    "simulation_budget_exceeded",
                    sheet,
                    side,
                    pass,
                    seg_index,
                    seg.from.map(|x| if x.is_finite() { x } else { 0. }),
                    "error",
                    "Lintasan tidak terbatas; simulasi dihentikan".to_string(),
                );
                budget_exceeded = true;
                break;
            }
            let low = seg.from[2].min(seg.to[2]);
            if low >= 0. {
                continue;
            }
            let steps = ((dx / (cell_w * 0.5)).hypot(dy / (cell_h * 0.5)).ceil() as usize).max(1);
            let reach = if flute_len.is_some_and(|f| low < -f) {
                tool_rad.max(shank_radius)
            } else {
                tool_rad
            };
            let rx = cell_radius(reach, cell_w, grid_w);
            let ry = cell_radius(reach, cell_h, grid_h);
            let footprint = (2 * rx + 1) as usize * (2 * ry + 1) as usize;
            visits = visits.saturating_add(steps.saturating_add(1).saturating_mul(footprint));
            if steps > 8192
                || visits > 300_000_000
                || steps_used.saturating_add(steps) > MAX_SIM_STEPS
            {
                push_collision(
                    &mut collisions,
                    "simulation_budget_exceeded",
                    sheet,
                    side,
                    pass,
                    seg_index,
                    seg.from,
                    "error",
                    format!(
                        "Batas simulasi {} sampel per sisi terlampaui",
                        MAX_SIM_STEPS
                    ),
                );
                budget_exceeded = true;
                break;
            }
            steps_used += steps;

            let mut rapid_hit = false;
            let mut shank_hit = false;
            let mut spoil_hit = false;
            let mut oob_hit = false;
            let mut oob_pos = seg.from;
            let mut rapid_pos = seg.from;
            let mut shank_pos = seg.from;
            let mut spoil_pos = seg.from;
            let pure_retract = is_rapid && seg.to[2] > seg.from[2] && len_xy < 1e-4;

            // The vertical entry/exit at the ends of a tab is a through cut.
            let tab_bridge = intentional_profile
                && seg.move_kind == "tab"
                && len_xy > 1e-6
                && (seg.from[2] - seg.to[2]).abs() < 1e-6;
            let track_blind = !blind.depths_mm.is_empty()
                && (tab_bridge || (!intentional_profile && pass.operation != "registration_pin"));
            for s in 0..=steps {
                let t = (s as f64) / (steps as f64);
                let px = seg.from[0] + (seg.to[0] - seg.from[0]) * t;
                let py = seg.from[1] + (seg.to[1] - seg.from[1]) * t;
                let pz = seg.from[2] + (seg.to[2] - seg.from[2]) * t;
                if !px.is_finite() || !py.is_finite() || !pz.is_finite() {
                    continue;
                }
                if pz < 0.0
                    && !oob_reported
                    && !oob_hit
                    && (px - tool_rad < 0.0
                        || px + tool_rad > width
                        || py - tool_rad < 0.0
                        || py + tool_rad > length)
                {
                    let r = footprint_radius(tool, tool_rad, -pz);
                    if px - r < -0.001
                        || px + r > width + 0.001
                        || py - r < -0.001
                        || py + r > length + 0.001
                    {
                        oob_hit = true;
                        oob_pos = [px, py, pz];
                    }
                }

                if pz < spoil_z {
                    spoil_hit = true;
                    spoil_pos = [px, py, pz];
                }
                if pure_retract || pz >= 0.0 {
                    continue;
                }
                let cx = (px / cell_w).floor() as isize;
                let cy = (py / cell_h).floor() as isize;
                let x0 = cx.saturating_sub(rx).max(0);
                let x1 = cx.saturating_add(rx).min(grid_w as isize - 1);
                let y0 = cy.saturating_sub(ry).max(0);
                let y1 = cy.saturating_add(ry).min(grid_h as isize - 1);

                for gy in y0..=y1 {
                    for gx in x0..=x1 {
                        let cell_cx = (gx as f64 + 0.5) * cell_w;
                        let cell_cy = (gy as f64 + 0.5) * cell_h;
                        // Distance to the nearest point in the cell, including cutters
                        // narrower than one cell on large sheets.
                        let dx_box = ((px - cell_cx).abs() - 0.5 * cell_w).max(0.);
                        let dy_box = ((py - cell_cy).abs() - 0.5 * cell_h).max(0.);
                        let d = dx_box.hypot(dy_box);
                        let idx = (gy as usize) * grid_w + gx as usize;
                        let before = depths[idx];
                        if d <= tool_rad {
                            let Some(off) = tool_z_offset(cutter, d) else {
                                continue;
                            };
                            if is_rapid {
                                if pz + off < before - 0.05 {
                                    rapid_hit = true;
                                    rapid_pos = [px, py, pz];
                                }
                            } else {
                                let target_z = (pz + off).max(floor_z);
                                depths[idx] = before.min(target_z);
                                if track_blind {
                                    blind.depths_mm[idx] = blind.depths_mm[idx].min(target_z);
                                }
                            }
                        }
                        if !shank_reported
                            && !shank_hit
                            && d <= shank_radius
                            && let Some(flute) = flute_len.filter(|f| pz < -f)
                        {
                            // A wider cutting head clears the shank first. An equal-width
                            // shank moving laterally still meets the uncut leading wall.
                            let wall = if shank_radius >= tool_rad && len_xy > 1e-6 {
                                before
                            } else {
                                depths[idx]
                            };
                            if wall > pz + flute + 0.05 {
                                shank_hit = true;
                                shank_pos = [px, py, pz];
                            }
                        }
                    }
                }
            }

            if rapid_hit {
                push_collision(
                    &mut collisions,
                    "rapid_collision",
                    sheet,
                    side,
                    pass,
                    seg_index,
                    rapid_pos,
                    "error",
                    format!("G0 rapid menembus material pada Z {:.2} mm", rapid_pos[2]),
                );
            }
            if shank_hit && !shank_reported {
                push_collision(
                    &mut collisions,
                    "shank_gouge",
                    sheet,
                    side,
                    pass,
                    seg_index,
                    shank_pos,
                    "error",
                    format!(
                        "Pemotongan {:.2} mm melebihi panjang flute/kerucut mata pisau",
                        shank_pos[2]
                    ),
                );
                shank_reported = true;
            }
            if oob_hit && !oob_reported {
                push_collision(
                    &mut collisions,
                    "sheet_oob",
                    sheet,
                    side,
                    pass,
                    seg_index,
                    oob_pos,
                    "error",
                    format!(
                        "Pisau keluar lembaran pada ({:.2}, {:.2}) mm",
                        oob_pos[0], oob_pos[1]
                    ),
                );
                oob_reported = true;
            }
            if spoil_hit && !spoil_reported {
                push_collision(
                    &mut collisions,
                    "spoilboard_hit",
                    sheet,
                    side,
                    pass,
                    seg_index,
                    spoil_pos,
                    "error",
                    format!(
                        "Z {:.2} mm menembus spoilboard (batas {:.2} mm)",
                        spoil_pos[2], spoil_z
                    ),
                );
                spoil_reported = true;
            }
        }
    }

    let mut view = vec![0.0f64; view_w * view_h];
    // Gather every overlapping source cell, including when upsampling.
    for y in 0..view_h {
        let rows = y * grid_h / view_h..((y + 1) * grid_h).div_ceil(view_h);
        for x in 0..view_w {
            let cols = x * grid_w / view_w..((x + 1) * grid_w).div_ceil(view_w);
            let mut z = 0.0_f64;
            for gy in rows.clone() {
                for gx in cols.clone() {
                    z = z.min(depths[gy * grid_w + gx]);
                }
            }
            view[y * view_w + x] = z;
        }
    }
    let removed: f64 = depths.iter().map(|&z| (-z).clamp(0., thickness_mm)).sum();
    let mut grid = build_grid(sheet, thickness_mm, view_w, view_h, &view);
    grid.removed_volume_pct =
        (removed / (depths.len() as f64 * thickness_mm) * 1000.0).round() / 10.0;
    SimReport {
        sheet_index: sheet.sheet_index,
        side: side.to_string(),
        grid,
        collisions,
        blind,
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
                surface_triangles: vec![],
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
        for kind in [
            "end_mill",
            "compression",
            "down_cut",
            "forstner",
            "surfacing",
            "keyhole",
        ] {
            let t = tool("t1", kind, 12.0, 90.0, "");
            assert_eq!(tool_z_offset(&t, 5.75), Some(0.0), "{kind}");
        }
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
        assert!((drill_tip - 6.0 / 59.0_f64.to_radians().tan()).abs() < 1e-9);
        let shallow_taper = tool("t1", "tapered_ball", 12.0, 5.26, r#","tip_radius_mm":1.0"#);
        let shallow = tool_z_offset(&shallow_taper, 5.0).unwrap();
        let theta = 5.26_f64.to_radians();
        assert!((shallow - (1.0 - theta.sin() + (5.0 - theta.cos()) / theta.tan())).abs() < 1e-6);
        assert!((tool_z_offset(&round, 5.0).unwrap() - 5.0).abs() < 1e-9);
        assert!((tool_z_offset(&round, 3.0).unwrap() - 3.0).abs() < 1e-9);
        let join = 2.0 * 45.0_f64.to_radians().cos();
        let z = tool_z_offset(&taper, join).unwrap();
        let step = 1e-5;
        assert!((z - 2.0 * (1.0 - 45.0_f64.to_radians().sin())).abs() < 1e-9);
        assert!(((z - tool_z_offset(&taper, join - step).unwrap()) / step - 1.0).abs() < 1e-4);
        assert!(((tool_z_offset(&taper, join + step).unwrap() - z) / step - 1.0).abs() < 1e-6);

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
        let report = simulate_sheet(&sh, "top", &[p], &[tl], 0.0);
        let hit = report
            .collisions
            .iter()
            .find(|c| c.kind == "rapid_collision")
            .expect("rapid through machined material must be reported");
        assert_eq!(hit.severity, "error");
        assert_eq!(hit.seg_index, 1);
    }

    #[test]
    fn test_sim_rapid_retract_of_non_flat_tool_is_not_a_collision() {
        // Regression AUD-04: a ball nose / V-bit / drill retracting vertically used to
        // report rapid_collision on every lift because the check compared the tip Z with
        // the depth map instead of the local cutting-edge Z.
        let sh = sheet(100.0, 100.0, 18.0);
        let cell = 100.0 / 64.0;
        let center = 32.5 * cell;
        for (id, tool_type, v_angle) in [
            ("ball", "ball_nose", 90.0),
            ("vbit", "v_bit", 90.0),
            ("drill", "drill", 118.0),
        ] {
            let tl = tool(id, tool_type, 12.0, v_angle, "");
            let p = pass(vec![
                seg([center, center, -6.0], [center, center, -6.0], "cut"),
                // Lift from the same spot the cut ended at. Neighboring cells were
                // carved to pz + off, so comparing raw pz there is a false positive.
                // The tiny XY move keeps this out of the pure-retract exemption so
                // the regression exercises the local tool_z_offset comparison.
                seg(
                    [center, center, -6.0],
                    [center + 0.02, center, 5.0],
                    "rapid",
                ),
            ]);
            let report = simulate_sheet(&sh, "top", &[p], &[tl], 0.0);
            assert!(
                report
                    .collisions
                    .iter()
                    .all(|c| c.kind != "rapid_collision"),
                "{tool_type} retract was falsely flagged: {:?}",
                report.collisions
            );
        }
    }

    #[test]
    fn test_sim_still_detects_real_rapid_into_stock() {
        let sh = sheet(100.0, 100.0, 18.0);
        let tl = tool("t1", "ball_nose", 12.0, 90.0, "");
        // Vertical plunge into untouched stock must still be an error.
        let down = pass(vec![seg([20.0, 20.0, 2.0], [20.0, 20.0, -6.0], "rapid")]);
        let report = simulate_sheet(&sh, "top", &[down], &[tl.clone()], 0.0);
        let hit = report
            .collisions
            .iter()
            .find(|c| c.kind == "rapid_collision")
            .expect("rapid plunge into solid stock must be reported");
        assert_eq!(hit.severity, "error");

        // Horizontal rapid below the surface of solid stock must also be an error.
        let sideways = pass(vec![seg([20.0, 20.0, -6.0], [30.0, 20.0, -6.0], "rapid")]);
        let report = simulate_sheet(&sh, "top", &[sideways], &[tl.clone()], 0.0);
        assert!(
            report
                .collisions
                .iter()
                .any(|c| c.kind == "rapid_collision"),
            "horizontal rapid through solid stock must be reported"
        );
    }

    #[test]
    fn test_sim_detects_shank_gouge_and_spoilboard_hit() {
        let sh = sheet(200.0, 200.0, 18.0);
        let tl = tool("t1", "end_mill", 6.0, 90.0, r#","flute_length_mm":4.0"#);
        let p = pass(vec![
            seg([100.0, 100.0, -6.0], [110.0, 100.0, -6.0], "cut"),
            seg([120.0, 100.0, -19.0], [130.0, 100.0, -19.0], "cut"),
        ]);
        let report = simulate_sheet(&sh, "top", &[p], &[tl], 0.0);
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
        let report = simulate_sheet(&sh, "top", &[p], &[tl], 0.0);
        assert_eq!(report.grid.grid_w, 1);
        assert_eq!(report.grid.grid_h, 1);
        assert_eq!(report.grid.depths_mm.len(), 1);
        assert!(report.collisions.is_empty());
    }

    #[test]
    fn opposing_blind_pockets_share_stock_coordinates() {
        let stock = sheet(300., 200., 18.);
        let tools = [tool("t1", "end_mill", 6., 0., "")];
        for (axis, x, y) in [("x", 260., 70.), ("y", 40., 130.)] {
            let a = pass(vec![seg([40., 70., 5.], [40., 70., -12.], "plunge")]);
            let mut b = pass(vec![seg([x, y, 5.], [x, y, -10.], "plunge")]);
            b.side = "bottom".into();
            let both = [a, b];
            let top = simulate_sheet(&stock, "top", &both, &tools, 0.);
            let bottom = simulate_sheet(&stock, "bottom", &both, &tools, 0.);
            assert_eq!(
                check_opposing_cuts(&top, &bottom, axis)[0].code,
                "opposing_blind_cuts"
            );
            assert!(
                check_opposing_cuts(&top, &bottom, if axis == "x" { "y" } else { "x" }).is_empty()
            );
        }
    }

    #[test]
    fn small_cutter_hits_stock_between_cell_centers() {
        let stock = sheet(1220., 2440., 18.);
        let tools = [tool("t1", "o_flute", 1.5, 0., "")];
        let p = pass(vec![
            seg([610., 1220., 5.], [610., 1220., -10.], "G0"),
            seg([610., 1220., 0.], [610., 1220., -18.], "plunge"),
        ]);
        let report = simulate_sheet(&stock, "top", &[p], &tools, 0.);
        assert!(
            report
                .collisions
                .iter()
                .any(|c| c.kind == "rapid_collision")
        );
        assert!(report.grid.through_cut_detected);
    }

    #[test]
    fn small_stock_view_has_no_gaps_and_long_thin_stock_uses_directional_steps() {
        let tools = [tool("t1", "end_mill", 6., 0., "")];
        let p = pass(vec![seg([10., 10., 5.], [10., 10., -1.], "plunge")]);
        let report = simulate_sheet(&sheet(20., 20., 18.), "top", &[p], &tools, 0.);
        for y in 110..146 {
            for x in 110..146 {
                assert_eq!(report.grid.depths_mm[y * 256 + x], -1.);
            }
        }
        let p = pass(vec![seg([0.25, 1., -1.], [0.25, 2439., -1.], "cut")]);
        let report = simulate_sheet(
            &sheet(0.5, 2440., 18.),
            "top",
            &[p],
            &[tool("t1", "end_mill", 0.4, 0., "")],
            0.,
        );
        assert!(report.collisions.is_empty(), "{:?}", report.collisions);
        assert_eq!(report.grid.min_z_mm, -1.);
    }

    #[test]
    fn invalid_segments_stop_even_above_material_and_keep_finite_stock() {
        let mut stock = sheet(50., 50., 18.);
        stock.pieces.clear();
        for end in [
            [5., 5., f64::NAN],
            [5., 5., f64::NEG_INFINITY],
            [f64::NAN, 5., 8.],
        ] {
            let p = pass(vec![
                seg([5., 5., 3.], end, "rapid"),
                seg([5., 5., 3.], [5., 5., -3.], "cut"),
            ]);
            let report = simulate_sheet(
                &stock,
                "top",
                &[p],
                &[tool("t1", "end_mill", 6., 0., "")],
                0.,
            );
            assert!(report.grid.thickness_mm.is_finite());
            assert_eq!(report.collisions[0].severity, "error");
            assert!(
                report.collisions[0]
                    .position_mm
                    .iter()
                    .all(|v| v.is_finite())
            );
            assert_eq!(report.grid.min_z_mm, 0.);
        }
    }

    #[test]
    fn invalid_tip_is_never_simulated_as_flat() {
        for kind in ["v_bit", "roundover", "tapered_ball"] {
            let mut t = tool("t1", kind, 6., 0., "");
            t.tip_radius_mm = 0.;
            let p = pass(vec![seg([5., 5., 5.], [5., 5., -2.], "cut")]);
            let report = simulate_sheet(&sheet(20., 20., 18.), "top", &[p], &[t], 0.);
            assert_eq!(report.collisions[0].kind, "invalid_tool_geometry");
            assert_eq!(report.grid.min_z_mm, 0.);
        }
    }

    #[test]
    fn shank_checks_use_cleared_head_and_detect_rapid_into_narrow_hole() {
        let stock = sheet(80., 80., 18.);
        let hole = pass(vec![seg([40., 40., 5.], [40., 40., -15.], "plunge")]);
        for (kind, d) in [("surfacing", 25.), ("forstner", 35.)] {
            let mut t = tool("t1", kind, d, 0., "");
            t.flute_length_mm = 8.;
            t.shank_diameter_mm = 10.;
            let report = simulate_sheet(&stock, "top", std::slice::from_ref(&hole), &[t], 0.);
            assert!(report.collisions.is_empty(), "{:?}", report.collisions);
        }
        let mut drill = tool("t1", "end_mill", 5., 0., "");
        drill.flute_length_mm = 18.;
        let mut narrow = tool("t2", "end_mill", 4., 0., "");
        narrow.flute_length_mm = 8.;
        narrow.shank_diameter_mm = 10.;
        let mut rapid = pass(vec![seg([40., 40., 5.], [40., 40., -14.], "G0")]);
        rapid.tool_id = "t2".into();
        let report = simulate_sheet(&stock, "top", &[hole, rapid], &[drill, narrow], 0.);
        assert!(report.collisions.iter().any(|c| c.kind == "shank_gouge"));
        assert!(
            !report
                .collisions
                .iter()
                .any(|c| c.kind == "rapid_collision")
        );
    }

    #[test]
    fn mirrored_bottom_tab_meets_top_relief_or_rabbet_only_at_full_depth() {
        let stock = sheet(100., 60., 18.);
        let tools = [tool("t1", "end_mill", 6., 0., "")];
        for op in ["surface_3d_finishing", "surface_3d_roughing", "pocket"] {
            for profile in ["profile_on", "profile_outside", "profile_inside"] {
                for (z, severed) in [(-3.45, true), (-1.5, false)] {
                    let mut a = pass(vec![seg([16., 20., z], [34., 20., z], "cut")]);
                    a.operation = op.into();
                    let mut b = pass(vec![
                        seg([66., 20., -18.], [66., 20., -15.5], "tab"),
                        seg([66., 20., -15.5], [84., 20., -15.5], "tab"),
                        seg([84., 20., -15.5], [84., 20., -18.], "tab"),
                        seg([84., 20., -18.], [94., 20., -18.], "cut"),
                    ]);
                    b.side = "bottom".into();
                    b.operation = profile.into();
                    let both = [a, b];
                    let top = simulate_sheet(&stock, "top", &both, &tools, 0.);
                    let bottom = simulate_sheet(&stock, "bottom", &both, &tools, 0.);
                    assert_eq!(
                        !check_opposing_cuts(&top, &bottom, "x").is_empty(),
                        severed,
                        "{op} {profile} {z}"
                    );
                }
            }
        }
    }

    #[test]
    fn generated_peck_rapid_reenters_only_removed_stock() {
        let tools = crate::phase2_cam25d::default_tools();
        let tool = crate::phase2_cam25d::effective_tool(&tools, "drill_5", "mdf");
        let mut p = pass(crate::phase2_cam25d::build_drill_segments(
            [20., 20.],
            5.,
            8.,
            &tool,
            "peck",
            2.,
            5.,
        ));
        p.operation = "drill".into();
        p.tool_id = tool.id.clone();
        p.tool_number = tool.number;
        let mut passes = [p];
        let raw = simulate_sheet(&sheet(40., 40., 18.), "top", &passes, &tools, 0.);
        assert!(raw.collisions.is_empty(), "{:?}", raw.collisions);
        assert!(
            crate::post_processor::prepare_toolpaths(&mut passes, &tools, "mdf", 5.).is_empty()
        );
        let report = simulate_sheet(&sheet(40., 40., 18.), "top", &passes, &tools, 0.);
        assert_eq!(report.grid.depths_mm, raw.grid.depths_mm);
        assert_eq!(report.grid.min_z_mm, -8.);
        assert!(report.collisions.is_empty(), "{:?}", report.collisions);
    }

    #[test]
    fn generated_3d_relief_at_perimeter_checks_mirrored_tab_skin() {
        use crate::model::Surface3dConfig;
        let tools = crate::phase2_cam25d::default_tools();
        let cfg = Surface3dConfig {
            enabled: true,
            roughing_tool_id: "endmill_6".into(),
            finishing_tool_id: "ball_6".into(),
            stock_to_leave_mm: 0.8,
            finishing_stepover_pct: 15.,
            raster_angle_deg: 0.,
        };
        for (z, expect) in [(-3.45, true), (-1., false)] {
            let mut stock = sheet(100., 80., 18.);
            let p = &mut stock.pieces[0];
            p.x_mm = 10.;
            p.y_mm = 10.;
            p.outline = vec![[10., 10.], [50., 10.], [50., 50.], [10., 50.]];
            p.surface_triangles = vec![
                [[10., 10., z], [50., 10., z], [50., 50., z]],
                [[10., 10., z], [50., 50., z], [10., 50., z]],
            ];
            let mut passes = crate::phase4_surface3d::generate_3d_surface_passes(
                &stock, "top", &tools, "mdf", &cfg, 5.,
            );
            assert!(passes.iter().any(|p| p.operation == "surface_3d_finishing"));
            let mut b = pass(vec![seg([93., 18., -15.5], [93., 34., -15.5], "tab")]);
            b.operation = "profile_outside".into();
            b.side = "bottom".into();
            b.tool_id = "endmill_6".into();
            passes.push(b);
            let top = simulate_sheet(&stock, "top", &passes, &tools, 0.);
            let bottom = simulate_sheet(&stock, "bottom", &passes, &tools, 0.);
            assert_eq!(!check_opposing_cuts(&top, &bottom, "x").is_empty(), expect);
        }
    }
}
