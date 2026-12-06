use crate::doc::{LAYERS, layer, plot_color};
use crate::model::{Mark, Point, Shape, ellipse_points};
use std::{
    f64::consts::TAU,
    fmt::{Display, Write},
};

fn pair(text: &mut String, code: u16, value: impl Display) {
    let _ = writeln!(text, "{code}\n{value}");
}

fn point(text: &mut String, code: u16, point: Point) {
    pair(text, code, format_args!("{:.7}", point[0]));
    pair(text, code + 10, format_args!("{:.7}", point[1]));
}

fn line_type(layer: &str) -> &'static str {
    match layer {
        "03_HIDDEN" => "DASHED",
        "04_CENTER" => "CENTER",
        "08_DETAIL" => "PHANTOM",
        "99_DEFPOINTS" => "DOTTED",
        _ => "CONTINUOUS",
    }
}

fn entity(text: &mut String, heading: &str, subclass: &str, mark: &Mark, profile: &str) {
    pair(text, 0, heading);
    pair(text, 100, "AcDbEntity");
    pair(text, 8, layer(&mark.layer).id);
    if mark.weight.is_some() {
        pair(text, 370, (crate::doc::width(mark) * 100.0).round() as u32);
    }
    if profile != "mono" {
        let [r, g, b] = plot_color(mark, profile).map(u32::from);
        pair(text, 420, r * 65536 + g * 256 + b);
    }
    pair(text, 100, subclass);
}

fn path(text: &mut String, points: &[Point], closed: bool, mark: &Mark, profile: &str) {
    if points.len() < 2 {
        return;
    }
    entity(text, "LWPOLYLINE", "AcDbPolyline", mark, profile);
    pair(text, 90, points.len());
    pair(text, 70, u8::from(closed));
    for &p in points {
        point(text, 10, p);
    }
}

pub fn render(marks: &[Mark], profile: &str) -> Vec<u8> {
    let mut text = String::new();
    for (code, value) in [
        (0, "SECTION"),
        (2, "HEADER"),
        (9, "$ACADVER"),
        (1, "AC1027"),
        (9, "$INSUNITS"),
        (70, "4"),
        (9, "$MEASUREMENT"),
        (70, "1"),
        (0, "ENDSEC"),
        (0, "SECTION"),
        (2, "TABLES"),
        (0, "TABLE"),
        (2, "LTYPE"),
        (5, "60"),
        (330, "0"),
        (100, "AcDbSymbolTable"),
        (70, "5"),
    ] {
        pair(&mut text, code, value);
    }
    let types: [(&str, &[f64]); 5] = [
        ("CONTINUOUS", &[]),
        ("DASHED", &[3.0, -1.5]),
        ("CENTER", &[5.0, -1.0, 1.0, -1.0]),
        ("PHANTOM", &[4.0, -1.0, 1.0, -1.0]),
        ("DOTTED", &[0.0, -1.0]),
    ];
    for (name, pattern) in types {
        for (code, value) in [
            (0, "LTYPE"),
            (100, "AcDbSymbolTableRecord"),
            (100, "AcDbLinetypeTableRecord"),
            (2, name),
            (3, name),
        ] {
            pair(&mut text, code, value);
        }
        pair(&mut text, 70, 0);
        pair(&mut text, 72, 65);
        pair(&mut text, 73, pattern.len());
        pair(&mut text, 40, pattern.iter().map(|v| v.abs()).sum::<f64>());
        for dash in pattern {
            pair(&mut text, 49, dash);
            pair(&mut text, 74, 0);
        }
    }
    for (code, value) in [
        (0, "ENDTAB"),
        (0, "TABLE"),
        (2, "LAYER"),
        (5, "61"),
        (330, "0"),
        (100, "AcDbSymbolTable"),
        (70, "11"),
    ] {
        pair(&mut text, code, value);
    }
    for entry in &LAYERS {
        for (code, value) in [
            (0, "LAYER"),
            (100, "AcDbSymbolTableRecord"),
            (100, "AcDbLayerTableRecord"),
            (2, entry.id),
            (6, line_type(entry.id)),
        ] {
            pair(&mut text, code, value);
        }
        pair(&mut text, 70, 0);
        pair(&mut text, 62, 7);
        pair(&mut text, 290, u8::from(entry.plot));
        pair(&mut text, 370, (100.0 * entry.width).round() as u32);
    }
    for (code, value) in [
        (0, "LAYER"),
        (100, "AcDbSymbolTableRecord"),
        (100, "AcDbLayerTableRecord"),
        (2, "0"),
        (70, "0"),
        (62, "7"),
        (6, "CONTINUOUS"),
        (0, "ENDTAB"),
        (0, "ENDSEC"),
        (0, "SECTION"),
        (2, "ENTITIES"),
    ] {
        pair(&mut text, code, value);
    }
    for mark in marks {
        if !layer(&mark.layer).plot {
            continue;
        }
        match &mark.shape {
            Shape::Line { a, b } => {
                entity(&mut text, "LINE", "AcDbLine", mark, profile);
                point(&mut text, 10, *a);
                point(&mut text, 11, *b);
                pair(&mut text, 30, 0);
                pair(&mut text, 31, 0);
            }
            Shape::Path { points, closed, .. } => path(&mut text, points, *closed, mark, profile),
            Shape::Arc { c, r, start, sweep } if *r > 0.0 => {
                let full = sweep.abs() >= TAU - 1e-6;
                entity(
                    &mut text,
                    if full { "CIRCLE" } else { "ARC" },
                    "AcDbCircle",
                    mark,
                    profile,
                );
                point(&mut text, 10, *c);
                pair(&mut text, 30, 0);
                pair(&mut text, 40, format_args!("{r:.7}"));
                if !full {
                    let end = start + sweep;
                    let (start, end) = if *sweep < 0.0 {
                        (end, *start)
                    } else {
                        (*start, end)
                    };
                    pair(&mut text, 100, "AcDbArc");
                    pair(
                        &mut text,
                        50,
                        format_args!("{:.7}", start.to_degrees().rem_euclid(360.0)),
                    );
                    pair(
                        &mut text,
                        51,
                        format_args!("{:.7}", end.to_degrees().rem_euclid(360.0)),
                    );
                }
            }
            Shape::Arc { .. } => {}
            Shape::Ellipse {
                c,
                u,
                v,
                start,
                sweep,
            } => {
                let mut points = ellipse_points(*c, *u, *v, *start, *sweep, 0.006);
                let closed = sweep.abs() >= TAU - 1e-6;
                if closed {
                    points.pop();
                }
                path(&mut text, &points, closed, mark, profile);
            }
            Shape::Text {
                at,
                text: value,
                height,
                angle,
            } => {
                entity(&mut text, "TEXT", "AcDbText", mark, profile);
                point(&mut text, 10, *at);
                pair(&mut text, 30, 0);
                pair(&mut text, 40, height);
                pair(&mut text, 1, value.replace(['\r', '\n'], " "));
                pair(&mut text, 50, angle.to_degrees());
                pair(&mut text, 100, "AcDbText");
            }
        }
    }
    pair(&mut text, 0, "ENDSEC");
    pair(&mut text, 0, "EOF");
    text.into_bytes()
}
