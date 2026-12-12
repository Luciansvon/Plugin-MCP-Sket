use crate::model::{CamSummary, GcodeOutput, ToolpathPass};
use std::fmt::Write as _;

// GRBL and many senders close a comment at the first ')', so labels may not
// contain parentheses or non-ASCII bytes.
fn gcode_comment(text: &str) -> String {
    let safe: String = text
        .chars()
        .map(|c| match c {
            '(' => '[',
            ')' => ']',
            'Ø' | 'ø' => 'D',
            '?' | '!' | '~' => '_', // GRBL realtime command bytes
            c if c.is_ascii() && !c.is_control() => c,
            _ => '_',
        })
        .collect();
    // 1 '(' + 76 + 1 ')' stays under GRBL's 80-byte line buffer.
    safe.chars().take(76).collect()
}

fn emit_rapid(out: &mut String, to: [f64; 3], current_z: Option<f64>) {
    if current_z.map_or(true,|z| to[2] > z + 1e-4) {
        // Retract straight up before any XY travel, otherwise the bit sweeps
        // diagonally through clamps or stock during the combined rapid.
        let _ = writeln!(out, "G0 Z{:.3}", to[2]);
        let _ = writeln!(out, "G0 X{:.3} Y{:.3}", to[0], to[1]);
    } else if current_z.map_or(true,|z| (z - to[2]).abs() > 1e-4) {
        let _ = writeln!(out, "G0 X{:.3} Y{:.3} Z{:.3}", to[0], to[1], to[2]);
    } else {
        let _ = writeln!(out, "G0 X{:.3} Y{:.3}", to[0], to[1]);
    }
}

pub fn generate_gcode_outputs(
    machine: &str,
    project_name: &str,
    toolpaths: &[ToolpathPass],
    summary: &CamSummary,
    double_sided: bool,
    safe_z_mm: f64,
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
            let content = render_side(machine, &base_name, side, &side_passes, summary, safe_z_mm);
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
    safe_z_mm: f64,
) -> String {
    let park_z = if safe_z_mm.is_finite() && safe_z_mm > 0.0 {
        safe_z_mm.max(15.0)
    } else {
        15.0
    };
    let tool_change_z = if safe_z_mm.is_finite() && safe_z_mm > 0.0 {
        safe_z_mm
    } else {
        15.0
    };
    let mut out = String::with_capacity(8192);
    let side_label = if side == "bottom" { "Sisi Bawah" } else { "Sisi Atas" };
    let _ = writeln!(out, "({})", gcode_comment(&format!("Proyek: {project} - {side_label}")));
    let _ = writeln!(out, "({})", gcode_comment(&format!("Dibuat oleh Sket CNC | Mesin: {machine}")));
    let _ = writeln!(
        out,
        "({})",
        gcode_comment(&format!(
            "Perkiraan waktu total: {:.1} menit | Kedalaman Z terdalam: {:.2} mm",
            summary.estimated_minutes, summary.min_z_mm
        ))
    );

    let _ = writeln!(out, "G21 G90 G17 G94 G54");
    match machine {
        "mach3" => {
            let _ = writeln!(out, "G40 G49 G80");
        }
        "linuxcnc" => {
            let _ = writeln!(out, "G40 G49 G80 G64 P0.05");
        }
        _ => {
            // GRBL: G20/G95/G55 left over from a previous job are now cleared.
        }
    }
    let _ = writeln!(out, "G0 Z{:.3}", tool_change_z);

    let mut current_tool: Option<u32> = None;
    let mut current_rpm: u32 = 0;
    let mut current_z: Option<f64> = None;

    for pass in passes {
        let _ = writeln!(
            out,
            "({})",
            gcode_comment(&format!("{} - {}", pass.label, pass.tool_name))
        );
        if current_tool != Some(pass.tool_number) {
            let _ = writeln!(out, "G0 Z{:.3}", tool_change_z);
            let _ = writeln!(out, "M5");
            match machine {
                "mach3" => {
                    let _ = writeln!(out, "T{} M6", pass.tool_number);
                }
                "linuxcnc" => {
                    let _ = writeln!(out, "T{} M6 G43", pass.tool_number);
                }
                _ => {
                    let _ = writeln!(
                        out,
                        "({})",
                        gcode_comment(&format!("Ganti Mata Pisau T{}: {}", pass.tool_number, pass.tool_name))
                    );
                    // GRBL has no M6; pause so the operator can change the bit.
                    let _ = writeln!(out, "M0");
                }
            }
            // M5 stopped the spindle, so the next pass must issue M3 again even
            // when the RPM value did not change.
            current_tool = Some(pass.tool_number);
            current_rpm = 0;
        }
        if current_rpm != pass.spindle_rpm {
            let _ = writeln!(out, "M3 S{}", pass.spindle_rpm);
            let _ = writeln!(out, "G4 P3");
            current_rpm = pass.spindle_rpm;
        }

        let mut last_pos: Option<[f64; 3]> = None;
        for seg in &pass.segments {
            if last_pos.is_none()
                || (last_pos.unwrap()[0] - seg.from[0]).abs() > 1e-4
                || (last_pos.unwrap()[1] - seg.from[1]).abs() > 1e-4
                || (last_pos.unwrap()[2] - seg.from[2]).abs() > 1e-4
            {
                emit_rapid(&mut out, seg.from, current_z);
                current_z = Some(seg.from[2]);
            }
            if seg.move_kind == "rapid" {
                emit_rapid(&mut out, seg.to, current_z);
            } else {
                let _ = writeln!(
                    out,
                    "G1 X{:.3} Y{:.3} Z{:.3} F{:.0}",
                    seg.to[0], seg.to[1], seg.to[2], seg.feed_mm_min
                );
            }
            current_z = Some(seg.to[2]);
            last_pos = Some(seg.to);
        }
    }

    let _ = writeln!(out, "G0 Z{:.3}", park_z);
    let _ = writeln!(out, "M5");
    let _ = writeln!(out, "G0 X0.000 Y0.000");
    let _ = writeln!(out, "M30");
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::ToolpathSegment;

    fn pass(label: &str, tool: &str, number: u32, rpm: u32, from: [f64; 3], to: [f64; 3]) -> ToolpathPass {
        ToolpathPass {
            id: "p".to_string(),
            sheet_index: 0,
            side: "top".to_string(),
            operation: "pocket".to_string(),
            label: label.to_string(),
            tool_id: "t".to_string(),
            tool_number: number,
            tool_name: tool.to_string(),
            spindle_rpm: rpm,
            segments: vec![ToolpathSegment {
                from,
                to,
                move_kind: "cut".to_string(),
                feed_mm_min: 1400.0,
            }],
        }
    }

    fn summary() -> CamSummary {
        CamSummary {
            total_sheets: 1,
            total_parts: 1,
            total_operations: 1,
            total_segments: 1,
            cut_length_mm: 1.0,
            rapid_length_mm: 1.0,
            estimated_minutes: 1.0,
            min_z_mm: -9.0,
        }
    }

    #[test]
    fn comments_have_no_nested_parentheses_or_non_ascii() {
        let pass = pass(
            "Keruk Kantong rangka bawah 18mm (9.0mm)",
            "Pisau Rata Ø6",
            2,
            15000,
            [10.0, 20.0, 5.0],
            [11.0, 21.0, -9.0],
        );
        let out = generate_gcode_outputs("grbl", "produk-TA", &[pass], &summary(), false, 5.0);
        let g = &out[0].content;
        assert!(g.contains("Keruk Kantong rangka bawah 18mm [9.0mm] - Pisau Rata D6"));
        assert!(!g.contains("(9.0mm)"));
        assert!(g.chars().all(|c| c.is_ascii()));
        for line in g.lines().filter(|l| l.starts_with('(') || l.starts_with('[')) {
            assert!(line.starts_with('(') && line.ends_with(')'), "bad comment: {line}");
            assert_eq!(line.matches('(').count(), 1, "nested comment: {line}");
            assert_eq!(line.matches(')').count(), 1, "nested comment: {line}");
        }
    }

    #[test]
    fn first_motion_retracts_z_before_xy() {
        let pass = pass(
            "Potong",
            "Pisau Rata 6",
            1,
            15000,
            [544.170, 675.808, 5.0],
            [544.170, 675.808, 0.5],
        );
        let out = generate_gcode_outputs("grbl", "produk-TA", &[pass], &summary(), false, 5.0);
        let motion: Vec<&str> = out[0]
            .content
            .lines()
            .filter(|l| l.starts_with("G0 ") || l.starts_with("G1 "))
            .collect();
        assert_eq!(motion[0], "G0 Z5.000");
        let first_xy = motion.iter().position(|l| l.contains(" X")).unwrap();
        assert!(motion[..first_xy].iter().all(|l| !l.contains(" X") && !l.contains(" Y")));
        assert!(!motion[first_xy].contains('Z'));
    }

    #[test]
    fn preamble_and_footer_are_machine_safe() {
        let pass = pass("A", "Pisau 6", 2, 15000, [0.0, 0.0, 5.0], [1.0, 0.0, -18.0]);
        for machine in ["grbl", "mach3", "linuxcnc"] {
            let out = generate_gcode_outputs(machine, "produk-TA", &[pass.clone()], &summary(), false, 25.0);
            let g = &out[0].content;
            assert!(g.contains("G21 G90 G17 G94 G54"), "{machine}: {g}");
            assert!(g.lines().all(|l| l.len() <= 80), "{machine}: line too long");
            assert!(g.lines().any(|l| l == "G0 Z25.000"), "{machine}: safe Z ignored");
            assert!(g.trim_end().ends_with("M30"), "{machine}: wrong program end");
        }
    }

    #[test]
    fn grbl_tool_change_pauses_and_retracts() {
        let passes = vec![
            pass("A", "Pisau 6", 2, 15000, [0.0, 0.0, 5.0], [1.0, 0.0, -1.0]),
            pass("B", "Pisau V", 4, 15000, [2.0, 0.0, 5.0], [3.0, 0.0, -1.0]),
        ];
        let out = generate_gcode_outputs("grbl", "produk-TA", &passes, &summary(), false, 10.0);
        let g = &out[0].content;
        assert!(g.contains("G0 Z10.000\nM5"), "no retract before tool change");
        assert!(g.contains("M0"), "GRBL tool change must pause");
        assert_eq!(g.matches("M3 S15000").count(), 2);
    }

    #[test]
    fn tool_change_stops_and_restarts_spindle() {
        let passes = vec![
            pass("A", "Pisau 6", 2, 15000, [0.0, 0.0, 5.0], [1.0, 0.0, -1.0]),
            pass("B", "Pisau 6", 4, 15000, [2.0, 0.0, 5.0], [3.0, 0.0, -1.0]),
        ];
        let out = generate_gcode_outputs("grbl", "produk-TA", &passes, &summary(), false, 5.0);
        let g = &out[0].content;
        assert_eq!(g.matches("M3 S15000").count(), 2);
        assert!(g.matches("M5").count() >= 2);
        assert!(g.contains("(Ganti Mata Pisau T4: Pisau 6)"));
        assert!(g.contains("G4 P3"));
    }
}
