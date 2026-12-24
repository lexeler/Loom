pub mod soft;

use gpui::{
    BackdropEffect, Bounds, Corners, EffectBinding, EffectBlend, EffectImage, EffectShader,
    EffectStep, EffectTarget, Hsla, Pixels, Rgba, ScaledPixels, Window,
};
use std::{rc::Rc, sync::LazyLock};

const SHADER: EffectShader = EffectShader {
    label: "blend",
    source: include_str!("blend.wgsl"),
    half_source: None,
};
const PATTERN: EffectShader = EffectShader {
    label: "pattern",
    source: concat!(include_str!("blend.wgsl"), include_str!("pattern.wgsl")),
    half_source: None,
};
pub const MIX: EffectShader = EffectShader {
    label: "mix",
    source: concat!(include_str!("blend.wgsl"), include_str!("mix.wgsl")),
    half_source: None,
};

pub fn prepare(window: &Window) {
    window.prepare_effect_shader(SHADER, gpui::EffectEntryPoints::Draw { vertex: "blend_vert", fragment: "blend_frag" });
}

pub const MODES: u32 = 19;
pub const MAX_STOPS: usize = 16;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Blend {
    mode: u32,
    linear: bool,
}

pub struct Pattern {
    pub blend: Blend,
    pub bounds: Bounds<Pixels>,
    pub radii: Corners<Pixels>,
    pub tile: Bounds<Pixels>,
    pub columns: u32,
    pub opacity: f32,
    pub id: u64,
    pub picture: Rc<EffectImage>,
}

impl PartialEq for Pattern {
    fn eq(&self, other: &Self) -> bool {
        self.blend == other.blend
            && self.bounds == other.bounds
            && self.radii == other.radii
            && self.tile == other.tile
            && self.columns == other.columns
            && self.opacity == other.opacity
            && Rc::ptr_eq(&self.picture, &other.picture)
    }
}

impl Pattern {
    pub fn paint(&self, window: &mut Window) {
        let scale = window.scale_factor();
        let Some(area) = area(self.bounds, scale) else {
            return;
        };
        let radii = self.radii.map(|radius| f32::from(*radius) * scale);
        let mut params = self.blend.params(area.map(|v| v.as_f32()), radii, 0., &[]);
        let tile = [
            self.tile.origin.x,
            self.tile.origin.y,
            self.tile.size.width,
            self.tile.size.height,
        ];
        for (slot, side) in params[16..].iter_mut().zip(tile) {
            *slot = f32::from(side) * scale;
        }
        params[20] = self.columns as f32;
        params[21] = self.opacity;
        let extra = [
            EffectBinding::Image(Rc::clone(&self.picture)),
            EffectBinding::LinearSampler,
        ];
        draw(PATTERN, "pattern_frag", area, params, extra, window);
    }
}

pub fn area(bounds: Bounds<Pixels>, scale: f32) -> Option<Bounds<ScaledPixels>> {
    let edge = |v: Pixels| ScaledPixels::from(super::stage::snapped(v, scale));
    let area = Bounds::from_corners(
        gpui::point(edge(bounds.left()), edge(bounds.top())),
        gpui::point(edge(bounds.right()), edge(bounds.bottom())),
    );
    (!area.is_empty()).then_some(area)
}

fn draw(
    shader: EffectShader,
    fragment: &'static str,
    area: Bounds<ScaledPixels>,
    params: Vec<f32>,
    extra: impl IntoIterator<Item = EffectBinding>,
    window: &mut Window,
) {
    let mut bindings = vec![EffectBinding::Frame, EffectBinding::Uniform(params.into())];
    bindings.extend(extra);
    window.paint_backdrop_effect(Rc::new(BackdropEffect {
        bounds: area,
        textures: Vec::new(),
        steps: vec![EffectStep::Draw {
            shader,
            vertex: "blend_vert",
            fragment,
            bindings,
            target: EffectTarget::Frame,
            blend: EffectBlend::SourceOver,
            vertices: 0..3,
            area: Some(area),
        }],
    }));
}

impl Blend {
    pub fn new(mode: u32, linear: bool) -> Option<Self> {
        (1..=MODES).contains(&mode).then_some(Self { mode, linear })
    }

    pub fn over(self, area: Bounds<f32>, opacity: f32) -> Vec<f32> {
        let mut params = self.params(area, Corners::default(), 0., &[]);
        params[11] = opacity;
        params
    }

    fn params(
        self,
        bounds: Bounds<f32>,
        radii: Corners<f32>,
        angle: f32,
        stops: &[(f32, Hsla)],
    ) -> Vec<f32> {
        let (sin, cos) = angle.to_radians().sin_cos();
        let length = (sin * bounds.size.width).abs() + (cos * bounds.size.height).abs();
        let mut out = vec![
            bounds.origin.x,
            bounds.origin.y,
            bounds.size.width,
            bounds.size.height,
            radii.top_left,
            radii.top_right,
            radii.bottom_right,
            radii.bottom_left,
            self.mode as f32,
            f32::from(u8::from(self.linear)),
            stops.len() as f32,
            0.,
            sin,
            -cos,
            length,
            0.,
        ];
        out.extend((0..MAX_STOPS).map(|i| stops.get(i).map_or(0., |stop| stop.0)));
        out.extend((0..MAX_STOPS).flat_map(|i| {
            let color = stops.get(i).map_or(Rgba::default(), |stop| stop.1.into());
            [color.r, color.g, color.b, color.a]
        }));
        out
    }

    pub fn paint(
        self,
        bounds: Bounds<Pixels>,
        radii: Corners<Pixels>,
        angle: f32,
        stops: &[(f32, Hsla)],
        window: &mut Window,
    ) {
        let scale = window.scale_factor();
        let Some(area) = area(bounds, scale) else {
            return;
        };
        let params = self.params(
            area.map(|v| v.as_f32()),
            radii.map(|radius| f32::from(*radius) * scale),
            angle,
            &stops[..stops.len().min(MAX_STOPS)],
        );
        draw(SHADER, "blend_frag", area, params, [], window);
    }
}

pub const SLOW: f32 = 8.;
const TABLE_PIXELS: usize = 1 << 10;
const PAIR_TABLE_PIXELS: usize = 1 << 18;
const ENCODED: usize = 4096;

struct Curves {
    light: [f32; 256],
    encoded: Vec<f32>,
}

static CURVES: LazyLock<Curves> = LazyLock::new(|| Curves {
    light: std::array::from_fn(|v| decoded(v as f32 / 255.)),
    encoded: (0..=ENCODED + 1).map(|v| encoded(v as f32 / ENCODED as f32)).collect(),
});

fn display(light: f32) -> f32 {
    let at = light.clamp(0., 1.) * ENCODED as f32;
    if at < 16. {
        return encoded(at / ENCODED as f32);
    }
    let (low, along) = (at as usize, at.fract());
    CURVES.encoded[low] + (CURVES.encoded[low + 1] - CURVES.encoded[low]) * along
}

fn decoded(c: f32) -> f32 {
    if c <= 0.04045 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) }
}

fn encoded(c: f32) -> f32 {
    if c <= 0.003_130_8 { c * 12.92 } else { 1.055 * c.max(0.).powf(1. / 2.4) - 0.055 }
}

#[derive(Clone, Copy, PartialEq)]
struct Ink {
    color: [f32; 3],
    alpha: f32,
}

type Last = Option<([u8; 4], Ink, f32, [u8; 4])>;

pub struct Tint<'a> {
    params: &'a [f32],
}

impl<'a> Tint<'a> {
    pub fn new(params: &'a [f32]) -> Self {
        Self { params }
    }

    fn stop(&self, stop: usize) -> [f32; 4] {
        let at = 16 + MAX_STOPS + stop * 4;
        [0, 1, 2, 3].map(|i| self.params[at + i])
    }

    fn ink(&self, x: f32, y: f32) -> Ink {
        let p = self.params;
        let mut color = self.stop(0);
        let t = 0.5 + ((x - p[0] - p[2] * 0.5) * p[12] + (y - p[1] - p[3] * 0.5) * p[13]) / p[14].max(1e-6);
        for i in 1..p[10] as usize {
            let (low, high) = (p[15 + i], p[16 + i]);
            if t > low {
                let along = if high > low { ((t - low) / (high - low)).clamp(0., 1.) } else { 1. };
                let (from, to) = (self.stop(i - 1), self.stop(i));
                color = [0, 1, 2, 3].map(|c| from[c] + (to[c] - from[c]) * along);
            }
        }
        let [r, g, b, alpha] = color;
        Ink { color: [r, g, b].map(|v| v.clamp(0., 1.)), alpha }
    }

    fn cover(&self, x: f32, y: f32) -> f32 {
        let p = self.params;
        let half = [p[2] * 0.5, p[3] * 0.5];
        let q = [x - p[0] - half[0], y - p[1] - half[1]];
        let radius = match (q[0] > 0., q[1] < 0.) {
            (false, true) => p[4],
            (true, true) => p[5],
            (true, false) => p[6],
            (false, false) => p[7],
        };
        let d = [q[0].abs() - half[0] + radius, q[1].abs() - half[1] + radius];
        (0.5 - (d[0].max(0.).hypot(d[1].max(0.)) + d[0].max(d[1]).min(0.) - radius)).clamp(0., 1.)
    }

    fn whole(&self, y: f32) -> std::ops::Range<f32> {
        let p = self.params;
        let reach = p[4..8].iter().fold(0f32, |most, radius| most.max(*radius));
        let from_edge = (y - p[1]).min(p[1] + p[3] - y);
        let inset = if from_edge >= reach + 0.5 { 0.5 } else { reach + 0.5 };
        if from_edge < 0.5 { 0.0..0. } else { p[0] + inset..p[0] + p[2] - inset }
    }

    pub fn mix(&self, blend: Blend, pixels: &mut [[u8; 4]], width: usize, mask: Option<&[u8]>) {
        let p = self.params;
        let height = pixels.len() / width.max(1);
        let span = |from: f32, side: f32, most: usize| from.max(0.) as usize..((from + side).ceil().max(0.) as usize).min(most);
        let (rows, columns) = (span(p[1], p[3], height), span(p[0], p[2], width));
        let solid = (p[10] < 2.).then(|| self.ink(0., 0.));
        let table = solid.filter(|_| blend.is_by_channel() && rows.len() * columns.len() >= TABLE_PIXELS).map(|ink| blend.table(ink));
        for y in rows {
            let cy = y as f32 + 0.5;
            let whole = self.whole(cy);
            let mut last = None;
            for x in columns.clone() {
                let (at, cx) = (y * width + x, x as f32 + 0.5);
                let shown = mask.map_or(255, |mask| mask[at]);
                let is_whole = whole.contains(&cx);
                if shown == 0 {
                    continue;
                }
                if is_whole && shown == 255 && pixels[at][3] == 255 && let Some(table) = &table {
                    let [r, g, b, _] = pixels[at].map(usize::from);
                    pixels[at] = [table[r][0], table[g][1], table[b][2], 255];
                    continue;
                }
                let area = if is_whole { 1. } else { self.cover(cx, cy) } * f32::from(shown) / 255.;
                if area > 0. {
                    pixels[at] = blend.over_last(&mut last, pixels[at], solid.unwrap_or_else(|| self.ink(cx, cy)), area);
                }
            }
        }
    }
}

fn least(c: [f32; 3]) -> f32 {
    c[0].min(c[1]).min(c[2])
}

fn most(c: [f32; 3]) -> f32 {
    c[0].max(c[1]).max(c[2])
}

fn luminance(c: [f32; 3]) -> f32 {
    c[0] * 0.3 + c[1] * 0.59 + c[2] * 0.11
}

fn with_luminance(c: [f32; 3], to: f32) -> [f32; 3] {
    let shift = to - luminance(c);
    let mut out = c.map(|v| v + shift);
    let (l, low, high) = (luminance(out), least(out), most(out));
    if low < 0. {
        out = out.map(|v| l + (v - l) * l / (l - low).max(1e-6));
    }
    if high > 1. {
        out = out.map(|v| l + (v - l) * (1. - l) / (high - l).max(1e-6));
    }
    out
}

fn with_saturation(c: [f32; 3], to: f32) -> [f32; 3] {
    let low = least(c);
    c.map(|v| (v - low) * to / (most(c) - low).max(1e-6))
}

fn hard(b: f32, s: f32) -> f32 {
    if s <= 0.5 { 2. * b * s } else { 1. - 2. * (1. - b) * (1. - s) }
}

fn soft(b: f32, s: f32, image: bool) -> f32 {
    if !image {
        return (1. - 2. * s) * b * b + 2. * b * s;
    }
    if s <= 0.5 {
        return b - (1. - 2. * s) * b * (1. - b);
    }
    let curve = if b <= 0.25 { ((16. * b - 12.) * b + 4.) * b } else { b.sqrt() };
    b + (2. * s - 1.) * (curve - b)
}

impl Blend {
    fn mixed(self, b: [f32; 3], s: [f32; 3]) -> [f32; 3] {
        let image = self.linear;
        let each = |f: fn(f32, f32) -> f32| [0, 1, 2].map(|i| f(b[i], s[i]));
        let range = |c| most(c) - least(c);
        match self.mode {
            1 => each(|b, s| b * s),
            2 => each(|b, s| b + s - b * s),
            3 => each(|b, s| hard(s, b)),
            4 => each(f32::min),
            5 => each(f32::max),
            6 => each(|b, s| if b <= 0. { 0. } else { (b / (1. - s).max(1e-6)).min(1.) }),
            7 => each(|b, s| if b >= 1. { 1. } else { 1. - (1. - b) / s.max(1e-6) }),
            8 => [0, 1, 2].map(|i| soft(b[i], s[i], image)),
            9 => each(hard),
            10 => each(|b, s| (b - s).abs()),
            11 => each(|b, s| b + s - 2. * b * s),
            12 => with_luminance(with_saturation(s, range(b)), luminance(b)),
            13 => with_luminance(with_saturation(b, range(s)), luminance(b)),
            14 => with_luminance(s, luminance(b)),
            15 => with_luminance(b, luminance(s)),
            16 => each(|b, s| b + s - 1.),
            17 => each(|b, s| b + s),
            18 if image => each(|b, s| (b - s).max(0.)),
            18 => each(|b, s| (s - b).max(0.)),
            19 if image => each(|b, s| b / s.max(1e-6)),
            19 => each(|b, s| s / b.max(1e-6)),
            _ => s,
        }
    }

    pub fn cost(self) -> f32 {
        if self.is_by_channel() { 1. } else { SLOW }
    }

    fn is_by_channel(self) -> bool {
        !(12..=15).contains(&self.mode)
    }

    fn table(self, ink: Ink) -> Vec<[u8; 3]> {
        (0..=255).map(|v| self.put([v, v, v, 255], ink, 1.)).map(|[r, g, b, _]| [r, g, b]).collect()
    }

    fn put(self, below: [u8; 4], ink: Ink, area: f32) -> [u8; 4] {
        let opaque = below[3] == 255;
        let alpha = f32::from(below[3]) / 255.;
        let under = [0, 1, 2].map(|i| f32::from(below[i]) / 255.);
        let mut base = if opaque { under } else { under.map(|v| (v / alpha.max(1e-6)).min(1.)) };
        let mut top = ink.color;
        if self.linear {
            base = if opaque { [0, 1, 2].map(|i| CURVES.light[usize::from(below[i])]) } else { base.map(decoded) };
            top = top.map(|v| CURVES.light.get((v * 255.) as usize).copied().filter(|_| (v * 255.).fract() == 0.).unwrap_or_else(|| decoded(v)));
        }
        let mut out = self.mixed(base, top);
        if self.linear {
            let limit = if matches!(self.mode, 7 | 16) { 0. } else { -1e6 };
            out = out.map(|v| v.clamp(limit, 1.));
        }
        match self.mode {
            16 if !self.linear => out = [0, 1, 2].map(|i| base[i] + ink.alpha * (top[i] - 1.)),
            17 if !self.linear => out = [0, 1, 2].map(|i| base[i] + ink.alpha * top[i]),
            _ if opaque => out = [0, 1, 2].map(|i| base[i] + (out[i] - base[i]) * ink.alpha),
            _ => {}
        }
        let out = out.map(|v| if self.linear { display(v) } else { v.clamp(0., 1.) });
        let (layer, share) = if opaque { (out, area) } else { ([0, 1, 2].map(|i| ink.color[i] * (1. - alpha) + out[i] * alpha), ink.alpha * area) };
        let [r, g, b] = [0, 1, 2].map(|i| layer[i] * share + under[i] * (1. - share));
        [r, g, b, share + alpha * (1. - share)].map(|v| (v * 255. + 0.5) as u8)
    }

    fn over_last(self, last: &mut Last, below: [u8; 4], ink: Ink, area: f32) -> [u8; 4] {
        if let Some((known, tint, cover, out)) = last
            && (*known, *tint, *cover) == (below, ink, area)
        {
            return *out;
        }
        let out = self.put(below, ink, area);
        *last = Some((below, ink, area, out));
        out
    }

    pub fn mix_layer(self, opacity: f32, drawn: &mut [[u8; 4]], below: &[[u8; 4]]) {
        let table: Option<Vec<u8>> = (opacity == 1. && self.is_by_channel() && drawn.len() >= PAIR_TABLE_PIXELS).then(|| {
            let row = |top: u8| self.table(Ink { color: [f32::from(top) / 255.; 3], alpha: 1. });
            (0..=255).flat_map(row).map(|[v, ..]| v).collect()
        });
        let mut last = None;
        for (drawn, below) in drawn.iter_mut().zip(below) {
            *drawn = match (drawn[3], &table) {
                (0, _) => *below,
                (255, Some(table)) if below[3] == 255 => {
                    let [r, g, b] = [0, 1, 2].map(|i| table[usize::from(drawn[i]) << 8 | usize::from(below[i])]);
                    [r, g, b, 255]
                }
                (alpha, _) => {
                    let color = [0, 1, 2].map(|i| (f32::from(drawn[i]) / f32::from(alpha)).min(1.));
                    self.over_last(&mut last, *below, Ink { color, alpha: f32::from(alpha) / 255. * opacity }, 1.)
                }
            };
        }
    }

    pub fn code(self) -> u32 {
        self.mode << 1 | u32::from(self.linear)
    }

    pub fn look(self, bounds: Bounds<f32>, radii: Corners<f32>, angle: f32, stops: &[(f32, Hsla)]) -> Vec<f32> {
        self.params(bounds, radii, angle, &stops[..stops.len().min(MAX_STOPS)])
    }
}

#[cfg(all(test, feature = "capture"))]
pub mod capture {
    use super::super::stage::loom_quad;
    use std::{cell::Cell, ffi::CString};

    thread_local! {
        static DRAW: Cell<fn()> = const { Cell::new(|| {}) };
    }

    extern "C" fn frame(_: f32, _: f32, _: f32, _: f64) {
        DRAW.get()();
    }
    extern "C" fn mouse(_: u32, _: f32, _: f32, _: u32, _: u32, _: u32) {}
    extern "C" fn scroll(_: f32, _: f32, _: f32, _: f32, _: bool) {}
    extern "C" fn key(_: u32, _: u32, _: u32) {}
    extern "C" fn step(_: u32) -> bool {
        false
    }

    pub fn shot(name: &str, side: f32, draw: fn()) -> image::RgbaImage {
        shot_at(name, side, 2., draw)
    }

    pub fn shot_at(name: &str, side: f32, scale: f32, draw: fn()) -> image::RgbaImage {
        let _guard = crate::desktop::media::tests::exclusive();
        DRAW.set(draw);
        let file = format!("loom-blend-{name}-{}.png", std::process::id());
        let path = std::env::temp_dir().join(file);
        let target = CString::new(path.to_str().unwrap()).unwrap();
        assert!(crate::desktop::window::loom_host_capture(
            target.as_c_str().into(),
            side,
            side,
            scale,
            frame,
            mouse,
            scroll,
            key,
            step,
        ));
        let shot = image::open(&path).unwrap().to_rgba8();
        std::fs::remove_file(&path).unwrap();
        shot
    }

    pub fn quad(x: f32, y: f32, side: f32, color: u32) {
        loom_quad(x, y, side, side, 0., 0., 0., 0., color, 0., 0);
    }

    pub fn near(shot: &image::RgbaImage, x: f32, y: f32, expected: u32, by: u8) -> Result<(), String> {
        let pixel = shot.get_pixel((x * 2.) as u32, (y * 2.) as u32).0;
        let [_, r, g, b] = expected.to_be_bytes();
        let close = [r, g, b].iter().zip(pixel).all(|(a, b)| a.abs_diff(b) <= by);
        let message = format!("{pixel:?} at {x} {y}, not {expected:06x}");
        if close { Ok(()) } else { Err(message) }
    }
}

#[cfg(all(test, feature = "capture"))]
mod tests {
    use super::capture::{near, quad, shot};
    use super::super::stage::{loom_blend, loom_gradient, loom_gradient_stop, loom_quad};

    const BASE_AND_COLOR: [(u32, u32); 4] = [
        (0x3366ccff, 0x808080ff),
        (0xe0a040ff, 0x2060c0ff),
        (0x204010ff, 0xf0c0a080),
        (0xd0d0d0ff, 0xc03020ff),
    ];

    const CORE_ANIMATION_AND_CORE_IMAGE: [(u32, bool, [u32; 4]); 38] = [
        (1, false, [0x1a3366, 0x1c3c30, 0x1f380d, 0x9d271a]),
        (1, true, [0x142f65, 0x1b392e, 0x1f380b, 0x9c2518]),
        (2, false, [0x99b3e6, 0xe4c4d0, 0x89885b, 0xf3d9d6]),
        (2, true, [0x8799d8, 0xe0afc4, 0xb19575, 0xead2d1]),
        (3, false, [0x3366cc, 0xc98860, 0x2e5012, 0xe8b3ad]),
        (3, true, [0x2044a5, 0xbb5142, 0x26410e, 0xd3918e]),
        (4, false, [0x336680, 0x206040, 0x204010, 0xc03020]),
        (4, true, [0x336680, 0x206040, 0x204010, 0xc03020]),
        (5, false, [0x8080cc, 0xe0a0c0, 0x888058, 0xd0d0d0]),
        (5, true, [0x8080cc, 0xe0a0c0, 0xb19275, 0xd0d0d0]),
        (6, false, [0x66cdff, 0xffffff, 0x90a01e, 0xffffee]),
        (6, true, [0x3a72e3, 0xe1a95d, 0x455013, 0xffd3d1]),
        (7, false, [0x000099, 0x080301, 0x192100, 0xc10600]),
        (7, true, [0x000000, 0x000000, 0x142c09, 0x950000]),
        (8, false, [0x3366cc, 0xcc9158, 0x2c4c12, 0xe3b8b3]),
        (8, true, [0x2149b6, 0xc57544, 0x30420e, 0xd1acaa]),
        (9, false, [0x3467cc, 0x3878a1, 0x83702f, 0xe84e34]),
        (9, true, [0x20448c, 0x28515a, 0xa54c0e, 0xd33625]),
        (10, false, [0x4d1a4c, 0xc04080, 0x786050, 0x10a0b0]),
        (10, true, [0x7651a7, 0xde85b7, 0xb08c74, 0x5bccce]),
        (11, false, [0x80807f, 0xc887a0, 0x7a7056, 0x57b2bc]),
        (11, true, [0x8593c5, 0xdfa7c0, 0xb09275, 0xbacfcf]),
        (12, false, [0x626262, 0x7bb0ff, 0x343514, 0xd0d0d0]),
        (12, true, [0x6e6e6e, 0x90adfc, 0x363817, 0xd0d0d0]),
        (13, false, [0x626262, 0xe0a040, 0x1c4408, 0xd0d0d0]),
        (13, true, [0x6e6e6e, 0xd5a56d, 0x1e4109, 0xd0d0d0]),
        (14, false, [0x626262, 0x7bb0ff, 0x3b330b, 0xffbdb6]),
        (14, true, [0x6e6e6e, 0x99aeeb, 0x3a3609, 0xfdb9b6]),
        (15, false, [0x5184ea, 0x855000, 0x6d8d5d, 0x595959]),
        (15, true, [0x577ad5, 0x865a00, 0x959d93, 0x757575]),
        (16, false, [0x00004d, 0x010101, 0x192000, 0x910100]),
        (16, true, [0x000000, 0x000000, 0x142c09, 0x6f0000]),
        (17, false, [0xb3e6ff, 0xffffff, 0x99a060, 0xfffff0]),
        (17, true, [0x899fea, 0xe2b6c8, 0xb29876, 0xffd4d2]),
        (18, false, [0x4d1a00, 0x000080, 0x786050, 0x000000]),
        (18, true, [0x0000a7, 0xde8500, 0x142c09, 0x5bccce]),
        (19, false, [0xffffa0, 0x2499ff, 0xffffff, 0xeb3b27]),
        (19, true, [0x6dceff, 0xffff58, 0x214d1a, 0xffffff]),
    ];

    #[test]
    fn every_mode_matches_core_animation_and_core_image() {
        let shot = shot("modes", 320., || {
            for (i, (mode, linear, _)) in CORE_ANIMATION_AND_CORE_IMAGE.iter().enumerate() {
                for (j, (base, color)) in BASE_AND_COLOR.iter().enumerate() {
                    let (x, y) = ((j * 8) as f32, (i * 8) as f32);
                    quad(x, y, 8., *base);
                    loom_blend(*mode, *linear);
                    quad(x + 2., y + 2., 4., *color);
                }
            }
        });
        let mut wrong = Vec::new();
        for (i, (mode, linear, colors)) in CORE_ANIMATION_AND_CORE_IMAGE.iter().enumerate() {
            for (j, color) in colors.iter().enumerate() {
                let (x, y) = ((j * 8) as f32, (i * 8) as f32);
                if let Err(message) = near(&shot, x + 4., y + 4., *color, 3) {
                    wrong.push(format!("mode {mode} linear {linear} case {j}: {message}"));
                }
                near(&shot, x + 1., y + 1., BASE_AND_COLOR[j].0 >> 8, 0).unwrap();
            }
        }
        assert!(wrong.is_empty(), "{}", wrong.join("\n"));
    }

    #[test]
    fn corners_gradients_and_clips_shape_the_blend() {
        let shot = shot("shapes", 64., || {
            loom_quad(0., 0., 64., 64., 0., 0., 0., 0., 0x808080ff, 0., 0);
            loom_blend(17, false);
            loom_quad(0., 0., 20., 20., 10., 10., 0., 10., 0x400000ff, 2., 0x00ff00ff);
            loom_gradient(90.);
            loom_gradient_stop(0., 0x000000ff);
            loom_gradient_stop(1., 0x7f7f7fff);
            loom_blend(17, false);
            loom_quad(0., 32., 64., 8., 0., 0., 0., 0., 0, 0., 0);
            super::super::stage::loom_clip_push(32., 0., 8., 8.);
            loom_blend(1, false);
            quad(24., 0., 32., 0x000000ff);
            super::super::stage::loom_clip_pop();
            quad(48., 0., 8., 0xff0000ff);
        });
        let all = [
            (10., 10., 0xc08080),
            (0.5, 0.5, 0x808080),
            (17., 17., 0xc08080),
            (19.5, 19.5, 0x00ff00),
            (1., 36., 0x828282),
            (32., 36., 0xc0c0c0),
            (62., 36., 0xfbfbfb),
            (36., 4., 0x000000),
            (28., 4., 0x808080),
            (36., 12., 0x808080),
            (52., 4., 0xff0000),
        ]
        .map(|(x, y, color)| near(&shot, x, y, color, 2));
        assert_eq!(all, [const { Ok(()) }; 11]);
    }

    #[test]
    fn a_tiled_picture_is_mixed_like_a_color_and_keeps_to_its_tiles() {
        let shot = shot("pattern", 64., || {
            use super::super::stage::{corners, pattern, rect};
            use gpui::{EffectContents, EffectFormat, EffectImage, EffectTexture};
            quad(0., 0., 64., 0x3366ccff);
            loom_quad(0., 32., 64., 32., 0., 0., 0., 0., 0xe0a040ff, 0., 0);
            let left = [0x20, 0x60, 0xc0, 0xff];
            let pixels = (0..64).flat_map(|i| if i % 8 < 4 { left } else { [0; 4] }).collect();
            let texture = EffectTexture { size: [8, 8], format: EffectFormat::Rgba8Unorm, mip_levels: 1 };
            pattern(super::Pattern {
                blend: super::Blend::new(8, false).unwrap(),
                bounds: rect(0., 0., 64., 64.),
                radii: corners(0., 0., 0., 0.),
                tile: rect(8., 16., 16., 40.),
                columns: 2,
                opacity: 1.,
                id: 1,
                picture: std::rc::Rc::new(EffectImage { texture, contents: EffectContents::Pixels(pixels) }),
            });
        });
        let all = [
            (11., 40., 0xcc9158),
            (27., 40., 0xcc9158),
            (20., 40., 0xe0a040),
            (43., 40., 0xe0a040),
            (4., 40., 0xe0a040),
            (11., 60., 0xe0a040),
            (11., 8., 0x3366cc),
        ]
        .map(|(x, y, color)| near(&shot, x, y, color, 3));
        assert_eq!(all, [const { Ok(()) }; 7]);
    }
}
