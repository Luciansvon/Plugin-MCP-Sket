pub mod analyzer;
pub mod assembly;
pub mod bounds;
pub mod calculix;
pub mod contract;
pub mod geometry;
pub mod lifetime;
pub mod mesher;
pub mod process_util;
pub mod solver_locator;

use serde::{Deserialize, Serialize};

pub const SCHEMA_VERSION: u32 = 1;
pub const MAX_MESSAGE_BYTES: usize = 32 * 1024 * 1024;

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Request {
    pub schema_version: u32,
    pub job_id: String,
    pub command: Command,
}

#[derive(Debug, Deserialize)]
#[serde(tag = "operation", rename_all = "snake_case", deny_unknown_fields)]
pub enum Command {
    MeasureBounds {
        points_mm: Vec<[f64; 3]>,
    },
    SolverStatus {
        #[serde(default)]
        solver_dir: Option<String>,
    },
    AnalyzeStress(Box<contract::AnalyzeStressInput>),
    RecomputeLifetime(Box<contract::RecomputeLifetimeInput>),
}

#[derive(Debug, Serialize)]
#[serde(untagged)]
pub enum JobResult {
    Bounds(bounds::Bounds),
    SolverStatus(contract::SolverCapabilities),
    StressAnalysis(Box<contract::AnalysisResult>),
    Lifetime(contract::LifetimeSummary),
}

#[derive(Debug, Serialize)]
pub struct Response<'a> {
    pub schema_version: u32,
    pub job_id: &'a str,
    #[serde(flatten)]
    pub outcome: Outcome,
}

#[derive(Debug, Serialize)]
#[serde(tag = "state", rename_all = "snake_case")]
pub enum Outcome {
    Succeeded { result: JobResult },
    Failed { error: JobError },
}

#[derive(Debug, PartialEq, Eq, Serialize)]
pub struct JobError {
    pub code: &'static str,
    pub message: String,
}

pub fn solve(request: &Request) -> Outcome {
    if request.schema_version != SCHEMA_VERSION {
        return Outcome::Failed {
            error: JobError {
                code: "unsupported_schema",
                message: "Versi protokol backend tidak cocok.".to_string(),
            },
        };
    }

    match &request.command {
        Command::MeasureBounds { points_mm } => match bounds::measure_bounds(points_mm) {
            Ok(result) => Outcome::Succeeded {
                result: JobResult::Bounds(result),
            },
            Err(error) => Outcome::Failed { error },
        },
        Command::SolverStatus { solver_dir } => Outcome::Succeeded {
            result: JobResult::SolverStatus(solver_locator::capabilities(solver_dir.as_deref())),
        },
        Command::AnalyzeStress(input) => match analyzer::analyze_stress(input) {
            Ok(result) => Outcome::Succeeded {
                result: JobResult::StressAnalysis(Box::new(result)),
            },
            Err(error) => Outcome::Failed { error },
        },
        Command::RecomputeLifetime(input) => {
            let summary = lifetime::compute_lifetime_summary(
                &input.material,
                input.min_safety_factor,
                input.max_displacement_mm,
                &input.joints,
                input.lifetime_options.as_ref(),
            );
            Outcome::Succeeded {
                result: JobResult::Lifetime(summary),
            }
        }
    }
}
