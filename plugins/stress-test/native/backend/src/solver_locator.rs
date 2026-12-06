use crate::contract::SolverCapabilities;
use std::env;
use std::path::{Path, PathBuf};
use std::process::Command;

#[cfg(windows)]
use std::os::windows::process::CommandExt;

#[cfg(windows)]
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

#[derive(Debug, Clone)]
pub struct ResolvedSolver {
    pub solver_dir: PathBuf,
    pub gmsh_path: PathBuf,
    pub ccx_path: PathBuf,
}

fn find_exe_in_dir(dir: &Path, candidates: &[&str]) -> Option<PathBuf> {
    candidates
        .iter()
        .map(|name| dir.join(name))
        .find(|path| path.is_file())
}

fn find_exe_on_path(candidates: &[&str]) -> Option<PathBuf> {
    let path_var = env::var_os("PATH")?;
    for dir in env::split_paths(&path_var) {
        if let Some(found) = find_exe_in_dir(&dir, candidates) {
            return Some(found);
        }
    }
    None
}

fn default_solver_dir() -> Option<PathBuf> {
    env::var_os("LOCALAPPDATA")
        .map(PathBuf::from)
        .map(|base| base.join("Luciansvon").join("StressTest").join("solver"))
}

pub fn resolve_solver(
    explicit_dir: Option<&str>,
) -> Result<ResolvedSolver, Box<SolverCapabilities>> {
    let gmsh_names = ["gmsh.exe", "gmsh"];
    let ccx_names = ["ccx.exe", "ccx_i4_static.exe", "ccx"];

    if let Some(raw) = explicit_dir.map(str::trim).filter(|s| !s.is_empty()) {
        let dir = PathBuf::from(raw);
        let gmsh = find_exe_in_dir(&dir, &gmsh_names);
        let ccx = find_exe_in_dir(&dir, &ccx_names);
        return match (gmsh, ccx) {
            (Some(gmsh_path), Some(ccx_path)) => Ok(ResolvedSolver {
                solver_dir: dir,
                gmsh_path,
                ccx_path,
            }),
            (gmsh, ccx) => {
                let mut missing = Vec::new();
                if gmsh.is_none() {
                    missing.push("gmsh.exe".to_string());
                }
                if ccx.is_none() {
                    missing.push("ccx.exe".to_string());
                }
                Err(Box::new(SolverCapabilities {
                    available: false,
                    solver_dir: Some(dir.to_string_lossy().into_owned()),
                    gmsh_path: gmsh.map(|p| p.to_string_lossy().into_owned()),
                    gmsh_version: None,
                    ccx_path: ccx.map(|p| p.to_string_lossy().into_owned()),
                    ccx_version: None,
                    missing,
                }))
            }
        };
    }

    let mut search_dirs = Vec::new();
    if let Some(env_dir) = env::var_os("BIMA_STRESSTEST_SOLVER_DIR") {
        let p = PathBuf::from(env_dir);
        if !p.as_os_str().is_empty() {
            search_dirs.push(p);
        }
    }
    if let Some(def) = default_solver_dir() {
        search_dirs.push(def);
    }

    let mut gmsh_found = None;
    let mut ccx_found = None;
    let mut primary_dir = search_dirs.first().cloned();

    for dir in &search_dirs {
        if gmsh_found.is_none() {
            gmsh_found = find_exe_in_dir(dir, &gmsh_names);
        }
        if ccx_found.is_none() {
            ccx_found = find_exe_in_dir(dir, &ccx_names);
        }
        if gmsh_found.is_some() && ccx_found.is_some() {
            primary_dir = Some(dir.clone());
            break;
        }
    }

    if gmsh_found.is_none() {
        gmsh_found = find_exe_on_path(&gmsh_names);
    }
    if ccx_found.is_none() {
        ccx_found = find_exe_on_path(&ccx_names);
    }

    match (gmsh_found, ccx_found) {
        (Some(gmsh_path), Some(ccx_path)) => Ok(ResolvedSolver {
            solver_dir: primary_dir.unwrap_or_else(|| {
                gmsh_path
                    .parent()
                    .map(Path::to_path_buf)
                    .unwrap_or_default()
            }),
            gmsh_path,
            ccx_path,
        }),
        (gmsh, ccx) => {
            let mut missing = Vec::new();
            if gmsh.is_none() {
                missing.push("gmsh.exe".to_string());
            }
            if ccx.is_none() {
                missing.push("ccx.exe".to_string());
            }
            Err(Box::new(SolverCapabilities {
                available: false,
                solver_dir: primary_dir.map(|p| p.to_string_lossy().into_owned()),
                gmsh_path: gmsh.map(|p| p.to_string_lossy().into_owned()),
                gmsh_version: None,
                ccx_path: ccx.map(|p| p.to_string_lossy().into_owned()),
                ccx_version: None,
                missing,
            }))
        }
    }
}

fn probe_command(exe: &Path, arg: &str) -> Option<String> {
    let mut cmd = Command::new(exe);
    cmd.arg(arg)
        .env("OMP_NUM_THREADS", "1")
        .env("OPENBLAS_NUM_THREADS", "1");
    #[cfg(windows)]
    cmd.creation_flags(CREATE_NO_WINDOW);
    let output = cmd.output().ok()?;
    let combined = format!(
        "{}\n{}",
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
    let first = combined
        .lines()
        .map(str::trim)
        .find(|line| !line.is_empty())?;
    Some(first.to_string())
}

pub fn probe_gmsh_version(exe: &Path) -> Option<String> {
    probe_command(exe, "--version")
}

pub fn probe_ccx_version(exe: &Path) -> Option<String> {
    let line = probe_command(exe, "-v")?;
    if let Some(idx) = line.rfind("Version ") {
        return Some(line[idx + "Version ".len()..].trim().to_string());
    }
    Some(line)
}

pub fn capabilities(explicit_dir: Option<&str>) -> SolverCapabilities {
    match resolve_solver(explicit_dir) {
        Ok(resolved) => SolverCapabilities {
            available: true,
            solver_dir: Some(resolved.solver_dir.to_string_lossy().into_owned()),
            gmsh_version: probe_gmsh_version(&resolved.gmsh_path),
            ccx_version: probe_ccx_version(&resolved.ccx_path),
            gmsh_path: Some(resolved.gmsh_path.to_string_lossy().into_owned()),
            ccx_path: Some(resolved.ccx_path.to_string_lossy().into_owned()),
            missing: Vec::new(),
        },
        Err(missing_caps) => *missing_caps,
    }
}
