use super::{Blend, Pattern, decoded, encoded};
use crate::desktop::stage::soft::{Look, Place, Texels};
use gpui::{Bounds, Corners, EffectContents, Pixels, RenderImage};
use std::sync::Arc;

type Color = [f32; 3];

pub struct Painted {
    pub blend: Blend,
    pub bounds: Bounds<Pixels>,
    pub radii: Corners<Pixels>,
    pub angle: f32,
    pub stops: Vec<(f32, [f32; 4])>,
}

pub struct Mixed {
    pub blend: Blend,
    pub bounds: Bounds<Pixels>,
    pub opacity: f32,
    pub drawn: Arc<RenderImage>,
}

fn each(b: Color, s: Color, mix: impl Fn(f32, f32) -> f32) -> Color {
    [0, 1, 2].map(|i| mix(b[i], s[i]))
}

impl Blend {
    fn sign(self, key: &mut Vec<u32>) {
        key.extend([self.mode, u32::from(self.linear)]);
    }

    fn over_texel(self, below: [f32; 4], [r, g, b, alpha]: [f32; 4]) -> [f32; 4] {
        let (mode, image, is_opaque) = (self.mode, self.linear, below[3] > 0.999);
        let mut base = [0, 1, 2].map(|i| (below[i] / below[3].max(1e-6)).clamp(0., 1.));
        let mut top = [r, g, b].map(|v| v.clamp(0., 1.));
        if image {
            (base, top) = (base.map(decoded), top.map(decoded));
        }
        let mut out = self.mixed(base, top);
        if image {
            let least = if matches!(mode, 7 | 16) { 0. } else { -1e6 };
            out = out.map(|v| v.clamp(least, 1.));
        }
        out = match mode {
            16 if !image => each(base, top, |b, s| b + alpha * (s - 1.)),
            17 if !image => each(base, top, |b, s| b + alpha * s),
            _ if is_opaque => each(base, out, |b, s| b + (s - b) * alpha),
            _ => out,
        };
        if image {
            (out, top) = (out.map(|v| encoded(v.clamp(0., 1.))), top.map(encoded));
        }
        let out = out.map(|v| v.clamp(0., 1.));
        if is_opaque {
            return [out[0], out[1], out[2], 1.];
        }
        let [r, g, b] = each(top, out, |top, out| (top * (1. - below[3]) + out * below[3]) * alpha);
        [r, g, b, alpha]
    }

    fn over_each(self, mut below: Texels, width: usize, color: impl Fn(usize, usize) -> [f32; 4]) -> Texels {
        let mut last = [[0.; 4]; 3];
        for (y, row) in below.chunks_exact_mut(width).enumerate() {
            for (x, texel) in row.iter_mut().enumerate() {
                let color = color(x, y);
                if color[3] <= 0. {
                    *texel = [0.; 4];
                    continue;
                }
                if last[0] != *texel || last[1] != color {
                    last = [*texel, color, self.over_texel(*texel, color)];
                }
                *texel = last[2];
            }
        }
        below
    }
}

impl Look for Painted {
    fn bounds(&self) -> Bounds<Pixels> {
        self.bounds
    }

    fn radii(&self) -> Corners<Pixels> {
        self.radii
    }

    fn sign(&self, key: &mut Vec<u32>) {
        self.blend.sign(key);
        key.extend([f32::from(self.bounds.size.width), f32::from(self.bounds.size.height), self.angle].map(f32::to_bits));
        key.extend(self.stops.iter().flat_map(|(at, [r, g, b, a])| [*at, *r, *g, *b, *a]).map(f32::to_bits));
    }

    fn change(&self, below: Texels, place: &Place) -> Texels {
        let [width, height] = [self.bounds.size.width, self.bounds.size.height].map(f32::from);
        let (sin, cos) = self.angle.to_radians().sin_cos();
        let length = ((sin * width).abs() + (cos * height).abs()).max(1e-6);
        self.blend.over_each(below, place.size[0], |x, y| {
            let Some((first, last)) = self.stops.first().zip(self.stops.last()).filter(|_| self.stops.len() > 1) else {
                return self.stops.first().map_or([0.; 4], |stop| stop.1);
            };
            let [across, down] = [(x, 0, width), (y, 1, height)].map(|(at, axis, side)| place.start[axis] + (at as f32 + 0.5) * place.texel[axis] - side / 2.);
            let t = 0.5 + (across * sin - down * cos) / length;
            if t <= first.0 {
                return first.1;
            }
            let Some(next) = self.stops.iter().position(|stop| t <= stop.0) else { return last.1 };
            let [(low, from), (high, to)] = [self.stops[next - 1], self.stops[next]];
            let along = if high > low { (t - low) / (high - low) } else { 1. };
            std::array::from_fn(|i| from[i] + (to[i] - from[i]) * along)
        })
    }
}

impl Look for Pattern {
    fn bounds(&self) -> Bounds<Pixels> {
        self.bounds
    }

    fn radii(&self) -> Corners<Pixels> {
        self.radii
    }

    fn sign(&self, key: &mut Vec<u32>) {
        self.blend.sign(key);
        let tile = [self.tile.origin.x - self.bounds.origin.x, self.tile.origin.y - self.bounds.origin.y, self.tile.size.width, self.tile.size.height];
        key.extend(tile.map(|side| f32::from(side).to_bits()));
        key.extend([self.columns, self.opacity.to_bits(), self.id as u32, (self.id >> 32) as u32]);
    }

    fn change(&self, below: Texels, place: &Place) -> Texels {
        let EffectContents::Pixels(bytes) = &self.picture.contents else { return vec![[0.; 4]; below.len()] };
        let (pixels, [width, height]) = (bytes.as_chunks::<4>().0, self.picture.texture.size);
        let [left, top] = [self.tile.origin.x - self.bounds.origin.x, self.tile.origin.y - self.bounds.origin.y].map(f32::from);
        let [across, down] = [self.tile.size.width, self.tile.size.height].map(f32::from);
        let texel = |x: f32, y: f32| {
            let near = |at: f32, side: u32| at.clamp(0., side as f32 - 1.) as usize;
            pixels[near(y, height) * width as usize + near(x, width)].map(|v| f32::from(v) / 255.)
        };
        self.blend.over_each(below, place.size[0], |x, y| {
            let u = (place.start[0] + (x as f32 + 0.5) * place.texel[0] - left) / across;
            let v = (place.start[1] + (y as f32 + 0.5) * place.texel[1] - top) / down;
            if u < 0. || u >= self.columns as f32 || !(0. ..1.).contains(&v) {
                return [0.; 4];
            }
            let (px, py) = (u.fract() * width as f32 - 0.5, v * height as f32 - 0.5);
            let (x, y) = (px.floor(), py.floor());
            let (fx, fy) = (px - x, py - y);
            let [a, b, c, d] = [texel(x, y), texel(x + 1., y), texel(x, y + 1.), texel(x + 1., y + 1.)];
            let [r, g, b, a]: [f32; 4] = std::array::from_fn(|i| (a[i] * (1. - fx) + b[i] * fx) * (1. - fy) + (c[i] * (1. - fx) + d[i] * fx) * fy);
            let solid = a.max(1e-6);
            [r / solid, g / solid, b / solid, a * self.opacity]
        })
    }
}

impl Look for Mixed {
    fn bounds(&self) -> Bounds<Pixels> {
        self.bounds
    }

    fn radii(&self) -> Corners<Pixels> {
        Corners::default()
    }

    fn sign(&self, key: &mut Vec<u32>) {
        self.blend.sign(key);
        let id = self.drawn.id.0 as u64;
        key.extend([self.opacity.to_bits(), id as u32, (id >> 32) as u32]);
    }

    fn change(&self, below: Texels, place: &Place) -> Texels {
        let Some(bytes) = self.drawn.as_bytes(0).filter(|bytes| bytes.len() == below.len() * 4) else { return vec![[0.; 4]; below.len()] };
        let drawn = bytes.as_chunks::<4>().0;
        self.blend.over_each(below, place.size[0], |x, y| {
            let [b, g, r, a] = drawn[y * place.size[0] + x].map(|v| f32::from(v) / 255.);
            let solid = a.max(1e-6);
            [r / solid, g / solid, b / solid, a * self.opacity]
        })
    }
}
