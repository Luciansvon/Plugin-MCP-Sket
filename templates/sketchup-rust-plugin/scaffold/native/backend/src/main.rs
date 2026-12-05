#![cfg_attr(target_os = "windows", windows_subsystem = "windows")]

use serde::{Deserialize, Serialize};
use std::error::Error;
use std::fs::{File, OpenOptions};
use std::io::{self, Read, Write};
use std::path::Path;
use std::process::ExitCode;

const SCHEMA_VERSION: u32 = 1;
const MAX_MESSAGE_BYTES: usize = 8 * 1024 * 1024;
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
    MeasureBounds { points_mm: Vec<[f64; 3]> },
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
    Succeeded { result: Bounds },
    Failed { error: JobError },
}

#[derive(Debug, Serialize)]
struct JobError {
    code: &'static str,
    message: &'static str,
}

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
            Ok(result) => Outcome::Succeeded { result },
            Err(error) => Outcome::Failed { error },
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
        outcome: solve(&request),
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
}
