use safer_ffi::prelude::*;

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct LoomMovieFormat {
    pub width: u32,
    pub height: u32,
    pub turn: u32,
    pub sound_rate: u32,
    pub bit_rate: u32,
    pub bt601: bool,
    pub full_range: bool,
}

impl LoomMovieFormat {
    pub fn is_valid(self) -> bool {
        let edge = |side: u32| (2..=4096).contains(&side) && side.is_multiple_of(2);
        edge(self.width) && edge(self.height) && self.turn < 4 && self.sound_rate <= 192_000
    }

    pub fn byte_count(self) -> usize {
        self.width as usize * self.height as usize / 2 * 3
    }
}

pub fn upright<const N: usize>(pixels: &[[u8; N]], width: usize, turn: u32) -> Vec<u8> {
    let height = pixels.len() / width;
    let column = |x: usize| (0..height).map(move |y| pixels[y * width + x]);
    match turn {
        1 => (0..width).flat_map(|x| column(x).rev()).flatten().collect(),
        2 => pixels.iter().rev().flatten().copied().collect(),
        3 => (0..width).rev().flat_map(column).flatten().collect(),
        _ => pixels.as_flattened().to_vec(),
    }
}

pub fn rgba(planes: &[u8], format: LoomMovieFormat) -> Vec<u8> {
    let (width, height) = (format.width as usize, format.height as usize);
    let (luma, chroma) = planes.split_at(width * height);
    let (blue, red) = chroma.split_at(chroma.len() / 2);
    let (base, luma_scale, chroma_scale) = if format.full_range { (0., 1., 1.) } else { (16., 255. / 219., 255. / 224.) };
    let (red_part, blue_part) = if format.bt601 { (0.299, 0.114) } else { (0.2126, 0.0722) };
    let green_part = 1. - red_part - blue_part;
    let (from_red, from_blue) = ((2. - 2. * red_part) * chroma_scale, (2. - 2. * blue_part) * chroma_scale);
    let fixed = |value: f32| (value * 65_536.) as i32;
    let (scale, r_v, b_u) = (fixed(luma_scale), fixed(from_red), fixed(from_blue));
    let (g_v, g_u) = (fixed(from_red * red_part / green_part), fixed(from_blue * blue_part / green_part));
    let base = fixed(base * luma_scale) - 32_768;
    let whole = |value: i32| (value >> 16).clamp(0, 255) as u8;
    let mut pixels = Vec::with_capacity(width * height);
    for (y, row) in luma.chunks_exact(width).enumerate() {
        let start = y / 2 * (width / 2);
        let chroma = blue[start..start + width / 2].iter().zip(&red[start..start + width / 2]);
        for (pair, (u, v)) in row.as_chunks::<2>().0.iter().zip(chroma) {
            let (u, v) = (i32::from(*u) - 128, i32::from(*v) - 128);
            pixels.extend(pair.map(|luma| {
                let light = i32::from(luma) * scale - base;
                [whole(light + r_v * v), whole(light - g_u * u - g_v * v), whole(light + b_u * u), 255]
            }));
        }
    }
    upright(&pixels, width, format.turn)
}

#[ffi_export]
pub fn loom_movie_pixels(planes: c_slice::Ref<'_, u8>, format: LoomMovieFormat, mut output: c_slice::Mut<'_, u8>) -> bool {
    let is_whole = format.is_valid() && planes.len() == format.byte_count() && output.len() == planes.len() / 3 * 8;
    if is_whole {
        output.copy_from_slice(&rgba(&planes, format));
    }
    is_whole
}

#[cfg(test)]
pub mod tests {
    use super::*;

    const EMPTY: LoomMovieFormat =
        LoomMovieFormat { width: 0, height: 0, turn: 0, sound_rate: 0, bit_rate: 0, bt601: false, full_range: false };

    pub fn weights(format: LoomMovieFormat) -> (f64, f64) {
        if format.bt601 { (0.299, 0.114) } else { (0.2126, 0.0722) }
    }

    pub fn planes(format: LoomMovieFormat, color: impl Fn(u32, u32) -> [u8; 3]) -> Vec<u8> {
        let (red, blue) = weights(format);
        let (base, luma, chroma) = if format.full_range { (0., 255., 255.) } else { (16., 219., 224.) };
        let encoded = |x: u32, y: u32| {
            let [r, g, b] = color(x, y).map(|value| f64::from(value) / 255.);
            let y = red * r + (1. - red - blue) * g + blue * b;
            let (u, v) = ((b - y) / (2. - 2. * blue), (r - y) / (2. - 2. * red));
            [base + luma * y, 128. + chroma * u, 128. + chroma * v].map(|value| value.round() as u8)
        };
        let (width, height) = (format.width, format.height);
        let luma = (0..width * height).map(|i| encoded(i % width, i / width)[0]);
        let half = |plane: usize| {
            (0..width * height / 4).map(move |i| encoded(i % (width / 2) * 2, i / (width / 2) * 2)[plane])
        };
        luma.chain(half(1)).chain(half(2)).collect()
    }

    pub const QUARTERS: [[u8; 3]; 4] = [[200, 40, 40], [40, 160, 70], [50, 70, 200], [220, 220, 220]];

    pub fn quarters(format: LoomMovieFormat) -> impl Fn(u32, u32) -> [u8; 3] {
        move |x, y| QUARTERS[usize::from(x >= format.width / 2) + 2 * usize::from(y >= format.height / 2)]
    }

    #[test]
    fn a_still_has_the_colors_and_the_turn_of_the_frame() {
        for (bt601, full_range) in [(false, false), (true, false), (false, true), (true, true)] {
            for (turn, order) in [(0, [0, 1, 2, 3]), (1, [2, 0, 3, 1]), (2, [3, 2, 1, 0]), (3, [1, 3, 0, 2])] {
                let format = LoomMovieFormat { width: 8, height: 4, turn, bt601, full_range, ..EMPTY };
                let picture = planes(format, quarters(format));
                let mut pixels = vec![0; 8 * 4 * 4];
                assert!(loom_movie_pixels(picture.as_slice().into(), format, pixels.as_mut_slice().into()));
                let width = if turn % 2 == 0 { 8 } else { 4 };
                let last = 32 - width;
                for (at, index) in [0, width - 1, last, 31].into_iter().zip(order) {
                    let found = &pixels[at * 4..at * 4 + 4];
                    assert!(found.iter().zip(QUARTERS[index]).all(|(a, b)| a.abs_diff(b) <= 2), "{format:?}: {found:?}");
                    assert_eq!(found[3], 255);
                }
            }
        }
        let format = LoomMovieFormat { width: 8, height: 4, ..EMPTY };
        let picture = planes(format, quarters(format));
        assert!(!loom_movie_pixels(picture.as_slice().into(), format, vec![0; 124].as_mut_slice().into()));
        assert!(!loom_movie_pixels(picture[1..].into(), format, vec![0; 128].as_mut_slice().into()));
    }
}
