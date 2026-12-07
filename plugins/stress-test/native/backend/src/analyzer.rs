use crate::JobError;
use crate::assembly::{prepare_assembly, validate_material_spec};
use crate::calculix::{CalculixRunConfig, run_calculix, run_calculix_assembly};
use crate::contract::{AnalysisResult, AnalyzeStressInput};
use crate::geometry::{ValidatedSolid, validate_solid, write_ascii_stl};
use crate::mesher::{generate_assembly_c3d10_mesh, generate_c3d10_mesh};
use crate::solver_locator::{probe_ccx_version, probe_gmsh_version, resolve_solver};
use std::env;
use std::fs;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

static JOB_SEQ: AtomicU64 = AtomicU64::new(1);

struct TempJobDir(PathBuf);

impl TempJobDir {
    fn create() -> Result<Self, JobError> {
        let base = env::temp_dir();
        let pid = std::process::id();
        let seq = JOB_SEQ.fetch_add(1, Ordering::Relaxed);
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let dir = base.join(format!("stresstest-fea-{pid}-{seq}-{nanos}"));
        fs::create_dir_all(&dir).map_err(|e| JobError {
            code: "ERR_SOLVER_IO",
            message: format!("Gagal membuat direktori kerja sementara: {e}"),
        })?;
        Ok(Self(dir))
    }
}

impl Drop for TempJobDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

pub fn analyze_stress(input: &AnalyzeStressInput) -> Result<AnalysisResult, JobError> {
    let started = Instant::now();
    let total_timeout = Duration::from_secs(input.solver_options.timeout_seconds.clamp(10, 600));

    if input.parts.is_empty() {
        validate_material_spec(&input.material, "utama")?;
        let solid = validate_solid(&input.geometry)?;

        let solver = resolve_solver(input.solver_dir.as_deref()).map_err(|missing| JobError {
            code: "ERR_SOLVER_NOT_INSTALLED",
            message: format!(
                "Mesin hitung ({}) belum terpasang. Klik Pasang Mesin Hitung atau arahkan ke folder solver portabel.",
                missing.missing.join(", ")
            ),
        })?;

        let job_dir = TempJobDir::create()?;
        let stl_path = job_dir.0.join("surface.stl");
        write_ascii_stl(&solid, &stl_path)?;

        let mesh_timeout = total_timeout
            .saturating_sub(started.elapsed())
            .max(Duration::from_secs(5));
        let mesh = generate_c3d10_mesh(
            &solver.gmsh_path,
            &job_dir.0,
            "surface.stl",
            &solid,
            &input.mesh_options,
            mesh_timeout,
        )?;

        let gmsh_ver =
            probe_gmsh_version(&solver.gmsh_path).unwrap_or_else(|| "unknown".to_string());
        let ccx_ver = probe_ccx_version(&solver.ccx_path).unwrap_or_else(|| "unknown".to_string());

        let ccx_timeout = total_timeout
            .saturating_sub(started.elapsed())
            .max(Duration::from_secs(5));
        let config = CalculixRunConfig {
            ccx_exe: &solver.ccx_path,
            workdir: &job_dir.0,
            gmsh_version: gmsh_ver,
            ccx_version: ccx_ver,
            timeout: ccx_timeout,
            started,
        };
        run_calculix(&config, input, &solid, &mesh)
    } else {
        let assembly = prepare_assembly(input)?;

        let solver = resolve_solver(input.solver_dir.as_deref()).map_err(|missing| JobError {
            code: "ERR_SOLVER_NOT_INSTALLED",
            message: format!(
                "Mesin hitung ({}) belum terpasang. Klik Pasang Mesin Hitung atau arahkan ke folder solver portabel.",
                missing.missing.join(", ")
            ),
        })?;

        let job_dir = TempJobDir::create()?;
        let solids: Vec<ValidatedSolid> =
            assembly.parts.iter().map(|p| p.solid.clone()).collect();
        let part_names: Vec<String> = assembly.parts.iter().map(|p| p.name.clone()).collect();
        let mesh = generate_assembly_c3d10_mesh(
            &solver.gmsh_path,
            &job_dir.0,
            &solids,
            &part_names,
            &input.mesh_options,
            started,
            total_timeout,
        )?;

        let gmsh_ver =
            probe_gmsh_version(&solver.gmsh_path).unwrap_or_else(|| "unknown".to_string());
        let ccx_ver = probe_ccx_version(&solver.ccx_path).unwrap_or_else(|| "unknown".to_string());

        let ccx_timeout = total_timeout
            .saturating_sub(started.elapsed())
            .max(Duration::from_secs(5));
        let config = CalculixRunConfig {
            ccx_exe: &solver.ccx_path,
            workdir: &job_dir.0,
            gmsh_version: gmsh_ver,
            ccx_version: ccx_ver,
            timeout: ccx_timeout,
            started,
        };
        run_calculix_assembly(&config, input, &assembly, &mesh)
    }
}
