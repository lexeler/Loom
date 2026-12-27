use crate::list::Error;
use std::sync::LazyLock;

const MAX_PIXELS: usize = 1 << 24;
const MAX_NEAREST: usize = MAX_PIXELS / 4;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Default)]
pub enum Sampling {
    Nearest,
    #[default]
    Linear,
    Trilinear,
}

impl From<&str> for Sampling {
    fn from(name: &str) -> Self {
        match name {
            "nearest" => Self::Nearest,
            "trilinear" => Self::Trilinear,
            _ => Self::Linear,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Step {
    Nearest([usize; 2]),
    Enlarge(usize),
    Halve(usize),
}

impl Sampling {
    pub fn step(self, [w, h]: [usize; 2], [x, y]: [f64; 2]) -> Option<Step> {
        if w == 0 || h == 0 || !x.is_finite() || !y.is_finite() || x <= 0. || y <= 0. {
            return None;
        }
        let ratio = (x / w as f64).max(y / h as f64);
        match self {
            Self::Linear => None,
            Self::Nearest => {
                let count = w.checked_mul(h)?;
                let mut factor = 1;
                while (factor as f64) < ratio - 0.001
                    && factor < 64
                    && count <= MAX_PIXELS / (factor * factor * 4)
                {
                    factor *= 2;
                }
                (factor > 1).then_some(Step::Enlarge(factor))
            }
            Self::Trilinear => {
                let mut times = 0;
                while times + 1 < usize::BITS as usize
                    && w.min(h) >> (times + 1) > 0
                    && ratio * (2usize << times) as f64 <= 1.001
                {
                    times += 1;
                }
                (times > 0).then_some(Step::Halve(times))
            }
        }
    }
    pub fn target(self, size: [usize; 2], shown: [f64; 2]) -> Option<Step> {
        if self == Self::Nearest
            && !size.contains(&0)
            && shown.iter().all(|v| v.is_finite() && *v > 0.)
        {
            let [w, h] = shown.map(|v| v.round().max(1.) as usize);
            if [w, h] == size {
                return None;
            }
            if w <= MAX_NEAREST / h {
                return Some(Step::Nearest([w, h]));
            }
        }
        self.step(size, shown)
    }
}

pub fn bytes([w, h]: [usize; 2]) -> Result<usize, Error> {
    if w == 0 || h == 0 || w > MAX_PIXELS / h {
        return Err(Error::Limit);
    }
    Ok(w * h * 4)
}

pub fn sample(
    step: Step,
    mut pixels: Vec<u8>,
    [mut w, mut h]: [usize; 2],
) -> Result<(Vec<u8>, usize), Error> {
    if pixels.len() != bytes([w, h])? {
        return Err(Error::Index);
    }
    match step {
        Step::Halve(times) => {
            for _ in 0..times {
                if h <= 1 || w <= 1 {
                    break;
                }
                halve(&mut pixels, w, h);
                w /= 2;
                h /= 2;
            }
            pixels.truncate(w * h * 4);
            Ok((pixels, w))
        }
        Step::Enlarge(factor) => {
            if !(1..=64).contains(&factor) {
                return Err(Error::Limit);
            }
            let width = w * factor;
            let mut out = Vec::with_capacity(bytes([width, h * factor])?);
            for row in pixels.chunks_exact(w * 4) {
                let start = out.len();
                for pixel in row.chunks_exact(4) {
                    for _ in 0..factor {
                        out.extend_from_slice(pixel);
                    }
                }
                for _ in 1..factor {
                    out.extend_from_within(start..start + width * 4);
                }
            }
            Ok((out, width))
        }
        Step::Nearest([width, height]) => {
            if height == 0 || width == 0 || width > MAX_NEAREST / height {
                return Err(Error::Limit);
            }
            let mut out = Vec::with_capacity(width * height * 4);
            let nearest = |i: usize, from: usize, to: usize| {
                ((2 * i + 1) as u64 * from as u64 / (2 * to) as u64) as usize
            };
            let columns: Vec<_> = (0..width).map(|x| nearest(x, w, width)).collect();
            let mut previous = h;
            let pixels = pixels.as_chunks::<4>().0;
            for y in 0..height {
                let row = nearest(y, h, height);
                if previous == row {
                    out.extend_from_within(out.len() - width * 4..);
                } else {
                    let line = &pixels[row * w..(row + 1) * w];
                    for &x in &columns {
                        out.extend_from_slice(&line[x]);
                    }
                    previous = row;
                }
            }
            Ok((out, width))
        }
    }
}

fn halve_cell(pixels: &mut [[u8; 4]], w: usize, width: usize, x: usize, y: usize, columns: usize, rows: usize) {
    let start = 2 * (y * w + x);
    let count = (rows * columns) as u16;
    let mut sum = [count / 2; 4];
    for row in 0..rows {
        let i = start + row * w;
        for pixel in &pixels[i..i + columns] {
            for ch in 0..4 {
                sum[ch] += u16::from(pixel[ch]);
            }
        }
    }
    pixels[y * width + x] = sum.map(|v| (v / count) as u8);
}

#[inline(always)]
fn avg4(a0: [u8; 4], a1: [u8; 4], b0: [u8; 4], b1: [u8; 4]) -> [u8; 4] {
    let p0 = u32::from_ne_bytes(a0);
    let p1 = u32::from_ne_bytes(a1);
    let q0 = u32::from_ne_bytes(b0);
    let q1 = u32::from_ne_bytes(b1);
    let lo = (((p0 & 0x00FF_00FF)
        + (p1 & 0x00FF_00FF)
        + (q0 & 0x00FF_00FF)
        + (q1 & 0x00FF_00FF)
        + 0x0002_0002)
        >> 2)
        & 0x00FF_00FF;
    let hi = ((((p0 >> 8) & 0x00FF_00FF)
        + ((p1 >> 8) & 0x00FF_00FF)
        + ((q0 >> 8) & 0x00FF_00FF)
        + ((q1 >> 8) & 0x00FF_00FF)
        + 0x0002_0002)
        >> 2)
        & 0x00FF_00FF;
    (lo | (hi << 8)).to_ne_bytes()
}

fn halve(pixels: &mut [u8], w: usize, h: usize) {
    let pixels = pixels.as_chunks_mut::<4>().0;
    let (width, height) = (w / 2, h / 2);
    let full_rows = if h & 1 == 0 { height } else { height - 1 };
    let full_cols = if w & 1 == 0 { width } else { width - 1 };
    if full_rows > 0 {
        for x in 0..full_cols {
            let i = 2 * x;
            pixels[x] = avg4(pixels[i], pixels[i + 1], pixels[w + i], pixels[w + i + 1]);
        }
        if full_cols < width {
            halve_cell(pixels, w, width, full_cols, 0, w - 2 * full_cols, 2);
        }
    }
    for y in 1..full_rows {
        let (dst, src) = pixels.split_at_mut(2 * y * w);
        let out = &mut dst[y * width..y * width + full_cols];
        let r0 = &src[..full_cols * 2];
        let r1 = &src[w..w + full_cols * 2];
        let (out_blocks, out_tail) = out.as_chunks_mut::<4>();
        let (r0_blocks, r0_tail) = r0.as_chunks::<8>();
        let (r1_blocks, r1_tail) = r1.as_chunks::<8>();
        for ((ob, a), b) in out_blocks.iter_mut().zip(r0_blocks).zip(r1_blocks) {
            for k in 0..4 {
                ob[k] = avg4(a[k * 2], a[k * 2 + 1], b[k * 2], b[k * 2 + 1]);
            }
        }
        for ((o, a), b) in out_tail.iter_mut().zip(r0_tail.chunks_exact(2)).zip(r1_tail.chunks_exact(2)) {
            *o = avg4(a[0], a[1], b[0], b[1]);
        }
        if full_cols < width {
            halve_cell(pixels, w, width, full_cols, y, w - 2 * full_cols, 2);
        }
    }
    if full_rows < height {
        let y = full_rows;
        let rows = h - 2 * y;
        for x in 0..width {
            let columns = if x + 1 == width { w - 2 * x } else { 2 };
            halve_cell(pixels, w, width, x, y, columns, rows);
        }
    }
}

fn decode(v: f32) -> f32 {
    if v <= 0.04045 {
        v / 12.92
    } else {
        ((v + 0.055) / 1.055).powf(2.4)
    }
}

fn encode(v: f32) -> f32 {
    if v <= 0.0031308 {
        v * 12.92
    } else {
        1.055 * v.powf(1. / 2.4) - 0.055
    }
}

static LINEAR: LazyLock<[f32; 256]> =
    LazyLock::new(|| std::array::from_fn(|i| decode(i as f32 / 255.)));
const BASE: u32 = 0.0031308f32.to_bits() >> 17;
static ENCODE: LazyLock<Vec<(f32, f32)>> = LazyLock::new(|| {
    (BASE..=1f32.to_bits() >> 17)
        .map(|i| {
            let a = f32::from_bits(i << 17);
            let b = f32::from_bits((i + 1) << 17);
            let slope = (encode(b) - encode(a)) / (b - a);
            (encode(a) - a * slope, slope)
        })
        .collect()
});

fn gray(r: u8, g: u8, b: u8, a: u8) -> u8 {
    let alpha = f32::from(a);
    let linear = &*LINEAR;
    let light = |c: u8| {
        if a == 255 {
            linear[c as usize]
        } else {
            decode((f32::from(c) / alpha).min(1.))
        }
    };
    let y = 0.2225 * light(r) + 0.7169 * light(g) + 0.0606 * light(b);
    let level = if y <= 0.0031308 {
        y * 12.92 * alpha
    } else {
        let (offset, slope) = ENCODE[((y.to_bits() >> 17) - BASE) as usize];
        let near = (offset + y * slope) * alpha;
        if (near.fract() - 0.5).abs() < 1. / 32. {
            encode(y) * alpha
        } else {
            near
        }
    };
    level.round().min(alpha) as u8
}

pub fn gray_rgba(color: u32) -> u32 {
    let [r, g, b, a] = color.to_be_bytes();
    if r == g && g == b {
        return color;
    }
    let y = gray(r, g, b, 255);
    u32::from_be_bytes([y, y, y, a])
}

pub fn gray_bgra(data: &mut [u8], [w, h]: [usize; 2], stride: usize) -> Result<(), Error> {
    let width = w.checked_mul(4).ok_or(Error::Limit)?;
    if width == 0
        || h == 0
        || stride < width
        || width > data.len()
        || h - 1 > (data.len() - width) / stride
    {
        return Err(Error::Index);
    }
    let mut previous = [0; 4];
    let mut shade = 0;
    for row in data.chunks_mut(stride).take(h) {
        for pixel in row[..width].as_chunks_mut::<4>().0 {
            let [b, g, r, a] = *pixel;
            if a == 0 || r == g && g == b {
                continue;
            }
            if previous != *pixel {
                previous = *pixel;
                shade = gray(r, g, b, a);
            }
            *pixel = [shade, shade, shade, a];
        }
    }
    Ok(())
}

pub fn recolor(source: &mut crate::vector::VectorPicture<'_>, change: impl Fn(u32) -> u32) {
    use crate::vector::VectorPaint;
    for node in source.nodes.to_mut() {
        for paint in [&mut node.fill, &mut node.stroke] {
            if let VectorPaint::Color(value) = paint {
                *value = change(*value);
            }
        }
    }
    for gradient in source.gradients.to_mut() {
        for (_, value) in &mut gradient.stops {
            *value = change(*value);
        }
    }
}
