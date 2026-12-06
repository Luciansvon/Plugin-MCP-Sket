use crate::doc::plot_color;
use crate::export::{FONT, PathOp, path_ops};
use crate::model::{Mark, Point, Shape};
use krilla::{
    Document,
    color::rgb,
    geom::{PathBuilder, Point as PdfPoint, Transform},
    num::NormalizedF32,
    page::PageSettings,
    paint::{Fill, Stroke, StrokeDash},
    text::{Font, TextDirection},
};

const PT_PER_MM: f64 = 72.0 / 25.4;

pub fn render(
    pages: Vec<(f64, f64, Vec<Mark>, &[crate::doc::Viewport])>,
    profile: &str,
) -> Result<Vec<u8>, String> {
    let mut pdf = Document::new();
    let font = Font::new(FONT.to_vec().into(), 0).ok_or("Font plot tidak dapat dibaca.")?;
    for (width, height, marks, views) in pages {
        let settings =
            PageSettings::from_wh((width * PT_PER_MM) as f32, (height * PT_PER_MM) as f32)
                .ok_or("PDF tidak menerima ukuran lembar.")?;
        let mut page = pdf.start_page_with(settings);
        let mut surface = page.surface();
        let point = |p: Point| {
            (
                (p[0] * PT_PER_MM) as f32,
                ((height - p[1]) * PT_PER_MM) as f32,
            )
        };
        let mut raster_views = std::collections::HashSet::new();
        for view in views {
            let Some(raster) = &view.view.raster else {
                continue;
            };
            let Some((rw, rh, runs)) = crate::raster::to_horizontal_runs(&raster.png_base64, 480) else {
                continue;
            };
            raster_views.insert(view.id.as_str());
            let [bx0, by0, bx1, by1] = raster.bounds;
            let px_w = (bx1 - bx0) / f64::from(rw);
            let px_h = (by1 - by0) / f64::from(rh);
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
            surface.set_stroke(None);
            for (ry, x0, x1, rgb_px) in runs {
                let my0 = by1 - f64::from(ry + 1) * px_h - 0.04;
                let my1 = by1 - f64::from(ry) * px_h + 0.04;
                let mx0 = bx0 + f64::from(x0) * px_w;
                let mx1 = bx0 + f64::from(x1) * px_w;
                let col = if profile == "gray" {
                    let g = (0.2126 * f64::from(rgb_px[0])
                        + 0.7152 * f64::from(rgb_px[1])
                        + 0.0722 * f64::from(rgb_px[2]))
                    .round() as u8;
                    rgb::Color::new(g, g, g)
                } else {
                    rgb::Color::new(rgb_px[0], rgb_px[1], rgb_px[2])
                };
                surface.set_fill(Some(Fill {
                    paint: col.into(),
                    rule: Default::default(),
                    opacity: NormalizedF32::ONE,
                }));
                for &(region, shift) in &partitions {
                    let cy0 = my0.max(region[1]);
                    let cy1 = my1.min(region[3]);
                    if cy1 <= cy0 {
                        continue;
                    }
                    let mut span_lo = mx0.max(region[0]);
                    let mut span_hi = mx1.min(region[2]);
                    if let Some([ucx, ucy, cr]) = view.crop_circle {
                        let dy = (0.5 * (cy0 + cy1)) - ucy;
                        if dy.abs() >= cr {
                            continue;
                        }
                        let dx = (cr * cr - dy * dy).sqrt();
                        span_lo = span_lo.max(ucx - dx);
                        span_hi = span_hi.min(ucx + dx);
                    }
                    if span_hi <= span_lo {
                        continue;
                    }
                    let at = [view.at[0] - shift * view.scale, view.at[1]];
                    let (ax, ay) = point([at[0] + span_lo * view.scale, at[1] + cy0 * view.scale]);
                    let (bx, by) = point([at[0] + span_hi * view.scale, at[1] + cy1 * view.scale]);
                    if bx > ax && ay > by {
                        let mut pb = PathBuilder::new();
                        pb.move_to(ax, by);
                        pb.line_to(bx, by);
                        pb.line_to(bx, ay);
                        pb.line_to(ax, ay);
                        pb.close();
                        if let Some(rect_path) = pb.finish() {
                            surface.draw_path(&rect_path);
                        }
                    }
                }
            }
        }
        let has_rasters = !raster_views.is_empty();
        for mark in &marks {
            if has_rasters
                && matches!(mark.shape, Shape::Path { fill: true, .. })
                && mark.layer == "02_VISIBLE"
                && !mark.source.is_empty()
            {
                continue;
            }
            let line_width = crate::doc::width(mark);
            let line_dash = crate::doc::dash(mark);
            let [r, g, b] = plot_color(mark, profile);
            let color = rgb::Color::new(r, g, b);
            let fill = Fill {
                paint: color.into(),
                rule: Default::default(),
                opacity: NormalizedF32::ONE,
            };
            if let Shape::Text {
                at,
                text,
                height,
                angle,
            } = &mark.shape
            {
                let (x, y) = point(*at);
                surface.set_stroke(None);
                surface.set_fill(Some(fill));
                surface.push_transform(&Transform::from_rotate_at(
                    -angle.to_degrees() as f32,
                    x,
                    y,
                ));
                surface.draw_text(
                    PdfPoint::from_xy(x, y),
                    font.clone(),
                    (*height * PT_PER_MM) as f32,
                    text,
                    false,
                    TextDirection::Auto,
                );
                surface.pop();
                continue;
            }
            let mut path = PathBuilder::new();
            for command in path_ops(&mark.shape) {
                match command {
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
            let Some(path) = path.finish() else { continue };
            if matches!(mark.shape, Shape::Path { fill: true, .. }) {
                surface.set_stroke(None);
                surface.set_fill(Some(fill));
            } else {
                surface.set_fill(None);
                surface.set_stroke(Some(Stroke {
                    paint: color.into(),
                    width: (line_width * PT_PER_MM) as f32,
                    dash: (!line_dash.is_empty()).then(|| StrokeDash {
                        array: line_dash.iter().map(|x| (*x * PT_PER_MM) as f32).collect(),
                        offset: 0.0,
                    }),
                    ..Stroke::default()
                }));
            }
            surface.draw_path(&path);
        }
        surface.finish();
        page.finish();
    }
    pdf.finish()
        .map_err(|error| format!("PDF gagal dirakit: {error:?}"))
}
