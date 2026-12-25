use std::array::from_fn;

pub(super) struct Upsampled {
    blue: Vec<u8>,
    red: Vec<u8>,
    low: Vec<u16>,
    high: Vec<u16>,
    pixels: Vec<u32>,
}

fn upsample(near: &[u8], far: &[u8], out: &mut [u8]) {
    let blend = |a: u8, b: u8, c: u8, d: u8| {
        let [a, b, c, d] = [a, b, c, d].map(u16::from);
        ((9 * a + 3 * (b + c) + d + 8) >> 4) as u8
    };
    let last = near.len() - 1;
    out[0] = blend(near[0], near[0], far[0], far[0]);
    out[last * 2 + 1] = blend(near[last], near[last], far[last], far[last]);
    let pairs = out[1..].as_chunks_mut::<2>().0.iter_mut();
    let next = near[1..].iter().zip(&far[1..]);
    for ((pair, (a, c)), (b, d)) in pairs.zip(near.iter().zip(far)).zip(next) {
        *pair = [blend(*a, *b, *c, *d), blend(*b, *a, *d, *c)];
    }
}

fn scaled(value: u8, by: u16) -> u16 {
    let value = u16::from(value);
    value * (by >> 8) + ((value * (by & 255)) >> 8)
}

fn level(value: u16) -> u16 {
    (value >> 6).min(255)
}

fn pack(pixels: &[u32; 8]) -> [u8; 24] {
    let [a, b, c, d]: [u64; 4] =
        from_fn(|at| u64::from(pixels[at * 2]) | u64::from(pixels[at * 2 + 1]) << 24);
    let mut packed = [0; 24];
    let words = [a | b << 48, b >> 16 | c << 32, c >> 32 | d << 16];
    for (packed, word) in packed.as_chunks_mut().0.iter_mut().zip(words) {
        *packed = word.to_le_bytes();
    }
    packed
}

impl Upsampled {
    pub(super) fn new(width: usize) -> Self {
        Self {
            blue: vec![0; width + 1],
            red: vec![0; width + 1],
            low: vec![0; width],
            high: vec![0; width],
            pixels: vec![0; width.next_multiple_of(8)],
        }
    }

    pub(super) fn write(
        &mut self,
        luma: &[u8],
        [near, far]: [&[u8]; 2],
        alpha: &[u8],
        out: &mut [u8],
    ) {
        let chroma = luma.len().div_ceil(2);
        for (plane, out) in [&mut self.blue, &mut self.red].into_iter().enumerate() {
            let from = near.len() / 2 * plane + 8;
            upsample(&near[from..][..chroma], &far[from..][..chroma], out);
        }
        let planes = luma.iter().zip(&self.blue).zip(&self.red);
        let halves = self.low.iter_mut().zip(&mut self.high);
        for ((low, high), ((luma, blue), red)) in halves.zip(planes) {
            let luma = scaled(*luma, 19_077);
            let red_level = level((luma + scaled(*red, 26_149)).saturating_sub(14_234));
            let green_level =
                level((luma + 8_708).saturating_sub(scaled(*blue, 6_419) + scaled(*red, 13_320)));
            *low = red_level | green_level << 8;
            *high = level((luma + scaled(*blue, 33_050)).saturating_sub(17_685));
        }
        for (high, alpha) in self.high.iter_mut().zip(alpha) {
            *high |= u16::from(*alpha) << 8;
        }
        let halves = self.low.iter().zip(&self.high);
        for (pixel, (low, high)) in self.pixels.iter_mut().zip(halves) {
            *pixel = u32::from(*low) | u32::from(*high) << 16;
        }
        if alpha.is_empty() {
            for (pixels, out) in self.pixels.as_chunks().0.iter().zip(out.chunks_mut(24)) {
                let packed = pack(pixels);
                match out.first_chunk_mut() {
                    Some(out) => *out = packed,
                    None => out.copy_from_slice(&packed[..out.len()]),
                }
            }
        } else {
            for (pixel, out) in self.pixels.iter().zip(out.as_chunks_mut().0) {
                *out = pixel.to_le_bytes();
            }
        }
    }
}
