use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use std::io::Read;
use std::path::Path;
use std::process::{Command as ProcessCommand, Stdio};
use std::thread;
use std::time::{Duration, Instant};

#[cfg(target_os = "windows")]
use std::os::windows::process::CommandExt;

#[cfg(target_os = "windows")]
const CREATE_NO_WINDOW: u32 = 0x0800_0000;
const MAX_CLI_CAPTURE_BYTES: usize = 4 * 1024 * 1024;

pub const SCHEMA_VERSION: u32 = 1;
pub const MAX_MESSAGE_BYTES: usize = 32 * 1024 * 1024;
pub const MAX_TRIANGLES: usize = 100_000;
pub const MAX_QUERIES: usize = 100_000;

const COPLANAR_TOL: f64 = 1e-3;
const COPLANAR_DOT_MIN: f64 = 0.995;
const POINT_IN_TRI_EDGE_TOL: f64 = -1e-4;
const RAY_DET_EPS: f64 = 1e-11;
const RAY_BARY_EPS: f64 = 1e-6;
const RAY_T_EPS: f64 = 1e-5;
const RAY_AABB_PAD: f64 = 1e-4;
const COPLANAR_AABB_PAD: f64 = 0.02;
const TINY_EDGE_THRESHOLD: f64 = 1e-2;
const BVH_LEAF_MAX: usize = 8;
const BVH_MAX_DEPTH: usize = 32;

const RAY_DIRS: [[f64; 3]; 3] = [
    [0.577_350_269_189_625_7, 0.577_350_269_189_625_7, 0.577_350_269_189_625_7],
    [
        -0.731_055_264_552_647_8,
        0.487_370_176_368_431_85,
        0.477_370_176_368_431_85,
    ],
    [
        0.371_390_676_354_103_7,
        -0.557_086_014_531_155_6,
        0.742_781_352_708_207_4,
    ],
];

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
    ClassifyBoolean {
        a_mesh: MeshInput,
        b_mesh: MeshInput,
        a_queries: Vec<FaceQuery>,
        b_queries: Vec<FaceQuery>,
    },
    CaptureCli {
        exe_path: String,
        args: Vec<String>,
        working_dir: String,
        timeout_ms: u64,
    },
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct MeshInput {
    pub triangles: Vec<[f64; 12]>,
    pub bounds: Option<[[f64; 3]; 2]>,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct FaceQuery {
    pub face_id: u32,
    pub point: [f64; 3],
    pub normal: [f64; 3],
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum FaceClass {
    Inside,
    Outside,
    CoplanarSame,
    CoplanarOpp,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct FaceClassification {
    pub face_id: u32,
    pub classification: FaceClass,
}

#[derive(Debug, Serialize)]
pub struct ClassifyResult {
    pub a_classes: Vec<FaceClassification>,
    pub b_classes: Vec<FaceClassification>,
    pub compute_ms: f64,
}

#[derive(Debug, Serialize)]
pub struct CliCaptureResult {
    pub exit_code: Option<i32>,
    pub stdout: String,
    pub stderr: String,
    pub timed_out: bool,
}

#[derive(Debug, Serialize)]
#[serde(untagged)]
pub enum SolveResult {
    Boolean(ClassifyResult),
    Cli(CliCaptureResult),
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
    Succeeded { result: SolveResult },
    Failed { error: JobError },
}

#[derive(Debug, PartialEq, Eq, Serialize)]
pub struct JobError {
    pub code: &'static str,
    pub message: &'static str,
}

#[derive(Debug, Clone, Copy)]
struct Triangle {
    orig_idx: usize,
    v0: [f64; 3],
    v1: [f64; 3],
    v2: [f64; 3],
    normal: [f64; 3],
    centroid: [f64; 3],
    ray_min: [f64; 3],
    ray_max: [f64; 3],
    cop_min: [f64; 3],
    cop_max: [f64; 3],
}

#[derive(Debug, Clone, Copy)]
enum NodeKind {
    Leaf { start: usize, len: usize },
    Branch { left: usize, right: usize },
}

#[derive(Debug, Clone, Copy)]
struct BvhNode {
    ray_min: [f64; 3],
    ray_max: [f64; 3],
    cop_min: [f64; 3],
    cop_max: [f64; 3],
    kind: NodeKind,
}

pub struct MeshBvh {
    tris: Vec<Triangle>,
    indices: Vec<usize>,
    nodes: Vec<BvhNode>,
    fallback_coplanar: Vec<usize>,
    bounds: Option<[[f64; 3]; 2]>,
}

#[inline]
fn sub(a: [f64; 3], b: [f64; 3]) -> [f64; 3] {
    [a[0] - b[0], a[1] - b[1], a[2] - b[2]]
}

#[inline]
fn dot(a: [f64; 3], b: [f64; 3]) -> f64 {
    (a[0] * b[0]) + (a[1] * b[1]) + (a[2] * b[2])
}

#[inline]
fn cross(a: [f64; 3], b: [f64; 3]) -> [f64; 3] {
    [
        (a[1] * b[2]) - (a[2] * b[1]),
        (a[2] * b[0]) - (a[0] * b[2]),
        (a[0] * b[1]) - (a[1] * b[0]),
    ]
}

#[inline]
fn dist_sq(a: [f64; 3], b: [f64; 3]) -> f64 {
    let d = sub(a, b);
    dot(d, d)
}

#[inline]
fn aabb_contains(min: [f64; 3], max: [f64; 3], pt: [f64; 3]) -> bool {
    pt[0] >= min[0]
        && pt[0] <= max[0]
        && pt[1] >= min[1]
        && pt[1] <= max[1]
        && pt[2] >= min[2]
        && pt[2] <= max[2]
}

#[inline]
fn ray_intersects_aabb(orig: [f64; 3], inv_dir: [f64; 3], min: [f64; 3], max: [f64; 3]) -> bool {
    let mut tmin = 0.0_f64;
    let mut tmax = f64::INFINITY;
    for axis in 0..3 {
        let t1 = (min[axis] - orig[axis]) * inv_dir[axis];
        let t2 = (max[axis] - orig[axis]) * inv_dir[axis];
        let near = t1.min(t2);
        let far = t1.max(t2);
        tmin = tmin.max(near);
        tmax = tmax.min(far);
        if tmin > tmax {
            return false;
        }
    }
    tmax >= 0.0
}

#[inline]
fn point_in_triangle_3d(pt: [f64; 3], a: [f64; 3], b: [f64; 3], c: [f64; 3], normal: [f64; 3]) -> bool {
    let edges = [(a, b), (b, c), (c, a)];
    edges.iter().all(|&(p0, p1)| {
        let e = sub(p1, p0);
        let to_pt = sub(pt, p0);
        dot(cross(e, to_pt), normal) >= POINT_IN_TRI_EDGE_TOL
    })
}

#[inline]
fn ray_hits_triangle(orig: [f64; 3], dir: [f64; 3], tri: &Triangle) -> bool {
    let e1 = sub(tri.v1, tri.v0);
    let e2 = sub(tri.v2, tri.v0);
    let p = cross(dir, e2);
    let det = dot(e1, p);
    if det.abs() < RAY_DET_EPS {
        return false;
    }

    let inv_det = 1.0 / det;
    let tvec = sub(orig, tri.v0);
    let u = dot(tvec, p) * inv_det;
    if u < -RAY_BARY_EPS || u > 1.0 + RAY_BARY_EPS {
        return false;
    }

    let q = cross(tvec, e1);
    let v = dot(dir, q) * inv_det;
    if v < -RAY_BARY_EPS || (u + v) > 1.0 + RAY_BARY_EPS {
        return false;
    }

    let t = dot(e2, q) * inv_det;
    t > RAY_T_EPS
}

fn validate_mesh(mesh: &MeshInput) -> Result<(), JobError> {
    for tri in &mesh.triangles {
        if tri.iter().any(|value| !value.is_finite()) {
            return Err(JobError {
                code: "invalid_coordinate",
                message: "Koordinat segitiga harus berupa angka finite.",
            });
        }
    }
    if let Some(bounds) = mesh.bounds {
        for corner in bounds {
            if corner.iter().any(|value| !value.is_finite()) {
                return Err(JobError {
                    code: "invalid_bounds",
                    message: "Batas kotak mesh harus berupa angka finite.",
                });
            }
        }
    }
    Ok(())
}

fn validate_queries(queries: &[FaceQuery]) -> Result<(), JobError> {
    let mut seen = HashSet::with_capacity(queries.len());
    for q in queries {
        if !seen.insert(q.face_id) {
            return Err(JobError {
                code: "duplicate_face_id",
                message: "Setiap query harus memiliki face_id yang unik.",
            });
        }
        if q.point.iter().any(|v| !v.is_finite()) || q.normal.iter().any(|v| !v.is_finite()) {
            return Err(JobError {
                code: "invalid_query",
                message: "Titik dan normal query harus berupa angka finite.",
            });
        }
    }
    Ok(())
}

impl MeshBvh {
    pub fn build(mesh: &MeshInput) -> Self {
        let mut tris = Vec::with_capacity(mesh.triangles.len());
        let mut fallback_coplanar = Vec::new();
        let tiny_sq = TINY_EDGE_THRESHOLD * TINY_EDGE_THRESHOLD;

        for (orig_idx, raw) in mesh.triangles.iter().enumerate() {
            let v0 = [raw[0], raw[1], raw[2]];
            let v1 = [raw[3], raw[4], raw[5]];
            let v2 = [raw[6], raw[7], raw[8]];
            let normal = [raw[9], raw[10], raw[11]];
            let min = [
                v0[0].min(v1[0]).min(v2[0]),
                v0[1].min(v1[1]).min(v2[1]),
                v0[2].min(v1[2]).min(v2[2]),
            ];
            let max = [
                v0[0].max(v1[0]).max(v2[0]),
                v0[1].max(v1[1]).max(v2[1]),
                v0[2].max(v1[2]).max(v2[2]),
            ];
            let ray_min = [
                min[0] - RAY_AABB_PAD,
                min[1] - RAY_AABB_PAD,
                min[2] - RAY_AABB_PAD,
            ];
            let ray_max = [
                max[0] + RAY_AABB_PAD,
                max[1] + RAY_AABB_PAD,
                max[2] + RAY_AABB_PAD,
            ];
            let cop_min = [
                min[0] - COPLANAR_AABB_PAD,
                min[1] - COPLANAR_AABB_PAD,
                min[2] - COPLANAR_AABB_PAD,
            ];
            let cop_max = [
                max[0] + COPLANAR_AABB_PAD,
                max[1] + COPLANAR_AABB_PAD,
                max[2] + COPLANAR_AABB_PAD,
            ];
            let centroid = [
                (v0[0] + v1[0] + v2[0]) / 3.0,
                (v0[1] + v1[1] + v2[1]) / 3.0,
                (v0[2] + v1[2] + v2[2]) / 3.0,
            ];
            if dist_sq(v0, v1) < tiny_sq || dist_sq(v1, v2) < tiny_sq || dist_sq(v2, v0) < tiny_sq
            {
                fallback_coplanar.push(orig_idx);
            }
            tris.push(Triangle {
                orig_idx,
                v0,
                v1,
                v2,
                normal,
                centroid,
                ray_min,
                ray_max,
                cop_min,
                cop_max,
            });
        }

        let mut indices: Vec<usize> = (0..tris.len()).collect();
        let mut nodes = Vec::with_capacity((tris.len() / 4).max(1) * 2);
        if !indices.is_empty() {
            Self::build_node(&tris, &mut indices, &mut nodes, 0, tris.len(), 0);
        }

        Self {
            tris,
            indices,
            nodes,
            fallback_coplanar,
            bounds: mesh.bounds,
        }
    }

    fn compute_node_bounds(
        tris: &[Triangle],
        indices: &[usize],
        start: usize,
        end: usize,
    ) -> ([f64; 3], [f64; 3], [f64; 3], [f64; 3]) {
        let first = &tris[indices[start]];
        let mut rmin = first.ray_min;
        let mut rmax = first.ray_max;
        let mut cmin = first.cop_min;
        let mut cmax = first.cop_max;
        for &tri_idx in &indices[(start + 1)..end] {
            let t = &tris[tri_idx];
            for axis in 0..3 {
                rmin[axis] = rmin[axis].min(t.ray_min[axis]);
                rmax[axis] = rmax[axis].max(t.ray_max[axis]);
                cmin[axis] = cmin[axis].min(t.cop_min[axis]);
                cmax[axis] = cmax[axis].max(t.cop_max[axis]);
            }
        }
        (rmin, rmax, cmin, cmax)
    }

    fn build_node(
        tris: &[Triangle],
        indices: &mut [usize],
        nodes: &mut Vec<BvhNode>,
        start: usize,
        end: usize,
        depth: usize,
    ) -> usize {
        let len = end - start;
        let (ray_min, ray_max, cop_min, cop_max) =
            Self::compute_node_bounds(tris, indices, start, end);
        let node_idx = nodes.len();
        nodes.push(BvhNode {
            ray_min,
            ray_max,
            cop_min,
            cop_max,
            kind: NodeKind::Leaf { start, len },
        });

        if len <= BVH_LEAF_MAX || depth >= BVH_MAX_DEPTH {
            return node_idx;
        }

        let mut cent_min = tris[indices[start]].centroid;
        let mut cent_max = cent_min;
        for &tri_idx in &indices[(start + 1)..end] {
            let c = tris[tri_idx].centroid;
            for axis in 0..3 {
                cent_min[axis] = cent_min[axis].min(c[axis]);
                cent_max[axis] = cent_max[axis].max(c[axis]);
            }
        }
        let ext = [
            cent_max[0] - cent_min[0],
            cent_max[1] - cent_min[1],
            cent_max[2] - cent_min[2],
        ];
        let axis = if ext[0] >= ext[1] && ext[0] >= ext[2] {
            0
        } else if ext[1] >= ext[2] {
            1
        } else {
            2
        };

        if ext[axis] <= 1e-12 {
            return node_idx;
        }

        let mid = start + (len / 2);
        indices[start..end].select_nth_unstable_by(mid - start, |&a, &b| {
            tris[a].centroid[axis].total_cmp(&tris[b].centroid[axis])
        });

        let left = Self::build_node(tris, indices, nodes, start, mid, depth + 1);
        let right = Self::build_node(tris, indices, nodes, mid, end, depth + 1);
        nodes[node_idx].kind = NodeKind::Branch { left, right };
        node_idx
    }

    fn classify_coplanar(&self, pt: [f64; 3], fn_normal: [f64; 3]) -> Option<FaceClass> {
        if self.nodes.is_empty() {
            return None;
        }

        let mut best: Option<(usize, FaceClass)> = None;

        let mut check_tri = |tri: &Triangle| {
            if let Some((best_idx, _)) = best
                && tri.orig_idx >= best_idx
            {
                return;
            }
            let tn = tri.normal;
            let d = dot(fn_normal, tn);
            if d.abs() < COPLANAR_DOT_MIN {
                return;
            }
            let dist = dot(sub(pt, tri.v0), tn).abs();
            if dist > COPLANAR_TOL {
                return;
            }
            if !point_in_triangle_3d(pt, tri.v0, tri.v1, tri.v2, tn) {
                return;
            }
            let cls = if d >= 0.0 {
                FaceClass::CoplanarSame
            } else {
                FaceClass::CoplanarOpp
            };
            best = Some((tri.orig_idx, cls));
        };

        for &tri_idx in &self.fallback_coplanar {
            check_tri(&self.tris[tri_idx]);
        }

        let mut stack = [0_usize; 64];
        let mut sp = 0_usize;
        if aabb_contains(self.nodes[0].cop_min, self.nodes[0].cop_max, pt) {
            stack[0] = 0;
            sp = 1;
        }

        while sp > 0 {
            sp -= 1;
            let node = &self.nodes[stack[sp]];
            match node.kind {
                NodeKind::Leaf { start, len } => {
                    for &tri_idx in &self.indices[start..(start + len)] {
                        let tri = &self.tris[tri_idx];
                        if aabb_contains(tri.cop_min, tri.cop_max, pt) {
                            check_tri(tri);
                        }
                    }
                }
                NodeKind::Branch { left, right } => {
                    if sp + 2 <= stack.len() {
                        if aabb_contains(self.nodes[left].cop_min, self.nodes[left].cop_max, pt) {
                            stack[sp] = left;
                            sp += 1;
                        }
                        if aabb_contains(self.nodes[right].cop_min, self.nodes[right].cop_max, pt) {
                            stack[sp] = right;
                            sp += 1;
                        }
                    }
                }
            }
        }

        best.map(|(_, cls)| cls)
    }

    fn point_in_triangles(&self, pt: [f64; 3]) -> bool {
        if self.nodes.is_empty() {
            return false;
        }
        if let Some([bmin, bmax]) = self.bounds
            && (pt[0] < bmin[0] - COPLANAR_TOL
                || pt[0] > bmax[0] + COPLANAR_TOL
                || pt[1] < bmin[1] - COPLANAR_TOL
                || pt[1] > bmax[1] + COPLANAR_TOL
                || pt[2] < bmin[2] - COPLANAR_TOL
                || pt[2] > bmax[2] + COPLANAR_TOL)
        {
            return false;
        }

        let mut odd_votes = 0_u8;
        let mut stack = [0_usize; 64];

        for &dir in &RAY_DIRS {
            let inv_dir = [1.0 / dir[0], 1.0 / dir[1], 1.0 / dir[2]];
            let mut hits = 0_usize;
            let mut sp = 0_usize;
            if ray_intersects_aabb(pt, inv_dir, self.nodes[0].ray_min, self.nodes[0].ray_max) {
                stack[0] = 0;
                sp = 1;
            }

            while sp > 0 {
                sp -= 1;
                let node = &self.nodes[stack[sp]];
                match node.kind {
                    NodeKind::Leaf { start, len } => {
                        for &tri_idx in &self.indices[start..(start + len)] {
                            let tri = &self.tris[tri_idx];
                            if ray_intersects_aabb(pt, inv_dir, tri.ray_min, tri.ray_max)
                                && ray_hits_triangle(pt, dir, tri)
                            {
                                hits += 1;
                            }
                        }
                    }
                    NodeKind::Branch { left, right } => {
                        if sp + 2 <= stack.len() {
                            if ray_intersects_aabb(
                                pt,
                                inv_dir,
                                self.nodes[left].ray_min,
                                self.nodes[left].ray_max,
                            ) {
                                stack[sp] = left;
                                sp += 1;
                            }
                            if ray_intersects_aabb(
                                pt,
                                inv_dir,
                                self.nodes[right].ray_min,
                                self.nodes[right].ray_max,
                            ) {
                                stack[sp] = right;
                                sp += 1;
                            }
                        }
                    }
                }
            }

            if hits % 2 == 1 {
                odd_votes += 1;
            }
        }

        odd_votes >= 2
    }

    pub fn classify(&self, query: &FaceQuery) -> FaceClass {
        if let Some(cls) = self.classify_coplanar(query.point, query.normal) {
            return cls;
        }
        if self.point_in_triangles(query.point) {
            FaceClass::Inside
        } else {
            FaceClass::Outside
        }
    }
}

pub fn classify_boolean(
    a_mesh: &MeshInput,
    b_mesh: &MeshInput,
    a_queries: &[FaceQuery],
    b_queries: &[FaceQuery],
) -> Result<ClassifyResult, JobError> {
    if a_mesh.triangles.len() + b_mesh.triangles.len() > MAX_TRIANGLES {
        return Err(JobError {
            code: "too_many_triangles",
            message: "Jumlah segitiga gabungan melebihi batas 100.000 segitiga.",
        });
    }
    if a_queries.len() + b_queries.len() > MAX_QUERIES {
        return Err(JobError {
            code: "too_many_queries",
            message: "Jumlah query bidang gabungan melebihi batas 100.000 bidang.",
        });
    }

    validate_mesh(a_mesh)?;
    validate_mesh(b_mesh)?;
    validate_queries(a_queries)?;
    validate_queries(b_queries)?;

    let started = Instant::now();
    let b_bvh = MeshBvh::build(b_mesh);
    let a_bvh = MeshBvh::build(a_mesh);

    let a_classes = a_queries
        .iter()
        .map(|q| FaceClassification {
            face_id: q.face_id,
            classification: b_bvh.classify(q),
        })
        .collect();

    let b_classes = b_queries
        .iter()
        .map(|q| FaceClassification {
            face_id: q.face_id,
            classification: a_bvh.classify(q),
        })
        .collect();

    let compute_ms = started.elapsed().as_secs_f64() * 1000.0;
    Ok(ClassifyResult {
        a_classes,
        b_classes,
        compute_ms,
    })
}

fn read_stream_capped<R: Read>(pipe: Option<R>) -> Vec<u8> {
    let mut buf = Vec::new();
    if let Some(mut handle) = pipe {
        let mut chunk = [0u8; 16_384];
        while let Ok(n) = handle.read(&mut chunk) {
            if n == 0 {
                break;
            }
            let rem = (MAX_CLI_CAPTURE_BYTES + 1).saturating_sub(buf.len());
            if rem == 0 {
                continue;
            }
            buf.extend_from_slice(&chunk[..n.min(rem)]);
        }
    }
    buf
}

fn capture_cli_subprocess(
    exe_path: &str,
    args: &[String],
    working_dir: &str,
    timeout_ms: u64,
) -> Result<CliCaptureResult, JobError> {
    let exe = Path::new(exe_path);
    let file_name = exe
        .file_name()
        .and_then(|s| s.to_str())
        .map(|s| s.to_ascii_lowercase())
        .unwrap_or_default();
    if !exe.is_file() || !matches!(file_name.as_str(), "forma.exe" | "forma") {
        return Err(JobError {
            code: "invalid_executable",
            message: "Executable CLI tidak diizinkan atau tidak ditemukan.",
        });
    }

    let work_dir = Path::new(working_dir);
    if !work_dir.is_dir() {
        return Err(JobError {
            code: "invalid_working_dir",
            message: "Direktori kerja subprocess tidak ditemukan.",
        });
    }

    let mut cmd = ProcessCommand::new(exe);
    cmd.args(args)
        .current_dir(work_dir)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    #[cfg(target_os = "windows")]
    cmd.creation_flags(CREATE_NO_WINDOW);

    let mut child = cmd.spawn().map_err(|_| JobError {
        code: "spawn_failed",
        message: "Gagal menjalankan executable CLI eksternal.",
    })?;

    let stdout_pipe = child.stdout.take();
    let stderr_pipe = child.stderr.take();
    let t_out = thread::spawn(move || read_stream_capped(stdout_pipe));
    let t_err = thread::spawn(move || read_stream_capped(stderr_pipe));

    let clamped_ms = timeout_ms.clamp(100, 120_000);
    let deadline = Instant::now() + Duration::from_millis(clamped_ms);
    let mut timed_out = false;
    let status = loop {
        match child.try_wait() {
            Ok(Some(st)) => break Some(st),
            Ok(None) => {
                if Instant::now() >= deadline {
                    timed_out = true;
                    let _ = child.kill();
                    break child.wait().ok();
                }
                thread::sleep(Duration::from_millis(2));
            }
            Err(_) => break None,
        }
    };

    if timed_out {
        // shortcut: a killed CLI can leave descendants holding the pipes open; detaching the readers avoids an unbounded join.
        return Ok(CliCaptureResult {
            exit_code: status.and_then(|s| s.code()),
            stdout: String::new(),
            stderr: String::new(),
            timed_out: true,
        });
    }

    let out_bytes = t_out.join().unwrap_or_default();
    let err_bytes = t_err.join().unwrap_or_default();
    if out_bytes.len() > MAX_CLI_CAPTURE_BYTES || err_bytes.len() > MAX_CLI_CAPTURE_BYTES {
        return Err(JobError {
            code: "output_too_large",
            message: "Keluaran teks CLI melebihi batas ukuran aman.",
        });
    }

    Ok(CliCaptureResult {
        exit_code: status.and_then(|s| s.code()),
        stdout: String::from_utf8_lossy(&out_bytes).into_owned(),
        stderr: String::from_utf8_lossy(&err_bytes).into_owned(),
        timed_out,
    })
}

pub fn solve(request: &Request) -> Outcome {
    if request.schema_version != SCHEMA_VERSION {
        return Outcome::Failed {
            error: JobError {
                code: "unsupported_schema",
                message: "Versi protokol kernel Boolean tidak cocok.",
            },
        };
    }

    match &request.command {
        Command::ClassifyBoolean {
            a_mesh,
            b_mesh,
            a_queries,
            b_queries,
        } => match classify_boolean(a_mesh, b_mesh, a_queries, b_queries) {
            Ok(result) => Outcome::Succeeded {
                result: SolveResult::Boolean(result),
            },
            Err(error) => Outcome::Failed { error },
        },
        Command::CaptureCli {
            exe_path,
            args,
            working_dir,
            timeout_ms,
        } => match capture_cli_subprocess(exe_path, args, working_dir, *timeout_ms) {
            Ok(result) => Outcome::Succeeded {
                result: SolveResult::Cli(result),
            },
            Err(error) => Outcome::Failed { error },
        },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn unit_cube_mesh() -> MeshInput {
        let p = [
            [0.0, 0.0, 0.0],
            [1.0, 0.0, 0.0],
            [1.0, 1.0, 0.0],
            [0.0, 1.0, 0.0],
            [0.0, 0.0, 1.0],
            [1.0, 0.0, 1.0],
            [1.0, 1.0, 1.0],
            [0.0, 1.0, 1.0],
        ];
        let raw_tris = [
            ([p[0], p[2], p[1]], [0.0, 0.0, -1.0]),
            ([p[0], p[3], p[2]], [0.0, 0.0, -1.0]),
            ([p[4], p[5], p[6]], [0.0, 0.0, 1.0]),
            ([p[4], p[6], p[7]], [0.0, 0.0, 1.0]),
            ([p[0], p[1], p[5]], [0.0, -1.0, 0.0]),
            ([p[0], p[5], p[4]], [0.0, -1.0, 0.0]),
            ([p[2], p[3], p[7]], [0.0, 1.0, 0.0]),
            ([p[2], p[7], p[6]], [0.0, 1.0, 0.0]),
            ([p[0], p[4], p[7]], [-1.0, 0.0, 0.0]),
            ([p[0], p[7], p[3]], [-1.0, 0.0, 0.0]),
            ([p[1], p[2], p[6]], [1.0, 0.0, 0.0]),
            ([p[1], p[6], p[5]], [1.0, 0.0, 0.0]),
        ];
        let triangles = raw_tris
            .into_iter()
            .map(|([a, b, c], n)| [a[0], a[1], a[2], b[0], b[1], b[2], c[0], c[1], c[2], n[0], n[1], n[2]])
            .collect();
        MeshInput {
            triangles,
            bounds: Some([[0.0, 0.0, 0.0], [1.0, 1.0, 1.0]]),
        }
    }

    fn normalize(v: [f64; 3]) -> [f64; 3] {
        let len = (v[0] * v[0] + v[1] * v[1] + v[2] * v[2]).sqrt();
        if len <= 1e-12 {
            [0.0, 0.0, 1.0]
        } else {
            [v[0] / len, v[1] / len, v[2] / len]
        }
    }

    fn cylinder_mesh(radial_segments: usize, height_rings: usize) -> MeshInput {
        let r = 10.0;
        let h = 20.0;
        let mut tris = Vec::new();
        let mut ring_pts = Vec::with_capacity(height_rings + 1);
        for iz in 0..=height_rings {
            let z = h * (iz as f64) / (height_rings as f64);
            let mut ring = Vec::with_capacity(radial_segments);
            for ia in 0..radial_segments {
                let ang = 2.0 * std::f64::consts::PI * (ia as f64) / (radial_segments as f64);
                ring.push([r * ang.cos(), r * ang.sin(), z]);
            }
            ring_pts.push(ring);
        }

        let push_tri = |tris: &mut Vec<[f64; 12]>, a: [f64; 3], b: [f64; 3], c: [f64; 3]| {
            let n = normalize(cross(sub(b, a), sub(c, a)));
            tris.push([a[0], a[1], a[2], b[0], b[1], b[2], c[0], c[1], c[2], n[0], n[1], n[2]]);
        };

        for iz in 0..height_rings {
            for ia in 0..radial_segments {
                let next = (ia + 1) % radial_segments;
                let a = ring_pts[iz][ia];
                let b = ring_pts[iz][next];
                let c = ring_pts[iz + 1][next];
                let d = ring_pts[iz + 1][ia];
                push_tri(&mut tris, a, b, c);
                push_tri(&mut tris, a, c, d);
            }
        }
        let bot_center = [0.0, 0.0, 0.0];
        let top_center = [0.0, 0.0, h];
        for ia in 0..radial_segments {
            let next = (ia + 1) % radial_segments;
            push_tri(&mut tris, bot_center, ring_pts[0][next], ring_pts[0][ia]);
            push_tri(
                &mut tris,
                top_center,
                ring_pts[height_rings][ia],
                ring_pts[height_rings][next],
            );
        }

        MeshInput {
            triangles: tris,
            bounds: Some([[-r, -r, 0.0], [r, r, h]]),
        }
    }

    fn brute_force_classify(mesh: &MeshInput, query: &FaceQuery) -> FaceClass {
        for raw in &mesh.triangles {
            let v0 = [raw[0], raw[1], raw[2]];
            let v1 = [raw[3], raw[4], raw[5]];
            let v2 = [raw[6], raw[7], raw[8]];
            let tn = [raw[9], raw[10], raw[11]];
            let d = dot(query.normal, tn);
            if d.abs() < COPLANAR_DOT_MIN {
                continue;
            }
            let dist = dot(sub(query.point, v0), tn).abs();
            if dist > COPLANAR_TOL {
                continue;
            }
            if point_in_triangle_3d(query.point, v0, v1, v2, tn) {
                return if d >= 0.0 {
                    FaceClass::CoplanarSame
                } else {
                    FaceClass::CoplanarOpp
                };
            }
        }

        if let Some([bmin, bmax]) = mesh.bounds
            && (query.point[0] < bmin[0] - COPLANAR_TOL
                || query.point[0] > bmax[0] + COPLANAR_TOL
                || query.point[1] < bmin[1] - COPLANAR_TOL
                || query.point[1] > bmax[1] + COPLANAR_TOL
                || query.point[2] < bmin[2] - COPLANAR_TOL
                || query.point[2] > bmax[2] + COPLANAR_TOL)
        {
            return FaceClass::Outside;
        }

        let mut odd_votes = 0_u8;
        for &dir in &RAY_DIRS {
            let mut hits = 0_usize;
            for raw in &mesh.triangles {
                let tri = Triangle {
                    orig_idx: 0,
                    v0: [raw[0], raw[1], raw[2]],
                    v1: [raw[3], raw[4], raw[5]],
                    v2: [raw[6], raw[7], raw[8]],
                    normal: [raw[9], raw[10], raw[11]],
                    centroid: [0.0; 3],
                    ray_min: [0.0; 3],
                    ray_max: [0.0; 3],
                    cop_min: [0.0; 3],
                    cop_max: [0.0; 3],
                };
                if ray_hits_triangle(query.point, dir, &tri) {
                    hits += 1;
                }
            }
            if hits % 2 == 1 {
                odd_votes += 1;
            }
        }

        if odd_votes >= 2 {
            FaceClass::Inside
        } else {
            FaceClass::Outside
        }
    }

    #[test]
    fn classifies_cube_inside_outside_and_coplanar_variants() {
        let cube = unit_cube_mesh();
        let queries = vec![
            FaceQuery {
                face_id: 1,
                point: [0.5, 0.5, 0.5],
                normal: [0.0, 0.0, 1.0],
            },
            FaceQuery {
                face_id: 2,
                point: [1.5, 0.5, 0.5],
                normal: [0.0, 0.0, 1.0],
            },
            FaceQuery {
                face_id: 3,
                point: [0.5, 0.5, 1.0],
                normal: [0.0, 0.0, 1.0],
            },
            FaceQuery {
                face_id: 4,
                point: [0.5, 0.5, 1.0],
                normal: [0.0, 0.0, -1.0],
            },
        ];

        let bvh = MeshBvh::build(&cube);
        assert_eq!(bvh.classify(&queries[0]), FaceClass::Inside);
        assert_eq!(bvh.classify(&queries[1]), FaceClass::Outside);
        assert_eq!(bvh.classify(&queries[2]), FaceClass::CoplanarSame);
        assert_eq!(bvh.classify(&queries[3]), FaceClass::CoplanarOpp);
    }

    #[test]
    fn bvh_matches_brute_force_on_cylinders_and_tiny_edge_fallback() {
        for (rad, rings) in [(25, 1), (100, 4)] {
            let mesh = cylinder_mesh(rad, rings);
            let bvh = MeshBvh::build(&mesh);
            let mut queries = Vec::new();
            for i in 0..32 {
                let ang = (i as f64) * 0.37;
                let rad_in = if i % 2 == 0 { 4.5 } else { 14.5 };
                let z = 2.0 + ((i % 8) as f64) * 2.0;
                queries.push(FaceQuery {
                    face_id: (i as u32) + 1,
                    point: [rad_in * ang.cos(), rad_in * ang.sin(), z],
                    normal: [0.0, 0.0, 1.0],
                });
            }
            queries.push(FaceQuery {
                face_id: 100,
                point: [3.0, 2.0, 20.0],
                normal: [0.0, 0.0, 1.0],
            });
            queries.push(FaceQuery {
                face_id: 101,
                point: [3.0, 2.0, 0.0],
                normal: [0.0, 0.0, 1.0],
            });

            for q in &queries {
                assert_eq!(bvh.classify(q), brute_force_classify(&mesh, q));
            }
        }

        // Tiny-edge triangle ordering parity test
        let tiny_mesh = MeshInput {
            triangles: vec![
                [
                    0.0, 0.0, 0.0, 0.002, 0.0, 0.0, 0.0, 0.002, 0.0, 0.0, 0.0, 1.0,
                ],
                [
                    0.0, 0.0, 0.0, 0.002, 0.0, 0.0, 0.0, 0.002, 0.0, 0.0, 0.0, -1.0,
                ],
            ],
            bounds: Some([[0.0, 0.0, 0.0], [0.002, 0.002, 0.0]]),
        };
        let bvh = MeshBvh::build(&tiny_mesh);
        let q = FaceQuery {
            face_id: 1,
            point: [0.0005, 0.0005, 0.0],
            normal: [0.0, 0.0, 1.0],
        };
        assert_eq!(bvh.classify(&q), FaceClass::CoplanarSame);
    }

    #[test]
    fn rejects_invalid_schema_nan_duplicate_ids_and_unknown_fields() {
        let cube = unit_cube_mesh();
        let req_bad_schema = Request {
            schema_version: 2,
            job_id: "0".repeat(32),
            command: Command::ClassifyBoolean {
                a_mesh: unit_cube_mesh(),
                b_mesh: cube,
                a_queries: vec![],
                b_queries: vec![],
            },
        };
        assert!(matches!(
            solve(&req_bad_schema),
            Outcome::Failed {
                error: JobError {
                    code: "unsupported_schema",
                    ..
                }
            }
        ));

        let nan_query = vec![FaceQuery {
            face_id: 1,
            point: [f64::NAN, 0.0, 0.0],
            normal: [0.0, 0.0, 1.0],
        }];
        let err_nan = classify_boolean(&unit_cube_mesh(), &unit_cube_mesh(), &nan_query, &[])
            .unwrap_err();
        assert_eq!(err_nan.code, "invalid_query");

        let dup_queries = vec![
            FaceQuery {
                face_id: 7,
                point: [0.5, 0.5, 0.5],
                normal: [0.0, 0.0, 1.0],
            },
            FaceQuery {
                face_id: 7,
                point: [0.2, 0.2, 0.2],
                normal: [0.0, 0.0, 1.0],
            },
        ];
        let err_dup = classify_boolean(&unit_cube_mesh(), &unit_cube_mesh(), &dup_queries, &[])
            .unwrap_err();
        assert_eq!(err_dup.code, "duplicate_face_id");

        assert!(
            serde_json::from_str::<FaceQuery>(
                r#"{"face_id":1,"point":[0,0,0],"normal":[0,0,1],"extra":1}"#
            )
            .is_err()
        );
    }

    #[test]
    fn capture_cli_rejects_disallowed_executable_and_missing_dir() {
        let req_bad_exe = Request {
            schema_version: SCHEMA_VERSION,
            job_id: "1".repeat(32),
            command: Command::CaptureCli {
                exe_path: std::env::current_exe()
                    .unwrap()
                    .to_string_lossy()
                    .into_owned(),
                args: vec![],
                working_dir: std::env::temp_dir().to_string_lossy().into_owned(),
                timeout_ms: 1000,
            },
        };
        assert!(matches!(
            solve(&req_bad_exe),
            Outcome::Failed {
                error: JobError {
                    code: "invalid_executable",
                    ..
                }
            }
        ));

        let fake_forma = std::env::temp_dir().join("forma.exe");
        let _ = std::fs::write(&fake_forma, b"");
        let req_bad_dir = Request {
            schema_version: SCHEMA_VERSION,
            job_id: "2".repeat(32),
            command: Command::CaptureCli {
                exe_path: fake_forma.to_string_lossy().into_owned(),
                args: vec![],
                working_dir: std::env::temp_dir()
                    .join("nonexistent_cadops_cli_dir_xyz")
                    .to_string_lossy()
                    .into_owned(),
                timeout_ms: 1000,
            },
        };
        let outcome = solve(&req_bad_dir);
        let _ = std::fs::remove_file(&fake_forma);
        assert!(matches!(
            outcome,
            Outcome::Failed {
                error: JobError {
                    code: "invalid_working_dir",
                    ..
                }
            }
        ));
    }
}
