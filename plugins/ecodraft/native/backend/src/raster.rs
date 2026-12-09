use crate::model::Point3;
use serde::{Deserialize, Serialize};
use std::io::Cursor;

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct RasterLayer {
    pub bounds: [f64; 4],
    pub width: u32,
    pub height: u32,
    pub png_base64: String,
}

pub struct RasterTri {
    pub p: [Point3; 3],
    pub color: [u8; 3],
}

fn edge(ax: f64, ay: f64, bx: f64, by: f64, px: f64, py: f64) -> f64 {
    (px - ax) * (by - ay) - (py - ay) * (bx - ax)
}

pub fn render_shaded(
    triangles: &[RasterTri],
    edges: &[(Point3, Point3)],
    bounds: [f64; 4],
    draw_edges: bool,
) -> Option<RasterLayer> {
    if triangles.is_empty() {
        return None;
    }
    let [bx0, by0, bx1, by1] = bounds;
    let span_x = bx1 - bx0;
    let span_y = by1 - by0;
    if !span_x.is_finite() || !span_y.is_finite() || span_x <= 1e-4 || span_y <= 1e-4 {
        return None;
    }

    let max_dim = 1440.0;
    let scale = max_dim / span_x.max(span_y);
    let width = ((span_x * scale).round() as u32).clamp(64, 1440);
    let height = ((span_y * scale).round() as u32).clamp(64, 1440);
    let sw = (width * 2) as usize;
    let sh = (height * 2) as usize;

    let mut zbuf = vec![f64::NEG_INFINITY; sw * sh];
    let mut rgba = vec![0u8; sw * sh * 4];
    let map_x = |x: f64| (x - bx0) / span_x * (sw as f64 - 1.0);
    let map_y = |y: f64| (by1 - y) / span_y * (sh as f64 - 1.0);

    let mut z_min = f64::INFINITY;
    let mut z_max = f64::NEG_INFINITY;

    for tri in triangles {
        let [p0, p1, p2] = tri.p;
        for pt in [p0, p1, p2] {
            z_min = z_min.min(pt[2]);
            z_max = z_max.max(pt[2]);
        }
        let (x0, y0, z0) = (map_x(p0[0]), map_y(p0[1]), p0[2]);
        let (x1, y1, z1) = (map_x(p1[0]), map_y(p1[1]), p1[2]);
        let (x2, y2, z2) = (map_x(p2[0]), map_y(p2[1]), p2[2]);

        let area = edge(x0, y0, x1, y1, x2, y2);
        if area.abs() < 1e-9 {
            continue;
        }
        let min_x = x0.min(x1).min(x2).floor().max(0.0) as usize;
        let max_x = (x0.max(x1).max(x2).ceil() as usize).min(sw - 1);
        let min_y = y0.min(y1).min(y2).floor().max(0.0) as usize;
        let max_y = (y0.max(y1).max(y2).ceil() as usize).min(sh - 1);

        for iy in min_y..=max_y {
            let py = iy as f64 + 0.5;
            for ix in min_x..=max_x {
                let px = ix as f64 + 0.5;
                let w0 = edge(x1, y1, x2, y2, px, py) / area;
                let w1 = edge(x2, y2, x0, y0, px, py) / area;
                let w2 = 1.0 - w0 - w1;
                if w0 >= -1e-4 && w1 >= -1e-4 && w2 >= -1e-4 {
                    let z = w0 * z0 + w1 * z1 + w2 * z2;
                    let idx = iy * sw + ix;
                    if z > zbuf[idx] {
                        zbuf[idx] = z;
                        let off = idx * 4;
                        rgba[off] = tri.color[0];
                        rgba[off + 1] = tri.color[1];
                        rgba[off + 2] = tri.color[2];
                        rgba[off + 3] = 255;
                    }
                }
            }
        }
    }

    if draw_edges && !edges.is_empty() {
        let z_bias = (z_max - z_min).max(1.0) * 0.006;
        for &(a, b) in edges {
            let (ax, ay, az) = (map_x(a[0]), map_y(a[1]), a[2]);
            let (bx, by, bz) = (map_x(b[0]), map_y(b[1]), b[2]);
            let steps = ((bx - ax).abs().max((by - ay).abs()) * 1.5).ceil().max(1.0) as usize;
            for step in 0..=steps {
                let t = step as f64 / steps as f64;
                let cx = (ax + (bx - ax) * t).round() as isize;
                let cy = (ay + (by - ay) * t).round() as isize;
                let pz = az + (bz - az) * t;
                if cx < 0 || cy < 0 || cx >= sw as isize || cy >= sh as isize {
                    continue;
                }
                let center_idx = cy as usize * sw + cx as usize;
                if pz + z_bias < zbuf[center_idx] {
                    continue;
                }
                for dy in 0..=1isize {
                    for dx in 0..=1isize {
                        let ix = cx + dx;
                        let iy = cy + dy;
                        if ix < 0 || iy < 0 || ix >= sw as isize || iy >= sh as isize {
                            continue;
                        }
                        let idx = iy as usize * sw + ix as usize;
                        if pz + z_bias >= zbuf[idx] {
                            let off = idx * 4;
                            let a = 235u16;
                            if rgba[off + 3] == 0 {
                                rgba[off] = 24;
                                rgba[off + 1] = 36;
                                rgba[off + 2] = 48;
                                rgba[off + 3] = 235;
                            } else {
                                let inv = 255 - a;
                                rgba[off] = ((24 * a + u16::from(rgba[off]) * inv + 127) / 255) as u8;
                                rgba[off + 1] = ((36 * a + u16::from(rgba[off + 1]) * inv + 127) / 255) as u8;
                                rgba[off + 2] = ((48 * a + u16::from(rgba[off + 2]) * inv + 127) / 255) as u8;
                                rgba[off + 3] = 255;
                            }
                        }
                    }
                }
            }
        }
    }

    let mut out = vec![0u8; (width * height * 4) as usize];
    for y in 0..height as usize {
        for x in 0..width as usize {
            let mut r = 0u32;
            let mut g = 0u32;
            let mut b = 0u32;
            let mut a = 0u32;
            for dy in 0..2 {
                for dx in 0..2 {
                    let src = ((y * 2 + dy) * sw + (x * 2 + dx)) * 4;
                    let alpha = u32::from(rgba[src + 3]);
                    r += u32::from(rgba[src]) * alpha;
                    g += u32::from(rgba[src + 1]) * alpha;
                    b += u32::from(rgba[src + 2]) * alpha;
                    a += alpha;
                }
            }
            let dst = (y * width as usize + x) * 4;
            if a > 0 {
                out[dst] = (r / a) as u8;
                out[dst + 1] = (g / a) as u8;
                out[dst + 2] = (b / a) as u8;
                out[dst + 3] = (a / 4) as u8;
            }
        }
    }

    let mut png_bytes = Vec::new();
    {
        let mut encoder = png::Encoder::new(&mut png_bytes, width, height);
        encoder.set_color(png::ColorType::Rgba);
        encoder.set_depth(png::BitDepth::Eight);
        encoder.set_compression(png::Compression::Fast);
        let mut writer = encoder.write_header().ok()?;
        writer.write_image_data(&out).ok()?;
    }

    Some(RasterLayer {
        bounds,
        width,
        height,
        png_base64: encode_base64(&png_bytes),
    })
}

fn rgba_buffer_limit(width: u32, height: u32) -> Option<usize> {
    let bytes = (width as usize)
        .checked_mul(height as usize)?
        .checked_mul(4)?;
    (bytes > 0 && bytes <= crate::MAX_ARTIFACT_BYTES).then_some(bytes)
}

pub fn decode_png_rgba(png_base64: &str) -> Option<(u32, u32, Vec<u8>)> {
    let bytes = decode_base64(png_base64)?;
    let mut decoder = png::Decoder::new(Cursor::new(bytes));
    decoder.set_transformations(png::Transformations::ALPHA | png::Transformations::EXPAND);
    let mut reader = decoder.read_info().ok()?;
    let (width, height) = {
        let info = reader.info();
        (info.width, info.height)
    };
    rgba_buffer_limit(width, height)?;
    let mut buf = vec![0; reader.output_buffer_size()?];
    let info = reader.next_frame(&mut buf).ok()?;
    if info.color_type != png::ColorType::Rgba || info.bit_depth != png::BitDepth::Eight {
        return None;
    }
    buf.truncate(info.buffer_size());
    Some((info.width, info.height, buf))
}

pub fn to_horizontal_runs(
    png_base64: &str,
    max_width: u32,
) -> Option<(u32, u32, Vec<(u32, u32, u32, [u8; 3])>)> {
    let (w, h, rgba) = decode_png_rgba(png_base64)?;
    if w == 0 || h == 0 {
        return None;
    }
    let step = w.div_ceil(max_width.max(1)).max(1);
    let dw = w.div_ceil(step);
    let dh = h.div_ceil(step);
    let mut runs = Vec::new();
    for dy in 0..dh {
        let sy = (dy * step + step / 2).min(h - 1);
        let mut cur: Option<(u32, u32, [u8; 3])> = None;
        for dx in 0..dw {
            let sx = (dx * step + step / 2).min(w - 1);
            let off = ((sy * w + sx) * 4) as usize;
            if rgba[off + 3] < 96 {
                if let Some((x0, x1, rgb)) = cur.take() {
                    runs.push((dy, x0, x1, rgb));
                }
                continue;
            }
            let px = [rgba[off], rgba[off + 1], rgba[off + 2]];
            match &mut cur {
                Some((_, x1, rgb))
                    if px[0].abs_diff(rgb[0]) <= 3
                        && px[1].abs_diff(rgb[1]) <= 3
                        && px[2].abs_diff(rgb[2]) <= 3 =>
                {
                    *x1 = dx + 1;
                }
                Some((x0, x1, rgb)) => {
                    runs.push((dy, *x0, *x1, *rgb));
                    cur = Some((dx, dx + 1, px));
                }
                None => {
                    cur = Some((dx, dx + 1, px));
                }
            }
        }
        if let Some((x0, x1, rgb)) = cur.take() {
            runs.push((dy, x0, x1, rgb));
        }
    }
    Some((dw, dh, runs))
}

const B64: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

pub fn encode_base64(data: &[u8]) -> String {
    let mut out = String::with_capacity(data.len().div_ceil(3) * 4);
    for chunk in data.chunks(3) {
        let b0 = u32::from(chunk[0]);
        let b1 = u32::from(chunk.get(1).copied().unwrap_or(0));
        let b2 = u32::from(chunk.get(2).copied().unwrap_or(0));
        let n = (b0 << 16) | (b1 << 8) | b2;
        out.push(B64[((n >> 18) & 63) as usize] as char);
        out.push(B64[((n >> 12) & 63) as usize] as char);
        out.push(if chunk.len() > 1 {
            B64[((n >> 6) & 63) as usize] as char
        } else {
            '='
        });
        out.push(if chunk.len() > 2 {
            B64[(n & 63) as usize] as char
        } else {
            '='
        });
    }
    out
}

pub fn decode_base64(input: &str) -> Option<Vec<u8>> {
    let bytes: Vec<u8> = input
        .bytes()
        .filter(|b| !b.is_ascii_whitespace())
        .collect();
    if bytes.len() % 4 != 0 {
        return None;
    }
    let mut out = Vec::with_capacity(bytes.len() / 4 * 3);
    for chunk in bytes.chunks_exact(4) {
        let val = |c: u8| -> Option<u32> {
            match c {
                b'A'..=b'Z' => Some(u32::from(c - b'A')),
                b'a'..=b'z' => Some(u32::from(c - b'a' + 26)),
                b'0'..=b'9' => Some(u32::from(c - b'0' + 52)),
                b'+' => Some(62),
                b'/' => Some(63),
                _ => None,
            }
        };
        let a = val(chunk[0])?;
        let b = val(chunk[1])?;
        let c = if chunk[2] == b'=' { 0 } else { val(chunk[2])? };
        let d = if chunk[3] == b'=' { 0 } else { val(chunk[3])? };
        let n = (a << 18) | (b << 12) | (c << 6) | d;
        out.push((n >> 16) as u8);
        if chunk[2] != b'=' {
            out.push(((n >> 8) & 0xFF) as u8);
        }
        if chunk[3] != b'=' {
            out.push((n & 0xFF) as u8);
        }
    }
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_rgba_buffer_sizes_beyond_artifact_budget() {
        assert_eq!(rgba_buffer_limit(2, 2), Some(16));
        assert!(rgba_buffer_limit(100_000, 100_000).is_none());
        assert!(rgba_buffer_limit(u32::MAX, u32::MAX).is_none());
    }

    #[test]
    fn z_buffer_occludes_back_triangle_and_encodes_valid_png() {
        let back = RasterTri {
            p: [[0.0, 0.0, 1.0], [100.0, 0.0, 1.0], [50.0, 100.0, 1.0]],
            color: [220, 40, 40],
        };
        let front = RasterTri {
            p: [[0.0, 0.0, 10.0], [100.0, 0.0, 10.0], [50.0, 100.0, 10.0]],
            color: [30, 80, 190],
        };
        let layer = render_shaded(&[front, back], &[], [0.0, 0.0, 100.0, 100.0], false)
            .expect("raster layer");
        let (w, h, rgba) = decode_png_rgba(&layer.png_base64).expect("valid png");
        assert_eq!((w, h), (layer.width, layer.height));
        let cx = (w / 2) as usize;
        let cy = (h * 2 / 3) as usize;
        let off = (cy * w as usize + cx) * 4;
        assert_eq!(&rgba[off..off + 4], &[30, 80, 190, 255]);
    }
}
