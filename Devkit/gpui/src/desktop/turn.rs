use super::{blend::area, stage::rect};
use gpui::{
    BackdropEffect, Bounds, EffectBinding, EffectBlend, EffectImage, EffectShader, EffectStep, EffectTarget, Pixels, Window, px,
};
use std::rc::Rc;
use tiny_skia::Transform;

mod place;

pub use place::Place;

pub const MAX_CLIPS: usize = 4;

const SHADER: EffectShader = EffectShader { label: "turn", source: include_str!("turn.wgsl"), half_source: None };

pub struct Turned {
    pub place: Place,
    pub picture: Rc<EffectImage>,
    pub clips: Vec<(Bounds<Pixels>, [f32; 4])>,
    pub opacity: f32,
}

impl PartialEq for Turned {
    fn eq(&self, other: &Self) -> bool {
        self.place == other.place && self.clips == other.clips && self.opacity == other.opacity && Rc::ptr_eq(&self.picture, &other.picture)
    }
}

impl Turned {
    pub fn bounds(&self) -> Bounds<Pixels> {
        let [w, h] = self.picture.texture.size.map(|side| side as f32);
        self.place.area([0., 0., w, h]).map_or(Bounds::default(), |[left, top, right, bottom]| rect(left, top, right - left, bottom - top))
    }

    pub fn paint(&self, window: &mut Window) {
        let scale = window.scale_factor();
        let [w, h] = self.picture.texture.size.map(|side| side as f32);
        let Some(back) = self.place.post_scale(scale, scale).invert().map(|t| Place { flat: t.flat.post_scale(1. / w, 1. / h), ..t }) else { return };
        let Some(area) = area(self.bounds().dilate(px(1. / scale)), scale) else { return };
        let Place { flat, depth: [u, v, rest] } = back;
        let mut params = vec![flat.sx, flat.kx, flat.tx, self.clips.len() as f32, flat.ky, flat.sy, flat.ty, self.opacity];
        for (clip, radii) in &self.clips {
            params.extend([clip.left(), clip.top(), clip.right(), clip.bottom()].map(|edge| f32::from(edge) * scale));
            params.extend(radii.map(|radius| radius * scale));
        }
        params.resize(8 + 8 * MAX_CLIPS, 0.);
        params.extend([u, v, rest, 0.]);
        window.paint_backdrop_effect(Rc::new(BackdropEffect {
            bounds: area,
            textures: Vec::new(),
            steps: vec![EffectStep::Draw {
                shader: SHADER,
                vertex: "turn_vert",
                fragment: if back.is_flat() { "turn_frag" } else { "turn_deep_frag" },
                bindings: vec![EffectBinding::Uniform(params.into()), EffectBinding::Image(Rc::clone(&self.picture)), EffectBinding::LinearSampler],
                target: EffectTarget::Frame,
                blend: EffectBlend::SourceOver,
                vertices: 0..3,
                area: Some(area),
            }],
        }));
    }
}

#[cfg(all(test, feature = "capture"))]
mod tests {
    use super::super::{
        blend::capture::{near, quad, shot},
        stage::{loom_clip_pop, loom_clip_push, soft::{loom_turn_begin, loom_turn_clip, loom_turn_depth, loom_turn_end}},
        turn::Place,
    };
    use tiny_skia::Transform;

    fn corner(turn: fn() -> bool) {
        quad(0., 0., 60., 0xffffffff);
        assert!(loom_turn_begin());
        loom_clip_push(10., 10., 20., 20.);
        quad(10., 10., 20., 0xff0000ff);
        quad(20., 10., 10., 0x0000ffff);
        loom_clip_pop();
        assert!(turn());
    }

    #[test]
    fn the_whole_picture_turns_and_mirrors_under_the_clip() {
        let quarter = shot("quarter", 60., || corner(|| loom_turn_end(0., 1., -1., 0., 60., 0., 1.)));
        for (x, y, color) in [(45., 25., 0x0000ff), (35., 25., 0xff0000), (45., 15., 0xff0000), (25., 25., 0xffffff), (55., 15., 0xffffff)] {
            near(&quarter, x, y, color, 1).unwrap();
        }
        let mirrored = shot("mirrored", 60., || corner(|| loom_turn_end(-1., 0., 0., 1., 60., 0., 1.)));
        for (x, y, color) in [(35., 15., 0x0000ff), (45., 15., 0xff0000), (35., 25., 0xff0000), (25., 15., 0xffffff)] {
            near(&mirrored, x, y, color, 1).unwrap();
        }
        let clipped = shot("clipped", 60., || {
            loom_clip_push(0., 0., 40., 60.);
            corner(|| loom_turn_end(-1., 0., 0., 1., 60., 0., 1.));
            loom_clip_pop();
        });
        near(&clipped, 35., 15., 0x0000ff, 1).unwrap();
        near(&clipped, 45., 15., 0xff0000, 100).unwrap_err();
    }

    #[test]
    fn a_rounded_clip_around_the_view_cuts_the_picture() {
        let round = || {
            quad(0., 0., 60., 0xffffffff);
            assert!(loom_turn_begin());
            loom_clip_push(0., 0., 60., 60.);
            quad(0., 0., 60., 0xff0000ff);
            loom_clip_pop();
            loom_turn_clip(0., 0., 60., 60., 20., 0., 30., 0.);
            assert!(loom_turn_end(0., 1., -1., 0., 60., 0., 1.));
        };
        let flat = shot("rounded", 60., round);
        for (x, y, color) in [(1., 1., 0xffffff), (59., 1., 0xff0000), (55., 55., 0xffffff), (1., 59., 0xff0000), (7., 7., 0xff0000), (45., 45., 0xff0000)] {
            near(&flat, x, y, color, 1).unwrap();
        }
        let nested = shot("nested", 60., || {
            quad(0., 0., 60., 0xffffffff);
            assert!(loom_turn_begin());
            assert!(loom_turn_begin());
            loom_clip_push(0., 0., 60., 60.);
            quad(0., 0., 60., 0xff0000ff);
            loom_clip_pop();
            loom_turn_clip(0., 0., 60., 60., 20., 0., 0., 0.);
            assert!(loom_turn_end(0., 1., -1., 0., 60., 0., 1.));
            assert!(loom_turn_end(-1., 0., 0., 1., 60., 0., 1.));
        });
        for (x, y, color) in [(59., 1., 0xffffff), (1., 1., 0xff0000), (59., 59., 0xff0000)] {
            near(&nested, x, y, color, 1).unwrap();
        }
    }

    #[test]
    fn a_slanted_edge_is_smooth() {
        let slanted = shot("slanted", 60., || corner(|| loom_turn_end(0.8, 0.6, -0.6, 0.8, 18., -10., 1.)));
        near(&slanted, 18., 15., 0xff0000, 1).unwrap();
        let mixed = slanted.pixels().filter(|p| p[0] == 255 && (20..235).contains(&p[1])).count();
        assert!(mixed > 20, "{mixed}");
    }

    const DOOR: Place = Place { flat: Transform { sx: 0.9, ky: -0.1, kx: 0.05, sy: 0.9, tx: 4., ty: 8. }, depth: [0.006, 0.002, 1.] };

    fn lean(place: Place) -> bool {
        let (t, [u, v, w]) = (place.flat, place.depth);
        loom_turn_depth(u, v, w);
        loom_turn_end(t.sx, t.ky, t.kx, t.sy, t.tx, t.ty, 1.)
    }

    fn halves() {
        assert!(loom_turn_begin());
        loom_clip_push(0., 0., 60., 60.);
        quad(0., 0., 60., 0xff0000ff);
        quad(30., 0., 30., 0x0000ffff);
        quad(30., 30., 30., 0x0000ffff);
        loom_clip_pop();
    }

    fn follows(name: &str, picture: &image::RgbaImage, place: Place) {
        let back = place.invert().unwrap();
        let mut seen = [0; 3];
        for y in 0..60 {
            for x in 0..60 {
                let [u, v] = back.point([x as f32 + 0.5, y as f32 + 0.5]).unwrap_or([-100.; 2]);
                let edge = [u, u - 30., u - 60., v, v - 60.].into_iter().fold(f32::MAX, |least, side| least.min(side.abs()));
                if edge < 2. * back.steps([x as f32 + 0.5, y as f32 + 0.5], [u, v]).into_iter().fold(1., f32::max) {
                    continue;
                }
                let is_inside = (0. ..60.).contains(&u) && (0. ..60.).contains(&v);
                let kind = if !is_inside { 0 } else if u < 30. { 1 } else { 2 };
                seen[kind] += 1;
                near(picture, x as f32, y as f32, [0xffffff, 0xff0000, 0x0000ff][kind], 2).unwrap_or_else(|error| panic!("{name}: {error}"));
            }
        }
        assert!(seen.iter().all(|count| *count > 100), "{name} {seen:?}");
    }

    #[test]
    fn a_leaning_picture_is_a_trapezoid_alone_and_inside_another() {
        let alone = shot("door", 60., || {
            quad(0., 0., 60., 0xffffffff);
            halves();
            assert!(lean(DOOR));
        });
        follows("alone", &alone, DOOR);
        let nested = shot("doors", 60., || {
            quad(0., 0., 60., 0xffffffff);
            assert!(loom_turn_begin());
            halves();
            assert!(lean(DOOR));
            assert!(loom_turn_end(0., 1., -1., 0., 60., 0., 1.));
        });
        let quarter = Place { flat: DOOR.flat.post_concat(Transform::from_row(0., 1., -1., 0., 0., 0.)), ..DOOR }.post_translate(60., 0.);
        follows("nested", &nested, quarter);
        let mixed = alone.pixels().filter(|p| p[0] == 255 && (20..235).contains(&p[1])).count();
        assert!(mixed > 20, "{mixed}");
    }

    #[test]
    fn a_leaning_picture_is_cut_by_the_clip_around_it() {
        let cut = shot("cut", 60., || {
            quad(0., 0., 60., 0xffffffff);
            halves();
            loom_turn_clip(0., 0., 60., 60., 0., 0., 0., 30.);
            loom_turn_clip(0., 0., 60., 30., 0., 0., 0., 0.);
            assert!(lean(DOOR));
        });
        near(&cut, 12., 20., 0xff0000, 2).unwrap();
        near(&cut, 12., 34., 0xffffff, 2).unwrap();
    }

    fn stripes<const NESTED: bool>() {
        quad(0., 0., 60., 0xffffffff);
        assert!(!NESTED || loom_turn_begin());
        assert!(loom_turn_begin());
        loom_clip_push(0., 0., 240., 60.);
        for i in 0..4 {
            quad(60. * i as f32, 0., 60., 0xffffffff);
        }
        for i in 0..120 {
            loom_clip_push(2. * i as f32, 0., 1., 60.);
            quad(2. * i as f32, 0., 60., 0x000000ff);
            loom_clip_pop();
        }
        loom_clip_pop();
        assert!(lean(Place { flat: Transform::from_row(0.25, 0., 0., 1., 0., 0.), depth: [0., 0.0001, 1.] }));
        assert!(!NESTED || loom_turn_end(0., 1., -1., 0., 60., 0., 1.));
    }

    #[test]
    fn a_shrinking_picture_mixes_all_its_pixels() {
        let (alone, nested) = (shot("stripes", 60., stripes::<false>), shot("inner-stripes", 60., stripes::<true>));
        for at in 5..50 {
            near(&alone, 20., at as f32, 0x808080, 12).unwrap();
            near(&nested, at as f32, 20., 0x808080, 12).unwrap();
        }
    }
}
