#![cfg_attr(target_os = "windows", windows_subsystem = "windows")]

mod geom2d;
mod model;
mod phase1_prep;
mod phase2_cam25d;
mod phase3_advanced;
mod phase4_surface3d;
mod post_processor;
mod sim_engine;
mod validation;

use validation::{validate_generate_command, validate_parts_and_sheet};

use geom2d::dist3;
use model::{
    Bounds, CamSummary, Command, GenerateCamResult, JobError, MAX_MESSAGE_BYTES, MAX_POINTS,
    Outcome, Request, Response, ResponsePayload, SCHEMA_VERSION, SafetyCheck, SimulationGrid,
};
use phase1_prep::{build_dxf_with_flip, nest_parts, run_nest_and_dxf};
use phase2_cam25d::{default_library_result, default_tools, generate_25d_for_sheet};
use phase3_advanced::{
    build_registration_pins_checked, check_surface_3d_cuts, generate_chamfer_checked_with_ops,
    generate_vcarve_checked, mirror_sheet_for_bottom,
};
use phase4_surface3d::generate_3d_checked;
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

fn sheet_needs_flip(sh: &model::SheetPlacement) -> bool {
    sh.pieces.iter().any(|p| {
        p.side == "bottom"
            || p.pockets.iter().any(|pk| pk.side == "bottom")
            || p.drills.iter().any(|d| d.side == "bottom")
    })
}

pub(crate) fn sheet_should_flip(sh: &model::SheetPlacement, any_bottom_sheet: bool) -> bool {
    // Mixed-thickness jobs with explicit bottom features keep single-sided
    // sheets unflipped, while top-only flip-and-release jobs still flip when requested.
    !any_bottom_sheet || sheet_needs_flip(sh)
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
    let cam_sheet = validation::planning_sheet(request_cmd, &tool_list)?;
    let (sheets, unplaced, _) = nest_parts(parts, &cam_sheet, corner_relief)?;
    let flip = double_sided.as_ref().filter(|cfg| cfg.enabled);
    let any_bottom_sheet = sheets.iter().any(sheet_needs_flip);
    let ds_enabled = flip.is_some()
        && sheets
            .iter()
            .any(|sh| sheet_should_flip(sh, any_bottom_sheet));
    let dxf_content = build_dxf_with_flip(&sheets, flip.map(|cfg| cfg.flip_axis.as_str()));
    let mut safety_checks = Vec::new();
    let mut review = model::CamReview::default();
    let mut all_passes = Vec::new();
    let mut reg_pins = Vec::new();
    let mut segment_count = 0usize;

    for sh in &sheets {
        let flip = flip.filter(|_| sheet_should_flip(sh, any_bottom_sheet));
        let mirrored = flip.map(|cfg| mirror_sheet_for_bottom(sh, &cfg.flip_axis));
        if let Some(cfg) = flip {
            match build_registration_pins_checked(
                sh,
                cfg,
                &tool_list,
                material,
                ops_25d.safe_z_mm,
                cam_sheet.border_margin_mm,
            ) {
                Ok((pins, pass)) => {
                    reg_pins.extend(pins);
                    all_passes.push(pass);
                }
                Err(check) => safety_checks.push(check),
            }
        }
        let faces = std::iter::once(("top", sh)).chain(mirrored.as_ref().map(|s| ("bottom", s)));
        for (side, face) in faces {
            let first = all_passes.len();
            all_passes.extend(generate_25d_for_sheet(
                face,
                side,
                &tool_list,
                material,
                ops_25d,
                flip.is_none() || side == "bottom",
                &mut safety_checks,
                &mut review,
            ));
            if let Some(cfg) = v_carve {
                all_passes.extend(generate_vcarve_checked(
                    face,
                    side,
                    &tool_list,
                    material,
                    cfg,
                    ops_25d.safe_z_mm,
                    &mut safety_checks,
                ));
            }
            if let Some(cfg) = chamfer {
                all_passes.extend(generate_chamfer_checked_with_ops(
                    face,
                    side,
                    &tool_list,
                    material,
                    cfg,
                    ops_25d,
                    flip.is_none() || side == "bottom",
                    &mut safety_checks,
                ));
            }
            if let Some(cfg) = surface_3d {
                all_passes.extend(generate_3d_checked(
                    face,
                    side,
                    &tool_list,
                    material,
                    cfg,
                    ops_25d.safe_z_mm,
                    &mut safety_checks,
                ));
                check_surface_3d_cuts(
                    face,
                    side,
                    Some(cfg),
                    v_carve.as_ref(),
                    chamfer.as_ref(),
                    &tool_list,
                    material,
                    &mut safety_checks,
                );
            }
            for pass in &all_passes[first..] {
                segment_count = segment_count.saturating_add(pass.segments.len());
            }
            if segment_count > 250_000 {
                return Err(JobError {
                    code: "job_too_large",
                    message: "Lintasan terlalu banyak untuk satu hasil. Pisahkan pekerjaan per lembar.",
                });
            }
        }
    }

    safety_checks.extend(prepare_toolpaths(
        &mut all_passes,
        &tool_list,
        material,
        ops_25d.safe_z_mm,
    ));
    if all_passes.iter().map(|p| p.segments.len()).sum::<usize>() > 250_000 {
        return Err(JobError {
            code: "job_too_large",
            message: "Jumlah gerak termasuk penghubung melampaui batas. Pisahkan pekerjaan.",
        });
    }
    if !unplaced.is_empty() {
        safety_checks.push(SafetyCheck {
            level: "error".to_string(),
            code: "parts_exceed_sheet".to_string(),
            message: format!(
                "{} papan tidak muat di ukuran lembaran saat ini: {}",
                unplaced.len(),
                unplaced.join(", ")
            ),
            part_id: None,
        });
    }

    let mut cut_len = 0.0;
    let mut rapid_len = 0.0;
    let mut est_min = 0.0;
    let mut min_z = 0.0f64;

    let mut spindle = None;
    let mut checked_tools = std::collections::HashSet::new();
    for pass in &all_passes {
        if checked_tools.insert(&pass.tool_id) && pass.tool_id != ops_25d.profile_tool_id {
            let effective = phase2_cam25d::effective_tool(&tool_list, &pass.tool_id, material);
            phase2_cam25d::check_chipload(&effective, &mut safety_checks);
        }
        let state = (
            pass.sheet_index,
            pass.side.as_str(),
            pass.tool_number,
            pass.spindle_rpm,
        );
        if spindle != Some(state) {
            est_min += 3.0 / 60.0; // G4 P3 on each spindle start, including new files.
            spindle = Some(state);
        }
        for seg in &pass.segments {
            let d = dist3(seg.from, seg.to);
            min_z = min_z.min(seg.from[2]).min(seg.to[2]);
            if seg.move_kind == "rapid" {
                rapid_len += d;
                est_min += d / 3000.0;
            } else {
                cut_len += d;
                est_min += d / seg.feed_mm_min;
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
    for sheet in &sheets {
        let flip = flip.filter(|_| sheet_should_flip(sheet, any_bottom_sheet));
        let sides: &[_] = if flip.is_some() {
            &["top", "bottom"]
        } else {
            &["top"]
        };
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
                    part_id: None,
                });
            }
            sim_reports.push(report);
        }
        if let Some(cfg) = flip {
            let start = sim_reports.len() - 2;
            let pair = &mut sim_reports[start..];
            safety_checks.extend(sim_engine::check_opposing_cuts(
                &pair[0],
                &pair[1],
                &cfg.flip_axis,
            ));
            for report in pair {
                report.release_blind_grid();
            }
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

    // Test actual pin layouts on all stock groups before offering another
    // diameter. Keep the current request and the export gate unchanged.
    if let Some(cfg) = flip.filter(|_| {
        safety_checks
            .iter()
            .any(|c| c.code == "pin_tool_unavailable")
    }) {
        let mut seen = std::collections::HashSet::new();
        for t in tool_list.iter().filter(|t| {
            t.tool_type == "drill"
                && t.diameter_mm >= 2.0
                && (t.diameter_mm - cfg.pin_diameter_mm).abs() > 0.05
        }) {
            if review.pin_drills.len() >= 6 {
                break;
            }
            let mut alt = cfg.clone();
            alt.pin_diameter_mm = t.diameter_mm;
            if !sheets.is_empty()
                && sheets
                    .iter()
                    .filter(|sh| sheet_should_flip(sh, any_bottom_sheet))
                    .all(|sh| {
                    build_registration_pins_checked(
                        sh,
                        &alt,
                        &tool_list,
                        material,
                        ops_25d.safe_z_mm,
                        cam_sheet.border_margin_mm,
                    )
                    .is_ok_and(|(_, pass)| pass.tool_id == t.id)
                })
                && seen.insert(t.diameter_mm.to_bits())
            {
                review.pin_drills.push(t.id.clone());
            }
        }
    }
    Ok(GenerateCamResult {
        review,
        sheets,
        unplaced,
        toolpaths: all_passes,
        safety_checks,
        summary,
        simulation,
        registration_pins: reg_pins,
        effective_sheet: cam_sheet,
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

    if matches!(request.command, Command::NestAndDxf { .. }) {
        if let Err(error) = validate_generate_command(&request.command) {
            return Outcome::Failed { error };
        }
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
    if header.job_id.len() != 32 || !header.job_id.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(io::Error::new(io::ErrorKind::InvalidData, "invalid job id").into());
    }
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
    let (job_id, outcome) = match serde_json::from_slice::<Request>(&bytes) {
        Ok(request) => {
            let outcome = solve(&request);
            (request.job_id, outcome)
        }
        Err(_) => (
            header.job_id,
            Outcome::Failed {
                error: JobError {
                    code: "invalid_request",
                    message: "Format permintaan tidak valid. Periksa nama dan tipe kolom.",
                },
            },
        ),
    };

    write_response(
        output,
        &Response {
            schema_version: SCHEMA_VERSION,
            job_id: &job_id,
            outcome,
        },
    )
}

fn write_response(output: &Path, response: &Response<'_>) -> Result<(), Box<dyn Error>> {
    let mut tmp_os = output.as_os_str().to_os_string();
    let nonce = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)?
        .as_nanos();
    tmp_os.push(format!(".{}-{nonce}.tmp", std::process::id()));
    let tmp = PathBuf::from(tmp_os);
    let mut file = OpenOptions::new().write(true).create_new(true).open(&tmp)?;
    let result = (|| -> Result<(), Box<dyn Error>> {
        // Buffer small JSON writes and enforce the same response cap as Ruby.
        // A partial result is never published, even for a highly repetitive job.
        {
            let mut writer = io::BufWriter::new(&mut file);
            serde_json::to_writer(&mut writer, response)?;
            writer.flush()?;
        }
        if file.metadata()?.len() >= MAX_MESSAGE_BYTES as u64 {
            file.set_len(0)?;
            std::io::Seek::rewind(&mut file)?;
            serde_json::to_writer(
                &mut file,
                &Response {
                    schema_version: SCHEMA_VERSION,
                    job_id: response.job_id,
                    outcome: Outcome::Failed {
                        error: JobError {
                            code: "response_too_large",
                            message: "Hasil melebihi 32 MiB. Pisahkan pekerjaan per lembar atau kurangi detail.",
                        },
                    },
                },
            )?;
        }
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
            width_mm: None,
            height_mm: None,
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
            has_3d_surface: None,
        }
    }

    #[test]
    fn malformed_command_returns_structured_error_with_job_id() {
        let tmp = std::env::temp_dir().join(format!("sket-cnc-request-{}", std::process::id()));
        std::fs::create_dir(&tmp).unwrap();
        let input = tmp.join("request.json");
        let output = tmp.join("response.json");
        let req = serde_json::json!({
            "schema_version":SCHEMA_VERSION, "job_id":"a".repeat(32),
            "command":{"operation":"measure_bounds","points_mm":[],"typo":true}
        });
        std::fs::write(&input, req.to_string()).unwrap();
        run(&input, &output).unwrap();
        let res: serde_json::Value =
            serde_json::from_slice(&std::fs::read(&output).unwrap()).unwrap();
        std::fs::remove_file(input).unwrap();
        std::fs::remove_file(output).unwrap();
        std::fs::remove_dir(tmp).unwrap();
        assert_eq!(res["job_id"], req["job_id"]);
        assert_eq!(res["schema_version"], SCHEMA_VERSION);
        assert_eq!(res["state"], "failed");
        assert_eq!(res["error"]["code"], "invalid_request");
        assert!(res["error"]["message"].is_string());
    }

    fn small_panel() -> PartSpec {
        serde_json::from_str(
            r#"{"id":"p","name":"p","thickness_mm":18,
            "outline":[[0,0],[100,0],[100,100],[0,100]]}"#,
        )
        .unwrap()
    }

    #[test]
    fn rejects_single_tabs_and_invalid_enabled_pin_config() {
        for input in [
            serde_json::json!({"ops_25d":{"tab_count":1}}),
            serde_json::json!({"ops_25d":{"part_tab_counts":{"p":1}}}),
            serde_json::json!({"double_sided":{"enabled":true,"flip_axis":"z"}}),
            serde_json::json!({"double_sided":{"enabled":true,"pin_diameter_mm":0.0001}}),
            serde_json::json!({"double_sided":{"enabled":true,"pin_depth_mm":-2.}}),
        ] {
            let mut data = input;
            data["operation"] = "generate_cam".into();
            data["parts"] = serde_json::json!([small_panel()]);
            let cmd: Command = serde_json::from_value(data).unwrap();
            assert_eq!(
                validate_generate_command(&cmd).unwrap_err().code,
                "invalid_parameter"
            );
        }
    }

    #[test]
    fn mixed_stock_only_flips_the_sheet_with_bottom_features() {
        let top = small_panel();
        let mut two = small_panel();
        two.id = "two".into();
        two.thickness_mm = 15.;
        two.drills.push(DrillFeature {
            center: [50., 50.],
            diameter_mm: 5.,
            depth_mm: 5.,
            side: "bottom".into(),
        });
        let cmd: Command = serde_json::from_value(serde_json::json!({
            "operation":"generate_cam","parts":[top,two],
            "double_sided":{"enabled":true,"pin_diameter_mm":5.}
        }))
        .unwrap();
        let result = generate_cam(&cmd).unwrap();
        assert_eq!(result.registration_pins.len(), 3);
        assert_eq!(result.sim_reports.len(), 3);
        let top_index = result
            .sheets
            .iter()
            .find(|sh| !sheet_needs_flip(sh))
            .unwrap()
            .sheet_index;
        let top_passes: Vec<_> = result
            .toolpaths
            .iter()
            .filter(|p| p.sheet_index == top_index)
            .collect();
        assert_eq!(top_passes.len(), 1);
        assert_eq!(top_passes[0].side, "top");
        assert_eq!(top_passes[0].operation, "profile_outside");
        assert!(
            result
                .dxf_content
                .contains(&format!("S{}_TOP_CUT_OUTSIDE_Z18", top_index + 1))
        );
    }

    #[test]
    fn o_flute_profiles_report_side_and_low_chipload() {
        let mut bit = default_tools()[1].clone();
        bit.tool_type = "o_flute".into();
        bit.feed_rate_mm_min = 400.;
        bit.plunge_rate_mm_min = 100.;
        bit.spindle_rpm = 18000;
        for side in ["outside", "on", "inside"] {
            let cmd:Command = serde_json::from_value(serde_json::json!({
                "operation":"generate_cam","parts":[small_panel()],"tools":[bit],"material":"hardwood",
                "ops_25d":{"profile_cut_side":side,"tab_count":0}
            })).unwrap();
            let r = generate_cam(&cmd).unwrap();
            assert_eq!(r.toolpaths[0].operation, format!("profile_{side}"));
            for code in ["no_tabs", "low_chipload"] {
                assert!(
                    r.safety_checks
                        .iter()
                        .any(|c| c.level == "warning" && c.code == code)
                );
            }
        }
    }

    #[test]
    fn helical_preference_overcut_and_shallow_compression_entry() {
        let bore = |dia: f64, depth: f64, id: &str, material: &str| {
            let mut p = small_panel();
            p.drills.push(DrillFeature {
                center: [50., 50.],
                diameter_mm: dia,
                depth_mm: depth,
                side: "top".into(),
            });
            let cmd: Command = serde_json::from_value(serde_json::json!({
                "operation":"generate_cam","parts":[p],"material":material,
                "ops_25d":{"drill_mode":"helical","profile_tool_id":id,"overcut_mm":0.4}
            }))
            .unwrap();
            generate_cam(&cmd).unwrap()
        };
        let through = bore(8., 18., "endmill_6", "softwood");
        let pass = through
            .toolpaths
            .iter()
            .find(|p| p.operation == "drill")
            .unwrap();
        assert_eq!(pass.tool_id, "endmill_6");
        assert!(pass.segments.iter().any(|s| (s.to[2] + 18.4).abs() < 1e-6));
        let fallback = bore(5., 10., "endmill_6", "softwood");
        assert_eq!(fallback.toolpaths[0].tool_id, "drill_5");
        let shallow = bore(9., 3., "comp_6", "plywood_hpl");
        assert!(
            shallow
                .safety_checks
                .iter()
                .any(|s| s.code == "compression_entry_too_shallow")
        );
        assert!(!shallow.toolpaths.iter().any(|p| p.operation == "drill"));
    }

    #[test]
    fn tab_repair_searches_beyond_four_decrements() {
        let cmd: Command = serde_json::from_value(serde_json::json!({
            "operation":"generate_cam","parts":[small_panel()],"ops_25d":{"tab_count":100}
        }))
        .unwrap();
        let r = generate_cam(&cmd).unwrap();
        assert_eq!(r.review.tab_options.get("p"), Some(&11));
        assert!(r.gcode_files.is_empty());
    }

    #[test]
    fn audit_commands_reject_invalid_parts_before_planning() {
        let mut panel = sample_panel_part();
        panel.qty = 0;
        let rejected = |parts: Vec<PartSpec>, sheet: SheetConfig| {
            let request = Request {
                schema_version: 1,
                job_id: "c".repeat(32),
                command: Command::NestAndDxf {
                    parts,
                    sheet,
                    corner_relief: CornerReliefConfig::default(),
                },
            };
            assert!(matches!(solve(&request), Outcome::Failed { .. }));
        };
        rejected(vec![panel.clone()], SheetConfig::default());
        panel.qty = 1;
        rejected(
            vec![panel.clone()],
            SheetConfig {
                gap_mm: 101.0,
                ..Default::default()
            },
        );
        rejected(vec![panel.clone(), panel.clone()], SheetConfig::default());
        panel.pockets[0].depth_mm = 1e100;
        rejected(vec![panel], SheetConfig::default());
        let mut repeated = sample_panel_part();
        repeated.qty = 500;
        assert!(validate_parts_and_sheet(&[repeated.clone()], &SheetConfig::default()).is_ok());
        repeated.outline = vec![[0.0, 0.0]; 201];
        assert!(validate_parts_and_sheet(&[repeated], &SheetConfig::default()).is_err());
    }

    #[test]
    fn audit_rejects_mismatched_tools_and_lost_operations() {
        let mut cmd = cam_cmd(sample_panel_part(), Ops25dConfig::default());
        if let Command::GenerateCam { v_carve, .. } = &mut cmd {
            *v_carve = Some(VCarveConfig {
                enabled: true,
                tool_id: "endmill_6".into(),
                flat_depth_mm: 2.0,
            });
        }
        assert!(generate_cam(&cmd).is_err());
        let mut p = sample_panel_part();
        p.drills[0].side = "bottom".into();
        assert!(generate_cam(&cam_cmd(p, Ops25dConfig::default())).is_err());
        for id in ["drill_5", "forstner_35", "keyhole_10", "roundover_r3"] {
            let ops = Ops25dConfig {
                profile_tool_id: id.into(),
                ..Default::default()
            };
            assert!(generate_cam(&cam_cmd(sample_panel_part(), ops)).is_err());
        }
    }

    #[test]
    fn audit_bore_cannot_cross_a_concave_boundary() {
        let mut panel = sample_panel_part();
        panel.outline = vec![
            [0., 0.],
            [600., 0.],
            [600., 400.],
            [310., 400.],
            [310., 205.],
            [309., 205.],
            [309., 400.],
            [0., 400.],
        ];
        panel.drills[0].diameter_mm = 24.0;
        assert!(validate_parts_and_sheet(&[panel], &SheetConfig::default()).is_err());
    }

    #[test]
    fn audit_invalid_settings_cannot_fall_back_to_defaults() {
        let board = sample_panel_part();
        for ops in [
            Ops25dConfig {
                profile_cut_side: "center".into(),
                ..Default::default()
            },
            Ops25dConfig {
                peck_step_mm: 0.,
                ..Default::default()
            },
            Ops25dConfig {
                tab_height_mm: 50.,
                ..Default::default()
            },
            Ops25dConfig {
                ramp_length_mm: -1.,
                ..Default::default()
            },
        ] {
            assert!(validate_generate_command(&cam_cmd(board.clone(), ops)).is_err());
        }
        let mut cmd = cam_cmd(board, Ops25dConfig::default());
        if let Command::GenerateCam { material, .. } = &mut cmd {
            *material = "aluminum".into();
        }
        assert!(validate_generate_command(&cmd).is_err());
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
        assert!(
            res.simulation.through_cut_detected,
            "{:?}",
            res.safety_checks
        );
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
        assert!(!res.gcode_files.is_empty(), "{:?}", res.safety_checks);
        assert!(res.gcode_files[0].content.contains("T2 M6"));
        assert!(res.gcode_files[0].content.contains("G43 H2"));
        let starts = res.gcode_files[0].content.matches("G4 P3").count();
        assert_eq!(starts, 2);
        let travel: f64 = res
            .toolpaths
            .iter()
            .flat_map(|p| &p.segments)
            .map(|s| {
                dist3(s.from, s.to)
                    / if s.move_kind == "rapid" {
                        3000.
                    } else {
                        s.feed_mm_min
                    }
            })
            .sum();
        assert_eq!(
            res.summary.estimated_minutes,
            ((travel + starts as f64 * 0.05) * 10.).round() / 10.
        );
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
            // No holding tabs: the top V-carve in this fixture otherwise
            // reaches the mirrored bottom tab bridges and (correctly) trips
            // opposing_blind_cuts, which is outside this test's scope.
            ops_25d: Ops25dConfig {
                tab_count: 0,
                ..Default::default()
            },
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
                pin_diameter_mm: 5.0,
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
        assert_eq!(res.gcode_files.len(), 2, "{:?}", res.safety_checks);
        assert!(res.gcode_files[0].content.contains("G64 P0.05"));
        assert_eq!(res.gcode_files[1].side, "bottom");
    }

    #[test]
    fn phase4_generates_3d_roughing_finishing_and_stock_simulation() {
        let mut p = sample_panel_part();
        p.qty = 1;
        p.outline = vec![[0.0, 0.0], [80.0, 0.0], [80.0, 80.0], [0.0, 80.0]];
        // The original sample panel's features sit outside this smaller stock.
        p.drills.clear();
        p.pockets.clear();
        p.v_carve_contours.clear();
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

        // Reject excessive overcut before a matching simulation allowance can mask it.
        let mut part = sample_panel_part();
        part.qty = 1;
        let mut ops = Ops25dConfig::default();
        ops.overcut_mm = 8.0;
        let error = generate_cam(&cam_cmd(part, ops)).unwrap_err();
        assert_eq!(error.code, "invalid_parameter");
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
            width_mm: None,
            height_mm: None,
            grain: "x".to_string(),
            side: "top".to_string(),
            outline: vec![[0.0, 0.0], [w, 0.0], [w, h], [0.0, h]],
            through_holes: vec![],
            pockets: vec![],
            drills: vec![],
            v_carve_contours: vec![],
            surface_triangles: vec![],
            has_3d_surface: None,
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

    #[test]
    fn nested_unknown_fields_are_rejected_and_machine_enum_is_trimmed() {
        let valid_json = serde_json::json!({
            "schema_version": SCHEMA_VERSION,
            "job_id": "test-1",
            "command": {
                "operation": "generate_cam",
                "parts": [sample_panel_part()],
                "sheet": SheetConfig::default(),
                "corner_relief": CornerReliefConfig::default(),
                "tools": default_tools(),
                "material": "softwood",
                "ops_25d": Ops25dConfig::default(),
                "machine": "  GrBl  "
            }
        });
        let req: Request = serde_json::from_value(valid_json).expect("trimmed enum must parse");
        match req.command {
            Command::GenerateCam { machine, .. } => assert_eq!(machine, "grbl"),
            _ => panic!("unexpected command"),
        }

        let bad_nested = serde_json::json!({
            "schema_version": SCHEMA_VERSION,
            "job_id": "test-2",
            "command": {
                "operation": "generate_cam",
                "parts": [sample_panel_part()],
                "sheet": SheetConfig::default(),
                "corner_relief": CornerReliefConfig::default(),
                "tools": default_tools(),
                "material": "softwood",
                "ops_25d": {
                    "profile_tool_id": "endmill_6",
                    "typppo_field": 123
                },
                "machine": "grbl"
            }
        });
        assert!(
            serde_json::from_value::<Request>(bad_nested).is_err(),
            "nested unknown field must be rejected"
        );
    }
}
