use crate::model::{CamSummary, GcodeOutput, ToolpathPass};
use std::fmt::Write as _;

pub fn generate_gcode_outputs(
    machine: &str,
    project_name: &str,
    toolpaths: &[ToolpathPass],
    summary: &CamSummary,
    double_sided: bool,
) -> Vec<GcodeOutput> {
    let mut sides = vec!["top"];
    if double_sided || toolpaths.iter().any(|p| p.side == "bottom") {
        sides.push("bottom");
    }
    let clean_proj: String = project_name
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() || c == '-' || c == '_' { c } else { '_' })
        .collect();
    let base_name = if clean_proj.is_empty() {
        "sket_cnc".to_string()
    } else {
        clean_proj
    };

    sides
        .into_iter()
        .filter_map(|side| {
            let side_passes: Vec<&ToolpathPass> =
                toolpaths.iter().filter(|p| p.side == side).collect();
            if side_passes.is_empty() {
                return None;
            }
            let content = render_side(machine, &base_name, side, &side_passes, summary);
            let ext = match machine {
                "mach3" => "tap",
                "linuxcnc" => "ngc",
                _ => "nc",
            };
            let suffix = if side == "bottom" { "_sisi_bawah" } else { "_sisi_atas" };
            let filename_hint = if double_sided {
                format!("{base_name}{suffix}.{ext}")
            } else {
                format!("{base_name}.{ext}")
            };
            Some(GcodeOutput {
                side: side.to_string(),
                filename_hint,
                machine: machine.to_string(),
                line_count: content.lines().count(),
                content,
            })
        })
        .collect()
}

fn render_side(
    machine: &str,
    project: &str,
    side: &str,
    passes: &[&ToolpathPass],
    summary: &CamSummary,
) -> String {
    let mut out = String::with_capacity(8192);
    let side_label = if side == "bottom" { "Sisi Bawah" } else { "Sisi Atas" };
    let _ = writeln!(out, "(Proyek: {} - {})", project, side_label);
    let _ = writeln!(out, "(Dibuat oleh Sket CNC | Mesin: {})", machine);
    let _ = writeln!(
        out,
        "(Perkiraan waktu total: {:.1} menit | Kedalaman Z terdalam: {:.2} mm)",
        summary.estimated_minutes, summary.min_z_mm
    );

    match machine {
        "mach3" => {
            let _ = writeln!(out, "G21 G90 G17 G40 G49 G80");
        }
        "linuxcnc" => {
            let _ = writeln!(out, "G21 G90 G17 G64 P0.05");
        }
        _ => {
            // GRBL
            let _ = writeln!(out, "G21");
            let _ = writeln!(out, "G90");
            let _ = writeln!(out, "G17");
            let _ = writeln!(out, "G94");
        }
    }

    let mut current_tool: Option<u32> = None;
    let mut current_rpm: u32 = 0;

    for pass in passes {
        let _ = writeln!(out, "({} - {})", pass.label, pass.tool_name);
        if current_tool != Some(pass.tool_number) {
            match machine {
                "mach3" => {
                    let _ = writeln!(out, "M5");
                    let _ = writeln!(out, "T{} M6", pass.tool_number);
                }
                "linuxcnc" => {
                    let _ = writeln!(out, "M5");
                    let _ = writeln!(out, "T{} M6 G43", pass.tool_number);
                }
                _ => {
                    let _ = writeln!(out, "(Ganti Mata Pisau T{}: {})", pass.tool_number, pass.tool_name);
                }
            }
            current_tool = Some(pass.tool_number);
        }
        if current_rpm != pass.spindle_rpm {
            let _ = writeln!(out, "M3 S{}", pass.spindle_rpm);
            current_rpm = pass.spindle_rpm;
        }

        let mut last_pos: Option<[f64; 3]> = None;
        for seg in &pass.segments {
            if last_pos.is_none()
                || (last_pos.unwrap()[0] - seg.from[0]).abs() > 1e-4
                || (last_pos.unwrap()[1] - seg.from[1]).abs() > 1e-4
                || (last_pos.unwrap()[2] - seg.from[2]).abs() > 1e-4
            {
                let _ = writeln!(
                    out,
                    "G0 X{:.3} Y{:.3} Z{:.3}",
                    seg.from[0], seg.from[1], seg.from[2]
                );
            }
            if seg.move_kind == "rapid" {
                let _ = writeln!(
                    out,
                    "G0 X{:.3} Y{:.3} Z{:.3}",
                    seg.to[0], seg.to[1], seg.to[2]
                );
            } else {
                let _ = writeln!(
                    out,
                    "G1 X{:.3} Y{:.3} Z{:.3} F{:.0}",
                    seg.to[0], seg.to[1], seg.to[2], seg.feed_mm_min
                );
            }
            last_pos = Some(seg.to);
        }
    }

    let _ = writeln!(out, "G0 Z15.000");
    let _ = writeln!(out, "M5");
    let _ = writeln!(out, "G0 X0.000 Y0.000");
    if machine == "mach3" {
        let _ = writeln!(out, "M30");
    } else {
        let _ = writeln!(out, "M2");
    }
    out
}
