use super::{Pixel, codes::Bits, image};
use std::{array, ops::BitOr};

const LOW: u32 = 0x00ff_00ff;
const HIGH: u32 = 0xff00_ff00;
const HALVES: u32 = 0x7f7f_7f7f;
const SOLID: u32 = 0xff00_0000;
const RUN: usize = 16;

pub(super) enum Transform {
    Predict(Tiles),
    Color(Tiles),
    Green,
    Palette { shift: u32, colors: Vec<u32> },
}

pub(super) struct Tiles {
    pub(super) shift: u32,
    pub(super) colors: Vec<[u8; 4]>,
    across: usize,
}

impl Tiles {
    pub(super) fn read(bits: &mut Bits, size: [usize; 2]) -> Option<Self> {
        let shift = 2 + bits.number(3);
        let size = size.map(|side| side.div_ceil(1 << shift));
        Some(Self {
            shift,
            colors: image(bits, size)?,
            across: size[0],
        })
    }

    pub(super) fn row(&self, y: usize) -> &[[u8; 4]] {
        &self.colors[(y >> self.shift) * self.across..][..self.across]
    }
}

impl Transform {
    pub(super) fn read(bits: &mut Bits, across: &mut usize, height: usize) -> Option<Self> {
        match bits.number(2) {
            0 => Some(Self::Predict(Tiles::read(bits, [*across, height])?)),
            1 => Some(Self::Color(Tiles::read(bits, [*across, height])?)),
            2 => Some(Self::Green),
            _ => {
                let count = bits.number(8) as usize + 1;
                let mut colors = vec![0; 256];
                let mut last = 0;
                for (color, step) in colors.iter_mut().zip(image(bits, [count, 1])?) {
                    last = add(last, step.color());
                    *color = last;
                }
                let shift = match count {
                    1..=2 => 3,
                    3..=4 => 2,
                    5..=16 => 1,
                    _ => 0,
                };
                *across = across.div_ceil(1 << shift);
                Some(Self::Palette { shift, colors })
            }
        }
    }

    pub(super) fn palette(&self) -> Option<(u32, &[u32])> {
        match self {
            Self::Palette { shift, colors } => Some((*shift, colors)),
            _ => None,
        }
    }

    fn undo<P: Pixel>(&self, pixels: &mut [P], across: usize, y: usize) {
        let line = y * across..(y + 1) * across;
        match self {
            Self::Predict(tiles) => predict(pixels, across, y, tiles),
            Self::Color(tiles) => {
                let parts = pixels[line].chunks_mut(1 << tiles.shift);
                for (part, tile) in parts.zip(tiles.row(y)) {
                    if tile[..3] != [0; 3] {
                        restore(part, *tile);
                    }
                }
            }
            Self::Green => {
                for pixel in &mut pixels[line] {
                    let color = pixel.color();
                    let green = color >> 8 & 0xff;
                    let mixed = (color & LOW) + (green | green << 16);
                    *pixel = P::new(color & HIGH | mixed & LOW);
                }
            }
            Self::Palette { .. } => {}
        }
    }
}

pub(super) fn undo<P: Pixel>(transforms: &[Transform], pixels: &mut [P], across: usize) {
    let height = pixels.len() / across;
    for y in 0..height + transforms.len() {
        for (late, transform) in transforms.iter().rev().enumerate() {
            if let Some(y) = y.checked_sub(late).filter(|y| *y < height) {
                transform.undo(pixels, across, y);
            }
        }
    }
}

fn add(one: u32, two: u32) -> u32 {
    ((one & HALVES) + (two & HALVES)) ^ (one ^ two) & !HALVES
}

fn half(one: u32, two: u32) -> u32 {
    (one & two) + ((one ^ two) >> 1 & HALVES)
}

fn restore<P: Pixel>(pixels: &mut [P], tile: [u8; 4]) {
    let [red_to_blue, green_to_blue, green_to_red, _] = tile.map(|part| i32::from(part as i8));
    for pixel in pixels {
        let color = pixel.color();
        let green = i32::from((color >> 8) as i8);
        let red = color.wrapping_add((green_to_red * green).cast_unsigned() >> 5) & 0xff;
        let red_change = red_to_blue * i32::from(red as i8);
        let blue = (color >> 16)
            .wrapping_add((green_to_blue * green).cast_unsigned() >> 5)
            .wrapping_add(red_change.cast_unsigned() >> 5);
        *pixel = P::new(color & HIGH | red | (blue & 0xff) << 16);
    }
}

pub(super) fn unpack<P: Pixel>(pixels: &mut [P], sides: [usize; 2], shift: u32, colors: &[u32]) {
    match shift {
        0 => unpack_by::<P, 1>(pixels, sides, colors),
        1 => unpack_by::<P, 2>(pixels, sides, colors),
        2 => unpack_by::<P, 4>(pixels, sides, colors),
        _ => unpack_by::<P, 8>(pixels, sides, colors),
    }
}

fn unpack_by<P: Pixel, const COUNT: usize>(
    pixels: &mut [P],
    [across, width]: [usize; 2],
    colors: &[u32],
) {
    let each = 8 / COUNT;
    let parts: [[P; COUNT]; 256] = array::from_fn(|packed| {
        array::from_fn(|at| P::new(colors[packed >> (at * each) & ((1 << each) - 1)]))
    });
    let mut packed = vec![0; across];
    for y in (0..pixels.len() / width).rev() {
        for (place, pixel) in packed.iter_mut().zip(&pixels[y * across..]) {
            *place = (pixel.color() >> 8) as u8;
        }
        let (whole, rest) = pixels[y * width..][..width].as_chunks_mut::<COUNT>();
        for (part, packed) in whole.iter_mut().zip(&packed) {
            *part = parts[usize::from(*packed)];
        }
        let last = parts[usize::from(packed[across - 1])];
        rest.copy_from_slice(&last[..rest.len()]);
    }
}

fn predict<P: Pixel>(pixels: &mut [P], across: usize, y: usize, tiles: &Tiles) {
    let first = y * across;
    if y == 0 {
        let mut left = SOLID;
        for pixel in &mut pixels[..across] {
            left = add(pixel.color(), left);
            *pixel = P::new(left);
        }
        return;
    }
    pixels[first] = P::new(add(pixels[first].color(), pixels[first - across].color()));
    let (above, line) = pixels[first - across..first + across].split_at_mut(across + 1);
    for (x, [_, kind, ..]) in tiles.row(y).iter().enumerate() {
        let from = (x << tiles.shift).max(1);
        let to = ((x + 1) << tiles.shift).min(across);
        if from < to {
            let left = if from == 1 {
                above[across]
            } else {
                line[from - 2]
            };
            guess(
                &mut line[from - 1..to - 1],
                &above[from - 1..=to],
                left.color(),
                kind & 15,
            );
        }
    }
}

fn guess<P: Pixel>(line: &mut [P], above: &[P], left: u32, kind: u8) {
    match kind {
        1 => from_left(line, above, left, |left, _, _, _| left),
        2 => from_above(line, above, |_, top, _| top),
        3 => from_above(line, above, |_, _, right| right),
        4 => from_above(line, above, |corner, _, _| corner),
        5 => from_left(line, above, left, |left, _, top, right| {
            half(half(left, right), top)
        }),
        6 => from_left(line, above, left, |left, corner, _, _| half(left, corner)),
        7 => from_left(line, above, left, |left, _, top, _| half(left, top)),
        8 => from_above(line, above, |corner, top, _| half(corner, top)),
        9 => from_above(line, above, |_, top, right| half(top, right)),
        10 => from_left(line, above, left, |left, corner, top, right| {
            half(half(left, corner), half(top, right))
        }),
        11 => from_left(line, above, left, |left, corner, top, _| {
            nearer(left, top, corner)
        }),
        12 => from_left(line, above, left, |left, corner, top, _| {
            sum(left, top, corner)
        }),
        13 => from_left(line, above, left, |left, corner, top, _| {
            past(half(left, top), corner)
        }),
        _ => from_above(line, above, |_, _, _| SOLID),
    }
}

fn from_above<P: Pixel>(line: &mut [P], above: &[P], guess: impl Fn(u32, u32, u32) -> u32) {
    for (pixel, above) in line.iter_mut().zip(above.windows(3)) {
        let guess = guess(above[0].color(), above[1].color(), above[2].color());
        *pixel = P::new(add(pixel.color(), guess));
    }
}

fn from_left<P: Pixel>(
    line: &mut [P],
    above: &[P],
    mut left: u32,
    guess: impl Fn(u32, u32, u32, u32) -> u32,
) {
    for (at, run) in line.chunks_mut(RUN).enumerate() {
        let above = &above[at * RUN..][..run.len() + 2];
        let steps = run.iter().map(|pixel| pixel.color());
        let changes = above.iter().map(|above| above.color() ^ left);
        if steps.chain(changes).fold(0, BitOr::bitor) == 0 {
            run.fill(P::new(left));
            continue;
        }
        for (pixel, above) in run.iter_mut().zip(above.windows(3)) {
            let guess = guess(left, above[0].color(), above[1].color(), above[2].color());
            left = add(pixel.color(), guess);
            *pixel = P::new(left);
        }
    }
}

fn nearer(left: u32, top: u32, corner: u32) -> u32 {
    if difference(top, corner) < difference(left, corner) {
        left
    } else {
        top
    }
}

fn difference(one: u32, two: u32) -> u16 {
    let (one, two) = (one.to_le_bytes(), two.to_le_bytes());
    (0..4).map(|at| u16::from(one[at].abs_diff(two[at]))).sum()
}

fn sum(left: u32, top: u32, corner: u32) -> u32 {
    let [left, top, corner] = [left, top, corner].map(|color| color.to_le_bytes().map(i16::from));
    u32::from_le_bytes(array::from_fn(|at| {
        (left[at] + top[at] - corner[at]).clamp(0, 255) as u8
    }))
}

fn past(middle: u32, corner: u32) -> u32 {
    let [middle, corner] = [middle, corner].map(|color| color.to_le_bytes().map(i16::from));
    u32::from_le_bytes(array::from_fn(|at| {
        (middle[at] + (middle[at] - corner[at]) / 2).clamp(0, 255) as u8
    }))
}
