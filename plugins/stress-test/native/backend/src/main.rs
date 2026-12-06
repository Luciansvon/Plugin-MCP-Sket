#![cfg_attr(target_os = "windows", windows_subsystem = "windows")]

use sketchup_plugin_backend::{MAX_MESSAGE_BYTES, Request, Response, SCHEMA_VERSION, solve};
use std::error::Error;
use std::fs::{File, OpenOptions};
use std::io::{self, Read, Write};
use std::path::Path;
use std::process::ExitCode;

fn run(input: &Path, output: &Path) -> Result<(), Box<dyn Error>> {
    let mut bytes = Vec::new();
    File::open(input)?
        .take(MAX_MESSAGE_BYTES as u64 + 1)
        .read_to_end(&mut bytes)?;
    if bytes.len() > MAX_MESSAGE_BYTES {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "request exceeds byte limit",
        )
        .into());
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
