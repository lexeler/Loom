type Rgb = [f32; 3];

fn extremes(c: Rgb) -> (f32, f32) {
    (c[0].min(c[1]).min(c[2]), c[0].max(c[1]).max(c[2]))
}
fn luminosity([r, g, b]: Rgb) -> f32 {
    0.3 * r + 0.59 * g + 0.11 * b
}
fn saturation(c: Rgb) -> f32 {
    let (lo, hi) = extremes(c);
    hi - lo
}
fn saturate(c: Rgb, value: f32) -> Rgb {
    let (lo, hi) = extremes(c);
    if hi > lo {
        c.map(|v| (v - lo) * value / (hi - lo))
    } else {
        [0.0; 3]
    }
}
fn illuminate(c: Rgb, value: f32) -> Rgb {
    let shift = value - luminosity(c);
    let mut rgb = c.map(|v| v + shift);
    let (lo, hi) = extremes(rgb);
    if lo < 0.0 && value > lo {
        let factor = value / (value - lo);
        rgb = rgb.map(|v| value + (v - value) * factor);
    }
    if hi > 1.0 && hi > value {
        let factor = (1.0 - value) / (hi - value);
        rgb = rgb.map(|v| value + (v - value) * factor);
    }
    rgb
}
fn hard_light(b: f32, s: f32) -> f32 {
    if s <= 0.5 {
        2.0 * b * s
    } else {
        1.0 - 2.0 * (1.0 - b) * (1.0 - s)
    }
}
fn channel<const MODE: u16>(b: f32, s: f32) -> f32 {
    match MODE {
        1 => b * s,
        2 => b + s - b * s,
        3 => hard_light(s, b),
        4 => b.min(s),
        5 => b.max(s),
        6 if b == 0.0 => 0.0,
        6 if s == 1.0 => 1.0,
        6 => (b / (1.0 - s)).min(1.0),
        7 if b == 1.0 => 1.0,
        7 if s == 0.0 => 0.0,
        7 => 1.0 - ((1.0 - b) / s).min(1.0),
        8 => hard_light(b, s),
        9 if s <= 0.5 => b - (1.0 - 2.0 * s) * b * (1.0 - b),
        9 => {
            let d = if b <= 0.25 {
                ((16.0 * b - 12.0) * b + 4.0) * b
            } else {
                b.sqrt()
            };
            b + (2.0 * s - 1.0) * (d - b)
        }
        10 => (b - s).abs(),
        11 => b + s - 2.0 * b * s,
        16 => (b + s).min(1.0),
        17 => (b - s).max(0.0),
        18 if b == 0.0 => 0.0,
        18 if b >= s => 1.0,
        18 => b / s,
        _ => s,
    }
}
fn mix<const MODE: u16>(b: Rgb, s: Rgb) -> Rgb {
    match MODE {
        12 => illuminate(saturate(s, saturation(b)), luminosity(b)),
        13 => illuminate(saturate(b, saturation(s)), luminosity(b)),
        14 => illuminate(s, luminosity(b)),
        15 => illuminate(b, luminosity(s)),
        _ => std::array::from_fn(|i| channel::<MODE>(b[i], s[i])),
    }
}
const UNIT: [f32; 256] = {
    let mut table = [0.0; 256];
    let mut i = 0;
    while i < 256 {
        table[i] = i as f32 / 255.0;
        i += 1;
    }
    table
};

pub(super) fn lay(canvas: &mut [u32], picture: &[u32], opacity: f32, mode: u16) {
    match mode {
        0 => lay_with::<0>(canvas, picture, opacity),
        1 => lay_with::<1>(canvas, picture, opacity),
        2 => lay_with::<2>(canvas, picture, opacity),
        3 => lay_with::<3>(canvas, picture, opacity),
        4 => lay_with::<4>(canvas, picture, opacity),
        5 => lay_with::<5>(canvas, picture, opacity),
        6 => lay_with::<6>(canvas, picture, opacity),
        7 => lay_with::<7>(canvas, picture, opacity),
        8 => lay_with::<8>(canvas, picture, opacity),
        9 => lay_with::<9>(canvas, picture, opacity),
        10 => lay_with::<10>(canvas, picture, opacity),
        11 => lay_with::<11>(canvas, picture, opacity),
        12 => lay_with::<12>(canvas, picture, opacity),
        13 => lay_with::<13>(canvas, picture, opacity),
        14 => lay_with::<14>(canvas, picture, opacity),
        15 => lay_with::<15>(canvas, picture, opacity),
        16 => lay_with::<16>(canvas, picture, opacity),
        17 => lay_with::<17>(canvas, picture, opacity),
        18 => lay_with::<18>(canvas, picture, opacity),
        _ => lay_with::<19>(canvas, picture, opacity),
    }
}

fn lay_with<const MODE: u16>(canvas: &mut [u32], picture: &[u32], opacity: f32) {
    let length = canvas.len().min(picture.len());
    blend_row::<MODE>(&mut canvas[..length], opacity, |i| picture[i]);
}

#[inline(always)]
pub(super) fn blend_row<const MODE: u16>(
    row: &mut [u32],
    opacity: f32,
    color: impl Fn(usize) -> u32,
) {
    for (i, dst) in row.iter_mut().enumerate() {
        *dst = over_with::<MODE>(color(i), *dst, opacity);
    }
}

#[inline(always)]
pub(super) fn over_with<const MODE: u16>(color: u32, pixel: u32, opacity: f32) -> u32 {
    if color & 255 == 0 {
        return pixel;
    }
    if opacity == 1.0 && (pixel == 0 || (MODE == 0 && color & 255 == 255)) {
        return color;
    }
    let source = color.to_be_bytes();
    let backdrop = pixel.to_be_bytes();
    let sa = source[3] as f32 * opacity / 255.0;
    let ba = UNIT[backdrop[3] as usize];
    if MODE != 0 && sa == 1.0 && ba == 1.0 {
        let s = std::array::from_fn(|i| UNIT[source[i] as usize]);
        let b = std::array::from_fn(|i| UNIT[backdrop[i] as usize]);
        let m = mix::<MODE>(b, s);
        let [r, g, b] = m.map(|v| (v.clamp(0.0, 1.0) * 255.0 + 0.5) as u8);
        return u32::from_be_bytes([r, g, b, 255]);
    }
    let uncovered = 1.0 - sa;
    let alpha = sa + ba * uncovered;
    if alpha == 0.0 {
        return 0;
    }
    let [r, g, b]: [u8; 3] = if MODE == 0 {
        std::array::from_fn(|i| {
            ((source[i] as f32 * sa + backdrop[i] as f32 * ba * uncovered) / alpha + 0.5) as u8
        })
    } else {
        let s = std::array::from_fn(|i| UNIT[source[i] as usize]);
        let b = std::array::from_fn(|i| UNIT[backdrop[i] as usize]);
        let m = mix::<MODE>(b, s);
        let both = sa * ba / alpha;
        let behind = ba * uncovered / alpha;
        if ba == 1.0 {
            std::array::from_fn(|i| {
                ((m[i] * both + b[i] * behind).clamp(0.0, 1.0) * 255.0 + 0.5) as u8
            })
        } else {
            let own = sa * (1.0 - ba) / alpha;
            std::array::from_fn(|i| {
                ((s[i] * own + m[i] * both + b[i] * behind).clamp(0.0, 1.0) * 255.0 + 0.5) as u8
            })
        }
    };
    u32::from_be_bytes([r, g, b, (alpha * 255.0 + 0.5) as u8])
}
