use crate::JobError;
use serde::Serialize;

pub const MAX_POINTS: usize = 100_000;

#[derive(Debug, PartialEq, Serialize)]
pub struct Bounds {
    pub point_count: usize,
    pub min_mm: [f64; 3],
    pub max_mm: [f64; 3],
    pub size_mm: [f64; 3],
}

pub fn measure_bounds(points_mm: &[[f64; 3]]) -> Result<Bounds, JobError> {
    if points_mm.is_empty() || points_mm.len() > MAX_POINTS {
        return Err(JobError {
            code: "invalid_point_count",
            message: "Jumlah titik harus antara 1 dan 100.000.".to_string(),
        });
    }

    let mut min_mm = points_mm[0];
    let mut max_mm = min_mm;
    for point in points_mm {
        for (axis, &coordinate) in point.iter().enumerate() {
            if !coordinate.is_finite() {
                return Err(JobError {
                    code: "invalid_coordinate",
                    message: "Koordinat harus berupa angka finite dalam milimeter.".to_string(),
                });
            }
            min_mm[axis] = min_mm[axis].min(coordinate);
            max_mm[axis] = max_mm[axis].max(coordinate);
        }
    }

    let size_mm = std::array::from_fn(|axis| max_mm[axis] - min_mm[axis]);
    if size_mm.iter().any(|size| !size.is_finite()) {
        return Err(JobError {
            code: "coordinate_range",
            message: "Rentang koordinat terlalu besar.".to_string(),
        });
    }

    Ok(Bounds {
        point_count: points_mm.len(),
        min_mm,
        max_mm,
        size_mm,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn measures_translated_and_negative_points() {
        let result = measure_bounds(&[[10.0, -2.0, 4.0], [30.0, 10.0, 24.0]]).unwrap();
        assert_eq!(result.point_count, 2);
        assert_eq!(result.min_mm, [10.0, -2.0, 4.0]);
        assert_eq!(result.max_mm, [30.0, 10.0, 24.0]);
        assert_eq!(result.size_mm, [20.0, 12.0, 20.0]);
    }

    #[test]
    fn rejects_empty_nonfinite_and_overflowing_coordinates() {
        assert_eq!(measure_bounds(&[]).unwrap_err().code, "invalid_point_count");
        assert_eq!(
            measure_bounds(&[[f64::NAN, 0.0, 0.0]]).unwrap_err().code,
            "invalid_coordinate"
        );
        assert_eq!(
            measure_bounds(&[[-f64::MAX, 0.0, 0.0], [f64::MAX, 0.0, 0.0]])
                .unwrap_err()
                .code,
            "coordinate_range"
        );
    }
}
