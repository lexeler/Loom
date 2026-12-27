#![forbid(unsafe_code)]

use crate::{LoomBridgeAnswer, bytes};
use loom_glass::{
    CaptureFormat, Element, Foreground, Inputs, Number, Options, Point, Rect, Rgba, Rim, Scene,
    ShapeTransform, Size, Snap, Tint,
    builder::{Builder, ContentPixels, Frame, Glass, Member, Outline, Parts, Press, Shape},
    drawing::{EncodeResult, encode_result},
    outline,
    plan::Plan,
    press::PressState,
    program_controls::Vibrant,
    sdf::Step,
};

const GLASS: u64 = 0;
const MAX_SIDE: i64 = 8192;
const MAX_PIXELS: i64 = 16_777_216;
const MAX_ITEMS: usize = 16;
const MAX_COMMANDS: usize = 64;

struct Words<'a> {
    words: &'a [u64],
    pixels: &'a [u8],
}

impl<'a> Words<'a> {
    fn next(&mut self) -> Option<u64> {
        let (first, rest) = self.words.split_first()?;
        self.words = rest;
        Some(*first)
    }

    fn number(&mut self) -> Option<f64> {
        self.next().map(f64::from_bits)
    }

    fn numbers<const N: usize>(&mut self) -> Option<[f64; N]> {
        let mut out = [0.0; N];
        for slot in &mut out {
            *slot = self.number()?;
        }
        Some(out)
    }

    fn integer(&mut self) -> Option<i64> {
        self.next().map(|word| word as i64)
    }

    fn flag(&mut self) -> Option<bool> {
        match self.next()? {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        }
    }

    fn count(&mut self, limit: usize) -> Option<usize> {
        let count = usize::try_from(self.next()?).ok()?;
        (count <= limit && count <= self.words.len()).then_some(count)
    }

    fn list<T>(&mut self, limit: usize, item: fn(&mut Self) -> Option<T>) -> Option<Vec<T>> {
        (0..self.count(limit)?).map(|_| item(self)).collect()
    }

    fn optional<T>(&mut self, item: fn(&mut Self) -> Option<T>) -> Option<Option<T>> {
        if self.flag()? {
            item(self).map(Some)
        } else {
            Some(None)
        }
    }

    fn point(&mut self) -> Option<Point> {
        let [x, y] = self.numbers()?;
        Some(Point::new(x, y))
    }

    fn size(&mut self) -> Option<Size> {
        let [width, height] = self.numbers()?;
        Some(Size::new(width, height))
    }

    fn rect(&mut self) -> Option<Rect> {
        let [x, y, width, height] = self.numbers()?;
        Some(Rect::new(x, y, width, height))
    }

    fn color(&mut self) -> Option<Rgba> {
        let [r, g, b, a] = self.numbers()?;
        Some(Rgba::new(r, g, b, a))
    }

    fn rounded(&mut self) -> Option<(Rect, f64)> {
        Some((self.rect()?, self.number()?))
    }

    fn pair(&mut self) -> Option<[i64; 2]> {
        Some([self.integer()?, self.integer()?])
    }

    fn sides(&mut self) -> Option<[i64; 2]> {
        let [width, height] = self.pair()?;
        let fits = (1..=MAX_SIDE).contains(&width) && (1..=MAX_SIDE).contains(&height);
        (fits && width * height <= MAX_PIXELS).then_some([width, height])
    }

    fn element(&mut self) -> Option<Element> {
        Some(Element {
            frame: self.rect()?,
            corner_radius: self.number()?,
            continuous: self.flag()?,
            gradient_ovalization: self.number()?,
            stretch: self.size()?,
        })
    }

    fn inputs(&mut self) -> Option<Inputs> {
        let masks = [self.next()?, self.next()?];
        let mut inputs = Inputs::default();
        for (index, number) in Number::ALL.iter().enumerate() {
            if masks[index / 64] >> (index % 64) & 1 == 1 {
                inputs.numbers.set(*number, self.number()?);
            }
        }
        inputs.colors.shadow = self.optional(Self::color)?;
        inputs.colors.face = self.optional(Self::color)?;
        inputs.colors.bleed = self.optional(Self::color)?;
        inputs.shadow_offset = self.optional(Self::point)?;
        Some(inputs)
    }

    fn rim(&mut self) -> Option<Rim> {
        let [
            key_angle,
            fill_angle,
            key_spread,
            fill_spread,
            key_height,
            fill_height,
            key_amount,
            fill_amount,
            curvature,
            diffuse_amount_scale,
            diffuse_height_scale,
            diffuse_spread_scale,
        ] = self.numbers()?;
        Some(Rim {
            key_angle,
            fill_angle,
            key_spread,
            fill_spread,
            key_height,
            fill_height,
            key_amount,
            fill_amount,
            curvature,
            diffuse_amount_scale,
            diffuse_height_scale,
            diffuse_spread_scale,
            key_color: self.color()?,
            fill_color: self.color()?,
            opacity: self.number()?,
            matrix: self.numbers()?,
            clamp: self.number()?,
        })
    }

    fn tint(&mut self) -> Option<Tint> {
        Some(Tint {
            matrix: self.numbers()?,
            clamp: self.number()?,
            distances: self.numbers()?,
            alphas: self.numbers()?,
            fill_offset: self.number()?,
            bezier: self.numbers()?,
        })
    }

    fn foreground(&mut self) -> Option<Foreground> {
        let [
            refraction_amount,
            refraction_height,
            refraction_offset,
            refraction_angle,
            aberration_amount,
            aberration_height,
            aberration_offset,
            aberration_angle,
            edge_start,
            edge_end,
            edge_opacity_start,
            edge_opacity_end,
        ] = self.numbers()?;
        Some(Foreground {
            refraction_amount,
            refraction_height,
            refraction_offset,
            refraction_angle,
            aberration_amount,
            aberration_height,
            aberration_offset,
            aberration_angle,
            edge_start,
            edge_end,
            edge_opacity_start,
            edge_opacity_end,
        })
    }

    fn options(&mut self) -> Option<Options> {
        let snap = self.next()?;
        let align = self.number()?;
        Some(Options {
            capture_snap: match snap {
                0 => Snap::None,
                1 => Snap::Nearest,
                2 => Snap::Down(align),
                _ => return None,
            },
            pyramid_apron_k: self.number()?,
            pyramid_edge_mode: self.integer()?,
            pyramid_reach: self.number()?,
            pyramid_extra_outset: self.number()?,
            pyramid_covers_stretch: self.flag()?,
            pyramid_y_up: self.flag()?,
            pyramid_capture_format: match self.next()? {
                0 => CaptureFormat::Auto,
                1 => CaptureFormat::Eight,
                2 => CaptureFormat::Half,
                _ => return None,
            },
            pyramid_no_base_mip: self.integer()?,
            pyramid_lossy: self.flag()?,
            capture_lossy: self.flag()?,
            compression_rule: self.flag()?,
            draw_rim: self.flag()?,
            draw_glass: self.flag()?,
            headroom: self.number()?,
            target_gamma: self.number()?,
        })
    }

    fn transform(&mut self) -> Option<ShapeTransform> {
        Some(ShapeTransform {
            origin: self.point()?,
            scale: self.size()?,
        })
    }

    fn scene(&mut self) -> Option<Scene> {
        let canvas = self.size()?;
        let [scale, backdrop_scale, margin_width, smoothness] = self.numbers()?;
        let origin_px = self.point()?;
        let elements = self.list(MAX_ITEMS, Self::element)?;
        let mut scene = Scene::new("", margin_width, elements, self.inputs()?);
        scene.canvas = canvas;
        scene.scale = scale;
        scene.backdrop_scale = backdrop_scale;
        scene.smoothness = smoothness;
        scene.origin_px = origin_px;
        scene.rim = self.optional(Self::rim)?;
        scene.tint = self.optional(Self::tint)?;
        scene.foreground = self.optional(Self::foreground)?;
        scene.content_fill = self.optional(Self::tint)?;
        scene.render_options = self.options()?;
        scene.shape_transform = self.optional(Self::transform)?;
        Some(scene)
    }

    fn plan(&mut self) -> Option<Plan> {
        let scene = self.scene()?;
        let canvas = self.numbers()?;
        let origin_pixels = self.pair()?;
        let root_pixels = self.sides()?;
        let [width, height] = self.sides()?;
        Some(Plan::sharing_canvas(
            &scene,
            canvas,
            origin_pixels,
            root_pixels,
            width,
            height,
        ))
    }

    fn step(&mut self) -> Option<Step> {
        Some(match self.next()? {
            0 => Step::Move(self.point()?),
            1 => Step::Line(self.point()?),
            2 => Step::Quad(self.point()?, self.point()?),
            3 => Step::Cubic(self.point()?, self.point()?, self.point()?),
            4 => Step::Close,
            _ => return None,
        })
    }

    fn outline(&mut self) -> Option<Outline> {
        let steps = self.list(usize::MAX, Self::step)?;
        let box_rect = self.rect()?;
        let rect = self.rect()?;
        let origin = self.point()?;
        let scale = self.number()?;
        Some(outline::outline(&steps, box_rect, rect, origin, scale))
    }

    fn member(&mut self) -> Option<Member> {
        match self.next()? {
            0 => Some(Member::Rounded(self.element()?, self.numbers()?)),
            1 => self.outline().map(Member::Path),
            _ => None,
        }
    }

    fn shape(&mut self) -> Option<Shape> {
        match self.next()? {
            0 => Some(Shape::Analytic),
            1 => {
                let dark = self.flag()?;
                Some(Shape::Path(self.outline()?, dark))
            }
            2 => Some(Shape::Group {
                members: self.list(MAX_ITEMS, Self::member)?,
                rect: self.numbers()?,
                smoothness: self.number()?,
                clamp: self.number()?,
            }),
            _ => None,
        }
    }

    fn content(&mut self) -> Option<ContentPixels> {
        let [width, height] = self.sides()?;
        let rect = self.numbers()?;
        let length = usize::try_from(width * height * 4).ok()?;
        let (rgba, rest) = self.pixels.split_at_checked(length)?;
        self.pixels = rest;
        Some(ContentPixels {
            rgba: rgba.to_vec(),
            width,
            height,
            rect,
        })
    }

    fn press_state(&mut self) -> Option<PressState> {
        Some(PressState {
            scale: self.number()?,
            glow_center: self.point()?,
            glow_size: self.number()?,
            glow_base_size: self.number()?,
            glow_limit: self.number()?,
            glow_is_white: self.flag()?,
            glow_opacity: self.number()?,
            big_glow_opacity: self.number()?,
            active: self.flag()?,
        })
    }

    fn shadow(&mut self) -> Option<(Point, f64)> {
        Some((self.point()?, self.number()?))
    }

    fn vibrant(&mut self) -> Option<Vibrant> {
        Some(Vibrant {
            matrix: self.numbers()?,
            clamp: self.number()?,
            opacity: self.number()?,
            shape: self.optional(Self::rounded)?,
            mask: self.optional(Self::rect)?,
            clip: self.optional(Self::rounded)?,
            knock: self.optional(Self::rounded)?,
            box_shadow: self.optional(Self::shadow)?,
            shadow_base_side: self.optional(Self::number)?,
            offscreen8: self.flag()?,
            glow: self.flag()?,
            direct: self.flag()?,
            floors: self.flag()?,
            stretch: self.optional(Self::size)?,
        })
    }

    fn press(&mut self) -> Option<Press> {
        Some(Press {
            state: self.press_state()?,
            frame: self.rect()?,
            radius: self.number()?,
            dark: self.flag()?,
            highlight: self.optional(Self::vibrant)?,
            origin: self.optional(Self::point)?,
            stretch: self.optional(Self::size)?,
        })
    }

    fn lit(&mut self) -> Option<Vec<usize>> {
        self.list(MAX_ITEMS, |words| usize::try_from(words.next()?).ok())
    }

    fn glass(&mut self) -> Option<Glass> {
        let mut glass = Glass::new(self.plan()?);
        glass.shape = self.shape()?;
        glass.content = self.optional(Self::content)?;
        glass.foreground_aspect = self.optional(Self::number)?;
        glass.opacity = self.optional(Self::number)?;
        glass.press = self.list(MAX_ITEMS, Self::press)?;
        glass.parts = Parts::from_raw(u8::try_from(self.next()?).ok()?);
        glass.lit = self.optional(Self::lit)?;
        let members = match &glass.shape {
            Shape::Group { members, .. } => members.len(),
            _ => 0,
        };
        let is_inside = members == 0 || glass.lit.iter().flatten().all(|index| *index < members);
        is_inside.then_some(glass)
    }
}

fn program(words: &[u64], pixels: &[u8]) -> Option<Vec<u8>> {
    let mut words = Words { words, pixels };
    let frame = Frame {
        origin_pixels: words.pair()?,
        size: words.sides()?,
    };
    let glasses = words.list(MAX_COMMANDS, |words| match words.next()? {
        GLASS => words.glass(),
        _ => None,
    })?;
    if !words.words.is_empty() || !words.pixels.is_empty() {
        return None;
    }
    let (mut builder, mut out) = (Builder::new(frame), Vec::new());
    let result = encode_result(
        &mut builder,
        frame,
        |builder| glasses.iter().all(|glass| builder.glass(glass, None)),
        &mut out,
    );
    let state = match result {
        EncodeResult::Empty => 0,
        EncodeResult::Encoded => 1,
        EncodeResult::NoProgram => 2,
        EncodeResult::Invalid => 3,
    };
    if state != 1 {
        out.clear();
    }
    out.insert(0, state);
    Some(out)
}

pub(crate) fn build(words: Option<&[u64]>, pixels: Option<&[u8]>) -> LoomBridgeAnswer {
    bytes(|| program(words?, pixels?))
}

#[cfg(test)]
mod tests;
