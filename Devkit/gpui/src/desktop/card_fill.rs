use super::{
    blend::area,
    glass::loom_glass_supported,
    shader::{self, Arguments},
    stage::{self, corners, rect},
    text::finite,
};
use gpui::{
    BackdropEffect, Bounds, Corners, EffectBinding, EffectBlend, EffectFormat, EffectShader, EffectStep, EffectTarget, EffectTexture, Pixels, Window,
};
use safer_ffi::prelude::*;
use std::{cell::RefCell, rc::Rc};

const OVER: EffectShader = EffectShader { label: "card fill", source: include_str!("card_fill.wgsl"), half_source: None };
const MAX_PROGRAMS: usize = 64;
const MAX_SOURCES: usize = 256 << 10;
const MAX_SIDE: f32 = 8192.;

thread_local! {
    static SOURCES: RefCell<Vec<&'static str>> = const { RefCell::new(Vec::new()) };
}

fn is_valid(source: &str) -> bool {
    let Ok(module) = naga::front::wgsl::parse_str(source) else { return false };
    ["loom_vertex", "loom_fragment"].iter().all(|name| module.entry_points.iter().any(|point| point.name == *name))
        && naga::valid::Validator::new(naga::valid::ValidationFlags::all(), naga::valid::Capabilities::empty()).validate(&module).is_ok()
}

fn open(source: &str) -> u32 {
    SOURCES.with_borrow_mut(|known| {
        if let Some(at) = known.iter().position(|kept| *kept == source) {
            return at as u32 + 1;
        }
        let kept: usize = known.iter().map(|source| source.len()).sum();
        if known.len() >= MAX_PROGRAMS || kept + source.len() > MAX_SOURCES || !is_valid(source) {
            return 0;
        }
        known.push(Box::leak(Box::<str>::from(source)));
        known.len() as u32
    })
}

pub struct CardFill {
    pub bounds: Bounds<Pixels>,
    whole: Bounds<Pixels>,
    radii: Corners<Pixels>,
    size: [f32; 2],
    fit: f32,
    time: f32,
    opacity: f32,
    arguments: Arguments,
    source: &'static str,
}

impl PartialEq for CardFill {
    fn eq(&self, other: &Self) -> bool {
        self.bounds == other.bounds
            && self.whole == other.whole
            && self.radii == other.radii
            && self.size == other.size
            && self.fit == other.fit
            && self.time == other.time
            && self.opacity == other.opacity
            && self.arguments == other.arguments
            && std::ptr::eq(self.source, other.source)
    }
}

impl CardFill {
    fn uniforms(&self, texture: [u32; 2]) -> Vec<f32> {
        let texture = texture.map(|side| side as f32);
        let scale = (texture[0] / self.size[0]).max(texture[1] / self.size[1]);
        let mut out = vec![self.size[0], self.size[1], self.time, scale];
        out.extend(self.arguments.iter().flatten());
        out.extend([1., 1., texture[0], texture[1], 0., 0., 0., 0.]);
        out
    }

    pub fn paint(&self, window: &mut Window) {
        let scale = window.scale_factor();
        let (Some(shown), Some(whole)) = (area(self.bounds, scale), area(self.whole, scale)) else { return };
        let (shown_px, whole_px) = (shown.map(|v| v.as_f32()), whole.map(|v| v.as_f32()));
        let size = [whole_px.size.width, whole_px.size.height].map(|side| (side * self.fit).ceil().clamp(1., MAX_SIDE) as u32);
        let radii = self.radii.map(|radius| f32::from(*radius) * scale);
        let params = vec![
            whole_px.origin.x, whole_px.origin.y, whole_px.size.width, whole_px.size.height,
            shown_px.origin.x, shown_px.origin.y, shown_px.size.width, shown_px.size.height,
            radii.top_left, radii.top_right, radii.bottom_right, radii.bottom_left,
            self.opacity, 0., 0., 0.,
        ];
        window.paint_backdrop_effect(Rc::new(BackdropEffect {
            bounds: shown,
            textures: vec![EffectTexture { size, format: EffectFormat::Rgba8Unorm, mip_levels: 1 }],
            steps: vec![
                EffectStep::Draw {
                    shader: EffectShader { label: "document shader", source: self.source, half_source: None },
                    vertex: "loom_vertex",
                    fragment: "loom_fragment",
                    bindings: vec![EffectBinding::Uniform(self.uniforms(size).into())],
                    target: EffectTarget::Texture { index: 0, mip: 0 },
                    blend: EffectBlend::Replace,
                    vertices: 0..4,
                    area: None,
                },
                EffectStep::Draw {
                    shader: OVER,
                    vertex: "fill_vert",
                    fragment: "fill_frag",
                    bindings: vec![EffectBinding::Texture(0), EffectBinding::Uniform(params.into()), EffectBinding::LinearSampler],
                    target: EffectTarget::Frame,
                    blend: EffectBlend::SourceOver,
                    vertices: 0..3,
                    area: Some(shown),
                },
            ],
        }));
    }
}

#[ffi_export]
pub fn loom_card_program(source: c_slice::Ref<'_, u8>) -> u32 {
    if !loom_glass_supported() {
        return 0;
    }
    std::str::from_utf8(&source).map_or(0, open)
}

#[ffi_export]
pub fn loom_card_fill(
    program: u32, time: f32, across: f32, down: f32, fit: f32,
    x: f32, y: f32, w: f32, h: f32, wx: f32, wy: f32, ww: f32, wh: f32,
    a: f32, b: f32, c: f32, d: f32, opacity: f32,
) -> bool {
    let arguments = shader::arguments();
    let numbers = [across, down, fit, x, y, w, h, wx, wy, ww, wh];
    let source = SOURCES.with_borrow(|known| known.get((program as usize).wrapping_sub(1)).copied());
    let Some(source) = source.filter(|_| loom_glass_supported() && numbers.iter().all(|v| v.is_finite()) && across > 0. && down > 0. && fit > 0.) else {
        return false;
    };
    stage::card_fill(CardFill {
        bounds: rect(x, y, w, h),
        whole: rect(wx, wy, ww, wh),
        radii: corners(a, b, c, d),
        size: [across, down],
        fit: fit.min(1.),
        time: finite(time),
        opacity: finite(opacity).clamp(0., 1.),
        arguments: arguments.map(|v| v.map(finite)),
        source,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn program(color: &str) -> String {
        format!(
            "struct U {{ size: vec2f, time: f32, scale: f32, args: array<vec4f, 8>, content: f32, source: f32, target_size: vec2f, origin: vec2f, bias: vec2f }}
            @group(0) @binding(0) var<uniform> u: U;
            @vertex fn loom_vertex(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {{ return vec4f(f32(i & 1u) * 2.0 - 1.0, 1.0 - f32(i >> 1u) * 2.0, 0.0, 1.0); }}
            @fragment fn loom_fragment(@builtin(position) p: vec4f) -> @location(0) vec4f {{ return {color}; }}"
        )
    }

    #[test]
    fn a_source_is_kept_once_and_only_if_it_is_a_program() {
        let first = open(&program("vec4f(1.0, 0.0, 0.0, 1.0)"));
        assert!(first > 0);
        assert_eq!(open(&program("vec4f(1.0, 0.0, 0.0, 1.0)")), first);
        for wrong in ["", "fn", "@vertex fn loom_vertex() -> @builtin(position) vec4f { return vec4f(0.0); }", &program("1.0")] {
            assert_eq!(open(wrong), 0, "{wrong}");
        }
    }

    #[test]
    fn programs_have_a_limit() {
        let made: Vec<_> = (0..MAX_PROGRAMS + 4).map(|i| open(&program(&format!("vec4f({i}.0)")))).collect();
        assert_eq!(made.iter().filter(|id| **id > 0).count(), MAX_PROGRAMS);
        assert_eq!(open(&program("vec4f(3.0)")), 4);
    }

    #[test]
    fn uniforms_have_the_layout_of_the_generated_programs() {
        let fill = CardFill {
            bounds: Bounds::default(),
            whole: Bounds::default(),
            radii: Corners::default(),
            size: [100., 50.],
            fit: 1.,
            time: 2.,
            opacity: 1.,
            arguments: std::array::from_fn(|i| [i as f32; 4]),
            source: "",
        };
        let uniforms = fill.uniforms([200, 101]);
        assert_eq!(uniforms.len(), 44);
        assert_eq!(uniforms[..4], [100., 50., 2., 2.02]);
        assert_eq!(uniforms[32..36], [7.; 4]);
        assert_eq!(uniforms[36..40], [1., 1., 200., 101.]);
    }
}

#[cfg(all(test, feature = "capture"))]
mod picture_tests {
    use super::super::{
        blend::capture::{near, quad, shot},
        shader::loom_shader_argument,
        stage::{loom_clip_pop, loom_clip_push, soft::{loom_blur_begin, loom_blur_end}},
    };
    use super::*;

    fn halves() -> u32 {
        open(
            "struct U { size: vec2f, time: f32, scale: f32, args: array<vec4f, 8>, content: f32, source: f32, target_size: vec2f, origin: vec2f, bias: vec2f }
            @group(0) @binding(0) var<uniform> u: U;
            @vertex fn loom_vertex(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
                let p = vec2f(f32(i & 1u), f32(i >> 1u)) * u.size * u.scale / u.target_size;
                return vec4f(p * vec2f(2.0, -2.0) + vec2f(-1.0, 1.0), 0.0, 1.0);
            }
            @fragment fn loom_fragment(@builtin(position) p: vec4f) -> @location(0) vec4f {
                return select(u.args[1], u.args[0], p.x / u.scale < u.size.x * 0.5);
            }",
        )
    }

    fn fill([x, y, w, h]: [f32; 4], [wx, wy, ww, wh]: [f32; 4], radius: f32, opacity: f32, fit: f32) -> bool {
        loom_shader_argument(1., 0., 0., 1.);
        loom_shader_argument(0., 0., 1., 1.);
        loom_card_fill(halves(), 0., ww, wh, fit, x, y, w, h, wx, wy, ww, wh, radius, radius, radius, radius, opacity)
    }

    #[test]
    fn a_program_draws_inside_its_shape_and_its_clip() {
        let shot = shot("card-fill", 64., || {
            quad(0., 0., 64., 0x808080ff);
            assert!(fill([0., 0., 24., 24.], [0., 0., 24., 24.], 8., 1., 1.));
            assert!(fill([32., 0., 24., 24.], [32., 0., 24., 24.], 0., 0.5, 1.));
            assert!(fill([0., 32., 12., 24.], [0., 32., 48., 24.], 0., 1., 1.));
            loom_clip_push(52., 32., 12., 8.);
            assert!(fill([32., 32., 32., 32.], [32., 32., 32., 32.], 0., 1., 0.25));
            loom_clip_pop();
        });
        let all = [
            (8., 12., 0xff0000),
            (16., 12., 0x0000ff),
            (0.5, 0.5, 0x808080),
            (23., 23., 0x808080),
            (40., 12., 0xc04040),
            (52., 12., 0x4040c0),
            (6., 40., 0xff0000),
            (14., 40., 0x808080),
            (56., 36., 0x0000ff),
            (50., 36., 0x808080),
            (56., 42., 0x808080),
        ];
        for (x, y, color) in all {
            near(&shot, x, y, color, 1).unwrap();
        }
    }

    #[test]
    fn a_layer_that_is_drawn_in_software_gets_no_program() {
        shot("card-fill-layer", 64., || {
            loom_blur_begin();
            assert!(!fill([0., 0., 24., 24.], [0., 0., 24., 24.], 0., 1., 1.));
            loom_blur_end(2.);
            assert!(!loom_card_fill(0, 0., 1., 1., 1., 0., 0., 1., 1., 0., 0., 1., 1., 0., 0., 0., 0., 1.));
            assert!(!loom_card_fill(halves(), 0., 0., 1., 1., 0., 0., 1., 1., 0., 0., 1., 1., 0., 0., 0., 0., 1.));
        });
    }
}
