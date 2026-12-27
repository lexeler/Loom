use super::motion::{Blended, nearest_turn};
use loom_motion::transforms::Matrix;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub(super) struct Spin {
    pub degrees: [f64; 3],
    pub depth: f64,
}

impl Spin {
    fn is_zero(self) -> bool {
        self.degrees == [0.; 3]
    }

    fn matrix(self) -> Matrix {
        let [x, y, z] = self.degrees;
        let mut matrix = Matrix::IDENTITY;
        matrix.0[11] = self.depth;
        matrix.rotated(x.hypot(y).hypot(z) / 180. * std::f64::consts::PI, self.degrees)
    }
}

impl Blended for Spin {
    fn blended(self, to: Self, by: f64) -> Self {
        if self == to {
            return to;
        }
        let left = |from: f64, to: f64| nearest_turn(to - from) * (1. - by);
        let near = if self.is_zero() { to.depth } else { self.depth };
        let far = if to.is_zero() { self.depth } else { to.depth };
        Self {
            degrees: std::array::from_fn(|axis| to.degrees[axis] - left(self.degrees[axis], to.degrees[axis])),
            depth: near.blended(far, by),
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub(super) struct Depth {
    pub matrix: Option<Matrix>,
    pub spin: Spin,
}

impl Depth {
    pub fn whole(self) -> Option<Matrix> {
        let spin = (!self.spin.is_zero()).then(|| self.spin.matrix());
        match (self.matrix, spin) {
            (Some(matrix), Some(spin)) => Some(matrix.concat(spin)),
            (matrix, spin) => matrix.or(spin),
        }
    }
}

impl Blended for Depth {
    fn blended(self, to: Self, by: f64) -> Self {
        let [from, end] = [self.matrix, to.matrix].map(|matrix| matrix.unwrap_or(Matrix::IDENTITY));
        let matrix = self.matrix.or(to.matrix).map(|_| from.interpolated(end, by));
        Self { matrix, spin: self.spin.blended(to.spin, by) }
    }
}
