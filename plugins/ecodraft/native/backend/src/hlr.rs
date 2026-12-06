use crate::model::{Point, Point3, cross, lerp, sub, xy};
use rstar::{AABB, RTree, RTreeObject};

const EPS: f64 = 0.001;

#[derive(Clone)]
struct Face {
    xy: [Point; 3],
    z: [f64; 3],
    area: f64,
}

impl Face {
    fn new([a, b, c]: [Point3; 3]) -> Option<Self> {
        let area = cross(sub(xy(b), xy(a)), sub(xy(c), xy(a)));
        (area.abs() > 1e-10).then(|| Self {
            xy: [xy(a), xy(b), xy(c)],
            z: [a[2], b[2], c[2]],
            area,
        })
    }

    fn weights(&self, p: Point) -> [f64; 3] {
        let [a, b, c] = self.xy;
        let u = cross(sub(p, a), sub(c, a)) / self.area;
        let v = cross(sub(b, a), sub(p, a)) / self.area;
        [1.0 - u - v, u, v]
    }

    fn occludes(&self, a: Point3, b: Point3) -> Option<[f64; 2]> {
        let before = self.weights(xy(a));
        let after = self.weights(xy(b));
        if before
            .into_iter()
            .zip(after)
            .any(|(u, v)| u.abs() <= 1e-5 && v.abs() <= 1e-5)
        {
            return None;
        }
        let mut interval = [0.0, 1.0];
        for (u, v) in before.into_iter().zip(after) {
            clip_positive(&mut interval, u + 1e-9, v + 1e-9)?;
        }
        let depth = |weights: [f64; 3], z: f64| {
            weights.iter().zip(self.z).map(|(w, d)| w * d).sum::<f64>() - z - EPS
        };
        clip_positive(&mut interval, depth(before, a[2]), depth(after, b[2]))?;
        (interval[1] - interval[0] > 1e-7).then_some(interval)
    }
}

impl RTreeObject for Face {
    type Envelope = AABB<Point>;

    fn envelope(&self) -> Self::Envelope {
        AABB::from_points(self.xy.iter())
    }
}

fn clip_positive(interval: &mut [f64; 2], start: f64, end: f64) -> Option<()> {
    if start < 0.0 && end < 0.0 {
        return None;
    }
    if start < 0.0 {
        interval[0] = interval[0].max(start / (start - end));
    } else if end < 0.0 {
        interval[1] = interval[1].min(start / (start - end));
    }
    (interval[0] <= interval[1]).then_some(())
}

pub struct Occlusion(RTree<Face>);

impl Occlusion {
    pub fn new(faces: impl IntoIterator<Item = [Point3; 3]>) -> Self {
        Self(RTree::bulk_load(
            faces.into_iter().filter_map(Face::new).collect(),
        ))
    }

    pub fn intervals(&self, a: Point3, b: Point3) -> Vec<([f64; 2], bool)> {
        let envelope = AABB::from_corners(xy(a), xy(b));
        let mut occluded: Vec<_> = self
            .0
            .locate_in_envelope_intersecting(envelope)
            .filter_map(|face| face.occludes(a, b))
            .collect();
        occluded.sort_unstable_by(|a, b| a[0].total_cmp(&b[0]));
        let mut result = Vec::new();
        let mut cursor: f64 = 0.0;
        for [start, end] in occluded {
            if end <= cursor + 1e-7 {
                continue;
            }
            if start > cursor + 1e-7 {
                result.push(([cursor, start], false));
                result.push(([start, end], true));
            } else if let Some((last, true)) = result.last_mut() {
                last[1] = end;
            } else {
                result.push(([cursor, end], true));
            }
            cursor = end;
        }
        if cursor < 1.0 - 1e-7 {
            result.push(([cursor, 1.0], false));
        }
        result
    }

    pub fn split(&self, a: Point3, b: Point3) -> impl Iterator<Item = (Point, Point, bool)> {
        self.intervals(a, b)
            .into_iter()
            .map(move |([lo, hi], hidden)| (lerp(xy(a), xy(b), lo), lerp(xy(a), xy(b), hi), hidden))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn clips_only_occluded_span_and_keeps_coplanar_edges() {
        let index = Occlusion::new([[[2.0, -3.0, 5.0], [8.0, -3.0, 5.0], [5.0, 3.0, 5.0]]]);
        let portions = index.intervals([0.0, 0.0, 0.0], [10.0, 0.0, 0.0]);
        assert_eq!(portions.len(), 3);
        assert_eq!(
            portions
                .iter()
                .map(|(_, hidden)| *hidden)
                .collect::<Vec<_>>(),
            [false, true, false]
        );
        assert!((portions[1].0[0] - 0.35).abs() < 1e-7);
        assert!((portions[1].0[1] - 0.65).abs() < 1e-7);
        assert_eq!(
            index.intervals([0.0, 0.0, 5.0], [10.0, 0.0, 5.0]),
            [([0.0, 1.0], false)]
        );
    }

    #[test]
    fn silhouette_boundary_edge_is_not_occluded_by_adjacent_front_triangle() {
        let index = Occlusion::new([[[0.0, 0.0, 10.0], [10.0, 0.0, 10.0], [0.0, 10.0, 10.0]]]);
        assert_eq!(
            index.intervals([0.0, 0.0, 0.0], [0.0, 10.0, 0.0]),
            [([0.0, 1.0], false)]
        );
        let interior = index.intervals([2.0, 0.0, 0.0], [2.0, 6.0, 0.0]);
        assert!(interior.iter().all(|(_, hidden)| *hidden));
    }
}
