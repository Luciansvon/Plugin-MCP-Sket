use crate::doc::{Document, model_marks, paper_marks, plot_color};
use crate::model::{Mark, Point, Shape, ellipse_point};
use serde::Deserialize;
use std::{fmt::Write, io::Write as IoWrite};

pub const FONT: &[u8] = include_bytes!("../assets/NotoSans-Regular.ttf");

#[derive(Deserialize)]
#[serde(default)]
pub struct ExportOptions {
    pub format: String,
    pub space: String,
    pub sheet: usize,
    pub viewport: usize,
    pub range: Option<[usize; 2]>,
    pub dpi: u32,
}

impl Default for ExportOptions {
    fn default() -> Self {
        Self {
            format: "pdf".into(),
            space: "paper".into(),
            sheet: 0,
            viewport: 0,
            range: None,
            dpi: 300,
        }
    }
}

#[derive(Clone, Copy)]
pub enum PathOp {
    Move(Point),
    Line(Point),
    Cubic(Point, Point, Point),
    Close,
}

fn bezier_arc(c: Point, u: Point, v: Point, start: f64, sweep: f64) -> Vec<PathOp> {
    let turns = (sweep.abs() / (std::f64::consts::PI / 8.0))
        .ceil()
        .clamp(1.0, 32.0) as usize;
    let step = sweep / turns as f64;
    let k = 4.0 / 3.0 * (step * 0.25).tan();
    let point = |t| ellipse_point(c, u, v, t);
    let dir = |t: f64| {
        [
            v[0] * t.cos() - u[0] * t.sin(),
            v[1] * t.cos() - u[1] * t.sin(),
        ]
    };
    let mut path = vec![PathOp::Move(point(start))];
    for i in 0..turns {
        let a = start + step * i as f64;
        let b = a + step;
        let first = point(a);
        let last = point(b);
        let da = dir(a);
        let db = dir(b);
        path.push(PathOp::Cubic(
            [first[0] + k * da[0], first[1] + k * da[1]],
            [last[0] - k * db[0], last[1] - k * db[1]],
            last,
        ));
    }
    path
}

pub fn path_ops(shape: &Shape) -> Vec<PathOp> {
    match shape {
        Shape::Line { a, b } => vec![PathOp::Move(*a), PathOp::Line(*b)],
        Shape::Path { points, closed, .. } => {
            let Some((&first, rest)) = points.split_first() else {
                return vec![];
            };
            let mut ops = vec![PathOp::Move(first)];
            ops.extend(rest.iter().map(|point| PathOp::Line(*point)));
            if *closed {
                ops.push(PathOp::Close);
            }
            ops
        }
        Shape::Arc { c, r, start, sweep } => bezier_arc(*c, [*r, 0.0], [0.0, *r], *start, *sweep),
        Shape::Ellipse {
            c,
            u,
            v,
            start,
            sweep,
        } => bezier_arc(*c, *u, *v, *start, *sweep),
        Shape::Text { .. } => vec![],
    }
}

fn xml(text: &str) -> String {
    text.chars()
        .map(|ch| match ch {
            '&' => "&amp;".into(),
            '<' => "&lt;".into(),
            '>' => "&gt;".into(),
            '"' => "&quot;".into(),
            '\n' | '\r' | '\t' => " ".into(),
            c if c.is_control() => String::new(),
            c => c.to_string(),
        })
        .collect()
}

fn svg(marks: &[Mark], width: f64, height: f64, profile: &str) -> Vec<u8> {
    let mut data = format!(
        r#"<svg xmlns="http://www.w3.org/2000/svg" width="{width}mm" height="{height}mm" viewBox="0 0 {width} {height}">"#
    );
    for mark in marks {
        let line_width = crate::doc::width(mark);
        let line_dash = crate::doc::dash(mark);
        let [r, g, b] = plot_color(mark, profile);
        let color = format!("#{r:02x}{g:02x}{b:02x}");
        let y = |py: f64| height - py;
        if let Shape::Text {
            at: [a, b],
            text,
            height: size,
            angle,
        } = &mark.shape
        {
            let py = y(*b);
            let rotation = -angle.to_degrees();
            let _ = write!(
                data,
                r#"<text x="{a:.5}" y="{py:.5}" font-family="Noto Sans,sans-serif" font-size="{size:.5}" fill="{color}" transform="rotate({rotation:.4} {a:.5} {py:.5})">{}</text>"#,
                xml(text)
            );
            continue;
        }
        let mut path = String::new();
        for op in path_ops(&mark.shape) {
            match op {
                PathOp::Move(p) => {
                    let _ = write!(path, "M{:.5} {:.5}", p[0], y(p[1]));
                }
                PathOp::Line(p) => {
                    let _ = write!(path, "L{:.5} {:.5}", p[0], y(p[1]));
                }
                PathOp::Cubic(a, b, p) => {
                    let _ = write!(
                        path,
                        "C{:.5} {:.5} {:.5} {:.5} {:.5} {:.5}",
                        a[0],
                        y(a[1]),
                        b[0],
                        y(b[1]),
                        p[0],
                        y(p[1])
                    );
                }
                PathOp::Close => path.push('Z'),
            }
        }
        if matches!(mark.shape, Shape::Path { fill: true, .. }) {
            let _ = write!(data, r#"<path d="{path}" fill="{color}"/>"#);
        } else {
            let dash = line_dash
                .iter()
                .map(|x| x.to_string())
                .collect::<Vec<_>>()
                .join(" ");
            let value = if dash.is_empty() { "none" } else { &dash };
            let _ = write!(
                data,
                r#"<path d="{path}" stroke="{color}" fill="none" stroke-width="{}" stroke-dasharray="{value}"/>"#,
                line_width
            );
        }
    }
    data.push_str("</svg>\n");
    data.into_bytes()
}

fn png(
    sheet: &crate::doc::Sheet,
    marks: &[Mark],
    width: f64,
    height: f64,
    profile: &str,
    dpi: u32,
) -> Result<Vec<u8>, String> {
    use tiny_skia::{
        Color, FillRule, Mask, Paint, PathBuilder, Pixmap, PixmapPaint, PixmapRef,
        Stroke, StrokeDash, Transform,
    };
    if !matches!(dpi, 300 | 600) {
        return Err("Pilih PNG 300 atau 600 DPI.".into());
    }
    let ratio = f64::from(dpi) / 25.4;
    let w = (width * ratio).round() as u32;
    let h = (height * ratio).round() as u32;
    let font = fontdue::Font::from_bytes(FONT, fontdue::FontSettings::default())
        .map_err(str::to_string)?;
    let mut decoded_rasters = Vec::new();
    for view in &sheet.views {
        if let Some(raster) = &view.view.raster
            && let Some((rw, rh, mut rgba)) = crate::raster::decode_png_rgba(&raster.png_base64)
        {
            if profile == "gray" {
                for px in rgba.chunks_exact_mut(4) {
                    let g = (0.2126 * f64::from(px[0])
                        + 0.7152 * f64::from(px[1])
                        + 0.0722 * f64::from(px[2]))
                    .round() as u8;
                    px[0] = g;
                    px[1] = g;
                    px[2] = g;
                }
            }
            for px in rgba.chunks_exact_mut(4) {
                let a = u16::from(px[3]);
                px[0] = ((u16::from(px[0]) * a + 127) / 255) as u8;
                px[1] = ((u16::from(px[1]) * a + 127) / 255) as u8;
                px[2] = ((u16::from(px[2]) * a + 127) / 255) as u8;
            }
            decoded_rasters.push((view, raster, rw, rh, rgba));
        }
    }
    let has_rasters = !decoded_rasters.is_empty();
    let mut data = Vec::new();
    let mut encoder = png::Encoder::new(&mut data, w, h);
    encoder.set_color(png::ColorType::Rgba);
    encoder.set_depth(png::BitDepth::Eight);
    let ppi = (f64::from(dpi) / 0.0254).round() as u32;
    encoder.set_pixel_dims(Some(png::PixelDimensions {
        xppu: ppi,
        yppu: ppi,
        unit: png::Unit::Meter,
    }));
    let mut output = encoder.write_header().map_err(|error| error.to_string())?;
    let mark_bounds: Vec<_> = marks
        .iter()
        .map(|mark| vertical_bounds(&mark.shape, height, ratio))
        .collect();
    let mut stream = output.stream_writer().map_err(|error| error.to_string())?;
    for start in (0..h).step_by(224) {
        let rows = (h - start).min(224);
        let mut image = Pixmap::new(w, rows).ok_or("Gagal menyiapkan raster PNG.")?;
        image.fill(Color::WHITE);
        let point = |p: Point| {
            (
                (p[0] * ratio) as f32,
                ((height - p[1]) * ratio - f64::from(start)) as f32,
            )
        };
        for &(view, raster, rw, rh, ref rgba) in &decoded_rasters {
            let [bx0, by0, bx1, by1] = raster.bounds;
            let crop = view.crop.unwrap_or(view.view.bounds);
            let partitions = if let Some([left, right]) = view.break_mm {
                let shift = (right - left - 7.0 / view.scale).max(0.0);
                vec![
                    ([crop[0], crop[1], crop[2].min(left), crop[3]], 0.0),
                    ([crop[0].max(right), crop[1], crop[2], crop[3]], shift),
                ]
            } else {
                vec![(crop, 0.0)]
            };
            for ([cx0, cy0, cx1, cy1], shift) in partitions {
                if cx1 < cx0 || cy1 < cy0 {
                    continue;
                }
                let at = [view.at[0] - shift * view.scale, view.at[1]];
                let px0 = at[0] + bx0 * view.scale;
                let py1 = at[1] + by1 * view.scale;
                let sx = ((bx1 - bx0) * view.scale * ratio / f64::from(rw)) as f32;
                let sy = ((by1 - by0) * view.scale * ratio / f64::from(rh)) as f32;
                let tx = (px0 * ratio) as f32;
                let ty = ((height - py1) * ratio - f64::from(start)) as f32;
                let mut mask = Mask::new(w, rows);
                if let Some(m) = &mut mask {
                    if let Some([ucx, ucy, cr]) = view.crop_circle {
                        let (cx, cy) = point([at[0] + ucx * view.scale, at[1] + ucy * view.scale]);
                        if let Some(clip_path) = PathBuilder::from_circle(cx, cy, (cr * view.scale * ratio) as f32) {
                            m.fill_path(&clip_path, FillRule::Winding, false, Transform::identity());
                        }
                    } else {
                        let (mx0, my1) = point([at[0] + cx0 * view.scale, at[1] + cy1 * view.scale]);
                        let (mx1, my0) = point([at[0] + cx1 * view.scale, at[1] + cy0 * view.scale]);
                        if let Some(rect) = tiny_skia::Rect::from_ltrb(mx0, my1, mx1, my0) {
                            let clip_path = PathBuilder::from_rect(rect);
                            m.fill_path(&clip_path, FillRule::Winding, false, Transform::identity());
                        }
                    }
                }
                if let Some(src) = PixmapRef::from_bytes(rgba, rw, rh) {
                    image.draw_pixmap(
                        0,
                        0,
                        src,
                        &PixmapPaint::default(),
                        Transform::from_scale(sx, sy).post_translate(tx, ty),
                        mask.as_ref(),
                    );
                }
            }
        }
        for (mark, &[top, bottom]) in marks.iter().zip(&mark_bounds) {
            if bottom < f64::from(start) || top >= f64::from(start + rows) {
                continue;
            }
            if has_rasters
                && matches!(mark.shape, Shape::Path { fill: true, .. })
                && mark.layer == "02_VISIBLE"
                && !mark.source.is_empty()
            {
                continue;
            }
            let line_width = crate::doc::width(mark);
            let line_dash = crate::doc::dash(mark);
            let color = plot_color(mark, profile);
            if let Shape::Text {
                at,
                text,
                height,
                angle,
            } = &mark.shape
            {
                let (x, y) = point(*at);
                raster_text(
                    &mut image,
                    &font,
                    text,
                    [x, y],
                    (*height * ratio) as f32,
                    *angle as f32,
                    color,
                );
                continue;
            }
            let mut path = PathBuilder::new();
            for op in path_ops(&mark.shape) {
                match op {
                    PathOp::Move(p) => {
                        let (x, y) = point(p);
                        path.move_to(x, y);
                    }
                    PathOp::Line(p) => {
                        let (x, y) = point(p);
                        path.line_to(x, y);
                    }
                    PathOp::Cubic(a, b, p) => {
                        let (x1, y1) = point(a);
                        let (x2, y2) = point(b);
                        let (x, y) = point(p);
                        path.cubic_to(x1, y1, x2, y2, x, y);
                    }
                    PathOp::Close => path.close(),
                }
            }
            if let Some(path) = path.finish() {
                let mut paint = Paint::default();
                paint.set_color_rgba8(color[0], color[1], color[2], 255);
                if matches!(mark.shape, Shape::Path { fill: true, .. }) {
                    image.fill_path(
                        &path,
                        &paint,
                        FillRule::Winding,
                        Transform::identity(),
                        None,
                    );
                } else {
                    let stroke = Stroke {
                        width: (line_width * ratio) as f32,
                        dash: StrokeDash::new(
                            line_dash.iter().map(|n| (*n * ratio) as f32).collect(),
                            0.0,
                        ),
                        ..Stroke::default()
                    };
                    image.stroke_path(&path, &paint, &stroke, Transform::identity(), None);
                }
            }
        }
        stream
            .write_all(image.data())
            .map_err(|error| error.to_string())?;
    }
    stream.finish().map_err(|error| error.to_string())?;
    output.finish().map_err(|error| error.to_string())?;
    Ok(data)
}

fn vertical_bounds(shape: &Shape, height: f64, ratio: f64) -> [f64; 2] {
    let (lo, hi) = match shape {
        Shape::Text {
            at,
            text,
            height,
            angle,
        } => {
            let reach = (text.len() as f64 * angle.sin().abs() + 2.0) * height;
            (at[1] - reach, at[1] + reach)
        }
        Shape::Line { a, b } => (a[1].min(b[1]), a[1].max(b[1])),
        Shape::Path { points, .. } => points
            .iter()
            .fold((f64::INFINITY, f64::NEG_INFINITY), |(lo, hi), p| {
                (lo.min(p[1]), hi.max(p[1]))
            }),
        Shape::Arc { c, r, .. } => (c[1] - r, c[1] + r),
        Shape::Ellipse { c, u, v, .. } => {
            let r = u[1].hypot(v[1]);
            (c[1] - r, c[1] + r)
        }
    };
    [(height - hi - 2.0) * ratio, (height - lo + 2.0) * ratio]
}

fn raster_text(
    image: &mut tiny_skia::Pixmap,
    font: &fontdue::Font,
    text: &str,
    at: [f32; 2],
    size: f32,
    angle: f32,
    color: [u8; 3],
) {
    let width = image.width() as i32;
    let height = image.height() as i32;
    let (sin, cos) = angle.sin_cos();
    let mut cursor = 0.0;
    let data = image.data_mut();
    for ch in text.chars().take(1000) {
        let (m, bitmap) = font.rasterize(ch, size.clamp(1.0, 1000.0));
        for (index, alpha) in bitmap.into_iter().enumerate().filter(|(_, a)| *a > 0) {
            let u = cursor + m.xmin as f32 + (index % m.width) as f32;
            let v = -(m.ymin as f32 + m.height as f32 - (index / m.width) as f32);
            let x = (at[0] + u * cos + v * sin).round() as i32;
            let y = (at[1] - u * sin + v * cos).round() as i32;
            if !(0..width).contains(&x) || !(0..height).contains(&y) {
                continue;
            }
            let p = ((y * width + x) * 4) as usize;
            let alpha = u16::from(alpha);
            for (i, col) in color.into_iter().enumerate() {
                data[p + i] =
                    ((u16::from(data[p + i]) * (255 - alpha) + u16::from(col) * alpha) / 255) as u8;
            }
        }
        cursor += m.advance_width;
    }
}

pub fn render(doc: &Document, options: &ExportOptions) -> Result<Vec<u8>, String> {
    if doc.schema_version != 1 || doc.sheets.is_empty() || doc.sheets.len() > 12 {
        return Err("Versi atau jumlah lembar dokumen tidak didukung.".into());
    }
    let sheet = doc
        .sheets
        .get(options.sheet)
        .ok_or("Lembar ekspor tidak ditemukan.")?;
    if doc.sheets.iter().any(|sheet| {
        !(80.0..=2000.0).contains(&sheet.width) || !(80.0..=2000.0).contains(&sheet.height)
    }) {
        return Err("Ukuran kertas ekspor di luar batas.".into());
    }
    let profile = &doc.options.profile;
    if options.format == "pdf" {
        let [start, end] = options.range.unwrap_or([options.sheet, options.sheet]);
        if start > end || end >= doc.sheets.len() {
            return Err("Rentang PDF tidak valid.".into());
        }
        let pages = (start..=end)
            .map(|i| {
                let sheet = &doc.sheets[i];
                (sheet.width, sheet.height, paper_marks(doc, sheet, i + 1), sheet.views.as_slice())
            })
            .collect();
        return crate::export_pdf::render(pages, profile);
    }
    if options.format == "dxf" && options.space == "model" {
        return Ok(crate::export_dxf::render(
            &model_marks(doc, sheet, options.viewport)?,
            profile,
        ));
    }
    let marks = paper_marks(doc, sheet, options.sheet + 1);
    match options.format.as_str() {
        "dxf" => Ok(crate::export_dxf::render(&marks, profile)),
        "svg" => Ok(svg(&marks, sheet.width, sheet.height, profile)),
        "png" => png(sheet, &marks, sheet.width, sheet.height, profile, options.dpi),
        _ => Err("Format ekspor tidak dikenal.".into()),
    }
}
