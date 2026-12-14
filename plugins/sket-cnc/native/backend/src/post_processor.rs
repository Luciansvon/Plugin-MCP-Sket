use crate::geom2d::dist3;
use crate::model::{CamSummary, GcodeOutput, SafetyCheck, ToolSpec, ToolpathPass, ToolpathSegment};
use crate::phase2_cam25d::effective_tool;
use std::collections::BTreeMap;
use std::fmt::Write as _;

// GRBL and many senders close a comment at the first ')', so labels may not
// contain parentheses or non-ASCII bytes.
fn gcode_comment(text: &str) -> String {
    let mut clean = String::with_capacity(text.len().min(69));
    for c in text.chars() {
        match c {
            '(' => clean.push('['),
            ')' => clean.push(']'),
            'Ø' | 'ø' => clean.push('D'),
            '°' => clean.push_str("deg"),
            '×' => clean.push('x'),
            '–' | '—' => clean.push('-'),
            c if c.is_ascii() && !c.is_control() && !matches!(c, '?' | '!' | '~') => clean.push(c),
            _ => clean.push('_'),
        }
        if clean.len() >= 69 {
            clean.truncate(69);
            break;
        }
    }
    clean
}

fn fmt_coord(v: f64) -> String {
    let v = coord(v);
    format!("{v:.3}")
}

fn coord(value: f64) -> f64 {
    (value * 1000.0).round() / 1000.0 + 0.0
}

struct Writer {
    out: String,
    line_no: usize,
    xy: Option<[f64; 2]>,
    z: Option<f64>,
    safe_z: f64,
    cutting_mode: Option<&'static str>,
    exact_path: bool,
}

impl Writer {
    fn line(&mut self, text: &str) {
        self.line_no += 1;
        // Mach3 accepts at most five digits. Later blocks can omit N.
        if self.line_no <= 99_999 {
            let _ = writeln!(self.out, "N{} {}", self.line_no, text);
        } else {
            let _ = writeln!(self.out, "{text}");
        }
    }

    fn comment(&mut self, text: &str) {
        self.line(&format!("({})", gcode_comment(text)));
    }

    fn path_mode(&mut self, exact: bool) {
        if self.exact_path != exact
            && let Some(cut) = self.cutting_mode
        {
            self.line(if exact { "G61" } else { cut });
            self.exact_path = exact;
        }
    }

    fn rapid_z(&mut self, z: f64) {
        let z = coord(z);
        if self.z != Some(z) {
            self.path_mode(true);
            self.line(&format!("G0 Z{}", fmt_coord(z)));
            self.z = Some(z);
        }
    }

    fn rapid_xy(&mut self, xy: [f64; 2]) {
        let xy = xy.map(coord);
        if self.xy != Some(xy) {
            self.path_mode(true);
            self.line(&format!("G0 X{} Y{}", fmt_coord(xy[0]), fmt_coord(xy[1])));
            self.xy = Some(xy);
        }
    }

    fn travel(&mut self, to: [f64; 3], plunge_feed: f64) {
        let [x, y, z] = to.map(coord);
        if self.xy != Some([x, y]) {
            let clearance = self.safe_z.max(z).max(self.z.unwrap_or(self.safe_z));
            self.rapid_z(clearance);
            self.rapid_xy([x, y]);
        }
        match self.z {
            Some(current_z) if z < current_z => {
                self.path_mode(true);
                self.line(&format!("G1 Z{} F{:.3}", fmt_coord(z), plunge_feed));
                self.z = Some(z);
            }
            _ => self.rapid_z(z),
        }
    }

    fn cut(&mut self, to: [f64; 3], feed: f64) {
        let [x, y, z] = to.map(coord);
        if self.xy != Some([x, y]) || self.z != Some(z) {
            self.path_mode(self.xy == Some([x, y]));
            self.line(&format!(
                "G1 X{} Y{} Z{} F{:.3}",
                fmt_coord(x),
                fmt_coord(y),
                fmt_coord(z),
                feed
            ));
            self.xy = Some([x, y]);
            self.z = Some(z);
        }
    }
}

fn operation_rank(operation: &str) -> u8 {
    match operation {
        "registration_pin" => 0,
        "pocket" => 4,
        "surface_3d_roughing" => 1,
        "surface_3d_finishing" => 2,
        "drill" => 3,
        "v_carve" => 5,
        "chamfer" => 6,
        "profile_outside" | "profile_on" | "profile_inside" => 100,
        _ => 50,
    }
}

// Inner holes share the operation name with inside-offset perimeter cuts.
// Preserve the phase-2 distinction so a hole is cut before a part is released.
fn pass_rank(pass: &ToolpathPass) -> u8 {
    if pass.operation == "profile_inside" && pass.id.starts_with("inside_s") {
        7
    } else {
        operation_rank(&pass.operation)
    }
}

fn push_travel(
    segments: &mut Vec<ToolpathSegment>,
    from: [f64; 3],
    to: [f64; 3],
    safe_z: f64,
    plunge_feed: f64,
) {
    let mut current = from;
    let mut push = |next, kind: &str, feed| {
        if current != next {
            segments.push(ToolpathSegment {
                from: current,
                to: next,
                move_kind: kind.to_string(),
                feed_mm_min: feed,
            });
            current = next;
        }
    };
    let xy_changed = from[..2] != to[..2];
    if xy_changed {
        let travel_z = from[2].max(to[2]).max(safe_z);
        push([from[0], from[1], travel_z], "rapid", 3000.0);
        push([to[0], to[1], travel_z], "rapid", 3000.0);
    }
    if to[2] < from[2] || (xy_changed && to[2] < safe_z.max(from[2])) {
        push(to, "plunge", plunge_feed);
    } else {
        push(to, "rapid", 3000.0);
    }
}

// Only a just-drilled vertical column is proven clear. An earlier pass,
// another XY or a standalone retract is not sufficient evidence.
fn peck_reentry(segments: &[ToolpathSegment], next: &ToolpathSegment, approach: f64) -> bool {
    let [.., peck, retract] = segments else {
        return false;
    };
    peck.move_kind == "plunge"
        && peck.from[2] > peck.to[2]
        && peck.to[2] < 0.
        && peck.from[..2] == peck.to[..2]
        && peck.to == retract.from
        && retract.move_kind == "rapid"
        && retract.from[..2] == retract.to[..2]
        && retract.to == next.from
        && next.from[2] == approach
        && next.from[..2] == next.to[..2]
        && next.to[2] < approach
        && next.to[2] >= coord(peck.to[2] + 0.5)
}

/// Put the same order and clearance moves into the simulator and the export.
pub fn prepare_toolpaths(
    passes: &mut [ToolpathPass],
    tools: &[ToolSpec],
    material: &str,
    safe_z: f64,
) -> Vec<SafetyCheck> {
    let safe_z = coord(safe_z);
    let mut checks = Vec::new();
    passes.sort_by_key(|pass| {
        (
            pass.sheet_index,
            pass.side == "bottom",
            pass_rank(pass),
            pass.tool_number,
            pass.tool_id.clone(),
        )
    });
    let mut last_position: BTreeMap<(usize, String), (u32, [f64; 3])> = BTreeMap::new();
    for pass in passes {
        let tool = effective_tool(tools, &pass.tool_id, material);
        let mut segments = Vec::with_capacity(pass.segments.len());
        let key = (pass.sheet_index, pass.side.clone());
        let mut current = last_position
            .get(&key)
            .filter(|(number, _)| *number == pass.tool_number)
            .map(|(_, pos)| *pos);
        let mut error = None;
        if pass.spindle_rpm == 0 {
            error = Some(("zero_spindle_rpm", "putaran spindle nol"));
        }
        for mut seg in std::mem::take(&mut pass.segments) {
            if !seg
                .from
                .iter()
                .chain(&seg.to)
                .all(|v| v.is_finite() && v.abs() <= 1e6)
                || !seg.feed_mm_min.is_finite()
                || seg.feed_mm_min <= 0.0
            {
                error = Some((
                    "invalid_motion",
                    "koordinat atau kecepatan gerak tidak valid",
                ));
                break;
            }
            seg.from = seg.from.map(coord);
            seg.to = seg.to.map(coord);
            let previous = current.unwrap_or([seg.from[0], seg.from[1], safe_z]);
            if previous != seg.from {
                if seg.from[2] < 0.0
                    && (previous[..2] != seg.from[..2] || previous[2] > seg.from[2])
                {
                    error = Some((
                        "discontinuous_cut",
                        "awal segmen memerlukan gerakan turun yang belum direncanakan",
                    ));
                    break;
                }
                push_travel(
                    &mut segments,
                    previous,
                    seg.from,
                    safe_z,
                    tool.plunge_rate_mm_min,
                );
            }
            let target = seg.to;
            if seg.move_kind == "rapid" {
                if matches!(pass.operation.as_str(), "drill" | "registration_pin")
                    && tool.id == pass.tool_id
                    && matches!(tool.tool_type.as_str(), "drill" | "forstner")
                    && peck_reentry(&segments, &seg, safe_z.min(1.5))
                {
                    // Controllers use a feed-controlled descent, never a
                    // downward G0. Keep the simulator and exported G1 in sync.
                    seg.move_kind = "plunge".into();
                    seg.feed_mm_min = 3000.;
                    segments.push(seg);
                    current = Some(target);
                    continue;
                }
                if seg.to[2] < 0.0 && (seg.from[..2] != seg.to[..2] || seg.to[2] < seg.from[2]) {
                    error = Some(("unsafe_rapid", "gerakan cepat menuju kedalaman potong"));
                    break;
                }
                push_travel(
                    &mut segments,
                    seg.from,
                    seg.to,
                    safe_z,
                    tool.plunge_rate_mm_min,
                );
            } else if seg.from != seg.to {
                let dz = (seg.to[2] - seg.from[2]).abs();
                if dz > 0.0 {
                    seg.feed_mm_min = seg
                        .feed_mm_min
                        .min(tool.plunge_rate_mm_min * dist3(seg.from, seg.to) / dz);
                }
                segments.push(seg);
            }
            current = Some(target);
        }
        if let Some(end) = current {
            push_travel(
                &mut segments,
                end,
                [end[0], end[1], end[2].max(safe_z)],
                safe_z,
                tool.plunge_rate_mm_min,
            );
            last_position.insert(
                key,
                (pass.tool_number, [end[0], end[1], end[2].max(safe_z)]),
            );
        }
        if error.is_none()
            && !segments
                .iter()
                .any(|s| s.move_kind != "rapid" && s.to[2].min(s.from[2]) < 0.)
        {
            error = Some((
                "empty_operation",
                "tidak ada gerak potong setelah pembulatan",
            ));
        }
        pass.segments = segments;
        if let Some((code, reason)) = error {
            checks.push(SafetyCheck {
                level: "error".to_string(),
                code: code.to_string(),
                message: format!("{}: {reason}.", pass.label),
                part_id: None,
            });
        }
    }
    checks
}

/// Windows DOS device names are still reserved even with an extension, so a
/// generated filename such as `CON.nc` would be unusable on those hosts.
fn is_reserved_dos_name(name: &str) -> bool {
    let stem = name
        .trim()
        .split('.')
        .next()
        .unwrap_or("")
        .trim_end_matches(|c| c == '-' || c == '_');
    let stem = stem.to_ascii_lowercase();
    if matches!(stem.as_str(), "con" | "prn" | "aux" | "nul") {
        return true;
    }
    let bytes = stem.as_bytes();
    bytes.len() == 4
        && (bytes.starts_with(b"com") || bytes.starts_with(b"lpt"))
        && (b'1'..=b'9').contains(&bytes[3])
}

pub fn generate_gcode_outputs(
    machine: &str,
    project_name: &str,
    toolpaths: &[ToolpathPass],
    summary: &CamSummary,
    double_sided: bool,
    safe_z_mm: f64,
) -> Vec<GcodeOutput> {
    // A dead spindle would make the machine plunge cold tool into stock.
    if toolpaths.iter().any(|p| p.spindle_rpm == 0) {
        return Vec::new();
    }

    let mut buckets: BTreeMap<(usize, String), Vec<&ToolpathPass>> = BTreeMap::new();
    for pass in toolpaths {
        buckets
            .entry((pass.sheet_index, pass.side.clone()))
            .or_default()
            .push(pass);
    }
    let multi_sheet = summary.total_sheets > 1
        || buckets
            .keys()
            .next()
            .zip(buckets.keys().next_back())
            .is_some_and(|(first, last)| first.0 != last.0);
    let clean_proj: String = project_name
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || c == '-' || c == '_' {
                c
            } else {
                '_'
            }
        })
        .collect();
    // Keep the filename portable and short enough for common controller/send tools.
    let clean_proj: String = clean_proj.chars().take(48).collect();
    let base_name = if clean_proj.is_empty() {
        "sket_cnc".to_string()
    } else if is_reserved_dos_name(&clean_proj) {
        format!("job_{clean_proj}")
    } else {
        clean_proj
    };
    let ext = match machine {
        "mach3" => "tap",
        "linuxcnc" => "ngc",
        _ => "nc",
    };

    let mut outputs: Vec<GcodeOutput> = buckets
        .into_iter()
        .filter_map(|((sheet_index, side), mut passes)| {
            if passes.is_empty() {
                return None;
            }
            // Stable operation ordering preserves dependencies inside an operation
            // while grouping passes by tool number to prevent tool thrashing.
            passes.sort_by_key(|p| (pass_rank(p), p.tool_number, p.tool_id.clone()));
            let content = render_side(
                machine,
                &base_name,
                sheet_index,
                &side,
                &passes,
                summary,
                safe_z_mm,
            );
            let sheet_suffix = if multi_sheet {
                format!("_lembar{}", sheet_index + 1)
            } else {
                String::new()
            };
            let side_suffix = if double_sided || side == "bottom" {
                if side == "bottom" {
                    "_sisi_bawah"
                } else {
                    "_sisi_atas"
                }
            } else {
                ""
            };
            Some(GcodeOutput {
                side: side.clone(),
                filename_hint: format!("{base_name}{sheet_suffix}{side_suffix}.{ext}"),
                machine: machine.to_string(),
                line_count: content.lines().count(),
                content,
            })
        })
        .collect();
    outputs.sort_by_key(|o| if o.side == "bottom" { 1 } else { 0 });
    outputs
}

fn render_side(
    machine: &str,
    project: &str,
    sheet_index: usize,
    side: &str,
    passes: &[&ToolpathPass],
    summary: &CamSummary,
    safe_z_mm: f64,
) -> String {
    let safe_z = if safe_z_mm.is_finite() && safe_z_mm > 0.0 {
        safe_z_mm
    } else {
        5.0
    };
    let mut w = Writer {
        out: String::with_capacity(8192),
        line_no: 0,
        xy: None,
        z: None,
        safe_z: coord(safe_z),
        cutting_mode: match machine {
            "mach3" => Some("G64"),
            "linuxcnc" => Some("G64 P0.05"),
            _ => None,
        },
        exact_path: true,
    };
    let side_label = if side == "bottom" {
        "Sisi Bawah"
    } else {
        "Sisi Atas"
    };
    w.comment(&format!("Project: {project}"));
    w.comment(&format!("Sheet {} | {side_label}", sheet_index + 1));
    if machine == "mach3" {
        // Literal header fits within 78 bytes including the early N prefix.
        w.line("(NOTE: G04 P dwell in seconds; configure Mach3 General Logic accordingly)");
    }
    w.comment("Restart markers are navigation only");
    w.comment("Restart state is unverified");
    let (cut_mm, rapid_mm, minutes, min_z, segments) = side_stats(passes);
    w.comment(&format!(
        "Side: cut {:.1}mm rapid {:.1}mm",
        cut_mm, rapid_mm
    ));
    w.comment(&format!(
        "Side time {:.1}min Z {:.2}mm segments {}",
        minutes, min_z, segments
    ));
    w.comment(&format!(
        "Global: {:.1}min cut {:.1}mm rapid {:.1}mm",
        summary.estimated_minutes, summary.cut_length_mm, summary.rapid_length_mm
    ));
    w.comment(&format!("Global segments {}", summary.total_segments));

    w.line("G21 G90 G17 G94 G54");
    w.line("G92.1");
    match machine {
        "mach3" => w.line("G40 G80 G91.1 G61"),
        _ => w.line("G40 G80 G61"),
    }
    w.rapid_z(safe_z);

    let mut current_tool: Option<u32> = None;
    let mut current_rpm: u32 = 0;

    for (pass_index, pass) in passes.iter().enumerate() {
        w.comment(&format!("{} - {}", pass.label, pass.tool_name));
        let op_line = w.line_no + 2;
        let line_prefix = if op_line <= 99_999 { 'N' } else { 'L' };
        w.comment(&format!(
            "RESTART NAVIGATION ONLY {line_prefix}{op_line} {}",
            pass.label
        ));
        if current_tool != Some(pass.tool_number) {
            w.rapid_z(safe_z.max(w.z.unwrap_or(safe_z)));
            w.line("M5");
            w.line("G49");
            match machine {
                "mach3" | "linuxcnc" => {
                    w.line(&format!("T{} M6", pass.tool_number));
                    w.line(&format!("G43 H{}", pass.tool_number));
                }
                _ => {
                    w.comment(&format!(
                        "Ganti Mata Pisau T{}: {}",
                        pass.tool_number, pass.tool_name
                    ));
                    w.line("M0");
                }
            }
            w.xy = None;
            w.z = None;
            w.rapid_z(safe_z);
            current_tool = Some(pass.tool_number);
            current_rpm = 0;
        } else {
            // Reassert absolute/exact mode. Never duplicate a zero-distance
            // rapid when the prepared pass has already retracted to safe Z.
            w.line("G90 G61");
            w.exact_path = true;
            w.rapid_z(safe_z.max(w.z.unwrap_or(safe_z)));
        }
        if current_rpm != pass.spindle_rpm {
            w.rapid_z(safe_z.max(w.z.unwrap_or(safe_z)));
            w.line(&format!("M3 S{}", pass.spindle_rpm));
            w.line("G4 P3");
            current_rpm = pass.spindle_rpm;
        }

        let same_tool_next = passes
            .get(pass_index + 1)
            .is_some_and(|next| next.tool_number == pass.tool_number);
        for (index, seg) in pass.segments.iter().enumerate() {
            // Place the final safe retract immediately after the next marker.
            // There are only comments and mode words between the two passes.
            if same_tool_next
                && index + 1 == pass.segments.len()
                && seg.move_kind == "rapid"
                && seg.from[..2] == seg.to[..2]
                && seg.from[2] < safe_z
                && seg.to[2] == safe_z
                && w.xy == Some([seg.from[0], seg.from[1]])
                && w.z == Some(seg.from[2])
            {
                continue;
            }
            w.travel(seg.from, seg.feed_mm_min);
            if seg.move_kind == "rapid" {
                w.travel(seg.to, seg.feed_mm_min);
            } else {
                w.cut(seg.to, seg.feed_mm_min);
            }
        }
    }

    w.rapid_z(safe_z.max(w.z.unwrap_or(safe_z)));
    w.line("M5");
    w.line("G49");
    w.line("M9");
    w.line("M30");
    w.out
}

fn side_stats(passes: &[&ToolpathPass]) -> (f64, f64, f64, f64, usize) {
    let (mut cut, mut rapid, mut minutes, mut min_z, mut count) = (0.0, 0.0, 0.0, 0.0f64, 0usize);
    let mut running = None;
    for pass in passes {
        let spindle = (pass.tool_number, pass.spindle_rpm);
        if running != Some(spindle) {
            minutes += 3.0 / 60.0;
            running = Some(spindle);
        }
        for seg in &pass.segments {
            let d = dist3(seg.from, seg.to);
            min_z = min_z.min(seg.from[2]).min(seg.to[2]);
            count += 1;
            if seg.move_kind == "rapid" {
                rapid += d;
                minutes += d / 3000.0;
            } else {
                cut += d;
                minutes += d / seg.feed_mm_min;
            }
        }
    }
    (cut, rapid, minutes, min_z, count)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::ToolpathSegment;

    fn strip_n(content: &str) -> String {
        content
            .lines()
            .map(|l| {
                l.split_once(' ')
                    .filter(|(prefix, _)| prefix.starts_with('N'))
                    .map_or(l, |(_, rest)| rest)
            })
            .collect::<Vec<_>>()
            .join("\n")
    }

    fn pass(
        label: &str,
        tool: &str,
        number: u32,
        rpm: u32,
        from: [f64; 3],
        to: [f64; 3],
    ) -> ToolpathPass {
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
    fn reserved_dos_project_names_are_prefixed_for_filename_hints() {
        let pass = pass("p", "t", 1, 1000, [0.0, 0.0, 0.0], [1.0, 0.0, -1.0]);
        for name in ["CON", "nul", "Com1", "LPT9"] {
            let files =
                generate_gcode_outputs("grbl", name, &[pass.clone()], &summary(), false, 5.0);
            assert!(
                files[0].filename_hint.starts_with("job_"),
                "{name} -> {}",
                files[0].filename_hint
            );
        }
        let files = generate_gcode_outputs("grbl", "converted", &[pass], &summary(), false, 5.0);
        assert!(files[0].filename_hint.starts_with("converted."));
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
        let g = strip_n(&out[0].content);
        assert!(g.contains("Keruk Kantong rangka bawah 18mm [9.0mm] - Pisau Rata D6"));
        assert!(!g.contains("(9.0mm)"));
        assert!(g.chars().all(|c| c.is_ascii()));
        for line in g
            .lines()
            .filter(|l| l.starts_with('(') || l.starts_with('['))
        {
            assert!(
                line.starts_with('(') && line.ends_with(')'),
                "bad comment: {line}"
            );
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
        let stripped = strip_n(&out[0].content);
        let motion: Vec<&str> = stripped
            .lines()
            .filter(|l| l.starts_with("G0 ") || l.starts_with("G1 "))
            .collect();
        assert_eq!(motion[0], "G0 Z5.000");
        let first_xy = motion.iter().position(|l| l.contains(" X")).unwrap();
        assert!(
            motion[..first_xy]
                .iter()
                .all(|l| !l.contains(" X") && !l.contains(" Y"))
        );
        assert!(!motion[first_xy].contains('Z'));
    }

    #[test]
    fn preamble_and_footer_are_machine_safe() {
        let pass = pass("A", "Pisau 6", 2, 15000, [0.0, 0.0, 5.0], [1.0, 0.0, -18.0]);
        for machine in ["grbl", "mach3", "linuxcnc"] {
            let out = generate_gcode_outputs(
                machine,
                "produk-TA",
                &[pass.clone()],
                &summary(),
                false,
                25.0,
            );
            let g = strip_n(&out[0].content);
            assert!(g.contains("G21 G90 G17 G94 G54"), "{machine}: {g}");
            assert!(
                out[0].content.lines().all(|l| l.len() <= 78),
                "{machine}: line too long"
            );
            assert!(
                g.lines().any(|l| l == "G0 Z25.000"),
                "{machine}: safe Z ignored"
            );
            assert!(
                g.trim_end().ends_with("M30"),
                "{machine}: wrong program end"
            );
            if machine == "mach3" {
                assert!(g.contains("G91.1") && g.contains("G64") && g.contains("G43 H2"));
            }
            if machine == "linuxcnc" {
                assert!(g.contains("G43 H2"));
                assert!(!g.contains("G53"), "machine origin is not configured");
            }
        }
    }

    #[test]
    fn grbl_tool_change_pauses_and_retracts() {
        let passes = vec![
            pass("A", "Pisau 6", 2, 15000, [0.0, 0.0, 5.0], [1.0, 0.0, -1.0]),
            pass("B", "Pisau V", 4, 15000, [2.0, 0.0, 5.0], [3.0, 0.0, -1.0]),
        ];
        let out = generate_gcode_outputs("grbl", "produk-TA", &passes, &summary(), false, 10.0);
        let g = strip_n(&out[0].content);
        assert!(
            g.contains("G0 Z10.000\nM5"),
            "no retract before tool change"
        );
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
        let g = strip_n(&out[0].content);
        assert_eq!(g.matches("M3 S15000").count(), 2);
        assert!(g.matches("M5").count() >= 2);
        assert!(g.contains("(Ganti Mata Pisau T4: Pisau 6)"));
        assert!(g.contains("G4 P3"));
    }

    #[test]
    fn multi_sheet_gets_separate_files_and_profile_outside_last() {
        let mut a = pass(
            "Pocket",
            "Pisau 6",
            2,
            15000,
            [0.0, 0.0, 5.0],
            [1.0, 0.0, -1.0],
        );
        a.sheet_index = 0;
        let mut profile = pass(
            "Profile",
            "Pisau 6",
            2,
            15000,
            [2.0, 0.0, 5.0],
            [3.0, 0.0, -1.0],
        );
        profile.operation = "profile_outside".to_string();
        profile.sheet_index = 0;
        let mut b = pass(
            "Sheet2",
            "Pisau 6",
            2,
            15000,
            [0.0, 0.0, 5.0],
            [1.0, 0.0, -1.0],
        );
        b.sheet_index = 1;
        let out =
            generate_gcode_outputs("grbl", "projek", &[profile, a, b], &summary(), false, 5.0);
        assert_eq!(out.len(), 2, "multi-sheet harus 2 file .nc");
        assert!(out.iter().all(|o| o.filename_hint.contains("lembar")));
        let g = strip_n(&out[0].content);
        let cut = g.find("G1 X1.000").unwrap();
        let prof = g.find("(Profile - Pisau").unwrap();
        assert!(prof > cut, "profile_outside harus terakhir");
    }

    #[test]
    fn zero_rpm_and_zero_length_rapid_are_absent() {
        let mut bad = pass("A", "Pisau 6", 2, 15000, [0.0, 0.0, 5.0], [1.0, 0.0, -1.0]);
        bad.spindle_rpm = 0;
        assert!(generate_gcode_outputs("grbl", "p", &[bad], &summary(), false, 5.0).is_empty());
        let mut p = pass("A", "Pisau 6", 2, 15000, [0.0, 0.0, 5.0], [0.0, 0.0, -1.0]);
        p.segments[0].move_kind = "rapid".to_string();
        let content = &generate_gcode_outputs("grbl", "p", &[p], &summary(), false, 5.0)[0].content;
        let g = strip_n(content);
        assert!(!g.contains("G0 X0.000 Y0.000 Z"));
        assert!(content.contains("N10 "), "nomor baris wajib ada");
    }

    #[test]
    fn prepared_passes_include_safe_inter_part_travel() {
        let mut a = pass("A", "Pisau 6", 2, 15000, [0.0, 0.0, 5.0], [1.0, 0.0, -1.0]);
        let mut b = pass(
            "B",
            "Pisau 6",
            2,
            15000,
            [10.0, 0.0, 5.0],
            [11.0, 0.0, -1.0],
        );
        a.operation = "pocket".into();
        b.operation = "profile_inside".into();
        let mut passes = vec![b, a];
        let checks = prepare_toolpaths(&mut passes, &[], "plywood", 5.0);
        assert!(checks.is_empty());
        assert_eq!(passes[0].label, "A");
        let bridge = passes[1]
            .segments
            .iter()
            .find(|s| s.from[0] == 1.0 && s.to[0] == 10.0);
        assert!(bridge.is_some(), "inter-part XY bridge must be planned");
        assert!(bridge.unwrap().from[2] >= 5.0 && bridge.unwrap().to[2] >= 5.0);
    }

    #[test]
    fn files_report_side_stats_and_restart_markers_as_navigation_only() {
        let top = pass(
            "Top",
            "Pisau 6",
            2,
            15000,
            [0.0, 0.0, 5.0],
            [1.0, 0.0, -1.0],
        );
        let mut bottom = pass(
            "Bottom",
            "Pisau 6",
            2,
            15000,
            [0.0, 0.0, 5.0],
            [20.0, 0.0, -1.0],
        );
        bottom.side = "bottom".into();
        let mut summary = summary();
        summary.estimated_minutes = 999.0;
        let out = generate_gcode_outputs(
            "linuxcnc",
            "a very long / project name with unsafe chars",
            &[top, bottom],
            &summary,
            true,
            5.0,
        );
        assert_eq!(out.len(), 2);
        for file in &out {
            let g = strip_n(&file.content);
            assert!(g.contains("Restart markers are navigation only"));
            assert!(g.contains("RESTART NAVIGATION ONLY"));
            assert!(g.contains("Global: 999.0min"));
            assert!(g.contains("G49"));
            let footer = g.rsplit_once("M5\n").unwrap().1;
            assert!(!footer.contains("G0 X"), "do not assume a park position");
            assert!(file.filename_hint.len() < 100);
            assert!(
                file.filename_hint
                    .chars()
                    .all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '-' | '.'))
            );
        }
        let top = out.iter().find(|o| o.side == "top").unwrap();
        let bottom = out.iter().find(|o| o.side == "bottom").unwrap();
        assert!(strip_n(&top.content).contains("Side: cut 6.1mm"));
        assert!(strip_n(&bottom.content).contains("Side: cut 20.9mm"));
    }

    #[test]
    fn passes_group_by_tool_number_within_same_operation_rank() {
        let mut p1_t2 = pass("P1", "Tool 2", 2, 15000, [0.0, 0.0, 5.0], [10.0, 0.0, -2.0]);
        p1_t2.operation = "pocket".into();
        let mut p2_t1 = pass(
            "P2",
            "Tool 1",
            1,
            15000,
            [20.0, 0.0, 5.0],
            [30.0, 0.0, -2.0],
        );
        p2_t1.operation = "pocket".into();
        let mut p3_t2 = pass(
            "P3",
            "Tool 2",
            2,
            15000,
            [40.0, 0.0, 5.0],
            [50.0, 0.0, -2.0],
        );
        p3_t2.operation = "pocket".into();
        let mut prof_t1 = pass(
            "Prof",
            "Tool 1",
            1,
            15000,
            [60.0, 0.0, 5.0],
            [70.0, 0.0, -18.0],
        );
        prof_t1.operation = "profile_outside".into();

        let mut passes = vec![prof_t1, p1_t2, p2_t1, p3_t2];
        prepare_toolpaths(&mut passes, &[], "plywood", 5.0);
        let order: Vec<(&str, u32, &str)> = passes
            .iter()
            .map(|p| (p.operation.as_str(), p.tool_number, p.label.as_str()))
            .collect();
        assert_eq!(
            order,
            vec![
                ("pocket", 1, "P2"),
                ("pocket", 2, "P1"),
                ("pocket", 2, "P3"),
                ("profile_outside", 1, "Prof"),
            ]
        );
    }

    #[test]
    fn tool_change_starts_at_new_xy_and_keeps_compensation_until_retract() {
        let mut passes = vec![
            pass("A", "Bit", 1, 10000, [1., 1., 5.], [13., 2., -1.]),
            pass("B", "Bit", 2, 10000, [40., 2., 5.], [60., 2., -1.]),
        ];
        assert!(prepare_toolpaths(&mut passes, &[], "mdf", 5.).is_empty());
        assert_eq!(passes[1].segments[0].from, [40., 2., 5.]);
        for machine in ["mach3", "linuxcnc", "grbl"] {
            let files = generate_gcode_outputs(machine, "test", &passes, &summary(), false, 5.);
            let g = strip_n(&files[0].content);
            assert!(g.find("G0 Z5.000").unwrap() < g.find("G49").unwrap());
            assert_eq!(
                g.contains(
                    "(NOTE: G04 P dwell in seconds; configure Mach3 General Logic accordingly)"
                ),
                machine == "mach3"
            );
            if machine != "grbl" {
                for n in [1, 2] {
                    assert!(g.contains(&format!("M5\nG49\nT{n} M6\nG43 H{n}")));
                }
            }
            assert!(!g.contains("G0 X13.000"));
        }
    }

    #[test]
    fn same_tool_marker_restores_safe_context_and_dwell_tracks_starts() {
        let a = pass("A", "Bit", 1, 10000, [1., 1., 5.], [13., 2., -1.]);
        let b = pass("B", "Bit", 1, 10000, [40., 2., 5.], [60., 2., -1.]);
        let c = pass("C", "Bit", 1, 12000, [60., 2., 5.], [80., 2., -1.]);
        let d = pass("D", "Bit", 2, 12000, [70., 2., 5.], [90., 2., -1.]);
        let refs = [&a, &b, &c, &d];
        let travel: f64 = refs
            .iter()
            .flat_map(|p| &p.segments)
            .map(|s| dist3(s.from, s.to) / s.feed_mm_min)
            .sum();
        assert!((side_stats(&refs).2 - travel - 3. * 3. / 60.).abs() < 1e-9);
        let g = strip_n(&render_side(
            "mach3",
            "test",
            0,
            "top",
            &refs,
            &summary(),
            5.,
        ));
        assert_eq!(g.matches("G4 P3").count(), 3);
        let after = g.split("RESTART NAVIGATION ONLY").nth(2).unwrap();
        assert!(after.find("G0 Z5.000").unwrap() < after.find("G0 X40.000").unwrap());
        assert_eq!(
            operation_rank("profile_on"),
            operation_rank("profile_outside")
        );
        assert_eq!(
            operation_rank("profile_inside"),
            operation_rank("profile_outside")
        );
        let mut prepared = [a, b];
        assert!(prepare_toolpaths(&mut prepared, &[], "mdf", 5.).is_empty());
        let g = strip_n(
            &generate_gcode_outputs("mach3", "test", &prepared, &summary(), false, 5.)[0].content,
        );
        let after = g.split("RESTART NAVIGATION ONLY").nth(2).unwrap();
        assert!(after.find("G0 Z5.000").unwrap() < after.find("G0 X40.000").unwrap());
        assert!(!g.contains("G0 Z5.000\nG0 Z5.000"));
    }

    #[test]
    fn peck_reentry_requires_a_matching_drilled_column_and_clearance() {
        use crate::phase2_cam25d::{build_drill_segments, default_tools};
        let tools = default_tools();
        let tool = effective_tool(&tools, "drill_5", "mdf");
        let mut p = pass(
            "Bor",
            "Drill",
            tool.number,
            tool.spindle_rpm,
            [0.; 3],
            [0.; 3],
        );
        p.operation = "drill".into();
        p.tool_id = tool.id.clone();
        p.segments = build_drill_segments([20., 20.], 5., 7., &tool, "peck", 2., 5.);
        let mut valid = [p.clone()];
        let checks = prepare_toolpaths(&mut valid, &tools, "mdf", 5.);
        assert!(checks.is_empty(), "{checks:?}");
        assert!(valid[0].segments.iter().any(|s| s.move_kind == "plunge"
            && s.feed_mm_min == 3000.
            && s.to == [20., 20., -1.5]));
        let g = strip_n(
            &generate_gcode_outputs("grbl", "test", &valid, &summary(), false, 5.)[0].content,
        );
        assert!(g.contains("G1 X20.000 Y20.000 Z-1.500 F3000.000"), "{g}");
        let entry = p
            .segments
            .iter()
            .position(|s| s.move_kind == "rapid" && s.to[2] < 0.)
            .unwrap();
        for wrong in 0..4 {
            let mut bad = p.clone();
            match wrong {
                0 => bad.segments[entry].to[0] += 1.,
                1 => bad.segments[entry].to[2] -= 0.001,
                2 => bad.operation = "pocket".into(),
                _ => {
                    bad.segments.drain(..entry);
                }
            }
            let checks = prepare_toolpaths(&mut [bad], &tools, "mdf", 5.);
            assert!(
                checks.iter().any(|c| c.code == "unsafe_rapid"),
                "{wrong} {checks:?}"
            );
        }
    }
}
