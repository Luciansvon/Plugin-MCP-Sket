use crate::model::{
    Command, CornerReliefConfig, JobError, MAX_CUT_FEED_MM_MIN, MAX_PLUNGE_FEED_MM_MIN, MAX_POINTS,
    PartSpec, SheetConfig, ToolSpec,
};
use std::collections::HashSet;

// Match the precision of the exported coordinates. A dimension that becomes zero
// at this precision must never be used to generate a machining operation.
const RESOLUTION_MM: f64 = 0.001;
const MAX_COORD_MM: f64 = 100_000.0;
const MAX_TOOL_DIAMETER_MM: f64 = 500.0;

fn invalid(message: &'static str) -> JobError {
    JobError {
        code: "invalid_parameter",
        message,
    }
}

fn valid_xy(point: &[f64; 2]) -> bool {
    point
        .iter()
        .all(|v| v.is_finite() && v.abs() <= MAX_COORD_MM)
}

// A disk must be inside the polygon, including at narrow concave notches.
// Checking a few points on its circumference can miss an entire notch.
pub fn contains_bore(outline: &[[f64; 2]], [x, y]: [f64; 2], radius: f64) -> bool {
    let mut inside = false;
    for (a, b) in outline.iter().zip(outline.iter().cycle().skip(1)) {
        let dx = b[0] - a[0];
        let dy = b[1] - a[1];
        let length_squared = dx * dx + dy * dy;
        if length_squared == 0.0 {
            continue;
        }
        let t = (((x - a[0]) * dx + (y - a[1]) * dy) / length_squared).clamp(0.0, 1.0);
        if (x - a[0] - t * dx).hypot(y - a[1] - t * dy) + 1e-9 < radius {
            return false;
        }
        if (a[1] > y) != (b[1] > y) && x < a[0] + (y - a[1]) * dx / dy {
            inside = !inside;
        }
    }
    inside
}

// Split each feature edge at every boundary crossing. Endpoints alone miss
// spans bridging a concave notch. Coincident edges are valid for open pockets.
pub fn ring_inside(outline: &[[f64; 2]], ring: &[[f64; 2]]) -> bool {
    let cross = |a: [f64; 2], b: [f64; 2]| a[0] * b[1] - a[1] * b[0];
    let sub = |a: [f64; 2], b: [f64; 2]| [a[0] - b[0], a[1] - b[1]];
    let boundary = |p: [f64; 2]| {
        outline
            .iter()
            .zip(outline.iter().cycle().skip(1))
            .any(|(&a, &b)| {
                let d = sub(b, a);
                let v = sub(p, a);
                cross(d, v).abs() <= 1e-7 * d[0].hypot(d[1])
                    && (v[0] * (p[0] - b[0]) + v[1] * (p[1] - b[1])) <= 1e-9
            })
    };
    for (&a, &b) in ring.iter().zip(ring.iter().cycle().skip(1)) {
        let d = sub(b, a);
        let mut cuts = vec![0., 1.];
        for (&u, &v) in outline.iter().zip(outline.iter().cycle().skip(1)) {
            let e = sub(v, u);
            let det = cross(d, e);
            if det.abs() < 1e-12 {
                continue;
            }
            let t = cross(sub(u, a), e) / det;
            let k = cross(sub(u, a), d) / det;
            if t > 0. && t < 1. && (-1e-9..=1.000000001).contains(&k) {
                cuts.push(t);
            }
            if cuts.len() > 128 {
                return false;
            }
        }
        cuts.sort_by(f64::total_cmp);
        for w in cuts.windows(2) {
            let t = (w[0] + w[1]) * 0.5;
            let p = [a[0] + t * d[0], a[1] + t * d[1]];
            if !contains_bore(outline, p, 0.) && !boundary(p) {
                return false;
            }
        }
    }
    true
}

/// Reject a ring that touches, overlaps or crosses the outside boundary.
/// A through-hole must be strictly enclosed; open pockets keep `ring_inside`.
pub fn ring_strictly_inside(outline: &[[f64; 2]], ring: &[[f64; 2]]) -> bool {
    if !ring_inside(outline, ring) {
        return false;
    }
    let cross = |a: [f64; 2], b: [f64; 2], c: [f64; 2]| {
        (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
    };
    let point_seg = |p: [f64; 2], a: [f64; 2], b: [f64; 2]| {
        let dx = b[0] - a[0];
        let dy = b[1] - a[1];
        let len2 = dx * dx + dy * dy;
        if len2 <= 1e-18 {
            return ((p[0] - a[0]).powi(2) + (p[1] - a[1]).powi(2)).sqrt();
        }
        let t = (((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / len2).clamp(0.0, 1.0);
        (p[0] - a[0] - t * dx).hypot(p[1] - a[1] - t * dy)
    };
    for (&a, &b) in ring.iter().zip(ring.iter().cycle().skip(1)) {
        for (&u, &v) in outline.iter().zip(outline.iter().cycle().skip(1)) {
            let o1 = cross(a, b, u);
            let o2 = cross(a, b, v);
            let o3 = cross(u, v, a);
            let o4 = cross(u, v, b);
            if ((o1 > 0.0) != (o2 > 0.0)) && ((o3 > 0.0) != (o4 > 0.0)) {
                return false;
            }
            let gap = point_seg(a, u, v)
                .min(point_seg(b, u, v))
                .min(point_seg(u, a, b))
                .min(point_seg(v, a, b));
            if gap <= 1e-4 {
                return false;
            }
        }
    }
    true
}

fn validate_part_geometry(part: &PartSpec) -> Result<(), JobError> {
    if !matches!(part.side.as_str(), "top" | "bottom")
        || !matches!(part.grain.as_str(), "none" | "x" | "y")
    {
        return Err(invalid("Sisi atau arah serat papan tidak dikenal."));
    }
    if !part.outline.iter().all(valid_xy) || !crate::geom2d::is_simple_polygon(&part.outline) {
        return Err(invalid("Kontur luar papan tidak valid."));
    }
    let valid_ring = |points: &Vec<[f64; 2]>| {
        points.iter().all(valid_xy)
            && crate::geom2d::is_simple_polygon(points)
            && ring_inside(&part.outline, points)
    };
    let valid_hole = |points: &Vec<[f64; 2]>| {
        points.iter().all(valid_xy)
            && crate::geom2d::is_simple_polygon(points)
            && ring_strictly_inside(&part.outline, points)
    };
    if !part.through_holes.iter().all(valid_hole)
        || !part.v_carve_contours.iter().all(valid_ring)
        || part.pockets.iter().any(|p| {
            !valid_ring(&p.points)
                || !(RESOLUTION_MM..=part.thickness_mm).contains(&p.depth_mm)
                || !matches!(p.side.as_str(), "top" | "bottom")
        })
    {
        return Err(invalid(
            "Periksa kontur, kedalaman kantong, dan sisi fitur papan.",
        ));
    }
    for hole in &part.drills {
        if !valid_xy(&hole.center)
            || !(RESOLUTION_MM..=MAX_COORD_MM).contains(&hole.diameter_mm)
            || !(RESOLUTION_MM..=part.thickness_mm + 1.0).contains(&hole.depth_mm)
            || !matches!(hole.side.as_str(), "top" | "bottom")
        {
            return Err(invalid("Dimensi, pusat, atau sisi lubang bor tidak valid."));
        }
        if !contains_bore(&part.outline, hole.center, hole.diameter_mm * 0.5) {
            return Err(JobError {
                code: "drill_out_of_part_bounds",
                message: "Lingkaran bor melewati tepi papan. Periksa diameter dan posisi pusatnya.",
            });
        }
    }
    if part
        .surface_triangles
        .iter()
        .flatten()
        .any(|v| !valid_xy(&[v[0], v[1]]) || !(-part.thickness_mm - 1e-6..=1e-6).contains(&v[2]))
    {
        return Err(invalid(
            "Z relief harus diukur dari permukaan atas dan berada dalam ketebalan papan.",
        ));
    }
    Ok(())
}

// Reserve the entire sweep on both sides of a gap, even when the profile cutter
// is smaller than the one used for a later surface or edge operation.
pub fn planning_sheet(cmd: &Command, tools: &[ToolSpec]) -> Result<SheetConfig, JobError> {
    let Command::GenerateCam {
        sheet,
        ops_25d,
        v_carve,
        chamfer,
        surface_3d,
        parts,
        ..
    } = cmd
    else {
        return Err(invalid("Perintah CAM dibutuhkan untuk menghitung celah."));
    };
    let selected = |id: &str| {
        tools.iter().find(|t| t.id == id).ok_or(JobError {
            code: "invalid_tool_id",
            message: "Pilih mata pisau yang tersedia untuk setiap operasi CNC.",
        })
    };
    let profile = selected(&ops_25d.profile_tool_id)?;
    if !matches!(
        profile.tool_type.as_str(),
        "end_mill" | "compression" | "down_cut" | "o_flute"
    ) {
        return Err(invalid(
            "Pisau utama harus dapat melakukan pemotongan profil lateral.",
        ));
    }
    let mut reach = match ops_25d.profile_cut_side.as_str() {
        "outside" => profile.diameter_mm,
        "on" => profile.diameter_mm * 0.5,
        _ => 0.0,
    };
    for id in [
        v_carve.as_ref().filter(|c| c.enabled).map(|c| &c.tool_id),
        chamfer.as_ref().filter(|c| c.enabled).map(|c| &c.tool_id),
    ]
    .into_iter()
    .flatten()
    {
        let tool = selected(id)?;
        if tool.tool_type != "v_bit" || !(15.0..=150.0).contains(&tool.v_angle_deg) {
            return Err(JobError {
                code: "invalid_vbit_tool",
                message: "Ukiran V dan chamfer memerlukan pisau V dengan sudut yang didukung.",
            });
        }
    }
    if v_carve.as_ref().is_some_and(|c| c.enabled)
        && parts.iter().all(|p| p.v_carve_contours.is_empty())
    {
        return Err(invalid(
            "Ukiran V aktif tetapi tidak ada kontur ukiran. Periksa pilihan fitur.",
        ));
    }
    if let Some(cfg) = chamfer.as_ref().filter(|c| c.enabled) {
        reach = reach.max(0.5 * (selected(&cfg.tool_id)?.diameter_mm + cfg.width_mm));
    }
    if let Some(cfg) = surface_3d.as_ref().filter(|c| c.enabled) {
        if parts.iter().all(|p| p.surface_triangles.is_empty()) {
            return Err(invalid(
                "Relief 3D aktif tetapi tidak ada permukaan yang bisa dikerjakan.",
            ));
        }
        for id in [&cfg.roughing_tool_id, &cfg.finishing_tool_id] {
            let tool = selected(id)?;
            if !matches!(
                tool.tool_type.as_str(),
                "end_mill" | "ball_nose" | "tapered_ball" | "surfacing"
            ) {
                return Err(invalid(
                    "Pilih pisau yang mendukung pemotongan permukaan 3D.",
                ));
            }
            reach = reach.max(tool.diameter_mm * 0.5);
        }
    }
    let mut effective = sheet.clone();
    effective.gap_mm = effective.gap_mm.max(2.0 * reach + 0.502);
    effective.border_margin_mm = effective.border_margin_mm.max(reach + 0.002);
    Ok(effective)
}

pub fn validate_parts_and_sheet(parts: &[PartSpec], sheet: &SheetConfig) -> Result<(), JobError> {
    if !(RESOLUTION_MM..=MAX_COORD_MM).contains(&sheet.width_mm)
        || !(RESOLUTION_MM..=MAX_COORD_MM).contains(&sheet.length_mm)
        || !(0.0..=100.0).contains(&sheet.gap_mm)
        || !(0.0..sheet.width_mm.min(sheet.length_mm) * 0.5).contains(&sheet.border_margin_mm)
    {
        return Err(invalid(
            "Periksa ukuran lembar, celah 0–100 mm, dan margin yang tersedia.",
        ));
    }
    if parts.is_empty() || parts.len() > 200 {
        return Err(invalid("Jumlah part harus antara 1 dan 200."));
    }
    let mut ids = HashSet::new();
    let mut instances = 0;
    let mut remaining = MAX_POINTS;
    for part in parts {
        if part.id.trim().is_empty()
            || part.id.len() > 256
            || part.name.len() > 1024
            || !ids.insert(part.id.trim())
        {
            return Err(invalid(
                "ID part harus terisi dan unik. Periksa panjang nama part.",
            ));
        }
        if !(1..=500).contains(&part.qty) || part.qty > 500 - instances {
            return Err(invalid(
                "Jumlah instans seluruh papan harus antara 1 dan 500.",
            ));
        }
        instances += part.qty;
        if !(RESOLUTION_MM..=500.0).contains(&part.thickness_mm) {
            return Err(invalid("Ketebalan papan tidak valid."));
        }
        let groups = std::iter::once(part.outline.len())
            .chain(part.through_holes.iter().map(Vec::len))
            .chain(part.v_carve_contours.iter().map(Vec::len))
            .chain(part.pockets.iter().map(|p| p.points.len()))
            .chain([
                part.drills.len(),
                part.surface_triangles.len().saturating_mul(3),
            ]);
        for points in groups {
            remaining = points
                .checked_mul(part.qty)
                .and_then(|cost| remaining.checked_sub(cost))
                .ok_or_else(|| invalid("Geometri seluruh instans melebihi 100.000 titik."))?;
        }
        let features = part.drills.len()
            + part.through_holes.iter().map(Vec::len).sum::<usize>()
            + part.pockets.iter().map(|p| p.points.len()).sum::<usize>()
            + part.v_carve_contours.iter().map(Vec::len).sum::<usize>();
        if part.outline.len().saturating_mul(features) > 10_000_000 {
            return Err(invalid(
                "Terlalu banyak kombinasi sisi kontur dan lubang. Pisahkan pekerjaan.",
            ));
        }
        validate_part_geometry(part)?;
    }
    Ok(())
}

fn validate_relief(relief: &CornerReliefConfig) -> Result<(), JobError> {
    if !matches!(relief.mode.as_str(), "none" | "dogbone" | "t_bone")
        || (relief.mode != "none"
            && !(RESOLUTION_MM..=MAX_TOOL_DIAMETER_MM).contains(&relief.tool_diameter_mm))
    {
        return Err(invalid("Jenis atau diameter coakan sudut tidak valid."));
    }
    Ok(())
}

pub fn validate_tools(tools: &[ToolSpec]) -> Result<(), JobError> {
    let mut ids = HashSet::new();
    let mut numbers = HashSet::new();
    for tool in tools {
        if tool.id.trim().is_empty()
            || tool.id.len() > 128
            || tool.name.len() > 256
            || !(1..=99).contains(&tool.number)
            || !ids.insert(tool.id.trim())
            || !numbers.insert(tool.number)
        {
            return Err(invalid(
                "Setiap pisau memerlukan ID unik dan nomor unik dari 1 sampai 99.",
            ));
        }
        let max_rpm = crate::phase2_cam25d::max_tool_rpm(tool);
        if !matches!(
            tool.tool_type.as_str(),
            "end_mill"
                | "ball_nose"
                | "v_bit"
                | "drill"
                | "compression"
                | "down_cut"
                | "forstner"
                | "tapered_ball"
                | "roundover"
                | "keyhole"
                | "surfacing"
                | "o_flute"
                | "dovetail"
                | "bowl_tray"
        ) || !matches!(
            tool.cut_direction.as_str(),
            "upcut" | "downcut" | "straight" | "compression"
        ) || !(RESOLUTION_MM..=MAX_TOOL_DIAMETER_MM).contains(&tool.diameter_mm)
            || !(1..=8).contains(&tool.flutes)
            || !(0.0..=180.0).contains(&tool.v_angle_deg)
            || !(0.0..=tool.diameter_mm * 0.5).contains(&tool.tip_radius_mm)
            || !((0.15 * tool.diameter_mm).max(1.0)..=MAX_TOOL_DIAMETER_MM)
                .contains(&tool.shank_diameter_mm)
            || (matches!(tool.tool_type.as_str(), "ball_nose" | "roundover")
                && tool.tip_radius_mm <= 0.0)
            || !(RESOLUTION_MM..=MAX_COORD_MM).contains(&tool.flute_length_mm)
            || !(5.0..=100.0).contains(&tool.stepover_pct)
            || !(1000..=max_rpm).contains(&tool.spindle_rpm)
        {
            return Err(invalid(
                "Periksa jenis, geometri, stepover, dan RPM mata pisau.",
            ));
        }
        if tool
            .upcut_length_mm
            .is_some_and(|u| !u.is_finite() || u < RESOLUTION_MM || u > tool.flute_length_mm)
        {
            return Err(JobError {
                code: "unsafe_tool_cut_parameters",
                message: "Panjang up-cut kompresi tidak valid atau melebihi panjang flute.",
            });
        }
        if (tool.tool_type == "v_bit" && !(15.0..=150.0).contains(&tool.v_angle_deg))
            || (tool.tool_type == "tapered_ball"
                && (tool.tip_radius_mm <= 0.0
                    || tool.v_angle_deg <= 0.0
                    || tool.v_angle_deg >= 180.0))
        {
            return Err(invalid(
                "Sudut atau radius ujung mata pisau tidak sesuai jenisnya.",
            ));
        }
        let depth_limit = (1.5 * tool.diameter_mm).min(tool.flute_length_mm);
        if crate::phase2_cam25d::excessive_chipload(tool)
            || !(RESOLUTION_MM..=depth_limit).contains(&tool.pass_depth_mm)
            || !(1.0..=MAX_CUT_FEED_MM_MIN).contains(&tool.feed_rate_mm_min)
            || !(1.0..=MAX_PLUNGE_FEED_MM_MIN.min(tool.feed_rate_mm_min))
                .contains(&tool.plunge_rate_mm_min)
        {
            return Err(JobError {
                code: "unsafe_tool_cut_parameters",
                message: "Periksa batas kedalaman per lapis, panjang flute, laju makan, beban per gigi dan laju turun.",
            });
        }
    }
    Ok(())
}

pub fn validate_generate_command(cmd: &Command) -> Result<(), JobError> {
    let Command::GenerateCam {
        parts,
        sheet,
        corner_relief,
        tools,
        material,
        ops_25d: ops,
        v_carve,
        chamfer,
        double_sided,
        surface_3d,
        machine,
        ..
    } = cmd
    else {
        if let Command::NestAndDxf {
            parts,
            sheet,
            corner_relief,
        } = cmd
        {
            validate_relief(corner_relief)?;
            validate_parts_and_sheet(parts, sheet)?;
        }
        return Ok(());
    };
    validate_relief(corner_relief)?;
    validate_parts_and_sheet(parts, sheet)?;
    if !matches!(
        machine.to_ascii_lowercase().as_str(),
        "grbl" | "mach3" | "linuxcnc"
    ) || !matches!(
        material.as_str(),
        "softwood" | "hardwood" | "mdf" | "acrylic" | "plywood_hpl"
    ) || !matches!(ops.profile_cut_side.as_str(), "outside" | "inside" | "on")
        || !matches!(ops.pocket_strategy.as_str(), "offset" | "raster")
        || !matches!(ops.drill_mode.as_str(), "peck" | "helical")
    {
        return Err(invalid(
            "Pengendali, bahan, mode profil, kantong, atau bor tidak dikenal.",
        ));
    }
    if !(0.5..=1000.0).contains(&ops.safe_z_mm)
        || !(0.0..=1.0).contains(&ops.overcut_mm)
        || !(RESOLUTION_MM..=500.0).contains(&ops.peck_step_mm)
        || !(0.0..=MAX_COORD_MM).contains(&ops.ramp_length_mm)
        || ops.tab_count == 1
        || ops.tab_count > 200
        || !ops.tab_height_mm.is_finite()
        || !ops.tab_width_mm.is_finite()
        || (ops.tab_count > 0
            && (ops.tab_width_mm <= 0.5
                || ops.tab_width_mm > MAX_COORD_MM
                || ops.tab_height_mm <= 0.0
                || parts.iter().any(|p| ops.tab_height_mm >= p.thickness_mm)))
    {
        return Err(invalid(
            "Periksa tinggi aman, overcut 0–1 mm, langkah bor, ramp, dan ukuran tab.",
        ));
    }
    if ops.part_tab_counts.iter().any(|(id, count)| {
        *count < 2 || *count >= ops.tab_count || !parts.iter().any(|part| part.id == *id)
    }) {
        return Err(invalid(
            "Jumlah tab khusus harus minimal dua dan lebih kecil dari jumlah awal. Periksa kembali daftar papan.",
        ));
    }
    let enabled = double_sided.as_ref().filter(|c| c.enabled);
    if enabled.is_some_and(|c| {
        !matches!(c.flip_axis.as_str(), "x" | "y")
            || !(RESOLUTION_MM..=MAX_TOOL_DIAMETER_MM).contains(&c.pin_diameter_mm)
            || !c.pin_depth_mm.is_finite()
            || c.pin_depth_mm <= 0.0
    }) {
        return Err(invalid(
            "Periksa sumbu balik, diameter dan kedalaman pin registrasi.",
        ));
    }
    let two_sided = enabled.is_some();
    for part in parts {
        if !two_sided
            && (part.side == "bottom"
                || part.pockets.iter().any(|p| p.side == "bottom")
                || part.drills.iter().any(|d| d.side == "bottom"))
        {
            return Err(invalid("Aktifkan dua sisi untuk mengerjakan fitur bawah."));
        }
        if part
            .drills
            .iter()
            .any(|d| d.depth_mm > part.thickness_mm + ops.overcut_mm + 1e-9)
        {
            return Err(invalid("Kedalaman bor melewati batas overcut pekerjaan."));
        }
    }
    validate_tools(tools)?;
    if let Some(vc) = v_carve.as_ref().filter(|c| c.enabled) {
        if !vc.flat_depth_mm.is_finite() || vc.flat_depth_mm < 0.05 {
            return Err(invalid(
                "Kedalaman ukiran V terlalu kecil atau tidak valid.",
            ));
        }
    }
    if let Some(ch) = chamfer.as_ref().filter(|c| c.enabled) {
        if !ch.width_mm.is_finite() || ch.width_mm <= 0.05 {
            return Err(invalid("Lebar chamfer harus lebih dari 0,05 mm."));
        }
    }
    if let Some(s) = surface_3d.as_ref().filter(|c| c.enabled) {
        if !s.stock_to_leave_mm.is_finite()
            || s.stock_to_leave_mm < 0.0
            || parts
                .iter()
                .any(|p| !p.surface_triangles.is_empty() && s.stock_to_leave_mm >= p.thickness_mm)
            || !(s.finishing_stepover_pct > 0.0 && s.finishing_stepover_pct <= 100.0)
            || !matches!(s.raster_angle_deg, 0.0 | 90.0 | 180.0)
        {
            return Err(invalid(
                "Periksa sisa material, stepover dan sudut raster 3D (0°, 90° atau 180°).",
            ));
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn legacy_round_tools_infer_radius_only_when_omitted() {
        for (kind, radius) in [
            (" BALL_NOSE ", 3.),
            ("Roundover", 1.5),
            ("TAPERED_BALL", 1.5),
        ] {
            let mut row = serde_json::json!({
                "id":"bit","number":1,"name":"test","tool_type":kind,"cut_direction":" UPCUT ",
                "diameter_mm":6.,"pass_depth_mm":2.,"feed_rate_mm_min":900.,
                "plunge_rate_mm_min":300.,"spindle_rpm":16000
            });
            let tool: ToolSpec = serde_json::from_value(row.clone()).unwrap();
            assert_eq!(tool.tip_radius_mm, radius);
            assert_eq!(tool.cut_direction, "upcut");
            validate_tools(&[tool]).unwrap();
            row["tip_radius_mm"] = 0.0.into();
            assert!(validate_tools(&[serde_json::from_value(row).unwrap()]).is_err());
        }
    }

    #[test]
    fn reject_excessive_chipload_surface_speed_and_invalid_geometry() {
        let mut bit = crate::phase2_cam25d::default_tools()[1].clone();
        bit.spindle_rpm = 1000;
        bit.feed_rate_mm_min = 4000.;
        assert_eq!(
            validate_tools(&[bit.clone()]).unwrap_err().code,
            "unsafe_tool_cut_parameters"
        );
        bit.spindle_rpm = 30000;
        bit.shank_diameter_mm = 16.;
        for d in [32., 100.] {
            bit.diameter_mm = d;
            assert!(validate_tools(&[bit.clone()]).is_err());
            let eff = crate::phase2_cam25d::effective_tool(&[bit.clone()], &bit.id, "softwood");
            assert!(eff.spindle_rpm as f64 * std::f64::consts::PI * d <= 40. * 60_000.);
        }
        bit.spindle_rpm = 7000;
        validate_tools(&[bit.clone()]).unwrap();
        bit.shank_diameter_mm = 0.001;
        assert!(validate_tools(&[bit.clone()]).is_err());
        bit.shank_diameter_mm = 16.;
        bit.upcut_length_mm = Some(1e-12);
        assert!(validate_tools(&[bit]).is_err());
    }

    #[test]
    fn edge_crossing_a_notch_is_not_inside() {
        let outline = [
            [0., 0.],
            [100., 0.],
            [100., 100.],
            [80., 100.],
            [80., 50.],
            [60., 50.],
            [60., 100.],
            [0., 100.],
        ];
        assert!(!ring_inside(
            &outline,
            &[[10., 60.], [90., 60.], [90., 80.], [10., 80.]]
        ));
        assert!(ring_inside(
            &outline,
            &[[0., 60.], [30., 60.], [30., 80.], [0., 80.]]
        ));
    }

    #[test]
    fn through_hole_must_be_strictly_inside_while_open_pocket_may_share_edges() {
        let outline = [[0., 0.], [100., 0.], [100., 100.], [0., 100.]];
        let inner = [[20., 20.], [80., 20.], [80., 80.], [20., 80.]];
        let touching = [[0., 20.], [20., 20.], [20., 40.], [0., 40.]];
        assert!(ring_strictly_inside(&outline, &inner));
        assert!(!ring_strictly_inside(&outline, &touching));
        // An open pocket uses the permissive test by design.
        assert!(ring_inside(&outline, &touching));
    }

    #[test]
    fn catalog_tools_match_material_contract() {
        let rows: Vec<serde_json::Value> =
            serde_json::from_str(include_str!("../../../src/sket_cnc/tool_catalog.json")).unwrap();
        assert_eq!(rows.len(), 55);
        let tools: Vec<ToolSpec> = rows
            .into_iter()
            .filter(|r| r["cam_supported"] == true)
            .map(|mut r| {
                if let Some(obj) = r.as_object_mut() {
                    for meta in [
                        "reference",
                        "cam_supported",
                        "number_is_proposal",
                        "settings_status",
                    ] {
                        obj.remove(meta);
                    }
                }
                serde_json::from_value(r).unwrap()
            })
            .collect();
        assert_eq!(tools.len(), 49);
        validate_tools(&tools).unwrap();
        for m in crate::phase2_cam25d::default_materials() {
            for tool in &tools {
                let t = crate::phase2_cam25d::effective_tool(&tools, &tool.id, &m.id);
                assert!(
                    t.pass_depth_mm <= tool.pass_depth_mm
                        && t.plunge_rate_mm_min <= t.feed_rate_mm_min
                );
                assert!(t.feed_rate_mm_min <= MAX_CUT_FEED_MM_MIN && t.spindle_rpm > 0);
            }
        }
    }
}
