use tiny_skia::Transform;

const NEAR: f32 = 1. / 1024.;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Place {
    pub flat: Transform,
    pub depth: [f32; 3],
}

impl Place {
    pub const FLAT: [f32; 3] = [0., 0., 1.];

    pub fn is_flat(&self) -> bool {
        self.depth == Self::FLAT
    }

    pub fn is_finite(&self) -> bool {
        self.flat.is_finite() && self.depth.iter().all(|v| v.is_finite())
    }

    pub fn sign(&self, key: &mut Vec<u32>) {
        let t = self.flat;
        key.extend([t.sx, t.kx, t.ky, t.sy, t.tx, t.ty].map(f32::to_bits));
        if !self.is_flat() {
            key.extend(self.depth.map(f32::to_bits));
        }
    }

    pub fn pre_translate(self, x: f32, y: f32) -> Self {
        let [u, v, w] = self.depth;
        Self { flat: self.flat.pre_translate(x, y), depth: [u, v, u * x + v * y + w] }
    }

    pub fn pre_scale(self, scale: f32) -> Self {
        let [u, v, w] = self.depth;
        Self { flat: self.flat.pre_scale(scale, scale), depth: [u * scale, v * scale, w] }
    }

    pub fn post_scale(self, x: f32, y: f32) -> Self {
        Self { flat: self.flat.post_scale(x, y), ..self }
    }

    pub fn post_translate(self, x: f32, y: f32) -> Self {
        if self.is_flat() {
            return Self { flat: self.flat.post_translate(x, y), ..self };
        }
        let (t, [u, v, w]) = (self.flat, self.depth);
        Self { flat: Transform::from_row(t.sx + x * u, t.ky + y * u, t.kx + x * v, t.sy + y * v, t.tx + x * w, t.ty + y * w), ..self }
    }

    pub fn invert(self) -> Option<Self> {
        if self.is_flat() {
            return self.flat.invert().map(|flat| Self { flat, ..self });
        }
        let t = self.flat;
        let [a, b, c, d, x, y] = [t.sx, t.ky, t.kx, t.sy, t.tx, t.ty].map(f64::from);
        let [u, v, w] = self.depth.map(f64::from);
        let k = a * (d * w - v * y) - b * (c * w - v * x) + u * (c * y - d * x);
        if !k.is_finite() || k.abs() < 1e-12 {
            return None;
        }
        let by = |value: f64| (value / k) as f32;
        let back = Self {
            flat: Transform::from_row(by(d * w - v * y), by(u * y - b * w), by(v * x - c * w), by(a * w - u * x), by(c * y - d * x), by(b * x - a * y)),
            depth: [by(b * v - u * d), by(u * c - a * v), by(a * d - b * c)],
        };
        back.is_finite().then_some(back)
    }

    fn at(&self, [x, y]: [f32; 2]) -> [f32; 3] {
        let (t, [u, v, w]) = (self.flat, self.depth);
        [t.sx * x + t.kx * y + t.tx, t.ky * x + t.sy * y + t.ty, u * x + v * y + w]
    }

    pub fn point(&self, p: [f32; 2]) -> Option<[f32; 2]> {
        let [x, y, k] = self.at(p);
        (k > 0.).then(|| [x / k, y / k])
    }

    pub fn steps(&self, p: [f32; 2], from: [f32; 2]) -> [f32; 2] {
        let (t, [u, v, _], k) = (self.flat, self.depth, self.at(p)[2].max(1e-6));
        let length = |x: f32, y: f32| (x * x + y * y).sqrt() / k;
        [length(t.sx - from[0] * u, t.ky - from[1] * u), length(t.kx - from[0] * v, t.sy - from[1] * v)]
    }

    pub fn area(&self, [l, t, r, b]: [f32; 4]) -> Option<[f32; 4]> {
        let corners = [[l, t], [r, t], [r, b], [l, b]];
        let mut out: Option<[f32; 4]> = None;
        let mut add = |p: [f32; 2]| {
            let [x, y, k] = self.at(p);
            let [x, y] = if self.is_flat() { [x, y] } else { [x / k, y / k] };
            let [left, top, right, bottom] = out.unwrap_or([x, y, x, y]);
            out = Some([left.min(x), top.min(y), right.max(x), bottom.max(y)]);
        };
        for (i, p) in corners.into_iter().enumerate() {
            let q = corners[(i + 1) % 4];
            let [from, to] = [p, q].map(|corner| self.at(corner)[2] - NEAR);
            if from >= 0. {
                add(p);
            }
            if (from >= 0.) != (to >= 0.) {
                let part = from / (from - to);
                add([p[0] + (q[0] - p[0]) * part, p[1] + (q[1] - p[1]) * part]);
            }
        }
        out.filter(|area| area.iter().all(|v| v.is_finite()))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn door() -> Place {
        Place { flat: Transform::from_row(0.8, 0.1, -0.2, 1.1, 30., 20.), depth: [0.004, -0.002, 1.] }
    }

    fn near(a: [f32; 2], b: [f32; 2]) {
        assert!((a[0] - b[0]).abs() < 1e-2 && (a[1] - b[1]).abs() < 1e-2, "{a:?} {b:?}");
    }

    #[test]
    fn a_leaning_place_moves_scales_and_comes_back() {
        let place = door();
        for p in [[0., 0.], [100., 0.], [100., 60.], [0., 60.], [37., 11.]] {
            let [x, y] = p;
            let k = 0.004 * x - 0.002 * y + 1.;
            let shown = place.point(p).unwrap();
            near(shown, [(0.8 * x - 0.2 * y + 30.) / k, (0.1 * x + 1.1 * y + 20.) / k]);
            near(place.invert().unwrap().point(shown).unwrap(), p);
            near(place.post_translate(5., -7.).point(p).unwrap(), [shown[0] + 5., shown[1] - 7.]);
            near(place.post_scale(2., 3.).point(p).unwrap(), [shown[0] * 2., shown[1] * 3.]);
            near(place.pre_translate(4., 9.).point([x - 4., y - 9.]).unwrap(), shown);
            near(place.pre_scale(0.5).point([x * 2., y * 2.]).unwrap(), shown);
        }
    }

    #[test]
    fn only_what_is_in_front_of_the_eye_has_an_area() {
        let place = Place { flat: Transform::identity(), depth: [-0.01, 0., 1.] };
        assert_eq!(place.point([150., 0.]), None);
        assert_eq!(place.area([110., 0., 200., 50.]), None);
        let [left, top, right, bottom] = place.area([0., 0., 200., 50.]).unwrap();
        assert_eq!([left, top], [0.; 2]);
        assert!(right > 50_000. && bottom > 25_000.);
        assert_eq!(Place { flat: Transform::from_row(1., 0., 2., 0., 0., 0.), depth: [0.1, 0.2, 1.] }.invert(), None);
    }

    #[test]
    fn a_shrinking_place_takes_longer_steps() {
        let place = Place { flat: Transform::from_scale(0.25, 0.5), depth: [0., 0.01, 1.] };
        let back = place.invert().unwrap();
        let p = place.point([0., 0.]).unwrap();
        near(back.steps(p, [0., 0.]), [4., 2.]);
    }
}
