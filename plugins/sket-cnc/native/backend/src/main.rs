#![cfg_attr(target_os = "windows", windows_subsystem = "windows")]

mod geom2d;
mod model;
mod phase1_prep;
mod phase2_cam25d;
mod phase3_advanced;
mod phase4_surface3d;
mod post_processor;
mod sim_engine;

use geom2d::dist3;
use model::{
    Bounds, CamSummary, Command, GenerateCamResult, JobError, MAX_MESSAGE_BYTES, MAX_POINTS,
    Outcome, PartSpec, Request, Response, ResponsePayload, SCHEMA_VERSION, SafetyCheck,
    SheetConfig, SimulationGrid,
};
use phase1_prep::{build_dxf, nest_parts, run_nest_and_dxf};
use phase2_cam25d::{
    default_library_result, default_tools, effective_tool, generate_25d_for_sheet,
};
use phase3_advanced::{
    build_registration_pins, generate_chamfer_for_sheet, generate_vcarve_for_sheet,
    mirror_sheet_for_bottom,
};
use phase4_surface3d::generate_3d_surface_passes;
use post_processor::{generate_gcode_outputs, prepare_toolpaths};
use std::error::Error;
use std::fs::{File, OpenOptions};
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use std::process::ExitCode;

fn measure_bounds(points_mm: &[[f64; 3]]) -> Result<Bounds, JobError> {
    if points_mm.is_empty() || points_mm.len() > MAX_POINTS {
        return Err(JobError {
            code: "invalid_point_count",
            message: "Jumlah titik harus antara 1 dan 100.000.",
        });
    }

    let mut min_mm = points_mm[0];
    let mut max_mm = min_mm;
    for point in points_mm {
        for (axis, &coordinate) in point.iter().enumerate() {
            if !coordinate.is_finite() {
                return Err(JobError {
                    code: "invalid_coordinate",
                    message: "Koordinat harus berupa angka finite dalam milimeter.",
                });
            }
            min_mm[axis] = min_mm[axis].min(coordinate);
            max_mm[axis] = max_mm[axis].max(coordinate);
        }
    }

    let size_mm = std::array::from_fn(|axis| max_mm[axis] - min_mm[axis]);
    if size_mm.iter().any(|size| !size.is_finite()) {
        return Err(JobError {
            code: "coordinate_range",
            message: "Rentang koordinat terlalu besar.",
        });
    }

    Ok(Bounds {
        point_count: points_mm.len(),
        min_mm,
        max_mm,
        size_mm,
    })
}

fn validate_parts_and_sheet(parts: &[PartSpec], sheet: &SheetConfig) -> Result<(), JobError> {
    let invalid = |code: &'static str, message: &'static str| JobError { code, message };
    if !sheet.width_mm.is_finite()
        || !sheet.length_mm.is_finite()
        || sheet.width_mm <= 0.0
        || sheet.length_mm <= 0.0
    {
        return Err(invalid("invalid_parameter", "Ukuran lembaran tidak valid."));
    }
    if !sheet.gap_mm.is_finite() || sheet.gap_mm < 0.0 || sheet.gap_mm > 100.0 {
        return Err(invalid(
            "invalid_parameter",
            "Jarak antar papan tidak valid.",
        ));
    }
    if !sheet.border_margin_mm.is_finite() || sheet.border_margin_mm < 0.0 {
        return Err(invalid("invalid_parameter", "Margin tepi tidak valid."));
    }
    if parts.len() > 200 {
        return Err(invalid("invalid_parameter", "Jumlah part terlalu banyak."));
    }
    if parts
        .iter()
        .try_fold(0usize, |sum, p| sum.checked_add(p.qty))
        .is_none_or(|qty| qty > 500)
    {
        return Err(invalid(
            "invalid_parameter",
            "Total instans part terlalu banyak.",
        ));
    }
    for part in parts {
        if !part.thickness_mm.is_finite() || part.thickness_mm <= 0.0 || part.thickness_mm > 500.0 {
            return Err(invalid("invalid_parameter", "Ketebalan papan tidak valid."));
        }
        if part.qty == 0 || part.qty > 500 {
            return Err(invalid(
                "invalid_parameter",
                "Jumlah per part harus antara 1 dan 500.",
            ));
        }
        let finite2 = |p: &[f64; 2]| p.iter().all(|v| v.is_finite() && v.abs() <= 1e5);
        if !part.outline.iter().all(finite2)
            || !part.pockets.iter().all(|p| p.points.iter().all(finite2))
            || !part.through_holes.iter().all(|h| h.iter().all(finite2))
            || !part.v_carve_contours.iter().all(|h| h.iter().all(finite2))
            || !part.surface_triangles.iter().all(|t| {
                t.iter()
                    .all(|v| v.iter().all(|c| c.is_finite() && c.abs() <= 1e5))
            })
            || !part.drills.iter().all(|d| {
                finite2(&d.center)
                    && d.diameter_mm.is_finite()
                    && d.diameter_mm > 0.0
                    && d.depth_mm.is_finite()
                    && d.depth_mm > 0.0
            })
        {
            return Err(invalid(
                "invalid_parameter",
                "Koordinat geometri tidak valid.",
            ));
        }
    }
    Ok(())
}

fn validate_generate_command(cmd: &Command) -> Result<(), JobError> {
    let invalid = |code: &'static str, message: &'static str| JobError { code, message };
    match cmd {
        Command::NestAndDxf { parts, sheet, .. } => validate_parts_and_sheet(parts, sheet),
        Command::GenerateCam {
            parts,
            sheet,
            tools,
            ops_25d,
            v_carve,
            chamfer,
            surface_3d,
            machine,
            ..
        } => {
            validate_parts_and_sheet(parts, sheet)?;
            if !matches!(
                machine.to_ascii_lowercase().as_str(),
                "grbl" | "mach3" | "linuxcnc"
            ) {
                return Err(invalid(
                    "invalid_parameter",
                    "Kontroler CNC tidak didukung.",
                ));
            }
            if !ops_25d.safe_z_mm.is_finite()
                || ops_25d.safe_z_mm <= 0.5
                || ops_25d.safe_z_mm > 1000.0
            {
                return Err(invalid(
                    "invalid_parameter",
                    "Tinggi angkat aman Z harus antara 0.5 dan 1000 mm.",
                ));
            }
            if !ops_25d.overcut_mm.is_finite()
                || ops_25d.overcut_mm < 0.0
                || ops_25d.overcut_mm > 10.0
            {
                return Err(invalid(
                    "invalid_parameter",
                    "Overcut harus antara 0 dan 10 mm.",
                ));
            }
            if ops_25d.tab_count > 200 {
                return Err(invalid(
                    "invalid_parameter",
                    "Jumlah jembatan penahan terlalu banyak.",
                ));
            }
            let mut ids = std::collections::HashSet::new();
            let mut numbers = std::collections::HashSet::new();
            for tool in tools {
                if tool.number == 0 || !ids.insert(&tool.id) || !numbers.insert(tool.number) {
                    return Err(invalid(
                        "invalid_parameter",
                        "ID dan nomor mata pisau harus unik dan nomor harus lebih dari nol.",
                    ));
                }
                if !tool.diameter_mm.is_finite()
                    || tool.diameter_mm <= 0.0
                    || tool.diameter_mm > 500.0
                    || tool.flutes == 0
                    || !tool.v_angle_deg.is_finite()
                    || !tool.stepover_pct.is_finite()
                    || !tool.tip_radius_mm.is_finite()
                    || !tool.shank_diameter_mm.is_finite()
                    || tool.shank_diameter_mm <= 0.0
                    || !tool.flute_length_mm.is_finite()
                    || tool.flute_length_mm <= 0.0
                {
                    return Err(invalid(
                        "invalid_parameter",
                        "Spesifikasi mata pisau tidak valid.",
                    ));
                }
                if tool.spindle_rpm == 0 || tool.spindle_rpm > 60000 {
                    return Err(invalid("invalid_parameter", "Putaran spindle tidak valid."));
                }
                let depth_limit = (1.5 * tool.diameter_mm).min(tool.flute_length_mm);
                if tool.pass_depth_mm <= 0.0
                    || tool.pass_depth_mm > depth_limit
                    || !tool.pass_depth_mm.is_finite()
                    || !tool.feed_rate_mm_min.is_finite()
                    || !(1.0..=model::MAX_CUT_FEED_MM_MIN).contains(&tool.feed_rate_mm_min)
                    || !tool.plunge_rate_mm_min.is_finite()
                    || !(1.0..=model::MAX_PLUNGE_FEED_MM_MIN.min(tool.feed_rate_mm_min))
                        .contains(&tool.plunge_rate_mm_min)
                {
                    return Err(invalid(
                        "unsafe_tool_cut_parameters",
                        "Setelan kedalaman per lapis, kecepatan makan, atau kecepatan turun mata pisau melewati batas.",
                    ));
                }
            }
            if let Some(cfg) = v_carve {
                if cfg.enabled && (!cfg.flat_depth_mm.is_finite() || cfg.flat_depth_mm < 0.0) {
                    return Err(invalid(
                        "invalid_parameter",
                        "Kedalaman V-carve tidak valid.",
                    ));
                }
            }
            if let Some(cfg) = chamfer {
                if cfg.enabled && (!cfg.width_mm.is_finite() || cfg.width_mm <= 0.0) {
                    return Err(invalid("invalid_parameter", "Lebar chamfer tidak valid."));
                }
            }
            if let Some(cfg) = surface_3d {
                if cfg.enabled
                    && (!cfg.stock_to_leave_mm.is_finite()
                        || cfg.stock_to_leave_mm < 0.0
                        || !cfg.finishing_stepover_pct.is_finite())
                {
                    return Err(invalid(
                        "invalid_parameter",
                        "Parameter permukaan 3D tidak valid.",
                    ));
                }
            }
            Ok(())
        }
        _ => Ok(()),
    }
}

fn generate_cam(request_cmd: &Command) -> Result<GenerateCamResult, JobError> {
    validate_generate_command(request_cmd)?;
    let Command::GenerateCam {
        parts,
        sheet,
        corner_relief,
        tools,
        material,
        ops_25d,
        v_carve,
        chamfer,
        double_sided,
        surface_3d,
        machine,
        project_name,
    } = request_cmd
    else {
        return Err(JobError {
            code: "invalid_command",
            message: "Perintah tidak valid.",
        });
    };

    let tool_list = if tools.is_empty() {
        default_tools()
    } else {
        tools.clone()
    };
    let enabled_tools = [
        Some(ops_25d.profile_tool_id.as_str()),
        v_carve
            .as_ref()
            .filter(|c| c.enabled)
            .map(|c| c.tool_id.as_str()),
        chamfer
            .as_ref()
            .filter(|c| c.enabled)
            .map(|c| c.tool_id.as_str()),
        surface_3d
            .as_ref()
            .filter(|c| c.enabled)
            .map(|c| c.roughing_tool_id.as_str()),
        surface_3d
            .as_ref()
            .filter(|c| c.enabled)
            .map(|c| c.finishing_tool_id.as_str()),
    ];
    if enabled_tools
        .into_iter()
        .flatten()
        .any(|id| !tool_list.iter().any(|t| t.id == id))
    {
        return Err(JobError {
            code: "invalid_tool_id",
            message: "Pilih mata pisau yang tersedia untuk setiap operasi CNC.",
        });
    }

    let mut cam_sheet = sheet.clone();
    let profile_tool = effective_tool(&tool_list, &ops_25d.profile_tool_id, material);
    let diameter = profile_tool.diameter_mm;
    if ops_25d.profile_cut_side == "outside" {
        // Two external offsets consume one diameter between part outlines.
        // Keep a full cutter diameter plus clearance between their tool centres.
        cam_sheet.gap_mm = cam_sheet.gap_mm.max(2.0 * diameter + 0.502);
        cam_sheet.border_margin_mm = cam_sheet.border_margin_mm.max(diameter + 0.002);
    } else if ops_25d.profile_cut_side == "on" {
        cam_sheet.gap_mm = cam_sheet.gap_mm.max(diameter + 0.502);
        cam_sheet.border_margin_mm = cam_sheet.border_margin_mm.max(diameter * 0.5 + 0.002);
    }
    let (sheets, unplaced, _) = nest_parts(parts, &cam_sheet, corner_relief)?;
    let dxf_content = build_dxf(&sheets);
    let mut safety_checks: Vec<SafetyCheck> = Vec::new();
    let mut all_passes = Vec::new();
    let mut reg_pins = Vec::new();
    let ds_enabled = double_sided.as_ref().is_some_and(|d| d.enabled);

    for sh in &sheets {
        let mut sheet_top_passes = Vec::new();
        if let Some(ds_cfg) = double_sided.as_ref().filter(|d| d.enabled) {
            match build_registration_pins(sh, ds_cfg, &tool_list, material, ops_25d.safe_z_mm) {
                Ok((pins, top_pin_pass)) => {
                    if sh.sheet_index == 0 {
                        reg_pins = pins;
                    }
                    // Pins sit on the mirror axis, so the same holes register
                    // both sides. Never drill them again in the bottom G-code.
                    sheet_top_passes.push(top_pin_pass);
                }
                Err(check) => safety_checks.push(check),
            }

            // Top 2.5D
            sheet_top_passes.extend(generate_25d_for_sheet(
                sh,
                "top",
                &tool_list,
                material,
                ops_25d,
                false,
                &mut safety_checks,
            ));
            if let Some(vc) = v_carve {
                sheet_top_passes.extend(generate_vcarve_for_sheet(
                    sh,
                    "top",
                    &tool_list,
                    material,
                    vc,
                    ops_25d.safe_z_mm,
                ));
            }
            if let Some(ch) = chamfer {
                sheet_top_passes.extend(generate_chamfer_for_sheet(
                    sh,
                    "top",
                    &tool_list,
                    material,
                    ch,
                    ops_25d.safe_z_mm,
                ));
            }
            if let Some(s3) = surface_3d {
                sheet_top_passes.extend(generate_3d_surface_passes(
                    sh,
                    "top",
                    &tool_list,
                    material,
                    s3,
                    ops_25d.safe_z_mm,
                ));
            }
            all_passes.extend(sheet_top_passes);

            // Bottom mirrored passes
            let mirrored = mirror_sheet_for_bottom(sh, &ds_cfg.flip_axis);
            let mut sheet_bot_passes = Vec::new();
            sheet_bot_passes.extend(generate_25d_for_sheet(
                &mirrored,
                "bottom",
                &tool_list,
                material,
                ops_25d,
                true,
                &mut safety_checks,
            ));
            if let Some(vc) = v_carve {
                sheet_bot_passes.extend(generate_vcarve_for_sheet(
                    &mirrored,
                    "bottom",
                    &tool_list,
                    material,
                    vc,
                    ops_25d.safe_z_mm,
                ));
            }
            if let Some(ch) = chamfer {
                sheet_bot_passes.extend(generate_chamfer_for_sheet(
                    &mirrored,
                    "bottom",
                    &tool_list,
                    material,
                    ch,
                    ops_25d.safe_z_mm,
                ));
            }
            if let Some(s3) = surface_3d {
                sheet_bot_passes.extend(generate_3d_surface_passes(
                    &mirrored,
                    "bottom",
                    &tool_list,
                    material,
                    s3,
                    ops_25d.safe_z_mm,
                ));
            }
            all_passes.extend(sheet_bot_passes);
        } else {
            sheet_top_passes.extend(generate_25d_for_sheet(
                sh,
                "top",
                &tool_list,
                material,
                ops_25d,
                true,
                &mut safety_checks,
            ));
            if let Some(vc) = v_carve {
                sheet_top_passes.extend(generate_vcarve_for_sheet(
                    sh,
                    "top",
                    &tool_list,
                    material,
                    vc,
                    ops_25d.safe_z_mm,
                ));
            }
            if let Some(ch) = chamfer {
                sheet_top_passes.extend(generate_chamfer_for_sheet(
                    sh,
                    "top",
                    &tool_list,
                    material,
                    ch,
                    ops_25d.safe_z_mm,
                ));
            }
            if let Some(s3) = surface_3d {
                sheet_top_passes.extend(generate_3d_surface_passes(
                    sh,
                    "top",
                    &tool_list,
                    material,
                    s3,
                    ops_25d.safe_z_mm,
                ));
            }
            all_passes.extend(sheet_top_passes);
        }
    }

    safety_checks.extend(prepare_toolpaths(
        &mut all_passes,
        &tool_list,
        material,
        ops_25d.safe_z_mm,
    ));
    if !unplaced.is_empty() {
        safety_checks.push(SafetyCheck {
            level: "error".to_string(),
            code: "parts_exceed_sheet".to_string(),
            message: format!(
                "{} papan tidak muat di ukuran lembaran saat ini: {}",
                unplaced.len(),
                unplaced.join(", ")
            ),
        });
    }

    let mut cut_len = 0.0;
    let mut rapid_len = 0.0;
    let mut est_min = 0.0;
    let mut min_z = 0.0f64;

    for pass in &all_passes {
        for seg in &pass.segments {
            let d = dist3(seg.from, seg.to);
            min_z = min_z.min(seg.from[2]).min(seg.to[2]);
            if seg.move_kind == "rapid" {
                rapid_len += d;
                est_min += d / 3000.0;
            } else {
                cut_len += d;
                est_min += d / seg.feed_mm_min.max(50.0);
            }
        }
    }

    let total_parts: usize = sheets.iter().map(|s| s.pieces.len()).sum();
    let summary = CamSummary {
        total_sheets: sheets.len(),
        total_parts,
        total_operations: all_passes.len(),
        total_segments: all_passes.iter().map(|p| p.segments.len()).sum(),
        cut_length_mm: (cut_len * 10.0).round() / 10.0,
        rapid_length_mm: (rapid_len * 10.0).round() / 10.0,
        estimated_minutes: (est_min * 10.0).round() / 10.0,
        min_z_mm: (min_z * 100.0).round() / 100.0,
    };

    let mut sim_reports = Vec::new();
    let sides: &[_] = if ds_enabled {
        &["top", "bottom"]
    } else {
        &["top"]
    };
    for sheet in &sheets {
        for &side in sides {
            let report = sim_engine::simulate_sheet(
                sheet,
                side,
                &all_passes,
                &tool_list,
                ops_25d.overcut_mm,
            );
            for collision in &report.collisions {
                safety_checks.push(SafetyCheck {
                    level: collision.severity.clone(),
                    code: format!("sim_{}", collision.kind),
                    message: format!(
                        "Lembar {} sisi {}: {} pada {} (segmen {}) di X{:.1} Y{:.1} Z{:.1}",
                        collision.sheet_index + 1,
                        collision.side,
                        collision.message,
                        collision.pass_id,
                        collision.seg_index,
                        collision.position_mm[0],
                        collision.position_mm[1],
                        collision.position_mm[2]
                    ),
                });
            }
            sim_reports.push(report);
        }
    }
    let simulation = sim_reports.first().map_or_else(
        || SimulationGrid {
            sheet_index: 0,
            width_mm: sheet.width_mm,
            length_mm: sheet.length_mm,
            thickness_mm: 18.0,
            grid_w: 1,
            grid_h: 1,
            depths_mm: vec![0.0],
            min_z_mm: 0.0,
            removed_volume_pct: 0.0,
            through_cut_detected: false,
        },
        |report| report.grid.clone(),
    );

    safety_checks.sort_by_key(|c| match c.level.as_str() {
        "error" => 0,
        "warning" => 1,
        _ => 2,
    });
    let mut seen_safety = std::collections::HashSet::new();
    safety_checks
        .retain(|c| seen_safety.insert((c.level.clone(), c.code.clone(), c.message.clone())));
    safety_checks.truncate(240);

    // A safety error means the job must not leave a machinable .nc file. Keep
    // the toolpaths and diagnostics for the UI, but withhold every G-code output.
    let proj = project_name.as_deref().unwrap_or("sket_cnc");
    let gcode_files = if safety_checks.iter().any(|c| c.level == "error") {
        Vec::new()
    } else {
        generate_gcode_outputs(
            &machine.to_ascii_lowercase(),
            proj,
            &all_passes,
            &summary,
            ds_enabled,
            ops_25d.safe_z_mm,
        )
    };

    Ok(GenerateCamResult {
        sheets,
        unplaced,
        toolpaths: all_passes,
        safety_checks,
        summary,
        simulation,
        registration_pins: reg_pins,
        gcode_files,
        dxf_content,
        sim_reports,
    })
}

fn solve(request: &Request) -> Outcome {
    if request.schema_version != SCHEMA_VERSION {
        return Outcome::Failed {
            error: JobError {
                code: "unsupported_schema",
                message: "Versi protokol backend tidak cocok.",
            },
        };
    }

    match &request.command {
        Command::MeasureBounds { points_mm } => match measure_bounds(points_mm) {
            Ok(result) => Outcome::Succeeded {
                result: ResponsePayload::Bounds(result),
            },
            Err(error) => Outcome::Failed { error },
        },
        Command::DefaultToolLibrary => Outcome::Succeeded {
            result: ResponsePayload::ToolLibrary(default_library_result()),
        },
        Command::NestAndDxf {
            parts,
            sheet,
            corner_relief,
        } => match run_nest_and_dxf(parts, sheet, corner_relief) {
            Ok(result) => Outcome::Succeeded {
                result: ResponsePayload::NestAndDxf(result),
            },
            Err(error) => Outcome::Failed { error },
        },
        cmd @ Command::GenerateCam { .. } => match generate_cam(cmd) {
            Ok(result) => Outcome::Succeeded {
                result: ResponsePayload::GenerateCam(result),
            },
            Err(error) => Outcome::Failed { error },
        },
    }
}

fn run(input: &Path, output: &Path) -> Result<(), Box<dyn Error>> {
    #[derive(serde::Deserialize)]
    struct RequestHeader {
        schema_version: Option<u32>,
        #[serde(default)]
        job_id: String,
    }

    let mut bytes = Vec::new();
    File::open(input)?
        .take(MAX_MESSAGE_BYTES as u64 + 1)
        .read_to_end(&mut bytes)?;
    if bytes.len() > MAX_MESSAGE_BYTES {
        return Err(
            io::Error::new(io::ErrorKind::InvalidData, "request exceeds byte limit").into(),
        );
    }

    let header: RequestHeader = serde_json::from_slice(&bytes)?;
    if header.schema_version != Some(SCHEMA_VERSION) {
        return write_response(
            output,
            &Response {
                schema_version: SCHEMA_VERSION,
                job_id: &header.job_id,
                outcome: Outcome::Failed {
                    error: JobError {
                        code: "unsupported_schema",
                        message: "Versi protokol backend tidak cocok.",
                    },
                },
            },
        );
    }
    let request: Request = serde_json::from_slice(&bytes)?;
    if request.job_id.len() != 32 || !request.job_id.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(io::Error::new(io::ErrorKind::InvalidData, "invalid job id").into());
    }

    write_response(
        output,
        &Response {
            schema_version: SCHEMA_VERSION,
            job_id: &request.job_id,
            outcome: solve(&request),
        },
    )
}

fn write_response(output: &Path, response: &Response<'_>) -> Result<(), Box<dyn Error>> {
    let mut tmp_os = output.as_os_str().to_os_string();
    tmp_os.push(".tmp");
    let tmp = PathBuf::from(tmp_os);
    let mut file = OpenOptions::new().write(true).create_new(true).open(&tmp)?;
    let result = (|| -> Result<(), Box<dyn Error>> {
        serde_json::to_writer(&mut file, response)?;
        file.write_all(b"\n")?;
        file.sync_all()?;
        drop(file);
        std::fs::rename(&tmp, output)?;
        Ok(())
    })();
    if result.is_err() {
        let _ = std::fs::remove_file(&tmp);
    }
    result
}

fn main() -> ExitCode {
    let mut arguments = std::env::args_os().skip(1);
    let (Some(input), Some(output), None) = (arguments.next(), arguments.next(), arguments.next())
    else {
        eprintln!("Usage: sketchup_plugin_backend <request.json> <response.json>");
        return ExitCode::FAILURE;
    };

    match run(Path::new(&input), Path::new(&output)) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("{error}");
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::geom2d::fit_circle;
    use crate::model::{
        ChamferConfig, CornerReliefConfig, DoubleSidedConfig, DrillFeature, Ops25dConfig, PartSpec,
        PocketFeature, SheetConfig, Surface3dConfig, VCarveConfig,
    };
    use crate::phase1_prep::apply_corner_reliefs;

    fn sample_panel_part() -> PartSpec {
        PartSpec {
            id: "panel_1".to_string(),
            name: "Daun Meja".to_string(),
            qty: 2,
            thickness_mm: 18.0,
            grain: "x".to_string(),
            side: "top".to_string(),
            outline: vec![[0.0, 0.0], [600.0, 0.0], [600.0, 400.0], [0.0, 400.0]],
            through_holes: vec![],
            pockets: vec![PocketFeature {
                points: vec![[50.0, 50.0], [150.0, 50.0], [150.0, 120.0], [50.0, 120.0]],
                depth_mm: 8.0,
                side: "top".to_string(),
                kind: "dado".to_string(),
            }],
            drills: vec![DrillFeature {
                center: [300.0, 200.0],
                diameter_mm: 8.0,
                depth_mm: 12.0,
                side: "top".to_string(),
            }],
            v_carve_contours: vec![vec![
                [220.0, 220.0],
                [320.0, 220.0],
                [320.0, 280.0],
                [220.0, 280.0],
            ]],
            surface_triangles: vec![],
        }
    }

    #[test]
    fn measures_bounds_and_rejects_invalid() {
        let res = measure_bounds(&[[0.0, 0.0, 0.0], [100.0, 50.0, 18.0]]).unwrap();
        assert_eq!(res.size_mm, [100.0, 50.0, 18.0]);
        assert_eq!(measure_bounds(&[]).unwrap_err().code, "invalid_point_count");
    }

    #[test]
    fn detects_true_circle_from_polygon() {
        let circle_pts: Vec<[f64; 2]> = (0..24)
            .map(|i| {
                let a = std::f64::consts::TAU * (i as f64) / 24.0;
                [50.0 + 15.0 * a.cos(), 50.0 + 15.0 * a.sin()]
            })
            .collect();
        let fit = fit_circle(&circle_pts).expect("should fit 24-vertex circle");
        assert!((fit.center[0] - 50.0).abs() < 0.05);
        assert!((fit.radius_mm - 15.0).abs() < 0.05);

        let rect = vec![[0.0, 0.0], [10.0, 0.0], [10.0, 10.0], [0.0, 10.0]];
        assert!(fit_circle(&rect).is_none());
    }

    #[test]
    fn applies_dogbone_and_tbone_corner_reliefs() {
        let pocket = vec![[0.0, 0.0], [80.0, 0.0], [80.0, 40.0], [0.0, 40.0]];
        let (dog, cnt1) = apply_corner_reliefs(&pocket, "dogbone", 6.0, true);
        let (tbone, cnt2) = apply_corner_reliefs(&pocket, "t_bone", 6.0, true);
        assert_eq!(cnt1, 4);
        assert_eq!(cnt2, 4);
        assert!(dog.len() > pocket.len());
        assert!(tbone.len() > pocket.len());
    }

    #[test]
    fn phase1_nests_multiple_sheets_respecting_grain_and_generates_dxf() {
        let mut p = sample_panel_part();
        p.qty = 6;
        let sheet = SheetConfig {
            width_mm: 1220.0,
            length_mm: 1000.0,
            gap_mm: 8.0,
            border_margin_mm: 10.0,
        };
        let res = run_nest_and_dxf(&[p], &sheet, &CornerReliefConfig::default()).unwrap();
        assert!(res.sheets.len() >= 2);
        assert!(res.unplaced.is_empty());
        assert!(res.dxf_content.contains("AC1015"));
        assert!(res.dxf_content.contains("CUT_OUTSIDE_Z18"));
        assert!(res.dxf_content.contains("POCKET_Z8"));
        assert!(res.dxf_content.contains("DRILL_D8_Z12"));
    }

    #[test]
    fn phase1_reports_oversized_parts_as_unplaced() {
        let mut big = sample_panel_part();
        big.qty = 1;
        big.outline = vec![[0.0, 0.0], [2000.0, 0.0], [2000.0, 400.0], [0.0, 400.0]];
        let res = run_nest_and_dxf(
            &[big],
            &SheetConfig::default(),
            &CornerReliefConfig::default(),
        )
        .unwrap();
        assert_eq!(res.unplaced.len(), 1);
    }

    #[test]
    fn validation_rejects_zero_flutes_and_qty_overflow() {
        let mut p = sample_panel_part();
        p.qty = 501;
        let mut tools = default_tools();
        tools[0].flutes = 0;
        let cmd = Command::GenerateCam {
            parts: vec![p],
            sheet: SheetConfig::default(),
            corner_relief: CornerReliefConfig::default(),
            tools,
            material: "softwood".to_string(),
            ops_25d: Ops25dConfig::default(),
            v_carve: None,
            chamfer: None,
            double_sided: None,
            surface_3d: None,
            machine: "grbl".to_string(),
            project_name: None,
        };
        assert_eq!(
            validate_generate_command(&cmd).unwrap_err().code,
            "invalid_parameter"
        );
    }

    #[test]
    fn nest_and_dxf_uses_the_shared_validator() {
        let mut p = sample_panel_part();
        p.qty = 501;
        assert!(
            run_nest_and_dxf(
                &[p],
                &SheetConfig::default(),
                &CornerReliefConfig::default()
            )
            .is_err()
        );
    }

    #[test]
    fn cam_summary_reports_total_segments() {
        let mut p = sample_panel_part();
        p.qty = 1;
        let cmd = Command::GenerateCam {
            parts: vec![p],
            sheet: SheetConfig::default(),
            corner_relief: CornerReliefConfig::default(),
            tools: default_tools(),
            material: "softwood".to_string(),
            ops_25d: Ops25dConfig::default(),
            v_carve: None,
            chamfer: None,
            double_sided: None,
            surface_3d: None,
            machine: "grbl".to_string(),
            project_name: None,
        };
        let res = generate_cam(&cmd).unwrap();
        assert!(res.summary.total_segments > 0);
    }

    #[test]
    fn phase2_generates_ordered_25d_toolpaths_tabs_ramps_and_safety() {
        let mut p = sample_panel_part();
        p.qty = 1;
        let cmd = Command::GenerateCam {
            parts: vec![p],
            sheet: SheetConfig::default(),
            corner_relief: CornerReliefConfig {
                mode: "dogbone".to_string(),
                tool_diameter_mm: 6.0,
            },
            tools: default_tools(),
            material: "hardwood".to_string(),
            ops_25d: Ops25dConfig::default(),
            v_carve: None,
            chamfer: None,
            double_sided: None,
            surface_3d: None,
            machine: "grbl".to_string(),
            project_name: Some("Meja Uji".to_string()),
        };
        let res = generate_cam(&cmd).unwrap();
        let ops: Vec<&str> = res.toolpaths.iter().map(|t| t.operation.as_str()).collect();
        assert_eq!(ops, vec!["drill", "pocket", "profile_outside"]);
        let has_tab = res
            .toolpaths
            .last()
            .unwrap()
            .segments
            .iter()
            .any(|s| s.move_kind == "tab");
        let has_ramp = res
            .toolpaths
            .last()
            .unwrap()
            .segments
            .iter()
            .any(|s| s.move_kind == "ramp");
        assert!(has_tab);
        assert!(has_ramp);
        assert!(res.simulation.through_cut_detected);
        assert!(res.gcode_files[0].content.contains("G21"));
        assert!(res.gcode_files[0].content.contains("M3 S"));
    }

    #[test]
    fn phase2_warns_when_tabs_disabled() {
        let mut p = sample_panel_part();
        p.qty = 1;
        let mut ops = Ops25dConfig::default();
        ops.tab_count = 0;
        let cmd = Command::GenerateCam {
            parts: vec![p],
            sheet: SheetConfig::default(),
            corner_relief: CornerReliefConfig::default(),
            tools: default_tools(),
            material: "softwood".to_string(),
            ops_25d: ops,
            v_carve: None,
            chamfer: None,
            double_sided: None,
            surface_3d: None,
            machine: "mach3".to_string(),
            project_name: None,
        };
        let res = generate_cam(&cmd).unwrap();
        assert!(res.safety_checks.iter().any(|c| c.code == "no_tabs"));
        assert!(res.gcode_files[0].content.contains("T2 M6"));
        assert!(res.gcode_files[0].content.contains("M30"));
    }

    #[test]
    fn phase3_generates_vcarve_chamfer_and_double_sided_pins() {
        let mut p = sample_panel_part();
        p.qty = 1;
        p.drills.push(DrillFeature {
            center: [120.0, 260.0],
            diameter_mm: 5.0,
            depth_mm: 8.0,
            side: "bottom".to_string(),
        });
        let cmd = Command::GenerateCam {
            parts: vec![p],
            sheet: SheetConfig::default(),
            corner_relief: CornerReliefConfig::default(),
            tools: default_tools(),
            material: "mdf".to_string(),
            ops_25d: Ops25dConfig::default(),
            v_carve: Some(VCarveConfig {
                enabled: true,
                tool_id: "vbit_90_12".to_string(),
                flat_depth_mm: 4.0,
            }),
            chamfer: Some(ChamferConfig {
                enabled: true,
                tool_id: "vbit_90_12".to_string(),
                width_mm: 2.0,
            }),
            double_sided: Some(DoubleSidedConfig {
                enabled: true,
                flip_axis: "x".to_string(),
                pin_diameter_mm: 6.0,
                pin_depth_mm: 10.0,
            }),
            surface_3d: None,
            machine: "linuxcnc".to_string(),
            project_name: Some("Ukiran Dua Sisi".to_string()),
        };
        let res = generate_cam(&cmd).unwrap();
        assert_eq!(res.registration_pins.len(), 3);
        assert!(res.toolpaths.iter().any(|t| t.operation == "v_carve"));
        assert!(res.toolpaths.iter().any(|t| t.operation == "chamfer"));
        assert_eq!(res.gcode_files.len(), 2);
        assert!(res.gcode_files[0].content.contains("G64 P0.05"));
        assert_eq!(res.gcode_files[1].side, "bottom");
    }

    #[test]
    fn phase4_generates_3d_roughing_finishing_and_stock_simulation() {
        let mut p = sample_panel_part();
        p.qty = 1;
        p.outline = vec![[0.0, 0.0], [80.0, 0.0], [80.0, 80.0], [0.0, 80.0]];
        // Sloped 3D dome-like triangle pair (Z from 0 down to -10)
        p.surface_triangles = vec![
            [[0.0, 0.0, 0.0], [80.0, 0.0, -8.0], [80.0, 80.0, -10.0]],
            [[0.0, 0.0, 0.0], [80.0, 80.0, -10.0], [0.0, 80.0, -4.0]],
        ];
        let cmd = Command::GenerateCam {
            parts: vec![p],
            sheet: SheetConfig {
                width_mm: 200.0,
                length_mm: 200.0,
                gap_mm: 8.0,
                border_margin_mm: 10.0,
            },
            corner_relief: CornerReliefConfig::default(),
            tools: default_tools(),
            material: "softwood".to_string(),
            ops_25d: Ops25dConfig::default(),
            v_carve: None,
            chamfer: None,
            double_sided: None,
            surface_3d: Some(Surface3dConfig {
                enabled: true,
                roughing_tool_id: "endmill_6".to_string(),
                finishing_tool_id: "ball_6".to_string(),
                stock_to_leave_mm: 0.8,
                finishing_stepover_pct: 20.0,
                raster_angle_deg: 0.0,
            }),
            machine: "grbl".to_string(),
            project_name: Some("Relief 3D".to_string()),
        };
        let res = generate_cam(&cmd).unwrap();
        assert!(
            res.toolpaths
                .iter()
                .any(|t| t.operation == "surface_3d_roughing")
        );
        assert!(
            res.toolpaths
                .iter()
                .any(|t| t.operation == "surface_3d_finishing")
        );
        assert!(res.simulation.removed_volume_pct > 0.0);
        assert!(res.summary.estimated_minutes > 0.0);
    }

    #[test]
    fn rejects_unsupported_schema_and_unknown_fields() {
        let request = Request {
            schema_version: 2,
            job_id: "0".repeat(32),
            command: Command::MeasureBounds {
                points_mm: vec![[0.0; 3]],
            },
        };
        assert!(matches!(
            solve(&request),
            Outcome::Failed {
                error: JobError {
                    code: "unsupported_schema",
                    ..
                }
            }
        ));
        assert!(
            serde_json::from_str::<Command>(
                r#"{"operation":"measure_bounds","points_mm":[[1,2]],"other":true}"#
            )
            .is_err()
        );
    }

    #[test]
    fn phase2_supports_raster_pocket_and_helical_drill() {
        let mut p = sample_panel_part();
        p.qty = 1;
        p.drills = vec![DrillFeature {
            center: [300.0, 200.0],
            diameter_mm: 20.0,
            depth_mm: 10.0,
            side: "top".to_string(),
        }];
        let mut ops = Ops25dConfig::default();
        ops.pocket_strategy = "raster".to_string();
        ops.drill_mode = "helical".to_string();
        let cmd = Command::GenerateCam {
            parts: vec![p],
            sheet: SheetConfig::default(),
            corner_relief: CornerReliefConfig::default(),
            tools: default_tools(),
            material: "softwood".to_string(),
            ops_25d: ops,
            v_carve: None,
            chamfer: None,
            double_sided: None,
            surface_3d: None,
            machine: "grbl".to_string(),
            project_name: None,
        };
        let res = generate_cam(&cmd).unwrap();
        let drill_pass = res
            .toolpaths
            .iter()
            .find(|t| t.operation == "drill")
            .unwrap();
        assert!(drill_pass.segments.len() > 20);
        let pocket_pass = res
            .toolpaths
            .iter()
            .find(|t| t.operation == "pocket")
            .unwrap();
        assert!(pocket_pass.segments.len() > 10);
    }

    #[test]
    fn phase2_flags_hole_smaller_than_bit() {
        let mut p = sample_panel_part();
        p.qty = 1;
        let tiny_circle: Vec<[f64; 2]> = (0..16)
            .map(|i| {
                let a = std::f64::consts::TAU * (i as f64) / 16.0;
                [100.0 + 1.5 * a.cos(), 100.0 + 1.5 * a.sin()]
            })
            .collect();
        p.through_holes = vec![tiny_circle];
        let cmd = Command::GenerateCam {
            parts: vec![p],
            sheet: SheetConfig::default(),
            corner_relief: CornerReliefConfig::default(),
            tools: default_tools(),
            material: "softwood".to_string(),
            ops_25d: Ops25dConfig::default(),
            v_carve: None,
            chamfer: None,
            double_sided: None,
            surface_3d: None,
            machine: "grbl".to_string(),
            project_name: None,
        };
        let res = generate_cam(&cmd).unwrap();
        assert!(
            res.safety_checks
                .iter()
                .any(|c| c.code == "hole_smaller_than_bit")
        );
    }

    fn cam_cmd(part: PartSpec, ops: Ops25dConfig) -> Command {
        Command::GenerateCam {
            parts: vec![part],
            sheet: SheetConfig::default(),
            corner_relief: CornerReliefConfig::default(),
            tools: default_tools(),
            material: "softwood".to_string(),
            ops_25d: ops,
            v_carve: None,
            chamfer: None,
            double_sided: None,
            surface_3d: None,
            machine: "grbl".to_string(),
            project_name: None,
        }
    }

    #[test]
    fn error_safety_checks_block_all_gcode_outputs() {
        // Part does not fit the sheet.
        let mut big = sample_panel_part();
        big.qty = 1;
        big.outline = vec![[0.0, 0.0], [2000.0, 0.0], [2000.0, 400.0], [0.0, 400.0]];
        let res = generate_cam(&cam_cmd(big, Ops25dConfig::default())).unwrap();
        assert!(
            res.safety_checks
                .iter()
                .any(|c| c.level == "error" && c.code == "parts_exceed_sheet")
        );
        assert!(
            res.gcode_files.is_empty(),
            "oversized part must not export .nc"
        );

        // Hole smaller than the cutting tool.
        let mut tiny_part = sample_panel_part();
        tiny_part.qty = 1;
        let tiny_circle: Vec<[f64; 2]> = (0..16)
            .map(|i| {
                let a = std::f64::consts::TAU * (i as f64) / 16.0;
                [100.0 + 1.5 * a.cos(), 100.0 + 1.5 * a.sin()]
            })
            .collect();
        tiny_part.through_holes = vec![tiny_circle];
        let res = generate_cam(&cam_cmd(tiny_part, Ops25dConfig::default())).unwrap();
        assert!(
            res.safety_checks
                .iter()
                .any(|c| c.level == "error" && c.code == "hole_smaller_than_bit")
        );
        assert!(
            res.gcode_files.is_empty(),
            "undersized hole must not export .nc"
        );

        // Simulation error: overcut drives the cutter into the spoilboard.
        let mut part = sample_panel_part();
        part.qty = 1;
        let mut ops = Ops25dConfig::default();
        ops.overcut_mm = 8.0;
        let res = generate_cam(&cam_cmd(part, ops)).unwrap();
        assert!(
            res.safety_checks
                .iter()
                .any(|c| c.level == "error" && c.code.starts_with("sim_")),
            "expected a simulation error, got {:?}",
            res.safety_checks
        );
        assert!(
            res.gcode_files.is_empty(),
            "sim collision must not export .nc"
        );
    }

    #[test]
    fn returns_default_tool_library() {
        let lib = default_library_result();
        assert_eq!(lib.tools.len(), 17);
        assert_eq!(lib.materials.len(), 5);
    }

    #[test]
    fn rejects_unsafe_generate_inputs() {
        let mut ops = Ops25dConfig::default();
        ops.safe_z_mm = -5.0;
        let cmd = Command::GenerateCam {
            parts: vec![sample_panel_part()],
            sheet: SheetConfig::default(),
            corner_relief: CornerReliefConfig::default(),
            tools: default_tools(),
            material: "hardwood".to_string(),
            ops_25d: ops,
            v_carve: None,
            chamfer: None,
            double_sided: None,
            surface_3d: None,
            machine: "grbl".to_string(),
            project_name: None,
        };
        assert_eq!(generate_cam(&cmd).unwrap_err().code, "invalid_parameter");
    }

    #[test]
    fn nesting_reserves_gap_on_all_four_sides() {
        let mk = |name: &str, w: f64, h: f64| PartSpec {
            id: name.to_string(),
            name: name.to_string(),
            qty: 1,
            thickness_mm: 18.0,
            grain: "x".to_string(),
            side: "top".to_string(),
            outline: vec![[0.0, 0.0], [w, 0.0], [w, h], [0.0, h]],
            through_holes: vec![],
            pockets: vec![],
            drills: vec![],
            v_carve_contours: vec![],
            surface_triangles: vec![],
        };
        let gap = 10.0;
        let res = run_nest_and_dxf(
            &[
                mk("A", 500.0, 400.0),
                mk("B", 400.0, 490.0),
                mk("C", 510.0, 100.0),
            ],
            &SheetConfig {
                width_mm: 1000.0,
                length_mm: 1000.0,
                gap_mm: gap,
                border_margin_mm: 0.0,
            },
            &CornerReliefConfig::default(),
        )
        .unwrap();
        let pieces: Vec<_> = res.sheets.iter().flat_map(|s| s.pieces.iter()).collect();
        for (i, a) in pieces.iter().enumerate() {
            for b in pieces.iter().skip(i + 1) {
                let sep_x = if a.x_mm + a.width_mm <= b.x_mm {
                    b.x_mm - (a.x_mm + a.width_mm)
                } else if b.x_mm + b.width_mm <= a.x_mm {
                    a.x_mm - (b.x_mm + b.width_mm)
                } else {
                    -1.0
                };
                let sep_y = if a.y_mm + a.height_mm <= b.y_mm {
                    b.y_mm - (a.y_mm + a.height_mm)
                } else if b.y_mm + b.height_mm <= a.y_mm {
                    a.y_mm - (b.y_mm + b.height_mm)
                } else {
                    -1.0
                };
                assert!(
                    sep_x >= gap - 1e-4 || sep_y >= gap - 1e-4,
                    "{} and {} collide: sep_x={sep_x} sep_y={sep_y}",
                    a.name,
                    b.name
                );
            }
        }
    }
}
