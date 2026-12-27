//! `Layer::Blend`: what the children drew is mixed into the picture with one
//! of the 19 modes. The formulas are those of the group shader of the window
//! (`blend.wgsl`, `mix.wgsl`), in the same order and in `f32`.

use super::{PaintError, Painter};
use crate::{
    Frame,
    geometry::{Affine, Edges},
    list::{Command, Error},
    picture_layer::PictureLayer,
};
use loom_pixels::{Area, Image};

type Rgb = [f32; 3];

const TINY: f32 = 1e-6;

fn each(f: impl Fn(usize) -> f32) -> Rgb {
    [f(0), f(1), f(2)]
}

fn luminance(c: Rgb) -> f32 {
    c[0] * 0.3 + c[1] * 0.59 + c[2] * 0.11
}

fn least(c: Rgb) -> f32 {
    c[0].min(c[1].min(c[2]))
}

fn most(c: Rgb) -> f32 {
    c[0].max(c[1].max(c[2]))
}

fn range(c: Rgb) -> f32 {
    most(c) - least(c)
}

fn with_luminance(c: Rgb, to: f32) -> Rgb {
    let shift = to - luminance(c);
    let mut out = c.map(|v| v + shift);
    let l = luminance(out);
    let (low, high) = (least(out), most(out));
    if low < 0. {
        out = out.map(|v| l + (v - l) * l / (l - low).max(TINY));
    }
    if high > 1. {
        out = out.map(|v| l + (v - l) * (1. - l) / (high - l).max(TINY));
    }
    out
}

fn with_saturation(c: Rgb, to: f32) -> Rgb {
    let low = least(c);
    c.map(|v| (v - low) * to / range(c).max(TINY))
}

fn hard(b: Rgb, s: Rgb) -> Rgb {
    each(|i| if s[i] <= 0.5 { 2. * b[i] * s[i] } else { 1. - 2. * (1. - b[i]) * (1. - s[i]) })
}

fn soft(b: Rgb, s: Rgb, image: bool) -> Rgb {
    each(|i| {
        let (b, s) = (b[i], s[i]);
        if !image {
            return (1. - 2. * s) * b * b + 2. * b * s;
        }
        let curve = if b <= 0.25 { ((16. * b - 12.) * b + 4.) * b } else { b.sqrt() };
        if s <= 0.5 { b - (1. - 2. * s) * b * (1. - b) } else { b + (2. * s - 1.) * (curve - b) }
    })
}

fn mixed(mode: u32, b: Rgb, s: Rgb, image: bool) -> Rgb {
    match mode {
        1 => each(|i| b[i] * s[i]),
        2 => each(|i| b[i] + s[i] - b[i] * s[i]),
        3 => hard(s, b),
        4 => each(|i| b[i].min(s[i])),
        5 => each(|i| b[i].max(s[i])),
        6 => each(|i| if b[i] <= 0. { 0. } else { (b[i] / (1. - s[i]).max(TINY)).min(1.) }),
        7 => each(|i| if b[i] >= 1. { 1. } else { 1. - (1. - b[i]) / s[i].max(TINY) }),
        8 => soft(b, s, image),
        9 => hard(b, s),
        10 => each(|i| (b[i] - s[i]).abs()),
        11 => each(|i| b[i] + s[i] - 2. * b[i] * s[i]),
        12 => with_luminance(with_saturation(s, range(b)), luminance(b)),
        13 => with_luminance(with_saturation(b, range(s)), luminance(b)),
        14 => with_luminance(s, luminance(b)),
        15 => with_luminance(b, luminance(s)),
        16 => each(|i| b[i] + s[i] - 1.),
        17 => each(|i| b[i] + s[i]),
        18 => each(|i| if image { (b[i] - s[i]).max(0.) } else { (s[i] - b[i]).max(0.) }),
        19 => each(|i| if image { b[i] / s[i].max(TINY) } else { s[i] / b[i].max(TINY) }),
        _ => s,
    }
}

fn decode(c: Rgb) -> Rgb {
    c.map(|v| if v <= 0.04045 { v / 12.92 } else { ((v + 0.055) / 1.055).powf(2.4) })
}

fn encode(c: Rgb) -> Rgb {
    c.map(|v| if v <= 0.003_130_8 { v * 12.92 } else { 1.055 * v.max(0.).powf(1. / 2.4) - 0.055 })
}

/// `over` of the shader: the premultiplied pixel `below` and the straight
/// colour `color` with its alpha, blended by `mode`.
fn over(mode: u32, image: bool, below: [f32; 4], color: [f32; 4], area: f32) -> [f32; 4] {
    let ba = below[3];
    let mut base = [below[0], below[1], below[2]].map(|v| (v / ba.max(TINY)).clamp(0., 1.));
    let mut top = [color[0], color[1], color[2]].map(|v| v.clamp(0., 1.));
    let opaque = ba > 0.999;
    if image {
        base = decode(base);
        top = decode(top);
    }
    let mut out = mixed(mode, base, top, image);
    if image {
        let low = if mode == 7 || mode == 16 { 0. } else { -1e6 };
        out = out.map(|v| v.clamp(low, 1.));
    }
    if mode == 16 && !image {
        out = each(|i| base[i] + color[3] * (top[i] - 1.));
    } else if mode == 17 && !image {
        out = each(|i| base[i] + color[3] * top[i]);
    } else if opaque {
        out = each(|i| base[i] + (out[i] - base[i]) * color[3]);
    }
    if image {
        out = encode(out.map(|v| v.clamp(0., 1.)));
        top = encode(top);
    }
    out = out.map(|v| v.clamp(0., 1.));
    if opaque {
        return [out[0] * area, out[1] * area, out[2] * area, area];
    }
    let weight = color[3] * area;
    let rgb = each(|i| (top[i] * (1. - ba) + out[i] * ba) * weight);
    [rgb[0], rgb[1], rgb[2], weight]
}

/// `mix_frag`: the drawn pixel (premultiplied) mixed over `below`.
pub(super) fn mix(mode: u32, image: bool, below: [f32; 4], drawn: [f32; 4], opacity: f32) -> [f32; 4] {
    if drawn[3] <= 0. {
        return below;
    }
    let straight = [drawn[0] / drawn[3], drawn[1] / drawn[3], drawn[2] / drawn[3], drawn[3] * opacity];
    let top = over(mode, image, below, straight, 1.);
    std::array::from_fn(|i| top[i] + below[i] * (1. - top[3]))
}

fn level(value: f32) -> u8 {
    (value.clamp(0., 1.) * 255. + 0.5) as u8
}

impl Painter<'_> {
    /// `Layer::Blend`: the children are drawn on a clear layer and mixed into
    /// the picture, inside the clip.
    pub(super) fn blended(
        &self,
        image: &mut PictureLayer,
        mode: u32,
        linear: bool,
        children: &[Command],
        clip: Edges,
    ) -> Result<(), PaintError> {
        let area = image.area().clone();
        let whole = Edges {
            left: area.columns.start as f64,
            top: area.rows.start as f64,
            right: area.columns.end as f64,
            bottom: area.rows.end as f64,
        };
        let part = clip.intersect(whole);
        if children.is_empty() || !part.positive() {
            return self.draw(image, children, Edges::default());
        }
        let (layer, _) = self.isolated(image, children)?;
        let width = (area.columns.end - area.columns.start) as usize;
        let height = (area.rows.end - area.rows.start) as usize;
        let mut out = image.bgra().to_vec();
        let drawn = layer.bgra();
        let read = |bytes: &[u8]| -> [f32; 4] { std::array::from_fn(|i| f32::from(bytes[i]) / 255.) };
        for y in part.top as i64..part.bottom as i64 {
            for x in part.left as i64..part.right as i64 {
                let at = ((y - area.rows.start) as usize * width + (x - area.columns.start) as usize) * 4;
                let result = mix(mode, linear, read(&out[at..at + 4]), read(&drawn[at..at + 4]), 1.);
                for channel in 0..4 {
                    out[at + channel] = level(result[channel]);
                }
            }
        }
        let pixels = Image::new(&out, width, height, width * 4).ok_or(Error::Geometry)?;
        let mut made = image.empty();
        let frame = Frame {
            x: whole.left,
            y: whole.top,
            width: whole.right - whole.left,
            height: whole.bottom - whole.top,
        };
        made.draw_pixels(pixels, frame, Affine::IDENTITY, true, None, None)?;
        let replaced = Area {
            columns: part.left as i64..part.right as i64,
            rows: part.top as i64..part.bottom as i64,
        };
        image.ink().canvas_mut().replace(&replaced, made.ink().canvas());
        Ok(())
    }
}
