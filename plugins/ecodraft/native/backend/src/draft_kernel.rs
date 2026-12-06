//! Geometry shared by the Rust worker and the drawing panel's WebAssembly module.

#[cfg(any(target_arch = "wasm32", test))]
const EPS: f64 = 0.0001;
const SCALES: [f64; 15] = [
    10.0,
    5.0,
    2.0,
    1.0,
    0.5,
    0.2,
    0.1,
    1.0 / 15.0,
    0.05,
    0.04,
    0.02,
    1.0 / 75.0,
    0.01,
    0.005,
    0.002,
];

pub fn standard_scale(fit: f64) -> f64 {
    SCALES
        .into_iter()
        .find(|ratio| *ratio <= fit)
        .unwrap_or(fit)
}

#[cfg(any(target_arch = "wasm32", test))]
mod interaction {
    use super::{EPS, standard_scale};

    // View codes: front, back, left, right, top, bottom. Columns are left,
    // right, up and down in the parent viewport's paper coordinate frame.
    const PROJECTED: [[u32; 4]; 6] = [
        [2, 3, 4, 5],
        [3, 2, 4, 5],
        [1, 0, 4, 5],
        [0, 1, 4, 5],
        [2, 3, 1, 0],
        [2, 3, 0, 1],
    ];

    #[unsafe(no_mangle)]
    pub extern "C" fn abi_version() -> u32 {
        1
    }

    // The low bit is the axis (0 = X, 1 = Y); the remaining bits identify the view.
    #[unsafe(no_mangle)]
    pub extern "C" fn projected_view(kind: u32, first_angle: u32, dx: f64, dy: f64) -> i32 {
        let Some(choices) = PROJECTED.get(kind as usize) else {
            return -1;
        };
        let reverse = first_angle != 0;
        let column = if dx.abs() >= dy.abs() {
            usize::from((dx > 0.0) != reverse)
        } else if (dy > 0.0) != reverse {
            2
        } else {
            3
        };
        (choices[column] * 2 + u32::from(column >= 2)) as i32
    }

    #[unsafe(no_mangle)]
    pub extern "C" fn paper_origin(center: f64, low: f64, high: f64, scale: f64) -> f64 {
        center - (low + high) * 0.5 * scale
    }

    #[unsafe(no_mangle)]
    pub extern "C" fn linked_coordinate(
        coordinate: u32,
        axis: u32,
        parent: f64,
        offset: f64,
    ) -> f64 {
        if coordinate == axis {
            parent + offset
        } else {
            parent
        }
    }

    #[unsafe(no_mangle)]
    pub extern "C" fn fitted_scale(
        width: f64,
        height: f64,
        view_width: f64,
        view_height: f64,
    ) -> f64 {
        let horizontal = (width - 45.0) / view_width.max(1.0);
        let vertical = (height - 60.0) / view_height.max(1.0);
        standard_scale(horizontal.min(vertical))
    }

    #[unsafe(no_mangle)]
    pub extern "C" fn distance_mm(dx: f64, dy: f64, dz: f64) -> f64 {
        dx.hypot(dy).hypot(dz)
    }

    #[unsafe(no_mangle)]
    pub extern "C" fn crop_bound(paper: f64, origin: f64, scale: f64) -> f64 {
        (paper - origin) / scale.max(1e-6)
    }

    #[unsafe(no_mangle)]
    pub extern "C" fn clamp_frame_edge(
        proposed: f64,
        opposite: f64,
        is_high: u32,
        min_span: f64,
    ) -> f64 {
        if is_high != 0 {
            proposed.max(opposite + min_span)
        } else {
            proposed.min(opposite - min_span)
        }
    }

    #[unsafe(no_mangle)]
    pub extern "C" fn unlocked_scale(current_scale: f64, old_span: f64, new_span: f64) -> f64 {
        (current_scale * (new_span / old_span.max(EPS))).clamp(1e-5, 100.0)
    }

    fn circumcircle(a: [f64; 2], b: [f64; 2], c: [f64; 2]) -> Option<[f64; 3]> {
        let [bx, by] = [b[0] - a[0], b[1] - a[1]];
        let [cx, cy] = [c[0] - a[0], c[1] - a[1]];
        let denominator = 2.0 * (bx * cy - by * cx);
        if denominator.abs() < EPS {
            return None;
        }
        let b2 = bx * bx + by * by;
        let c2 = cx * cx + cy * cy;
        let x = (cy * b2 - by * c2) / denominator;
        let y = (bx * c2 - cx * b2) / denominator;
        Some([a[0] + x, a[1] + y, x.hypot(y)])
    }

    #[unsafe(no_mangle)]
    pub extern "C" fn circle_component(
        ax: f64,
        ay: f64,
        bx: f64,
        by: f64,
        cx: f64,
        cy: f64,
        component: u32,
    ) -> f64 {
        circumcircle([ax, ay], [bx, by], [cx, cy])
            .and_then(|circle| circle.get(component as usize).copied())
            .unwrap_or(f64::NAN)
    }

    #[unsafe(no_mangle)]
    pub extern "C" fn point_in_window(x: f64, y: f64, l: f64, b: f64, r: f64, t: f64) -> u32 {
        u32::from(x >= l - EPS && x <= r + EPS && y >= b - EPS && y <= t + EPS)
    }

    #[unsafe(no_mangle)]
    pub extern "C" fn segment_crosses_window(
        ax: f64,
        ay: f64,
        bx: f64,
        by: f64,
        l: f64,
        b: f64,
        r: f64,
        t: f64,
    ) -> u32 {
        let mut enter: f64 = 0.0;
        let mut leave: f64 = 1.0;
        for (start, end, low, high) in [(ax, bx, l, r), (ay, by, b, t)] {
            let delta = end - start;
            if delta.abs() <= EPS {
                if start < low - EPS || start > high + EPS {
                    return 0;
                }
                continue;
            }
            let a = (low - start) / delta;
            let b = (high - start) / delta;
            enter = enter.max(a.min(b));
            leave = leave.min(a.max(b));
            if enter > leave + EPS {
                return 0;
            }
        }
        1
    }

    #[cfg(test)]
    mod tests {
        use super::*;

        #[test]
        fn matches_window_and_crossing_fixture() {
            assert_eq!(point_in_window(10., 10., 5., 5., 75., 25.), 1);
            assert_eq!(point_in_window(110., 20., 5., 5., 75., 25.), 0);
            assert_eq!(
                segment_crosses_window(60., 20., 110., 20., 5., 5., 75., 25.),
                1
            );
            assert_eq!(segment_crosses_window(-2., 0., 2., 0., -1., -1., 1., 1.), 1);
            assert_eq!(segment_crosses_window(-2., 2., 2., 2., -1., -1., 1., 1.), 0);
            assert_eq!(segment_crosses_window(1., -3., 1., 3., -1., -1., 1., 1.), 1);
        }

        #[test]
        fn honors_angle_and_projection_axis_for_each_camera() {
            for kind in 0..6 {
                for (column, delta) in [(-1., 0.), (1., 0.), (0., 1.), (0., -1.)]
                    .into_iter()
                    .enumerate()
                {
                    for first in 0..=1 {
                        let effective = if first == 1 { column ^ 1 } else { column };
                        let code = projected_view(kind as u32, first, delta.0, delta.1);
                        assert_eq!(code / 2, PROJECTED[kind][effective] as i32);
                        assert_eq!(code % 2, i32::from(column >= 2));
                    }
                }
            }
        }

        #[test]
        fn fits_and_aligns_using_paper_coordinates() {
            assert_eq!(fitted_scale(420., 297., 600., 300.), 0.5);
            assert_eq!(paper_origin(200., 0., 600., 0.5), 50.);
            assert_eq!(linked_coordinate(0, 0, 200., 30.), 230.);
            assert_eq!(linked_coordinate(1, 0, 140., 30.), 140.);
            assert_eq!(distance_mm(40., 0., 0.), 40.);
        }

        #[test]
        fn circles_preserve_large_coordinate_offsets_and_reject_collinear_points() {
            let a = [1_000_020., 1_000_000.];
            let b = [1_000_000., 1_000_020.];
            let c = [999_980., 1_000_000.];
            assert_eq!(circumcircle(a, b, c), Some([1_000_000., 1_000_000., 20.]));
            assert!(circumcircle([1., 2.], [2., 4.], [3., 6.]).is_none());
        }

        #[test]
        fn frame_resize_preserves_locked_scale_and_clamps_minimum_span() {
            // 600 mm panel at 1:5 (0.2) starts at x=40..160 (120 mm on paper).
            let expanded_right = clamp_frame_edge(190., 40., 1, 5.);
            assert_eq!(expanded_right, 190.);
            assert_eq!(crop_bound(expanded_right, 40., 0.2), 750.);
            // Model segment 0..600 stays 120 mm on paper at 0.2 scale.
            assert_eq!(600. * 0.2, 120.);

            // Shrinking below minimum span clamps to opposite + min_span.
            assert_eq!(clamp_frame_edge(41., 40., 1, 5.), 45.);
            assert_eq!(clamp_frame_edge(158., 160., 0, 5.), 155.);

            // Unlocked resize scales proportionally from 120 mm to 150 mm (0.2 -> 0.25).
            assert!((unlocked_scale(0.2, 120., 150.) - 0.25).abs() < 1e-12);
        }
    }
}
