use super::{Blend, Pattern, decoded, encoded};
use crate::desktop::stage::soft::{Look, Place, Texels};
use gpui::{Bounds, Corners, EffectContents, Pixels, RenderImage};
use std::sync::Arc;

const BLOCK: usize = 8;

type Color = [f32; 3];

pub struct Painted {
    pub blend: Blend,
    pub bounds: Bounds<Pixels>,
    pub radii: Corners<Pixels>,
    pub angle: f32,
    pub stops: Vec<(f32, [f32; 4])>,
}

#[derive(PartialEq)]
struct Spot {
    size: [usize; 2],
    start: [f32; 2],
    texel: [f32; 2],
    tile: [f32; 4],
    columns: u32,
    id: u64,
}

struct Shares {
    color: Color,
    alphas: Vec<f32>,
}

struct Stencil {
    spot: Spot,
    shares: Option<Shares>,
    painted: bool,
}

#[derive(Default)]
pub struct Stencils(Vec<Stencil>);

impl Stencils {
    fn shares(&mut self, pattern: &Pattern, place: &Place) -> Option<&Shares> {
        let spot = pattern.spot(place);
        let index = self.0.iter().position(|kept| kept.spot == spot).unwrap_or_else(|| {
            self.0.push(Stencil { spot, shares: pattern.shares(place), painted: true });
            self.0.len() - 1
        });
        let kept = &mut self.0[index];
        kept.painted = true;
        kept.shares.as_ref()
    }

    pub fn sweep(&mut self) {
        self.0.retain_mut(|kept| std::mem::take(&mut kept.painted));
    }

    #[cfg(test)]
    pub fn len(&self) -> usize {
        self.0.len()
    }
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

    #[inline(always)]
    fn over_block(self, top: Color, alphas: &[f32; BLOCK], below: &[[u8; 4]; BLOCK], out: &mut [[u8; 4]; BLOCK]) {
        for (channel, s) in top.into_iter().enumerate() {
            let (mut base, mut mixed) = ([0.; BLOCK], [0; BLOCK]);
            for (base, texel) in base.iter_mut().zip(below) {
                *base = f32::from(texel[channel]) / 255.;
            }
            for ((mixed, b), alpha) in mixed.iter_mut().zip(base).zip(alphas) {
                let v = match self.mode {
                    16 => b + alpha * (s - 1.),
                    17 => b + alpha * s,
                    _ => b + (self.mixed_channel(b, s) - b) * alpha,
                };
                *mixed = if *alpha > 0. { (v.clamp(0., 1.) * 255. + 0.5) as i32 } else { 0 };
            }
            for (texel, v) in out.iter_mut().zip(mixed) {
                texel[channel] = v as u8;
            }
        }
        for (texel, alpha) in out.iter_mut().zip(alphas) {
            texel[3] = if *alpha > 0. { 255 } else { 0 };
        }
    }

    #[inline(always)]
    fn over_shares(self, shares: &Shares, opacity: f32, below: &[[u8; 4]]) -> Vec<u8> {
        let (color, top) = (shares.color, shares.color.map(|v| v.clamp(0., 1.)));
        let is_even = self.is_by_channel() && !self.linear;
        let mut out = vec![[0; 4]; below.len()];
        let mut last = ([0; 4], 0., [0; 4]);
        for ((out, below), alphas) in out.chunks_mut(BLOCK).zip(below.chunks(BLOCK)).zip(shares.alphas.chunks(BLOCK)) {
            let mut block = [0.; BLOCK];
            for (alpha, share) in block.iter_mut().zip(alphas) {
                *alpha = share * opacity;
            }
            if block.iter().all(|alpha| *alpha <= 0.) {
                continue;
            }
            if is_even && let (Some(out), Some(below)) = (out.as_mut_array(), below.as_array()) && below.iter().all(|texel| texel[3] == 255) {
                self.over_block(top, &block, below, out);
                continue;
            }
            for ((out, below), alpha) in out.iter_mut().zip(below).zip(block) {
                if alpha > 0. && (last.0, last.1) != (*below, alpha) {
                    let mixed = self.over_texel(below.map(|v| f32::from(v) / 255.), [color[0], color[1], color[2], alpha]);
                    last = (*below, alpha, mixed.map(|v| (v.clamp(0., 1.) * 255. + 0.5) as u8));
                }
                if alpha > 0. {
                    *out = last.2;
                }
            }
        }
        out.into_flattened()
    }
}

impl Pattern {
    fn spot(&self, place: &Place) -> Spot {
        let tile = [self.tile.origin.x - self.bounds.origin.x, self.tile.origin.y - self.bounds.origin.y, self.tile.size.width, self.tile.size.height];
        Spot { size: place.size, start: place.start, texel: place.texel, tile: tile.map(f32::from), columns: self.columns, id: self.id }
    }

    fn color(&self, place: &Place) -> Option<impl Fn(usize, usize) -> [f32; 4]> {
        let EffectContents::Pixels(bytes) = &self.picture.contents else { return None };
        let (pixels, [width, height]) = (bytes.as_chunks::<4>().0, self.picture.texture.size);
        let Spot { start, texel: step, tile: [left, top, across, down], columns, .. } = self.spot(place);
        let texel = move |x: f32, y: f32| {
            let near = |at: f32, side: u32| at.clamp(0., side as f32 - 1.) as usize;
            pixels[near(y, height) * width as usize + near(x, width)].map(|v| f32::from(v) / 255.)
        };
        Some(move |x: usize, y: usize| {
            let u = (start[0] + (x as f32 + 0.5) * step[0] - left) / across;
            let v = (start[1] + (y as f32 + 0.5) * step[1] - top) / down;
            if u < 0. || u >= columns as f32 || !(0. ..1.).contains(&v) {
                return [0.; 4];
            }
            let (px, py) = (u.fract() * width as f32 - 0.5, v * height as f32 - 0.5);
            let (x, y) = (px.floor(), py.floor());
            let (fx, fy) = (px - x, py - y);
            let [a, b, c, d] = [texel(x, y), texel(x + 1., y), texel(x, y + 1.), texel(x + 1., y + 1.)];
            let [r, g, b, a]: [f32; 4] = std::array::from_fn(|i| (a[i] * (1. - fx) + b[i] * fx) * (1. - fy) + (c[i] * (1. - fx) + d[i] * fx) * fy);
            let solid = a.max(1e-6);
            [r / solid, g / solid, b / solid, a]
        })
    }

    fn shares(&self, place: &Place) -> Option<Shares> {
        let color = self.color(place)?;
        let [width, height] = place.size;
        let (mut only, mut alphas) = (None, Vec::with_capacity(width * height));
        for y in 0..height {
            for x in 0..width {
                let [r, g, b, alpha] = color(x, y);
                if alpha > 0. && *only.get_or_insert([r, g, b]) != [r, g, b] {
                    return None;
                }
                alphas.push(alpha);
            }
        }
        Some(Shares { color: only.unwrap_or_default(), alphas })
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
        let Some(color) = self.color(place) else { return vec![[0.; 4]; below.len()] };
        self.blend.over_each(below, place.size[0], |x, y| {
            let [r, g, b, alpha] = color(x, y);
            [r, g, b, alpha * self.opacity]
        })
    }

    fn stamp(&self, below: &[[u8; 4]], place: &Place, stencils: &mut Stencils) -> Option<Vec<u8>> {
        let shares = stencils.shares(self, place)?;
        Some(match self.blend {
            Blend { mode: 8, linear: false } => Blend { mode: 8, linear: false }.over_shares(shares, self.opacity, below),
            blend => blend.over_shares(shares, self.opacity, below),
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

#[cfg(test)]
mod tests {
    use super::*;
    use crate::desktop::{blend::MODES, stage::{corners, rect}};
    use gpui::{EffectFormat, EffectImage, EffectTexture};
    use std::rc::Rc;

    const SIZE: [usize; 2] = [61, 23];

    fn dice(mut seed: u32) -> impl FnMut() -> u8 {
        move || {
            seed = seed.wrapping_mul(1_103_515_245).wrapping_add(12_345);
            (seed >> 16) as u8
        }
    }

    fn pattern(blend: Blend, opacity: f32, id: u64, color: Color) -> Pattern {
        let mut next = dice(id as u32);
        let alphas = std::array::from_fn::<_, 60, _>(|i| if i % 3 == 0 { 0 } else { next() });
        let pixels = alphas.iter().flat_map(|alpha| [color[0], color[1], color[2], 1.].map(|v| (v * f32::from(*alpha)) as u8)).collect();
        let texture = EffectTexture { size: [10, 6], format: EffectFormat::Rgba8Unorm, mip_levels: 1 };
        let picture = Rc::new(EffectImage { texture, contents: EffectContents::Pixels(pixels) });
        Pattern { blend, bounds: rect(3., 4., 61., 23.), radii: corners(0., 0., 0., 0.), tile: rect(6.5, 2., 17.3, 22.), columns: 3, opacity, id, picture }
    }

    fn place(start: f32) -> Place {
        Place { size: SIZE, start: [start, 0.], texel: [1.; 2] }
    }

    fn below(seed: u32) -> Vec<[u8; 4]> {
        let mut next = dice(seed);
        (0..SIZE[0] * SIZE[1])
            .map(|i| {
                if i < 8 * SIZE[0] {
                    return [40, 90, 20, 200];
                }
                let alpha = if i % SIZE[0] > 40 { next() } else { 255 };
                [next(), next(), next(), 255].map(|v| (u16::from(v) * u16::from(alpha) / 255) as u8)
            })
            .collect()
    }

    fn formula(pattern: &Pattern, below: &[[u8; 4]], place: &Place) -> Vec<u8> {
        let texels = below.iter().map(|texel| texel.map(|v| f32::from(v) / 255.)).collect();
        pattern.change(texels, place).into_iter().flatten().map(|v| (v.clamp(0., 1.) * 255. + 0.5) as u8).collect()
    }

    #[test]
    fn a_kept_pattern_gives_the_bytes_of_the_formula_in_every_mode() {
        for (mode, linear) in (1..=MODES).flat_map(|mode| [(mode, false), (mode, true)]) {
            let blend = Blend::new(mode, linear).unwrap();
            let mut stencils = Stencils::default();
            for (round, opacity) in [1., 0.4, 0.07, 0.].into_iter().enumerate() {
                for (id, color) in [(1, [0.; 3]), (2, [1.; 3]), (3, [1., 0., 1.])] {
                    let (pattern, below) = (pattern(blend, opacity, id, color), below(round as u32 * 7 + id as u32));
                    let stamped = pattern.stamp(&below, &place(0.), &mut stencils);
                    assert_eq!(stamped, Some(formula(&pattern, &below, &place(0.))), "mode {mode} linear {linear} opacity {opacity} color {color:?}");
                }
            }
            assert_eq!(stencils.0.len(), 3);
        }
    }

    #[test]
    fn a_pattern_is_sampled_once_and_dropped_when_it_is_not_painted() {
        let blend = Blend::new(8, false).unwrap();
        let mut stencils = Stencils::default();
        let alphas = |stencils: &Stencils| stencils.0.iter().map(|kept| kept.shares.as_ref().unwrap().alphas.as_ptr()).collect::<Vec<_>>();
        let paint = |stencils: &mut Stencils, id: u64, opacity: f32, start: f32| {
            assert!(pattern(blend, opacity, id, [0.; 3]).stamp(&below(1), &place(start), stencils).is_some());
        };
        paint(&mut stencils, 1, 0.4, 0.);
        let first = alphas(&stencils);
        stencils.sweep();
        paint(&mut stencils, 1, 0.6, 0.);
        assert_eq!(alphas(&stencils), first);
        paint(&mut stencils, 1, 0.6, 1.);
        paint(&mut stencils, 2, 0.6, 0.);
        stencils.sweep();
        assert_eq!(stencils.0.len(), 3);
        paint(&mut stencils, 2, 0.6, 0.);
        stencils.sweep();
        assert_eq!(stencils.0.len(), 1);
        stencils.sweep();
        assert!(stencils.0.is_empty());
    }

    #[test]
    fn a_pattern_with_several_colors_is_not_kept() {
        let mut stencils = Stencils::default();
        let colored = pattern(Blend::new(8, false).unwrap(), 1., 1, [0.9, 0.31, 0.2]);
        assert_eq!(colored.stamp(&below(1), &place(0.), &mut stencils), None);
        assert!(stencils.0[0].shares.is_none());
    }
}
