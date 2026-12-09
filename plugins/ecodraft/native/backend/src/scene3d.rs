use crate::hlr::Occlusion;
use crate::model::{
    Curve, Mark, Measure, Point, Point3, Shape, Snapshot, bounds, cross, ellipse_point, lerp, sub,
    xy,
};
use serde::{Deserialize, Serialize};
use std::{
    collections::{HashMap, HashSet},
    f64::consts::TAU,
};

const EPS: f64 = 0.0001;

#[derive(Clone, Debug, Default, Deserialize, Serialize)]
#[serde(default)]
pub struct ViewSpec {
    pub kind: String,
    pub direction: Option<Point3>,
    pub cut: String,
    pub depth: Option<f64>,
    pub offset: f64,
    pub region: Option<[f64; 4]>,
    pub separation: f64,
    pub render: String,
    pub hardware: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub scene_id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub scene_name: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub camera_up: Option<Point3>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub perspective: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub camera_override: Option<bool>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct View {
    pub kind: String,
    pub title: String,
    pub bounds: [f64; 4],
    pub marks: Vec<Mark>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub snap_marks: Vec<Mark>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub raster: Option<crate::raster::RasterLayer>,
    pub spec: ViewSpec,
}

#[derive(Clone, Copy)]
struct Frame {
    right: Point3,
    up: Point3,
    eye: Point3,
    center: Point3,
    distance: f64,
    perspective: bool,
}

fn dot(a: Point3, b: Point3) -> f64 {
    a.iter().zip(b).map(|(x, y)| x * y).sum()
}

fn plus(a: Point3, b: Point3) -> Point3 {
    std::array::from_fn(|i| a[i] + b[i])
}

fn minus(a: Point3, b: Point3) -> Point3 {
    std::array::from_fn(|i| a[i] - b[i])
}

fn times(a: Point3, factor: f64) -> Point3 {
    a.map(|v| v * factor)
}

fn cross3(a: Point3, b: Point3) -> Point3 {
    [
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    ]
}

fn unit(v: Point3) -> Point3 {
    let length = dot(v, v).sqrt();
    if length > EPS {
        times(v, 1.0 / length)
    } else {
        [0.0, 0.0, 0.0]
    }
}

fn along(a: Point3, b: Point3, t: f64) -> Point3 {
    plus(a, times(minus(b, a), t))
}

fn scene_limits(scene: &Snapshot) -> (Point3, Point3) {
    let mut lo = [f64::INFINITY; 3];
    let mut hi = [f64::NEG_INFINITY; 3];
    let points = scene
        .segments
        .iter()
        .flat_map(|s| [s.a, s.b])
        .chain(scene.triangles.iter().flat_map(|t| t.points))
        .chain(scene.curves.iter().flat_map(|c| {
            [
                plus(c.center, c.u),
                minus(c.center, c.u),
                plus(c.center, c.v),
                minus(c.center, c.v),
            ]
        }));
    for p in points {
        for i in 0..3 {
            lo[i] = lo[i].min(p[i]);
            hi[i] = hi[i].max(p[i]);
        }
    }
    (lo, hi)
}

impl Frame {
    fn new(spec: &ViewSpec, scene: &Snapshot, lo: Point3, hi: Point3) -> Result<Self, &'static str> {
        let mut camera_up = spec.camera_up;
        let mut perspective = spec.perspective.unwrap_or(spec.kind == "perspective");
        let (eye, fixed_right) = match spec.kind.as_str() {
            "front" => ([0.0, -1.0, 0.0], Some([1.0, 0.0, 0.0])),
            "back" => ([0.0, 1.0, 0.0], Some([-1.0, 0.0, 0.0])),
            "right" => ([1.0, 0.0, 0.0], Some([0.0, 1.0, 0.0])),
            "left" => ([-1.0, 0.0, 0.0], Some([0.0, -1.0, 0.0])),
            "top" => ([0.0, 0.0, 1.0], Some([1.0, 0.0, 0.0])),
            "bottom" => ([0.0, 0.0, -1.0], Some([1.0, 0.0, 0.0])),
            "aux" => (
                spec.direction.ok_or("Tentukan arah pandang pembantu.")?,
                None,
            ),
            "axo" => ([1.0, -2.0, 1.4], None),
            "iso" | "exploded" | "perspective" => ([1.0, -1.0, 1.0], None),
            "section" => (spec.direction.unwrap_or([0.0, -1.0, 0.0]), None),
            "scene" => {
                let camera = spec
                    .scene_id
                    .as_deref()
                    .and_then(|id| scene.scenes.iter().find(|entry| entry.id == id))
                    .and_then(|entry| entry.camera.as_ref());
                let direction = spec
                    .direction
                    .or_else(|| camera.map(|item| item.direction))
                    .ok_or("Scene tidak mempunyai arah kamera.")?;
                if camera_up.is_none() {
                    camera_up = camera.and_then(|item| item.up);
                }
                if spec.perspective.is_none() {
                    perspective = camera.is_some_and(|item| item.perspective);
                }
                (direction, None)
            }
            _ => return Err("Jenis pandangan tidak dikenal."),
        };
        let eye = unit(eye);
        if eye == [0.0; 3] {
            return Err("Arah pandang harus mempunyai panjang.");
        }
        let right = fixed_right.unwrap_or_else(|| {
            let up_hint = camera_up
                .map(unit)
                .filter(|v| *v != [0.0; 3])
                .unwrap_or([0.0, 0.0, 1.0]);
            let horizontal = unit(cross3(up_hint, eye));
            if horizontal != [0.0; 3] {
                horizontal
            } else {
                let fallback = unit(cross3([0.0, 0.0, 1.0], eye));
                if fallback == [0.0; 3] {
                    [1.0, 0.0, 0.0]
                } else {
                    fallback
                }
            }
        });
        let span = minus(hi, lo);
        Ok(Self {
            right,
            eye,
            up: cross3(eye, right),
            center: along(lo, hi, 0.5),
            distance: (dot(span, span).sqrt() * 1.55).max(1.0),
            perspective,
        })
    }

    fn point(self, p: Point3) -> Point3 {
        if self.perspective {
            let p = minus(p, self.center);
            let reciprocal = 1.0 / (self.distance - dot(p, self.eye)).max(EPS);
            return [
                dot(p, self.right) * self.distance * reciprocal,
                dot(p, self.up) * self.distance * reciprocal,
                reciprocal * self.distance * 1000.0,
            ];
        }
        [dot(p, self.right), dot(p, self.up), dot(p, self.eye)]
    }
}

#[derive(Clone, Copy)]
struct Plane(Point3, f64);

impl Plane {
    fn eval(self, p: Point3) -> f64 {
        dot(self.0, p) + self.1
    }
    fn offset(self, amount: f64) -> Self {
        Self(self.0, self.1 - amount)
    }
    fn reverse(self) -> Self {
        Self(times(self.0, -1.0), -self.1)
    }
}

struct Region {
    gates: Vec<Plane>,
    cut: Option<Plane>,
}

fn regions(frame: Frame, scene: &Snapshot, spec: &ViewSpec) -> Result<Vec<Region>, &'static str> {
    if spec.kind != "section" {
        return Ok(vec![Region {
            gates: Vec::new(),
            cut: None,
        }]);
    }
    let plane = match (spec.depth, scene.plane) {
        (None, Some([a, b, c, d])) => {
            let normal = [a, b, c];
            let size = dot(normal, normal).sqrt();
            if size <= EPS {
                return Err("Section Plane tidak valid.");
            }
            let proposed = Plane(times(normal, 1.0 / size), d / size);
            if dot(proposed.0, frame.eye) < 0.0 {
                proposed.reverse()
            } else {
                proposed
            }
        }
        (depth, _) => Plane(
            frame.eye,
            -depth.unwrap_or_else(|| dot(frame.center, frame.eye)),
        ),
    };
    let middle = Plane(frame.right, -dot(frame.right, frame.center));
    let result = match spec.cut.as_str() {
        "" | "full" => vec![Region {
            gates: vec![],
            cut: Some(plane),
        }],
        "half" => vec![
            Region {
                gates: vec![middle],
                cut: None,
            },
            Region {
                gates: vec![middle.reverse()],
                cut: Some(plane),
            },
        ],
        "stepped" => vec![
            Region {
                gates: vec![middle],
                cut: Some(plane.offset(spec.offset)),
            },
            Region {
                gates: vec![middle.reverse()],
                cut: Some(plane),
            },
        ],
        "local" => {
            let center = frame.point(frame.center);
            let size = frame.distance * 0.12;
            let [x0, y0, x1, y1] = spec.region.unwrap_or([
                center[0] - size,
                center[1] - size,
                center[0] + size,
                center[1] + size,
            ]);
            if x0 >= x1 || y0 >= y1 {
                return Err("Batas potongan lokal harus mempunyai luas.");
            }
            let left = Plane(frame.right, -x0);
            let right = Plane(times(frame.right, -1.0), x1);
            let bottom = Plane(frame.up, -y0);
            let top = Plane(times(frame.up, -1.0), y1);
            vec![
                Region {
                    gates: vec![left.reverse()],
                    cut: None,
                },
                Region {
                    gates: vec![right.reverse()],
                    cut: None,
                },
                Region {
                    gates: vec![left, right, bottom.reverse()],
                    cut: None,
                },
                Region {
                    gates: vec![left, right, top.reverse()],
                    cut: None,
                },
                Region {
                    gates: vec![left, right, bottom, top],
                    cut: Some(plane),
                },
            ]
        }
        _ => return Err("Jenis potongan tidak dikenal."),
    };
    Ok(result)
}

fn clip_polygon(points: &[Point3], plane: Plane) -> Vec<Point3> {
    let mut result = Vec::new();
    let Some(mut a) = points.last().copied() else {
        return result;
    };
    let mut da = plane.eval(a);
    for &b in points {
        let db = plane.eval(b);
        if (da >= -EPS) != (db >= -EPS) {
            result.push(along(a, b, (da / (da - db)).clamp(0.0, 1.0)));
        }
        if db >= -EPS {
            result.push(b);
        }
        a = b;
        da = db;
    }
    result
}

fn cut_edge(points: &[Point3], plane: Plane) -> Option<[Point3; 2]> {
    if points.iter().all(|p| plane.eval(*p).abs() <= EPS) {
        return None;
    }
    let mut result = Vec::new();
    for (&a, &b) in points.iter().zip(points.iter().cycle().skip(1)) {
        let da = plane.eval(a);
        let db = plane.eval(b);
        let point = if da.abs() <= EPS {
            Some(a)
        } else if (da < 0.0) != (db < 0.0) {
            Some(along(a, b, da / (da - db)))
        } else {
            None
        };
        if let Some(p) = point
            && result
                .iter()
                .all(|q| dot(minus(p, *q), minus(p, *q)) > EPS * EPS)
        {
            result.push(p);
        }
    }
    (result.len() == 2).then(|| [result[0], result[1]])
}

fn clip_segment(a: Point3, b: Point3, planes: impl Iterator<Item = Plane>) -> Option<[Point3; 2]> {
    let mut start: f64 = 0.0;
    let mut end: f64 = 1.0;
    for plane in planes {
        let da = plane.eval(a) + EPS;
        let db = plane.eval(b) + EPS;
        if da < 0.0 && db < 0.0 {
            return None;
        }
        if da < 0.0 {
            start = start.max(da / (da - db));
        }
        if db < 0.0 {
            end = end.min(da / (da - db));
        }
    }
    (end > start + 1e-9).then(|| [along(a, b, start), along(a, b, end)])
}

fn quantize(p: Point) -> [i64; 2] {
    p.map(|n| (n / EPS).round() as i64)
}

fn loops(edges: &[[Point; 2]]) -> Vec<Vec<Point>> {
    let mut incidence: HashMap<[i64; 2], Vec<usize>> = HashMap::new();
    for (i, edge) in edges.iter().enumerate() {
        for p in edge {
            incidence.entry(quantize(*p)).or_default().push(i);
        }
    }
    let mut visited = vec![false; edges.len()];
    let mut polygons = Vec::new();
    for (index, [a, b]) in edges.iter().copied().enumerate() {
        if visited[index] {
            continue;
        }
        visited[index] = true;
        let mut contour = vec![a, b];
        let start = quantize(a);
        let mut end = quantize(b);
        while end != start {
            let Some(next) = incidence
                .get(&end)
                .and_then(|choices| choices.iter().find(|i| !visited[**i]))
                .copied()
            else {
                break;
            };
            visited[next] = true;
            let [p, q] = edges[next];
            let point = if quantize(p) == end { q } else { p };
            contour.push(point);
            end = quantize(point);
        }
        if end == start && contour.len() > 3 {
            polygons.push(contour);
        }
    }
    polygons
}

fn hatch_style(material: &str) -> (f64, f64, Option<f64>) {
    let material = material.to_lowercase();
    let patterns = [
        (
            ["solid end", "end grain", "melintang"],
            (15.0, 2.2, Some(75.0)),
        ),
        (["fill", "isian", "solid fill"], (0.0, 1.1, None)),
        (["solid", "wood", "kayu"], (10.0, 2.8, None)),
        (["plywood", "multipleks", "ply"], (35.0, 2.8, Some(145.0))),
        (["mdf", "hmr", "particle"], (55.0, 2.1, Some(125.0))),
        (["aluminium", "aluminum", "alloy"], (45.0, 2.0, Some(50.0))),
        (["steel", "baja", "besi"], (45.0, 2.5, None)),
        (["glass", "kaca", "akrilik"], (65.0, 3.8, None)),
        (["foam", "busa", "jok"], (30.0, 4.2, Some(150.0))),
        (["concrete", "beton", "semen"], (20.0, 4.4, Some(110.0))),
        (["brick", "bata", "batu"], (0.0, 3.5, Some(90.0))),
        (["rubber", "karet", "isolasi"], (75.0, 2.6, Some(105.0))),
    ];
    patterns
        .into_iter()
        .find(|(words, _)| words.iter().any(|word| material.contains(word)))
        .map(|(_, pattern)| pattern)
        .unwrap_or((45.0, 3.0, None))
}

fn hatch(edges: &[[Point; 2]], material: &str, part: &str, plot_scale: f64) -> Vec<Mark> {
    let paths = loops(edges);
    let (angle, spacing, other) = hatch_style(material);
    let mut result = Vec::new();
    for angle in [Some(angle), other].into_iter().flatten() {
        let (sin, cos) = angle.to_radians().sin_cos();
        let rotate = |p: Point| [p[0] * cos + p[1] * sin, -p[0] * sin + p[1] * cos];
        let unrotate = |p: Point| [p[0] * cos - p[1] * sin, p[0] * sin + p[1] * cos];
        let contours: Vec<Vec<Point>> = paths
            .iter()
            .map(|path| path.iter().map(|p| rotate(*p)).collect())
            .collect();
        let low = contours
            .iter()
            .flatten()
            .map(|p| p[1])
            .fold(f64::INFINITY, f64::min);
        let high = contours
            .iter()
            .flatten()
            .map(|p| p[1])
            .fold(f64::NEG_INFINITY, f64::max);
        let step = (spacing / plot_scale.max(1e-6)).max((high - low) / 1800.0);
        let count = ((high - low) / step).ceil() as usize;
        for i in 0..count.min(1800) {
            let y = low + (i as f64 + 0.5) * step;
            let mut crossings = Vec::new();
            for path in &contours {
                for edge in path.windows(2) {
                    let (a, b) = (edge[0], edge[1]);
                    if (a[1] <= y) != (b[1] <= y) {
                        crossings.push(lerp(a, b, (y - a[1]) / (b[1] - a[1]))[0]);
                    }
                }
            }
            crossings.sort_unstable_by(f64::total_cmp);
            for x in crossings.chunks_exact(2) {
                result.push(
                    Mark::new(
                        "05_HATCH",
                        Shape::Line {
                            a: unrotate([x[0], y]),
                            b: unrotate([x[1], y]),
                        },
                    )
                    .with_source(part),
                );
            }
        }
    }
    result
}

fn curve_xyz(c: &Curve, theta: f64) -> Point3 {
    plus(
        c.center,
        plus(times(c.u, theta.cos()), times(c.v, theta.sin())),
    )
}

fn measure_line(
    frame: Frame,
    xyz: [Point3; 2],
    projected: [Point3; 2],
    span: [Point; 2],
    shift: Point3,
) -> Measure {
    let p = xy(projected[0]);
    let vector = sub(xy(projected[1]), p);
    let norm = (vector[0] * vector[0] + vector[1] * vector[1]).max(EPS * EPS);
    let positions = span.map(|point| {
        let d = sub(point, p);
        ((d[0] * vector[0] + d[1] * vector[1]) / norm).clamp(0.0, 1.0)
    });
    let inverse_depth =
        positions.map(|t| projected[0][2] + t * (projected[1][2] - projected[0][2]));
    let mut parameters = positions;
    if frame.perspective {
        for (i, parameter) in parameters.iter_mut().enumerate() {
            let t = positions[i];
            let near = projected[0][2];
            let far = projected[1][2];
            *parameter = t * far / ((1.0 - t) * near + t * far);
        }
    }
    Measure::Line {
        ends: parameters.map(|t| minus(along(xyz[0], xyz[1], t), shift)),
        depth: frame.perspective.then_some(inverse_depth),
    }
}

fn draw_curve(
    curve: &Curve,
    shift: Point3,
    frame: Frame,
    filters: &[Region],
    zones: &Occlusion,
    marks: &mut Vec<Mark>,
    mut raster_edges: Option<&mut Vec<(Point3, Point3)>>,
) {
    let samples = (curve.sweep.abs().to_degrees() / 5.0)
        .ceil()
        .clamp(8.0, 96.0) as usize;
    let center = frame.point(plus(curve.center, shift));
    let u = sub(
        xy(frame.point(plus(plus(curve.center, curve.u), shift))),
        xy(center),
    );
    let v = sub(
        xy(frame.point(plus(plus(curve.center, curve.v), shift))),
        xy(center),
    );
    let radius = u[0].hypot(u[1]);
    let circular = (radius - v[0].hypot(v[1])).abs() <= EPS
        && (u[0] * v[0] + u[1] * v[1]).abs() <= EPS * radius;
    let plain = filters.len() == 1
        && filters[0].gates.is_empty()
        && filters[0].cut.is_none()
        && !frame.perspective;
    let source = format!("{}/{}", curve.part, curve.id);
    let mut pieces: Vec<([f64; 2], bool)> = Vec::new();
    for i in 0..samples {
        let step = curve.sweep / samples as f64;
        let a = plus(curve_xyz(curve, curve.start + i as f64 * step), shift);
        let b = plus(curve_xyz(curve, curve.start + (i + 1) as f64 * step), shift);
        if plain {
            let pa = frame.point(a);
            let pb = frame.point(b);
            if let Some(re) = raster_edges.as_deref_mut() {
                re.push((pa, pb));
            }
            for ([lo, hi], hidden) in zones.intervals(pa, pb) {
                let range = [
                    (i as f64 + lo) / samples as f64,
                    (i as f64 + hi) / samples as f64,
                ];
                if let Some((last, state)) = pieces.last_mut()
                    && *state == hidden
                    && (last[1] - range[0]).abs() < 1e-6
                {
                    last[1] = range[1];
                } else {
                    pieces.push((range, hidden));
                }
            }
        } else {
            for region in filters {
                let planes = region
                    .gates
                    .iter()
                    .copied()
                    .chain(region.cut.map(Plane::reverse));
                if let Some([a, b]) = clip_segment(a, b, planes) {
                    let projected = [frame.point(a), frame.point(b)];
                    if let Some(re) = raster_edges.as_deref_mut() {
                        re.push((projected[0], projected[1]));
                    }
                    for (p, q, hidden) in zones.split(projected[0], projected[1]) {
                        let mut mark = Mark::new(
                            if hidden { "03_HIDDEN" } else { "02_VISIBLE" },
                            Shape::Line { a: p, b: q },
                        )
                        .with_source(&source);
                        if frame.perspective {
                            mark.measure =
                                Some(measure_line(frame, [a, b], projected, [p, q], shift));
                        }
                        marks.push(mark);
                    }
                }
            }
        }
    }
    let spatial_radius = dot(curve.u, curve.u).sqrt();
    let spatial_circle = spatial_radius > EPS
        && (spatial_radius - dot(curve.v, curve.v).sqrt()).abs() <= EPS
        && dot(curve.u, curve.v).abs() <= EPS * spatial_radius;
    for ([lo, hi], hidden) in pieces {
        let start = curve.start + lo * curve.sweep;
        let sweep = (hi - lo) * curve.sweep;
        let reverse = radius > EPS && circular && cross(u, v) * sweep < 0.0;
        let area_2d = cross(u, v).abs();
        let span_2d = radius.max(v[0].hypot(v[1]));
        let shape = if span_2d > EPS && area_2d <= 1e-5 * span_2d * span_2d {
            let axis = if u[0].hypot(u[1]) > EPS { u } else { v };
            let norm = axis[0].hypot(axis[1]).max(EPS);
            let dir = [axis[0] / norm, axis[1] / norm];
            let mut best_min = (f64::INFINITY, xy(center));
            let mut best_max = (f64::NEG_INFINITY, xy(center));
            for k in 0..=24 {
                let t = start + sweep * (k as f64 / 24.0);
                let pt = ellipse_point(xy(center), u, v, t);
                let proj = pt[0] * dir[0] + pt[1] * dir[1];
                if proj < best_min.0 {
                    best_min = (proj, pt);
                }
                if proj > best_max.0 {
                    best_max = (proj, pt);
                }
            }
            Shape::Line {
                a: best_min.1,
                b: best_max.1,
            }
        } else if radius > EPS && circular {
            let p = sub(
                ellipse_point(
                    xy(center),
                    u,
                    v,
                    if reverse { start + sweep } else { start },
                ),
                xy(center),
            );
            Shape::Arc {
                c: xy(center),
                r: radius,
                start: p[1].atan2(p[0]).rem_euclid(TAU),
                sweep: sweep.abs(),
            }
        } else {
            Shape::Ellipse {
                c: xy(center),
                u,
                v,
                start,
                sweep,
            }
        };
        let mut mark =
            Mark::new(if hidden { "03_HIDDEN" } else { "02_VISIBLE" }, shape).with_source(&source);
        mark.measure = Some(Measure::Curve {
            center: curve.center,
            u: curve.u,
            v: curve.v,
            start: if reverse { start + sweep } else { start },
            sweep: if reverse { -sweep } else { sweep },
            radius: spatial_circle.then_some(spatial_radius),
            full_sweep: curve.sweep,
        });
        marks.push(mark);
    }
}

pub fn project(scene: &Snapshot, spec: &ViewSpec, plot_scale: f64) -> Result<View, &'static str> {
    let (lo, hi) = scene_limits(scene);
    if !lo[0].is_finite() {
        return Err("Model tidak mempunyai geometri terlihat.");
    }
    if lo
        .into_iter()
        .chain(hi)
        .any(|n| !n.is_finite() || n.abs() > 1e9)
    {
        return Err("Koordinat model melebihi batas 1 miliar mm.");
    }
    let mut oriented = spec.clone();
    if oriented.kind == "section"
        && oriented.direction.is_none()
        && oriented.depth.is_none()
        && let Some([a, b, c, _]) = scene.plane
    {
        oriented.direction = Some([a, b, c]);
    }
    let frame = Frame::new(&oriented, scene, lo, hi)?;
    let filters = regions(frame, scene, spec)?;
    let exploded = spec.kind == "exploded";
    let mut centers: HashMap<&str, (Point3, usize)> = HashMap::new();
    if exploded {
        for segment in &scene.segments {
            let entry = centers.entry(&segment.part).or_default();
            entry.0 = plus(entry.0, along(segment.a, segment.b, 0.5));
            entry.1 += 1;
        }
    }
    let shift = |part: &str| {
        centers
            .get(part)
            .map(|(sum, count)| {
                times(
                    unit(minus(times(*sum, 1.0 / *count as f64), frame.center)),
                    spec.separation.max(0.0),
                )
            })
            .unwrap_or([0.0; 3])
    };
    let is_hardware: HashSet<&str> = scene
        .parts
        .iter()
        .filter(|part| {
            let role = format!("{} {}", part.role, part.label).to_lowercase();
            [
                "hardware", "sekrup", "screw", "engsel", "hinge", "baut", "bolt",
            ]
            .iter()
            .any(|word| role.contains(word))
        })
        .map(|part| part.id.as_str())
        .collect();

    let measure_model = matches!(
        spec.kind.as_str(),
        "iso" | "axo" | "aux" | "exploded" | "perspective" | "scene"
    );
    let wants_raster = matches!(spec.render.as_str(), "shaded" | "hybrid");
    let light = unit(plus(
        times(frame.eye, 0.75),
        plus(times(frame.up, 0.48), times(frame.right, 0.42)),
    ));
    let mut raster_tris = Vec::new();
    let mut marks = Vec::new();
    let mut faces = Vec::new();
    let mut cut_edges: HashMap<&str, Vec<[Point; 2]>> = HashMap::new();
    let mut cut_seen = HashSet::new();
    let mut fills = Vec::new();
    let mut mesh_edges: HashMap<(&str, [[i64; 3]; 2]), Vec<(Point3, Point3, Point3)>> = HashMap::new();
    let quantize3 = |p: Point3| {
        [
            (p[0] * 100.0).round() as i64,
            (p[1] * 100.0).round() as i64,
            (p[2] * 100.0).round() as i64,
        ]
    };
    for triangle in &scene.triangles {
        let translated = triangle.points.map(|p| plus(p, shift(&triangle.part)));
        let n3 = unit(cross3(
            minus(translated[1], translated[0]),
            minus(translated[2], translated[0]),
        ));
        if n3 != [0.0; 3] {
            for (pa, pb) in [
                (translated[0], translated[1]),
                (translated[1], translated[2]),
                (translated[2], translated[0]),
            ] {
                let qa = quantize3(pa);
                let qb = quantize3(pb);
                if qa == qb {
                    continue;
                }
                let mut key = [qa, qb];
                key.sort_unstable();
                mesh_edges
                    .entry((triangle.part.as_str(), key))
                    .or_default()
                    .push((pa, pb, n3));
            }
        }
        let shade = if n3 == [0.0; 3] || dot(n3, frame.eye).abs() > 0.999 {
            1.0
        } else {
            (0.56 + 0.44 * dot(n3, light).abs()).clamp(0.54, 1.0)
        };
        for region in &filters {
            let mut poly = translated.to_vec();
            for &gate in &region.gates {
                poly = clip_polygon(&poly, gate);
            }
            if let Some(cut) = region
                .cut
                .filter(|_| spec.hardware || !is_hardware.contains(triangle.part.as_str()))
            {
                if let Some(edge) = cut_edge(&poly, cut) {
                    let [a, b] = edge.map(|p| xy(frame.point(p)));
                    let mut key = [quantize(a), quantize(b)];
                    key.sort_unstable();
                    if key[0] != key[1] && cut_seen.insert((triangle.part.as_str(), key)) {
                        cut_edges
                            .entry(triangle.part.as_str())
                            .or_default()
                            .push([a, b]);
                    }
                }
                poly = clip_polygon(&poly, cut.reverse());
            }
            let projected: Vec<_> = poly.into_iter().map(|p| frame.point(p)).collect();
            for i in 1..projected.len().saturating_sub(1) {
                faces.push([projected[0], projected[i], projected[i + 1]]);
            }
            if !wants_raster {
                continue;
            }
            if projected.len() >= 3 {
                let depth = projected.iter().map(|p| p[2]).sum::<f64>() / projected.len() as f64;
                let [a, b, c] = [xy(projected[0]), xy(projected[1]), xy(projected[2])];
                let front = cross(sub(b, a), sub(c, a)) >= 0.0;
                let base_color = if front {
                    triangle.color
                } else {
                    triangle.back_color.or(triangle.color)
                }
                .unwrap_or([231, 233, 237]);
                let shaded_color = [
                    ((f64::from(base_color[0]) * shade).round() as u16).min(255) as u8,
                    ((f64::from(base_color[1]) * shade).round() as u16).min(255) as u8,
                    ((f64::from(base_color[2]) * shade).round() as u16).min(255) as u8,
                ];
                for i in 1..projected.len().saturating_sub(1) {
                    raster_tris.push(crate::raster::RasterTri {
                        p: [projected[0], projected[i], projected[i + 1]],
                        color: shaded_color,
                    });
                }
                let mut mark = Mark::new(
                    "02_VISIBLE",
                    Shape::Path {
                        points: projected.into_iter().map(xy).collect(),
                        closed: true,
                        fill: true,
                    },
                )
                .with_source(&triangle.part);
                mark.color = Some(if measure_model { shaded_color } else { base_color });
                fills.push((depth, mark));
            }
        }
    }
    fills.sort_unstable_by(|a, b| a.0.total_cmp(&b.0));
    marks.extend(fills.into_iter().map(|(_, mark)| mark));
    let zones = Occlusion::new(faces);
    let mut seen = HashSet::new();
    let mut edges = Vec::new();
    let mut raster_edges = Vec::new();
    for segment in &scene.segments {
        let delta = shift(&segment.part);
        let a = plus(segment.a, delta);
        let b = plus(segment.b, delta);
        let source = format!("{}/{}", segment.part, segment.id);
        for region in &filters {
            let cut = region
                .cut
                .filter(|_| spec.hardware || !is_hardware.contains(segment.part.as_str()));
            let planes = region.gates.iter().copied().chain(cut.map(Plane::reverse));
            let Some([a, b]) = clip_segment(a, b, planes) else {
                continue;
            };
            let projected = [frame.point(a), frame.point(b)];
            if spec.render == "shaded" {
                raster_edges.push((projected[0], projected[1]));
            }
            for (p, q, hidden) in zones.split(projected[0], projected[1]) {
                let mut key = [quantize(p), quantize(q)];
                key.sort_unstable();
                if key[0] != key[1] && seen.insert((key, hidden)) {
                    let mut mark = Mark::new(
                        if hidden { "03_HIDDEN" } else { "02_VISIBLE" },
                        Shape::Line { a: p, b: q },
                    )
                    .with_source(&source);
                    if measure_model {
                        mark.measure = Some(measure_line(frame, [a, b], projected, [p, q], delta));
                    }
                    edges.push(mark);
                }
            }
        }
    }
    for curve in &scene.curves {
        draw_curve(
            curve,
            shift(&curve.part),
            frame,
            &filters,
            &zones,
            &mut edges,
            (spec.render == "shaded").then_some(&mut raster_edges),
        );
    }
    let mut edge_entries: Vec<_> = mesh_edges.into_iter().collect();
    edge_entries.sort_unstable_by_key(|((part, key), _)| (*part, *key));
    for ((part, _), adj) in edge_entries {
        let has_front = adj.iter().any(|(_, _, n)| dot(*n, frame.eye) > 1e-4);
        let has_back = adj.iter().any(|(_, _, n)| dot(*n, frame.eye) < -1e-4);
        let sharp_crease = adj.len() >= 2
            && adj
                .windows(2)
                .any(|w| dot(w[0].2, w[1].2).abs() < 0.85);
        if !(has_front && has_back) && !sharp_crease {
            continue;
        }
        let (pa, pb, _) = adj[0];
        for region in &filters {
            let cut = region
                .cut
                .filter(|_| spec.hardware || !is_hardware.contains(part));
            let planes = region.gates.iter().copied().chain(cut.map(Plane::reverse));
            let Some([ca, cb]) = clip_segment(pa, pb, planes) else {
                continue;
            };
            let projected = [frame.point(ca), frame.point(cb)];
            if spec.render == "shaded" {
                raster_edges.push((projected[0], projected[1]));
            }
            for (p, q, hidden) in zones.split(projected[0], projected[1]) {
                if hidden {
                    continue;
                }
                let mut key = [quantize(p), quantize(q)];
                key.sort_unstable();
                if key[0] != key[1] && seen.insert((key, false)) {
                    edges.push(Mark::new("02_VISIBLE", Shape::Line { a: p, b: q }).with_source(part));
                }
            }
        }
    }
    let snap_marks = if spec.render == "shaded" {
        edges
    } else {
        marks.extend(edges);
        Vec::new()
    };
    let materials: HashMap<_, _> = scene
        .parts
        .iter()
        .map(|p| (p.id.as_str(), p.material.as_str()))
        .collect();
    let mut cuts: Vec<_> = cut_edges.into_iter().collect();
    cuts.sort_by_key(|(part, _)| *part);
    for (part, edges) in cuts {
        marks.extend(hatch(
            &edges,
            materials.get(part).copied().unwrap_or(""),
            part,
            plot_scale,
        ));
        for [a, b] in edges {
            marks.push(Mark::new("01_CUT", Shape::Line { a, b }).with_source(part));
        }
    }
    let span = minus(hi, lo);
    let center_size = dot(span, span).sqrt().clamp(10.0, 8000.0) * 0.005;
    for joint in &scene.joints {
        let center = xy(frame.point(plus(joint.origin, shift(&joint.part))));
        let size = (joint.diameter * 0.5).max(center_size);
        let source = format!("{}/joint:{}", joint.part, joint.id);
        for axis in [[size, 0.0], [0.0, size]] {
            let mut mark = Mark::new(
                "04_CENTER",
                Shape::Line {
                    a: sub(center, axis),
                    b: [center[0] + axis[0], center[1] + axis[1]],
                },
            )
            .with_source(&source);
            if measure_model {
                mark.measure = Some(Measure::Point {
                    point: joint.origin,
                });
            }
            marks.push(mark);
        }
    }
    if exploded {
        let mut parts: Vec<_> = centers.iter().map(|(&id, &value)| (id, value)).collect();
        parts.sort_by_key(|(id, _)| *id);
        for (id, (sum, count)) in parts {
            let point = times(sum, 1.0 / count as f64);
            marks.push(
                Mark::new(
                    "04_CENTER",
                    Shape::Line {
                        a: xy(frame.point(point)),
                        b: xy(frame.point(plus(point, shift(id)))),
                    },
                )
                .with_source(id),
            );
        }
    }
    let title = match spec.kind.as_str() {
        "front" => "Depan",
        "back" => "Belakang",
        "left" => "Kiri",
        "right" => "Kanan",
        "top" => "Atas",
        "bottom" => "Bawah",
        "section" => "Potongan A–A",
        "aux" => "Pandangan pembantu",
        "perspective" => "Perspektif",
        "axo" => "Aksonometri",
        "exploded" => "Ledakan",
        "scene" => spec
            .scene_name
            .as_deref()
            .or_else(|| {
                spec.scene_id.as_deref().and_then(|id| {
                    scene
                        .scenes
                        .iter()
                        .find(|entry| entry.id == id)
                        .map(|entry| entry.name.as_str())
                })
            })
            .filter(|name| !name.trim().is_empty())
            .unwrap_or("Scene"),
        _ => "Isometri",
    };
    let view_bounds = bounds(&marks);
    let raster = if wants_raster {
        crate::raster::render_shaded(
            &raster_tris,
            &raster_edges,
            view_bounds,
            spec.render == "shaded",
        )
    } else {
        None
    };
    Ok(View {
        kind: spec.kind.clone(),
        title: title.into(),
        bounds: view_bounds,
        marks,
        snap_marks,
        raster,
        spec: spec.clone(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn measure_line_inverts_perspective_projection() {
        let frame = Frame {
            right: [1.0, 0.0, 0.0],
            up: [0.0, 1.0, 0.0],
            eye: [0.0, 0.0, 1.0],
            center: [0.0, 0.0, 0.0],
            distance: 1000.0,
            perspective: true,
        };
        let xyz = [[0.0, 0.0, 0.0], [100.0, 0.0, 100.0]];
        let projected = [frame.point(xyz[0]), frame.point(xyz[1])];
        let middle = [50.0, 0.0, 50.0];
        let span = [xy(projected[0]), xy(frame.point(middle))];
        let measure = measure_line(frame, xyz, projected, span, [0.0; 3]);
        let Measure::Line { ends, .. } = measure else {
            panic!("expected line measure");
        };
        assert!(
            ends[1].iter().zip(middle).all(|(got, want)| (got - want).abs() < 1e-6),
            "perspective midpoint measured at {:?}, expected {:?}",
            ends[1],
            middle
        );
    }
}
