use super::shader::Color;
use safer_ffi::prelude::*;
use std::{array::from_fn, cell::RefCell, collections::HashMap, mem::take, sync::Arc};

const MAX_SIDE: usize = 2048;
const MAX_PIXELS: usize = 1 << 20;
const MAX_BYTES: usize = 32 << 20;

#[derive(Debug)]
enum Texels {
    Colors(Vec<[u8; 4]>),
    Numbers(Vec<f32>),
}

#[derive(Debug)]
struct Picture {
    columns: usize,
    rows: usize,
    texels: Texels,
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum Wrap {
    Clamp,
    Repeat,
    Mirror,
    Zero,
}

#[derive(Clone, Debug)]
pub struct Texture {
    picture: Arc<Picture>,
    wrap: Wrap,
    linear: bool,
}

pub type Inputs = [Option<Texture>; 2];

#[derive(Default)]
struct Store {
    pictures: HashMap<u32, Arc<Picture>>,
    last: u32,
    given: Inputs,
}

thread_local! {
    static STORE: RefCell<Store> = RefCell::default();
}

impl Wrap {
    fn new(code: u32) -> Option<Self> {
        [Self::Clamp, Self::Repeat, Self::Mirror, Self::Zero].get(code as usize).copied()
    }

    fn turn(self, v: f32) -> f32 {
        match self {
            Self::Clamp | Self::Zero => v.clamp(-1., 2.),
            Self::Repeat => v - v.floor(),
            Self::Mirror => v - 2. * (v / 2.).floor(),
        }
    }

    fn place(self, at: i32, side: i32) -> Option<usize> {
        let at = match self {
            Self::Clamp => at.clamp(0, side - 1),
            Self::Repeat => at.rem_euclid(side),
            Self::Mirror => {
                let at = at.rem_euclid(2 * side);
                at.min(2 * side - 1 - at)
            }
            Self::Zero => (0..side).contains(&at).then_some(at)?,
        };
        Some(at as usize)
    }
}

pub fn fits(columns: usize, rows: usize) -> bool {
    let sides = 1..=MAX_SIDE;
    sides.contains(&columns) && sides.contains(&rows) && columns * rows <= MAX_PIXELS
}

impl Picture {
    fn new(columns: usize, rows: usize, colors: &[u8], numbers: &[f32]) -> Option<Self> {
        if !fits(columns, rows) {
            return None;
        }
        let texels = match (colors.as_chunks::<4>(), numbers) {
            ((colors, []), []) if colors.len() == columns * rows => Texels::Colors(colors.iter().map(|[b, g, r, a]| [*r, *g, *b, *a]).collect()),
            (([], []), numbers) if numbers.len() == columns * rows => Texels::Numbers(numbers.to_vec()),
            _ => return None,
        };
        Some(Self { columns, rows, texels })
    }

    fn bytes(&self) -> usize {
        self.columns * self.rows * 4
    }
}

impl Texture {
    fn texel(&self, x: i32, y: i32) -> Color {
        let Picture { columns, rows, texels } = &*self.picture;
        let place = self.wrap.place(x, *columns as i32).zip(self.wrap.place(y, *rows as i32)).map(|(x, y)| y * columns + x);
        match texels {
            Texels::Colors(colors) => place.map_or([0.; 4], |at| colors[at].map(|v| f32::from(v) / 255.)),
            Texels::Numbers(numbers) => [place.map_or(0., |at| numbers[at]), 0., 0., 1.],
        }
    }

    pub fn sample(&self, uv: [f32; 2]) -> Color {
        if !uv.iter().all(|v| v.is_finite()) {
            return [0.; 4];
        }
        let sides = [self.picture.columns as f32, self.picture.rows as f32];
        let [x, y] = from_fn(|axis| self.wrap.turn(uv[axis]) * sides[axis]);
        if !self.linear {
            return self.texel(x.floor() as i32, y.floor() as i32);
        }
        let (x, y) = (x - 0.5, y - 0.5);
        let (left, top) = (x.floor(), y.floor());
        let (right, below) = (x - left, y - top);
        let row = |y: i32| -> Color {
            let (a, b) = (self.texel(left as i32, y), self.texel(left as i32 + 1, y));
            from_fn(|i| a[i] + (b[i] - a[i]) * right)
        };
        let (a, b) = (row(top as i32), row(top as i32 + 1));
        from_fn(|i| a[i] + (b[i] - a[i]) * below)
    }
}

pub fn inputs() -> Inputs {
    STORE.with_borrow_mut(|s| take(&mut s.given))
}

#[ffi_export]
pub fn loom_texture_open(columns: u32, rows: u32, bgra: c_slice::Ref<'_, u8>, numbers: c_slice::Ref<'_, f32>) -> u32 {
    let Some(picture) = Picture::new(columns as usize, rows as usize, &bgra, &numbers) else { return 0 };
    STORE.with_borrow_mut(|s| {
        if s.pictures.values().map(|held| held.bytes()).sum::<usize>() + picture.bytes() > MAX_BYTES {
            return 0;
        }
        s.last = s.last.checked_add(1).unwrap_or(1);
        s.pictures.insert(s.last, Arc::new(picture));
        s.last
    })
}

#[ffi_export]
pub fn loom_texture_close(texture: u32) {
    STORE.with_borrow_mut(|s| s.pictures.remove(&texture));
}

#[ffi_export]
pub fn loom_program_input(slot: u32, texture: u32, wrap: u32, linear: bool) {
    STORE.with_borrow_mut(|s| {
        let made = s.pictures.get(&texture).cloned().zip(Wrap::new(wrap)).map(|(picture, wrap)| Texture { picture, wrap, linear });
        if let Some(held) = s.given.get_mut(slot as usize) {
            *held = made;
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    fn numbers(wrap: Wrap, linear: bool) -> Texture {
        Texture { picture: Arc::new(Picture::new(4, 1, &[], &[1., 2., 3., 4.]).unwrap()), wrap, linear }
    }

    #[test]
    fn each_wrap_reads_its_own_texel_outside_the_picture() {
        for (wrap, expected) in [
            (Wrap::Clamp, [1., 1., 1., 4., 4., 4.]),
            (Wrap::Repeat, [4., 3., 1., 4., 1., 2.]),
            (Wrap::Mirror, [1., 2., 1., 4., 4., 3.]),
            (Wrap::Zero, [0., 0., 1., 4., 0., 0.]),
        ] {
            let shown = [-0.125, -0.375, 0.125, 0.875, 1.125, 1.375].map(|x| numbers(wrap, false).sample([x, 0.5]));
            assert_eq!(shown, expected.map(|v| [v, 0., 0., 1.]), "{wrap:?}");
        }
    }

    #[test]
    fn linear_reads_between_texels_and_over_the_edge() {
        for (wrap, x, expected) in [
            (Wrap::Clamp, 0.25, 1.5),
            (Wrap::Clamp, 0., 1.),
            (Wrap::Repeat, 0., 2.5),
            (Wrap::Repeat, 5., 2.5),
            (Wrap::Mirror, 1., 4.),
            (Wrap::Zero, 0., 0.5),
            (Wrap::Zero, 9., 0.),
        ] {
            assert_eq!(numbers(wrap, true).sample([x, 0.5])[0], expected, "{wrap:?} {x}");
        }
        assert_eq!(numbers(Wrap::Repeat, true).sample([f32::NAN, 0.5]), [0.; 4]);
        assert!(numbers(Wrap::Repeat, true).sample([f32::MAX, -f32::MAX])[0].is_finite());
    }

    #[test]
    fn colors_come_as_blue_green_red_alpha() {
        let picture = Arc::new(Picture::new(1, 1, &[51, 102, 255, 255], &[]).unwrap());
        assert_eq!(Texture { picture, wrap: Wrap::Clamp, linear: true }.sample([0.5; 2]), [1., 0.4, 0.2, 1.]);
    }

    #[test]
    fn unusable_and_too_many_textures_are_refused() {
        let open = |columns: u32, rows: u32, bytes: usize, numbers: usize| {
            loom_texture_open(columns, rows, vec![0; bytes].as_slice().into(), vec![0.; numbers].as_slice().into())
        };
        for (columns, rows, bytes, numbers) in [(0, 1, 0, 0), (2, 2, 15, 0), (2, 2, 16, 4), (2, 2, 0, 3), (2049, 1, 2049 * 4, 0), (2048, 513, 2048 * 513 * 4, 0)] {
            assert_eq!(open(columns, rows, bytes, numbers), 0, "{columns} {rows} {bytes} {numbers}");
        }
        let held: Vec<u32> = (0..9).map(|_| open(1024, 1024, 4 << 20, 0)).collect();
        assert!(held[..8].iter().all(|id| *id > 0) && held[8] == 0);
        loom_texture_close(held[0]);
        let last = open(1, 1, 0, 1);
        assert!(last > held[7]);
        loom_program_input(1, last, 3, false);
        loom_program_input(2, last, 0, false);
        loom_program_input(0, held[0], 0, false);
        let given = inputs();
        assert!(given[0].is_none() && given[1].as_ref().is_some_and(|input| input.wrap == Wrap::Zero));
        assert!(inputs().iter().all(Option::is_none));
        for id in held.into_iter().chain([last]) {
            loom_texture_close(id);
        }
    }
}
