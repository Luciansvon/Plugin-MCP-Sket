#![cfg_attr(target_os = "windows", windows_subsystem = "windows")]

mod doc;
mod draft_kernel;
mod export;
mod export_dxf;
mod export_pdf;
mod hlr;
mod model;
mod raster;
mod scene3d;

use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::error::Error;
use std::fs::{File, OpenOptions};
use std::io::{self, Read, Write};
use std::path::Path;
use std::process::ExitCode;

const SCHEMA_VERSION: u32 = 1;
const MAX_MESSAGE_BYTES: usize = 32 * 1024 * 1024;
const MAX_ARTIFACT_BYTES: usize = 48 * 1024 * 1024;
const MAX_POINTS: usize = 100_000;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Request {
    schema_version: u32,
    job_id: String,
    command: Command,
}

#[derive(Deserialize)]
#[serde(tag = "operation", rename_all = "snake_case", deny_unknown_fields)]
enum Command {
    MeasureBounds {
        points_mm: Vec<[f64; 3]>,
    },
    Draft {
        scene: model::Snapshot,
        #[serde(default)]
        options: doc::Options,
    },
    Export {
        document: doc::Document,
        options: export::ExportOptions,
    },
}

#[derive(Debug, PartialEq, Serialize)]
struct Bounds {
    point_count: usize,
    min_mm: [f64; 3],
    max_mm: [f64; 3],
    size_mm: [f64; 3],
}

#[derive(Serialize)]
struct Response<'a> {
    schema_version: u32,
    job_id: &'a str,
    #[serde(flatten)]
    outcome: Outcome,
}

#[derive(Serialize)]
#[serde(tag = "state", rename_all = "snake_case")]
enum Outcome {
    Succeeded { result: Value },
    Failed { error: JobError },
}

#[derive(Debug, Serialize)]
struct JobError {
    code: &'static str,
    message: String,
}

fn measure_bounds(points_mm: &[[f64; 3]]) -> Result<Bounds, JobError> {
    if points_mm.is_empty() || points_mm.len() > MAX_POINTS {
        return Err(JobError {
            code: "invalid_point_count",
            message: "Jumlah titik harus antara 1 dan 100.000.".into(),
        });
    }

    let mut min_mm = points_mm[0];
    let mut max_mm = min_mm;
    for point in points_mm {
        for (axis, &coordinate) in point.iter().enumerate() {
            if !coordinate.is_finite() {
                return Err(JobError {
                    code: "invalid_coordinate",
                    message: "Koordinat harus berupa angka finite dalam milimeter.".into(),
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
            message: "Rentang koordinat terlalu besar.".into(),
        });
    }

    Ok(Bounds {
        point_count: points_mm.len(),
        min_mm,
        max_mm,
        size_mm,
    })
}

fn failed(code: &'static str, message: impl Into<String>) -> Outcome {
    Outcome::Failed {
        error: JobError {
            code,
            message: message.into(),
        },
    }
}

fn execute(request: &Request, destination: &Path) -> Outcome {
    if request.schema_version != SCHEMA_VERSION {
        return failed("unsupported_schema", "Versi protokol backend tidak cocok.");
    }

    match &request.command {
        Command::MeasureBounds { points_mm } => match measure_bounds(points_mm) {
            Ok(result) => Outcome::Succeeded {
                result: json!(result),
            },
            Err(error) => Outcome::Failed { error },
        },
        Command::Draft { scene, options } => {
            if scene.segments.len() + scene.curves.len() + scene.triangles.len() > 320_000 {
                return failed(
                    "scene_too_large",
                    "Snapshot melebihi 320.000 elemen geometri.",
                );
            }
            match doc::create(scene, options.clone()) {
                Ok(document) => Outcome::Succeeded {
                    result: json!({ "document": document }),
                },
                Err(reason) => failed("draft_failed", reason),
            }
        }
        Command::Export { document, options } => match export::render(document, options) {
            Ok(data) if data.len() <= MAX_ARTIFACT_BYTES => {
                let write = OpenOptions::new()
                    .write(true)
                    .create_new(true)
                    .open(destination)
                    .and_then(|mut file| file.write_all(&data));
                match write {
                    Ok(()) => Outcome::Succeeded {
                        result: json!({ "format": options.format, "bytes": data.len() }),
                    },
                    Err(error) => failed("export_write_failed", error.to_string()),
                }
            }
            Ok(_) => failed("artifact_too_large", "Keluaran ekspor melebihi 48 MiB."),
            Err(reason) => failed("export_failed", reason),
        },
    }
}

fn run(input: &Path, output: &Path) -> Result<(), Box<dyn Error>> {
    let mut bytes = Vec::new();
    File::open(input)?
        .take(MAX_MESSAGE_BYTES as u64 + 1)
        .read_to_end(&mut bytes)?;
    if bytes.len() > MAX_MESSAGE_BYTES {
        return Err(
            io::Error::new(io::ErrorKind::InvalidData, "request exceeds byte limit").into(),
        );
    }

    let request: Request = serde_json::from_slice(&bytes)?;
    if request.job_id.len() != 32 || !request.job_id.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(io::Error::new(io::ErrorKind::InvalidData, "invalid job id").into());
    }

    let response = Response {
        schema_version: SCHEMA_VERSION,
        job_id: &request.job_id,
        outcome: execute(&request, &output.with_file_name("artifact.bin")),
    };
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(output)?;
    serde_json::to_writer(&mut file, &response)?;
    file.write_all(b"\n")?;
    Ok(())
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

    #[test]
    fn measures_translated_and_negative_points() {
        let result = measure_bounds(&[[10.0, -2.0, 4.0], [30.0, 10.0, 24.0]]).unwrap();
        assert_eq!(result.point_count, 2);
        assert_eq!(result.min_mm, [10.0, -2.0, 4.0]);
        assert_eq!(result.max_mm, [30.0, 10.0, 24.0]);
        assert_eq!(result.size_mm, [20.0, 12.0, 20.0]);
    }

    #[test]
    fn rejects_empty_nonfinite_and_overflowing_coordinates() {
        assert_eq!(measure_bounds(&[]).unwrap_err().code, "invalid_point_count");
        assert_eq!(
            measure_bounds(&[[f64::NAN, 0.0, 0.0]]).unwrap_err().code,
            "invalid_coordinate"
        );
        assert_eq!(
            measure_bounds(&[[-f64::MAX, 0.0, 0.0], [f64::MAX, 0.0, 0.0]])
                .unwrap_err()
                .code,
            "coordinate_range"
        );
    }

    #[test]
    fn rejects_unsupported_schema_and_untyped_payload() {
        let request = Request {
            schema_version: 2,
            job_id: "0".repeat(32),
            command: Command::MeasureBounds {
                points_mm: vec![[0.0; 3]],
            },
        };
        assert!(matches!(
            execute(&request, Path::new("unused-test-artifact")),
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
    fn scene_camera_projection_and_locked_crop_preserve_scale_in_paper_marks() {
        let scene = model::Snapshot {
            model_key: "fixture:scene".into(),
            name: "Panel 600".into(),
            scenes: vec![
                model::SceneRef {
                    id: "scene:1".into(),
                    name: "Isometri Uji".into(),
                    camera: Some(model::SceneCamera {
                        direction: [1.0, -1.0, 1.0],
                        up: Some([0.0, 0.0, 1.0]),
                        perspective: false,
                    }),
                },
                model::SceneRef {
                    id: "scene:active".into(),
                    name: "Tampak terakhir".into(),
                    camera: Some(model::SceneCamera {
                        direction: [0.0, 0.0, 1.0],
                        up: Some([0.0, 1.0, 0.0]),
                        perspective: false,
                    }),
                },
            ],
            segments: vec![model::Segment {
                id: "edge1".into(),
                part: "1".into(),
                a: [0.0, 0.0, 0.0],
                b: [600.0, 0.0, 0.0],
            }],
            curves: vec![],
            triangles: vec![],
            parts: vec![],
            joints: vec![],
            plane: None,
            warnings: vec![],
        };

        // Scene camera projection carries 3D model endpoints and resolves title from scene_id.
        let mut opts_scene = doc::Options::default();
        opts_scene.scale = Some(0.2);
        opts_scene.views = vec![scene3d::ViewSpec {
            kind: "scene".into(),
            scene_id: Some("scene:1".into()),
            render: "vector".into(),
            ..scene3d::ViewSpec::default()
        }];
        let doc_scene = doc::create(&scene, opts_scene).unwrap();
        let vp_scene = &doc_scene.sheets[0].views[0];
        assert_eq!(vp_scene.view.title, "Isometri Uji");
        assert_eq!(vp_scene.source_scene.as_deref(), Some("scene:1"));
        assert!(matches!(
            vp_scene.view.marks[0].measure,
            Some(model::Measure::Line {
                ends: [[0.0, 0.0, 0.0], [600.0, 0.0, 0.0]],
                ..
            })
        ));

        // Top scene at 1:5 (scale 0.2): 600 mm panel is 120 mm on paper even when crop frame expands to 150 mm.
        let mut opts_top = doc::Options::default();
        opts_top.scale = Some(0.2);
        opts_top.views = vec![scene3d::ViewSpec {
            kind: "scene".into(),
            scene_id: Some("scene:active".into()),
            render: "vector".into(),
            ..scene3d::ViewSpec::default()
        }];
        let mut doc_top = doc::create(&scene, opts_top).unwrap();
        doc_top.sheets[0].views[0].crop = Some([0.0, -50.0, 750.0, 50.0]);
        let marks = doc::paper_marks(&doc_top, &doc_top.sheets[0], 1);
        let edge = marks
            .iter()
            .find(|m| m.source == "1/edge1")
            .expect("expected 600 mm edge in paper marks");
        let model::Shape::Line { a, b } = edge.shape else {
            panic!("expected line shape");
        };
        assert!(((b[0] - a[0]).hypot(b[1] - a[1]) - 120.0).abs() < 1e-6);

        let pdf = export::render(
            &doc_top,
            &export::ExportOptions {
                format: "pdf".into(),
                ..export::ExportOptions::default()
            },
        )
        .unwrap();
        assert!(pdf.starts_with(b"%PDF-"));
    }

    #[test]
    fn template_and_structured_bom_marks() {
        let mut model = model::Snapshot {
            model_key: "fixture:bom".into(),
            name: "Meja Uji".into(),
            scenes: vec![],
            segments: vec![model::Segment {
                id: "edge1".into(),
                part: "p1".into(),
                a: [0.0, 0.0, 0.0],
                b: [800.0, 0.0, 0.0],
            }],
            curves: vec![],
            triangles: vec![],
            parts: vec![
                model::Part {
                    id: "p1".into(),
                    label: "Top meja".into(),
                    material: "Sungkai".into(),
                    grain: "panjang".into(),
                    edging: vec![],
                    joints: vec![],
                    role: "panel".into(),
                    dimensions: [800.0, 500.0, 18.0],
                    count: 1,
                },
                model::Part {
                    id: "p2".into(),
                    label: "Kaki meja".into(),
                    material: "Sungkai".into(),
                    grain: "panjang".into(),
                    edging: vec![],
                    joints: vec![],
                    role: "frame".into(),
                    dimensions: [720.0, 40.0, 40.0],
                    count: 4,
                },
            ],
            joints: vec![],
            plane: None,
            warnings: vec![],
        };

        let mut opts_blank = doc::Options::default();
        opts_blank.template = "blank".into();
        let mut doc_blank = doc::create(&model, opts_blank).unwrap();
        doc_blank.sheets[0].views.clear();
        doc_blank.sheets[0].bom = false;
        assert!(doc::paper_marks(&doc_blank, &doc_blank.sheets[0], 1).is_empty());

        let mut opts_compact = doc::Options::default();
        opts_compact.template = "compact".into();
        let mut doc_compact = doc::create(&model, opts_compact).unwrap();
        doc_compact.sheets[0].bom = true;
        let marks = doc::paper_marks(&doc_compact, &doc_compact.sheets[0], 1);
        assert!(marks.iter().any(|m| matches!(
            &m.shape,
            model::Shape::Text { text, .. } if text == "Daftar potong"
        )));
        assert!(marks.iter().any(|m| matches!(
            &m.shape,
            model::Shape::Path { fill: true, .. }
        )));
        assert!(marks.iter().any(|m| matches!(
            &m.shape,
            model::Shape::Line { a, b } if (a[0] - b[0]).abs() < 1e-6 && (a[1] - b[1]).abs() > 5.0
        )));

        model.name = "Meja Uji Export".into();
        let pdf = export::render(
            &doc_compact,
            &export::ExportOptions {
                format: "pdf".into(),
                ..export::ExportOptions::default()
            },
        )
        .unwrap();
        assert!(pdf.starts_with(b"%PDF-"));
        let png = export::render(
            &doc_compact,
            &export::ExportOptions {
                format: "png".into(),
                dpi: 300,
                ..export::ExportOptions::default()
            },
        )
        .unwrap();
        assert!(png.starts_with(b"\x89PNG\r\n\x1a\n"));
    }

    #[test]
    fn curved_tiered_furniture_vector_shaded_hybrid_and_optional_labels() {
        let cream = [245, 224, 198];
        let navy = [10, 35, 78];
        // Build a 3D tiered stand resembling produkk-TA: two vertical side legs with Y-Z curved front rails
        // and smooth front curved faces, plus 3 dark navy horizontal shelves spanning x = 20..500.
        let mut triangles = Vec::new();
        let mut segments = Vec::new();
        let mut curves = Vec::new();
        for (idx, &(x0, x1)) in [(0.0, 20.0), (500.0, 520.0)].iter().enumerate() {
            let part = format!("leg_{idx}");
            // Smooth front curved quad (y = 0, protrudes toward y = -40 at z = 320, back at y = 0 at z = 120 & 520)
            let p_bot_l = [x0, 0.0, 120.0];
            let p_bot_r = [x1, 0.0, 120.0];
            let p_mid_l = [x0, -40.0, 320.0];
            let p_mid_r = [x1, -40.0, 320.0];
            let p_top_l = [x0, 0.0, 520.0];
            let p_top_r = [x1, 0.0, 520.0];
            for tri in [
                [p_bot_l, p_bot_r, p_mid_r],
                [p_bot_l, p_mid_r, p_mid_l],
                [p_mid_l, p_mid_r, p_top_r],
                [p_mid_l, p_top_r, p_top_l],
            ] {
                triangles.push(model::Triangle {
                    part: part.clone(),
                    points: tri,
                    color: Some(cream),
                    back_color: Some(cream),
                });
            }
            // Side face at x0/x1 + vertical edges on x0 & x1
            for (z_a, z_b) in [(0.0, 120.0), (520.0, 640.0)] {
                segments.push(model::Segment {
                    id: format!("{part}_{z_a}"),
                    part: part.clone(),
                    a: [x0, 0.0, z_a],
                    b: [x0, 0.0, z_b],
                });
                segments.push(model::Segment {
                    id: format!("{part}_{z_a}_r"),
                    part: part.clone(),
                    a: [x1, 0.0, z_a],
                    b: [x1, 0.0, z_b],
                });
            }
            // Edge-on ArcCurve in Y-Z plane (front view sees u || y, v || z -> collapsed X width)
            curves.push(model::Curve {
                id: format!("arc_{idx}"),
                part: part.clone(),
                center: [x0, 0.0, 320.0],
                u: [0.0, -40.0, 0.0],
                v: [0.0, 0.0, 200.0],
                start: -std::f64::consts::FRAC_PI_2,
                sweep: std::f64::consts::PI,
            });
            // Rear vertical leg slab spanning y = 260..300
            for tri in [
                [[x0, 260.0, 0.0], [x1, 260.0, 0.0], [x1, 260.0, 640.0]],
                [[x0, 260.0, 0.0], [x1, 260.0, 640.0], [x0, 260.0, 640.0]],
            ] {
                triangles.push(model::Triangle {
                    part: part.clone(),
                    points: tri,
                    color: Some(cream),
                    back_color: Some(cream),
                });
            }
        }
        for (s_idx, &z) in [140.0, 340.0, 620.0].iter().enumerate() {
            let part = format!("shelf_{s_idx}");
            for tri in [
                [[20.0, 10.0, z], [500.0, 10.0, z], [500.0, 280.0, z]],
                [[20.0, 10.0, z], [500.0, 280.0, z], [20.0, 280.0, z]],
            ] {
                triangles.push(model::Triangle {
                    part: part.clone(),
                    points: tri,
                    color: Some(navy),
                    back_color: Some(navy),
                });
            }
        }

        let model = model::Snapshot {
            model_key: "fixture:stand".into(),
            name: "Stand Uji".into(),
            scenes: vec![],
            segments,
            curves,
            triangles,
            parts: vec![],
            joints: vec![],
            plane: None,
            warnings: vec![],
        };

        // 1. Front vector view: edge-on ArcCurve converts to vertical Line (never singular Ellipse) + spans curved zone.
        let mut opts_vec = doc::Options::default();
        opts_vec.views = vec![scene3d::ViewSpec {
            kind: "front".into(),
            render: "vector".into(),
            ..scene3d::ViewSpec::default()
        }];
        let doc_vec = doc::create(&model, opts_vec).unwrap();
        let front_view = &doc_vec.sheets[0].views[0];
        assert!(!front_view.show_label);
        assert!(!front_view.view.marks.iter().any(|m| {
            matches!(m.shape, model::Shape::Ellipse { u, v, .. } if (u[0] * v[1] - u[1] * v[0]).abs() <= 1e-5)
        }));
        assert!(front_view.view.marks.iter().any(|m| matches!(
            m.shape,
            model::Shape::Line { a, b } if m.layer == "02_VISIBLE" && a[0].abs() < 1.0 && b[0].abs() < 1.0 && (b[1] - a[1]).abs() > 300.0
        )));

        // Label marks hidden by default, shown only when show_label is true.
        assert!(!doc::paper_marks(&doc_vec, &doc_vec.sheets[0], 1).iter().any(|m| matches!(
            &m.shape,
            model::Shape::Text { text, .. } if text.contains("mm")
        )));
        let mut doc_labeled = doc_vec.clone();
        doc_labeled.sheets[0].views[0].show_label = true;
        assert!(doc::paper_marks(&doc_labeled, &doc_labeled.sheets[0], 1).iter().any(|m| matches!(
            &m.shape,
            model::Shape::Text { text, .. } if text.contains("mm")
        )));

        // 2. Iso shaded & hybrid: Z-buffer raster resolution > 720 & exports cleanly to both PNG and PDF.
        let mut opts_iso = doc::Options::default();
        opts_iso.views = vec![
            scene3d::ViewSpec {
                kind: "iso".into(),
                render: "shaded".into(),
                ..scene3d::ViewSpec::default()
            },
            scene3d::ViewSpec {
                kind: "iso".into(),
                render: "hybrid".into(),
                ..scene3d::ViewSpec::default()
            },
        ];
        let doc_iso = doc::create(&model, opts_iso).unwrap();
        let raster_layer = doc_iso.sheets[0].views[0]
            .view
            .raster
            .as_ref()
            .expect("shaded raster layer");
        assert!(raster_layer.width > 720 || raster_layer.height > 720);
        let (_, _, runs) =
            raster::to_horizontal_runs(&raster_layer.png_base64, 480).expect("pdf runs");
        assert!(!runs.is_empty());

        let pdf = export::render(
            &doc_iso,
            &export::ExportOptions {
                format: "pdf".into(),
                ..export::ExportOptions::default()
            },
        )
        .unwrap();
        assert!(pdf.starts_with(b"%PDF-"));
        let png = export::render(
            &doc_iso,
            &export::ExportOptions {
                format: "png".into(),
                dpi: 300,
                ..export::ExportOptions::default()
            },
        )
        .unwrap();
        assert!(png.starts_with(b"\x89PNG\r\n\x1a\n"));
    }
}
