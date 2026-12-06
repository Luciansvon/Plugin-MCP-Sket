use crate::model::{Mark, Part, Point, SceneRef, Shape, Snapshot, bounds, ellipse_points, lerp};
use crate::scene3d::{View, ViewSpec, project};
use serde::{Deserialize, Serialize};
use std::{collections::HashMap, f64::consts::TAU};

pub struct Layer {
    pub id: &'static str,
    pub color: [u8; 3],
    pub width: f64,
    pub dash: &'static [f64],
    pub plot: bool,
}

pub const LAYERS: [Layer; 10] = [
    Layer {
        id: "00_BORDER",
        color: [35, 44, 56],
        width: 0.35,
        dash: &[],
        plot: true,
    },
    Layer {
        id: "01_CUT",
        color: [24, 33, 50],
        width: 0.35,
        dash: &[],
        plot: true,
    },
    Layer {
        id: "02_VISIBLE",
        color: [36, 54, 72],
        width: 0.18,
        dash: &[],
        plot: true,
    },
    Layer {
        id: "03_HIDDEN",
        color: [87, 106, 126],
        width: 0.10,
        dash: &[3.0, 1.5],
        plot: true,
    },
    Layer {
        id: "04_CENTER",
        color: [38, 92, 151],
        width: 0.10,
        dash: &[5.0, 1.0, 1.0, 1.0],
        plot: true,
    },
    Layer {
        id: "05_HATCH",
        color: [123, 96, 73],
        width: 0.08,
        dash: &[],
        plot: true,
    },
    Layer {
        id: "06_DIM",
        color: [32, 73, 120],
        width: 0.13,
        dash: &[],
        plot: true,
    },
    Layer {
        id: "07_ANNO",
        color: [40, 58, 80],
        width: 0.18,
        dash: &[],
        plot: true,
    },
    Layer {
        id: "08_DETAIL",
        color: [83, 85, 145],
        width: 0.25,
        dash: &[4.0, 1.0, 1.0, 1.0],
        plot: true,
    },
    Layer {
        id: "99_DEFPOINTS",
        color: [73, 130, 162],
        width: 0.0,
        dash: &[1.0, 1.0],
        plot: false,
    },
];

pub fn layer(id: &str) -> &Layer {
    LAYERS
        .iter()
        .find(|item| item.id == id)
        .unwrap_or(&LAYERS[2])
}

pub fn plot_color(mark: &Mark, profile: &str) -> [u8; 3] {
    let rgb = mark.color.unwrap_or_else(|| layer(&mark.layer).color);
    match profile {
        "gray" => {
            let grey = (0.2126 * f64::from(rgb[0])
                + 0.7152 * f64::from(rgb[1])
                + 0.0722 * f64::from(rgb[2]))
            .round() as u8;
            [grey; 3]
        }
        "color" => rgb,
        _ => match mark.shape {
            Shape::Path { fill: true, .. } => [234; 3],
            _ => [0; 3],
        },
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(default)]
pub struct Options {
    pub paper: String,
    pub landscape: bool,
    pub custom_mm: Point,
    pub preset: String,
    pub projection: String,
    pub profile: String,
    pub scale: Option<f64>,
    pub sheets: usize,
    pub views: Vec<ViewSpec>,
    pub sheet_views: Vec<Vec<ViewSpec>>,
    pub sheet_scales: Vec<Vec<f64>>,
    pub hidden: bool,
    pub project: String,
    pub date: String,
    pub revision: String,
    pub drawn_by: String,
    pub checked_by: String,
    pub client: String,
    pub zones: bool,
    pub margin_mm: f64,
    pub template: String,
}

impl Default for Options {
    fn default() -> Self {
        Self {
            paper: "A3".into(),
            landscape: true,
            custom_mm: [420.0, 297.0],
            preset: "furniture".into(),
            projection: "third".into(),
            profile: "mono".into(),
            scale: None,
            sheets: 1,
            views: Vec::new(),
            sheet_views: Vec::new(),
            sheet_scales: Vec::new(),
            hidden: false,
            project: String::new(),
            date: String::new(),
            revision: "A".into(),
            drawn_by: String::new(),
            checked_by: String::new(),
            client: String::new(),
            zones: true,
            margin_mm: 10.0,
            template: "compact".into(),
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Viewport {
    pub id: String,
    pub at: Point,
    pub scale: f64,
    pub locked: bool,
    pub view: View,
    #[serde(default)]
    pub crop: Option<[f64; 4]>,
    #[serde(default)]
    pub crop_circle: Option<[f64; 3]>,
    #[serde(default)]
    pub break_mm: Option<[f64; 2]>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub link: Option<ProjectionLink>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub source_scene: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub camera_override: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub detail: Option<bool>,
    #[serde(default)]
    pub show_label: bool,
}

#[derive(Clone, Copy, Debug, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ProjectionAxis {
    Horizontal,
    Vertical,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ProjectionLink {
    pub parent: String,
    pub axis: ProjectionAxis,
    pub offset: f64,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct LayerSettings {
    pub visible: Option<bool>,
    pub color: Option<String>,
    pub weight: Option<f64>,
    pub dash: Option<Vec<f64>>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct BomLayout {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    #[serde(default = "default_bom_font")]
    pub font_mm: f64,
    #[serde(default = "default_bom_rows")]
    pub max_rows: usize,
}

fn default_bom_font() -> f64 {
    2.1
}

fn default_bom_rows() -> usize {
    12
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Sheet {
    pub id: String,
    pub title: String,
    pub width: f64,
    pub height: f64,
    pub views: Vec<Viewport>,
    #[serde(default)]
    pub marks: Vec<Mark>,
    #[serde(default)]
    pub annotations: Vec<Mark>,
    #[serde(default)]
    pub master: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub template: Option<String>,
    #[serde(default)]
    pub bom: bool,
    #[serde(default)]
    pub balloons: bool,
    #[serde(default)]
    pub bom_offset: usize,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub bom_layout: Option<BomLayout>,
    #[serde(default)]
    pub layers: HashMap<String, LayerSettings>,
    #[serde(default)]
    pub revisions: Vec<[String; 3]>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Document {
    pub schema_version: u32,
    pub model_key: String,
    pub project: String,
    pub options: Options,
    pub sheets: Vec<Sheet>,
    #[serde(default)]
    pub master: Vec<Mark>,
    #[serde(default)]
    pub parts: Vec<Part>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub scenes: Vec<SceneRef>,
    #[serde(default)]
    pub warnings: Vec<String>,
}

pub fn paper_size(options: &Options) -> Result<Point, &'static str> {
    let [a, b] = match options.paper.as_str() {
        "A0" => [841.0, 1189.0],
        "A1" => [594.0, 841.0],
        "A2" => [420.0, 594.0],
        "A3" => [297.0, 420.0],
        "A4" => [210.0, 297.0],
        "custom" => options.custom_mm,
        _ => return Err("Ukuran kertas tidak dikenal."),
    };
    if !(80.0..=2000.0).contains(&a) || !(80.0..=2000.0).contains(&b) {
        return Err("Ukuran kertas harus 80–2.000 mm per sisi.");
    }
    Ok(if options.landscape {
        [a.max(b), a.min(b)]
    } else {
        [a.min(b), a.max(b)]
    })
}

pub fn text(layer: &str, at: Point, value: impl Into<String>, height: f64) -> Mark {
    Mark::new(
        layer,
        Shape::Text {
            at,
            text: value.into(),
            height,
            angle: 0.0,
        },
    )
}

fn line(layer: &str, a: Point, b: Point) -> Mark {
    Mark::new(layer, Shape::Line { a, b })
}

fn rect(layer: &str, [x0, y0, x1, y1]: [f64; 4]) -> Mark {
    Mark::new(
        layer,
        Shape::Path {
            points: vec![[x0, y0], [x1, y0], [x1, y1], [x0, y1]],
            closed: true,
            fill: false,
        },
    )
}

pub use crate::draft_kernel::standard_scale;

pub fn scale_text(scale: f64) -> String {
    if scale >= 1.0 {
        format!("{:.3}:1", scale).replace(".000", "")
    } else {
        format!("1:{:.3}", 1.0 / scale).replace(".000", "")
    }
}

pub fn create(scene: &Snapshot, options: Options) -> Result<Document, &'static str> {
    if options.sheets == 0
        || options.sheets > 12
        || options.views.len() > 24
        || options.sheet_views.len() > 12
        || options.sheet_views.iter().any(|views| views.len() > 24)
    {
        return Err("Pilih 1–12 lembar dan maksimal 24 pandangan per lembar.");
    }
    if !matches!(options.projection.as_str(), "first" | "third") {
        return Err("Pilih sudut pertama atau ketiga.");
    }
    if !matches!(options.profile.as_str(), "mono" | "gray" | "color") {
        return Err("Profil plot tidak dikenal.");
    }
    if options
        .scale
        .is_some_and(|scale| !(1e-5..=100.0).contains(&scale))
    {
        return Err("Skala harus positif dan berada dalam batas 1:100.000 hingga 100:1.");
    }
    let [width, height] = paper_size(&options)?;
    let mut sheets = Vec::new();
    let mut warnings = scene.warnings.clone();
    let defaults = match options.preset.as_str() {
        "furniture" => ["top", "iso", "front", "right"],
        "interior" => ["top", "back", "front", "right"],
        "details" => ["section", "aux", "front", "left"],
        "production" => ["top", "front", "right", "iso"],
        _ => return Err("Preset lembar tidak dikenal."),
    };
    for index in 0..options.sheets {
        let variant = if index == 0 {
            options.preset.as_str()
        } else if index == 1 {
            "details"
        } else {
            "production"
        };
        let title = match variant {
            "details" => "Potongan & detail",
            "production" => "Produksi & daftar potong",
            "interior" => "Denah & elevasi",
            _ => "Tampak furnitur",
        };
        let mut specs = if let Some(views) = options.sheet_views.get(index) {
            views.clone()
        } else if index == 0 && !options.views.is_empty() {
            options.views.clone()
        } else {
            let kinds = match variant {
                "details" => vec!["section", "iso"],
                "production" => vec!["top", "front"],
                _ => defaults.to_vec(),
            };
            kinds
                .into_iter()
                .map(|kind| ViewSpec {
                    kind: kind.into(),
                    direction: (kind == "aux").then_some([1.0, -1.0, 0.5]),
                    ..ViewSpec::default()
                })
                .collect()
        };
        if index == 0
            && options.views.is_empty()
            && options.sheet_views.is_empty()
            && options.projection == "first"
            && matches!(variant, "furniture" | "interior")
        {
            specs.swap(0, 2);
            specs.swap(1, 3);
            specs[1].kind = "left".into();
        }
        let columns = if specs.len() > 6 {
            3
        } else if specs.len() > 1 {
            2
        } else {
            1
        };
        let rows = specs.len().div_ceil(columns).max(1);
        let margin = options.margin_mm.clamp(5.0, 25.0);
        let left = margin.max(20.0);
        let bottom = if variant == "production" { 81.0 } else { 35.0 };
        let cell_w = (width - left - margin) / columns as f64;
        let cell_h = ((height - margin - bottom) / rows as f64).max(10.0);
        let fit_for = |view: &View| {
            let [x0, y0, x1, y1] = view.bounds;
            ((cell_w - 10.0).max(1.0) / (x1 - x0).max(1.0))
                .min((cell_h - 13.0).max(1.0) / (y1 - y0).max(1.0))
        };
        let scale_for = |n: usize| {
            options
                .sheet_scales
                .get(index)
                .and_then(|scales| scales.get(n))
                .copied()
                .filter(|value| (1e-5..=100.0).contains(value))
                .or(options.scale)
        };
        let projected = specs
            .iter()
            .enumerate()
            .map(|(n, spec)| project(scene, spec, scale_for(n).unwrap_or(0.05)))
            .collect::<Result<Vec<_>, _>>()?;
        let is_ortho = |view: &View| {
            matches!(
                view.kind.as_str(),
                "front" | "top" | "back" | "bottom" | "left" | "right"
            )
        };
        let ortho_fit = projected
            .iter()
            .filter(|view| is_ortho(view))
            .map(fit_for)
            .reduce(f64::min);
        let mut views = Vec::new();
        for (n, mut view) in projected.into_iter().enumerate() {
            let spec = &specs[n];
            let [x0, y0, x1, y1] = view.bounds;
            let fit = fit_for(&view);
            let scale = scale_for(n).unwrap_or_else(|| {
                standard_scale(if is_ortho(&view) {
                    ortho_fit.unwrap_or(fit)
                } else {
                    fit
                })
            });
            if spec.kind == "section" && scale_for(n).is_none() {
                view = project(scene, spec, scale)?;
            }
            if scale > fit * 1.001 {
                warnings.push(format!(
                    "{} skala {} melebihi ruang lembar {}.",
                    view.title,
                    scale_text(scale),
                    index + 1
                ));
            }
            let cx = left + (n % columns) as f64 * cell_w + cell_w * 0.5;
            let cy = bottom + (rows - 1 - n / columns) as f64 * cell_h + cell_h * 0.5 + 2.0;
            views.push(Viewport {
                id: format!("sheet-{}-view-{}", index + 1, n + 1),
                view,
                scale,
                at: [cx - (x0 + x1) * scale * 0.5, cy - (y0 + y1) * scale * 0.5],
                locked: true,
                crop: None,
                crop_circle: None,
                break_mm: None,
                link: None,
                source_scene: spec.scene_id.clone(),
                camera_override: spec.camera_override,
                detail: None,
                show_label: false,
            });
        }
        sheets.push(Sheet {
            id: format!("sheet-{}", index + 1),
            title: title.into(),
            width,
            height,
            views,
            marks: vec![],
            annotations: vec![],
            master: true,
            template: None,
            bom: variant == "production",
            balloons: variant == "production",
            bom_offset: 0,
            bom_layout: None,
            layers: HashMap::new(),
            revisions: vec![],
        });
    }
    if options.sheet_views.is_empty() && sheets.iter().any(|sheet| sheet.bom) {
        let capacity = ((height - 58.0) / 5.0).floor().clamp(8.0, 200.0) as usize;
        for offset in (8..scene.parts.len()).step_by(capacity) {
            if sheets.len() == 12 {
                warnings.push(
                    "Daftar potong melebihi kapasitas 12 lembar. Pilih bagian yang akan dicetak."
                        .into(),
                );
                break;
            }
            sheets.push(Sheet {
                id: format!("sheet-{}", sheets.len() + 1),
                title: "Lanjutan daftar potong".into(),
                width,
                height,
                views: vec![],
                marks: vec![],
                annotations: vec![],
                master: true,
                template: None,
                bom: true,
                balloons: false,
                bom_offset: offset,
                bom_layout: None,
                layers: HashMap::new(),
                revisions: vec![],
            });
        }
    }
    let name = if options.project.trim().is_empty() {
        scene.name.clone()
    } else {
        options.project.clone()
    };
    Ok(Document {
        schema_version: 1,
        model_key: scene.model_key.clone(),
        project: name,
        options,
        sheets,
        master: vec![],
        parts: scene.parts.clone(),
        scenes: scene.scenes.clone(),
        warnings,
    })
}

fn title_marks(doc: &Document, sheet: &Sheet, number: usize) -> Vec<Mark> {
    let options = &doc.options;
    let mode = sheet
        .template
        .as_deref()
        .unwrap_or(options.template.as_str());
    if mode == "blank" {
        return vec![];
    }
    let margin = options.margin_mm.clamp(5.0, 25.0);
    let left = if mode == "iso" {
        margin.max(20.0)
    } else {
        margin
    };
    let right = sheet.width - margin;
    let top = sheet.height - margin;
    if mode == "frame" {
        return vec![rect("00_BORDER", [left, margin, right, top])];
    }
    if mode == "compact" {
        let box_w = 96.0_f64.min((right - left).max(40.0));
        let bx = right - box_w;
        let head_y = margin + 15.0;
        let scale = sheet
            .views
            .first()
            .map_or(String::new(), |view| scale_text(view.scale));
        return vec![
            rect("00_BORDER", [left, margin, right, top]),
            rect("00_BORDER", [bx, margin, right, head_y]),
            line("00_BORDER", [bx, margin + 7.5], [right, margin + 7.5]),
            line("00_BORDER", [right - 34.0, margin], [right - 34.0, margin + 7.5]),
            text("07_ANNO", [bx + 2.5, margin + 10.0], &doc.project, 2.8),
            text("07_ANNO", [bx + 2.5, margin + 3.0], &sheet.title, 2.1),
            text(
                "07_ANNO",
                [right - 31.5, margin + 3.0],
                format!(
                    "{:02}/{:02} {}",
                    number,
                    doc.sheets.len(),
                    scale
                ),
                2.0,
            ),
        ];
    }
    let head_y = margin + 19.0;
    let mut marks = vec![
        rect("00_BORDER", [left, margin, right, top]),
        line("00_BORDER", [left, head_y], [right, head_y]),
        text("07_ANNO", [left + 4.0, margin + 12.0], &doc.project, 3.5),
        text(
            "07_ANNO",
            [left + 4.0, margin + 6.0],
            format!("{} · {}", sheet.title, options.client),
            2.5,
        ),
        text(
            "07_ANNO",
            [right - 49.0, margin + 12.0],
            format!(
                "{:02}/{:02} · Rev {}",
                number,
                doc.sheets.len(),
                options.revision
            ),
            3.0,
        ),
        text("07_ANNO", [right - 49.0, margin + 6.0], &options.date, 2.2),
        text(
            "07_ANNO",
            [left + 4.0, margin + 2.0],
            format!(
                "Gambar {}    Periksa {}",
                options.drawn_by, options.checked_by
            ),
            1.8,
        ),
    ];
    let scale = sheet
        .views
        .first()
        .map_or("".into(), |view| scale_text(view.scale));
    marks.push(text("07_ANNO", [right - 94.0, margin + 12.0], scale, 2.5));
    let projection_x = right - 70.0;
    let circle_x = if options.projection == "first" {
        projection_x + 9.0
    } else {
        projection_x - 2.0
    };
    let frustum_x = if options.projection == "first" {
        projection_x
    } else {
        projection_x + 2.0
    };
    marks.push(Mark::new(
        "07_ANNO",
        Shape::Arc {
            c: [circle_x, margin + 7.0],
            r: 2.2,
            start: 0.0,
            sweep: TAU,
        },
    ));
    marks.push(Mark::new(
        "07_ANNO",
        Shape::Path {
            points: vec![
                [frustum_x, margin + 4.0],
                [frustum_x, margin + 10.0],
                [frustum_x + 5.0, margin + 9.0],
                [frustum_x + 5.0, margin + 5.0],
            ],
            closed: true,
            fill: false,
        },
    ));
    if options.zones {
        for i in 0..8 {
            let x = left + (right - left) * (i as f64 + 0.5) / 8.0;
            marks.push(text("07_ANNO", [x, top + 2.0], (i + 1).to_string(), 2.0));
        }
        for i in 0..6 {
            let y = margin + (top - margin) * (i as f64 + 0.5) / 6.0;
            marks.push(text(
                "07_ANNO",
                [left - 5.0, y],
                ((b'F' - i) as char).to_string(),
                2.0,
            ));
        }
    }
    if matches!(options.paper.as_str(), "A2" | "A1" | "A0") {
        let mut x = right - 190.0;
        while x > left {
            marks.push(line("00_BORDER", [x, margin - 3.0], [x, margin]));
            x -= 190.0;
        }
    }
    marks
}

fn fill_rect(layer: &str, [x0, y0, x1, y1]: [f64; 4], color: [u8; 3]) -> Mark {
    let mut mark = Mark::new(
        layer,
        Shape::Path {
            points: vec![[x0, y0], [x1, y0], [x1, y1], [x0, y1]],
            closed: true,
            fill: true,
        },
    );
    mark.color = Some(color);
    mark
}

fn clip_chars(s: &str, max_chars: usize) -> String {
    let count = s.chars().count();
    if count <= max_chars || max_chars < 2 {
        s.chars().take(max_chars).collect()
    } else {
        let mut out: String = s.chars().take(max_chars - 1).collect();
        out.push('…');
        out
    }
}

fn bom_marks(doc: &Document, sheet: &Sheet) -> Vec<Mark> {
    let margin = doc.options.margin_mm.clamp(5.0, 25.0);
    let left_margin = margin.max(20.0);
    let layout = sheet.bom_layout.clone().unwrap_or_else(|| BomLayout {
        x: left_margin + 4.0,
        y: sheet.height - margin - 6.0,
        width: (sheet.width - left_margin - margin - 8.0).clamp(110.0, 178.0),
        font_mm: 2.1,
        max_rows: if sheet.bom_offset > 0 {
            ((sheet.height - 58.0) / 4.6).floor().clamp(8.0, 200.0) as usize
        } else {
            12
        },
    });
    let x = layout.x;
    let y = layout.y;
    let width = layout.width.clamp(80.0, sheet.width);
    let font_mm = layout.font_mm.clamp(1.4, 4.5);
    let capacity = layout.max_rows.clamp(1, 200);
    let title_h = 6.0;
    let head_h = 5.2;
    let row_h = (font_mm * 2.2).max(4.4);
    let ratios = [0.075, 0.315, 0.24, 0.275, 0.095];
    let mut col_x = Vec::with_capacity(6);
    let mut acc = x;
    col_x.push(acc);
    for r in ratios {
        acc += width * r;
        col_x.push(acc);
    }

    let rows: Vec<_> = doc
        .parts
        .iter()
        .enumerate()
        .skip(sheet.bom_offset)
        .take(capacity)
        .collect();
    let total_h = title_h + head_h + rows.len() as f64 * row_h;
    let bottom_y = y - total_h;
    let header_y = y - title_h;
    let body_y = header_y - head_h;

    let mut marks = vec![
        fill_rect("00_BORDER", [x, header_y, x + width, y], [230, 238, 248]),
        fill_rect("00_BORDER", [x, body_y, x + width, header_y], [242, 246, 251]),
        text("07_ANNO", [x + 2.2, y - 4.2], "Daftar potong", (font_mm * 1.25).min(3.2)),
    ];
    for (i, title) in ["No.", "Bagian", "Material", "P × L × T (mm)", "Qty"]
        .into_iter()
        .enumerate()
    {
        marks.push(text("07_ANNO", [col_x[i] + 1.5, header_y - 3.6], title, font_mm));
    }

    for (row_idx, (i, part)) in rows.iter().enumerate() {
        let row_top = body_y - row_idx as f64 * row_h;
        let row_bot = row_top - row_h;
        if row_idx % 2 == 1 {
            marks.push(fill_rect(
                "00_BORDER",
                [x, row_bot, x + width, row_top],
                [247, 250, 253],
            ));
        }
        let [a, b, c] = part.dimensions;
        let count = if part.count == 0 { 1 } else { part.count };
        let values = [
            (i + 1).to_string(),
            part.label.clone(),
            part.material.clone(),
            format!("{a:.1} × {b:.1} × {c:.1}"),
            count.to_string(),
        ];
        for (col_idx, value) in values.into_iter().enumerate() {
            let col_w = col_x[col_idx + 1] - col_x[col_idx];
            let max_chars = ((col_w - 3.0) / (font_mm * 0.52)).floor().max(2.0) as usize;
            let text_val = clip_chars(&value, max_chars);
            let tx = if col_idx == 4 {
                (col_x[col_idx + 1] - 1.5 - text_val.len() as f64 * font_mm * 0.52)
                    .max(col_x[col_idx] + 1.2)
            } else {
                col_x[col_idx] + 1.5
            };
            marks.push(text(
                "07_ANNO",
                [tx, row_bot + (row_h - font_mm) * 0.55],
                text_val,
                font_mm,
            ));
        }
        let mut hline = line("00_BORDER", [x, row_bot], [x + width, row_bot]);
        hline.weight = Some(0.12);
        marks.push(hline);
    }

    let mut top_rule = line("00_BORDER", [x, header_y], [x + width, header_y]);
    top_rule.weight = Some(0.24);
    let mut head_rule = line("00_BORDER", [x, body_y], [x + width, body_y]);
    head_rule.weight = Some(0.24);
    marks.push(top_rule);
    marks.push(head_rule);
    for &vx in &col_x[1..5] {
        let mut vline = line("00_BORDER", [vx, bottom_y], [vx, header_y]);
        vline.weight = Some(0.13);
        marks.push(vline);
    }
    let mut outer = rect("00_BORDER", [x, bottom_y, x + width, y]);
    outer.weight = Some(0.35);
    marks.push(outer);

    let shown_end = sheet.bom_offset + rows.len();
    if sheet.bom_offset == 0 && doc.parts.len() > shown_end {
        marks.push(text(
            "07_ANNO",
            [x + 1.5, bottom_y - 3.5],
            format!("{} baris lanjutan tersedia di panel", doc.parts.len() - shown_end),
            (font_mm * 0.9).max(1.6),
        ));
    }
    marks
}

fn clip(a: Point, b: Point, bounds: [f64; 4]) -> Option<[Point; 2]> {
    let [x0, y0, x1, y1] = bounds;
    let mut lo: f64 = 0.0;
    let mut hi: f64 = 1.0;
    for (p, q) in [
        (a[0] - x0, b[0] - x0),
        (a[1] - y0, b[1] - y0),
        (x1 - a[0], x1 - b[0]),
        (y1 - a[1], y1 - b[1]),
    ] {
        if p < 0.0 && q < 0.0 {
            return None;
        }
        if p < 0.0 {
            lo = lo.max(p / (p - q));
        }
        if q < 0.0 {
            hi = hi.min(p / (p - q));
        }
    }
    (hi > lo).then(|| [lerp(a, b, lo), lerp(a, b, hi)])
}

fn circle_clip(a: Point, b: Point, [x, y, radius]: [f64; 3]) -> Option<[Point; 2]> {
    let delta = crate::model::sub(b, a);
    let offset = crate::model::sub(a, [x, y]);
    let alpha = delta[0] * delta[0] + delta[1] * delta[1];
    if alpha <= 1e-14 {
        return None;
    }
    let beta = offset[0] * delta[0] + offset[1] * delta[1];
    let gamma = offset[0] * offset[0] + offset[1] * offset[1] - radius * radius;
    let discriminant = beta * beta - alpha * gamma;
    if discriminant <= 0.0 {
        return None;
    }
    let lo = ((-beta - discriminant.sqrt()) / alpha).max(0.0);
    let hi = ((-beta + discriminant.sqrt()) / alpha).min(1.0);
    (lo < hi).then(|| [lerp(a, b, lo), lerp(a, b, hi)])
}

fn clip_polygon_side(points: Vec<Point>, signed_distance: impl Fn(Point) -> f64) -> Vec<Point> {
    let Some(&last) = points.last() else {
        return points;
    };
    let mut previous = last;
    let mut before = signed_distance(last);
    let mut result = Vec::with_capacity(points.len() + 1);
    for point in points {
        let after = signed_distance(point);
        if (before >= 0.0) != (after >= 0.0) {
            result.push(lerp(previous, point, before / (before - after)));
        }
        if after >= 0.0 {
            result.push(point);
        }
        previous = point;
        before = after;
    }
    result
}

fn fill_clip(source: &[Point], [x0, y0, x1, y1]: [f64; 4], circle: Option<[f64; 3]>) -> Vec<Point> {
    let mut points = source.to_vec();
    for (axis, sign, limit) in [(0, 1.0, x0), (0, -1.0, x1), (1, 1.0, y0), (1, -1.0, y1)] {
        points = clip_polygon_side(points, |p| sign * (p[axis] - limit));
    }
    if let Some([x, y, r]) = circle {
        let radius = r * (TAU / 128.0).cos();
        for i in 0..64 {
            let (sin, cos) = ((i as f64 + 0.5) * TAU / 64.0).sin_cos();
            points = clip_polygon_side(points, |p| radius - (p[0] - x) * cos - (p[1] - y) * sin);
        }
    }
    points
}

fn view_marks(view: &Viewport) -> Vec<Mark> {
    if view.crop.is_none() && view.crop_circle.is_none() && view.break_mm.is_none() {
        return view
            .view
            .marks
            .iter()
            .map(|mark| mark.placed(view.scale, view.at))
            .collect();
    }
    let region = view.crop.unwrap_or([-1e10, -1e10, 1e10, 1e10]);
    let partitions = if let Some([left, right]) = view.break_mm {
        let shift = (right - left - 7.0 / view.scale).max(0.0);
        vec![
            ([region[0], region[1], region[2].min(left), region[3]], 0.0),
            (
                [region[0].max(right), region[1], region[2], region[3]],
                shift,
            ),
        ]
    } else {
        vec![(region, 0.0)]
    };
    let mut marks = Vec::new();
    for (region, shift) in partitions {
        let [x0, y0, x1, y1] = region;
        let at = [view.at[0] - shift * view.scale, view.at[1]];
        if x1 < x0 || y1 < y0 {
            continue;
        }
        for mark in &view.view.marks {
            let [a, b, c, d] = bounds(std::slice::from_ref(mark));
            if c < x0 || a > x1 || d < y0 || b > y1 {
                continue;
            }
            let inside = a >= x0
                && b >= y0
                && c <= x1
                && d <= y1
                && view.crop_circle.is_none_or(|[x, y, r]| {
                    [[a, b], [a, d], [c, b], [c, d]]
                        .into_iter()
                        .all(|[u, v]| (u - x).hypot(v - y) <= r * (TAU / 128.0).cos())
                });
            if inside {
                marks.push(mark.placed(view.scale, at));
                continue;
            }
            let steps = match &mark.shape {
                Shape::Line { a, b } => vec![*a, *b],
                Shape::Arc { c, r, start, sweep } => {
                    ellipse_points(*c, [*r, 0.0], [0.0, *r], *start, *sweep, 0.008)
                }
                Shape::Ellipse {
                    c,
                    u,
                    v,
                    start,
                    sweep,
                } => ellipse_points(*c, *u, *v, *start, *sweep, 0.008),
                Shape::Path {
                    points, fill: true, ..
                } => {
                    let points = fill_clip(points, region, view.crop_circle);
                    if points.len() >= 3 {
                        marks.push(
                            Mark {
                                shape: Shape::Path {
                                    points,
                                    closed: true,
                                    fill: true,
                                },
                                ..mark.clone()
                            }
                            .placed(view.scale, at),
                        );
                    }
                    continue;
                }
                Shape::Path { points, closed, .. } => {
                    let mut points = points.clone();
                    if *closed && let Some(&first) = points.first() {
                        points.push(first);
                    }
                    points
                }
                Shape::Text { .. } => continue,
            };
            for segment in steps.windows(2) {
                let Some([a, b]) = clip(segment[0], segment[1], region) else {
                    continue;
                };
                let clipped = match view.crop_circle {
                    Some(circle) => circle_clip(a, b, circle),
                    None => Some([a, b]),
                };
                if let Some([a, b]) = clipped {
                    marks.push(
                        Mark {
                            shape: Shape::Line { a, b },
                            ..mark.clone()
                        }
                        .placed(view.scale, at),
                    );
                }
            }
        }
    }
    marks
}

pub fn paper_marks(doc: &Document, sheet: &Sheet, number: usize) -> Vec<Mark> {
    let mut marks = if sheet.master {
        title_marks(doc, sheet, number)
    } else {
        vec![]
    };
    if sheet.master {
        marks.extend(doc.master.clone());
    }
    for view in &sheet.views {
        marks.extend(view_marks(view));
        let [x0, y0, _, y1] = view.crop.unwrap_or(view.view.bounds);
        if view.show_label {
            let base = [
                view.at[0] + x0 * view.scale,
                view.at[1] + y0 * view.scale - 5.0,
            ];
            marks.push(text(
                "07_ANNO",
                base,
                format!("{}  {}", view.view.title, scale_text(view.scale)),
                2.5,
            ));
            let distance = (20.0 / view.scale).max(1.0);
            let nominal = 10.0_f64.powf(distance.log10().floor());
            let delta = if distance >= nominal * 5.0 {
                nominal * 5.0
            } else if distance >= nominal * 2.0 {
                nominal * 2.0
            } else {
                nominal
            };
            let ax = base[0];
            let bx = ax + delta * view.scale;
            let y = base[1] - 3.2;
            marks.extend([
                line("07_ANNO", [ax, y], [bx, y]),
                line("07_ANNO", [ax, y - 0.7], [ax, y + 0.7]),
                line("07_ANNO", [bx, y - 0.7], [bx, y + 0.7]),
                text("07_ANNO", [bx + 0.9, y - 0.35], format!("{delta} mm"), 1.7),
            ]);
        }
        if let Some([from, to]) = view.break_mm {
            for x in [from, to - (to - from - 7.0 / view.scale).max(0.0)] {
                let x = x * view.scale + view.at[0];
                let y0 = y0 * view.scale + view.at[1];
                let y1 = y1 * view.scale + view.at[1];
                marks.push(Mark::new(
                    "08_DETAIL",
                    Shape::Path {
                        points: vec![
                            [x, y0],
                            [x, (y0 + y1) * 0.5 - 1.5],
                            [x - 1.3, (y0 + y1) * 0.5],
                            [x + 1.3, (y0 + y1) * 0.5 + 1.5],
                            [x, y1],
                        ],
                        closed: false,
                        fill: false,
                    },
                ));
            }
        }
    }
    marks.extend(sheet.marks.clone());
    marks.extend(sheet.annotations.clone());
    if sheet.bom {
        marks.extend(bom_marks(doc, sheet));
    }
    if sheet.balloons {
        marks.extend(balloon_marks(doc, sheet));
    }
    if sheet.bom {
        marks.extend(part_symbols(doc, sheet));
    }
    for (i, [rev, date, description]) in sheet.revisions.iter().rev().take(5).enumerate() {
        marks.push(text(
            "07_ANNO",
            [sheet.width - 100.0, 34.0 + i as f64 * 3.2],
            format!("{rev}   {date}   {description}"),
            2.2,
        ));
    }
    marks.retain_mut(|mark| apply_layer(mark, sheet, doc.options.hidden));
    marks
}

pub fn model_marks(doc: &Document, sheet: &Sheet, view: usize) -> Result<Vec<Mark>, &'static str> {
    let selected = sheet
        .views
        .get(view)
        .ok_or("Pilih viewport untuk DXF model 1:1.")?;
    Ok(selected
        .view
        .marks
        .iter()
        .chain(&selected.view.snap_marks)
        .filter(|mark| !matches!(mark.shape, Shape::Path { fill: true, .. }))
        .cloned()
        .filter_map(|mut mark| apply_layer(&mut mark, sheet, doc.options.hidden).then_some(mark))
        .collect())
}

pub fn width(mark: &Mark) -> f64 {
    mark.weight.unwrap_or_else(|| layer(&mark.layer).width)
}

pub fn dash(mark: &Mark) -> &[f64] {
    mark.dash
        .as_deref()
        .unwrap_or_else(|| layer(&mark.layer).dash)
}

fn apply_layer(mark: &mut Mark, sheet: &Sheet, show_hidden: bool) -> bool {
    let config = sheet.layers.get(&mark.layer);
    if !layer(&mark.layer).plot
        || !config
            .and_then(|setting| setting.visible)
            .unwrap_or(show_hidden || mark.layer != "03_HIDDEN")
    {
        return false;
    }
    if let Some(config) = config {
        if !matches!(mark.shape, Shape::Path { fill: true, .. })
            && let Some(color) = config
                .color
                .as_deref()
                .and_then(|hex| hex.strip_prefix('#'))
            && color.len() == 6
            && let Ok(rgb) = u32::from_str_radix(color, 16)
        {
            mark.color = Some([(rgb >> 16) as u8, (rgb >> 8) as u8, rgb as u8]);
        }
        mark.weight = config.weight.filter(|weight| (0.01..=4.0).contains(weight));
        mark.dash = config.dash.clone().filter(|pattern| {
            pattern.len() <= 10 && pattern.iter().all(|n| (0.01..=50.0).contains(n))
        });
    }
    true
}

fn balloon_marks(doc: &Document, sheet: &Sheet) -> Vec<Mark> {
    let Some(view) = sheet.views.first() else {
        return vec![];
    };
    let mut result = Vec::new();
    let start = sheet.height - 22.0;
    for (index, part) in doc.parts.iter().enumerate().take(40) {
        let prefix = format!("{}/", part.id);
        let target = view
            .view
            .marks
            .iter()
            .chain(&view.view.snap_marks)
            .find_map(|mark| {
                if !mark.source.starts_with(&prefix) {
                    return None;
                }
                match mark.shape {
                    Shape::Line { a, b } => Some(lerp(a, b, 0.5)),
                    Shape::Arc { c, .. } => Some(c),
                    _ => None,
                }
            });
        if let Some(point) = target {
            let at = [
                view.at[0] + point[0] * view.scale,
                view.at[1] + point[1] * view.scale,
            ];
            let rows = ((start - 86.0) / 5.8).floor().max(1.0) as usize;
            let p = [
                sheet.width - 20.0 - 9.0 * (index / rows) as f64,
                start - (index % rows) as f64 * 5.8,
            ];
            result.extend([
                line("07_ANNO", at, [p[0] - 2.5, p[1]]),
                Mark::new(
                    "07_ANNO",
                    Shape::Arc {
                        c: p,
                        r: 2.5,
                        start: 0.0,
                        sweep: TAU,
                    },
                ),
                text(
                    "07_ANNO",
                    [p[0] - 1.0, p[1] - 0.75],
                    (index + 1).to_string(),
                    2.0,
                ),
            ]);
        }
    }
    result
}

fn part_symbols(doc: &Document, sheet: &Sheet) -> Vec<Mark> {
    let Some(view) = sheet.views.first() else {
        return vec![];
    };
    let mut result = Vec::new();
    for part in doc.parts.iter().take(30) {
        if !matches!(part.grain.as_str(), "x" | "y") && part.edging.is_empty() {
            continue;
        }
        let prefix = format!("{}/", part.id);
        let marks: Vec<_> = view
            .view
            .marks
            .iter()
            .filter(|mark| mark.source.starts_with(&prefix) && mark.layer == "02_VISIBLE")
            .cloned()
            .collect();
        if marks.is_empty() {
            continue;
        }
        let [x0, y0, x1, y1] = crate::model::bounds(&marks);
        let center = [
            view.at[0] + (x0 + x1) * 0.5 * view.scale,
            view.at[1] + (y0 + y1) * 0.5 * view.scale,
        ];
        if matches!(part.grain.as_str(), "x" | "y") {
            let (start, tip, wing_a, wing_b) = if part.grain == "x" {
                (
                    [center[0] - 5.0, center[1]],
                    [center[0] + 5.0, center[1]],
                    [center[0] + 3.0, center[1] + 1.2],
                    [center[0] + 3.0, center[1] - 1.2],
                )
            } else {
                (
                    [center[0], center[1] - 5.0],
                    [center[0], center[1] + 5.0],
                    [center[0] + 1.2, center[1] + 3.0],
                    [center[0] - 1.2, center[1] + 3.0],
                )
            };
            result.extend([
                line("07_ANNO", start, tip),
                line("07_ANNO", tip, wing_a),
                line("07_ANNO", tip, wing_b),
            ]);
        }
        if !part.edging.is_empty() {
            result.push(text(
                "07_ANNO",
                [center[0] - 5.0, center[1] - 4.0],
                part.edging.join(", "),
                2.0,
            ));
        }
    }
    result
}
