use serde::{Deserialize, Serialize};

pub type Point = [f64; 2];
pub type Point3 = [f64; 3];

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum Shape {
    Line {
        a: Point,
        b: Point,
    },
    Path {
        points: Vec<Point>,
        closed: bool,
        #[serde(default)]
        fill: bool,
    },
    Arc {
        c: Point,
        r: f64,
        start: f64,
        sweep: f64,
    },
    Ellipse {
        c: Point,
        u: Point,
        v: Point,
        start: f64,
        sweep: f64,
    },
    Text {
        at: Point,
        text: String,
        height: f64,
        #[serde(default)]
        angle: f64,
    },
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum Measure {
    Line {
        ends: [Point3; 2],
        #[serde(default, skip_serializing_if = "Option::is_none")]
        depth: Option<[f64; 2]>,
    },
    Curve {
        center: Point3,
        u: Point3,
        v: Point3,
        start: f64,
        sweep: f64,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        radius: Option<f64>,
        full_sweep: f64,
    },
    Point {
        point: Point3,
    },
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Mark {
    pub layer: String,
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub source: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub color: Option<[u8; 3]>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub weight: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub dash: Option<Vec<f64>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub measure: Option<Measure>,
    #[serde(flatten)]
    pub shape: Shape,
}

impl Mark {
    pub fn new(layer: &str, shape: Shape) -> Self {
        Self {
            layer: layer.into(),
            source: String::new(),
            color: None,
            weight: None,
            dash: None,
            measure: None,
            shape,
        }
    }

    pub fn with_source(mut self, source: &str) -> Self {
        self.source = source.into();
        self
    }

    pub fn placed(&self, scale: f64, at: Point) -> Self {
        let point = |p: Point| [p[0] * scale + at[0], p[1] * scale + at[1]];
        let vector = |p: Point| [p[0] * scale, p[1] * scale];
        let shape = match &self.shape {
            Shape::Line { a, b } => Shape::Line {
                a: point(*a),
                b: point(*b),
            },
            Shape::Path {
                points,
                closed,
                fill,
            } => Shape::Path {
                points: points.iter().map(|p| point(*p)).collect(),
                closed: *closed,
                fill: *fill,
            },
            Shape::Arc { c, r, start, sweep } => Shape::Arc {
                c: point(*c),
                r: r * scale,
                start: *start,
                sweep: *sweep,
            },
            Shape::Ellipse {
                c,
                u,
                v,
                start,
                sweep,
            } => Shape::Ellipse {
                c: point(*c),
                u: vector(*u),
                v: vector(*v),
                start: *start,
                sweep: *sweep,
            },
            Shape::Text {
                at,
                text,
                height,
                angle,
            } => Shape::Text {
                at: point(*at),
                text: text.clone(),
                height: height * scale,
                angle: *angle,
            },
        };
        Self {
            shape,
            ..self.clone()
        }
    }
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct Part {
    pub id: String,
    #[serde(default)]
    pub label: String,
    #[serde(default)]
    pub material: String,
    #[serde(default)]
    pub grain: String,
    #[serde(default)]
    pub edging: Vec<String>,
    #[serde(default)]
    pub joints: Vec<String>,
    #[serde(default)]
    pub role: String,
    #[serde(default)]
    pub dimensions: [f64; 3],
    #[serde(default)]
    pub count: usize,
}

#[derive(Serialize, Deserialize)]
pub struct Segment {
    pub id: String,
    #[serde(default)]
    pub part: String,
    pub a: Point3,
    pub b: Point3,
}

#[derive(Serialize, Deserialize)]
pub struct Curve {
    pub id: String,
    #[serde(default)]
    pub part: String,
    pub center: Point3,
    pub u: Point3,
    pub v: Point3,
    pub start: f64,
    pub sweep: f64,
}

#[derive(Serialize, Deserialize)]
pub struct Triangle {
    pub points: [Point3; 3],
    #[serde(default)]
    pub part: String,
    #[serde(default)]
    pub color: Option<[u8; 3]>,
    #[serde(default)]
    pub back_color: Option<[u8; 3]>,
}

#[derive(Serialize, Deserialize)]
pub struct Joint {
    pub id: String,
    pub part: String,
    pub origin: Point3,
    #[serde(default)]
    pub label: String,
    #[serde(default)]
    pub diameter: f64,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct SceneCamera {
    pub direction: Point3,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub up: Option<Point3>,
    #[serde(default)]
    pub perspective: bool,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct SceneRef {
    pub id: String,
    pub name: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub camera: Option<SceneCamera>,
}

#[derive(Serialize, Deserialize)]
pub struct Snapshot {
    pub model_key: String,
    pub name: String,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub scenes: Vec<SceneRef>,
    #[serde(default)]
    pub segments: Vec<Segment>,
    #[serde(default)]
    pub curves: Vec<Curve>,
    #[serde(default)]
    pub triangles: Vec<Triangle>,
    #[serde(default)]
    pub parts: Vec<Part>,
    #[serde(default)]
    pub joints: Vec<Joint>,
    #[serde(default)]
    pub plane: Option<[f64; 4]>,
    #[serde(default)]
    pub warnings: Vec<String>,
}

pub fn cross(a: Point, b: Point) -> f64 {
    a[0] * b[1] - a[1] * b[0]
}

pub fn sub(a: Point, b: Point) -> Point {
    [a[0] - b[0], a[1] - b[1]]
}

pub fn lerp(a: Point, b: Point, t: f64) -> Point {
    [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]
}

pub fn xy(p: Point3) -> Point {
    [p[0], p[1]]
}

pub fn ellipse_point(c: Point, u: Point, v: Point, t: f64) -> Point {
    let (sin, cos) = t.sin_cos();
    [
        c[0] + u[0] * cos + v[0] * sin,
        c[1] + u[1] * cos + v[1] * sin,
    ]
}

pub fn ellipse_points(
    c: Point,
    u: Point,
    v: Point,
    start: f64,
    sweep: f64,
    tolerance: f64,
) -> Vec<Point> {
    let radius = u[0].hypot(u[1]) + v[0].hypot(v[1]);
    let step = (1.0 - tolerance / radius.max(tolerance))
        .clamp(-1.0, 1.0)
        .acos()
        * 2.0;
    let segments = (sweep.abs() / step.max(0.0001)).ceil().clamp(1.0, 4000.0) as usize;
    (0..=segments)
        .map(|i| ellipse_point(c, u, v, start + sweep * i as f64 / segments as f64))
        .collect()
}

pub fn bounds(marks: &[Mark]) -> [f64; 4] {
    let mut value = [
        f64::INFINITY,
        f64::INFINITY,
        f64::NEG_INFINITY,
        f64::NEG_INFINITY,
    ];
    let mut include = |p: Point| {
        value[0] = value[0].min(p[0]);
        value[1] = value[1].min(p[1]);
        value[2] = value[2].max(p[0]);
        value[3] = value[3].max(p[1]);
    };
    for mark in marks {
        match &mark.shape {
            Shape::Line { a, b } => {
                include(*a);
                include(*b);
            }
            Shape::Path { points, .. } => points.iter().for_each(|p| include(*p)),
            Shape::Arc { c, r, .. } => {
                include([c[0] - r, c[1] - r]);
                include([c[0] + r, c[1] + r]);
            }
            Shape::Ellipse { c, u, v, .. } => {
                let extents = [u[0].hypot(v[0]), u[1].hypot(v[1])];
                include([c[0] - extents[0], c[1] - extents[1]]);
                include([c[0] + extents[0], c[1] + extents[1]]);
            }
            Shape::Text { at, .. } => include(*at),
        }
    }
    if value[0].is_finite() {
        value
    } else {
        [0.0; 4]
    }
}
