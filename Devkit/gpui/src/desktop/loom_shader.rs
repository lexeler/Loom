use super::{
    blend::area,
    shader::Arguments,
    shader_code::{Frame, Program},
    turn,
};
use gpui::{
    App, BackdropEffect, Bounds, Corners, EffectBinding, EffectBlend, EffectContents, EffectFormat, EffectImage, EffectProgram, EffectState, EffectStep,
    EffectTarget, EffectTexture, Pixels, ScaledPixels, Window, point, size,
};
use std::{cell::Cell, rc::Rc, sync::Arc};
use tiny_skia::Transform;

pub const MAX_SOURCE: usize = 1 << 20;
const MAX_SIDE: f32 = 8192.;
const UNIFORMS: usize = 52;

#[derive(Clone, Copy, PartialEq)]
enum State {
    Idle,
    Wanted,
    Ready,
    Failed,
}

pub struct Source {
    program: Arc<EffectProgram>,
    state: Cell<State>,
}

impl Source {
    pub fn new(text: &str, program: &Program) -> Option<Self> {
        let draws = text.contains("@vertex fn loom_vertex(") && text.contains("@fragment fn loom_fragment(");
        (text.len() <= MAX_SOURCE && draws && !program.moves_pixels())
            .then(|| Self { program: Arc::new(EffectProgram { label: "document fill".into(), source: text.into() }), state: Cell::new(State::Idle) })
    }

    pub fn is_wanted(&self) -> bool {
        self.state.get() == State::Wanted
    }

    pub fn ready(&self) -> Option<Arc<EffectProgram>> {
        if self.state.get() == State::Idle {
            self.state.set(State::Wanted);
        }
        (self.state.get() == State::Ready).then(|| Arc::clone(&self.program))
    }

    pub fn prepare(&self, window: &Window, cx: &App) -> bool {
        if !matches!(self.state.get(), State::Wanted | State::Ready) {
            return false;
        }
        let one = Bounds::new(point(ScaledPixels::from(0.), ScaledPixels::from(0.)), size(ScaledPixels::from(1.), ScaledPixels::from(1.)));
        let frame = Frame { size: [1.; 2], time: 0., arguments: Arguments::default() };
        let Some(probe) = effect(Arc::clone(&self.program), &frame, [1; 2], &Place { picture: one, shown: one, radii: [0.; 4], opacity: 1. }) else { return false };
        let state = match window.prepare_backdrop_effect(&probe, cx) {
            EffectState::Ready => State::Ready,
            EffectState::Building => State::Wanted,
            EffectState::Failed(reason) => {
                eprintln!("Loom shader: the CPU draws a fill because {reason}");
                State::Failed
            }
        };
        self.state.set(state);
        state == State::Ready
    }
}

pub struct Fill {
    pub program: Arc<EffectProgram>,
    pub size: [f32; 2],
    pub time: f32,
    pub arguments: Arguments,
    pub work_per_pixel: f32,
    pub work: f32,
    pub bounds: Bounds<Pixels>,
    pub picture: Bounds<Pixels>,
    pub radii: Corners<Pixels>,
    pub opacity: f32,
}

impl PartialEq for Fill {
    fn eq(&self, other: &Self) -> bool {
        Arc::ptr_eq(&self.program, &other.program)
            && (self.size, self.time, self.arguments) == (other.size, other.time, other.arguments)
            && (self.work_per_pixel, self.work) == (other.work_per_pixel, other.work)
            && (self.bounds, self.picture, self.radii, self.opacity) == (other.bounds, other.picture, other.radii, other.opacity)
    }
}

impl Fill {
    pub fn sides(&self, scale: f32, times: usize) -> Option<[u32; 2]> {
        let whole = area(self.picture, scale)?;
        sides([whole.size.width, whole.size.height].map(|side| side.as_f32()), self.work_per_pixel, self.work / times as f32)
    }

    pub fn paint(&self, times: usize, window: &mut Window) {
        let scale = window.scale_factor();
        let (Some(sides), Some(picture), Some(shown)) = (self.sides(scale, times), area(self.picture, scale), area(self.bounds, scale)) else { return };
        let corners = self.radii.map(|radius| f32::from(*radius) * scale);
        let place = Place { picture, shown, radii: [corners.top_left, corners.top_right, corners.bottom_right, corners.bottom_left], opacity: self.opacity };
        let frame = Frame { size: self.size, time: self.time, arguments: self.arguments };
        if let Some(effect) = effect(Arc::clone(&self.program), &frame, sides, &place) {
            window.paint_backdrop_effect(Rc::new(effect));
        }
    }
}

fn sides(pixels: [f32; 2], work_per_pixel: f32, work: f32) -> Option<[u32; 2]> {
    let [width, height] = pixels;
    let whole = width * height * work_per_pixel;
    let usable = width >= 1. && height >= 1. && whole.is_finite() && work > 0.;
    let fit = (work / whole).sqrt().min(MAX_SIDE / width.max(height)).min(1.);
    usable.then(|| pixels.map(|side| (side * fit).floor().max(1.) as u32))
}

fn uniforms(frame: &Frame, sides: [u32; 2]) -> [f32; UNIFORMS] {
    let ([across, down], [columns, rows]) = (frame.size, sides.map(|side| side as f32));
    let density = [columns / across, rows / down];
    let mut out = [0.; UNIFORMS];
    out[..4].copy_from_slice(&[across, down, frame.time, density[0]]);
    out[4..36].copy_from_slice(frame.arguments.as_flattened());
    out[36..42].copy_from_slice(&[1., 1., 1., 1., columns, rows]);
    out[46..48].copy_from_slice(&density);
    out
}

struct Place {
    picture: Bounds<ScaledPixels>,
    shown: Bounds<ScaledPixels>,
    radii: [f32; 4],
    opacity: f32,
}

thread_local! {
    static CLEAR: Rc<EffectImage> = Rc::new(EffectImage {
        texture: EffectTexture { size: [1; 2], format: EffectFormat::Rgba8Unorm, mip_levels: 1 },
        contents: EffectContents::Pixels(vec![0; 4]),
    });
}

fn effect(program: Arc<EffectProgram>, frame: &Frame, sides: [u32; 2], place: &Place) -> Option<BackdropEffect> {
    let edges = |area: Bounds<ScaledPixels>| [area.left(), area.top(), area.size.width, area.size.height].map(|side| side.as_f32());
    let [left, top, width, height] = edges(place.picture);
    let back = Transform::from_row(width, 0., 0., height, left, top).invert()?;
    let clear = EffectBinding::Image(CLEAR.with(Rc::clone));
    let mut bindings = vec![EffectBinding::Uniform(uniforms(frame, sides).as_slice().into())];
    bindings.extend([clear.clone(), clear.clone(), clear.clone(), clear]);
    bindings.extend([EffectBinding::LinearSampler, EffectBinding::LinearSampler, EffectBinding::LinearSampler]);
    let program = EffectStep::Program {
        program,
        vertex: "loom_vertex",
        fragment: "loom_fragment",
        bindings,
        target: EffectTarget::Texture { index: 0, mip: 0 },
        blend: EffectBlend::Replace,
        vertices: 0..4,
        instances: 0..1,
        area: None,
    };
    let shown = [place.shown.left(), place.shown.top(), place.shown.right(), place.shown.bottom()].map(|edge| edge.as_f32());
    let mut params = turn::flat(back, &[(shown, place.radii)], place.opacity);
    params[8] = 1.;
    Some(BackdropEffect {
        bounds: place.shown,
        textures: vec![EffectTexture { size: sides, format: EffectFormat::Rgba8Unorm, mip_levels: 1 }],
        steps: vec![program, turn::step(params, EffectBinding::Texture(0), place.shown)],
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::desktop::stage::rect;
    use std::path::Path;

    #[test]
    fn generated_wgsl_validates() {
        let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../Tests/Fixtures/shader-language");
        let mut checked = 0;
        for entry in std::fs::read_dir(&dir).unwrap() {
            let path = entry.unwrap().path();
            if path.extension().and_then(|e| e.to_str()) != Some("wgsl") {
                continue;
            }
            let source = std::fs::read_to_string(&path).unwrap();
            let module = naga::front::wgsl::parse_str(&source)
                .unwrap_or_else(|error| panic!("{}: {}", path.display(), error.emit_to_string(&source)));
            naga::valid::Validator::new(naga::valid::ValidationFlags::all(), naga::valid::Capabilities::empty())
                .validate(&module)
                .unwrap_or_else(|error| panic!("{}: {}", path.display(), error.emit_to_string(&source)));
            assert!(module.entry_points.iter().any(|point| matches!(point.name.as_str(), "loom_fragment" | "loom_place")), "{}", path.display());
            checked += 1;
        }
        assert!(checked >= 15, "{checked}");
    }

    #[test]
    fn uniforms_lie_where_the_generated_shader_reads_them() {
        let source = include_str!("../../../../Tests/Fixtures/shader-language/loom_gradient.wgsl");
        let module = naga::front::wgsl::parse_str(source).unwrap();
        let (_, uniforms_type) = module.types.iter().find(|(_, kind)| kind.name.as_deref() == Some("LoomUniforms")).unwrap();
        let naga::TypeInner::Struct { members, span } = &uniforms_type.inner else { panic!("{uniforms_type:?}") };
        assert_eq!(*span as usize, UNIFORMS * 4);
        let arguments = std::array::from_fn(|i| std::array::from_fn(|j| (100 + 4 * i + j) as f32));
        let given = uniforms(&Frame { size: [50., 20.], time: 7., arguments }, [100, 41]);
        let expected: [(&str, &[f32]); 11] = [
            ("size", &[50., 20.]),
            ("time", &[7.]),
            ("scale", &[2.]),
            ("args", &std::array::from_fn::<f32, 32, _>(|i| (100 + i) as f32)),
            ("contentScale", &[1., 1.]),
            ("sourceScale", &[1., 1.]),
            ("targetSize", &[100., 41.]),
            ("origin", &[0., 0.]),
            ("contentOrigin", &[0., 0.]),
            ("density", &[2., 2.05]),
            ("zero", &[0.]),
        ];
        assert_eq!(members.len(), expected.len());
        for (member, (name, values)) in members.iter().zip(expected) {
            let at = member.offset as usize / 4;
            assert_eq!((member.name.as_deref(), &given[at..at + values.len()]), (Some(name), values));
        }
    }

    #[test]
    fn the_work_of_a_picture_stays_under_its_limit() {
        assert_eq!(sides([300., 200.], 10., 1e6), Some([300, 200]));
        for (pixels, cost, work) in [([3840., 2160.], 40., 2e6), ([1000., 10.], 900., 2e6), ([20_000., 3.], 0.1, 1e9)] {
            let [columns, rows] = sides(pixels, cost, work).unwrap();
            assert!(columns as f32 * rows as f32 * cost <= work && columns as f32 <= MAX_SIDE, "{columns} {rows}");
            assert!((columns as f32 + 1.) * (rows as f32 + 1.) * cost > work || columns as f32 == MAX_SIDE, "{columns} {rows}");
        }
        for (pixels, cost, work) in [([0., 10.], 1., 1.), ([f32::NAN, 10.], 1., 1.), ([10., 10.], f32::INFINITY, 1.), ([10., 10.], 1., 0.)] {
            assert_eq!(sides(pixels, cost, work), None);
        }
    }

    #[test]
    fn a_fill_painted_in_bands_shares_its_work() {
        let program = Arc::new(EffectProgram { label: "bands".into(), source: String::new() });
        let whole = rect(0., 0., 100., 50.);
        let fill = Fill { program, size: [100., 50.], time: 0., arguments: Arguments::default(), work_per_pixel: 10., work: 2e5, bounds: whole, picture: whole, radii: Corners::default(), opacity: 1. };
        assert_eq!(fill.sides(2., 1), Some([200, 100]));
        assert_eq!(fill.sides(2., 4), Some([100, 50]));
    }

    #[cfg(feature = "capture")]
    mod pictures {
        use super::super::*;
        use crate::desktop::{blend::capture, glass::Glass, shader, stage};

        const SIDE: f32 = 128.;
        const TIME: f32 = 3.25;
        const ARGUMENTS: shader::Arguments = [
            [0.9, 0.2, 0.1, 1.],
            [0.1, 0.8, 0.3, 1.],
            [0.2, 0.3, 0.9, 1.],
            [0.7, 0.6, 0.1, 1.],
            [0.5, 0., 0., 0.],
            [1.1, 0.9, 0.05, 0.],
            [0.; 4],
            [0.; 4],
        ];

        macro_rules! fixture {
            ($name:literal) => {
                program($name, include_str!(concat!("../../../../Tests/Fixtures/shader-language/loom_", $name, ".wgsl")))
            };
        }

        fn program(label: &'static str, source: &str) -> Arc<EffectProgram> {
            Arc::new(EffectProgram { label: label.into(), source: source.into() })
        }

        fn whole() -> Bounds<ScaledPixels> {
            Bounds::new(point(ScaledPixels::from(0.), ScaledPixels::from(0.)), size(ScaledPixels::from(SIDE), ScaledPixels::from(SIDE)))
        }

        fn paint(shader: Arc<EffectProgram>, sides: [u32; 2], place: &Place) {
            let frame = Frame { size: [SIDE / 2.; 2], time: TIME, arguments: ARGUMENTS };
            stage::glass(Glass::of(effect(shader, &frame, sides, place).unwrap()));
        }

        fn alone(shader: Arc<EffectProgram>) {
            paint(shader, [SIDE as u32; 2], &Place { picture: whole(), shown: whole(), radii: [0.; 4], opacity: 1. });
        }

        fn calculated(kind: u32) {
            for [x, y, z, w] in ARGUMENTS {
                shader::loom_shader_argument(x, y, z, w);
            }
            let side = SIDE / 2.;
            shader::loom_shader_paint(kind, TIME, 0., 0., side, side, 0., 0., side, side, 0., 0., 0., 0., 1.);
        }

        #[test]
        fn generated_fills_have_the_colors_of_the_cpu() {
            let draws: [(&str, fn(), fn()); 3] = [
                ("gradient", || alone(fixture!("gradient")), || calculated(0)),
                ("aurora", || alone(fixture!("aurora")), || calculated(1)),
                ("mesh", || alone(fixture!("meshGradient")), || calculated(2)),
            ];
            for (name, gpu, cpu) in draws {
                let (gpu, cpu) = (capture::shot(&format!("gpu {name}"), SIDE / 2., gpu), capture::shot(&format!("cpu {name}"), SIDE / 2., cpu));
                let colors: std::collections::HashSet<_> = cpu.pixels().collect();
                assert!(colors.len() > 100, "{name} {}", colors.len());
                let worst = gpu.as_raw().iter().zip(cpu.as_raw()).map(|(a, b)| a.abs_diff(*b)).max();
                assert!(worst <= Some(2), "{name} {worst:?}");
            }
        }

        #[test]
        fn a_small_picture_fills_its_rounded_place() {
            let shot = capture::shot("rounded program", SIDE / 2., || {
                capture::quad(0., 0., SIDE / 2., 0x000000ff);
                paint(fixture!("gradient"), [16; 2], &Place { picture: whole(), shown: whole(), radii: [40., 0., 0., 0.], opacity: 0.5 });
            });
            let sharp = capture::shot("sharp program", SIDE / 2., || alone(fixture!("gradient")));
            assert_eq!(shot.get_pixel(1, 1).0, [0, 0, 0, 255]);
            for (x, y) in [(126, 1), (1, 126), (126, 126), (64, 64), (30, 30)] {
                let (half, full) = (shot.get_pixel(x, y).0, sharp.get_pixel(x, y).0);
                assert!((0..3).all(|i| half[i].abs_diff(full[i] / 2) <= 6), "{half:?} {full:?} at {x} {y}");
            }
        }

        #[test]
        fn a_color_above_its_alpha_is_held_as_on_the_cpu() {
            let shot = capture::shot("held program", SIDE / 2., || {
                capture::quad(0., 0., SIDE / 2., 0x000000ff);
                let source = include_str!("../../../../Tests/Fixtures/shader-language/loom_gradient.wgsl");
                let (head, _) = source.rsplit_once("    return mix(").unwrap();
                alone(program("light", &format!("{head}    return vec4<f32>(0.6f, 0.1f, 0.4f, 0.2f);\n}}\n")));
            });
            assert!(shot.pixels().all(|pixel| pixel.0.iter().zip([51_u8, 26, 51, 255]).all(|(a, b)| a.abs_diff(b) <= 1)), "{:?}", shot.get_pixel(9, 9));
        }

        #[test]
        fn a_return_in_the_last_pass_of_a_loop_is_kept_for_a_uniform() {
            let shot = capture::shot("leaving loop", SIDE / 2., || {
                alone(program("search", include_str!("../../../../Tests/Fixtures/shader-language/leaving_loop.wgsl")));
            });
            assert!(shot.pixels().all(|pixel| pixel.0.iter().zip([77_u8, 128, 51, 255]).all(|(a, b)| a.abs_diff(b) <= 1)), "{:?}", shot.get_pixel(9, 9));
        }

        #[test]
        fn a_faulty_program_leaves_the_picture_below() {
            let shot = capture::shot("faulty program", SIDE / 2., || {
                capture::quad(0., 0., SIDE / 2., 0x336699ff);
                alone(program("faulty", "@vertex fn loom_vertex("));
            });
            assert!(shot.pixels().all(|pixel| pixel.0 == [0x33, 0x66, 0x99, 255]));
        }
    }
}
